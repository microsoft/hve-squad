#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Deny-Dispatch {
    param([string]$Reason)
    [Console]::Out.WriteLine((@{ permissionDecision = 'deny'; permissionDecisionReason = $Reason } | ConvertTo-Json -Compress))
    exit 0
}

function Write-GuardNoDecision {
    # No opinion: an empty object leaves the host permission flow unchanged. An explicit
    # allow is emitted only after a Squad check actually ran and passed.
    [Console]::Out.WriteLine('{}')
    exit 0
}

function ConvertTo-GuardToolArguments {
    # Hosts type toolArgs as unknown: most tools send an object or a JSON string, but
    # apply_patch sends raw patch text. Parse leniently; the caller decides what an
    # unparseable value means once Squad ownership and the provider are known.
    param($Value)
    if ($null -eq $Value) { return @{ Arguments = @{}; Error = '' } }
    $parsed = $Value
    if ($Value -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Value)) { return @{ Arguments = @{}; Error = '' } }
        try {
            $parsed = ConvertFrom-Json -InputObject $Value -AsHashtable -NoEnumerate -ErrorAction Stop
        }
        catch {
            return @{ Arguments = @{}; Error = 'dispatch-guards: invalid toolArgs JSON.' }
        }
    }
    if ($null -eq $parsed) { return @{ Arguments = @{}; Error = '' } }
    if ($parsed -isnot [Collections.IDictionary]) {
        return @{ Arguments = @{}; Error = 'dispatch-guards: invalid tool arguments; expected an object.' }
    }
    return @{ Arguments = $parsed; Error = '' }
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

function Get-GuardObjectValue {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Get-GuardHostAgentIdentity {
    param([Collections.IDictionary]$HookObj)
    foreach ($key in @('agent_type', 'agentType', 'subagent_type', 'subagentType', 'agent_name', 'agentName')) {
        $value = [string](Get-GuardObjectValue -Object $HookObj -Name $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
    }
    $agent = Get-GuardObjectValue -Object $HookObj -Name 'agent'
    if ($agent -is [Collections.IDictionary] -or $agent -is [pscustomobject]) {
        foreach ($key in @('type', 'name', 'agentType', 'agent_type')) {
            $value = [string](Get-GuardObjectValue -Object $agent -Name $key)
            if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
        }
    }
    if ($agent -is [string] -and -not [string]::IsNullOrWhiteSpace($agent)) { return $agent.Trim() }
    return ''
}

function Test-GuardSquadAgentIdentity {
    param([string]$Identity)
    if ([string]::IsNullOrWhiteSpace($Identity)) { return $false }
    $value = $Identity.Trim()
    return (
        $value -match '^(?i)hve-squad:' -or
        $value -match '^(?i)squad(?:$|[-_: ].*)' -or
        $value -match '^(?i)(?:ADO|GitHub|Jira) Backlog Executor$'
    )
}

function Get-GuardPayloadSessionId {
    # The host sessionId only; markers are keyed by it, never by an adapter environment value.
    param([Collections.IDictionary]$HookObj)
    foreach ($key in @('sessionId', 'session_id')) {
        $value = [string](Get-GuardObjectValue -Object $HookObj -Name $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
    }
    return ''
}

function Get-GuardHostSessionId {
    param([Collections.IDictionary]$HookObj)
    foreach ($key in @('sessionId', 'session_id')) {
        $value = [string](Get-GuardObjectValue -Object $HookObj -Name $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
    }
    return $env:HVE_SQUAD_SESSION_ID
}

function Test-GuardUnattendedHost {
    param([Collections.IDictionary]$HookObj)
    if ($null -eq $HookObj) { return $false }
    foreach ($key in @('unattended', 'nonInteractive', 'watchMode')) {
        $value = Get-GuardObjectValue -Object $HookObj -Name $key
        if ($value -is [bool] -and [bool]$value) { return $true }
    }
    $interactive = Get-GuardObjectValue -Object $HookObj -Name 'interactive'
    if ($interactive -is [bool] -and -not [bool]$interactive) { return $true }
    foreach ($key in @('mode', 'executionMode', 'permission_mode')) {
        $value = [string](Get-GuardObjectValue -Object $HookObj -Name $key)
        if ($value -cin @('unattended', 'watch', 'autopilot', 'autonomous', 'batch', 'non-interactive')) {
            return $true
        }
    }
    return [bool]([Environment]::GetEnvironmentVariable('HVE_SQUAD_UNATTENDED') -cin @('1', 'true'))
}

function ConvertTo-GuardSafeHintValue {
    param([string]$Value)
    $trimmed = $Value.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed) -or $trimmed.Length -gt 256) {
        return '<confirm in setup>'
    }
    if ($trimmed -match '(?i)(?:[\x00-\x1F]|`[^`\r\n]+`|\$\([^)]*\)|\bBearer\s+|\bBasic\s+|\b(?:ghp_|github_pat_|glpat-|xox[baprs]-|ATATT3xFfGF0)|-----BEGIN |(?:AccountKey|ClientSecret|Password|ApiKey|AccessToken)\s*=)') {
        return '<redacted; confirm safely in setup>'
    }
    return $trimmed
}

function Get-GuardTargetHint {
    param(
        [string]$Provider,
        [Collections.IDictionary]$ToolArgs
    )
    $parts = [System.Collections.Generic.List[string]]::new()
    $keysByProvider = @{
        'azure-devops'     = @('organization', 'project', 'repository', 'tenant')
        'github'           = @('host', 'owner', 'account', 'repo', 'repository', 'repo_full_name', 'purpose')
        'jira'             = @('site', 'projectKey', 'project', 'account')
        'azure'            = @('tenantId', 'subscriptionId', 'resourceGroup', 'environment')
        'webhook'          = @('endpointHost', 'channelId', 'purpose')
        'custom-connector' = @('connectorId', 'endpointNamespace', 'targetId')
        'generic-mcp'      = @('serverName', 'endpointNamespace', 'targetScope', 'resourceId')
        'reference-mock'   = @('namespace', 'targetId', 'tenant')
    }
    $keys = if ($keysByProvider.ContainsKey($Provider)) { $keysByProvider[$Provider] } else { @('provider', 'target') }
    foreach ($key in $keys) {
        $value = [string](Get-GuardObjectValue -Object $ToolArgs -Name $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            $parts.Add("$key=$(ConvertTo-GuardSafeHintValue -Value $value)")
        }
    }
    if ($parts.Count -eq 0) { return 'target=<not supplied; confirm it in setup>' }
    return ($parts -join ', ')
}

function Stop-GuardForConnectionSetup {
    param(
        [Collections.IDictionary]$HookObj,
        [string]$Provider,
        [string]$Operation,
        [string]$ToolName,
        [Collections.IDictionary]$ToolArgs
    )
    $providerLabel = if ([string]::IsNullOrWhiteSpace($Provider)) { 'unresolved' } else { $Provider }
    $unattended = Test-GuardUnattendedHost -HookObj $HookObj
    $targetHint = Get-GuardTargetHint -Provider $Provider -ToolArgs $ToolArgs
    $message = @(
        "Squad Connection Setup (connection-binding-not-found): the Squad-managed '$Operation' for provider '$providerLabel' through '$ToolName' has no exact active binding."
        "Preview the scope, $targetHint, credential reference, and minimum allowedOperations=[$Operation] in Squad Connection Setup."
        "Save only after the user confirms that exact preview, recheck binding resolution, then return to the normal approval flow."
        "Do not retry or transform this original tool call."
        $(if ($unattended) { 'This host is unattended, so setup cannot run here and the operation remains blocked.' } else { 'This call was not run; offer Squad Connection Setup now by asking the user to run /squad-connection-setup.' })
    ) -join ' '
    # Always deny: approving an ask prompt would run the write with no binding and no isolation.
    Deny-Dispatch $message
}

function Stop-GuardForUnavailableIsolation {
    param(
        [string]$BindingId,
        [string]$ToolName
    )
    Deny-Dispatch "Connection-Isolation Gate (connection-isolation-unavailable): binding '$BindingId' exists, but the host did not provide verified per-namespace process and auth isolation or an active lease for '$ToolName'. Do not create or duplicate a connection file; use the supported Squad provider adapter or a host connection that can prove isolated process/auth, then re-run the call."
}

function Get-GuardSquadRoot {
    param(
        [string]$RepoRoot,
        [Collections.IDictionary]$HookObj
    )
    $rawRoot = ''
    foreach ($key in @('squadRoot', 'squad_root')) {
        $value = [string](Get-GuardObjectValue -Object $HookObj -Name $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { $rawRoot = $value; break }
    }
    if ([string]::IsNullOrWhiteSpace($rawRoot) -and -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SQUAD_ROOT)) {
        $rawRoot = $env:HVE_SQUAD_SQUAD_ROOT
    }
    $snapshot = Get-GuardObjectValue -Object $HookObj -Name 'connectionSnapshot'
    if ([string]::IsNullOrWhiteSpace($rawRoot) -and $null -ne $snapshot) {
        $rawRoot = [string](Get-GuardObjectValue -Object $snapshot -Name 'squadRootRel')
    }
    if ([string]::IsNullOrWhiteSpace($rawRoot)) {
        $sessionId = Get-GuardHostSessionId -HookObj $HookObj
        if (-not [string]::IsNullOrWhiteSpace($sessionId)) {
            $leaseRoots = @(
                Get-ActiveGuardLeases -LeaseRoot (Get-GuardLeaseRoot -HookObj $HookObj) |
                    Where-Object { [string]$_['sessionId'] -ceq $sessionId } |
                    ForEach-Object {
                        $leaseSnapshot = if ($_['snapshot'] -is [Collections.IDictionary]) { $_['snapshot'] } else { $null }
                        if ($null -ne $leaseSnapshot) { [string]$leaseSnapshot['squadRootRel'] }
                    } |
                    Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
                    Select-Object -Unique
            )
            if ($leaseRoots.Count -eq 1) { $rawRoot = [string]$leaseRoots[0] }
        }
    }
    if ([string]::IsNullOrWhiteSpace($rawRoot)) { return '' }
    $normalizedRawRoot = $rawRoot.Replace('\', [IO.Path]::DirectorySeparatorChar)
    try {
        $full = if ([IO.Path]::IsPathRooted($normalizedRawRoot)) {
            [IO.Path]::GetFullPath($normalizedRawRoot)
        }
        else {
            [IO.Path]::GetFullPath((Join-Path $RepoRoot $normalizedRawRoot))
        }
        $repoFull = [IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
        $squadFull = [IO.Path]::GetFullPath((Join-Path $repoFull '.copilot-tracking/squad')).TrimEnd('\', '/')
        if ($full -ne $squadFull -and -not $full.StartsWith($squadFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
            Deny-Dispatch "Connection-Isolation Gate (connection-member-context-invalid): trusted Squad root '$rawRoot' is outside '$squadFull'."
        }
        return $full
    }
    catch {
        Deny-Dispatch "Connection-Isolation Gate (connection-member-context-invalid): trusted Squad root '$rawRoot' cannot be resolved safely."
    }
}

function Test-GuardSquadManagedContext {
    param(
        [string]$RepoRoot,
        [Collections.IDictionary]$HookObj,
        [string]$AgentIdentity = ''
    )
    if ($null -eq $HookObj) { return $false }
    foreach ($key in @('squadManaged', 'squad_managed')) {
        if ($HookObj.ContainsKey($key)) { return [bool]$HookObj[$key] }
    }
    if ([string]::IsNullOrWhiteSpace($AgentIdentity)) {
        $AgentIdentity = Get-GuardHostAgentIdentity -HookObj $HookObj
    }
    if (Test-GuardSquadAgentIdentity -Identity $AgentIdentity) { return $true }
    if (-not [string]::IsNullOrWhiteSpace((Get-GuardSquadRoot -RepoRoot $RepoRoot -HookObj $HookObj))) { return $true }
    if ($HookObj.ContainsKey('connectionSnapshot') -and $HookObj['connectionSnapshot'] -is [Collections.IDictionary]) { return $true }
    foreach ($key in @('connectionBindingId', 'connection_binding_id', 'bindingId')) {
        if (-not [string]::IsNullOrWhiteSpace([string](Get-GuardObjectValue -Object $HookObj -Name $key))) { return $true }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID) -or
        -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_CONNECTION_BINDING) -or
        -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SQUAD_ROOT)) {
        return $true
    }

    $sessionId = Get-GuardHostSessionId -HookObj $HookObj
    if (-not [string]::IsNullOrWhiteSpace($sessionId)) {
        $leaseRoot = Get-GuardLeaseRoot -HookObj $HookObj
        # A root-agent session is Squad once a Squad signal marked it (see squad-session-marker).
        if (Test-SquadSessionMarker -LeaseRoot $leaseRoot -SessionId $sessionId) { return $true }
        $leases = @(Get-ActiveGuardLeases -LeaseRoot $leaseRoot)
        if (@($leases | Where-Object { [string]$_['sessionId'] -ceq $sessionId }).Count -gt 0) { return $true }
    }
    return $false
}

function Get-GuardConnectionFiles {
    param(
        [string]$RepoRoot,
        [Collections.IDictionary]$HookObj
    )
    $squadBase = Join-Path -Path $RepoRoot -ChildPath '.copilot-tracking' -AdditionalChildPath 'squad'
    $candidateFiles = [System.Collections.Generic.List[string]]::new()
    $trustedRoot = Get-GuardSquadRoot -RepoRoot $RepoRoot -HookObj $HookObj
    if (-not [string]::IsNullOrWhiteSpace($trustedRoot)) {
        $candidateFiles.Add((Join-Path $trustedRoot 'connections.json'))
    }
    $candidateFiles.Add((Join-Path $squadBase 'connections.json'))
    $candidateFiles.Add((Join-Path $squadBase 'workspace-connections.json'))
    $candidateFiles.Add((Join-Path $RepoRoot '.copilot-tracking/connections.json'))
    @($candidateFiles | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
}

function Get-SquadIntakeHold {
    param([string]$SquadRoot)
    $path = Join-Path $SquadRoot 'decisions.md'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $verdicts = [regex]::Matches([IO.File]::ReadAllText($path),
        '(?ms)^## Intake Readiness Verdict\b(?<heading>[^\r\n]*)\r?\n(?<body>.*?)(?=^## |\z)')
    if (-not $verdicts.Count) { return }
    $latest = $verdicts[-1]
    $body = $latest.Groups['body'].Value
    if ($body -notmatch '(?im)^\*[ \t]*Verdict:[ \t]*Not-Ready[ \t]*\r?$') { return }
    $topic = [regex]::Match($latest.Groups['heading'].Value, '^[ \t]+\S+[ \t]+(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)[ \t]*$')
    [pscustomobject]@{
        TopicId = $topic.Groups['id'].Value
        CanRemediate = ($body -match '(?m)^\*[ \t]*Remediation Cycles:[ \t]*[01][ \t]*\r?$')
    }
}

function Get-DispatchRosterRow {
    param([object[]]$Roster, [string]$AgentName)
    $Roster | Where-Object {
        $_['Agent Name (Primary)'] -ceq $AgentName -or $AgentName -cin @($_['Alternate Agents'] -split ',\s*')
    }
}

function Get-GuardSha256Hex {
    param([string]$Text)
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($Text)
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return "sha256:$([System.Convert]::ToHexString($hash).ToLowerInvariant())"
}

function Get-GuardTargetFingerprint {
    param([Collections.IDictionary]$Binding)
    if ($Binding.ContainsKey('targetFingerprint') -and -not [string]::IsNullOrWhiteSpace([string]$Binding['targetFingerprint'])) {
        return [string]$Binding['targetFingerprint']
    }
    $target = if ($Binding.ContainsKey('target') -and $Binding['target'] -is [Collections.IDictionary]) { $Binding['target'] } else { [ordered]@{} }
    $canonicalTarget = [ordered]@{}
    foreach ($key in @($target.Keys | ForEach-Object { [string]$_ } | Sort-Object)) {
        $canonicalTarget[$key] = $target[$key]
    }
    $payload = [ordered]@{
        provider = ([string]$Binding['provider']).Trim().ToLowerInvariant()
        serverId = ([string]$Binding['serverId']).Trim()
        target   = $canonicalTarget
    }
    Get-GuardSha256Hex -Text ($payload | ConvertTo-Json -Depth 16 -Compress)
}

function Get-GuardAuthRefDigest {
    param([Collections.IDictionary]$Binding)
    if ($Binding.ContainsKey('authRefDigest') -and -not [string]::IsNullOrWhiteSpace([string]$Binding['authRefDigest'])) {
        return [string]$Binding['authRefDigest']
    }
    Get-GuardSha256Hex -Text "authRef:$(([string]$Binding['provider']).Trim().ToLowerInvariant())`:$([string]$Binding['authRef'])"
}

function Get-GuardLeaseRoot {
    param([Collections.IDictionary]$HookObj)
    if ($null -ne $HookObj -and $HookObj.ContainsKey('leaseRoot') -and -not [string]::IsNullOrWhiteSpace([string]$HookObj['leaseRoot'])) {
        return [IO.Path]::GetFullPath([string]$HookObj['leaseRoot'])
    }
    if (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_LEASE_ROOT)) {
        return [IO.Path]::GetFullPath($env:HVE_SQUAD_LEASE_ROOT)
    }
    return (Join-Path ([IO.Path]::GetTempPath()) 'hve-squad-conn-leases')
}

function Get-ActiveGuardLeases {
    param([string]$LeaseRoot)
    $active = [System.Collections.Generic.List[object]]::new()
    if ([string]::IsNullOrWhiteSpace($LeaseRoot) -or -not (Test-Path -LiteralPath $LeaseRoot -PathType Container)) {
        return @()
    }
    $nowUtc = [DateTimeOffset]::UtcNow
    foreach ($file in @(Get-ChildItem -LiteralPath $LeaseRoot -Filter 'hve-squad-conn-*.lease.json' -File -ErrorAction SilentlyContinue)) {
        try {
            $lease = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json -AsHashtable
            if ($lease -isnot [Collections.IDictionary]) { continue }
            if ([string]::IsNullOrWhiteSpace([string]$lease['bindingId']) -or
                [string]::IsNullOrWhiteSpace([string]$lease['sessionId']) -or
                [string]$lease['schemaVersion'] -cne '1.0' -or
                [string]$lease['namespaceKey'] -notmatch '^ns-[0-9a-f]{16}$' -or
                [string]::IsNullOrWhiteSpace([string]$lease['provider']) -or
                [string]::IsNullOrWhiteSpace([string]$lease['serverId']) -or
                [string]$lease['snapshotHash'] -notmatch '^sha256:[0-9a-f]{64}$' -or
                [string]$lease['targetFingerprint'] -notmatch '^sha256:[0-9a-f]{64}$' -or
                [string]$lease['authRefDigest'] -notmatch '^sha256:[0-9a-f]{64}$' -or
                [string]::IsNullOrWhiteSpace([string]$lease['ownerStartTimeUtc']) -or
                $lease['hostIsolationVerified'] -isnot [bool] -or
                -not [bool]$lease['hostIsolationVerified']) {
                continue
            }
            if ($file.Name -cne "hve-squad-conn-$($lease['namespaceKey']).lease.json" -or
                $lease['snapshot'] -isnot [Collections.IDictionary] -or
                [string]$lease['snapshot']['bindingId'] -cne [string]$lease['bindingId'] -or
                [string]$lease['snapshot']['sessionId'] -cne [string]$lease['sessionId'] -or
                [string]$lease['snapshot']['targetFingerprint'] -cne [string]$lease['targetFingerprint'] -or
                [string]$lease['snapshot']['authRefDigest'] -cne [string]$lease['authRefDigest']) {
                continue
            }
            $expValue = $lease['expiresAtUtc']
            $expDto = if ($expValue -is [DateTimeOffset]) {
                $expValue
            }
            elseif ($expValue -is [datetime]) {
                [DateTimeOffset]$expValue.ToUniversalTime()
            }
            else {
                $parsed = [DateTimeOffset]::MinValue
                if (-not [DateTimeOffset]::TryParse(
                    [string]$expValue,
                    [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::AssumeUniversal,
                    [ref]$parsed)) { continue }
                $parsed
            }
            if ($nowUtc -ge $expDto.ToUniversalTime()) { continue }
            $ownerPid = if ($lease.ContainsKey('ownerPid') -and $null -ne $lease['ownerPid']) { [int]$lease['ownerPid'] } else { 0 }
            if ($ownerPid -le 0) { continue }
            $proc = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
            if ($null -eq $proc) { continue }
            if ($lease.ContainsKey('ownerStartTimeUtc') -and -not [string]::IsNullOrWhiteSpace([string]$lease['ownerStartTimeUtc'])) {
                $startValue = $lease['ownerStartTimeUtc']
                $recordedStart = if ($startValue -is [DateTimeOffset]) {
                    $startValue
                }
                elseif ($startValue -is [datetime]) {
                    [DateTimeOffset]$startValue.ToUniversalTime()
                }
                else {
                    $parsedStart = [DateTimeOffset]::MinValue
                    if (-not [DateTimeOffset]::TryParse(
                        [string]$startValue,
                        [Globalization.CultureInfo]::InvariantCulture,
                        [Globalization.DateTimeStyles]::AssumeUniversal,
                        [ref]$parsedStart)) { continue }
                    $parsedStart
                }
                try {
                    $liveStart = [DateTimeOffset]($proc.StartTime.ToUniversalTime())
                    if ([Math]::Abs(($liveStart - $recordedStart.ToUniversalTime()).TotalSeconds) -gt 2.0) { continue }
                }
                catch {
                    continue
                }
            }
            $active.Add($lease)
        }
        catch {
            continue
        }
    }
    return @($active)
}

function Test-GuardHostIsolationProof {
    param([Collections.IDictionary]$HookObj)
    $caps = if ($null -ne $HookObj -and $HookObj.ContainsKey('hostIsolationCapabilities')) {
        $HookObj['hostIsolationCapabilities']
    }
    else {
        $null
    }
    if ($null -eq $caps) {
        return [pscustomobject]@{ Provided = $false; Verified = $false }
    }
    if ($caps -isnot [Collections.IDictionary]) {
        return [pscustomobject]@{ Provided = $true; Verified = $false }
    }
    $procOk = $false
    $authOk = $false
    if ($caps.ContainsKey('perNamespaceProcessLaunch') -and $caps['perNamespaceProcessLaunch'] -is [bool]) {
        $procOk = [bool]$caps['perNamespaceProcessLaunch']
    }
    elseif ($caps.ContainsKey('isolatedProcess') -and $caps['isolatedProcess'] -is [bool]) {
        $procOk = [bool]$caps['isolatedProcess']
    }
    if ($caps.ContainsKey('isolatedAuthRefResolution') -and $caps['isolatedAuthRefResolution'] -is [bool]) {
        $authOk = [bool]$caps['isolatedAuthRefResolution']
    }
    elseif ($caps.ContainsKey('isolatedAuth') -and $caps['isolatedAuth'] -is [bool]) {
        $authOk = [bool]$caps['isolatedAuth']
    }
    return [pscustomobject]@{ Provided = $true; Verified = ($procOk -and $authOk) }
}

function Get-GuardNormalizedRole {
    param([string]$Role)
    ([string]$Role).Trim().ToLowerInvariant() -replace '^squad-', ''
}

function Test-GuardRoleAuthorization {
    param(
        [string]$Role,
        [AllowNull()]$AllowedRoles
    )
    $normalizedRole = Get-GuardNormalizedRole -Role $Role
    $roleAliases = @($normalizedRole, "squad-$normalizedRole") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
    $roles = @($AllowedRoles | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ([string]::IsNullOrWhiteSpace($normalizedRole) -or $roles.Count -eq 0) { return $false }
    if ($roles -contains '*') { return $true }
    foreach ($allowed in $roles) {
        if ($allowed -notmatch '^(?:\*)$|^[a-z0-9]+(?:-[a-z0-9]+)*$') { return $false }
        $normalizedAllowed = Get-GuardNormalizedRole -Role $allowed
        if ($normalizedAllowed -ceq $normalizedRole -or $allowed -cin $roleAliases -or "squad-$normalizedAllowed" -cin $roleAliases) {
            return $true
        }
    }
    return $false
}

function Get-GuardHostRole {
    param([Collections.IDictionary]$HookObj)
    foreach ($key in @('role', 'targetRole', 'target_role', 'squadRole', 'squad_role')) {
        $value = [string](Get-GuardObjectValue -Object $HookObj -Name $key)
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
    }
    $identity = Get-GuardHostAgentIdentity -HookObj $HookObj
    if ([string]::IsNullOrWhiteSpace($identity)) { return '' }
    return (($identity -replace '^(?i)hve-squad:', '' -replace '^(?i)squad-', '').Trim().ToLowerInvariant() -replace '[ _]+', '-')
}

$script:GuardCharterAlias = $null
function Get-GuardCharterName {
    # Retired agent name -> replacement charter (role-charters.json); other names are unchanged.
    param([string]$Name, [string]$Role)
    if ($null -eq $script:GuardCharterAlias) {
        $script:GuardCharterAlias = @{}
        foreach ($relative in @('../../skills/squad/references', '../../squad-src/.github/skills/squad/references', 'runtime')) {
            $path = Join-Path (Join-Path $PSScriptRoot $relative) 'role-charters.json'
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            try { $data = [IO.File]::ReadAllText($path) | ConvertFrom-Json } catch { continue }
            foreach ($charter in $data.charters.PSObject.Properties) {
                if (-not $charter.Value.PSObject.Properties['legacy']) { continue }
                foreach ($old in $charter.Value.legacy.PSObject.Properties) { $script:GuardCharterAlias[$old.Name] = @{ agent = $charter.Name } }
            }
            foreach ($old in $data.legacy.PSObject.Properties) {
                $entry = @{ agent = [string]$old.Value.agent }
                if ($old.Value.PSObject.Properties['byRole']) {
                    foreach ($byRole in $old.Value.byRole.PSObject.Properties) { $entry[$byRole.Name] = [string]$byRole.Value.agent }
                }
                $script:GuardCharterAlias[$old.Name] = $entry
            }
            break
        }
    }
    $entry = $script:GuardCharterAlias[$Name.Trim()]
    if ($null -eq $entry) { return $Name }
    if ($Role -and $entry.ContainsKey($Role)) { return $entry[$Role] }
    $entry.agent
}

function Get-GuardRosterRole {
    # Roles whose Primary or Alternate agent this is, e.g. squad-implementor fills developer.
    param([string]$Agent, [string]$RepoRoot)
    $toSlug = { param($Name) (([string]$Name).Trim().ToLowerInvariant() -replace '[ _]+', '-') -replace '^squad-', '' }
    $slug = & $toSlug $Agent
    $squadBase = Join-Path $RepoRoot '.copilot-tracking/squad'
    $members = Join-Path $squadBase 'members'
    $rosters = @(Join-Path $squadBase 'team.md')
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
            $names += @($names | ForEach-Object { Get-GuardCharterName -Name $_ -Role $cells[$role] })
            if (@($names | ForEach-Object { & $toSlug $_ }) -ccontains $slug) { $cells[$role] }
        }
    }
}

function Test-GuardCallRole {
    # Role lists restrict Squad subagents. The root conversation, including the coordinator
    # running as it, carries no role, so it keeps the isolation and operation checks only.
    param([Collections.IDictionary]$HookObj, $AllowedRoles, [string]$RepoRoot)
    if (@($AllowedRoles) -contains '*') { return $true }
    $role = Get-GuardHostRole -HookObj $HookObj
    $subagentId = [string](Get-GuardObjectValue -Object $HookObj -Name 'agentId') +
        [string](Get-GuardObjectValue -Object $HookObj -Name 'agent_id')
    if ([string]::IsNullOrWhiteSpace($subagentId) -and $role -in @('', 'coordinator', 'federation-coordinator')) { return $true }
    foreach ($candidate in @($role) + @(Get-GuardRosterRole -Agent $role -RepoRoot $RepoRoot)) {
        if (Test-GuardRoleAuthorization -Role $candidate -AllowedRoles $AllowedRoles) { return $true }
    }
    return $false
}

function Test-GuardSquadDispatchAgent {
    param(
        [string]$AgentType,
        [string]$AgentName,
        [Collections.IDictionary]$AgentIndex
    )
    if ((Test-GuardSquadAgentIdentity -Identity $AgentType) -or (Test-GuardSquadAgentIdentity -Identity $AgentName)) {
        return $true
    }
    if ($null -ne $AgentIndex -and $AgentName -cin @($AgentIndex.Keys)) {
        $path = ([string]$AgentIndex[$AgentName].path).Replace('\', '/').TrimEnd('/')
        if ($path -match '/(?:agents/squad|squad-src/\.github/agents/squad)/') { return $true }
    }
    return $false
}

function Read-GuardConnectionBindings {
    param([string[]]$ConnFiles)
    $connectionModule = @(
        (Join-Path $PSScriptRoot '../../skills/squad/scripts/SquadConnectionBinding.psm1'),
        (Join-Path $PSScriptRoot '../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1'),
        (Join-Path $PSScriptRoot 'runtime/SquadConnectionBinding.psm1')
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if ([string]::IsNullOrWhiteSpace([string]$connectionModule)) {
        Deny-Dispatch 'Connection-Isolation Gate (connection-schema-validator-unavailable): the shipped Squad connection schema validator is missing.'
    }
    Import-Module $connectionModule -Force
    $allBindings = [System.Collections.Generic.List[object]]::new()
    foreach ($cf in $ConnFiles) {
        $cfText = [IO.File]::ReadAllText($cf)
        if ($cfText -match '(?i)"(pat|token|accessToken|refreshToken|password|clientSecret|connectionString|bearer|apiKey|webhookSecret)"\s*:' -or
            $cfText -match '(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,})') {
            Deny-Dispatch "Connection-Isolation Gate: '$cf' contains prohibited raw secret material."
        }
        try {
            $cfDoc = $cfText | ConvertFrom-Json -AsHashtable
        }
        catch {
            Deny-Dispatch "Connection-Isolation Gate: '$cf' is not valid JSON."
        }
        if ($cfDoc -isnot [Collections.IDictionary] -or
            [string]$cfDoc['schemaVersion'] -cne '1.0' -or
            [string]$cfDoc['scope'] -cnotin @('workspace', 'squad', 'member') -or
            -not $cfDoc.ContainsKey('bindings') -or $cfDoc['bindings'] -isnot [array]) {
            Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): '$cf' is not a closed connections.json 1.0 document."
        }
        $normalizedConnectionPath = $cf.Replace('\', '/')
        $expectedScope = if ($normalizedConnectionPath -like '*/members/*/connections.json') { 'member' }
        elseif ([IO.Path]::GetFileName($cf) -ceq 'workspace-connections.json') { 'workspace' }
        else { 'squad' }
        if ([string]$cfDoc['scope'] -cne $expectedScope) {
            Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): '$cf' scope '$($cfDoc['scope'])' does not match '$expectedScope'."
        }
        $canonical = Test-SquadConnectionBindingSchema -JsonText $cfText -ExpectedScope $expectedScope
        if (-not $canonical.valid) {
            Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): '$cf' failed canonical validation."
        }
        $unknownDocumentKeys = @($cfDoc.Keys | Where-Object { [string]$_ -notin @('schemaVersion', 'scope', 'defaultBindings', 'bindings') })
        if ($unknownDocumentKeys.Count -gt 0) {
            Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): '$cf' has unexpected top-level fields."
        }
        if ($cfDoc -is [Collections.IDictionary] -and $cfDoc.ContainsKey('bindings')) {
            $docScope = if ($cfDoc.ContainsKey('scope') -and -not [string]::IsNullOrWhiteSpace([string]$cfDoc['scope'])) { [string]$cfDoc['scope'] } else { '' }
            foreach ($b in @($cfDoc['bindings'])) {
                if ($b -is [Collections.IDictionary]) {
                    $unknownBindingKeys = @($b.Keys | Where-Object {
                            [string]$_ -notin @('bindingId', 'provider', 'serverId', 'target', 'authRef', 'allowedRoles', 'allowedConnectors', 'allowedOperations', 'isolationMode', 'status', 'metadata')
                        })
                    if ($unknownBindingKeys.Count -gt 0) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): binding '$($b['bindingId'])' has unexpected fields."
                    }
                    $bindingId = [string]$b['bindingId']
                    $bindingProvider = [string]$b['provider']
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
                    if ([string]::IsNullOrWhiteSpace($bindingId) -or
                        $bindingProvider -notin $requiredTargetKeys.Keys -or
                        [string]::IsNullOrWhiteSpace([string]$b['serverId']) -or
                        [string]::IsNullOrWhiteSpace([string]$b['authRef']) -or
                        $b['target'] -isnot [Collections.IDictionary] -or
                        @($requiredTargetKeys[$bindingProvider] | Where-Object {
                                [string]$b['target'][[string]$_] -is [string] -and
                                [string]::IsNullOrWhiteSpace([string]$b['target'][[string]$_])
                            }).Count -gt 0) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): binding '$bindingId' is missing required identity or target fields."
                    }
                    $allowedTargetKeys = @($requiredTargetKeys[$bindingProvider]) + @($optionalTargetKeys[$bindingProvider])
                    $unknownTargetKeys = @($b['target'].Keys | Where-Object { [string]$_ -notin $allowedTargetKeys })
                    if ($unknownTargetKeys.Count -gt 0) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): binding '$bindingId' has unexpected target fields."
                    }
                    $allowedOperations = @($b['allowedOperations'])
                    if (-not $b.ContainsKey('allowedOperations') -or $b['allowedOperations'] -isnot [array] -or $allowedOperations.Count -eq 0 -or
                        @($allowedOperations | Where-Object { [string]$_ -notin @('read', 'write', 'approve', 'notify', 'diagnose') }).Count -gt 0) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): binding '$($b['bindingId'])' has missing or invalid allowedOperations."
                    }
                    $allowedRoles = @($b['allowedRoles'])
                    if (-not $b.ContainsKey('allowedRoles') -or $b['allowedRoles'] -isnot [array] -or $allowedRoles.Count -eq 0) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): binding '$($b['bindingId'])' has missing or empty allowedRoles."
                    }
                    if ($b.ContainsKey('isolationMode') -and [string]$b['isolationMode'] -notin @('strict', 'legacy-single-target')) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): binding '$($b['bindingId'])' has invalid isolationMode."
                    }
                    if ([string]$b['isolationMode'] -ceq 'legacy-single-target' -and
                        @($allowedOperations | Where-Object { $_ -cin @('write', 'approve', 'notify') }).Count -gt 0) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-invalid-schema): legacy binding '$($b['bindingId'])' cannot authorize mutating operations."
                    }
                    if (-not $b.ContainsKey('scope') -and -not [string]::IsNullOrWhiteSpace($docScope)) {
                        $b['scope'] = $docScope
                    }
                    $allBindings.Add($b)
                }
            }
        }
    }
    return @($allBindings)
}

function Test-GuardBindingIdentityAgainstLease {
    param([Collections.IDictionary]$Binding, [Collections.IDictionary]$Lease)
    $bTargetFp = Get-GuardTargetFingerprint -Binding $Binding
    $lTargetFp = if ($Lease.ContainsKey('targetFingerprint')) { [string]$Lease['targetFingerprint'] } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($bTargetFp) -and -not [string]::IsNullOrWhiteSpace($lTargetFp) -and $bTargetFp -cne $lTargetFp) {
        Deny-Dispatch "Connection-Isolation Gate: active lease targetFingerprint '$lTargetFp' drifted from live binding '$bTargetFp' (connection-identity-drift)."
    }
    $bAuthRef = if ($Binding.ContainsKey('authRef')) { [string]$Binding['authRef'] } else { '' }
    $bAuthDigest = Get-GuardAuthRefDigest -Binding $Binding
    $lAuthDigest = if ($Lease.ContainsKey('authRefDigest')) { [string]$Lease['authRefDigest'] } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($bAuthDigest) -and -not [string]::IsNullOrWhiteSpace($lAuthDigest) -and $bAuthDigest -cne $lAuthDigest) {
        Deny-Dispatch "Connection-Isolation Gate: active lease authRefDigest '$lAuthDigest' drifted from live binding '$bAuthDigest' (connection-identity-drift)."
    }
    if ($Lease.ContainsKey('hostIsolationVerified') -and $Lease['hostIsolationVerified'] -is [bool] -and -not [bool]$Lease['hostIsolationVerified']) {
        Deny-Dispatch "Connection-Isolation Gate: active lease for binding '$($Binding['bindingId'])' has unverified host isolation (connection-isolation-unavailable). Do not create another connection file; use an adapter or host that proves isolated process and auth."
    }
}

function Resolve-GuardProviderFromTool {
    param(
        [string]$ToolName,
        [Collections.IDictionary]$ToolArgs,
        [object[]]$Bindings = @()
    )
    $explicitProvider = ''
    if ($null -ne $ToolArgs -and $ToolArgs.ContainsKey('provider') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['provider'])) {
        $explicitProvider = ([string]$ToolArgs['provider']).Trim().ToLowerInvariant()
        if ($explicitProvider -notin @('azure-devops', 'github', 'jira', 'azure', 'webhook', 'custom-connector', 'generic-mcp', 'reference-mock')) {
            $explicitProvider = ''
        }
    }
    $toolLower = $ToolName.Trim().ToLowerInvariant()
    $intrinsicProvider = ''
    if ($ToolName -match '^(?:mcp_)?azure[-_]devops[-_]|^ado[-_]') { $intrinsicProvider = 'azure-devops' }
    elseif ($ToolName -match '^(?:github-mcp-server-|mcp_github_|gh[-_])|^(?:create_issue|update_issue|create_pull_request|update_pull_request|add_pr_review_comment|add_issue_comment|reply_to_review_thread|reply_and_resolve_review_thread|merge_pull_request)$') { $intrinsicProvider = 'github' }
    elseif ($ToolName -match '^(?i)(?:create|update|delete|add|edit|remove|merge|fork|list|get|read|search|reorder)_(?:[^_]+_)*(?:issue|issues|pull_request|pr_review|review_thread|review_comment|repository|branch|automation|discussion)(?:_.*)?$' -or
        $ToolName -match '^(?i)(?:reply.*review_thread|sub_issue_(?:read|write)|read_github_image|navigate_to_github_item)$') {
        $intrinsicProvider = 'github'
    }
    elseif ($ToolName -match '^(?:mcp_)?jira[-_]') { $intrinsicProvider = 'jira' }
    elseif ($ToolName -match '^(?:mcp_)?azure[-_]') { $intrinsicProvider = 'azure' }
    elseif ($ToolName -match '^(?:mcp_)?webhook[-_]') { $intrinsicProvider = 'webhook' }
    elseif ($ToolName -match '^(?:mcp_)?(?:custom[-_]connector|connector[-_])') { $intrinsicProvider = 'custom-connector' }
    elseif ($ToolName -match '^(?:mcp_)?reference[-_]mock[-_]') { $intrinsicProvider = 'reference-mock' }

    $aliasMatches = [System.Collections.Generic.List[string]]::new()
    foreach ($binding in @($Bindings)) {
        if ($binding -isnot [Collections.IDictionary]) { continue }
        $provider = ([string]$binding['provider']).Trim().ToLowerInvariant()
        if ($provider -notin @('custom-connector', 'generic-mcp', 'reference-mock')) { continue }
        $aliases = [System.Collections.Generic.List[string]]::new()
        foreach ($key in @('serverId')) {
            $value = ([string]$binding[$key]).Trim().ToLowerInvariant()
            if (-not [string]::IsNullOrWhiteSpace($value)) { $aliases.Add($value) }
        }
        $target = $binding['target']
        if ($target -is [Collections.IDictionary]) {
            foreach ($key in @('serverName', 'connectorId', 'endpointNamespace', 'namespace')) {
                $value = ([string]$target[$key]).Trim().ToLowerInvariant()
                if (-not [string]::IsNullOrWhiteSpace($value)) { $aliases.Add($value) }
            }
        }
        foreach ($alias in @($aliases | Select-Object -Unique)) {
            $normalizedAlias = ($alias -replace '[^a-z0-9]+', ' ').Trim()
            if ($normalizedAlias.Length -lt 3) { continue }
            $aliasTokens = @($normalizedAlias -split ' ' | Where-Object { $_.Length -gt 0 })
            $matched = $true
            foreach ($token in $aliasTokens) {
                if ($toolLower -notmatch "(^|[^a-z0-9])$([regex]::Escape($token))([^a-z0-9]|$)") {
                    $matched = $false
                    break
                }
            }
            if ($matched) { $aliasMatches.Add($provider); break }
        }
    }
    $providers = @($aliasMatches | Select-Object -Unique)
    if ($providers.Count -gt 1) {
        Deny-Dispatch "Connection-Isolation Gate (connection-binding-ambiguous): tool '$ToolName' matches multiple configured MCP providers '$($providers -join ', ')'."
    }
    if ([string]::IsNullOrWhiteSpace($intrinsicProvider) -and $providers.Count -eq 1) { $intrinsicProvider = $providers[0] }
    if ([string]::IsNullOrWhiteSpace($intrinsicProvider) -and $ToolName -match '(?i)mcp') { $intrinsicProvider = 'generic-mcp' }
    if (-not [string]::IsNullOrWhiteSpace($explicitProvider) -and
        -not [string]::IsNullOrWhiteSpace($intrinsicProvider) -and
        $explicitProvider -cne $intrinsicProvider) {
        Deny-Dispatch "Connection-Isolation Gate (connection-provider-mismatch): tool '$ToolName' is intrinsically provider '$intrinsicProvider', not '$explicitProvider'."
    }
    if (-not [string]::IsNullOrWhiteSpace($intrinsicProvider)) { return $intrinsicProvider }
    return $explicitProvider
}

function Get-GuardProviderFromDispatch {
    param([string]$AgentName, [Collections.IDictionary]$Dispatch)
    $explicit = [string](Get-GuardObjectValue -Object $Dispatch -Name 'provider')
    $explicitProvider = $explicit.Trim().ToLowerInvariant()
    if (-not [string]::IsNullOrWhiteSpace($explicitProvider) -and
        $explicitProvider -notin @('azure-devops', 'github', 'jira', 'azure', 'webhook', 'custom-connector', 'generic-mcp', 'reference-mock')) {
        $explicitProvider = ''
    }
    $agentLower = $AgentName.Trim().ToLowerInvariant()
    $inferredProvider = ''
    if ($agentLower -in @('ado backlog executor', 'hve-squad:ado-backlog-executor')) { $inferredProvider = 'azure-devops' }
    elseif ($agentLower -in @('github backlog executor', 'hve-squad:github-backlog-executor')) { $inferredProvider = 'github' }
    elseif ($agentLower -in @('jira backlog executor', 'hve-squad:jira-backlog-executor')) { $inferredProvider = 'jira' }
    elseif ($agentLower -match '(?:squad deployer|squad-deployer|azure-diagnose|asbuilt-author)') { $inferredProvider = 'azure' }
    if ([string]::IsNullOrWhiteSpace($inferredProvider)) {
        $raw = [string](Get-GuardObjectValue -Object $Dispatch -Name 'prompt')
        $capability = [string](Get-GuardObjectValue -Object $Dispatch -Name 'capability')
        $context = "$raw $capability".ToLowerInvariant()
        if ($context -match '(?:azure[- ]devops|(?:^|\W)ado(?:\W|$)|work[- ]items?)') { $inferredProvider = 'azure-devops' }
        elseif ($context -match '(?:\bgithub\b|github issues?|github backlog)') { $inferredProvider = 'github' }
        elseif ($context -match '\bjira\b') { $inferredProvider = 'jira' }
        elseif ($context -match '\bazure\b') { $inferredProvider = 'azure' }
        elseif ($context -match '\bwebhook\b') { $inferredProvider = 'webhook' }
        elseif ($context -match 'custom[- ]connector') { $inferredProvider = 'custom-connector' }
        elseif ($context -match '\b(?:mcp|work iq|foundry)\b') { $inferredProvider = 'generic-mcp' }
    }
    if (-not [string]::IsNullOrWhiteSpace($explicitProvider) -and
        -not [string]::IsNullOrWhiteSpace($inferredProvider) -and
        $explicitProvider -cne $inferredProvider) {
        Deny-Dispatch "Connection-Isolation Gate (connection-provider-mismatch): dispatch metadata provider '$explicitProvider' conflicts with inferred provider '$inferredProvider'."
    }
    if (-not [string]::IsNullOrWhiteSpace($inferredProvider)) { return $inferredProvider }
    return $explicitProvider
}

function Get-GuardRequiredDispatchOperation {
    param([Collections.IDictionary]$Dispatch, [int]$TrackerWriteCount = 0)
    $explicit = ([string](Get-GuardObjectValue -Object $Dispatch -Name 'operation')).Trim().ToLowerInvariant()
    $text = [string](Get-GuardObjectValue -Object $Dispatch -Name 'prompt')
    $purpose = ([string](Get-GuardObjectValue -Object $Dispatch -Name 'purpose')).Trim().ToLowerInvariant()
    $inferred = 'read'
    if ($TrackerWriteCount -gt 0 -or
        $text -match '(?i)\b(?:create|update|edit|publish|merge|push|deploy|delete|remove|close|destroy|drop|rollback|restore|terminate|deallocate|migrate|rotate|rename|transfer|comment|upsert|apply|send|sync|start|stop|restart|cancel)\b') {
        $inferred = 'write'
    }
    elseif ($purpose -ceq 'approval' -or $text -match '(?i)\bapprove\b|\bpurpose\s*=\s*approval\b') { $inferred = 'approve' }
    elseif ($purpose -ceq 'notify' -or $text -match '(?i)\bnotify\b|\bpurpose\s*=\s*notify\b') { $inferred = 'notify' }
    if ($inferred -cne 'read') { return $inferred }
    if ($explicit -cin @('read', 'write', 'approve', 'notify', 'diagnose')) { return $explicit }
    return 'read'
}

function Get-GuardRequiredOperation {
    param(
        [string]$Provider,
        [string]$ToolName,
        [Collections.IDictionary]$ToolArgs
    )
    $explicitOperation = if ($ToolArgs.ContainsKey('operation') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['operation'])) {
        [string]$ToolArgs['operation']
    }
    else {
        ''
    }
    $normTool = $ToolName -replace '^(?:(?:mcp_)?azure[-_]devops[-_]|ado[-_]|github-mcp-server-|mcp_github_|gh[-_]|(?:mcp_)?jira[-_]|(?:mcp_)?azure[-_]|(?:mcp_)?webhook[-_]|(?:mcp_)?reference[-_]mock[-_]|(?:mcp_)?custom[-_]connector[-_])', ''
    $method = [string](Get-GuardObjectValue -Object $ToolArgs -Name 'method')
    if ($Provider -ceq 'webhook' -or $normTool -match '(?i)(?:^notify_|^send_notification$|_notification_(?:send|publish)$)') { $reqOp = 'notify' }
    elseif ($Provider -ceq 'github' -and [string](Get-GuardObjectValue -Object $ToolArgs -Name 'event') -ceq 'APPROVE') { $reqOp = 'approve' }
    elseif ($Provider -ceq 'github' -and $normTool -match '(?i)(?:approve|review_approve|pr_review_approve)') { $reqOp = 'approve' }
    elseif ($method -cin @('POST', 'PUT', 'PATCH', 'DELETE') -or
        $normTool -match '(?i)(?:_write$|^write_|create|update|edit|close|reopen|delete|comment|merge|label|upsert|upload|publish|deploy|transition|mutate|pipelines_run|repo_create_branch|^run_|^send_|^post_|(?:^|[-_])(?:add|remove|push|fork|reply|copy|move|rename|reorder|assign|unassign|archive|restore|star|unstar|dismiss|approve|reject|submit|schedule|lock|unlock|pin|unpin|enable|disable|start|stop|restart|set|rerun|cancel|resolve|unresolve|trigger|execute|invoke|action|do_action|mark_answer|unmark_answer)(?:[-_]|$))') {
        $reqOp = 'write'
    }
    elseif ($explicitOperation -cin @('read', 'write', 'approve', 'notify', 'diagnose')) { $reqOp = $explicitOperation }
    else { $reqOp = 'read' }
    $reqOp
}

function Test-GuardLegacyReadSnapshot {
    param(
        [string]$Provider,
        [string]$Operation,
        [Collections.IDictionary]$HookObj,
        [string]$ToolName = '',
        [Collections.IDictionary]$ToolArgs = @{}
    )
    if ($Operation -cnotin @('read', 'diagnose') -or
        -not $HookObj.ContainsKey('connectionSnapshot') -or
        $HookObj['connectionSnapshot'] -isnot [Collections.IDictionary]) {
        return $false
    }
    $snapshot = $HookObj['connectionSnapshot']
    if ([string]$snapshot['provider'] -cne $Provider -or
        [string]$snapshot['bindingId'] -cne 'legacy-default' -or
        [string]$snapshot['scope'] -cne 'legacy-default' -or
        [string]$snapshot['isolationMode'] -cne 'legacy-single-target' -or
        [string]$snapshot['targetFingerprint'] -notmatch '^sha256:[0-9a-f]{64}$' -or
        [string]$snapshot['authRefDigest'] -notmatch '^sha256:[0-9a-f]{64}$' -or
        [string]$snapshot['snapshotHash'] -notmatch '^sha256:[0-9a-f]{64}$' -or
        [string]$snapshot['dispatchIdentityDigest'] -notmatch '^sha256:[0-9a-f]{64}$' -or
        [string]$snapshot['namespaceKey'] -notmatch '^ns-[0-9a-f]{16}$') {
        return $false
    }
    if ($snapshot['target'] -isnot [Collections.IDictionary] -or [string]::IsNullOrWhiteSpace([string]$snapshot['authRef'])) {
        return $false
    }
    $modulePaths = @(
        (Join-Path $PSScriptRoot '../../skills/squad/scripts/SquadConnectionBinding.psm1'),
        (Join-Path $PSScriptRoot '../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1'),
        (Join-Path $PSScriptRoot 'runtime/SquadConnectionBinding.psm1')
    )
    $moduleMatches = @($modulePaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1)
    if ($moduleMatches.Count -eq 0 -or [string]::IsNullOrWhiteSpace([string]$moduleMatches[0])) {
        return $false
    }
    $modulePath = [string]$moduleMatches[0]
    Import-Module $modulePath -Force
    $snapshotCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $snapshot
    if (-not $snapshotCheck.valid) {
        return $false
    }
    $adapterModulePath = $modulePath.Replace('SquadConnectionBinding.psm1', 'SquadProviderAdapter.psm1')
    if (-not (Test-Path -LiteralPath $adapterModulePath -PathType Leaf)) {
        return $false
    }
    Import-Module $adapterModulePath -Force
    $invocation = Test-SquadProviderInvocation -Snapshot $snapshot -ToolName $ToolName -ToolParameters $ToolArgs -Operation $Operation
    if ($invocation.status -ne 'ok') {
        return $false
    }
    $hookSession = if ($HookObj.ContainsKey('sessionId')) { [string]$HookObj['sessionId'] } elseif ($HookObj.ContainsKey('session_id')) { [string]$HookObj['session_id'] } else { '' }
    return ([string]::IsNullOrWhiteSpace($hookSession) -or [string]$snapshot['sessionId'] -ceq $hookSession)
}

function Invoke-DirectProviderToolGuard {
    param(
        [string]$RepoRoot,
        [Collections.IDictionary]$HookObj,
        [string]$ToolName,
        $ToolArguments
    )
    # Ownership reads only top-level hook context, so a standalone call gets no
    # decision before its arguments matter.
    if (-not (Test-GuardSquadManagedContext -RepoRoot $RepoRoot -HookObj $HookObj)) {
        return
    }
    $parsedArguments = ConvertTo-GuardToolArguments -Value $ToolArguments
    $ToolArgs = $parsedArguments.Arguments

    $provider = Resolve-GuardProviderFromTool -ToolName $ToolName -ToolArgs $ToolArgs
    $connFiles = @(Get-GuardConnectionFiles -RepoRoot $RepoRoot -HookObj $HookObj)
    if ([string]::IsNullOrWhiteSpace($provider)) {
        $aliasBindings = [System.Collections.Generic.List[object]]::new()
        foreach ($connectionFile in $connFiles) {
            try {
                $aliasDocument = [IO.File]::ReadAllText($connectionFile) | ConvertFrom-Json -AsHashtable
                if ($aliasDocument -is [Collections.IDictionary] -and $aliasDocument['bindings'] -is [array]) {
                    foreach ($candidate in @($aliasDocument['bindings'])) {
                        if ($candidate -is [Collections.IDictionary]) { $aliasBindings.Add($candidate) }
                    }
                }
            }
            catch {
                continue
            }
        }
        $provider = Resolve-GuardProviderFromTool -ToolName $ToolName -ToolArgs $ToolArgs -Bindings @($aliasBindings)
        if ([string]::IsNullOrWhiteSpace($provider)) { return }
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$parsedArguments.Error)) {
        Deny-Dispatch "Connection-Isolation Gate (connection-target-verification-failed): provider '$provider' tool '$ToolName' arguments are not a JSON object, so this Squad-managed call cannot be verified."
    }
    $allBindings = @(if ($connFiles.Count -gt 0) { Read-GuardConnectionBindings -ConnFiles $connFiles })
    if ([string]::IsNullOrWhiteSpace($provider)) { return }
    $reqOp = Get-GuardRequiredOperation -Provider $provider -ToolName $ToolName -ToolArgs $ToolArgs

    if ($connFiles.Count -eq 0) {
        if (Test-GuardLegacyReadSnapshot -Provider $provider -Operation $reqOp -HookObj $HookObj -ToolName $ToolName -ToolArgs $ToolArgs) {
            $script:GuardSquadCheckPassed = $true
            return
        }
        if ($reqOp -cin @('write', 'approve', 'notify')) {
            Stop-GuardForConnectionSetup -HookObj $HookObj -Provider $provider -Operation $reqOp -ToolName $ToolName -ToolArgs $ToolArgs
        }
        Deny-Dispatch "Connection-Isolation Gate: provider '$provider' has no adapter-proven single-target legacy snapshot for operation '$reqOp' (connection-binding-not-found)."
    }

    $providerBindings = @($allBindings | Where-Object { [string]$_['provider'] -ceq $provider })
    if ($providerBindings.Count -eq 0) {
        if ($allBindings.Count -eq 0 -and (Test-GuardLegacyReadSnapshot -Provider $provider -Operation $reqOp -HookObj $HookObj -ToolName $ToolName -ToolArgs $ToolArgs)) {
            $script:GuardSquadCheckPassed = $true
            return
        }
        if ($reqOp -cin @('write', 'approve', 'notify')) {
            Stop-GuardForConnectionSetup -HookObj $HookObj -Provider $provider -Operation $reqOp -ToolName $ToolName -ToolArgs $ToolArgs
        }
        Deny-Dispatch "Connection-Isolation Gate: provider '$provider' has no exact active binding in configured connections.json scopes (connection-binding-not-found)."
    }

    $callerSessionId = if ($HookObj.ContainsKey('sessionId') -and -not [string]::IsNullOrWhiteSpace([string]$HookObj['sessionId'])) {
        [string]$HookObj['sessionId']
    }
    elseif ($HookObj.ContainsKey('session_id') -and -not [string]::IsNullOrWhiteSpace([string]$HookObj['session_id'])) {
        [string]$HookObj['session_id']
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID)) {
        [string]$env:HVE_SQUAD_SESSION_ID
    }
    else { '' }

    $explicitBindingId = if ($ToolArgs.ContainsKey('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['bindingId'])) {
        [string]$ToolArgs['bindingId']
    }
    elseif ($ToolArgs.ContainsKey('connectionBindingId') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['connectionBindingId'])) {
        [string]$ToolArgs['connectionBindingId']
    }
    elseif ($HookObj.ContainsKey('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$HookObj['bindingId'])) {
        [string]$HookObj['bindingId']
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_CONNECTION_BINDING)) {
        [string]$env:HVE_SQUAD_CONNECTION_BINDING
    }
    else { '' }

    $leaseRoot = Get-GuardLeaseRoot -HookObj $HookObj
    $activeLeases = @(Get-ActiveGuardLeases -LeaseRoot $leaseRoot)
    $hostProof = Test-GuardHostIsolationProof -HookObj $HookObj
    if ($hostProof.Provided -and -not $hostProof.Verified) {
        $proofBinding = if (-not [string]::IsNullOrWhiteSpace($explicitBindingId)) { $explicitBindingId }
        elseif ($providerBindings.Count -eq 1) { [string]($providerBindings[0]['bindingId'] ?? $providerBindings[0]['id']) }
        else { 'selected' }
        Stop-GuardForUnavailableIsolation -BindingId $proofBinding -ToolName $ToolName
    }

    $argSessionId = if ($ToolArgs.ContainsKey('sessionId') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['sessionId'])) {
        [string]$ToolArgs['sessionId']
    }
    elseif ($ToolArgs.ContainsKey('session_id') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['session_id'])) {
        [string]$ToolArgs['session_id']
    }
    else { '' }
    if (-not [string]::IsNullOrWhiteSpace($argSessionId) -and ([string]::IsNullOrWhiteSpace($callerSessionId) -or $argSessionId -cne $callerSessionId)) {
        Deny-Dispatch "Connection-Isolation Gate: direct provider tool '$ToolName' sessionId '$argSessionId' does not match host session '$callerSessionId' (connection-session-lease-mismatch; connection-isolation-unavailable)."
    }

    # Match active lease owned by the authoritative host session only
    $matchedLease = $null
    if (-not [string]::IsNullOrWhiteSpace($callerSessionId)) {
        $callerAllLeases = @($activeLeases | Where-Object { [string]$_['sessionId'] -ceq $callerSessionId })
        $sessionLeases = @($callerAllLeases | Where-Object {
            [string]::IsNullOrWhiteSpace($explicitBindingId) -or [string]$_['bindingId'] -ceq $explicitBindingId
        })
        if ($sessionLeases.Count -gt 0) {
            $matchedLease = $sessionLeases[0]
        }
        elseif ($callerAllLeases.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($explicitBindingId)) {
            Deny-Dispatch "Connection-Isolation Gate: direct provider tool '$ToolName' binding '$explicitBindingId' does not match the active lease owned by session '$callerSessionId' (connection-session-lease-mismatch; connection-isolation-unavailable)."
        }
    }

    $selectedBinding = $null
    if ($null -ne $matchedLease) {
        $leaseBindId = [string]$matchedLease['bindingId']
        $cand = @(
            foreach ($candidateBinding in $providerBindings) {
                $candidateId = [string]($candidateBinding['bindingId'] ?? $candidateBinding['id'])
                if ($candidateId -cne $leaseBindId) { continue }
                if ($matchedLease.ContainsKey('targetFingerprint') -and
                    (Get-GuardTargetFingerprint -Binding $candidateBinding) -cne [string]$matchedLease['targetFingerprint']) { continue }
                $candidateAuthDigest = Get-GuardAuthRefDigest -Binding $candidateBinding
                if ($matchedLease.ContainsKey('authRefDigest') -and
                    $candidateAuthDigest -cne [string]$matchedLease['authRefDigest']) { continue }
                $candidateBinding
            }
        )
        if ($cand.Count -ne 1) {
            Deny-Dispatch "Connection-Isolation Gate: active lease binding '$leaseBindId' no longer exists in connections.json (connection-binding-missing)."
        }
        $selectedBinding = $cand[0]
        Test-GuardBindingIdentityAgainstLease -Binding $selectedBinding -Lease $matchedLease
    }
    elseif (-not [string]::IsNullOrWhiteSpace($explicitBindingId)) {
        $cand = @($providerBindings | Where-Object { [string]($_['bindingId'] ?? $_['id']) -ceq $explicitBindingId })
        if ($cand.Count -eq 0) {
            if ($reqOp -cin @('write', 'approve', 'notify')) {
                Stop-GuardForConnectionSetup -HookObj $HookObj -Provider $provider -Operation $reqOp -ToolName $ToolName -ToolArgs $ToolArgs
            }
            Deny-Dispatch "Connection-Isolation Gate: binding '$explicitBindingId' does not exist in active connections.json (connection-binding-missing)."
        }
        $selectedBinding = $cand[0]
    }
    elseif ($providerBindings.Count -eq 1) {
        $selectedBinding = $providerBindings[0]
    }
    else {
        Deny-Dispatch "Connection-Isolation Gate: multiple bindings exist for provider '$provider'; an active session lease or explicit bindingId is required before calling '$ToolName' (connection-isolation-unavailable)."
    }

    $bindId = [string]($selectedBinding['bindingId'] ?? $selectedBinding['id'])
    $statusVal = if ($selectedBinding.ContainsKey('status') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['status'])) { [string]$selectedBinding['status'] } else { 'active' }
    if ($statusVal -cne 'active' -or [string]$selectedBinding['targetFingerprint'] -ceq 'target-specific-pending-298' -or $bindId -ceq 'pending-connection-binding-298') {
        Deny-Dispatch "Connection-Isolation Gate: binding '$bindId' is not active ($statusVal) (connection-binding-pending)."
    }
    $hostSnapshot = $HookObj['connectionSnapshot']
    if ($hostSnapshot -is [Collections.IDictionary]) {
        $snapshotCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $hostSnapshot
        if (-not $snapshotCheck.valid -or
            [string]$hostSnapshot['bindingId'] -cne $bindId -or
            [string]$hostSnapshot['targetFingerprint'] -cne (Get-GuardTargetFingerprint -Binding $selectedBinding) -or
            [string]$hostSnapshot['authRefDigest'] -cne (Get-GuardAuthRefDigest -Binding $selectedBinding)) {
            Deny-Dispatch "Connection-Isolation Gate (connection-identity-drift): host connection snapshot does not match binding '$bindId'."
        }
    }

    $isoMode = if ($selectedBinding.ContainsKey('isolationMode') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['isolationMode'])) { [string]$selectedBinding['isolationMode'] } else { 'strict' }
    if ($isoMode -ceq 'strict' -and $null -eq $matchedLease -and -not $hostProof.Verified) {
        Stop-GuardForUnavailableIsolation -BindingId $bindId -ToolName $ToolName
    }

    # Check authRef / authRefDigest override attempt
    $expectedAuthRef = [string]$selectedBinding['authRef']
    $expectedAuthDigest = if ($selectedBinding.ContainsKey('authRefDigest') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['authRefDigest'])) {
        [string]$selectedBinding['authRefDigest']
    }
    else {
        Get-GuardSha256Hex -Text "authRef:$(([string]$selectedBinding['provider']).Trim().ToLowerInvariant())`:$expectedAuthRef"
    }
    if ($ToolArgs.ContainsKey('authRef') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['authRef']) -and ([string]$ToolArgs['authRef'] -cne $expectedAuthRef)) {
        Deny-Dispatch "Connection-Isolation Gate: tool invocation authRef '$($ToolArgs['authRef'])' drifted from pinned binding '$bindId' authRef '$expectedAuthRef' (connection-identity-drift)."
    }
    if ($ToolArgs.ContainsKey('authRefDigest') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['authRefDigest']) -and ([string]$ToolArgs['authRefDigest'] -cne $expectedAuthDigest)) {
        Deny-Dispatch "Connection-Isolation Gate: tool invocation authRefDigest '$($ToolArgs['authRefDigest'])' drifted from pinned binding '$bindId' (connection-identity-drift)."
    }

    # Determine required operation
    $allowedOps = @($selectedBinding['allowedOperations'] | ForEach-Object { [string]$_ })
    if ($allowedOps.Count -gt 0 -and $reqOp -cnotin $allowedOps) {
        Deny-Dispatch "Connection-Isolation Gate: tool '$ToolName' requires operation '$reqOp', which is not allowed by binding '$bindId' (connection-binding-unauthorized-operation)."
    }
    $allowedRoles = @($selectedBinding['allowedRoles'] | ForEach-Object { [string]$_ })
    if (-not (Test-GuardCallRole -HookObj $HookObj -AllowedRoles $allowedRoles -RepoRoot $RepoRoot)) {
        Deny-Dispatch "Connection-Isolation Gate: active Squad role could not be authorized by binding '$bindId' allowedRoles (connection-binding-unauthorized-role)."
    }
    if ($isoMode -ceq 'legacy-single-target' -and $reqOp -cin @('write', 'approve', 'notify')) {
        Deny-Dispatch "Connection-Isolation Gate: mutating operation '$reqOp' on '$ToolName' is blocked under legacy-single-target mode (connection-isolation-unavailable)."
    }

    $target = $selectedBinding['target']
    if ($target -is [Collections.IDictionary]) {
        switch ($provider) {
            'azure-devops' {
                $expOrg = [string]$target['organization']
                $expProj = [string]$target['project']
                $expRepo = if ($target.ContainsKey('repository')) { [string]$target['repository'] } else { '' }
                $actProj = if ($ToolArgs.ContainsKey('project')) { [string]$ToolArgs['project'] } else { '' }
                if ([string]::IsNullOrWhiteSpace($actProj) -or $actProj -cne $expProj) {
                    Deny-Dispatch "Connection-Isolation Gate: Azure DevOps tool '$ToolName' requires project '$expProj', got '$actProj' (connection-target-verification-failed)."
                }
                if ($ToolArgs.ContainsKey('organization') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['organization']) -and ([string]$ToolArgs['organization'] -cne $expOrg)) {
                    Deny-Dispatch "Connection-Isolation Gate: Azure DevOps tool '$ToolName' organization '$($ToolArgs['organization'])' does not match pinned '$expOrg' (connection-target-verification-failed)."
                }
                $actualRepo = if ($ToolArgs.ContainsKey('repository')) {
                    [string]$ToolArgs['repository']
                }
                elseif ($ToolArgs.ContainsKey('repositoryId')) {
                    [string]$ToolArgs['repositoryId']
                }
                elseif ($ToolArgs.ContainsKey('repositoryNameOrId')) {
                    [string]$ToolArgs['repositoryNameOrId']
                }
                else {
                    ''
                }
                if (-not [string]::IsNullOrWhiteSpace($expRepo) -and -not [string]::IsNullOrWhiteSpace($actualRepo) -and ($actualRepo -cne $expRepo)) {
                    Deny-Dispatch "Connection-Isolation Gate: Azure DevOps tool '$ToolName' repository '$actualRepo' does not match pinned '$expRepo' (connection-target-verification-failed)."
                }
            }
            'github' {
                $expHost = [string]$target['host']
                $expAcc = [string]$target['account']
                $expRepo = [string]$target['repository']
                $expPurp = [string]$target['purpose']
                if ($ToolName -match '(?i)noodle' -and $reqOp -cin @('write', 'approve', 'notify')) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub repository binding '$bindId' cannot prove Noodle/workstream scope for '$ToolName' (connection-target-verification-failed)."
                }
                if ($reqOp -ceq 'approve' -and $expPurp -cne 'approval') {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub approval requires target.purpose 'approval' (connection-binding-unauthorized-operation)."
                }
                $ownerVal = if ($ToolArgs.ContainsKey('owner')) { [string]$ToolArgs['owner'] }
                elseif ($ToolArgs.ContainsKey('account')) { [string]$ToolArgs['account'] }
                elseif ($ToolArgs.ContainsKey('organization')) { [string]$ToolArgs['organization'] }
                else { '' }
                $repoVal = if ($ToolArgs.ContainsKey('repo')) { [string]$ToolArgs['repo'] }
                elseif ($ToolArgs.ContainsKey('repository')) { [string]$ToolArgs['repository'] }
                elseif ($ToolArgs.ContainsKey('repo_full_name')) { [string]$ToolArgs['repo_full_name'] }
                elseif ($ToolArgs.ContainsKey('name') -and $ToolName -match '(?i)(?:repository)') { [string]$ToolArgs['name'] }
                else { '' }
                if ([string]::IsNullOrWhiteSpace($ownerVal) -and $repoVal -match '^(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+)$') {
                    $ownerVal = $Matches['owner']
                    $repoVal = $Matches['repo']
                }
                $hasPinnedTarget = $null -ne $matchedLease
                $hostSnapshot = $HookObj['connectionSnapshot']
                if (-not $hasPinnedTarget -and $hostSnapshot -is [Collections.IDictionary]) {
                    $hasPinnedTarget = (
                        [string]$hostSnapshot['bindingId'] -ceq $bindId -and
                        [string]$hostSnapshot['targetFingerprint'] -ceq (Get-GuardTargetFingerprint -Binding $selectedBinding) -and
                        [string]$hostSnapshot['authRefDigest'] -ceq (Get-GuardAuthRefDigest -Binding $selectedBinding)
                    )
                }
                if (-not [string]::IsNullOrWhiteSpace($ownerVal) -and -not $ownerVal.Equals($expAcc, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub owner '$ownerVal' does not match pinned '$expAcc' (connection-target-verification-failed)."
                }
                $expSlug = "$expAcc/$expRepo"
                if (-not [string]::IsNullOrWhiteSpace($repoVal) -and -not $repoVal.Equals($expRepo, [System.StringComparison]::OrdinalIgnoreCase) -and -not $repoVal.Equals($expSlug, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub repository '$repoVal' does not match pinned '$expSlug' (connection-target-verification-failed)."
                }
                if ($reqOp -cin @('write', 'approve', 'notify') -and
                    ([string]::IsNullOrWhiteSpace($ownerVal) -or [string]::IsNullOrWhiteSpace($repoVal)) -and
                    -not $hasPinnedTarget) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub tool '$ToolName' cannot prove exact '$expAcc/$expRepo' target identity for operation '$reqOp' (connection-target-verification-failed)."
                }
                if ($ToolArgs.ContainsKey('host') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['host']) -and -not ([string]$ToolArgs['host']).Equals($expHost, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub host '$($ToolArgs['host'])' does not match pinned '$expHost' (connection-target-verification-failed)."
                }
            }
            'jira' {
                $expSite = [string]$target['site']
                $expKey = [string]$target['projectKey']
                $actKey = if ($ToolArgs.ContainsKey('projectKey')) { [string]$ToolArgs['projectKey'] } elseif ($ToolArgs.ContainsKey('project')) { [string]$ToolArgs['project'] } else { '' }
                if ([string]::IsNullOrWhiteSpace($actKey) -or $actKey -cne $expKey) {
                    Deny-Dispatch "Connection-Isolation Gate: Jira tool '$ToolName' requires projectKey '$expKey', got '$actKey' (connection-target-verification-failed)."
                }
                if ($ToolArgs.ContainsKey('site') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['site']) -and -not ([string]$ToolArgs['site']).Equals($expSite, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: Jira site '$($ToolArgs['site'])' does not match pinned '$expSite' (connection-target-verification-failed)."
                }
            }
            'azure' {
                $expSub = [string]$target['subscriptionId']
                $actSub = if ($ToolArgs.ContainsKey('subscriptionId')) { [string]$ToolArgs['subscriptionId'] } else { '' }
                if ([string]::IsNullOrWhiteSpace($actSub) -or -not $actSub.Equals($expSub, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: Azure tool '$ToolName' requires subscriptionId '$expSub', got '$actSub' (connection-target-verification-failed)."
                }
            }
            'webhook' {
                $expHost = [string]$target['endpointHost']
                $expChan = [string]$target['channelId']
                $actHost = if ($ToolArgs.ContainsKey('endpointHost')) { [string]$ToolArgs['endpointHost'] } else { '' }
                $actChan = if ($ToolArgs.ContainsKey('channelId')) { [string]$ToolArgs['channelId'] } else { '' }
                if ([string]::IsNullOrWhiteSpace($actHost) -or -not $actHost.Equals($expHost, [System.StringComparison]::OrdinalIgnoreCase) -or $actChan -cne $expChan) {
                    Deny-Dispatch "Connection-Isolation Gate: Webhook tool '$ToolName' target mismatch for '$expHost/$expChan' (connection-target-verification-failed)."
                }
            }
            default {
                foreach ($targetKey in @($target.Keys | ForEach-Object { [string]$_ })) {
                    if ($ToolArgs.ContainsKey($targetKey) -and
                        -not ([string]$ToolArgs[$targetKey]).Equals([string]$target[$targetKey], [System.StringComparison]::Ordinal)) {
                        Deny-Dispatch "Connection-Isolation Gate: provider '$provider' tool '$ToolName' target.$targetKey '$($ToolArgs[$targetKey])' does not match pinned '$($target[$targetKey])' (connection-target-verification-failed)."
                    }
                }
            }
        }
    }
    $script:GuardSquadCheckPassed = $true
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

try {
    $script:GuardSquadCheckPassed = $false
    # Hosts send UTF-8, but [Console]::In would decode it in the Windows console code page and
    # garble non-ASCII paths. The BOM appears when dispatch-guards-entry.ps1 forwards the payload
    # through .NET Framework's Process.StandardInput on a UTF-8 console.
    $stdinBuffer = [System.IO.MemoryStream]::new()
    [Console]::OpenStandardInput().CopyTo($stdinBuffer)
    $inputText = [System.Text.Encoding]::UTF8.GetString($stdinBuffer.ToArray()).TrimStart([char]0xFEFF)
    if ([string]::IsNullOrWhiteSpace($inputText)) { Write-GuardNoDecision }
    $hook = $inputText | ConvertFrom-Json -AsHashtable
    if ($hook -isnot [Collections.IDictionary]) { throw 'Expected a hook input object.' }
    $rawCwd = if ($hook['cwd']) { ConvertFrom-VerbatimWindowsPath ([string]$hook['cwd']) } else { $null }
    $repo = if ($rawCwd) { ConvertFrom-VerbatimWindowsPath (Resolve-Path -LiteralPath $rawCwd).ProviderPath } else { ConvertFrom-VerbatimWindowsPath (Get-Location).ProviderPath }
    $calls = @()
    $providerCalls = @()
    if ($hook.ContainsKey('toolCalls')) {
        $batchDecisions = [System.Collections.Generic.List[object]]::new()
        $batchWithoutOpinion = $false
        $batchScript = $MyInvocation.MyCommand.Path
        if ([string]::IsNullOrWhiteSpace($batchScript)) { Deny-Dispatch 'dispatch-guards: cannot resolve the hook script for batch evaluation.' }
        foreach ($rawCall in @($hook['toolCalls'])) {
            if ($rawCall -isnot [Collections.IDictionary] -or [string]::IsNullOrWhiteSpace([string]$rawCall['name'])) {
                Deny-Dispatch 'dispatch-guards: invalid batched tool call.'
            }
            $callArgs = if ($rawCall.ContainsKey('args')) { $rawCall['args'] }
            elseif ($rawCall.ContainsKey('arguments')) { $rawCall['arguments'] }
            else { @{} }
            $childHook = [ordered]@{}
            foreach ($key in $hook.Keys) {
                if ([string]$key -in @('toolCalls', 'toolName', 'tool_name', 'toolArgs', 'tool_input', 'arguments')) { continue }
                $childHook[[string]$key] = $hook[$key]
            }
            $childHook['toolName'] = [string]$rawCall['name']
            $childHook['toolArgs'] = $callArgs
            $childInput = $childHook | ConvertTo-Json -Depth 32 -Compress
            $childOutput = (
                $childInput | & (Get-Process -Id $PID).Path -NoProfile -File $batchScript 2>&1 | Out-String
            ).Trim()
            if ($LASTEXITCODE -ne 0) {
                Deny-Dispatch "dispatch-guards: batched call '$($rawCall['name'])' failed hook evaluation."
            }
            if ([string]::IsNullOrWhiteSpace($childOutput)) {
                $batchWithoutOpinion = $true
                continue
            }
            try {
                $decision = $childOutput | ConvertFrom-Json -AsHashtable
            }
            catch {
                Deny-Dispatch "dispatch-guards: batched call '$($rawCall['name'])' returned invalid hook JSON."
            }
            if ($decision -isnot [Collections.IDictionary]) {
                Deny-Dispatch "dispatch-guards: batched call '$($rawCall['name'])' returned an invalid decision."
            }
            if ($decision.Count -eq 0) {
                $batchWithoutOpinion = $true
                continue
            }
            if ([string]$decision['permissionDecision'] -notin @('allow', 'ask', 'deny')) {
                Deny-Dispatch "dispatch-guards: batched call '$($rawCall['name'])' returned an invalid decision."
            }
            $batchDecisions.Add($decision)
        }
        $denials = @($batchDecisions | Where-Object { [string]$_['permissionDecision'] -ceq 'deny' })
        $questions = @($batchDecisions | Where-Object { [string]$_['permissionDecision'] -ceq 'ask' })
        if ($denials.Count -gt 0) {
            [Console]::Out.WriteLine(($denials[0] | ConvertTo-Json -Compress))
            exit 0
        }
        if ($questions.Count -gt 0) {
            [Console]::Out.WriteLine(($questions[0] | ConvertTo-Json -Compress))
            exit 0
        }
        # Grant only when every batched call passed a Squad check; otherwise keep host defaults.
        if ($batchDecisions.Count -gt 0 -and -not $batchWithoutOpinion) {
            [Console]::Out.WriteLine('{"permissionDecision":"allow"}')
            exit 0
        }
        Write-GuardNoDecision
    }
    else {
        $topToolName = if ($hook.ContainsKey('toolName')) { [string]$hook['toolName'] } elseif ($hook.ContainsKey('tool_name')) { [string]$hook['tool_name'] } else { 'task' }
        $arguments = if ($hook.ContainsKey('toolArgs')) { $hook['toolArgs'] } elseif ($hook.ContainsKey('tool_input')) { $hook['tool_input'] } else { $hook['arguments'] }
        if ($topToolName -in @('task', 'Agent', '')) {
            $calls = @(@{ name = 'task'; args = $arguments })
        }
        else {
            $providerCalls = @(@{ name = $topToolName; args = $arguments })
        }
    }

    foreach ($pCall in $providerCalls) {
        # Arguments are parsed inside the guard, after the ownership check.
        Invoke-DirectProviderToolGuard -RepoRoot $repo -HookObj $hook -ToolName ([string]$pCall.name) -ToolArguments $pCall.args
    }
    if ($calls.Count -eq 0) {
        if ($script:GuardSquadCheckPassed) {
            [Console]::Out.WriteLine('{"permissionDecision":"allow"}')
            exit 0
        }
        Write-GuardNoDecision
    }
    $module = Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath '..', 'skills', 'squad', 'scripts', 'SquadCoordinator.psm1'
    if (-not (Test-Path -LiteralPath $module)) {
        $module = Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath '..', 'squad-src', '.github', 'skills', 'squad', 'scripts', 'SquadCoordinator.psm1'
    }
    if (-not (Test-Path -LiteralPath $module)) { $module = Join-Path -Path $PSScriptRoot -ChildPath 'runtime' -AdditionalChildPath 'SquadCoordinator.psm1' }
    Import-Module $module -Force
    $agents = Get-SquadAgentIndex $repo

    $squadDispatchEvaluated = $false
    $squadSessionMarked = $false
    foreach ($call in $calls) {
        $dispatch = $call.args
        if ($dispatch -is [string]) { $dispatch = $dispatch | ConvertFrom-Json -AsHashtable }
        if ($null -eq $dispatch) { $dispatch = @{} }
        if ($dispatch -isnot [Collections.IDictionary]) { throw 'Expected task arguments as an object.' }
        $agentType = if ($dispatch['agent_type']) { [string]$dispatch['agent_type'] } else { [string]$dispatch['agentName'] }
        if ([string]::IsNullOrWhiteSpace($agentType)) {
            if (Test-GuardSquadManagedContext -RepoRoot $repo -HookObj $hook) {
                Deny-Dispatch 'dispatch-guards: task call is missing agent_type or agentName.'
            }
            continue
        }
        $agentName = $agentType
        if (-not $agents.ContainsKey($agentName) -and $agentType.Contains(':')) {
            $stem = ($agentType -split ':')[-1]
            $nativeMatches = @($agents.Values | Where-Object { ([IO.Path]::GetFileName($_.path) -replace '\.agent\.md$', '') -ceq $stem })
            if ($nativeMatches.Count -gt 1) { Deny-Dispatch "Ambiguous native agent '$agentType'; resolve its installed definition before dispatch." }
            if ($nativeMatches.Count -eq 1) { $agentName = $nativeMatches[0].name }
        }
        $isSquadDispatch = Test-GuardSquadDispatchAgent -AgentType $agentType -AgentName $agentName -AgentIndex $agents
        if ($isSquadDispatch -and -not $squadSessionMarked) {
            # A dispatch of a Squad agent is an unambiguous Squad signal for this session.
            $null = Write-SquadSessionMarker -LeaseRoot (Get-GuardLeaseRoot -HookObj $hook) `
                -SessionId (Get-GuardPayloadSessionId -HookObj $hook) -Signal 'task-dispatch'
            $squadSessionMarked = $true
        }
        if (-not $isSquadDispatch -and
            -not (Test-GuardSquadManagedContext -RepoRoot $repo -HookObj $hook)) {
            continue
        }
        $squadDispatchEvaluated = $true
        $raw = $dispatch | ConvertTo-Json -Depth 20 -Compress
        $squadBase = Join-Path -Path $repo -ChildPath '.copilot-tracking' -AdditionalChildPath 'squad'
        $root = $squadBase
        # A mention in task content cannot choose a different squad's intake verdict.
        $intakeRoot = $squadBase
        $federationPath = Join-Path $squadBase 'federation.md'
        if (Test-Path -LiteralPath $federationPath -PathType Leaf) {
            $scope = [regex]::Match([string]$dispatch['prompt'],
                '\ASquad root: \.copilot-tracking[\\/]squad[\\/]members[\\/](?<member>[a-z0-9]+(?:-[a-z0-9]+)*)(?:\r?\n|\z)')
            $members = @(Read-SquadTables $federationPath | Where-Object {
                    'Sub-squad' -in $_.Header -and 'Location' -in $_.Header -and 'Kind' -in $_.Header
                } | ForEach-Object Rows | Where-Object {
                    $_.Kind -ceq 'in-repo' -and $_['Sub-squad'] -cmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -and
                    ($_['Location'] -replace '\\', '/').TrimEnd('/') -ceq "members/$($_['Sub-squad'])"
                })
            if ($scope.Success) {
                $selectedMember = @($members | Where-Object { $_['Sub-squad'] -ceq $scope.Groups['member'].Value })
                if ($selectedMember.Count -ne 1) { Deny-Dispatch 'Intake Gate: Squad root must identify exactly one registered federation member.' }
                $intakeRoot = Resolve-SquadRepositoryPath -RepoRoot $repo -Path (Join-Path $squadBase $selectedMember[0].Location)
                $root = $intakeRoot
            }
            else {
                foreach ($entry in $members) {
                    $candidate = Join-Path $squadBase $entry.Location
                    if (Get-SquadIntakeHold -SquadRoot $candidate) {
                        Deny-Dispatch 'Intake Gate: a federation member is Not-Ready. Specify its dispatch scope in the Squad root field before starting a worker.'
                    }
                }
            }
        }

        $roster = $null
        $intakeHold = Get-SquadIntakeHold -SquadRoot $intakeRoot
        if ($intakeHold) {
            $root = $intakeRoot
            $roles = @()
            if ($agents.ContainsKey($agentName) -and $agents[$agentName].dispatchable -and
                (Test-Path -LiteralPath (Join-Path $root 'team.md') -PathType Leaf)) {
                $roster = @(Get-SquadRoster $root -KeepRetired)
                $rows = @(Get-DispatchRosterRow -Roster $roster -AgentName $agentName)
                $roles = @($rows | ForEach-Object Role | Sort-Object -Unique -CaseSensitive)
            }
            $taskName = if ($dispatch['name']) { [string]$dispatch['name'] } else { [string]$dispatch['description'] }
            $topic = $intakeHold.TopicId
            $role = if ($roles.Count -eq 1) { $roles[0] } else { '' }
            $validation = $role -ceq 'intake-validator'
            $canRemediate = $intakeHold.CanRemediate -and $role -cin @('analyst', 'product-owner')
            $remediation = $topic -and $canRemediate -and $taskName -ceq "intake-remediation-$topic"
            $isScribe = $role -ceq 'scribe' -and $agentName -ceq 'Squad Scribe'
            $handoff = $topic -and $isScribe -and $taskName -ceq "intake-handoff-$topic"
            if (-not ($validation -or $remediation -or $handoff)) {
                Deny-Dispatch 'Intake Gate: the latest Intake Readiness Verdict is Not-Ready. Only the roster intake validator, scoped intake remediation, and intake bookkeeping can run until a new verdict clears the gate.'
            }
        }
        elseif ($root -eq $squadBase) {
            # Keep legacy member model routing for older prompts when no intake hold applies.
            $member = [regex]::Match($raw, 'members[\\/]+([A-Za-z0-9_-]+)')
            if ($member.Success) {
                $name = $member.Groups[1].Value
                if ($name -cnotmatch '^[a-z0-9][a-z0-9-]*$') { Deny-Dispatch "Federation member '$name' must be lower-kebab-case." }
                $memberRoot = Join-Path -Path $squadBase -ChildPath 'members' -AdditionalChildPath $name
                if (Test-Path -LiteralPath (Join-Path $memberRoot 'team.md') -PathType Leaf) { $root = $memberRoot }
            }
        }

        $tracker = '(work items?|jira( (issues?|tickets?))?|github issues?|azure devops|ado|issue tracker|backlog handoff)'
        $verb = '(create|push|apply|sync)'
        $writes = @([regex]::Matches($raw, "(?i)[^.;]{0,40}\b$verb\b[^.;]{0,40}\b$tracker\b|[^.;]{0,40}\b$tracker\b[^.;]{0,15}\b$verb\b") |
                Where-Object { $_.Value -notmatch "(?i)(\bnot|\bnever|\bwithout|n't)\s+(\w+\s+){0,2}$verb\b" })
        if ($writes.Count -and $agentName -notin @('Squad Scribe', 'Squad Backlog Executor')) {
            Deny-Dispatch 'Tracker-Write Gate: only Squad Backlog Executor may perform a tracker write, with recorded approval.'
        }

        $connFiles = @(
            @(
                (Join-Path $root 'connections.json')
                (Join-Path $squadBase 'connections.json')
                (Join-Path $squadBase 'workspace-connections.json')
            ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -Unique
        )
        $externalAgents = @('Squad Backlog Executor', 'ADO Backlog Executor', 'GitHub Backlog Executor', 'Jira Backlog Executor', 'Squad Deployer', 'Squad Azure Diagnose', 'Squad As-Built Author', 'Squad Connector')
        $dispatchProvider = Get-GuardProviderFromDispatch -AgentName $agentName -Dispatch $dispatch
        $dispatchOperation = Get-GuardRequiredDispatchOperation -Dispatch $dispatch -TrackerWriteCount $writes.Count
        $hasDispatchConnectionContext = (
            $dispatch.ContainsKey('connectionBindingId') -or
            $dispatch.ContainsKey('connectionBinding') -or
            ($dispatch.ContainsKey('provider') -and -not [string]::IsNullOrWhiteSpace($dispatchProvider)) -or
            [string]$dispatch['prompt'] -match '(?im)\b(?:binding|connectionBinding|connectionBindingId)\s*='
        )
        if ($connFiles.Count -eq 0 -and $agentName -ne 'Squad Scribe' -and
            ($agentName -cin $externalAgents -or $writes.Count -gt 0)) {
            if ($dispatchOperation -cin @('write', 'approve', 'notify')) {
                Stop-GuardForConnectionSetup -HookObj $hook -Provider $dispatchProvider -Operation $dispatchOperation -ToolName $agentType -ToolArgs $dispatch
            }
        }
        if ($connFiles.Count -gt 0 -and $agentName -ne 'Squad Scribe' -and
            ($agentName -cin $externalAgents -or $writes.Count -gt 0 -or $hasDispatchConnectionContext)) {
            $allBindings = @(Read-GuardConnectionBindings -ConnFiles $connFiles)
            $promptText = [string]$dispatch['prompt']
            $snapMatch = [regex]::Match($promptText, '(?im)\b(?:binding|connectionBinding|connectionBindingId)=(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)\b')
            $bindingClaims = [System.Collections.Generic.List[string]]::new()
            foreach ($claimField in @('connectionBindingId', 'connectionBinding')) {
                $claim = [string]$dispatch[$claimField]
                if (-not [string]::IsNullOrWhiteSpace($claim)) { $bindingClaims.Add($claim) }
            }
            if ($snapMatch.Success) { $bindingClaims.Add($snapMatch.Groups['id'].Value) }
            $dispatchSnapshot = $dispatch['connectionSnapshot']
            if ($dispatchSnapshot -is [Collections.IDictionary] -and -not [string]::IsNullOrWhiteSpace([string]$dispatchSnapshot['bindingId'])) {
                $bindingClaims.Add([string]$dispatchSnapshot['bindingId'])
            }
            $hostBindingClaim = if (-not [string]::IsNullOrWhiteSpace([string]$hook['connectionBindingId'])) {
                [string]$hook['connectionBindingId']
            }
            elseif (-not [string]::IsNullOrWhiteSpace([string]$hook['bindingId'])) { [string]$hook['bindingId'] }
            else { [string]$env:HVE_SQUAD_CONNECTION_BINDING }
            if (-not [string]::IsNullOrWhiteSpace($hostBindingClaim)) { $bindingClaims.Add($hostBindingClaim) }
            $uniqueBindingClaims = @($bindingClaims | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
            if ($uniqueBindingClaims.Count -gt 1) {
                Deny-Dispatch "Connection-Isolation Gate (connection-identity-drift): conflicting dispatch binding identities '$($uniqueBindingClaims -join ', ')'."
            }
            $boundId = if ($uniqueBindingClaims.Count -eq 1) { [string]$uniqueBindingClaims[0] } else { '' }
            $agentRoleMap = @{
                'Squad Backlog Executor'  = 'backlog-executor'
                'ADO Backlog Executor'    = 'backlog-executor'
                'GitHub Backlog Executor' = 'backlog-executor'
                'Jira Backlog Executor'   = 'backlog-executor'
                'Squad Deployer'          = 'deployer'
                'Squad Azure Diagnose'    = 'azure-diagnose'
                'Squad As-Built Author'   = 'asbuilt-author'
            }
            $dispatchRole = ''
            if ($agentRoleMap.ContainsKey($agentName)) {
                $dispatchRole = [string]$agentRoleMap[$agentName]
            }
            $mappedDispatchRole = $dispatchRole
            foreach ($roleField in @('role', 'targetRole', 'target_role')) {
                if ($dispatch.ContainsKey($roleField) -and -not [string]::IsNullOrWhiteSpace([string]$dispatch[$roleField])) {
                    $claimedRole = ([string]$dispatch[$roleField]).Trim()
                    if (-not [string]::IsNullOrWhiteSpace($mappedDispatchRole) -and
                        (Get-GuardNormalizedRole -Role $claimedRole) -cne (Get-GuardNormalizedRole -Role $mappedDispatchRole)) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-binding-unauthorized-role): dispatch metadata role '$claimedRole' conflicts with agent-derived role '$mappedDispatchRole'."
                    }
                    $dispatchRole = $claimedRole
                    break
                }
            }
            if ([string]::IsNullOrWhiteSpace($dispatchRole)) {
                $promptRole = [regex]::Match(
                    [string]$dispatch['prompt'],
                    '(?im)\b(?:target[ _-]?role|role)\s*(?:=|:)\s*`?(?<role>[a-z0-9]+(?:-[a-z0-9]+)*)'
                )
                if ($promptRole.Success) { $dispatchRole = $promptRole.Groups['role'].Value }
            }
            $providerAllBindings = @($allBindings | Where-Object {
                    [string]::IsNullOrWhiteSpace($dispatchProvider) -or [string]$_['provider'] -ceq $dispatchProvider
                })
            $activeBindings = @($providerAllBindings | Where-Object { (-not $_.ContainsKey('status')) -or [string]$_['status'] -ceq 'active' })
            $pendingBindings = @($providerAllBindings | Where-Object { $_.ContainsKey('status') -and [string]$_['status'] -cin @('target-specific-pending-298', 'pending-connection-binding-298') })
            if ($agentName -cin $externalAgents -or $writes.Count -gt 0) {
                if ($providerAllBindings.Count -eq 0 -and $dispatchOperation -cin @('write', 'approve', 'notify')) {
                    Stop-GuardForConnectionSetup -HookObj $hook -Provider $dispatchProvider -Operation $dispatchOperation -ToolName $agentType -ToolArgs $dispatch
                }
                if ($pendingBindings.Count -gt 0 -and $activeBindings.Count -eq 0) {
                    Deny-Dispatch 'Connection-Isolation Gate: external connection binding is pending target remediation (pending-connection-binding-298).'
                }
                if ([string]::IsNullOrWhiteSpace($boundId) -and $activeBindings.Count -gt 1) {
                    $dupProviders = @($activeBindings | Group-Object { "$($_['provider']):$($_['scope'])" } | Where-Object { $_.Count -gt 1 })
                    if ($dupProviders.Count -gt 0) {
                        Deny-Dispatch 'Connection-Isolation Gate: multiple active connection bindings exist for the same provider and scope; include an explicit binding=<id> snapshot from New-SquadDispatchPlan.ps1.'
                    }
                }
                if ([string]::IsNullOrWhiteSpace($boundId) -and $activeBindings.Count -gt 1) {
                    Deny-Dispatch 'Connection-Isolation Gate: multiple active bindings are configured; include the exact admitted connection snapshot.'
                }
                if ([string]::IsNullOrWhiteSpace($boundId) -and $activeBindings.Count -eq 1) {
                    $boundId = [string]($activeBindings[0]['bindingId'] ?? $activeBindings[0]['id'])
                }
                if (-not [string]::IsNullOrWhiteSpace($boundId) -and $agentName -eq 'Squad Connector' -and [string]::IsNullOrWhiteSpace($dispatchRole)) {
                    Deny-Dispatch "Connection-Isolation Gate: external connector dispatch requires an exact role before binding '$boundId' can be authorized (connection-binding-unauthorized-role)."
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($boundId)) {
                $matchedBindings = @($allBindings | Where-Object {
                    $candId = if ($_.ContainsKey('bindingId') -and -not [string]::IsNullOrWhiteSpace([string]$_['bindingId'])) {
                        [string]$_['bindingId']
                    }
                    elseif ($_.ContainsKey('id')) {
                        [string]$_['id']
                    }
                    else {
                        ''
                    }
                    $candId -ceq $boundId
                })
                if ($matchedBindings.Count -eq 0) {
                    if ($dispatchOperation -cin @('write', 'approve', 'notify')) {
                        Stop-GuardForConnectionSetup -HookObj $hook -Provider $dispatchProvider -Operation $dispatchOperation -ToolName $agentType -ToolArgs $dispatch
                    }
                    Deny-Dispatch "Connection-Isolation Gate: dispatch connection binding '$boundId' does not exist in active connections.json."
                }
                if ($matchedBindings.Count -gt 1) {
                    $leaseSession = if ($hook.ContainsKey('sessionId') -and -not [string]::IsNullOrWhiteSpace([string]$hook['sessionId'])) { [string]$hook['sessionId'] }
                    elseif ($hook.ContainsKey('session_id') -and -not [string]::IsNullOrWhiteSpace([string]$hook['session_id'])) { [string]$hook['session_id'] }
                    else { [string]$env:HVE_SQUAD_SESSION_ID }
                    $scopeLeases = @(Get-ActiveGuardLeases -LeaseRoot (Get-GuardLeaseRoot -HookObj $hook) | Where-Object {
                            -not [string]::IsNullOrWhiteSpace($leaseSession) -and
                            [string]$_['bindingId'] -ceq $boundId -and
                            [string]$_['sessionId'] -ceq $leaseSession
                        })
                    $leaseMatchedBindings = @()
                    if ($scopeLeases.Count -eq 1) {
                        $scopeLease = $scopeLeases[0]
                        $leaseMatchedBindings = @($matchedBindings | Where-Object {
                                (Get-GuardTargetFingerprint -Binding $_) -ceq [string]$scopeLease['targetFingerprint'] -and
                                (Get-GuardAuthRefDigest -Binding $_) -ceq [string]$scopeLease['authRefDigest']
                            })
                    }
                    if ($leaseMatchedBindings.Count -eq 1) {
                        $matchedBindings = $leaseMatchedBindings
                    }
                    else {
                        Deny-Dispatch "Connection-Isolation Gate: dispatch connection binding '$boundId' is duplicated across scopes; provide a host-owned lease that identifies the exact target and credential reference."
                    }
                }
                $selectedBinding = $matchedBindings[0]
                if ($dispatchSnapshot -is [Collections.IDictionary]) {
                    $snapshotCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $dispatchSnapshot
                    if (-not $snapshotCheck.valid -or
                        [string]$dispatchSnapshot['bindingId'] -cne $boundId -or
                        [string]$dispatchSnapshot['targetFingerprint'] -cne (Get-GuardTargetFingerprint -Binding $selectedBinding) -or
                        [string]$dispatchSnapshot['authRefDigest'] -cne (Get-GuardAuthRefDigest -Binding $selectedBinding)) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-identity-drift): dispatch snapshot does not match binding '$boundId'."
                    }
                    if ($dispatch.ContainsKey('expectedConnectionSnapshotHash') -and
                        [string]$dispatch['expectedConnectionSnapshotHash'] -cne [string]$dispatchSnapshot['snapshotHash']) {
                        Deny-Dispatch "Connection-Isolation Gate (connection-identity-drift): expectedConnectionSnapshotHash does not match the dispatch snapshot."
                    }
                }
                elseif ($dispatch.ContainsKey('expectedConnectionSnapshotHash') -and
                    -not [string]::IsNullOrWhiteSpace([string]$dispatch['expectedConnectionSnapshotHash'])) {
                    Deny-Dispatch 'Connection-Isolation Gate (connection-identity-drift): expectedConnectionSnapshotHash was supplied without a dispatch snapshot.'
                }
                if (-not [string]::IsNullOrWhiteSpace($dispatchProvider) -and [string]$selectedBinding['provider'] -cne $dispatchProvider) {
                    Deny-Dispatch "Connection-Isolation Gate: dispatch connection binding '$boundId' targets provider '$($selectedBinding['provider'])', not '$dispatchProvider' (connection-binding-not-found)."
                }
                $statusVal = if ($selectedBinding.ContainsKey('status') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['status'])) { [string]$selectedBinding['status'] } else { 'active' }
                if ($statusVal -cne 'active' -or [string]$selectedBinding['targetFingerprint'] -ceq 'target-specific-pending-298' -or $boundId -ceq 'pending-connection-binding-298') {
                    Deny-Dispatch "Connection-Isolation Gate: dispatch connection binding '$boundId' has non-active status '$statusVal'."
                }
                $dispatchAllowedOps = @($selectedBinding['allowedOperations'] | ForEach-Object { [string]$_ })
                if ($dispatchAllowedOps.Count -gt 0 -and $dispatchOperation -cnotin $dispatchAllowedOps) {
                    Deny-Dispatch "Connection-Isolation Gate: dispatch requires operation '$dispatchOperation', which is not allowed by binding '$boundId' (connection-binding-unauthorized-operation)."
                }
                if ($agentName -cin $externalAgents) {
                    $allowedRoles = if ($selectedBinding.ContainsKey('allowedRoles')) { $selectedBinding['allowedRoles'] } else { $null }
                    if (-not (Test-GuardRoleAuthorization -Role $dispatchRole -AllowedRoles $allowedRoles)) {
                        Deny-Dispatch "Connection-Isolation Gate: role '$dispatchRole' is not authorized by allowedRoles for binding '$boundId' (connection-binding-unauthorized-role)."
                    }
                }
                $isoMode = if ($selectedBinding.ContainsKey('isolationMode') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['isolationMode'])) { [string]$selectedBinding['isolationMode'] } else { 'strict' }
                if ($isoMode -ceq 'legacy-single-target' -and $dispatchOperation -cin @('write', 'approve', 'notify')) {
                    Deny-Dispatch "Connection-Isolation Gate: mutating dispatch operation '$dispatchOperation' is blocked under legacy-single-target mode (connection-isolation-unavailable)."
                }
                $hostProof = Test-GuardHostIsolationProof -HookObj $hook
                if ($hostProof.Provided -and -not $hostProof.Verified) {
                    Stop-GuardForUnavailableIsolation -BindingId $boundId -ToolName $agentType
                }
                $leaseRoot = Get-GuardLeaseRoot -HookObj $hook
                $activeLeases = @(Get-ActiveGuardLeases -LeaseRoot $leaseRoot)
                $callerSessionId = if ($hook.ContainsKey('sessionId') -and -not [string]::IsNullOrWhiteSpace([string]$hook['sessionId'])) {
                    [string]$hook['sessionId']
                }
                elseif ($hook.ContainsKey('session_id') -and -not [string]::IsNullOrWhiteSpace([string]$hook['session_id'])) {
                    [string]$hook['session_id']
                }
                elseif (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID)) {
                    [string]$env:HVE_SQUAD_SESSION_ID
                }
                else { '' }
                $dispatchSessionId = if ($dispatch.ContainsKey('sessionId') -and -not [string]::IsNullOrWhiteSpace([string]$dispatch['sessionId'])) {
                    [string]$dispatch['sessionId']
                }
                elseif ($dispatch.ContainsKey('session_id') -and -not [string]::IsNullOrWhiteSpace([string]$dispatch['session_id'])) {
                    [string]$dispatch['session_id']
                }
                else { '' }
                if (-not [string]::IsNullOrWhiteSpace($dispatchSessionId) -and ([string]::IsNullOrWhiteSpace($callerSessionId) -or $dispatchSessionId -cne $callerSessionId)) {
                    Deny-Dispatch "Connection-Isolation Gate: task dispatch sessionId '$dispatchSessionId' does not match host session '$callerSessionId' (connection-session-lease-mismatch; connection-isolation-unavailable)."
                }
                $boundLeases = @($activeLeases | Where-Object { [string]$_['bindingId'] -ceq $boundId })
                foreach ($ml in $boundLeases) {
                    Test-GuardBindingIdentityAgainstLease -Binding $selectedBinding -Lease $ml
                }
                $matchingLeases = @($boundLeases | Where-Object {
                    -not [string]::IsNullOrWhiteSpace($callerSessionId) -and [string]$_['sessionId'] -ceq $callerSessionId
                })
                if ($isoMode -ceq 'strict' -and -not $hostProof.Verified -and $matchingLeases.Count -eq 0) {
                    Stop-GuardForUnavailableIsolation -BindingId $boundId -ToolName $agentType
                }
            }
        }

        $teamPath = Join-Path $root 'team.md'
        if ($agentName -eq 'Squad Scribe' -or -not (Test-Path -LiteralPath $teamPath -PathType Leaf)) { continue }
        $team = [IO.File]::ReadAllText($teamPath)
        if ($team -notmatch '(?m)^Model routing:\s*`?(ranked|economy|manual)`?\s*$') { continue }
        if ($null -eq $roster) {
            $roster = @(Get-SquadRoster $root -KeepRetired)
            $rows = @(Get-DispatchRosterRow -Roster $roster -AgentName $agentName)
        }
        if ($agentName -ceq 'Squad Connector') {
            # The native hook has an agent type, not a binding ID. Compare against
            # its possible roster targets; the planner still validates the selected binding.
            foreach ($target in @(Get-SquadConnectorReplacementTarget -TeamPath $teamPath)) {
                $rows += @($roster | Where-Object {
                        $_.Role -ceq $target.Role -and [string]$_['Member Name'] -ceq $target.MemberName -and
                        $_['Agent Name (Primary)'] -ceq $target.Agent
                    })
            }
        }
        if (-not $rows.Count) { continue }
        $allowed = @($rows | ForEach-Object {
                if ($_.ContainsKey('Model')) { [string]$_.Model }
            } | Where-Object { $_ -and $_ -notin @('-', [string][char]0x2014) } | Select-Object -Unique)
        if (-not $allowed.Count) {
            Deny-Dispatch "Routed-model guard: $agentName has no resolved Model cell in $teamPath. Run New-SquadDispatchPlan.ps1 -ApplyModelRouting before dispatch."
        }
        if ([string]$dispatch['model'] -cnotin $allowed) {
            Deny-Dispatch "Routed-model guard: $teamPath routes $agentName to $($allowed -join ' or '). Copy the planned endpoint.model into the native model argument."
        }
    }
    if ($squadDispatchEvaluated) {
        [Console]::Out.WriteLine('{"permissionDecision":"allow"}')
        exit 0
    }
    Write-GuardNoDecision
}
catch {
    [Console]::Error.WriteLine("dispatch-guards: $($_.Exception.Message)")
    exit 1
}
