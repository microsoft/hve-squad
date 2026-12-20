#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# P03-T04 offline lifecycle seams. Detailed writer, discovery, guard, resolver
# and promotion negatives remain in their individually enrolled focused suites.
param([Parameter(Mandatory)][string]$SourceRoot)

BeforeAll {
    $script:LearningHostEnvironment = @{}
    foreach ($name in @('GITHUB_ACTIONS', 'COPILOT_CLOUD_AGENT', 'SQUAD_WATCH_RUN_ID')) {
        $script:LearningHostEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
    $script:Scripts = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts'
    $script:Seed = Join-Path $SourceRoot 'tests/fixtures/scribe-benchmark/seed'
    $script:Utf8 = [Text.UTF8Encoding]::new($false)
    Import-Module (Join-Path $script:Scripts 'SquadLearningCandidates.psm1') -Force

    function New-WorkflowRoot {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory((Join-Path $repo '.copilot-tracking'))
        Copy-Item -LiteralPath $script:Seed -Destination $squad -Recurse
        [void][IO.Directory]::CreateDirectory((Join-Path $squad 'learnings/entries'))
        [void][IO.Directory]::CreateDirectory((Join-Path $repo 'memories/repo'))
        $memory = Join-Path $repo 'memories/repo/squad-notes.md'
        [IO.File]::WriteAllText($memory, 'Synthetic local memory is not evidence.', $script:Utf8)
        [pscustomobject]@{ Repo = $repo; Squad = $squad; Memory = $memory }
    }

    function Invoke-EntryCli {
        param([Parameter(Mandatory)][string[]]$Arguments)
        $info = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
        foreach ($argument in $Arguments) { $info.ArgumentList.Add($argument) }
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.UseShellExecute = $false
        $process = [Diagnostics.Process]::Start($info)
        try {
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            $process.WaitForExit()
            [pscustomobject]@{ ExitCode = $process.ExitCode; Stdout = $stdout.Result; Stderr = $stderr.Result }
        }
        finally { $process.Dispose() }
    }

    function New-VerdictPayload {
        param([string]$Repo, [string]$Topic)
        $payload = [ordered]@{
            kind = 'council'; timestamp = '2026-12-16T10:00:00Z'; topicId = $Topic
            topic = 'Verify offline gate'; proposalRef = 'plan'
            membersDispatched = @('security'); membersNotProposed = @()
            findings = @([ordered]@{
                    role = 'security'; verdict = 'Conditional'; risk = 'Medium'; blockingIssues = @()
                    conditions = @('validate the allowlist'); suggestedFollowUps = @()
                })
            learningExtensionVersion = '1.0'; learningOriginMode = 'interactive'
        }
        $path = Join-Path $Repo 'verdict.json'
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $payload -Depth 10), $script:Utf8)
        $path
    }

    function New-LocalPayload {
        param([string]$Repo)
        $path = Join-Path $Repo 'entry.json'
        $payload = [ordered]@{
            schemaVersion = '1.0'; slug = 'offline-gate'; scope = 'local'; profiles = @('*')
            packs = @('*'); roles = @('coordinator')
            trigger = 'A gated task needs an access check'
            rule = 'Verify the access gate before advancing the task.'
            source_context = 'Human-reviewed general correction'
            date_added = '2026-12-16'; last_verified = '2026-12-16'; supersedes = @()
        }
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $payload -Depth 6 -Compress), $script:Utf8)
        $path
    }
}

AfterAll {
    foreach ($name in $script:LearningHostEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:LearningHostEnvironment[$name], 'Process')
    }
}

Describe 'P03-T04 automatic, local-only workflow' {
    It 'AC-016 runs a clean copied-skill local turn and selects approved learning without a setting, account or service' {
        $fixture = New-WorkflowRoot
        $skill = Join-Path $fixture.Repo '.agents/skills/squad'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $skill))
        Copy-Item -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/squad') -Destination $skill -Recurse
        $agents = Join-Path $fixture.Repo '.github/agents'
        [void][IO.Directory]::CreateDirectory($agents)
        Copy-Item -Path (Join-Path $SourceRoot 'squad-src/.github/agents/squad/*.agent.md') -Destination $agents
        foreach ($absent in @('learning-settings.json', 'connections.json', 'learning-candidates.json')) {
            Test-Path -LiteralPath (Join-Path $fixture.Squad $absent) | Should -BeFalse
        }
        [IO.File]::AppendAllText((Join-Path $fixture.Squad 'decisions.md'), "`n* Provenance: default`n", $script:Utf8)
        $payload = New-VerdictPayload -Repo $fixture.Repo -Topic 'fresh-offline-turn'
        $receipt = & pwsh -NoProfile -File (Join-Path $skill 'scripts/Write-SquadVerdict.ps1') `
            -SquadRoot $fixture.Squad -PayloadPath $payload -Quiet | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $receipt.learningStage.status | Should -BeExactly 'staged'
        (Read-SquadLearningCandidateState -SquadRoot $fixture.Squad).candidates.Count | Should -Be 1
        $entry = Join-Path $fixture.Squad 'learnings/entries/approved-local.md'
        $approved = [IO.File]::ReadAllText(
            (Join-Path $SourceRoot 'tests/fixtures/squad-learning/entries/entry-local.md'), $script:Utf8)
        $approved = $approved.Replace('profiles: [default]', 'profiles: ["*"]').Replace('roles: [tester]', 'roles: [coordinator]')
        [IO.File]::WriteAllText($entry, $approved, $script:Utf8)
        $publisher = Join-Path $skill 'scripts/New-SquadLearningIndex.ps1'
        $args = @('-NoProfile', '-File', $publisher, '-CorpusRoot', (Join-Path $fixture.Squad 'learnings'),
            '-SourceId', ('c' * 32), '-SourceKind', 'workspace', '-Scope', 'local',
            '-Generation', '1', '-GeneratedAt', '2026-12-16T08:00:00Z')
        $preview = & pwsh @args | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $published = & pwsh @args -Write -Confirmed -ExpectedDigest $preview.digest -ExpectedBytes "$($preview.utf8Bytes)" |
            ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $published.status | Should -BeExactly 'written-local'
        $brief = & pwsh -NoProfile -File (Join-Path $skill 'scripts/Get-SquadDispatchBrief.ps1') `
            -RepoRoot $fixture.Repo -SquadRoot $fixture.Squad -AsJson | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $brief.iqQueryHint.iqEnabled | Should -BeFalse
        $brief.iqQueryHint.admittedScope | Should -BeExactly 'none'
        @($brief.learnings.selected | ForEach-Object id) | Should -Contain 'LL-fedcba9876543210fedcba9876543210'
        $brief.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
        Test-Path -LiteralPath (Join-Path $fixture.Squad 'learning-settings.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fixture.Squad 'connections.json') | Should -BeFalse
    }

    It 'stages from a verdict without a manual command then previews without approval or memory mutation' {
        $fixture = New-WorkflowRoot
        $memoryHash = (Get-FileHash -LiteralPath $fixture.Memory).Hash
        $payload = New-VerdictPayload -Repo $fixture.Repo -Topic 'automatic'
        $raw = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Write-SquadVerdict.ps1') `
            -SquadRoot $fixture.Squad -PayloadPath $payload -Quiet
        $LASTEXITCODE | Should -Be 0
        $receipt = $raw | ConvertFrom-Json
        $receipt.learningStage.status | Should -BeExactly 'staged'
        $receipt.pendingCandidates.Count | Should -Be 1
        $candidate = (Read-SquadLearningCandidateState -SquadRoot $fixture.Squad).candidates[0]
        $candidate.preview | Should -Not -Match 'https?://|person@'
        $candidate.status | Should -BeExactly 'staged'
        $stateFile = Join-Path $fixture.Squad 'learning-candidates.json'
        $before = (Get-FileHash -LiteralPath $stateFile).Hash

        $arguments = @('-NoProfile', '-File', (Join-Path $script:Scripts 'New-SquadLearningEntry.ps1'),
            '-CandidateId', $candidate.id, '-SquadRoot', $fixture.Squad,
            '-Slug', 'offline-gate', '-SourceContext', 'Human-reviewed general correction',
            '-Profiles', '*', '-Packs', '*', '-Roles', 'coordinator',
            '-DateAdded', '2026-12-16', '-LastVerified', '2026-12-16',
            '-Scope', 'local', '-DestinationRoot', $fixture.Squad)
        $previewResult = Invoke-EntryCli -Arguments $arguments
        $previewResult.ExitCode | Should -Be 0 -Because $previewResult.Stderr
        $preview = $previewResult.Stdout | ConvertFrom-Json
        $preview.status | Should -BeExactly 'preview'
        $preview.remoteApproved | Should -BeFalse
        $preview.entryContent | Should -Match ([regex]::Escape($candidate.rule))
        $stopResult = Invoke-EntryCli -Arguments ($arguments + @('-Stop'))
        $stopResult.ExitCode | Should -Be 2
        $stop = $stopResult.Stdout | ConvertFrom-Json
        $stop.reasonCode | Should -BeExactly 'stopped'
        $deniedResult = Invoke-EntryCli -Arguments ($arguments + @(
                '-Write', '-ExpectedDigest', $preview.digest, '-ExpectedBytes', "$($preview.utf8Bytes)"
            ))
        $deniedResult.ExitCode | Should -Be 2
        $denied = $deniedResult.Stdout | ConvertFrom-Json
        $denied.reasonCode | Should -BeExactly 'entry-confirmation'
        Test-Path -LiteralPath (Join-Path $fixture.Squad $preview.entryPath) | Should -BeFalse
        (Get-FileHash -LiteralPath $stateFile).Hash | Should -BeExactly $before
        (Get-FileHash -LiteralPath $fixture.Memory).Hash | Should -BeExactly $memoryHash
        # A preview and a no-action turn cannot add an approved rule or an index.
        Test-Path -LiteralPath (Join-Path $fixture.Squad 'learnings/index.json') | Should -BeFalse
    }

    It 'serializes two exact local confirmations without a partial entry or candidate rewrite' {
        $fixture = New-WorkflowRoot
        $payload = New-LocalPayload -Repo $fixture.Repo
        $generator = Join-Path $script:Scripts 'New-SquadLearningEntry.ps1'
        $preview = & pwsh -NoProfile -File $generator -PayloadPath $payload `
            -DestinationRoot $fixture.Squad | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $processes = @(
            for ($n = 0; $n -lt 2; $n++) {
                $info = [Diagnostics.ProcessStartInfo]::new('pwsh')
                foreach ($arg in @('-NoProfile', '-File', $generator, '-PayloadPath', $payload,
                        '-DestinationRoot', $fixture.Squad, '-Write', '-Confirmed',
                        '-ExpectedDigest', $preview.digest, '-ExpectedBytes', "$($preview.utf8Bytes)")) {
                    [void]$info.ArgumentList.Add($arg)
                }
                $info.UseShellExecute = $false
                $info.RedirectStandardOutput = $true
                $info.RedirectStandardError = $true
                $process = [Diagnostics.Process]::Start($info)
                $process
            }
        )
        try {
            foreach ($process in $processes) {
                $process.WaitForExit(30000) | Should -BeTrue
            }
            @($processes | ForEach-Object ExitCode | Sort-Object) | Should -Be @(0, 2)
            $receipts = @($processes | ForEach-Object { $_.StandardOutput.ReadToEnd() | ConvertFrom-Json })
            @($receipts | ForEach-Object status) | Should -Contain 'written-local'
            @($receipts | Where-Object { $_.PSObject.Properties['reasonCode'] } |
                    ForEach-Object reasonCode) | Should -Contain 'entry-collision'
            foreach ($process in $processes) { $process.StandardError.ReadToEnd() | Should -BeNullOrEmpty }
            $entry = Join-Path $fixture.Squad $preview.entryPath
            [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($entry),
                $script:Utf8.GetBytes($preview.entryContent)) | Should -BeTrue
            @(Get-ChildItem (Join-Path $fixture.Squad 'learnings/entries') -File).Count | Should -Be 1
            # Confirmation is not independent cold-index review or approval.
            Test-Path -LiteralPath (Join-Path $fixture.Squad 'learnings/index.json') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $fixture.Squad 'learning-candidates.json') | Should -BeFalse
        }
        finally {
            foreach ($process in $processes) {
                if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
                $process.Dispose()
            }
        }
    }
}
