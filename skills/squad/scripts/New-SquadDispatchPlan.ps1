#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Resolves selected work endpoints, model routes, exact spend, and safe dependency waves.
.DESCRIPTION
    AI cost: none. Input is a routing decision, not executable instructions:
    { squadRoot, units: [{ id, role | squad, pattern?, owner?, agent?, selectionCue?,
      execution?, dependsOn?: [], parallel?: bool, readOnly?: bool,
      writePaths?: [], allowedOutputs?: [], findingVerification?: {ref,result,claim},
      targetBinding?: {cloud,tenant,subscription,resourceScope,confirmedByUser},
      targetHints?: {unit?: {}, output?: {}, request?: {}} }], council?: bool, planPath?: string,
      admissionApproved?: bool, agentTypes?: [], availableModels?: [],
      rejectedModels?: [],
      sessionModel?: string, asOf?: date, requestedModelRouting?: ranked|economy|manual,
      manualModels?: {role:model}, economyConsent?: {user,tradeAccepted,neverWeakened,timestamp?},
      requestedDepth?: quick|standard, depthSource?: input|federation|workflow,
      depthEvidence?: {exactTargets?, noOpenQuestions?,
      noCouncilLens?, noGateTrigger?, noCritiqueRequested?, discoveryExplicit?, reuse?: [{stage,path,covers}]},
      reasoningEfforts?: [], cost?: {runId, roundId, ceilingUsd, sessionLog?|usageOutputPath?,
      baselineNanoAiu?, pendingUsd?, reserveMultiplier?, timestamp?} }.
    agentTypes is the exact host-advertised custom-agent enum. When supplied,
    native type IDs are resolved by installed filename/name, never guessed from a
    display label or replaced with a built-in agent.
    No model is launched. The default preview writes no state. Ranked, economy, and manual routing
    are resolved only for the actual role units in this input. Changed Model cells are
    returned as a compare-and-swap routing refresh for Set-SquadModelRouting.ps1.
    When cost is supplied, complete native usage records are authoritative consumed
    spend and only the actual next wave plus one coordinator lookup is reserved.
    The returned Cost Preflight object must be persisted before dispatch.
    rejectedModels requires the confirmed host availableModels list and excludes
    rejections before replanning in the current mode, never through Economy's
    quality-failure escalation.
    requestedDepth is the trusted per-turn depth= input and depthSource proves whether it came
    from the current prompt, a federation parent, or (workflow, unattended Watch Mode runs only)
    the committed workflow configuration or a collaborator's manual dispatch. Omission is explicitly standard. It never changes a model: it returns
    a depth plan (stages run, shrunk, or skipped with criterion and evidence), per-endpoint
    depth clauses and the quick-depth parallel eligibility. Omitted, the plan is unchanged.
    Native dispatch, semantic gates and exact input forwarding remain with the
    coordinator. Dependencies always override parallel eligibility.
    Unproven write independence serializes; declared overlapping parallel writes,
    invalid endpoints, unknown dependencies and cycles fail before a wave is returned.
.PARAMETER ApplyModelRouting
    Apply the validated plan's routing refresh through Set-SquadModelRouting.ps1
    before returning routingReady: true. Does not admit cost slots, evaluate gates,
    change routing to off, or launch workers. Federation plans forward routing intent
    to member plans; only member plans can apply role models.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$InputPath,
    [string]$RepoRoot = (Get-Location).ProviderPath,
    [ValidateRange(0, 2147483647)][int]$MaxConcurrent = 0,
    [switch]$ApplyModelRouting
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$script:SquadCoordinatorModule = Import-Module (Join-Path $PSScriptRoot 'SquadCoordinator.psm1') -Force -PassThru
Import-Module (Join-Path $PSScriptRoot 'SquadUsage.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadProviderAdapter.psm1') -Force

function Get-SquadRegisteredAgentInstallCommand {
    param([Parameter(Mandatory)][string]$AgentName)
    $catalogPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'references' 'roster-catalog.md'
    if (-not (Test-Path -LiteralPath $catalogPath -PathType Leaf)) {
        throw 'Registered roster catalog is missing; report a broken installation.'
    }
    $tables = @(Read-SquadTables $catalogPath | Where-Object {
            'Install or Entry' -in $_.Header -and 'Resource Kind' -in $_.Header -and 'Resource' -in $_.Header
        })
    if ($tables.Count -ne 1) { throw 'Registered external cast table is missing or ambiguous.' }
    $slug = ($AgentName.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    $registeredRows = @($tables[0].Rows | Where-Object {
            $_['Resource Kind'] -ceq 'agent' -and (
                $_['Resource'] -ceq $AgentName -or $_['Resource'] -ceq $slug
            )
        })
    if ($registeredRows.Count -ne 1) { return $null }
    $command = [string]$registeredRows[0]['Install or Entry']
    if ([string]::IsNullOrWhiteSpace($command)) { return $null }
    $command
}

function Stop-SquadSovereignPlan {
    param([Parameter(Mandatory)][string]$Code)
    $reasons = @{
        'SOVEREIGN_PACK_CONTEXT_INVALID'        = 'Cannot verify the active pack at the selected squad root.'
        'SOVEREIGN_ROUTE_CONTRACT_INVALID'      = 'The active sovereign route contract is missing or invalid.'
        'SOVEREIGN_FINDING_ROUTE_REFUSED'       = 'Use researcher for general claims; the selected finding route was not rerouted.'
        'SOVEREIGN_FINDING_VERIFICATION_REQUIRED' = 'Supply one repository-resolvable FAIL or PARTIAL finding with an exact claim or finding identifier.'
        'SOVEREIGN_TARGET_BINDING_REQUIRED'     = 'Supply a user-confirmed cloud, tenant, subscription, and exact resource scope.'
        'SOVEREIGN_TARGET_BINDING_MISMATCH'     = 'The requested Azure target does not match the confirmed binding.'
        'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED' = 'The selected endpoint cannot carry the applicable sovereign guard.'
    }
    $reason = if ($reasons.ContainsKey($Code)) { $reasons[$Code] } else { 'Sovereign dispatch guard refused the plan.' }
    throw "${Code}: $reason"
}

function Test-SquadJsonDuplicateKeys {
    param([Parameter(Mandatory)][System.Text.Json.JsonElement]$Element)
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($prop in $Element.EnumerateObject()) {
            if (-not $seen.Add($prop.Name)) { return $true }
            if (Test-SquadJsonDuplicateKeys -Element $prop.Value) { return $true }
        }
    }
    elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        foreach ($item in $Element.EnumerateArray()) {
            if (Test-SquadJsonDuplicateKeys -Element $item) { return $true }
        }
    }
    return $false
}

function Get-SquadRawPlanMetadata {
    param([Parameter(Mandatory)][string]$Path)
    $rawText = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $doc = $null
    try {
        $options = [System.Text.Json.JsonDocumentOptions]@{
            CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
            AllowTrailingCommas = $false
        }
        $doc = [System.Text.Json.JsonDocument]::Parse($rawText, $options)
        $rootEl = $doc.RootElement
        $rootDuplicates = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $unitMetas = [Collections.Generic.List[object]]::new()
        $unitsPropertyCount = 0
        $unitsArraysValid = $true
        if ($rootEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
            $seenRoot = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($prop in $rootEl.EnumerateObject()) {
                if (-not $seenRoot.Add($prop.Name)) { $null = $rootDuplicates.Add($prop.Name) }
                if ($prop.Name -ieq 'units') {
                    $unitsPropertyCount++
                    if ($prop.Name -cne 'units' -or $prop.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) {
                        $unitsArraysValid = $false
                        continue
                    }
                    foreach ($unitEl in $prop.Value.EnumerateArray()) {
                        $dupKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                        $rawPatterns = [Collections.Generic.List[string]]::new()
                        $rawRoles = [Collections.Generic.List[string]]::new()
                        $rawAgents = [Collections.Generic.List[string]]::new()
                        $fvDup = $false
                        $tbDup = $false
                        $thDup = $false
                        $fvAllStrings = $true
                        $tbStringsValid = $true
                        $thStringsValid = $true
                        $confirmedJsonTrue = $false
                        if ($unitEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                            $seenUnit = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                            foreach ($uProp in $unitEl.EnumerateObject()) {
                                if (-not $seenUnit.Add($uProp.Name)) { $null = $dupKeys.Add($uProp.Name) }
                                if ($uProp.Name -ieq 'pattern' -and $uProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::String) {
                                    $rawPatterns.Add($uProp.Value.GetString())
                                }
                                if ($uProp.Name -ieq 'role' -and $uProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::String) {
                                    $rawRoles.Add($uProp.Value.GetString())
                                }
                                if ($uProp.Name -ieq 'agent' -and $uProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::String) {
                                    $rawAgents.Add($uProp.Value.GetString())
                                }
                                if ($uProp.Name -ieq 'findingVerification') {
                                    if ($uProp.Name -cne 'findingVerification') { $fvDup = $true }
                                    if (Test-SquadJsonDuplicateKeys -Element $uProp.Value) { $fvDup = $true }
                                    if ($uProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                                        foreach ($fvProp in $uProp.Value.EnumerateObject()) {
                                            if ($fvProp.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::String) { $fvAllStrings = $false }
                                        }
                                    }
                                    else { $fvAllStrings = $false }
                                }
                                if ($uProp.Name -ieq 'targetBinding') {
                                    if ($uProp.Name -cne 'targetBinding') { $tbDup = $true }
                                    if (Test-SquadJsonDuplicateKeys -Element $uProp.Value) { $tbDup = $true }
                                    if ($uProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                                        foreach ($tbProp in $uProp.Value.EnumerateObject()) {
                                            if ($tbProp.Name -ceq 'confirmedByUser') {
                                                if ($tbProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::True) { $confirmedJsonTrue = $true }
                                            }
                                            elseif ($tbProp.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::String) {
                                                $tbStringsValid = $false
                                            }
                                        }
                                    }
                                    else { $tbStringsValid = $false }
                                }
                                if ($uProp.Name -ieq 'targetHints') {
                                    if ($uProp.Name -cne 'targetHints') { $thDup = $true }
                                    if (Test-SquadJsonDuplicateKeys -Element $uProp.Value) { $thDup = $true }
                                    if ($uProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                                        foreach ($thProp in $uProp.Value.EnumerateObject()) {
                                            if ($thProp.Value.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                                                foreach ($innerProp in $thProp.Value.EnumerateObject()) {
                                                    if ($innerProp.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::String) { $thStringsValid = $false }
                                                }
                                            }
                                            else { $thStringsValid = $false }
                                        }
                                    }
                                    else { $thStringsValid = $false }
                                }
                            }
                        }
                        $unitMetas.Add([pscustomobject]@{
                                IsObject = ($unitEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object)
                                DuplicateUnitKeys = $dupKeys
                                RawPatterns = $rawPatterns.ToArray()
                                RawRoles = $rawRoles.ToArray()
                                RawAgents = $rawAgents.ToArray()
                                FindingVerificationHasDuplicates = $fvDup
                                TargetBindingHasDuplicates = $tbDup
                                TargetHintsHasDuplicates = $thDup
                                FindingVerificationAllJsonStrings = $fvAllStrings
                                TargetBindingStringsAreJsonStrings = $tbStringsValid
                                TargetHintsStringsAreJsonStrings = $thStringsValid
                                ConfirmedByUserIsJsonTrue = $confirmedJsonTrue
                            })
                    }
                }
            }
        }
        return [pscustomobject]@{
            RootIsObject = ($rootEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object)
            RootDuplicates = $rootDuplicates
            UnitsPropertyCount = $unitsPropertyCount
            UnitsArraysValid = $unitsArraysValid
            Units = $unitMetas.ToArray()
        }
    }
    catch {
        return $null
    }
    finally {
        if ($null -ne $doc) { $doc.Dispose() }
    }
}

function Get-SquadActiveSovereignPackState {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$TeamText,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Units
    )
    $hasSovereignUnitFields = $false
    foreach ($u in $Units) {
        if ($u -is [Collections.IDictionary]) {
            foreach ($k in $u.Keys) {
                if ($k -ieq 'findingVerification' -or $k -ieq 'targetBinding' -or $k -ieq 'targetHints') {
                    $hasSovereignUnitFields = $true
                }
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($TeamText)) {
        Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
    }
    $lines = $TeamText -split '\r?\n'
    $index = 0
    if ($lines.Count -gt 0 -and $lines[0] -match '^---\s*$') {
        $index = 1
        $closedFrontmatter = $false
        while ($index -lt $lines.Count) {
            if ($lines[$index] -match '^(?:---|\.\.\.)\s*$') {
                $closedFrontmatter = $true
                $index++
                break
            }
            if ($lines[$index] -match '(?i)\bPacks\s*:') {
                Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
            }
            $index++
        }
        if (-not $closedFrontmatter) {
            Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
        }
    }
    while ($index -lt $lines.Count -and [string]::IsNullOrWhiteSpace($lines[$index])) {
        $index++
    }
    $hasRosterH1 = ($index -lt $lines.Count -and $lines[$index] -cmatch '^# Squad Roster\s*$')
    if ($hasRosterH1) { $index++ }
    $inHeader = $hasRosterH1
    $inFence = $false
    $inHtmlComment = $false
    $seenPacksLine = $false
    $activePacks = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for ($i = $index; $i -lt $lines.Count; $i++) {
        $rawLine = $lines[$i]
        if ($rawLine -match '^\s*(?:`{3,}|~{3,})' -and -not $inHtmlComment) {
            if ($inHeader) {
                Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
            }
            $inFence = -not $inFence
            continue
        }
        $line = $rawLine
        if (-not $inFence) {
            $sb = [System.Text.StringBuilder]::new()
            $pos = 0
            $hadCommentTokenOnLine = $inHtmlComment
            while ($pos -lt $rawLine.Length) {
                if ($inHtmlComment) {
                    $endIdx = $rawLine.IndexOf('-->', $pos, [StringComparison]::Ordinal)
                    if ($endIdx -lt 0) {
                        $pos = $rawLine.Length
                    }
                    else {
                        $inHtmlComment = $false
                        $pos = $endIdx + 3
                    }
                }
                else {
                    $startIdx = $rawLine.IndexOf('<!--', $pos, [StringComparison]::Ordinal)
                    if ($startIdx -lt 0) {
                        $null = $sb.Append($rawLine.Substring($pos))
                        $pos = $rawLine.Length
                    }
                    else {
                        $hadCommentTokenOnLine = $true
                        $null = $sb.Append($rawLine.Substring($pos, $startIdx - $pos))
                        $inHtmlComment = $true
                        $pos = $startIdx + 4
                    }
                }
            }
            $line = $sb.ToString()
            if ($inHeader -and $hadCommentTokenOnLine -and -not [string]::IsNullOrWhiteSpace($line)) {
                if ($line -match '(?i)\bPacks\s*:' -or $inHtmlComment) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
                }
            }
        }
        if ($inHeader -and ($line -match '^##(?:\s|$)' -or $line -match '^\s*\|')) {
            if ($inHtmlComment) {
                Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
            }
            $inHeader = $false
        }
        if ($inHeader -and -not $inFence) {
            if ($line -match '(?i)^\s*>?\s*Packs\s*:' -or $line -match '(?i)\bPacks\s*:') {
                if ($seenPacksLine -or $line -cnotmatch '^Packs:[ \t]*(?<csv>[^\r\n]*)$') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
                }
                $seenPacksLine = $true
                $csv = $Matches['csv'].Trim()
                if ($csv -and $csv -cnotin @('none', '`none`', '-', [string][char]0x2014)) {
                    $rawTokens = $csv -split ','
                    foreach ($rawToken in $rawTokens) {
                        $trimmed = $rawToken.Trim()
                        if ($trimmed -cmatch '^`(?<inner>[^`]+)`$') { $trimmed = $Matches['inner'] }
                        if ($trimmed -cnotmatch '^[a-z0-9][a-z0-9-]*$' -or -not $activePacks.Add($trimmed)) {
                            Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
                        }
                    }
                }
            }
        }
        else {
            if ($line -match '(?i)^\s*>?\s*`?Packs`?\s*:' -or $line -match '(?i)\|\s*`?Packs`?\s*:') {
                Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
            }
        }
    }
    if ($inHtmlComment -and -not $seenPacksLine) {
        Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
    }
    if (-not $hasRosterH1 -and $hasSovereignUnitFields) {
        Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
    }
    return $activePacks.Contains('sovereign-cloud')
}

function Assert-SquadSovereignRouteContractAndGetEffectiveRouting {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$RoutingRows,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$RosterRows,
        [Parameter(Mandatory)][string]$ScriptRoot
    )
    $expectedLine1 = '| research, investigate, explore, find out, confirm claim, fact-check | researcher | auto | yes |'
    $expectedLine2 = '| verify finding | fact-checker | auto | yes |'
    $skillRoot = Split-Path -Parent $ScriptRoot
    $seedPath = Join-Path $skillRoot 'references' 'seed-templates.md'
    if (-not (Test-Path -LiteralPath $seedPath -PathType Leaf)) {
        Stop-SquadSovereignPlan 'SOVEREIGN_ROUTE_CONTRACT_INVALID'
    }
    $contractPaths = [Collections.Generic.List[string]]::new()
    $contractPaths.Add($seedPath)
    $builtRulesPath = Join-Path $skillRoot 'references' 'rules' 'squad-routing.md'
    $srcRulesPath = Join-Path (Split-Path -Parent (Split-Path -Parent $skillRoot)) 'instructions' 'squad' 'squad-routing.instructions.md'
    if (Test-Path -LiteralPath $builtRulesPath -PathType Leaf) { $contractPaths.Add($builtRulesPath) }
    elseif (Test-Path -LiteralPath $srcRulesPath -PathType Leaf) { $contractPaths.Add($srcRulesPath) }
    foreach ($cPath in $contractPaths) {
        $text = [IO.File]::ReadAllText($cPath, [Text.Encoding]::UTF8)
        $blockMatch = [regex]::Match($text, '(?ms)Sovereign Cloud effective routing[^\r\n]*\r?\n\r?\n```text\r?\n(?<body>.*?)\r?\n```')
        if (-not $blockMatch.Success) {
            Stop-SquadSovereignPlan 'SOVEREIGN_ROUTE_CONTRACT_INVALID'
        }
        $blockLines = @($blockMatch.Groups['body'].Value -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($blockLines.Count -ne 2 -or $blockLines[0].Trim() -cne $expectedLine1 -or $blockLines[1].Trim() -cne $expectedLine2) {
            Stop-SquadSovereignPlan 'SOVEREIGN_ROUTE_CONTRACT_INVALID'
        }
    }
    $rosteredRoles = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($rRow in $RosterRows) {
        if ($null -ne $rRow -and $rRow.ContainsKey('Role')) { $null = $rosteredRoles.Add([string]$rRow['Role']) }
    }
    $effective = [Collections.Generic.List[object]]::new()
    $sawResearcherRoute = $false
    $sawFactCheckerRoute = $false
    foreach ($row in $RoutingRows) {
        $clone = [ordered]@{}
        foreach ($k in $row.Keys) { $clone[$k] = $row[$k] }
        $roleCell = [string]$clone['Role(s)']
        $patternCell = [string]$clone['Pattern / Keyword']
        if ($roleCell -ceq 'researcher' -and $rosteredRoles.Contains('researcher')) {
            if ($patternCell -ceq 'research, investigate, explore, find out' -or
                $patternCell -ceq 'research, investigate, explore, find out, confirm claim, fact-check') {
                $clone['Pattern / Keyword'] = 'research, investigate, explore, find out, confirm claim, fact-check'
                $sawResearcherRoute = $true
            }
        }
        elseif ($roleCell -ceq 'fact-checker' -and $rosteredRoles.Contains('fact-checker')) {
            if ($patternCell -ceq 'verify finding, confirm claim, fact-check' -or $patternCell -ceq 'verify finding') {
                $clone['Pattern / Keyword'] = 'verify finding'
                $sawFactCheckerRoute = $true
            }
        }
        $effective.Add($clone)
    }
    if (($rosteredRoles.Contains('researcher') -and -not $sawResearcherRoute) -or
        ($rosteredRoles.Contains('fact-checker') -and -not $sawFactCheckerRoute)) {
        Stop-SquadSovereignPlan 'SOVEREIGN_ROUTE_CONTRACT_INVALID'
    }
    return $effective.ToArray()
}

function Test-SquadRoleReachesGuardedRoleViaAdd {
    param(
        [Parameter(Mandatory)][string]$StartRole,
        [AllowEmptyString()][string]$Owner = '',
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Bindings,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$RosterRows
    )
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $queue = [Collections.Generic.Queue[string]]::new()
    foreach ($b in $Bindings) {
        if ($b.Mode -ceq 'add' -and $b.Role -ceq $StartRole -and (-not $b.MemberName -or -not $Owner -or $b.MemberName -ceq $Owner)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$b.AlignedRole)) {
                $queue.Enqueue([string]$b.AlignedRole)
            }
        }
    }
    while ($queue.Count -gt 0) {
        $curr = $queue.Dequeue()
        if (-not $visited.Add($curr)) { continue }
        if ($curr -ieq 'fact-checker' -or $curr -ieq 'azure-diagnose') { return $true }
        foreach ($rRow in $RosterRows) {
            if ($rRow['Role'] -ieq $curr) {
                $prim = [string]$rRow['Agent Name (Primary)']
                if ($prim -ieq 'Squad Fact Checker' -or $prim -ieq 'Squad Azure Diagnose') { return $true }
            }
        }
        foreach ($b in $Bindings) {
            if ($b.Mode -ceq 'add' -and $b.Role -ieq $curr -and -not [string]::IsNullOrWhiteSpace([string]$b.AlignedRole)) {
                $queue.Enqueue([string]$b.AlignedRole)
            }
        }
    }
    return $false
}

function Invoke-SquadSovereignPrepass {
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [Parameter(Mandatory)][string]$SquadRoot,
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Units,
        [AllowNull()]$RawMeta,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$RosterRows,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$RoutingRows,
        [Parameter(Mandatory)][Collections.IDictionary]$State,
        [switch]$UnattendedRun
    )
    $connectorState = $null
    try {
        $connectorState = & $script:SquadCoordinatorModule {
            param($p) Get-SquadConnectorRosterState -TeamPath $p
        } (Join-Path $SquadRoot 'team.md')
    }
    catch {
        $connectorState = $null
    }
    $bindingsList = [Collections.Generic.List[object]]::new()
    if ($null -ne $connectorState -and $null -ne $connectorState.Bindings) {
        foreach ($rawB in $connectorState.Bindings) {
            $tRole = ''
            $tMember = ''
            if ([string]$rawB.Target -match '^(?i)role:(?<r>[a-z0-9-]+)(?:/(?<m>.+))?$') {
                $tRole = $Matches['r'].ToLowerInvariant()
                $tMember = if ($Matches.ContainsKey('m')) { ([string]$Matches['m']).Trim() } else { '' }
            }
            $bRole = if ([string]$rawB.RoleMode -ceq 'add' -and -not [string]::IsNullOrWhiteSpace([string]$rawB.AddedRole)) {
                ([string]$rawB.AddedRole).Trim().ToLowerInvariant()
            }
            else {
                $tRole
            }
            $bMember = if ([string]$rawB.RoleMode -ceq 'add') {
                ([string]$rawB.MemberName).Trim()
            }
            else {
                $tMember
            }
            $bindingsList.Add([pscustomobject]@{
                Mode             = ([string]$rawB.RoleMode).Trim().ToLowerInvariant()
                Role             = $bRole
                MemberName       = $bMember
                AlignedRole      = ([string]$rawB.AlignedRole).Trim().ToLowerInvariant()
                DefaultExecution = ([string]$rawB.DefaultExecution).Trim().ToLowerInvariant()
            })
        }
    }
    $bindings = $bindingsList.ToArray()
    $resolvedInputPath = [IO.Path]::GetFullPath($InputPath)
    $trackingSquadRoot = [IO.Path]::GetFullPath((Join-Path $RepoRoot '.copilot-tracking' 'squad'))
    $resolvedSquadRoot = [IO.Path]::GetFullPath($SquadRoot)
    $ambientCloudBlocklist = @(
        'default', 'current', 'ambient', 'auto', 'active', 'inherited', 'login', 'cli', 'mcp', 'az',
        'none', 'null', 'unknown', 'any', 'all', 'tbd', 'todo', 'placeholder', 'example'
    )
    $nilGuid = '00000000-0000-0000-0000-000000000000'
    $guidRegex = '^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'
    $armScopeRegex = '^/subscriptions/(?<subId>[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})(?:/resourceGroups/(?<rg>[A-Za-z0-9._()-]{1,90})(?:/providers/(?<ns>[A-Za-z0-9.]+)(?:/[A-Za-z0-9._-]+/[A-Za-z0-9._()-]+)+)?)?$'
    $isUnattendedDiagnose = $UnattendedRun.IsPresent -or
        ($State.Contains('unattended') -and $State['unattended'] -eq $true) -or
        ($State.Contains('mode') -and -not [string]::IsNullOrWhiteSpace([string]$State['mode']) -and [string]$State['mode'] -cne 'interactive')
    $validatedPayloads = @{}

    if ($null -eq $RawMeta -or -not $RawMeta.RootIsObject) {
        Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
    }
    if ($RawMeta.RootDuplicates.Contains('squadRoot')) {
        Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
    }
    if ($RawMeta.RootDuplicates.Count -gt 0 -or
        $RawMeta.UnitsPropertyCount -ne 1 -or
        -not $RawMeta.UnitsArraysValid -or
        $null -eq $RawMeta.Units -or
        $RawMeta.Units.Count -ne $Units.Count) {
        Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
    }

    for ($idx = 0; $idx -lt $Units.Count; $idx++) {
        $unit = $Units[$idx]
        if ($unit -isnot [Collections.IDictionary]) {
            Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
        }
        $unitMeta = $RawMeta.Units[$idx]
        if ($null -eq $unitMeta -or -not $unitMeta.IsObject) {
            Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
        }
        $role = if ($unit.Contains('role') -and $unit.role -is [string]) { [string]$unit.role } else { '' }
        $owner = if ($unit.Contains('owner') -and $unit.owner -is [string]) { [string]$unit.owner } else { '' }
        $requestedAgent = if ($unit.Contains('agent') -and $unit.agent -is [string]) { (Resolve-SquadAgentName -Name ([string]$unit.agent) -Role $role).Name } else { '' }
        $execution = if ($unit.Contains('execution') -and $unit.execution -is [string]) { [string]$unit.execution } else { '' }
        $pattern = if ($unit.Contains('pattern') -and $unit.pattern -is [string]) { [string]$unit.pattern } else { '' }
        $hasFindingField = $false
        $hasTargetBindingField = $false
        $hasTargetHintsField = $false
        foreach ($k in $unit.Keys) {
            if ($k -ieq 'findingVerification') { $hasFindingField = $true }
            if ($k -ieq 'targetBinding') { $hasTargetBindingField = $true }
            if ($k -ieq 'targetHints') { $hasTargetHintsField = $true }
        }
        $roleRows = @($RosterRows | Where-Object { $_['Role'] -ceq $role -and (-not $owner -or $_['Member Name'] -ceq $owner) })
        $primaryMatchesVerifier = @($roleRows | Where-Object { [string]$_['Agent Name (Primary)'] -ieq 'Squad Fact Checker' }).Count -gt 0
        $primaryMatchesDiagnose = @($roleRows | Where-Object { [string]$_['Agent Name (Primary)'] -ieq 'Squad Azure Diagnose' }).Count -gt 0

        $reachesGuardedViaAdd = if ($role) { Test-SquadRoleReachesGuardedRoleViaAdd -StartRole $role -Owner $owner -Bindings $bindings -RosterRows $RosterRows } else { $false }
        $reachesGuardedViaOutputs = $false
        if ($unit.Contains('allowedOutputs') -and $unit.allowedOutputs -is [array]) {
            foreach ($outEntry in $unit.allowedOutputs) {
                if ($outEntry -is [Collections.IDictionary] -and $outEntry.Contains('role') -and $outEntry['role'] -is [string]) {
                    $outRole = [string]$outEntry['role']
                    if ($outRole -ieq 'fact-checker' -or $outRole -ieq 'azure-diagnose') {
                        $reachesGuardedViaOutputs = $true
                    }
                    else {
                        foreach ($rRow in $RosterRows) {
                            if ($rRow['Role'] -ieq $outRole -and ([string]$rRow['Agent Name (Primary)'] -ieq 'Squad Fact Checker' -or [string]$rRow['Agent Name (Primary)'] -ieq 'Squad Azure Diagnose')) {
                                $reachesGuardedViaOutputs = $true
                            }
                        }
                        if (-not $reachesGuardedViaOutputs -and (Test-SquadRoleReachesGuardedRoleViaAdd -StartRole $outRole -Bindings $bindings -RosterRows $RosterRows)) {
                            $reachesGuardedViaOutputs = $true
                        }
                    }
                }
            }
        }

        $rawGuardedVerifierSelector = $false
        $rawGuardedDiagnoseSelector = $false
        $hasDuplicateSelectorKey = $false
        if ($null -ne $unitMeta) {
            if ($unitMeta.DuplicateUnitKeys.Contains('role') -or
                $unitMeta.DuplicateUnitKeys.Contains('agent') -or
                $unitMeta.DuplicateUnitKeys.Contains('pattern') -or
                $unitMeta.DuplicateUnitKeys.Contains('owner') -or
                $unitMeta.DuplicateUnitKeys.Contains('execution') -or
                $unitMeta.DuplicateUnitKeys.Contains('selectionCue')) {
                $hasDuplicateSelectorKey = $true
            }
            if ($null -ne $unitMeta.RawRoles) {
                foreach ($rawRole in $unitMeta.RawRoles) {
                    $rawRoleTrimmed = [string]$rawRole
                    if ($rawRoleTrimmed -ieq 'fact-checker') { $rawGuardedVerifierSelector = $true }
                    elseif ($rawRoleTrimmed -ieq 'azure-diagnose') { $rawGuardedDiagnoseSelector = $true }
                    else {
                        foreach ($rRow in $RosterRows) {
                            if ($rRow['Role'] -ieq $rawRoleTrimmed) {
                                $rPrim = [string]$rRow['Agent Name (Primary)']
                                if ($rPrim -ieq 'Squad Fact Checker') { $rawGuardedVerifierSelector = $true }
                                elseif ($rPrim -ieq 'Squad Azure Diagnose') { $rawGuardedDiagnoseSelector = $true }
                            }
                        }
                        if (-not $rawGuardedVerifierSelector -and -not $rawGuardedDiagnoseSelector -and
                            (Test-SquadRoleReachesGuardedRoleViaAdd -StartRole $rawRoleTrimmed -Owner $owner -Bindings $bindings -RosterRows $RosterRows)) {
                            $rawGuardedVerifierSelector = $true
                        }
                    }
                }
            }
            if ($null -ne $unitMeta.RawAgents) {
                foreach ($rawAgent in $unitMeta.RawAgents) {
                    $rawAgentTrimmed = (Resolve-SquadAgentName -Name ([string]$rawAgent) -Role $role).Name
                    if ($rawAgentTrimmed -ieq 'Squad Fact Checker') { $rawGuardedVerifierSelector = $true }
                    elseif ($rawAgentTrimmed -ieq 'Squad Azure Diagnose') { $rawGuardedDiagnoseSelector = $true }
                }
            }
        }
        if ($hasDuplicateSelectorKey -and (
                $rawGuardedVerifierSelector -or $rawGuardedDiagnoseSelector -or
                ($role -ieq 'fact-checker') -or ($requestedAgent -ieq 'Squad Fact Checker') -or $primaryMatchesVerifier -or
                ($role -ieq 'azure-diagnose') -or ($requestedAgent -ieq 'Squad Azure Diagnose') -or $primaryMatchesDiagnose -or
                $hasFindingField -or $hasTargetBindingField -or $hasTargetHintsField -or
                $reachesGuardedViaAdd -or $reachesGuardedViaOutputs)) {
            Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
        }

        $isVerifierSubject = ($role -ieq 'fact-checker') -or ($requestedAgent -ieq 'Squad Fact Checker') -or $primaryMatchesVerifier
        $isDiagnoseSubject = ($role -ieq 'azure-diagnose') -or ($requestedAgent -ieq 'Squad Azure Diagnose') -or $primaryMatchesDiagnose

        # 1. Broad verifier selector -> SOVEREIGN_FINDING_ROUTE_REFUSED
        if ($isVerifierSubject -or $hasFindingField) {
            $rawPatternsToCheck = [Collections.Generic.List[string]]::new()
            if ($pattern) { $rawPatternsToCheck.Add($pattern) }
            if ($null -ne $unitMeta -and $null -ne $unitMeta.RawPatterns) {
                foreach ($rp in $unitMeta.RawPatterns) { $rawPatternsToCheck.Add([string]$rp) }
            }
            foreach ($patText in $rawPatternsToCheck) {
                $patTokens = @($patText -split ',' | ForEach-Object { $_.Trim() })
                if ($patTokens -icontains 'confirm claim' -or $patTokens -icontains 'fact-check') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_ROUTE_REFUSED'
                }
            }
            if ($isVerifierSubject) {
                $candidateRoutes = @($RoutingRows | Where-Object {
                        $role -cin @($_['Role(s)'] -split ',\s*' | ForEach-Object { $_ -replace ' \(optional\)$', '' })
                    })
                if ($unit.Contains('pattern')) {
                    if ($unit.pattern -isnot [string] -or [string]::IsNullOrWhiteSpace($pattern)) {
                        Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_ROUTE_REFUSED'
                    }
                    $candidateRoutes = @($candidateRoutes | Where-Object { $_['Pattern / Keyword'] -ceq $pattern })
                }
                foreach ($cRoute in $candidateRoutes) {
                    $routeTokens = @([string]$cRoute['Pattern / Keyword'] -split ',' | ForEach-Object { $_.Trim() })
                    if ($routeTokens -icontains 'confirm claim' -or $routeTokens -icontains 'fact-check') {
                        Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_ROUTE_REFUSED'
                    }
                }
            }
        }

        # 2. Finding verification check -> SOVEREIGN_FINDING_VERIFICATION_REQUIRED
        $validatedFinding = $null
        if ($isVerifierSubject -or $hasFindingField) {
            if (-not $unit.Contains('findingVerification') -or $null -eq $unit['findingVerification'] -or $unit['findingVerification'] -isnot [Collections.IDictionary]) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            if ($null -ne $unitMeta -and ($unitMeta.FindingVerificationHasDuplicates -or $unitMeta.DuplicateUnitKeys.Contains('findingVerification') -or -not $unitMeta.FindingVerificationAllJsonStrings)) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            $fv = $unit['findingVerification']
            if ($fv.Keys.Count -ne 3) { Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED' }
            foreach ($reqKey in @('ref', 'result', 'claim')) {
                if (@($fv.Keys | Where-Object { $_ -ceq $reqKey }).Count -ne 1) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
                $val = $fv[$reqKey]
                if ($val -isnot [string] -or [string]::IsNullOrWhiteSpace($val) -or $val -match '[\x00-\x1F\x7F\u0085\u2028\u2029]') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
            }
            $fvRef = [string]$fv['ref']
            $fvResult = [string]$fv['result']
            $fvClaim = [string]$fv['claim']
            if ($fvResult -cnotin @('FAIL', 'PARTIAL')) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            if ($fvRef.Trim() -cne $fvRef -or
                $fvRef -match '^[A-Za-z][A-Za-z0-9+.-]*:' -or
                $fvRef -match '://' -or
                [IO.Path]::IsPathRooted($fvRef) -or
                $fvRef -match '^[\\/]' -or
                $fvRef -match '[\\/]$' -or
                $fvRef -match '[:*?\x00\[\]]' -or
                $fvRef -notmatch '\.json$') {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            $refSegments = @($fvRef -split '[\\/]')
            if ($refSegments.Count -eq 0) { Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED' }
            foreach ($seg in $refSegments) {
                if ([string]::IsNullOrEmpty($seg) -or $seg -ceq '.' -or $seg -ceq '..' -or $seg -ieq '.connector-drops' -or $seg -match '\.$') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
            }
            $resolvedRef = ''
            try {
                $resolvedRef = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $fvRef -AllowMissing
            }
            catch {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            if ($resolvedRef -ieq $RepoRoot -or $resolvedRef -ieq $resolvedInputPath) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            foreach ($forbiddenRoot in @($trackingSquadRoot, $resolvedSquadRoot)) {
                $relToForbidden = [IO.Path]::GetRelativePath($forbiddenRoot, $resolvedRef)
                if ($relToForbidden -eq '.' -or $relToForbidden -notmatch '^\.\.(?:[\\/]|$)') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
            }
            $walkPath = $RepoRoot
            foreach ($seg in $refSegments) {
                $walkPath = Join-Path $walkPath $seg
                if (-not (Test-Path -LiteralPath $walkPath)) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
                $item = Get-Item -LiteralPath $walkPath -Force
                if ($null -ne $item.LinkType -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
            }
            if (-not (Test-Path -LiteralPath $resolvedRef -PathType Leaf)) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            $fileInfo = [IO.FileInfo]::new($resolvedRef)
            if ($fileInfo.Length -le 0 -or $fileInfo.Length -gt 10485760) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            $rawBytes = [IO.File]::ReadAllBytes($resolvedRef)
            if ([Array]::IndexOf($rawBytes, [byte]0) -ge 0) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            $findingJsonText = ''
            try {
                $utf8Strict = [Text.UTF8Encoding]::new($false, $true)
                $findingJsonText = $utf8Strict.GetString($rawBytes)
            }
            catch {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            if ($findingJsonText.StartsWith([char]0xFEFF)) {
                $findingJsonText = $findingJsonText.Substring(1)
            }
            if ([string]::IsNullOrWhiteSpace($findingJsonText)) {
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            $findingDoc = $null
            try {
                $fOpts = [System.Text.Json.JsonDocumentOptions]@{
                    CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
                    AllowTrailingCommas = $false
                }
                $findingDoc = [System.Text.Json.JsonDocument]::Parse($findingJsonText, $fOpts)
                $fRoot = $findingDoc.RootElement
                if (Test-SquadJsonDuplicateKeys -Element $fRoot) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
                $entries = [Collections.Generic.List[System.Text.Json.JsonElement]]::new()
                if ($fRoot.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                    $entries.Add($fRoot)
                }
                elseif ($fRoot.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
                    foreach ($el in $fRoot.EnumerateArray()) {
                        if ($el.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) {
                            Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                        }
                        $entries.Add($el)
                    }
                }
                if ($entries.Count -eq 0) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
                $seenFindingIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                $matchingEntries = [Collections.Generic.List[object]]::new()
                foreach ($entry in $entries) {
                    $resEl = [System.Text.Json.JsonElement]::new()
                    $claimEl = [System.Text.Json.JsonElement]::new()
                    if (-not $entry.TryGetProperty('result', [ref]$resEl) -or $resEl.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
                        -not $entry.TryGetProperty('claim', [ref]$claimEl) -or $claimEl.ValueKind -ne [System.Text.Json.JsonValueKind]::String) {
                        Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                    }
                    $eRes = $resEl.GetString()
                    $eClaim = $claimEl.GetString()
                    if ([string]::IsNullOrWhiteSpace($eRes) -or $eRes -match '[\x00-\x1F\x7F\u0085\u2028\u2029]' -or
                        [string]::IsNullOrWhiteSpace($eClaim) -or $eClaim -match '[\x00-\x1F\x7F\u0085\u2028\u2029]') {
                        Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                    }
                    $eId = ''
                    $hasId = $false
                    $idEl = [System.Text.Json.JsonElement]::new()
                    if ($entry.TryGetProperty('id', [ref]$idEl)) {
                        if ($idEl.ValueKind -ne [System.Text.Json.JsonValueKind]::String) {
                            Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                        }
                        $eId = $idEl.GetString()
                        if ([string]::IsNullOrWhiteSpace($eId) -or $eId -match '[\x00-\x1F\x7F\u0085\u2028\u2029]' -or -not $seenFindingIds.Add($eId)) {
                            Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                        }
                        $hasId = $true
                    }
                    if ($eClaim -ceq $fvClaim -or ($hasId -and $eId -ceq $fvClaim)) {
                        $matchingEntries.Add([pscustomobject]@{ Result = $eRes; Claim = $eClaim; Id = $eId })
                    }
                }
                if ($matchingEntries.Count -ne 1 -or $matchingEntries[0].Result -cne $fvResult) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
                }
            }
            catch {
                if ($_.Exception.Message -like 'SOVEREIGN_*') { throw }
                Stop-SquadSovereignPlan 'SOVEREIGN_FINDING_VERIFICATION_REQUIRED'
            }
            finally {
                if ($null -ne $findingDoc) { $findingDoc.Dispose() }
            }
            $validatedFinding = [ordered]@{
                ref    = $fvRef
                result = $fvResult
                claim  = $fvClaim
            }
        }

        # 3 & 4. Target binding and target hints -> SOVEREIGN_TARGET_BINDING_REQUIRED / SOVEREIGN_TARGET_BINDING_MISMATCH
        $validatedTargetBinding = $null
        if (($isDiagnoseSubject -or $hasTargetBindingField -or $hasTargetHintsField) -and -not $isVerifierSubject) {
            if ($isUnattendedDiagnose) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            if (-not $unit.Contains('targetBinding') -or $null -eq $unit['targetBinding'] -or $unit['targetBinding'] -isnot [Collections.IDictionary]) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            if ($null -ne $unitMeta -and ($unitMeta.TargetBindingHasDuplicates -or $unitMeta.DuplicateUnitKeys.Contains('targetBinding') -or -not $unitMeta.ConfirmedByUserIsJsonTrue -or -not $unitMeta.TargetBindingStringsAreJsonStrings)) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            $tb = $unit['targetBinding']
            if ($tb.Keys.Count -ne 5) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            foreach ($reqKey in @('cloud', 'tenant', 'subscription', 'resourceScope', 'confirmedByUser')) {
                if (@($tb.Keys | Where-Object { $_ -ceq $reqKey }).Count -ne 1) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
                }
            }
            if ($tb['confirmedByUser'] -isnot [bool] -or $tb['confirmedByUser'] -ne $true) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            foreach ($strKey in @('cloud', 'tenant', 'subscription', 'resourceScope')) {
                $sVal = $tb[$strKey]
                if ($sVal -isnot [string] -or [string]::IsNullOrWhiteSpace($sVal) -or $sVal.Trim() -cne $sVal -or
                    $sVal -match '[\x00-\x1F\x7F\u0085\u2028\u2029]' -or
                    $sVal -match '[*?%\[\]#;&|`$<>''"\\@]') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
                }
            }
            $tbCloud = [string]$tb['cloud']
            $tbTenant = [string]$tb['tenant']
            $tbSub = [string]$tb['subscription']
            $tbScope = [string]$tb['resourceScope']
            if ($tbCloud -cnotmatch '^[A-Za-z][A-Za-z0-9._-]{1,63}$' -or $ambientCloudBlocklist -icontains $tbCloud) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            if ($tbTenant -notmatch $guidRegex -or $tbTenant -ieq $nilGuid -or
                $tbSub -notmatch $guidRegex -or $tbSub -ieq $nilGuid) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            if ($tbScope -notmatch $armScopeRegex) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            $scopeSubId = [string]$Matches['subId']
            $scopeRg = if ($Matches.ContainsKey('rg')) { [string]$Matches['rg'] } else { '' }
            $scopeSegments = @($tbScope.TrimStart('/') -split '/')
            foreach ($sSeg in $scopeSegments) {
                if ([string]::IsNullOrEmpty($sSeg) -or $sSeg -ceq '.' -or $sSeg -ceq '..') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
                }
            }
            if ($scopeSubId -ieq $nilGuid -or ($scopeRg -and $scopeRg -match '\.$')) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_REQUIRED'
            }
            if ($scopeSubId -ine $tbSub) {
                Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
            }
            if ($hasTargetHintsField) {
                if (-not $unit.Contains('targetHints') -or $null -eq $unit['targetHints'] -or $unit['targetHints'] -isnot [Collections.IDictionary] -or $unit['targetHints'].Count -eq 0) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                }
                if ($null -ne $unitMeta -and ($unitMeta.TargetHintsHasDuplicates -or $unitMeta.DuplicateUnitKeys.Contains('targetHints') -or -not $unitMeta.TargetHintsStringsAreJsonStrings)) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                }
                $th = $unit['targetHints']
                foreach ($hSourceKey in $th.Keys) {
                    if ($hSourceKey -cnotin @('unit', 'output', 'request')) {
                        Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                    }
                    $hGroup = $th[$hSourceKey]
                    if ($null -eq $hGroup -or $hGroup -isnot [Collections.IDictionary] -or $hGroup.Count -eq 0) {
                        Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                    }
                    foreach ($hFieldKey in $hGroup.Keys) {
                        if ($hFieldKey -cnotin @('cloud', 'tenant', 'subscription', 'resourceScope')) {
                            Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                        }
                        $hVal = $hGroup[$hFieldKey]
                        if ($hVal -isnot [string] -or [string]::IsNullOrWhiteSpace($hVal) -or $hVal.Trim() -cne $hVal -or
                            $hVal -match '[\x00-\x1F\x7F\u0085\u2028\u2029]' -or
                            $hVal -match '[*?%\[\]#;&|`$<>''"\\@]') {
                            Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                        }
                        if ([string]$hVal -cne [string]$tb[$hFieldKey]) {
                            Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                        }
                    }
                }
            }
            $validatedTargetBinding = [ordered]@{
                cloud           = $tbCloud
                tenant          = $tbTenant
                subscription    = $tbSub
                resourceScope   = $tbScope
                confirmedByUser = $true
            }
        }

        # 5. Endpoint invariants -> SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED
        if ($reachesGuardedViaAdd -or $reachesGuardedViaOutputs) {
            Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
        }
        if (($hasFindingField -and ($hasTargetBindingField -or $hasTargetHintsField)) -or
            ($isVerifierSubject -and ($hasTargetBindingField -or $hasTargetHintsField)) -or
            ($isDiagnoseSubject -and $hasFindingField)) {
            Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
        }
        if ($isVerifierSubject -or $hasFindingField) {
            if ($null -ne $unitMeta -and ($unitMeta.DuplicateUnitKeys.Contains('role') -or $unitMeta.DuplicateUnitKeys.Contains('agent') -or $unitMeta.DuplicateUnitKeys.Contains('owner') -or $unitMeta.DuplicateUnitKeys.Contains('execution') -or $unitMeta.DuplicateUnitKeys.Contains('selectionCue'))) {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            if ($roleRows.Count -ne 1) {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            $vRow = $roleRows[0]
            $vMember = [string]$vRow['Member Name']
            $vPrimary = [string]$vRow['Agent Name (Primary)']
            $matchingBindings = @($bindings | Where-Object {
                    $_.Role -ceq $role -and (-not $_.MemberName -or $_.MemberName -ceq $vMember)
                })
            if ($execution -and $execution -cne 'original') {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            foreach ($mb in $matchingBindings) {
                if ($mb.Mode -ceq 'add') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
                }
                if ($mb.Mode -ceq 'replace' -and $execution -cne 'original' -and [string]$mb.DefaultExecution -cne 'original') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
                }
            }
            $factCheckerRostered = @($RosterRows | Where-Object { $_['Role'] -ceq 'fact-checker' }).Count -gt 0
            if ($role -ceq 'fact-checker') {
                if ($vPrimary -cne 'Squad Fact Checker' -or ($unit.Contains('agent') -and $requestedAgent -cne 'Squad Fact Checker')) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
                }
            }
            elseif ($role -ceq 'security' -and -not $factCheckerRostered -and $unit.Contains('agent') -and $requestedAgent -ceq 'Squad Fact Checker') {
                $vAlternates = @([string]$vRow['Alternate Agents'] -split ',\s*')
                $vCue = if ($unit.Contains('selectionCue') -and $unit.selectionCue -is [string]) { [string]$unit.selectionCue } else { '' }
                if ('Squad Fact Checker' -cnotin $vAlternates -or
                    [string]::IsNullOrWhiteSpace($vCue) -or
                    [string]$vRow['Selection Cue'] -notmatch '(?i)verify a finding' -or
                    $vCue -notmatch '(?i)verify a finding' -or
                    [string]$vRow['Selection Cue'].IndexOf($vCue, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
                    Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
                }
            }
            else {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            if ($unit.Contains('id') -and $unit.id -is [string] -and $null -ne $validatedFinding) {
                $validatedPayloads[[string]$unit.id] = [pscustomobject]@{
                    Kind  = 'findingVerification'
                    Value = $validatedFinding
                }
            }
        }
        elseif ($isDiagnoseSubject -or $hasTargetBindingField -or $hasTargetHintsField) {
            if ($null -ne $unitMeta -and ($unitMeta.DuplicateUnitKeys.Contains('role') -or $unitMeta.DuplicateUnitKeys.Contains('agent') -or $unitMeta.DuplicateUnitKeys.Contains('owner') -or $unitMeta.DuplicateUnitKeys.Contains('execution') -or $unitMeta.DuplicateUnitKeys.Contains('selectionCue'))) {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            if ($role -cne 'azure-diagnose' -or $roleRows.Count -ne 1) {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            $dRow = $roleRows[0]
            $dMember = [string]$dRow['Member Name']
            $dPrimary = [string]$dRow['Agent Name (Primary)']
            if ($dPrimary -cne 'Squad Azure Diagnose' -or ($unit.Contains('agent') -and $requestedAgent -cne 'Squad Azure Diagnose')) {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            $matchingBindings = @($bindings | Where-Object {
                    $_.Role -ceq $role -and (-not $_.MemberName -or $_.MemberName -ceq $dMember)
                })
            if ($execution -and $execution -cne 'original') {
                Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
            }
            foreach ($mb in $matchingBindings) {
                if ($mb.Mode -ceq 'add') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
                }
                if ($mb.Mode -ceq 'replace' -and $execution -cne 'original' -and [string]$mb.DefaultExecution -cne 'original') {
                    Stop-SquadSovereignPlan 'SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED'
                }
            }
            if ($unit.Contains('id') -and $unit.id -is [string] -and $null -ne $validatedTargetBinding) {
                $validatedPayloads[[string]$unit.id] = [pscustomobject]@{
                    Kind  = 'targetBinding'
                    Value = $validatedTargetBinding
                }
            }
        }
    }
    return $validatedPayloads
}

try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    $rawPlanMeta = Get-SquadRawPlanMetadata -Path $InputPath
    $inputData = Get-Content -LiteralPath $InputPath -Raw | ConvertFrom-Json -AsHashtable
    if ($inputData -isnot [Collections.IDictionary]) { throw 'Expected an object.' }
    foreach ($key in @('squadRoot', 'units')) {
        if (-not $inputData.Contains($key)) { throw "Missing dispatch-plan field: $key" }
    }
    foreach ($key in $inputData.Keys) {
        if ($key -notin @('squadRoot', 'units', 'council', 'planPath', 'admissionApproved', 'agentTypes', 'availableModels', 'rejectedModels', 'sessionModel', 'asOf', 'requestedModelRouting', 'manualModels', 'economyConsent', 'requestedDepth', 'depthSource', 'depthEvidence', 'reasoningEfforts', 'cost', 'requestedConnectionBinding', 'connectionOverrideSource', 'sessionId', 'hostIsolationCapabilities', 'activeTargetContext', 'ambientProviderTargets', 'expectedConnectionSnapshotHashes')) { throw "Unsupported dispatch-plan field: $key" }
    }
    if ($inputData.units -isnot [array] -or $inputData.units.Count -eq 0) { throw 'units must be a nonempty array.' }
    foreach ($key in @('council', 'admissionApproved')) {
        if ($inputData.Contains($key) -and $inputData[$key] -isnot [bool]) { throw "$key must be boolean." }
    }
    $agentTypes = @()
    if ($inputData.Contains('agentTypes')) {
        if ($inputData.agentTypes -isnot [array] -or @($inputData.agentTypes | Where-Object { $_ -isnot [string] }).Count) { throw 'agentTypes must be the host string array.' }
        $agentTypes = @($inputData.agentTypes)
    }
    $availableModels = @()
    if ($inputData.Contains('availableModels')) {
        if ($inputData.availableModels -isnot [array] -or @($inputData.availableModels | Where-Object { $_ -isnot [string] }).Count) { throw 'availableModels must be the host string array.' }
        $availableModels = @($inputData.availableModels)
    }
    $rejectedModels = @()
    if ($inputData.Contains('rejectedModels')) {
        if ($inputData.rejectedModels -isnot [array] -or @($inputData.rejectedModels | Where-Object { $_ -isnot [string] }).Count) { throw 'rejectedModels must be the host-rejected string array.' }
        $rejectedModels = @($inputData.rejectedModels | ForEach-Object { $_.Trim() })
        if (@($rejectedModels | Where-Object { -not $_ -or $_ -match '[\x00-\x1F\x7F\u0085\u2028\u2029]' }).Count) {
            throw 'rejectedModels entries must be nonempty single-line model ids.'
        }
    }
    $sessionModel = if ($inputData.Contains('sessionModel')) { [string]$inputData.sessionModel } else { '' }
    $asOf = if ($inputData.Contains('asOf')) {
        $parsed = [datetime]::MinValue
        if (-not [datetime]::TryParse([string]$inputData.asOf, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AllowWhiteSpaces, [ref]$parsed)) { throw 'asOf must be a date.' }
        $parsed
    }
    else { Get-Date }
    $requestedModelRouting = if ($inputData.Contains('requestedModelRouting')) { [string]$inputData.requestedModelRouting } else { '' }
    if ($requestedModelRouting -and $requestedModelRouting -notin @('ranked', 'economy', 'manual')) {
        throw 'requestedModelRouting must be ranked, economy, or manual.'
    }
    $manualModels = if ($inputData.Contains('manualModels')) { $inputData.manualModels } else { [ordered]@{} }
    if ($manualModels -isnot [Collections.IDictionary]) { throw 'manualModels must be a role-to-model object.' }
    $economyConsent = if ($inputData.Contains('economyConsent')) { $inputData.economyConsent } else { $null }
    if ($null -ne $economyConsent -and $economyConsent -isnot [Collections.IDictionary]) { throw 'economyConsent must be an object.' }
    $hasRequestedDepth = $inputData.Contains('requestedDepth')
    $requestedDepth = if ($hasRequestedDepth) { [string]$inputData.requestedDepth } else { 'standard' }
    if ($requestedDepth -cnotin @('quick', 'standard')) { throw 'requestedDepth must be quick or standard.' }
    $depthSource = if ($inputData.Contains('depthSource')) { [string]$inputData.depthSource } else { 'default' }
    if ($depthSource -cnotin @('default', 'input', 'federation', 'workflow')) { throw 'depthSource must be default, input, federation, or workflow.' }
    if (-not $hasRequestedDepth -and $depthSource -cne 'default') { throw 'depthSource requires requestedDepth.' }
    if ($requestedDepth -ceq 'quick' -and $depthSource -cnotin @('input', 'federation', 'workflow')) {
        throw 'requestedDepth quick requires trusted depthSource input, federation, or workflow; omission is standard and quick is never inferred.'
    }
    $requestedConnectionBinding = if ($inputData.Contains('requestedConnectionBinding')) { $inputData.requestedConnectionBinding } else { $null }
    if ($null -ne $requestedConnectionBinding -and $requestedConnectionBinding -isnot [string] -and $requestedConnectionBinding -isnot [Collections.IDictionary]) {
        throw 'requestedConnectionBinding must be a bindingId string or unit/role-to-bindingId object.'
    }
    $connectionOverrideSource = if ($inputData.Contains('connectionOverrideSource')) { [string]$inputData.connectionOverrideSource } else { 'interactive' }
    if ($connectionOverrideSource -cnotin @('interactive', 'workflow', 'unattended-data')) {
        throw 'connectionOverrideSource must be interactive, workflow, or unattended-data.'
    }
    $sessionId = if ($inputData.Contains('sessionId')) { [string]$inputData.sessionId } else { '' }
    $hostIsolationCapabilities = if ($inputData.Contains('hostIsolationCapabilities')) { $inputData.hostIsolationCapabilities } else { $null }
    $activeTargetContext = if ($inputData.Contains('activeTargetContext')) { $inputData.activeTargetContext } else { $null }
    if ($null -ne $activeTargetContext -and $activeTargetContext -isnot [Collections.IDictionary]) {
        throw 'activeTargetContext must be an object.'
    }
    $ambientProviderTargets = @(if ($inputData.Contains('ambientProviderTargets') -and $null -ne $inputData.ambientProviderTargets) { $inputData.ambientProviderTargets })
    $expectedConnectionSnapshotHashes = if ($inputData.Contains('expectedConnectionSnapshotHashes')) { $inputData.expectedConnectionSnapshotHashes } else { $null }
    if ($null -ne $expectedConnectionSnapshotHashes -and $expectedConnectionSnapshotHashes -isnot [Collections.IDictionary]) {
        throw 'expectedConnectionSnapshotHashes must be an object.'
    }
    $depthEvidence = if ($inputData.Contains('depthEvidence')) { $inputData.depthEvidence } else { [ordered]@{} }
    if ($depthEvidence -isnot [Collections.IDictionary]) { throw 'depthEvidence must be an object.' }
    if ($depthEvidence.Count -gt 0 -and $requestedDepth -cne 'quick') { throw 'depthEvidence requires requestedDepth quick.' }
    foreach ($key in $depthEvidence.Keys) {
        if ($key -cnotin @('exactTargets', 'noOpenQuestions', 'noCouncilLens', 'noGateTrigger', 'noCritiqueRequested', 'discoveryExplicit', 'reuse')) { throw "Unsupported depthEvidence field: $key" }
    }
    foreach ($key in @('exactTargets', 'noOpenQuestions', 'noCouncilLens', 'noGateTrigger', 'noCritiqueRequested')) {
        if ($depthEvidence.Contains($key) -and ($depthEvidence[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($depthEvidence[$key]) -or
                $depthEvidence[$key].Length -gt 300 -or $depthEvidence[$key] -match '[\x00-\x1F\x7F\u0085\u2028\u2029]')) {
            throw "depthEvidence.$key must be a nonempty single-line string of at most 300 characters."
        }
    }
    if ($depthEvidence.Contains('discoveryExplicit') -and $depthEvidence.discoveryExplicit -isnot [bool]) { throw 'depthEvidence.discoveryExplicit must be boolean.' }
    if ($depthEvidence.Contains('reuse')) {
        if ($depthEvidence.reuse -isnot [array] -or $depthEvidence.reuse.Count -gt 8) { throw 'depthEvidence.reuse must be an array of at most 8 artifacts.' }
        foreach ($item in $depthEvidence.reuse) {
            if ($item -isnot [Collections.IDictionary]) { throw 'Each depthEvidence.reuse entry must be an object.' }
            foreach ($key in $item.Keys) {
                if ($key -cnotin @('stage', 'path', 'covers')) { throw "Unsupported depthEvidence.reuse field: $key" }
            }
            foreach ($key in @('stage', 'path', 'covers')) {
                if (-not $item.Contains($key) -or $item[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($item[$key]) -or
                    $item[$key].Length -gt 300 -or $item[$key] -match '[\x00-\x1F\x7F\u0085\u2028\u2029]') {
                    throw "depthEvidence.reuse.$key must be a nonempty single-line string of at most 300 characters."
                }
            }
        }
    }
    $reasoningEfforts = @()
    if ($inputData.Contains('reasoningEfforts')) {
        if ($inputData.reasoningEfforts -isnot [array] -or $inputData.reasoningEfforts.Count -gt 8 -or
            @($inputData.reasoningEfforts | Where-Object { $_ -isnot [string] -or $_ -cnotmatch '^[a-z][a-z-]{0,23}$' }).Count) { throw 'reasoningEfforts must be the host reasoning_effort enum: at most 8 lowercase strings.' }
        $reasoningEfforts = @($inputData.reasoningEfforts)
    }
    $root = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $inputData.squadRoot
    $federation = Test-Path -LiteralPath (Join-Path $root 'federation.md')
    $council = $inputData.Contains('council') -and $inputData.council
    $planPath = if ($inputData.Contains('planPath')) { Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $inputData.planPath } else { '' }
    $planFanOut = $requestedDepth -ceq 'quick' -and (Test-SquadDeliverableFanOutPlan -PlanPath $planPath -RepoRoot $RepoRoot)
    $state = Get-Content -LiteralPath (Join-Path $root 'state.json') -Raw | ConvertFrom-Json -AsHashtable
    $unattendedRun = $state.Contains('trigger') -and $state['trigger'] -is [Collections.IDictionary]
    if ($depthSource -ceq 'workflow' -and -not $unattendedRun) { throw 'depthSource workflow is valid only on an unattended Watch Mode run.' }
    $depthQuick = $requestedDepth -ceq 'quick' -and -not $unattendedRun
    $teamText = ''
    if (-not $federation) {
        $teamPath = Join-Path $root 'team.md'
        if (-not (Test-Path -LiteralPath $teamPath -PathType Leaf)) {
            Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
        }
        $teamText = [IO.File]::ReadAllText($teamPath)
    }
    $sovereignActive = if ($federation) { $false } else { Get-SquadActiveSovereignPackState -TeamText $teamText -Units $inputData.units }
    if (-not $federation -and (
            $null -eq $rawPlanMeta -or
            -not $rawPlanMeta.RootIsObject -or
            $rawPlanMeta.RootDuplicates.Contains('squadRoot'))) {
        $decodedHasGuardedField = $false
        foreach ($u in $inputData.units) {
            if ($u -is [Collections.IDictionary]) {
                foreach ($k in $u.Keys) {
                    if ($k -ieq 'findingVerification' -or $k -ieq 'targetBinding' -or $k -ieq 'targetHints') {
                        $decodedHasGuardedField = $true
                    }
                }
            }
        }
        if ($sovereignActive -or $decodedHasGuardedField) {
            Stop-SquadSovereignPlan 'SOVEREIGN_PACK_CONTEXT_INVALID'
        }
    }
    $roster = @()
    $registry = @()
    if ($federation) {
        $tables = @(Read-SquadTables (Join-Path $root 'federation.md') | Where-Object { 'Sub-squad' -in $_.Header -and 'Location' -in $_.Header })
        if ($tables.Count -ne 1) { throw 'Missing federation registry.' }
        $registry = $tables[0].Rows
    }
    else {
        $roster = @(Get-SquadRoster $root)
        $rawRoster = @(Get-SquadRoster $root -Raw)
    }
    $routingPath = Join-Path $root $(if ($federation) { 'meta-routing.md' } else { 'routing.md' })
    $routingTables = @(Read-SquadTables $routingPath | Where-Object { 'Parallel-Eligible' -in $_.Header })
    if ($routingTables.Count -ne 1) { throw 'Missing or ambiguous routing table.' }
    $routing = $routingTables[0].Rows
    $guardedUnitPayloads = @{}
    if ($sovereignActive) {
        $routing = @(Assert-SquadSovereignRouteContractAndGetEffectiveRouting -RoutingRows $routing -RosterRows $roster -ScriptRoot $PSScriptRoot)
        $guardedUnitPayloads = Invoke-SquadSovereignPrepass -RepoRoot $RepoRoot -SquadRoot $root -InputPath $InputPath `
            -Units $inputData.units -RawMeta $rawPlanMeta -RosterRows $roster -RoutingRows $routing -State $state -UnattendedRun:$unattendedRun
    }
    $agents = Get-SquadAgentIndex $RepoRoot
    $modeMatch = [regex]::Match($teamText, '(?m)^Model routing:[ \t]*`?(?<mode>off|ranked|economy|manual)`?[ \t]*\r?$')
    $recordedModelRouting = if ($modeMatch.Success) { $modeMatch.Groups['mode'].Value } else { 'off' }
    $modelRouting = if ($requestedModelRouting) { $requestedModelRouting } else { $recordedModelRouting }
    $routingModeChanged = $modelRouting -cne $recordedModelRouting
    if ($rejectedModels.Count -gt 0 -and $modelRouting -eq 'off') {
        throw 'rejectedModels requires active ranked, economy, or manual routing; off cannot replan a model.'
    }
    if ($federation -and $rejectedModels.Count -gt 0) {
        throw 'rejectedModels is member-local; replan the affected member role after a native model rejection.'
    }
    if ($manualModels.Count -gt 0 -and $modelRouting -ne 'manual') { throw 'manualModels requires Model routing: manual.' }
    if ($null -ne $economyConsent -and $modelRouting -ne 'economy') {
        throw 'economyConsent is allowed only for routing=economy.'
    }
    if ($modelRouting -eq 'economy' -and ($routingModeChanged -or $null -ne $economyConsent)) {
        if ($null -eq $economyConsent) { throw 'Switching into economy requires economyConsent.' }
        foreach ($key in @('user', 'tradeAccepted', 'neverWeakened')) {
            if (-not $economyConsent.Contains($key) -or $economyConsent[$key] -isnot [string] -or
                [string]::IsNullOrWhiteSpace($economyConsent[$key]) -or $economyConsent[$key] -match '[\r\n]') {
                throw "economyConsent.$key must be a nonempty single-line string."
            }
        }
        foreach ($key in $economyConsent.Keys) {
            if ($key -notin @('user', 'tradeAccepted', 'neverWeakened', 'timestamp')) { throw "Unsupported economyConsent field: $key" }
        }
        $consentTimestamp = if ($economyConsent.Contains('timestamp')) {
            [DateTimeOffset]::Parse([string]$economyConsent.timestamp, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
        }
        else { [DateTimeOffset]::UtcNow }
        $economyConsent = [ordered]@{
            user = [string]$economyConsent.user
            tradeAccepted = [string]$economyConsent.tradeAccepted
            neverWeakened = [string]$economyConsent.neverWeakened
            timestamp = $consentTimestamp.ToString('o')
        }
    }
    $roleClasses = if ($federation) { @{} } else { Get-SquadRoleClassMap }
    $preDepthFacts = [Collections.Generic.List[object]]::new()
    $allSelectedRoles = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($unit in $inputData.units) {
        if ($unit -isnot [Collections.IDictionary]) { throw 'Each unit must be an object.' }
        $roleId = ''
        $assignmentClass = 'implementation'
        if ($federation) {
            if (-not $unit.Contains('squad') -or $unit.Contains('role')) { throw 'A federation unit selects squad, not role.' }
        }
        else {
            if (-not $unit.Contains('role') -or $unit.Contains('squad')) { throw 'A squad unit selects role, not squad.' }
            $roleId = [string]$unit.role
            $assignmentClass = if ($roleClasses.ContainsKey($roleId)) { [string]$roleClasses[$roleId] } else { 'implementation' }
            $null = $allSelectedRoles.Add($roleId)
        }
        $readOnly = $unit.Contains('readOnly') -and $unit.readOnly -is [bool] -and $unit.readOnly
        $paths = @(
            if ($unit.Contains('writePaths') -and $unit.writePaths -is [array]) {
                foreach ($path in $unit.writePaths) { Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $path -AllowMissing }
            }
        )
        $preDepthFacts.Add([pscustomobject]@{
                Id = if ($unit.Contains('id')) { [string]$unit.id } else { '' }
                Role = $roleId
                Class = $assignmentClass
                Stage = Get-SquadDepthStageForUnit -Role $roleId -Class $assignmentClass
                ReadOnly = $readOnly
                WritePaths = $paths
                Tier = ''
            })
    }
    $depth = Get-SquadDepthPlan -RequestedDepth $requestedDepth -DepthSource $depthSource -StateMode ([string]$state.mode) `
        -Unattended:$unattendedRun -Federated:$federation -Council:$council -Units $preDepthFacts.ToArray() `
        -Evidence $depthEvidence -PlanFanOut:$planFanOut -ReasoningEfforts $reasoningEfforts -AsOf $asOf -RepoRoot $RepoRoot
    $invalidGate = @($depth.stages | Where-Object { $_.kind -ceq 'gate' -and $_.action -cne 'run' })
    if ($invalidGate.Count -gt 0) {
        throw "Depth plan attempted to change a gate: $(@($invalidGate | ForEach-Object stage) -join ', ')."
    }
    $preSkippedStages = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($row in @($depth.stages | Where-Object action -ceq 'skip')) { $null = $preSkippedStages.Add([string]$row.stage) }
    $preSkippedIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($fact in $preDepthFacts) {
        if ($preSkippedStages.Contains([string]$fact.Stage)) { $null = $preSkippedIds.Add([string]$fact.Id) }
    }
    $selectedRoles = @($preDepthFacts | Where-Object {
            $_.Role -and -not $preSkippedIds.Contains([string]$_.Id)
        } | ForEach-Object Role | Select-Object -Unique)
    $routeManualModels = [ordered]@{}
    foreach ($role in $manualModels.Keys) {
        if (-not $allSelectedRoles.Contains([string]$role)) { throw "manualModels names an unselected role: $role" }
        if ([string]$role -cin $selectedRoles) { $routeManualModels[$role] = $manualModels[$role] }
    }
    $routeReport = $null
    $routeByIdentity = @{}
    $routingChanges = [Collections.Generic.List[object]]::new()
    $routingChangeRoles = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $teamHash = if ($federation) { '' } else { (Get-FileHash -LiteralPath (Join-Path $root 'team.md') -Algorithm SHA256).Hash }
    if (-not $federation -and $modelRouting -ne 'off' -and $selectedRoles.Count -gt 0) {
        if ($availableModels.Count -eq 0 -and $rejectedModels.Count -eq 0) {
            if (-not $sessionModel) {
                throw 'Active model routing requires the host availableModels enum or the literal sessionModel.'
            }
            $sessionModelKey = ($sessionModel.Trim().ToLowerInvariant() -replace '\s*\((?:copilot|github|anthropic|openai)\)\s*$', '' -replace '[\s_]+', '-')
            if ($sessionModelKey -in @('', 'auto', 'unknown', 'fast', 'default', 'extended')) {
                throw "Active model routing requires the host availableModels enum. sessionModel '$sessionModel' is routing metadata, not an availability inventory; pass the task tool's advertised model enum, or a concrete priced session model only on a host that advertises no model list."
            }
        }
        $routeArguments = @{
            SquadRoot = $root
            AvailableModels = $availableModels
            RejectedModels = $rejectedModels
            SessionModel = $sessionModel
            Mode = $modelRouting
            Role = $selectedRoles
            AsOf = $asOf
            Format = 'json'
        }
        if ($routeManualModels.Count -gt 0) { $routeArguments.ManualModels = $routeManualModels }
        if ($unattendedRun) { $routeArguments.Unattended = $true }
        if ($null -ne $economyConsent) { $routeArguments.ConsentScope = 'all-roles' }
        $routeReport = & (Join-Path $PSScriptRoot 'Resolve-SquadModelRoute.ps1') @routeArguments | ConvertFrom-Json -AsHashtable -Depth 30
        if (-not $routeReport.Contains('availabilityResolved') -or -not [bool]$routeReport.availabilityResolved) {
            throw "Active model routing could not prove host availability ($($routeReport.availability)). Pass the host availableModels enum; do not substitute the catalog or sessionModel '$sessionModel'."
        }
        if ($null -ne $economyConsent) {
            $routeReport.warnings = @($routeReport.warnings | Where-Object { $_ -notlike 'economy consent*' -and $_ -notlike 'economy scope*' })
        }
        if ($modelRouting -eq 'economy' -and $null -eq $economyConsent -and
            ($routeReport.consent -ne 'recorded' -or $routeReport.economyScope -ne 'all-roles')) {
            throw 'Economy dispatch requires recorded Scope: all-roles consent. Record the wider trade first; no role is kept on Ranked as a compatibility fallback.'
        }
        foreach ($route in @($routeReport.roles)) {
            $routeKey = [string]$route.role + "`n" + [string]$route.memberName
            if ($routeByIdentity.ContainsKey($routeKey)) { throw "Model routing returned a duplicate roster identity for '$($route.role)'." }
            $routeByIdentity[$routeKey] = $route
        }
    }
    if (-not $MaxConcurrent) {
        $cap = 0
        $MaxConcurrent = if ([int]::TryParse($env:COPILOT_SUBAGENT_MAX_CONCURRENT, [ref]$cap) -and $cap -gt 0) { $cap } else { 4 }
    }
    if ($state.Contains('currentRun') -and $state.currentRun.Contains('costPreflight') -and
        $state.currentRun.costPreflight.decision -eq 'approved-over-ceiling') { $MaxConcurrent = 1 }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $nodes = [Collections.Generic.List[object]]::new()
    $depthFacts = [Collections.Generic.List[object]]::new()
    $allowedUnitKeys = @(
        'id', 'role', 'squad', 'pattern', 'owner', 'agent', 'selectionCue', 'skillMode', 'execution',
        'dependsOn', 'parallel', 'readOnly', 'writePaths', 'allowedOutputs', 'capability',
        'provider', 'connectionBindingId', 'operation', 'purpose', 'expectedConnectionSnapshotHash'
    )
    if ($sovereignActive) { $allowedUnitKeys += @('findingVerification', 'targetBinding', 'targetHints') }
    foreach ($unit in $inputData.units) {
        if ($unit -isnot [Collections.IDictionary]) { throw 'Each unit must be an object.' }
        foreach ($key in $unit.Keys) {
            if ($key -cnotin $allowedUnitKeys) { throw "Unsupported dispatch unit field: $key" }
        }
        if (-not $unit.Contains('id') -or $unit.id -isnot [string] -or $unit.id -cnotmatch '^[a-z0-9][a-z0-9-]*$' -or -not $seen.Add($unit.id)) {
            throw 'Each unit needs a unique lower-kebab-case id.'
        }
        foreach ($key in @('parallel', 'readOnly')) {
            if ($unit.Contains($key) -and $unit[$key] -isnot [bool]) { throw "$($unit.id).$key must be boolean." }
        }
        foreach ($key in @('dependsOn', 'writePaths', 'allowedOutputs')) {
            if ($unit.Contains($key) -and $unit[$key] -isnot [array]) { throw "$($unit.id).$key must be an array." }
        }
        $depends = @(if ($unit.Contains('dependsOn')) { $unit.dependsOn })
        if (@($depends | Where-Object { $_ -isnot [string] }).Count -or @($depends | Select-Object -Unique).Count -ne $depends.Count) { throw 'Dependencies must be distinct string IDs.' }
        $paths = @(
            if ($unit.Contains('writePaths')) {
                foreach ($path in $unit.writePaths) { Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $path -AllowMissing }
            }
        )
        $wantsParallel = $unit.Contains('parallel') -and $unit.parallel
        $readOnly = $unit.Contains('readOnly') -and $unit.readOnly
        if ($preSkippedIds.Contains([string]$unit.id)) { continue }
        $unitPurpose = if ($unit.Contains('purpose')) {
            ([string]$unit.purpose).Trim().ToLowerInvariant()
        }
        else {
            ''
        }
        if ([string]::IsNullOrWhiteSpace($unitPurpose) -and
            (($unit.Contains('provider') -and -not [string]::IsNullOrWhiteSpace([string]$unit.provider)) -or
                ($unit.Contains('capability') -and -not [string]::IsNullOrWhiteSpace([string]$unit.capability)) -or
                ($unit.Contains('role') -and [string]$unit.role -cin @('backlog-executor', 'deployer', 'asbuilt-author', 'azure-diagnose')))) {
            $unitPurpose = 'work'
        }
        $endpoint = [ordered]@{}
        if ($federation) {
            if (-not $unit.Contains('squad') -or $unit.Contains('role')) { throw 'A federation unit selects squad, not role.' }
            if ($unit.Contains('skillMode')) { throw "$($unit.id).skillMode is member-local; set it in the member dispatch." }
            $rows = @($registry | Where-Object { $_['Sub-squad'] -ceq $unit.squad })
            if ($rows.Count -ne 1) { throw "Unknown or ambiguous sub-squad: $($unit.squad)" }
            $name = $unit.squad
            if ($name -cnotmatch '^[a-z0-9][a-z0-9-]*$' -or $rows[0].Kind -ne 'in-repo' -or
                ($rows[0].Location -replace '\\', '/').TrimEnd('/') -cne "members/$name") { throw 'Unsupported federation location.' }
            $memberRoot = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $root 'members' $name)
            foreach ($file in @('team.md', 'routing.md', 'state.json')) {
                if (-not (Test-Path -LiteralPath (Join-Path $memberRoot $file) -PathType Leaf)) { throw "Sub-squad '$name' is not built." }
            }
            $matchingRoutes = @($routing | Where-Object { $_['Sub-squad'] -ceq $name })
            $eligible = @($matchingRoutes | Where-Object { $_['Parallel-Eligible'] -eq 'yes' }).Count -gt 0
            $endpoint = [ordered]@{ squad = $name; squadRoot = $memberRoot; protocol = 'scoped-single-squad'; inputsReadOnly = $true; requestedModelRouting = $requestedModelRouting }
            if ($depthQuick) {
                $endpoint['requestedDepth'] = 'quick'
                $endpoint['depthSource'] = 'federation'
            }
            $assignmentClass = 'implementation'
            $tier = ''
            $routeKey = ''
            $nodeRoutingChange = $null
        }
        else {
            if (-not $unit.Contains('role') -or $unit.Contains('squad')) { throw 'A squad unit selects role, not squad.' }
            $owner = if ($unit.Contains('owner')) { [string]$unit.owner } else { '' }
            $execution = if ($unit.Contains('execution')) { [string]$unit.execution } else { '' }
            $matchingRoutes = @($routing | Where-Object { $unit.role -cin @($_['Role(s)'] -split ',\s*' | ForEach-Object { $_ -replace ' \(optional\)$', '' }) })
            if ($unit.Contains('pattern')) {
                $patternToMatch = [string]$unit.pattern
                $matchingRoutes = @($matchingRoutes | Where-Object {
                        $_['Pattern / Keyword'] -ceq $patternToMatch -or
                        ($sovereignActive -and $unit.role -ceq 'researcher' -and $patternToMatch -ceq 'research, investigate, explore, find out' -and $_['Pattern / Keyword'] -ceq 'research, investigate, explore, find out, confirm claim, fact-check')
                    })
                if ($matchingRoutes.Count -ne 1) { throw 'The selected routing pattern does not uniquely map to this role.' }
            }
            $eligible = $council -or @($matchingRoutes | Where-Object { $_['Parallel-Eligible'] -eq 'yes' }).Count -gt 0
            $selectionConnectionBinding = if ($unit.Contains('connectionBindingId')) {
                ([string]$unit.connectionBindingId).Trim()
            }
            else {
                ''
            }
            if ([string]::IsNullOrWhiteSpace($selectionConnectionBinding) -and $null -ne $requestedConnectionBinding) {
                if ($requestedConnectionBinding -is [string]) {
                    $selectionConnectionBinding = ([string]$requestedConnectionBinding).Trim()
                }
                elseif ($requestedConnectionBinding -is [Collections.IDictionary]) {
                    if ($requestedConnectionBinding.Contains($unit.id)) {
                        $selectionConnectionBinding = ([string]$requestedConnectionBinding[$unit.id]).Trim()
                    }
                    elseif ($requestedConnectionBinding.Contains([string]$unit.role)) {
                        $selectionConnectionBinding = ([string]$requestedConnectionBinding[[string]$unit.role]).Trim()
                    }
                }
            }
            $selectionOperation = if ($unit.Contains('operation') -and -not [string]::IsNullOrWhiteSpace([string]$unit.operation)) {
                ([string]$unit.operation).Trim().ToLowerInvariant()
            }
            elseif ($unitPurpose -ceq 'approval') {
                'approve'
            }
            elseif ($unitPurpose -ceq 'notify') {
                'notify'
            }
            else {
                'read'
            }
            if ($selectionOperation -notin @('read', 'write', 'approve', 'notify', 'diagnose')) {
                throw "Unsupported connection operation '$selectionOperation' for unit '$($unit.id)'."
            }
            $selection = Resolve-SquadConnectorExecution -TeamPath (Join-Path $root 'team.md') -Role $unit.role -Owner $owner -Execution $execution `
                -Unattended:($state.mode -ne 'interactive') -CouncilDispatch:$council -ParallelEligible:$eligible `
                -AllowedOutputs @(if ($unit.Contains('allowedOutputs')) { $unit.allowedOutputs }) `
                -AdmissionApproved:($inputData.Contains('admissionApproved') -and $inputData.admissionApproved) `
                -ConnectionBinding $selectionConnectionBinding -SessionId $sessionId `
                -Provider $(if ($unit.Contains('provider')) { ([string]$unit.provider).Trim() } else { '' }) `
                -Purpose $unitPurpose `
                -Operation $selectionOperation `
                -OverrideSource $(if ($state.mode -ne 'interactive' -and $connectionOverrideSource -cne 'workflow' -and $selectionConnectionBinding) { 'unattended-data' } else { $connectionOverrideSource })
            $nodeConnectionSelectionError = $null
            if ($selection.Status -ne 'ok') {
                if ($selection.Status -eq 'error' -and [string]$selection.Reason -match '^(connection-|pending-connection-binding-298$)') {
                    $nodeConnectionSelectionError = $selection
                    $fallbackRows = @($roster | Where-Object { $_.Role -ceq $unit.role -and (-not $owner -or $_['Member Name'] -ceq $owner) })
                    if ($fallbackRows.Count -eq 0) {
                        throw "Endpoint resolution $($selection.Status): $($selection.Reason). Follow references/connector-role-modes.md; do not substitute."
                    }
                    $fallbackRow = $fallbackRows[0]
                    $fallbackChoice = if ($execution) { $execution } elseif ($selection.PSObject.Properties['BindingId'] -and $selection.BindingId) { "connector:$($selection.BindingId)" } else { 'original' }
                    $selection = [pscustomobject]@{
                        Status              = 'ok'
                        Reason              = [string]$selection.Reason
                        Choice              = $fallbackChoice
                        Role                = [string]$unit.role
                        MemberName          = [string]$fallbackRow['Member Name']
                        RosterMemberName    = [string]$fallbackRow['Member Name']
                        Agent               = [string]$fallbackRow['Agent Name (Primary)']
                        BindingId           = if ($selection.PSObject.Properties['BindingId']) { [string]$selection.BindingId } else { '' }
                        ConnectorId         = if ($selection.PSObject.Properties['ConnectorId']) { [string]$selection.ConnectorId } else { '' }
                        ConnectorMemberName = if ($selection.PSObject.Properties['MemberName'] -and $selection.MemberName) { [string]$selection.MemberName } else { [string]$fallbackRow['Member Name'] }
                    }
                }
                else {
                    throw "Endpoint resolution $($selection.Status): $($selection.Reason). Follow references/connector-role-modes.md; do not substitute."
                }
            }
            # Replacement changes the dispatch identity, not the Members row that owns the model.
            $connectorDispatch = $selection.Choice -clike 'connector:*'
            $rosterMemberName = if ($connectorDispatch) { [string]$selection.RosterMemberName } else { [string]$selection.MemberName }
            $rows = @($roster | Where-Object { $_.Role -ceq $unit.role -and (-not $owner -or $_['Member Name'] -ceq $owner) })
            $selectedRows = @($rows | Where-Object {
                    [string]$_['Member Name'] -ceq $rosterMemberName -and
                    ($connectorDispatch -or $_['Agent Name (Primary)'] -ceq $selection.Agent)
                })
            if ($selectedRows.Count -eq 1) { $row = $selectedRows[0] }
            elseif (-not $connectorDispatch -and $rows.Count -eq 1) { $row = $rows[0] }
            else { throw 'Selected roster member is ambiguous; supply owner.' }
            $agent = $selection.Agent
            $requestedRaw = if ($unit.Contains('agent')) { [string]$unit.agent } else { '' }
            $requested = if ($requestedRaw) { (Resolve-SquadAgentName -Name $requestedRaw -Role ([string]$unit.role)).Name } else { '' }
            if ($requested -and $requested -cne $agent) {
                $alternates = @($row['Alternate Agents'] -split ',\s*')
                if ($selection.Choice -ne 'original' -or $requested -cnotin $alternates -or
                    -not $unit.Contains('selectionCue') -or [string]::IsNullOrWhiteSpace($unit.selectionCue) -or
                    $row['Selection Cue'].IndexOf($unit.selectionCue, [StringComparison]::OrdinalIgnoreCase) -lt 0) { throw 'An Alternate requires its actual roster Selection Cue; connector endpoints cannot be substituted.' }
                $agent = $requested
            }
            $skillMode = ''
            if ($agent -cne 'Squad Connector') {
                $rawRow = @($rawRoster | Where-Object { $_.Role -ceq $unit.role -and [string]$_['Member Name'] -ceq $rosterMemberName }) | Select-Object -First 1
                $skillMode = Resolve-SquadSkillMode -Agent $agent -Role ([string]$unit.role) -RequestedAgent $requestedRaw -Council:$council `
                    -Explicit $(if ($unit.Contains('skillMode')) { [string]$unit.skillMode } else { '' }) `
                    -PrimaryAgent $(if ($rawRow) { [string]$rawRow['Agent Name (Primary)'] } else { '' })
            }
            $selectedAgents = @($agent)
            if ($selection.Choice -eq 'both') { $selectedAgents += 'Squad Connector' }
            foreach ($name in $selectedAgents) {
                $installed = $agents.ContainsKey($name)
                if ($installed -and $agents[$name].dispatchable) { continue }
                $detail = "Selected agent '$name' is not installed and dispatchable."
                if (-not $installed) {
                    $install = Get-SquadRegisteredAgentInstallCommand -AgentName $name
                    if ($install) { $detail = "$detail Install or Entry: $install" }
                }
                throw $detail
            }
            $nativeTypes = [ordered]@{}
            if ($inputData.Contains('agentTypes')) {
                foreach ($name in $selectedAgents) {
                    $stem = [IO.Path]::GetFileName($agents[$name].path) -replace '\.agent\.md$', ''
                    $available = @($agentTypes | Where-Object {
                            $_ -notin @('task', 'explore', 'general-purpose', 'research', 'rubber-duck', 'code-review', 'security-review') -and
                            ($_ -ceq $name -or ($_ -split ':')[-1] -ceq $stem)
                        } | Select-Object -Unique)
                    if ($available.Count -ne 1) { throw "No unique host-advertised native type for '$name'; enable or disambiguate it before dispatch." }
                    $nativeTypes[$name] = $available[0]
                }
            }
            $tiers = @($matchingRoutes | ForEach-Object { $_['Autonomy Tier'] })
            $tier = if ('escalate' -in $tiers -or -not $tiers.Count) { 'escalate' } elseif ($council -or 'confirm' -in $tiers) { 'confirm' } else { 'auto' }
            $persistedModel = if ($modelRouting -ne 'off' -and $row.ContainsKey('Model')) { [string]$row.Model } else { '' }
            if ($persistedModel -in @('-', [string][char]0x2014)) { $persistedModel = '' }
            $routeKey = [string]$unit.role + "`n" + $rosterMemberName
            $route = if ($routeByIdentity.ContainsKey($routeKey)) { $routeByIdentity[$routeKey] } else { $null }
            $assignmentClass = if ($null -ne $route) { [string]$route.class }
            elseif ($roleClasses.ContainsKey([string]$unit.role)) { [string]$roleClasses[[string]$unit.role] }
            else { 'implementation' }
            $model = ''
            $routeRationale = ''
            $cellStatus = ''
            $nodeRoutingChange = $null
            if ($modelRouting -ne 'off' -and $unit.role -ne 'scribe') {
                if ($null -eq $route) { throw "No model route was returned for role '$($unit.role)'." }
                $model = [string]$route.resolved
                $cellStatus = [string]$route.cellStatus
                $routeRationale = [string]$route.rationale
                if (-not $model) {
                    $candidates = @($route.candidates | ForEach-Object { $_.id }) -join ', '
                    throw "Role '$($unit.role)' has no admissible $modelRouting model. Cell status: $cellStatus. Candidates: $candidates"
                }
                # The writer clears unassigned cells on entry to Manual, even if a prior automatic pick matches.
                $manualAssignment = $routingModeChanged -and $modelRouting -ceq 'manual' -and $routeManualModels.Contains($unit.role)
                if ($persistedModel -cne $model -or $manualAssignment) {
                    $nodeRoutingChange = [ordered]@{
                        role = [string]$unit.role
                        memberName = $rosterMemberName
                        from = $persistedModel
                        to = $model
                        rationale = $routeRationale
                    }
                }
            }
            $pin = [string]$agents[$agent].model
            $pricingModel = if ($model) { $model } elseif ($pin) { $pin } else { $sessionModel }
            $endpoint = [ordered]@{
                role = $unit.role; memberName = $selection.MemberName; agent = $agent
                rosterMemberName = $rosterMemberName
                execution = $selection.Choice; connectorSelection = $selection
                connectionSelectionError = $nodeConnectionSelectionError
                squadRoot = $root; deliverableRoot = $row['Deliverable Root']
                model = $model; persistedModel = $persistedModel; pricingModel = $pricingModel
                modelRouting = $modelRouting; modelCellStatus = $cellStatus
                modelRationale = $routeRationale; assignmentClass = $assignmentClass
                autonomyTier = $tier
                nativeAgentTypes = $nativeTypes
            }
            if ($skillMode) { $endpoint['skillMode'] = $skillMode }
        }
        $roleId = if ($federation) { '' } else { [string]$unit.role }
        $depthStage = Get-SquadDepthStageForUnit -Role $roleId -Class $assignmentClass
        $depthFacts.Add([pscustomobject]@{
                Id = $unit.id; Role = $roleId; Class = $assignmentClass; Stage = $depthStage
                ReadOnly = $readOnly; WritePaths = $paths; Tier = $tier
            })
        $unitConnectionRequest = [ordered]@{
            capability                     = $(if ($unit.Contains('capability')) { ([string]$unit.capability).Trim() } else { '' })
            provider                       = $(if ($unit.Contains('provider')) { ([string]$unit.provider).Trim() } else { '' })
            connectionBindingId            = $(if ($unit.Contains('connectionBindingId')) { ([string]$unit.connectionBindingId).Trim() } else { '' })
            operation                      = $(if ($unit.Contains('operation')) { ([string]$unit.operation).Trim().ToLowerInvariant() } else { '' })
            purpose                        = $unitPurpose
            expectedConnectionSnapshotHash = $(if ($unit.Contains('expectedConnectionSnapshotHash')) { ([string]$unit.expectedConnectionSnapshotHash).Trim() } else { '' })
        }
        $nodes.Add([pscustomobject]@{
                id = $unit.id; dependsOn = $depends; wantsParallel = $wantsParallel
                routeParallelEligible = $eligible; readOnly = $readOnly; tier = $tier
                depthStage = $depthStage; writePaths = $paths; endpoint = $endpoint
                routeKey = $routeKey; routingChange = $nodeRoutingChange
                connectionRequest = $unitConnectionRequest
            })
    }
    foreach ($node in $nodes) {
        foreach ($dependency in $node.dependsOn) {
            if (-not $seen.Contains($dependency) -or $dependency -ceq $node.id) { throw "Invalid dependency '$dependency' for '$($node.id)'." }
        }
    }

    $skippedNodes = @($preDepthFacts | Where-Object { $preSkippedIds.Contains([string]$_.Id) })
    $activeNodes = @($nodes)
    $activeIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($node in $activeNodes) { $null = $activeIds.Add([string]$node.id) }
    foreach ($node in $activeNodes) {
        $node.dependsOn = @($node.dependsOn | Where-Object { $activeIds.Contains([string]$_) })
    }
    $depth['skippedUnits'] = @($skippedNodes | ForEach-Object {
            [ordered]@{ id = $_.Id; stage = $_.Stage; reason = 'depth plan action is skip' }
        })
    $depth['graph'] = [ordered]@{
        supplied = $inputData.units.Count
        dispatched = $activeNodes.Count
        skipped = $skippedNodes.Count
    }
    $depthParallel = $depth.effective -ceq 'quick' -and [bool]$depth.parallelism.enabled
    foreach ($node in $activeNodes) {
        $quickParallelForNode = $depthParallel -and $node.depthStage -ceq 'implement'
        $parallel = $node.wantsParallel -and ($node.routeParallelEligible -or $quickParallelForNode) -and
            ($node.readOnly -or $node.writePaths.Count -gt 0) -and ($federation -or $node.tier -ne 'escalate')
        $reason = if (-not $node.wantsParallel) { 'sequential-request' }
        elseif (-not $node.routeParallelEligible -and -not $quickParallelForNode) { 'routing-and-depth-not-parallel-eligible' }
        elseif (-not $federation -and $node.tier -eq 'escalate') { 'escalation-cannot-batch' }
        elseif (-not $node.readOnly -and -not $node.writePaths.Count) { 'write-independence-unproven' }
        elseif (-not $node.routeParallelEligible) { "depth-quick-$($depth.parallelism.basis)" }
        else { 'explicit-independent-work' }
        $node | Add-Member -NotePropertyName parallel -NotePropertyValue $parallel
        $node | Add-Member -NotePropertyName parallelReason -NotePropertyValue $reason
        if ($null -ne $node.routingChange -and $routingChangeRoles.Add([string]$node.routeKey)) {
            $routingChanges.Add($node.routingChange)
        }
    }
    $nodes = @($activeNodes)

    if ($depth.effective -ceq 'quick' -and -not $federation) {
        $bounded = $depth.route -ceq 'bounded'
        foreach ($node in $nodes) {
            $endpoint = $node.endpoint
            $clause = Get-SquadDepthClause -Class ([string]$endpoint['assignmentClass']) -Bounded:$bounded
            $endpoint['depth'] = $(if ($clause) { 'quick' } else { 'standard' })
            $endpoint['depthClause'] = $clause
            if ($clause -and $depth.reasoningEffort.applied -and [string]$endpoint['role'] -cin @($depth.reasoningEffort.roles)) {
                $endpoint['reasoningEffort'] = 'low'
            }
            $markers = @(if ($bounded -and $clause) { 'Route: bounded' }; if ($clause) { 'Depth: quick' })
            if ($markers.Count -gt 0 -and $endpoint['modelRationale']) {
                $endpoint['modelRationale'] = ($markers -join '; ') + '; ' + $endpoint['modelRationale']
            }
        }
    }

    $completed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $waves = [Collections.Generic.List[object]]::new()
    while ($completed.Count -lt $nodes.Count) {
        $ready = @($nodes | Where-Object { -not $completed.Contains($_.id) -and @($_.dependsOn | Where-Object { -not $completed.Contains($_) }).Count -eq 0 })
        if (-not $ready.Count) { throw 'Dispatch dependencies contain a cycle.' }
        $batch = if (-not $ready[0].parallel) { @($ready[0]) } else { @($ready | Where-Object parallel | Select-Object -First $MaxConcurrent) }
        for ($i = 0; $i -lt $batch.Count; $i++) {
            for ($j = $i + 1; $j -lt $batch.Count; $j++) {
                foreach ($left in $batch[$i].writePaths) {
                    foreach ($right in $batch[$j].writePaths) {
                        $relative = [IO.Path]::GetRelativePath($left, $right)
                        $reverse = [IO.Path]::GetRelativePath($right, $left)
                        if (($relative -eq '.' -or $relative -notmatch '^\.\.(?:[\\/]|$)') -or
                            ($reverse -eq '.' -or $reverse -notmatch '^\.\.(?:[\\/]|$)')) { throw "Parallel write sets overlap: $($batch[$i].id), $($batch[$j].id)." }
                    }
                }
            }
        }
        $waves.Add([ordered]@{ order = $waves.Count + 1; units = @($batch | ForEach-Object id); barrier = 'artifact-before-handoff; verified-ordinary-handoff-before-dependent-dispatch; cold-exit-2-follows-pipelining-contract; history-consumption-state-before-completion' })
        foreach ($node in $batch) { $null = $completed.Add($node.id) }
    }

    if ($depth.effective -ceq 'quick' -and -not $federation) {
        $batches = [Collections.Generic.List[object]]::new()
        foreach ($wave in $waves) {
            $members = @($wave.units)
            if ($members.Count -lt 2 -or -not @($nodes | Where-Object {
                        $_.id -cin $members -and $_.parallelReason -like 'depth-quick-*'
                    }).Count) { continue }
            $confirmation = @(foreach ($id in $members) {
                    $fact = @($depthFacts | Where-Object { $_.Id -ceq $id })[0]
                    $writes = @($fact.WritePaths | ForEach-Object { [IO.Path]::GetRelativePath($RepoRoot, $_) -replace '\\', '/' })
                    "$id ($($fact.Role), tier $($fact.Tier)): " + $(if ($writes.Count) { "writes $($writes -join ', ')" } else { 'read-only' })
                })
            $batches.Add([ordered]@{ wave = $wave.order; confirmation = $confirmation })
        }
        $depth.parallelism['batches'] = $batches.ToArray()
    }

    $routingRefresh = [ordered]@{
        required = $routingModeChanged -or $routingChanges.Count -gt 0 -or $null -ne $economyConsent
        recordedMode = $recordedModelRouting
        mode = $modelRouting
        expectedTeamHash = $teamHash
        changes = $routingChanges.ToArray()
        economyConsent = $economyConsent
    }

    $connectionBlockers = [Collections.Generic.List[object]]::new()
    $connectionWarnings = [Collections.Generic.List[string]]::new()
    if (-not $federation) {
        $unattendedPlanRun = ($state.Contains('trigger') -and $state['trigger'] -is [Collections.IDictionary]) -or ([string]$state.mode -ne 'interactive')

        function Resolve-PlanUnitConnectionLegLocal {
            param(
                [Parameter(Mandatory)]$Node,
                [Parameter(Mandatory)][string]$LegRole,
                [AllowEmptyString()][string]$LegMemberName = '',
                [AllowEmptyString()][string]$LegConnectorId = '',
                [Parameter(Mandatory)][string]$LegLabel
            )
            $req = $Node.connectionRequest
            $unitBindingOverride = $req.connectionBindingId
            if ([string]::IsNullOrWhiteSpace($unitBindingOverride) -and $null -ne $requestedConnectionBinding) {
                if ($requestedConnectionBinding -is [string]) {
                    $unitBindingOverride = ([string]$requestedConnectionBinding).Trim()
                }
                elseif ($requestedConnectionBinding -is [Collections.IDictionary]) {
                    if ($requestedConnectionBinding.Contains($Node.id)) { $unitBindingOverride = ([string]$requestedConnectionBinding[$Node.id]).Trim() }
                    elseif ($requestedConnectionBinding.Contains($LegRole)) { $unitBindingOverride = ([string]$requestedConnectionBinding[$LegRole]).Trim() }
                }
            }
            $expectedHash = $req.expectedConnectionSnapshotHash
            if ([string]::IsNullOrWhiteSpace($expectedHash) -and $null -ne $expectedConnectionSnapshotHashes) {
                if ($expectedConnectionSnapshotHashes.Contains($Node.id)) { $expectedHash = ([string]$expectedConnectionSnapshotHashes[$Node.id]).Trim() }
                elseif ($expectedConnectionSnapshotHashes.Contains($LegRole)) { $expectedHash = ([string]$expectedConnectionSnapshotHashes[$LegRole]).Trim() }
            }
            $selectionSnapshot = $null
            if (-not [string]::IsNullOrWhiteSpace($LegConnectorId) -and
                $Node.endpoint.Contains('connectorSelection') -and
                $null -ne $Node.endpoint.connectorSelection -and
                $Node.endpoint.connectorSelection.PSObject.Properties['ConnectionSnapshot']) {
                $selectionSnapshot = $Node.endpoint.connectorSelection.ConnectionSnapshot
            }
            $explicitlyRequested = (-not [string]::IsNullOrWhiteSpace($req.capability)) -or
                (-not [string]::IsNullOrWhiteSpace($req.provider)) -or
                (-not [string]::IsNullOrWhiteSpace($unitBindingOverride)) -or
                (-not [string]::IsNullOrWhiteSpace($expectedHash)) -or
                ($null -ne $selectionSnapshot)
            $isExternalRoleOrConnector = $LegRole -cin @('backlog-executor', 'deployer', 'asbuilt-author', 'azure-diagnose') -or
                ($null -ne $selectionSnapshot)
            $effectiveOp = if (-not [string]::IsNullOrWhiteSpace($req.operation)) {
                $req.operation
            }
            elseif ($req.capability -match '-(?:write|deploy)$') { 'write' }
            elseif ($req.capability -match '-notify$' -or $req.purpose -ceq 'notify') { 'notify' }
            elseif ($req.purpose -ceq 'approval') { 'approve' }
            else { 'read' }
            $requiresConnectionAdmission = $isExternalRoleOrConnector -or $effectiveOp -in @('write', 'approve', 'notify')
            if (-not $explicitlyRequested -and -not $requiresConnectionAdmission) {
                return $null
            }

            $effectiveOverrideSource = if ($unattendedPlanRun -and $connectionOverrideSource -cne 'workflow' -and -not [string]::IsNullOrWhiteSpace($unitBindingOverride)) {
                'unattended-data'
            }
            else {
                $connectionOverrideSource
            }

            $probedTargetContext = $null
            if ($null -ne $activeTargetContext) {
                $probedTargetContext = @{}
                $nestedTarget = if ($activeTargetContext.Contains('target') -and $activeTargetContext['target'] -is [Collections.IDictionary]) {
                    $activeTargetContext['target']
                }
                else {
                    $null
                }
                if ($null -ne $nestedTarget) {
                    foreach ($k in $nestedTarget.Keys) { $probedTargetContext[[string]$k] = $nestedTarget[$k] }
                }
                else {
                    foreach ($k in $activeTargetContext.Keys) {
                        if ([string]$k -notin @('provider', 'adapterVersion', 'verified', 'proofSource')) {
                            $probedTargetContext[[string]$k] = $activeTargetContext[$k]
                        }
                    }
                }
                foreach ($k in @('authRef', 'authRefDigest')) {
                    if ($activeTargetContext.Contains($k)) { $probedTargetContext[$k] = $activeTargetContext[$k] }
                }
            }
            $legacyStatus = 'none'
            $legacyTargetHash = $null
            $legacyAuthRef = ''
            $proofProvider = ''
            if ($ambientProviderTargets.Count -gt 1) {
                $legacyStatus = 'ambiguous'
            }
            elseif ($ambientProviderTargets.Count -eq 1) {
                $candidate = $ambientProviderTargets[0]
                $candidateTarget = if ($candidate -is [Collections.IDictionary] -and $candidate.Contains('target') -and $candidate['target'] -is [Collections.IDictionary]) {
                    $candidate['target']
                }
                else {
                    $candidate
                }
                $proofProvider = if ($null -ne $activeTargetContext -and $activeTargetContext.Contains('provider')) {
                    ([string]$activeTargetContext['provider']).Trim().ToLowerInvariant()
                }
                elseif (-not [string]::IsNullOrWhiteSpace([string]$req.provider)) {
                    ([string]$req.provider).Trim().ToLowerInvariant()
                }
                else {
                    ''
                }
                $legacyProof = if (-not [string]::IsNullOrWhiteSpace($proofProvider) -and $null -ne $activeTargetContext) {
                    Test-SquadProviderLegacyTargetProof `
                        -Provider $proofProvider `
                        -CandidateTarget $candidateTarget `
                        -ProbedTarget $activeTargetContext `
                        -Operation $(if ($effectiveOp -eq 'diagnose') { 'diagnose' } else { 'read' })
                }
                else {
                    $null
                }
                if ($null -ne $legacyProof -and $legacyProof.verified) {
                    $legacyStatus = 'single-verified'
                    $legacyTargetHash = @{}
                    foreach ($k in $legacyProof.target.Keys) { $legacyTargetHash[[string]$k] = $legacyProof.target[$k] }
                    $legacyAuthRef = [string]$legacyProof.authRef
                }
                else {
                    $legacyStatus = 'unverifiable'
                }
            }

            $resolvedLeg = $null
            if ($null -ne $selectionSnapshot) {
                if ($unitBindingOverride -and
                    [string]$selectionSnapshot.bindingId -cne $unitBindingOverride) {
                    return [ordered]@{
                        status      = 'blocked'
                        leg         = $LegLabel
                        reasonCode  = 'connection-identity-drift'
                        remediation = "Connector planning resolved '$($selectionSnapshot.bindingId)' instead of admitted binding '$unitBindingOverride'."
                    }
                }
                $resolvedLeg = [pscustomobject]@{
                    status      = 'resolved'
                    reasonCode  = 'ok'
                    warningCode = $null
                    snapshot    = $selectionSnapshot
                    errors      = @()
                }
            }
            else {
                $resolvedLeg = Resolve-SquadConnectionBindingInternal `
                    -RepoRoot $RepoRoot `
                    -SquadRoot $root `
                    -MemberName $LegMemberName `
                    -Role $LegRole `
                    -ConnectorId $LegConnectorId `
                    -Provider $(if ([string]::IsNullOrWhiteSpace([string]$req.provider) -and -not [string]::IsNullOrWhiteSpace($proofProvider)) { $proofProvider } else { $req.provider }) `
                    -Capability $req.capability `
                    -Operation $effectiveOp `
                    -Purpose $req.purpose `
                    -RequestedConnectionBinding $unitBindingOverride `
                    -OverrideSource $effectiveOverrideSource `
                    -SessionId $sessionId `
                    -LegacyTargetStatus $legacyStatus `
                    -LegacyTarget $legacyTargetHash `
                    -LegacyAuthRef $legacyAuthRef
            }

            if ($resolvedLeg.status -ceq 'blocked') {
                if ($resolvedLeg.reasonCode -cin @('connection-binding-not-found', 'connection-binding-missing') -and -not $explicitlyRequested -and -not $requiresConnectionAdmission) {
                    return $null
                }
                return [ordered]@{
                    status      = 'blocked'
                    leg         = $LegLabel
                    reasonCode  = [string]$resolvedLeg.reasonCode
                    remediation = (@($resolvedLeg.errors) -join ' ')
                }
            }
            $snap = $resolvedLeg.snapshot
            if ($null -eq $snap) { return $null }
            if ($sovereignActive -and $LegRole -ceq 'azure-diagnose' -and
                $guardedUnitPayloads.ContainsKey([string]$Node.id)) {
                $guardedEntry = $guardedUnitPayloads[[string]$Node.id]
                if ($guardedEntry.Kind -ceq 'targetBinding') {
                    $sovereignBinding = $guardedEntry.Value
                    $connectionTarget = $snap.target
                    if ([string]$snap.provider -cne 'azure' -or
                        $connectionTarget -isnot [Collections.IDictionary]) {
                        Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                    }
                    $connectionTenant = if ($connectionTarget.Contains('tenantId')) { [string]$connectionTarget['tenantId'] } else { '' }
                    $connectionSubscription = if ($connectionTarget.Contains('subscriptionId')) { [string]$connectionTarget['subscriptionId'] } else { '' }
                    $connectionResourceGroup = if ($connectionTarget.Contains('resourceGroup')) { [string]$connectionTarget['resourceGroup'] } else { '' }
                    $connectionEnvironment = if ($connectionTarget.Contains('environment')) { [string]$connectionTarget['environment'] } else { '' }
                    $scopeResourceGroupMatch = [regex]::Match(
                        [string]$sovereignBinding.resourceScope,
                        '^/subscriptions/[^/]+/resourceGroups/(?<resourceGroup>[^/]+)(?:/|$)',
                        [Text.RegularExpressions.RegexOptions]::IgnoreCase
                    )
                    $scopeResourceGroup = if ($scopeResourceGroupMatch.Success) {
                        $scopeResourceGroupMatch.Groups['resourceGroup'].Value
                    }
                    else {
                        ''
                    }
                    if ($connectionTenant -ine [string]$sovereignBinding.tenant -or
                        $connectionSubscription -ine [string]$sovereignBinding.subscription -or
                        $connectionEnvironment -cne [string]$sovereignBinding.cloud -or
                        $connectionResourceGroup -cne $scopeResourceGroup) {
                        Stop-SquadSovereignPlan 'SOVEREIGN_TARGET_BINDING_MISMATCH'
                    }
                }
            }

            $hostIsoProcess = $false
            $hostIsoAuth = $false
            if ($hostIsolationCapabilities -is [Collections.IDictionary]) {
                if ($hostIsolationCapabilities.Contains('perNamespaceProcessLaunch') -and $hostIsolationCapabilities['perNamespaceProcessLaunch'] -is [bool]) { $hostIsoProcess = [bool]$hostIsolationCapabilities['perNamespaceProcessLaunch'] }
                elseif ($hostIsolationCapabilities.Contains('isolatedProcess') -and $hostIsolationCapabilities['isolatedProcess'] -is [bool]) { $hostIsoProcess = [bool]$hostIsolationCapabilities['isolatedProcess'] }
                if ($hostIsolationCapabilities.Contains('isolatedAuthRefResolution') -and $hostIsolationCapabilities['isolatedAuthRefResolution'] -is [bool]) { $hostIsoAuth = [bool]$hostIsolationCapabilities['isolatedAuthRefResolution'] }
                elseif ($hostIsolationCapabilities.Contains('isolatedAuth') -and $hostIsolationCapabilities['isolatedAuth'] -is [bool]) { $hostIsoAuth = [bool]$hostIsolationCapabilities['isolatedAuth'] }
            }
            $isoCheck = Assert-SquadConnectionIsolationCapability -Snapshot $snap -Operation $effectiveOp -HostSupportsIsolatedProcess:$hostIsoProcess -HostSupportsIsolatedAuth:$hostIsoAuth
            if ($isoCheck.status -ceq 'blocked') {
                return [ordered]@{
                    status      = 'blocked'
                    leg         = $LegLabel
                    reasonCode  = [string]$isoCheck.reasonCode
                    remediation = (@($isoCheck.errors) -join ' ')
                }
            }
            if ($null -ne $probedTargetContext -and $probedTargetContext.Count -gt 0) {
                $targetCheck = Test-SquadProviderTargetContext -Snapshot $snap -ProbedTarget $probedTargetContext
                if ($targetCheck.status -ceq 'blocked') {
                    return [ordered]@{
                        status      = 'blocked'
                        leg         = $LegLabel
                        reasonCode  = [string]$targetCheck.reasonCode
                        remediation = (@($targetCheck.errors) -join ' ')
                    }
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($expectedHash) -and [string]$snap.snapshotHash -cne $expectedHash) {
                return [ordered]@{
                    status      = 'blocked'
                    leg         = $LegLabel
                    reasonCode  = 'connection-identity-drift'
                    remediation = "Connection snapshotHash '$($snap.snapshotHash)' drifted from expected '$expectedHash' across routing/fallback retry."
                }
            }
            $digest = Get-SquadConnectionSha256 -Text "$($snap.snapshotHash)|$LegRole|$LegMemberName|$LegConnectorId|$($req.capability)"
            if (-not [string]::IsNullOrWhiteSpace([string]$resolvedLeg.warningCode)) {
                $connectionWarnings.Add([string]$resolvedLeg.warningCode)
            }
            return [ordered]@{
                status                 = 'resolved'
                leg                    = $LegLabel
                connectionSnapshot     = $snap
                dispatchIdentityDigest = $digest
                expectedSnapshotHash   = $expectedHash
            }
        }

        foreach ($node in $nodes) {
            $ep = $node.endpoint
            $sel = $ep.connectorSelection
            $selErr = if ($ep.Contains('connectionSelectionError')) { $ep['connectionSelectionError'] } else { $null }
            $execChoice = [string]$ep.execution
            if ($null -ne $selErr) {
                $connectionBlockers.Add([ordered]@{
                    unitId      = $node.id
                    role        = $ep.role
                    leg         = $(if ($execChoice -ceq 'both') { 'connector' } else { $execChoice })
                    status      = 'blocked'
                    reasonCode  = [string]$selErr.Reason
                    remediation = "Connector endpoint resolution blocked by connection binding status '$($selErr.Reason)'."
                })
                continue
            }
            if ($execChoice -ceq 'both') {
                $primaryLeg = Resolve-PlanUnitConnectionLegLocal -Node $node -LegRole ([string]$ep.role) -LegMemberName ([string]$ep.memberName) -LegConnectorId '' -LegLabel 'original'
                $connId = if ($null -ne $sel -and $sel.PSObject.Properties['ConnectorId'] -and $sel.ConnectorId) { [string]$sel.ConnectorId } elseif ($null -ne $sel -and $sel.PSObject.Properties['BindingId'] -and $sel.BindingId) { [string]$sel.BindingId } else { '' }
                $connMember = if ($null -ne $sel -and $sel.PSObject.Properties['ConnectorMemberName'] -and $sel.ConnectorMemberName) { [string]$sel.ConnectorMemberName } else { [string]$ep.memberName }
                $connectorLeg = Resolve-PlanUnitConnectionLegLocal -Node $node -LegRole ([string]$ep.role) -LegMemberName $connMember -LegConnectorId $connId -LegLabel 'connector'
                $legBlocked = $false
                foreach ($legRes in @($primaryLeg, $connectorLeg)) {
                    if ($null -ne $legRes -and $legRes.status -ceq 'blocked') {
                        $legBlocked = $true
                        $connectionBlockers.Add([ordered]@{
                            unitId      = $node.id
                            role        = $ep.role
                            leg         = $legRes.leg
                            status      = 'blocked'
                            reasonCode  = $legRes.reasonCode
                            remediation = $legRes.remediation
                        })
                    }
                }
                if (-not $legBlocked) {
                    if ($null -ne $primaryLeg -and $primaryLeg.status -ceq 'resolved') {
                        $ep['connectionSnapshot'] = $primaryLeg.connectionSnapshot
                        $ep['dispatchIdentityDigest'] = $primaryLeg.dispatchIdentityDigest
                        if ($primaryLeg.expectedSnapshotHash) { $ep['expectedConnectionSnapshotHash'] = $primaryLeg.expectedSnapshotHash }
                    }
                    if ($null -ne $connectorLeg -and $connectorLeg.status -ceq 'resolved') {
                        $ep['connectorConnectionSnapshot'] = $connectorLeg.connectionSnapshot
                        $ep['connectorDispatchIdentityDigest'] = $connectorLeg.dispatchIdentityDigest
                        if (-not $ep.Contains('connectionSnapshot')) {
                            $ep['connectionSnapshot'] = $connectorLeg.connectionSnapshot
                            $ep['dispatchIdentityDigest'] = $connectorLeg.dispatchIdentityDigest
                        }
                    }
                }
            }
            else {
                $connId = if ($execChoice -clike 'connector:*' -and $null -ne $sel) {
                    if ($sel.PSObject.Properties['ConnectorId'] -and $sel.ConnectorId) { [string]$sel.ConnectorId }
                    elseif ($sel.PSObject.Properties['BindingId'] -and $sel.BindingId) { [string]$sel.BindingId }
                    else { '' }
                } else { '' }
                $singleLeg = Resolve-PlanUnitConnectionLegLocal -Node $node -LegRole ([string]$ep.role) -LegMemberName ([string]$ep.memberName) -LegConnectorId $connId -LegLabel $execChoice
                if ($null -ne $singleLeg) {
                    if ($singleLeg.status -ceq 'blocked') {
                        $connectionBlockers.Add([ordered]@{
                            unitId      = $node.id
                            role        = $ep.role
                            leg         = $singleLeg.leg
                            status      = 'blocked'
                            reasonCode  = $singleLeg.reasonCode
                            remediation = $singleLeg.remediation
                        })
                    }
                    elseif ($singleLeg.status -ceq 'resolved') {
                        $ep['connectionSnapshot'] = $singleLeg.connectionSnapshot
                        $ep['dispatchIdentityDigest'] = $singleLeg.dispatchIdentityDigest
                        if ($singleLeg.expectedSnapshotHash) { $ep['expectedConnectionSnapshotHash'] = $singleLeg.expectedSnapshotHash }
                    }
                }
            }
        }
    }

    $preflight = $null
    $decisionText = ''
    $usageSnapshot = $null
    $reservations = [Collections.Generic.List[object]]::new()
    $admittedUnits = @()
    $admission = if ($connectionBlockers.Count -gt 0) { 'blocked-by-connection' } else { 'not-requested' }
    $statePreflight = if ($state.Contains('currentRun') -and $state.currentRun.Contains('costPreflight')) { $state.currentRun.costPreflight } else { $null }
    $activeCeiling = $null -ne $statePreflight -and ($null -ne $statePreflight.ceilingUsd -or $statePreflight.decision -ne 'not-requested')
    if (-not $inputData.Contains('cost') -and $activeCeiling -and $connectionBlockers.Count -eq 0) {
        throw 'An active ceiling requires the actual cost input; dispatch planning cannot bypass Cost Preflight.'
    }
    if ($inputData.Contains('cost') -and $connectionBlockers.Count -eq 0) {
        if ($federation) { throw 'Exact Cost Preflight must be calculated inside each selected member before federation dispatch.' }
        $cost = $inputData.cost
        if ($cost -isnot [Collections.IDictionary]) { throw 'cost must be an object.' }
        foreach ($key in @('runId', 'roundId', 'ceilingUsd')) {
            if (-not $cost.Contains($key)) { throw "Missing cost field: $key" }
        }
        foreach ($key in $cost.Keys) {
            if ($key -notin @('runId', 'roundId', 'ceilingUsd', 'sessionLog', 'usageOutputPath', 'baselineNanoAiu', 'pendingUsd', 'reserveMultiplier', 'timestamp')) {
                throw "Unsupported cost field: $key"
            }
        }
        $runId = [string]$cost.runId
        $roundId = [string]$cost.roundId
        if ($runId -cnotmatch '^[A-Za-z0-9._:-]+$' -or $roundId -cnotmatch '^[A-Za-z0-9._:-]+$') {
            throw 'cost runId and roundId must match [A-Za-z0-9._:-]+.'
        }
        $ceilingUsd = [decimal]0
        try { $ceilingUsd = [decimal]$cost.ceilingUsd } catch { throw 'cost.ceilingUsd must be numeric.' }
        if ($ceilingUsd -le 0) { throw 'cost.ceilingUsd must be positive.' }
        $baselineNanoAiu = $null
        if ($cost.Contains('baselineNanoAiu')) {
            $baselineNanoAiu = [decimal]$cost.baselineNanoAiu
        }
        else {
            $decisionsPath = Join-Path $root 'decisions.md'
            if (Test-Path -LiteralPath $decisionsPath -PathType Leaf) {
                $priorDecisions = [IO.File]::ReadAllText($decisionsPath)
                $sections = [regex]::Matches($priorDecisions, '(?ms)^## Cost Preflight \S+ (?<run>[^\s]+) [^\r\n]+\r?\n(?<body>.*?)(?=^## |\z)')
                foreach ($section in $sections) {
                    if ($section.Groups['run'].Value -cne $runId) { continue }
                    $match = [regex]::Match($section.Groups['body'].Value, '(?m)^\* Usage Baseline Nano-AIU:\s*(?<value>\d+(?:\.\d+)?)\s*$')
                    if ($match.Success) { $baselineNanoAiu = [decimal]$match.Groups['value'].Value }
                }
            }
        }
        if ($null -eq $baselineNanoAiu) {
            throw 'The first Cost Preflight round for a run requires cost.baselineNanoAiu; later rounds recover it from decisions.md.'
        }
        $pendingUsd = if ($cost.Contains('pendingUsd')) { [decimal]$cost.pendingUsd } else { [decimal]0 }
        $reserveMultiplier = if ($cost.Contains('reserveMultiplier')) { [decimal]$cost.reserveMultiplier } else { [decimal]3 }
        if ($baselineNanoAiu -lt 0 -or $pendingUsd -lt 0) { throw 'cost baselineNanoAiu and pendingUsd must be nonnegative.' }
        if ($reserveMultiplier -ne [decimal]3) { throw 'cost.reserveMultiplier must be 3.0.' }
        if ($cost.Contains('sessionLog') -and $cost.Contains('usageOutputPath')) { throw 'Supply only one of cost.sessionLog or cost.usageOutputPath.' }

        $meteringProblems = [Collections.Generic.List[string]]::new()
        try {
            if ($cost.Contains('usageOutputPath')) {
                $usageSnapshot = Get-SquadUsageSnapshot -UsagePath ([string]$cost.usageOutputPath) -BaselineNanoAiu $baselineNanoAiu
            }
            else {
                $requestedLog = if ($cost.Contains('sessionLog')) { [string]$cost.sessionLog } else { 'auto' }
                $eventsPath = Resolve-SquadSessionLogPath -SessionLog $requestedLog -RepoRoot $RepoRoot
                if (-not $eventsPath) { throw 'No Copilot session log matches this repository.' }
                $usageSnapshot = Get-SquadUsageSnapshot -EventsPath $eventsPath -BaselineNanoAiu $baselineNanoAiu
            }
        }
        catch {
            $meteringProblems.Add($_.Exception.Message)
        }
        if ($usageSnapshot -and $usageSnapshot.status -ne 'complete') {
            foreach ($problem in @($usageSnapshot.problems)) { $meteringProblems.Add($problem) }
        }

        $nextWaveIds = @(if ($waves.Count -gt 0) { $waves[0].units })
        $reservationProblems = [Collections.Generic.List[string]]::new()
        $ratesPath = Join-Path $root 'consumption-rates.md'
        foreach ($node in @($nodes | Where-Object { $_.id -cin $nextWaveIds })) {
            try {
                $reservation = Get-SquadDispatchReservation -RatesPath $ratesPath -Model ([string]$node.endpoint.pricingModel) -AssignmentClass ([string]$node.endpoint.assignmentClass)
                $reservations.Add([ordered]@{
                        slot = $node.id
                        role = $node.endpoint.role
                        agent = $node.endpoint.agent
                        model = $reservation.model
                        dispatchClass = $reservation.dispatchClass
                        projectedCostUsd = [math]::Round([double]$reservation.projectedCostUsd, 6)
                    })
            }
            catch {
                $reservationProblems.Add("$($node.id): $($_.Exception.Message)")
            }
        }
        try {
            $coordinatorReservation = Get-SquadDispatchReservation -RatesPath $ratesPath -Model $sessionModel -AssignmentClass coordinator
            $reservations.Add([ordered]@{
                    slot = 'coordinator'
                    role = 'coordinator'
                    agent = 'Squad Coordinator'
                    model = $coordinatorReservation.model
                    dispatchClass = $coordinatorReservation.dispatchClass
                    projectedCostUsd = [math]::Round([double]$coordinatorReservation.projectedCostUsd, 6)
                })
        }
        catch {
            $reservationProblems.Add("coordinator: $($_.Exception.Message)")
        }

        $actualUsedUsd = if ($usageSnapshot) { [decimal]$usageSnapshot.usd } else { [decimal]0 }
        $evaluatedSpendUsd = $actualUsedUsd + $pendingUsd
        $remainingUsd = if ($ceilingUsd -gt $evaluatedSpendUsd) { $ceilingUsd - $evaluatedSpendUsd } else { [decimal]0 }
        $projectedCostUsd = [decimal]0
        foreach ($reservation in $reservations) { $projectedCostUsd += [decimal]$reservation.projectedCostUsd }
        $admissionCostUsd = $projectedCostUsd * $reserveMultiplier
        $confidence = if ($meteringProblems.Count -eq 0 -and $reservationProblems.Count -eq 0) { 'medium' } else { 'low' }
        $basis = 'host-exact+estimated-reservation'
        $reason = ''
        if ($meteringProblems.Count -gt 0) {
            $decision = 'cannot-confirm'
            $reason = 'Exact host metering is incomplete: ' + ($meteringProblems -join ' ')
        }
        elseif ($reservationProblems.Count -gt 0) {
            $decision = 'cannot-confirm'
            $reason = 'The next-wave reservation is incomplete: ' + ($reservationProblems -join ' ')
        }
        elseif ($evaluatedSpendUsd -ge $ceilingUsd) {
            $decision = 'over-ceiling'
            $reason = 'Exact consumed usage plus in-flight reservations has reached the ceiling.'
        }
        elseif ($admissionCostUsd -gt $remainingUsd) {
            $decision = 'over-ceiling'
            $reason = 'The conservative reservation for the actual next wave exceeds the exact remaining ceiling.'
        }
        else {
            $decision = 'within-ceiling'
            $reason = 'Exact consumed usage and the reserved actual next wave fit within the ceiling.'
            $admittedUnits = $nextWaveIds
        }
        $admission = $decision
        $round = {
            param([decimal]$value)
            [math]::Round([double]$value, 4)
        }
        $preflight = [ordered]@{
            runId = $runId
            roundId = $roundId
            ceilingUsd = & $round $ceilingUsd
            evaluatedSpendUsd = & $round $evaluatedSpendUsd
            remainingUsd = & $round $remainingUsd
            plannedDispatches = $nextWaveIds.Count
            projectedCostUsd = & $round $projectedCostUsd
            reserveMultiplier = [double]$reserveMultiplier
            admissionCostUsd = & $round $admissionCostUsd
            confidence = $confidence
            basis = $basis
            decision = $decision
            reason = $reason
        }
        $timestamp = if ($cost.Contains('timestamp')) {
            [DateTimeOffset]::Parse([string]$cost.timestamp, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
        }
        else { [DateTimeOffset]::UtcNow }
        $permitted = if ($admittedUnits.Count) { ($admittedUnits | ForEach-Object { "``$_``" }) -join ', ' } else { 'none' }
        $records = if ($usageSnapshot) { $usageSnapshot.records } else { 0 }
        $meteringStatus = if ($usageSnapshot) { $usageSnapshot.status } else { 'unavailable' }
        $decisionText = @(
            "## Cost Preflight $($timestamp.ToString('o')) $runId $roundId"
            ''
            "* Ceiling USD: $((& $round $ceilingUsd).ToString('F4', [Globalization.CultureInfo]::InvariantCulture))"
            "* Exact Used USD: $((& $round $actualUsedUsd).ToString('F4', [Globalization.CultureInfo]::InvariantCulture))"
            "* Usage Baseline Nano-AIU: $($baselineNanoAiu.ToString([Globalization.CultureInfo]::InvariantCulture))"
            "* Observed Total Nano-AIU: $(if ($usageSnapshot) { $usageSnapshot.totalNanoAiu.ToString([Globalization.CultureInfo]::InvariantCulture) } else { 'unavailable' })"
            "* Pending Reservation USD: $((& $round $pendingUsd).ToString('F4', [Globalization.CultureInfo]::InvariantCulture))"
            "* Remaining USD: $((& $round $remainingUsd).ToString('F4', [Globalization.CultureInfo]::InvariantCulture))"
            "* Planned Dispatches: $($nextWaveIds.Count)"
            "* Projected Cost USD: $((& $round $projectedCostUsd).ToString('F4', [Globalization.CultureInfo]::InvariantCulture))"
            "* Reserve Multiplier: $($reserveMultiplier.ToString('F1', [Globalization.CultureInfo]::InvariantCulture))"
            "* Admission Cost USD: $((& $round $admissionCostUsd).ToString('F4', [Globalization.CultureInfo]::InvariantCulture))"
            "* Metering: $meteringStatus ($records complete unique record(s))"
            "* Permitted Next Dispatch Set: $permitted"
            "* Decision: $decision"
            "* Reason: $reason"
        ) -join "`n"
    }

    $result = [ordered]@{
        status = 'ok'
        kind = $(if ($federation) { 'federation' } else { 'squad' })
        gates = 'not-evaluated'
        admission = $admission
        admissionPersisted = $false
        admittedUnits = @($admittedUnits)
        waves = $waves.ToArray()
        units = @($nodes | ForEach-Object {
                [ordered]@{
                    id = $_.id
                    dependsOn = @($_.dependsOn)
                    parallel = [bool]$_.parallel
                    parallelReason = $_.parallelReason
                    writePaths = @($_.writePaths)
                    endpoint = $_.endpoint
                }
            })
        recordedModelRouting = $recordedModelRouting
        modelRouting = $modelRouting
        modelPolicy = $(if ($routeReport) { $routeReport.scoringPolicy } else { 'off' })
        modelSnapshot = $(if ($routeReport) { $routeReport.snapshotIdentity } else { 'not-evaluated' })
        modelAvailability = $(if ($routeReport) { $routeReport.availability } else { 'not-evaluated' })
        modelRejections = @(if ($routeReport) { $routeReport.rejectedModels })
        modelWarnings = @(if ($routeReport) { $routeReport.warnings })
        routingRefresh = $routingRefresh
        routingReady = -not $federation -and -not $routingRefresh.required -and $connectionBlockers.Count -eq 0
        routingReceipt = $null
        dispatchReady = ($connectionBlockers.Count -eq 0) -and (-not $federation -and -not $routingRefresh.required)
        connectionBlockers = $connectionBlockers.ToArray()
        connectionWarnings = $connectionWarnings.ToArray()
        costPreflight = $preflight
        costDecisionText = $decisionText
        usage = $usageSnapshot
        reservations = $reservations.ToArray()
        stateWritten = $false
    }
    $result['depth'] = $depth
    if ($ApplyModelRouting -and -not $federation -and $routingRefresh.required -and $connectionBlockers.Count -eq 0) {
        $transport = Write-SquadTransportJson -SquadRoot $root -Value $result -Path (Join-Path ([IO.Path]::GetTempPath()) "hve-squad-model-plan-$([guid]::NewGuid().ToString('N')).json")
        try {
            $written = Invoke-SquadLocalScript -Name 'Set-SquadModelRouting.ps1' -Arguments @('-RepoRoot', $RepoRoot, '-PlanPath', $transport)
            if ($written.exitCode -ne 0) { throw "Model routing was not applied: $($written.stderr.Trim())" }
            $receipt = $written.stdout | ConvertFrom-Json -AsHashtable
            if ($receipt.status -ne 'written') { throw 'Model routing writer returned no written receipt.' }
            $result.routingReceipt = $receipt
            $result.routingReady = $true
            $result.dispatchReady = ($connectionBlockers.Count -eq 0)
            $result.stateWritten = $true
        }
        finally {
            if (Test-Path -LiteralPath $transport) { Remove-Item -LiteralPath $transport -Force }
        }
    }
    if ($guardedUnitPayloads.Count -gt 0) {
        foreach ($outUnit in $result.units) {
            $uId = [string]$outUnit['id']
            if ($guardedUnitPayloads.ContainsKey($uId)) {
                $gEntry = $guardedUnitPayloads[$uId]
                $outUnit['endpoint'][$gEntry.Kind] = $gEntry.Value
            }
        }
    }
    # Each specialist unit carries the lessons for its role and task (references/learnings.md).
    if (-not $federation) {
        try {
            Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1')
            $learningContext = Get-SquadLearningContext -SquadRoot $root -RepoRoot $RepoRoot
            $lessonData = Get-SquadLessons -Context $learningContext
            $teamPacks = @(Get-SquadTeamPacks -SquadRoot $learningContext.SquadRoot)
            # Units share what is left of the 20 KB inline output limit, at most 2 KB each.
            $room = 20000 - [Text.Encoding]::UTF8.GetByteCount(($result | ConvertTo-Json -Depth 30 -Compress))
            $perUnit = [int][Math]::Min(2048, [Math]::Floor($room * 0.85 / [Math]::Max(1, @($result.units).Count)))
            if ($perUnit -ge 600) {
                foreach ($outUnit in $result.units) {
                    $source = @($inputData.units | Where-Object { $_.id -ceq $outUnit.id })
                    if (-not $source.Count) { continue }
                    $task = "$($outUnit.id) $(@($outUnit.writePaths | ForEach-Object { Split-Path -Leaf $_ }) -join ' ')"
                    $lessons = @(Select-SquadLessons -Lessons $lessonData.Lessons -Role ([string]$source[0].role) -Task $task -Packs $teamPacks)
                    if ($lessons.Count) { $outUnit['learnings'] = Format-SquadLessonBlock -Lessons $lessons -All $lessons -MaxBytes $perUnit }
                }
                if ([Text.Encoding]::UTF8.GetByteCount(($result | ConvertTo-Json -Depth 30 -Compress)) + 2 -ge 20480) {
                    foreach ($outUnit in $result.units) { $outUnit.Remove('learnings') }
                }
            }
        }
        catch { [Console]::Error.WriteLine("WARN learnings: not attached to units ($($_.Exception.Message)).") }
    }
    $result | ConvertTo-Json -Depth 30 -Compress
}
catch {
    [Console]::Error.WriteLine("New-SquadDispatchPlan: $($_.Exception.Message)")
    exit 1
}
