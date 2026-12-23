#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Previews or explicitly writes one locally reviewed v1.0 learning entry.
.DESCRIPTION
    Never contacts a provider, runs git/gh or grants a remote approval. Preview
    binds the action, paths and exact UTF-8 bytes; -Write requires a separate
    local human confirmation of that digest and byte count. Publication needs
    new action-specific human gates and maintainer/tenant moderation. Action
    project writes a tracked .github/squad-learnings/entries file that rides in
    the feature pull request; action local writes a private squad-root entry.
#>
[CmdletBinding(DefaultParameterSetName = 'Payload')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Payload')][string]$PayloadPath,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string]$CandidateId,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string]$SquadRoot,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string]$Slug,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string]$SourceContext,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string[]]$Profiles,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string[]]$Packs,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string[]]$Roles,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string]$DateAdded,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')][string]$LastVerified,
    [Parameter(Mandatory, ParameterSetName = 'Candidate')]
    [string]$Scope,
    [Parameter(ParameterSetName = 'Candidate')][string[]]$Supersedes = @(),
    [Parameter(ParameterSetName = 'Candidate')][string]$Body,
    [Parameter(Mandatory, ParameterSetName = 'Bootstrap')][switch]$Bootstrap,
    [Parameter(Mandatory)][string]$DestinationRoot,
    [string]$Action = 'local',
    [switch]$Write,
    [switch]$Confirmed,
    [switch]$Stop,
    [string]$ExpectedDigest,
    [string]$ExpectedBytes
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$utf8 = [Text.UTF8Encoding]::new($false, $true)
# Dot-sourcing binds the sanitizer's own parameters (Text, MaxBytes, Scope,
# Field) in this scope; keep the requested Candidate-mode scope.
$requestedScope = $Scope
. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1')
$Scope = $requestedScope

function Deny-Learning {
    param([string]$Code)
    throw $Code
}

function Assert-UnlinkedRoot {
    param([string]$Path, [switch]$AllowMissing)
    if (-not [IO.Path]::IsPathFullyQualified($Path) -or $Path -match '^(?:\\\\|//)') { Deny-Learning 'entry-path' }
    $current = [IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $current -PathType Container)) {
        # A first project entry may create its folder; every existing
        # ancestor must still be an unlinked directory.
        if (-not $AllowMissing -or (Test-Path -LiteralPath $current)) { Deny-Learning 'entry-path' }
        while ($current -and -not (Test-Path -LiteralPath $current)) { $current = [IO.Path]::GetDirectoryName($current) }
        if (-not $current -or -not (Test-Path -LiteralPath $current -PathType Container)) { Deny-Learning 'entry-path' }
    }
    while ($current) {
        if (([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            Deny-Learning 'entry-path'
        }
        $parent = [IO.Path]::GetDirectoryName($current)
        if (-not $parent -or $parent -eq $current) { break }
        $current = $parent
    }
}

function Assert-PlainDate {
    param([string]$Date)
    $value = [datetime]::MinValue
    if ($Date -cnotmatch '^\d{4}-\d{2}-\d{2}$' -or
        -not [datetime]::TryParseExact($Date, 'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$value) -or
        $value -gt [datetime]::UtcNow.Date) { Deny-Learning 'entry-date' }
}

function Read-EntryPayload {
    param([string]$Path)
    if (-not [IO.Path]::IsPathFullyQualified($Path) -or $Path -match '^(?:\\\\|//)' -or
        -not (Test-Path -LiteralPath $Path -PathType Leaf) -or
        (Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Deny-Learning 'entry-payload'
    }
    Assert-UnlinkedRoot ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path)))
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -eq 0 -or $bytes.Length -gt 8192) { Deny-Learning 'entry-payload' }
    $text = $utf8.GetString($bytes)
    if ($text[0] -eq [char]0xfeff) { Deny-Learning 'entry-payload' }
    $document = [Text.Json.JsonDocument]::Parse($text)
    try {
        $root = $document.RootElement
        if ($root.ValueKind -ne [Text.Json.JsonValueKind]::Object) { Deny-Learning 'entry-payload' }
        $keys = @('schemaVersion', 'slug', 'scope', 'profiles', 'packs', 'roles', 'trigger',
            'rule', 'source_context', 'date_added', 'last_verified', 'supersedes')
        $found = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($property in $root.EnumerateObject()) {
            if (-not $found.Add($property.Name) -or $property.Name -cnotin ($keys + @('body'))) {
                Deny-Learning 'entry-payload'
            }
        }
        if (@($keys | Where-Object { -not $found.Contains($_) }).Count) { Deny-Learning 'entry-payload' }
        $payload = [ordered]@{}
        foreach ($key in $keys + @('body')) {
            if (-not $found.Contains($key)) { continue }
            $item = $root.GetProperty($key)
            if ($key -in @('profiles', 'packs', 'roles', 'supersedes')) {
                if ($item.ValueKind -ne [Text.Json.JsonValueKind]::Array) { Deny-Learning 'entry-payload' }
                $members = [Collections.Generic.List[string]]::new()
                foreach ($member in $item.EnumerateArray()) {
                    if ($member.ValueKind -ne [Text.Json.JsonValueKind]::String) { Deny-Learning 'entry-payload' }
                    $members.Add($member.GetString())
                }
                $payload[$key] = $members.ToArray()
            }
            else {
                if ($item.ValueKind -ne [Text.Json.JsonValueKind]::String) { Deny-Learning 'entry-payload' }
                $payload[$key] = $item.GetString()
            }
        }
        return $payload
    } finally { $document.Dispose() }
}

function Assert-LearningIdentity {
    param($Payload)
    if ($Payload.schemaVersion -cne '1.0' -or
        $Payload.slug -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $Payload.slug.Length -gt 64 -or
        $Payload.scope -cnotin @('local', 'tenant', 'upstream', 'project')) { Deny-Learning 'entry-identity' }
    $violation = Get-SquadLearningViolation -Value $Payload.slug -Scope (Get-SanitizeScope $Payload.scope)
    if ($violation) { Deny-Learning $violation }
    foreach ($key in @('profiles', 'packs', 'roles')) {
        $list = @($Payload[$key])
        if ($list.Count -lt 1 -or $list.Count -gt 16) { Deny-Learning 'entry-applicability' }
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($member in $list) {
            if ($member -cnotmatch '^[a-z][a-z0-9-]{0,63}$' -and $member -cne '*') {
                Deny-Learning 'entry-applicability'
            }
            $violation = Get-SquadLearningViolation -Value $member -Scope (Get-SanitizeScope $Payload.scope)
            if ($violation) { Deny-Learning $violation }
            if (-not $seen.Add($member)) { Deny-Learning 'entry-applicability' }
        }
        if ('*' -in $list -and $list.Count -ne 1) { Deny-Learning 'entry-applicability' }
    }
    $priorIds = @($Payload.supersedes)
    if ($priorIds.Count -gt 16) { Deny-Learning 'entry-supersession' }
    $prefix = $script:ScopePrefix[$Payload.scope]
    $seenIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($prior in $priorIds) {
        if ($prior -cnotmatch "^(?:$prefix-[0-9a-f]{32}|$(if ($prefix -in @('LL', 'PL')) { '(?!)' } else { "$prefix-[0-9]{3,}" }))$" -or
            -not $seenIds.Add($prior)) { Deny-Learning 'entry-supersession' }
    }
    Assert-PlainDate $Payload.date_added
    Assert-PlainDate $Payload.last_verified
    if ($Payload.last_verified -clt $Payload.date_added) { Deny-Learning 'entry-date' }
}

$script:ScopePrefix = @{ local = 'LL'; tenant = 'TL'; upstream = 'SL'; project = 'PL' }
# A project entry is sanitized like a private one; only upstream is stricter.
function Get-SanitizeScope {
    param([string]$Scope)
    if ($Scope -ceq 'project') { 'local' } else { $Scope }
}

function ConvertTo-YamlQuoted {
    param([string]$Value)
    ConvertTo-Json -InputObject $Value -Compress -Depth 3
}
function ConvertTo-YamlQuotedArray {
    param([string[]]$Values)
    if ($Values.Count -eq 0) { return '[]' }
    '[' + ((@($Values | ForEach-Object { ConvertTo-YamlQuoted $_ })) -join ', ') + ']'
}
function Get-Digest {
    param([byte[]]$Bytes)
    'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

# Verify the entire current namespace before authoring: malformed entries are
# ambiguous, as are case-insensitive slugs, duplicate IDs and competing edges.
function Assert-NoEntryCollision {
    param([string]$Root, $Payload, [string]$Id)
    $entries = Join-Path $Root $(if ($Payload.scope -ceq 'project') { 'entries' } else { 'learnings/entries' })
    # A not-yet-created entries folder is an empty namespace; the confirmed
    # write creates it and checks again under the entry lock.
    $files = @()
    if (Test-Path -LiteralPath $entries) {
        Assert-UnlinkedRoot $entries
        # Enumerate before filtering so case-folded .MD collisions are also seen
        # on case-sensitive filesystems. Ignore only non-entry files such as .gitkeep.
        $files = @([IO.Directory]::EnumerateFiles($entries, '*', [IO.SearchOption]::TopDirectoryOnly) |
                Where-Object { [IO.Path]::GetExtension($_) -ieq '.md' })
    }
    elseif ($Payload.scope -cin @('local', 'project')) { Assert-UnlinkedRoot $entries -AllowMissing }
    else { Deny-Learning 'entry-path' }
    if ($files.Count -gt 4096) { Deny-Learning 'entry-capacity' }
    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $slugs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $replaced = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
    foreach ($file in $files) {
        if (([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            [IO.Path]::GetFileNameWithoutExtension($file) -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
            -not $slugs.Add([IO.Path]::GetFileNameWithoutExtension($file))) { Deny-Learning 'entry-collision' }
        $bytes = [IO.File]::ReadAllBytes($file)
        $existing = & $module { param($content) Read-LearningEntry -Bytes $content } $bytes
        if ($existing['scope'] -cne $Payload.scope -or -not $ids.Add($existing['id'])) { Deny-Learning 'entry-collision' }
        foreach ($prior in @($existing['supersedes'])) {
            if (-not $replaced.Add($prior)) { Deny-Learning 'entry-supersession' }
        }
    }
    if ($slugs.Contains($Payload.slug) -or $ids.Contains($Id)) { Deny-Learning 'entry-collision' }
    foreach ($prior in @($Payload.supersedes)) {
        if ($prior -ceq $Id -or $replaced.Contains($prior)) { Deny-Learning 'entry-supersession' }
        if (-not $ids.Contains($prior)) {
            $legacy = if ($Payload.scope -eq 'upstream' -and $prior -cmatch '^SL-[0-9]{3,}$') {
                Join-Path $Root 'learnings/shared-learnings.md'
            } elseif ($Payload.scope -eq 'tenant' -and $prior -cmatch '^TL-[0-9]{3,}$') {
                Join-Path $Root 'tenant-learnings.md'
            } else { '' }
            if (-not $legacy -or -not (Test-Path -LiteralPath $legacy -PathType Leaf) -or
                (Get-Item -LiteralPath $legacy -Force).Attributes -band [IO.FileAttributes]::ReparsePoint -or
                [IO.File]::ReadAllText($legacy) -cnotmatch "(?m)^\| $prior \|") {
                Deny-Learning 'entry-supersession'
            }
        }
    }
}

function Get-PromotionPlan {
    param([string]$Action, [string]$Digest, [int]$Bytes, [string]$EntryPath, [string]$FragmentPath)
    $steps = switch ($Action) {
        local {
            @(
                'Confirm exact local entry bytes; keep the candidate staged. Entry writing never rebuilds an index.'
                'Independently review the complete corpus, source identity and index preview. Run New-SquadLearningIndex.ps1 -CorpusRoot <selected-root>/learnings -SourceId <reviewed-32-hex-id> -SourceKind workspace -Scope local -Generation <next-integer> -GeneratedAt <UTC-seconds>.'
                'Only after reviewing that preview, rerun the same index command with -Write -Confirmed -ExpectedDigest <index-preview-digest> -ExpectedBytes <index-preview-utf8Bytes>. Never run it during ordinary dispatch.'
            )
        }
        project {
            @(
                'Confirm exact project entry bytes. The file is written under .github/squad-learnings/entries and rides in the feature pull request, where teammates review it with the code.'
                'Update-SquadProjectLearningIndex.ps1 refreshes the derived, git-ignored index under the squad root; never commit an index for the tracked folder.'
            )
        }
        'tenant-pr' {
            @(
                'Verify the existing organization binding and reviewer rights; request target-specific gate.'
                'Prepare a local branch and reviewed entry; request a separate push gate for exact bytes and destination.'
                'Request a separate tenant PR gate; organization moderators review before merge. Separately preview and confirm New-SquadLearningIndex.ps1 for the tenant source (-SourceKind workspace -Scope tenant) before publishing a reviewed package.'
            )
        }
        'upstream-pr' {
            @(
                'Verify the public upstream repository and rights; request a fork gate for that exact target.'
                'Prepare a local branch with the Microsoft MIT entry header and change fragment.'
                'Request a separate push gate, then a separate upstream PR gate; maintainer review and merge precede an independently confirmed New-SquadLearningIndex.ps1 generation (-SourceKind shipped -Scope upstream).'
            )
        }
        'upstream-issue' {
            @(
                'Verify the public upstream issue target and exact sanitized body.'
                'Request an issue-creation gate for that target and bytes; maintainers decide whether to promote later.'
            )
        }
    }
    [ordered]@{
        action = $Action; entryPath = $EntryPath; fragmentPath = $FragmentPath
        digest = $Digest; utf8Bytes = $Bytes; steps = @($steps)
        gate = 'Each external action needs its own exact target/bytes human approval; Stop or silence means Ignore.'
        remoteApproved = $false
    }
}

try {
    if ($Stop) { Deny-Learning 'stopped' }
    if ($Action -cnotin @('local', 'project', 'tenant-pr', 'upstream-pr', 'upstream-issue')) {
        Deny-Learning 'entry-scope'
    }
    Assert-UnlinkedRoot $DestinationRoot -AllowMissing:($Action -ceq 'project')
    $DestinationRoot = [IO.Path]::GetFullPath($DestinationRoot)
    if ($Bootstrap) {
        if ($Write -or $Confirmed -or $ExpectedDigest -or $ExpectedBytes -or $Action -ne 'local') {
            Deny-Learning 'entry-confirmation'
        }
        $result = [ordered]@{
            status = 'preview'; action = 'organization-bootstrap'; remoteApproved = $false
            steps = @('Explicitly run Initialize-SquadLearningsRepo.ps1 against this existing local directory after reviewing its scaffold.',
                'Review the generated dual plugin/APM package, license and tenant entry; publication needs new target-specific human gates.')
        }
        $result | ConvertTo-Json -Compress -Depth 8
        exit 0
    }
    $candidatePreview = $null
    $payload = if ($PSCmdlet.ParameterSetName -eq 'Candidate') {
        if ($CandidateId -cnotmatch '^lc-[0-9a-f]{32}$') { Deny-Learning 'entry-candidate' }
        Assert-UnlinkedRoot $SquadRoot
        if ([IO.Path]::GetFullPath($SquadRoot) -cnotmatch '(?i)[\\/]\.copilot-tracking[\\/]squad(?:[\\/]members[\\/][a-z0-9][a-z0-9-]*)?$') {
            Deny-Learning 'entry-candidate'
        }
        Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force
        $state = Read-SquadLearningCandidateState -SquadRoot $SquadRoot
        $item = @($state.candidates | Where-Object { $_.id -ceq $CandidateId -and $_.status -ceq 'staged' })
        if ($item.Count -ne 1 -or (Test-LearningUtc $item[0].expiresAt) -le [DateTimeOffset]::UtcNow) {
            Deny-Learning 'entry-candidate'
        }
        $candidatePreview = $item[0].preview
        $candidatePayload = [ordered]@{ schemaVersion = '1.0'; slug = $Slug; scope = $Scope; profiles = $Profiles
            packs = $Packs; roles = $Roles; trigger = $item[0].trigger; rule = $item[0].rule
            source_context = $SourceContext; date_added = $DateAdded; last_verified = $LastVerified
            supersedes = @($Supersedes) }
        if ($PSBoundParameters.ContainsKey('Body')) { $candidatePayload.body = $Body }
        $candidatePayload
    } else { Read-EntryPayload $PayloadPath }
    Assert-LearningIdentity $payload
    $expectedRoot = switch ($payload.scope) {
        upstream { '[\\/]squad-src[\\/]\.github[\\/]skills[\\/]squad$' }
        tenant { '[\\/]squad-src[\\/]\.github[\\/]skills[\\/]squad-learnings-tenant$' }
        local { '[\\/]\.copilot-tracking[\\/]squad(?:[\\/]members[\\/][a-z0-9][a-z0-9-]*)?$' }
        project { '[\\/]\.github[\\/]squad-learnings$' }
    }
    if ($DestinationRoot -cnotmatch "(?i)$expectedRoot" -or
        @{ local = 'local'; tenant = 'tenant-pr'; upstream = 'upstream-pr'; project = 'project' }[$payload.scope] -cne $Action -and
        -not ($payload.scope -eq 'upstream' -and $Action -eq 'upstream-issue')) {
        Deny-Learning 'entry-scope'
    }
    $fields = [ordered]@{ trigger = $payload.trigger; rule = $payload.rule; source_context = $payload.source_context }
    if ($payload.Contains('body')) { $fields.body = $payload.body }
    if ($candidatePreview) { $fields.preview = $candidatePreview }
    $screen = Test-SquadLearningFields -Fields $fields -Scope (Get-SanitizeScope $payload.scope)
    if (-not $screen.safe) { Deny-Learning $screen.reasonCode }
    $digestInput = $utf8.GetBytes("squad-learning-v1`n$($payload.scope)`n$($payload.slug)")
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($digestInput))
    $prefix = $script:ScopePrefix[$payload.scope]
    $id = "$prefix-$($hash.Substring(0, 32).ToLowerInvariant())"
    # A project entry path is relative to the tracked .github/squad-learnings root.
    $entryPath = if ($payload.scope -ceq 'project') { "entries/$($payload.slug).md" } else { "learnings/entries/$($payload.slug).md" }
    Assert-NoEntryCollision -Root $DestinationRoot -Payload $payload -Id $id
    $lines = @(
        '---', 'schemaVersion: "1.0"', "id: `"$id`"", "scope: `"$($payload.scope)`"",
        "profiles: $(ConvertTo-YamlQuotedArray $payload.profiles)", "packs: $(ConvertTo-YamlQuotedArray $payload.packs)",
        "roles: $(ConvertTo-YamlQuotedArray $payload.roles)", "trigger: $(ConvertTo-YamlQuoted $screen.fields.trigger)",
        "rule: $(ConvertTo-YamlQuoted $screen.fields.rule)",
        "source_context: $(ConvertTo-YamlQuoted $screen.fields.source_context)",
        "date_added: `"$($payload.date_added)`"", "last_verified: `"$($payload.last_verified)`"",
        "supersedes: $(ConvertTo-YamlQuotedArray $payload.supersedes)", '---'
    )
    $entryContent = ($lines -join "`n") + "`n"
    if ($payload.scope -eq 'upstream') {
        $entryContent += "<!--`nCopyright (c) Microsoft Corporation.`nLicensed under the MIT license.`n-->`n"
    }
    if ($fields.Contains('body')) { $entryContent += "`n$($screen.fields.body)`n" }
    $entryBytes = $utf8.GetBytes($entryContent)
    if ($entryBytes.Length -gt 8192 -or $utf8.GetByteCount(($lines -join "`n") + "`n") -gt 2048) {
        Deny-Learning 'entry-capacity'
    }
    $module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
    $roundTrip = & $module { param($content) Read-LearningEntry -Bytes $content } $entryBytes
    if ($roundTrip['id'] -cne $id -or $roundTrip['rule'] -cne $screen.fields.rule) {
        Deny-Learning 'entry-invalid'
    }
    $fragmentPath = $null; $fragmentContent = $null
    if ($Action -eq 'upstream-pr') {
        $fragmentPath = ".changes/unreleased/$($payload.date_added.Replace('-', ''))-learning-$($payload.slug).md"
        $fragmentContent = @('---', 'bump: patch', 'type: Added', '---', '',
            "- **Reviewed offline Squad learning.** Adds a sanitized entry for $id.", '') -join "`n"
        $repoRoot = $DestinationRoot.Substring(0, $DestinationRoot.Length - 'squad-src/.github/skills/squad'.Length).TrimEnd('\', '/')
        $fragmentDir = Join-Path $repoRoot '.changes/unreleased'
        Assert-UnlinkedRoot $fragmentDir
        if (Test-Path -LiteralPath (Join-Path $fragmentDir ([IO.Path]::GetFileName($fragmentPath)))) {
            Deny-Learning 'entry-collision'
        }
    }
    $issueBody = $null
    if ($Action -eq 'upstream-issue') {
        $issueBody = @(
            '## Scenario or trigger', $screen.fields.trigger, ''
            '## Proposed learning', $screen.fields.rule, ''
            '## Sanitized source context', $screen.fields.source_context, ''
            '## Applicability'
            "Profiles: $($payload.profiles -join ', '); packs: $($payload.packs -join ', '); roles: $($payload.roles -join ', ')", ''
            '## Sanitization and human review'
            'Deterministic checks passed; a human must still review indirect identifiers and scope.', ''
        ) -join "`n"
    }
    $contentBytes = if ($issueBody) { $utf8.GetBytes($issueBody) } else { $entryBytes }
    $fragmentBytes = if ($fragmentContent) { ,$utf8.GetBytes($fragmentContent) } else { ,([byte[]]::new(0)) }
    $headerBytes = $utf8.GetBytes("squad-learning-preview-v1`n$Action`n$($payload.scope)`n$entryPath`n$fragmentPath`n")
    $allBytes = [byte[]]::new($headerBytes.Length + $contentBytes.Length + $fragmentBytes.Length)
    [array]::Copy($headerBytes, 0, $allBytes, 0, $headerBytes.Length)
    [array]::Copy($contentBytes, 0, $allBytes, $headerBytes.Length, $contentBytes.Length)
    [array]::Copy($fragmentBytes, 0, $allBytes, $headerBytes.Length + $contentBytes.Length, $fragmentBytes.Length)
    $digest = Get-Digest $allBytes
    $plan = Get-PromotionPlan -Action $Action -Digest $digest -Bytes $allBytes.Length -EntryPath $entryPath -FragmentPath $fragmentPath
    if ($Write) {
        $expectedCount = 0
        if ($Action -eq 'upstream-issue' -or -not $Confirmed -or
            $ExpectedDigest -cne $digest -or $ExpectedBytes -cnotmatch '^[1-9][0-9]{0,7}$' -or
            -not [int]::TryParse($ExpectedBytes, [ref]$expectedCount) -or
            $expectedCount -ne $allBytes.Length) { Deny-Learning 'entry-confirmation' }
        $mutexName = 'hve-squad-entry-' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData($utf8.GetBytes($DestinationRoot.ToLowerInvariant()))).Substring(0, 24)
        $mutex = [Threading.Mutex]::new($false, $mutexName)
        $held = $false; $written = [Collections.Generic.List[string]]::new()
        try {
            $held = $mutex.WaitOne([TimeSpan]::FromSeconds(10))
            if (-not $held) { Deny-Learning 'entry-unavailable' }
            $entriesDir = [IO.Path]::GetDirectoryName((Join-Path $DestinationRoot $entryPath))
            if (-not (Test-Path -LiteralPath $entriesDir)) {
                Assert-UnlinkedRoot $entriesDir -AllowMissing
                [void][IO.Directory]::CreateDirectory($entriesDir)
            }
            Assert-NoEntryCollision -Root $DestinationRoot -Payload $payload -Id $id
            $path = Join-Path $DestinationRoot $entryPath
            $stream = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            $written.Add($path)
            try { $stream.Write($entryBytes, 0, $entryBytes.Length) } finally { $stream.Dispose() }
            if ($fragmentContent) {
                $fragmentFile = Join-Path $fragmentDir ([IO.Path]::GetFileName($fragmentPath))
                $stream = [IO.FileStream]::new($fragmentFile, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
                $written.Add($fragmentFile)
                try { $stream.Write($fragmentBytes, 0, $fragmentBytes.Length) } finally { $stream.Dispose() }
            }
        }
        catch {
            foreach ($file in $written) { [IO.File]::Delete($file) }
            throw
        }
        finally {
            if ($held) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
    $receipt = [ordered]@{
        status = $(if ($Write) { 'written-local' } else { 'preview' })
        id = $id; scope = $payload.scope; entryPath = $entryPath
        digest = $digest; utf8Bytes = $allBytes.Length; entryUtf8Bytes = $entryBytes.Length
        entryContent = $entryContent; fragmentPath = $fragmentPath; fragmentContent = $fragmentContent
        issueBody = $issueBody; promotionPlan = $plan; remoteApproved = $false
    }
    $receipt | ConvertTo-Json -Compress -Depth 10
    exit 0
}
catch {
    $code = $_.Exception.Message
    if ($code -cnotin @('stopped', 'entry-path', 'entry-payload', 'entry-candidate', 'entry-date',
            'entry-identity', 'entry-applicability', 'entry-supersession', 'entry-scope',
            'entry-collision', 'entry-capacity', 'entry-confirmation', 'entry-unavailable',
            'entry-invalid', 'invalid-length', 'invalid-field', 'sanitize-control', 'sanitize-encoded',
            'sanitize-secret-pattern', 'sanitize-personal-identifier', 'sanitize-network-locator',
            'sanitize-private-path', 'sanitize-cloud-identifier', 'sanitize-org-identifier',
            'sanitize-directive-injection')) { $code = 'entry-invalid' }
    [ordered]@{ status = 'refused'; reasonCode = $code; remoteApproved = $false } |
        ConvertTo-Json -Compress
    exit 2
}
