#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Saves the lessons the user approved in the end-of-run review.
.DESCRIPTION
    Input: {"lessons":[{"facts":["f-..."],"title":"","when":"","do":"","why":"",
    "roles":[],"tags":[],"destination":"private|project|<store-id>|hve-squad|skip",
    "source":""}],"skip":["f-..."]}. -Confirmed states that the user answered.
    Unattended runs are refused. Lessons that fail stay pending for another try.
#>
[CmdletBinding(DefaultParameterSetName = 'Path')]
param(
    [string]$RepoRoot,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [Parameter(Mandatory, ParameterSetName = 'Path')][string]$InputPath,
    [Parameter(Mandatory, ParameterSetName = 'Json')][string]$InputJson,
    [switch]$Confirmed
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force
try {
    $context = Get-SquadLearningContext -SquadRoot $SquadRoot -RepoRoot $RepoRoot
    $text = if ($PSCmdlet.ParameterSetName -eq 'Path') { Get-Content -LiteralPath $InputPath -Raw } else { $InputJson }
    $request = ConvertFrom-Json -InputObject $text -AsHashtable
    if ($request -isnot [Collections.IDictionary]) { throw 'Expected an object with lessons and skip.' }
    $result = Save-SquadLearnings -Context $context -Request $request -Confirmed:$Confirmed
    $result | ConvertTo-Json -Depth 5
    exit $(if ($result.status -eq 'partial') { 2 } else { 0 })
}
catch {
    [Console]::Error.WriteLine("Save-SquadLearnings: $($_.Exception.Message)")
    exit 1
}
