#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    End-of-run review: lists the facts noted during the run, the possible
    destinations and a suggestion for each, and what to do next. Writes nothing.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot,
    [string]$SquadRoot = '.copilot-tracking/squad'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force
$context = Get-SquadLearningContext -SquadRoot $SquadRoot -RepoRoot $RepoRoot
Get-SquadLearningReview -Context $context | ConvertTo-Json -Depth 6
exit 0
