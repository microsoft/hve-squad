#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# sessionStart — informational squad-state resolution check.
# Source: squad-floor.instructions.md ("must hold before squad state even exists").
# Cannot block; sessionStart only supports additionalContext injection.
$ErrorActionPreference = 'SilentlyContinue'

function ConvertFrom-VerbatimWindowsPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if ($Path.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
        return '\\' + $Path.Substring(8)
    }
    if ($Path.StartsWith('\\?\', [System.StringComparison]::Ordinal)) {
        return $Path.Substring(4)
    }
    return $Path
}

$stdinBuffer = New-Object System.IO.MemoryStream
[Console]::OpenStandardInput().CopyTo($stdinBuffer)
# Decode the host's UTF-8 ourselves: [Console]::In would garble non-ASCII paths on Windows.
$input_raw = [System.Text.Encoding]::UTF8.GetString($stdinBuffer.ToArray()).TrimStart([char]0xFEFF)
$cwd = ''
try {
    $payload = $input_raw | ConvertFrom-Json
    if ($null -ne $payload -and $null -ne $payload.PSObject.Properties['cwd']) {
        $cwd = [string]$payload.cwd
    }
} catch {
    $cwd = ''
}
if ([string]::IsNullOrWhiteSpace($cwd)) {
    $cwdMatch = [regex]::Match($input_raw, '"cwd"\s*:\s*"([^"]+)"')
    $cwd = if ($cwdMatch.Success) { $cwdMatch.Groups[1].Value -replace '\\\\', '\' } else { '.' }
}
$cwd = ConvertFrom-VerbatimWindowsPath $cwd

$context = ''

if (Test-Path -LiteralPath (Join-Path $cwd '.copilot-tracking/squad/federation.md') -PathType Leaf) {
    $context = 'Squad state detected: federation (federation.md present). Sub-squad roots resolve under .copilot-tracking/squad/members/<name>/.'
} elseif (Test-Path -LiteralPath (Join-Path $cwd '.copilot-tracking/squad/team.md') -PathType Leaf) {
    $context = 'Squad state detected: single squad (team.md present, no federation.md).'
    $statePath = Join-Path $cwd '.copilot-tracking/squad/state.json'
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        try {
            Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json | Out-Null
        } catch {
            $context = "$context WARNING: state.json exists but does not parse as valid JSON."
        }
    } else {
        $context = "$context WARNING: team.md exists but state.json is missing."
    }
} else {
    $context = 'No squad state detected at this cwd (neither team.md nor federation.md). Init Mode would run on the first squad dispatch.'
}

$context = "$context Squad state presence alone does not claim this session or an external tool call; connection and autonomous hooks require trusted Squad agent/snapshot/lease context."

# A user-scope Studio takes precedence over the plugin's, so an older copy silently hides it.
if ($context -notmatch '^No squad state') {
    $copilotHome = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.copilot' }
    $userStudio = Join-Path $copilotHome 'extensions/hve-squad-studio'
    $shippedStudio = Join-Path $PSScriptRoot '../../skills/squad/extensions/hve-squad-studio'
    if ((Test-Path -LiteralPath (Join-Path $userStudio 'extension.mjs') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $shippedStudio 'extension.mjs') -PathType Leaf)) {
        $files = @('extension.mjs') + @(Get-ChildItem -LiteralPath (Join-Path $shippedStudio 'lib') -Filter '*.mjs' -File |
                ForEach-Object { "lib/$($_.Name)" })
        foreach ($file in $files) {
            $copy = Join-Path $userStudio $file
            if (-not (Test-Path -LiteralPath $copy -PathType Leaf) -or
                (Get-FileHash -LiteralPath $copy).Hash -ne (Get-FileHash -LiteralPath (Join-Path $shippedStudio $file)).Hash) {
                $context = "$context WARNING: the user-scope HVE Squad Studio at '$userStudio' differs from this plugin's and takes its place. Tell the user to refresh it with the squad skill's Install-SquadStudioExtension.ps1 -Scope user, or to delete that folder."
                break
            }
        }
    }
}
$out = @{ additionalContext = $context } | ConvertTo-Json -Compress
Write-Output $out
