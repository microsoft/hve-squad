#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][ValidateSet('offer', 'claim', 'dismiss', 'choose', 'approve', 'consume', 'save-local', 'status')][string]$Action,
    [string]$ReceiptPath,
    [string]$CandidateId,
    [string]$ClaimId,
    [string]$HostIdentity,
    [ValidateSet('interactive', 'autopilot', 'autonomous', 'watch', 'cloud')][string]$Origin = 'interactive',
    [switch]$ManualReview,
    [string]$ManualIntentId,
    [switch]$FakeDisposableRoot,
    [ValidateSet('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global')][string]$Choice,
    [string]$ConnectionBindingId,
    [string]$TargetFingerprint,
    [string]$TargetNamespace,
    [string]$TargetCollection,
    [string]$AdapterVersion,
    [string]$PolicyVersion,
    [string]$ToolVersion,
    [string]$AclFingerprint,
    [string]$RouteFingerprint,
    [string]$ActorIdentity,
    [string]$ExpectedChoiceDigest,
    [switch]$HumanConfirmed,
    [switch]$Stop,
    [string]$DestinationRoot,
    [string]$Slug,
    [string]$SourceContext,
    [string[]]$Profiles,
    [string[]]$Packs,
    [string[]]$Roles,
    [string]$DateAdded,
    [string]$LastVerified,
    [string]$ExpectedEntryDigest,
    [string]$ExpectedEntryBytes,
    [switch]$EntryConfirmed
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'SquadLearningReview.psm1') -Force
try {
    $reviewParameters = @{}
    foreach ($field in @('SquadRoot', 'Action', 'ReceiptPath', 'CandidateId', 'ClaimId', 'HostIdentity',
            'Origin', 'ManualReview', 'ManualIntentId', 'FakeDisposableRoot', 'Choice', 'ConnectionBindingId',
            'TargetFingerprint', 'TargetNamespace', 'TargetCollection', 'AdapterVersion',
            'PolicyVersion', 'ToolVersion', 'AclFingerprint', 'RouteFingerprint',
            'ActorIdentity', 'ExpectedChoiceDigest', 'HumanConfirmed', 'Stop')) {
        if ($PSBoundParameters.ContainsKey($field)) { $reviewParameters[$field] = $PSBoundParameters[$field] }
    }
    if ($Action -eq 'save-local') {
        # This path is fake-only too; the module refuses real roots. The entry
        # preview and its confirmation are independent of choosing a project.
        if (-not $FakeDisposableRoot -or $Choice -cne 'Save to this project' -or
            -not $EntryConfirmed -or -not $HumanConfirmed -or $Stop -or
            [IO.Path]::GetFullPath($DestinationRoot) -cne [IO.Path]::GetFullPath($SquadRoot) -or
            $ExpectedEntryDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
            $ExpectedEntryBytes -cnotmatch '^[1-9][0-9]{0,7}$') {
            [pscustomobject]@{ status = 'denied'; reasonCode = 'entry-confirmation' } |
                ConvertTo-Json -Compress
            exit 0
        }
        $entryScript = Join-Path $PSScriptRoot 'New-SquadLearningEntry.ps1'
        $entry = @{
            CandidateId = $CandidateId; SquadRoot = $SquadRoot; DestinationRoot = $DestinationRoot
            Slug = $Slug; SourceContext = $SourceContext; Profiles = $Profiles
            Packs = $Packs; Roles = $Roles; DateAdded = $DateAdded; LastVerified = $LastVerified
            Scope = 'local'; Action = 'local'
        }
        $preview = (& $entryScript @entry | ConvertFrom-Json)
        if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview' -or
            $preview.digest -cne $ExpectedEntryDigest -or
            [string]$preview.utf8Bytes -cne $ExpectedEntryBytes) {
            [pscustomobject]@{ status = 'denied'; reasonCode = 'entry-drift' } |
                ConvertTo-Json -Compress
            exit 0
        }
        $reviewParameters.Action = 'consume'
        $result = Invoke-SquadLearningReview @reviewParameters
        if ($result.status -cne 'consumed-fake-only') {
            $result | ConvertTo-Json -Depth 6 -Compress
            exit 0
        }
        $saved = (& $entryScript @entry -Write -Confirmed -ExpectedDigest $ExpectedEntryDigest `
            -ExpectedBytes $ExpectedEntryBytes | ConvertFrom-Json)
        if ($LASTEXITCODE -ne 0 -or $saved.status -cne 'written-local') {
            # Approval was consumed before the attempt; never replay on failure.
            [pscustomobject]@{ status = 'local-save-uncertain'; reasonCode = 'no-retry' } |
                ConvertTo-Json -Compress
            exit 0
        }
        [pscustomobject]@{ status = 'saved-local'; entryPath = $saved.entryPath
            indexStatus = 'separate-review-required' } | ConvertTo-Json -Compress
        exit 0
    }
    $result = Invoke-SquadLearningReview @reviewParameters
    $result | ConvertTo-Json -Depth 6 -Compress
} catch {
    # Never echo exception text: source and receipt data are untrusted.
    [Console]::Error.WriteLine('learning-review: private-state-unavailable')
    exit 2
}
