#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Read inside BeforeAll, which PSScriptAnalyzer treats as an unrelated scope.')]
param(
    [Parameter(Mandatory)]
    [string]$SourceRoot
)

BeforeAll {
    $script:PreviousTerm = [Environment]::GetEnvironmentVariable('TERM', 'Process')
    [Environment]::SetEnvironmentVariable('TERM', 'dumb', 'Process')
    $script:SourceRootResolved = $SourceRoot
    Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
    $script:BuildScript = Join-Path $SourceRoot 'scripts/Build-SquadPlugin.ps1'
    $script:HostContractScript = Join-Path $SourceRoot 'scripts/Test-SquadPluginHostContract.ps1'
    $script:IqTemplatePath = Join-Path $SourceRoot 'scripts/plugin-config/squad-iq.mcp.json'
    $script:VersionGateScript = Join-Path $SourceRoot 'scripts/Assert-SquadPluginVersion.ps1'
    $script:PackRosterBody = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/instructions/squad/squad-roster.instructions.md') -Raw
    $script:ProgressSourcePath = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/operating-procedure.md'
    $script:OutputRoot = Join-Path $TestDrive 'plugin-output'
    $script:HveCoreRoot = Join-Path $TestDrive 'hve-core'
    $script:HookScriptNames = @(
        'autonomous-escalation-check'
        'dispatch-guards'
        'impactful-action-gate'
        'notification-audit'
        'prompt-injection-note'
        'session-start-check'
        'state-write-guard'
    )

    $hveAgent = Join-Path $script:HveCoreRoot '.github/plugins/sdlc-security/agents/security/security-planner.agent.md'
    $hveRule = Join-Path $script:HveCoreRoot '.github/plugins/sdlc-security/instructions/security/identity.instructions.md'
    $hveSkill = Join-Path $script:HveCoreRoot '.github/plugins/sdlc-security/skills/security/secure-by-design/SKILL.md'
    $hveExtension = Join-Path $script:HveCoreRoot '.github/plugins/base/extensions/hve-core/extension.json'
    foreach ($path in @($hveAgent, $hveRule, $hveSkill, $hveExtension)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
    }
    Set-Content -LiteralPath $hveAgent -Value "---`nname: Security Planner`nmodel: claude-sonnet-5.5`n---`n# Security Planner`n" -Encoding utf8NoBOM
    Set-Content -LiteralPath $hveRule -Value "---`ndescription: Fixture rule`napplyTo: '**'`n---`n# Security rule`n" -Encoding utf8NoBOM
    Set-Content -LiteralPath $hveSkill -Value "---`nname: secure-by-design`ndescription: Fixture skill`n---`n# Secure by design`n" -Encoding utf8NoBOM
    Set-Content -LiteralPath $hveExtension -Value '{"name":"hve-core-fixture"}' -Encoding utf8NoBOM
    Set-Content -LiteralPath (Join-Path $script:HveCoreRoot 'LICENSE') -Value 'MIT fixture' -Encoding utf8NoBOM
    Set-Content -LiteralPath (Join-Path $script:HveCoreRoot 'NOTICE') -Value 'Upstream notice fixture' -Encoding utf8NoBOM
    Set-Content -LiteralPath (Join-Path $script:HveCoreRoot 'THIRD-PARTY-NOTICES') -Value 'Upstream third-party fixture' -Encoding utf8NoBOM
    $hveManifest = [ordered]@{
        name = 'hve-core'; version = '0.0.0-test'
        agents = @('.github/plugins/sdlc-security/agents/security/security-planner.agent.md')
        commands = @()
        rules = @('.github/plugins/sdlc-security/instructions/security/identity.instructions.md')
        skills = @('.github/plugins/sdlc-security/skills/security/secure-by-design')
        extensions = @('.github/plugins/base/extensions/hve-core')
    }
    Set-Content -LiteralPath (Join-Path $script:HveCoreRoot 'plugin.json') `
        -Value (($hveManifest | ConvertTo-Json -Depth 6) + "`n") -Encoding utf8NoBOM

    function New-HveCoreGitFixture {
        param([Parameter(Mandatory)][string]$Name)
        $gitRoot = Join-Path $TestDrive $Name
        Copy-Item -LiteralPath $script:HveCoreRoot -Destination $gitRoot -Recurse
        & git -C $gitRoot init --quiet
        & git -C $gitRoot add -- .
        & git -C $gitRoot -c user.name=Fixture -c user.email=fixture@example.invalid commit --quiet -m fixture
        [pscustomobject]@{
            Root   = $gitRoot
            Commit = (& git -C $gitRoot rev-parse HEAD).Trim()
        }
    }

    function Invoke-PluginHookEntry {
        param(
            [Parameter(Mandatory)]$Entry,
            [Parameter(Mandatory)][string]$InputText
        )
        if ($IsWindows) {
            $command = [regex]::Match(
                $Entry.powershell,
                '^(?<exe>powershell\.exe|pwsh) -NoProfile -ExecutionPolicy Bypass -File "(?<path>[^"]+)"$'
            )
            if (-not $command.Success) { throw "Unexpected PowerShell hook command: $($Entry.powershell)" }
            $executable = $command.Groups['exe'].Value
            $scriptPath = $command.Groups['path'].Value
            return $InputText |
                & $executable -NoProfile -ExecutionPolicy Bypass -File $scriptPath |
                Out-String
        }
        return $InputText | & bash -c $Entry.bash | Out-String
    }

    $pwsh = (Get-Process -Id $PID).Path
    $script:BuildOutput = @(
        & $pwsh -NoProfile -File $script:BuildScript `
            -SourceRoot $SourceRoot `
            -OutputRoot $script:OutputRoot `
            -HveCoreRoot $script:HveCoreRoot `
            -AllowUnverifiedHveCoreSource 2>&1
    )
    $script:BuildExitCode = $LASTEXITCODE

    $script:RootManifestPath = Join-Path $script:OutputRoot 'plugin.json'
    $script:NestedManifestPath = Join-Path $script:OutputRoot '.github/plugin/plugin.json'
    $script:MarketplaceManifestPath = Join-Path $script:OutputRoot '.github/plugin/marketplace.json'
    $script:HveCoreSourcePath = Join-Path $script:OutputRoot '.github/plugin/hve-core-source.json'
    $script:HookManifestPath = Join-Path $script:OutputRoot 'hooks.json'
    . $script:BuildScript
    . (Join-Path $script:SourceRootResolved 'scripts/Update-ApmDependencies.ps1')
    . (Join-Path $script:SourceRootResolved 'scripts/Get-HveCoreCastDelta.ps1')

    function Get-PlainPluginOutput {
        param($Lines)
        (($Lines -join "`n") -replace '\x1B\[[0-9;]*m', '' -replace '\s*\|\s*', ' ' `
            -replace '\s+', ' ').Trim()
    }
}

AfterAll {
    [Environment]::SetEnvironmentVariable('TERM', $script:PreviousTerm, 'Process')
}

Describe 'PKG-14 Plugin host discovery and hook commands' -Tag 'Unit' {
    It 'copies the P09 canonical schemas, inert profiles, templates and setup entry byte-for-byte' {
        $skill = Join-Path $script:OutputRoot 'skills/squad'
        foreach ($name in @('artifact-registry.v2', 'learning-settings.v2', 'artifact-envelope.v1',
                'artifact-operation.v1', 'learning-review.v1', 'artifact-adapter-profiles.v1')) {
            $relative = "contracts/$name.schema.json"
            $source = Join-Path $script:SourceRootResolved "squad-src/.github/skills/squad/$relative"
            $copy = Join-Path $skill $relative
            Test-Path -LiteralPath $copy -PathType Leaf | Should -BeTrue
            (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash |
                Should -BeExactly (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
        }
        foreach ($relative in @('contracts/artifact-adapter-profiles.v1.json',
                'scripts/Set-SquadArtifactConnection.ps1',
                'scripts/SquadLearningReview.psm1',
                'scripts/Invoke-SquadLearningReview.ps1',
                'scripts/Update-SquadProjectLearningIndex.ps1',
                'scripts/Get-SquadExportPlan.ps1',
                'scripts/Export-SquadBundle.ps1',
                'scripts/Get-SquadImportPlan.ps1',
                'scripts/Import-SquadBundle.ps1',
                'scripts/SquadWatch.psm1',
                'templates/artifact-connections/README.md',
                'templates/artifact-connections/setup-request.example.json',
                'templates/artifact-connections/profile-targets.example.json')) {
            $source = Join-Path $script:SourceRootResolved "squad-src/.github/skills/squad/$relative"
            $copy = Join-Path $skill $relative
            Test-Path -LiteralPath $copy -PathType Leaf | Should -BeTrue
            (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash |
                Should -BeExactly (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
        }
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $contract = & pwsh -NoProfile -File $script:HostContractScript `
                -PluginRoot $script:OutputRoot -HostName $hostName 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $contract
        }
    }
    It 'builds the plugin distribution successfully' {
        $script:BuildExitCode | Should -Be 0 -Because ($script:BuildOutput -join "`n")
    }

    It 'ships the immutable legacy provenance marker with exactly its pinned table and source identity' {
        $skill = Join-Path $script:OutputRoot 'skills/squad'
        $markerPath = Join-Path $skill 'learnings/provenance.json'
        $indexPath = Join-Path $skill 'learnings/index.json'
        $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
        $index = Get-Content -LiteralPath $indexPath -Raw | ConvertFrom-Json
        $marker.schemaVersion | Should -BeExactly '1.0'
        @($marker.PSObject.Properties.Name | Sort-Object) | Should -Be @(
            @('schemaVersion', 'kind', 'sourceId', 'scope', 'relativePath', 'fileDigest',
                'corpusGenerationDigest', 'suppressedIds', 'legacy') | Sort-Object)
        $marker.kind | Should -BeExactly 'legacy-shared'
        $marker.scope | Should -BeExactly 'upstream'
        $marker.relativePath | Should -BeExactly 'index.json'
        @($marker.legacy.PSObject.Properties.Name | Sort-Object) | Should -Be @('digest', 'relativePath')
        $marker.legacy.relativePath | Should -BeExactly 'shared-learnings.md'
        $marker.sourceId | Should -BeExactly $index.sources[0].sourceId
        $marker.legacy.digest | Should -BeExactly $index.sources[0].generationDigest
        $marker.corpusGenerationDigest | Should -BeExactly $index.corpusGenerationDigest
        @($marker.suppressedIds) | Should -Be @($index.tombstones |
            Where-Object { $_.sourceId -eq $marker.sourceId -and $_.id -match '^SL-[0-9]{3,}$' } |
            ForEach-Object { $_.id } | Sort-Object -Unique -CaseSensitive)
        $marker.fileDigest | Should -BeExactly (
            'sha256:' + (Get-FileHash -LiteralPath $indexPath -Algorithm SHA256).Hash.ToLowerInvariant())
        $marker.legacy.digest | Should -BeExactly (
            'sha256:' + (Get-FileHash -LiteralPath (Join-Path $skill 'learnings/shared-learnings.md') -Algorithm SHA256).Hash.ToLowerInvariant())
        (Get-FileHash -LiteralPath $markerPath -Algorithm SHA256).Hash |
            Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/learnings/provenance.json') -Algorithm SHA256).Hash
    }

    It 'refuses a conflicting packaged marker before publishing files' {
        $source = Join-Path $TestDrive 'provenance-conflict-source'
        $skill = Join-Path $source 'squad-src/.github/skills/squad'
        $null = New-Item -ItemType Directory -Path (Join-Path $skill 'learnings') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $skill 'scripts') -Force
        Copy-Item (Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/scripts/SquadLearnings.psm1') `
            (Join-Path $skill 'scripts/SquadLearnings.psm1') -Force -ErrorAction Stop
        foreach ($file in @('index.json', 'provenance.json', 'shared-learnings.md')) {
            Copy-Item (Join-Path $script:SourceRootResolved "squad-src/.github/skills/squad/learnings/$file") `
                (Join-Path $skill "learnings/$file")
        }
        $markerPath = Join-Path $skill 'learnings/provenance.json'
        $marker = [IO.File]::ReadAllText($markerPath)
        [IO.File]::WriteAllText($markerPath, $marker.Replace('"suppressedIds": []',
                '"suppressedIds": ["SL-001"]'))
        $descriptor = [pscustomobject]@{ Mode = 'Source'; SourceRoot = $source; Ref = $null }
        { Assert-ShippedLearningPackage -Source $descriptor -RepoRoot $source } |
            Should -Throw '*Conflicting shipped learning package provenance*'
        Copy-Item (Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/learnings/provenance.json') `
            $markerPath -Force
        $indexPath = Join-Path $skill 'learnings/index.json'
        $index = [IO.File]::ReadAllText($indexPath) | ConvertFrom-Json -AsHashtable
        $index.entries[0].roles = @('*')
        [IO.File]::WriteAllText($indexPath, (ConvertTo-Json $index -Depth 15))
        { Assert-ShippedLearningPackage -Source $descriptor -RepoRoot $source } |
            Should -Throw '*Conflicting shipped learning package provenance*'
        Copy-Item (Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/learnings/index.json') `
            $indexPath -Force
        $marker = [IO.File]::ReadAllText($markerPath)
        [IO.File]::WriteAllText($markerPath, $marker.Replace(
                '"relativePath": "shared-learnings.md"', '"relativePath": "shared-learnings.md", "extra": true'))
        { Assert-ShippedLearningPackage -Source $descriptor -RepoRoot $source } |
            Should -Throw '*Invalid shipped learning legacy keys*'
    }

    It 'ships one directly addressed Responsible Use contract for every first-party agent (RAI-01)' {
        $skill = [IO.File]::ReadAllText((Join-Path $script:OutputRoot 'skills/squad/SKILL.md'))
        $skill | Should -Match '\[Responsible Use\]\(references/responsible-use\.md\)'
        [IO.File]::ReadAllText((Join-Path $script:OutputRoot 'skills/squad/references/responsible-use.md')) |
            Should -Match 'No independent usage reporting'
        foreach ($agent in Get-ChildItem (Join-Path $script:OutputRoot 'agents/squad') -Filter '*.agent.md') {
            [IO.File]::ReadAllText($agent.FullName) |
                Should -Match 'Read installed `squad/references/responsible-use\.md` once\.'
        }
        @(Get-ChildItem (Join-Path $script:OutputRoot 'skills') -Filter 'responsible-use.md' -Recurse).Count |
            Should -Be 1
    }

    It 'guards every standalone invocation context without copying policy text (RAI-07)' {
        $invocations = @(Get-ChildItem (Join-Path $script:OutputRoot 'skills/squad/invocations') -Filter 'SKILL.md' -Recurse)
        $invocations.Count | Should -BeGreaterThan 0
        foreach ($invocation in $invocations) {
            $body = [IO.File]::ReadAllText($invocation.FullName)
            [regex]::Matches($body, 'Read installed `squad/references/responsible-use\.md` once\.').Count |
                Should -Be 1
            $body | Should -Not -Match 'No independent usage reporting'
        }
    }

    It 'keeps Squad Learn a private-first cold-skill alias and retains the user-only agent stub (LRN-08)' {
        $invocation = [IO.File]::ReadAllText(
            (Join-Path $script:OutputRoot 'skills/squad/invocations/squad-learn/SKILL.md'))
        $agent = [IO.File]::ReadAllText((Join-Path $script:OutputRoot 'agents/squad/squad-learn.agent.md'))
        $invocation | Should -Match 'squad-learning-review'
        $invocation | Should -Match 'Keep private'
        $invocation | Should -Match 'Ignore'
        $invocation | Should -Match 'Save to this project'
        $invocation | Should -Match 'Propose publicly to Global'
        $invocation | Should -Match 'display hints, not approvals'
        $invocation | Should -Match 'Never dispatch the Squad Learn compatibility agent for automatic closeout'
        $agent | Should -Match '(?m)^disable-model-invocation: true\r?$'
        $agent | Should -Match 'squad-learning-review'
        $agent | Should -Match 'Compatibility stub only'
        $agent | Should -Match 'do not dispatch it from'
        $publisher = Join-Path $script:OutputRoot 'skills/squad/scripts/New-SquadLearningIndex.ps1'
        Test-Path -LiteralPath $publisher | Should -BeTrue
        (Get-FileHash -LiteralPath $publisher -Algorithm SHA256).Hash |
            Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:SourceRootResolved `
                    'squad-src/.github/skills/squad/scripts/New-SquadLearningIndex.ps1') -Algorithm SHA256).Hash
    }

    It 'stages cold skills and canonical assets in plugin and pinned APM shapes without installation' {
        $apm = [IO.File]::ReadAllText((Join-Path $script:SourceRootResolved 'apm.yml'))
        $apm | Should -Match '(?m)^\s*mcp:\s*\[\]\s*$'
        $pin = [regex]::Match($apm, 'microsoft/hve-core/[^\s#]+#([0-9a-f]{40})').Groups[1].Value
        $pin | Should -BeExactly '35cda9b22393efe80333de26155ae32bba919536'
        $stage = Join-Path $TestDrive 'apm-staged-no-install'
        $sourceSkills = Join-Path $script:SourceRootResolved 'squad-src/.github/skills'
        $pluginSkills = Join-Path $script:OutputRoot 'skills'
        $required = @(
            'squad/contracts/artifact-registry.v2.schema.json',
            'squad/contracts/learning-settings.v2.schema.json',
            'squad/contracts/artifact-envelope.v1.schema.json',
            'squad/contracts/artifact-operation.v1.schema.json',
            'squad/contracts/learning-review.v1.schema.json',
            'squad/contracts/artifact-adapter-profiles.v1.schema.json',
            'squad/contracts/artifact-adapter-profiles.v1.json',
            'squad/scripts/Resolve-SquadConnectionBinding.ps1',
            'squad/scripts/Set-SquadArtifactConnection.ps1',
            'squad/scripts/SquadConnectionBinding.psm1',
            'squad/scripts/Invoke-SquadLearningReview.ps1',
            'squad/scripts/SquadLearningReview.psm1',
            'squad/scripts/Update-SquadProjectLearningIndex.ps1',
            'squad/scripts/SquadLearningRoute.psm1',
            'squad/scripts/Export-SquadLearningOutbox.ps1',
            'squad/scripts/Repair-SquadLearningStage.ps1',
            'squad/scripts/Write-SquadLearningAcceptance.ps1',
            'squad/scripts/SquadWatch.psm1'
        )
        foreach ($name in @('squad-learning-review', 'squad-artifact-connection-setup',
                'squad-learning-read-sources')) {
            $apm | Should -Match "microsoft/hve-squad/squad-src/\.github/skills/$name(?:\r?\n|$)"
            $required += "$name/SKILL.md"
            $manifest = Get-Content -LiteralPath $script:RootManifestPath -Raw | ConvertFrom-Json
            @($manifest.skills) | Should -Contain "skills/$name/"
        }
        foreach ($relative in $required) {
            $source = Join-Path $sourceSkills $relative
            $plugin = Join-Path $pluginSkills $relative
            $staged = Join-Path $stage ".agents/skills/$relative"
            [IO.Directory]::CreateDirectory((Split-Path -Parent $staged)) | Out-Null
            Copy-Item -LiteralPath $source -Destination $staged
            foreach ($target in @($plugin, $staged)) {
                Test-Path -LiteralPath $target -PathType Leaf | Should -BeTrue
                (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash |
                    Should -BeExactly (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
            }
        }
        $runtime = [IO.File]::ReadAllText((Join-Path $script:SourceRootResolved `
                'squad-src/.github/skills/squad/references/coordinator-runtime.md'))
        $policyForward = [regex]::Match($runtime,
            '(?m)^Forward brief `responsibleUsePath`/`sourceDataRule` verbatim to isolated workers;\r?\nread policy there\.').Value
        $policyForward | Should -Not -BeNullOrEmpty
        foreach ($alias in @('squad-learn', 'squad-connection-setup')) {
            $invocation = [IO.File]::ReadAllText((Join-Path $script:OutputRoot "skills/squad/invocations/$alias/SKILL.md"))
            $prompt = [IO.File]::ReadAllText((Join-Path $script:SourceRootResolved "squad-src/.github/prompts/squad/$alias.prompt.md"))
            $agent = [IO.File]::ReadAllText((Join-Path $script:OutputRoot "agents/squad/$alias.agent.md"))
            $invocation.Contains($policyForward) | Should -BeTrue -Because "$alias must forward the exact source policy pointer"
            [regex]::Matches($invocation, 'Read installed `squad/references/responsible-use\.md` once\.').Count |
                Should -Be 1
            foreach ($text in @($prompt, $agent, $invocation)) {
                $text | Should -Match $(if ($alias -eq 'squad-learn') { 'squad-learning-review' }
                    else { 'squad-artifact-connection-setup' })
            }
        }
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                    -PluginRoot $script:OutputRoot -SourceRoot $script:SourceRootResolved -HostName $hostName 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because ($out -join "`n")
        }
        @(Get-ChildItem -LiteralPath $script:OutputRoot -Recurse -Force -File |
            Where-Object { $_.Name -in @('.mcp.json', 'mcp.json', 'tools.v1.json') }) |
            Should -BeNullOrEmpty
        Test-Path (Join-Path $script:OutputRoot 'services/squad-iq') | Should -BeFalse
    }

    It 'rejects either compatibility alias when its worker policy handoff is removed' {
        $runtime = [IO.File]::ReadAllText((Join-Path $script:OutputRoot `
                'skills/squad/references/coordinator-runtime.md'))
        $policyForward = [regex]::Match($runtime,
            '(?m)^Forward brief `responsibleUsePath`/`sourceDataRule` verbatim to isolated workers;\r?\nread policy there\.').Value
        $policyForward | Should -Not -BeNullOrEmpty
        $brokenRoot = Join-Path $TestDrive 'broken-policy-alias'
        Copy-Item -LiteralPath $script:OutputRoot -Destination $brokenRoot -Recurse
        foreach ($alias in @('squad-learn', 'squad-connection-setup')) {
            $path = Join-Path $brokenRoot "skills/squad/invocations/$alias/SKILL.md"
            $original = [IO.File]::ReadAllText($path)
            [IO.File]::WriteAllText($path, $original.Replace($policyForward, ''),
                [Text.UTF8Encoding]::new($false))
            $output = @(& pwsh -NoProfile -File $script:HostContractScript `
                    -PluginRoot $brokenRoot -HostName cli 2>&1)
            $LASTEXITCODE | Should -Not -Be 0
            (Get-PlainPluginOutput -Lines $output) |
                Should -Match "alias '$alias' does not forward the Coordinator policy pointer"
            [IO.File]::WriteAllText($path, $original, [Text.UTF8Encoding]::new($false))
        }
    }

    It 'keeps normalized packaged Coordinator, floor, runtime and three cold skills within context caps' {
        $paths = [ordered]@{
            'agents/squad/squad-coordinator.agent.md' = 6144
            'agents/squad/squad-federation-coordinator.agent.md' = 6144
            'skills/squad/references/rules/squad-floor.md' = 6144
            # Raised deliberately from 8 KiB for the learning pointers; see HotFileBudget COORD-09.
            'skills/squad/references/coordinator-runtime.md' = 8704
            'skills/squad/references/coordinator-init.md' = 8704
            'skills/squad/references/federation-init.md' = 8192
        }
        $actual = @{}
        foreach ($path in $paths.Keys) {
            $actual[$path] = Get-SquadContractByteCount -Text ([IO.File]::ReadAllText(
                    (Join-Path $script:OutputRoot $path)))
            $actual[$path] | Should -BeLessOrEqual $paths[$path] -Because $path
        }
        ($actual['agents/squad/squad-coordinator.agent.md'] +
            $actual['skills/squad/references/rules/squad-floor.md'] +
            $actual['skills/squad/references/coordinator-runtime.md']) |
            Should -BeLessOrEqual 20480
        foreach ($name in @('squad-learning-review', 'squad-artifact-connection-setup',
                'squad-learning-read-sources')) {
            (Get-Item (Join-Path $script:OutputRoot "skills/$name/SKILL.md")).Length |
                Should -BeLessOrEqual 8192
        }
    }

    It 'preserves worker-local policy reads and gates after a pre-policy plugin upgrade (RAI-01, RAI-03)' {
        $upgrade = Join-Path $TestDrive 'plugin-upgrade'
        $oldAgent = Join-Path $upgrade 'agents/squad/squad-coordinator.agent.md'
        New-Item -ItemType Directory -Path (Split-Path -Parent $oldAgent) -Force | Out-Null
        Set-Content -LiteralPath $oldAgent -Value '# Pre-policy coordinator' -Encoding utf8NoBOM
        $build = & pwsh -NoProfile -File $script:BuildScript -SourceRoot $script:SourceRootResolved `
            -OutputRoot $upgrade -HveCoreRoot $script:HveCoreRoot -AllowUnverifiedHveCoreSource 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $build
        foreach ($installed in @($script:OutputRoot, $upgrade)) {
            $briefText = & pwsh -NoProfile -File (Join-Path $installed 'skills/squad/scripts/Get-SquadDispatchBrief.ps1') `
                -RepoRoot $installed -SquadRoot '.copilot-tracking/squad' -AsJson 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $briefText
            $brief = $briefText | ConvertFrom-Json
            $brief.responsibleUsePath | Should -BeExactly (Resolve-Path -LiteralPath (Join-Path $installed 'skills/squad/references/responsible-use.md')).Path
            $worker = Join-Path $TestDrive 'plugin-policy-worker.ps1'
            Set-Content -LiteralPath $worker -Encoding utf8NoBOM -Value @'
param([string]$PolicyPath)
$ErrorActionPreference = 'Stop'
$policy = [IO.File]::ReadAllText($PolicyPath)
if ($policy -notmatch 'Preserve human gates and Stop decisions') { throw 'Worker policy missing.' }
@{ pid = $PID; hash = (Get-FileHash -LiteralPath $PolicyPath -Algorithm SHA256).Hash } | ConvertTo-Json -Compress
'@
            $workerText = & pwsh -NoProfile -File $worker -PolicyPath $brief.responsibleUsePath 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $workerText
            $workerResult = $workerText | ConvertFrom-Json
            $workerResult.pid | Should -Not -Be $PID
            $workerResult.hash | Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $installed 'skills/squad/references/responsible-use.md') -Algorithm SHA256).Hash
            [IO.File]::ReadAllText((Join-Path $installed 'agents/squad/squad-coordinator.agent.md')) |
                Should -Match 'Read installed `squad/references/responsible-use\.md` once\.'
            $notifications = [IO.File]::ReadAllText((Join-Path $installed 'skills/squad/references/rules/squad-notifications.md'))
            $notifications | Should -Match 'The default is \*\*no\*\*'
            $notifications | Should -Match 'in-chat` / `enabled: false`'
            [IO.File]::ReadAllText((Join-Path $installed 'skills/squad/references/gates-and-modes.md')) | Should -Match 'approval'
        }
    }

    It 'ships the canonical root license and keeps upstream legal material separate and unchanged' {
        foreach ($legalFile in @('LICENSE.TXT', 'NOTICE')) {
            $expected = Get-Content -LiteralPath (Join-Path $script:SourceRootResolved $legalFile) -Raw
            $actual = Get-Content -LiteralPath (Join-Path $script:OutputRoot $legalFile) -Raw
            $actual | Should -BeExactly ($expected.TrimEnd() + "`n")
        }
        Test-Path -LiteralPath (Join-Path $script:OutputRoot 'LICENSE') | Should -BeFalse
        foreach ($legalFile in @('LICENSE', 'NOTICE', 'THIRD-PARTY-NOTICES')) {
            (Get-FileHash -LiteralPath (Join-Path $script:OutputRoot "third-party/hve-core/$legalFile")).Hash |
                Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:HveCoreRoot $legalFile)).Hash
        }
    }

    It 'keeps prompt budgets sensitive to everything except the exact leading legal notice' {
        $notice = "<!--`nCopyright (c) Microsoft Corporation.`nLicensed under the MIT license.`n-->`n"
        $frontmatter = "---`nname: Fixture`ndescription: Fixture prompt`n---`n"
        $body = "<!-- An ordinary comment still counts. -->`n# Fixture`n"
        foreach ($case in @(
                @{ Actual = $notice + $body; Expected = $body }
                @{ Actual = $frontmatter + $notice + $body; Expected = $frontmatter + $body }
                @{ Actual = $body + $notice; Expected = $body + $notice }
                @{ Actual = $notice.Replace('MIT license.', 'another license.') + $body; Expected = $notice.Replace('MIT license.', 'another license.') + $body }
            )) {
            Get-SquadContractByteCount -Text ($case.Actual -replace "`n", "`r`n") |
                Should -Be ([Text.Encoding]::UTF8.GetByteCount($case.Expected))
        }
    }

    It 'ships bundled-plugin discovery and both coordinator entry contracts' {
        Test-Path -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/scripts/SquadAgentDiscovery.ps1') | Should -BeTrue
        Get-Content -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/references/agent-discovery.md') -Raw |
            Should -Match 'bundles its pinned HVE Core cast in the same'
        foreach ($name in @('coordinator-runtime', 'federation-runtime')) {
            Get-Content -LiteralPath (Join-Path $script:OutputRoot "skills/squad/references/$name.md") -Raw |
                Should -Match 'agent-discovery.md'
        }
    }

    It 'ships the user-only Squad Coach and a supported manual-agent handoff' {
        $agentPath = Join-Path $script:OutputRoot 'agents/squad/squad-coach.agent.md'
        Test-Path -LiteralPath $agentPath -PathType Leaf | Should -BeTrue
        Get-Content -LiteralPath $agentPath -Raw | Should -Match 'tools: \["read", "search"\]'
        $skillPath = Join-Path $script:OutputRoot 'skills/squad/invocations/squad-coach/SKILL.md'
        Test-Path -LiteralPath $skillPath -PathType Leaf | Should -BeTrue
        $skill = Get-Content -LiteralPath $skillPath -Raw
        $skill | Should -Match 'select the `Squad Coach` agent manually'
        $skill | Should -Match 'Do not dispatch `Squad Coach`'
        $skill | Should -Match 'prefix-free, copy-ready message'
        $skill | Should -Not -Match '(?m)^\d+\. Dispatch|^Dispatch this request'
        Get-Content -LiteralPath $agentPath -Raw | Should -Match 'disable-model-invocation: true'
    }

    It 'ships the selectable and dispatchable Doctor with its scripted invocation (SDOC-01)' {
        $agent = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'agents/squad/squad-doctor.agent.md') -Raw
        $agent | Should -Match '(?m)^user-invocable: true\r?$'
        $agent | Should -Not -Match '(?m)^disable-model-invocation: true\r?$'
        $skill = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/invocations/squad-doctor/SKILL.md') -Raw
        $skill | Should -Match 'Dispatch to \*\*Squad Doctor\*\*'
        $skill | Should -Not -Match 'perform it directly'
        Test-Path -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/scripts/Invoke-SquadDoctor.ps1') | Should -BeTrue
        $source = [pscustomobject]@{ Mode = 'Source'; SourceRoot = (Join-Path $TestDrive 'no-doctor') }
        $skills = New-InvocationSkillContent -Source $source -RepoRoot $script:SourceRootResolved
        $skills.Contains('squad-doctor') | Should -BeFalse
    }

    It 'ships Squad Connection Setup with deterministic preview and apply scripts' {
        $agent = Get-Content -LiteralPath (
            Join-Path $script:OutputRoot 'agents/squad/squad-connection-setup.agent.md'
        ) -Raw
        $agent | Should -Match '(?m)^name: Squad Connection Setup\r?$'
        $agent | Should -Match '(?m)^user-invocable: true\r?$'
        $agent | Should -Match 'Set-SquadConnectionBinding\.ps1'
        $agent | Should -Match 'Resolve-SquadConnectionBinding\.ps1'
        $skill = Get-Content -LiteralPath (
            Join-Path $script:OutputRoot 'skills/squad/invocations/squad-connection-setup/SKILL.md'
        ) -Raw
        $skill | Should -Match 'Dispatch to \*\*Squad Connection Setup\*\*'
        $skill | Should -Match 'Opt-in Squad Connection Setup'
        $skill | Should -Match 'preview one validated external binding'
        $skill | Should -Match 'explicit confirmation'
        Test-Path -LiteralPath (
            Join-Path $script:OutputRoot 'skills/squad/scripts/Set-SquadConnectionBinding.ps1'
        ) | Should -BeTrue
        $plugin = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'plugin.json') -Raw | ConvertFrom-Json
        $plugin.description | Should -Match 'opt-in Squad Connection Setup'
        $plugin.description | Should -Match 'preview-before-confirm binding writes'
        $source = [pscustomobject]@{ Mode = 'Source'; SourceRoot = (Join-Path $TestDrive 'no-connection-setup') }
        $skills = New-InvocationSkillContent -Source $source -RepoRoot $script:SourceRootResolved
        $skills.Contains('squad-connection-setup') | Should -BeFalse
    }

    It 'ships both user-invocable builders with their invocation and deterministic runtime' {
        $expected = @(
            @{
                Slug = 'squad-connector-builder'
                Name = 'Squad Connector Builder'
            }
            @{
                Slug = 'squad-external-agent-builder'
                Name = 'Squad External Agent Builder'
            }
            @{
                Slug = 'squad-foundry-exporter'
                Name = 'Squad Foundry Exporter'
            }
        )
        foreach ($builder in $expected) {
            $agentPath = Join-Path $script:OutputRoot "agents/squad/$($builder.Slug).agent.md"
            Test-Path -LiteralPath $agentPath -PathType Leaf | Should -BeTrue
            Get-Content -LiteralPath $agentPath -Raw | Should -Match '(?m)^user-invocable:\s*true\s*$'
            $invocationPath = Join-Path $script:OutputRoot "skills/squad/invocations/$($builder.Slug)/SKILL.md"
            Test-Path -LiteralPath $invocationPath -PathType Leaf | Should -BeTrue
            Get-Content -LiteralPath $invocationPath -Raw |
                Should -Match "Dispatch this request to the ``$([regex]::Escape($builder.Name))`` agent"
        }
        foreach ($path in @(
                'skills/squad/scripts/New-SquadConnector.ps1',
                'skills/squad/scripts/New-SquadExternalEndpoint.ps1',
                'skills/squad/scripts/Export-SquadFoundryAgent.ps1',
                'skills/squad/scripts/Test-SquadConnectorManifest.ps1',
                'skills/squad/templates/builders/connector-runner.template.ps1',
                'skills/squad/templates/builders/foundry-connector-runner.template.ps1'
            )) {
            Test-Path -LiteralPath (Join-Path $script:OutputRoot $path) -PathType Leaf | Should -BeTrue
        }
    }

    It 'does not advertise the Coach when the selected source lacks its <Missing> artifact' -ForEach @(
        @{ Missing = 'agent'; Present = 'prompts/squad/squad-coach.prompt.md' }
        @{ Missing = 'prompt'; Present = 'agents/squad/squad-coach.agent.md' }
    ) {
        $selectedRoot = Join-Path $TestDrive "missing-$Missing"
        $presentPath = Join-Path $selectedRoot "squad-src/.github/$Present"
        New-Item -ItemType Directory -Path (Split-Path -Parent $presentPath) -Force | Out-Null
        Set-Content -LiteralPath $presentPath -Value 'selected artifact'
        $source = [pscustomobject]@{ Mode = 'Source'; SourceRoot = $selectedRoot }
        $skills = New-InvocationSkillContent -Source $source -RepoRoot $script:SourceRootResolved
        $skills.Contains('squad-coach') | Should -BeFalse
        $skills['squad-run'] | Should -Not -Match 'Squad Coach'
    }

    It 'omits the Coach in an older-ref dry run even when the working copy contains it' {
        $historicalRoot = Join-Path $TestDrive 'historical-source'
        New-Item -ItemType Directory -Path $historicalRoot -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:SourceRootResolved 'squad-src') -Destination $historicalRoot -Recurse
        Copy-Item -LiteralPath (Join-Path $script:SourceRootResolved 'apm.yml') -Destination $historicalRoot
        Copy-Item -LiteralPath (Join-Path $script:SourceRootResolved 'LICENSE.TXT') -Destination (Join-Path $historicalRoot 'LICENSE')
        Copy-Item -LiteralPath (Join-Path $script:SourceRootResolved 'NOTICE') -Destination $historicalRoot
        $coachPaths = @(
            'squad-src/.github/agents/squad/squad-coach.agent.md'
            'squad-src/.github/prompts/squad/squad-coach.prompt.md'
        )
        foreach ($path in $coachPaths) { Remove-Item -LiteralPath (Join-Path $historicalRoot $path) }
        & git -C $historicalRoot init --quiet
        if ($LASTEXITCODE -ne 0) { throw 'Cannot initialize historical-source fixture.' }
        # Preserve the already pinned index/provenance bytes in this local Git ref.
        & git -C $historicalRoot config core.autocrlf false
        & git -C $historicalRoot add -- apm.yml LICENSE NOTICE squad-src
        if ($LASTEXITCODE -ne 0) { throw 'Cannot stage historical-source fixture.' }
        & git -C $historicalRoot -c user.name=Fixture -c user.email=fixture@example.invalid commit --quiet -m 'Before Coach'
        if ($LASTEXITCODE -ne 0) { throw 'Cannot commit historical-source fixture.' }
        & git -C $historicalRoot tag fixture-before-coach
        if ($LASTEXITCODE -ne 0) { throw 'Cannot tag historical-source fixture.' }
        foreach ($path in $coachPaths) {
            Copy-Item -LiteralPath (Join-Path $script:SourceRootResolved $path) -Destination (Join-Path $historicalRoot $path)
        }
        $pwsh = (Get-Process -Id $PID).Path
        $output = @(& $pwsh -NoProfile -File $script:BuildScript -RepoRoot $historicalRoot `
            -Ref fixture-before-coach -OutputRoot (Join-Path $TestDrive 'historical-output') `
            -HveCoreRoot $script:HveCoreRoot -AllowUnverifiedHveCoreSource -DryRun 2>&1)
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        ($output -join "`n") | Should -Not -Match 'invocations[\\/]squad-coach[\\/]SKILL\.md'
        $source = [pscustomobject]@{ Mode = 'Ref'; Ref = 'fixture-before-coach' }
        $skills = New-InvocationSkillContent -Source $source -RepoRoot $historicalRoot
        $skills['squad-run'] | Should -Not -Match 'Squad Coach'
    }

    It 'emits byte-identical root and GitHub plugin manifests' {
        Test-Path -LiteralPath $script:RootManifestPath -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath $script:NestedManifestPath -PathType Leaf | Should -BeTrue
        Get-Content -LiteralPath $script:RootManifestPath -Raw |
            Should -BeExactly (Get-Content -LiteralPath $script:NestedManifestPath -Raw)
    }

    It 'ships the optional tenant scaffold script and its exact offline template' {
        $relative = @(
            'README.md', 'LICENSE.TXT', 'plugin.json',
            '.github/plugin/plugin.json', '.github/plugin/marketplace.json', 'apm.yml',
            'squad-src/.github/skills/squad-learnings-tenant/SKILL.md',
            'squad-src/.github/skills/squad-learnings-tenant/tenant-learnings.md',
            'squad-src/.github/skills/squad-learnings-tenant/learnings/entries/.gitkeep'
        )
        $packaged = Join-Path $script:OutputRoot 'skills/squad'
        $source = Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad'
        $initializer = 'scripts/Initialize-SquadLearningsRepo.ps1'
        Test-Path -LiteralPath (Join-Path $packaged $initializer) -PathType Leaf | Should -BeTrue
        foreach ($file in $relative) {
            $built = Join-Path $packaged "templates/tenant-squad-learnings/$file"
            $authored = Join-Path $source "templates/tenant-squad-learnings/$file"
            Test-Path -LiteralPath $built -PathType Leaf | Should -BeTrue
            (Get-FileHash -LiteralPath $built -Algorithm SHA256).Hash |
                Should -BeExactly (Get-FileHash -LiteralPath $authored -Algorithm SHA256).Hash
        }
        $destination = Join-Path $TestDrive 'tenant-from-built-plugin'
        [void][IO.Directory]::CreateDirectory($destination)
        $receiptText = & pwsh -NoProfile -File (Join-Path $packaged $initializer) -DestinationRoot $destination 2>&1 |
            Out-String
        $LASTEXITCODE | Should -Be 0 -Because $receiptText
        $receipt = $receiptText | ConvertFrom-Json
        @($receipt.created).Count | Should -Be $relative.Count
        Test-Path -LiteralPath (Join-Path $destination 'learning-settings.json') | Should -BeFalse
    }

    It 'publishes one self-contained plugin with the bundled HVE Core components' {
        $manifest = Get-Content -LiteralPath $script:RootManifestPath -Raw | ConvertFrom-Json
        $manifest.name | Should -BeExactly 'hve-squad'
        @($manifest.agents) | Should -Contain 'agents/squad/'
        @($manifest.agents) | Should -Contain '.github/plugins/sdlc-security/agents/security/security-planner.agent.md'
        @($manifest.rules) | Should -Contain '.github/plugins/sdlc-security/instructions/security/identity.instructions.md'
        @($manifest.skills) | Should -Contain '.github/plugins/sdlc-security/skills/security/secure-by-design'
        @($manifest.extensions) | Should -Contain '.github/plugins/base/extensions/hve-core'
        @($manifest.extensions) | Should -Contain 'skills/squad/extensions'
        Test-Path -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/extensions/hve-squad-studio/extension.mjs') -PathType Leaf | Should -BeTrue
        (Get-FileHash -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/extensions/hve-squad-studio/extension.mjs')).Hash |
            Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/extensions/hve-squad-studio/extension.mjs')).Hash
        Test-Path -LiteralPath (Join-Path $script:OutputRoot '.github/plugins/sdlc-security/agents/security/security-planner.agent.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:OutputRoot '.github/plugins/sdlc-security/skills/security/secure-by-design/SKILL.md') | Should -BeTrue
    }

    It 'discovers cast and APM components in focused HVE Core plugin roots' {
        @(Get-HveCoreCastRoots) | Should -Contain '.github/plugins'
        $paths = @(
            '.github/agents/legacy.agent.md'
            '.github/plugins/base/agents/rpi-agent.agent.md'
            '.github/plugins/project-planning/instructions/planning.instructions.md'
            '.github/plugins/sdlc-git/prompts/release.prompt.md'
            '.github/plugins/sdlc-security/skills/security/secure-by-design/SKILL.md'
            '.github/plugins/base/plugin.json'
        )
        $sha = '6ea1a7e3e6bc83a985006df5bf2696972bb61bd3'
        $dependencies = @(Build-DependencyList `
                -Paths $paths `
                -Repository 'microsoft/hve-core' `
                -Roots @('.github/agents', '.github/plugins') `
                -PathFilterRegex '\.md$' `
                -Ref $sha)

        $dependencies | Should -HaveCount 5
        $dependencies | Should -Contain "microsoft/hve-core/.github/plugins/base/agents/rpi-agent.agent.md#$sha"
        $dependencies | Should -Contain "microsoft/hve-core/.github/plugins/project-planning/instructions/planning.instructions.md#$sha"
        $dependencies | Should -Contain "microsoft/hve-core/.github/plugins/sdlc-git/prompts/release.prompt.md#$sha"
        $dependencies | Should -Contain "microsoft/hve-core/.github/plugins/sdlc-security/skills/security/secure-by-design#$sha"
    }

    It 'records the exact HVE Core pin from apm.yml' {
        $expected = [regex]::Match(
            (Get-Content -LiteralPath (Join-Path $script:SourceRootResolved 'apm.yml') -Raw),
            'microsoft/hve-core/[^\s#]+#([0-9a-f]{40})'
        ).Groups[1].Value
        $source = Get-Content -LiteralPath $script:HveCoreSourcePath -Raw | ConvertFrom-Json
        $source.repository | Should -BeExactly 'microsoft/hve-core'
        $source.commit | Should -BeExactly $expected
        $source.version | Should -BeExactly '0.0.0-test'
        @($source.files).source | Should -Contain '.github/plugins/sdlc-security/agents/security/security-planner.agent.md'
    }

    It 'exposes one relative marketplace entry and no bundled MCP connection' {
        $marketplace = Get-Content -LiteralPath $script:MarketplaceManifestPath -Raw | ConvertFrom-Json
        @($marketplace.plugins) | Should -HaveCount 1
        $marketplace.name | Should -BeExactly 'hve-squad'
        $marketplace.owner.name | Should -BeExactly 'Microsoft'
        $marketplace.metadata.description | Should -Match 'microsoft/hve-squad'
        $marketplace.plugins[0].name | Should -BeExactly 'hve-squad'
        $marketplace.plugins[0].source | Should -BeExactly '.'
        $marketplace.plugins[0].author.name | Should -BeExactly 'Microsoft'
        $marketplace.plugins[0].homepage | Should -BeExactly 'https://microsoft.github.io/hve-squad/'
        $marketplace.plugins[0].repository | Should -BeExactly 'https://github.com/microsoft/hve-squad'

        $manifest = Get-Content -LiteralPath $script:RootManifestPath -Raw | ConvertFrom-Json -AsHashtable
        $manifest.ContainsKey('$schema') | Should -BeFalse
        $manifest.ContainsKey('mcpServers') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:OutputRoot '.mcp.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:OutputRoot 'mcp.json') | Should -BeFalse
    }

    It 'publishes stable and preview plugins manually from this repository' {
        $workflow = Get-Content -LiteralPath (Join-Path $script:SourceRootResolved '.github/workflows/publish-plugin.yml') -Raw
        $workflow | Should -Match '(?m)^\s*workflow_dispatch:\s*$'
        $workflow | Should -Match 'TARGET_BRANCH=plugin-preview'
        $workflow | Should -Match 'TARGET_BRANCH=plugin'
        $workflow | Should -Match 'GITHUB_REPOSITORY'
        $workflow | Should -Match 'Assert-SquadPluginVersion\.ps1'
        $workflow | Should -Not -Match 'Peter-N91/hve-squad-plugin|HVE_SQUAD_PLUGIN_PUSH_TOKEN|mcp-version'
    }

    It 'rejects prerelease content on the stable channel' {
        $output = @(& pwsh -NoProfile -File $script:VersionGateScript `
                -Channel stable -NewVersion '0.19.3-pre' -OldVersion '0.19.3' 2>&1)
        $LASTEXITCODE | Should -Be 1
        (Get-PlainPluginOutput -Lines $output) | Should -Match 'Stable plugin publication requires'
    }

    It 'uses SemVer ordering to reject a stable rollback' {
        $output = @(& pwsh -NoProfile -File $script:VersionGateScript `
                -Channel stable -NewVersion '0.19.2' -OldVersion '0.19.3' 2>&1)
        $LASTEXITCODE | Should -Be 1
        $outputText = ($output -join "`n") -replace '\x1B\[[0-9;]*m', ''
        $outputText = $outputText -replace '\r?\n\s*(?:\|\s*)?', ' '
        $outputText | Should -Match 'backwards from 0\.19\.3 to 0\.19\.2'
    }

    It 'accepts forward stable and preview publication versions' -ForEach @(
        @{ Channel = 'stable'; Old = '0.19.3'; New = '0.19.4' }
        @{ Channel = 'preview'; Old = '0.20.0-pre.run.1'; New = '0.20.0-pre.run.2' }
        @{ Channel = 'preview'; Old = '0.20.0-pre.run.9'; New = '0.20.0-pre.run.10' }
        @{ Channel = 'preview'; Old = '0.20.0-pre.run.99'; New = '0.20.0-pre.run.100' }
    ) {
        $output = @(& pwsh -NoProfile -File $script:VersionGateScript `
                -Channel $Channel -NewVersion $New -OldVersion $Old 2>&1)
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }

    It 'declares Windows macOS and Linux plugin conformance' {
        $workflow = Get-Content -LiteralPath (Join-Path $script:SourceRootResolved '.github/workflows/plugin-conformance.yml') -Raw
        foreach ($runner in @('windows-latest', 'macos-latest', 'ubuntu-latest')) {
            $workflow | Should -Match ([regex]::Escape($runner))
        }
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $workflow | Should -Match "'$hostName'"
        }
    }

    It 'rejects an HVE Core checkout whose commit differs from apm.yml' {
        $fixture = New-HveCoreGitFixture -Name 'hve-core-wrong-commit'
        {
            Copy-HveCorePluginContent -HveCoreRoot $fixture.Root `
                -ExpectedCommit ('0' * 40) `
                -OutputRoot (Join-Path $TestDrive 'wrong-pin-output')
        } | Should -Throw '*apm.yml pins*'
    }

    It 'rejects modified or untracked HVE Core content before copying <Kind>' -ForEach @(
        @{ Kind = 'tracked' }
        @{ Kind = 'untracked' }
    ) {
        $fixture = New-HveCoreGitFixture -Name "hve-core-dirty-$Kind"
        if ($Kind -eq 'tracked') {
            Add-Content -LiteralPath (Join-Path $fixture.Root '.github/plugins/sdlc-security/agents/security/security-planner.agent.md') `
                -Value '# dirty'
        }
        else {
            Set-Content -LiteralPath (Join-Path $fixture.Root '.github/plugins/sdlc-security/agents/security/untracked.agent.md') `
                -Value '# untracked'
        }
        {
            Copy-HveCorePluginContent -HveCoreRoot $fixture.Root `
                -ExpectedCommit $fixture.Commit `
                -OutputRoot (Join-Path $TestDrive "dirty-output-$Kind")
        } | Should -Throw '*must be clean before publication*'
    }

    It 'offers exactly the registered packs in the generated invocation' {
        $registered = @(Get-MarkdownTableRows -Body $script:PackRosterBody -HeaderCell 'Pack' |
                ForEach-Object { $_[1].Trim().Trim('`') } | Sort-Object)
        $registered | Should -Not -BeNullOrEmpty
        $invocation = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/invocations/squad-run/SKILL.md') -Raw
        $choices = [regex]::Match($invocation, '(?m)^\* \*\*pack\*\*.*?\((`[^)]+)\)').Groups[1].Value
        $generated = @([regex]::Matches($choices, '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $generated -join ',' | Should -BeExactly ($registered -join ',')
    }

    It 'keeps compact coordinator conventions portable in the plugin instructions channel' {
        $coordinator = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'agents/squad/squad-coordinator.agent.md') -Raw
        $coordinator | Should -Not -Match '\.github/instructions/squad/|auto-apply through'
        $coordinator | Should -Match 'references/coordinator-runtime\.md'
        $runtime = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/references/coordinator-runtime.md') -Raw
        $runtime | Should -Match 'Get-SquadProcedure\.ps1'
        $profiles = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/references/profiles-and-packs.md') -Raw
        $profiles | Should -Match 'The optional `Guidance` column is the only pack-to-context mechanism'
    }

    It 'ships the measured inline progress contract without an extra reference read' {
        $procedurePath = Join-Path $script:OutputRoot 'skills/squad/references/operating-procedure.md'
        Test-Path -LiteralPath $procedurePath -PathType Leaf | Should -BeTrue
        $procedure = Get-Content -LiteralPath $procedurePath -Raw
        $progressPattern = '(?ms)^### Progress Presentation\r?\n(?<Body>.*?)(?=^#{1,3} |\z)'
        $sourceProcedure = Get-Content -LiteralPath $script:ProgressSourcePath -Raw
        $progress = [regex]::Match($procedure, $progressPattern).Value
        $progress | Should -Not -BeNullOrEmpty
        $progress | Should -BeExactly ([regex]::Match($sourceProcedure, $progressPattern).Value)
        $procedure | Should -Match '(?m)^### Progress Presentation\r?$'
        $procedure | Should -Match 'Apply Progress Presentation before the first work dispatch'
        Test-Path -LiteralPath (Join-Path $script:OutputRoot 'skills/squad/references/progress.md') -PathType Leaf | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $script:OutputRoot 'agents/squad/squad-coordinator.agent.md') -Raw |
            Should -Not -Match 'references/progress\.md'
    }

    It 'qualifies every hook command with the installed plugin root' {
        $manifest = Get-Content -LiteralPath $script:HookManifestPath -Raw | ConvertFrom-Json
        $entries = @(
            foreach ($eventProperty in $manifest.hooks.PSObject.Properties) {
                $eventProperty.Value
            }
        )

        $entries | Should -HaveCount $script:HookScriptNames.Count
        foreach ($entry in $entries) {
            $entry.cwd | Should -BeExactly '${PLUGIN_ROOT}'
            $entry.bash | Should -Match '^bash "hooks/scripts/[a-z-]+\.sh"$'
            $entry.powershell | Should -Match '^(powershell\.exe|pwsh) -NoProfile -ExecutionPolicy Bypass -File "hooks/scripts/[a-z-]+\.ps1"$'
        }
        $manifest.hooks.preToolUse[2].powershell | Should -Match '^pwsh '
    }

    It 'publishes every hook script from this repository without a distribution-only source' {
        foreach ($name in $script:HookScriptNames) {
            foreach ($extension in @('ps1', 'sh')) {
                $source = Join-Path $script:SourceRootResolved "scripts/plugin-hooks/$name.$extension"
                $generated = Join-Path $script:OutputRoot "hooks/scripts/$name.$extension"
                Test-Path -LiteralPath $source -PathType Leaf | Should -BeTrue
                Test-Path -LiteralPath $generated -PathType Leaf | Should -BeTrue
                (Get-FileHash -LiteralPath $generated).Hash |
                    Should -BeExactly (Get-FileHash -LiteralPath $source).Hash
            }
        }
    }

    It 'generates the canonical routing preparation and guard for the plugin as well as APM' {
        foreach ($path in @('references/coordinator-runtime.md', 'references/federation-runtime.md', 'scripts/New-SquadDispatchPlan.ps1')) {
            Get-Content -LiteralPath (Join-Path $script:OutputRoot "skills/squad/$path") -Raw | Should -Match 'ApplyModelRouting'
        }
        foreach ($extension in @('ps1', 'sh')) {
            $source = [IO.File]::ReadAllText((Join-Path $script:SourceRootResolved "scripts/plugin-hooks/dispatch-guards.$extension")) -replace "`r`n", "`n"
            $generated = [IO.File]::ReadAllText((Join-Path $script:OutputRoot "hooks/scripts/dispatch-guards.$extension")) -replace "`r`n", "`n"
            $generated | Should -BeExactly $source
        }
        $dropSkill = [IO.File]::ReadAllText((Join-Path $script:OutputRoot 'skills/squad/invocations/squad-init-hooks/SKILL.md'))
        $dropSkill | Should -Match 'PowerShell 7\.4\+'
        $dropSkill | Should -Match 'can be listed yet not fire'
        $dropSkill | Should -Match 'Copy both script variants'
        $dropSkill | Should -Match 'dispatch-guards\.ps1'
        $dropSkill | Should -Match 'scripts/SquadCoordinator\.psm1'
        $dropSkill | Should -Match 'scripts/Resolve-SquadConnectorDispatch\.ps1'
    }

    It 'resolves a SourceRoot build without a git repository or tags' {
        $taglessSource = Join-Path $TestDrive 'tagless-source'
        New-Item -ItemType Directory -Path (Join-Path $taglessSource 'squad-src/.github') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $taglessSource 'apm.yml') -Value "name: fixture`nversion: 9.8.7`n" -Encoding utf8NoBOM

        $source = Resolve-BuildSource -RepoRoot $taglessSource `
            -RefSpecified $false -Ref $null `
            -SourceRootSpecified $true -SourceRoot $taglessSource

        $source.PluginVersion | Should -BeExactly '9.8.7+local'
    }

    Describe 'Native plugin routed-model guard (SQ-39)' {
        BeforeAll {
            function Invoke-DispatchGuard {
                param(
                    [string]$Mode = 'ranked',
                    [string]$Agent = 'hve-squad:squad-lead',
                    [string]$Model = '',
                    [string]$Cell = 'gpt-5.6-sol',
                    [string]$Shape = 'camel',
                    [switch]$Member,
                    [switch]$Replacement,
                    [string[]]$IntakeVerdict = @(),
                    [string]$TaskName = '',
                    [int]$RemediationCycles = 0,
                    [switch]$Federated,
                    [switch]$Unscoped,
                    [string]$Prompt = 'Quick planning'
                )
                $repo = Join-Path $TestDrive ("guard-" + [guid]::NewGuid().ToString('N'))
                $root = Join-Path $repo '.copilot-tracking/squad'
                if ($Member) { $root = Join-Path $root 'members/product' }
                $null = [IO.Directory]::CreateDirectory($root)
                $policy = if ($Mode) { "Model routing: $Mode`n" } else { '' }
                $teamText = @(
                    '# Squad Roster'
                    $policy
                    '| Role | Member Name | Agent Name (Primary) | Alternate Agents | Model |'
                    '| ---- | ----------- | -------------------- | ---------------- | ----- |'
                    if ($Replacement) {
                        "| developer | Internal Developer | Squad Implementor | - | $Cell |"
                        '| developer | Other Developer | Squad Implementor | - | claude-sonnet-5.5 |'
                        ''
                        '## Connector Bindings'
                        ''
                        '| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |'
                        '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |'
                        '| fixture-developer | fixture | connector.json | agent | replace | role | role:developer/Internal Developer | External Developer | | | connector |'
                    }
                    else { "| lead | Beta | Squad Lead | Squad Challenger | $Cell |" }
                    if ($IntakeVerdict.Count) {
                        '| intake-validator | Delta | PRD Quality Reviewer | BRD Quality Reviewer | gpt-5.6-sol |'
                        '| analyst | Alpha | PRD Builder | - | gpt-5.6-sol |'
                        '| product-owner | Gamma | Functional Planner | - | gpt-5.6-sol |'
                        '| researcher | Rho | Squad Researcher | - | gpt-5.6-sol |'
                        '| scribe | Sigma | Squad Scribe | - | - |'
                    }
                ) -join "`n"
                [IO.File]::WriteAllText((Join-Path $root 'team.md'), $teamText)
                if ($IntakeVerdict.Count) {
                    $sections = for ($i = 0; $i -lt $IntakeVerdict.Count; $i++) {
                        "## Intake Readiness Verdict 2026-11-18T12:00:0${i}Z sample`n`n* Verdict: $($IntakeVerdict[$i])`n* Remediation Cycles: $RemediationCycles`n"
                    }
                    [IO.File]::WriteAllText((Join-Path $root 'decisions.md'), ($sections -join "`n"))
                    $agentsPath = Join-Path $repo '.github\agents'
                    $null = [IO.Directory]::CreateDirectory($agentsPath)
                    foreach ($fixture in @('prd-quality-reviewer:PRD Quality Reviewer', 'brd-quality-reviewer:BRD Quality Reviewer',
                            'prd-builder:PRD Builder', 'functional-planner:Functional Planner')) {
                        $stem, $displayName = $fixture -split ':', 2
                        [IO.File]::WriteAllText((Join-Path $agentsPath "$stem.agent.md"), "---`nname: $displayName`n---`n")
                    }
                }
                if ($Federated) {
                    $meta = Join-Path $repo '.copilot-tracking\squad'
                    $registry = @('# Federation', '', '| Sub-squad | Location | Kind |', '| --- | --- | --- |', '| product | members/product | in-repo |')
                    [IO.File]::WriteAllText((Join-Path $meta 'federation.md'), ($registry -join "`n"))
                    if (-not $Unscoped) { $Prompt = "Squad root: .copilot-tracking\squad\members\product`n$Prompt" }
                }
                if ($Replacement) {
                    $manifest = @{
                        schemaVersion = '1.1'; connectorId = 'fixture'; endpointKind = 'agent'; transport = 'file'
                        capabilities = @('Performs approved local implementation'); roles = @('developer')
                        dropPath = '.connector-drops/fixture'; deadlineMinutesDefault = 60; retryCapDefault = 2
                        contact = 'fixture@example.invalid'; version = '1.0.0'
                    }
                    [IO.File]::WriteAllText((Join-Path $repo 'connector.json'), ($manifest | ConvertTo-Json -Depth 3))
                }
                $dispatch = @{ agent_type = $Agent; prompt = "$Prompt at $root" }
                if ($Model) { $dispatch.model = $Model }
                if ($TaskName) { $dispatch.name = $TaskName }
                $inputData = switch ($Shape) {
                    'camel' { @{ cwd = $repo; toolName = 'task'; toolArgs = $dispatch } }
                    'encoded' { @{ cwd = $repo; toolName = 'task'; toolArgs = ($dispatch | ConvertTo-Json -Compress) } }
                    'pascal' { @{ cwd = $repo; tool_name = 'Agent'; tool_input = $dispatch } }
                    'batch' { @{ cwd = $repo; toolCalls = @(@{ id = 'fixture'; name = 'task'; args = $dispatch }) } }
                }
                $raw = $inputData | ConvertTo-Json -Depth 10 -Compress
                $output = $raw | & pwsh -NoProfile -File (Join-Path $script:OutputRoot 'hooks/scripts/dispatch-guards.ps1') 2>&1 | Out-String
                [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
            }
        }

        It 'denies a missing model from a native agent in a <Shape> payload' -ForEach @(
            @{ Shape = 'camel' }, @{ Shape = 'encoded' }, @{ Shape = 'pascal' }, @{ Shape = 'batch' }
        ) {
            $result = Invoke-DispatchGuard -Shape $Shape
            $result.ExitCode | Should -Be 0 -Because $result.Output
            ($result.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            ($result.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'Squad Lead'
        }

        It 'compares the exact Model cell under <Mode>' -ForEach @(
            @{ Mode = 'ranked' }, @{ Mode = 'manual' }, @{ Mode = 'economy' }
        ) {
            $wrong = Invoke-DispatchGuard -Mode $Mode -Model 'claude-sonnet-5.5'
            $wrong.ExitCode | Should -Be 0 -Because $wrong.Output
            ($wrong.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            $correct = Invoke-DispatchGuard -Mode $Mode -Model 'gpt-5.6-sol'
            $correct.ExitCode | Should -Be 0 -Because $correct.Output
            ($correct.Output | ConvertFrom-Json).permissionDecision | Should -Be 'allow'
        }

        It 'enforces the target Model cell for the native replacement Connector under <Mode>' -ForEach @(
            @{ Mode = 'ranked' }, @{ Mode = 'manual' }, @{ Mode = 'economy' }
        ) {
            $options = @{ Agent = 'hve-squad:squad-connector'; Replacement = $true; Mode = $Mode }
            $wrong = Invoke-DispatchGuard @options -Model 'claude-sonnet-5.5'
            $wrong.ExitCode | Should -Be 0 -Because $wrong.Output
            ($wrong.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            $correct = Invoke-DispatchGuard @options -Model 'gpt-5.6-sol'
            $correct.ExitCode | Should -Be 0 -Because $correct.Output
            ($correct.Output | ConvertFrom-Json).permissionDecision | Should -Be 'allow'
        }

        It 'denies unresolved cells and resolves a federation member using Windows paths' {
            $result = Invoke-DispatchGuard -Member -Cell ''
            $result.ExitCode | Should -Be 0 -Because $result.Output
            ($result.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            ($result.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match '-ApplyModelRouting'
        }

        It 'supports display names and native Alternate agent IDs' {
            foreach ($agent in @('Squad Lead', 'hve-squad:squad-challenger')) {
                $result = Invoke-DispatchGuard -Agent $agent
                $result.ExitCode | Should -Be 0 -Because $result.Output
                ($result.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            }
        }

        It 'preserves off mode and the native Scribe exemption' {
            $off = Invoke-DispatchGuard -Mode ''
            $off.ExitCode | Should -Be 0 -Because $off.Output
            ($off.Output | ConvertFrom-Json).permissionDecision | Should -Be 'allow'
            $scribe = Invoke-DispatchGuard -Agent 'hve-squad:squad-scribe' -Prompt 'Record the request to create work items in Azure DevOps'
            $scribe.ExitCode | Should -Be 0 -Because $scribe.Output
            ($scribe.Output | ConvertFrom-Json).permissionDecision | Should -Be 'allow'
        }

        It 'retains the tracker-write gate for a native planning agent' {
            $result = Invoke-DispatchGuard -Mode '' -Prompt 'Create work items in Azure DevOps'
            $result.ExitCode | Should -Be 0 -Because $result.Output
            ($result.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            ($result.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'Tracker-Write Gate'
        }

        It 'allows the roster intake reviewer <Agent> to revalidate despite planning words in the prompt' -ForEach @(
            @{ Agent = 'hve-squad:prd-quality-reviewer'; Shape = 'camel' }
            @{ Agent = 'hve-squad:brd-quality-reviewer'; Shape = 'batch' }
        ) {
            $result = Invoke-DispatchGuard -Agent $Agent -Shape $Shape -IntakeVerdict 'Not-Ready' -Model 'gpt-5.6-sol' `
                -Prompt 'Revalidate the extracted source against the intake findings; do not plan, research, or implement.'
            $result.ExitCode | Should -Be 0 -Because $result.Output
            ($result.Output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'allow'
        }

        It 'allows <Agent> only for the current intake remediation or bookkeeping task' -ForEach @(
            @{ Agent = 'hve-squad:prd-builder'; TaskName = 'intake-remediation-sample' }
            @{ Agent = 'hve-squad:functional-planner'; TaskName = 'intake-remediation-sample' }
            @{ Agent = 'hve-squad:squad-scribe'; TaskName = 'intake-handoff-sample' }
        ) {
            $params = @{ Agent = $Agent; Mode = ''; IntakeVerdict = 'Not-Ready'; Prompt = 'Resolve the current intake findings without downstream planning.' }
            $approved = Invoke-DispatchGuard @params -TaskName $TaskName
            $approved.ExitCode | Should -Be 0 -Because $approved.Output
            ($approved.Output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'allow'
            $unmarked = Invoke-DispatchGuard @params
            $unmarked.ExitCode | Should -Be 0 -Because $unmarked.Output
            ($unmarked.Output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'deny'
        }

        It 'fails closed for <Agent> while Not-Ready even without planning keywords' -ForEach @(
            @{ Agent = 'hve-squad:squad-researcher' }, @{ Agent = 'hve-squad:squad-reviewer' }
            @{ Agent = 'hve-squad:squad-lead' }, @{ Agent = 'hve-squad:squad-implementor' }
            @{ Agent = 'hve-squad:squad-doctor' }, @{ Agent = 'hve-squad:squad-connector' }
            @{ Agent = 'general-purpose' }, @{ Agent = 'unknown-worker' }
        ) {
            $result = Invoke-DispatchGuard -Agent $Agent -Mode '' -IntakeVerdict 'Not-Ready' -TaskName 'intake-remediation-sample' -Prompt 'Continue.'
            $result.ExitCode | Should -Be 0 -Because $result.Output
            $receipt = $result.Output | ConvertFrom-Json
            $receipt.permissionDecision | Should -BeExactly 'deny'
            $receipt.permissionDecisionReason | Should -Match 'Intake Gate:'
        }

        It 'rejects remediation for a different topic, after the cycle cap, or when claimed only in prompt text' {
            $params = @{ Agent = 'hve-squad:prd-builder'; Mode = ''; IntakeVerdict = 'Not-Ready'; Prompt = 'Continue intake-remediation-sample.' }
            $wrong = Invoke-DispatchGuard @params -TaskName 'intake-remediation-old'
            $capped = Invoke-DispatchGuard @params -TaskName 'intake-remediation-sample' -RemediationCycles 2
            $promptOnly = Invoke-DispatchGuard @params
            foreach ($result in $wrong, $capped, $promptOnly) {
                $result.ExitCode | Should -Be 0 -Because $result.Output
                ($result.Output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'deny'
            }
        }

        It 'still checks the reviewer model and resumes downstream dispatch only after a new <Label> verdict' -ForEach @(
            @{ Label = 'Ready' }, @{ Label = 'Ready-With-Gaps' }
        ) {
            $review = Invoke-DispatchGuard -Agent 'hve-squad:prd-quality-reviewer' -IntakeVerdict 'Not-Ready' -Model 'bad-model' -Prompt 'Revalidate.'
            $review.ExitCode | Should -Be 0 -Because $review.Output
            ($review.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'Routed-model guard'
            $downstream = Invoke-DispatchGuard -IntakeVerdict @('Not-Ready', $Label) -Model 'gpt-5.6-sol' -Prompt 'Plan the next stage.'
            $downstream.ExitCode | Should -Be 0 -Because $downstream.Output
            ($downstream.Output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'allow'
        }

        It 'keeps a federation member gate active for scoped work and requires explicit scope when a member is blocked' {
            $params = @{ Member = $true; Federated = $true; IntakeVerdict = 'Not-Ready'; Model = 'gpt-5.6-sol' }
            $review = Invoke-DispatchGuard @params -Agent 'hve-squad:prd-quality-reviewer' -Prompt 'Revalidate. Do not plan.'
            $review.ExitCode | Should -Be 0 -Because $review.Output
            ($review.Output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'allow'
            $work = Invoke-DispatchGuard @params -Prompt 'Continue.'
            $work.ExitCode | Should -Be 0 -Because $work.Output
            ($work.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'Intake Gate:'
            $unscoped = Invoke-DispatchGuard @params -Unscoped -Prompt 'Continue.'
            $unscoped.ExitCode | Should -Be 0 -Because $unscoped.Output
            ($unscoped.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'Intake Gate:.*Squad root'
        }

        It 'runs an exported guard with its declared runtime dependencies and no plugin directory' {
            $repo = Join-Path $TestDrive 'cloud-guard-drop'
            $drop = Join-Path $repo '.github/hooks/hve-squad'
            $runtime = Join-Path $drop 'runtime'
            $squad = Join-Path $repo '.copilot-tracking/squad'
            $agents = Join-Path $repo '.github/agents'
            foreach ($path in @($runtime, $squad, $agents)) { $null = [IO.Directory]::CreateDirectory($path) }
            Copy-Item -LiteralPath (Join-Path $script:OutputRoot 'hooks/scripts/dispatch-guards.ps1') -Destination $drop
            foreach ($name in @('SquadCoordinator.psm1', 'Resolve-SquadConnectorDispatch.ps1', 'SquadAgentDiscovery.ps1')) {
                Copy-Item -LiteralPath (Join-Path $script:OutputRoot "skills/squad/scripts/$name") -Destination $runtime
            }
            [IO.File]::WriteAllText((Join-Path $agents 'squad-lead.agent.md'), "---`nname: Squad Lead`n---`n")
            $team = @('# Team', 'Model routing: ranked', '', '| Role | Agent Name (Primary) | Alternate Agents | Model |', '| ---- | -------------------- | ---------------- | ----- |', '| lead | Squad Lead | - | gpt-5.6-sol |') -join "`n"
            [IO.File]::WriteAllText((Join-Path $squad 'team.md'), $team)
            $inputData = @{ cwd = $repo; toolArgs = @{ agent_type = 'hve-squad:squad-lead'; prompt = 'Plan briefly' } } | ConvertTo-Json -Depth 5 -Compress
            $output = $inputData | & pwsh -NoProfile -File (Join-Path $drop 'dispatch-guards.ps1') 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            ($output | ConvertFrom-Json).permissionDecision | Should -Be 'deny'
            ($output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'Routed-model guard'
        }
    }

    It 'executes a generated Bash hook through the plugin-root working directory' -Skip:($IsWindows -or -not (Get-Command bash -ErrorAction SilentlyContinue)) {
        $manifest = Get-Content -LiteralPath $script:HookManifestPath -Raw | ConvertFrom-Json
        $foreignWorkingDirectory = Join-Path $TestDrive 'consumer-repository'
        New-Item -ItemType Directory -Path $foreignWorkingDirectory -Force | Out-Null

        try {
            Push-Location $manifest.hooks.sessionStart[0].cwd.Replace('${PLUGIN_ROOT}', $script:OutputRoot)
            $inputData = @{ cwd = $foreignWorkingDirectory } | ConvertTo-Json -Compress
            $output = $inputData | & bash -c $manifest.hooks.sessionStart[0].bash | Out-String
            $LASTEXITCODE | Should -Be 0
            ($output | ConvertFrom-Json).additionalContext | Should -Match 'No squad state detected'
        }
        finally {
            Pop-Location
        }
    }

    It 'executes a PowerShell hook through the plugin-root working directory' -Skip:(-not $IsWindows) {
        $manifest = Get-Content -LiteralPath $script:HookManifestPath -Raw | ConvertFrom-Json
        $foreignWorkingDirectory = Join-Path $TestDrive 'consumer-repository'
        New-Item -ItemType Directory -Path $foreignWorkingDirectory -Force | Out-Null

        try {
            Push-Location $manifest.hooks.sessionStart[0].cwd.Replace('${PLUGIN_ROOT}', $script:OutputRoot)
            $inputData = @{ cwd = $foreignWorkingDirectory } | ConvertTo-Json -Compress
            $output = Invoke-PluginHookEntry -Entry $manifest.hooks.sessionStart[0] -InputText $inputData
            $LASTEXITCODE | Should -Be 0
            ($output | ConvertFrom-Json).additionalContext | Should -Match 'No squad state detected'
        }
        finally {
            Pop-Location
        }
    }

    It 'installs the plugin with Copilot CLI and validates a blocking hook command from the installed root' -Tag 'Native' -Skip:(-not (Get-Command copilot -ErrorAction SilentlyContinue)) {
        $copilotHome = Join-Path $TestDrive 'copilot-hook-smoke'
        $previousCopilotHome = $env:COPILOT_HOME
        $locationPushed = $false
        try {
            $env:COPILOT_HOME = $copilotHome
            $installOutput = @(& copilot plugin install $script:OutputRoot 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because ($installOutput -join "`n")

            $installedRoot = @(
                Get-ChildItem -LiteralPath $copilotHome -Recurse -File -Filter plugin.json |
                    Where-Object {
                        (Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json).name -eq 'hve-squad' -and
                        (Test-Path -LiteralPath (Join-Path $_.DirectoryName 'hooks.json') -PathType Leaf)
                    } |
                    ForEach-Object { Split-Path -Parent $_.FullName }
            ) | Select-Object -First 1
            $installedRoot | Should -Not -BeNullOrEmpty

            $hooks = Get-Content -LiteralPath (Join-Path $installedRoot 'hooks.json') -Raw | ConvertFrom-Json
            $entry = @($hooks.hooks.preToolUse)[0]
            $entry.matcher | Should -BeExactly 'bash|powershell'
            $entry.cwd | Should -BeExactly '${PLUGIN_ROOT}'
            Push-Location $entry.cwd.Replace('${PLUGIN_ROOT}', $installedRoot)
            $locationPushed = $true
            $payload = @{
                toolName = 'powershell'
                toolArgs = @{ command = "Write-Output 'git push'" }
            } | ConvertTo-Json -Depth 5 -Compress
            $output = Invoke-PluginHookEntry -Entry $entry -InputText $payload
            $LASTEXITCODE | Should -Be 0 -Because $output
            $decision = $output | ConvertFrom-Json
            $decision.permissionDecision | Should -BeExactly 'deny'
            $decision.permissionDecisionReason | Should -Match 'connection-binding-not-found'
        }
        finally {
            if ($locationPushed) { Pop-Location }
            $env:COPILOT_HOME = $previousCopilotHome
        }
    }

    It 'fails before publishing when a referenced hook script is absent' {
        Remove-Item -LiteralPath (Join-Path $script:OutputRoot 'hooks/scripts/session-start-check.ps1')

        { Write-PluginHookManifest -OutputRoot $script:OutputRoot } |
            Should -Throw '*Plugin hook scripts are missing from OutputRoot*session-start-check.ps1*'
    }

    It 'supports a dry run against an empty output root' {
        $dryRunRoot = Join-Path $TestDrive 'empty-dry-run-output'
        New-Item -ItemType Directory -Path $dryRunRoot -Force | Out-Null
        $script:OutputRootResolved = $dryRunRoot
        $script:GeneratedPaths = [System.Collections.Generic.List[string]]::new()

        { Write-PluginHookManifest -OutputRoot $dryRunRoot -DryRun } | Should -Not -Throw
        Test-Path -LiteralPath (Join-Path $dryRunRoot 'hooks.json') | Should -BeFalse
    }

    It 'bundles the python-diagrams skill payload, rewrites rule citations, and ships zero raw icon assets' {
        $manifest = Get-Content -LiteralPath $script:RootManifestPath -Raw | ConvertFrom-Json
        @($manifest.skills) | Should -Contain 'skills/python-diagrams/'
        foreach ($rel in @(
                'skills/python-diagrams/SKILL.md',
                'skills/python-diagrams/requirements.txt',
                'skills/python-diagrams/references/committed-azure-diagrams.md',
                'skills/python-diagrams/references/setup.md',
                'skills/python-diagrams/config/azure-diagram-v1.schema.json',
                'skills/python-diagrams/config/azure-waf-caf-v1.json',
                'skills/python-diagrams/config/azure-icons-v25.lock.json',
                'skills/python-diagrams/config/azure-diagrams-ci-v1.json',
                'skills/python-diagrams/config/azure-diagrams-windows-v1.json',
                'skills/python-diagrams/scripts/diagram.py',
                'skills/python-diagrams/scripts/diagram_io.py',
                'skills/python-diagrams/scripts/verify_installation.py',
                'skills/python-diagrams/templates/azure-webapp-lld.py',
                'skills/python-diagrams/templates/app-service/diagram-index.json',
                'skills/python-diagrams/templates/app-service/views/azure-webapp-lld.diagram.json',
                'skills/python-diagrams/templates/app-service/views/azure-webapp-ops.diagram.json',
                'skills/python-diagrams/templates/ci/azure-diagram-check.yml'
            )) {
            Test-Path -LiteralPath (Join-Path $script:OutputRoot $rel) -PathType Leaf | Should -BeTrue -Because "$rel must ship in the plugin"
        }
        $skillText = Get-Content -LiteralPath (Join-Path $script:OutputRoot 'skills/python-diagrams/SKILL.md') -Raw
        $skillText | Should -Match 'skills/squad/references/rules/squad-mcp-capability\.md'
        $skillText | Should -Not -Match '\.github/instructions/squad/'
        @(Get-ChildItem -LiteralPath (Join-Path $script:OutputRoot 'skills/python-diagrams') -Recurse -File -Include '*.svg', '*.png', '*.zip', '*.pyc', '*.pyo', '*.pyd') |
            Should -BeNullOrEmpty

        $pycFixture = Join-Path $TestDrive 'pyc-source-fixture'
        $pycSkillDir = Join-Path $pycFixture 'squad-src/.github/skills/python-diagrams/scripts/__pycache__'
        New-Item -ItemType Directory -Path $pycSkillDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $pycSkillDir 'diagram.cpython-312.pyc') -Value 'bytecode' -Encoding utf8NoBOM
        Set-Content -LiteralPath (Join-Path $pycFixture 'squad-src/.github/skills/python-diagrams/scripts/diagram.py') -Value '# py' -Encoding utf8NoBOM
        $pycSource = [pscustomobject]@{ Mode = 'Source'; SourceRoot = $pycFixture }
        $listedFiles = @(Get-SourceFileList -Source $pycSource -RepoRoot $pycFixture -RelativeDir 'squad-src/.github/skills/python-diagrams')
        $listedFiles | Should -Contain 'squad-src/.github/skills/python-diagrams/scripts/diagram.py'
        $listedFiles | Should -Not -Match '__pycache__|\.pyc$'

        # Verify Source vs Ref exact byte parity (including trailing newline) for Python, JSON, and Markdown skill assets
        $refParityRepo = Join-Path $TestDrive 'ref-byte-parity-repo'
        New-Item -ItemType Directory -Path $refParityRepo -Force | Out-Null
        foreach ($rel in @(
                'squad-src/.github/skills/python-diagrams/scripts/diagram.py',
                'squad-src/.github/skills/python-diagrams/config/azure-waf-caf-v1.json',
                'squad-src/.github/skills/python-diagrams/references/setup.md',
                'squad-src/.github/skills/python-diagrams/SKILL.md'
            )) {
            $dest = Join-Path $refParityRepo $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $script:SourceRootResolved $rel) -Destination $dest -Force
        }
        & git -C $refParityRepo init --quiet
        & git -C $refParityRepo config core.autocrlf false
        & git -C $refParityRepo add -- squad-src
        & git -C $refParityRepo -c user.name=Fixture -c user.email=fixture@example.invalid commit --quiet -m 'Ref byte parity fixture'
        $srcDescriptor = [pscustomobject]@{ Mode = 'Source'; SourceRoot = $refParityRepo }
        $refDescriptor = [pscustomobject]@{ Mode = 'Ref'; Ref = 'HEAD' }
        foreach ($rel in @(
                'squad-src/.github/skills/python-diagrams/scripts/diagram.py',
                'squad-src/.github/skills/python-diagrams/config/azure-waf-caf-v1.json',
                'squad-src/.github/skills/python-diagrams/references/setup.md'
            )) {
            [byte[]]$srcBytes = Get-SourceFileBytes -Source $srcDescriptor -RepoRoot $refParityRepo -RelativePath $rel
            [byte[]]$refBytes = Get-SourceFileBytes -Source $refDescriptor -RepoRoot $refParityRepo -RelativePath $rel
            [System.Linq.Enumerable]::SequenceEqual($srcBytes, $refBytes) | Should -BeTrue -Because "Ref mode must preserve exact blob bytes for $rel"
            $srcText = Get-SourceFileContent -Source $srcDescriptor -RepoRoot $refParityRepo -RelativePath $rel
            $refText = Get-SourceFileContent -Source $refDescriptor -RepoRoot $refParityRepo -RelativePath $rel
            $refText | Should -BeExactly $srcText -Because "Ref mode must preserve trailing newline and text parity for $rel"
        }

        $hostContractScript = Join-Path $script:SourceRootResolved 'scripts/Test-SquadPluginHostContract.ps1'
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $hostOut = @(& pwsh -NoProfile -File $hostContractScript -PluginRoot $script:OutputRoot -HostName $hostName 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because ($hostOut -join "`n")
        }
    }

    It 'fails host contract validation when skills/python-diagrams contains raw icon or bytecode assets' {
        $mutatedPlugin = Join-Path $TestDrive 'mutated-plugin-assets'
        Copy-Item -LiteralPath $script:OutputRoot -Destination $mutatedPlugin -Recurse -Force
        Set-Content -LiteralPath (Join-Path $mutatedPlugin 'skills/python-diagrams/config/raw.svg') -Value '<svg/>' -Encoding utf8NoBOM
        $hostContractScript = Join-Path $script:SourceRootResolved 'scripts/Test-SquadPluginHostContract.ps1'
        $hostOut = @(& pwsh -NoProfile -File $hostContractScript -PluginRoot $mutatedPlugin -HostName 'cli' 2>&1)
        $LASTEXITCODE | Should -Not -Be 0
        ($hostOut -join "`n") | Should -Match 'forbids bundled icon, image, or bytecode payloads'
    }
}

Describe 'P04-T02 inert Squad IQ registration fixture' -Tag 'Unit' {
    BeforeAll {
        $script:IqOptInRoot = Join-Path $TestDrive 'iq-opt-in-plugin'
        $out = @(& pwsh -NoProfile -File $script:BuildScript `
                -SourceRoot $script:SourceRootResolved `
                -OutputRoot $script:IqOptInRoot `
                -HveCoreRoot $script:HveCoreRoot `
                -AllowUnverifiedHveCoreSource `
                -IncludeSquadIqTemplate 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "Opt-in fixture build failed: $($out -join "`n")" }

        function Invoke-FakeIqHost {
            param([Parameter(Mandatory)][string]$PluginRoot)
            # A fail-on-attempt transport: no real SDK client, DNS or network is created.
            $calls = [Collections.Generic.List[string]]::new()
            $connect = { param($Operation) $calls.Add($Operation); throw 'Unexpected fake host network attempt.' }
            $manifest = Get-Content -LiteralPath (Join-Path $PluginRoot 'plugin.json') -Raw |
                ConvertFrom-Json -AsHashtable
            $registration = Join-Path $PluginRoot '.mcp.json'
            if ($manifest.ContainsKey('mcpServers') -or (Test-Path -LiteralPath $registration)) {
                & $connect 'initialize'
                & $connect 'tools/list'
            }
            [pscustomobject]@{
                Calls = @($calls)
                ToolSchemaBytes = 0 # no registered IQ server; no tool definitions loaded
            }
        }
    }

    It 'omits IQ registration and schema on an ordinary install and fake host startup' {
        $script:BuildExitCode | Should -Be 0
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $result = Invoke-FakeIqHost -PluginRoot $script:OutputRoot
            @($result.Calls) | Should -BeNullOrEmpty -Because "$hostName never initializes IQ"
            $result.ToolSchemaBytes | Should -Be 0 -Because "$hostName never loads IQ schemas"
        }
        @(Get-ChildItem -LiteralPath $script:OutputRoot -Recurse -File -Force |
            Where-Object { $_.Name -in @('.mcp.json', 'mcp.json', 'tools.v1.json') }) |
            Should -BeNullOrEmpty
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                    -PluginRoot $script:OutputRoot -HostName $hostName 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because ($out -join "`n")
        }
    }

    It 'copies only the inert template byte-for-byte, with identical root and nested manifests' {
        $template = Join-Path $script:IqOptInRoot '.mcp.json'
        (Get-FileHash -LiteralPath $template -Algorithm SHA256).Hash |
            Should -BeExactly (Get-FileHash -LiteralPath $script:IqTemplatePath -Algorithm SHA256).Hash
        $config = Get-Content -LiteralPath $template -Raw | ConvertFrom-Json -AsHashtable
        @($config.Keys) | Should -Be @('mcpServers')
        @($config.mcpServers.Keys) | Should -Be @('hve-squad-iq')
        @($config.mcpServers['hve-squad-iq'].Keys | Sort-Object) |
            Should -Be @('tools', 'type', 'url')
        $config.mcpServers['hve-squad-iq'].type | Should -BeExactly 'http'
        $config.mcpServers['hve-squad-iq'].url | Should -BeExactly 'https://squad-iq.invalid/mcp'
        @($config.mcpServers['hve-squad-iq'].tools) | Should -BeNullOrEmpty
        [Linq.Enumerable]::SequenceEqual(
            [IO.File]::ReadAllBytes((Join-Path $script:IqOptInRoot 'plugin.json')),
            [IO.File]::ReadAllBytes((Join-Path $script:IqOptInRoot '.github/plugin/plugin.json'))) |
            Should -BeTrue
        [Linq.Enumerable]::SequenceEqual(
            [IO.File]::ReadAllBytes((Join-Path $script:OutputRoot 'plugin.json')),
            [IO.File]::ReadAllBytes((Join-Path $script:IqOptInRoot 'plugin.json'))) |
            Should -BeTrue
        foreach ($hostName in @('vscode', 'cli', 'app')) {
            $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                    -PluginRoot $script:IqOptInRoot -HostName $hostName -AllowSquadIqTemplate 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because ($out -join "`n")
        }
        { Invoke-FakeIqHost -PluginRoot $script:IqOptInRoot } |
            Should -Throw '*Unexpected fake host network attempt*' -Because 'the fail-on-attempt fake detects an actual registration file'
        $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                -PluginRoot $script:IqOptInRoot -HostName cli 2>&1)
        $LASTEXITCODE | Should -Not -Be 0
        (Get-PlainPluginOutput -Lines $out) | Should -Match 'forbids bundled MCP'
    }

    It 'rejects malformed, secret-bearing, HTTP/local, endpoint and format substitutions' {
        $template = Join-Path $script:IqOptInRoot '.mcp.json'
        [byte[]]$original = [IO.File]::ReadAllBytes($template)
        $text = [Text.Encoding]::UTF8.GetString($original)
        $variants = @(
            @{ name = 'HTTP'; content = $text.Replace('https://', 'http://') },
            @{ name = 'local'; content = $text.Replace('squad-iq.invalid', 'localhost') },
            @{ name = 'endpoint'; content = $text.Replace('squad-iq.invalid', 'iq.example.com') },
            @{ name = 'secret'; content = $text.Replace('"tools": []', '"headers": {"Authorization": "Bearer test-secret"}, "tools": []') },
            @{ name = 'tools'; content = $text.Replace('"tools": []', '"tools": ["*"]') },
            @{ name = 'format'; content = $text.Replace('"mcpServers":', '"servers":') },
            @{ name = 'duplicate'; content = $text.Replace('"type": "http",', '"type": "http", "type": "sse",') },
            @{ name = 'schema'; content = $text.Replace('"mcpServers":', '"$schema": "https://example.invalid", "mcpServers":') }
        )
        try {
            foreach ($variant in $variants) {
                [byte[]]$tampered = [Text.Encoding]::UTF8.GetBytes($variant.content)
                { Assert-SquadIqMcpTemplate -Content $tampered } |
                    Should -Throw '*inert, secret-free Copilot-format*' -Because $variant.name
                [IO.File]::WriteAllBytes($template, $tampered)
                $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                        -PluginRoot $script:IqOptInRoot -HostName cli -AllowSquadIqTemplate 2>&1)
                $LASTEXITCODE | Should -Not -Be 0 -Because $variant.name
                (Get-PlainPluginOutput -Lines $out) | Should -Match 'inert, secret-free Copilot-format'
            }
        }
        finally { [IO.File]::WriteAllBytes($template, $original) }
    }

    It 'rejects unrelated MCP sidecars and manifest registration fields' {
        foreach ($name in @('.mcp.json', 'mcp.json')) {
            $stray = Join-Path $script:IqOptInRoot "skills/squad/$name"
            try {
                [IO.File]::WriteAllText($stray, '{}')
                $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                        -PluginRoot $script:IqOptInRoot -HostName cli -AllowSquadIqTemplate 2>&1)
                $LASTEXITCODE | Should -Not -Be 0
                (Get-PlainPluginOutput -Lines $out) | Should -Match 'forbids bundled MCP'
            }
            finally {
                if (Test-Path -LiteralPath $stray -PathType Leaf) {
                    [IO.File]::Delete($stray)
                }
            }
        }

        foreach ($field in @('mcpServers', '$schema')) {
            $rootManifest = Join-Path $script:IqOptInRoot 'plugin.json'
            $nestedManifest = Join-Path $script:IqOptInRoot '.github/plugin/plugin.json'
            [byte[]]$original = [IO.File]::ReadAllBytes($rootManifest)
            try {
                $manifest = [Text.Encoding]::UTF8.GetString($original) |
                    ConvertFrom-Json -AsHashtable
                $manifest[$field] = 'unexpected'
                $mutation = [Text.Encoding]::UTF8.GetBytes(($manifest | ConvertTo-Json -Depth 20) + "`n")
                [IO.File]::WriteAllBytes($rootManifest, $mutation)
                [IO.File]::WriteAllBytes($nestedManifest, $mutation)
                $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                        -PluginRoot $script:IqOptInRoot -HostName cli -AllowSquadIqTemplate 2>&1)
                $LASTEXITCODE | Should -Not -Be 0 -Because $field
                (Get-PlainPluginOutput -Lines $out) | Should -Match 'forbids legacy field'
            }
            finally {
                [IO.File]::WriteAllBytes($rootManifest, $original)
                [IO.File]::WriteAllBytes($nestedManifest, $original)
            }
        }

        $marketplacePath = Join-Path $script:IqOptInRoot '.github/plugin/marketplace.json'
        [byte[]]$marketplaceBytes = [IO.File]::ReadAllBytes($marketplacePath)
        try {
            $marketplace = [Text.Encoding]::UTF8.GetString($marketplaceBytes) | ConvertFrom-Json -AsHashtable
            $marketplace.plugins[0].mcpServers = @{ other = @{ type = 'http'; url = 'http://localhost/mcp' } }
            [IO.File]::WriteAllText($marketplacePath, ($marketplace | ConvertTo-Json -Depth 20))
            $out = @(& pwsh -NoProfile -File $script:HostContractScript `
                    -PluginRoot $script:IqOptInRoot -HostName cli -AllowSquadIqTemplate 2>&1)
            $LASTEXITCODE | Should -Not -Be 0
            (Get-PlainPluginOutput -Lines $out) | Should -Match 'forbids marketplace plugin field'
        }
        finally { [IO.File]::WriteAllBytes($marketplacePath, $marketplaceBytes) }
    }

    It 'refuses a changed or extra source template before creating output' {
        $source = Join-Path $TestDrive 'iq-invalid-source'
        $configDir = Join-Path $source 'scripts/plugin-config'
        New-Item -ItemType Directory -Path (Join-Path $source 'squad-src/.github') -Force | Out-Null
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $source 'apm.yml'), "version: 0.0.1`n")
        $template = Join-Path $configDir 'squad-iq.mcp.json'
        $outputRoot = Join-Path $TestDrive 'iq-rejected-output'
        Copy-Item -LiteralPath $script:IqTemplatePath -Destination $template
        try {
            [IO.File]::WriteAllText($template, '{"mcpServers":{"hve-squad-iq":{"type":"http","url":"http://localhost/mcp","tools":["*"]}}}')
            $out = @(& pwsh -NoProfile -File $script:BuildScript -SourceRoot $source `
                    -HveCoreRoot $script:HveCoreRoot -OutputRoot $outputRoot `
                    -AllowUnverifiedHveCoreSource -IncludeSquadIqTemplate 2>&1)
            $LASTEXITCODE | Should -Not -Be 0
            (Get-PlainPluginOutput -Lines $out) | Should -Match 'inert, secret-free Copilot-format'
            Test-Path -LiteralPath $outputRoot | Should -BeFalse

            Copy-Item -LiteralPath $script:IqTemplatePath -Destination $template -Force
            [IO.File]::WriteAllText((Join-Path $configDir 'unrelated.mcp.json'), '{}')
            $out = @(& pwsh -NoProfile -File $script:BuildScript -SourceRoot $source `
                    -HveCoreRoot $script:HveCoreRoot -OutputRoot $outputRoot `
                    -AllowUnverifiedHveCoreSource -IncludeSquadIqTemplate 2>&1)
            $LASTEXITCODE | Should -Not -Be 0
            (Get-PlainPluginOutput -Lines $out) |
                Should -Match 'permits only scripts/plugin-config/squad-iq.mcp.json'
            Test-Path -LiteralPath $outputRoot | Should -BeFalse
        }
        finally { Remove-Item -LiteralPath (Join-Path $configDir 'unrelated.mcp.json') -ErrorAction SilentlyContinue }
    }

    It 'keeps the release workflow and APM metadata free of IQ activation' {
        $release = Get-Content -LiteralPath (Join-Path $script:SourceRootResolved '.github/workflows/publish-plugin.yml') -Raw
        $apm = Get-Content -LiteralPath (Join-Path $script:SourceRootResolved 'apm.yml') -Raw
        $release | Should -Not -Match 'IncludeSquadIqTemplate|AllowSquadIqTemplate'
        $apm | Should -Not -Match 'squad-iq|mcpServers'
    }
}