#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# subagentStop — autonomous-loop mandatory escalation trigger detection.
# Source: squad-autonomous.instructions.md. This is the one Section 4a condition that
# genuinely needs a subagent's own response text, which preToolUse cannot see — subagentStop
# is the correct event.
$ErrorActionPreference = 'SilentlyContinue'

$input_raw = [Console]::In.ReadToEnd()
$pattern = 'Verdict:\s*Stop|Risk:\s*High|compliance violation|irreversible'

function Get-AutonomousProp {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Test-AutonomousProp {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $false }
    return ($null -ne $Object.PSObject.Properties[$Name])
}

$payload = $null
try { $payload = $input_raw | ConvertFrom-Json } catch { $payload = $null }
$squadManaged = $false
if ($null -ne $payload) {
    foreach ($key in @('squadManaged', 'squad_managed')) {
        if (Test-AutonomousProp -Object $payload -Name $key) {
            $squadManaged = [bool](Get-AutonomousProp -Object $payload -Name $key)
            break
        }
    }
    if (-not (Test-AutonomousProp -Object $payload -Name 'squadManaged') -and
        -not (Test-AutonomousProp -Object $payload -Name 'squad_managed')) {
        $agentIdentity = ''
        foreach ($key in @('agent_type', 'agentType', 'subagent_type', 'subagentType', 'agent_name', 'agentName')) {
            $value = [string](Get-AutonomousProp -Object $payload -Name $key)
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $agentIdentity = $value
                break
            }
        }
        if ($agentIdentity -match '^(?i)hve-squad:' -or
            $agentIdentity -match '^(?i)squad(?:$|[-_: ].*)' -or
            $agentIdentity -match '^(?i)(?:ADO|GitHub|Jira) Backlog Executor$') {
            $squadManaged = $true
        }
        if (-not $squadManaged) {
            $squadManaged = (
                -not [string]::IsNullOrWhiteSpace([string](Get-AutonomousProp -Object $payload -Name 'squadRoot')) -or
                -not [string]::IsNullOrWhiteSpace([string](Get-AutonomousProp -Object $payload -Name 'squad_root')) -or
                $null -ne (Get-AutonomousProp -Object $payload -Name 'connectionSnapshot') -or
                -not [string]::IsNullOrWhiteSpace([string](Get-AutonomousProp -Object $payload -Name 'connectionBindingId')) -or
                -not [string]::IsNullOrWhiteSpace([string](Get-AutonomousProp -Object $payload -Name 'bindingId')) -or
                -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_SESSION_ID) -or
                -not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_CONNECTION_BINDING)
            )
        }
    }
}

if (-not $squadManaged) {
    Write-Output '{"decision":"allow"}'
}
elseif ($input_raw -match "(?i)$pattern") {
    $reason = "Autonomous-loop mandatory escalation (squad-autonomous.instructions.md): this dispatch's response contains a Stop verdict, a Risk: High finding, a compliance violation, or an irreversible-write statement. Do not continue the loop silently - stop and escalate to the user through the coordinator instead of proceeding to the next cycle."
    $out = @{ decision = 'block'; reason = $reason } | ConvertTo-Json -Compress
    Write-Output $out
} else {
    Write-Output '{"decision":"allow"}'
}
