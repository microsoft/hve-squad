#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

param([string]$SourceRoot, [string]$PackageRoot)
BeforeAll {
    $script:Skill = if ($SourceRoot) { Join-Path $SourceRoot 'squad-src/.github/skills/squad' }
        elseif ($PackageRoot) {
            Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
            (Get-SquadPackageModel -PackageRoot $PackageRoot).SquadSkillRoot
        }
        else { Join-Path $PSScriptRoot '../../squad-src/.github/skills/squad' }
    $script:Setup = Join-Path $script:Skill 'scripts/Set-SquadConnectionBinding.ps1'
    $script:Example = Join-Path $script:Skill 'templates/artifact-connections/setup-request.example.json'
    $script:Utf8 = [Text.UTF8Encoding]::new($false)
    Import-Module (Join-Path $script:Skill 'scripts/SquadConnectionBinding.psm1') -Force
    function New-LocalRoot {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $root '.copilot-tracking/squad'))
        return $root
    }
    function New-LocalInput {
        param([string]$Root)
        $path = Join-Path $Root 'setup.json'
        [IO.File]::WriteAllBytes($path, [IO.File]::ReadAllBytes($script:Example))
        return $path
    }
    function Write-LocalInput {
        param([string]$Path, $Value)
        [IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $Value -Depth 40), $script:Utf8)
    }
    function Invoke-LocalSetup {
        param([string]$Root, [string]$Path, $Preview, [switch]$Confirmed)
        $argsList = @('-NoProfile', '-File', $script:Setup, '-RepoRoot', $Root, '-InputPath', $Path)
        if ($Confirmed) {
            $dependenciesSha256 = if ($Preview.confirmation.PSObject.Properties.Name -contains
                'dependenciesSha256') {
                [string]$Preview.confirmation.dependenciesSha256
            }
            else { '' }
            $argsList += @('-Confirmed', '-ExpectedPath', [string]$Preview.confirmation.path,
                '-ExpectedDocumentHash', [string]$Preview.confirmation.documentSha256,
                '-ExpectedProposalSha256', [string]$Preview.confirmation.proposalSha256,
                '-ExpectedDependenciesSha256', $dependenciesSha256)
        }
        $text = & pwsh @argsList 2>&1 | Out-String
        return [pscustomobject]@{ code = $LASTEXITCODE; text = $text }
    }
    function Get-LocalPreview {
        param([string]$Root, [string]$Path)
        $result = Invoke-LocalSetup -Root $Root -Path $Path
        $result.code | Should -Be 0 -Because $result.text
        return $result.text | ConvertFrom-Json
    }
}
Describe 'P09-T02 exact inert one-file registry setup' {
    It 'shares the canonical closed catalog and typed live targets with the registry reader' {
        $catalog = Get-Content -Raw (Join-Path $script:Skill 'contracts/artifact-adapter-profiles.v1.json') |
            ConvertFrom-Json -AsHashtable
        (Test-SquadArtifactContract -Name artifact-adapter-profiles.v1 -Value $catalog).valid |
            Should -BeTrue
        $catalog.profiles['future-provider'] = $catalog.profiles['fake-artifact']
        (Test-SquadArtifactContract -Name artifact-adapter-profiles.v1 -Value $catalog).valid |
            Should -BeFalse
        $catalog.Remove('future-provider')
        $catalog.profiles['azure-blob'].prerequisites.Remove('isolation')
        (Test-SquadArtifactContract -Name artifact-adapter-profiles.v1 -Value $catalog).valid |
            Should -BeFalse
        $targets = Get-Content -Raw (Join-Path $script:Skill 'templates/artifact-connections/profile-targets.example.json') |
            ConvertFrom-Json -AsHashtable
        $setup = Get-Content -Raw $script:Example | ConvertFrom-Json -AsHashtable
        foreach ($profile in @('sharepoint-library', 'azure-blob', 'github-repository', 'foundry-iq')) {
            $binding = $setup.artifactBinding
            $binding.profile.id = $profile
            $binding.target = $targets[$profile]
            $binding.grants[0].operations = @($(if ($profile -eq 'foundry-iq') { 'query' } else { 'read' }))
            if ($profile -eq 'foundry-iq') {
                $binding.semanticMapping = [ordered]@{
                    indexId = 'replace-index'; sourceCollectionId = 'replace-collection'
                    generationDigest = 'sha256:' + ('a' * 64)
                }
            }
            $registry = [ordered]@{
                schemaVersion = '2.0'; scope = 'workspace'; bindings = @()
                artifactBindings = @($binding); artifactRoutes = @(); readSets = @()
            }
            (Test-SquadArtifactRegistry -InputObject $registry -ExpectedScope workspace).valid |
                Should -BeTrue -Because $profile
            $registry.artifactBindings[0].target.configuration['extra'] = 'unreviewed'
            (Test-SquadArtifactRegistry -InputObject $registry).valid | Should -BeFalse
            $registry.artifactBindings[0].target.configuration.Remove('extra')
        }
    }
    It 'validates closed profiles, pinned target fields and refuses unknown/provider escalation' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $doc = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable
        $doc.artifactBinding.profile.id = 'some-remote-provider'
        $doc.artifactBinding.target.type = 'some-remote-provider'
        Write-LocalInput $path $doc
        (Invoke-LocalSetup $root $path).code | Should -Be 1
        $doc.artifactBinding.profile.id = 'azure-blob'
        $doc.artifactBinding.target.type = 'azure-blob'
        (Invoke-LocalSetup $root $path).code | Should -Be 1
        $doc.artifactBinding.target.configuration = [ordered]@{
            cloud = 'public'; accountHost = 'replace.example.invalid'
            container = 'replace-container'; prefix = 'replace/path'
        }
        $doc.artifactBinding.grants[0].operations = @('query')
        $doc.artifactRoutes[0].operation = 'query'
        Write-LocalInput $path $doc
        $denied = Invoke-LocalSetup $root $path
        $denied.code | Should -Be 1
        $denied.text | Should -Match 'artifact-setup-invalid-registry|artifact-setup-unsupported-capability'
        Test-Path (Join-Path $root '.copilot-tracking/squad/workspace-connections.json') | Should -BeFalse
        Test-Path (Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json') | Should -BeFalse
    }
    It 'previews exact hashes and applies only confirmed one-file CAS beside an untouched connections.json' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $legacyPath = Join-Path $root '.copilot-tracking/squad/workspace-connections.json'
        $dest = Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json'
        $old = '{"schemaVersion":"1.0","scope":"workspace","bindings":[{"bindingId":"legacy","provider":"reference-mock","serverId":"mock","target":{"namespace":"fixture","targetId":"local"},"authRef":"env:TEST_REF","allowedRoles":["developer"],"allowedOperations":["read"]}]}'
        [IO.File]::WriteAllText($legacyPath, $old, $script:Utf8)
        $original = [IO.File]::ReadAllBytes($legacyPath)
        $preview = Get-LocalPreview $root $path
        $preview.path | Should -BeExactly '.copilot-tracking/squad/workspace-artifact-connections.json'
        $preview.status | Should -BeExactly 'planned'
        $preview.stateWritten | Should -BeFalse
        $preview.beforeSha256 | Should -BeExactly 'absent'
        $preview.afterSha256 | Should -Match '^sha256:'
        $preview.dependenciesSha256 | Should -Match '^sha256:'
        $preview.proposalSha256 | Should -Match '^sha256:'
        $preview.targetFingerprint | Should -Match '^sha256:'
        $preview.configuredOperations | Should -Contain 'read'
        $preview.verifiedOperations | Should -HaveCount 0
        [IO.File]::ReadAllBytes($legacyPath) | Should -Be $original
        Test-Path -LiteralPath $dest | Should -BeFalse
        $applied = Invoke-LocalSetup -Root $root -Path $path -Preview $preview -Confirmed
        $applied.code | Should -Be 0 -Because $applied.text
        $receipt = $applied.text | ConvertFrom-Json
        $receipt.status | Should -BeExactly 'configured-not-verified'
        $receipt.stateWritten | Should -BeTrue
        $receipt.afterSha256 | Should -BeExactly $preview.afterSha256
        $registry = Get-Content -Raw $dest | ConvertFrom-Json
        $registry.schemaVersion | Should -BeExactly '2.0'
        @($registry.bindings).Count | Should -Be 0
        @($registry.artifactBindings).Count | Should -Be 1
        @($registry.artifactRoutes).Count | Should -Be 1
        # The ordinary registry keeps its exact 1.0 bytes and stays writable by its own writer.
        [IO.File]::ReadAllBytes($legacyPath) | Should -Be $original
        $legacy = Test-SquadConnectionBindingSchema -Path $legacyPath -RepoRoot $root -ExpectedScope workspace
        $legacy.valid | Should -BeTrue
        $legacy.schemaVersion | Should -BeExactly '1.0'
        $retry = Invoke-LocalSetup -Root $root -Path $path -Preview $preview -Confirmed
        $retry.code | Should -Be 1
        $retry.text | Should -Match 'artifact-setup-stale-preview'
        $again = Get-LocalPreview $root $path
        $againConfirmed = Invoke-LocalSetup -Root $root -Path $path -Preview $again -Confirmed
        $againConfirmed.code | Should -Be 0 -Because $againConfirmed.text
        ($againConfirmed.text | ConvertFrom-Json).status | Should -BeExactly 'configured-not-verified'
        ($againConfirmed.text | ConvertFrom-Json).action | Should -BeExactly 'unchanged'
        ($againConfirmed.text | ConvertFrom-Json).stateWritten | Should -BeFalse
    }
    It 'binds route/read-set edits to the same proposal and keeps unrelated entries' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $doc = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable
        $doc.readSets = @([ordered]@{ setId = 'sources'; sources = @([ordered]@{
            selector = 'replace-source'; collection = $doc.artifactRoutes[0].collection
            connectionBindingId = 'replace-binding'
        }) })
        $doc.artifactRoutes += [ordered]@{ collection = $doc.artifactRoutes[0].collection
            operation = 'read'; selector = 'browse'; readSetId = 'sources' }
        Write-LocalInput $path $doc
        $preview = Get-LocalPreview $root $path
        $preview.readSetChanges | Should -Contain 'sources'
        $preview.routeChanges | Should -HaveCount 2
        $result = Invoke-LocalSetup $root $path $preview -Confirmed
        $result.code | Should -Be 0 -Because $result.text
        $destination = Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json'
        $registry = Get-Content -Raw $destination | ConvertFrom-Json
        @($registry.readSets).Count | Should -Be 1
        @($registry.artifactRoutes).Count | Should -Be 2
    }
    It 'rejects a shadowed binding across the active hierarchy and an ungranted route' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $doc = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable
        $doc.artifactRoutes[0].operation = 'write'
        Write-LocalInput $path $doc
        $denied = Invoke-LocalSetup $root $path
        $denied.code | Should -Be 1
        $denied.text | Should -Match 'artifact-setup-invalid-route'
        $doc.artifactRoutes[0].operation = 'read'
        Write-LocalInput $path $doc
        $preview = Get-LocalPreview $root $path
        (Invoke-LocalSetup $root $path $preview -Confirmed).code | Should -Be 0
        $doc.scope = 'squad'
        Write-LocalInput $path $doc
        [IO.File]::WriteAllText((Join-Path $root '.copilot-tracking/squad/team.md'), '# Squad', $script:Utf8)
        $denied = Invoke-LocalSetup $root $path
        $denied.code | Should -Be 1
        $denied.text | Should -Match 'artifact-setup-ambiguous'
    }
    It 'rejects changed input, destination, locked dependencies and concurrent update without touching bytes' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $preview = Get-LocalPreview $root $path
        $doc = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable
        $doc.artifactBinding.target.targetId = 'changed-target'
        Write-LocalInput $path $doc
        $changed = Invoke-LocalSetup $root $path $preview -Confirmed
        $changed.code | Should -Be 1
        $changed.text | Should -Match 'artifact-setup-stale-proposal'
        $doc.scope = 'squad'
        [IO.File]::WriteAllText((Join-Path $root '.copilot-tracking/squad/team.md'), '# Squad', $script:Utf8)
        Write-LocalInput $path $doc
        $wrongPath = Invoke-LocalSetup $root $path $preview -Confirmed
        $wrongPath.code | Should -Be 1
        $wrongPath.text | Should -Match 'artifact-setup-stale-preview'
        $doc.scope = 'workspace'
        $doc.artifactBinding.target.targetId = 'replace-target'
        Write-LocalInput $path $doc
        $staleDeps = Invoke-LocalSetup $root $path $preview -Confirmed
        $staleDeps.code | Should -Be 1
        $staleDeps.text | Should -Match 'artifact-setup-stale-preview'
        $fresh = Get-LocalPreview $root $path
        $first = Invoke-LocalSetup $root $path $fresh -Confirmed
        $first.code | Should -Be 0 -Because $first.text
        $bytes = [IO.File]::ReadAllBytes((Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json'))
        $second = Invoke-LocalSetup $root $path $fresh -Confirmed
        $second.code | Should -Be 1
        [IO.File]::ReadAllBytes((Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json')) |
            Should -Be $bytes
    }
    It 'refuses duplicate IDs, ambiguous routes, secrets, malformed input and linked destinations' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $doc = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable
        $doc.artifactRoutes += $doc.artifactRoutes[0]
        Write-LocalInput $path $doc
        (Invoke-LocalSetup $root $path).code | Should -Be 1
        $doc.artifactRoutes = @($doc.artifactRoutes[0])
        $doc.artifactBinding.authRef = 'Bearer PLACEHOLDER123456789'
        Write-LocalInput $path $doc
        (Invoke-LocalSetup $root $path).code | Should -Be 1
        [IO.File]::WriteAllText($path, '{"scope":"workspace","scope":"member"}', $script:Utf8)
        (Invoke-LocalSetup $root $path).code | Should -Be 1
        $path = New-LocalInput $root
        $preview = Get-LocalPreview $root $path
        $destination = Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json'
        $linked = Join-Path $root 'linked.json'
        [IO.File]::WriteAllText($linked, '{}', $script:Utf8)
        $kind = 'file'
        try {
            $null = New-Item -ItemType SymbolicLink -Path $destination -Target $linked -ErrorAction Stop
        }
        catch {
            # Directory junctions on Windows do not require file-symlink privilege.
            $kind = 'directory'
            $directory = Join-Path $root '.copilot-tracking/squad'
            $replacement = Join-Path $root 'linked-folder'
            [void][IO.Directory]::CreateDirectory($replacement)
            Remove-Item -LiteralPath $directory -Force
            try {
                $null = New-Item -ItemType Junction -Path $directory -Target $replacement -ErrorAction Stop
            }
            catch { Set-ItResult -Skipped -Because 'No linked-path fixture is available on this host'; return }
        }
        $denied = Invoke-LocalSetup $root $path $preview -Confirmed
        $denied.code | Should -Be 1
        $denied.text | Should -Match 'artifact-setup-linked-path'
        if ($kind -eq 'file') { [IO.File]::ReadAllText($linked) | Should -BeExactly '{}' }
    }
    It 'restores exact prior bytes after attributable readback failure' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $dest = Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json'
        $raw = '{ "schemaVersion": "2.0", "scope": "workspace", "bindings": [], "artifactBindings": [], "artifactRoutes": [], "readSets": [] }'
        [IO.File]::WriteAllText($dest, $raw, $script:Utf8)
        $previous = [IO.File]::ReadAllBytes($dest)
        $preview = Get-LocalPreview $root $path
        try {
            $env:HVE_SQUAD_ARTIFACT_SETUP_FAIL_READBACK = '1'
            $failed = Invoke-LocalSetup $root $path $preview -Confirmed
        }
        finally { Remove-Item Env:HVE_SQUAD_ARTIFACT_SETUP_FAIL_READBACK -ErrorAction SilentlyContinue }
        $failed.code | Should -Be 1
        $failed.text | Should -Match 'artifact-setup-recovered'
        [IO.File]::ReadAllBytes($dest) | Should -Be $previous
        @(Get-ChildItem (Split-Path -Parent $dest) -Filter '.artifact-*.tmp').Count | Should -Be 0
    }
    It 'serializes two competing applies and leaves one exact winner' {
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $preview = Get-LocalPreview $root $path
        $arguments = @('-NoProfile', '-File', $script:Setup, '-RepoRoot', $root, '-InputPath', $path,
            '-Confirmed', '-ExpectedPath', $preview.confirmation.path,
            '-ExpectedDocumentHash', $preview.confirmation.documentSha256,
            '-ExpectedProposalSha256', $preview.confirmation.proposalSha256,
            '-ExpectedDependenciesSha256', $preview.confirmation.dependenciesSha256)
        $jobs = @(1..2 | ForEach-Object {
            Start-Job -ScriptBlock {
                param($items)
                $text = & pwsh @items 2>&1 | Out-String
                [pscustomobject]@{ code = $LASTEXITCODE; text = $text }
            } -ArgumentList (, $arguments)
        })
        try {
            $results = @($jobs | Wait-Job | Receive-Job)
            @($results | Where-Object { $_.code -eq 0 }).Count | Should -Be 1
            @($results | Where-Object { $_.code -eq 1 }).Count | Should -Be 1
            $registry = Get-Content -Raw (Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json') |
                ConvertFrom-Json
            @($registry.artifactBindings).Count | Should -Be 1
            @($registry.artifactRoutes).Count | Should -Be 1
        }
        finally { $jobs | Remove-Job -Force }
    }
    It 'keeps normal Init, federation and learning settings free of optional profile reads or v2 defaults' {
        foreach ($name in @('Get-SquadInitContext.ps1', 'Initialize-Squad.ps1',
                'Initialize-SquadFederation.ps1', 'Set-SquadLearningStorage.ps1')) {
            $text = [IO.File]::ReadAllText((Join-Path $script:Skill "scripts/$name"))
            $text | Should -Not -Match 'artifact-adapter-profiles|Set-SquadArtifactConnection'
        }
        $root = New-LocalRoot
        $path = New-LocalInput $root
        $preview = Get-LocalPreview $root $path
        $preview.status | Should -BeExactly 'planned'
        Test-Path (Join-Path $root '.copilot-tracking/squad/learning-settings.json') | Should -BeFalse
        Test-Path (Join-Path $root '.copilot-tracking/squad/workspace-connections.json') | Should -BeFalse
        Test-Path (Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json') | Should -BeFalse
    }
    It 'leaves the old v1 setup branch and saved switches in their existing formats' {
        $root = New-LocalRoot
        $path = Join-Path $root 'legacy-input.json'
        $legacy = [ordered]@{
            scope = 'workspace'
            binding = [ordered]@{
                bindingId = 'legacy-a'; provider = 'reference-mock'; serverId = 'fixture'
                target = [ordered]@{ namespace = 'fixture'; targetId = 'local' }
                authRef = 'env:FAKE_REF'; allowedRoles = @('developer')
                allowedOperations = @('read')
            }
        }
        Write-LocalInput $path $legacy
        $preview = Get-LocalPreview $root $path
        $preview.status | Should -BeExactly 'planned'
        $output = Invoke-LocalSetup $root $path $preview -Confirmed
        $output.code | Should -Be 0 -Because $output.text
        ($output.text | ConvertFrom-Json).status | Should -BeExactly 'written'
        $saved = Get-Content -Raw (Join-Path $root '.copilot-tracking/squad/workspace-connections.json') |
            ConvertFrom-Json
        $saved.schemaVersion | Should -BeExactly '1.0'
        $saved.bindings[0].bindingId | Should -BeExactly 'legacy-a'
        Test-Path (Join-Path $root '.copilot-tracking/squad/learning-settings.json') | Should -BeFalse
    }
}
