#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# AI cost: none. Local files only; never runs git, APM or a provider client.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Read inside Pester BeforeAll scope.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'Creates only isolated Pester TestDrive fixtures.')]
param([Parameter(Mandatory)][string]$SourceRoot)

BeforeAll {
    $script:Scaffold = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/Initialize-SquadLearningsRepo.ps1'
    $script:Packaged = Join-Path $SourceRoot 'squad-src/.github/skills/squad/templates/tenant-squad-learnings'
    $script:Published = Join-Path $SourceRoot 'docs/templates/tenant-squad-learnings'
    $script:Files = @(
        'README.md'
        'LICENSE.TXT'
        'plugin.json'
        '.github/plugin/plugin.json'
        '.github/plugin/marketplace.json'
        'apm.yml'
        'squad-src/.github/skills/squad-learnings-tenant/SKILL.md'
        'squad-src/.github/skills/squad-learnings-tenant/tenant-learnings.md'
        'squad-src/.github/skills/squad-learnings-tenant/learnings/entries/.gitkeep'
    )

    function New-Destination {
        $directory = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($directory)
        $directory
    }

    function Invoke-Scaffold {
        param([string]$Destination)
        $output = & pwsh -NoProfile -File $script:Scaffold -DestinationRoot $Destination 2>&1 |
            Out-String
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
    }

    function Get-RelativeFilePath {
        param([string]$Root)
        @(
            Get-ChildItem -LiteralPath $Root -File -Force -Recurse |
                ForEach-Object { [IO.Path]::GetRelativePath($Root, $_.FullName) -replace '\\', '/' } |
                Sort-Object
        )
    }
}

Describe 'Optional dual-format tenant learnings scaffold (P02-T02)' -Tag 'Unit' {
    It 'creates exactly one independent, empty and offline package in an existing local directory' {
        $destination = New-Destination
        $result = Invoke-Scaffold -Destination $destination
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $receipt = $result.Output | ConvertFrom-Json
        $receipt.status | Should -Be 'completed'
        @($receipt.created).Count | Should -Be $script:Files.Count
        @($receipt.unchanged).Count | Should -Be 0
        (Get-RelativeFilePath -Root $destination) | Should -Be ($script:Files | Sort-Object)

        $skillRoot = Join-Path $destination 'squad-src/.github/skills/squad-learnings-tenant'
        @(Get-ChildItem -LiteralPath (Join-Path $skillRoot 'learnings/entries') -File -Force).Name |
            Should -Be @('.gitkeep')
        Test-Path -LiteralPath (Join-Path $destination 'learning-settings.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $destination '.mcp.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $destination 'mcp.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $skillRoot 'learnings/index.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $skillRoot 'learnings/provenance.json') | Should -BeFalse
        [IO.File]::ReadAllText((Join-Path $skillRoot 'tenant-learnings.md')) |
            Should -Not -Match '(?m)^\| TL-001 \|'
        (Get-Content -LiteralPath (Join-Path $destination 'README.md') -Raw) |
            Should -Match 'Ordinary HVE Squad installation and local-only Learn need neither'
        (Get-Content -LiteralPath (Join-Path $destination 'README.md') -Raw) |
            Should -Match '(?s)\*\*Preview status:\*\*.*pending local-learning foundation'
        (Get-Content -LiteralPath (Join-Path $destination 'README.md') -Raw) |
            Should -Match 'cross-checked pair'
    }

    It 'leaves identical files and unrelated user content untouched on rerun' {
        $destination = New-Destination
        $unrelated = Join-Path $destination 'notes.txt'
        [IO.File]::WriteAllText($unrelated, 'private user notes')
        $first = Invoke-Scaffold -Destination $destination
        $first.ExitCode | Should -Be 0 -Because $first.Output
        $entry = Join-Path $destination 'squad-src/.github/skills/squad-learnings-tenant/learnings/entries/my-rule.md'
        [IO.File]::WriteAllText($entry, 'user-owned entry')
        $manifest = Join-Path $destination 'plugin.json'
        $before = [IO.File]::GetLastWriteTimeUtc($manifest)
        $again = Invoke-Scaffold -Destination $destination
        $again.ExitCode | Should -Be 0 -Because $again.Output
        $receipt = $again.Output | ConvertFrom-Json
        @($receipt.created).Count | Should -Be 0
        @($receipt.unchanged).Count | Should -Be $script:Files.Count
        [IO.File]::GetLastWriteTimeUtc($manifest) | Should -Be $before
        [IO.File]::ReadAllText($entry) | Should -BeExactly 'user-owned entry'
        [IO.File]::ReadAllText($unrelated) | Should -BeExactly 'private user notes'
    }

    It 'rejects conflicting user file bytes before writing any scaffold file' {
        foreach ($collision in @('plugin.json', '.github/plugin/marketplace.json')) {
            $destination = New-Destination
            $target = Join-Path $destination $collision
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            [IO.File]::WriteAllText($target, 'user version')
            $result = Invoke-Scaffold -Destination $destination
            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'conflicts with existing user file'
            [IO.File]::ReadAllText($target) | Should -BeExactly 'user version'
            Test-Path -LiteralPath (Join-Path $destination 'README.md') | Should -BeFalse
        }
    }

    It 'rejects an intermediate file collision and invalid destinations without changing them' {
        $destination = New-Destination
        $block = Join-Path $destination '.github'
        [IO.File]::WriteAllText($block, 'original')
        $result = Invoke-Scaffold -Destination $destination
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'directory conflicts with existing file'
        [IO.File]::ReadAllText($block) | Should -BeExactly 'original'
        Test-Path -LiteralPath (Join-Path $destination 'README.md') | Should -BeFalse

        foreach ($bad in @('relative', (Join-Path $TestDrive 'missing'), $script:Packaged)) {
            $refused = Invoke-Scaffold -Destination $bad
            $refused.ExitCode | Should -Not -Be 0
        }
        if ($IsWindows) {
            $refused = Invoke-Scaffold -Destination '\\server.invalid\share\learn'
            $refused.ExitCode | Should -Not -Be 0
            $refused.Output | Should -Match 'not UNC'
        }
    }

    It 'refuses a linked generated directory rather than writing outside the destination' {
        $destination = New-Destination
        $outside = New-Destination
        $link = Join-Path $destination '.github'
        try {
            $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
            $null = New-Item -ItemType $type -Path $link -Target $outside -ErrorAction Stop
        }
        catch {
            Set-ItResult -Skipped -Because "Local link fixture unavailable: $($_.Exception.Message)"
            return
        }
        try {
            $result = Invoke-Scaffold -Destination $destination
            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'Linked path component refused'
            Test-Path -LiteralPath (Join-Path $outside 'plugin/plugin.json') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $destination 'README.md') | Should -BeFalse
        }
        finally {
            Remove-Item -LiteralPath $link -Force
        }
    }

    It 'publishes the identical template, byte-identical manifests and a distinct pinned APM skill' {
        $destination = New-Destination
        $result = Invoke-Scaffold -Destination $destination
        $result.ExitCode | Should -Be 0 -Because $result.Output
        foreach ($template in @($script:Packaged, $script:Published)) {
            (Get-RelativeFilePath -Root $template) | Should -Be ($script:Files | Sort-Object)
            foreach ($relative in $script:Files) {
                (Get-FileHash -LiteralPath (Join-Path $template $relative) -Algorithm SHA256).Hash |
                    Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $destination $relative) -Algorithm SHA256).Hash
            }
            Test-Path (Join-Path $template 'squad-src/.github/skills/squad-learnings-tenant/learnings/provenance.json') |
                Should -BeFalse -Because 'a Tenant template cannot self-certify lost-index history'
        }
        $rootBytes = [IO.File]::ReadAllBytes((Join-Path $destination 'plugin.json'))
        $nestedBytes = [IO.File]::ReadAllBytes((Join-Path $destination '.github/plugin/plugin.json'))
        [Linq.Enumerable]::SequenceEqual($rootBytes, $nestedBytes) | Should -BeTrue
        $manifest = [IO.File]::ReadAllText((Join-Path $destination 'plugin.json')) | ConvertFrom-Json
        $marketplace = [IO.File]::ReadAllText((Join-Path $destination '.github/plugin/marketplace.json')) | ConvertFrom-Json
        $apm = [IO.File]::ReadAllText((Join-Path $destination 'apm.yml'))
        $readme = [IO.File]::ReadAllText((Join-Path $destination 'README.md'))
        $manifest.name | Should -BeExactly 'squad-learnings-tenant'
        $manifest.name | Should -Not -Be 'hve-squad'
        $manifest.version | Should -BeExactly $marketplace.plugins[0].version
        $marketplace.plugins[0].name | Should -BeExactly $manifest.name
        $marketplace.plugins[0].source | Should -BeExactly '.'
        @($manifest.skills).Count | Should -Be 1
        $manifest.skills[0] | Should -BeExactly 'squad-src/.github/skills/squad-learnings-tenant'
        Test-Path -LiteralPath (Join-Path -Path $destination -ChildPath $manifest.skills[0] -AdditionalChildPath 'SKILL.md') |
            Should -BeTrue
        $apm | Should -Match '(?m)^name: squad-learnings-tenant\r?$'
        $apm | Should -Match '(?m)^version: 0\.1\.0\r?$'
        $apm | Should -Not -Match '(?m)^\s+apm:|mcpServers|https?://'
        $readme | Should -Match '#FULL_40_HEX_COMMIT_SHA'
        $readme | Should -Match 'Avoid\s+`#main`, `#latest` or movable tags'
    }
}
