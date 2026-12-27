#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Regenerates the lock of hve-core canvas files that HVE Squad Studio composes.
.DESCRIPTION
    Reads the allowlisted extensions from scripts/hve-core-allowlist.json at one hve-core
    commit and records every file they need with its SHA-256. Update-ApmDependencies.ps1
    runs this when it moves the pin.
.PARAMETER Ref
    The hve-core commit. Defaults to the SHA pinned in the apm file.
.PARAMETER HveCoreRoot
    An existing checkout of that commit. Without it, the commit is fetched from GitHub.
.PARAMETER Check
    Exits 1 when the committed lock differs from what would be generated.
#>
[CmdletBinding()]
param(
    [string]$Ref,
    [string]$HveCoreRoot,
    [string]$ApmFile = (Join-Path (Split-Path -Parent $PSScriptRoot) 'apm.yml'),
    [string]$AllowlistPath = (Join-Path $PSScriptRoot 'hve-core-allowlist.json'),
    [string]$LockPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'squad-src/.github/skills/squad/extensions/hve-squad-studio/hve-core.lock.json'),
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# .NET file APIs resolve relative paths against the process folder, not the PowerShell location.
$ApmFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ApmFile)
$LockPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LockPath)
if ($HveCoreRoot) { $HveCoreRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($HveCoreRoot) }

Import-Module (Join-Path $PSScriptRoot 'HveCoreAllowlist.psm1') -Force
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'squad-src/.github/skills/squad/scripts/SquadStudioCore.psm1') -Force

if (-not $Ref) {
    $Ref = [regex]::Match([IO.File]::ReadAllText($ApmFile), 'microsoft/hve-core/[^\s#]+#([0-9a-f]{40})').Groups[1].Value
    if (-not $Ref) { throw "No pinned microsoft/hve-core SHA was found in '$ApmFile'." }
}
if ($Ref -cnotmatch '^[0-9a-f]{40}$') { throw 'Ref must be a full commit SHA.' }
$allowlist = Get-HveCoreAllowlist -Path $AllowlistPath
if ($allowlist.Extensions.Count -eq 0) { throw 'The allowlist includes no canvas extensions.' }

$temporary = $null
try {
    if (-not $HveCoreRoot) {
        $temporary = Join-Path ([IO.Path]::GetTempPath()) "hve-canvas-$([guid]::NewGuid().ToString('N'))"
        git init --quiet $temporary
        git -C $temporary remote add origin 'https://github.com/microsoft/hve-core.git'
        git -C $temporary fetch --quiet --depth 1 origin $Ref
        if ($LASTEXITCODE -ne 0) { throw "git fetch failed for microsoft/hve-core@$Ref." }
        git -C $temporary -c core.autocrlf=false checkout --quiet FETCH_HEAD -- plugins/base
        if ($LASTEXITCODE -ne 0) { throw "git checkout failed for microsoft/hve-core@$Ref." }
        $HveCoreRoot = $temporary
    }
    elseif (Test-Path -LiteralPath (Join-Path $HveCoreRoot '.git')) {
        $head = (git -C $HveCoreRoot rev-parse HEAD).Trim()
        if ($head -cne $Ref) { throw "HVE Core checkout is $head, not $Ref." }
    }

    $lock = New-SquadCoreCanvasLock -HveCoreRoot $HveCoreRoot -Commit $Ref -Extensions $allowlist.Extensions
    $json = (($lock | ConvertTo-Json -Depth 5) -replace "`r`n", "`n") + "`n"
}
finally {
    if ($temporary -and (Test-Path -LiteralPath $temporary)) { Remove-Item -LiteralPath $temporary -Recurse -Force }
}

if ($Check) {
    $current = if (Test-Path -LiteralPath $LockPath) { [IO.File]::ReadAllText($LockPath) -replace "`r`n", "`n" } else { '' }
    if ($current -cne $json) {
        Write-Error "Core canvas lock is out of date: run scripts/Update-HveCoreCanvasLock.ps1." -ErrorAction Continue
        exit 1
    }
    "Core canvas lock matches microsoft/hve-core@$Ref."
    return
}
[IO.File]::WriteAllText($LockPath, $json, [Text.UTF8Encoding]::new($false))
"Wrote $(@($lock.files).Count) core canvas files for microsoft/hve-core@$($Ref.Substring(0, 7)) to $LockPath"
