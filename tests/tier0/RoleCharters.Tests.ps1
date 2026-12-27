#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Consumed in BeforeAll.')]
param([Parameter(Mandatory)][string]$SourceRoot)

BeforeAll {
    Set-StrictMode -Version Latest
    $script:OriginalCopilotHome = $env:COPILOT_HOME
    $env:COPILOT_HOME = Join-Path $TestDrive 'empty-copilot-home'
    $null = [IO.Directory]::CreateDirectory($env:COPILOT_HOME)
    $script:Skill = Join-Path $SourceRoot 'squad-src' '.github' 'skills' 'squad'
    $script:Scripts = Join-Path $script:Skill 'scripts'
    Import-Module (Join-Path $script:Scripts 'SquadCoordinator.psm1') -Force
    $script:Manifest = Get-Content -LiteralPath (Join-Path $script:Skill 'references/role-charters.json') -Raw |
        ConvertFrom-Json -AsHashtable

    function Write-FixtureText {
        param([string]$Path, [string]$Text)
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $Path))
        [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
    }

    function New-LegacySquad {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $root = Join-Path $repo '.copilot-tracking/squad'
        $team = @(
            '# Squad Roster', '', '## Members', ''
            '| Role | Member Name | Agent Name (Primary) | Alternate Agents | Selection Cue | Invocation | Model Tier | Deliverable Root |'
            '|------|-------------|----------------------|------------------|---------------|------------|------------|------------------|'
            '| security | Theta | Security Planner | SSSC Planner, Skill Assessor, Finding Deep Verifier | supply-chain posture → SSSC Planner; single security-skill assessment → Skill Assessor; verify a finding → Finding Deep Verifier | runSubagent / task | default | — |'
            '| architect | Zeta | System Architecture Reviewer | ADR Creator | capture a decision record → ADR Creator | runSubagent / task | default | docs/architecture/ |'
            '| scribe | | Squad Scribe | — | — | runSubagent / task | fast | (squad state) |'
        ) -join "`n"
        $routing = @(
            '# Routing', ''
            '| Pattern / Keyword | Role(s) | Autonomy Tier | Parallel-Eligible |'
            '|-------------------|---------|---------------|-------------------|'
            '| threat model, security | security | confirm | yes |'
            '| architecture, ADR | architect | confirm | yes |'
        ) -join "`n"
        Write-FixtureText (Join-Path $root 'team.md') $team
        Write-FixtureText (Join-Path $root 'routing.md') $routing
        Write-FixtureText (Join-Path $root 'state.json') '{"schemaVersion":"1.4","turn":0,"mode":"interactive","activeRoles":[]}'
        Write-FixtureText (Join-Path $root 'decisions.md') "# Decisions`n"
        $repo
    }

    function Invoke-Plan {
        param([string]$Repo, [array]$Units, [switch]$Council)
        $path = Join-Path $Repo "plan-$([guid]::NewGuid().ToString('N')).json"
        $payload = @{ squadRoot = '.copilot-tracking/squad'; units = $Units }
        if ($Council) { $payload.council = $true }
        Write-FixtureText $path ($payload | ConvertTo-Json -Depth 10)
        $output = & pwsh -NoProfile -File (Join-Path $script:Scripts 'New-SquadDispatchPlan.ps1') -RepoRoot $Repo -InputPath $path 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Output = $output; Data = $(if ($LASTEXITCODE -eq 0) { $output | ConvertFrom-Json }) }
    }

    # A squad initialized by this version whose security row predates the upgrade.
    function New-RetiredSecuritySquad {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [IO.Directory]::CreateDirectory($repo)
        $choices = @{
            confirmed = $true; squadRoot = '.copilot-tracking/squad'; runId = 'fixture-run'; profile = 'custom'
            roles = @('researcher', 'lead', 'developer', 'tester', 'security', 'scribe'); naming = 'aliases'; notify = @{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = 'claude-sonnet-5.5'
        }
        Write-FixtureText (Join-Path $repo 'choices.json') ($choices | ConvertTo-Json -Depth 5)
        foreach ($step in @(
                @('Get-SquadInitContext.ps1', '-RepoRoot', $repo, '-ChoicesPath', (Join-Path $repo 'choices.json'), '-PayloadPath', (Join-Path $repo 'init.json')),
                @('Initialize-Squad.ps1', '-RepoRoot', $repo, '-PayloadPath', (Join-Path $repo 'init.json'), '-Direct'))) {
            $output = & pwsh -NoProfile -File (Join-Path $script:Scripts $step[0]) @($step | Select-Object -Skip 1) 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw $output }
        }
        $team = Join-Path $repo '.copilot-tracking/squad/team.md'
        Write-FixtureText $team ([IO.File]::ReadAllText($team) -replace '(?m)^\| security .*$', '| security | Theta | Security Planner | Skill Assessor | single security-skill assessment → Skill Assessor | runSubagent / task | default | docs/security/ |')
        $repo
    }

    function Invoke-SecurityHandoff {
        param([string]$Repo, [string]$Agent, [string]$Deliverable, [hashtable]$Extra = @{})
        Write-FixtureText (Join-Path $Repo $Deliverable) "# Review`n"
        $record = @{ agent = $Agent; request = 'Assess'; deliverable = $Deliverable; outcome = 'Reviewed.' } + $Extra
        $payload = @{
            runId = 'fixture-run'; historyRecords = @($record)
            decision = @{ title = 'Assessment'; rationale = 'Recorded.'; adrNoted = $false }
            stateAdvance = @{ activeRoles = @($Agent); sessionModel = 'claude-sonnet-5.5' }
        }
        $path = Join-Path $Repo "handoff-$([guid]::NewGuid().ToString('N')).json"
        Write-FixtureText $path ($payload | ConvertTo-Json -Depth 8)
        Push-Location $Repo
        try { $output = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Write-SquadHandoff.ps1') -SquadRoot (Join-Path $Repo '.copilot-tracking/squad') -PayloadPath $path 2>&1 | Out-String }
        finally { Pop-Location }
        [pscustomobject]@{ Code = $LASTEXITCODE; Output = $output }
    }
}

AfterAll { $env:COPILOT_HOME = $script:OriginalCopilotHome }

Describe 'Role charter manifest (skills-first roster)' {
    It 'maps every charter to a squad agent file that names each of its routes' {
        foreach ($name in $script:Manifest.charters.Keys) {
            $file = Join-Path $SourceRoot "squad-src/.github/agents/squad/$($name.ToLowerInvariant() -replace ' ', '-').agent.md"
            $file | Should -Exist
            $body = [IO.File]::ReadAllText($file)
            $body | Should -Match "(?m)^name: $([regex]::Escape($name))\s*$"
            $body | Should -Match '(?m)^user-invocable: false\s*$'
            foreach ($route in $script:Manifest.charters[$name].skillModes) {
                $body.Contains("``$route``") | Should -BeTrue -Because "$name must name the route '$route'"
            }
        }
    }

    It 'maps every retired name to a route its replacement charter runs' {
        $targets = @(
            foreach ($name in $script:Manifest.charters.Keys) {
                $charter = $script:Manifest.charters[$name]
                if ($charter.ContainsKey('legacy')) {
                    foreach ($old in $charter.legacy.Keys) { @{ Old = $old; Agent = $name; Mode = $charter.legacy[$old] } }
                }
            }
            foreach ($old in $script:Manifest.legacy.Keys) {
                $entry = $script:Manifest.legacy[$old]
                @{ Old = $old; Agent = $entry.agent; Mode = $entry.skillMode }
                if ($entry.ContainsKey('byRole')) {
                    foreach ($value in $entry.byRole.Values) { @{ Old = $old; Agent = $value.agent; Mode = $value.skillMode } }
                }
            }
        )
        foreach ($target in $targets) {
            $script:Manifest.charters.ContainsKey($target.Agent) | Should -BeTrue -Because $target.Old
            $target.Mode | Should -BeIn @($script:Manifest.charters[$target.Agent].skillModes) -Because $target.Old
            $script:Manifest.charters.ContainsKey($target.Old) | Should -BeFalse -Because 'a retired name cannot be a current charter'
        }
    }

    It 'leaves a current roster row untouched and translates a retired one' {
        $current = @{ Role = 'lead'; 'Agent Name (Primary)' = 'Squad Lead'; 'Alternate Agents' = '—' }
        [object]::ReferenceEquals((ConvertTo-SquadCurrentRosterRow -Row $current), $current) | Should -BeTrue

        $legacy = @{ Role = 'security'; 'Agent Name (Primary)' = 'Security Planner'; 'Alternate Agents' = 'SSSC Planner, Skill Assessor, Finding Deep Verifier, Codebase Profiler' }
        $row = ConvertTo-SquadCurrentRosterRow -Row $legacy
        $row['Agent Name (Primary)'] | Should -BeExactly 'Squad Security'
        $row['Alternate Agents'] | Should -BeExactly 'Squad Supply Chain, Squad Fact Checker'
        $legacy['Agent Name (Primary)'] | Should -BeExactly 'Security Planner'

        $kept = ConvertTo-SquadCurrentRosterRow -Row $legacy -KeepRetired
        foreach ($name in 'Security Planner', 'SSSC Planner', 'Skill Assessor', 'Squad Fact Checker') {
            @($kept['Alternate Agents'] -split ', ') | Should -Contain $name
        }
        (Resolve-SquadAgentName -Name 'Codebase Profiler' -Role 'researcher').Name | Should -BeExactly 'Squad Researcher'
    }

    It 'chooses the route: explicit, retired request, Council, retired Primary, then default' {
        Resolve-SquadSkillMode -Agent 'Squad Security' -Role security -Explicit 'security mode=tm7' -RequestedAgent 'Skill Assessor' |
            Should -BeExactly 'security mode=tm7'
        Resolve-SquadSkillMode -Agent 'Squad Security' -Role security -RequestedAgent 'Skill Assessor' -Council -PrimaryAgent 'Security Planner' |
            Should -BeExactly 'security mode=review'
        Resolve-SquadSkillMode -Agent 'Squad Security' -Role security -Council -PrimaryAgent 'Security Planner' |
            Should -BeExactly 'security mode=review'
        Resolve-SquadSkillMode -Agent 'Squad Architect' -Role architect -PrimaryAgent 'ADR Creator' |
            Should -BeExactly 'architecture mode=adr'
        Resolve-SquadSkillMode -Agent 'Squad Architect' -Role architect -RequestedAgent 'Squad Architect' -PrimaryAgent 'Squad Architect' |
            Should -BeExactly 'architecture mode=review'
        Resolve-SquadSkillMode -Agent 'Squad Azure Diagnose' -Role azure-diagnose | Should -BeExactly ''
        { Resolve-SquadSkillMode -Agent 'Squad Lead' -Explicit 'rpi phase=research' } | Should -Throw '*not a skill route*'
        { Resolve-SquadSkillMode -Agent 'Squad Cost Manager' -Explicit 'rpi phase=plan' } | Should -Throw '*runs no skill route*'
    }
}

Describe 'Dispatching a roster written before the skills-first charters' {
    It 'plans retired names onto the replacement charter with the route they implied' {
        $repo = New-LegacySquad
        $result = Invoke-Plan $repo @(
            @{ id = 'assess'; role = 'security'; agent = 'Skill Assessor'; selectionCue = 'single security-skill assessment' }
            @{ id = 'design'; role = 'architect' }
        )
        $result.Code | Should -Be 0 -Because $result.Output
        $assess = @($result.Data.units | Where-Object id -eq 'assess')[0].endpoint
        $assess.agent | Should -BeExactly 'Squad Security'
        $assess.skillMode | Should -BeExactly 'security mode=review'
        $design = @($result.Data.units | Where-Object id -eq 'design')[0].endpoint
        $design.agent | Should -BeExactly 'Squad Architect'
        $design.skillMode | Should -BeExactly 'architecture mode=review'
    }

    It 'applies a retired alternate cue, an explicit route, and the Council route' {
        $repo = New-LegacySquad
        $adr = Invoke-Plan $repo @(@{ id = 'adr'; role = 'architect'; agent = 'ADR Creator'; selectionCue = 'decision record' })
        $adr.Code | Should -Be 0 -Because $adr.Output
        $adr.Data.units[0].endpoint.skillMode | Should -BeExactly 'architecture mode=adr'

        $explicit = Invoke-Plan $repo @(@{ id = 'c4'; role = 'architect'; skillMode = 'architecture mode=c4' })
        $explicit.Code | Should -Be 0 -Because $explicit.Output
        $explicit.Data.units[0].endpoint.skillMode | Should -BeExactly 'architecture mode=c4'

        $council = Invoke-Plan $repo @(@{ id = 'seat'; role = 'security' }) -Council
        $council.Code | Should -Be 0 -Because $council.Output
        $council.Data.units[0].endpoint.skillMode | Should -BeExactly 'security mode=review'

        $invalid = Invoke-Plan $repo @(@{ id = 'bad'; role = 'architect'; skillMode = 'security mode=review' })
        $invalid.Code | Should -Be 1
        $invalid.Output | Should -Match 'is not a skill route'
    }

    It 'records a charter dispatch and its Skill-Mode against a legacy roster' {
        $repo = New-RetiredSecuritySquad
        $written = Invoke-SecurityHandoff $repo 'Squad Security' 'docs/security/review.md' @{ skillMode = 'security mode=review'; selectionCue = 'single security-skill assessment' }
        $written.Code | Should -Be 0 -Because $written.Output
        $history = [IO.File]::ReadAllText((Join-Path $repo '.copilot-tracking/squad/history/Squad Security.md'))
        $history | Should -Match '(?m)^\* Skill-Mode: security mode=review$'
        $history | Should -Match '(?m)^\* Selection Cue: single security-skill assessment$'
    }

    It 'SDOC-07 still attributes history under retired names after Doctor rewrites the roster' {
        $repo = New-RetiredSecuritySquad
        $root = Join-Path $repo '.copilot-tracking/squad'
        # The pre-upgrade install still had the upstream agent; the upgrade removes it.
        $upstream = Join-Path $repo '.github/agents/security-planner.agent.md'
        Write-FixtureText $upstream "---`nname: Security Planner`nuser-invocable: false`n---`n`nFixture.`n"
        $before = Invoke-SecurityHandoff $repo 'Security Planner' 'docs/security/before.md'
        $before.Code | Should -Be 0 -Because $before.Output
        Remove-Item -LiteralPath $upstream

        $doctor = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Invoke-SquadDoctor.ps1') -RepoRoot $repo -Repair legacy-roster -Confirmed 2>&1 | Out-String
        [IO.File]::ReadAllText((Join-Path $root 'team.md')) | Should -Not -Match '\| Security Planner \|' -Because $doctor
        $ledger = & pwsh -NoProfile -File (Join-Path $script:Scripts 'Measure-SquadLedger.ps1') -SquadRoot $root -Check 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $ledger

        $after = Invoke-SecurityHandoff $repo 'Squad Security' 'docs/security/after.md' @{ skillMode = 'security mode=review' }
        $after.Code | Should -Be 0 -Because $after.Output
        @(Select-String -LiteralPath (Join-Path $root 'consumption.md') -Pattern '^\| security \| Theta \|').Count |
            Should -BeGreaterOrEqual 2 -Because 'both the retired and the current name belong to the security role'
    }
}
