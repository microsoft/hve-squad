#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'PackageRoot',
    Justification = 'Read inside BeforeAll, which PSScriptAnalyzer treats as a separate scope.')]
param([Parameter(Mandatory)][string]$PackageRoot)

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
    $script:Model = Get-SquadPackageModel -PackageRoot $PackageRoot
    $script:SetupScript = Join-Path $PackageRoot '.agents/skills/squad/scripts/Set-SquadConnectionBinding.ps1'
    $script:ResolveScript = Join-Path $PackageRoot '.agents/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1'

    function New-ConnectionSetupInput {
        param(
            [string]$Path,
            [string]$BindingId = 'ado-main',
            [string]$Project = 'Core',
            [string]$AuthRef = 'env:ADO_TOKEN',
            [string]$Scope = 'workspace'
        )
        $value = [ordered]@{
            scope = $Scope
            binding = [ordered]@{
                bindingId = $BindingId
                provider = 'azure-devops'
                serverId = 'shared-ado'
                target = [ordered]@{ organization = 'Contoso'; project = $Project }
                authRef = $AuthRef
                allowedRoles = @('*')
                allowedConnectors = @('*')
                allowedOperations = @('read', 'write')
                isolationMode = 'strict'
            }
            defaultBindings = [ordered]@{
                providers = [ordered]@{ 'azure-devops' = $BindingId }
            }
        }
        $value | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $Path -Encoding utf8NoBOM
    }

    function Invoke-ConnectionSetup {
        param(
            [Parameter(Mandatory)][string]$Repo,
            [Parameter(Mandatory)][string]$InputPath,
            [switch]$Confirmed,
            [AllowEmptyString()][string]$ExpectedHash = '',
            [AllowEmptyString()][string]$ExpectedProposalSha256 = '',
            [AllowEmptyString()][string]$ExpectedPath = ''
        )
        $arguments = @('-NoProfile', '-File', $script:SetupScript, '-RepoRoot', $Repo, '-InputPath', $InputPath)
        if ($Confirmed) {
            $arguments += @(
                '-Confirmed',
                '-ExpectedDocumentHash', $ExpectedHash,
                '-ExpectedProposalSha256', $ExpectedProposalSha256,
                '-ExpectedPath', $ExpectedPath
            )
        }
        $output = & pwsh @arguments 2>&1 | Out-String
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
    }
}

Describe 'Squad Connection Setup entrypoints' {
    It 'ships a user-selectable agent and bound prompt that delegates deterministic work' {
        $agent = @($script:Model.SquadAgents | Where-Object Name -eq 'squad-connection-setup.agent.md')
        $prompt = @($script:Model.Prompts | Where-Object Name -eq 'squad-connection-setup.prompt.md')
        $agent | Should -HaveCount 1
        $prompt | Should -HaveCount 1
        $agent[0].Meta['name'] | Should -BeExactly 'Squad Connection Setup'
        $agent[0].Meta['user-invocable'] | Should -BeExactly 'true'
        $agent[0].Meta.ContainsKey('agents') | Should -BeFalse
        $agent[0].Meta.ContainsKey('argument-hint') | Should -BeFalse
        $prompt[0].Meta['agent'] | Should -BeExactly 'Squad Connection Setup'
        $agent[0].Body | Should -Match 'Set-SquadConnectionBinding\.ps1'
        $agent[0].Body | Should -Match 'Resolve-SquadConnectionBinding\.ps1'
        $agent[0].Body | Should -Match 'one focused question at a time'
        $agent[0].Body | Should -Match 'proposing a lower-kebab ID'
        $agent[0].Body | Should -Match 'never ask for.*credential value'
        $agent[0].Body | Should -Match 'Do not edit a destination connection file directly'
        $agent[0].Body | Should -Match 'Do not change or retry the original external tool call'
        $agent[0].Body | Should -Match 'connection-isolation-unavailable'
        $prompt[0].Body | Should -Match 'do not retry or mutate the original tool call'
    }

    It 'keeps Coach advisory and routes connection authoring to Connection Setup' {
        $coach = @($script:Model.SquadAgents | Where-Object Name -eq 'squad-coach.agent.md')[0]
        $coach.Body | Should -Match 'hand the implementation step to `Squad Connection Setup`'
        $coach.Body | Should -Match 'do not draft or publish `connections\.json` here'
    }
}

Describe 'Set-SquadConnectionBinding deterministic transaction' {
    It 'previews, applies, verifies, and treats an exact replay as unchanged' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repo | Out-Null
        $inputPath = Join-Path $repo 'connection-input.json'
        New-ConnectionSetupInput -Path $inputPath
        $destination = Join-Path $repo '.copilot-tracking/squad/workspace-connections.json'

        $preview = Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath
        $preview.ExitCode | Should -Be 0 -Because $preview.Output
        $plan = $preview.Output | ConvertFrom-Json
        $plan.status | Should -Be 'planned'
        $plan.stateWritten | Should -BeFalse
        $plan.fileSha256 | Should -Be 'absent'
        $plan.selectorChanges.'providers.azure-devops'.to | Should -Be 'ado-main'
        Test-Path -LiteralPath $destination | Should -BeFalse

        $applied = Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath `
            -Confirmed -ExpectedHash $plan.confirmation.documentSha256 `
            -ExpectedProposalSha256 $plan.confirmation.proposalSha256 `
            -ExpectedPath $plan.confirmation.path
        $applied.ExitCode | Should -Be 0 -Because $applied.Output
        $receipt = $applied.Output | ConvertFrom-Json
        $receipt.status | Should -Be 'written'
        $receipt.stateWritten | Should -BeTrue
        $receipt.binding.target.project | Should -Be 'Core'
        Test-Path -LiteralPath $destination | Should -BeTrue

        $resolved = & pwsh -NoProfile -File $script:ResolveScript `
            -RepoRoot $repo `
            -RequestedConnectionBinding 'ado-main' `
            -Provider 'azure-devops' `
            -Operation 'read' `
            -OverrideSource 'interactive' `
            -AsJson 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $resolved
        ($resolved | ConvertFrom-Json).status | Should -Be 'resolved'
        ($resolved | ConvertFrom-Json).snapshot.targetFingerprint | Should -Be $receipt.binding.targetFingerprint

        $replay = Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath `
            -Confirmed -ExpectedHash $receipt.fileSha256 `
            -ExpectedProposalSha256 $receipt.confirmation.proposalSha256 `
            -ExpectedPath $receipt.confirmation.path
        $replay.ExitCode | Should -Be 0 -Because $replay.Output
        ($replay.Output | ConvertFrom-Json).status | Should -Be 'unchanged'
        ($replay.Output | ConvertFrom-Json).action | Should -Be 'unchanged'
        ($replay.Output | ConvertFrom-Json).stateWritten | Should -BeFalse
    }

    It 'rejects a stale preview before overwriting a concurrent connection change' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repo | Out-Null
        $firstInput = Join-Path $repo 'first.json'
        $secondInput = Join-Path $repo 'second.json'
        New-ConnectionSetupInput -Path $firstInput -Project 'First'
        New-ConnectionSetupInput -Path $secondInput -Project 'Second'

        $firstPreview = (Invoke-ConnectionSetup -Repo $repo -InputPath $firstInput).Output |
            ConvertFrom-Json
        $secondPreview = (Invoke-ConnectionSetup -Repo $repo -InputPath $secondInput).Output |
            ConvertFrom-Json
        $secondWrite = Invoke-ConnectionSetup -Repo $repo -InputPath $secondInput `
            -Confirmed -ExpectedHash $secondPreview.confirmation.documentSha256 `
            -ExpectedProposalSha256 $secondPreview.confirmation.proposalSha256 `
            -ExpectedPath $secondPreview.confirmation.path
        $secondWrite.ExitCode | Should -Be 0 -Because $secondWrite.Output

        $stale = Invoke-ConnectionSetup -Repo $repo -InputPath $firstInput `
            -Confirmed -ExpectedHash $firstPreview.confirmation.documentSha256 `
            -ExpectedProposalSha256 $firstPreview.confirmation.proposalSha256 `
            -ExpectedPath $firstPreview.confirmation.path
        $stale.ExitCode | Should -Be 1
        $stale.Output | Should -Match 'connection-setup-state-changed'
        $doc = Get-Content -LiteralPath (
            Join-Path $repo '.copilot-tracking/squad/workspace-connections.json'
        ) -Raw | ConvertFrom-Json
        @($doc.bindings)[0].target.project | Should -Be 'Second'
    }

    It 'rejects a transport changed after preview even when the destination is unchanged' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repo | Out-Null
        $inputPath = Join-Path $repo 'connection.json'
        New-ConnectionSetupInput -Path $inputPath -Project 'Approved'
        $preview = (Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath).Output |
            ConvertFrom-Json
        New-ConnectionSetupInput -Path $inputPath -Project 'Changed'

        $changed = Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath `
            -Confirmed -ExpectedHash $preview.confirmation.documentSha256 `
            -ExpectedProposalSha256 $preview.confirmation.proposalSha256 `
            -ExpectedPath $preview.confirmation.path
        $changed.ExitCode | Should -Be 1
        $changed.Output | Should -Match 'connection-setup-preview-mismatch'
        Test-Path -LiteralPath (Join-Path $repo '.copilot-tracking') | Should -BeFalse
    }

    It 'rejects a destination change after an otherwise identical preview' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($root in @('squad-one', 'squad-two')) {
            New-Item -ItemType Directory -Path (
                Join-Path $repo ".copilot-tracking/$root"
            ) | Out-Null
            Set-Content -LiteralPath (
                Join-Path $repo ".copilot-tracking/$root/team.md"
            ) -Value '# Squad' -Encoding utf8NoBOM
        }
        $inputPath = Join-Path $repo 'connection.json'
        New-ConnectionSetupInput -Path $inputPath -Scope 'squad'
        $document = Get-Content -LiteralPath $inputPath -Raw | ConvertFrom-Json -AsHashtable
        $document.squadRoot = '.copilot-tracking/squad-one'
        $document | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $inputPath -Encoding utf8NoBOM
        $preview = (Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath).Output |
            ConvertFrom-Json
        $document.squadRoot = '.copilot-tracking/squad-two'
        $document | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $inputPath -Encoding utf8NoBOM

        $changed = Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath `
            -Confirmed -ExpectedHash $preview.confirmation.documentSha256 `
            -ExpectedProposalSha256 $preview.confirmation.proposalSha256 `
            -ExpectedPath $preview.confirmation.path
        $changed.ExitCode | Should -Be 1
        $changed.Output | Should -Match 'connection-setup-preview-mismatch'
        Test-Path -LiteralPath (
            Join-Path $repo '.copilot-tracking/squad-two/connections.json'
        ) | Should -BeFalse
    }

    It 'blocks raw credential material without writing state' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repo | Out-Null
        $inputPath = Join-Path $repo 'secret.json'
        New-ConnectionSetupInput -Path $inputPath `
            -AuthRef 'ghp_1234567890abcdefghijklmnopqrstuv'
        $result = Invoke-ConnectionSetup -Repo $repo -InputPath $inputPath
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match 'connection-binding-secret-rejected'
        $result.Output | Should -Not -Match ([regex]::Escape('ghp_1234567890abcdefghijklmnopqrstuv'))
        Test-Path -LiteralPath (Join-Path $repo '.copilot-tracking') | Should -BeFalse
    }
}
