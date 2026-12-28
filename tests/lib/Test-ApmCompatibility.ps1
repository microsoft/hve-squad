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
    param(
        [string]$Root = $Destination,
        [switch]$SkipSourceContentCheck
    )
    foreach ($kind in 'agents', 'prompts', 'instructions') {
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $SourceRoot "squad-src/.github/$kind") -Recurse -File -Filter '*.md') {
            $installed = Join-Path $Root ".github/$kind/$($file.Name)"
            if (-not (Test-Path -LiteralPath $installed -PathType Leaf)) {
                throw "Missing installed artifact: $installed"
            }
            if (-not $SkipSourceContentCheck) {
                $expected = (Get-Content -LiteralPath $file.FullName -Raw).Replace("`r`n", "`n")
                $actual = (Get-Content -LiteralPath $installed -Raw).Replace("`r`n", "`n")
                if ($actual -cne $expected) { throw "Installed artifact content changed: $installed" }
            }
        }
    }
    foreach ($skill in Get-ChildItem -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills') -Directory) {
        $installed = Join-Path $Root ".agents/skills/$($skill.Name)/SKILL.md"
        if (-not (Test-Path -LiteralPath $installed -PathType Leaf)) { throw "Missing installed skill: $installed" }
    }
    # Every declared dependency must land, including same-named files APM 1.0.0 would collapse
    # without an alias. Read from the manifest so an HVE Core re-pin cannot leave a stale list here.
    $declared = @(Select-String -LiteralPath (Join-Path $SourceRoot 'apm.yml') -Pattern '^\s*-\s+(?:git:\s+)?([\w.-]+/[\w.-]+/[^\s#]+)' |
            ForEach-Object { $_.Matches[0].Groups[1].Value })
    if (-not $declared.Count) { throw 'The manifest declares no dependencies to verify.' }
    foreach ($dependency in $declared) {
        $name = $dependency.Split('/')[-1]
        $relative = switch -Regex ($name) {
            '\.agent\.md$' { ".github/agents/$name" }
            '\.prompt\.md$' { ".github/prompts/$name" }
            '\.instructions\.md$' { ".github/instructions/$name" }
            default { ".agents/skills/$name/SKILL.md" }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $Root $relative) -PathType Leaf)) {
            throw "Missing installed dependency: $dependency ($relative)"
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
# APM 1.0.0 does not carry a package ref into bare self-references; it resolves
# those from the default branch even when the root package is pinned. The clean
# and reinstall stages pin the copied manifest, so they provide the exact-byte
# assertion for candidate content. Here, verify package installation completeness.
$packageInstall = 'passed'
try {
    Invoke-CompatibilityInstall -Stage 'package' -Root $consumer -Packages @("microsoft/hve-squad#$revision")
}
catch {
    # A candidate that adds a self-reference cannot install as a package until it merges,
    # because APM commits nothing. Any other failure still throws here.
    Assert-TolerableInstallFailure -InstallLog (Join-Path $Destination 'package.log') -SourceRoot $SourceRoot
    $packageInstall = 'skipped: self-references not yet on the default branch'
    # GitHub's pwsh steps end with `exit $LASTEXITCODE`, so the tolerated apm code would fail the job.
    $global:LASTEXITCODE = 0
}
if ($packageInstall -eq 'passed') {
    Assert-InstalledSquad -Root $consumer -SkipSourceContentCheck
}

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
