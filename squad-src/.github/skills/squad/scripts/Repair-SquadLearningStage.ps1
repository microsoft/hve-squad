#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
<#
.SYNOPSIS
    Cold, bounded recovery of a failed secondary candidate stage.
.DESCRIPTION
    Requires a failed-stage primary receipt and its original payload. Rechecks
    the committed local verdict or handoff and independently verified fix or
    accepted-correction evidence under the shared writer lock. Never replays
    a primary writer or trusts unverified review prose.
#>
param(
    [Parameter(Mandatory)][string]$SquadRoot,
    [Parameter(Mandatory)][string]$ReceiptPath,
    [Parameter(Mandatory)][string]$PayloadPath,
    [ValidateRange(1, 120)][int]$LockTimeoutSeconds = 30
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force
. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1')

function Read-RecoveryJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or
        ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-Item -LiteralPath $Path).Length -gt 65536) { throw 'unavailable-input' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    $json = [Text.Json.JsonDocument]::Parse($text)
    try { Assert-RecoveryJsonKey $json.RootElement } finally { $json.Dispose() }
    $result = ConvertFrom-Json -InputObject $text -AsHashtable -Depth 20
    if ($result -is [Collections.IDictionary] -and $result.Contains('timestamp')) {
        $node = [Text.Json.Nodes.JsonNode]::Parse($text)
        if ($null -ne $node['timestamp']) { $result.timestamp = $node['timestamp'].GetValue[string]() }
    }
    return $result
}
function Assert-RecoveryJsonKey {
    param([Text.Json.JsonElement]$Element)
    if ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $seen.Add($property.Name)) { throw 'invalid-input' }
            Assert-RecoveryJsonKey $property.Value
        }
    }
    elseif ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
        foreach ($item in $Element.EnumerateArray()) { Assert-RecoveryJsonKey $item }
    }
}
function Read-RecoveryTail {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or
        ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'event-unverified' }
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $size = [int][Math]::Min(65536, $stream.Length)
        [void]$stream.Seek(-$size, [IO.SeekOrigin]::End)
        $buffer = [byte[]]::new($size)
        $read = $stream.Read($buffer, 0, $size)
        return [Text.UTF8Encoding]::new($false, $true).GetString($buffer, 0, $read)
    } finally { $stream.Dispose() }
}
function Get-RecoveryOrigin {
    param($Payload, [string]$StoredMode)
    $origin = if ($Payload.Contains('learningOriginMode')) { $Payload.learningOriginMode } else { $StoredMode }
    if ($origin -cnotin @('interactive', 'autonomous', 'autopilot', 'watch', 'cloud')) { $origin = 'autonomous' }
    if ($origin -eq 'interactive' -and $StoredMode -in @('autonomous', 'autopilot')) { $origin = $StoredMode }
    if ($env:SQUAD_WATCH_RUN_ID) { $origin = 'watch' }
    elseif ($env:GITHUB_ACTIONS -or $env:COPILOT_CLOUD_AGENT) { $origin = 'cloud' }
    return $origin
}
function Get-RecoveryCanonicalPath {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $root = [IO.Path]::GetPathRoot($full)
    $current = $root
    foreach ($part in @($full.Substring($root.Length) -split '[\\/]' | Where-Object { $_ })) {
        $candidate = Join-Path $current $part
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction SilentlyContinue
        if ($null -eq $item) { $current = $candidate; continue }
        $current = $item.FullName
        $target = $item.ResolveLinkTarget($true)
        if ($null -ne $target) { $current = Get-RecoveryCanonicalPath $target.FullName }
    }
    return $current.TrimEnd('\', '/')
}
function Assert-RecoveryHandoffEvidence {
    param([string]$Scribe, [long]$Turn, [string]$RunId, $Evidence)
    # A tail that misses the committed entry or contains competing entries is
    # not proof. Only evidence from this exact section can authorize staging.
    $headings = @([regex]::Matches($Scribe, '(?m)^### \d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d) Coordinator hand-off, turn ' +
        [regex]::Escape([string]$Turn) + '\r?$'))
    if ($headings.Count -ne 1) { throw 'event-unverified' }
    $start = $headings[0].Index
    $next = [regex]::Match($Scribe.Substring($start + $headings[0].Length), '(?m)^### ')
    $section = if ($next.Success) {
        $Scribe.Substring($start, $headings[0].Length + $next.Index)
    } else { $Scribe.Substring($start) }
    if (@([regex]::Matches($section, '(?m)^\* Turn: ' + [regex]::Escape([string]$Turn) + '\r?$')).Count -ne 1 -or
        @([regex]::Matches($section, '(?m)^\* Learning Run ID: ' + [regex]::Escape($RunId) + '\r?$')).Count -ne 1 -or
        @([regex]::Matches($section, '(?m)^\* Learning (?:Fix|Acceptance) Evidence:')).Count -ne 1) {
        throw 'event-unverified'
    }
    $label = if ($Evidence.kind -ceq 'verified-fix') { 'Fix' } else { 'Acceptance' }
    $markers = @([regex]::Matches($section, '(?m)^\* Learning ' + $label + ' Evidence: (?<json>\{[^\r\n]+\})\r?$'))
    if ($markers.Count -ne 1) { throw 'event-unverified' }
    try {
        $text = $markers[0].Groups['json'].Value
        $document = [Text.Json.JsonDocument]::Parse($text)
        try {
            if ($document.RootElement.ValueKind -ne [Text.Json.JsonValueKind]::Object) { throw 'event-unverified' }
            Assert-RecoveryJsonKey $document.RootElement
        } finally { $document.Dispose() }
        $bound = ConvertFrom-Json -AsHashtable -InputObject $text -Depth 20
        if ($bound -isnot [Collections.IDictionary] -or $bound.Count -ne $Evidence.Count) { throw 'event-unverified' }
        foreach ($key in $Evidence.Keys) {
            if (-not $bound.Contains($key) -or
                [string]$bound[$key] -cne [string]$Evidence[$key] -or
                $bound[$key].GetType() -ne $Evidence[$key].GetType()) { throw 'event-unverified' }
        }
    } catch { throw 'event-unverified' }
}

$lock = $null
$phase = 'preflight'
try {
    $SquadRoot = Get-RecoveryCanonicalPath $SquadRoot
    if (-not (Test-Path -LiteralPath (Join-Path $SquadRoot 'team.md') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $SquadRoot 'state.json') -PathType Leaf) -or
        (Test-Path -LiteralPath (Join-Path $SquadRoot 'federation.md'))) { throw 'unsupported-root' }
    $receipt = Read-RecoveryJson $ReceiptPath
    $payload = Read-RecoveryJson $PayloadPath
    if ($receipt.status -cne 'written' -or $receipt.learningExtensionVersion -cne '1.0' -or
        $receipt.learningStage.schemaVersion -cne '1.0' -or
        $receipt.learningStage.status -cne 'failed' -or
        ($receipt.Contains('pendingCandidates') -and
            ($receipt.pendingCandidates -isnot [array] -or $receipt.pendingCandidates.Count -ne 0))) { throw 'invalid-receipt' }
    $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($SquadRoot.ToLowerInvariant()))).Substring(0, 16)
    $deadline = [DateTime]::UtcNow.AddSeconds($LockTimeoutSeconds)
    do {
        try { $lock = [IO.FileStream]::new((Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
        catch [IO.IOException] {
            if ([DateTime]::UtcNow -gt $deadline) { throw 'lock-unavailable' }
            Start-Sleep -Milliseconds 100
        }
    } while ($null -eq $lock)
    $mode = (Read-RecoveryJson (Join-Path $SquadRoot 'state.json')).mode
    if ($receipt.Contains('kind') -and $receipt.kind -ceq 'council' -and
        $payload.Contains('kind') -and $payload.kind -ceq 'council') {
        $phase = 'verdict-receipt'
        if ($receipt.label -cnotin @('Stop', 'Go-With-Conditions') -or
            $receipt.topicId -cne $payload.topicId -or
            $payload.topicId -cnotmatch '^[a-z0-9][a-z0-9-]*$' -or
            $receipt.timestamp -isnot [string] -or
            $receipt.timestamp -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$') { throw 'event-unverified' }
        $normalized = $SquadRoot.Replace('\', '/')
        $index = $normalized.IndexOf('/.copilot-tracking/', [StringComparison]::OrdinalIgnoreCase)
        $decisionPath = if ($index -ge 0) { $normalized.Substring($index + 1) + '/decisions.md' } else { 'decisions.md' }
        $heading = "Council Verdict $($receipt.timestamp) $($receipt.topicId)"
        $anchor = (($heading.ToLowerInvariant() -replace '[^\p{L}\p{Nd}_ -]', '') -replace ' +', '-')
        $phase = 'verdict-anchor'
        if ($receipt.decisionRef -cne "$decisionPath#$anchor" -or $receipt.path -cne $decisionPath) { throw 'event-unverified' }
        $phase = 'verdict-entry'
        $body = Read-RecoveryTail (Join-Path $SquadRoot 'decisions.md')
        $match = [regex]::Match($body, '(?ms)^## ' + [regex]::Escape($heading) + '\r?\n(?<entry>.*?)(?=^## |\z)')
        if (-not $match.Success -or $match.Groups['entry'].Value -cnotmatch '(?m)^\* Verdict: ' + [regex]::Escape($receipt.label) + '\r?$') { throw 'event-unverified' }
        $findings = @($payload.findings)
        $stop = @($findings | Where-Object { $_.verdict -eq 'Block' -or $_.risk -eq 'High' -or @($_.blockingIssues).Count -gt 0 }).Count -gt 0
        $conditional = @($findings | Where-Object { $_.verdict -eq 'Conditional' -or @($_.conditions).Count -gt 0 }).Count -gt 0
        $label = if ($stop) { 'Stop' } elseif ($conditional) { 'Go-With-Conditions' } else { 'Go' }
        if ($label -cne $receipt.label) { throw 'event-unverified' }
        $phase = 'verdict-finding'
        $signal = $null; $role = $null; $kind = $null
        foreach ($finding in $findings) {
            if ($label -eq 'Stop' -and ($finding.verdict -eq 'Block' -or $finding.risk -eq 'High' -or @($finding.blockingIssues).Count)) {
                if (@($finding.blockingIssues).Count) { $signal = $finding.blockingIssues[0] }
                elseif (@($finding.conditions).Count) { $signal = $finding.conditions[0] }
                $kind = 'stop'
            }
            elseif ($label -eq 'Go-With-Conditions' -and @($finding.conditions).Count) {
                $signal = $finding.conditions[0]; $kind = 'condition'
            }
            if ($signal) { $role = $finding.role; break }
        }
        if (-not $signal -or $role -cnotmatch '^[a-z][a-z0-9-]*$' -or
            -not (Test-SquadLearningText -Text $signal).safe -or
            $match.Groups['entry'].Value -cnotmatch '(?m)^\| ' + [regex]::Escape($role) + ' \|.*' + [regex]::Escape($signal) + '.*\|\r?$') { throw 'event-unverified' }
        $stage = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind verdict -SignalKind $kind `
            -OwnerRole $role -OriginMode (Get-RecoveryOrigin $payload $mode) -EvidenceText $signal `
            -EventIdentity "$($receipt.decisionRef)|$role"
    }
    elseif ($receipt.Contains('turn') -and $payload.Contains('learningEvidence') -and $null -ne $payload.learningEvidence) {
        $phase = 'handoff-evidence'
        $turn = 0L
        if (-not [long]::TryParse([string]$receipt.turn, [ref]$turn) -or $turn -lt 1 -or
            $payload.runId -cnotmatch '^[A-Za-z0-9._:-]+$' -or
            ($payload.Contains('turn') -and [string]$payload.turn -cne [string]$turn) -or
            $payload.learningEvidence.kind -cnotin @('verified-fix', 'accepted-correction')) { throw 'event-unverified' }
        $kind = $payload.learningEvidence.kind
        $accepted = if ($kind -eq 'accepted-correction') {
            Test-SquadLearningAcceptanceEvidence -SquadRoot $SquadRoot -Evidence $payload.learningEvidence
        } else { $null }
        if (($kind -eq 'verified-fix' -and -not (Test-SquadLearningFixEvidence -SquadRoot $SquadRoot -Evidence $payload.learningEvidence)) -or
            ($kind -eq 'accepted-correction' -and $null -eq $accepted)) { throw 'event-unverified' }
        $scribe = Read-RecoveryTail (Join-Path $SquadRoot 'history/Squad Scribe.md')
        $phase = 'handoff-history'
        Assert-RecoveryHandoffEvidence -Scribe $scribe -Turn $turn -RunId $payload.runId -Evidence $payload.learningEvidence
        $ledger = Read-RecoveryTail (Join-Path $SquadRoot 'consumption.md')
        $phase = 'handoff-ledger'
        if (@([regex]::Matches($ledger, '(?m)^# Squad Consumption Ledger \(Run: ' +
            [regex]::Escape($payload.runId) + '\)\r?$')).Count -ne 1) { throw 'event-unverified' }
        if ($kind -eq 'verified-fix') {
            $stage = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind handoff -SignalKind verified-fix `
                -OwnerRole 'developer' -OriginMode (Get-RecoveryOrigin $payload $mode) -EvidenceText 'test' `
                -EventIdentity "$($payload.runId)|$turn|$($payload.learningEvidence.checkId)"
        }
        else {
            $stage = Invoke-SquadLearningStage -SquadRoot $SquadRoot -SourceKind review-correction -SignalKind accepted-correction `
                -OwnerRole $payload.learningEvidence.ownerRole -OriginMode (Get-RecoveryOrigin $payload $mode) `
                -EvidenceText $accepted.topicId -EventIdentity $payload.learningEvidence.eventIdentity `
                -LearningEvidence $payload.learningEvidence
        }
    }
    else { throw 'unsupported-event' }
    [ordered]@{ schemaVersion = '1.0'; status = $stage.learningStage.status
        reasonCode = $stage.learningStage.reasonCode; pendingCandidates = @($stage.pendingCandidates) } |
        ConvertTo-Json -Compress -Depth 4
    if ($stage.learningStage.status -eq 'failed') { exit 2 }
}
catch {
    if ($_.Exception.Message -cin @('unavailable-input', 'invalid-input', 'invalid-receipt',
            'event-unverified', 'unsupported-event', 'lock-unavailable', 'unsupported-root')) {
        Write-Verbose "Recovery refusal at $phase`: $($_.Exception.Message)"
    }
    else { Write-Verbose "Recovery refusal type: $($_.Exception.GetType().Name)" }
    [Console]::Error.WriteLine('Repair-SquadLearningStage: recovery refused; primary records were not replayed or modified.')
    exit 2
}
finally { if ($null -ne $lock) { $lock.Dispose() } }
