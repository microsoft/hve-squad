#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Validates one generated hve-squad plugin for a supported Copilot host.
.PARAMETER PluginRoot
    Generated plugin distribution root.
.PARAMETER HostName
    vscode, cli, or app.
.PARAMETER AllowSquadIqTemplate
    Validate only the inert, exact opt-in .mcp.json fixture. This does not
    exercise or claim host negotiation, auth, startup silence or a first read.
.PARAMETER SourceRoot
    Optional local source checkout for byte-identical cold asset assertions.
    No install, account, endpoint or provider is accessed.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$PluginRoot,

    [Parameter(Mandatory = $true)]
    [ValidateSet('vscode', 'cli', 'app')]
    [string]$HostName,

    [string]$SourceRoot,

    [switch]$AllowSquadIqTemplate
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Assert-SquadIqMcpTemplate.ps1')

$root = (Resolve-Path -LiteralPath $PluginRoot).Path
$manifestPath = Join-Path $root 'plugin.json'
$nestedManifestPath = Join-Path $root '.github/plugin/plugin.json'
$marketplacePath = Join-Path $root '.github/plugin/marketplace.json'
$hveCoreSourcePath = Join-Path $root '.github/plugin/hve-core-source.json'

foreach ($required in @($manifestPath, $nestedManifestPath, $marketplacePath, $hveCoreSourcePath, (Join-Path $root 'hooks.json'))) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "$HostName contract is missing required file: $required"
    }
}

[byte[]]$manifestBytes = [IO.File]::ReadAllBytes($manifestPath)
if (-not [Linq.Enumerable]::SequenceEqual($manifestBytes, [IO.File]::ReadAllBytes($nestedManifestPath))) {
    throw "$HostName contract requires byte-identical root and nested plugin manifests."
}
$manifest = [Text.Encoding]::UTF8.GetString($manifestBytes) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
if ($manifest['name'] -ne 'hve-squad' -or -not $manifest['version']) {
    throw "$HostName contract requires a named, versioned hve-squad manifest."
}
foreach ($forbidden in @('$schema', 'mcpServers', 'mcp')) {
    if ($manifest.ContainsKey($forbidden)) {
        throw "$HostName contract forbids legacy field '$forbidden'."
    }
}
$allowedMcpPath = Join-Path $root '.mcp.json'
$mcpFiles = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force |
        Where-Object { $_.Name -in @('.mcp.json', 'mcp.json') })
if ($AllowSquadIqTemplate -and -not (Test-Path -LiteralPath $allowedMcpPath -PathType Leaf)) {
    throw "$HostName opt-in contract requires exactly one allowlisted .mcp.json."
}
foreach ($mcpFile in $mcpFiles) {
    if (-not $AllowSquadIqTemplate -or $mcpFile.FullName -cne $allowedMcpPath) {
        throw "$HostName contract forbids bundled MCP file '$($mcpFile.FullName)'."
    }
}
if ($AllowSquadIqTemplate) {
    Assert-SquadIqMcpTemplate -Content ([IO.File]::ReadAllBytes($allowedMcpPath))
}

foreach ($field in @('agents', 'commands', 'rules', 'skills', 'extensions')) {
    if (-not $manifest.ContainsKey($field)) { continue }
    foreach ($path in @($manifest[$field])) {
        if ($path -isnot [string] -or -not (Test-Path -LiteralPath (Join-Path $root $path))) {
            throw "$HostName manifest field '$field' has an invalid or missing path: '$path'."
        }
    }
}
if (@($manifest['agents'] | Where-Object {
            $_ -like '.github/agents/*' -or $_ -like '.github/plugins/*/agents/*'
        }).Count -eq 0) {
    throw "$HostName contract contains no bundled HVE Core agents."
}
if (@($manifest['agents'] | Where-Object { $_ -like 'agents/squad/*' -or $_ -eq 'agents/squad/' }).Count -eq 0) {
    throw "$HostName contract contains no Squad agents."
}
if (@($manifest['skills'] | Where-Object { $_ -eq 'skills/squad/' -or $_ -eq 'skills/squad' }).Count -eq 0) {
    throw "$HostName contract contains no Squad skill entry."
}
$coldSkills = @('squad-learning-review', 'squad-artifact-connection-setup', 'squad-learning-read-sources')
$coldEntries = @($coldSkills | Where-Object { "skills/$_/" -in @($manifest['skills']) })
if ($coldEntries.Count -gt 0 -and $coldEntries.Count -ne $coldSkills.Count) {
    throw "$HostName contract forbids partial cold learning skill registration."
}
if ($coldEntries.Count -eq $coldSkills.Count) {
    $requiredColdFiles = @($coldSkills | ForEach-Object { "skills/$_/SKILL.md" })
    $requiredColdFiles += @(
        'skills/squad/contracts/artifact-registry.v2.schema.json',
        'skills/squad/contracts/learning-settings.v2.schema.json',
        'skills/squad/contracts/artifact-envelope.v1.schema.json',
        'skills/squad/contracts/artifact-operation.v1.schema.json',
        'skills/squad/contracts/learning-review.v1.schema.json',
        'skills/squad/contracts/artifact-adapter-profiles.v1.schema.json',
        'skills/squad/contracts/artifact-adapter-profiles.v1.json',
        'skills/squad/scripts/Resolve-SquadConnectionBinding.ps1',
        'skills/squad/scripts/Set-SquadArtifactConnection.ps1',
        'skills/squad/scripts/Invoke-SquadLearningReview.ps1',
        'skills/squad/scripts/SquadLearningReview.psm1',
        'skills/squad/scripts/Update-SquadProjectLearningIndex.ps1',
        'skills/squad/scripts/SquadLearningRoute.psm1',
        'skills/squad/scripts/Export-SquadLearningOutbox.ps1',
        'skills/squad/scripts/Get-SquadExportPlan.ps1',
        'skills/squad/scripts/Get-SquadImportPlan.ps1',
        'skills/squad/scripts/SquadWatch.psm1'
    )
    foreach ($relPath in $requiredColdFiles) {
        $packaged = Join-Path $root $relPath
        if (-not (Test-Path -LiteralPath $packaged -PathType Leaf)) {
            throw "$HostName contract is missing cold learning asset: $relPath"
        }
        if ($SourceRoot) {
            $sourcePath = Join-Path $SourceRoot ($relPath -replace '^skills/', 'squad-src/.github/skills/')
            if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf) -or
                -not [Linq.Enumerable]::SequenceEqual(
                    [IO.File]::ReadAllBytes($sourcePath), [IO.File]::ReadAllBytes($packaged))) {
                throw "$HostName contract cold learning bytes differ from source: $relPath"
            }
        }
    }
    $runtime = Join-Path $root 'skills/squad/references/coordinator-runtime.md'
    if (-not (Test-Path -LiteralPath $runtime -PathType Leaf)) {
        throw "$HostName contract is missing the Coordinator worker-policy handoff."
    }
    $policyForward = [regex]::Match([IO.File]::ReadAllText($runtime),
        '(?m)^Forward brief `responsibleUsePath`/`sourceDataRule` verbatim to isolated workers;\r?\nread policy there\.')
    if (-not $policyForward.Success) {
        throw "$HostName contract has no Coordinator worker-policy handoff."
    }
    foreach ($alias in @('squad-learn', 'squad-connection-setup')) {
        $invocation = Join-Path $root "skills/squad/invocations/$alias/SKILL.md"
        $agent = Join-Path $root "agents/squad/$alias.agent.md"
        if (-not (Test-Path -LiteralPath $invocation -PathType Leaf) -or
            -not (Test-Path -LiteralPath $agent -PathType Leaf)) {
            throw "$HostName contract must retain both '$alias' compatibility entrypoints."
        }
        $body = [IO.File]::ReadAllText($invocation)
        if ($alias -eq 'squad-learn' -and $body -notmatch 'squad-learning-review' -or
            $alias -eq 'squad-connection-setup' -and
            ($body -notmatch 'squad-artifact-connection-setup' -or
             $body -notmatch 'squad-learning-read-sources')) {
            throw "$HostName contract alias '$alias' does not route to the cold skills."
        }
        if (-not $body.Contains($policyForward.Value) -or
            [regex]::Matches($body, 'Read installed `squad/references/responsible-use\.md` once\.').Count -ne 1) {
            throw "$HostName contract alias '$alias' does not forward the Coordinator policy pointer or read locally."
        }
    }
    if (Test-Path -LiteralPath (Join-Path $root 'services/squad-iq')) {
        throw "$HostName contract forbids bundling an IQ service runtime."
    }
}
if (@($manifest['skills'] | Where-Object { $_ -eq 'skills/python-diagrams/' -or $_ -eq 'skills/python-diagrams' }).Count -eq 0) {
    throw "$HostName contract contains no python-diagrams skill entry."
}
foreach ($requiredDiagramPath in @(
        'skills/python-diagrams/SKILL.md',
        'skills/python-diagrams/requirements.txt',
        'skills/python-diagrams/config/azure-diagram-v1.schema.json',
        'skills/python-diagrams/config/azure-waf-caf-v1.json',
        'skills/python-diagrams/config/azure-icons-v25.lock.json',
        'skills/python-diagrams/scripts/diagram.py',
        'skills/python-diagrams/scripts/diagram_io.py',
        'skills/python-diagrams/scripts/verify_installation.py',
        'skills/python-diagrams/templates/app-service/diagram-index.json',
        'skills/python-diagrams/templates/ci/azure-diagram-check.yml'
    )) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $requiredDiagramPath) -PathType Leaf)) {
        throw "$HostName contract is missing python-diagrams file: $requiredDiagramPath"
    }
}
$bundledDiagramAssets = @(
    Get-ChildItem -LiteralPath (Join-Path $root 'skills/python-diagrams') -Recurse -File -Include '*.svg', '*.png', '*.zip', '*.pyc', '*.pyo', '*.pyd'
)
if ($bundledDiagramAssets.Count -gt 0) {
    throw "$HostName contract forbids bundled icon, image, or bytecode payloads under skills/python-diagrams."
}

$marketplace = Get-Content -LiteralPath $marketplacePath -Raw |
    ConvertFrom-Json -AsHashtable -ErrorAction Stop
foreach ($forbidden in @('$schema', 'mcpServers', 'mcp')) {
    if ($marketplace.ContainsKey($forbidden)) {
        throw "$HostName contract forbids marketplace field '$forbidden'."
    }
}
$plugins = @($marketplace['plugins'])
if ($plugins.Count -ne 1 -or $plugins[0]['name'] -ne 'hve-squad' -or $plugins[0]['source'] -ne '.') {
    throw "$HostName marketplace must expose one relative hve-squad entry."
}
foreach ($forbidden in @('$schema', 'mcpServers', 'mcp')) {
    if ($plugins[0].ContainsKey($forbidden)) {
        throw "$HostName contract forbids marketplace plugin field '$forbidden'."
    }
}
if ($plugins[0]['version'] -ne $manifest['version']) {
    throw "$HostName marketplace and plugin versions differ."
}

$hveCoreSource = Get-Content -LiteralPath $hveCoreSourcePath -Raw |
    ConvertFrom-Json -AsHashtable -ErrorAction Stop
if ($hveCoreSource['repository'] -ne 'microsoft/hve-core' -or
    [string]$hveCoreSource['commit'] -notmatch '^[0-9a-f]{40}$' -or
    @($hveCoreSource['files']).Count -eq 0) {
    throw "$HostName contract has invalid HVE Core provenance."
}

$registration = if ($AllowSquadIqTemplate) { 'inert opt-in template inspected (no host activation)' } else { 'no IQ registration' }
Write-Host "PASS: $HostName accepts hve-squad $($manifest['version']) with bundled HVE Core $(([string]$hveCoreSource['commit']).Substring(0, 7)); $registration." -ForegroundColor Green
