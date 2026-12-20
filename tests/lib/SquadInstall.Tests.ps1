#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
#Requires -Version 7.4
# SPDX-License-Identifier: MIT

# Tests package overlays and dependency-install retry/error handling.
# AI cost: none; throttling and manifest errors are simulated fixture output, not live APM failures.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'SquadInstall.psm1') -Force
    function Write-InstallFixture([string]$Root, [string]$Path, [string]$Value = 'fixture') {
        $Full = Join-Path $Root $Path
        New-Item -ItemType Directory -Path (Split-Path $Full -Parent) -Force | Out-Null
        Set-Content -LiteralPath $Full -Value $Value
    }
}

Describe 'Selected-source replacement' {
    It 'removes deleted legacy squad content and old native references while preserving dependencies' {
        $Install = Join-Path $TestDrive 'legacy'
        foreach ($Path in @(
            '.github/agents/squad-deleted.agent.md', '.github/agents/squad-renamed.agent.md',
            '.github/prompts/squad.prompt.md', '.github/instructions/squad-removed.instructions.md',
            '.github/instructions/pptx-brand-template.instructions.md',
            '.agents/skills/squad/references/deleted.md',
            '.agents/skills/squad/references/rules/squad-deleted.md',
            '.agents/skills/python-diagrams/deleted.txt'
        )) { Write-InstallFixture $Install $Path }
        $Dependencies = @('.github/agents/brd-builder.agent.md', '.github/instructions/retained.instructions.md', '.agents/skills/requirements-author/SKILL.md')
        foreach ($Path in $Dependencies) { Write-InstallFixture $Install $Path 'dependency bytes' }
        $Source = Join-Path $TestDrive 'selected'
        Write-InstallFixture $Source '.github/agents/squad/squad-new-name.agent.md' 'selected agent'
        Write-InstallFixture $Source '.github/skills/squad/SKILL.md' 'selected skill'
        Copy-SquadSource -From $Source -To $Install
        Test-Path (Join-Path $Install '.github/agents/squad-deleted.agent.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.github/agents/squad-renamed.agent.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.github/prompts/squad.prompt.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.github/instructions/squad-removed.instructions.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.github/instructions/pptx-brand-template.instructions.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.agents/skills/squad/references/deleted.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.agents/skills/squad/references/rules/squad-deleted.md') | Should -BeFalse
        Test-Path (Join-Path $Install '.agents/skills/python-diagrams') | Should -BeFalse
        Get-Content (Join-Path $Install '.github/agents/squad-new-name.agent.md') | Should -Be 'selected agent'
        foreach ($Path in $Dependencies) { Get-Content (Join-Path $Install $Path) | Should -Be 'dependency bytes' }
    }

    Describe 'PKG-16 Source-mode failure tolerance' {
        BeforeEach {
            $script:Source = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:AgentPath = 'squad-src/.github/agents/squad/squad-coach.agent.md'
            $script:PromptPath = 'squad-src/.github/prompts/squad/squad-coach.prompt.md'
            Write-InstallFixture $script:Source 'apm.yml' "name: hve-squad`nversion: 1.0.0"
            Write-InstallFixture $script:Source $script:AgentPath 'selected Coach agent'
            Write-InstallFixture $script:Source $script:PromptPath 'selected Coach prompt'
            $script:Destination = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        }

        It 'overlays an agent and prompt sharing a package slug after both missing-path failures' {
            $diagnostics = @(
                '+- hve-squad-squad-coach -- Failed to download dependency'
                'microsoft/hve-squad: Failed to download virtual package: File not found:'
                "$script:AgentPath in microsoft/hve-squad"
                "+- hve-squad-squad-coach -- File '$script:PromptPath' not found after git sparse checkout"
            )
            # The reinstall without the withheld self-references succeeds, as APM's does.
            $install = { param($InstallArgs, $Target, $Attempt) [pscustomobject]@{ ExitCode = [int]($Attempt -eq 1); Output = $diagnostics } }.GetNewClosure()
            $result = Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install
            $result.Mode | Should -BeExactly 'Source'
            Get-Content -LiteralPath (Join-Path $result.Root '.github/agents/squad-coach.agent.md') |
                Should -BeExactly 'selected Coach agent'
            Get-Content -LiteralPath (Join-Path $result.Root '.github/prompts/squad-coach.prompt.md') |
                Should -BeExactly 'selected Coach prompt'
        }

        It 'overlays a PR-added skill after the APM subdirectory diagnostic' {
            $skillPath = 'squad-src/.github/skills/squad-learning-review'
            Write-InstallFixture $script:Source "$skillPath/SKILL.md" 'selected review skill'
            $diagnostics = @(
                "+- hve-squad-squad-learning-review -- Failed to download dependency microsoft/hve-squad: Subdirectory '$skillPath' not found in repository"
            )
            # The reinstall without the withheld self-references succeeds, as APM's does.
            $install = { param($InstallArgs, $Target, $Attempt) [pscustomobject]@{ ExitCode = [int]($Attempt -eq 1); Output = $diagnostics } }.GetNewClosure()
            $result = Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install
            $result.Mode | Should -BeExactly 'Source'
            Get-Content -LiteralPath (Join-Path $result.Root '.agents/skills/squad-learning-review/SKILL.md') |
                Should -BeExactly 'selected review skill'
        }

        It 'reinstalls without the supplied self-references when APM integrates nothing after a failure' {
            $skillPath = 'squad-src/.github/skills/squad-learning-review'
            Write-InstallFixture $script:Source "$skillPath/SKILL.md" 'selected review skill'
            Set-Content -LiteralPath (Join-Path $script:Source 'apm.yml') -Value @(
                'name: hve-squad'
                'dependencies:'
                '  apm:'
                '    - microsoft/hve-core/.github/agents/code-review.agent.md#abcdef1234567890abcdef1234567890abcdef12'
                "    - microsoft/hve-squad/$script:AgentPath"
                "    - git: microsoft/hve-squad/$script:PromptPath"
                '      alias: hve-squad-squad-coach.prompt'
                "    - microsoft/hve-squad/$skillPath"
                '  mcp: []'
            )
            $sourceManifest = Get-Content -LiteralPath (Join-Path $script:Source 'apm.yml') -Raw
            $diagnostics = @(
                "+- hve-squad-squad-coach.prompt -- File '$script:PromptPath' not found after git sparse checkout"
                "+- hve-squad-squad-learning-review -- Failed to download dependency microsoft/hve-squad: Subdirectory '$skillPath' not found in repository"
            )
            $manifests = [System.Collections.Generic.List[string]]::new()
            $install = {
                param($InstallArgs, $Target, $Attempt)
                $manifests.Add((Get-Content -LiteralPath 'apm.yml' -Raw))
                if ($Attempt -eq 1) { [pscustomobject]@{ ExitCode = 1; Output = $diagnostics } }
                else { [pscustomobject]@{ ExitCode = 0; Output = @('installed') } }
            }.GetNewClosure()
            $result = Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install
            $manifests.Count | Should -Be 2
            $manifests[0] | Should -BeExactly $sourceManifest
            $manifests[1] | Should -Not -Match 'squad-learning-review|squad-coach\.prompt'
            $manifests[1] | Should -Match ([regex]::Escape("    - microsoft/hve-squad/$script:AgentPath"))
            $manifests[1] | Should -Match ([regex]::Escape('code-review.agent.md#abcdef1234567890abcdef1234567890abcdef12'))
            $manifests[1] | Should -Match '(?m)^  mcp: \[\]\r?$'
            Get-Content -LiteralPath (Join-Path $result.Root 'apm.yml') -Raw | Should -BeExactly $sourceManifest
            Get-Content -LiteralPath (Join-Path $result.Root '.agents/skills/squad-learning-review/SKILL.md') |
                Should -BeExactly 'selected review skill'
        }

        It 'fails when the reinstall still fails after withholding the supplied self-references' {
            $skillPath = 'squad-src/.github/skills/squad-learning-review'
            Write-InstallFixture $script:Source "$skillPath/SKILL.md" 'selected review skill'
            $diagnostics = @(
                "+- hve-squad-squad-learning-review -- Failed to download dependency microsoft/hve-squad: Subdirectory '$skillPath' not found in repository"
            )
            $install = {
                param($InstallArgs, $Target, $Attempt)
                if ($Attempt -eq 1) { [pscustomobject]@{ ExitCode = 1; Output = $diagnostics } }
                else { [pscustomobject]@{ ExitCode = 1; Output = @('[x] Lockfile write refused.') } }
            }.GetNewClosure()
            { Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install } |
                Should -Throw '*still failed after withholding*'
        }

        It 'rejects a separate unexplained dependency failure even beside tolerated self-references' {
            $diagnostics = @(
                "+- hve-squad-squad-coach -- File not found: $script:AgentPath in microsoft/hve-squad"
                '+- hve-core-other -- Authentication failed'
            )
            $install = { param($InstallArgs, $Target, $Attempt) [pscustomobject]@{ ExitCode = 1; Output = $diagnostics } }.GetNewClosure()
            { Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install } |
                Should -Throw '*Unexplained failure for hve-core-other*'
        }

        It 'rejects a failed dependency path the selected overlay does not supply' {
            $diagnostics = @("+- hve-squad-missing -- File not found: squad-src/.github/agents/squad/missing.agent.md in microsoft/hve-squad")
            $install = { param($InstallArgs, $Target, $Attempt) [pscustomobject]@{ ExitCode = 1; Output = $diagnostics } }.GetNewClosure()
            { Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install } |
                Should -Throw '*Not explained by the working copy*'
        }

        It 'does not tolerate missing content outside the squad overlay' {
            Write-InstallFixture $script:Source 'other/agent.md'
            $diagnostics = @('+- external-agent -- File not found: other/agent.md in external/package')
            $install = { param($InstallArgs, $Target, $Attempt) [pscustomobject]@{ ExitCode = 1; Output = $diagnostics } }.GetNewClosure()
            { Install-SquadPackage -SourceRoot $script:Source -Destination $script:Destination -InstallCommand $install } |
                Should -Throw '*Not explained by the working copy*'
        }

        It 'keeps published-ref installation failures fatal' {
            $diagnostics = @("+- hve-squad-squad-coach -- File not found: $script:AgentPath in microsoft/hve-squad")
            $install = { param($InstallArgs, $Target, $Attempt) [pscustomobject]@{ ExitCode = 1; Output = $diagnostics } }.GetNewClosure()
            { Install-SquadPackage -Ref main -Destination $script:Destination -InstallCommand $install } |
                Should -Throw '*apm install failed*'
        }
    }

    Describe 'PR-head self-reference provisioning' {
        It 'pins a PR-added Setup agent and prompt to the verified head without changing the package version' {
            $source = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $manifest = Join-Path $source 'apm.yml'
            $ref = '1234567890abcdef1234567890abcdef12345678'
            New-Item -ItemType Directory -Path $source -Force | Out-Null
            Set-Content -LiteralPath $manifest -Value @(
                'name: hve-squad'
                'version: 0.22.0'
                'dependencies:'
                '  apm:'
                '    - microsoft/hve-core/.github/agents/code-review.agent.md#abcdef1234567890abcdef1234567890abcdef12'
                '    - microsoft/hve-squad/squad-src/.github/agents/squad/squad-connection-setup.agent.md'
                '    - git: microsoft/hve-squad/squad-src/.github/prompts/squad/squad-connection-setup.prompt.md'
                '      alias: hve-squad-squad-connection-setup.prompt'
            )
            & (Join-Path $PSScriptRoot '../../scripts/Set-SquadSelfRefPin.ps1') -ApmFile $manifest -Ref $ref
            $pinned = Get-Content -LiteralPath $manifest -Raw
            $pinned | Should -Match ([regex]::Escape("squad-connection-setup.agent.md#$ref"))
            $pinned | Should -Match ([regex]::Escape("squad-connection-setup.prompt.md#$ref"))
            $pinned | Should -Match '(?m)^version: 0\.22\.0\r?$'
            $pinned | Should -Match 'microsoft/hve-core/.github/agents/code-review\.agent\.md#abcdef1234567890abcdef1234567890abcdef12'
            $pinned | Should -Match '(?m)^      alias: hve-squad-squad-connection-setup\.prompt\r?$'
            & (Join-Path $PSScriptRoot '../../scripts/Set-SquadSelfRefPin.ps1') -ApmFile $manifest -Ref $ref
            Get-Content -LiteralPath $manifest -Raw | Should -BeExactly $pinned
        }
    }

    It 'tracks renamed nonreserved package paths across prepared overlays' {
        $Install = Join-Path $TestDrive 'prepared'
        $Older = Join-Path $TestDrive 'older-source'; $Selected = Join-Path $TestDrive 'newer-source'
        Write-InstallFixture $Older '.github/agents/custom/old.agent.md'
        Write-InstallFixture $Older '.github/instructions/custom/old.instructions.md'
        Write-InstallFixture $Older '.github/skills/old-skill/references/deleted.md'
        Copy-SquadSource -From $Older -To $Install
        Write-InstallFixture $Selected '.github/agents/custom/new.agent.md'
        Write-InstallFixture $Selected '.github/skills/new-skill/SKILL.md'
        Copy-SquadSource -From $Selected -To $Install
        foreach ($Path in @('.github/agents/old.agent.md', '.github/instructions/old.instructions.md', '.agents/skills/old-skill')) {
            Test-Path (Join-Path $Install $Path) | Should -BeFalse
        }
        Test-Path (Join-Path $Install '.github/agents/new.agent.md') | Should -BeTrue
        Test-Path (Join-Path $Install '.agents/skills/new-skill/SKILL.md') | Should -BeTrue
    }

    It 'rewrites squad instruction citations inside python-diagrams Markdown during NativeCli preparation' {
        $Repo = Join-Path $TestDrive 'native-cli-repo'
        $Source = Join-Path $Repo 'squad-src'
        $Install = Join-Path $TestDrive 'native-cli-install'
        $scripts = New-Item -ItemType Directory -Path (Join-Path $Repo 'scripts') -Force
        foreach ($name in @('Build-SquadPlugin.ps1', 'Assert-SquadIqMcpTemplate.ps1')) {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot "../../scripts/$name") -Destination (Join-Path $scripts.FullName $name) -Force
        }
        Write-InstallFixture $Repo 'apm.yml' "name: hve-squad`nversion: 1.0.0"
        Write-InstallFixture $Source '.github/agents/squad/squad-azure-architect.agent.md' '# Architect'
        Write-InstallFixture $Source '.github/instructions/squad/squad-floor.instructions.md' "---`ndescription: floor`napplyTo: '**'`n---`n# Floor`n"
        Write-InstallFixture $Source '.github/instructions/squad/squad-mcp-capability.instructions.md' "---`ndescription: mcp`napplyTo: '**'`n---`n# MCP`n"
        Write-InstallFixture $Source '.github/skills/squad/SKILL.md' '# Squad'
        Write-InstallFixture $Source '.github/skills/python-diagrams/SKILL.md' 'Routed by `.github/instructions/squad/squad-mcp-capability.instructions.md`.'
        Write-InstallFixture $Source '.github/skills/python-diagrams/scripts/diagram.py' '# diagram'
        Write-InstallFixture $Source '.github/skills/python-diagrams/scripts/__pycache__/diagram.cpython-312.pyc' 'bytecode'
        Write-InstallFixture $Source '.github/skills/python-diagrams/scripts/stale.pyo' 'bytecode'
        Write-InstallFixture $Source '.github/skills/python-diagrams/scripts/native.pyd' 'bytecode'
        Copy-SquadSource -From $Source -To $Install -NativeCli
        $rewritten = Get-Content -LiteralPath (Join-Path $Install '.agents/skills/python-diagrams/SKILL.md') -Raw
        $rewritten | Should -Match '\.agents/skills/squad/references/rules/squad-mcp-capability\.md'
        $rewritten | Should -Not -Match '\.github/instructions/squad/'
        Test-Path -LiteralPath (Join-Path $Install '.agents/skills/python-diagrams/scripts/diagram.py') | Should -BeTrue
        @(Get-ChildItem -LiteralPath (Join-Path $Install '.agents/skills/python-diagrams') -Recurse -File -Include '*.pyc', '*.pyo', '*.pyd' -Force) |
            Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath (Join-Path $Install '.agents/skills/python-diagrams') -Recurse -Directory -Filter '__pycache__' -Force) |
            Should -BeNullOrEmpty
    }
}
