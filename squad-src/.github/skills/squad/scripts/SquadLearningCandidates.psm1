# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1')

function Assert-LearningKeys {
    param($Object, [string[]]$Keys)
    if ($Object -isnot [Collections.IDictionary] -or
        @($Object.Keys).Count -ne $Keys.Count -or
        @($Object.Keys | Where-Object { $_ -cnotin $Keys }).Count) {
        throw 'candidate-invalid'
    }
}

function Test-LearningJsonKeys {
    param([Text.Json.JsonElement]$Element)
    if ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $seen.Add($property.Name)) { throw 'candidate-invalid' }
            Test-LearningJsonKeys $property.Value
        }
    }
    elseif ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
        foreach ($item in $Element.EnumerateArray()) { Test-LearningJsonKeys $item }
    }
}

function Test-LearningUtc {
    param($Value)
    if ($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') { throw 'candidate-invalid' }
    $parsed = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParseExact($Value, "yyyy-MM-dd'T'HH:mm:ss'Z'",
            [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
        throw 'candidate-invalid'
    }
    return $parsed
}

function Read-SquadLearningCandidateState {
    param([Parameter(Mandatory)][string]$SquadRoot)
    $path = Join-Path $SquadRoot 'learning-candidates.json'
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or
        ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'candidate-invalid' }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -gt 131072 -or $bytes.Length -eq 0) { throw 'candidate-invalid' }
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    $json = [Text.Json.JsonDocument]::Parse($text)
    try { Test-LearningJsonKeys $json.RootElement } finally { $json.Dispose() }
    $state = ConvertFrom-Json -InputObject $text -AsHashtable -Depth 20
    # ConvertFrom-Json coerces ISO strings to DateTime and JSON integers to Int64
    # on supported hosts; validate and retain exact wire strings from JsonNode.
    $node = [Text.Json.Nodes.JsonNode]::Parse($text)
    $state.updatedAt = $node['updatedAt'].GetValue[string]()
    for ($i = 0; $i -lt $state.seenSignals.Count; $i++) {
        $state.seenSignals[$i].expiresAt = $node['seenSignals'][$i]['expiresAt'].GetValue[string]()
    }
    for ($i = 0; $i -lt $state.candidates.Count; $i++) {
        foreach ($field in @('capturedAt', 'expiresAt', 'surfacedAt', 'dismissedAt')) {
            if ($null -ne $node['candidates'][$i][$field]) {
                $state.candidates[$i][$field] = $node['candidates'][$i][$field].GetValue[string]()
            }
        }
    }
    Assert-LearningKeys $state @('schemaVersion', 'generation', 'updatedAt', 'keyId', 'watermarks', 'seenSignals', 'candidates')
    if ($state.schemaVersion -cne '1.0' -or
        $state.generation -isnot [long] -or $state.generation -lt 0 -or $state.generation -gt [int]::MaxValue -or
        $state.keyId -cnotmatch '^[0-9a-f]{32}$') { throw 'candidate-invalid' }
    $null = Test-LearningUtc $state.updatedAt
    foreach ($field in @('watermarks', 'seenSignals', 'candidates')) {
        if ($state[$field] -isnot [array]) { throw 'candidate-invalid' }
    }
    if ($state.watermarks.Count -gt 32 -or $state.seenSignals.Count -gt 64 -or $state.candidates.Count -gt 64) { throw 'candidate-invalid' }
    $kinds = @('verdict', 'handoff', 'review-correction', 'memory', 'portable-wiki')
    $digests = @{}
    foreach ($watermark in $state.watermarks) {
        Assert-LearningKeys $watermark @('sourceKind', 'cursor', 'eventKey')
        if ($watermark.sourceKind -cnotin $kinds -or $watermark.cursor -isnot [long] -or $watermark.cursor -lt 0 -or $watermark.cursor -gt [int]::MaxValue -or
            $watermark.eventKey -cnotmatch '^hmac-sha256:[0-9a-f]{64}$' -or $digests.ContainsKey($watermark.sourceKind)) { throw 'candidate-invalid' }
        $digests[$watermark.sourceKind] = $true
    }
    $digests = @{}
    foreach ($seen in $state.seenSignals) {
        Assert-LearningKeys $seen @('dedupeKey', 'expiresAt')
        if ($seen.dedupeKey -cnotmatch '^hmac-sha256:[0-9a-f]{64}$' -or $digests.ContainsKey($seen.dedupeKey)) { throw 'candidate-invalid' }
        $null = Test-LearningUtc $seen.expiresAt
        $digests[$seen.dedupeKey] = $true
    }
    $ids = @{}; $events = @{}
    foreach ($candidate in $state.candidates) {
        Assert-LearningKeys $candidate @('id', 'dedupeKey', 'eventKey', 'sourceKind', 'signalKind', 'ownerRole', 'originMode',
            'trigger', 'rule', 'preview', 'capturedAt', 'expiresAt', 'status', 'surfacedAt', 'dismissedAt')
        if (([Text.Encoding]::UTF8.GetByteCount(($candidate | ConvertTo-Json -Compress -Depth 5))) -gt 1536 -or
            $candidate.id -cnotmatch '^lc-[0-9a-f]{32}$' -or $ids.ContainsKey($candidate.id) -or
            $candidate.eventKey -cnotmatch '^hmac-sha256:[0-9a-f]{64}$' -or $events.ContainsKey($candidate.eventKey) -or
            $candidate.dedupeKey -cnotmatch '^hmac-sha256:[0-9a-f]{64}$' -or $digests.ContainsKey($candidate.dedupeKey) -or
            $candidate.sourceKind -cnotin $kinds -or $candidate.signalKind -cnotin @('stop', 'condition', 'verified-fix', 'accepted-correction') -or
            $candidate.ownerRole -cnotmatch '^[a-z][a-z0-9-]{0,63}$' -or
            $candidate.originMode -cnotin @('interactive', 'autonomous', 'autopilot', 'watch', 'cloud') -or
            $candidate.status -cnotin @('staged', 'dismissed', 'promoted', 'expired')) { throw 'candidate-invalid' }
        foreach ($field in @('trigger', 'rule', 'preview')) {
            $limit = if ($field -eq 'trigger') { 160 } else { 512 }
            if (-not (Test-SquadLearningText -Text $candidate[$field] -MaxBytes $limit).safe) { throw 'candidate-invalid' }
        }
        $captured = Test-LearningUtc $candidate.capturedAt
        $expires = Test-LearningUtc $candidate.expiresAt
        if ($expires -le $captured -or $expires -gt $captured.AddDays(30)) { throw 'candidate-invalid' }
        foreach ($field in @('surfacedAt', 'dismissedAt')) {
            if ($null -ne $candidate[$field]) { $null = Test-LearningUtc $candidate[$field] }
        }
        $ids[$candidate.id] = $true; $events[$candidate.eventKey] = $true; $digests[$candidate.dedupeKey] = $true
    }
    return $state
}

function Test-SquadLearningCandidateState {
    param([Parameter(Mandatory)][string]$SquadRoot)
    try {
        $state = Read-SquadLearningCandidateState -SquadRoot $SquadRoot
        if ($null -eq $state) { return [pscustomobject]@{ status = 'absent'; reasonCode = $null } }
        return [pscustomobject]@{ status = 'valid'; reasonCode = $null }
    }
    catch { return [pscustomobject]@{ status = 'invalid'; reasonCode = 'candidate-invalid' } }
}

function Get-LearningPrivateKey {
    param([string]$SquadRoot, [switch]$ExistingOnly)
    $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($SquadRoot.ToLowerInvariant()))).ToLowerInvariant()
    $base = [Environment]::GetFolderPath('LocalApplicationData')
    if (-not $base) { $base = Join-Path $HOME '.local/share' }
    $directory = Join-Path $base 'hve-squad/private-learnings'
    if ($ExistingOnly -and -not (Test-Path -LiteralPath $directory -PathType Container)) { throw 'key-unavailable' }
    [void][IO.Directory]::CreateDirectory($directory)
    if (-not $IsWindows -and -not $ExistingOnly) { [IO.File]::SetUnixFileMode($directory, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute) }
    $path = Join-Path $directory "$digest.key"
    if (Test-Path -LiteralPath $path) {
        if (((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'key-unavailable' }
        if (-not $IsWindows) {
            $mode = [IO.File]::GetUnixFileMode($path)
            if (($mode -band (-bnot ([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite))) -ne 0) { throw 'key-unavailable' }
        }
        $stored = [IO.File]::ReadAllBytes($path)
    }
    else {
        if ($ExistingOnly) { throw 'key-unavailable' }
        $raw = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
        $stored = if ($IsWindows) {
            [Security.Cryptography.ProtectedData]::Protect($raw, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        } else { $raw }
        try {
            $stream = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            try { $stream.Write($stored, 0, $stored.Length) } finally { $stream.Dispose() }
            if (-not $IsWindows) { [IO.File]::SetUnixFileMode($path, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite) }
        }
        catch [IO.IOException] { $stored = [IO.File]::ReadAllBytes($path) }
    }
    $key = if ($IsWindows) {
        [Security.Cryptography.ProtectedData]::Unprotect($stored, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    } else { $stored }
    if ($key.Length -ne 32) { throw 'key-unavailable' }
    return ,$key
}

function Get-LearningDigest {
    param([byte[]]$Key, [string]$Value)
    'hmac-sha256:' + [Convert]::ToHexString([Security.Cryptography.HMACSHA256]::HashData($Key, [Text.Encoding]::UTF8.GetBytes($Value))).ToLowerInvariant()
}

function Write-LearningState {
    param([string]$SquadRoot, $State)
    $path = Join-Path $SquadRoot 'learning-candidates.json'
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($State | ConvertTo-Json -Depth 8 -Compress))
    if ($bytes.Length -gt 131072) { throw 'candidate-capacity' }
    $temporary = Join-Path $SquadRoot ('.learning-candidates.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $bytes)
        [IO.File]::Move($temporary, $path, $true)
    }
    finally { if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force } }
}

function Get-LearningCheckOutcome {
    # One named check's outcome in a bounded runner result: NUnit 3 (Passed or
    # Failed), NUnit 2.5 such as Pester (Success, Failure or Error), or JUnit
    # such as pytest, Jest or Surefire (a failure or error child fails it and a
    # skipped child never counts). The first matching check decides.
    param([string]$Path, [string]$CheckId)
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create($Path, $settings)
    try {
        while ($reader.Read()) {
            if ($reader.NodeType -ne [Xml.XmlNodeType]::Element) { continue }
            if ($reader.LocalName -ceq 'test-case' -and
                ($reader.GetAttribute('name') -ceq $CheckId -or $reader.GetAttribute('fullname') -ceq $CheckId)) {
                $result = $reader.GetAttribute('result')
                if ($result -cin @('Passed', 'Success')) { return 'Passed' }
                if ($result -cin @('Failed', 'Failure', 'Error')) { return 'Failed' }
                return ''
            }
            if ($reader.LocalName -ceq 'testcase') {
                $name = $reader.GetAttribute('name')
                $class = $reader.GetAttribute('classname')
                if ($name -cne $CheckId -and (-not $class -or "$class.$name" -cne $CheckId)) { continue }
                if ($reader.IsEmptyElement) { return 'Passed' }
                $depth = $reader.Depth
                $outcome = 'Passed'
                while ($reader.Read() -and $reader.Depth -gt $depth) {
                    if ($reader.NodeType -eq [Xml.XmlNodeType]::Element -and $reader.Depth -eq $depth + 1) {
                        if ($reader.LocalName -cin @('failure', 'error')) { $outcome = 'Failed' }
                        elseif ($reader.LocalName -ceq 'skipped') { return '' }
                    }
                }
                return $outcome
            }
        }
        return ''
    } finally { $reader.Dispose() }
}

function Test-SquadLearningFixEvidence {
    # Independently inspect two bounded local test-runner artifacts, not handoff prose.
    param([string]$SquadRoot, $Evidence)
    try {
        Assert-LearningKeys $Evidence @('schemaVersion', 'kind', 'checkId', 'failureResult', 'successResult')
        if ($Evidence.schemaVersion -cne '1.0' -or $Evidence.kind -cne 'verified-fix' -or
            $Evidence.checkId -isnot [string] -or
            -not (Test-SquadLearningText -Text $Evidence.checkId -MaxBytes 160).safe) { return $false }
        $root = [IO.Path]::GetFullPath($SquadRoot).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $results = [Collections.Generic.List[string]]::new()
        foreach ($relative in @($Evidence.failureResult, $Evidence.successResult)) {
            # Only the root's evidence/ folder counts: Git ignores it and Watch never publishes it.
            if ($relative -isnot [string] -or $relative -notmatch '^[a-zA-Z0-9._/-]+$' -or $relative.Contains('..') -or
                -not $relative.StartsWith('evidence/', [StringComparison]::Ordinal) -or
                [IO.Path]::IsPathRooted($relative)) { return $false }
            $path = [IO.Path]::GetFullPath((Join-Path $SquadRoot $relative))
            if (-not $path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -or
                -not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -gt 65536) { return $false }
            $parent = Split-Path -Parent $path
            while ($parent.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
                if (((Get-Item -LiteralPath $parent -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
                $parent = Split-Path -Parent $parent
            }
            if (((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
            $results.Add((Get-LearningCheckOutcome -Path $path -CheckId $Evidence.checkId))
        }
        $failure = (Get-Item -LiteralPath (Join-Path $SquadRoot $Evidence.failureResult)).LastWriteTimeUtc
        $success = (Get-Item -LiteralPath (Join-Path $SquadRoot $Evidence.successResult)).LastWriteTimeUtc
        return $results[0] -ceq 'Failed' -and $results[1] -ceq 'Passed' -and $failure -lt $success
    } catch { return $false }
}

function Get-SquadLearningReviewArtifact {
    param([string]$SquadRoot, [string]$ReviewRef)
    $normalized = [IO.Path]::GetFullPath($SquadRoot).TrimEnd('\', '/').Replace('\', '/')
    $match = [regex]::Match($normalized, '(?i)^(?<repo>.+)/\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?$')
    if (-not $match.Success -or $ReviewRef -isnot [string] -or
        $ReviewRef -cnotmatch '^\.copilot-tracking/reviews/(?:[A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+\.md$') { throw 'evidence-invalid' }
    $repo = $match.Groups['repo'].Value
    if ((Get-Item -LiteralPath $repo -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'evidence-invalid' }
    $current = $repo
    foreach ($part in $ReviewRef.Split('/')) {
        if ($part -in @('.', '..') -or -not $part) { throw 'evidence-invalid' }
        $current = Join-Path $current $part
        $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'evidence-invalid' }
    }
    if (-not (Test-Path -LiteralPath $current -PathType Leaf)) { throw 'evidence-invalid' }
    $actual = [IO.Path]::GetRelativePath($repo, (Get-Item -LiteralPath $current).FullName).Replace('\', '/')
    if ($actual -cne $ReviewRef) { throw 'evidence-invalid' }
    $bytes = [IO.File]::ReadAllBytes($current)
    if ($bytes.Length -eq 0 -or $bytes.Length -gt 65536 -or
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xef -and $bytes[1] -eq 0xbb -and $bytes[2] -eq 0xbf)) { throw 'evidence-invalid' }
    $null = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    [pscustomobject]@{
        path = $current
        digest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        decisionPath = $normalized.Substring($repo.Length + 1) + '/decisions.md'
    }
}

function Test-SquadLearningAcceptanceEvidence {
    param([string]$SquadRoot, $Evidence, [long]$LedgerOffset = -1)
    try {
        Assert-LearningKeys $Evidence @('schemaVersion', 'kind', 'decisionRef', 'reviewRef',
            'correctionDigest', 'ownerRole', 'turn', 'eventIdentity')
        if ($Evidence.schemaVersion -cne '1.0' -or $Evidence.kind -cne 'accepted-correction' -or
            $Evidence.ownerRole -cnotmatch '^[a-z][a-z0-9-]{0,63}$' -or
            $Evidence.turn -isnot [long] -or $Evidence.turn -lt 1 -or $Evidence.turn -gt [int]::MaxValue -or
            $Evidence.correctionDigest -cnotmatch '^sha256:[0-9a-f]{64}$') { return $null }
        $artifact = Get-SquadLearningReviewArtifact -SquadRoot $SquadRoot -ReviewRef $Evidence.reviewRef
        if ($Evidence.correctionDigest -cne $artifact.digest -or
            $Evidence.decisionRef -isnot [string] -or $Evidence.eventIdentity -isnot [string] -or
            $Evidence.eventIdentity -cne "$($Evidence.decisionRef)|$($Evidence.reviewRef)|$($Evidence.correctionDigest)|$($Evidence.turn)|$($Evidence.ownerRole)") { return $null }
        $prefix = "$($artifact.decisionPath)#"
        if (-not $Evidence.decisionRef.StartsWith($prefix, [StringComparison]::Ordinal)) { return $null }
        $ledger = Join-Path $SquadRoot 'decisions.md'
        if (-not (Test-Path -LiteralPath $ledger -PathType Leaf) -or
            ((Get-Item -LiteralPath $ledger -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
        $stream = [IO.File]::Open($ledger, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            if ($LedgerOffset -lt -1 -or $LedgerOffset -gt $stream.Length) { return $null }
            $start = if ($LedgerOffset -ge 0) { $LedgerOffset } else { [Math]::Max(0, $stream.Length - 65536) }
            [void]$stream.Seek($start, [IO.SeekOrigin]::Begin)
            $length = [int][Math]::Min($(if ($LedgerOffset -ge 0) { 8192 } else { 65536 }), $stream.Length - $start)
            $buffer = [byte[]]::new($length)
            $read = $stream.Read($buffer, 0, $buffer.Length)
            $text = [Text.UTF8Encoding]::new($false, $true).GetString($buffer, 0, $read).TrimStart([char]0xfeff)
            if ($LedgerOffset -ge 0 -and -not $text.StartsWith('## Human Accepted Review Correction ', [StringComparison]::Ordinal)) { return $null }
        } finally { $stream.Dispose() }
        $sections = @([regex]::Matches($text, '(?ms)^## Human Accepted Review Correction (?<time>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ) (?<topic>[a-z0-9][a-z0-9-]*)\r?\n(?<body>.*?)(?=^## |\z)'))
        if ($LedgerOffset -ge 0) { $sections = @($sections | Select-Object -First 1) }
        $matching = @($sections | Where-Object {
            $heading = "Human Accepted Review Correction $($_.Groups['time'].Value) $($_.Groups['topic'].Value)"
            $anchor = (($heading.ToLowerInvariant() -replace '[^\p{L}\p{Nd}_ -]', '') -replace ' +', '-')
            $Evidence.decisionRef -ceq "$prefix$anchor"
        })
        if ($matching.Count -ne 1) { return $null }
        $section = $matching[0]
        $null = Test-LearningUtc $section.Groups['time'].Value
        $expected = @(
            "* Review Ref: $($Evidence.reviewRef)",
            "* Correction Digest: $($Evidence.correctionDigest)",
            '* Accepted: yes',
            '* Decision: user-accepted-correction',
            "* Turn: $($Evidence.turn)",
            "* Owner Role: $($Evidence.ownerRole)",
            "* Acceptance Proof: $(Get-LearningDigest (Get-LearningPrivateKey -SquadRoot $SquadRoot -ExistingOnly) "acceptance|$($Evidence.eventIdentity)|user-accepted-correction|yes")"
        )
        $body = $section.Groups['body'].Value.Replace("`r`n", "`n")
        if ($body -cne ("`n" + ($expected -join "`n") + "`n`n")) { return $null }
        [pscustomobject]@{ topicId = $section.Groups['topic'].Value; timestamp = $section.Groups['time'].Value }
    } catch { return $null }
}

function Reset-SquadLearningPrivateState {
    <#
    .SYNOPSIS
        Drops a root's unapproved private learning state after a key change.
    .DESCRIPTION
        The HMAC key is named after the squad root path, so moving or renaming a
        clone, or losing the key file, makes every keyed record unverifiable.
        Remove that root's candidates, review claims, never-submitted outbox
        items and stats once; old dedupe and event keys are never reused. Saved
        entries are not touched. Callers hold the per-root writer lock.
    #>
    param([Parameter(Mandatory)][string]$SquadRoot)
    foreach ($name in @('learning-candidates.json', 'learning-review.json', 'learning-stats.json')) {
        $path = Join-Path $SquadRoot $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    }
    $outbox = Join-Path $SquadRoot 'learning-outbox'
    if (Test-Path -LiteralPath $outbox -PathType Container) {
        if ((Get-Item -LiteralPath $outbox -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'key-unavailable' }
        foreach ($item in @(Get-ChildItem -LiteralPath $outbox -Filter '*.json' -File -Recurse -Force)) {
            $exported = $false
            try {
                $exported = ([IO.File]::ReadAllText($item.FullName) | ConvertFrom-Json -AsHashtable -Depth 8).status -ceq 'exported'
            } catch { $exported = $false }
            if (-not $exported) { Remove-Item -LiteralPath $item.FullName -Force }
        }
    }
}

function Invoke-SquadLearningStage {
    param(
        [Parameter(Mandatory)][string]$SquadRoot,
        [Parameter(Mandatory)][ValidateSet('verdict', 'handoff', 'review-correction')][string]$SourceKind,
        [Parameter(Mandatory)][ValidateSet('stop', 'condition', 'verified-fix', 'accepted-correction')][string]$SignalKind,
        [Parameter(Mandatory)][string]$OwnerRole,
        [Parameter(Mandatory)][string]$OriginMode,
        [Parameter(Mandatory)][string]$EvidenceText,
        [Parameter(Mandatory)][string]$EventIdentity,
        $LearningEvidence,
        [long]$LedgerOffset = -1
    )
    $result = [ordered]@{ schemaVersion = '1.0'; status = 'none'; reasonCode = $null }
    $pending = @()
    try {
        if (($SourceKind -eq 'verdict' -and $SignalKind -notin @('stop', 'condition')) -or
            ($SourceKind -eq 'handoff' -and $SignalKind -ne 'verified-fix') -or
            ($SourceKind -eq 'review-correction' -and $SignalKind -ne 'accepted-correction')) {
            return [pscustomobject]@{ learningStage = $result; pendingCandidates = $pending }
        }
        if ($SourceKind -eq 'review-correction') {
            $accepted = Test-SquadLearningAcceptanceEvidence -SquadRoot $SquadRoot -Evidence $LearningEvidence -LedgerOffset $LedgerOffset
            if ($null -eq $accepted -or $OwnerRole -cne $LearningEvidence.ownerRole -or
                $EventIdentity -cne $LearningEvidence.eventIdentity -or $EvidenceText -cne $accepted.topicId) {
                return [pscustomobject]@{ learningStage = $result; pendingCandidates = $pending }
            }
        }
        $safe = Test-SquadLearningText -Text $EvidenceText -MaxBytes 512
        if (-not $safe.safe) { throw 'restricted-data' }
        $category = switch -Regex ($safe.text.ToLowerInvariant()) {
            '\b(?:allowlist|allow list)\b' { 'allowlist'; break }
            '\b(?:test|checks?|regression)\b' { 'test'; break }
            '\b(?:privacy|redact|sensitive)\b' { 'privacy'; break }
            '\b(?:access|permission|auth)\b' { 'access'; break }
            '\b(?:rollback|restore|recovery)\b' { 'rollback'; break }
            '\b(?:schema|contract|validation)\b' { 'contract'; break }
            '\b(?:gate|approval|consent)\b' { 'gate'; break }
            default { '' }
        }
        if (-not $category -or $OwnerRole -cnotmatch '^[a-z][a-z0-9-]{0,63}$' -or
            $OriginMode -cnotin @('interactive', 'autonomous', 'autopilot', 'watch', 'cloud') -or
            $EventIdentity.Length -gt 256) { return [pscustomobject]@{ learningStage = $result; pendingCandidates = $pending } }
        $trigger = "Verified $SignalKind signal about $category"
        $rule = if ($SignalKind -eq 'stop') { "Preserve the Stop gate until the $category issue is independently resolved." }
            elseif ($SignalKind -eq 'condition') { "Verify the $category condition before advancing the gated task." }
            elseif ($SignalKind -eq 'verified-fix') { "Check the $category failure and its verified remediation before reusing the fix." }
            else { "Check the $category correction against its accepted review before reusing it." }
        $preview = "Local learning candidate: $rule"
        foreach ($text in @($trigger, $rule, $preview)) {
            if (-not (Test-SquadLearningText -Text $text).safe) { throw 'restricted-data' }
        }
        $key = Get-LearningPrivateKey -SquadRoot $SquadRoot
        $keyId = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($key)).Substring(0, 32).ToLowerInvariant()
        $dedupeKey = Get-LearningDigest $key "signal|$SignalKind|$category|$OwnerRole"
        $eventKey = Get-LearningDigest $key "event|$SourceKind|$EventIdentity|$SignalKind|$category|$OwnerRole"
        $state = Read-SquadLearningCandidateState -SquadRoot $SquadRoot
        $now = [DateTimeOffset]::UtcNow
        $stamp = $now.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        $rotated = $false
        if ($null -ne $state -and $state.keyId -cne $keyId) {
            # A moved clone or a lost key: start this root's private state over once.
            Reset-SquadLearningPrivateState -SquadRoot $SquadRoot
            $state = $null; $rotated = $true
        }
        if ($null -eq $state) {
            $state = [ordered]@{ schemaVersion = '1.0'; generation = 0; updatedAt = $stamp; keyId = $keyId
                watermarks = @(); seenSignals = @(); candidates = @() }
        }
        if (@($state.candidates | Where-Object { $_.eventKey -ceq $eventKey -or $_.dedupeKey -ceq $dedupeKey }).Count -or
            @($state.seenSignals | Where-Object { $_.dedupeKey -ceq $dedupeKey -and (Test-LearningUtc $_.expiresAt) -gt $now }).Count) {
            return [pscustomobject]@{ learningStage = $result; pendingCandidates = $pending }
        }
        if ($state.candidates.Count -ge 64 -or $state.generation -ge [int]::MaxValue) { throw 'candidate-capacity' }
        $candidate = [ordered]@{
            id = 'lc-' + [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16)).ToLowerInvariant()
            dedupeKey = $dedupeKey; eventKey = $eventKey; sourceKind = $SourceKind; signalKind = $SignalKind
            ownerRole = $OwnerRole; originMode = $OriginMode; trigger = $trigger; rule = $rule; preview = $preview
            capturedAt = $stamp; expiresAt = $now.AddDays(30).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            status = 'staged'; surfacedAt = $null; dismissedAt = $null
        }
        if ([Text.Encoding]::UTF8.GetByteCount(($candidate | ConvertTo-Json -Compress)) -gt 1536) { throw 'candidate-capacity' }
        $state.candidates = @($state.candidates) + @($candidate)
        $state.generation++; $state.updatedAt = $stamp
        Write-LearningState -SquadRoot $SquadRoot -State $state
        $result.status = 'staged'
        if ($rotated) { $result.reasonCode = 'key-rotated' }
        $pending = @([ordered]@{ id = $candidate.id; preview = $candidate.preview })
    }
    catch {
        $result.status = 'failed'
        $result.reasonCode = if ($_.Exception.Message -cin @('candidate-invalid', 'candidate-capacity', 'key-unavailable', 'restricted-data')) {
            $_.Exception.Message
        } elseif ($_.Exception -is [NullReferenceException] -or $_.Exception -is [Text.Json.JsonException] -or
            $_.Exception -is [InvalidOperationException] -or $_.Exception -is [Management.Automation.RuntimeException]) {
            'candidate-invalid'
        } else { 'stage-unavailable' }
    }
    [pscustomobject]@{ learningStage = $result; pendingCandidates = $pending }
}

function Get-SquadLearningReviewHint {
    <#
    .SYNOPSIS
        Names the attended review step for a newly staged candidate, if any.
    .DESCRIPTION
        Returns 'offer' when the saved review mode asks about each new learning,
        'first-learning' when no review preference has been saved yet, and $null
        under a standing route (the writer receipt carries learningRoute
        instead; a legacy quiet preference reads as route off), for an invalid
        preference, a 1.0 preference with an enabled switch (saving a 2.0
        review mode would end it), an unattended origin or no new candidate. A
        federation member without its own settings file reads the federation
        root's. Settings are validated by the same reader as the settings
        writer. The hint only tells the Coordinator to load the cold
        squad-learning-review skill after the primary commit; it is not approval
        and the skill still verifies the receipt before asking the user.
    #>
    param(
        [Parameter(Mandatory)][string]$SquadRoot,
        [string]$OriginMode = '',
        [object[]]$PendingCandidates = @()
    )
    if (@($PendingCandidates).Count -lt 1 -or $OriginMode -cne 'interactive') { return $null }
    try {
        $settingsPath = Join-Path $PSScriptRoot 'SquadLearnings.psm1'
        $settingsModule = Import-Module $settingsPath -PassThru -ErrorAction Stop | Select-Object -First 1
        if ($null -eq $settingsModule) { $settingsModule = Import-Module $settingsPath -Force -PassThru -ErrorAction Stop }
        $file = & $settingsModule { param($root) Get-LearningSettingsPath -SquadRoot $root -Inherit } $SquadRoot
        if (-not (Test-Path -LiteralPath $file)) { return 'first-learning' }
        $state = & $settingsModule { param($root) Read-LearningSettings $root -Inherit } $SquadRoot
        if ($state -is [string]) {
            # 'valid' is a 1.0 storage preference that never chose a review mode.
            if ($state -cne 'valid') { return $null }
            # 2.0 switches stay display-only: keep an enabled 1.0 opt-in and do not ask.
            $switches = & $settingsModule { param($root) Read-LearningSettings $root -WithQuery -Inherit } $SquadRoot
            if ($switches.query -or $switches.propose -or $switches.feedback) { return $null }
            return 'first-learning'
        }
        if ([string]$state.status -ceq 'configured-disabled' -and [string]$state.reviewMode -ceq 'ask-per-learning') {
            return 'offer'
        }
    }
    catch { Write-Verbose "Learning settings unavailable: $($_.Exception.GetType().Name)" }
    return $null
}

Export-ModuleMember -Function Test-SquadLearningCandidateState, Read-SquadLearningCandidateState, Invoke-SquadLearningStage, Reset-SquadLearningPrivateState, Get-SquadLearningReviewHint, Test-SquadLearningFixEvidence, Test-SquadLearningAcceptanceEvidence, Get-SquadLearningReviewArtifact, Get-LearningPrivateKey, Get-LearningDigest, Write-LearningState, Test-LearningUtc, Test-SquadLearningText
