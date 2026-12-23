#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Rebuilds the derived, git-ignored index of the tracked project learnings.
.DESCRIPTION
    Project entries live in .github/squad-learnings/entries and are reviewed in
    the pull request that adds them, so this rebuild needs no separate
    confirmation. It never commits an index for the tracked folder (two branches
    that each add an entry would always conflict on it). The index, its
    provenance sidecar and a manifest digest of the folder listing (file names
    and byte sizes) are written under <squadRoot>/learnings/project-index/.
    Run after a project save, from Doctor, or by the Coordinator at turn start
    when the brief reports repair-needed with reason project-index-stale. The
    dispatch brief only compares the manifest; it never rebuilds.
.PARAMETER Check
    Report current or stale without writing.
.PARAMETER LockHeld
    Only for a caller that already holds the per-root lock (a writer's routed
    step, an undo or a settings reroute); skips taking it again.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [switch]$Check,
    [switch]$LockHeld
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$utf8 = [Text.UTF8Encoding]::new($false)

function Deny-ProjectIndex { param([string]$Code) throw $Code }
function Get-FileDigest {
    param([string]$Path)
    'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))).ToLowerInvariant()
}
function Remove-DerivedIndex {
    param([string]$IndexRoot)
    foreach ($name in @('manifest.json', 'index.json', 'provenance.json')) {
        $path = Join-Path $IndexRoot $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { [IO.File]::Delete($path) }
    }
}
function Write-Manifest {
    param([string]$IndexRoot, [string]$EntriesDigest, [string]$IndexDigest)
    $bytes = $utf8.GetBytes((ConvertTo-Json -Compress -InputObject ([ordered]@{
                    schemaVersion = '1.0'; kind = 'project-learning-manifest'
                    entriesDigest = $EntriesDigest; indexDigest = $IndexDigest
                })))
    $temporary = Join-Path $IndexRoot ('.manifest-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $bytes)
        [IO.File]::Move($temporary, (Join-Path $IndexRoot 'manifest.json'), $true)
    }
    finally {
        if (Test-Path -LiteralPath $temporary) { [IO.File]::Delete($temporary) }
    }
}
function Invoke-ProjectIndexPublisher {
    param([string]$Corpus, [string]$IndexRoot, [string]$SourceId)
    $arguments = [ordered]@{
        CorpusRoot = $Corpus; IndexRoot = $IndexRoot; SourceId = $SourceId
        SourceKind = 'workspace'; Scope = 'project'; Generation = 1
        GeneratedAt = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    }
    $indexPath = Join-Path $IndexRoot 'index.json'
    if (Test-Path -LiteralPath $indexPath) {
        # JsonNode keeps generatedAt as its exact text, not a parsed date.
        $old = [Text.Json.Nodes.JsonNode]::Parse([IO.File]::ReadAllText($indexPath))
        $arguments.Generation = [int]($old['generation'].GetValue[long]() + 1)
        $previous = $old['generatedAt'].GetValue[string]()
        if ($arguments.GeneratedAt -clt $previous) { $arguments.GeneratedAt = $previous }
    }
    $script = Join-Path $PSScriptRoot 'New-SquadLearningIndex.ps1'
    $preview = & $script @arguments | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview') {
        return [pscustomobject]@{ status = 'refused'
            reasonCode = $(if ($preview -and $preview.PSObject.Properties['reasonCode']) { [string]$preview.reasonCode } else { 'index-invalid' }) }
    }
    $written = & $script @arguments -Write -Confirmed -ExpectedDigest $preview.digest `
        -ExpectedBytes ([string]$preview.utf8Bytes) | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $written.status -cne 'written-local') {
        return [pscustomobject]@{ status = 'refused'
            reasonCode = $(if ($written -and $written.PSObject.Properties['reasonCode']) { [string]$written.reasonCode } else { 'index-invalid' }) }
    }
    [pscustomobject]@{ status = 'written'; reasonCode = 'ok'; digest = $preview.digest
        entries = $written.entries; generation = $written.generation }
}

try {
    $root = [IO.Path]::GetFullPath($SquadRoot).TrimEnd('\', '/')
    $match = [regex]::Match($root.Replace('\', '/'), '(?i)^(?<repo>.+?)/\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?$')
    if ($root -match '^(?:\\\\|//)' -or -not $match.Success -or -not (Test-Path -LiteralPath $root -PathType Container)) {
        Deny-ProjectIndex 'index-path'
    }
    $module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
    $null = & $module { param($path) Assert-LearningUnlinked $path } $root
    $corpus = Join-Path ([IO.Path]::GetFullPath($match.Groups['repo'].Value)) '.github/squad-learnings'
    $indexRoot = Join-Path $root 'learnings/project-index'
    if (-not (Test-Path -LiteralPath $corpus -PathType Container)) {
        [ordered]@{ status = 'absent'; reasonCode = 'ok'; entries = 0 } | ConvertTo-Json -Compress
        exit 0
    }
    $null = & $module { param($path) Assert-LearningUnlinked $path } $corpus
    $listing = & $module { param($path) Get-LearningProjectListingDigest $path } $corpus
    if ($null -eq $listing) { Deny-ProjectIndex 'index-capacity' }
    $indexPath = Join-Path $indexRoot 'index.json'
    $current = (Test-Path -LiteralPath $indexPath -PathType Leaf) -and
        (& $module { param($dir, $entries, $index) Test-LearningProjectManifest $dir $entries $index } `
            $indexRoot $listing.Digest (Get-FileDigest $indexPath))
    if ($listing.Entries -eq 0 -and -not (Test-Path -LiteralPath $indexPath)) { $current = $true }
    if ($current -or $Check) {
        [ordered]@{ status = $(if ($current) { 'current' } else { 'stale' })
            reasonCode = $(if ($current) { 'ok' } else { 'project-index-stale' }); entries = $listing.Entries } |
            ConvertTo-Json -Compress
        exit 0
    }
    # Same per-root lock as the handoff, verdict and review writers.
    $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes($root.ToLowerInvariant()))).Substring(0, 16)
    $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"
    $lock = $null
    for ($attempt = 0; $attempt -lt 50 -and -not $lock -and -not $LockHeld; $attempt++) {
        try { $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
        catch [IO.IOException] { Start-Sleep -Milliseconds 100 }
    }
    if (-not $lock -and -not $LockHeld) { Deny-ProjectIndex 'index-unavailable' }
    try {
        if (-not (Test-Path -LiteralPath $indexRoot)) { [void][IO.Directory]::CreateDirectory($indexRoot) }
        $null = & $module { param($path) Assert-LearningUnlinked $path } $indexRoot
        if ($listing.Entries -eq 0) {
            # Every entry was removed: drop the derived copy instead of indexing nothing.
            Remove-DerivedIndex $indexRoot
            [ordered]@{ status = 'rebuilt'; reasonCode = 'ok'; entries = 0 } | ConvertTo-Json -Compress
            exit 0
        }
        # One stable source ID for the tracked folder in every clone and member root.
        $sourceId = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                $utf8.GetBytes('hve-squad-project-learnings|.github/squad-learnings'))).Substring(0, 32).ToLowerInvariant()
        $result = $null
        try { $result = Invoke-ProjectIndexPublisher $corpus $indexRoot $sourceId }
        catch { $result = [pscustomobject]@{ status = 'refused'; reasonCode = 'index-invalid' } }
        # The derived copy is disposable: a prior generation that no longer
        # validates, or that a reviewed removal of a superseder contradicts, is
        # replaced by a fresh generation of the tracked folder.
        if ($result.status -cne 'written' -and $result.reasonCode -cin @('index-invalid', 'index-generation', 'index-source', 'index-supersession') -and
            (Test-Path -LiteralPath $indexPath)) {
            Remove-DerivedIndex $indexRoot
            $result = Invoke-ProjectIndexPublisher $corpus $indexRoot $sourceId
        }
        if ($result.status -cne 'written') { Deny-ProjectIndex $result.reasonCode }
        # Record the listing only if it did not change while the index was built;
        # otherwise the brief keeps reporting stale and the next rebuild catches up.
        $after = & $module { param($path) Get-LearningProjectListingDigest $path } $corpus
        if ($null -eq $after -or $after.Digest -cne $listing.Digest) {
            [ordered]@{ status = 'stale'; reasonCode = 'project-index-changed'; entries = $result.entries } |
                ConvertTo-Json -Compress
            exit 2
        }
        Write-Manifest $indexRoot $listing.Digest $result.digest
        [ordered]@{ status = 'rebuilt'; reasonCode = 'ok'; entries = $result.entries; generation = $result.generation } |
            ConvertTo-Json -Compress
        exit 0
    }
    finally { if ($lock) { $lock.Dispose() } }
}
catch {
    # Never echo exception text: entry names and paths stay local.
    $code = $_.Exception.Message
    if ($code -cin @('Linked learning path.', 'Linked learning ancestor.', 'Unconfined learning path.', 'Missing learning path.')) {
        $code = 'index-path'
    }
    if ($code -cnotin @('index-path', 'index-capacity', 'index-date', 'index-source', 'index-generation',
            'index-collision', 'index-supersession', 'index-legacy', 'index-unsafe', 'index-confirmation',
            'index-unavailable', 'index-invalid')) { $code = 'index-invalid' }
    [ordered]@{ status = 'refused'; reasonCode = $code } | ConvertTo-Json -Compress
    exit 2
}
