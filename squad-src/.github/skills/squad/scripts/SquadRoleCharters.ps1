# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# Role charters, their Skill-Mode routes, and the retired agent names they replace.
# The data lives in references/role-charters.json; this file only reads it.

function Get-SquadRoleCharterData {
    # Callers dot-source this file, so the script scope that runs this may not hold the cache yet.
    $cached = Get-Variable -Name SquadRoleCharterCache -Scope Script -ValueOnly -ErrorAction Ignore
    if ($null -ne $cached) { return $cached }
    # references/ beside an installed skill; same folder for the dispatch guard's runtime copy.
    $path = @(
        (Join-Path (Split-Path -Parent $PSScriptRoot) 'references' 'role-charters.json'),
        (Join-Path $PSScriptRoot 'role-charters.json')
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $path) { throw 'The selected Squad installation is missing role-charters.json.' }
    $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
    $charters = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $legacy = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $data['charters'].Keys) {
        $charter = $data['charters'][$name]
        $charters[$name] = $charter
        if (-not $charter.ContainsKey('legacy')) { continue }
        foreach ($old in $charter['legacy'].Keys) {
            $legacy[$old] = @{ agent = $name; skillMode = $charter['legacy'][$old] }
        }
    }
    foreach ($old in $data['legacy'].Keys) { $legacy[$old] = $data['legacy'][$old] }
    $script:SquadRoleCharterCache = [pscustomobject]@{ Charters = $charters; Legacy = $legacy }
    $script:SquadRoleCharterCache
}

function Resolve-SquadAgentName {
    # A retired agent name resolves to its replacement charter and route; any other name is unchanged.
    param([AllowEmptyString()][string]$Name, [AllowEmptyString()][string]$Role = '')
    $clean = ([string]$Name).Trim().Trim('`').Trim()
    $legacy = (Get-SquadRoleCharterData).Legacy
    if (-not $clean -or -not $legacy.ContainsKey($clean)) {
        return [pscustomobject]@{ Name = $Name; Legacy = $false; SkillMode = '' }
    }
    $entry = $legacy[$clean]
    if ($Role -and $entry.ContainsKey('byRole') -and $entry['byRole'].ContainsKey($Role)) {
        $entry = $entry['byRole'][$Role]
    }
    [pscustomobject]@{ Name = [string]$entry['agent']; Legacy = $true; SkillMode = [string]$entry['skillMode'] }
}

function ConvertTo-SquadCurrentRosterRow {
    # Returns the roster row with retired names replaced; a row without them is returned as is.
    # -KeepRetired also lists the retired names as alternates, so records written before an upgrade still match.
    param([Parameter(Mandatory)][Collections.IDictionary]$Row, [switch]$KeepRetired)
    $primaryKey = @('Agent Name (Primary)', 'Primary Agent', 'Primary', 'Agent') |
        Where-Object { $Row.Contains($_) } | Select-Object -First 1
    if (-not $primaryKey) { return $Row }
    $role = ([string]$Row['Role']).Trim().ToLowerInvariant()
    $primary = Resolve-SquadAgentName -Name ([string]$Row[$primaryKey]) -Role $role
    $names = @(if ($Row.Contains('Alternate Agents')) {
            ([string]$Row['Alternate Agents']) -split '[,;]|\s/\s' |
                ForEach-Object { $_.Trim().Trim('`').Trim() } |
                Where-Object { $_ -and $_ -notin '—', '-' }
        })
    $resolved = @(foreach ($name in $names) { Resolve-SquadAgentName -Name $name -Role $role })
    if (-not $primary.Legacy -and -not @($resolved | Where-Object Legacy).Count) { return $Row }
    $copy = if ($Row -is [Collections.Specialized.OrderedDictionary]) { [ordered]@{} } else { @{} }
    foreach ($key in $Row.Keys) { $copy[$key] = $Row[$key] }
    if ($primary.Legacy) { $copy[$primaryKey] = $primary.Name }
    if ($names.Count -or $KeepRetired) {
        $alternates = [Collections.Generic.List[string]]::new()
        $primaryName = ([string]$copy[$primaryKey]).Trim().Trim('`').Trim()
        $candidates = @($resolved | ForEach-Object Name)
        if ($KeepRetired) {
            $candidates += @(@([string]$Row[$primaryKey]) + $names | ForEach-Object { $_.Trim().Trim('`').Trim() } |
                    Where-Object { (Resolve-SquadAgentName -Name $_ -Role $role).Legacy })
        }
        foreach ($name in $candidates) {
            if ($name -ine $primaryName -and $name -inotin $alternates) { $alternates.Add($name) }
        }
        $copy['Alternate Agents'] = if ($alternates.Count) { $alternates -join ', ' } else { '—' }
    }
    $copy
}

function Select-SquadAgentRow {
    # For an agent listed on several roster rows without a Member Name: the only row whose Selection Cue
    # contains the recorded cue, else the only row the agent leads; otherwise $null.
    param(
        [Parameter(Mandatory)][object[]]$Rows,
        [Parameter(Mandatory)][string]$Agent,
        [AllowEmptyString()][string]$SelectionCue = ''
    )
    if ($SelectionCue) {
        $cued = @($Rows | Where-Object { ([string]$_.SelectionCue).IndexOf($SelectionCue, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
        if ($cued.Count -eq 1) { return $cued[0] }
    }
    $leads = @($Rows | Where-Object { $_.PrimaryAgent -eq $Agent -or
            ($_.PSObject.Properties['RetiredPrimary'] -and $_.RetiredPrimary -eq $Agent) })
    if ($leads.Count -eq 1) { return $leads[0] }
    $null
}

function Resolve-SquadSkillMode {
    # Order: explicit, retired requested name, Council route, retired roster Primary, charter default.
    param(
        [Parameter(Mandatory)][string]$Agent,
        [AllowEmptyString()][string]$Role = '',
        [AllowEmptyString()][string]$Explicit = '',
        [AllowEmptyString()][string]$RequestedAgent = '',
        [AllowEmptyString()][string]$PrimaryAgent = '',
        [switch]$Council
    )
    $charters = (Get-SquadRoleCharterData).Charters
    if (-not $charters.ContainsKey($Agent)) {
        if ($Explicit) { throw "Agent '$Agent' runs no skill route; omit skillMode." }
        return ''
    }
    $charter = $charters[$Agent]
    if ($Explicit) {
        if ($Explicit -cnotin @($charter['skillModes'])) {
            throw "'$Explicit' is not a skill route of '$Agent'. Use one of: $(@($charter['skillModes']) -join ', ')."
        }
        return $Explicit
    }
    $requested = if ($RequestedAgent) { Resolve-SquadAgentName -Name $RequestedAgent -Role $Role } else { $null }
    if ($requested -and $requested.Legacy -and $requested.Name -ieq $Agent) { return $requested.SkillMode }
    if ($Council -and $charter.ContainsKey('council')) { return [string]$charter['council'] }
    if ($PrimaryAgent) {
        $primary = Resolve-SquadAgentName -Name $PrimaryAgent -Role $Role
        if ($primary.Legacy -and $primary.Name -ieq $Agent -and
            (-not $requested -or $requested.Name -ieq $Agent)) { return $primary.SkillMode }
    }
    [string]$charter['default']
}
