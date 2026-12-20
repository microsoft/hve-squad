#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# False positive: $SourceRoot is read inside BeforeDiscovery and BeforeAll, which
# PSScriptAnalyzer treats as scopes unrelated to the param block.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Read inside Pester BeforeDiscovery and BeforeAll blocks.')]
param(
    [Parameter(Mandatory)]
    [string]$SourceRoot
)

# PKG-11 closes the gap between authoring a file and shipping it. A squad artifact that
# is not named in apm.yml is invisible to every consumer, and nothing else in Tier 0 can
# see it: the installed tree simply never contains the file, so there is no failure to
# observe - only a capability that silently does not exist.
BeforeDiscovery {
    $squadSrc = Join-Path $SourceRoot 'squad-src/.github'
    $manifest = Get-Content -LiteralPath (Join-Path $SourceRoot 'apm.yml') -Raw

    $script:DeclarableFiles = @(
        foreach ($kind in 'agents', 'prompts', 'instructions') {
            $directory = Join-Path $squadSrc $kind
            if (-not (Test-Path -LiteralPath $directory)) { continue }

            foreach ($file in Get-ChildItem -LiteralPath $directory -Recurse -File -Filter '*.md') {
                $relative = $file.FullName.Substring($SourceRoot.Length).TrimStart('\', '/') -replace '\\', '/'
                @{
                    Relative = $relative
                    Declared = $manifest -match [regex]::Escape("/$relative")
                }
            }
        }
    )

    $script:DeclarableSkills = @(
        $skillRoot = Join-Path $squadSrc 'skills'
        if (Test-Path -LiteralPath $skillRoot) {
            foreach ($skill in Get-ChildItem -LiteralPath $skillRoot -Directory) {
                $relative = "squad-src/.github/skills/$($skill.Name)"
                @{
                    Relative = $relative
                    Declared = $manifest -match [regex]::Escape("/$relative")
                }
            }
        }
    )
}

BeforeAll {
    . (Join-Path $SourceRoot 'scripts/Update-ApmDependencies.ps1')
}

Describe 'APM virtual package directory collisions' {
    It 'aliases companion artifacts without renaming agents, skills, or changing pins' {
        $path = Join-Path $TestDrive 'apm.yml'
        Set-Content -LiteralPath $path -Value "name: fixture`ndependencies:`n  apm: []`n  mcp: []"
        $dependencies = @(
            'microsoft/hve-core/.github/agents/review.agent.md#core-pin'
            'microsoft/hve-core/.github/instructions/review.instructions.md#core-pin'
            'microsoft/hve-core/.github/skills/review#core-pin'
            'microsoft/hve-squad/squad-src/.github/agents/squad-coach.agent.md#squad-pin'
            'microsoft/hve-squad/squad-src/.github/prompts/squad-coach.prompt.md#squad-pin'
            'microsoft/hve-squad/squad-src/.github/instructions/standalone.instructions.md'
        )
        Update-ApmDependencyList -Path $path -Dependencies $dependencies
        $manifest = Get-Content -LiteralPath $path -Raw
        $manifest | Should -Match '    - git: microsoft/hve-core/\.github/instructions/review\.instructions\.md#core-pin\r?\n      alias: hve-core-review\.instructions'
        $manifest | Should -Match '    - git: microsoft/hve-squad/squad-src/\.github/prompts/squad-coach\.prompt\.md#squad-pin\r?\n      alias: hve-squad-squad-coach\.prompt'
        foreach ($dependency in $dependencies | Where-Object { $_ -notmatch '/(instructions/review|prompts/squad-coach)' }) {
            $manifest | Should -Match ([regex]::Escape("    - $dependency"))
        }
        $manifest | Should -Match '  mcp: \[\]'
        Update-ApmDependencyList -Path $path -Dependencies $dependencies
        Get-Content -LiteralPath $path -Raw | Should -BeExactly $manifest
    }

    It 'rejects ambiguous aliases instead of emitting colliding directories' {
        $path = Join-Path $TestDrive 'ambiguous.yml'
        Set-Content -LiteralPath $path -Value "dependencies:`n  apm: []"
        $dependencies = @(
            'microsoft/hve-core/.github/agents/review.agent.md'
            'microsoft/hve-core/.github/instructions/one/review.instructions.md'
            'microsoft/hve-core/.github/instructions/two/review.instructions.md'
        )
        { Update-ApmDependencyList -Path $path -Dependencies $dependencies } |
            Should -Throw "*Duplicate APM dependency alias*"
        Get-Content -LiteralPath $path -Raw | Should -Not -Match 'alias:'
    }
}

Describe 'PKG-11 Every squad artifact is declared in apm.yml' {
    # -ForEach is evaluated during discovery, which is the only scope that can see the
    # enumeration above.
    It 'finds squad source to check' -ForEach @(@{ Found = @($script:DeclarableFiles).Count }) {
        $Found | Should -BeGreaterThan 0 -Because 'an empty source tree means this suite is pointed at the wrong root'
    }

    It '<Relative> is declared' -ForEach $script:DeclarableFiles {
        $Declared | Should -BeTrue -Because 'an artifact missing from the manifest is authored but never shipped, and no consumer can tell'
    }

    It 'skill <Relative> is declared' -ForEach $script:DeclarableSkills {
        $Declared | Should -BeTrue -Because 'an undeclared skill directory never reaches a consumer'
    }

    It 'declares python-diagrams in apm.yml and ships its declarative contract payload without raw icon assets' {
        $pythonDiagramsRoot = Join-Path $SourceRoot 'squad-src/.github/skills/python-diagrams'
        Test-Path -LiteralPath (Join-Path $pythonDiagramsRoot 'config/azure-diagram-v1.schema.json') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $pythonDiagramsRoot 'scripts/diagram.py') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $pythonDiagramsRoot 'templates/app-service/diagram-index.json') -PathType Leaf | Should -BeTrue
        @(Get-ChildItem -LiteralPath $pythonDiagramsRoot -Recurse -File -Include '*.svg', '*.png', '*.zip') |
            Should -BeNullOrEmpty -Because 'the package must ship zero raw, converted, or generated icon assets'
    }
}
