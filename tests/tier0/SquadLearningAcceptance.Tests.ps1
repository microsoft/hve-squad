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
    Import-Module (Join-Path $script:Scripts 'SquadLearningCandidates.psm1') -Force

    function New-AcceptanceFixture {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
            Justification = 'Creates only isolated Pester TestDrive fixtures.')]
        [CmdletBinding()]
        param([switch]$Member)
        $repo = Join-Path $TestDrive ('acceptance-' + [guid]::NewGuid().ToString('N'))
        $root = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory((Join-Path $repo '.copilot-tracking'))
        if ($Member) {
            [void][IO.Directory]::CreateDirectory((Join-Path $root 'members'))
            $root = Join-Path $root 'members/alpha'
        }
        Copy-Item -LiteralPath $script:Seed -Destination $root -Recurse
        $reviews = Join-Path $repo '.copilot-tracking/reviews'
        [void][IO.Directory]::CreateDirectory($reviews)
        $review = Join-Path $reviews 'access-correction.md'
        [IO.File]::WriteAllText($review, "# Review correction`nValidate the access test.`n", [Text.UTF8Encoding]::new($false))
        @{ root = $root; repo = $repo; review = $review; ref = '.copilot-tracking/reviews/access-correction.md' }
    }

    function Invoke-Acceptance {
        param($Fixture, [string]$ReviewRef = $Fixture.ref, [switch]$Confirmed)
        $cliArgs = @('-NoProfile', '-File', (Join-Path $script:Scripts 'Write-SquadLearningAcceptance.ps1'),
            '-SquadRoot', $Fixture.root, '-ReviewRef', $ReviewRef,
            '-TopicId', 'access-correction', '-Turn', '2', '-OwnerRole', 'developer')
        if ($Confirmed) { $cliArgs += '-Confirmed' }
        $output = & pwsh @cliArgs 2>&1
        $json = @($output | Where-Object { $_ -is [string] -and $_ -like '{*' } | Select-Object -Last 1)
        @{ exit = $LASTEXITCODE; receipt = $(if ($json.Count) { $json[0] | ConvertFrom-Json -AsHashtable } else { $null })
            detail = ($output | Out-String) }
    }
}

AfterAll {
    foreach ($name in $script:LearningHostEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:LearningHostEnvironment[$name], 'Process')
    }
}

Describe 'Confirmed human-accepted review correction' {
    It 'writes one digest- and proof-bound member decision and stages a local candidate' {
        $fixture = New-AcceptanceFixture -Member
        $original = [IO.File]::ReadAllBytes((Join-Path $fixture.root 'decisions.md'))
        $result = Invoke-Acceptance -Fixture $fixture -Confirmed
        $result.exit | Should -Be 0 -Because $result.detail
        $result.receipt.learningStage.status | Should -Be 'staged'
        $evidence = $result.receipt.learningEvidence
        $evidence.correctionDigest | Should -BeExactly ('sha256:' + (Get-FileHash $fixture.review).Hash.ToLowerInvariant())
        $evidence.decisionRef | Should -Match '^\.copilot-tracking/squad/members/alpha/decisions.md#human-accepted-review-correction-'
        $decision = [IO.File]::ReadAllText((Join-Path $fixture.root 'decisions.md'))
        $decision | Should -Match '(?m)^\* Accepted: yes\r?$'
        $decision | Should -Match '(?m)^\* Decision: user-accepted-correction\r?$'
        $decision | Should -Match '(?m)^\* Turn: 2\r?$'
        $decision | Should -Match '(?m)^\* Acceptance Proof: hmac-sha256:[0-9a-f]{64}\r?$'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $fixture.root 'decisions.md'))[0..($original.Length - 1)]) |
            Should -BeExactly ([Convert]::ToBase64String($original))
        (Test-SquadLearningAcceptanceEvidence -SquadRoot $fixture.root -Evidence $evidence).topicId |
            Should -BeExactly 'access-correction'
        (Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates[0].signalKind |
            Should -BeExactly 'accepted-correction'
        $repeat = Invoke-Acceptance -Fixture $fixture -Confirmed
        $repeat.exit | Should -Be 2
        @([regex]::Matches([IO.File]::ReadAllText((Join-Path $fixture.root 'decisions.md')),
            '(?m)^## Human Accepted Review Correction ')).Count | Should -Be 1
    }

    It 'names the attended review step only outside Watch and Cloud runs' {
        $fixture = New-AcceptanceFixture
        $result = Invoke-Acceptance -Fixture $fixture -Confirmed
        $result.exit | Should -Be 0 -Because $result.detail
        $result.receipt.learningStage.status | Should -Be 'staged'
        $result.receipt.learningReview | Should -BeExactly 'first-learning'
        $watch = New-AcceptanceFixture
        [Environment]::SetEnvironmentVariable('SQUAD_WATCH_RUN_ID', 'watch-run-1', 'Process')
        try { $watched = Invoke-Acceptance -Fixture $watch -Confirmed }
        finally { [Environment]::SetEnvironmentVariable('SQUAD_WATCH_RUN_ID', $null, 'Process') }
        $watched.exit | Should -Be 0 -Because $watched.detail
        $watched.receipt.learningStage.status | Should -Be 'staged'
        $watched.receipt.Keys | Should -Not -Contain 'learningReview'
        (Read-SquadLearningCandidateState -SquadRoot $watch.root).candidates[0].originMode | Should -BeExactly 'watch'
    }

    It 'follows a saved standing route for the owner role, but never in a Watch run (LRN-22)' {
        $fixture = New-AcceptanceFixture
        $storage = Join-Path $script:Scripts 'Set-SquadLearningStorage.ps1'
        $null = & pwsh -NoProfile -File $storage -SquadRoot $fixture.root -ReviewMode route -Route private
        $LASTEXITCODE | Should -Be 0
        $result = Invoke-Acceptance -Fixture $fixture -Confirmed
        $result.exit | Should -Be 0 -Because $result.detail
        $result.receipt.status | Should -BeExactly 'written'
        $result.receipt.Keys | Should -Not -Contain 'learningReview'
        $result.receipt.learningRoute.status | Should -BeExactly 'saved'
        $result.receipt.learningRoute.scope | Should -BeExactly 'private'
        $result.receipt.learningRoute.id | Should -Match '^LL-[0-9a-f]{32}$'
        $entry = @(Get-ChildItem -LiteralPath (Join-Path $fixture.root 'learnings/entries') -Filter '*.md')
        $entry.Count | Should -Be 1
        [IO.File]::ReadAllText($entry[0].FullName) | Should -Match '(?m)^roles: \["developer"\]$'
        $watch = New-AcceptanceFixture
        $null = & pwsh -NoProfile -File $storage -SquadRoot $watch.root -ReviewMode route -Route private
        [Environment]::SetEnvironmentVariable('SQUAD_WATCH_RUN_ID', 'watch-run-2', 'Process')
        try { $watched = Invoke-Acceptance -Fixture $watch -Confirmed }
        finally { [Environment]::SetEnvironmentVariable('SQUAD_WATCH_RUN_ID', $null, 'Process') }
        $watched.exit | Should -Be 0 -Because $watched.detail
        $watched.receipt.Keys | Should -Not -Contain 'learningRoute'
        Test-Path -LiteralPath (Join-Path $watch.root 'learnings') | Should -BeFalse
    }

    It 'refuses absent confirmation, replay, URLs, traversal, links and invalid UTF-8 without changing the ledger' {
        $fixture = New-AcceptanceFixture
        $ledger = Join-Path $fixture.root 'decisions.md'
        $before = (Get-FileHash $ledger).Hash
        (Invoke-Acceptance -Fixture $fixture).exit | Should -Be 2
        foreach ($ref in @('../access-correction.md', 'https://example.test/review.md',
                '.copilot-tracking/reviews/access-correction.md#fix', '.copilot-tracking\reviews\access-correction.md')) {
            (Invoke-Acceptance -Fixture $fixture -ReviewRef $ref -Confirmed).exit | Should -Be 2
        }
        $link = Join-Path (Split-Path -Parent $fixture.review) 'linked.md'
        $linkCreated = $false
        try {
            [void](New-Item -ItemType SymbolicLink -Path $link -Target $fixture.review -ErrorAction Stop)
            $linkCreated = $true
        } catch { Write-Verbose 'Symbolic links unavailable in this test environment.' }
        if ($linkCreated) {
            try { (Invoke-Acceptance -Fixture $fixture -ReviewRef '.copilot-tracking/reviews/linked.md' -Confirmed).exit | Should -Be 2 }
            finally { Remove-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue }
        }
        [IO.File]::WriteAllBytes($fixture.review, [byte[]]@(0xff, 0xfe, 0xfd))
        (Invoke-Acceptance -Fixture $fixture -Confirmed).exit | Should -Be 2
        (Get-FileHash $ledger).Hash | Should -Be $before
        Test-Path (Join-Path $fixture.root 'learning-candidates.json') | Should -BeFalse
    }

    It 'rejects digest drift, unauthenticated ledger text and altered evidence even after a valid confirmation' {
        $fixture = New-AcceptanceFixture
        $result = Invoke-Acceptance -Fixture $fixture -Confirmed
        $result.exit | Should -Be 0 -Because $result.detail
        $evidence = $result.receipt.learningEvidence
        $forged = $evidence.Clone()
        $forged.eventIdentity = 'model-says-accepted'
        Test-SquadLearningAcceptanceEvidence -SquadRoot $fixture.root -Evidence $forged | Should -BeNullOrEmpty
        $forged = $evidence.Clone()
        $forged['accepted'] = $true
        Test-SquadLearningAcceptanceEvidence -SquadRoot $fixture.root -Evidence $forged | Should -BeNullOrEmpty
        Remove-Item (Join-Path $fixture.root 'learning-candidates.json')
        $original = [IO.File]::ReadAllBytes($fixture.review)
        [IO.File]::AppendAllText($fixture.review, "changed`n")
        Test-SquadLearningAcceptanceEvidence -SquadRoot $fixture.root -Evidence $evidence | Should -BeNullOrEmpty
        $stage = Invoke-SquadLearningStage -SquadRoot $fixture.root -SourceKind review-correction -SignalKind accepted-correction `
            -OwnerRole developer -OriginMode interactive -EvidenceText 'access-correction' -EventIdentity $evidence.eventIdentity `
            -LearningEvidence $evidence
        $stage.learningStage.status | Should -Be 'none'
        Test-Path (Join-Path $fixture.root 'learning-candidates.json') | Should -BeFalse
        [IO.File]::WriteAllBytes($fixture.review, $original)
        $ledger = Join-Path $fixture.root 'decisions.md'
        [IO.File]::AppendAllText($ledger, "* Accepted: yes`n")
        Test-SquadLearningAcceptanceEvidence -SquadRoot $fixture.root -Evidence $evidence | Should -BeNullOrEmpty
    }

    It 'extracts a historical accepted event only with explicit staging and advances a deduped byte cursor' {
        $fixture = New-AcceptanceFixture
        $result = Invoke-Acceptance -Fixture $fixture -Confirmed
        $result.exit | Should -Be 0 -Because $result.detail
        Remove-Item (Join-Path $fixture.root 'learning-candidates.json')
        $scriptPath = Join-Path $script:Scripts 'Get-SquadLearningCandidates.ps1'
        $readonly = & pwsh -NoProfile -File $scriptPath -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 1 -MaxBytes 4096 | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $readonly.staged | Should -Be 0
        Test-Path (Join-Path $fixture.root 'learning-candidates.json') | Should -BeFalse
        $cold = & pwsh -NoProfile -File $scriptPath -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 1 -MaxBytes 4096 -Stage | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $cold.staged | Should -Be 1
        $cold.filesRead | Should -BeLessOrEqual 1
        $cold.bytesRead | Should -BeLessOrEqual 4096
        $cold.nextCursors.verdict | Should -BeGreaterThan 0
        $cold.nextCursors.'review-correction' | Should -Be $cold.nextCursors.verdict
        $again = & pwsh -NoProfile -File $scriptPath -SquadRoot $fixture.root -RepoRoot $fixture.repo `
            -MaxFiles 1 -MaxBytes 4096 -Stage | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $again.staged | Should -Be 0
        @((Read-SquadLearningCandidateState -SquadRoot $fixture.root).candidates).Count | Should -Be 1
    }
}
