#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Attended per-learning review, standing-route outbox and undo actions.
.DESCRIPTION
    offer, claim, dismiss, decide, choose, approve, consume and status run the
    per-candidate review in SquadLearningReview.psm1. decide writes a private
    or project entry, or queues the organization or Global projection in the
    private outbox, bound to the exact preview shown with the question.
    pending lists staged candidates from interactive, Autopilot and autonomous
    origins and outbox items still waiting for a decision, confirmation or
    setup (read-only), with each candidate's payloadDigest and digestTag and
    the Global batch digest. remote-decide answers one learning posted with a
    github-issue gate or final-outcome comment: it checks the destination
    first, then claims and decides in one step, bound to the posted
    payloadDigest; a changed or expired candidate returns expired (kept
    private), and an unconsumed claim is released, never dismissed. outbox lists every outbox item
    with its batch digest. undo removes one entry or unsent item routed or
    decided in this session. confirm-batch -Scope global -Confirmed
    -ExpectedBatchDigest -DestinationRoot writes the confirmed Global batch as
    ready-to-pull-request SL- entries; export-outbox writes organization items
    as ready-to-pull-request TL- entries. Nothing is pushed or proposed
    remotely.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][ValidateSet('offer', 'claim', 'dismiss', 'decide', 'choose', 'approve', 'consume', 'status',
        'pending', 'undo', 'outbox', 'confirm-batch', 'export-outbox', 'remote-decide')][string]$Action,
    [string]$ReceiptPath,
    [string]$CandidateId,
    [string]$ClaimId,
    [string]$HostIdentity,
    [ValidateSet('interactive', 'autopilot', 'autonomous', 'watch', 'cloud')][string]$Origin = 'interactive',
    [switch]$ManualReview,
    [string]$ManualIntentId,
    [switch]$FakeDisposableRoot,
    [ValidateSet('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global', 'Ignore')][string]$Choice,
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
    [string]$ExpectedPreviewDigest,
    # remote-decide: the payloadDigest posted with the remote question.
    [string]$ExpectedPayloadDigest,
    [switch]$HumanConfirmed,
    [switch]$Stop,
    [string]$Id,
    [ValidateSet('organization', 'global')][string]$Scope,
    [switch]$Confirmed,
    [string]$ExpectedBatchDigest,
    [string]$DestinationRoot
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'SquadLearningReview.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadLearningRoute.psm1') -Force

function Add-DecisionPreview {
    # The question shows the exact private and project entry bytes and the
    # exact organization and Global projections, so the answer itself is the
    # confirmation for queuing or saving at that destination.
    param($Result, [string]$Root, [string]$Candidate)
    $previews = [ordered]@{}
    foreach ($pair in @(@('private', 'Keep private'), @('project', 'Save to this project'))) {
        $item = Get-LearningDecisionPreview $Root $Candidate $pair[1]
        if ($item.Contains('entry')) { $item.Remove('entry') }
        $previews[$pair[0]] = $item
    }
    $binding = Get-DecisionBinding
    foreach ($destination in @('organization', 'global')) {
        $previews[$destination] = Get-LearningOutboxPreview -Root $Root -Candidate $Candidate -Scope $destination -BindingId $binding
    }
    $Result | Add-Member -NotePropertyName previews -NotePropertyValue $previews
    $Result
}

function Get-DecisionBinding {
    # An explicit binding ID, else the saved organization route's binding.
    if ($ConnectionBindingId) {
        if ($ConnectionBindingId -cmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -and $ConnectionBindingId.Length -le 64) { return $ConnectionBindingId }
        return ''
    }
    try {
        $route = Get-LearningRouteSetting -Root $SquadRoot -AnyMode
        if ($route -and $route['scope'] -ceq 'organization' -and @($route.Keys) -ccontains 'connectionBindingId') {
            return [string]$route['connectionBindingId']
        }
    } catch { Write-Verbose 'No saved organization binding.' }
    ''
}

function Write-Result {
    param($Value)
    $Value | ConvertTo-Json -Depth 8 -Compress
}

function Invoke-OutboxExport {
    param([string]$Root, [string]$ExportScope)
    if (-not $DestinationRoot) { return [ordered]@{ status = 'denied'; reasonCode = 'destination-required' } }
    $arguments = @{ SquadRoot = $Root; Scope = $ExportScope; DestinationRoot = $DestinationRoot }
    if ($Confirmed) { $arguments.Confirmed = $true }
    if ($ExpectedBatchDigest) { $arguments.ExpectedBatchDigest = $ExpectedBatchDigest }
    $output = & (Join-Path $PSScriptRoot 'Export-SquadLearningOutbox.ps1') @arguments
    $text = @($output | Where-Object { $_ -is [string] -and $_ -like '{*' } | Select-Object -Last 1)
    if ($text.Count -ne 1) { return [ordered]@{ status = 'refused'; reasonCode = 'export-unavailable' } }
    $text[0] | ConvertFrom-Json
}

try {
    $reviewParameters = @{}
    foreach ($field in @('SquadRoot', 'Action', 'ReceiptPath', 'CandidateId', 'ClaimId', 'HostIdentity',
            'Origin', 'ManualReview', 'ManualIntentId', 'FakeDisposableRoot', 'Choice', 'ConnectionBindingId',
            'TargetFingerprint', 'TargetNamespace', 'TargetCollection', 'AdapterVersion',
            'PolicyVersion', 'ToolVersion', 'AclFingerprint', 'RouteFingerprint',
            'ActorIdentity', 'ExpectedChoiceDigest', 'ExpectedPreviewDigest', 'HumanConfirmed', 'Stop')) {
        if ($PSBoundParameters.ContainsKey($field)) { $reviewParameters[$field] = $PSBoundParameters[$field] }
    }
    if ($Action -ceq 'remote-decide') {
        # A remote keyword answer claims and decides in one step, bound to the
        # payload digest posted with the question, so the five-minute claim
        # window starts when the answer arrives. A changed, expired or no
        # longer pending candidate stays private and staged for a later stop.
        $expired = [ordered]@{ status = 'expired'; reasonCode = 'candidate-changed'; message = 'expired, kept private' }
        if ($Origin -cin @('watch', 'cloud')) {
            Write-Result ([ordered]@{ status = 'staged-private'; reasonCode = 'noninteractive-origin' })
            exit 0
        }
        if ($ExpectedPayloadDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or -not $Choice -or
            $ManualIntentId -cnotmatch '^[0-9a-f]{32}$' -or $ReceiptPath) {
            Write-Result ([ordered]@{ status = 'denied'; reasonCode = 'remote-answer-invalid' })
            exit 0
        }
        $root = Resolve-SquadLearningReviewRoot $SquadRoot
        $listed = @(Get-SquadLearningPending -SquadRoot $root | Where-Object { $_.id -ceq $CandidateId })
        if ($listed.Count -ne 1 -or $listed[0].payloadDigest -cne $ExpectedPayloadDigest) {
            Write-Result $expired
            exit 0
        }
        # Check the destination before claiming, so a preview or outbox refusal
        # never leaves a live claim behind.
        $outboxScope = if ($Choice -ceq 'Propose publicly to Global') { 'global' } else { 'organization' }
        $preview = $null
        if ($Choice -cne 'Ignore') {
            $preview = if ($Choice -cin @('Propose to organization', 'Propose publicly to Global')) {
                Get-LearningOutboxPreview -Root $SquadRoot -Candidate $CandidateId -Scope $outboxScope -BindingId (Get-DecisionBinding)
            } else { Get-LearningDecisionPreview $SquadRoot $CandidateId $Choice }
            if ($preview.status -cne 'preview') {
                Write-Result ([ordered]@{ status = 'denied'
                        reasonCode = $(if ($preview.reasonCode) { [string]$preview.reasonCode } else { 'entry-invalid' }) })
                exit 0
            }
            if ($Choice -cin @('Propose to organization', 'Propose publicly to Global')) {
                $space = Test-LearningOutboxSpace -Root $root -Scope $outboxScope -Id $preview.id
                if ($space) {
                    Write-Result ([ordered]@{ status = 'denied'; reasonCode = $space })
                    exit 0
                }
            }
        }
        $session = @{ SquadRoot = $SquadRoot; CandidateId = $CandidateId; HostIdentity = $HostIdentity
            Origin = $Origin; ManualReview = $true; ManualIntentId = $ManualIntentId }
        if ($FakeDisposableRoot) { $session.FakeDisposableRoot = $true }
        $claim = Invoke-SquadLearningReview @session -Action claim
        if ($claim.status -cne 'claimed') {
            if ($claim.reasonCode -cin @('candidate-unavailable', 'candidate-ineligible')) { Write-Result $expired }
            else { Write-Result $claim }
            exit 0
        }
        # Any outcome that did not consume the claim releases it without
        # dismissing: other learnings stay askable and this one stays pending.
        $release = { [void](Invoke-SquadLearningReview @session -Action release -ClaimId $claim.claimId) }
        if ($claim.payloadDigest -cne $ExpectedPayloadDigest) {
            & $release
            Write-Result $expired
            exit 0
        }
        if ($Choice -ceq 'Ignore') {
            Write-Result (Invoke-SquadLearningReview @session -Action decide -ClaimId $claim.claimId -Choice Ignore)
            exit 0
        }
        $decision = @{ SquadRoot = $SquadRoot; Action = 'decide'; CandidateId = $CandidateId; ClaimId = $claim.claimId
            HostIdentity = $HostIdentity; Origin = $Origin; ManualReview = $true; ManualIntentId = $ManualIntentId
            Choice = $Choice; HumanConfirmed = $true; ExpectedPreviewDigest = [string]$preview.previewDigest }
        if ($FakeDisposableRoot) { $decision.FakeDisposableRoot = $true }
        if ($ConnectionBindingId) { $decision.ConnectionBindingId = $ConnectionBindingId }
        $output = & $PSCommandPath @decision 2>$null
        $text = @($output | Where-Object { $_ -is [string] -and $_ -like '{*' } | Select-Object -Last 1)
        if ($text.Count -ne 1) {
            # A consumed claim is kept (never replay the answer); an unconsumed one is released.
            & $release
            Write-Result ([ordered]@{ status = 'local-save-uncertain'; reasonCode = 'no-retry' })
            exit 0
        }
        $decided = $text[0] | ConvertFrom-Json
        if ($decided.status -ceq 'denied') {
            & $release
            if ($decided.reasonCode -cin @('candidate-drift', 'claim-expired-or-closed', 'claim-invalid')) {
                Write-Result ([ordered]@{ status = 'expired'; reasonCode = [string]$decided.reasonCode; message = 'expired, kept private' })
                exit 0
            }
        }
        Write-Result $decided
        exit 0
    }
    if ($Action -cin @('pending', 'undo', 'outbox', 'confirm-batch', 'export-outbox')) {
        $root = Resolve-SquadLearningReviewRoot $SquadRoot
        if ($Action -cin @('undo', 'confirm-batch', 'export-outbox') -and $Origin -cin @('watch', 'cloud')) {
            Write-Result ([ordered]@{ status = 'staged-private'; reasonCode = 'noninteractive-origin' })
            exit 0
        }
        $result = switch ($Action) {
            'pending' {
                # Read-only: candidates still to decide, then outbox items
                # waiting for a Global batch confirmation or organization setup.
                $records = @(Get-SquadLearningOutbox -Root $root | Where-Object {
                        $_.Item.status -cin @('awaiting-batch-confirmation', 'setup-required') })
                $waiting = @($records | ForEach-Object { [ordered]@{ id = $_.Item.id; scope = $_.Item.scope; status = $_.Item.status } })
                $globalBatch = @($records | Where-Object { $_.Item.scope -ceq 'global' })
                [ordered]@{ status = 'pending'; candidates = @(Get-SquadLearningPending -SquadRoot $root); outbox = $waiting
                    globalBatch = [ordered]@{ count = $globalBatch.Count; batchDigest = (Get-LearningOutboxBatchDigest $globalBatch) } }
            }
            'outbox' {
                $records = @(Get-SquadLearningOutbox -Root $root -IncludeExported)
                $organizationBatch = @($records | Where-Object { $_.Item.scope -ceq 'organization' -and $_.Item.status -cin @('queued', 'setup-required') })
                $globalBatch = @($records | Where-Object { $_.Item.scope -ceq 'global' -and $_.Item.status -ceq 'awaiting-batch-confirmation' })
                [ordered]@{
                    status = 'listed'
                    items = @($records | ForEach-Object {
                            [ordered]@{ id = $_.Item.id; scope = $_.Item.scope; status = $_.Item.status
                                trigger = $_.Item.entry.trigger; rule = $_.Item.entry.rule; roles = @($_.Item.entry.roles)
                                profiles = @($_.Item.entry.profiles); packs = @($_.Item.entry.packs)
                                queuedAt = $_.Item.queuedAt; exportedAt = $_.Item.exportedAt } })
                    batches = [ordered]@{
                        organization = [ordered]@{ count = $organizationBatch.Count; batchDigest = (Get-LearningOutboxBatchDigest $organizationBatch) }
                        global = [ordered]@{ count = $globalBatch.Count; batchDigest = (Get-LearningOutboxBatchDigest $globalBatch) }
                    }
                }
            }
            'undo' { Remove-SquadLearningRouted -Root $root -Id $Id }
            'confirm-batch' {
                # One confirmation for the whole Global batch shown to the user.
                if ($Scope -cne 'global') { [ordered]@{ status = 'denied'; reasonCode = 'scope-invalid' } }
                elseif (-not $Confirmed -or $ExpectedBatchDigest -cnotmatch '^sha256:[0-9a-f]{64}$') {
                    [ordered]@{ status = 'denied'; reasonCode = 'batch-confirmation' }
                }
                else { Invoke-OutboxExport $root 'global' }
            }
            'export-outbox' { Invoke-OutboxExport $root $(if ($Scope) { $Scope } else { 'organization' }) }
        }
        Write-Result $result
        exit 0
    }
    $outboxChoice = $Choice -cin @('Propose to organization', 'Propose publicly to Global')
    if ($Action -eq 'decide' -and $Choice -cin @('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global') -and -not $Stop) {
        if (-not $HumanConfirmed -or $ExpectedPreviewDigest -cnotmatch '^sha256:[0-9a-f]{64}$') {
            [pscustomobject]@{ status = 'denied'; reasonCode = 'decision-invalid' } | ConvertTo-Json -Compress
            exit 0
        }
        $outboxScope = if ($Choice -ceq 'Propose publicly to Global') { 'global' } else { 'organization' }
        $binding = if ($outboxChoice) { Get-DecisionBinding } else { '' }
        $preview = if ($outboxChoice) {
            Get-LearningOutboxPreview -Root $SquadRoot -Candidate $CandidateId -Scope $outboxScope -BindingId $binding
        } else { Get-LearningDecisionPreview $SquadRoot $CandidateId $Choice }
        if ($preview.status -cne 'preview' -or $preview.previewDigest -cne $ExpectedPreviewDigest) {
            [pscustomobject]@{ status = 'denied'; reasonCode = 'entry-drift' } | ConvertTo-Json -Compress
            exit 0
        }
        if ($outboxChoice) {
            # Refuse a full or colliding outbox before the answer is consumed,
            # so the claim stays live instead of an uncertain queue.
            $space = Test-LearningOutboxSpace -Root (Resolve-SquadLearningReviewRoot $SquadRoot) -Scope $outboxScope -Id $preview.id
            if ($space) {
                [pscustomobject]@{ status = 'denied'; reasonCode = $space } | ConvertTo-Json -Compress
                exit 0
            }
        }
        $reviewParameters.PreviewDigest = $preview.previewDigest
        $result = Invoke-SquadLearningReview @reviewParameters
        if ($result.status -cnotin @('decided', 'decided-fake-only')) {
            $result | ConvertTo-Json -Depth 6 -Compress
            exit 0
        }
        if ($outboxChoice) {
            # The answer queues the shown projection; organization waits for an
            # export (or setup first), Global for one batch confirmation.
            $root = Resolve-SquadLearningReviewRoot $SquadRoot
            $lock = $null
            try {
                $lock = Open-LearningRouteLock $root
                $item = Add-LearningOutboxItem -Root $root -Scope $outboxScope -Entry $preview.entry -BindingId $binding
            } catch {
                [pscustomobject]@{ status = 'local-save-uncertain'; reasonCode = 'no-retry' } | ConvertTo-Json -Compress
                exit 0
            } finally { if ($lock) { $lock.Dispose() } }
            [pscustomobject]@{ status = $item.status; id = $item.id; scope = $outboxScope
                entryPath = $preview.destination; audience = $preview.audience; actionPort = $result.actionPort
                reasonCode = $(if ($item.status -ceq 'setup-required') { 'binding-unconfigured' } else { $null }) } |
                ConvertTo-Json -Depth 6 -Compress
            exit 0
        }
        $entry = $preview.entry
        $saved = $null
        try {
            $saved = (& (Join-Path $PSScriptRoot 'New-SquadLearningEntry.ps1') @entry -Write -Confirmed `
                    -ExpectedDigest $preview.previewDigest -ExpectedBytes ([string]$preview.utf8Bytes) | ConvertFrom-Json)
        } catch { $saved = $null }
        if ($LASTEXITCODE -ne 0 -or -not $saved -or $saved.status -cne 'written-local') {
            # The decision was consumed before the attempt; never replay on failure.
            [pscustomobject]@{ status = 'local-save-uncertain'; reasonCode = 'no-retry' } |
                ConvertTo-Json -Compress
            exit 0
        }
        $project = $Choice -ceq 'Save to this project'
        $index = Update-LearningDecisionIndex $SquadRoot $project
        [pscustomobject]@{ status = $(if ($project) { 'saved-project' } else { 'saved-private' })
            id = $saved.id; entryPath = $preview.destination; audience = $preview.audience
            actionPort = $result.actionPort
            indexStatus = $index.indexStatus; indexReasonCode = $index.indexReasonCode } |
            ConvertTo-Json -Depth 6 -Compress
        exit 0
    }
    $result = Invoke-SquadLearningReview @reviewParameters
    if ($Action -in @('offer', 'claim') -and $result.status -cin @('offered', 'claimed')) {
        $result = Add-DecisionPreview $result $SquadRoot $CandidateId
    }
    $result | ConvertTo-Json -Depth 6 -Compress
} catch {
    # Never echo exception text: source and receipt data are untrusted.
    [Console]::Error.WriteLine('learning-review: private-state-unavailable')
    exit 2
}
