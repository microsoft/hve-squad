#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).ProviderPath
    $script:Scripts = Join-Path $script:Root 'squad-src/.github/skills/squad/scripts'
    $script:TempRoot = Join-Path ([IO.Path]::GetTempPath()) ("conn-lifecycle-{0}" -f [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($script:TempRoot)

    Import-Module (Join-Path $script:Scripts 'SquadConnectionBinding.psm1') -Force
    Import-Module (Join-Path $script:Scripts 'SquadProviderAdapter.psm1') -Force
    Import-Module (Join-Path $script:Scripts 'SquadCoordinator.psm1') -Force
    Import-Module (Join-Path $script:Scripts 'SquadPromotion.psm1') -Force
    Import-Module (Join-Path $script:Scripts 'SquadPortability.psm1') -Force

    function Invoke-LifecycleScript {
        param(
            [Parameter(Mandatory)][string]$ScriptName,
            [string[]]$Arguments = @()
        )
        $scriptPath = Join-Path $script:Scripts $ScriptName
        $output = & pwsh -NoProfile -File $scriptPath @Arguments 2>&1 | Out-String
        [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output   = $output
        }
    }
}

AfterAll {
    if ($script:TempRoot -and (Test-Path -LiteralPath $script:TempRoot)) {
        Remove-Item -LiteralPath $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'End-to-End Connection Binding Lifecycle (Init, Federation, Promotion, Portability)' {
    It 'seeds connections.json across federation init and rewrites member scope to squad on single-member collapse' {
        $repo = Join-Path $script:TempRoot ("fed-{0}" -f [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($repo)
        $choicesPath = Join-Path $repo 'choices.json'
        $payloadPath = Join-Path $repo 'payload.json'

        $choices = [ordered]@{
            confirmed    = $true
            runId        = 'fed-conn-lifecycle'
            naming       = 'skip'
            notify       = @{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = ''
            connections  = [ordered]@{
                schemaVersion   = '1.0'
                scope           = 'squad'
                defaultBindings = [ordered]@{
                    roles        = [ordered]@{ 'backlog-executor' = 'root-gh' }
                    capabilities = [ordered]@{}
                    connectors   = [ordered]@{}
                    providers    = [ordered]@{ 'github' = 'root-gh' }
                }
                bindings        = @(
                    [ordered]@{
                        bindingId         = 'root-gh'
                        provider          = 'github'
                        serverId          = 'github-mcp-server'
                        target            = [ordered]@{ host = 'github.com'; account = 'contoso'; repository = 'platform'; purpose = 'work' }
                        authRef           = 'gh:contoso-platform'
                        allowedRoles      = @('backlog-executor')
                        allowedOperations = @('read', 'write')
                        isolationMode     = 'strict'
                    }
                )
            }
            subSquads    = @(
                [ordered]@{
                    name        = 'alpha'
                    profile     = 'default'
                    description = 'Alpha sub-squad'
                    owner       = 'test'
                    routes      = @(@{ pattern = 'alpha'; parallelEligible = $false })
                    connections = [ordered]@{
                        schemaVersion   = '1.0'
                        scope           = 'member'
                        defaultBindings = [ordered]@{
                            roles        = [ordered]@{ 'backlog-executor' = 'alpha-ado' }
                            capabilities = [ordered]@{}
                            connectors   = [ordered]@{}
                            providers    = [ordered]@{ 'azure-devops' = 'alpha-ado' }
                        }
                        bindings        = @(
                            [ordered]@{
                                bindingId         = 'alpha-ado'
                                provider          = 'azure-devops'
                                serverId          = 'azure-devops'
                                target            = [ordered]@{
                                    organization = 'contoso-alpha'
                                    project      = 'AlphaProj'
                                }
                                authRef           = 'az:contoso-alpha'
                                allowedRoles      = @('backlog-executor')
                                allowedOperations = @('read', 'write')
                                isolationMode     = 'strict'
                            }
                        )
                    }
                }
            )
        }
        $choices | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $choicesPath -Encoding utf8NoBOM

        $prep = Invoke-LifecycleScript -ScriptName 'Get-SquadFederationInitPlan.ps1' -Arguments @(
            '-RepoRoot', $repo, '-ChoicesPath', $choicesPath, '-PayloadPath', $payloadPath
        )
        $prep.ExitCode | Should -Be 0 -Because $prep.Output
        $receipt = $prep.Output | ConvertFrom-Json

        $init = Invoke-LifecycleScript -ScriptName 'Initialize-SquadFederation.ps1' -Arguments @(
            '-RepoRoot', $repo, '-PayloadPath', $payloadPath,
            '-ExpectedPayloadSha256', $receipt.payloadSha256, '-Confirmed'
        )
        $init.ExitCode | Should -Be 0 -Because $init.Output

        $rootConnPath = Join-Path $repo '.copilot-tracking/squad/connections.json'
        $alphaConnPath = Join-Path $repo '.copilot-tracking/squad/members/alpha/connections.json'
        Test-Path -LiteralPath $rootConnPath | Should -BeTrue
        Test-Path -LiteralPath $alphaConnPath | Should -BeTrue

        # Promote a plain squad into a federation and verify scope rewrite ('squad' -> 'member')
        $plainRepo = Join-Path $script:TempRoot ("plain-promote-{0}" -f [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($plainRepo)
        $plainInitPath = Join-Path $plainRepo 'plain-init.json'
        [ordered]@{
            squadRoot   = '.copilot-tracking/squad'
            runId       = 'plain-promote-298'
            provenance  = 'Software Development'
            roster      = @(
                [ordered]@{
                    Role                   = 'lead'
                    'Member Name'          = ''
                    'Agent Name (Primary)' = 'Squad Lead'
                    'Alternate Agents'     = '(none)'
                    'Selection Cue'        = 'Plan implementation'
                    Invocation             = 'task'
                    'Model Tier'           = 'default'
                    'Deliverable Root'     = '.copilot-tracking/plans/'
                },
                [ordered]@{
                    Role                   = 'scribe'
                    'Member Name'          = ''
                    'Agent Name (Primary)' = 'Squad Scribe'
                    'Alternate Agents'     = '-'
                    'Selection Cue'        = 'Persist squad state'
                    Invocation             = 'task'
                    'Model Tier'           = 'fast'
                    'Deliverable Root'     = '(squad state)'
                }
            )
            connections = [ordered]@{
                schemaVersion = '1.0'
                scope         = 'squad'
                bindings      = @(
                    [ordered]@{
                        bindingId         = 'plain-ado'
                        provider          = 'azure-devops'
                        serverId          = 'azure-devops'
                        target            = [ordered]@{ organization = 'contoso-plain'; project = 'PlainProj' }
                        authRef           = 'az:contoso-plain'
                        allowedRoles      = @('lead')
                        allowedOperations = @('read')
                        isolationMode     = 'strict'
                    }
                )
            }
            usage       = @(
                [ordered]@{
                    actor       = 'coordinator'
                    consumption = [ordered]@{
                        model              = 'unknown'
                        model_source       = 'unresolved'
                        priced_as          = 'Claude Sonnet 4.6'
                        model_tier         = 'default'
                        internal_turns     = 0
                        input_tokens       = 0
                        cached_tokens      = 0
                        cache_write_tokens = 0
                        output_tokens      = 0
                        basis              = 'tier-default'
                    }
                }
            )
        } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $plainInitPath -Encoding utf8NoBOM
        $plainInit = Invoke-LifecycleScript -ScriptName 'Initialize-Squad.ps1' -Arguments @('-RepoRoot', $plainRepo, '-PayloadPath', $plainInitPath)
        $plainInit.ExitCode | Should -Be 0 -Because $plainInit.Output
        Remove-Item -LiteralPath $plainInitPath -Force
        Write-SquadConnectionsFile -RepoRoot $plainRepo -DestinationPath '.copilot-tracking/squad/workspace-connections.json' -ConnectionsObject ([ordered]@{
                schemaVersion = '1.0'
                scope         = 'workspace'
                bindings      = @(
                    [ordered]@{
                        bindingId         = 'plain-workspace'
                        provider          = 'github'
                        serverId          = 'github-workspace'
                        target            = [ordered]@{ host = 'github.com'; account = 'contoso'; repository = 'workspace'; purpose = 'work' }
                        authRef           = 'env:GH_WORKSPACE'
                        allowedRoles      = @('*')
                        allowedOperations = @('read')
                        isolationMode     = 'strict'
                    }
                )
            }) -ExpectedScope 'workspace' -Force | Out-Null

        $promotePlanPath = Join-Path $script:TempRoot 'promote-plan.json'
        $promotePlanRes = Invoke-LifecycleScript -ScriptName 'Get-SquadPromotionPlan.ps1' -Arguments @(
            '-RepoRoot', $plainRepo, '-Name', 'core-member', '-PlanPath', $promotePlanPath
        )
        $promotePlanRes.ExitCode | Should -Be 0 -Because $promotePlanRes.Output
        $promotePlan = $promotePlanRes.Output | ConvertFrom-Json
        $promoteRes = Invoke-LifecycleScript -ScriptName 'Promote-SquadFederation.ps1' -Arguments @(
            '-RepoRoot', $plainRepo, '-PlanPath', $promotePlanPath,
            '-ExpectedPlanSha256', [string]$promotePlan.planSha256, '-Confirmed'
        )
        $promoteRes.ExitCode | Should -Be 0 -Because $promoteRes.Output

        $promotedConn = Get-Content -LiteralPath (Join-Path $plainRepo '.copilot-tracking/squad/members/core-member/connections.json') -Raw | ConvertFrom-Json
        $promotedConn.scope | Should -Be 'member'
        @($promotedConn.bindings)[0].bindingId | Should -Be 'plain-ado'
        $promotedWorkspace = Get-Content -LiteralPath (Join-Path $plainRepo '.copilot-tracking/squad/workspace-connections.json') -Raw | ConvertFrom-Json
        $promotedWorkspace.scope | Should -Be 'workspace'
        @($promotedWorkspace.bindings)[0].bindingId | Should -Be 'plain-workspace'
    }

    It 'excludes session/workspace bindings on portable export and enforces target-side remapping or pending-connection-binding-298 on import' {
        $sourceRepo = Join-Path $script:TempRoot ("export-src-{0}" -f [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($sourceRepo)
        $initInputPath = Join-Path $sourceRepo 'init.json'

        [ordered]@{
            squadRoot    = '.copilot-tracking/squad'
            runId        = 'portable-conn-run'
            provenance   = 'Software Development'
            modelRouting = 'off'
            roster       = @(
                [ordered]@{
                    Role                   = 'lead'
                    'Member Name'          = ''
                    'Agent Name (Primary)' = 'Squad Lead'
                    'Alternate Agents'     = '(none)'
                    'Selection Cue'        = 'Plan implementation'
                    Invocation             = 'task'
                    'Model Tier'           = 'default'
                    'Deliverable Root'     = '.copilot-tracking/plans/'
                },
                [ordered]@{
                    Role                   = 'backlog-executor'
                    'Member Name'          = ''
                    'Agent Name (Primary)' = 'Squad Backlog Executor'
                    'Alternate Agents'     = '(none)'
                    'Selection Cue'        = 'Execute backlog writes'
                    Invocation             = 'task'
                    'Model Tier'           = 'fast'
                    'Deliverable Root'     = '.copilot-tracking/backlogs/'
                },
                [ordered]@{
                    Role                   = 'scribe'
                    'Member Name'          = ''
                    'Agent Name (Primary)' = 'Squad Scribe'
                    'Alternate Agents'     = '-'
                    'Selection Cue'        = 'Persist squad state'
                    Invocation             = 'task'
                    'Model Tier'           = 'fast'
                    'Deliverable Root'     = '(squad state)'
                }
            )
            connections  = [ordered]@{
                schemaVersion   = '1.0'
                scope           = 'squad'
                defaultBindings = [ordered]@{
                    roles        = [ordered]@{ 'backlog-executor' = 'squad-ado' }
                    capabilities = [ordered]@{}
                    connectors   = [ordered]@{}
                    providers    = [ordered]@{ 'azure-devops' = 'squad-ado' }
                }
                bindings        = @(
                    [ordered]@{
                        bindingId         = 'squad-ado'
                        provider          = 'azure-devops'
                        serverId          = 'azure-devops'
                        target            = [ordered]@{ organization = 'contoso-src'; project = 'SrcProj' }
                        authRef           = 'az:contoso-src'
                        allowedRoles      = @('backlog-executor')
                        allowedOperations = @('read', 'write')
                        isolationMode     = 'strict'
                    }
                )
            }
            usage        = @(
                [ordered]@{
                    actor       = 'coordinator'
                    consumption = [ordered]@{
                        model              = 'unknown'
                        model_source       = 'unresolved'
                        priced_as          = 'Claude Sonnet 4.6'
                        model_tier         = 'default'
                        internal_turns     = 0
                        input_tokens       = 0
                        cached_tokens      = 0
                        cache_write_tokens = 0
                        output_tokens      = 0
                        basis              = 'tier-default'
                    }
                }
            )
        } | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $initInputPath -Encoding utf8NoBOM

        $init = Invoke-LifecycleScript -ScriptName 'Initialize-Squad.ps1' -Arguments @(
            '-RepoRoot', $sourceRepo, '-PayloadPath', $initInputPath
        )
        $init.ExitCode | Should -Be 0 -Because $init.Output
        Remove-Item -LiteralPath $initInputPath -Force

        # Add workspace and session bindings in source repo to verify they are excluded from export
        [ordered]@{
            schemaVersion = '1.0'
            scope         = 'workspace'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ws-ado'
                    provider          = 'azure-devops'
                    serverId          = 'azure-devops'
                    target            = [ordered]@{ organization = 'ws-local-org'; project = 'WsProj' }
                    authRef           = 'az:ws-local'
                    allowedRoles      = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        } | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath (Join-Path $sourceRepo '.copilot-tracking/squad/workspace-connections.json') -Encoding utf8NoBOM

        $exportPlanPath = Join-Path $script:TempRoot 'export-plan.json'
        $bundlePath = Join-Path $script:TempRoot 'conn-bundle.zip'
        $exportPlanRes = Invoke-LifecycleScript -ScriptName 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $sourceRepo, '-SquadRoot', '.copilot-tracking/squad', '-PlanPath', $exportPlanPath
        )
        $exportPlanRes.ExitCode | Should -Be 0 -Because $exportPlanRes.Output
        $exportPlanSha = (Get-FileHash -LiteralPath $exportPlanPath -Algorithm SHA256).Hash.ToLowerInvariant()

        $exportRes = Invoke-LifecycleScript -ScriptName 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $sourceRepo, '-PlanPath', $exportPlanPath,
            '-ExpectedPlanSha256', $exportPlanSha, '-DestinationPath', $bundlePath, '-Confirmed'
        )
        $exportRes.ExitCode | Should -Be 0 -Because $exportRes.Output
        Test-Path -LiteralPath $bundlePath | Should -BeTrue

        $bundleInfo = Read-SquadPortableBundle -BundlePath $bundlePath
        $manifestRaw = $bundleInfo.manifest | ConvertTo-Json -Depth 32
        $manifestRaw | Should -Not -Match 'contoso-src'
        $manifestRaw | Should -Not -Match 'ws-local-org'
        @($bundleInfo.manifest.roster[0].connectionBindingRefs).Count | Should -Be 1
        $bundleInfo.manifest.roster[0].connectionBindingRefs[0].bindingId | Should -Be 'squad-ado'

        # Cross-target import without remapping writes pending-connection-binding-298 when AllowPendingConnectionRefs is supplied
        $destRepo = Join-Path $script:TempRoot ("import-dest-{0}" -f [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($destRepo)
        $importPlanPath = Join-Path $script:TempRoot 'import-plan.json'
        $importPlanRes = Invoke-LifecycleScript -ScriptName 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $destRepo, '-BundlePath', $bundlePath,
            '-SquadRoot', '.copilot-tracking/squad', '-Topology', 'standalone', '-PlanPath', $importPlanPath
        )
        $importPlanRes.ExitCode | Should -Be 0 -Because $importPlanRes.Output
        $importPlan = Get-Content -LiteralPath $importPlanPath -Raw | ConvertFrom-Json -Depth 32
        @($importPlan.unresolvedTargetInputs).Count | Should -Be 1
        $importPlanSha = (Get-FileHash -LiteralPath $importPlanPath -Algorithm SHA256).Hash.ToLowerInvariant()

        $importRes = Invoke-LifecycleScript -ScriptName 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $destRepo, '-PlanPath', $importPlanPath,
            '-ExpectedPlanSha256', $importPlanSha, '-AllowPendingConnectionRefs', '-Confirmed'
        )
        $importRes.ExitCode | Should -Be 0 -Because $importRes.Output

        $destConn = Get-Content -LiteralPath (Join-Path $destRepo '.copilot-tracking/squad/connections.json') -Raw | ConvertFrom-Json
        @($destConn.bindings).Count | Should -Be 1
        @($destConn.bindings)[0].bindingId | Should -Be 'squad-ado'
        @($destConn.bindings)[0].status | Should -Be 'pending-connection-binding-298'

        $pendingResolve = Resolve-SquadConnectionBindingInternal `
            -RepoRoot $destRepo `
            -SquadRoot '.copilot-tracking/squad' `
            -Role 'backlog-executor' `
            -Provider 'azure-devops' `
            -Operation 'read' `
            -SessionId 'sess-import-pending'
        $pendingResolve.status | Should -Be 'blocked'
        $pendingResolve.reasonCode | Should -Be 'pending-connection-binding-298'
    }
}

Describe 'Multi-Session Lease Concurrency, Connector Resume Drift, and Doctor Repair' {
    It 'isolates concurrent adapter sessions across distinct namespaces and blocks conflicting active leases on the same namespace' {
        $repo = Join-Path $script:TempRoot ("lease-{0}" -f [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory($squad)

        $docA = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{ roles = [ordered]@{ 'backlog-executor' = 'ado-team-a' }; capabilities = [ordered]@{}; connectors = [ordered]@{}; providers = [ordered]@{ 'azure-devops' = 'ado-team-a' } }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ado-team-a'
                    provider          = 'azure-devops'
                    serverId          = 'azure-devops'
                    target            = [ordered]@{ organization = 'contoso-a'; project = 'ProjA' }
                    authRef           = 'az:contoso-a'
                    allowedRoles      = @('backlog-executor')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        $docB = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{ roles = [ordered]@{ 'backlog-executor' = 'ado-team-b' }; capabilities = [ordered]@{}; connectors = [ordered]@{}; providers = [ordered]@{ 'azure-devops' = 'ado-team-b' } }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ado-team-b'
                    provider          = 'azure-devops'
                    serverId          = 'azure-devops'
                    target            = [ordered]@{ organization = 'contoso-b'; project = 'ProjB' }
                    authRef           = 'az:contoso-b'
                    allowedRoles      = @('backlog-executor')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        $valA = Test-SquadConnectionBindingSchema -InputObject $docA -ExpectedScope 'squad'
        $valB = Test-SquadConnectionBindingSchema -InputObject $docB -ExpectedScope 'squad'
        $snapA = New-SquadConnectionDispatchSnapshot -Binding $valA.bindings[0] -Scope 'squad' -RepoRoot $repo -SquadRoot $squad -SessionId 'sess-a' -Role 'backlog-executor' -Operation 'read'
        $snapB = New-SquadConnectionDispatchSnapshot -Binding $valB.bindings[0] -Scope 'squad' -RepoRoot $repo -SquadRoot $squad -SessionId 'sess-b' -Role 'backlog-executor' -Operation 'read'

        $leaseRoot = Join-Path $repo 'leases'
        $leaseA = Enter-SquadConnectionNamespaceLease -Snapshot $snapA -LeaseRoot $leaseRoot -OwnerPid $PID -LeaseTtlSeconds 60 -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth
        $leaseB = Enter-SquadConnectionNamespaceLease -Snapshot $snapB -LeaseRoot $leaseRoot -OwnerPid $PID -LeaseTtlSeconds 60 -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth
        try {
            $leaseA.status | Should -Be 'acquired'
            $leaseB.status | Should -Be 'acquired'
            $leaseA.lease.namespaceKey | Should -Not -Be $leaseB.lease.namespaceKey

            # A second session trying to claim the same namespace with a different SessionId fails closed
            $conflict = Enter-SquadConnectionNamespaceLease -Snapshot $snapA -SessionId 'sess-intruder' -LeaseRoot $leaseRoot -OwnerPid $PID -LeaseTtlSeconds 60 -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth
            $conflict.status | Should -Be 'blocked'
            $conflict.reasonCode | Should -Be 'connection-isolation-unavailable'
        }
        finally {
            $null = Exit-SquadConnectionNamespaceLease -Snapshot $snapA -LeaseRoot $leaseRoot
            $null = Exit-SquadConnectionNamespaceLease -Snapshot $snapB -LeaseRoot $leaseRoot
        }

        # Verify in-flight connector task drift detection blocks connections.json rebind without -Force
        $connStateDir = Join-Path $squad '.squad-connector/standalone/ado-sync'
        [void][IO.Directory]::CreateDirectory($connStateDir)
        [ordered]@{
            taskId                 = 'task-inflight-1'
            consumed               = $false
            connectionSnapshotHash = $snapA.snapshotHash
            connectionSnapshot     = $snapA
        } | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath (Join-Path $connStateDir 'task-inflight-1.state.json') -Encoding utf8NoBOM

        {
            Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath '.copilot-tracking/squad/connections.json' -ConnectionsObject $docB -ExpectedScope 'squad'
        } | Should -Throw '*connection-identity-drift*'
    }

    It 'isolates two controlled script hosts on one ADO alias and resumes unchanged after restart (offline, not provider-authenticated)' {
        # This proves the script and hook path, not an authenticated @azure-devops/mcp destination.
        $repo = Join-Path $script:TempRoot ("host-restart-{0}" -f [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        $leaseRoot = Join-Path $repo 'leases'
        [void][IO.Directory]::CreateDirectory($squad)
        [void][IO.Directory]::CreateDirectory((Join-Path $repo 'connectors'))
        [void][IO.Directory]::CreateDirectory($leaseRoot)

        $connections = [ordered]@{
            schemaVersion   = '1.0'
            scope           = 'squad'
            defaultBindings = [ordered]@{
                roles        = [ordered]@{}
                capabilities = [ordered]@{}
                connectors   = [ordered]@{ 'host-connector-binding' = 'ado-alpha' }
                providers    = [ordered]@{ 'azure-devops' = 'ado-alpha' }
            }
            bindings        = @(
                [ordered]@{
                    bindingId         = 'ado-alpha'
                    provider          = 'azure-devops'
                    serverId          = 'shared-ado-alias'
                    target            = [ordered]@{ organization = 'contoso-alpha'; project = 'AlphaProject' }
                    authRef           = 'env:ADO_ALPHA_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                },
                [ordered]@{
                    bindingId         = 'ado-beta'
                    provider          = 'azure-devops'
                    serverId          = 'shared-ado-alias'
                    target            = [ordered]@{ organization = 'contoso-beta'; project = 'BetaProject' }
                    authRef           = 'env:ADO_BETA_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read', 'write')
                    isolationMode     = 'strict'
                }
            )
        }
        $validated = Test-SquadConnectionBindingSchema -InputObject $connections -RepoRoot $repo -ExpectedScope 'squad'
        $validated.valid | Should -BeTrue
        Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath (Join-Path $squad 'connections.json') -ConnectionsObject $connections -ExpectedScope 'squad' -Force | Out-Null
        $snapA = New-SquadConnectionDispatchSnapshot -Binding $validated.bindings[0] -Scope 'squad' -RepoRoot $repo -SquadRoot $squad -SessionId 'host-session-a' -Role 'backlog-executor' -Operation 'read'
        $snapB = New-SquadConnectionDispatchSnapshot -Binding $validated.bindings[1] -Scope 'squad' -RepoRoot $repo -SquadRoot $squad -SessionId 'host-session-b' -Role 'backlog-executor' -Operation 'read'
        $snapA.serverId | Should -Be 'shared-ado-alias'
        $snapB.serverId | Should -Be 'shared-ado-alias'
        $snapA.namespaceKey | Should -Not -Be $snapB.namespaceKey
        $snapAPath = Join-Path $repo 'snapshot-a.json'
        $snapBPath = Join-Path $repo 'snapshot-b.json'
        $snapA | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $snapAPath -Encoding utf8NoBOM
        $snapB | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $snapBPath -Encoding utf8NoBOM

        $hostScript = Join-Path $repo 'connection-host.ps1'
        @'
param(
    [string]$AdapterModule,
    [string]$SnapshotPath,
    [string]$LeaseRoot,
    [string]$ReadyPath,
    [string]$StopPath,
    [string]$ControlRoot,
    [string]$HookPath,
    [string]$ConnectorDispatchPath
)
$ErrorActionPreference = 'Stop'
Import-Module $AdapterModule -Force
$snapshot = Get-Content -LiteralPath $SnapshotPath -Raw | ConvertFrom-Json
$expectedEnvName = ([string]$snapshot.authRef) -replace '^env:', ''
foreach ($candidateName in @('ADO_ALPHA_TOKEN', 'ADO_BETA_TOKEN')) {
    if ($candidateName -cne $expectedEnvName) {
        [Environment]::SetEnvironmentVariable($candidateName, $null)
    }
}
$auth = Resolve-SquadProviderAuthRefMetadata -Snapshot $snapshot -RequirePresentInEnvironment
if ($auth.status -ne 'ok') {
    throw "Host auth resolution failed: $($auth.reasonCode)"
}
$lease = Enter-SquadConnectionNamespaceLease -Snapshot $snapshot -LeaseRoot $LeaseRoot -HostSupportsIsolatedProcess -HostSupportsIsolatedAuth -LeaseTtlSeconds 120
if ($lease.status -ne 'acquired') {
    throw "Host lease failed: $($lease.reasonCode)"
}
$launch = New-SquadIsolatedLaunchSpec -Snapshot $snapshot -LeaseRoot $LeaseRoot
if ($launch.status -ne 'ok') {
    throw "Host launch preparation failed: $($launch.reasonCode)"
}
@{
    pid = $PID
    sessionId = [string]$snapshot.sessionId
    serverAlias = [string]$launch.launchSpec.serverAlias
    authRef = [string]$launch.launchSpec.authRef
    lease = $lease
} | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $ReadyPath -Encoding utf8NoBOM

. $ConnectorDispatchPath
[void][IO.Directory]::CreateDirectory($ControlRoot)
while (-not (Test-Path -LiteralPath $StopPath -PathType Leaf)) {
    foreach ($commandFile in @(Get-ChildItem -LiteralPath $ControlRoot -Filter '*.json' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notlike '*.result.json' })) {
        $command = Get-Content -LiteralPath $commandFile.FullName -Raw | ConvertFrom-Json -AsHashtable -Depth 32
        $commandId = [string]$command.id
        $resultPath = Join-Path $ControlRoot "$commandId.result.json"
        try {
            $result = switch ([string]$command.action) {
                'provider' {
                    $targetCheck = Test-SquadProviderTargetContext -Snapshot $snapshot -ProbedTarget $command.target
                    if ($targetCheck.status -ne 'ok') { throw $targetCheck.reasonCode }
                    $invocation = Test-SquadProviderInvocation -Snapshot $snapshot -ToolName ([string]$command.toolName) -Operation ([string]$command.operation) -ToolParameters $command.toolArgs
                    if ($invocation.status -ne 'ok') { throw $invocation.reasonCode }
                    $hookPayload = [ordered]@{
                        cwd = [string]$command.workspaceRoot
                        sessionId = [string]$snapshot.sessionId
                        leaseRoot = $LeaseRoot
                        toolName = [string]$command.toolName
                        toolArgs = $command.toolArgs
                        hostIsolationCapabilities = [ordered]@{ isolatedProcess = $true; isolatedAuth = $true }
                    } | ConvertTo-Json -Depth 20 -Compress
                    $guard = ($hookPayload | & (Get-Process -Id $PID).Path -NoProfile -File $HookPath) -join "`n" | ConvertFrom-Json
                    [ordered]@{
                        status = 'ok'
                        sessionId = [string]$snapshot.sessionId
                        serverAlias = [string]$launch.launchSpec.serverAlias
                        authRef = [string]$launch.launchSpec.authRef
                        namespaceKey = [string]$launch.launchSpec.namespaceKey
                        guard = $guard
                    }
                    break
                }
                'connector' {
                    Invoke-SquadConnectorDispatch -InputObject $command.input
                    break
                }
                'resolve' {
                    Resolve-SquadConnectorExecution `
                        -TeamPath ([string]$command.teamPath) `
                        -Role ([string]$command.role) `
                        -Execution ([string]$command.execution) `
                        -Unattended $true `
                        -ConnectionBinding ([string]$command.connectionBindingId) `
                        -SessionId ([string]$snapshot.sessionId) `
                        -Provider 'azure-devops' `
                        -Operation 'read' `
                        -OverrideSource 'workflow'
                    break
                }
                default { throw 'unknown-host-command' }
            }
            $result | ConvertTo-Json -Depth 32 | Set-Content -LiteralPath $resultPath -Encoding utf8NoBOM
        }
        catch {
            [ordered]@{
                status = 'failed'
                reason = $_.Exception.Message
            } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding utf8NoBOM
        }
        Remove-Item -LiteralPath $commandFile.FullName -Force
    }
    Start-Sleep -Milliseconds 100
}
$null = Exit-SquadConnectionNamespaceLease -Snapshot $snapshot -LeaseRoot $LeaseRoot
'@ | Set-Content -LiteralPath $hostScript -Encoding utf8NoBOM

        $readyA = Join-Path $repo 'ready-a.json'
        $readyB = Join-Path $repo 'ready-b.json'
        $stopA = Join-Path $repo 'stop-a'
        $stopB = Join-Path $repo 'stop-b'
        $adapterModule = Join-Path $script:Scripts 'SquadProviderAdapter.psm1'
        $hookPath = Join-Path $script:Root 'scripts/plugin-hooks/dispatch-guards.ps1'
        $connectorDispatchPath = Join-Path $script:Scripts 'Invoke-SquadConnectorDispatch.ps1'
        $controlA = Join-Path $repo 'host-a-control'
        $controlB = Join-Path $repo 'host-b-control'
        $pwshPath = (Get-Process -Id $PID).Path
        $hostA = $null
        $hostB = $null
        $restartedA = $null
        $previousAlphaToken = $env:ADO_ALPHA_TOKEN
        $previousBetaToken = $env:ADO_BETA_TOKEN
        $env:ADO_ALPHA_TOKEN = 'controlled-alpha-token'
        $env:ADO_BETA_TOKEN = 'controlled-beta-token'
        try {
            $hostA = Start-Process -FilePath $pwshPath -ArgumentList @(
                '-NoProfile', '-File', $hostScript,
                '-AdapterModule', $adapterModule,
                '-SnapshotPath', $snapAPath,
                '-LeaseRoot', $leaseRoot,
                '-ReadyPath', $readyA,
                '-StopPath', $stopA,
                '-ControlRoot', $controlA,
                '-HookPath', $hookPath,
                '-ConnectorDispatchPath', $connectorDispatchPath
            ) -PassThru
            $hostB = Start-Process -FilePath $pwshPath -ArgumentList @(
                '-NoProfile', '-File', $hostScript,
                '-AdapterModule', $adapterModule,
                '-SnapshotPath', $snapBPath,
                '-LeaseRoot', $leaseRoot,
                '-ReadyPath', $readyB,
                '-StopPath', $stopB,
                '-ControlRoot', $controlB,
                '-HookPath', $hookPath,
                '-ConnectorDispatchPath', $connectorDispatchPath
            ) -PassThru
            $deadline = [DateTime]::UtcNow.AddSeconds(15)
            while ((-not (Test-Path -LiteralPath $readyA)) -or (-not (Test-Path -LiteralPath $readyB))) {
                if ([DateTime]::UtcNow -ge $deadline -or $hostA.HasExited -or $hostB.HasExited) {
                    throw 'Controlled host processes did not acquire their leases.'
                }
                Start-Sleep -Milliseconds 100
            }

            function Invoke-HostCommand {
                param(
                    [Parameter(Mandatory)][string]$ControlRoot,
                    [Parameter(Mandatory)][Collections.IDictionary]$Command
                )
                [void][IO.Directory]::CreateDirectory($ControlRoot)
                $commandId = "command-$([guid]::NewGuid().ToString('N'))"
                $commandInput = [ordered]@{ id = $commandId }
                foreach ($key in $Command.Keys) { $commandInput[$key] = $Command[$key] }
                $commandPath = Join-Path $ControlRoot "$commandId.json"
                $resultPath = Join-Path $ControlRoot "$commandId.result.json"
                $commandInput | ConvertTo-Json -Depth 32 | Set-Content -LiteralPath $commandPath -Encoding utf8NoBOM
                $deadline = [DateTime]::UtcNow.AddSeconds(15)
                while (-not (Test-Path -LiteralPath $resultPath -PathType Leaf)) {
                    if ([DateTime]::UtcNow -ge $deadline) {
                        throw "Host command '$commandId' timed out."
                    }
                    Start-Sleep -Milliseconds 100
                }
                try {
                    Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
                }
                finally {
                    Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
                }
            }

            $readyAState = Get-Content -LiteralPath $readyA -Raw | ConvertFrom-Json
            $readyBState = Get-Content -LiteralPath $readyB -Raw | ConvertFrom-Json
            $readyAState.serverAlias | Should -Be 'shared-ado-alias'
            $readyBState.serverAlias | Should -Be 'shared-ado-alias'
            $readyAState.authRef | Should -Be 'env:ADO_ALPHA_TOKEN'
            $readyBState.authRef | Should -Be 'env:ADO_BETA_TOKEN'

            $hostAProvider = Invoke-HostCommand -ControlRoot $controlA -Command @{
                action = 'provider'
                workspaceRoot = $repo
                toolName = 'azure-devops-wit_work_item'
                operation = 'read'
                target = @{ organization = 'contoso-alpha'; project = 'AlphaProject'; authRef = 'env:ADO_ALPHA_TOKEN' }
                toolArgs = @{ organization = 'contoso-alpha'; project = 'AlphaProject'; authRef = 'env:ADO_ALPHA_TOKEN' }
            }
            $hostAProvider.status | Should -Be 'ok' -Because ($hostAProvider | ConvertTo-Json -Depth 12)
            $hostAProvider.guard | ConvertTo-Json -Compress | Should -BeExactly '{}'
            $hostBProvider = Invoke-HostCommand -ControlRoot $controlB -Command @{
                action = 'provider'
                workspaceRoot = $repo
                toolName = 'azure-devops-wit_work_item'
                operation = 'read'
                target = @{ organization = 'contoso-beta'; project = 'BetaProject'; authRef = 'env:ADO_BETA_TOKEN' }
                toolArgs = @{ organization = 'contoso-beta'; project = 'BetaProject'; authRef = 'env:ADO_BETA_TOKEN' }
            }
            $hostBProvider.status | Should -Be 'ok' -Because ($hostBProvider | ConvertTo-Json -Depth 12)
            $hostBProvider.guard | ConvertTo-Json -Compress | Should -BeExactly '{}'
            $hostAProvider.serverAlias | Should -Be $hostBProvider.serverAlias
            $hostAProvider.authRef | Should -Not -Be $hostBProvider.authRef
            $hostAProvider.namespaceKey | Should -Not -Be $hostBProvider.namespaceKey

            $cross = Invoke-HostCommand -ControlRoot $controlA -Command @{
                action = 'provider'
                workspaceRoot = $repo
                toolName = 'azure-devops-wit_work_item'
                operation = 'read'
                target = @{ organization = 'contoso-alpha'; project = 'AlphaProject'; authRef = 'env:ADO_ALPHA_TOKEN' }
                toolArgs = @{ organization = 'contoso-alpha'; project = 'BetaProject'; authRef = 'env:ADO_ALPHA_TOKEN' }
            }
            $cross.status | Should -Be 'failed'
            $cross.reason | Should -Match 'connection-target-verification-failed'

            $forgedSession = Invoke-HostCommand -ControlRoot $controlA -Command @{
                action = 'provider'
                workspaceRoot = $repo
                toolName = 'azure-devops-wit_work_item'
                operation = 'read'
                target = @{ organization = 'contoso-alpha'; project = 'AlphaProject'; authRef = 'env:ADO_ALPHA_TOKEN' }
                toolArgs = @{ sessionId = 'host-session-b'; bindingId = 'ado-beta'; organization = 'contoso-alpha'; project = 'AlphaProject'; authRef = 'env:ADO_ALPHA_TOKEN' }
            }
            $forgedSession.guard.permissionDecision | Should -Be 'deny'
            $forgedSession.guard.permissionDecisionReason | Should -Match 'connection-isolation-unavailable'

            [ordered]@{
                connectorId            = 'host-file'
                schemaVersion          = '1.1'
                endpointKind           = 'agent'
                transport              = 'file'
                capabilities           = @('Host restart resume')
                roles                  = @('researcher')
                dropPath               = '.connector-drops/host-restart'
                deadlineMinutesDefault = 30
                retryCapDefault        = 3
                contact                = 'ops@contoso.example'
                version                = '1.0.0'
                connectionCapabilities = [ordered]@{
                    requiresConnectionBinding = $true
                    supportedProviders        = @('azure-devops')
                    supportsSnapshotPin       = $true
                }
            } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $repo 'connectors/host-file.json') -Encoding utf8NoBOM
            @"
## Members
| Role | Agent Name (Primary) | Member Name |
| --- | --- | --- |
| researcher | Squad Researcher | Original |

## Connector Bindings
| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| host-connector-binding | host-file | connectors/host-file.json | agent | replace | role | role:researcher/Original | HostResearcher | - | - | ask |
"@ | Set-Content -LiteralPath (Join-Path $squad 'team.md') -Encoding utf8NoBOM

            $admission = Invoke-HostCommand -ControlRoot $controlA -Command @{
                action = 'resolve'
                teamPath = Join-Path $squad 'team.md'
                role = 'researcher'
                execution = 'connector:host-connector-binding'
                connectionBindingId = 'ado-alpha'
            }
            $admission.Status | Should -Be 'ok'
            $admission.ConnectionBindingId | Should -Be 'ado-alpha'

            $publish = Invoke-HostCommand -ControlRoot $controlA -Command @{
                action = 'connector'
                input = [ordered]@{
                    workspaceRoot   = $repo
                    squadRoot       = '.copilot-tracking/squad'
                    teamPath        = '.copilot-tracking/squad/team.md'
                    manifestPath    = 'connectors/host-file.json'
                    connectorId     = 'host-file'
                    bindingId       = 'host-connector-binding'
                    executionChoice = 'connector:host-connector-binding'
                    role            = 'researcher'
                    deliverableRoot = '.copilot-tracking/research'
                    task            = 'Resume after host restart.'
                    allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research' })
                    sessionId       = 'host-session-a'
                    connectionSnapshot  = $admission.ConnectionSnapshot
                }
            }
            $publish.status | Should -Be 'awaiting'

            Set-Content -LiteralPath $stopA -Value 'stop' -Encoding utf8NoBOM
            $hostA.WaitForExit(15000) | Should -BeTrue
            $readyA2 = Join-Path $repo 'ready-a-restarted.json'
            $stopA2 = Join-Path $repo 'stop-a-restarted'
            $controlA2 = Join-Path $repo 'host-a-restarted-control'
            $restartedA = Start-Process -FilePath $pwshPath -ArgumentList @(
                '-NoProfile', '-File', $hostScript,
                '-AdapterModule', $adapterModule,
                '-SnapshotPath', $snapAPath,
                '-LeaseRoot', $leaseRoot,
                '-ReadyPath', $readyA2,
                '-StopPath', $stopA2,
                '-ControlRoot', $controlA2,
                '-HookPath', $hookPath,
                '-ConnectorDispatchPath', $connectorDispatchPath
            ) -PassThru
            $deadline = [DateTime]::UtcNow.AddSeconds(15)
            while (-not (Test-Path -LiteralPath $readyA2)) {
                if ([DateTime]::UtcNow -ge $deadline -or $restartedA.HasExited) {
                    throw 'Restarted host A did not reacquire its lease.'
                }
                Start-Sleep -Milliseconds 100
            }

            $resume = Invoke-HostCommand -ControlRoot $controlA2 -Command @{
                action = 'connector'
                input = [ordered]@{
                    workspaceRoot = $repo
                    squadRoot     = '.copilot-tracking/squad'
                    teamPath      = '.copilot-tracking/squad/team.md'
                    manifestPath  = 'connectors/host-file.json'
                    connectorId   = 'host-file'
                    bindingId     = 'host-connector-binding'
                    role          = 'researcher'
                    deliverableRoot = '.copilot-tracking/research'
                    taskId        = $publish.taskId
                    sessionId     = 'host-session-a'
                    connectionBindingId = 'ado-alpha'
                }
            }
            $resume.status | Should -Be 'awaiting'

            $artifactRoot = Join-Path $repo '.copilot-tracking/research'
            [void][IO.Directory]::CreateDirectory($artifactRoot)
            '# Restart-safe bound result' | Set-Content -LiteralPath (Join-Path $artifactRoot 'report.md') -Encoding utf8NoBOM
            [ordered]@{
                taskId = $publish.taskId
                connectorId = 'host-file'
                bindingId = 'host-connector-binding'
                role = 'researcher'
                status = 'completed'
                artifacts = @([ordered]@{ path = 'report.md'; type = 'md' })
                narrative = 'Restart-safe controlled completion.'
                createdAt = [DateTimeOffset]::UtcNow.ToString('o')
            } | ConvertTo-Json -Depth 12 |
                Set-Content -LiteralPath (Join-Path $repo ".connector-drops/host-restart/$($publish.taskId).result.json") -Encoding utf8NoBOM
            $completed = Invoke-HostCommand -ControlRoot $controlA2 -Command @{
                action = 'connector'
                input = [ordered]@{
                    workspaceRoot = $repo
                    squadRoot     = '.copilot-tracking/squad'
                    teamPath      = '.copilot-tracking/squad/team.md'
                    manifestPath  = 'connectors/host-file.json'
                    connectorId   = 'host-file'
                    bindingId     = 'host-connector-binding'
                    role          = 'researcher'
                    deliverableRoot = '.copilot-tracking/research'
                    taskId        = $publish.taskId
                    sessionId     = 'host-session-a'
                    connectionBindingId = 'ado-alpha'
                }
            }
            $completed.status | Should -Be 'completed' -Because ($completed | ConvertTo-Json -Depth 16)
            @($completed.artifacts) | Should -Be @('.copilot-tracking/research/report.md')
            $completedState = Get-Content -LiteralPath (Join-Path $repo ".connector-drops/host-restart/.squad-connector/$($publish.taskId).state.json") -Raw | ConvertFrom-Json
            $completedState.consumed | Should -BeTrue
            $replay = Invoke-HostCommand -ControlRoot $controlA2 -Command @{
                action = 'connector'
                input = [ordered]@{
                    workspaceRoot = $repo
                    squadRoot     = '.copilot-tracking/squad'
                    teamPath      = '.copilot-tracking/squad/team.md'
                    manifestPath  = 'connectors/host-file.json'
                    connectorId   = 'host-file'
                    bindingId     = 'host-connector-binding'
                    role          = 'researcher'
                    deliverableRoot = '.copilot-tracking/research'
                    taskId        = $publish.taskId
                    sessionId     = 'host-session-a'
                    connectionBindingId = 'ado-alpha'
                }
            }
            $replay.status | Should -Be 'failed'
            $replay.reasons | Should -Contain 'replayed-task-id'

            $driftPublish = Invoke-HostCommand -ControlRoot $controlA2 -Command @{
                action = 'connector'
                input = [ordered]@{
                    workspaceRoot   = $repo
                    squadRoot       = '.copilot-tracking/squad'
                    teamPath        = '.copilot-tracking/squad/team.md'
                    manifestPath    = 'connectors/host-file.json'
                    connectorId     = 'host-file'
                    bindingId       = 'host-connector-binding'
                    executionChoice = 'connector:host-connector-binding'
                    role            = 'researcher'
                    deliverableRoot = '.copilot-tracking/research-drift'
                    task            = 'Remain pending until binding drift.'
                    allowedOutputs  = @([ordered]@{ outputId = 'report'; role = 'researcher'; memberName = 'Original'; deliverableRoot = '.copilot-tracking/research-drift' })
                    sessionId       = 'host-session-a'
                    connectionBindingId = 'ado-alpha'
                }
            }
            $driftPublish.status | Should -Be 'awaiting'

            $rotated = Get-Content -LiteralPath (Join-Path $squad 'connections.json') -Raw | ConvertFrom-Json -AsHashtable
            $rotated.bindings = @(
                $rotated.bindings | ForEach-Object {
                    if ([string]$_['bindingId'] -eq 'ado-alpha') { $_['authRef'] = 'env:ADO_ALPHA_ROTATED' }
                    $_
                }
            )
            Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath (Join-Path $squad 'connections.json') -ConnectionsObject $rotated -ExpectedScope 'squad' -Force | Out-Null
            $drift = Invoke-HostCommand -ControlRoot $controlA2 -Command @{
                action = 'connector'
                input = [ordered]@{
                    workspaceRoot = $repo
                    squadRoot     = '.copilot-tracking/squad'
                    teamPath      = '.copilot-tracking/squad/team.md'
                    manifestPath  = 'connectors/host-file.json'
                    connectorId   = 'host-file'
                    bindingId     = 'host-connector-binding'
                    role          = 'researcher'
                    deliverableRoot = '.copilot-tracking/research-drift'
                    taskId        = $driftPublish.taskId
                    sessionId     = 'host-session-a'
                    connectionBindingId = 'ado-alpha'
                }
            }
            $drift.status | Should -Be 'failed'
            $drift.reasons | Should -Contain 'connection-identity-drift'
        }
        finally {
            foreach ($stopPath in @($stopA, $stopB, (Join-Path $repo 'stop-a-restarted'))) {
                Set-Content -LiteralPath $stopPath -Value 'stop' -Encoding utf8NoBOM -ErrorAction SilentlyContinue
            }
            foreach ($process in @($hostA, $hostB, $restartedA)) {
                if ($null -ne $process -and -not $process.HasExited) {
                    try { $null = $process.WaitForExit(5000) } catch { }
                }
                if ($null -ne $process -and -not $process.HasExited) {
                    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
                }
            }
            $env:ADO_ALPHA_TOKEN = $previousAlphaToken
            $env:ADO_BETA_TOKEN = $previousBetaToken
        }
    }

    It 'detects legacy connections.json, legacy workspace path, and quarantined connector tasks in Doctor and migrates with schema validation' {
        $repo = Join-Path $script:TempRoot ("doctor-{0}" -f [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory($squad)

        $inventoryPath = Join-Path $repo 'inventory.json'
        @('hve-core:security-planner', 'hve-core:rai-planner', 'hve-core:privacy-planner',
            'hve-core:accessibility-framework-assessor', 'hve-core:prd-builder', 'hve-core:dt-coach') |
            ConvertTo-Json -Compress | Set-Content -LiteralPath $inventoryPath -Encoding utf8NoBOM

        "# Squad Roster`n" | Set-Content -LiteralPath (Join-Path $squad 'team.md') -Encoding utf8NoBOM
        [ordered]@{
            schemaVersion = '0.9'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'legacy-ado'
                    provider          = 'azure-devops'
                    serverId          = 'azure-devops'
                    target            = [ordered]@{ organization = 'contoso-legacy'; project = 'LegacyProj' }
                    authRef           = 'az:contoso-legacy'
                    allowedRoles      = @('backlog-executor')
                    allowedOperations = @('read', 'write-backlog')
                    isolationMode     = 'strict'
                }
            )
        } | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath (Join-Path $squad 'connections.json') -Encoding utf8NoBOM

        # Legacy workspace connections path (.copilot-tracking/connections.json)
        [ordered]@{
            schemaVersion = '0.9'
            scope         = 'workspace'
            bindings      = @(
                [ordered]@{
                    id                = 'legacy-ws-gh'
                    provider          = 'github'
                    target            = [ordered]@{ owner = 'microsoft'; repository = 'hve-squad' }
                    authRef           = 'env:GH_WS_TOKEN'
                    allowedRoles      = @('*')
                    allowedOperations = @('read-only', 'create-issue')
                    isolationMode     = 'strict'
                }
            )
        } | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath (Join-Path $repo '.copilot-tracking/connections.json') -Encoding utf8NoBOM

        # Quarantined connector task under .connector-drops/<connector>/.squad-connector
        $dropStateDir = Join-Path $repo '.connector-drops/ado-sync/.squad-connector'
        [void][IO.Directory]::CreateDirectory($dropStateDir)
        [ordered]@{
            taskId                 = 'task-quarantined-298'
            state                  = 'quarantined'
            status                 = 'quarantined'
            quarantineReason       = 'connection-identity-drift'
            connectionSnapshotHash = 'sha256:1111111111111111111111111111111111111111111111111111111111111111'
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $dropStateDir 'task-quarantined-298.state.json') -Encoding utf8NoBOM

        $diag = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-InventoryPath', 'inventory.json', '-PreviewMigration'
        )
        $diagData = $diag.Output | ConvertFrom-Json
        $migrationFinding = @($diagData.findings | Where-Object { $_.id -eq 'template-migration' -and $_.path -match 'connections\.json$' })
        $migrationFinding.Count | Should -BeGreaterOrEqual 2
        $migrationFinding[0].repairId | Should -Be 'template-migration'

        $quarantinedFinding = @($diagData.findings | Where-Object { $_.id -eq 'connections-connector-drift' -and $_.detail -match 'task-quarantined-298' })
        $quarantinedFinding.Count | Should -Be 1

        $repair = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-InventoryPath', 'inventory.json',
            '-Repair', 'template-migration', '-Confirmed'
        )
        $repairData = $repair.Output | ConvertFrom-Json
        @($repairData.repairs | ForEach-Object { $_.id }) | Should -Contain 'template-migration'

        $migratedRaw = Get-Content -LiteralPath (Join-Path $squad 'connections.json') -Raw
        $migrated = $migratedRaw | ConvertFrom-Json
        $migrated.schemaVersion | Should -Be '1.0'
        @($migrated.bindings)[0].provider | Should -Be 'azure-devops'
        @($migrated.bindings)[0].target.project | Should -Be 'LegacyProj'
        @($migrated.bindings)[0].allowedOperations | Should -Contain 'write'
        @($migrated.bindings)[0].allowedOperations | Should -Not -Contain 'write-backlog'
        $schemaResult = Test-SquadConnectionBindingSchema -JsonText $migratedRaw -ExpectedScope 'squad'
        $schemaResult.valid | Should -BeTrue -Because ($schemaResult.errors -join '; ')

        # Verify legacy .copilot-tracking/connections.json was relocated and migrated to .copilot-tracking/squad/workspace-connections.json
        (Test-Path -LiteralPath (Join-Path $repo '.copilot-tracking/connections.json')) | Should -BeFalse
        $wsMigratedRaw = Get-Content -LiteralPath (Join-Path $squad 'workspace-connections.json') -Raw
        $wsSchemaResult = Test-SquadConnectionBindingSchema -JsonText $wsMigratedRaw -ExpectedScope 'workspace'
        $wsSchemaResult.valid | Should -BeTrue -Because ($wsSchemaResult.errors -join '; ')
        $wsMigrated = $wsMigratedRaw | ConvertFrom-Json
        @($wsMigrated.bindings)[0].bindingId | Should -Be 'legacy-ws-gh'
        @($wsMigrated.bindings)[0].target.account | Should -Be 'microsoft'
        @($wsMigrated.bindings)[0].allowedOperations | Should -Contain 'read'
        @($wsMigrated.bindings)[0].allowedOperations | Should -Contain 'write'
    }

    It 'preserves an active workspace configuration when Doctor sees a conflicting legacy file' {
        $repo = Join-Path $script:TempRoot ("doctor-conflict-{0}" -f [guid]::NewGuid().ToString('N'))
        $tracking = Join-Path $repo '.copilot-tracking'
        $squad = Join-Path $tracking 'squad'
        [void][IO.Directory]::CreateDirectory($squad)
        $inventoryPath = Join-Path $repo 'inventory.json'
        @('hve-core:security-planner', 'hve-core:rai-planner', 'hve-core:privacy-planner',
            'hve-core:accessibility-framework-assessor', 'hve-core:prd-builder', 'hve-core:dt-coach') |
            ConvertTo-Json -Compress | Set-Content -LiteralPath $inventoryPath -Encoding utf8NoBOM
        "# Squad Roster`n" | Set-Content -LiteralPath (Join-Path $squad 'team.md') -Encoding utf8NoBOM
        $activeWorkspace = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'workspace'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'active-workspace'
                    provider          = 'github'
                    serverId          = 'github-active'
                    status            = 'active'
                    target            = [ordered]@{ host = 'github.com'; account = 'microsoft'; repository = 'hve-squad'; purpose = 'work' }
                    authRef           = 'env:GH_ACTIVE'
                    allowedRoles      = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath (Join-Path $squad 'workspace-connections.json') -ConnectionsObject $activeWorkspace -ExpectedScope 'workspace' -Force | Out-Null
        $activePath = Join-Path $squad 'workspace-connections.json'
        $activeHash = (Get-FileHash -LiteralPath $activePath -Algorithm SHA256).Hash
        [ordered]@{
            schemaVersion = '0.9'
            scope         = 'workspace'
            bindings      = @(
                [ordered]@{
                    id                = 'legacy-conflict'
                    provider          = 'github'
                    target            = [ordered]@{ owner = 'contoso'; repository = 'other' }
                    authRef           = 'env:GH_LEGACY'
                    allowedRoles      = @('*')
                    allowedOperations = @('read-only')
                    isolationMode     = 'strict'
                }
            )
        } | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath (Join-Path $tracking 'connections.json') -Encoding utf8NoBOM
        $result = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-InventoryPath', 'inventory.json', '-Repair', 'template-migration', '-Confirmed'
        )
        $result.ExitCode | Should -BeIn @(0, 2)
        (Get-FileHash -LiteralPath $activePath -Algorithm SHA256).Hash | Should -Be $activeHash
        (Test-Path -LiteralPath (Join-Path $tracking 'connections.json')) | Should -BeTrue
        ($result.Output | ConvertFrom-Json).findings |
            Where-Object { $_.id -eq 'template-migration' -and $_.detail -match 'active.*preserved|preserving active configuration' } |
            Should -Not -BeNullOrEmpty
    }

    It 'isolates federation member in-flight connector tasks in Doctor while detecting same-member drift and malformed squadRoot (RV-008)' {
        $repo = Join-Path $script:TempRoot ("doctor-fed-{0}" -f [guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        $memberA = Join-Path $squad 'members/member-a'
        $memberB = Join-Path $squad 'members/member-b'
        [void][IO.Directory]::CreateDirectory($memberA)
        [void][IO.Directory]::CreateDirectory($memberB)

        $inventoryPath = Join-Path $repo 'inventory.json'
        @('hve-core:security-planner', 'hve-core:rai-planner', 'hve-core:privacy-planner',
            'hve-core:accessibility-framework-assessor', 'hve-core:prd-builder', 'hve-core:dt-coach') |
            ConvertTo-Json -Compress | Set-Content -LiteralPath $inventoryPath -Encoding utf8NoBOM

        foreach ($dir in @($squad, $memberA, $memberB)) {
            "# Squad Roster`n" | Set-Content -LiteralPath (Join-Path $dir 'team.md') -Encoding utf8NoBOM
        }

        $connA = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-member-a'
                    provider          = 'azure-devops'
                    serverId          = 'ado-member-a'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'org-alpha'; project = 'ProjAlpha' }
                    authRef           = 'env:ADO_ALPHA_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        $connB = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-member-b'
                    provider          = 'azure-devops'
                    serverId          = 'ado-member-b'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'org-beta'; project = 'ProjBeta' }
                    authRef           = 'env:ADO_BETA_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        $valA = Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath '.copilot-tracking/squad/members/member-a/connections.json' -ConnectionsObject $connA -ExpectedScope 'member' -Force
        Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath '.copilot-tracking/squad/members/member-b/connections.json' -ConnectionsObject $connB -ExpectedScope 'member' -Force | Out-Null

        $snapA = New-SquadConnectionDispatchSnapshot `
            -Binding $valA.bindings[0] `
            -Scope 'member' `
            -RepoRoot $repo `
            -SquadRoot '.copilot-tracking/squad' `
            -MemberName 'member-a' `
            -SessionId 'sess-rv008' `
            -Role 'researcher' `
            -Operation 'read' `
            -ConnectorId 'shared-conn'

        $sharedDropDir = Join-Path $repo '.connector-drops/shared/.squad-connector'
        [void][IO.Directory]::CreateDirectory($sharedDropDir)
        [ordered]@{
            taskId                 = 'task-member-a-001'
            consumed               = $false
            state                  = 'awaiting'
            status                 = 'awaiting'
            squadRoot              = '.copilot-tracking/squad/members/member-a'
            connectionSnapshotHash = $snapA.snapshotHash
            connectionSnapshot     = $snapA
        } | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath (Join-Path $sharedDropDir 'task-member-a-001.state.json') -Encoding utf8NoBOM

        # Doctor on Member B must NOT report Member A's binding as missing
        $docB = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-SquadRoot', '.copilot-tracking/squad/members/member-b', '-InventoryPath', 'inventory.json'
        )
        $docBData = $docB.Output | ConvertFrom-Json
        @($docBData.findings | Where-Object { $_.id -eq 'connections-connector-drift' }).Count | Should -Be 0

        # Doctor on Federation Root must NOT report Member A's binding as missing
        $docRoot = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-SquadRoot', '.copilot-tracking/squad', '-InventoryPath', 'inventory.json'
        )
        $docRootData = $docRoot.Output | ConvertFrom-Json
        @($docRootData.findings | Where-Object { $_.id -eq 'connections-connector-drift' }).Count | Should -Be 0

        # Doctor on Member A passes while ado-member-a is intact
        $docAOk = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-SquadRoot', '.copilot-tracking/squad/members/member-a', '-InventoryPath', 'inventory.json'
        )
        $docAOkData = $docAOk.Output | ConvertFrom-Json
        @($docAOkData.findings | Where-Object { $_.id -eq 'connections-connector-drift' }).Count | Should -Be 0

        # Mutate Member A's binding with -Force and verify Doctor on Member A detects same-member drift
        $connADrifted = [ordered]@{
            schemaVersion = '1.0'
            scope         = 'member'
            bindings      = @(
                [ordered]@{
                    bindingId         = 'ado-member-a'
                    provider          = 'azure-devops'
                    serverId          = 'ado-member-a'
                    status            = 'active'
                    target            = [ordered]@{ organization = 'org-alpha-drifted'; project = 'ProjAlpha' }
                    authRef           = 'env:ADO_ALPHA_TOKEN'
                    allowedRoles      = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @('read')
                    isolationMode     = 'strict'
                }
            )
        }
        Write-SquadConnectionsFile -RepoRoot $repo -DestinationPath '.copilot-tracking/squad/members/member-a/connections.json' -ConnectionsObject $connADrifted -ExpectedScope 'member' -Force | Out-Null

        $docADrift = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-SquadRoot', '.copilot-tracking/squad/members/member-a', '-InventoryPath', 'inventory.json'
        )
        $docADriftData = $docADrift.Output | ConvertFrom-Json
        $driftFindingsA = @($docADriftData.findings | Where-Object { $_.id -eq 'connections-connector-drift' -and $_.detail -match 'task-member-a-001' })
        $driftFindingsA.Count | Should -Be 1

        # Doctor on Member B still reports 0 drift findings even when Member A has drifted
        $docBAfter = Invoke-LifecycleScript -ScriptName 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $repo, '-SquadRoot', '.copilot-tracking/squad/members/member-b', '-InventoryPath', 'inventory.json'
        )
        $docBAfterData = $docBAfter.Output | ConvertFrom-Json
        @($docBAfterData.findings | Where-Object { $_.id -eq 'connections-connector-drift' }).Count | Should -Be 0
    }
}
