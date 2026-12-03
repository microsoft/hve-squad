#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

param([string]$SourceRoot, [string]$PackageRoot)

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
    $script:AgentSourceRoot = if ($PackageRoot) {
        Join-Path $PackageRoot '.github/agents'
    }
    else {
        $source = if ($SourceRoot) { $SourceRoot } else { $script:RepoRoot }
        Join-Path $source 'squad-src/.github/agents'
    }
    Import-Module (Join-Path $script:ScriptsRoot 'SquadConnectionBinding.psm1') -Force
    Import-Module (Join-Path $script:ScriptsRoot 'SquadProviderAdapter.psm1') -Force
    Import-Module (Join-Path $script:ScriptsRoot 'SquadCoordinator.psm1') -Force

    function New-ConnectionTestRepo {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        [void][IO.Directory]::CreateDirectory($squad)
        return [pscustomobject]@{
            RepoRoot  = $repo
            SquadRoot = $squad
        }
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
        $res1 = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -LegacyTargetStatus 'single-verified' -LegacyTarget $legacyTarget
        $res2 = Resolve-SquadConnectionBindingInternal -RepoRoot $fx.RepoRoot -SquadRoot '.copilot-tracking/squad' -Role 'backlog-executor' -Provider 'azure-devops' -Operation 'read' -LegacyTargetStatus 'single-verified' -LegacyTarget $legacyTarget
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
        $psAllowJson = $psAllowOut | ConvertFrom-Json
        $psAllowJson.permissionDecision | Should -Be 'allow'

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
        $psPendingJson.permissionDecisionReason | Should -Match "non-active status 'pending-connection-binding-298'"

        # 4. Bash hook Node fallback (HVE_SQUAD_HOOK_NO_PWSH=1) enforces same Connection-Isolation Gate
        $bashCmd = Get-Command bash -ErrorAction SilentlyContinue
        if ($null -ne $bashCmd) {
            $prevNoPwsh = $env:HVE_SQUAD_HOOK_NO_PWSH
            try {
                $env:HVE_SQUAD_HOOK_NO_PWSH = '1'
                $shAllowOut = ($allowPayload | & bash $hookSh) -join "`n"
                $shAllowJson = $shAllowOut | ConvertFrom-Json
                $shAllowJson.permissionDecision | Should -Be 'allow'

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
                $shPendingJson.permissionDecisionReason | Should -Match "non-active status 'pending-connection-binding-298'"
            }
            finally {
                $env:HVE_SQUAD_HOOK_NO_PWSH = $prevNoPwsh
            }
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
            cwd = $fx.RepoRoot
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
        $impact.permissionDecision | Should -Be 'allow'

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
            cwd = $fx.RepoRoot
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

    It 'RV-001: enforces disk-backed closed-schema connections.json in SquadWatch.Delivery.ps1' {
        $fx = New-ConnectionTestRepo
        . (Join-Path $script:ScriptsRoot 'SquadWatch.Delivery.ps1')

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
                cwd      = $fx.RepoRoot
                toolArgs = [ordered]@{ command = $Command }
            } | ConvertTo-Json -Depth 8 -Compress
            ($payload | & pwsh -NoProfile -File $impactPs1) -join "`n" | ConvertFrom-Json
        }
        (& $invokeGate 'git push origin HEAD:refs/heads/test-298').permissionDecision | Should -Be 'ask'
        (& $invokeGate 'gh pr edit 355 --repo contoso/other --body test').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh pr review 355 --approve --repo contoso/other purpose=approval').permissionDecision | Should -Be 'deny'
        (& $invokeGate 'gh issue comment 298 --repo contoso/other --body test purpose=notify').permissionDecision | Should -Be 'deny'
        $notifyPayload = [ordered]@{
            cwd      = $fx.RepoRoot
            toolArgs = [ordered]@{ command = 'gh issue comment 298 --repo microsoft/hve-squad --body test purpose=notify' }
        } | ConvertTo-Json -Depth 8 -Compress
        $notifyExact = ($notifyPayload | & pwsh -NoProfile -File $notifyPs1) -join "`n" | ConvertFrom-Json
        $notifyExact.PSObject.Properties['permissionDecision'] | Should -BeNullOrEmpty

        $bashCmd = Get-Command bash -ErrorAction SilentlyContinue
        if ($null -ne $bashCmd) {
            $payload = [ordered]@{
                cwd      = $fx.RepoRoot
                toolArgs = [ordered]@{ command = 'gh pr edit 355 --repo contoso/other --body test' }
            } | ConvertTo-Json -Depth 8 -Compress
            $shMismatch = ($payload | & bash $impactSh) -join "`n" | ConvertFrom-Json
            $shMismatch.permissionDecision | Should -Be 'deny'
            $shMismatch.permissionDecisionReason | Should -Match 'connection-target-verification-failed'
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
