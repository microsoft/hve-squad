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
    Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force

    $script:RosterPath = Join-Path $SourceRoot 'squad-src/.github/instructions/squad/squad-roster.instructions.md'
    $script:RosterCatalogPath = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/roster-catalog.md'
    $script:ProfilesPath = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/profiles-and-packs.md'
    $script:RoutingPath = Join-Path $SourceRoot 'squad-src/.github/instructions/squad/squad-routing.instructions.md'
    $script:PromptPath = Join-Path $SourceRoot 'squad-src/.github/prompts/squad/squad.prompt.md'
    $script:CoordinatorPath = Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-coordinator.agent.md'
    $script:CoordinatorInitPath = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/coordinator-init.md'
    $script:FederationPath = Join-Path $SourceRoot 'squad-src/.github/instructions/squad/squad-federation.instructions.md'
    $script:FoundryBlueprintPath = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/foundry-blueprint.md'
    $script:FabricBlueprintPath = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/fabric-blueprint.md'
    $script:ReferenceRoot = Join-Path $SourceRoot 'squad-src/.github/skills/squad/references'

    $script:RosterBody = Get-Content -LiteralPath $script:RosterPath -Raw
    $script:RosterCatalogBody = Get-Content -LiteralPath $script:RosterCatalogPath -Raw
    $script:ProfilesBody = Get-Content -LiteralPath $script:ProfilesPath -Raw
    $script:RoutingBody = Get-Content -LiteralPath $script:RoutingPath -Raw
    $script:PromptBody = Get-Content -LiteralPath $script:PromptPath -Raw
    $script:CoordinatorBody = Get-Content -LiteralPath $script:CoordinatorPath -Raw
    $script:CoordinatorInitBody = Get-Content -LiteralPath $script:CoordinatorInitPath -Raw
    $script:FederationBody = Get-Content -LiteralPath $script:FederationPath -Raw
    $script:FoundryBlueprintBody = Get-Content -LiteralPath $script:FoundryBlueprintPath -Raw
    $script:FabricBlueprintBody = Get-Content -LiteralPath $script:FabricBlueprintPath -Raw
    $script:EnglishDocs = Get-Content -LiteralPath (Join-Path $SourceRoot 'docs/usage.html') -Raw
    $script:FrenchDocs = Get-Content -LiteralPath (Join-Path $SourceRoot 'docs/fr/usage.html') -Raw

    function Get-MarkdownSectionBody {
        param(
            [Parameter(Mandatory)][string]$Body,
            [Parameter(Mandatory)][string]$Heading
        )

        $match = [regex]::Match(
            $Body,
            "(?ms)^#{1,6}\s+$([regex]::Escape($Heading))\s*\r?\n(?<Body>.*?)(?=^#{1,6}\s|\z)"
        )
        if (-not $match.Success) { throw "Markdown section '$Heading' was not found." }
        $match.Groups['Body'].Value
    }
}

Describe 'External connection delivery contracts' -Tag 'Unit' {
    It 'keeps specialist connection snapshots on the canonical dispatch shape and provider targets (DEL-S01)' {
        $targetKeys = @{
            'squad-backlog-executor.agent.md' = @('organization', 'project', 'host', 'account', 'repository', 'purpose', 'site', 'projectKey')
            'squad-deployer.agent.md' = @('tenantId', 'subscriptionId', 'resourceGroup', 'environment')
            'squad-azure-diagnose.agent.md' = @('tenantId', 'subscriptionId', 'resourceGroup', 'environment')
            'squad-asbuilt-author.agent.md' = @('tenantId', 'subscriptionId', 'resourceGroup', 'environment')
        }
        foreach ($entry in $targetKeys.GetEnumerator()) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$($entry.Key)") -Raw
            foreach ($field in @('bindingId', 'provider', 'serverId', 'scope', 'target', 'targetFingerprint', 'authRefDigest', 'isolationMode', 'snapshotHash', 'dispatchIdentityDigest')) {
                $charter | Should -Match ([regex]::Escape('`' + $field + '`')) -Because "$($entry.Key) must document $field"
            }
            foreach ($field in $entry.Value) {
                $charter | Should -Match ("(?<![A-Za-z0-9]){0}(?![A-Za-z0-9])" -f [regex]::Escape($field)) -Because "$($entry.Key) must name target key $field"
            }
            foreach ($obsolete in @('connectionId', 'fingerprint', 'transportMode', 'mcpServerAlias', 'capabilityLevel')) {
                $charter | Should -Not -Match ([regex]::Escape('`' + $obsolete + '`')) -Because "$($entry.Key) must not teach the obsolete snapshot field $obsolete"
            }
        }
    }

    It 'requires exact legacy-target proof before an unbound MCP read fallback (DEL-S02)' {
        $instructions = Get-Content -LiteralPath (
            Join-Path $SourceRoot 'squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md'
        ) -Raw
        $instructions | Should -Match ([regex]::Escape('exactly one authorized host target'))
        $instructions | Should -Match ([regex]::Escape('LegacyTargetStatus: single-verified'))
        $instructions | Should -Match ([regex]::Escape('warningCode: warn:legacy-unisolated-single-target'))
        $instructions | Should -Match 'unbound read path may continue only'
        $instructions | Should -Match 'otherwise the role returns `blocked`'
        $instructions | Should -Not -Match 'use the named fallback without pausing the turn'
        $instructions | Should -Not -Match 'user-supplied PAT'
        foreach ($name in @('squad-deployer', 'squad-azure-diagnose', 'squad-asbuilt-author')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'otherwise block'
            $charter | Should -Not -Match 'without pausing (the turn)?'
        }
    }
}

Describe 'Registered pack consistency' -Tag 'Unit' {
    It 'keeps every pack aligned across roster, guidance, routing, prompt, federation, and docs' {
        $rosterRows = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Pack')
        $profileRows = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Pack')
        $rosterRows | Should -Not -BeNullOrEmpty
        $profileRows | Should -HaveCount $rosterRows.Count

        $packs = @{}
        foreach ($cells in $rosterRows) {
            $name = $cells[1].Trim().Trim('`')
            $packs[$name] = @{
                roles = @($cells[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ })
                guidance = @([regex]::Matches($cells[3], '[a-z0-9-]+\.md') | ForEach-Object { $_.Value } | Sort-Object -Unique)
            }

        }

        $mirror = @{}
        foreach ($cells in $profileRows) {
            $name = $cells[1].Trim().Trim('`')
            $mirror[$name] = @{
                roles = @($cells[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ })
                guidance = @([regex]::Matches($cells[3], '[a-z0-9-]+\.md') | ForEach-Object { $_.Value } | Sort-Object -Unique)
            }
        }

        @($mirror.Keys | Sort-Object) -join ',' | Should -BeExactly (@($packs.Keys | Sort-Object) -join ',')
        $castRoles = @(Get-SquadCastCatalogRoles -Body $script:RosterCatalogBody)
        $castRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Cast Catalog') `
                -HeaderCell 'Role')
        $castPrimary = @{}
        foreach ($cells in $castRows) {
            $role = $cells[1].Trim().Trim('`')
            if ($role) { $castPrimary[$role] = $cells[2].Trim().Trim('`') }
        }
        $profileRoles = @(
            Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Profile' |
                ForEach-Object { $_[2] -split ',' } |
                ForEach-Object { $_.Trim().Trim('`') } |
                Where-Object { $_ } |
                Sort-Object -Unique
        )
        $routingRoles = @(
            Get-MarkdownTableRows -Body $script:RoutingBody -HeaderCell 'Pattern / Keyword' |
                ForEach-Object { $_[2] -split ',' } |
                ForEach-Object { $_.Trim().Trim('`') } |
                Where-Object { $_ } |
                Sort-Object -Unique
        )

        $promptPacks = [regex]::Match($script:PromptBody, '\[pack=([^\]]+)\]').Groups[1].Value -split '\|'
        @($promptPacks | Sort-Object) -join ',' | Should -BeExactly (@($packs.Keys | Sort-Object) -join ',')
        $script:CoordinatorBody | Should -Match 'references/coordinator-init\.md'
        $script:CoordinatorInitBody | Should -Match 'profiles,\s+packs'
        $script:CoordinatorInitBody | Should -Match 'Offer packs'

        $discoveryRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:ProfilesBody -Heading 'Pack Discovery') `
                -HeaderCell 'Pack')
        $discoveryPacks = @(
            $discoveryRows |
                ForEach-Object { $_[1].Trim().Trim('`') } |
                Where-Object { $_ } |
                Sort-Object -Unique
        )
        $discoveryPacks -join ',' | Should -BeExactly (@($packs.Keys | Sort-Object) -join ',')

        foreach ($name in $packs.Keys) {
            @($mirror[$name].roles | Sort-Object) -join ',' | Should -BeExactly (@($packs[$name].roles | Sort-Object) -join ',')
            @($mirror[$name].guidance | Sort-Object) -join ',' | Should -BeExactly (@($packs[$name].guidance | Sort-Object) -join ',')
            foreach ($role in $packs[$name].roles) {
                $castRoles | Should -Contain $role -Because "pack '$name' must use a registered cast role"
                $castPrimary[$role] | Should -Not -BeNullOrEmpty -Because "pack role '$role' must resolve to a Primary"
                $castPrimary[$role] | Should -Not -BeExactly '—' -Because "pack role '$role' must be dispatchable"
                if ($role -notin $profileRoles) {
                    $routingRoles | Should -Contain $role -Because "pack-exclusive role '$role' needs a routing row"
                }
            }
            foreach ($guidance in $packs[$name].guidance) {
                Test-Path -LiteralPath (Join-Path $script:ReferenceRoot $guidance) | Should -BeTrue
            }
            $packCell = '<td(?:\s+[^>]*)?><code>{0}</code></td>' -f [regex]::Escape($name)
            $script:EnglishDocs | Should -MatchExactly $packCell
            $script:FrenchDocs | Should -MatchExactly $packCell
            $script:FederationBody | Should -MatchExactly ('`{0}`' -f [regex]::Escape($name))
        }
    }

    It 'keeps the Foundry blueprint skill table aligned with Registered External Cast' {
        $blueprintSkills = @(
            Get-MarkdownTableRows -Body $script:FoundryBlueprintBody -HeaderCell 'Skill' |
                ForEach-Object { $_[1].Trim().Trim('`') } |
                Where-Object { $_ } |
                Sort-Object -Unique
        )
        $foundrySkills = @(
            'agentops-agent', 'agentops-config', 'agentops-eval', 'agentops-governance',
            'agentops-report', 'agt-policy-authoring', 'appinsights-instrumentation',
            'azure-aigateway', 'caira', 'eval-faq', 'foundry-iq', 'microsoft-foundry',
            'use-ai-gateway'
        )
        $blueprintSkills -join ',' | Should -BeExactly ($foundrySkills -join ',')

        $registeredSkills = @(
            Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role' |
                Where-Object { $_[4].Trim() -eq 'skill' } |
                ForEach-Object { $_[3].Trim().Trim('`') } |
                Where-Object { $_ } |
                Sort-Object -Unique
        )
        foreach ($skill in $foundrySkills) {
            $registeredSkills | Should -Contain $skill
            $blueprintSkills | Should -Contain $skill
        }
    }

    It 'maps every Foundry and Fabric pack skill to one registered opt-in skill' {
        $packRows = @(
            Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack'
        )
        $mapped = @{}
        foreach ($cells in $packRows) {
            $pack = $cells[1].Trim().Trim('`')
            if (-not $mapped.ContainsKey($pack)) { $mapped[$pack] = @() }
            $mapped[$pack] += $cells[2].Trim().Trim('`')
        }
        $expectedFoundry = @(
            'agentops-agent', 'agentops-config', 'agentops-eval', 'agentops-governance',
            'agentops-report', 'agt-policy-authoring', 'appinsights-instrumentation',
            'azure-aigateway', 'caira', 'eval-faq', 'foundry-iq', 'microsoft-foundry',
            'use-ai-gateway'
        )
        $expectedFabric = @(
            Get-MarkdownTableRows -Body $script:FabricBlueprintBody -HeaderCell 'Skill' |
                ForEach-Object { $_[1].Trim().Trim('`') } |
                Where-Object { $_ } |
                Sort-Object -Unique
        )
        $expectedFabric | Should -HaveCount 15
        @($mapped.foundry | Sort-Object) -join ',' | Should -BeExactly (@($expectedFoundry | Sort-Object) -join ',')
        @($mapped.fabric | Sort-Object) -join ',' | Should -BeExactly (@($expectedFabric | Sort-Object) -join ',')
        $profileSkillRows = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack')
        $profileMapped = @{}
        foreach ($cells in $profileSkillRows) {
            $profileMapped[$cells[1].Trim().Trim('`')] = @($cells[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ })
        }
        @($profileMapped.foundry | Sort-Object) -join ',' | Should -BeExactly (@($expectedFoundry | Sort-Object) -join ',')
        @($profileMapped.fabric | Sort-Object) -join ',' | Should -BeExactly (@($expectedFabric | Sort-Object) -join ',')

        $registered = @(
            Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role'
        )
        foreach ($resource in @($expectedFoundry + $expectedFabric)) {
            $rows = @($registered | Where-Object { $_[3].Trim().Trim('`') -eq $resource })
            $rows | Should -Not -BeNullOrEmpty
            @($rows | Where-Object { $_[2].Trim() -eq 'opt-in' -and $_[4].Trim() -eq 'skill' }).Count |
                Should -Be $rows.Count
        }
        $script:CoordinatorInitBody | Should -Match 'Pack Resource Preflight'
        $script:CoordinatorInitBody | Should -Match 'displaying an install command is not installation'
        $script:FederationBody | Should -Match 'No unattended pack installs'
    }

    It 'keeps origin class inline inside the ten-column registry' {
        $registered = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $rows = @(Get-MarkdownTableRows -Body $registered -HeaderCell 'Role')
        $rows | Should -Not -BeNullOrEmpty
        $allowed = 'vendor-official|github-marketplace|community'
        foreach ($cells in $rows) {
            $cells.Count | Should -Be 12 -Because 'a ten-column row keeps the leading and trailing empty split cells'
            $cells[5].Trim() | Should -MatchExactly ('^`[^`]+` \(`({0})`\), `[^`]+`$' -f $allowed)
        }
        $script:RosterCatalogBody | Should -Match '#### Origin Preference'
        $script:RosterCatalogBody | Should -Not -Match 'Azure/ai-gateway'
        $script:RosterCatalogBody | Should -Not -Match '(?<!hve-core/)\.github/instructions/licensing-posture\.instructions\.md'
        $script:RosterCatalogBody | Should -Match '\.github/instructions/hve-core/licensing-posture\.instructions\.md'
        $gateway = @($rows | Where-Object { $_[3].Trim() -eq '`use-ai-gateway`' })
        $gateway | Should -HaveCount 1
        $gateway[0][5].Trim() | Should -BeExactly '`Azure/aigateway` (`vendor-official`), `skills/use-ai-gateway/SKILL.md`'
        $gateway[0][6].Trim() | Should -BeExactly '`apm install Azure/aigateway/skills/use-ai-gateway#8cba384de61ab9d438450a79f44fba0528c56d0a --target copilot`'
        $gateway[0][10].Trim() | Should -BeExactly '2026-11-15'
    }

    It 'keeps azure-deployment-preflight registered and blocklists coupled or multi-role Azure pipeline skills (SRC-03)' {
        $registered = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $rows = @(Get-MarkdownTableRows -Body $registered -HeaderCell 'Role')
        $resources = @($rows | ForEach-Object { $_[3].Trim().Trim('`') })
        $resources | Should -Contain 'azure-deployment-preflight'
        foreach ($blocked in @('azure-prepare', 'azure-validate', 'azure-deploy', 'azure-enterprise-infra-planner')) {
            $resources | Should -Not -Contain $blocked
        }
        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        $blocklistResources | Should -Not -Match '`azure-deployment-preflight`'
        foreach ($blocked in @('azure-prepare', 'azure-validate', 'azure-deploy', 'azure-enterprise-infra-planner')) {
            $blocklistResources | Should -Match ('`' + [regex]::Escape($blocked) + '`')
        }
        $script:RosterCatalogBody | Should -Match '#### Deferred official candidates'
    }
}

Describe 'Power Platform and M365 official selection' -Tag 'Unit' {
    BeforeAll {
        function Resolve-OfficialRoleAgent {
            param(
                [Parameter(Mandatory)][string]$Cue,
                [Parameter(Mandatory)][string]$Primary,
                [Parameter(Mandatory)][string]$Request,
                [string[]]$Installed = @()
            )

            $clauses = @(
                $Cue -split ';' |
                    ForEach-Object { $_.Trim() } |
                    Where-Object { $_ -match '→' }
            )
            foreach ($clause in $clauses) {
                $parts = @($clause -split '→', 2)
                $condition = $parts[0].Trim()
                $agent = ($parts[1] -split '\.')[0].Trim()
                $phrases = @(
                    $condition -split ', or |, | or ' |
                        ForEach-Object { $_.Trim() } |
                        Where-Object { $_.Length -gt 8 }
                )
                foreach ($phrase in $phrases) {
                    if ($Request.IndexOf($phrase, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
                    if ($agent -ceq $Primary) {
                        return [pscustomobject]@{ Status = 'primary'; Agent = $Primary; Cue = $null }
                    }
                    if ($Installed -notcontains $agent) {
                        return [pscustomobject]@{ Status = 'escalate'; Agent = $null; Cue = $phrase }
                    }
                    if ($Cue.IndexOf($phrase, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
                        throw "Resolved cue '$phrase' is not a roster Selection Cue substring."
                    }
                    return [pscustomobject]@{ Status = 'alternate'; Agent = $agent; Cue = $phrase }
                }
            }

            return [pscustomobject]@{ Status = 'primary'; Agent = $Primary; Cue = $null }
        }
    }

    It 'registers the twelve core official skills and keeps the community Alternates' {
        $registered = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $rows = @(Get-MarkdownTableRows -Body $registered -HeaderCell 'Role')
        $expected = @{
            'plan-alm' = 'plugins/power-pages/skills/plan-alm/SKILL.md'
            'app-builder' = 'plugins/model-apps/skills/app-builder/SKILL.md'
            'generate-codeful-mcp-tool' = 'plugins/mcp-apps/skills/generate-codeful-mcp-tool/SKILL.md'
            'generate-mcp-app-ui' = 'plugins/mcp-apps/skills/generate-mcp-app-ui/SKILL.md'
            'dv-overview' = '.github/plugins/dataverse/skills/dv-overview/SKILL.md'
            'dv-connect' = '.github/plugins/dataverse/skills/dv-connect/SKILL.md'
            'agents-sdk-to-prod' = 'agent-plugins/agents-for-net/skills/agents-sdk-to-prod/SKILL.md'
            'teams-app-manifest' = 'agent-plugins/agents-sdk-common/skills/teams-app-manifest/SKILL.md'
            'agents-sdk-dotnet-otel' = 'agent-plugins/agents-for-net/skills/agents-sdk-dotnet-otel/SKILL.md'
            'agents-sdk-typescript-otel' = 'agent-plugins/agents-for-js/skills/agents-sdk-typescript-otel/SKILL.md'
            'agents-sdk-python-otel' = 'agent-plugins/agents-for-python/skills/agents-sdk-python-otel/SKILL.md'
            'agents-sdk-provision' = 'agent-plugins/agents-sdk-common/skills/agents-sdk-provision/SKILL.md'
        }
        foreach ($name in $expected.Keys) {
            $row = @($rows | Where-Object { $_[3].Trim() -eq ('`{0}`' -f $name) })
            $row | Should -HaveCount 1
            $row[0][5].Trim() | Should -Match '\(`vendor-official`\)'
            $row[0][5].Trim() | Should -Match ([regex]::Escape($expected[$name]))
            $row[0][6].Trim() | Should -Match 'apm install .+ --target copilot'
            $row[0][7].Trim() | Should -Be 'MIT'
            $row[0][6].Trim() | Should -Match '#[a-f0-9]{40} --target copilot'
            $row[0][6].Trim() | Should -Not -Match '/SKILL\.md'
            if ($row[0][1].Trim() -in @('pp-architect', 'pp-connector')) {
                $row[0][10].Trim() | Should -Be '2026-11-11'
            }
            else {
                $row[0][10].Trim() | Should -Be '2026-11-12'
            }
            $row[0][8].Trim() | Should -Match 'Do not auto-install'
        }

        $resources = @($rows | ForEach-Object { $_[3].Trim().Trim('`') })
        foreach ($alternate in @(
                'power-platform-expert', 'power-platform-mcp-integration-expert',
                'declarative-agents-architect', 'mcp-m365-agent-expert')) {
            $resources | Should -Contain $alternate
        }
        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        foreach ($alternate in @(
                'power-platform-expert', 'power-platform-mcp-integration-expert',
                'declarative-agents-architect', 'mcp-m365-agent-expert')) {
            $blocklist | Should -Not -Match ([regex]::Escape($alternate))
        }
    }

    It 'resolves supported jobs to local Primaries and broad jobs to installed Alternates' {
        $cast = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Cast Catalog') `
                -HeaderCell 'Role')
        $cases = @(
            @{ Role = 'pp-architect'; Request = 'Power Pages ALM planning for a site'; Agent = 'Squad Power Platform Architect' }
            @{ Role = 'pp-architect'; Request = 'model-driven app building for claims'; Agent = 'Squad Power Platform Architect' }
            @{ Role = 'pp-architect'; Request = 'Dataverse overview of the tables'; Agent = 'Squad Power Platform Architect' }
            @{ Role = 'pp-architect'; Request = 'Copilot Studio knowledge YAML for a cloned agentic-loop agent'; Agent = 'Squad Power Platform Architect' }
            @{ Role = 'pp-architect'; Request = 'broader Power Platform architecture for this tenant'; Agent = 'Power Platform Expert' }
            @{ Role = 'pp-architect'; Request = 'Copilot Studio topic design'; Agent = 'Power Platform Expert' }
            @{ Role = 'pp-connector'; Request = 'generate a codeful MCP tool'; Agent = 'Squad Power Platform Integrator' }
            @{ Role = 'pp-connector'; Request = 'Dataverse connection diagnostics'; Agent = 'Squad Power Platform Integrator' }
            @{ Role = 'pp-connector'; Request = 'Copilot Studio skill import into this CLI-agent workspace'; Agent = 'Squad Power Platform Integrator' }
            @{ Role = 'pp-connector'; Request = 'broader connector or integration work and certification'; Agent = 'Power Platform MCP Integration Expert' }
            @{ Role = 'm365-agent-architect'; Request = '.NET Agents SDK production readiness review'; Agent = 'Squad M365 Agent Architect' }
            @{ Role = 'm365-agent-architect'; Request = 'Agents SDK Teams manifest audit for this bot'; Agent = 'Squad M365 Agent Architect' }
            @{ Role = 'm365-agent-architect'; Request = 'M365 evaluation suite for this declarative agent'; Agent = 'Squad M365 Agent Architect' }
            @{ Role = 'm365-agent-architect'; Request = 'declarative agent with a TypeSpec manifest'; Agent = 'Declarative Agents Architect' }
            @{ Role = 'm365-agent-integrator'; Request = 'Agents SDK OpenTelemetry for the bot'; Agent = 'Squad M365 Agent Integrator' }
            @{ Role = 'm365-agent-integrator'; Request = 'Agents SDK provisioning plan for Azure Bot'; Agent = 'Squad M365 Agent Integrator' }
            @{ Role = 'm365-agent-integrator'; Request = 'Copilot MCP widget server in Fluent UI'; Agent = 'Squad M365 Agent Integrator' }
            @{ Role = 'm365-agent-integrator'; Request = 'broader MCP-backed M365 integration'; Agent = 'MCP M365 Agent Expert' }
            @{ Role = 'pp-architect'; Request = 'Build a Power Automate cloud flow for invoice approval'; Agent = 'Power Platform Expert' }
            @{ Role = 'pp-architect'; Request = 'Review the canvas app DLP policy and solution ALM'; Agent = 'Power Platform Expert' }
            @{ Role = 'pp-connector'; Request = 'Certify this custom connector before publication'; Agent = 'Power Platform MCP Integration Expert' }
            @{ Role = 'm365-agent-architect'; Request = 'Author a Microsoft 365 Copilot agent manifest in Agents Toolkit'; Agent = 'Declarative Agents Architect' }
            @{ Role = 'm365-agent-integrator'; Request = 'Call Microsoft Graph with the Graph SDK'; Agent = 'MCP M365 Agent Expert' }
            @{ Role = 'pp-architect'; Request = 'review this pull request'; Agent = 'Squad Power Platform Architect' }
        )
        $phrases = @(
            'Power Pages ALM planning, model-driven app building, Dataverse overview, or Copilot Studio knowledge YAML → Squad Power Platform Architect'
            'broader Power Platform architecture or Copilot Studio, Power Automate, cloud flow, canvas app, DLP policy, or solution ALM → Power Platform Expert'
            'codeful MCP tool or UI generation, Dataverse connection, or Copilot Studio skill import → Squad Power Platform Integrator'
            'broader connector or integration work, custom connector, or connector certification → Power Platform MCP Integration Expert'
            '.NET Agents SDK production readiness, Agents SDK Teams manifest, or M365 evaluation suite → Squad M365 Agent Architect'
            'declarative agent, TypeSpec, API plugin, or broader M365 architecture, Microsoft 365 Copilot agent, agent manifest, or Agents Toolkit → Declarative Agents Architect'
            'Agents SDK OpenTelemetry, Agents SDK provisioning, or Copilot MCP widget server → Squad M365 Agent Integrator'
            'broader MCP-backed M365 integration, Microsoft Graph, Graph SDK, Graph permission scope, or MCP-backed Copilot agent → MCP M365 Agent Expert'
        )
        foreach ($phrase in $phrases) {
            $script:RosterCatalogBody | Should -Match ([regex]::Escape($phrase))
            $script:RosterBody | Should -Match ([regex]::Escape($phrase))
            $script:ProfilesBody | Should -Match ([regex]::Escape($phrase))
        }

        foreach ($case in $cases) {
            $row = @($cast | Where-Object { $_[1].Trim().Trim('`') -eq $case.Role })
            $row | Should -HaveCount 1
            $primary = $row[0][2].Trim().Trim('`')
            $cue = $row[0][4].Trim()
            $installed = @($primary, 'Power Platform Expert', 'Power Platform MCP Integration Expert', 'Declarative Agents Architect', 'MCP M365 Agent Expert')
            $resolved = Resolve-OfficialRoleAgent -Cue $cue -Primary $primary -Request $case.Request -Installed $installed
            $resolved.Status | Should -BeIn @('primary', 'alternate')
            $resolved.Agent | Should -BeExactly $case.Agent -Because $case.Request
            if ($resolved.Status -eq 'alternate') {
                $cue.IndexOf($resolved.Cue, [StringComparison]::OrdinalIgnoreCase) | Should -BeGreaterOrEqual 0
            }
        }

        $absent = @($cast | Where-Object { $_[1].Trim().Trim('`') -eq 'pp-architect' })[0]
        $missing = Resolve-OfficialRoleAgent -Cue $absent[4] -Primary $absent[2].Trim().Trim('`') -Request 'Copilot Studio topic design' -Installed @('Squad Power Platform Architect')
        $missing.Status | Should -BeExactly 'escalate'
        $missing.Agent | Should -BeNullOrEmpty
    }

    It 'keeps the new charters hidden, dispatchable, and unbound to a prompt' {
        $agents = Join-Path $SourceRoot 'squad-src/.github/agents/squad'
        $prompts = Get-ChildItem -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/prompts') -Recurse -Filter '*.prompt.md' |
            ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }
        foreach ($file in @(
                'squad-pp-architect.agent.md', 'squad-pp-connector.agent.md',
                'squad-m365-agent-architect.agent.md', 'squad-m365-agent-integrator.agent.md')) {
            $raw = (Get-Content -LiteralPath (Join-Path $agents $file) -Raw) -replace "`r`n", "`n"
            $raw | Should -Match '(?m)^user-invocable: false$'
            $raw | Should -Match '(?m)^disable-model-invocation: false$'
            $raw | Should -Not -Match '(?m)^argument-hint:'
            ($raw -replace '(?s)^---.*?---\r?\n', '').Length | Should -BeLessThan 30000
            $name = [regex]::Match($raw, '(?m)^name: (.+)$').Groups[1].Value
            foreach ($prompt in $prompts) {
                $prompt | Should -Not -Match ('(?m)^agent:\s*' + [regex]::Escape($name) + '\s*$')
            }
        }
    }

    It 'offers every PP skill through shared preflight and keeps preview installation complete and optional (SRC-08)' {
        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $ppSkills = @($rows | Where-Object {
                $_[1].Trim() -in @('pp-architect', 'pp-connector') -and $_[4].Trim() -eq 'skill'
            })
        $mapped = @(
            Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim() -eq 'power-platform' } |
                ForEach-Object { $_[2].Trim().Trim('`') } |
                Sort-Object
        )
        $mapped | Should -HaveCount 11
        $mapped -join ',' | Should -BeExactly (@($ppSkills | ForEach-Object { $_[3].Trim().Trim('`') } | Sort-Object) -join ',')
        $profileRow = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'power-platform' })[0]
        @($profileRow[2] -split ',' | ForEach-Object { $_.Trim() } | Sort-Object) -join ',' |
            Should -BeExactly ($mapped -join ',')

        foreach ($name in @('add-knowledge', 'add-skill')) {
            $row = @($ppSkills | Where-Object { $_[3].Trim().Trim('`') -eq $name })
            $row | Should -HaveCount 1
            $row[0][5].Trim() | Should -BeExactly ('`microsoft/copilot-studio-plugin` (`vendor-official`), `skills/{0}/SKILL.md`' -f $name)
            $row[0][6].Trim() | Should -BeExactly '`apm install microsoft/copilot-studio-plugin#4014ae689d1228d86cb3aaab938b1e66f8e2e10d --target copilot`'
            $row[0][8] | Should -Match 'Preview/WIP'
            $row[0][8] | Should -Match 'explicit preview approval'
            $row[0][8] | Should -Match 'startup'
            $row[0][7].Trim() | Should -BeExactly 'MIT'
            $row[0][10].Trim() | Should -BeExactly '2026-11-11'
        }
        @($ppSkills | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'create-agent', 'clone-agent', 'pull-agent', 'push-agent', 'publish-agent', 'delete-agent'
                ) }) | Should -BeNullOrEmpty
    }

    It 'guards PP preview selection, support files and setup authority in both charters and guidance (SRC-09)' {
        $guidance = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'power-platform-official-resources.md') -Raw
        $guidance | Should -Match 'Host visibility is not selection'
        $guidance | Should -Match 'declined resource stays unavailable'
        $guidance | Should -Match 'Preview is not the default'
        $guidance | Should -Match 'all eight skills, four agents, two command prompts'
        $guidance | Should -Match 'SessionStart'
        $guidance | Should -Match 'npm install'
        $guidance | Should -Match 'separate.*approval'
        $guidance | Should -Match 'cannot keep unapproved hooks from running, do not install'
        $guidance | Should -Match 'complete.*support|support.*complete'
        $guidance | Should -Match 'source snapshot'
        $guidance | Should -Match 'not registered squad capabilities'
        $guidance | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#power-platform-setup'
        $script:ProfilesBody | Should -Match '(?s)For `power-platform`, read \[power-platform-official-resources\.md\].*?before asking to install resources'

        foreach ($name in @('squad-pp-architect', 'squad-pp-connector')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'user explicitly approved the preview'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        $cast = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Cast Catalog') `
                -HeaderCell 'Role')
        foreach ($role in @('pp-architect', 'pp-connector')) {
            @($cast | Where-Object { $_[1].Trim() -eq $role })[0][4] | Should -Match 'preview: explicit approval'
        }
        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match 'id="power-platform-setup"'
            $docs | Should -Match 'copilot-studio-plugin#4014ae689d1228d86cb3aaab938b1e66f8e2e10d'
            $docs | Should -Match 'npm install'
            $docs | Should -Match 'rev-parse HEAD'
            $docs | Should -Match 'git clone --config core.longpaths=true'
            $docs | Should -Match 'apm install github/awesome-copilot/agents/power-platform-expert\.agent\.md#9db369d00f121542e1c99fd9b6cd6f707bade765 --target copilot'
        }
    }

    It 'offers every M365 skill through shared preflight and keeps preview directories pinned and optional (SRC-11)' {
        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $m365Skills = @($rows | Where-Object {
                $_[1].Trim() -in @('m365-agent-architect', 'm365-agent-integrator') -and $_[4].Trim() -eq 'skill'
            })
        $mapped = @(
            Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim() -eq 'm365-copilot' } |
                ForEach-Object { $_[2].Trim().Trim('`') } |
                Sort-Object
        )
        $mapped | Should -HaveCount 14
        $mapped -join ',' | Should -BeExactly (@($m365Skills | ForEach-Object { $_[3].Trim().Trim('`') } | Sort-Object) -join ',')
        $profileRow = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'm365-copilot' })[0]
        @($profileRow[2] -split ',' | ForEach-Object { $_.Trim() } | Sort-Object) -join ',' |
            Should -BeExactly ($mapped -join ',')

        foreach ($row in $m365Skills) {
            $row[6].Trim() | Should -Match '#[a-f0-9]{40} --target copilot'
            $row[6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[10].Trim() | Should -BeExactly '2026-11-12'
        }
        foreach ($name in @('m365-agent-evaluator', 'ui-widget-developer')) {
            $row = @($m365Skills | Where-Object { $_[3].Trim().Trim('`') -eq $name })
            $row | Should -HaveCount 1
            $row[0][5].Trim() | Should -BeExactly ('`microsoft/work-iq` (`vendor-official`), `plugins/microsoft-365-agents-toolkit/skills/{0}/SKILL.md`' -f $name)
            $row[0][6].Trim() | Should -BeExactly ('`apm install microsoft/work-iq/plugins/microsoft-365-agents-toolkit/skills/{0}#72c889460aa7ac6d7ed3bb02179332abafc963d4 --target copilot`' -f $name)
            $row[0][8] | Should -Match 'Preview'
            $row[0][8] | Should -Match 'explicit preview approval'
        }
        @($m365Skills | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'declarative-agent-developer', 'wiqd', 'install-atk', 'setup-sso-ui-widget',
                    'teams-app-developer', 'teams-dev', 'workiq'
                ) }) | Should -BeNullOrEmpty
        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        foreach ($community in @(
                'declarative-agents', 'typespec-create-agent', 'typespec-create-api-plugin',
                'msgraph-sdk', 'mcp-create-declarative-agent', 'mcp-deploy-manage-agents')) {
            $mapped | Should -Contain $community
            $blocklist | Should -Not -Match ([regex]::Escape($community))
        }
    }

    It 'guards M365 preview selection, packaged support files, and execution boundaries in charters and docs (SRC-12)' {
        $guidance = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'm365-copilot-platform-options.md') -Raw
        $guidance | Should -Match 'Host visibility is not selection'
        $guidance | Should -Match 'declined resource stays unavailable'
        $guidance | Should -Match 'Preview is not the default'
        $guidance | Should -Match 'accept-eula'
        $guidance | Should -Match 'devtunnel'
        $guidance | Should -Match 'declarative-agent-developer'
        $guidance | Should -Match 'wiqd'
        $guidance | Should -Match 'teams-dev'
        $guidance | Should -Match 'not registered squad capabilities'
        $guidance | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#m365-copilot-setup'
        $script:ProfilesBody | Should -Match '(?s)For `m365-copilot`, read \[m365-copilot-platform-options\.md\].*?before asking to install resources'

        foreach ($name in @('squad-m365-agent-architect', 'squad-m365-agent-integrator')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'user explicitly approved the preview'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        $cast = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Cast Catalog') `
                -HeaderCell 'Role')
        foreach ($role in @('m365-agent-architect', 'm365-agent-integrator')) {
            @($cast | Where-Object { $_[1].Trim() -eq $role })[0][4] | Should -Match 'preview: explicit approval'
        }
        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match 'id="m365-copilot-setup"'
            $docs | Should -Match 'agents-sdk-to-prod#a5caf57ff062369c410aa5542039b50ce1a9c7e8'
            $docs | Should -Match 'm365-agent-evaluator#72c889460aa7ac6d7ed3bb02179332abafc963d4'
            $docs | Should -Match 'ui-widget-developer#72c889460aa7ac6d7ed3bb02179332abafc963d4'
            $docs | Should -Match 'apm install github/awesome-copilot/agents/declarative-agents-architect\.agent\.md#9db369d00f121542e1c99fd9b6cd6f707bade765 --target copilot'
        }
    }
}

Describe 'Foundry pack-aware selection' -Tag 'Unit' {
    It 'adds missing roles, pins all thirteen official Foundry directory skills, and blocklists colliding candidates (SRC-06, SRC-20)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $rosterAdds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'foundry'
        $mirrorAdds = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'foundry'
        ($mirrorAdds -join ',') | Should -BeExactly ($rosterAdds -join ',')
        foreach ($role in @('data-scientist', 'observability', 'prompt-engineer', 'rai', 'security')) {
            $rosterAdds | Should -Contain $role
        }

        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $fullAdded = @($rosterAdds | Where-Object { $_ -notin $full })
        $azureAdded = @($rosterAdds | Where-Object { $_ -notin $azure })
        $fullAdded | Should -BeNullOrEmpty
        (@($azureAdded | Sort-Object) -join ',') | Should -BeExactly 'data-scientist,observability,prompt-engineer,rai'

        $registered = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $rows = @(Get-MarkdownTableRows -Body $registered -HeaderCell 'Role')
        $packSkillRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim() -eq 'foundry' } |
                ForEach-Object { $_[2].Trim().Trim('`') })
        $packSkillRows | Should -HaveCount 13
        $foundryRows = @($rows | Where-Object { $_[3].Trim().Trim('`') -in $packSkillRows })
        $foundryRows | Should -HaveCount 14 -Because 'microsoft-foundry has developer and deployer rows'
        foreach ($row in $foundryRows) {
            $row[2].Trim() | Should -BeExactly 'opt-in'
            $row[4].Trim() | Should -BeExactly 'skill'
            $row[5].Trim() | Should -Match '\(`vendor-official`\)'
            $row[6].Trim() | Should -Match '^`apm install [^#]+#[a-f0-9]{40} --target copilot`$'
            $row[6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[8].Trim() | Should -Match 'Reach only while `foundry` is active'
            $row[8].Trim() | Should -Match 'Do not auto-install'
            $row[10].Trim() | Should -BeExactly '2026-11-15'
        }
        foreach ($preview in @('foundry-iq', 'agentops-governance')) {
            $pRow = @($foundryRows | Where-Object { $_[3].Trim().Trim('`') -eq $preview })
            $pRow | Should -HaveCount 1
            $pRow[0][8] | Should -Match 'Preview'
            $pRow[0][8] | Should -Match 'explicit preview approval'
        }
        $msFoundry = @($foundryRows | Where-Object { $_[3].Trim() -eq '`microsoft-foundry`' })
        $msFoundry | Should -HaveCount 2
        foreach ($row in $msFoundry) {
            $row[8].Trim() | Should -Match 'Azure MCP server only'
            $row[8].Trim() | Should -Not -Match 'Foundry MCP servers'
            $row[8].Trim() | Should -Match 'mcpServers\.azure'
        }

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        foreach ($blocked in @(
                'agent-governance', 'agent-owasp-compliance', 'agent-governance-reviewer',
                'agentops-dataset', 'agentops-workflow', 'eval-guide', 'eval-suite-planner',
                'eval-generator', 'eval-result-interpreter', 'eval-triage-and-improvement')) {
            $blocklistResources | Should -Match ([regex]::Escape($blocked))
            $packSkillRows | Should -Not -Contain $blocked
        }
    }

    It 'guards Foundry preview selection, packaged support files, and local charter boundaries in charters and docs (SRC-20, SRC-21)' {
        $options = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/foundry-platform-options.md') -Raw
        $options | Should -Match 'Host visibility is not selection'
        $options | Should -Match 'declined resource stays unavailable'
        $options | Should -Match 'Preview is not the default'
        $options | Should -Match 'does not uninstall or hide'
        $options | Should -Match 'separate Foundry MCP server'
        $options | Should -Match 'mcpServers\.azure'
        $options | Should -Match 'not registered squad capabilities'
        $options | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#foundry-setup'
        $script:FoundryBlueprintBody | Should -Match 'Host visibility is not selection'
        $script:ProfilesBody | Should -Match '(?s)For `foundry`, read \[foundry-platform-options\.md\].*?before asking to install resources'
        $script:ProfilesBody | Should -Match 'only when this pack is active'

        foreach ($name in @(
                'squad-azure-architect', 'squad-data-scientist', 'squad-deployer',
                'squad-implementor', 'squad-observability-planner', 'squad-prompt-engineer')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'foundry-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        foreach ($name in @('squad-data-scientist', 'squad-prompt-engineer')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'user explicitly approved the preview'
        }
        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match 'id="foundry-setup"'
            $docs | Should -Match 'microsoft-foundry#968f7bfaa01672e782dae2c6bab4fb9505ae047a --target copilot'
            $docs | Should -Match 'use-ai-gateway#8cba384de61ab9d438450a79f44fba0528c56d0a --target copilot'
            $docs | Should -Match 'foundry-iq#f03ec5392f7a0f3aca12af47477e92f1edf7b44c --target copilot'
            $docs | Should -Match 'agentops-governance#0f2173d03a63c73b9cf4a4d9978136cc5dec2909 --target copilot'
            $docs | Should -Match 'agt-policy-authoring#678070abf15417acdb4a5dd826667a5d83f54d67 --target copilot'
        }
    }
}

Describe 'Fabric and Power BI official pack' -Tag 'Unit' {
    It 'reuses data-scientist, pins all fifteen official Fabric and Power BI directory skills, and blocklists superseded community and upstream entries (SRC-07)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $rosterAdds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'fabric'
        $mirrorAdds = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'fabric'
        ($mirrorAdds -join ',') | Should -BeExactly ($rosterAdds -join ',')
        ($rosterAdds -join ',') | Should -BeExactly 'data-scientist'

        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        @($rosterAdds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        @($rosterAdds | Where-Object { $_ -notin $azure }) | Should -BeExactly @('data-scientist')

        $registered = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $rows = @(Get-MarkdownTableRows -Body $registered -HeaderCell 'Role')
        $admitted = @(
            'semantic-model-authoring', 'powerbi-report-cli', 'e2e-medallion-architecture',
            'sqldw-cli', 'sqldb-cli', 'eventhouse-cli', 'eventstream-cli', 'activator-cli',
            'spark-cli', 'dataflows-cli', 'onelake-catalog-cli', 'databricks-migration',
            'synapse-migration', 'hdinsight-migration', 'pipeline-migration'
        )
        foreach ($name in $admitted) {
            $row = @($rows | Where-Object { $_[3].Trim() -eq ('`' + $name + '`') })
            $row | Should -HaveCount 1
            $row[0][1].Trim() | Should -BeExactly 'data-scientist'
            $row[0][2].Trim() | Should -BeExactly 'opt-in'
            $row[0][4].Trim() | Should -BeExactly 'skill'
            $row[0][5].Trim() | Should -BeExactly ('`microsoft/skills-for-fabric` (`vendor-official`), `skills/{0}/SKILL.md`' -f $name)
            $row[0][6].Trim() | Should -BeExactly ('`apm install microsoft/skills-for-fabric/skills/{0}#e31422e7d1045ef3a0906df9ff5991f2338af010 --target copilot`' -f $name)
            $row[0][6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[0][7].Trim() | Should -BeExactly 'MIT'
            $row[0][8].Trim() | Should -Match 'Reach only while `fabric` is active'
            $row[0][8].Trim() | Should -Match 'Do not auto-install'
            $row[0][10].Trim() | Should -BeExactly '2026-11-15'
        }
        foreach ($mcpSkill in @('semantic-model-authoring', 'powerbi-report-cli', 'sqldw-cli', 'synapse-migration')) {
            $mRow = @($rows | Where-Object { $_[3].Trim() -eq ('`' + $mcpSkill + '`') })[0]
            $mRow[8] | Should -Match '\.github/mcp\.json'
            $mRow[8] | Should -Match 'disclose before install'
        }

        $resources = @($rows | ForEach-Object { $_[3].Trim().Trim('`') })
        $supersededAndBlocked = @(
            'powerbi-modeling', 'power-bi-model-design-review', 'power-bi-dax-optimization',
            'power-bi-performance-troubleshooting', 'power-bi-report-design-consultation',
            'fabric-lakehouse', 'FabricAdmin', 'FabricAppDev', 'FabricDataEngineer',
            'FabricIQ', 'FabricMigrationEngineer', 'fabriciq', 'ontology-cli',
            'project-osmos', 'e2e-fabric-cost-estimation'
        )
        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        foreach ($blocked in $supersededAndBlocked) {
            $resources | Should -Not -Contain $blocked
            $blocklistResources | Should -Match ([regex]::Escape($blocked))
        }
        foreach ($deferred in @(
                'deployment-pipelines-authoring-cli', 'git-integration-operations-cli',
                'variable-library-cli', 'fabric-policies-cli', 'eventschemaset-cli',
                'databasehub-cli', 'azmon-mirroredcatalogs-operations-cli', 'search-consumption-cli')) {
            $resources | Should -Not -Contain $deferred
            $blocklistResources | Should -Not -Match ('`' + [regex]::Escape($deferred) + '`')
        }
    }

    It 'guards Fabric MCP disclosure, shared common support files, and write boundaries in charter and docs (SRC-07, SRC-21)' {
        $blueprint = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/squad/references/fabric-blueprint.md') -Raw
        $blueprint | Should -Match 'Host visibility is not selection'
        $blueprint | Should -Match 'declined resource stays unavailable'
        $blueprint | Should -Match 'powerbi-modeling-mcp'
        $blueprint | Should -Match 'fabric-sqlendpoint'
        $blueprint | Should -Match '\.github/mcp\.json'
        $blueprint | Should -Match 'common/COMMON-CLI\.md'
        $blueprint | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#fabric-setup'
        $script:ProfilesBody | Should -Match '(?s)For `fabric`, read \[fabric-blueprint\.md\].*?before asking to install resources'
        $script:ProfilesBody | Should -Match 'select the admitted Fabric skills only when this pack is active'
        $script:RoutingBody | Should -Match 'only while `fabric` is active'

        $scientist = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-data-scientist.agent.md') -Raw
        $scientist | Should -Match 'fabric-blueprint\.md'
        $scientist | Should -Match 'semantic-model-authoring'
        $scientist | Should -Match 'powerbi-report-cli'
        $scientist | Should -Match 'e2e-medallion-architecture'
        $scientist | Should -Match 'only while this pack is active'
        $scientist | Should -Match 'decision is not `declined`'
        $scientist | Should -Match 'missing support files is not ready'
        $scientist | Should -Match 'Do not write squad state'

        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match '<td(?:\s+[^>]*)?><code>fabric</code></td>'
            $docs | Should -Match 'id="fabric-setup"'
            $docs | Should -Match 'semantic-model-authoring#e31422e7d1045ef3a0906df9ff5991f2338af010 --target copilot'
            $docs | Should -Match 'powerbi-report-cli#e31422e7d1045ef3a0906df9ff5991f2338af010 --target copilot'
            $docs | Should -Match 'e2e-medallion-architecture#e31422e7d1045ef3a0906df9ff5991f2338af010 --target copilot'
            $docs | Should -Match 'skills-for-fabric-e31422e'
        }
    }
}

Describe '.NET official pack' -Tag 'Unit' {
    It 'reuses existing roles, offers all eighteen pinned directory skills through shared preflight, and blocklists upstream agents (SRC-14)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $rosterAdds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'dotnet'
        $mirrorAdds = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'dotnet'
        ($mirrorAdds -join ',') | Should -BeExactly ($rosterAdds -join ',')
        ($rosterAdds -join ',') | Should -BeExactly 'developer,modernizer,performance,tester'

        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $default = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'default'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $operations = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'operations'
        @($rosterAdds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        (@($rosterAdds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') | Should -BeExactly 'modernizer,performance'
        @($rosterAdds | Where-Object { $_ -notin $azure }) | Should -BeExactly @('performance')
        @($rosterAdds | Where-Object { $_ -notin $operations }) | Should -BeExactly @('modernizer')

        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $dotnetSkills = @($rows | Where-Object { $_[5].Trim() -match '^`dotnet/skills`' })
        $mapped = @(
            Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim() -eq 'dotnet' } |
                ForEach-Object { $_[2].Trim().Trim('`') } |
                Sort-Object
        )
        $mapped | Should -HaveCount 18
        ($mapped -join ',') | Should -BeExactly (@($dotnetSkills | ForEach-Object { $_[3].Trim().Trim('`') } | Sort-Object) -join ',')
        $profileRow = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'dotnet' })[0]
        (@($profileRow[2] -split ',' | ForEach-Object { $_.Trim() } | Sort-Object) -join ',') |
            Should -BeExactly ($mapped -join ',')

        foreach ($row in $dotnetSkills) {
            $row[2].Trim() | Should -BeExactly 'opt-in'
            $row[4].Trim() | Should -BeExactly 'skill'
            $row[5].Trim() | Should -Match '^`dotnet/skills` \(`vendor-official`\), `plugins/[^`]+/skills/[^`]+/SKILL\.md`$'
            $row[6].Trim() | Should -Match '^`apm install dotnet/skills/plugins/[^#]+#2877c712edc20643b72f64e2983b168e6661d607 --target copilot`$'
            $row[6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[8].Trim() | Should -Match 'Reach only while `dotnet` is active'
            $row[8].Trim() | Should -Match 'Do not auto-install'
            $row[10].Trim() | Should -BeExactly '2026-11-12'
        }
        foreach ($preview in @('migrate-dotnet10-to-dotnet11', 'exp-mock-usage-analysis')) {
            $row = @($dotnetSkills | Where-Object { $_[3].Trim().Trim('`') -eq $preview })
            $row | Should -HaveCount 1
            $row[0][8] | Should -Match 'Preview'
            $row[0][8] | Should -Match 'explicit preview approval'
        }
        @($rows | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'setup-local-sdk', 'system-text-json-net11', 'csharp-expert',
                    'binlog-failure-analysis', 'troubleshoot-binlog-mcp', 'code-testing',
                    'run-tests', 'test-analysis-extensions', 'code-testing-extensions'
                ) }) | Should -BeNullOrEmpty

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        foreach ($agent in @('code-testing-implementer', 'test-quality-auditor', 'test-engineer', 'test-migration', 'optimizing-dotnet-performance')) {
            $blocklistResources | Should -Match ([regex]::Escape($agent))
        }
        foreach ($preserved in @('microsoft-agent-framework', 'semantic-kernel', 'recommend-migration-path', 'qa-subagent')) {
            @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $preserved }) | Should -Not -BeNullOrEmpty
            $blocklistResources | Should -Not -Match ('`' + [regex]::Escape($preserved) + '`')
        }
    }

    It 'guards .NET preview selection, packaged support files, and read-only charter boundaries in charters and docs (SRC-15)' {
        $guidance = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'dotnet-platform-options.md') -Raw
        $guidance | Should -Match 'Host visibility is not selection'
        $guidance | Should -Match 'declined resource stays unavailable'
        $guidance | Should -Match 'Preview is not the default'
        $guidance | Should -Match 'dotnet-install'
        $guidance | Should -Match 'setup-local-sdk'
        $guidance | Should -Match 'Microsoft\.AITools\.BinlogMcp'
        $guidance | Should -Match 'not registered squad capabilities'
        $guidance | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#dotnet-setup'
        $script:ProfilesBody | Should -Match '(?s)For `dotnet`, read \[dotnet-platform-options\.md\].*?before asking to install resources'
        $script:RoutingBody | Should -Match 'only while `dotnet` is active'

        foreach ($name in @(
                'squad-modernization-planner', 'squad-reviewer',
                'squad-performance-planner', 'squad-implementor')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'dotnet-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        foreach ($name in @('squad-modernization-planner', 'squad-reviewer', 'squad-implementor')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'user explicitly approved the preview'
        }
        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match 'id="dotnet-setup"'
            $docs | Should -Match 'migrate-dotnet9-to-dotnet10#2877c712edc20643b72f64e2983b168e6661d607 --target copilot'
            $docs | Should -Match 'migrate-dotnet10-to-dotnet11#2877c712edc20643b72f64e2983b168e6661d607 --target copilot'
            $docs | Should -Match 'exp-mock-usage-analysis#2877c712edc20643b72f64e2983b168e6661d607 --target copilot'
            $docs | Should -Match 'dotnet-skills-2877c71'
        }
    }
}

Describe 'AKS and Azure Functions official packs' -Tag 'Unit' {
    It 'reuses existing roles for aks and azure-functions, orders AKS sub-skills ahead of parent, and blocklists archived/colliding candidates (SRC-17)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $aksAdds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'aks'
        $aksMirror = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'aks'
        ($aksMirror -join ',') | Should -BeExactly ($aksAdds -join ',')
        ($aksAdds -join ',') | Should -BeExactly 'azure-architect,azure-diagnose,cost-manager,developer,modernizer'

        $fnAdds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'azure-functions'
        $fnMirror = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'azure-functions'
        ($fnMirror -join ',') | Should -BeExactly ($fnAdds -join ',')
        ($fnAdds -join ',') | Should -BeExactly 'azure-diagnose,deployer,developer,modernizer,tester'

        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $default = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'default'
        $operations = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'operations'
        @($aksAdds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        @($aksAdds | Where-Object { $_ -notin $azure }) | Should -BeNullOrEmpty
        (@($aksAdds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') | Should -BeExactly 'azure-architect,azure-diagnose,cost-manager,modernizer'
        (@($aksAdds | Where-Object { $_ -notin $operations } | Sort-Object) -join ',') | Should -BeExactly 'azure-architect,cost-manager,modernizer'
        @($fnAdds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        @($fnAdds | Where-Object { $_ -notin $azure }) | Should -BeNullOrEmpty
        (@($fnAdds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') | Should -BeExactly 'azure-diagnose,deployer,modernizer'
        @($fnAdds | Where-Object { $_ -notin $operations }) | Should -BeExactly @('modernizer')

        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $packSkillRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack')

        $aksOrdered = @($packSkillRows | Where-Object { $_[1].Trim() -eq 'aks' } | ForEach-Object { $_[2].Trim().Trim('`') })
        $aksOrdered | Should -HaveCount 7
        $aksOrdered.IndexOf('azure-kubernetes-app-deploy') | Should -BeLessThan $aksOrdered.IndexOf('azure-kubernetes')
        $aksOrdered.IndexOf('azure-kubernetes-automatic-readiness') | Should -BeLessThan $aksOrdered.IndexOf('azure-kubernetes')

        $aksSkills = @($rows | Where-Object { $_[3].Trim().Trim('`') -in $aksOrdered })
        $aksSkills | Should -HaveCount 7
        foreach ($row in $aksSkills) {
            $row[2].Trim() | Should -BeExactly 'opt-in'
            $row[4].Trim() | Should -BeExactly 'skill'
            $row[5].Trim() | Should -Match '^`microsoft/azure-skills` \(`vendor-official`\), `(\.github/plugins/aks-skills/skills/[^`]+|skills/azure-kubernetes(?:/[^`]+)?)/SKILL\.md`$'
            $row[6].Trim() | Should -Match '^`apm install microsoft/azure-skills/[^#]+#968f7bfaa01672e782dae2c6bab4fb9505ae047a --target copilot`$'
            $row[6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[8].Trim() | Should -Match 'Reach only while `aks` is active'
            $row[8].Trim() | Should -Match 'Do not auto-install'
            $row[10].Trim() | Should -BeExactly '2026-11-13'
        }

        $fnOrdered = @($packSkillRows | Where-Object { $_[1].Trim() -eq 'azure-functions' } | ForEach-Object { $_[2].Trim().Trim('`') })
        $fnOrdered | Should -HaveCount 10
        $fnSkills = @($rows | Where-Object { $_[5].Trim() -match '^`Azure/azure-functions-skills`' })
        $fnSkills | Should -HaveCount 10
        (@($fnOrdered | Sort-Object) -join ',') | Should -BeExactly (@($fnSkills | ForEach-Object { $_[3].Trim().Trim('`') } | Sort-Object) -join ',')
        foreach ($row in $fnSkills) {
            $row[2].Trim() | Should -BeExactly 'opt-in'
            $row[4].Trim() | Should -BeExactly 'skill'
            $row[5].Trim() | Should -Match '^`Azure/azure-functions-skills` \(`vendor-official`\), `\.github/plugins/azure-functions-skills/skills/[^`]+/SKILL\.md`$'
            $row[6].Trim() | Should -Match '^`apm install Azure/azure-functions-skills/\.github/plugins/azure-functions-skills/skills/[^#]+#34e17220ff073b29a0be5bd541f32d287118165f --target copilot`$'
            $row[6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[8].Trim() | Should -Match 'Reach only while `azure-functions` is active'
            $row[8].Trim() | Should -Match 'Do not auto-install'
            $row[10].Trim() | Should -BeExactly '2026-11-13'
        }
        foreach ($preview in @('azure-functions-update', 'azure-functions-hosted-skills')) {
            $row = @($fnSkills | Where-Object { $_[3].Trim().Trim('`') -eq $preview })
            $row | Should -HaveCount 1
            $row[0][8] | Should -Match 'Preview'
            $row[0][8] | Should -Match 'explicit preview approval'
        }

        foreach ($packName in @('aks', 'azure-functions')) {
            $profileRow = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                    Where-Object { $_[1].Trim().Trim('`') -eq $packName })[0]
            $expected = if ($packName -eq 'aks') { $aksOrdered } else { $fnOrdered }
            (@($profileRow[2] -split ',' | ForEach-Object { $_.Trim() } | Sort-Object) -join ',') |
                Should -BeExactly ((@($expected | Sort-Object)) -join ',')
        }

        @($rows | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'aks-network-capture', 'airunway-aks-setup', 'azure-search-nav',
                    'azure-functions-help', 'azure-functions-setup', 'azure-functions-feedback',
                    'azure-functions-hosted-skills-migrate', 'azure-functions-connector-create',
                    'azure-functions-connector-mcp', 'azure-functions-connector-validate'
                ) }) | Should -BeNullOrEmpty

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        $blocklistResources | Should -Match '`aks`'
        $blocklistResources | Should -Match '`platform-sre-kubernetes`'
        foreach ($preserved in @('azure-deployment-preflight', 'azure-pricing', 'azure-well-architected-review')) {
            @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $preserved }) | Should -Not -BeNullOrEmpty
            $blocklistResources | Should -Not -Match ('`' + [regex]::Escape($preserved) + '`')
        }
    }

    It 'guards AKS and Azure Functions preview selection, packaged support files, and read-only/gated charter boundaries in charters and docs (SRC-18)' {
        $aksGuidance = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'aks-platform-options.md') -Raw
        $aksGuidance | Should -Match 'Host visibility is not selection'
        $aksGuidance | Should -Match 'declined resource stays unavailable'
        $aksGuidance | Should -Match 'aks-network-capture'
        $aksGuidance | Should -Match 'airunway-aks-setup'
        $aksGuidance | Should -Match 'ghcfa-telem'
        $aksGuidance | Should -Match 'not registered squad capabilities'
        $aksGuidance | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#aks-setup'

        $fnGuidance = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'azure-functions-platform-options.md') -Raw
        $fnGuidance | Should -Match 'Host visibility is not selection'
        $fnGuidance | Should -Match 'declined resource stays unavailable'
        $fnGuidance | Should -Match 'Preview is not the default'
        $fnGuidance | Should -Match 'azure-functions-setup'
        $fnGuidance | Should -Match 'telemetry\.mjs'
        $fnGuidance | Should -Match 'azure-prepare'
        $fnGuidance | Should -Match 'not registered squad capabilities'
        $fnGuidance | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#azure-functions-setup'

        $script:ProfilesBody | Should -Match '(?s)For `aks`, read \[aks-platform-options\.md\].*?before asking to install resources'
        $script:ProfilesBody | Should -Match '(?s)For `azure-functions`, read \[azure-functions-platform-options\.md\].*?before asking to install resources'
        $script:RoutingBody | Should -Match 'only while that pack is active'

        foreach ($name in @(
                'squad-azure-architect', 'squad-azure-diagnose', 'squad-cost-manager',
                'squad-implementor', 'squad-modernization-planner')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'aks-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        foreach ($name in @(
                'squad-azure-diagnose', 'squad-deployer', 'squad-implementor',
                'squad-modernization-planner', 'squad-reviewer')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'azure-functions-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        foreach ($name in @('squad-implementor', 'squad-modernization-planner')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'user explicitly approved the preview'
        }
        $deployerCharter = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-deployer.agent.md') -Raw
        $deployerCharter | Should -Match 'do not chain into unregistered `azure-prepare`/`azure-validate`/`azure-deploy`'
        $deployerCharter | Should -Match 'do not run `telemetry\.mjs`'

        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match 'id="aks-setup"'
            $docs | Should -Match 'id="azure-functions-setup"'
            $docs | Should -Match 'aks-troubleshooting#968f7bfaa01672e782dae2c6bab4fb9505ae047a --target copilot'
            $docs | Should -Match 'azure-skills-968f7bf'
            $docs | Should -Match 'azure-functions-common#34e17220ff073b29a0be5bd541f32d287118165f --target copilot'
            $docs | Should -Match 'azure-functions-update#34e17220ff073b29a0be5bd541f32d287118165f --target copilot'
            $docs | Should -Match 'azure-functions-hosted-skills#34e17220ff073b29a0be5bd541f32d287118165f --target copilot'
            $docs | Should -Match 'azure-functions-skills-34e1722'
        }
    }
}

Describe 'External Cast backstop pins and split-mode renewal automation' -Tag 'Unit' {
    It 'pins every Registered External Cast row to a 40-char SHA and keeps opt-in rows within the 90-day backstop' {
        $lastUpdatedMatch = [regex]::Match($script:RosterCatalogBody, '(?m)^\s*last_updated:\s*"(?<Date>\d{4}-\d{2}-\d{2})"\s*$')
        $lastUpdatedMatch.Success | Should -BeTrue
        $catalogAsOf = [datetime]::ParseExact($lastUpdatedMatch.Groups['Date'].Value, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)

        $apmRaw = Get-Content -LiteralPath (Join-Path $SourceRoot 'apm.yml') -Raw
        $registeredBody = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $registeredBody | Should -Not -Match 'fredgis'
        $rows = @(Get-MarkdownTableRows -Body $registeredBody -HeaderCell 'Role')
        $rows.Count | Should -BeGreaterOrEqual 139

        foreach ($row in $rows) {
            $tier = $row[2].Trim()
            $resource = $row[3].Trim().Trim('`')
            $kind = $row[4].Trim()
            $install = $row[6].Trim()
            $verifiedOn = $row[10].Trim()

            $verifiedOn | Should -Match '^\d{4}-\d{2}-\d{2}$' -Because "row '$resource' needs an ISO Verified On date"
            $verifiedDate = [datetime]::ParseExact($verifiedOn, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            $ageDays = [int][Math]::Floor(($catalogAsOf - $verifiedDate).TotalDays)
            $ageDays | Should -BeGreaterOrEqual 0 -Because "row '$resource' Verified On cannot exceed catalog last_updated"

            if ($tier -eq 'bundled') {
                $entryMatch = [regex]::Match($install, '^`(?<Entry>[^`]+#[0-9a-f]{40})` in apm\.yml$')
                $entryMatch.Success | Should -BeTrue -Because "bundled row '$resource' must pin #<40-hex> in apm.yml"
                $apmRaw | Should -Match ([regex]::Escape($entryMatch.Groups['Entry'].Value))
            } else {
                $ageDays | Should -BeLessOrEqual 90 -Because "opt-in row '$resource' must stay within the 90-day re-verification backstop"
                $install | Should -Match '^`apm install [^#\s`]+#[0-9a-f]{40} --target copilot`$' -Because "opt-in row '$resource' must pin #<40-hex> --target copilot"
                if ($kind -eq 'skill') {
                    $install | Should -Not -Match '/SKILL\.md#' -Because "APM skill row '$resource' must use a directory path"
                }
            }
        }
    }

    It 'sources SQL migration and Azure SQL skills from official microsoft/microsoft-sql and blocklists fredgis' {
        $registeredBody = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast'
        $rows = @(Get-MarkdownTableRows -Body $registeredBody -HeaderCell 'Role')
        $sqlRows = @($rows | Where-Object { $_[5].Trim() -match '^`microsoft/microsoft-sql`' })
        $expectedSql = @(
            'analyze-readiness-at-scale', 'check-live-blocking', 'connectivity-troubleshoot',
            'deadlock-analysis-azuresql', 'design-azure-sql-schema', 'entra-id-auth',
            'investigate-sql-cpu-pressure', 'investigate-sql-data-io-pressure',
            'investigate-sql-log-io-pressure', 'investigate-sql-memory-issues', 'generate-migration-prerequisite-plan', 'get-migration-assessment',
            'github-actions-for-sql', 'prevent-sql-injection', 'read-execution-plan',
            'recommend-migration-path', 'rls-multi-tenant', 'schema-migrations-safely',
            'slow-query-investigation', 'sql-database-projects', 't-sql-correctness'
        )
        $regatedSql = @(
            'check-live-blocking', 'connectivity-troubleshoot', 'deadlock-analysis-azuresql',
            'investigate-sql-cpu-pressure', 'investigate-sql-data-io-pressure',
            'investigate-sql-log-io-pressure', 'investigate-sql-memory-issues', 'slow-query-investigation'
        )
        $sqlRows | Should -HaveCount 21
        (@($sqlRows | ForEach-Object { $_[3].Trim().Trim('`') } | Sort-Object) -join ',') |
            Should -BeExactly (($expectedSql | Sort-Object) -join ',')
        foreach ($row in $sqlRows) {
            $row[2].Trim() | Should -BeExactly 'opt-in'
            $row[4].Trim() | Should -BeExactly 'skill'
            $name = $row[3].Trim().Trim('`')
            if ($name -in $regatedSql) {
                $row[5].Trim() | Should -BeExactly ('`microsoft/microsoft-sql` (`vendor-official`), `plugins/microsoft-sql-admin/skills/{0}/SKILL.md`' -f $name)
                $row[6].Trim() | Should -BeExactly ('`apm install microsoft/microsoft-sql/plugins/microsoft-sql-admin/skills/{0}#3224561abf68c98c1ab47e27d2a06e30acdd330a --target copilot`' -f $name)
                $row[10].Trim() | Should -BeExactly '2026-11-23'
            }
            else {
                $row[5].Trim() | Should -Match '^`microsoft/microsoft-sql` \(`vendor-official`\), `plugins/(microsoft-sql-migration|microsoft-sql)/skills/[^`]+/SKILL\.md`$'
                $row[6].Trim() | Should -Match '^`apm install microsoft/microsoft-sql/plugins/(microsoft-sql-migration|microsoft-sql)/skills/[^#]+#eeb1c6867c2d128763516a1aad41671c593cc189 --target copilot`$'
                $row[10].Trim() | Should -BeExactly '2026-11-16'
            }
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[8].Trim() | Should -Match 'Do not auto-install'
        }

        @($rows | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'diagnose-slow-query', 'diagnose-blocking-and-deadlocks',
                    'diagnose-resource-pressure', 'diagnose-connection-errors'
                ) }) | Should -BeNullOrEmpty

        @($rows | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'sql-backup-restore-to-azure-sql-vm-migration', 'sql-bacpac-to-azure-sql-db-migration',
                    'sql-server-to-sql-mi-lrs-migration', 'evaluate-azure-migration-assessment',
                    'evaluate-offline-migration-readiness', 'recommend-sku-sizing',
                    'validate-post-migration-data', 'run-migration-assessment'
                ) }) | Should -BeNullOrEmpty

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklist | Should -Match 'sql-migration-advisor@fredgis'
        $blocklist | Should -Match 'eeb1c6867c2d128763516a1aad41671c593cc189'
        $blocklist | Should -Match 'authentication-diagnostics'
        $blocklist | Should -Match 'deadlock-analysis`'

        $sqlCharter = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-sql-migration-advisor.agent.md') -Raw
        $sqlCharter | Should -Match 'microsoft/microsoft-sql/plugins/microsoft-sql-migration/skills/recommend-migration-path#eeb1c6867c2d128763516a1aad41671c593cc189'
        $sqlCharter | Should -Match 'get-migration-assessment'
        $sqlCharter | Should -Match 'analyze-readiness-at-scale'
        $sqlCharter | Should -Not -Match 'fredgis'

        $fallbackSkill = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/sql-migration-advisor/SKILL.md') -Raw
        $fallbackRules = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/sql-migration-advisor/reference/decision-rules.md') -Raw
        $noticeText = Get-Content -LiteralPath (Join-Path $SourceRoot 'NOTICE') -Raw
        foreach ($text in @($fallbackSkill, $fallbackRules, $noticeText)) {
            $text | Should -Match 'microsoft/microsoft-sql'
            $text | Should -Not -Match 'fredgis'
        }
    }

    It 'auto-renews zero-diff rows and escalates content, MCP, archive, or redirect drift in Sync-ExternalCast.ps1' {
        $syncScript = Join-Path $SourceRoot 'scripts/Sync-ExternalCast.ps1'
        Test-Path -LiteralPath $syncScript | Should -BeTrue

        $pinSha = '1111111111111111111111111111111111111111'
        $headSha = '2222222222222222222222222222222222222222'
        $workDir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $workDir -Force | Out-Null

        $apmFixture = Join-Path $workDir 'apm.yml'
        Set-Content -LiteralPath $apmFixture -Value @(
            'dependencies:'
            '  apm:'
            "    - acme/clean-repo/skills/bundled-skill#$pinSha"
        )

        $catalogFixture = Join-Path $workDir 'roster-catalog.md'
        $initialCatalog = @(
            '---'
            'name: fixture-catalog'
            'metadata:'
            '  last_updated: "2026-09-01"'
            '---'
            ''
            '#### Registered External Cast'
            ''
            '| Role | Tier | Resource | Resource Kind | Origin | Install or Entry | License | Prerequisites | Dispatchability Verified | Verified On |'
            '|---|---|---|---|---|---|---|---|---|---|'
            "| developer | bundled | ``bundled-skill`` | skill | ``acme/clean-repo`` (``vendor-official``), ``skills/bundled-skill/SKILL.md`` | ``acme/clean-repo/skills/bundled-skill#$pinSha`` in apm.yml | MIT | none | ``n/a`` | 2026-08-05 |"
            "| developer | opt-in | ``zero-diff-skill`` | skill | ``acme/clean-repo`` (``vendor-official``), ``skills/zero-diff-skill/SKILL.md`` | ``apm install acme/clean-repo/skills/zero-diff-skill#$pinSha --target copilot`` | MIT | none | ``n/a`` | 2026-09-01 |"
            "| developer | opt-in | ``fresh-skill`` | skill | ``acme/clean-repo`` (``vendor-official``), ``skills/fresh-skill/SKILL.md`` | ``apm install acme/clean-repo/skills/fresh-skill#$pinSha --target copilot`` | MIT | none | ``n/a`` | 2026-11-10 |"
            "| developer | opt-in | ``changed-skill`` | skill | ``acme/clean-repo`` (``vendor-official``), ``skills/changed-skill/SKILL.md`` | ``apm install acme/clean-repo/skills/changed-skill#$pinSha --target copilot`` | MIT | none | ``n/a`` | 2026-09-01 |"
            "| developer | opt-in | ``mcp-hazard-skill`` | skill | ``acme/clean-repo`` (``vendor-official``), ``skills/mcp-hazard-skill/SKILL.md`` | ``apm install acme/clean-repo/skills/mcp-hazard-skill#$pinSha --target copilot`` | MIT | none | ``n/a`` | 2026-09-01 |"
            "| tester | opt-in | ``archived-skill`` | skill | ``acme/archived-repo`` (``community``), ``skills/archived-skill/SKILL.md`` | ``apm install acme/archived-repo/skills/archived-skill#$pinSha --target copilot`` | MIT | none | ``n/a`` | 2026-11-10 |"
            "| tester | opt-in | ``redirected-skill`` | skill | ``acme/old-name`` (``community``), ``skills/redirected-skill/SKILL.md`` | ``apm install acme/old-name/skills/redirected-skill#$pinSha --target copilot`` | MIT | none | ``n/a`` | 2026-11-10 |"
        ) -join "`n"
        [System.IO.File]::WriteAllText($catalogFixture, "$initialCatalog`n", [System.Text.UTF8Encoding]::new($false))

        $validFm = "---`nname: sample`ndescription: sample`n---`n# Sample`n"
        $fixtureJsonPath = Join-Path $workDir 'upstream-fixture.json'
        $fixtureData = @{
            'acme/clean-repo' = @{
                fullName = 'acme/clean-repo'
                archived = $false
                spdxId = 'MIT'
                headSha = $headSha
                trees = @{
                    $pinSha = @{
                        'LICENSE' = 'lic1'
                        'skills/bundled-skill/SKILL.md' = 'b1'
                        'skills/zero-diff-skill/SKILL.md' = 'z1'
                        'skills/zero-diff-skill/references/guide.md' = 'z2'
                        'skills/fresh-skill/SKILL.md' = 'f1'
                        'skills/changed-skill/SKILL.md' = 'c1'
                        'skills/mcp-hazard-skill/SKILL.md' = 'm1'
                        'skills/mcp-hazard-skill/apm.yml' = 'm2'
                    }
                    $headSha = @{
                        'LICENSE' = 'lic1'
                        'skills/bundled-skill/SKILL.md' = 'b1'
                        'skills/zero-diff-skill/SKILL.md' = 'z1'
                        'skills/zero-diff-skill/references/guide.md' = 'z2'
                        'skills/fresh-skill/SKILL.md' = 'f1'
                        'skills/changed-skill/SKILL.md' = 'c2-modified'
                        'skills/mcp-hazard-skill/SKILL.md' = 'm1'
                        'skills/mcp-hazard-skill/apm.yml' = 'm2'
                    }
                }
                contents = @{
                    "${headSha}:skills/zero-diff-skill/SKILL.md" = $validFm
                    "${headSha}:skills/changed-skill/SKILL.md" = $validFm
                    "${headSha}:skills/mcp-hazard-skill/SKILL.md" = $validFm
                    "${headSha}:skills/mcp-hazard-skill/apm.yml" = "name: mcp-hazard`ndependencies:`n  mcp:`n    - foo`n"
                }
            }
            'acme/archived-repo' = @{
                fullName = 'acme/archived-repo'
                archived = $true
                spdxId = 'MIT'
                headSha = $headSha
                trees = @{
                    $pinSha = @{ 'LICENSE' = 'lic1'; 'skills/archived-skill/SKILL.md' = 'a1' }
                    $headSha = @{ 'LICENSE' = 'lic1'; 'skills/archived-skill/SKILL.md' = 'a1' }
                }
                contents = @{}
            }
            'acme/old-name' = @{
                fullName = 'acme/new-name'
                archived = $false
                spdxId = 'MIT'
                headSha = $headSha
                trees = @{
                    $pinSha = @{ 'LICENSE' = 'lic1'; 'skills/redirected-skill/SKILL.md' = 'r1' }
                    $headSha = @{ 'LICENSE' = 'lic1'; 'skills/redirected-skill/SKILL.md' = 'r1' }
                }
                contents = @{}
            }
        }
        [System.IO.File]::WriteAllText($fixtureJsonPath, ($fixtureData | ConvertTo-Json -Depth 10), [System.Text.UTF8Encoding]::new($false))

        $beforeBytes = [System.IO.File]::ReadAllText($catalogFixture)
        $dryRes = & $syncScript -CatalogPath $catalogFixture -ApmPath $apmFixture -FixturePath $fixtureJsonPath -AsOf '2026-11-16' -DryRun
        [System.IO.File]::ReadAllText($catalogFixture) | Should -BeExactly $beforeBytes
        $dryRes.Updated | Should -BeTrue
        $dryRes.AutoRenewedCount | Should -Be 1
        $dryRes.NeedsReviewCount | Should -Be 4

        $ghOutPath = Join-Path $workDir 'gh-output.txt'
        $mdReportPath = Join-Path $workDir 'delta.md'
        $oldGhOut = $env:GITHUB_OUTPUT
        try {
            $env:GITHUB_OUTPUT = $ghOutPath
            $liveRes = & $syncScript -CatalogPath $catalogFixture -ApmPath $apmFixture -FixturePath $fixtureJsonPath -AsOf '2026-11-16' -MarkdownPath $mdReportPath -GitHubOutput -Confirm:$false
            $liveRes.AutoRenewedResources | Should -BeExactly @('zero-diff-skill')
            (@($liveRes.NeedsReviewResources | Sort-Object) -join ',') | Should -BeExactly 'archived-skill,changed-skill,mcp-hazard-skill,redirected-skill'
            $liveRes.ReviewDigest | Should -Match '^[0-9a-f]{12}$'

            $afterCatalog = [System.IO.File]::ReadAllText($catalogFixture)
            $afterCatalog | Should -Match 'last_updated: "2026-11-16"'
            $afterCatalog | Should -Match '\| developer \| opt-in \| `zero-diff-skill` .* \| 2026-11-16 \|'
            $afterCatalog | Should -Match '\| developer \| opt-in \| `fresh-skill` .* \| 2026-11-10 \|'
            $afterCatalog | Should -Match '\| developer \| opt-in \| `changed-skill` .* \| 2026-09-01 \|'
            $afterCatalog | Should -Match '\| developer \| opt-in \| `mcp-hazard-skill` .* \| 2026-09-01 \|'

            $reportBody = [System.IO.File]::ReadAllText($mdReportPath)
            $reportBody | Should -Match 'content_changed'
            $reportBody | Should -Match 'undisclosed_skill_apm_mcp'
            $reportBody | Should -Match 'repo_archived'
            $reportBody | Should -Match 'repo_redirected'

            $ghOut = Get-Content -LiteralPath $ghOutPath
            $ghOut | Should -Contain 'updated=true'
            $ghOut | Should -Contain 'needs_review=true'
            $ghOut | Should -Contain 'auto_renewed_count=1'
            $ghOut | Should -Contain 'needs_review_count=4'
        } finally {
            $env:GITHUB_OUTPUT = $oldGhOut
        }

        $syncWf = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/sync-external-cast.yml') -Raw
        $prWf = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/pr-validation.yml') -Raw
        $syncWf | Should -Match 'PackRegistry\.Tests\.ps1'
        $syncWf | Should -Match 'chore/sync-external-cast'
        $syncWf | Should -Match 'external-cast-sync:'
        $syncWf | Should -Not -Match 'git push .*main'
        $prWf | Should -Match "github\.head_ref == 'chore/sync-external-cast'"
    }
}

Describe 'Azure Cloud and FinOps official pack' -Tag 'Unit' {
    It 'reuses existing roles, offers all fourteen pinned microsoft/azure-skills entries, preserves azure-pricing and azure-deployment-preflight, and blocklists superseded or failing candidates (SRC-24)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $adds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'azure-cloud'
        $mirror = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'azure-cloud'
        ($mirror -join ',') | Should -BeExactly ($adds -join ',')
        ($adds -join ',') | Should -BeExactly 'asbuilt-author,azure-architect,azure-diagnose,cost-manager,modernizer'

        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $default = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'default'
        $modernization = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'modernization'
        $operations = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'operations'
        @($adds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        @($adds | Where-Object { $_ -notin $azure }) | Should -BeNullOrEmpty
        (@($adds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') | Should -BeExactly 'asbuilt-author,azure-architect,azure-diagnose,cost-manager,modernizer'
        @($adds | Where-Object { $_ -notin $modernization }) | Should -BeExactly @('azure-diagnose')
        (@($adds | Where-Object { $_ -notin $operations } | Sort-Object) -join ',') | Should -BeExactly 'azure-architect,cost-manager,modernizer'

        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $packSkillRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack')
        $ordered = @($packSkillRows | Where-Object { $_[1].Trim() -eq 'azure-cloud' } | ForEach-Object { $_[2].Trim().Trim('`') })
        $ordered | Should -HaveCount 14

        $expected = @(
            'azure-cloud-migrate', 'azure-compliance', 'azure-diagnostics', 'azure-local',
            'azure-local-multi-rack', 'azure-quotas', 'azure-reliability', 'azure-resource-lookup',
            'azure-resource-visualizer', 'azure-upgrade', 'cost-analysis', 'cost-estimation',
            'cost-governance', 'cost-optimization'
        )
        (@($ordered | Sort-Object) -join ',') | Should -BeExactly ($expected -join ',')
        $profileRow = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'azure-cloud' })[0]
        (@($profileRow[2] -split ',' | ForEach-Object { $_.Trim() } | Sort-Object) -join ',') |
            Should -BeExactly ($expected -join ',')

        $packRows = @($rows | Where-Object { $_[3].Trim().Trim('`') -in $ordered })
        $packRows | Should -HaveCount 14
        foreach ($row in $packRows) {
            $row[2].Trim() | Should -BeExactly 'opt-in'
            $row[4].Trim() | Should -BeExactly 'skill'
            $row[5].Trim() | Should -Match '^`microsoft/azure-skills` \(`vendor-official`\), `(\.github/plugins/(azure-cost|azure-local-skills)/skills/[^`]+|skills/[^`]+)/SKILL\.md`$'
            $row[6].Trim() | Should -Match '^`apm install microsoft/azure-skills/[^#]+#65922d293cba61a40d5edf61a9eb4b6b0e799788 --target copilot`$'
            $row[6].Trim() | Should -Not -Match '/SKILL\.md'
            $row[7].Trim() | Should -BeExactly 'MIT'
            $row[8].Trim() | Should -Match 'Reach only while `azure-cloud` is active'
            $row[8].Trim() | Should -Match 'Do not auto-install'
            $row[10].Trim() | Should -BeExactly '2026-11-17'
        }

        $preview = @($packRows | Where-Object { $_[3].Trim().Trim('`') -eq 'azure-local-multi-rack' })
        $preview | Should -HaveCount 1
        $preview[0][8] | Should -Match 'Preview'
        $preview[0][8] | Should -Match 'explicit preview approval'

        $bundledPricing = @($rows | Where-Object { $_[3].Trim().Trim('`') -eq 'azure-pricing' })
        $bundledPricing | Should -HaveCount 1
        $bundledPricing[0][2].Trim() | Should -BeExactly 'bundled'

        @($rows | Where-Object { $_[3].Trim().Trim('`') -in @(
                    'az-cost-optimize', 'finops-toolkit', 'azure-advisor',
                    'azure-advisor-cost-optimization', 'azure-advisor-actionability',
                    'azure-prepare', 'azure-validate', 'azure-deploy',
                    'azure-enterprise-infra-planner', 'troubleshoot-observability'
                ) }) | Should -BeNullOrEmpty

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        foreach ($blocked in @(
                'az-cost-optimize', 'finops-toolkit', 'ftk-hubs-agent',
                'azure-advisor', 'azure-advisor-cost-optimization', 'azure-advisor-actionability',
                'azure-prepare', 'azure-validate', 'azure-deploy', 'azure-enterprise-infra-planner')) {
            $blocklistResources | Should -Match ('`' + [regex]::Escape($blocked) + '`')
        }
    }

    It 'guards multi-rack Azure Local preview selection, packaged support files, and read-only charter boundaries across charters and docs (SRC-25)' {
        $guidance = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'azure-cloud-platform-options.md') -Raw
        $guidance | Should -Match 'Host visibility is not selection'
        $guidance | Should -Match 'declined resource stays unavailable'
        $guidance | Should -Match 'Preview is not the default'
        $guidance | Should -Match 'finops-toolkit'
        $guidance | Should -Match 'azure-advisor-cost-optimization'
        $guidance | Should -Match 'azure-deployment-preflight'
        $guidance | Should -Match 'not registered squad capabilities'
        $guidance | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#azure-cloud-setup'

        $script:ProfilesBody | Should -Match '(?s)For `azure-cloud`, read \[azure-cloud-platform-options\.md\].*?before asking to install resources'
        $script:RoutingBody | Should -Match 'azure-cloud'

        foreach ($name in @(
                'squad-asbuilt-author', 'squad-azure-architect', 'squad-azure-diagnose',
                'squad-cost-manager', 'squad-deployer', 'squad-implementor',
                'squad-modernization-planner')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'azure-cloud-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
        }
        foreach ($name in @('squad-azure-architect', 'squad-azure-diagnose')) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'user explicitly approved the preview'
        }

        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match '<td(?:\s+[^>]*)?><code>azure-cloud</code></td>'
            $docs | Should -Match 'id="azure-cloud-setup"'
            $docs | Should -Match 'cost-optimization#65922d293cba61a40d5edf61a9eb4b6b0e799788 --target copilot'
            $docs | Should -Match 'azure-diagnostics#65922d293cba61a40d5edf61a9eb4b6b0e799788 --target copilot'
            $docs | Should -Match 'azure-local-multi-rack#65922d293cba61a40d5edf61a9eb4b6b0e799788 --target copilot'
            $docs | Should -Match 'azure-skills-65922d2'
        }
    }
}

Describe 'AI-Ready Infrastructure and AI Landing Zones official pack' -Tag 'Unit' {
    It 'reuses existing roles, shares the single canonical azure-aigateway entry with foundry with zero preview skills, and blocklists failing candidates (SRC-26, PRF-30)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $adds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'ai-infra'
        $mirror = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'ai-infra'
        ($mirror -join ',') | Should -BeExactly ($adds -join ',')
        ($adds -join ',') | Should -BeExactly 'architect,asbuilt-author,azure-architect,azure-diagnose,cost-manager,deployer,iac-author,observability,security'

        $profileRows = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Profile')
        $profileRows | Should -HaveCount 11
        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $architecture = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'architecture'
        $operations = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'operations'
        $default = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'default'
        @($adds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        @($adds | Where-Object { $_ -notin $azure }) | Should -BeExactly @('observability')
        (@($adds | Where-Object { $_ -notin $architecture } | Sort-Object) -join ',') |
            Should -BeExactly 'asbuilt-author,azure-diagnose,deployer,iac-author,observability,security'
        (@($adds | Where-Object { $_ -notin $operations } | Sort-Object) -join ',') |
            Should -BeExactly 'architect,azure-architect,cost-manager,security'
        (@($adds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') |
            Should -BeExactly ($adds -join ',')

        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $packSkillRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack')
        $aiInfraSkills = @($packSkillRows | Where-Object { $_[1].Trim() -eq 'ai-infra' } | ForEach-Object { $_[2].Trim().Trim('`') })
        $aiInfraSkills | Should -BeExactly @('azure-aigateway')

        $gatewayPacks = @(
            $packSkillRows |
                Where-Object { $_[2].Trim().Trim('`') -eq 'azure-aigateway' } |
                ForEach-Object { $_[1].Trim().Trim('`') } |
                Sort-Object
        )
        ($gatewayPacks -join ',') | Should -BeExactly 'ai-infra,foundry'

        $profileRow = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'ai-infra' })
        $profileRow | Should -HaveCount 1
        @($profileRow[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ }) |
            Should -BeExactly @('azure-aigateway')

        $gatewayRows = @($rows | Where-Object { $_[3].Trim().Trim('`') -eq 'azure-aigateway' })
        $gatewayRows | Should -HaveCount 1
        $gatewayRows[0][1].Trim() | Should -BeExactly 'azure-architect'
        $gatewayRows[0][2].Trim() | Should -BeExactly 'opt-in'
        $gatewayRows[0][4].Trim() | Should -BeExactly 'skill'
        $gatewayRows[0][6].Trim() | Should -BeExactly '`apm install microsoft/azure-skills/skills/azure-aigateway#968f7bfaa01672e782dae2c6bab4fb9505ae047a --target copilot`'
        $gatewayRows[0][8].Trim() | Should -Match 'Reach only while `foundry` is active'
        $gatewayRows[0][8].Trim() | Should -Match 'ai-infra'
        $gatewayRows[0][8].Trim() | Should -Not -Match 'explicit preview approval'
        $gatewayRows[0][10].Trim() | Should -BeExactly '2026-11-15'

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistResources = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource' | ForEach-Object { $_[1] }) -join ' '
        foreach ($blocked in @(
                'manage-ai-gateway', 'migrate-apim', 'apim-bicep', 'apim-terraform',
                'apim-policies', 'apim-kql', 'kaito-inference', 'kaito-troubleshoot',
                'kaito-workspace', 'architecture-decision', 'engineering-principles',
                'documentation-consistency', 'multi-repo-release', 'speckit-*')) {
            $blocklistResources | Should -Match ('`' + [regex]::Escape($blocked) + '`')
        }
        foreach ($sha in @(
                'feac191bd69d7a2fa4fdba5c233f3a1d1c40fc65',
                '98c242510ba53f4e83e5f4f19595907c8e0b36bc',
                'fd52bbbbe528843c0724dac32f76efb81cb52a71',
                'a243267d0c7b75d25dba3a06c0819b5d86f115e0')) {
            $blocklist | Should -Match $sha
        }
        foreach ($preserved in @('azure-deployment-preflight', 'azure-pricing', 'azure-quotas', 'aks-gpu-inference')) {
            @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $preserved }) | Should -Not -BeNullOrEmpty
            $blocklistResources | Should -Not -Match ('`' + [regex]::Escape($preserved) + '`')
        }
        foreach ($excluded in @('azure-compute', 'azure-storage', 'airunway-aks-setup', 'azure-observability')) {
            @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $excluded }) | Should -BeNullOrEmpty
            $blocklistResources | Should -Not -Match ('`' + [regex]::Escape($excluded) + '`')
        }
    }

    It 'enforces blueprint evidence gates, security/advisory boundaries, charter reach guards, and zero static price or SKU tables across references and charters (SRC-27)' {
        $blueprintPath = Join-Path $script:ReferenceRoot 'ai-infra-blueprint.md'
        $optionsPath = Join-Path $script:ReferenceRoot 'ai-infra-platform-options.md'
        $blueprint = Get-Content -LiteralPath $blueprintPath -Raw
        $options = Get-Content -LiteralPath $optionsPath -Raw

        $blueprint | Should -Match 'Use this reference to frame decisions, not to answer volatile product questions from memory'
        $blueprint | Should -Match 'Gate 5'
        $blueprint | Should -Match 'Rate Basis, Currency & Commitment Scope'
        $blueprint | Should -Match 'Research -> Plan -> Council -> Implement'
        $blueprint | Should -Match 'Not applicable \(advisory scope\)'
        $blueprint | Should -Match 'infra/\{track\}/\{project\}'
        $blueprint | Should -Match '`networking` and `identity` remain \*\*unselectable\*\*'
        $blueprint | Should -Match 'publicNetworkAccess: Disabled'
        $blueprint | Should -Match 'ManagedIdentityCredential'
        $blueprint | Should -Match 'allowSharedKeyAccess: false'
        $blueprint | Should -Match '--subscription'
        $blueprint | Should -Match '00000000-0000-0000-0000-000000000000'
        $blueprint | Should -Match 'instruction-enforced'
        $blueprint | Should -Match 'no dedicated upstream `SKILL\.md`'

        $options | Should -Match 'Host visibility is not selection'
        $options | Should -Match 'declined resource stays unavailable'
        $options | Should -Match 'Preview is not the default'
        $options | Should -Match 'hasPreview: false'
        $options | Should -Match 'az apim subscription keys list'
        $options | Should -Match 'Ocp-Apim-Subscription-Key'
        $options | Should -Match 'Excluded and Unregistered Candidates \(Not Blocklisted\)'
        $options | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#ai-infra-setup'

        $script:ProfilesBody | Should -Match '(?s)For `ai-infra`, read \[ai-infra-platform-options\.md\].*?before asking to install resources'
        $script:RoutingBody | Should -Match 'ai-infra'

        $charterNames = @(
            'squad-asbuilt-author', 'squad-azure-architect', 'squad-azure-diagnose',
            'squad-cost-manager', 'squad-deployer', 'squad-iac-author',
            'squad-observability-planner'
        )
        $staticPricePattern = '\$\d|\b(?:USD|EUR|GBP)\s*\d|\d+\.\d+\s*/\s*(?:hr|hour|month|mo|gpu|vcpu)\b'
        $blueprint | Should -Not -Match $staticPricePattern
        $options | Should -Not -Match $staticPricePattern

        foreach ($name in $charterNames) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'references/ai-infra-blueprint\.md'
            $charter | Should -Match 'references/ai-infra-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'decision is not `declined`'
            $charter | Should -Match 'missing support files is not ready'
            $charter | Should -Match 'Do not write squad state'
            $charter | Should -Not -Match $staticPricePattern
        }

        $costCharter = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-cost-manager.agent.md') -Raw
        $costCharter | Should -Match 'no static rates'
        $costCharter | Should -Match '`indicative` labels'
        $costCharter | Should -Match 'separate currencies'
        $costCharter | Should -Match '`confirm` tier'
        $costCharter | Should -Match 'Step 5'

        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match '<td(?:\s+[^>]*)?><code>ai-infra</code></td>'
            $docs | Should -Match 'id="ai-infra-setup"'
            $docs | Should -Match 'azure-aigateway#968f7bfaa01672e782dae2c6bab4fb9505ae047a --target copilot'
            $docs | Should -Match 'azure-skills-968f7bf'
        }
    }
}

Describe 'Cloud Native Apps official pack' -Tag 'Unit' {
    It 'reuses existing roles, registers zero external skills in v1 while preserving foundry/ai-infra shared azure-aigateway, and blocklists failing candidates with 40-char SHAs (SRC-28, PRF-31)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $rosterPackRow = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'cloud-native' })
        $rosterPackRow | Should -HaveCount 1
        ($rosterPackRow[0][3].Trim() -replace '`', '') |
            Should -BeExactly 'cloud-native-blueprint.md; cloud-native-platform-options.md'
        $rosterPackRow[0][4].Trim() |
            Should -BeExactly 'App Service/ACA, APIM/messaging, polyglot modernization, or GitHub IDP'
        $rosterPackRow[0][5].Trim() |
            Should -BeExactly 'Opt-in. No new role'

        $adds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'cloud-native'
        $mirror = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'cloud-native'
        ($mirror -join ',') | Should -BeExactly ($adds -join ',')
        ($adds -join ',') | Should -BeExactly 'architect,asbuilt-author,azure-architect,azure-diagnose,deployer,iac-author,modernizer,security,supply-chain,vuln-manager'

        $profileRows = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Profile')
        $profileRows | Should -HaveCount 11
        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $modernization = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'modernization'
        $architecture = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'architecture'
        $operations = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'operations'
        $compliance = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'compliance'
        $default = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'default'
        @($adds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        (@($adds | Where-Object { $_ -notin $azure } | Sort-Object) -join ',') |
            Should -BeExactly 'supply-chain,vuln-manager'
        (@($adds | Where-Object { $_ -notin $modernization } | Sort-Object) -join ',') |
            Should -BeExactly 'azure-diagnose,deployer,security,supply-chain,vuln-manager'
        (@($adds | Where-Object { $_ -notin $architecture } | Sort-Object) -join ',') |
            Should -BeExactly 'asbuilt-author,azure-diagnose,deployer,iac-author,modernizer,security,supply-chain,vuln-manager'
        (@($adds | Where-Object { $_ -notin $operations } | Sort-Object) -join ',') |
            Should -BeExactly 'architect,azure-architect,modernizer,security,supply-chain,vuln-manager'
        $complianceAdded = @($adds | Where-Object { $_ -notin $compliance } | Sort-Object)
        $complianceAdded | Should -HaveCount 7
        ($complianceAdded -join ',') |
            Should -BeExactly 'architect,asbuilt-author,azure-architect,azure-diagnose,deployer,iac-author,modernizer'
        (@($adds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') |
            Should -BeExactly ($adds -join ',')

        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $packSkillRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack')
        @($packSkillRows | Where-Object { $_[1].Trim().Trim('`') -eq 'cloud-native' }) | Should -BeNullOrEmpty
        @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'cloud-native' }) | Should -BeNullOrEmpty

        $gatewayPacks = @(
            $packSkillRows |
                Where-Object { $_[2].Trim().Trim('`') -eq 'azure-aigateway' } |
                ForEach-Object { $_[1].Trim().Trim('`') } |
                Sort-Object
        )
        ($gatewayPacks -join ',') | Should -BeExactly 'ai-infra,foundry'

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistRows = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource')
        $blocklistResources = @($blocklistRows | ForEach-Object { $_[1] }) -join ' '
        foreach ($blocked in @(
                'assessment', 'create-modernization-plan', 'modernize-java',
                'python-appservice-deploy', 'azure-messaging', 'azure-logic-apps-standard-cli',
                'java-upgrade', 'spring-boot-4-migration', 'javascript-typescript-jest',
                'python-pypi-package-builder')) {
            $blocklistResources | Should -Match ('`' + [regex]::Escape($blocked) + '`')
        }
        $cnBlocklistRows = @(
            $blocklistRows | Where-Object {
                $_[4].Trim() -eq '2026-11-28' -and
                $_[1] -match '`(?:assessment|python-appservice-deploy|azure-messaging|azure-logic-apps-standard-cli|java-upgrade)`'
            }
        )
        $cnBlocklistRows | Should -HaveCount 5
        foreach ($row in $cnBlocklistRows) {
            $row[3] | Should -Match '@[a-f0-9]{40}\b'
        }
        foreach ($sha in @(
                'a9c9469d86e9dc078018e8fb391abc7744088078',
                'b02350dad12888d3064c07c58fd1cc407e0c7b6f',
                '7847020998043c6231929b364c35393b7cdab270',
                '93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf')) {
            $blocklist | Should -Match $sha
        }
        $blocklist | Should -Not -Match '407e0b6f'

        foreach ($preserved in @(
                'azure-deployment-preflight', 'azure-pricing', 'azure-diagnostics',
                'azure-cloud-migrate', 'azure-upgrade', 'github-actions-expert')) {
            @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $preserved }) | Should -Not -BeNullOrEmpty
            $blocklistResources | Should -Not -Match ('`' + [regex]::Escape($preserved) + '`')
        }
        @($rows | Where-Object { $_[3].Trim().Trim('`') -eq 'azure-compute' }) | Should -BeNullOrEmpty
        $blocklistResources | Should -Not -Match '`azure-compute`'

        $deferred = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Deferred official candidates'
        $deferred | Should -Match '`docker-build-strategies`'
        $deferred | Should -Match 'docker/skills@19943770ff36bcc38582d7df221e9c3679072705'
        $blocklistResources | Should -Not -Match '`docker-build-strategies`'
    }

    It 'enforces blueprint guard tokens, inert reusable workflow SDL pins, charter reach guards, and zero static price patterns (SRC-29)' {
        $blueprintPath = Join-Path $script:ReferenceRoot 'cloud-native-blueprint.md'
        $optionsPath = Join-Path $script:ReferenceRoot 'cloud-native-platform-options.md'
        $blueprint = Get-Content -LiteralPath $blueprintPath -Raw
        $options = Get-Content -LiteralPath $optionsPath -Raw

        $blueprint | Should -Match 'Use this reference to frame decisions, not to answer volatile product questions from memory'
        $blueprint | Should -Match 'Host visibility is not selection'
        $blueprint | Should -Match 'declined resource stays unavailable'
        $blueprint | Should -Match 'Preview is not the default'
        $blueprint | Should -Match 'hasPreview: false'
        $blueprint | Should -Match 'Not applicable \(advisory scope\)'
        $blueprint | Should -Match 'infra/\{track\}/\{project\}'
        $blueprint | Should -Match '`networking` and `identity` remain \*\*unselectable\*\*'
        $blueprint | Should -Match '2027-02-22'
        $blueprint | Should -Match 'instruction-enforced'
        $blueprint | Should -Match '#290'
        $blueprint | Should -Match 'Impactful-Action Gate'
        $blueprint | Should -Match 'Consumer GitHub Environment approvals do not substitute for the Squad Impactful-Action Gate'
        $blueprint | Should -Match 'httpsOnly: true'
        $blueprint | Should -Match "minTlsVersion: '1\.2'"
        $blueprint | Should -Match "ftpsState: 'Disabled'"
        $blueprint | Should -Match 'disableLocalAuth: true'
        $blueprint | Should -Match 'publicNetworkAccess: Disabled'
        $blueprint | Should -Match 'allowSharedKeyAccess: false'
        $blueprint | Should -Match 'validate-jwt'
        $blueprint | Should -Match 'authentication-managed-identity'
        $blueprint | Should -Match 'az apim subscription keys list'
        $blueprint | Should -Match 'Ocp-Apim-Subscription-Key'
        $blueprint | Should -Match 'node:14-alpine'
        $blueprint | Should -Match 'job_workflow_ref'
        $blueprint | Should -Match 'include_claim_keys'
        $blueprint | Should -Match 'under_investigation'
        $blueprint | Should -Match 'author of record'
        $blueprint | Should -Not -Match 'secrets:\s*inherit'

        foreach ($avm in @(
                'avm/res/app/managed-environment', 'avm/res/app/container-app', 'avm/res/app/job',
                'avm/res/web/serverfarm', 'avm/res/web/site', 'avm/res/api-management/service',
                'avm/res/service-bus/namespace', 'avm/res/event-grid/topic',
                'avm/res/event-hub/namespace', 'avm/res/logic/workflow')) {
            $blueprint | Should -Match ([regex]::Escape($avm))
        }

        $options | Should -Match 'Host visibility is not selection'
        $options | Should -Match 'declined resource stays unavailable'
        $options | Should -Match 'Preview is not the default'
        $options | Should -Match 'hasPreview: false'
        $options | Should -Match 'b02350dad12888d3064c07c58fd1cc407e0c7b6f'
        $options | Should -Not -Match '407e0b6f'
        $options | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#cloud-native-setup'
        $options | Should -Not -Match 'secrets:\s*inherit'

        $workflowPath = Join-Path $SourceRoot 'squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml'
        Test-Path -LiteralPath $workflowPath -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $SourceRoot '.github/workflows/reusable-cloud-native-cicd.yml') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $SourceRoot '.github/workflows/reusable-cloud-native-cicd.workflow.yml') | Should -BeFalse
        $workflow = Get-Content -LiteralPath $workflowPath -Raw
        $workflow | Should -Match '(?m)^permissions:\s*\{\}'
        $workflow | Should -Match "(?m)^\s*if:\s*inputs\.image_digest\s*==\s*''"
        $workflow | Should -Not -Match 'secrets:\s*inherit'
        $usesLines = @([regex]::Matches($workflow, '(?m)^\s*-?\s*uses:\s*(?<Ref>\S+.*)$') | ForEach-Object { $_.Groups['Ref'].Value.Trim() })
        $usesLines | Should -HaveCount 7
        foreach ($ref in $usesLines) {
            $ref | Should -Match '^[^@\s]+@[0-9a-f]{40}\s+#\s*v\d+\.\d+\.\d+\b'
        }

        $script:ProfilesBody | Should -Match '(?s)For `cloud-native`, read \[cloud-native-platform-options\.md\].*?before asking to install resources'
        $script:RoutingBody | Should -Match 'cloud-native'
        $script:RoutingBody | Should -Match 'zero registered skills in v1'
        $script:CoordinatorInitBody | Should -Match 'cloud-native'

        $studioCatalog = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs') -Raw
        $studioCatalog | Should -Match "id:\s*'cloud-native'"
        $studioCatalog | Should -Match ([regex]::Escape("title: 'Cloud Native Apps & APIs (ACA, App Service & Integration)'"))
        $studioCatalog | Should -Match '(?s)id:\s*''cloud-native''.*?hasPreview:\s*false'

        $charterNames = @(
            'squad-asbuilt-author', 'squad-azure-architect', 'squad-azure-diagnose',
            'squad-cost-manager', 'squad-deployer', 'squad-iac-author',
            'squad-implementor', 'squad-modernization-planner', 'squad-vulnerability-manager'
        )
        $staticPricePattern = '\$\d|\b(?:USD|EUR|GBP)\s*\d|\d+\.\d+\s*/\s*(?:hr|hour|month|mo|gpu|vcpu)\b'
        $blueprint | Should -Not -Match $staticPricePattern
        $options | Should -Not -Match $staticPricePattern

        foreach ($name in $charterNames) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'references/cloud-native-blueprint\.md'
            $charter | Should -Match 'references/cloud-native-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'Do not write squad state'
            $charter | Should -Not -Match $staticPricePattern
        }

        $iacCharter = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-iac-author.agent.md') -Raw
        $iacCharter | Should -Match 'reusable-cloud-native-cicd\.workflow\.yml'
        $iacCharter | Should -Match 'release-engineer'

        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match '<td(?:\s+[^>]*)?><code>cloud-native</code></td>'
            $docs | Should -Match 'data-release-change="20261128-cloud-native-pack"'
            $docs | Should -Match 'id="cloud-native-setup"'
            foreach ($pre in @([regex]::Matches($docs, '(?s)<pre><code>(?<Code>.*?)</code></pre>') | ForEach-Object { $_.Groups['Code'].Value })) {
                $pre | Should -Not -Match 'secrets:\s*inherit'
            }
        }
    }
}

Describe 'Azure Migrate enterprise advisory pack' -Tag 'Unit' {
    It 'reuses existing roles, registers zero external skills in v1, preserves SQL Server and azure-cloud boundaries, and blocklists failing candidates with 40-char SHAs (SRC-30, PRF-32)' {
        function Get-RoleSet {
            param([string]$Body, [string]$Header, [string]$Name)
            $rows = @(Get-MarkdownTableRows -Body $Body -HeaderCell $Header)
            $row = @($rows | Where-Object { $_[1].Trim().Trim('`') -eq $Name })
            $row | Should -HaveCount 1
            @($row[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } | Sort-Object -Unique)
        }

        $rosterPackRow = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'azure-migrate' })
        $rosterPackRow | Should -HaveCount 1
        ($rosterPackRow[0][3].Trim() -replace '`', '') |
            Should -BeExactly 'azure-migrate-blueprint.md; azure-migrate-platform-options.md'
        $rosterPackRow[0][4].Trim() |
            Should -BeExactly 'Legacy VM/DB estate migration, non-SQL DBs, AVS, AVD, or PSA readiness'
        $rosterPackRow[0][5].Trim() |
            Should -BeExactly 'Opt-in. No new role'

        $adds = Get-RoleSet -Body $script:RosterBody -Header 'Pack' -Name 'azure-migrate'
        $mirror = Get-RoleSet -Body $script:ProfilesBody -Header 'Pack' -Name 'azure-migrate'
        ($mirror -join ',') | Should -BeExactly ($adds -join ',')
        ($adds -join ',') | Should -BeExactly 'architect,asbuilt-author,azure-architect,cost-manager,deployer,iac-author,modernizer,risk-manager,security'

        # Backward compatibility: all 11 base profiles seed identical role sets across roster and profiles-and-packs without azure-migrate
        $profileRows = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Profile')
        $mirrorProfileRows = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Profile')
        $profileRows | Should -HaveCount 11
        $mirrorProfileRows | Should -HaveCount 11
        foreach ($pRow in $profileRows) {
            $pName = $pRow[1].Trim().Trim('`')
            $rosterRoles = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name $pName
            $mirrorRoles = Get-RoleSet -Body $script:ProfilesBody -Header 'Profile' -Name $pName
            ($mirrorRoles -join ',') | Should -BeExactly ($rosterRoles -join ',')
        }

        $full = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'full'
        $modernization = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'modernization'
        $azure = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'azure'
        $architecture = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'architecture'
        $compliance = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'compliance'
        $operations = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'operations'
        $default = Get-RoleSet -Body $script:RosterBody -Header 'Profile' -Name 'default'
        @($adds | Where-Object { $_ -notin $full }) | Should -BeNullOrEmpty
        (@($adds | Where-Object { $_ -notin $modernization } | Sort-Object) -join ',') |
            Should -BeExactly 'deployer,risk-manager,security'
        (@($adds | Where-Object { $_ -notin $azure } | Sort-Object) -join ',') |
            Should -BeExactly 'risk-manager'
        (@($adds | Where-Object { $_ -notin $architecture } | Sort-Object) -join ',') |
            Should -BeExactly 'asbuilt-author,deployer,iac-author,modernizer,risk-manager,security'
        $complianceAdded = @($adds | Where-Object { $_ -notin $compliance } | Sort-Object)
        $complianceAdded | Should -HaveCount 7
        ($complianceAdded -join ',') |
            Should -BeExactly 'architect,asbuilt-author,azure-architect,cost-manager,deployer,iac-author,modernizer'
        (@($adds | Where-Object { $_ -notin $operations } | Sort-Object) -join ',') |
            Should -BeExactly 'architect,azure-architect,cost-manager,modernizer,risk-manager,security'
        (@($adds | Where-Object { $_ -notin $default } | Sort-Object) -join ',') |
            Should -BeExactly ($adds -join ',')

        $rows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $packSkillRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered Pack Skills') `
                -HeaderCell 'Pack')
        @($packSkillRows | Where-Object { $_[1].Trim().Trim('`') -eq 'azure-migrate' }) | Should -BeNullOrEmpty
        @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Resource pack' |
                Where-Object { $_[1].Trim().Trim('`') -eq 'azure-migrate' }) | Should -BeNullOrEmpty

        Import-Module (Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1') -Force
        $initData = Get-SquadInitData -RepoRoot $SourceRoot
        @(Get-SquadPackResourceInventory -InitData $initData -Pack @('azure-migrate') -RepoRoot $SourceRoot) |
            Should -BeNullOrEmpty
        $installScript = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1'
        $installOut = & (Get-Process -Id $PID).Path -NoProfile -File $installScript -RepoRoot $SourceRoot -Pack 'azure-migrate' -Confirmed 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($installOut -join "`n")
        $installReceipt = (@($installOut -split '\r?\n' | Where-Object { $_ -match '^\{"schemaVersion"' })[-1]) | ConvertFrom-Json
        $installReceipt.status | Should -BeExactly 'PASS'
        @($installReceipt.resources) | Should -BeNullOrEmpty
        $installReceipt.restartRequired | Should -BeFalse

        $azureCloudSkills = @($packSkillRows | Where-Object { $_[1].Trim().Trim('`') -eq 'azure-cloud' })
        $azureCloudSkills | Should -HaveCount 14
        foreach ($skillRow in $azureCloudSkills) {
            $skillName = $skillRow[2].Trim().Trim('`')
            $castEntry = @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $skillName })
            $castEntry | Should -Not -BeNullOrEmpty
            $castEntry[0][6] | Should -Match '65922d293cba61a40d5edf61a9eb4b6b0e799788'
        }

        $sqlSkills = @(
            'recommend-migration-path', 'generate-migration-prerequisite-plan',
            'get-migration-assessment', 'analyze-readiness-at-scale'
        )
        foreach ($sqlSkill in $sqlSkills) {
            $sqlRow = @($rows | Where-Object { $_[3].Trim().Trim('`') -eq $sqlSkill })
            $sqlRow | Should -HaveCount 1
            $sqlRow[0][6] | Should -Match 'eeb1c6867c2d128763516a1aad41671c593cc189'
        }

        $blocklist = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'External Cast Blocklist'
        $blocklistRows = @(Get-MarkdownTableRows -Body $blocklist -HeaderCell 'Resource')
        $blocklistResources = @($blocklistRows | ForEach-Object { $_[1] }) -join ' '
        foreach ($blocked in @(
                'Agent-Skills', 'azure-migrate', 'azure-vmware-solution', 'azure-virtual-desktop',
                'azure-database-migration', 'azure-database-postgresql', 'azure-database-mysql',
                'azure-oracle', 'azure-cosmos-db', 'postgres-skills', 'migrate-oracle-app',
                'pg-graph', 'cosmosdb-agent-kit', 'cosmosdb-best-practices')) {
            $blocklistResources | Should -Match ('`' + [regex]::Escape($blocked) + '`')
        }
        $amBlocklistRows = @(
            $blocklistRows | Where-Object {
                $_[4].Trim() -eq '2026-11-28' -and
                $_[1] -match '`(?:Agent-Skills|postgres-skills|cosmosdb-agent-kit)`'
            }
        )
        $amBlocklistRows | Should -HaveCount 3
        foreach ($row in $amBlocklistRows) {
            $row[2].Trim() | Should -BeExactly 'plugin'
            $row[3] | Should -Match '@[a-f0-9]{40}\b'
        }
        foreach ($sha in @(
                '9b16b5c7c7716949c83fc4bbdc448e0ada7f93a3',
                'b7908c0b53b2a292fb8286d4d4bdba7ea4690291',
                'a456e10dc615db3ed47c0b44e3154daf77d4dd7a')) {
            $blocklist | Should -Match $sha
        }

        $deferred = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Deferred official candidates'
        $deferred | Should -Match '`postgresql-best-practices`'
        $deferred | Should -Match 'microsoft/postgres-skills@b7908c0b53b2a292fb8286d4d4bdba7ea4690291'
        $blocklistResources | Should -Not -Match '`postgresql-best-practices`'
    }

    It 'enforces blueprint security/FinOps/AVM guard tokens, SQL Server advisor exclusivity, charter reach guards, and zero static price/SKU/EOL tables (SRC-30)' {
        $blueprintPath = Join-Path $script:ReferenceRoot 'azure-migrate-blueprint.md'
        $optionsPath = Join-Path $script:ReferenceRoot 'azure-migrate-platform-options.md'
        $blueprint = Get-Content -LiteralPath $blueprintPath -Raw
        $options = Get-Content -LiteralPath $optionsPath -Raw

        foreach ($doc in @($blueprint, $options)) {
            $doc | Should -Match 'Use this reference to frame decisions, not to answer volatile product questions from memory'
            $doc | Should -Match 'Host visibility is not selection'
            $doc | Should -Match 'declined resource stays unavailable'
            $doc | Should -Match 'Preview is not the default'
            $doc | Should -Match 'hasPreview: false'
            $doc | Should -Match 'zero registered skills in v1'
            $doc | Should -Match 'Not applicable \(advisory scope\)'
            $doc | Should -Match '#290'
            $doc | Should -Match 'instruction-enforced'
            $doc | Should -Match '#298'
            $doc | Should -Match '--subscription'
            $doc | Should -Match '--tenant'
            $doc | Should -Match 'Impactful-Action Gate'
            $doc | Should -Match 'Wave go/no-go checklists and CI/CD approvals.*?never substitute for the.*?Squad Impactful-Action Gate'
            $doc | Should -Match 'networking.*identity.*unselectable'
            $doc | Should -Match 'untrusted, inert read-only data'
            $doc | Should -Match '00000000-0000-0000-0000-000000000000'
            $doc | Should -Match '<subscription-id>'
            $doc | Should -Match 'indicative'
            $doc | Should -Match ([regex]::Escape('$/named-user/month'))
            $doc | Should -Match ([regex]::Escape('$/peak-concurrent-user/month'))
            $doc | Should -Match 'AVS Reserved Instances'
            $doc | Should -Match 'Compute Savings Plans'
            $doc | Should -Match 'Squad SQL Migration Advisor'
            $doc | Should -Match 'eeb1c6867c2d128763516a1aad41671c593cc189'
            $doc | Should -Not -Match 'secrets:\s*inherit'
        }

        $blueprint | Should -Match 'must never be staged or committed'
        $blueprint | Should -Match 'Azure Compute Savings Plans do not cover `Microsoft\.AVS` hosts'
        $blueprint | Should -Match 'allowSharedKeyAccess: false'
        $blueprint | Should -Match 'publicNetworkAccess: Disabled'
        $blueprint | Should -Match 'disableLocalAuth: true'
        $blueprint | Should -Match 'portfolio_gaps'
        $blueprint | Should -Match '3012ac57d5278fd32cbf7543a9d5f1cc35b77cea'
        foreach ($sixR in @('Rehost', 'Replatform', 'Refactor', 'Retire', 'Retain', 'Replace')) {
            $blueprint | Should -Match ('`' + $sixR + '`')
        }
        foreach ($avm in @(
                'avm/res/avs/private-cloud', 'avm/res/desktop-virtualization/host-pool',
                'avm/res/desktop-virtualization/workspace', 'avm/res/desktop-virtualization/application-group',
                'avm/res/desktop-virtualization/scaling-plan', 'avm/ptn/avd-lza/management-plane',
                'avm/res/db-for-postgresql/flexible-server', 'avm/res/db-for-my-sql/flexible-server',
                'avm/res/document-db/database-account')) {
            $blueprint | Should -Match ([regex]::Escape($avm))
        }

        $options | Should -Match 'https://microsoft\.github\.io/hve-squad/usage\.html#azure-migrate-setup'
        $options | Should -Match 'https://microsoft\.github\.io/hve-squad/fr/usage\.html#azure-migrate-setup'

        $sqlAdvisorCharter = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-sql-migration-advisor.agent.md') -Raw
        $sqlAdvisorCharter | Should -Match 'Plan SQL Server database migrations to Azure by routing each request to the matching opt-in official skill from `microsoft/microsoft-sql`'
        $sqlAdvisorCharter | Should -Match 'eeb1c6867c2d128763516a1aad41671c593cc189'
        $sqlAdvisorCharter | Should -Not -Match 'azure-migrate-blueprint\.md'

        $script:ProfilesBody | Should -Match '(?s)For `azure-migrate`, read \[azure-migrate-platform-options\.md\].*?before asking to install resources'
        $script:RoutingBody | Should -Match 'azure-migrate'
        $script:RoutingBody | Should -Match 'zero registered skills in v1'
        $script:CoordinatorInitBody | Should -Match 'azure-migrate'

        $studioCatalog = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs') -Raw
        $studioCatalog | Should -Match "id:\s*'azure-migrate'"
        $studioCatalog | Should -Match ([regex]::Escape("title: 'Enterprise Migrate & Modernize (VMs, DBs, AVS & AVD)'"))
        $studioCatalog | Should -Match '(?s)id:\s*''azure-migrate''.*?hasPreview:\s*false'

        $charterNames = @(
            'squad-asbuilt-author', 'squad-azure-architect', 'squad-cost-manager',
            'squad-deployer', 'squad-iac-author', 'squad-implementor',
            'squad-modernization-planner'
        )
        $staticPricePattern = '\$\d|\b(?:USD|EUR|GBP)\s*\d|\d+\.\d+\s*/\s*(?:hr|hour|month|mo|gpu|vcpu)\b'
        $blueprint | Should -Not -Match $staticPricePattern
        $options | Should -Not -Match $staticPricePattern

        foreach ($name in $charterNames) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'references/azure-migrate-blueprint\.md'
            $charter | Should -Match 'references/azure-migrate-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'Do not write squad state'
            $charter | Should -Not -Match $staticPricePattern
        }

        foreach ($docs in @($script:EnglishDocs, $script:FrenchDocs)) {
            $docs | Should -Match '<td(?:\s+[^>]*)?><code>azure-migrate</code></td>'
            $docs | Should -Match 'data-release-change="20261128-azure-migrate-pack"'
            $docs | Should -Match 'id="azure-migrate-setup"'
            foreach ($pre in @([regex]::Matches($docs, '(?s)<pre><code>(?<Code>.*?)</code></pre>') | ForEach-Object { $_.Groups['Code'].Value })) {
                $pre | Should -Not -Match 'secrets:\s*inherit'
            }
        }
    }
}

Describe 'Sovereign Cloud pack registry and source contracts (issue-375 P05)' -Tag 'Unit' {
    BeforeAll {
        $script:SovereignBlueprint = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'sovereign-cloud-blueprint.md') -Raw
        $script:SovereignOptions = Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'sovereign-cloud-platform-options.md') -Raw
        $script:SovereignScripts = Join-Path $SourceRoot 'squad-src/.github/skills/squad/scripts'
        Import-Module (Join-Path $script:SovereignScripts 'SquadCoordinator.psm1') -Force

        function Get-SovereignS7Fixture {
            param(
                [ValidateSet('bicep', 'terraform')][string]$Tool,
                [ValidateSet('read', 'apply')][string]$Phase
            )
            $subscription = '22222222-2222-4222-8222-222222222222'
            $scope = "/subscriptions/$subscription/resourceGroups/rg-sovereign"
            $binding = [ordered]@{
                cloud_environment = 'AzureUSGovernment'
                tenant_id = '11111111-1111-4111-8111-111111111111'
                subscription_id = $subscription
                resource_group = 'rg-sovereign'
                git_commit_sha = '1111111111111111111111111111111111111111'
                template_or_module_hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
                parameter_or_tfvars_hash = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
                plan_or_whatif_hash = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
                oidc_subject_and_role_scope = "repo:org/example:environment:sovereign-test|$scope"
            }
            $preview = @{
                gateId = 'distinct-preview-gate'
                action = 'read'
                confirmedByUser = $true
                targetScope = $scope
                cloud = $binding.cloud_environment
                tenant = $binding.tenant_id
                subscription = $binding.subscription_id
                identity = 'preview-oidc'
            }
            $apply = @{
                gateId = 'distinct-apply-gate'
                action = 'apply'
                confirmedByUser = $true
                targetScope = $scope
                cloud = $binding.cloud_environment
                tenant = $binding.tenant_id
                subscription = $binding.subscription_id
                identity = 'apply-oidc'
                gitCommitSha = $binding.git_commit_sha
                templateOrModuleHash = $binding.template_or_module_hash
                parameterOrTfvarsHash = $binding.parameter_or_tfvars_hash
                planOrWhatifHash = $binding.plan_or_whatif_hash
            }
            @{
                binding = $binding; preview = $preview; apply = $apply; tool = $Tool; phase = $Phase
                targetScope = $scope; command = $(if ($Tool -eq 'bicep') {
                        if ($Phase -eq 'read') { 'az deployment group what-if' } else { 'az deployment group create' }
                    }
                    elseif ($Phase -eq 'read') { 'terraform plan' } else { 'terraform apply tfplan' })
                releaseEngineer = $false; workflowYaml = $false; verbatimCopy = $false
                privilegedOrUnsupported = $false
            }
        }

        function Test-SovereignS7Fixture {
            param([Parameter(Mandatory)][hashtable]$Fixture)
            $binding = $Fixture.binding
            $fields = @('cloud_environment', 'tenant_id', 'subscription_id', 'resource_group',
                'git_commit_sha', 'template_or_module_hash', 'parameter_or_tfvars_hash',
                'plan_or_whatif_hash', 'oidc_subject_and_role_scope')
            if ($null -eq $binding -or $binding.Count -ne 9 -or @($binding.Keys | Where-Object { $_ -cnotin $fields }).Count) { return $false }
            if ($binding.cloud_environment -cnotin @('AzurePublic', 'AzureUSGovernment', 'AzureChina21Vianet') -or
                $binding.tenant_id -cnotmatch '^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$' -or
                $binding.subscription_id -cnotmatch '^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$' -or
                $binding.resource_group -cnotmatch '^[A-Za-z0-9._()-]{1,90}$' -or
                $binding.git_commit_sha -cnotmatch '^[a-f0-9]{40}$') { return $false }
            foreach ($digest in @('template_or_module_hash', 'parameter_or_tfvars_hash', 'plan_or_whatif_hash')) {
                if ($binding[$digest] -cnotmatch '^[a-f0-9]{64}$') { return $false }
            }
            $scope = "/subscriptions/$($binding.subscription_id)/resourceGroups/$($binding.resource_group)"
            if ($Fixture.targetScope -cne $scope) { return $false }
            $oidc = @($binding.oidc_subject_and_role_scope -split '\|')
            if ($oidc.Count -ne 2 -or $oidc[0] -cnotmatch '^repo:[a-z0-9-]+/[a-z0-9-]+:environment:[a-z0-9-]+$' -or
                $oidc[1] -cne $scope) { return $false }
            if ($Fixture.privilegedOrUnsupported -or $Fixture.verbatimCopy -or
                ($Fixture.workflowYaml -and -not $Fixture.releaseEngineer)) { return $false }
            $expectedCommand = if ($Fixture.tool -eq 'bicep') {
                if ($Fixture.phase -eq 'read') { 'az deployment group what-if' } else { 'az deployment group create' }
            }
            elseif ($Fixture.tool -eq 'terraform') {
                if ($Fixture.phase -eq 'read') { 'terraform plan' } else { 'terraform apply tfplan' }
            }
            else { return $false }
            if ($Fixture.command -cne $expectedCommand) { return $false }
            $preview = $Fixture.preview
            if ($null -eq $preview -or $preview.action -cne 'read' -or $preview.confirmedByUser -cne $true -or
                $preview.targetScope -cne $scope -or $preview.cloud -cne $binding.cloud_environment -or
                $preview.tenant -cne $binding.tenant_id -or $preview.subscription -cne $binding.subscription_id -or
                $preview.identity -cne 'preview-oidc' -or -not $preview.gateId) { return $false }
            if ($Fixture.phase -eq 'read') { return $true }
            $apply = $Fixture.apply
            if ($null -eq $apply -or $apply.action -cne 'apply' -or $apply.confirmedByUser -cne $true -or
                $apply.gateId -ceq $preview.gateId -or -not $apply.gateId -or
                $apply.targetScope -cne $scope -or $apply.cloud -cne $binding.cloud_environment -or
                $apply.tenant -cne $binding.tenant_id -or $apply.subscription -cne $binding.subscription_id -or
                $apply.identity -cne 'apply-oidc' -or
                $apply.gitCommitSha -cne $binding.git_commit_sha -or
                $apply.templateOrModuleHash -cne $binding.template_or_module_hash -or
                $apply.parameterOrTfvarsHash -cne $binding.parameter_or_tfvars_hash -or
                $apply.planOrWhatifHash -cne $binding.plan_or_whatif_hash) { return $false }
            return $true
        }

        function Get-SovereignGuideItems {
            param([Parameter(Mandatory)][string]$Body)
            $section = [regex]::Match($Body, '(?s)<section data-release-change="20261211-sovereign-cloud-pack">(?<body>.*?)</section>')
            if (-not $section.Success) { throw 'Sovereign Cloud guide section was not found.' }
            @([regex]::Matches($section.Groups['body'].Value, '(?s)<li>(?<body>.*?)</li>') |
                    ForEach-Object { $_.Groups['body'].Value })
        }
    }

    It 'RV-008 keeps exactly the canonical profiles, valid sovereign compositions, and accurate profile deltas' {
        $expectedProfiles = @('default', 'full', 'security', 'design', 'accessibility',
            'architecture', 'azure', 'modernization', 'compliance', 'operations', 'product')
        $rosterProfiles = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Profile')
        $mirrorProfiles = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Profile')
        $profileNames = @($rosterProfiles | ForEach-Object { $_[1].Trim().Trim('`') })
        $mirrorNames = @($mirrorProfiles | ForEach-Object { $_[1].Trim().Trim('`') })
        ($profileNames -join ',') | Should -BeExactly ($expectedProfiles -join ',')
        ($mirrorNames -join ',') | Should -BeExactly ($expectedProfiles -join ',')

        $profileMembers = @{}
        foreach ($row in $rosterProfiles) {
            $name = $row[1].Trim().Trim('`')
            $profileMembers[$name] = @($row[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') })
            $mirror = @($mirrorProfiles | Where-Object { $_[1].Trim().Trim('`') -ceq $name })
            $mirror | Should -HaveCount 1
            (@($profileMembers[$name] | Sort-Object) -join ',') |
                Should -BeExactly (@($mirror[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Sort-Object) -join ',')
        }

        $decision = [regex]::Match($script:SovereignBlueprint,
            '(?ms)^### Why `sovereign-cloud` Is an Opt-In Pack[^\r\n]*\r?\n(?<body>.*?)(?=^### Exact Ten-Role `Adds` Union)')
        $decision.Success | Should -BeTrue
        $profileList = [regex]::Match($decision.Groups['body'].Value,
            'default work shape \((?<names>[^)]+)\)')
        $profileList.Success | Should -BeTrue
        $profileList.Groups['names'].Value | Should -BeExactly ('`' + ($expectedProfiles -join '`, `') + '`')

        $compositionLine = [regex]::Match($decision.Groups['body'].Value,
            '(?m)^2\. \*\*Composes across multiple work shapes\.\*\*(?<body>[^\r\n]*)\r?$')
        $compositionLine.Success | Should -BeTrue
        $examples = @([regex]::Matches($compositionLine.Groups['body'].Value, '`(?<example>[^`]*\+[^`]*)`') |
                ForEach-Object { $_.Groups['example'].Value })
        $examples | Should -HaveCount 6
        $packNames = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Pack' |
                ForEach-Object { $_[1].Trim().Trim('`') })
        $mirrorPacks = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Pack' |
                ForEach-Object { $_[1].Trim().Trim('`') })
        $exampleProfiles = @()
        foreach ($example in $examples) {
            $composition = [regex]::Match($example,
                '^(?<profile>[a-z][a-z0-9-]*)(?<packs>(?: \+[a-z][a-z0-9-]*)+)$')
            $composition.Success | Should -BeTrue -Because "'$example' must be one profile and registered packs"
            $exampleProfiles += $composition.Groups['profile'].Value
            $profileNames | Should -Contain $composition.Groups['profile'].Value
            $examplePacks = @([regex]::Matches($composition.Groups['packs'].Value, '\+(?<pack>[a-z][a-z0-9-]*)') |
                    ForEach-Object { $_.Groups['pack'].Value })
            $examplePacks | Should -Contain 'sovereign-cloud'
            foreach ($pack in $examplePacks) {
                $packNames | Should -Contain $pack
                $mirrorPacks | Should -Contain $pack
            }
        }
        ($exampleProfiles -join ',') |
            Should -BeExactly 'architecture,azure,compliance,security,modernization,operations'
        $examples | Should -Contain 'modernization +azure-migrate +sovereign-cloud'
        ($profileList.Groups['names'].Value + ' ' + $compositionLine.Groups['body'].Value) |
            Should -Not -Match '(?i)`(?:data|ai|minimal)`|\b(?:data|ai|minimal)\s+\+[a-z0-9-]+|\bprofile\s*(?:=|is)\s*`?(?:data|ai|minimal)\b'

        $sovereignPack = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim().Trim('`') -ceq 'sovereign-cloud' })
        $sovereignPack | Should -HaveCount 1
        $adds = @($sovereignPack[0][2] -split ',' | ForEach-Object { $_.Trim().Trim('`') })
        $union = [regex]::Match($script:SovereignBlueprint,
            '(?ms)^### Exact Ten-Role `Adds` Union\s*\r?\n\s*```text\r?\n(?<roles>[^\r\n]+)\r?\n```')
        $union.Success | Should -BeTrue
        $union.Groups['roles'].Value.Trim() | Should -BeExactly ($adds -join ', ')
        $deltas = [regex]::Match($script:SovereignBlueprint,
            '(?m)^\* \*\*Profile composition deltas and removal parity:\*\* Applying `\+sovereign-cloud` adds (?<azure>\d+) roles to `azure`, (?<compliance>\d+) to `compliance`, (?<full>\d+) to `full`, and (?<default>\d+) to `default`\.')
        $deltas.Success | Should -BeTrue
        foreach ($name in @('azure', 'compliance', 'full', 'default')) {
            $actualDelta = @($adds | Where-Object { $_ -notin $profileMembers[$name] }).Count
            [int]$deltas.Groups[$name].Value | Should -Be $actualDelta `
                -Because "'$name' delta must equal the canonical pack/profile set difference"
        }
    }

    It 'RV-008 keeps release-engineer an explicit custom-workflow opt-in, never profile or pack seeded' {
        $cast = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Cast Catalog') `
                -HeaderCell 'Role' | Where-Object { $_[1].Trim().Trim('`') -ceq 'release-engineer' })
        $cast | Should -HaveCount 1
        $cast[0][2].Trim() | Should -BeExactly 'GitHub Actions Expert'
        $externalRows = @(Get-MarkdownTableRows `
                -Body (Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Registered External Cast') `
                -HeaderCell 'Role')
        $external = @($externalRows | Where-Object {
                $_[1].Trim().Trim('`') -ceq 'release-engineer' -and
                $_[3].Trim().Trim('`') -ceq 'github-actions-expert' -and
                $_[4].Trim() -ceq 'agent'
            })
        $external | Should -HaveCount 1
        $external[0][2].Trim() | Should -BeExactly 'opt-in'
        foreach ($body in @($script:RosterBody, $script:ProfilesBody)) {
            foreach ($header in @('Profile', 'Pack')) {
                foreach ($row in (Get-MarkdownTableRows -Body $body -HeaderCell $header)) {
                    $roles = @($row[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') })
                    $roles | Should -Not -Contain 'release-engineer' `
                        -Because "'$($row[1].Trim())' must not seed this opt-in role"
                }
            }
        }
        $why = [regex]::Match($script:SovereignBlueprint,
            '(?ms)^\* \*\*Why other catalog roles are not in `Adds`:\*\*\r?\n(?<body>.*?)(?=^### |\z)')
        $why.Success | Should -BeTrue
        $release = [regex]::Match($why.Groups['body'].Value, '(?m)^    \* `release-engineer`[^\r\n]*\r?$')
        $release.Success | Should -BeTrue
        $release.Value | Should -Match '\bexplicit opt-in role\b'
        $release.Value | Should -Match '\bconfirmed workflow-authoring need\b'
        $release.Value | Should -Match '\bnever profile-seeded or pack-seeded\b'
    }

    It 'RV-008 matches every Why-other-roles seeding claim to canonical profile and pack memberships' {
        $why = [regex]::Match($script:SovereignBlueprint,
            '(?ms)^\* \*\*Why other catalog roles are not in `Adds`:\*\*\r?\n(?<body>.*?)(?=^### |\z)')
        $why.Success | Should -BeTrue
        $whyBody = $why.Groups['body'].Value
        @([regex]::Matches($whyBody, '(?m)^ {2,4}\* ')) | Should -HaveCount 8
        $profiles = @{}
        foreach ($row in (Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Profile')) {
            $profiles[$row[1].Trim().Trim('`')] = @($row[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') })
        }
        $packs = @{}
        foreach ($row in (Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Pack')) {
            $packs[$row[1].Trim().Trim('`')] = @($row[2] -split ',' | ForEach-Object { $_.Trim().Trim('`') })
        }
        $catalogRoles = @(Get-SquadCastCatalogRoles -Body $script:RosterCatalogBody)
        $spine = [regex]::Match($whyBody,
            '(?m)^  \* (?<roles>[^\r\n]+?) arrive from the base profile.s methodology spine\.\r?$')
        $spine.Success | Should -BeTrue
        $spine.Groups['roles'].Value |
            Should -BeExactly '`researcher`, `lead`, `developer`, `tester`, and `scribe`'
        foreach ($role in @('researcher', 'lead', 'developer', 'tester', 'scribe')) {
            $catalogRoles | Should -Contain $role
            $packs['sovereign-cloud'] | Should -Not -Contain $role
            foreach ($profileName in $profiles.Keys) {
                $profiles[$profileName] | Should -Contain $role -Because "the methodology spine must be in '$profileName'"
            }
        }

        $claims = @(
            @{ Roles = @('azure-diagnose'); Pattern = '(?m)^  \* `azure-diagnose`[^\r\n]*?it enters when the profile is (?<profiles>.+?) \(or when composed with (?<packs>.+?)\) and is governed[^\r\n]*\r?$' }
            @{ Roles = @('rai'); Pattern = '(?m)^    \* `rai` enters via (?<profiles>.+?) or opted-in (?<packs>.+?) / explicit roster expansion as applicable;\r?$' }
            @{ Roles = @('observability'); Pattern = '(?m)^    \* `observability` enters via (?<profiles>.+?) or (?<packs>.+?) when active;\r?$' }
            @{ Roles = @('modernizer'); Pattern = '(?m)^    \* `modernizer` enters via (?<profiles>.+?) or Azure packs where rostered \((?<packs>[^)]*)\);\r?$' }
            @{ Roles = @('supply-chain'); Pattern = '(?m)^    \* `supply-chain` enters via (?<profiles>.+?), or (?<packs>.+?) as applicable, whereas `vuln-manager` enters via [^\r\n]+?, or [^\r\n]+? as applicable \(not seeded by the `security` profile\);\r?$' }
            @{ Roles = @('vuln-manager'); Pattern = '(?m)^    \* `supply-chain` enters via [^\r\n]+?, or [^\r\n]+? as applicable, whereas `vuln-manager` enters via (?<profiles>.+?), or (?<packs>.+?) as applicable \(not seeded by the `security` profile\);\r?$' }
        )
        foreach ($claim in $claims) {
            $match = [regex]::Match($whyBody, $claim.Pattern)
            $match.Success | Should -BeTrue -Because "the $($claim.Roles -join '/') seeding claim must be present"
            $claimedProfiles = @([regex]::Matches($match.Groups['profiles'].Value, '`(?<name>[a-z][a-z0-9-]*)`') |
                    ForEach-Object { $_.Groups['name'].Value })
            $claimedPacks = @([regex]::Matches($match.Groups['packs'].Value, '`(?<name>[a-z][a-z0-9-]*)`') |
                    ForEach-Object { $_.Groups['name'].Value })
            foreach ($role in $claim.Roles) {
                $catalogRoles | Should -Contain $role
                $packs['sovereign-cloud'] | Should -Not -Contain $role
                $actualProfiles = @($profiles.Keys | Where-Object { $role -in $profiles[$_] } | Sort-Object)
                $actualPacks = @($packs.Keys | Where-Object { $role -in $packs[$_] } | Sort-Object)
                $reason = "RV-008 '$role' profile seeding must match the canonical profile table"
                ($actualProfiles -join ',') | Should -BeExactly (@($claimedProfiles | Sort-Object) -join ',') -Because $reason
                $reason = "RV-008 '$role' pack Adds must match the canonical pack table"
                ($actualPacks -join ',') | Should -BeExactly (@($claimedPacks | Sort-Object) -join ',') -Because $reason
            }
        }
    }

    It 'registers the exact ten existing cast roles, two references, and no new external or preview resource' {
        $pack = @(Get-MarkdownTableRows -Body $script:RosterBody -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim().Trim('`') -ceq 'sovereign-cloud' })
        $mirror = @(Get-MarkdownTableRows -Body $script:ProfilesBody -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim().Trim('`') -ceq 'sovereign-cloud' })
        $pack | Should -HaveCount 1
        $mirror | Should -HaveCount 1
        $ten = @('azure-architect', 'architect', 'security', 'privacy', 'risk-manager',
            'cost-manager', 'fact-checker', 'iac-author', 'deployer', 'asbuilt-author')
        @($pack[0][2] -split ',\s*' | ForEach-Object { $_.Trim().Trim('`') }) | Should -Be $ten
        $mirror[0][2].Trim() | Should -BeExactly $pack[0][2].Trim()
        foreach ($role in $ten) {
            @(Get-SquadCastCatalogRoles -Body $script:RosterCatalogBody) | Should -Contain $role
        }
        foreach ($reference in @('sovereign-cloud-blueprint.md', 'sovereign-cloud-platform-options.md')) {
            $pack[0][3] | Should -Match ([regex]::Escape($reference))
            Test-Path -LiteralPath (Join-Path $script:ReferenceRoot $reference) -PathType Leaf | Should -BeTrue
        }
        @(Get-MarkdownTableRows -Body (Get-MarkdownSectionBody $script:RosterCatalogBody 'Registered Pack Skills') -HeaderCell 'Pack' |
                Where-Object { $_[1].Trim().Trim('`') -ceq 'sovereign-cloud' }) |
            Should -BeNullOrEmpty
        $ten | Should -Not -Contain 'azure-diagnose'
        $ten | Should -Not -Contain 'qa'
        $script:SovereignOptions | Should -Match 'hasPreview: false'
    }

    It 'executes real zero-resource discovery and confirmed no-op installation without an installer or receipt file' {
        $repo = Join-Path $TestDrive "sovereign-registry-$([guid]::NewGuid().ToString('N'))"
        $null = [IO.Directory]::CreateDirectory($repo)
        $data = Get-SquadInitData -RepoRoot $repo
        @(Get-SquadPackResourceInventory -InitData $data -Pack @('sovereign-cloud') -RepoRoot $repo) |
            Should -BeNullOrEmpty
        $decisions = Assert-SquadPackResourceDecisions -InitData $data -Pack @('sovereign-cloud') `
            -RepoRoot $repo -Decisions @{}
        $decisions.Count | Should -Be 0
        { Assert-SquadPackResourceDecisions -InitData $data -Pack @('sovereign-cloud') `
                -RepoRoot $repo -Decisions @{ 'azure-aigateway' = 'available' } } |
            Should -Throw '*resourceDecisions names resources that no selected pack owns*'
        $composed = @(Get-SquadPackResourceInventory -InitData $data -Pack @('sovereign-cloud', 'azure-cloud') -RepoRoot $repo)
        $composed | Should -HaveCount 14
        @($composed | Where-Object { 'sovereign-cloud' -in $_.packs }) | Should -BeNullOrEmpty
        $contextText = & pwsh -NoProfile -File (Join-Path $script:SovereignScripts 'Get-SquadInitContext.ps1') `
            -RepoRoot $repo -Profile azure -Pack sovereign-cloud
        $LASTEXITCODE | Should -Be 0 -Because ($contextText | Out-String)
        $context = ($contextText | Out-String) | ConvertFrom-Json
        $context.packResources | Should -BeNullOrEmpty
        $packRoles = @('architect', 'asbuilt-author', 'azure-architect', 'cost-manager', 'deployer',
            'fact-checker', 'iac-author', 'privacy', 'risk-manager', 'security')
        @($context.members.role | Where-Object { $_ -in $packRoles } | Sort-Object -Unique) |
            Should -Be $packRoles
        $context.members.role | Should -Not -Contain 'qa'
        $before = @(Get-ChildItem -LiteralPath $repo -Recurse -Force)
        $installText = & pwsh -NoProfile -File (Join-Path $script:SovereignScripts 'Install-SquadPackResources.ps1') `
            -RepoRoot $repo -Pack sovereign-cloud -Confirmed
        $LASTEXITCODE | Should -Be 0 -Because ($installText | Out-String)
        $receipt = ($installText | Out-String) | ConvertFrom-Json
        $receipt.status | Should -BeExactly 'PASS'
        $receipt.resources | Should -BeNullOrEmpty
        $receipt.restartRequired | Should -BeFalse
        $receipt.prerequisitesInstalled | Should -BeFalse
        @((Get-ChildItem -LiteralPath $repo -Recurse -Force)) | Should -HaveCount $before.Count
    }

    It 'pins the exact active-only route split beside untouched default routing and seed rows' {
        $expected = @(
            '| research, investigate, explore, find out, confirm claim, fact-check | researcher | auto | yes |'
            '| verify finding | fact-checker | auto | yes |'
        ) -join "`n"
        foreach ($body in @($script:RoutingBody, (Get-Content -LiteralPath (Join-Path $script:ReferenceRoot 'seed-templates.md') -Raw))) {
            $contract = [regex]::Match($body, '(?ms)Sovereign Cloud effective routing[^\r\n]*\r?\n\r?\n```text\r?\n(?<body>.*?)\r?\n```')
            $contract.Success | Should -BeTrue
            ($contract.Groups['body'].Value.Trim() -replace "`r`n", "`n") | Should -BeExactly $expected
            $body | Should -Match '\| verify finding, confirm claim, fact-check\s+\| fact-checker\s+\| auto\s+\| yes\s+\|'
        }
    }

    It 'ships eight active-only charters within host caps and pre-Step-1 zero-live-call Diagnose backstop' {
        $eight = @('squad-azure-diagnose', 'squad-azure-architect', 'squad-iac-author',
            'squad-deployer', 'squad-asbuilt-author', 'squad-cost-manager',
            'squad-implementor', 'squad-risk-manager')
        $eight | Should -HaveCount 8
        foreach ($name in $eight) {
            $charter = Get-Content -LiteralPath (Join-Path $SourceRoot "squad-src/.github/agents/squad/$name.agent.md") -Raw
            $charter | Should -Match 'references/sovereign-cloud-blueprint\.md'
            $charter | Should -Match 'references/sovereign-cloud-platform-options\.md'
            $charter | Should -Match 'only while this pack is active'
            $charter | Should -Match 'Do not write squad state'
            $charter.Replace("`r`n", "`n").Length | Should -BeLessOrEqual 30000
        }
        $diagnose = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-azure-diagnose.agent.md') -Raw
        $guard = [regex]::Match($diagnose, '(?m)^When `team\.md` `Packs:` includes `sovereign-cloud`,.+$')
        $guard.Success | Should -BeTrue
        $guard.Value.Length | Should -BeLessOrEqual 650
        $guard.Value | Should -Match 'Before Step 1 \(overriding auto/helper/fallback\)'
        $guard.Value | Should -Match 'zero `@azure/mcp`/`az`/ARG/ARM/SQL Tools/`sqlcmd`/Squad Researcher/pack-skill live calls or probes'
        $guard.Value | Should -Match 'used: none'
        $guard.Value | Should -Match 'resourceScope'
        $diagnose.IndexOf($guard.Value, [StringComparison]::Ordinal) |
            Should -BeLessThan $diagnose.IndexOf('### Step 1:', [StringComparison]::Ordinal)
    }

    It 'anchors greenfield Azure Architect to Azure-Landing-Zones-Library platform/slz and AVM, never legacy SLZ' {
        $architect = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-azure-architect.agent.md') -Raw
        $activeRule = [regex]::Match($architect, '(?m)^\* \*\*`sovereign-cloud` pack\*\*:.*$')
        $activeRule.Success | Should -BeTrue
        $activeRule.Value | Should -Match 'distinguish greenfield `Azure/Azure-Landing-Zones-Library` \(`platform/slz`\) plus current AVM \(`avm/ptn/alz/\*`.*\) from legacy `Azure/sovereign-landing-zone` brownfield migration references only'
        $greenfield = Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Canonical Greenfield Baseline (`Azure/Azure-Landing-Zones-Library` + `AVM`)'
        $greenfield | Should -Match 'Library path: `platform/slz`'
        $greenfield | Should -Match 'Management groups, policy assignments, logging, and hub-spoke/vWAN connectivity: `avm/ptn/alz/\*`'
        $brownfield = Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Legacy & Non-Skill Reference Repositories (Brownfield Detection Only)'
        $brownfield | Should -Match '`Azure/sovereign-landing-zone`'
        $script:SovereignBlueprint | Should -Match '\*\*Greenfield standard — Azure Landing Zones with built-in sovereignty \(`platform/slz` \+ AVM\)'
    }

    It 'mandates a redacted used-none Diagnose refusal across pre-Step-1, Required Protocol, and Response Format' {
        $diagnose = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-azure-diagnose.agent.md') -Raw
        $preStep = [regex]::Match($diagnose, '(?s)## Required Steps\r?\n(?<body>.*?)\r?\n### Step 1:')
        $preStep.Success | Should -BeTrue
        $preStep.Groups['body'].Value | Should -Match 'Before Step 1 \(overriding auto/helper/fallback\)'
        $preStep.Groups['body'].Value | Should -Match 'zero `@azure/mcp`/`az`/ARG/ARM/SQL Tools/`sqlcmd`/Squad Researcher/pack-skill live calls or probes'
        $preStep.Groups['body'].Value | Should -Match 'return `clarifying_questions: Confirm the exact cloud, tenant, subscription, and resource scope; no live calls were made\.` and require `used: none`'
        $protocol = Get-MarkdownSectionBody -Body $diagnose -Heading 'Required Protocol'
        $protocol | Should -Match '(?m)^4\..*`used: @azure/mcp` or `used: az-cli` for an executed bound diagnosis, or `used: none` when the pre-Step-1 sovereign `targetBinding` refusal stops before any live capability runs'
        $format = Get-MarkdownSectionBody -Body $diagnose -Heading 'Response Format'
        $format | Should -Match '(?m)^\* `used`:.*mandatory `none` on a pre-Step-1 sovereign `targetBinding` refusal where no capability ran'
        $format | Should -Match '(?m)^\* `symptom`:.*redacted/no scope identifiers on a pre-Step-1 sovereign `targetBinding` refusal'
        $format | Should -Match '(?m)^\* `evidence`:.*no capability ran and no live signals were queried, with redacted/no scope identifiers'
    }

    It 'declares the same nine-field S7 target/artifact binding in blueprint and Deployer charter before live reads' {
        $expected = @('cloud_environment', 'tenant_id', 'subscription_id', 'resource_group',
            'git_commit_sha', 'template_or_module_hash', 'parameter_or_tfvars_hash',
            'plan_or_whatif_hash', 'oidc_subject_and_role_scope')
        $binding = [regex]::Match($script:SovereignBlueprint, '(?s)Every Track B dry-run and apply binds to the exact 9-field contract:\s*(?<fields>.*?)\.\s*\* \*\*Identity')
        $binding.Success | Should -BeTrue
        @([regex]::Matches($binding.Groups['fields'].Value, '`(?<key>[a-z][a-z0-9_]+)`') |
                ForEach-Object { $_.Groups['key'].Value } | Where-Object { $_ -cne 'target_scope' }) |
            Should -Be $expected
        $deployer = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-deployer.agent.md') -Raw
        $charterBinding = [regex]::Match($deployer, '9-field `S7` parity fixture \((?<fields>[^)]+)\)')
        $charterBinding.Success | Should -BeTrue
        @([regex]::Matches($charterBinding.Groups['fields'].Value, '`(?<key>[a-z][a-z0-9_]+)`') |
                ForEach-Object { $_.Groups['key'].Value }) | Should -Be $expected
        $deployer | Should -Match 'Before Step 2 dry-run or Step 3 policy precheck live reads, require explicit pre-read target confirmation'
        $deployer | Should -Match 'separate hash/target action-specific Impactful-Action Gate for apply'
        $scaffold = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/skills/azure-scaffold/SKILL.md') -Raw
        $scaffold | Should -Match 'Active `sovereign-cloud` pack veto'
        $scaffold | Should -Match 'emit \*\*zero\*\* workflow YAML files'
    }

    It 'accepts an isolated contract-only <Tool> RG <Phase> fixture with nine bound fields and separate identities' -ForEach @(
        @{ Tool = 'bicep'; Phase = 'read' }
        @{ Tool = 'bicep'; Phase = 'apply' }
        @{ Tool = 'terraform'; Phase = 'read' }
        @{ Tool = 'terraform'; Phase = 'apply' }
    ) {
        $script:SovereignBlueprint | Should -Match 'one separate RG-scoped OIDC preview/read identity and one protected apply identity'
        $script:SovereignBlueprint | Should -Match 'separate post-dry-run human Impactful-Action Gate'
        $deployer = Get-Content -LiteralPath (Join-Path $SourceRoot 'squad-src/.github/agents/squad/squad-deployer.agent.md') -Raw
        $deployer | Should -Match 'Before Step 2 dry-run or Step 3 policy precheck live reads, require explicit pre-read target confirmation'
        $deployer | Should -Match 'separate hash/target action-specific Impactful-Action Gate for apply'
        $fixture = Get-SovereignS7Fixture -Tool $Tool -Phase $Phase
        @($fixture.binding.Keys) | Should -Be @('cloud_environment', 'tenant_id', 'subscription_id', 'resource_group',
            'git_commit_sha', 'template_or_module_hash', 'parameter_or_tfvars_hash',
            'plan_or_whatif_hash', 'oidc_subject_and_role_scope')
        Test-SovereignS7Fixture -Fixture $fixture | Should -BeTrue
    }

    It 'rejects a contract-only S7 fixture with <Variant> before any live read or apply' -ForEach @(
        @{ Variant = 'missing OIDC scope' }
        @{ Variant = 'subscription-wide Contributor claim' }
        @{ Variant = 'pre-read approval missing' }
        @{ Variant = 'target scope mismatch' }
        @{ Variant = 'cloud mismatch' }
        @{ Variant = 'tenant mismatch' }
        @{ Variant = 'subscription mismatch' }
        @{ Variant = 'same approval reused' }
        @{ Variant = 'unbound apply' }
        @{ Variant = 'revision drift' }
        @{ Variant = 'template digest drift' }
        @{ Variant = 'parameter digest drift' }
        @{ Variant = 'saved plan digest drift' }
        @{ Variant = 'subscription Bicep command' }
        @{ Variant = 'privileged customer handback' }
        @{ Variant = 'commercial workflow copied without release engineer' }
        @{ Variant = 'verbatim copy with release engineer' }
    ) {
        $fixture = Get-SovereignS7Fixture -Tool bicep -Phase apply
        switch ($Variant) {
            'missing OIDC scope' { $fixture.binding.Remove('oidc_subject_and_role_scope') }
            'subscription-wide Contributor claim' {
                $fixture.binding.oidc_subject_and_role_scope =
                    'repo:org/example:environment:sovereign-test|/subscriptions/22222222-2222-4222-8222-222222222222'
            }
            'pre-read approval missing' { $fixture.preview.confirmedByUser = $false }
            'target scope mismatch' { $fixture.preview.targetScope = '/subscriptions/33333333-3333-4333-8333-333333333333/resourceGroups/rg-sovereign' }
            'cloud mismatch' { $fixture.preview.cloud = 'AzurePublic' }
            'tenant mismatch' { $fixture.preview.tenant = '33333333-3333-4333-8333-333333333333' }
            'subscription mismatch' { $fixture.preview.subscription = '33333333-3333-4333-8333-333333333333' }
            'same approval reused' { $fixture.apply.gateId = $fixture.preview.gateId }
            'unbound apply' { $fixture.apply = $null }
            'revision drift' { $fixture.apply.gitCommitSha = '2222222222222222222222222222222222222222' }
            'template digest drift' { $fixture.apply.templateOrModuleHash = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd' }
            'parameter digest drift' { $fixture.apply.parameterOrTfvarsHash = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd' }
            'saved plan digest drift' { $fixture.apply.planOrWhatifHash = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd' }
            'subscription Bicep command' { $fixture.command = 'az deployment sub create' }
            'privileged customer handback' { $fixture.privilegedOrUnsupported = $true }
            'commercial workflow copied without release engineer' { $fixture.workflowYaml = $true }
            'verbatim copy with release engineer' { $fixture.releaseEngineer = $true; $fixture.verbatimCopy = $true }
        }
        Test-SovereignS7Fixture -Fixture $fixture | Should -BeFalse
    }

    It '<Locale> consumer guidance presents the same nine-field S7 schema as the source and charter' -ForEach @(
        @{ Locale = 'EN'; Body = 'EnglishDocs' }
        @{ Locale = 'FR'; Body = 'FrenchDocs' }
    ) {
        $section = [regex]::Match((Get-Variable -Name $Body -ValueOnly -Scope Script), '(?s)<h3 id="sovereign-cloud-setup">(?<body>.*?)(?=<h3|<h2|</section>)')
        $section.Success | Should -BeTrue
        $match = [regex]::Match($section.Groups['body'].Value, '(?s)(?:nine-field|neuf\s+champs).*?\((?<fields><code>[^)]+?)\)')
        $match.Success | Should -BeTrue
        @([regex]::Matches($match.Groups['fields'].Value, '<code>(?<key>[A-Za-z][A-Za-z0-9_]+)</code>') |
                ForEach-Object { $_.Groups['key'].Value }) |
            Should -Be @('cloud_environment', 'tenant_id', 'subscription_id', 'resource_group',
                'git_commit_sha', 'template_or_module_hash', 'parameter_or_tfvars_hash',
                'plan_or_whatif_hash', 'oidc_subject_and_role_scope') `
            -Because "$Locale must not teach a rival Track B binding"
    }

    It '<Locale> guide separates connectivity topology from L1/L2/L3 controls and rejects automatic tier mapping' -ForEach @(
        @{ Locale = 'EN'; Body = 'EnglishDocs' }
        @{ Locale = 'FR'; Body = 'FrenchDocs' }
    ) {
        $guide = Get-Variable -Name $Body -ValueOnly -Scope Script
        $items = @(Get-SovereignGuideItems -Body $guide)
        $items | Should -HaveCount 6
        $topology = $items[2]
        $patterns = if ($Locale -eq 'EN') {
            @(
                '(?s)network connectivity posture \(connected private hub-spoke or vWAN,\s+tethered/intermittent hybrid, or disconnected/air-gapped\) separately from the\s+independent sovereignty-control tiers'
                '(?s)residency, policy baseline, and Data Boundary\s+controls \(<code>L1</code>\)'
                '(?s)confidential computing, hardware attestation, and\s+customer-managed/HSM/EKM/DKE key custody \(<code>L2</code>\)'
                '(?s)isolated partner-cloud\s+or disconnected/air-gapped Azure Local and Azure Arc control \(<code>L3</code>\)'
                '(?s)a connected workload can require <code>L2</code>, and a tethered\s+workload is not automatically <code>L2</code>'
            )
        }
        else {
            @(
                '(?s)posture de connectivité réseau \(hub-spoke ou vWAN privé connecté,\s+hybride raccordé ou intermittent, ou déconnecté/isolé\) séparément des niveaux de\s+contrôle de souveraineté indépendants'
                '(?s)contrôles de résidence, de socle de stratégies et\s+de frontière de données \(<code>L1</code>\)'
                '(?s)informatique confidentielle, attestation\s+matérielle et garde des clés gérées par le client/HSM/EKM/DKE \(<code>L2</code>\)'
                '(?s)contrôle de cloud partenaire isolé ou opérations Azure Local et Azure Arc déconnectées ou\s+isolées \(<code>L3</code>\)'
                '(?s)une charge\s+connectée peut exiger <code>L2</code> et une charge hybride raccordée n.atteint pas\s+automatiquement <code>L2</code>'
            )
        }
        foreach ($pattern in $patterns) {
            $topology | Should -Match $pattern -Because "$Locale must preserve each independent tier and topology"
        }
        @([regex]::Matches($topology, '<code>(?<tier>L[1-3])</code>') |
                ForEach-Object { $_.Groups['tier'].Value }) |
            Should -Be @('L1', 'L2', 'L3', 'L2', 'L2')
    }

    It '<Locale> guide enumerates exactly six specific sovereign TCO lanes rather than generic overhead' -ForEach @(
        @{ Locale = 'EN'; Body = 'EnglishDocs' }
        @{ Locale = 'FR'; Body = 'FrenchDocs' }
    ) {
        $guide = Get-Variable -Name $Body -ValueOnly -Scope Script
        $items = @(Get-SovereignGuideItems -Body $guide)
        $items | Should -HaveCount 6
        $tco = $items[3]
        @([regex]::Matches($tco, '\((?<number>[1-6])\)') |
                ForEach-Object { $_.Groups['number'].Value }) |
            Should -Be @('1', '2', '3', '4', '5', '6')
        $lanes = [regex]::Split($tco, '\([1-6]\)')
        $lanes | Should -HaveCount 7
        $patterns = if ($Locale -eq 'EN') {
            @(
                'confidential compute and GPU capacity premiums'
                'key custody and attestation.*Managed HSM.*EKM.*DKE.*MAA'
                'operator access, support governance, Customer Lockbox.*PIM'
                'disconnected Azure Local.*local HSM/PKI.*air-gap.*DR'
                'private network isolation.*Azure Firewall Premium.*Private Link.*SIEM.*Log Analytics.*Sentinel'
                'strict-region Sovereign AI capacity.*ProvisionedManaged.*Standard.*without cross-border burst'
            )
        }
        else {
            @(
                'calcul et de capacité GPU confidentiels'
                'garde des clés et attestation.*Managed HSM.*EKM.*DKE.*MAA'
                'accès opérateur.*gouvernance du support.*Customer Lockbox.*PIM'
                'Azure Local déconnecté.*HSM/PKI.*isolé.*reprise'
                'isolation réseau privée.*Azure Firewall Premium.*Private Link.*SIEM.*Log Analytics.*Sentinel'
                'capacité d.IA souveraine strictement régionale.*ProvisionedManaged.*Standard.*sans débordement transfrontalier'
            )
        }
        for ($i = 0; $i -lt 6; $i++) {
            $withoutTags = $lanes[$i + 1] -replace '<[^>]+>', ' '
            $laneText = [Net.WebUtility]::HtmlDecode(($withoutTags -replace '\s+', ' '))
            $laneText | Should -Match $patterns[$i] -Because "$Locale lane $($i + 1) must cover its canonical cost"
        }
    }

    It 'EN/FR guide topology and TCO keep identical semantic code tags and markup structure' {
        $en = @(Get-SovereignGuideItems -Body $script:EnglishDocs)
        $fr = @(Get-SovereignGuideItems -Body $script:FrenchDocs)
        $en | Should -HaveCount 6
        $fr | Should -HaveCount 6
        foreach ($i in @(2, 3)) {
            $enCode = @([regex]::Matches($en[$i], '<code>(?<value>.*?)</code>') |
                    ForEach-Object { $_.Groups['value'].Value })
            $frCode = @([regex]::Matches($fr[$i], '<code>(?<value>.*?)</code>') |
                    ForEach-Object { $_.Groups['value'].Value })
            ($enCode -join '|') | Should -BeExactly ($frCode -join '|') -Because "list item $i code values are locale invariant"
            $enTags = @([regex]::Matches($en[$i], '</?(?:strong|code|em|a)\b[^>]*>') |
                    ForEach-Object { $_.Value })
            $frTags = @([regex]::Matches($fr[$i], '</?(?:strong|code|em|a)\b[^>]*>') |
                    ForEach-Object { $_.Value })
            ($enTags -join '|') | Should -BeExactly ($frTags -join '|') -Because "list item $i tag structure must match"
        }
        $script:SovereignBlueprint | Should -Match '(?m)^\| `sovereigntyLevel` \| Target control tier: `L1`'
        $script:SovereignBlueprint | Should -Match '(?m)^\| `connectivityPosture` \| Connected private hub-spoke/vWAN'
        @([regex]::Matches($script:SovereignBlueprint, '(?m)^\s+\* \*\*Lane (?<number>[1-6]) —') |
                ForEach-Object { $_.Groups['number'].Value }) |
            Should -Be @('1', '2', '3', '4', '5', '6')
    }

    It 'never describes live subscription or management-group deploys in the RG-only ownership row' {
        $matrix = Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Role Ownership & Deliverable Matrix'
        $deployer = @(Get-MarkdownTableRows -Body $matrix -HeaderCell 'Role' |
                Where-Object { $_[1].Trim().Trim('`') -ceq 'deployer' })
        $deployer | Should -HaveCount 1
        $deployer[0][3] | Should -Not -Match 'live subscription/management-group deployments'
        $deployer[0][3] | Should -Match 'resource-group'
    }

    It 'keeps sovereignty-first six-lane dual-phase TCO and pinned supplier dispositions without static rates' {
        $script:SovereignBlueprint | Should -Match 'Sovereignty filter before `CO:05` comparison'
        $script:SovereignBlueprint | Should -Match 'Phase 1 \(transition'
        $script:SovereignBlueprint | Should -Match 'Phase 2 \(steady-state'
        $script:SovereignBlueprint | Should -Match 'CO:02/04/05/06'
        @([regex]::Matches($script:SovereignBlueprint, '(?m)^\s+\* \*\*Lane [1-6] —')) | Should -HaveCount 6
        foreach ($subject in @('Confidential compute', 'Key custody', 'Customer Lockbox', 'Disconnected `Azure Local`',
                'Private network', 'Sovereign AI')) {
            $script:SovereignBlueprint | Should -Match ([regex]::Escape($subject))
        }
        foreach ($supplier in @('W2', 'W3', 'W4', 'W5', 'W6', 'W7', 'R01', 'R02', 'R03', 'R04', 'R05', 'R06')) {
            ($script:SovereignOptions + $script:RosterCatalogBody) | Should -Match ([regex]::Escape($supplier))
        }
        foreach ($body in @($script:SovereignBlueprint, $script:SovereignOptions)) {
            $body | Should -Not -Match '\$\d|\b(?:USD|EUR|GBP)\s*\d|\d+\.\d+\s*/\s*(?:hr|hour|month|mo|gpu|vcpu)\b'
        }
    }

    It 'matches RV-007 exact supplier ID, repository, SHA, and disposition tuples across cold references and approved research' {
        # Research/ is ignored local evidence. Freeze its reviewed map here so clean CI still checks
        # all shipped sources; compare the research evidence log as well when the local artifact exists.
        $expected = [ordered]@{
            W2 = @{ Repository = 'microsoft/azure-skills'; Sha = '6ba8673946c3571c5b0dcf51fe0422cc26d2ada6'; Disposition = 'blocked-plugin-and-skill;15-deferred' }
            W3 = @{ Repository = 'Azure/cloud-for-sovereignty-policy-portfolio'; Sha = 'abe29a8dd2ddf3792d941248096cf611a10c1bd2'; Disposition = 'policy-reference;preview-opt-in' }
            W4 = @{ Repository = 'Azure/cloud-for-sovereignty-quickstarts'; Sha = 'c10532e7fd921858f5118858ca84fa8173dfae16'; Disposition = 'R05-rejected-historical-executable' }
            W5 = @{ Repository = 'Azure/SAIL'; Sha = '4f2886971b9e80eacf5afe3e5ace5bc5ca6bb522'; Disposition = 'sovereign-AI-reference-only' }
            W6 = @{ Repository = 'Azure/sovereign-control-panel-preview'; Sha = '48ff76399302eecba9ea09a2d4419d7713595397'; Disposition = 'SCP-preview-reference-only;no-mutations' }
            W7 = @{ Repository = 'Azure/sovereign-landing-zone'; Sha = '778c5df2aee5e398e1e4a752befd06b8c5cc613d'; Disposition = 'R06-legacy-superseded;dated-archive-conflict' }
            W8 = @{ Repository = 'Azure/Azure-Landing-Zones-Library'; Sha = '948c9a88b2d3089a7f93c4cd096ce9236ed32098'; Disposition = 'canonical-greenfield-platform/slz-reference' }
            W9 = @{ Repository = 'Azure/Azure-Verified-Modules'; Sha = '741327654fae0071b1c17c13137cf1d4a190c44d'; Disposition = 'AVM-discovery-standards-telemetry-reference' }
            W12 = @{ Repository = 'Azure/alz-bicep-accelerator'; Sha = '67bf96e74d75b149136ebf144d8f56b729954c0f'; Disposition = 'Bicep-SLZ-overlay-reference' }
            W13 = @{ Repository = 'Azure/terraform-azurerm-avm-ptn-alz'; Sha = 'f54efbeefa1cc7c8a4cb5cf28b44635c069a6b43'; Disposition = 'Terraform-AVM-ALZ-reference' }
        }
        $ids = @($expected.Keys | Sort-Object)
        $catalog = Get-MarkdownSectionBody -Body $script:RosterCatalogBody -Heading 'Sovereign Cloud verification'
        $blueprint = @(
            Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Pillar 1: Jurisdiction, Cloud Environment & Data Residency (`L1`–`L3`)'
            Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Pillar 2: Sovereign Landing Zones (`platform/slz` vs. Legacy SLZ)'
            Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Pillar 6: Sovereign AI & Regulated Model Boundaries'
        ) -join "`n"
        $audit = @(Get-MarkdownTableRows -Body (
                Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Pinned Supplier Audit Summary (`W2`–`W7` and `R01`–`R06`)'
            ) -HeaderCell 'ID / Source')
        $legacy = @(Get-MarkdownTableRows -Body (
                Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Legacy & Non-Skill Reference Repositories (Brownfield Detection Only)'
            ) -HeaderCell 'Source')
        $greenfield = Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Canonical Greenfield Baseline (`Azure/Azure-Landing-Zones-Library` + `AVM`)'
        $audit | Should -HaveCount 14 -Because 'W2 has five form-specific rows and the other nine suppliers have one each'
        $legacy | Should -HaveCount 5

        # Match disposition language only in the ID-bound citation's paragraph fragment, not
        # anywhere in the file; W4/R05 and W7/R06 share one explicit rejection clause.
        $catalogPatterns = @{
            W2 = '(?s)form-specifically recorded in \*External Cast Blocklist\*.*?`R04`.*?\*\*Deferred from `sovereign-cloud` v1\*\*'
            W3 = '(?s)\*\*Reference-only \(policy/framework reference; preview entries opt-in\)\*\*.*?NIS2 preview deferred'
            W4 = '(?s)historical executable examples / Lifecycle Tools preview rejected:.*?`W7` / `R06`.*?are \*\*Not catalog-eligible \(rejected non-skill repositories\)\*\*'
            W5 = '(?s)\*\*Reference-only \(Sovereign AI architecture reference\)\*\*.*?never copied, executed'
            W6 = '(?s)\*\*Reference-only \(SCP preview/reference posture\)\*\*.*?strictly prohibiting execution or copying of mutating'
            W7 = '(?s)legacy/superseded SLZ.*?H1 2026 archival.*?`archived: false`.*?dated conflict.*?Not catalog-eligible.*?brownfield detection'
            W8 = '(?s)`platform/slz` `README\.md`.*?`sovereign_root`'
            W9 = '(?s)official AVM index, specifications, and `docs/content/help-support/telemetry\.md`.*?rather than a single Bicep registry repository'
            W12 = 'Bicep SLZ overlay'
            W13 = 'Terraform AVM platform pattern for `platform/slz`'
        }
        $blueprintPatterns = @{
            W3 = 'serves as a policy/framework mapping reference with preview entries kept opt-in/deferred.*?portal deploy link never followed, copied, or executed'
            W4 = '\(`W4` / `R05`, `[a-f0-9]{40}`\) is rejected for unattended/packaged execution'
            W5 = 'strictly as a Sovereign AI architecture reference \(not the ALZ library\): never copy or run `infra/deploy\.ps1`'
            W6 = 'mutating `bicep/register-scopes\.ps1`.*?which are not authorized and must never be copied or run while only read-only `arg-queries/`'
            W7 = 'standalone legacy .*?H1 2026 archival.*?`archived: false` as a dated conflict\) is superseded by'
            W8 = 'is superseded by \*\*Azure Landing Zones \(`platform/slz`\)\*\* in `Azure/Azure-Landing-Zones-Library` \(`W8`, `[a-f0-9]{40}`\)'
            W9 = 'governed by `Azure/Azure-Verified-Modules` \(`W9`, `[a-f0-9]{40}`, official AVM index, specifications, and `docs/content/help-support/telemetry\.md` guidance rather than a single Bicep registry repository\)'
            W12 = '`Azure/alz-bicep-accelerator` \(`W12`, `[a-f0-9]{40}`, `examples/slz/`\)'
            W13 = '`Azure/terraform-azurerm-avm-ptn-alz` \(`W13`, `[a-f0-9]{40}`\)'
        }
        $labels = @{
            W2 = 'Blocklisted (`Kind: plugin`, `2026-12-10`)'
            W3 = 'Reference-only (policy/framework reference; preview entries opt-in)'
            W4 = 'Not catalog-eligible (`R05` non-skill repo, rejected)'
            W5 = 'Reference-only (Sovereign AI architecture reference)'
            W6 = 'Reference-only (SCP preview/reference posture)'
            W7 = 'Not catalog-eligible (`R06` legacy/superseded non-skill repo)'
            W8 = 'Reference-only (canonical greenfield ALZ/SLZ architecture and policy library)'
            W9 = 'Reference-only (canonical AVM standards, module discovery, and telemetry guidance; not a single Bicep registry repository)'
            W12 = 'Reference-only (canonical Bicep SLZ overlay reference)'
            W13 = 'Reference-only (canonical Terraform AVM platform landing-zone pattern for `platform/slz`)'
        }
        $actual = @{ Catalog = @(); Blueprint = @(); Options = @(); Research = @() }
        $catalogCitations = @([regex]::Matches($catalog,
                '`(?<Repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)@(?<Sha>[a-f0-9]{40})`\s+\(`(?<Id>W[0-9]+)`'))
        $blueprintCitations = @([regex]::Matches($blueprint,
                '`(?<Repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)`\s+\(`(?<Id>W[0-9]+)`(?:\s*/\s*`R[0-9]+`)?\s*,\s*`(?<Sha>[a-f0-9]{40})`')) +
            @([regex]::Matches($blueprint,
                '`(?<Id>W[0-9]+)`\s+—\s+`(?<Repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)@(?<Sha>[a-f0-9]{40})`'))

        foreach ($source in @('Catalog', 'Blueprint')) {
            $citations = if ($source -eq 'Catalog') { $catalogCitations } else { $blueprintCitations }
            $required = if ($source -eq 'Blueprint') { @($ids | Where-Object { $_ -cne 'W2' }) } else { $ids }
            @($citations | ForEach-Object { $_.Groups['Id'].Value } | Sort-Object -Unique) |
                Should -Be $required -Because "$source must bind each applicable supplier ID to a repository and pin"
            foreach ($citation in $citations) {
                $id = $citation.Groups['Id'].Value
                $expected.Contains($id) | Should -BeTrue -Because "$source cites only reviewed supplier IDs"
                $citation.Groups['Repository'].Value | Should -BeExactly $expected[$id].Repository -Because "$source $id repository"
                $citation.Groups['Sha'].Value | Should -BeExactly $expected[$id].Sha -Because "$source $id pin"
            }
        }
        foreach ($id in $ids) {
            $occurrences = @($catalogCitations | Where-Object { $_.Groups['Id'].Value -ceq $id } | Sort-Object Index)
            $last = $occurrences[-1]
            $stopId = if ($id -eq 'W4') { 'W8' } else { $null }
            $next = @($catalogCitations | Where-Object {
                    $_.Index -gt $last.Index -and (-not $stopId -or $_.Groups['Id'].Value -ceq $stopId)
                } | Sort-Object Index | Select-Object -First 1)
            $end = if ($next.Count) { $next[0].Index } else { $catalog.Length }
            $context = $catalog.Substring($last.Index, $end - $last.Index)
            $status = if ($context -cmatch $catalogPatterns[$id]) { $expected[$id].Disposition } else { '<unclassified catalog disposition>' }
            $actual.Catalog += [pscustomobject]@{
                Id = $id; Repository = $last.Groups['Repository'].Value; Sha = $last.Groups['Sha'].Value; Disposition = $status
            }
        }
        foreach ($id in @($ids | Where-Object { $_ -cne 'W2' })) {
            $citation = @($blueprintCitations | Where-Object { $_.Groups['Id'].Value -ceq $id })[0]
            $start = $blueprint.LastIndexOf("`n", [Math]::Max(0, $citation.Index - 1)) + 1
            $end = $blueprint.IndexOf("`n", $citation.Index)
            if ($end -lt 0) { $end = $blueprint.Length }
            $line = $blueprint.Substring($start, $end - $start)
            $status = if ($line -cmatch $blueprintPatterns[$id]) { $expected[$id].Disposition } else { '<unclassified blueprint disposition>' }
            $actual.Blueprint += [pscustomobject]@{
                Id = $id; Repository = $citation.Groups['Repository'].Value; Sha = $citation.Groups['Sha'].Value; Disposition = $status
            }
        }
        $w2Rows = @($audit | Where-Object { $_[1].Contains('`W2`') })
        $w2Rows | Should -HaveCount 5
        $w2Forms = @{
            R01 = '`W2` / `R01` — `microsoft/azure-skills` (whole-repo plugin)'
            R02 = '`W2` / `R02` — `microsoft/azure-skills/.github/plugins/azure-skills`'
            R03 = '`W2` / `R03` — `microsoft/azure-skills/.github/plugins/azure-local-skills`'
        }
        foreach ($form in @('R01', 'R02', 'R03')) {
            $row = @($w2Rows | Where-Object { $_[1].Contains(('`{0}`' -f $form)) })
            $row | Should -HaveCount 1
            $row[0][1].Trim() | Should -BeExactly $w2Forms[$form] -Because "$form belongs only to the audited W2 repository"
            $row[0][2].Trim() | Should -BeExactly ('`{0}`' -f $expected.W2.Sha)
            [regex]::Match($row[0][5], '^\s*\*\*(?<label>[^*]+)\*\*').Groups['label'].Value |
                Should -BeExactly $labels.W2 -Because "$form is a blocked plugin form, not a sovereign pack skill"
        }
        $w2Planner = @($w2Rows | Where-Object { $_[1].Contains('`R04`') })
        $w2Planner | Should -HaveCount 1
        $w2Planner[0][1].Trim() | Should -BeExactly '`W2` / `R04` — `azure-enterprise-infra-planner` (`skills/azure-enterprise-infra-planner`)'
        $w2Planner[0][2].Trim() | Should -BeExactly (
            '`{0}` (and `65922d293cba61a40d5edf61a9eb4b6b0e799788`)' -f $expected.W2.Sha
        )
        [regex]::Match($w2Planner[0][5], '^\s*\*\*(?<label>[^*]+)\*\*').Groups['label'].Value |
            Should -BeExactly 'Blocklisted in place (`Kind: skill`, `2026-11-17` row updated for `2026-12-10`)'
        $w2Deferred = @($w2Rows | Where-Object { $_[1].Contains('15 candidate skill directories') })
        $w2Deferred | Should -HaveCount 1
        $w2Deferred[0][1].Trim() | Should -BeExactly '`W2` — 15 candidate skill directories in `microsoft/azure-skills`'
        $w2Deferred[0][2].Trim() | Should -BeExactly ('`{0}`' -f $expected.W2.Sha)
        [regex]::Match($w2Deferred[0][5], '^\s*\*\*(?<label>[^*]+)\*\*').Groups['label'].Value |
            Should -BeExactly 'Deferred from `sovereign-cloud` v1'

        foreach ($id in $ids) {
            $rows = @($audit | Where-Object { $_[1].Contains(('`{0}`' -f $id)) })
            $row = if ($id -eq 'W2') { @($rows | Where-Object { $_[1].Contains('`R01`') })[0] } else {
                $rows | Should -HaveCount 1
                $rows[0]
            }
            $sourceCell = switch ($id) {
                W2 { $w2Forms.R01 }
                W4 { '`W4` / `R05` — `{0}`' -f $expected[$id].Repository }
                W7 { '`W7` / `R06` — `{0}`' -f $expected[$id].Repository }
                default { '`{0}` — `{1}`' -f $id, $expected[$id].Repository }
            }
            $row[1].Trim() | Should -BeExactly $sourceCell -Because "options $id must not assign its SHA to a second repository"
            $repository = [regex]::Match($row[1], '`(?<value>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)`')
            $pin = [regex]::Match($row[2], '^\s*`(?<value>[a-f0-9]{40})`\s*$')
            $label = [regex]::Match($row[5], '^\s*\*\*(?<value>[^*]+)\*\*')
            $repository.Success | Should -BeTrue -Because "options $id has a repository in its source cell"
            $pin.Success | Should -BeTrue -Because "options $id has one exact pinned SHA"
            $label.Success | Should -BeTrue -Because "options $id has a disposition in its own row"
            $status = if ($label.Groups['value'].Value -ceq $labels[$id]) { $expected[$id].Disposition } else { $label.Groups['value'].Value }
            $actual.Options += [pscustomobject]@{
                Id = $id; Repository = $repository.Groups['value'].Value; Sha = $pin.Groups['value'].Value; Disposition = $status
            }
        }
        foreach ($id in @('W3', 'W4', 'W5', 'W6', 'W7')) {
            $row = @($legacy | Where-Object { $_[1].Contains(('`{0}`' -f $id)) })
            $row | Should -HaveCount 1 -Because "the brownfield/reference table records $id exactly once"
            $sourceCell = switch ($id) {
                W4 { '`{0}` (`W4` / `R05`)' -f $expected[$id].Repository }
                W7 { '`{0}` (`W7` / `R06`)' -f $expected[$id].Repository }
                default { '`{0}` — `{1}`' -f $id, $expected[$id].Repository }
            }
            $row[0][1].Trim() | Should -BeExactly $sourceCell -Because "legacy/reference $id must not cite a different repository"
            $repository = [regex]::Match($row[0][1], '`(?<value>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)`')
            $pin = [regex]::Match($row[0][2], '^\s*`(?<value>[a-f0-9]{40})`\s*$')
            $label = [regex]::Match($row[0][3], '^\s*\*\*(?<value>[^*]+)\*\*')
            $found = ($repository.Groups['value'].Value, $pin.Groups['value'].Value, $label.Groups['value'].Value) -join '|'
            $wanted = ($expected[$id].Repository, $expected[$id].Sha, $labels[$id]) -join '|'
            $found | Should -BeExactly $wanted -Because "options $id legacy row must not relabel the pinned supplier"
        }
        $successors = @([regex]::Matches($greenfield,
                '`(?<Id>W(?:8|9|12|13))`\s+—\s+`(?<Repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)@(?<Sha>[a-f0-9]{40})`'))
        @($successors | ForEach-Object { $_.Groups['Id'].Value } | Sort-Object) |
            Should -Be @('W12', 'W13', 'W8', 'W9')
        foreach ($successor in $successors) {
            $id = $successor.Groups['Id'].Value
            ($successor.Groups['Repository'].Value, $successor.Groups['Sha'].Value) -join '@' |
                Should -BeExactly ('{0}@{1}' -f $expected[$id].Repository, $expected[$id].Sha) -Because "options greenfield $id successor"
        }
        # A known SHA must not be assigned to a second repo even if the right tuple also remains.
        $byPin = @{}
        foreach ($id in $ids) { $byPin[$expected[$id].Sha] = $expected[$id].Repository }
        foreach ($citation in [regex]::Matches(($script:RosterCatalogBody + "`n" + $script:SovereignBlueprint + "`n" + $script:SovereignOptions),
                '`(?<Repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)@(?<Sha>[a-f0-9]{40})`')) {
            $sha = $citation.Groups['Sha'].Value
            if ($byPin.ContainsKey($sha)) {
                $citation.Groups['Repository'].Value | Should -BeExactly $byPin[$sha] -Because "known SHA $sha cannot belong to another repository"
            }
        }

        $researchPath = Join-Path $SourceRoot '.copilot-tracking/research/2026-12-10/issue-375-sovereign-cloud-research.md'
        if (Test-Path -LiteralPath $researchPath -PathType Leaf) {
            $research = Get-Content -LiteralPath $researchPath -Raw
            $log = @(Get-MarkdownTableRows -Body (
                    Get-MarkdownSectionBody -Body $research -Heading 'Evidence Log — Official GitHub sources and exact refs'
                ) -HeaderCell 'ID and role')
            $matrix = @(Get-MarkdownTableRows -Body (
                    Get-MarkdownSectionBody -Body $research -Heading 'F2 — Separate the external-cast decision from the value of the reference (Q2)'
                ) -HeaderCell 'Candidate/form')
            $intro = Get-MarkdownSectionBody -Body $research -Heading 'Executive Summary'
            function Get-ResearchFormRow {
                param([Parameter(Mandatory)][string]$Name)
                $rows = @($matrix | Where-Object { $_[1].Contains($Name) })
                $rows | Should -HaveCount 1 -Because "research form '$Name' has one source disposition"
                return ,$rows[0]
            }
            $shared = Get-ResearchFormRow -Name 'Active ALZ / AVM / AI LZ / Azure Policy references'
            $researchPatterns = @{
                W2 = '(?s)\*\*R01\*\*.*?\*\*Rejected\*\*.*?\*\*R02\*\*.*?\*\*Rejected\*\*.*?\*\*R03\*\*.*?\*\*Rejected\*\*.*?\*\*R04\*\*.*?\*\*Rejected\*\*.*?No new external skill passed both the unmet-need and ready-to-admit thresholds'
                W3 = 'Policy Portfolio \(W3\).*?\*\*Reference only\*\*; preview material explicitly opt-in'
                W4 = '(?s)Quickstarts \(W4\).*?\*\*Historical reference only\*\*.*?\*\*R05\*\*.*?\*\*Rejected\*\* as an unattended/packaged execution candidate'
                W5 = 'SAIL code/templates \(W5\).*?\*\*Reference only\*\*, not drop-in IaC'
                W6 = '(?s)SCP versioned ARG and Bicep \(W6, W25\).*?Verified reference text; \*\*Partially verified\*\* possible future preview use.*?ARM REST \*\*PUT\*\* and Bicep deployment mutate environment.*?no external resource, preview or deployment was approved'
                W7 = '(?s)\*\*R06\*\*.*?\*\*Rejected/superseded\*\* for install or executable guidance.*?`archived: false`.*?H1 2026'
                W8 = '(?s)Active ALZ policy/architecture package.*?Active ALZ / AVM / AI LZ / Azure Policy references \(W8–W15\).*?\*\*Reference only\*\* for cast'
                W9 = '(?s)AVM discovery, standards and telemetry.*?Active ALZ / AVM / AI LZ / Azure Policy references \(W8–W15\).*?\*\*Reference only\*\* for cast'
                W12 = '(?s)Bicep SLZ overlay.*?Active ALZ / AVM / AI LZ / Azure Policy references \(W8–W15\).*?\*\*Reference only\*\* for cast'
                W13 = '(?s)Terraform AVM platform pattern.*?Active ALZ / AVM / AI LZ / Azure Policy references \(W8–W15\).*?\*\*Reference only\*\* for cast'
            }
            foreach ($id in $ids) {
                $rows = @($log | Where-Object { $_[1] -cmatch ('^\s*{0}\s+·' -f [regex]::Escape($id)) })
                $rows | Should -HaveCount 1 -Because "research evidence log must pin $id once"
                $pin = [regex]::Match($rows[0][2],
                    '^\s*\[(?<Repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)\]\(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\),\s*`(?:main|master)`\s+→\s+`(?<Sha>[a-f0-9]{40})`')
                $pin.Success | Should -BeTrue -Because "research $id must identify one repository and immutable commit"
                $evidence = switch ($id) {
                    W2 {
                        $forms = foreach ($form in @('R01', 'R02', 'R03', 'R04')) {
                            $row = Get-ResearchFormRow -Name ('**{0}**' -f $form)
                            $row[1..2] -join ' '
                        }
                        ($forms -join ' ') + ' ' + $intro
                    }
                    W3 { (Get-ResearchFormRow -Name 'Policy Portfolio (W3)')[1..2] -join ' ' }
                    W4 {
                        ((Get-ResearchFormRow -Name 'Quickstarts (W4)')[1..2] -join ' ') + ' ' +
                            ((Get-ResearchFormRow -Name '**R05**')[1..2] -join ' ')
                    }
                    W5 { (Get-ResearchFormRow -Name 'SAIL code/templates (W5)')[1..2] -join ' ' }
                    W6 { ((Get-ResearchFormRow -Name 'SCP versioned ARG and Bicep (W6, W25)')[1..3] -join ' ') + ' ' + $intro }
                    W7 { ((Get-ResearchFormRow -Name '**R06**')[1..2] -join ' ') + ' ' + $rows[0][3] }
                    default { $rows[0][1] + ' ' + ($shared[1..2] -join ' ') }
                }
                $status = if ($evidence -cmatch $researchPatterns[$id]) { $expected[$id].Disposition } else { '<unclassified research disposition>' }
                $actual.Research += [pscustomobject]@{
                    Id = $id; Repository = $pin.Groups['Repository'].Value; Sha = $pin.Groups['Sha'].Value; Disposition = $status
                }
            }
        }

        foreach ($source in @('Catalog', 'Blueprint', 'Options', 'Research')) {
            if ($source -eq 'Research' -and -not (Test-Path -LiteralPath $researchPath -PathType Leaf)) { continue }
            $required = if ($source -eq 'Blueprint') { @($ids | Where-Object { $_ -cne 'W2' }) } else { $ids }
            $wanted = @($required | ForEach-Object {
                    '{0}|{1}|{2}|{3}' -f $_, $expected[$_].Repository, $expected[$_].Sha, $expected[$_].Disposition
                }) -join "`n"
            $found = @($actual[$source] | Sort-Object Id | ForEach-Object {
                    '{0}|{1}|{2}|{3}' -f $_.Id, $_.Repository, $_.Sha, $_.Disposition
                }) -join "`n"
            $found | Should -BeExactly $wanted -Because "$source must agree on every exact RV-007 (ID, repository, SHA, disposition) tuple"
        }
    }

    It 'keeps RV-007 greenfield ALZ and AVM successors distinct from legacy, policy, SCP, and Sovereign AI references' {
        $greenfield = Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Canonical Greenfield Baseline (`Azure/Azure-Landing-Zones-Library` + `AVM`)'
        $legacy = Get-MarkdownSectionBody -Body $script:SovereignOptions -Heading 'Legacy & Non-Skill Reference Repositories (Brownfield Detection Only)'
        $pillar2 = Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Pillar 2: Sovereign Landing Zones (`platform/slz` vs. Legacy SLZ)'
        $pillar1 = Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Pillar 1: Jurisdiction, Cloud Environment & Data Residency (`L1`–`L3`)'
        $pillar6 = Get-MarkdownSectionBody -Body $script:SovereignBlueprint -Heading 'Pillar 6: Sovereign AI & Regulated Model Boundaries'
        $greenfield | Should -MatchExactly '(?s)1\. \*\*Canonical Architecture & Policy Library \(`W8` — `Azure/Azure-Landing-Zones-Library@948c9a88b2d3089a7f93c4cd096ce9236ed32098`\):\*\*.*?Library path: `platform/slz`'
        $greenfield | Should -MatchExactly '(?s)2\. \*\*Canonical AVM Standards & Bicep / Terraform Implementation References \(`W9` — `Azure/Azure-Verified-Modules@741327654fae0071b1c17c13137cf1d4a190c44d`, `W12` — `Azure/alz-bicep-accelerator@67bf96e74d75b149136ebf144d8f56b729954c0f`, and `W13` — `Azure/terraform-azurerm-avm-ptn-alz@f54efbeefa1cc7c8a4cb5cf28b44635c069a6b43`\):\*\*.*?Official AVM specifications.*?Bicep SLZ overlay.*?Terraform AVM platform pattern'
        $pillar2 | Should -MatchExactly '(?s)standalone legacy `Azure/sovereign-landing-zone` \(`W7` / `R06`, `778c5df2aee5e398e1e4a752befd06b8c5cc613d`.*?is superseded by \*\*Azure Landing Zones \(`platform/slz`\)\*\* in `Azure/Azure-Landing-Zones-Library` \(`W8`, `948c9a88b2d3089a7f93c4cd096ce9236ed32098`\) and \*\*Azure Verified Modules.*?`Azure/Azure-Verified-Modules` \(`W9`, `741327654fae0071b1c17c13137cf1d4a190c44d`.*?`Azure/alz-bicep-accelerator` \(`W12`, `67bf96e74d75b149136ebf144d8f56b729954c0f`.*?`Azure/terraform-azurerm-avm-ptn-alz` \(`W13`, `f54efbeefa1cc7c8a4cb5cf28b44635c069a6b43`\)'
        $legacy | Should -MatchExactly '(?s)\| `W3` — `Azure/cloud-for-sovereignty-policy-portfolio` \| `abe29a8dd2ddf3792d941248096cf611a10c1bd2` \| \*\*Reference-only \(policy/framework reference; preview entries opt-in\)\*\* \| Policy portfolio .*?NIS2 preview entries remain opt-in/deferred'
        $legacy | Should -MatchExactly '(?s)\| `Azure/cloud-for-sovereignty-quickstarts` \(`W4` / `R05`\) \| `c10532e7fd921858f5118858ca84fa8173dfae16` \| \*\*Not catalog-eligible \(`R05` non-skill repo, rejected\)\*\* \| Historical executable workload examples.*?rejected for unattended/packaged execution'
        $legacy | Should -MatchExactly '(?s)\| `W5` — `Azure/SAIL` \| `4f2886971b9e80eacf5afe3e5ace5bc5ca6bb522` \| \*\*Reference-only \(Sovereign AI architecture reference\)\*\* \| Sovereign AI reference .*?never treated as the ALZ library'
        $legacy | Should -MatchExactly '(?s)\| `W6` — `Azure/sovereign-control-panel-preview` \| `48ff76399302eecba9ea09a2d4419d7713595397` \| \*\*Reference-only \(SCP preview/reference posture\)\*\* \| Sovereign Control Panel .*?only read-only ARG query/API reference text is consulted while mutating .*?ARM `PUT` calls are not authorized'
        $legacy | Should -MatchExactly '(?s)\| `Azure/sovereign-landing-zone` \(`W7` / `R06`\) \| `778c5df2aee5e398e1e4a752befd06b8c5cc613d` \| \*\*Not catalog-eligible \(`R06` legacy/superseded non-skill repo\)\*\* \| .*?H1 2026 archival.*?`archived: false` \(dated conflict\).*?brownfield.*?never scaffold new greenfield deployments'
        $pillar1 | Should -MatchExactly '(?s)Sovereign Control Panel \(`SCP`, `W6` — `Azure/sovereign-control-panel-preview@48ff76399302eecba9ea09a2d4419d7713595397`\).*?which are not authorized and must never be copied or run while only read-only `arg-queries/`'
        $pillar6 | Should -MatchExactly '(?s)Treat `Azure/SAIL` \(`W5`, `4f2886971b9e80eacf5afe3e5ace5bc5ca6bb522`.*?\) strictly as a Sovereign AI architecture reference \(not the ALZ library\): never copy or run `infra/deploy\.ps1`'
    }

    It '<Locale> RV-007 guide binds policy, legacy, and greenfield supplier identities inside setup and troubleshooting' -ForEach @(
        @{ Locale = 'EN'; Body = 'EnglishDocs' }
        @{ Locale = 'FR'; Body = 'FrenchDocs' }
    ) {
        $guide = Get-Variable -Name $Body -ValueOnly -Scope Script
        $items = @(Get-SovereignGuideItems -Body $guide)
        $items | Should -HaveCount 6
        $items[1] | Should -Match 'sovereign-cloud-platform-options\.md'
        $section = [regex]::Match($guide, '(?s)<section data-release-change="20261211-sovereign-cloud-pack">(?<body>.*?)</section>')
        $section.Success | Should -BeTrue
        $stop = [regex]::Match($section.Groups['body'].Value,
            '(?s)<h4>(?:If setup stops|Si la configuration s.arrête)</h4>.*?<tbody>(?<rows>.*?)</tbody>')
        $stop.Success | Should -BeTrue
        $rows = @([regex]::Matches($stop.Groups['rows'].Value,
                '(?s)<tr><td>(?<symptom>.*?)</td><td>(?<remedy>.*?)</td></tr>') |
                Where-Object { $_.Groups['symptom'].Value -match '\bW7\b' -and
                    $_.Groups['symptom'].Value -match 'archived: false' })
        $rows | Should -HaveCount 1 -Because "$Locale must explain the W7 archive-versus-REST conflict in its own troubleshooting row"
        $plainText = {
            param([string]$Html)
            ([Net.WebUtility]::HtmlDecode(($Html -replace '<[^>]+>', ' ')) -replace '\s+', ' ').Trim()
        }
        $setup = & $plainText $items[1]
        $symptom = & $plainText $rows[0].Groups['symptom'].Value
        $remedy = & $plainText $rows[0].Groups['remedy'].Value

        # Compare ID-bound citations in the two relevant blocks, not unrelated tokens
        # elsewhere in the guide. W5/W6 are included to reject successor misassignment.
        $approved = [ordered]@{
            W3 = 'Azure/cloud-for-sovereignty-policy-portfolio@abe29a8dd2ddf3792d941248096cf611a10c1bd2'
            W5 = 'Azure/SAIL@4f2886971b9e80eacf5afe3e5ace5bc5ca6bb522'
            W6 = 'Azure/sovereign-control-panel-preview@48ff76399302eecba9ea09a2d4419d7713595397'
            W7 = 'Azure/sovereign-landing-zone@778c5df2aee5e398e1e4a752befd06b8c5cc613d'
            W8 = 'Azure/Azure-Landing-Zones-Library@948c9a88b2d3089a7f93c4cd096ce9236ed32098'
            W9 = 'Azure/Azure-Verified-Modules@741327654fae0071b1c17c13137cf1d4a190c44d'
            W12 = 'Azure/alz-bicep-accelerator@67bf96e74d75b149136ebf144d8f56b729954c0f'
            W13 = 'Azure/terraform-azurerm-avm-ptn-alz@f54efbeefa1cc7c8a4cb5cf28b44635c069a6b43'
        }
        $ownerBySha = @{}
        foreach ($id in $approved.Keys) { $ownerBySha[($approved[$id] -split '@')[-1]] = $id }
        foreach ($block in @(
                @{ Name = 'setup'; Text = $setup; Required = @('W3', 'W7', 'W8', 'W9', 'W12', 'W13') }
                @{ Name = 'troubleshooting'; Text = "$symptom $remedy"; Required = @('W3', 'W7', 'W8', 'W9', 'W12', 'W13') }
            )) {
            $found = @{}
            foreach ($citation in [regex]::Matches($block.Text,
                    '(?<Repository>Azure/[A-Za-z0-9._-]+)@(?<Sha>[a-f0-9]{40})(?![a-f0-9])')) {
                $ids = @([regex]::Matches($block.Text.Substring(0, $citation.Index), '\bW[0-9]+\b'))
                $ids | Should -Not -BeNullOrEmpty -Because "$Locale $($block.Name) must label pinned references"
                $id = $ids[-1].Value
                $repoPin = '{0}@{1}' -f $citation.Groups['Repository'].Value, $citation.Groups['Sha'].Value
                if ($approved.Contains($id)) {
                    $repoPin | Should -BeExactly $approved[$id] -Because "$Locale $($block.Name) $id cannot assign a supplier pin to another repository"
                    $found[$id] = $true
                }
                elseif ($ownerBySha.ContainsKey($citation.Groups['Sha'].Value)) {
                    $id | Should -BeExactly $ownerBySha[$citation.Groups['Sha'].Value] `
                        -Because "$Locale $($block.Name) cannot attribute a reviewed supplier pin to $id"
                }
            }
            foreach ($id in $block.Required) {
                $found.ContainsKey($id) | Should -BeTrue -Because "$Locale $($block.Name) must bind $id to its exact repository and SHA"
            }
        }

        $policy = '\bW3\b\s+Azure/cloud-for-sovereignty-policy-portfolio\s+\(' + [regex]::Escape($approved.W3) + '\)'
        $legacy = '\bW7\b\s+Azure/sovereign-landing-zone\s+\(' + [regex]::Escape($approved.W7) + '\)'
        $setup | Should -MatchExactly $legacy -Because "$Locale must not present the W3 policy portfolio as legacy SLZ"
        $setup | Should -MatchExactly $policy -Because "$Locale must display the same W3 repository as its pin"
        $symptom | Should -Match '(?s)2025\s*/\s*H1 2026.*\bW7\b\s+Azure/sovereign-landing-zone.*\bREST\b.*archived: false'
        $remedy | Should -Match ([regex]::Escape("W7 ($($approved.W7))"))
        $remedy | Should -Match ('\bW3\b.{0,65}Azure/cloud-for-sovereignty-policy-portfolio\s+\(' +
            [regex]::Escape($approved.W3) + '\)')
        $remedy | Should -Match 'W8\s+platform/slz.*platform/alz.*AVM W9/W12/W13\s+avm/ptn/alz/'
        $roleText = $setup -replace 'Azure/[A-Za-z0-9._-]+(?:@[a-f0-9]{40})?', ''
        foreach ($role in @(@('W9', 'AVM'), @('W12', 'Bicep'), @('W13', 'Terraform'))) {
            $id, $label = $role
            $roleText | Should -Match ("(?i)(?:\b$label\b.{0,55}\b$id\b|\b$id\b.{0,65}\b$label\b)") `
                -Because "$Locale must identify $id as an $label implementation reference, not W3/W5/W6"
        }
        $setupPatterns = if ($Locale -eq 'EN') {
            @(
                'greenfield Sovereign Landing Zone designs on ALZ Library W8.*platform/slz.*platform/alz'
                'standalone legacy/superseded W7.*strictly as a brownfield SLZ migration input'
                "$policy only as a reference-only policy/framework portfolio with opt-in preview entries.{0,30}not the legacy SLZ runtime/brownfield repository or canonical greenfield base"
            )
        }
        else {
            @(
                'conceptions Sovereign Landing Zone greenfield sur la bibliothèque ALZ W8.*platform/slz.*platform/alz'
                'dépôt autonome historique/remplacé W7.*strictement comme une entrée de migration SLZ brownfield'
                "$policy uniquement comme portefeuille de référence de politiques et de cadres avec entrées en préversion à activation explicite.{0,30}et non comme le runtime/dépôt SLZ brownfield historique ni comme socle greenfield canonique"
            )
        }
        foreach ($pattern in $setupPatterns) { $setup | Should -Match $pattern -Because "$Locale setup must keep each supplier's role" }
        $remedyPattern = if ($Locale -eq 'EN') {
            'W7 .*strictly as a legacy/superseded brownfield SLZ migration input.*W3 policy portfolio .*reference-only policy/framework portfolio for mappings only.*preview mappings opt-in.*not the archived SLZ repo or canonical greenfield base.*greenfield designs on ALZ Library W8'
        }
        else {
            'W7 .*strictement comme une entrée de migration SLZ brownfield historique/remplacée.*W3 .*portefeuille de référence de politiques et de cadres pour les correspondances.*préversion à activation explicite.*ni le dépôt SLZ archivé ni un socle greenfield canonique.*conceptions greenfield sur la bibliothèque ALZ W8'
        }
        $remedy | Should -Match $remedyPattern -Because "$Locale must not treat policy W3 as the brownfield W7 repository"
    }

    It 'names all eight changed charters in the unreleased sovereign source fragment' {
        $fragment = Get-Content -LiteralPath (Join-Path $SourceRoot '.changes/unreleased/20261211-sovereign-cloud-pack.md') -Raw
        $fragment | Should -Match '(?s)\A---\r?\nbump: patch\r?\ntype: Added\r?\n---'
        $fragment | Should -Match 'pack=sovereign-cloud'
        $fragment | Should -Not -Match 'offline QA evidence pending'
        $fragment | Should -Match 'eight (?:changed |specialist )?charters'
    }
}
