#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Writes the local review-record.json for a Squad Reviewer record (references/review-record.schema.json).
.DESCRIPTION
    AI cost: none. Reads the reviewer's Markdown record and, when it references exactly one HVE Core
    code-review capture, binds the record to that immutable snapshot (areas, coverage, findings and
    captured anchors). Without such a reference the record states that coverage and the captured diff
    are unavailable; a replacement diff is never captured after the review. Reviewed inputs come from
    the parameters or the review's "## Review Inputs" section. The record is local workspace state:
    nothing is published, and the reviewer's verdict is copied, never re-graded. A missing verdict
    line is filled from the capture outcome.
.PARAMETER SquadRoot
    Squad root that owns the review, for example .copilot-tracking/squad or a member root.
.PARAMETER ReviewPath
    The Squad Reviewer Markdown record (absolute, or relative to the repository or squad root).
.PARAMETER RunId
    Run identifier of the hand-off.
.PARAMETER Turn
    Hand-off turn number.
.PARAMETER RepoRoot
    Repository root. Defaults to the folder that holds the squad root's .copilot-tracking directory.
.PARAMETER BaseSha
    Base commit (or ref) of the reviewed range. Overrides the "Base" review input.
.PARAMETER HeadSha
    Head commit (or ref) of the reviewed range. Overrides the "Head" review input.
.PARAMETER PlanPath
    Implementation plan(s). Overrides the "Plan" review input.
.PARAMETER ResearchPath
    Research record(s). Overrides the "Research" review input.
.PARAMETER ChangesPath
    Implementation change record(s). Overrides the "Changes" review input.
.PARAMETER AcceptancePath
    Acceptance criteria document(s). Overrides the "Acceptance Criteria" review input.
.PARAMETER ConditionPath
    Council condition record(s). Overrides the "Council Conditions" review input.
.PARAMETER PullRequest
    Pull request number when the review targets a pull request.
.PARAMETER Repository
    owner/name of the pull request's repository.
.EXAMPLE
    ./Write-SquadReviewRecord.ps1 -SquadRoot .copilot-tracking/squad -ReviewPath .copilot-tracking/squad/reviews/review.md -RunId r1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][string]$ReviewPath,
    [string]$RunId = 'run',
    [int]$Turn = 0,
    [string]$RepoRoot = '',
    [string]$BaseSha = '',
    [string]$HeadSha = '',
    [string[]]$PlanPath = @(),
    [string[]]$ResearchPath = @(),
    [string[]]$ChangesPath = @(),
    [string[]]$AcceptancePath = @(),
    [string[]]$ConditionPath = @(),
    [int]$PullRequest = 0,
    [string]$Repository = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$CaptureRoot = '.copilot-tracking/reviews/code-reviews'
$MaxMarkdownBytes = 2MB
$MaxRecordBytes = 8MB

function Get-Sha256 {
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)
    [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function ConvertTo-RelativePath {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$FullPath)
    $relative = [System.IO.Path]::GetRelativePath($Root, $FullPath).Replace('\', '/')
    if ($relative -eq '..' -or $relative.StartsWith('../') -or [System.IO.Path]::IsPathRooted($relative)) {
        return $null
    }
    $relative
}

function Test-LinkFree {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$FullPath)
    $cursor = $FullPath
    while ($cursor -and $cursor.Length -gt $Root.Length) {
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { return $false }
        $cursor = Split-Path -Parent $cursor
    }
    $true
}

function Get-ConfinedFile {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Relative, [long]$MaxBytes = $MaxRecordBytes)
    $full = [System.IO.Path]::GetFullPath((Join-Path $Root $Relative))
    if (-not (ConvertTo-RelativePath -Root $Root -FullPath $full)) { return $null }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf) -or -not (Test-LinkFree -Root $Root -FullPath $full)) { return $null }
    if ((Get-Item -LiteralPath $full -Force).Length -gt $MaxBytes) { return $null }
    $full
}

function ConvertTo-Text {
    param($Value, [int]$Max = 300)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
    if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
    $text = ([string]$Value) -replace '\s+', ' '
    $text = $text -replace '(?i)\b(gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,}|sk-[A-Za-z0-9_-]{16,})\b', '[REDACTED]'
    $text = $text -replace '(?i)\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}', '$1 [REDACTED]'
    $text = $text -replace '(?i)\b(password|pwd|secret|apikey|api_key|accountkey|accesstoken)\s*[=:]\s*[^\s;,]{4,}', '$1=[REDACTED]'
    $text = $text.Trim()
    if ($text.Length -gt $Max) { $text.Substring(0, $Max - 1) + [char]0x2026 } else { $text }
}

function ConvertTo-PlainText {
    param([string]$Value)
    (($Value -replace '\[([^\]]*)\]\([^)]*\)', '$1') -replace '[*`]+', '').Trim()
}

function Get-Sha {
    param($Value)
    if ($Value -is [string] -and $Value -match '^[0-9a-fA-F]{7,64}$') { $Value.ToLowerInvariant() } else { $null }
}

function Get-Severity {
    param($Value)
    if ([string]$Value -match '(?i)\b(Critical|High|Medium|Low)\b') {
        $word = $Matches[1].ToLowerInvariant()
        return $word.Substring(0, 1).ToUpperInvariant() + $word.Substring(1)
    }
    $null
}

# Mirrors recordsClosure in lib/review-reader.mjs: only the first clause decides; hedged text stays open.
function Test-RecordedClosure {
    param([string]$Cell)
    $first = @($Cell -split '(?i)<br\s*/?>')[0]
    $clause = [string]@((ConvertTo-PlainText $first) -split '[.;](?=\s|$)|,')[0]
    if ($clause.Length -gt 120) { $clause = $clause.Substring(0, 120) }
    $open = '(?i)\b(?:not|never|unresolved|unfixed|partial(?:ly)?|pending|re-?open(?:ed)?|regress(?:ed|ion)|(?:still|remains?)\s+open|(?:must|should|needs?|to)\s+(?:be\s+)?(?:fixed|resolved|closed|remediated))\b'
    ($clause -match '(?i)\b(?:fixed|resolved|closed|remediated|withdrawn|dismissed|superseded)\b') -and
    (($clause -replace '(?i)\bno\s+regressions?\b', '') -notmatch $open)
}

function Get-MarkdownFinding {
    param([Parameter(Mandatory)][string]$Markdown)
    $found = [System.Collections.Generic.List[object]]::new()
    # Severity summaries ("Critical | 0", "- High: none") are counts, not findings.
    $placeholder = "^(?:\d+(?:\s+(?:findings?|issues?|open|resolved|closed|total|items?|remaining|new))*|none(?:\s+(?:found|identified|observed|recorded))?|no\s+(?:\w+\s+)?(?:findings?|issues?)(?:\s+(?:found|identified))?|n\/?a|nil|zero|[-$([char]0x2013)$([char]0x2014)]+)\.?$"
    $addFinding = {
        param($Severity, $Label, $Context, [bool]$Closed)
        $clean = ConvertTo-PlainText $Label
        if (-not $clean -or $clean -match $placeholder) { return }
        $location = $null
        if ((ConvertTo-PlainText $Context) -match '((?:[A-Za-z0-9_@.-]+[\\/])*[A-Za-z0-9_@.-]+\.[A-Za-z0-9]{1,8}):(\d+)') {
            $location = [ordered]@{ path = $Matches[1].Replace('\', '/'); line = [int]$Matches[2] }
        }
        $id = 'md-' + (Get-Sha256 ([System.Text.Encoding]::UTF8.GetBytes("$Severity|$Label|$($found.Count)"))).Substring(0, 10)
        $found.Add([ordered]@{
                id = $id; areaId = $null; severity = $Severity; label = (ConvertTo-Text $clean)
                category = $null; pack = $null; disposition = $(if ($Closed) { 'resolved' } else { $null }); location = $location; anchor = $null
            })
    }

    $header = $null
    foreach ($line in ($Markdown -split "`r?`n")) {
        $trimmed = $line.Trim()
        if ($trimmed.StartsWith('|') -and $trimmed.EndsWith('|') -and $trimmed.Length -gt 1) {
            $cells = @(($trimmed.Substring(1, $trimmed.Length - 2) -split '(?<!\\)\|') | ForEach-Object { $_.Replace('\|', '|').Trim() })
            if ($null -eq $header) { $header = $cells; continue }
            if (@($cells | Where-Object { $_ -and $_ -notmatch '^:?-{2,}:?$' }).Count -eq 0) { continue }
            $severityIndex = -1
            $describedIndex = -1
            $findingIndex = -1
            $statusIndex = -1
            $hasLocation = $false
            for ($i = 0; $i -lt $header.Count; $i++) {
                $name = (ConvertTo-PlainText $header[$i]).ToLowerInvariant()
                if ($severityIndex -lt 0 -and $name.Contains('severity')) { $severityIndex = $i; continue }
                if ($describedIndex -lt 0 -and $name -match 'issue|description|claim|summary|problem|title|observation|defect') { $describedIndex = $i }
                if ($findingIndex -lt 0 -and $name.Contains('finding')) { $findingIndex = $i }
                if ($statusIndex -lt 0 -and $name -match '^(?:(?:current|final|closeout|resolution)\s+)?(?:status|disposition)\b') { $statusIndex = $i }
                if ($name -match 'file|location|line|path') { $hasLocation = $true }
            }
            # A summary column beats an ID-like "Finding ID" column.
            $labelIndex = if ($describedIndex -ge 0) { $describedIndex } else { $findingIndex }
            if ($severityIndex -lt 0 -or $severityIndex -ge $cells.Count) { continue }
            # A findings table names a finding or a location; severity legends and count tables do neither.
            if ($labelIndex -lt 0 -and -not $hasLocation) { continue }
            if ((ConvertTo-PlainText $cells[$severityIndex]) -match "^(?:none\b|n/a\b|nil\b|0\b|[-$([char]0x2013)$([char]0x2014)]+\s*$)") { continue }
            $severity = Get-Severity $cells[$severityIndex]
            if (-not $severity) { continue }
            $label = if ($labelIndex -ge 0 -and $labelIndex -lt $cells.Count) { $cells[$labelIndex] } else { $cells[$cells.Count - 1] }
            $status = if ($statusIndex -ge 0 -and $statusIndex -lt $cells.Count) { $cells[$statusIndex] } else { '' }
            & $addFinding $severity $label ($cells -join ' ') (Test-RecordedClosure $(if ($status) { $status } else { $cells[$severityIndex] }))
        }
        else {
            $header = $null
            if ($line -match "^\s*[-*]\s+(?:\*\*)?\[?(Critical|High|Medium|Low)\]?(?:\*\*)?\s*(?::|$([char]0x2014)|$([char]0x2013))\s+(.+)$") {
                & $addFinding (Get-Severity $Matches[1]) $Matches[2] $Matches[2]
            }
        }
        if ($found.Count -ge 200) { break }
    }
    , $found.ToArray()
}

function Get-CitedReference {
    param([Parameter(Mandatory)][string]$Markdown, [Parameter(Mandatory)][string]$Pattern, [Parameter(Mandatory)][string[]]$Bases)
    $refs = [System.Collections.Generic.List[string]]::new()
    foreach ($match in [regex]::Matches($Markdown.Replace('\', '/'), $Pattern)) {
        foreach ($base in $Bases) {
            $candidate = [System.IO.Path]::GetFullPath((Join-Path $base $match.Value))
            $relative = ConvertTo-RelativePath -Root $script:Root -FullPath $candidate
            if ($relative -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                if (-not $refs.Contains($relative)) { $refs.Add($relative) }
                break
            }
        }
        if ($refs.Count -ge 5) { break }
    }
    , $refs.ToArray()
}

# "## Review Inputs" lines such as "- Base: <sha>" or "- Plan: path/to/plan.md, path/to/other.md".
function Get-ReviewInput {
    param([Parameter(Mandatory)][string]$Markdown)
    $values = @{}
    $section = [regex]::Match($Markdown, '(?ms)^##[ \t]+Review Inputs[ \t]*\r?$(?<body>.*?)(?=^#{1,2}[ \t]|\z)')
    if (-not $section.Success) { return $values }
    foreach ($line in ($section.Groups['body'].Value -split "`r?`n")) {
        if ($line -notmatch '^\s*[-*]\s+(?:\*\*)?(Base|Head|Plan|Research|Changes|Acceptance Criteria|Council Conditions)(?:\*\*)?\s*:(?:\*\*)?(.*)$') { continue }
        $key = $Matches[1]
        $items = @((ConvertTo-PlainText $Matches[2]) -split '\s*[,;]\s*' |
                Where-Object { $_ -and $_ -notmatch '^(?:not applicable|n/?a|none|unknown)\b' })
        if ($items.Count) { $values[$key] = $items }
    }
    $values
}

function Resolve-Commit {
    param([string]$Value)
    $token = [string]@($Value.Trim() -split '\s+')[0]
    if ($token -match '^[0-9a-fA-F]{40}$') { return $token.ToLowerInvariant() }
    if (-not $token -or $token.StartsWith('-') -or -not (Get-Command -Name git -CommandType Application -ErrorAction SilentlyContinue)) { return $null }
    $resolved = & git -C $script:Root rev-parse --verify --quiet --end-of-options "$token^{commit}" 2>$null
    if ($LASTEXITCODE -eq 0 -and $resolved) { return Get-Sha ([string]$resolved).Trim() }
    $null
}

function Resolve-InputPath {
    param([string[]]$Values, [string[]]$Bases)
    foreach ($value in @($Values | Where-Object { $_ })) {
        $candidates = if ([System.IO.Path]::IsPathRooted($value)) { @($value) } else { @($Bases | ForEach-Object { Join-Path $_ $value }) }
        $found = $null
        foreach ($candidate in $candidates) {
            $relative = ConvertTo-RelativePath -Root $script:Root -FullPath ([System.IO.Path]::GetFullPath($candidate))
            if ($relative -and (Get-ConfinedFile -Root $script:Root -Relative $relative)) { $found = $relative; break }
        }
        if ($found) { $found }
        else { $script:MissingInputs.Add($value) }
    }
}

function Get-AreaStatus {
    # Mirrors areaStatus in lib/review-reader.mjs (HVE Core's rule): every reviewer must cover every file.
    param([Parameter(Mandatory)][string]$AreaId, [string[]]$FileIds, [object[]]$WorkItems)
    $work = @(foreach ($item in $WorkItems) {
            if ($item -is [System.Collections.IDictionary] -and $item['required'] -ne $false -and
                $item['perspective'] -notin @('context', 'investigation') -and @($item['areaIds']) -contains $AreaId) {
                $item
            }
        })
    if ($work.Count -eq 0) { return 'not-assessed' }
    $statuses = @(foreach ($item in $work) { [string]$item['status'] })
    if ($statuses -contains 'stale') { return 'needs-review' }
    if ($statuses -contains 'blocked') { return 'blocked' }
    if ($statuses -contains 'unavailable') { return 'unavailable' }
    if ($statuses -contains 'skipped') { return 'not-assessed' }
    $covered = $true
    foreach ($perspective in @(foreach ($item in $work) { [string]$item['perspective'] }) | Select-Object -Unique) {
        $seen = @(foreach ($item in $work) { if ($item['perspective'] -eq $perspective) { $item['fileIds'] } })
        if (@($FileIds | Where-Object { $_ -and $seen -notcontains $_ }).Count -gt 0) { $covered = $false }
    }
    if ($covered -and @($statuses | Where-Object { $_ -ne 'completed' }).Count -eq 0) { return 'reviewed' }
    if (@($statuses | Where-Object { $_ -ne 'pending' }).Count -gt 0) { return 'in-progress' }
    'needs-review'
}

$squadFull = [System.IO.Path]::GetFullPath($SquadRoot, (Get-Location).ProviderPath)
if (-not $RepoRoot) {
    $marker = $squadFull.Replace('\', '/').IndexOf('/.copilot-tracking/')
    $RepoRoot = if ($marker -gt 0) { $squadFull.Substring(0, $marker) } else { (Get-Location).ProviderPath }
}
$script:Root = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
$squadRelative = ConvertTo-RelativePath -Root $script:Root -FullPath $squadFull
if (-not $squadRelative) { throw "SquadRoot must be inside the repository: $SquadRoot" }

$reviewCandidates = if ([System.IO.Path]::IsPathRooted($ReviewPath)) { @($ReviewPath) }
else { @((Join-Path $script:Root $ReviewPath), (Join-Path $squadFull $ReviewPath)) }
$reviewFull = $null
foreach ($candidate in $reviewCandidates) {
    $relative = ConvertTo-RelativePath -Root $script:Root -FullPath ([System.IO.Path]::GetFullPath($candidate))
    if ($relative) { $reviewFull = Get-ConfinedFile -Root $script:Root -Relative $relative -MaxBytes $MaxMarkdownBytes }
    if ($reviewFull) { break }
}
if (-not $reviewFull) { throw "Review record not found inside the repository: $ReviewPath" }
$reviewRelative = ConvertTo-RelativePath -Root $script:Root -FullPath $reviewFull
$markdownBytes = [System.IO.File]::ReadAllBytes($reviewFull)
$markdown = [System.Text.Encoding]::UTF8.GetString($markdownBytes)

$reasons = [System.Collections.Generic.List[object]]::new()
$verdictMatches = [regex]::Matches($markdown, '(?m)^Verdict:[ \t]*(Pass-With-Findings|Pass|Fail)[ \t]*\r?$')
$verdict = $null
if ($verdictMatches.Count -eq 1) { $verdict = $verdictMatches[0].Groups[1].Value }
else {
    $code = if ($verdictMatches.Count -eq 0) { 'verdict-missing' } else { 'verdict-ambiguous' }
    $reasons.Add([ordered]@{ code = $code; message = 'The review has no single canonical Verdict line.' })
}

# Capture binding: only an explicit reference counts.
$captureDirectories = [System.Collections.Generic.List[string]]::new()
if ($reviewRelative -match "^$([regex]::Escape($CaptureRoot))/(\d{4}-\d{2}-\d{2})/([^/]+)/") {
    $captureDirectories.Add("$CaptureRoot/$($Matches[1])/$($Matches[2])")
}
else {
    $pattern = 'reviews[\\/]+code-reviews[\\/]+(\d{4}-\d{2}-\d{2})[\\/]+([A-Za-z0-9][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+)*)'
    foreach ($match in [regex]::Matches($markdown, $pattern)) {
        $directory = "$CaptureRoot/$($match.Groups[1].Value)/$($match.Groups[2].Value)"
        if (-not $captureDirectories.Contains($directory)) { $captureDirectories.Add($directory) }
    }
}

$capture = $null
if ($captureDirectories.Count -eq 1) {
    $directory = $captureDirectories[0]
    $stateFile = Get-ConfinedFile -Root $script:Root -Relative "$directory/review-state.json"
    if ($stateFile) {
        try {
            $coreState = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json -AsHashtable -Depth 64
            $snapshotPath = [string]$coreState['snapshotPath']
            if ($coreState['schemaVersion'] -eq 1 -and $snapshotPath -match '^snapshots/[A-Za-z0-9._-]+/snapshot\.json$') {
                $manifestFile = Get-ConfinedFile -Root $script:Root -Relative "$directory/$snapshotPath"
                if ($manifestFile) {
                    $manifestBytes = [System.IO.File]::ReadAllBytes($manifestFile)
                    $snapshot = [System.Text.Encoding]::UTF8.GetString($manifestBytes) | ConvertFrom-Json -AsHashtable -Depth 64
                    if ($snapshot['schemaVersion'] -eq 1 -and $null -ne $snapshot['files']) {
                        $capture = @{
                            Directory = $directory; State = $coreState; Snapshot = $snapshot
                            ManifestRef = "$directory/$snapshotPath"; ManifestDigest = "sha256:$(Get-Sha256 $manifestBytes)"
                        }
                    }
                }
            }
        }
        catch {
            Write-Verbose "Capture could not be read: $($_.Exception.Message)"
        }
    }
    if (-not $capture) { $reasons.Add([ordered]@{ code = 'capture-invalid'; message = 'The referenced code-review capture could not be read.' }) }
}
elseif ($captureDirectories.Count -gt 1) {
    $reasons.Add([ordered]@{ code = 'capture-ambiguous'; message = 'The review references more than one capture, so none is bound.' })
}
else {
    $reasons.Add([ordered]@{ code = 'capture-not-referenced'; message = 'The review did not record a Code Review capture, so the diff and coverage are not assessed.' })
}

$captureVerdicts = @{ approve = 'Pass'; approve_with_comments = 'Pass-With-Findings'; request_changes = 'Fail' }
$captureVerdict = if ($capture) { $captureVerdicts[[string]$capture.State['outcome']] }
if ($captureVerdict) {
    if (-not $verdict -and $verdictMatches.Count -eq 0) {
        $verdict = $captureVerdict
        [void]$reasons.RemoveAll({ param($item) $item.code -eq 'verdict-missing' })
        $reasons.Add([ordered]@{ code = 'verdict-from-capture'; message = 'The review has no Verdict line, so the captured Code Review outcome is shown.' })
    }
    elseif ($verdict -and $verdict -ne $captureVerdict) {
        $reasons.Add([ordered]@{ code = 'verdict-differs-from-capture'; message = "The captured Code Review outcome ($captureVerdict) differs from the review verdict." })
    }
}

$reviewDirectory = Split-Path -Parent $reviewFull
$bases = @($reviewDirectory, $squadFull, $script:Root)
$inputs = Get-ReviewInput -Markdown $markdown
$script:MissingInputs = [System.Collections.Generic.List[string]]::new()
$explicitInputs = @{ Plan = $PlanPath; Research = $ResearchPath; Changes = $ChangesPath; 'Acceptance Criteria' = $AcceptancePath; 'Council Conditions' = $ConditionPath }
$token = '(?<![A-Za-z0-9_])(?:\.\./)*(?:\.copilot-tracking/)?(?:[A-Za-z0-9._-]+/)*'
$patterns = @{
    Plan     = "$token(?<=/|^|[\s(``])plans/[A-Za-z0-9._/-]+\.md"
    Research = "$token(?<=/|^|[\s(``])research/[A-Za-z0-9._/-]+\.md"
    Changes  = "$token(?<=/|^|[\s(``])changes/[A-Za-z0-9._/-]+\.md"
}
if ($markdown -match '(?i)council') { $patterns['Council Conditions'] = "${token}decisions\.md" }
# Named inputs win; cited paths only fill the categories nobody named.
$refs = @{}
foreach ($key in $explicitInputs.Keys) {
    $named = if (@($explicitInputs[$key] | Where-Object { $_ }).Count) { $explicitInputs[$key] } else { $inputs[$key] }
    # Statement assignments: an if-expression would unroll a single reference into a string.
    if ($named) { $refs[$key] = [string[]]@(Resolve-InputPath -Values $named -Bases $bases | Select-Object -Unique -First 5) }
    elseif ($patterns.ContainsKey($key)) { $refs[$key] = Get-CitedReference -Markdown $markdown -Pattern $patterns[$key] -Bases $bases }
    else { $refs[$key] = [string[]]@() }
}
if ($script:MissingInputs.Count) {
    $reasons.Add([ordered]@{ code = 'input-missing'; message = (ConvertTo-Text "Named review inputs were not found: $($script:MissingInputs -join ', ')" 300) })
}
$traceStatus = if ($refs.Plan.Count -gt 0 -and $refs.Changes.Count -gt 0) { 'linked' }
elseif (@($refs.Values | Where-Object { $_.Count -gt 0 }).Count -gt 0) { 'partial' }
else { 'not-assessed' }
$trace = [ordered]@{
    status = $traceStatus; researchRefs = @($refs.Research); planRefs = @($refs.Plan)
    conditionRefs = @($refs.'Council Conditions'); implementationRefs = @($refs.Changes); acceptanceRefs = @($refs.'Acceptance Criteria')
}

$head = $null
if (Get-Command -Name git -CommandType Application -ErrorAction SilentlyContinue) {
    $gitHead = & git -C $script:Root rev-parse --verify HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $gitHead) { $head = Get-Sha ([string]$gitHead).Trim() }
}
$declared = @{}
foreach ($entry in @(@{ Name = 'Base'; Value = $BaseSha }, @{ Name = 'Head'; Value = $HeadSha })) {
    $value = if ($entry.Value) { $entry.Value } elseif ($inputs[$entry.Name]) { [string]@($inputs[$entry.Name])[0] } else { '' }
    if (-not $value) { continue }
    $declared[$entry.Name] = Resolve-Commit $value
    if (-not $declared[$entry.Name]) {
        $reasons.Add([ordered]@{ code = 'input-missing'; message = (ConvertTo-Text "The $($entry.Name.ToLowerInvariant()) commit could not be resolved: $value" 300) })
    }
}

$repositoryId = Split-Path -Leaf $script:Root
$target = [ordered]@{ kind = 'unknown'; id = $repositoryId; repositoryId = $repositoryId; baseSha = $null; headSha = $null; mergeBaseSha = $null; selectionFingerprint = $null; basis = 'hand-off' }
$areas = [System.Collections.Generic.List[object]]::new()
$findings = @()
$omissions = [System.Collections.Generic.List[object]]::new()
$changeReasons = [System.Collections.Generic.List[object]]::new()
$captureRef = $null
$status = 'unavailable'

if ($capture) {
    $coreState = $capture.State
    $snapshot = $capture.Snapshot
    $files = @{}
    foreach ($file in @($snapshot['files'])) { $files[[string]$file['id']] = $file }
    $pathOf = {
        param($Id)
        $file = $files[[string]$Id]
        if ($file -and $file['newPath']) { [string]$file['newPath'] } elseif ($file -and $file['oldPath']) { [string]$file['oldPath'] } else { [string]$Id }
    }

    $coreTarget = $snapshot['target']
    $kinds = @{ pr = 'pr'; branch = 'branch'; commit = 'commit'; local = 'worktree'; selected = 'selection' }
    if ($coreTarget) {
        $provider = $coreTarget['provider']
        $target.kind = if ($kinds.ContainsKey([string]$coreTarget['kind'])) { $kinds[[string]$coreTarget['kind']] } else { 'unknown' }
        $target.baseSha = Get-Sha $coreTarget['base']
        $target.headSha = Get-Sha $coreTarget['head']
        $target.mergeBaseSha = Get-Sha $coreTarget['mergeBase']
        if ($target.kind -in @('worktree', 'selection')) { $target.selectionFingerprint = ConvertTo-Text $coreTarget['fingerprint'] 80 }
        if ($provider -is [System.Collections.IDictionary] -and $provider['repository']) { $target.repositoryId = ConvertTo-Text $provider['repository'] 200 }
        $providerId = if ($provider -is [System.Collections.IDictionary]) { @($provider['id'], $provider['number']) | Where-Object { $_ } | Select-Object -First 1 }
        $target.id = ConvertTo-Text ($(if ($providerId) { $providerId } elseif ($target.headSha) { $target.headSha } else { $target.kind })) 200
        $target.basis = 'captured'
    }

    foreach ($reason in @($coreState['reasons']) | Where-Object { $_ } | Select-Object -First 9) {
        $changeReasons.Add([ordered]@{ id = [string]$reason['id']; title = (ConvertTo-Text $reason['title'] 100); why = (ConvertTo-Text $reason['why'] 400); fileIds = @($reason['fileIds'] | ForEach-Object { [string]$_ }) })
    }
    foreach ($area in @($coreState['areas']) | Where-Object { $_ }) {
        $fileIds = @($area['fileIds'] | ForEach-Object { [string]$_ })
        $reason = $changeReasons | Where-Object { @($_.fileIds | Where-Object { $fileIds -contains $_ }).Count -gt 0 } | Select-Object -First 1
        $areas.Add([ordered]@{
                id = [string]$area['id']
                label = ConvertTo-Text ($(if ($area['title']) { $area['title'] } else { $area['id'] })) 160
                fileIds = $fileIds
                paths = @($fileIds | ForEach-Object { & $pathOf $_ })
                reason = $(if ($reason) { $reason.why } elseif ($area['summary']) { ConvertTo-Text $area['summary'] 400 } else { $null })
                status = Get-AreaStatus -AreaId ([string]$area['id']) -FileIds $fileIds -WorkItems @($coreState['workItems'])
                trace = $trace
            })
    }
    if ($areas.Count -eq 0) {
        $allIds = @($snapshot['files'] | ForEach-Object { [string]$_['id'] })
        $areas.Add([ordered]@{ id = 'captured'; label = 'Captured files'; fileIds = $allIds; paths = @($allIds | ForEach-Object { & $pathOf $_ }); reason = $null; status = 'not-assessed'; trace = $trace })
    }

    $coreFindings = @($coreState['findings']) | Where-Object { $_ } | Select-Object -First 1000
    $index = 0
    $findings = @(foreach ($finding in $coreFindings) {
            $anchors = @($finding['anchors']) | Where-Object { $_ }
            $anchor = $anchors | Where-Object { $_['side'] -in @('old', 'new') -and $null -ne $_['startLine'] } | Select-Object -First 1
            $fileId = if ($anchor) { [string]$anchor['fileId'] } elseif ($anchors) { [string]@($anchors)[0]['fileId'] } else { $null }
            $area = if ($fileId) { $areas | Where-Object { $_.fileIds -contains $fileId } | Select-Object -First 1 }
            [ordered]@{
                id = $(if ($finding['id']) { [string]$finding['id'] } else { "core-$index" })
                areaId = $(if ($area) { $area.id } else { $null })
                severity = $(if (Get-Severity $finding['severity']) { Get-Severity $finding['severity'] } else { 'Low' })
                label = ConvertTo-Text $finding['claim']
                category = $(if ($finding['vector']) { [string]$finding['vector'] } else { $null })
                pack = $null
                disposition = $(if ($finding['disposition']) { [string]$finding['disposition'] } else { $null })
                location = $(if ($fileId) { [ordered]@{ path = (& $pathOf $fileId); line = $(if ($anchor) { [int]$anchor['startLine'] } else { $null }) } } else { $null })
                anchor = $(if ($anchor) { [ordered]@{ fileId = $fileId; hunkId = [string]$anchor['hunkId']; side = [string]$anchor['side']; line = [int]$anchor['startLine'] } } else { $null })
            }
            $index++
        })

    foreach ($file in @($snapshot['files']) | Where-Object { $_['omission'] }) {
        $kind = if ([string]$file['omission'] -match '(?i)budget') { 'capped' } else { 'unsupported' }
        $omissions.Add([ordered]@{ fileId = [string]$file['id']; path = (& $pathOf $file['id']); kind = $kind })
    }

    $status = switch ([string]$coreState['status']) { 'completed' { 'complete' } 'incomplete' { 'incomplete' } default { 'pending' } }
    $captureRef = [ordered]@{
        schemaVersion = 1
        captureId = [string]$snapshot['snapshotId']
        reviewId = [string]$snapshot['reviewId']
        fingerprint = ConvertTo-Text $coreTarget['fingerprint'] 80
        manifestDigest = $capture.ManifestDigest
        capturedAt = ConvertTo-Text $snapshot['capturedAt'] 40
        manifestRef = $capture.ManifestRef
        stateRef = "$($capture.Directory)/review-state.json"
        stateRevision = $coreState['revision']
    }
}
else {
    $findings = Get-MarkdownFinding -Markdown $markdown
    $paths = @($findings | ForEach-Object { if ($_.location) { $_.location.path } } | Select-Object -Unique)
    $number = 0
    foreach ($path in $paths) {
        $areas.Add([ordered]@{ id = "file-$number"; label = $path; fileIds = @(); paths = @($path); reason = $null; status = 'not-assessed'; trace = $trace })
        $number++
    }
}

if (-not $capture) {
    if ($declared['Head']) {
        $target.headSha = $declared['Head']
        if ($declared['Base'] -and $declared['Base'] -ne $declared['Head']) { $target.kind = 'branch' }
        $target.id = $declared['Head']
        $target.basis = 'declared'
    }
    else { $target.headSha = $head }
    $target.baseSha = $declared['Base']
}
elseif ($declared['Head'] -and $target.headSha -and $declared['Head'] -ne $target.headSha) {
    $reasons.Add([ordered]@{ code = 'capture-head-differs'; message = 'The captured diff is not of the declared head commit.' })
}
if ($PullRequest -gt 0) {
    $target.kind = 'pr'
    $target.id = "$PullRequest"
    if ($Repository) { $target.repositoryId = ConvertTo-Text $Repository 200 }
}
$observation = $null
if ($head) {
    $observation = [ordered]@{ sameTargetId = $target.id; headSha = $head; observedAt = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); basis = 'local-ref' }
}

$origin = 'interactive'
$squadState = Get-ConfinedFile -Root $script:Root -Relative "$squadRelative/state.json"
if ($squadState) {
    try {
        $parsedState = Get-Content -LiteralPath $squadState -Raw | ConvertFrom-Json -AsHashtable -Depth 16
        if ($parsedState['trigger']) { $origin = 'watch' }
    }
    catch {
        Write-Verbose "state.json could not be read: $($_.Exception.Message)"
    }
}

$reviewId = 'r-' + (Get-Sha256 ([System.Text.Encoding]::UTF8.GetBytes($reviewRelative))).Substring(0, 12)
$runSlug = ($RunId -replace '[^A-Za-z0-9._-]+', '-').Trim('-', '.')
if (-not $runSlug) { $runSlug = 'run' }
if ($runSlug.Length -gt 80) { $runSlug = $runSlug.Substring(0, 80) }
$recordFull = Join-Path $squadFull "reviews/$runSlug/$reviewId/review-record.json"
$recordRelative = ConvertTo-RelativePath -Root $script:Root -FullPath $recordFull
$digest = "sha256:$(Get-Sha256 $markdownBytes)"

$record = [ordered]@{
    schemaVersion = 1
    runId = $RunId
    topicId = $null
    reviewId = $reviewId
    revision = 1
    origin = $origin
    createdAt = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    source = [ordered]@{
        markdownRef = $reviewRelative
        markdownDigest = $digest
        historyRef = "$squadRelative/history/Squad Reviewer.md#turn-$Turn"
        captureRef = $(if ($captureRef) { $captureRef.stateRef } else { $null })
    }
    captureRef = $captureRef
    target = $target
    observation = $observation
    verdict = $verdict
    status = $status
    reasons = @($reasons)
    trace = $trace
    changeReasons = @($changeReasons)
    areas = @($areas)
    omissions = @($omissions)
    findings = @($findings)
}

# A hand-off head moves with the checkout, so only inputs that were named or captured refresh a record.
function Get-RecordKey {
    param($Value)
    $previousCapture = $Value['captureRef']
    $previousTarget = $Value['target']
    $previousTrace = $Value['trace']
    @(
        $Value['source']['markdownDigest']
        if ($previousCapture) { "$($previousCapture['manifestDigest'])|$($previousCapture['stateRevision'])" }
        if ($previousTarget -and $previousTarget['basis'] -eq 'declared') { "$($previousTarget['baseSha'])..$($previousTarget['headSha'])" }
        if ($previousTarget -and $previousTarget['kind'] -eq 'pr') { "pr:$($previousTarget['id'])" }
        if ($previousTrace) { foreach ($name in 'researchRefs', 'planRefs', 'conditionRefs', 'implementationRefs', 'acceptanceRefs') { @($previousTrace[$name]) -join ',' } }
    ) -join '|'
}

if (Test-Path -LiteralPath $recordFull -PathType Leaf) {
    try {
        $previous = Get-Content -LiteralPath $recordFull -Raw | ConvertFrom-Json -AsHashtable -Depth 32
        if ((Get-RecordKey $previous) -eq (Get-RecordKey $record)) {
            Write-Output ([ordered]@{ status = 'unchanged'; path = $recordRelative } | ConvertTo-Json -Compress)
            return
        }
        $record.revision = [int]$previous['revision'] + 1
    }
    catch {
        throw "Existing record at $recordRelative is unreadable; refusing to replace it. $($_.Exception.Message)"
    }
}

$recordDirectory = Split-Path -Parent $recordFull
[void](New-Item -ItemType Directory -Path $recordDirectory -Force)
if (-not (Test-LinkFree -Root $script:Root -FullPath $recordDirectory)) { throw 'Refusing to write a review record through a link.' }
$temporary = "$recordFull.$([guid]::NewGuid().ToString('N')).tmp"
try {
    [System.IO.File]::WriteAllText($temporary, (($record | ConvertTo-Json -Depth 20) + "`n"), [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::Move($temporary, $recordFull, $true)
}
finally {
    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
}

Write-Output ([ordered]@{ status = 'written'; path = $recordRelative; revision = $record.revision; verdict = $verdict; captureBound = [bool]$captureRef } | ConvertTo-Json -Compress)
