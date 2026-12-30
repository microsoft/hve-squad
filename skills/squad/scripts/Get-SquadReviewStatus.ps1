#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Reports whether a Squad Implementation Review is still fresh.
.DESCRIPTION
    AI cost: none. Read-only. Applies the same freshness rules as HVE Squad Studio and writes one JSON
    line. Exit codes: 0 fresh, 2 stale, 3 unknown, 1 error. Requires Node.js.
.PARAMETER RepoRoot
    Repository root.
.PARAMETER SquadRoot
    Squad or member root that holds reviews/. Defaults to the record's root, else .copilot-tracking/squad.
.PARAMETER RecordPath
    review-record.json to check. Defaults to the newest review under the squad root.
.PARAMETER HeadSha
    Head commit to compare instead of the checked-out HEAD, for example a pull request head in CI.
.EXAMPLE
    ./Get-SquadReviewStatus.ps1 -RepoRoot . -HeadSha origin/feature
#>
[CmdletBinding()]
param(
    [string]$RepoRoot = '.',
    [string]$SquadRoot = '',
    [string]$RecordPath = '',
    [string]$HeadSha = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$node = Get-Command -Name node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $node) { throw 'Node.js is required to compute review freshness.' }
$cli = Join-Path (Split-Path -Parent $PSScriptRoot) 'extensions/hve-squad-studio/lib/review-status.mjs'
$arguments = @($cli, '--repo', (Resolve-Path -LiteralPath $RepoRoot).ProviderPath)
if ($SquadRoot) { $arguments += '--root', $SquadRoot }
if ($RecordPath) { $arguments += '--record', $RecordPath }
if ($HeadSha) { $arguments += '--head', $HeadSha }
& $node.Source @arguments
exit $LASTEXITCODE
