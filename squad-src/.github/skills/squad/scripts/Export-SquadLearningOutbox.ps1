#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Writes queued organization or confirmed Global learnings as ready-to-PR entries.
.DESCRIPTION
    Until organization and Global adapters exist, an explicit export delivers
    the private outbox (<squadRoot>/learning-outbox/). -Scope organization
    writes every queued or setup-required organization item as a TL- entry
    under <DestinationRoot>/squad-src/.github/skills/squad-learnings-tenant
    (a local clone of the organization learnings repository). -Scope global
    writes the awaiting Global batch as SL- entries plus their change
    fragments under <DestinationRoot>/squad-src/.github/skills/squad (a local
    clone of microsoft/hve-squad) only with -Confirmed and the exact
    -ExpectedBatchDigest shown with the batch question. Each entry goes
    through New-SquadLearningEntry.ps1; an exported item becomes status
    exported, moves to learning-outbox/<scope>/exported/ (the newest 256 are
    kept) so it never uses up active capacity, and is never written twice. Nothing is committed, pushed or
    proposed: the push and the pull request stay an Impactful Action.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][ValidateSet('organization', 'global')][string]$Scope,
    [Parameter(Mandatory)][string]$DestinationRoot,
    [switch]$Confirmed,
    [string]$ExpectedBatchDigest
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$utf8 = [Text.UTF8Encoding]::new($false)
$lock = $null
$exported = [Collections.Generic.List[string]]::new()

function Write-ExportResult {
    param([string]$Status, $ReasonCode, $BatchDigest = $null)
    [ordered]@{ status = $Status; reasonCode = $ReasonCode; scope = $Scope
        exported = $exported.Count; ids = @($exported); batchDigest = $BatchDigest } | ConvertTo-Json -Compress
}

try {
    Import-Module (Join-Path $PSScriptRoot 'SquadLearningRoute.psm1') -Force
    $root = [IO.Path]::GetFullPath($SquadRoot).TrimEnd('\', '/')
    if ($root -match '^(?:\\\\|//)' -or -not (Get-LearningRouteRootRelative $root) -or
        -not (Test-Path -LiteralPath $root -PathType Container)) { throw 'export-path' }
    if (-not [IO.Path]::IsPathFullyQualified($DestinationRoot) -or $DestinationRoot -match '^(?:\\\\|//)' -or
        -not (Test-Path -LiteralPath $DestinationRoot -PathType Container)) { throw 'export-path' }
    $target = Join-Path ([IO.Path]::GetFullPath($DestinationRoot)) $(if ($Scope -ceq 'global') {
            'squad-src/.github/skills/squad' } else { 'squad-src/.github/skills/squad-learnings-tenant' })
    if (-not (Test-Path -LiteralPath (Join-Path $target 'learnings/entries') -PathType Container)) { throw 'export-path' }
    $lock = Open-LearningRouteLock $root
    $statuses = if ($Scope -ceq 'global') { @('awaiting-batch-confirmation') } else { @('queued', 'setup-required') }
    $records = @(Get-SquadLearningOutbox -Root $root -Scope $Scope | Where-Object { $_.Item.status -cin $statuses })
    $digest = Get-LearningOutboxBatchDigest $records
    if ($records.Count -eq 0) {
        Write-ExportResult 'empty' $null
        exit 0
    }
    # The Global batch leaves the outbox only with one confirmation of exactly
    # the batch shown; an organization export may also be bound to its digest.
    if (($Scope -ceq 'global' -and -not $Confirmed) -or
        (($Scope -ceq 'global' -or $ExpectedBatchDigest) -and $ExpectedBatchDigest -cne $digest)) {
        Write-ExportResult 'denied' $(if ($Scope -ceq 'global' -and -not $Confirmed) { 'batch-confirmation' } else { 'batch-drift' }) $digest
        exit 0
    }
    $writer = Join-Path $PSScriptRoot 'New-SquadLearningEntry.ps1'
    $action = if ($Scope -ceq 'global') { 'upstream-pr' } else { 'tenant-pr' }
    foreach ($record in $records) {
        $temporary = Join-Path ([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($record.Path))) (
            '.export-' + [guid]::NewGuid().ToString('N') + '.tmp')
        try {
            [IO.File]::WriteAllBytes($temporary, $utf8.GetBytes((ConvertTo-Json -InputObject $record.Item.entry -Compress -Depth 5)))
            $arguments = @{ PayloadPath = $temporary; DestinationRoot = $target; Action = $action }
            $preview = & $writer @arguments | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview' -or $preview.id -cne $record.Item.id) {
                Write-ExportResult $(if ($exported.Count) { 'partial' } else { 'refused' }) $(
                    if ($preview -and $preview.PSObject.Properties['reasonCode']) { [string]$preview.reasonCode } else { 'entry-invalid' }) $digest
                exit 2
            }
            $written = & $writer @arguments -Write -Confirmed -ExpectedDigest $preview.digest `
                -ExpectedBytes ([string]$preview.utf8Bytes) | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0 -or $written.status -cne 'written-local') {
                Write-ExportResult $(if ($exported.Count) { 'partial' } else { 'refused' }) $(
                    if ($written -and $written.PSObject.Properties['reasonCode']) { [string]$written.reasonCode } else { 'entry-invalid' }) $digest
                exit 2
            }
        } finally {
            if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
        }
        $item = Complete-LearningOutboxItem -Root $root -Record $record
        $exported.Add([string]$item.id)
    }
    Write-ExportResult 'exported' $null $digest
    exit 0
}
catch {
    # Never echo exception text: entry text and paths stay local.
    $code = [string]$_.Exception.Message
    if ($code -cnotin @('export-path', 'outbox-invalid', 'outbox-capacity', 'route-busy')) { $code = 'export-unavailable' }
    Write-ExportResult $(if ($exported.Count) { 'partial' } else { 'refused' }) $code
    exit 2
}
finally {
    if ($lock) { $lock.Dispose() }
}
