#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# P03-T04: offline contract gates. The focused scaffold, resolver, candidate,
# acceptance and promotion suites retain ownership of their detailed cases.
param([Parameter(Mandatory)][string]$SourceRoot)

BeforeAll {
    $script:Fixtures = Join-Path $SourceRoot 'tests/fixtures/squad-learning'
    $script:Module = Import-Module (Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/SquadLearnings.psm1') -Force -PassThru
    $script:Utf8 = [Text.UTF8Encoding]::new($false, $true)
    $script:Publisher = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/New-SquadLearningIndex.ps1'
    $script:StorageAction = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/Set-SquadLearningStorage.ps1'
    $script:Skill = Join-Path $SourceRoot 'squad-src/.github/skills/squad'
    $script:Stamp = '2026-12-16T08:00:00Z'

    function Get-TestDigest {
        param([byte[]]$Bytes)
        'sha256:' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
    }

    function New-PublisherFixture {
        param([switch]$Tenant)
        $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $squad = Join-Path $base '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory($squad)
        $root = if ($Tenant) { Join-Path $base '.github/skills/squad-learnings-tenant' } else { $squad }
        $corpus = Join-Path $root 'learnings'
        [void][IO.Directory]::CreateDirectory((Join-Path $corpus 'entries'))
        $entryName = if ($Tenant) { 'entry-tenant.md' } else { 'entry-local.md' }
        $entry = Join-Path $corpus "entries/$entryName"
        [IO.File]::WriteAllBytes($entry, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures "entries/$entryName")))
        if ($Tenant) {
            [IO.File]::WriteAllBytes((Join-Path $root 'tenant-learnings.md'),
                [IO.File]::ReadAllBytes((Join-Path $script:Fixtures 'tenant-learnings.md')))
        }
        [pscustomobject]@{ Base = $base; Squad = $squad; Root = $root; Corpus = $corpus; Entry = $entry
            Index = (Join-Path $corpus 'index.json') }
    }

    function Invoke-Publisher {
        param($Fixture, [switch]$Tenant, [switch]$Legacy,
            [string]$SourceKind = 'workspace', [string]$RequestedScope,
            [int]$Generation = 1,
            [string]$GeneratedAt = $script:Stamp, [switch]$Write, [switch]$Confirmed,
            [string]$ExpectedDigest, [string]$ExpectedBytes)
        if (-not $RequestedScope) { $RequestedScope = if ($Tenant) { 'tenant' } else { 'local' } }
        $arguments = @('-NoProfile', '-File', $script:Publisher, '-CorpusRoot', $Fixture.Corpus,
            '-SourceId', ('a' * 32), '-SourceKind', $SourceKind,
            '-Scope', $RequestedScope,
            '-Generation', "$Generation", '-GeneratedAt', $GeneratedAt)
        if ($Legacy) {
            $arguments += @('-LegacySourceId', ('b' * 32), '-LegacyKind', 'legacy-tenant',
                '-LegacyLastVerified', '2026-12-16')
        }
        if ($Write) { $arguments += '-Write' }
        if ($Confirmed) { $arguments += '-Confirmed' }
        if ($ExpectedDigest) { $arguments += @('-ExpectedDigest', $ExpectedDigest) }
        if ($ExpectedBytes) { $arguments += @('-ExpectedBytes', $ExpectedBytes) }
        $raw = & pwsh @arguments 2>&1 | Out-String
        $exit = $LASTEXITCODE
        [pscustomobject]@{ Exit = $exit; Receipt = ($raw | ConvertFrom-Json); Raw = $raw }
    }

    function Add-LegacyFixtureRow {
        param($Fixture, [string]$Id, [string]$Rule = 'Preserve the reviewed second rule.')
        $path = Join-Path $Fixture.Root 'tenant-learnings.md'
        [IO.File]::AppendAllText($path,
            "| $Id | A reviewed second scenario | $Rule | Default profile | Synthetic platform review | 2026-06-22 |`n",
            $script:Utf8)
    }

    function Invoke-StorageAction {
        param([string]$Root, [string]$Choice, [string]$BindingId)
        $arguments = @('-NoProfile', '-File', $script:StorageAction, '-SquadRoot', $Root, '-Storage', $Choice)
        if ($BindingId) { $arguments += @('-ConnectionBindingId', $BindingId) }
        $output = & pwsh @arguments
        [pscustomobject]@{ Exit = $LASTEXITCODE; Result = ($output | ConvertFrom-Json) }
    }
}

Describe 'P03-T04 closed offline learning contracts' {
    It 'pins the closed reviewed-generation sidecar and Tenant legacy-only fallback in the reference contract' {
        $reference = [IO.File]::ReadAllText((Join-Path $script:Skill 'references/squad-learning-contract.md'),
            $script:Utf8)
        $reference | Should -Match '(?s)schemaVersion.*kind.*sourceId.*relativePath'
        $reference | Should -Match '(?s)`fileDigest`.*reviewed index bytes'
        $reference | Should -Match '`suppressedIds`.*ordinal-sorted'
        $reference | Should -Match 'independent package'
        $reference | Should -Match 'A Tenant root with a missing index may use a valid reviewed-generation'
    }

    It 'validates the fixture entry/index family and refuses unknown, duplicate and out-of-range fields' {
        $catalog = Get-Content -LiteralPath (Join-Path $script:Fixtures 'cases.json') -Raw | ConvertFrom-Json
        foreach ($name in @('entries/entry-upstream.md', 'entries/entry-tenant.md', 'entries/entry-local.md')) {
            $entry = & $script:Module { param($bytes) Read-LearningEntry -Bytes $bytes } `
                ([IO.File]::ReadAllBytes((Join-Path $script:Fixtures $name)))
            $entry['schemaVersion'] | Should -BeExactly '1.0'
            $entry['id'] | Should -Match '^(?:SL|TL|LL)-'
        }
        foreach ($name in @('entry-invalid-extra.md', 'entry-invalid-version.md', 'entry-invalid-duplicate.md')) {
            { & $script:Module { param($bytes) Read-LearningEntry -Bytes $bytes } `
                    ([IO.File]::ReadAllBytes((Join-Path $script:Fixtures $name))) } | Should -Throw
        }
        foreach ($name in @('index-valid.json', 'index-invalid-traversal.json', 'index-invalid-digest.json')) {
            $index = & $script:Module { param($path) Read-LearningJson $path 4194304 } (Join-Path $script:Fixtures $name)
            if ($name -eq 'index-valid.json') {
                { & $script:Module { param($data) Assert-LearningIndex $data 'squad' } $index } | Should -Not -Throw
            }
            else {
                { & $script:Module { param($data) Assert-LearningIndex $data 'pack' } $index } | Should -Throw
            }
        }
        $index = [IO.File]::ReadAllText((Join-Path $script:Fixtures 'index-valid.json'), $script:Utf8)
        foreach ($invalid in @(
                ($index -replace '"generation":\s*1', '"generation": 2147483648'),
                ($index -replace '"generation":\s*1', '"generation": 1.5'),
                ($index -replace '"schemaVersion":\s*"1.0"', '"schemaVersion": "1.0", "schemaVersion": "1.0"')
            )) {
            $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json')
            [IO.File]::WriteAllText($path, $invalid, $script:Utf8)
            { & $script:Module { param($file) Read-LearningJson $file 4194304 } $path } | Should -Throw
        }
        @($catalog.valid).Count | Should -Be 11
        @($catalog.invalid.PSObject.Properties).Count | Should -Be 10
    }

    It 'resolves absent, optional and invalid storage settings locally without an account or rewrite' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($root)
        $settings = Join-Path $root 'learning-settings.json'
        (& $script:Module { param($dir) Read-LearningSettings $dir } $root) |
            Should -BeExactly 'local-only'
        Test-Path -LiteralPath $settings | Should -BeFalse
        foreach ($name in @('settings-local-only.json', 'settings-tenant-disabled.json',
                'settings-sharepoint-disabled.json', 'settings-managed-disabled.json')) {
            [IO.File]::WriteAllBytes($settings, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures $name)))
            $before = (Get-FileHash -LiteralPath $settings).Hash
            (& $script:Module { param($dir) Read-LearningSettings $dir } $root) | Should -BeExactly 'valid'
            (Get-FileHash -LiteralPath $settings).Hash | Should -BeExactly $before
        }

        foreach ($name in @('settings-invalid-duplicate.json', 'settings-invalid-secret.json',
                'settings-invalid-switch.json')) {
            [IO.File]::WriteAllBytes($settings, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures $name)))
            $before = (Get-FileHash -LiteralPath $settings).Hash
            (& $script:Module { param($dir) Read-LearningSettings $dir } $root) |
                Should -BeExactly 'local-only'
            (Get-FileHash -LiteralPath $settings).Hash | Should -BeExactly $before
        }
    }

    It 'AC-017 invokes the shipped optional four-choice action across processes without prompting or rewriting a denied choice' {
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory($root)
            $settings = Join-Path $root 'learning-settings.json'
            (Invoke-StorageAction $root 'local-only').Result.reasonCode | Should -BeExactly 'selection-unchanged'
            Test-Path -LiteralPath $settings | Should -BeFalse
            foreach ($choice in @('organization-github', 'sharepoint-tenant', 'managed-tenant', 'local-only')) {
                $binding = if ($choice -eq 'local-only') { $null } else { 'existing-binding' }
                $write = Invoke-StorageAction $root $choice $binding
                $write.Exit | Should -Be 0
                $write.Result.status | Should -BeExactly 'saved'
                $write.Result.storage | Should -BeExactly $choice
                $write.Result.effectiveStorage | Should -BeExactly 'local-only'
                $write.Result.reasonCode | Should -BeExactly $(if ($binding) { 'binding-unverified' } else { 'local-only' })
                $bytes = [IO.File]::ReadAllBytes($settings)
                $bytes.Length | Should -BeLessOrEqual 2048
                $bytes[0] | Should -Not -Be 239
                $afterRestart = & pwsh -NoProfile -Command (
                    '$m=Import-Module "' + $script:Module.Path + '" -Force -PassThru; ' +
                    '& $m {param($root) Read-LearningSettings $root -WithQuery} "' + $root + '" | ConvertTo-Json -Compress'
                ) | ConvertFrom-Json
                $LASTEXITCODE | Should -Be 0
                $afterRestart.storage | Should -BeExactly $choice
                $afterRestart.bindingId | Should -BeExactly $binding
                $afterRestart.query | Should -BeFalse
                $unchanged = Invoke-StorageAction $root $choice $binding
                $unchanged.Result.reasonCode | Should -BeExactly 'selection-unchanged'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $bytes) | Should -BeTrue
                $denied = Invoke-StorageAction $root 'organization-github' 'BAD/endpoint'
                $denied.Exit | Should -Be 2
                $denied.Result.reasonCode | Should -BeExactly 'binding-invalid'
                $denied.Result.effectiveStorage | Should -BeExactly 'local-only'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $bytes) | Should -BeTrue
            }
            [IO.File]::WriteAllBytes($settings, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures 'settings-local-only.json')))
            $withSwitch = [IO.File]::ReadAllText($settings, $script:Utf8).Replace('"query": false', '"query": true')
            [IO.File]::WriteAllText($settings, $withSwitch, $script:Utf8)
            $preserved = Invoke-StorageAction $root 'organization-github' 'existing-binding'
            $preserved.Exit | Should -Be 0
            $stored = [IO.File]::ReadAllText($settings, $script:Utf8) | ConvertFrom-Json
            $stored.switches.query | Should -BeTrue
            $stored.switches.propose | Should -BeFalse
            $stored.switches.feedback | Should -BeFalse
            [IO.File]::WriteAllBytes($settings, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures 'settings-invalid-duplicate.json')))
            $before = [IO.File]::ReadAllBytes($settings)
            $denied = Invoke-StorageAction $root 'local-only'
            $denied.Exit | Should -Be 2
            $denied.Result.reasonCode | Should -BeExactly 'settings-invalid'
            [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $before) | Should -BeTrue
    }

    It 'saves the per-learning review mode as a versioned preference without enabling a remote switch' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($root)
        $settings = Join-Path $root 'learning-settings.json'
        $run = {
            param([string[]]$Extra)
            $output = & pwsh -NoProfile -File $script:StorageAction -SquadRoot $root @Extra
            [pscustomobject]@{ Exit = $LASTEXITCODE; Result = ($output | ConvertFrom-Json) }
        }
        (& $run @()).Result.reasonCode | Should -BeExactly 'settings-invalid'
        Test-Path -LiteralPath $settings | Should -BeFalse
        (& $run @('-ConnectionBindingId', 'existing-binding', '-ReviewMode', 'ask-per-learning')).Result.reasonCode |
            Should -BeExactly 'binding-invalid'
        # A route needs its scope; a binding belongs only to the organization route.
        (& $run @('-ReviewMode', 'route')).Result.reasonCode | Should -BeExactly 'settings-invalid'
        (& $run @('-ReviewMode', 'route', '-Route', 'global', '-ConnectionBindingId', 'existing-binding')).Result.reasonCode |
            Should -BeExactly 'binding-invalid'
        (& $run @('-Storage', 'local-only', '-Route', 'private')).Result.reasonCode | Should -BeExactly 'settings-invalid'
        Test-Path -LiteralPath $settings | Should -BeFalse
        $first = & $run @('-ReviewMode', 'ask-per-learning')
        $first.Exit | Should -Be 0
        $first.Result.status | Should -BeExactly 'saved'
        $first.Result.reviewMode | Should -BeExactly 'ask-per-learning'
        $first.Result.effectiveStorage | Should -BeExactly 'local-only'
        $doc = [IO.File]::ReadAllText($settings, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $doc.schemaVersion | Should -BeExactly '2.0'
        $doc.reviewMode | Should -BeExactly 'ask-per-learning'
        $doc.switches.query | Should -BeFalse
        $doc.switches.propose | Should -BeFalse
        $doc.switches.feedback | Should -BeFalse
        $bytes = [IO.File]::ReadAllBytes($settings)
        (& $run @('-ReviewMode', 'ask-per-learning')).Result.reasonCode | Should -BeExactly 'selection-unchanged'
        [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $bytes) | Should -BeTrue
        # A storage change keeps the saved review mode instead of downgrading to 1.0.
        $storage = & $run @('-Storage', 'organization-github', '-ConnectionBindingId', 'existing-binding')
        $storage.Exit | Should -Be 0
        $storage.Result.reasonCode | Should -BeExactly 'binding-unverified'
        $doc = [IO.File]::ReadAllText($settings, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $doc.schemaVersion | Should -BeExactly '2.0'
        $doc.reviewMode | Should -BeExactly 'ask-per-learning'
        $doc.storage | Should -BeExactly 'organization-github'
        $doc.connectionBindingId | Should -BeExactly 'existing-binding'
        $state = & $script:Module { param($dir) Read-LearningSettings $dir -WithQuery } $root
        $state.status | Should -BeExactly 'configured-disabled'
        $state.reviewMode | Should -BeExactly 'ask-per-learning'
        $state.query | Should -BeFalse
        # Answering No saves the chosen destination as a standing route.
        $routed = & $run @('-ReviewMode', 'route', '-Route', 'project')
        $routed.Exit | Should -Be 0
        $routed.Result.reviewMode | Should -BeExactly 'route'
        $routed.Result.route.scope | Should -BeExactly 'project'
        $routed.Result.previousRoute | Should -BeNullOrEmpty
        $doc = [IO.File]::ReadAllText($settings, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $doc.storage | Should -BeExactly 'organization-github'
        $doc.connectionBindingId | Should -BeExactly 'existing-binding'
        $doc.route.scope | Should -BeExactly 'project'
        $doc.Keys | Should -Not -Contain 'suggestedDestination'
        $routeBytes = [IO.File]::ReadAllBytes($settings)
        $same = & $run @('-ReviewMode', 'route', '-Route', 'project')
        $same.Result.reasonCode | Should -BeExactly 'selection-unchanged'
        $same.Result.route.scope | Should -BeExactly 'project'
        [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $routeBytes) | Should -BeTrue
        $organization = & $run @('-ReviewMode', 'route', '-Route', 'organization', '-ConnectionBindingId', 'org-learnings')
        $organization.Result.previousRoute.scope | Should -BeExactly 'project'
        $organization.Result.route.connectionBindingId | Should -BeExactly 'org-learnings'
        # Choosing the organization route again keeps its binding; Yes keeps the destination pre-selected.
        (& $run @('-ReviewMode', 'route', '-Route', 'organization')).Result.reasonCode | Should -BeExactly 'selection-unchanged'
        $ask = & $run @('-ReviewMode', 'ask-per-learning')
        $ask.Result.reviewMode | Should -BeExactly 'ask-per-learning'
        $ask.Result.route.scope | Should -BeExactly 'organization'
        $ask.Result.previousRoute.scope | Should -BeExactly 'organization'
        # A legacy quiet file reads and rewrites as route off.
        $legacy = [IO.File]::ReadAllText($settings, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $legacy.reviewMode = 'quiet'
        $legacy.Remove('route')
        [IO.File]::WriteAllText($settings, ($legacy | ConvertTo-Json -Compress -Depth 4), $script:Utf8)
        (& $script:Module { param($dir) Read-LearningSettings $dir -WithQuery } $root).route.scope | Should -BeExactly 'off'
        $fromQuiet = & $run @('-ReviewMode', 'route', '-Route', 'private')
        $fromQuiet.Exit | Should -Be 0
        $fromQuiet.Result.previousRoute.scope | Should -BeExactly 'off'
        [IO.File]::ReadAllText($settings, $script:Utf8) | Should -Not -Match 'quiet'
        # An enabled 1.0 switch is never ended by saving a review mode: 2.0 switches stay display-only.
        [IO.File]::WriteAllBytes($settings, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures 'settings-local-only.json')))
        $withSwitch = [IO.File]::ReadAllText($settings, $script:Utf8).Replace('"query": false', '"query": true')
        [IO.File]::WriteAllText($settings, $withSwitch, $script:Utf8)
        $switchBytes = [IO.File]::ReadAllBytes($settings)
        $kept = & $run @('-ReviewMode', 'route', '-Route', 'off')
        $kept.Exit | Should -Be 2
        $kept.Result.reasonCode | Should -BeExactly 'settings-switches-enabled'
        [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $switchBytes) | Should -BeTrue
        (& $script:Module { param($dir) Read-LearningSettings $dir -WithQuery } $root).query | Should -BeTrue
        # A storage-only 1.0 preference becomes 2.0 with its storage when the first review mode is saved.
        [IO.File]::WriteAllBytes($settings, [IO.File]::ReadAllBytes((Join-Path $script:Fixtures 'settings-local-only.json')))
        (& $run @('-ReviewMode', 'route', '-Route', 'off')).Exit | Should -Be 0
        $doc = [IO.File]::ReadAllText($settings, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $doc.schemaVersion | Should -BeExactly '2.0'
        $doc.reviewMode | Should -BeExactly 'route'
        $doc.route.scope | Should -BeExactly 'off'
        $doc.switches.query | Should -BeFalse
        $doc.storage | Should -BeExactly 'local-only'
        $doc.Keys | Should -Not -Contain 'connectionBindingId'
        [IO.File]::WriteAllText($settings, '{"schemaVersion":"2.0","reviewMode":"sometimes","switches":{"query":false,"propose":false,"feedback":false}}', $script:Utf8)
        $before = [IO.File]::ReadAllBytes($settings)
        $denied = & $run @('-ReviewMode', 'ask-per-learning')
        $denied.Exit | Should -Be 2
        $denied.Result.reasonCode | Should -BeExactly 'settings-invalid'
        [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($settings), $before) | Should -BeTrue
    }

    It 'enrolls both gates alongside all focused suites without an IQ or provider prerequisite' {
        Import-Module (Join-Path $SourceRoot 'tests/tier0/Tier0TestPlan.psm1') -Force
        $repository = @(Get-Tier0TestPlan -Mode Source -Scope Repository -Shard Contracts | ForEach-Object Name)
        foreach ($suite in @('SquadLearningContracts.Tests.ps1', 'SquadLearningWorkflow.Tests.ps1',
                'SquadLearningsScaffold.Tests.ps1', 'SquadLearningResolver.Tests.ps1',
                'SquadLearningCandidates.Tests.ps1', 'SquadLearningAcceptance.Tests.ps1',
                'SquadLearningPromotion.Tests.ps1')) {
            (@(Get-Tier0TestPlan -Mode Source | Where-Object Name -eq $suite)).Count | Should -Be 1
        }
        $repository | Should -Contain 'SquadLearningContracts.Tests.ps1'
        $repository | Should -Contain 'SquadLearningWorkflow.Tests.ps1'
        $repository | Should -Not -Contain 'SquadIqRuntime.Tests.ps1'
    }

    It 'keeps the local script path free of model, provider, install and transport invocations' {
        $scripts = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts'
        foreach ($name in @('SquadLearnings.psm1', 'SquadLearningCandidates.psm1',
                'Get-SquadLearningCandidates.ps1', 'New-SquadLearningEntry.ps1',
                'New-SquadLearningIndex.ps1', 'Update-SquadProjectLearningIndex.ps1',
                'Initialize-SquadLearningsRepo.ps1', 'Get-SquadDispatchBrief.ps1',
                'Set-SquadLearningStorage.ps1', 'SquadLearningRoute.psm1', 'Export-SquadLearningOutbox.ps1',
                'Write-SquadVerdict.ps1', 'Write-SquadHandoff.ps1')) {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $scripts $name),
                [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0
            $calls = @($ast.FindAll({
                        param($node)
                        $node -is [Management.Automation.Language.CommandAst] -and
                        $node.GetCommandName() -in @('Invoke-WebRequest', 'Invoke-RestMethod',
                            'Invoke-SquadProviderAdapter', 'Connect-MgGraph', 'apm', 'gh', 'curl',
                            'copilot', 'azd', 'npm')
                    }, $true))
            $calls.Count | Should -Be 0 -Because $name
        }
    }

    It 'AC-073 traces zero AI or model invocation in the local brief and selector' {
        $scripts = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts'
        foreach ($name in @('Get-SquadDispatchBrief.ps1', 'SquadLearnings.psm1')) {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $scripts $name),
                [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0
            $calls = @($ast.FindAll({
                        param($node)
                        $node -is [Management.Automation.Language.CommandAst] -and
                        $node.GetCommandName() -match '^(?:copilot|Invoke-.*(?:Agent|Model|AI)|Start-SquadAgent)$'
                    }, $true))
            $calls.Count | Should -Be 0 -Because $name
        }
    }

    It 'AC-074 traces zero network invocation in the local brief and selector' {
        $scripts = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts'
        foreach ($name in @('Get-SquadDispatchBrief.ps1', 'SquadLearnings.psm1')) {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $scripts $name),
                [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0
            $calls = @($ast.FindAll({
                        param($node)
                        $node -is [Management.Automation.Language.CommandAst] -and
                        $node.GetCommandName() -match '^(?:Invoke-(?:WebRequest|RestMethod|SquadProviderAdapter)|curl|wget|gh|az|Connect-MgGraph)$'
                    }, $true))
            $calls.Count | Should -Be 0 -Because $name
        }
    }

    It 'AC-063 refuses prompt commands on the unverified Tenant read path' {
        $tokens = $null; $errors = $null
        $path = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/SquadLearnings.psm1'
        $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        @($ast.FindAll({
                    param($node)
                    $node -is [Management.Automation.Language.CommandAst] -and
                    $node.GetCommandName() -in @('Read-Host', 'PromptForChoice', 'PromptForCredential')
                }, $true)).Count | Should -Be 0
    }
}

Describe 'P03-T04 reviewed cold index publisher' {
            It 'AC-027 publishes every valid multirow table identity with independent exact spans and whole-file digests' {
                $fixture = New-PublisherFixture -Tenant
                Add-LegacyFixtureRow $fixture 'TL-002'
                Add-LegacyFixtureRow $fixture 'TL-1000' 'Preserve the reviewed fourth rule.'
                $preview = Invoke-Publisher $fixture -Tenant -Legacy
                $preview.Exit | Should -Be 0 -Because $preview.Raw
                $preview.Receipt.entries | Should -Be 4
                $index = $preview.Receipt.indexContent | ConvertFrom-Json -AsHashtable
                $legacy = @($index.entries | Where-Object { $_['legacySpan'] })
                @($legacy | ForEach-Object { $_['id'] } | Sort-Object) |
                    Should -Be @('TL-001', 'TL-002', 'TL-1000')
                $table = [IO.File]::ReadAllBytes((Join-Path $fixture.Root 'tenant-learnings.md'))
                foreach ($row in $legacy) {
                    $row.fileDigest | Should -BeExactly (Get-TestDigest $table)
                    $row.fileUtf8Bytes | Should -Be $table.Length
                    $span = $row.legacySpan
                    $slice = [byte[]]::new($span.utf8Bytes)
                    [array]::Copy($table, $span.offset, $slice, 0, $slice.Length)
                    $span.digest | Should -BeExactly (Get-TestDigest $slice)
                    $script:Utf8.GetString($slice) | Should -Match ('^\| ' + $row.id + ' \|')
                }
                (Invoke-Publisher $fixture -Tenant -Legacy -Write -Confirmed `
                    -ExpectedDigest $preview.Receipt.digest -ExpectedBytes "$($preview.Receipt.utf8Bytes)").Exit |
                    Should -Be 0
                $actual = & $script:Module { param($path) Read-LearningJson $path 4194304 } $fixture.Index
                { & $script:Module { param($data) Assert-LearningIndex $data 'pack' } $actual } | Should -Not -Throw
            }

            It 'AC-079 through AC-082 and AC-087 independently bind index shape, generation and both source digests' {
                $fixture = New-PublisherFixture -Tenant
                $preview = Invoke-Publisher $fixture -Tenant -Legacy
                $preview.Exit | Should -Be 0 -Because $preview.Raw
                (Invoke-Publisher $fixture -Tenant -Legacy -Write -Confirmed `
                    -ExpectedDigest $preview.Receipt.digest -ExpectedBytes "$($preview.Receipt.utf8Bytes)").Exit |
                    Should -Be 0
                $index = [IO.File]::ReadAllText($fixture.Index, $script:Utf8) | ConvertFrom-Json -AsHashtable
                @($index.Keys | Sort-Object) | Should -Be @(
                    @('schemaVersion', 'kind', 'generation', 'generatedAt',
                        'corpusGenerationDigest', 'sources', 'entries', 'tombstones') | Sort-Object)
                $index['schemaVersion'] | Should -BeExactly '1.0'
                $index['generation'] | Should -Be 1
                $index['sources'].Count | Should -Be 2
                $perFile = @($index['entries'] | Where-Object { $_['sourceId'] -ceq ('a' * 32) })
                $perFile.Count | Should -Be 1
                $perFile[0]['fileDigest'] | Should -BeExactly (Get-TestDigest ([IO.File]::ReadAllBytes($fixture.Entry)))
                $sourceTuples = [string[]]@($perFile | ForEach-Object {
                    ConvertTo-Json -InputObject @($_['sourceId'], $_['scope'], $_['id'],
                        $_['fileDigest'], @($_['supersedes'])) -Depth 10 -Compress
                })
                [array]::Sort($sourceTuples, [StringComparer]::Ordinal)
                (@($index['sources'] | Where-Object { $_['sourceId'] -ceq ('a' * 32) })[0])['generationDigest'] |
                    Should -BeExactly (Get-TestDigest ($script:Utf8.GetBytes('[' + ($sourceTuples -join ',') + ']')))
                $legacyBytes = [IO.File]::ReadAllBytes((Join-Path $fixture.Root 'tenant-learnings.md'))
                (@($index['sources'] | Where-Object { $_['sourceId'] -ceq ('b' * 32) })[0])['generationDigest'] |
                    Should -BeExactly (Get-TestDigest $legacyBytes)
                $entryTuples = [string[]]@($index['entries'] | ForEach-Object {
                    ConvertTo-Json -InputObject @($_['sourceId'], $_['scope'], $_['id'],
                        $_['fileDigest'], @($_['supersedes'])) -Depth 10 -Compress
                })
                [array]::Sort($entryTuples, [StringComparer]::Ordinal)
                $tombTuples = [string[]]@($index['tombstones'] | ForEach-Object {
                    ConvertTo-Json -InputObject @($_['sourceId'], $_['scope'], $_['id'],
                        $_['byId'], $_['approvedGenerationDigest'], $_['state']) -Compress
                })
                [array]::Sort($tombTuples, [StringComparer]::Ordinal)
                $corpusBytes = $script:Utf8.GetBytes('{"entries":[' + ($entryTuples -join ',') +
                    '],"tombstones":[' + ($tombTuples -join ',') + ']}')
                $index['corpusGenerationDigest'] | Should -BeExactly (Get-TestDigest $corpusBytes)
            }

            It 'AC-024 refuses omission of an existing legacy table and malformed or duplicate extra rows without replacement' {
                $fixture = New-PublisherFixture -Tenant
                Add-LegacyFixtureRow $fixture 'TL-002'
                (Invoke-Publisher $fixture -Tenant).Receipt.reasonCode | Should -BeExactly 'index-legacy'
                Test-Path $fixture.Index | Should -BeFalse
                $preview = (Invoke-Publisher $fixture -Tenant -Legacy).Receipt
                (Invoke-Publisher $fixture -Tenant -Legacy -Write -Confirmed `
                    -ExpectedDigest $preview.digest -ExpectedBytes "$($preview.utf8Bytes)").Exit | Should -Be 0
                $before = [IO.File]::ReadAllBytes($fixture.Index)
                foreach ($bad in @('TL-00X', 'TL-002', 'TL-003')) {
                    $file = Join-Path $fixture.Root 'tenant-learnings.md'
                    $old = [IO.File]::ReadAllBytes($file)
                    if ($bad -eq 'TL-003') {
                        [IO.File]::AppendAllText($file,
                            "| $bad | Bad incomplete row |`n", $script:Utf8)
                    }
                    else { Add-LegacyFixtureRow $fixture $bad }
                    $refused = Invoke-Publisher $fixture -Tenant -Legacy -Generation 2 `
                        -GeneratedAt '2026-12-16T08:00:01Z'
                    $refused.Exit | Should -Be 2
                    $refused.Receipt.reasonCode | Should -BeExactly 'index-legacy'
                    [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $before) |
                        Should -BeTrue
                    [IO.File]::WriteAllBytes($file, $old)
                }
            }
            It 'publishes a tenant plugin corpus and resolves its pinned index after confirmation' {
                $fixture = New-PublisherFixture -Tenant
                $sourceBytes = [IO.File]::ReadAllBytes($fixture.Entry)
                $preview = Invoke-Publisher $fixture -Tenant -Legacy -SourceKind plugin
                $preview.Exit | Should -Be 0 -Because $preview.Raw
                $preview.Receipt.status | Should -BeExactly 'preview'
                Test-Path -LiteralPath $fixture.Index | Should -BeFalse
                $before = Get-SquadLearnings -RepoRoot $fixture.Base -SquadRoot $fixture.Squad `
                    -SkillRoot $script:Skill -UserRoot (Join-Path $fixture.Base 'no-user') `
                    -ActiveProfile default -Packs @('dotnet') -Role developer -Audience role
                $before.learnings.status | Should -BeExactly 'repair-needed'
                $written = Invoke-Publisher $fixture -Tenant -Legacy -SourceKind plugin `
                    -Write -Confirmed -ExpectedDigest $preview.Receipt.digest `
                    -ExpectedBytes "$($preview.Receipt.utf8Bytes)"
                $written.Exit | Should -Be 0 -Because $written.Raw
                $written.Receipt.status | Should -BeExactly 'written-local'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index),
                    $script:Utf8.GetBytes($preview.Receipt.indexContent)) | Should -BeTrue
                $index = & $script:Module { param($path) Read-LearningJson $path 4194304 } $fixture.Index
                { & $script:Module { param($data) Assert-LearningIndex $data 'pack' } $index } |
                    Should -Not -Throw
                @($index['sources'] | Where-Object { $_['kind'] -ceq 'plugin' }).Count | Should -Be 1
                $entry = @($index['entries'] | Where-Object { $_['id'] -ceq 'TL-abcdef0123456789abcdef0123456789' })[0]
                $entry['scope'] | Should -BeExactly 'tenant'
                $entry['fileDigest'] | Should -BeExactly (Get-TestDigest $sourceBytes)
                $selected = Get-SquadLearnings -RepoRoot $fixture.Base -SquadRoot $fixture.Squad `
                    -SkillRoot $script:Skill -UserRoot (Join-Path $fixture.Base 'no-user') `
                    -ActiveProfile default -Packs @('dotnet') -Role developer -Audience role
                @($selected.learnings.selected).Count | Should -Be 1
                $selected.learnings.status | Should -BeExactly 'selected'
                $selected.learnings.selected[0].id | Should -BeExactly $entry['id']
                $selected.learnings.selected[0].sourceScope | Should -BeExactly 'tenant'
                $selected.learnings.selected[0].sourceId | Should -BeExactly $entry['sourceId']
                $selected.learnings.selected[0].fileDigest | Should -BeExactly $entry['fileDigest']
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Entry),
                    $sourceBytes) | Should -BeTrue
            }

            It 'refuses unrelated source and scope pairs without publishing an index' {
                $fixture = New-PublisherFixture
                foreach ($case in @(
                        @{ SourceKind = 'workspace'; Scope = 'upstream' },
                        @{ SourceKind = 'user'; Scope = 'upstream' },
                        @{ SourceKind = 'apm'; Scope = 'upstream' },
                        @{ SourceKind = 'shipped'; Scope = 'tenant' },
                        @{ SourceKind = 'shipped'; Scope = 'local' },
                        @{ SourceKind = 'plugin'; Scope = 'local' },
                        @{ SourceKind = 'user'; Scope = 'local' },
                        @{ SourceKind = 'apm'; Scope = 'local' }
                    )) {
                    $refusal = Invoke-Publisher $fixture -SourceKind $case.SourceKind `
                        -RequestedScope $case.Scope
                    $refusal.Exit | Should -Be 2 -Because "$($case.SourceKind)/$($case.Scope): $($refusal.Raw)"
                    $refusal.Receipt.reasonCode | Should -BeExactly 'index-source'
                    Test-Path -LiteralPath $fixture.Index | Should -BeFalse
                }
            }

            It 'publishes a complete mixed tenant and legacy generation with pinned spans, digests and durable tombstones' {
                $fixture = New-PublisherFixture -Tenant
                $preview = Invoke-Publisher $fixture -Tenant -Legacy
                $preview.Exit | Should -Be 0 -Because $preview.Raw
                $preview.Receipt.entries | Should -Be 2
                $preview.Receipt.tombstones | Should -Be 1
                $preview.Receipt.indexContent | Should -Match '"legacySpan"'
                $preview.Receipt.provenanceContent | Should -Match '"legacy":'
                $preview.Receipt.provenanceDigest | Should -BeExactly (
                    Get-TestDigest ($script:Utf8.GetBytes($preview.Receipt.provenanceContent)))
                Test-Path (Join-Path $fixture.Corpus 'provenance.json') | Should -BeFalse
                ('sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                            $script:Utf8.GetBytes($preview.Receipt.indexContent))).ToLowerInvariant()) |
                    Should -BeExactly $preview.Receipt.digest
                Test-Path $fixture.Index | Should -BeFalse
                $same = Invoke-Publisher $fixture -Tenant -Legacy
                $same.Receipt.digest | Should -BeExactly $preview.Receipt.digest
                $write = Invoke-Publisher $fixture -Tenant -Legacy -Write -Confirmed `
                    -ExpectedDigest $preview.Receipt.digest -ExpectedBytes "$($preview.Receipt.utf8Bytes)"
                $write.Exit | Should -Be 0 -Because $write.Raw
                $write.Receipt.status | Should -BeExactly 'written-local'
                $pinPath = Join-Path $fixture.Corpus 'provenance.json'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($pinPath),
                    $script:Utf8.GetBytes($preview.Receipt.provenanceContent)) | Should -BeTrue
                $pin = [IO.File]::ReadAllText($pinPath, $script:Utf8) | ConvertFrom-Json -AsHashtable
                @($pin.Keys | Sort-Object) | Should -Be @(
                    @('schemaVersion', 'kind', 'sourceId', 'scope', 'relativePath',
                        'fileDigest', 'corpusGenerationDigest', 'suppressedIds', 'legacy') | Sort-Object)
                @($pin.legacy.Keys | Sort-Object) | Should -Be @('digest', 'relativePath')
                $pin.sourceId | Should -BeExactly ('b' * 32)
                $pin.scope | Should -BeExactly 'tenant'
                $pin.fileDigest | Should -BeExactly $preview.Receipt.digest
                $pin.legacy.digest | Should -BeExactly (Get-TestDigest (
                    [IO.File]::ReadAllBytes((Join-Path $fixture.Root 'tenant-learnings.md'))))
                @($pin.suppressedIds) | Should -Be @('TL-001')
                (Get-FileHash $fixture.Index -Algorithm SHA256).Hash.ToLowerInvariant() |
                    Should -BeExactly $preview.Receipt.digest.Substring(7)
                $index = & $script:Module { param($path) Read-LearningJson $path 4194304 } $fixture.Index
                { & $script:Module { param($data) Assert-LearningIndex $data 'pack' } $index } | Should -Not -Throw
                $index['sources'].Count | Should -Be 2
                $index['entries'].Count | Should -Be 2
                [IO.File]::ReadAllText($fixture.Index, $script:Utf8) | Should -BeExactly $preview.Receipt.indexContent
                $legacy = @($index['entries'] | Where-Object { $_['id'] -ceq 'TL-001' })[0]
                $legacy['legacySpan']['utf8Bytes'] | Should -BeGreaterThan 0
                $legacy['fileDigest'] | Should -BeExactly `
                    ('sha256:' + (Get-FileHash (Join-Path $fixture.Root 'tenant-learnings.md')).Hash.ToLowerInvariant())
                $index['tombstones'][0]['byId'] | Should -BeExactly 'TL-abcdef0123456789abcdef0123456789'
                $index['tombstones'][0]['approvedGenerationDigest'] | Should -BeExactly $legacy['fileDigest']
                $selected = Get-SquadLearnings -RepoRoot $fixture.Base -SquadRoot $fixture.Squad `
                    -SkillRoot $script:Skill -UserRoot (Join-Path $fixture.Base 'no-user') `
                    -ActiveProfile default -Packs @('dotnet') -Role developer
                @($selected.learnings.selected | ForEach-Object { $_.id }) |
                    Should -Contain 'TL-abcdef0123456789abcdef0123456789'
                @($selected.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain 'TL-001'
                $next = Invoke-Publisher $fixture -Tenant -Legacy -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z'
                $next.Exit | Should -Be 0 -Because $next.Raw
                $replacement = Invoke-Publisher $fixture -Tenant -Legacy -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z' -Write -Confirmed `
                    -ExpectedDigest $next.Receipt.digest -ExpectedBytes "$($next.Receipt.utf8Bytes)"
                $replacement.Exit | Should -Be 0 -Because $replacement.Raw
                $updated = & $script:Module { param($path) Read-LearningJson $path 4194304 } $fixture.Index
                $updated['generation'] | Should -Be 2
                $updated['tombstones'][0]['approvedGenerationDigest'] | Should -BeExactly `
                    $index['tombstones'][0]['approvedGenerationDigest']
                @(Get-ChildItem $fixture.Corpus -Force -File | Where-Object Name -Match '^\.index-').Count | Should -Be 0
            }

            It 'accepts an empty reviewed corpus and preserves the exact pre-reviewed shipped legacy generation' {
                $empty = New-PublisherFixture
                [IO.File]::Delete($empty.Entry)
                $preview = Invoke-Publisher $empty
                $preview.Exit | Should -Be 0 -Because $preview.Raw
                $preview.Receipt.entries | Should -Be 0
                (Invoke-Publisher $empty -Write -Confirmed -ExpectedDigest $preview.Receipt.digest `
                        -ExpectedBytes "$($preview.Receipt.utf8Bytes)").Exit | Should -Be 0
                $emptyIndex = & $script:Module { param($path) Read-LearningJson $path 4194304 } $empty.Index
                { & $script:Module { param($data) Assert-LearningIndex $data 'pack' } $emptyIndex } |
                    Should -Not -Throw
                $shipped = & pwsh -NoProfile -File $script:Publisher `
                    -CorpusRoot (Join-Path $script:Skill 'learnings') -SourceId ('a' * 32) `
                    -SourceKind shipped -Scope upstream -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z' `
                    -LegacySourceId '99999999999999999999999999999991' `
                    -LegacyKind legacy-shared -LegacyLastVerified '2026-12-16' | ConvertFrom-Json
                $LASTEXITCODE | Should -Be 0
                $shipped.status | Should -BeExactly 'preview'
                $shipped.entries | Should -Be 1
                $shipped.corpusGenerationDigest | Should -BeExactly `
                    'sha256:c8358890a784ff4263c6f2f25c84dd7201a9f4b8330b4f429add7339c47cad19'
            }

            It 'does not treat an older tenant index as approval for newly unsafe legacy content' {
                $fixture = New-PublisherFixture -Tenant
                [IO.File]::Delete($fixture.Entry)
                $preview = (Invoke-Publisher $fixture -Tenant -Legacy).Receipt
                (Invoke-Publisher $fixture -Tenant -Legacy -Write -Confirmed `
                        -ExpectedDigest $preview.digest -ExpectedBytes "$($preview.utf8Bytes)").Exit | Should -Be 0
                $legacyPath = Join-Path $fixture.Root 'tenant-learnings.md'
                $original = [IO.File]::ReadAllText($legacyPath, $script:Utf8)
                $unsafe = $original.Replace('Use the reviewed platform module first.', 'Write to person@example.invalid.')
                [IO.File]::WriteAllText($legacyPath, $unsafe, $script:Utf8)
                $index = & $script:Module { param($path) Read-LearningJson $path 4194304 } $fixture.Index
                $row = $index['entries'][0]
                $line = [regex]::Match($unsafe, '(?m)^\| TL-001 \|[^\r\n]*(?:\r?\n|$)')
                $rowBytes = $script:Utf8.GetBytes($line.Value)
                $row['fileDigest'] = Get-TestDigest ($script:Utf8.GetBytes($unsafe))
                $row['fileUtf8Bytes'] = $script:Utf8.GetByteCount($unsafe)
                $row['ruleUtf8Bytes'] = $script:Utf8.GetByteCount('Write to person@example.invalid.')
                $row['legacySpan']['offset'] = $script:Utf8.GetByteCount($unsafe.Substring(0, $line.Index))
                $row['legacySpan']['utf8Bytes'] = $rowBytes.Length
                $row['legacySpan']['digest'] = Get-TestDigest $rowBytes
                $index['sources'][1]['generationDigest'] = $row['fileDigest']
                $tuple = ConvertTo-Json -InputObject @($row['sourceId'], $row['scope'], $row['id'],
                    $row['fileDigest'], @($row['supersedes'])) -Depth 10 -Compress
                $index['corpusGenerationDigest'] = Get-TestDigest ($script:Utf8.GetBytes(
                        '{"entries":[' + $tuple + '],"tombstones":[]}'))
                [IO.File]::WriteAllText($fixture.Index,
                    (ConvertTo-Json -InputObject $index -Compress -Depth 20), $script:Utf8)
                { & $script:Module { param($data) Assert-LearningIndex $data 'pack' } $index } |
                    Should -Not -Throw
                $before = [IO.File]::ReadAllBytes($fixture.Index)
                $attempt = Invoke-Publisher $fixture -Tenant -Legacy -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z'
                $attempt.Exit | Should -Be 2
                $attempt.Receipt.reasonCode | Should -BeExactly 'index-invalid'
                $pinPath = Join-Path $fixture.Corpus 'provenance.json'
                $pin = [IO.File]::ReadAllText($pinPath, $script:Utf8) | ConvertFrom-Json -AsHashtable
                $pin.fileDigest = Get-TestDigest $before
                $pin.corpusGenerationDigest = $index['corpusGenerationDigest']
                $pin.legacy.digest = $row['fileDigest']
                [IO.File]::WriteAllText($pinPath, (ConvertTo-Json $pin -Depth 10), $script:Utf8)
                $attempt = Invoke-Publisher $fixture -Tenant -Legacy -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z'
                $attempt.Receipt.reasonCode | Should -BeExactly 'index-unsafe'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $before) |
                    Should -BeTrue
            }

            It 'AC-023 refuses missing confirmation, wrong digest, changed byte count and stale generations without writing' {
                $fixture = New-PublisherFixture
                $preview = Invoke-Publisher $fixture
                $preview.Exit | Should -Be 0 -Because $preview.Raw
                (Invoke-Publisher $fixture -Write -ExpectedDigest $preview.Receipt.digest `
                        -ExpectedBytes "$($preview.Receipt.utf8Bytes)").Receipt.reasonCode |
                    Should -BeExactly 'index-confirmation'
                (Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest ('sha256:' + ('0' * 64)) `
                        -ExpectedBytes "$($preview.Receipt.utf8Bytes)").Receipt.reasonCode |
                    Should -BeExactly 'index-confirmation'
                (Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest $preview.Receipt.digest `
                        -ExpectedBytes "$($preview.Receipt.utf8Bytes - 1)").Receipt.reasonCode |
                    Should -BeExactly 'index-confirmation'
                (Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest $preview.Receipt.digest `
                        -ExpectedBytes '1.5').Receipt.reasonCode | Should -BeExactly 'index-confirmation'
                Test-Path $fixture.Index | Should -BeFalse
                (Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest $preview.Receipt.digest `
                        -ExpectedBytes "$($preview.Receipt.utf8Bytes)").Exit | Should -Be 0
                (Invoke-Publisher $fixture -Generation 1).Receipt.reasonCode | Should -BeExactly 'index-generation'
                (Invoke-Publisher $fixture -Generation 3).Receipt.reasonCode | Should -BeExactly 'index-generation'
                (Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z' `
                        -ExpectedDigest $preview.Receipt.digest).Receipt.reasonCode |
                    Should -BeExactly 'index-confirmation'
            }

            It 'AC-024/AC-062 preserves the published generation on absent or mismatched next confirmation' {
                $fixture = New-PublisherFixture
                $first = (Invoke-Publisher $fixture).Receipt
                $published = Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest $first.digest `
                    -ExpectedBytes "$($first.utf8Bytes)"
                $published.Exit | Should -Be 0
                $before = [IO.File]::ReadAllBytes($fixture.Index)
                $second = (Invoke-Publisher $fixture -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z').Receipt
                $second.status | Should -BeExactly 'preview'
                foreach ($case in @(
                        @{ Confirmed = $false; Digest = $second.digest; Bytes = "$($second.utf8Bytes)" },
                        @{ Confirmed = $true; Digest = ('sha256:' + ('0' * 64)); Bytes = "$($second.utf8Bytes)" },
                        @{ Confirmed = $true; Digest = $second.digest; Bytes = "$($second.utf8Bytes + 1)" })) {
                    $refused = Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z' `
                        -Write -Confirmed:$case.Confirmed -ExpectedDigest $case.Digest -ExpectedBytes $case.Bytes
                    $refused.Exit | Should -Be 2
                    $refused.Receipt.reasonCode | Should -BeExactly 'index-confirmation'
                    [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $before) |
                        Should -BeTrue
                }
                $accepted = Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z' `
                    -Write -Confirmed -ExpectedDigest $second.digest -ExpectedBytes "$($second.utf8Bytes)"
                $accepted.Exit | Should -Be 0
                $accepted.Receipt.status | Should -BeExactly 'written-local'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index),
                    $script:Utf8.GetBytes($second.indexContent)) | Should -BeTrue
            }

            It 'refuses changed corpus and unsafe or malformed entries while preserving the previous index' {
                $fixture = New-PublisherFixture
                $preview = (Invoke-Publisher $fixture).Receipt
                (Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest $preview.digest `
                        -ExpectedBytes "$($preview.utf8Bytes)").Exit | Should -Be 0
                $before = [IO.File]::ReadAllBytes($fixture.Index)
                $data = [IO.File]::ReadAllText($fixture.Entry, $script:Utf8)
                [IO.File]::WriteAllText($fixture.Entry, $data.Replace('Synthetic accessibility test',
                        'person@example.invalid'), $script:Utf8)
                (Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z').Receipt.reasonCode |
                    Should -BeExactly 'index-unsafe'
                [IO.File]::WriteAllText($fixture.Entry, $data.Replace('schemaVersion: "1.0"',
                        "schemaVersion: `"`"1.0`"`"`n" + 'schemaVersion: "1.0"'), $script:Utf8)
                (Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z').Exit |
                    Should -Be 2
                [IO.File]::WriteAllText($fixture.Entry, $data, $script:Utf8)
                $next = (Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z').Receipt
                [IO.File]::WriteAllText($fixture.Entry, ($data + 'Changed after preview'), $script:Utf8)
                (Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z' -Write -Confirmed `
                        -ExpectedDigest $next.digest -ExpectedBytes "$($next.utf8Bytes)").Receipt.reasonCode |
                    Should -BeExactly 'index-confirmation'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $before) |
                    Should -BeTrue
                @(Get-ChildItem $fixture.Corpus -Force -File | Where-Object Name -Match '^\.index-').Count | Should -Be 0
            }

            It 'AC-036 preserves the exact prior valid generation on a colliding successor corpus' {
                $fixture = New-PublisherFixture -Tenant
                $first = (Invoke-Publisher $fixture -Tenant -Legacy).Receipt
                $written = Invoke-Publisher $fixture -Tenant -Legacy -Write -Confirmed `
                    -ExpectedDigest $first.digest -ExpectedBytes "$($first.utf8Bytes)"
                $written.Exit | Should -Be 0 -Because $written.Raw
                $prior = [IO.File]::ReadAllBytes($fixture.Index)
                $priorPin = [IO.File]::ReadAllBytes((Join-Path $fixture.Corpus 'provenance.json'))
                $collision = Join-Path $fixture.Corpus 'entries/duplicate.md'
                [IO.File]::WriteAllBytes($collision, [IO.File]::ReadAllBytes($fixture.Entry))
                $refused = Invoke-Publisher $fixture -Tenant -Legacy -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z' -Write -Confirmed `
                    -ExpectedDigest $first.digest -ExpectedBytes "$($first.utf8Bytes)"
                $refused.Exit | Should -Be 2
                $refused.Receipt.reasonCode | Should -BeExactly 'index-collision'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $prior) |
                    Should -BeTrue
                [Linq.Enumerable]::SequenceEqual(
                    [IO.File]::ReadAllBytes((Join-Path $fixture.Corpus 'provenance.json')), $priorPin) |
                    Should -BeTrue
            }

            It 'AC-036 preserves the exact prior valid generation on over-capacity successor corpus' {
                $fixture = New-PublisherFixture
                $first = (Invoke-Publisher $fixture).Receipt
                $written = Invoke-Publisher $fixture -Write -Confirmed `
                    -ExpectedDigest $first.digest -ExpectedBytes "$($first.utf8Bytes)"
                $written.Exit | Should -Be 0 -Because $written.Raw
                $prior = [IO.File]::ReadAllBytes($fixture.Index)
                $priorPin = [IO.File]::ReadAllBytes((Join-Path $fixture.Corpus 'provenance.json'))
                [IO.File]::WriteAllBytes($fixture.Entry, [byte[]]::new(8193))
                $refused = Invoke-Publisher $fixture -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z' -Write -Confirmed `
                    -ExpectedDigest $first.digest -ExpectedBytes "$($first.utf8Bytes)"
                $refused.Exit | Should -Be 2
                $refused.Receipt.reasonCode | Should -BeExactly 'index-capacity'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $prior) |
                    Should -BeTrue
                [Linq.Enumerable]::SequenceEqual(
                    [IO.File]::ReadAllBytes((Join-Path $fixture.Corpus 'provenance.json')), $priorPin) |
                    Should -BeTrue
            }

            It 'AC-036 preserves a valid prior generation when an independently malformed successor is submitted' {
                $fixture = New-PublisherFixture
                $first = (Invoke-Publisher $fixture).Receipt
                $written = Invoke-Publisher $fixture -Write -Confirmed `
                    -ExpectedDigest $first.digest -ExpectedBytes "$($first.utf8Bytes)"
                $written.Exit | Should -Be 0 -Because $written.Raw
                $prior = [IO.File]::ReadAllBytes($fixture.Index)
                $entry = [IO.File]::ReadAllText($fixture.Entry, $script:Utf8)
                [IO.File]::WriteAllText($fixture.Entry, $entry.Replace(
                        'schemaVersion: "1.0"', "schemaVersion: `"`"1.0`"`"`n" + 'schemaVersion: "1.0"'),
                    $script:Utf8)
                $refused = Invoke-Publisher $fixture -Generation 2 `
                    -GeneratedAt '2026-12-16T08:00:01Z' -Write -Confirmed `
                    -ExpectedDigest $first.digest -ExpectedBytes "$($first.utf8Bytes)"
                $refused.Exit | Should -Be 2
                $refused.Receipt.reasonCode | Should -BeExactly 'index-invalid'
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $prior) |
                    Should -BeTrue
            }

            It 'refuses duplicate IDs, competing edges, cycles and unknown successors without an index' {
                $fixture = New-PublisherFixture -Tenant
                $original = [IO.File]::ReadAllText($fixture.Entry, $script:Utf8)
                $duplicate = Join-Path $fixture.Corpus 'entries/duplicate.md'
                [IO.File]::WriteAllText($duplicate, $original, $script:Utf8)
                (Invoke-Publisher $fixture -Tenant -Legacy).Receipt.reasonCode | Should -BeExactly 'index-collision'
                $otherId = 'TL-11111111111111111111111111111111'
                $competing = $original.Replace('TL-abcdef0123456789abcdef0123456789', $otherId)
                [IO.File]::WriteAllText($duplicate, $competing, $script:Utf8)
                (Invoke-Publisher $fixture -Tenant -Legacy).Receipt.reasonCode | Should -BeExactly 'index-supersession'
                [IO.File]::WriteAllText($duplicate, $competing.Replace('supersedes: [TL-001]',
                        'supersedes: [TL-abcdef0123456789abcdef0123456789]'), $script:Utf8)
                [IO.File]::WriteAllText($fixture.Entry, $original.Replace('supersedes: [TL-001]',
                        "supersedes: [$otherId]"), $script:Utf8)
                (Invoke-Publisher $fixture -Tenant -Legacy).Receipt.reasonCode | Should -BeExactly 'index-supersession'
                [IO.File]::WriteAllText($fixture.Entry, $original, $script:Utf8)
                [IO.File]::WriteAllText($duplicate, $competing.Replace('supersedes: [TL-001]',
                        'supersedes: [TL-ffffffffffffffffffffffffffffffff]'), $script:Utf8)
                (Invoke-Publisher $fixture -Tenant -Legacy).Receipt.reasonCode | Should -BeExactly 'index-supersession'
                Test-Path $fixture.Index | Should -BeFalse
            }

            It 'refuses linked paths, invalid source bindings and entry or legacy overflow without partial output' {
                $fixture = New-PublisherFixture
                $contents = [IO.File]::ReadAllBytes($fixture.Entry)
                [IO.File]::WriteAllBytes($fixture.Entry, [byte[]]::new(8193))
                (Invoke-Publisher $fixture).Receipt.reasonCode | Should -BeExactly 'index-capacity'
                [IO.File]::WriteAllBytes($fixture.Entry, $contents)
                $arguments = @('-NoProfile', '-File', $script:Publisher, '-CorpusRoot', $fixture.Corpus,
                    '-SourceId', ('a' * 32), '-SourceKind', 'shipped', '-Scope', 'local',
                    '-Generation', '1', '-GeneratedAt', $script:Stamp)
                $refusal = & pwsh @arguments | ConvertFrom-Json
                $LASTEXITCODE | Should -Be 2
                $refusal.reasonCode | Should -BeExactly 'index-source'
                $link = Join-Path $fixture.Corpus 'entries/linked.md'
                try {
                    $null = [IO.File]::CreateSymbolicLink($link, $fixture.Entry)
                }
                catch [UnauthorizedAccessException], [IO.IOException] {
                    Write-Verbose "Symbolic-link fixture unavailable on this host: $($_.Exception.GetType().Name)"
                }
                if (Test-Path -LiteralPath $link) {
                    (Invoke-Publisher $fixture).Receipt.reasonCode | Should -BeExactly 'index-path'
                }
                $legacy = New-PublisherFixture -Tenant
                $legacyPath = Join-Path $legacy.Root 'tenant-learnings.md'
                [IO.File]::WriteAllBytes($legacyPath, [byte[]]::new(1048577))
                (Invoke-Publisher $legacy -Tenant -Legacy).Receipt.reasonCode | Should -BeExactly 'index-capacity'
                [IO.File]::WriteAllBytes($legacyPath,
                    [IO.File]::ReadAllBytes((Join-Path $script:Fixtures 'tenant-learnings.md')))
                [IO.File]::AppendAllText($legacyPath,
                    "`n| TL-bad-id | Additional row | Unsafe to ignore | Default profile | Fixture | 2026-06-22 |`n",
                    $script:Utf8)
                (Invoke-Publisher $legacy -Tenant -Legacy).Receipt.reasonCode |
                    Should -BeExactly 'index-legacy'
                $slugFixture = New-PublisherFixture
                $unsafeSlug = Join-Path $slugFixture.Corpus 'entries/tenant-01234567-89ab-cdef-0123-456789abcdef.md'
                [IO.File]::Move($slugFixture.Entry, $unsafeSlug)
                (Invoke-Publisher $slugFixture).Receipt.reasonCode | Should -BeExactly 'index-unsafe'
                Test-Path $fixture.Index | Should -BeFalse
                Test-Path $legacy.Index | Should -BeFalse
            }

            It 'leaves old bytes intact on a failed atomic replacement and removes temporary files' {
                $fixture = New-PublisherFixture
                $preview = (Invoke-Publisher $fixture).Receipt
                (Invoke-Publisher $fixture -Write -Confirmed -ExpectedDigest $preview.digest `
                        -ExpectedBytes "$($preview.utf8Bytes)").Exit | Should -Be 0
                $old = [IO.File]::ReadAllBytes($fixture.Index)
                $next = (Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z').Receipt
                $stream = [IO.FileStream]::new($fixture.Index, [IO.FileMode]::Open,
                    [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                try {
                    $attempt = Invoke-Publisher $fixture -Generation 2 -GeneratedAt '2026-12-16T08:00:01Z' `
                        -Write -Confirmed -ExpectedDigest $next.digest -ExpectedBytes "$($next.utf8Bytes)"
                    $attempt.Exit | Should -Be 2
                }
                finally { $stream.Dispose() }
                [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($fixture.Index), $old) | Should -BeTrue
                @(Get-ChildItem $fixture.Corpus -Force -File | Where-Object Name -Match '^\.index-').Count | Should -Be 0
            }
    }
