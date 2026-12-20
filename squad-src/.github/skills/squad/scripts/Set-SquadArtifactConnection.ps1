#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Preview or explicitly confirm one inert artifact binding, routes and read sets.
.DESCRIPTION
    Local-only. No provider, credential, probe, settings or registration action.
    Writes exactly one artifact registry file (artifact-connections.json, or
    workspace-artifact-connections.json at workspace scope) under the
    connection-tree lock. connections.json 1.0 is read only to refuse an
    ordinary binding ID and is never rewritten, so existing work bindings and
    portable export keep working. Uncertain post-replace state is reported for
    exact-byte reconciliation.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$InputPath,
    [string]$RepoRoot = (Get-Location).ProviderPath,
    [switch]$Confirmed,
    [string]$ExpectedPath = '',
    [string]$ExpectedDocumentHash = '',
    [string]$ExpectedProposalSha256 = '',
    [string]$ExpectedDependenciesSha256 = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$lock = $null
$stage = ''

function Deny([string]$Code) { throw [IO.InvalidDataException]::new($Code) }
function Field {
    param($Node, [string]$Name)
    if ($Node -is [Collections.IDictionary]) { return $Node[$Name] }
    if ($null -ne $Node -and $null -ne $Node.PSObject.Properties[$Name]) {
        return $Node.PSObject.Properties[$Name].Value
    }
    return $null
}
function HashBytes {
    param([AllowNull()][byte[]]$Value)
    if ($null -eq $Value) { return 'absent' }
    return Get-SquadConnectionSha256 -Bytes $Value
}
function ReadSafe {
    param([string]$Path, [string]$Root)
    $safe = Test-SquadPathSafeWithinRoot -RepoRoot $Root -CandidatePath $Path
    if (-not $safe.isSafe) { Deny 'artifact-setup-linked-path' }
    if (Test-Path -LiteralPath $Path -PathType Container) { Deny 'artifact-setup-invalid-path' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return ,$null }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Deny 'artifact-setup-linked-path' }
    return ,[IO.File]::ReadAllBytes($Path)
}
function Fingerprint {
    param($Binding)
    Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        profile = $Binding.profile; target = $Binding.target
    }))
}
function KeyOfRoute {
    param($Route)
    return (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        collection = $Route.collection; operation = $Route.operation
        selector = $Route.selector
        connectorId = $(if (Field $Route 'connectorId') { Field $Route 'connectorId' } else { '' })
    }))
}
function MergeNamed {
    param([object[]]$Existing, [object[]]$Incoming, [scriptblock]$Key)
    $result = [Collections.Generic.List[object]]::new()
    foreach ($old in $Existing) {
        $oldKey = & $Key $old
        $new = @($Incoming | Where-Object { (& $Key $_) -ceq $oldKey })
        if ($new.Count -gt 1) { Deny 'artifact-setup-ambiguous' }
        if ($new.Count -eq 1) { $result.Add($new[0]) } else { $result.Add($old) }
    }
    foreach ($next in $Incoming) {
        $nextKey = & $Key $next
        if (@($Existing | Where-Object { (& $Key $_) -ceq $nextKey }).Count -eq 0) {
            $result.Add($next)
        }
    }
    return ,@($result.ToArray())
}
function HasExactGrant {
    param($CandidateBinding, $Collection, [string]$Operation)
    $collectionKey = ConvertTo-SquadConnectionCanonicalJson -Value $Collection
    foreach ($grant in $CandidateBinding.grants) {
        if ((ConvertTo-SquadConnectionCanonicalJson -Value $grant.collection) -ceq $collectionKey -and
            @($grant.operations) -ccontains $Operation) { return $true }
    }
    return $false
}
function CheckFreshDependencies {
    param([string[]]$Paths, [string]$Root, [string]$CatalogPath, [string]$SchemaPath)
    $entries = [ordered]@{}
    foreach ($path in ($Paths | Sort-Object -Unique)) {
        $relative = [IO.Path]::GetRelativePath($Root, $path).Replace('\', '/')
        $entries[$relative] = HashBytes -Value (ReadSafe -Path $path -Root $Root)
    }
    foreach ($asset in @(@('catalog', $CatalogPath), @('schema', $SchemaPath))) {
        if ((Get-Item -LiteralPath $asset[1] -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            Deny 'artifact-setup-linked-path'
        }
        $entries["shipped/$($asset[0])"] = HashBytes -Value ([IO.File]::ReadAllBytes($asset[1]))
    }
    return [ordered]@{
        files = $entries
        sha256 = (Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $entries))
    }
}
try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    $source = (Resolve-Path -LiteralPath $InputPath).ProviderPath
    if ((Get-Item -LiteralPath $source -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Deny 'artifact-setup-linked-path'
    }
    $raw = [IO.File]::ReadAllBytes($source)
    if ($raw.Length -gt 262144 -or [Squad.ConnectionJson]::RejectDuplicateProperties($raw)) {
        Deny 'artifact-setup-invalid-input'
    }
    $inputDoc = ConvertFrom-Json -InputObject ($utf8.GetString($raw)) -AsHashtable -Depth 64 -DateKind String
    if ($inputDoc -isnot [Collections.IDictionary]) { Deny 'artifact-setup-invalid-input' }
    $unsupportedKeys = @($inputDoc.Keys | Where-Object { $_ -cnotin @('scope', 'squadRoot', 'memberName',
                'artifactBinding', 'artifactRoutes', 'readSets') })
    $missingKeys = @('scope', 'artifactBinding', 'artifactRoutes', 'readSets') |
        Where-Object { -not $inputDoc.Contains($_) }
    if ($unsupportedKeys.Count -gt 0 -or @($missingKeys).Count -gt 0) { Deny 'artifact-setup-invalid-input' }
    $scope = [string]$inputDoc.scope
    $memberName = if ($inputDoc.Contains('memberName')) { [string]$inputDoc.memberName } else { '' }
    if ($scope -cnotin @('workspace', 'squad', 'member') -or
        ($scope -ceq 'member' -and $memberName -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') -or
        ($scope -cne 'member' -and $memberName)) { Deny 'artifact-setup-invalid-input' }
    $squadRoot = if ($inputDoc.Contains('squadRoot')) { [string]$inputDoc.squadRoot } else {
        '.copilot-tracking/squad'
    }
    if (-not $squadRoot) { Deny 'artifact-setup-invalid-path' }
    if ($inputDoc.artifactBinding -isnot [Collections.IDictionary] -or
        $inputDoc.artifactRoutes -isnot [array] -or
        $inputDoc.readSets -isnot [array] -or $inputDoc.artifactRoutes.Count -lt 1 -or
        $inputDoc.artifactRoutes.Count -gt 16 -or $inputDoc.readSets.Count -gt 8) {
        Deny 'artifact-setup-invalid-input'
    }
    $catalogPath = Join-Path $PSScriptRoot '../contracts/artifact-adapter-profiles.v1.json'
    $schemaPath = Join-Path $PSScriptRoot '../contracts/artifact-adapter-profiles.v1.schema.json'
    $catalogRaw = [IO.File]::ReadAllBytes($catalogPath)
    $checked = Test-SquadArtifactContract -Name 'artifact-adapter-profiles.v1' -JsonText ($utf8.GetString($catalogRaw))
    if (-not $checked.valid) { Deny 'artifact-setup-profile-unavailable' }
    $catalog = ConvertFrom-Json -InputObject ($utf8.GetString($catalogRaw)) -AsHashtable
    $binding = $inputDoc.artifactBinding
    $profileId = [string]$binding.profile.id
    if ($profileId -cnotin @('fake-artifact', 'sharepoint-library', 'azure-blob',
            'github-repository', 'foundry-iq') -or
        -not $catalog.profiles.Contains($profileId) -or
        [string]$binding.profile.version -cne [string]$catalog.profiles[$profileId].version -or
        [string]$binding.target.type -cne $profileId -or
        [string]$binding.status -cne 'configured-disabled') { Deny 'artifact-setup-profile-unavailable' }
    $hierarchy = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot -SquadRoot $squadRoot -MemberName $memberName
    if (-not $hierarchy.isSafe) { Deny 'artifact-setup-linked-path' }
    $artifactPaths = Get-SquadArtifactRegistryPaths -RepoRoot $RepoRoot -SquadRoot $squadRoot -MemberName $memberName
    if (-not $artifactPaths.isSafe) { Deny 'artifact-setup-linked-path' }
    $destination = [string]$artifactPaths.PSObject.Properties[$scope].Value
    if (-not (Test-Path -LiteralPath (Split-Path -Parent $destination) -PathType Container)) {
        Deny 'artifact-setup-uninitialized-root'
    }
    $parent = Split-Path -Parent $destination
    if ($scope -in @('squad', 'member') -and
        -not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $hierarchy.squad) 'team.md') -PathType Leaf) -and
        -not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $hierarchy.squad) 'federation.md') -PathType Leaf)) {
        Deny 'artifact-setup-uninitialized-root'
    }
    if ($scope -eq 'member' -and
        -not (Test-Path -LiteralPath (Join-Path $parent 'team.md') -PathType Leaf)) {
        Deny 'artifact-setup-uninitialized-root'
    }
    $dependencyPaths = @($hierarchy.workspace, $hierarchy.squad, $artifactPaths.workspace, $artifactPaths.squad,
        (Join-Path (Split-Path -Parent $hierarchy.squad) 'team.md'),
        (Join-Path (Split-Path -Parent $hierarchy.squad) 'federation.md'))
    if ($hierarchy.member) {
        $dependencyPaths += @($hierarchy.member, $artifactPaths.member,
            (Join-Path (Split-Path -Parent $hierarchy.member) 'team.md'))
    }
    $lock = Enter-SquadConnectionTreeLock -RepoRoot $RepoRoot
    $before = ReadSafe -Path $destination -Root $RepoRoot
    $beforeHash = HashBytes -Value $before
    $deps = CheckFreshDependencies -Paths $dependencyPaths -Root $RepoRoot `
        -CatalogPath $catalogPath -SchemaPath $schemaPath
    if ($deps.files['shipped/catalog'] -cne (HashBytes -Value $catalogRaw)) {
        Deny 'artifact-setup-profile-unavailable'
    }
    $relative = [IO.Path]::GetRelativePath($RepoRoot, $destination).Replace('\', '/')
    if ($Confirmed -and (!$ExpectedPath -or !$ExpectedDocumentHash -or
            !$ExpectedProposalSha256 -or !$ExpectedDependenciesSha256 -or
            $ExpectedPath -cne $relative -or $ExpectedDocumentHash -cne $beforeHash -or
            $ExpectedDependenciesSha256 -cne $deps.sha256)) {
        Deny 'artifact-setup-stale-preview'
    }
    # Ordinary connections.json 1.0 files stay untouched; they are read only so an
    # artifact binding can never reuse an ordinary binding ID at any scope.
    foreach ($legacy in @($hierarchy.workspace, $hierarchy.squad, $hierarchy.member)) {
        if (-not $legacy) { continue }
        $legacyBytes = ReadSafe -Path $legacy -Root $RepoRoot
        if ($null -eq $legacyBytes) { continue }
        $legacyDoc = Test-SquadConnectionBindingSchema -Path $legacy -RepoRoot $RepoRoot
        if (-not $legacyDoc.valid) { Deny 'artifact-setup-invalid-dependency' }
        if (@($legacyDoc.bindings | Where-Object { $_.bindingId -ceq $binding.bindingId }).Count) {
            Deny 'artifact-setup-ambiguous'
        }
    }
    foreach ($other in @($artifactPaths.workspace, $artifactPaths.squad, $artifactPaths.member)) {
        if (-not $other -or $other -ceq $destination) { continue }
        $otherBytes = ReadSafe -Path $other -Root $RepoRoot
        if ($null -eq $otherBytes) { continue }
        $otherDoc = Test-SquadArtifactRegistry -Path $other -RepoRoot $RepoRoot
        if (-not $otherDoc.valid) { Deny 'artifact-setup-invalid-dependency' }
        if (@($otherDoc.artifactBindings | Where-Object { $_.bindingId -ceq $binding.bindingId }).Count) {
            Deny 'artifact-setup-ambiguous'
        }
    }
    $existing = if ($null -ne $before) {
        Test-SquadArtifactRegistry -Path $destination -RepoRoot $RepoRoot -ExpectedScope $scope
    } else { $null }
    if ($null -ne $existing -and -not $existing.valid) { Deny 'artifact-setup-invalid-registry' }
    $current = if ($null -ne $existing) {
        ConvertFrom-Json -InputObject ($utf8.GetString($before)) -AsHashtable -Depth 64 -DateKind String
    } else {
        [ordered]@{ schemaVersion = '2.0'; scope = $scope; bindings = @()
            artifactBindings = @(); artifactRoutes = @(); readSets = @() }
    }
    if ($current.schemaVersion -cne '2.0' -or @($current.bindings).Count -ne 0) {
        Deny 'artifact-setup-invalid-registry'
    }
    $prior = @($current.artifactBindings | Where-Object { $_.bindingId -ceq $binding.bindingId })
    if ($prior.Count -gt 1) { Deny 'artifact-setup-ambiguous' }
    $current.artifactBindings = MergeNamed -Existing @($current.artifactBindings) -Incoming @($binding) `
        -Key { param($v) [string]$v.bindingId }
    $current.artifactRoutes = MergeNamed -Existing @($current.artifactRoutes) -Incoming @($inputDoc.artifactRoutes) `
        -Key { param($v) KeyOfRoute $v }
    $current.readSets = MergeNamed -Existing @($current.readSets) -Incoming @($inputDoc.readSets) `
        -Key { param($v) [string]$v.setId }
    $candidateJson = (ConvertTo-Json -InputObject (ConvertTo-SquadConnectionCanonicalNode -Value $current) -Depth 64) + "`n"
    $validated = Test-SquadArtifactRegistry -JsonText $candidateJson -RepoRoot $RepoRoot `
        -ExpectedScope $scope -Path $destination
    if (-not $validated.valid) { Deny 'artifact-setup-invalid-registry' }
    $allIds = @($validated.artifactBindings | ForEach-Object { $_.bindingId })
    $changedSetIds = @($inputDoc.readSets | ForEach-Object { $_.setId })
    $requestedRouteKeys = @($inputDoc.artifactRoutes | ForEach-Object { KeyOfRoute $_ })
    foreach ($route in @($validated.artifactRoutes | Where-Object {
                (Field $_ 'connectionBindingId') -ceq $binding.bindingId -or
                (Field $_ 'readSetId') -cin $changedSetIds -or
                (KeyOfRoute $_) -cin $requestedRouteKeys
            })) {
        $bindingRef = Field $route 'connectionBindingId'
        $setRef = Field $route 'readSetId'
        if ($bindingRef) {
            $bound = @($validated.artifactBindings | Where-Object { $_.bindingId -ceq $bindingRef })
            if ($bound.Count -ne 1 -or
                -not (HasExactGrant -CandidateBinding $bound[0] -Collection $route.collection -Operation $route.operation)) {
                Deny 'artifact-setup-invalid-route'
            }
        }
        if ($setRef -and $setRef -cnotin @($validated.readSets | ForEach-Object { $_.setId })) {
            Deny 'artifact-setup-invalid-route'
        }
        if ($setRef) {
            $selectedSet = @($validated.readSets | Where-Object { $_.setId -ceq $setRef })
            if ($selectedSet.Count -ne 1) { Deny 'artifact-setup-invalid-read-set' }
            foreach ($sourceRef in $selectedSet[0].sources) {
                $bound = @($validated.artifactBindings | Where-Object {
                        $_.bindingId -ceq $sourceRef.connectionBindingId
                    })
                if ($bound.Count -ne 1 -or
                    -not (HasExactGrant -CandidateBinding $bound[0] -Collection $sourceRef.collection -Operation $route.operation)) {
                    Deny 'artifact-setup-invalid-read-set'
                }
            }
        }
    }
    foreach ($set in $inputDoc.readSets) {
        foreach ($sourceRef in $set.sources) {
            if ($sourceRef.connectionBindingId -cnotin $allIds) { Deny 'artifact-setup-invalid-read-set' }
        }
    }
    $potential = @($catalog.profiles[$profileId].potentialOperations)
    $operations = @($binding.grants | ForEach-Object { $_.operations } | Sort-Object -Unique)
    if (@($operations | Where-Object { $_ -cnotin $potential }).Count -or
        ($profileId -ceq 'github-repository' -and $operations -ccontains 'propose' -and
            -not $binding.target.configuration.moderatorRouteId) -or
        ($profileId -ceq 'foundry-iq' -and $operations -ccontains 'query' -and
            -not $binding.semanticMapping)) { Deny 'artifact-setup-unsupported-capability' }
    $bytes = $utf8.GetBytes($candidateJson)
    $afterHash = HashBytes -Value $bytes
    $proposalHash = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        path = $relative; dependenciesSha256 = $deps.sha256; documentSha256 = $afterHash
    }))
    if ($Confirmed -and $ExpectedProposalSha256 -cne $proposalHash) {
        Deny 'artifact-setup-stale-proposal'
    }
    $same = $null -ne $before -and $beforeHash -ceq $afterHash
    $receipt = [ordered]@{
        status = if ($Confirmed) { 'configured-not-verified' } else { 'planned' }
        action = if ($same) { 'unchanged' } elseif ($prior.Count) { 'updated' } else { 'added' }
        stateWritten = ($Confirmed -and -not $same)
        path = $relative; scope = $scope; bindingId = [string]$binding.bindingId
        profile = [ordered]@{ id = $profileId; version = '1.0'; state = 'profile-only' }
        targetFingerprint = Fingerprint -Binding $binding
        potentialOperations = $potential
        configuredOperations = $operations
        verifiedOperations = @()
        routeChanges = @($inputDoc.artifactRoutes)
        readSetChanges = @($inputDoc.readSets | ForEach-Object { $_.setId })
        beforeSha256 = $beforeHash; afterSha256 = $afterHash; proposalSha256 = $proposalHash
        dependenciesSha256 = $deps.sha256
        confirmation = [ordered]@{ path = $relative; documentSha256 = $beforeHash
            proposalSha256 = $proposalHash; dependenciesSha256 = $deps.sha256 }
        aiCost = 'none'
    }
    if ($Confirmed -and -not $same) {
        # A caller outside this lock cannot make a different hierarchy or
        # shipped descriptor look like the preview after we have validated it.
        $now = CheckFreshDependencies -Paths $dependencyPaths -Root $RepoRoot `
            -CatalogPath $catalogPath -SchemaPath $schemaPath
        if ($now.sha256 -cne $deps.sha256) { Deny 'artifact-setup-stale-preview' }
        $stage = Join-Path $parent ('.artifact-connections-' + [guid]::NewGuid().ToString('N') + '.tmp')
        $stream = [IO.FileStream]::new($stage, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) }
        finally { $stream.Dispose() }
        if ((HashBytes -Value ([IO.File]::ReadAllBytes($stage))) -cne $afterHash) {
            Deny 'artifact-setup-stage-failed'
        }
        [IO.File]::Move($stage, $destination, $true)
        $stage = ''
        try {
            if ($env:HVE_SQUAD_ARTIFACT_SETUP_FAIL_READBACK -ceq '1') {
                Deny 'artifact-setup-readback-failed'
            }
            if ((HashBytes -Value (ReadSafe -Path $destination -Root $RepoRoot)) -cne $afterHash) {
                Deny 'artifact-setup-readback-failed'
            }
        }
        catch {
            # Only restore if the exact bytes installed by this transaction still exist.
            $restored = $false
            try {
                $actual = ReadSafe -Path $destination -Root $RepoRoot
                if ((HashBytes -Value $actual) -eq $afterHash) {
                    if ($null -eq $before) {
                        [IO.File]::Delete($destination)
                    } else {
                        $stage = Join-Path $parent ('.artifact-restore-' + [guid]::NewGuid().ToString('N') + '.tmp')
                        $stream = [IO.FileStream]::new($stage, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
                        try { $stream.Write($before, 0, $before.Length); $stream.Flush($true) }
                        finally { $stream.Dispose() }
                        [IO.File]::Move($stage, $destination, $true)
                        $stage = ''
                    }
                    $restored = (HashBytes -Value (ReadSafe -Path $destination -Root $RepoRoot)) -ceq $beforeHash
                }
            }
            catch { Deny 'artifact-setup-reconciliation-required' }
            if (-not $restored) {
                Deny 'artifact-setup-reconciliation-required'
            }
            Deny 'artifact-setup-recovered'
        }
        $receipt.afterSha256 = HashBytes -Value (ReadSafe -Path $destination -Root $RepoRoot)
    }
    $receipt | ConvertTo-Json -Depth 32
}
catch {
    $code = if ($_.Exception.Message -match '^artifact-setup-[a-z-]+$') {
        $_.Exception.Message
    } else { 'artifact-setup-invalid-input' }
    [Console]::Error.WriteLine("Set-SquadArtifactConnection: $code")
    exit 1
}
finally {
    if ($stage -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Force -ErrorAction SilentlyContinue
    }
    if ($null -ne $lock) { Exit-SquadConnectionTreeLock -RepoRoot $RepoRoot -Lock $lock }
}
