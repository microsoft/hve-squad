#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Previews or atomically applies one external connection binding.
.DESCRIPTION
    AI cost: none. Merges one validated binding and optional default selectors into
    an existing workspace, squad, or member connections document. Preview mode
    writes nothing. Apply mode requires a current preview hash so stale previews
    cannot overwrite concurrent configuration changes.
.PARAMETER InputPath
    Closed-shape JSON transport outside squad state. Required fields are scope
    and binding. Optional fields are squadRoot, memberName, and defaultBindings.
.PARAMETER Confirmed
    Applies the validated plan. Without it, the command only returns a preview.
.PARAMETER ExpectedDocumentHash
    The fileSha256 returned by the immediately preceding preview. Use "absent"
    when the preview found no existing connection document.
.PARAMETER ExpectedProposalSha256
    The proposalSha256 returned by the immediately preceding preview.
.PARAMETER ExpectedPath
    The normalized relative path returned by the immediately preceding preview.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$InputPath,

    [string]$RepoRoot = (Get-Location).ProviderPath,

    [switch]$Confirmed,

    [string]$ExpectedDocumentHash = '',

    [string]$ExpectedProposalSha256 = '',

    [string]$ExpectedPath = '',

    [string]$ExpectedDependenciesSha256 = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force

function Stop-ConnectionSetup {
    param([Parameter(Mandatory)][string]$Message)
    throw [System.IO.InvalidDataException]::new($Message)
}

function Get-ConnectionSetupProperty {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()]$Default = $null
    )
    if ($null -eq $Object) { return ,$Default }
    if ($Object -is [Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return ,$Object[$Name] }
        return ,$Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) { return ,$property.Value }
    return ,$Default
}

function Assert-ConnectionSetupFields {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Object,
        [Parameter(Mandatory)][string[]]$Required,
        [string[]]$Optional = @()
    )
    foreach ($name in $Required) {
        if (-not $Object.Contains($name)) {
            Stop-ConnectionSetup 'connection-setup-input-invalid: required field is missing.'
        }
    }
    foreach ($name in $Object.Keys) {
        if ([string]$name -notin ($Required + $Optional)) {
            Stop-ConnectionSetup 'connection-setup-input-invalid: unsupported field.'
        }
    }
}

function Get-ConnectionSetupHash {
    param([AllowNull()][byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return 'absent' }
    'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function ConvertTo-ConnectionSetupDocument {
    param([Parameter(Mandatory)]$Value)
    $json = $Value | ConvertTo-Json -Depth 32
    $json | ConvertFrom-Json -AsHashtable -Depth 32
}

function Merge-ConnectionSetupDefaults {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Document,
        [AllowNull()]$RequestedDefaults
    )
    if ($null -eq $RequestedDefaults) { return @{} }
    if ($RequestedDefaults -isnot [Collections.IDictionary]) {
        Stop-ConnectionSetup "Field 'defaultBindings' must be a JSON object."
    }
    foreach ($group in $RequestedDefaults.Keys) {
        if ([string]$group -notin @('roles', 'connectors', 'capabilities', 'providers')) {
            Stop-ConnectionSetup 'connection-setup-input-invalid: unsupported defaultBindings group.'
        }
        $map = $RequestedDefaults[$group]
        if ($map -isnot [Collections.IDictionary]) {
            Stop-ConnectionSetup 'connection-setup-input-invalid: defaultBindings group must be an object.'
        }
    }

    if (-not $Document.Contains('defaultBindings') -or
        $Document['defaultBindings'] -isnot [Collections.IDictionary]) {
        $Document['defaultBindings'] = [ordered]@{}
    }
    $changes = [ordered]@{}
    foreach ($group in @('roles', 'connectors', 'capabilities', 'providers')) {
        if (-not $RequestedDefaults.Contains($group)) { continue }
        if (-not $Document['defaultBindings'].Contains($group) -or
            $Document['defaultBindings'][$group] -isnot [Collections.IDictionary]) {
            $Document['defaultBindings'][$group] = [ordered]@{}
        }
        foreach ($selector in $RequestedDefaults[$group].Keys) {
            $selectorName = [string]$selector
            $bindingId = [string]$RequestedDefaults[$group][$selector]
            $previous = [string]$Document['defaultBindings'][$group][$selectorName]
            if ($previous -cne $bindingId) {
                $changes["$group.$selectorName"] = [ordered]@{
                    from = $previous
                    to   = $bindingId
                }
                $Document['defaultBindings'][$group][$selectorName] = $bindingId
            }
        }
    }
    return $changes
}

try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    $inputFull = (Resolve-Path -LiteralPath $InputPath).ProviderPath
    $inputItem = Get-Item -LiteralPath $inputFull -Force
    if ($inputItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Stop-ConnectionSetup 'Connection setup input must not be a linked file.'
    }

    $rawInput = [IO.File]::ReadAllBytes($inputFull)
    $duplicateInputError = [Squad.ConnectionJson]::RejectDuplicateProperties($rawInput)
    if (-not [string]::IsNullOrWhiteSpace($duplicateInputError)) {
        Stop-ConnectionSetup 'connection-setup-input-invalid: duplicate or malformed JSON.'
    }
    try {
        $setupInput = [Text.UTF8Encoding]::new($false, $true).GetString($rawInput) |
            ConvertFrom-Json -AsHashtable -Depth 32
    }
    catch {
        Stop-ConnectionSetup 'connection-setup-input-invalid: JSON could not be parsed.'
    }
    if ($setupInput -isnot [Collections.IDictionary]) {
        Stop-ConnectionSetup 'Connection setup input must be a JSON object.'
    }
    if ($setupInput.Contains('artifactBinding')) {
        # V2 is an explicit, one-registry transaction. Keep the v1 writer and
        # defaults untouched; the artifact branch owns its own locked CAS.
        $arguments = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'Set-SquadArtifactConnection.ps1'),
            '-RepoRoot', $RepoRoot, '-InputPath', $inputFull)
        if ($Confirmed) {
            $arguments += @('-Confirmed', '-ExpectedDocumentHash', $ExpectedDocumentHash,
                '-ExpectedProposalSha256', $ExpectedProposalSha256, '-ExpectedPath', $ExpectedPath,
                '-ExpectedDependenciesSha256', $ExpectedDependenciesSha256)
        }
        & (Join-Path $PSHOME 'pwsh') @arguments
        exit $LASTEXITCODE
    }
    Assert-ConnectionSetupFields -Object $setupInput `
        -Required @('scope', 'binding') `
        -Optional @('squadRoot', 'memberName', 'defaultBindings')

    $scope = ([string]$setupInput['scope']).Trim().ToLowerInvariant()
    if ($scope -notin @('workspace', 'squad', 'member')) {
        Stop-ConnectionSetup 'connection-setup-input-invalid: unsupported scope.'
    }
    $squadRoot = if ($setupInput.Contains('squadRoot')) {
        [string]$setupInput['squadRoot']
    }
    else {
        '.copilot-tracking/squad'
    }
    if ([string]::IsNullOrWhiteSpace($squadRoot)) {
        Stop-ConnectionSetup "Field 'squadRoot' must not be empty."
    }
    $memberName = if ($setupInput.Contains('memberName')) {
        [string]$setupInput['memberName']
    }
    else {
        ''
    }
    $memberName = $memberName.Trim()
    if ($scope -eq 'member' -and
        ($memberName -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$')) {
        Stop-ConnectionSetup "Member-scoped setup requires a lower-kebab memberName."
    }
    if ($scope -ne 'member' -and -not [string]::IsNullOrWhiteSpace($memberName)) {
        Stop-ConnectionSetup "Field 'memberName' is valid only for member scope."
    }
    if ($setupInput['binding'] -isnot [Collections.IDictionary]) {
        Stop-ConnectionSetup "Field 'binding' must be a JSON object."
    }

    $hierarchy = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot `
        -SquadRoot $squadRoot -MemberName $memberName
    if (-not $hierarchy.isSafe) {
        Stop-ConnectionSetup 'connection-setup-input-invalid: destination path is unsafe.'
    }
    $destinationPath = switch ($scope) {
        'workspace' { [string]$hierarchy.workspace }
        'squad' { [string]$hierarchy.squad }
        'member' { [string]$hierarchy.member }
    }
    $squadDirectory = Split-Path -Parent ([string]$hierarchy.squad)
    if ($scope -in @('squad', 'member') -and -not (Test-Path -LiteralPath $squadDirectory -PathType Container)) {
        Stop-ConnectionSetup 'Squad-scoped setup requires an initialized squad or federation root; use workspace scope first.'
    }
    if ($scope -eq 'squad' -and
        -not (Test-Path -LiteralPath (Join-Path $squadDirectory 'team.md') -PathType Leaf) -and
        -not (Test-Path -LiteralPath (Join-Path $squadDirectory 'federation.md') -PathType Leaf)) {
        Stop-ConnectionSetup 'Squad-scoped setup requires team.md or federation.md.'
    }
    $memberDirectory = if ($scope -eq 'member') { Split-Path -Parent $destinationPath } else { '' }
    if ($scope -eq 'member' -and
        -not (Test-Path -LiteralPath (Join-Path $memberDirectory 'team.md') -PathType Leaf)) {
        Stop-ConnectionSetup 'connection-setup-input-invalid: selected member does not exist.'
    }

    $treeLock = Enter-SquadConnectionTreeLock -RepoRoot $RepoRoot
    try {
        $existingBytes = if (Test-Path -LiteralPath $destinationPath -PathType Leaf) {
            [IO.File]::ReadAllBytes($destinationPath)
        }
        else {
            $null
        }
        $currentHash = Get-ConnectionSetupHash -Bytes $existingBytes
        if ($Confirmed -and [string]::IsNullOrWhiteSpace($ExpectedDocumentHash)) {
            Stop-ConnectionSetup 'Confirmed connection setup requires -ExpectedDocumentHash from the preview.'
        }
        if ($Confirmed -and [string]::IsNullOrWhiteSpace($ExpectedProposalSha256)) {
            Stop-ConnectionSetup 'Confirmed connection setup requires -ExpectedProposalSha256 from the preview.'
        }
        if ($Confirmed -and [string]::IsNullOrWhiteSpace($ExpectedPath)) {
            Stop-ConnectionSetup 'Confirmed connection setup requires -ExpectedPath from the preview.'
        }
        if ($Confirmed -and $ExpectedDocumentHash -cne $currentHash) {
            Stop-ConnectionSetup "connection-setup-state-changed: expected '$ExpectedDocumentHash', current '$currentHash'."
        }

        $existingValidation = $null
        if ($null -ne $existingBytes) {
            $existingValidation = Test-SquadConnectionBindingSchema `
                -Path $destinationPath -RepoRoot $RepoRoot -ExpectedScope $scope
            if (-not $existingValidation.valid) {
                Stop-ConnectionSetup "connection-setup-validation-failed: $($existingValidation.reasonCode)"
            }
        }

        $document = if ($null -ne $existingValidation) {
            ConvertTo-ConnectionSetupDocument -Value $existingValidation.document
        }
        else {
            [ordered]@{
                schemaVersion = '1.0'
                scope         = $scope
                bindings      = @()
            }
        }
        $requestedBinding = ConvertTo-ConnectionSetupDocument -Value $setupInput['binding']
        $bindingId = [string](Get-ConnectionSetupProperty -Object $requestedBinding -Name 'bindingId')
        if ([string]::IsNullOrWhiteSpace($bindingId)) {
            Stop-ConnectionSetup "Connection binding requires a bindingId."
        }

        $newBindings = [Collections.Generic.List[object]]::new()
        $hadExistingBinding = $false
        foreach ($existingBinding in @($document['bindings'])) {
            if ([string]$existingBinding['bindingId'] -ceq $bindingId) {
                $hadExistingBinding = $true
                $newBindings.Add($requestedBinding)
            }
            else {
                $newBindings.Add($existingBinding)
            }
        }
        if (-not $hadExistingBinding) {
            $newBindings.Add($requestedBinding)
        }
        $document['bindings'] = @($newBindings)
        $requestedDefaults = if ($setupInput.Contains('defaultBindings')) {
            $setupInput['defaultBindings']
        }
        else {
            $null
        }
        $selectorChanges = Merge-ConnectionSetupDefaults -Document $document `
            -RequestedDefaults $requestedDefaults

        $candidateJson = ($document | ConvertTo-Json -Depth 32) + "`n"
        $candidate = Test-SquadConnectionBindingSchema `
            -JsonText $candidateJson -RepoRoot $RepoRoot -ExpectedScope $scope -Path $destinationPath
        if (-not $candidate.valid) {
            Stop-ConnectionSetup "connection-setup-validation-failed: $($candidate.reasonCode)"
        }
        $candidateCanonical = ConvertTo-SquadConnectionCanonicalJson -Value $candidate.document
        $currentCanonical = if ($null -ne $existingValidation) {
            ConvertTo-SquadConnectionCanonicalJson -Value $existingValidation.document
        }
        else {
            ''
        }
        $changed = ($candidateCanonical -cne $currentCanonical)
        $resolvedBinding = @($candidate.bindings | Where-Object { $_.bindingId -ceq $bindingId })
        if ($resolvedBinding.Count -ne 1) {
            Stop-ConnectionSetup 'connection-setup-validation-failed: validated binding is not unique.'
        }
        $bindingAction = if (-not $hadExistingBinding) {
            'added'
        }
        else {
            $previousResolvedBinding = @($existingValidation.bindings |
                    Where-Object { $_.bindingId -ceq $bindingId })
            if ($previousResolvedBinding.Count -eq 1 -and
                (ConvertTo-SquadConnectionCanonicalJson -Value $previousResolvedBinding[0]) -ceq
                (ConvertTo-SquadConnectionCanonicalJson -Value $resolvedBinding[0])) {
                'unchanged'
            }
            else {
                'updated'
            }
        }
        $relativePath = [IO.Path]::GetRelativePath($RepoRoot, $destinationPath) -replace '\\', '/'
        $proposalHash = Get-SquadConnectionSha256 -Text $candidateCanonical
        if ($Confirmed -and $ExpectedPath -cne $relativePath) {
            Stop-ConnectionSetup 'connection-setup-preview-mismatch: approved destination path changed.'
        }
        if ($Confirmed -and $ExpectedProposalSha256 -cne $proposalHash) {
            Stop-ConnectionSetup 'connection-setup-preview-mismatch: approved transport or proposal changed.'
        }
        $receipt = [ordered]@{
            status          = if (-not $changed) { 'unchanged' } elseif ($Confirmed) { 'written' } else { 'planned' }
            path            = $relativePath
            scope           = $scope
            bindingId       = $bindingId
            action          = $bindingAction
            stateWritten    = ($Confirmed -and $changed)
            fileSha256      = $currentHash
            proposalSha256  = $proposalHash
            confirmation    = [ordered]@{
                path               = $relativePath
                documentSha256     = $currentHash
                proposalSha256     = $proposalHash
            }
            selectorChanges = $selectorChanges
            binding         = [ordered]@{
                bindingId         = [string]$resolvedBinding[0].bindingId
                provider          = [string]$resolvedBinding[0].provider
                serverId          = [string]$resolvedBinding[0].serverId
                target            = $resolvedBinding[0].target
                targetFingerprint = [string]$resolvedBinding[0].targetFingerprint
                authRef           = [string]$resolvedBinding[0].authRef
                authRefDigest     = [string]$resolvedBinding[0].authRefDigest
                allowedRoles      = @($resolvedBinding[0].allowedRoles)
                allowedConnectors = @($resolvedBinding[0].allowedConnectors)
                allowedOperations = @($resolvedBinding[0].allowedOperations)
                isolationMode     = [string]$resolvedBinding[0].isolationMode
                status            = [string]$resolvedBinding[0].status
            }
            aiCost          = 'none'
        }
        if ($changed -and $Confirmed) {
            Write-SquadConnectionsFile -RepoRoot $RepoRoot -DestinationPath $destinationPath `
                -ConnectionsObject $candidate.document -ExpectedScope $scope | Out-Null
            $receipt.fileSha256 = Get-ConnectionSetupHash `
                -Bytes ([IO.File]::ReadAllBytes($destinationPath))
        }
        $receipt | ConvertTo-Json -Depth 32
    }
    finally {
        Exit-SquadConnectionTreeLock -RepoRoot $RepoRoot -Lock $treeLock
    }
}
catch {
    $message = ConvertTo-SquadRedactedText -Text $_.Exception.Message
    [Console]::Error.WriteLine("Set-SquadConnectionBinding: $message")
    exit 1
}
