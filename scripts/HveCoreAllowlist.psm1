# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.0

# Shared reader for scripts/hve-core-allowlist.json, so apm.yml generation, the plugin
# build and the pin-move delta agree on exactly which hve-core content ships.

Set-StrictMode -Version Latest

function ConvertFrom-HveCoreAllowlist {
    <#
    .SYNOPSIS
        Parses and validates an hve-core allowlist document.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$Json,
        [string]$Repository = 'microsoft/hve-core'
    )

    $raw = ConvertFrom-Json -InputObject $Json -AsHashtable
    if ($raw['schemaVersion'] -ne 1) { throw "Unsupported hve-core allowlist schemaVersion '$($raw['schemaVersion'])'." }
    if ($raw['repository'] -ne $Repository) { throw "hve-core allowlist targets '$($raw['repository'])', not '$Repository'." }

    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $kinds = @{}
    foreach ($kind in 'skills', 'agents', 'instructions', 'apmOnlyInstructions', 'extensions') {
        $values = @()
        if ($raw['include'] -and $raw['include'][$kind]) { $values = @($raw['include'][$kind]) }
        foreach ($value in $values) {
            if ($value -isnot [string] -or -not $value.Trim() -or $value -match '(^/|\\|(^|/)\.\.(/|$))') {
                throw "Allowlist include.$kind has an invalid path: '$value'."
            }
            if (-not $seen.Add($value)) { throw "Allowlist path is listed twice: '$value'." }
        }
        $kinds[$kind] = @($values)
    }
    if ($kinds['skills'].Count -eq 0) { throw 'Allowlist include.skills is empty.' }

    $exclude = @()
    if ($raw['exclude']) { $exclude = @($raw['exclude'].Keys) }
    $notSkillReferences = @()
    if ($raw['notSkillReferences']) { $notSkillReferences = @($raw['notSkillReferences'].Keys) }
    $watch = @()
    if ($raw['watch']) { $watch = @($raw['watch']) }

    return [pscustomobject]@{
        Skills              = $kinds['skills']
        Agents              = $kinds['agents']
        Instructions        = $kinds['instructions']
        ApmOnlyInstructions = $kinds['apmOnlyInstructions']
        Extensions          = $kinds['extensions']
        Exclude             = $exclude
        NotSkillReferences  = $notSkillReferences
        Watch               = $watch
    }
}

function Get-HveCoreAllowlist {
    <#
    .SYNOPSIS
        Reads the allowlist from a file.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Repository = 'microsoft/hve-core'
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "hve-core allowlist not found: $Path" }
    return ConvertFrom-HveCoreAllowlist -Json (Get-Content -LiteralPath $Path -Raw) -Repository $Repository
}

function Test-HveCoreAllowlisted {
    <#
    .SYNOPSIS
        True when an upstream file path is shipped by the allowlist.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][pscustomobject]$Allowlist,
        [Parameter(Mandatory)][string]$Path
    )

    foreach ($skill in $Allowlist.Skills) {
        if ($Path -eq $skill -or $Path.StartsWith("$skill/", [StringComparison]::Ordinal)) { return $true }
    }
    return $Path -cin (@($Allowlist.Agents) + @($Allowlist.Instructions) + @($Allowlist.ApmOnlyInstructions))
}

function Test-HveCoreExcluded {
    <#
    .SYNOPSIS
        True when the allowlist deliberately leaves an upstream path out.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][pscustomobject]$Allowlist,
        [Parameter(Mandatory)][string]$Path
    )

    foreach ($prefix in $Allowlist.Exclude) {
        if ($Path -eq $prefix -or $Path.StartsWith("$prefix/", [StringComparison]::Ordinal)) { return $true }
    }
    return $false
}

Export-ModuleMember -Function ConvertFrom-HveCoreAllowlist, Get-HveCoreAllowlist, Test-HveCoreAllowlisted, Test-HveCoreExcluded
