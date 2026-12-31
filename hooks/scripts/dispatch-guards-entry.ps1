#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# preToolUse entry for dispatch-guards on Windows hosts, run by powershell.exe (Windows PowerShell 5.1).
#
# dispatch-guards.ps1 needs PowerShell 7.4, which Windows does not ship. This entry decides Squad
# ownership first, so pwsh starts only for a call that may be Squad-managed:
#   * no Squad signal: no decision ({}), and pwsh never starts;
#   * a possible Squad signal: the payload goes byte for byte to dispatch-guards.ps1 under pwsh,
#     and its decision comes back unchanged;
#   * a possible Squad signal but no usable PowerShell 7.4 or later: deny, with install guidance.
# The pre-check is deliberately broader than the ownership check in dispatch-guards.ps1, which
# makes the actual decision. Keep it in step with squad_hook_candidate in dispatch-guards.sh.
# Keep this file ASCII: Windows PowerShell reads a script without a BOM in the system code page.

$ErrorActionPreference = 'Stop'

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

function Write-EntryText {
    param([string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text + "`n")
    $stdout = [Console]::OpenStandardOutput()
    $stdout.Write($bytes, 0, $bytes.Length)
    $stdout.Flush()
}

function Exit-EntryNoDecision {
    Write-EntryText '{}'
    exit 0
}

function Exit-EntryDeny {
    param([string]$Reason)
    $escaped = $Reason.Replace('\', '\\').Replace('"', '\"')
    Write-EntryText ('{"permissionDecision":"deny","permissionDecisionReason":"' + $escaped + '"}')
    exit 0
}

function Get-EntryProperty {
    param($Object, [string]$Name)
    if ($null -eq $Object -or $Object -isnot [System.Management.Automation.PSCustomObject]) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-EntryLeaseRootList {
    # Every lease root an evaluator could resolve, so this check is never narrower than theirs.
    $roots = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_LEASE_ROOT)) { $roots.Add($env:HVE_SQUAD_LEASE_ROOT) }
    foreach ($tempRoot in @([System.IO.Path]::GetTempPath(), $env:TEMP, $env:TMP, $env:TMPDIR)) {
        if (-not [string]::IsNullOrWhiteSpace($tempRoot)) { $roots.Add((Join-Path $tempRoot 'hve-squad-conn-leases')) }
    }
    return $roots.ToArray()
}

function Test-EntrySquadFolderAgent {
    # dispatch-guards.ps1 treats an agent defined under an agents/squad folder as a Squad agent.
    param([string]$Cwd, [string]$Name)
    $stem = ($Name -split ':')[-1]
    $namePattern = '(?im)^name:[ \t]*["'']?' + [regex]::Escape($Name) + '["'']?[ \t]*\r?$'
    foreach ($relative in @('.github/agents/squad', '.agents/agents/squad', '.claude/agents/squad', 'squad-src/.github/agents/squad')) {
        $dir = Join-Path $Cwd $relative
        if (-not [System.IO.Directory]::Exists($dir)) { continue }
        foreach ($file in [System.IO.Directory]::GetFiles($dir, '*.agent.md', [System.IO.SearchOption]::AllDirectories)) {
            if ($stem -cne $Name -and [System.IO.Path]::GetFileName($file) -ieq ($stem + '.agent.md')) { return $true }
            if ([System.IO.File]::ReadAllText($file) -match $namePattern) { return $true }
        }
    }
    return $false
}

function Test-EntrySquadCandidate {
    # True when the call may be Squad-managed. Mirrors squad_hook_candidate in dispatch-guards.sh.
    param([string]$Text)
    foreach ($name in @('HVE_SQUAD_SESSION_ID', 'HVE_SQUAD_CONNECTION_BINDING', 'HVE_SQUAD_SQUAD_ROOT')) {
        if (-not [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) { return $true }
    }
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    # Anything other than a JSON object goes to the evaluator, which rejects it.
    if (-not $Text.TrimStart().StartsWith('{')) { return $true }
    $hook = ConvertFrom-Json -InputObject $Text
    if ($hook -isnot [System.Management.Automation.PSCustomObject]) { return $true }

    # Drop JSON string escaping so toolArgs sent as a JSON string are scanned like an object.
    $scan = $Text.Replace('\', '')
    if ($scan -match '(?i)"(?:squadManaged|squad_managed|squadRoot|squad_root|connectionSnapshot|connectionBindingId|connection_binding_id|bindingId|leaseRoot)"\s*:') {
        return $true
    }
    $identity = '\s*(?:hve-squad:|squad[\s"_:-]|(?:ado|github|jira) backlog executor\s*")'
    if ($scan -match ('(?i)"(?:agent_type|agentType|subagent_type|subagentType|agent_name|agentName|agentId|agent_id)"\s*:\s*"' + $identity)) {
        return $true
    }
    if ($scan -match ('(?i)"agent"\s*:\s*(?:"|\{[^{}]*"(?:type|name|agentType|agent_type)"\s*:\s*")' + $identity)) {
        return $true
    }

    $toolName = [string](Get-EntryProperty $hook 'toolName')
    if ([string]::IsNullOrEmpty($toolName)) { $toolName = [string](Get-EntryProperty $hook 'tool_name') }
    if ($toolName -in @('', 'task', 'Agent') -or $null -ne $hook.PSObject.Properties['toolCalls']) {
        if ($scan -match ('(?i)"(?:name|agent)"\s*:\s*"' + $identity)) { return $true }
        $cwd = [string](Get-EntryProperty $hook 'cwd')
        if ($cwd.StartsWith('\\?\UNC\')) { $cwd = '\\' + $cwd.Substring(8) }
        elseif ($cwd.StartsWith('\\?\')) { $cwd = $cwd.Substring(4) }
        if ([string]::IsNullOrWhiteSpace($cwd)) { $cwd = (Get-Location).ProviderPath }
        $names = [regex]::Matches($scan, '(?i)"(?:agent_type|agentType|subagent_type|subagentType|agent_name|agentName|agent|name)"\s*:\s*"([^"]{1,200})"')
        foreach ($match in $names) {
            $agentName = $match.Groups[1].Value.Trim()
            if ($agentName -and (Test-EntrySquadFolderAgent -Cwd $cwd -Name $agentName)) { return $true }
        }
    }

    # The host sessionId may be claimed by a session marker or a namespace lease.
    foreach ($key in @('sessionId', 'session_id')) {
        $value = Get-EntryProperty $hook $key
        if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) { continue }
        $sessionId = ([string]$value).Trim()
        if ($sessionId.Contains('"') -or $sessionId.Contains('\')) { return $true }
        foreach ($root in (Get-EntryLeaseRootList)) {
            if (-not [System.IO.Directory]::Exists($root)) { continue }
            if (Test-SquadSessionMarker -LeaseRoot $root -SessionId $sessionId) { return $true }
            foreach ($lease in [System.IO.Directory]::GetFiles($root, 'hve-squad-conn-*.lease.json')) {
                if ([System.IO.File]::ReadAllText($lease).Contains('"' + $sessionId + '"')) { return $true }
            }
        }
    }
    return $false
}

$installHint = 'Install PowerShell 7.4 or later (https://aka.ms/powershell), then re-run. Calls outside Squad are not affected.'

try {
    $stdin = [Console]::OpenStandardInput()
    $buffer = New-Object System.IO.MemoryStream
    $stdin.CopyTo($buffer)
    [byte[]]$inputBytes = $buffer.ToArray()
}
catch {
    Exit-EntryDeny 'dispatch-guards: the Windows hook entry could not read the hook payload.'
}

$candidate = $true
try {
    $text = [System.Text.Encoding]::UTF8.GetString($inputBytes).TrimStart([char]0xFEFF)
    $candidate = Test-EntrySquadCandidate -Text $text
}
catch {
    # A payload this check cannot read goes to the full evaluator.
    $candidate = $true
}
if (-not $candidate) { Exit-EntryNoDecision }

$pwsh = $null
try {
    $pwsh = @(Get-Command -Name 'pwsh' -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
}
catch {
    $pwsh = $null
}
if ($null -eq $pwsh) {
    Exit-EntryDeny ('dispatch-guards: this call may be Squad-managed, and the Squad dispatch guard needs PowerShell 7.4 or later, but pwsh was not found. ' + $installHint)
}
$version = $null
try { $version = [version]$pwsh.Version } catch { $version = $null }
if ($null -ne $version -and $version.Major -gt 0 -and $version -lt [version]'7.4') {
    Exit-EntryDeny ('dispatch-guards: this call may be Squad-managed, and the Squad dispatch guard needs PowerShell 7.4 or later, but pwsh is ' + $version.ToString() + '. ' + $installHint)
}

$guardPath = Join-Path $PSScriptRoot 'dispatch-guards.ps1'
$exitCode = -1
$stderrText = ''
$stdoutBuffer = New-Object System.IO.MemoryStream
try {
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $pwsh.Path
    # Execution policy exists only on Windows; Windows PowerShell 5.1 has no $IsWindows.
    $policy = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { '-ExecutionPolicy Bypass ' } else { '' }
    $startInfo.Arguments = '-NoProfile -NonInteractive ' + $policy + '-File "' + $guardPath + '"'
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    # pwsh shares this process's console, as it did when the host started it directly.
    $process = [System.Diagnostics.Process]::Start($startInfo)
    $stdoutCopy = $process.StandardOutput.BaseStream.CopyToAsync($stdoutBuffer)
    $stderrRead = $process.StandardError.ReadToEndAsync()
    try {
        $process.StandardInput.BaseStream.Write($inputBytes, 0, $inputBytes.Length)
        $process.StandardInput.BaseStream.Flush()
        $process.StandardInput.Close()
    }
    catch {
        # pwsh exited before reading its input (for example on a version check); its exit code says why.
        $null = $_
    }
    $stdoutCopy.Wait()
    $process.WaitForExit()
    $stderrText = [string]$stderrRead.Result
    $exitCode = $process.ExitCode
}
catch {
    Exit-EntryDeny ('dispatch-guards: could not run pwsh for this possibly Squad-managed call. ' + $installHint)
}

[byte[]]$outputBytes = $stdoutBuffer.ToArray()
$outputText = [System.Text.Encoding]::UTF8.GetString($outputBytes).Trim()
if ($exitCode -eq 0 -and $outputText.StartsWith('{')) {
    # Pass the evaluator's decision through byte for byte.
    $stdout = [Console]::OpenStandardOutput()
    $stdout.Write($outputBytes, 0, $outputBytes.Length)
    $stdout.Flush()
    exit 0
}
if ($stderrText -match '(?i)#requires') {
    Exit-EntryDeny ('dispatch-guards: this call may be Squad-managed, and the Squad dispatch guard needs PowerShell 7.4 or later, but the pwsh on PATH is older. ' + $installHint)
}
Exit-EntryDeny ('dispatch-guards: pwsh exited with code ' + $exitCode + ' before producing a valid decision for this possibly Squad-managed call. The Squad dispatch guard needs PowerShell 7.4 or later. ' + $installHint)
