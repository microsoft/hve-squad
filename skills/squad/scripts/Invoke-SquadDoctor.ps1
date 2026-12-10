#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Checks Squad locally and applies only confirmed, allowlisted repairs.
.DESCRIPTION
    AI cost: none. Default is read-only. Host inventory is supplied as a JSON
    array; files on disk are not proof of dispatchability. Exit 0: healthy or
    fully repaired; 2: unresolved findings; 1: execution failure.
    Rates repairs use the existing seeder under the shared handoff lock, with a
    content-addressed backup. No network, installation, or arbitrary commands.
#>
[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'PreviewMigration',
    Justification = 'Read inside Invoke-DoctorTemplateMigration helper.')]
param(
    [string]$RepoRoot = (Get-Location).Path,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [string]$InventoryPath,
    [string]$BundlePath,
    [ValidateSet('all', 'security', 'rai', 'privacy', 'accessibility', 'project-planning', 'design-thinking')]
    [string]$Scope = 'all',
    [ValidateSet('rates', 'template-migration')]
    [string[]]$Repair = @(),
    [switch]$PreviewMigration,
    [switch]$Confirmed
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$findings = [Collections.Generic.List[object]]::new()
$repairs = [Collections.Generic.List[object]]::new()
$migrations = [Collections.Generic.List[object]]::new()
$receipt = [ordered]@{
    schemaVersion = 1; status = 'error'; repoRoot = $RepoRoot
    squadRoot = $SquadRoot; scope = $Scope; findings = $findings; repairs = $repairs; migrations = $migrations
}

function Add-DoctorFinding {
    param([string]$Id, [string]$Status, [string]$Path, [string]$Detail, [string]$RepairId = '')
    $findings.Add([ordered]@{ id = $Id; status = $Status; path = $Path; detail = $Detail; repairId = $RepairId })
}

function Invoke-DoctorRateRepair {
    param([string]$Root)
    $target = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'consumption-rates.md') -AllowMissing
    $arguments = @('-SquadRoot', $Root)
    $check = Invoke-SquadLocalScript -Name 'Initialize-SquadConsumptionRates.ps1' -Arguments ($arguments + '-Check')
    if ($check.exitCode -eq 0) {
        Add-DoctorFinding 'rates' 'pass' $target $check.stdout
        return
    }
    if ('rates' -notin $Repair) {
        Add-DoctorFinding 'rates' 'fail' $target ($check.stdout + $check.stderr) 'rates'
        return
    }

    $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes($Root.ToLowerInvariant()))).Substring(0, 16)
    $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"
    $lock = $null
    try {
        try {
            $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        }
        catch [IO.IOException] {
            Add-DoctorFinding 'rates' 'fail' $target "Writer lock unavailable; stop writers and retry: $($_.Exception.Message)" 'rates'
            return
        }
        $target = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $target -AllowMissing
        $check = Invoke-SquadLocalScript -Name 'Initialize-SquadConsumptionRates.ps1' -Arguments ($arguments + '-Check')
        if ($check.exitCode -eq 0) {
            Add-DoctorFinding 'rates' 'pass' $target 'Already repaired by another writer.'
            return
        }
        $backup = ''
        if (Test-Path -LiteralPath $target -PathType Leaf) {
            $hash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
            $backup = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root "consumption-rates.doctor-$hash.bak") -AllowMissing
            if (Test-Path -LiteralPath $backup) {
                if ((Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash.ToLowerInvariant() -ne $hash) {
                    throw "Doctor backup collision: $backup"
                }
            }
            else { [IO.File]::Copy($target, $backup, $false) }
        }
        $result = Invoke-SquadLocalScript -Name 'Initialize-SquadConsumptionRates.ps1' -Arguments $arguments
        $repairReceipt = [ordered]@{
            id = 'rates'; path = $target; backup = $backup; status = 'failed'
            detail = ($result.stdout + $result.stderr)
        }
        $repairs.Add($repairReceipt)
        if ($result.exitCode -ne 0) {
            Add-DoctorFinding 'rates' 'fail' $target $repairReceipt.detail 'rates'
            return
        }
        $verify = Invoke-SquadLocalScript -Name 'Initialize-SquadConsumptionRates.ps1' -Arguments ($arguments + '-Check')
        if ($verify.exitCode -ne 0) {
            Add-DoctorFinding 'rates' 'fail' $target ($verify.stdout + $verify.stderr) 'rates'
            return
        }
        $repairReceipt.status = 'repaired'
        Add-DoctorFinding 'rates' 'pass' $target $verify.stdout
    }
    finally { if ($lock) { $lock.Dispose() } }
}

function Invoke-DoctorTemplateMigration {
    param([string]$Root, [bool]$IsFederation)
    $statePath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'state.json') -AllowMissing
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $stateObj = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($statePath)) -AsHashtable
        $schema = [string]$stateObj['schemaVersion']
        $targetSchema = if ($IsFederation) { '1.3' } else { '1.4' }
        $supportedLegacy = if ($IsFederation) { @('1.0', '1.1', '1.2') } else { @('1.0', '1.1', '1.2', '1.3') }
        $surfaceName = if ($IsFederation) { 'federation-state' } else { 'squad-state' }
        if ($schema -ceq $targetSchema) {
            if ($PreviewMigration) {
                Add-DoctorFinding 'template-migration' 'pass' $statePath "state.json schemaVersion $schema is already current."
            }
        }
        elseif ($schema -notin $supportedLegacy) {
            Add-DoctorFinding 'template-migration' 'fail' $statePath "Unsupported state.json schemaVersion '$schema' for target $targetSchema."
        }
        else {
            $migrations.Add([ordered]@{
                    migrationId   = "$surfaceName-$schema-to-$targetSchema"
                    surface       = $surfaceName
                    path          = $statePath
                    fromVersion   = $schema
                    toVersion     = $targetSchema
                    status        = if ('template-migration' -in $Repair) { 'repaired' } else { 'preview' }
                })
            if ('template-migration' -notin $Repair) {
                $findingStatus = if ($PreviewMigration) { 'attention' } else { 'fail' }
                Add-DoctorFinding 'template-migration' $findingStatus $statePath "Preview: state.json schemaVersion $schema can be migrated to $targetSchema." 'template-migration'
            }
            else {
                $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                        [Text.Encoding]::UTF8.GetBytes($Root.ToLowerInvariant()))).Substring(0, 16)
                $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"
                $lock = $null
                try {
                    try {
                        $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                    }
                    catch [IO.IOException] {
                        Add-DoctorFinding 'template-migration' 'fail' $statePath "Writer lock unavailable; stop writers and retry: $($_.Exception.Message)" 'template-migration'
                        return
                    }
                    $hash = (Get-FileHash -LiteralPath $statePath -Algorithm SHA256).Hash.ToLowerInvariant()
                    $backup = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root "state.doctor-$hash.bak") -AllowMissing
                    if (-not (Test-Path -LiteralPath $backup)) {
                        [IO.File]::Copy($statePath, $backup, $false)
                    }
                    $stateObj['schemaVersion'] = $targetSchema
                    [IO.File]::WriteAllText($statePath, (($stateObj | ConvertTo-Json -Depth 20) + "`n"), [Text.UTF8Encoding]::new($false))
                    $repairs.Add([ordered]@{
                            id     = 'template-migration'
                            path   = $statePath
                            backup = $backup
                            status = 'repaired'
                            detail = "Upgraded state.json schemaVersion from $schema to $targetSchema."
                        })
                    Add-DoctorFinding 'template-migration' 'pass' $statePath "Upgraded state.json schemaVersion from $schema to $targetSchema."
                }
                finally { if ($lock) { $lock.Dispose() } }
            }
        }
    }

    foreach ($connRoot in @(
            (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path 'connectors' -AllowMissing),
            (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'connectors') -AllowMissing)
        )) {
        if (-not (Test-Path -LiteralPath $connRoot -PathType Container)) { continue }
        foreach ($connFile in @(Get-ChildItem -LiteralPath $connRoot -Filter '*.json' -File -Force | Where-Object { $_.Name -notlike '*.ownership.json' })) {
            $connObj = try { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($connFile.FullName)) -AsHashtable } catch { $null }
            if ($null -eq $connObj -or -not $connObj.Contains('connectorId')) { continue }
            $connSchema = [string]$connObj['schemaVersion']
            if ($connSchema -ceq '1.1') { continue }
            if ($connSchema -cne '1.0') {
                Add-DoctorFinding 'template-migration' 'fail' $connFile.FullName "Unsupported connector schemaVersion '$connSchema'."
                continue
            }
            $migrations.Add([ordered]@{
                    migrationId = 'connector-manifest-1.0-to-1.1'
                    surface     = 'connector-manifest'
                    path        = $connFile.FullName
                    fromVersion = '1.0'
                    toVersion   = '1.1'
                    status      = if ('template-migration' -in $Repair) { 'repaired' } else { 'preview' }
                })
            if ('template-migration' -notin $Repair) {
                $findingStatus = if ($PreviewMigration) { 'attention' } else { 'fail' }
                Add-DoctorFinding 'template-migration' $findingStatus $connFile.FullName 'Preview: connector manifest schemaVersion 1.0 can be migrated to 1.1.' 'template-migration'
            }
            else {
                $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                        [Text.Encoding]::UTF8.GetBytes($Root.ToLowerInvariant()))).Substring(0, 16)
                $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"
                $lock = $null
                try {
                    try {
                        $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                    }
                    catch [IO.IOException] {
                        Add-DoctorFinding 'template-migration' 'fail' $connFile.FullName "Writer lock unavailable; stop writers and retry: $($_.Exception.Message)" 'template-migration'
                        continue
                    }
                    $hash = (Get-FileHash -LiteralPath $connFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                    $backup = "$($connFile.FullName).doctor-$hash.bak"
                    if (-not (Test-Path -LiteralPath $backup)) {
                        [IO.File]::Copy($connFile.FullName, $backup, $false)
                    }
                    $connObj['schemaVersion'] = '1.1'
                    if (-not $connObj.Contains('endpointKind') -or [string]::IsNullOrWhiteSpace([string]$connObj['endpointKind'])) {
                        $connObj['endpointKind'] = 'agent'
                    }
                    [IO.File]::WriteAllText($connFile.FullName, (($connObj | ConvertTo-Json -Depth 20) + "`n"), [Text.UTF8Encoding]::new($false))
                    $repairs.Add([ordered]@{
                            id     = 'template-migration'
                            path   = $connFile.FullName
                            backup = $backup
                            status = 'repaired'
                            detail = 'Upgraded connector manifest schemaVersion from 1.0 to 1.1.'
                        })
                    Add-DoctorFinding 'template-migration' 'pass' $connFile.FullName 'Upgraded connector manifest schemaVersion from 1.0 to 1.1.'
                }
                finally { if ($lock) { $lock.Dispose() } }
            }
        }
    }
}

function Test-DoctorRoot {
    param([string]$Root)
    $Root = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $Root -AllowMissing
    $team = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'team.md') -AllowMissing
    $federation = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'federation.md') -AllowMissing
    $isFederation = Test-Path -LiteralPath $federation -PathType Leaf
    if (-not $isFederation -and -not (Test-Path -LiteralPath $team -PathType Leaf)) {
        if (-not (Test-Path -LiteralPath $Root) -or @(Get-ChildItem -LiteralPath $Root -Force).Count -eq 0) {
            Add-DoctorFinding 'state' 'pass' $Root 'No squad state; Init remains a separate user choice.'
        }
        else { Add-DoctorFinding 'state' 'fail' $Root 'Partial root without team.md or federation.md; explicit recovery required.' }
        return
    }
    $required = if ($isFederation) { @('meta-routing.md', 'state.json', 'decisions.md') }
    else { @('routing.md', 'state.json', 'decisions.md', 'consumption.md', 'history') }
    $complete = $true
    foreach ($name in $required) {
        $path = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root $name) -AllowMissing
        $type = if ($name -eq 'history') { 'Container' } else { 'Leaf' }
        if (-not (Test-Path -LiteralPath $path -PathType $type)) {
            Add-DoctorFinding 'state-file' 'fail' $path 'Required state missing; use the existing Init/Scribe recovery, not fabricated state.'
            $complete = $false
        }
    }
    Invoke-DoctorTemplateMigration -Root $Root -IsFederation $isFederation
    Invoke-DoctorRateRepair $Root
    if ($complete) {
        $brief = Invoke-SquadLocalScript -Name 'Get-SquadDispatchBrief.ps1' -Arguments @(
            '-RepoRoot', $RepoRoot, '-SquadRoot', $Root, '-AsJson', '-CheckLedger')
        if ($brief.exitCode -ne 0) {
            Add-DoctorFinding 'dispatch-brief' 'fail' $Root ($brief.stdout + $brief.stderr)
        }
        else {
            $data = ConvertFrom-Json -InputObject $brief.stdout -AsHashtable
            $blocked = $data.status -ne 'ok' -or
            ($data.ContainsKey('ledgerCheck') -and $data.ledgerCheck.status -ne 'PASS')
            Add-DoctorFinding 'dispatch-brief' $(if ($blocked) { 'fail' } else { 'pass' }) $Root $brief.stdout
        }
    }
    if ($isFederation) {
        $tables = @(Read-SquadTables $federation | Where-Object { 'Sub-squad' -in $_.Header -and 'Location' -in $_.Header })
        if ($tables.Count -ne 1) { throw 'Federation registry is missing or ambiguous.' }
        foreach ($row in $tables[0].Rows) {
            $location = $row['Location'].Trim('`').TrimEnd('/', '\')
            if ($location -notmatch '^members[/\\][a-z0-9]+(?:-[a-z0-9]+)*$') {
                throw "Unsafe federation member location: $location"
            }
            $member = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root $location)
            $memberTeam = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $member 'team.md') -AllowMissing
            if (-not (Test-Path -LiteralPath $memberTeam -PathType Leaf)) {
                Add-DoctorFinding 'member-state' 'fail' $member 'Registered member has no team.md.'
                continue
            }
            if (Test-Path -LiteralPath (Join-Path $member 'federation.md')) { throw 'Nested federation is not a squad member.' }
            Test-DoctorRoot $member
        }
    }
}

try {
    if ($Repair.Count -gt 0 -and -not $Confirmed) { throw 'Repair requires explicit -Confirmed approval; check mode writes nothing.' }
    Import-Module (Join-Path $PSScriptRoot 'SquadCoordinator.psm1') -Force -DisableNameChecking
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    if ($BundlePath) {
        Import-Module (Join-Path $PSScriptRoot 'SquadPortability.psm1') -Force -DisableNameChecking
        $bundle = Read-SquadPortableBundle -BundlePath ([IO.Path]::GetFullPath($BundlePath)
        )
        $receipt.repoRoot = $RepoRoot
        $receipt.squadRoot = ''
        Add-DoctorFinding 'portable-bundle' 'pass' $bundle.bundlePath (
            "Valid $($bundle.manifest.formatVersion) $($bundle.manifest.kind) bundle $($bundle.manifest.exportId) with $($bundle.inventoryCount) inventory entries."
        )
        $sourceSchemas = [Collections.Generic.List[object]]::new()
        $sourceSchemas.Add([pscustomobject]@{ Surface = 'squad'; Version = [string]$bundle.manifest.schemaVersions.squad; Current = '1.4'; Supported = @('1.0', '1.1', '1.2', '1.3', '1.4') })
        $sourceSchemas.Add([pscustomobject]@{ Surface = 'federation'; Version = [string]$bundle.manifest.schemaVersions.federation; Current = '1.3'; Supported = @('1.0', '1.1', '1.2', '1.3') })
        if ($bundle.manifest.schemaVersions.Contains('connector') -and [string]$bundle.manifest.schemaVersions.connector) {
            $sourceSchemas.Add([pscustomobject]@{ Surface = 'connector'; Version = [string]$bundle.manifest.schemaVersions.connector; Current = '1.1'; Supported = @('1.0', '1.1') })
        }
        foreach ($connItem in @($bundle.manifest.connectors)) {
            $connVer = [string]$connItem.manifestSchemaVersion
            if ($connVer -and -not @($sourceSchemas | Where-Object { $_.Surface -eq 'connector' -and $_.Version -eq $connVer }).Count) {
                $sourceSchemas.Add([pscustomobject]@{ Surface = 'connector'; Version = $connVer; Current = '1.1'; Supported = @('1.0', '1.1') })
            }
        }
        $unsupported = @($sourceSchemas | Where-Object { $_.Version -notin $_.Supported })
        if ($unsupported.Count) {
            Add-DoctorFinding 'portable-bundle-migration' 'fail' $bundle.bundlePath (
                "Unsupported source schema(s): $($unsupported | ForEach-Object { "$($_.Surface)=$($_.Version)" } | Join-String -Separator ', ')."
            )
            $receipt.status = 'attention'
            $receipt | ConvertTo-Json -Depth 12 -Compress
            exit 2
        }
        $needed = @($sourceSchemas | Where-Object { $_.Version -ne $_.Current })
        Add-DoctorFinding 'portable-bundle-migration' 'pass' $bundle.bundlePath $(
            if ($needed.Count) {
                "Supported staged projection migration(s): $($needed | ForEach-Object { "$($_.Surface) $($_.Version)->$($_.Current)" } | Join-String -Separator ', ')."
            }
            else { 'No schema migration required; current projection.' }
        )
        $receipt.status = 'healthy'
        $receipt | ConvertTo-Json -Depth 12 -Compress
        exit 0
    }
    $SquadRoot = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $SquadRoot -AllowMissing
    $receipt.repoRoot = $RepoRoot
    $receipt.squadRoot = $SquadRoot
    foreach ($name in @('Get-SquadDispatchBrief.ps1', 'Initialize-SquadConsumptionRates.ps1', 'Measure-SquadLedger.ps1',
            'New-SquadDispatchPlan.ps1', 'Write-SquadHandoff.ps1', 'Test-SquadTurnCompletion.ps1',
            'SquadPortability.psm1', 'Get-SquadExportPlan.ps1', 'Export-SquadBundle.ps1',
            'Get-SquadImportPlan.ps1', 'Import-SquadBundle.ps1', 'Test-SquadPortableBundle.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) {
            throw "Installed runtime file missing: $name. Update/reinstall this distribution and start a fresh session."
        }
    }
    Add-DoctorFinding 'runtime' 'pass' $PSScriptRoot 'Required runtime scripts are present.'
    $inventory = $null
    if ($InventoryPath) {
        $inventoryFile = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $InventoryPath
        $inventory = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($inventoryFile)) -NoEnumerate
        if ($inventory -isnot [array] -or @($inventory | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count) {
            throw 'Inventory must be a JSON array of nonempty, exact host agent IDs or names.'
        }
    }
    $domains = [ordered]@{
        security = @('Security Planner', 'SSSC Planner', 'Skill Assessor', 'Supply Chain Skill Assessor', 'Finding Deep Verifier', 'Report Generator', 'CVE Analyzer')
        rai = @('RAI Planner', 'RAI Skill Assessor')
        privacy = @('Privacy Planner')
        accessibility = @('Accessibility Framework Assessor', 'Accessibility Surface Inventory')
        'project-planning' = @('PRD Builder', 'BRD Builder', 'Functional Planner', 'System Architecture Reviewer', 'ADR Creator', 'Meeting Analyst', 'UX UI Designer')
        'design-thinking' = @('DT Coach', 'DT Learning Tutor')
    }
    foreach ($domain in $domains.Keys) {
        if ($Scope -ne 'all' -and $Scope -ne $domain) { continue }
        if ($null -eq $inventory) {
            Add-DoctorFinding "domain:$domain" 'unverified' '' 'Host dispatchable-agent inventory unavailable.'
            continue
        }
        $resolved = @($inventory | Where-Object {
                $id = ($_ -split ':')[-1]
                foreach ($name in $domains[$domain]) {
                    if ($_ -ceq $name -or $id -ceq ($name.ToLowerInvariant() -replace ' ', '-')) { return $true }
                }
                return $false
            } | Sort-Object -Unique)
        if ($resolved.Count) { Add-DoctorFinding "domain:$domain" 'pass' '' ($resolved -join ', ') }
        else { Add-DoctorFinding "domain:$domain" 'fail' '' 'Missing host agent: update/reinstall hve-squad in this client, then start a fresh session; APM consumers rerun their pinned install. Do not install a second HVE Core plugin.' }
    }
    $trackingDir = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking' -AllowMissing
    foreach ($scanRoot in @($trackingDir, $SquadRoot)) {
        if (-not (Test-Path -LiteralPath $scanRoot -PathType Container)) { continue }
        foreach ($staleDir in @(Get-ChildItem -LiteralPath $scanRoot -Directory -Force | Where-Object {
                    $_.Name -like '.squad-import-*' -or $_.Name -like '.squad-promotion-*'
                })) {
            Add-DoctorFinding 'stale-transaction' 'fail' $staleDir.FullName "Stale transaction staging directory requires cleanup: $($staleDir.Name)"
        }
    }
    Test-DoctorRoot $SquadRoot
    $unresolved = @($findings | Where-Object { $_.status -ne 'pass' })
    $receipt.status = if ($unresolved.Count) { 'attention' } elseif ($repairs.Count) { 'repaired' } else { 'healthy' }
    $receipt | ConvertTo-Json -Depth 12 -Compress
    if ($unresolved.Count) { exit 2 }
    exit 0
}
catch {
    Add-DoctorFinding 'execution' 'fail' $SquadRoot $_.Exception.Message
    $receipt | ConvertTo-Json -Depth 12 -Compress
    exit 1
}
