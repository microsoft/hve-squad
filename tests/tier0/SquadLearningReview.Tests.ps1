#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Read inside Pester BeforeAll.')]
param([string]$SourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path,
    [string]$PackageRoot)

BeforeAll {
    $script:LearningHostEnvironment = @{}
    foreach ($name in @('GITHUB_ACTIONS', 'COPILOT_CLOUD_AGENT', 'SQUAD_WATCH_RUN_ID')) {
        $script:LearningHostEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
    $script:Repo = (Resolve-Path -LiteralPath $SourceRoot).Path
    if ($PackageRoot) {
        $pluginScripts = Join-Path $PackageRoot 'skills/squad/scripts'
        if (Test-Path -LiteralPath $pluginScripts -PathType Container) {
            $script:Scripts = $pluginScripts
        } else {
            Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
            $script:Scripts = Join-Path (Get-SquadPackageModel -PackageRoot $PackageRoot).SquadSkillRoot 'scripts'
        }
    } else { $script:Scripts = Join-Path $script:Repo 'squad-src/.github/skills/squad/scripts' }
    $script:Seed = Join-Path $script:Repo 'tests/fixtures/scribe-benchmark/seed'
    Import-Module (Join-Path $script:Scripts 'SquadLearningReview.psm1') -Force
    Import-Module (Join-Path $script:Scripts 'SquadWatch.psm1') -Force

    function New-FakeReviewFixture {
        param([string]$Member = '')
        $repo = Join-Path ([IO.Path]::GetTempPath()) ('squad-review-fake-' + [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory((Join-Path $repo '.copilot-tracking'))
        if ($Member) {
            [void][IO.Directory]::CreateDirectory((Join-Path $squad 'members'))
            $root = Join-Path $squad "members/$Member"
        } else { $root = $squad }
        Copy-Item -LiteralPath $script:Seed -Destination $root -Recurse
        [pscustomobject]@{ repo = $repo; root = $root; receipt = (Join-Path $repo 'receipt.json') }
    }

    function New-RealReviewFixture {
        # A project root outside the disposable fake-root naming convention.
        $repo = Join-Path $TestDrive ('real-review-' + [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory((Join-Path $repo '.copilot-tracking'))
        Copy-Item -LiteralPath $script:Seed -Destination $squad -Recurse
        [pscustomobject]@{ repo = $repo; root = $squad; receipt = (Join-Path $repo 'receipt.json') }
    }

    function New-FakeReviewReceipt {
        param($Fixture, [string]$Origin = 'interactive', [switch]$Stop,
            [string]$Topic = 'fake-review', [string]$Condition = 'validate the allowlist')
        $finding = [ordered]@{
            role = 'security'; verdict = $(if ($Stop) { 'Block' } else { 'Conditional' })
            risk = 'Medium'; blockingIssues = @(); conditions = @($Condition)
            suggestedFollowUps = @()
        }
        if ($Stop) { $finding.blockingIssues = @($Condition) }
        $payload = Join-Path $Fixture.repo "verdict-$Topic.json"
        [ordered]@{
            kind = 'council'; timestamp = '2026-12-19T10:00:00Z'; topicId = $Topic
            topic = 'Local fake review'; proposalRef = 'plan'; membersDispatched = @('security')
            membersNotProposed = @(); findings = @($finding)
            learningExtensionVersion = '1.0'; learningOriginMode = $Origin
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $payload -Encoding utf8NoBOM
        $raw = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Write-SquadVerdict.ps1') `
            -SquadRoot $Fixture.root -PayloadPath $payload -Quiet 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($raw | Out-String) }
        $json = @($raw | Where-Object { $_ -is [string] -and $_ -like '{*' } | Select-Object -Last 1)
        if ($json.Count -ne 1) { throw 'No committed writer receipt' }
        [IO.File]::WriteAllText($Fixture.receipt, [string]$json[0], [Text.UTF8Encoding]::new($false))
        ($json[0] | ConvertFrom-Json)
    }

    function Invoke-FakeReview {
        param($Fixture, [string]$Action, [string]$CandidateId,
            [string]$ClaimId = '', [hashtable]$Extra = @{})
        $args = @{
            SquadRoot = $Fixture.root; Action = $Action; ReceiptPath = $Fixture.receipt
            CandidateId = $CandidateId; ClaimId = $ClaimId
            HostIdentity = 'fake-window-one'; FakeDisposableRoot = $true
        }
        if ($Extra.ContainsKey('ManualReview') -and $Extra.ManualReview) {
            $args.Remove('ReceiptPath')
        }
        foreach ($key in $Extra.Keys) { $args[$key] = $Extra[$key] }
        Invoke-SquadLearningReview @args
    }
}

AfterAll {
    foreach ($name in $script:LearningHostEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:LearningHostEnvironment[$name], 'Process')
    }
}

Describe 'P10 private-first fake review lifecycle' {
    It 'refuses an unlabeled host and a false fake-root claim without writing state' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake
            $result = Invoke-SquadLearningReview -SquadRoot $fake.root -Action claim `
                -CandidateId $receipt.pendingCandidates[0].id -ReceiptPath $fake.receipt `
                -HostIdentity 'Fake Window'
            $result.status | Should -Be 'unsupported-host'
            Test-Path (Join-Path $fake.root 'learning-review.json') | Should -BeFalse
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
        $real = New-RealReviewFixture
        $receipt = New-FakeReviewReceipt $real
        $claimed = Invoke-SquadLearningReview -SquadRoot $real.root -Action claim `
            -CandidateId $receipt.pendingCandidates[0].id -ReceiptPath $real.receipt `
            -HostIdentity copilot-cli -FakeDisposableRoot
        $claimed.status | Should -Be 'unsupported-host'
        Test-Path (Join-Path $real.root 'learning-review.json') | Should -BeFalse
    }

    It 'reviews a real project root after an attended first-learning receipt with exact confirmations' {
        $real = New-RealReviewFixture
        $receipt = New-FakeReviewReceipt $real
        $receipt.learningReview | Should -BeExactly 'first-learning'
        $id = $receipt.pendingCandidates[0].id
        $common = @{ SquadRoot = $real.root; ReceiptPath = $real.receipt; CandidateId = $id
            HostIdentity = 'copilot-cli' }
        $offer = Invoke-SquadLearningReview @common -Action offer
        $offer.status | Should -Be 'offered'
        $offer.defaultChoice | Should -Be 'Keep private'
        $offer.choices | Should -Be @('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global')
        Test-Path (Join-Path $real.root 'learning-review.json') | Should -BeFalse
        $claim = Invoke-SquadLearningReview @common -Action claim
        $claim.status | Should -Be 'claimed'
        $choice = @{
            ClaimId = $claim.claimId; Choice = 'Save to this project'; TargetFingerprint = 'local-fingerprint'
            TargetNamespace = 'local-workspace'; TargetCollection = 'local-learnings'
            AdapterVersion = 'local-1'; PolicyVersion = 'policy-1'; ToolVersion = 'tool-1'
            AclFingerprint = 'local-acl'; RouteFingerprint = 'local-route'; ActorIdentity = 'local-person'
        }
        $invalid = $choice.Clone()
        $invalid.TargetFingerprint = 'Not Valid'
        (Invoke-SquadLearningReview @common @invalid -Action choose -ConnectionBindingId 'unused-binding').status |
            Should -Be 'denied'
        (Invoke-SquadLearningReview @common -ClaimId $claim.claimId -Choice 'Save to this project' -Action choose).reasonCode |
            Should -Be 'target-unverified'
        $chosen = Invoke-SquadLearningReview @common @choice -Action choose
        $chosen.status | Should -Be 'confirmation-required'
        $chosen.actionPort | Should -Be 'project-local'
        (Invoke-SquadLearningReview @common @choice -Action approve -ExpectedChoiceDigest $chosen.choiceDigest).status |
            Should -Be 'denied'
        $approved = Invoke-SquadLearningReview @common @choice -Action approve `
            -ExpectedChoiceDigest $chosen.choiceDigest -HumanConfirmed
        $approved.status | Should -Be 'approved'
        $consumed = Invoke-SquadLearningReview @common @choice -Action consume -ExpectedChoiceDigest $chosen.choiceDigest
        $consumed.status | Should -Be 'consumed'
        $consumed.actionPort | Should -Be 'project-local'
        (Invoke-SquadLearningReview @common @choice -Action consume -ExpectedChoiceDigest $chosen.choiceDigest).status |
            Should -Be 'denied'
        # Consuming a choice never writes an entry; save-local needs its own exact entry bytes.
        Test-Path -LiteralPath (Join-Path $real.root 'learnings/entries') | Should -BeFalse
        $state = [IO.File]::ReadAllText((Join-Path $real.root 'learning-review.json'))
        $state | Should -Not -Match 'Local learning candidate|Verify the|copilot-cli'
    }

    It 'offers one real staged safe delta, keeps private by default and claims once across windows' {
        $fake = New-FakeReviewFixture -Member 'issue-42'
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            $offer = Invoke-FakeReview $fake offer $id
            $offer.status | Should -Be 'offered'
            $offer.defaultChoice | Should -Be 'Keep private'
            $offer.choices | Should -Be @('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global')
            Test-Path (Join-Path $fake.root 'learning-review.json') | Should -BeFalse
            $claim = Invoke-FakeReview $fake claim $id
            $claim.status | Should -Be 'claimed'
            $second = Invoke-SquadLearningReview -SquadRoot $fake.root -Action claim -CandidateId $id `
                -ReceiptPath $fake.receipt -HostIdentity fake-window-two -FakeDisposableRoot
            $second.status | Should -Be 'private'
            $state = [IO.File]::ReadAllText((Join-Path $fake.root 'learning-review.json'))
            $state | Should -Not -Match 'Local learning candidate|Verify the|fake-window|validate the'
            @((ConvertFrom-Json $state).claims).Count | Should -Be 1
            $dismiss = Invoke-FakeReview $fake dismiss $id $claim.claimId
            $dismiss.status | Should -Be 'private'
            (Invoke-FakeReview $fake claim $id).status | Should -Be 'private'
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'stages Watch privately and only a fresh explicit fake interactive review may claim it' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake -Origin watch
            $id = $receipt.pendingCandidates[0].id
            (Invoke-FakeReview $fake claim $id -Extra @{ Origin = 'watch' }).status | Should -Be 'staged-private'
            (Invoke-FakeReview $fake offer $id).status | Should -Be 'private'
            $oldReceipt = Join-Path $fake.repo 'old-turn-receipt.json'
            Copy-Item -LiteralPath $fake.receipt -Destination $oldReceipt
            Remove-Item -LiteralPath $fake.receipt -Force
            $intent = [guid]::NewGuid().ToString('N')
            $manual = @{ ManualReview = $true; ManualIntentId = $intent }
            (Invoke-FakeReview $fake offer $id -Extra $manual).status | Should -Be 'offered'
            $claim = Invoke-FakeReview $fake claim $id -Extra $manual
            $claim.status | Should -Be 'claimed'
            (Invoke-FakeReview $fake claim $id -Extra $manual).reasonCode | Should -Be 'manual-intent-replayed'
            (Invoke-FakeReview $fake choose $id $claim.claimId -Extra @{ Choice = 'Save to this project' }).reasonCode |
                Should -Be 'claim-invalid'
            (Invoke-FakeReview $fake choose $id $claim.claimId -Extra ($manual + @{
                Choice = 'Save to this project' })).status | Should -Be 'denied'
            Test-Path -LiteralPath (Join-Path $fake.root 'learnings/entries') | Should -BeFalse
            (Invoke-FakeReview $fake offer $id -Extra @{ ManualReview = $true
                ManualIntentId = [guid]::NewGuid().ToString('N'); ReceiptPath = $oldReceipt }).reasonCode |
                Should -Be 'manual-intent-invalid'
            (Invoke-FakeReview $fake offer $id -Extra @{ ReceiptPath = $oldReceipt }).reasonCode |
                Should -Be 'candidate-ineligible'
            $candidatePath = Join-Path $fake.root 'learning-candidates.json'
            $state = Get-Content -Raw $candidatePath | ConvertFrom-Json -AsHashtable
            $state.candidates[0].status = 'expired'
            [IO.File]::WriteAllText($candidatePath, ($state | ConvertTo-Json -Depth 20 -Compress))
            (Invoke-FakeReview $fake offer $id -Extra @{ ManualReview = $true
                ManualIntentId = [guid]::NewGuid().ToString('N') }).reasonCode | Should -Be 'candidate-ineligible'
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }
    It 'refuses a receipt-free manual revisit when current candidate provenance changes' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake -Origin watch
            $id = $receipt.pendingCandidates[0].id
            Remove-Item -LiteralPath $fake.receipt -Force
            $path = Join-Path $fake.root 'learning-candidates.json'
            $state = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable
            $state.candidates[0].dedupeKey = 'hmac-sha256:' + ('f' * 64)
            [IO.File]::WriteAllText($path, ($state | ConvertTo-Json -Depth 20 -Compress))
            $result = Invoke-FakeReview $fake offer $id -Extra @{
                ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
            $result.reasonCode | Should -Be 'candidate-ineligible'
            Test-Path -LiteralPath (Join-Path $fake.root 'learning-review.json') | Should -BeFalse
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'keeps a second committed candidate private until the first live claim is dismissed' {
        $fake = New-FakeReviewFixture
        try {
            $first = New-FakeReviewReceipt $fake
            $claim = Invoke-FakeReview $fake claim $first.pendingCandidates[0].id
            $claim.status | Should -Be 'claimed'
            $second = New-FakeReviewReceipt $fake -Topic 'other-review' -Condition 'validate privacy'
            $second.learningStage.status | Should -Be 'staged'
            $id = $second.pendingCandidates[0].id
            $active = Invoke-FakeReview $fake offer $id
            $active.status | Should -Be 'private'
            $active.reasonCode | Should -Be 'review-already-active'
            (Invoke-FakeReview $fake dismiss $first.pendingCandidates[0].id $claim.claimId).status |
                Should -Be 'private'
            (Invoke-FakeReview $fake offer $id).status | Should -Be 'offered'
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'refuses quiet and Stop deltas without a claim or approval side effect' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake -Stop
            $id = $receipt.pendingCandidates[0].id
            (Invoke-FakeReview $fake claim $id).status | Should -Be 'private'
            Test-Path (Join-Path $fake.root 'learning-review.json') | Should -BeFalse
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'requires a separate exact choice confirmation, refuses setup, route drift and replay' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            $claim = Invoke-FakeReview $fake claim $id
            $base = @{
                Choice = 'Propose to organization'; ConnectionBindingId = 'org-only'
                TargetFingerprint = 'fingerprint-1'; TargetNamespace = 'org-ns'
                TargetCollection = 'learning-review'; AdapterVersion = 'adapter-1'
                PolicyVersion = 'policy-1'; ToolVersion = 'tool-1'; AclFingerprint = 'acl-1'
                RouteFingerprint = 'route-1'; ActorIdentity = 'fake-person'
            }
            (Invoke-FakeReview $fake choose $id $claim.claimId -Extra @{ Choice = 'Propose to organization' }).status |
                Should -Be 'setup-required'
            $chosen = Invoke-FakeReview $fake choose $id $claim.claimId -Extra $base
            $chosen.status | Should -Be 'confirmation-required'
            (Invoke-FakeReview $fake consume $id $claim.claimId -Extra ($base + @{ ExpectedChoiceDigest = $chosen.choiceDigest })).status |
                Should -Be 'denied'
            $approval = $base.Clone()
            $approval.ExpectedChoiceDigest = $chosen.choiceDigest
            $approval.HumanConfirmed = $true
            $approval.RouteFingerprint = 'route-changed'
            (Invoke-FakeReview $fake approve $id $claim.claimId -Extra $approval).status | Should -Be 'denied'
            $approval.RouteFingerprint = 'route-1'
            (Invoke-FakeReview $fake approve $id $claim.claimId -Extra $approval).status | Should -Be 'approved-fake-only'
            $consume = $approval.Clone()
            $consume.Remove('HumanConfirmed')
            (Invoke-FakeReview $fake consume $id $claim.claimId -Extra $consume).status | Should -Be 'consumed-fake-only'
            (Invoke-FakeReview $fake consume $id $claim.claimId -Extra $consume).status | Should -Be 'denied'
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'maps the displayed public Global choice to only the public fake port in the wrapper' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            $claim = Invoke-FakeReview $fake claim $id
            $wrapper = Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1'
            $target = @{
                SquadRoot = $fake.root; CandidateId = $id; ClaimId = $claim.claimId
                ReceiptPath = $fake.receipt; HostIdentity = 'fake-window-one'; FakeDisposableRoot = $true
                ConnectionBindingId = 'public-only'; TargetFingerprint = 'global-fingerprint'
                TargetNamespace = 'public-ns'; TargetCollection = 'global-learnings'
                AdapterVersion = 'adapter-1'; PolicyVersion = 'policy-1'; ToolVersion = 'tool-1'
                AclFingerprint = 'public-acl'; RouteFingerprint = 'public-route'
                ActorIdentity = 'fake-person'
            }
            $public = (& $wrapper @target -Action choose -Choice 'Propose publicly to Global' | ConvertFrom-Json)
            $public.status | Should -Be 'confirmation-required'
            $public.choice | Should -BeExactly 'Propose publicly to Global'
            $public.actionPort | Should -BeExactly 'fake-global-proposal'
            $target.Choice = 'Propose to organization'
            $orgFixture = New-FakeReviewFixture
            try {
                $orgReceipt = New-FakeReviewReceipt $orgFixture
                $orgId = $orgReceipt.pendingCandidates[0].id
                $orgClaim = Invoke-FakeReview $orgFixture claim $orgId
                $orgTarget = $target.Clone()
                $orgTarget.SquadRoot = $orgFixture.root
                $orgTarget.ReceiptPath = $orgFixture.receipt
                $orgTarget.CandidateId = $orgId
                $orgTarget.ClaimId = $orgClaim.claimId
                $org = (& $wrapper @orgTarget -Action choose | ConvertFrom-Json)
                $org.actionPort | Should -BeExactly 'fake-organization-proposal'
                $org.choiceDigest | Should -Not -BeExactly $public.choiceDigest
            } finally { Remove-Item -LiteralPath $orgFixture.repo -Recurse -Force }
            { Invoke-FakeReview $fake choose $id $claim.claimId -Extra @{
                Choice = 'Propose to Global' } } | Should -Throw
            $target.Choice = 'Propose publicly to Global'
            $target.ExpectedChoiceDigest = $org.choiceDigest
            $target.HumanConfirmed = $true
            (Invoke-FakeReview $fake approve $id $claim.claimId -Extra $target).reasonCode |
                Should -Be 'approval-invalid'
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'writes one local entry only after a distinct exact entry confirmation and never auto-indexes it' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            [IO.Directory]::CreateDirectory((Join-Path $fake.root 'learnings/entries')) | Out-Null
            $claim = Invoke-FakeReview $fake claim $id
            $choice = @{
                Choice = 'Save to this project'; TargetFingerprint = 'local-fingerprint'
                TargetNamespace = 'local-workspace'; TargetCollection = 'local-learnings'
                AdapterVersion = 'local-1'; PolicyVersion = 'policy-1'; ToolVersion = 'tool-1'
                AclFingerprint = 'local-acl'; RouteFingerprint = 'local-route'
                ActorIdentity = 'fake-person'
            }
            $chosen = Invoke-FakeReview $fake choose $id $claim.claimId -Extra $choice
            $chosen.status | Should -Be 'confirmation-required'
            $entryArgs = @{
                CandidateId = $id; SquadRoot = $fake.root; DestinationRoot = $fake.root
                Slug = 'verify-fake-gate'; SourceContext = 'General verified event'
                Profiles = @('*'); Packs = @('*'); Roles = @('coordinator')
                DateAdded = '2026-12-19'; LastVerified = '2026-12-19'
                Scope = 'local'; Action = 'local'
            }
            $entryPreview = (& (Join-Path $script:Scripts 'New-SquadLearningEntry.ps1') @entryArgs |
                ConvertFrom-Json)
            $entryPreview.status | Should -Be 'preview'
            @((Get-ChildItem (Join-Path $fake.root 'learnings/entries') -File)).Count | Should -Be 0
            $approvedChoice = $choice.Clone()
            $approvedChoice.ExpectedChoiceDigest = $chosen.choiceDigest
            $approvedChoice.HumanConfirmed = $true
            (Invoke-FakeReview $fake approve $id $claim.claimId -Extra $approvedChoice).status |
                Should -Be 'approved-fake-only'
            $saveArgs = $approvedChoice.Clone()
            $saveArgs.SquadRoot = $fake.root
            $saveArgs.Action = 'save-local'
            $saveArgs.CandidateId = $id
            $saveArgs.ClaimId = $claim.claimId
            $saveArgs.HostIdentity = 'fake-window-one'
            $saveArgs.FakeDisposableRoot = $true
            $saveArgs.DestinationRoot = $fake.root
            $saveArgs.Slug = $entryArgs.Slug
            $saveArgs.SourceContext = $entryArgs.SourceContext
            $saveArgs.Profiles = $entryArgs.Profiles
            $saveArgs.Packs = $entryArgs.Packs
            $saveArgs.Roles = $entryArgs.Roles
            $saveArgs.DateAdded = $entryArgs.DateAdded
            $saveArgs.LastVerified = $entryArgs.LastVerified
            $saveArgs.EntryConfirmed = $true
            $saveArgs.ExpectedEntryDigest = $entryPreview.digest
            $saveArgs.ExpectedEntryBytes = [string]$entryPreview.utf8Bytes
            $wrong = $saveArgs.Clone()
            $wrong.ExpectedEntryDigest = 'sha256:' + ('0' * 64)
            $denied = (& (Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1') @wrong |
                ConvertFrom-Json)
            $denied.status | Should -Be 'denied'
            @((Get-ChildItem (Join-Path $fake.root 'learnings/entries') -File)).Count | Should -Be 0
            $saved = (& (Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1') @saveArgs |
                ConvertFrom-Json)
            $saved.status | Should -Be 'saved-local'
            $saved.indexStatus | Should -Be 'separate-review-required'
            Test-Path (Join-Path $fake.root $entryPreview.entryPath) | Should -BeTrue
            Test-Path (Join-Path $fake.root 'learnings/index.json') | Should -BeFalse
            $replayed = (& (Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1') @saveArgs |
                ConvertFrom-Json)
            $replayed.status | Should -Be 'denied'
            @((Get-ChildItem (Join-Path $fake.root 'learnings/entries') -File)).Count | Should -Be 1
            $indexArgs = @{
                CorpusRoot = (Join-Path $fake.root 'learnings')
                SourceId = ('b' * 32); SourceKind = 'workspace'; Scope = 'local'
                Generation = 1; GeneratedAt = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            }
            $indexScript = Join-Path $script:Scripts 'New-SquadLearningIndex.ps1'
            $indexPreview = (& $indexScript @indexArgs | ConvertFrom-Json)
            $indexPreview.status | Should -Be 'preview'
            Test-Path (Join-Path $fake.root 'learnings/index.json') | Should -BeFalse
            $indexApproval = & $indexScript @indexArgs -Write -Confirmed `
                -ExpectedDigest $indexPreview.digest -ExpectedBytes ([string]$indexPreview.utf8Bytes) |
                ConvertFrom-Json
            $indexApproval.status | Should -Be 'written-local'
            Test-Path (Join-Path $fake.root 'learnings/index.json') | Should -BeTrue
            Test-Path (Join-Path $fake.root 'learnings/provenance.json') | Should -BeTrue
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }
}

Describe 'CP-05 Git and Watch private-state egress' {
    It 'ignores, rejects force-added/tracked records and refuses a Watch patch across roots' {
        $repo = Join-Path ([IO.Path]::GetTempPath()) ('squad-review-fake-' + [guid]::NewGuid().ToString('N'))
        try {
            [void][IO.Directory]::CreateDirectory($repo)
            Copy-Item -LiteralPath (Join-Path $script:Repo '.gitignore') -Destination (Join-Path $repo '.gitignore')
            & git -C $repo init -q
            $LASTEXITCODE | Should -Be 0
            foreach ($relative in @(
                '.copilot-tracking/squad/learning-review.json',
                '.copilot-tracking/squad/members/issue-12/learning-review.json',
                '.copilot-tracking/squad/members/pr-34/learning-review.json',
                '.copilot-tracking/squad/members/product/pending-approval.json',
                ('.copilot-tracking/squad/members/issue-12/.learning-review-' + ('a' * 32) + '.tmp')
            )) {
                $path = Join-Path $repo $relative
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                [IO.File]::WriteAllText($path, '{"private":"synthetic"}')
                & git -C $repo check-ignore -q $relative
                $LASTEXITCODE | Should -Be 0 -Because $relative
                & git -C $repo add -f -- $relative
                $LASTEXITCODE | Should -Be 0
                $guard = & pwsh -NoProfile -File (Join-Path $script:Repo 'scripts/Test-SquadLearningCommit.ps1') -RepoRoot $repo 2>&1
                $LASTEXITCODE | Should -Be 2
                ($guard | Out-String) | Should -Not -Match 'synthetic'
                $patch = Join-Path $repo 'handoff.patch'
                { New-SquadWatchHandoff -WorkspaceRoot $repo -MemberRoot (Join-Path $repo '.copilot-tracking/squad') `
                    -PatchPath $patch -Confirm:$false } | Should -Throw '*tracked private learning state*'
                Test-Path $patch | Should -BeFalse
                & git -C $repo rm --cached -q -- $relative
                $LASTEXITCODE | Should -Be 0
            }
        } finally {
            if (Test-Path -LiteralPath $repo) { Remove-Item -LiteralPath $repo -Recurse -Force }
        }
    }
}
