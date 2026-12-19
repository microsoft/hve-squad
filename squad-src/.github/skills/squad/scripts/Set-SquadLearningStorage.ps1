#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Persist one optional, explicitly requested local learning storage preference.
.DESCRIPTION
    Run only from a user-initiated settings action. This does not connect, authenticate,
    install, query, deploy, publish or enable any remote switch. An unverified binding
    leaves effective storage local-only without changing the saved choice.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)]
    [ValidateSet('local-only', 'organization-github', 'sharepoint-tenant', 'managed-tenant')]
    [string]$Storage,
    [string]$ConnectionBindingId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$lock = $null
$temporary = $null
$current = $null

function Write-StorageResult {
    param([string]$Status, [string]$ReasonCode, [string]$SavedStorage)
    [ordered]@{
        status = $Status
        reasonCode = $ReasonCode
        storage = $SavedStorage
        effectiveStorage = 'local-only'
    } | ConvertTo-Json -Compress
}

try {
    if (-not (Test-Path -LiteralPath $SquadRoot -PathType Container)) { throw 'settings-unavailable' }
    $SquadRoot = [IO.Path]::GetFullPath($SquadRoot)
    & $module { param($path) Assert-LearningUnlinked $path } $SquadRoot
    if (($Storage -ceq 'local-only' -and $PSBoundParameters.ContainsKey('ConnectionBindingId')) -or
        ($Storage -cne 'local-only' -and
            ($ConnectionBindingId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
                $ConnectionBindingId.Length -gt 64))) { throw 'binding-invalid' }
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
    if (Test-Path -LiteralPath $path) {
        & $module { param($file) Assert-LearningUnlinked $file } $path
        if ((& $module { param($root) Read-LearningSettings $root } $SquadRoot) -cne 'valid') {
            throw 'settings-invalid'
        }
        $current = & $module { param($file) Read-LearningJson $file 2048 } $path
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
    $reason = if ($_.Exception.Message -in @('binding-invalid', 'settings-invalid', 'settings-busy')) {
        $_.Exception.Message
    } else { 'settings-unavailable' }
    Write-StorageResult 'denied' $reason $(if ($current) { [string]$current['storage'] } else { 'local-only' })
    exit 2
}
finally {
    if ($temporary -and (Test-Path -LiteralPath $temporary)) { Remove-Item -LiteralPath $temporary -Force }
    if ($lock) { $lock.Dispose() }
}
