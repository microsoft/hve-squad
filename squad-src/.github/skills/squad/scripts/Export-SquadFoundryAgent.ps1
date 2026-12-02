#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Exports an HVE Squad worker role into a Microsoft Foundry + Entra Agent ID connector bundle.
.DESCRIPTION
    Compiles the shipped Squad worker charter with inlined responsible-use and cloud boundary
    rules, renders a Microsoft Foundry agent specification, a least-privilege Azure RBAC Bicep
    template for the worker's Microsoft Entra Agent Identity, a validated Connector Contract 1.1
    manifest, a removable file-drop bridge script, and a step-by-step registration runbook.
    Safe reruns report identical files as unchanged and abort before writing on any conflict.
.EXAMPLE
    ./Export-SquadFoundryAgent.ps1 -WorkspaceRoot . -Role azure-architect -Contact platform@example.invalid
.EXAMPLE
    ./Export-SquadFoundryAgent.ps1 -WorkspaceRoot . -Role deployer -ConnectorId foundry-prod-deployer `
        -RbacScope resourceGroup -Contact ops@example.invalid
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$WorkspaceRoot,

    [Parameter(Mandatory)]
    [string]$Role,

    [string]$ConnectorId,

    [Parameter(Mandatory)]
    [string]$Contact,

    [ValidateSet('auto', 'prompt-agent', 'hosted-container')]
    [string]$FoundryHosting = 'auto',

    [ValidateSet('auto', 'none', 'resourceGroup', 'subscription')]
    [string]$RbacScope = 'auto',

    [string]$ModelDeployment = 'gpt-4.1',

    [string]$Version = '0.1.0',

    [ValidateRange(1, 2147483647)]
    [int]$DeadlineMinutes = 60,

    [ValidateRange(0, 2147483647)]
    [int]$RetryCap = 2
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'SquadBuilder.Common.ps1')
. (Join-Path $PSScriptRoot 'Resolve-SquadConnectorDispatch.ps1')

$exportSpec = Get-SquadFoundryExportPlan `
    -Role $Role `
    -ConnectorId $ConnectorId `
    -Contact $Contact `
    -FoundryHosting $FoundryHosting `
    -RbacScope $RbacScope `
    -ModelDeployment $ModelDeployment `
    -Version $Version `
    -DeadlineMinutes $DeadlineMinutes `
    -RetryCap $RetryCap

$manifestPath = "connectors/$($exportSpec.ConnectorId).json"
$manifestEntry = $exportSpec.Entries | Where-Object Path -eq $manifestPath
$manifest = $manifestEntry.Content | ConvertFrom-Json -Depth 16
$shape = Test-SquadConnectorManifestShape -Manifest $manifest
$issues = @($shape.Issues) + @(Test-SquadBuilderManifestValues -Manifest $manifest -Raw $manifestEntry.Content)
if ($issues.Count -gt 0) {
    throw "Generated Foundry connector manifest failed validation: $($issues -join ', ')."
}

$files = @(Write-SquadBuilderPlan -WorkspaceRoot $WorkspaceRoot -Plan $exportSpec.Entries)
[ordered]@{
    status         = 'ok'
    mode           = 'foundry-export'
    connectorId    = $exportSpec.ConnectorId
    role           = $exportSpec.Role
    sourceAgent    = $exportSpec.SourceAgent
    foundryHosting = $exportSpec.FoundryHosting
    rbacScope      = $exportSpec.RbacScope
    azureRoles     = $exportSpec.AzureRoles
    manifestPath   = $manifestPath
    files          = $files
    placeholders   = @()
} | ConvertTo-Json -Depth 8
