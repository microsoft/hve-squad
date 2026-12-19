#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Resolves, validates, or persists squad external connection bindings and immutable dispatch snapshots.
.DESCRIPTION
    Evaluates the deterministic six-level connection binding precedence order
    (request-override -> connector -> member -> squad -> workspace -> legacy-default),
    validates connections.json (1.0) schemas and secret/path constraints, and returns
    a closed immutable connectionSnapshot or a fail-closed reason code.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$RepoRoot,

    [string]$SquadRoot = '.copilot-tracking/squad',

    [string]$MemberName = '',

    [string]$Role = '',

    [string]$Stage = '',

    [string]$Capability = '',

    [string]$Provider = '',

    [string]$Purpose = '',

    [string]$ArtifactKind = '',

    [string]$ArtifactScopeKind = '',

    [string]$ArtifactBoundaryId = '',

    [string]$ArtifactCollectionId = '',

    [string]$ArtifactSelector = '',

    [string]$ArtifactBindingId = '',

    [ValidateSet('read', 'query', 'propose', 'write', 'capability')]
    [string]$ArtifactOperation = 'read',

    [string]$PrincipalDigest = '',

    [string]$AclRevision = '',

    [string]$PolicyRevision = '',

    [switch]$AllowArtifactReadSet,

    [ValidateSet('read', 'write', 'approve', 'notify', 'diagnose')]
    [string]$Operation = 'read',

    [string]$ConnectorId = '',

    [string]$ConnectorBindingId = '',

    [AllowEmptyString()]
    [string]$RequestedConnectionBinding = '',

    [ValidateSet('interactive', 'workflow', 'unattended-data')]
    [string]$OverrideSource = 'interactive',

    [string]$SessionId = '',

    [ValidateSet('trusted', 'interactive', 'workflow', 'unattended-data', 'untrusted-prompt')]
    [string]$SessionIdSource = 'trusted',

    [ValidateSet('none', 'single-verified', 'ambiguous', 'unverifiable')]
    [string]$LegacyTargetStatus = 'none',

    [hashtable]$LegacyTarget = $null,

    [hashtable]$ProbedTarget = $null,

    [switch]$VerifyTarget,

    [switch]$RequireStrictIsolation,

    [switch]$HostSupportsIsolatedProcess,

    [switch]$HostSupportsIsolatedAuth,

    [string]$ValidateFilePath = '',

    [string]$WriteConnectionsJson = '',

    [string]$DestinationPath = '',

    [ValidateSet('', 'workspace', 'squad', 'member')]
    [string]$ExpectedScope = '',

    [switch]$ValidateOnly,

    [switch]$Force,

    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force

$adapterModulePath = Join-Path $PSScriptRoot 'SquadProviderAdapter.psm1'
if (Test-Path -LiteralPath $adapterModulePath -PathType Leaf) {
    Import-Module $adapterModulePath -Force
}

function Write-ConnectionOutput {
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

# Mode 1: Validate or write a connections.json file directly (used by CLI, Doctor, and HVE Squad Studio)
if (-not [string]::IsNullOrWhiteSpace($WriteConnectionsJson)) {
    try {
        $effScope = if (-not [string]::IsNullOrWhiteSpace($ExpectedScope)) { $ExpectedScope } else { 'squad' }
        $targetDest = if (-not [string]::IsNullOrWhiteSpace($DestinationPath)) {
            $DestinationPath
        }
        elseif (-not [string]::IsNullOrWhiteSpace($ValidateFilePath)) {
            $ValidateFilePath
        }
        elseif ($effScope -eq 'workspace') {
            Join-Path $SquadRoot 'workspace-connections.json'
        }
        elseif ($effScope -eq 'member' -and -not [string]::IsNullOrWhiteSpace($MemberName)) {
            Join-Path $SquadRoot "members/$MemberName/connections.json"
        }
        else {
            Join-Path $SquadRoot 'connections.json'
        }
        $rawJson = if (Test-Path -LiteralPath $WriteConnectionsJson -PathType Leaf) {
            [System.IO.File]::ReadAllText($WriteConnectionsJson)
        }
        else {
            $WriteConnectionsJson
        }
        $preCheck = Test-SquadConnectionBindingSchema -JsonText $rawJson -RepoRoot $RepoRoot -ExpectedScope $effScope -Path $targetDest
        if (-not $preCheck.valid) {
            throw "Invalid connections.json payload ($($preCheck.reasonCode)): $($preCheck.errors -join ' ')"
        }
        if ($ValidateOnly) {
            $result = [pscustomobject][ordered]@{
                status            = 'valid'
                valid             = $true
                reasonCode        = 'ok'
                scope             = $preCheck.scope
                path              = $targetDest
                bindingCount      = @($preCheck.bindings).Count
                pendingBindingIds = @($preCheck.pendingBindingIds)
                bindings          = @($preCheck.bindings)
                errors            = @()
            }
            Write-ConnectionOutput -Payload $result -ExitCode 0
        }
        $parsedInput = ConvertFrom-Json -InputObject $rawJson -Depth 32 -ErrorAction Stop
        $written = Write-SquadConnectionsFile `
            -RepoRoot $RepoRoot `
            -DestinationPath $targetDest `
            -ConnectionsObject $parsedInput `
            -ExpectedScope $effScope `
            -Force:$Force
        $result = [pscustomobject][ordered]@{
            status            = 'written'
            valid             = $true
            reasonCode        = 'ok'
            scope             = $written.scope
            path              = $targetDest
            bindingCount      = @($written.bindings).Count
            pendingBindingIds = @($written.pendingBindingIds)
            bindings          = @($written.bindings)
            errors            = @()
        }
        Write-ConnectionOutput -Payload $result -ExitCode 0
    }
    catch {
        $msg = ConvertTo-SquadRedactedText -Text $_.Exception.Message
        $code = if ($msg -match '(connection-[a-z0-9-]+|pending-connection-binding-298)') { $Matches[1] } else { 'connection-binding-invalid-schema' }
        $result = [pscustomobject][ordered]@{
            status     = 'blocked'
            valid      = $false
            reasonCode = $code
            scope      = if ($ExpectedScope) { $ExpectedScope } else { 'squad' }
            errors     = @($msg)
        }
        Write-ConnectionOutput -Payload $result -ExitCode 1
    }
}

if (-not [string]::IsNullOrWhiteSpace($ValidateFilePath)) {
    $val = Test-SquadConnectionBindingSchema -Path $ValidateFilePath -RepoRoot $RepoRoot -ExpectedScope $ExpectedScope
    $result = [pscustomobject][ordered]@{
        status             = if ($val.valid) { 'valid' } else { 'blocked' }
        valid              = $val.valid
        reasonCode         = $val.reasonCode
        scope              = $val.scope
        path               = $val.path
        bindingCount       = @($val.bindings).Count
        hasPendingBindings = $val.hasPendingBindings
        pendingBindingIds  = @($val.pendingBindingIds)
        bindings           = @($val.bindings)
        errors             = @($val.errors | ForEach-Object { ConvertTo-SquadRedactedText -Text $_ })
    }
    Write-ConnectionOutput -Payload $result -ExitCode ($(if ($val.valid) { 0 } else { 1 }))
}

if ($ArtifactKind -or $ArtifactScopeKind -or $ArtifactBoundaryId -or $ArtifactCollectionId -or
    $ArtifactSelector -or $ArtifactBindingId -or $PrincipalDigest -or $AclRevision -or
    $PolicyRevision -or $AllowArtifactReadSet -or $PSBoundParameters.ContainsKey('ArtifactOperation')) {
    if (-not $ArtifactKind -or -not $ArtifactScopeKind -or -not $ArtifactBoundaryId -or
        -not $ArtifactCollectionId -or -not $ArtifactSelector -or $Provider -or $Purpose -or
        $Capability -or $RequestedConnectionBinding -or $LegacyTargetStatus -ne 'none' -or
        $null -ne $LegacyTarget -or $null -ne $ProbedTarget -or $VerifyTarget) {
        Write-ConnectionOutput -Payload ([pscustomobject]@{
            status = 'blocked'; reasonCode = 'artifact-cross-authority'; errors = @('artifact-cross-authority')
            binding = $null; snapshot = $null
        }) -ExitCode 1
    }
    try {
        $artifact = Resolve-SquadArtifactBindingInternal -RepoRoot $RepoRoot -SquadRoot $SquadRoot `
            -MemberName $MemberName -Role $Role -Stage $Stage -ConnectorId $ConnectorId `
            -ConnectorBindingId $ConnectorBindingId -Kind $ArtifactKind -ScopeKind $ArtifactScopeKind `
            -BoundaryId $ArtifactBoundaryId -CollectionId $ArtifactCollectionId `
            -Selector $ArtifactSelector -RequestedBindingId $ArtifactBindingId `
            -Operation $ArtifactOperation -OverrideSource $OverrideSource `
            -SessionId $SessionId -SessionIdSource $SessionIdSource `
            -PrincipalDigest $PrincipalDigest -AclRevision $AclRevision `
            -PolicyRevision $PolicyRevision -AllowReadSet:$AllowArtifactReadSet
        Write-ConnectionOutput -Payload $artifact -ExitCode ($(if ($artifact.status -eq 'resolved') { 0 } else { 1 }))
    }
    catch {
        Write-ConnectionOutput -Payload ([pscustomobject]@{
            status = 'blocked'; reasonCode = 'artifact-invalid-schema'; errors = @('artifact-invalid-schema')
            binding = $null; snapshot = $null
        }) -ExitCode 1
    }
}

# Mode 2: Standard six-level connection binding resolution
$resolution = Resolve-SquadConnectionBindingInternal `
    -RepoRoot $RepoRoot `
    -SquadRoot $SquadRoot `
    -MemberName $MemberName `
    -Role $Role `
    -Stage $Stage `
    -Capability $Capability `
    -Provider $Provider `
    -Purpose $Purpose `
    -Operation $Operation `
    -ConnectorId $ConnectorId `
    -ConnectorBindingId $ConnectorBindingId `
    -RequestedConnectionBinding $RequestedConnectionBinding `
    -OverrideSource $OverrideSource `
    -SessionId $SessionId `
    -SessionIdSource $SessionIdSource `
    -LegacyTargetStatus $LegacyTargetStatus `
    -LegacyTarget $LegacyTarget `
    -RequireStrictIsolation:$RequireStrictIsolation

if ($resolution.status -ne 'resolved') {
    $sanitizedErrors = @($resolution.errors | ForEach-Object { ConvertTo-SquadRedactedText -Text $_ })
    $blockedPayload = [pscustomobject][ordered]@{
        status      = 'blocked'
        reasonCode  = $resolution.reasonCode
        warningCode = $resolution.warningCode
        scope       = $resolution.scope
        binding     = $null
        snapshot    = $null
        errors      = $sanitizedErrors
    }
    Write-ConnectionOutput -Payload $blockedPayload -ExitCode 1
}

# Optional target verification and host isolation checks via SquadProviderAdapter.psm1 when loaded
if (($VerifyTarget -or $RequireStrictIsolation) -and (Get-Command -Name 'Assert-SquadConnectionIsolationCapability' -ErrorAction SilentlyContinue)) {
    if ($RequireStrictIsolation) {
        $isoCheck = Assert-SquadConnectionIsolationCapability `
            -Snapshot $resolution.snapshot `
            -Operation $Operation `
            -HostSupportsIsolatedProcess:$HostSupportsIsolatedProcess `
            -HostSupportsIsolatedAuth:$HostSupportsIsolatedAuth
        if ($isoCheck.status -ne 'ok') {
            $blockedPayload = [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = $isoCheck.reasonCode
                warningCode = $resolution.warningCode
                scope       = $resolution.scope
                binding     = $resolution.binding
                snapshot    = $resolution.snapshot
                errors      = @($isoCheck.errors | ForEach-Object { ConvertTo-SquadRedactedText -Text $_ })
            }
            Write-ConnectionOutput -Payload $blockedPayload -ExitCode 1
        }
    }

    if ($VerifyTarget -and (Get-Command -Name 'Test-SquadProviderTargetContext' -ErrorAction SilentlyContinue)) {
        $targetCheck = Test-SquadProviderTargetContext `
            -Snapshot $resolution.snapshot `
            -ProbedTarget $ProbedTarget
        if ($targetCheck.status -ne 'ok') {
            $blockedPayload = [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = $targetCheck.reasonCode
                warningCode = $resolution.warningCode
                scope       = $resolution.scope
                binding     = $resolution.binding
                snapshot    = $resolution.snapshot
                errors      = @($targetCheck.errors | ForEach-Object { ConvertTo-SquadRedactedText -Text $_ })
            }
            Write-ConnectionOutput -Payload $blockedPayload -ExitCode 1
        }
    }
}

Write-ConnectionOutput -Payload $resolution -ExitCode 0
