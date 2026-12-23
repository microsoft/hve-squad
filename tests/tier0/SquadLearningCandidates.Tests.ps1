#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Pester BeforeAll receives the source-root parameter.')]
param([Parameter(Mandatory)][string]$SourceRoot)

BeforeAll {
    $script:LearningHostEnvironment = @{}
    foreach ($name in @('GITHUB_ACTIONS', 'COPILOT_CLOUD_AGENT', 'SQUAD_WATCH_RUN_ID')) {
        $script:LearningHostEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
    $script:Scripts = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts'
    $script:Seed = Join-Path $SourceRoot 'tests/fixtures/scribe-benchmark/seed'
    $script:SettingsFixtures = Join-Path $SourceRoot 'tests/fixtures/squad-learning'
    Import-Module (Join-Path $script:Scripts 'SquadLearningCandidates.psm1') -Force

    function New-CandidateFixture {
        param([switch]$Member)
        $repo = Join-Path $TestDrive ("candidate-" + [guid]::NewGuid().ToString('N'))
        $tracking = Join-Path $repo '.copilot-tracking/squad'
        if ($Member) {
            [void][IO.Directory]::CreateDirectory((Join-Path $tracking 'members'))
            $root = Join-Path $tracking 'members/alpha'
        }
        else { [void][IO.Directory]::CreateDirectory((Join-Path $repo '.copilot-tracking')); $root = $tracking }
        Copy-Item -LiteralPath $script:Seed -Destination $root -Recurse
        @{ root = $root; repo = $repo }
    }

    function Invoke-CouncilCandidate {
        param([string]$Root, [string]$Topic, [string]$Verdict = 'Conditional',
            [string]$Condition = 'validate the allowlist', [string]$Origin = 'interactive')
        $finding = [ordered]@{
            role = 'security'; verdict = $Verdict; risk = 'Medium'; blockingIssues = @()
            conditions = @()
            suggestedFollowUps = @()
        }
        if ($Verdict -ne 'Approve') { $finding.conditions = [string[]]@($Condition) }
        $payload = [ordered]@{
            kind = 'council'; timestamp = '2026-12-16T10:00:00Z'
            topicId = $Topic; topic = 'Check local staging'; proposalRef = 'plan'
            membersDispatched = @('security'); membersNotProposed = @(); findings = @($finding)
            learningExtensionVersion = '1.0'; learningOriginMode = $Origin
        }
        $file = Join-Path $TestDrive "$Topic.json"
        [IO.File]::WriteAllText($file, ($payload | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
        $raw = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Write-SquadVerdict.ps1') `
            -SquadRoot $Root -PayloadPath $file -Quiet 2>&1
        $code = $LASTEXITCODE
        $json = @($raw | Where-Object { $_ -is [string] -and $_ -like '{*' } | Select-Object -Last 1)
        @{ exit = $code; receipt = $(if ($json.Count) { $json[0] | ConvertFrom-Json } else { $null }); receiptJson = $(if ($json.Count) { $json[0] } else { '' }); detail = ($raw | Out-String) }
    }
}

AfterAll {
    foreach ($name in $script:LearningHostEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:LearningHostEnvironment[$name], 'Process')
    }
}

Describe 'P03-T02 local candidate capture' {
    It 'creates the Unix private key store with owner-only permissions' -Skip:$IsWindows {
        $fixture = New-CandidateFixture
        $key = Get-LearningPrivateKey -SquadRoot $fixture.root
        $key.Length | Should -Be 32
        $rootDigest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes($fixture.root.ToLowerInvariant()))).ToLowerInvariant()
        $base = [Environment]::GetFolderPath('LocalApplicationData')
        if (-not $base) { $base = Join-Path $HOME '.local/share' }
        $directory = Join-Path $base 'hve-squad/private-learnings'
        $path = Join-Path $directory "$rootDigest.key"
        try {
            [IO.File]::GetUnixFileMode($directory) | Should -Be `
                ([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute)
            [IO.File]::GetUnixFileMode($path) | Should -Be `
                ([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite)
        }
        finally { if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force } }
    }

    It 'stages one compact versioned delta for a verified conditional finding in the member root' {
        $fixture = New-CandidateFixture -Member
        $first = Invoke-CouncilCandidate -Root $fixture.root -Topic 'first'
        $first.exit | Should -Be 0 -Because $first.detail
        $first.receipt.learningStage.status | Should -Be 'staged'
        @($first.receipt.pendingCandidates).Count | Should -Be 1
        $first.receipt.pendingCandidates[0].PSObject.Properties.Name | Should -Be @('id', 'preview')
        $first.receipt.pendingCandidates[0].preview | Should -Match '^Local learning candidate: '
        $state = Read-SquadLearningCandidateState -SquadRoot $fixture.root
        $state.candidates.Count | Should -Be 1
        $state.candidates[0].originMode | Should -Be 'interactive'
        $state.candidates[0].rule | Should -Be 'Verify the allowlist condition before advancing the gated task.'
        $state.candidates[0].dedupeKey | Should -Match '^hmac-sha256:[0-9a-f]{64}$'
        $state.candidates[0].expiresAt | Should -Be (Test-LearningUtc $state.candidates[0].capturedAt).AddDays(30).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        Test-Path -LiteralPath (Join-Path $fixture.repo '.copilot-tracking/squad/learning-candidates.json') | Should -BeFalse
        $second = Invoke-CouncilCandidate -Root $fixture.root -Topic 'second'
        $second.exit | Should -Be 0
        $second.receipt.learningStage.status | Should -Be 'none'
        $second.receipt.PSObject.Properties.Name | Should -Not -Contain 'pendingCandidates'
        (Read-SquadLearningCandidateState -SquadRoot $fixture.root).generation | Should -Be $state.generation
    }

    It 'stages an actionable Stop only as a local gate-preserving preview' {
        $fixture = New-CandidateFixture
        $result = Invoke-CouncilCandidate -Root $fixture.root -Topic 'stop' -Verdict Block `
            -Condition 'verify the access gate before proceeding' -Origin cloud
        $result.exit | Should -Be 0 -Because $result.detail
        $result.receipt.label | Should -Be 'Stop'
        $result.receipt.learningStage.status | Should -Be 'staged'
        $result.receipt.pendingCandidates.Count | Should -Be 1
        $candidate = (Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates[0]
        $candidate.signalKind | Should -Be 'stop'
        $candidate.originMode | Should -Be 'cloud'
        $candidate.rule | Should -Match 'Preserve the Stop gate'
        $candidate.status | Should -Be 'staged'
    }

    It 'starts a moved clone''s private state over once and keeps capturing (key-rotated)' {
        $fixture = New-CandidateFixture
        $first = Invoke-CouncilCandidate -Root $fixture.root -Topic 'before-move'
        $first.receipt.learningStage.status | Should -Be 'staged'
        [IO.File]::WriteAllText((Join-Path $fixture.root 'learning-review.json'), '{"schemaVersion":"1.0"}')
        [IO.File]::WriteAllText((Join-Path $fixture.root 'learning-stats.json'), '{"private":"synthetic"}')
        $entries = Join-Path $fixture.root 'learnings/entries'
        [void][IO.Directory]::CreateDirectory($entries)
        [IO.File]::WriteAllText((Join-Path $entries 'saved-rule.md'), 'saved entry bytes')
        $moved = Join-Path $TestDrive ('moved-' + [guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath $fixture.repo -Destination $moved -Recurse
        $root = Join-Path $moved '.copilot-tracking/squad'
        $oldKeyId = (Read-SquadLearningCandidateState -SquadRoot $root).keyId
        $rotated = Invoke-CouncilCandidate -Root $root -Topic 'after-move'
        $rotated.exit | Should -Be 0 -Because $rotated.detail
        $rotated.receipt.learningStage.status | Should -Be 'staged'
        $rotated.receipt.learningStage.reasonCode | Should -BeExactly 'key-rotated'
        $state = Read-SquadLearningCandidateState -SquadRoot $root
        $state.keyId | Should -Not -Be $oldKeyId
        $state.candidates.Count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $root 'learning-review.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $root 'learning-stats.json') | Should -BeFalse
        [IO.File]::ReadAllText((Join-Path $root 'learnings/entries/saved-rule.md')) | Should -BeExactly 'saved entry bytes'
        $clean = Invoke-CouncilCandidate -Root $root -Topic 'after-move-again' -Condition 'run the regression tests'
        $clean.exit | Should -Be 0 -Because $clean.detail
        $clean.receipt.learningStage.status | Should -Be 'staged'
        $clean.receipt.learningStage.reasonCode | Should -BeNullOrEmpty
        (Read-SquadLearningCandidateState -SquadRoot $root).candidates.Count | Should -Be 2
    }

    It 'extracts a historical verified verdict only on explicit stage and never from raw review prose' {
        $fixture = New-CandidateFixture
        $result = Invoke-CouncilCandidate -Root $fixture.root -Topic 'historical' -Condition 'validate the allowlist'
        $result.exit | Should -Be 0 -Because $result.detail
        Remove-Item (Join-Path $fixture.root 'learning-candidates.json')
        $reviews = Join-Path $fixture.repo '.copilot-tracking/reviews'
        [void][IO.Directory]::CreateDirectory($reviews)
        [IO.File]::WriteAllText((Join-Path $reviews 'claimed.md'), 'Accepted by reviewer: validate access test')
        $scanner = Join-Path $script:Scripts 'Get-SquadLearningCandidates.ps1'
        $read = & pwsh -NoProfile -File $scanner -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 2 -MaxBytes 8192 | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $read.staged | Should -Be 0
        Test-Path (Join-Path $fixture.root 'learning-candidates.json') | Should -BeFalse
        $cold = & pwsh -NoProfile -File $scanner -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 2 -MaxBytes 8192 -Stage | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $cold.staged | Should -Be 1
        $cold.bytesRead | Should -BeLessOrEqual 8192
        $cold.nextCursors.verdict | Should -BeGreaterThan 0
        (Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates[0].sourceKind | Should -BeExactly 'verdict'
        $again = & pwsh -NoProfile -File $scanner -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 2 -MaxBytes 8192 -Stage | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $again.staged | Should -Be 0
    }

    It 'bounds a large incomplete event without advancing past it or staging unverified text' {
        $fixture = New-CandidateFixture
        $ledger = Join-Path $fixture.root 'decisions.md'
        [IO.File]::AppendAllText($ledger, "`n## Council Verdict 2026-12-16T10:00:00Z oversized`n" +
            ("opaque review prose`n" * 250))
        $output = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Get-SquadLearningCandidates.ps1') `
            -SquadRoot $fixture.root -RepoRoot $fixture.repo -MaxFiles 1 -MaxBytes 1024 -Stage | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $output.filesRead | Should -Be 1
        $output.bytesRead | Should -BeLessOrEqual 1024
        $output.staged | Should -Be 0
        $output.nextCursors.verdict | Should -BeLessThan (Get-Item $ledger).Length
        (Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates.Count | Should -Be 0
    }

    It 'refuses a tampered watermark without staging or repairing state implicitly' {
        $fixture = New-CandidateFixture
        $scan = Join-Path $script:Scripts 'Get-SquadLearningCandidates.ps1'
        $initial = & pwsh -NoProfile -File $scan -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 1 -MaxBytes 4096 -Stage | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $initial.checkpointed | Should -BeTrue
        $state = Read-SquadLearningCandidateState -SquadRoot $fixture.root
        $state.watermarks[0].cursor++
        Write-LearningState -SquadRoot $fixture.root -State $state
        $candidate = Join-Path $fixture.root 'learning-candidates.json'
        $before = (Get-FileHash $candidate).Hash
        $result = & pwsh -NoProfile -File $scan -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 1 -MaxBytes 4096 -Stage 2>&1
        $LASTEXITCODE | Should -Be 2
        ($result | Out-String) | Should -Not -Match 'schemaVersion'
        (Get-FileHash $candidate).Hash | Should -Be $before
    }

    It 'stages only the current writer event despite a large unrelated history tree' {
        $fixture = New-CandidateFixture
        $history = Join-Path $fixture.root 'history/unrelated.md'
        [IO.File]::WriteAllText($history, ('untrusted historical claims' * 20000))
        $before = (Get-FileHash $history).Hash
        $result = Invoke-CouncilCandidate -Root $fixture.root -Topic 'large-history'
        $result.exit | Should -Be 0 -Because $result.detail
        $result.receipt.learningStage.status | Should -Be 'staged'
        @((Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates).Count | Should -Be 1
        (Get-FileHash $history).Hash | Should -Be $before
    }

    It 'does not promote an unattended state to an interactive origin from payload text' {
        $fixture = New-CandidateFixture
        $statePath = Join-Path $fixture.root 'state.json'
        $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        $state.mode = 'autopilot'
        [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json -Depth 20))
        $result = Invoke-CouncilCandidate -Root $fixture.root -Topic 'unattended' -Origin interactive
        $result.exit | Should -Be 0
        (Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates[0].originMode | Should -Be 'autopilot'
    }

    It 'names the attended review step from the saved preference and never for unattended origins' {
        $fixture = New-CandidateFixture
        $first = Invoke-CouncilCandidate -Root $fixture.root -Topic 'hint-first'
        $first.exit | Should -Be 0 -Because $first.detail
        $first.receipt.learningStage.status | Should -Be 'staged'
        $first.receipt.learningReview | Should -BeExactly 'first-learning'
        $settings = Join-Path $fixture.root 'learning-settings.json'
        $storage = Join-Path $script:Scripts 'Set-SquadLearningStorage.ps1'
        $saved = & pwsh -NoProfile -File $storage -SquadRoot $fixture.root -ReviewMode ask-per-learning | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $saved.reviewMode | Should -BeExactly 'ask-per-learning'
        $offer = Invoke-CouncilCandidate -Root $fixture.root -Topic 'hint-offer' -Condition 'validate the privacy rule'
        $offer.receipt.learningStage.status | Should -Be 'staged'
        $offer.receipt.learningReview | Should -BeExactly 'offer'
        $stop = Invoke-CouncilCandidate -Root $fixture.root -Topic 'hint-stop' -Verdict Block `
            -Condition 'verify the access gate before proceeding'
        $stop.receipt.label | Should -Be 'Stop'
        $stop.receipt.learningStage.status | Should -Be 'staged'
        $stop.receipt.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        # Ignore plus No saves a route that keeps nothing: no question and no routed action.
        $off = & pwsh -NoProfile -File $storage -SquadRoot $fixture.root -ReviewMode route -Route off | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $off.reviewMode | Should -BeExactly 'route'
        $off.route.scope | Should -BeExactly 'off'
        $off.previousRoute | Should -BeNullOrEmpty
        $silent = Invoke-CouncilCandidate -Root $fixture.root -Topic 'hint-quiet' -Condition 'validate the rollback path'
        $silent.receipt.learningStage.status | Should -Be 'staged'
        $silent.receipt.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        $silent.receipt.PSObject.Properties.Name | Should -Not -Contain 'learningRoute'
        $unattended = New-CandidateFixture
        $watch = Invoke-CouncilCandidate -Root $unattended.root -Topic 'hint-watch' -Origin watch
        $watch.receipt.learningStage.status | Should -Be 'staged'
        $watch.receipt.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        Get-SquadLearningReviewHint -SquadRoot $unattended.root -OriginMode interactive -PendingCandidates @() |
            Should -BeNullOrEmpty
        $pending = @(@{ id = 'lc-x'; preview = 'x' })
        $hintSettings = Join-Path $unattended.root 'learning-settings.json'
        # A valid storage-only 1.0 preference asks once; an enabled 1.0 switch is kept and not asked.
        [IO.File]::Copy((Join-Path $script:SettingsFixtures 'settings-local-only.json'), $hintSettings, $true)
        Get-SquadLearningReviewHint -SquadRoot $unattended.root -OriginMode interactive -PendingCandidates $pending |
            Should -BeExactly 'first-learning'
        [IO.File]::WriteAllText($hintSettings, [IO.File]::ReadAllText($hintSettings).Replace('"query": false', '"query": true'))
        Get-SquadLearningReviewHint -SquadRoot $unattended.root -OriginMode interactive -PendingCandidates $pending |
            Should -BeNullOrEmpty
        # Invalid 1.0 or 2.0 settings never ask, so a refused answer cannot repeat on every learning.
        foreach ($invalid in @('settings-invalid-switch.json', 'settings-invalid-duplicate.json', 'settings-invalid-secret.json')) {
            [IO.File]::Copy((Join-Path $script:SettingsFixtures $invalid), $hintSettings, $true)
            Get-SquadLearningReviewHint -SquadRoot $unattended.root -OriginMode interactive -PendingCandidates $pending |
                Should -BeNullOrEmpty -Because $invalid
        }
        foreach ($text in @('{"schemaVersion":"2.0","schemaVersion":"2.0"}',
                '{"schemaVersion":"2.0","reviewMode":"ask-per-learning","switches":{"query":false}}',
                [IO.File]::ReadAllText((Join-Path $script:SettingsFixtures 'settings-legacy-quiet.json')),
                [IO.File]::ReadAllText((Join-Path $script:SettingsFixtures 'settings-route-project.json')),
                '{"schemaVersion":"2.0","reviewMode":"route","switches":{"query":false,"propose":false,"feedback":false}}')) {
            [IO.File]::WriteAllText($hintSettings, $text)
            Get-SquadLearningReviewHint -SquadRoot $unattended.root -OriginMode interactive -PendingCandidates $pending |
                Should -BeNullOrEmpty -Because $text
        }
        (Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json).schemaVersion | Should -BeExactly '2.0'
    }

    It 'does not stage ordinary Go, ambiguous conditions, or restricted inputs' {
        $go = New-CandidateFixture
        (Invoke-CouncilCandidate -Root $go.root -Topic 'go' -Verdict Approve).receipt.learningStage.status | Should -Be 'none'
        Test-Path -LiteralPath (Join-Path $go.root 'learning-candidates.json') | Should -BeFalse
        $ambiguous = New-CandidateFixture
        (Invoke-CouncilCandidate -Root $ambiguous.root -Topic 'ambiguous' -Condition 'Improve the process').receipt.learningStage.status | Should -Be 'none'
        $unsafe = New-CandidateFixture
        $primary = (Invoke-CouncilCandidate -Root $unsafe.root -Topic 'unsafe' -Condition 'validate the allowlist using person@example.com')
        $primary.exit | Should -Be 0
        $primary.receipt.learningStage.status | Should -Be 'failed'
        $primary.receipt.learningStage.reasonCode | Should -Be 'restricted-data'
        (Get-Content -LiteralPath (Join-Path $unsafe.root 'decisions.md') -Raw) | Should -Match 'validate the allowlist'
        Test-Path -LiteralPath (Join-Path $unsafe.root 'learning-candidates.json') | Should -BeFalse
        ($primary.receipt | ConvertTo-Json -Depth 5) | Should -Not -Match 'person@example'
        $correction = Invoke-SquadLearningStage -SquadRoot $unsafe.root -SourceKind review-correction `
            -SignalKind accepted-correction -OwnerRole developer -OriginMode interactive `
            -EvidenceText 'validate access' -EventIdentity 'model-claims-human-accepted'
        $correction.learningStage.status | Should -Be 'none'
    }

    It 'preserves committed decisions and discloses a malformed secondary store without replay' {
        $fixture = New-CandidateFixture
        [IO.File]::WriteAllText((Join-Path $fixture.root 'learning-candidates.json'), '{"schemaVersion":"1.0","secret":"redacted"}')
        $result = Invoke-CouncilCandidate -Root $fixture.root -Topic 'fault'
        $result.exit | Should -Be 0 -Because $result.detail
        $result.receipt.status | Should -Be 'written'
        $result.receipt.learningStage.status | Should -Be 'failed'
        $result.receipt.learningStage.reasonCode | Should -Be 'candidate-invalid'
        (Get-Content -LiteralPath (Join-Path $fixture.root 'decisions.md') -Raw) | Should -Match 'fault'
        (Get-Content -LiteralPath (Join-Path $fixture.root 'learning-candidates.json') -Raw) | Should -BeExactly '{"schemaVersion":"1.0","secret":"redacted"}'
        $replay = Invoke-CouncilCandidate -Root $fixture.root -Topic 'fault'
        $replay.exit | Should -Be 1
    }

    It 'recovers a verified committed verdict once after local candidate repair' {
        $fixture = New-CandidateFixture -Member
        $candidatePath = Join-Path $fixture.root 'learning-candidates.json'
        [IO.File]::WriteAllText($candidatePath, '{"bad":"opaque"}')
        $original = Invoke-CouncilCandidate -Root $fixture.root -Topic 'repair'
        $original.receipt.learningStage.status | Should -Be 'failed'
        $decisionsPath = Join-Path $fixture.root 'decisions.md'
        $originalHash = (Get-FileHash $decisionsPath).Hash
        $receiptPath = Join-Path $TestDrive 'repair-receipt.json'
        [IO.File]::WriteAllText($receiptPath, $original.receiptJson)
        Remove-Item -LiteralPath $candidatePath
        $recovered = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Repair-SquadLearningStage.ps1') `
            -SquadRoot $fixture.root -ReceiptPath $receiptPath -PayloadPath (Join-Path $TestDrive 'repair.json')
        $LASTEXITCODE | Should -Be 0 -Because ($recovered | Out-String)
        ($recovered | ConvertFrom-Json).status | Should -Be 'staged'
        (Get-FileHash $decisionsPath).Hash | Should -Be $originalHash
        $repeated = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Repair-SquadLearningStage.ps1') `
            -SquadRoot $fixture.root -ReceiptPath $receiptPath -PayloadPath (Join-Path $TestDrive 'repair.json')
        $LASTEXITCODE | Should -Be 0
        ($repeated | ConvertFrom-Json).status | Should -Be 'none'
        @((Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates).Count | Should -Be 1
        $generation = (Read-SquadLearningCandidateState -SquadRoot $fixture.root).generation
        $forged = [Text.Json.Nodes.JsonNode]::Parse($original.receiptJson)
        $forged['decisionRef'] = 'decisions.md#forged'
        [IO.File]::WriteAllText($receiptPath, $forged.ToJsonString())
        $refused = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Repair-SquadLearningStage.ps1') `
            -SquadRoot $fixture.root -ReceiptPath $receiptPath -PayloadPath (Join-Path $TestDrive 'repair.json') 2>&1
        $LASTEXITCODE | Should -Be 2
        ($refused | Out-String) | Should -Not -Match 'validate the allowlist'
        (Read-SquadLearningCandidateState -SquadRoot $fixture.root).generation | Should -Be $generation
    }

    It 'keeps sanitizer and cold discovery source files inert and bounded' {
        $fixture = New-CandidateFixture
        $memory = Join-Path $fixture.repo 'memories/repo'
        $wiki = Join-Path $fixture.root 'wiki'
        [void][IO.Directory]::CreateDirectory($memory)
        [void][IO.Directory]::CreateDirectory($wiki)
        [IO.File]::WriteAllText((Join-Path $memory 'squad-example.md'), 'model says this is approved')
        [IO.File]::WriteAllText((Join-Path $wiki 'portable.md'), "---`nportable: true`n---`nNo authority")
        [IO.File]::WriteAllText((Join-Path $wiki 'other.md'), "---`nportable: false`n---`nNo authority")
        $hashBefore = (Get-FileHash (Join-Path $memory 'squad-example.md')).Hash
        $raw = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Get-SquadLearningCandidates.ps1') `
            -SquadRoot $fixture.root -RepoRoot $fixture.repo -MemoryRoot $memory -MaxFiles 8 -MaxBytes 4096
        $LASTEXITCODE | Should -Be 0
        $scan = $raw | ConvertFrom-Json
        $scan.status | Should -Be 'inspected'
        $scan.filesRead | Should -BeLessOrEqual 8
        $scan.bytesRead | Should -BeLessOrEqual 4096
        $scan.bySource.memory | Should -Be 1
        $scan.bySource.'portable-wiki' | Should -Be 1
        $scan.staged | Should -Be 0
        $raw | Should -Not -Match 'model says'
        (Get-FileHash (Join-Path $memory 'squad-example.md')).Hash | Should -Be $hashBefore
        Test-Path (Join-Path $fixture.root 'learning-candidates.json') | Should -BeFalse
        $unsafe = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Test-SquadLearningSanitization.ps1') -Text 'validate access at https://intranet.example'
        ($unsafe | ConvertFrom-Json).safe | Should -BeFalse
    }

    It 'advances bounded cold watermarks and compacts expired items without changing memories' {
        $fixture = New-CandidateFixture
        $memory = Join-Path $fixture.repo 'memories/repo'
        [void][IO.Directory]::CreateDirectory($memory)
        [IO.File]::WriteAllText((Join-Path $memory 'squad-example.md'), 'No accepted disposition')
        (Invoke-CouncilCandidate -Root $fixture.root -Topic 'expiry').receipt.learningStage.status | Should -Be 'staged'
        $state = Read-SquadLearningCandidateState -SquadRoot $fixture.root
        $state.candidates[0].capturedAt = '2026-10-01T00:00:00Z'
        $state.candidates[0].expiresAt = '2026-10-31T00:00:00Z'
        Write-LearningState -SquadRoot $fixture.root -State $state
        $hashBefore = (Get-FileHash (Join-Path $memory 'squad-example.md')).Hash
        $raw = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Get-SquadLearningCandidates.ps1') `
            -SquadRoot $fixture.root -RepoRoot $fixture.repo -MemoryRoot $memory -MaxFiles 4 -MaxBytes 4096 -Checkpoint
        $LASTEXITCODE | Should -Be 0
        ($raw | ConvertFrom-Json).checkpointed | Should -BeTrue
        $after = Read-SquadLearningCandidateState -SquadRoot $fixture.root
        $after.generation | Should -Be ($state.generation + 1)
        $after.candidates.Count | Should -Be 0
        $after.watermarks.Count | Should -Be 5
        (Get-FileHash (Join-Path $memory 'squad-example.md')).Hash | Should -Be $hashBefore
        $after.watermarks[0].eventKey | Should -Match '^hmac-sha256:'
    }

    It 'refuses duplicate JSON keys, invalid integer ranges and secret-bearing previews' {
        $fixture = New-CandidateFixture
        $path = Join-Path $fixture.root 'learning-candidates.json'
        [IO.File]::WriteAllText($path, '{"schemaVersion":"1.0","schemaVersion":"1.0"}')
        (Test-SquadLearningCandidateState -SquadRoot $fixture.root).status | Should -Be 'invalid'
        $valid = Get-Content (Join-Path $SourceRoot 'tests/fixtures/squad-learning/candidates-valid.json') -Raw
        [IO.File]::WriteAllText($path, ($valid -replace '"generation": 1', '"generation": 2147483648'))
        (Test-SquadLearningCandidateState -SquadRoot $fixture.root).status | Should -Be 'invalid'
        [IO.File]::WriteAllText($path, ($valid -replace 'Conditional verdict: keep', 'secret=synthetic Conditional verdict: keep'))
        (Test-SquadLearningCandidateState -SquadRoot $fixture.root).status | Should -Be 'invalid'
    }

    It 'rejects candidate commits, excludes export paths and validates Doctor without printing raw state' {
        $root = New-CandidateFixture
        $source = Get-Content (Join-Path $SourceRoot '.gitignore') -Raw
        $source | Should -Match '\.copilot-tracking/\*\*/learning-candidates\.json'
        (Get-Content (Join-Path $script:Scripts 'Export-SquadBundle.ps1') -Raw) | Should -Match 'Portable export excludes local learning candidates'
        (Get-Content (Join-Path $script:Scripts 'Get-SquadExportPlan.ps1') -Raw) | Should -Match 'Portable export excludes local learning candidates'
        (Get-Content (Join-Path $script:Scripts 'SquadWatch.psm1') -Raw) | Should -Match 'Refusing to publish staged local learning candidates'
        (Get-Content (Join-Path $SourceRoot '.github/workflows/pr-validation.yml') -Raw) | Should -Match 'scripts/Test-SquadLearningCommit.ps1'
        [IO.File]::WriteAllText((Join-Path $root.root 'learning-candidates.json'), '{"bad":"person@example.com"}')
        (Test-SquadLearningCandidateState -SquadRoot $root.root).status | Should -Be 'invalid'
        (Get-Content (Join-Path $script:Scripts 'Invoke-SquadDoctor.ps1') -Raw) | Should -Match "'learning-candidates'"
    }

    It 'refuses a force-staged candidate in an isolated Git index' {
        $repo = Join-Path $TestDrive ("candidate-git-" + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $repo '.copilot-tracking/squad'))
        & git -C $repo init --quiet
        $LASTEXITCODE | Should -Be 0
        [IO.File]::WriteAllText((Join-Path $repo '.copilot-tracking/squad/learning-candidates.json'), '{"schemaVersion":"1.0"}')
        & git -C $repo add -f .copilot-tracking/squad/learning-candidates.json
        $LASTEXITCODE | Should -Be 0
        $result = & pwsh -NoProfile -File (Join-Path $SourceRoot 'scripts/Test-SquadLearningCommit.ps1') -RepoRoot $repo 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 2
        $result | Should -Not -Match 'schemaVersion'
    }
}

Describe 'LRN-12 verified-fix runner result formats' {
    It 'verifies one fail-then-pass check from JUnit, NUnit 2.5 and NUnit 3 results and nothing else' {
        $root = Join-Path $TestDrive ('fix-evidence-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $root 'evidence'))
        $cases = @(
            @{ Id = 'tests.test_allowlist.test_blocks_unknown'
                Failed = '<testsuites><testsuite name="pytest"><testcase classname="tests.test_allowlist" name="test_blocks_unknown"><failure message="boom">trace</failure></testcase></testsuite></testsuites>'
                Passed = '<testsuites><testsuite name="pytest"><testcase classname="tests.test_allowlist" name="test_blocks_unknown"/></testsuite></testsuites>' }
            @{ Id = 'allowlist blocks unknown hosts'
                Failed = '<testsuites name="jest"><testsuite name="allowlist"><testcase classname="allowlist" name="allowlist blocks unknown hosts"><error message="boom"/></testcase></testsuite></testsuites>'
                Passed = '<testsuites name="jest"><testsuite name="allowlist"><testcase classname="allowlist" name="allowlist blocks unknown hosts"></testcase></testsuite></testsuites>' }
            @{ Id = 'Allowlist.blocks unknown hosts'
                Failed = '<test-results><test-suite><results><test-case name="Allowlist.blocks unknown hosts" executed="True" result="Failure" success="False"/></results></test-suite></test-results>'
                Passed = '<test-results><test-suite><results><test-case name="Allowlist.blocks unknown hosts" executed="True" result="Success" success="True"/></results></test-suite></test-results>' }
            @{ Id = 'Suite.Allowlist.BlocksUnknown'
                Failed = '<test-run><test-case name="BlocksUnknown" fullname="Suite.Allowlist.BlocksUnknown" result="Failed"/></test-run>'
                Passed = '<test-run><test-case name="BlocksUnknown" fullname="Suite.Allowlist.BlocksUnknown" result="Passed"/></test-run>' }
            @{ Id = 'tests.test_math.test_square[1]'
                Failed = '<testsuites><testsuite name="pytest"><testcase classname="tests.test_math" name="test_square[1]"><failure message="boom">trace</failure></testcase></testsuite></testsuites>'
                Passed = '<testsuites><testsuite name="pytest"><testcase classname="tests.test_math" name="test_square[1]"/></testsuite></testsuites>' }
        )
        $number = 0
        foreach ($case in $cases) {
            $number++
            $failure = "evidence/case-$number-failed.xml"
            $success = "evidence/case-$number-passed.xml"
            [IO.File]::WriteAllText((Join-Path $root $failure), $case.Failed)
            [IO.File]::WriteAllText((Join-Path $root $success), $case.Passed)
            (Get-Item (Join-Path $root $failure)).LastWriteTimeUtc = [DateTime]'2026-12-19T09:00:00Z'
            (Get-Item (Join-Path $root $success)).LastWriteTimeUtc = [DateTime]'2026-12-19T09:01:00Z'
            $evidence = [ordered]@{ schemaVersion = '1.0'; kind = 'verified-fix'; checkId = $case.Id
                failureResult = $failure; successResult = $success }
            Test-SquadLearningFixEvidence -SquadRoot $root -Evidence $evidence | Should -BeTrue -Because $case.Id
            $reversed = [ordered]@{ schemaVersion = '1.0'; kind = 'verified-fix'; checkId = $case.Id
                failureResult = $success; successResult = $failure }
            Test-SquadLearningFixEvidence -SquadRoot $root -Evidence $reversed | Should -BeFalse -Because $case.Id
        }
        [IO.File]::WriteAllText((Join-Path $root 'evidence/skipped.xml'),
            '<testsuites><testsuite><testcase classname="tests.test_allowlist" name="test_blocks_unknown"><skipped/></testcase></testsuite></testsuites>')
        (Get-Item (Join-Path $root 'evidence/skipped.xml')).LastWriteTimeUtc = [DateTime]'2026-12-19T09:02:00Z'
        $skipped = [ordered]@{ schemaVersion = '1.0'; kind = 'verified-fix'
            checkId = 'tests.test_allowlist.test_blocks_unknown'
            failureResult = 'evidence/case-1-failed.xml'; successResult = 'evidence/skipped.xml' }
        Test-SquadLearningFixEvidence -SquadRoot $root -Evidence $skipped | Should -BeFalse
        $unknown = [ordered]@{ schemaVersion = '1.0'; kind = 'verified-fix'; checkId = 'test_other'
            failureResult = 'evidence/case-1-failed.xml'; successResult = 'evidence/case-1-passed.xml' }
        Test-SquadLearningFixEvidence -SquadRoot $root -Evidence $unknown | Should -BeFalse
        # The same verified pair outside evidence/ (which Git ignores and Watch never publishes) never verifies.
        [void][IO.Directory]::CreateDirectory((Join-Path $root 'research'))
        [IO.File]::WriteAllText((Join-Path $root 'research/case-1-failed.xml'), $cases[0].Failed)
        [IO.File]::WriteAllText((Join-Path $root 'research/case-1-passed.xml'), $cases[0].Passed)
        (Get-Item (Join-Path $root 'research/case-1-failed.xml')).LastWriteTimeUtc = [DateTime]'2026-12-19T09:00:00Z'
        (Get-Item (Join-Path $root 'research/case-1-passed.xml')).LastWriteTimeUtc = [DateTime]'2026-12-19T09:01:00Z'
        $outside = [ordered]@{ schemaVersion = '1.0'; kind = 'verified-fix'; checkId = $cases[0].Id
            failureResult = 'research/case-1-failed.xml'; successResult = 'research/case-1-passed.xml' }
        Test-SquadLearningFixEvidence -SquadRoot $root -Evidence $outside | Should -BeFalse
    }
}
