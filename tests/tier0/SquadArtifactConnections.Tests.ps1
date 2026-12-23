#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

param([string]$SourceRoot, [string]$PackageRoot)

BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).ProviderPath
    $script:Skill = if ($PackageRoot -and (Test-Path -LiteralPath (Join-Path $PackageRoot 'skills/squad'))) {
            Join-Path $PackageRoot 'skills/squad'
        } elseif ($PackageRoot) {
            Import-Module (Join-Path $PSScriptRoot 'SquadPackage.psm1') -Force
            (Get-SquadPackageModel -PackageRoot $PackageRoot).SquadSkillRoot
        } else { Join-Path $script:Repo 'squad-src/.github/skills/squad' }
    Import-Module (Join-Path $script:Skill 'scripts/SquadConnectionBinding.psm1') -Force
    Import-Module (Join-Path $script:Skill 'scripts/SquadLearnings.psm1') -Force
    $script:Principal = 'sha256:' + ('a' * 64)
    function New-ArtifactDocument {
        param([string]$Scope = 'squad')
        $collection = [ordered]@{
            kind = 'learning'; scopeKind = 'organization'; boundaryId = 'tenant-a'; collectionId = 'alpha'
        }
        return [ordered]@{
            schemaVersion = '2.0'; scope = $Scope; bindings = @()
            artifactBindings = @([ordered]@{
                bindingId = 'fake-a'; profile = [ordered]@{ id = 'fake-artifact'; version = '1.0' }
                target = [ordered]@{ type = 'fake-artifact'; targetId = 'target-a'
                    audience = 'tenant-a'; tenantBoundaryId = 'tenant-a' }
                authRef = 'env:FAKE_REF'; allowedRoles = @('developer', 'moderator')
                allowedConnectors = @('iq')
                semanticMapping = [ordered]@{
                    indexId = 'fake-index'; sourceCollectionId = 'alpha'
                    generationDigest = 'sha256:' + ('c' * 64)
                }
                grants = @([ordered]@{ collection = $collection; operations = @('read', 'query') })
                status = 'configured-disabled'
            })
            artifactRoutes = @([ordered]@{
                collection = $collection; selector = 'source-a'; operation = 'read'; connectionBindingId = 'fake-a'
            })
            readSets = @()
        }
    }
    function New-ArtifactRepo {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $root '.copilot-tracking/squad'))
        return $root
    }
    function Write-ArtifactRegistry {
        param([string]$Root, $Document, [string]$Scope = 'squad')
        # Artifact routes live in their own registry beside connections.json.
        $path = if ($Scope -eq 'workspace') { Join-Path $Root '.copilot-tracking/squad/workspace-artifact-connections.json' }
            else { Join-Path $Root '.copilot-tracking/squad/artifact-connections.json' }
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $Document -Depth 30))
        return $path
    }
    function Write-LegacyConnections {
        param([string]$Root, $Document, [string]$Scope = 'squad')
        $path = if ($Scope -eq 'workspace') { Join-Path $Root '.copilot-tracking/squad/workspace-connections.json' }
            else { Join-Path $Root '.copilot-tracking/squad/connections.json' }
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $Document -Depth 30))
        return $path
    }
    function New-LegacyBinding {
        param([string]$BindingId = 'legacy-work')
        return [ordered]@{
            bindingId = $BindingId; provider = 'reference-mock'; serverId = 'legacy-work'
            target = [ordered]@{ namespace = 'fixture'; targetId = 'alpha' }
            authRef = 'env:FAKE_REF'; allowedRoles = @('developer'); allowedOperations = @('read')
        }
    }
    function Select-Artifact {
        param([string]$Root, [string]$Selector = 'source-a', [string]$Operation = 'read',
            [switch]$AllowReadSet)
        Resolve-SquadArtifactBindingInternal -RepoRoot $Root -Role 'developer' -Kind 'learning' `
            -ScopeKind 'organization' -BoundaryId 'tenant-a' -CollectionId 'alpha' `
            -Selector $Selector -Operation $Operation -PrincipalDigest $script:Principal `
            -AclRevision 'acl-one' -PolicyRevision 'policy-one' -AllowReadSet:$AllowReadSet
    }
}

Describe 'P09-T01 closed artifact contracts and unchanged v1' {
    It 'reads canonical digest vectors in both implementations without changing array order' {
        $vectors = Get-Content -Raw (Join-Path $script:Repo 'tests/fixtures/artifact-connection/digest-vectors.json') |
            ConvertFrom-Json -AsHashtable
        foreach ($vector in $vectors.vectors) {
            ConvertTo-SquadConnectionCanonicalJson -Value $vector.value | Should -BeExactly $vector.canonical
            Get-SquadConnectionSha256 -Text $vector.canonical | Should -BeExactly $vector.digest
        }
    }
    It 'matches the shared cross-language scope-pinned snapshot vector exactly' {
        $registry = Get-Content -Raw (Join-Path $script:Repo 'tests/fixtures/artifact-connection/registry-v2.json') |
            ConvertFrom-Json -AsHashtable
        $vector = Get-Content -Raw (Join-Path $script:Repo 'tests/fixtures/artifact-connection/digest-vectors.json') |
            ConvertFrom-Json -AsHashtable
        $actual = & (Get-Module SquadConnectionBinding) {
            param($b, $r, $v)
            New-SquadArtifactSnapshot -Binding $b -Route $r -RouteScope squad -SourceScope squad `
                -RepoRoot 'C:/squad-fixture' -SquadRoot '.copilot-tracking/squad' `
                -SessionId 'session-x' -Role developer -Stage read -MemberName '' `
                -ConnectorId '' -Operation read -PrincipalDigest $v.context.principalDigest `
                -AclRevision $v.context.aclRevision -PolicyRevision $v.context.policyRevision
        } $registry.artifactBindings[0] $registry.artifactRoutes[0] $vector.snapshotVector
        ConvertTo-SquadConnectionCanonicalJson -Value $actual |
            Should -BeExactly (ConvertTo-SquadConnectionCanonicalJson -Value $vector.snapshotVector.expected)
    }
    It 'retains v1 binding defaults and rejects unknown versions and duplicate keys' {
        $v1 = '{"schemaVersion":"1.0","scope":"squad","bindings":[]}'
        (Test-SquadConnectionBindingSchema -JsonText $v1 -ExpectedScope squad).valid | Should -BeTrue
        (Test-SquadConnectionBindingSchema -JsonText ($v1.Replace('"1.0"', '"3.0"'))).valid | Should -BeFalse
        (Test-SquadConnectionBindingSchema -JsonText '{"schemaVersion":"2.0","schemaVersion":"1.0"}').valid | Should -BeFalse
        $doc = New-ArtifactDocument
        # connections.json stays a closed 1.0 document; artifact routes use their own registry.
        (Test-SquadConnectionBindingSchema -InputObject $doc -ExpectedScope squad).valid | Should -BeFalse
        (Test-SquadArtifactRegistry -InputObject $doc -ExpectedScope squad).valid | Should -BeTrue
        (Test-SquadArtifactRegistry -JsonText (ConvertTo-Json -InputObject $doc -Depth 30) -ExpectedScope squad).valid |
            Should -BeTrue
        (Test-SquadArtifactRegistry -InputObject $doc -ExpectedScope workspace).valid | Should -BeFalse
        (Test-SquadArtifactRegistry -JsonText '{"schemaVersion":"2.0","schemaVersion":"2.0"}').reasonCode |
            Should -Be 'artifact-duplicate-key'
        $withLegacy = New-ArtifactDocument
        $withLegacy.bindings = @(New-LegacyBinding)
        (Test-SquadArtifactRegistry -InputObject $withLegacy -ExpectedScope squad).reasonCode |
            Should -Be 'artifact-invalid-schema'
        $doc.artifactBindings[0].bindingId = 'fake-a'
        $doc.artifactBindings += $doc.artifactBindings[0]
        (Test-SquadArtifactRegistry -InputObject $doc).reasonCode | Should -Be 'artifact-duplicate-id'
    }
    It 'keeps ordinary bindings on the unchanged v1 resolver beside an artifact registry' {
        $root = New-ArtifactRepo
        $old = New-LegacyBinding
        $v1 = [ordered]@{ schemaVersion = '1.0'; scope = 'squad'; bindings = @($old) }
        $legacyPath = Write-LegacyConnections -Root $root -Document $v1
        $oldResolution = Resolve-SquadConnectionBindingInternal -RepoRoot $root -Role developer `
            -Provider reference-mock -Operation read
        $oldResolution.status | Should -Be 'resolved'
        $legacyBytes = [IO.File]::ReadAllBytes($legacyPath)
        $null = Write-ArtifactRegistry -Root $root -Document (New-ArtifactDocument)
        $newResolution = Resolve-SquadConnectionBindingInternal -RepoRoot $root -Role developer `
            -Provider reference-mock -Operation read
        $newResolution.status | Should -Be 'resolved'
        $newResolution.binding.bindingId | Should -BeExactly $oldResolution.binding.bindingId
        $newResolution.snapshot.schemaVersion | Should -BeExactly '1.0'
        [IO.File]::ReadAllBytes($legacyPath) | Should -Be $legacyBytes
        (Select-Artifact -Root $root).status | Should -Be 'resolved'
        (Select-Artifact -Root $root -Selector legacy-work).reasonCode | Should -Be 'artifact-route-not-found'
        (Resolve-SquadConnectionBindingInternal -RepoRoot $root -Role developer `
            -Capability artifact -Operation read).reasonCode | Should -Be 'artifact-cross-authority'
    }
    It 'validates the envelope, operation and private review as closed typed contracts' {
        $entry = [ordered]@{ schemaVersion = '1.0'; kind = 'learning'
            scopeKind = 'organization'; boundaryId = 'tenant-a'; collectionId = 'alpha'
            recordId = 'LL-01'; recordSchema = 'learning.v1'; revision = 1
            contentDigest = 'sha256:' + ('a' * 64) }
        (Test-SquadArtifactContract -Name artifact-envelope.v1 -Value $entry).valid | Should -BeTrue
        $entry.revision = 2147483648
        (Test-SquadArtifactContract -Name artifact-envelope.v1 -Value $entry).valid | Should -BeFalse
        (Test-SquadArtifactContract -Name artifact-envelope.v1 -JsonText `
            '{"schemaVersion":"1.0","schemaVersion":"2.0"}').reasonCode | Should -Be 'artifact-duplicate-key'
        (Test-SquadArtifactContract -Name learning-review.v1 -Value ([ordered]@{
                    schemaVersion = '1.0'; claims = @()
                })).valid | Should -BeTrue
        (Test-SquadArtifactContract -Name learning-review.v1 -Value ([ordered]@{
                    schemaVersion = '1.0'; claims = @([ordered]@{
                        candidateId = 'c-one'; candidateDigest = 'sha256:' + ('a' * 64)
                        claimId = 'cl-one'; state = 'decided'; expiresAtUtc = '2026-12-19T10:00:00Z'
                    })
                })).valid | Should -BeFalse
    }
    It 'refuses unknown kinds, operations, keys, secrets and cross-kind routes' {
        $doc = New-ArtifactDocument
        $doc.artifactBindings[0].grants[0].operations = @('transfer')
        (Test-SquadArtifactRegistry -InputObject $doc).valid | Should -BeFalse
        $doc = New-ArtifactDocument
        $doc.artifactRoutes[0].collection.kind = 'project-history'
        $doc.artifactRoutes[0].collection.scopeKind = 'project'
        (Test-SquadArtifactRegistry -InputObject $doc).valid | Should -BeFalse
        $doc = New-ArtifactDocument
        $doc.artifactBindings[0].authRef = 'Bearer PLACEHOLDER123456789'
        (Test-SquadArtifactRegistry -InputObject $doc).reasonCode | Should -Be 'connection-binding-secret-rejected'
        $doc = New-ArtifactDocument
        $doc.artifactBindings[0].target.unexpected = 'value'
        (Test-SquadArtifactRegistry -InputObject $doc).valid | Should -BeFalse
        $doc = New-ArtifactDocument
        $doc.artifactBindings[0].Remove('semanticMapping')
        (Test-SquadArtifactRegistry -InputObject $doc).valid | Should -BeFalse
    }
    It 'selects exact route with disabled admission and immutable snapshot; denies drift' {
        $root = New-ArtifactRepo
        $null = Write-ArtifactRegistry -Root $root -Document (New-ArtifactDocument)
        $match = Select-Artifact -Root $root
        $match.status | Should -Be 'resolved'
        $match.admission | Should -Be 'disabled'
        $match.snapshot.targetFingerprint | Should -Match '^sha256:[0-9a-f]{64}$'
        (Test-SquadArtifactSnapshot -Snapshot $match.snapshot -Current $match.snapshot).valid | Should -BeTrue
        (Test-SquadArtifactContract -Name artifact-operation.v1 -Value ([ordered]@{
                    schemaVersion = '1.0'; type = 'status'; operationId = 'pending-one'
                    snapshot = $match.snapshot; status = 'pending'
                })).valid | Should -BeFalse
        (Test-SquadConnectionDispatchSnapshot -Snapshot $match.snapshot).valid | Should -BeFalse
        $copy = $match.snapshot | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
        $copy.policyRevision = 'policy-two'
        (Test-SquadArtifactSnapshot -Snapshot $copy -Current $match.snapshot).reasonCode | Should -Be 'artifact-identity-drift'
        (Test-SquadArtifactSnapshot -Snapshot $match.snapshot -Current $copy).valid | Should -BeFalse
        (Select-Artifact -Root $root -Selector 'other').reasonCode | Should -Be 'artifact-route-not-found'
        $doc = New-ArtifactDocument
        $doc.artifactRoutes[0].Remove('connectionBindingId')
        $doc.artifactRoutes[0].deny = $true
        $null = Write-ArtifactRegistry -Root $root -Document $doc
        (Select-Artifact -Root $root).reasonCode | Should -Be 'artifact-route-denied'
    }
    It 'exposes the explicit CLI reader without a legacy or partial-intent fallback' {
        $root = New-ArtifactRepo
        $null = Write-ArtifactRegistry -Root $root -Document (New-ArtifactDocument)
        $cli = Join-Path $script:Skill 'scripts/Resolve-SquadConnectionBinding.ps1'
        $selected = & pwsh -NoProfile -File $cli -RepoRoot $root -Role developer `
            -ArtifactKind learning -ArtifactScopeKind organization -ArtifactBoundaryId tenant-a `
            -ArtifactCollectionId alpha -ArtifactSelector source-a -PrincipalDigest $script:Principal `
            -AclRevision acl-one -PolicyRevision policy-one -AsJson | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $selected.admission | Should -Be 'disabled'
        $partial = & pwsh -NoProfile -File $cli -RepoRoot $root -Role developer `
            -ArtifactOperation query -AsJson | ConvertFrom-Json
        $LASTEXITCODE | Should -Not -Be 0
        $partial.reasonCode | Should -BeExactly 'artifact-cross-authority'
    }
    It 'denies a shadowed same-ID reference rather than choosing an alternate binding' {
        $root = New-ArtifactRepo
        $null = Write-ArtifactRegistry -Root $root -Document (New-ArtifactDocument)
        $workspace = New-ArtifactDocument workspace
        $workspace.artifactRoutes = @()
        $null = Write-ArtifactRegistry -Root $root -Document $workspace -Scope workspace
        (Select-Artifact -Root $root).reasonCode | Should -Be 'artifact-shadowed-binding'
        # An ordinary binding with the same ID is never artifact authority.
        [IO.File]::Delete((Join-Path $root '.copilot-tracking/squad/workspace-artifact-connections.json'))
        $workspace = [ordered]@{
            schemaVersion = '1.0'; scope = 'workspace'; bindings = @(New-LegacyBinding -BindingId 'fake-a')
        }
        $null = Write-LegacyConnections -Root $root -Document $workspace -Scope workspace
        (Select-Artifact -Root $root).reasonCode | Should -Be 'artifact-cross-authority'
    }
    It 'refuses a route pointing upward to a higher authority binding' {
        $root = New-ArtifactRepo
        $squad = New-ArtifactDocument
        $squad.artifactRoutes = @()
        $null = Write-ArtifactRegistry -Root $root -Document $squad
        $workspace = New-ArtifactDocument workspace
        $workspace.artifactBindings = @()
        $null = Write-ArtifactRegistry -Root $root -Document $workspace -Scope workspace
        (Select-Artifact -Root $root).reasonCode | Should -Be 'artifact-cross-authority'
    }
    It 'lets an exact connector route deny before the ordinary route at any lower scope' {
        $root = New-ArtifactRepo
        $squad = New-ArtifactDocument
        $null = Write-ArtifactRegistry -Root $root -Document $squad
        $workspace = New-ArtifactDocument workspace
        $workspace.artifactBindings = @()
        $workspace.artifactRoutes = @([ordered]@{
            selector = 'source-a'; operation = 'read'; connectorId = 'iq'
            collection = $workspace.artifactRoutes[0].collection; deny = $true
        })
        $null = Write-ArtifactRegistry -Root $root -Document $workspace -Scope workspace
        $selected = Resolve-SquadArtifactBindingInternal -RepoRoot $root -Role developer `
            -Kind learning -ScopeKind organization -BoundaryId tenant-a -CollectionId alpha `
            -Selector source-a -Operation read -ConnectorId iq -PrincipalDigest $script:Principal `
            -AclRevision acl-one -PolicyRevision policy-one
        $selected.reasonCode | Should -Be 'artifact-route-denied'
        (Select-Artifact -Root $root).status | Should -Be 'resolved'
    }
    It 'does not scan read sets automatically and rejects an ambiguous route' {
        $root = New-ArtifactRepo
        $doc = New-ArtifactDocument
        $doc.readSets = @([ordered]@{
            setId = 'browse'; sources = @([ordered]@{ selector = 'source-a'
                connectionBindingId = 'fake-a'; collection = $doc.artifactRoutes[0].collection })
        })
        $doc.artifactRoutes += [ordered]@{ selector = 'browse'; operation = 'read'
            collection = $doc.artifactRoutes[0].collection; readSetId = 'browse' }
        $null = Write-ArtifactRegistry -Root $root -Document $doc
        (Select-Artifact -Root $root -Selector browse).reasonCode | Should -Be 'artifact-read-set-not-ordinary'
        $browse = Select-Artifact -Root $root -Selector browse -AllowReadSet
        $browse.status | Should -Be 'resolved'
        @($browse.readSet).Count | Should -Be 1
        $doc.artifactRoutes += $doc.artifactRoutes[1]
        (Test-SquadArtifactRegistry -InputObject $doc).reasonCode | Should -Be 'artifact-ambiguous-route'
    }
    It 'pins the actual two source collections and shared ordered-set digest' {
        $fixture = Get-Content -Raw (Join-Path $script:Repo 'tests/fixtures/artifact-connection/read-set-two-collections.json') |
            ConvertFrom-Json -AsHashtable
        $root = New-ArtifactRepo
        $null = Write-ArtifactRegistry -Root $root -Document $fixture.registry
        $result = Select-Artifact -Root $root -Selector browse -AllowReadSet
        $result.status | Should -Be 'resolved'
        @($result.readSet).Count | Should -Be 2
        for ($i = 0; $i -lt 2; $i++) {
            $snap = $result.readSet[$i].snapshot
            $snap.collectionId | Should -BeExactly @('alpha', 'beta')[$i]
            $snap.boundaryId | Should -BeExactly 'tenant-a'
            $snap.routeDigest | Should -BeExactly $fixture.expected.routeDigests[$i]
            $snap.readSetDigest | Should -BeExactly $fixture.expected.readSetDigest
            (Test-SquadArtifactSnapshot -Snapshot $snap -Current $snap).valid | Should -BeTrue
        }
        $changed = $fixture.registry | ConvertTo-Json -Depth 30 | ConvertFrom-Json -AsHashtable
        [array]::Reverse($changed.readSets[0].sources)
        $null = Write-ArtifactRegistry -Root $root -Document $changed
        $reordered = Select-Artifact -Root $root -Selector browse -AllowReadSet
        $reordered.readSet[1].snapshot.collectionId | Should -BeExactly 'alpha'
        $reordered.readSet[1].snapshot.readSetDigest | Should -Not -BeExactly $fixture.expected.readSetDigest
        (Test-SquadArtifactSnapshot -Snapshot $result.readSet[0].snapshot `
            -Current $reordered.readSet[1].snapshot).reasonCode | Should -Be 'artifact-identity-drift'
    }
    It 'rejects an internally consistent other-tenant read set against the requested route' {
        $fixture = Get-Content -Raw (Join-Path $script:Repo 'tests/fixtures/artifact-connection/read-set-two-collections.json') |
            ConvertFrom-Json -AsHashtable
        $doc = $fixture.registry
        foreach ($binding in $doc.artifactBindings) {
            $binding.target.tenantBoundaryId = 'tenant-b'
            $binding.grants[0].collection.boundaryId = 'tenant-b'
        }
        foreach ($route in @($doc.artifactRoutes | Select-Object -First 2)) {
            $route.collection.boundaryId = 'tenant-b'
        }
        foreach ($source in $doc.readSets[0].sources) {
            $source.collection.boundaryId = 'tenant-b'
        }
        (Test-SquadArtifactRegistry -InputObject $doc -ExpectedScope squad).reasonCode |
            Should -BeExactly 'artifact-invalid-read-set'
        $root = New-ArtifactRepo
        $null = Write-ArtifactRegistry -Root $root -Document $doc
        (Select-Artifact -Root $root -Selector browse -AllowReadSet).reasonCode |
            Should -BeExactly 'artifact-invalid-read-set'
    }
    It 'keeps v1 learning switches unchanged with no route; v2 switches are display-only' {
        $root = New-ArtifactRepo
        $squad = Join-Path $root '.copilot-tracking/squad'
        $settings = Join-Path $squad 'learning-settings.json'
        [IO.File]::WriteAllText($settings, '{"schemaVersion":"1.0","storage":"organization-github","connectionBindingId":"gh-work","switches":{"query":true,"propose":false,"feedback":true}}')
        $old = & (Get-Module SquadLearnings) { param($p) Read-LearningSettings $p -WithQuery } $squad
        $old.query | Should -BeTrue
        $old.feedback | Should -BeTrue
        $old.propose | Should -BeFalse
        $old.reviewMode | Should -BeExactly 'route'
        $old.route.scope | Should -BeExactly 'off'
        $old.bindingId | Should -BeExactly 'gh-work'
        [IO.File]::WriteAllText($settings, '{"schemaVersion":"2.0","reviewMode":"ask-per-learning","switches":{"query":true,"propose":false,"feedback":true}}')
        $new = & (Get-Module SquadLearnings) { param($p) Read-LearningSettings $p -WithQuery } $squad
        $new.status | Should -Be 'configured-disabled'
        $new.reviewMode | Should -Be 'ask-per-learning'
        $new.route | Should -BeNullOrEmpty
        $new.query | Should -BeFalse
        [IO.File]::WriteAllText($settings, '{"schemaVersion":"2.0","reviewMode":"quiet","switches":{"query":false,"propose":false,"feedback":false}}')
        $legacy = & (Get-Module SquadLearnings) { param($p) Read-LearningSettings $p -WithQuery } $squad
        $legacy.status | Should -Be 'configured-disabled'
        $legacy.reviewMode | Should -BeExactly 'route'
        $legacy.route.scope | Should -BeExactly 'off'
        [IO.File]::WriteAllText($settings, '{"schemaVersion":"2.0","reviewMode":"route","route":{"scope":"organization","connectionBindingId":"org-learn"},"switches":{"query":false,"propose":false,"feedback":false}}')
        $routed = & (Get-Module SquadLearnings) { param($p) Read-LearningSettings $p -WithQuery } $squad
        $routed.route.scope | Should -BeExactly 'organization'
        $routed.route.connectionBindingId | Should -BeExactly 'org-learn'
        foreach ($invalid in @(
                '{"schemaVersion":"2.0","reviewMode":"route","switches":{"query":false,"propose":false,"feedback":false}}',
                '{"schemaVersion":"2.0","reviewMode":"route","route":{"scope":"private","connectionBindingId":"org-learn"},"switches":{"query":false,"propose":false,"feedback":false}}',
                '{"schemaVersion":"2.0","reviewMode":"ask-per-learning","suggestedDestination":{},"switches":{"query":false,"propose":false,"feedback":false}}')) {
            [IO.File]::WriteAllText($settings, $invalid)
            (& (Get-Module SquadLearnings) { param($p) Read-LearningSettings $p -WithQuery } $squad).status |
                Should -Be 'blocked' -Because $invalid
        }
        [IO.File]::WriteAllText($settings, '{"schemaVersion":"3.0","reviewMode":"ask-per-learning"}')
        $invalid = & (Get-Module SquadLearnings) { param($p) Read-LearningSettings $p -WithQuery } $squad
        $invalid.reasonCode | Should -Be 'artifact-invalid-schema'
        $invalid.query | Should -BeFalse
    }
    It 'refuses an artifact document in connections.json without creating it' {
        $root = New-ArtifactRepo
        $target = Join-Path $root '.copilot-tracking/squad/connections.json'
        { Write-SquadConnectionsFile -RepoRoot $root -DestinationPath $target `
            -ConnectionsObject (New-ArtifactDocument) -ExpectedScope squad -Force } |
            Should -Throw '*Invalid connections.json payload*'
        Test-Path -LiteralPath $target | Should -BeFalse
    }
    It 'updates connections.json 1.0 without touching an artifact registry, its routes or read sets' {
        $root = New-ArtifactRepo
        $doc = New-ArtifactDocument
        $doc.readSets = @([ordered]@{ setId = 'browse'; sources = @([ordered]@{
            selector = 'source-a'; connectionBindingId = 'fake-a'
            collection = $doc.artifactRoutes[0].collection
        }) })
        $doc.artifactRoutes += [ordered]@{ collection = $doc.artifactRoutes[0].collection
            selector = 'browse'; operation = 'read'; readSetId = 'browse' }
        $registry = Write-ArtifactRegistry -Root $root -Document $doc
        $before = [IO.File]::ReadAllBytes($registry)
        $target = Join-Path $root '.copilot-tracking/squad/connections.json'
        # Add, then edit, an ordinary binding while the artifact registry exists.
        $first = [ordered]@{ schemaVersion = '1.0'; scope = 'squad'; bindings = @(New-LegacyBinding) }
        $null = Write-SquadConnectionsFile -RepoRoot $root -DestinationPath $target `
            -ConnectionsObject $first -ExpectedScope squad
        $second = [ordered]@{ schemaVersion = '1.0'; scope = 'squad'
            bindings = @((New-LegacyBinding), (New-LegacyBinding -BindingId 'legacy-two')) }
        $null = Write-SquadConnectionsFile -RepoRoot $root -DestinationPath $target `
            -ConnectionsObject $second -ExpectedScope squad
        $written = Test-SquadConnectionBindingSchema -Path $target -ExpectedScope squad -RepoRoot $root
        $written.valid | Should -BeTrue
        $written.schemaVersion | Should -BeExactly '1.0'
        @($written.bindings).Count | Should -Be 2
        [IO.File]::ReadAllBytes($registry) | Should -Be $before
        $current = Test-SquadArtifactRegistry -Path $registry -ExpectedScope squad -RepoRoot $root
        $current.valid | Should -BeTrue
        @($current.artifactRoutes).Count | Should -Be 2
        @($current.readSets).Count | Should -Be 1
        (Select-Artifact -Root $root).status | Should -Be 'resolved'
    }
    It 'lets Doctor validate an artifact registry without migration or rewriting it' {
        $root = New-ArtifactRepo
        $registry = Join-Path $root '.copilot-tracking/squad/artifact-connections.json'
        [IO.File]::Copy((Join-Path $script:Repo 'tests/fixtures/artifact-connection/registry-v2.json'), $registry)
        $digest = (Get-FileHash $registry -Algorithm SHA256).Hash
        $output = & pwsh -NoProfile -File (Join-Path $script:Skill 'scripts/Invoke-SquadDoctor.ps1') `
            -RepoRoot $root -PreviewMigration 2>&1 | Out-String
        $output | Should -Match 'Valid artifact registry \(squad scope, 1 disabled artifact binding'
        (Get-FileHash $registry -Algorithm SHA256).Hash | Should -BeExactly $digest
        Test-Path -LiteralPath (Join-Path $root '.copilot-tracking/squad/connections.json') | Should -BeFalse
    }
}
