# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

# One list of private learning paths (contracts/private-learning-paths.v1.json)
# for every consumer: the commit guard, the Watch handoff and portable
# export/import. .gitignore carries the matching ignore rules; a Tier 0 test
# keeps the two aligned. A missing or malformed list fails closed.
$script:PrivateLearningEntries = $null

function Get-SquadPrivateLearningPathEntry {
    [CmdletBinding()]
    [OutputType([object[]])]
    param()
    if ($null -ne $script:PrivateLearningEntries) { return $script:PrivateLearningEntries }
    $path = Join-Path (Split-Path -Parent $PSScriptRoot) 'contracts/private-learning-paths.v1.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'private-learning-paths-unavailable' }
    $document = [IO.File]::ReadAllText($path) | ConvertFrom-Json -Depth 8
    if ([string]$document.schemaVersion -cne '1.0' -or [string]$document.root -cne '.copilot-tracking') {
        throw 'private-learning-paths-invalid'
    }
    $entries = @(foreach ($entry in @($document.entries)) {
            $kind = [string]$entry.kind
            $glob = [string]$entry.glob
            $regex = [string]$entry.regex
            if ($kind -cnotin @('file', 'directory') -or $glob -notmatch '^[A-Za-z0-9._*/-]+$' -or
                $glob -match '(?:^|/)\.\.(?:/|$)' -or -not $regex) {
                throw 'private-learning-paths-invalid'
            }
            if ($kind -ceq 'directory' -and $glob -notmatch '^[A-Za-z0-9._-]+/\*\*$') { throw 'private-learning-paths-invalid' }
            [pscustomobject]@{ Id = [string]$entry.id; Kind = $kind; Glob = $glob; Regex = $regex; Example = [string]$entry.example }
        })
    if ($entries.Count -eq 0) { throw 'private-learning-paths-invalid' }
    $script:PrivateLearningEntries = $entries
    $entries
}

function Get-SquadPrivateLearningPattern {
    <#
    .SYNOPSIS
        Returns the case-insensitive regex for private learning paths.
    .PARAMETER Anchor
        Tracking: a repository-relative path below .copilot-tracking (commit
        guard and Watch). Bundle: a portable export/import path, plan or archive
        entry; file names match at any depth (as before) and directories only
        below a .copilot-tracking segment, so a package folder named
        evidence or learnings elsewhere stays exportable.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([ValidateSet('Tracking', 'Bundle')][string]$Anchor = 'Tracking')
    $entries = @(Get-SquadPrivateLearningPathEntry)
    $all = ($entries | ForEach-Object { $_.Regex }) -join '|'
    if ($Anchor -ceq 'Tracking') { return "(?i)^\.copilot-tracking/(?:.+/)?(?:$all)$" }
    $files = ($entries | Where-Object Kind -ceq 'file' | ForEach-Object { $_.Regex }) -join '|'
    $directories = ($entries | Where-Object Kind -ceq 'directory' | ForEach-Object { $_.Regex }) -join '|'
    "(?i)(?:(?:^|/)(?:$files)|(?:^|/)\.copilot-tracking/(?:.+/)?(?:$directories))$"
}

function Test-SquadPrivateLearningPath {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()][AllowNull()][string]$Path,
        [ValidateSet('Tracking', 'Bundle')][string]$Anchor = 'Tracking'
    )
    if ([string]::IsNullOrEmpty($Path)) { return $false }
    ($Path -replace '\\', '/') -match (Get-SquadPrivateLearningPattern -Anchor $Anchor)
}

function Get-SquadPrivateLearningPathspec {
    <#
    .SYNOPSIS
        Git pathspecs matching every private learning path below .copilot-tracking.
        A pathspec also catches quoted (non-ASCII) names and is a no-op on no match.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    @(Get-SquadPrivateLearningPathEntry | ForEach-Object { ":(glob,icase).copilot-tracking/**/$($_.Glob)" })
}

Export-ModuleMember -Function Get-SquadPrivateLearningPathEntry, Get-SquadPrivateLearningPattern,
    Test-SquadPrivateLearningPath, Get-SquadPrivateLearningPathspec
