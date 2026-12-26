#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Copies the optional tenant learnings plugin/APM scaffold into an existing local directory.
.DESCRIPTION
    AI cost: none. This is a local file copy, not part of ordinary Squad Init or
    install. It does not create a repository, run git/APM, contact a provider,
    choose storage, create settings, or register an MCP server. Existing files
    with identical bytes are left untouched; differing files fail preflight
    before any scaffold file is written. Unrelated user files remain untouched.
.PARAMETER DestinationRoot
    Existing, absolute local directory. Linked/reparse-point path components
    (including the destination and generated subdirectories) are refused.
.EXAMPLE
    ./Initialize-SquadLearningsRepo.ps1 -DestinationRoot C:\work\tenant-learnings
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Explicit allowlist (destination = packaged template, '' = empty file): no
# traversal, wildcard expansion, source enumeration or user-controlled template
# path. Templates are flat so installed paths stay short on Windows.
$skill = 'squad-src/.github/skills/squad-learnings-tenant'
$files = [ordered]@{
    'README.md'                         = 'README.md'
    'LICENSE.TXT'                       = 'LICENSE.TXT'
    'plugin.json'                       = 'plugin.json'
    '.github/plugin/plugin.json'        = 'plugin.json'
    '.github/plugin/marketplace.json'   = 'marketplace.json'
    'apm.yml'                           = 'apm.yml'
    "$skill/SKILL.md"                   = 'SKILL.template.md'
    "$skill/tenant-learnings.md"        = 'tenant-learnings.md'
    "$skill/learnings/entries/.gitkeep" = ''
}

function Assert-UnlinkedPath {
    param([Parameter(Mandatory)][string]$Path)

    $current = [IO.Path]::GetPathRoot($Path)
    foreach ($segment in $Path.Substring($current.Length).Split(
            [char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar),
            [StringSplitOptions]::RemoveEmptyEntries)) {
        $current = Join-Path $current $segment
        $item = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Linked path component refused: $current"
        }
    }
}

function Join-ConfinedPath {
    param([string]$Root, [string]$Relative)

    if ($Relative -notmatch '^[a-zA-Z0-9._/-]+$' -or
        @($Relative.Split('/') | Where-Object { $_ -in @('', '.', '..') }).Count -gt 0) {
        throw "Unsafe scaffold path: $Relative"
    }
    $path = [IO.Path]::GetFullPath((Join-Path $Root $Relative))
    $inside = [IO.Path]::GetRelativePath($Root, $path)
    if ($inside -eq '..' -or $inside.StartsWith("..$([IO.Path]::DirectorySeparatorChar)") -or
        [IO.Path]::IsPathRooted($inside)) {
        throw "Scaffold path escapes its root: $Relative"
    }
    Assert-UnlinkedPath -Path $path
    return $path
}

function Test-IsInsideRoot {
    param([string]$Root, [string]$Path)

    $relative = [IO.Path]::GetRelativePath($Root, $Path)
    if ($relative -eq '.') { return $true }
    return (-not [IO.Path]::IsPathRooted($relative) -and
        $relative -ne '..' -and
        -not $relative.StartsWith("..$([IO.Path]::DirectorySeparatorChar)"))
}

if (-not [IO.Path]::IsPathFullyQualified($DestinationRoot) -or
    $DestinationRoot.StartsWith('\\') -or $DestinationRoot.StartsWith('//')) {
    throw 'DestinationRoot must be an existing absolute local directory (not UNC).'
}
$destination = [IO.Path]::GetFullPath($DestinationRoot)
if (-not (Test-Path -LiteralPath $destination -PathType Container)) {
    throw 'DestinationRoot must already exist as a directory.'
}
if ($IsWindows) {
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($destination))
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) {
        throw 'DestinationRoot must be on a local fixed drive.'
    }
}
Assert-UnlinkedPath -Path $destination

$templateRoot = [IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot '../templates/tenant-squad-learnings'))
Assert-UnlinkedPath -Path $templateRoot
if (Test-IsInsideRoot -Root $templateRoot -Path $destination) {
    throw 'DestinationRoot cannot be inside the packaged scaffold template.'
}
if (Test-IsInsideRoot -Root $destination -Path $templateRoot) {
    throw 'DestinationRoot cannot contain the packaged scaffold template.'
}

# Preflight every expected path, including intermediate directories, before
# creating anything. Retain the source bytes for this invocation so an edited
# package cannot change halfway through the copy.
$pending = [Collections.Generic.List[object]]::new()
$unchanged = [Collections.Generic.List[string]]::new()
foreach ($relative in $files.Keys) {
    $target = Join-ConfinedPath -Root $destination -Relative $relative
    $bytes = [byte[]]@()
    if ($files[$relative]) {
        $source = Join-ConfinedPath -Root $templateRoot -Relative $files[$relative]
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "Packaged scaffold is missing: $($files[$relative])"
        }
        $bytes = [IO.File]::ReadAllBytes($source)
    }
    $parent = [IO.Path]::GetDirectoryName($target)
    while ($parent -ne $destination) {
        if (Test-Path -LiteralPath $parent -PathType Leaf) {
            throw "Scaffold directory conflicts with existing file: $relative"
        }
        $parent = [IO.Path]::GetDirectoryName($parent)
    }
    if (Test-Path -LiteralPath $target) {
        if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
            throw "Scaffold file conflicts with existing directory: $relative"
        }
        $existing = [IO.File]::ReadAllBytes($target)
        if (-not [Linq.Enumerable]::SequenceEqual($existing, $bytes)) {
            throw "Scaffold file conflicts with existing user file: $relative"
        }
        $unchanged.Add($relative)
    }
    else {
        $pending.Add([pscustomobject]@{ Relative = $relative; Path = $target; Bytes = $bytes })
    }
}

$created = [Collections.Generic.List[string]]::new()
foreach ($file in $pending) {
    # Re-check all components before and after creating a parent: never follow
    # a newly introduced symlink/junction or replace an existing file.
    Assert-UnlinkedPath -Path $file.Path
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file.Path))
    Assert-UnlinkedPath -Path $file.Path
    $stream = [IO.FileStream]::new($file.Path, [IO.FileMode]::CreateNew,
        [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($file.Bytes, 0, $file.Bytes.Length) }
    finally { $stream.Dispose() }
    $created.Add($file.Relative)
}

[pscustomobject]@{
    status      = 'completed'
    destination = $destination
    created     = @($created)
    unchanged   = @($unchanged)
} | ConvertTo-Json -Depth 4 -Compress
