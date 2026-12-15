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
    acquire-namespace-lease, prepare-isolated-launch, launch-isolated-host, validate-invocation,
    release-namespace-lease, check-isolation)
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
        'launch-isolated-host',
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

    [string]$RepoRoot = '',

    [string]$SquadRoot = '.copilot-tracking/squad',

    [string]$MemberName = '',

    [string]$ConnectionBindingId = '',

    [string]$ServerAlias = '',

    [string]$SessionId = '',

    [string]$Role = '',

    [string]$Stage = '',

    [string]$Capability = '',

    [string]$Purpose = '',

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

function Stop-IsolatedHost {
    param([Parameter(Mandatory)][string]$Reason)

    [Console]::Error.WriteLine("squad-mcp-host: $Reason")
    exit 1
}

function Get-ConfiguredConnectionEnvironmentNames {
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [Parameter(Mandatory)][string]$SquadRoot,
        [string]$MemberName = ''
    )

    $hierarchy = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot -SquadRoot $SquadRoot -MemberName $MemberName
    if (-not $hierarchy.isSafe) {
        throw $hierarchy.error
    }

    $environmentComparer = if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
    $names = [System.Collections.Generic.HashSet[string]]::new($environmentComparer)
    foreach ($entry in @(
        @{ Scope = 'member'; Path = $hierarchy.member },
        @{ Scope = 'squad'; Path = $hierarchy.squad },
        @{ Scope = 'workspace'; Path = $hierarchy.workspace }
    )) {
        if ([string]::IsNullOrWhiteSpace([string]$entry.Path) -or
            -not (Test-Path -LiteralPath ([string]$entry.Path) -PathType Leaf)) {
            continue
        }
        $validation = Test-SquadConnectionBindingSchema `
            -Path ([string]$entry.Path) `
            -RepoRoot $RepoRoot `
            -ExpectedScope ([string]$entry.Scope)
        if (-not $validation.valid) {
            throw (($validation.errors | ForEach-Object { [string]$_ }) -join ' ')
        }
        foreach ($binding in @($validation.bindings)) {
            $authRef = [string]$binding.authRef
            if ($authRef -match '^(?i)env:(?<name>.+)$') {
                [void]$names.Add($Matches.name)
            }
        }
    }
    return @($names)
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
    'launch-isolated-host' {
        if ($null -ne $Snapshot -or -not [string]::IsNullOrWhiteSpace($SnapshotJson)) {
            Stop-IsolatedHost 'A caller-supplied snapshot is not host authorization; launch-isolated-host resolves connections.json at process start.'
        }
        if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
            Stop-IsolatedHost 'RepoRoot is required.'
        }
        if (-not (Test-Path -LiteralPath $RepoRoot -PathType Container)) {
            Stop-IsolatedHost 'RepoRoot is not a directory.'
        }
        if ([string]::IsNullOrWhiteSpace($ConnectionBindingId)) {
            Stop-IsolatedHost 'ConnectionBindingId is required.'
        }
        if ([string]::IsNullOrWhiteSpace($ServerAlias)) {
            Stop-IsolatedHost 'ServerAlias is required.'
        }
        if ([string]::IsNullOrWhiteSpace($Provider)) {
            Stop-IsolatedHost 'Provider is required.'
        }

        $repoFull = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
        $effectiveSessionId = if (-not [string]::IsNullOrWhiteSpace($SessionId)) {
            $SessionId
        }
        elseif (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID)) {
            $env:HVE_SQUAD_SESSION_ID
        }
        else {
            ''
        }
        $resolved = Resolve-SquadConnectionBindingInternal `
            -RepoRoot $repoFull `
            -SquadRoot $SquadRoot `
            -MemberName $MemberName `
            -Role $Role `
            -Stage $Stage `
            -Capability $Capability `
            -Provider $Provider `
            -Purpose $Purpose `
            -Operation $Operation `
            -RequestedConnectionBinding $ConnectionBindingId `
            -OverrideSource 'workflow' `
            -SessionId $effectiveSessionId `
            -RequireStrictIsolation
        if ($resolved.status -ne 'resolved' -or $null -eq $resolved.snapshot) {
            Stop-IsolatedHost "$($resolved.reasonCode): $($resolved.errors -join ' ')"
        }
        $hostSnapshot = $resolved.snapshot
        if ([string]$hostSnapshot.provider -cne $Provider) {
            Stop-IsolatedHost 'connection-target-verification-failed: resolved provider drifted from the requested provider.'
        }
        if ([string]$hostSnapshot.serverId -cne $ServerAlias) {
            Stop-IsolatedHost "connection-identity-drift: binding serverId '$($hostSnapshot.serverId)' does not match host alias '$ServerAlias'."
        }
        $selectedAuthRef = [string]$hostSnapshot.authRef
        if ($selectedAuthRef -notmatch '^(?i)env:(?<name>.+)$') {
            Stop-IsolatedHost 'connection-binding-authref-unavailable: launch-isolated-host requires an env:<name> authRef.'
        }
        $selectedEnvironmentName = $Matches.name
        $auth = Resolve-SquadProviderAuthRefMetadata -Snapshot $hostSnapshot -RequirePresentInEnvironment
        if ($auth.status -ne 'ok') {
            Stop-IsolatedHost "$($auth.reasonCode): $($auth.errors -join ' ')"
        }

        try {
            $configuredEnvironmentNames = @(Get-ConfiguredConnectionEnvironmentNames `
                -RepoRoot $repoFull `
                -SquadRoot $SquadRoot `
                -MemberName $MemberName)
        }
        catch {
            Stop-IsolatedHost "connection-binding-invalid-schema: $($_.Exception.Message)"
        }
        foreach ($environmentName in $configuredEnvironmentNames) {
            $environmentEqualsSelected = [string]::Equals(
                [string]$environmentName,
                [string]$selectedEnvironmentName,
                $(if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal })
            )
            if (-not $environmentEqualsSelected) {
                [Environment]::SetEnvironmentVariable($environmentName, $null, [EnvironmentVariableTarget]::Process)
            }
        }

        $isolation = Assert-SquadConnectionIsolationCapability `
            -Snapshot $hostSnapshot `
            -Operation $Operation `
            -HostSupportsIsolatedProcess `
            -HostSupportsIsolatedAuth
        if ($isolation.status -ne 'ok') {
            Stop-IsolatedHost "$($isolation.reasonCode): $($isolation.errors -join ' ')"
        }
        $lease = Enter-SquadConnectionNamespaceLease `
            -Snapshot $hostSnapshot `
            -LeaseRoot $LeaseRoot `
            -OwnerPid $PID `
            -LeaseTtlSeconds $LeaseTtlSeconds `
            -HostSupportsIsolatedProcess `
            -HostSupportsIsolatedAuth
        if ($lease.status -ne 'acquired') {
            Stop-IsolatedHost "$($lease.reasonCode): $($lease.errors -join ' ')"
        }
        try {
            $launch = New-SquadIsolatedLaunchSpec -Snapshot $hostSnapshot -LeaseRoot $LeaseRoot
            if ($launch.status -ne 'ok' -or $null -eq $launch.launchSpec) {
                Stop-IsolatedHost "$($launch.reasonCode): $($launch.errors -join ' ')"
            }
            foreach ($environmentName in @($launch.launchSpec.environmentRefs.Keys)) {
                $value = [string]$launch.launchSpec.environmentRefs[$environmentName]
                [Environment]::SetEnvironmentVariable([string]$environmentName, $value, [EnvironmentVariableTarget]::Process)
                if ([string]$environmentName -like '*_DIR' -and -not [string]::IsNullOrWhiteSpace($value)) {
                    [void][System.IO.Directory]::CreateDirectory($value)
                }
            }
            [Environment]::SetEnvironmentVariable('HVE_SQUAD_SESSION_ID', [string]$hostSnapshot.sessionId, [EnvironmentVariableTarget]::Process)
            [Environment]::SetEnvironmentVariable('HVE_SQUAD_CONNECTION_BINDING', [string]$hostSnapshot.bindingId, [EnvironmentVariableTarget]::Process)
            [Environment]::SetEnvironmentVariable('HVE_SQUAD_NAMESPACE_KEY', [string]$hostSnapshot.namespaceKey, [EnvironmentVariableTarget]::Process)
            [Environment]::SetEnvironmentVariable('HVE_SQUAD_MCP_SERVER_ALIAS', [string]$launch.launchSpec.serverAlias, [EnvironmentVariableTarget]::Process)
            [Environment]::SetEnvironmentVariable('HVE_SQUAD_TARGET_FINGERPRINT', [string]$hostSnapshot.targetFingerprint, [EnvironmentVariableTarget]::Process)
            [Environment]::SetEnvironmentVariable('HVE_SQUAD_AUTH_REF_DIGEST', [string]$hostSnapshot.authRefDigest, [EnvironmentVariableTarget]::Process)

            Push-Location -LiteralPath $repoFull
            try {
                $launchCommand = [string]$launch.launchSpec.command
                if ($IsWindows -and $launchCommand -ceq 'npx' -and (Get-Command 'npx.cmd' -ErrorAction SilentlyContinue)) {
                    $launchCommand = 'npx.cmd'
                }
                & $launchCommand @($launch.launchSpec.args)
                $hostExitCode = if ($LASTEXITCODE -is [int]) { $LASTEXITCODE } else { 0 }
            }
            finally {
                Pop-Location
            }
        }
        finally {
            [void](Exit-SquadConnectionNamespaceLease -Snapshot $hostSnapshot -LeaseRoot $LeaseRoot)
        }
        exit $hostExitCode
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
