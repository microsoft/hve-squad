#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Validates a portable Squad bundle and previews target mappings and conflicts.
.DESCRIPTION
    AI cost: none. Performs non-executing bundle inspection, maps repository-owned
    assets, identifies exact-match reuse and conflict blockers, isolates target-only
    connection inputs, and seals a plan for Import-SquadBundle.ps1. This command
    writes no squad or repository state.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BundlePath,
    [string]$RepoRoot = (Get-Location).ProviderPath,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [ValidateSet('auto', 'standalone', 'member', 'federation')]
    [string]$Topology = 'auto',
    [string]$MemberName,
    [hashtable]$ConnectionBindingMap = @{},
    [string]$PlanPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadCoordinator.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadPortability.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force

function Get-ImportNoOpReceiptPath {
    param([string]$Root, [string]$ExportId)
    $token = $ExportId.Substring('sha256:'.Length, 24)
    Join-Path $Root 'imports' "$token.json"
}

function Assert-NoPrivateLearningBundleEntry {
    param([Parameter(Mandatory)][string]$Path)
    # Inspect central-directory names without opening any private entry stream.
    Add-Type -AssemblyName System.IO.Compression
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $archive.Entries) {
            if (($entry.FullName -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-candidates|learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$') {
                throw 'Portable bundle contains private learning state.'
            }
        }
    } finally { $archive.Dispose() }
}

try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    if (($BundlePath -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-candidates|learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$' -or
        ($PlanPath -and ($PlanPath -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-candidates|learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$')) {
        throw 'Portable import excludes private learning state.'
    }
    $BundlePath = [IO.Path]::GetFullPath($BundlePath)
    Assert-NoPrivateLearningBundleEntry -Path $BundlePath
    $bundle = Read-SquadPortableBundle -BundlePath $BundlePath
    $manifest = $bundle.manifest
    $targetRootText = $SquadRoot
    if ($Topology -eq 'auto') {
        $Topology = if ([string]$manifest.kind -eq 'federation') { 'federation' }
        elseif ([string]$manifest.kind -eq 'members' -and @($manifest.selectedMembers).Count -gt 1) { 'federation' }
        else { 'standalone' }
    }
    if ($Topology -eq 'member') {
        if ([string]::IsNullOrWhiteSpace($MemberName) -or $MemberName -cnotmatch '^[a-z0-9][a-z0-9-]*$') {
            throw 'Member topology requires a lower-kebab MemberName.'
        }
        $targetRootText = (Join-Path $SquadRoot 'members' $MemberName)
    }
    if ($Topology -eq 'standalone' -and [string]$manifest.kind -in @('members', 'federation') -and
        @($manifest.selectedMembers).Count -gt 1) {
        throw 'A multi-member bundle cannot map to one standalone squad.'
    }
    if ($Topology -eq 'federation' -and [string]$manifest.kind -in @('connector', 'squad')) {
        throw 'Connector and squad bundles cannot be mapped as a federation.'
    }
    $targetRoot = [IO.Path]::GetFullPath($targetRootText, $RepoRoot)
    Assert-SquadPortableNoReparseChain -Path $targetRoot
    $targetRelative = ([IO.Path]::GetRelativePath($RepoRoot, $targetRoot) -replace '\\', '/')
    if ($targetRelative -cne '.copilot-tracking/squad' -and
        $targetRelative -cnotmatch '^\.copilot-tracking/squad/members/[a-z0-9][a-z0-9-]*$') {
        throw 'Import target must be the Squad root or one registered member root.'
    }

    $kind = [string]$manifest.kind
    $identity = [ordered]@{
        exportId = $manifest.exportId
        kind = $kind
        topology = $Topology
        targetRoot = $targetRelative
        memberName = $MemberName
    }
    $planIdentity = 'sha256:' + (Get-SquadPortableSha256 -Bytes (ConvertTo-SquadPortableJsonByteArray -Value $identity))
    $receiptPath = Get-ImportNoOpReceiptPath -Root $targetRoot -ExportId $manifest.exportId
    $existingReceipt = $null
    if (Test-Path -LiteralPath $receiptPath -PathType Leaf) {
        $receiptBytes = [IO.File]::ReadAllBytes($receiptPath)
        $parsedReceipt = ConvertFrom-SquadPortableJson -Bytes $receiptBytes -Label $receiptPath
        if ([string]$parsedReceipt.planIdentity -ceq $planIdentity -and [string]$parsedReceipt.status -ceq 'imported') {
            $existingReceipt = $parsedReceipt
        }
    }

    $files = [Collections.Generic.List[object]]::new()
    $conflicts = [Collections.Generic.List[object]]::new()
    foreach ($record in $manifest.inventory) {
        $sourcePath = [string]$record.path
        $targetPath = $sourcePath
        $null = Assert-SquadPortablePath -Path $targetPath
        $target = [IO.Path]::GetFullPath($targetPath, $RepoRoot)
        Assert-SquadPortableNoReparseChain -Path $target
        $entry = $bundle.entries[$sourcePath]
        $status = 'create'
        if (Test-Path -LiteralPath $target -PathType Leaf) {
            $existing = [IO.File]::ReadAllBytes($target)
            $existingSha = Get-SquadPortableSha256 -Bytes $existing
            $migratedSha = if ($null -ne $existingReceipt -and $existingReceipt.Contains('migratedFileHashes') -and
                $existingReceipt.migratedFileHashes -is [Collections.IDictionary] -and
                $existingReceipt.migratedFileHashes.Contains($targetPath)) {
                [string]$existingReceipt.migratedFileHashes[$targetPath]
            }
            else { '' }
            $status = if ($existingSha -ceq $entry.sha256 -or ($migratedSha -and $existingSha -ceq $migratedSha)) {
                'exact-match-reuse'
            }
            else {
                $conflicts.Add([ordered]@{
                        kind = 'file'
                        path = $targetPath
                        expectedSha256 = $entry.sha256
                        actualSha256 = $existingSha
                        resolution = 'operator-choice-required'
                    })
                'blocked'
            }
        }
        elseif (Test-Path -LiteralPath $target) {
            $conflicts.Add([ordered]@{
                    kind = 'file-type'
                    path = $targetPath
                    resolution = 'operator-choice-required'
                })
            $status = 'blocked'
        }
        $files.Add([ordered]@{
                sourcePath = $sourcePath
                targetPath = $targetPath
                bytes = $entry.length
                sha256 = $entry.sha256
                destinationRole = [string]$record.destinationRole
                status = $status
            })
    }

    $targetInitialized = (Test-Path -LiteralPath (Join-Path $targetRoot 'team.md') -PathType Leaf) -or
    (Test-Path -LiteralPath (Join-Path $targetRoot 'federation.md') -PathType Leaf)
    if ($kind -eq 'connector' -and -not $targetInitialized) {
        $conflicts.Add([ordered]@{
                kind = 'binding-target'
                path = $targetRelative
                resolution = 'initialize-or-select-a-target-squad'
            })
    }
    if ($kind -ne 'connector' -and $targetInitialized) {
        $conflicts.Add([ordered]@{
                kind = 'initialized-root'
                path = $targetRelative
                resolution = 'exact-import-no-op-or-explicit-additive-preview-required'
            })
    }
    $configuredFederationRoot = [IO.Path]::GetFullPath($SquadRoot, $RepoRoot)
    if ($Topology -eq 'member' -and -not (Test-Path -LiteralPath (Join-Path $configuredFederationRoot 'federation.md') -PathType Leaf)) {
        $conflicts.Add([ordered]@{
                kind = 'federation-target'
                path = '.copilot-tracking/squad/federation.md'
                resolution = 'initialize-or-select-an-existing-federation'
            })
    }
    elseif ($Topology -eq 'member') {
        $existingRoutes = @(Read-SquadTables (Join-Path $configuredFederationRoot 'meta-routing.md') |
                Where-Object { 'Pattern / Domain' -in $_.Header -and 'Sub-squad' -in $_.Header } |
                ForEach-Object { $_.Rows })
        foreach ($sourceMember in @($manifest.selectedMembers)) {
            foreach ($route in @($manifest.federation.routeRows | Where-Object {
                        [string]$_['Sub-squad'] -ceq [string]$sourceMember
                    })) {
                $pattern = [string]$route['Pattern / Domain']
                if ($pattern -ceq [string]$sourceMember) { $pattern = $MemberName }
                if (@($existingRoutes | Where-Object { [string]$_['Pattern / Domain'] -ceq $pattern }).Count) {
                    $conflicts.Add([ordered]@{
                            kind = 'meta-route'
                            path = $pattern
                            resolution = 'choose-a-disjoint-target-route-or-abort'
                        })
                }
            }
        }
    }

    $bindingIdMemberCounts = @{}
    foreach ($proj in @($manifest.roster)) {
        if (-not $proj.Contains('connectionBindingRefs')) { continue }
        foreach ($cRef in @($proj.connectionBindingRefs)) {
            $bId = [string]$cRef.bindingId
            if ([string]::IsNullOrWhiteSpace($bId)) { continue }
            $bindingIdMemberCounts[$bId] = if ($bindingIdMemberCounts.ContainsKey($bId)) { [int]$bindingIdMemberCounts[$bId] + 1 } else { 1 }
        }
    }

    $unresolved = [Collections.Generic.List[object]]::new()
    $validatedBindingMap = [ordered]@{}
    foreach ($mapKey in @($ConnectionBindingMap.Keys | Sort-Object)) {
        $rawKey = [string]$mapKey
        $candidateBinding = $ConnectionBindingMap[$mapKey]
        if ($candidateBinding -isnot [Collections.IDictionary]) {
            throw "ConnectionBindingMap['$rawKey'] must be a binding object."
        }
        $qualifiedMember = ''
        $effectiveBindId = $rawKey
        if ($rawKey -match '^(?:member:)?(?<member>[a-z0-9][a-z0-9-]*)[/:](?<bindId>[a-z0-9][a-z0-9-]*)$') {
            $qualifiedMember = [string]$Matches['member']
            $effectiveBindId = [string]$Matches['bindId']
        }
        elseif ($bindingIdMemberCounts.ContainsKey($rawKey) -and [int]$bindingIdMemberCounts[$rawKey] -gt 1) {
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
        $syntheticDoc = [ordered]@{
            schemaVersion = '1.0'
            scope         = if ($Topology -eq 'member' -or $Topology -eq 'federation' -or $qualifiedMember) { 'member' } else { 'squad' }
            bindings      = @($candidateCopy)
        }
        $syntheticCheck = Test-SquadConnectionBindingSchema -InputObject $syntheticDoc -ExpectedScope $syntheticDoc.scope
        if ($syntheticCheck.status -cne 'ok') {
            throw "ConnectionBindingMap['$rawKey'] failed validation ($($syntheticCheck.reasonCode)): $($syntheticCheck.errors -join '; ')"
        }
        $normalizedKey = if ($qualifiedMember) { "$qualifiedMember/$effectiveBindId" } else { $effectiveBindId }
        $validatedBindingMap[$normalizedKey] = $syntheticCheck.document['bindings'][0]
    }
    foreach ($connector in @($manifest.connectors)) {
        foreach ($reference in @($connector.connectionBindingRefs)) {
            $refId = [string]$reference
            if ($validatedBindingMap.Contains($refId)) { continue }
            $connectorMembers = @($connector.members | ForEach-Object { [string]$_ } | Where-Object { $_ })
            $memberScopedResolved = $connectorMembers.Count -gt 0 -and @(
                $connectorMembers | Where-Object { -not $validatedBindingMap.Contains("$_/$refId") }
            ).Count -eq 0
            if ($memberScopedResolved) { continue }
            $unresolved.Add([ordered]@{
                    connectorId = [string]$connector.connectorId
                    bindingReference = $refId
                    status = 'target-specific-pending-298'
                })
        }
    }
    $multiMemberRoster = @($manifest.roster).Count -gt 1
    foreach ($projection in @($manifest.roster)) {
        if (-not $projection.Contains('connectionBindingRefs')) { continue }
        $projMember = [string]$projection.member
        foreach ($connRef in @($projection.connectionBindingRefs)) {
            $refId = [string]$connRef.bindingId
            $qualifiedRef = if ($projMember) { "$projMember/$refId" } else { $refId }
            $requiresQualification = ($bindingIdMemberCounts.ContainsKey($refId) -and [int]$bindingIdMemberCounts[$refId] -gt 1) -or ($multiMemberRoster -and -not [string]::IsNullOrWhiteSpace($projMember))
            $resolvedKey = ''
            if ($projMember -and $validatedBindingMap.Contains($qualifiedRef)) {
                $resolvedKey = $qualifiedRef
            }
            elseif (-not ($bindingIdMemberCounts.ContainsKey($refId) -and [int]$bindingIdMemberCounts[$refId] -gt 1) -and $validatedBindingMap.Contains($refId)) {
                $resolvedKey = $refId
            }
            if ($resolvedKey) {
                $mapped = $validatedBindingMap[$resolvedKey]
                if ([string]$mapped['provider'] -cne [string]$connRef.provider) {
                    throw "ConnectionBindingMap['$resolvedKey'] provider '$($mapped['provider'])' does not match exported provider '$($connRef.provider)'."
                }
                continue
            }
            $unresolved.Add([ordered]@{
                    connectorId = if ($projMember) { "member:$projMember" } else { 'squad' }
                    bindingReference = if ($requiresQualification) { $qualifiedRef } else { $refId }
                    status = 'target-specific-pending-298'
                })
        }
    }
    $noOp = $false
    $receiptMatchedPlan = $false
    if ($null -ne $existingReceipt) {
        $receipt = $existingReceipt
        $receiptMatchedPlan = $true
        $stateMatch = $true
        if (@($files | Where-Object { [string]$_.status -cne 'exact-match-reuse' }).Count -gt 0) {
            $stateMatch = $false
        }
        if ($receipt.Contains('targetStateHashes') -and $receipt.targetStateHashes -is [Collections.IDictionary] -and $receipt.targetStateHashes.Count -gt 0) {
            foreach ($relStatePath in @($receipt.targetStateHashes.Keys)) {
                $expectedStateSha = [string]$receipt.targetStateHashes[$relStatePath]
                $fullStatePath = [IO.Path]::GetFullPath(($relStatePath -replace '/', [IO.Path]::DirectorySeparatorChar), $RepoRoot)
                Assert-SquadPortableNoReparseChain -Path $fullStatePath
                if (-not (Test-Path -LiteralPath $fullStatePath -PathType Leaf)) {
                    $stateMatch = $false
                    $conflicts.Add([ordered]@{
                            kind           = 'target-state-drift'
                            path           = [string]$relStatePath
                            expectedSha256 = $expectedStateSha
                            actualSha256   = ''
                            resolution     = 'operator-choice-required'
                        })
                    continue
                }
                $actualStateSha = Get-SquadPortableSha256 -Bytes ([IO.File]::ReadAllBytes($fullStatePath))
                if ($actualStateSha -cne $expectedStateSha) {
                    $stateMatch = $false
                    $conflicts.Add([ordered]@{
                            kind           = 'target-state-drift'
                            path           = [string]$relStatePath
                            expectedSha256 = $expectedStateSha
                            actualSha256   = $actualStateSha
                            resolution     = 'operator-choice-required'
                        })
                }
            }
        }
        else {
            $markerFile = if ($Topology -eq 'federation') { Join-Path $targetRoot 'federation.md' } else { Join-Path $targetRoot 'team.md' }
            if (-not (Test-Path -LiteralPath $markerFile -PathType Leaf)) {
                $stateMatch = $false
            }
        }
        $blockingConflicts = @($conflicts | Where-Object {
                $_.kind -notin @('initialized-root', 'meta-route') -and
                -not ($_.kind -eq 'file' -and $_.resolution -eq 'exact-match-reuse')
            })
        if ($stateMatch -and $blockingConflicts.Count -eq 0) {
            $noOp = $true
        }
    }
    $blocked = $receiptMatchedPlan -or (@($conflicts | Where-Object { $_.kind -ne 'file' -or $_.resolution -ne 'exact-match-reuse' }).Count -gt 0)
    if ($noOp) { $blocked = $false }
    $migrations = [Collections.Generic.List[object]]::new()
    $migrationChecks = [Collections.Generic.List[hashtable]]::new()
    $migrationChecks.Add(@{ surface = 'squad'; from = [string]$manifest.schemaVersions.squad; to = '1.4' })
    $migrationChecks.Add(@{ surface = 'federation'; from = [string]$manifest.schemaVersions.federation; to = '1.3' })
    if ($manifest.schemaVersions.Contains('connector') -and [string]$manifest.schemaVersions.connector) {
        $migrationChecks.Add(@{ surface = 'connector'; from = [string]$manifest.schemaVersions.connector; to = '1.1' })
    }
    foreach ($connectorItem in @($manifest.connectors)) {
        $connVer = [string]$connectorItem.manifestSchemaVersion
        if ($connVer -and -not @($migrationChecks | Where-Object { $_.surface -eq 'connector' -and $_.from -eq $connVer }).Count) {
            $migrationChecks.Add(@{ surface = 'connector'; from = $connVer; to = '1.1' })
        }
    }
    foreach ($migration in $migrationChecks) {
        if ($migration.from -cne $migration.to) {
            $supported = switch ($migration.surface) {
                'squad' { $migration.from -in @('1.0', '1.1', '1.2', '1.3') }
                'federation' { $migration.from -in @('1.0', '1.1', '1.2') }
                'connector' { $migration.from -in @('1.0') }
                default { $false }
            }
            if (-not $supported) {
                $conflicts.Add([ordered]@{
                        kind = 'migration'
                        path = $migration.surface
                        resolution = "unsupported-$($migration.from)-to-$($migration.to)"
                    })
                $blocked = $true
                $noOp = $false
            }
            else {
                $migrations.Add([ordered]@{
                        surface = $migration.surface
                        from = $migration.from
                        to = $migration.to
                        strategy = 'staged-effective-projection-through-current-initializer'
                        approved = $true
                    })
            }
        }
    }
    $plan = [ordered]@{
        schemaVersion = 1
        status = if ($noOp) { 'no-op' } elseif ($blocked) { 'blocked' } else { 'preview' }
        planIdentity = $planIdentity
        bundlePath = $BundlePath
        bundleSha256 = (Get-FileHash -LiteralPath $BundlePath -Algorithm SHA256).Hash.ToLowerInvariant()
        exportId = $manifest.exportId
        kind = $kind
        topology = $Topology
        targetRoot = $targetRelative
        targetMemberName = $MemberName
        manifest = $manifest
        files = @($files)
        conflicts = @($conflicts)
        unresolvedTargetInputs = @($unresolved)
        dependencyDisclosures = @($manifest.dependencies)
        migrations = @($migrations)
        receiptPath = ([IO.Path]::GetRelativePath($RepoRoot, $receiptPath) -replace '\\', '/')
    }
    if ($validatedBindingMap.Count -gt 0) {
        $plan['connectionBindingMap'] = $validatedBindingMap
    }
    if ($PlanPath) {
        $stateRoot = Join-Path $RepoRoot '.copilot-tracking/squad'
        $destination = Write-SquadTransportJson -Path ([IO.Path]::GetFullPath($PlanPath)) -SquadRoot $stateRoot -Value $plan
        [ordered]@{
            status = $plan.status
            planPath = $destination
            planSha256 = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant()
            planIdentity = $planIdentity
            conflictCount = @($plan.conflicts).Count
            conflicts = @($plan.conflicts)
            unresolvedTargetInputCount = @($plan.unresolvedTargetInputs).Count
            fileCount = @($plan.files).Count
        } | ConvertTo-Json -Depth 8 -Compress
    }
    else {
        $plan | ConvertTo-Json -Depth 100
    }
}
catch {
    [Console]::Error.WriteLine("Get-SquadImportPlan: $($_.Exception.Message)")
    exit 1
}
