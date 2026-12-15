#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Deny-Dispatch {
    param([string]$Reason)
    @{ permissionDecision = 'deny'; permissionDecisionReason = $Reason } | ConvertTo-Json -Compress
    exit 0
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

function Read-GuardConnectionBindings {
    param([string[]]$ConnFiles)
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
        if ($cfDoc -is [Collections.IDictionary] -and $cfDoc.ContainsKey('bindings')) {
            $docScope = if ($cfDoc.ContainsKey('scope') -and -not [string]::IsNullOrWhiteSpace([string]$cfDoc['scope'])) { [string]$cfDoc['scope'] } else { '' }
            foreach ($b in @($cfDoc['bindings'])) {
                if ($b -is [Collections.IDictionary]) {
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
        Deny-Dispatch "Connection-Isolation Gate: active lease for binding '$($Binding['bindingId'])' has unverified host isolation (connection-isolation-unavailable)."
    }
}

function Resolve-GuardProviderFromTool {
    param([string]$ToolName, [Collections.IDictionary]$ToolArgs)
    if ($null -ne $ToolArgs -and $ToolArgs.ContainsKey('provider') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['provider'])) {
        return [string]$ToolArgs['provider']
    }
    if ($ToolName -match '^(?:mcp_)?azure[-_]devops[-_]|^ado[-_]') { return 'azure-devops' }
    if ($ToolName -match '^(?:github-mcp-server-|mcp_github_|gh[-_])|^(?:create_issue|create_pull_request|update_pull_request|add_pr_review_comment|reply_to_review_thread|reply_and_resolve_review_thread)$') { return 'github' }
    if ($ToolName -match '^(?:mcp_)?jira[-_]') { return 'jira' }
    if ($ToolName -match '^(?:mcp_)?azure[-_]') { return 'azure' }
    if ($ToolName -match '^(?:mcp_)?webhook[-_]') { return 'webhook' }
    if ($ToolName -match '^mcp[-_]') { return 'generic-mcp' }
    return ''
}

function Get-GuardRequiredOperation {
    param(
        [string]$Provider,
        [string]$ToolName,
        [Collections.IDictionary]$ToolArgs
    )
    $reqOp = if ($ToolArgs.ContainsKey('operation') -and -not [string]::IsNullOrWhiteSpace([string]$ToolArgs['operation'])) {
        [string]$ToolArgs['operation']
    }
    else {
        'read'
    }
    $normTool = $ToolName -replace '^(?:(?:mcp_)?azure[-_]devops[-_]|ado[-_]|github-mcp-server-|mcp_github_|gh[-_]|(?:mcp_)?jira[-_]|(?:mcp_)?azure[-_]|(?:mcp_)?webhook[-_])', ''
    if ($Provider -ceq 'webhook') { $reqOp = 'notify' }
    elseif ($Provider -ceq 'github' -and $normTool -match '(?i)(?:approve|review_approve|pr_review_approve)') { $reqOp = 'approve' }
    elseif ($normTool -match '(?i)(?:_write$|^write_|create|update|edit|close|delete|comment|merge|label|upsert|upload|pipelines_run|repo_create_branch)') { $reqOp = 'write' }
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
        [Collections.IDictionary]$ToolArgs
    )
    $provider = Resolve-GuardProviderFromTool -ToolName $ToolName -ToolArgs $ToolArgs
    if ([string]::IsNullOrWhiteSpace($provider)) { return }
    $reqOp = Get-GuardRequiredOperation -Provider $provider -ToolName $ToolName -ToolArgs $ToolArgs

    $squadBase = Join-Path -Path $RepoRoot -ChildPath '.copilot-tracking' -AdditionalChildPath 'squad'
    $candidateFiles = [System.Collections.Generic.List[string]]::new()
    foreach ($p in @(
        (Join-Path $squadBase 'connections.json'),
        (Join-Path $squadBase 'workspace-connections.json'),
        (Join-Path $RepoRoot '.copilot-tracking/connections.json')
    )) {
        if (Test-Path -LiteralPath $p -PathType Leaf) { $candidateFiles.Add($p) }
    }
    $membersDir = Join-Path $squadBase 'members'
    if (Test-Path -LiteralPath $membersDir -PathType Container) {
        foreach ($mf in @(Get-ChildItem -LiteralPath $membersDir -Filter 'connections.json' -Recurse -File -ErrorAction SilentlyContinue)) {
            $candidateFiles.Add($mf.FullName)
        }
    }
    $connFiles = @($candidateFiles | Select-Object -Unique)
    if ($connFiles.Count -eq 0) {
        if (Test-GuardLegacyReadSnapshot -Provider $provider -Operation $reqOp -HookObj $HookObj -ToolName $ToolName -ToolArgs $ToolArgs) { return }
        Deny-Dispatch "Connection-Isolation Gate: provider '$provider' has no adapter-proven single-target legacy snapshot for operation '$reqOp' (connection-binding-not-found)."
    }

    $allBindings = @(Read-GuardConnectionBindings -ConnFiles $connFiles)
    $providerBindings = @($allBindings | Where-Object { [string]$_['provider'] -ceq $provider })
    if ($providerBindings.Count -eq 0) {
        if ($allBindings.Count -eq 0 -and (Test-GuardLegacyReadSnapshot -Provider $provider -Operation $reqOp -HookObj $HookObj -ToolName $ToolName -ToolArgs $ToolArgs)) { return }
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
        Deny-Dispatch "Connection-Isolation Gate: unverifiable host isolation proof for provider tool '$ToolName' (connection-isolation-unavailable)."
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

    $isoMode = if ($selectedBinding.ContainsKey('isolationMode') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['isolationMode'])) { [string]$selectedBinding['isolationMode'] } else { 'strict' }
    if ($isoMode -ceq 'strict' -and $null -eq $matchedLease) {
        Deny-Dispatch "Connection-Isolation Gate: direct provider tool '$ToolName' under strict binding '$bindId' requires an active namespace lease owned by the hook session (connection-isolation-unavailable)."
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
                if ($reqOp -ceq 'approve' -and $expPurp -cne 'approval') {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub approval requires target.purpose 'approval' (connection-binding-unauthorized-operation)."
                }
                $ownerVal = if ($ToolArgs.ContainsKey('owner')) { [string]$ToolArgs['owner'] } elseif ($ToolArgs.ContainsKey('account')) { [string]$ToolArgs['account'] } else { '' }
                if (-not [string]::IsNullOrWhiteSpace($ownerVal) -and -not $ownerVal.Equals($expAcc, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub owner '$ownerVal' does not match pinned '$expAcc' (connection-target-verification-failed)."
                }
                $repoVal = if ($ToolArgs.ContainsKey('repo')) { [string]$ToolArgs['repo'] } elseif ($ToolArgs.ContainsKey('repository')) { [string]$ToolArgs['repository'] } elseif ($ToolArgs.ContainsKey('repo_full_name')) { [string]$ToolArgs['repo_full_name'] } else { '' }
                $expSlug = "$expAcc/$expRepo"
                if (-not [string]::IsNullOrWhiteSpace($repoVal) -and -not $repoVal.Equals($expRepo, [System.StringComparison]::OrdinalIgnoreCase) -and -not $repoVal.Equals($expSlug, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Deny-Dispatch "Connection-Isolation Gate: GitHub repository '$repoVal' does not match pinned '$expSlug' (connection-target-verification-failed)."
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
        }
    }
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
    $inputText = [Console]::In.ReadToEnd()
    $hook = $inputText | ConvertFrom-Json -AsHashtable
    if ($hook -isnot [Collections.IDictionary]) { throw 'Expected a hook input object.' }
    $rawCwd = if ($hook['cwd']) { ConvertFrom-VerbatimWindowsPath ([string]$hook['cwd']) } else { $null }
    $repo = if ($rawCwd) { ConvertFrom-VerbatimWindowsPath (Resolve-Path -LiteralPath $rawCwd).ProviderPath } else { ConvertFrom-VerbatimWindowsPath (Get-Location).ProviderPath }
    $calls = @()
    $providerCalls = @()
    if ($hook.ContainsKey('toolCalls')) {
        $calls = @($hook['toolCalls'] | Where-Object { $_.name -in @('task', 'Agent') })
        $providerCalls = @($hook['toolCalls'] | Where-Object { $_.name -notin @('task', 'Agent') })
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
        $pArgs = $pCall.args
        if ($pArgs -is [string] -and -not [string]::IsNullOrWhiteSpace($pArgs)) {
            $pArgs = $pArgs | ConvertFrom-Json -AsHashtable
        }
        if ($pArgs -isnot [Collections.IDictionary]) { $pArgs = @{} }
        Invoke-DirectProviderToolGuard -RepoRoot $repo -HookObj $hook -ToolName ([string]$pCall.name) -ToolArgs $pArgs
    }
    if ($calls.Count -eq 0) {
        Write-Output '{"permissionDecision":"allow"}'
        exit 0
    }
    $module = Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath '..', 'skills', 'squad', 'scripts', 'SquadCoordinator.psm1'
    if (-not (Test-Path -LiteralPath $module)) {
        $module = Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath '..', 'squad-src', '.github', 'skills', 'squad', 'scripts', 'SquadCoordinator.psm1'
    }
    if (-not (Test-Path -LiteralPath $module)) { $module = Join-Path -Path $PSScriptRoot -ChildPath 'runtime' -AdditionalChildPath 'SquadCoordinator.psm1' }
    Import-Module $module -Force
    $agents = Get-SquadAgentIndex $repo

    foreach ($call in $calls) {
        $dispatch = $call.args
        if ($dispatch -is [string]) { $dispatch = $dispatch | ConvertFrom-Json -AsHashtable }
        if ($dispatch -isnot [Collections.IDictionary]) { throw 'Expected task arguments as an object.' }
        $agentType = if ($dispatch['agent_type']) { [string]$dispatch['agent_type'] } else { [string]$dispatch['agentName'] }
        $agentName = $agentType
        if (-not $agents.ContainsKey($agentName) -and $agentType.Contains(':')) {
            $stem = ($agentType -split ':')[-1]
            $nativeMatches = @($agents.Values | Where-Object { ([IO.Path]::GetFileName($_.path) -replace '\.agent\.md$', '') -ceq $stem })
            if ($nativeMatches.Count -gt 1) { Deny-Dispatch "Ambiguous native agent '$agentType'; resolve its installed definition before dispatch." }
            if ($nativeMatches.Count -eq 1) { $agentName = $nativeMatches[0].name }
        }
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
                $roster = @(Get-SquadRoster $root)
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
        if ($connFiles.Count -gt 0 -and $agentName -ne 'Squad Scribe') {
            $allBindings = @(Read-GuardConnectionBindings -ConnFiles $connFiles)
            $promptText = [string]$dispatch['prompt']
            $snapMatch = [regex]::Match($promptText, '(?im)\b(?:binding|connectionBinding|connectionBindingId)=(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)\b')
            $boundId = if ($dispatch.ContainsKey('connectionBindingId') -and -not [string]::IsNullOrWhiteSpace([string]$dispatch['connectionBindingId'])) {
                [string]$dispatch['connectionBindingId']
            }
            elseif ($dispatch.ContainsKey('connectionBinding') -and -not [string]::IsNullOrWhiteSpace([string]$dispatch['connectionBinding'])) {
                [string]$dispatch['connectionBinding']
            }
            elseif ($snapMatch.Success) {
                $snapMatch.Groups['id'].Value
            }
            else {
                ''
            }
            $externalAgents = @('Squad Backlog Executor', 'ADO Backlog Executor', 'GitHub Backlog Executor', 'Jira Backlog Executor', 'Squad Deployer', 'Squad Azure Diagnose', 'Squad As-Built Author', 'Squad Connector')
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
            foreach ($roleField in @('role', 'targetRole', 'target_role')) {
                if ($dispatch.ContainsKey($roleField) -and -not [string]::IsNullOrWhiteSpace([string]$dispatch[$roleField])) {
                    $dispatchRole = ([string]$dispatch[$roleField]).Trim()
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
            $activeBindings = @($allBindings | Where-Object { (-not $_.ContainsKey('status')) -or [string]$_['status'] -ceq 'active' })
            $pendingBindings = @($allBindings | Where-Object { $_.ContainsKey('status') -and [string]$_['status'] -cin @('target-specific-pending-298', 'pending-connection-binding-298') })
            if ($agentName -cin $externalAgents -or $writes.Count -gt 0) {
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
                $statusVal = if ($selectedBinding.ContainsKey('status') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['status'])) { [string]$selectedBinding['status'] } else { 'active' }
                if ($statusVal -cne 'active' -or [string]$selectedBinding['targetFingerprint'] -ceq 'target-specific-pending-298' -or $boundId -ceq 'pending-connection-binding-298') {
                    Deny-Dispatch "Connection-Isolation Gate: dispatch connection binding '$boundId' has non-active status '$statusVal'."
                }
                if ($agentName -cin $externalAgents) {
                    $allowedRoles = if ($selectedBinding.ContainsKey('allowedRoles')) { $selectedBinding['allowedRoles'] } else { $null }
                    if (-not (Test-GuardRoleAuthorization -Role $dispatchRole -AllowedRoles $allowedRoles)) {
                        Deny-Dispatch "Connection-Isolation Gate: role '$dispatchRole' is not authorized by allowedRoles for binding '$boundId' (connection-binding-unauthorized-role)."
                    }
                }
                $isoMode = if ($selectedBinding.ContainsKey('isolationMode') -and -not [string]::IsNullOrWhiteSpace([string]$selectedBinding['isolationMode'])) { [string]$selectedBinding['isolationMode'] } else { 'strict' }
                $hostProof = Test-GuardHostIsolationProof -HookObj $hook
                if ($hostProof.Provided -and -not $hostProof.Verified) {
                    Deny-Dispatch "Connection-Isolation Gate: missing or unverifiable host isolation proof for binding '$boundId' (connection-isolation-unavailable)."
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
                    Deny-Dispatch "Connection-Isolation Gate: strict binding '$boundId' requires verified host isolation proof (isolatedProcess + isolatedAuth) or an active namespace lease before dispatch (connection-isolation-unavailable)."
                }
            }
        }

        $teamPath = Join-Path $root 'team.md'
        if ($agentName -eq 'Squad Scribe' -or -not (Test-Path -LiteralPath $teamPath -PathType Leaf)) { continue }
        $team = [IO.File]::ReadAllText($teamPath)
        if ($team -notmatch '(?m)^Model routing:\s*`?(ranked|economy|manual)`?\s*$') { continue }
        if ($null -eq $roster) {
            $roster = @(Get-SquadRoster $root)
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
    Write-Output '{"permissionDecision":"allow"}'
}
catch {
    [Console]::Error.WriteLine("dispatch-guards: $($_.Exception.Message)")
    exit 1
}
