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
    first-learning question. -Storage saves the storage suggestion; -ReviewMode
    saves whether the Coordinator asks where each new learning goes
    (ask-per-learning) or keeps new learnings private without asking (quiet).
    A 1.0 file stays 1.0 unless -ReviewMode is given; a 2.0 file stays 2.0 and
    keeps its switches and display-only suggested destination. -ReviewMode is
    refused (settings-switches-enabled) while a 1.0 file has an enabled switch,
    because 2.0 switches stay display-only. This does not
    connect, authenticate, install, query, deploy, publish or enable any remote
    switch. An unverified binding leaves effective storage local-only.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [ValidateSet('local-only', 'organization-github', 'sharepoint-tenant', 'managed-tenant')]
    [string]$Storage,
    [string]$ConnectionBindingId,
    [ValidateSet('quiet', 'ask-per-learning')]
    [string]$ReviewMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$lock = $null
$temporary = $null
$current = $null

function Write-StorageResult {
    param([string]$Status, [string]$ReasonCode, [string]$SavedStorage, [string]$SavedReviewMode = '')
    $result = [ordered]@{
        status = $Status
        reasonCode = $ReasonCode
        storage = $SavedStorage
        effectiveStorage = 'local-only'
    }
    if ($SavedReviewMode) { $result['reviewMode'] = $SavedReviewMode }
    $result | ConvertTo-Json -Compress
}

try {
    if (-not (Test-Path -LiteralPath $SquadRoot -PathType Container)) { throw 'settings-unavailable' }
    $SquadRoot = [IO.Path]::GetFullPath($SquadRoot)
    & $module { param($path) Assert-LearningUnlinked $path } $SquadRoot
    $hasStorage = $PSBoundParameters.ContainsKey('Storage')
    $hasReviewMode = $PSBoundParameters.ContainsKey('ReviewMode')
    if (-not $hasStorage -and -not $hasReviewMode) { throw 'settings-invalid' }
    if ((-not $hasStorage -and $PSBoundParameters.ContainsKey('ConnectionBindingId')) -or
        ($hasStorage -and (($Storage -ceq 'local-only' -and $PSBoundParameters.ContainsKey('ConnectionBindingId')) -or
            ($Storage -cne 'local-only' -and
                ($ConnectionBindingId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
                    $ConnectionBindingId.Length -gt 64))))) { throw 'binding-invalid' }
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
    }
    if (-not $currentIsV2 -and $hasReviewMode -and $current -and
        @(@('query', 'propose', 'feedback') | Where-Object { [bool]$current['switches'][$_] }).Count -gt 0) {
        # 2.0 switches stay display-only, so saving a review mode would end an
        # enabled 1.0 opt-in. Keep the 1.0 preference unchanged instead.
        throw 'settings-switches-enabled'
    }
    if ($currentIsV2 -or $hasReviewMode) {
        # Versioned 2.0 preference: storage suggestion plus the per-learning
        # review mode. Switches and any suggested destination are preserved.
        Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force
        $currentStorage = if ($current -and $current.ContainsKey('storage')) { [string]$current['storage'] } else { 'local-only' }
        $currentBinding = if ($current -and $current.ContainsKey('connectionBindingId')) { [string]$current['connectionBindingId'] } else { '' }
        $currentMode = if ($currentIsV2) { [string]$current['reviewMode'] } else { '' }
        $nextStorage = if ($hasStorage) { $Storage } else { $currentStorage }
        $nextBinding = if ($hasStorage) { $(if ($Storage -ceq 'local-only') { '' } else { $ConnectionBindingId }) } else { $currentBinding }
        $nextMode = if ($hasReviewMode) { $ReviewMode } elseif ($currentMode) { $currentMode } else { 'quiet' }
        if ($currentIsV2 -and $nextStorage -ceq $currentStorage -and $nextBinding -ceq $currentBinding -and
            $nextMode -ceq $currentMode) {
            Write-StorageResult 'unchanged' 'selection-unchanged' $currentStorage $currentMode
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
        if ($hasStorage -or $nextStorage -cne 'local-only' -or ($current -and $current.ContainsKey('storage'))) {
            $document['storage'] = $nextStorage
        }
        if ($nextStorage -cne 'local-only') { $document['connectionBindingId'] = $nextBinding }
        if ($currentIsV2 -and $current.ContainsKey('suggestedDestination')) {
            $document['suggestedDestination'] = $current['suggestedDestination']
        }
        if (-not (Test-SquadArtifactContract -Name 'learning-settings.v2' -Value $document).valid) { throw 'settings-invalid' }
        $bytes = $utf8.GetBytes((ConvertTo-Json -InputObject $document -Depth 6 -Compress))
        if ($bytes.Length -gt 2048) { throw 'settings-invalid' }
        $temporary = Join-Path $SquadRoot ('.learning-settings.' + [guid]::NewGuid().ToString('N') + '.tmp')
        $stream = [IO.FileStream]::new($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) }
        finally { $stream.Dispose() }
        [IO.File]::Move($temporary, $path, $true)
        Write-StorageResult 'saved' $(if ($nextStorage -ceq 'local-only') { 'local-only' } else { 'binding-unverified' }) `
            $nextStorage $nextMode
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
    $deniedStorage = if ($current -and $current.ContainsKey('storage')) { [string]$current['storage'] } else { 'local-only' }
    Write-StorageResult 'denied' $reason $deniedStorage
    exit 2
}
finally {
    if ($temporary -and (Test-Path -LiteralPath $temporary)) { Remove-Item -LiteralPath $temporary -Force }
    if ($lock) { $lock.Dispose() }
}
