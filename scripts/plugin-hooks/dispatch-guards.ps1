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

try {
    $inputText = [Console]::In.ReadToEnd()
    $hook = $inputText | ConvertFrom-Json -AsHashtable
    if ($hook -isnot [Collections.IDictionary]) { throw 'Expected a hook input object.' }
    $repo = if ($hook['cwd']) { (Resolve-Path -LiteralPath $hook['cwd']).ProviderPath } else { (Get-Location).ProviderPath }
    $calls = if ($hook.ContainsKey('toolCalls')) { @($hook.toolCalls | Where-Object name -eq 'task') }
    else {
        $arguments = if ($hook.ContainsKey('toolArgs')) { $hook.toolArgs } else { $hook['tool_input'] }
        @(@{ args = $arguments })
    }
    $module = Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath '..', 'skills', 'squad', 'scripts', 'SquadCoordinator.psm1'
    if (-not (Test-Path -LiteralPath $module)) { $module = Join-Path -Path $PSScriptRoot -ChildPath 'runtime' -AdditionalChildPath 'SquadCoordinator.psm1' }
    if (-not (Test-Path -LiteralPath $module)) { $module = Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath '..', 'squad-src', '.github', 'skills', 'squad', 'scripts', 'SquadCoordinator.psm1' }
    if (-not (Test-Path -LiteralPath $module -PathType Leaf)) {
        Deny-Dispatch 'dispatch-guards: SquadCoordinator.psm1 not found; run squad-init-hooks to refresh runtime scripts.'
    }
    $scriptRoot = Split-Path -Parent $module
    foreach ($dep in @('Resolve-SquadConnectorDispatch.ps1', 'SquadAgentDiscovery.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $scriptRoot $dep) -PathType Leaf)) {
            Deny-Dispatch "dispatch-guards: required runtime script '$dep' not found next to SquadCoordinator.psm1; run squad-init-hooks to refresh runtime scripts."
        }
    }
    Import-Module $module -Force
    $hasIdentityResolver = [bool](Get-Command Read-SquadIdentityBindings -ErrorAction SilentlyContinue)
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

        $teamPath = Join-Path $root 'team.md'
        if ($agentName -eq 'Squad Scribe' -or -not (Test-Path -LiteralPath $teamPath -PathType Leaf)) { continue }
        $team = [IO.File]::ReadAllText($teamPath)

        # Worker Identity Guard (#290): runs even when Model routing is off or absent (COND-RAI-02).
        $requestedIdentityMode = if ($hook.ContainsKey('requestedIdentityMode') -and $null -ne $hook['requestedIdentityMode']) {
            [string]$hook['requestedIdentityMode']
        }
        else { '' }
        $parentTeamText = ''
        if ($root -ne $squadBase) {
            $parentTeamPath = Join-Path $squadBase 'team.md'
            if (Test-Path -LiteralPath $parentTeamPath -PathType Leaf) {
                $parentTeamText = [IO.File]::ReadAllText($parentTeamPath)
                if ([string]::IsNullOrWhiteSpace($requestedIdentityMode) -and $hasIdentityResolver) {
                    $parentModeInfo = Get-SquadIdentityMode -TeamPath $parentTeamPath -TeamMarkdown $parentTeamText
                    if ($parentModeInfo.effectiveMode -in @('advisory', 'strict')) {
                        $requestedIdentityMode = $parentModeInfo.effectiveMode
                    }
                }
            }
        }
        $teamHasNonOffIdentity = (
            $team -match '(?im)^Identity mode:[ \t]*`?(?!off\b)\S+' -or
            ([regex]::Matches($team, '(?im)^Identity mode:')).Count -gt 1 -or
            $team -match '(?im)^## Identity Bindings\b' -or
            $parentTeamText -match '(?im)^Identity mode:[ \t]*`?(?!off\b)\S+' -or
            ([regex]::Matches($parentTeamText, '(?im)^Identity mode:')).Count -gt 1 -or
            (-not [string]::IsNullOrWhiteSpace($requestedIdentityMode) -and $requestedIdentityMode.Trim().ToLowerInvariant() -cne 'off')
        )
        if ($teamHasNonOffIdentity -and -not $hasIdentityResolver) {
            Deny-Dispatch "dispatch-guards: required runtime script 'Resolve-SquadIdentityBinding.ps1' not found next to SquadCoordinator.psm1; run squad-init-hooks to refresh runtime scripts."
        }
        $identityData = $null
        if ($hasIdentityResolver) {
            try {
                $identityData = Read-SquadIdentityBindings -TeamPath $teamPath -TeamMarkdown $team -RequestedIdentityMode $requestedIdentityMode
            }
            catch {
                if ($team -match '(?im)^Identity mode:\s*`?strict`?' -or $requestedIdentityMode -ceq 'strict') {
                    Deny-Dispatch "Worker identity guard (#290): failed to parse team.md in strict identity mode: $($_.Exception.Message)"
                }
                throw
            }
        }
        else {
            $identityData = [pscustomobject]@{
                identityMode     = 'off'
                declaredMode     = 'off'
                recordedMode     = 'off'
                hasBindingsTable = $false
                valid            = $true
                errors           = @()
                bindings         = @()
            }
        }
        $fatalIdentityErrs = @($identityData.errors | Where-Object {
                $_.reasonCode -cin @(
                    'secret-material-rejected',
                    'invalid-identity-mode',
                    'duplicate-identity-mode-header',
                    'invalid-requested-identity-mode',
                    'identity-mode-downgrade-denied',
                    'federation-identity-mode-downgrade-denied'
                )
            })
        if ($fatalIdentityErrs.Count -gt 0) {
            Deny-Dispatch "Worker identity guard (#290): $($fatalIdentityErrs[0].reasonCode) — $($fatalIdentityErrs[0].message)"
        }
        if ($identityData.identityMode -ceq 'strict') {
            # Host capabilities must come only from top-level hook input, never from prompt text or toolArgs (COND-SEC-01).
            $hookHostCaps = if ($hook.ContainsKey('hostCapabilities')) { $hook['hostCapabilities'] } else { $null }
            $hostCapAttested = $false
            if ($null -ne $hookHostCaps) {
                $wCap = if ($hookHostCaps -is [Collections.IDictionary] -and $hookHostCaps.Contains('workerIdentity')) { $hookHostCaps['workerIdentity'] }
                elseif ($hookHostCaps.PSObject.Properties['workerIdentity']) { $hookHostCaps.workerIdentity }
                else { $hookHostCaps }
                if ($null -ne $wCap) {
                    $sup = if ($wCap -is [Collections.IDictionary]) { $wCap['supported'] } else { $wCap.supported }
                    $enf = if ($wCap -is [Collections.IDictionary]) {
                        if ($wCap.Contains('enforcement')) { $wCap['enforcement'] } else { 'host-attested' }
                    }
                    elseif ($wCap.PSObject.Properties['enforcement']) { $wCap.enforcement }
                    else { 'host-attested' }
                    if ($sup -is [bool] -and $sup -and ([string]$enf).Trim() -ceq 'host-attested') {
                        $hostCapAttested = $true
                    }
                }
            }
            if (($dispatch.ContainsKey('hostCapabilities') -or $raw -match '(?i)(?:\[WorkerIdentityBinding:[^\]]*Enforcement:\s*host-attested|(?:Identity-Attested|Host-Attested)\s*:\s*true|enforcementStatus\s*=\s*host-attested)') -and -not $hostCapAttested) {
                Deny-Dispatch 'Worker identity guard (#290): forged-or-unverified-prompt-identity-marker — forged or prompt-supplied worker identity markers and toolArgs hostCapabilities cannot self-attest worker identity in strict mode; hostCapabilities.workerIdentity must be provided by a non-prompt-editable host adapter.'
            }

            # Close indirect Squad Researcher cloud/Azure/ADO/SQL query fallback in strict mode (COND-SEC-04).
            $promptText = [string]$dispatch['prompt']
            $isResearcher = ($agentName -ceq 'Squad Researcher' -or $agentType -match '(?:^|:)squad-researcher$')
            $hasAdoQuery = $promptText -match '(?i)\b(?:ado-query|wiql|work-item)\b|\baz\s+(?:devops|boards|pipelines|repos)\b|dev\.azure\.com'
            $hasAzureQuery = $promptText -match '(?i)\b(?:azure-resource|sqlcmd|Invoke-Sqlcmd|Get-Az\w*|Invoke-AzRestMethod)\b|\baz\s+(?:monitor|resource|policy|account|group|deployment|rest|ad|role|keyvault|sql|aks|storage|network|webapp|functionapp)\b|management\.azure\.com'
            if ($isResearcher -and ($hasAdoQuery -or $hasAzureQuery)) {
                $resReqCaps = @(
                    if ($hasAzureQuery) { 'azure-resource:read' }
                    if ($hasAdoQuery) { 'ado-query:read' }
                )
                $resBinding = Resolve-SquadIdentityBinding -IdentityData $identityData -Role 'researcher' -EndpointScope 'primary' -RequiredCapabilities $resReqCaps -RequestedIdentityMode 'strict' -HostCapabilities $hookHostCaps
                if (-not $resBinding.admitted -or $resBinding.enforcementStatus -cne 'host-attested') {
                    Deny-Dispatch "Worker identity guard (#290): $($resBinding.reasonCode) — Squad Researcher cannot execute direct cloud, Azure, ADO, policy, or SQL queries under ambient credentials in strict mode ($($resBinding.reason))."
                }
            }

            if (-not $identityData.valid) {
                $firstErr = $identityData.errors[0]
                Deny-Dispatch "Worker identity guard (#290): $($firstErr.reasonCode) — $($firstErr.message)"
            }

            if ($null -eq $roster) {
                $roster = @(Get-SquadRoster $root)
                $rows = @(Get-DispatchRosterRow -Roster $roster -AgentName $agentName)
            }

            $protectedSpecialistMap = @{
                'Squad Deployer'              = 'deployer'
                'squad-deployer'              = 'deployer'
                'Squad Azure Architect'       = 'azure-architect'
                'squad-azure-architect'       = 'azure-architect'
                'Squad Azure Diagnose'        = 'azure-diagnose'
                'squad-azure-diagnose'        = 'azure-diagnose'
                'Squad As-Built Author'       = 'asbuilt-author'
                'squad-asbuilt-author'        = 'asbuilt-author'
                'Squad Cost Manager'          = 'cost-manager'
                'squad-cost-manager'          = 'cost-manager'
                'Squad SQL Migration Advisor' = 'sql-migration-advisor'
                'squad-sql-migration-advisor' = 'sql-migration-advisor'
                'Squad Backlog Executor'      = 'backlog-executor'
                'squad-backlog-executor'      = 'backlog-executor'
                'ADO Backlog Executor'        = 'ado-backlog-executor'
                'ado-backlog-executor'        = 'ado-backlog-executor'
                'GitHub Backlog Executor'     = 'github-backlog-executor'
                'github-backlog-executor'     = 'github-backlog-executor'
                'Jira Backlog Executor'       = 'jira-backlog-executor'
                'jira-backlog-executor'       = 'jira-backlog-executor'
            }
            $protectedRoles = @(Get-SquadProtectedIdentityRoles)
            $identityCandidates = [Collections.Generic.List[hashtable]]::new()
            $isConnectorDispatch = ($agentName -ceq 'Squad Connector' -or $agentType -match '(?:^|:)squad-connector$')
            if ($isConnectorDispatch) {
                $cbTables = @(Read-SquadTables $teamPath | Where-Object { 'Binding ID' -in $_.Header -and 'Role Mode' -in $_.Header })
                $allConnectorCandidates = [Collections.Generic.List[hashtable]]::new()
                foreach ($cbTable in $cbTables) {
                    foreach ($cbRow in $cbTable.Rows) {
                        $cbId = ([string]$cbRow['Binding ID']).Trim()
                        if (-not $cbId -or $cbId -in @('-', [string][char]0x2014)) { continue }
                        $cbConnectorId = if ($cbRow.ContainsKey('Connector ID')) { ([string]$cbRow['Connector ID']).Trim() } else { '' }
                        $cbMode = ([string]$cbRow['Role Mode']).Trim().ToLowerInvariant()
                        $cbTarget = ([string]$cbRow['Target']).Trim()
                        $cbRole = if ($cbMode -ceq 'add') { ([string]$cbRow['Added Role']).Trim().ToLowerInvariant() }
                        elseif ($cbTarget -match '^(?i)role:([^/\s]+)') { $Matches[1].ToLowerInvariant() }
                        else { $cbTarget.ToLowerInvariant() }
                        $cbMember = ([string]$cbRow['Member Name']).Trim()
                        $allConnectorCandidates.Add(@{
                                BindingId            = $cbId
                                ConnectorId          = $cbConnectorId
                                Role                 = $cbRole
                                MemberName           = $cbMember
                                EndpointScope        = "connector:$cbId"
                                RequiredCapabilities = @('connector:invoke')
                                EnforceStrict        = $true
                            })
                    }
                }
                if ($allConnectorCandidates.Count -eq 0) {
                    Deny-Dispatch 'Worker identity guard (#290): missing-connector-identity-binding — Squad Connector dispatch in strict mode requires a matching Connector Bindings and Identity Bindings entry in team.md.'
                }
                $explicitTargetIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($fieldKey in @('bindingId', 'connectorBindingId', 'execution', 'endpointScope')) {
                    if ($dispatch.ContainsKey($fieldKey) -and $null -ne $dispatch[$fieldKey]) {
                        $fVal = ([string]$dispatch[$fieldKey]).Trim()
                        if ($fVal -match '^(?i)connector:([a-z0-9][a-z0-9._-]{0,63})$') {
                            [void]$explicitTargetIds.Add($Matches[1])
                        }
                        elseif ($fieldKey -in @('bindingId', 'connectorBindingId') -and $fVal -match '^[a-z0-9][a-z0-9._-]{0,63}$') {
                            [void]$explicitTargetIds.Add($fVal)
                        }
                    }
                }
                $searchSurface = @(
                    [string]$dispatch['prompt'],
                    [string]$dispatch['name'],
                    [string]$dispatch['description']
                ) -join "`n"
                foreach ($m in [regex]::Matches($searchSurface, '(?i)\b(?:connector:([a-z0-9][a-z0-9._-]{0,63})|binding(?:[ \t_-]*id)?[ \t]*[:=][ \t]*`?([a-z0-9][a-z0-9._-]{0,63})`?)')) {
                    $val = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
                    if (-not [string]::IsNullOrWhiteSpace($val)) {
                        [void]$explicitTargetIds.Add($val)
                    }
                }
                if ($explicitTargetIds.Count -gt 0) {
                    foreach ($targetId in $explicitTargetIds) {
                        $matchedCands = @($allConnectorCandidates | Where-Object { $_.BindingId -ceq $targetId })
                        if ($matchedCands.Count -eq 0) {
                            Deny-Dispatch "Worker identity guard (#290): missing-connector-identity-binding — Squad Connector target '$targetId' is not declared in ## Connector Bindings in team.md."
                        }
                        foreach ($mc in $matchedCands) { $identityCandidates.Add($mc) }
                    }
                }
                else {
                    $namedMatches = @(
                        foreach ($cand in $allConnectorCandidates) {
                            $idPattern = "(?<![A-Za-z0-9._-])$([regex]::Escape($cand.BindingId))(?![A-Za-z0-9._-])"
                            $connPattern = if (-not [string]::IsNullOrWhiteSpace($cand.ConnectorId)) { "(?<![A-Za-z0-9._-])$([regex]::Escape($cand.ConnectorId))(?![A-Za-z0-9._-])" } else { '' }
                            if ($searchSurface -match $idPattern -or ($connPattern -and $searchSurface -match $connPattern)) {
                                $cand
                            }
                        }
                    )
                    if ($namedMatches.Count -eq 1) {
                        $identityCandidates.Add($namedMatches[0])
                    }
                    else {
                        foreach ($cand in $allConnectorCandidates) { $identityCandidates.Add($cand) }
                    }
                }
            }
            elseif ($rows.Count -gt 0) {
                foreach ($r in $rows) {
                    $rRole = ([string]$r.Role).Trim().ToLowerInvariant()
                    $rMember = if ($r.ContainsKey('Member Name')) { ([string]$r['Member Name']).Trim() } else { '' }
                    $isPrimaryMatch = ([string]$r['Agent Name (Primary)'] -ceq $agentName)
                    $epScope = if ($isPrimaryMatch) { 'primary' } else { "alternate:$(($agentName.ToLowerInvariant() -replace '\s+', '-'))" }
                    $matchingBindings = @($identityData.bindings | Where-Object {
                            $_.role -ceq $rRole -and (
                                $_.endpointScope -ceq $epScope -or
                                ($epScope -clike 'alternate:*' -and $_.endpointScope -clike 'alternate:*' -and (($_.endpointScope -replace '[\s_]+', '-').ToLowerInvariant() -ceq ($epScope -replace '[\s_]+', '-').ToLowerInvariant()))
                            )
                        })
                    $hasExternalBinding = @($matchingBindings | Where-Object { $_.hasExternalCapabilities -or $_.hasExternalScopes }).Count -gt 0
                    $anyRoleExternalBinding = @($identityData.bindings | Where-Object { $_.role -ceq $rRole -and ($_.hasExternalCapabilities -or $_.hasExternalScopes) }).Count -gt 0
                    $stemKey = ($agentType -split ':')[-1]
                    $isProtected = ($rRole -cin $protectedRoles -or $protectedSpecialistMap.ContainsKey($agentName) -or $protectedSpecialistMap.ContainsKey($stemKey))
                    if ($isProtected -or $hasExternalBinding -or ($epScope -clike 'alternate:*' -and $anyRoleExternalBinding)) {
                        $identityCandidates.Add(@{
                                Role                 = $rRole
                                MemberName           = $rMember
                                EndpointScope        = $epScope
                                RequiredCapabilities = @()
                                EnforceStrict        = $true
                            })
                    }
                }
            }
            else {
                $stemKey = ($agentType -split ':')[-1]
                $mappedRole = if ($protectedSpecialistMap.ContainsKey($agentName)) { $protectedSpecialistMap[$agentName] }
                elseif ($protectedSpecialistMap.ContainsKey($stemKey)) { $protectedSpecialistMap[$stemKey] }
                else { '' }
                if (-not [string]::IsNullOrWhiteSpace($mappedRole)) {
                    $identityCandidates.Add(@{
                            Role                 = $mappedRole
                            MemberName           = ''
                            EndpointScope        = 'primary'
                            RequiredCapabilities = @()
                            EnforceStrict        = $true
                        })
                }
            }

            if ($identityCandidates.Count -gt 0) {
                $admittedCandidates = [Collections.Generic.List[object]]::new()
                $blockedCandidates = [Collections.Generic.List[object]]::new()
                foreach ($cand in $identityCandidates) {
                    $res = Resolve-SquadIdentityBinding `
                        -IdentityData $identityData `
                        -Role $cand.Role `
                        -MemberName $cand.MemberName `
                        -EndpointScope $cand.EndpointScope `
                        -RequiredCapabilities $cand.RequiredCapabilities `
                        -RequestedIdentityMode 'strict' `
                        -HostCapabilities $hookHostCaps
                    if ($res.admitted -and $res.enforcementStatus -ceq 'host-attested') {
                        $admittedCandidates.Add($res)
                    }
                    else {
                        $blockedCandidates.Add($res)
                    }
                }
                if ($isConnectorDispatch) {
                    if ($blockedCandidates.Count -gt 0) {
                        $firstBlocked = $blockedCandidates[0]
                        Deny-Dispatch "Worker identity guard (#290): $($firstBlocked.reasonCode) — $($firstBlocked.reason)"
                    }
                }
                elseif ($admittedCandidates.Count -eq 0 -and $blockedCandidates.Count -gt 0) {
                    $firstBlocked = $blockedCandidates[0]
                    Deny-Dispatch "Worker identity guard (#290): $($firstBlocked.reasonCode) — $($firstBlocked.reason)"
                }
            }
        }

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
