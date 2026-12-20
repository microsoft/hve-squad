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
$targetFields = @('TargetFingerprint', 'TargetNamespace', 'TargetCollection', 'AdapterVersion',
    'PolicyVersion', 'ToolVersion', 'AclFingerprint', 'RouteFingerprint', 'ActorIdentity')

function Get-ProjectLocalTarget {
    # A project save has no remote target, ACL or route. Its exact target is
    # fixed and derived from the active root, never from model input, so the
    # human confirms the same values that approve and save-local recompute.
    param([string]$Root)
    $normalized = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/').Replace('\', '/')
    $match = [regex]::Match($normalized, '(?i)/(?<root>\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?)$')
    if (-not $match.Success) { return $null }
    $relative = $match.Groups['root'].Value.ToLowerInvariant()
    $sourceId = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes("hve-squad-local-learnings|$relative"))).Substring(0, 32).ToLowerInvariant()
    [ordered]@{
        TargetFingerprint = "project-local:$sourceId"; TargetNamespace = 'project-local'
        TargetCollection = 'learnings-entries'; AdapterVersion = 'local-entry-1.0'
        PolicyVersion = 'squad-learning-1.0'; ToolVersion = 'squad-learning-review-1.0'
        AclFingerprint = 'project-only'; RouteFingerprint = 'local-filesystem'
        ActorIdentity = 'attended-user'; SourceId = $sourceId
        Destination = "$relative/learnings/entries"
    }
}

function Get-LocalIndexPreview {
    # Offer, never write, the reviewed local index that lets the dispatch brief
    # select saved entries. Publishing it needs its own exact confirmation.
    param([string]$Root)
    try {
        $local = Get-ProjectLocalTarget $Root
        if (-not $local) { return [ordered]@{ status = 'unavailable'; reasonCode = 'index-path' } }
        $corpus = Join-Path ([IO.Path]::GetFullPath($Root)) 'learnings'
        $arguments = [ordered]@{
            CorpusRoot = $corpus; SourceId = $local.SourceId; SourceKind = 'workspace'; Scope = 'local'
            Generation = 1; GeneratedAt = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        }
        $indexPath = Join-Path $corpus 'index.json'
        if (Test-Path -LiteralPath $indexPath) {
            # The next generation keeps the existing index's reviewed source ID.
            # JsonNode keeps generatedAt as its exact text, not a parsed date.
            $old = [Text.Json.Nodes.JsonNode]::Parse([IO.File]::ReadAllText($indexPath))
            $sources = @($old['sources'] | Where-Object { $_['kind'].GetValue[string]() -ceq 'workspace' })
            if ($sources.Count -ne 1) { return [ordered]@{ status = 'unavailable'; reasonCode = 'index-source' } }
            $arguments.SourceId = $sources[0]['sourceId'].GetValue[string]()
            $arguments.Generation = [int]($old['generation'].GetValue[long]() + 1)
            $previous = $old['generatedAt'].GetValue[string]()
            if ($arguments.GeneratedAt -clt $previous) { $arguments.GeneratedAt = $previous }
        }
        $preview = & (Join-Path $PSScriptRoot 'New-SquadLearningIndex.ps1') @arguments | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview') {
            return [ordered]@{ status = 'unavailable'
                reasonCode = $(if ($preview.reasonCode) { [string]$preview.reasonCode } else { 'index-invalid' }) }
        }
        [ordered]@{
            status = 'preview'; arguments = $arguments; digest = $preview.digest
            utf8Bytes = $preview.utf8Bytes; generation = $preview.generation
            entries = $preview.entries; tombstones = $preview.tombstones
        }
    } catch { [ordered]@{ status = 'unavailable'; reasonCode = 'index-invalid' } }
}

try {
    $reviewParameters = @{}
    foreach ($field in @('SquadRoot', 'Action', 'ReceiptPath', 'CandidateId', 'ClaimId', 'HostIdentity',
            'Origin', 'ManualReview', 'ManualIntentId', 'FakeDisposableRoot', 'Choice', 'ConnectionBindingId',
            'TargetFingerprint', 'TargetNamespace', 'TargetCollection', 'AdapterVersion',
            'PolicyVersion', 'ToolVersion', 'AclFingerprint', 'RouteFingerprint',
            'ActorIdentity', 'ExpectedChoiceDigest', 'HumanConfirmed', 'Stop')) {
        if ($PSBoundParameters.ContainsKey($field)) { $reviewParameters[$field] = $PSBoundParameters[$field] }
    }
    # Only a project save derives its target, and only when the caller names
    # none of it; organization and Global still need exact bound values.
    $localTarget = $null
    $namedTarget = $false
    foreach ($field in $targetFields) { if ($PSBoundParameters.ContainsKey($field)) { $namedTarget = $true } }
    if ($Choice -ceq 'Save to this project' -and $Action -in @('choose', 'approve', 'consume', 'save-local') -and
        -not $namedTarget) {
        $localTarget = Get-ProjectLocalTarget $SquadRoot
        if ($localTarget) { foreach ($field in $targetFields) { $reviewParameters[$field] = $localTarget[$field] } }
    }
    if ($Action -eq 'save-local') {
        # The entry preview and its exact byte confirmation are independent of
        # choosing a project: a consumed choice alone never writes an entry.
        if ($Choice -cne 'Save to this project' -or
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
        if ($result.status -cnotin @('consumed', 'consumed-fake-only')) {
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
            indexStatus = 'separate-review-required'
            indexPreview = (Get-LocalIndexPreview $DestinationRoot) } | ConvertTo-Json -Depth 6 -Compress
        exit 0
    }
    $result = Invoke-SquadLearningReview @reviewParameters
    if ($localTarget -and $result.status -ceq 'confirmation-required') {
        # Show the derived values beside the choice; approval recomputes them.
        $shown = [ordered]@{ destination = $localTarget.Destination; audience = 'this project only' }
        foreach ($field in $targetFields) { $shown[$field] = $localTarget[$field] }
        $result | Add-Member -NotePropertyName localTarget -NotePropertyValue $shown
    }
    $result | ConvertTo-Json -Depth 6 -Compress
} catch {
    # Never echo exception text: source and receipt data are untrusted.
    [Console]::Error.WriteLine('learning-review: private-state-unavailable')
    exit 2
}
