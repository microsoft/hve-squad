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
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'CheckConnectionIsolation',
    Justification = 'Read inside Test-DoctorConnections helper.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'LeaseRoot',
    Justification = 'Read inside Test-DoctorConnections helper.')]
param(
    [string]$RepoRoot = (Get-Location).Path,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [string]$InventoryPath,
    [string]$BundlePath,
    [ValidateSet('all', 'security', 'rai', 'privacy', 'accessibility', 'project-planning', 'design-thinking')]
    [string]$Scope = 'all',
    [ValidateSet('rates', 'template-migration', 'stale-connection-leases', 'project-learning-index')]
    [string[]]$Repair = @(),
    [switch]$PreviewMigration,
    [Alias('ConnectionDiagnostics')]
    [switch]$CheckConnectionIsolation,
    [string]$LeaseRoot = '',
    [switch]$Confirmed
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:RequiredRuntimeRelativePaths = @(
    'Get-SquadDispatchBrief.ps1', 'Initialize-SquadConsumptionRates.ps1', 'Measure-SquadLedger.ps1',
    'New-SquadDispatchPlan.ps1', 'Write-SquadHandoff.ps1', 'Test-SquadTurnCompletion.ps1',
    'SquadPortability.psm1', 'Get-SquadExportPlan.ps1', 'Export-SquadBundle.ps1',
    'Get-SquadImportPlan.ps1', 'Import-SquadBundle.ps1', 'Test-SquadPortableBundle.ps1',
    'SquadConnectionBinding.psm1', 'Resolve-SquadConnectionBinding.ps1',
    'SquadProviderAdapter.psm1', 'Invoke-SquadProviderAdapter.ps1',
    '../references/connection-binding-contract.md'
)
$findings = [Collections.Generic.List[object]]::new()
$repairs = [Collections.Generic.List[object]]::new()
$migrations = [Collections.Generic.List[object]]::new()
$receipt = [ordered]@{
    schemaVersion = 1; status = 'error'; repoRoot = $RepoRoot
    squadRoot = $SquadRoot; scope = $Scope; isolationCheckStatus = 'not-checked'
    findings = $findings; repairs = $repairs; migrations = $migrations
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

function Invoke-DoctorProjectLearningIndex {
    # The tracked .github/squad-learnings folder is reviewed in pull requests;
    # its index is a derived, git-ignored copy under each squad root.
    param([string]$Root)
    $corpus = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.github/squad-learnings' -AllowMissing
    if (-not (Test-Path -LiteralPath $corpus -PathType Container)) { return }
    $target = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'learnings/project-index') -AllowMissing
    $arguments = @('-SquadRoot', $Root)
    $check = Invoke-SquadLocalScript -Name 'Update-SquadProjectLearningIndex.ps1' -Arguments ($arguments + '-Check')
    $status = try { [string](ConvertFrom-Json -InputObject $check.stdout).status } catch { '' }
    if ($check.exitCode -eq 0 -and $status -cin @('current', 'absent')) {
        Add-DoctorFinding 'project-learning-index' 'pass' $target 'Derived project learning index matches the tracked folder.'
        return
    }
    if ('project-learning-index' -notin $Repair) {
        Add-DoctorFinding 'project-learning-index' 'fail' $target 'Derived project learning index is stale or invalid; rebuild it from the tracked folder.' 'project-learning-index'
        return
    }
    $result = Invoke-SquadLocalScript -Name 'Update-SquadProjectLearningIndex.ps1' -Arguments $arguments
    $status = try { [string](ConvertFrom-Json -InputObject $result.stdout).status } catch { '' }
    $repairs.Add([ordered]@{ id = 'project-learning-index'; path = $target
            status = $(if ($result.exitCode -eq 0 -and $status -cin @('rebuilt', 'current')) { 'repaired' } else { 'failed' })
            detail = "Update-SquadProjectLearningIndex.ps1 status: $(if ($status) { $status } else { 'unavailable' })." })
    if ($result.exitCode -eq 0 -and $status -cin @('rebuilt', 'current')) {
        Add-DoctorFinding 'project-learning-index' 'pass' $target 'Rebuilt the derived project learning index from the tracked folder.'
    }
    else {
        Add-DoctorFinding 'project-learning-index' 'fail' $target 'Project learning index rebuild refused; inspect .github/squad-learnings entries offline.' 'project-learning-index'
    }
}

function ConvertTo-DoctorNormalizedSquadRootRel {
    param(
        [AllowEmptyString()][string]$SquadRootValue = '',
        [AllowEmptyString()][string]$MemberNameValue = ''
    )
    if ([string]::IsNullOrWhiteSpace($SquadRootValue) -and [string]::IsNullOrWhiteSpace($MemberNameValue)) {
        return [pscustomobject]@{ hasValue = $false; isValid = $true; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }
    $trimmed = ([string]$SquadRootValue).Trim()
    if ($trimmed.IndexOf([char]0) -ge 0 -or $trimmed -match '[\x00-\x1F]' -or (($trimmed -split '[\\/]') -contains '..')) {
        return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }
    $rel = $trimmed
    if (-not [string]::IsNullOrWhiteSpace($rel) -and [IO.Path]::IsPathRooted($rel)) {
        try {
            $repoFull = [IO.Path]::GetFullPath($RepoRoot).Replace('\', '/').TrimEnd('/')
            $candFull = [IO.Path]::GetFullPath($rel).Replace('\', '/').TrimEnd('/')
            $cmp = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
            if ($candFull.StartsWith($repoFull + '/', $cmp)) {
                $rel = $candFull.Substring($repoFull.Length + 1)
            }
            else {
                return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
            }
        }
        catch {
            return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
        }
    }
    $rel = ($rel -replace '\\', '/').Trim('/')
    while ($rel.StartsWith('./')) { $rel = $rel.Substring(2).Trim('/') }
    if (-not [string]::IsNullOrWhiteSpace($rel) -and $rel -match '[^A-Za-z0-9._/-]') {
        return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }
    if (-not [string]::IsNullOrWhiteSpace($MemberNameValue)) {
        $mTrim = $MemberNameValue.Trim()
        if ($mTrim -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
        }
        if ([string]::IsNullOrWhiteSpace($rel)) { $rel = ".copilot-tracking/squad/members/$mTrim" }
        elseif ($rel -notmatch "/members/$([regex]::Escape($mTrim))$") { $rel = "$rel/members/$mTrim" }
    }
    if ([string]::IsNullOrWhiteSpace($rel)) {
        return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }
    if ($rel -match '(?:^|/)members(?:/|$)') {
        if ($rel -match '^(?<fedRoot>.+?)/members/(?<memberSlug>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
            return [pscustomobject]@{
                hasValue   = $true
                isValid    = $true
                relative   = $rel
                isMember   = $true
                memberName = $Matches['memberSlug']
                fedRoot    = $Matches['fedRoot']
            }
        }
        return [pscustomobject]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }
    return [pscustomobject]@{ hasValue = $true; isValid = $true; relative = $rel; isMember = $false; memberName = ''; fedRoot = $rel }
}

function Resolve-DoctorTaskScopeInfo {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$StateObj,
        [Parameter(Mandatory)][string]$StateFilePath,
        [Parameter(Mandatory)][string]$CallerRootFull,
        [Parameter(Mandatory)][pscustomobject]$CallerRootInfo
    )
    $pinnedSnap = if ($StateObj.Contains('connectionSnapshot')) { $StateObj['connectionSnapshot'] } else { $null }
    $bId = ''
    $snapSquadRootRel = ''
    $snapMemberName = ''
    $snapScope = ''
    $snapSourceScope = ''
    if ($pinnedSnap -is [System.Collections.IDictionary]) {
        $bId = if ($pinnedSnap.Contains('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$pinnedSnap['bindingId'])) { [string]$pinnedSnap['bindingId'] } elseif ($pinnedSnap.Contains('connectionBindingId')) { [string]$pinnedSnap['connectionBindingId'] } else { '' }
        if ($pinnedSnap.Contains('squadRootRel')) { $snapSquadRootRel = [string]$pinnedSnap['squadRootRel'] }
        if ($pinnedSnap.Contains('memberName')) { $snapMemberName = [string]$pinnedSnap['memberName'] }
        if ($pinnedSnap.Contains('scope')) { $snapScope = [string]$pinnedSnap['scope'] }
        if ($pinnedSnap.Contains('sourceScope')) { $snapSourceScope = [string]$pinnedSnap['sourceScope'] }
    }
    $directStateDir = [IO.Path]::GetFullPath((Join-Path $CallerRootFull '.squad-connector'))
    $pathCmp = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $isInDirectStateDir = [IO.Path]::GetFullPath($StateFilePath).StartsWith($directStateDir + [IO.Path]::DirectorySeparatorChar, $pathCmp)
    $rawSquadRoot = if ($StateObj.Contains('squadRoot')) { [string]$StateObj['squadRoot'] } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($rawSquadRoot)) {
        $taskRootInfo = ConvertTo-DoctorNormalizedSquadRootRel -SquadRootValue $rawSquadRoot
        if ($taskRootInfo.isValid -and (-not $taskRootInfo.isMember) -and (-not [string]::IsNullOrWhiteSpace($snapMemberName))) {
            $taskRootInfo = ConvertTo-DoctorNormalizedSquadRootRel -SquadRootValue $taskRootInfo.relative -MemberNameValue $snapMemberName
        }
    }
    elseif (-not [string]::IsNullOrWhiteSpace($snapSquadRootRel) -or -not [string]::IsNullOrWhiteSpace($snapMemberName)) {
        $taskRootInfo = ConvertTo-DoctorNormalizedSquadRootRel -SquadRootValue $snapSquadRootRel -MemberNameValue $snapMemberName
    }
    elseif ($isInDirectStateDir -and -not [string]::IsNullOrWhiteSpace($CallerRootInfo.relative)) {
        $taskRootInfo = $CallerRootInfo
    }
    else {
        $taskRootInfo = ConvertTo-DoctorNormalizedSquadRootRel -SquadRootValue ''
    }
    return [pscustomobject]@{
        TaskRootInfo       = $taskRootInfo
        RawSquadRoot       = $rawSquadRoot
        IsInDirectStateDir = $isInDirectStateDir
        BindingId          = $bId
        SnapMemberName     = $snapMemberName
        SnapScope          = $snapScope
        SnapSourceScope    = $snapSourceScope
    }
}

function Get-DoctorConnectorStateDirectories {
    param([string]$Root)
    $dirs = [System.Collections.Generic.List[string]]::new()
    $direct = Join-Path $Root '.squad-connector'
    if (Test-Path -LiteralPath $direct -PathType Container) {
        $dirs.Add((Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $direct -AllowMissing))
    }
    $teamCandidates = [System.Collections.Generic.List[string]]::new()
    $rootTeam = Join-Path $Root 'team.md'
    if (Test-Path -LiteralPath $rootTeam -PathType Leaf) { $teamCandidates.Add($rootTeam) }
    $membersDir = Join-Path $Root 'members'
    if (Test-Path -LiteralPath $membersDir -PathType Container) {
        foreach ($mDir in @(Get-ChildItem -LiteralPath $membersDir -Directory -ErrorAction SilentlyContinue)) {
            $mTeam = Join-Path $mDir.FullName 'team.md'
            if (Test-Path -LiteralPath $mTeam -PathType Leaf) { $teamCandidates.Add($mTeam) }
        }
    }
    foreach ($tPath in $teamCandidates) {
        try {
            $tRaw = [IO.File]::ReadAllText($tPath)
            foreach ($m in [regex]::Matches($tRaw, '(?m)\|[^|\r\n]+\|\s*`?(?<manifest>[^|`\r\n]+\.json)`?\s*\|')) {
                $manRel = $m.Groups['manifest'].Value.Trim()
                $manPath = try { Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $manRel -AllowMissing } catch { $null }
                if (-not $manPath -or -not (Test-Path -LiteralPath $manPath -PathType Leaf)) {
                    $manPath = try { Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path (Split-Path -Parent $tPath) $manRel) -AllowMissing } catch { $null }
                }
                if ($manPath -and (Test-Path -LiteralPath $manPath -PathType Leaf)) {
                    $manDoc = try { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($manPath)) -AsHashtable } catch { $null }
                    if ($null -ne $manDoc -and $manDoc.Contains('dropPath') -and -not [string]::IsNullOrWhiteSpace([string]$manDoc['dropPath'])) {
                        $dropPath = try { Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path ([string]$manDoc['dropPath']) -AllowMissing } catch { $null }
                        if ($dropPath) {
                            $scDir = Join-Path $dropPath '.squad-connector'
                            if ((Test-Path -LiteralPath $scDir -PathType Container) -and -not $dirs.Contains($scDir)) {
                                $dirs.Add($scDir)
                            }
                        }
                    }
                }
            }
        }
        catch {
            $null = $_
        }
    }
    $dropsRoot = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.connector-drops' -AllowMissing
    if (Test-Path -LiteralPath $dropsRoot -PathType Container) {
        foreach ($sub in @(Get-ChildItem -LiteralPath $dropsRoot -Directory -ErrorAction SilentlyContinue)) {
            $scDir = Join-Path $sub.FullName '.squad-connector'
            if ((Test-Path -LiteralPath $scDir -PathType Container) -and -not $dirs.Contains($scDir)) {
                $dirs.Add($scDir)
            }
        }
    }
    return @($dirs)
}

function ConvertTo-DoctorNormalizedOperations {
    param([AllowNull()]$Operations)
    $normalized = [System.Collections.Generic.List[string]]::new()
    foreach ($op in @($Operations)) {
        $rawOp = ([string]$op).Trim().ToLowerInvariant()
        if ([string]::IsNullOrWhiteSpace($rawOp)) { continue }
        $mapped = switch -Regex ($rawOp) {
            '^(read|get|list|query|fetch|view)(?:[-_].*)?$' { 'read'; break }
            '^(write|create|update|mutate|push|deploy|delete|close|comment|link|transition|apply|edit|post|put|patch)(?:[-_].*)?$' { 'write'; break }
            '^(approve|approval|review|resolve)(?:[-_].*)?$' { 'approve'; break }
            '^(notify|send|alert|webhook|publish)(?:[-_].*)?$' { 'notify'; break }
            '^(diagnose|troubleshoot|inspect|triage)(?:[-_].*)?$' { 'diagnose'; break }
            default { $rawOp }
        }
        if ($mapped -notin $normalized) {
            $normalized.Add($mapped)
        }
    }
    if ($normalized.Count -eq 0) {
        $normalized.Add('read')
    }
    return @($normalized)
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

    $connJsonCandidates = @(
        (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'connections.json') -AllowMissing)
    )
    $workspaceConnPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/squad/workspace-connections.json' -AllowMissing
    if ((Test-Path -LiteralPath $workspaceConnPath -PathType Leaf) -and $workspaceConnPath -notin $connJsonCandidates) {
        $connJsonCandidates += $workspaceConnPath
    }
    $legacyWorkspaceConnPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/connections.json' -AllowMissing
    if ((Test-Path -LiteralPath $legacyWorkspaceConnPath -PathType Leaf) -and $legacyWorkspaceConnPath -notin $connJsonCandidates) {
        $connJsonCandidates += $legacyWorkspaceConnPath
    }
    foreach ($connJsonPath in $connJsonCandidates) {
        if (-not (Test-Path -LiteralPath $connJsonPath -PathType Leaf)) { continue }
        $rawConn = [IO.File]::ReadAllText($connJsonPath)
        $secretHit = Test-SquadConnectionSecretContent -InputObject $rawConn
        if (-not $secretHit.isClean) {
            Add-DoctorFinding 'template-migration' 'fail' $connJsonPath "Refusing to migrate connections.json containing secret content ($($secretHit.findings -join '; ')); replace with non-secret authRef first."
            continue
        }
        $connDoc = try { ConvertFrom-Json -InputObject $rawConn -AsHashtable -Depth 20 } catch { $null }
        if ($null -eq $connDoc -or $connDoc -isnot [System.Collections.IDictionary]) {
            Add-DoctorFinding 'template-migration' 'fail' $connJsonPath 'Malformed JSON in connections.json.'
            continue
        }
        $relConnPath = ([IO.Path]::GetRelativePath($RepoRoot, $connJsonPath) -replace '\\', '/')
        $isLegacyWorkspaceLocation = ($relConnPath -eq '.copilot-tracking/connections.json')
        if ($isLegacyWorkspaceLocation) {
            $activeSquadConnPath = Join-Path $Root 'connections.json'
            $legacyDeclaredScope = if ($connDoc.Contains('scope') -and -not [string]::IsNullOrWhiteSpace([string]$connDoc['scope'])) { [string]$connDoc['scope'] } else { 'workspace' }
            if (Test-Path -LiteralPath $workspaceConnPath -PathType Leaf) {
                Add-DoctorFinding 'template-migration' 'fail' $connJsonPath 'Refusing legacy .copilot-tracking/connections.json migration because active .copilot-tracking/squad/workspace-connections.json already exists; preserving active configuration.'
                continue
            }
            if ($legacyDeclaredScope -ceq 'squad' -and (Test-Path -LiteralPath $activeSquadConnPath -PathType Leaf)) {
                Add-DoctorFinding 'template-migration' 'fail' $connJsonPath 'Refusing legacy .copilot-tracking/connections.json migration because active .copilot-tracking/squad/connections.json already exists; preserving active configuration.'
                continue
            }
        }
        $connSchema = if ($connDoc.Contains('schemaVersion')) { [string]$connDoc['schemaVersion'] } else { '' }
        if ($connSchema -ceq '1.0' -and -not $isLegacyWorkspaceLocation) {
            if ($PreviewMigration) {
                Add-DoctorFinding 'template-migration' 'pass' $connJsonPath 'connections.json schemaVersion 1.0 is already current.'
            }
            continue
        }
        if ($connSchema -notin @('0.9', '1.0-preview', '1.0', '')) {
            Add-DoctorFinding 'template-migration' 'fail' $connJsonPath "Unsupported connections.json schemaVersion '$connSchema' for target 1.0."
            continue
        }
        $missingAuthRef = $false
        if ($connDoc.Contains('bindings') -and $connDoc['bindings'] -is [System.Collections.IEnumerable] -and $connDoc['bindings'] -isnot [string]) {
            foreach ($b in @($connDoc['bindings'])) {
                if ($b -is [System.Collections.IDictionary]) {
                    $ar = $b['authRef']
                    if ([string]::IsNullOrWhiteSpace([string]$ar)) {
                        $missingAuthRef = $true
                    }
                }
            }
        }
        if ($missingAuthRef) {
            Add-DoctorFinding 'template-migration' 'fail' $connJsonPath 'Refusing connections.json migration because authRef is missing; Doctor never invents authRef values or credentials.'
            continue
        }
        $callerRootRel = ([IO.Path]::GetRelativePath($RepoRoot, $Root) -replace '\\', '/').Trim('/')
        $callerRootInfo = ConvertTo-DoctorNormalizedSquadRootRel -SquadRootValue $callerRootRel
        $docBindingIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        if ($connDoc.Contains('bindings') -and $connDoc['bindings'] -is [System.Collections.IEnumerable] -and $connDoc['bindings'] -isnot [string]) {
            foreach ($b in @($connDoc['bindings'])) {
                if ($b -is [System.Collections.IDictionary]) {
                    $candId = if ($b.Contains('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$b['bindingId'])) { [string]$b['bindingId'] } elseif ($b.Contains('id')) { [string]$b['id'] } else { '' }
                    if (-not [string]::IsNullOrWhiteSpace($candId)) { [void]$docBindingIds.Add($candId) }
                }
            }
        }
        $hasAwaitingTasks = $false
        $seenMigrationTasks = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($stateDir in @(Get-DoctorConnectorStateDirectories -Root $Root)) {
            $stateFiles = @(Get-ChildItem -LiteralPath $stateDir -Filter '*.state.json' -File -Recurse -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length }, FullName)
            foreach ($sf in $stateFiles) {
                $stObj = try { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($sf.FullName)) -AsHashtable } catch { $null }
                if ($null -eq $stObj) { continue }
                $taskId = [string]$stObj['taskId']
                if (-not [string]::IsNullOrWhiteSpace($taskId) -and -not $seenMigrationTasks.Add($taskId)) { continue }
                if ([bool]$stObj['consumed'] -or
                    ([string]$stObj['state'] -in @('completed', 'failed', 'quarantined-connection-drift')) -or
                    ([string]$stObj['status'] -in @('completed', 'failed', 'quarantined'))) {
                    continue
                }
                $scopeInfo = Resolve-DoctorTaskScopeInfo -StateObj $stObj -StateFilePath $sf.FullName -CallerRootFull $Root -CallerRootInfo $callerRootInfo
                if ($scopeInfo.TaskRootInfo.hasValue -and $scopeInfo.TaskRootInfo.isValid) {
                    if (-not $isLegacyWorkspaceLocation -and $relConnPath -ne '.copilot-tracking/squad/workspace-connections.json') {
                        if ($scopeInfo.TaskRootInfo.relative -cne $callerRootInfo.relative) {
                            continue
                        }
                    }
                }
                elseif ($callerRootInfo.isMember) {
                    $matchesMember = $scopeInfo.IsInDirectStateDir -or
                        ($scopeInfo.SnapMemberName -ceq $callerRootInfo.memberName) -or
                        (-not [string]::IsNullOrWhiteSpace($scopeInfo.BindingId) -and $docBindingIds.Contains($scopeInfo.BindingId))
                    if (-not $matchesMember) { continue }
                }
                $hasAwaitingTasks = $true
            }
        }
        if ($hasAwaitingTasks) {
            Add-DoctorFinding 'template-migration' 'fail' $connJsonPath 'Refusing connections.json migration while awaiting connector tasks exist; Doctor never re-signs drifted pending connector tasks.'
            continue
        }
        $fromVer = if ([string]::IsNullOrWhiteSpace($connSchema)) { 'legacy' } elseif ($isLegacyWorkspaceLocation -and $connSchema -ceq '1.0') { '1.0-legacy-path' } else { $connSchema }
        $migrations.Add([ordered]@{
                migrationId = "connections-$fromVer-to-1.0"
                surface     = 'connections'
                path        = $connJsonPath
                fromVersion = $fromVer
                toVersion   = '1.0'
                status      = if ('template-migration' -in $Repair) { 'repaired' } else { 'preview' }
            })
        if ('template-migration' -notin $Repair) {
            $findingStatus = if ($PreviewMigration) { 'attention' } else { 'fail' }
            Add-DoctorFinding 'template-migration' $findingStatus $connJsonPath "Preview: connections.json schemaVersion $fromVer can be migrated to 1.0." 'template-migration'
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
                    Add-DoctorFinding 'template-migration' 'fail' $connJsonPath "Writer lock unavailable; stop writers and retry: $($_.Exception.Message)" 'template-migration'
                    continue
                }
                $connDoc['schemaVersion'] = '1.0'
                if (-not $connDoc.Contains('scope') -or [string]::IsNullOrWhiteSpace([string]$connDoc['scope'])) {
                    $connDoc['scope'] = if ($relConnPath -in @('.copilot-tracking/connections.json', '.copilot-tracking/squad/workspace-connections.json')) { 'workspace' }
                    elseif ($relConnPath -match '/members/[^/]+/connections\.json$') { 'member' }
                    else { 'squad' }
                }
                if (-not $connDoc.Contains('defaultBindings') -or $connDoc['defaultBindings'] -isnot [System.Collections.IDictionary]) {
                    $connDoc['defaultBindings'] = [ordered]@{ roles = [ordered]@{}; capabilities = [ordered]@{}; connectors = [ordered]@{}; providers = [ordered]@{} }
                }
                else {
                    foreach ($subKey in @('roles', 'capabilities', 'connectors', 'providers')) {
                        if (-not $connDoc['defaultBindings'].Contains($subKey) -or $connDoc['defaultBindings'][$subKey] -isnot [System.Collections.IDictionary]) {
                            $connDoc['defaultBindings'][$subKey] = [ordered]@{}
                        }
                    }
                }
                if (-not $connDoc.Contains('bindings') -or $connDoc['bindings'] -isnot [System.Collections.IEnumerable] -or $connDoc['bindings'] -is [string]) {
                    $connDoc['bindings'] = @()
                }
                else {
                    $normalizedBindings = [System.Collections.Generic.List[object]]::new()
                    foreach ($b in @($connDoc['bindings'])) {
                        if ($b -isnot [System.Collections.IDictionary]) { continue }
                        if ((-not $b.Contains('bindingId') -or [string]::IsNullOrWhiteSpace([string]$b['bindingId'])) -and $b.Contains('id')) {
                            $b['bindingId'] = [string]$b['id']
                        }
                        if ($b.Contains('id')) { [void]$b.Remove('id') }
                        if (-not $b.Contains('serverId') -or [string]::IsNullOrWhiteSpace([string]$b['serverId'])) {
                            $b['serverId'] = if ($b.Contains('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$b['bindingId'])) { [string]$b['bindingId'] } else { [string]$b['provider'] }
                        }
                        if ([string]$b['provider'] -ceq 'github' -and $b.Contains('target') -and $b['target'] -is [System.Collections.IDictionary]) {
                            if ((-not $b['target'].Contains('account') -or [string]::IsNullOrWhiteSpace([string]$b['target']['account'])) -and $b['target'].Contains('owner')) {
                                $b['target']['account'] = [string]$b['target']['owner']
                            }
                            if ($b['target'].Contains('owner')) { [void]$b['target'].Remove('owner') }
                            if (-not $b['target'].Contains('host') -or [string]::IsNullOrWhiteSpace([string]$b['target']['host'])) {
                                $b['target']['host'] = 'github.com'
                            }
                            if (-not $b['target'].Contains('purpose') -or [string]::IsNullOrWhiteSpace([string]$b['target']['purpose'])) {
                                $b['target']['purpose'] = 'work'
                            }
                        }
                        $b['allowedOperations'] = @(ConvertTo-DoctorNormalizedOperations -Operations $b['allowedOperations'])
                        if (-not $b.Contains('allowedRoles') -or $null -eq $b['allowedRoles']) {
                            $b['allowedRoles'] = @('*')
                        }
                        if (-not $b.Contains('isolationMode') -or [string]::IsNullOrWhiteSpace([string]$b['isolationMode'])) {
                            $b['isolationMode'] = 'strict'
                        }
                        $normalizedBindings.Add($b)
                    }
                    $connDoc['bindings'] = @($normalizedBindings)
                }
                $migSchemaCheck = Test-SquadConnectionBindingSchema -InputObject $connDoc -RepoRoot $RepoRoot -ExpectedScope ([string]$connDoc['scope'])
                if (-not $migSchemaCheck.valid) {
                    Add-DoctorFinding 'template-migration' 'fail' $connJsonPath "Refusing connections.json migration because normalized document failed 1.0 schema validation ($($migSchemaCheck.reasonCode)): $($migSchemaCheck.errors -join '; ')"
                    continue
                }
                $hash = (Get-FileHash -LiteralPath $connJsonPath -Algorithm SHA256).Hash.ToLowerInvariant()
                $backup = "$connJsonPath.bak-$hash"
                if (-not (Test-Path -LiteralPath $backup)) {
                    [IO.File]::Copy($connJsonPath, $backup, $false)
                }
                $targetWritePath = if ($isLegacyWorkspaceLocation) { $workspaceConnPath } else { $connJsonPath }
                $targetDir = Split-Path -Parent $targetWritePath
                if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                    [void][IO.Directory]::CreateDirectory($targetDir)
                }
                if ($isLegacyWorkspaceLocation -and (Test-Path -LiteralPath $targetWritePath -PathType Leaf)) {
                    Add-DoctorFinding 'template-migration' 'fail' $targetWritePath 'Refusing legacy connections migration because the canonical workspace configuration appeared during migration; active configuration is preserved.'
                    continue
                }
                $normalizedText = (($connDoc | ConvertTo-Json -Depth 20) + "`n")
                if ($isLegacyWorkspaceLocation) {
                    $migrationTemp = Join-Path $targetDir ('.workspace-connections.tmp-' + [guid]::NewGuid().ToString('N') + '.json')
                    try {
                        [IO.File]::WriteAllText($migrationTemp, $normalizedText, [Text.UTF8Encoding]::new($false))
                        [IO.File]::Move($migrationTemp, $targetWritePath)
                    }
                    finally {
                        if (Test-Path -LiteralPath $migrationTemp -PathType Leaf) {
                            Remove-Item -LiteralPath $migrationTemp -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
                else {
                    [IO.File]::WriteAllText($targetWritePath, $normalizedText, [Text.UTF8Encoding]::new($false))
                }
                if ($isLegacyWorkspaceLocation -and ($targetWritePath -cne $connJsonPath) -and (Test-Path -LiteralPath $connJsonPath -PathType Leaf)) {
                    Remove-Item -LiteralPath $connJsonPath -Force -ErrorAction SilentlyContinue
                }
                $repairs.Add([ordered]@{
                        id     = 'template-migration'
                        path   = $targetWritePath
                        backup = $backup
                        status = 'repaired'
                        detail = "Upgraded connections.json schemaVersion from $fromVer to 1.0."
                    })
                Add-DoctorFinding 'template-migration' 'pass' $targetWritePath "Upgraded connections.json schemaVersion from $fromVer to 1.0."
            }
            finally { if ($lock) { $lock.Dispose() } }
        }
    }
}

function ConvertTo-SanitizedDoctorBrief {
    param([System.Collections.IDictionary]$BriefData)
    $sanitized = [ordered]@{
        status            = [string]$BriefData['status']
        kind              = [string]$BriefData['kind']
        dispatchReady     = [bool]$BriefData['dispatchReady']
        routingReady      = if ($BriefData.Contains('routingReady')) { [bool]$BriefData['routingReady'] } else { $true }
        ledgerStatus      = if ($BriefData.Contains('ledgerCheck') -and $BriefData['ledgerCheck'] -is [System.Collections.IDictionary]) { [string]$BriefData['ledgerCheck']['status'] } else { '' }
        connectionSummary = if ($BriefData.Contains('connectionSummary')) { $BriefData['connectionSummary'] } else { $null }
    }
    $json = $sanitized | ConvertTo-Json -Depth 10 -Compress
    ConvertTo-SquadRedactedText -Text $json
}

function Test-DoctorConnections {
    param([string]$Root)
    $connPaths = @(
        (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'connections.json') -AllowMissing)
    )
    $workspaceConnPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/squad/workspace-connections.json' -AllowMissing
    if ((Test-Path -LiteralPath $workspaceConnPath -PathType Leaf) -and $workspaceConnPath -notin $connPaths) {
        $connPaths = @($workspaceConnPath) + $connPaths
    }
    $legacyWorkspaceConnPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/connections.json' -AllowMissing
    if ((Test-Path -LiteralPath $legacyWorkspaceConnPath -PathType Leaf) -and $legacyWorkspaceConnPath -notin $connPaths) {
        $connPaths = @($legacyWorkspaceConnPath) + $connPaths
    }

    $configuredBindings = [Collections.Generic.List[object]]::new()
    $hasBestEffort = $false
    $hasMultipleBindings = $false
    $seenBindingIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

    foreach ($connPath in $connPaths) {
        if (-not (Test-Path -LiteralPath $connPath -PathType Leaf)) { continue }
        $rawConn = [IO.File]::ReadAllText($connPath)
        $secretCheck = Test-SquadConnectionSecretContent -InputObject $rawConn
        if (-not $secretCheck.isClean) {
            Add-DoctorFinding 'connections' 'fail' $connPath "Secret content detected in connections.json ($($secretCheck.findings -join '; ')); use non-secret authRef only."
            continue
        }
        if ($rawConn -match 'pending-connection-binding-298|target-specific-pending-298') {
            Add-DoctorFinding 'connections' 'fail' $connPath 'Unresolved pending-connection-binding-298 placeholder found in connections.json.'
            continue
        }
        $relPath = ([IO.Path]::GetRelativePath($RepoRoot, $connPath) -replace '\\', '/')
        if ($relPath -eq '.copilot-tracking/connections.json' -and (Test-Path -LiteralPath $workspaceConnPath -PathType Leaf)) {
            Add-DoctorFinding 'connections' 'fail' $connPath 'Legacy .copilot-tracking/connections.json conflicts with active .copilot-tracking/squad/workspace-connections.json; active configuration is preserved.'
            continue
        }
        $expectedScope = if ($relPath -in @('.copilot-tracking/connections.json', '.copilot-tracking/squad/workspace-connections.json')) { 'workspace' }
        elseif ($relPath -match '/members/[^/]+/connections\.json$') { 'member' }
        else { 'squad' }
        $schemaCheck = Test-SquadConnectionBindingSchema -JsonText $rawConn -RepoRoot $RepoRoot -ExpectedScope $expectedScope
        if (-not $schemaCheck.valid) {
            Add-DoctorFinding 'connections' 'fail' $connPath "Invalid connections.json ($($schemaCheck.reasonCode)): $($schemaCheck.errors -join '; ')"
            continue
        }
        foreach ($b in @($schemaCheck.bindings)) {
            $bId = [string]$b.bindingId
            [void]$seenBindingIds.Add($bId)
            $configuredBindings.Add([pscustomobject]@{ Path = $connPath; Scope = $expectedScope; Binding = $b })
            if ([string]$b.isolationMode -ceq 'legacy-single-target') { $hasBestEffort = $true }
        }
        Add-DoctorFinding 'connections' 'pass' $connPath "Valid connections.json ($expectedScope scope, $(@($schemaCheck.bindings).Count) binding(s))."
    }

    # Artifact bindings, routes and read sets live in separate registries beside
    # connections.json. Doctor validates them read-only; it never migrates,
    # enables or rewrites them and never folds them into connections.json.
    $artifactRegistryPaths = @(
        (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/squad/workspace-artifact-connections.json' -AllowMissing),
        (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'artifact-connections.json') -AllowMissing)
    ) | Select-Object -Unique
    foreach ($artifactRegistryPath in $artifactRegistryPaths) {
        if (-not (Test-Path -LiteralPath $artifactRegistryPath -PathType Leaf)) { continue }
        $artifactRel = ([IO.Path]::GetRelativePath($RepoRoot, $artifactRegistryPath) -replace '\\', '/')
        $artifactScope = if ($artifactRel -eq '.copilot-tracking/squad/workspace-artifact-connections.json') { 'workspace' }
        elseif ($artifactRel -match '/members/[^/]+/artifact-connections\.json$') { 'member' }
        else { 'squad' }
        $artifactCheck = Test-SquadArtifactRegistry -Path $artifactRegistryPath -RepoRoot $RepoRoot -ExpectedScope $artifactScope
        if ($artifactCheck.valid) {
            Add-DoctorFinding 'connections' 'pass' $artifactRegistryPath "Valid artifact registry ($artifactScope scope, $(@($artifactCheck.artifactBindings).Count) disabled artifact binding(s)); no migration, activation or rewrite."
        }
        else {
            Add-DoctorFinding 'connections' 'fail' $artifactRegistryPath "Invalid artifact registry ($($artifactCheck.reasonCode)); original bytes preserved."
        }
    }

    if ($seenBindingIds.Count -gt 1) { $hasMultipleBindings = $true }

    $callerRootRel = ([IO.Path]::GetRelativePath($RepoRoot, $Root) -replace '\\', '/').Trim('/')
    $callerRootInfo = ConvertTo-DoctorNormalizedSquadRootRel -SquadRootValue $callerRootRel
    $localMemberBindingIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($cb in $configuredBindings) {
        if ($cb.Scope -eq 'member' -or (-not $callerRootInfo.isMember -and $cb.Scope -eq 'squad')) {
            [void]$localMemberBindingIds.Add([string]$cb.Binding.bindingId)
        }
    }

    $allEffectiveBindings = [Collections.Generic.List[object]]::new()
    foreach ($cb in $configuredBindings) {
        if ($cb.Scope -eq 'workspace') { $allEffectiveBindings.Add($cb) }
    }
    if ($callerRootInfo.isMember -and -not [string]::IsNullOrWhiteSpace($callerRootInfo.fedRoot)) {
        $parentSquadConnPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $callerRootInfo.fedRoot 'connections.json') -AllowMissing
        if (Test-Path -LiteralPath $parentSquadConnPath -PathType Leaf) {
            $parentRaw = try { [IO.File]::ReadAllText($parentSquadConnPath) } catch { '' }
            if (-not [string]::IsNullOrWhiteSpace($parentRaw)) {
                $parentSchema = Test-SquadConnectionBindingSchema -JsonText $parentRaw -RepoRoot $RepoRoot -ExpectedScope 'squad'
                if ($parentSchema.valid) {
                    foreach ($pb in @($parentSchema.bindings)) {
                        $allEffectiveBindings.Add([pscustomobject]@{ Path = $parentSquadConnPath; Scope = 'squad'; Binding = $pb })
                    }
                }
            }
        }
    }
    foreach ($cb in $configuredBindings) {
        if ($cb.Scope -ne 'workspace') { $allEffectiveBindings.Add($cb) }
    }

    # Check in-flight connector task drift or quarantine across all registered connector drop paths and squad state directories
    $seenConnectorTasks = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($stateDir in @(Get-DoctorConnectorStateDirectories -Root $Root)) {
        $stateFiles = @(Get-ChildItem -LiteralPath $stateDir -Filter '*.state.json' -File -Recurse -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length }, FullName)
        foreach ($sf in $stateFiles) {
            $stObj = try { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($sf.FullName)) -AsHashtable } catch { $null }
            if ($null -eq $stObj) { continue }
            $taskId = [string]$stObj['taskId']
            if (-not [string]::IsNullOrWhiteSpace($taskId) -and $seenConnectorTasks.Contains($taskId)) { continue }

            $scopeInfo = Resolve-DoctorTaskScopeInfo -StateObj $stObj -StateFilePath $sf.FullName -CallerRootFull $Root -CallerRootInfo $callerRootInfo
            if ($scopeInfo.TaskRootInfo.hasValue -and -not $scopeInfo.TaskRootInfo.isValid) {
                if ($callerRootInfo.isMember) {
                    $matchesThisMember = $scopeInfo.IsInDirectStateDir -or
                        ($scopeInfo.SnapMemberName -ceq $callerRootInfo.memberName) -or
                        (-not [string]::IsNullOrWhiteSpace($scopeInfo.BindingId) -and $localMemberBindingIds.Contains($scopeInfo.BindingId))
                    if (-not $matchesThisMember) { continue }
                }
                if (-not [string]::IsNullOrWhiteSpace($taskId)) { [void]$seenConnectorTasks.Add($taskId) }
                if ([bool]$stObj['consumed'] -or [string]$stObj['state'] -in @('completed', 'failed') -or [string]$stObj['status'] -in @('completed', 'failed')) { continue }
                Add-DoctorFinding 'connections-connector-drift' 'fail' $sf.FullName "In-flight connector task '$taskId' has malformed squadRoot '$($scopeInfo.RawSquadRoot)' (connection-identity-drift)."
                continue
            }
            elseif ($scopeInfo.TaskRootInfo.hasValue -and $scopeInfo.TaskRootInfo.isValid) {
                if ($scopeInfo.TaskRootInfo.relative -cne $callerRootInfo.relative) {
                    if (-not [string]::IsNullOrWhiteSpace($taskId)) { [void]$seenConnectorTasks.Add($taskId) }
                    continue
                }
            }
            else {
                if ($callerRootInfo.isMember) {
                    $matchesLegacyMember = $scopeInfo.IsInDirectStateDir -or
                        ($scopeInfo.SnapMemberName -ceq $callerRootInfo.memberName) -or
                        (-not [string]::IsNullOrWhiteSpace($scopeInfo.BindingId) -and $localMemberBindingIds.Contains($scopeInfo.BindingId))
                    if (-not $matchesLegacyMember) { continue }
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($taskId)) { [void]$seenConnectorTasks.Add($taskId) }
            if ([string]$stObj['state'] -ceq 'quarantined-connection-drift' -or
                ([string]$stObj['status'] -ceq 'quarantined' -and ([string]::IsNullOrWhiteSpace([string]$stObj['quarantineReason']) -or [string]$stObj['quarantineReason'] -ceq 'connection-identity-drift'))) {
                Add-DoctorFinding 'connections-connector-drift' 'fail' $sf.FullName "Connector task '$taskId' is quarantined due to connection-identity-drift."
                continue
            }
            if ([bool]$stObj['consumed'] -or [string]$stObj['state'] -in @('completed', 'failed') -or [string]$stObj['status'] -in @('completed', 'failed')) { continue }
            $pinnedHash = [string]$stObj['connectionSnapshotHash']
            if ([string]::IsNullOrWhiteSpace($pinnedHash) -and $configuredBindings.Count -gt 0) {
                Add-DoctorFinding 'connections-connector-drift' 'fail' $sf.FullName "In-flight connector task '$taskId' has no pinned connectionSnapshotHash while connections.json is active (connection-identity-drift)."
                continue
            }
            $pinnedSnap = $stObj['connectionSnapshot']
            if (-not [string]::IsNullOrWhiteSpace($pinnedHash) -and $null -ne $pinnedSnap) {
                $bId = $scopeInfo.BindingId
                $pinnedFileScope = if ($scopeInfo.SnapSourceScope -in @('workspace', 'squad', 'member')) {
                    $scopeInfo.SnapSourceScope
                }
                elseif ($scopeInfo.SnapScope -in @('workspace', 'squad', 'member')) {
                    $scopeInfo.SnapScope
                }
                else { '' }
                $candidates = @($allEffectiveBindings | Where-Object { [string]$_.Binding.bindingId -ceq $bId })
                $matchingEntry = @(if (-not [string]::IsNullOrWhiteSpace($pinnedFileScope)) {
                    $candidates | Where-Object { [string]$_.Scope -ceq $pinnedFileScope } | Select-Object -Last 1
                }
                else { @() })
                if (@($matchingEntry).Count -eq 0 -and @($candidates).Count -gt 0) {
                    $matchingEntry = @($candidates | Select-Object -Last 1)
                }
                if (@($matchingEntry).Count -eq 0) {
                    Add-DoctorFinding 'connections-connector-drift' 'fail' $sf.FullName "In-flight connector task '$taskId' references missing binding '$bId' (connection-identity-drift)."
                }
                else {
                    $snapCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $pinnedSnap -ExpectedSnapshotHash $pinnedHash -CurrentBinding $matchingEntry[0].Binding
                    if (-not $snapCheck.valid) {
                        Add-DoctorFinding 'connections-connector-drift' 'fail' $sf.FullName "In-flight connector task '$taskId' connectionSnapshotHash drifts from current connections.json (connection-identity-drift)."
                    }
                }
            }
        }
    }

    # Check stale namespace leases when -LeaseRoot is passed or stale leases exist in explicit lease directory
    if (-not [string]::IsNullOrWhiteSpace($LeaseRoot)) {
        $effectiveLeaseRoot = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $LeaseRoot -AllowMissing
        $leaseDiag = Get-SquadConnectionLeaseDiagnostics -LeaseRoot $effectiveLeaseRoot
        if ($leaseDiag.staleLeaseCount -gt 0) {
            if ('stale-connection-leases' -in $Repair) {
                foreach ($stale in @($leaseDiag.staleLeases)) {
                    $stalePath = [string]$stale.leasePath
                    $lockCompanion = $stalePath -replace '\.lease\.json$', '.lock'
                    Remove-Item -LiteralPath $stalePath -Force -ErrorAction SilentlyContinue
                    if (Test-Path -LiteralPath $lockCompanion -PathType Leaf) {
                        Remove-Item -LiteralPath $lockCompanion -Force -ErrorAction SilentlyContinue
                    }
                    $repairs.Add([ordered]@{
                            id     = 'stale-connection-leases'
                            path   = $stalePath
                            backup = ''
                            status = 'repaired'
                            detail = 'Removed expired connection namespace lease.'
                        })
                }
                Add-DoctorFinding 'connections-leases' 'pass' $effectiveLeaseRoot "Cleared $($leaseDiag.staleLeaseCount) expired connection namespace lease(s)."
            }
            else {
                Add-DoctorFinding 'connections-leases' 'fail' $effectiveLeaseRoot "Detected $($leaseDiag.staleLeaseCount) expired connection namespace lease(s)." 'stale-connection-leases'
            }
        }
    }

    # Determine isolationCheckStatus (never report 'verified' unless -CheckConnectionIsolation was explicitly requested)
    if (-not $CheckConnectionIsolation) {
        if ($hasBestEffort) {
            $receipt.isolationCheckStatus = 'legacy-unisolated'
        }
        elseif ($receipt.isolationCheckStatus -notin @('unsupported', 'legacy-unisolated')) {
            $receipt.isolationCheckStatus = 'not-checked'
        }
    }
    else {
        if ($configuredBindings.Count -eq 0) {
            $mcpPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.vscode/mcp.json' -AllowMissing
            if (Test-Path -LiteralPath $mcpPath -PathType Leaf) {
                $receipt.isolationCheckStatus = 'legacy-unisolated'
                Add-DoctorFinding 'connections-isolation' 'pass' $mcpPath 'Legacy workspace MCP configuration without connections.json (isolationCheckStatus=legacy-unisolated).'
            }
            else {
                $receipt.isolationCheckStatus = 'not-checked'
                Add-DoctorFinding 'connections-isolation' 'pass' $Root 'No configured connection bindings to verify (isolationCheckStatus=not-checked).'
            }
        }
        else {
            $anyUnsupported = $false
            foreach ($entry in $configuredBindings) {
                $b = $entry.Binding
                $snap = New-SquadConnectionDispatchSnapshot -Binding $b -Scope $entry.Scope -RepoRoot $RepoRoot -SquadRoot $Root
                $isRefMock = ([string]$b.provider -ceq 'reference-mock')
                $capCheck = Assert-SquadConnectionIsolationCapability -Snapshot $snap -Operation 'read' -MultiBindingActive:$hasMultipleBindings -HostSupportsIsolatedProcess:$isRefMock -HostSupportsIsolatedAuth:$isRefMock
                if ($capCheck.status -ne 'ok') {
                    $anyUnsupported = $true
                    Add-DoctorFinding 'connections-isolation' 'fail' $entry.Path "Binding '$($b.bindingId)' failed isolation check ($($capCheck.reasonCode)): $($capCheck.errors -join '; ')"
                }
            }
            if ($anyUnsupported) {
                $receipt.isolationCheckStatus = 'unsupported'
            }
            elseif ($hasBestEffort) {
                $receipt.isolationCheckStatus = 'legacy-unisolated'
                Add-DoctorFinding 'connections-isolation' 'pass' $Root 'Legacy single-target binding verified (isolationCheckStatus=legacy-unisolated).'
            }
            else {
                $receipt.isolationCheckStatus = 'verified'
                Add-DoctorFinding 'connections-isolation' 'pass' $Root "Verified adapter isolation for $($configuredBindings.Count) binding(s) (isolationCheckStatus=verified)."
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
    $candidatePath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'learning-candidates.json') -AllowMissing
    if (Test-Path -LiteralPath $candidatePath) {
        Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force -ErrorAction Stop
        $candidateCheck = Test-SquadLearningCandidateState -SquadRoot $Root
        Add-DoctorFinding 'learning-candidates' $(if ($candidateCheck.status -eq 'valid') { 'pass' } else { 'fail' }) `
            $candidatePath $(if ($candidateCheck.status -eq 'valid') { 'Local candidate schema and bounds valid; candidates are not approved.' } else { 'Malformed or restricted candidate state; inspect offline and repair explicitly. No source was rewritten.' })
    }
    if (-not $isFederation -and -not (Test-Path -LiteralPath $team -PathType Leaf)) {
        $hasConnFiles = (Test-Path -LiteralPath (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'connections.json') -AllowMissing) -PathType Leaf) -or
            (Test-Path -LiteralPath (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/squad/workspace-connections.json' -AllowMissing) -PathType Leaf) -or
            (Test-Path -LiteralPath (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/connections.json' -AllowMissing) -PathType Leaf) -or
            (Test-Path -LiteralPath (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $Root 'artifact-connections.json') -AllowMissing) -PathType Leaf) -or
            (Test-Path -LiteralPath (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path '.copilot-tracking/squad/workspace-artifact-connections.json' -AllowMissing) -PathType Leaf)
        if ($hasConnFiles -or $CheckConnectionIsolation -or (-not [string]::IsNullOrWhiteSpace($LeaseRoot))) {
            Invoke-DoctorTemplateMigration -Root $Root -IsFederation $false
            Test-DoctorConnections -Root $Root
        }
        if (-not (Test-Path -LiteralPath $Root) -or @(Get-ChildItem -LiteralPath $Root -Force).Count -eq 0) {
            Add-DoctorFinding 'state' 'pass' $Root 'No squad state; Init remains a separate user choice.'
        }
        elseif (-not $hasConnFiles) { Add-DoctorFinding 'state' 'fail' $Root 'Partial root without team.md or federation.md; explicit recovery required.' }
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
    Invoke-DoctorProjectLearningIndex $Root
    Test-DoctorConnections -Root $Root
    if ($complete) {
        $brief = Invoke-SquadLocalScript -Name 'Get-SquadDispatchBrief.ps1' -Arguments @(
            '-RepoRoot', $RepoRoot, '-SquadRoot', $Root, '-AsJson', '-CheckLedger')
        if ($brief.exitCode -ne 0) {
            Add-DoctorFinding 'dispatch-brief' 'fail' $Root (ConvertTo-SquadRedactedText -Text ($brief.stdout + $brief.stderr))
        }
        else {
            $data = ConvertFrom-Json -InputObject $brief.stdout -AsHashtable
            $blocked = $data.status -ne 'ok' -or
            ($data.ContainsKey('ledgerCheck') -and $data.ledgerCheck.status -ne 'PASS')
            Add-DoctorFinding 'dispatch-brief' $(if ($blocked) { 'fail' } else { 'pass' }) $Root (ConvertTo-SanitizedDoctorBrief -BriefData $data)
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
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -PathType Leaf) {
        Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force -DisableNameChecking
    }
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'SquadProviderAdapter.psm1') -PathType Leaf) {
        Import-Module (Join-Path $PSScriptRoot 'SquadProviderAdapter.psm1') -Force -DisableNameChecking
    }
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
        if ($bundle.manifest.schemaVersions.Contains('connections') -and [string]$bundle.manifest.schemaVersions.connections) {
            $sourceSchemas.Add([pscustomobject]@{ Surface = 'connections'; Version = [string]$bundle.manifest.schemaVersions.connections; Current = '1.0'; Supported = @('0.9', '1.0-preview', '1.0') })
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
    foreach ($name in $script:RequiredRuntimeRelativePaths) {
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
