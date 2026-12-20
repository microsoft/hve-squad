#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Builds a read-only deterministic plan for exporting portable Squad configuration.
.DESCRIPTION
    AI cost: none. Reads effective roster, route, federation, connector binding, and
    declared connector ownership data. The plan contains no executable fields and
    refuses unresolved dependencies, unsafe paths, linked files, and probable
    secrets. It writes only an optional transport plan outside squad state.
#>

[CmdletBinding()]
param(
    [string]$RepoRoot = (Get-Location).ProviderPath,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [ValidateSet('connector', 'squad', 'members', 'federation')]
    [string]$Scope = 'squad',
    [string[]]$MemberNames = @(),
    [ValidateSet('exclude', 'all', 'selected')]
    [string]$ConnectorPolicy = 'exclude',
    [string[]]$ConnectorIds = @(),
    [ValidateSet('manifest', 'scaffold', 'runner', 'implementation', 'all')]
    [string]$ConnectorDepth = 'manifest',
    [ValidateSet('configuration', 'examples', 'migrations', 'audit-history')]
    [string]$StatePolicy = 'configuration',
    [ValidateSet('reference', 'vendor-eligible')]
    [string]$DependencyPolicy = 'reference',
    [string]$ExportedAtUtc,
    [string]$PlanPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadCoordinator.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadPortability.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force

function Get-PortableTableRow {
    param([string]$Path, [string[]]$Headers)
    $tables = @(Read-SquadTables $Path | Where-Object {
            $header = @($_.Header)
            @($Headers | Where-Object { $_ -notin $header }).Count -eq 0
        })
    if ($tables.Count -gt 1) { throw "Ambiguous table in $Path." }
    if ($tables.Count -eq 0) { return @() }
    @($tables[0].Rows)
}

function Get-PortableDepthRank {
    param([string]$Depth)
    switch ($Depth) {
        'manifest' { 0 }
        'scaffold' { 1 }
        'runner' { 2 }
        'implementation' { 3 }
        'all' { 4 }
        default { throw "Unknown connector depth: $Depth" }
    }
}

function Add-PortableFile {
    param(
        [Collections.Generic.List[object]]$Files,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Classification,
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][string]$Reason
    )
    if (($Path -replace '\\', '/') -match '(?i)(?:^|/)learning-candidates\.json$') {
        throw 'Portable export excludes local learning candidates.'
    }
    if (($Path -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$') {
        throw 'Portable export excludes private learning state.'
    }
    if (($Path -replace '\\', '/') -match '(?i)(?:^|/)(?:workspace-)?artifact-connections\.json$') {
        throw 'Portable export excludes local artifact connection registries.'
    }
    if (@($Files | Where-Object { [string]$_['path'] -ceq $Path }).Count) { return }
    $null = Assert-SquadPortablePath -Path $Path
    $full = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $Path
    Assert-SquadPortableNoReparseChain -Path $full
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Export dependency does not exist: $Path" }
    $length = (Get-Item -LiteralPath $full -Force).Length
    if ($length -gt 5MB) { throw "Export dependency exceeds the 5 MiB file limit: $Path" }
    $bytes = [IO.File]::ReadAllBytes($full)
    $findings = @(Test-SquadPortableSecretContent -Bytes $bytes -Path $Path)
    if ($findings.Count) { throw "Export blocked by probable secret material: $($findings -join ', ')" }
    $Files.Add([ordered]@{
            path = $Path
            absolutePath = $full
            bytes = $bytes.LongLength
            sha256 = Get-SquadPortableSha256 -Bytes $bytes
            classification = $Classification
            destinationRole = $Role
            inclusionReason = $Reason
        })
}

try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    if ($PlanPath -and ($PlanPath -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$') {
        throw 'Portable export excludes private learning state.'
    }
    $SquadRoot = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $SquadRoot
    $MemberNames = @($MemberNames | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $ConnectorIds = @($ConnectorIds | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ((Test-Path -LiteralPath (Join-Path $SquadRoot 'federation.md') -PathType Leaf) -and $Scope -eq 'squad') {
        throw 'A federation requires scope members, federation, or connector.'
    }
    if ($Scope -eq 'connector' -and ($ConnectorPolicy -ne 'selected' -or @($ConnectorIds).Count -ne 1)) {
        throw 'Connector export requires ConnectorPolicy selected and exactly one ConnectorId.'
    }
    if ($Scope -eq 'members' -and @($MemberNames).Count -eq 0) { throw 'Members export requires MemberNames.' }
    if ($ConnectorPolicy -eq 'selected' -and @($ConnectorIds).Count -eq 0) { throw 'Selected connector policy requires ConnectorIds.' }
    if ($ConnectorPolicy -ne 'selected' -and @($ConnectorIds).Count) { throw 'ConnectorIds require ConnectorPolicy selected.' }
    if ($StatePolicy -in @('examples', 'migrations', 'audit-history')) {
        throw "StatePolicy '$StatePolicy' is not supported by the portable bundle export command."
    }
    if ($DependencyPolicy -eq 'vendor-eligible') {
        throw "DependencyPolicy '$DependencyPolicy' is not supported by the portable bundle export command."
    }

    $roots = [Collections.Generic.List[object]]::new()
    $selectedNames = [Collections.Generic.List[string]]::new()
    $isFederation = Test-Path -LiteralPath (Join-Path $SquadRoot 'federation.md') -PathType Leaf
    if ($isFederation) {
        $registry = Get-PortableTableRow -Path (Join-Path $SquadRoot 'federation.md') -Headers @('Sub-squad', 'Location')
        if ($Scope -eq 'federation' -or ($Scope -eq 'connector' -and @($MemberNames).Count -eq 0)) {
            foreach ($row in $registry) {
                $roots.Add([pscustomobject]@{ name = [string]$row['Sub-squad']; path = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $SquadRoot ([string]$row.Location)); profile = [string]$row.Profile })
                $selectedNames.Add([string]$row['Sub-squad'])
            }
        }
        else {
            foreach ($name in @($MemberNames | Sort-Object -Unique)) {
                $row = @($registry | Where-Object { [string]$_['Sub-squad'] -ceq $name })
                if ($row.Count -ne 1) { throw "Federation member not registered: $name" }
                $roots.Add([pscustomobject]@{ name = $name; path = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $SquadRoot ([string]$row[0].Location)); profile = [string]$row[0].Profile })
                $selectedNames.Add($name)
            }
        }
    }
    elseif ($Scope -eq 'members' -or $Scope -eq 'federation') {
        throw "Scope '$Scope' requires a federation root."
    }
    else {
        $roots.Add([pscustomobject]@{ name = ''; path = $SquadRoot; profile = '' })
    }

    $federationProjection = [ordered]@{
        registryRows = @()
        routeRows = @()
    }
    $sourceSquadVersions = [Collections.Generic.List[string]]::new()
    $sourceFederationVersion = '1.3'
    if ($isFederation) {
        $federationStatePath = Join-Path $SquadRoot 'state.json'
        if (Test-Path -LiteralPath $federationStatePath -PathType Leaf) {
            $sourceFederationState = Get-Content -LiteralPath $federationStatePath -Raw | ConvertFrom-Json -AsHashtable
            $sourceFederationVersion = [string]$sourceFederationState.schemaVersion
        }
        $registryRows = @(Get-PortableTableRow -Path (Join-Path $SquadRoot 'federation.md') -Headers @('Sub-squad', 'Location'))
        $metaRouteRows = @(Get-PortableTableRow -Path (Join-Path $SquadRoot 'meta-routing.md') -Headers @('Pattern / Domain', 'Sub-squad'))
        $selectedSet = @($selectedNames)
        $federationProjection.registryRows = @($registryRows | Where-Object {
                -not $selectedSet.Count -or [string]$_['Sub-squad'] -in $selectedSet
            } | Sort-Object { [string]$_['Sub-squad'] })
        $federationProjection.routeRows = @($metaRouteRows | Where-Object {
                -not $selectedSet.Count -or [string]$_['Sub-squad'] -in $selectedSet
            })
    }
    $roster = [Collections.Generic.List[object]]::new()
    $connectors = [ordered]@{}
    foreach ($root in $roots) {
        $teamPath = Join-Path $root.path 'team.md'
        if (-not (Test-Path -LiteralPath $teamPath -PathType Leaf)) { throw "Selected squad is missing team.md: $($root.name)" }
        $memberRows = @(Get-PortableTableRow -Path $teamPath -Headers @('Role', 'Agent Name (Primary)', 'Deliverable Root'))
        if ($memberRows.Count -eq 0) { throw "Selected squad has no members table: $($root.name)" }
        $routeRows = @(Get-PortableTableRow -Path (Join-Path $root.path 'routing.md') -Headers @('Pattern / Keyword', 'Role(s)'))
        $teamContent = [IO.File]::ReadAllText($teamPath)
        $selectedProfile = $root.profile
        if (-not $selectedProfile) {
            $decisionsPath = Join-Path $root.path 'decisions.md'
            $provenance = if (Test-Path -LiteralPath $decisionsPath -PathType Leaf) {
                [regex]::Match([IO.File]::ReadAllText($decisionsPath), '(?m)^\* Provenance:\s*(?<value>.+)$').Groups['value'].Value.Trim()
            }
            else { '' }
            $selectedProfile = if ($provenance) { $provenance } else { 'custom-or-unknown' }
        }
        $packMatch = [regex]::Match($teamContent, '(?m)^Packs:\s*(?<value>.+)$')
        $packs = if ($packMatch.Success) { @($packMatch.Groups['value'].Value -split ',\s*' | Where-Object { $_ }) } else { @() }
        $routingMatch = [regex]::Match($teamContent, '(?m)^Model routing:\s*(?<value>[a-z-]+)\s*$')
        $modelRouting = if ($routingMatch.Success) { $routingMatch.Groups['value'].Value } else { 'off' }
        $allBindingRows = @(Get-PortableTableRow -Path $teamPath -Headers @('Binding ID', 'Connector ID', 'Manifest', 'Default Execution'))
        $bindingRows = switch ($ConnectorPolicy) {
            'exclude' { @() }
            'selected' { @($allBindingRows | Where-Object { [string]$_['Connector ID'] -in $ConnectorIds }) }
            default { @($allBindingRows) }
        }
        $excludedBindings = @($allBindingRows | Where-Object {
                $candidateId = [string]$_['Binding ID']
                @($bindingRows | Where-Object { [string]$_['Binding ID'] -ceq $candidateId }).Count -eq 0
            })
        $excludedAddBindings = @($excludedBindings | Where-Object { [string]$_['Role Mode'] -ceq 'add' })
        if ($excludedAddBindings.Count -gt 0) {
            $memberRows = @($memberRows | Where-Object {
                    $row = $_
                    if ([string]$row['Agent Name (Primary)'] -cne 'Squad Connector') { return $true }
                    @($excludedAddBindings | Where-Object {
                            [string]$_['Added Role'] -ceq [string]$row['Role'] -and
                            [string]$_['Member Name'] -ceq [string]$row['Member Name']
                        }).Count -eq 0
                })
            $remainingRoles = @($memberRows | ForEach-Object { ([string]$_['Role']).Trim().ToLowerInvariant() } | Where-Object { $_ } | Sort-Object -Unique)
            $routeRows = @(
                foreach ($routeRow in $routeRows) {
                    $routeRoles = @(([string]$routeRow['Role(s)']) -split ',' | ForEach-Object { $_.Trim() } | Where-Object {
                            $roleToken = $_.ToLowerInvariant()
                            $roleToken -in @('council', 'all') -or $roleToken -in $remainingRoles
                        })
                    if ($routeRoles.Count -gt 0) {
                        $cloned = [ordered]@{}
                        foreach ($key in $routeRow.Keys) { $cloned[$key] = $routeRow[$key] }
                        $cloned['Role(s)'] = $routeRoles -join ', '
                        $cloned
                    }
                }
            )
        }
        $sourceStatePath = Join-Path $root.path 'state.json'
        $sourceStateVersion = if (Test-Path -LiteralPath $sourceStatePath -PathType Leaf) {
            [string]((Get-Content -LiteralPath $sourceStatePath -Raw | ConvertFrom-Json -AsHashtable).schemaVersion)
        }
        else { '1.4' }
        $sourceSquadVersions.Add($sourceStateVersion)
        $rootConnectionRefs = [Collections.Generic.List[object]]::new()
        $connectionsPath = Join-Path $root.path 'connections.json'
        if (Test-Path -LiteralPath $connectionsPath -PathType Leaf) {
            Assert-SquadPortableNoReparseChain -Path $connectionsPath
            $connCheck = Test-SquadConnectionBindingSchema -Path $connectionsPath -RepoRoot $RepoRoot
            if ($connCheck.status -cne 'ok') {
                throw "Selected squad connections.json is invalid ($($connCheck.reasonCode)): $($connCheck.errors -join '; ')"
            }
            foreach ($b in @($connCheck.document['bindings'] | Sort-Object { [string]$_['bindingId'] })) {
                $refItem = [ordered]@{
                    bindingId          = [string]$b['bindingId']
                    provider           = [string]$b['provider']
                    serverId           = [string]$b['serverId']
                    requiredTargetKeys = [string[]]@($b['target'].Keys | ForEach-Object { [string]$_ } | Sort-Object)
                    allowedRoles       = [string[]]@($b['allowedRoles'] | ForEach-Object { [string]$_ })
                    allowedOperations  = [string[]]@($b['allowedOperations'] | ForEach-Object { [string]$_ })
                    isolationMode      = [string]$b['isolationMode']
                }
                if ($b.Contains('allowedConnectors')) {
                    $refItem['allowedConnectors'] = [string[]]@($b['allowedConnectors'] | ForEach-Object { [string]$_ })
                }
                $rootConnectionRefs.Add($refItem)
            }
        }
        $rosterProjection = [ordered]@{
            member = $root.name
            profile = $selectedProfile
            schemaVersion = $sourceStateVersion
            packs = $packs
            modelRouting = $modelRouting
            teamRows = @($memberRows)
            routeRows = @($routeRows)
            bindingRows = @($bindingRows)
            sourceRoot = ([IO.Path]::GetRelativePath($RepoRoot, $root.path) -replace '\\', '/').TrimEnd('/')
        }
        if ($rootConnectionRefs.Count -gt 0) {
            $rosterProjection['connectionBindingRefs'] = [object[]]$rootConnectionRefs.ToArray()
        }
        $roster.Add($rosterProjection)
        foreach ($binding in $bindingRows) {
            $id = [string]$binding['Connector ID']
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            $selected = $ConnectorPolicy -eq 'all' -or
            ($ConnectorPolicy -eq 'selected' -and $id -in $ConnectorIds)
            if (-not $selected) { continue }
            if (-not $connectors.Contains($id)) {
                $connectors[$id] = [ordered]@{
                    connectorId = $id
                    manifests = [Collections.Generic.List[string]]::new()
                    bindings = [Collections.Generic.List[object]]::new()
                    members = [Collections.Generic.List[string]]::new()
                    connectionBindingRefs = @()
                }
            }
            $record = $connectors[$id]
            if ($record.manifests -notcontains [string]$binding.Manifest) { $record.manifests.Add([string]$binding.Manifest) }
            $record.bindings.Add($binding)
            if ([string]$root.name -and $record.members -notcontains [string]$root.name) { $record.members.Add([string]$root.name) }
        }
    }

    if ($ConnectorPolicy -eq 'selected') {
        $missing = @($ConnectorIds | Where-Object { -not $connectors.Contains($_) })
        if ($missing.Count) { throw "Selected connector is not bound in the exported scope: $($missing -join ', ')" }
    }
    $files = [Collections.Generic.List[object]]::new()
    if ($Scope -in @('squad', 'members', 'federation')) {
        $referencedAgents = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in $roster) {
            foreach ($row in @($entry.teamRows)) {
                $primary = ([string]$row['Agent Name (Primary)']).Trim()
                if ($primary) { [void]$referencedAgents.Add($primary) }
                foreach ($alt in @(([string]$row['Alternate Agents']) -split ',')) {
                    if ($alt.Trim()) { [void]$referencedAgents.Add($alt.Trim()) }
                }
            }
        }
        $repoAgentsRoot = Join-Path $RepoRoot '.github/agents'
        if ($referencedAgents.Count -gt 0 -and (Test-Path -LiteralPath $repoAgentsRoot -PathType Container)) {
            $protectedSet = Get-SquadPortableProtectedIdentitySet
            $repoSkillsRoot = Join-Path $RepoRoot '.github/skills'
            foreach ($agentFile in @(Get-ChildItem -LiteralPath $repoAgentsRoot -Filter '*.agent.md' -File -Recurse -Force)) {
                $relAgentPath = ([IO.Path]::GetRelativePath($RepoRoot, $agentFile.FullName) -replace '\\', '/').TrimStart('/')
                if ($protectedSet.ProtectedRelativePaths.Contains($relAgentPath)) { continue }
                $agentText = [IO.File]::ReadAllText($agentFile.FullName)
                $stem = $agentFile.Name -replace '\.agent\.md$', ''
                $fmName = $stem
                $fmMatch = [regex]::Match($agentText, '\A---\r?\n(?<fm>[\s\S]*?)\r?\n---')
                if ($fmMatch.Success) {
                    $nameMatch = [regex]::Match($fmMatch.Groups['fm'].Value, '(?m)^name:\s*(?<val>.+?)\s*$')
                    if ($nameMatch.Success) {
                        $parsed = $nameMatch.Groups['val'].Value.Trim().Trim('''', '"')
                        if ($parsed) { $fmName = $parsed }
                    }
                }
                if ($protectedSet.AgentIdentities.Contains($stem) -or $protectedSet.AgentIdentities.Contains($fmName)) { continue }
                if (-not ($referencedAgents.Contains($stem) -or $referencedAgents.Contains($fmName))) { continue }
                Add-PortableFile -Files $files -Path $relAgentPath -Classification 'agent' -Role 'squad-agent' -Reason "roster:$fmName"
                if (Test-Path -LiteralPath $repoSkillsRoot -PathType Container) {
                    foreach ($skillDir in @(Get-ChildItem -LiteralPath $repoSkillsRoot -Directory -Force)) {
                        $skillMd = Join-Path $skillDir.FullName 'SKILL.md'
                        if (-not (Test-Path -LiteralPath $skillMd -PathType Leaf)) { continue }
                        $relSkillMd = ([IO.Path]::GetRelativePath($RepoRoot, $skillMd) -replace '\\', '/').TrimStart('/')
                        if ($protectedSet.ProtectedRelativePaths.Contains($relSkillMd) -or $protectedSet.SkillIdentities.Contains($skillDir.Name)) { continue }
                        if ($agentText -match [regex]::Escape($skillDir.Name)) {
                            foreach ($skillItem in @(Get-ChildItem -LiteralPath $skillDir.FullName -File -Recurse -Force)) {
                                $relSkillItem = ([IO.Path]::GetRelativePath($RepoRoot, $skillItem.FullName) -replace '\\', '/').TrimStart('/')
                                Add-PortableFile -Files $files -Path $relSkillItem -Classification 'skill' -Role 'squad-skill' -Reason "roster-skill:$($skillDir.Name)"
                            }
                        }
                    }
                }
            }
        }
    }
    $connectorRecords = [Collections.Generic.List[object]]::new()
    foreach ($connectorId in @($connectors.Keys | Sort-Object)) {
        $record = $connectors[$connectorId]
        $manifestPaths = @($record.manifests | Sort-Object -Unique)
        if ($manifestPaths.Count -ne 1) { throw "Connector '$connectorId' resolves to multiple manifest paths." }
        $manifestPath = $manifestPaths[0]
        $sidecarCandidate = if ($manifestPath -match '\.json$') { [regex]::Replace($manifestPath, '\.json$', '.ownership.json') } else { '' }
        $ownershipPath = if ($sidecarCandidate -and (Test-Path -LiteralPath (Join-Path $RepoRoot $sidecarCandidate) -PathType Leaf)) {
            $sidecarCandidate
        }
        else {
            "connectors/$connectorId.ownership.json"
        }
        Add-PortableFile -Files $files -Path $manifestPath -Classification connector -Role 'connector-manifest' -Reason "selected:$connectorId"
        $manifestBytes = [IO.File]::ReadAllBytes((Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $manifestPath))
        $manifest = ConvertFrom-SquadPortableJson -Bytes $manifestBytes -Label $manifestPath
        if ([string]$manifest.connectorId -cne $connectorId) { throw "Connector manifest identity mismatch: $connectorId" }
        $dependencyRows = @()
        $externalDependencies = @()
        if (Test-Path -LiteralPath (Join-Path $RepoRoot $ownershipPath) -PathType Leaf) {
            Add-PortableFile -Files $files -Path $ownershipPath -Classification connector -Role 'connector-ownership' -Reason "declared-owner:$connectorId"
            $ownership = ConvertFrom-SquadPortableJson -Bytes ([IO.File]::ReadAllBytes((Join-Path $RepoRoot $ownershipPath))) -Label $ownershipPath
            Assert-SquadPortableFieldSet -Object $ownership -Required @(
                'schemaVersion', 'connectorId', 'dependencies', 'externalDependencies', 'connectionBindingRefs'
            )
            if ([string]$ownership.schemaVersion -cne '1.0' -or [string]$ownership.connectorId -cne $connectorId) {
                throw "Connector ownership sidecar mismatch: $connectorId"
            }
            $dependencyRows = @($ownership.dependencies)
            $record.connectionBindingRefs = @($ownership.connectionBindingRefs)
            $externalDependencies = @($ownership.externalDependencies)
            foreach ($external in $externalDependencies) {
                Assert-SquadPortableFieldSet -Object $external -Required @(
                    'id', 'pin', 'redistribution', 'installDisclosure'
                )
            }
        }
        elseif ($ConnectorDepth -ne 'manifest') {
            throw "Connector '$connectorId' has no declared ownership graph; deeper export is refused."
        }
        $selectedRank = Get-PortableDepthRank -Depth $ConnectorDepth
        $includedDependencies = [Collections.Generic.List[object]]::new()
        foreach ($dependency in $dependencyRows) {
            Assert-SquadPortableFieldSet -Object $dependency -Required @(
                'path', 'minimumDepth', 'classification', 'required', 'owner', 'inclusionReason'
            )
            $rank = Get-PortableDepthRank -Depth ([string]$dependency.minimumDepth)
            if ($rank -gt $selectedRank) { continue }
            if ([string]$dependency.owner -cne "connector:$connectorId") {
                throw "Connector '$connectorId' dependency has a foreign owner: $($dependency.owner)"
            }
            Add-PortableFile -Files $files -Path ([string]$dependency.path) -Classification ([string]$dependency.classification) `
                -Role 'connector-dependency' -Reason "owner:${connectorId}:$($dependency.inclusionReason)"
            $includedDependencies.Add($dependency)
        }
        $connectorRecords.Add([ordered]@{
                connectorId = $connectorId
                manifestPath = $manifestPath
                manifestSchemaVersion = [string]$manifest.schemaVersion
                bindings = @($record.bindings)
                members = @($record.members)
                selectedDepth = $ConnectorDepth
                dependencyCount = $includedDependencies.Count
                dependencies = @($includedDependencies)
                externalDependencies = $externalDependencies
                connectionBindingRefs = @($record.connectionBindingRefs)
            })
    }

    $inventory = @($files | Sort-Object { [string]$_['path'] } | ForEach-Object {
            [ordered]@{
                path = $_.path
                bytes = $_.bytes
                sha256 = $_.sha256
                classification = $_.classification
                destinationRole = $_.destinationRole
                inclusionReason = $_.inclusionReason
            }
        })
    $timestamp = if ($ExportedAtUtc) { $ExportedAtUtc } else { [DateTimeOffset]::UtcNow.ToString('o') }
    $parsedTime = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse($timestamp, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsedTime)) { throw 'ExportedAtUtc is invalid.' }
    $timestamp = $parsedTime.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $apmPath = Join-Path $RepoRoot 'apm.yml'
    $productVersion = if (Test-Path -LiteralPath $apmPath -PathType Leaf) {
        [regex]::Match([IO.File]::ReadAllText($apmPath), '(?m)^version:\s*(?<value>[^\s#]+)').Groups['value'].Value.Trim()
    }
    else { 'unknown' }
    if (-not $productVersion) { $productVersion = 'unknown' }
    $dependencyRecords = [Collections.Generic.List[object]]::new()
    foreach ($pack in @($roster | ForEach-Object packs | Sort-Object -Unique)) {
        $dependencyRecords.Add([ordered]@{
                kind = 'pack'
                id = [string]$pack
                pin = "hve-squad@$productVersion#$pack"
                redistribution = 'reference-only'
                installDisclosure = "Install-SquadPackResources.ps1 -Pack $pack"
                approvalRequired = $true
                hostReloadRequired = $true
            })
    }
    foreach ($connector in @($connectorRecords)) {
        foreach ($external in @($connector.externalDependencies)) {
            $dependencyRecords.Add([ordered]@{
                    kind = 'external'
                    id = [string]$(if ($external -is [Collections.IDictionary]) { $external.id } else { $external })
                    pin = [string]$(if ($external -is [Collections.IDictionary]) { $external.pin } else { $external })
                    redistribution = [string]$(if ($external -is [Collections.IDictionary]) { $external.redistribution } else { 'reference-only' })
                    installDisclosure = [string]$(if ($external -is [Collections.IDictionary]) { $external.installDisclosure } else { '' })
                    approvalRequired = $true
                    hostReloadRequired = $true
                })
        }
    }
    $descriptor = [ordered]@{
        formatVersion = '1.0'
        product = 'hve-squad'
        productVersion = $productVersion
        schemaVersions = [ordered]@{
            squad = if ($sourceSquadVersions.Count) { @($sourceSquadVersions | Sort-Object -Unique)[0] } else { '1.4' }
            connector = '1.1'
            federation = $sourceFederationVersion
        }
        kind = $Scope
        selectedMembers = @($selectedNames | Sort-Object)
        inventory = $inventory
        roster = @($roster | Sort-Object { [string]$_['member'] })
        federation = $federationProjection
        connectors = @($connectorRecords | Sort-Object { [string]$_['connectorId'] })
        dependencies = @($dependencyRecords | Sort-Object { [string]$_['kind'] }, { [string]$_['id'] })
        pathMappings = @(
            [ordered]@{
                source = '.copilot-tracking/squad'
                target = '.copilot-tracking/squad'
                strategy = 'typed-root'
            }
        )
        runtime = [ordered]@{
            minimumPowerShell = '7.4'
            hostTypes = @('copilot-cli', 'copilot-app', 'vscode')
            capabilities = @('zip-read', 'repository-filesystem', 'pwsh-7.4')
        }
        compatibility = [ordered]@{
            migrationFloor = '1.0'
            migrationCeiling = '1.0'
            policy = 'exact-or-allowlisted-only'
        }
        policies = [ordered]@{
            connectorDepth = $ConnectorDepth
            state = $StatePolicy
            dependencies = $DependencyPolicy
            history = if ($StatePolicy -eq 'audit-history') { 'explicit-redacted' } else { 'excluded' }
        }
        provenance = [ordered]@{
            producer = 'hve-squad'
            signed = $false
            signature = ''
        }
    }
    $contentHash = 'sha256:' + (Get-SquadPortableSha256 -Bytes (ConvertTo-SquadPortableJsonByteArray -Value $descriptor))
    $manifest = [ordered]@{
        formatVersion = $descriptor.formatVersion
        product = $descriptor.product
        productVersion = $descriptor.productVersion
        schemaVersions = $descriptor.schemaVersions
        exportId = $contentHash
        exportedAtUtc = $timestamp
        kind = $descriptor.kind
        selectedMembers = $descriptor.selectedMembers
        inventory = $descriptor.inventory
        roster = $descriptor.roster
        federation = $descriptor.federation
        connectors = $descriptor.connectors
        dependencies = $descriptor.dependencies
        pathMappings = $descriptor.pathMappings
        runtime = $descriptor.runtime
        compatibility = $descriptor.compatibility
        policies = $descriptor.policies
        provenance = $descriptor.provenance
    }
    $null = Assert-SquadPortableManifest -Manifest $manifest
    $total = 0L
    foreach ($item in $inventory) { $total += [long]$item.bytes }
    if ($total -gt 50MB) { throw 'Portable export exceeds cumulative size limit.' }
    $plan = [ordered]@{
        schemaVersion = 1
        status = 'preview'
        repoRoot = $RepoRoot
        manifest = $manifest
        files = @($files | Sort-Object { [string]$_['path'] } | ForEach-Object {
                [ordered]@{
                    path = $_.path
                    absolutePath = $_.absolutePath
                    bytes = $_.bytes
                    sha256 = $_.sha256
                    classification = $_.classification
                    destinationRole = $_.destinationRole
                    inclusionReason = $_.inclusionReason
                }
            })
        omitted = @(
            [ordered]@{ path = 'learning-candidates.json and keyed dedupe material'; reason = 'never-export' }
            [ordered]@{ path = 'live connector request/result/snapshot state'; reason = 'excluded-by-default' }
            [ordered]@{ path = 'squad history, consumption, sessions, notifications, locks'; reason = 'mutable-operational-state' }
            [ordered]@{ path = 'credentials and host credential stores'; reason = 'never-export' }
            [ordered]@{ path = 'connections.json concrete target and authRef values'; reason = 'target-specific-stripped' }
            [ordered]@{ path = 'artifact-connections.json artifact bindings, routes and read sets'; reason = 'never-export' }
        )
    }
    if ($PlanPath) {
        $stateRoot = Join-Path $RepoRoot '.copilot-tracking/squad'
        $destination = Write-SquadTransportJson -Path ([IO.Path]::GetFullPath($PlanPath) ) -SquadRoot $stateRoot -Value $plan
        $hash = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant()
        [ordered]@{ status = 'preview'; planPath = $destination; planSha256 = $hash; exportId = $contentHash; fileCount = $files.Count; totalBytes = $total } |
            ConvertTo-Json -Depth 8 -Compress
    }
    else {
        $plan | ConvertTo-Json -Depth 100
    }
}
catch {
    [Console]::Error.WriteLine("Get-SquadExportPlan: $($_.Exception.Message)")
    exit 1
}
