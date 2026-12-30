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
    $script:SourceRootResolved = (Resolve-Path -LiteralPath $SourceRoot).Path
    $script:StudioRoot = Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/extensions/hve-squad-studio'
    $script:InstallerScript = Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad/scripts/Install-SquadStudioExtension.ps1'
    $script:NodeTestPaths = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'squad-studio') -Filter '*.test.mjs' -File | ForEach-Object FullName)
    $script:PwshExe = (Get-Process -Id $PID).Path
}

Describe 'STUDIO-01 HVE Squad Studio canvas package, branding, and bootstrap' {
    It 'ships required canvas files and manifest under the squad skill' {
        foreach ($rel in @(
                'copilot-extension.json'
                'extension.mjs'
                'README.md'
                'lib/catalog.mjs'
                'lib/markdown.mjs'
                'lib/mission-routes.mjs'
                'lib/mission-workspace.mjs'
                'lib/native-actions.mjs'
                'lib/review-reader.mjs'
                'lib/scenarios.mjs'
                'lib/server.mjs'
                'lib/session-bridge.mjs'
                'lib/squad-initializer.mjs'
                'lib/state-reader.mjs'
                'lib/store.mjs'
                'lib/telemetry-reader.mjs'
                'lib/workspace-files.mjs'
                'ui/index.html'
                'ui/styles.css'
                'ui/app.mjs'
                'ui/mission-control.css'
                'ui/mission-control.mjs'
            )) {
            Test-Path -LiteralPath (Join-Path $script:StudioRoot $rel) -PathType Leaf |
                Should -BeTrue -Because "missing HVE Squad Studio file: $rel"
        }

        $extManifest = Get-Content -LiteralPath (Join-Path $script:StudioRoot 'copilot-extension.json') -Raw | ConvertFrom-Json
        $extManifest.name | Should -BeExactly 'hve-squad-studio'
        $extManifest.version | Should -Be 1
    }

    It 'uses HVE Squad product branding across UI chrome and avoids bare Squad Studio naming' {
        $html = Get-Content -LiteralPath (Join-Path $script:StudioRoot 'ui/index.html') -Raw
        $entry = Get-Content -LiteralPath (Join-Path $script:StudioRoot 'extension.mjs') -Raw
        $html | Should -Match 'HVE Squad Studio'
        $html | Should -Match 'Start with HVE Squad'
        $html | Should -Match 'Your Chosen Squad'
        $entry | Should -Match "displayName:\s*'HVE Squad Studio'"
        $html | Should -Not -Match '(?<!HVE )Squad Studio'
    }

    It 'keeps the agent-visible canvas declaration free of Mission Control additions' {
        $entry = Get-Content -LiteralPath (Join-Path $script:StudioRoot 'extension.mjs') -Raw
        ([regex]::Matches($entry, "(?m)^\s{12}name: '([a-z_]+)',") | ForEach-Object { $_.Groups[1].Value }) |
            Should -Be @('get_studio_state', 'set_view', 'prefill_goal', 'update_preferences')
        $entry | Should -Not -Match 'mission|workspaceMode'
    }

    It 'materializes repository and user extension copies and detects drift with -Check' {
        $consumerRepo = Join-Path $TestDrive 'consumer-repo'
        $userHome = Join-Path $TestDrive 'copilot-home'
        New-Item -ItemType Directory -Path $consumerRepo, $userHome -Force | Out-Null

        # Core canvases are composed from a download, so this network-free drift test skips them.
        $repoInstallRaw = & $script:PwshExe -NoProfile -File $script:InstallerScript -Scope repository -RepoRoot $consumerRepo -SkipCoreCanvases 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $repoInstallRaw
        $repoInstall = $repoInstallRaw | ConvertFrom-Json
        $repoInstall.status | Should -BeExactly 'installed'
        Test-Path -LiteralPath (Join-Path $consumerRepo '.github/extensions/hve-squad-studio/extension.mjs') -PathType Leaf |
            Should -BeTrue

        $checkCleanRaw = & $script:PwshExe -NoProfile -File $script:InstallerScript -Scope repository -RepoRoot $consumerRepo -SkipCoreCanvases -Check 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $checkCleanRaw
        ($checkCleanRaw | ConvertFrom-Json).status | Should -BeExactly 'up-to-date'

        Add-Content -LiteralPath (Join-Path $consumerRepo '.github/extensions/hve-squad-studio/README.md') -Value "`ndrift"
        $checkDriftRaw = & $script:PwshExe -NoProfile -File $script:InstallerScript -Scope repository -RepoRoot $consumerRepo -SkipCoreCanvases -Check 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 2 -Because $checkDriftRaw
        ($checkDriftRaw | ConvertFrom-Json).status | Should -BeExactly 'drift-detected'

        $userInstallRaw = & $script:PwshExe -NoProfile -File $script:InstallerScript -Scope user -CopilotHome $userHome -SkipCoreCanvases 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $userInstallRaw
        Test-Path -LiteralPath (Join-Path $userHome 'extensions/hve-squad-studio/extension.mjs') -PathType Leaf |
            Should -BeTrue
    }

    It 'locks the core canvases to the hve-core commit that apm.yml pins' {
        $lock = Get-Content -LiteralPath (Join-Path $script:StudioRoot 'hve-core.lock.json') -Raw | ConvertFrom-Json
        $pins = [regex]::Matches(
            (Get-Content -LiteralPath (Join-Path $script:SourceRootResolved 'apm.yml') -Raw),
            '(?m)^\s*-\s*microsoft/hve-core/\S+#([0-9a-f]{40})\s*$'
        ) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        @($pins) | Should -Be @($lock.commit)
    }

    It 'composes the locked core canvases with their license and detects tampering' {
        $core = Join-Path $TestDrive 'fixture-core'
        $extension = Join-Path $core 'plugins/base/extensions/demo'
        $skill = Join-Path $TestDrive 'skill-copy'
        New-Item -ItemType Directory -Path (Join-Path $extension 'lib'), (Join-Path $skill 'scripts'), (Join-Path $skill 'references'), (Join-Path $skill 'extensions') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $extension 'extension.mjs') -Value "import { joinSession } from '@github/copilot-sdk/extension';`nimport './lib/x.mjs';"
        Set-Content -LiteralPath (Join-Path $extension 'lib/x.mjs') -Value 'export const x = 1;'
        Set-Content -LiteralPath (Join-Path $core 'LICENSE') -Value 'MIT License fixture'
        $source = Join-Path $script:SourceRootResolved 'squad-src/.github/skills/squad'
        foreach ($name in @('Install-SquadStudioExtension.ps1', 'SquadStudioCore.psm1')) {
            Copy-Item -LiteralPath (Join-Path $source "scripts/$name") -Destination (Join-Path $skill 'scripts')
        }
        Copy-Item -LiteralPath (Join-Path $source 'references/role-charters.json') -Destination (Join-Path $skill 'references')
        Copy-Item -LiteralPath $script:StudioRoot -Destination (Join-Path $skill 'extensions') -Recurse
        Import-Module (Join-Path $skill 'scripts/SquadStudioCore.psm1') -Force
        $lock = New-SquadCoreCanvasLock -HveCoreRoot $core -Commit ('a' * 40) -Extensions 'plugins/base/extensions/demo'
        $lock | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $skill 'extensions/hve-squad-studio/hve-core.lock.json')

        $installer = Join-Path $skill 'scripts/Install-SquadStudioExtension.ps1'
        $repo = Join-Path $TestDrive 'canvas-consumer'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        $installRaw = & $script:PwshExe -NoProfile -File $installer -Scope repository -RepoRoot $repo -HveCoreRoot $core 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $installRaw
        ($installRaw | ConvertFrom-Json).coreCanvases | Should -BeExactly 'composed from hve-core@aaaaaaa'

        $studio = Join-Path $repo '.github/extensions/hve-squad-studio'
        $canvas = Join-Path $studio 'hve-core/extensions/demo/canvas.mjs'
        Get-Content -LiteralPath $canvas -Raw | Should -Match "from '\.\./\.\./\.\./lib/core-canvas-sdk\.mjs';"
        Join-Path $studio 'hve-core/LICENSE' | Should -Exist
        Join-Path $studio 'role-charters.json' | Should -Exist

        $clean = & $script:PwshExe -NoProfile -File $installer -Scope repository -RepoRoot $repo -Check 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $clean
        Add-Content -LiteralPath (Join-Path $studio 'hve-core/extensions/demo/lib/x.mjs') -Value 'export const y = 2;'
        $drift = & $script:PwshExe -NoProfile -File $installer -Scope repository -RepoRoot $repo -Check 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 2 -Because $drift
        ($drift | ConvertFrom-Json).missingOrChanged | Should -Contain 'hve-core/extensions/demo/lib/x.mjs'
    }

    It 'passes the Node unit and loopback server test suites' {
        $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
        if (-not $nodeCmd) {
            Set-ItResult -Skipped -Because 'Node.js is not installed on this runner'
            return
        }
        $out = & $nodeCmd.Source --test @script:NodeTestPaths 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $out
    }
}
