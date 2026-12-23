# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

# Private per-learning review state for an attended session (interactive,
# Autopilot or autonomous; Watch and Cloud stay stage-only). The Coordinator
# enters it only after a committed writer receipt names a review step
# (learningReview), at an Autopilot or autonomous human stop that lists pending
# learnings, or when the user explicitly asks to review. Nothing is saved
# until the human answers: one decide action, bound to the exact preview shown
# with the question, saves a private or project entry or queues the
# organization or Global projection in the private outbox (a Global batch
# still needs its own confirmation). Bound organization and Global proposals
# keep their own choose/approve/consume confirmation; a receipt never approves
# a save or proposal on its own, and a saved standing route is consent only
# for its own destination's routed action. Disposable fake roots remain
# available to tests through -FakeDisposableRoot.
Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force
$script:OfferChoices = @('Keep private', 'Save to this project', 'Propose to organization',
    'Propose publicly to Global', 'Ignore')
$script:DecideChoices = @('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global')
$script:DecidePorts = @('private-entry', 'project-entry', 'organization-outbox', 'global-outbox')
# Attended origins: the review host may run for them, and the read-only
# pending list offers their staged candidates at the next human stop.
$script:PendingOrigins = @('interactive', 'autopilot', 'autonomous')
$script:ReviewChoices = @('Propose to organization', 'Propose publicly to Global')
$script:ReviewPorts = @('fake-organization-proposal', 'fake-global-proposal')
$script:ReviewRealPorts = @('organization-proposal', 'global-proposal')

function Get-ReviewHash {
    param([Parameter(Mandatory)][string]$Text)
    'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
        [Text.Encoding]::UTF8.GetBytes($Text))).ToLowerInvariant()
}

function Get-ReviewCanonicalPath {
    # Same link resolution as the handoff, verdict and acceptance writers, so
    # the private key, per-root lock and state paths match their staged root.
    param([Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $pathRoot = [IO.Path]::GetPathRoot($full)
    $current = $pathRoot
    foreach ($part in @($full.Substring($pathRoot.Length) -split '[\\/]' | Where-Object { $_ })) {
        $candidate = Join-Path $current $part
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction SilentlyContinue
        if ($null -eq $item) { $current = $candidate; continue }
        $current = $item.FullName
        $target = $null
        try { $target = $item.ResolveLinkTarget($true) } catch { Write-Verbose "link resolution failed: $($_.Exception.Message)" }
        if ($null -ne $target) { $current = Get-ReviewCanonicalPath $target.FullName }
    }
    $current.TrimEnd('\', '/')
}

function Assert-ReviewRoot {
    param([string]$SquadRoot)
    $root = [IO.Path]::GetFullPath($SquadRoot).TrimEnd('\', '/')
    $normalized = $root.Replace('\', '/')
    $match = [regex]::Match($normalized, '(?i)^(?<repo>.+?)/\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?$')
    if ($root -match '^(\\\\|//)' -or -not $match.Success -or
        -not (Test-Path -LiteralPath $root -PathType Container)) { throw 'review-root-invalid' }
    # Refuse links from the repository root down to the selected squad root,
    # like the other local writers; ancestors above the repository (a synced
    # profile folder or a temp alias) are outside the squad's authority.
    $repoRoot = [IO.Path]::GetFullPath($match.Groups['repo'].Value)
    $cursor = $root
    while ($cursor) {
        if ([IO.File]::GetAttributes($cursor) -band [IO.FileAttributes]::ReparsePoint) { throw 'review-root-invalid' }
        if ([string]::Equals($cursor.TrimEnd('\', '/'), $repoRoot.TrimEnd('\', '/'), [StringComparison]::OrdinalIgnoreCase)) { break }
        $parent = [IO.Path]::GetDirectoryName($cursor)
        if (-not $parent -or $parent -eq $cursor) { break }
        $cursor = $parent
    }
    # Resolve links above the repository exactly as the writers did when staging.
    Get-ReviewCanonicalPath $root
}

function Test-ReviewFakeRoot {
    param([string]$Root)
    $temp = (Get-ReviewCanonicalPath ([IO.Path]::GetTempPath())) + [IO.Path]::DirectorySeparatorChar
    $relative = [IO.Path]::GetRelativePath($temp, $Root).Replace('\', '/')
    $Root.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase) -and
        $relative -match '^squad-review-fake-[0-9a-f]{32}/(?:.+/)?\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?$'
}

function Read-ReviewState {
    param([string]$Root)
    $path = Join-Path $Root 'learning-review.json'
    if (-not (Test-Path -LiteralPath $path)) {
        return [ordered]@{ schemaVersion = '1.0'; generation = 0; claims = @() }
    }
    $item = Get-Item -LiteralPath $path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or $item.Length -lt 1 -or $item.Length -gt 32768) {
        throw 'review-state-invalid'
    }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
        throw 'review-state-invalid'
    }
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    $doc = [Text.Json.JsonDocument]::Parse($text)
    try {
        $check = {
            param($element)
            if ($element.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
                $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($property in $element.EnumerateObject()) {
                    if (-not $keys.Add($property.Name)) { throw 'review-state-invalid' }
                    & $check $property.Value
                }
            } elseif ($element.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
                foreach ($child in $element.EnumerateArray()) { & $check $child }
            }
        }
        & $check $doc.RootElement
    } finally { $doc.Dispose() }
    $state = ConvertFrom-Json -InputObject $text -AsHashtable -Depth 10
    $node = [Text.Json.Nodes.JsonNode]::Parse($text)
    for ($i = 0; $i -lt $state.claims.Count; $i++) {
        $state.claims[$i].claimedAt = $node['claims'][$i]['claimedAt'].GetValue[string]()
        if ($null -ne $node['claims'][$i]['approvedUntil']) {
            $state.claims[$i].approvedUntil = $node['claims'][$i]['approvedUntil'].GetValue[string]()
        }
    }
    if ($state -isnot [Collections.IDictionary] -or
        @($state.Keys | Where-Object { $_ -cnotin @('schemaVersion', 'generation', 'claims') }).Count -or
        $state.Count -ne 3 -or $state.schemaVersion -cne '1.0' -or
        $state.generation -isnot [long] -or $state.generation -lt 0 -or
        $state.generation -ge [int]::MaxValue -or $state.claims -isnot [array] -or
        $state.claims.Count -gt 64) { throw 'review-state-invalid' }
    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($claim in $state.claims) {
        $fields = @('candidateId', 'revision', 'receiptDigest', 'payloadDigest', 'claimId',
            'hostDigest', 'state', 'choiceDigest', 'approvedUntil', 'claimedAt')
        if ($claim -isnot [Collections.IDictionary] -or
            @($claim.Keys | Where-Object { $_ -cnotin $fields }).Count -or $claim.Count -ne $fields.Count -or
            $claim.candidateId -cnotmatch '^lc-[0-9a-f]{32}$' -or
            -not $ids.Add($claim.candidateId) -or
            $claim.revision -isnot [long] -or $claim.revision -lt 1 -or
            @(@($claim.receiptDigest, $claim.payloadDigest, $claim.hostDigest) |
                Where-Object { $_ -cnotmatch '^sha256:[0-9a-f]{64}$' }).Count -gt 0 -or
            $claim.claimId -cnotmatch '^[0-9a-f]{32}$' -or
            $claim.state -cnotin @('claimed', 'dismissed', 'chosen', 'approved', 'consumed') -or
            $claim.choiceDigest -cnotmatch '^(?:|sha256:[0-9a-f]{64})$' -or
            $claim.approvedUntil -cnotmatch '^(?:|\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)$' -or
            $claim.claimedAt -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') {
            throw 'review-state-invalid'
        }
    }
    $state
}

function Write-ReviewState {
    param([string]$Root, $State)
    $State.generation++
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($State | ConvertTo-Json -Compress -Depth 8))
    if ($bytes.Length -gt 32768) { throw 'review-state-capacity' }
    $path = Join-Path $Root 'learning-review.json'
    $temporary = Join-Path $Root ('.learning-review-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $bytes)
        [IO.File]::Move($temporary, $path, $true)
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Get-ReviewChoiceDigest {
    param($Claim, [string]$CandidateId, [string]$Choice,
        [string]$ConnectionBindingId, [string]$TargetFingerprint,
        [string]$TargetNamespace, [string]$TargetCollection,
        [string]$AdapterVersion, [string]$PolicyVersion, [string]$ToolVersion,
        [string]$AclFingerprint, [string]$RouteFingerprint, [string]$ActorIdentity)
    if ($script:ReviewChoices -cnotcontains $Choice) {
        throw 'choice-invalid'
    }
    if (-not $ConnectionBindingId) {
        throw 'binding-unconfigured'
    }
    $targetValues = @($TargetFingerprint, $TargetNamespace, $TargetCollection,
        $AdapterVersion, $PolicyVersion, $ToolVersion, $AclFingerprint,
        $RouteFingerprint, $ActorIdentity)
    foreach ($value in @($ConnectionBindingId) + $targetValues) {
        if ($value -and $value -cnotmatch '^[a-zA-Z0-9._:-]{1,128}$') { throw 'target-invalid' }
    }
    if (@($targetValues | Where-Object { -not $_ }).Count) { throw 'target-unverified' }
    Get-ReviewHash (@(
        $CandidateId, $Claim.revision, $Claim.payloadDigest, $Choice, $ConnectionBindingId,
        $TargetFingerprint, $TargetNamespace, $TargetCollection,
        $AdapterVersion, $PolicyVersion, $ToolVersion, $AclFingerprint,
        $RouteFingerprint, (Get-ReviewHash $ActorIdentity), $Claim.hostDigest
    ) -join '|')
}

function Get-ReviewFakePort {
    param([string]$Choice, [switch]$Real)
    $index = [Array]::IndexOf($script:ReviewChoices, $Choice)
    if ($index -lt 0) { throw 'choice-invalid' }
    if ($Real) { return $script:ReviewRealPorts[$index] }
    $script:ReviewPorts[$index]
}

function Test-ReviewCandidateProvenance {
    param($Candidate, $State, [string]$Root)
    if ($Candidate.trigger -cnotmatch '^Verified (condition|verified-fix|accepted-correction) signal about (allowlist|test|privacy|access|rollback|contract|gate)$') {
        return $false
    }
    $signal = $Matches[1]; $category = $Matches[2]
    $kind = @{ condition = 'verdict'; 'verified-fix' = 'handoff'; 'accepted-correction' = 'review-correction' }
    $rule = switch ($signal) {
        condition { "Verify the $category condition before advancing the gated task." }
        'verified-fix' { "Check the $category failure and its verified remediation before reusing the fix." }
        'accepted-correction' { "Check the $category correction against its accepted review before reusing it." }
    }
    $key = Get-LearningPrivateKey -SquadRoot $Root -ExistingOnly
    $keyId = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($key)).Substring(0, 32).ToLowerInvariant()
    return $State.keyId -ceq $keyId -and $Candidate.sourceKind -ceq $kind[$signal] -and
        $Candidate.signalKind -ceq $signal -and $Candidate.rule -ceq $rule -and
        $Candidate.preview -ceq "Local learning candidate: $rule" -and
        $Candidate.dedupeKey -ceq (Get-LearningDigest $key "signal|$signal|$category|$($Candidate.ownerRole)")
}

function Invoke-SquadLearningReview {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SquadRoot,
        [Parameter(Mandatory)][ValidateSet('offer', 'claim', 'dismiss', 'decide', 'choose', 'approve', 'consume', 'status', 'release')][string]$Action,
        [string]$ReceiptPath,
        [string]$CandidateId,
        [string]$ClaimId,
        [string]$HostIdentity,
        [ValidateSet('interactive', 'autopilot', 'autonomous', 'watch', 'cloud')][string]$Origin = 'interactive',
        [switch]$ManualReview,
        [string]$ManualIntentId,
        [switch]$FakeDisposableRoot,
        [ValidateSet('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global', 'Ignore')][string]$Choice,
        [string]$ConnectionBindingId,
        [string]$TargetFingerprint,
        [string]$TargetNamespace,
        [string]$TargetCollection,
        [string]$AdapterVersion,
        [string]$PolicyVersion,
        [string]$ToolVersion,
        [string]$AclFingerprint,
        [string]$RouteFingerprint,
        [string]$ActorIdentity,
        [string]$ExpectedChoiceDigest,
        # decide: the entry preview digest shown with the question, and the
        # digest the wrapper recomputed from current bytes just now.
        [string]$ExpectedPreviewDigest,
        [string]$PreviewDigest,
        [switch]$HumanConfirmed,
        [switch]$Stop
    )
    $root = Assert-ReviewRoot $SquadRoot
    # A caller that claims a disposable fake root must really be in one; real
    # project roots are supported for an attended interactive host.
    if ($FakeDisposableRoot -and -not (Test-ReviewFakeRoot $root)) {
        return [pscustomobject]@{ status = 'unsupported-host'; reasonCode = 'verified-host-unavailable' }
    }
    # Autopilot and autonomous ask only at an existing human stop, through a
    # fresh manual transaction; a turn receipt still needs an interactive
    # candidate below. Watch and Cloud never open a review.
    if ($Origin -cnotin $script:PendingOrigins) {
        return [pscustomobject]@{ status = 'staged-private'; reasonCode = 'noninteractive-origin' }
    }
    if ($HostIdentity -cnotmatch '^[a-z0-9][a-z0-9-]{0,63}$') {
        return [pscustomobject]@{ status = 'unsupported-host'; reasonCode = 'verified-host-unavailable' }
    }
    if (($ManualReview -and ($ManualIntentId -cnotmatch '^[0-9a-f]{32}$' -or
                ($Action -in @('offer', 'claim') -and $ReceiptPath))) -or
        (-not $ManualReview -and $ManualIntentId)) {
        return [pscustomobject]@{ status = 'private'; reasonCode = 'manual-intent-invalid' }
    }
    $hostDigest = Get-ReviewHash $(if ($ManualReview) { "manual|$HostIdentity|$ManualIntentId" } else { $HostIdentity })
    $lockKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
        [Text.Encoding]::UTF8.GetBytes($root.ToLowerInvariant()))).Substring(0, 16)
    $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$lockKey.lock"
    $lock = $null
    try {
        # Same per-root lock as the existing handoff and verdict writers.
        $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate,
            [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $state = Read-ReviewState $root
        if ($Action -eq 'status') {
            return [pscustomobject]@{ status = 'private'; claimCount = @($state.claims).Count }
        }
        if ($CandidateId -cnotmatch '^lc-[0-9a-f]{32}$') {
            return [pscustomobject]@{ status = 'denied'; reasonCode = 'candidate-invalid' }
        }
        $claim = @($state.claims | Where-Object { $_.candidateId -ceq $CandidateId } | Select-Object -First 1)
        if ($Action -notin @('offer', 'claim') -and
            ($claim.Count -ne 1 -or $claim[0].claimId -cne $ClaimId -or
             $claim[0].hostDigest -cne $hostDigest)) {
            return [pscustomobject]@{ status = 'denied'; reasonCode = 'claim-invalid' }
        }
        if ($Action -eq 'release') {
            # Drops an unconsumed claim without dismissing it, so a remote
            # answer that could not be decided blocks no other learning and the
            # candidate is listed again at the next stop.
            if ($claim[0].state -cin @('claimed', 'chosen', 'approved')) {
                $state.claims = @($state.claims | Where-Object { $_.candidateId -cne $CandidateId })
                Write-ReviewState -Root $root -State $state
                return [pscustomobject]@{ status = 'private'; reasonCode = 'released' }
            }
            return [pscustomobject]@{ status = 'private'; reasonCode = 'claim-closed' }
        }
        if ($Stop) {
            if ($claim.Count -eq 1 -and $claim[0].state -in @('claimed', 'chosen', 'approved')) {
                $claim[0].state = 'dismissed'
                Write-ReviewState -Root $root -State $state
            }
            return [pscustomobject]@{ status = 'private'; reasonCode = 'stop' }
        }
        if ($Action -in @('offer', 'claim')) {
            # A different candidate cannot acquire a second visible action
            # while the current claim is still live in this root.
            if (@($state.claims | Where-Object {
                $_.candidateId -cne $CandidateId -and
                $_.state -in @('claimed', 'chosen', 'approved') -and
                (Test-LearningUtc $_.claimedAt).AddMinutes(5) -gt [DateTimeOffset]::UtcNow
            }).Count -gt 0) {
                return [pscustomobject]@{ status = 'private'; reasonCode = 'review-already-active' }
            }
            $receiptBytes = $null
            if (-not $ManualReview) {
                if (-not $ReceiptPath -or -not (Test-Path -LiteralPath $ReceiptPath -PathType Leaf) -or
                    (Get-Item -LiteralPath $ReceiptPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint -or
                    (Get-Item -LiteralPath $ReceiptPath).Length -gt 8192) {
                    return [pscustomobject]@{ status = 'private'; reasonCode = 'receipt-unavailable' }
                }
                $receiptBytes = [IO.File]::ReadAllBytes($ReceiptPath)
                if ($receiptBytes.Length -lt 1) { return [pscustomobject]@{ status = 'private'; reasonCode = 'receipt-unavailable' } }
                $receipt = [Text.UTF8Encoding]::new($false, $true).GetString($receiptBytes) |
                    ConvertFrom-Json -AsHashtable -Depth 8 -NoEnumerate
                if ($receipt.status -cne 'written' -or $receipt.learningExtensionVersion -cne '1.0' -or
                    $receipt.label -ceq 'Stop' -or $receipt.learningStage.schemaVersion -cne '1.0' -or
                    $receipt.learningStage.status -cne 'staged' -or
                    ($null -ne $receipt.learningStage.reasonCode -and $receipt.learningStage.reasonCode -cne 'key-rotated') -or
                    @($receipt.pendingCandidates).Count -ne 1 -or
                    $receipt.pendingCandidates[0].id -cne $CandidateId) {
                    return [pscustomobject]@{ status = 'private'; reasonCode = 'delta-ineligible' }
                }
            }
            $candidateState = Read-SquadLearningCandidateState -SquadRoot $root
            $matches = @($candidateState.candidates | Where-Object { $_.id -ceq $CandidateId })
            if ($matches.Count -ne 1) { return [pscustomobject]@{ status = 'private'; reasonCode = 'candidate-unavailable' } }
            $candidate = $matches[0]
            $expiry = Test-LearningUtc $candidate.expiresAt
            $now = [DateTimeOffset]::UtcNow
            if ($ManualReview -and @($state.claims | Where-Object { $_.hostDigest -ceq $hostDigest }).Count) {
                return [pscustomobject]@{ status = 'private'; reasonCode = 'manual-intent-replayed' }
            }
            # An open claim that expired unconsumed no longer holds its candidate
            # for a fresh manual revisit; a turn receipt is never replayed, and a
            # dismissed or consumed claim keeps the candidate private.
            $reclaimable = $ManualReview -and $claim.Count -eq 1 -and
                $claim[0].state -in @('claimed', 'chosen', 'approved') -and
                (Test-LearningUtc $claim[0].claimedAt).AddMinutes(5) -le $now
            if (($claim.Count -and -not $reclaimable) -or $candidate.status -cne 'staged' -or $candidate.signalKind -ceq 'stop' -or
                (-not $ManualReview -and $candidate.preview -cne $receipt.pendingCandidates[0].preview) -or
                $candidate.preview -cne "Local learning candidate: $($candidate.rule)" -or
                $expiry -le $now -or ($candidate.originMode -cne 'interactive' -and -not $ManualReview) -or
                # An Autopilot or autonomous stop reviews only attended candidates.
                ($Origin -cne 'interactive' -and $candidate.originMode -cnotin $script:PendingOrigins) -or
                -not (Test-ReviewCandidateProvenance -Candidate $candidate -State $candidateState -Root $root) -or
                -not (Test-SquadLearningText -Text $candidate.trigger -MaxBytes 160).safe -or
                -not (Test-SquadLearningText -Text $candidate.rule -MaxBytes 512).safe) {
                return [pscustomobject]@{ status = 'private'; reasonCode = 'candidate-ineligible' }
            }
            $digest = Get-ReviewHash "$($candidate.trigger)`n$($candidate.rule)"
            $choices = $script:OfferChoices
            if ($Action -eq 'offer') {
                return [pscustomobject]@{ status = 'offered'; candidateId = $CandidateId
                    trigger = $candidate.trigger; rule = $candidate.rule; reach = 'private'
                    effect = 'Nothing is saved until you answer; silence, dismissal or Stop saves nothing'
                    defaultChoice = 'Keep private'
                    choices = $choices
                    payloadDigest = $digest }
            }
            # Records for candidates that can no longer be offered, and this
            # candidate's expired claim, are dead; dropping them keeps the
            # bounded state from filling with closed reviews.
            $live = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($item in @($candidateState.candidates)) {
                if ($item.status -ceq 'staged' -and (Test-LearningUtc $item.expiresAt) -gt $now) { [void]$live.Add($item.id) }
            }
            $state.claims = @($state.claims | Where-Object { $_.candidateId -cne $CandidateId -and $live.Contains($_.candidateId) })
            if ($state.claims.Count -ge 64) {
                return [pscustomobject]@{ status = 'private'; reasonCode = 'review-capacity' }
            }
            $token = [guid]::NewGuid().ToString('N')
            $state.claims = @($state.claims) + @([ordered]@{
                candidateId = $CandidateId; revision = [long]$candidateState.generation
                receiptDigest = $(if ($ManualReview) {
                    Get-ReviewHash "manual|$root|$CandidateId|$($candidateState.generation)|$HostIdentity|$ManualIntentId|$now"
                } else { Get-ReviewHash ([Convert]::ToHexString($receiptBytes)) })
                payloadDigest = $digest; claimId = $token
                hostDigest = $hostDigest
                state = 'claimed'; choiceDigest = ''; approvedUntil = ''
                claimedAt = $now.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            })
            Write-ReviewState -Root $root -State $state
            return [pscustomobject]@{ status = 'claimed'; candidateId = $CandidateId; claimId = $token
                trigger = $candidate.trigger; rule = $candidate.rule; defaultChoice = 'Keep private'
                choices = $choices
                payloadDigest = $digest }
        }
        $claim = $claim[0]
        # Ignore keeps nothing, exactly like a dismissal.
        if ($Action -eq 'dismiss' -or $Choice -ceq 'Ignore') {
            if ($claim.state -eq 'consumed') { return [pscustomobject]@{ status = 'denied'; reasonCode = 'already-consumed' } }
            $claim.state = 'dismissed'
            Write-ReviewState -Root $root -State $state
            return [pscustomobject]@{ status = 'private'
                reasonCode = $(if ($Action -eq 'dismiss') { 'dismissed' } else { 'ignored' }) }
        }
        $now = [DateTimeOffset]::UtcNow
        if ($claim.state -eq 'dismissed' -or $claim.state -eq 'consumed' -or
            $now -ge (Test-LearningUtc $claim.claimedAt).AddMinutes(5)) {
            return [pscustomobject]@{ status = 'denied'; reasonCode = 'claim-expired-or-closed' }
        }
        $candidateState = Read-SquadLearningCandidateState -SquadRoot $root
        $matched = @($candidateState.candidates | Where-Object { $_.id -ceq $CandidateId })
        if ($matched.Count -ne 1 -or $candidateState.generation -ne $claim.revision -or
            $matched[0].status -cne 'staged' -or
            $matched[0].signalKind -ceq 'stop' -or
            (Test-LearningUtc $matched[0].expiresAt) -le $now -or
            -not (Test-ReviewCandidateProvenance -Candidate $matched[0] -State $candidateState -Root $root) -or
            (Get-ReviewHash "$($matched[0].trigger)`n$($matched[0].rule)") -cne $claim.payloadDigest) {
            return [pscustomobject]@{ status = 'denied'; reasonCode = 'candidate-drift' }
        }
        if ($Origin -cne 'interactive' -and $matched[0].originMode -cnotin $script:PendingOrigins) {
            return [pscustomobject]@{ status = 'denied'; reasonCode = 'candidate-ineligible' }
        }
        if ($Action -eq 'decide') {
            # The answer to a question that showed the exact entry bytes is the
            # confirmation; the claim is consumed before the entry is written,
            # so an uncertain write is never retried.
            if ($claim.state -ne 'claimed' -or $script:DecideChoices -cnotcontains $Choice) {
                return [pscustomobject]@{ status = 'denied'; reasonCode = 'choice-invalid' }
            }
            if (-not $HumanConfirmed -or $ExpectedPreviewDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
                $ExpectedPreviewDigest -cne $PreviewDigest) {
                return [pscustomobject]@{ status = 'denied'; reasonCode = 'decision-invalid' }
            }
            $claim.choiceDigest = Get-ReviewHash (@($CandidateId, $claim.revision, $claim.payloadDigest,
                    $Choice, $PreviewDigest, $claim.hostDigest) -join '|')
            $claim.state = 'consumed'
            Write-ReviewState -Root $root -State $state
            $port = $script:DecidePorts[[Array]::IndexOf($script:DecideChoices, $Choice)]
            return [pscustomobject]@{ status = $(if ($FakeDisposableRoot) { 'decided-fake-only' } else { 'decided' })
                choice = $Choice; choiceDigest = $claim.choiceDigest
                actionPort = $(if ($FakeDisposableRoot) { "fake-$port" } else { $port }) }
        }
        if ($Action -eq 'choose') {
            if ($claim.state -ne 'claimed' -or $script:ReviewChoices -cnotcontains $Choice) {
                return [pscustomobject]@{ status = 'denied'; reasonCode = 'choice-invalid' }
            }
            if (-not $ConnectionBindingId) {
                return [pscustomobject]@{ status = 'setup-required'; reasonCode = 'binding-unconfigured' }
            }
        }
        if ($Action -in @('choose', 'approve', 'consume')) {
            try {
                $currentChoice = Get-ReviewChoiceDigest -Claim $claim -CandidateId $CandidateId -Choice $Choice `
                    -ConnectionBindingId $ConnectionBindingId -TargetFingerprint $TargetFingerprint `
                    -TargetNamespace $TargetNamespace -TargetCollection $TargetCollection `
                    -AdapterVersion $AdapterVersion -PolicyVersion $PolicyVersion -ToolVersion $ToolVersion `
                    -AclFingerprint $AclFingerprint -RouteFingerprint $RouteFingerprint -ActorIdentity $ActorIdentity
            } catch {
                return [pscustomobject]@{ status = 'denied'
                    reasonCode = $(if ($Action -eq 'choose') { 'target-unverified' } else { 'target-drift' }) }
            }
        }
        if ($Action -eq 'choose') {
            $claim.choiceDigest = $currentChoice
            $claim.state = 'chosen'
            Write-ReviewState -Root $root -State $state
            return [pscustomobject]@{ status = 'confirmation-required'; choiceDigest = $currentChoice
                choice = $Choice; actionPort = (Get-ReviewFakePort $Choice -Real:(-not $FakeDisposableRoot))
                targetFingerprint = $TargetFingerprint; namespace = $TargetNamespace
                collection = $TargetCollection }
        }
        if ($Action -eq 'approve') {
            if ($claim.state -ne 'chosen' -or -not $HumanConfirmed -or
                $claim.choiceDigest -cne $ExpectedChoiceDigest -or $currentChoice -cne $claim.choiceDigest) {
                return [pscustomobject]@{ status = 'denied'; reasonCode = 'approval-invalid' }
            }
            $claim.state = 'approved'
            $claim.approvedUntil = (Test-LearningUtc $claim.claimedAt).AddMinutes(5).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            Write-ReviewState -Root $root -State $state
            return [pscustomobject]@{ status = $(if ($FakeDisposableRoot) { 'approved-fake-only' } else { 'approved' })
                expiresAt = $claim.approvedUntil }
        }
        if ($Action -eq 'consume') {
            if ($claim.state -ne 'approved' -or $claim.choiceDigest -cne $ExpectedChoiceDigest -or
                $currentChoice -cne $claim.choiceDigest -or (Test-LearningUtc $claim.approvedUntil) -le $now) {
                return [pscustomobject]@{ status = 'denied'; reasonCode = 'approval-invalid' }
            }
            $claim.state = 'consumed'
            Write-ReviewState -Root $root -State $state
            return [pscustomobject]@{ status = $(if ($FakeDisposableRoot) { 'consumed-fake-only' } else { 'consumed' })
                reasonCode = 'separate-action-required'
                actionPort = (Get-ReviewFakePort $Choice -Real:(-not $FakeDisposableRoot)) }
        }
        return [pscustomobject]@{ status = 'denied'; reasonCode = 'action-invalid' }
    } finally {
        if ($lock) { $lock.Dispose() }
    }
}

function Resolve-SquadLearningReviewRoot {
    # The verified, link-resolved active root or member for the review wrapper.
    param([Parameter(Mandatory)][string]$SquadRoot)
    Assert-ReviewRoot $SquadRoot
}

function Get-SquadLearningPending {
    <#
    .SYNOPSIS
        Read-only list of staged candidates that can still be offered.
    .DESCRIPTION
        In capture order: staged, unexpired, provenance-valid, non-Stop
        candidates from an attended origin (interactive, autopilot or
        autonomous) with no claim, or only an open claim that expired
        unconsumed. Each carries payloadDigest, the digest of the exact
        trigger and rule shown, and its short digestTag for a remote approval
        comment. Writes nothing and takes no claim.
    #>
    param([Parameter(Mandatory)][string]$SquadRoot)
    $root = Assert-ReviewRoot $SquadRoot
    $state = Read-ReviewState $root
    $candidateState = Read-SquadLearningCandidateState -SquadRoot $root
    $now = [DateTimeOffset]::UtcNow
    $items = [Collections.Generic.List[object]]::new()
    foreach ($candidate in @($(if ($candidateState) { $candidateState.candidates } else { @() }))) {
        if ($candidate.status -cne 'staged' -or $candidate.signalKind -ceq 'stop' -or
            $candidate.originMode -cnotin $script:PendingOrigins -or
            (Test-LearningUtc $candidate.expiresAt) -le $now) { continue }
        $claim = @($state.claims | Where-Object { $_.candidateId -ceq $candidate.id })
        if ($claim.Count -and -not ($claim[0].state -in @('claimed', 'chosen', 'approved') -and
                (Test-LearningUtc $claim[0].claimedAt).AddMinutes(5) -le $now)) { continue }
        if (-not (Test-ReviewCandidateProvenance -Candidate $candidate -State $candidateState -Root $root) -or
            -not (Test-SquadLearningText -Text $candidate.trigger -MaxBytes 160).safe -or
            -not (Test-SquadLearningText -Text $candidate.rule -MaxBytes 512).safe) { continue }
        $payload = Get-ReviewHash "$($candidate.trigger)`n$($candidate.rule)"
        $items.Add([ordered]@{ id = $candidate.id; trigger = $candidate.trigger; rule = $candidate.rule
                signalKind = $candidate.signalKind; originMode = $candidate.originMode
                capturedAt = $candidate.capturedAt; payloadDigest = $payload
                digestTag = 'ld-' + $payload.Substring(7, 12) })
    }
    @($items | Sort-Object -Property @{ Expression = { $_.capturedAt } }, @{ Expression = { $_.id } } -CaseSensitive)
}

Export-ModuleMember -Function Invoke-SquadLearningReview, Resolve-SquadLearningReviewRoot, Get-SquadLearningPending
