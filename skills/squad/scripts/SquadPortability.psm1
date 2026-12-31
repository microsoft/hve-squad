# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

Set-StrictMode -Version Latest

. (Join-Path $PSScriptRoot 'SquadAgentDiscovery.ps1')
$script:PortableConnectionModule = Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1'
if (-not (Test-Path -LiteralPath $script:PortableConnectionModule -PathType Leaf)) {
    throw 'Squad portability requires the shipped SquadConnectionBinding.psm1 dependency.'
}
Import-Module $script:PortableConnectionModule -Scope Local -ErrorAction Stop
if (-not (Get-Command -Name Test-SquadConnectionBindingSchema -ErrorAction SilentlyContinue)) {
    throw 'Squad portability requires Test-SquadConnectionBindingSchema from SquadConnectionBinding.psm1.'
}

$script:PortableProtectedIdentityCache = $null
$script:PortableProtectedIdentityCacheKey = $null

if (-not ('Squad.PortabilityJson' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
using System.Text.Json;

namespace Squad
{
    public static class PortabilityJson
    {
        public static string RejectDuplicateProperties(byte[] bytes)
        {
            var reader = new Utf8JsonReader(bytes, new JsonReaderOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow,
                MaxDepth = 128
            });
            var objects = new Stack<HashSet<string>>();
            var propertyOwner = new Stack<bool>();

            while (reader.Read())
            {
                switch (reader.TokenType)
                {
                    case JsonTokenType.StartObject:
                        objects.Push(new HashSet<string>(StringComparer.Ordinal));
                        propertyOwner.Push(false);
                        break;
                    case JsonTokenType.PropertyName:
                        if (objects.Count == 0 || !objects.Peek().Add(reader.GetString()))
                        {
                            return "duplicate-json-property:" + reader.GetString();
                        }
                        break;
                    case JsonTokenType.EndObject:
                        if (objects.Count == 0 || propertyOwner.Count == 0)
                        {
                            return "malformed-json";
                        }
                        objects.Pop();
                        propertyOwner.Pop();
                        break;
                }
            }
            return null;
        }

        public static string ValidateUtf8(byte[] bytes)
        {
            try
            {
                new UTF8Encoding(false, true).GetString(bytes);
                return null;
            }
            catch (DecoderFallbackException)
            {
                return "invalid-utf8";
            }
        }
    }
}
'@ -Language CSharp
}

$script:PortableFormatVersion = '1.0'
$script:PortableManifestName = 'squad-bundle.json'
$script:PortableMaxManifestBytes = 1024 * 1024
$script:PortableMaxFileBytes = 5 * 1024 * 1024
$script:PortableMaxTotalBytes = 50 * 1024 * 1024
$script:PortableMaxArchiveBytes = 25 * 1024 * 1024
$script:PortableMaxEntries = 512
$script:PortableMaxExpansionRatio = 25
$script:PortableMaxPathLength = 240
$script:PortableMaxPathDepth = 16
$script:PortableReservedNames = @(
    'CON', 'PRN', 'AUX', 'NUL',
    'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
    'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9'
)
$script:PortableAllowedRoots = @(
    '.copilot-tracking/squad',
    '.connector-drops',
    'connectors',
    'scripts',
    'docs',
    '.github/agents',
    '.github/skills',
    '.agents/agents',
    '.agents/skills'
)
$script:PortableDeniedRoots = @(
    '.git',
    '.github/hooks',
    '.github/instructions',
    '.github/workflows',
    '.vscode',
    'scripts/plugin-hooks'
)

function Get-SquadPortableSha256 {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function ConvertTo-SquadPortableCanonicalNode {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        $keys = [string[]]@($Value.Keys | ForEach-Object { [string]$_ })
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        foreach ($key in $keys) {
            $result[$key] = ConvertTo-SquadPortableCanonicalNode -Value $Value[$key]
        }
        return $result
    }
    if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string] -and $Value -isnot [byte[]]) {
        $items = [Collections.Generic.List[object]]::new()
        foreach ($item in $Value) {
            $items.Add((ConvertTo-SquadPortableCanonicalNode -Value $item))
        }
        return ,$items.ToArray()
    }
    return $Value
}

function ConvertTo-SquadPortableJsonByteArray {
    param([Parameter(Mandatory)]$Value)
    $canonical = ConvertTo-SquadPortableCanonicalNode -Value $Value
    $json = ConvertTo-Json -InputObject $canonical -Depth 100 -Compress
    [Text.UTF8Encoding]::new($false).GetBytes($json)
}

function ConvertFrom-SquadPortableJson {
    param([Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)][string]$Label)
    if ($Bytes.Length -gt $script:PortableMaxManifestBytes) { throw "$Label exceeds the 1 MiB manifest limit." }
    $utf8 = [Squad.PortabilityJson]::ValidateUtf8($Bytes)
    if ($utf8) { throw "$Label is not strict UTF-8: $utf8" }
    $duplicate = [Squad.PortabilityJson]::RejectDuplicateProperties($Bytes)
    if ($duplicate) { throw "$Label rejected: $duplicate" }
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($Bytes)
    $parameters = @{ InputObject = $text; AsHashtable = $true; Depth = 100 }
    if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) {
        $parameters.DateKind = 'String'
    }
    ConvertFrom-Json @parameters
}

function Assert-SquadPortableFieldSet {
    param(
        [Parameter(Mandatory)]$Object,
        [Parameter(Mandatory)][string[]]$Required,
        [string[]]$Optional = @()
    )
    if ($Object -isnot [Collections.IDictionary]) { throw 'Portable schema node must be an object.' }
    foreach ($field in $Required) {
        if (-not $Object.Contains($field)) { throw "Portable schema node is missing '$field'." }
    }
    foreach ($field in $Object.Keys) {
        if ($field -notin ($Required + $Optional)) { throw "Unsupported portable schema field: $field" }
    }
}

function Test-SquadPortablePath {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return 'empty' }
    if ($Path.Contains('\')) { return 'backslash-separator' }
    if ($Path.StartsWith('/') -or $Path.StartsWith('//') -or $Path -match '^[A-Za-z]:') { return 'absolute-or-drive-path' }
    if ($Path -match '[\x00-\x1F\x7F]' -or $Path.Contains(':')) { return 'control-or-alternate-stream' }
    $segments = $Path.Split('/', [StringSplitOptions]::None)
    if ($segments.Count -gt $script:PortableMaxPathDepth) { return 'too-deep' }
    foreach ($segment in $segments) {
        if (-not $segment -or $segment -in @('.', '..')) { return 'dot-or-empty-segment' }
        if ($segment.EndsWith(' ') -or $segment.EndsWith('.')) { return 'trailing-dot-or-space' }
        $stem = ($segment -split '\.')[0].ToUpperInvariant()
        if ($stem -in $script:PortableReservedNames) { return 'reserved-device-name' }
    }
    if ($Path.Length -gt $script:PortableMaxPathLength) { return 'too-long' }
    return ''
}

function Assert-SquadPortablePath {
    param([Parameter(Mandatory)][string]$Path, [switch]$AllowManifest)
    $issue = Test-SquadPortablePath -Path $Path
    if ($issue) { throw "Unsafe portable path '$Path': $issue" }
    if ($AllowManifest -and $Path -ceq $script:PortableManifestName) { return $Path }
    $normalized = $Path.TrimStart('/')
    $denied = @($script:PortableDeniedRoots | Where-Object {
            $normalized -ceq $_ -or $normalized.StartsWith($_ + '/', [StringComparison]::OrdinalIgnoreCase)
        })
    if ($denied.Count) { throw "Portable destination is denied: $Path" }
    $allowed = @($script:PortableAllowedRoots | Where-Object {
            $normalized -ceq $_ -or $normalized.StartsWith($_ + '/', [StringComparison]::OrdinalIgnoreCase)
        })
    if (-not $allowed.Count) { throw "Portable destination root is not allowlisted: $Path" }
    $isAllowedSquadConnectorPath = $normalized -match '^\.copilot-tracking/squad/connectors/[a-z0-9]+(?:-[a-z0-9]+)*\.(?:json|ownership\.json)$'
    if (($normalized -match '^\.copilot-tracking/squad/' -and -not $isAllowedSquadConnectorPath) -or
        ($normalized -match '^\.connector-drops/' -and
        $normalized -match '(?i)(?:^|/)\.squad-connector/|(?:^|/)[^/]*\.(?:request|result|snapshot)\.json$|\.lock$')) {
        throw "Portable destination cannot include mutable operational state: $Path"
    }
    $Path
}

function Test-SquadPortableSecretContent {
    param([Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)][string]$Path)
    $text = try { [Text.UTF8Encoding]::new($false, $true).GetString($Bytes) } catch { return @() }
    $findings = [Collections.Generic.List[string]]::new()
    $patterns = [ordered]@{
        'private-key' = '-----BEGIN [A-Z ]*PRIVATE KEY-----'
        'authorization-header' = '(?im)^\s*Authorization\s*:\s*(?:Bearer|Basic)\s+\S+'
        'connection-string' = '(?i)(?:AccountKey|SharedAccessSignature|Password|Pwd)\s*=\s*[^\s;]+'
        'signed-url' = '(?i)[?&](?:sig|X-Amz-Signature|se|sp)=[A-Za-z0-9%._~+/=-]{8,}'
        'provider-token' = '(?i)\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}|AZURE_CLIENT_SECRET[=:]\s*\S+|(?:api[_-]?key|access[_-]?token|client[_-]?secret)\s*[:=]\s*["'']?[A-Za-z0-9._~+/=-]{20,})'
        'windows-user-path' = '(?i)\b[A-Z]:\\Users\\[^\\\s]+\\'
        'unc-user-path' = '(?im)(?:^|[\s"''])\\\\[^\\\s"'']+\\[^\\\s"'']+\\'
        'unix-home-path' = '(?m)(?:^|[\s"''])(?:/Users/|/home/)[^/\s"'']+/'
    }
    foreach ($kind in $patterns.Keys) {
        if ([regex]::IsMatch($text, $patterns[$kind])) { $findings.Add("${Path}:$kind") }
    }
    $findings.ToArray()
}

function Assert-SquadPortableNoReparseChain {
    param([Parameter(Mandatory)][string]$Path)
    $cursor = [IO.Path]::GetFullPath($Path)
    while ($cursor) {
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Linked path refused: $cursor"
        }
        $parent = Split-Path -Parent $cursor
        if (-not $parent -or $parent -ceq $cursor) { break }
        $cursor = $parent
    }
}

function Assert-SquadPortableConnectionBindingRef {
    param([Parameter(Mandatory)]$ConnectionReference)

    $target = [ordered]@{}
    $seenTargetKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($targetKeyValue in @($ConnectionReference.requiredTargetKeys)) {
        $targetKey = [string]$targetKeyValue
        if ([string]::IsNullOrWhiteSpace($targetKey) -or -not $seenTargetKeys.Add($targetKey)) {
            throw "Portable bundle connectionBindingRef '$($ConnectionReference.bindingId)' has invalid or duplicate requiredTargetKeys."
        }
        $target[$targetKey] = 'pending-connection-binding-298'
    }

    $syntheticBinding = [ordered]@{
        bindingId         = [string]$ConnectionReference.bindingId
        provider          = [string]$ConnectionReference.provider
        serverId          = [string]$ConnectionReference.serverId
        target            = $target
        authRef           = 'env:PENDING_CONNECTION_BINDING_298'
        allowedRoles      = [object[]]@($ConnectionReference.allowedRoles)
        allowedOperations = [object[]]@($ConnectionReference.allowedOperations)
        isolationMode     = [string]$ConnectionReference.isolationMode
        status            = 'pending-connection-binding-298'
    }
    if ($ConnectionReference.Contains('allowedConnectors')) {
        if ($ConnectionReference.allowedConnectors -isnot [array]) {
            throw "Portable bundle connectionBindingRef allowedConnectors must be an array for '$($ConnectionReference.bindingId)'."
        }
        $syntheticBinding['allowedConnectors'] = [object[]]@($ConnectionReference.allowedConnectors)
    }

    $validation = Test-SquadConnectionBindingSchema -InputObject ([ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @($syntheticBinding)
        }) -ExpectedScope 'squad'
    if ($validation.status -cne 'ok') {
        throw "Portable bundle connectionBindingRef '$($ConnectionReference.bindingId)' violates the connection binding contract: $($validation.errors -join '; ')"
    }
}

function Assert-SquadPortableManifest {
    param([Parameter(Mandatory)]$Manifest)
    Assert-SquadPortableFieldSet -Object $Manifest -Required @(
        'formatVersion', 'product', 'productVersion', 'schemaVersions', 'exportId', 'exportedAtUtc',
        'kind', 'selectedMembers', 'inventory', 'roster', 'federation', 'connectors',
        'dependencies', 'pathMappings', 'runtime', 'compatibility', 'policies', 'provenance'
    )
    if ([string]$Manifest.formatVersion -cne $script:PortableFormatVersion) {
        throw "Unsupported portable bundle format: $($Manifest.formatVersion)"
    }
    if ([string]$Manifest.product -notin @('hve-squad')) { throw 'Portable bundle product must be hve-squad.' }
    if ($Manifest.exportId -isnot [string] -or $Manifest.exportId -cnotmatch '^sha256:[0-9a-f]{64}$') {
        throw 'Portable bundle exportId is invalid.'
    }
    $parsed = [DateTimeOffset]::MinValue
    $exportedAt = $Manifest.exportedAtUtc
    $validExportedAt = if ($exportedAt -is [DateTimeOffset]) {
        $exportedAt.Offset -eq [TimeSpan]::Zero
    }
    elseif ($exportedAt -is [DateTime]) {
        $true
    }
    else {
        [string]$exportedAt -match 'Z$' -and [DateTimeOffset]::TryParse(
            [string]$exportedAt, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)
    }
    if (-not $validExportedAt) {
        throw 'Portable bundle exportedAtUtc must be UTC.'
    }
    if ([string]$Manifest.kind -notin @('connector', 'squad', 'members', 'federation')) {
        throw 'Portable bundle kind is invalid.'
    }
    if ($Manifest.selectedMembers -isnot [array] -or $Manifest.inventory -isnot [array] -or
        $Manifest.roster -isnot [array] -or $Manifest.connectors -isnot [array] -or
        $Manifest.dependencies -isnot [array] -or $Manifest.pathMappings -isnot [array]) {
        throw 'Portable bundle collection fields must be arrays.'
    }
    Assert-SquadPortableFieldSet -Object $Manifest.schemaVersions -Required @('squad', 'connector', 'federation')
    Assert-SquadPortableFieldSet -Object $Manifest.runtime -Required @('minimumPowerShell', 'hostTypes', 'capabilities')
    Assert-SquadPortableFieldSet -Object $Manifest.compatibility -Required @('migrationFloor', 'migrationCeiling', 'policy')
    Assert-SquadPortableFieldSet -Object $Manifest.federation -Required @('registryRows', 'routeRows')
    Assert-SquadPortableFieldSet -Object $Manifest.provenance -Required @('producer', 'signed', 'signature')
    if ($Manifest.provenance.signed -isnot [bool]) { throw 'Portable provenance signed flag must be boolean.' }
    if ($Manifest.provenance.signature -isnot [string]) { throw 'Portable provenance signature must be string data.' }
    Assert-SquadPortableFieldSet -Object $Manifest.policies -Required @(
        'connectorDepth', 'state', 'dependencies', 'history'
    )
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $total = 0L
    if ($Manifest.inventory.Count -gt $script:PortableMaxEntries) {
        throw "Portable inventory entry count ($($Manifest.inventory.Count)) exceeds $($script:PortableMaxEntries)."
    }
    $protectedIdentities = Get-SquadPortableProtectedIdentitySet
    foreach ($entry in $Manifest.inventory) {
        Assert-SquadPortableFieldSet -Object $entry -Required @(
            'path', 'bytes', 'sha256', 'classification', 'destinationRole', 'inclusionReason'
        )
        $entryPath = [string]$entry.path
        $null = Assert-SquadPortablePath -Path $entryPath
        if ($entryPath -match '(?i)^(?:\.github|\.agents)/agents/(?:.*/)?(?<slug>[^/]+)\.agent\.md$' -and
            $protectedIdentities.AgentNames.Contains($Matches.slug)) {
            throw "Portable bundle shadows a protected Squad or HVE Core agent identity: $entryPath"
        }
        if ($entryPath -match '(?i)^(?:\.github|\.agents)/skills/(?<slug>[^/]+)(?:/|$)' -and
            $protectedIdentities.SkillNames.Contains($Matches.slug)) {
            throw "Portable bundle shadows a protected Squad or HVE Core skill identity: $entryPath"
        }
        if (-not $seen.Add($entryPath)) { throw "Portable inventory contains a case-colliding path: $entryPath" }
        if (($entry.bytes -isnot [int] -and $entry.bytes -isnot [long]) -or $entry.bytes -lt 0 -or
            $entry.bytes -gt $script:PortableMaxFileBytes) {
            throw "Portable inventory has invalid size for $($entry.path)."
        }
        $total += [long]$entry.bytes
        if ([string]$entry.sha256 -cnotmatch '^[0-9a-f]{64}$') { throw "Portable inventory hash is invalid for $($entry.path)." }
        if ([string]$entry.classification -notin @('configuration', 'connector', 'script', 'agent', 'skill', 'runbook', 'example', 'migration', 'audit')) {
            throw "Portable inventory classification is invalid for $($entry.path)."
        }
    }
    if ($total -gt $script:PortableMaxTotalBytes) { throw 'Portable inventory exceeds cumulative size limit.' }
    $portableKeys = @($seen | ForEach-Object { $_.Normalize([Text.NormalizationForm]::FormC).ToUpperInvariant() } | Sort-Object)
    $normalizedSeen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($key in $portableKeys) {
        if (-not $normalizedSeen.Add($key)) { throw "Portable inventory has a Unicode-normalized collision: $key" }
        $cursor = $key
        while ($cursor.Contains('/')) {
            $cursor = $cursor.Substring(0, $cursor.LastIndexOf('/'))
            if ($normalizedSeen.Contains($cursor)) { throw "Portable inventory has a file/directory prefix collision: $key" }
        }
    }
    $protectedRoles = @('scribe', 'coordinator', 'federation-coordinator', 'council')
    $protectedAgentNames = @('Squad Coordinator', 'Squad Federation Coordinator', 'Squad Scribe', 'Squad Challenger')
    foreach ($projection in @($Manifest.roster)) {
        Assert-SquadPortableFieldSet -Object $projection -Required @(
            'member', 'profile', 'schemaVersion', 'packs', 'modelRouting', 'teamRows', 'routeRows', 'bindingRows', 'sourceRoot'
        ) -Optional @('connectionBindingRefs')
        if ($projection.Contains('connectionBindingRefs')) {
            if ($projection.connectionBindingRefs -isnot [array]) {
                throw 'Portable bundle roster connectionBindingRefs must be an array.'
            }
            foreach ($connRef in @($projection.connectionBindingRefs)) {
                Assert-SquadPortableFieldSet -Object $connRef -Required @(
                    'bindingId', 'provider', 'serverId', 'requiredTargetKeys', 'allowedRoles', 'allowedOperations', 'isolationMode'
                ) -Optional @('allowedConnectors')
                if ([string]$connRef.bindingId -cnotmatch '^[a-z0-9][a-z0-9-]*$') {
                    throw "Portable bundle connectionBindingRef has invalid bindingId: $($connRef.bindingId)"
                }
                if ($connRef.requiredTargetKeys -isnot [array] -or $connRef.allowedRoles -isnot [array] -or $connRef.allowedOperations -isnot [array]) {
                    throw "Portable bundle connectionBindingRef array fields must be arrays for '$($connRef.bindingId)'."
                }
                Assert-SquadPortableConnectionBindingRef -ConnectionReference $connRef
            }
        }
        foreach ($row in @($projection.teamRows)) {
            Assert-SquadPortableFieldSet -Object $row -Required @(
                'Role', 'Member Name', 'Agent Name (Primary)', 'Alternate Agents',
                'Selection Cue', 'Invocation', 'Model Tier', 'Deliverable Root'
            ) -Optional @('Model')
            $roleName = [string]$row['Role']
            $primaryAgent = [string]$row['Agent Name (Primary)']
            if ($roleName -in @('coordinator', 'federation-coordinator', 'council')) {
                throw "Portable bundle roster cannot redefine protected governance role: $roleName"
            }
            if ($roleName -ceq 'scribe') {
                $alternates = ([string]$row['Alternate Agents']).Trim()
                if ($primaryAgent -cne 'Squad Scribe' -or $alternates -notin @('', '-', [string][char]0x2014)) {
                    throw 'Portable bundle Scribe row must remain bound exclusively to Squad Scribe.'
                }
            }
            elseif ($primaryAgent -in $protectedAgentNames) {
                throw "Portable bundle work role '$roleName' cannot bind protected governance agent '$primaryAgent'."
            }
        }
        foreach ($row in @($projection.routeRows)) {
            Assert-SquadPortableFieldSet -Object $row -Required @(
                'Pattern / Keyword', 'Role(s)', 'Autonomy Tier', 'Parallel-Eligible'
            )
        }
        foreach ($binding in @($projection.bindingRows)) {
            Assert-SquadPortableFieldSet -Object $binding -Required @(
                'Binding ID', 'Connector ID', 'Manifest', 'Endpoint Kind', 'Role Mode',
                'Target Kind', 'Target', 'Member Name', 'Added Role', 'Aligned Role',
                'Default Execution'
            )
        }
        foreach ($binding in @($projection.bindingRows)) {
            foreach ($field in @('Target', 'Added Role', 'Aligned Role')) {
                $value = [string]$binding[$field]
                if ($value -in $protectedRoles -or $value -match '^role:(?:' + ($protectedRoles -join '|') + ')(?:/|$)') {
                    throw "Portable bundle binds a protected governance role: $value"
                }
            }
            $addedRole = ([string]$binding['Added Role']).Trim()
            if ($addedRole -and $protectedIdentities.AgentNames.Contains($addedRole)) {
                throw "Portable bundle Added Role cannot shadow a protected Squad or HVE Core identity: $addedRole"
            }
        }
    }
    foreach ($row in @($Manifest.federation.registryRows)) {
        Assert-SquadPortableFieldSet -Object $row -Required @(
            'Sub-squad', 'Profile', 'Kind', 'Location', 'Owner', 'Description'
        )
    }
    foreach ($row in @($Manifest.federation.routeRows)) {
        Assert-SquadPortableFieldSet -Object $row -Required @(
            'Pattern / Domain', 'Sub-squad', 'Parallel-Eligible'
        )
    }
    foreach ($connector in @($Manifest.connectors)) {
        Assert-SquadPortableFieldSet -Object $connector -Required @(
            'connectorId', 'manifestPath', 'manifestSchemaVersion', 'bindings', 'members',
            'selectedDepth', 'dependencyCount', 'dependencies', 'externalDependencies',
            'connectionBindingRefs'
        )
        if ($connector.connectionBindingRefs -isnot [array]) {
            throw "Portable connector '$($connector.connectorId)' connectionBindingRefs must be an array."
        }
        foreach ($connectionRef in @($connector.connectionBindingRefs)) {
            $connectionRefId = [string]$connectionRef
            if ([string]::IsNullOrWhiteSpace($connectionRefId) -or $connectionRefId.Length -gt 64 -or
                $connectionRefId -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
                throw "Portable connector '$($connector.connectorId)' has invalid connectionBindingRef '$connectionRefId'."
            }
        }
        foreach ($dependency in @($connector.dependencies)) {
            Assert-SquadPortableFieldSet -Object $dependency -Required @(
                'path', 'minimumDepth', 'classification', 'required', 'owner', 'inclusionReason'
            )
        }
        foreach ($binding in @($connector.bindings)) {
            Assert-SquadPortableFieldSet -Object $binding -Required @(
                'Binding ID', 'Connector ID', 'Manifest', 'Endpoint Kind', 'Role Mode',
                'Target Kind', 'Target', 'Member Name', 'Added Role', 'Aligned Role',
                'Default Execution'
            )
        }
        foreach ($external in @($connector.externalDependencies)) {
            Assert-SquadPortableFieldSet -Object $external -Required @(
                'id', 'pin', 'redistribution', 'installDisclosure'
            )
        }
    }
    foreach ($dependency in @($Manifest.dependencies)) {
        Assert-SquadPortableFieldSet -Object $dependency -Required @(
            'kind', 'id', 'pin', 'redistribution', 'installDisclosure',
            'approvalRequired', 'hostReloadRequired'
        )
    }
    foreach ($mapping in @($Manifest.pathMappings)) {
        Assert-SquadPortableFieldSet -Object $mapping -Required @('source', 'target', 'strategy')
    }
    $descriptor = [ordered]@{
        formatVersion = $Manifest.formatVersion
        product = $Manifest.product
        productVersion = $Manifest.productVersion
        schemaVersions = $Manifest.schemaVersions
        kind = $Manifest.kind
        selectedMembers = $Manifest.selectedMembers
        inventory = $Manifest.inventory
        roster = $Manifest.roster
        federation = $Manifest.federation
        connectors = $Manifest.connectors
        dependencies = $Manifest.dependencies
        pathMappings = $Manifest.pathMappings
        runtime = $Manifest.runtime
        compatibility = $Manifest.compatibility
        policies = $Manifest.policies
        provenance = $(if ($Manifest.Contains('provenance')) { $Manifest.provenance } else { $null })
    }
    $expectedExportId = 'sha256:' + (Get-SquadPortableSha256 -Bytes (ConvertTo-SquadPortableJsonByteArray -Value $descriptor))
    if ([string]$Manifest.exportId -cne $expectedExportId) {
        throw 'Portable bundle exportId does not match its canonical content descriptor.'
    }
    return [ordered]@{ status = 'ok'; inventoryCount = $Manifest.inventory.Count; bytes = $total }
}

function Get-SquadPortableProtectedIdentitySet {
    $cacheKey = "$PSScriptRoot|$($env:SQUAD_ACTIVE_PLUGIN_ROOTS)"
    if ($script:PortableProtectedIdentityCache -and $script:PortableProtectedIdentityCacheKey -ceq $cacheKey) {
        return $script:PortableProtectedIdentityCache
    }
    $agentNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $skillNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @(
            'Squad',
            'Squad Coordinator',
            'Squad Federation Coordinator',
            'Squad Scribe',
            'Squad Challenger',
            'Squad Doctor',
            'Squad Researcher',
            'Squad Lead',
            'Squad Implementor',
            'Squad Reviewer',
            'Squad Connector',
            'Squad Connector Builder',
            'Squad External Agent Builder',
            'Squad Coach',
            'Squad Architect',
            'Squad Security',
            'Squad Supply Chain',
            'Squad RAI',
            'Squad Privacy',
            'Squad Accessibility',
            'Squad Fact Checker',
            'Squad Designer',
            'Squad Product Owner',
            'Squad Analyst',
            'Squad Intake Validator',
            'Squad Experimenter',
            'squad-coordinator',
            'squad-federation-coordinator',
            'squad-scribe',
            'squad-challenger',
            'squad-doctor',
            'squad-researcher',
            'squad-lead',
            'squad-implementor',
            'squad-reviewer',
            'squad-connector',
            'squad-connector-builder',
            'squad-external-agent-builder',
            'squad-foundry-exporter',
            'squad-architect',
            'squad-security',
            'squad-supply-chain',
            'squad-rai',
            'squad-privacy',
            'squad-accessibility',
            'squad-fact-checker',
            'squad-designer',
            'squad-product-owner',
            'squad-analyst',
            'squad-intake-validator',
            'squad-experimenter',
            'council-arbiter',
            'council-critic'
        )) { $null = $agentNames.Add($name) }
    foreach ($skill in @(
            'squad', 'squad-connection-setup', 'squad-connector-builder', 'squad-doctor', 'squad-document',
            'squad-external-agent-builder', 'squad-foundry-exporter', 'squad-governance-report', 'squad-learn',
            'rpi', 'rpi-research', 'rpi-plan', 'rpi-plan-critique', 'rpi-implement',
            'rpi-review', 'rpi-challenger', 'rpi-refine', 'rpi-walkthrough', 'code-review',
            'ai-evaluation', 'architecture', 'backlog', 'data-engineering', 'data-science',
            'design-thinking', 'engagement-reporting', 'git-workflow', 'investigation',
            'presentation-media-production', 'privacy', 'requirements', 'responsible-ai',
            'security', 'supply-chain', 'ux-design',
            'hve-builder', 'hve-artifact-authoring', 'security-planning', 'rai-planner',
            'rai-standards', 'privacy-by-design', 'privacy-standards', 'accessibility',
            'documentation', 'data-catalog', 'analysis-authoring', 'dataops', 'feasibility',
            'ml-experimentation', 'evaluation-design', 'telemetry-foundations',
            'performance-slo-planner', 'vex', 'supply-chain-security', 'adr-author',
            'architecture-review', 'architecture-diagrams', 'c4-architecture',
            'backlog-management', 'backlog-plan', 'backlog-execute', 'backlog-templates',
            'functional-planner', 'requirements-author', 'root-cause-analysis',
            'microsoft-agent-framework', 'semantic-kernel'
        )) { $null = $skillNames.Add($skill) }

    $agentFiles = [Collections.Generic.List[IO.FileInfo]]::new()
    foreach ($entry in @(Get-SquadAgentFile -RepoRoot '' -ScriptRoot $PSScriptRoot)) {
        if ($entry -is [IO.FileInfo]) { $agentFiles.Add($entry) }
    }
    foreach ($relativeRoot in @('..\..\..\agents', '..\..\..\..\agents', '..\..\..\..\apm_modules')) {
        $candidate = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $relativeRoot))
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            foreach ($file in @(Get-ChildItem -LiteralPath $candidate -Filter '*.agent.md' -Recurse -File -ErrorAction SilentlyContinue)) {
                $agentFiles.Add($file)
            }
        }
    }
    foreach ($file in $agentFiles) {
        $slug = $file.Name -replace '\.agent\.md$', ''
        if ($slug) { $null = $agentNames.Add($slug) }
        $head = try { Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop } catch { '' }
        $front = [regex]::Match($head, '\A\ufeff?---\r?\n(?<body>.*?)\r?\n---(?:\r?\n|$)', [Text.RegularExpressions.RegexOptions]::Singleline)
        if ($front.Success) {
            $nameMatch = [regex]::Match($front.Groups['body'].Value, '(?m)^name:\s*(?<name>[^\r\n#]+)')
            if ($nameMatch.Success) {
                $parsedName = $nameMatch.Groups['name'].Value.Trim().Trim('"', "'")
                if ($parsedName) { $null = $agentNames.Add($parsedName) }
            }
        }
    }

    $catalogPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\references\roster-catalog.md'))
    if (Test-Path -LiteralPath $catalogPath -PathType Leaf) {
        foreach ($line in @(Get-Content -LiteralPath $catalogPath -ErrorAction SilentlyContinue)) {
            if ($line -notmatch '^\s*\|') { continue }
            $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim().Trim('`') })
            if ($cells.Count -lt 3) { continue }
            if ($cells[0] -match '^[a-z][a-z0-9-]*$' -and $cells[0] -notin @('Role', '---')) {
                foreach ($cell in @($cells[1], $cells[2])) {
                    foreach ($token in @($cell -split '[,/]' | ForEach-Object { $_.Trim().Trim('`') })) {
                        if ($token -and $token -notin @('-', [string][char]0x2014, 'None', '(none)') -and $token -notmatch '^\(') {
                            $clean = ($token -replace '\s*\(.*\)$', '').Trim()
                            if ($clean) { $null = $agentNames.Add($clean) }
                        }
                    }
                }
            }
        }
    }

    $skillDirs = [Collections.Generic.List[IO.DirectoryInfo]]::new()
    foreach ($entry in @(Get-SquadSkillFile -RepoRoot '' -ScriptRoot $PSScriptRoot)) {
        if ($entry -is [IO.FileInfo] -and $entry.Directory) { $skillDirs.Add($entry.Directory) }
    }
    foreach ($relativeRoot in @('..\..', '..\..\..', '..\..\..\..\apm_modules')) {
        $candidate = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $relativeRoot))
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            foreach ($file in @(Get-ChildItem -LiteralPath $candidate -Filter 'SKILL.md' -Recurse -File -ErrorAction SilentlyContinue)) {
                if ($file.Directory) { $skillDirs.Add($file.Directory) }
            }
        }
    }
    foreach ($dir in $skillDirs) {
        if ($dir.Name) { $null = $skillNames.Add($dir.Name) }
        $skillFile = Join-Path $dir.FullName 'SKILL.md'
        if (Test-Path -LiteralPath $skillFile -PathType Leaf) {
            $head = try { Get-Content -LiteralPath $skillFile -Raw -ErrorAction Stop } catch { '' }
            $front = [regex]::Match($head, '\A\ufeff?---\r?\n(?<body>.*?)\r?\n---(?:\r?\n|$)', [Text.RegularExpressions.RegexOptions]::Singleline)
            if ($front.Success) {
                $nameMatch = [regex]::Match($front.Groups['body'].Value, '(?m)^name:\s*(?<name>[^\r\n#]+)')
                if ($nameMatch.Success) {
                    $parsedName = $nameMatch.Groups['name'].Value.Trim().Trim('"', "'")
                    if ($parsedName) { $null = $skillNames.Add($parsedName) }
                }
            }
        }
    }

    $protectedRelativePaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($slug in $agentNames) {
        [void]$protectedRelativePaths.Add(".github/agents/$slug.agent.md")
        [void]$protectedRelativePaths.Add(".github/agents/squad/$slug.agent.md")
    }
    foreach ($skill in $skillNames) {
        [void]$protectedRelativePaths.Add(".github/skills/$skill/SKILL.md")
    }

    $script:PortableProtectedIdentityCacheKey = $cacheKey
    $script:PortableProtectedIdentityCache = [pscustomobject]@{
        AgentNames             = $agentNames
        SkillNames             = $skillNames
        AgentIdentities        = $agentNames
        SkillIdentities        = $skillNames
        ProtectedRelativePaths = $protectedRelativePaths
    }
    $script:PortableProtectedIdentityCache
}

function Read-SquadPortableBundle {
    param([Parameter(Mandatory)][string]$BundlePath)
    $bundle = [IO.Path]::GetFullPath($BundlePath)
    $item = Get-Item -LiteralPath $bundle -Force
    if (-not $item.PSIsContainer -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Linked portable bundle refused.'
    }
    Assert-SquadPortableNoReparseChain -Path $bundle
    if ($item.Length -gt $script:PortableMaxArchiveBytes) {
        throw "Portable archive exceeds compressed size limit ($($script:PortableMaxArchiveBytes) bytes)."
    }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($bundle)
    try {
        if ($archive.Entries.Count -gt $script:PortableMaxEntries + 1) { throw 'Portable archive exceeds entry limit.' }
        $entries = [ordered]@{}
        $folded = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $total = 0L
        foreach ($entry in @($archive.Entries | Sort-Object FullName)) {
            if ([string]::IsNullOrWhiteSpace($entry.FullName) -or $entry.FullName.EndsWith('/')) {
                throw "Portable archive directory entries are unsupported: $($entry.FullName)"
            }
            $pathIssue = Test-SquadPortablePath -Path $entry.FullName
            if ($pathIssue) { throw "Unsafe portable archive entry '$($entry.FullName)': $pathIssue" }
            if (-not $folded.Add($entry.FullName)) { throw "Portable archive contains duplicate/case-colliding entry: $($entry.FullName)" }
            $mode = ($entry.ExternalAttributes -shr 16) -band 0xF000
            if ($mode -ne 0 -and $mode -ne 0x8000) {
                throw "Portable archive contains a link or unsupported type: $($entry.FullName)"
            }
            if ($entry.Length -gt $script:PortableMaxFileBytes) { throw "Portable archive entry exceeds size limit: $($entry.FullName)" }
            if ($entry.Length -gt 0 -and $entry.CompressedLength -gt 0 -and
                ([double]$entry.Length / [double]$entry.CompressedLength) -gt $script:PortableMaxExpansionRatio) {
                throw "Portable archive expansion ratio exceeded: $($entry.FullName)"
            }
            $memory = [IO.MemoryStream]::new()
            try {
                $entryStream = $entry.Open()
                try {
                    $buffer = [byte[]]::new(65536)
                    while ($true) {
                        $read = $entryStream.Read($buffer, 0, $buffer.Length)
                        if ($read -le 0) { break }
                        $memory.Write($buffer, 0, $read)
                        $total += $read
                        if ($total -gt $script:PortableMaxTotalBytes -or $memory.Length -gt $script:PortableMaxFileBytes) {
                            throw "Portable archive streamed size limit exceeded: $($entry.FullName)"
                        }
                        if ($entry.CompressedLength -gt 0 -and
                            ([double]$memory.Length / [double]$entry.CompressedLength) -gt $script:PortableMaxExpansionRatio) {
                            throw "Portable archive expansion ratio exceeded: $($entry.FullName)"
                        }
                    }
                }
                finally { $entryStream.Dispose() }
                $bytes = $memory.ToArray()
                if ($bytes.LongLength -ne $entry.Length) { throw "Portable archive entry length changed while reading: $($entry.FullName)" }
                $secretFindings = @(Test-SquadPortableSecretContent -Bytes $bytes -Path $entry.FullName)
                if ($secretFindings.Count) { throw "Portable bundle contains probable secret material: $($secretFindings -join ', ')" }
                $entries[$entry.FullName] = [ordered]@{
                    bytes = $bytes
                    length = $bytes.LongLength
                    sha256 = Get-SquadPortableSha256 -Bytes $bytes
                }
            }
            finally { $memory.Dispose() }
        }
        if (-not $entries.Contains($script:PortableManifestName)) { throw 'Portable bundle is missing squad-bundle.json.' }
        $manifest = ConvertFrom-SquadPortableJson -Bytes $entries[$script:PortableManifestName].bytes -Label $script:PortableManifestName
        $null = Assert-SquadPortableManifest -Manifest $manifest
        $inventoryPaths = @($manifest.inventory | ForEach-Object path)
        $actualPaths = @($entries.Keys | Where-Object { $_ -ne $script:PortableManifestName })
        if ($inventoryPaths.Count -ne $actualPaths.Count -or
            @($inventoryPaths | Where-Object { $_ -notin $actualPaths }).Count -or
            @($actualPaths | Where-Object { $_ -notin $inventoryPaths }).Count) {
            throw 'Portable archive entries do not exactly match the manifest inventory.'
        }
        foreach ($record in $manifest.inventory) {
            $actual = $entries[[string]$record.path]
            if ([long]$record.bytes -ne $actual.length -or [string]$record.sha256 -cne $actual.sha256) {
                throw "Portable archive content hash mismatch: $($record.path)"
            }
        }
        $protectedIdentities = Get-SquadPortableProtectedIdentitySet
        $seenAgentIdentities = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $seenSkillIdentities = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($path in $entries.Keys) {
            if ($path -notmatch '(?i)(?:^|/)(?:[^/]+\.agent\.md|SKILL\.md)$') { continue }
            $text = [Text.UTF8Encoding]::new($false, $true).GetString($entries[$path].bytes)
            $front = [regex]::Match($text, '\A\ufeff?---\r?\n(?<body>.*?)\r?\n---(?:\r?\n|$)', [Text.RegularExpressions.RegexOptions]::Singleline)
            if (-not $front.Success) { throw "Bundled prompt/skill has no trusted frontmatter boundary: $path" }
            $nameMatch = [regex]::Match($front.Groups['body'].Value, '(?m)^name:\s*(?<name>[^\r\n#]+)')
            $declaredName = if ($nameMatch.Success) { $nameMatch.Groups['name'].Value.Trim().Trim('"', "'") } else { '' }
            if ($path -match '(?i)^(?:\.github|\.agents)/agents/(?:.*/)?(?<slug>[^/]+)\.agent\.md$') {
                $slug = $Matches.slug
                if ($protectedIdentities.AgentNames.Contains($slug)) {
                    throw "Portable bundle shadows a protected or shipped agent identity: $slug"
                }
                if ($declaredName -and $protectedIdentities.AgentNames.Contains($declaredName)) {
                    throw "Portable bundle shadows a protected or shipped agent identity: $declaredName"
                }
                if (-not $seenAgentIdentities.Add($slug)) {
                    throw "Portable bundle contains duplicate agent identity: $slug"
                }
                if ($declaredName -and $declaredName -notlike $slug -and -not $seenAgentIdentities.Add($declaredName)) {
                    throw "Portable bundle contains duplicate agent identity: $declaredName"
                }
            }
            elseif ($path -match '(?i)^(?:\.github|\.agents)/skills/(?<slug>[^/]+)/SKILL\.md$') {
                $slug = $Matches.slug
                if ($protectedIdentities.SkillNames.Contains($slug)) {
                    throw "Portable bundle shadows a protected or shipped skill identity: $slug"
                }
                if ($declaredName -and $protectedIdentities.SkillNames.Contains($declaredName)) {
                    throw "Portable bundle shadows a protected or shipped skill identity: $declaredName"
                }
                if (-not $seenSkillIdentities.Add($slug)) {
                    throw "Portable bundle contains duplicate skill identity: $slug"
                }
                if ($declaredName -and $declaredName -notlike $slug -and -not $seenSkillIdentities.Add($declaredName)) {
                    throw "Portable bundle contains duplicate skill identity: $declaredName"
                }
            }
            elseif ($declaredName -and ($protectedIdentities.AgentNames.Contains($declaredName) -or $protectedIdentities.SkillNames.Contains($declaredName))) {
                throw "Portable bundle shadows a protected or shipped identity: $declaredName"
            }
        }
        [pscustomobject]@{
            bundlePath = $bundle
            manifest = $manifest
            entries = $entries
            inventoryCount = $actualPaths.Count
            totalBytes = $total
            status = 'valid'
        }
    }
    finally { $archive.Dispose() }
}

function Export-SquadPortableModuleMember {
    Export-ModuleMember -Function @(
        'Get-SquadPortableSha256',
        'ConvertTo-SquadPortableJsonByteArray',
        'ConvertFrom-SquadPortableJson',
        'Assert-SquadPortableFieldSet',
        'Test-SquadPortablePath',
        'Assert-SquadPortablePath',
        'Test-SquadPortableSecretContent',
        'Assert-SquadPortableNoReparseChain',
        'Get-SquadPortableProtectedIdentitySet',
        'Assert-SquadPortableManifest',
        'Read-SquadPortableBundle'
    )
}

Export-SquadPortableModuleMember
