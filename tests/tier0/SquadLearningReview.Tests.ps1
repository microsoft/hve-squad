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
    Import-Module (Join-Path $script:Scripts 'SquadPrivateLearningPaths.psm1') -ErrorAction Stop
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

    function ConvertTo-IndexArgument {
        # ConvertFrom-Json turns the offered UTC GeneratedAt text into a DateTime;
        # restore the exact string the index preview was computed with.
        param($Arguments)
        $result = @{}
        foreach ($property in $Arguments.PSObject.Properties) { $result[$property.Name] = $property.Value }
        if ($result.GeneratedAt -is [DateTime]) {
            $result.GeneratedAt = $result.GeneratedAt.ToUniversalTime().ToString(
                "yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
        }
        $result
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

    It 'keeps a learning private with one decide bound to the previewed entry, selected only for that root (LRN-21)' {
        $real = New-RealReviewFixture
        $receipt = New-FakeReviewReceipt $real
        $receipt.learningReview | Should -BeExactly 'first-learning'
        $id = $receipt.pendingCandidates[0].id
        $wrapper = Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1'
        $common = @{ SquadRoot = $real.root; ReceiptPath = $real.receipt; CandidateId = $id; HostIdentity = 'copilot-cli' }
        $offer = & $wrapper @common -Action offer | ConvertFrom-Json
        $offer.status | Should -Be 'offered'
        $offer.defaultChoice | Should -Be 'Keep private'
        $offer.choices | Should -Be @('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global', 'Ignore')
        $offer.previews.private.status | Should -Be 'preview'
        $offer.previews.private.entryContent | Should -Match '(?m)^scope: "local"$'
        $offer.previews.project.entryContent | Should -Match '(?m)^scope: "project"$'
        # Offering writes nothing: no claim, no entry folder, no project folder.
        Test-Path (Join-Path $real.root 'learning-review.json') | Should -BeFalse
        Test-Path (Join-Path $real.root 'learnings') | Should -BeFalse
        Test-Path (Join-Path $real.repo '.github') | Should -BeFalse
        $claim = & $wrapper @common -Action claim | ConvertFrom-Json
        $claim.status | Should -Be 'claimed'
        $claim.previews.private.previewDigest | Should -BeExactly $offer.previews.private.previewDigest
        $claim.previews.private.target | Should -Match '^private:[0-9a-f]{32}$'
        $claim.previews.project.target | Should -Match '^project:[0-9a-f]{32}$'
        $claim.previews.private.audience | Should -BeExactly 'only your briefs in this clone'
        $common.ClaimId = $claim.claimId
        $digest = $claim.previews.private.previewDigest
        (& $wrapper @common -Action decide -Choice 'Keep private' -ExpectedPreviewDigest $digest |
            ConvertFrom-Json).reasonCode | Should -Be 'decision-invalid'
        (& $wrapper @common -Action decide -Choice 'Keep private' -HumanConfirmed `
            -ExpectedPreviewDigest ('sha256:' + ('0' * 64)) | ConvertFrom-Json).reasonCode | Should -Be 'entry-drift'
        # An organization answer is bound to its own projection preview, not the private entry digest.
        (& $wrapper @common -Action decide -Choice 'Propose to organization' -HumanConfirmed `
            -ExpectedPreviewDigest $digest | ConvertFrom-Json).reasonCode | Should -Be 'entry-drift'
        Test-Path (Join-Path $real.root 'learnings') | Should -BeFalse
        $saved = & $wrapper @common -Action decide -Choice 'Keep private' -HumanConfirmed `
            -ExpectedPreviewDigest $digest | ConvertFrom-Json
        $saved.status | Should -Be 'saved-private'
        $saved.id | Should -Match '^LL-[0-9a-f]{32}$'
        $saved.actionPort | Should -Be 'private-entry'
        $saved.indexStatus | Should -Be 'refreshed'
        [IO.File]::ReadAllText((Join-Path $real.root $claim.previews.private.entryPath)) |
            Should -BeExactly $claim.previews.private.entryContent
        Test-Path (Join-Path $real.root 'learnings/index.json') | Should -BeTrue
        Test-Path (Join-Path $real.repo '.github/squad-learnings') | Should -BeFalse
        # The decision was consumed; a replay writes nothing.
        (& $wrapper @common -Action decide -Choice 'Keep private' -HumanConfirmed `
            -ExpectedPreviewDigest $digest | ConvertFrom-Json).status | Should -Be 'denied'
        @(Get-ChildItem (Join-Path $real.root 'learnings/entries') -File).Count | Should -Be 1
        Import-Module (Join-Path $script:Scripts 'SquadLearnings.psm1') -Force
        $resolve = {
            param([string]$Root)
            Get-SquadLearnings -RepoRoot $real.repo -SquadRoot $Root -SkillRoot (Join-Path $real.repo 'no-skill') `
                -UserRoot (Join-Path $real.repo 'no-home') -ActiveProfile 'default'
        }
        $selected = & $resolve $real.root
        $selected.learnings.status | Should -Be 'selected'
        @($selected.learnings.selected | ForEach-Object id) | Should -Contain $saved.id
        # A private entry is used only for the root that saved it.
        $member = Join-Path $real.root 'members/other'
        [void][IO.Directory]::CreateDirectory($member)
        @((& $resolve $member).learnings.selected | ForEach-Object id) | Should -Not -Contain $saved.id
        $state = [IO.File]::ReadAllText((Join-Path $real.root 'learning-review.json'))
        $state | Should -Not -Match 'Local learning candidate|Verify the|copilot-cli'
    }

    It 'saves a project learning to the tracked folder, refreshes its derived index and ranks it above private (LRN-20, LRN-21)' {
        $real = New-RealReviewFixture
        Copy-Item -LiteralPath (Join-Path $script:Repo '.gitignore') -Destination (Join-Path $real.repo '.gitignore')
        & git -C $real.repo init -q
        $LASTEXITCODE | Should -Be 0
        $receipt = New-FakeReviewReceipt $real
        $id = $receipt.pendingCandidates[0].id
        $wrapper = Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1'
        $common = @{ SquadRoot = $real.root; ReceiptPath = $real.receipt; CandidateId = $id; HostIdentity = 'copilot-cli' }
        $claim = & $wrapper @common -Action claim | ConvertFrom-Json
        $claim.status | Should -Be 'claimed'
        $common.ClaimId = $claim.claimId
        # Organization and Global keep their exact bound targets.
        (& $wrapper @common -Action choose -Choice 'Propose to organization' -ConnectionBindingId 'org-only' |
            ConvertFrom-Json).reasonCode | Should -Be 'target-unverified'
        (& $wrapper @common -Action choose -Choice 'Save to this project' | ConvertFrom-Json).reasonCode |
            Should -Be 'choice-invalid'
        $project = $claim.previews.project
        $project.destination | Should -Match '^\.github/squad-learnings/entries/allowlist-condition-[0-9a-f]{8}\.md$'
        $saved = & $wrapper @common -Action decide -Choice 'Save to this project' -HumanConfirmed `
            -ExpectedPreviewDigest $project.previewDigest | ConvertFrom-Json
        $saved.status | Should -Be 'saved-project'
        $saved.id | Should -Match '^PL-[0-9a-f]{32}$'
        $saved.indexStatus | Should -Be 'refreshed'
        $saved.entryPath | Should -BeExactly $project.destination
        [IO.File]::ReadAllText((Join-Path $real.repo $saved.entryPath)) | Should -BeExactly $project.entryContent
        foreach ($name in @('index.json', 'provenance.json', 'manifest.json')) {
            Test-Path (Join-Path $real.root "learnings/project-index/$name") | Should -BeTrue -Because $name
        }
        # The tracked folder never holds its own index.
        @(Get-ChildItem (Join-Path $real.repo '.github/squad-learnings') -Recurse -File |
            ForEach-Object Name) | Should -Be @([IO.Path]::GetFileName($saved.entryPath))
        $status = @(& git -C $real.repo status --porcelain --untracked-files=all)
        $status | Should -Contain "?? $($saved.entryPath)"
        @($status | Where-Object { $_ -match 'project-index|learning-' }).Count | Should -Be 0
        # A second learning kept private ranks below the reviewed project entry.
        $second = New-FakeReviewReceipt $real -Topic 'second-review' -Condition 'confirm the rollback plan'
        $next = @{ SquadRoot = $real.root; ReceiptPath = $real.receipt; CandidateId = $second.pendingCandidates[0].id
            HostIdentity = 'copilot-cli' }
        $nextClaim = & $wrapper @next -Action claim | ConvertFrom-Json
        $next.ClaimId = $nextClaim.claimId
        $private = & $wrapper @next -Action decide -Choice 'Keep private' -HumanConfirmed `
            -ExpectedPreviewDigest $nextClaim.previews.private.previewDigest | ConvertFrom-Json
        $private.status | Should -Be 'saved-private'
        Import-Module (Join-Path $script:Scripts 'SquadLearnings.psm1') -Force
        $selected = Get-SquadLearnings -RepoRoot $real.repo -SquadRoot $real.root -SkillRoot (Join-Path $real.repo 'no-skill') `
            -UserRoot (Join-Path $real.repo 'no-home') -ActiveProfile 'default'
        $selected.learnings.status | Should -Be 'selected'
        $selected.learnings.Contains('reasonCode') | Should -BeFalse
        @($selected.learnings.selected | ForEach-Object id) | Should -Be @($saved.id, $private.id)
        @($selected.learnings.selected | ForEach-Object sourceScope) | Should -Be @('project', 'local')
    }

    It 'keeps the requested Candidate-mode scope when New-SquadLearningEntry.ps1 loads the sanitizer (LRN-20)' {
        $real = New-RealReviewFixture
        $receipt = New-FakeReviewReceipt $real
        $id = $receipt.pendingCandidates[0].id
        $generator = Join-Path $script:Scripts 'New-SquadLearningEntry.ps1'
        $tracked = Join-Path $real.repo '.github/squad-learnings'
        $arguments = @('-NoProfile', '-File', $generator, '-CandidateId', $id, '-SquadRoot', $real.root,
            '-Slug', 'direct-project', '-SourceContext', 'General verified event', '-Profiles', '*',
            '-Packs', '*', '-Roles', 'coordinator', '-DateAdded', '2026-12-19', '-LastVerified', '2026-12-19',
            '-Scope', 'project', '-Action', 'project', '-DestinationRoot', $tracked)
        $preview = & pwsh @arguments | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $preview.status | Should -Be 'preview'
        $preview.scope | Should -BeExactly 'project'
        $preview.id | Should -Match '^PL-[0-9a-f]{32}$'
        $preview.entryPath | Should -BeExactly 'entries/direct-project.md'
        $preview.entryContent | Should -Match '(?m)^scope: "project"$'
        Test-Path -LiteralPath $tracked | Should -BeFalse
        $written = & pwsh @arguments -Write -Confirmed -ExpectedDigest $preview.digest `
            -ExpectedBytes "$($preview.utf8Bytes)" | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $written.status | Should -Be 'written-local'
        [IO.File]::ReadAllText((Join-Path $tracked $preview.entryPath)) | Should -BeExactly $preview.entryContent
        # In process as well: the dot-sourced sanitizer must not rebind -Scope.
        $inProcess = & $generator -CandidateId $id -SquadRoot $real.root -Slug 'direct-project-two' `
            -SourceContext 'General verified event' -Profiles @('*') -Packs @('*') -Roles @('coordinator') `
            -DateAdded '2026-12-19' -LastVerified '2026-12-19' -Scope project -Action project `
            -DestinationRoot $tracked | ConvertFrom-Json
        $inProcess.status | Should -Be 'preview'
        $inProcess.scope | Should -BeExactly 'project'
    }

    It 're-claims an expired open claim only through a fresh manual review and prunes dead records' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            $first = Invoke-FakeReview $fake claim $id
            $first.status | Should -Be 'claimed'
            $statePath = Join-Path $fake.root 'learning-review.json'
            $old = [DateTimeOffset]::UtcNow.AddMinutes(-10).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json -AsHashtable
            $state.claims[0].claimedAt = $old
            $dead = [ordered]@{}
            foreach ($key in $state.claims[0].Keys) { $dead[$key] = $state.claims[0][$key] }
            $dead.candidateId = 'lc-' + ('0' * 32)
            $dead.claimId = 'f' * 32
            $state.claims = @($state.claims) + @($dead)
            [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json -Depth 8 -Compress))
            (Invoke-FakeReview $fake claim $id).reasonCode | Should -Be 'candidate-ineligible'
            $manual = @{ ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
            (Invoke-FakeReview $fake offer $id -Extra $manual).status | Should -Be 'offered'
            $again = Invoke-FakeReview $fake claim $id -Extra $manual
            $again.status | Should -Be 'claimed'
            $again.claimId | Should -Not -Be $first.claimId
            $claims = @((Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json -AsHashtable).claims)
            $claims.Count | Should -Be 1
            $claims[0].claimId | Should -BeExactly $again.claimId
            (Invoke-FakeReview $fake dismiss $id $first.claimId).reasonCode | Should -Be 'claim-invalid'
            (Invoke-FakeReview $fake dismiss $id $again.claimId -Extra $manual).status | Should -Be 'private'
            $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json -AsHashtable
            $state.claims[0].claimedAt = $old
            [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json -Depth 8 -Compress))
            $later = @{ ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
            (Invoke-FakeReview $fake claim $id -Extra $later).reasonCode | Should -Be 'candidate-ineligible'
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }

    It 'offers one real staged safe delta, keeps private by default and claims once across windows' {
        $fake = New-FakeReviewFixture -Member 'issue-42'
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            $offer = Invoke-FakeReview $fake offer $id
            $offer.status | Should -Be 'offered'
            $offer.defaultChoice | Should -Be 'Keep private'
            $offer.choices | Should -Be @('Keep private', 'Save to this project', 'Propose to organization', 'Propose publicly to Global', 'Ignore')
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

    It 'saves nothing on Ignore and writes only the previewed private entry in a fake root (LRN-21)' {
        $fake = New-FakeReviewFixture
        try {
            $receipt = New-FakeReviewReceipt $fake
            $id = $receipt.pendingCandidates[0].id
            $claim = Invoke-FakeReview $fake claim $id
            $ignored = Invoke-FakeReview $fake decide $id $claim.claimId -Extra @{ Choice = 'Ignore' }
            $ignored.status | Should -Be 'private'
            $ignored.reasonCode | Should -Be 'ignored'
            Test-Path -LiteralPath (Join-Path $fake.root 'learnings') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $fake.repo '.github') | Should -BeFalse
            (Invoke-FakeReview $fake claim $id).status | Should -Be 'private'
            $second = New-FakeReviewReceipt $fake -Topic 'other-review' -Condition 'validate privacy'
            $secondId = $second.pendingCandidates[0].id
            $wrapper = Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1'
            $common = @{ SquadRoot = $fake.root; ReceiptPath = $fake.receipt; CandidateId = $secondId
                HostIdentity = 'fake-window-one'; FakeDisposableRoot = $true }
            $shown = & $wrapper @common -Action claim | ConvertFrom-Json
            $shown.status | Should -Be 'claimed'
            $digest = $shown.previews.private.previewDigest
            # The module refuses a decision whose shown digest differs from the current bytes.
            (Invoke-FakeReview $fake decide $secondId $shown.claimId -Extra @{ Choice = 'Keep private'
                HumanConfirmed = $true; ExpectedPreviewDigest = $digest; PreviewDigest = ('sha256:' + ('1' * 64)) }).reasonCode |
                Should -Be 'decision-invalid'
            Test-Path -LiteralPath (Join-Path $fake.root 'learnings') | Should -BeFalse
            $saved = & $wrapper @common -ClaimId $shown.claimId -Action decide -Choice 'Keep private' -HumanConfirmed `
                -ExpectedPreviewDigest $digest | ConvertFrom-Json
            $saved.status | Should -Be 'saved-private'
            $saved.actionPort | Should -Be 'fake-private-entry'
            @(Get-ChildItem (Join-Path $fake.root 'learnings/entries') -File).Count | Should -Be 1
            [IO.File]::ReadAllText((Join-Path $fake.root $shown.previews.private.entryPath)) |
                Should -BeExactly $shown.previews.private.entryContent
            Test-Path -LiteralPath (Join-Path $fake.repo '.github') | Should -BeFalse
        } finally { Remove-Item -LiteralPath $fake.repo -Recurse -Force }
    }
}


Describe 'A2 standing learning route and outbox' {
    BeforeAll {
        $script:Storage = Join-Path $script:Scripts 'Set-SquadLearningStorage.ps1'
        $script:Wrapper = Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1'
        $script:Today = [DateTimeOffset]::UtcNow.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        Import-Module (Join-Path $script:Scripts 'SquadLearningCandidates.psm1') -Force

        function Set-TestRoute {
            param([string]$Root, [string[]]$Arguments)
            $output = & pwsh -NoProfile -File $script:Storage -SquadRoot $Root @Arguments
            [pscustomobject]@{ Exit = $LASTEXITCODE; Result = ($output | ConvertFrom-Json) }
        }

        function Invoke-RouteReview {
            param([string]$Root, [hashtable]$Arguments)
            & $script:Wrapper -SquadRoot $Root @Arguments | ConvertFrom-Json
        }

        function New-TestOutboxItem {
            # Valid organization items written directly, to fill a folder.
            param([string]$Directory, [int]$Count, [string]$Status, [string]$Prefix)
            [void][IO.Directory]::CreateDirectory($Directory)
            for ($i = 0; $i -lt $Count; $i++) {
                $slug = "allowlist-condition-$Prefix$('{0:x6}' -f $i)"
                $id = 'TL-' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                        [Text.Encoding]::UTF8.GetBytes("squad-learning-v1`ntenant`n$slug"))).Substring(0, 32).ToLowerInvariant()
                $item = [ordered]@{ schemaVersion = '1.0'; id = $id; scope = 'organization'; status = $Status
                    connectionBindingId = $null; queuedAt = '2026-12-01T00:00:00Z'
                    exportedAt = $(if ($Status -ceq 'exported') { '2026-12-02T00:00:00Z' } else { $null })
                    entry = [ordered]@{ schemaVersion = '1.0'; slug = $slug; scope = 'tenant'; profiles = @('*'); packs = @('*')
                        roles = @('coordinator'); trigger = 'Verified condition signal about allowlist'
                        rule = 'Verify the allowlist condition before advancing the gated task.'
                        source_context = 'Verified condition signal routed by a saved Squad learning route'
                        date_added = '2026-12-01'; last_verified = '2026-12-01'; supersedes = @() } }
                [IO.File]::WriteAllText((Join-Path $Directory "$id.json"), ($item | ConvertTo-Json -Depth 6 -Compress))
            }
        }

        function New-LearningClone {
            param([string]$Relative)
            $clone = Join-Path $TestDrive ('clone-' + [guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory((Join-Path $clone "$Relative/learnings/entries"))
            [void][IO.Directory]::CreateDirectory((Join-Path $clone '.changes/unreleased'))
            $clone
        }
    }

    It 'answering No saves the chosen route; private and project learnings follow it without a question and undo (LRN-22, LRN-23)' {
        $real = New-RealReviewFixture
        Copy-Item -LiteralPath (Join-Path $script:Repo '.gitignore') -Destination (Join-Path $real.repo '.gitignore')
        & git -C $real.repo init -q
        $saved = Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'private')
        $saved.Exit | Should -Be 0
        $saved.Result.status | Should -BeExactly 'saved'
        $saved.Result.reviewMode | Should -BeExactly 'route'
        $saved.Result.route.scope | Should -BeExactly 'private'
        $saved.Result.previousRoute | Should -BeNullOrEmpty
        $doc = [IO.File]::ReadAllText((Join-Path $real.root 'learning-settings.json')) | ConvertFrom-Json -AsHashtable
        $doc.reviewMode | Should -BeExactly 'route'
        $doc.route.scope | Should -BeExactly 'private'
        $receipt = New-FakeReviewReceipt $real
        $receipt.status | Should -BeExactly 'written'
        $receipt.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        $receipt.learningRoute.status | Should -BeExactly 'saved'
        $receipt.learningRoute.scope | Should -BeExactly 'private'
        $receipt.learningRoute.id | Should -Match '^LL-[0-9a-f]{32}$'
        $receipt.learningRoute.reasonCode | Should -BeNullOrEmpty
        $entries = @(Get-ChildItem -LiteralPath (Join-Path $real.root 'learnings/entries') -Filter '*.md' -File)
        $entries.Count | Should -Be 1
        $text = [IO.File]::ReadAllText($entries[0].FullName)
        $text | Should -Match '(?m)^roles: \["coordinator"\]$'
        $text | Should -Match '(?m)^profiles: \["\*"\]$'
        $text | Should -Match ('(?m)^last_verified: "' + $script:Today + '"$')
        $text | Should -Match 'routed by a saved Squad learning route'
        Test-Path -LiteralPath (Join-Path $real.root 'learnings/index.json') | Should -BeTrue
        # A routed candidate is no longer pending and cannot be offered again.
        (Read-SquadLearningCandidateState -SquadRoot $real.root).candidates[0].status | Should -BeExactly 'promoted'
        @((Invoke-RouteReview $real.root @{ Action = 'pending' }).candidates).Count | Should -Be 0
        $undo = Invoke-RouteReview $real.root @{ Action = 'undo'; Id = $receipt.learningRoute.id }
        $undo.status | Should -BeExactly 'undone'
        $undo.scope | Should -BeExactly 'private'
        $undo.indexStatus | Should -BeExactly 'refreshed'
        @(Get-ChildItem -LiteralPath (Join-Path $real.root 'learnings/entries') -Filter '*.md' -File).Count | Should -Be 0
        (Invoke-RouteReview $real.root @{ Action = 'undo'; Id = $receipt.learningRoute.id }).reasonCode |
            Should -BeExactly 'undo-unavailable'
        # Changing the route reports the old and new value; only new learnings follow.
        $changed = Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'project')
        $changed.Result.previousRoute.scope | Should -BeExactly 'private'
        $changed.Result.route.scope | Should -BeExactly 'project'
        $second = New-FakeReviewReceipt $real -Topic 'second-route' -Condition 'confirm the rollback plan'
        $second.learningRoute.status | Should -BeExactly 'saved'
        $second.learningRoute.scope | Should -BeExactly 'project'
        $second.learningRoute.id | Should -Match '^PL-[0-9a-f]{32}$'
        $project = @(Get-ChildItem -LiteralPath (Join-Path $real.repo '.github/squad-learnings/entries') -Filter '*.md' -File)
        $project.Count | Should -Be 1
        @(& git -C $real.repo status --porcelain --untracked-files=all) |
            Should -Contain "?? .github/squad-learnings/entries/$($project[0].Name)"
        Test-Path -LiteralPath (Join-Path $real.root 'learnings/project-index/manifest.json') | Should -BeTrue
        (Invoke-RouteReview $real.root @{ Action = 'undo'; Id = $second.learningRoute.id }).status | Should -BeExactly 'undone'
        Test-Path -LiteralPath $project[0].FullName | Should -BeFalse
    }

    It 'queues organization without a binding as setup-required, never falls back, and exports TL- entries (LRN-22, LRN-23)' {
        $real = New-RealReviewFixture
        (Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'organization')).Exit | Should -Be 0
        $receipt = New-FakeReviewReceipt $real
        $receipt.status | Should -BeExactly 'written'
        $receipt.learningRoute.status | Should -BeExactly 'setup-required'
        $receipt.learningRoute.scope | Should -BeExactly 'organization'
        $receipt.learningRoute.reasonCode | Should -BeExactly 'binding-unconfigured'
        $id = $receipt.learningRoute.id
        $id | Should -Match '^TL-[0-9a-f]{32}$'
        Test-Path -LiteralPath (Join-Path $real.root 'learnings') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $real.repo '.github') | Should -BeFalse
        $path = Join-Path $real.root "learning-outbox/organization/$id.json"
        $raw = [IO.File]::ReadAllText($path)
        $raw | Should -Not -Match 'lc-[0-9a-f]{32}'
        $item = $raw | ConvertFrom-Json -AsHashtable
        $item.status | Should -BeExactly 'setup-required'
        $item.entry.scope | Should -BeExactly 'tenant'
        $item.connectionBindingId | Should -BeNullOrEmpty
        $pending = Invoke-RouteReview $real.root @{ Action = 'pending' }
        @($pending.outbox | ForEach-Object id) | Should -Be @($id)
        # A binding is allowed only with the organization route; setup completes the queued item.
        $bad = Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'private', '-ConnectionBindingId', 'org-learnings')
        $bad.Exit | Should -Be 2
        $bad.Result.reasonCode | Should -BeExactly 'binding-invalid'
        $bound = Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'organization', '-ConnectionBindingId', 'org-learnings')
        $bound.Exit | Should -Be 0
        $bound.Result.route.connectionBindingId | Should -BeExactly 'org-learnings'
        $item = [IO.File]::ReadAllText($path) | ConvertFrom-Json -AsHashtable
        $item.status | Should -BeExactly 'queued'
        $item.connectionBindingId | Should -BeExactly 'org-learnings'
        $clone = New-LearningClone 'squad-src/.github/skills/squad-learnings-tenant'
        $listed = Invoke-RouteReview $real.root @{ Action = 'outbox' }
        $listed.batches.organization.count | Should -Be 1
        $export = Invoke-RouteReview $real.root @{ Action = 'export-outbox'; Scope = 'organization'; DestinationRoot = $clone }
        $export.status | Should -BeExactly 'exported'
        @($export.ids) | Should -Be @($id)
        $written = @(Get-ChildItem -LiteralPath (Join-Path $clone 'squad-src/.github/skills/squad-learnings-tenant/learnings/entries') -Filter '*.md')
        $written.Count | Should -Be 1
        [IO.File]::ReadAllText($written[0].FullName) | Should -Match ('(?m)^id: "' + $id + '"$')
        # A delivered item leaves the active folder for the bounded exported/ history.
        Test-Path -LiteralPath $path | Should -BeFalse
        ([IO.File]::ReadAllText((Join-Path $real.root "learning-outbox/organization/exported/$id.json")) |
            ConvertFrom-Json -AsHashtable).status | Should -BeExactly 'exported'
        (Invoke-RouteReview $real.root @{ Action = 'undo'; Id = $id }).reasonCode | Should -BeExactly 'already-exported'
        (Invoke-RouteReview $real.root @{ Action = 'export-outbox'; Scope = 'organization'; DestinationRoot = $clone }).status |
            Should -BeExactly 'empty'
    }

    It 'never lets Global leave awaiting-batch-confirmation without one confirm-batch, then writes SL- entries (LRN-23)' {
        $real = New-RealReviewFixture
        (Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'global')).Exit | Should -Be 0
        $first = New-FakeReviewReceipt $real
        $second = New-FakeReviewReceipt $real -Topic 'second-global' -Condition 'confirm the rollback plan'
        foreach ($receipt in @($first, $second)) {
            $receipt.learningRoute.status | Should -BeExactly 'awaiting-batch-confirmation'
            $receipt.learningRoute.id | Should -Match '^SL-[0-9a-f]{32}$'
        }
        $listed = Invoke-RouteReview $real.root @{ Action = 'outbox' }
        $listed.batches.global.count | Should -Be 2
        $digest = $listed.batches.global.batchDigest
        $digest | Should -Match '^sha256:[0-9a-f]{64}$'
        @($listed.items | ForEach-Object { $_.rule }) | Should -Not -BeNullOrEmpty
        $clone = New-LearningClone 'squad-src/.github/skills/squad'
        $globalRequest = @{ Action = 'confirm-batch'; Scope = 'global'; DestinationRoot = $clone }
        (Invoke-RouteReview $real.root @{ Action = 'export-outbox'; Scope = 'global'; DestinationRoot = $clone }).reasonCode |
            Should -BeExactly 'batch-confirmation'
        (Invoke-RouteReview $real.root $globalRequest).reasonCode | Should -BeExactly 'batch-confirmation'
        (Invoke-RouteReview $real.root ($globalRequest + @{ Confirmed = $true; ExpectedBatchDigest = ('sha256:' + ('0' * 64)) })).reasonCode |
            Should -BeExactly 'batch-drift'
        (Invoke-RouteReview $real.root @{ Action = 'confirm-batch'; Scope = 'organization'; Confirmed = $true
            ExpectedBatchDigest = $digest; DestinationRoot = $clone }).reasonCode | Should -BeExactly 'scope-invalid'
        foreach ($id in @($first.learningRoute.id, $second.learningRoute.id)) {
            ([IO.File]::ReadAllText((Join-Path $real.root "learning-outbox/global/$id.json")) | ConvertFrom-Json -AsHashtable).status |
                Should -BeExactly 'awaiting-batch-confirmation'
        }
        @(Get-ChildItem -LiteralPath (Join-Path $clone 'squad-src/.github/skills/squad/learnings/entries') -File).Count | Should -Be 0
        $confirmed = Invoke-RouteReview $real.root ($globalRequest + @{ Confirmed = $true; ExpectedBatchDigest = $digest })
        $confirmed.status | Should -BeExactly 'exported'
        $confirmed.exported | Should -Be 2
        $entries = @(Get-ChildItem -LiteralPath (Join-Path $clone 'squad-src/.github/skills/squad/learnings/entries') -Filter '*.md')
        $entries.Count | Should -Be 2
        foreach ($entry in $entries) { [IO.File]::ReadAllText($entry.FullName) | Should -Match '(?m)^scope: "upstream"$' }
        @(Get-ChildItem -LiteralPath (Join-Path $clone '.changes/unreleased') -Filter '*.md').Count | Should -Be 2
        @((Invoke-RouteReview $real.root @{ Action = 'pending' }).outbox).Count | Should -Be 0
    }

    It 'moves only unsent outbox items with -RerouteQueued (LRN-22)' {
        $real = New-RealReviewFixture
        (Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'organization')).Exit | Should -Be 0
        $organization = New-FakeReviewReceipt $real
        $clone = New-LearningClone 'squad-src/.github/skills/squad-learnings-tenant'
        (Invoke-RouteReview $real.root @{ Action = 'export-outbox'; Scope = 'organization'; DestinationRoot = $clone }).status |
            Should -BeExactly 'exported'
        (Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'global')).Exit | Should -Be 0
        $globalReceipt = New-FakeReviewReceipt $real -Topic 'reroute-global' -Condition 'confirm the rollback plan'
        $globalReceipt.learningRoute.status | Should -BeExactly 'awaiting-batch-confirmation'
        # -RerouteQueued is refused without a standing route.
        (Set-TestRoute $real.root @('-ReviewMode', 'ask-per-learning', '-RerouteQueued')).Result.reasonCode |
            Should -BeExactly 'settings-invalid'
        $moved = Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'private', '-RerouteQueued')
        $moved.Exit | Should -Be 0
        $moved.Result.previousRoute.scope | Should -BeExactly 'global'
        $moved.Result.rerouted.moved | Should -Be 1
        $moved.Result.rerouted.kept | Should -Be 0
        Test-Path -LiteralPath (Join-Path $real.root "learning-outbox/global/$($globalReceipt.learningRoute.id).json") | Should -BeFalse
        $exported = Join-Path $real.root "learning-outbox/organization/exported/$($organization.learningRoute.id).json"
        ([IO.File]::ReadAllText($exported) | ConvertFrom-Json -AsHashtable).status | Should -BeExactly 'exported'
        $entries = @(Get-ChildItem -LiteralPath (Join-Path $real.root 'learnings/entries') -Filter '*.md' -File)
        $entries.Count | Should -Be 1
        [IO.File]::ReadAllText($entries[0].FullName) | Should -Match '(?m)^scope: "local"$'
    }

    It 'inherits the federation root route in a member, lets a member file win and reads legacy quiet as off (LRN-22)' {
        $repo = Join-Path $TestDrive ('route-federation-' + [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory((Join-Path $squad 'members'))
        [IO.File]::WriteAllText((Join-Path $squad 'federation.md'), "# Federation`n")
        $member = Join-Path $squad 'members/alpha'
        Copy-Item -LiteralPath $script:Seed -Destination $member -Recurse
        $fixture = [pscustomobject]@{ repo = $repo; root = $member; receipt = (Join-Path $repo 'receipt.json') }
        (Set-TestRoute $squad @('-ReviewMode', 'route', '-Route', 'private')).Exit | Should -Be 0
        Test-Path -LiteralPath (Join-Path $member 'learning-settings.json') | Should -BeFalse
        $inherited = New-FakeReviewReceipt $fixture
        $inherited.learningRoute.status | Should -BeExactly 'saved'
        $inherited.learningRoute.scope | Should -BeExactly 'private'
        @(Get-ChildItem -LiteralPath (Join-Path $member 'learnings/entries') -Filter '*.md').Count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $squad 'learnings') | Should -BeFalse
        (Set-TestRoute $member @('-ReviewMode', 'ask-per-learning')).Exit | Should -Be 0
        $own = New-FakeReviewReceipt $fixture -Topic 'member-own' -Condition 'confirm the rollback plan'
        $own.learningReview | Should -BeExactly 'offer'
        $own.PSObject.Properties.Name | Should -Not -Contain 'learningRoute'
        # A legacy quiet preference reads as route off: nothing kept, nothing asked.
        $legacy = New-RealReviewFixture
        $settings = Join-Path $legacy.root 'learning-settings.json'
        [IO.File]::WriteAllText($settings,
            '{"schemaVersion":"2.0","reviewMode":"quiet","switches":{"query":false,"propose":false,"feedback":false}}')
        $quiet = New-FakeReviewReceipt $legacy
        $quiet.learningStage.status | Should -BeExactly 'staged'
        $quiet.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        $quiet.PSObject.Properties.Name | Should -Not -Contain 'learningRoute'
        Test-Path -LiteralPath (Join-Path $legacy.root 'learnings') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $legacy.root 'learning-outbox') | Should -BeFalse
        $ask = Set-TestRoute $legacy.root @('-ReviewMode', 'ask-per-learning')
        $ask.Result.previousRoute.scope | Should -BeExactly 'off'
        [IO.File]::ReadAllText($settings) | Should -Not -Match 'quiet'
    }

    It 'keeps exported items out of active capacity and refuses a full outbox before consuming the answer (LRN-23)' {
        $real = New-RealReviewFixture
        (Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'organization')).Exit | Should -Be 0
        New-TestOutboxItem (Join-Path $real.root 'learning-outbox/organization/exported') 256 'exported' 'aa'
        $receipt = New-FakeReviewReceipt $real
        $receipt.learningRoute.status | Should -BeExactly 'setup-required'
        $listed = Invoke-RouteReview $real.root @{ Action = 'outbox' }
        @($listed.items | Where-Object { $_.status -ceq 'exported' }).Count | Should -Be 256
        $listed.batches.organization.count | Should -Be 1
        # Exporting one more keeps the exported history at its bound.
        $clone = New-LearningClone 'squad-src/.github/skills/squad-learnings-tenant'
        (Invoke-RouteReview $real.root @{ Action = 'export-outbox'; Scope = 'organization'; DestinationRoot = $clone }).status |
            Should -BeExactly 'exported'
        @(Get-ChildItem -LiteralPath (Join-Path $real.root 'learning-outbox/organization/exported') -Filter '*.json').Count |
            Should -Be 256
        Test-Path -LiteralPath (Join-Path $real.root "learning-outbox/organization/exported/$($receipt.learningRoute.id).json") |
            Should -BeTrue
        # A full active folder refuses the organization answer while the claim stays live.
        $full = New-RealReviewFixture
        (Set-TestRoute $full.root @('-ReviewMode', 'ask-per-learning')).Exit | Should -Be 0
        New-TestOutboxItem (Join-Path $full.root 'learning-outbox/organization') 256 'setup-required' 'bb'
        $offered = New-FakeReviewReceipt $full
        $offered.learningReview | Should -BeExactly 'offer'
        $common = @{ ReceiptPath = $full.receipt; CandidateId = $offered.pendingCandidates[0].id; HostIdentity = 'copilot-cli' }
        $claim = Invoke-RouteReview $full.root ($common + @{ Action = 'claim' })
        $claim.status | Should -BeExactly 'claimed'
        $common.ClaimId = $claim.claimId
        $denied = Invoke-RouteReview $full.root ($common + @{ Action = 'decide'; Choice = 'Propose to organization'
                HumanConfirmed = $true; ExpectedPreviewDigest = $claim.previews.organization.previewDigest })
        $denied.status | Should -BeExactly 'denied'
        $denied.reasonCode | Should -BeExactly 'outbox-capacity'
        @(Get-ChildItem -LiteralPath (Join-Path $full.root 'learning-outbox/organization') -Filter '*.json').Count | Should -Be 256
        $kept = Invoke-RouteReview $full.root ($common + @{ Action = 'decide'; Choice = 'Keep private'
                HumanConfirmed = $true; ExpectedPreviewDigest = $claim.previews.private.previewDigest })
        $kept.status | Should -BeExactly 'saved-private'
    }

    It 'leaves the primary verdict written when the routed step fails (LRN-22)' {
        $real = New-RealReviewFixture
        (Set-TestRoute $real.root @('-ReviewMode', 'route', '-Route', 'project')).Exit | Should -Be 0
        [IO.File]::WriteAllText((Join-Path $real.repo '.github'), 'not a folder')
        $receipt = New-FakeReviewReceipt $real
        $receipt.status | Should -BeExactly 'written'
        $receipt.learningStage.status | Should -BeExactly 'staged'
        $receipt.learningRoute.status | Should -BeExactly 'failed'
        $receipt.learningRoute.scope | Should -BeExactly 'project'
        $receipt.learningRoute.id | Should -BeNullOrEmpty
        $receipt.learningRoute.reasonCode | Should -BeExactly 'entry-path'
        [IO.File]::ReadAllText((Join-Path $real.root 'decisions.md')) | Should -Match '(?m)^## .*fake-review'
        (Read-SquadLearningCandidateState -SquadRoot $real.root).candidates[0].status | Should -BeExactly 'staged'
    }

    It 'queues the shown organization projection from one decide answer in ask-per-learning mode (LRN-23)' {
        $real = New-RealReviewFixture
        $preference = Set-TestRoute $real.root @('-ReviewMode', 'ask-per-learning', '-Route', 'organization',
            '-ConnectionBindingId', 'org-learnings')
        $preference.Exit | Should -Be 0
        $preference.Result.route.scope | Should -BeExactly 'organization'
        $receipt = New-FakeReviewReceipt $real
        $receipt.learningReview | Should -BeExactly 'offer'
        $receipt.PSObject.Properties.Name | Should -Not -Contain 'learningRoute'
        $common = @{ ReceiptPath = $real.receipt; CandidateId = $receipt.pendingCandidates[0].id; HostIdentity = 'copilot-cli' }
        $claim = Invoke-RouteReview $real.root ($common + @{ Action = 'claim' })
        $claim.status | Should -BeExactly 'claimed'
        $claim.previews.organization.status | Should -BeExactly 'preview'
        $claim.previews.organization.outboxStatus | Should -BeExactly 'queued'
        $claim.previews.organization.entry.scope | Should -BeExactly 'tenant'
        $claim.previews.global.entry.scope | Should -BeExactly 'upstream'
        $decided = Invoke-RouteReview $real.root ($common + @{ Action = 'decide'; ClaimId = $claim.claimId
                Choice = 'Propose to organization'; HumanConfirmed = $true
                ExpectedPreviewDigest = $claim.previews.organization.previewDigest })
        $decided.status | Should -BeExactly 'queued'
        $decided.id | Should -BeExactly $claim.previews.organization.id
        $decided.actionPort | Should -BeExactly 'organization-outbox'
        Test-Path -LiteralPath (Join-Path $real.root "learning-outbox/organization/$($decided.id).json") | Should -BeTrue
        (Invoke-RouteReview $real.root @{ Action = 'undo'; Id = $decided.id }).status | Should -BeExactly 'undone'
    }
}

Describe 'A3 attended Autopilot and autonomous review at the next human stop' {
    BeforeAll {
        $script:A3Wrapper = Join-Path $script:Scripts 'Invoke-SquadLearningReview.ps1'
        Import-Module (Join-Path $script:Scripts 'SquadLearningCandidates.psm1') -Force
        function Invoke-StopReview {
            param([string]$Root, [hashtable]$Arguments)
            & $script:A3Wrapper -SquadRoot $Root @Arguments | ConvertFrom-Json
        }
        function Get-StopHash {
            param([string]$Path)
            (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        }
    }

    It 'asks nothing at Autopilot closeout, lists the learning at the next gate and decides it in a fresh manual transaction (LRN-24)' {
        $real = New-RealReviewFixture
        $receipt = New-FakeReviewReceipt $real -Origin autopilot
        $receipt.status | Should -BeExactly 'written'
        $receipt.learningStage.status | Should -BeExactly 'staged'
        # No question at stage closeout: the hint stays interactive-only.
        $receipt.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        $id = $receipt.pendingCandidates[0].id
        # A turn receipt never offers a non-interactive candidate, even to an attended host.
        (Invoke-StopReview $real.root @{ Action = 'offer'; ReceiptPath = $real.receipt; CandidateId = $id
            HostIdentity = 'copilot-cli'; Origin = 'autopilot' }).reasonCode | Should -BeExactly 'candidate-ineligible'
        $pending = Invoke-StopReview $real.root @{ Action = 'pending' }
        @($pending.candidates | ForEach-Object id) | Should -Be @($id)
        $pending.candidates[0].originMode | Should -BeExactly 'autopilot'
        $pending.candidates[0].payloadDigest | Should -Match '^sha256:[0-9a-f]{64}$'
        $pending.candidates[0].digestTag | Should -BeExactly ('ld-' + $pending.candidates[0].payloadDigest.Substring(7, 12))
        $pending.globalBatch.count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $real.root 'learning-review.json') | Should -BeFalse
        # At the gate: a fresh attended transaction with a new intent ID for this stop.
        $gate = @{ CandidateId = $id; HostIdentity = 'copilot-cli'; Origin = 'autopilot'
            ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
        $statePath = Join-Path $real.root 'state.json'
        $decisionsPath = Join-Path $real.root 'decisions.md'
        $before = @((Get-StopHash $statePath), (Get-StopHash $decisionsPath))
        $claim = Invoke-StopReview $real.root ($gate + @{ Action = 'claim' })
        $claim.status | Should -BeExactly 'claimed'
        $claim.payloadDigest | Should -BeExactly $pending.candidates[0].payloadDigest
        $saved = Invoke-StopReview $real.root ($gate + @{ Action = 'decide'; ClaimId = $claim.claimId
                Choice = 'Keep private'; HumanConfirmed = $true
                ExpectedPreviewDigest = $claim.previews.private.previewDigest })
        $saved.status | Should -BeExactly 'saved-private'
        $saved.id | Should -Match '^LL-[0-9a-f]{32}$'
        # The learning answer neither approves nor touches the gate's state or decision log.
        @((Get-StopHash $statePath), (Get-StopHash $decisionsPath)) | Should -Be $before
        @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates).Count | Should -Be 0
        # The intent is spent: the same stop cannot claim again.
        (Invoke-StopReview $real.root ($gate + @{ Action = 'claim' })).status | Should -Not -BeExactly 'claimed'
    }

    It 'offers pending learnings at the end of an autonomous loop and keeps Watch and Cloud stage-only (LRN-24)' {
        $real = New-RealReviewFixture
        $watch = New-FakeReviewReceipt $real -Origin watch -Topic 'watch-run' -Condition 'validate privacy'
        $watchId = $watch.pendingCandidates[0].id
        # A Watch candidate is still refused for an offer driven by its turn receipt.
        (Invoke-StopReview $real.root @{ Action = 'offer'; ReceiptPath = $real.receipt; CandidateId = $watchId
            HostIdentity = 'copilot-cli' }).reasonCode | Should -BeExactly 'candidate-ineligible'
        # An Autopilot or autonomous stop never reviews a Watch candidate, even manually.
        foreach ($action in @('offer', 'claim')) {
            (Invoke-StopReview $real.root @{ Action = $action; CandidateId = $watchId; HostIdentity = 'copilot-cli'
                Origin = 'autopilot'; ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }).reasonCode |
                Should -BeExactly 'candidate-ineligible'
        }
        Test-Path -LiteralPath (Join-Path $real.root 'learning-review.json') | Should -BeFalse
        $loop = New-FakeReviewReceipt $real -Origin autonomous -Topic 'autonomous-loop'
        $loop.PSObject.Properties.Name | Should -Not -Contain 'learningReview'
        $id = $loop.pendingCandidates[0].id
        $pending = Invoke-StopReview $real.root @{ Action = 'pending' }
        @($pending.candidates | ForEach-Object id) | Should -Be @($id)
        foreach ($origin in @('watch', 'cloud')) {
            (Invoke-StopReview $real.root @{ Action = 'claim'; CandidateId = $id; HostIdentity = 'copilot-cli'
                Origin = $origin; ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }).status |
                Should -BeExactly 'staged-private'
        }
        $end = @{ CandidateId = $id; HostIdentity = 'copilot-cli'; Origin = 'autonomous'
            ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
        $claim = Invoke-StopReview $real.root ($end + @{ Action = 'claim' })
        $claim.status | Should -BeExactly 'claimed'
        $ignored = Invoke-StopReview $real.root ($end + @{ Action = 'decide'; ClaimId = $claim.claimId; Choice = 'Ignore' })
        $ignored.status | Should -BeExactly 'private'
        $ignored.reasonCode | Should -BeExactly 'ignored'
        Test-Path -LiteralPath (Join-Path $real.root 'learnings') | Should -BeFalse
        @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates).Count | Should -Be 0
    }

    It 'checks the destination before a remote claim and releases an undecided claim without hiding the learning (LRN-25)' {
        $real = New-RealReviewFixture
        $first = New-FakeReviewReceipt $real -Origin autopilot
        Start-Sleep -Seconds 1
        $second = New-FakeReviewReceipt $real -Origin autopilot -Topic 'release-stop' -Condition 'confirm the rollback plan'
        $posted = @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates)
        $ids = @($first.pendingCandidates[0].id, $second.pendingCandidates[0].id)
        @($posted | ForEach-Object id) | Should -Be $ids
        # An unavailable private preview refuses with its own reason and takes no claim.
        $entries = Join-Path $real.root 'learnings/entries'
        [void][IO.Directory]::CreateDirectory($entries)
        $bad = Join-Path $entries 'Not_A_Slug.md'
        [IO.File]::WriteAllText($bad, 'not an entry')
        $refused = Invoke-StopReview $real.root @{ Action = 'remote-decide'; CandidateId = $posted[0].id
            Choice = 'Keep private'; ExpectedPayloadDigest = $posted[0].payloadDigest; HostIdentity = 'copilot-cli'
            Origin = 'autopilot'; ManualIntentId = [guid]::NewGuid().ToString('N') }
        $refused.status | Should -BeExactly 'denied'
        $refused.reasonCode | Should -BeExactly 'entry-collision'
        Test-Path -LiteralPath (Join-Path $real.root 'learning-review.json') | Should -BeFalse
        @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates | ForEach-Object id) | Should -Be $ids
        Remove-Item -LiteralPath $bad -Force
        # A released claim blocks no other learning and is listed again, unlike a dismissal.
        $hold = @{ SquadRoot = $real.root; CandidateId = $posted[0].id; HostIdentity = 'copilot-cli'
            Origin = 'autopilot'; ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
        $claim = Invoke-SquadLearningReview @hold -Action claim
        $claim.status | Should -BeExactly 'claimed'
        (Invoke-StopReview $real.root @{ Action = 'claim'; CandidateId = $posted[1].id; HostIdentity = 'copilot-cli'
            Origin = 'autopilot'; ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }).reasonCode |
            Should -BeExactly 'review-already-active'
        (Invoke-SquadLearningReview @hold -Action release -ClaimId $claim.claimId).reasonCode | Should -BeExactly 'released'
        @((Get-Content -Raw -LiteralPath (Join-Path $real.root 'learning-review.json') | ConvertFrom-Json).claims).Count |
            Should -Be 0
        @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates | ForEach-Object id) | Should -Be $ids
        (Invoke-StopReview $real.root @{ Action = 'remote-decide'; CandidateId = $posted[1].id; Choice = 'Keep private'
            ExpectedPayloadDigest = $posted[1].payloadDigest; HostIdentity = 'copilot-cli'; Origin = 'autopilot'
            ManualIntentId = [guid]::NewGuid().ToString('N') }).status | Should -BeExactly 'saved-private'
        # A consumed claim is never released.
        $done = @((Get-Content -Raw -LiteralPath (Join-Path $real.root 'learning-review.json') | ConvertFrom-Json).claims)
        $done.Count | Should -Be 1
        $done[0].state | Should -BeExactly 'consumed'
    }

    It 'binds a remote keyword answer to the posted digest, keeps a changed or expired learning private and never decides by timeout (LRN-25)' {
        $real = New-RealReviewFixture
        $first = New-FakeReviewReceipt $real -Origin autopilot
        # Capture times have one-second resolution; keep the two captures apart.
        Start-Sleep -Seconds 1
        $second = New-FakeReviewReceipt $real -Origin autopilot -Topic 'second-stop' -Condition 'confirm the rollback plan'
        $posted = @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates)
        @($posted | ForEach-Object id) | Should -Be @($first.pendingCandidates[0].id, $second.pendingCandidates[0].id)
        $remote = {
            param([string]$Candidate, [string]$Digest, [string]$Choice)
            Invoke-StopReview $real.root @{ Action = 'remote-decide'; CandidateId = $Candidate; Choice = $Choice
                ExpectedPayloadDigest = $Digest; HostIdentity = 'copilot-cli'; Origin = 'autopilot'
                ManualIntentId = [guid]::NewGuid().ToString('N') }
        }
        # A digest that is not the one posted for this candidate decides nothing.
        $changed = & $remote $posted[0].id $posted[1].payloadDigest 'Keep private'
        $changed.status | Should -BeExactly 'expired'
        $changed.message | Should -BeExactly 'expired, kept private'
        Test-Path -LiteralPath (Join-Path $real.root 'learning-review.json') | Should -BeFalse
        (& $remote $posted[0].id $posted[0].payloadDigest 'Keep private').status | Should -BeExactly 'saved-private'
        # A replayed remote answer finds nothing pending and writes nothing more.
        (& $remote $posted[0].id $posted[0].payloadDigest 'Keep private').status | Should -BeExactly 'expired'
        @(Get-ChildItem -LiteralPath (Join-Path $real.root 'learnings/entries') -Filter '*.md' -File).Count | Should -Be 1
        # An unanswered claim is never decided by a timeout: it expires and the learning stays staged.
        $stop = @{ CandidateId = $posted[1].id; HostIdentity = 'copilot-cli'; Origin = 'autopilot'
            ManualReview = $true; ManualIntentId = [guid]::NewGuid().ToString('N') }
        $claim = Invoke-StopReview $real.root ($stop + @{ Action = 'claim' })
        $claim.status | Should -BeExactly 'claimed'
        $statePath = Join-Path $real.root 'learning-review.json'
        $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json -AsHashtable
        foreach ($item in $state.claims) {
            if ($item.claimId -ceq $claim.claimId) {
                $item.claimedAt = [DateTimeOffset]::UtcNow.AddMinutes(-10).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            }
        }
        [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json -Depth 8 -Compress))
        (Invoke-StopReview $real.root ($stop + @{ Action = 'decide'; ClaimId = $claim.claimId; Choice = 'Keep private'
                HumanConfirmed = $true; ExpectedPreviewDigest = $claim.previews.private.previewDigest })).reasonCode |
            Should -BeExactly 'claim-expired-or-closed'
        @((Read-SquadLearningCandidateState -SquadRoot $real.root).candidates |
            Where-Object { $_.id -ceq $posted[1].id } | ForEach-Object status) | Should -Be @('staged')
        @((Invoke-StopReview $real.root @{ Action = 'pending' }).candidates | ForEach-Object id) | Should -Be @($posted[1].id)
        # The claim window starts when the remote answer arrives, not when the question was posted.
        $late = & $remote $posted[1].id $posted[1].payloadDigest 'Propose publicly to Global'
        $late.status | Should -BeExactly 'awaiting-batch-confirmation'
        $late.id | Should -Match '^SL-[0-9a-f]{32}$'
        $batch = Invoke-StopReview $real.root @{ Action = 'pending' }
        $batch.globalBatch.count | Should -Be 1
        $batch.globalBatch.batchDigest | Should -Match '^sha256:[0-9a-f]{64}$'
        # Watch and Cloud never answer remotely.
        (Invoke-StopReview $real.root @{ Action = 'remote-decide'; CandidateId = $posted[1].id; Choice = 'Ignore'
            ExpectedPayloadDigest = $posted[1].payloadDigest; HostIdentity = 'copilot-cli'; Origin = 'watch'
            ManualIntentId = [guid]::NewGuid().ToString('N') }).status | Should -BeExactly 'staged-private'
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
                '.copilot-tracking/squad/members/issue-12/learning-candidates.json',
                ('.copilot-tracking/squad/members/issue-12/.learning-review-' + ('a' * 32) + '.tmp'),
                ('.copilot-tracking/squad/members/pr-34/.learning-candidates.' + ('b' * 32) + '.tmp'),
                ('.copilot-tracking/squad/members/issue-12/.learning-settings.' + ('c' * 32) + '.tmp'),
                '.copilot-tracking/squad/members/pr-34/learning-stats.json',
                '.copilot-tracking/squad/members/issue-12/learnings/entries/keep-private.md',
                '.copilot-tracking/squad/members/pr-34/learning-outbox/global/queued.json'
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

    It 'keeps runner evidence and private learning files out of commits and Watch patches, even without the ignore rules' {
        $repo = Join-Path ([IO.Path]::GetTempPath()) ('squad-evidence-fake-' + [guid]::NewGuid().ToString('N'))
        $patch = "$repo.patch"
        try {
            [void][IO.Directory]::CreateDirectory($repo)
            Copy-Item -LiteralPath (Join-Path $script:Repo '.gitignore') -Destination (Join-Path $repo '.gitignore')
            & git -C $repo init -q
            $LASTEXITCODE | Should -Be 0
            foreach ($relative in @(
                '.copilot-tracking/squad/evidence/check-failed.xml',
                '.copilot-tracking/squad/members/issue-12/evidence/check-failed.xml',
                '.copilot-tracking/squad/members/pr-34/evidence/check-passed.xml'
            )) {
                $path = Join-Path $repo $relative
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                [IO.File]::WriteAllText($path, '<testsuite><testcase name="synthetic"/></testsuite>')
                & git -C $repo check-ignore -q $relative
                $LASTEXITCODE | Should -Be 0 -Because $relative
                & git -C $repo add -f -- $relative
                $LASTEXITCODE | Should -Be 0
                $guard = & pwsh -NoProfile -File (Join-Path $script:Repo 'scripts/Test-SquadLearningCommit.ps1') -RepoRoot $repo 2>&1
                $LASTEXITCODE | Should -Be 2
                ($guard | Out-String) | Should -Not -Match 'synthetic'
                { New-SquadWatchHandoff -WorkspaceRoot $repo -MemberRoot (Join-Path $repo '.copilot-tracking/squad') `
                    -PatchPath $patch -Confirm:$false } | Should -Throw '*tracked private learning state*'
                Test-Path $patch | Should -BeFalse
                & git -C $repo rm --cached -q -- $relative
                $LASTEXITCODE | Should -Be 0
            }

            # A repository whose .gitignore re-includes Watch members but predates the private learning rules.
            $legacyIgnore = @'
.copilot-tracking/**
!.copilot-tracking/squad/
!.copilot-tracking/squad/members/
!.copilot-tracking/squad/members/issue-*/
!.copilot-tracking/squad/members/issue-*/**
'@
            [IO.File]::WriteAllText((Join-Path $repo '.gitignore'), $legacyIgnore)
            & git -C $repo add -- .gitignore
            & git -C $repo -c user.email=squad@example.test -c user.name=Squad commit -q -m base
            $LASTEXITCODE | Should -Be 0
            $member = Join-Path $repo '.copilot-tracking/squad/members/issue-12'
            [IO.File]::WriteAllText((Join-Path $member 'decisions.md'), 'published decision')
            [IO.File]::WriteAllText((Join-Path $member ('evidence/v' + [char]0x00E9 + 'rifie-failed.xml')), 'synthetic')
            # A Watch verdict stages its learning candidate in the member root;
            # every other listed private path is written there too.
            $privateFiles = @(Get-SquadPrivateLearningPathEntry | ForEach-Object { $_.Example })
            $privateFiles | Should -Contain 'learning-candidates.json'
            foreach ($name in $privateFiles) {
                $path = Join-Path $member $name
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                [IO.File]::WriteAllText($path, '{"private":"synthetic"}')
            }
            $handoff = New-SquadWatchHandoff -WorkspaceRoot $repo -MemberRoot $member -PatchPath $patch -Confirm:$false
            $handoff.HasChanges | Should -BeTrue
            $handoff.HasMaterialChanges | Should -BeFalse
            (@($handoff.StagedPaths | ForEach-Object { $_ -replace '\\', '/' }) -join '|') |
                Should -Be '.copilot-tracking/squad/members/issue-12/decisions.md'
            @(& git -C $repo -c core.quotePath=false diff --cached --name-only | Where-Object { $_ -match '(?i)/evidence/' }).Count |
                Should -Be 0
            $text = Get-Content -LiteralPath $patch -Raw
            $text | Should -Match 'published decision'
            $text | Should -Not -Match 'synthetic'
            # Unstaging keeps the local state for a later attended review.
            foreach ($name in $privateFiles) { Test-Path -LiteralPath (Join-Path $member $name) | Should -BeTrue -Because $name }
        } finally {
            if (Test-Path -LiteralPath $repo) { Remove-Item -LiteralPath $repo -Recurse -Force }
            if (Test-Path -LiteralPath $patch) { Remove-Item -LiteralPath $patch -Force }
        }
    }

    It 'lets a tracked project learning reach git status and the commit guard while its derived index stays private (LRN-20)' {
        $repo = Join-Path ([IO.Path]::GetTempPath()) ('squad-project-learning-' + [guid]::NewGuid().ToString('N'))
        try {
            [void][IO.Directory]::CreateDirectory($repo)
            Copy-Item -LiteralPath (Join-Path $script:Repo '.gitignore') -Destination (Join-Path $repo '.gitignore')
            & git -C $repo init -q
            $LASTEXITCODE | Should -Be 0
            $entry = '.github/squad-learnings/entries/run-tests.md'
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent (Join-Path $repo $entry)))
            [IO.File]::WriteAllText((Join-Path $repo $entry), "---`nscope: `"project`"`n---`n")
            & git -C $repo check-ignore -q -- $entry
            $LASTEXITCODE | Should -Be 1 -Because 'a project learning rides in the pull request'
            @(& git -C $repo status --porcelain --untracked-files=all) | Should -Contain "?? $entry"
            & git -C $repo add -- $entry
            $LASTEXITCODE | Should -Be 0
            & pwsh -NoProfile -File (Join-Path $script:Repo 'scripts/Test-SquadLearningCommit.ps1') -RepoRoot $repo 2>&1 | Out-Null
            $LASTEXITCODE | Should -Be 0
            # Other .github content keeps the existing ignore rules.
            & git -C $repo check-ignore -q -- '.github/skills/squad/SKILL.md'
            $LASTEXITCODE | Should -Be 0
            $derived = '.copilot-tracking/squad/learnings/project-index/index.json'
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent (Join-Path $repo $derived)))
            [IO.File]::WriteAllText((Join-Path $repo $derived), '{"private":"synthetic"}')
            & git -C $repo check-ignore -q -- $derived
            $LASTEXITCODE | Should -Be 0
            & git -C $repo add -f -- $derived
            $guard = & pwsh -NoProfile -File (Join-Path $script:Repo 'scripts/Test-SquadLearningCommit.ps1') -RepoRoot $repo 2>&1
            $LASTEXITCODE | Should -Be 2
            ($guard | Out-String) | Should -Not -Match 'synthetic'
        } finally {
            if (Test-Path -LiteralPath $repo) { Remove-Item -LiteralPath $repo -Recurse -Force }
        }
    }

    It 'keeps one private learning path list that .gitignore and every consumer follow' {
        $entries = @(Get-SquadPrivateLearningPathEntry)
        $ids = @($entries | ForEach-Object { $_.Id })
        foreach ($id in @('learning-candidates', 'learning-candidates-staging', 'learning-review', 'learning-review-staging',
                'learning-approval', 'learning-claim', 'pending-approval', 'pending-claim', 'learning-settings-staging',
                'learning-stats', 'evidence', 'private-learnings', 'learning-outbox')) {
            $ids | Should -Contain $id
        }
        @(Get-SquadPrivateLearningPathspec).Count | Should -Be $entries.Count
        $repo = Join-Path ([IO.Path]::GetTempPath()) ('squad-private-paths-' + [guid]::NewGuid().ToString('N'))
        try {
            [void][IO.Directory]::CreateDirectory($repo)
            Copy-Item -LiteralPath (Join-Path $script:Repo '.gitignore') -Destination (Join-Path $repo '.gitignore')
            & git -C $repo init -q
            $LASTEXITCODE | Should -Be 0
            foreach ($root in @('.copilot-tracking/squad', '.copilot-tracking/squad/members/issue-12',
                    '.copilot-tracking/squad/members/pr-34', '.copilot-tracking/squad/members/product')) {
                foreach ($entry in $entries) {
                    $relative = "$root/$($entry.Example)"
                    $path = Join-Path $repo $relative
                    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                    [IO.File]::WriteAllText($path, 'synthetic')
                    & git -C $repo check-ignore -q -- $relative
                    $LASTEXITCODE | Should -Be 0 -Because "$relative is listed as private"
                    Test-SquadPrivateLearningPath -Path $relative -Anchor Tracking | Should -BeTrue -Because $relative
                    Test-SquadPrivateLearningPath -Path $relative -Anchor Bundle | Should -BeTrue -Because $relative
                }
            }
        } finally {
            if (Test-Path -LiteralPath $repo) { Remove-Item -LiteralPath $repo -Recurse -Force }
        }
        foreach ($control in @('.copilot-tracking/squad/members/issue-12/decisions.md',
                '.copilot-tracking/squad/research/evidence-notes.md', '.copilot-tracking/squad/my-learning-review.json',
                '.github/squad-learnings/entries/run-tests.md')) {
            Test-SquadPrivateLearningPath -Path $control -Anchor Tracking | Should -BeFalse -Because $control
        }
        # Outside .copilot-tracking a package folder named evidence or learnings stays exportable.
        Test-SquadPrivateLearningPath -Path '.github/skills/team/evidence/readme.md' -Anchor Bundle | Should -BeFalse
        Test-SquadPrivateLearningPath -Path '.github/skills/squad/learnings/shared-learnings.md' -Anchor Bundle | Should -BeFalse
        Test-SquadPrivateLearningPath -Path 'plans/learning-review.json' -Anchor Bundle | Should -BeTrue
        $consumers = @(
            (Join-Path $script:Repo 'scripts/Test-SquadLearningCommit.ps1')
            foreach ($name in @('SquadWatch.psm1', 'Export-SquadBundle.ps1', 'Get-SquadExportPlan.ps1',
                    'Get-SquadImportPlan.ps1', 'Import-SquadBundle.ps1')) { Join-Path $script:Scripts $name }
        )
        foreach ($consumer in $consumers) {
            $text = Get-Content -LiteralPath $consumer -Raw
            $text | Should -Match 'SquadPrivateLearningPaths\.psm1' -Because $consumer
            # No hand-copied list of private names remains.
            $text | Should -Not -Match 'learning-approval|pending-claim|learning-review-\[0-9a-f\]' -Because $consumer
        }
    }
}
