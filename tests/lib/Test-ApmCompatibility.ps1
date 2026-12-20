#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Tests a real APM clean install and reinstall without an overlay or force.
.DESCRIPTION
    Pins the candidate's self-references to its immutable published commit, installs
    every dependency, and checks that companion artifacts and skills survive.
    Project-owned configuration and customization bytes must survive a reinstall.
    On a pull request, the by-slug package stage defers only the squad paths the
    branch adds, because its bare self-references resolve on the default branch.
.PARAMETER SourceRoot
    Checkout containing the candidate manifest and squad-src.
.PARAMETER Destination
    Empty scratch directory. All logs and results remain there for CI artifacts.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$SourceRoot,

    [Parameter(Mandatory)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadInstall.psm1') -Force
$SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path
$version = (& apm --version) -join "`n"
if ($LASTEXITCODE -ne 0 -or $version -notmatch '(?<![\d.])1\.0\.0(?![\d.+-])') {
    throw "Expected APM CLI 1.0.0, got: $version"
}
$revision = (& git -C $SourceRoot rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $revision -notmatch '^[0-9a-f]{40}$') {
    throw 'Cannot resolve the candidate commit.'
}
if ((Test-Path -LiteralPath $Destination) -and @(Get-ChildItem -LiteralPath $Destination -Force).Count -gt 0) {
    throw "Compatibility test requires an empty destination: $Destination"
}
New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$Destination = (Resolve-Path -LiteralPath $Destination).Path
$manifest = Join-Path $Destination 'apm.yml'
Copy-Item -LiteralPath (Join-Path $SourceRoot 'apm.yml') -Destination $manifest
& (Join-Path $SourceRoot 'scripts/Set-SquadSelfRefPin.ps1') -ApmFile $manifest -Ref $revision

function Invoke-CompatibilityInstall {
    param([string]$Stage, [string]$Root = $Destination, [string[]]$Packages = @())
    $log = Join-Path $Destination "$Stage.log"
    Push-Location $Root
    try {
        & apm install @Packages --target copilot --no-frozen *> $log
        $code = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }
    Get-Content -LiteralPath $log -Tail 25 | ForEach-Object { Write-Host $_ }
    if ($code -ne 0) { throw "APM $Stage failed with exit $code. See $log." }
    Write-Host "APM $Stage passed."
}

function Assert-InstalledSquad {
    param([string]$Root = $Destination)
    foreach ($kind in 'agents', 'prompts', 'instructions') {
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $SourceRoot "squad-src/.github/$kind") -Recurse -File -Filter '*.md') {
            $installed = Join-Path $Root ".github/$kind/$($file.Name)"
            if (-not (Test-Path -LiteralPath $installed -PathType Leaf)) {
                throw "Missing installed artifact: $installed"
            }
            $expected = (Get-Content -LiteralPath $file.FullName -Raw).Replace("`r`n", "`n")
            $actual = (Get-Content -LiteralPath $installed -Raw).Replace("`r`n", "`n")
            if ($actual -cne $expected) { throw "Installed artifact content changed: $installed" }
        }
    }
    foreach ($skill in Get-ChildItem -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills') -Directory) {
        $installed = Join-Path $Root ".agents/skills/$($skill.Name)/SKILL.md"
        if (-not (Test-Path -LiteralPath $installed -PathType Leaf)) { throw "Missing installed skill: $installed" }
    }
    foreach ($relative in @(
            '.github/agents/experiment-designer.agent.md'
            '.github/instructions/experiment-designer.instructions.md'
            '.github/agents/sssc-planner.agent.md'
            '.github/instructions/sssc-planner.instructions.md'
        )) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $relative) -PathType Leaf)) {
            throw "Missing colliding HVE Core companion: $relative"
        }
    }
}

Invoke-CompatibilityInstall -Stage 'clean'
Assert-InstalledSquad
$projectAgent = Join-Path $Destination '.github/agents/project-owned.agent.md'
$projectBytes = "---`nname: Project owned`ndescription: Preserved project customization`n---`nProject-owned bytes.`n"
Set-Content -LiteralPath $projectAgent -Value $projectBytes -NoNewline
Add-Content -LiteralPath $manifest -Value "`nx-project-owned: preserved"
$manifestBytes = Get-Content -LiteralPath $manifest -Raw
Invoke-CompatibilityInstall -Stage 'reinstall'
Assert-InstalledSquad
if ((Get-Content -LiteralPath $manifest -Raw) -cne $manifestBytes) { throw 'Reinstall changed the project manifest.' }
if ((Get-Content -LiteralPath $projectAgent -Raw) -cne $projectBytes) { throw 'Reinstall changed a project-owned agent.' }

$consumer = Join-Path $Destination 'consumer'
New-Item -ItemType Directory -Path $consumer | Out-Null
$packageInstall = 'passed'
try {
    Invoke-CompatibilityInstall -Stage 'package' -Root $consumer -Packages @("microsoft/hve-squad#$revision")
}
catch {
    # Installed by slug, the package's bare self-references resolve on the default branch,
    # so squad paths an unmerged pull request ADDS install only after merge. Defer exactly
    # those; any other failure, or this one outside a pull request, stays fatal.
    if ($env:GITHUB_EVENT_NAME -ne 'pull_request') { throw }
    $global:LASTEXITCODE = 1
    $deferred = @(Assert-TolerableInstallFailure -InstallLog (Join-Path $Destination 'package.log') -SourceRoot $SourceRoot)
    # The pwsh step wrapper exits with $LASTEXITCODE; the accepted deferral is not a failure.
    $global:LASTEXITCODE = 0
    $packageInstall = "deferred until merge: $($deferred -join ', ')"
    Write-Warning "APM package install by slug $packageInstall."
}
if ($packageInstall -eq 'passed') { Assert-InstalledSquad -Root $consumer }

$result = [ordered]@{
    platform = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
    apm = $version
    revision = $revision
    clean = 'passed'
    reinstall = 'passed'
    packageInstall = $packageInstall
    projectConfiguration = 'preserved'
}
$result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Destination 'result.json') -Encoding utf8NoBOM
$result | ConvertTo-Json | Write-Host
