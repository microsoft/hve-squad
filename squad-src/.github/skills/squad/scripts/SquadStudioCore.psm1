# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

# Composes the pinned hve-core canvases into HVE Squad Studio, which registers them next to
# its own canvas. Upstream code is copied unchanged except for each entry's SDK import, and
# every file is verified against extensions/hve-squad-studio/hve-core.lock.json.

Set-StrictMode -Version Latest

$script:SdkImport = "from '@github/copilot-sdk/extension';"
$script:ShimImport = "from '../../../lib/core-canvas-sdk.mjs';"
$script:SourceRoot = 'plugins/base/'
$script:TargetRoot = 'hve-core/'

function ConvertTo-SquadLfBytes {
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)

    $text = [Text.Encoding]::UTF8.GetString($Bytes)
    return , [Text.Encoding]::UTF8.GetBytes($text.Replace("`r`n", "`n"))
}

function Get-SquadCoreCanvasHash {
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)

    $hash = [Security.Cryptography.SHA256]::HashData([byte[]](ConvertTo-SquadLfBytes -Bytes $Bytes))
    return [Convert]::ToHexString($hash).ToLowerInvariant()
}

function ConvertFrom-SquadCoreCanvasLock {
    <#
    .SYNOPSIS
        Parses and validates a core canvas lock document.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Json)

    $lock = ConvertFrom-Json -InputObject $Json -AsHashtable
    if ($lock['schemaVersion'] -ne 1) { throw "Unsupported core canvas lock schemaVersion '$($lock['schemaVersion'])'." }
    if ($lock['repository'] -cne 'microsoft/hve-core') { throw "Core canvas lock targets '$($lock['repository'])', not microsoft/hve-core." }
    if ($lock['commit'] -cnotmatch '^[0-9a-f]{40}$') { throw 'Core canvas lock needs a full commit SHA.' }
    if (-not $lock['files']) { throw 'Core canvas lock lists no files.' }
    foreach ($file in $lock['files']) {
        # The upstream license travels with the composed copy.
        $isLicense = $file['source'] -ceq 'LICENSE' -and $file['target'] -ceq "$($script:TargetRoot)LICENSE"
        foreach ($pair in @(@($file['source'], $script:SourceRoot), @($file['target'], $script:TargetRoot))) {
            $path, $root = $pair
            if ($isLicense) { continue }
            if ($path -isnot [string] -or -not $path.StartsWith($root, [StringComparison]::Ordinal) -or $path -match '(\\|:|(^|/)\.\.?(/|$))') {
                throw "Core canvas lock has an invalid path: '$path'."
            }
        }
        if ($file['sha256'] -cnotmatch '^[0-9a-f]{64}$') { throw "Core canvas lock has no SHA-256 for '$($file['source'])'." }
    }
    return $lock
}

function Get-SquadCoreCanvasFiles {
    <#
    .SYNOPSIS
        Lists the upstream files a set of canvas extensions needs, with their Studio targets.
    .DESCRIPTION
        Takes every runtime file of each extension plus the relative imports that leave its
        folder (the Code Review canvas reads its skill's scripts). Targets mirror
        plugins/base/ under hve-core/, so those imports keep resolving.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$HveCoreRoot,
        [Parameter(Mandatory)][string[]]$Extensions
    )

    $root = (Resolve-Path -LiteralPath $HveCoreRoot).ProviderPath
    $targets = [Collections.Generic.SortedDictionary[string, string]]::new([StringComparer]::Ordinal)
    $queue = [Collections.Generic.Queue[string]]::new()

    foreach ($extension in $Extensions) {
        if ($extension -cnotmatch '^plugins/base/extensions/([A-Za-z0-9-]+)$') { throw "Unsupported canvas extension path: '$extension'." }
        $name = $Matches[1]
        $folder = Join-Path $root $extension
        if (-not (Test-Path -LiteralPath (Join-Path $folder 'extension.mjs') -PathType Leaf)) {
            throw "Canvas extension '$extension' has no extension.mjs."
        }
        foreach ($item in Get-ChildItem -LiteralPath $folder -Recurse -File -Force) {
            $source = [IO.Path]::GetRelativePath($root, $item.FullName).Replace('\', '/')
            $inner = $source.Substring($extension.Length + 1)
            if ($inner -match '(^|/)(tests?|node_modules)/' -or $inner -match '(\.test\.mjs|\.md)$') { continue }
            $targets[$source] = if ($inner -ceq 'extension.mjs') {
                "$($script:TargetRoot)extensions/$name/canvas.mjs"
            }
            else { $script:TargetRoot + $source.Substring($script:SourceRoot.Length) }
            if ($source -cmatch '\.mjs$') { $queue.Enqueue($source) }
        }
    }

    while ($queue.Count -gt 0) {
        $source = $queue.Dequeue()
        $text = [IO.File]::ReadAllText((Join-Path $root $source))
        foreach ($match in [regex]::Matches($text, '(?m)(?:^\s*(?:import|export)\b[^''"\n]*|\}\s*from\s+|\bimport\s*\(\s*)[''"](\.{1,2}/[^''"]+)[''"]')) {
            $full = [IO.Path]::GetFullPath((Join-Path (Split-Path (Join-Path $root $source) -Parent) $match.Groups[1].Value))
            $resolved = [IO.Path]::GetRelativePath($root, $full).Replace('\', '/')
            if ($targets.ContainsKey($resolved)) { continue }
            if (-not $resolved.StartsWith($script:SourceRoot, [StringComparison]::Ordinal) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
                throw "'$source' imports '$($match.Groups[1].Value)', which Studio cannot compose."
            }
            $targets[$resolved] = $script:TargetRoot + $resolved.Substring($script:SourceRoot.Length)
            if ($resolved -cmatch '\.mjs$') { $queue.Enqueue($resolved) }
        }
    }

    if (Test-Path -LiteralPath (Join-Path $root 'LICENSE') -PathType Leaf) { $targets['LICENSE'] = "$($script:TargetRoot)LICENSE" }

    foreach ($source in $targets.Keys) {
        [pscustomobject]@{ source = $source; target = $targets[$source] }
    }
}

function New-SquadCoreCanvasLock {
    <#
    .SYNOPSIS
        Builds the lock document for one hve-core commit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$HveCoreRoot,
        [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$Commit,
        [Parameter(Mandatory)][string[]]$Extensions
    )

    $HveCoreRoot = (Resolve-Path -LiteralPath $HveCoreRoot).ProviderPath
    $files = @(foreach ($file in Get-SquadCoreCanvasFiles -HveCoreRoot $HveCoreRoot -Extensions $Extensions) {
            [ordered]@{
                source = $file.source
                target = $file.target
                sha256 = Get-SquadCoreCanvasHash -Bytes ([IO.File]::ReadAllBytes((Join-Path $HveCoreRoot $file.source)))
            }
        })
    return [ordered]@{
        '$comment'    = 'Generated by scripts/Update-HveCoreCanvasLock.ps1. The plugin build and Install-SquadStudioExtension.ps1 compose these hve-core canvas files into HVE Squad Studio.'
        schemaVersion = 1
        repository    = 'microsoft/hve-core'
        commit        = $Commit
        files         = $files
    }
}

function Get-SquadCoreCanvasContent {
    <#
    .SYNOPSIS
        Reads, verifies and adapts every locked file, returning target path to bytes.
    .PARAMETER ReadSource
        Returns the bytes of one upstream repository path.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Lock,
        [Parameter(Mandatory)][scriptblock]$ReadSource
    )

    $content = [ordered]@{}
    foreach ($file in $Lock['files']) {
        [byte[]]$bytes = & $ReadSource $file['source']
        $bytes = ConvertTo-SquadLfBytes -Bytes $bytes
        if ((Get-SquadCoreCanvasHash -Bytes $bytes) -cne $file['sha256']) {
            throw "hve-core file '$($file['source'])' does not match the core canvas lock."
        }
        if ($file['target'].EndsWith('/canvas.mjs', [StringComparison]::Ordinal)) {
            $text = [Text.Encoding]::UTF8.GetString($bytes)
            if ([regex]::Matches($text, [regex]::Escape($script:SdkImport)).Count -ne 1) {
                throw "'$($file['source'])' does not import the Copilot SDK exactly once."
            }
            $bytes = [Text.Encoding]::UTF8.GetBytes($text.Replace($script:SdkImport, $script:ShimImport))
        }
        $content[$file['target']] = $bytes
    }
    return $content
}

function Test-SquadCoreCanvases {
    <#
    .SYNOPSIS
        Returns the locked targets that are missing or changed under a composed Studio folder.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Lock,
        [Parameter(Mandatory)][string]$Destination
    )

    foreach ($file in $Lock['files']) {
        $path = Join-Path $Destination $file['target']
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $file['target']; continue }
        $bytes = [IO.File]::ReadAllBytes($path)
        if ($file['target'].EndsWith('/canvas.mjs', [StringComparison]::Ordinal)) {
            $bytes = [Text.Encoding]::UTF8.GetBytes([Text.Encoding]::UTF8.GetString($bytes).Replace($script:ShimImport, $script:SdkImport))
        }
        if ((Get-SquadCoreCanvasHash -Bytes $bytes) -cne $file['sha256']) { $file['target'] }
    }
}

Export-ModuleMember -Function ConvertFrom-SquadCoreCanvasLock, Get-SquadCoreCanvasFiles, New-SquadCoreCanvasLock,
    Get-SquadCoreCanvasContent, Test-SquadCoreCanvases, Get-SquadCoreCanvasHash
