#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Previews or atomically publishes one independently reviewed cold learning index.
.DESCRIPTION
    The corpus and source identities are explicit inputs, not inferred trust.
    No entry, candidate, or legacy table is approved by indexing it. Only run
    after separate review, outside entry authoring and ordinary dispatch.
    Scope project reads the tracked .github/squad-learnings folder and writes
    its derived index to -IndexRoot (<squadRoot>/learnings/project-index).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CorpusRoot,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$SourceId,
    [Parameter(Mandatory)][ValidateSet('shipped', 'plugin', 'workspace', 'user', 'apm')][string]$SourceKind,
    [Parameter(Mandatory)][ValidateSet('upstream', 'tenant', 'local', 'project')][string]$Scope,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$Generation,
    [Parameter(Mandatory)][string]$GeneratedAt,
    [ValidatePattern('^[0-9a-f]{32}$')][string]$LegacySourceId,
    [ValidateSet('legacy-shared', 'legacy-tenant')][string]$LegacyKind,
    [string]$LegacyLastVerified,
    [string]$IndexRoot,
    [switch]$Write,
    [switch]$Confirmed,
    [string]$ExpectedDigest,
    [string]$ExpectedBytes
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
# A project entry is sanitized like a private one; only upstream is stricter.
$requestedScope = $Scope
$script:SanitizeScope = if ($requestedScope -ceq 'project') { 'local' } else { $requestedScope }
# Dot-sourcing binds the sanitizer's own parameters (Text, MaxBytes, Scope,
# Field) in this scope; restore the requested scope afterwards.
. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1') -Scope $script:SanitizeScope
$Scope = $requestedScope

function Deny-Index { param([string]$Code) throw $Code }
function Get-Digest {
    param([byte[]]$Bytes)
    'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}
function ConvertTo-CanonicalJson {
    param($Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return (ConvertTo-Json -InputObject $Value -Compress) }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [int]) { return $Value.ToString([Globalization.CultureInfo]::InvariantCulture) }
    if ($Value -is [Collections.IDictionary]) {
        $keys = [string[]]@($Value.Keys); [array]::Sort($keys, [StringComparer]::Ordinal)
        $fields = foreach ($key in $keys) {
            (ConvertTo-CanonicalJson $key) + ':' + (ConvertTo-CanonicalJson $Value[$key])
        }
        return '{' + ($fields -join ',') + '}'
    }
    if ($Value -is [array]) {
        $items = foreach ($item in $Value) { ConvertTo-CanonicalJson $item }
        return '[' + ($items -join ',') + ']'
    }
    Deny-Index 'index-invalid'
}
function Assert-Date {
    param([string]$Value)
    $date = [datetime]::MinValue
    if ($Value -cnotmatch '^\d{4}-\d{2}-\d{2}$' -or
        -not [datetime]::TryParseExact($Value, 'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$date) -or
        $date -gt [datetime]::UtcNow.Date) { Deny-Index 'index-date' }
}
function Assert-SafeFields {
    param($Fields, [string]$EntryScope)
    $result = Test-SquadLearningFields -Fields $Fields -Scope $(if ($EntryScope -ceq 'project') { 'local' } else { $EntryScope })
    if (-not $result.safe) { Deny-Index 'index-unsafe' }
    foreach ($field in $Fields.Keys) {
        if ($result.fields[$field] -cne $Fields[$field]) { Deny-Index 'index-unsafe' }
    }
}
function Read-BoundedFile {
    param([string]$Path, [int]$Maximum)
    $info = [IO.FileInfo]::new($Path)
    if (-not $info.Exists -or $info.Length -lt 1 -or $info.Length -gt $Maximum) {
        Deny-Index 'index-capacity'
    }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = $utf8.GetString($bytes)
    if ($text[0] -eq [char]0xfeff) { Deny-Index 'index-invalid' }
    return ,$bytes
}
function Get-LegacyRows {
    param([string]$Path, [string]$EntryScope, [string]$LastVerified, $VerifiedRows)
    $bytes = Read-BoundedFile $Path 1048576
    $parsed = & $module { param($content, $scope) Read-LearningLegacyRows -Bytes $content -Scope $scope } $bytes $EntryScope
    if (-not $parsed.Count) { Deny-Index 'index-legacy' }
    $fileDigest = Get-Digest $bytes
    $result = [Collections.Generic.List[object]]::new()
    foreach ($item in $parsed) {
    $cells = $item.Cells
    $prior = $VerifiedRows[$item.Id]
    if ($LastVerified -clt $cells[5]) { Deny-Index 'index-date' }
    # Only the exact shipped SL-001 generation has a historical exception
    # for benign Markdown that the new-entry sanitizer disallows. An old
    # index is disposable metadata, not evidence that arbitrary legacy
    # content was independently reviewed or safe to exempt.
    if ($EntryScope -ceq 'upstream' -and $SourceKind -cin @('shipped', 'plugin') -and
        $item.Id -ceq 'SL-001' -and $LegacySourceId -ceq '99999999999999999999999999999991' -and
        $fileDigest -ceq 'sha256:866123f02aa8ed77b91d7985985c2855da9f3d7272de17f7d69d78104c603443' -and
        $item.Digest -ceq 'sha256:fdbfb31537caeca19239d7ddf1564558c8b3d3baa86c35dbdff2e7121074a9b5' -and
        $prior -and $prior['sourceId'] -ceq $LegacySourceId -and
        $prior['fileDigest'] -ceq $fileDigest -and
        $prior['legacySpan']['digest'] -ceq $item.Digest -and
        $prior['legacySpan']['offset'] -eq $item.Offset -and
        $prior['legacySpan']['utf8Bytes'] -eq $item.SpanBytes.Length -and
        $prior['ruleUtf8Bytes'] -eq $utf8.GetByteCount($cells[2]) -and
        $prior['dateAdded'] -ceq $cells[5] -and
        $prior['lastVerified'] -ceq $LastVerified -and
        (@($prior['profiles']) -join ',') -ceq ($item.Profiles -join ',') -and
        (@($prior['roles']) -join ',') -ceq 'coordinator' -and
        (@($prior['triggerKeys']) -join ',') -ceq 'review' -and
        $prior['protected'] -eq $false) {
        $result.Add($prior)
        continue
    }
    Assert-SafeFields ([ordered]@{
            trigger = $cells[1]; rule = $cells[2]; source_context = $cells[4]
        }) $EntryScope
    $result.Add([ordered]@{
        sourceId = $LegacySourceId; id = $item.Id; scope = $EntryScope
        relativePath = $(if ($EntryScope -eq 'tenant') { 'tenant-learnings.md' } else { 'shared-learnings.md' })
        profiles = @($item.Profiles); packs = @('*')
        roles = @($(if ($EntryScope -eq 'tenant') { 'developer' } else { 'coordinator' }))
        triggerKeys = @(); dateAdded = $cells[5]; lastVerified = $LastVerified
        supersedes = @(); fileDigest = $fileDigest; fileUtf8Bytes = [int]$bytes.Length
        ruleUtf8Bytes = $utf8.GetByteCount($cells[2])
        legacySpan = [ordered]@{ offset = [int]$item.Offset; utf8Bytes = [int]$item.SpanBytes.Length; digest = $item.Digest }
        protected = $false
    })
    }
    return ,$result.ToArray()
}
function Get-IndexPlan {
    $project = $Scope -ceq 'project'
    if (-not [IO.Path]::IsPathFullyQualified($CorpusRoot) -or $CorpusRoot -match '^(?:\\\\|//)' -or
        [IO.Path]::GetFileName($CorpusRoot.TrimEnd('\', '/')) -cne $(if ($project) { 'squad-learnings' } else { 'learnings' }) -or
        ($project -and [IO.Path]::GetFullPath($CorpusRoot).TrimEnd('\', '/') -cnotmatch '(?i)[\\/]\.github[\\/]squad-learnings$') -or
        -not (Test-Path -LiteralPath $CorpusRoot -PathType Container)) { Deny-Index 'index-path' }
    $corpus = [IO.Path]::GetFullPath($CorpusRoot)
    $null = & $module { param($path) Assert-LearningUnlinked $path } $corpus
    # The tracked project folder never holds its own index: two branches that
    # each add an entry would always conflict on it.
    if ($project -ne [bool]$IndexRoot) { Deny-Index 'index-path' }
    $indexDir = $corpus
    if ($project) {
        if (-not [IO.Path]::IsPathFullyQualified($IndexRoot) -or $IndexRoot -match '^(?:\\\\|//)' -or
            [IO.Path]::GetFullPath($IndexRoot).TrimEnd('\', '/') -cnotmatch '(?i)[\\/]\.copilot-tracking[\\/]squad(?:[\\/]members[\\/][a-z0-9][a-z0-9-]*)?[\\/]learnings[\\/]project-index$' -or
            -not (Test-Path -LiteralPath $IndexRoot -PathType Container)) { Deny-Index 'index-path' }
        $indexDir = [IO.Path]::GetFullPath($IndexRoot).TrimEnd('\', '/')
        $null = & $module { param($path) Assert-LearningUnlinked $path } $indexDir
    }
    if (($Scope -eq 'upstream' -and $SourceKind -notin @('shipped', 'plugin')) -or
        ($Scope -eq 'tenant' -and $SourceKind -notin @('plugin', 'workspace', 'user', 'apm')) -or
        ($Scope -in @('local', 'project') -and $SourceKind -cne 'workspace')) { Deny-Index 'index-source' }
    if ($script:hasLegacy -ne [bool]$LegacyKind -or $script:hasLegacy -ne [bool]$LegacyLastVerified -or
        ($script:hasLegacy -and ($Scope -in @('local', 'project') -or $LegacySourceId -ceq $SourceId -or
            $LegacyKind -cne $(if ($Scope -eq 'tenant') { 'legacy-tenant' } else { 'legacy-shared' })))) {
        Deny-Index 'index-source'
    }
    if ($script:hasLegacy) { Assert-Date $LegacyLastVerified }
    $stamp = [datetime]::MinValue
    if ($GeneratedAt -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$' -or
        -not [datetime]::TryParseExact($GeneratedAt, "yyyy-MM-dd'T'HH:mm:ss'Z'",
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$stamp) -or
        $stamp.ToUniversalTime() -gt [datetime]::UtcNow.AddMinutes(5)) { Deny-Index 'index-date' }
    $old = $null; $indexPath = Join-Path $indexDir 'index.json'
    if (Test-Path -LiteralPath $indexPath) {
        $null = & $module { param($root) Assert-LearningPath $root 'index.json' } $indexDir
        $old = & $module { param($path) $data = Read-LearningJson $path 4194304; Assert-LearningIndex $data 'pack'; $data } $indexPath
        $null = & $module {
            param($root, $scope, $data, $bytes)
            Read-LearningProvenance -Corpus $root -Scope $scope -Index $data -IndexBytes $bytes
        } $indexDir $Scope $old ([IO.File]::ReadAllBytes($indexPath))
        if ($Generation -ne $old['generation'] + 1 -or
            $GeneratedAt -clt $old['generatedAt']) { Deny-Index 'index-generation' }
        foreach ($source in $old['sources']) {
            if (($source['kind'] -like 'legacy-*' -and
                    (-not $script:hasLegacy -or $source['sourceId'] -cne $LegacySourceId -or $source['kind'] -cne $LegacyKind)) -or
                ($source['kind'] -notlike 'legacy-*' -and
                    ($source['sourceId'] -cne $SourceId -or $source['kind'] -cne $SourceKind))) {
                Deny-Index 'index-source'
            }
        }
    }
    elseif ($Generation -ne 1) { Deny-Index 'index-generation' }

    $rows = [Collections.Generic.List[object]]::new()
    $entriesDir = Join-Path $corpus 'entries'
    if (-not (Test-Path -LiteralPath $entriesDir -PathType Container)) { Deny-Index 'index-path' }
    $null = & $module { param($path) Assert-LearningUnlinked $path } $entriesDir
    $names = [Collections.Generic.List[string]]::new()
    $folded = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in [IO.Directory]::EnumerateFileSystemEntries($entriesDir)) {
        $name = [IO.Path]::GetFileName($item)
        if ($name -ceq '.gitkeep' -and
            ([IO.File]::GetAttributes($item) -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and
            (Test-Path -LiteralPath $item -PathType Leaf)) { continue }
        if ($name -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*\.md$' -or $name.Length -gt 67 -or
            -not $folded.Add($name) -or -not (Test-Path -LiteralPath $item -PathType Leaf)) {
            Deny-Index 'index-path'
        }
        $names.Add($name)
        if ($names.Count -gt 4096) { Deny-Index 'index-capacity' }
    }
    $sortedNames = $names.ToArray(); [array]::Sort($sortedNames, [StringComparer]::Ordinal)
    $ids = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $oldRows = @{}
    if ($old) { foreach ($row in $old['entries']) { $oldRows[$row['id']] = $row } }
    foreach ($name in $sortedNames) {
        if (Get-SquadLearningViolation -Value ([IO.Path]::GetFileNameWithoutExtension($name)) -Scope $script:SanitizeScope) {
            Deny-Index 'index-unsafe'
        }
        $path = & $module { param($root, $relative) Assert-LearningPath $root $relative } $corpus "entries/$name"
        $bytes = Read-BoundedFile $path 8192
        $entry = & $module { param($content) Read-LearningEntry -Bytes $content } $bytes
        if ($entry['scope'] -cne $Scope -or $ids.ContainsKey($entry['id'])) { Deny-Index 'index-collision' }
        foreach ($list in @('profiles', 'packs', 'roles')) {
            foreach ($value in $entry[$list]) {
                if (Get-SquadLearningViolation -Value $value -Scope $script:SanitizeScope) { Deny-Index 'index-unsafe' }
            }
        }
        $frontmatter = [regex]::Match($utf8.GetString($bytes), '\A---\r?\n.*?\r?\n---(?:\r?\n|\z)', 'Singleline')
        $body = $utf8.GetString($bytes).Substring($frontmatter.Length)
        $body = [regex]::Replace($body, '\A<!--\r?\nCopyright \(c\) Microsoft Corporation\.\r?\nLicensed under the MIT license\.\r?\n-->\r?\n', '')
        $body = $body.Trim()
        $fields = [ordered]@{ trigger = $entry['trigger']; rule = $entry['rule']; source_context = $entry['source_context'] }
        Assert-SafeFields $fields $Scope
        if ($body) {
            if ($utf8.GetByteCount($body) -gt 6144) { Deny-Index 'index-capacity' }
            $parts = @($body -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            foreach ($part in $parts) {
                if (-not (Test-SquadLearningText -Text $part -Scope $script:SanitizeScope -MaxBytes 6144 -Field body).safe) {
                    Deny-Index 'index-unsafe'
                }
            }
            foreach ($joined in @((@($fields.Values) + $parts -join ''),
                    (@($fields.Values) + $parts -join ' '))) {
                if (Get-SquadLearningViolation -Value $joined -Scope $script:SanitizeScope) { Deny-Index 'index-unsafe' }
            }
        }
        $row = [ordered]@{
            sourceId = $SourceId; id = $entry['id']; scope = $Scope
            relativePath = "entries/$name"
            profiles = @($entry['profiles']); packs = @($entry['packs']); roles = @($entry['roles'])
            triggerKeys = @(); dateAdded = $entry['date_added']; lastVerified = $entry['last_verified']
            supersedes = @($entry['supersedes']); fileDigest = (Get-Digest $bytes)
            fileUtf8Bytes = [int]$bytes.Length; ruleUtf8Bytes = $utf8.GetByteCount($entry['rule'])
            legacySpan = $null
            protected = [bool]($SourceKind -eq 'shipped' -and $oldRows.ContainsKey($entry['id']) -and
                $oldRows[$entry['id']]['protected'] -and $oldRows[$entry['id']]['fileDigest'] -ceq (Get-Digest $bytes))
        }
        $rows.Add($row); $ids.Add($entry['id'], $row)
    }
    if ($Scope -notin @('local', 'project')) {
        $legacyRoot = if ($Scope -eq 'tenant') { [IO.Path]::GetDirectoryName($corpus) } else { $corpus }
        $relative = if ($Scope -eq 'tenant') { 'tenant-learnings.md' } else { 'shared-learnings.md' }
        if (-not $script:hasLegacy -and (Test-Path -LiteralPath (Join-Path $legacyRoot $relative))) {
            Deny-Index 'index-legacy'
        }
    }
    if ($script:hasLegacy) {
        $path = & $module { param($root, $rel) Assert-LearningPath $root $rel } $legacyRoot $relative
        $legacyRows = Get-LegacyRows $path $Scope $LegacyLastVerified $oldRows
        foreach ($legacyRow in $legacyRows) {
            if ($ids.ContainsKey($legacyRow['id'])) { Deny-Index 'index-collision' }
            $rows.Add($legacyRow); $ids.Add($legacyRow['id'], $legacyRow)
        }
    }
    if ($rows.Count -gt 4096) { Deny-Index 'index-capacity' }
    $targets = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($row in $rows) {
        foreach ($prior in $row['supersedes']) {
            if (-not $ids.ContainsKey($prior) -or $prior -ceq $row['id'] -or
                -not $targets.TryAdd($prior, $row['id'])) { Deny-Index 'index-supersession' }
        }
    }
    foreach ($target in $targets.Keys) {
        $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $cursor = $target
        while ($targets.ContainsKey($cursor)) {
            if (-not $visited.Add($cursor)) { Deny-Index 'index-supersession' }
            $cursor = $targets[$cursor]
        }
    }
    $tuples = [Collections.Generic.List[string]]::new()
    $sourceTuples = [Collections.Generic.List[string]]::new()
    foreach ($row in $rows) {
        $tuple = ConvertTo-Json -InputObject @($row['sourceId'], $row['scope'], $row['id'],
            $row['fileDigest'], @($row['supersedes'])) -Depth 10 -Compress
        $tuples.Add($tuple)
        if ($row['sourceId'] -ceq $SourceId) { $sourceTuples.Add($tuple) }
    }
    $sourceSorted = $sourceTuples.ToArray(); [array]::Sort($sourceSorted, [StringComparer]::Ordinal)
    $sources = [Collections.Generic.List[object]]::new()
    $sources.Add([ordered]@{ sourceId = $SourceId; kind = $SourceKind
            generationDigest = (Get-Digest $utf8.GetBytes('[' + ($sourceSorted -join ',') + ']')) })
    if ($script:hasLegacy) {
        $sources.Add([ordered]@{ sourceId = $LegacySourceId; kind = $LegacyKind
                generationDigest = $legacyRows[0]['fileDigest'] })
    }
    $priorTombs = @{}
    if ($old) { foreach ($tomb in $old['tombstones']) {
            if ($priorTombs.ContainsKey($tomb['id'])) { Deny-Index 'index-supersession' }
            $priorTombs[$tomb['id']] = $tomb
        } }
    $tombs = [Collections.Generic.List[object]]::new()
    foreach ($target in $targets.Keys) {
        $byId = $targets[$target]
        if ($priorTombs.ContainsKey($target)) {
            $prior = $priorTombs[$target]
            if ($prior['byId'] -cne $byId -or $prior['state'] -cne 'superseded') {
                Deny-Index 'index-supersession'
            }
            $tombs.Add($prior)
        }
        else {
            $targetRow = $ids[$target]
            $priorDigest = if ($targetRow['sourceId'] -ceq $LegacySourceId -and $script:hasLegacy) {
                $targetRow['fileDigest']
            }
            elseif ($oldRows.ContainsKey($target) -and $oldRows[$target]['fileDigest'] -ceq $targetRow['fileDigest']) {
                @($old['sources'] | Where-Object { $_['sourceId'] -ceq $targetRow['sourceId'] })[0]['generationDigest']
            }
            # A derived project index has no prior reviewed generation in a
            # fresh clone; both files were reviewed together in the pull request.
            elseif ($project) { $targetRow['fileDigest'] }
            else { Deny-Index 'index-supersession' }
            $tombs.Add([ordered]@{ sourceId = $targetRow['sourceId']; scope = $Scope
                    id = $target; byId = $byId; approvedGenerationDigest = $priorDigest; state = 'superseded' })
        }
    }
    foreach ($id in $priorTombs.Keys) {
        if (-not $targets.ContainsKey($id)) { Deny-Index 'index-supersession' }
    }
    $allTuples = $tuples.ToArray(); [array]::Sort($allTuples, [StringComparer]::Ordinal)
    $tombTuples = [Collections.Generic.List[string]]::new()
    foreach ($tomb in $tombs) {
        $tombTuples.Add((ConvertTo-Json -InputObject @($tomb['sourceId'], $tomb['scope'],
                    $tomb['id'], $tomb['byId'], $tomb['approvedGenerationDigest'], $tomb['state']) -Compress))
    }
    $sortedTombs = $tombTuples.ToArray(); [array]::Sort($sortedTombs, [StringComparer]::Ordinal)
    $corpusDigest = Get-Digest $utf8.GetBytes('{"entries":[' + ($allTuples -join ',') +
        '],"tombstones":[' + ($sortedTombs -join ',') + ']}')
    # Sort explicitly by ordinal source identity and path, never by host locale.
    $sortedRows = $rows.ToArray()
    [array]::Sort($sortedRows, [Comparison[object]]{
            param($a, $b) [StringComparer]::Ordinal.Compare(
                "$($a['sourceId'])/$($a['relativePath'])/$($a['id'])", "$($b['sourceId'])/$($b['relativePath'])/$($b['id'])")
        })
    $sortedSources = $sources.ToArray()
    [array]::Sort($sortedSources, [Comparison[object]]{
            param($a, $b) [StringComparer]::Ordinal.Compare($a['sourceId'], $b['sourceId'])
        })
    $sortedTombRows = $tombs.ToArray()
    [array]::Sort($sortedTombRows, [Comparison[object]]{
            param($a, $b) [StringComparer]::Ordinal.Compare($a['id'], $b['id'])
        })
    $index = [ordered]@{
        schemaVersion = '1.0'; kind = 'pack'; generation = $Generation; generatedAt = $GeneratedAt
        corpusGenerationDigest = $corpusDigest
        sources = @($sortedSources); entries = @($sortedRows); tombstones = @($sortedTombRows)
    }
    $json = ConvertTo-CanonicalJson $index
    $bytes = $utf8.GetBytes($json + "`n")
    if ($bytes.Length -gt 4194304) { Deny-Index 'index-capacity' }
    $legacy = if ($script:hasLegacy) {
        [ordered]@{ relativePath = $relative; digest = $legacyRows[0]['fileDigest'] }
    } else { $null }
    $suppressedIds = [string[]]@($sortedTombRows | ForEach-Object { $_['id'] })
    if (@($suppressedIds | Select-Object -Unique).Count -ne $suppressedIds.Count) {
        Deny-Index 'index-supersession'
    }
    $pin = [ordered]@{
        schemaVersion = '1.0'
        kind = $(if ($script:hasLegacy -and -not @($rows | Where-Object { -not $_['legacySpan'] }).Count) {
                $LegacyKind
            } else { 'pack' })
        sourceId = $(if ($script:hasLegacy) { $LegacySourceId } else { $SourceId })
        scope = $Scope; relativePath = 'index.json'; fileDigest = (Get-Digest $bytes)
        corpusGenerationDigest = $corpusDigest; suppressedIds = @($suppressedIds); legacy = $legacy
    }
    $pinBytes = $utf8.GetBytes((ConvertTo-CanonicalJson $pin) + "`n")
    if ($pinBytes.Length -gt 32768) { Deny-Index 'index-capacity' }
    $document = [Text.Json.JsonDocument]::Parse($json)
    try {
        $validated = & $module { param($element) Convert-LearningJsonElement $element } $document.RootElement
        $null = & $module { param($data) Assert-LearningIndex $data 'pack' } $validated
        $null = & $module {
            param($root, $scope, $data, $content, $pinContent)
            $document = [Text.Json.JsonDocument]::Parse($script:Utf8.GetString($pinContent))
            try {
                $value = Convert-LearningJsonElement $document.RootElement
                # The candidate is not yet on disk: validate its closed
                # shape and index relationship without treating it as approval.
                Assert-LearningKeys $value @('schemaVersion', 'kind', 'sourceId', 'scope',
                    'relativePath', 'fileDigest', 'corpusGenerationDigest', 'suppressedIds', 'legacy')
                if ($value['scope'] -cne $scope -or $value['fileDigest'] -cne (Get-LearningDigest $content) -or
                    $value['corpusGenerationDigest'] -cne $data['corpusGenerationDigest']) {
                    throw 'Invalid proposed provenance.'
                }
            }
            finally { $document.Dispose() }
        } $corpus $Scope $validated $bytes $pinBytes
    }
    finally { $document.Dispose() }
    $pinPath = Join-Path $indexDir 'provenance.json'
    [pscustomobject]@{
        Path = $indexPath; IndexDir = $indexDir; Bytes = $bytes; Digest = (Get-Digest $bytes)
        ProvenancePath = $pinPath; ProvenanceBytes = $pinBytes; ProvenanceDigest = (Get-Digest $pinBytes)
        CorpusDigest = $corpusDigest; EntryCount = $rows.Count; TombstoneCount = $tombs.Count
        PreviousDigest = $(if ($old) { Get-Digest ([IO.File]::ReadAllBytes($indexPath)) } else { $null })
        PreviousProvenanceDigest = $(if (Test-Path -LiteralPath $pinPath) {
                Get-Digest ([IO.File]::ReadAllBytes($pinPath))
            } else { $null })
    }
}

try {
    $script:hasLegacy = $PSBoundParameters.ContainsKey('LegacySourceId')
    if (-not $Write -and ($Confirmed -or $ExpectedDigest -or $ExpectedBytes)) {
        Deny-Index 'index-confirmation'
    }
    $plan = Get-IndexPlan
    if ($Write) {
        $expectedCount = 0
        if (-not $Confirmed -or $ExpectedDigest -cne $plan.Digest -or
            $ExpectedBytes -cnotmatch '^[1-9][0-9]{0,7}$' -or
            -not [int]::TryParse($ExpectedBytes, [ref]$expectedCount) -or
            $expectedCount -ne $plan.Bytes.Length) { Deny-Index 'index-confirmation' }
        $mutexName = 'hve-squad-index-' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData($utf8.GetBytes($plan.Path.ToLowerInvariant()))).Substring(0, 24)
        $mutex = [Threading.Mutex]::new($false, $mutexName)
        $held = $false; $temporary = $null; $backup = $null
        $pinTemporary = $null; $pinBackup = $null; $pinCommitted = $false
        $indexCommitted = $false; $oldPinExists = $false
        try {
            $held = $mutex.WaitOne([TimeSpan]::FromSeconds(10))
            if (-not $held) { Deny-Index 'index-unavailable' }
            $current = Get-IndexPlan
            if ($current.Digest -cne $plan.Digest -or $current.PreviousDigest -cne $plan.PreviousDigest -or
                $current.ProvenanceDigest -cne $plan.ProvenanceDigest -or
                $current.PreviousProvenanceDigest -cne $plan.PreviousProvenanceDigest -or
                $current.Bytes.Length -ne $expectedCount) { Deny-Index 'index-confirmation' }
            $pinTemporary = Join-Path $plan.IndexDir ('.provenance-' + [guid]::NewGuid().ToString('N') + '.tmp')
            $pinStream = [IO.FileStream]::new($pinTemporary, [IO.FileMode]::CreateNew,
                [IO.FileAccess]::Write, [IO.FileShare]::None)
            try { $pinStream.Write($current.ProvenanceBytes); $pinStream.Flush($true) }
            finally { $pinStream.Dispose() }
            $temporary = Join-Path $plan.IndexDir ('.index-' + [guid]::NewGuid().ToString('N') + '.tmp')
            $stream = [IO.FileStream]::new($temporary, [IO.FileMode]::CreateNew,
                [IO.FileAccess]::Write, [IO.FileShare]::None)
            try { $stream.Write($current.Bytes); $stream.Flush($true) }
            finally { $stream.Dispose() }
            $oldPinExists = [IO.File]::Exists($plan.ProvenancePath)
            if ($oldPinExists) {
                $pinBackup = Join-Path $plan.IndexDir ('.provenance-' + [guid]::NewGuid().ToString('N') + '.bak')
                [IO.File]::Replace($pinTemporary, $plan.ProvenancePath, $pinBackup, $true)
            }
            else { [IO.File]::Move($pinTemporary, $plan.ProvenancePath) }
            $pinCommitted = $true
            if (Test-Path -LiteralPath $plan.Path) {
                $backup = Join-Path $plan.IndexDir ('.index-' + [guid]::NewGuid().ToString('N') + '.bak')
                [IO.File]::Replace($temporary, $plan.Path, $backup, $true)
            }
            else { [IO.File]::Move($temporary, $plan.Path) }
            $indexCommitted = $true
        }
        catch {
            if ($pinCommitted -and -not $indexCommitted) {
                if ($oldPinExists) {
                    [IO.File]::Replace($pinBackup, $plan.ProvenancePath, $null, $true)
                    $pinBackup = $null
                }
                else { [IO.File]::Delete($plan.ProvenancePath) }
            }
            throw
        }
        finally {
            # Cleanup cannot turn an already committed atomic replacement into
            # a false refusal. Any undeletable backup remains a local recovery
            # artifact, never an alternate published index.
            if ($temporary -and [IO.File]::Exists($temporary)) {
                try { [IO.File]::Delete($temporary) }
                catch [IO.IOException], [UnauthorizedAccessException] {
                    Write-Verbose "Local cleanup left a recovery file: $($_.Exception.GetType().Name)"
                }
            }
            if ($pinTemporary -and [IO.File]::Exists($pinTemporary)) {
                try { [IO.File]::Delete($pinTemporary) }
                catch [IO.IOException], [UnauthorizedAccessException] {
                    Write-Verbose "Local cleanup left a recovery file: $($_.Exception.GetType().Name)"
                }
            }
            if ($backup -and [IO.File]::Exists($backup)) {
                try { [IO.File]::Delete($backup) }
                catch [IO.IOException], [UnauthorizedAccessException] {
                    Write-Verbose "Local cleanup left a recovery file: $($_.Exception.GetType().Name)"
                }
            }
            if ($pinBackup -and [IO.File]::Exists($pinBackup)) {
                try { [IO.File]::Delete($pinBackup) }
                catch [IO.IOException], [UnauthorizedAccessException] {
                    Write-Verbose "Local cleanup left a recovery file: $($_.Exception.GetType().Name)"
                }
            }
            if ($held) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
    $receipt = [ordered]@{
        status = $(if ($Write) { 'written-local' } else { 'preview' })
        indexPath = $(if ($Scope -ceq 'project') { 'learnings/project-index/index.json' } else { 'learnings/index.json' })
        digest = $plan.Digest; utf8Bytes = $plan.Bytes.Length
        provenancePath = $(if ($Scope -ceq 'project') { 'learnings/project-index/provenance.json' } else { 'learnings/provenance.json' })
        provenanceDigest = $plan.ProvenanceDigest; provenanceUtf8Bytes = $plan.ProvenanceBytes.Length
        corpusGenerationDigest = $plan.CorpusDigest; generation = $Generation
        entries = $plan.EntryCount; tombstones = $plan.TombstoneCount
        reviewRequired = $true; remoteApproved = $false
    }
    if (-not $Write) {
        $receipt.indexContent = $utf8.GetString($plan.Bytes)
        $receipt.provenanceContent = $utf8.GetString($plan.ProvenanceBytes)
    }
    $receipt | ConvertTo-Json -Compress -Depth 20
    exit 0
}
catch {
    $code = $_.Exception.Message
    if ($code -match '^(?:Invalid legacy|Missing legacy)') { $code = 'index-legacy' }
    if ($code -cin @('Linked learning path.', 'Linked learning ancestor.',
            'Unconfined learning path.', 'Missing learning path.')) { $code = 'index-path' }
    if ($code -cnotin @('index-path', 'index-capacity', 'index-date', 'index-source',
            'index-generation', 'index-collision', 'index-supersession', 'index-legacy',
            'index-unsafe', 'index-confirmation', 'index-unavailable', 'index-invalid')) {
        $code = 'index-invalid'
    }
    [ordered]@{ status = 'refused'; reasonCode = $code; remoteApproved = $false } |
        ConvertTo-Json -Compress
    exit 2
}
