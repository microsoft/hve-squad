# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

# Read-only v1.0 selector. Index creation, refresh and approval are cold operations.
Set-StrictMode -Version Latest
$script:Utf8 = [Text.UTF8Encoding]::new($false, $true)
$script:DigestPattern = '^sha256:[0-9a-f]{64}$'
$script:EntryIdPattern = '^(?:SL|TL|LL|PL)-[0-9a-f]{32}$'
$script:PriorIdPattern = '^(?:(?:SL|TL|LL|PL)-[0-9a-f]{32}|(?:SL|TL)-[0-9]{3,})$'
$script:LearningScopes = @('upstream', 'tenant', 'local', 'project')
$script:ScopePrefix = @{ upstream = 'SL'; tenant = 'TL'; local = 'LL'; project = 'PL' }
$script:LegacyIdPattern = '^(?:SL|TL)-[0-9]{3,}$'
# Package-pinned bytes, not a caller path or a self-asserted marker, establish
# immutable shipped legacy provenance when the disposable index is absent.
$script:ShippedLegacySourceId = '99999999999999999999999999999991'
$script:ShippedLegacyDigest = 'sha256:866123f02aa8ed77b91d7985985c2855da9f3d7272de17f7d69d78104c603443'
$script:ShippedIndexDigest = 'sha256:dc33a71192f9a6de9b2379fcda8ff84639a959157f6a18d4e42682fb1b2aeb7c'
$script:ShippedLegacyGenerationDigest = 'sha256:c8358890a784ff4263c6f2f25c84dd7201a9f4b8330b4f429add7339c47cad19'
$script:ShippedLegacySuppressedIds = [string[]]@()
. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1') -Scope tenant

function Get-LearningDigest {
    param([byte[]]$Bytes)
    'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function Get-LearningJsonBytes {
    param($Value)
    $script:Utf8.GetBytes((ConvertTo-Json -InputObject $Value -Depth 15 -Compress))
}

function Read-LearningSelectedBytes {
    param([string]$Path)
    return ,[IO.File]::ReadAllBytes($Path)
}

function Assert-LearningKeys {
    param($Object, [string[]]$Keys)
    if ($Object -isnot [Collections.IDictionary] -or $Object.Count -ne $Keys.Count) { throw 'Invalid learning document keys.' }
    foreach ($key in $Keys) { if (@($Object.Keys) -cnotcontains $key) { throw 'Invalid learning document keys.' } }
}

function Convert-LearningJsonElement {
    param([Text.Json.JsonElement]$Element)
    switch ($Element.ValueKind) {
        Object {
            $result = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
            foreach ($property in $Element.EnumerateObject()) {
                if ($result.ContainsKey($property.Name)) { throw 'Duplicate learning JSON key.' }
                $result.Add($property.Name, (Convert-LearningJsonElement $property.Value))
            }
            return $result
        }
        Array {
            $items = [Collections.Generic.List[object]]::new()
            foreach ($item in $Element.EnumerateArray()) { $items.Add((Convert-LearningJsonElement $item)) }
            return ,$items.ToArray()
        }
        String { return $Element.GetString() }
        Number {
            $value = 0
            if (-not $Element.TryGetInt32([ref]$value)) { throw 'Invalid learning integer.' }
            return $value
        }
        True { return $true }
        False { return $false }
        Null { return $null }
        default { throw 'Invalid learning JSON value.' }
    }
}

function Read-LearningJson {
    param([string]$Path, [int]$MaxBytes)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'Learning document absent.' }
    $info = [IO.FileInfo]::new($Path)
    if ($info.Length -gt $MaxBytes -or $info.Length -eq 0) { throw 'Learning document size.' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = $script:Utf8.GetString($bytes)
    if ($text[0] -eq [char]0xfeff) { throw 'Learning document BOM.' }
    $options = [Text.Json.JsonDocumentOptions]::new()
    $options.CommentHandling = [Text.Json.JsonCommentHandling]::Disallow
    $options.AllowTrailingCommas = $false
    $document = [Text.Json.JsonDocument]::Parse($text, $options)
    try { Convert-LearningJsonElement $document.RootElement }
    finally { $document.Dispose() }
}

function Assert-LearningPath {
    param([string]$Root, [string]$Relative)
    if ($Relative -notmatch '^(?:entries/[a-z0-9]+(?:-[a-z0-9]+)*\.md|shared-learnings\.md|tenant-learnings\.md|index\.json|provenance\.json|manifest\.json)$' -or
        $Relative.Length -gt 80) { throw 'Unconfined learning path.' }
    $base = [IO.Path]::GetFullPath($Root)
    $path = [IO.Path]::GetFullPath((Join-Path $base $Relative))
    if (-not $path.StartsWith(($base.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Unconfined learning path.'
    }
    Assert-LearningUnlinked $base
    $current = $base
    $parts = $Relative -split '/'
    # Check every existing component; a linked directory or file cannot escape its registry root.
    while ($true) {
        if (([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Linked learning path.' }
        if ($parts.Count -eq 0) { break }
        $current = Join-Path $current $parts[0]
        $parts = @($parts | Select-Object -Skip 1)
        if (-not (Test-Path -LiteralPath $current)) { throw 'Missing learning path.' }
    }
    $path
}

function Assert-LearningUnlinked {
    param([string]$Path)
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        if (([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Linked learning ancestor.' }
        $parent = [IO.Path]::GetDirectoryName($current)
        if (-not $parent -or $parent -eq $current) { break }
        $current = $parent
    }
}

function Assert-LearningStringArray {
    param($Values, [int]$Max = 16, [switch]$Empty, [string]$Pattern = '^[a-z][a-z0-9-]{0,63}$', [switch]$Wildcard)
    if ($Values -isnot [array] -or $Values.Count -gt $Max -or (-not $Empty -and $Values.Count -eq 0)) { throw 'Invalid learning array.' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($value in $Values) {
        if ($value -isnot [string] -or (-not ($Wildcard -and $value -ceq '*') -and $value -cnotmatch $Pattern) -or -not $seen.Add($value)) {
            throw 'Invalid learning array member.'
        }
    }
    if ($Wildcard -and '*' -in $Values -and $Values.Count -ne 1) { throw 'Wildcard must stand alone.' }
}

function Assert-LearningDate {
    param($Value)
    if ($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d{2}-\d{2}$') { throw 'Invalid learning date.' }
    $date = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$date) -or $date -gt [datetime]::UtcNow.Date) { throw 'Invalid learning date.' }
}

function Convert-LearningYamlScalar {
    param([string]$Text)
    if ($Text -match '[\x00-\x1f]') { throw 'Unsupported learning YAML.' }
    if ($Text.StartsWith('"')) {
        $json = [Text.Json.JsonDocument]::Parse($Text)
        try {
            if ($json.RootElement.ValueKind -ne [Text.Json.JsonValueKind]::String) { throw 'Invalid learning YAML string.' }
            return $json.RootElement.GetString()
        }
        finally { $json.Dispose() }
    }
    if ($Text.StartsWith("'")) {
        if (-not $Text.EndsWith("'") -or $Text.Length -lt 2) { throw 'Invalid learning YAML quote.' }
        return $Text.Substring(1, $Text.Length - 2).Replace("''", "'")
    }
    if ($Text -match '^(?:[!&*]|<<:)' -or $Text -match '(?:\s+#[^\s]|[\[\]\{\}])') {
        throw 'Unsupported learning YAML.'
    }
    if ($Text -match '^(?:null|true|false|\d{4}-\d{2}-\d{2})$') { throw 'Implicit learning YAML type.' }
    $Text
}

function Read-LearningEntry {
    param([byte[]]$Bytes)
    if ($Bytes.Length -gt 8192 -or $Bytes.Length -eq 0) { throw 'Learning entry size.' }
    $text = $script:Utf8.GetString($Bytes)
    if ($text[0] -eq [char]0xfeff) { throw 'Learning entry BOM.' }
    $match = [regex]::Match($text, '\A---\r?\n(?<header>.*?)\r?\n---(?:\r?\n|\z)', 'Singleline')
    if (-not $match.Success -or $script:Utf8.GetByteCount($match.Value) -gt 2048) { throw 'Learning entry frontmatter.' }
    $data = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $lines = $match.Groups['header'].Value -split '\r?\n'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -cnotmatch '^([a-z][A-Za-z_]*):(?:[ ]*(.*))?$') { throw 'Unsupported learning YAML structure.' }
        $key = $Matches[1]; $value = $Matches[2]
        if ($data.ContainsKey($key)) { throw 'Duplicate learning YAML key.' }
        if ($key -in @('profiles', 'packs', 'roles', 'supersedes')) {
            if ($value -match '^\[(.*)\]$') {
                $inner = $Matches[1]
                $items = [Collections.Generic.List[object]]::new()
                if ($inner) {
                    foreach ($part in ($inner -split ',[ ]*')) { $items.Add((Convert-LearningYamlScalar $part.Trim())) }
                }
                $data.Add($key, $items.ToArray())
            }
            elseif (-not $value) {
                $items = [Collections.Generic.List[object]]::new()
                while ($i + 1 -lt $lines.Count -and $lines[$i + 1] -match '^  - (.+)$') {
                    $i++
                    $items.Add((Convert-LearningYamlScalar $Matches[1]))
                }
                $data.Add($key, $items.ToArray())
            }
            else { throw 'Invalid learning YAML array.' }
        }
        else { $data.Add($key, (Convert-LearningYamlScalar $value)) }
    }
    Assert-LearningKeys $data @('schemaVersion', 'id', 'scope', 'profiles', 'packs', 'roles', 'trigger', 'rule', 'source_context', 'date_added', 'last_verified', 'supersedes')
    if ($data['schemaVersion'] -cne '1.0' -or $data['scope'] -cnotin $script:LearningScopes -or
        $data['id'] -cnotmatch $script:EntryIdPattern -or
        $data['id'].Substring(0, 2) -cne $script:ScopePrefix[$data['scope']]) {
        throw 'Invalid learning entry identity.'
    }
    foreach ($field in @('profiles', 'packs', 'roles')) { Assert-LearningStringArray $data[$field] -Wildcard }
    Assert-LearningStringArray $data['supersedes'] -Empty -Pattern $script:PriorIdPattern
    foreach ($prior in $data['supersedes']) {
        if ($prior -ceq $data['id'] -or $prior.Substring(0, 2) -cne $data['id'].Substring(0, 2)) { throw 'Invalid learning supersession.' }
    }
    foreach ($field in @('trigger', 'rule', 'source_context')) {
        $limit = if ($field -eq 'rule') { 512 } else { 160 }
        $value = $data[$field]
        if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or
            $value -cne $value.Normalize([Text.NormalizationForm]::FormC) -or
            $script:Utf8.GetByteCount($value) -gt $limit -or $value -match '[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]') {
            throw 'Invalid learning text.'
        }
    }
    Assert-LearningDate $data['date_added']
    Assert-LearningDate $data['last_verified']
    if ($data['last_verified'] -clt $data['date_added']) { throw 'Invalid learning verification order.' }
    $data
}

function Assert-LearningIndex {
    param($Index, [string]$Kind)
    Assert-LearningKeys $Index @('schemaVersion', 'kind', 'generation', 'generatedAt', 'corpusGenerationDigest', 'sources', 'entries', 'tombstones')
    if ($Index['schemaVersion'] -cne '1.0' -or $Index['kind'] -cne $Kind -or $Index['generation'] -isnot [int] -or
        $Index['generation'] -lt 0 -or $Index['generatedAt'] -isnot [string] -or
        $Index['generatedAt'] -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$' -or
        $Index['corpusGenerationDigest'] -cnotmatch $script:DigestPattern -or
        $Index['sources'] -isnot [array] -or $Index['sources'].Count -lt 1 -or $Index['sources'].Count -gt 32 -or
        $Index['entries'] -isnot [array] -or $Index['entries'].Count -gt 4096 -or
        $Index['tombstones'] -isnot [array] -or $Index['tombstones'].Count -gt 4096) { throw 'Invalid learning index root.' }
    $stamp = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Index['generatedAt'], "yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$stamp) -or $stamp.ToUniversalTime() -gt [datetime]::UtcNow.AddMinutes(5)) {
        throw 'Invalid learning index timestamp.'
    }
    $sources = @{}
    foreach ($source in $Index['sources']) {
        Assert-LearningKeys $source @('sourceId', 'kind', 'generationDigest')
        if ($source['sourceId'] -cnotmatch '^[0-9a-f]{32}$' -or $source['kind'] -cnotin @('shipped', 'plugin', 'workspace', 'user', 'apm', 'legacy-shared', 'legacy-tenant') -or
            $source['generationDigest'] -cnotmatch $script:DigestPattern -or $sources.ContainsKey($source['sourceId'])) { throw 'Invalid learning source.' }
        $sources[$source['sourceId']] = $source
    }
    $tuples = [Collections.Generic.List[string]]::new()
    $sourceTuples = @{}
    $identities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $slugs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $Index['entries']) {
        Assert-LearningKeys $row @('sourceId', 'id', 'scope', 'relativePath', 'profiles', 'packs', 'roles', 'triggerKeys', 'dateAdded', 'lastVerified', 'supersedes', 'fileDigest', 'fileUtf8Bytes', 'ruleUtf8Bytes', 'legacySpan', 'protected')
        $source = $sources[$row['sourceId']]
        if ($null -eq $source -or $row['scope'] -cnotin $script:LearningScopes -or
            $row['id'] -cnotmatch $script:PriorIdPattern -or
            $row['id'].Substring(0, 2) -cne $script:ScopePrefix[$row['scope']] -or
            $row['relativePath'] -cnotmatch '^(?:entries/[a-z0-9]+(?:-[a-z0-9]+)*\.md|shared-learnings\.md|tenant-learnings\.md)$' -or
            $row['relativePath'].Length -gt 80 -or $row['fileDigest'] -cnotmatch $script:DigestPattern -or
            $row['fileUtf8Bytes'] -isnot [int] -or $row['fileUtf8Bytes'] -lt 1 -or $row['ruleUtf8Bytes'] -isnot [int] -or
            $row['ruleUtf8Bytes'] -lt 1 -or $row['ruleUtf8Bytes'] -gt 512 -or $row['protected'] -isnot [bool]) {
            throw 'Invalid learning index row.'
        }
        $legacy = $row['relativePath'] -notlike 'entries/*'
        if (($legacy -and $row['id'] -cnotmatch $script:LegacyIdPattern) -or
            (-not $legacy -and $row['id'] -cnotmatch $script:EntryIdPattern)) { throw 'Invalid learning index identity.' }
        if (($legacy -and ($row['fileUtf8Bytes'] -gt 1048576 -or $null -eq $row['legacySpan'] -or
                    $source['kind'] -cnotin @('legacy-shared', 'legacy-tenant'))) -or
            (-not $legacy -and ($row['fileUtf8Bytes'] -gt 8192 -or $null -ne $row['legacySpan'] -or
                    $source['kind'] -cin @('legacy-shared', 'legacy-tenant')))) { throw 'Invalid learning index source kind.' }
        if ($legacy) {
            Assert-LearningKeys $row['legacySpan'] @('offset', 'utf8Bytes', 'digest')
            $span = $row['legacySpan']
            if ($span['offset'] -isnot [int] -or $span['offset'] -lt 0 -or $span['utf8Bytes'] -isnot [int] -or
                $span['utf8Bytes'] -lt 1 -or $span['utf8Bytes'] -gt 1024 -or
                $span['offset'] + $span['utf8Bytes'] -gt $row['fileUtf8Bytes'] -or $span['digest'] -cnotmatch $script:DigestPattern -or
                $row['relativePath'] -cne $(if ($row['scope'] -eq 'upstream') { 'shared-learnings.md' } else { 'tenant-learnings.md' })) {
                throw 'Invalid learning legacy span.'
            }
        }
        foreach ($field in @('profiles', 'packs', 'roles')) { Assert-LearningStringArray $row[$field] -Wildcard }
        Assert-LearningStringArray $row['triggerKeys'] -Empty -Max 8 -Pattern '^[a-z0-9][a-z0-9-]{0,31}$'
        Assert-LearningStringArray $row['supersedes'] -Empty -Pattern $script:PriorIdPattern
        if ($legacy -and $row['supersedes'].Count) { throw 'Invalid legacy supersession.' }
        foreach ($prior in $row['supersedes']) {
            if ($prior -ceq $row['id'] -or $prior.Substring(0, 2) -cne $row['id'].Substring(0, 2)) { throw 'Invalid learning supersession.' }
        }
        Assert-LearningDate $row['dateAdded']
        Assert-LearningDate $row['lastVerified']
        if ($row['lastVerified'] -clt $row['dateAdded']) { throw 'Invalid learning row dates.' }
        $identity = "$($row['sourceId'])/$($row['scope'])/$($row['id'])"
        $slug = if ($legacy) { "$($row['sourceId'])/$($row['relativePath'])/$($row['id'])" }
        else { "$($row['sourceId'])/$($row['relativePath'])" }
        if (-not $identities.Add($identity) -or -not $slugs.Add($slug)) { throw 'Colliding learning row.' }
        if ((Get-LearningJsonBytes $row).Length -gt 768) { throw 'Learning index row size.' }
        $tuple = @($row['sourceId'], $row['scope'], $row['id'], $row['fileDigest'], @($row['supersedes']))
        $encoded = $script:Utf8.GetString((Get-LearningJsonBytes $tuple))
        $tuples.Add($encoded)
        if (-not $sourceTuples.ContainsKey($row['sourceId'])) { $sourceTuples[$row['sourceId']] = [Collections.Generic.List[string]]::new() }
        $sourceTuples[$row['sourceId']].Add($encoded)
    }
    $tombTuples = [Collections.Generic.List[string]]::new()
    foreach ($tomb in $Index['tombstones']) {
        Assert-LearningKeys $tomb @('sourceId', 'scope', 'id', 'byId', 'approvedGenerationDigest', 'state')
        if (-not $sources.ContainsKey($tomb['sourceId']) -or $tomb['scope'] -cnotin $script:LearningScopes -or
            $tomb['id'] -cnotmatch $script:PriorIdPattern -or
            $tomb['byId'] -cnotmatch $script:EntryIdPattern -or
            $tomb['id'] -ceq $tomb['byId'] -or $tomb['id'].Substring(0, 2) -cne $tomb['byId'].Substring(0, 2) -or
            $tomb['approvedGenerationDigest'] -cnotmatch $script:DigestPattern -or $tomb['state'] -cnotin @('superseded', 'quarantined')) {
            throw 'Invalid learning tombstone.'
        }
        $tombTuple = @($tomb['sourceId'], $tomb['scope'], $tomb['id'], $tomb['byId'], $tomb['approvedGenerationDigest'], $tomb['state'])
        $tombTuples.Add($script:Utf8.GetString((Get-LearningJsonBytes $tombTuple)))
    }
    $sorted = $tuples.ToArray(); [array]::Sort($sorted, [StringComparer]::Ordinal)
    $sortedTombs = $tombTuples.ToArray(); [array]::Sort($sortedTombs, [StringComparer]::Ordinal)
    $canonical = '{"entries":[' + ($sorted -join ',') + '],"tombstones":[' + ($sortedTombs -join ',') + ']}'
    if ((Get-LearningDigest $script:Utf8.GetBytes($canonical)) -cne $Index['corpusGenerationDigest']) { throw 'Learning index generation mismatch.' }
    foreach ($source in $Index['sources']) {
        if ($source['kind'] -like 'legacy-*') {
            $rows = @($Index['entries'] | Where-Object { $_['sourceId'] -ceq $source['sourceId'] })
            if (-not $rows.Count -or @($rows | Where-Object {
                        $_['fileDigest'] -cne $source['generationDigest'] -or
                        $_['relativePath'] -cne $(if ($source['kind'] -eq 'legacy-shared') { 'shared-learnings.md' } else { 'tenant-learnings.md' })
                    }).Count) { throw 'Invalid legacy source generation.' }
        }
        else {
            $items = [string[]]::new(0)
            if ($sourceTuples.ContainsKey($source['sourceId'])) { $items = $sourceTuples[$source['sourceId']].ToArray() }
            [array]::Sort($items, [StringComparer]::Ordinal)
            if ((Get-LearningDigest $script:Utf8.GetBytes(('[' + ($items -join ',') + ']'))) -cne $source['generationDigest']) {
                throw 'Learning source generation mismatch.'
            }
        }
    }
}

function Get-LearningRegistry {
    param([string]$RepoRoot, [string]$SquadRoot, [string]$SkillRoot, [string]$UserRoot)
    $candidates = @(
        @{ Root = $SkillRoot; Kinds = @('shipped', 'legacy-shared'); Scopes = @('upstream') }
        @{ Root = (Join-Path $RepoRoot '.github/skills/squad'); Kinds = @('plugin', 'legacy-shared'); Scopes = @('upstream') }
        @{ Root = (Join-Path $RepoRoot '.agents/skills/squad'); Kinds = @('plugin', 'legacy-shared'); Scopes = @('upstream') }
        @{ Root = (Join-Path $RepoRoot 'squad-src/.github/skills/squad'); Kinds = @('plugin', 'legacy-shared'); Scopes = @('upstream') }
        @{ Root = (Join-Path $RepoRoot '.github/skills/squad-learnings-tenant'); Kinds = @('plugin', 'workspace', 'legacy-tenant'); Scopes = @('tenant') }
        @{ Root = (Join-Path $RepoRoot '.agents/skills/squad-learnings-tenant'); Kinds = @('apm', 'legacy-tenant'); Scopes = @('tenant') }
        @{ Root = (Join-Path $RepoRoot 'squad-src/.github/skills/squad-learnings-tenant'); Kinds = @('plugin', 'workspace', 'legacy-tenant'); Scopes = @('tenant') }
        @{ Root = (Join-Path $SquadRoot 'learnings'); Kinds = @('workspace'); Scopes = @('local') }
        # One tracked project folder per repository, shared by every member
        # squad; its index is a derived, git-ignored copy under each root.
        @{ Root = (Join-Path $RepoRoot '.github/squad-learnings'); Kinds = @('workspace'); Scopes = @('project')
            IndexRoot = (Join-Path $SquadRoot 'learnings/project-index') }
    )
    if ($UserRoot) {
        $candidates += @{ Root = (Join-Path $UserRoot '.github/skills/squad-learnings-tenant'); Kinds = @('user', 'legacy-tenant'); Scopes = @('tenant') }
        $candidates += @{ Root = (Join-Path $UserRoot '.agents/skills/squad-learnings-tenant'); Kinds = @('user', 'legacy-tenant'); Scopes = @('tenant') }
    }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $candidates) {
        if (-not (Test-Path -LiteralPath $item.Root -PathType Container)) { continue }
        $root = [IO.Path]::GetFullPath($item.Root)
        if (-not $seen.Add($root)) { continue }
        try {
            Assert-LearningUnlinked $root
        }
        catch { continue }
        [pscustomobject]@{ Root = $root; Kinds = $item.Kinds; Scopes = $item.Scopes; Tenant = 'tenant' -in $item.Scopes
            IndexRoot = $(if ($item.ContainsKey('IndexRoot')) { [IO.Path]::GetFullPath($item.IndexRoot) } else { $null }) }
    }
}

function Read-LearningLegacyRows {
    param([byte[]]$Bytes, [string]$Scope, [int]$MaxRows = 4096)
    if ($Bytes.Length -lt 1 -or $Bytes.Length -gt 1048576 -or $Scope -cnotin @('tenant', 'upstream')) {
        throw 'Invalid legacy table bounds.'
    }
    $text = $script:Utf8.GetString($Bytes)
    if ($text[0] -eq [char]0xfeff -or $text -match '\r(?!\n)') { throw 'Invalid legacy table encoding.' }
    $expected = if ($Scope -eq 'tenant') { 'TL' } else { 'SL' }
    $all = [regex]::Matches($text, '(?m)^\|[^\r\n]*(?:\r?\n|$)')
    $rows = [Collections.Generic.List[object]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $header = $false
    foreach ($match in $all) {
        $cells = @($match.Value.TrimEnd("`r", "`n").Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if (-not $header -and $cells.Count -ne 6) { continue }
        if ($cells.Count -ne 6) { throw 'Invalid legacy table row.' }
        if ($cells[0] -ceq 'id' -and -not $header) { $header = $true; continue }
        if ($cells[0] -match '^[-: ]+$' -and $header) { continue }
        if (-not $header -or $cells[0] -cnotmatch "^$expected-[0-9]{3,}$" -or
            -not $seen.Add($cells[0]) -or $rows.Count -ge $MaxRows) { throw 'Invalid legacy table row.' }
        $span = $script:Utf8.GetBytes($match.Value)
        $offset = $script:Utf8.GetByteCount($text.Substring(0, $match.Index))
        if ($span.Length -gt 1024 -or $offset + $span.Length -gt $Bytes.Length) { throw 'Invalid legacy row span.' }
        $profiles = if ($cells[3] -match '^All profiles(?:\s|$)') { @('*') }
        elseif ($cells[3] -match '^([A-Z][a-z]+) profile$') { @($Matches[1].ToLowerInvariant()) }
        else { throw 'Invalid legacy applicability.' }
        Assert-LearningDate $cells[5]
        foreach ($field in @(1, 2, 4)) {
            if ([string]::IsNullOrWhiteSpace($cells[$field]) -or
                $script:Utf8.GetByteCount($cells[$field]) -gt $(if ($field -eq 2) { 512 } else { 160 })) {
                throw 'Invalid legacy row field.'
            }
        }
        $rows.Add([pscustomobject]@{
                Id = $cells[0]; Cells = $cells; Profiles = $profiles
                Offset = $offset; SpanBytes = $span; Digest = (Get-LearningDigest $span)
            })
    }
    if (-not $header) { throw 'Missing legacy table header.' }
    return ,$rows.ToArray()
}

function Read-LearningLegacy {
    param([string]$Path, $Row)
    $size = [IO.FileInfo]::new($Path).Length
    if ($size -ne $Row['fileUtf8Bytes'] -or $size -gt 1048576) { throw 'Stale legacy table.' }
    # The validated cold index pins the table generation. A hot read verifies only
    # the selected span and its bounds; it must not hash/read the whole table.
    $span = $Row['legacySpan']
    $bytes = [byte[]]::new($span['utf8Bytes'])
    $stream = [IO.File]::OpenRead($Path)
    try {
        $null = $stream.Seek($span['offset'], [IO.SeekOrigin]::Begin)
        $stream.ReadExactly($bytes)
    }
    finally { $stream.Dispose() }
    if ((Get-LearningDigest $bytes) -cne $span['digest']) { throw 'Stale legacy span.' }
    $text = $script:Utf8.GetString($bytes).TrimEnd("`r", "`n")
    $cells = @($text.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
    if ($cells.Count -ne 6 -or $cells[0] -cne $Row['id'] -or $cells[0] -cnotmatch $script:LegacyIdPattern -or
        $cells[2].Length -eq 0 -or
        $script:Utf8.GetByteCount($cells[2]) -ne $Row['ruleUtf8Bytes'] -or $cells[5] -cne $Row['dateAdded']) {
        throw 'Invalid legacy learning row.'
    }
    $legacyProfiles = if ($cells[3] -match '^All profiles(?:\s|$)') { @('*') }
    elseif ($cells[3] -match '^([A-Z][a-z]+) profile$') { @($Matches[1].ToLowerInvariant()) }
    else { throw 'Unrecognized legacy applicability.' }
    if ((@($Row['profiles']) -join ',') -cne ($legacyProfiles -join ',')) { throw 'Stale legacy applicability.' }
    # A legacy table has no role keys: scope/profile/role admission is solely in its cold metadata adapter.
    [pscustomobject]@{ Rule = $cells[2]; Trigger = $cells[1] }
}

function Read-LearningProvenance {
    param([string]$Corpus, [string]$Scope, $Index, [byte[]]$IndexBytes, [switch]$Shipped)
    $path = Assert-LearningPath $Corpus 'provenance.json'
    $pin = Read-LearningJson $path 32768
    Assert-LearningKeys $pin @('schemaVersion', 'kind', 'sourceId', 'scope', 'relativePath',
        'fileDigest', 'corpusGenerationDigest', 'suppressedIds', 'legacy')
    if ($pin['schemaVersion'] -cne '1.0' -or $pin['kind'] -cnotin @('pack', 'legacy-shared', 'legacy-tenant') -or
        $pin['scope'] -cne $Scope -or $pin['sourceId'] -cnotmatch '^[0-9a-f]{32}$' -or
        $pin['relativePath'] -cne 'index.json' -or $pin['fileDigest'] -cnotmatch $script:DigestPattern -or
        $pin['corpusGenerationDigest'] -cnotmatch $script:DigestPattern -or
        $pin['suppressedIds'] -isnot [array] -or $pin['suppressedIds'].Count -gt 4096) {
        throw 'Invalid learning provenance.'
    }
    if ($null -ne $pin['legacy']) {
        Assert-LearningKeys $pin['legacy'] @('relativePath', 'digest')
        if ($pin['legacy']['relativePath'] -cne $(if ($Scope -eq 'tenant') { 'tenant-learnings.md' } else { 'shared-learnings.md' }) -or
            $pin['legacy']['digest'] -cnotmatch $script:DigestPattern) { throw 'Invalid learning legacy provenance.' }
    }
    $previous = ''
    foreach ($id in $pin['suppressedIds']) {
        if ($id -isnot [string] -or $id -cnotmatch $script:PriorIdPattern -or
            $id.Substring(0, 2) -cne $script:ScopePrefix[$Scope] -or
            [StringComparer]::Ordinal.Compare($previous, $id) -ge 0) { throw 'Invalid learning suppression.' }
        $previous = $id
    }
    if ($Shipped -and ($pin['kind'] -cne 'legacy-shared' -or
            $pin['sourceId'] -cne $script:ShippedLegacySourceId -or
            $pin['fileDigest'] -cne $script:ShippedIndexDigest -or
            $pin['corpusGenerationDigest'] -cne $script:ShippedLegacyGenerationDigest -or
            $null -eq $pin['legacy'] -or $pin['legacy']['digest'] -cne $script:ShippedLegacyDigest -or
            $pin['legacy']['relativePath'] -cne 'shared-learnings.md' -or
            (@($pin['suppressedIds']) -join ',') -cne ($script:ShippedLegacySuppressedIds -join ','))) {
        throw 'Unverified shipped provenance.'
    }
    if ($null -ne $Index) {
        $legacy = @($Index['sources'] | Where-Object { $_['kind'] -like 'legacy-*' })
        $primary = @($Index['sources'] | Where-Object { $_['kind'] -notlike 'legacy-*' })
        $rows = @($Index['entries'] | Where-Object { $_['legacySpan'] })
        $expectedSource = if ($legacy.Count) { $legacy[0]['sourceId'] }
        elseif ($primary.Count) { $primary[0]['sourceId'] }
        else { '' }
        $expectedKind = if ($legacy.Count -and -not @($Index['entries'] | Where-Object { -not $_['legacySpan'] }).Count) {
            $legacy[0]['kind']
        } else { 'pack' }
        $tombIds = [string[]]@($Index['tombstones'] | ForEach-Object { $_['id'] })
        [array]::Sort($tombIds, [StringComparer]::Ordinal)
        if ($legacy.Count -gt 1 -or $primary.Count -gt 1 -or
            $pin['sourceId'] -cne $expectedSource -or $pin['kind'] -cne $expectedKind -or
            $pin['fileDigest'] -cne (Get-LearningDigest $IndexBytes) -or
            $pin['corpusGenerationDigest'] -cne $Index['corpusGenerationDigest'] -or
            (@($pin['suppressedIds']) -join ',') -cne ($tombIds -join ',') -or
            ($legacy.Count -eq 0) -ne ($null -eq $pin['legacy']) -or
            ($legacy.Count -and ($pin['legacy']['digest'] -cne $legacy[0]['generationDigest'] -or
                    $pin['legacy']['relativePath'] -cne $(if ($Scope -eq 'tenant') { 'tenant-learnings.md' } else { 'shared-learnings.md' }) -or
                    @($rows | Where-Object { $_['sourceId'] -cne $pin['sourceId'] -or
                            $_['fileDigest'] -cne $pin['legacy']['digest'] }).Count))) {
            throw 'Unbound learning provenance.'
        }
        foreach ($row in $Index['entries']) {
            if ($row['scope'] -cne $Scope -or
                (-not $row['legacySpan'] -and $primary.Count -ne 1) -or
                (-not $row['legacySpan'] -and $row['sourceId'] -cne $primary[0]['sourceId'])) {
                throw 'Unbound learning provenance row.'
            }
        }
        foreach ($tomb in $Index['tombstones']) {
            if ($tomb['scope'] -cne $Scope -or
                -not @($Index['entries'] | Where-Object { $_['id'] -ceq $tomb['id'] -and $_['sourceId'] -ceq $tomb['sourceId'] }).Count) {
                throw 'Unbound learning provenance tombstone.'
            }
        }
    }
    $pin
}

function Read-LearningLegacyFallback {
    param([string]$Corpus, [string]$LegacyRoot, [string]$Scope, $Provenance, [switch]$Shipped)
    if ($null -eq $Provenance['legacy'] -or $Scope -in @('local', 'project')) { throw 'Missing reviewed legacy provenance.' }
    $relative = $Provenance['legacy']['relativePath']
    $path = Assert-LearningPath $LegacyRoot $relative
    $size = [IO.FileInfo]::new($path).Length
    if ($size -lt 1 -or $size -gt 16384) { throw 'Invalid fallback legacy bounds.' }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -ne $size -or (Get-LearningDigest $bytes) -cne $Provenance['legacy']['digest']) {
        throw 'Changed fallback legacy generation.'
    }
    $items = Read-LearningLegacyRows -Bytes $bytes -Scope $Scope -MaxRows 8
    if (-not $items.Count) { throw 'Empty fallback legacy generation.' }
    foreach ($id in $Provenance['suppressedIds']) {
        if ($id -cmatch $script:LegacyIdPattern -and
            -not @($items | Where-Object { $_.Id -ceq $id }).Count) { throw 'Unbound fallback suppression.' }
    }
    $rows = [Collections.Generic.List[object]]::new()
    foreach ($item in $items) {
        $cells = $item.Cells
        $null = Get-LearningSafeRule $cells[2]
        if (-not $Shipped) {
            $safe = Test-SquadLearningFields -Fields ([ordered]@{
                    trigger = $cells[1]; rule = $cells[2]; source_context = $cells[4]
                }) -Scope $Scope
            if (-not $safe.safe -or $safe.fields.trigger -cne $cells[1] -or
                $safe.fields.rule -cne $cells[2] -or $safe.fields.source_context -cne $cells[4]) {
                throw 'Unsafe fallback legacy row.'
            }
        }
        $row = @{
            sourceId = $Provenance['sourceId']; id = $item.Id; scope = $Scope
            relativePath = $relative; profiles = @($item.Profiles)
            packs = @('*'); roles = @($(if ($Scope -eq 'tenant') { 'developer' } else { 'coordinator' }))
            triggerKeys = @(); dateAdded = $cells[5]; lastVerified = $cells[5]; supersedes = @()
            fileDigest = $Provenance['legacy']['digest']; fileUtf8Bytes = [int]$size
            ruleUtf8Bytes = $script:Utf8.GetByteCount($cells[2])
            legacySpan = @{ offset = $item.Offset; utf8Bytes = $item.SpanBytes.Length; digest = $item.Digest }
            protected = $false
        }
        $rows.Add([pscustomobject]@{
                Row = $row; Corpus = $Corpus; LegacyRoot = $LegacyRoot
                Shipped = [bool]$Shipped; Fallback = $true; FallbackLegacy = $true
            })
    }
    [pscustomobject]@{ Rows = $rows.ToArray(); SuppressedIds = [string[]]@($Provenance['suppressedIds']) }
}

function Get-LearningSafeRule {
    param([string]$Rule)
    if ($Rule -match '[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]' -or $Rule -match '<<<|>>>') {
        throw 'Unsafe learning delimiter.'
    }
    $Rule.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('|', '&#124;').Replace('`', '&#96;')
}

function Test-LearningMatch {
    param($Row, [string]$ActiveProfile, [string[]]$Packs, [string]$Role)
    $roleMatch = @($Row['roles']) -ccontains $Role -or @($Row['roles']) -ccontains '*'
    $profileMatch = @($Row['profiles']) -ccontains $ActiveProfile -or @($Row['profiles']) -ccontains '*'
    $packMatch = @($Row['packs']) -ccontains '*' -or @($Row['packs'] | Where-Object { $_ -cin $Packs }).Count -gt 0
    $roleMatch -and $profileMatch -and $packMatch
}

function Get-LearningSettingsPath {
    # With -Inherit, a federation member without its own settings file reads
    # the federation root's file; the member's own file always wins.
    param([string]$SquadRoot, [switch]$Inherit)
    $path = Join-Path $SquadRoot 'learning-settings.json'
    if (-not $Inherit -or (Test-Path -LiteralPath $path)) { return $path }
    $full = [IO.Path]::GetFullPath($SquadRoot).TrimEnd('\', '/')
    $members = [IO.Path]::GetDirectoryName($full)
    if ($members -and [IO.Path]::GetFileName($members) -ceq 'members' -and
        [IO.Path]::GetFileName($full) -cmatch '^[a-z0-9][a-z0-9-]*$') {
        $federation = [IO.Path]::GetDirectoryName($members)
        $rootPath = Join-Path $federation 'learning-settings.json'
        if ((Test-Path -LiteralPath (Join-Path $federation 'federation.md') -PathType Leaf) -and
            (Test-Path -LiteralPath $rootPath)) { return $rootPath }
    }
    $path
}

function ConvertTo-LearningSettingsRoute {
    # Legacy 2.0 reviewMode quiet reads as a route with scope off; the
    # schema itself only accepts ask-per-learning or route.
    param([Collections.IDictionary]$Settings)
    if ($Settings['reviewMode'] -ceq 'quiet' -and @($Settings.Keys) -cnotcontains 'route') {
        $mapped = [ordered]@{}
        foreach ($key in $Settings.Keys) { $mapped[$key] = $Settings[$key] }
        $mapped['reviewMode'] = 'route'
        $mapped['route'] = [ordered]@{ scope = 'off' }
        return $mapped
    }
    $Settings
}

function Read-LearningSettings {
    param([string]$SquadRoot, [switch]$WithQuery, [switch]$Inherit)
    $path = Get-LearningSettingsPath -SquadRoot $SquadRoot -Inherit:$Inherit
    # No saved review mode yet (missing, 1.0 or invalid) is effectively a
    # route that keeps nothing; the first attended learning asks once.
    $unrouted = [ordered]@{ scope = 'off' }
    if (-not (Test-Path -LiteralPath $path)) {
        if ($WithQuery) { return [pscustomobject]@{ query = $false; propose = $false; feedback = $false
            reviewMode = 'route'; route = $unrouted; storage = 'local-only'; bindingId = $null } }
        return 'local-only'
    }
    $unsupported = $false
    try {
        Assert-LearningUnlinked $path
        $settings = Read-LearningJson $path 2048
        $unsupported = $settings -isnot [Collections.IDictionary] -or $settings['schemaVersion'] -cne '1.0'
        if ($settings -is [Collections.IDictionary] -and $settings['schemaVersion'] -ceq '2.0') {
            # Query and remote switches stay display-only in 2.0; the review
            # mode and standing route are read for the attended review and the
            # writers' routed step.
            Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Global
            $settings = ConvertTo-LearningSettingsRoute $settings
            $check = Test-SquadArtifactContract -Name 'learning-settings.v2' -Value $settings
            if (-not $check.valid) {
                return [pscustomobject]@{ query = $false; propose = $false; feedback = $false
                    storage = 'local-only'; bindingId = $null
                    reviewMode = 'route'; route = $unrouted; status = 'blocked'; reasonCode = $check.reasonCode }
            }
            $route = $null
            if (@($settings.Keys) -ccontains 'route') {
                $route = [ordered]@{ scope = [string]$settings['route']['scope'] }
                if (@($settings['route'].Keys) -ccontains 'connectionBindingId') {
                    $route['connectionBindingId'] = [string]$settings['route']['connectionBindingId']
                }
            }
            return [pscustomobject]@{
                query = $false; propose = $false; feedback = $false
                storage = 'local-only'; bindingId = $null
                reviewMode = [string]$settings['reviewMode']
                route = $route
                status = 'configured-disabled'; reasonCode = 'ok'
            }
        }
        if ($unsupported) { throw 'Unsupported learning settings version.' }
        Assert-LearningKeys $settings @('schemaVersion', 'storage', 'connectionBindingId', 'switches')
        Assert-LearningKeys $settings['switches'] @('query', 'propose', 'feedback')
        if ($settings['schemaVersion'] -cne '1.0' -or $settings['storage'] -cnotin @('local-only', 'organization-github', 'sharepoint-tenant', 'managed-tenant') -or
            (($settings['storage'] -ceq 'local-only') -ne ($null -eq $settings['connectionBindingId']))) { throw 'Invalid learning preference.' }
        if ($null -ne $settings['connectionBindingId'] -and
            ($settings['connectionBindingId'] -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
                $settings['connectionBindingId'].Length -gt 64)) { throw 'Invalid learning preference.' }
        foreach ($field in @('query', 'propose', 'feedback')) {
            if ($settings['switches'][$field] -isnot [bool]) { throw 'Invalid learning switch.' }
        }
        # A preference is not a connection, authorization, proposal or remote read.
        if ($WithQuery) { return [pscustomobject]@{
            query = [bool]$settings['switches']['query']
            propose = [bool]$settings['switches']['propose']
            feedback = [bool]$settings['switches']['feedback']
            reviewMode = 'route'
            route = $unrouted
            storage = [string]$settings['storage']
            bindingId = $settings['connectionBindingId']
        } }
        return 'valid'
    }
    catch {
        if ($unsupported) {
            return [pscustomobject]@{ query = $false; propose = $false; feedback = $false
                storage = 'local-only'; bindingId = $null
                reviewMode = 'route'; route = $unrouted; status = 'blocked'; reasonCode = 'artifact-invalid-schema' }
        }
        if ($WithQuery) { return [pscustomobject]@{ query = $false; propose = $false; feedback = $false
            reviewMode = 'route'; route = $unrouted; storage = 'local-only'; bindingId = $null } }
        return 'local-only'
    }
}

function Get-LearningProjectListingDigest {
    # Names and byte sizes only, never content: the brief compares this
    # listing with the derived index manifest without reading entry bytes.
    param([string]$Corpus)
    $entries = Join-Path $Corpus 'entries'
    $lines = [Collections.Generic.List[string]]::new()
    if (Test-Path -LiteralPath $entries) {
        Assert-LearningUnlinked $entries
        if (-not (Test-Path -LiteralPath $entries -PathType Container)) { return $null }
        foreach ($item in [IO.DirectoryInfo]::new($entries).EnumerateFileSystemInfos()) {
            if ($item.Name -ceq '.gitkeep' -and $item -is [IO.FileInfo]) { continue }
            if ($lines.Count -ge 4096) { return $null }
            $size = if ($item -is [IO.FileInfo]) { $item.Length } else { -1 }
            $lines.Add("$($item.Name)`t$size")
        }
    }
    $sorted = $lines.ToArray(); [array]::Sort($sorted, [StringComparer]::Ordinal)
    [pscustomobject]@{
        Entries = $sorted.Count
        Digest = (Get-LearningDigest $script:Utf8.GetBytes(("squad-project-learnings-v1`n" + (@($sorted | ForEach-Object { "$_`n" }) -join ''))))
    }
}

function Test-LearningProjectManifest {
    param([string]$IndexRoot, [string]$ListingDigest, [string]$IndexDigest)
    try {
        $path = Assert-LearningPath $IndexRoot 'manifest.json'
        $manifest = Read-LearningJson $path 1024
        Assert-LearningKeys $manifest @('schemaVersion', 'kind', 'entriesDigest', 'indexDigest')
        $manifest['schemaVersion'] -ceq '1.0' -and $manifest['kind'] -ceq 'project-learning-manifest' -and
            $manifest['entriesDigest'] -ceq $ListingDigest -and $manifest['indexDigest'] -ceq $IndexDigest
    }
    catch { $false }
}

function Get-SquadLearnings {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [Parameter(Mandatory)][string]$SquadRoot,
        [Parameter(Mandatory)][string]$SkillRoot,
        [string]$ActiveProfile,
        [string[]]$Packs = @(),
        [string]$Role,
        [ValidateSet('both', 'coordinator', 'role')][string]$Audience = 'both',
        [string[]]$SuppressId = @(),
        [string]$UserRoot = $HOME
    )
    $iqPreference = Read-LearningSettings $SquadRoot -WithQuery
    $selected = [Collections.Generic.List[object]]::new()
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('## Local learnings (advisory data only)')
    $lines.Add('<<<DATA>>>')
    $repair = $false; $capacity = $false; $tenantLegacyUnverified = $false; $projectStale = $false
    if ($ActiveProfile -cnotmatch '^[a-z][a-z0-9-]{0,63}$') { $ActiveProfile = '' }
    $Packs = @($Packs | Where-Object { $_ -cmatch '^[a-z][a-z0-9-]{0,63}$' } | Select-Object -Unique)
    if ($Role -cnotmatch '^[a-z][a-z0-9-]{0,63}$' -or $Role -ceq 'coordinator') { $Role = '' }
    $candidateRows = [Collections.Generic.List[object]]::new()
    $tombstones = [Collections.Generic.List[object]]::new()
    $fallbackSuppressedIds = [Collections.Generic.List[string]]::new()
    foreach ($registry in @(Get-LearningRegistry -RepoRoot $RepoRoot -SquadRoot $SquadRoot -SkillRoot $SkillRoot -UserRoot $UserRoot)) {
        $project = $registry.Scopes[0] -ceq 'project'
        $corpus = if ($project -or $registry.Root -eq (Join-Path $SquadRoot 'learnings')) { $registry.Root } else { Join-Path $registry.Root 'learnings' }
        # The tracked project folder holds only entries; its reviewed index and
        # sidecar are derived under the active squad root and never rebuilt here.
        $indexRoot = if ($project) { $registry.IndexRoot } else { $corpus }
        $indexPath = Join-Path $indexRoot 'index.json'
        $indexExists = Test-Path -LiteralPath $indexPath
        $listing = $null
        if ($project) {
            try { $listing = Get-LearningProjectListingDigest $corpus } catch { $listing = $null }
            if (-not $indexExists) {
                if ($null -eq $listing -or $listing.Entries -gt 0) { $repair = $true; $projectStale = $true }
                continue
            }
        }
        if ($indexExists) {
            try {
                $null = Assert-LearningPath $indexRoot 'index.json'
                $index = Read-LearningJson $indexPath 4194304
                Assert-LearningIndex $index 'pack'
                $shipped = -not $registry.Tenant -and $registry.Root -eq [IO.Path]::GetFullPath($SkillRoot)
                $pin = Read-LearningProvenance -Corpus $indexRoot -Scope $registry.Scopes[0] `
                    -Index $index -IndexBytes ([IO.File]::ReadAllBytes($indexPath)) -Shipped:$shipped
                foreach ($source in $index['sources']) {
                    if ($source['kind'] -cnotin $registry.Kinds) { throw 'Unregistered learning source.' }
                }
                foreach ($row in $index['entries']) {
                    if ($row['scope'] -cnotin $registry.Scopes -or
                        ($row['relativePath'] -eq 'shared-learnings.md' -and $row['scope'] -cne 'upstream') -or
                        ($row['relativePath'] -eq 'tenant-learnings.md' -and $row['scope'] -cne 'tenant')) { throw 'Unbound learning scope.' }
                }
                foreach ($tomb in $index['tombstones']) {
                    if ($tomb['scope'] -cnotin $registry.Scopes) { throw 'Unbound learning tombstone.' }
                    $tombstones.Add($tomb)
                }
                # A stale project index still serves only its verified rows;
                # a listing change never admits an unindexed entry.
                if ($project -and ($null -eq $listing -or
                        -not (Test-LearningProjectManifest $indexRoot $listing.Digest $pin['fileDigest']))) {
                    $repair = $true; $projectStale = $true
                }
                foreach ($row in $index['entries']) {
                    $candidateRows.Add([pscustomobject]@{
                            Row = $row; Corpus = $corpus
                            LegacyRoot = $(if ($registry.Tenant) { $registry.Root } else { $corpus })
                            Shipped = ($registry.Root -eq [IO.Path]::GetFullPath($SkillRoot))
                        })
                }
                continue
            }
            catch { $repair = $true; if ($project) { $projectStale = $true; continue } }
        }
        elseif (Test-Path -LiteralPath $corpus -PathType Container) {
            # The derived project index alone is not an unindexed private corpus.
            if (-not ($registry.Scopes[0] -ceq 'local' -and -not @([IO.Directory]::EnumerateFileSystemEntries($corpus) |
                            Where-Object { [IO.Path]::GetFileName($_) -cne 'project-index' }).Count)) { $repair = $true }
        }
        # An invalid existing index is never fallback authority. A missing
        # index may use only a reviewed sidecar-pinned legacy table; per-file
        # headers cannot recover historical suppression. Other indexed roots
        # may still contribute their own verified identities.
        if ($registry.Tenant -and $indexExists) {
            $repair = $true; $tenantLegacyUnverified = $true
            continue
        }
        # Shipped requires immutable independent pins; Tenant requires the
        # registered source's reviewed-generation sidecar and exact legacy
        # table. Neither path promotes an unindexed per-file header.
        if (-not $indexExists -and (Test-Path -LiteralPath $corpus -PathType Container) -and
            ($registry.Tenant -or $registry.Root -eq [IO.Path]::GetFullPath($SkillRoot))) {
            try {
                $shipped = -not $registry.Tenant
                $scope = $registry.Scopes[0]
                $pin = Read-LearningProvenance -Corpus $corpus -Scope $scope -Shipped:$shipped
                $fallback = Read-LearningLegacyFallback -Corpus $corpus `
                    -LegacyRoot $(if ($registry.Tenant) { $registry.Root } else { $corpus }) `
                    -Scope $scope -Provenance $pin -Shipped:$shipped
                foreach ($candidate in $fallback.Rows) { $candidateRows.Add($candidate) }
                foreach ($id in $fallback.SuppressedIds) { $fallbackSuppressedIds.Add($id) }
            }
            catch { $repair = $true; if ($registry.Tenant) { $tenantLegacyUnverified = $true } }
            continue
        }
        if ($registry.Tenant -and ((Test-Path -LiteralPath $corpus) -or
                (Test-Path -LiteralPath (Join-Path $registry.Root 'tenant-learnings.md')))) {
            $repair = $true; $tenantLegacyUnverified = $true
        }
    }
    $suppressed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($id in $SuppressId) {
        if ($id -cmatch $script:EntryIdPattern -or $id -cmatch $script:LegacyIdPattern) { $null = $suppressed.Add($id) }
    }
    foreach ($tomb in $tombstones) { $null = $suppressed.Add($tomb['id']) }
    foreach ($id in $fallbackSuppressedIds) { $null = $suppressed.Add($id) }
    $known = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($candidate in $candidateRows) {
        $row = $candidate.Row
        foreach ($prior in $row['supersedes']) { $null = $suppressed.Add($prior) }
        $identity = "$($row['scope'])/$($row['id'])"
        if ($known.ContainsKey($identity)) {
            if (($candidate.PSObject.Properties['Fallback'] -and $candidate.Fallback) -or $known[$identity] -cne $row['fileDigest']) {
                $null = $suppressed.Add($row['id']); $repair = $true
            }
        }
        else { $known.Add($identity, $row['fileDigest']) }
    }
    $seenIdentities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $admitted = [Collections.Generic.List[object]]::new()
    foreach ($candidate in $candidateRows) {
        $row = $candidate.Row
        if ($suppressed.Contains($row['id']) -or -not $ActiveProfile -or
            (-not (Test-LearningMatch -Row $row -ActiveProfile $ActiveProfile -Packs $Packs -Role 'coordinator') -and
                (-not $Role -or -not (Test-LearningMatch -Row $row -ActiveProfile $ActiveProfile -Packs $Packs -Role $Role)))) { continue }
        # Conflicting packaged copies of one ID cannot claim separate authority.
        $key = "$($row['scope'])/$($row['id'])"
        if (-not $seenIdentities.Add($key)) { continue }
        # Project entries were reviewed in a pull request, so they outrank private ones.
        $score = if ($candidate.Shipped -and $row['protected']) { 0 } elseif ($row['scope'] -eq 'project') { 1 }
        elseif ($row['scope'] -eq 'local') { 2 } elseif ($row['scope'] -eq 'tenant') { 3 } else { 4 }
        $admitted.Add([pscustomobject]@{ Candidate = $candidate; Rank = ('{0}|{1}|{2}|{3}|{4}|{5}' -f $score,
                    $(if (@($row['roles']) -ccontains '*' ) { 1 } else { 0 }),
                    $(if (@($row['profiles']) -ccontains '*' ) { 1 } else { 0 }),
                    $(if (@($row['packs']) -ccontains '*' ) { 1 } else { 0 }),
                    (99999999 - [int]$row['lastVerified'].Replace('-', '')).ToString('D8'), $key) })
    }
    $ranked = $admitted.ToArray()
    [array]::Sort($ranked, [Comparison[object]]{ param($a, $b) [StringComparer]::Ordinal.Compare($a.Rank, $b.Rank) })
    $seenRules = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $seenIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    # The project hint is no longer than the generic one, so swapping it in
    # after a failed project read keeps the reserved block within 2 KiB.
    $genericRepairLine = 'Index or selected content needs cold verification; no hot repair or scope fallback.'
    $projectRepairLine = 'Project index stale; run Update-SquadProjectLearningIndex.ps1 at turn start.'
    $repairLine = if ($tenantLegacyUnverified) {
        'Tenant legacy index/provenance unverified; local-only pending cold review.'
    } elseif ($projectStale) { $projectRepairLine }
    else { $genericRepairLine }
    $buckets = if ($Audience -eq 'role') { if ($Role) { @($Role) } else { @() } }
    elseif ($Audience -eq 'coordinator' -or -not $Role) { @('coordinator') }
    else { @('coordinator', $Role) }
    foreach ($bucket in $buckets) {
        $count = 0; $reads = 0
        foreach ($item in $ranked) {
            if ($count -ge 2 -or $reads -ge 8) { break }
            $candidate = $item.Candidate; $row = $candidate.Row
            if ($suppressed.Contains($row['id']) -or $seenIds.Contains("$($row['scope'])/$($row['id'])") -or
                -not (Test-LearningMatch -Row $row -ActiveProfile $ActiveProfile -Packs $Packs -Role $bucket)) { continue }
            $reads++
            try {
                $registeredRoot = if ($null -ne $row['legacySpan']) { $candidate.LegacyRoot } else { $candidate.Corpus }
                $path = Assert-LearningPath $registeredRoot $row['relativePath']
                if ($null -ne $row['legacySpan']) {
                    if ($candidate.PSObject.Properties['FallbackLegacy'] -and $candidate.FallbackLegacy) {
                        $file = [IO.FileInfo]::new($path)
                        if ($file.Length -gt 16384 -or $file.Length -ne $row['fileUtf8Bytes'] -or
                            (Get-LearningDigest ([IO.File]::ReadAllBytes($path))) -cne $row['fileDigest']) {
                            throw 'Changed fallback legacy table.'
                        }
                    }
                    $legacy = Read-LearningLegacy -Path $path -Row $row
                    $rule = $legacy.Rule; $trigger = $legacy.Trigger
                }
                else {
                    if ([IO.FileInfo]::new($path).Length -ne $row['fileUtf8Bytes']) { throw 'Stale learning entry.' }
                    $bytes = Read-LearningSelectedBytes $path
                    $digest = Get-LearningDigest $bytes
                    if ($candidate.PSObject.Properties['Fallback'] -and $candidate.Fallback) { $row['fileDigest'] = $digest }
                    elseif ($digest -cne $row['fileDigest']) { throw 'Stale learning entry.' }
                    $entry = Read-LearningEntry $bytes
                    if ($entry['id'] -cne $row['id'] -or $entry['scope'] -cne $row['scope'] -or
                        $entry['date_added'] -cne $row['dateAdded'] -or $entry['last_verified'] -cne $row['lastVerified'] -or
                        $script:Utf8.GetByteCount($entry['rule']) -ne $row['ruleUtf8Bytes']) { throw 'Stale learning metadata.' }
                    foreach ($field in @('profiles', 'packs', 'roles', 'supersedes')) {
                        if ((@($entry[$field]) -join ',') -cne (@($row[$field]) -join ',')) { throw 'Stale learning metadata.' }
                    }
                    $rule = $entry['rule']; $trigger = $entry['trigger']
                }
                $safeRule = Get-LearningSafeRule $rule
                $duplicate = "$($safeRule.Normalize([Text.NormalizationForm]::FormC))/$trigger/$(@($row['profiles']) -join ',')/$(@($row['packs']) -join ',')/$bucket"
                if ($seenRules.Contains($duplicate)) { continue }
                $scope = if ($row['scope'] -eq 'upstream') { 'global' } else { $row['scope'] }
                $line = "- $bucket [$scope/$($row['id'])/$($row['sourceId'])]: $safeRule"
                $lineBytes = $script:Utf8.GetByteCount($line)
                # Reserve the longest possible diagnostic even if a later short-list
                # candidate fails. This keeps the final framed block within 2 KiB.
                if ($lineBytes -gt 512 -or $script:Utf8.GetByteCount(($lines.ToArray() + $line + '<<<END_DATA>>>' + $repairLine -join "`n")) -gt 2048) {
                    $capacity = $true
                    continue
                }
                $null = $seenRules.Add($duplicate)
                $null = $seenIds.Add("$($row['scope'])/$($row['id'])")
                $lines.Add($line)
                $selected.Add([ordered]@{
                        id = $row['id']; sourceScope = $scope; sourceId = $row['sourceId']
                        rule = $safeRule; fileDigest = $row['fileDigest']; renderedUtf8Bytes = $lineBytes
                    })
                $count++
            }
            catch {
                $repair = $true
                # A changed tracked file is rebuilt like any other stale project listing.
                if ($row['scope'] -ceq 'project') { $projectStale = $true }
            }
        }
    }
    if ($projectStale -and $repairLine -ceq $genericRepairLine) { $repairLine = $projectRepairLine }
    $lines.Add('<<<END_DATA>>>')
    $status = if ($repair) { 'repair-needed' } elseif ($capacity) { 'capacity' } elseif ($selected.Count) { 'selected' } else { 'none' }
    if ($repair) {
        $lines.Add($repairLine)
    }
    elseif ($capacity) { $lines.Add('Learning capacity reached; skipped whole rules.') }
    $block = $lines -join "`n"
    $learnings = [ordered]@{
        schemaVersion = '1.0'; selected = @($selected.ToArray())
        injectedUtf8Bytes = $script:Utf8.GetByteCount($block); status = $status
    }
    if ($projectStale) { $learnings['reasonCode'] = 'project-index-stale' }
    [pscustomobject]@{
        learningExtensionVersion = '1.0'
        iqEnabled = [bool]$iqPreference.query
        # A local preference alone is not an admitted remote binding or host
        # policy proof. No host IQ adapter is registered in the ordinary build.
        iqAdmittedScope = 'none'
        learnings = $learnings
        markdown = $block
    }
}

Export-ModuleMember -Function Get-SquadLearnings
