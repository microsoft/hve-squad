#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Persist one optional, explicitly requested local learning preference.
.DESCRIPTION
    Run only from a user-initiated settings action, such as the answer to the
    first-learning question or a request to change where learnings go.
    -Storage saves the storage suggestion. -ReviewMode saves whether the
    Coordinator asks where each new learning goes (ask-per-learning, with an
    optional -Route pre-selected next time) or follows a standing route
    (route, with -Route private|project|organization|global|off).
    -ConnectionBindingId with -Route organization names the organization
    binding. A saved route is the user's standing consent for that
    destination's routed action only; it never falls back to private or
    Global, and a Global batch still needs its own confirmation. Only new
    learnings follow a change; saved entries never move. -RerouteQueued moves
    this root's unsent outbox items to the new route. The result reports
    route and previousRoute. A 1.0 file stays 1.0 unless -ReviewMode or -Route
    is given; a 2.0 file stays 2.0 and keeps its switches. -ReviewMode is
    refused (settings-switches-enabled) while a 1.0 file has an enabled switch,
    because 2.0 switches stay display-only. This does not connect,
    authenticate, install, query, deploy, publish or enable any remote switch.
    An unverified binding leaves effective storage local-only.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [ValidateSet('local-only', 'organization-github', 'sharepoint-tenant', 'managed-tenant')]
    [string]$Storage,
    [string]$ConnectionBindingId,
    [ValidateSet('ask-per-learning', 'route')]
    [string]$ReviewMode,
    [ValidateSet('private', 'project', 'organization', 'global', 'off')]
    [string]$Route,
    [switch]$RerouteQueued
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$lock = $null
$temporary = $null
$current = $null

$script:PreviousRoute = $null
$script:Rerouted = $null

function Write-StorageResult {
    param([string]$Status, [string]$ReasonCode, [string]$SavedStorage, [string]$SavedReviewMode = '', $SavedRoute = $null)
    $result = [ordered]@{
        status = $Status
        reasonCode = $ReasonCode
        storage = $SavedStorage
        effectiveStorage = 'local-only'
    }
    if ($SavedReviewMode) {
        $result['reviewMode'] = $SavedReviewMode
        $result['route'] = $SavedRoute
        $result['previousRoute'] = $script:PreviousRoute
    }
    if ($null -ne $script:Rerouted) { $result['rerouted'] = $script:Rerouted }
    $result | ConvertTo-Json -Compress -Depth 4
}

function Get-RouteKey {
    param($Value)
    if ($null -eq $Value) { return '' }
    "$($Value['scope'])|$(if (@($Value.Keys) -ccontains 'connectionBindingId') { $Value['connectionBindingId'] })"
}

try {
    if (-not (Test-Path -LiteralPath $SquadRoot -PathType Container)) { throw 'settings-unavailable' }
    $SquadRoot = [IO.Path]::GetFullPath($SquadRoot)
    & $module { param($path) Assert-LearningUnlinked $path } $SquadRoot
    $hasStorage = $PSBoundParameters.ContainsKey('Storage')
    $hasReviewMode = $PSBoundParameters.ContainsKey('ReviewMode')
    $hasRoute = $PSBoundParameters.ContainsKey('Route')
    $hasBinding = $PSBoundParameters.ContainsKey('ConnectionBindingId')
    if (-not $hasStorage -and -not $hasReviewMode -and -not $hasRoute) { throw 'settings-invalid' }
    if (($hasStorage -and $hasRoute) -or ($ReviewMode -ceq 'route' -and -not $hasRoute) -or
        ($RerouteQueued -and $ReviewMode -cne 'route')) { throw 'settings-invalid' }
    # Without -Storage, a binding ID names the organization route's binding.
    $routeBinding = ''
    if (-not $hasStorage -and $hasBinding) {
        if ($Route -cne 'organization' -or $ConnectionBindingId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
            $ConnectionBindingId.Length -gt 64) { throw 'binding-invalid' }
        $routeBinding = $ConnectionBindingId
    }
    elseif ($hasStorage -and (($Storage -ceq 'local-only' -and $hasBinding) -or
            ($Storage -cne 'local-only' -and
                ($ConnectionBindingId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
                    $ConnectionBindingId.Length -gt 64)))) { throw 'binding-invalid' }
    $path = Join-Path $SquadRoot 'learning-settings.json'
    $key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
        [Text.Encoding]::UTF8.GetBytes($SquadRoot.ToLowerInvariant()))).Substring(0, 16)
    $deadline = [datetime]::UtcNow.AddSeconds(3)
    while ($null -eq $lock) {
        try {
            $lock = [IO.FileStream]::new(
                (Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$key.lock"),
                [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        }
        catch [IO.IOException] {
            if ([datetime]::UtcNow -gt $deadline) { throw 'settings-busy' }
            Start-Sleep -Milliseconds 100
        }
    }
    $currentIsV2 = $false
    if (Test-Path -LiteralPath $path) {
        & $module { param($file) Assert-LearningUnlinked $file } $path
        $existing = & $module { param($root) Read-LearningSettings $root } $SquadRoot
        if ($existing -is [string]) {
            if ($existing -cne 'valid') { throw 'settings-invalid' }
        }
        elseif ([string]$existing.status -ceq 'configured-disabled') { $currentIsV2 = $true }
        else { throw 'settings-invalid' }
        $current = & $module { param($file) Read-LearningJson $file 2048 } $path
        if ($currentIsV2) {
            # A legacy reviewMode quiet reads as route off.
            $current = & $module { param($settings) ConvertTo-LearningSettingsRoute $settings } $current
            $script:PreviousRoute = $existing.route
        }
    }
    $hasRouting = $hasReviewMode -or $hasRoute
    if (-not $currentIsV2 -and $hasRouting -and $current -and
        @(@('query', 'propose', 'feedback') | Where-Object { [bool]$current['switches'][$_] }).Count -gt 0) {
        # 2.0 switches stay display-only, so saving a review mode would end an
        # enabled 1.0 opt-in. Keep the 1.0 preference unchanged instead.
        throw 'settings-switches-enabled'
    }
    if ($currentIsV2 -or $hasRouting) {
        # Versioned 2.0 preference: storage suggestion, the per-learning review
        # mode and the standing route. Switches are preserved.
        Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force
        $keys = if ($current) { @($current.Keys) } else { @() }
        $currentStorage = if ($keys -ccontains 'storage') { [string]$current['storage'] } else { 'local-only' }
        $currentBinding = if ($keys -ccontains 'connectionBindingId') { [string]$current['connectionBindingId'] } else { '' }
        $currentMode = if ($currentIsV2) { [string]$current['reviewMode'] } else { '' }
        $currentRoute = if ($currentIsV2) { $script:PreviousRoute } else { $null }
        $nextStorage = if ($hasStorage) { $Storage } else { $currentStorage }
        $nextBinding = if ($hasStorage) { $(if ($Storage -ceq 'local-only') { '' } else { $ConnectionBindingId }) } else { $currentBinding }
        # -Route alone keeps a saved mode; with no saved mode it saves a route.
        $nextMode = if ($hasReviewMode) { $ReviewMode } elseif ($currentMode) { $currentMode } else { 'route' }
        $nextRoute = $currentRoute
        if ($hasRoute) {
            $nextRoute = [ordered]@{ scope = $Route }
            $keepBinding = $Route -ceq 'organization' -and $null -ne $currentRoute -and
                $currentRoute['scope'] -ceq 'organization' -and @($currentRoute.Keys) -ccontains 'connectionBindingId'
            if ($routeBinding) { $nextRoute['connectionBindingId'] = $routeBinding }
            elseif ($keepBinding) { $nextRoute['connectionBindingId'] = [string]$currentRoute['connectionBindingId'] }
        }
        if ($nextMode -ceq 'route' -and $null -eq $nextRoute) { throw 'settings-invalid' }
        if ($currentIsV2 -and $nextStorage -ceq $currentStorage -and $nextBinding -ceq $currentBinding -and
            $nextMode -ceq $currentMode -and (Get-RouteKey $nextRoute) -ceq (Get-RouteKey $currentRoute) -and
            -not $RerouteQueued) {
            Write-StorageResult 'unchanged' 'selection-unchanged' $currentStorage $currentMode $currentRoute
            return
        }
        $switches = if ($current) { $current['switches'] } else {
            @{ query = $false; propose = $false; feedback = $false }
        }
        $document = [ordered]@{
            schemaVersion = '2.0'
            reviewMode = $nextMode
            switches = [ordered]@{
                query = [bool]$switches['query']
                propose = [bool]$switches['propose']
                feedback = [bool]$switches['feedback']
            }
        }
        if ($hasStorage -or $nextStorage -cne 'local-only' -or ($current -and @($current.Keys) -ccontains 'storage')) {
            $document['storage'] = $nextStorage
        }
        if ($nextStorage -cne 'local-only') { $document['connectionBindingId'] = $nextBinding }
        if ($null -ne $nextRoute) { $document['route'] = $nextRoute }
        if (-not (Test-SquadArtifactContract -Name 'learning-settings.v2' -Value $document).valid) { throw 'settings-invalid' }
        $bytes = $utf8.GetBytes((ConvertTo-Json -InputObject $document -Depth 6 -Compress))
        if ($bytes.Length -gt 2048) { throw 'settings-invalid' }
        $temporary = Join-Path $SquadRoot ('.learning-settings.' + [guid]::NewGuid().ToString('N') + '.tmp')
        $stream = [IO.FileStream]::new($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) }
        finally { $stream.Dispose() }
        [IO.File]::Move($temporary, $path, $true)
        if ($null -ne $nextRoute -and $nextMode -ceq 'route') {
            # Only unsent outbox items of this root follow the new route; a
            # failure here never undoes the saved setting.
            try {
                Import-Module (Join-Path $PSScriptRoot 'SquadLearningRoute.psm1') -Force
                $moved = Move-SquadLearningOutbox -Root $SquadRoot -Route $nextRoute -Reroute:$RerouteQueued
                if ($RerouteQueued) { $script:Rerouted = $moved }
            }
            catch {
                if ($RerouteQueued) { $script:Rerouted = [ordered]@{ status = 'failed'; reasonCode = 'outbox-invalid' } }
            }
        }
        Write-StorageResult 'saved' $(if ($nextStorage -ceq 'local-only') { 'local-only' } else { 'binding-unverified' }) `
            $nextStorage $nextMode $nextRoute
        return
    }
    $saved = if ($current) { [string]$current['storage'] } else { 'local-only' }
    $chosenId = if ($Storage -ceq 'local-only') { $null } else { $ConnectionBindingId }
    if ($saved -ceq $Storage -and
        ((!$current -and $null -eq $chosenId) -or
            ($current -and $current['connectionBindingId'] -ceq $chosenId))) {
        Write-StorageResult 'unchanged' 'selection-unchanged' $saved
        return
    }
    $switches = if ($current) { $current['switches'] } else {
        @{ query = $false; propose = $false; feedback = $false }
    }
    $document = [ordered]@{
        schemaVersion = '1.0'
        storage = $Storage
        connectionBindingId = $chosenId
        switches = [ordered]@{
            query = [bool]$switches['query']
            propose = [bool]$switches['propose']
            feedback = [bool]$switches['feedback']
        }
    }
    $bytes = $utf8.GetBytes((ConvertTo-Json -InputObject $document -Depth 4 -Compress))
    if ($bytes.Length -gt 2048) { throw 'settings-invalid' }
    $temporary = Join-Path $SquadRoot ('.learning-settings.' + [guid]::NewGuid().ToString('N') + '.tmp')
    $stream = [IO.FileStream]::new($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
    [IO.File]::Move($temporary, $path, $true)
    Write-StorageResult 'saved' $(if ($Storage -ceq 'local-only') { 'local-only' } else { 'binding-unverified' }) $Storage
}
catch {
    $reason = if ($_.Exception.Message -in @('binding-invalid', 'settings-invalid', 'settings-busy', 'settings-switches-enabled')) {
        $_.Exception.Message
    } else { 'settings-unavailable' }
    $deniedStorage = if ($current -and @($current.Keys) -ccontains 'storage') { [string]$current['storage'] } else { 'local-only' }
    Write-StorageResult 'denied' $reason $deniedStorage
    exit 2
}
finally {
    if ($temporary -and (Test-Path -LiteralPath $temporary)) { Remove-Item -LiteralPath $temporary -Force }
    if ($lock) { $lock.Dispose() }
}
