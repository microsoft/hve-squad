#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Materializes the HVE Squad Studio canvas extension for APM, repository, user, or session scope.
.DESCRIPTION
    AI cost: none. Copies the shipped HVE Squad Studio extension (`extensions/hve-squad-studio`)
    into `.github/extensions/hve-squad-studio` (repository), `$COPILOT_HOME/extensions/hve-squad-studio`
    (user), or a session state extensions folder (session) while rejecting symlinks/reparse points.
    It then composes the hve-core canvases pinned in `hve-core.lock.json` into Studio, verifying
    each file's SHA-256. Plugin installations ship them composed and load Studio through
    `plugin.json` without running this script.
.PARAMETER Scope
    Target extension discovery scope: `repository` (default), `user`, or `session`.
.PARAMETER RepoRoot
    Consumer repository root when `-Scope repository` is selected.
.PARAMETER CopilotHome
    Overrides `$env:COPILOT_HOME` (defaults to `~/.copilot`) when `-Scope user` is selected.
.PARAMETER SessionStatePath
    Session state directory when `-Scope session` is selected.
.PARAMETER HveCoreRoot
    A local hve-core checkout to compose the canvases from instead of downloading them.
.PARAMETER SkipCoreCanvases
    Installs Studio without the hve-core canvases.
.PARAMETER Check
    Verifies whether the target directory matches the shipped HVE Squad Studio files without writing.
#>
[CmdletBinding()]
param(
    [ValidateSet('repository', 'user', 'session')]
    [string]$Scope = 'repository',

    [string]$RepoRoot = (Get-Location).ProviderPath,

    [string]$CopilotHome = $(if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.copilot' }),

    [string]$SessionStatePath = '',

    [string]$HveCoreRoot = '',

    [switch]$SkipCoreCanvases,

    [switch]$Check
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-NoReparsePoint {
    param([Parameter(Mandatory)][string]$Path)
    $cursor = [IO.Path]::GetFullPath($Path)
    while ($cursor) {
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Refusing symlink or reparse point path: $cursor"
        }
        $parent = Split-Path -Path $cursor -Parent
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
}

$sourceDir = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../extensions/hve-squad-studio'))
if ($HveCoreRoot) { $HveCoreRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($HveCoreRoot) }
if (-not (Test-Path -LiteralPath (Join-Path $sourceDir 'extension.mjs') -PathType Leaf)) {
    throw "Shipped HVE Squad Studio source not found at '$sourceDir'."
}
Assert-NoReparsePoint -Path $sourceDir

$targetRoot = switch ($Scope) {
    'repository' {
        if ([string]::IsNullOrWhiteSpace($RepoRoot)) { throw 'RepoRoot is required for repository scope.' }
        Join-Path ([IO.Path]::GetFullPath($RepoRoot)) '.github/extensions/hve-squad-studio'
    }
    'user' {
        if ([string]::IsNullOrWhiteSpace($CopilotHome)) { throw 'CopilotHome is required for user scope.' }
        Join-Path ([IO.Path]::GetFullPath($CopilotHome)) 'extensions/hve-squad-studio'
    }
    'session' {
        if ([string]::IsNullOrWhiteSpace($SessionStatePath)) { throw 'SessionStatePath is required for session scope.' }
        Join-Path ([IO.Path]::GetFullPath($SessionStatePath)) 'extensions/hve-squad-studio'
    }
}
Assert-NoReparsePoint -Path $targetRoot

$sourceFiles = @(Get-ChildItem -LiteralPath $sourceDir -Recurse -File -Force | Sort-Object FullName)
foreach ($file in $sourceFiles) {
    Assert-NoReparsePoint -Path $file.FullName
}

# Installed copies carry the retired-agent map beside the extension.
$manifestSource = Join-Path $PSScriptRoot '../references/role-charters.json'
$copies = [ordered]@{}
foreach ($file in $sourceFiles) {
    $copies[[IO.Path]::GetRelativePath($sourceDir, $file.FullName).Replace('\', '/')] = $file.FullName
}
if (Test-Path -LiteralPath $manifestSource -PathType Leaf) {
    $copies['role-charters.json'] = [IO.Path]::GetFullPath($manifestSource)
}

$lock = $null
$composed = @($copies.Keys | Where-Object { $_ -like 'hve-core/extensions/*/canvas.mjs' })
$lockPath = Join-Path $sourceDir 'hve-core.lock.json'
if (-not $SkipCoreCanvases -and $composed.Count -eq 0 -and (Test-Path -LiteralPath $lockPath -PathType Leaf)) {
    Import-Module (Join-Path $PSScriptRoot 'SquadStudioCore.psm1') -Force
    $lock = ConvertFrom-SquadCoreCanvasLock -Json ([IO.File]::ReadAllText($lockPath))
}

if ($Check) {
    $drifted = [Collections.Generic.List[string]]::new()
    foreach ($rel in $copies.Keys) {
        $destFile = Join-Path $targetRoot $rel
        if (-not (Test-Path -LiteralPath $destFile -PathType Leaf)) {
            $drifted.Add($rel)
            continue
        }
        if ((Get-FileHash -LiteralPath $destFile -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $copies[$rel] -Algorithm SHA256).Hash) {
            $drifted.Add($rel)
        }
    }
    if ($lock) {
        foreach ($rel in @(Test-SquadCoreCanvases -Lock $lock -Destination $targetRoot)) { $drifted.Add($rel) }
    }
    $receipt = [ordered]@{
        status = if ($drifted.Count -eq 0) { 'up-to-date' } else { 'drift-detected' }
        scope = $Scope
        source = $sourceDir
        destination = $targetRoot
        missingOrChanged = @($drifted)
    }
    Write-Output ($receipt | ConvertTo-Json -Depth 5)
    if ($drifted.Count -gt 0) { exit 2 }
    exit 0
}

$coreCanvases = if ($composed.Count -gt 0) { 'shipped' } elseif ($SkipCoreCanvases) { 'skipped' } else { 'unavailable' }
$content = $null
if ($lock) {
    try {
        $content = Get-SquadCoreCanvasContent -Lock $lock -ReadSource {
            param($source)
            if ($HveCoreRoot) { return , [IO.File]::ReadAllBytes((Join-Path $HveCoreRoot $source)) }
            $uri = "https://raw.githubusercontent.com/microsoft/hve-core/$($lock.commit)/$source"
            $response = Invoke-WebRequest -Uri $uri -MaximumRetryCount 3 -RetryIntervalSec 2 -TimeoutSec 60
            return , $response.RawContentStream.ToArray()
        }
        $coreCanvases = "composed from hve-core@$($lock.commit.Substring(0, 7))"
    }
    catch {
        Write-Warning "Installing Studio without the hve-core canvases: $($_.Exception.Message)"
    }
}

$written = [Collections.Generic.List[string]]::new()
function Write-StudioFile {
    param([string]$Relative, [byte[]]$Bytes)
    $destFile = Join-Path $targetRoot $Relative
    $destParent = Split-Path -Path $destFile -Parent
    if (-not (Test-Path -LiteralPath $destParent -PathType Container)) {
        New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    }
    Assert-NoReparsePoint -Path $destParent
    [IO.File]::WriteAllBytes($destFile, $Bytes)
    $written.Add($Relative)
}
foreach ($rel in $copies.Keys) {
    Write-StudioFile -Relative $rel -Bytes ([IO.File]::ReadAllBytes($copies[$rel]))
}
if ($content) {
    foreach ($rel in $content.Keys) { Write-StudioFile -Relative $rel -Bytes $content[$rel] }
}

$receipt = [ordered]@{
    status = 'installed'
    scope = $Scope
    source = $sourceDir
    destination = $targetRoot
    filesWritten = @($written)
    coreCanvases = $coreCanvases
    nextStep = 'Reload extensions in GitHub Copilot (or open a new session) and select HVE Squad Studio from Canvases.'
}
Write-Output ($receipt | ConvertTo-Json -Depth 5)
