# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Modules Pester

# Local synthetic v1.0 resolver cases. The AC-003a case uses the shipped,
# separately confirmed cold publisher; remaining metadata stress uses fixtures.
param([Parameter(Mandatory)][string]$SourceRoot)

BeforeAll {
    $script:Skill = Join-Path $SourceRoot 'squad-src/.github/skills/squad'
    $script:ModulePath = Join-Path $script:Skill 'scripts/SquadLearnings.psm1'
    $script:BriefPath = Join-Path $script:Skill 'scripts/Get-SquadDispatchBrief.ps1'
    $script:LearningModule = Import-Module $script:ModulePath -Force -PassThru
    foreach ($loaded in @(Get-Module -Name SquadLearnings | Where-Object {
                -not [StringComparer]::OrdinalIgnoreCase.Equals($_.Path, $script:ModulePath)
            })) {
        Remove-Module -ModuleInfo $loaded -Force
    }
    $script:Utf8 = [Text.UTF8Encoding]::new($false)
    $script:EmptyHome = Join-Path $TestDrive 'no-user-skill'

    function Write-TestText {
        param([string]$Path, [string]$Text)
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force
        [IO.File]::WriteAllText($Path, $Text, $script:Utf8)
    }

    function New-TestRepo {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $squad = Join-Path $repo '.copilot-tracking/squad'
        $null = New-Item -ItemType Directory -Path $squad -Force
        Write-TestText (Join-Path $squad 'team.md') @'
# Squad Team
Packs: dotnet
| Role | Member Name | Agent Name (Primary) | Invocation | Model Tier | Deliverable Root |
| ---- | ----------- | -------------------- | ---------- | ---------- | ---------------- |
| developer | Dev | Squad Implementor | task | default | changes/ |
| tester | Tester | Squad Reviewer | task | fast | reviews/ |
'@
        Write-TestText (Join-Path $squad 'decisions.md') "* Provenance: default +dotnet`n"
        Write-TestText (Join-Path $squad 'state.json') '{"schemaVersion":"1.4","updated":"2026-12-15T00:00:00Z","turn":1,"mode":"interactive","currentRun":{"costPreflight":{"ceilingUsd":null,"decision":"not-requested"}}}'
        Write-TestText (Join-Path $squad 'consumption.md') "# Squad Consumption Ledger`n`n## Attribution`n`n## Usage & Cost`n`n### Derivation`n"
        Write-TestText (Join-Path $squad 'routing.md') "| Role(s) | Parallel-Eligible |`n| --- | --- |`n| developer, tester | yes |`n"
        Write-TestText (Join-Path $repo '.github/agents/squad-implementor.agent.md') "---`nname: Squad Implementor`n---`n"
        Write-TestText (Join-Path $repo '.github/agents/squad-reviewer.agent.md') "---`nname: Squad Reviewer`n---`n"
        [pscustomobject]@{ Repo = $repo; Squad = $squad }
    }

    function Write-TestEntry {
        param([string]$Root, [string]$Slug, [string]$Id, [string]$Scope = 'tenant',
            [string]$Profiles = '["*"]', [string]$Packs = '["*"]', [string]$Roles = '[developer]',
            [string]$Rule = 'Prefer the reviewed component.', [string]$Trigger = 'Review requested',
            [string]$Supersedes = '[]')
        $path = Join-Path $Root "learnings/entries/$Slug.md"
        Write-TestText $path @"
---
schemaVersion: "1.0"
id: "$Id"
scope: $Scope
profiles: $Profiles
packs: $Packs
roles: $Roles
trigger: "$Trigger"
rule: "$Rule"
source_context: "Synthetic approved test"
date_added: "2026-12-15"
last_verified: "2026-12-16"
supersedes: $Supersedes
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
"@
        $path
    }

    function Write-TestIndex {
        param([string]$Root, [string]$Kind, [string]$SourceId, [string[]]$Paths,
            [string[]]$Protected = @(), [object[]]$ExtraRows = @(), [object[]]$Tombstones = @())
        $rows = [Collections.Generic.List[object]]::new()
        foreach ($path in $Paths) {
            $bytes = [IO.File]::ReadAllBytes($path)
            $entry = & $script:LearningModule { param($b) Read-LearningEntry $b } $bytes
            $digest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
            $rows.Add([ordered]@{
                    sourceId = $SourceId; id = $entry['id']; scope = $entry['scope']
                    relativePath = 'entries/' + [IO.Path]::GetFileName($path)
                    profiles = $entry['profiles']; packs = $entry['packs']; roles = $entry['roles']; triggerKeys = @()
                    dateAdded = $entry['date_added']; lastVerified = $entry['last_verified']; supersedes = $entry['supersedes']
                    fileDigest = $digest; fileUtf8Bytes = $bytes.Length; ruleUtf8Bytes = $script:Utf8.GetByteCount($entry['rule'])
                    legacySpan = $null; protected = ($entry['id'] -in $Protected)
                })
        }
        foreach ($row in $ExtraRows) { $rows.Add($row) }
        $tuples = [Collections.Generic.List[string]]::new()
        foreach ($row in $rows) {
            $tuple = @($row.sourceId, $row.scope, $row.id, $row.fileDigest, @($row.supersedes))
            $tuples.Add((ConvertTo-Json -InputObject $tuple -Compress -Depth 10))
        }
        $items = $tuples.ToArray(); [array]::Sort($items, [StringComparer]::Ordinal)
        $tombTuples = [Collections.Generic.List[string]]::new()
        foreach ($tomb in $Tombstones) {
            $tombTuples.Add((ConvertTo-Json -InputObject @($tomb.sourceId, $tomb.scope, $tomb.id, $tomb.byId, $tomb.approvedGenerationDigest, $tomb.state) -Compress))
        }
        $tombItems = $tombTuples.ToArray(); [array]::Sort($tombItems, [StringComparer]::Ordinal)
        $hash = {
            param($text)
            'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes($text))).ToLowerInvariant()
        }
        $sourceDigest = & $hash ('[' + ($items -join ',') + ']')
        $corpusDigest = & $hash ('{"entries":[' + ($items -join ',') + '],"tombstones":[' + ($tombItems -join ',') + ']}')
        $index = [ordered]@{
            schemaVersion = '1.0'; kind = 'pack'; generation = 1; generatedAt = '2026-12-16T08:00:00Z'
            corpusGenerationDigest = $corpusDigest
            sources = @([ordered]@{ sourceId = $SourceId; kind = $Kind; generationDigest = $sourceDigest })
            entries = @($rows.ToArray()); tombstones = @($Tombstones)
        }
        $path = Join-Path $Root 'learnings/index.json'
        Write-TestText $path (ConvertTo-Json -InputObject $index -Depth 14)
        $marker = [ordered]@{
            schemaVersion = '1.0'; kind = 'pack'; sourceId = $SourceId
            scope = $(if ($rows.Count) { $rows[0].scope } elseif ($Kind -eq 'shipped' -or
                    $Kind -eq 'plugin') { 'upstream' } else { 'tenant' })
            relativePath = 'index.json'
            fileDigest = 'sha256:' + [Convert]::ToHexString(
                [Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($path))).ToLowerInvariant()
            corpusGenerationDigest = $corpusDigest
            suppressedIds = @($Tombstones | ForEach-Object { $_.id } | Sort-Object -CaseSensitive)
            legacy = $null
        }
        Write-TestText (Join-Path $Root 'learnings/provenance.json') (ConvertTo-Json -InputObject $marker -Depth 8)
        $path
    }

    function Write-TestLegacyIndex {
        param([string]$Root)
        $table = Join-Path $Root 'tenant-learnings.md'
        $null = New-Item -ItemType Directory -Path $Root -Force
        Copy-Item (Join-Path $SourceRoot 'tests/fixtures/squad-learning/tenant-learnings.md') $table
        $bytes = [IO.File]::ReadAllBytes($table)
        $text = $script:Utf8.GetString($bytes)
        $rowText = [regex]::Match($text, '(?m)^\| TL-001 \|[^\r\n]*(?:\r?\n|$)').Value
        $span = $script:Utf8.GetBytes($rowText)
        $offset = $script:Utf8.GetByteCount($text.Substring(0, $text.IndexOf($rowText, [StringComparison]::Ordinal)))
        $digest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $spanDigest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($span)).ToLowerInvariant()
        $id = 'dddddddddddddddddddddddddddddddd'
        $row = [ordered]@{
            sourceId = $id; id = 'TL-001'; scope = 'tenant'; relativePath = 'tenant-learnings.md'
            profiles = @('default'); packs = @('*'); roles = @('developer'); triggerKeys = @('module')
            dateAdded = '2026-06-22'; lastVerified = '2026-12-16'; supersedes = @()
            fileDigest = $digest; fileUtf8Bytes = $bytes.Length; ruleUtf8Bytes = $script:Utf8.GetByteCount('Use the reviewed platform module first.')
            legacySpan = [ordered]@{ offset = $offset; utf8Bytes = $span.Length; digest = $spanDigest }; protected = $false
        }
        $tuple = ConvertTo-Json -InputObject @($id, 'tenant', 'TL-001', $digest, @()) -Compress
        $canonical = '{"entries":[' + $tuple + '],"tombstones":[]}'
        $corpusDigest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes($canonical))).ToLowerInvariant()
        $index = [ordered]@{
            schemaVersion = '1.0'; kind = 'pack'; generation = 1; generatedAt = '2026-12-16T08:00:00Z'
            corpusGenerationDigest = $corpusDigest; sources = @([ordered]@{ sourceId = $id; kind = 'legacy-tenant'; generationDigest = $digest })
            entries = @($row); tombstones = @()
        }
        $path = Join-Path $Root 'learnings/index.json'
        Write-TestText $path (ConvertTo-Json -InputObject $index -Depth 14)
        $marker = [ordered]@{
            schemaVersion = '1.0'; kind = 'legacy-tenant'; sourceId = $id
            scope = 'tenant'; relativePath = 'index.json'
            fileDigest = 'sha256:' + [Convert]::ToHexString(
                [Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($path))).ToLowerInvariant()
            corpusGenerationDigest = $corpusDigest; suppressedIds = @()
            legacy = [ordered]@{ relativePath = 'tenant-learnings.md'; digest = $digest }
        }
        Write-TestText (Join-Path $Root 'learnings/provenance.json') (ConvertTo-Json -InputObject $marker -Depth 8)
        $path
    }

    function Resolve-TestLearning {
        param($Repo, [string]$SkillRoot = $script:Skill, [string]$Role = 'developer',
            [string[]]$SuppressId = @(), [string]$SquadRoot = $Repo.Squad, [string[]]$Packs = @('dotnet'),
            [string]$UserRoot = $script:EmptyHome, [string]$Audience = 'both')
        Get-SquadLearnings -RepoRoot $Repo.Repo -SquadRoot $SquadRoot -SkillRoot $SkillRoot `
            -UserRoot $UserRoot -ActiveProfile 'default' -Packs $Packs -Role $Role -SuppressId $SuppressId -Audience $Audience
    }

    function New-MultirowTenant {
        param($Repo, [switch]$Successor)
        $root = Join-Path $Repo.Repo '.github/skills/squad-learnings-tenant'
        [void][IO.Directory]::CreateDirectory((Join-Path $root 'learnings/entries'))
        $table = Join-Path $root 'tenant-learnings.md'
        [IO.File]::WriteAllBytes($table,
            [IO.File]::ReadAllBytes((Join-Path $SourceRoot 'tests/fixtures/squad-learning/tenant-learnings.md')))
        [IO.File]::AppendAllText($table,
            "| TL-002 | A second reviewed case | Preserve the second reviewed rule. | Default profile | Synthetic platform review | 2026-06-22 |`n",
            $script:Utf8)
        $entry = if ($Successor) {
            Write-TestEntry $root 'successor' 'TL-55555555555555555555555555555555' -Supersedes '[TL-001]'
        } else { $null }
        if ($entry) { [IO.File]::AppendAllText($entry, "`n", $script:Utf8) }
        [pscustomobject]@{ Root = $root; Corpus = (Join-Path $root 'learnings'); Table = $table
            Entry = $entry; Index = (Join-Path $root 'learnings/index.json') }
    }

    function New-ShippedLegacyFixture {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $corpus = Join-Path $root 'learnings'
        $null = New-Item -ItemType Directory -Path $corpus -Force
        foreach ($name in @('index.json', 'shared-learnings.md', 'provenance.json')) {
            Copy-Item -LiteralPath (Join-Path $script:Skill "learnings/$name") -Destination $corpus
        }
        [pscustomobject]@{ Root = $root; Corpus = $corpus
            Index = (Join-Path $corpus 'index.json'); Marker = (Join-Path $corpus 'provenance.json')
            Table = (Join-Path $corpus 'shared-learnings.md') }
    }

    function Publish-MultirowTenant {
        param($Fixture)
        $args = @('-NoProfile', '-File', (Join-Path $script:Skill 'scripts/New-SquadLearningIndex.ps1'),
            '-CorpusRoot', $Fixture.Corpus, '-SourceId', ('a' * 32), '-SourceKind', 'workspace',
            '-Scope', 'tenant', '-Generation', '1', '-GeneratedAt', '2026-12-16T08:00:00Z',
            '-LegacySourceId', ('b' * 32), '-LegacyKind', 'legacy-tenant',
            '-LegacyLastVerified', '2026-12-16')
        $preview = & pwsh @args | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0 -Because ($preview | ConvertTo-Json -Compress)
        $published = & pwsh @args -Write -Confirmed -ExpectedDigest $preview.digest `
            -ExpectedBytes "$($preview.utf8Bytes)" | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $published.status | Should -BeExactly 'written-local'
    }
}

Describe 'P03-T01 bounded local learning resolver' {
    It 'AC-025 selects exactly one eligible approved source with its normalized rule and full-source digest' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-abcdefabcdefabcdefabcdefabcdefab'
        $file = Write-TestEntry $root 'single' $id -Profiles '[default]' -Packs '[dotnet]' `
            -Rule 'Verify the café rule.'
        $null = Write-TestIndex $root workspace ('b' * 32) @($file)
        $result = Resolve-TestLearning $repo -Audience role
        @($result.learnings.selected).Count | Should -Be 1
        $result.learnings.selected[0].id | Should -BeExactly $id
        $result.learnings.selected[0].sourceScope | Should -BeExactly 'tenant'
        $result.learnings.selected[0].rule | Should -BeExactly 'Verify the café rule.'
        $expected = 'sha256:' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($file))).ToLowerInvariant()
        $result.learnings.selected[0].fileDigest | Should -BeExactly $expected
        @((Resolve-TestLearning $repo -Audience role -Packs @('foundry')).learnings.selected).Count |
            Should -Be 0
        [IO.File]::AppendAllText($file, 'Changed after publication.', $script:Utf8)
        @((Resolve-TestLearning $repo -Audience role).learnings.selected | Where-Object id -eq $id).Count |
            Should -Be 0
    }

    It 'AC-025 separately refuses a profile or role mismatch in a single-entry approved fixture' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-abcdefabcdefabcdefabcdefabcdefab'
        $file = Write-TestEntry $root 'single-mismatch' $id -Profiles '[full]' -Roles '[tester]'
        $null = Write-TestIndex $root workspace ('b' * 32) @($file)
        @((Resolve-TestLearning $repo -Audience role).learnings.selected | Where-Object id -eq $id).Count |
            Should -Be 0
        @((Resolve-TestLearning $repo -Audience coordinator -Role '').learnings.selected |
            Where-Object id -eq $id).Count | Should -Be 0
    }

    It 'AC-026 emits closed additive learning fields and safely escaped rule bytes' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $file = Write-TestEntry $root 'escaped' 'TL-cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd' -Rule 'Verify café & review.'
        $null = Write-TestIndex $root workspace ('c' * 32) @($file)
        $result = Resolve-TestLearning $repo -Audience role
        $result.learningExtensionVersion | Should -BeExactly '1.0'
        @($result.learnings.Keys | Sort-Object) |
            Should -Be @('injectedUtf8Bytes', 'schemaVersion', 'selected', 'status')
        $result.learnings.schemaVersion | Should -BeExactly '1.0'
        @($result.learnings.selected).Count | Should -Be 1
        $result.learnings.selected[0].rule | Should -BeExactly 'Verify café &amp; review.'
        $result.markdown | Should -Match ([regex]::Escape($result.learnings.selected[0].rule))
        $script:Utf8.GetByteCount($result.markdown) | Should -Be $result.learnings.injectedUtf8Bytes
    }

    It 'AC-054 independently validates the closed selected-item schema and source binding' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-aaaa0000aaaa0000aaaa0000aaaa0000'
        $file = Write-TestEntry $root 'bound' $id
        $null = Write-TestIndex $root workspace ('b' * 32) @($file)
        $item = @( (Resolve-TestLearning $repo -Audience role).learnings.selected )[0]
        @($item.Keys | Sort-Object) |
            Should -Be @('fileDigest', 'id', 'renderedUtf8Bytes', 'rule', 'sourceId', 'sourceScope')
        $item.Keys | Should -Not -Contain 'schemaVersion'
        $item.id | Should -BeExactly $id
        $item.sourceId | Should -BeExactly ('b' * 32)
        $item.sourceScope | Should -BeExactly 'tenant'
        $item.fileDigest | Should -BeExactly ('sha256:' +
            [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [IO.File]::ReadAllBytes($file))).ToLowerInvariant())
    }

    It 'AC-040/AC-058 renders exact parsed rules with one ordered escape transformation' {
        $vectors = @(
            @{ Raw = 'Review & < > | ` in order.'; Expected = 'Review &amp; &lt; &gt; &#124; &#96; in order.' },
            @{ Raw = 'Already &lt; &amp; ` |'; Expected = 'Already &amp;lt; &amp;amp; &#96; &#124;' },
            @{ Raw = 'Plain café.'; Expected = 'Plain café.' }
        )
        foreach ($vector in $vectors) {
            $repo = New-TestRepo
            $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
            $file = Write-TestEntry $root 'escapes' 'TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' -Rule $vector.Raw
            $null = Write-TestIndex $root workspace ('c' * 32) @($file)
            $parsed = & $script:LearningModule {
                param($sourceBytes) Read-LearningEntry $sourceBytes
            } ([IO.File]::ReadAllBytes($file))
            $expectedFromParsed = $parsed['rule'].Replace('&', '&amp;').Replace('<', '&lt;').
                Replace('>', '&gt;').Replace('|', '&#124;').Replace('`', '&#96;')
            $expectedFromParsed | Should -BeExactly $vector.Expected
            $item = @((Resolve-TestLearning $repo -Audience role).learnings.selected)[0]
            $item.rule | Should -BeExactly $expectedFromParsed
        }
    }

    It 'AC-029 addresses only Coordinator without a role and at most two of each addressed bucket' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $paths = @(
            for ($n = 1; $n -le 8; $n++) {
                Write-TestEntry $root "bucket-$n" ('TL-' + $n.ToString('x32')) `
                    -Roles $(if ($n -le 4) { '[coordinator]' } else { '[developer]' }) `
                    -Rule "Reviewed bucket $n." -Trigger "Case $n"
            }
        )
        $null = Write-TestIndex $root workspace ('d' * 32) $paths
        $coordinator = Resolve-TestLearning $repo -Role '' -SuppressId @('SL-001')
        @($coordinator.learnings.selected).Count | Should -Be 2
        @($coordinator.learnings.selected | ForEach-Object id) |
            Should -Not -Contain ('TL-' + (5).ToString('x32'))
        $both = Resolve-TestLearning $repo -SuppressId @('SL-001')
        @($both.learnings.selected).Count | Should -Be 4
        @($both.learnings.selected | Where-Object { $_.renderedUtf8Bytes -gt 512 }).Count | Should -Be 0
    }

    It 'AC-030 rejects exactly 513 framed UTF-8 bytes as one unsplit rule' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-11111111111111111111111111111111'
        $source = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
        $prefix = "- developer [tenant/$id/$source]: "
        $needed = 513 - $script:Utf8.GetByteCount($prefix)
        $rule = ('é' * [int][Math]::Floor($needed / 2)) + $(if ($needed % 2) { 'x' } else { '' })
        $script:Utf8.GetByteCount($prefix + $rule) | Should -Be 513
        $file = Write-TestEntry $root 'too-wide' $id -Rule $rule
        $null = Write-TestIndex $root workspace $source @($file)
        $result = Resolve-TestLearning $repo -Audience role
        @($result.learnings.selected | Where-Object id -eq $id).Count | Should -Be 0
        $result.learnings.status | Should -BeExactly 'capacity'
        $result.markdown | Should -Not -Match ([regex]::Escape($rule))
    }

    It 'AC-031 measures the entire framed local block at zero and ordinary load' {
        $repo = New-TestRepo
        $result = Resolve-TestLearning $repo -Audience role
        $result.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
        $script:Utf8.GetByteCount($result.markdown) | Should -Be $result.learnings.injectedUtf8Bytes
        $result.markdown | Should -Match '(?s)<<<DATA>>>.*<<<END_DATA>>>'
        $empty = Resolve-TestLearning $repo -Audience role -SkillRoot (Join-Path $repo.Repo 'no-skill')
        @($empty.learnings.selected).Count | Should -Be 0
        $script:Utf8.GetByteCount($empty.markdown) | Should -Be $empty.learnings.injectedUtf8Bytes
        $empty.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
    }
    It 'AC-027 selects eligible exact multirow identities only from a reviewed published Tenant generation' {
        $repo = New-TestRepo
        $fixture = New-MultirowTenant $repo -Successor
        $missing = Resolve-TestLearning $repo -Audience role
        $missing.learnings.status | Should -BeExactly 'repair-needed'
        @($missing.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 0
        Publish-MultirowTenant $fixture
        $indexed = Resolve-TestLearning $repo -Audience role
        @($indexed.learnings.selected | ForEach-Object id | Sort-Object) |
            Should -Be @('TL-002', 'TL-55555555555555555555555555555555')
        @($indexed.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-001'
        [IO.File]::Delete($fixture.Index)
        $again = Resolve-TestLearning $repo -Audience role
        @($again.learnings.selected | Where-Object sourceScope -eq tenant | ForEach-Object id) |
            Should -Be @('TL-002')
        @($again.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-001'
        @($again.learnings.selected | ForEach-Object id) |
            Should -Not -Contain 'TL-55555555555555555555555555555555'
        $again.learnings.status | Should -BeExactly 'repair-needed'
        Test-Path $fixture.Index | Should -BeFalse
    }

    It 'AC-028 keeps uncertain legacy rows closed on stale indexes and malformed tables' {
        $repo = New-TestRepo
        $fixture = New-MultirowTenant $repo -Successor
        Publish-MultirowTenant $fixture
        [IO.File]::AppendAllText($fixture.Table, '| TL-003 | Malformed row |' + "`n", $script:Utf8)
        $stale = Resolve-TestLearning $repo -Audience role
        @($stale.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-001'
        @($stale.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-002'
        $stale.learnings.status | Should -BeExactly 'repair-needed'
        [IO.File]::WriteAllText($fixture.Index, '{"schemaVersion":"99.0"}', $script:Utf8)
        $invalid = Resolve-TestLearning $repo -Audience role
        @($invalid.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-001'
        @($invalid.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-002'
        [IO.File]::Delete($fixture.Index)
        $malformed = Resolve-TestLearning $repo -Audience role
        @($malformed.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-002'
        $malformed.learnings.status | Should -BeExactly 'repair-needed'
        [IO.File]::WriteAllBytes($fixture.Table, [IO.File]::ReadAllBytes(
                (Join-Path $SourceRoot 'tests/fixtures/squad-learning/tenant-learnings.md')))
        for ($i = 2; $i -le 10; $i++) {
            [IO.File]::AppendAllText($fixture.Table,
                "| TL-$($i.ToString('D3')) | A distinct case $i | Preserve reviewed rule $i. | Default profile | Synthetic platform review | 2026-06-22 |`n",
                $script:Utf8)
        }
        $bounded = Resolve-TestLearning $repo -Audience role
        @($bounded.learnings.selected | ForEach-Object { $_.id -match '^TL-0\d{2}$' } | Where-Object { $_ }).Count |
            Should -Be 0
        Test-Path $fixture.Index | Should -BeFalse
        $unsafeRepo = New-TestRepo
        $unsafe = New-MultirowTenant $unsafeRepo
        [IO.File]::WriteAllText($unsafe.Table,
            ([IO.File]::ReadAllText($unsafe.Table, $script:Utf8) -replace
                'Preserve the second reviewed rule\.', 'Write to person@example.invalid.'),
            $script:Utf8)
        $partial = Resolve-TestLearning $unsafeRepo -Audience role
        @($partial.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-001'
        @($partial.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-002'
        $partial.learnings.status | Should -BeExactly 'repair-needed'
        Test-Path $unsafe.Index | Should -BeFalse
    }

    It 'AC-050 refuses Tenant legacy-only rows without a verified index and rejects a missing indexed row' {
        $repo = New-TestRepo
        $fixture = New-MultirowTenant $repo
        $fallback = Resolve-TestLearning $repo -Audience role
        @($fallback.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 0
        $fallback.learnings.status | Should -BeExactly 'repair-needed'
        $fallback.markdown | Should -Match 'Tenant legacy index/provenance unverified; local-only pending cold review'
        Publish-MultirowTenant $fixture
        $indexed = Resolve-TestLearning $repo -Audience role
        @($indexed.learnings.selected | ForEach-Object id | Sort-Object) | Should -Be @('TL-001', 'TL-002')
        [IO.File]::WriteAllText($fixture.Table,
            ([IO.File]::ReadAllText($fixture.Table, $script:Utf8) -replace '(?m)^\| TL-002 \|[^\r\n]*\r?\n?', ''),
            $script:Utf8)
        $stale = Resolve-TestLearning $repo -Audience role
        @($stale.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-002'
        $stale.learnings.status | Should -BeExactly 'repair-needed'
    }

    It 'admits only the pinned legacy table after a Tenant index is lost, with indexed identity and rule parity' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $index = Write-TestLegacyIndex $root
        $pinPath = Join-Path $root 'learnings/provenance.json'
        $pin = [IO.File]::ReadAllText($pinPath, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $pin.kind | Should -BeExactly 'legacy-tenant'
        $pin.sourceId | Should -BeExactly ('d' * 32)
        $pin.fileDigest | Should -BeExactly ('sha256:' +
            [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [IO.File]::ReadAllBytes($index))).ToLowerInvariant())
        $indexed = Resolve-TestLearning $repo -Audience role
        @($indexed.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 1
        [IO.File]::Delete($index)
        $fallback = Resolve-TestLearning $repo -Audience role
        $fallback.learnings.status | Should -BeExactly 'repair-needed'
        @($fallback.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 1
        foreach ($field in @('id', 'sourceScope', 'sourceId', 'rule', 'fileDigest', 'renderedUtf8Bytes')) {
            $fallback.learnings.selected[0][$field] | Should -BeExactly $indexed.learnings.selected[0][$field]
        }
        Test-Path $index | Should -BeFalse
    }

    It 'rejects a rehashed but individually valid indexed Tenant row without its matching reviewed sidecar' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $file = Write-TestEntry $root 'reviewed' 'TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $indexPath = Write-TestIndex $root workspace ('a' * 32) @($file)
        $before = Resolve-TestLearning $repo -Audience role
        @($before.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 1
        $pinPath = Join-Path $root 'learnings/provenance.json'
        $pinBytes = [IO.File]::ReadAllBytes($pinPath)
        $index = [IO.File]::ReadAllText($indexPath, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $index.entries[0].roles = @('tester')
        Write-TestText $indexPath (ConvertTo-Json -InputObject $index -Depth 15)
        $parsed = & $script:LearningModule {
            param($path) Read-LearningJson $path 4194304
        } $indexPath
        { & $script:LearningModule { param($value) Assert-LearningIndex $value 'pack' } $parsed } |
            Should -Not -Throw -Because 'the change is outside the canonical generation tuple'
        $result = Resolve-TestLearning $repo -Audience role
        @($result.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 0
        $result.learnings.status | Should -BeExactly 'repair-needed'
        $result.markdown | Should -Match 'local-only pending cold review'
        [IO.File]::ReadAllBytes($pinPath) | Should -Be $pinBytes
    }

    It 'rejects missing and malformed indexed or missing-index Tenant markers without a header fallback' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $entry = Write-TestEntry $root 'reviewed' 'TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $index = Write-TestIndex $root workspace ('a' * 32) @($entry)
        $pinPath = Join-Path $root 'learnings/provenance.json'
        $original = [IO.File]::ReadAllText($pinPath, $script:Utf8)
        $originalIndex = [IO.File]::ReadAllBytes($index)
        foreach ($variant in @('missing', 'wrong-digest', 'wrong-generation', 'wrong-scope',
                'extra-key', 'duplicate', 'invalid-index')) {
            Write-TestText $pinPath $original
            [IO.File]::WriteAllBytes($index, $originalIndex)
            if ($variant -eq 'invalid-index') {
                Write-TestText $index '{"schemaVersion":"99.0"}'
            }
            switch ($variant) {
                missing { [IO.File]::Delete($pinPath) }
                wrong-digest { Write-TestText $pinPath ($original -replace 'sha256:[0-9a-f]{64}', ('sha256:' + ('0' * 64))) }
                wrong-generation { Write-TestText $pinPath ($original -replace '"corpusGenerationDigest"\s*:\s*"[^"]+"',
                        ('"corpusGenerationDigest": "sha256:' + ('0' * 64) + '"')) }
                wrong-scope { Write-TestText $pinPath ($original -replace '"scope"\s*:\s*"tenant"', '"scope": "upstream"') }
                extra-key { Write-TestText $pinPath ($original -replace '"legacy"\s*:\s*null', '"legacy": null, "extra": true') }
                duplicate { Write-TestText $pinPath ($original -replace '"schemaVersion"\s*:\s*"1.0"',
                        '"schemaVersion": "1.0", "schemaVersion": "1.0"') }
            }
            $result = Resolve-TestLearning $repo -Audience role
            @($result.learnings.selected | Where-Object sourceScope -eq tenant).Count |
                Should -Be 0 -Because $variant
            $result.learnings.status | Should -BeExactly 'repair-needed' -Because $variant
        }
        [IO.File]::Delete($index)
        [IO.File]::Delete($pinPath)
        $without = Resolve-TestLearning $repo -Audience role
        @($without.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 0
        $without.learnings.status | Should -BeExactly 'repair-needed'
        Test-Path $index | Should -BeFalse
    }

    It 'AC-041/AC-049 preserves shipped immutable identity, rule, source ID and exact digest when its index is missing' {
        $repo = New-TestRepo
        $fixture = New-ShippedLegacyFixture
        $indexed = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
        @($indexed.learnings.selected).Count | Should -Be 1
        $indexed.learnings.selected[0].id | Should -BeExactly 'SL-001'
        $index = [IO.File]::ReadAllText($fixture.Index, $script:Utf8)
        [IO.File]::Delete($fixture.Index)
        $fallback = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
        @($fallback.learnings.selected).Count | Should -Be 1
        $fallback.learnings.status | Should -BeExactly 'repair-needed'
        foreach ($field in @('id', 'sourceScope', 'sourceId', 'rule', 'fileDigest', 'renderedUtf8Bytes')) {
            $fallback.learnings.selected[0][$field] | Should -BeExactly $indexed.learnings.selected[0][$field]
        }
        $fallback.learnings.selected[0].fileDigest | Should -BeExactly (
            'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [IO.File]::ReadAllBytes($fixture.Table))).ToLowerInvariant())
        $fallback.learnings.selected[0].sourceId | Should -BeExactly ('99999999999999999999999999999991')
        Test-Path $fixture.Index | Should -BeFalse
        $index | Should -Match '"legacySpan"'
    }

    It 'AC-027/AC-041 verifies multirow shipped indexed versus no-index fallback parity' {
        $repo = New-TestRepo
        $fixture = New-ShippedLegacyFixture
        [IO.File]::WriteAllText($fixture.Table, @'
# Synthetic package legacy table
| id | Scenario / Trigger | Learning / Rule | Scope / Applicability | Source Context | Date Added |
| --- | --- | --- | --- | --- | --- |
| SL-001 | One reviewed case | Use the reviewed platform module first. | All profiles | Synthetic review | 2026-06-22 |
| SL-002 | A second reviewed case | Keep a distinct reviewed rule. | All profiles | Synthetic review | 2026-06-22 |
'@ + "`n", $script:Utf8)
        [IO.File]::Delete($fixture.Index)
        $null = New-Item -ItemType Directory -Path (Join-Path $fixture.Corpus 'entries') -Force
        $publisher = Join-Path $script:Skill 'scripts/New-SquadLearningIndex.ps1'
        $arguments = @('-CorpusRoot', $fixture.Corpus, '-SourceId', ('a' * 32),
            '-SourceKind', 'shipped', '-Scope', 'upstream', '-Generation', '1',
            '-GeneratedAt', '2026-12-16T08:00:00Z', '-LegacySourceId',
            '99999999999999999999999999999991', '-LegacyKind', 'legacy-shared',
            '-LegacyLastVerified', '2026-12-16')
        $preview = & pwsh -NoProfile -File $publisher @arguments | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0 -Because ($preview | ConvertTo-Json -Compress)
        $preview.entries | Should -Be 2
        $written = & pwsh -NoProfile -File $publisher @arguments -Write -Confirmed `
            -ExpectedDigest $preview.digest -ExpectedBytes "$($preview.utf8Bytes)" | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $written.status | Should -BeExactly 'written-local'
        $marker = [IO.File]::ReadAllText($fixture.Marker, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $marker.legacy.digest | Should -BeExactly ('sha256:' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($fixture.Table))).ToLowerInvariant()
        )
        $marker.corpusGenerationDigest | Should -BeExactly $preview.corpusGenerationDigest
        $marker.fileDigest | Should -BeExactly $preview.digest
        $module = $script:LearningModule
        try {
            & $module {
                param($fileDigest, $generation, $indexDigest)
                $script:ShippedLegacyDigest = $fileDigest
                $script:ShippedLegacyGenerationDigest = $generation
                $script:ShippedIndexDigest = $indexDigest
            } $marker.legacy.digest $marker.corpusGenerationDigest $marker.fileDigest
            $indexed = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
            @($indexed.learnings.selected | ForEach-Object id | Sort-Object) | Should -Be @('SL-001', 'SL-002')
            [IO.File]::Delete($fixture.Index)
            $fallback = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
            @($fallback.learnings.selected | ForEach-Object id | Sort-Object) | Should -Be @('SL-001', 'SL-002')
            foreach ($id in @('SL-001', 'SL-002')) {
                $fromIndex = @($indexed.learnings.selected | Where-Object id -eq $id)[0]
                $fromFallback = @($fallback.learnings.selected | Where-Object id -eq $id)[0]
                foreach ($field in @('id', 'sourceScope', 'sourceId', 'rule', 'fileDigest', 'renderedUtf8Bytes')) {
                    $fromFallback[$field] | Should -BeExactly $fromIndex[$field]
                }
            }
            $fallback.learnings.status | Should -BeExactly 'repair-needed'
            Test-Path $fixture.Index | Should -BeFalse
        }
        finally {
            & $module {
                $script:ShippedLegacyDigest = 'sha256:866123f02aa8ed77b91d7985985c2855da9f3d7272de17f7d69d78104c603443'
                $script:ShippedIndexDigest = 'sha256:dc33a71192f9a6de9b2379fcda8ff84639a959157f6a18d4e42682fb1b2aeb7c'
                $script:ShippedLegacyGenerationDigest = 'sha256:c8358890a784ff4263c6f2f25c84dd7201a9f4b8330b4f429add7339c47cad19'
            }
        }
    }

    It 'AC-028/AC-041/AC-061 suppresses a shipped legacy ID across index loss with independently pinned generation' {
        $repo = New-TestRepo
        $fixture = New-ShippedLegacyFixture
        $index = [IO.File]::ReadAllText($fixture.Index, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $marker = [IO.File]::ReadAllText($fixture.Marker, $script:Utf8) | ConvertFrom-Json -AsHashtable
        $tomb = [ordered]@{
            sourceId = $marker.sourceId; scope = 'upstream'; id = 'SL-001'
            byId = 'SL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
            approvedGenerationDigest = $marker.legacy.digest; state = 'superseded'
        }
        $index.tombstones = @($tomb)
        $entryTuple = ConvertTo-Json -InputObject @($marker.sourceId, 'upstream', 'SL-001',
            $marker.legacy.digest, @()) -Compress -Depth 10
        $tombTuple = ConvertTo-Json -InputObject @($marker.sourceId, 'upstream', 'SL-001',
            $tomb.byId, $marker.legacy.digest, 'superseded') -Compress -Depth 10
        $generation = 'sha256:' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes(
                '{"entries":[' + $entryTuple + '],"tombstones":[' + $tombTuple + ']}'))).ToLowerInvariant()
        $index.corpusGenerationDigest = $generation
        $marker.corpusGenerationDigest = $generation
        $marker.suppressedIds = @('SL-001')
        Write-TestText $fixture.Index (ConvertTo-Json -InputObject $index -Depth 15)
        $marker.fileDigest = 'sha256:' + [Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($fixture.Index))).ToLowerInvariant()
        Write-TestText $fixture.Marker (ConvertTo-Json -InputObject $marker -Depth 8)
        $validated = & $script:LearningModule {
            param($path) Read-LearningJson $path 4194304
        } $fixture.Index
        { & $script:LearningModule {
                param($data) Assert-LearningIndex $data 'pack'
            } $validated } | Should -Not -Throw
        $module = $script:LearningModule
        try {
            & $module {
                param($digest, $indexDigest)
                $script:ShippedLegacyGenerationDigest = $digest
                $script:ShippedLegacySuppressedIds = [string[]]@('SL-001')
                $script:ShippedIndexDigest = $indexDigest
            } $generation $marker.fileDigest
            $indexed = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
            @($indexed.learnings.selected | Where-Object id -eq 'SL-001').Count | Should -Be 0
            [IO.File]::Delete($fixture.Index)
            $fallback = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
            @($fallback.learnings.selected | Where-Object id -eq 'SL-001').Count | Should -Be 0
            $fallback.learnings.status | Should -BeExactly 'repair-needed'
            Test-Path $fixture.Index | Should -BeFalse
            $marker.suppressedIds = @()
            Write-TestText $fixture.Marker (ConvertTo-Json -InputObject $marker -Depth 8)
            $conflict = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
            @($conflict.learnings.selected | Where-Object id -eq 'SL-001').Count | Should -Be 0
            $conflict.learnings.status | Should -BeExactly 'repair-needed'
        }
        finally {
            & $module {
                $script:ShippedLegacyGenerationDigest = 'sha256:c8358890a784ff4263c6f2f25c84dd7201a9f4b8330b4f429add7339c47cad19'
                $script:ShippedLegacySuppressedIds = [string[]]@()
                $script:ShippedIndexDigest = 'sha256:dc33a71192f9a6de9b2379fcda8ff84639a959157f6a18d4e42682fb1b2aeb7c'
            }
        }
    }

    It 'AC-028/AC-042 refuses absent, changed, duplicate or unpinned shipped provenance without creating an index' {
        $repo = New-TestRepo
        foreach ($variant in @('missing', 'wrong-digest', 'wrong-generation', 'suppression-conflict',
                'suppression-type', 'extra-key', 'duplicate', 'changed-table', 'invalid-index')) {
            $fixture = New-ShippedLegacyFixture
            if ($variant -ne 'invalid-index') { [IO.File]::Delete($fixture.Index) }
            switch ($variant) {
                missing { [IO.File]::Delete($fixture.Marker) }
                wrong-digest { [IO.File]::WriteAllText($fixture.Marker,
                        ([IO.File]::ReadAllText($fixture.Marker, $script:Utf8) -replace '866123', 'aaaaaa'), $script:Utf8) }
                wrong-generation { [IO.File]::WriteAllText($fixture.Marker,
                        ([IO.File]::ReadAllText($fixture.Marker, $script:Utf8) -replace 'c83588', 'aaaaaa'), $script:Utf8) }
                suppression-conflict { [IO.File]::WriteAllText($fixture.Marker,
                        ([IO.File]::ReadAllText($fixture.Marker, $script:Utf8) -replace
                            '"suppressedIds": \[\]', '"suppressedIds": ["SL-001"]'), $script:Utf8) }
                suppression-type { [IO.File]::WriteAllText($fixture.Marker,
                        ([IO.File]::ReadAllText($fixture.Marker, $script:Utf8) -replace
                            '"suppressedIds": \[\]', '"suppressedIds": "SL-001"'), $script:Utf8) }
                extra-key { [IO.File]::WriteAllText($fixture.Marker,
                        ([IO.File]::ReadAllText($fixture.Marker, $script:Utf8) -replace
                            '"suppressedIds": \[\]', '"suppressedIds": [], "extra": true'), $script:Utf8) }
                duplicate { [IO.File]::WriteAllText($fixture.Marker,
                        ([IO.File]::ReadAllText($fixture.Marker, $script:Utf8) -replace
                            '"schemaVersion": "1.0",', '"schemaVersion": "1.0", "schemaVersion": "1.0",'), $script:Utf8) }
                changed-table { [IO.File]::AppendAllText($fixture.Table, "`n", $script:Utf8) }
                invalid-index { [IO.File]::WriteAllText($fixture.Index, '{not-json', $script:Utf8) }
            }
            $result = Resolve-TestLearning $repo -SkillRoot $fixture.Root -Audience coordinator
            @($result.learnings.selected | Where-Object id -eq 'SL-001').Count |
                Should -Be 0 -Because $variant
            $result.learnings.status | Should -BeExactly 'repair-needed' -Because $variant
            if ($variant -eq 'invalid-index') {
                [IO.File]::ReadAllText($fixture.Index, $script:Utf8) | Should -BeExactly '{not-json'
            }
            else { Test-Path $fixture.Index | Should -BeFalse }
        }
    }

    It 'AC-050 refuses the unindexed Tenant root while retaining a separately indexed Tenant root' {
        $repo = New-TestRepo
        $fixture = New-MultirowTenant $repo
        $another = Join-Path $repo.Repo '.agents/skills/squad-learnings-tenant'
        $file = Write-TestEntry $another 'approved' 'TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $null = Write-TestIndex $another apm ('a' * 32) @($file)
        $settings = Join-Path $repo.Squad 'learning-settings.json'
        Write-TestText $settings '{"schemaVersion":"1.0","storage":"local-only","connectionBindingId":null,"switches":{"query":false,"propose":false,"feedback":false}}'
        $before = [IO.File]::ReadAllBytes($settings)
        $result = Resolve-TestLearning $repo -Audience role
        @($result.learnings.selected | Where-Object sourceScope -eq tenant | ForEach-Object id) |
            Should -Be @('TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')
        @($result.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-001'
        @($result.learnings.selected | ForEach-Object id) | Should -Not -Contain 'TL-002'
        $result.learnings.status | Should -BeExactly 'repair-needed'
        $result.markdown | Should -Match 'local-only pending cold review'
        [IO.File]::ReadAllBytes($settings) | Should -Be $before
        Test-Path $fixture.Index | Should -BeFalse
        Write-TestText $fixture.Index '{"schemaVersion":"99.0"}'
        $invalid = Resolve-TestLearning $repo -Audience role
        @($invalid.learnings.selected | Where-Object sourceScope -eq tenant | ForEach-Object id) |
            Should -Be @('TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')
        [IO.File]::ReadAllText($fixture.Index, $script:Utf8) | Should -BeExactly '{"schemaVersion":"99.0"}'
        [IO.File]::Delete($fixture.Index)
        Copy-Item (Join-Path $script:Skill 'learnings/provenance.json') `
            (Join-Path $fixture.Corpus 'provenance.json')
        $selfAsserted = Resolve-TestLearning $repo -Audience role
        @($selfAsserted.learnings.selected | Where-Object sourceScope -eq tenant | ForEach-Object id) |
            Should -Be @('TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa') -Because 'only the separate valid index can authorize its own Tenant entry'
        $selfAsserted.learnings.status | Should -BeExactly 'repair-needed'
    }

    It 'AC-025/AC-050/AC-064/AC-065 admits indexed Tenant only; unindexed headers cause no rewrite or remote switch' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-dddddddddddddddddddddddddddddddd'
        $file = Write-TestEntry $root 'approved' $id
        $settings = Join-Path $repo.Squad 'learning-settings.json'
        Write-TestText $settings '{"schemaVersion":"1.0","storage":"organization-github","connectionBindingId":null,"switches":{"query":false,"propose":false,"feedback":false}}'
        $before = [IO.File]::ReadAllBytes($settings)
        $entryBefore = [IO.File]::ReadAllBytes($file)
        $missing = Resolve-TestLearning $repo -Audience role
        @($missing.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 0
        $missing.learnings.status | Should -BeExactly 'repair-needed'
        $missing.markdown | Should -Match 'Tenant legacy index/provenance unverified; local-only pending cold review'
        [IO.File]::ReadAllBytes($settings) | Should -Be $before
        [IO.File]::ReadAllBytes($file) | Should -Be $entryBefore
        $index = Write-TestIndex $root workspace ('d' * 32) @($file)
        @((Resolve-TestLearning $repo -Audience role).learnings.selected | Where-Object sourceScope -eq tenant |
            ForEach-Object id) | Should -Be @($id)
        Write-TestText $index '{"schemaVersion":"99.0"}'
        $invalid = Resolve-TestLearning $repo -Audience role
        @($invalid.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 0
        $invalid.learnings.status | Should -BeExactly 'repair-needed'
        [IO.File]::ReadAllText($index) | Should -BeExactly '{"schemaVersion":"99.0"}'
        [IO.File]::ReadAllBytes($settings) | Should -Be $before
    }

    It 'AC-025 collapses identical indexed Tenant copies to one selected identity' {
        $repo = New-TestRepo
        $plugin = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $apm = Join-Path $repo.Repo '.agents/skills/squad-learnings-tenant'
        $id = 'TL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        foreach ($root in @($plugin, $apm)) {
            $file = Write-TestEntry $root 'approved' $id
            $kind = if ($root -eq $apm) { 'apm' } else { 'workspace' }
            $null = Write-TestIndex $root $kind ('a' * 32) @($file)
        }
        $result = Resolve-TestLearning $repo -Audience role
        @($result.learnings.selected | Where-Object id -eq $id).Count | Should -Be 1
        @($result.learnings.selected | Where-Object sourceScope -eq tenant).Count | Should -Be 1
    }
    It 'AC-003a round-trips one confirmed entry through the real cold publisher into exact-one-ID selection' {
        $repo = New-TestRepo
        $root = $repo.Squad
        $entries = Join-Path $root 'learnings/entries'
        [void][IO.Directory]::CreateDirectory($entries)
        $payloadPath = Join-Path $repo.Repo 'entry-payload.json'
        $payload = [ordered]@{
            schemaVersion = '1.0'; slug = 'atomic-round-trip'; scope = 'local'
            profiles = @('default'); packs = @('dotnet'); roles = @('developer')
            trigger = 'A local reviewer needs a check'
            rule = 'Verify the reviewed check before advancing.'
            source_context = 'Synthetic confirmed local entry'
            date_added = '2026-12-16'; last_verified = '2026-12-16'; supersedes = @()
        }
        Write-TestText $payloadPath (ConvertTo-Json -InputObject $payload -Depth 6 -Compress)
        $generator = Join-Path $script:Skill 'scripts/New-SquadLearningEntry.ps1'
        $preview = & pwsh -NoProfile -File $generator -PayloadPath $payloadPath -DestinationRoot $root | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $preview.status | Should -BeExactly 'preview'
        $preview.id | Should -Match '^LL-[0-9a-f]{32}$'
        $written = & pwsh -NoProfile -File $generator -PayloadPath $payloadPath -DestinationRoot $root `
            -Write -Confirmed -ExpectedDigest $preview.digest -ExpectedBytes $preview.utf8Bytes | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $written.id | Should -BeExactly $preview.id
        $file = Join-Path $root $preview.entryPath
        $bytes = [IO.File]::ReadAllBytes($file)
        [Linq.Enumerable]::SequenceEqual($bytes, $script:Utf8.GetBytes($preview.entryContent)) | Should -BeTrue
        $entry = & $script:LearningModule { param($content) Read-LearningEntry -Bytes $content } $bytes
        $entry['id'] | Should -BeExactly $preview.id
        @($entry.Keys | Sort-Object) | Should -Be @(@('schemaVersion', 'id', 'scope', 'profiles',
                    'packs', 'roles', 'trigger', 'rule', 'source_context', 'date_added',
                    'last_verified', 'supersedes') | Sort-Object)
        $before = Resolve-TestLearning $repo -SuppressId @('SL-001')
        @($before.learnings.selected).Count | Should -Be 0
        $publisher = Join-Path $script:Skill 'scripts/New-SquadLearningIndex.ps1'
        $arguments = @('-CorpusRoot', (Join-Path $root 'learnings'), '-SourceId',
            '1234567890abcdef1234567890abcdef', '-SourceKind', 'workspace',
            '-Scope', 'local', '-Generation', '1', '-GeneratedAt', '2026-12-16T08:00:00Z')
        $coldPreview = & pwsh -NoProfile -File $publisher @arguments | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $coldPreview.status | Should -BeExactly 'preview'
        Test-Path (Join-Path $root 'learnings/index.json') | Should -BeFalse
        $published = & pwsh -NoProfile -File $publisher @arguments -Write -Confirmed `
            -ExpectedDigest $coldPreview.digest -ExpectedBytes "$($coldPreview.utf8Bytes)" | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $published.status | Should -BeExactly 'written-local'
        $index = Join-Path $root 'learnings/index.json'
        $parsed = & $script:LearningModule { param($path) Read-LearningJson $path 4194304 } $index
        { & $script:LearningModule { param($data) Assert-LearningIndex $data 'pack' } $parsed } |
            Should -Not -Throw
        $first = Resolve-TestLearning $repo -SuppressId @('SL-001')
        $second = Resolve-TestLearning $repo -SuppressId @('SL-001')
        @($first.learnings.selected).Count | Should -Be 1
        $first.learnings.selected[0].id | Should -BeExactly $preview.id
        $first.learnings.selected[0].fileDigest | Should -BeExactly `
            ('sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant())
        $second.learnings.selected[0].id | Should -BeExactly $preview.id
        [IO.File]::ReadAllBytes($file) | Should -Be $bytes
    }

    It 'LRN-20 round-trips project entries through the derived index and reports a stale listing without writing' {
        $repo = New-TestRepo
        $tracked = Join-Path $repo.Repo '.github/squad-learnings'
        $generator = Join-Path $script:Skill 'scripts/New-SquadLearningEntry.ps1'
        $update = Join-Path $script:Skill 'scripts/Update-SquadProjectLearningIndex.ps1'
        $publisher = Join-Path $script:Skill 'scripts/New-SquadLearningIndex.ps1'
        $writeProject = {
            param([string]$Slug, [string]$Rule)
            $payloadPath = Join-Path $repo.Repo "$Slug.json"
            Write-TestText $payloadPath (ConvertTo-Json -Compress -Depth 6 -InputObject ([ordered]@{
                        schemaVersion = '1.0'; slug = $Slug; scope = 'project'
                        profiles = @('default'); packs = @('dotnet'); roles = @('developer')
                        trigger = 'A reviewed project check'; rule = $Rule
                        source_context = 'Synthetic project entry reviewed in a pull request'
                        date_added = '2026-12-16'; last_verified = '2026-12-16'; supersedes = @()
                    }))
            $preview = & pwsh -NoProfile -File $generator -PayloadPath $payloadPath -DestinationRoot $tracked -Action project |
                ConvertFrom-Json
            $LASTEXITCODE | Should -Be 0
            $preview.id | Should -Match '^PL-[0-9a-f]{32}$'
            $preview.entryPath | Should -BeExactly "entries/$Slug.md"
            $written = & pwsh -NoProfile -File $generator -PayloadPath $payloadPath -DestinationRoot $tracked -Action project `
                -Write -Confirmed -ExpectedDigest $preview.digest -ExpectedBytes $preview.utf8Bytes | ConvertFrom-Json
            $LASTEXITCODE | Should -Be 0
            $written.status | Should -BeExactly 'written-local'
            Remove-Item -LiteralPath $payloadPath
            $written.id
        }
        $first = & $writeProject 'project-check' 'Run the reviewed project check before advancing.'
        Test-Path (Join-Path $tracked 'entries/project-check.md') | Should -BeTrue
        $entry = & $script:LearningModule { param($b) Read-LearningEntry -Bytes $b } ([IO.File]::ReadAllBytes((Join-Path $tracked 'entries/project-check.md')))
        $entry['scope'] | Should -BeExactly 'project'
        # The tracked folder never holds its own index; -IndexRoot is required and confined to the squad root.
        $common = @('-NoProfile', '-File', $publisher, '-CorpusRoot', $tracked, '-SourceId', ('c' * 32),
            '-SourceKind', 'workspace', '-Scope', 'project', '-Generation', '1', '-GeneratedAt', '2026-12-16T08:00:00Z')
        (& pwsh @common | ConvertFrom-Json).reasonCode | Should -BeExactly 'index-path'
        (& pwsh @common -IndexRoot $tracked | ConvertFrom-Json).reasonCode | Should -BeExactly 'index-path'
        $missing = Resolve-TestLearning $repo -SuppressId @('SL-001')
        $missing.learnings.status | Should -BeExactly 'repair-needed'
        $missing.learnings.reasonCode | Should -BeExactly 'project-index-stale'
        @($missing.learnings.selected).Count | Should -Be 0
        $built = & pwsh -NoProfile -File $update -SquadRoot $repo.Squad | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $built.status | Should -BeExactly 'rebuilt'
        $built.entries | Should -Be 1
        Test-Path (Join-Path $tracked 'index.json') | Should -BeFalse
        (& pwsh -NoProfile -File $update -SquadRoot $repo.Squad -Check | ConvertFrom-Json).status | Should -BeExactly 'current'
        $current = Resolve-TestLearning $repo -SuppressId @('SL-001')
        $current.learnings.status | Should -BeExactly 'selected'
        $current.learnings.Contains('reasonCode') | Should -BeFalse
        @($current.learnings.selected | ForEach-Object id) | Should -Be @($first)
        $current.learnings.selected[0].sourceScope | Should -BeExactly 'project'
        # A project entry outranks a private one for the same bucket.
        $local = Write-TestEntry $repo.Squad 'private-rule' 'LL-abcdefabcdefabcdefabcdefabcdefab' -Scope local -Profiles '[default]' -Packs '[dotnet]'
        $null = Write-TestIndex $repo.Squad workspace ('d' * 32) @($local)
        @((Resolve-TestLearning $repo -SuppressId @('SL-001')).learnings.selected | ForEach-Object id) |
            Should -Be @($first, 'LL-abcdefabcdefabcdefabcdefabcdefab')
        # A new tracked file (for example from a merged pull request) makes the listing stale:
        # only verified indexed rows are served and the brief writes nothing.
        $second = & $writeProject 'second-check' 'Keep the second reviewed project check.'
        $before = @(Get-ChildItem $repo.Repo -File -Recurse -Force | ForEach-Object { "$($_.FullName):$((Get-FileHash $_.FullName).Hash)" })
        $jsonText = & pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo -SquadRoot $repo.Squad -Roles developer -AsJson
        $LASTEXITCODE | Should -Be 0
        $stale = ($jsonText | ConvertFrom-Json).learnings
        $stale.status | Should -BeExactly 'repair-needed'
        $stale.reasonCode | Should -BeExactly 'project-index-stale'
        @($stale.selected | ForEach-Object id) | Should -Contain $first
        @($stale.selected | ForEach-Object id) | Should -Not -Contain $second
        $markdown = (& pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo -SquadRoot $repo.Squad -Roles developer) -join "`n"
        $markdown | Should -Match 'Update-SquadProjectLearningIndex\.ps1'
        @(Get-ChildItem $repo.Repo -File -Recurse -Force | ForEach-Object { "$($_.FullName):$((Get-FileHash $_.FullName).Hash)" }) |
            Should -Be $before
        (& pwsh -NoProfile -File $update -SquadRoot $repo.Squad -Check | ConvertFrom-Json).status | Should -BeExactly 'stale'
        (& pwsh -NoProfile -File $update -SquadRoot $repo.Squad | ConvertFrom-Json).entries | Should -Be 2
        $fresh = Resolve-TestLearning $repo -SuppressId @('SL-001')
        $fresh.learnings.status | Should -BeExactly 'selected'
        @($fresh.learnings.selected | ForEach-Object id) | Should -Contain $second
        # A member squad shares the one tracked folder through its own derived index.
        $member = Join-Path $repo.Squad 'members/left'
        [void][IO.Directory]::CreateDirectory($member)
        (Resolve-TestLearning $repo -SquadRoot $member -SuppressId @('SL-001')).learnings.reasonCode |
            Should -BeExactly 'project-index-stale'
        (& pwsh -NoProfile -File $update -SquadRoot $member | ConvertFrom-Json).status | Should -BeExactly 'rebuilt'
        @((Resolve-TestLearning $repo -SquadRoot $member -SuppressId @('SL-001')).learnings.selected | ForEach-Object id) |
            Should -Contain $first
    }

    It 'reads indexed shipped legacy SL-001, maps upstream to global and remains offline' {
        $repo = New-TestRepo
        $result = Resolve-TestLearning $repo
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Contain 'SL-001'
        $result.learnings.selected[0].sourceScope | Should -Be 'global'
        $result.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
    }

    It 'reads only the indexed tenant legacy row and keeps it suppressed by an indexed approved successor' {
        $repo = New-TestRepo
        $apm = Join-Path $repo.Repo '.agents/skills/squad-learnings-tenant'
        $null = Write-TestLegacyIndex $apm
        $legacy = Resolve-TestLearning $repo
        @($legacy.learnings.selected | ForEach-Object { $_.id }) | Should -Contain 'TL-001'
        $replacement = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-99999999999999999999999999999999'
        $path = Write-TestEntry $replacement 'replacement' $id -Supersedes '[TL-001]'
        $null = Write-TestIndex $replacement workspace '99999999999999999999999999999999' @($path)
        $resolved = Resolve-TestLearning $repo
        @($resolved.learnings.selected | ForEach-Object { $_.id }) | Should -Contain $id
        @($resolved.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain 'TL-001'
    }

    It 'discovers plugin/workspace/APM entry roots, filters real profile/packs/role and honors local ID suppression' {
        $repo = New-TestRepo
        $plugin = Join-Path $repo.Repo '.github/skills/squad'
        $workspace = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $apm = Join-Path $repo.Repo '.agents/skills/squad-learnings-tenant'
        $upstreamId = 'SL-11111111111111111111111111111111'
        $tenantId = 'TL-22222222222222222222222222222222'
        $apmId = 'TL-33333333333333333333333333333333'
        $wrongId = 'TL-44444444444444444444444444444444'
        $a = Write-TestEntry $plugin 'plugin' $upstreamId -Scope upstream -Roles '[coordinator]'
        $b = Write-TestEntry $workspace 'workspace' $tenantId -Packs '[dotnet]'
        $c = Write-TestEntry $apm 'apm' $apmId -Profiles '[full]'
        $d = Write-TestEntry $apm 'wrong-role' $wrongId -Roles '[tester]'
        $null = Write-TestIndex $plugin 'plugin' '11111111111111111111111111111111' @($a)
        $null = Write-TestIndex $workspace 'workspace' '22222222222222222222222222222222' @($b)
        $null = Write-TestIndex $apm 'apm' '33333333333333333333333333333333' @($c, $d)
        $result = Resolve-TestLearning $repo -SuppressId @('SL-001')
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Contain $tenantId
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Contain $upstreamId
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $apmId
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $wrongId
        $result.learnings.selected.Count | Should -BeLessOrEqual 4
        $unpacked = Resolve-TestLearning $repo -Packs @()
        @($unpacked.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $tenantId
    }

    It 'does not let an unpinned shipped copy self-assert protected priority' {
        $repo = New-TestRepo
        $skill = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $protectedId = 'SL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $protected = Write-TestEntry $skill 'protected' $protectedId -Scope upstream -Roles '[coordinator]'
        $null = Write-TestIndex $skill shipped 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' @($protected) -Protected @($protectedId)
        $local = Write-TestEntry $repo.Squad 'local' 'LL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' -Scope local -Roles '[coordinator]'
        $null = Write-TestIndex $repo.Squad workspace 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab' @($local)
        $result = Resolve-TestLearning $repo -SkillRoot $skill
        @($result.learnings.selected | ForEach-Object id) | Should -Not -Contain $protectedId
        $result.learnings.selected[0].id | Should -Be 'LL-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $result.learnings.status | Should -BeExactly 'repair-needed'
    }

    It 'supports a configured user skill without treating tenant scope as a stack-derived pack' {
        $repo = New-TestRepo
        $homeRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $root = Join-Path $homeRoot '.github/skills/squad-learnings-tenant'
        $file = Write-TestEntry $root 'user' 'TL-55555555555555555555555555555555' -Packs '[foundry]'
        $null = Write-TestIndex $root user '55555555555555555555555555555555' @($file)
        $excluded = Resolve-TestLearning $repo -UserRoot $homeRoot
        @($excluded.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain 'TL-55555555555555555555555555555555'
        $included = Resolve-TestLearning $repo -UserRoot $homeRoot -Packs @('foundry')
        @($included.learnings.selected | ForEach-Object { $_.id }) | Should -Contain 'TL-55555555555555555555555555555555'
    }

    It 'AC-020 keeps coordinator and addressed-role hydration bounded as the approved corpus grows to 4096' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $paths = [string[]]::new(4096)
        $fileBytes = @{}
        for ($n = 1; $n -le $paths.Length; $n++) {
            $id = 'TL-' + $n.ToString('x32')
            $role = if ($n -eq 1) { '["*"]' } elseif ($n -le 3) { '[coordinator]' } else { '[developer]' }
            $profile = if ($n -le 5) { '[default]' } else { '[full]' }
            $paths[$n - 1] = Write-TestEntry $root "growth-$n" $id -Roles $role -Profiles $profile `
                -Rule "Reviewed rule $n." -Trigger "Case $n"
            if ($n -le 5) { $fileBytes[$id] = [IO.FileInfo]::new($paths[$n - 1]).Length }
        }
        $generations = @{}
        foreach ($size in @(1, 10, 100, 1000, 4096)) {
            $null = Write-TestIndex $root workspace ('b' * 32) $paths[0..($size - 1)]
            $generations[$size] = @(
                [IO.File]::ReadAllBytes((Join-Path $root 'learnings/index.json')),
                [IO.File]::ReadAllBytes((Join-Path $root 'learnings/provenance.json'))
            )
        }
        $original = & $script:LearningModule { (Get-Command Read-LearningSelectedBytes).ScriptBlock }
        $hydrationReads = [Collections.Generic.List[object]]::new()
        # Intercept the selected-source read seam; it still performs the real file I/O.
        Mock -ModuleName SquadLearnings -CommandName Read-LearningSelectedBytes -MockWith {
            param([string]$Path)
            $bytes = & $original $Path
            $number = [int]([regex]::Match([IO.Path]::GetFileName($Path), '^growth-(\d+)\.md$').Groups[1].Value)
            $hydrationReads.Add([pscustomobject]@{
                    Id = 'TL-' + $number.ToString('x32'); Bytes = $bytes.Length
                    Digest = 'sha256:' + [Convert]::ToHexString(
                        [Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
                })
            return ,$bytes
        }
        $stableMarkdown = @{}
        foreach ($size in @(1, 10, 100, 1000, 4096)) {
            [IO.File]::WriteAllBytes((Join-Path $root 'learnings/index.json'), $generations[$size][0])
            [IO.File]::WriteAllBytes((Join-Path $root 'learnings/provenance.json'), $generations[$size][1])
            foreach ($audience in @('coordinator', 'role', 'both')) {
                $hydrationReads.Clear()
                $result = Resolve-TestLearning $repo -Audience $audience `
                    -SkillRoot (Join-Path $repo.Repo 'no-skill')
                $expected = if ($size -eq 1) {
                    @(1)
                } elseif ($audience -eq 'coordinator') {
                    @(2, 3)
                } elseif ($audience -eq 'role') {
                    @(4, 5)
                } else {
                    @(2, 3, 4, 5)
                }
                @($result.learnings.selected | ForEach-Object id) |
                    Should -Be @($expected | ForEach-Object { 'TL-' + $_.ToString('x32') }) `
                    -Because "approved corpus size $size, audience $audience"
                $result.learnings.status | Should -BeExactly 'selected'
                $result.learnings.selected.Count | Should -BeLessOrEqual 4
                $result.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
                $script:Utf8.GetByteCount($result.markdown) |
                    Should -Be $result.learnings.injectedUtf8Bytes
                if ($size -eq 10) { $stableMarkdown[$audience] = $result.markdown }
                elseif ($size -gt 10) {
                    $result.markdown | Should -BeExactly $stableMarkdown[$audience] `
                        -Because "irrelevant approved entries must not change $audience output at size $size"
                }
                $hydrationReads.Count | Should -Be $result.learnings.selected.Count `
                    -Because "only selected sources should be hydrated at size $size for $audience"
                $readBytes = 0; $selectedBytes = 0
                foreach ($item in $result.learnings.selected) {
                    $bucket = if ($audience -eq 'role' -or
                        ($audience -eq 'both' -and $item.id -in @(
                                ('TL-' + (4).ToString('x32')), ('TL-' + (5).ToString('x32'))))) {
                        'developer'
                    } else { 'coordinator' }
                    $framed = "- $bucket [$($item.sourceScope)/$($item.id)/$($item.sourceId)]: $($item.rule)"
                    $item.renderedUtf8Bytes | Should -Be $script:Utf8.GetByteCount($framed)
                    $item.renderedUtf8Bytes | Should -BeLessOrEqual 512
                    $selectedBytes += $fileBytes[$item.id]
                    $read = @($hydrationReads | Where-Object Id -eq $item.id)
                    $read.Count | Should -Be 1
                    $read[0].Bytes | Should -Be $fileBytes[$item.id]
                    $read[0].Digest | Should -BeExactly $item.fileDigest
                    $readBytes += $read[0].Bytes
                }
                $readBytes | Should -Be $selectedBytes
                $readBytes | Should -BeLessOrEqual (4 * 8192)
            }
        }
    }

    It 'skips entire oversized UTF-8 rules and enforces both bucket and aggregate limits' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $paths = @(
            for ($n = 1; $n -le 8; $n++) {
                $role = if ($n -le 4) { '[coordinator]' } else { '[developer]' }
                $rule = if ($n -eq 1) { 'é' * 230 } else { "Rule $n with UTF-8 café." }
                Write-TestEntry $root "rule-$n" ('TL-' + $n.ToString('x32')) -Roles $role -Rule $rule -Trigger "Case $n"
            }
        )
        $null = Write-TestIndex $root workspace 'cccccccccccccccccccccccccccccccc' $paths
        $result = Resolve-TestLearning $repo
        $result.learnings.selected.Count | Should -BeLessOrEqual 4
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain ('TL-' + (1).ToString('x32'))
        foreach ($item in $result.learnings.selected) { $item.renderedUtf8Bytes | Should -BeLessOrEqual 512 }
        $result.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
        $script:Utf8.GetByteCount($result.markdown) | Should -Be $result.learnings.injectedUtf8Bytes
    }

    It 'never spills a fifth rule or a partial fourth rule beyond the 2048-byte rendered block' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $paths = @(
            for ($n = 1; $n -le 6; $n++) {
                Write-TestEntry $root "large-$n" ('TL-' + $n.ToString('x32')) `
                    -Roles $(if ($n -le 3) { '[coordinator]' } else { '[developer]' }) `
                    -Rule ('é' * 213) -Trigger "Case $n"
            }
        )
        $null = Write-TestIndex $root workspace 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' $paths
        $result = Resolve-TestLearning $repo -SuppressId @('SL-001')
        $result.learnings.selected.Count | Should -BeLessThan 4
        $result.learnings.status | Should -Be 'capacity'
        $result.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
        foreach ($item in $result.learnings.selected) { $item.renderedUtf8Bytes | Should -BeLessOrEqual 512 }
    }

    It 'reserves final repair diagnostics within the UTF-8 block even after four eligible rules' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $paths = @(
            for ($n = 1; $n -le 4; $n++) {
                Write-TestEntry $root "near-cap-$n" ('TL-' + $n.ToString('x32')) `
                    -Roles $(if ($n -le 2) { '[coordinator]' } else { '[developer]' }) `
                    -Rule ('é' * 198) -Trigger "Case $n"
            }
        )
        $null = Write-TestIndex $root workspace 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' $paths
        $invalid = Join-Path $repo.Repo '.agents/skills/squad-learnings-tenant/learnings/index.json'
        Write-TestText $invalid '{"schemaVersion":"99.0"}'
        $result = Resolve-TestLearning $repo -SuppressId @('SL-001')
        $result.learnings.status | Should -Be 'repair-needed'
        $result.learnings.selected.Count | Should -BeGreaterThan 0
        $result.learnings.selected.Count | Should -BeLessThan 4
        $result.learnings.injectedUtf8Bytes | Should -BeLessOrEqual 2048
        $script:Utf8.GetByteCount($result.markdown) | Should -Be $result.learnings.injectedUtf8Bytes
    }

    It 'degrades stale, mixed-version and corrupt Tenant indexes without a hot header fallback or repair write' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $id = 'TL-dddddddddddddddddddddddddddddddd'
        $file = Write-TestEntry $root 'fallback' $id
        $before = [IO.File]::ReadAllBytes($file)
        $result = Resolve-TestLearning $repo
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $id
        $result.learnings.status | Should -BeExactly 'repair-needed'
        $result.markdown | Should -Match 'local-only pending cold review'
        $script:Utf8.GetString([IO.File]::ReadAllBytes($file)) | Should -Be ($script:Utf8.GetString($before))
        $index = Write-TestIndex $root workspace 'dddddddddddddddddddddddddddddddd' @($file)
        Write-TestText $file ((Get-Content $file -Raw) -replace 'Prefer the reviewed component', 'Use something else')
        $stale = Resolve-TestLearning $repo
        @($stale.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $id
        $stale.learnings.status | Should -Be 'repair-needed'
        Write-TestText $index '{"schemaVersion":"99.0"}'
        $fallback = Resolve-TestLearning $repo
        @($fallback.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $id
        $fallback.learnings.status | Should -Be 'repair-needed'
        [IO.File]::ReadAllText($index) | Should -Be '{"schemaVersion":"99.0"}'
        Write-TestText $index '{not-json'
        $corrupt = Resolve-TestLearning $repo
        @($corrupt.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $id
        $corrupt.learnings.status | Should -Be 'repair-needed'
        [IO.File]::ReadAllText($index) | Should -Be '{not-json'
        for ($i = 1; $i -le 9; $i++) {
            $null = Write-TestEntry $root "extra-$i" ('TL-' + $i.ToString('x32'))
        }
        $bounded = Resolve-TestLearning $repo
        @($bounded.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain $id
        $bounded.learnings.status | Should -BeExactly 'repair-needed'
    }

    It 'binds workspace-local entries to the selected federation member without sibling reads' {
        $repo = New-TestRepo
        $left = Join-Path $repo.Squad 'members/left'
        $right = Join-Path $repo.Squad 'members/right'
        $a = Write-TestEntry $left 'left' 'LL-eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' -Scope local
        $b = Write-TestEntry $right 'right' 'LL-ffffffffffffffffffffffffffffffff' -Scope local
        $null = Write-TestIndex $left workspace 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' @($a)
        $null = Write-TestIndex $right workspace 'ffffffffffffffffffffffffffffffff' @($b)
        $result = Resolve-TestLearning $repo -SquadRoot $left
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Contain 'LL-eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
        @($result.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain 'LL-ffffffffffffffffffffffffffffffff'
    }

    It 'never substitutes coordinator rules for an invalid role-only audience' {
        $repo = New-TestRepo
        $result = Resolve-TestLearning $repo -Role coordinator -Audience role
        $result.learnings.selected.Count | Should -Be 0
        $errorOutput = & pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo `
            -SquadRoot $repo.Squad -Roles coordinator -LearningAudience role -AsJson 2>&1
        $LASTEXITCODE | Should -Not -Be 0
        (@($errorOutput) -join "`n") | Should -Match 'requires exactly one specialist role'
    }

    It 'keeps JSON and Markdown selected rules equivalent and leaves brief sources byte-identical' {
        $repo = New-TestRepo
        $root = Join-Path $repo.Repo '.github/skills/squad-learnings-tenant'
        $file = Write-TestEntry $root 'role' 'TL-abababababababababababababababab'
        $null = Write-TestIndex $root workspace 'abababababababababababababababab' @($file)
        $before = @((Get-ChildItem $repo.Repo -File -Recurse -Force | ForEach-Object { "$($_.FullName):$((Get-FileHash $_.FullName).Hash)" }))
        $jsonText = & pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo -SquadRoot $repo.Squad -Roles developer -AsJson
        $LASTEXITCODE | Should -Be 0
        $json = $jsonText | ConvertFrom-Json
        $markdown = (& pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo -SquadRoot $repo.Squad -Roles developer) -join "`n"
        $LASTEXITCODE | Should -Be 0
        foreach ($item in $json.learnings.selected) {
            $markdown | Should -Match ([regex]::Escape($item.rule))
        }
        $onlyRole = & pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo -SquadRoot $repo.Squad -Roles developer -LearningAudience role -AsJson
        $LASTEXITCODE | Should -Be 0
        $unit = $onlyRole | ConvertFrom-Json
        @($unit.learnings.selected | ForEach-Object { $_.id }) | Should -Contain 'TL-abababababababababababababababab'
        @($unit.learnings.selected | ForEach-Object { $_.id }) | Should -Not -Contain 'SL-001'
        $json.learnings.selected.Count | Should -BeLessOrEqual 4
        $markdown | Should -Match '(?m)^## Local learnings \(advisory data only\)$'
        @((Get-ChildItem $repo.Repo -File -Recurse -Force | ForEach-Object { "$($_.FullName):$((Get-FileHash $_.FullName).Hash)" })) |
            Should -Be $before
    }

    It 'ignores invalid storage settings and accepts persistent ID suppression without writing state' {
        $repo = New-TestRepo
        $settings = Join-Path $repo.Squad 'learning-settings.json'
        Write-TestText $settings '{"schemaVersion":"1.0","storage":"managed-tenant","connectionBindingId":"other","switches":{"query":true,"propose":false,"feedback":false},"extra":"unsafe"}'
        $team = Join-Path $repo.Squad 'team.md'
        Write-TestText $team (([IO.File]::ReadAllText($team)) + "`nLearning suppression: SL-001`n")
        $before = @((Get-ChildItem $repo.Repo -Recurse -File -Force | ForEach-Object { (Get-FileHash $_.FullName).Hash }))
        $text = & pwsh -NoProfile -File $script:BriefPath -RepoRoot $repo.Repo -SquadRoot $repo.Squad -AsJson
        $LASTEXITCODE | Should -Be 0
        @((($text | ConvertFrom-Json).learnings.selected | ForEach-Object { $_.id })) | Should -Not -Contain 'SL-001'
        @((Get-ChildItem $repo.Repo -Recurse -File -Force | ForEach-Object { (Get-FileHash $_.FullName).Hash })) | Should -Be $before
    }
}
