#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Applies one confirmed portable Squad import plan atomically.
.DESCRIPTION
    AI cost: none. Revalidates the exact preview and source archive, stages a fresh
    Squad projection, replaces no customized root, writes only owned repository
    assets, verifies the staged ledger, and rolls back owned publication on failure.
    External package installation is never performed.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PlanPath,
    [Parameter(Mandatory)][string]$ExpectedPlanSha256,
    [string]$RepoRoot = (Get-Location).ProviderPath,
    [ValidateSet('off', 'ranked', 'manual')]
    [string]$TargetModelRouting,
    [hashtable]$ConnectionBindingMap = @{},
    [switch]$AllowPendingConnectionRefs,
    [switch]$Confirmed
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadCoordinator.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadPrivateLearningPaths.psm1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'SquadPortability.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force

$script:portableLocks = [Collections.Generic.List[IO.FileStream]]::new()

function Enter-PortableWriterLock {
    param([Parameter(Mandatory)][string[]]$Paths, [int]$TimeoutSeconds = 120)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $ordered = @($Paths | ForEach-Object { [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($_)) } | Sort-Object -Unique)
    foreach ($lockRoot in $ordered) {
        $key = (Get-SquadPortableSha256 -Bytes ([Text.UTF8Encoding]::new($false).GetBytes(
                    $lockRoot.ToLowerInvariant()
                ))).Substring(0, 16).ToUpperInvariant()
        $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$key.lock"
        while ($true) {
            try {
                $stream = [IO.FileStream]::new(
                    $lockPath,
                    [IO.FileMode]::OpenOrCreate,
                    [IO.FileAccess]::ReadWrite,
                    [IO.FileShare]::None
                )
                $script:portableLocks.Add($stream)
                break
            }
            catch [IO.IOException] {
                if ([DateTime]::UtcNow -ge $deadline) {
                    throw "Portable import writer lock timed out for '$lockRoot'; nothing was written."
                }
                Start-Sleep -Milliseconds 150
            }
        }
    }
}

function Exit-PortableWriterLock {
    for ($i = $script:portableLocks.Count - 1; $i -ge 0; $i--) {
        try { $script:portableLocks[$i].Dispose() } catch { $null = $_ }
    }
    $script:portableLocks.Clear()
}

function Test-PortableNoStaleTransactionDirectory {
    param([Parameter(Mandatory)][string]$TrackingRoot)
    if (-not (Test-Path -LiteralPath $TrackingRoot -PathType Container)) { return }
    foreach ($directory in @(Get-ChildItem -LiteralPath $TrackingRoot -Directory -Force)) {
        if ($directory.Name -like '.squad-import-*' -or $directory.Name -like '.squad-promotion-*') {
            throw "Stale import or promotion transaction directory requires cleanup before importing: $($directory.Name)"
        }
    }
}

function Get-PortableTargetStateHashTable {
    param(
        [Parameter(Mandatory)][string]$BaseRepoRoot,
        [Parameter(Mandatory)][string]$RootPath,
        [string[]]$MemberRoots = @()
    )
    $hashes = [ordered]@{}
    $rootsToHash = [Collections.Generic.List[string]]::new()
    $rootsToHash.Add($RootPath)
    foreach ($mr in @($MemberRoots)) {
        if ($mr -and $mr -notin $rootsToHash) { $rootsToHash.Add($mr) }
    }
    foreach ($dir in $rootsToHash) {
        foreach ($stateFile in @('team.md', 'routing.md', 'federation.md', 'meta-routing.md', 'decisions.md', 'state.json', 'connections.json')) {
            $candidate = Join-Path $dir $stateFile
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $rel = ([IO.Path]::GetRelativePath($BaseRepoRoot, $candidate) -replace '\\', '/')
                $hashes[$rel] = Get-SquadPortableSha256 -Bytes ([IO.File]::ReadAllBytes($candidate))
            }
        }
    }
    $hashes
}

function ConvertTo-PortableStagedFileByteArray {
    param(
        [Parameter(Mandatory)][string]$TargetPath,
        [Parameter(Mandatory)][byte[]]$RawBytes,
        [Parameter(Mandatory)]$Manifest,
        [Parameter(Mandatory)][Collections.IDictionary]$MigratedHashes
    )
    $connectorMatch = @($Manifest.connectors | Where-Object {
            [string]$_.manifestPath -ceq $TargetPath -and [string]$_.manifestSchemaVersion -ceq '1.0'
        })
    if (-not $connectorMatch.Count) {
        return $RawBytes
    }
    $doc = ConvertFrom-SquadPortableJson -Bytes $RawBytes -Label $TargetPath
    $doc['schemaVersion'] = '1.1'
    if (-not $doc.Contains('endpointKind') -or [string]::IsNullOrWhiteSpace([string]$doc['endpointKind'])) {
        $doc['endpointKind'] = 'agent'
    }
    $upgradedBytes = [Text.UTF8Encoding]::new($false).GetBytes(($doc | ConvertTo-Json -Depth 30) + "`n")
    $MigratedHashes[$TargetPath] = Get-SquadPortableSha256 -Bytes $upgradedBytes
    $upgradedBytes
}

function Write-PortablePackProjectionAndDecision {
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [Parameter(Mandatory)][string]$MemberRoot,
        [Parameter(Mandatory)]$Projection
    )
    $packs = @($Projection.packs | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if (-not $packs.Count) { return }
    $stageTeam = Join-Path $MemberRoot 'team.md'
    $team = [IO.File]::ReadAllText($stageTeam)
    if ($team -notmatch '(?m)^Packs:\s+') {
        $team = [regex]::Replace($team, '(?m)^(# Squad Roster\r?)$', "`$1`nPacks: $($packs -join ', ')")
        [IO.File]::WriteAllText($stageTeam, $team, [Text.UTF8Encoding]::new($false))
    }
    $initData = Get-SquadInitData -RepoRoot $RepoRoot
    $registeredPacks = @($packs | Where-Object {
            $candidate = [string]$_
            @($initData.packs | Where-Object { [string]$_.Pack -ceq $candidate }).Count -gt 0
        })
    $packResources = [ordered]@{}
    if ($registeredPacks.Count -gt 0) {
        $inventory = @(Get-SquadPackResourceInventory -InitData $initData -Pack $registeredPacks -RepoRoot $RepoRoot)
        $declinedDecisions = [ordered]@{}
        foreach ($item in $inventory) {
            $declinedDecisions[[string]$item.resource] = 'declined'
        }
        $packResources = Assert-SquadPackResourceDecisions -InitData $initData -Pack $registeredPacks -RepoRoot $RepoRoot -Decisions $declinedDecisions
    }
    $statePath = Join-Path $MemberRoot 'state.json'
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $stateObj = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($statePath)) -AsHashtable
        if (-not $stateObj.Contains('packResources') -or $null -eq $stateObj['packResources']) {
            $stateObj['packResources'] = [ordered]@{}
        }
        foreach ($packName in $packs) {
            $prefix = "$packName`:"
            $packMap = [ordered]@{}
            foreach ($resKey in @($packResources.Keys)) {
                if ([string]$resKey -like "$prefix*" -or $registeredPacks.Count -eq 1) {
                    $packMap[[string]$resKey] = $packResources[$resKey]
                }
            }
            if ($packMap.Count -eq 0) { $packMap['status'] = 'declined' }
            $stateObj['packResources'][[string]$packName] = $packMap
        }
        [IO.File]::WriteAllText($statePath, (($stateObj | ConvertTo-Json -Depth 20) + "`n"), [Text.UTF8Encoding]::new($false))
    }
    $decisionsPath = Join-Path $MemberRoot 'decisions.md'
    if (Test-Path -LiteralPath $decisionsPath -PathType Leaf) {
        $decisionsText = [IO.File]::ReadAllText($decisionsPath)
        $resourceSummary = if ($packResources.Count -gt 0) {
            @($packResources.Keys | ForEach-Object { "$_=$($packResources[$_])" }) -join '; '
        }
        else { '(none)' }
        if ($decisionsText -notmatch '(?m)^\* Pack resources:\s+') {
            $decisionsText = [regex]::Replace(
                $decisionsText,
                '(?m)^(\* Model routing:\s+[^\r\n]+)',
                "`$1`n* Pack resources: $resourceSummary"
            )
        }
        foreach ($packName in $packs) {
            $heading = "### Pack Configuration — $packName"
            if ($decisionsText -notmatch [regex]::Escape($heading)) {
                $decisionsText = $decisionsText.TrimEnd() + "`n`n$heading`n`n* Pack: $packName`n* Disposition: declined (reference-only portable import; requires explicit install approval)`n* Pack resources: $resourceSummary`n"
            }
        }
        [IO.File]::WriteAllText($decisionsPath, $decisionsText, [Text.UTF8Encoding]::new($false))
    }
}

function Invoke-PortableHelper {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string[]]$Arguments)
    $output = & (Join-Path $PSHOME 'pwsh') -NoProfile -File (Join-Path $PSScriptRoot $Name) @Arguments 2>&1
    $code = $LASTEXITCODE
    [pscustomobject]@{ exitCode = $code; output = @($output) }
}

function ConvertTo-PortableTeamRouteText {
    param([Parameter(Mandatory)]$Roster)
    $headers = @('Pattern / Keyword', 'Role(s)', 'Autonomy Tier', 'Parallel-Eligible')
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('# Squad Routing')
    $lines.Add('')
    $lines.Add('| ' + ($headers -join ' | ') + ' |')
    $lines.Add('| ' + (($headers | ForEach-Object { '---' }) -join ' | ') + ' |')
    foreach ($row in @($Roster.routeRows)) {
        $values = @($headers | ForEach-Object { [string]$row[$_] })
        if (@($values | Where-Object { $_ -match '[\r\n]' }).Count) { throw 'Route row contains a newline.' }
        $lines.Add('| ' + ($values -join ' | ') + ' |')
    }
    ($lines -join "`n") + "`n"
}

function Add-PortableConnectorBindingTable {
    param([Parameter(Mandatory)][string]$TeamPath, [Parameter(Mandatory)]$Roster, [switch]$ForceOriginal)
    $bindings = @($Roster.bindingRows)
    if (-not $bindings.Count) { return }
    $headers = @('Binding ID', 'Connector ID', 'Manifest', 'Endpoint Kind', 'Role Mode', 'Target Kind',
        'Target', 'Member Name', 'Added Role', 'Aligned Role', 'Default Execution')
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('')
    $lines.Add('## Connector Bindings')
    $lines.Add('')
    $lines.Add('| ' + ($headers -join ' | ') + ' |')
    $lines.Add('| ' + (($headers | ForEach-Object { '---' }) -join ' | ') + ' |')
    foreach ($binding in $bindings) {
        $values = @($headers | ForEach-Object { [string]$binding[$_] })
        if ($ForceOriginal -and $values.Count -eq $headers.Count) {
            $roleModeIndex = [array]::IndexOf($headers, 'Role Mode')
            $values[-1] = if ($values[$roleModeIndex] -eq 'add') { 'ask' } else { 'original' }
        }
        $lines.Add('| ' + ($values -join ' | ') + ' |')
    }
    Add-Content -LiteralPath $TeamPath -Encoding utf8NoBOM -Value ($lines -join "`n")
}

function Test-PortableRootEmpty {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if (-not (Get-Item -LiteralPath $Path -Force).PSIsContainer) { throw 'Target Squad root is not a directory.' }
    if (@(Get-ChildItem -LiteralPath $Path -Force).Count) { throw 'Target Squad root is not empty.' }
}

function Get-PortableZeroUsage {
    [ordered]@{
        model = 'unknown'
        model_source = 'unresolved'
        priced_as = 'Claude Sonnet 4.6'
        model_tier = 'default'
        internal_turns = 0
        input_tokens = 0
        cached_tokens = 0
        cache_write_tokens = 0
        output_tokens = 0
        basis = 'tier-default'
    }
}

function ConvertTo-PortableDeliverableRoot {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Deliverable,
        [Parameter(Mandatory)][AllowEmptyString()][string]$SourceRoot,
        [Parameter(Mandatory)][string]$TargetRoot
    )
    if ([string]::IsNullOrWhiteSpace($Deliverable)) { return $Deliverable }
    $normalizedSource = ([string]$SourceRoot).TrimEnd('/')
    $normalizedTarget = ([string]$TargetRoot).TrimEnd('/')
    if ($normalizedSource -and $Deliverable.StartsWith($normalizedSource + '/', [StringComparison]::Ordinal)) {
        $suffix = $Deliverable.Substring($normalizedSource.Length)
        if ($normalizedTarget -ceq '.copilot-tracking/squad') {
            return '.copilot-tracking' + $suffix
        }
        return $normalizedTarget + $suffix
    }
    if ($normalizedTarget.StartsWith('.copilot-tracking/squad/members/', [StringComparison]::Ordinal) -and
        $Deliverable.StartsWith('.copilot-tracking/', [StringComparison]::Ordinal) -and
        -not $Deliverable.StartsWith('.copilot-tracking/squad/', [StringComparison]::Ordinal)) {
        return $normalizedTarget + $Deliverable.Substring('.copilot-tracking'.Length)
    }
    return $Deliverable
}

function ConvertTo-PortableImportedRoster {
    param(
        [Parameter(Mandatory)]$Projection,
        [Parameter(Mandatory)][string]$TargetRoot,
        [Parameter(Mandatory)][string]$EffectiveRouting
    )
    @(
        foreach ($row in @($Projection.teamRows)) {
            $copy = [ordered]@{}
            foreach ($key in $row.Keys) { $copy[$key] = $row[$key] }
            $copy['Deliverable Root'] = ConvertTo-PortableDeliverableRoot `
                -Deliverable ([string]$copy['Deliverable Root']) `
                -SourceRoot ([string]$Projection.sourceRoot) `
                -TargetRoot $TargetRoot
            if ($EffectiveRouting -eq 'off') { $copy.Remove('Model') }
            $copy
        }
    )
}

function New-PortableStubTargetForProvider {
    param(
        [Parameter(Mandatory)][string]$Provider,
        [string[]]$RequiredTargetKeys = @()
    )
    $target = [ordered]@{}
    foreach ($key in @($RequiredTargetKeys)) {
        if (-not [string]::IsNullOrWhiteSpace($key)) {
            $target[$key] = if ($key -ceq 'purpose') {
                if ($Provider -ceq 'webhook') { 'notify' } else { 'work' }
            }
            else { 'pending-connection-binding-298' }
        }
    }
    switch ($Provider) {
        'azure-devops' {
            if (-not $target.Contains('organization')) { $target['organization'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('project')) { $target['project'] = 'pending-connection-binding-298' }
        }
        'github' {
            if (-not $target.Contains('host')) { $target['host'] = 'github.com' }
            if (-not $target.Contains('account')) { $target['account'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('repository')) { $target['repository'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('purpose')) { $target['purpose'] = 'work' }
        }
        'jira' {
            if (-not $target.Contains('site')) { $target['site'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('projectKey')) { $target['projectKey'] = 'pending-connection-binding-298' }
        }
        'azure' {
            if (-not $target.Contains('tenantId')) { $target['tenantId'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('subscriptionId')) { $target['subscriptionId'] = 'pending-connection-binding-298' }
        }
        'webhook' {
            if (-not $target.Contains('endpointHost')) { $target['endpointHost'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('channelId')) { $target['channelId'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('purpose')) { $target['purpose'] = 'notify' }
        }
        'custom-connector' {
            if (-not $target.Contains('connectorId')) { $target['connectorId'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('endpointNamespace')) { $target['endpointNamespace'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('targetId')) { $target['targetId'] = 'pending-connection-binding-298' }
        }
        'reference-mock' {
            if (-not $target.Contains('namespace')) { $target['namespace'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('targetId')) { $target['targetId'] = 'pending-connection-binding-298' }
        }
        default {
            if (-not $target.Contains('serverName')) { $target['serverName'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('endpointNamespace')) { $target['endpointNamespace'] = 'pending-connection-binding-298' }
            if (-not $target.Contains('targetScope')) { $target['targetScope'] = 'pending-connection-binding-298' }
        }
    }
    $target
}

function ConvertTo-PortableNormalizedBindingMap {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$BindingMap,
        [Parameter(Mandatory)][Collections.IDictionary]$BindingIdMemberCounts,
        [Parameter(Mandatory)][string]$Topology
    )

    $normalized = [ordered]@{}
    foreach ($k in @($BindingMap.Keys | Sort-Object)) {
        $rawKey = [string]$k
        $candidateBinding = $BindingMap[$k]
        if ($candidateBinding -isnot [Collections.IDictionary]) {
            throw "ConnectionBindingMap['$rawKey'] must be a binding object."
        }
        $qualifiedMember = ''
        $effectiveBindId = $rawKey
        if ($rawKey -match '^(?:member:)?(?<member>[a-z0-9]+(?:-[a-z0-9]+)*)[/:](?<bindId>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
            $qualifiedMember = [string]$Matches['member']
            $effectiveBindId = [string]$Matches['bindId']
        }
        elseif ($rawKey -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            throw "ConnectionBindingMap key '$rawKey' is invalid; use a lower-kebab bindingId or <member>/<bindingId>."
        }
        elseif ($BindingIdMemberCounts.Contains($rawKey) -and [int]$BindingIdMemberCounts[$rawKey] -gt 1) {
            throw "ConnectionBindingMap['$rawKey'] is ambiguous because multiple federation members reuse bindingId '$rawKey'; qualify keys by member ('<member>/$rawKey')."
        }

        $candidateCopy = [ordered]@{}
        foreach ($ck in $candidateBinding.Keys) {
            $candidateCopy[[string]$ck] = $candidateBinding[$ck]
        }
        if ($candidateCopy.Contains('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$candidateCopy['bindingId'])) {
            $declaredId = [string]$candidateCopy['bindingId']
            if ($declaredId -cne $effectiveBindId -and $declaredId -cne $rawKey) {
                throw "ConnectionBindingMap['$rawKey'] bindingId '$declaredId' does not match key '$effectiveBindId'."
            }
        }
        $candidateCopy['bindingId'] = $effectiveBindId
        $expectedScope = if ($Topology -in @('member', 'federation') -or $qualifiedMember) { 'member' } else { 'squad' }
        $syntheticCheck = Test-SquadConnectionBindingSchema -InputObject ([ordered]@{
                schemaVersion = '1.0'
                scope         = $expectedScope
                bindings      = @($candidateCopy)
            }) -ExpectedScope $expectedScope
        if ($syntheticCheck.status -cne 'ok') {
            throw "ConnectionBindingMap['$rawKey'] failed validation ($($syntheticCheck.reasonCode)): $($syntheticCheck.errors -join '; ')"
        }
        $normalizedKey = if ($qualifiedMember) { "$qualifiedMember/$effectiveBindId" } else { $effectiveBindId }
        $normalized[$normalizedKey] = $syntheticCheck.document['bindings'][0]
    }
    $normalized
}

function Assert-PortableBindingMapMatchesPlan {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Planned,
        [Parameter(Mandatory)][Collections.IDictionary]$Applied
    )

    if ($Planned.Count -ne $Applied.Count) {
        throw 'Apply-time ConnectionBindingMap conflicts with the reviewed import plan; create and approve a new plan.'
    }
    foreach ($key in @($Planned.Keys | Sort-Object)) {
        if (-not $Applied.Contains($key)) {
            throw "Apply-time ConnectionBindingMap is missing reviewed key '$key'; create and approve a new plan."
        }
        $plannedJson = [Text.UTF8Encoding]::new($false).GetString(
            (ConvertTo-SquadPortableJsonByteArray -Value $Planned[$key])
        )
        $appliedJson = [Text.UTF8Encoding]::new($false).GetString(
            (ConvertTo-SquadPortableJsonByteArray -Value $Applied[$key])
        )
        if ($plannedJson -cne $appliedJson) {
            throw "Apply-time ConnectionBindingMap['$key'] conflicts with the reviewed import plan; create and approve a new plan."
        }
    }
}

function Test-PortableBindingTargetAuthIdentity {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Existing,
        [Parameter(Mandatory)][Collections.IDictionary]$Imported
    )

    $existingIdentity = [ordered]@{
        provider = [string]$Existing['provider']
        serverId = [string]$Existing['serverId']
        target   = $Existing['target']
        authRef  = [string]$Existing['authRef']
    }
    $importedIdentity = [ordered]@{
        provider = [string]$Imported['provider']
        serverId = [string]$Imported['serverId']
        target   = $Imported['target']
        authRef  = [string]$Imported['authRef']
    }
    $existingJson = [Text.UTF8Encoding]::new($false).GetString(
        (ConvertTo-SquadPortableJsonByteArray -Value $existingIdentity)
    )
    $importedJson = [Text.UTF8Encoding]::new($false).GetString(
        (ConvertTo-SquadPortableJsonByteArray -Value $importedIdentity)
    )
    $existingJson -ceq $importedJson
}

function ConvertTo-PortableConnectionsDocument {
    param(
        [Parameter(Mandatory)]$Projection,
        [Parameter(Mandatory)]$Manifest,
        [Parameter(Mandatory)][string]$Scope,
        [Parameter(Mandatory)][Collections.IDictionary]$EffectiveBindingMap
    )
    $refsById = [ordered]@{}
    if ($Projection.Contains('connectionBindingRefs')) {
        foreach ($refObj in @($Projection.connectionBindingRefs)) {
            $refsById[[string]$refObj.bindingId] = $refObj
        }
    }
    $projectionConnectorIds = @($Projection.bindingRows | ForEach-Object { [string]$_['Connector ID'] } | Where-Object { $_ } | Sort-Object -Unique)
    foreach ($conn in @($Manifest.connectors)) {
        if ($projectionConnectorIds.Count -gt 0 -and [string]$conn.connectorId -notin $projectionConnectorIds) { continue }
        foreach ($refName in @($conn.connectionBindingRefs)) {
            $refId = [string]$refName
            if (-not $refsById.Contains($refId)) {
                $refsById[$refId] = [ordered]@{
                    bindingId          = $refId
                    provider           = 'generic-mcp'
                    serverId           = $refId
                    requiredTargetKeys = @('serverName', 'endpointNamespace', 'targetScope')
                    allowedRoles       = @('researcher')
                    allowedOperations  = @('read')
                    isolationMode      = 'strict'
                    allowedConnectors  = @([string]$conn.connectorId)
                }
            }
        }
    }
    if ($refsById.Count -eq 0) { return $null }
    $bindingIdMemberCounts = @{}
    foreach ($proj in @($Manifest.roster)) {
        if (-not $proj.Contains('connectionBindingRefs')) { continue }
        foreach ($cRef in @($proj.connectionBindingRefs)) {
            $bId = [string]$cRef.bindingId
            if ([string]::IsNullOrWhiteSpace($bId)) { continue }
            $bindingIdMemberCounts[$bId] = if ($bindingIdMemberCounts.ContainsKey($bId)) { [int]$bindingIdMemberCounts[$bId] + 1 } else { 1 }
        }
    }
    $projMember = [string]$Projection.member
    $bindings = [Collections.Generic.List[object]]::new()
    foreach ($refId in @($refsById.Keys)) {
        $refObj = $refsById[$refId]
        $qualifiedKey = if ($projMember) { "$projMember/$refId" } else { '' }
        $colonKey = if ($projMember) { "${projMember}:$refId" } else { '' }
        $resolvedMapKey = ''
        if ($qualifiedKey -and $EffectiveBindingMap.Contains($qualifiedKey)) {
            $resolvedMapKey = $qualifiedKey
        }
        elseif ($colonKey -and $EffectiveBindingMap.Contains($colonKey)) {
            $resolvedMapKey = $colonKey
        }
        elseif ($EffectiveBindingMap.Contains($refId)) {
            if ($bindingIdMemberCounts.ContainsKey($refId) -and [int]$bindingIdMemberCounts[$refId] -gt 1) {
                throw "ConnectionBindingMap['$refId'] is ambiguous because multiple federation members reuse bindingId '$refId'; qualify keys by member ('<member>/$refId')."
            }
            $resolvedMapKey = $refId
        }
        if ($resolvedMapKey) {
            $mapped = [ordered]@{}
            foreach ($k in $EffectiveBindingMap[$resolvedMapKey].Keys) { $mapped[[string]$k] = $EffectiveBindingMap[$resolvedMapKey][$k] }
            if ($refObj.Contains('provider') -and [string]$refObj.provider -and $mapped.Contains('provider') -and [string]$mapped['provider'] -cne [string]$refObj.provider) {
                throw "ConnectionBindingMap['$resolvedMapKey'] provider '$($mapped['provider'])' does not match exported provider '$($refObj.provider)'."
            }
            $mapped['bindingId'] = $refId
            if (-not $mapped.Contains('status') -or [string]::IsNullOrWhiteSpace([string]$mapped['status'])) {
                $mapped['status'] = 'active'
            }
            $bindings.Add($mapped)
        }
        else {
            $prov = if ($refObj.Contains('provider') -and [string]$refObj.provider) { [string]$refObj.provider } else { 'generic-mcp' }
            $reqKeys = [string[]]@(if ($refObj.Contains('requiredTargetKeys')) { @($refObj.requiredTargetKeys) } else { @() })
            $stub = [ordered]@{
                bindingId         = $refId
                provider          = $prov
                serverId          = if ($refObj.Contains('serverId') -and [string]$refObj.serverId) { [string]$refObj.serverId } else { $refId }
                target            = New-PortableStubTargetForProvider -Provider $prov -RequiredTargetKeys $reqKeys
                authRef           = 'env:PENDING_CONNECTION_BINDING_298'
                allowedRoles      = [string[]]@(if ($refObj.Contains('allowedRoles') -and @($refObj.allowedRoles).Count -gt 0) { @($refObj.allowedRoles) } else { @('researcher') })
                allowedOperations = [string[]]@(if ($refObj.Contains('allowedOperations') -and @($refObj.allowedOperations).Count -gt 0) { @($refObj.allowedOperations) } else { @('read') })
                isolationMode     = if ($refObj.Contains('isolationMode') -and [string]$refObj.isolationMode) { [string]$refObj.isolationMode } else { 'strict' }
                status            = 'pending-connection-binding-298'
            }
            if ($refObj.Contains('allowedConnectors') -and @($refObj.allowedConnectors).Count -gt 0) {
                $stub['allowedConnectors'] = [string[]]@($refObj.allowedConnectors)
            }
            $bindings.Add($stub)
        }
    }
    $doc = [ordered]@{
        schemaVersion = '1.0'
        scope         = $Scope
        bindings      = [object[]]$bindings.ToArray()
    }
    $check = Test-SquadConnectionBindingSchema -InputObject $doc -ExpectedScope $Scope
    if ($check.status -cne 'ok') {
        throw "Constructed portable target connections.json failed schema validation ($($check.reasonCode)): $($check.errors -join '; ')"
    }
    $check.document
}

function Get-PortableInitPayload {
    param(
        [Parameter(Mandatory)]$Projection,
        [Parameter(Mandatory)][string]$SquadRoot,
        [Parameter(Mandatory)][string]$EffectiveRouting,
        [Parameter(Mandatory)][string]$PlanIdentity,
        $Connections = $null
    )
    $payload = [ordered]@{
        squadRoot = $SquadRoot
        runId = 'portable-import-' + $PlanIdentity.Substring(7, 16)
        roster = @(ConvertTo-PortableImportedRoster -Projection $Projection -TargetRoot $SquadRoot -EffectiveRouting $EffectiveRouting)
        provenance = 'portable-import:' + [string]$Projection.profile
        modelRouting = $EffectiveRouting
        sessionModel = ''
        notify = [ordered]@{ approvalChannel = 'in-chat'; enabled = $false }
        usage = @([ordered]@{ actor = 'coordinator'; consumption = Get-PortableZeroUsage })
        mode = 'interactive'
    }
    if ($null -ne $Connections) {
        $payload['connections'] = $Connections
    }
    $payload
}

function Assert-PortableDoctorResult {
    param([Parameter(Mandatory)][object]$Result)
    if ($Result.exitCode -notin @(0, 2)) {
        throw "Imported Squad Doctor failed: $($Result.output -join "`n")"
    }
    $receipt = ($Result.output -join "`n") | ConvertFrom-Json
    $blocking = @($receipt.findings | Where-Object {
            $_.status -ne 'pass' -and
            -not ($_.status -ceq 'unverified' -and [string]$_.id -like 'domain:*') -and
            -not ($AllowPendingConnectionRefs -and [string]$_.id -ceq 'connections' -and [string]$_.detail -like '*pending-connection-binding-298*')
        })
    if ($blocking.Count) {
        throw "Imported Squad Doctor found blocking structural findings: $($blocking | ConvertTo-Json -Compress)"
    }
    $receipt
}

function Get-PortableFederationRootSnapshot {
    param([Parameter(Mandatory)][string]$Root)
    $snapshot = [ordered]@{}
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -File -Recurse -Force | Where-Object {
                $_.FullName -notlike ((Join-Path $Root 'members') + [IO.Path]::DirectorySeparatorChar + '*')
            })) {
        $relative = [IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'
        $snapshot[$relative] = [IO.File]::ReadAllBytes($file.FullName)
    }
    $snapshot
}

function Restore-PortableFederationRootSnapshot {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][Collections.IDictionary]$Snapshot)
    $current = @(Get-ChildItem -LiteralPath $Root -File -Recurse -Force | Where-Object {
            $_.FullName -notlike ((Join-Path $Root 'members') + [IO.Path]::DirectorySeparatorChar + '*')
        })
    foreach ($file in $current) {
        $relative = [IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'
        if (-not $Snapshot.Contains($relative)) { Remove-Item -LiteralPath $file.FullName -Force }
    }
    foreach ($relative in $Snapshot.Keys) {
        $path = Join-Path $Root ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
        [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
        [IO.File]::WriteAllBytes($path, [byte[]]$Snapshot[$relative])
    }
}

function Clear-PortableCreatedPath {
    param([Parameter(Mandatory)][Collections.Generic.List[string]]$Files, [Parameter(Mandatory)][string]$Root)
    $stopRoot = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    for ($index = $Files.Count - 1; $index -ge 0; $index--) {
        $file = $Files[$index]
        if (Test-Path -LiteralPath $file -PathType Leaf) {
            Remove-Item -LiteralPath $file -Force
        }
        $parent = Split-Path -Parent $file
        while ($parent -and [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($parent)) -ine $stopRoot) {
            if ((Test-Path -LiteralPath $parent -PathType Container) -and @(Get-ChildItem -LiteralPath $parent -Force).Count -eq 0) {
                Remove-Item -LiteralPath $parent -Force
                $parent = Split-Path -Parent $parent
            }
            else { break }
        }
    }
}

if (-not $Confirmed) { throw 'Import requires explicit -Confirmed approval after reviewing the plan.' }

$stageRoot = $null
$createdFiles = [Collections.Generic.List[string]]::new()
try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    $privatePathPattern = Get-SquadPrivateLearningPattern -Anchor Bundle
    if (($PlanPath -replace '\\', '/') -match $privatePathPattern) {
        throw 'Portable import excludes private learning state.'
    }
    $PlanPath = [IO.Path]::GetFullPath($PlanPath)
    Assert-SquadPortableNoReparseChain -Path $PlanPath
    $expected = $ExpectedPlanSha256.Trim().ToLowerInvariant()
    if ($expected -cnotmatch '^[0-9a-f]{64}$') { throw 'ExpectedPlanSha256 is invalid.' }
    $actual = (Get-FileHash -LiteralPath $PlanPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -cne $expected) { throw 'Import plan changed after review.' }
    $plan = ConvertFrom-SquadPortableJson -Bytes ([IO.File]::ReadAllBytes($PlanPath)) -Label 'import plan'
    Assert-SquadPortableFieldSet -Object $plan -Required @(
        'schemaVersion', 'status', 'planIdentity', 'bundlePath', 'bundleSha256', 'exportId',
        'kind', 'topology', 'targetRoot', 'targetMemberName', 'manifest', 'files',
        'conflicts', 'unresolvedTargetInputs', 'dependencyDisclosures', 'migrations', 'receiptPath'
    ) -Optional @('connectionBindingMap')
    if ([int]$plan.schemaVersion -ne 1) { throw 'Import plan schema is unsupported.' }
    foreach ($path in @([string]$plan.receiptPath, [string]$plan.bundlePath)) {
        if (($path -replace '\\', '/') -match $privatePathPattern) {
            throw 'Portable import excludes private learning state.'
        }
    }
    foreach ($file in @($plan.files) + @($plan.manifest.inventory)) {
        foreach ($field in @('sourcePath', 'targetPath', 'path')) {
            if ($file.Contains($field) -and
                ([string]$file[$field] -replace '\\', '/') -match $privatePathPattern) {
                throw 'Portable import excludes private learning state.'
            }
        }
    }
    # Preflight names before entry bytes and verify ZIP hash even for no-op.
    Assert-SquadPortableNoReparseChain -Path ([string]$plan.bundlePath)
    Add-Type -AssemblyName System.IO.Compression
    $archive = [IO.Compression.ZipFile]::OpenRead([string]$plan.bundlePath)
    try {
        foreach ($entry in $archive.Entries) {
            if (($entry.FullName -replace '\\', '/') -match $privatePathPattern) {
                throw 'Portable bundle contains private learning state.'
            }
        }
    } finally { $archive.Dispose() }
    $bundleHash = (Get-FileHash -LiteralPath ([string]$plan.bundlePath) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($bundleHash -cne [string]$plan.bundleSha256) { throw 'Portable bundle changed after review.' }
    $bindingIdMemberCounts = @{}
    foreach ($proj in @($plan.manifest.roster)) {
        if (-not $proj.Contains('connectionBindingRefs')) { continue }
        foreach ($cRef in @($proj.connectionBindingRefs)) {
            $bId = [string]$cRef.bindingId
            if ([string]::IsNullOrWhiteSpace($bId)) { continue }
            $bindingIdMemberCounts[$bId] = if ($bindingIdMemberCounts.ContainsKey($bId)) { [int]$bindingIdMemberCounts[$bId] + 1 } else { 1 }
        }
    }
    if ($plan.Contains('connectionBindingMap') -and $plan.connectionBindingMap -isnot [Collections.IDictionary]) {
        throw 'Reviewed import plan connectionBindingMap is malformed.'
    }
    $plannedBindingMapSource = if ($plan.Contains('connectionBindingMap')) {
        $plan.connectionBindingMap
    }
    else {
        [ordered]@{}
    }
    $effectiveBindingMap = ConvertTo-PortableNormalizedBindingMap `
        -BindingMap $plannedBindingMapSource `
        -BindingIdMemberCounts $bindingIdMemberCounts `
        -Topology ([string]$plan.topology)
    if ($ConnectionBindingMap.Count -gt 0) {
        $applyTimeBindingMap = ConvertTo-PortableNormalizedBindingMap `
            -BindingMap $ConnectionBindingMap `
            -BindingIdMemberCounts $bindingIdMemberCounts `
            -Topology ([string]$plan.topology)
        Assert-PortableBindingMapMatchesPlan -Planned $effectiveBindingMap -Applied $applyTimeBindingMap
    }
    $remainingUnresolved = @($plan.unresolvedTargetInputs | Where-Object {
            $bRef = [string]$_.bindingReference
            $cId = [string]$_.connectorId
            $isResolved = $effectiveBindingMap.Contains($bRef)
            if (-not $isResolved -and $cId -match '^member:(?<m>[a-z0-9][a-z0-9-]*)$') {
                $mName = [string]$Matches['m']
                if ($bRef -match '^(?<qm>[a-z0-9][a-z0-9-]*)[/:](?<ub>[a-z0-9][a-z0-9-]*)$') {
                    $ubId = [string]$Matches['ub']
                    if (-not ($bindingIdMemberCounts.ContainsKey($ubId) -and [int]$bindingIdMemberCounts[$ubId] -gt 1) -and $effectiveBindingMap.Contains($ubId)) {
                        $isResolved = $true
                    }
                }
                elseif ($effectiveBindingMap.Contains("$mName/$bRef")) {
                    $isResolved = $true
                }
            }
            -not $isResolved
        })
    $targetRoot = [IO.Path]::GetFullPath([string]$plan.targetRoot, $RepoRoot)
    $targetRelative = ([IO.Path]::GetRelativePath($RepoRoot, $targetRoot) -replace '\\', '/')
    $lockTargets = if ([string]$plan.topology -eq 'member') {
        $fedRootForLock = Split-Path -Parent (Split-Path -Parent $targetRoot)
        @($fedRootForLock, $targetRoot)
    }
    else {
        @($targetRoot)
    }
    Enter-PortableWriterLock -Paths $lockTargets
    if ([string]$plan.status -eq 'no-op') {
        $noOpReceiptPath = Join-Path $RepoRoot ([string]$plan.receiptPath)
        Assert-SquadPortableNoReparseChain -Path $noOpReceiptPath
        if (-not (Test-Path -LiteralPath $noOpReceiptPath -PathType Leaf)) {
            throw 'No-op import receipt is missing on disk; create a fresh import plan.'
        }
        $noOpReceipt = ConvertFrom-SquadPortableJson -Bytes ([IO.File]::ReadAllBytes($noOpReceiptPath)) -Label 'import receipt'
        if ([string]$noOpReceipt.planIdentity -cne [string]$plan.planIdentity -or [string]$noOpReceipt.status -cne 'imported') {
            throw 'No-op import receipt does not match the current plan identity.'
        }
        foreach ($file in @($plan.files)) {
            $fullTargetFile = [IO.Path]::GetFullPath(([string]$file.targetPath -replace '/', [IO.Path]::DirectorySeparatorChar), $RepoRoot)
            Assert-SquadPortableNoReparseChain -Path $fullTargetFile
            if (-not (Test-Path -LiteralPath $fullTargetFile -PathType Leaf)) {
                throw "Target inventory file drifted after no-op import plan was created: $($file.targetPath)"
            }
            $diskSha = Get-SquadPortableSha256 -Bytes ([IO.File]::ReadAllBytes($fullTargetFile))
            $migratedSha = if ($noOpReceipt.Contains('migratedFileHashes') -and $noOpReceipt.migratedFileHashes -is [Collections.IDictionary] -and
                $noOpReceipt.migratedFileHashes.Contains([string]$file.targetPath)) {
                [string]$noOpReceipt.migratedFileHashes[[string]$file.targetPath]
            }
            else { '' }
            if ($diskSha -cne [string]$file.sha256 -and (-not $migratedSha -or $diskSha -cne $migratedSha)) {
                throw "Target inventory file drifted after no-op import plan was created: $($file.targetPath)"
            }
        }
        if ($noOpReceipt.Contains('targetStateHashes') -and $noOpReceipt.targetStateHashes -is [Collections.IDictionary] -and $noOpReceipt.targetStateHashes.Count -gt 0) {
            foreach ($relStatePath in @($noOpReceipt.targetStateHashes.Keys)) {
                $fullStatePath = [IO.Path]::GetFullPath(($relStatePath -replace '/', [IO.Path]::DirectorySeparatorChar), $RepoRoot)
                Assert-SquadPortableNoReparseChain -Path $fullStatePath
                if (-not (Test-Path -LiteralPath $fullStatePath -PathType Leaf)) {
                    throw "Target state file was removed after no-op import plan was created: $relStatePath"
                }
                $actualStateSha = Get-SquadPortableSha256 -Bytes ([IO.File]::ReadAllBytes($fullStatePath))
                if ($actualStateSha -cne [string]$noOpReceipt.targetStateHashes[$relStatePath]) {
                    throw "Target state file drifted after no-op import plan was created: $relStatePath"
                }
            }
        }
        [ordered]@{ status = 'no-op'; planIdentity = $plan.planIdentity; targetRoot = $plan.targetRoot } |
            ConvertTo-Json -Compress
        exit 0
    }
    if ([string]$plan.status -ne 'preview' -or @($plan.conflicts).Count) {
        throw 'Import plan is blocked; create a fresh preview and resolve every conflict.'
    }
    $bundleHash = (Get-FileHash -LiteralPath ([string]$plan.bundlePath) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($bundleHash -cne [string]$plan.bundleSha256) { throw 'Portable bundle changed after review.' }
    $bundle = Read-SquadPortableBundle -BundlePath ([string]$plan.bundlePath)
    if ($bundle.manifest.exportId -cne $plan.exportId) { throw 'Portable bundle identity changed after review.' }
    $migratedFileHashes = [ordered]@{}
    foreach ($reuseFile in @($plan.files | Where-Object status -eq 'exact-match-reuse')) {
        $reuseTarget = Join-Path $RepoRoot ([string]$reuseFile.targetPath)
        Assert-SquadPortableNoReparseChain -Path $reuseTarget
        if (-not (Test-Path -LiteralPath $reuseTarget -PathType Leaf)) {
            throw "Reused target file disappeared after planning: $reuseTarget"
        }
        $reuseBytes = [IO.File]::ReadAllBytes($reuseTarget)
        $reuseSha = Get-SquadPortableSha256 -Bytes $reuseBytes
        $upgradedCandidate = ConvertTo-PortableStagedFileByteArray -TargetPath ([string]$reuseFile.targetPath) `
            -RawBytes ([byte[]]$bundle.entries[[string]$reuseFile.sourcePath].bytes) `
            -Manifest $plan.manifest -MigratedHashes ([ordered]@{})
        $upgradedCandidateSha = Get-SquadPortableSha256 -Bytes $upgradedCandidate
        if ($reuseSha -cne [string]$reuseFile.sha256 -and $reuseSha -cne $upgradedCandidateSha) {
            throw "Reused target file changed after planning: $reuseTarget"
        }
    }
    if ([string]$plan.kind -eq 'connector') {
        if (-not (Test-Path -LiteralPath (Join-Path $targetRoot 'team.md') -PathType Leaf)) {
            throw 'Connector-only import requires an initialized target Squad.'
        }
        if ($remainingUnresolved.Count -gt 0 -and -not $AllowPendingConnectionRefs) {
            throw 'Connector bundle has unresolved target connection references; import explicitly with AllowPendingConnectionRefs to bind it inactive.'
        }
        $stageParent = Join-Path $RepoRoot '.copilot-tracking'
        if (-not (Test-Path -LiteralPath $stageParent -PathType Container)) {
            [IO.Directory]::CreateDirectory($stageParent) | Out-Null
        }
        Assert-SquadPortableNoReparseChain -Path $stageParent
        Test-PortableNoStaleTransactionDirectory -TrackingRoot $stageParent
        $stageRoot = Join-Path $stageParent ('.squad-import-' + [guid]::NewGuid().ToString('N'))
        [IO.Directory]::CreateDirectory($stageRoot) | Out-Null
        $stateFiles = @('team.md', 'routing.md', 'decisions.md')
        foreach ($stateFile in $stateFiles) {
            $full = Join-Path $targetRoot $stateFile
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Target Squad is missing $stateFile." }
        }
        $targetSnapshot = Get-PortableFederationRootSnapshot -Root $targetRoot
        $connectorStage = Join-Path $stageRoot 'repository'
        [IO.Directory]::CreateDirectory($connectorStage) | Out-Null
        foreach ($file in @($plan.files | Where-Object status -eq 'create')) {
            $entry = $bundle.entries[[string]$file.sourcePath]
            $stageFile = Join-Path $connectorStage ([string]$file.targetPath -replace '/', [IO.Path]::DirectorySeparatorChar)
            [IO.Directory]::CreateDirectory((Split-Path -Parent $stageFile)) | Out-Null
            $stagedBytes = ConvertTo-PortableStagedFileByteArray -TargetPath ([string]$file.targetPath) `
                -RawBytes ([byte[]]$entry.bytes) -Manifest $plan.manifest -MigratedHashes $migratedFileHashes
            [IO.File]::WriteAllBytes($stageFile, $stagedBytes)
        }
        try {
            foreach ($file in @($plan.files | Where-Object status -eq 'create')) {
                $source = Join-Path $connectorStage ([string]$file.targetPath -replace '/', [IO.Path]::DirectorySeparatorChar)
                $target = Join-Path $RepoRoot ([string]$file.targetPath)
                [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
                Assert-SquadPortableNoReparseChain -Path $target
                if (Test-Path -LiteralPath $target) { throw "Target appeared after planning: $target" }
                [IO.File]::Move($source, $target)
                $createdFiles.Add($target)
            }
            if (@($plan.manifest.roster).Count -ne 1) {
                throw 'Connector bundle must carry exactly one source Squad alignment.'
            }
            $projection = $plan.manifest.roster[0]
            foreach ($binding in @($projection.bindingRows)) {
                $targetText = [string]$binding.Target
                if ($targetText -notmatch '^role:(?<role>[a-z][a-z0-9-]*)(?:/(?<member>.+))?$') {
                    throw "Unsupported imported connector target: $targetText"
                }
                $targetRole = $Matches.role
                $targetMember = if ($Matches.ContainsKey('member')) { $Matches.member } else { '' }
                $registration = [ordered]@{
                    squadRoot = $targetRelative
                    manifestPath = [string]$binding.Manifest
                    bindingId = [string]$binding['Binding ID']
                    roleMode = [string]$binding['Role Mode']
                    targetRole = $targetRole
                    targetMember = $targetMember
                    memberName = [string]$binding['Member Name']
                    alignedRole = [string]$binding['Aligned Role']
                    defaultExecution = if ($remainingUnresolved.Count -gt 0) {
                        if ([string]$binding['Role Mode'] -eq 'add') { 'ask' } else { 'original' }
                    }
                    else { [string]$binding['Default Execution'] }
                    runId = 'portable-import-' + $plan.planIdentity.Substring(7, 16)
                    confirmationRef = $plan.planIdentity
                    rationale = 'Selected portable connector bundle import.'
                }
                if ([string]$binding['Role Mode'] -eq 'add') {
                    $sourceRow = @($projection.teamRows | Where-Object {
                            [string]$_.Role -ceq $targetRole -and [string]$_['Member Name'] -ceq [string]$binding['Member Name']
                        })
                    if ($sourceRow.Count -ne 1) { throw "Imported connector add role is missing or ambiguous: $targetRole" }
                    $registration.selectionCue = [string]$sourceRow[0]['Selection Cue']
                    $registration.alternateAgents = [string]$sourceRow[0]['Alternate Agents']
                    $registration.invocation = [string]$sourceRow[0].Invocation
                    $registration.modelTier = [string]$sourceRow[0]['Model Tier']
                    $registration.model = if ($sourceRow[0].Contains('Model')) { [string]$sourceRow[0].Model } else { '' }
                    $registration.deliverableRoot = ConvertTo-PortableDeliverableRoot `
                        -Deliverable ([string]$sourceRow[0]['Deliverable Root']) `
                        -SourceRoot ([string]$projection.sourceRoot) `
                        -TargetRoot $targetRelative
                    $route = @($projection.routeRows | Where-Object {
                            @(([string]$_['Role(s)'] -split ',\s*') | Where-Object { $_ -ceq $targetRole }).Count -gt 0
                        } | Select-Object -First 1)
                    if ($route.Count -eq 1) {
                        $registration.route = [ordered]@{
                            pattern = [string]$route[0]['Pattern / Keyword']
                            autonomyTier = [string]$route[0]['Autonomy Tier']
                            parallelEligible = ([string]$route[0]['Parallel-Eligible'] -ceq 'yes')
                        }
                    }
                }
                $registrationPath = Join-Path $stageRoot ("register-{0}.json" -f $registration.bindingId)
                [IO.File]::WriteAllText($registrationPath, ($registration | ConvertTo-Json -Depth 30), [Text.UTF8Encoding]::new($false))
                Exit-PortableWriterLock
                try {
                    $registered = Invoke-PortableHelper -Name 'Register-SquadConnector.ps1' -Arguments @(
                        '-RepoRoot', $RepoRoot, '-SquadRoot', $targetRelative,
                        '-InputPath', $registrationPath, '-Confirmed'
                    )
                }
                finally {
                    Enter-PortableWriterLock -Paths $lockTargets
                }
                if ($registered.exitCode -ne 0) {
                    throw "Connector registration failed: $($registered.output -join "`n")"
                }
            }
            $connectorScope = if ([string]$plan.topology -eq 'member') { 'member' } else { 'squad' }
            $connectorConnDoc = ConvertTo-PortableConnectionsDocument -Projection $projection -Manifest $plan.manifest -Scope $connectorScope -EffectiveBindingMap $effectiveBindingMap
            $connectorConnectionRefsActivated = $false
            if ($null -ne $connectorConnDoc) {
                $targetConnPath = Join-Path $targetRoot 'connections.json'
                $importedBindings = @($connectorConnDoc['bindings'])
                if (Test-Path -LiteralPath $targetConnPath -PathType Leaf) {
                    $existingConnCheck = Test-SquadConnectionBindingSchema -Path $targetConnPath -RepoRoot $RepoRoot
                    if ($existingConnCheck.status -cne 'ok') {
                        throw "Existing target connections.json is invalid: $($existingConnCheck.errors -join '; ')"
                    }
                    $mergedBindings = [Collections.Generic.List[object]]::new()
                    $existingBindingsById = @{}
                    foreach ($eb in @($existingConnCheck.document['bindings'])) {
                        $existingBindingsById[[string]$eb['bindingId']] = $eb
                        $mergedBindings.Add($eb)
                    }
                    if ($existingConnCheck.document.Contains('defaultBindings')) {
                        $connectorConnDoc['defaultBindings'] = $existingConnCheck.document['defaultBindings']
                    }
                    foreach ($nb in $importedBindings) {
                        $newId = [string]$nb['bindingId']
                        if ($existingBindingsById.ContainsKey($newId)) {
                            if (-not (Test-PortableBindingTargetAuthIdentity -Existing $existingBindingsById[$newId] -Imported $nb)) {
                                throw "Connection binding ID collision for '$newId': existing and imported target/auth identities differ; create a new target binding ID or a new reviewed map."
                            }
                        }
                        else {
                            $existingBindingsById[$newId] = $nb
                            $mergedBindings.Add($nb)
                        }
                    }
                    $connectorConnDoc['bindings'] = [object[]]$mergedBindings.ToArray()
                }
                [IO.File]::WriteAllText($targetConnPath, (($connectorConnDoc | ConvertTo-Json -Depth 20) + "`n"), [Text.UTF8Encoding]::new($false))
                $connectionReadback = Test-SquadConnectionBindingSchema -Path $targetConnPath -RepoRoot $RepoRoot -ExpectedScope $connectorScope
                if ($connectionReadback.status -cne 'ok') {
                    throw "Imported target connections.json failed read-back validation: $($connectionReadback.errors -join '; ')"
                }
                $readbackBindingsById = @{}
                foreach ($rb in @($connectionReadback.document['bindings'])) {
                    $readbackBindingsById[[string]$rb['bindingId']] = $rb
                }
                foreach ($nb in $importedBindings) {
                    $newId = [string]$nb['bindingId']
                    if (-not $readbackBindingsById.ContainsKey($newId) -or
                        -not (Test-PortableBindingTargetAuthIdentity -Existing $readbackBindingsById[$newId] -Imported $nb)) {
                        throw "Connection binding '$newId' was not activated with the exact reviewed target/auth identity."
                    }
                }
                $connectorConnectionRefsActivated = (
                    $importedBindings.Count -gt 0 -and
                    $remainingUnresolved.Count -eq 0
                )
            }
            $ledger = Invoke-PortableHelper -Name 'Measure-SquadLedger.ps1' -Arguments @(
                '-SquadRoot', $targetRoot, '-Check'
            )
            if ($ledger.exitCode -ne 0 -or ($ledger.output -join "`n") -notmatch 'Measure-SquadLedger -Check: PASS') {
                throw "Connector import ledger failed: $($ledger.output -join "`n")"
            }
            $brief = Invoke-PortableHelper -Name 'Get-SquadDispatchBrief.ps1' -Arguments @(
                '-RepoRoot', $RepoRoot, '-SquadRoot', $targetRoot, '-AsJson', '-CheckLedger'
            )
            if ($brief.exitCode -ne 0 -or ($brief.output -join "`n") -notmatch '"status":"ok"') {
                throw "Connector import dispatch state is invalid: $($brief.output -join "`n")"
            }
            if ($stageRoot -and (Test-Path -LiteralPath $stageRoot)) {
                Remove-Item -LiteralPath $stageRoot -Recurse -Force
            }
            $doctor = Assert-PortableDoctorResult -Result (Invoke-PortableHelper -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
                    '-RepoRoot', $RepoRoot, '-SquadRoot', $targetRoot, '-Scope', 'project-planning'
                ))
            $receiptFile = Join-Path $RepoRoot ([string]$plan.receiptPath)
            [IO.Directory]::CreateDirectory((Split-Path -Parent $receiptFile)) | Out-Null
            if (Test-Path -LiteralPath $receiptFile) { throw 'Connector import receipt appeared after planning.' }
            $receipt = [ordered]@{
                schemaVersion = 1
                status = 'imported'
                planIdentity = $plan.planIdentity
                exportId = $plan.exportId
                bundleSha256 = $plan.bundleSha256
                targetRoot = $targetRelative
                topology = $plan.topology
                selectedScope = 'connector'
                importedFiles = @($plan.files | Where-Object status -in @('create', 'exact-match-reuse') | ForEach-Object targetPath)
                conflicts = @()
                skipped = @($plan.files | Where-Object status -eq 'exact-match-reuse' | ForEach-Object targetPath)
                migrations = @($plan.migrations)
                migratedFileHashes = $migratedFileHashes
                targetStateHashes = Get-PortableTargetStateHashTable -BaseRepoRoot $RepoRoot -RootPath $targetRoot
                dependencyDisclosures = @($plan.dependencyDisclosures)
                pendingConnectionRefs = @($remainingUnresolved)
                connectionRefsActivated = $connectorConnectionRefsActivated
                validations = [ordered]@{
                    ledger = 'PASS'
                    doctor = if ($doctor.status -eq 'healthy') { 'PASS' } else { 'STRUCTURAL-PASS-HOST-UNVERIFIED' }
                    connectorRegistrations = @($projection.bindingRows | ForEach-Object { [string]$_['Binding ID'] })
                }
                importedAtUtc = [DateTimeOffset]::UtcNow.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'")
            }
            [IO.File]::WriteAllText($receiptFile, ($receipt | ConvertTo-Json -Depth 40), [Text.UTF8Encoding]::new($false))
            $createdFiles.Add($receiptFile)
            [ordered]@{
                status = 'imported'
                planIdentity = $plan.planIdentity
                exportId = $plan.exportId
                targetRoot = $targetRelative
                receiptPath = [string]$plan.receiptPath
                importedFileCount = @($plan.files | Where-Object status -eq 'create').Count
                reusedFileCount = @($plan.files | Where-Object status -eq 'exact-match-reuse').Count
                connectorCount = @($projection.bindingRows).Count
                ledgerCheck = 'PASS'
            } | ConvertTo-Json -Depth 8 -Compress
            exit 0
        }
        catch {
            Restore-PortableFederationRootSnapshot -Root $targetRoot -Snapshot $targetSnapshot
            Clear-PortableCreatedPath -Files $createdFiles -Root $RepoRoot
            throw
        }
    }
    if ([string]$plan.topology -eq 'member') {
        if (@($plan.manifest.roster).Count -ne 1) {
            throw 'Federation member import requires exactly one exported member projection.'
        }
        $membersRoot = Split-Path -Parent $targetRoot
        $federationRoot = Split-Path -Parent $membersRoot
        if (-not (Test-Path -LiteralPath (Join-Path $federationRoot 'federation.md') -PathType Leaf)) {
            throw 'Member topology requires an existing initialized federation.'
        }
        if (Test-Path -LiteralPath $targetRoot) { throw 'Target federation member already exists.' }
        if ($remainingUnresolved.Count -gt 0 -and -not $AllowPendingConnectionRefs) {
            throw 'Imported member has unresolved connection references; supply AllowPendingConnectionRefs to stage them inactive.'
        }
        $projection = $plan.manifest.roster[0]
        $sourceRouting = [string]$projection.modelRouting
        $effectiveRouting = if ($TargetModelRouting) { $TargetModelRouting }
        elseif ($sourceRouting -eq 'economy') { throw 'Economy consent is not portable; select -TargetModelRouting ranked, manual, or off.' }
        elseif ($sourceRouting -in @('off', 'ranked', 'manual')) { $sourceRouting }
        else { 'off' }
        $stageParent = Join-Path $RepoRoot '.copilot-tracking'
        if (-not (Test-Path -LiteralPath $stageParent -PathType Container)) {
            [IO.Directory]::CreateDirectory($stageParent) | Out-Null
        }
        Assert-SquadPortableNoReparseChain -Path $stageParent
        Test-PortableNoStaleTransactionDirectory -TrackingRoot $stageParent
        $stageRoot = Join-Path $stageParent ('.squad-import-' + [guid]::NewGuid().ToString('N'))
        [IO.Directory]::CreateDirectory($stageRoot) | Out-Null
        $memberStage = Join-Path $stageRoot 'repository'
        [IO.Directory]::CreateDirectory($memberStage) | Out-Null
        $rootSnapshot = Get-PortableFederationRootSnapshot -Root $federationRoot
        $publishedMemberRoot = $false
        try {
            foreach ($file in @($plan.files | Where-Object status -eq 'create')) {
                $entry = $bundle.entries[[string]$file.sourcePath]
                $source = Join-Path $memberStage ([string]$file.targetPath -replace '/', [IO.Path]::DirectorySeparatorChar)
                [IO.Directory]::CreateDirectory((Split-Path -Parent $source)) | Out-Null
                $stagedBytes = ConvertTo-PortableStagedFileByteArray -TargetPath ([string]$file.targetPath) `
                    -RawBytes ([byte[]]$entry.bytes) -Manifest $plan.manifest -MigratedHashes $migratedFileHashes
                [IO.File]::WriteAllBytes($source, $stagedBytes)
                $target = Join-Path $RepoRoot ([string]$file.targetPath)
                [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
                Assert-SquadPortableNoReparseChain -Path $target
                if (Test-Path -LiteralPath $target) { throw "Target appeared after planning: $target" }
                [IO.File]::Move($source, $target)
                $createdFiles.Add($target)
            }
            $federationSnapshot = Get-SquadFederationSnapshot -SquadRoot $federationRoot -RepoRoot $RepoRoot
            $memberDirectories = @(
                Get-ChildItem -LiteralPath (Join-Path $federationRoot 'members') -Directory -Force |
                    ForEach-Object Name | Sort-Object
            )
            $sourceMember = [string]$projection.member
            $registryRows = @($plan.manifest.federation.registryRows | Where-Object {
                    [string]$_['Sub-squad'] -ceq $sourceMember
                })
            $memberRoutes = @(
                foreach ($route in @($plan.manifest.federation.routeRows | Where-Object {
                            [string]$_['Sub-squad'] -ceq $sourceMember
                        })) {
                    $pattern = [string]$route['Pattern / Domain']
                    if ($pattern -ceq $sourceMember) { $pattern = [string]$plan.targetMemberName }
                    [ordered]@{
                        pattern = $pattern
                        parallelEligible = ([string]$route['Parallel-Eligible'] -ceq 'yes')
                    }
                }
            )
            if (-not $memberRoutes.Count) {
                $memberRoutes = @([ordered]@{ pattern = [string]$plan.targetMemberName; parallelEligible = $false })
            }
            $existingState = Get-Content -LiteralPath (Join-Path $federationRoot 'state.json') -Raw | ConvertFrom-Json -AsHashtable
            $expansion = [ordered]@{
                schemaVersion = 2
                operation = 'expand'
                runId = 'portable-import-' + $plan.planIdentity.Substring(7, 16)
                rootBaseline = [ordered]@{
                    kind = 'federation'
                    snapshot = $federationSnapshot
                    memberDirectories = $memberDirectories
                }
                notify = $existingState.notify
                sessionModel = [string]$existingState.currentRun.sessionModel
                modelOverrides = $existingState.currentRun.modelOverrides
                members = @([ordered]@{
                        name = [string]$plan.targetMemberName
                        profile = [string]$projection.profile
                        owner = if ($registryRows.Count) { [string]$registryRows[0].Owner } else { '' }
                        description = if ($registryRows.Count) { [string]$registryRows[0].Description } else { "Portable member $($plan.targetMemberName)" }
                        routes = $memberRoutes
                        initPayload = Get-PortableInitPayload -Projection $projection `
                            -SquadRoot ([string]$plan.targetRoot) `
                            -EffectiveRouting $effectiveRouting `
                            -PlanIdentity ([string]$plan.planIdentity) `
                            -Connections (ConvertTo-PortableConnectionsDocument -Projection $projection -Manifest $plan.manifest -Scope 'member' -EffectiveBindingMap $effectiveBindingMap)
                    })
                generatedAt = [DateTimeOffset]::UtcNow.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'")
                orchestration = Get-PortableZeroUsage
            }
            $payloadPath = Join-Path $stageRoot 'federation-expansion.json'
            [IO.File]::WriteAllText($payloadPath, ($expansion | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
            Exit-PortableWriterLock
            try {
                $expanded = Invoke-PortableHelper -Name 'Initialize-SquadFederation.ps1' -Arguments @(
                    '-RepoRoot', $RepoRoot,
                    '-PayloadPath', $payloadPath,
                    '-ExpectedPayloadSha256', (Get-FileHash -LiteralPath $payloadPath -Algorithm SHA256).Hash,
                    '-Confirmed'
                )
            }
            finally {
                Enter-PortableWriterLock -Paths $lockTargets
            }
            if ($expanded.exitCode -ne 0) {
                throw "Portable federation expansion failed: $($expanded.output -join "`n")"
            }
            $publishedMemberRoot = $true
            $stageTeam = Join-Path $targetRoot 'team.md'
            Write-PortablePackProjectionAndDecision -RepoRoot $RepoRoot -MemberRoot $targetRoot -Projection $projection
            Add-PortableConnectorBindingTable -TeamPath $stageTeam -Roster $projection -ForceOriginal:($remainingUnresolved.Count -gt 0)
            [IO.File]::WriteAllText((Join-Path $targetRoot 'routing.md'),
                (ConvertTo-PortableTeamRouteText -Roster $projection), [Text.UTF8Encoding]::new($false))
            $memberBrief = Invoke-PortableHelper -Name 'Get-SquadDispatchBrief.ps1' -Arguments @(
                '-RepoRoot', $RepoRoot, '-SquadRoot', $targetRoot, '-AsJson', '-CheckLedger'
            )
            if ($memberBrief.exitCode -ne 0 -or ($memberBrief.output -join "`n") -notmatch '"status":"ok"') {
                throw "Expanded member failed live state validation: $($memberBrief.output -join "`n")"
            }
            $memberLedger = Invoke-PortableHelper -Name 'Measure-SquadLedger.ps1' -Arguments @(
                '-SquadRoot', $targetRoot, '-Check', '-ExpectedHistoryCounts', 'Squad Scribe=1'
            )
            if ($memberLedger.exitCode -ne 0 -or ($memberLedger.output -join "`n") -notmatch 'Measure-SquadLedger -Check: PASS') {
                throw "Expanded member failed live ledger validation: $($memberLedger.output -join "`n")"
            }
            if ($stageRoot -and (Test-Path -LiteralPath $stageRoot)) {
                Remove-Item -LiteralPath $stageRoot -Recurse -Force
            }
            $rootDoctor = Assert-PortableDoctorResult -Result (Invoke-PortableHelper -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
                    '-RepoRoot', $RepoRoot, '-SquadRoot', $federationRoot, '-Scope', 'project-planning'
                ))
            $receiptPath = Join-Path $RepoRoot ([string]$plan.receiptPath)
            [IO.Directory]::CreateDirectory((Split-Path -Parent $receiptPath)) | Out-Null
            $receipt = [ordered]@{
                schemaVersion = 1
                status = 'imported'
                planIdentity = $plan.planIdentity
                exportId = $plan.exportId
                bundleSha256 = $plan.bundleSha256
                targetRoot = $targetRelative
                topology = 'member'
                selectedScope = $plan.kind
                importedFiles = @($plan.files | Where-Object status -in @('create', 'exact-match-reuse') | ForEach-Object targetPath)
                conflicts = @()
                skipped = @($plan.files | Where-Object status -eq 'exact-match-reuse' | ForEach-Object targetPath)
                migrations = @($plan.migrations)
                migratedFileHashes = $migratedFileHashes
                targetStateHashes = Get-PortableTargetStateHashTable -BaseRepoRoot $RepoRoot -RootPath $targetRoot -MemberRoots @($federationRoot)
                dependencyDisclosures = @($plan.dependencyDisclosures)
                pendingConnectionRefs = @($remainingUnresolved)
                connectionRefsActivated = ($effectiveBindingMap.Count -gt 0 -and $remainingUnresolved.Count -eq 0)
                modelRouting = $effectiveRouting
                validations = [ordered]@{
                    ledger = 'PASS'
                    federationExpansion = 'PASS'
                    doctor = if ($rootDoctor.status -eq 'healthy') { 'PASS' } else { 'STRUCTURAL-PASS-HOST-UNVERIFIED' }
                }
                importedAtUtc = [DateTimeOffset]::UtcNow.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'")
            }
            [IO.File]::WriteAllText($receiptPath, ($receipt | ConvertTo-Json -Depth 50), [Text.UTF8Encoding]::new($false))
            [ordered]@{
                status = 'imported'
                planIdentity = $plan.planIdentity
                exportId = $plan.exportId
                targetRoot = $targetRelative
                receiptPath = [string]$plan.receiptPath
                importedFileCount = @($plan.files | Where-Object status -eq 'create').Count
                federationExpansion = 'PASS'
                ledgerCheck = 'PASS'
                dispatchBrief = 'PASS'
            } | ConvertTo-Json -Depth 8 -Compress
            exit 0
        }
        catch {
            if ($publishedMemberRoot -and (Test-Path -LiteralPath $targetRoot)) {
                Remove-Item -LiteralPath $targetRoot -Recurse -Force
            }
            Restore-PortableFederationRootSnapshot -Root $federationRoot -Snapshot $rootSnapshot
            Clear-PortableCreatedPath -Files $createdFiles -Root $RepoRoot
            throw
        }
    }
    Test-PortableRootEmpty -Path $targetRoot
    if ($remainingUnresolved.Count -gt 0 -and -not $AllowPendingConnectionRefs) {
        throw 'Bundle has unresolved target connection references; supply AllowPendingConnectionRefs to import them inactive.'
    }
    $federationImport = [string]$plan.topology -eq 'federation'
    if (-not $federationImport -and @($plan.manifest.roster).Count -ne 1) {
        throw 'Standalone import requires exactly one exported Squad/member projection.'
    }
    if ($federationImport -and [string]$plan.kind -notin @('members', 'federation')) {
        throw 'Only selected-member or federation bundles can create a federation.'
    }

    $stageParent = Join-Path $RepoRoot '.copilot-tracking'
    if (-not (Test-Path -LiteralPath $stageParent -PathType Container)) {
        [IO.Directory]::CreateDirectory($stageParent) | Out-Null
    }
    Assert-SquadPortableNoReparseChain -Path $stageParent
    Test-PortableNoStaleTransactionDirectory -TrackingRoot $stageParent
    $stageRoot = Join-Path $stageParent ('.squad-import-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($stageRoot) | Out-Null
    $stageRepo = Join-Path $stageRoot 'repository'
    [IO.Directory]::CreateDirectory($stageRepo) | Out-Null
    $stageSquadRoot = Join-Path $stageRepo ([string]$plan.targetRoot)

    $stagedAssets = [Collections.Generic.List[object]]::new()
    foreach ($file in @($plan.files | Where-Object status -in @('create', 'exact-match-reuse'))) {
        $entry = $bundle.entries[[string]$file.sourcePath]
        $stageFile = Join-Path $stageRepo ([string]$file.targetPath -replace '/', [IO.Path]::DirectorySeparatorChar)
        $stageFileParent = Split-Path -Parent $stageFile
        [IO.Directory]::CreateDirectory($stageFileParent) | Out-Null
        Assert-SquadPortableNoReparseChain -Path $stageFile
        if ((Get-SquadPortableSha256 -Bytes ([byte[]]$entry.bytes)) -cne [string]$file.sha256) {
            throw "Staged imported file hash mismatch: $($file.targetPath)"
        }
        $stagedBytes = ConvertTo-PortableStagedFileByteArray -TargetPath ([string]$file.targetPath) `
            -RawBytes ([byte[]]$entry.bytes) -Manifest $plan.manifest -MigratedHashes $migratedFileHashes
        [IO.File]::WriteAllBytes($stageFile, $stagedBytes)
        if ([string]$file.status -eq 'create') {
            $stagedAssets.Add([ordered]@{ stage = $stageFile; target = Join-Path $RepoRoot ([string]$file.targetPath) })
        }
    }

    $effectiveRouting = 'member-preserved'
    $memberProjections = [Collections.Generic.List[object]]::new()
    if ($federationImport) {
        $members = [Collections.Generic.List[object]]::new()
        foreach ($projection in @($plan.manifest.roster)) {
            $memberName = [string]$projection.member
            if ($memberName -cnotmatch '^[a-z0-9][a-z0-9-]*$') { throw "Invalid imported member name: $memberName" }
            $sourceRouting = [string]$projection.modelRouting
            $memberRouting = if ($TargetModelRouting) { $TargetModelRouting }
            elseif ($sourceRouting -eq 'economy') { throw 'Economy consent is not portable; select -TargetModelRouting ranked, manual, or off.' }
            elseif ($sourceRouting -in @('off', 'ranked', 'manual')) { $sourceRouting }
            else { 'off' }
            $memberRoot = ".copilot-tracking/squad/members/$memberName"
            $registry = @($plan.manifest.federation.registryRows | Where-Object { [string]$_['Sub-squad'] -ceq $memberName })
            if ($registry.Count -gt 1) { throw "Duplicate federation registry member: $memberName" }
            $memberRoutes = @(
                foreach ($route in @($plan.manifest.federation.routeRows | Where-Object { [string]$_['Sub-squad'] -ceq $memberName })) {
                    [ordered]@{
                        pattern = [string]$route['Pattern / Domain']
                        parallelEligible = ([string]$route['Parallel-Eligible'] -ceq 'yes')
                    }
                }
            )
            if ($memberRoutes.Count -eq 0) {
                $memberRoutes = @([ordered]@{ pattern = $memberName; parallelEligible = $false })
            }
            $members.Add([ordered]@{
                    name = $memberName
                    profile = [string]$projection.profile
                    owner = if ($registry.Count) { [string]$registry[0].Owner } else { '' }
                    description = if ($registry.Count) { [string]$registry[0].Description } else { "Portable member $memberName" }
                    routes = $memberRoutes
                    initPayload = Get-PortableInitPayload -Projection $projection -SquadRoot $memberRoot `
                        -EffectiveRouting $memberRouting -PlanIdentity ([string]$plan.planIdentity) `
                        -Connections (ConvertTo-PortableConnectionsDocument -Projection $projection -Manifest $plan.manifest -Scope 'member' -EffectiveBindingMap $effectiveBindingMap)
                })
            $memberProjections.Add([ordered]@{ projection = $projection; root = $memberRoot; routing = $memberRouting })
        }
        $federationPayload = [ordered]@{
            schemaVersion = 2
            operation = 'fresh'
            runId = 'portable-import-' + $plan.planIdentity.Substring(7, 16)
            rootBaseline = [ordered]@{ kind = 'absent'; directories = @() }
            notify = [ordered]@{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = ''
            modelOverrides = [ordered]@{}
            members = @($members)
            generatedAt = [DateTimeOffset]::UtcNow.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'")
            orchestration = Get-PortableZeroUsage
        }
        $initPath = Join-Path $stageRoot 'federation-init.json'
        [IO.File]::WriteAllText($initPath, ($federationPayload | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
        $hash = (Get-FileHash -LiteralPath $initPath -Algorithm SHA256).Hash
        $initResult = Invoke-PortableHelper -Name 'Initialize-SquadFederation.ps1' -Arguments @(
            '-RepoRoot', $stageRepo, '-PayloadPath', $initPath, '-ExpectedPayloadSha256', $hash, '-Confirmed'
        )
        if ($initResult.exitCode -ne 0) {
            throw "Staged federation initialization failed: $($initResult.output -join "`n")"
        }
    }
    else {
        $projection = $plan.manifest.roster[0]
        $sourceRouting = [string]$projection.modelRouting
        $effectiveRouting = if ($TargetModelRouting) { $TargetModelRouting }
        elseif ($sourceRouting -eq 'economy') { throw 'Economy consent is not portable; select -TargetModelRouting ranked, manual, or off.' }
        elseif ($sourceRouting -in @('off', 'ranked', 'manual')) { $sourceRouting }
        else { 'off' }
        $initPayload = Get-PortableInitPayload -Projection $projection -SquadRoot ([string]$plan.targetRoot) `
            -EffectiveRouting $effectiveRouting -PlanIdentity ([string]$plan.planIdentity) `
            -Connections (ConvertTo-PortableConnectionsDocument -Projection $projection -Manifest $plan.manifest -Scope 'squad' -EffectiveBindingMap $effectiveBindingMap)
        $initPath = Join-Path $stageRoot 'init.json'
        [IO.File]::WriteAllText($initPath, ($initPayload | ConvertTo-Json -Depth 100), [Text.UTF8Encoding]::new($false))
        $initResult = Invoke-PortableHelper -Name 'Initialize-Squad.ps1' -Arguments @(
            '-RepoRoot', $stageRepo, '-AgentRepoRoot', $stageRepo, '-PayloadPath', $initPath, '-Direct'
        )
        if ($initResult.exitCode -ne 0) {
            throw "Staged Squad initialization failed: $($initResult.output -join "`n")"
        }
        $memberProjections.Add([ordered]@{ projection = $projection; root = [string]$plan.targetRoot; routing = $effectiveRouting })
    }
    foreach ($memberProjection in $memberProjections) {
        $projection = $memberProjection.projection
        $memberRoot = Join-Path $stageRepo ([string]$memberProjection.root)
        $stageTeam = Join-Path $memberRoot 'team.md'
        Write-PortablePackProjectionAndDecision -RepoRoot $RepoRoot -MemberRoot $memberRoot -Projection $projection
        Add-PortableConnectorBindingTable -TeamPath $stageTeam -Roster $projection -ForceOriginal:($remainingUnresolved.Count -gt 0)
        [IO.File]::WriteAllText((Join-Path $memberRoot 'routing.md'),
            (ConvertTo-PortableTeamRouteText -Roster $projection), [Text.UTF8Encoding]::new($false))
    }

    if (-not $federationImport) {
        $ledger = Invoke-PortableHelper -Name 'Measure-SquadLedger.ps1' -Arguments @(
            '-SquadRoot', $stageSquadRoot, '-Check', '-ExpectedHistoryCounts', 'Squad Scribe=1'
        )
        if ($ledger.exitCode -ne 0 -or ($ledger.output -join "`n") -notmatch 'Measure-SquadLedger -Check: PASS') {
            throw "Staged imported ledger failed: $($ledger.output -join "`n")"
        }
    }
    foreach ($memberProjection in $memberProjections) {
        $memberRootPath = Join-Path $stageRepo ([string]$memberProjection.root)
        if ($memberRootPath -ceq $stageSquadRoot) { continue }
        $memberLedger = Invoke-PortableHelper -Name 'Measure-SquadLedger.ps1' -Arguments @(
            '-SquadRoot', $memberRootPath, '-Check', '-ExpectedHistoryCounts', 'Squad Scribe=1'
        )
        if ($memberLedger.exitCode -ne 0 -or ($memberLedger.output -join "`n") -notmatch 'Measure-SquadLedger -Check: PASS') {
            throw "Staged imported member ledger failed: $($memberLedger.output -join "`n")"
        }
    }
    $brief = Invoke-PortableHelper -Name 'Get-SquadDispatchBrief.ps1' -Arguments @(
        '-RepoRoot', $stageRepo, '-SquadRoot', $stageSquadRoot, '-AsJson', '-CheckLedger'
    )
    if ($brief.exitCode -ne 0 -or ($brief.output -join "`n") -notmatch '"status":"ok"') {
        throw "Staged imported Squad state is invalid: $($brief.output -join "`n")"
    }
    $stageDoctor = Assert-PortableDoctorResult -Result (Invoke-PortableHelper -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $stageRepo, '-SquadRoot', $stageSquadRoot, '-Scope', 'project-planning'
        ))
    $stagedMemberRootPaths = @($memberProjections | ForEach-Object { Join-Path $stageRepo ([string]$_.root) })
    $receiptRelative = [string]$plan.receiptPath
    $receiptPath = Join-Path $stageRepo $receiptRelative
    [IO.Directory]::CreateDirectory((Split-Path -Parent $receiptPath)) | Out-Null
    $receipt = [ordered]@{
        schemaVersion = 1
        status = 'imported'
        planIdentity = $plan.planIdentity
        exportId = $plan.exportId
        bundleSha256 = $plan.bundleSha256
        targetRoot = $targetRelative
        topology = $plan.topology
        selectedScope = $plan.kind
        importedFiles = @($plan.files | Where-Object status -in @('create', 'exact-match-reuse') | ForEach-Object targetPath)
        conflicts = @()
        skipped = @($plan.files | Where-Object status -eq 'exact-match-reuse' | ForEach-Object targetPath)
        migrations = @($plan.migrations)
        migratedFileHashes = $migratedFileHashes
        targetStateHashes = Get-PortableTargetStateHashTable -BaseRepoRoot $stageRepo -RootPath $stageSquadRoot -MemberRoots $stagedMemberRootPaths
        dependencyDisclosures = @($plan.dependencyDisclosures)
        pendingConnectionRefs = @($remainingUnresolved)
        connectionRefsActivated = ($effectiveBindingMap.Count -gt 0 -and $remainingUnresolved.Count -eq 0)
        modelRouting = $effectiveRouting
        validations = [ordered]@{
            ledger = 'PASS'
            dispatchBrief = 'PASS'
            doctor = if ($stageDoctor.status -eq 'healthy') { 'PASS' } else { 'STRUCTURAL-PASS-HOST-UNVERIFIED' }
        }
        importedAtUtc = [DateTimeOffset]::UtcNow.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'")
    }
    [IO.File]::WriteAllText($receiptPath, ($receipt | ConvertTo-Json -Depth 50), [Text.UTF8Encoding]::new($false))

    $targetParent = Split-Path -Parent $targetRoot
    [IO.Directory]::CreateDirectory($targetParent) | Out-Null
    Assert-SquadPortableNoReparseChain -Path $targetParent
    Test-PortableRootEmpty -Path $targetRoot
    $hadEmptyTargetRoot = Test-Path -LiteralPath $targetRoot -PathType Container
    $publishedTargetRoot = $false
    try {
        foreach ($asset in $stagedAssets) {
            $actual = [string]$asset.target
            [IO.Directory]::CreateDirectory((Split-Path -Parent $actual)) | Out-Null
            Assert-SquadPortableNoReparseChain -Path $actual
            if (Test-Path -LiteralPath $actual) { throw "Target appeared after planning: $actual" }
            [IO.File]::Move([string]$asset.stage, $actual)
            $createdFiles.Add($actual)
        }
        if (Test-Path -LiteralPath $targetRoot) {
            $empty = Get-Item -LiteralPath $targetRoot -Force
            if (@(Get-ChildItem -LiteralPath $empty.FullName -Force).Count) { throw 'Target root changed before publication.' }
            [IO.Directory]::Delete($empty.FullName, $false)
        }
        [IO.Directory]::Move($stageSquadRoot, $targetRoot)
        $publishedTargetRoot = $true
        $liveBrief = Invoke-PortableHelper -Name 'Get-SquadDispatchBrief.ps1' -Arguments @(
            '-RepoRoot', $RepoRoot, '-SquadRoot', $targetRoot, '-AsJson', '-CheckLedger'
        )
        if ($liveBrief.exitCode -ne 0 -or ($liveBrief.output -join "`n") -notmatch '"status":"ok"') {
            throw "Published imported Squad state failed live validation: $($liveBrief.output -join "`n")"
        }
        if ($stageRoot -and (Test-Path -LiteralPath $stageRoot)) {
            Remove-Item -LiteralPath $stageRoot -Recurse -Force
        }
        $null = Assert-PortableDoctorResult -Result (Invoke-PortableHelper -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
                '-RepoRoot', $RepoRoot, '-SquadRoot', $targetRoot, '-Scope', 'project-planning'
            ))
        foreach ($memberProjection in $memberProjections) {
            $liveMemberRoot = Join-Path $RepoRoot ([string]$memberProjection.root)
            if ($liveMemberRoot -ceq $targetRoot) {
                $liveMemberCheck = Invoke-PortableHelper -Name 'Measure-SquadLedger.ps1' -Arguments @(
                    '-SquadRoot', $liveMemberRoot, '-Check', '-ExpectedHistoryCounts', 'Squad Scribe=1'
                )
            }
            elseif ($federationImport) {
                $liveMemberCheck = Invoke-PortableHelper -Name 'Measure-SquadLedger.ps1' -Arguments @(
                    '-SquadRoot', $liveMemberRoot, '-Check', '-ExpectedHistoryCounts', 'Squad Scribe=1'
                )
            }
            else { continue }
            if ($liveMemberCheck.exitCode -ne 0 -or ($liveMemberCheck.output -join "`n") -notmatch 'Measure-SquadLedger -Check: PASS') {
                throw "Published imported member ledger failed live validation: $($liveMemberCheck.output -join "`n")"
            }
        }
    }
    catch {
        Clear-PortableCreatedPath -Files $createdFiles -Root $RepoRoot
        if ($publishedTargetRoot -and (Test-Path -LiteralPath $targetRoot)) {
            Remove-Item -LiteralPath $targetRoot -Recurse -Force
        }
        if ($hadEmptyTargetRoot -and -not (Test-Path -LiteralPath $targetRoot)) {
            [IO.Directory]::CreateDirectory($targetRoot) | Out-Null
        }
        throw
    }
    $stageSquadRoot = $null
    [ordered]@{
        status = 'imported'
        planIdentity = $plan.planIdentity
        exportId = $plan.exportId
        targetRoot = $targetRelative
        receiptPath = [string]$plan.receiptPath
        importedFileCount = @($plan.files | Where-Object status -eq 'create').Count
        reusedFileCount = @($plan.files | Where-Object status -eq 'exact-match-reuse').Count
        pendingConnectionRefs = $remainingUnresolved.Count
        ledgerCheck = 'PASS'
        dispatchBrief = 'PASS'
    } | ConvertTo-Json -Depth 8 -Compress
}
catch {
    [Console]::Error.WriteLine("Import-SquadBundle: $($_.Exception.Message)")
    exit 1
}
finally {
    Exit-PortableWriterLock
    if ($stageRoot -and (Test-Path -LiteralPath $stageRoot)) {
        Remove-Item -LiteralPath $stageRoot -Recurse -Force
    }
}
