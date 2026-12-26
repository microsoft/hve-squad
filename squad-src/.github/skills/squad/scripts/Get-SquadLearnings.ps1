#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Reads team learnings: the most relevant ones within a size budget, or one by id, or a search.
.EXAMPLE
    ./Get-SquadLearnings.ps1 -Role developer -Task 'add file upload'
.EXAMPLE
    ./Get-SquadLearnings.ps1 -Id check-upload-size-3f9a1c
#>
[CmdletBinding()]
param(
    [string]$RepoRoot,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [string]$Role,
    [string]$Task,
    [string]$Search,
    [string]$Id,
    [ValidateRange(512, 20480)][int]$MaxBytes = 4096,
    [switch]$Refresh,
    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force
$context = Get-SquadLearningContext -SquadRoot $SquadRoot -RepoRoot $RepoRoot

if ($Id -or $Search) {
    $data = Get-SquadLessons -Context $context -Refresh:$Refresh
    if ($Id) {
        $lesson = @($data.Lessons | Where-Object { $_.Id -ieq $Id })
        if (-not $lesson.Count) { [Console]::Error.WriteLine("No lesson with id '$Id'."); exit 1 }
        if ($AsJson) { $lesson[0] | ConvertTo-Json -Depth 3; exit 0 }
        $lesson = $lesson[0]
        @("$($lesson.Title) [$($lesson.Source)] ($($lesson.Id))", "When: $($lesson.When)", "Do: $($lesson.Do)",
            $(if ($lesson.Why) { "Why: $($lesson.Why)" }), 'Advice only: the request, policy and gates win.') | Where-Object { $_ }
        exit 0
    }
    $words = @($Search.ToLowerInvariant() -split '[^\p{L}\p{Nd}]+' | Where-Object { $_ })
    $found = @(Select-SquadLessons -Lessons $data.Lessons -Role $Role -Task $Search | Where-Object {
            $text = "$($_.Title) $($_.When) $($_.Do) $($_.Why) $($_.Tags -join ' ')".ToLowerInvariant()
            @($words | Where-Object { $text.Contains($_) }).Count -gt 0
        })
    if ($AsJson) { ConvertTo-Json -InputObject @($found | Select-Object -First 50 Id, Title, Source) -Depth 3; exit 0 }
    if (-not $found.Count) { "No lesson matches '$Search'."; exit 0 }
    $found | Select-Object -First 25 | ForEach-Object { "- $($_.Id): $($_.Title) [$($_.Source)]" }
    if ($found.Count -gt 25) { "- plus $($found.Count - 25) more; narrow the search." }
    exit 0
}

$result = Get-SquadLearningBlock -Context $context -Role $Role -Task $Task -MaxBytes $MaxBytes -Refresh:$Refresh
if ($AsJson) { $result | ConvertTo-Json -Depth 3 } else { $result.block }
exit 0
