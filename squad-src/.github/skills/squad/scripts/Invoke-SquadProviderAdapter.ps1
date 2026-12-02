#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Invokes the Squad Provider Adapter contract for external connection isolation, target verification, namespace leasing, and invocation validation.
.DESCRIPTION
    Supports provider-neutral adapter operations (discover-capabilities, resolve-auth-ref, verify-target,
    acquire-namespace-lease, prepare-isolated-launch, validate-invocation, release-namespace-lease, check-isolation)
    for azure-devops, github, jira, azure, webhook, custom-connector, generic-mcp, and reference-mock.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet(
        'discover-capabilities',
        'resolve-auth-ref',
        'verify-target',
        'acquire-namespace-lease',
        'prepare-isolated-launch',
        'validate-invocation',
        'release-namespace-lease',
        'check-isolation'
    )]
    [string]$Action,

    [ValidateSet('', 'azure-devops', 'github', 'jira', 'azure', 'webhook', 'custom-connector', 'generic-mcp', 'reference-mock')]
    [string]$Provider = '',

    [AllowNull()]
    $Snapshot = $null,

    [string]$SnapshotJson = '',

    [ValidateSet('read', 'write', 'approve', 'notify', 'diagnose')]
    [string]$Operation = 'read',

    [string]$ToolName = '',

    [AllowNull()]
    $ToolParameters = $null,

    [string]$ToolParametersJson = '',

    [AllowNull()]
    $ProbedTarget = $null,

    [string]$ProbedTargetJson = '',

    [switch]$DetectIdentityDrift,

    [switch]$RequirePresentInEnvironment,

    [switch]$HostSupportsIsolatedProcess,

    [switch]$HostSupportsIsolatedAuth,

    [switch]$MultiBindingActive,

    [string]$LeaseRoot = '',

    [int]$OwnerPid = $PID,

    [string]$OwnerStartTimeUtc = '',

    [ValidateRange(1, 86400)]
    [int]$LeaseTtlSeconds = 900,

    [switch]$Force,

    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadProviderAdapter.psm1') -Force

function Write-AdapterOutput {
    param(
        [Parameter(Mandatory)]$Payload,
        [Parameter(Mandatory)][int]$ExitCode
    )

    if ($AsJson) {
        Write-Output ($Payload | ConvertTo-Json -Depth 20)
    }
    else {
        Write-Output $Payload
    }
    exit $ExitCode
}

if (-not [string]::IsNullOrWhiteSpace($SnapshotJson) -and $null -eq $Snapshot) {
    $Snapshot = ConvertFrom-Json -InputObject $SnapshotJson -Depth 20 -ErrorAction Stop
}
if (-not [string]::IsNullOrWhiteSpace($ToolParametersJson) -and $null -eq $ToolParameters) {
    $ToolParameters = ConvertFrom-Json -InputObject $ToolParametersJson -Depth 20 -ErrorAction Stop
}
if (-not [string]::IsNullOrWhiteSpace($ProbedTargetJson) -and $null -eq $ProbedTarget) {
    $ProbedTarget = ConvertFrom-Json -InputObject $ProbedTargetJson -Depth 20 -ErrorAction Stop
}

switch ($Action) {
    'discover-capabilities' {
        $effProvider = if (-not [string]::IsNullOrWhiteSpace($Provider)) {
            $Provider
        }
        elseif ($null -ne $Snapshot -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.provider)) {
            [string]$Snapshot.provider
        }
        else {
            'azure-devops'
        }
        $caps = Get-SquadProviderAdapterCapabilities -Provider $effProvider
        $out = [pscustomobject][ordered]@{
            status       = 'ok'
            reasonCode   = 'ok'
            action       = $Action
            capabilities = $caps
            errors       = @()
        }
        Write-AdapterOutput -Payload $out -ExitCode 0
    }
    'resolve-auth-ref' {
        $res = Resolve-SquadProviderAuthRefMetadata -Snapshot $Snapshot -RequirePresentInEnvironment:$RequirePresentInEnvironment
        $code = if ($res.status -eq 'ok') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
    'verify-target' {
        $res = Test-SquadProviderTargetContext -Snapshot $Snapshot -ProbedTarget $ProbedTarget -DetectIdentityDrift:$DetectIdentityDrift
        $code = if ($res.status -eq 'ok') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
    'acquire-namespace-lease' {
        $leaseParams = @{
            Snapshot          = $Snapshot
            LeaseRoot         = $LeaseRoot
            OwnerPid          = $OwnerPid
            OwnerStartTimeUtc = $OwnerStartTimeUtc
            LeaseTtlSeconds   = $LeaseTtlSeconds
        }
        if ($PSBoundParameters.ContainsKey('HostSupportsIsolatedProcess') -or $PSBoundParameters.ContainsKey('HostSupportsIsolatedAuth')) {
            $leaseParams['HostSupportsIsolatedProcess'] = [bool]$HostSupportsIsolatedProcess
            $leaseParams['HostSupportsIsolatedAuth'] = [bool]$HostSupportsIsolatedAuth
        }
        $res = Enter-SquadConnectionNamespaceLease @leaseParams
        $code = if ($res.status -eq 'acquired') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
    'prepare-isolated-launch' {
        $res = New-SquadIsolatedLaunchSpec -Snapshot $Snapshot -LeaseRoot $LeaseRoot
        $code = if ($res.status -eq 'ok') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
    'validate-invocation' {
        $res = Test-SquadProviderInvocation `
            -Snapshot $Snapshot `
            -ToolName $ToolName `
            -Operation $Operation `
            -ToolParameters $ToolParameters
        $code = if ($res.status -eq 'ok') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
    'release-namespace-lease' {
        $res = Exit-SquadConnectionNamespaceLease -Snapshot $Snapshot -LeaseRoot $LeaseRoot -Force:$Force
        $code = if ($res.status -eq 'released') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
    'check-isolation' {
        $res = Assert-SquadConnectionIsolationCapability `
            -Snapshot $Snapshot `
            -Operation $Operation `
            -HostSupportsIsolatedProcess:$HostSupportsIsolatedProcess `
            -HostSupportsIsolatedAuth:$HostSupportsIsolatedAuth `
            -MultiBindingActive:$MultiBindingActive
        $code = if ($res.status -eq 'ok') { 0 } else { 1 }
        Write-AdapterOutput -Payload $res -ExitCode $code
    }
}
