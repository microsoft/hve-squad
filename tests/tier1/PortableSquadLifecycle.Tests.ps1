#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

BeforeAll {
    $script:Root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).ProviderPath
    $script:Scripts = Join-Path $script:Root 'squad-src/.github/skills/squad/scripts'
    $script:TempRoot = Join-Path ([IO.Path]::GetTempPath()) ("portable-lifecycle-{0}" -f [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($script:TempRoot) | Out-Null

    function Invoke-PortableLifecycleCli {
        param([string]$Name, [string[]]$Arguments)
        $output = & pwsh -NoProfile -File (Join-Path $script:Scripts $Name) @Arguments 2>&1 | Out-String
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
    }

    function Initialize-TestFederationFixture {
        $repo = Join-Path $script:TempRoot ("source-{0}" -f [guid]::NewGuid().ToString('N'))
        [IO.Directory]::CreateDirectory($repo) | Out-Null
        $fixtureAgentRoot = Join-Path $repo '.github/agents'
        [void][IO.Directory]::CreateDirectory($fixtureAgentRoot)
        Copy-Item -LiteralPath (Join-Path $script:Root 'squad-src/.github/agents') -Destination (Join-Path $repo '.github') -Recurse -Force
        $choices = Join-Path $repo 'choices.json'
        $payload = Join-Path $repo 'payload.json'
        [ordered]@{
            confirmed = $true
            runId = 'portable-federation'
            naming = 'skip'
            notify = @{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = ''
            subSquads = @(
                @{ name = 'alpha'; profile = 'default'; description = 'Portable alpha'; owner = 'test'; routes = @(@{ pattern = 'alpha'; parallelEligible = $false }) }
                @{ name = 'beta'; profile = 'default'; description = 'Portable beta'; owner = 'test'; routes = @(@{ pattern = 'beta'; parallelEligible = $false }) }
            )
        } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $choices -Encoding utf8NoBOM
        $prepared = Invoke-PortableLifecycleCli -Name 'Get-SquadFederationInitPlan.ps1' -Arguments @(
            '-RepoRoot', $repo, '-ChoicesPath', $choices, '-PayloadPath', $payload
        )
        $prepared.ExitCode | Should -Be 0 -Because $prepared.Output
        $receipt = $prepared.Output | ConvertFrom-Json
        $initialized = Invoke-PortableLifecycleCli -Name 'Initialize-SquadFederation.ps1' -Arguments @(
            '-RepoRoot', $repo, '-PayloadPath', $payload,
            '-ExpectedPayloadSha256', $receipt.payloadSha256, '-Confirmed'
        )
        $initialized.ExitCode | Should -Be 0 -Because $initialized.Output
        Remove-Item -LiteralPath $choices,$payload -Force
        $repo
    }

    function Export-PortableLifecycleBundle {
        param([string]$Repo, [string]$Scope, [string[]]$MemberNames = @(), [string]$Name)
        $plan = Join-Path $script:TempRoot "$Name-plan.json"
        $bundle = Join-Path $script:TempRoot "$Name.zip"
        $arguments = @(
            '-RepoRoot', $Repo, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', $Scope, '-ExportedAtUtc', '2026-11-30T12:00:00Z', '-PlanPath', $plan
        )
        if ($MemberNames.Count) { $arguments += @('-MemberNames', ($MemberNames -join ',')) }
        $preview = Invoke-PortableLifecycleCli -Name 'Get-SquadExportPlan.ps1' -Arguments $arguments
        $preview.ExitCode | Should -Be 0
        $receipt = $preview.Output | ConvertFrom-Json
        $export = Invoke-PortableLifecycleCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $Repo, '-PlanPath', $plan,
            '-ExpectedPlanSha256', $receipt.planSha256, '-DestinationPath', $bundle, '-Confirmed'
        )
        $export.ExitCode | Should -Be 0
        $bundle
    }

    function Import-PortableLifecycleBundle {
        param([string]$Repo, [string]$Bundle, [string]$Name, [string]$Topology = 'auto', [string]$MemberName)
        $plan = Join-Path $script:TempRoot "$Name-import-plan.json"
        $planArguments = @(
            '-RepoRoot', $Repo, '-BundlePath', $Bundle, '-PlanPath', $plan
        )
        if ($Topology -ne 'auto') { $planArguments += @('-Topology', $Topology) }
        if ($MemberName) { $planArguments += @('-MemberName', $MemberName) }
        $preview = Invoke-PortableLifecycleCli -Name 'Get-SquadImportPlan.ps1' -Arguments $planArguments
        $preview.ExitCode | Should -Be 0
        $receipt = $preview.Output | ConvertFrom-Json
        $receipt.status | Should -BeIn @('preview', 'no-op') -Because $preview.Output
        $applied = Invoke-PortableLifecycleCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $Repo, '-PlanPath', $plan,
            '-ExpectedPlanSha256', $receipt.planSha256, '-Confirmed'
        )
        $applied.ExitCode | Should -Be 0 -Because $applied.Output
        [pscustomobject]@{ Preview = $receipt; Applied = ($applied.Output | ConvertFrom-Json) }
    }
}

AfterAll {
    if (Test-Path -LiteralPath $script:TempRoot) { Remove-Item -LiteralPath $script:TempRoot -Recurse -Force }
}

Describe 'PORT portable Squad lifecycle' {
    It 'round-trips a complete federation with preserved members and aggregate roots' {
        $source = Initialize-TestFederationFixture
        $bundle = Export-PortableLifecycleBundle -Repo $source -Scope federation -Name 'federation'
        $target = Join-Path $script:TempRoot 'federation-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null

        $result = Import-PortableLifecycleBundle -Repo $target -Bundle $bundle -Name 'federation'
        $result.Applied.status | Should -Be 'imported'
        $root = Join-Path $target '.copilot-tracking/squad'
        (Get-Content -LiteralPath (Join-Path $root 'federation.md') -Raw) | Should -Match '\| alpha \|'
        (Get-Content -LiteralPath (Join-Path $root 'federation.md') -Raw) | Should -Match '\| beta \|'
        Test-Path -LiteralPath (Join-Path $root 'members/alpha/state.json') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $root 'members/beta/state.json') -PathType Leaf | Should -BeTrue
    }

    It 'distinguishes federation members that reuse the same connection binding id' {
        $source = Initialize-TestFederationFixture
        foreach ($entry in @(
                @{ member = 'alpha'; organization = 'contoso-alpha'; project = 'AlphaProject'; authRef = 'env:ADO_ALPHA' }
                @{ member = 'beta'; organization = 'contoso-beta'; project = 'BetaProject'; authRef = 'env:ADO_BETA' }
            )) {
            $connectionPath = Join-Path $source ".copilot-tracking/squad/members/$($entry.member)/connections.json"
            [ordered]@{
                schemaVersion = '1.0'
                scope         = 'member'
                bindings      = @(
                    [ordered]@{
                        bindingId         = 'shared-ado'
                        provider          = 'azure-devops'
                        serverId          = 'shared-ado-alias'
                        status            = 'active'
                        target            = [ordered]@{ organization = $entry.organization; project = $entry.project }
                        authRef           = $entry.authRef
                        allowedRoles      = @('*')
                        allowedConnectors = @('*')
                        allowedOperations = @('read')
                        isolationMode     = 'strict'
                    }
                )
            } | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $connectionPath -Encoding utf8NoBOM
        }
        $bundle = Export-PortableLifecycleBundle -Repo $source -Scope federation -Name 'federation-shared-binding'
        $target = Join-Path $script:TempRoot 'federation-shared-binding-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null
        $plan = Join-Path $script:TempRoot 'federation-shared-binding-import-plan.json'
        $map = @{
            'alpha/shared-ado' = @{
                bindingId         = 'shared-ado'
                provider          = 'azure-devops'
                serverId          = 'shared-ado-alias'
                target            = @{ organization = 'target-alpha'; project = 'AlphaTarget' }
                authRef           = 'env:TARGET_ALPHA'
                allowedRoles      = @('*')
                allowedConnectors = @('*')
                allowedOperations = @('read')
                isolationMode     = 'strict'
            }
            'beta/shared-ado' = @{
                bindingId         = 'shared-ado'
                provider          = 'azure-devops'
                serverId          = 'shared-ado-alias'
                target            = @{ organization = 'target-beta'; project = 'BetaTarget' }
                authRef           = 'env:TARGET_BETA'
                allowedRoles      = @('*')
                allowedConnectors = @('*')
                allowedOperations = @('read')
                isolationMode     = 'strict'
            }
        }
        & (Join-Path $script:Scripts 'Get-SquadImportPlan.ps1') -RepoRoot $target -BundlePath $bundle -PlanPath $plan -ConnectionBindingMap $map
        $LASTEXITCODE | Should -Be 0
        $planData = Get-Content -LiteralPath $plan -Raw | ConvertFrom-Json -AsHashtable -Depth 32
        @($planData.unresolvedTargetInputs).Count | Should -Be 0
        $planSha = (Get-FileHash -LiteralPath $plan -Algorithm SHA256).Hash.ToLowerInvariant()
        $applied = Invoke-PortableLifecycleCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $plan, '-ExpectedPlanSha256', $planSha, '-Confirmed'
        )
        $applied.ExitCode | Should -Be 0 -Because $applied.Output
        $alpha = Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/members/alpha/connections.json') -Raw | ConvertFrom-Json
        $beta = Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/members/beta/connections.json') -Raw | ConvertFrom-Json
        @($alpha.bindings)[0].target.organization | Should -Be 'target-alpha'
        @($beta.bindings)[0].target.organization | Should -Be 'target-beta'
        @($alpha.bindings)[0].authRef | Should -Be 'env:TARGET_ALPHA'
        @($beta.bindings)[0].authRef | Should -Be 'env:TARGET_BETA'
    }

    It 'projects one selected federation member as a standalone squad' {
        $source = Initialize-TestFederationFixture
        $bundle = Export-PortableLifecycleBundle -Repo $source -Scope members -MemberNames alpha -Name 'member'
        $target = Join-Path $script:TempRoot 'member-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null

        $result = Import-PortableLifecycleBundle -Repo $target -Bundle $bundle -Name 'member'
        $result.Preview.status | Should -Be 'preview'
        $result.Applied.status | Should -Be 'imported'
        Test-Path -LiteralPath (Join-Path $target '.copilot-tracking/squad/team.md') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $target '.copilot-tracking/squad/federation.md') | Should -BeFalse
        (Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/team.md') -Raw) |
            Should -Match '\.copilot-tracking/research/'
        (Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/team.md') -Raw) |
            Should -Not -Match '\.copilot-tracking/squad/members/alpha/'
    }

    It 'adds one selected member to an existing federation under a new target name' {
        $source = Initialize-TestFederationFixture
        $bundle = Export-PortableLifecycleBundle -Repo $source -Scope members -MemberNames alpha -Name 'member-add'
        $target = Initialize-TestFederationFixture

        $result = Import-PortableLifecycleBundle -Repo $target -Bundle $bundle -Name 'member-add' `
            -Topology member -MemberName gamma
        $result.Applied.status | Should -Be 'imported'
        $root = Join-Path $target '.copilot-tracking/squad'
        (Get-Content -LiteralPath (Join-Path $root 'federation.md') -Raw) | Should -Match '\| gamma \|'
        Test-Path -LiteralPath (Join-Path $root 'members/gamma/team.md') -PathType Leaf | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $root 'members/gamma/team.md') -Raw) |
            Should -Match '\.copilot-tracking/squad/members/gamma/research/'
    }

    It 'imports a squad with bundled repo-owned custom agents, skills, and packs while preserving pack accounting' {
        $source = Initialize-TestFederationFixture
        $alphaTeamPath = Join-Path $source '.copilot-tracking/squad/members/alpha/team.md'
        $customAgentDir = Join-Path $source '.github/agents'
        $customSkillDir = Join-Path $source '.github/skills/custom-domain-skill'
        [IO.Directory]::CreateDirectory($customAgentDir) | Out-Null
        [IO.Directory]::CreateDirectory($customSkillDir) | Out-Null

        @(
            '---',
            'name: Custom Specialist',
            'description: Repo-owned custom specialist agent',
            '---',
            '# Custom Specialist',
            'Uses custom-domain-skill for domain work.'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $customAgentDir 'custom-specialist.agent.md') -Encoding utf8NoBOM
        @(
            '---',
            'name: custom-domain-skill',
            'description: Repo-owned custom domain skill',
            '---',
            '# Custom Domain Skill'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $customSkillDir 'SKILL.md') -Encoding utf8NoBOM

        $teamRaw = Get-Content -LiteralPath $alphaTeamPath -Raw
        $teamRaw = [regex]::Replace($teamRaw, '(?m)^(# Squad Roster\r?)$', "`$1`nPacks: dotnet")
        $teamRaw = $teamRaw.TrimEnd() + "`n| custom-specialist | Ava | Custom Specialist |  | Custom domain work | task | default | .copilot-tracking/squad/members/alpha/changes/ |`n"
        Set-Content -LiteralPath $alphaTeamPath -Value $teamRaw -Encoding utf8NoBOM

        $bundle = Export-PortableLifecycleBundle -Repo $source -Scope members -MemberNames alpha -Name 'custom-agent-pack'
        $target = Join-Path $script:TempRoot 'custom-agent-pack-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null

        # Pre-seed exact-match skill file to exercise exact-match-reuse in initializer stage
        $targetSkillDir = Join-Path $target '.github/skills/custom-domain-skill'
        [IO.Directory]::CreateDirectory($targetSkillDir) | Out-Null
        Copy-Item -LiteralPath (Join-Path $customSkillDir 'SKILL.md') -Destination (Join-Path $targetSkillDir 'SKILL.md')

        $result = Import-PortableLifecycleBundle -Repo $target -Bundle $bundle -Name 'custom-agent-pack'
        $result.Applied.status | Should -Be 'imported'
        Test-Path -LiteralPath (Join-Path $target '.github/agents/custom-specialist.agent.md') -PathType Leaf | Should -BeTrue

        $targetTeam = Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/team.md') -Raw
        $targetTeam | Should -Match '(?m)^Packs:\s*dotnet\s*$'
        $targetTeam | Should -Match '\| custom-specialist \| Ava \| Custom Specialist \|'

        $targetState = Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/state.json') -Raw | ConvertFrom-Json
        $targetState.packResources.dotnet | Should -Not -BeNullOrEmpty
        $targetDecisions = Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/decisions.md') -Raw
        $targetDecisions | Should -Match 'Pack Configuration — dotnet'
    }

    It 'detects post-image drift after import, blocks stale .squad-import-* stages, and preserves existing squad roots on rollback' {
        $source = Initialize-TestFederationFixture
        $bundle = Export-PortableLifecycleBundle -Repo $source -Scope members -MemberNames alpha -Name 'drift-and-guard'
        $target = Join-Path $script:TempRoot 'drift-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null

        $first = Import-PortableLifecycleBundle -Repo $target -Bundle $bundle -Name 'drift-initial'
        $first.Applied.status | Should -Be 'imported'

        # Exact repeat is no-op
        $repeat = Import-PortableLifecycleBundle -Repo $target -Bundle $bundle -Name 'drift-repeat'
        $repeat.Preview.status | Should -Be 'no-op'
        $repeat.Applied.status | Should -Be 'no-op'

        # Post-image drift in team.md invalidates no-op
        $teamPath = Join-Path $target '.copilot-tracking/squad/team.md'
        Add-Content -LiteralPath $teamPath -Value "`n<!-- local-customization -->"
        $driftPlanPath = Join-Path $script:TempRoot 'drift-after-edit-plan.json'
        $driftPreview = Invoke-PortableLifecycleCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $bundle, '-PlanPath', $driftPlanPath
        )
        $driftPreview.ExitCode | Should -Be 0
        ($driftPreview.Output | ConvertFrom-Json).status | Should -Be 'blocked'

        # Stale .squad-import-* directory blocks promotion and import
        $staleStage = Join-Path $target '.copilot-tracking/squad/.squad-import-orphan'
        [IO.Directory]::CreateDirectory($staleStage) | Out-Null
        $promoPlanPath = Join-Path $script:TempRoot 'promo-stale-plan.json'
        $promoPreview = Invoke-PortableLifecycleCli -Name 'Get-SquadPromotionPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-Name', 'alpha', '-PlanPath', $promoPlanPath, '-Description', 'Alpha', '-Owner', 'test'
        )
        $promoPreview.ExitCode | Should -Not -Be 0
        $promoPreview.Output | Should -Match 'Stale import or promotion staging directory'
        Remove-Item -LiteralPath $staleStage -Recurse -Force
    }
}
