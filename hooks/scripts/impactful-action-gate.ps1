#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# preToolUse (matcher: bash|powershell) — Impactful-Action Gate backstop.
# Source: squad-autopilot.instructions.md (Impactful-Action Gate), squad-watch-mode.instructions.md
# (the absolute unattended variant).
#
# Decision is 'ask', not 'deny': the gate is documented as stop -> human approval -> proceed, and
# only 'ask' can complete that third step. Interactive CLI prompts the human; cloud agent and other
# non-interactive surfaces convert 'ask' to 'deny' automatically.
$ErrorActionPreference = 'SilentlyContinue'

# Hosts send UTF-8; [Console]::In would decode it in the Windows console code page and garble paths.
$stdinBuffer = New-Object System.IO.MemoryStream
[Console]::OpenStandardInput().CopyTo($stdinBuffer)
$input_raw = [System.Text.Encoding]::UTF8.GetString($stdinBuffer.ToArray()).TrimStart([char]0xFEFF)
$impactfulPattern = 'git\s+push|terraform\s+apply|az\s+(?!(?:config|configure|extension|cache)\s)[a-zA-Z-]+(?:\s+[a-zA-Z-]+)?\s+(create|delete|deploy|update|set|start|stop|restart|publish|up)|az\s+boards\s+work-item\s+(create|update|delete)|az\s+devops\s+configure|jira\s+issue\s+(create|edit|delete)|az\s+keyvault\s+secret|gh\s+pr\s+merge|kubectl\s+(apply|delete)|npm\s+publish|helm\s+(install|upgrade|uninstall)|rm\s+-rf|Remove-Item.*-Recurse.*-Force|DROP\s+TABLE|DROP\s+DATABASE'
$gitGlobalOptionsPattern = '(?:\s+(?:-c(?:=|\s+)[^\s]+|-C(?:=|\s+)[^\s]+|--[A-Za-z0-9-]+(?:=[^\s]+)?))*'
$isGitPush = $input_raw -match "(?i)\bgit$gitGlobalOptionsPattern\s+push\b"

function Get-PropValue {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p) { return $p.Value }
    return $null
}

function Test-PropPresent {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $false }
    if ($Obj -is [System.Collections.IDictionary]) { return $Obj.Contains($Name) }
    return ($null -ne $Obj.PSObject.Properties[$Name])
}

# >>> squad-session-marker (keep identical in dispatch-guards.ps1, dispatch-guards-entry.ps1 and impactful-action-gate.ps1)
# Root-agent hook input carries no agent identity, so a session is recognized as Squad from its
# first unambiguous Squad signal: a task dispatch of a Squad agent, or a shell command that runs a
# script from the installed squad skill. The marker lives under the lease root, is keyed by a
# digest of the host sessionId, and expires unless a later signal refreshes it. This block must
# stay compatible with Windows PowerShell 5.1 and Set-StrictMode -Version Latest.
$script:SquadSessionMarkerTtlSeconds = 4 * 60 * 60

function Get-SquadSessionDigest {
    param([string]$SessionId)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($SessionId))
    }
    finally {
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function Get-SquadUnixTime {
    $epoch = [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
    return [int64][Math]::Floor(([DateTime]::UtcNow - $epoch).TotalSeconds)
}

function Get-SquadSessionMarkerPath {
    param([string]$LeaseRoot, [string]$SessionId)
    return (Join-Path $LeaseRoot ('hve-squad-session-' + (Get-SquadSessionDigest -SessionId $SessionId) + '.json'))
}

function Test-SquadSessionMarker {
    param([string]$LeaseRoot, [string]$SessionId)
    if ([string]::IsNullOrWhiteSpace($LeaseRoot) -or [string]::IsNullOrWhiteSpace($SessionId)) { return $false }
    $id = $SessionId.Trim()
    try {
        $path = Get-SquadSessionMarkerPath -LeaseRoot $LeaseRoot -SessionId $id
        if (-not [System.IO.File]::Exists($path)) { return $false }
        $marker = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json
        if ($null -eq $marker -or $marker -isnot [System.Management.Automation.PSCustomObject]) { return $false }
        $kind = $marker.PSObject.Properties['kind']
        $digest = $marker.PSObject.Properties['sessionDigest']
        $expires = $marker.PSObject.Properties['expiresAtEpoch']
        if ($null -eq $kind -or $null -eq $digest -or $null -eq $expires) { return $false }
        if ([string]$kind.Value -cne 'hve-squad-session-marker') { return $false }
        if ([string]$digest.Value -cne ('sha256:' + (Get-SquadSessionDigest -SessionId $id))) { return $false }
        [int64]$expiresAtEpoch = 0
        if (-not [int64]::TryParse([string]$expires.Value, [ref]$expiresAtEpoch)) { return $false }
        return ($expiresAtEpoch -gt (Get-SquadUnixTime))
    }
    catch {
        $null = $_
        return $false
    }
}

function Write-SquadSessionMarker {
    param([string]$LeaseRoot, [string]$SessionId, [string]$Signal)
    if ([string]::IsNullOrWhiteSpace($LeaseRoot) -or [string]::IsNullOrWhiteSpace($SessionId)) { return $false }
    $id = $SessionId.Trim()
    $temp = $null
    try {
        [void][System.IO.Directory]::CreateDirectory($LeaseRoot)
        $digest = Get-SquadSessionDigest -SessionId $id
        $now = Get-SquadUnixTime
        $expiresAtEpoch = $now + $script:SquadSessionMarkerTtlSeconds
        $epoch = [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
        $format = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        $culture = [System.Globalization.CultureInfo]::InvariantCulture
        $safeSignal = ([string]$Signal) -replace '[^A-Za-z0-9:._-]', ''
        $json = '{"schemaVersion":"1.0","kind":"hve-squad-session-marker","sessionDigest":"sha256:' + $digest +
            '","signal":"' + $safeSignal +
            '","refreshedAtUtc":"' + $epoch.AddSeconds($now).ToString($format, $culture) +
            '","expiresAtUtc":"' + $epoch.AddSeconds($expiresAtEpoch).ToString($format, $culture) +
            '","expiresAtEpoch":' + $expiresAtEpoch.ToString($culture) + '}'
        $target = Join-Path $LeaseRoot ('hve-squad-session-' + $digest + '.json')
        $temp = $target + '.' + $PID + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
        [System.IO.File]::WriteAllText($temp, $json + "`n", [System.Text.UTF8Encoding]::new($false))
        if (-not [System.IO.File]::Exists($target)) {
            try {
                [System.IO.File]::Move($temp, $target)
                $temp = $null
            }
            catch {
                $null = $_
            }
        }
        if ($null -ne $temp) {
            [System.IO.File]::Replace($temp, $target, [NullString]::Value)
            $temp = $null
        }
        return $true
    }
    catch {
        $null = $_
        return $false
    }
    finally {
        if ($null -ne $temp) {
            try { [System.IO.File]::Delete($temp) } catch { $null = $_ }
        }
    }
}

function Test-SquadSkillScriptCommand {
    param([string]$Command)
    $scriptPath = '(?i)skills[\\/]+squad[\\/]+scripts[\\/]+[A-Za-z0-9._-]+\.psm?1(?![A-Za-z0-9._-])'
    if ([string]::IsNullOrEmpty($Command) -or $Command -notmatch $scriptPath) { return $false }
    foreach ($segment in [regex]::Split($Command, '\r?\n|;|&&|\|\||\|')) {
        if ($segment -notmatch $scriptPath) { continue }
        $words = $segment.Trim() -replace '^[({\s]+', ''
        if ($words -match '(?i)(?:^|[\s=(`"''])(?:pwsh|powershell)(?:\.exe)?(?=\s|$|["''])') { return $true }
        if ($words -match '(?i)^(?:&|\.)\s*["'']?[^\s"'']*skills[\\/]+squad[\\/]+scripts[\\/]') { return $true }
        if ($words -match '(?i)^(?:Import-Module|ipmo)\s') { return $true }
        if ($words -match '(?i)^["'']?[^\s"'']*skills[\\/]+squad[\\/]+scripts[\\/]+[A-Za-z0-9._-]+\.ps1["'']?(?:\s|$)') { return $true }
    }
    return $false
}
# <<< squad-session-marker

function Get-SquadHookLeaseRoot {
    # Hosts never send leaseRoot, so resolve it like the Node evaluator.
    param($HookPayload)
    $leaseRoot = [string](Get-PropValue $HookPayload 'leaseRoot')
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = [string]$env:HVE_SQUAD_LEASE_ROOT }
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = Join-Path ([IO.Path]::GetTempPath()) 'hve-squad-conn-leases' }
    return $leaseRoot
}

function Get-SquadHookSessionId {
    param($HookPayload)
    $sessionId = [string](Get-PropValue $HookPayload 'sessionId')
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = [string](Get-PropValue $HookPayload 'session_id') }
    return $sessionId
}

function Test-SquadManagedHookContext {
    param($HookPayload)
    if ($null -eq $HookPayload) { return $false }
    if (Test-PropPresent -Obj $HookPayload -Name 'squadManaged') {
        return [bool](Get-PropValue $HookPayload 'squadManaged')
    }
    if (Test-PropPresent -Obj $HookPayload -Name 'squad_managed') {
        return [bool](Get-PropValue $HookPayload 'squad_managed')
    }
    $agentIdentity = ''
    foreach ($key in @('agent_type', 'agentType', 'subagent_type', 'subagentType', 'agent_name', 'agentName')) {
        $value = [string](Get-PropValue $HookPayload $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { $agentIdentity = $value; break }
    }
    if ($agentIdentity -match '^(?i)hve-squad:' -or
        $agentIdentity -match '^(?i)squad(?:$|[-_: ].*)' -or
        $agentIdentity -match '^(?i)(?:ADO|GitHub|Jira) Backlog Executor$') {
        return $true
    }
    if (-not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'squadRoot')) -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'squad_root')) -or
        $null -ne (Get-PropValue $HookPayload 'connectionSnapshot') -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'connectionBindingId')) -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'bindingId'))) {
        return $true
    }
    if (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID) -or
        -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_CONNECTION_BINDING) -or
        -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SQUAD_ROOT)) {
        return $true
    }
    # A root-agent session is Squad once a Squad signal marked it (see squad-session-marker).
    if (Test-SquadSessionMarker -LeaseRoot (Get-SquadHookLeaseRoot -HookPayload $HookPayload) `
            -SessionId (Get-SquadHookSessionId -HookPayload $HookPayload)) {
        return $true
    }
    if (Test-SquadActiveLeaseContext -HookPayload $HookPayload) { return $true }
    return $false
}

function Test-SquadActiveLeaseContext {
    param($HookPayload)
    $sessionId = Get-SquadHookSessionId -HookPayload $HookPayload
    if ([string]::IsNullOrWhiteSpace($sessionId)) { return $false }
    $leaseRoot = Get-SquadHookLeaseRoot -HookPayload $HookPayload
    if (-not (Test-Path -LiteralPath $leaseRoot -PathType Container)) { return $false }
    foreach ($leaseFile in @(Get-ChildItem -LiteralPath $leaseRoot -Filter 'hve-squad-conn-*.lease.json' -File -ErrorAction SilentlyContinue)) {
        try {
            $lease = [IO.File]::ReadAllText($leaseFile.FullName) | ConvertFrom-Json
            if ([string](Get-PropValue $lease 'sessionId') -cne $sessionId -or
                [string](Get-PropValue $lease 'schemaVersion') -cne '1.0' -or
                [string](Get-PropValue $lease 'targetFingerprint') -notmatch '^sha256:[0-9a-f]{64}$' -or
                [string](Get-PropValue $lease 'authRefDigest') -notmatch '^sha256:[0-9a-f]{64}$' -or
                [bool](Get-PropValue $lease 'hostIsolationVerified') -ne $true) {
                continue
            }
            $expiry = [DateTimeOffset]::MinValue
            if (-not [DateTimeOffset]::TryParse([string](Get-PropValue $lease 'expiresAtUtc'), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$expiry) -or
                $expiry -le [DateTimeOffset]::UtcNow) {
                continue
            }
            $ownerPid = [int](Get-PropValue $lease 'ownerPid')
            if ($ownerPid -gt 0 -and $null -ne (Get-Process -Id $ownerPid -ErrorAction SilentlyContinue)) { return $true }
        }
        catch {
            continue
        }
    }
    return $false
}

function Test-SquadUnattendedHook {
    param($HookPayload)
    if ($null -eq $HookPayload) { return $false }
    foreach ($key in @('unattended', 'nonInteractive', 'watchMode')) {
        $value = Get-PropValue $HookPayload $key
        if ($value -is [bool] -and [bool]$value) { return $true }
    }
    $interactive = Get-PropValue $HookPayload 'interactive'
    if ($interactive -is [bool] -and -not [bool]$interactive) { return $true }
    foreach ($key in @('mode', 'executionMode', 'permission_mode')) {
        if ([string](Get-PropValue $HookPayload $key) -cin @('unattended', 'watch', 'autopilot', 'autonomous', 'batch', 'non-interactive')) {
            return $true
        }
    }
    return [bool]([Environment]::GetEnvironmentVariable('HVE_SQUAD_UNATTENDED') -cin @('1', 'true'))
}

# Squad sessions refuse commands that would print environment secrets into the conversation.
# Commands are matched in command position and outside quotes, so searching for these words is fine.
function Test-SquadSecretName {
    param([string]$Name)
    if ($Name -match '(?i)_(?:FILE|PATH|DIR|URL|URI|ENDPOINT|NAME|ID)$') { return $false }
    return $Name -match '(?i)TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|CREDENTIAL|CONNECTION_?STRING|(?:^|_)(?:PAT|SAS|KEY)(?:$|_)'
}

function Split-SquadShellSegment {
    param([string]$Command, [string]$Shell)
    $escape = [char]'`'
    if ($Shell -eq 'bash') { $escape = [char]'\' }
    $segments = New-Object System.Collections.Generic.List[string]
    $current = New-Object System.Text.StringBuilder
    $quote = [char]0
    $previous = [char]0
    foreach ($ch in $Command.ToCharArray()) {
        if ($quote -ne [char]0) {
            if ($ch -eq $quote -and -not ($quote -eq [char]'"' -and $previous -eq $escape)) { $quote = [char]0 }
            [void]$current.Append($ch)
        }
        elseif ($ch -eq [char]'"' -or $ch -eq [char]"'") {
            $quote = $ch
            [void]$current.Append($ch)
        }
        elseif (';|&}'.IndexOf($ch) -ge 0 -or $ch -eq [char]10 -or $ch -eq [char]13 -or ($ch -eq [char]'{' -and $previous -ne [char]'$')) {
            $segments.Add($current.ToString())
            [void]$current.Clear()
        }
        else {
            [void]$current.Append($ch)
        }
        $previous = $ch
    }
    $segments.Add($current.ToString())
    return $segments.ToArray()
}

function Test-SquadSecretPrintingCommand {
    param([string]$Command, [string]$Shell = 'powershell', [int]$Depth = 0)
    if ([string]::IsNullOrWhiteSpace($Command) -or $Depth -gt 2) { return $false }
    foreach ($segment in @(Split-SquadShellSegment -Command $Command -Shell $Shell)) {
        $text = $segment.Trim()
        if (-not $text) { continue }
        foreach ($sub in [regex]::Matches($text, '\$\((?<inner>[^()]*)\)')) {
            if (Test-SquadSecretPrintingCommand -Command $sub.Groups['inner'].Value -Shell $Shell -Depth ($Depth + 1)) { return $true }
        }
        # Listing names only is safe.
        if ($text -match '(?i)^(?:\$\w+\s*=\s*)?\(\s*(?:Get-ChildItem|gci|ls|dir)\s+(?:-Path\s+)?env:[\\/]?\*?\s*\)\.(?:Name|Key)\b') { continue }
        $text = $text -replace '^[({\s]+', ''
        $nested = [regex]::Match($text, '(?is)^(?<shell>pwsh|powershell|bash|sh|zsh|cmd)(?:\.exe)?\b.*?\s(?:-c|-command|-lc|/c)\s+(?<inner>.+)$')
        if ($nested.Success) {
            $inner = $nested.Groups['inner'].Value.Trim() -replace '^(["''])([\s\S]*)\1$', '$2'
            $innerShell = 'powershell'
            if ($nested.Groups['shell'].Value -match '^(?i)(?:bash|sh|zsh)$') { $innerShell = 'bash' }
            if ($nested.Groups['shell'].Value -eq 'cmd' -and
                ($inner -match '(?i)^set(?:\s+\w+)?\s*(?:$|[|>&])' -or $inner -match '(?i)%[^%]*(?:TOKEN|SECRET|PASSWORD|KEY)[^%]*%')) { return $true }
            if (Test-SquadSecretPrintingCommand -Command $inner -Shell $innerShell -Depth ($Depth + 1)) { return $true }
            continue
        }
        $assignment = $text -match '^\$[\w:]+\s*[-+*/]?='
        $body = ($text -replace '^\$[\w:]+\s*[-+*/]?=\s*', '') -replace '^[({\s]+', ''
        if ($body -match '(?i)^(?:Get-ChildItem|gci|ls|dir|Get-Item|gi|Get-Content|gc|cat|type|Get-ItemProperty)\b') {
            foreach ($reference in [regex]::Matches($body, '(?i)(?<![\w$])env:[\\/]?(?<name>[\w*?\[\]]*)')) {
                $name = $reference.Groups['name'].Value
                if (-not $name -or $name -match '[*?\[]' -or (Test-SquadSecretName -Name $name)) { return $true }
            }
        }
        $code = [regex]::Replace($body, '''[^'']*''|"(?:(?!\$\()[^"])*"', '""')
        if ($code -match '(?i)\[(?:System\.)?Environment\]::GetEnvironmentVariables\s*\([^)]*\)(?!\s*\.Keys)') { return $true }
        if ($body -match '(?i)/proc/(?:self|\d+|\$\$)/environ') { return $true }
        if ($body -match '(?i)^(?:env|printenv)(?:\s+(?:-0|--null))?\s*(?:$|[>)])' -or
            $body -match '(?i)^(?:export\s+-p|declare\s+-[xp]+)\s*(?:$|[>)])' -or
            $body -match '(?i)^set\s*(?:$|[>)])') { return $true }
        if ($body -match '(?i)^printenv\s+(?<names>[^>]+)') {
            foreach ($name in @($Matches['names'] -split '\s+')) {
                if (Test-SquadSecretName -Name $name) { return $true }
            }
        }
        if ($assignment) { continue }
        if ($code -match '(?i)^(?:(?:Write-Output|Write-Host|echo)\s+)?\[(?:System\.)?Environment\]::GetEnvironmentVariable\s*\(') {
            $variable = [regex]::Match($body, '(?i)GetEnvironmentVariable\s*\(\s*["'']?(?<name>\w+)')
            if ($variable.Success -and (Test-SquadSecretName -Name $variable.Groups['name'].Value)) { return $true }
        }
        # Tests such as [bool]$env:X or $env:X.Length print no value.
        $visible = $body -replace "'[^']*'", "''"
        $visible = $visible -replace '(?i)(?:\[bool\]|-not\s+|!)\s*\$env:\w+|\[string\]::IsNullOr(?:Empty|WhiteSpace)\(\s*\$env:\w+\s*\)|\$env:\w+\.Length', ''
        $prints = $visible -match '(?i)^(?:echo|printf|write|Write-Output|Write-Host|Write-Information|Write-Warning|Write-Error|Write-Verbose|Out-Host|Out-Default|Out-String)\b' -or
            $visible.StartsWith('"') -or
            $visible -match '(?i)^\$\{?env:\w+\}?(?:\.\w+(?:\(\))?)*\s*(?:$|[>)])'
        if (-not $prints) { continue }
        $references = @([regex]::Matches($visible, '(?i)\$\{?env:(?<name>\w+)'))
        if ($Shell -eq 'bash') { $references += @([regex]::Matches($visible, '\$\{?(?<name>[A-Z_][A-Z0-9_]*)(?!\w|:\+)')) }
        foreach ($reference in $references) {
            if (Test-SquadSecretName -Name $reference.Groups['name'].Value) { return $true }
        }
    }
    return $false
}

function Get-SquadHookRole {
    param($HookPayload)
    foreach ($key in @('role', 'targetRole', 'target_role', 'squadRole', 'squad_role')) {
        $value = [string](Get-PropValue $HookPayload $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
    }
    $agentIdentity = ''
    foreach ($key in @('agent_type', 'agentType', 'subagent_type', 'subagentType', 'agent_name', 'agentName')) {
        $value = [string](Get-PropValue $HookPayload $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { $agentIdentity = $value; break }
    }
    return (($agentIdentity -replace '^(?i)hve-squad:', '' -replace '^(?i)squad-', '').Trim().ToLowerInvariant() -replace '[ _]+', '-')
}

function Test-SquadHookRoleAuthorization {
    param([string]$Role, $AllowedRoles)
    $roles = @($AllowedRoles | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($roles -contains '*') { return $true }
    $normalized = (($Role.Trim().ToLowerInvariant()) -replace '^squad-', '' -replace '[ _]+', '-')
    if ([string]::IsNullOrWhiteSpace($normalized)) { return $false }
    foreach ($allowed in $roles) {
        $normalizedAllowed = (($allowed.Trim().ToLowerInvariant()) -replace '^squad-', '' -replace '[ _]+', '-')
        if ($normalizedAllowed -ceq $normalized) { return $true }
    }
    return $false
}

$script:SquadCharterAlias = $null
function Get-SquadHookCharterName {
    # Retired agent name -> replacement charter (role-charters.json); other names are unchanged.
    param([string]$Name, [string]$Role)
    if ($null -eq $script:SquadCharterAlias) {
        $script:SquadCharterAlias = @{}
        foreach ($relative in @('../../skills/squad/references', '../../squad-src/.github/skills/squad/references', 'runtime')) {
            $path = Join-Path (Join-Path $PSScriptRoot $relative) 'role-charters.json'
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            try { $data = [IO.File]::ReadAllText($path) | ConvertFrom-Json } catch { continue }
            foreach ($charter in $data.charters.PSObject.Properties) {
                if (-not $charter.Value.PSObject.Properties['legacy']) { continue }
                foreach ($old in $charter.Value.legacy.PSObject.Properties) { $script:SquadCharterAlias[$old.Name] = @{ agent = $charter.Name } }
            }
            foreach ($old in $data.legacy.PSObject.Properties) {
                $entry = @{ agent = [string]$old.Value.agent }
                if ($old.Value.PSObject.Properties['byRole']) {
                    foreach ($byRole in $old.Value.byRole.PSObject.Properties) { $entry[$byRole.Name] = [string]$byRole.Value.agent }
                }
                $script:SquadCharterAlias[$old.Name] = $entry
            }
            break
        }
    }
    $entry = $script:SquadCharterAlias[$Name.Trim()]
    if ($null -eq $entry) { return $Name }
    if ($Role -and $entry.ContainsKey($Role)) { return $entry[$Role] }
    $entry.agent
}

function Get-SquadRosterRole {
    # Roles whose Primary or Alternate agent this is, e.g. squad-implementor fills developer.
    param([string]$Agent, [string]$SquadBase)
    $toSlug = { param($Name) (([string]$Name).Trim().ToLowerInvariant() -replace '[ _]+', '-') -replace '^squad-', '' }
    $slug = & $toSlug $Agent
    $members = Join-Path $SquadBase 'members'
    $rosters = @(Join-Path $SquadBase 'team.md')
    if (Test-Path -LiteralPath $members -PathType Container) {
        $rosters += @(Get-ChildItem -LiteralPath $members -Directory | ForEach-Object { Join-Path $_.FullName 'team.md' })
    }
    foreach ($roster in $rosters) {
        if (-not $slug -or -not (Test-Path -LiteralPath $roster -PathType Leaf)) { continue }
        $header = $null
        foreach ($line in [IO.File]::ReadAllLines($roster)) {
            if (-not $line.StartsWith('|')) { $header = $null; continue }
            $cells = [string[]]@($line.Trim().Trim('|').Split('|') | ForEach-Object Trim)
            if ($null -eq $header) { $header = $cells; continue }
            $role = [Array]::IndexOf($header, 'Role')
            $primary = [Array]::IndexOf($header, 'Agent Name (Primary)')
            $alternate = [Array]::IndexOf($header, 'Alternate Agents')
            if ($role -lt 0 -or $primary -lt 0 -or $cells.Count -le [Math]::Max($role, $primary)) { continue }
            $names = @($cells[$primary])
            if ($alternate -ge 0 -and $cells.Count -gt $alternate) { $names += $cells[$alternate] -split ',' }
            $names += @($names | ForEach-Object { Get-SquadHookCharterName -Name $_ -Role $cells[$role] })
            if (@($names | ForEach-Object { & $toSlug $_ }) -ccontains $slug) { $cells[$role] }
        }
    }
}

function Test-SquadHookCallRole {
    # Role lists restrict Squad subagents. The root conversation, including the coordinator
    # running as it, carries no role, so it keeps the approval flow.
    param($HookPayload, $AllowedRoles, [string]$SquadBase)
    if (@($AllowedRoles | ForEach-Object { [string]$_ }) -contains '*') { return $true }
    $role = Get-SquadHookRole -HookPayload $HookPayload
    $subagentId = [string](Get-PropValue $HookPayload 'agentId') + [string](Get-PropValue $HookPayload 'agent_id')
    if ([string]::IsNullOrWhiteSpace($subagentId) -and $role -in @('', 'coordinator', 'federation-coordinator')) { return $true }
    foreach ($candidate in @($role) + @(Get-SquadRosterRole -Agent $role -SquadBase $SquadBase)) {
        if (Test-SquadHookRoleAuthorization -Role $candidate -AllowedRoles $AllowedRoles) { return $true }
    }
    return $false
}

function Write-ConnectionSetupDecision {
    param(
        $HookPayload,
        [string]$Provider,
        [string]$Operation,
        [string]$TargetSummary
    )
    $providerLabel = if ([string]::IsNullOrWhiteSpace($Provider)) { 'unresolved' } else { $Provider }
    $unattended = Test-SquadUnattendedHook -HookPayload $HookPayload
    $reason = @(
        "Squad Connection Setup (connection-binding-not-found): this Squad-managed '$Operation' for provider '$providerLabel' has no exact active binding."
        "Preview the scope, $TargetSummary, credential reference, and minimum allowedOperations=[$Operation] in Squad Connection Setup."
        "Save only after explicit confirmation, recheck the binding, then return to the normal approval flow."
        "Do not retry this original command."
        $(if ($unattended) { 'This host is unattended, so setup cannot run here and the command remains blocked.' } else { 'This command was not run; offer Squad Connection Setup now by asking the user to run /squad-connection-setup.' })
    ) -join ' '
    # Always deny: approving an ask prompt would run the command with no binding and no isolation.
    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress)
    exit 0
}

function Get-CanonicalTargetFingerprint {
    param([string]$Provider, [string]$ServerId, $TargetObj)
    $effServer = if ([string]::IsNullOrWhiteSpace($ServerId)) { $Provider } else { $ServerId.Trim() }
    $pairs = New-Object 'System.Collections.Generic.List[string]'
    if ($null -ne $TargetObj) {
        $names = @()
        if ($TargetObj -is [System.Collections.IDictionary]) {
            $names = @($TargetObj.Keys | ForEach-Object { [string]$_ })
        } else {
            $names = @($TargetObj.PSObject.Properties | ForEach-Object { [string]$_.Name })
        }
        $names = @($names | Sort-Object)
        foreach ($k in $names) {
            $v = [string](Get-PropValue $TargetObj $k)
            $kEsc = $k.Replace('\', '\\').Replace('"', '\"')
            $vEsc = $v.Replace('\', '\\').Replace('"', '\"')
            [void]$pairs.Add(('"{0}":"{1}"' -f $kEsc, $vEsc))
        }
    }
    $pEsc = $Provider.ToLowerInvariant().Replace('\', '\\').Replace('"', '\"')
    $sEsc = $effServer.Replace('\', '\\').Replace('"', '\"')
    $canon = '{{"provider":"{0}","serverId":"{1}","target":{{{2}}}}}' -f $pEsc, $sEsc, ($pairs -join ',')
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($canon))
        return 'sha256:' + ([System.BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
    } finally {
        $sha.Dispose()
    }
}

function Get-GateCanonicalSchemaFailure {
    # Returns a reason for each connections file the canonical validator cannot accept. The
    # validator needs PowerShell 7.4 (System.Text.Json), but Windows hosts run this gate under
    # Windows PowerShell 5.1, so there it runs once in pwsh 7.4 or later. Without that, only the
    # gate's own structural checks apply.
    param([string]$ModulePath, [object[]]$Entries)

    $failures = @{}
    $files = @($Entries | Where-Object { Test-Path -LiteralPath $_.Path -PathType Leaf })
    if ($files.Count -eq 0) { return $failures }
    if ($PSVersionTable.PSVersion -ge [version]'7.4') {
        Import-Module $ModulePath -Force
        foreach ($file in $files) {
            $result = Test-SquadConnectionBindingSchema -JsonText ([IO.File]::ReadAllText($file.Path)) -ExpectedScope $file.Scope
            if (-not $result.valid) { $failures[$file.Path] = "Impactful-Action Gate (connection-schema-invalid): '$($file.Path)' failed canonical validation." }
        }
        return $failures
    }

    $pwsh = @(Get-Command -Name 'pwsh' -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
    if ($null -eq $pwsh) { return $failures }
    # Paths travel through the environment so non-ASCII folder names survive; only indexes come back.
    $env:HVE_SQUAD_GATE_MODULE = $ModulePath
    $env:HVE_SQUAD_GATE_FILES = @($files | ForEach-Object { '{0}|{1}' -f $_.Scope, $_.Path }) -join "`n"
    # No double quotes: Windows PowerShell does not escape them in native arguments.
    $validate = @'
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion -lt [version]'7.4') { exit 3 }
Import-Module -Name $env:HVE_SQUAD_GATE_MODULE -Force
$files = @($env:HVE_SQUAD_GATE_FILES -split [char]10)
for ($i = 0; $i -lt $files.Count; $i++) {
    $scope, $path = $files[$i] -split '\|', 2
    if (-not (Test-SquadConnectionBindingSchema -JsonText ([IO.File]::ReadAllText($path)) -ExpectedScope $scope).valid) { $i }
}
'@
    $policy = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { @('-ExecutionPolicy', 'Bypass') } else { @() }
    $rejected = @(& $pwsh.Path -NoProfile -NonInteractive @policy -Command $validate 2>$null)
    if ($LASTEXITCODE -eq 3) { return $failures }
    if ($LASTEXITCODE -ne 0) {
        foreach ($file in $files) {
            $failures[$file.Path] = "Impactful-Action Gate (connection-schema-validator-unavailable): pwsh could not run the canonical validator for '$($file.Path)'."
        }
        return $failures
    }
    foreach ($index in @($rejected | Where-Object { [string]$_ -match '^\d+$' })) {
        $file = $files[[int]$index]
        $failures[$file.Path] = "Impactful-Action Gate (connection-schema-invalid): '$($file.Path)' failed canonical validation."
    }
    return $failures
}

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

function Get-TrustedSquadMemberContext {
    param($HookPayload, [string]$RepoRoot, [string]$Provider)

    $normalizedRepoRoot = ConvertFrom-VerbatimWindowsPath $RepoRoot
    $repoFull = [System.IO.Path]::GetFullPath($normalizedRepoRoot).TrimEnd('\', '/')
    if ([string]::IsNullOrWhiteSpace($repoFull)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = "Invalid repository root '$RepoRoot'." }
    }
    $squadBase = Join-Path $repoFull '.copilot-tracking/squad'
    $contexts = New-Object 'System.Collections.Generic.List[string]'
    $addContext = {
        param([string]$Name)
        if (-not [string]::IsNullOrWhiteSpace($Name) -and -not $contexts.Contains($Name)) {
            [void]$contexts.Add($Name)
        }
    }
    $addRootContext = {
        param([string]$RawRoot, [bool]$RequireSquadRoot = $false)
        if ([string]::IsNullOrWhiteSpace($RawRoot)) { return }
        $normalizedRawRoot = (ConvertFrom-VerbatimWindowsPath $RawRoot).Replace('\', [IO.Path]::DirectorySeparatorChar)
        $fullRoot = if ([System.IO.Path]::IsPathRooted($normalizedRawRoot)) {
            [System.IO.Path]::GetFullPath($normalizedRawRoot)
        }
        else {
            [System.IO.Path]::GetFullPath((Join-Path $repoFull $normalizedRawRoot))
        }
        if ([string]::IsNullOrWhiteSpace($squadBase)) { return }
        $normalizedSquadBase = $squadBase.TrimEnd('\', '/')
        if ($RequireSquadRoot -and
            $fullRoot.TrimEnd('\', '/') -ne $normalizedSquadBase -and
            -not $fullRoot.StartsWith($normalizedSquadBase + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
            return "Trusted squad root '$RawRoot' is outside the active Squad hierarchy."
        }
        $rootPrefix = $squadBase.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar + 'members' + [System.IO.Path]::DirectorySeparatorChar
        if ($fullRoot.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $relativeMember = $fullRoot.Substring($rootPrefix.Length).TrimEnd('\', '/')
            if ($relativeMember -match '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
                & $addContext $relativeMember
            }
            else {
                return "Invalid squad member root '$fullRoot'."
            }
        }
    }

    $rootError = & $addRootContext ([string](Get-PropValue $HookPayload 'squadRoot')) $true
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }
    $rootError = & $addRootContext ([string](Get-PropValue $HookPayload 'squad_root')) $true
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }
    $rootError = & $addRootContext $env:HVE_SQUAD_SQUAD_ROOT $true
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }
    $rootError = & $addRootContext $RepoRoot
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }

    $memberHint = [string](Get-PropValue $HookPayload 'memberName')
    if ([string]::IsNullOrWhiteSpace($memberHint)) { $memberHint = [string](Get-PropValue $HookPayload 'member_name') }
    if ([string]::IsNullOrWhiteSpace($memberHint)) { $memberHint = [string]$env:HVE_SQUAD_MEMBER }
    if (-not [string]::IsNullOrWhiteSpace($memberHint)) {
        if ($memberHint -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = "Invalid squad member context '$memberHint'." }
        }
        & $addContext $memberHint
    }

    $sessionId = [string](Get-PropValue $HookPayload 'sessionId')
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = [string](Get-PropValue $HookPayload 'session_id') }
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = [string]$env:HVE_SQUAD_SESSION_ID }
    $leaseRoot = [string](Get-PropValue $HookPayload 'leaseRoot')
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = [string]$env:HVE_SQUAD_LEASE_ROOT }
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = Join-Path ([IO.Path]::GetTempPath()) 'hve-squad-conn-leases' }
    if (-not [string]::IsNullOrWhiteSpace($sessionId) -and (Test-Path -LiteralPath $leaseRoot -PathType Container)) {
        $nowUtc = [DateTimeOffset]::UtcNow
        foreach ($leaseFile in @(Get-ChildItem -LiteralPath $leaseRoot -Filter 'hve-squad-conn-*.lease.json' -File -ErrorAction SilentlyContinue)) {
            try {
                $lease = [IO.File]::ReadAllText($leaseFile.FullName) | ConvertFrom-Json
                if ($null -eq $lease -or [string](Get-PropValue $lease 'sessionId') -cne $sessionId) { continue }
                if (-not [string]::IsNullOrWhiteSpace($Provider) -and [string](Get-PropValue $lease 'provider') -cne $Provider) { continue }
                $expiresAt = [DateTimeOffset]::MinValue
                if (-not [DateTimeOffset]::TryParse([string](Get-PropValue $lease 'expiresAtUtc'), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$expiresAt) -or
                    $expiresAt -le $nowUtc) { continue }
                $leaseSnapshot = Get-PropValue $lease 'snapshot'
                $leaseMember = [string](Get-PropValue $leaseSnapshot 'memberName')
                if (-not [string]::IsNullOrWhiteSpace($leaseMember)) {
                    & $addContext $leaseMember
                }
                else {
                    $leaseSquadRoot = [string](Get-PropValue $leaseSnapshot 'squadRootRel') -replace '\\', '/'
                    if ($leaseSquadRoot -match '/members/(?<member>[a-z0-9]+(?:-[a-z0-9]+)*)/?$') {
                        & $addContext $Matches['member']
                    }
                }
            }
            catch {
                continue
            }
        }
    }

    if ($contexts.Count -gt 1) {
        return [pscustomobject]@{
            Ok = $false
            MemberName = ''
            Error = "Conflicting trusted squad member contexts: $($contexts -join ', ')."
        }
    }
    if ($contexts.Count -eq 0) {
        return [pscustomobject]@{ Ok = $true; MemberName = ''; Error = '' }
    }

    $memberName = $contexts[0]
    $federationPath = Join-Path $squadBase 'federation.md'
    if (Test-Path -LiteralPath $federationPath -PathType Leaf) {
        $registered = $false
        foreach ($line in @([IO.File]::ReadAllLines($federationPath))) {
            if ($line -match '^\|\s*(?<member>[a-z0-9]+(?:-[a-z0-9]+)*)\s*\|(?:[^|]*\|)*\s*in-repo\s*\|\s*(?<location>members/[a-z0-9]+(?:-[a-z0-9]+)*/?)\s*\|') {
                if ($Matches['member'] -ceq $memberName -and
                    ($Matches['location'] -replace '\\', '/').TrimEnd('/') -ceq "members/$memberName") {
                    $registered = $true
                    break
                }
            }
        }
        if (-not $registered) {
            return [pscustomobject]@{
                Ok = $false
                MemberName = ''
                Error = "Trusted squad member '$memberName' is not registered as an in-repository federation member."
            }
        }
    }
    return [pscustomobject]@{ Ok = $true; MemberName = $memberName; Error = '' }
}

$payload = $null
try { $payload = $input_raw | ConvertFrom-Json } catch { $payload = $null }

if ($null -ne $payload -and (Test-PropPresent -Obj $payload -Name 'toolCalls')) {
    $batchDecisions = [System.Collections.Generic.List[object]]::new()
    $batchScript = $MyInvocation.MyCommand.Path
    if ([string]::IsNullOrWhiteSpace($batchScript)) {
        Write-Output '{"permissionDecision":"deny","permissionDecisionReason":"Impactful-Action Gate (hook-runtime-failure): cannot resolve the script for batch evaluation."}'
        exit 0
    }
    # Windows PowerShell pipes ASCII to child processes by default; the child decodes UTF-8.
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    foreach ($rawCall in @((Get-PropValue $payload 'toolCalls'))) {
        if ($null -eq $rawCall -or [string]::IsNullOrWhiteSpace([string](Get-PropValue $rawCall 'name'))) {
            Write-Output '{"permissionDecision":"deny","permissionDecisionReason":"Impactful-Action Gate: invalid batched tool call."}'
            exit 0
        }
        $callArgs = Get-PropValue $rawCall 'args'
        if ($null -eq $callArgs) { $callArgs = Get-PropValue $rawCall 'arguments' }
        if ($null -eq $callArgs) { $callArgs = @{} }
        $childPayload = [ordered]@{}
        foreach ($property in $payload.PSObject.Properties) {
            if ($property.Name -in @('toolCalls', 'toolArgs', 'tool_input', 'arguments')) { continue }
            $childPayload[$property.Name] = $property.Value
        }
        $childPayload['toolName'] = [string](Get-PropValue $rawCall 'name')
        $childPayload['toolArgs'] = $callArgs
        $childOutput = (
            ($childPayload | ConvertTo-Json -Depth 32 -Compress) |
                & (Get-Process -Id $PID).Path -NoProfile -File $batchScript 2>&1 |
                Out-String
        ).Trim()
        if ($LASTEXITCODE -ne 0) {
            Write-Output '{"permissionDecision":"deny","permissionDecisionReason":"Impactful-Action Gate (hook-runtime-failure): batched shell evaluation failed."}'
            exit 0
        }
        if ([string]::IsNullOrWhiteSpace($childOutput) -or $childOutput -ceq '{}') { continue }
        try { $decision = $childOutput | ConvertFrom-Json } catch { $decision = $null }
        if ($null -eq $decision -or [string](Get-PropValue $decision 'permissionDecision') -notin @('allow', 'ask', 'deny')) {
            Write-Output '{"permissionDecision":"deny","permissionDecisionReason":"Impactful-Action Gate: batched shell evaluation returned an invalid decision."}'
            exit 0
        }
        $batchDecisions.Add($decision)
    }
    $denials = @($batchDecisions | Where-Object { [string](Get-PropValue $_ 'permissionDecision') -ceq 'deny' })
    $questions = @($batchDecisions | Where-Object { [string](Get-PropValue $_ 'permissionDecision') -ceq 'ask' })
    if ($denials.Count -gt 0) { $denials[0] | ConvertTo-Json -Compress; exit 0 }
    if ($questions.Count -gt 0) { $questions[0] | ConvertTo-Json -Compress; exit 0 }
    Write-Output '{}'
    exit 0
}

$cwd = ConvertFrom-VerbatimWindowsPath ([string](Get-PropValue $payload 'cwd'))
if ([string]::IsNullOrWhiteSpace($cwd)) { $cwd = ConvertFrom-VerbatimWindowsPath (Get-Location).Path }

$toolArgs = Get-PropValue $payload 'toolArgs'
if ($null -eq $toolArgs) { $toolArgs = Get-PropValue $payload 'tool_input' }
if ($null -eq $toolArgs) { $toolArgs = Get-PropValue $payload 'args' }
if ($toolArgs -is [string] -and -not [string]::IsNullOrWhiteSpace($toolArgs)) {
    try { $toolArgs = $toolArgs | ConvertFrom-Json } catch { $toolArgs = $null }
}

$cmdText = [string](Get-PropValue $toolArgs 'command')
if ([string]::IsNullOrWhiteSpace($cmdText)) { $cmdText = $input_raw }
$cmdText = [regex]::Replace($cmdText, "'([A-Za-z0-9._-]+)'", '$1')
$cmdText = [regex]::Replace($cmdText, '"([A-Za-z0-9._-]+)"', '$1')
$cmdText = $cmdText -replace '\bgh\.exe\b', 'gh' -replace '\baz\.exe\b', 'az' -replace '\bgit\.exe\b', 'git' -replace '\bjira\.exe\b', 'jira'

$gitAliasPush = $cmdText -match '(?i)\bgit\b[^\r\n]*-c(?:=|\s+)alias\.[A-Za-z0-9._-]+=[^\s]*push\b'
# A git invocation with its global options and subcommand; ".git" paths are not invocations.
$gitValue = '(?:"[^"]*"|''[^'']*''|[^\s"'';&|])+'
$gitInvocationPattern = "(?i)(?<![\w.-])git(?![\w.-])(?:\s+(?:-[cC](?:=|\s+)?$gitValue|--(?:git-dir|work-tree|namespace|exec-path|super-prefix|config-env|attr-source)(?:=|\s+)$gitValue|-[pP]|--[A-Za-z0-9-]+(?:=$gitValue)?))*\s+(?<subcommand>[A-Za-z][A-Za-z0-9_-]*)"
# Built-in subcommands (plus lfs and subtree) that do not push; send-pack, send-email, svn, p4,
# credential and unknown names stay unverifiable and fail closed below.
$knownGitSubcommands = @(
    'add', 'am', 'annotate', 'apply', 'archive', 'backfill', 'bisect', 'blame', 'branch', 'bugreport', 'bundle',
    'cat-file', 'check-attr', 'check-ignore', 'check-mailmap', 'check-ref-format', 'checkout', 'checkout-index',
    'cherry', 'cherry-pick', 'clean', 'clone', 'column', 'commit', 'commit-graph', 'commit-tree', 'config',
    'count-objects', 'describe', 'diagnose', 'diff', 'diff-files', 'diff-index', 'diff-tree', 'difftool',
    'fast-export', 'fast-import', 'fetch', 'fetch-pack', 'filter-branch', 'fmt-merge-msg', 'for-each-ref',
    'format-patch', 'fsck', 'gc', 'grep', 'hash-object', 'help', 'hook', 'index-pack', 'init', 'init-db',
    'interpret-trailers', 'lfs', 'log', 'ls-files', 'ls-remote', 'ls-tree', 'mailinfo', 'mailsplit',
    'maintenance', 'merge', 'merge-base', 'merge-file', 'merge-index', 'merge-tree', 'mergetool', 'mktag',
    'mktree', 'multi-pack-index', 'mv', 'name-rev', 'notes', 'pack-objects', 'pack-refs', 'patch-id', 'prune',
    'prune-packed', 'pull', 'range-diff', 'read-tree', 'rebase', 'reflog', 'refs', 'remote', 'repack', 'replace',
    'replay', 'request-pull', 'rerere', 'reset', 'restore', 'rev-list', 'rev-parse', 'revert', 'rm', 'shortlog',
    'show', 'show-branch', 'show-index', 'show-ref', 'sparse-checkout', 'stage', 'stash', 'status', 'stripspace',
    'submodule', 'subtree', 'switch', 'symbolic-ref', 'tag', 'unpack-file', 'unpack-objects', 'update-index',
    'update-ref', 'update-server-info', 'var', 'verify-commit', 'verify-pack', 'verify-tag', 'version',
    'whatchanged', 'worktree', 'write-tree'
)
$firstGit = [regex]::Match($cmdText, $gitInvocationPattern)
if (-not $isGitPush -and -not $gitAliasPush -and $firstGit.Success) {
    $gitSubcommand = $firstGit.Groups['subcommand'].Value.ToLowerInvariant()
    $gitConfig = Join-Path $cwd '.git/config'
    if (Test-Path -LiteralPath $gitConfig -PathType Leaf) {
        $gitConfigText = [IO.File]::ReadAllText($gitConfig)
        $aliasMatch = [regex]::Match($gitConfigText, '(?ims)^\[alias\](?<body>[^\[]*)')
        if ($aliasMatch.Success -and
            $aliasMatch.Groups['body'].Value -match "(?im)^\s*$([regex]::Escape($gitSubcommand))\s*=\s*[^\r\n]*\bpush\b") {
            $gitAliasPush = $true
        }
    }
}
$isGitPush = $isGitPush -or $gitAliasPush
# A later "push" word counts unless the segment's subcommand cannot push ("git stash push",
# a commit message); subcommands that run commands count when they invoke git again.
foreach ($segment in [regex]::Split($cmdText, '[\r\n;&|]+')) {
    if ($isGitPush -or $segment -notmatch '(?i)\bgit\b.*\spush(?:\s|$)') { continue }
    $invocation = [regex]::Match($segment, $gitInvocationPattern)
    $subcommand = $invocation.Groups['subcommand'].Value.ToLowerInvariant()
    $isGitPush = -not $invocation.Success -or $subcommand -notin $knownGitSubcommands -or
        $subcommand -in @('lfs', 'subtree') -or
        ($subcommand -in @('bisect', 'filter-branch', 'rebase', 'submodule') -and [regex]::Matches($segment, '(?i)\bgit\b').Count -gt 1)
}
$isUnresolvedGitCommand = -not $isGitPush -and $firstGit.Success -and
    $firstGit.Groups['subcommand'].Value.ToLowerInvariant() -notin $knownGitSubcommands

$snapshot = Get-PropValue $toolArgs 'connectionSnapshot'
if ($null -eq $snapshot) { $snapshot = Get-PropValue $payload 'connectionSnapshot' }

$explicitSquadFlag = (Test-PropPresent -Obj $payload -Name 'squadManaged') -or (Test-PropPresent -Obj $payload -Name 'squad_managed')
$squadSkillScriptSignal = (-not $explicitSquadFlag) -and (Test-SquadSkillScriptCommand -Command ([string](Get-PropValue $toolArgs 'command')))
if ($squadSkillScriptSignal) {
    # Running a script from the installed squad skill is an unambiguous Squad signal for this session.
    $null = Write-SquadSessionMarker -LeaseRoot (Get-SquadHookLeaseRoot -HookPayload $payload) `
        -SessionId (Get-SquadHookSessionId -HookPayload $payload) -Signal 'squad-skill-script'
}
if (-not $squadSkillScriptSignal -and -not (Test-SquadManagedHookContext -HookPayload $payload)) {
    # No opinion outside Squad: an empty object keeps the host's own permission prompts.
    Write-Output '{}'
    exit 0
}

$shellName = 'powershell'
if ([string](Get-PropValue $payload 'toolName') -eq 'bash') { $shellName = 'bash' }
if (Test-SquadSecretPrintingCommand -Command ([string](Get-PropValue $toolArgs 'command')) -Shell $shellName) {
    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = 'Impactful-Action Gate (connection-secret-read-blocked): this command would print environment secrets into the session, which Squad sessions never allow. Read only the non-secret variable you need, for example $env:COPILOT_HOME, or list names with (Get-ChildItem Env:).Name (bash: compgen -e).' } | ConvertTo-Json -Compress)
    exit 0
}

$isImpactful = [bool]($cmdText -match $impactfulPattern -or $input_raw -match $impactfulPattern -or $isGitPush)

$provider = ''
$operation = ''
$purpose = 'work'
$cmdOwner = ''
$cmdRepo = ''
$cmdHost = if (-not [string]::IsNullOrWhiteSpace($env:GH_HOST)) { $env:GH_HOST } else { 'github.com' }
$cmdGitRemote = 'origin'
$cmdGitPushTargetsAmbiguous = $false
$cmdRepositorySelectorAmbiguous = $false
$cmdHostSelectorAmbiguous = $false
$cmdApiUnpinnedTarget = $false
$cmdRawHttpUnpinnedTarget = $false
$cmdOrg = ''
$cmdProject = ''
$cmdSiteUrl = ''
$cmdEndpointHost = ''
$cmdChannelId = ''
$cmdTenantId = ''
$cmdSubscriptionId = ''
$cmdResourceGroup = ''

# Local-only commands (version, help, config, local builds) reach no provider, and neither does
# HTTP that stays on this machine, so both are dropped before provider classification. Sign-in and
# account or default-repository switches stay classified: they change what later calls reach.
$localCliPattern = '(?i)(?<![\w.-])(?:gh\s+(?:--version|version|help|--help|completion|config|alias|extension(?!\s+exec)|browse)|az\s+(?:--version|version|--help|find|feedback|config|configure|extension|cache|account\s+(?:show|list)|bicep\s+(?!publish\b)[a-z-]+))(?![\w-])|(?<![\w.-])(?:gh|az|jira)(?:\s+[a-z][a-z-]*)*\s+--help(?=\s*(?:$|[;&|]))'
$classificationText = $cmdText -replace $localCliPattern, ' '
$httpHosts = @([regex]::Matches($cmdText, '(?i)https?://(?:[^@/\s"'']*@)?(?<host>\[[0-9a-f:.]+\]|[A-Za-z0-9.-]+)') | ForEach-Object { $_.Groups['host'].Value })
$loopbackHosts = '^(?i)(?:localhost|127(?:\.\d{1,3}){3}|\[::1\])$'
$loopbackOnlyHttp = $cmdText -cnotmatch '\s(?:-K|-x|--config|--input-file|--resolve|--connect-to|--proxy|--preproxy)(?:\s|=)' -and $(
    if ($httpHosts.Count -gt 0) { @($httpHosts | Where-Object { $_ -notmatch $loopbackHosts }).Count -eq 0 }
    else { $cmdText -match '(?i)\s["'']?(?:localhost|127\.0\.0\.1)(?::\d+)?(?:[/"'']|\s|$)' }
)
if ($loopbackOnlyHttp) {
    $classificationText = $classificationText -replace '(?i)(?<![\w.-])(?:curl|wget|Invoke-RestMethod|Invoke-WebRequest)(?![\w-])', ' '
}
if ($isGitPush) {
    $provider = 'github'
    $operation = 'write'
    $purpose = 'work'
    $pushRemoteMatch = [regex]::Match($cmdText, "(?i)\bgit$gitGlobalOptionsPattern\s+push(?:\s+--?[^\s]+)*\s+(?<remote>[^\s]+)")
    if ($pushRemoteMatch.Success) {
        $cmdGitRemote = [string]$pushRemoteMatch.Groups['remote'].Value
    }
    else {
        $cmdGitPushTargetsAmbiguous = $true
    }
    $gitConfigEnvironmentAmbiguous = (
        -not [string]::IsNullOrWhiteSpace($env:GIT_DIR) -or
        (-not [string]::IsNullOrWhiteSpace($env:GIT_CONFIG_GLOBAL) -and $env:GIT_CONFIG_GLOBAL -cne '/dev/null') -or
        (-not [string]::IsNullOrWhiteSpace($env:GIT_CONFIG_SYSTEM) -and $env:GIT_CONFIG_SYSTEM -cne '/dev/null') -or
        @(
            [Environment]::GetEnvironmentVariables().Keys |
                Where-Object {
                    [string]$_ -match '^GIT_CONFIG_KEY_\d+$' -and
                    [Environment]::GetEnvironmentVariable([string]$_) -match '(?i)^(?:remote\.|url\.|include(?:If)?\.|branch\..*pushRemote$)'
                }
        ).Count -gt 0
    )
    if ($cmdText -match '(?i)\bgit\b[^\r\n]*(?:-C(?:=|\s+)|--git-dir(?:=|\s+)|--config-env(?:=|\s+)|\s-c(?:=|\s+)|\s-o(?:=|\s+)|--push-option(?:=|\s+)|--repo(?:=|\s+))' -or
        $gitConfigEnvironmentAmbiguous) {
        $cmdGitPushTargetsAmbiguous = $true
    }
    if ($cmdText -match '(?i)(?:https?://(?:[^@\s]+@)?|ssh://(?:[^@\s]+@)?|git@)(?<host>[A-Za-z0-9.-]+)[:/](?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)(?:\.git)?(?:[\s"'']|$)') {
        $cmdHost = [string]$Matches['host']
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
} elseif ($isUnresolvedGitCommand) {
    $provider = 'github'
    $operation = 'write'
    $purpose = 'work'
    $cmdGitPushTargetsAmbiguous = $true
} elseif ($classificationText -match '(?i)\bgh\s+pr\s+(?<subcmd>create|edit|comment|review|merge|close|reopen|ready|lock|unlock|update-branch)\b') {
    $sub = $Matches['subcmd'].ToLowerInvariant()
    $provider = 'github'
    if ($sub -eq 'review' -and $cmdText -match '(?i)(?:--approve|-a)(?:\s*=\s*true)?(?:\s|$)') {
        $operation = 'approve'
        $purpose = 'approval'
    } elseif ($sub -eq 'merge') {
        $operation = if ($cmdText -match '(?i)\bpurpose\s*=\s*approval\b') { 'approve' } else { 'write' }
        $purpose = if ($cmdText -match '(?i)\bpurpose\s*=\s*approval\b') { 'approval' } else { 'work' }
    } else {
        $operation = 'write'
        $purpose = 'work'
    }
    if ($cmdText -match '(?i)(?:--repo|-R)\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
} elseif ($classificationText -match '(?i)\bgh\s+issue\s+(?<subcmd>create|edit|comment|close|reopen|lock|unlock|transfer|pin|unpin)\b') {
    $sub = $Matches['subcmd'].ToLowerInvariant()
    $provider = 'github'
    if ($sub -eq 'comment' -and $cmdText -match '(?i)(\bpurpose\s*=\s*approval\b|/approve\b|squad-approval-relay)') {
        $operation = 'approve'
        $purpose = 'approval'
    } elseif ($sub -eq 'comment' -and $cmdText -match '(?i)(\bpurpose\s*=\s*notify\b|Squad Watch Stop verdict)') {
        $operation = 'notify'
        $purpose = 'notify'
    } else {
        $operation = 'write'
        $purpose = 'work'
    }
    if ($cmdText -match '(?i)(?:--repo|-R)\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
} elseif ($classificationText -match '(?i)\bgh\s+') {
    $provider = 'github'
    $purpose = 'work'
    $explicitMethod = if ($cmdText -match '(?i)(?:--method(?:=|\s+)|-X(?:=|\s+)?)["'']?(?<method>GET|POST|PUT|PATCH|DELETE)\b') { $Matches['method'] } else { '' }
    $isApiFieldMutation = $cmdText -match '(?i)\bgh\s+api\b' -and
        $cmdText -match '(?i)(?:--field(?:=|\s+)|--raw-field(?:=|\s+)|--input(?:=|\s+)|-F\S*|-f\S*)'
    # An inline GraphQL query cannot change anything; a file, stdin or substituted query might.
    $isGraphqlRead = $cmdText -match '(?i)\bgh\s+api\s+(?:[^;&|]*\s)?graphql(?:\s|$)' -and
        $cmdText -match '(?i)(?:-f|-F|--field|--raw-field)(?:=|\s*)["'']?query=["'']?\s*(?:query\b|\{)' -and
        $cmdText -notmatch '(?i)\bmutation\b|=@|--input\b|\$\(|`(?!\$)'
    $isCommandMutation = $cmdText -match '(?i)\bgh\s+(?:workflow|release|repo|run|gist|codespace|label|secret|variable|project|cache|attestation|ruleset|ssh-key|gpg-key)\b[^\r\n]*\b(create|delete|edit|update|close|reopen|merge|fork|transfer|rerun|cancel|run|upload|archive|unarchive|rename|set|remove|add|sync|item-add|item-delete|item-edit|enable|disable|rebuild)\b'
    $isKnownRead = (
        $isGraphqlRead -or
        ($cmdText -match '(?i)\bgh\s+api\b' -and $explicitMethod -in @('', 'GET') -and -not $isApiFieldMutation) -or
        $cmdText -match '(?i)\bgh\s+auth\s+status\b' -or
        $cmdText -match '(?i)\bgh\s+(?:status|search)\b' -or
        $cmdText -match '(?i)\bgh\s+(?:pr|issue|workflow|release|repo|run|gist|codespace|label|secret|variable|project|cache|attestation|ruleset|ssh-key|gpg-key|org)\s+(?:list|view|status|diff|checks|checkout|watch|download|clone|show|verify|get|search|export|item-list|field-list|logs|ports)\b'
    )
    $operation = if (-not $isGraphqlRead -and ($explicitMethod -cin @('POST', 'PUT', 'PATCH', 'DELETE') -or $isApiFieldMutation -or $isCommandMutation)) { 'write' }
    elseif ($isKnownRead) { 'read' }
    else { 'write' }
    if ($cmdText -match '(?i)\brepos/(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+)(?:/|\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
    elseif ($cmdText -match '(?i)\bgh\s+repo\s+create\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
    if ($cmdText -match '(?i)(?:--repo|-R)\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
    if ($cmdText -match '(?i)(?:--hostname(?:=|\s+))(?<host>[A-Za-z0-9.-]+)') {
        $cmdHost = [string]$Matches['host']
    }
    if ($cmdText -match '(?i)https?://(?<host>[A-Za-z0-9.-]+)[^\s"'']*') {
        $cmdHost = [string]$Matches['host']
    }
    if ($cmdText -match '(?i)\bgh\s+api\b') {
        $cmdApiUnpinnedTarget = -not (
            $cmdText -match '(?i)(?:/|\s)repos/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+(?:/|\s|$)' -or
            $cmdText -match '(?i)(?:/|\s)repos/\{owner\}/\{repo\}(?:/|\s|$)'
        )
    }
} elseif ($classificationText -match '(?i)\baz\s+(boards|repos|devops)\b') {
    $provider = 'azure-devops'
    $azureDevOpsPrefix = ($cmdText -split '(?i)\s+--?[A-Za-z]', 2)[0]
    $operation = if ($azureDevOpsPrefix -match '(?i)\b(?:list|show|view|get|query|search|status|exists)\b') { 'read' } else { 'write' }
    $purpose = 'work'
    if ($cmdText -match '(?i)--org(?:anization)?\s+["'']?(?:https?://dev\.azure\.com/)?(?<org>[A-Za-z0-9._-]+?)/?["'']?(?:\s|$)') {
        $cmdOrg = [string]$Matches['org']
    }
    if ($cmdText -match '(?i)(?:--project|-p)\s+["'']?(?<proj>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdProject = [string]$Matches['proj']
    }
} elseif ($classificationText -match '(?i)\baz\s+(?!boards\b|repos\b|devops\b)[a-zA-Z-]+') {
    $provider = 'azure'
    $azMethod = if ($cmdText -match '(?i)(?:--method(?:=|\s+))["'']?(?<method>GET|HEAD|POST|PUT|PATCH|DELETE)\b') { $Matches['method'].ToUpperInvariant() } else { '' }
    $operation = if ($cmdText -match '(?i)\baz\s+rest\b') {
        if ($azMethod -cin @('', 'GET', 'HEAD')) { 'read' } else { 'write' }
    }
    elseif (($cmdText -split '(?i)\s+--?[A-Za-z]', 2)[0] -match '(?i)\b(?:list|show|view|get|query|search|status|exists|validate|what-if)\b') { 'read' }
    else { 'write' }
    $purpose = 'work'
    if ($cmdText -match '(?i)--subscription\s+["'']?(?<sub>[A-Za-z0-9-]+?)["'']?(?:\s|$)') {
        $cmdSubscriptionId = [string]$Matches['sub']
    }
    if ($cmdText -match '(?i)--tenant\s+["'']?(?<tenant>[A-Za-z0-9.-]+?)["'']?(?:\s|$)') {
        $cmdTenantId = [string]$Matches['tenant']
    }
    if ($cmdText -match '(?i)(?:--resource-group|-g)\s+["'']?(?<group>[A-Za-z0-9._()-]+?)["'']?(?:\s|$)') {
        $cmdResourceGroup = [string]$Matches['group']
    }
    if ($cmdText -match '(?i)/subscriptions/(?<subscription>[A-Za-z0-9._-]+)') {
        $cmdSubscriptionId = [string]$Matches['subscription']
    }
    if ($cmdText -match '(?i)/resourceGroups/(?<group>[A-Za-z0-9._()-]+)') {
        $cmdResourceGroup = [string]$Matches['group']
    }
} elseif ($classificationText -match '(?i)\bjira\s+issue\s+(create|edit|delete|comment|move|transition|assign|unassign)\b') {
    $provider = 'jira'
    $operation = 'write'
    $purpose = 'work'
    if ($cmdText -match '(?i)(?:--project|-p)\s+["'']?(?<proj>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdProject = [string]$Matches['proj']
    }
    if ($cmdText -match '(?i)(?:--server|--site|-s)\s+["'']?(?<site>https?://[^\s"'']+)["'']?') {
        $siteUri = $null
        $siteValue = [string]$Matches['site']
        if ([Uri]::TryCreate($siteValue, [UriKind]::Absolute, [ref]$siteUri)) {
            $cmdSiteUrl = $siteUri.Host
        }
        else {
            $cmdSiteUrl = $siteValue
        }
    }
} elseif ($classificationText -match '(?i)\bjira\s+issue\s+') {
    $provider = 'jira'
    $operation = if ($cmdText -match '(?i)\b(?:list|view|show|get|search)\b') { 'read' } else { 'write' }
    $purpose = 'work'
} elseif ($classificationText -match '(?i)\b(Invoke-RestMethod|Invoke-WebRequest|curl|wget)\b' -and $cmdText -match '(?i)https?://(?<host>[A-Za-z0-9.-]+)' -and $cmdText -match '(?i)(webhook|hooks\.|notify|\bpurpose\s*=\s*notify\b)') {
    $provider = 'webhook'
    $operation = 'notify'
    $purpose = 'notify'
    $cmdEndpointHost = [string]$Matches['host']
    $webhookUri = $null
    $webhookUrlMatch = [regex]::Match($cmdText, '(?i)https?://[^\s"'']+')
    if ([Uri]::TryCreate($webhookUrlMatch.Value, [UriKind]::Absolute, [ref]$webhookUri)) {
        $channelQuery = [regex]::Match($webhookUri.Query, '(?i)(?:^|[?&])channelId=(?<channel>[^&]+)')
        if ($channelQuery.Success) { $cmdChannelId = [Uri]::UnescapeDataString($channelQuery.Groups['channel'].Value) }
        else {
            $segments = @($webhookUri.AbsolutePath -split '/' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($segments.Count -gt 0) { $cmdChannelId = [Uri]::UnescapeDataString($segments[-1]) }
        }
    }
} elseif ($classificationText -match '(?i)\b(Invoke-RestMethod|Invoke-WebRequest|curl|wget)\b' -and $cmdText -match '(?i)https?://(?<host>[A-Za-z0-9.-]+)') {
    $httpHost = [string]$Matches['host']
    $httpMethod = if ($cmdText -match '(?i)(?:(?:-Method|--request)(?:=|\s+)|-X(?:=|\s+)?)["'']?(?<method>GET|HEAD|POST|PUT|PATCH|DELETE)\b') { $Matches['method'].ToUpperInvariant() }
    elseif ($cmdText -match '(?i)(?:--data(?:-raw|-binary)?|--post-data(?:=|\s+)|--post-file(?:=|\s+)|--body-data(?:=|\s+)|--body-file(?:=|\s+)|--json|-d\S*|-F\S*|--form|--form-string|-T\S*|--upload-file)') { 'POST' }
    else { 'GET' }
    $repoPath = [regex]::Match($cmdText, '(?i)/(?:api/v3/)?repos/(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+)')
    if ($httpHost -eq 'api.github.com' -or $httpHost -eq 'github.com' -or $repoPath.Success) {
        $provider = 'github'
        $operation = if ($httpMethod -in @('POST', 'PUT', 'PATCH', 'DELETE')) { 'write' } else { 'read' }
        $purpose = 'work'
        $cmdHost = if ($httpHost -eq 'api.github.com') { 'github.com' } else { $httpHost }
        if ($repoPath.Success) {
            $cmdOwner = $repoPath.Groups['owner'].Value
            $cmdRepo = $repoPath.Groups['repo'].Value
        }
        else {
            $cmdApiUnpinnedTarget = $true
        }
    }
    elseif ($httpHost -ceq 'management.azure.com') {
        $provider = 'azure'
        $operation = if ($httpMethod -in @('POST', 'PUT', 'PATCH', 'DELETE')) { 'write' } else { 'read' }
        $purpose = 'work'
        $subscriptionMatch = [regex]::Match($cmdText, '(?i)/subscriptions/(?<subscription>[A-Za-z0-9._-]+)')
        $resourceGroupMatch = [regex]::Match($cmdText, '(?i)/resourceGroups/(?<group>[A-Za-z0-9._()-]+)')
        if ($subscriptionMatch.Success) { $cmdSubscriptionId = $subscriptionMatch.Groups['subscription'].Value }
        if ($resourceGroupMatch.Success) { $cmdResourceGroup = $resourceGroupMatch.Groups['group'].Value }
    }
    elseif ($httpHost -match '(?i)\.atlassian\.net$') {
        $provider = 'jira'
        $operation = if ($httpMethod -in @('POST', 'PUT', 'PATCH', 'DELETE')) { 'write' } else { 'read' }
        $purpose = 'work'
        $cmdSiteUrl = $httpHost
        $issueMatch = [regex]::Match($cmdText, '(?i)/issue/(?<key>[A-Z][A-Z0-9_]{1,31})-[0-9]+')
        if ($issueMatch.Success) { $cmdProject = $issueMatch.Groups['key'].Value }
    }
    else {
        $provider = 'generic-mcp'
        $operation = if ($httpMethod -in @('POST', 'PUT', 'PATCH', 'DELETE')) { 'write' } else { 'read' }
        $purpose = 'work'
        $cmdRawHttpUnpinnedTarget = $true
    }
} elseif ($classificationText -match '(?i)\b(Invoke-RestMethod|Invoke-WebRequest|curl|wget)\b' -and
    $cmdText -match '(?i)(?:--config|-K|--input-file|-i|--method|--request|-X|--data|--post-data|--post-file|--body-data|--body-file|--form|--upload-file|-d|-F|-T|-Method)') {
    $provider = 'generic-mcp'
    $operation = 'write'
    $purpose = 'work'
    $cmdRawHttpUnpinnedTarget = $true
}

if ([string]::IsNullOrWhiteSpace($provider)) {
    $provider = ([string](Get-PropValue $toolArgs 'provider')).Trim().ToLowerInvariant()
}
if ($provider -eq 'github' -and
    ($cmdText -match '(?i)\bgh\s+auth\s+token\b' -or
        $cmdText -match '(?i)\bgh\s+auth\s+status\b[^\r\n]*(?:--show-token|-t)(?:\s*=\s*true)?(?:\s|$)')) {
    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = 'Impactful-Action Gate (connection-secret-read-blocked): token-value reads are never authorized by a Squad connection binding.' } | ConvertTo-Json -Compress)
    exit 0
}
if ($provider -in @('github', 'azure', 'azure-devops', 'jira', 'webhook', 'custom-connector', 'generic-mcp') -and
    $cmdText -match '(?i)(?:^|\s)(?:GH_REPO|GH_HOST|GIT_DIR|GIT_CONFIG_GLOBAL|GIT_CONFIG_SYSTEM|GIT_CONFIG_COUNT|GIT_CONFIG_KEY_\d+|GIT_CONFIG_VALUE_\d+|GIT_CONFIG_PARAMETERS)=') {
    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = 'Impactful-Action Gate (connection-target-environment-ambiguous): command-local provider/Git environment assignments must not alter target resolution.' } | ConvertTo-Json -Compress)
    exit 0
}
if ([string]::IsNullOrWhiteSpace($operation) -and
    [string](Get-PropValue $toolArgs 'operation') -cin @('read', 'write', 'approve', 'notify', 'diagnose')) {
    $operation = ([string](Get-PropValue $toolArgs 'operation')).Trim().ToLowerInvariant()
}
if ([string]::IsNullOrWhiteSpace($cmdSubscriptionId)) { $cmdSubscriptionId = [string](Get-PropValue $toolArgs 'subscriptionId') }
if ([string]::IsNullOrWhiteSpace($cmdTenantId)) { $cmdTenantId = [string](Get-PropValue $toolArgs 'tenantId') }
if ([string]::IsNullOrWhiteSpace($cmdResourceGroup)) { $cmdResourceGroup = [string](Get-PropValue $toolArgs 'resourceGroup') }

if ($cmdText -match '(?i)\bpurpose\s*=\s*(?<p>work|approval|notify)\b') {
    $purpose = $Matches['p'].ToLowerInvariant()
}

$providerInvocationCount = [regex]::Matches(
    $classificationText,
    '(?i)(?:^|[\s;&|])(?:gh|az|jira|curl|wget|Invoke-RestMethod|Invoke-WebRequest)(?:\s|$)'
).Count
if ((-not [string]::IsNullOrWhiteSpace($provider) -or $providerInvocationCount -gt 1) -and
    $cmdText -match '(?:&&|\|\||;|\r?\n|(?<!\|)\|(?!\|)|(?:^|\s)&(?:\s|$))') {
    Write-Output (@{
        permissionDecision = 'deny'
        permissionDecisionReason = 'Impactful-Action Gate (connection-command-ambiguous): chained or piped provider commands are not atomically target-verifiable; split the command into one provider invocation.'
    } | ConvertTo-Json -Compress)
    exit 0
}
if (-not [string]::IsNullOrWhiteSpace($provider) -and
    (($cmdText -match '(?i)\b(?:curl|wget|Invoke-RestMethod|Invoke-WebRequest)\b' -and [regex]::Matches($cmdText, '(?i)https?://').Count -ne 1) -or
        ($cmdText -match '(?i)\bgh\s+api\b' -and [regex]::Matches($cmdText, '(?i)https?://').Count -gt 1))) {
    Write-Output (@{
        permissionDecision = 'deny'
        permissionDecisionReason = 'Impactful-Action Gate (connection-command-ambiguous): provider commands must contain exactly one canonical URL target.'
    } | ConvertTo-Json -Compress)
    exit 0
}

if ($provider -eq 'github') {
    $repoOptionMatches = [regex]::Matches(
        $cmdText,
        '(?i)(?:--repo(?:=|\s+)|-R(?:=|\s+)?)["'']?(?<repoValue>[A-Za-z0-9._/-]+?)["'']?(?:\s|$)'
    )
    if ($repoOptionMatches.Count -gt 1) { $cmdRepositorySelectorAmbiguous = $true }
    if ($repoOptionMatches.Count -gt 0) {
        # Windows PowerShell 5.1 silently returns nothing for a negative index on a MatchCollection.
        $repoParts = @([string]$repoOptionMatches[$repoOptionMatches.Count - 1].Groups['repoValue'].Value -split '/')
        if ($repoParts.Count -eq 2) {
            $cmdOwner = $repoParts[0]
            $cmdRepo = $repoParts[1]
        }
        elseif ($repoParts.Count -eq 3) {
            $cmdHost = $repoParts[0]
            $cmdOwner = $repoParts[1]
            $cmdRepo = $repoParts[2]
        }
    }
    $hostOptionMatches = [regex]::Matches($cmdText, '(?i)(?:--hostname(?:=|\s+))(?<host>[A-Za-z0-9.-]+)')
    if ($hostOptionMatches.Count -gt 1) { $cmdHostSelectorAmbiguous = $true }
    if ($hostOptionMatches.Count -gt 0) {
        $cmdHost = [string]$hostOptionMatches[$hostOptionMatches.Count - 1].Groups['host'].Value
    }
    elseif ($cmdText -match '(?i)\bgh\s+api\b' -and $cmdText -match '(?i)https?://(?<host>[A-Za-z0-9.-]+)[^\s"'']*') {
        $cmdHost = [string]$Matches['host']
    }
}

if ($provider -eq 'github' -and ([string]::IsNullOrWhiteSpace($cmdOwner) -or [string]::IsNullOrWhiteSpace($cmdRepo))) {
    if (-not $isGitPush -and -not [string]::IsNullOrWhiteSpace($env:GH_REPO)) {
        $repoParts = @($env:GH_REPO -split '/')
        if ($repoParts.Count -eq 2) {
            $cmdOwner = $repoParts[0]
            $cmdRepo = $repoParts[1]
        }
        elseif ($repoParts.Count -eq 3) {
            $cmdHost = $repoParts[0]
            $cmdOwner = $repoParts[1]
            $cmdRepo = $repoParts[2]
        }
    }
    $gitConfig = Join-Path $cwd '.git/config'
    if (([string]::IsNullOrWhiteSpace($cmdOwner) -or [string]::IsNullOrWhiteSpace($cmdRepo)) -and
        (Test-Path -LiteralPath $gitConfig -PathType Leaf)) {
        $effectivePushUrls = @()
        if ($isGitPush -and $cmdGitRemote -cmatch '^[A-Za-z0-9._-]+$' -and (Get-Command git -ErrorAction SilentlyContinue)) {
            $gitOutput = @(& git -C $cwd remote get-url --push --all $cmdGitRemote 2>$null)
            if ($LASTEXITCODE -eq 0) {
                $effectivePushUrls = @($gitOutput | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            }
        }
        if ($effectivePushUrls.Count -eq 0) {
            $gitRemoteText = [IO.File]::ReadAllText($gitConfig)
            $escapedRemote = [regex]::Escape($cmdGitRemote)
            $remoteBlockMatch = [regex]::Match($gitRemoteText,
                '(?ms)^\[remote\s+"' + $escapedRemote + '"\](?<body>[^\[]*)')
            if ($remoteBlockMatch.Success) {
                $remoteBody = $remoteBlockMatch.Groups['body'].Value
                $effectivePushUrls = @(
                    [regex]::Matches($remoteBody, '(?im)^\s*pushurl\s*=\s*(?<url>[^\r\n]+)\r?$') |
                        ForEach-Object { $_.Groups['url'].Value.Trim() }
                )
                if ($effectivePushUrls.Count -eq 0) {
                    $urlMatch = [regex]::Match($remoteBody, '(?im)^\s*url\s*=\s*(?<url>[^\r\n]+)\r?$')
                    if ($urlMatch.Success) { $effectivePushUrls = @($urlMatch.Groups['url'].Value.Trim()) }
                }
            }
        }
        $effectiveTargetCandidates = @(
            foreach ($pushUrl in $effectivePushUrls) {
                $urlMatch = [regex]::Match($pushUrl,
                    '^(?:https?://(?:[^@/]+@)?|ssh://(?:[^@/]+@)?|git@)(?<host>[A-Za-z0-9.-]+)[:/](?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)(?:\.git)?$')
                if ($urlMatch.Success) {
                    "$($urlMatch.Groups['host'].Value.ToLowerInvariant())/$($urlMatch.Groups['owner'].Value.ToLowerInvariant())/$($urlMatch.Groups['repo'].Value.ToLowerInvariant())"
                }
            }
        )
        $effectiveTargets = @($effectiveTargetCandidates | Sort-Object -Unique)
        if ($effectiveTargets.Count -eq 1) {
            $targetParts = $effectiveTargets[0] -split '/', 3
            $cmdHost = $targetParts[0]
            $cmdOwner = $targetParts[1]
            $cmdRepo = $targetParts[2]
        }
        elseif ($isGitPush) {
            $cmdGitPushTargetsAmbiguous = $true
        }
    }
}

$requestedBindingId = [string](Get-PropValue $toolArgs 'connectionBindingId')
if ([string]::IsNullOrWhiteSpace($requestedBindingId)) { $requestedBindingId = [string](Get-PropValue $toolArgs 'bindingId') }
if ([string]::IsNullOrWhiteSpace($requestedBindingId)) { $requestedBindingId = [string](Get-PropValue $payload 'connectionBindingId') }
if ([string]::IsNullOrWhiteSpace($requestedBindingId)) { $requestedBindingId = [string](Get-PropValue $payload 'bindingId') }
if ([string]::IsNullOrWhiteSpace($requestedBindingId)) { $requestedBindingId = [string]$env:HVE_SQUAD_CONNECTION_BINDING }
if ([string]::IsNullOrWhiteSpace($requestedBindingId) -and $null -ne $snapshot) {
    $requestedBindingId = [string](Get-PropValue $snapshot 'bindingId')
}

$memberContext = Get-TrustedSquadMemberContext -HookPayload $payload -RepoRoot $cwd -Provider $provider
if (-not $memberContext.Ok) {
    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-member-context-invalid): $($memberContext.Error)" } | ConvertTo-Json -Compress)
    exit 0
}

$boundTargetSummary = ''
# Bindings gate external writes. A shell read keeps the host's flow, as before this hook checked
# reads, unless the call pins a binding itself.
$unpinnedRead = $operation -eq 'read' -and [string]::IsNullOrWhiteSpace($requestedBindingId) -and $null -eq $snapshot
if (-not $unpinnedRead -and
    (-not [string]::IsNullOrWhiteSpace($provider) -or -not [string]::IsNullOrWhiteSpace($requestedBindingId) -or $null -ne $snapshot)) {
    $candidateEntries = New-Object 'System.Collections.Generic.List[object]'
    if (-not [string]::IsNullOrWhiteSpace($memberContext.MemberName)) {
        [void]$candidateEntries.Add(@{
            Path = (Join-Path $cwd ".copilot-tracking/squad/members/$($memberContext.MemberName)/connections.json")
            Scope = 'member'
        })
    }
    if (-not [string]::IsNullOrWhiteSpace($cwd)) {
        [void]$candidateEntries.Add(@{ Path = (Join-Path $cwd '.copilot-tracking/squad/connections.json'); Scope = 'squad' })
        [void]$candidateEntries.Add(@{ Path = (Join-Path $cwd '.copilot-tracking/squad/workspace-connections.json'); Scope = 'workspace' })
    }

    $resolvedBinding = $null
    $canonicalFailures = $null
    foreach ($entry in $candidateEntries) {
        $cPath = [string]$entry.Path
        if (-not (Test-Path -LiteralPath $cPath -PathType Leaf)) { continue }
        $rawConn = Get-Content -LiteralPath $cPath -Raw -Encoding UTF8
        if ($rawConn -match '(?i)(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,}|Basic\s+[A-Za-z0-9+/=]{16,})') {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-secret-detected): active connections file '$cPath' contains an inline secret." } | ConvertTo-Json -Compress)
            exit 0
        }
        $connDoc = $null
        try { $connDoc = $rawConn | ConvertFrom-Json } catch { $connDoc = $null }
        if ($connDoc -is [Collections.IDictionary]) {
            $documentBindings = $connDoc['bindings']
        }
        else {
            $bindingsProperty = if ($null -ne $connDoc) { $connDoc.PSObject.Properties['bindings'] }
            $documentBindings = $null
            if ($null -ne $bindingsProperty) { $documentBindings = $bindingsProperty.Value }
        }
        if ($null -eq $connDoc -or [string](Get-PropValue $connDoc 'schemaVersion') -ne '1.0' -or
            [string](Get-PropValue $connDoc 'scope') -cne [string]$entry.Scope -or
            $documentBindings -isnot [array]) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): active connections file '$cPath' failed schema validation." } | ConvertTo-Json -Compress)
            exit 0
        }
        $connectionModule = @(
            (Join-Path $PSScriptRoot '../../skills/squad/scripts/SquadConnectionBinding.psm1'),
            (Join-Path $PSScriptRoot '../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1'),
            (Join-Path $PSScriptRoot 'runtime/SquadConnectionBinding.psm1')
        ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if ([string]::IsNullOrWhiteSpace([string]$connectionModule)) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = 'Impactful-Action Gate (connection-schema-validator-unavailable): the shipped Squad connection schema validator is missing.' } | ConvertTo-Json -Compress)
            exit 0
        }
        if ($null -eq $canonicalFailures) {
            $canonicalFailures = Get-GateCanonicalSchemaFailure -ModulePath $connectionModule -Entries $candidateEntries.ToArray()
        }
        if ($canonicalFailures.ContainsKey($cPath)) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = $canonicalFailures[$cPath] } | ConvertTo-Json -Compress)
            exit 0
        }
        $documentKeys = if ($connDoc -is [Collections.IDictionary]) { @($connDoc.Keys) } else { @($connDoc.PSObject.Properties | ForEach-Object Name) }
        if (@($documentKeys | Where-Object { [string]$_ -notin @('schemaVersion', 'scope', 'defaultBindings', 'bindings') }).Count -gt 0) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): active connections file '$cPath' has unexpected top-level fields." } | ConvertTo-Json -Compress)
            exit 0
        }
        $allBindings = @($documentBindings)
        foreach ($bItem in $allBindings) {
            $bindingKeys = if ($bItem -is [Collections.IDictionary]) { @($bItem.Keys) } else { @($bItem.PSObject.Properties | ForEach-Object Name) }
            if (@($bindingKeys | Where-Object {
                        [string]$_ -notin @('bindingId', 'provider', 'serverId', 'target', 'authRef', 'allowedRoles', 'allowedConnectors', 'allowedOperations', 'isolationMode', 'status', 'metadata')
                    }).Count -gt 0) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): a binding in '$cPath' has unexpected fields." } | ConvertTo-Json -Compress)
                exit 0
            }
            $bIdCheck = [string](Get-PropValue $bItem 'bindingId')
            $bAuthRef = [string](Get-PropValue $bItem 'authRef')
            if ([string]::IsNullOrWhiteSpace($bIdCheck) -or [string]::IsNullOrWhiteSpace($bAuthRef) -or $bAuthRef -notmatch '^[A-Za-z0-9._:-]{1,128}$') {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): active connections file '$cPath' contains an invalid binding or authRef." } | ConvertTo-Json -Compress)
                exit 0
            }
            $bProviderCheck = [string](Get-PropValue $bItem 'provider')
            $requiredTargetKeys = @{
                'azure-devops' = @('organization', 'project')
                'github' = @('host', 'account', 'repository', 'purpose')
                'jira' = @('site', 'projectKey')
                'azure' = @('tenantId', 'subscriptionId')
                'webhook' = @('endpointHost', 'channelId', 'purpose')
                'custom-connector' = @('connectorId', 'endpointNamespace', 'targetId')
                'generic-mcp' = @('serverName', 'endpointNamespace', 'targetScope')
                'reference-mock' = @('namespace', 'targetId')
            }
            $optionalTargetKeys = @{
                'azure-devops' = @('tenant', 'repository')
                'github' = @()
                'jira' = @('account')
                'azure' = @('resourceGroup', 'environment')
                'webhook' = @()
                'custom-connector' = @()
                'generic-mcp' = @('resourceId')
                'reference-mock' = @('tenant')
            }
            $bindingTarget = Get-PropValue $bItem 'target'
            if ($bProviderCheck -notin $requiredTargetKeys.Keys -or
                [string]::IsNullOrWhiteSpace([string](Get-PropValue $bItem 'serverId')) -or
                $null -eq $bindingTarget -or
                @($requiredTargetKeys[$bProviderCheck] | Where-Object {
                        [string]::IsNullOrWhiteSpace([string](Get-PropValue $bindingTarget ([string]$_)))
                    }).Count -gt 0) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): binding '$bIdCheck' is missing required identity or target fields." } | ConvertTo-Json -Compress)
                exit 0
            }
            $targetKeys = if ($bindingTarget -is [Collections.IDictionary]) { @($bindingTarget.Keys) } else { @($bindingTarget.PSObject.Properties | ForEach-Object Name) }
            $allowedTargetKeys = @($requiredTargetKeys[$bProviderCheck]) + @($optionalTargetKeys[$bProviderCheck])
            if (@($targetKeys | Where-Object { [string]$_ -notin $allowedTargetKeys }).Count -gt 0) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): binding '$bIdCheck' has unexpected target fields." } | ConvertTo-Json -Compress)
                exit 0
            }
            if ($bItem -is [Collections.IDictionary]) {
                $rawBindingOperations = $bItem['allowedOperations']
                $rawBindingRoles = $bItem['allowedRoles']
            }
            else {
                $rawBindingOperations = $bItem.PSObject.Properties['allowedOperations'].Value
                $rawBindingRoles = $bItem.PSObject.Properties['allowedRoles'].Value
            }
            $bindingOperations = @($rawBindingOperations) | ForEach-Object { [string]$_ }
            $bindingRoles = @($rawBindingRoles) | ForEach-Object { [string]$_ }
            $bindingIsolationMode = [string](Get-PropValue $bItem 'isolationMode')
            if ($rawBindingOperations -isnot [array] -or $rawBindingRoles -isnot [array] -or
                $bindingOperations.Count -eq 0 -or
                @($bindingOperations | Where-Object { $_ -notin @('read', 'write', 'approve', 'notify', 'diagnose') }).Count -gt 0 -or
                $bindingRoles.Count -eq 0 -or
                (-not [string]::IsNullOrWhiteSpace($bindingIsolationMode) -and $bindingIsolationMode -notin @('strict', 'legacy-single-target'))) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): binding '$bIdCheck' has invalid allowedRoles, allowedOperations, or isolationMode." } | ConvertTo-Json -Compress)
                exit 0
            }
            if ($bindingIsolationMode -ceq 'legacy-single-target' -and
                @($bindingOperations | Where-Object { $_ -cin @('write', 'approve', 'notify') }).Count -gt 0) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): legacy binding '$bIdCheck' cannot authorize mutating operations." } | ConvertTo-Json -Compress)
                exit 0
            }
        }

        $matchesList = @($allBindings)
        if (-not [string]::IsNullOrWhiteSpace($requestedBindingId)) {
            $matchesList = @($matchesList | Where-Object { [string](Get-PropValue $_ 'bindingId') -eq $requestedBindingId })
        } elseif (-not [string]::IsNullOrWhiteSpace($provider)) {
            $matchesList = @($matchesList | Where-Object { [string](Get-PropValue $_ 'provider') -eq $provider })
            if ($matchesList.Count -gt 0 -and $provider -in @('github', 'webhook')) {
                $pFiltered = @($matchesList | Where-Object {
                    $tObj = Get-PropValue $_ 'target'
                    $tPurp = [string](Get-PropValue $tObj 'purpose')
                    $tPurp -eq $purpose -or ($provider -eq 'github' -and $purpose -eq 'notify' -and $tPurp -eq 'work')
                })
                if ($pFiltered.Count -gt 0) { $matchesList = $pFiltered }
            }
            if ($matchesList.Count -gt 1) {
                $defBindings = Get-PropValue $connDoc 'defaultBindings'
                $defProviders = Get-PropValue $defBindings 'providers'
                $defId = [string](Get-PropValue $defProviders $provider)
                if (-not [string]::IsNullOrWhiteSpace($defId)) {
                    $dFiltered = @($matchesList | Where-Object { [string](Get-PropValue $_ 'bindingId') -eq $defId })
                    if ($dFiltered.Count -eq 1) { $matchesList = $dFiltered }
                }
            }
        }

        if ($matchesList.Count -gt 1) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-ambiguous): multiple bindings matched provider '$provider' in '$cPath'." } | ConvertTo-Json -Compress)
            exit 0
        }
        if ($matchesList.Count -eq 1) {
            $resolvedBinding = $matchesList[0]
            break
        }
    }

    if ($null -eq $resolvedBinding -and (-not [string]::IsNullOrWhiteSpace($requestedBindingId) -or $null -ne $snapshot)) {
        if (-not [string]::IsNullOrWhiteSpace($provider) -and $operation -in @('write', 'approve', 'notify')) {
            Write-ConnectionSetupDecision -HookPayload $payload -Provider $provider -Operation $operation `
                -TargetSummary 'target=<confirm command target in setup>'
        }
        Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-not-found): binding '$requestedBindingId' does not exist in active connections.json." } | ConvertTo-Json -Compress)
        exit 0
    }

    $activeObj = $resolvedBinding
    if ($null -ne $activeObj) {
        $bId = [string](Get-PropValue $activeObj 'bindingId')
        $bProvider = [string](Get-PropValue $activeObj 'provider')
        $bServerId = [string](Get-PropValue $activeObj 'serverId')
        $bStatus = [string](Get-PropValue $activeObj 'status')
        if ([string]::IsNullOrWhiteSpace($bStatus)) { $bStatus = 'active' }
        if ($bStatus -in @('pending-connection-binding-298', 'target-specific-pending-298')) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (pending-connection-binding-298): binding '$bId' has non-active status '$bStatus'." } | ConvertTo-Json -Compress)
            exit 0
        }
        if ($bStatus -ne 'active') {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-disabled): binding '$bId' has status '$bStatus'." } | ConvertTo-Json -Compress)
            exit 0
        }

        $bTarget = Get-PropValue $activeObj 'target'
        $boundAuthRef = [string](Get-PropValue $activeObj 'authRef')
        $effectiveAuthRef = [string](Get-PropValue $toolArgs 'authRef')
        if (-not [string]::IsNullOrWhiteSpace($effectiveAuthRef) -and $effectiveAuthRef -cne $boundAuthRef) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-auth-reference-drift): command credential reference '$effectiveAuthRef' does not match binding '$bId' authRef '$boundAuthRef'." } | ConvertTo-Json -Compress)
            exit 0
        }
        if (-not [string]::IsNullOrWhiteSpace($provider) -and -not [string]::IsNullOrWhiteSpace($bProvider) -and $bProvider -ne $provider) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): binding '$bId' provider '$bProvider' does not match command provider '$provider'." } | ConvertTo-Json -Compress)
            exit 0
        }

        if ($provider -eq 'github' -or $bProvider -eq 'github') {
            $tHost = [string](Get-PropValue $bTarget 'host')
            $tOwner = [string](Get-PropValue $bTarget 'account')
            if ([string]::IsNullOrWhiteSpace($tOwner)) { $tOwner = [string](Get-PropValue $bTarget 'owner') }
            $tRepo = [string](Get-PropValue $bTarget 'repository')
            $tPurpose = [string](Get-PropValue $bTarget 'purpose')
            if ([string]::IsNullOrWhiteSpace($tPurpose)) { $tPurpose = 'work' }
            if ($cmdGitPushTargetsAmbiguous -or
                $cmdRepositorySelectorAmbiguous -or
                $cmdHostSelectorAmbiguous -or
                $cmdApiUnpinnedTarget -or
                [string]::IsNullOrWhiteSpace($cmdOwner) -or [string]::IsNullOrWhiteSpace($cmdRepo) -or
                -not [string]::Equals($tHost, $cmdHost, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tOwner, $cmdOwner, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tRepo, $cmdRepo, [System.StringComparison]::OrdinalIgnoreCase) -or
                (-not [string]::IsNullOrWhiteSpace($purpose) -and
                    -not [string]::Equals($tPurpose, $purpose, [System.StringComparison]::OrdinalIgnoreCase) -and
                    -not ($provider -eq 'github' -and $purpose -eq 'notify' -and $tPurpose -eq 'work'))) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): command target '$cmdHost/$cmdOwner/$cmdRepo' ($purpose) cannot be proven as binding '$bId' target '$tHost/$tOwner/$tRepo' ($tPurpose)." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'azure-devops' -or $bProvider -eq 'azure-devops') {
            $tOrg = [string](Get-PropValue $bTarget 'organization')
            $tProj = [string](Get-PropValue $bTarget 'project')
            if ([string]::IsNullOrWhiteSpace($cmdOrg) -or [string]::IsNullOrWhiteSpace($cmdProject) -or
                -not [string]::Equals($tOrg, $cmdOrg, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tProj, $cmdProject, [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): command target '$cmdOrg/$cmdProject' does not match binding '$bId' target '$tOrg/$tProj'." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'jira' -or $bProvider -eq 'jira') {
            $tProjKey = [string](Get-PropValue $bTarget 'projectKey')
            $tSite = [string](Get-PropValue $bTarget 'site')
            if ([string]::IsNullOrWhiteSpace($tSite)) { $tSite = [string](Get-PropValue $bTarget 'siteUrl') }
            if ([string]::IsNullOrWhiteSpace($cmdProject) -or [string]::IsNullOrWhiteSpace($cmdSiteUrl) -or
                -not [string]::Equals($tProjKey, $cmdProject, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tSite.TrimEnd('/'), $cmdSiteUrl.TrimEnd('/'), [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): command target '$cmdProject' does not match binding '$bId' target '$tProjKey'." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'azure' -or $bProvider -eq 'azure') {
            $tTenant = [string](Get-PropValue $bTarget 'tenantId')
            $tSubscription = [string](Get-PropValue $bTarget 'subscriptionId')
            $tResourceGroup = [string](Get-PropValue $bTarget 'resourceGroup')
            if ([string]::IsNullOrWhiteSpace($cmdSubscriptionId) -or
                -not [string]::Equals($tSubscription, $cmdSubscriptionId, [System.StringComparison]::OrdinalIgnoreCase) -or
                (-not [string]::IsNullOrWhiteSpace($cmdTenantId) -and -not [string]::Equals($tTenant, $cmdTenantId, [System.StringComparison]::OrdinalIgnoreCase)) -or
                (-not [string]::IsNullOrWhiteSpace($tResourceGroup) -and
                    -not [string]::Equals($tResourceGroup, $cmdResourceGroup, [System.StringComparison]::OrdinalIgnoreCase))) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): Azure command target '$cmdTenantId/$cmdSubscriptionId/$cmdResourceGroup' does not match binding '$bId' target '$tTenant/$tSubscription/$tResourceGroup'." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'webhook' -or $bProvider -eq 'webhook') {
            $tHost = [string](Get-PropValue $bTarget 'endpointHost')
            $tChannel = [string](Get-PropValue $bTarget 'channelId')
            $tPurpose = [string](Get-PropValue $bTarget 'purpose')
            if ([string]::IsNullOrWhiteSpace($tPurpose)) { $tPurpose = 'notify' }
            if ([string]::IsNullOrWhiteSpace($cmdEndpointHost) -or
                [string]::IsNullOrWhiteSpace($cmdChannelId) -or
                -not [string]::Equals($tHost, $cmdEndpointHost, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tChannel, $cmdChannelId, [System.StringComparison]::Ordinal) -or
                (-not [string]::IsNullOrWhiteSpace($purpose) -and -not [string]::Equals($tPurpose, $purpose, [System.StringComparison]::OrdinalIgnoreCase))) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): webhook '$cmdEndpointHost/$cmdChannelId' ($purpose) does not match binding '$bId' '$tHost/$tChannel' ($tPurpose)." } | ConvertTo-Json -Compress)
                exit 0
            }
        }
        if ($bProvider -in @('custom-connector', 'generic-mcp', 'reference-mock')) {
            if ($cmdRawHttpUnpinnedTarget) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): raw HTTP endpoint '$httpHost' cannot be proven against binding '$bId'." } | ConvertTo-Json -Compress)
                exit 0
            }
            $targetKeys = if ($bTarget -is [Collections.IDictionary]) { @($bTarget.Keys) }
            elseif ($null -ne $bTarget) { @($bTarget.PSObject.Properties | ForEach-Object Name) }
            else { @() }
            foreach ($targetKey in $targetKeys) {
                $expectedValue = [string](Get-PropValue $bTarget ([string]$targetKey))
                $actualValue = [string](Get-PropValue $toolArgs ([string]$targetKey))
                if (-not [string]::IsNullOrWhiteSpace($actualValue) -and $actualValue -cne $expectedValue) {
                    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): provider '$bProvider' command target '$targetKey=$actualValue' does not match binding '$bId' target '$expectedValue'." } | ConvertTo-Json -Compress)
                    exit 0
                }
            }
        }

        $allowedOps = @(Get-PropValue $activeObj 'allowedOperations') | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        if (-not [string]::IsNullOrWhiteSpace($operation) -and $allowedOps.Count -gt 0 -and ($allowedOps -notcontains $operation)) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-unauthorized-operation): binding '$bId' does not allow operation '$operation' (allowed: $($allowedOps -join ', '))." } | ConvertTo-Json -Compress)
            exit 0
        }
        $allowedRoles = @(Get-PropValue $activeObj 'allowedRoles')
        if (-not (Test-SquadHookCallRole -HookPayload $payload -AllowedRoles $allowedRoles -SquadBase (Join-Path $cwd '.copilot-tracking/squad'))) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-unauthorized-role): active Squad role is not authorized by binding '$bId'." } | ConvertTo-Json -Compress)
            exit 0
        }

        $computedFp = Get-CanonicalTargetFingerprint -Provider $bProvider -ServerId $bServerId -TargetObj $bTarget
        $authDigestText = "authRef:$($bProvider.ToLowerInvariant()):$([string](Get-PropValue $activeObj 'authRef'))"
        $authDigest = [Security.Cryptography.SHA256]::Create()
        try {
            $computedAuthDigest = 'sha256:' + ([System.BitConverter]::ToString(
                    $authDigest.ComputeHash([Text.Encoding]::UTF8.GetBytes($authDigestText))
                ).Replace('-', '').ToLowerInvariant())
        }
        finally {
            $authDigest.Dispose()
        }
        # No host can prove process/auth isolation for its shell, so shell commands rely on the
        # exact target match and the approval prompt; MCP calls and dispatches still require it.
        if ($null -ne $snapshot) {
            $snapBid = [string](Get-PropValue $snapshot 'bindingId')
            if ([string]::IsNullOrWhiteSpace($snapBid)) {
                $snapBid = [string](Get-PropValue $snapshot 'connectionBindingId')
            }
            $snapFp = [string](Get-PropValue $snapshot 'targetFingerprint')
            $snapAuthDigest = [string](Get-PropValue $snapshot 'authRefDigest')
            $liveAuthDigest = $computedAuthDigest
            if ((-not [string]::IsNullOrWhiteSpace($snapBid) -and $snapBid -ne $bId) -or
                (-not [string]::IsNullOrWhiteSpace($snapFp) -and $snapFp -ne $computedFp) -or
                (-not [string]::IsNullOrWhiteSpace($snapAuthDigest) -and $snapAuthDigest -ne $liveAuthDigest)) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-identity-drift): snapshot binding/fingerprint drifted from active binding '$bId'." } | ConvertTo-Json -Compress)
                exit 0
            }
        }
        $memberSummary = if (-not [string]::IsNullOrWhiteSpace($memberContext.MemberName)) { " member=$($memberContext.MemberName)" } else { '' }
        $boundTargetSummary = " [$($memberSummary.Trim()) bindingId=$bId targetFingerprint=$computedFp authRefDigest=$computedAuthDigest]".Replace('[  ', '[ ')
    }
}

if (-not [string]::IsNullOrWhiteSpace($provider) -and
    $operation -in @('write', 'approve', 'notify') -and
    [string]::IsNullOrWhiteSpace($boundTargetSummary)) {
    $targetSummary = switch ($provider) {
        'github' { "host=$cmdHost, target=$cmdOwner/$cmdRepo, purpose=$purpose"; break }
        'azure-devops' { "organization=$cmdOrg, project=$cmdProject"; break }
        'azure' { "tenantId=$cmdTenantId, subscriptionId=$cmdSubscriptionId, resourceGroup=$cmdResourceGroup"; break }
        'jira' { "site=$cmdSiteUrl, projectKey=$cmdProject"; break }
        'webhook' { "endpointHost=$cmdEndpointHost, channelId=$cmdChannelId, purpose=$purpose"; break }
        default { "provider=$provider, command target must be confirmed in setup"; break }
    }
    Write-ConnectionSetupDecision -HookPayload $payload -Provider $provider -Operation $operation -TargetSummary $targetSummary
}

if ($isImpactful) {
    $reason = 'Impactful-Action Gate (squad-autopilot.instructions.md): this command matches a deploy, force-push/push, PR merge, schema migration, secret rotation, or destructive infrastructure/data operation. Confirm it is the action you intend, then approve to let it run. On a non-interactive surface this prompt is converted to a denial, which is the Watch Mode absolute variant - there, re-run the command yourself outside the session.' + $boundTargetSummary
    $out = @{ permissionDecision = 'ask'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress
    Write-Output $out
} else {
    # The gate only restricts: an allow here would skip the host's own permission prompt.
    Write-Output '{}'
}
