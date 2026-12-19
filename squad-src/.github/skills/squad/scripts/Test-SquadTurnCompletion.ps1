#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Verifies current-turn dispatch proof in one read-only call.
.DESCRIPTION
    AI cost: none. A single/member proof reuses the ordinary writer payload
    (runId, historyRecords, stateAdvance.activeRoles). Each record may additionally
    specify role, turn, findingsOnly and decisionRef for documented consultative
    stages. ExpectedTurn is the actual writer receipt's turn, never inferred from
    an old history file. Artifact existence, roster roots, exact history entries,
    consumption, active agents, admission links and the ledger are read from disk.
    A federation proof has subSquads [{name, proofPath, turn, decisionRefs: []}],
    each pointing to an inner proof; both levels are checked.
    A ledger-only warning is disclosed, never relabelled PASS. Missing dispatch
    proof or malformed accounting fails closed. No files are written.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][string]$ProofPath,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$ExpectedTurn,
    [Alias('AdmissionPlanPath', 'DispatchPlanPath')]
    [string]$ConnectionAdmissionPath = '',
    [string]$RepoRoot = (Get-Location).ProviderPath
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadCoordinator.psm1') -Force
$connectionBindingModulePath = Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1'
if (Test-Path -LiteralPath $connectionBindingModulePath -PathType Leaf) {
    Import-Module $connectionBindingModulePath -Force
}

function Assert-ConnectionSnapshotMatch {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Snapshot,
        [Parameter(Mandatory)][string]$EntryBody,
        [Parameter(Mandatory)][string]$ContextLabel
    )
    if (Get-Command -Name Test-SquadConnectionSecretContent -ErrorAction SilentlyContinue) {
        $secretScan = Test-SquadConnectionSecretContent -InputObject $Snapshot -FieldPath "$ContextLabel.connectionSnapshot"
        if (-not $secretScan.isClean) {
            throw "$ContextLabel carries secret-like content in connectionSnapshot ($($secretScan.findings -join '; '))."
        }
    }
    foreach ($req in @('bindingId', 'provider', 'scope', 'targetFingerprint')) {
        if (-not $Snapshot.Contains($req) -or [string]::IsNullOrWhiteSpace([string]$Snapshot[$req])) {
            throw "$ContextLabel connectionSnapshot is missing required field '$req'."
        }
    }
    $connField = Get-EntryField $EntryBody 'Connection'
    if ([string]::IsNullOrWhiteSpace($connField)) {
        throw "$ContextLabel is missing '* Connection:' in history for binding '$($Snapshot.bindingId)'."
    }
    if (Get-Command -Name Test-SquadConnectionSecretContent -ErrorAction SilentlyContinue) {
        $lineScan = Test-SquadConnectionSecretContent -InputObject $connField -FieldPath "$ContextLabel.Connection"
        if (-not $lineScan.isClean) {
            throw "$ContextLabel history '* Connection:' contains secret-like content ($($lineScan.findings -join '; '))."
        }
    }
    $expectedIsolation = if ($Snapshot.Contains('isolationStatus') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.isolationStatus)) {
        [string]$Snapshot.isolationStatus
    }
    elseif ($Snapshot.Contains('isolationMode') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.isolationMode)) {
        [string]$Snapshot.isolationMode
    }
    elseif ($Snapshot.Contains('status') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.status)) {
        [string]$Snapshot.status
    }
    else {
        'strict'
    }
    if (-not $connField.StartsWith("$($Snapshot.bindingId) (", [StringComparison]::Ordinal)) {
        throw "$ContextLabel '* Connection:' bindingId mismatch (expected '$($Snapshot.bindingId)', found '$connField')."
    }
    foreach ($expectedToken in @(
            "$($Snapshot.provider)",
            "target=$($Snapshot.targetFingerprint)",
            "scope=$($Snapshot.scope)",
            "isolation=$expectedIsolation"
        )) {
        if (-not $connField.Contains($expectedToken, [StringComparison]::Ordinal)) {
            throw "$ContextLabel '* Connection:' is missing expected token '$expectedToken' in '$connField'."
        }
    }
    if ($Snapshot.Contains('snapshotHash') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.snapshotHash)) {
        $snapToken = "snapshot=$($Snapshot.snapshotHash)"
        if (-not $connField.Contains($snapToken, [StringComparison]::Ordinal)) {
            throw "$ContextLabel '* Connection:' is missing expected snapshot hash '$snapToken' in '$connField'."
        }
    }
    if ($Snapshot.Contains('dispatchIdentityDigest') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.dispatchIdentityDigest)) {
        $dispToken = "dispatch=$($Snapshot.dispatchIdentityDigest)"
        if (-not $connField.Contains($dispToken, [StringComparison]::Ordinal)) {
            throw "$ContextLabel '* Connection:' is missing expected dispatch identity digest '$dispToken' in '$connField'."
        }
    }
    if ($Snapshot.Contains('namespaceKey') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.namespaceKey)) {
        $nsToken = "namespace=$($Snapshot.namespaceKey)"
        if (-not $connField.Contains($nsToken, [StringComparison]::Ordinal)) {
            throw "$ContextLabel '* Connection:' is missing expected namespace key '$nsToken' in '$connField'."
        }
    }
}

function Get-Entry {
    param([string]$Text)
    [regex]::Matches($Text, '(?ms)^### (?<heading>[^\r\n]+)\r?\n(?<body>.*?)(?=^### |\z)')
}

function Get-EntryField {
    param([string]$Text, [string]$Name)
    $match = [regex]::Match($Text, '(?m)^\* ' + [regex]::Escape($Name) + ':[ \t]*(?<value>[^\r\n]*)')
    if ($match.Success) { $match.Groups['value'].Value.Trim().Trim('`') } else { '' }
}

function Get-Decision {
    param([string]$Root, [string]$Reference)
    Get-SquadDecision -RepoRoot $RepoRoot -SquadRoot $Root -Reference $Reference
}

function Get-ConnectionAdmissionRecord {
    param([Parameter(Mandatory)][Collections.IDictionary]$Admission)
    $descriptors = [Collections.Generic.List[object]]::new()
    $admittedUnits = if ($Admission.Contains('admittedUnits') -and @($Admission['admittedUnits']).Count -gt 0) {
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($unitId in @($Admission['admittedUnits'])) { $null = $set.Add([string]$unitId) }
        $set
    }
    else {
        $null
    }
    foreach ($unit in @($Admission['units'])) {
        if ($unit -isnot [Collections.IDictionary] -or -not $unit.Contains('endpoint') -or $unit.endpoint -isnot [Collections.IDictionary]) {
            continue
        }
        if ($null -ne $admittedUnits -and -not $admittedUnits.Contains([string]$unit['id'])) {
            continue
        }
        $endpoint = $unit.endpoint
        if ($endpoint.Contains('squadRoot') -and -not [string]::IsNullOrWhiteSpace([string]$endpoint['squadRoot']) -and
            (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $endpoint['squadRoot']) -cne $SquadRoot) {
            throw "Admission unit '$($unit['id'])' belongs to a different squad root."
        }
        if ($endpoint.Contains('connectionSnapshot') -and $endpoint.connectionSnapshot -is [Collections.IDictionary]) {
            $descriptors.Add([pscustomobject][ordered]@{
                UnitId = [string]$unit['id']
                Role = [string]$endpoint['role']
                Agent = [string]$endpoint['agent']
                MemberName = [string]$endpoint['memberName']
                Snapshot = $endpoint.connectionSnapshot
            })
        }
        if ($endpoint.Contains('connectorConnectionSnapshot') -and $endpoint.connectorConnectionSnapshot -is [Collections.IDictionary]) {
            $connectorMember = ''
            if ($endpoint.Contains('connectorSelection') -and $endpoint.connectorSelection -is [Collections.IDictionary]) {
                $connectorMember = [string]$endpoint.connectorSelection['ConnectorMemberName']
                if ([string]::IsNullOrWhiteSpace($connectorMember)) { $connectorMember = [string]$endpoint.connectorSelection['MemberName'] }
            }
            $descriptors.Add([pscustomobject][ordered]@{
                UnitId = [string]$unit['id']
                Role = [string]$endpoint['role']
                Agent = 'Squad Connector'
                MemberName = $connectorMember
                Snapshot = $endpoint.connectorConnectionSnapshot
            })
        }
    }
    if ($Admission.Contains('connectionSnapshot') -and $Admission['connectionSnapshot'] -is [Collections.IDictionary]) {
        $descriptors.Add([pscustomobject][ordered]@{
            UnitId = ''
            Role = [string]$Admission['role']
            Agent = [string]$Admission['agent']
            MemberName = [string]$Admission['memberName']
            Snapshot = $Admission.connectionSnapshot
        })
    }
    return @($descriptors)
}

function Test-IsExternalDispatchRecord {
    param([Collections.IDictionary]$Record)
    $agent = [string]$Record['agent']
    $role = if ($Record.Contains('role')) { ([string]$Record['role']).Trim().ToLowerInvariant() } else { '' }
    return ($agent -in @(
        'Squad Backlog Executor',
        'ADO Backlog Executor',
        'GitHub Backlog Executor',
        'Jira Backlog Executor',
        'Squad Deployer',
        'Squad Azure Diagnose',
        'Squad As-Built Author',
        'Squad Connector'
    ) -or $role -in @('backlog-executor', 'deployer', 'azure-diagnose', 'asbuilt-author'))
}

function Assert-ConnectionAdmissionMatch {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Snapshot,
        [Parameter(Mandatory)][Collections.IDictionary]$ExpectedSnapshot,
        [Parameter(Mandatory)][string]$ContextLabel
    )
    $expectedHash = [string]$ExpectedSnapshot['snapshotHash']
    $actualHash = [string]$Snapshot['snapshotHash']
    $expectedDispatch = [string]$ExpectedSnapshot['dispatchIdentityDigest']
    $actualDispatch = [string]$Snapshot['dispatchIdentityDigest']
    if ([string]::IsNullOrWhiteSpace($expectedHash) -or [string]::IsNullOrWhiteSpace($expectedDispatch)) {
        throw "$ContextLabel has no independently sealed snapshotHash/dispatchIdentityDigest in the admitted plan."
    }
    if ([string]::IsNullOrWhiteSpace($actualHash) -or [string]::IsNullOrWhiteSpace($actualDispatch)) {
        throw "$ContextLabel bound dispatch is missing canonical snapshotHash/dispatchIdentityDigest."
    }
    foreach ($field in @('bindingId', 'provider', 'scope', 'targetFingerprint', 'snapshotHash', 'dispatchIdentityDigest')) {
        if ([string]$Snapshot[$field] -cne [string]$ExpectedSnapshot[$field]) {
            throw "$ContextLabel connection field '$field' drifted from the independently admitted plan."
        }
    }
    $snapshotCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $Snapshot -ExpectedSnapshotHash $expectedHash
    if (-not $snapshotCheck.valid) {
        throw "$ContextLabel connection snapshot is invalid ($($snapshotCheck.errors -join '; '))."
    }
    if ($Snapshot.Contains('workspaceRootDigest') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot['workspaceRootDigest'])) {
        $expectedWorkspaceDigest = Get-SquadConnectionSha256 -Text ([IO.Path]::GetFullPath($RepoRoot).Replace('\', '/').TrimEnd('/'))
        if ([string]$Snapshot['workspaceRootDigest'] -cne $expectedWorkspaceDigest) {
            throw "$ContextLabel connection snapshot belongs to a different workspace."
        }
    }
    if ($Snapshot.Contains('squadRootRel') -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot['squadRootRel'])) {
        $expectedSquadRootRel = ([IO.Path]::GetRelativePath($RepoRoot, $SquadRoot) -replace '\\', '/').Trim('/')
        if ([string]$Snapshot['squadRootRel'] -cne $expectedSquadRootRel) {
            throw "$ContextLabel connection snapshot belongs to a different squad root."
        }
    }
}

function Get-RecordActiveSet {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Record,
        [Parameter(Mandatory)][object[]]$Roster
    )
    $identities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $null = $identities.Add([string]$Record.agent)
    $member = if ($Record.Contains('memberName')) { [string]$Record.memberName } else { '' }
    $role = if ($Record.Contains('role')) { [string]$Record.role } else { '' }
    $rows = @(
        $Roster | Where-Object {
            $agents = @([string]$_['Agent Name (Primary)']) + @(
                ([string]$_['Alternate Agents'] -split ',\s*') | Where-Object { $_ -and $_ -notin @('-', [string][char]0x2014) }
            )
            $agents -ccontains [string]$Record.agent -and
            (-not $member -or [string]$_['Member Name'] -ceq $member) -and
            (-not $role -or [string]$_.Role -ceq $role)
        }
    )
    if ($rows.Count -eq 1) { $null = $identities.Add([string]$rows[0].Role) }
    @($identities)
}

try {
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
    $SquadRoot = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $SquadRoot
    $proofBytes = [IO.File]::ReadAllBytes($ProofPath)
    $strictUtf8 = [Text.UTF8Encoding]::new($false, $true)
    $proofJson = $strictUtf8.GetString($proofBytes)
    if ($proofJson.StartsWith([string][char]0xFEFF, [StringComparison]::Ordinal)) { throw 'Proof cannot carry a UTF-8 BOM.' }
    $proofNode = [Text.Json.Nodes.JsonNode]::Parse($proofJson)
    $proof = $proofJson | ConvertFrom-Json -AsHashtable
    if ($proof -isnot [Collections.IDictionary]) { throw 'Proof must be a JSON object.' }
    if ([string]::IsNullOrWhiteSpace($ConnectionAdmissionPath)) {
        foreach ($pathKey in @('connectionAdmissionPath', 'admissionPlanPath', 'dispatchPlanPath', 'admissionReceiptPath')) {
            if ($proof.Contains($pathKey) -and -not [string]::IsNullOrWhiteSpace([string]$proof[$pathKey])) {
                $ConnectionAdmissionPath = [string]$proof[$pathKey]
                break
            }
        }
    }
    $connectionAdmission = $null
    $connectionAdmissionDescriptors = @()
    if (-not [string]::IsNullOrWhiteSpace($ConnectionAdmissionPath)) {
        $connectionAdmissionFullPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $ConnectionAdmissionPath
        if (-not (Test-Path -LiteralPath $connectionAdmissionFullPath -PathType Leaf)) {
            throw 'The independent connection admission plan or receipt is missing.'
        }
        $connectionAdmission = Get-Content -LiteralPath $connectionAdmissionFullPath -Raw | ConvertFrom-Json -AsHashtable
        if ($connectionAdmission -isnot [Collections.IDictionary] -or
            [string]$connectionAdmission['status'] -ne 'ok' -or
            @($connectionAdmission['connectionBlockers']).Count -gt 0) {
            throw 'The independent connection admission plan is not an admitted successful plan.'
        }
        if ($connectionAdmission.Contains('units') -and
            (-not $connectionAdmission.Contains('dispatchReady') -or $connectionAdmission['dispatchReady'] -isnot [bool] -or -not [bool]$connectionAdmission['dispatchReady'])) {
            throw 'The independent dispatch plan was not sealed dispatch-ready.'
        }
        $connectionAdmissionDescriptors = @(Get-ConnectionAdmissionRecord -Admission $connectionAdmission)
    }
    if ($proof.Contains('squadRoot') -and
        (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $proof.squadRoot) -ne $SquadRoot) { throw 'Proof belongs to a different squad root.' }
    if ($proof.Contains('turn') -and $proof.turn -ne $ExpectedTurn) { throw 'Proof turn does not match the expected writer turn.' }
    if ($proof.Contains('iqRefs') -or $proof.Contains('iqFeedback')) {
        throw 'IQ references must be bound to the final advisory in iqProof, not supplied as unverified top-level fields.'
    }
    $iqResult = $null
    $iqReceiptPath = Join-Path $SquadRoot "iq-receipts/turn-$ExpectedTurn.json"
    if ($proof.Contains('iqProof') -ne (Test-Path -LiteralPath $iqReceiptPath -PathType Leaf)) {
        throw 'IQ proof and committed writer receipt must both exist for the same turn.'
    }
    if ($proof.Contains('iqProof')) {
        Import-Module (Join-Path $PSScriptRoot 'SquadIqProof.psm1') -Force -ErrorAction Stop
        Assert-SquadIqJsonNode -Node $proofNode
        $iqResult = Test-SquadIqProof -Proof $proof.iqProof -Turn $ExpectedTurn
        $receiptText = [IO.File]::ReadAllText($iqReceiptPath)
        $receiptNode = [Text.Json.Nodes.JsonNode]::Parse($receiptText)
        Assert-SquadIqJsonNode -Node $receiptNode
        $iqReceipt = $receiptText | ConvertFrom-Json -AsHashtable
        if ($iqReceipt -isnot [Collections.IDictionary] -or
            (@($iqReceipt.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'agent,destination,insertionDigest,insertionPath,iqFeedback,iqRefs,proofDigest,runId,schemaVersion,scope,turn' -or
            $iqReceipt.schemaVersion -cne '1.0' -or $iqReceipt.runId -cne $proof.runId -or
            ($iqReceipt.turn -isnot [int] -and $iqReceipt.turn -isnot [long]) -or
            $iqReceipt.turn -ne $ExpectedTurn -or $iqReceipt.destination -cne $SquadRoot -or
            $iqReceipt.proofDigest -isnot [string] -or
            $iqReceipt.proofDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
            $iqReceipt.insertionDigest -isnot [string] -or
            $iqReceipt.insertionDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
            $iqReceipt.insertionPath -isnot [string] -or
            $iqReceipt.iqRefs -isnot [array] -or $iqReceipt.iqFeedback -isnot [array] -or
            $iqReceipt.scope -cne $proof.iqProof.scope -or
            $proof.historyRecords -isnot [array] -or $proof.historyRecords.Count -ne 1 -or
            $iqReceipt.agent -cne $proof.historyRecords[0].agent -or
            $iqReceipt.proofDigest -cne (Get-SquadIqDigest $proof.iqProof) -or
            (Get-SquadIqDigest $iqReceipt.iqRefs) -cne (Get-SquadIqDigest $iqResult.iqRefs) -or
            (Get-SquadIqDigest $iqReceipt.iqFeedback) -cne (Get-SquadIqDigest $iqResult.iqFeedback)) {
            throw 'IQ proof differs from the committed writer receipt.'
        }
        $insertionPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $iqReceipt.insertionPath
        $insertionBytes = [IO.File]::ReadAllBytes($insertionPath)
        $insertionDigest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($insertionBytes)).ToLowerInvariant()
        if ($iqReceipt.insertionDigest -cne $insertionDigest) {
            throw 'IQ Coordinator insertion artifact changed after the writer receipt.'
        }
        $insertionText = [Text.UTF8Encoding]::new($false, $true).GetString($insertionBytes)
        $insertionNode = [Text.Json.Nodes.JsonNode]::Parse($insertionText)
        Assert-SquadIqJsonNode -Node $insertionNode
        Test-SquadIqInsertionEvidence -Evidence ($insertionText | ConvertFrom-Json -AsHashtable) `
            -Proof $proof.iqProof -RunId $proof.runId -Turn $ExpectedTurn `
            -Agent $iqReceipt.agent -Destination $SquadRoot
    }
    $stateText = [IO.File]::ReadAllText((Join-Path $SquadRoot 'state.json'))
    $state = $stateText | ConvertFrom-Json -AsHashtable
    $updated = [Text.Json.Nodes.JsonNode]::Parse($stateText)['updated'].ToString()
    if ($state.turn -ne $ExpectedTurn -or -not $state.updated) { throw 'state.json did not advance to the expected turn.' }
    if ($proof.Contains('expectedUpdatedBefore') -and
        [DateTimeOffset]::Parse($updated, [Globalization.CultureInfo]::InvariantCulture) -le [DateTimeOffset]::Parse($proof.expectedUpdatedBefore, [Globalization.CultureInfo]::InvariantCulture)) { throw 'state.json updated did not advance.' }
    $verified = [Collections.Generic.List[object]]::new()
    $warnings = [Collections.Generic.List[string]]::new()

    if (Test-Path -LiteralPath (Join-Path $SquadRoot 'federation.md')) {
        if ($null -ne $iqResult) { throw 'Federation proof cannot claim a single-squad IQ advisory.' }
        if (-not $proof.Contains('subSquads') -or $proof.subSquads -isnot [array] -or -not $proof.subSquads.Count) {
            throw 'Federation completion requires inner proof for every selected sub-squad.'
        }
        $tables = @(Read-SquadTables (Join-Path $SquadRoot 'federation.md') | Where-Object { 'Sub-squad' -in $_.Header -and 'Location' -in $_.Header })
        if ($tables.Count -ne 1) { throw 'Missing federation registry.' }
        $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($member in $proof.subSquads) {
            if ($member -isnot [Collections.IDictionary] -or -not $member.Contains('name') -or
                -not $member.Contains('proofPath') -or -not $member.Contains('turn') -or
                $member.name -cnotmatch '^[a-z0-9][a-z0-9-]*$' -or -not $names.Add($member.name)) { throw 'Invalid or duplicate selected sub-squad proof.' }
            $rows = @($tables[0].Rows | Where-Object { $_['Sub-squad'] -ceq $member.name })
            if ($rows.Count -ne 1 -or $rows[0].Kind -ne 'in-repo' -or
                ($rows[0].Location -replace '\\', '/').TrimEnd('/') -cne "members/$($member.name)") { throw 'Selected sub-squad is not registered at its own root.' }
            $memberRoot = Join-Path $SquadRoot 'members' $member.name
            $result = Invoke-SquadLocalScript -Name 'Test-SquadTurnCompletion.ps1' -Arguments @(
                '-RepoRoot', $RepoRoot, '-SquadRoot', $memberRoot, '-ProofPath', $member.proofPath, '-ExpectedTurn', [string]$member.turn)
            if ($result.exitCode -ne 0) { throw "Inner proof failed for '$($member.name)': $($result.stderr.Trim())" }
            $inner = $result.stdout | ConvertFrom-Json -AsHashtable
            if ($inner.status -ne 'ok' -or $inner.verified -ne $true -or $inner.dispatchEntries -lt 1) { throw 'An inner summary or empty run is not dispatch proof.' }
            $historyPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $SquadRoot 'history' "$($member.name).md")
            $entries = @(Get-Entry ([IO.File]::ReadAllText($historyPath)) | Where-Object { (Get-EntryField $_.Groups['body'].Value 'Turn') -eq [string]$ExpectedTurn })
            if ($entries.Count -ne 1) { throw "Missing federation history for '$($member.name)' on turn $ExpectedTurn." }
            if (-not $member.Contains('decisionRefs') -or $member.decisionRefs -isnot [array] -or -not $member.decisionRefs.Count) { throw 'Federation history needs explicit inner decision references.' }
            foreach ($reference in $member.decisionRefs) {
                $null = Get-Decision -Root $memberRoot -Reference $reference
                if (-not $entries[0].Groups['body'].Value.Contains($reference)) { throw "Federation history omitted inner decision '$reference'." }
            }
            $memberConn = if ($member.Contains('connectionSnapshot') -and $null -ne $member.connectionSnapshot) { $member.connectionSnapshot } elseif ($member.Contains('connectionProvenance') -and $null -ne $member.connectionProvenance) { $member.connectionProvenance } else { $null }
            if ($null -ne $memberConn) {
                if ($memberConn -isnot [Collections.IDictionary]) { throw "Federation sub-squad '$($member.name)' connectionSnapshot must be a JSON object." }
                Assert-ConnectionSnapshotMatch -Snapshot $memberConn -EntryBody $entries[0].Groups['body'].Value -ContextLabel "subSquad '$($member.name)'"
            }
            foreach ($warning in $inner.warnings) { $warnings.Add("$($member.name): $warning") }
            $verified.Add([ordered]@{ squad = $member.name; turn = $member.turn; history = $historyPath; dispatchEntries = $inner.dispatchEntries })
        }
        $active = @($state.activeSubSquads)
        if ($active.Count -ne $names.Count -or @($active | Where-Object { -not $names.Contains($_) }).Count) { throw 'Federation activeSubSquads does not match actual selected runs.' }
        [ordered]@{ status = 'ok'; verified = $true; kind = 'federation'; squadRoot = $SquadRoot; turn = $ExpectedTurn; subSquads = $verified.ToArray(); warnings = $warnings.ToArray() } | ConvertTo-Json -Depth 8 -Compress
        exit 0
    }

    if (-not $proof.Contains('runId') -or -not $proof.Contains('historyRecords') -or $proof.historyRecords -isnot [array] -or
        -not $proof.Contains('stateAdvance') -or -not $proof.stateAdvance.Contains('activeRoles') -or $proof.stateAdvance.activeRoles -isnot [array]) {
        throw 'Use the actual handoff payload: runId, historyRecords, stateAdvance.activeRoles.'
    }
    $activeExpected = @($proof.stateAdvance.activeRoles)
    $activeActual = @($state.activeRoles)
    if ($activeActual.Count -ne $activeExpected.Count -or @($activeActual | Where-Object { $_ -cnotin $activeExpected }).Count) { throw 'state.json activeRoles does not match the handoff.' }
    $roster = @(Get-SquadRoster $SquadRoot)
    $recordedActiveIdentities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $allHistory = @(
        Get-ChildItem -LiteralPath (Join-Path $SquadRoot 'history') -File -Filter '*.md' |
            ForEach-Object { [IO.File]::ReadAllText($_.FullName) }
    ) -join "`n"
    $consumptionKeys = @('model', 'model_source', 'priced_as', 'model_tier', 'internal_turns', 'input_tokens', 'cached_tokens', 'cache_write_tokens', 'output_tokens', 'basis')
    $matchedEntries = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($record in $proof.historyRecords) {
        if ($record -isnot [Collections.IDictionary] -or -not $record.Contains('agent') -or
            $record.agent -isnot [string] -or $record.agent -match '[/\\<>:\r\n\x00]' -or
            [string]::IsNullOrWhiteSpace($record.agent) -or $record.agent -ceq 'Squad Scribe') { throw 'A real dispatched agent identity is required.' }
        $turn = if ($record.Contains('turn')) { $record.turn } else { $ExpectedTurn }
        if ($turn -isnot [int] -and $turn -isnot [long] -or $turn -lt 1 -or $turn -gt $ExpectedTurn) { throw 'Invalid dispatch turn.' }
        $activeIdentities = @(Get-RecordActiveSet -Record $record -Roster $roster)
        if ($turn -eq $ExpectedTurn) {
            foreach ($identity in $activeIdentities) { $null = $recordedActiveIdentities.Add($identity) }
            if (@($activeActual | Where-Object { $_ -cin $activeIdentities }).Count -eq 0) {
                throw "Current dispatch '$($record.agent)' is missing from activeRoles."
            }
        }
        $historyPath = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $SquadRoot 'history' "$($record.agent).md")
        $text = [IO.File]::ReadAllText($historyPath)
        if ($text -cnotmatch ('(?m)^# History: ' + [regex]::Escape($record.agent) + '\r?$')) { throw 'History header does not match the dispatched identity.' }
        $candidates = @(
            Get-Entry $text | Where-Object {
                $body = $_.Groups['body'].Value
                (Get-EntryField $body 'Turn') -eq [string]$turn -and
                (-not $record.Contains('memberName') -or (Get-EntryField $body 'Member Name') -ceq $record.memberName) -and
                (-not $record.Contains('request') -or (Get-EntryField $body 'Request') -ceq $record.request)
            }
        )
        $findingsOnly = $record.Contains('findingsOnly') -and $record.findingsOnly -is [bool] -and $record.findingsOnly
        if ($findingsOnly) {
            $consultative = @('cost-manager', 'deployer', 'fact-checker', 'asbuilt-author', 'azure-diagnose', 'aws-diagnose')
            $stage = if ($proof.Contains('stage')) { $proof.stage } else { '' }
            if (-not $record.Contains('role') -or
                ($record.role -notin $consultative -and $stage -ne 'council' -and
                -not ($stage -eq 'discovery' -and $record.role -in @('designer', 'challenger', 'experimenter')))) { throw 'This role/stage requires a domain artifact.' }
            if (-not $record.Contains('decisionRef')) { throw 'Findings-only proof requires its durable decision reference.' }
            $null = Get-Decision -Root $SquadRoot -Reference $record.decisionRef
            $candidates = @($candidates | Where-Object { $_.Groups['body'].Value.Contains($record.decisionRef) })
            $artifact = $record.decisionRef
        }
        else {
            if (-not $record.Contains('deliverable') -or $record.deliverable -isnot [string] -or -not $record.deliverable) { throw 'Dispatch proof requires an exact deliverable file.' }
            $pathText = ($record.deliverable -replace '\s+\([^)]*\)\s*$', '').Trim().Trim('`')
            $artifact = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $pathText -AllowMissing
            if (-not (Test-Path -LiteralPath $artifact -PathType Leaf)) {
                $artifact = Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path (Join-Path $SquadRoot $pathText)
            }
            if (-not (Test-Path -LiteralPath $artifact -PathType Leaf) -or (Get-Item -LiteralPath $artifact).Length -eq 0) { throw 'Domain artifact is missing or empty.' }
            $artifactRelative = [IO.Path]::GetRelativePath($RepoRoot, $artifact) -replace '\\', '/'
            $roleRows = @($roster | Where-Object {
                    ($_.ContainsKey('Agent Name (Primary)') -and ($_['Agent Name (Primary)'] -ceq $record.agent -or $record.agent -cin @($_['Alternate Agents'] -split ',\s*'))) -and
                    (-not $record.Contains('role') -or $_.Role -ceq $record.role)
                })
            if ($roleRows.Count -eq 1) {
                $declared = $roleRows[0]['Deliverable Root']
                if ($declared -and $declared -notin @('-', [string][char]0x2014, '(squad state)')) {
                    $underRoot = $false
                    foreach ($alternative in ($declared -split '\s+or\s+')) {
                        $prefix = ($alternative -replace ' \((?:ADO|Jira)\)$', '').Trim('`') -replace '\\', '/'
                        if ([IO.Path]::IsPathRooted($prefix)) {
                            $prefix = [IO.Path]::GetRelativePath($RepoRoot, (Resolve-SquadRepositoryPath -RepoRoot $RepoRoot -Path $prefix -AllowMissing)) -replace '\\', '/'
                        }
                        $pattern = [regex]::Escape($prefix.TrimEnd('/')) -replace '<[^>]+>', '[^/]+'
                        if ($artifactRelative -match ('^' + $pattern + '/')) { $underRoot = $true }
                    }
                    if (-not $underRoot) { throw 'Artifact is outside its current roster Deliverable Root.' }
                }
            }
            $candidates = @($candidates | Where-Object {
                    $line = Get-EntryField $_.Groups['body'].Value 'Deliverable'
                    $stored = [regex]::Match($line, '^`?(?<path>[^`]+?)(?:`(?: \([^)]*\))?|$)').Groups['path'].Value.Trim()
                    ($stored -replace '\\', '/') -ceq ($pathText -replace '\\', '/')
                })
        }
        if ($candidates.Count -ne 1) { throw "No unique matching dispatch entry for '$($record.agent)' on turn $turn." }
        $entry = $candidates[0]
        if (-not $matchedEntries.Add($historyPath + ':' + $entry.Index)) { throw 'The same history entry cannot prove two dispatches.' }
        $blocks = @([regex]::Matches($entry.Groups['body'].Value, '(?ms)^#### Consumption\r?\n\s*\r?\n```json\r?\n(?<json>.*?)\r?\n```[ \t]*(?:\r?\n|$)'))
        if ($blocks.Count -ne 1) { throw 'The dispatch needs exactly one literal consumption block.' }
        $block = $blocks[0].Groups['json'].Value | ConvertFrom-Json -AsHashtable
        if (@($block.Keys).Count -ne 10 -or (@($block.Keys) -join ',') -cne ($consumptionKeys -join ',')) { throw 'Consumption field set/order is invalid.' }
        foreach ($key in @('internal_turns', 'input_tokens', 'cached_tokens', 'cache_write_tokens', 'output_tokens')) {
            if ($block[$key] -isnot [long] -and $block[$key] -isnot [int] -or $block[$key] -lt 0) { throw 'Consumption numbers must be nonnegative integers.' }
        }
        $body = $entry.Groups['body'].Value
        $reference = Get-EntryField $body 'Cost Preflight Ref'
        if (-not $reference) { $reference = Get-EntryField $body 'Cost Preflight Decision Ref' }
        $slot = Get-EntryField $body 'Cost Preflight Slot'
        $preflight = if ($state.currentRun.Contains('costPreflight')) { $state.currentRun.costPreflight } else { $null }
        if ($reference -or $slot -or ($preflight -and $preflight.decision -ne 'not-requested')) {
            if (-not $reference -or -not $slot) { throw 'Ceiling-admitted dispatch is missing its reference or slot.' }
            $decision = Get-Decision -Root $SquadRoot -Reference $reference
            $heading = $decision.Groups['heading'].Value
            if ($heading -notmatch ('^Cost Preflight \S+ ' + [regex]::Escape($proof.runId) + ' \S+$')) { throw 'Admission reference belongs to another run.' }
            $decisionBody = $decision.Groups['body'].Value
            if ((Get-EntryField $decisionBody 'Decision') -notin @('within-ceiling', 'approved-over-ceiling')) { throw 'Dispatch references a non-admitting decision.' }
            $permitted = @((Get-EntryField $decisionBody 'Permitted Next Dispatch Set') -split ',\s*' | ForEach-Object { $_.Trim('`') })
            if ($slot -cnotin $permitted) { throw 'Dispatch consumed an unpermitted slot.' }
            $occurrences = @(Get-Entry $allHistory | Where-Object {
                    (Get-EntryField $_.Groups['body'].Value 'Cost Preflight Slot') -ceq $slot -and
                    $_.Groups['body'].Value.Contains($reference)
                })
            if ($occurrences.Count -ne 1) { throw 'Admission slot was recorded more than once.' }
        }
        $recordConn = if ($record.Contains('connectionSnapshot') -and $null -ne $record.connectionSnapshot) { $record.connectionSnapshot } elseif ($record.Contains('connectionProvenance') -and $null -ne $record.connectionProvenance) { $record.connectionProvenance } else { $null }
        $externalDispatch = Test-IsExternalDispatchRecord -Record $record
        $recordMember = if ($record.Contains('memberName')) { [string]$record.memberName } else { '' }
        $matchingAdmission = @()
        if ($null -ne $connectionAdmission) {
            $matchingAdmission = @($connectionAdmissionDescriptors | Where-Object {
                    ([string]$_.Agent -ceq [string]$record.agent -or [string]::IsNullOrWhiteSpace([string]$_.Agent)) -and
                    ([string]::IsNullOrWhiteSpace($recordMember) -or [string]$_.MemberName -ceq $recordMember -or [string]::IsNullOrWhiteSpace([string]$_.MemberName))
                })
            if ($null -ne $recordConn -and $matchingAdmission.Count -gt 1) {
                $matchingAdmission = @($matchingAdmission | Where-Object {
                    [string]$_.Snapshot['snapshotHash'] -ceq [string]$recordConn['snapshotHash']
                })
            }
        }
        $admissionBound = $matchingAdmission.Count -gt 0
        if (($externalDispatch -or $admissionBound -or $null -ne $recordConn) -and $null -eq $connectionAdmission) {
            throw "Bound or external dispatch '$($record.agent)' requires an independent admitted connection plan or receipt."
        }
        if ($null -ne $recordConn) {
            if ($recordConn -isnot [Collections.IDictionary]) { throw "Dispatch '$($record.agent)' connectionSnapshot must be a JSON object." }
            Assert-ConnectionSnapshotMatch -Snapshot $recordConn -EntryBody $body -ContextLabel "dispatch '$($record.agent)'"
        }
        if (($externalDispatch -or $admissionBound) -and $null -eq $recordConn) {
            throw "External dispatch '$($record.agent)' is missing its admitted connectionSnapshot."
        }
        if ($null -ne $recordConn) {
            if ($matchingAdmission.Count -ne 1) {
                throw "Dispatch '$($record.agent)' does not map to one independently admitted connection snapshot."
            }
            Assert-ConnectionAdmissionMatch -Snapshot $recordConn -ExpectedSnapshot $matchingAdmission[0].Snapshot -ContextLabel "dispatch '$($record.agent)'"
        }
        $verified.Add([ordered]@{ agent = $record.agent; turn = $turn; artifact = $artifact; history = $historyPath; heading = $entry.Groups['heading'].Value })
    }
    foreach ($activeRole in $activeExpected) {
        if (-not $recordedActiveIdentities.Contains([string]$activeRole)) { throw 'activeRoles claims an unrecorded dispatch.' }
    }
    $ledger = Invoke-SquadLocalScript -Name 'Measure-SquadLedger.ps1' -Arguments @('-SquadRoot', $SquadRoot, '-Check')
    $ledgerText = ($ledger.stdout + $ledger.stderr) -replace '\x1b\[[0-9;]*[A-Za-z]', ''
    $ledgerStatus = 'PASS'
    if ($ledger.exitCode -ne 0) {
        if ($ledgerText -notmatch 'failure class: ledger-only') { throw "Ledger/history verification failed: $($ledgerText.Trim())" }
        $ledgerStatus = 'ledger-only'
        $warnings.Add($ledgerText.Trim())
    }
    elseif ($ledgerText -notmatch 'Measure-SquadLedger -Check: PASS') { throw 'Ledger returned no PASS status.' }
    $consumption = [IO.File]::ReadAllText((Join-Path $SquadRoot 'consumption.md'))
    if ($consumption -notmatch ('(?m)^# Squad Consumption Ledger \(Run: ' + [regex]::Escape($proof.runId) + '\)')) { throw 'Ledger belongs to a different run.' }
    $result = [ordered]@{ status = 'ok'; verified = $true; kind = 'squad'; squadRoot = $SquadRoot; turn = $ExpectedTurn; updated = $state.updated; dispatchEntries = $verified.Count; records = $verified.ToArray(); ledgerCheck = $ledgerStatus; warnings = $warnings.ToArray() }
    if ($null -ne $iqResult) {
        $result['iqRefs'] = $iqResult.iqRefs
        if ($iqResult.iqFeedback.Count -gt 0) { $result['iqFeedback'] = $iqResult.iqFeedback }
    }
    $result | ConvertTo-Json -Depth 8 -Compress
}
catch {
    [Console]::Error.WriteLine("Test-SquadTurnCompletion: $($_.Exception.Message)")
    exit 1
}
