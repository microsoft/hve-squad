#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Cold, bounded discovery of possible local learning evidence.
.DESCRIPTION
    Default invocation reads bounded source windows without writing. -Stage
    (or legacy -Checkpoint) holds the shared writer lock, extracts only
    independently verifiable verdict, handoff fix and accepted correction
    events, stages sanitized candidates and advances bounded byte cursors.
    Memory, wiki and raw review prose are inventory only, never authority.
#>
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [string]$RepoRoot,
    [string]$MemoryRoot = '/memories/repo',
    [ValidateRange(1, 16)][int]$MaxFiles = 8,
    [ValidateRange(1024, 65536)][int]$MaxBytes = 16384,
    [switch]$Stage,
    [switch]$Checkpoint,
    [ValidateRange(1, 120)][int]$LockTimeoutSeconds = 30
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force

function Get-LearningCanonicalPath {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $root = [IO.Path]::GetPathRoot($full)
    $current = $root
    foreach ($part in @($full.Substring($root.Length) -split '[\\/]' | Where-Object { $_ })) {
        $candidate = Join-Path $current $part
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction SilentlyContinue
        if ($null -eq $item) { $current = $candidate; continue }
        $current = $item.FullName
        $target = $item.ResolveLinkTarget($true)
        if ($null -ne $target) { $current = $target.FullName }
    }
    $current.TrimEnd('\', '/')
}

function Get-SafeFiles {
    param([string]$Path, [string]$Pattern, [int]$Limit)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return @() }
    if (((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { return @() }
    $files = [Collections.Generic.List[string]]::new()
    $examined = 0
    foreach ($file in [IO.Directory]::EnumerateFiles($Path, $Pattern, [IO.SearchOption]::TopDirectoryOnly)) {
        if (++$examined -gt (2 * $Limit)) { break }
        if (-not ((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $files.Add($file)
            if ($files.Count -ge $Limit) { break }
        }
    }
    @($files | Sort-Object)
}
function Read-SafeWindow {
    param([string]$Path, [long]$Offset, [int]$Length)
    if ($Length -le 0) { return [pscustomobject]@{ text = ''; bytes = 0; eof = $false } }
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        [void]$stream.Seek($Offset, [IO.SeekOrigin]::Begin)
        $buffer = [byte[]]::new($Length)
        $read = 0
        while ($read -lt $Length) {
            $next = $stream.Read($buffer, $read, $Length - $read)
            if ($next -eq 0) { break }
            $read += $next
        }
        $complete = $Offset + $read -eq $stream.Length
        $usable = $read
        if (-not $complete) {
            while ($usable -gt 0 -and $buffer[$usable - 1] -ne 10) { $usable-- }
        }
        [pscustomobject]@{
            text = [Text.UTF8Encoding]::new($false, $true).GetString($buffer, 0, $usable)
            bytes = $usable; eof = $complete
        }
    } finally { $stream.Dispose() }
}

function Get-CompleteSections {
    param([string]$Text, [string]$Prefix, [bool]$EndOfFile)
    $headings = @([regex]::Matches($Text, "(?m)^$Prefix [^\r\n]+\r?\n"))
    $result = [Collections.Generic.List[object]]::new()
    $cursorChars = if ($headings.Count) { $headings[0].Index } else { $Text.Length }
    for ($i = 0; $i -lt $headings.Count; $i++) {
        if ($i -eq $headings.Count - 1 -and -not $EndOfFile) { break }
        $end = if ($i -lt $headings.Count - 1) { $headings[$i + 1].Index } else { $Text.Length }
        $result.Add([pscustomobject]@{
            text = $Text.Substring($headings[$i].Index, $end - $headings[$i].Index)
            start = [Text.Encoding]::UTF8.GetByteCount($Text.Substring(0, $headings[$i].Index))
        })
        $cursorChars = $end
    }
    [pscustomobject]@{ sections = @($result); consumed = [Text.Encoding]::UTF8.GetByteCount($Text.Substring(0, $cursorChars)) }
}

function Get-VerdictSignal {
    param([string]$Section)
    $header = [regex]::Match($Section, '^## Council Verdict (?<time>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)) (?<topic>[a-z0-9][a-z0-9-]*)\r?\n')
    if (-not $header.Success) { return $null }
    $label = [regex]::Match($Section, '(?m)^\* Verdict: (?<label>Stop|Go-With-Conditions)\r?$')
    if (-not $label.Success -or $Section -cnotmatch '(?m)^### Findings by Role\r?$') { return $null }
    foreach ($row in [regex]::Matches($Section, '(?m)^\| (?<role>[a-z][a-z0-9-]*) \| (?<verdict>Approve|Conditional|Concern|Block) \| Risk: (?<risk>Low|Medium|High) \| (?<blocking>[^|\r\n]*) \| (?<conditions>[^|\r\n]*) \| [^|\r\n]*\|\r?$')) {
        $signal = if ($label.Groups['label'].Value -eq 'Stop' -and
            ($row.Groups['verdict'].Value -eq 'Block' -or $row.Groups['risk'].Value -eq 'High' -or
                $row.Groups['blocking'].Value.Trim() -ne '—')) {
            if ($row.Groups['blocking'].Value.Trim() -ne '—') { $row.Groups['blocking'].Value.Trim() }
            else { $row.Groups['conditions'].Value.Trim() }
        } elseif ($label.Groups['label'].Value -eq 'Go-With-Conditions') {
            $row.Groups['conditions'].Value.Trim()
        } else { '' }
        if ($signal -and $signal -ne '—' -and (Test-SquadLearningText -Text $signal -MaxBytes 512).safe) {
            $heading = "Council Verdict $($header.Groups['time'].Value) $($header.Groups['topic'].Value)"
            $anchor = (($heading.ToLowerInvariant() -replace '[^\p{L}\p{Nd}_ -]', '') -replace ' +', '-')
            return [pscustomobject]@{
                kind = $(if ($label.Groups['label'].Value -eq 'Stop') { 'stop' } else { 'condition' })
                role = $row.Groups['role'].Value; text = $signal
                identity = "$($script:DecisionRefPrefix)#$anchor|$($row.Groups['role'].Value)"
            }
        }
    }
    return $null
}

function Get-AcceptanceSignal {
    param([string]$Section, [long]$Offset)
    $heading = [regex]::Match($Section, '^## Human Accepted Review Correction (?<time>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ) (?<topic>[a-z0-9][a-z0-9-]*)\r?\n')
    if (-not $heading.Success) { return $null }
    $ref = [regex]::Match($Section, '(?m)^\* Review Ref: (?<value>[^\r\n]+)\r?$')
    $digest = [regex]::Match($Section, '(?m)^\* Correction Digest: (?<value>sha256:[0-9a-f]{64})\r?$')
    $turn = [regex]::Match($Section, '(?m)^\* Turn: (?<value>[1-9][0-9]*)\r?$')
    $role = [regex]::Match($Section, '(?m)^\* Owner Role: (?<value>[a-z][a-z0-9-]{0,63})\r?$')
    if (-not ($ref.Success -and $digest.Success -and $turn.Success -and $role.Success)) { return $null }
    $number = 0L
    if (-not [long]::TryParse($turn.Groups['value'].Value, [ref]$number)) { return $null }
    $name = "Human Accepted Review Correction $($heading.Groups['time'].Value) $($heading.Groups['topic'].Value)"
    $anchor = (($name.ToLowerInvariant() -replace '[^\p{L}\p{Nd}_ -]', '') -replace ' +', '-')
    $decisionRef = "$($script:DecisionRefPrefix)#$anchor"
    $evidence = [ordered]@{
        schemaVersion = '1.0'; kind = 'accepted-correction'; decisionRef = $decisionRef
        reviewRef = $ref.Groups['value'].Value; correctionDigest = $digest.Groups['value'].Value
        ownerRole = $role.Groups['value'].Value; turn = $number
        eventIdentity = "$decisionRef|$($ref.Groups['value'].Value)|$($digest.Groups['value'].Value)|$number|$($role.Groups['value'].Value)"
    }
    if ($null -eq (Test-SquadLearningAcceptanceEvidence -SquadRoot $SquadRoot -Evidence $evidence -LedgerOffset $Offset)) { return $null }
    [pscustomobject]@{ evidence = $evidence; topic = $heading.Groups['topic'].Value }
}

function Get-HandoffSignal {
    param([string]$Section, [long]$Offset)
    $header = [regex]::Match($Section, '^### \d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d) Coordinator hand-off, turn (?<turn>[1-9][0-9]*)\r?\n')
    if (-not $header.Success -or $Section -cnotmatch "(?m)^\* Turn: $($header.Groups['turn'].Value)\r?$") { return $null }
    $marker = @([regex]::Matches($Section, '(?m)^\* Learning Fix Evidence: (?<json>\{[^\r\n]+\})\r?$'))
    if ($marker.Count -ne 1) { return $null }
    try {
        $document = [Text.Json.JsonDocument]::Parse($marker[0].Groups['json'].Value)
        try {
            $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($property in $document.RootElement.EnumerateObject()) {
                if (-not $seen.Add($property.Name)) { return $null }
            }
        } finally { $document.Dispose() }
        $evidence = ConvertFrom-Json -AsHashtable -InputObject $marker[0].Groups['json'].Value
        if (-not (Test-SquadLearningFixEvidence -SquadRoot $SquadRoot -Evidence $evidence)) { return $null }
        [pscustomobject]@{ evidence = $evidence; identity = "history/Squad Scribe.md|$($header.Groups['turn'].Value)|$Offset|$($evidence.checkId)" }
    } catch { return $null }
}

$lock = $null
try {
    $SquadRoot = Get-LearningCanonicalPath $SquadRoot
    if (-not (Test-Path -LiteralPath (Join-Path $SquadRoot 'team.md') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $SquadRoot 'state.json') -PathType Leaf) -or
        (Test-Path -LiteralPath (Join-Path $SquadRoot 'federation.md'))) { throw 'unsupported-root' }
    if (-not $RepoRoot) {
        $normalized = $SquadRoot.Replace('\', '/')
        $index = $normalized.IndexOf('/.copilot-tracking/', [StringComparison]::OrdinalIgnoreCase)
        if ($index -lt 0) { throw 'unsupported-root' }
        $RepoRoot = $SquadRoot.Substring(0, $index)
    }
    $RepoRoot = [IO.Path]::GetFullPath($RepoRoot)
    $normalizedRoot = $SquadRoot.Replace('\', '/')
    if (-not $normalizedRoot.StartsWith($RepoRoot.TrimEnd('\', '/').Replace('\', '/') + '/.copilot-tracking/squad',
            [StringComparison]::OrdinalIgnoreCase) -or
        $normalizedRoot -cnotmatch '(?i)/\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?$') { throw 'unsupported-root' }
    $write = $Stage -or $Checkpoint
    if ($write) {
        $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($SquadRoot.ToLowerInvariant()))).Substring(0, 16)
        $deadline = [DateTime]::UtcNow.AddSeconds($LockTimeoutSeconds)
        do {
            try { $lock = [IO.FileStream]::new((Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
            catch [IO.IOException] {
                if ([DateTime]::UtcNow -gt $deadline) { throw 'lock-unavailable' }
                Start-Sleep -Milliseconds 100
            }
        } while ($null -eq $lock)
    }
    $state = Read-SquadLearningCandidateState -SquadRoot $SquadRoot
    $cursors = @{}
    # A moved clone or a lost key leaves state no key can verify: read from the
    # start, and -Stage starts the root's private state over once.
    $keyRotated = $false
    if ($null -ne $state) {
        try {
            $key = Get-LearningPrivateKey -SquadRoot $SquadRoot -ExistingOnly
            $keyRotated = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($key)).Substring(0, 32).ToLowerInvariant() -cne $state.keyId
        } catch {
            if ($_.Exception.Message -cne 'key-unavailable') { throw }
            $keyRotated = $true
        }
    }
    if ($null -ne $state -and -not $keyRotated) {
        foreach ($watermark in $state.watermarks) {
            if ($watermark.eventKey -cne (Get-LearningDigest $key "cursor|$($watermark.sourceKind)|$($watermark.cursor)")) { throw 'candidate-invalid' }
            $cursors[$watermark.sourceKind] = $watermark.cursor
        }
    }
    $script:DecisionRefPrefix = $SquadRoot.Replace('\', '/').Substring($RepoRoot.Replace('\', '/').TrimEnd('/').Length + 1) + '/decisions.md'
    $groups = @(
        [pscustomobject]@{ kind = 'verdict'; files = @(Join-Path $SquadRoot 'decisions.md') },
        [pscustomobject]@{ kind = 'handoff'; files = @(Join-Path $SquadRoot 'history/Squad Scribe.md') },
        [pscustomobject]@{ kind = 'review-correction'; files = @(Get-SafeFiles -Path (Join-Path $RepoRoot '.copilot-tracking/reviews') -Pattern '*.md' -Limit $MaxFiles) },
        [pscustomobject]@{ kind = 'memory'; files = @(Get-SafeFiles -Path $MemoryRoot -Pattern 'squad-*.md' -Limit $MaxFiles) },
        [pscustomobject]@{ kind = 'portable-wiki'; files = @(Get-SafeFiles -Path (Join-Path $SquadRoot 'wiki') -Pattern '*.md' -Limit $MaxFiles) }
    )
    $counts = [ordered]@{}; $inspected = 0; $bytesRead = 0; $staged = 0
    $advances = @{}
    foreach ($group in $groups) {
        $count = 0
        $files = @($group.files | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
        $cursor = if ($cursors.ContainsKey($group.kind)) { [int]$cursors[$group.kind] } else { 0 }
        if ($group.kind -in @('verdict', 'handoff')) {
            if ($files.Count -gt 0 -and $inspected -lt $MaxFiles -and $bytesRead -lt $MaxBytes) {
                $file = $files[0]
                if (-not ((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    $remaining = $MaxBytes - $bytesRead
                    $length = (Get-Item -LiteralPath $file).Length
                    if ($cursor -gt $length) { throw 'source-truncated' }
                    $read = [Math]::Min($remaining, $length - $cursor)
                    if ($read -eq 0) {
                        $counts[$group.kind] = 0
                        $advances[$group.kind] = $cursor
                        continue
                    }
                    $window = Read-SafeWindow -Path $file -Offset $cursor -Length ([int]$read)
                    $sections = Get-CompleteSections -Text $window.text -Prefix $(if ($group.kind -eq 'verdict') { '##' } else { '###' }) -EndOfFile $window.eof
                    Write-Verbose "Cold $($group.kind) offset=$cursor length=$length read=$read usable=$($window.bytes) eof=$($window.eof) sections=$(@($sections.sections).Count) consumed=$($sections.consumed)"
                    if ($write) {
                        foreach ($section in $sections.sections) {
                            $offset = $cursor + $section.start
                            if ($group.kind -eq 'verdict') {
                                $signal = Get-VerdictSignal -Section $section.text
                                if ($null -ne $signal) {
                                    $outcome = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind verdict -SignalKind $signal.kind `
                                        -OwnerRole $signal.role -OriginMode autonomous -EvidenceText $signal.text -EventIdentity $signal.identity
                                }
                                else {
                                    $signal = Get-AcceptanceSignal -Section $section.text -Offset $offset
                                    if ($null -eq $signal) { continue }
                                    $outcome = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind review-correction -SignalKind accepted-correction `
                                        -OwnerRole $signal.evidence.ownerRole -OriginMode autonomous -EvidenceText $signal.topic `
                                        -EventIdentity $signal.evidence.eventIdentity -LearningEvidence $signal.evidence -LedgerOffset $offset
                                }
                            }
                            else {
                                $signal = Get-HandoffSignal -Section $section.text -Offset $offset
                                if ($null -eq $signal) { continue }
                                $outcome = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind handoff -SignalKind verified-fix `
                                    -OwnerRole developer -OriginMode autonomous -EvidenceText 'test' -EventIdentity $signal.identity
                            }
                            if ($outcome.learningStage.status -eq 'failed') { throw 'stage-unavailable' }
                            if ($outcome.learningStage.status -eq 'staged') { $staged++ }
                        }
                    }
                    # Charge the entire requested window, including a partial
                    # trailing line retained for the next invocation.
                    $bytesRead += [int]$read; $cursor += $sections.consumed; $count++; $inspected++
                }
            }
        }
        else {
            $limit = [Math]::Min($files.Count, [Math]::Min(2, [Math]::Max(0, $MaxFiles - $inspected)))
            for ($offset = 0; $offset -lt $limit -and $files.Count -gt 0 -and $bytesRead -lt $MaxBytes; $offset++) {
                $file = $files[($cursor + $offset) % $files.Count]
                if (((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
                $length = [Math]::Min(2048, [Math]::Min((Get-Item -LiteralPath $file).Length, $MaxBytes - $bytesRead))
                $window = Read-SafeWindow -Path $file -Offset 0 -Length ([int]$length)
                $bytesRead += [int]$length
                $inspected++
                if ($group.kind -eq 'portable-wiki') {
                    $header = $window.text.Substring(0, [Math]::Min(1024, $window.text.Length))
                    if ($header -notmatch '(?ms)\A---\r?\n(?:(?!---\s*$).*\r?\n)*?portable:\s*true\s*\r?\n') { continue }
                }
                $count++
            }
            $cursor = if ($files.Count) { ($cursor + $offset) % $files.Count } else { 0 }
        }
        $counts[$group.kind] = $count
        $advances[$group.kind] = $cursor
    }
    # Accepted decisions share the append-only decision ledger's byte cursor;
    # review files themselves are read-only references, not event authority.
    $advances['review-correction'] = $advances['verdict']
    if ($write) {
        $key = Get-LearningPrivateKey -SquadRoot $SquadRoot
        $keyId = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($key)).Substring(0, 32).ToLowerInvariant()
        $now = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        $state = Read-SquadLearningCandidateState -SquadRoot $SquadRoot
        if ($null -ne $state -and $state.keyId -cne $keyId) {
            Reset-SquadLearningPrivateState -SquadRoot $SquadRoot
            $state = $null; $keyRotated = $true
        }
        if ($null -eq $state) {
            $state = [ordered]@{ schemaVersion = '1.0'; generation = 0; updatedAt = $now; keyId = $keyId
                watermarks = @(); seenSignals = @(); candidates = @() }
        }
        if ($state.generation -ge [int]::MaxValue) { throw 'candidate-invalid' }
        # Cold compaction never evicts a live interactive candidate. Preserve
        # dismissed/promoted dedupe until its original, non-extendable expiry.
        $retained = @()
        $seen = @($state.seenSignals | Where-Object { (Test-LearningUtc $_.expiresAt) -gt [DateTimeOffset]::UtcNow })
        foreach ($candidate in $state.candidates) {
            $expires = Test-LearningUtc $candidate.expiresAt
            if ($expires -le [DateTimeOffset]::UtcNow) { continue }
            if ($candidate.status -in @('dismissed', 'promoted', 'expired')) {
                if (@($seen | Where-Object dedupeKey -CEQ $candidate.dedupeKey).Count -eq 0) {
                    $seen += [ordered]@{ dedupeKey = $candidate.dedupeKey; expiresAt = $candidate.expiresAt }
                }
            }
            else { $retained += $candidate }
        }
        if ($seen.Count -gt 64) { throw 'candidate-capacity' }
        $state.candidates = @($retained)
        $state.seenSignals = @($seen)
        $marks = @($state.watermarks | Where-Object { $_.sourceKind -cnotin @($groups | ForEach-Object kind) })
        foreach ($group in $groups) {
            $marks += [ordered]@{ sourceKind = $group.kind; cursor = [int]$advances[$group.kind]
                eventKey = Get-LearningDigest $key "cursor|$($group.kind)|$($advances[$group.kind])" }
        }
        $state.watermarks = @($marks); $state.updatedAt = $now; $state.generation++
        Write-LearningState -SquadRoot $SquadRoot -State $state
    }
    $report = [ordered]@{ schemaVersion = '1.0'; status = 'inspected'; filesRead = $inspected; bytesRead = $bytesRead
        bySource = $counts; nextCursors = $advances; staged = $staged; checkpointed = [bool]$write }
    if ($keyRotated) { $report.reasonCode = 'key-rotated' }
    $report | ConvertTo-Json -Compress -Depth 6
}
catch {
    Write-Verbose "Cold discovery refusal type: $($_.Exception.GetType().Name)"
    [Console]::Error.WriteLine('Get-SquadLearningCandidates: local discovery unavailable; source files were not changed.')
    exit 2
}
finally { if ($null -ne $lock) { $lock.Dispose() } }
