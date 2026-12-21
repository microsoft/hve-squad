#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
param([string]$RepoRoot = (Get-Location).Path)
$ErrorActionPreference = 'Stop'
try {
    # Check the whole index, not only staged changes. CI sees a committed file
    # in the checkout index even when no path is staged in its working tree.
    $paths = & git -C $RepoRoot ls-files --cached --full-name -z
    if ($LASTEXITCODE -ne 0) { throw 'git-index-unavailable' }
    foreach ($path in ($paths -split "`0")) {
        if (($path -replace '\\', '/') -match '(?i)^\.copilot-tracking/(?:.+/)?(?:(?:learning-candidates|learning-review|learning-approval|learning-claim|pending-approval|pending-claim)\.json|\.learning-review-[0-9a-f]{32}\.tmp|\.learning-candidates\.[0-9a-f]{32}\.tmp|evidence/.+)$') {
            [Console]::Error.WriteLine('Private learning state may not be committed.')
            exit 2
        }
    }
    'learning-candidate-commit-guard: PASS'
}
catch {
    [Console]::Error.WriteLine('learning-candidate-commit-guard: unable to inspect staged paths.')
    exit 2
}
