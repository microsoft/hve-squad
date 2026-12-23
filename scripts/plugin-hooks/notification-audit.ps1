#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# postToolUse (matcher: bash|powershell) — notification-send audit backstop.
# Source: squad-notifications.instructions.md. Log-only: postToolUse runs after the call
# already completed, so this can never block. Real enforcement is the approval watcher.
$ErrorActionPreference = 'SilentlyContinue'

# Hosts send UTF-8; [Console]::In would decode it in the Windows console code page and garble paths.
$stdinBuffer = New-Object System.IO.MemoryStream
[Console]::OpenStandardInput().CopyTo($stdinBuffer)
$input_raw = [System.Text.Encoding]::UTF8.GetString($stdinBuffer.ToArray()).TrimStart([char]0xFEFF)
$pattern = '(?i)gh\s+issue|gh\s+pr\s+(comment|review)|az\s+boards|az\s+devops|jira\s+issue|Invoke-RestMethod|Invoke-WebRequest|curl\s+.*(webhook|hooks\.)'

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

function Test-SquadManagedNotificationContext {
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
    return (
        $agentIdentity -match '^(?i)hve-squad:' -or
        $agentIdentity -match '^(?i)squad(?:$|[-_: ].*)' -or
        $agentIdentity -match '^(?i)(?:ADO|GitHub|Jira) Backlog Executor$' -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'squadRoot')) -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'squad_root')) -or
        $null -ne (Get-PropValue $HookPayload 'connectionSnapshot') -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'connectionBindingId')) -or
        -not [string]::IsNullOrWhiteSpace([string](Get-PropValue $HookPayload 'bindingId')) -or
        -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID) -or
        -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_CONNECTION_BINDING)
    )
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

if ($input_raw -match $pattern) {
    $payload = $null
    try { $payload = $input_raw | ConvertFrom-Json } catch { $payload = $null }
    if (-not (Test-SquadManagedNotificationContext -HookPayload $payload)) {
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
    $snapshot = Get-PropValue $toolArgs 'connectionSnapshot'
    if ($null -eq $snapshot) { $snapshot = Get-PropValue $payload 'connectionSnapshot' }

    $provider = ''
    $operation = 'notify'
    $purpose = 'notify'
    $cmdOwner = ''
    $cmdRepo = ''
    $cmdEndpointHost = ''

    if ($cmdText -match '(?i)\bgh\s+(issue|pr)\s+') {
        $provider = 'github'
        if ($cmdText -match '(?i)(--approve\b|\bpurpose\s*=\s*approval\b|/approve\b|squad-approval-relay)') {
            $operation = 'approve'
            $purpose = 'approval'
        } elseif ($cmdText -match '(?i)\bpurpose\s*=\s*work\b') {
            $operation = 'write'
            $purpose = 'work'
        } else {
            $operation = 'notify'
            $purpose = 'notify'
        }
        if ($cmdText -match '(?i)(?:--repo|-R)\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
            $cmdOwner = [string]$Matches['owner']
            $cmdRepo = [string]$Matches['repo']
        }
    } elseif ($cmdText -match '(?i)\b(Invoke-RestMethod|Invoke-WebRequest|curl)\b' -and $cmdText -match '(?i)https?://(?<host>[A-Za-z0-9.-]+)') {
        $provider = 'webhook'
        $operation = 'notify'
        $purpose = 'notify'
        $cmdEndpointHost = [string]$Matches['host']
    }

    if ($cmdText -match '(?i)\bpurpose\s*=\s*(?<p>work|approval|notify)\b') {
        $purpose = $Matches['p'].ToLowerInvariant()
        if ($purpose -eq 'notify') { $operation = 'notify' }
        elseif ($purpose -eq 'approval') { $operation = 'approve' }
        else { $operation = 'write' }
    }

    $requestedBindingId = ''
    if ($cmdText -match '(?i)\b(?:binding|connectionBindingId)\s*=\s*(?<bid>[A-Za-z0-9][A-Za-z0-9._-]{0,127})\b') {
        $requestedBindingId = [string]$Matches['bid']
    }
    if ([string]::IsNullOrWhiteSpace($requestedBindingId) -and $null -ne $snapshot) {
        $requestedBindingId = [string](Get-PropValue $snapshot 'bindingId')
    }

    $logDir = if (Test-Path -LiteralPath '.copilot-tracking/squad' -PathType Container) { '.copilot-tracking/squad' } else { Join-Path $cwd '.copilot-tracking/squad' }
    $logFile = Join-Path $logDir 'hooks-audit.log'
    $ts = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

    $candidatePaths = @(
        (Join-Path $cwd '.copilot-tracking/squad/connections.json'),
        (Join-Path $cwd '.copilot-tracking/squad/workspace-connections.json')
    )
    $resolvedBinding = $null
    $denyCode = ''
    $denyReason = ''

    foreach ($cPath in $candidatePaths) {
        if (-not (Test-Path -LiteralPath $cPath -PathType Leaf)) { continue }
        $rawConn = Get-Content -LiteralPath $cPath -Raw -Encoding UTF8
        if ($rawConn -match '(?i)(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,})') {
            $denyCode = 'connection-secret-detected'
            $denyReason = 'Active connections file contains an inline secret.'
            break
        }
        $connDoc = $null
        try { $connDoc = $rawConn | ConvertFrom-Json } catch { $connDoc = $null }
        if ($null -eq $connDoc -or [string](Get-PropValue $connDoc 'schemaVersion') -ne '1.0' -or
            -not (Test-PropPresent -Obj $connDoc -Name 'bindings')) {
            $denyCode = 'connection-schema-invalid'
            $denyReason = 'Active connections file failed schema validation.'
            break
        }
        $list = @(Get-PropValue $connDoc 'bindings')
        if (-not [string]::IsNullOrWhiteSpace($requestedBindingId)) {
            $list = @($list | Where-Object { [string](Get-PropValue $_ 'bindingId') -eq $requestedBindingId })
        } elseif (-not [string]::IsNullOrWhiteSpace($provider)) {
            $list = @($list | Where-Object { [string](Get-PropValue $_ 'provider') -eq $provider })
            if ($list.Count -gt 0) {
                $pf = @($list | Where-Object {
                        $targetPurpose = [string](Get-PropValue (Get-PropValue $_ 'target') 'purpose')
                        $targetPurpose -eq $purpose -or ($provider -eq 'github' -and $purpose -eq 'notify' -and $targetPurpose -eq 'work')
                    })
                if ($pf.Count -gt 0) { $list = $pf }
            }
            if ($list.Count -gt 1) {
                $defBindings = Get-PropValue $connDoc 'defaultBindings'
                $defNotifs = Get-PropValue $defBindings 'notifications'
                $defProviders = Get-PropValue $defBindings 'providers'
                $defaultId = [string](Get-PropValue $defNotifs $provider)
                if ([string]::IsNullOrWhiteSpace($defaultId)) { $defaultId = [string](Get-PropValue $defNotifs 'default') }
                if ([string]::IsNullOrWhiteSpace($defaultId)) { $defaultId = [string](Get-PropValue $defProviders $provider) }
                if (-not [string]::IsNullOrWhiteSpace($defaultId)) {
                    $defaultMatches = @($list | Where-Object { [string](Get-PropValue $_ 'bindingId') -eq $defaultId })
                    if ($defaultMatches.Count -eq 1) { $list = $defaultMatches }
                }
            }
        }
        if ($list.Count -gt 1) {
            $denyCode = 'connection-binding-ambiguous'
            $denyReason = "Multiple bindings matched provider '$provider'."
            break
        }
        if ($list.Count -eq 1) {
            $resolvedBinding = $list[0]
            break
        }
    }

    if ([string]::IsNullOrWhiteSpace($denyCode) -and $null -eq $resolvedBinding -and
        (-not [string]::IsNullOrWhiteSpace($requestedBindingId) -or $null -ne $snapshot)) {
        $denyCode = 'connection-binding-not-found'
        $denyReason = "Binding '$requestedBindingId' was not found."
    }

    $activeObj = $resolvedBinding
    $auditSummary = '[bindingId=unbound]'

    if ([string]::IsNullOrWhiteSpace($denyCode) -and $null -ne $activeObj) {
        $bId = [string](Get-PropValue $activeObj 'bindingId')
        $bProvider = [string](Get-PropValue $activeObj 'provider')
        $bServerId = [string](Get-PropValue $activeObj 'serverId')
        $bStatus = [string](Get-PropValue $activeObj 'status')
        if ([string]::IsNullOrWhiteSpace($bStatus)) { $bStatus = 'active' }
        $bTarget = Get-PropValue $activeObj 'target'
        $computedFp = Get-CanonicalTargetFingerprint -Provider $bProvider -ServerId $bServerId -TargetObj $bTarget
        $auditSummary = "[bindingId=$bId targetFingerprint=$computedFp]"

        if ($bStatus -in @('pending-connection-binding-298', 'target-specific-pending-298')) {
            $denyCode = 'pending-connection-binding-298'
            $denyReason = "Binding '$bId' has pending status '$bStatus'."
        } elseif ($bStatus -ne 'active') {
            $denyCode = 'connection-binding-disabled'
            $denyReason = "Binding '$bId' has status '$bStatus'."
        } else {
            $boundAuthRef = [string](Get-PropValue $activeObj 'authRef')
            $effectiveAuthRef = [string](Get-PropValue $toolArgs 'authRef')
            if ([string]::IsNullOrWhiteSpace($effectiveAuthRef) -and $cmdText -match '(?i)\bauthRef\s*=\s*(?<ar>[A-Za-z0-9._:/-]+)\b') {
                $effectiveAuthRef = [string]$Matches['ar']
            }
            if (-not [string]::IsNullOrWhiteSpace($effectiveAuthRef) -and $effectiveAuthRef -cne $boundAuthRef) {
                $denyCode = 'connection-auth-reference-drift'
                $denyReason = "Notification credential reference '$effectiveAuthRef' does not match binding '$bId'."
            }
        }
        if ([string]::IsNullOrWhiteSpace($denyCode) -and ($provider -eq 'github' -or $bProvider -eq 'github')) {
            $tOwner = [string](Get-PropValue $bTarget 'account')
            if ([string]::IsNullOrWhiteSpace($tOwner)) { $tOwner = [string](Get-PropValue $bTarget 'owner') }
            $tRepo = [string](Get-PropValue $bTarget 'repository')
            $tPurpose = [string](Get-PropValue $bTarget 'purpose')
            if ([string]::IsNullOrWhiteSpace($tPurpose)) { $tPurpose = 'work' }
            if ((-not [string]::IsNullOrWhiteSpace($cmdOwner) -and -not [string]::Equals($tOwner, $cmdOwner, [System.StringComparison]::OrdinalIgnoreCase)) -or
                (-not [string]::IsNullOrWhiteSpace($cmdRepo) -and -not [string]::Equals($tRepo, $cmdRepo, [System.StringComparison]::OrdinalIgnoreCase)) -or
                ($cmdText -match '(?i)\bpurpose\s*=\s*' -and
                    -not [string]::Equals($tPurpose, $purpose, [System.StringComparison]::OrdinalIgnoreCase) -and
                    -not ($purpose -eq 'notify' -and $tPurpose -eq 'work'))) {
                $denyCode = 'connection-target-verification-failed'
                $denyReason = "Notification target '$cmdOwner/$cmdRepo' ($purpose) does not match binding '$bId' ($tOwner/$tRepo, $tPurpose)."
            }
        } elseif ([string]::IsNullOrWhiteSpace($denyCode) -and ($provider -eq 'webhook' -or $bProvider -eq 'webhook')) {
            $tHost = [string](Get-PropValue $bTarget 'endpointHost')
            $tPurpose = [string](Get-PropValue $bTarget 'purpose')
            if ([string]::IsNullOrWhiteSpace($tPurpose)) { $tPurpose = 'notify' }
            if ((-not [string]::IsNullOrWhiteSpace($cmdEndpointHost) -and -not [string]::Equals($tHost, $cmdEndpointHost, [System.StringComparison]::OrdinalIgnoreCase)) -or
                (-not [string]::Equals($tPurpose, $purpose, [System.StringComparison]::OrdinalIgnoreCase))) {
                $denyCode = 'connection-target-verification-failed'
                $denyReason = "Webhook host '$cmdEndpointHost' ($purpose) does not match binding '$bId' ($tHost, $tPurpose)."
            }
        }

        if ([string]::IsNullOrWhiteSpace($denyCode)) {
            $allowedOps = @(Get-PropValue $activeObj 'allowedOperations') | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            if ($allowedOps.Count -gt 0 -and ($allowedOps -notcontains $operation)) {
                if (-not ($provider -eq 'github' -and $cmdText -notmatch '(?i)\bpurpose\s*=\s*' -and ($allowedOps -contains 'write'))) {
                    $denyCode = 'connection-binding-unauthorized-operation'
                    $denyReason = "Binding '$bId' does not allow operation '$operation'."
                }
            }
        }
    }

    if (Test-Path -LiteralPath $logDir -PathType Container) {
        if (-not [string]::IsNullOrWhiteSpace($denyCode)) {
            Add-Content -LiteralPath $logFile -Value "$ts notification-shaped command BLOCKED ($denyCode) $auditSummary"
        } else {
            Add-Content -LiteralPath $logFile -Value "$ts notification-shaped command observed (postToolUse backstop, not the enforcement path) $auditSummary"
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($denyCode)) {
        Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Notification Gate ($denyCode): $denyReason" } | ConvertTo-Json -Compress)
        exit 0
    }
}

Write-Output '{}'
