#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# preToolUse (matcher: create|edit) - squad-state append-only guard, active only in Squad sessions.
# It denies a full overwrite, via create, of an append-only squad-state file and never grants
# permission: every other call gets no decision, so the host's normal permission prompts apply.
# This hook cannot verify caller identity.
$ErrorActionPreference = 'SilentlyContinue'

# Hosts send UTF-8; [Console]::In would decode it in the Windows console code page and garble paths.
$stdinBuffer = New-Object System.IO.MemoryStream
[Console]::OpenStandardInput().CopyTo($stdinBuffer)
$input_raw = [System.Text.Encoding]::UTF8.GetString($stdinBuffer.ToArray()).TrimStart([char]0xFEFF)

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

# Squad subagents carry their agent identity; a root-agent Squad session is recognized by its marker.
function Test-SquadGuardSession {
    param($HookPayload)
    foreach ($key in @('squadManaged', 'squad_managed')) {
        $flag = Get-PropValue $HookPayload $key
        if ($null -ne $flag) { return [bool]$flag }
    }
    foreach ($key in @('agent_type', 'agentType', 'subagent_type', 'subagentType', 'agent_name', 'agentName')) {
        $agent = [string](Get-PropValue $HookPayload $key)
        if ($agent -match '^(?i)(?:hve-squad:|squad(?:$|[-_: ])|(?:ADO|GitHub|Jira) Backlog Executor$)') { return $true }
    }
    if ($env:HVE_SQUAD_SESSION_ID -or $env:HVE_SQUAD_CONNECTION_BINDING -or $env:HVE_SQUAD_SQUAD_ROOT) { return $true }
    $leaseRoot = [string](Get-PropValue $HookPayload 'leaseRoot')
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = [string]$env:HVE_SQUAD_LEASE_ROOT }
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = Join-Path ([IO.Path]::GetTempPath()) 'hve-squad-conn-leases' }
    $sessionId = [string](Get-PropValue $HookPayload 'sessionId')
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = [string](Get-PropValue $HookPayload 'session_id') }
    return (Test-SquadSessionMarker -LeaseRoot $leaseRoot -SessionId $sessionId)
}

$payload = $null
try { $payload = $input_raw | ConvertFrom-Json } catch { $payload = $null }
$toolName = [string](Get-PropValue $payload 'toolName')
if (-not $toolName) { $toolName = [string](Get-PropValue $payload 'tool_name') }
$toolArgs = Get-PropValue $payload 'toolArgs'
if ($null -eq $toolArgs) { $toolArgs = Get-PropValue $payload 'tool_input' }
if ($toolArgs -is [string]) {
    try { $toolArgs = $toolArgs | ConvertFrom-Json } catch { $toolArgs = $null }
}
$path = ''
foreach ($key in @('path', 'filePath', 'file_path')) {
    $path = [string](Get-PropValue $toolArgs $key)
    if ($path) { break }
}

if ($toolName -eq 'create' -and $path) {
    $normalized = $path -replace '\\', '/'
    $appendOnly = '(?:^|/)\.copilot-tracking/squad/(?:[^/]+/)*(?:(?:decisions|notifications|federation)\.md|history/[^/]+\.md)$'
    if ($normalized -match $appendOnly) {
        $fullPath = $path
        if (-not [IO.Path]::IsPathRooted($fullPath)) { $fullPath = Join-Path ([string](Get-PropValue $payload 'cwd')) $fullPath }
        if ((Test-Path -LiteralPath $fullPath -PathType Leaf) -and (Test-SquadGuardSession -HookPayload $payload)) {
            $reason = "squad-state append-only guard: $normalized already exists and is an append-only squad-state file (decisions.md, notifications.md, federation.md, or a history/*.md file). A full overwrite via the create tool is denied; append to the end of the file instead. Note: this hook cannot verify the calling agent is the Squad Scribe (preToolUse payloads carry no caller identity)."
            $json = @{ permissionDecision = 'deny'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress
            # Windows PowerShell hosts read the answer in an OEM code page, so keep it ASCII.
            Write-Output ([regex]::Replace($json, '[^\x00-\x7F]', { param($m) '\u{0:x4}' -f [int][char]$m.Value[0] }))
            exit 0
        }
    }
}

Write-Output '{}'
