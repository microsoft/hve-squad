# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

# Test-only child-process harness. Every guard is installed before the real
# brief imports its transitive modules. A trapped attempt leaves a marker even
# if the brief catches the exception; the parent test requires no marker.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BriefPath,
    [Parameter(Mandatory)][string]$RepoRoot,
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][string]$MarkerPath,
    [ValidateSet('none', 'model', 'provider', 'network', 'process')]
    [string]$Probe = 'none'
)

$env:SQUAD_LEARNING_TRIPWIRE_MARKER = $MarkerPath
$guard = {
    $name = $MyInvocation.MyCommand.Name
    [IO.File]::AppendAllText($env:SQUAD_LEARNING_TRIPWIRE_MARKER, "$name`n")
    throw "offline-tripwire:$name"
}
foreach ($name in @(
        'copilot', 'Invoke-Model', 'Invoke-AI', 'Invoke-SquadAgent', 'Start-SquadAgent',
        'Invoke-SquadProviderAdapter', 'Invoke-SquadIqQuery', 'Connect-MgGraph',
        'Connect-AzAccount', 'Invoke-MgGraphRequest', 'Invoke-AzRestMethod',
        'Invoke-WebRequest', 'Invoke-RestMethod', 'Invoke-Command', 'New-PSSession',
        'Enter-PSSession', 'Start-Process', 'Start-Job', 'Start-ThreadJob',
        'pwsh', 'powershell', 'cmd', 'curl', 'wget', 'gh', 'apm', 'az', 'azd',
        'git', 'node', 'npm', 'python', 'ssh'
    )) {
    Set-Item -Path "Function:\global:$name" -Value $guard -Force
}

try {
    switch ($Probe) {
        model { copilot --version }
        provider { Invoke-SquadProviderAdapter }
        network { Invoke-WebRequest -Uri 'https://example.invalid' }
        process { Start-Process -FilePath 'pwsh' }
        default {
            # One process and one actual brief invocation: the result contains
            # status, roster, routing/gate, proof and the selected learning.
            & $BriefPath -RepoRoot $RepoRoot -SquadRoot $SquadRoot -Roles developer -AsJson
            if (Test-Path -LiteralPath $MarkerPath) { exit 97 }
            exit 0
        }
    }
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 97
}
