#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Packages one validated portable Squad export plan as a deterministic ZIP.
.DESCRIPTION
    AI cost: none. Revalidates the exact export plan and every source file, refuses
    stale, linked, oversized, or secret-like material, and creates one new archive.
    No source is executed. Use -Confirmed after reviewing the plan.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PlanPath,
    [Parameter(Mandatory)][string]$ExpectedPlanSha256,
    [Parameter(Mandatory)][string]$DestinationPath,
    [string]$RepoRoot = (Get-Location).ProviderPath,
    [switch]$Confirmed
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadPortability.psm1') -Force

if (-not $Confirmed) { throw 'Export requires explicit -Confirmed approval after the read-only plan review.' }

function Write-ZipEntry {
    param(
        [Parameter(Mandatory)][IO.Compression.ZipArchive]$Archive,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][byte[]]$Bytes
    )
    $entry = $Archive.CreateEntry($Path, [IO.Compression.CompressionLevel]::Optimal)
    $entry.LastWriteTime = [DateTimeOffset]::new(1980, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
    $entry.ExternalAttributes = 0x81A40000
    $stream = $entry.Open()
    try { $stream.Write($Bytes, 0, $Bytes.Length) }
    finally { $stream.Dispose() }
}

try {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (($PlanPath -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$') {
        throw 'Portable export excludes private learning state.'
    }
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    $PlanPath = [IO.Path]::GetFullPath($PlanPath)
    Assert-SquadPortableNoReparseChain -Path $PlanPath
    $expected = $ExpectedPlanSha256.Trim().ToLowerInvariant()
    if ($expected -cnotmatch '^[0-9a-f]{64}$') { throw 'ExpectedPlanSha256 is invalid.' }
    $actual = (Get-FileHash -LiteralPath $PlanPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -cne $expected) { throw 'Export plan changed after review; rerun the planner.' }
    $plan = [IO.File]::ReadAllBytes($PlanPath) | ForEach-Object { $_ }
    $planObject = ConvertFrom-SquadPortableJson -Bytes $plan -Label 'export plan'
    Assert-SquadPortableFieldSet -Object $planObject -Required @(
        'schemaVersion', 'status', 'repoRoot', 'manifest', 'files', 'omitted'
    )
    if ([int]$planObject.schemaVersion -ne 1 -or [string]$planObject.status -cne 'preview') {
        throw 'Export plan schema or status is unsupported.'
    }
    $plannedRepository = (Resolve-Path -LiteralPath ([string]$planObject.repoRoot)).ProviderPath
    if ($plannedRepository -cne $RepoRoot) {
        throw 'Export plan belongs to another repository.'
    }
    $null = Assert-SquadPortableManifest -Manifest $planObject.manifest
    if ($planObject.files -isnot [array]) { throw 'Export plan files must be an array.' }
    $DestinationPath = [IO.Path]::GetFullPath($DestinationPath)
    if ([IO.Path]::GetExtension($DestinationPath) -cne '.zip') { throw 'DestinationPath must end in .zip.' }
    if (Test-Path -LiteralPath $DestinationPath) { throw 'Export destination already exists.' }
    $parent = Split-Path -Parent $DestinationPath
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw 'Export destination parent must already exist.' }
    Assert-SquadPortableNoReparseChain -Path $parent
    $temporary = Join-Path $parent ('.squad-export-' + [guid]::NewGuid().ToString('N') + '.zip')
    $manifestBytes = ConvertTo-SquadPortableJsonByteArray -Value $planObject.manifest
    $manifestSecrets = @(Test-SquadPortableSecretContent -Bytes $manifestBytes -Path 'squad-bundle.json')
    if ($manifestSecrets.Count) { throw "Export blocked by probable secret material: $($manifestSecrets -join ', ')" }
    $entries = [Collections.Generic.List[object]]::new()
    foreach ($file in @($planObject.files | Sort-Object { [string]$_['path'] })) {
        Assert-SquadPortableFieldSet -Object $file -Required @(
            'path', 'absolutePath', 'bytes', 'sha256', 'classification', 'destinationRole', 'inclusionReason'
        )
        $path = [string]$file.path
        if (($path -replace '\\', '/') -match '(?i)(?:^|/)learning-candidates\.json$') {
            throw 'Portable export excludes local learning candidates.'
        }
        if (@(@($path, [string]$file.absolutePath) | Where-Object {
            ($_ -replace '\\', '/') -match '(?i)(?:^|/)(?:(?:learning-candidates|learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp)$'
        }).Count -gt 0) {
            throw 'Portable export excludes private learning state.'
        }
        $null = Assert-SquadPortablePath -Path $path
        $source = [IO.Path]::GetFullPath([string]$file.absolutePath)
        $relative = ([IO.Path]::GetRelativePath($RepoRoot, $source) -replace '\\', '/')
        if ($relative -cne $path) { throw "Export plan source path mismatch: $path" }
        Assert-SquadPortableNoReparseChain -Path $source
        $bytes = [IO.File]::ReadAllBytes($source)
        if ($bytes.LongLength -ne [long]$file.bytes -or
            (Get-SquadPortableSha256 -Bytes $bytes) -cne [string]$file.sha256) {
            throw "Export source changed after review: $path"
        }
        $secrets = @(Test-SquadPortableSecretContent -Bytes $bytes -Path $path)
        if ($secrets.Count) { throw "Export blocked by probable secret material: $($secrets -join ', ')" }
        $entries.Add([pscustomobject]@{ path = $path; bytes = $bytes })
    }
    try {
        $stream = [IO.FileStream]::new($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $false)
            try {
                Write-ZipEntry -Archive $archive -Path 'squad-bundle.json' -Bytes $manifestBytes
                foreach ($entry in @($entries | Sort-Object path)) {
                    Write-ZipEntry -Archive $archive -Path $entry.path -Bytes $entry.bytes
                }
            }
            finally { $archive.Dispose() }
        }
        finally { $stream.Dispose() }
        $validated = Read-SquadPortableBundle -BundlePath $temporary
        [IO.File]::Move($temporary, $DestinationPath)
        $temporary = $null
        [ordered]@{
            status = 'exported'
            destinationPath = $DestinationPath
            exportId = $validated.manifest.exportId
            archiveSha256 = (Get-FileHash -LiteralPath $DestinationPath -Algorithm SHA256).Hash.ToLowerInvariant()
            archiveBytes = (Get-Item -LiteralPath $DestinationPath -Force).Length
            inventoryCount = $validated.inventoryCount
            totalBytes = $validated.totalBytes
        } | ConvertTo-Json -Depth 8 -Compress
        exit 0
    }
    finally {
        if ($temporary -and (Test-Path -LiteralPath $temporary)) { Remove-Item -LiteralPath $temporary -Force }
    }
}
catch {
    [Console]::Error.WriteLine("Export-SquadBundle: $($_.Exception.Message)")
    exit 1
}
