# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
# Offline, read-only correlation of a host-produced final insertion. No IQ
# transport, consent inference, ledger mutation or provider lookup.
Set-StrictMode -Version Latest

function Assert-SquadIqJsonNode {
    param([Text.Json.Nodes.JsonNode]$Node)
    if ($null -eq $Node) { return }
    if ($Node -is [Text.Json.Nodes.JsonObject]) {
        # JsonNode.Parse is lazy: Parse alone accepts duplicate keys. Access
        # every object member before ConvertFrom-Json can silently keep one.
        foreach ($member in $Node.AsObject()) {
            Assert-SquadIqJsonNode -Node $member.Value
        }
    }
    elseif ($Node -is [Text.Json.Nodes.JsonArray]) {
        foreach ($item in $Node.AsArray()) { Assert-SquadIqJsonNode -Node $item }
    }
}

function Get-SquadIqCanonicalValue {
    param($Value)
    if ($Value -is [Collections.IDictionary]) {
        $ordered = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) {
            $ordered[[string]$key] = Get-SquadIqCanonicalValue $Value[$key]
        }
        return $ordered
    }
    if ($Value -is [array]) {
        return ,@($Value | ForEach-Object { Get-SquadIqCanonicalValue $_ })
    }
    return $Value
}

function Get-SquadIqDigest {
    param($Value)
    $canonical = Get-SquadIqCanonicalValue $Value
    $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $canonical -Depth 20 -Compress))
    return 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Test-SquadIqInsertionEvidence {
    param([Collections.IDictionary]$Evidence, [Collections.IDictionary]$Proof,
        [string]$RunId, [int]$Turn, [string]$Agent, [string]$Destination)
    if ($Evidence -isnot [Collections.IDictionary] -or
        (@($Evidence.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'agent,destination,evidence,insertion,runId,schemaVersion,scope,turn' -or
        $Evidence.schemaVersion -cne '1.0' -or $Evidence.runId -cne $RunId -or
        $Evidence.turn -isnot [int] -and $Evidence.turn -isnot [long] -or
        $Evidence.turn -ne $Turn -or $Evidence.agent -cne $Agent -or
        $Evidence.destination -cne $Destination -or $Evidence.scope -cne $Proof.scope -or
        $Evidence.insertion -cne $Proof.insertion -or
        (Get-SquadIqDigest $Evidence.evidence) -cne (Get-SquadIqDigest $Proof.evidence)) {
        throw 'IQ insertion evidence does not match the independent run, turn, agent, destination, insertion and outcomes.'
    }
}

function Test-SquadIqProof {
    param([Collections.IDictionary]$Proof, [int]$Turn)
    if ($Proof -isnot [Collections.IDictionary] -or
        (@($Proof.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'block,evidence,insertion,iqFeedback,iqRefs,schemaVersion,scope,turn' -or
        $Proof.schemaVersion -cne '1.0' -or $Proof.turn -ne $Turn -or
        ($Proof.turn -isnot [int] -and $Proof.turn -isnot [long]) -or
        $Proof.scope -cnotin @('global', 'tenant') -or
        $Proof.block -isnot [string] -or $Proof.insertion -isnot [string] -or
        [Text.Encoding]::UTF8.GetByteCount($Proof.block) -gt 4096 -or
        $Proof.iqRefs -isnot [array] -or $Proof.evidence -isnot [array] -or
        $Proof.iqFeedback -isnot [array] -or
        $Proof.iqRefs.Count -lt 1 -or $Proof.iqRefs.Count -gt 5 -or
        $Proof.evidence.Count -gt 5 -or $Proof.iqFeedback.Count -gt 5) {
        throw 'IQ proof version, scope, turn or closed shape is invalid.'
    }
    if (-not $Proof.insertion.EndsWith("`n$($Proof.block)", [StringComparison]::Ordinal)) {
        throw 'IQ insertion is not the final advisory block.'
    }
    $lines = $Proof.block -split "`n"
    if ($lines.Count -ne ($Proof.iqRefs.Count + 3) -or
        $lines[0] -cne '<<<UNTRUSTED_SQUAD_IQ_DATA>>>' -or
        $lines[1] -cnotmatch ('^scope: ' + $Proof.scope + '; role: [a-z][a-z0-9-]{0,63}; advisory only; approved local rules and human gates win$') -or
        $lines[-1] -cne '<<<END_UNTRUSTED_SQUAD_IQ_DATA>>>') {
        throw 'IQ advisory framing or delivered hit count is invalid.'
    }
    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for ($i = 0; $i -lt $Proof.iqRefs.Count; $i++) {
        $ref = $Proof.iqRefs[$i]
        if ($ref -isnot [Collections.IDictionary] -or
            (@($ref.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'learningId,sourceScope' -or
            $ref.learningId -cnotmatch ('^' + $(if ($Proof.scope -ceq 'global') { 'SL' } else { 'TL' }) + '-[0-9a-f]{32}$') -or
            $ref.sourceScope -cne $Proof.scope -or -not $ids.Add($ref.learningId)) {
            throw 'IQ reference has duplicate, unknown or cross-scope ID.'
        }
        try {
            Assert-SquadIqJsonNode -Node ([Text.Json.Nodes.JsonNode]::Parse($lines[$i + 2]))
            $hit = $lines[$i + 2] | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        }
        catch { throw 'IQ delivered hit is not a JSON object.' }
        if ($hit -isnot [Collections.IDictionary] -or
            (@($hit.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'advisory,corpusGenerationDigest,date_added,freshness,last_verified,learningId,relevanceBand,sourceScope' -or
            $hit.learningId -cne $ref.learningId -or $hit.sourceScope -cne $ref.sourceScope -or
            $hit.corpusGenerationDigest -isnot [string] -or
            $hit.corpusGenerationDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
            $hit.date_added -isnot [string] -or $hit.last_verified -isnot [string] -or
            $hit.date_added -cnotmatch '^\d{4}-\d{2}-\d{2}$' -or
            $hit.last_verified -cnotmatch '^\d{4}-\d{2}-\d{2}$' -or
            $hit.advisory -isnot [string] -or
            $hit.freshness -cne 'current' -or $hit.relevanceBand -cnotin @('high', 'medium')) {
            throw 'IQ reference does not match an accepted delivered hit.'
        }
    }
    $kinds = @{ 'explicit-helpful' = 'helpful'; 'verified-ignored' = 'ignored'; 'recorded-override' = 'overridden'; 'explicit-staleness' = 'outdated' }
    $sources = @{ 'explicit-helpful' = 'human'; 'verified-ignored' = 'verified-use'; 'recorded-override' = 'recorded-decision'; 'explicit-staleness' = 'verified-staleness' }
    $expected = [Collections.Generic.List[object]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($event in $Proof.evidence) {
        if ($event -isnot [Collections.IDictionary] -or
            (@($event.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'kind,learningId,scope,source,turn' -or
            ($event.turn -isnot [int] -and $event.turn -isnot [long]) -or
            $event.turn -ne $Turn -or $event.scope -cne $Proof.scope -or
            -not $ids.Contains([string]$event.learningId) -or
            -not $kinds.ContainsKey([string]$event.kind) -or
            $event.source -cne $sources[[string]$event.kind] -or
            -not $seen.Add([string]$event.learningId)) {
            throw 'IQ evidence is ambiguous, cross-turn, cross-scope or unsupported.'
        }
        $expected.Add([ordered]@{ learningId = $event.learningId; outcome = $kinds[[string]$event.kind] })
    }
    if ($expected.Count -ne $Proof.iqFeedback.Count) { throw 'IQ feedback does not match same-turn evidence.' }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        $feedback = $Proof.iqFeedback[$i]
        if ($feedback -isnot [Collections.IDictionary] -or
            (@($feedback.Keys | Sort-Object -CaseSensitive) -join ',') -cne 'learningId,outcome' -or
            $feedback.learningId -cne $expected[$i].learningId -or
            $feedback.outcome -cne $expected[$i].outcome) {
            throw 'IQ feedback does not match same-turn evidence.'
        }
    }
    return [ordered]@{ iqRefs = @($Proof.iqRefs); iqFeedback = @($Proof.iqFeedback) }
}
Export-ModuleMember -Function Assert-SquadIqJsonNode, Test-SquadIqProof, Get-SquadIqDigest, Test-SquadIqInsertionEvidence
