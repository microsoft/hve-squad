#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

param([string]$SourceRoot, [string]$PackageRoot)

Describe 'Copilot App hook scope and first-write connection setup (#407, #408)' {
        BeforeAll {
            $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).ProviderPath
            if ($SourceRoot) {
                $script:SkillRoot = Join-Path $SourceRoot 'squad-src/.github/skills/squad'
            }
            elseif ($PackageRoot) {
                Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
                $script:SkillRoot = (Get-SquadPackageModel -PackageRoot $PackageRoot).SquadSkillRoot
            }
            else {
                $script:SkillRoot = Join-Path $script:RepoRoot 'squad-src/.github/skills/squad'
            }
            $script:ScriptsRoot = Join-Path $script:SkillRoot 'scripts'
            $script:AgentSourceRoot = if ($PackageRoot) { Join-Path $PackageRoot '.github/agents' }
            else { Join-Path $(if ($SourceRoot) { $SourceRoot } else { $script:RepoRoot }) 'squad-src/.github/agents' }
            $hookRoot = Join-Path $script:RepoRoot 'scripts/plugin-hooks'
            Import-Module (Join-Path $script:ScriptsRoot 'SquadConnectionBinding.psm1') -Force
            Import-Module (Join-Path $script:ScriptsRoot 'SquadProviderAdapter.psm1') -Force
            Import-Module (Join-Path $script:ScriptsRoot 'SquadCoordinator.psm1') -Force
            function New-ConnectionTestRepo {
                $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                $squad = Join-Path $repo '.copilot-tracking/squad'
                [void][IO.Directory]::CreateDirectory($squad)
                return [pscustomobject]@{ RepoRoot = $repo; SquadRoot = $squad }
            }
            function New-InitializedConnectionTestRepo {
                param([string[]]$Roles = @('researcher', 'lead', 'developer', 'tester', 'backlog-executor', 'deployer', 'scribe'))
                $fx = New-ConnectionTestRepo
                [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot '.github/agents'))
                Copy-Item -LiteralPath $script:AgentSourceRoot -Destination (Join-Path $fx.RepoRoot '.github') -Recurse -Force
                $choicesPath = Join-Path $fx.RepoRoot 'choices.json'
                $payloadPath = Join-Path $fx.RepoRoot 'init-payload.json'
                [ordered]@{
                    confirmed = $true; squadRoot = '.copilot-tracking/squad'; runId = 'connection-regression'
                    profile = 'custom'; roles = $Roles; modelRouting = 'off'; naming = 'aliases'
                    notify = @{ approvalChannel = 'in-chat'; enabled = $false }; sessionModel = 'claude-sonnet-5.5'
                } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $choicesPath -Encoding utf8NoBOM
                $prepared = & pwsh -NoProfile -File (Join-Path $script:ScriptsRoot 'Get-SquadInitContext.ps1') `
                    -RepoRoot $fx.RepoRoot -ChoicesPath $choicesPath -PayloadPath $payloadPath 2>&1 | Out-String
                $LASTEXITCODE | Should -Be 0 -Because $prepared
                $initialized = & pwsh -NoProfile -File (Join-Path $script:ScriptsRoot 'Initialize-Squad.ps1') `
                    -RepoRoot $fx.RepoRoot -PayloadPath $payloadPath -Direct 2>&1 | Out-String
                $LASTEXITCODE | Should -Be 0 -Because $initialized
                $fx
            }
            # Hosts run the bash command on macOS and Linux and the powershell command on Windows,
            # so the Bash/Node evaluator cases run where a host would use them.
            $script:BashHooks = (-not $IsWindows) -and [bool](Get-Command bash -ErrorAction SilentlyContinue)
            $script:DispatchHookPs1 = Join-Path $hookRoot 'dispatch-guards.ps1'
            $script:DispatchHookSh = Join-Path $hookRoot 'dispatch-guards.sh'
            $script:ImpactHookPs1 = Join-Path $hookRoot 'impactful-action-gate.ps1'
            $script:ImpactHookSh = Join-Path $hookRoot 'impactful-action-gate.sh'
            $script:AutonomousHookPs1 = Join-Path $hookRoot 'autonomous-escalation-check.ps1'
            $script:AutonomousHookSh = Join-Path $hookRoot 'autonomous-escalation-check.sh'

            function Get-HookProviderCases {
                @(
                    [pscustomobject]@{
                        Provider = 'azure-devops'; ToolName = 'azure-devops-wit_work_item_write'
                        ToolArgs = [ordered]@{ organization = 'contoso'; project = 'Platform' }
                    }
                    [pscustomobject]@{
                        Provider = 'github'; ToolName = 'github-mcp-server-create_issue'
                        ToolArgs = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' }
                    }
                    [pscustomobject]@{
                        Provider = 'jira'; ToolName = 'jira-issue-create'
                        ToolArgs = [ordered]@{ site = 'contoso.atlassian.net'; projectKey = 'PLAT' }
                    }
                    [pscustomobject]@{
                        Provider = 'azure'; ToolName = 'azure-deployment-create'
                        ToolArgs = [ordered]@{ tenantId = 'tenant-a'; subscriptionId = 'sub-a'; resourceGroup = 'rg-a' }
                    }
                    [pscustomobject]@{
                        Provider = 'webhook'; ToolName = 'webhook-send'
                        ToolArgs = [ordered]@{ endpointHost = 'hooks.contoso.example'; channelId = 'ops'; purpose = 'notify' }
                    }
                    [pscustomobject]@{
                        Provider = 'custom-connector'; ToolName = 'custom-connector-update'
                        ToolArgs = [ordered]@{ provider = 'custom-connector'; connectorId = 'external-agent'; endpointNamespace = 'drop:external'; targetId = 'external/default' }
                    }
                    [pscustomobject]@{
                        Provider = 'generic-mcp'; ToolName = 'github-copilot-connector-workiqmcp-update'
                        ToolArgs = [ordered]@{ serverName = 'workiq'; endpointNamespace = 'm365'; targetScope = 'tenant/default' }
                    }
                    [pscustomobject]@{
                        Provider = 'reference-mock'; ToolName = 'reference-mock-record_create'
                        ToolArgs = [ordered]@{ provider = 'reference-mock'; namespace = 'unit-test'; targetId = 'alpha' }
                    }
                )
            }

            function Invoke-HookPowerShell {
                param([string]$Path, [Collections.IDictionary]$Payload)
                ($Payload | ConvertTo-Json -Depth 16 -Compress | & pwsh -NoProfile -File $Path) -join "`n" | ConvertFrom-Json
            }

            function Invoke-HookBash {
                param([string]$Path, [Collections.IDictionary]$Payload)
                $oldNoPwsh = $env:HVE_SQUAD_HOOK_NO_PWSH
                try {
                    $env:HVE_SQUAD_HOOK_NO_PWSH = '1'
                    ($Payload | ConvertTo-Json -Depth 16 -Compress | & bash $Path) -join "`n" | ConvertFrom-Json
                }
                finally {
                    if ($null -eq $oldNoPwsh) { Remove-Item Env:\HVE_SQUAD_HOOK_NO_PWSH -ErrorAction SilentlyContinue }
                    else { $env:HVE_SQUAD_HOOK_NO_PWSH = $oldNoPwsh }
                }
            }

            function Invoke-HookRawOutput {
                param([string]$Path, [Collections.IDictionary]$Payload, [switch]$Bash)
                $json = $Payload | ConvertTo-Json -Depth 16 -Compress
                if (-not $Bash) {
                    $output = ($json | & pwsh -NoProfile -File $Path) -join "`n"
                    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ([string]$output).Trim() }
                }
                $oldNoPwsh = $env:HVE_SQUAD_HOOK_NO_PWSH
                try {
                    $env:HVE_SQUAD_HOOK_NO_PWSH = '1'
                    $output = ($json | & bash $Path) -join "`n"
                    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ([string]$output).Trim() }
                }
                finally {
                    if ($null -eq $oldNoPwsh) { Remove-Item Env:\HVE_SQUAD_HOOK_NO_PWSH -ErrorAction SilentlyContinue }
                    else { $env:HVE_SQUAD_HOOK_NO_PWSH = $oldNoPwsh }
                }
            }

            # "No decision" is exit 0 with stdout '{}': the host keeps its own permission flow.
            function Assert-HookNoDecision {
                param(
                    [string]$PowerShellPath,
                    [string]$BashPath,
                    [Collections.IDictionary]$Payload,
                    [string]$Because
                )
                $psResult = Invoke-HookRawOutput -Path $PowerShellPath -Payload $Payload
                $psResult.ExitCode | Should -Be 0 -Because "$Because (PowerShell evaluator)"
                $psResult.Output | Should -BeExactly '{}' -Because "$Because (PowerShell evaluator)"
                if ($script:BashHooks) {
                    $shResult = Invoke-HookRawOutput -Path $BashPath -Payload $Payload -Bash
                    $shResult.ExitCode | Should -Be 0 -Because "$Because (Node evaluator)"
                    $shResult.Output | Should -BeExactly '{}' -Because "$Because (Node evaluator)"
                }
            }
        }

        It 'leaves standalone Copilot App provider calls outside Squad after initialization' {
            $fx = New-InitializedConnectionTestRepo
            foreach ($case in @(Get-HookProviderCases)) {
                $payload = [ordered]@{
                    cwd      = $fx.RepoRoot
                    toolName = $case.ToolName
                    toolArgs = $case.ToolArgs
                }
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload $payload -Because "$($case.Provider) standalone call keeps host permissions"
            }
            $aliasDocument = [ordered]@{
                schemaVersion = '1.0'; scope = 'squad'
                bindings = @([ordered]@{
                    bindingId = 'salesforce-main'
                    provider = 'generic-mcp'
                    serverId = 'salesforce'
                    target = [ordered]@{ serverName = 'salesforce'; endpointNamespace = 'crm'; targetScope = 'tenant/default' }
                    authRef = 'env:SALESFORCE_TOKEN'
                    allowedRoles = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode = 'strict'
                })
            }
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                -ConnectionsObject $aliasDocument -ExpectedScope 'squad' -Force | Out-Null
            $aliasCall = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolName = 'salesforce_update_record'
                toolArgs = [ordered]@{ serverName = 'salesforce'; endpointNamespace = 'crm'; targetScope = 'tenant/default' }
            }
            Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $aliasCall | ConvertTo-Json -Compress |
                Should -BeExactly '{}'
            if ($script:BashHooks) {
                Invoke-HookBash -Path $script:DispatchHookSh -Payload $aliasCall | ConvertTo-Json -Compress |
                    Should -BeExactly '{}'
            }
            $aliasDocument.bindings += [ordered]@{
                bindingId = 'salesforce-custom'
                provider = 'custom-connector'
                serverId = 'salesforce-custom'
                target = [ordered]@{ connectorId = 'salesforce'; endpointNamespace = 'crm'; targetId = 'tenant/default' }
                authRef = 'env:SALESFORCE_CONNECTOR_TOKEN'
                allowedRoles = @('*')
                allowedOperations = @('read', 'write')
                isolationMode = 'strict'
            }
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                -ConnectionsObject $aliasDocument -ExpectedScope 'squad' -Force | Out-Null
            $ambiguousAlias = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $aliasCall
            $ambiguousAlias.permissionDecision | Should -Be 'deny'
            $ambiguousAlias.permissionDecisionReason | Should -Match 'connection-binding-ambiguous'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $aliasCall).permissionDecisionReason |
                    Should -Match 'connection-binding-ambiguous'
            }
        }

        It 'stops first Squad-managed writes with provider-neutral setup guidance and blocks unattended runs' {
            $fx = New-ConnectionTestRepo
            foreach ($case in @(Get-HookProviderCases)) {
                $payload = [ordered]@{
                    cwd          = $fx.RepoRoot
                    squadManaged = $true
                    toolName     = $case.ToolName
                    toolArgs     = $case.ToolArgs
                }
                # Deny, not ask: approving a prompt would run the write without a binding or isolation.
                $psResult = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $payload
                $psResult.permissionDecision | Should -Be 'deny'
                $psResult.permissionDecisionReason | Should -Match 'Squad Connection Setup'
                $psResult.permissionDecisionReason | Should -Match "provider '$($case.Provider)'"
                $psResult.permissionDecisionReason | Should -Match 'Do not retry'
                $psResult.permissionDecisionReason | Should -Match 'offer Squad Connection Setup now'

                $unattended = [ordered]@{}
                foreach ($key in $payload.Keys) { $unattended[$key] = $payload[$key] }
                $unattended['unattended'] = $true
                $unattendedResult = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $unattended
                $unattendedResult.permissionDecision | Should -Be 'deny'
                $unattendedResult.permissionDecisionReason | Should -Match 'host is unattended'

                if ($script:BashHooks) {
                    $shResult = Invoke-HookBash -Path $script:DispatchHookSh -Payload $payload
                    $shResult.permissionDecision | Should -Be 'deny'
                    $shResult.permissionDecisionReason | Should -Match 'offer Squad Connection Setup now'
                    (Invoke-HookBash -Path $script:DispatchHookSh -Payload $unattended).permissionDecisionReason |
                        Should -Match 'host is unattended'
                }
            }
        }

        It 'classifies action-shaped provider tools as writes' {
            $fx = New-ConnectionTestRepo
            $calls = @(
                @{ Tool = 'github-mcp-server-push_files'; Provider = 'github'; Args = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' } }
                @{ Tool = 'github-mcp-server-actions_run_trigger'; Provider = 'github'; Args = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad'; workflow_id = 'ci.yml' } }
                @{ Tool = 'github-mcp-server-reply_to_review_thread'; Provider = 'github'; Args = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' } }
                @{ Tool = 'github-mcp-server-delete_file'; Provider = 'github'; Args = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad'; path = 'x'; purpose = 'notify' } }
                @{ Tool = 'update_issue_comment'; Provider = 'github'; Args = [ordered]@{ comment_id = 1; body = 'updated' } }
                @{ Tool = 'create_repository'; Provider = 'github'; Args = [ordered]@{ organization = 'microsoft'; name = 'hve-squad' } }
                @{ Tool = 'create_issue'; Provider = 'github'; Args = [ordered]@{ provider = 'gdrive'; owner = 'microsoft'; repo = 'hve-squad' } }
                @{ Tool = 'github-mcp-server-pull_request_review_write'; Provider = 'github'; Args = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad'; event = 'APPROVE' } }
                @{ Tool = 'github-copilot-connector-workiqmcp-do_action'; Provider = 'generic-mcp'; Args = [ordered]@{ serverName = 'workiq' } }
            )
            foreach ($call in $calls) {
                $payload = [ordered]@{
                    cwd = $fx.RepoRoot
                    squadManaged = $true
                    toolName = $call.Tool
                    toolArgs = $call.Args
                }
                $psResult = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $payload
                $psResult.permissionDecision | Should -Be 'deny'
                $psResult.permissionDecisionReason | Should -Match 'Squad Connection Setup'
                $psResult.permissionDecisionReason | Should -Match "provider '$($call.Provider)'"
                if ($script:BashHooks) {
                    $shResult = Invoke-HookBash -Path $script:DispatchHookSh -Payload $payload
                    $shResult.permissionDecision | Should -Be 'deny'
                    $shResult.permissionDecisionReason | Should -Match 'Squad Connection Setup'
                }
                if ($call.Tool -eq 'github-mcp-server-pull_request_review_write') {
                    $psResult.permissionDecisionReason | Should -Match 'allowedOperations=\[approve\]'
                }
                if ($call.Tool -eq 'github-mcp-server-delete_file') {
                    $psResult.permissionDecisionReason | Should -Match 'allowedOperations=\[write\]'
                }
            }
            $unsupportedProvider = [ordered]@{
                cwd = $fx.RepoRoot; squadManaged = $true
                toolName = 'add_to_library'
                toolArgs = [ordered]@{ provider = 'gdrive'; itemId = 'fixture' }
            }
            Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                -Payload $unsupportedProvider -Because 'a Squad-managed tool with no supported provider has no connection check to apply'
            $relabelledProvider = [ordered]@{
                cwd = $fx.RepoRoot; squadManaged = $true
                toolName = 'create_issue'
                toolArgs = [ordered]@{ provider = 'azure'; owner = 'microsoft'; repo = 'hve-squad' }
            }
            $mismatch = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $relabelledProvider
            $mismatch.permissionDecision | Should -Be 'deny'
            $mismatch.permissionDecisionReason | Should -Match 'connection-provider-mismatch'
            $missingArguments = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolName = 'webhook-send'
                toolArgs = $null
            }
            (Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $missingArguments).permissionDecision |
                Should -Be 'deny'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $relabelledProvider).permissionDecisionReason |
                    Should -Match 'connection-provider-mismatch'
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $missingArguments).permissionDecisionReason |
                    Should -Match 'Squad Connection Setup'
            }
            if ($script:BashHooks) {
                $batch = [ordered]@{
                    cwd = $fx.RepoRoot
                    squadManaged = $true
                    toolCalls = @(
                        [ordered]@{ name = 'read_file'; args = [ordered]@{ path = 'README.md' } }
                        [ordered]@{ name = 'create_issue'; args = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' } }
                    )
                }
                $batchResult = Invoke-HookBash -Path $script:DispatchHookSh -Payload $batch
                $batchResult.permissionDecision | Should -Be 'deny'
                $batchResult.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            }
            $powershellBatch = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolCalls = @(
                    [ordered]@{ name = 'read_file'; arguments = [ordered]@{ path = 'README.md' } }
                    [ordered]@{ name = 'update_issue_comment'; arguments = [ordered]@{ comment_id = 1; body = 'updated' } }
                )
            }
            $powershellBatchResult = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $powershellBatch
            $powershellBatchResult.permissionDecision | Should -Be 'deny'
            $powershellBatchResult.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            $priorityBatch = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolCalls = @(
                    [ordered]@{ name = 'create_issue'; arguments = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' } }
                    [ordered]@{ name = 'github-mcp-server-get_issue'; arguments = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' } }
                )
            }
            (Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $priorityBatch).permissionDecision |
                Should -Be 'deny'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $priorityBatch).permissionDecision |
                    Should -Be 'deny'
            }
            $malformedBatch = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolCalls = @([ordered]@{ arguments = [ordered]@{} })
            }
            (Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $malformedBatch).permissionDecision |
                Should -Be 'deny'
            [ordered]@{
                schemaVersion = '1.0'; scope = 'squad'
                bindings = @([ordered]@{
                    bindingId = 'invalid-policy'; provider = 'github'; serverId = 'github'
                    target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef = 'env:GH_TOKEN'; allowedRoles = @('lead'); allowedOperations = @()
                    isolationMode = 'none'
                })
            } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (
                Join-Path $fx.SquadRoot 'connections.json'
            ) -Encoding utf8NoBOM
            $invalidPolicy = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolName = 'create_issue'
                toolArgs = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad' }
            }
            $invalidPolicyResult = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $invalidPolicy
            $invalidPolicyResult.permissionDecision | Should -Be 'deny'
            $invalidPolicyResult.permissionDecisionReason | Should -Match 'connection-binding-invalid-schema'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $invalidPolicy).permissionDecisionReason |
                    Should -Match 'connection-binding-invalid-schema'
            }
        }

        It 'reuses valid bindings for every supported provider and reports host isolation separately' {
            $fx = New-ConnectionTestRepo
            $targets = [ordered]@{
                'azure-devops' = [ordered]@{ organization = 'contoso'; project = 'Platform' }
                'github' = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                'jira' = [ordered]@{ site = 'contoso.atlassian.net'; projectKey = 'PLAT' }
                'azure' = [ordered]@{ tenantId = 'tenant-a'; subscriptionId = 'sub-a'; resourceGroup = 'rg-a' }
                'webhook' = [ordered]@{ endpointHost = 'hooks.contoso.example'; channelId = 'ops'; purpose = 'notify' }
                'custom-connector' = [ordered]@{ connectorId = 'external-agent'; endpointNamespace = 'drop:external'; targetId = 'external/default' }
                'generic-mcp' = [ordered]@{ serverName = 'workiq'; endpointNamespace = 'm365'; targetScope = 'tenant/default' }
                'reference-mock' = [ordered]@{ namespace = 'unit-test'; targetId = 'alpha' }
            }
            foreach ($case in @(Get-HookProviderCases)) {
                $bindingId = "bound-$($case.Provider)"
                $document = [ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    bindings = @([ordered]@{
                        bindingId = $bindingId
                        provider = $case.Provider
                        serverId = "server-$bindingId"
                        target = $targets[$case.Provider]
                        authRef = "env:$($case.Provider.ToUpperInvariant().Replace('-', '_'))_TOKEN"
                        allowedRoles = @('*')
                        allowedConnectors = @('*')
                        allowedOperations = @('read', 'write', 'approve', 'notify', 'diagnose')
                        isolationMode = 'strict'
                    })
                }
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                    -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                    -ConnectionsObject $document -ExpectedScope 'squad' -Force | Out-Null
                $payload = [ordered]@{
                    cwd                       = $fx.RepoRoot
                    squadManaged              = $true
                    hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    toolName                  = $case.ToolName
                    toolArgs                  = $case.ToolArgs
                }
                Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $payload | ConvertTo-Json -Compress |
                    Should -BeExactly '{}' -Because "$($case.Provider) valid binding"
                if ($script:BashHooks) {
                    Invoke-HookBash -Path $script:DispatchHookSh -Payload $payload | ConvertTo-Json -Compress |
                        Should -BeExactly '{}' -Because "$($case.Provider) valid binding in Bash fallback"
                }
                if ($case.Provider -eq 'github') {
                    $repositoryCreate = [ordered]@{
                        cwd = $fx.RepoRoot
                        squadManaged = $true
                        hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                        toolName = 'create_repository'
                        toolArgs = [ordered]@{ organization = 'microsoft'; name = 'hve-squad' }
                    }
                    Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $repositoryCreate | ConvertTo-Json -Compress |
                        Should -BeExactly '{}'
                    if ($script:BashHooks) {
                        Invoke-HookBash -Path $script:DispatchHookSh -Payload $repositoryCreate | ConvertTo-Json -Compress |
                            Should -BeExactly '{}'
                    }
                    $missingTarget = [ordered]@{
                        cwd = $fx.RepoRoot
                        squadManaged = $true
                        hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                        toolName = 'update_issue_comment'
                        toolArgs = [ordered]@{ comment_id = 1; body = 'updated' }
                    }
                    $targetBlocked = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $missingTarget
                    $targetBlocked.permissionDecision | Should -Be 'deny'
                    $targetBlocked.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
                    $noodleTarget = [ordered]@{
                        cwd = $fx.RepoRoot
                        squadManaged = $true
                        hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                        toolName = 'github-mcp-server-noodle_create_doc'
                        toolArgs = [ordered]@{ owner = 'microsoft'; owner_type = 'organization'; workstream_number = 1; title = 'Doc' }
                    }
                    (Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $noodleTarget).permissionDecisionReason |
                        Should -Match 'connection-target-verification-failed'
                    if ($script:BashHooks) {
                        (Invoke-HookBash -Path $script:DispatchHookSh -Payload $missingTarget).permissionDecisionReason |
                            Should -Match 'connection-target-verification-failed'
                        (Invoke-HookBash -Path $script:DispatchHookSh -Payload $noodleTarget).permissionDecisionReason |
                            Should -Match 'connection-target-verification-failed'
                    }
                }

                $unisolated = [ordered]@{}
                foreach ($key in $payload.Keys) {
                    if ($key -ne 'hostIsolationCapabilities') { $unisolated[$key] = $payload[$key] }
                }
                $blocked = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $unisolated
                $blocked.permissionDecision | Should -Be 'deny'
                $blocked.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'
                $blocked.permissionDecisionReason | Should -Not -Match 'Squad Connection Setup'
                if ($case.Provider -eq 'github') {
                    $document.bindings[0]['allowedRoles'] = @('backlog-executor')
                    Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                        -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                        -ConnectionsObject $document -ExpectedScope 'squad' -Force | Out-Null
                    $wrongRole = [ordered]@{
                        cwd = $fx.RepoRoot
                        agent_type = 'hve-squad:squad-lead'
                        hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                        toolName = $case.ToolName
                        toolArgs = $case.ToolArgs
                    }
                    $roleBlocked = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $wrongRole
                    $roleBlocked.permissionDecision | Should -Be 'deny'
                    $roleBlocked.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-role'
                    if ($script:BashHooks) {
                        (Invoke-HookBash -Path $script:DispatchHookSh -Payload $wrongRole).permissionDecisionReason |
                            Should -Match 'connection-binding-unauthorized-role'
                    }
                }
            }
        }

        It 'scopes task dispatch and autonomous escalation away from standalone subagents' {
            $fx = New-InitializedConnectionTestRepo
            $standaloneTask = [ordered]@{
                cwd      = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'general-purpose'
                    prompt = 'Create and publish the implementation with Verdict: Stop.'
                }
            }
            Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                -Payload $standaloneTask -Because 'a standalone subagent dispatch is not Squad-managed'
            $unnamedTask = [ordered]@{
                cwd      = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{ prompt = 'List the repository files.' }
            }
            Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                -Payload $unnamedTask -Because 'a standalone task without an agent identity is not Squad-managed'
            $managedUnnamedTask = [ordered]@{}
            foreach ($key in $unnamedTask.Keys) { $managedUnnamedTask[$key] = $unnamedTask[$key] }
            $managedUnnamedTask['squadManaged'] = $true
            (Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $managedUnnamedTask).permissionDecisionReason |
                Should -Match 'missing agent_type'
            $localCreateTask = [ordered]@{
                cwd      = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'hve-squad:squad-lead'
                    prompt = 'Create the implementation plan from the local research.'
                }
            }
            Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $localCreateTask | ConvertTo-Json -Compress |
                Should -BeExactly '{}'
            $trackerTask = [ordered]@{
                cwd      = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'hve-squad:squad-lead'
                    prompt = 'Create and sync GitHub issues.'
                }
            }
            (Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $trackerTask).permissionDecisionReason |
                Should -Match 'Tracker-Write Gate'
            $managedTask = [ordered]@{
                cwd      = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'hve-squad:squad-deployer'
                    prompt = 'Deploy the application.'
                }
            }
            $managedSetup = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $managedTask
            $managedSetup.permissionDecision | Should -Be 'deny'
            $managedSetup.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            $downgradedTask = [ordered]@{}
            foreach ($key in $managedTask.Keys) { $downgradedTask[$key] = $managedTask[$key] }
            $downgradedTask['toolArgs'] = [ordered]@{
                agent_type = 'hve-squad:squad-deployer'
                prompt = 'Deploy the application.'
                operation = 'read'
            }
            $downgradedSetup = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $downgradedTask
            $downgradedSetup.permissionDecision | Should -Be 'deny'
            $downgradedSetup.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            $backlogSync = [ordered]@{
                cwd      = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'hve-squad:squad-backlog-executor'
                    prompt = 'Sync the Azure DevOps backlog.'
                }
            }
            $backlogSetup = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $backlogSync
            $backlogSetup.permissionDecision | Should -Be 'deny'
            $backlogSetup.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $downgradedTask).permissionDecisionReason |
                    Should -Match 'Squad Connection Setup'
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $trackerTask).permissionDecisionReason |
                    Should -Match 'Tracker-Write Gate'
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $backlogSync).permissionDecisionReason |
                    Should -Match 'Squad Connection Setup'
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $managedUnnamedTask).permissionDecisionReason |
                    Should -Match 'missing agent_type'
            }
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                -ConnectionsObject ([ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    bindings = @([ordered]@{
                        bindingId = 'github-read'; provider = 'github'; serverId = 'github-read'
                        target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                        authRef = 'env:GH_READ_TOKEN'; allowedRoles = @('*'); allowedOperations = @('read')
                        isolationMode = 'strict'
                    })
                }) -ExpectedScope 'squad' -Force | Out-Null
            $backlogWrite = [ordered]@{
                cwd = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'hve-squad:squad-backlog-executor'
                    prompt = 'Create and sync GitHub issues binding=github-read.'
                    connectionBindingId = 'github-read'
                    provider = 'github'
                    purpose = 'notify'
                    operation = 'read'
                }
            }
            $operationBlocked = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $backlogWrite
            $operationBlocked.permissionDecision | Should -Be 'deny'
            $operationBlocked.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-operation'
            $conflictingTask = [ordered]@{
                cwd = $fx.RepoRoot
                toolName = 'task'
                toolArgs = [ordered]@{
                    agent_type = 'hve-squad:squad-backlog-executor'
                    prompt = 'Delete all GitHub issues.'
                    provider = 'azure'
                    role = 'deployer'
                    connectionBindingId = 'github-read'
                }
            }
            $taskConflict = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $conflictingTask
            $taskConflict.permissionDecision | Should -Be 'deny'
            $taskConflict.permissionDecisionReason | Should -Match 'connection-(?:provider-mismatch|binding-unauthorized-role)'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $backlogWrite).permissionDecisionReason |
                    Should -Match 'connection-binding-unauthorized-operation'
                (Invoke-HookBash -Path $script:DispatchHookSh -Payload $conflictingTask).permissionDecision |
                    Should -Be 'deny'
            }
            Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'connections.json') `
                -Value '{not-json' -Encoding utf8NoBOM
            $localTool = [ordered]@{
                cwd          = $fx.RepoRoot
                squadManaged = $true
                toolName     = 'read_file'
                toolArgs     = [ordered]@{ path = 'README.md' }
            }
            Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                -Payload $localTool -Because 'a local tool has no provider, so an unreadable connections file is irrelevant'
            Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $localCreateTask | ConvertTo-Json -Compress |
                Should -BeExactly '{}'
            $unrelatedProvider = [ordered]@{
                cwd      = $fx.RepoRoot
                squadManaged = $true
                toolName = 'add_to_library'
                toolArgs = [ordered]@{ provider = 'gdrive'; itemId = 'fixture' }
            }
            Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                -Payload $unrelatedProvider -Because 'an unsupported provider has no Squad connection check'
            if ($script:BashHooks) {
                Invoke-HookBash -Path $script:DispatchHookSh -Payload $localCreateTask | ConvertTo-Json -Compress |
                    Should -BeExactly '{}'
            }

            $standaloneStop = [ordered]@{
                cwd        = $fx.RepoRoot
                agent_type = 'general-purpose'
                response   = 'Verdict: Stop. Risk: High.'
            }
            (Invoke-HookPowerShell -Path $script:AutonomousHookPs1 -Payload $standaloneStop).decision |
                Should -Be 'allow'
            $managedStop = [ordered]@{
                cwd        = $fx.RepoRoot
                agent_type = 'hve-squad:squad-reviewer'
                response   = 'Verdict: Stop. Risk: High.'
            }
            (Invoke-HookPowerShell -Path $script:AutonomousHookPs1 -Payload $managedStop).decision |
                Should -Be 'block'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:AutonomousHookSh -Payload $standaloneStop).decision |
                    Should -Be 'allow'
                (Invoke-HookBash -Path $script:AutonomousHookSh -Payload $managedStop).decision |
                    Should -Be 'block'
            }
        }

        It 'keeps standalone CLI writes on normal host permissions and stops unbound Squad writes for setup' {
            $fx = New-InitializedConnectionTestRepo
            $standalone = [ordered]@{
                cwd      = $fx.RepoRoot
                toolArgs = [ordered]@{ command = 'git push origin main' }
            }
            Assert-HookNoDecision -PowerShellPath $script:ImpactHookPs1 -BashPath $script:ImpactHookSh `
                -Payload $standalone -Because 'a standalone push keeps the host permission prompt'

            $managed = [ordered]@{
                cwd          = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs     = [ordered]@{ command = 'az deployment group create --subscription sub-a --resource-group rg-a' }
            }
            $setup = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $managed
            $setup.permissionDecision | Should -Be 'deny'
            $setup.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            $setup.permissionDecisionReason | Should -Match "provider 'azure'"
            $setup.permissionDecisionReason | Should -Match 'Do not retry'
            $ghApi = [ordered]@{
                cwd          = $fx.RepoRoot
                squadManaged = $true
                toolArgs     = [ordered]@{ command = 'gh api --method POST repos/microsoft/hve-squad/issues --field title=fixture' }
            }
            $ghSetup = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $ghApi
            $ghSetup.permissionDecision | Should -Be 'deny'
            $ghSetup.permissionDecisionReason | Should -Match "provider 'github'"
            $ghDowngrade = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolArgs = [ordered]@{
                    command = 'gh issue delete 1 --yes --repo microsoft/hve-squad'
                    operation = 'read'
                }
            }
            $downgradeSetup = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $ghDowngrade
            $downgradeSetup.permissionDecision | Should -Be 'deny'
            $downgradeSetup.permissionDecisionReason | Should -Match 'allowedOperations=\[write\]'
            foreach ($command in @(
                'gh pr close 1 --repo microsoft/hve-squad',
                'gh pr review 1 -a --repo microsoft/hve-squad',
                'gh pr review 1 -a=true --repo microsoft/hve-squad',
                'gh pr review 1 --approve=true --repo microsoft/hve-squad',
                'gh issue close 1 --repo microsoft/hve-squad purpose=notify',
                'gh.exe issue close 1 --repo microsoft/hve-squad',
                'gh issue reopen 1 --repo microsoft/hve-squad',
                'gh issue delete 1 --yes --repo microsoft/hve-squad',
                'gh issue develop 1 --repo microsoft/hve-squad',
                'gh api --method=POST repos/microsoft/hve-squad/issues/1/lock',
                'gh api -XPOST repos/microsoft/hve-squad/issues/1/lock',
                "gh api --method 'POST' repos/microsoft/hve-squad/issues/1/lock",
                "gh api -X 'POST' repos/microsoft/hve-squad/issues/1/lock",
                'gh api -fbody=x repos/microsoft/hve-squad/issues',
                'gh repo transfer microsoft/hve-squad',
                'az boards work-item relation add --id 1 --relation-type test --url https://example.invalid --org contoso --project Core',
                'az vm deallocate --name vm-a --resource-group rg-a --subscription sub-a',
                'az vm deallocate --name show --resource-group rg-a --subscription sub-a',
                'az rest --method POST --url https://management.azure.com/subscriptions/sub-a?api-version=2024-01-01',
                'az.exe vm deallocate --name vm-a --resource-group rg-a --subscription sub-a',
                "az rest --method 'POST' --url https://management.azure.com/subscriptions/sub-a?api-version=2024-01-01",
                'curl -X POST https://api.github.com/repos/microsoft/hve-squad/issues --data title=fixture',
                "curl -X 'POST' https://api.github.com/repos/microsoft/hve-squad/issues",
                'curl -Fpayload=x https://api.github.com/repos/microsoft/hve-squad/issues',
                'curl -Tpayload.bin https://api.github.com/repos/microsoft/hve-squad/issues',
                'curl -X POST https://api.contoso.example/v1/change --data state=updated',
                'wget -qO- --post-data=x https://api.github.com/repos/microsoft/hve-squad/issues',
                'curl -X POST "$TARGET" --data state=updated',
                'curl -K request.conf',
                'Invoke-RestMethod -Method POST -Uri $target -Body state=updated',
                'curl -XPOST https://ghe.example/api/v3/repos/microsoft/hve-squad/issues --data title=fixture',
                'gh auth logout --hostname github.com',
                'jira issue move OPS-1 --project OPS --site https://contoso.atlassian.net'
            )) {
                $mutation = [ordered]@{
                    cwd = $fx.RepoRoot
                    squadManaged = $true
                    toolArgs = [ordered]@{ command = $command }
                }
                $mutationDecision = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $mutation
                $mutationDecision.permissionDecision | Should -Be 'deny' -Because $command
                if ($command -match 'curl -X POST "\$TARGET"|curl -K|Invoke-RestMethod') {
                    $mutationDecision.permissionDecisionReason | Should -Match 'connection-command-ambiguous' -Because $command
                }
                else {
                    $mutationDecision.permissionDecisionReason | Should -Match 'Squad Connection Setup' -Because $command
                }
                if ($command -match '^gh issue close') {
                    (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $mutation).permissionDecisionReason |
                        Should -Match 'allowedOperations=\[write\]'
                }
                if ($script:BashHooks) {
                    $bashMutation = Invoke-HookBash -Path $script:ImpactHookSh -Payload $mutation
                    $bashMutation.permissionDecision | Should -Be $mutationDecision.permissionDecision
                    ($bashMutation.permissionDecisionReason -match 'Squad Connection Setup') |
                        Should -Be ($mutationDecision.permissionDecisionReason -match 'Squad Connection Setup') -Because $command
                }
            }
            $tokenRead = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolArgs = [ordered]@{ command = 'gh auth token --hostname github.com' }
            }
            (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $tokenRead).permissionDecisionReason |
                Should -Match 'connection-secret-read-blocked'
            $tokenStatus = [ordered]@{}
            foreach ($key in $tokenRead.Keys) { $tokenStatus[$key] = $tokenRead[$key] }
            $tokenStatus['toolArgs'] = [ordered]@{ command = 'gh auth status --show-token --hostname github.com' }
            (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $tokenStatus).permissionDecisionReason |
                Should -Match 'connection-secret-read-blocked'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $tokenRead).permissionDecisionReason |
                    Should -Match 'connection-secret-read-blocked'
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $tokenStatus).permissionDecisionReason |
                    Should -Match 'connection-secret-read-blocked'
            }
            $tokenStatusTrue = [ordered]@{}
            foreach ($key in $tokenRead.Keys) { $tokenStatusTrue[$key] = $tokenRead[$key] }
            $tokenStatusTrue['toolArgs'] = [ordered]@{ command = 'gh auth status -t=true --hostname github.com' }
            (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $tokenStatusTrue).permissionDecisionReason |
                Should -Match 'connection-secret-read-blocked'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $tokenStatusTrue).permissionDecisionReason |
                    Should -Match 'connection-secret-read-blocked'
            }
            $managedRead = [ordered]@{
                cwd          = $fx.RepoRoot
                squadManaged = $true
                toolArgs     = [ordered]@{ command = 'az account show' }
            }
            Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $managedRead | ConvertTo-Json -Compress |
                Should -BeExactly '{}'
            foreach ($chainedCommand in @(
                'gh api --method GET repos/microsoft/hve-squad && gh api --method POST repos/contoso/other/dispatches',
                'gh api --method GET repos/microsoft/hve-squad & gh api --method POST repos/contoso/other/dispatches',
                'curl -X POST https://api.github.com/repos/microsoft/hve-squad/issues https://api.github.com/repos/contoso/other/issues',
                'az rest --method GET --url https://management.azure.com/a ; az rest --method POST --url https://management.azure.com/b'
            )) {
                $chained = [ordered]@{
                    cwd = $fx.RepoRoot
                    squadManaged = $true
                    toolArgs = [ordered]@{ command = $chainedCommand }
                }
                (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $chained).permissionDecision |
                    Should -Be 'deny'
                if ($script:BashHooks) {
                    (Invoke-HookBash -Path $script:ImpactHookSh -Payload $chained).permissionDecision |
                        Should -Be 'deny'
                }
            }
            foreach ($environmentCommand in @(
                'GH_REPO=contoso/other gh issue close 1 --yes',
                'GIT_DIR=/tmp/other.git git push origin main'
            )) {
                $environmentPayload = [ordered]@{
                    cwd = $fx.RepoRoot
                    squadManaged = $true
                    toolArgs = [ordered]@{ command = $environmentCommand }
                }
                (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $environmentPayload).permissionDecisionReason |
                    Should -Match 'connection-target-environment-ambiguous'
                if ($script:BashHooks) {
                    (Invoke-HookBash -Path $script:ImpactHookSh -Payload $environmentPayload).permissionDecisionReason |
                        Should -Match 'connection-target-environment-ambiguous'
                }
            }
            $shellBatch = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolCalls = @(
                    [ordered]@{ name = 'powershell'; arguments = [ordered]@{ command = 'az account show' } }
                    [ordered]@{ name = 'bash'; arguments = [ordered]@{ command = 'az vm deallocate --name vm-a --resource-group rg-a --subscription sub-a' } }
                )
            }
            (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $shellBatch).permissionDecision |
                Should -Be 'deny'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $shellBatch).permissionDecision |
                    Should -Be 'deny'
            }

            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $managed).permissionDecisionReason |
                    Should -Match 'Squad Connection Setup'
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $ghApi).permissionDecisionReason |
                    Should -Match 'Squad Connection Setup'
                Invoke-HookBash -Path $script:ImpactHookSh -Payload $managedRead | ConvertTo-Json -Compress |
                    Should -BeExactly '{}'
            }

            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                -ConnectionsObject ([ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    bindings = @([ordered]@{
                        bindingId = 'azure-app'
                        provider = 'azure'
                        serverId = 'azure-app'
                        target = [ordered]@{ tenantId = 'tenant-a'; subscriptionId = 'sub-a'; resourceGroup = 'rg-a' }
                        authRef = 'env:AZURE_APP_TOKEN'
                        allowedRoles = @('*')
                        allowedOperations = @('write')
                        isolationMode = 'strict'
                    })
                }) -ExpectedScope 'squad' -Force | Out-Null
            $normalApproval = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $managed
            $normalApproval.permissionDecision | Should -Be 'ask'
            $normalApproval.permissionDecisionReason | Should -Match 'Impactful-Action Gate'
            $normalApproval.permissionDecisionReason | Should -Match 'bindingId=azure-app'
            $normalApproval.permissionDecisionReason | Should -Not -Match 'Squad Connection Setup'
            if ($script:BashHooks) {
                $bashNormal = Invoke-HookBash -Path $script:ImpactHookSh -Payload $managed
                $bashNormal.permissionDecision | Should -Be 'ask'
                $bashNormal.permissionDecisionReason | Should -Match 'bindingId=azure-app'
            }
            $withoutIsolationProof = [ordered]@{}
            foreach ($key in $managed.Keys) {
                if ($key -ne 'hostIsolationCapabilities') { $withoutIsolationProof[$key] = $managed[$key] }
            }
            # No host can prove shell isolation, so an exact binding goes to the approval prompt.
            $unproven = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $withoutIsolationProof
            $unproven.permissionDecision | Should -Be 'ask'
            $unproven.permissionDecisionReason | Should -Match 'bindingId=azure-app'
            if ($script:BashHooks) {
                $bashUnproven = Invoke-HookBash -Path $script:ImpactHookSh -Payload $withoutIsolationProof
                $bashUnproven.permissionDecision | Should -Be 'ask'
                $bashUnproven.permissionDecisionReason | Should -Match 'bindingId=azure-app'
            }

            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                -ConnectionsObject ([ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    bindings = @([ordered]@{
                        bindingId = 'github-api'
                        provider = 'github'
                        serverId = 'github-api'
                        target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                        authRef = 'host:github-main'
                        allowedRoles = @('*')
                        allowedOperations = @('read', 'write')
                        isolationMode = 'strict'
                    })
                }) -ExpectedScope 'squad' -Force | Out-Null
            $githubApiEqualsMethod = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs = [ordered]@{ command = 'gh api --method=POST repos/microsoft/hve-squad/issues --field title=fixture' }
            }
            Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $githubApiEqualsMethod | ConvertTo-Json -Compress |
                Should -BeExactly '{}'
            $githubGraphql = [ordered]@{}
            foreach ($key in $githubApiEqualsMethod.Keys) { $githubGraphql[$key] = $githubApiEqualsMethod[$key] }
            $githubGraphql['toolArgs'] = [ordered]@{ command = 'gh api --method=POST graphql -f query=fixture' }
            $unpinnedApi = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $githubGraphql
            $unpinnedApi.permissionDecision | Should -Be 'deny'
            $unpinnedApi.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
            $hostMismatchApi = [ordered]@{}
            foreach ($key in $githubApiEqualsMethod.Keys) { $hostMismatchApi[$key] = $githubApiEqualsMethod[$key] }
            $hostMismatchApi['toolArgs'] = [ordered]@{ command = 'gh api --hostname ghe.example --method=POST repos/microsoft/hve-squad/issues --field title=fixture' }
            (Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $hostMismatchApi).permissionDecision |
                Should -Be 'deny'
            if ($script:BashHooks) {
                Invoke-HookBash -Path $script:ImpactHookSh -Payload $githubApiEqualsMethod | ConvertTo-Json -Compress |
                    Should -BeExactly '{}'
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $githubGraphql).permissionDecision |
                    Should -Be 'deny'
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $hostMismatchApi).permissionDecision |
                    Should -Be 'deny'
            }
            $roleDocument = Get-Content -LiteralPath (Join-Path $fx.SquadRoot 'connections.json') -Raw | ConvertFrom-Json -AsHashtable
            $roleDocument.bindings[0]['allowedRoles'] = @('backlog-executor')
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot `
                -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                -ConnectionsObject $roleDocument -ExpectedScope 'squad' -Force | Out-Null
            $wrongCliRole = [ordered]@{}
            foreach ($key in $githubApiEqualsMethod.Keys) { $wrongCliRole[$key] = $githubApiEqualsMethod[$key] }
            $wrongCliRole['agent_type'] = 'hve-squad:squad-lead'
            $cliRoleBlocked = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $wrongCliRole
            $cliRoleBlocked.permissionDecision | Should -Be 'deny'
            $cliRoleBlocked.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-role'
            if ($script:BashHooks) {
                (Invoke-HookBash -Path $script:ImpactHookSh -Payload $wrongCliRole).permissionDecisionReason |
                    Should -Match 'connection-binding-unauthorized-role'
            }
            $oldGhRepo = $env:GH_REPO
            try {
                $env:GH_REPO = 'contoso/other'
                $placeholderApi = [ordered]@{}
                foreach ($key in $githubApiEqualsMethod.Keys) { $placeholderApi[$key] = $githubApiEqualsMethod[$key] }
                $placeholderApi['toolArgs'] = [ordered]@{ command = 'gh api --method=POST repos/{owner}/{repo}/issues --field title=fixture' }
                $placeholders = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $placeholderApi
                $placeholders.permissionDecision | Should -Be 'deny'
                $placeholders.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
            }
            finally {
                if ($null -eq $oldGhRepo) { Remove-Item Env:\GH_REPO -ErrorAction SilentlyContinue }
                else { $env:GH_REPO = $oldGhRepo }
            }
        }

        Context 'host-shaped payloads (sessionId, timestamp, cwd, toolName, toolArgs)' {
            BeforeAll {
                $script:Patch = "*** Begin Patch`n*** Add File: a.txt`n+x`n*** End Patch`n"
                $script:AdoQueryArgs = [ordered]@{
                    project = 'Platform Board'; id = '00000000-0000-0000-0000-000000000410'; top = 5
                } | ConvertTo-Json -Compress
                $script:AdoBinding = [ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    bindings = @([ordered]@{
                        bindingId = 'ado-board-read'; provider = 'azure-devops'; serverId = 'azure-devops'
                        target = [ordered]@{ organization = 'contoso'; project = 'Platform Board' }
                        authRef = 'env:ADO_MCP_AUTH_TOKEN'; allowedRoles = @('*'); allowedOperations = @('read')
                        isolationMode = 'strict'
                    })
                }
                function New-HostToolPayload {
                    param([string]$Cwd, [string]$ToolName, $ToolArgs, [Collections.IDictionary]$Extra = @{})
                    $payload = [ordered]@{
                        sessionId = 'host-session'; timestamp = 1766390000000; cwd = $Cwd
                        toolName = $ToolName; toolArgs = $ToolArgs
                    }
                    foreach ($key in $Extra.Keys) { $payload[$key] = $Extra[$key] }
                    $payload
                }
            }

            BeforeEach {
                # Hermetic lease root: no lease from another session on this machine can claim a call.
                $script:PreviousLeaseRoot = $env:HVE_SQUAD_LEASE_ROOT
                $env:HVE_SQUAD_LEASE_ROOT = Join-Path $TestDrive ("host-shaped-leases-" + [guid]::NewGuid().ToString('N'))
            }

            AfterEach {
                if ($null -eq $script:PreviousLeaseRoot) { Remove-Item Env:\HVE_SQUAD_LEASE_ROOT -ErrorAction SilentlyContinue }
                else { $env:HVE_SQUAD_LEASE_ROOT = $script:PreviousLeaseRoot }
            }

            It 'returns no decision for host built-in tools and standalone calls (T1-T5, T8, T9)' {
                $bare = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                [void][IO.Directory]::CreateDirectory($bare)

                # T1/T2: apply_patch passes raw patch text, standalone or from a Squad subagent.
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload (New-HostToolPayload -Cwd $bare -ToolName 'apply_patch' -ToolArgs $script:Patch) `
                    -Because 'T1: standalone apply_patch'
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload (New-HostToolPayload -Cwd $bare -ToolName 'apply_patch' -ToolArgs $script:Patch -Extra @{
                        agentId = 'agent-1'; agentType = 'hve-squad:squad-developer'
                    }) -Because 'T2: a Squad subagent apply_patch resolves no provider'

                # T3: built-in tools with JSON-string arguments.
                foreach ($builtIn in @(
                        @{ Name = 'view'; Args = '{"path":"README.md"}' }
                        @{ Name = 'web_fetch'; Args = '{"url":"https://example.com"}' }
                        @{ Name = 'bash'; Args = '{"command":"ls -la"}' }
                    )) {
                    Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                        -Payload (New-HostToolPayload -Cwd $bare -ToolName $builtIn.Name -ToolArgs $builtIn.Args) `
                        -Because "T3: standalone $($builtIn.Name)"
                }

                # T4: the reported Azure DevOps read, with no Squad state at all.
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload (New-HostToolPayload -Cwd $bare -ToolName 'azure-devops-wit_get_query_results_by_id' -ToolArgs $script:AdoQueryArgs) `
                    -Because 'T4: standalone Azure DevOps read'

                # T5: a strict binding left on disk does not claim a standalone call.
                $fx = New-ConnectionTestRepo
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                    -ConnectionsObject $script:AdoBinding -ExpectedScope 'squad' -Force | Out-Null
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload (New-HostToolPayload -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' -ToolArgs $script:AdoQueryArgs) `
                    -Because 'T5: strict binding without Squad ownership'

                # T8: a batch of non-Squad calls, including raw apply_patch text.
                $batch = [ordered]@{
                    sessionId = 'host-session'; timestamp = 1766390000000; cwd = $fx.RepoRoot
                    toolCalls = @(
                        [ordered]@{ name = 'apply_patch'; args = $script:Patch }
                        [ordered]@{ name = 'view'; args = [ordered]@{ path = 'README.md' } }
                        [ordered]@{ name = 'azure-devops-wit_get_query_results_by_id'; args = $script:AdoQueryArgs }
                    )
                }
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload $batch -Because 'T8: a batch without Squad calls'

                # T9: standalone destructive commands keep the host permission prompt.
                foreach ($command in @('rm -rf build', 'git push origin main')) {
                    Assert-HookNoDecision -PowerShellPath $script:ImpactHookPs1 -BashPath $script:ImpactHookSh `
                        -Payload (New-HostToolPayload -Cwd $fx.RepoRoot -ToolName 'bash' -ToolArgs ([ordered]@{ command = $command } | ConvertTo-Json -Compress)) `
                        -Because "T9: standalone '$command'"
                }
            }

            It 'keeps Squad-managed enforcement for JSON-string and unparseable arguments (T6, T7, T10)' {
                $fx = New-ConnectionTestRepo
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                    -ConnectionsObject $script:AdoBinding -ExpectedScope 'squad' -Force | Out-Null
                $researcher = @{ agentId = 'agent-1'; agentType = 'hve-squad:squad-researcher' }

                # T6: a Squad subagent read under a strict binding with no lease stays blocked.
                $squadRead = New-HostToolPayload -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' `
                    -ToolArgs $script:AdoQueryArgs -Extra $researcher
                $psRead = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $squadRead
                $psRead.permissionDecision | Should -Be 'deny'
                $psRead.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'
                if ($script:BashHooks) {
                    $shRead = Invoke-HookBash -Path $script:DispatchHookSh -Payload $squadRead
                    $shRead.permissionDecision | Should -Be 'deny'
                    $shRead.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'
                }

                # T7: a Squad-managed provider call whose arguments are not a JSON object fails closed.
                foreach ($badArgs in @('{not json', '["project"]', '"Platform Board"')) {
                    $unparseable = New-HostToolPayload -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' `
                        -ToolArgs $badArgs -Extra $researcher
                    $psBad = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $unparseable
                    $psBad.permissionDecision | Should -Be 'deny' -Because $badArgs
                    $psBad.permissionDecisionReason | Should -Match 'connection-target-verification-failed' -Because $badArgs
                    if ($script:BashHooks) {
                        $shBad = Invoke-HookBash -Path $script:DispatchHookSh -Payload $unparseable
                        $shBad.permissionDecision | Should -Be 'deny' -Because $badArgs
                        $shBad.permissionDecisionReason | Should -Match 'connection-target-verification-failed' -Because $badArgs
                    }
                }

                # T10: a destructive command from a Squad subagent still asks for approval.
                $squadDelete = New-HostToolPayload -Cwd $fx.RepoRoot -ToolName 'bash' `
                    -ToolArgs ([ordered]@{ command = 'rm -rf build' } | ConvertTo-Json -Compress) `
                    -Extra @{ agentId = 'agent-2'; agentType = 'hve-squad:squad-developer' }
                $psDelete = Invoke-HookPowerShell -Path $script:ImpactHookPs1 -Payload $squadDelete
                $psDelete.permissionDecision | Should -Be 'ask'
                $psDelete.permissionDecisionReason | Should -Match 'Impactful-Action Gate'
                if ($script:BashHooks) {
                    $shDelete = Invoke-HookBash -Path $script:ImpactHookSh -Payload $squadDelete
                    $shDelete.permissionDecision | Should -Be 'ask'
                    $shDelete.permissionDecisionReason | Should -Match 'Impactful-Action Gate'
                }
            }

            It 'identifies a root-agent Squad session only through trusted session context' {
                # Root-agent hook input carries no agentId/agentType, so host fields alone are standalone.
                $fx = New-ConnectionTestRepo
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                    -ConnectionsObject $script:AdoBinding -ExpectedScope 'squad' -Force | Out-Null
                $rootAgentRead = New-HostToolPayload -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' `
                    -ToolArgs $script:AdoQueryArgs
                Assert-HookNoDecision -PowerShellPath $script:DispatchHookPs1 -BashPath $script:DispatchHookSh `
                    -Payload $rootAgentRead -Because 'host-provided fields alone never claim a root-agent call for Squad'

                # The HVE adapter environment (or an active lease for the host sessionId) claims the same payload.
                $previousSession = $env:HVE_SQUAD_SESSION_ID
                try {
                    $env:HVE_SQUAD_SESSION_ID = 'host-session'
                    $psManaged = Invoke-HookPowerShell -Path $script:DispatchHookPs1 -Payload $rootAgentRead
                    $psManaged.permissionDecision | Should -Be 'deny'
                    $psManaged.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'
                    if ($script:BashHooks) {
                        $shManaged = Invoke-HookBash -Path $script:DispatchHookSh -Payload $rootAgentRead
                        $shManaged.permissionDecision | Should -Be 'deny'
                        $shManaged.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'
                    }
                }
                finally {
                    if ($null -eq $previousSession) { Remove-Item Env:\HVE_SQUAD_SESSION_ID -ErrorAction SilentlyContinue }
                    else { $env:HVE_SQUAD_SESSION_ID = $previousSession }
                }
            }
        }

        Context 'root-agent Squad sessions and the ownership pre-check (re-review of c4aeb56)' {
            BeforeAll {
                $script:DispatchEntryPs1 = Join-Path (Split-Path -Parent $script:DispatchHookPs1) 'dispatch-guards-entry.ps1'
                # Windows hosts run hooks under Windows PowerShell 5.1; elsewhere this pwsh stands in for it.
                $windowsPowerShell = Get-Command powershell.exe -CommandType Application -ErrorAction SilentlyContinue |
                    Select-Object -First 1
                $script:WindowsHost = if ($null -ne $windowsPowerShell) { $windowsPowerShell.Source } else { (Get-Process -Id $PID).Path }
                $script:SessionWriteArgs = [ordered]@{ project = 'Platform Board'; title = 'Follow-up' } | ConvertTo-Json -Compress
                $script:SessionReadArgs = [ordered]@{
                    project = 'Platform Board'; id = '00000000-0000-0000-0000-000000000410'; top = 5
                } | ConvertTo-Json -Compress
                $script:SessionStrictBinding = [ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    bindings = @([ordered]@{
                        bindingId = 'ado-board-read'; provider = 'azure-devops'; serverId = 'azure-devops'
                        target = [ordered]@{ organization = 'contoso'; project = 'Platform Board' }
                        authRef = 'env:ADO_MCP_AUTH_TOKEN'; allowedRoles = @('*'); allowedOperations = @('read')
                        isolationMode = 'strict'
                    })
                }

                # Only fields a host sends: sessionId, timestamp, cwd, toolName and toolArgs as a JSON
                # string, plus agentId/agentType inside a subagent. No squadManaged or hostIsolationCapabilities.
                function New-SessionPayload {
                    param([string]$SessionId, [string]$Cwd, [string]$ToolName, [string]$ToolArgs, [string]$AgentType)
                    $payload = [ordered]@{
                        sessionId = $SessionId; timestamp = 1766390000000; cwd = $Cwd
                        toolName = $ToolName; toolArgs = $ToolArgs
                    }
                    if ($AgentType) {
                        $payload['agentId'] = 'agent-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
                        $payload['agentType'] = $AgentType
                    }
                    $payload
                }

                function Invoke-WindowsHostRaw {
                    param([string]$Path, [Collections.IDictionary]$Payload, [string]$PathOverride)
                    $json = $Payload | ConvertTo-Json -Depth 16 -Compress
                    $policy = if ($IsWindows) { @('-ExecutionPolicy', 'Bypass') } else { @() }
                    # A pwsh stand-in puts its own folder back on PATH at startup, so narrow PATH inside it.
                    $invocation = if ($PathOverride -and -not $IsWindows) {
                        @('-Command', "`$env:PATH = '$PathOverride'; & '$Path'; exit `$LASTEXITCODE")
                    }
                    else { @('-File', $Path) }
                    $previousPath = $env:PATH
                    try {
                        if ($PathOverride) { $env:PATH = $PathOverride }
                        $output = ($json | & $script:WindowsHost -NoProfile @policy @invocation) -join "`n"
                        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ([string]$output).Trim() }
                    }
                    finally {
                        $env:PATH = $previousPath
                    }
                }

                # Hosts start a hook with no console of their own, so Windows reads and writes it in the
                # OEM code page, and they send the payload as UTF-8 bytes.
                function Invoke-HostProcess {
                    param([string]$Path, [Collections.IDictionary]$Payload, [string]$PathOverride)
                    $start = [Diagnostics.ProcessStartInfo]::new($script:WindowsHost)
                    $policy = if ($IsWindows) { '-ExecutionPolicy Bypass ' } else { '' }
                    $start.Arguments = "-NoProfile $policy-File `"$Path`""
                    $start.UseShellExecute = $false
                    $start.CreateNoWindow = $true
                    $start.RedirectStandardInput = $true
                    $start.RedirectStandardOutput = $true
                    if ($PathOverride) { $start.Environment['PATH'] = $PathOverride }
                    $process = [Diagnostics.Process]::Start($start)
                    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($Payload | ConvertTo-Json -Depth 16 -Compress))
                    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
                    $process.StandardInput.Close()
                    $output = [IO.MemoryStream]::new()
                    $process.StandardOutput.BaseStream.CopyTo($output)
                    $process.WaitForExit()
                    [pscustomobject]@{ ExitCode = $process.ExitCode; Output = [Text.Encoding]::UTF8.GetString($output.ToArray()).Trim() }
                }

                function New-HostRepo {
                    param([string]$RepoRoot)
                    $squadRoot = Join-Path $RepoRoot '.copilot-tracking/squad'
                    [void][IO.Directory]::CreateDirectory($squadRoot)
                    [void][IO.Directory]::CreateDirectory((Join-Path $RepoRoot '.git'))
                    "[remote `"origin`"]`n    url = https://github.com/microsoft/hve-squad.git" |
                        Set-Content -LiteralPath (Join-Path $RepoRoot '.git/config') -Encoding utf8NoBOM
                    Write-SquadConnectionsFile -RepoRoot $RepoRoot -DestinationPath (Join-Path $squadRoot 'connections.json') `
                        -ExpectedScope 'squad' -Force -ConnectionsObject ([ordered]@{
                            schemaVersion = '1.0'; scope = 'squad'
                            defaultBindings = [ordered]@{ providers = [ordered]@{ github = 'gh-work' } }
                            bindings = @(
                                [ordered]@{
                                    bindingId = 'gh-work'; provider = 'github'; serverId = 'github-mcp-server'
                                    target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                                    authRef = 'env:GH_TOKEN'; allowedRoles = @('*'); allowedOperations = @('write'); isolationMode = 'strict'
                                }
                                [ordered]@{
                                    bindingId = 'ado-board'; provider = 'azure-devops'; serverId = 'azure-devops'
                                    target = [ordered]@{ organization = 'contoso'; project = 'Platform Board' }
                                    authRef = 'env:ADO_MCP_AUTH_TOKEN'; allowedRoles = @('*'); allowedOperations = @('write')
                                    isolationMode = 'strict'
                                }
                            )
                        }) | Out-Null
                }

                function New-HostGatePayload {
                    param([string]$Cwd, [string]$Command)
                    [ordered]@{
                        cwd = $Cwd; squadManaged = $true
                        hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                        toolName = 'bash'; toolArgs = [ordered]@{ command = $Command }
                    }
                }

                # Runs one payload through every evaluator a host could use for that hook.
                function Assert-SessionDecision {
                    param(
                        [ValidateSet('dispatch', 'impact')][string]$Hook,
                        [Collections.IDictionary]$Payload,
                        [string]$Decision,
                        [string]$Reason,
                        [string]$Because
                    )
                    $results = [ordered]@{}
                    if ($Hook -eq 'dispatch') {
                        $results['PowerShell evaluator'] = Invoke-HookRawOutput -Path $script:DispatchHookPs1 -Payload $Payload
                        $results['Windows entry'] = Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $Payload
                        if ($script:BashHooks) {
                            $results['Node evaluator'] = Invoke-HookRawOutput -Path $script:DispatchHookSh -Payload $Payload -Bash
                        }
                    }
                    else {
                        $results['PowerShell evaluator'] = Invoke-HookRawOutput -Path $script:ImpactHookPs1 -Payload $Payload
                        if ($IsWindows) {
                            $results['Windows PowerShell'] = Invoke-WindowsHostRaw -Path $script:ImpactHookPs1 -Payload $Payload
                        }
                        if ($script:BashHooks) {
                            $results['Node evaluator'] = Invoke-HookRawOutput -Path $script:ImpactHookSh -Payload $Payload -Bash
                        }
                    }
                    foreach ($name in $results.Keys) {
                        $result = $results[$name]
                        $result.ExitCode | Should -Be 0 -Because "$Because ($name): $($result.Output)"
                        if ($Decision -eq 'none') {
                            $result.Output | Should -BeExactly '{}' -Because "$Because ($name)"
                            continue
                        }
                        $parsed = $result.Output | ConvertFrom-Json
                        $parsed.permissionDecision | Should -Be $Decision -Because "$Because ($name): $($result.Output)"
                        if ($Reason) {
                            $parsed.permissionDecisionReason | Should -Match $Reason -Because "$Because ($name)"
                        }
                    }
                }

                # The three calls from the re-review: the Coordinator's own write and destructive command,
                # and a write by a general-purpose subagent it dispatched.
                function Assert-RootAgentSession {
                    param([string]$SessionId, [string]$Cwd, [ValidateSet('none', 'squad')][string]$Expect, [string]$Because)
                    $write = New-SessionPayload -SessionId $SessionId -Cwd $Cwd -ToolName 'azure-devops-wit_create_work_item' `
                        -ToolArgs $script:SessionWriteArgs
                    $delete = New-SessionPayload -SessionId $SessionId -Cwd $Cwd -ToolName 'bash' `
                        -ToolArgs ([ordered]@{ command = 'rm -rf build' } | ConvertTo-Json -Compress)
                    $subagentWrite = New-SessionPayload -SessionId $SessionId -Cwd $Cwd -ToolName 'azure-devops-wit_create_work_item' `
                        -ToolArgs $script:SessionWriteArgs -AgentType 'general-purpose'
                    if ($Expect -eq 'none') {
                        Assert-SessionDecision -Hook dispatch -Payload $write -Decision none -Because "$Because, root-agent ADO write"
                        Assert-SessionDecision -Hook impact -Payload $delete -Decision none -Because "$Because, root-agent rm -rf build"
                        Assert-SessionDecision -Hook dispatch -Payload $subagentWrite -Decision none -Because "$Because, general-purpose subagent ADO write"
                        return
                    }
                    Assert-SessionDecision -Hook dispatch -Payload $write -Decision deny -Reason 'connection-binding-not-found' `
                        -Because "$Because, root-agent ADO write"
                    Assert-SessionDecision -Hook impact -Payload $delete -Decision ask -Reason 'Impactful-Action Gate' `
                        -Because "$Because, root-agent rm -rf build"
                    Assert-SessionDecision -Hook dispatch -Payload $subagentWrite -Decision deny -Reason 'connection-binding-not-found' `
                        -Because "$Because, general-purpose subagent ADO write"
                }

                function Get-SessionMarkerPath {
                    param([string]$SessionId)
                    $hash = [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($SessionId))
                    Join-Path $env:HVE_SQUAD_LEASE_ROOT ('hve-squad-session-' + [Convert]::ToHexString($hash).ToLowerInvariant() + '.json')
                }

                function Set-SessionMarkerExpired {
                    param([string]$SessionId)
                    $path = Get-SessionMarkerPath -SessionId $SessionId
                    $marker = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
                    $marker.expiresAtEpoch = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 60
                    $marker | ConvertTo-Json -Compress | Set-Content -LiteralPath $path -Encoding utf8NoBOM
                }
            }

            BeforeEach {
                # Hermetic lease root: markers and leases from this machine never reach these sessions.
                $script:PreviousLeaseRoot = $env:HVE_SQUAD_LEASE_ROOT
                $env:HVE_SQUAD_LEASE_ROOT = Join-Path $TestDrive ('session-marker-leases-' + [guid]::NewGuid().ToString('N'))
            }

            AfterEach {
                if ($null -eq $script:PreviousLeaseRoot) { Remove-Item Env:\HVE_SQUAD_LEASE_ROOT -ErrorAction SilentlyContinue }
                else { $env:HVE_SQUAD_LEASE_ROOT = $script:PreviousLeaseRoot }
            }

            It 'C1: leaves a session without a Squad signal alone despite Squad state and a strict binding' {
                $fx = New-ConnectionTestRepo
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
                    -ConnectionsObject $script:SessionStrictBinding -ExpectedScope 'squad' -Force | Out-Null
                foreach ($call in @(
                        @{ Tool = 'azure-devops-wit_get_query_results_by_id'; Args = $script:SessionReadArgs }
                        @{ Tool = 'azure-devops-wit_create_work_item'; Args = $script:SessionWriteArgs }
                    )) {
                    Assert-SessionDecision -Hook dispatch -Decision none -Because "C1: $($call.Tool) without a Squad signal" `
                        -Payload (New-SessionPayload -SessionId 'session-c1' -Cwd $fx.RepoRoot -ToolName $call.Tool -ToolArgs $call.Args)
                }
                Test-Path -LiteralPath (Get-SessionMarkerPath -SessionId 'session-c1') | Should -BeFalse -Because 'Squad state on disk never marks a session'
            }

            It 'C2-C4: a Squad dispatch marks only its own session, until the marker expires' {
                $fx = New-ConnectionTestRepo
                Assert-RootAgentSession -SessionId 'session-a' -Cwd $fx.RepoRoot -Expect none -Because 'before any Squad signal'

                $dispatch = New-SessionPayload -SessionId 'session-a' -Cwd $fx.RepoRoot -ToolName 'task' `
                    -ToolArgs ([ordered]@{ agent_type = 'hve-squad:squad-researcher'; prompt = 'Research the open questions.' } | ConvertTo-Json -Compress)
                $dispatched = Invoke-HookRawOutput -Path $script:DispatchHookPs1 -Payload $dispatch
                $dispatched.ExitCode | Should -Be 0 -Because $dispatched.Output
                $markerPath = Get-SessionMarkerPath -SessionId 'session-a'
                Test-Path -LiteralPath $markerPath -PathType Leaf | Should -BeTrue -Because 'a Squad dispatch marks the session'
                $markerText = Get-Content -LiteralPath $markerPath -Raw
                $markerText | Should -Not -Match 'session-a' -Because 'the marker stores a digest of the session id'
                $marker = $markerText | ConvertFrom-Json
                $marker.kind | Should -BeExactly 'hve-squad-session-marker'
                $marker.signal | Should -BeExactly 'task-dispatch'
                ($marker.expiresAtEpoch - [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) | Should -BeGreaterThan (4 * 3600 - 300)

                # C2: the Coordinator's own calls and a general-purpose subagent's calls are Squad-managed.
                Assert-RootAgentSession -SessionId 'session-a' -Cwd $fx.RepoRoot -Expect squad -Because 'C2: after a Squad dispatch'
                # C3: another session saw no Squad signal.
                Assert-RootAgentSession -SessionId 'session-b' -Cwd $fx.RepoRoot -Expect none -Because 'C3: a different session'
                # C4: an expired marker no longer claims the session.
                Set-SessionMarkerExpired -SessionId 'session-a'
                Assert-RootAgentSession -SessionId 'session-a' -Cwd $fx.RepoRoot -Expect none -Because 'C4: after the marker expired'
            }

            It 'shares the marker across evaluators and renews it on a later Squad signal' {
                $fx = New-ConnectionTestRepo
                $dispatch = New-SessionPayload -SessionId 'session-shared' -Cwd $fx.RepoRoot -ToolName 'task' `
                    -ToolArgs ([ordered]@{ agent_type = 'Squad Lead'; prompt = 'Plan the next step.' } | ConvertTo-Json -Compress)
                # Write the marker with one evaluator and read it with the others.
                $writer = if ($script:BashHooks) {
                    Invoke-HookRawOutput -Path $script:DispatchHookSh -Payload $dispatch -Bash
                }
                else {
                    Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $dispatch
                }
                $writer.ExitCode | Should -Be 0 -Because $writer.Output
                Test-Path -LiteralPath (Get-SessionMarkerPath -SessionId 'session-shared') -PathType Leaf | Should -BeTrue
                Assert-RootAgentSession -SessionId 'session-shared' -Cwd $fx.RepoRoot -Expect squad -Because 'a marker written by another evaluator'

                Set-SessionMarkerExpired -SessionId 'session-shared'
                Assert-RootAgentSession -SessionId 'session-shared' -Cwd $fx.RepoRoot -Expect none -Because 'after the marker expired'
                (Invoke-HookRawOutput -Path $script:DispatchHookPs1 -Payload $dispatch).ExitCode | Should -Be 0
                Assert-RootAgentSession -SessionId 'session-shared' -Cwd $fx.RepoRoot -Expect squad -Because 'after a new Squad dispatch renewed the marker'
            }

            It 'marks a session when the root agent runs a script from the installed squad skill, not when it reads one' {
                $fx = New-ConnectionTestRepo
                $read = New-SessionPayload -SessionId 'session-read' -Cwd $fx.RepoRoot -ToolName 'bash' `
                    -ToolArgs ([ordered]@{ command = 'cat .github/skills/squad/scripts/Write-SquadHandoff.ps1' } | ConvertTo-Json -Compress)
                Assert-SessionDecision -Hook impact -Payload $read -Decision none -Because 'reading a squad skill script'
                Assert-RootAgentSession -SessionId 'session-read' -Cwd $fx.RepoRoot -Expect none -Because 'after only reading a squad skill script'

                $command = 'pwsh -NoProfile -File "/home/user/.copilot/installed-plugins/hve-squad/skills/squad/scripts/Write-SquadHandoff.ps1" -SquadRoot .copilot-tracking/squad -Quiet'
                $run = New-SessionPayload -SessionId 'session-script' -Cwd $fx.RepoRoot -ToolName 'bash' `
                    -ToolArgs ([ordered]@{ command = $command } | ConvertTo-Json -Compress)
                Assert-SessionDecision -Hook impact -Payload $run -Decision none -Because 'a squad skill script run is a Squad call'
                $markerPath = Get-SessionMarkerPath -SessionId 'session-script'
                Test-Path -LiteralPath $markerPath -PathType Leaf | Should -BeTrue
                (Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json).signal | Should -BeExactly 'squad-skill-script'
                Assert-RootAgentSession -SessionId 'session-script' -Cwd $fx.RepoRoot -Expect squad -Because 'after running a squad skill script'
            }

            It 'denies commands that would print secrets into a Squad session, and nothing outside it' {
                $fx = New-ConnectionTestRepo
                $cases = @(
                    @{ Tool = 'powershell'; Command = 'Get-ChildItem Env:'; Expected = 'deny' }
                    @{ Tool = 'powershell'; Command = '$env:GH_TOKEN'; Expected = 'deny' }
                    @{ Tool = 'powershell'; Command = 'Write-Host "key=$env:AZURE_OPENAI_API_KEY"'; Expected = 'deny' }
                    @{ Tool = 'powershell'; Command = 'pwsh -c "[Environment]::GetEnvironmentVariables()"'; Expected = 'deny' }
                    @{ Tool = 'bash'; Command = 'env | grep -i token'; Expected = 'deny' }
                    @{ Tool = 'bash'; Command = 'echo $GITHUB_TOKEN'; Expected = 'deny' }
                    @{ Tool = 'powershell'; Command = '(Get-ChildItem Env:).Name'; Expected = 'none' }
                    @{ Tool = 'powershell'; Command = '$env:COPILOT_HOME'; Expected = 'none' }
                    @{ Tool = 'powershell'; Command = '$set = [bool]$env:GH_TOKEN'; Expected = 'none' }
                    @{ Tool = 'bash'; Command = 'echo $HOME'; Expected = 'none' }
                )
                foreach ($case in $cases) {
                    $payload = New-SessionPayload -SessionId 'session-secret-squad' -Cwd $fx.RepoRoot -ToolName $case.Tool `
                        -ToolArgs ([ordered]@{ command = $case.Command } | ConvertTo-Json -Compress) -AgentType 'hve-squad:squad-scribe'
                    Assert-SessionDecision -Hook impact -Payload $payload -Decision $case.Expected `
                        -Reason $(if ($case.Expected -eq 'deny') { 'connection-secret-read-blocked' }) -Because $case.Command
                }
                $plain = New-SessionPayload -SessionId 'session-secret-plain' -Cwd $fx.RepoRoot -ToolName 'powershell' `
                    -ToolArgs ([ordered]@{ command = 'Get-ChildItem Env:' } | ConvertTo-Json -Compress)
                Assert-SessionDecision -Hook impact -Payload $plain -Decision none -Because 'outside Squad the gate has no say'
            }

            It 'denies overwriting append-only squad files in Squad sessions only, for Windows and POSIX paths' {
                $fx = New-ConnectionTestRepo
                $guard = Join-Path (Split-Path -Parent $script:ImpactHookPs1) 'state-write-guard.ps1'
                $history = Join-Path $fx.RepoRoot '.copilot-tracking/squad/history/Squad Lead.md'
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $history))
                Set-Content -LiteralPath $history -Value '# History'
                $create = {
                    param([string]$SessionId, [string]$Path, [string]$AgentType)
                    New-SessionPayload -SessionId $SessionId -Cwd $fx.RepoRoot -ToolName 'create' -AgentType $AgentType `
                        -ToolArgs ([ordered]@{ path = $Path; file_text = 'replaced' } | ConvertTo-Json -Compress)
                }
                foreach ($path in @($history, '.copilot-tracking/squad/history/Squad Lead.md')) {
                    $squad = Invoke-HookRawOutput -Path $guard -Payload (& $create 'session-guard' $path 'hve-squad:squad-scribe')
                    ($squad.Output | ConvertFrom-Json).permissionDecision | Should -Be 'deny' -Because "Squad overwrite of $path"
                    (Invoke-HookRawOutput -Path $guard -Payload (& $create 'session-guard-plain' $path '')).Output |
                        Should -BeExactly '{}' -Because "outside Squad, $path"
                }
                $new = & $create 'session-guard' (Join-Path $fx.RepoRoot '.copilot-tracking/squad/history/New.md') 'hve-squad:squad-scribe'
                (Invoke-HookRawOutput -Path $guard -Payload $new).Output | Should -BeExactly '{}' -Because 'a new file is not an overwrite'
            }

            It 'decides ownership before PowerShell 7.4 starts (Windows entry)' {
                $fx = New-ConnectionTestRepo
                $standalone = @(
                    New-SessionPayload -SessionId 'session-w1' -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' `
                        -ToolArgs $script:SessionReadArgs
                    New-SessionPayload -SessionId 'session-w1' -Cwd $fx.RepoRoot -ToolName 'notion-search' -ToolArgs '{"query":"roadmap"}'
                    New-SessionPayload -SessionId 'session-w1' -Cwd $fx.RepoRoot -ToolName 'task' `
                        -ToolArgs '{"agent_type":"general-purpose","prompt":"Summarize the notes."}'
                )
                # A Squad subagent's unbound write: denied by the evaluator whatever the agent index holds.
                $squad = New-SessionPayload -SessionId 'session-w2' -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_create_work_item' `
                    -ToolArgs $script:SessionWriteArgs -AgentType 'hve-squad:squad-backlog-executor'

                # No pwsh on PATH at all.
                $emptyBin = Join-Path $TestDrive ('no-pwsh-' + [guid]::NewGuid().ToString('N'))
                [void][IO.Directory]::CreateDirectory($emptyBin)
                foreach ($payload in $standalone) {
                    $result = Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $payload -PathOverride $emptyBin
                    $result.ExitCode | Should -Be 0 -Because $result.Output
                    $result.Output | Should -BeExactly '{}' -Because "$($payload.toolName) outside Squad needs no PowerShell 7"
                }
                $missing = Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $squad -PathOverride $emptyBin
                $missing.ExitCode | Should -Be 0 -Because $missing.Output
                $missingDecision = $missing.Output | ConvertFrom-Json
                $missingDecision.permissionDecision | Should -Be 'deny'
                $missingDecision.permissionDecisionReason | Should -Match 'PowerShell 7\.4 or later'

                # A pwsh older than 7.4 on PATH never starts for a call outside Squad.
                $oldBin = Join-Path $TestDrive ('old-pwsh-' + [guid]::NewGuid().ToString('N'))
                [void][IO.Directory]::CreateDirectory($oldBin)
                $sentinel = Join-Path $oldBin 'started.txt'
                if ($IsWindows) {
                    Set-Content -LiteralPath (Join-Path $oldBin 'pwsh.cmd') -Encoding ascii -Value @(
                        '@echo off'
                        "type nul > `"$sentinel`""
                        'echo The script cannot be run because it contained a "#requires" statement for PowerShell 7.4. 1>&2'
                        'exit /b 1'
                    )
                }
                else {
                    $fake = Join-Path $oldBin 'pwsh'
                    Set-Content -LiteralPath $fake -Encoding ascii -Value @(
                        '#!/bin/sh'
                        ": > '$sentinel'"
                        'echo ''The script cannot be run because it contained a "#requires" statement for PowerShell 7.4.'' >&2'
                        'exit 1'
                    )
                    & chmod +x $fake
                }
                foreach ($payload in $standalone) {
                    $result = Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $payload -PathOverride $oldBin
                    $result.Output | Should -BeExactly '{}' -Because "$($payload.toolName) with an old pwsh on PATH"
                }
                Test-Path -LiteralPath $sentinel | Should -BeFalse -Because 'calls outside Squad never start pwsh'
                $old = Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $squad -PathOverride $oldBin
                $old.ExitCode | Should -Be 0 -Because $old.Output
                $oldDecision = $old.Output | ConvertFrom-Json
                $oldDecision.permissionDecision | Should -Be 'deny'
                $oldDecision.permissionDecisionReason | Should -Match 'PowerShell 7\.4 or later'
                Test-Path -LiteralPath $sentinel | Should -BeTrue -Because 'a call that may be Squad-managed goes to pwsh'

                # With PowerShell 7.4 available, the entry returns the evaluator's decision unchanged. Compare
                # parsed fields: each pwsh process orders the keys of a plain hashtable differently.
                $direct = Invoke-HookRawOutput -Path $script:DispatchHookPs1 -Payload $squad
                $viaEntry = Invoke-WindowsHostRaw -Path $script:DispatchEntryPs1 -Payload $squad
                $viaEntry.ExitCode | Should -Be 0 -Because $viaEntry.Output
                $directDecision = $direct.Output | ConvertFrom-Json
                $passedThrough = $viaEntry.Output | ConvertFrom-Json
                $passedThrough.permissionDecision | Should -BeExactly $directDecision.permissionDecision
                $passedThrough.permissionDecisionReason | Should -BeExactly $directDecision.permissionDecisionReason
                $passedThrough.permissionDecision | Should -Be 'deny'
                $passedThrough.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            }

            It 'decides ownership before pwsh or node start in the Bash hooks' {
                if (-not $script:BashHooks) {
                    Set-ItResult -Skipped -Because 'The Bash hooks run on macOS and Linux hosts.'
                    return
                }
                $fx = New-ConnectionTestRepo
                $standalone = @(
                    New-SessionPayload -SessionId 'session-l1' -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' `
                        -ToolArgs $script:SessionReadArgs
                    New-SessionPayload -SessionId 'session-l1' -Cwd $fx.RepoRoot -ToolName 'task' `
                        -ToolArgs '{"agent_type":"general-purpose","prompt":"Summarize the notes."}'
                )
                $squad = New-SessionPayload -SessionId 'session-l2' -Cwd $fx.RepoRoot -ToolName 'task' `
                    -ToolArgs ([ordered]@{ agent_type = 'hve-squad:squad-backlog-executor'; prompt = 'Sync the backlog.' } | ConvertTo-Json -Compress)
                $invokeBash = {
                    param([string]$Path, [Collections.IDictionary]$Payload, [hashtable]$Environment)
                    $saved = @{}
                    foreach ($name in $Environment.Keys) {
                        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
                        [Environment]::SetEnvironmentVariable($name, $Environment[$name])
                    }
                    try {
                        $output = ($Payload | ConvertTo-Json -Depth 16 -Compress | & bash $Path) -join "`n"
                        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ([string]$output).Trim() }
                    }
                    finally {
                        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
                    }
                }

                # Neither runtime: no decision outside Squad, fail closed for a call that may be Squad-managed.
                $noRuntime = @{ HVE_SQUAD_HOOK_NO_PWSH = '1'; HVE_SQUAD_HOOK_NO_NODE = '1' }
                foreach ($payload in $standalone) {
                    (& $invokeBash $script:DispatchHookSh $payload $noRuntime).Output | Should -BeExactly '{}' -Because "no runtime: $($payload.toolName)"
                }
                $noRuntimeSquad = & $invokeBash $script:DispatchHookSh $squad $noRuntime
                ($noRuntimeSquad.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'neither pwsh nor node'
                (& $invokeBash $script:ImpactHookSh (New-SessionPayload -SessionId 'session-l1' -Cwd $fx.RepoRoot -ToolName 'bash' `
                        -ToolArgs '{"command":"rm -rf build"}') $noRuntime).Output | Should -BeExactly '{}'

                # The fallbacks read the session marker: mark session-l2 through the Node evaluator first.
                (& $invokeBash $script:DispatchHookSh $squad @{ HVE_SQUAD_HOOK_NO_PWSH = '1' }).ExitCode | Should -Be 0
                Test-Path -LiteralPath (Get-SessionMarkerPath -SessionId 'session-l2') -PathType Leaf | Should -BeTrue
                $markedRead = New-SessionPayload -SessionId 'session-l2' -Cwd $fx.RepoRoot -ToolName 'azure-devops-wit_get_query_results_by_id' `
                    -ToolArgs $script:SessionReadArgs
                ((& $invokeBash $script:DispatchHookSh $markedRead $noRuntime).Output | ConvertFrom-Json).permissionDecisionReason |
                    Should -Match 'neither pwsh nor node'
                $markedDelete = New-SessionPayload -SessionId 'session-l2' -Cwd $fx.RepoRoot -ToolName 'bash' -ToolArgs '{"command":"rm -rf build"}'
                $deleteDecision = (& $invokeBash $script:ImpactHookSh $markedDelete $noRuntime).Output | ConvertFrom-Json
                $deleteDecision.permissionDecision | Should -Be 'ask'
                $deleteDecision.permissionDecisionReason | Should -Match 'Node is unavailable'
                foreach ($case in @(
                        @{ Command = 'git -C . push origin HEAD'; Expected = 'ask' }
                        @{ Command = 'git status'; Expected = 'none' }
                    )) {
                    $payload = New-SessionPayload -SessionId 'session-l2' -Cwd $fx.RepoRoot -ToolName 'bash' `
                        -ToolArgs ([ordered]@{ command = $case.Command } | ConvertTo-Json -Compress)
                    $output = (& $invokeBash $script:ImpactHookSh $payload $noRuntime).Output
                    if ($case.Expected -eq 'none') { $output | Should -BeExactly '{}' -Because "no Node: $($case.Command)" }
                    else { ($output | ConvertFrom-Json).permissionDecision | Should -Be $case.Expected -Because "no Node: $($case.Command)" }
                }
                Set-SessionMarkerExpired -SessionId 'session-l2'
                (& $invokeBash $script:DispatchHookSh $markedRead $noRuntime).Output | Should -BeExactly '{}' -Because 'an expired marker'

                # A pwsh older than 7.4 on PATH never starts for a call outside Squad.
                $oldBin = Join-Path $TestDrive ('old-pwsh-bash-' + [guid]::NewGuid().ToString('N'))
                [void][IO.Directory]::CreateDirectory($oldBin)
                $sentinel = Join-Path $oldBin 'started.txt'
                $fake = Join-Path $oldBin 'pwsh'
                Set-Content -LiteralPath $fake -Encoding ascii -Value @('#!/bin/sh', ": > '$sentinel'", 'exit 1')
                & chmod +x $fake
                $oldPwsh = @{ HVE_SQUAD_HOOK_NO_PWSH = $null; HVE_SQUAD_HOOK_NO_NODE = $null; PATH = "$oldBin$([IO.Path]::PathSeparator)$env:PATH" }
                foreach ($payload in $standalone) {
                    (& $invokeBash $script:DispatchHookSh $payload $oldPwsh).Output | Should -BeExactly '{}' -Because "old pwsh: $($payload.toolName)"
                }
                Test-Path -LiteralPath $sentinel | Should -BeFalse -Because 'calls outside Squad never start pwsh'
                $oldSquad = & $invokeBash $script:DispatchHookSh $squad $oldPwsh
                ($oldSquad.Output | ConvertFrom-Json).permissionDecisionReason | Should -Match 'PowerShell 7\.4 or later'
                Test-Path -LiteralPath $sentinel | Should -BeTrue -Because 'a call that may be Squad-managed goes to pwsh'
            }

            It 'reads UTF-8 payloads and emits JSON when launched like a host (accented repository path)' {
                $repo = Join-Path $TestDrive ('d' + [char]0x00E9 + 'mo-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
                New-HostRepo -RepoRoot $repo

                $push = New-HostGatePayload -Cwd $repo -Command 'git push origin HEAD:refs/heads/test'
                $gate = Invoke-HostProcess -Path $script:ImpactHookPs1 -Payload $push
                $gate.ExitCode | Should -Be 0 -Because $gate.Output
                $decision = $gate.Output | ConvertFrom-Json
                $decision.permissionDecision | Should -Be 'ask' -Because $gate.Output
                $decision.permissionDecisionReason | Should -Match 'bindingId=gh-work'

                $write = New-SessionPayload -SessionId 'session-accent' -Cwd $repo -ToolName 'azure-devops-wit_create_work_item' `
                    -ToolArgs $script:SessionWriteArgs -AgentType 'hve-squad:squad-backlog-executor'
                $guard = Invoke-HostProcess -Path $script:DispatchEntryPs1 -Payload $write
                $guard.ExitCode | Should -Be 0 -Because $guard.Output
                ($guard.Output | ConvertFrom-Json).permissionDecisionReason |
                    Should -Match 'connection-isolation-unavailable' -Because 'the binding under the accented path was found'
            }

            It 'checks an explicit gh repository target when launched like a host' {
                $fx = New-ConnectionTestRepo
                New-HostRepo -RepoRoot $fx.RepoRoot
                foreach ($case in @(
                        @{ Option = '--repo=contoso/other'; Expected = 'deny' }
                        @{ Option = '-Rcontoso/other'; Expected = 'deny' }
                        @{ Option = '--repo=microsoft/hve-squad'; Expected = 'none' }
                    )) {
                    $payload = New-HostGatePayload -Cwd $fx.RepoRoot -Command "gh pr edit 355 $($case.Option) --body x"
                    $result = Invoke-HostProcess -Path $script:ImpactHookPs1 -Payload $payload
                    if ($case.Expected -eq 'none') {
                        $result.Output | Should -BeExactly '{}' -Because $case.Option
                        continue
                    }
                    $decision = $result.Output | ConvertFrom-Json
                    $decision.permissionDecision | Should -Be $case.Expected -Because "$($case.Option): $($result.Output)"
                    if ($case.Expected -eq 'deny') {
                        $decision.permissionDecisionReason | Should -Match 'connection-target-verification-failed' -Because $case.Option
                    }
                }
            }

            It 'keeps local git, gh, az and loopback commands free of bindings, and still stops real writes' {
                $unbound = New-ConnectionTestRepo
                New-HostRepo -RepoRoot $unbound.RepoRoot
                Remove-Item -LiteralPath (Join-Path $unbound.SquadRoot 'connections.json')
                $bound = New-ConnectionTestRepo
                New-HostRepo -RepoRoot $bound.RepoRoot
                Write-SquadConnectionsFile -RepoRoot $bound.RepoRoot -DestinationPath (Join-Path $bound.SquadRoot 'connections.json') `
                    -ExpectedScope 'squad' -Force -ConnectionsObject ([ordered]@{
                        schemaVersion = '1.0'; scope = 'squad'
                        bindings = @(
                            [ordered]@{
                                bindingId = 'gh-work'; provider = 'github'; serverId = 'github-mcp-server'
                                target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                                authRef = 'env:GH_TOKEN'; allowedRoles = @('*'); allowedOperations = @('write'); isolationMode = 'strict'
                            }
                            [ordered]@{
                                bindingId = 'az-dev'; provider = 'azure'; serverId = 'azure'
                                target = [ordered]@{ tenantId = 'contoso.onmicrosoft.com'; subscriptionId = '00000000-0000-0000-0000-000000000002' }
                                authRef = 'workload-identity:dev'; allowedRoles = @('*'); allowedOperations = @('read', 'write'); isolationMode = 'strict'
                            }
                        )
                    }) | Out-Null

                $cases = @(
                    foreach ($command in @(
                            'git commit -m "fix push urls"'
                            'git stash push -m wip'
                            'git -C . merge-base origin/main HEAD'
                            'gh --version'
                            'gh search issues hooks --repo microsoft/hve-squad'
                            'cd infra && az bicep build --file main.bicep'
                            'curl -X POST http://localhost:3000/api -d x'
                            "gh api graphql -f query='query { viewer { login } }'"
                        )) { @{ Repo = $unbound; Command = $command; Expected = 'none' } }
                    foreach ($command in @(
                            'git -C . push origin HEAD'
                            'git lfs push origin main'
                            'gh release create v1 --notes "run gh config set first"'
                            'curl -X POST http://localhost.example.com/api -d x'
                            "gh api graphql -f query='mutation { x }'"
                        )) { @{ Repo = $unbound; Command = $command; Expected = 'deny' } }
                    foreach ($command in @('az account show', 'az bicep build --file main.bicep', 'git restore --staged README.md')) {
                        @{ Repo = $bound; Command = $command; Expected = 'none' }
                    }
                    # An approval relay comment needs an approval binding, not the work binding.
                    @{ Repo = $bound; Command = 'gh issue comment 1 --body "/approve" --repo microsoft/hve-squad'; Expected = 'deny' }
                )
                foreach ($case in $cases) {
                    $payload = New-HostGatePayload -Cwd $case.Repo.RepoRoot -Command $case.Command
                    $results = @(Invoke-HostProcess -Path $script:ImpactHookPs1 -Payload $payload)
                    if ($script:BashHooks) { $results += Invoke-HookRawOutput -Path $script:ImpactHookSh -Payload $payload -Bash }
                    foreach ($result in $results) {
                        if ($case.Expected -eq 'none') {
                            $result.Output | Should -BeExactly '{}' -Because $case.Command
                            continue
                        }
                        ($result.Output | ConvertFrom-Json).permissionDecision |
                            Should -Be $case.Expected -Because "$($case.Command): $($result.Output)"
                    }
                }
            }

            It 'sends exact strict bindings to the normal approval flow for shell commands, without isolation proof' {
                $fx = New-ConnectionTestRepo
                New-HostRepo -RepoRoot $fx.RepoRoot
                $cases = @(
                    @{ Command = 'git push origin HEAD:refs/heads/test'; Expected = 'ask' }
                    @{ Command = 'gh pr create --title x --body y'; Expected = 'none' }
                    @{ Command = 'gh pr view 410'; Expected = 'none' }
                    @{ Command = 'gh pr view 410 --repo contoso/other'; Expected = 'none' }
                    @{ Command = 'gh api user'; Expected = 'none' }
                    @{ Command = 'gh issue create --repo contoso/other --title x'; Expected = 'deny' }
                )
                foreach ($case in $cases) {
                    # Hosts send no hostIsolationCapabilities.
                    $payload = [ordered]@{
                        cwd = $fx.RepoRoot; squadManaged = $true; toolName = 'bash'
                        toolArgs = [ordered]@{ command = $case.Command }
                    }
                    $results = @(Invoke-HostProcess -Path $script:ImpactHookPs1 -Payload $payload)
                    if ($script:BashHooks) { $results += Invoke-HookRawOutput -Path $script:ImpactHookSh -Payload $payload -Bash }
                    foreach ($result in $results) {
                        if ($case.Expected -eq 'none') {
                            $result.Output | Should -BeExactly '{}' -Because $case.Command
                            continue
                        }
                        $decision = $result.Output | ConvertFrom-Json
                        $decision.permissionDecision | Should -Be $case.Expected -Because "$($case.Command): $($result.Output)"
                        if ($case.Expected -eq 'deny') {
                            $decision.permissionDecisionReason | Should -Match 'connection-target-verification-failed' -Because $case.Command
                        }
                    }
                }
            }

            It 'role-checks Squad subagents through the team roster, and never the root conversation' {
                $fx = New-ConnectionTestRepo
                New-HostRepo -RepoRoot $fx.RepoRoot
                $path = Join-Path $fx.SquadRoot 'connections.json'
                $document = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
                foreach ($binding in $document.bindings) { $binding.allowedRoles = @('developer') }
                $document.bindings[1].allowedOperations = @('read')
                $document.bindings[1].isolationMode = 'legacy-single-target'
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath $path -ExpectedScope 'squad' -Force `
                    -ConnectionsObject $document | Out-Null
                @(
                    '| Role | Member Name | Agent Name (Primary) | Alternate Agents |'
                    '|---|---|---|---|'
                    '| developer | Gamma | Squad Implementor | — |'
                    '| developer | Epsilon | Security Planner | — |'
                    '| tester | Delta | Squad Reviewer | — |'
                ) | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'team.md') -Encoding utf8NoBOM

                $blocked = 'connection-binding-unauthorized-role'
                foreach ($case in @(
                        @{ Agent = ''; Push = 'ask'; Read = 'none'; Reason = '' }
                        @{ Agent = 'hve-squad:squad-implementor'; Push = 'ask'; Read = 'none'; Reason = '' }
                        @{ Agent = 'hve-squad:squad-security'; Push = 'ask'; Read = 'none'; Reason = '' }
                        @{ Agent = 'hve-squad:squad-reviewer'; Push = 'deny'; Read = 'deny'; Reason = $blocked }
                    )) {
                    $push = [ordered]@{
                        cwd = $fx.RepoRoot; squadManaged = $true
                        toolName = 'bash'; toolArgs = [ordered]@{ command = 'git push origin HEAD:refs/heads/test' }
                    }
                    $read = [ordered]@{
                        cwd = $fx.RepoRoot; squadManaged = $true
                        toolName = 'azure-devops-wit_get_query_results_by_id'
                        toolArgs = [ordered]@{ project = 'Platform Board'; id = 'query-1' }
                    }
                    if ($case.Agent) {
                        foreach ($payload in $push, $read) { $payload.agentId = 'agent-1'; $payload.agentType = $case.Agent }
                    }
                    Assert-SessionDecision -Hook impact -Payload $push -Decision $case.Push -Reason $case.Reason `
                        -Because "push by '$($case.Agent)'"
                    Assert-SessionDecision -Hook dispatch -Payload $read -Decision $case.Read -Reason $case.Reason `
                        -Because "ADO read by '$($case.Agent)'"
                }
            }

            It 'validates connections.json in pwsh from Windows PowerShell, and still decides without pwsh' {
                if (-not $IsWindows) {
                    Set-ItResult -Skipped -Because 'Only Windows hosts run the gate under Windows PowerShell.'
                    return
                }
                $fx = New-ConnectionTestRepo
                New-HostRepo -RepoRoot $fx.RepoRoot
                # Only the canonical validator rejects this bindingId format.
                $path = Join-Path $fx.SquadRoot 'connections.json'
                (Get-Content -LiteralPath $path -Raw) -replace '"gh-work"', '"GH_Work"' | Set-Content -LiteralPath $path -Encoding utf8NoBOM
                $push = New-HostGatePayload -Cwd $fx.RepoRoot -Command 'git push origin HEAD:refs/heads/test'

                $withPwsh = (Invoke-HostProcess -Path $script:ImpactHookPs1 -Payload $push).Output | ConvertFrom-Json
                $withPwsh.permissionDecisionReason | Should -Match 'connection-schema-invalid'

                $emptyBin = Join-Path $TestDrive ('no-pwsh-gate-' + [guid]::NewGuid().ToString('N'))
                [void][IO.Directory]::CreateDirectory($emptyBin)
                $withoutPwsh = Invoke-HostProcess -Path $script:ImpactHookPs1 -Payload $push -PathOverride $emptyBin
                ($withoutPwsh.Output | ConvertFrom-Json).permissionDecision | Should -Be 'ask' -Because $withoutPwsh.Output
            }
        }
}

BeforeAll {
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).ProviderPath
    if ($SourceRoot) {
        $script:SkillRoot = Join-Path $SourceRoot 'squad-src/.github/skills/squad'
    }
    elseif ($PackageRoot) {
        Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
        $script:SkillRoot = (Get-SquadPackageModel -PackageRoot $PackageRoot).SquadSkillRoot
    }
    else {
        $script:SkillRoot = Join-Path $script:RepoRoot 'squad-src/.github/skills/squad'
    }
    $script:ScriptsRoot = Join-Path $script:SkillRoot 'scripts'
    $script:AgentSourceRoot = if ($PackageRoot) { Join-Path $PackageRoot '.github/agents' }
    else { Join-Path $(if ($SourceRoot) { $SourceRoot } else { $script:RepoRoot }) 'squad-src/.github/agents' }
    Import-Module (Join-Path $script:ScriptsRoot 'SquadConnectionBinding.psm1') -Force
    Import-Module (Join-Path $script:ScriptsRoot 'SquadProviderAdapter.psm1') -Force
    Import-Module (Join-Path $script:ScriptsRoot 'SquadCoordinator.psm1') -Force
    function New-ConnectionTestRepo {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory($squad)
        return [pscustomobject]@{ RepoRoot = $repo; SquadRoot = $squad }
    }
    function New-InitializedConnectionTestRepo {
        param([string[]]$Roles = @('researcher', 'lead', 'developer', 'tester', 'backlog-executor', 'deployer', 'scribe'))
        $fx = New-ConnectionTestRepo
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot '.github/agents'))
        Copy-Item -LiteralPath $script:AgentSourceRoot -Destination (Join-Path $fx.RepoRoot '.github') -Recurse -Force
        $choicesPath = Join-Path $fx.RepoRoot 'choices.json'
        $payloadPath = Join-Path $fx.RepoRoot 'init-payload.json'
        [ordered]@{
            confirmed = $true
            squadRoot = '.copilot-tracking/squad'
            runId = 'connection-regression'
            profile = 'custom'
            roles = $Roles
            modelRouting = 'off'
            naming = 'aliases'
            notify = @{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = 'claude-sonnet-5.5'
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $choicesPath -Encoding utf8NoBOM
        $prepared = & pwsh -NoProfile -File (Join-Path $script:ScriptsRoot 'Get-SquadInitContext.ps1') -RepoRoot $fx.RepoRoot -ChoicesPath $choicesPath -PayloadPath $payloadPath 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $prepared
        $initialized = & pwsh -NoProfile -File (Join-Path $script:ScriptsRoot 'Initialize-Squad.ps1') -RepoRoot $fx.RepoRoot -PayloadPath $payloadPath -Direct 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $initialized
        $fx
    }
}

Describe 'Closed 1.0 connections.json schema and secret guard (FR-001, FR-003, NFR-001, NFR-003)' {
    It 'accepts valid 1.0 bindings across all supported providers' {
        $fx = New-ConnectionTestRepo
        $doc = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-primary'
                    provider          = 'azure-devops'
                    serverId          = 'ado-primary'
                    status            = 'active'
                    target            = [ordered]@{
                        organization = 'contoso-org'
                        project      = 'Platform'
                        tenant       = '11111111-2222-3333-4444-555555555555'
                        repository   = 'platform-api'
                    }
                    authRef           = 'env:ADO_PAT_PLATFORM'
                    allowedRoles      = @('backlog-executor', 'lead')
                    allowedConnectors = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
                [ordered]@{
                    bindingId         = 'gh-primary'
                    provider          = 'github'
                    serverId          = 'github-primary'
                    target            = [ordered]@{
                        host       = 'github.com'
                        account    = 'microsoft'
                        repository = 'hve-squad'
                        purpose    = 'work'
                    }
                    authRef           = 'env:GH_TOKEN_SQUAD'
                    allowedRoles      = @('*')
                    allowedOperations = @('read', 'write', 'approve', 'notify')
                    isolationMode     = 'strict'
                }
                [ordered]@{
                    bindingId         = 'jira-primary'
                    provider          = 'jira'
                    serverId          = 'jira-primary'
                    target            = [ordered]@{ site = 'contoso.atlassian.net'; projectKey = 'PLAT' }
                    authRef           = 'env:JIRA_API_TOKEN'
                    allowedRoles      = @('backlog-executor')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
                [ordered]@{
                    bindingId         = 'azure-sub'
                    provider          = 'azure'
                    serverId          = 'azure-sub'
                    target            = [ordered]@{
                        tenantId       = '11111111-2222-3333-4444-555555555555'
                        subscriptionId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
                        resourceGroup  = 'rg-platform'
                    }
                    authRef           = 'env:AZURE_CLIENT_ID'
                    allowedRoles      = @('deployer', 'azure-diagnose', 'asbuilt-author')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
                [ordered]@{
                    bindingId         = 'teams-notify'
                    provider          = 'webhook'
                    serverId          = 'teams-notify'
                    target            = [ordered]@{ endpointHost = 'hooks.contoso.example'; channelId = 'ops'; purpose = 'notify' }
                    authRef           = 'env:TEAMS_WEBHOOK_REF'
                    allowedRoles      = @('*')
                    allowedOperations = @('notify')
                    isolationMode     = 'strict'
                }
                [ordered]@{
                    bindingId         = 'squad-mcp'
                    provider          = 'generic-mcp'
                    serverId          = 'hve-squad'
                    target            = [ordered]@{ serverName = 'hve-squad'; endpointNamespace = 'local-squad'; targetScope = 'squad' }
                    authRef           = 'host-Prompt:hve-squad'
                    allowedRoles      = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
                [ordered]@{
                    bindingId         = 'mock-ref'
                    provider          = 'reference-mock'
                    serverId          = 'mock-ref'
                    target            = [ordered]@{ namespace = 'unit-test'; targetId = 'alpha' }
                    authRef           = 'env:MOCK_REF'
                    allowedRoles      = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
            defaultBindings = [ordered]@{
                roles = [ordered]@{
                    'backlog-executor' = 'ado-primary'
                }
                providers = [ordered]@{
                    'azure-devops' = 'ado-primary'
                    'github'       = 'gh-primary'
                    'webhook'      = 'teams-notify'
                }
            }
        }
        $json = $doc | ConvertTo-Json -Depth 10
        $res = Test-SquadConnectionBindingSchema -JsonText $json -RepoRoot $fx.RepoRoot -ExpectedScope 'squad'
        $res.valid | Should -BeTrue -Because ($res.errors -join '; ')
        $res.reasonCode | Should -Be 'ok'
        $res.bindings.Count | Should -Be 7
    }

    It 'rejects duplicate JSON keys and unknown schema properties with connection-binding-invalid-schema' {
        $fx = New-ConnectionTestRepo
        $dupJson = '{"schemaVersion":"1.0","scope":"squad","scope":"workspace","bindings":[]}'
        $dupRes = Test-SquadConnectionBindingSchema -JsonText $dupJson -RepoRoot $fx.RepoRoot
        $dupRes.valid | Should -BeFalse
        $dupRes.reasonCode | Should -Be 'connection-binding-invalid-schema'

        $unknownPropJson = '{"schemaVersion":"1.0","scope":"squad","unexpectedField":true,"bindings":[]}'
        $unkRes = Test-SquadConnectionBindingSchema -JsonText $unknownPropJson -RepoRoot $fx.RepoRoot
        $unkRes.valid | Should -BeFalse
        $unkRes.reasonCode | Should -Be 'connection-binding-invalid-schema'
    }

    It 'rejects raw secrets, tokens, userinfo URLs, and command substitutions without echoing secret values' {
        $fx = New-ConnectionTestRepo
        $fakePat = 'ghp_1234567890abcdefghijklmnopqrstuvwx'
        $secretJson = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'bad-secret'
                    provider          = 'github'
                    serverId          = 'gh-bad'
                    target            = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef           = $fakePat
                    allowedRoles      = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        } | ConvertTo-Json -Depth 10
        $res = Test-SquadConnectionBindingSchema -JsonText $secretJson -RepoRoot $fx.RepoRoot
        $res.valid | Should -BeFalse
        $res.reasonCode | Should -Be 'connection-binding-secret-rejected'
        ($res.errors -join ' ') | Should -Not -Match ([regex]::Escape($fakePat))

        $redacted = ConvertTo-SquadRedactedText -Text "Header Authorization: Bearer $fakePat and https://user:supersecret@dev.azure.com/contoso"
        $redacted | Should -Not -Match ([regex]::Escape($fakePat))
        $redacted | Should -Not -Match 'supersecret'
    }

    It 'rejects path traversal in target properties' {
        $fx = New-ConnectionTestRepo
        $traversalJson = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'escaped-mcp'
                    provider          = 'generic-mcp'
                    serverId          = 'hve-squad'
                    target            = [ordered]@{ serverName = 'hve-squad'; endpointNamespace = 'local'; targetScope = '../../outside-repo' }
                    authRef           = 'env:SAFE_REF'
                    allowedRoles      = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        } | ConvertTo-Json -Depth 10
        $res = Test-SquadConnectionBindingSchema -JsonText $traversalJson -RepoRoot $fx.RepoRoot
        $res.valid | Should -BeFalse
        $res.reasonCode | Should -Be 'connection-binding-invalid-schema'
    }
}

Describe 'Six-level scope precedence and fail-closed non-descent (FR-002, FR-003, architect C-01)' {
    It 'resolves member over squad over workspace and never descends when a higher scope fails' {
        $fx = New-ConnectionTestRepo
        $memberRoot = Join-Path $fx.SquadRoot 'members/alpha'
        [void][IO.Directory]::CreateDirectory($memberRoot)

        $wsConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'workspace'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-ws'
                    provider          = 'azure-devops'
                    serverId          = 'ado-ws'
                    target            = [ordered]@{ organization = 'ws-org'; project = 'WsProj' }
                    authRef           = 'env:ADO_WS_TOKEN'
                    allowedRoles      = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'workspace-connections.json') -ConnectionsObject $wsConn -ExpectedScope 'workspace' | Out-Null

        $sqConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-sq'
                    provider          = 'azure-devops'
                    serverId          = 'ado-sq'
                    target            = [ordered]@{ organization = 'sq-org'; project = 'SqProj' }
                    authRef           = 'env:ADO_SQ_TOKEN'
                    allowedRoles      = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $sqConn -ExpectedScope 'squad' | Out-Null

        $memConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-mem'
                    provider          = 'azure-devops'
                    serverId          = 'ado-mem'
                    target            = [ordered]@{ organization = 'mem-org'; project = 'MemProj' }
                    authRef           = 'env:ADO_MEM_TOKEN'
                    allowedRoles      = @('backlog-executor')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberRoot 'connections.json') -ConnectionsObject $memConn -ExpectedScope 'member' | Out-Null

        # Read by backlog-executor resolves member scope
        $resMember = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/alpha' -MemberName 'alpha' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read'
        $resMember.status | Should -Be 'resolved'
        $resMember.sourceScope | Should -Be 'member'
        $resMember.binding.bindingId | Should -Be 'ado-mem'

        # Write by backlog-executor fails closed at member scope (does NOT descend to squad or workspace where write is allowed)
        $resWrite = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/alpha' -MemberName 'alpha' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'write'
        $resWrite.status | Should -Be 'blocked'
        $resWrite.reasonCode | Should -Be 'connection-binding-unauthorized-operation'

        # Role 'deployer' fails closed at member scope (does NOT descend to squad or workspace)
        $resRole = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/alpha' -MemberName 'alpha' -Role 'deployer' -Provider 'azure-devops' -Operation 'read'
        $resRole.status | Should -Be 'blocked'
        $resRole.reasonCode | Should -Be 'connection-binding-unauthorized-role'
    }

    It 'rejects request-override from untrusted unattended-data source or sibling member scope (architect C-01)' {
        $fx = New-ConnectionTestRepo
        $sqConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-sq'
                    provider          = 'azure-devops'
                    serverId          = 'ado-sq'
                    target            = [ordered]@{ organization = 'sq-org'; project = 'SqProj' }
                    authRef           = 'env:ADO_SQ_TOKEN'
                    allowedRoles      = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $sqConn -ExpectedScope 'squad' | Out-Null

        $untrusted = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -RequestedConnectionBinding 'ado-sq' -OverrideSource 'unattended-data'
        $untrusted.status | Should -Be 'blocked'
        $untrusted.reasonCode | Should -Be 'connection-binding-unauthorized-role'

        $trusted = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -RequestedConnectionBinding 'ado-sq' -OverrideSource 'interactive'
        $trusted.status | Should -Be 'resolved'
        $trusted.scope | Should -Be 'request-override'
        $trusted.binding.bindingId | Should -Be 'ado-sq'
    }

    It 'derives deterministic host session scope when -SessionId is omitted and preserves legacy-default single-target read compatibility' {
        $fx = New-ConnectionTestRepo
        $legacyTarget = @{ organization = 'legacy-org'; project = 'LegacyProj' }
        $res1 = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -LegacyTargetStatus 'single-verified' -LegacyTarget $legacyTarget -LegacyAuthRef 'host-ambient-legacy'
        $res2 = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -LegacyTargetStatus 'single-verified' -LegacyTarget $legacyTarget -LegacyAuthRef 'host-ambient-legacy'
        $res1.status | Should -Be 'resolved'
        $res1.scope | Should -Be 'legacy-default'
        $res1.warningCode | Should -Be 'warn:legacy-unisolated-single-target'
        $res1.snapshot.sessionId | Should -Match '^session-host-[0-9a-f]{16}$'
        $res1.snapshot.snapshotHash | Should -Be $res2.snapshot.snapshotHash
        $res1.snapshot.dispatchIdentityDigest | Should -Be $res2.snapshot.dispatchIdentityDigest

        # Multi-target legacy candidates fail closed with legacy-target-ambiguous
        $resMulti = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -LegacyTargetStatus 'ambiguous'
        $resMulti.status | Should -Be 'blocked'
        $resMulti.reasonCode | Should -Be 'legacy-target-ambiguous'
    }
}

Describe 'Provider Adapter Contract and Azure DevOps Conformance (FR-005, FR-006, FR-007, architect C-02, C-05)' {
    It 'keeps fingerprint, namespace, snapshot, and dispatch hashes on cross-platform golden vectors' {
        $target = [ordered]@{
            tenant = '11111111-2222-3333-4444-555555555555'
            project = 'Platform'
            organization = 'contoso-vector'
        }
        $targetFingerprint = Get-SquadConnectionTargetFingerprint `
            -Provider 'azure-devops' -ServerId 'ado-vector' -Target $target
        $authRefDigest = Get-SquadConnectionAuthRefDigest `
            -Provider 'azure-devops' -AuthRef 'env:ADO_VECTOR'
        $targetFingerprint | Should -Be 'sha256:3211fce2066d07db3ca7fce31bf89968f15feaf5bdcc1d001318cb366f3a89e0'
        $authRefDigest | Should -Be 'sha256:8767ae9a36cd44ecc7f0757a067128f819d2ce041ad75dd2a54ea944e18b1ef2'
        $workspaceDigest = 'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
        $namespace = Get-SquadConnectionNamespaceKey `
            -SessionId 'session-vector' -WorkspaceRootDigest $workspaceDigest `
            -SquadRootRel '.copilot-tracking/squad/members/vector' -MemberName 'vector' `
            -BindingId 'ado-vector' -TargetFingerprint $targetFingerprint -AuthRefDigest $authRefDigest
        $namespace.namespaceKey | Should -Be 'ns-26a179637b321d79'
        $namespace.namespaceDigest | Should -Be 'sha256:26a179637b321d79fa491bf7695d3a952217717578dce8058b4711cb6fc314a0'
        $core = [ordered]@{
            schemaVersion = '1.0'; bindingId = 'ado-vector'; provider = 'azure-devops'; serverId = 'ado-vector'
            scope = 'member'; target = $target; targetFingerprint = $targetFingerprint
            authRef = 'env:ADO_VECTOR'; authRefDigest = $authRefDigest
            allowedRoles = @('backlog-executor'); allowedConnectors = @('vector-connector')
            allowedOperations = @('read', 'write'); isolationMode = 'strict'
            sessionId = 'session-vector'; workspaceRootDigest = $workspaceDigest
            squadRootRel = '.copilot-tracking/squad/members/vector'; memberName = 'vector'
            namespaceKey = $namespace.namespaceKey
        }
        $snapshotHash = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $core)
        $snapshotHash | Should -Be 'sha256:991654fb5bb8ad34dd2f4c5352f5d0a15f16c6c68e293555ba5c5aa4ab4ce0a9'
        $dispatchDigest = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
                    snapshotHash = $snapshotHash; role = 'backlog-executor'; stage = 'implement'
                    capability = 'tracker-write'; operation = 'write'; connectorId = 'vector-connector'
                }))
        $dispatchDigest | Should -Be 'sha256:e065fbae84a5115546f42f9b863ce0512cfdebb180301bc8faeebcf2fd7e01ee'

        $fx = New-ConnectionTestRepo
        $binding = [ordered]@{
            bindingId = 'ado-vector'; provider = 'azure-devops'; serverId = 'ado-vector'; target = $target
            authRef = 'env:ADO_VECTOR'; allowedRoles = @('backlog-executor')
            allowedConnectors = @('vector-connector'); allowedOperations = @('read', 'write')
            isolationMode = 'strict'
        }
        $separator = [IO.Path]::DirectorySeparatorChar
        $aliasRoots = @($fx.RepoRoot, "$($fx.RepoRoot)$separator.", "$($fx.RepoRoot)$separator")
        $aliasHashes = @($aliasRoots | ForEach-Object {
                (New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'member' -RepoRoot $_ `
                    -SquadRoot '.copilot-tracking/squad/members/vector' -MemberName 'vector' `
                    -SessionId 'session-vector' -Role 'backlog-executor' -Stage 'implement' `
                    -Capability 'tracker-write' -Operation 'write' -ConnectorId 'vector-connector').snapshotHash
            } | Select-Object -Unique)
        $aliasHashes | Should -HaveCount 1
    }

    It 'separates scriptEnforced vs hostRuntimeRequired capabilities and fails closed on strict unisolated hosts' {
        $fx = New-ConnectionTestRepo
        $caps = Get-SquadProviderAdapterCapabilities -Provider 'azure-devops'
        $caps.scriptEnforced.targetSchemaValidation | Should -BeTrue
        $caps.hostRuntimeRequired.perNamespaceProcessLaunch | Should -BeTrue

        $strictBinding = [ordered]@{
            bindingId         = 'ado-strict'
            provider          = 'azure-devops'
            serverId          = 'ado-strict'
            target            = [ordered]@{ organization = 'contoso'; project = 'Core' }
            authRef           = 'env:ADO_STRICT_PAT'
            allowedRoles      = @('*')
            allowedConnectors = @('*')
            allowedOperations = @('read', 'write')
            isolationMode     = 'strict'
        }
        $snap = New-SquadConnectionDispatchSnapshot -Binding $strictBinding -Scope 'squad' -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad'
        $checkFail = Assert-SquadConnectionIsolationCapability -Snapshot $snap -Operation 'write'
        $checkFail.status | Should -Be 'blocked'
        $checkFail.reasonCode | Should -Be 'connection-isolation-unavailable'

        $checkPass = Assert-SquadConnectionIsolationCapability -Snapshot $snap -Operation 'write' -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth
        $checkPass.status | Should -Be 'ok'
        $checkPass.reasonCode | Should -Be 'ok'
    }

    It 'enforces ADO organization/project/tenant/domain pinning and blocks cross-project or unauthorized write invocations' {
        $fx = New-ConnectionTestRepo
        $binding = [ordered]@{
            bindingId         = 'ado-read-only'
            provider          = 'azure-devops'
            serverId          = 'ado-read-only'
            target            = [ordered]@{
                organization = 'contoso-org'
                project      = 'ProjectAlpha'
                tenant       = '11111111-2222-3333-4444-555555555555'
            }
            authRef           = 'env:ADO_ALPHA_PAT'
            allowedRoles      = @('backlog-executor')
            allowedConnectors = @()
            allowedOperations = @('read')
            isolationMode     = 'strict'
        }
        $snap = New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'squad' -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad'
        $launch = New-SquadIsolatedLaunchSpec -Snapshot $snap -LeaseRoot (Join-Path $TestDrive 'ado-launch')
        $launch.status | Should -Be 'ok'
        @($launch.launchSpec.args) | Should -Contain '@azure-devops/mcp'
        @($launch.launchSpec.args) | Should -Contain 'contoso-org'
        $tenantIndex = [Array]::IndexOf([object[]]$launch.launchSpec.args, '--tenant')
        $tenantIndex | Should -BeGreaterOrEqual 0
        $launch.launchSpec.args[$tenantIndex + 1] | Should -Be '11111111-2222-3333-4444-555555555555'
        $domainsIndex = [Array]::IndexOf([object[]]$launch.launchSpec.args, '--domains')
        $domainsIndex | Should -BeGreaterOrEqual 0
        @($launch.launchSpec.args[($domainsIndex + 1)..($launch.launchSpec.args.Count - 1)]) |
            Should -Be @('core', 'work', 'work-items')

        # Allowed read invocation against ProjectAlpha
        $okRead = Test-SquadProviderInvocation -Snapshot $snap -ToolName 'azure-devops-wit_work_item' -ToolParameters @{ organization = 'contoso-org'; project = 'ProjectAlpha' } -Operation 'read'
        $okRead.status | Should -Be 'ok'
        $okRead.reasonCode | Should -Be 'ok'

        # Write tool invocation blocked by read-only allowedOperations
        $denyWrite = Test-SquadProviderInvocation -Snapshot $snap -ToolName 'azure-devops-wit_work_item_write' -ToolParameters @{ organization = 'contoso-org'; project = 'ProjectAlpha' } -Operation 'write'
        $denyWrite.status | Should -Be 'blocked'
        $denyWrite.reasonCode | Should -Be 'connection-binding-unauthorized-operation'

        # Cross-project read invocation blocked by target verification
        $denyProject = Test-SquadProviderInvocation -Snapshot $snap -ToolName 'azure-devops-wit_work_item' -ToolParameters @{ organization = 'contoso-org'; project = 'ProjectBeta' } -Operation 'read'
        $denyProject.status | Should -Be 'blocked'
        $denyProject.reasonCode | Should -Be 'connection-target-verification-failed'

        $wrongTenant = Test-SquadProviderTargetContext -Snapshot $snap -ProbedTarget @{
            organization = 'contoso-org'; project = 'ProjectAlpha'
            tenant = '99999999-8888-7777-6666-555555555555'
        }
        $wrongTenant.status | Should -Be 'blocked'
        $wrongTenant.reasonCode | Should -Be 'connection-target-verification-failed'
    }

    It 'launches same-alias ADO host processes with isolated targets and credentials and preserves a stable restart namespace' {
        $fx = New-ConnectionTestRepo
        $mcpTemplate = Get-Content -LiteralPath (Join-Path $script:SkillRoot 'mcp.template.json') -Raw
        $mcpTemplate | Should -Match 'launch-isolated-host'
        $mcpTemplate | Should -Match '"-ServerAlias"'
        $leaseRoot = Join-Path $TestDrive ("mcp-host-leases-" + [guid]::NewGuid().ToString('N'))
        $receiptRoot = Join-Path $TestDrive ("mcp-host-receipts-" + [guid]::NewGuid().ToString('N'))
        $fakeRoot = Join-Path $TestDrive ("fake-npx-" + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($leaseRoot)
        [void][IO.Directory]::CreateDirectory($receiptRoot)
        [void][IO.Directory]::CreateDirectory($fakeRoot)

        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') `
            -ConnectionsObject ([ordered]@{
                schemaVersion = '1.0'
                scope = 'squad'
                bindings = @(
                    [ordered]@{
                        bindingId = 'ado-alpha'; provider = 'azure-devops'; serverId = 'shared-ado-alias'
                        target = [ordered]@{ organization = 'contoso-alpha'; project = 'AlphaProject' }
                        authRef = 'env:ADO_HOST_ALPHA_TOKEN'; allowedRoles = @('backlog-executor')
                        allowedConnectors = @('*'); allowedOperations = @('read', 'write')
                        isolationMode = 'strict'
                    },
                    [ordered]@{
                        bindingId = 'ado-beta'; provider = 'azure-devops'; serverId = 'shared-ado-alias'
                        target = [ordered]@{ organization = 'contoso-beta'; project = 'BetaProject' }
                        authRef = 'env:ADO_HOST_BETA_TOKEN'; allowedRoles = @('backlog-executor')
                        allowedConnectors = @('*'); allowedOperations = @('read', 'write')
                        isolationMode = 'strict'
                    }
                )
            }) -ExpectedScope 'squad' -Force | Out-Null

        $fakeNode = Join-Path $fakeRoot 'fake-npx.js'
        @'
const fs = require('fs');
const path = require('path');
const root = process.env.HVE_SQUAD_TEST_RECEIPT_ROOT;
const session = process.env.HVE_SQUAD_SESSION_ID;
fs.mkdirSync(root, { recursive: true });
fs.writeFileSync(path.join(root, `${session}.json`), JSON.stringify({
  pid: process.pid,
  session,
  serverAlias: process.env.HVE_SQUAD_MCP_SERVER_ALIAS,
  bindingId: process.env.HVE_SQUAD_CONNECTION_BINDING,
  namespaceKey: process.env.HVE_SQUAD_NAMESPACE_KEY,
  targetFingerprint: process.env.HVE_SQUAD_TARGET_FINGERPRINT,
  authRefDigest: process.env.HVE_SQUAD_AUTH_REF_DIGEST,
  azureConfigDir: process.env.AZURE_CONFIG_DIR,
  alphaToken: process.env.ADO_HOST_ALPHA_TOKEN || null,
  betaToken: process.env.ADO_HOST_BETA_TOKEN || null,
  args: process.argv.slice(2)
}), 'utf8');
const stopPath = path.join(root, `${session}.stop`);
setInterval(() => {
  if (fs.existsSync(stopPath)) {
    fs.unlinkSync(stopPath);
    process.exit(0);
  }
}, 50);
'@ | Set-Content -LiteralPath $fakeNode -Encoding utf8NoBOM
        if ($IsWindows) {
            Set-Content -LiteralPath (Join-Path $fakeRoot 'npx.cmd') -Encoding ascii -Value @'
@echo off
node "%HVE_SQUAD_FAKE_NPX_SCRIPT%" %*
'@
        }
        else {
            $fakeExecutable = Join-Path $fakeRoot 'npx'
            "#!/usr/bin/env node`n" + (Get-Content -LiteralPath $fakeNode -Raw) |
                Set-Content -LiteralPath $fakeExecutable -Encoding utf8NoBOM
            & chmod 700 $fakeExecutable
            $LASTEXITCODE | Should -Be 0
        }

        $adapter = Join-Path $script:ScriptsRoot 'Invoke-SquadProviderAdapter.ps1'
        $pwshPath = (Get-Process -Id $PID).Path
        $oldPath = $env:PATH
        $oldAlpha = $env:ADO_HOST_ALPHA_TOKEN
        $oldBeta = $env:ADO_HOST_BETA_TOKEN
        $oldFake = $env:HVE_SQUAD_FAKE_NPX_SCRIPT
        $oldReceipts = $env:HVE_SQUAD_TEST_RECEIPT_ROOT
        $processes = [System.Collections.Generic.List[Diagnostics.Process]]::new()
        function Start-HostLocal {
            param([string]$BindingId, [string]$SessionId)
            $stdout = Join-Path $receiptRoot "$SessionId.out"
            $stderr = Join-Path $receiptRoot "$SessionId.err"
            $proc = Start-Process -FilePath $pwshPath -ArgumentList @(
                '-NoProfile', '-File', $adapter,
                '-Action', 'launch-isolated-host',
                '-Provider', 'azure-devops',
                '-RepoRoot', $fx.RepoRoot,
                '-SquadRoot', '.copilot-tracking/squad',
                '-ConnectionBindingId', $BindingId,
                '-ServerAlias', 'shared-ado-alias',
                '-SessionId', $SessionId,
                '-Role', 'backlog-executor',
                '-Operation', 'read',
                '-LeaseRoot', $leaseRoot,
                '-LeaseTtlSeconds', '120'
            ) -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
            $processes.Add($proc)
            $proc
        }
        function Wait-ReceiptLocal {
            param([Diagnostics.Process]$Process, [string]$SessionId)
            $receiptPath = Join-Path $receiptRoot "$SessionId.json"
            $deadline = [DateTime]::UtcNow.AddSeconds(15)
            while (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) {
                if ([DateTime]::UtcNow -ge $deadline -or $Process.HasExited) {
                    $errPath = Join-Path $receiptRoot "$SessionId.err"
                    $err = if (Test-Path -LiteralPath $errPath -PathType Leaf) { Get-Content -LiteralPath $errPath -Raw } else { '' }
                    throw "MCP host '$SessionId' did not start. $err"
                }
                Start-Sleep -Milliseconds 100
            }
            Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json
        }

        try {
            $env:PATH = "$fakeRoot$([IO.Path]::PathSeparator)$oldPath"
            $env:HVE_SQUAD_FAKE_NPX_SCRIPT = $fakeNode
            $env:HVE_SQUAD_TEST_RECEIPT_ROOT = $receiptRoot
            $env:ADO_HOST_ALPHA_TOKEN = 'alpha-host-credential'
            $env:ADO_HOST_BETA_TOKEN = 'beta-host-credential'

            $hostA = Start-HostLocal -BindingId 'ado-alpha' -SessionId 'host-session-a'
            $hostB = Start-HostLocal -BindingId 'ado-beta' -SessionId 'host-session-b'
            $receiptA = Wait-ReceiptLocal -Process $hostA -SessionId 'host-session-a'
            $receiptB = Wait-ReceiptLocal -Process $hostB -SessionId 'host-session-b'

            $receiptA.serverAlias | Should -Be 'shared-ado-alias'
            $receiptB.serverAlias | Should -Be 'shared-ado-alias'
            $receiptA.args | Should -Contain 'contoso-alpha'
            $receiptB.args | Should -Contain 'contoso-beta'
            $receiptA.alphaToken | Should -Be 'alpha-host-credential'
            $receiptA.betaToken | Should -BeNullOrEmpty
            $receiptB.betaToken | Should -Be 'beta-host-credential'
            $receiptB.alphaToken | Should -BeNullOrEmpty
            $receiptA.azureConfigDir | Should -Not -Be $receiptB.azureConfigDir
            $receiptA.namespaceKey | Should -Not -Be $receiptB.namespaceKey

            Set-Content -LiteralPath (Join-Path $receiptRoot 'host-session-a.stop') -Value 'stop' -Encoding utf8NoBOM
            $hostA.WaitForExit(15000) | Should -BeTrue
            Remove-Item -LiteralPath (Join-Path $receiptRoot 'host-session-a.json') -Force
            $restartedA = Start-HostLocal -BindingId 'ado-alpha' -SessionId 'host-session-a'
            $receiptA2 = Wait-ReceiptLocal -Process $restartedA -SessionId 'host-session-a'
            $receiptA2.pid | Should -Not -Be $receiptA.pid
            $receiptA2.bindingId | Should -Be $receiptA.bindingId
            $receiptA2.targetFingerprint | Should -Be $receiptA.targetFingerprint
            $receiptA2.authRefDigest | Should -Be $receiptA.authRefDigest
            $receiptA2.namespaceKey | Should -Be $receiptA.namespaceKey
            $receiptA2.azureConfigDir | Should -Be $receiptA.azureConfigDir
        }
        finally {
            foreach ($session in @('host-session-a', 'host-session-b')) {
                Set-Content -LiteralPath (Join-Path $receiptRoot "$session.stop") -Value 'stop' -Encoding utf8NoBOM -ErrorAction SilentlyContinue
            }
            foreach ($process in $processes) {
                if (-not $process.HasExited) {
                    [void]$process.WaitForExit(5000)
                }
                if (-not $process.HasExited) {
                    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
                }
            }
            $env:PATH = $oldPath
            $env:ADO_HOST_ALPHA_TOKEN = $oldAlpha
            $env:ADO_HOST_BETA_TOKEN = $oldBeta
            $env:HVE_SQUAD_FAKE_NPX_SCRIPT = $oldFake
            $env:HVE_SQUAD_TEST_RECEIPT_ROOT = $oldReceipts
        }
    }
}

Describe 'Mandatory Council Gap Regressions (AC-GAP-01 through AC-GAP-06)' {
    It 'AC-GAP-01: protects active-PID namespace lease when StartTime is null/unreadable and reclaims expired TTL leases' {
        $fx = New-ConnectionTestRepo
        $leaseRoot = Join-Path $TestDrive ("leases-" + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($leaseRoot)

        $nsKey = 'ns-1122334455667788'
        $leaseFile = Join-Path $leaseRoot "hve-squad-conn-$nsKey.lease.json"
        $lockFile = Join-Path $leaseRoot "hve-squad-conn-$nsKey.lock"

        # Active PID ($PID) with null ownerStartTimeUtc and future expiresAtUtc MUST NOT be stolen
        $activeMeta = [ordered]@{
            schemaVersion     = '1.0'
            namespaceKey      = $nsKey
            bindingId         = 'ado-alpha'
            targetFingerprint = 'sha256:aaaa1111bbbb2222'
            authRefDigest     = 'sha256:cccc3333dddd4444'
            sessionId         = 'session-active'
            ownerPid          = $PID
            ownerStartTimeUtc = $null
            acquiredAtUtc     = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
            expiresAtUtc      = [DateTime]::UtcNow.AddMinutes(10).ToString('o')
            generation        = 1
        }
        $activeMeta | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $leaseFile -Encoding utf8NoBOM
        Set-Content -LiteralPath $lockFile -Value 'locked' -Encoding utf8NoBOM

        $contend = Enter-SquadConnectionNamespaceLease -NamespaceKey $nsKey -BindingId 'ado-beta' -TargetFingerprint 'sha256:aaaa1111bbbb2222' -AuthRefDigest 'sha256:cccc3333dddd4444' -SessionId 'session-contender' -OwnerPid $PID -LeaseRoot $leaseRoot -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth
        $contend.status | Should -Be 'blocked'
        $contend.reasonCode | Should -Be 'connection-isolation-unavailable'

        # Expired TTL lease IS reclaimed cleanly
        $activeMeta.expiresAtUtc = [DateTime]::UtcNow.AddMinutes(-5).ToString('o')
        $activeMeta | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $leaseFile -Encoding utf8NoBOM

        $reclaim = Enter-SquadConnectionNamespaceLease -NamespaceKey $nsKey -BindingId 'ado-beta' -TargetFingerprint 'sha256:eeee5555ffff6666' -AuthRefDigest 'sha256:cccc3333dddd4444' -SessionId 'session-contender' -OwnerPid $PID -LeaseRoot $leaseRoot -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth
        $reclaim.status | Should -Be 'acquired'
        $reclaim.reclaimed | Should -BeTrue
        Exit-SquadConnectionNamespaceLease -NamespaceKey $nsKey -SessionId 'session-contender' -LeaseRoot $leaseRoot | Out-Null
    }

    It 'AC-GAP-02 & RV-006: uses bounded deterministic per-binding CLI config directory, isolates cache keys across squad members/targets, and preserves shared AZURE_EXTENSION_DIR' {
        $fx = New-ConnectionTestRepo
        $leaseRoot = Join-Path $TestDrive ("cli-cache-" + [guid]::NewGuid().ToString('N'))
        $binding = [ordered]@{
            bindingId         = 'ado-cache-test'
            provider          = 'azure-devops'
            serverId          = 'ado-cache-test'
            target            = [ordered]@{ organization = 'contoso'; project = 'Platform' }
            authRef           = 'env:ADO_CACHE_TEST_TOKEN'
            allowedRoles      = @('*')
            allowedConnectors = @('*')
            allowedOperations = @('read')
            isolationMode     = 'strict'
        }
        $snap = New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'squad' -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad'
        $cache1 = Get-SquadConnectionCliCachePaths -Snapshot $snap -LeaseRoot $leaseRoot
        $cache2 = Get-SquadConnectionCliCachePaths -Snapshot $snap -LeaseRoot $leaseRoot
        $cache1.azureConfigDir | Should -Be $cache2.azureConfigDir
        $cache1.azureConfigDir | Should -Match 'cli-cache[\\/]azure-devops-ado-cache-test-[0-9a-f]{12}[\\/]azure-config$'

        $launch = New-SquadIsolatedLaunchSpec -Snapshot $snap -LeaseRoot $leaseRoot
        $launch.status | Should -Be 'ok'
        $launch.launchSpec.environmentRefs['AZURE_CONFIG_DIR'] | Should -Be $cache1.azureConfigDir
        $launch.launchSpec.environmentRefs.Contains('AZURE_EXTENSION_DIR') | Should -BeTrue
        $launch.launchSpec.environmentRefs['AZURE_EXTENSION_DIR'] | Should -Not -Be $cache1.azureConfigDir

        # RV-006: Two federation members sharing the same bindingId and authRef must receive isolated CLI cache directories
        $snapMemberA = New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'member' -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/alpha' -MemberName 'alpha'
        $snapMemberB = New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'member' -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/beta' -MemberName 'beta'
        $cacheMemberA = Get-SquadConnectionCliCachePaths -Snapshot $snapMemberA -LeaseRoot $leaseRoot
        $cacheMemberB = Get-SquadConnectionCliCachePaths -Snapshot $snapMemberB -LeaseRoot $leaseRoot
        $cacheMemberA.bindingCacheDir | Should -Not -Be $cacheMemberB.bindingCacheDir
        $cacheMemberA.ghConfigDir | Should -Not -Be $cacheMemberB.ghConfigDir
        $launchA = New-SquadIsolatedLaunchSpec -Snapshot $snapMemberA -LeaseRoot $leaseRoot
        $launchB = New-SquadIsolatedLaunchSpec -Snapshot $snapMemberB -LeaseRoot $leaseRoot
        $launchA.launchSpec.environmentRefs['AZURE_CONFIG_DIR'] | Should -Not -Be $launchB.launchSpec.environmentRefs['AZURE_CONFIG_DIR']
    }

    It 'AC-GAP-03 & AC-GAP-04: New-SquadDispatchPlan runs offline connection preflight before Cost Preflight / model routing and validates both-mode legs atomically' {
        $fx = New-ConnectionTestRepo
        $fixtureAgentRoot = Join-Path $fx.RepoRoot '.github/agents'
        [void][IO.Directory]::CreateDirectory($fixtureAgentRoot)
        Copy-Item -LiteralPath $script:AgentSourceRoot -Destination (Join-Path $fx.RepoRoot '.github') -Recurse -Force
        $choicesPath = Join-Path $fx.RepoRoot 'choices.json'
        $payloadPath = Join-Path $fx.RepoRoot 'init-payload.json'
        [ordered]@{
            confirmed    = $true
            squadRoot    = '.copilot-tracking/squad'
            runId        = 'gap-run'
            profile      = 'custom'
            roles        = @('researcher', 'lead', 'developer', 'tester', 'challenger', 'backlog-executor', 'scribe')
            modelRouting = 'ranked'
            naming       = 'aliases'
            notify       = @{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = 'claude-sonnet-5.5'
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $choicesPath -Encoding utf8NoBOM
        $initCtxScript = Join-Path $script:ScriptsRoot 'Get-SquadInitContext.ps1'
        $initScript = Join-Path $script:ScriptsRoot 'Initialize-Squad.ps1'
        $initContextOutput = & pwsh -NoProfile -File $initCtxScript -RepoRoot $fx.RepoRoot -ChoicesPath $choicesPath -PayloadPath $payloadPath 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $initContextOutput
        $initOutput = & pwsh -NoProfile -File $initScript -RepoRoot $fx.RepoRoot -PayloadPath $payloadPath -Direct 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $initOutput

        $teamPath = Join-Path $fx.SquadRoot 'team.md'
        $devRow = @(Get-SquadRoster $fx.SquadRoot | Where-Object Role -eq 'developer')[0]
        $devMember = [string]$devRow['Member Name']
        $manifestDir = Join-Path $fx.RepoRoot 'connectors/dev'
        [void][IO.Directory]::CreateDirectory($manifestDir)
        [ordered]@{
            connectorId            = 'conn-dev'
            schemaVersion          = '1.1'
            endpointKind           = 'agent'
            transport              = 'file'
            capabilities           = @('Bounded implementation')
            roles                  = @('developer')
            dropPath               = '.connector-drops/dev'
            deadlineMinutesDefault = 30
            retryCapDefault        = 2
            contact                = 'ops@contoso.example'
            version                = '1.0.0'
            connectionCapabilities = [ordered]@{
                requiresConnectionBinding = $true
                supportedProviders        = @('azure-devops')
                supportsSnapshotPin       = $true
            }
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $manifestDir 'manifest.json') -Encoding utf8NoBOM

        $teamText = [IO.File]::ReadAllText($teamPath)
        $connectorSection = @"

## Connector Bindings

| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bind-both | conn-dev | connectors/dev/manifest.json | agent | replace | role | role:developer/$devMember | ExtDev | - | - | both |
"@
        [IO.File]::WriteAllText($teamPath, ($teamText.TrimEnd() + "`n" + $connectorSection), [Text.UTF8Encoding]::new($false))

        # Create pending-298 connections.json
        $pendingConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-pending'
                    provider          = 'azure-devops'
                    serverId          = 'ado-pending'
                    status            = 'target-specific-pending-298'
                    target            = [ordered]@{ organization = 'target-specific-pending-298'; project = 'target-specific-pending-298' }
                    authRef           = 'pending-authref-298'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
            defaultBindings = [ordered]@{
                providers = [ordered]@{
                    'azure-devops' = 'ado-pending'
                }
                connectors = [ordered]@{
                    'bind-both' = 'ado-pending'
                }
            }
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $pendingConn -ExpectedScope 'squad' -Force | Out-Null

        $beforeTeam = [IO.File]::ReadAllText($teamPath)
        $planScript = Join-Path $script:ScriptsRoot 'New-SquadDispatchPlan.ps1'

        # AC-GAP-03: backlog-executor blocked before -ApplyModelRouting mutates team.md
        $input1Path = Join-Path $fx.RepoRoot 'plan-input-1.json'
        [ordered]@{
            squadRoot    = '.copilot-tracking/squad'
            sessionModel = 'claude-sonnet-5.5'
            units        = @(
                [ordered]@{
                    id   = 'u-backlog'
                    role = 'backlog-executor'
                }
            )
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $input1Path -Encoding utf8NoBOM
        $out1 = & pwsh -NoProfile -File $planScript -InputPath $input1Path -RepoRoot $fx.RepoRoot -ApplyModelRouting 2>&1 | Out-String
        $plan1 = $out1 | ConvertFrom-Json
        $plan1.admission | Should -Be 'blocked-by-connection'
        $plan1.dispatchReady | Should -BeFalse
        $plan1.stateWritten | Should -BeFalse
        $plan1.connectionBlockers[0].reasonCode | Should -Be 'pending-connection-binding-298'
        [IO.File]::ReadAllText($teamPath) | Should -Be $beforeTeam

        # AC-GAP-04: roleMode=both developer blocked atomically when connector leg has pending-connection-binding-298
        $input2Path = Join-Path $fx.RepoRoot 'plan-input-2.json'
        [ordered]@{
            squadRoot         = '.copilot-tracking/squad'
            sessionModel      = 'claude-sonnet-5.5'
            admissionApproved = $true
            units             = @(
                [ordered]@{
                    id             = 'u-dev'
                    role           = 'developer'
                    execution      = 'both'
                    allowedOutputs = @(
                        [ordered]@{ outputId = 'orig'; role = 'developer'; memberName = $devMember; deliverableRoot = '.copilot-tracking/changes/orig' }
                        [ordered]@{ outputId = 'impl'; role = 'developer'; memberName = 'ExtDev'; deliverableRoot = '.copilot-tracking/changes/conn' }
                    )
                }
            )
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $input2Path -Encoding utf8NoBOM
        $out2 = & pwsh -NoProfile -File $planScript -InputPath $input2Path -RepoRoot $fx.RepoRoot -ApplyModelRouting 2>&1 | Out-String
        $plan2 = $out2 | ConvertFrom-Json
        $plan2.admission | Should -Be 'blocked-by-connection'
        $plan2.dispatchReady | Should -BeFalse
        $plan2.stateWritten | Should -BeFalse
        $plan2.connectionBlockers[0].reasonCode | Should -Be 'pending-connection-binding-298'
        [IO.File]::ReadAllText($teamPath) | Should -Be $beforeTeam
    }

    It 'AC-GAP-05 & AC-GAP-06: blocks replace+ask connector before clarify on pending-298, partitions state across federation members, and blocks binding changes that invalidate in-flight tasks' {
        $fx = New-ConnectionTestRepo
        . (Join-Path $script:ScriptsRoot 'Resolve-SquadConnectorDispatch.ps1')
        $wrapperScript = Join-Path $script:ScriptsRoot 'Invoke-SquadConnectorDispatch.ps1'
        . $wrapperScript

        $memberA = Join-Path $fx.SquadRoot 'members/member-a'
        $memberB = Join-Path $fx.SquadRoot 'members/member-b'
        [void][IO.Directory]::CreateDirectory($memberA)
        [void][IO.Directory]::CreateDirectory($memberB)
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot 'connectors'))

        $manifest = [ordered]@{
            connectorId            = 'shared-conn'
            schemaVersion          = '1.1'
            endpointKind           = 'agent'
            transport              = 'file'
            capabilities           = @('Bounded implementation')
            roles                  = @('researcher')
            dropPath               = '.connector-drops/shared'
            deadlineMinutesDefault = 30
            retryCapDefault        = 2
            contact                = 'ops@contoso.example'
            version                = '1.0.0'
            connectionCapabilities = [ordered]@{
                requiresConnectionBinding = $true
                supportedProviders        = @('azure-devops')
                supportsSnapshotPin       = $true
            }
        }
        $manifestPath = Join-Path $fx.RepoRoot 'connectors/manifest.json'
        $manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $manifestPath -Encoding utf8NoBOM

        $teamAsk = @"
## Members
| Role | Agent Name (Primary) | Member Name |
| --- | --- | --- |
| researcher | Squad Researcher | Original |

## Connector Bindings
| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bind-ask | shared-conn | connectors/manifest.json | agent | replace | role | role:researcher/Original | ExtResearcher | - | - | ask |
"@
        $teamAsk | Set-Content -LiteralPath (Join-Path $memberA 'team.md') -Encoding utf8NoBOM
        $teamAsk | Set-Content -LiteralPath (Join-Path $memberB 'team.md') -Encoding utf8NoBOM

        # AC-GAP-05: memberA has target-specific-pending-298 -> replace+ask fails closed before clarify
        $pendingConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-pending'
                    provider          = 'azure-devops'
                    serverId          = 'ado-pending'
                    status            = 'target-specific-pending-298'
                    target            = [ordered]@{ organization = 'target-specific-pending-298'; project = 'target-specific-pending-298' }
                    authRef           = 'pending-authref-298'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-ask' = 'ado-pending' }
            }
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberA 'connections.json') -ConnectionsObject $pendingConn -ExpectedScope 'member' -Force | Out-Null

        $askSelection = Resolve-SquadConnectorExecution -TeamPath (Join-Path $memberA 'team.md') -Role 'researcher'
        $askSelection.Status | Should -Be 'error'
        $askSelection.Reason | Should -Be 'pending-connection-binding-298'

        $askInput = [ordered]@{
            workspaceRoot   = $fx.RepoRoot
            squadRoot       = '.copilot-tracking/squad/members/member-a'
            memberName      = 'member-a'
            teamPath        = '.copilot-tracking/squad/members/member-a/team.md'
            manifestPath    = 'connectors/manifest.json'
            connectorId     = 'shared-conn'
            bindingId       = 'bind-ask'
            role            = 'researcher'
            deliverableRoot = '.copilot-tracking/research'
            task            = 'Assess sources.'
            allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
        }
        $askRes = Invoke-SquadConnectorDispatch -InputObject $askInput
        $askRes.status | Should -Be 'failed'
        $askRes.reasons | Should -Contain 'pending-connection-binding-298'

        # AC-GAP-06: memberA and memberB with active distinct bindings partition state under the shared dropPath
        foreach ($pair in @(
                @{ Root = $memberA; Name = 'member-a'; Org = 'org-alpha'; Proj = 'Alpha' }
                @{ Root = $memberB; Name = 'member-b'; Org = 'member-beta'; Proj = 'Beta' }
            )) {
            $activeConn = [ordered]@{
                schemaVersion = '1.0'
                scope         = 'member'
                bindings      = @(
                    [ordered]@{
                        bindingId         = "ado-$($pair.Name)"
                        provider          = 'azure-devops'
                        serverId          = "ado-$($pair.Name)"
                        status            = 'active'
                        target            = [ordered]@{ organization = $pair.Org; project = $pair.Proj }
                        authRef           = 'env:ADO_MEMBER_TOKEN'
                        allowedRoles      = @('*')
                        allowedConnectors = @('*')
                        allowedOperations = @('read')
                        isolationMode     = 'strict'
                    }
                )
                defaultBindings = [ordered]@{
                    connectors = [ordered]@{ 'bind-ask' = "ado-$($pair.Name)" }
                }
            }
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $pair.Root 'connections.json') -ConnectionsObject $activeConn -ExpectedScope 'member' -Force | Out-Null
        }

        $pubA = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                workspaceRoot   = $fx.RepoRoot
                squadRoot       = '.copilot-tracking/squad/members/member-a'
                memberName      = 'member-a'
                teamPath        = '.copilot-tracking/squad/members/member-a/team.md'
                manifestPath    = 'connectors/manifest.json'
                connectorId     = 'shared-conn'
                bindingId       = 'bind-ask'
                executionChoice = 'connector:bind-ask'
                role            = 'researcher'
                deliverableRoot = '.copilot-tracking/research'
                task            = 'Assess member A.'
                allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
            })
        $pubB = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                workspaceRoot   = $fx.RepoRoot
                squadRoot       = '.copilot-tracking/squad/members/member-b'
                memberName      = 'member-b'
                teamPath        = '.copilot-tracking/squad/members/member-b/team.md'
                manifestPath    = 'connectors/manifest.json'
                connectorId     = 'shared-conn'
                bindingId       = 'bind-ask'
                executionChoice = 'connector:bind-ask'
                role            = 'researcher'
                deliverableRoot = '.copilot-tracking/research'
                task            = 'Assess member B.'
                allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
            })
        $pubA.status | Should -Be 'awaiting'
        $pubB.status | Should -Be 'awaiting'
        $pubA.connectionSnapshotHash | Should -Not -Be $pubB.connectionSnapshotHash
        $partitionsDir = Join-Path $fx.RepoRoot '.connector-drops/shared/.squad-connector/partitions'
        @(Get-ChildItem -LiteralPath $partitionsDir -Directory).Count | Should -Be 2

        # RV-003: Get-SquadPendingConnectors deduplicates root+partition .state.json and filters by squadRoot
        Import-Module (Join-Path $script:ScriptsRoot 'SquadCoordinator.psm1') -Force
        $pendingA = @(Get-SquadPendingConnectors -RepoRoot $fx.RepoRoot -SquadRoot $memberA)
        $pendingB = @(Get-SquadPendingConnectors -RepoRoot $fx.RepoRoot -SquadRoot $memberB)
        $pendingA.Count | Should -Be 1
        $pendingA[0].taskId | Should -Be $pubA.taskId
        $pendingB.Count | Should -Be 1
        $pendingB[0].taskId | Should -Be $pubB.taskId

        $copiedFx = New-ConnectionTestRepo
        $copiedMember = Join-Path $copiedFx.SquadRoot 'members/member-a'
        [void][IO.Directory]::CreateDirectory($copiedMember)
        [void][IO.Directory]::CreateDirectory((Join-Path $copiedFx.RepoRoot 'connectors'))
        Copy-Item -LiteralPath (Join-Path $memberA 'team.md') -Destination $copiedMember -Force
        Copy-Item -LiteralPath (Join-Path $memberA 'connections.json') -Destination $copiedMember -Force
        Copy-Item -LiteralPath (Join-Path $fx.RepoRoot 'connectors/manifest.json') -Destination (Join-Path $copiedFx.RepoRoot 'connectors/manifest.json') -Force
        $sourceDrop = Join-Path $fx.RepoRoot '.connector-drops/shared'
        $copiedDrop = Join-Path $copiedFx.RepoRoot '.connector-drops/shared'
        [void][IO.Directory]::CreateDirectory((Join-Path $copiedDrop '.squad-connector'))
        foreach ($kind in @('request.json', 'snapshot.json')) {
            Copy-Item -LiteralPath (Join-Path $sourceDrop "$($pubA.taskId).$kind") `
                -Destination (Join-Path $copiedDrop "$($pubA.taskId).$kind") -Force
        }
        Copy-Item -LiteralPath (Join-Path $sourceDrop ".squad-connector/$($pubA.taskId).state.json") `
            -Destination (Join-Path $copiedDrop ".squad-connector/$($pubA.taskId).state.json") -Force
        $copiedResume = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                workspaceRoot   = $copiedFx.RepoRoot
                squadRoot       = '.copilot-tracking/squad/members/member-a'
                memberName      = 'member-a'
                teamPath        = '.copilot-tracking/squad/members/member-a/team.md'
                manifestPath    = 'connectors/manifest.json'
                connectorId     = 'shared-conn'
                bindingId       = 'bind-ask'
                executionChoice = 'connector:bind-ask'
                taskId          = $pubA.taskId
                role            = 'researcher'
                deliverableRoot = '.copilot-tracking/research'
                allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
            })
        $copiedResume.status | Should -Be 'failed'
        $copiedResume.reasons | Should -Contain 'connection-identity-drift'

        # RV-004: Rebinding member-a connections.json without -Force is blocked by in-flight task in .connector-drops/shared
        $rebindConnA = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-member-a'
                    provider          = 'azure-devops'
                    serverId          = 'ado-member-a'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'org-alpha-changed'; project = 'AlphaChanged' }
                    authRef           = 'env:ADO_MEMBER_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-ask' = 'ado-member-a' }
            }
        }
        {
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberA 'connections.json') -ConnectionsObject $rebindConnA -ExpectedScope 'member'
        } | Should -Throw '*connection-identity-drift*'

        # Force rebind and verify resume quarantines both root and partition state files and clears pending list
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberA 'connections.json') -ConnectionsObject $rebindConnA -ExpectedScope 'member' -Force | Out-Null
        $resumeA = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                workspaceRoot   = $fx.RepoRoot
                squadRoot       = '.copilot-tracking/squad/members/member-a'
                memberName      = 'member-a'
                teamPath        = '.copilot-tracking/squad/members/member-a/team.md'
                manifestPath    = 'connectors/manifest.json'
                connectorId     = 'shared-conn'
                bindingId       = 'bind-ask'
                executionChoice = 'connector:bind-ask'
                taskId          = $pubA.taskId
                role            = 'researcher'
                deliverableRoot = '.copilot-tracking/research'
                task            = 'Assess member A.'
                allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
            })
        $resumeA.status | Should -Be 'failed'
        $resumeA.reasons | Should -Contain 'connection-identity-drift'
        $resumeA.quarantineReason | Should -Be 'connection-identity-drift'

        $rootStateA = Get-Content -LiteralPath (Join-Path $fx.RepoRoot ".connector-drops/shared/.squad-connector/$($pubA.taskId).state.json") -Raw | ConvertFrom-Json
        $rootStateA.state | Should -Be 'quarantined-connection-drift'
        $rootStateA.status | Should -Be 'quarantined'
        $rootStateA.quarantineReason | Should -Be 'connection-identity-drift'
        @(Get-SquadPendingConnectors -RepoRoot $fx.RepoRoot -SquadRoot $memberA).Count | Should -Be 0
        @(Get-SquadPendingConnectors -RepoRoot $fx.RepoRoot -SquadRoot $memberB).Count | Should -Be 1

        # RV-008: Member A can update its connections.json without -Force while Member B has an active in-flight task in shared drop
        $rebindConnA2 = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-member-a'
                    provider          = 'azure-devops'
                    serverId          = 'ado-member-a'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'org-alpha-v3'; project = 'AlphaV3' }
                    authRef           = 'env:ADO_MEMBER_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-ask' = 'ado-member-a' }
            }
        }
        {
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberA 'connections.json') -ConnectionsObject $rebindConnA2 -ExpectedScope 'member'
        } | Should -Not -Throw

        # RV-008: Writing squad-scope or workspace-scope connections.json without -Force does not treat Member B's member-scoped binding as removed
        $squadScopeConn = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'squad'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'gh-squad-shared'
                    provider          = 'github'
                    serverId          = 'github-squad'
                    status            = 'active'
                    target            = [ordered]@{ host = 'github.com'; account = 'contoso'; repository = 'squad-repo'; purpose = 'work' }
                    authRef           = 'env:GH_SQUAD_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        {
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath '.copilot-tracking/squad/connections.json' -ConnectionsObject $squadScopeConn -ExpectedScope 'squad'
        } | Should -Not -Throw

        # RV-008: Same-member drift on Member B still blocks when target or authRef changes or binding is removed without -Force
        $rebindConnB = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-member-b'
                    provider          = 'azure-devops'
                    serverId          = 'ado-member-b'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'org-member-b-drifted'; project = 'Proj-member-b' }
                    authRef           = 'env:ADO_MEMBER_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-ask' = 'ado-member-b' }
            }
        }
        {
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberB 'connections.json') -ConnectionsObject $rebindConnB -ExpectedScope 'member'
        } | Should -Throw "*$($pubB.taskId)*"

        # RV-008: Malformed squadRoot on a foreign task in shared drop does not leak into Member A, but blocks conservatively at squad root
        $malformedStatePath = Join-Path $fx.RepoRoot '.connector-drops/shared/.squad-connector/task-malformed-root.state.json'
        [ordered]@{
            taskId                 = 'task-malformed-root'
            consumed               = $false
            squadRoot              = '../outside-escape'
            connectionSnapshotHash = 'sha256:2222222222222222222222222222222222222222222222222222222222222222'
            connectionSnapshot     = [ordered]@{
                bindingId         = 'foreign-binding'
                provider          = 'github'
                scope             = 'squad'
                targetFingerprint = 'sha256:3333333333333333333333333333333333333333333333333333333333333333'
                snapshotHash      = 'sha256:2222222222222222222222222222222222222222222222222222222222222222'
            }
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $malformedStatePath -Encoding utf8NoBOM
        {
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberA 'connections.json') -ConnectionsObject $rebindConnA2 -ExpectedScope 'member'
        } | Should -Not -Throw
        {
            Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath '.copilot-tracking/squad/connections.json' -ConnectionsObject $squadScopeConn -ExpectedScope 'squad'
        } | Should -Throw '*task-malformed-root*malformed task squadRoot*'
    }

    It 'F06: scopes federation tasks before deduplicating duplicate task IDs across members and namespaces' {
        $fx = New-ConnectionTestRepo
        Import-Module (Join-Path $script:ScriptsRoot 'SquadConnectionBinding.psm1') -Force
        $memberA = Join-Path $fx.SquadRoot 'members/member-a'
        $memberB = Join-Path $fx.SquadRoot 'members/member-b'
        [void][IO.Directory]::CreateDirectory($memberA)
        [void][IO.Directory]::CreateDirectory($memberB)

        $docA = [ordered]@{
            schemaVersion = '1.0'; scope = 'member'
            bindings = @([ordered]@{
                    bindingId = 'shared-task-binding'; provider = 'azure-devops'; serverId = 'ado-shared'
                    status = 'active'; target = [ordered]@{ organization = 'alpha'; project = 'Alpha' }
                    authRef = 'env:ADO_ALPHA'; allowedRoles = @('*'); allowedConnectors = @('*')
                    allowedOperations = @('read'); isolationMode = 'strict'
                })
        }
        $docB = [ordered]@{
            schemaVersion = '1.0'; scope = 'member'
            bindings = @([ordered]@{
                    bindingId = 'shared-task-binding'; provider = 'azure-devops'; serverId = 'ado-shared'
                    status = 'active'; target = [ordered]@{ organization = 'beta'; project = 'Beta' }
                    authRef = 'env:ADO_BETA'; allowedRoles = @('*'); allowedConnectors = @('*')
                    allowedOperations = @('read'); isolationMode = 'strict'
                })
        }
        $checkedA = Test-SquadConnectionBindingSchema -InputObject $docA -RepoRoot $fx.RepoRoot -ExpectedScope 'member'
        $checkedB = Test-SquadConnectionBindingSchema -InputObject $docB -RepoRoot $fx.RepoRoot -ExpectedScope 'member'
        $checkedA.valid | Should -BeTrue
        $checkedB.valid | Should -BeTrue
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberA 'connections.json') -ConnectionsObject $docA -ExpectedScope 'member' -Force | Out-Null
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberB 'connections.json') -ConnectionsObject $docB -ExpectedScope 'member' -Force | Out-Null

        $snapA = New-SquadConnectionDispatchSnapshot -Binding $checkedA.bindings[0] -Scope 'member' -RepoRoot $fx.RepoRoot -SquadRoot $memberA -SessionId 'member-a-session' -Role 'researcher' -Operation 'read'
        $snapB = New-SquadConnectionDispatchSnapshot -Binding $checkedB.bindings[0] -Scope 'member' -RepoRoot $fx.RepoRoot -SquadRoot $memberB -SessionId 'member-b-session' -Role 'researcher' -Operation 'read'
        $stateDir = Join-Path $fx.RepoRoot '.connector-drops/shared/.squad-connector'
        $betaStateDir = Join-Path $stateDir 'partitions/beta'
        [void][IO.Directory]::CreateDirectory($betaStateDir)
        $collisionId = 'task-duplicate-members'
        [ordered]@{
            taskId = $collisionId; consumed = $false
            state = 'awaiting'; status = 'awaiting'
            squadRoot = '.copilot-tracking/squad/members/member-a'
            namespaceKey = $snapA.namespaceKey
            connectionSnapshotHash = $snapA.snapshotHash
            connectionSnapshot = $snapA
        } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $stateDir 'a.state.json') -Encoding utf8NoBOM
        [ordered]@{
            taskId = $collisionId; consumed = $false
            state = 'awaiting'; status = 'awaiting'
            squadRoot = '.copilot-tracking/squad/members/member-b'
            namespaceKey = $snapB.namespaceKey
            connectionSnapshotHash = $snapB.snapshotHash
            connectionSnapshot = $snapB
        } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $betaStateDir 'zz.state.json') -Encoding utf8NoBOM

        $changedB = [ordered]@{
            schemaVersion = '1.0'; scope = 'member'
            bindings = @([ordered]@{
                    bindingId = 'shared-task-binding'; provider = 'azure-devops'; serverId = 'ado-shared'
                    status = 'active'; target = [ordered]@{ organization = 'beta-drifted'; project = 'BetaChanged' }
                    authRef = 'env:ADO_BETA'; allowedRoles = @('*'); allowedConnectors = @('*')
                    allowedOperations = @('read'); isolationMode = 'strict'
                })
        }
        $newB = Test-SquadConnectionBindingSchema -InputObject $changedB -RepoRoot $fx.RepoRoot -ExpectedScope 'member'
        $affected = @(Get-SquadInFlightConnectorTasksForBindingChange `
                -RepoRoot $fx.RepoRoot `
                -SquadRootFull $memberB `
                -NewConnectionsObject $newB `
                -DestinationFilePath (Join-Path $memberB 'connections.json'))
        $affected | Should -Contain "$collisionId (binding 'shared-task-binding' target/authRef changed)"
    }
}

Describe 'Review Remediation Regressions (RV-001 & RV-002 Disk-Backed Hooks, Watch, and Workspace Path)' {
    It 'RV-001: enforces disk-backed closed-schema connections.json in PowerShell and Bash hooks' {
        $fx = New-ConnectionTestRepo
        $hookPs1 = Join-Path $script:RepoRoot 'scripts/plugin-hooks/dispatch-guards.ps1'
        $hookSh = Join-Path $script:RepoRoot 'scripts/plugin-hooks/dispatch-guards.sh'

        $validDoc = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                roles     = [ordered]@{ 'backlog-executor' = 'gh-prod' }
                providers = [ordered]@{ 'github' = 'gh-prod' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'gh-prod'
                    provider          = 'github'
                    serverId          = 'github-mcp'
                    status            = 'active'
                    target            = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef           = 'env:GH_PROD_TOKEN'
                    allowedRoles      = @('backlog-executor')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                },
                [ordered]@{
                    bindingId         = 'ado-pending-hook'
                    provider          = 'azure-devops'
                    serverId          = 'ado-mcp'
                    status            = 'pending-connection-binding-298'
                    target            = [ordered]@{ organization = 'contoso'; project = 'Core' }
                    authRef           = 'env:ADO_TOKEN'
                    allowedRoles      = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        $schemaCheck = Test-SquadConnectionBindingSchema -InputObject $validDoc -ExpectedScope 'squad'
        $schemaCheck.valid | Should -BeTrue -Because ($schemaCheck.errors -join '; ')
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $validDoc -ExpectedScope 'squad' -Force | Out-Null

        # 1. Matching active strict bindingId WITH verified hostIsolationCapabilities -> allow
        $allowPayload = [ordered]@{
            cwd                       = $fx.RepoRoot
            hostIsolationCapabilities = [ordered]@{
                isolatedProcess = $true
                isolatedAuth    = $true
            }
            tool_input                = [ordered]@{
                agent_type = 'Squad Backlog Executor'
                prompt     = 'binding=gh-prod Execute backlog task.'
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $psAllowOut = ($allowPayload | & pwsh -NoProfile -File $hookPs1) -join "`n"
        $psAllowOut | Should -BeExactly '{}'

        # 1b. Matching active strict bindingId WITHOUT hostIsolationCapabilities -> deny (connection-isolation-unavailable)
        $noIsoPayload = [ordered]@{
            cwd        = $fx.RepoRoot
            tool_input = [ordered]@{
                agent_type = 'Squad Backlog Executor'
                prompt     = 'binding=gh-prod Execute backlog task.'
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $psNoIsoOut = ($noIsoPayload | & pwsh -NoProfile -File $hookPs1) -join "`n"
        $psNoIsoJson = $psNoIsoOut | ConvertFrom-Json
        $psNoIsoJson.permissionDecision | Should -Be 'deny'
        $psNoIsoJson.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'

        # Tool arguments cannot self-attest host isolation.
        $forgedIsoPayload = [ordered]@{
            cwd        = $fx.RepoRoot
            tool_input = [ordered]@{
                agent_type               = 'Squad Backlog Executor'
                prompt                   = 'binding=gh-prod Execute backlog task.'
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $psForgedIso = ($forgedIsoPayload | & pwsh -NoProfile -File $hookPs1) -join "`n" | ConvertFrom-Json
        $psForgedIso.permissionDecision | Should -Be 'deny'
        $psForgedIso.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'

        # 2. Missing bindingId in PowerShell hook -> deny
        $missingPayload = [ordered]@{
            cwd        = $fx.RepoRoot
            tool_input = [ordered]@{
                agent_type = 'Squad Backlog Executor'
                prompt     = 'binding=nonexistent-binding Execute backlog task.'
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $psDenyOut = ($missingPayload | & pwsh -NoProfile -File $hookPs1) -join "`n"
        $psDenyJson = $psDenyOut | ConvertFrom-Json
        $psDenyJson.permissionDecision | Should -Be 'deny'
        $psDenyJson.permissionDecisionReason | Should -Match "does not exist in active connections\.json"

        # 3. Pending bindingId in PowerShell hook -> deny
        $pendingPayload = [ordered]@{
            cwd        = $fx.RepoRoot
            tool_input = [ordered]@{
                agent_type = 'Squad Backlog Executor'
                prompt     = 'binding=ado-pending-hook Execute backlog task.'
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $psPendingOut = ($pendingPayload | & pwsh -NoProfile -File $hookPs1) -join "`n"
        $psPendingJson = $psPendingOut | ConvertFrom-Json
        $psPendingJson.permissionDecision | Should -Be 'deny'
        $psPendingJson.permissionDecisionReason | Should -Match 'pending-connection-binding-298'

        # 4. Bash hook Node fallback (HVE_SQUAD_HOOK_NO_PWSH=1) enforces same Connection-Isolation Gate
        $bashCmd = Get-Command bash -ErrorAction SilentlyContinue
        if ($null -ne $bashCmd -and -not $IsWindows) {
            $prevNoPwsh = $env:HVE_SQUAD_HOOK_NO_PWSH
            try {
                $env:HVE_SQUAD_HOOK_NO_PWSH = '1'
                $shAllowOut = ($allowPayload | & bash $hookSh) -join "`n"
                $shAllowOut | Should -BeExactly '{}'

                $shDenyOut = ($missingPayload | & bash $hookSh) -join "`n"
                $shDenyJson = $shDenyOut | ConvertFrom-Json
                $shDenyJson.permissionDecision | Should -Be 'deny'
                $shDenyJson.permissionDecisionReason | Should -Match "does not exist in active connections\.json"

                $shForgedIso = ($forgedIsoPayload | & bash $hookSh) -join "`n" | ConvertFrom-Json
                $shForgedIso.permissionDecision | Should -Be 'deny'
                $shForgedIso.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'

                $shPendingOut = ($pendingPayload | & bash $hookSh) -join "`n"
                $shPendingJson = $shPendingOut | ConvertFrom-Json
                $shPendingJson.permissionDecision | Should -Be 'deny'
                $shPendingJson.permissionDecisionReason | Should -Match 'pending-connection-binding-298'
            }
            finally {
                $env:HVE_SQUAD_HOOK_NO_PWSH = $prevNoPwsh
            }
        }
    }

Describe 'PR 355 blocking-issue regressions' {
            It 'BR-F01: includes the complete session namespace in provider cache identity' {
                $fx = New-ConnectionTestRepo
                $leaseRoot = Join-Path $TestDrive ("cache-namespace-" + [guid]::NewGuid().ToString('N'))
                $binding = [ordered]@{
                    bindingId = 'shared'; provider = 'github'; serverId = 'github'
                    target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef = 'env:GH_TOKEN'; allowedRoles = @('*'); allowedConnectors = @('*')
                    allowedOperations = @('read'); isolationMode = 'strict'
                }
                $first = New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'squad' -RepoRoot $fx.RepoRoot -SessionId 'session-a'
                $second = New-SquadConnectionDispatchSnapshot -Binding $binding -Scope 'squad' -RepoRoot $fx.RepoRoot -SessionId 'session-b'
                $first.namespaceKey | Should -Not -Be $second.namespaceKey
                (Get-SquadConnectionCliCachePaths -Snapshot $first -LeaseRoot $leaseRoot).bindingCacheDir |
                    Should -Not -Be (Get-SquadConnectionCliCachePaths -Snapshot $second -LeaseRoot $leaseRoot).bindingCacheDir
            }

            It 'BR-F13: skips unrelated connection admission for internal roles' {
                $fx = New-InitializedConnectionTestRepo -Roles @('researcher', 'lead', 'developer', 'tester', 'challenger', 'backlog-executor', 'scribe')
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject ([ordered]@{
                        schemaVersion = '1.0'; scope = 'squad'; defaultBindings = [ordered]@{}
                        bindings = @(
                            [ordered]@{
                                bindingId = 'ado-alpha'; provider = 'azure-devops'; serverId = 'ado-shared'
                                target = [ordered]@{ organization = 'alpha'; project = 'Alpha' }
                                authRef = 'env:ADO_ALPHA_TOKEN'; allowedRoles = @('backlog-executor')
                                allowedConnectors = @('*'); allowedOperations = @('read'); isolationMode = 'strict'
                            },
                            [ordered]@{
                                bindingId = 'ado-beta'; provider = 'azure-devops'; serverId = 'ado-shared'
                                target = [ordered]@{ organization = 'beta'; project = 'Beta' }
                                authRef = 'env:ADO_BETA_TOKEN'; allowedRoles = @('backlog-executor')
                                allowedConnectors = @('*'); allowedOperations = @('read'); isolationMode = 'strict'
                            }
                        )
                    }) -ExpectedScope 'squad' -Force | Out-Null

                $planScript = Join-Path $script:ScriptsRoot 'New-SquadDispatchPlan.ps1'
                $runPlan = {
                    param([string]$Role)
                    $path = Join-Path $fx.RepoRoot ("internal-plan-$Role.json")
                    [ordered]@{
                        squadRoot = '.copilot-tracking/squad'
                        units = @([ordered]@{ id = "unit-$Role"; role = $Role })
                    } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding utf8NoBOM
                    $raw = & pwsh -NoProfile -File $planScript -RepoRoot $fx.RepoRoot -InputPath $path 2>&1 | Out-String
                    $LASTEXITCODE | Should -Be 0 -Because $raw
                    $raw | ConvertFrom-Json -Depth 32
                }

                $internal = & $runPlan 'researcher'
                $internal.admission | Should -Be 'not-requested'
                @($internal.connectionBlockers).Count | Should -Be 0
                $internal.dispatchReady | Should -BeTrue
                $internal.units[0].endpoint.PSObject.Properties.Name |
                    Should -Not -Contain 'connectionSnapshot'

                $external = & $runPlan 'backlog-executor'
                $external.admission | Should -Be 'blocked-by-connection'
                $external.connectionBlockers[0].reasonCode | Should -Be 'connection-binding-ambiguous'
            }

            It 'BR-F02/BR-F04: blocks unbound external plans unless one adapter-proven target/auth pair is exact and read-only' {
                $fx = New-InitializedConnectionTestRepo -Roles @('researcher', 'lead', 'developer', 'tester', 'challenger', 'backlog-executor', 'scribe')
                $planScript = Join-Path $script:ScriptsRoot 'New-SquadDispatchPlan.ps1'
                $runPlan = {
                    param([hashtable]$Extra)
                    $path = Join-Path $fx.RepoRoot ("plan-" + [guid]::NewGuid().ToString('N') + '.json')
                    $input = [ordered]@{
                        squadRoot = '.copilot-tracking/squad'
                        units = @([ordered]@{ id = 'backlog'; role = 'backlog-executor'; provider = 'azure-devops' })
                    }
                    foreach ($key in $Extra.Keys) { $input[$key] = $Extra[$key] }
                    $input | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath $path -Encoding utf8NoBOM
                    $raw = & pwsh -NoProfile -File $planScript -RepoRoot $fx.RepoRoot -InputPath $path 2>&1 | Out-String
                    $LASTEXITCODE | Should -Be 0 -Because $raw
                    $raw | ConvertFrom-Json
                }

                (& $runPlan @{}).connectionBlockers[0].reasonCode | Should -Be 'connection-binding-not-found'
                (& $runPlan @{
                    ambientProviderTargets = @(@{ organization = 'contoso'; project = 'Core' })
                }).connectionBlockers[0].reasonCode | Should -Be 'legacy-target-unverifiable'

                $proof = @{
                    ambientProviderTargets = @(@{ organization = 'contoso'; project = 'Core' })
                    activeTargetContext = @{
                        organization = 'contoso'; project = 'Core'; authRef = 'host-ambient-legacy'
                        verified = $true; proofSource = 'provider-adapter'; adapterVersion = '1.0'; provider = 'azure-devops'
                    }
                }
                $read = & $runPlan $proof
                @($read.connectionBlockers).Count | Should -Be 0
                $read.units[0].endpoint.connectionSnapshot.isolationMode | Should -Be 'legacy-single-target'

                (& $runPlan @{
                    ambientProviderTargets = $proof.ambientProviderTargets
                    activeTargetContext = $proof.activeTargetContext
                    units = @(@{ id = 'backlog'; role = 'backlog-executor'; provider = 'azure-devops'; operation = 'write' })
                }).connectionBlockers[0].reasonCode | Should -Be 'connection-binding-unauthorized-operation'
            }

            It 'BR-F05/BR-F12: applies role/provider defaults to configured external connectors and fails undeclared snapshot pinning' {
                $fx = New-InitializedConnectionTestRepo -Roles @('researcher', 'lead', 'developer', 'tester', 'challenger', 'backlog-executor', 'scribe')
                . (Join-Path $script:ScriptsRoot 'Resolve-SquadConnectorDispatch.ps1')
                [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot 'connectors'))
                $manifestPath = Join-Path $fx.RepoRoot 'connectors/external.json'
                $manifest = [ordered]@{
                    connectorId = 'external-provider'; schemaVersion = '1.1'; endpointKind = 'agent'; transport = 'file'
                    capabilities = @('External provider access'); roles = @('researcher')
                    dropPath = '.connector-drops/external'; deadlineMinutesDefault = 30; retryCapDefault = 2
                    contact = 'ops@example.test'; version = '1.0.0'
                    connectionCapabilities = [ordered]@{}
                }
                $manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $manifestPath -Encoding utf8NoBOM
                @(
                    '## Members'
                    '| Role | Agent Name (Primary) | Member Name |'
                    '| --- | --- | --- |'
                    '| researcher | Squad Researcher | Original |'
                    ''
                    '## Connector Bindings'
                    '| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |'
                    '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |'
                    '| external-binding | external-provider | connectors/external.json | agent | replace | role | role:researcher/Original | ExternalResearcher | - | - | connector |'
                ) -join "`n" | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'team.md') -Encoding utf8NoBOM
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject ([ordered]@{
                        schemaVersion = '1.0'; scope = 'squad'
                        defaultBindings = [ordered]@{ roles = [ordered]@{ 'researcher' = 'ado-external' } }
                        bindings = @([ordered]@{
                            bindingId = 'ado-external'; provider = 'azure-devops'; serverId = 'ado-external'
                            target = [ordered]@{ organization = 'contoso'; project = 'Core' }; authRef = 'env:ADO_TOKEN'
                            allowedRoles = @('*'); allowedConnectors = @('*'); allowedOperations = @('read')
                            isolationMode = 'strict'
                        })
                    }) -ExpectedScope 'squad' -Force | Out-Null

                $unclaimed = Resolve-SquadConnectorExecution -TeamPath (Join-Path $fx.SquadRoot 'team.md') -Role 'researcher' -Execution 'connector:external-binding'
                $unclaimed.Reason | Should -Be 'connection-isolation-unavailable'

                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject ([ordered]@{
                        schemaVersion = '1.0'; scope = 'squad'
                        defaultBindings = [ordered]@{ providers = [ordered]@{ 'azure-devops' = 'ado-external' } }
                        bindings = @([ordered]@{
                            bindingId = 'ado-external'; provider = 'azure-devops'; serverId = 'ado-external'
                            target = [ordered]@{ organization = 'contoso'; project = 'Core' }; authRef = 'env:ADO_TOKEN'
                            allowedRoles = @('*'); allowedConnectors = @('*'); allowedOperations = @('read')
                            isolationMode = 'strict'
                        })
                    }) -ExpectedScope 'squad' -Force | Out-Null
                (Resolve-SquadConnectorExecution -TeamPath (Join-Path $fx.SquadRoot 'team.md') -Role 'researcher' `
                    -Execution 'connector:external-binding' -Provider 'azure-devops').Reason |
                    Should -Be 'connection-isolation-unavailable'

                $manifest.connectionCapabilities.supportsSnapshotPin = $true
                $manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $manifestPath -Encoding utf8NoBOM
                $claimed = Resolve-SquadConnectorExecution -TeamPath (Join-Path $fx.SquadRoot 'team.md') -Role 'researcher' -Execution 'connector:external-binding' -Provider 'azure-devops'
                $claimed.Status | Should -Be 'ok' -Because $claimed.Reason
                $claimed.ConnectionBindingId | Should -Be 'ado-external'
                $claimed.ConnectionSnapshot.target.organization | Should -Be 'contoso'
                $claimed.ConnectionSnapshot.target.project | Should -Be 'Core'
                $claimed.ConnectionSnapshot.authRef | Should -Be 'env:ADO_TOKEN'

                $planPath = Join-Path $fx.RepoRoot 'provider-default-plan.json'
                [ordered]@{
                    squadRoot = '.copilot-tracking/squad'
                    sessionId = 'provider-default-session'
                    hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    activeTargetContext = [ordered]@{
                        organization = 'contoso'; project = 'Core'; authRef = 'env:ADO_TOKEN'
                    }
                    units = @([ordered]@{
                        id = 'provider-default'; role = 'researcher'
                        execution = 'connector:external-binding'; provider = 'azure-devops'
                    })
                } | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath $planPath -Encoding utf8NoBOM
                $planRaw = & pwsh -NoProfile -File (Join-Path $script:ScriptsRoot 'New-SquadDispatchPlan.ps1') `
                    -RepoRoot $fx.RepoRoot -InputPath $planPath 2>&1 | Out-String
                $LASTEXITCODE | Should -Be 0 -Because $planRaw
                $plan = $planRaw | ConvertFrom-Json -Depth 32
                @($plan.connectionBlockers).Count | Should -Be 0
                $planSnapshot = $plan.units[0].endpoint.connectionSnapshot
                $planSnapshot.scope | Should -Be 'squad'
                $planSnapshot.sourceScope | Should -Be 'squad'
                $planSnapshot.target.organization | Should -Be 'contoso'

                . (Join-Path $script:ScriptsRoot 'Invoke-SquadConnectorDispatch.ps1')
                $publish = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                    workspaceRoot = $fx.RepoRoot
                    squadRoot = '.copilot-tracking/squad'
                    teamPath = '.copilot-tracking/squad/team.md'
                    manifestPath = 'connectors/external.json'
                    connectorId = 'external-provider'
                    bindingId = 'external-binding'
                    executionChoice = 'connector:external-binding'
                    role = 'researcher'
                    deliverableRoot = '.copilot-tracking/research'
                    task = 'Exercise provider-default admission and publication.'
                    allowedOutputs = @([ordered]@{
                        outputId = 'report'; role = 'researcher'; memberName = 'Original'
                        deliverableRoot = '.copilot-tracking/research'
                    })
                    sessionId = 'provider-default-session'
                    provider = 'azure-devops'
                    operation = 'read'
                    connectionSnapshot = $planSnapshot
                })
                $publish.status | Should -Be 'awaiting' -Because ($publish | ConvertTo-Json -Depth 12)
                $resume = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                    workspaceRoot = $fx.RepoRoot
                    squadRoot = '.copilot-tracking/squad'
                    teamPath = '.copilot-tracking/squad/team.md'
                    manifestPath = 'connectors/external.json'
                    connectorId = 'external-provider'
                    bindingId = 'external-binding'
                    role = 'researcher'
                    deliverableRoot = '.copilot-tracking/research'
                    taskId = $publish.taskId
                    sessionId = 'provider-default-session'
                })
                $resume.status | Should -Be 'awaiting' -Because ($resume | ConvertTo-Json -Depth 12)
            }

            It 'BR-F06: denies a recognized direct-provider call when only another provider is configured' {
                $fx = New-ConnectionTestRepo
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject ([ordered]@{
                        schemaVersion = '1.0'; scope = 'squad'; defaultBindings = [ordered]@{}
                        bindings = @([ordered]@{
                            bindingId = 'ado-only'; provider = 'azure-devops'; serverId = 'ado'
                            target = [ordered]@{ organization = 'contoso'; project = 'Core' }; authRef = 'env:ADO_TOKEN'
                            allowedRoles = @('*'); allowedOperations = @('read'); isolationMode = 'strict'
                        })
                    }) -ExpectedScope 'squad' -Force | Out-Null
                $payload = [ordered]@{
                    cwd = $fx.RepoRoot; squadManaged = $true; toolName = 'github-mcp-server-get_issue'
                    toolArgs = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad'; issue_number = 355 }
                } | ConvertTo-Json -Depth 8 -Compress
                $result = ($payload | & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/plugin-hooks/dispatch-guards.ps1')) -join "`n" | ConvertFrom-Json
                $result.permissionDecision | Should -Be 'deny'
                $result.permissionDecisionReason | Should -Match 'connection-binding-not-found'

                $legacyRoot = New-ConnectionTestRepo
                $legacyBinding = [ordered]@{
                    bindingId = 'legacy-default'; provider = 'github'; serverId = 'github-legacy'
                    target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef = 'host-ambient-legacy'; allowedRoles = @('*'); allowedConnectors = @('*')
                    allowedOperations = @('read'); isolationMode = 'legacy-single-target'
                }
                $legacySnapshot = New-SquadConnectionDispatchSnapshot -Binding $legacyBinding -Scope 'legacy-default' `
                    -RepoRoot $legacyRoot.RepoRoot -SessionId 'legacy-session' -Role 'backlog-executor' -Operation 'read'
                $legacyPayload = [ordered]@{
                    cwd = $legacyRoot.RepoRoot
                    sessionId = 'legacy-session'
                    connectionSnapshot = $legacySnapshot
                    toolName = 'github-mcp-server-get_issue'
                    toolArgs = [ordered]@{ owner = 'microsoft'; repo = 'hve-squad'; issue_number = 355 }
                } | ConvertTo-Json -Depth 12 -Compress
                $legacyResult = ($legacyPayload | & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/plugin-hooks/dispatch-guards.ps1')) -join "`n" | ConvertFrom-Json
                $legacyResult | ConvertTo-Json -Compress | Should -BeExactly '{}'
            }

            It 'BR-F07/F09/F10: enforces purpose on selectors, member-root identity, and the sole wildcard-authorized role candidate' {
                $fx = New-ConnectionTestRepo
                $doc = [ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'
                    defaultBindings = [ordered]@{
                        connectors = [ordered]@{ 'external' = 'gh-work' }
                    }
                    bindings = @(
                        [ordered]@{
                            bindingId = 'gh-work'; provider = 'github'; serverId = 'gh-work'
                            target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                            authRef = 'env:GH_TOKEN'; allowedRoles = @('*'); allowedConnectors = @('*')
                            allowedOperations = @('read', 'approve'); isolationMode = 'strict'
                        },
                        [ordered]@{
                            bindingId = 'gh-other-role'; provider = 'github'; serverId = 'gh-other'
                            target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                            authRef = 'env:GH_OTHER_TOKEN'; allowedRoles = @('deployer'); allowedConnectors = @('*')
                            allowedOperations = @('read', 'approve'); isolationMode = 'strict'
                        }
                    )
                }
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $doc -ExpectedScope 'squad' -Force | Out-Null
                (Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -Role 'backlog-executor' -Provider 'github' -Purpose 'approval' -Operation 'approve' -RequestedConnectionBinding 'gh-work').reasonCode |
                    Should -Be 'connection-target-verification-failed'
                (Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -Role 'backlog-executor' -ConnectorId 'external' -Provider 'github' -Purpose 'approval' -Operation 'approve').reasonCode |
                    Should -Be 'connection-target-verification-failed'
                (Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -Role 'backlog-executor' -Provider 'github' -Purpose 'work' -Operation 'read').binding.bindingId |
                    Should -Be 'gh-work'

                $alpha = Join-Path $fx.SquadRoot 'members/alpha'
                $beta = Join-Path $fx.SquadRoot 'members/beta'
                [void][IO.Directory]::CreateDirectory($alpha)
                [void][IO.Directory]::CreateDirectory($beta)
                        @(
                            '# Squad Federation'
                            '| Sub-squad | Kind | Location |'
                            '| --- | --- | --- |'
                            '| alpha | in-repo | members/alpha/ |'
                        ) -join "`n" | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'federation.md') -Encoding utf8NoBOM
                (Get-SquadConnectionHierarchyPaths -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/alpha' -MemberName 'beta').isSafe |
                    Should -BeFalse
                (Get-SquadConnectionHierarchyPaths -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad/members/beta').isSafe |
                    Should -BeFalse
            }

            It 'BR-F11: derives an approval member only from trusted host context and fails conflicting or unpinnable context' {
                $fx = New-ConnectionTestRepo
                $memberRoot = Join-Path $fx.SquadRoot 'members/alpha'
                [void][IO.Directory]::CreateDirectory($memberRoot)
                        @(
                            '# Squad Federation'
                            '| Sub-squad | Kind | Location |'
                            '| --- | --- | --- |'
                            '| alpha | in-repo | members/alpha/ |'
                        ) -join "`n" | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'federation.md') -Encoding utf8NoBOM
                Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $memberRoot 'connections.json') -ConnectionsObject ([ordered]@{
                        schemaVersion = '1.0'; scope = 'member'; defaultBindings = [ordered]@{}
                        bindings = @([ordered]@{
                            bindingId = 'gh-alpha-approval'; provider = 'github'; serverId = 'gh-alpha'
                            target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'approval' }
                            authRef = 'env:GH_TOKEN'; allowedRoles = @('*'); allowedOperations = @('approve')
                            isolationMode = 'strict'
                        })
                    }) -ExpectedScope 'member' -Force | Out-Null
                $basePayload = [ordered]@{
                    cwd = $fx.RepoRoot; squadRoot = '.copilot-tracking/squad/members/alpha'
                    hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    toolArgs = [ordered]@{ command = 'gh pr merge 355 --repo microsoft/hve-squad purpose=approval' }
                }
                $impactPowerShellCommand = Get-Command powershell.exe -ErrorAction SilentlyContinue
                $impactPowerShell = if ($null -ne $impactPowerShellCommand) {
                    [string]$impactPowerShellCommand.Source
                }
                else {
                    (Get-Process -Id $PID).Path
                }
                $ask = ($basePayload | ConvertTo-Json -Depth 8 -Compress | & $impactPowerShell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1')) -join "`n" | ConvertFrom-Json
                $ask.permissionDecision | Should -Be 'ask'
                $ask.permissionDecisionReason | Should -Match 'member=alpha'
                $ask.permissionDecisionReason | Should -Match 'bindingId=gh-alpha-approval'
                $ask.permissionDecisionReason | Should -Match 'authRefDigest=sha256:[0-9a-f]{64}'

                $basePayload['memberName'] = 'beta'
                $denied = ($basePayload | ConvertTo-Json -Depth 8 -Compress | & $impactPowerShell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1')) -join "`n" | ConvertFrom-Json
                $denied.permissionDecision | Should -Be 'deny'
                $denied.permissionDecisionReason | Should -Match 'connection-member-context-invalid'
            }

            It 'BR-S04: accepts wildcard and alias role authorization and denies omitted or unauthorized roles' {
                $fx = New-ConnectionTestRepo
                $hook = Join-Path $script:RepoRoot 'scripts/plugin-hooks/dispatch-guards.ps1'
                $write = {
                    param([string[]]$Roles)
                    Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject ([ordered]@{
                            schemaVersion = '1.0'; scope = 'squad'; defaultBindings = [ordered]@{}
                            bindings = @([ordered]@{
                                bindingId = 'gh-hook'; provider = 'github'; serverId = 'gh'
                                target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                                authRef = 'env:GH_TOKEN'; allowedRoles = $Roles; allowedOperations = @('read')
                                isolationMode = 'strict'
                            })
                        }) -ExpectedScope 'squad' -Force | Out-Null
                }
                $dispatch = [ordered]@{
                    cwd = $fx.RepoRoot; hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    tool_input = [ordered]@{ agent_type = 'Squad Backlog Executor'; prompt = 'binding=gh-hook Read backlog.' }
                }
                & $write @('*')
                (($dispatch | ConvertTo-Json -Depth 8 -Compress | & pwsh -NoProfile -File $hook) -join "`n") | Should -BeExactly '{}'
                & $write @('squad-backlog-executor')
                (($dispatch | ConvertTo-Json -Depth 8 -Compress | & pwsh -NoProfile -File $hook) -join "`n") | Should -BeExactly '{}'
                & $write @('deployer')
                $denied = ($dispatch | ConvertTo-Json -Depth 8 -Compress | & pwsh -NoProfile -File $hook) -join "`n" | ConvertFrom-Json
                $denied.permissionDecision | Should -Be 'deny'
                $denied.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-role'
            }

            It 'BR-F06/BR-S04: enforces provider and role authorization in the Node hook fallback' {
                $bash = Get-Command bash -ErrorAction SilentlyContinue
                if ($null -eq $bash -or $IsWindows) {
                    Set-ItResult -Skipped -Because 'The Bash hook runs on macOS and Linux hosts; Windows hosts run the PowerShell command.'
                    return
                }
                $fx = New-ConnectionTestRepo
                $hook = Join-Path $script:RepoRoot 'scripts/plugin-hooks/dispatch-guards.sh'
                $connectionPath = Join-Path $fx.SquadRoot 'connections.json'
                $writeBinding = {
                    param([string[]]$Roles)
                    Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath $connectionPath -ConnectionsObject ([ordered]@{
                            schemaVersion = '1.0'; scope = 'squad'; defaultBindings = [ordered]@{}
                            bindings = @([ordered]@{
                                bindingId = 'gh-hook'; provider = 'github'; serverId = 'gh'
                                target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                                authRef = 'env:GH_TOKEN'; allowedRoles = $Roles; allowedOperations = @('read')
                                isolationMode = 'strict'
                            })
                        }) -ExpectedScope 'squad' -Force | Out-Null
                }
                $invokeNode = {
                    param([Collections.IDictionary]$Payload)
                    $previous = [Environment]::GetEnvironmentVariable('HVE_SQUAD_HOOK_NO_PWSH')
                    try {
                        $env:HVE_SQUAD_HOOK_NO_PWSH = '1'
                        $json = $Payload | ConvertTo-Json -Depth 10 -Compress
                        return (($json | & $bash.Source $hook) -join "`n" | ConvertFrom-Json)
                    }
                    finally {
                        if ($null -eq $previous) {
                            Remove-Item Env:\HVE_SQUAD_HOOK_NO_PWSH -ErrorAction SilentlyContinue
                        }
                        else {
                            $env:HVE_SQUAD_HOOK_NO_PWSH = $previous
                        }
                    }
                }
                $dispatch = [ordered]@{
                    cwd = $fx.RepoRoot; hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    tool_input = [ordered]@{ agent_type = 'Squad Backlog Executor'; prompt = 'binding=gh-hook Read backlog.' }
                }
                & $writeBinding @('*')
                $wildcard = & $invokeNode $dispatch
                $wildcard | ConvertTo-Json -Compress | Should -BeExactly '{}'
                & $writeBinding @('squad-backlog-executor')
                $alias = & $invokeNode $dispatch
                $alias | ConvertTo-Json -Compress | Should -BeExactly '{}'
                & $writeBinding @('deployer')
                $roleDenied = & $invokeNode $dispatch
                $roleDenied.permissionDecision | Should -Be 'deny'
                $roleDenied.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-role'

                $connectorDispatch = [ordered]@{
                    cwd = $fx.RepoRoot; hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    tool_input = [ordered]@{ agent_type = 'Squad Connector'; prompt = 'binding=gh-hook Read connector task.' }
                }
                & $writeBinding @('*')
                $connectorDenied = & $invokeNode $connectorDispatch
                $connectorDenied.permissionDecision | Should -Be 'deny'
                $connectorDenied.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-role'

                $providerMismatch = & $invokeNode ([ordered]@{
                    cwd = $fx.RepoRoot
                    squadManaged = $true
                    toolName = 'azure-devops-repo_search_commits'
                    toolArgs = [ordered]@{ project = 'Platform' }
                })
                $providerMismatch.permissionDecision | Should -Be 'deny'
                $providerMismatch.permissionDecisionReason | Should -Match 'connection-binding-not-found'

                Remove-Item -LiteralPath $connectionPath -Force
                $legacyBinding = [ordered]@{
                    bindingId = 'legacy-default'; provider = 'azure-devops'; serverId = 'azure-devops-legacy'
                    target = [ordered]@{ organization = 'contoso'; project = 'Platform' }
                    authRef = 'host:azure-devops-single-target'; allowedRoles = @('*'); allowedConnectors = @()
                    allowedOperations = @('read'); isolationMode = 'legacy-single-target'
                }
                $legacySnapshot = New-SquadConnectionDispatchSnapshot `
                    -Binding $legacyBinding -Scope 'legacy-default' -RepoRoot $fx.RepoRoot `
                    -SessionId 'node-legacy-session' -Role 'researcher' -Operation 'read'
                $legacyRead = & $invokeNode ([ordered]@{
                    cwd = $fx.RepoRoot; sessionId = 'node-legacy-session'; connectionSnapshot = $legacySnapshot
                    toolName = 'azure-devops-repo_search_commits'
                    toolArgs = [ordered]@{ organization = 'contoso'; project = 'Platform' }
                })
                $legacyRead | ConvertTo-Json -Compress | Should -BeExactly '{}'
                $legacyWrite = & $invokeNode ([ordered]@{
                    cwd = $fx.RepoRoot; sessionId = 'node-legacy-session'; connectionSnapshot = $legacySnapshot
                    toolName = 'azure-devops-wit_work_item_write'
                    toolArgs = [ordered]@{ organization = 'contoso'; project = 'Platform' }
                })
                $legacyWrite.permissionDecision | Should -Be 'deny'
                $legacyWrite.permissionDecisionReason | Should -Match 'Squad Connection Setup'
            }

            It 'BR-S02/BR-S03: documents only closed-schema-valid targets and discloses phase-0 outbound root limits' {
                $adoTemplate = [IO.File]::ReadAllText((Join-Path $script:SkillRoot 'mcp.template.json'))
                $adoTemplate | Should -Match 'ado_binding_alpha'
                $adoTemplate | Should -Match '"\$\{input:ado_binding_alpha\}"'
                $adoTemplate | Should -Match 'launch-isolated-host'
                $adoTemplate | Should -Match '"-ServerAlias"'
                $adoTarget = [ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'; bindings = @([ordered]@{
                        bindingId = 'ado'; provider = 'azure-devops'; serverId = 'ado-team-alpha'
                        target = [ordered]@{ organization = 'contoso-alpha'; project = 'Platform'; tenant = 'alpha-tenant' }
                        authRef = 'env:ADO_MCP_AUTH_TOKEN_ALPHA'; allowedRoles = @('*')
                        allowedOperations = @('read'); isolationMode = 'strict'
                    })
                }
                (Test-SquadConnectionBindingSchema -InputObject $adoTarget -ExpectedScope 'squad').valid | Should -BeTrue

                $outbound = [IO.File]::ReadAllText((Join-Path $script:SkillRoot 'mcp-server.template.json'))
                $outbound | Should -Match 'an outbound alias alone is not a connection'
                $genericTarget = [ordered]@{
                    schemaVersion = '1.0'; scope = 'squad'; bindings = @([ordered]@{
                        bindingId = 'outbound'; provider = 'generic-mcp'; serverId = 'hve-squad'
                        target = [ordered]@{ serverName = 'hve-squad'; endpointNamespace = 'hve-squad-alpha'; targetScope = 'repo/owner/name'; resourceId = 'squad/default' }
                        authRef = 'host:local-squad'; allowedRoles = @('*'); allowedOperations = @('read'); isolationMode = 'strict'
                    })
                }
                (Test-SquadConnectionBindingSchema -InputObject $genericTarget -ExpectedScope 'squad').valid | Should -BeTrue
            }
    }

    It 'accepts empty bindings and preserves unbound notifications under the packaged Windows PowerShell runtime' {
        $fx = New-ConnectionTestRepo
        $windowsPowerShell = Get-Command powershell.exe -ErrorAction SilentlyContinue
        if ($null -eq $windowsPowerShell) {
            Set-ItResult -Skipped -Because 'Windows PowerShell is unavailable on this host.'
            return
        }
        [ordered]@{
            schemaVersion = '1.0'
            scope = 'squad'
            defaultBindings = [ordered]@{}
            bindings = @()
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'connections.json') -Encoding utf8NoBOM
        $payload = [ordered]@{
            cwd          = $fx.RepoRoot
            squadManaged = $true
            toolArgs = [ordered]@{
                command = 'gh issue comment 298 --repo microsoft/hve-squad --body test purpose=notify'
            }
        } | ConvertTo-Json -Depth 8 -Compress

        $notify = ($payload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/notification-audit.ps1'
            )) -join "`n" | ConvertFrom-Json
        $notify.PSObject.Properties['permissionDecision'] | Should -BeNullOrEmpty

        $impact = ($payload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1'
            )) -join "`n" | ConvertFrom-Json
        $impact.permissionDecision | Should -Be 'deny'
        $impact.permissionDecisionReason | Should -Match 'Squad Connection Setup'
        $impact.permissionDecisionReason | Should -Match 'Do not retry'

        $active = [ordered]@{
            schemaVersion = '1.0'
            scope = 'squad'
            defaultBindings = [ordered]@{}
            bindings = @(
                [ordered]@{
                    bindingId = 'gh-notify'
                    provider = 'github'
                    serverId = 'github-mcp'
                    target = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef = 'env:GH_TOKEN'
                    allowedRoles = @('*')
                    allowedOperations = @('notify')
                    isolationMode = 'strict'
                }
            )
        }
        $active | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'connections.json') -Encoding utf8NoBOM
        $activeNotify = ($payload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/notification-audit.ps1'
            )) -join "`n" | ConvertFrom-Json
        $activeNotify.PSObject.Properties['permissionDecision'] | Should -BeNullOrEmpty

        $impactSnapshotPayload = [ordered]@{
            cwd          = $fx.RepoRoot
            squadManaged = $true
            toolArgs = [ordered]@{
                command = 'gh pr edit 355 --repo microsoft/hve-squad --body test'
                connectionSnapshot = [ordered]@{ bindingId = 'gh-notify' }
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $impactSnapshot = ($impactSnapshotPayload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1'
            )) -join "`n" | ConvertFrom-Json
        $impactSnapshot.permissionDecision | Should -Be 'deny'
        $impactSnapshot.permissionDecisionReason | Should -Match 'connection-binding-unauthorized-operation'
    }

    It 'handles Windows verbatim \\?\ cwd paths under Windows PowerShell 5.1 across plugin hooks' {
        $fx = New-ConnectionTestRepo
        $windowsPowerShell = Get-Command powershell.exe -ErrorAction SilentlyContinue
        if ($null -eq $windowsPowerShell) {
            Set-ItResult -Skipped -Because 'Windows PowerShell is unavailable on this host.'
            return
        }

        $verbatimRepoRoot = "\\?\$($fx.RepoRoot)"

        # Benign standalone command must get no decision (regression: Join-Path failed on \\?\ in PS 5.1)
        $benignPayload = [ordered]@{
            cwd = $verbatimRepoRoot
            toolArgs = [ordered]@{
                command = 'Get-Date -Format o'
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $benignResult = ($benignPayload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1'
            )) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $benignResult.Trim() | Should -BeExactly '{}'

        # Connection-bound command must resolve connections.json cleanly under \\?\ cwd
        [ordered]@{
            schemaVersion = '1.0'
            scope = 'squad'
            defaultBindings = [ordered]@{}
            bindings = @()
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'connections.json') -Encoding utf8NoBOM

        $notifyPayload = [ordered]@{
            cwd          = $verbatimRepoRoot
            squadManaged = $true
            toolArgs = [ordered]@{
                command = 'gh issue comment 298 --repo microsoft/hve-squad --body test purpose=notify'
            }
        } | ConvertTo-Json -Depth 8 -Compress
        $impactResult = ($notifyPayload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1'
            )) -join "`n" | ConvertFrom-Json
        $impactResult.permissionDecision | Should -Be 'deny'
        $impactResult.permissionDecisionReason | Should -Match 'Squad Connection Setup'

        $notifyAudit = ($notifyPayload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/notification-audit.ps1'
            )) -join "`n" | ConvertFrom-Json
        $notifyAudit.PSObject.Properties['permissionDecision'] | Should -BeNullOrEmpty

        # session-start-check.ps1 must detect squad state under \\?\ cwd
        '# Team' | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'team.md') -Encoding utf8NoBOM
        '{"status":"idle"}' | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'state.json') -Encoding utf8NoBOM
        $sessionPayload = [ordered]@{ cwd = $verbatimRepoRoot } | ConvertTo-Json -Compress
        $sessionResult = ($sessionPayload | & $windowsPowerShell.Source -NoProfile -ExecutionPolicy Bypass -File (
                Join-Path $script:RepoRoot 'scripts/plugin-hooks/session-start-check.ps1'
            )) -join "`n" | ConvertFrom-Json
        $sessionResult.additionalContext | Should -Match 'Squad state detected: single squad'
    }

    It 'RV-001: enforces disk-backed closed-schema connections.json in SquadWatch.Delivery.ps1' {
        $fx = New-ConnectionTestRepo
        Import-Module (Join-Path $script:ScriptsRoot 'SquadWatch.psm1') -Force

        $watchDoc = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                providers = [ordered]@{ 'github' = 'gh-watch' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'gh-watch'
                    provider          = 'github'
                    serverId          = 'github-mcp'
                    status            = 'active'
                    target            = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef           = 'env:GH_WATCH_TOKEN'
                    allowedRoles      = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $watchDoc -ExpectedScope 'squad' -Force | Out-Null

        $okWatch = Test-SquadWatchConnectionTarget -Owner 'microsoft' -Repo 'hve-squad' -Purpose 'work' -Operation 'write' -WorkspaceRoot $fx.RepoRoot -RequestedConnectionBinding 'gh-watch' -OverrideSource 'workflow'
        $okWatch.Ok | Should -BeTrue
        $okWatch.BindingId | Should -Be 'gh-watch'
        $okWatch.TargetFingerprint | Should -Match '^sha256:[0-9a-f]{64}$'

        $credentialDrift = Test-SquadWatchConnectionTarget -Owner 'microsoft' -Repo 'hve-squad' -Purpose 'work' -Operation 'write' -WorkspaceRoot $fx.RepoRoot -RequestedConnectionBinding 'gh-watch' -OverrideSource 'workflow' -ExpectedAuthRef 'env:GH_TOKEN'
        $credentialDrift.Ok | Should -BeFalse
        $credentialDrift.ReasonCode | Should -Be 'connection-auth-reference-drift'

        # Missing RequestedConnectionBinding fails closed
        $missingWatch = Test-SquadWatchConnectionTarget -Owner 'microsoft' -Repo 'hve-squad' -Purpose 'work' -Operation 'write' -WorkspaceRoot $fx.RepoRoot -RequestedConnectionBinding 'missing-binding' -OverrideSource 'workflow'
        $missingWatch.Ok | Should -BeFalse
        $missingWatch.ReasonCode | Should -Be 'connection-binding-not-found'

        # Mismatched target repository fails closed
        $mismatchWatch = Resolve-SquadWatchDelivery -Context ([ordered]@{
            EventName                  = 'issues'
            Owner                      = 'contoso'
            Repo                       = 'other-repo'
            ActorPermission            = 'write'
            IssueNumber                = 298
            WorkspaceRoot              = $fx.RepoRoot
            RequestedConnectionBinding = 'gh-watch'
            OverrideSource             = 'workflow'
        })
        $mismatchWatch.Authorized | Should -BeFalse
        $mismatchWatch.ConnectionTargetVerified | Should -BeFalse
        $mismatchWatch.ConnectionReasonCode | Should -Be 'connection-target-verification-failed'

        $memberRoot = Join-Path $fx.SquadRoot 'members/broken-watch'
        [void][IO.Directory]::CreateDirectory($memberRoot)
        [ordered]@{
            schemaVersion = '9.9'
            scope = 'member'
            bindings = @()
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $memberRoot 'connections.json') -Encoding utf8NoBOM
        $invalidHigherScope = Test-SquadWatchConnectionTarget `
            -Owner 'microsoft' -Repo 'hve-squad' -Purpose 'work' -Operation 'write' `
            -WorkspaceRoot $fx.RepoRoot -MemberRoot $memberRoot `
            -RequestedConnectionBinding 'gh-watch' -OverrideSource 'workflow'
        $invalidHigherScope.Ok | Should -BeFalse
        $invalidHigherScope.ReasonCode | Should -Be 'connection-schema-invalid'
    }

    It 'enforces the admitted target and credential before push, PR update, approval, and notification commands' {
        $fx = New-ConnectionTestRepo
        $impactPs1 = Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.ps1'
        $impactSh = Join-Path $script:RepoRoot 'scripts/plugin-hooks/impactful-action-gate.sh'
        $notifyPs1 = Join-Path $script:RepoRoot 'scripts/plugin-hooks/notification-audit.ps1'
        $notifySh = Join-Path $script:RepoRoot 'scripts/plugin-hooks/notification-audit.sh'
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot '.git'))
        @'
[remote "origin"]
    url = https://github.com/microsoft/hve-squad.git
[remote "fork"]
    url = https://github.com/contoso/other.git
[remote "dual"]
    url = https://github.com/microsoft/hve-squad.git
    pushurl = https://github.com/contoso/other.git
[alias]
    ship = push
'@ | Set-Content -LiteralPath (Join-Path $fx.RepoRoot '.git/config') -Encoding utf8NoBOM
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject ([ordered]@{
                schemaVersion = '1.0'
                scope         = 'squad'
                defaultBindings = [ordered]@{ providers = [ordered]@{ 'github' = 'gh-work' } }
                bindings      = @(
                    [ordered]@{
                        bindingId         = 'gh-work'
                        provider          = 'github'
                        serverId          = 'github-mcp-server'
                        target            = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                        authRef           = 'env:GH_TOKEN'
                        allowedRoles      = @('*')
                        allowedOperations = @('write', 'approve', 'notify')
                        isolationMode     = 'strict'
                    },
                    [ordered]@{
                        bindingId         = 'gh-approval'
                        provider          = 'github'
                        serverId          = 'github-approval'
                        target            = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'approval' }
                        authRef           = 'env:GH_TOKEN'
                        allowedRoles      = @('*')
                        allowedOperations = @('approve')
                        isolationMode     = 'strict'
                    }
                )
            }) -ExpectedScope 'squad' -Force | Out-Null

        $invokeGate = {
            param([string]$Command)
            $payload = [ordered]@{
                cwd          = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs = [ordered]@{ command = $Command }
            } | ConvertTo-Json -Depth 8 -Compress
            ($payload | & pwsh -NoProfile -File $impactPs1) -join "`n" | ConvertFrom-Json
        }
        (& $invokeGate 'git push origin HEAD:refs/heads/test-298').permissionDecision | Should -Be 'ask'
        (& $invokeGate "git 'push' origin HEAD:refs/heads/test-298").permissionDecision | Should -Be 'ask'
        (& $invokeGate 'git --work-tree . push origin HEAD:refs/heads/test-298').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'git -c foo.bar=baz push origin HEAD:refs/heads/test-298').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'git -c alias.ship=push ship origin HEAD:refs/heads/test-298').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'git ship origin HEAD:refs/heads/test-298').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'git push fork HEAD:refs/heads/test-298').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'git push dual HEAD:refs/heads/test-298').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh pr edit 355 --repo contoso/other --body test').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh pr edit 355 --repo=contoso/other --body test').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh pr edit 355 -Rcontoso/other --body test').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh pr edit 355 -Rmicrosoft/hve-squad -Rcontoso/other --body test').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh pr review 355 --approve --repo contoso/other purpose=approval').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh issue comment 298 --repo contoso/other --body test purpose=notify').permissionDecision | Should -Be 'deny'
        $notifyPayload = [ordered]@{
            cwd          = $fx.RepoRoot
            squadManaged = $true
            toolArgs = [ordered]@{ command = 'gh issue comment 298 --repo microsoft/hve-squad --body test purpose=notify' }
        } | ConvertTo-Json -Depth 8 -Compress
        $notifyExact = ($notifyPayload | & pwsh -NoProfile -File $notifyPs1) -join "`n" | ConvertFrom-Json
        $notifyExact.PSObject.Properties['permissionDecision'] | Should -BeNullOrEmpty

        $bashCmd = Get-Command bash -ErrorAction SilentlyContinue
        if ($null -ne $bashCmd -and -not $IsWindows) {
            $payload = [ordered]@{
                cwd          = $fx.RepoRoot
                squadManaged = $true
                toolArgs = [ordered]@{ command = 'gh pr edit 355 --repo contoso/other --body test' }
            } | ConvertTo-Json -Depth 8 -Compress
            $shMismatch = ($payload | & bash $impactSh) -join "`n" | ConvertFrom-Json
            $shMismatch.permissionDecision | Should -Be 'deny'
            $shMismatch.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
            $remotePayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs = [ordered]@{ command = 'git push fork HEAD:refs/heads/test-298' }
            } | ConvertTo-Json -Depth 8 -Compress
            ($remotePayload | & bash $impactSh) -join "`n" | ConvertFrom-Json |
                ForEach-Object {
                    $_.permissionDecision | Should -Be 'deny'
                    $_.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
                }
            $pushUrlPayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs = [ordered]@{ command = 'git push dual HEAD:refs/heads/test-298' }
            } | ConvertTo-Json -Depth 8 -Compress
            (($pushUrlPayload | & bash $impactSh) -join "`n" | ConvertFrom-Json).permissionDecisionReason |
                Should -Match 'connection-target-verification-failed'
            $aliasPushPayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs = [ordered]@{ command = 'git ship origin HEAD:refs/heads/test-298' }
            } | ConvertTo-Json -Depth 8 -Compress
            (($aliasPushPayload | & bash $impactSh) -join "`n" | ConvertFrom-Json).permissionDecision |
                Should -Be 'deny'
            $equalsRepoPayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolArgs = [ordered]@{ command = 'gh pr edit 355 --repo=contoso/other --body test' }
            } | ConvertTo-Json -Depth 8 -Compress
            (($equalsRepoPayload | & bash $impactSh) -join "`n" | ConvertFrom-Json).permissionDecision |
                Should -Be 'deny'
            $compactRepoPayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolArgs = [ordered]@{ command = 'gh pr edit 355 -Rcontoso/other --body test' }
            } | ConvertTo-Json -Depth 8 -Compress
            (($compactRepoPayload | & bash $impactSh) -join "`n" | ConvertFrom-Json).permissionDecision |
                Should -Be 'deny'
            $repeatedRepoPayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                toolArgs = [ordered]@{ command = 'gh pr edit 355 -Rmicrosoft/hve-squad -Rcontoso/other --body test' }
            } | ConvertTo-Json -Depth 8 -Compress
            (($repeatedRepoPayload | & bash $impactSh) -join "`n" | ConvertFrom-Json).permissionDecision |
                Should -Be 'deny'
            $explicitBindingPayload = [ordered]@{
                cwd = $fx.RepoRoot
                squadManaged = $true
                connectionBindingId = 'gh-approval'
                hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                toolArgs = [ordered]@{ command = 'gh pr edit 355 --repo microsoft/hve-squad --body test' }
            }
            $explicitPs = ($explicitBindingPayload | ConvertTo-Json -Depth 8 -Compress | & pwsh -NoProfile -File $impactPs1) -join "`n" | ConvertFrom-Json
            $explicitPs.permissionDecision | Should -Be 'deny'
            $explicitPs.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
            $explicitSh = (($explicitBindingPayload | ConvertTo-Json -Depth 8 -Compress | & bash $impactSh) -join "`n" | ConvertFrom-Json)
            $explicitSh.permissionDecision | Should -Be 'deny'
            $shNotifyExact = ($notifyPayload | & bash $notifySh) -join "`n" | ConvertFrom-Json
            $shNotifyExact.PSObject.Properties['permissionDecision'] | Should -BeNullOrEmpty
        }
    }

    It 'RV-002: resolves workspace-scoped connections from .copilot-tracking/squad/workspace-connections.json in connector preflight' {
        $fx = New-ConnectionTestRepo
        . (Join-Path $script:ScriptsRoot 'Resolve-SquadConnectorDispatch.ps1')

        [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot 'connectors'))
        [ordered]@{
            connectorId            = 'ws-conn'
            schemaVersion          = '1.1'
            endpointKind           = 'agent'
            transport              = 'file'
            capabilities           = @('Bounded implementation')
            roles                  = @('researcher')
            dropPath               = '.connector-drops/ws'
            deadlineMinutesDefault = 30
            retryCapDefault        = 2
            contact                = 'ops@contoso.example'
            version                = '1.0.0'
            connectionCapabilities = [ordered]@{
                requiresConnectionBinding = $true
                supportedProviders        = @('azure-devops')
                supportsSnapshotPin       = $true
            }
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $fx.RepoRoot 'connectors/manifest.json') -Encoding utf8NoBOM

        @"
## Members
| Role | Agent Name (Primary) | Member Name |
| --- | --- | --- |
| researcher | Squad Researcher | Original |

## Connector Bindings
| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bind-ws | ws-conn | connectors/manifest.json | agent | replace | role | role:researcher/Original | ExtResearcher | - | - | ask |
"@ | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'team.md') -Encoding utf8NoBOM

        $wsPending = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'workspace'
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-ws' = 'ws-ado-pending' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ws-ado-pending'
                    provider          = 'azure-devops'
                    serverId          = 'ado-ws'
                    status            = 'pending-connection-binding-298'
                    target            = [ordered]@{ organization = 'contoso-ws'; project = 'WsProj' }
                    authRef           = 'env:ADO_WS_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'workspace-connections.json') -ConnectionsObject $wsPending -ExpectedScope 'workspace' -Force | Out-Null

        $wsCheck = Resolve-SquadConnectorExecution -TeamPath (Join-Path $fx.SquadRoot 'team.md') -Role 'researcher'
        $wsCheck.Status | Should -Be 'error'
        $wsCheck.Reason | Should -Be 'pending-connection-binding-298'
    }

    It 'does not block an unbound file connector because unrelated connection bindings are pending' {
        $fx = New-ConnectionTestRepo
        . (Join-Path $script:ScriptsRoot 'Resolve-SquadConnectorDispatch.ps1')
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot 'connectors'))
        [ordered]@{
            connectorId            = 'local-file-only'
            schemaVersion          = '1.1'
            endpointKind           = 'agent'
            transport              = 'file'
            capabilities           = @('Local file work')
            roles                  = @('researcher')
            dropPath               = '.connector-drops/local-file'
            deadlineMinutesDefault = 30
            retryCapDefault        = 2
            contact                = 'ops@contoso.example'
            version                = '1.0.0'
            connectionCapabilities = [ordered]@{
                requiresConnectionBinding = $false
                supportedProviders        = @()
                supportsSnapshotPin       = $false
            }
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $fx.RepoRoot 'connectors/local-file.json') -Encoding utf8NoBOM
        @"
## Members
| Role | Agent Name (Primary) | Member Name |
| --- | --- | --- |
| researcher | Squad Researcher | Original |

## Connector Bindings
| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| local-file-binding | local-file-only | connectors/local-file.json | agent | replace | role | role:researcher/Original | FileResearcher | - | - | connector |
"@ | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'team.md') -Encoding utf8NoBOM
        $pending = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                connectors = [ordered]@{}
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'unrelated-pending'
                    provider          = 'azure-devops'
                    serverId          = 'unrelated-ado'
                    status            = 'pending-connection-binding-298'
                    target            = [ordered]@{ organization = 'pending-org'; project = 'PendingProject' }
                    authRef           = 'env:ADO_PENDING'
                    allowedRoles      = @('backlog-executor')
                    allowedConnectors = @('other-connector')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $pending -ExpectedScope 'squad' -Force | Out-Null
        $resolved = Resolve-SquadConnectorExecution -TeamPath (Join-Path $fx.SquadRoot 'team.md') -Role 'researcher' -Execution 'connector:local-file-binding' -Unattended $true
        $resolved.Status | Should -Be 'ok' -Because $resolved.Reason
        $resolved.PSObject.Properties['ConnectionSnapshot'] | Should -BeNullOrEmpty
    }

    It 'RV-010: Doctor returns connections-connector-drift rather than execution error for missing binding and detects authRef-only drift from compact connector state' {
        $fx = New-ConnectionTestRepo
        . (Join-Path $script:ScriptsRoot 'Resolve-SquadConnectorDispatch.ps1')
        . (Join-Path $script:ScriptsRoot 'Invoke-SquadConnectorDispatch.ps1')
        $doctorScript = Join-Path $script:ScriptsRoot 'Invoke-SquadDoctor.ps1'

        [void][IO.Directory]::CreateDirectory((Join-Path $fx.RepoRoot 'connectors'))
        [ordered]@{
            connectorId            = 'rv010-conn'
            schemaVersion          = '1.1'
            endpointKind           = 'agent'
            transport              = 'file'
            capabilities           = @('Bounded implementation')
            roles                  = @('researcher')
            dropPath               = '.connector-drops/rv010'
            deadlineMinutesDefault = 30
            retryCapDefault        = 2
            contact                = 'ops@contoso.example'
            version                = '1.0.0'
            connectionCapabilities = [ordered]@{
                requiresConnectionBinding = $true
                supportedProviders        = @('azure-devops')
                supportsSnapshotPin       = $true
            }
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $fx.RepoRoot 'connectors/manifest.json') -Encoding utf8NoBOM

        @"
## Members
| Role | Agent Name (Primary) | Member Name |
| --- | --- | --- |
| researcher | Squad Researcher | Original |

## Connector Bindings
| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bind-rv010 | rv010-conn | connectors/manifest.json | agent | replace | role | role:researcher/Original | ExtResearcher | - | - | ask |
"@ | Set-Content -LiteralPath (Join-Path $fx.SquadRoot 'team.md') -Encoding utf8NoBOM

        $initialConn = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-rv010' = 'ado-rv010' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ado-rv010'
                    provider          = 'azure-devops'
                    serverId          = 'ado-rv010'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'contoso-rv010'; project = 'Rv010Proj' }
                    authRef           = 'env:ADO_RV010_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $initialConn -ExpectedScope 'squad' -Force | Out-Null

        $pub = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                workspaceRoot   = $fx.RepoRoot
                squadRoot       = '.copilot-tracking/squad'
                teamPath        = '.copilot-tracking/squad/team.md'
                manifestPath    = 'connectors/manifest.json'
                connectorId     = 'rv010-conn'
                bindingId       = 'bind-rv010'
                executionChoice = 'connector:bind-rv010'
                role            = 'researcher'
                deliverableRoot = '.copilot-tracking/research'
                task            = 'Assess RV-010.'
                allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
            })
        $pub.status | Should -Be 'awaiting'

        $statePath = Join-Path $fx.RepoRoot ".connector-drops/rv010/.squad-connector/$($pub.taskId).state.json"
        $persistedState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        $persistedState.connectionSnapshot.scope | Should -Be 'request-override'
        $persistedState.connectionSnapshot.sourceScope | Should -Be 'squad'
        $persistedState.connectionSnapshot.authRefDigest | Should -Match '^sha256:[0-9a-f]{64}$'

        # 1. Mutate only authRef in connections.json -> Doctor detects authRef-only drift from compact connector state
        $authRotatedConn = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-rv010' = 'ado-rv010' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ado-rv010'
                    provider          = 'azure-devops'
                    serverId          = 'ado-rv010'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'contoso-rv010'; project = 'Rv010Proj' }
                    authRef           = 'env:ADO_RV010_TOKEN_ROTATED'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $authRotatedConn -ExpectedScope 'squad' -Force | Out-Null

        $docAuthRaw = & $doctorScript -RepoRoot $fx.RepoRoot -SquadRoot $fx.SquadRoot
        $docAuth = $docAuthRaw | ConvertFrom-Json
        $docAuth.status | Should -Be 'attention'
        @($docAuth.findings | Where-Object { $_.id -eq 'execution' }).Count | Should -Be 0
        @($docAuth.findings | Where-Object {
                $_.id -eq 'connections-connector-drift' -and
                $_.status -eq 'fail' -and
                $_.detail -match 'drifts from current connections\.json \(connection-identity-drift\)'
            }).Count | Should -Be 1

        # 2. Missing binding with compact snapshot (sourceScope='squad') -> Doctor emits missing-binding drift, not execution error
        $missingBindingConn = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'bind-rv010' = 'ado-rv010-other' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ado-rv010-other'
                    provider          = 'azure-devops'
                    serverId          = 'ado-rv010-other'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'contoso-rv010'; project = 'Rv010Proj' }
                    authRef           = 'env:ADO_RV010_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $missingBindingConn -ExpectedScope 'squad' -Force | Out-Null

        $docMissingRaw = & $doctorScript -RepoRoot $fx.RepoRoot -SquadRoot $fx.SquadRoot
        $docMissing = $docMissingRaw | ConvertFrom-Json
        $docMissing.status | Should -Be 'attention'
        @($docMissing.findings | Where-Object { $_.id -eq 'execution' }).Count | Should -Be 0
        @($docMissing.findings | Where-Object {
                $_.id -eq 'connections-connector-drift' -and
                $_.status -eq 'fail' -and
                $_.detail -match "references missing binding 'ado-rv010' \(connection-identity-drift\)"
            }).Count | Should -Be 1

        # 3. Missing binding when compact snapshot has request-override/session-default scope without sourceScope ($pinnedFileScope empty)
        $stateDict = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json -AsHashtable
        $stateDict['connectionSnapshot']['scope'] = 'session-default'
        [void]$stateDict['connectionSnapshot'].Remove('sourceScope')
        $stateDict | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $statePath -Encoding utf8NoBOM

        $docNoSourceScopeRaw = & $doctorScript -RepoRoot $fx.RepoRoot -SquadRoot $fx.SquadRoot
        $docNoSourceScope = $docNoSourceScopeRaw | ConvertFrom-Json
        $docNoSourceScope.status | Should -Be 'attention'
        @($docNoSourceScope.findings | Where-Object { $_.id -eq 'execution' }).Count | Should -Be 0
        @($docNoSourceScope.findings | Where-Object {
                $_.id -eq 'connections-connector-drift' -and
                $_.status -eq 'fail' -and
                $_.detail -match "references missing binding 'ado-rv010' \(connection-identity-drift\)"
            }).Count | Should -Be 1

        # 4. Resume validation detects authRef-only drift and quarantines the task
        $stateDict['connectionSnapshot']['scope'] = 'request-override'
        $stateDict['connectionSnapshot']['sourceScope'] = 'squad'
        $stateDict | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $statePath -Encoding utf8NoBOM
        Write-SquadConnectionsFile -RepoRoot $fx.RepoRoot -DestinationPath (Join-Path $fx.SquadRoot 'connections.json') -ConnectionsObject $authRotatedConn -ExpectedScope 'squad' -Force | Out-Null

        $resume = Invoke-SquadConnectorDispatch -InputObject ([ordered]@{
                workspaceRoot   = $fx.RepoRoot
                squadRoot       = '.copilot-tracking/squad'
                teamPath        = '.copilot-tracking/squad/team.md'
                manifestPath    = 'connectors/manifest.json'
                connectorId     = 'rv010-conn'
                bindingId       = 'bind-rv010'
                executionChoice = 'connector:bind-rv010'
                taskId          = $pub.taskId
                role            = 'researcher'
                deliverableRoot = '.copilot-tracking/research'
                task            = 'Assess RV-010.'
                allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
            })
        $resume.status | Should -Be 'failed'
        $resume.reasons | Should -Contain 'connection-identity-drift'
        $resume.quarantineReason | Should -Be 'connection-identity-drift'
    }
}
