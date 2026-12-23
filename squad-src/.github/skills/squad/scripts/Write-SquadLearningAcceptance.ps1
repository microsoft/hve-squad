#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Record a confirmed human-accepted review correction in a selected squad.
.DESCRIPTION
    -Confirmed is mandatory. The review reference is a repository-relative
    .copilot-tracking/reviews/*.md path, never a URL, anchor, absolute path or
    link. Appends a digest-bound decision under the shared per-root lock, then
    independently verifies and stages an optional sanitized local candidate.
    A secondary stage failure does not undo or replay the accepted decision.
#>
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][string]$ReviewRef,
    [Parameter(Mandatory)][ValidateLength(1, 64)][ValidatePattern('^[a-z0-9][a-z0-9-]*$')][string]$TopicId,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][long]$Turn,
    [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9-]{0,63}$')][string]$OwnerRole,
    [switch]$Confirmed,
    [ValidateRange(1, 120)][int]$LockTimeoutSeconds = 30
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force

function Get-AcceptanceCanonicalPath {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $current = [IO.Path]::GetPathRoot($full)
    foreach ($part in @($full.Substring($current.Length) -split '[\\/]' | Where-Object { $_ })) {
        $candidate = Join-Path $current $part
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
        $target = $item.ResolveLinkTarget($true)
        $current = if ($null -ne $target) { $target.FullName } else { $item.FullName }
    }
    $current.TrimEnd('\', '/')
}

$lock = $null
$committed = $false
try {
    if (-not $Confirmed) { throw 'not-confirmed' }
    $SquadRoot = Get-AcceptanceCanonicalPath $SquadRoot
    if (-not (Test-Path -LiteralPath (Join-Path $SquadRoot 'team.md') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $SquadRoot 'state.json') -PathType Leaf) -or
        (Test-Path -LiteralPath (Join-Path $SquadRoot 'federation.md'))) { throw 'unsupported-root' }
    $artifact = Get-SquadLearningReviewArtifact -SquadRoot $SquadRoot -ReviewRef $ReviewRef
    $ledger = Join-Path $SquadRoot 'decisions.md'
    if (-not (Test-Path -LiteralPath $ledger -PathType Leaf) -or
        ((Get-Item -LiteralPath $ledger -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'ledger-unavailable' }
    $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($SquadRoot.ToLowerInvariant()))).Substring(0, 16)
    $deadline = [DateTime]::UtcNow.AddSeconds($LockTimeoutSeconds)
    do {
        try {
            $lock = [IO.FileStream]::new((Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"),
                [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        }
        catch [IO.IOException] {
            if ([DateTime]::UtcNow -gt $deadline) { throw 'lock-unavailable' }
            Start-Sleep -Milliseconds 100
        }
    } while ($null -eq $lock)
    # Re-read the artifact under the state lock; a changed file must not
    # inherit an earlier digest or an already recorded acceptance.
    $current = Get-SquadLearningReviewArtifact -SquadRoot $SquadRoot -ReviewRef $ReviewRef
    if ($artifact.digest -cne $current.digest) { throw 'artifact-changed' }
    $original = [IO.File]::ReadAllBytes($ledger)
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($original)
    if ([regex]::IsMatch($text, '(?m)^\* Review Ref: ' + [regex]::Escape($ReviewRef) + '\r?$')) { throw 'replayed-acceptance' }
    $timestamp = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    $heading = "Human Accepted Review Correction $timestamp $TopicId"
    if ([regex]::IsMatch($text, '(?m)^## ' + [regex]::Escape($heading) + '\r?$')) { throw 'replayed-acceptance' }
    $anchor = (($heading.ToLowerInvariant() -replace '[^\p{L}\p{Nd}_ -]', '') -replace ' +', '-')
    $decisionRef = "$($artifact.decisionPath)#$anchor"
    $evidence = [ordered]@{
        schemaVersion = '1.0'; kind = 'accepted-correction'; decisionRef = $decisionRef
        reviewRef = $ReviewRef; correctionDigest = $current.digest; ownerRole = $OwnerRole
        turn = [long]$Turn
        eventIdentity = "$decisionRef|$ReviewRef|$($current.digest)|$Turn|$OwnerRole"
    }
    if ($evidence.eventIdentity.Length -gt 256) { throw 'evidence-invalid' }
    $proof = Get-LearningDigest (Get-LearningPrivateKey -SquadRoot $SquadRoot) "acceptance|$($evidence.eventIdentity)|user-accepted-correction|yes"
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = @(
        "## $heading", '',
        "* Review Ref: $ReviewRef",
        "* Correction Digest: $($current.digest)",
        '* Accepted: yes',
        '* Decision: user-accepted-correction',
        "* Turn: $Turn",
        "* Owner Role: $OwnerRole",
        "* Acceptance Proof: $proof",
        ''
    )
    $separator = if (-not $text -or $text.EndsWith("$newline$newline")) { '' }
        elseif ($text.EndsWith($newline)) { $newline }
        else { "$newline$newline" }
    $updated = $text + $separator + ($lines -join $newline) + $newline
    if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($ledger)) -cne [Convert]::ToBase64String($original)) { throw 'ledger-changed' }
    $temporary = Join-Path $SquadRoot ('.learning-acceptance.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temporary, $updated, [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($temporary, $ledger, $true)
        $committed = $true
    }
    finally { if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force } }
    # A committed ledger decision is primary; stage errors are closed receipts.
    $stage = [pscustomobject]@{
        learningStage = [ordered]@{ schemaVersion = '1.0'; status = 'failed'; reasonCode = 'stage-unavailable' }
        pendingCandidates = @()
    }
    try {
        $mode = (Get-Content -LiteralPath (Join-Path $SquadRoot 'state.json') -Raw | ConvertFrom-Json).mode
        if ($mode -cnotin @('interactive', 'autonomous', 'autopilot', 'watch', 'cloud')) { $mode = 'autonomous' }
        # Same unattended-host downgrade as the handoff and verdict writers.
        if ($env:SQUAD_WATCH_RUN_ID) { $mode = 'watch' }
        elseif ($env:GITHUB_ACTIONS -or $env:COPILOT_CLOUD_AGENT) { $mode = 'cloud' }
        $stage = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind review-correction -SignalKind accepted-correction `
            -OwnerRole $OwnerRole -OriginMode $mode -EvidenceText $TopicId -EventIdentity $evidence.eventIdentity `
            -LearningEvidence $evidence
    }
    catch { Write-Verbose "Local learning stage unavailable: $($_.Exception.GetType().Name)" }
    if ($stage.learningStage.status -eq 'failed') {
        [Console]::Error.WriteLine('WARN learning-stage: secondary stage unavailable; accepted decision committed. Use explicit cold discovery, not a replay.')
    }
    $acceptanceReceipt = [ordered]@{ schemaVersion = '1.0'; status = 'written'; decisionRef = $decisionRef
        learningExtensionVersion = '1.0'
        learningEvidence = $evidence; learningStage = $stage.learningStage
        pendingCandidates = @($stage.pendingCandidates) }
    if ($stage.learningStage.status -ceq 'staged' -and @($stage.pendingCandidates).Count -gt 0) {
        # Same attended review hint as the writers; it is not approval.
        $reviewHint = Get-SquadLearningReviewHint -SquadRoot $SquadRoot -OriginMode $mode `
            -PendingCandidates @($stage.pendingCandidates)
        if ($reviewHint) { $acceptanceReceipt['learningReview'] = $reviewHint }
        # A saved standing route runs as a secondary step under the same lock;
        # it never touches the accepted decision.
        $learningRoute = $null
        try {
            Import-Module (Join-Path $PSScriptRoot 'SquadLearningRoute.psm1') -Force -ErrorAction Stop
            $learningRoute = Invoke-SquadLearningRoute -SquadRoot $SquadRoot -OriginMode $mode `
                -PendingCandidates @($stage.pendingCandidates)
        }
        catch { $learningRoute = [ordered]@{ status = 'failed'; scope = $null; id = $null; reasonCode = 'route-unavailable' } }
        if ($learningRoute) { $acceptanceReceipt['learningRoute'] = $learningRoute }
    }
    $acceptanceReceipt | ConvertTo-Json -Compress -Depth 6
}
catch {
    if ($committed) {
        [Console]::Error.WriteLine('Write-SquadLearningAcceptance: accepted ledger entry committed; secondary output unavailable. Do not retry the decision.')
    }
    else {
        [Console]::Error.WriteLine('Write-SquadLearningAcceptance: refusal; no acceptance was authorized by this invocation.')
    }
    exit 2
}
finally { if ($null -ne $lock) { $lock.Dispose() } }
