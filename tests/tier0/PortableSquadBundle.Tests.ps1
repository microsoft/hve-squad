#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SourceRoot',
    Justification = 'Read inside Pester BeforeAll.')]
param([string]$SourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path)

BeforeAll {
    $script:Root = (Resolve-Path -LiteralPath $SourceRoot).Path
    $script:Scripts = Join-Path $script:Root 'squad-src/.github/skills/squad/scripts'
    $script:TempRoot = Join-Path ([IO.Path]::GetTempPath()) ("portable-squad-{0}" -f [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($script:TempRoot) | Out-Null
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    function Invoke-PortableCli {
        param([string]$Name, [string[]]$Arguments)
        $output = & pwsh -NoProfile -File (Join-Path $script:Scripts $Name) @Arguments 2>&1 | Out-String
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
    }

    function Invoke-PortableImportWithBindingMap {
        param(
            [string]$RepoRoot,
            [string]$PlanPath,
            [string]$ExpectedPlanSha256,
            [hashtable]$BindingMap
        )
        $id = [guid]::NewGuid().ToString('N')
        $mapPath = Join-Path $script:TempRoot "$id-binding-map.json"
        $driverPath = Join-Path $script:TempRoot "$id-import.ps1"
        $BindingMap | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $mapPath -Encoding utf8NoBOM
        @'
param(
    [string]$ImportScript,
    [string]$RepoRoot,
    [string]$PlanPath,
    [string]$ExpectedPlanSha256,
    [string]$MapPath
)
$map = Get-Content -LiteralPath $MapPath -Raw | ConvertFrom-Json -AsHashtable -Depth 30
& $ImportScript `
    -RepoRoot $RepoRoot `
    -PlanPath $PlanPath `
    -ExpectedPlanSha256 $ExpectedPlanSha256 `
    -ConnectionBindingMap $map `
    -Confirmed
exit $LASTEXITCODE
'@ | Set-Content -LiteralPath $driverPath -Encoding utf8NoBOM
        $output = & pwsh -NoProfile -File $driverPath `
            -ImportScript (Join-Path $script:Scripts 'Import-SquadBundle.ps1') `
            -RepoRoot $RepoRoot -PlanPath $PlanPath `
            -ExpectedPlanSha256 $ExpectedPlanSha256 -MapPath $mapPath 2>&1 | Out-String
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
    }

    function Initialize-TestSquadRepository {
        param([string]$Name = [guid]::NewGuid().ToString('N'))
        $repo = Join-Path $script:TempRoot $Name
        [IO.Directory]::CreateDirectory($repo) | Out-Null
        $choices = Join-Path $repo 'choices.json'
        $payload = Join-Path $repo 'payload.json'
        @{
            confirmed = $true
            squadRoot = '.copilot-tracking/squad'
            runId = "portable-fixture-$Name"
            profile = 'default'
            naming = 'skip'
            notify = @{ approvalChannel = 'in-chat'; enabled = $false }
            sessionModel = ''
        } | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $choices -Encoding utf8NoBOM
        $prepared = Invoke-PortableCli -Name 'Get-SquadInitContext.ps1' -Arguments @(
            '-RepoRoot', $repo, '-ChoicesPath', $choices, '-PayloadPath', $payload
        )
        if ($prepared.ExitCode -ne 0) { throw $prepared.Output }
        $initialized = Invoke-PortableCli -Name 'Initialize-Squad.ps1' -Arguments @(
            '-RepoRoot', $repo, '-PayloadPath', $payload, '-Direct'
        )
        if ($initialized.ExitCode -ne 0) { throw $initialized.Output }
        Remove-Item -LiteralPath $choices,$payload -Force
        $repo
    }

    function Build-TestPortableBundle {
        param([string]$SourceRepo, [string]$Name)
        $plan = Join-Path $script:TempRoot "$Name-plan.json"
        $bundle = Join-Path $script:TempRoot "$Name.zip"
        $preview = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $SourceRepo,
            '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'squad',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z',
            '-PlanPath', $plan
        )
        $preview.ExitCode | Should -Be 0
        $receipt = $preview.Output | ConvertFrom-Json
        $export = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $SourceRepo,
            '-PlanPath', $plan,
            '-ExpectedPlanSha256', $receipt.planSha256,
            '-DestinationPath', $bundle,
            '-Confirmed'
        )
        $export.ExitCode | Should -Be 0
        [pscustomobject]@{ Plan = $plan; Bundle = $bundle; Receipt = ($export.Output | ConvertFrom-Json) }
    }

    function Copy-ZipEntry {
        param([string]$ArchivePath, [string]$EntryPath, [byte[]]$Bytes)
        $stream = [IO.FileStream]::new($ArchivePath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Update, $false)
            try {
                $entry = @($archive.Entries | Where-Object FullName -eq $EntryPath | Select-Object -First 1)
                if ($entry) { $entry.Delete() }
                $created = $archive.CreateEntry($EntryPath, [IO.Compression.CompressionLevel]::NoCompression)
                $writer = $created.Open()
                try { $writer.Write($Bytes, 0, $Bytes.Length) }
                finally { $writer.Dispose() }
            }
            finally { $archive.Dispose() }
        }
        finally { $stream.Dispose() }
    }
}

AfterAll {
    if (Test-Path -LiteralPath $script:TempRoot) {
        Remove-Item -LiteralPath $script:TempRoot -Recurse -Force
    }
}

Describe 'Portable Squad bundle contract' {
    It 'creates deterministic validated squad bundles without mutable state' {
        $source = Initialize-TestSquadRepository -Name 'export-source'
        $first = Build-TestPortableBundle -SourceRepo $source -Name 'deterministic-a'
        $second = Build-TestPortableBundle -SourceRepo $source -Name 'deterministic-b'

        $validated = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $first.Bundle)
        $validated.ExitCode | Should -Be 0
        ($validated.Output | ConvertFrom-Json).status | Should -Be 'valid'
        (Get-FileHash -LiteralPath $first.Bundle -Algorithm SHA256).Hash |
            Should -Be (Get-FileHash -LiteralPath $second.Bundle -Algorithm SHA256).Hash
        $first.Receipt.inventoryCount | Should -Be 0
        $archive = [IO.Compression.ZipFile]::OpenRead($first.Bundle)
        try {
            @($archive.Entries | Where-Object FullName -eq 'squad-bundle.json').Count | Should -Be 1
        }
        finally { $archive.Dispose() }
    }

    It 'excludes local learning candidates and refuses a forged candidate export plan' {
        $source = Initialize-TestSquadRepository -Name 'candidate-exclusion'
        $relative = '.copilot-tracking/squad/learning-candidates.json'
        $candidate = Join-Path $source $relative
        [IO.File]::WriteAllText($candidate, '{"restricted":"local only"}')
        $plan = Join-Path $script:TempRoot 'candidate-exclusion-plan.json'
        $bundle = Join-Path $script:TempRoot 'candidate-exclusion.zip'
        $preview = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'squad', '-ExportedAtUtc', '2026-11-30T12:00:00Z', '-PlanPath', $plan
        )
        $preview.ExitCode | Should -Be 0 -Because $preview.Output
        $object = Get-Content -LiteralPath $plan -Raw | ConvertFrom-Json -AsHashtable
        @($object.files | Where-Object path -eq $relative).Count | Should -Be 0
        $export = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $source, '-PlanPath', $plan,
            '-ExpectedPlanSha256', ($preview.Output | ConvertFrom-Json).planSha256,
            '-DestinationPath', $bundle, '-Confirmed'
        )
        $export.ExitCode | Should -Be 0 -Because $export.Output
        $archive = [IO.Compression.ZipFile]::OpenRead($bundle)
        try { @($archive.Entries | Where-Object FullName -eq $relative).Count | Should -Be 0 }
        finally { $archive.Dispose() }
        $object.files += [ordered]@{
            path = $relative; absolutePath = $candidate; bytes = (Get-Item $candidate).Length
            sha256 = (Get-FileHash $candidate).Hash.ToLowerInvariant()
            classification = 'portable'; destinationRole = 'squad'; inclusionReason = 'forged'
        }
        [IO.File]::WriteAllText($plan, ($object | ConvertTo-Json -Depth 30 -Compress))
        $refused = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $source, '-PlanPath', $plan,
            '-ExpectedPlanSha256', (Get-FileHash $plan).Hash.ToLowerInvariant(),
            '-DestinationPath', (Join-Path $script:TempRoot 'candidate-forged.zip'), '-Confirmed'
        )
        $refused.ExitCode | Should -Be 1
        $refused.Output | Should -Match 'excludes local learning candidates'
    }

    It 'excludes private review state and rejects forged export and import inputs before private entry use' {
        $source = Initialize-TestSquadRepository -Name 'private-review-export'
        $private = '.copilot-tracking/squad/learning-review.json'
        $privateFile = Join-Path $source $private
        $marker = '{"privateReviewMarker":"fake-only"}'
        [IO.File]::WriteAllText($privateFile, $marker)
        $temporaryPrivate = '.copilot-tracking/squad/.learning-review-' + ('a' * 32) + '.tmp'
        [IO.File]::WriteAllText((Join-Path $source $temporaryPrivate), $marker)
        foreach ($member in @('issue-12', 'pr-34')) {
            $memberPath = Join-Path $source ".copilot-tracking/squad/members/$member/learning-review.json"
            [IO.Directory]::CreateDirectory((Split-Path -Parent $memberPath)) | Out-Null
            [IO.File]::WriteAllText($memberPath, $marker)
        }
        $plan = Join-Path $script:TempRoot 'private-review-export-plan.json'
        $bundle = Join-Path $script:TempRoot 'private-review-valid.zip'
        $preview = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $source, '-Scope', 'squad',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z', '-PlanPath', $plan
        )
        $preview.ExitCode | Should -Be 0 -Because $preview.Output
        $planBytes = [IO.File]::ReadAllBytes($plan)
        $planObject = [Text.Encoding]::UTF8.GetString($planBytes) | ConvertFrom-Json -AsHashtable
        @($planObject.manifest.inventory | Where-Object { $_.path -match 'learning-review' }).Count | Should -Be 0
        ([Text.Encoding]::UTF8.GetString($planBytes)) | Should -Not -Match 'privateReviewMarker'
        $export = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $source, '-PlanPath', $plan,
            '-ExpectedPlanSha256', ($preview.Output | ConvertFrom-Json).planSha256,
            '-DestinationPath', $bundle, '-Confirmed'
        )
        $export.ExitCode | Should -Be 0 -Because $export.Output
        $archive = [IO.Compression.ZipFile]::OpenRead($bundle)
        try {
            @($archive.Entries | Where-Object { $_.FullName -match 'learning-review' }).Count | Should -Be 0
        } finally { $archive.Dispose() }

        # A supplied plan can bypass normal inventory selection. Guard the
        # export action independently before it opens the named private file.
        $planObject.files += [ordered]@{
            path = $private; absolutePath = $privateFile; bytes = (Get-Item $privateFile).Length
            sha256 = (Get-FileHash $privateFile).Hash.ToLowerInvariant()
            classification = 'portable'; destinationRole = 'squad'; inclusionReason = 'forged'
        }
        [IO.File]::WriteAllText($plan, ($planObject | ConvertTo-Json -Depth 30 -Compress))
        $blocked = Join-Path $script:TempRoot 'private-review-blocked.zip'
        $refused = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $source, '-PlanPath', $plan,
            '-ExpectedPlanSha256', (Get-FileHash $plan).Hash.ToLowerInvariant(),
            '-DestinationPath', $blocked, '-Confirmed'
        )
        $refused.ExitCode | Should -Be 1
        $refused.Output | Should -Match 'excludes private learning state'
        Test-Path $blocked | Should -BeFalse

        $target = Initialize-TestSquadRepository -Name 'private-review-target'
        $targetSidecar = Join-Path $target $private
        [IO.File]::WriteAllText($targetSidecar, '{"privateReviewMarker":"existing-target"}')
        $before = (Get-FileHash $targetSidecar).Hash
        $importPlan = Join-Path $script:TempRoot 'private-review-import-plan.json'
        $importPreview = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $bundle, '-PlanPath', $importPlan
        )
        $importPreview.ExitCode | Should -Be 0 -Because $importPreview.Output
        $poison = Join-Path $script:TempRoot 'private-review-poison.zip'
        Copy-Item -LiteralPath $bundle -Destination $poison
        Copy-ZipEntry -ArchivePath $poison -EntryPath $private -Bytes ([Text.Encoding]::UTF8.GetBytes($marker))
        $deniedPreview = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $poison
        )
        $deniedPreview.ExitCode | Should -Be 1
        $deniedPreview.Output | Should -Match 'private learning state'
        $poisonTemporary = Join-Path $script:TempRoot 'private-review-temporary.zip'
        Copy-Item -LiteralPath $bundle -Destination $poisonTemporary
        Copy-ZipEntry -ArchivePath $poisonTemporary -EntryPath $temporaryPrivate -Bytes ([Text.Encoding]::UTF8.GetBytes($marker))
        $deniedTemporary = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $poisonTemporary
        )
        $deniedTemporary.ExitCode | Should -Be 1
        $deniedTemporary.Output | Should -Match 'private learning state'

        # Direct apply does not trust a preview, even if a forged plan has a
        # matching hash and the archive was changed after that preview.
        $importObject = Get-Content -LiteralPath $importPlan -Raw | ConvertFrom-Json -AsHashtable
        $importObject.status = 'preview'
        $importObject.conflicts = @()
        $importObject.bundlePath = $poison
        $importObject.bundleSha256 = (Get-FileHash $poison).Hash.ToLowerInvariant()
        [IO.File]::WriteAllText($importPlan, ($importObject | ConvertTo-Json -Depth 30 -Compress))
        $deniedApply = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $importPlan,
            '-ExpectedPlanSha256', (Get-FileHash $importPlan).Hash.ToLowerInvariant(), '-Confirmed'
        )
        $deniedApply.ExitCode | Should -Be 1
        $deniedApply.Output | Should -Match 'private learning state'
        (Get-FileHash $targetSidecar).Hash | Should -Be $before

        $importObject.bundlePath = $bundle
        $importObject.bundleSha256 = (Get-FileHash $bundle).Hash.ToLowerInvariant()
        $importObject.files += [ordered]@{
            sourcePath = $private; targetPath = $private; bytes = 10
            sha256 = ('a' * 64); destinationRole = 'squad'; status = 'create'
        }
        [IO.File]::WriteAllText($importPlan, ($importObject | ConvertTo-Json -Depth 30 -Compress))
        $deniedPlan = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $importPlan,
            '-ExpectedPlanSha256', (Get-FileHash $importPlan).Hash.ToLowerInvariant(), '-Confirmed'
        )
        $deniedPlan.ExitCode | Should -Be 1
        $deniedPlan.Output | Should -Match 'private learning state'
        (Get-FileHash $targetSidecar).Hash | Should -Be $before
    }

    It 'rejects archive traversal and duplicate JSON keys before extraction' {
        $unsafe = Join-Path $script:TempRoot 'unsafe.zip'
        $stream = [IO.FileStream]::new($unsafe, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $false)
            try {
                $entry = $archive.CreateEntry('../escape.json')
                $writer = $entry.Open()
                try { $bytes = [Text.Encoding]::UTF8.GetBytes('{}'); $writer.Write($bytes, 0, $bytes.Length) }
                finally { $writer.Dispose() }
            }
            finally { $archive.Dispose() }
        }
        finally { $stream.Dispose() }
        $result = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $unsafe)
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match 'Unsafe portable archive entry'

        $source = Initialize-TestSquadRepository -Name 'duplicate-source'
        $valid = Build-TestPortableBundle -SourceRepo $source -Name 'duplicate-base'
        $duplicate = Join-Path $script:TempRoot 'duplicate.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $duplicate
        Copy-ZipEntry -ArchivePath $duplicate -EntryPath 'squad-bundle.json' -Bytes (
            [Text.Encoding]::UTF8.GetBytes('{"formatVersion":"1.0","formatVersion":"1.0"}')
        )
        $duplicateResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $duplicate)
        $duplicateResult.ExitCode | Should -Be 1
        $duplicateResult.Output | Should -Match 'duplicate-json-property'

        $fifo = Join-Path $script:TempRoot 'fifo.zip'
        $stream = [IO.FileStream]::new($fifo, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $false)
            try {
                $entry = $archive.CreateEntry('docs/fifo.txt')
                $entry.ExternalAttributes = 0x10000000
                $writer = $entry.Open()
                try { $bytes = [Text.Encoding]::UTF8.GetBytes('fifo'); $writer.Write($bytes, 0, $bytes.Length) }
                finally { $writer.Dispose() }
            }
            finally { $archive.Dispose() }
        }
        finally { $stream.Dispose() }
        $fifoResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $fifo)
        $fifoResult.ExitCode | Should -Be 1
        $fifoResult.Output | Should -Match 'unsupported type'
    }

    It 'rejects stale hashes and probable secret material' {
        $source = Initialize-TestSquadRepository -Name 'tamper-source'
        $valid = Build-TestPortableBundle -SourceRepo $source -Name 'tamper-base'
        $stale = Join-Path $script:TempRoot 'stale.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $stale
        $archive = [IO.Compression.ZipFile]::OpenRead($stale)
        try {
            $reader = $archive.GetEntry('squad-bundle.json').Open()
            try {
                $memory = [IO.MemoryStream]::new()
                $reader.CopyTo($memory)
                $manifestText = [Text.Encoding]::UTF8.GetString($memory.ToArray())
                $manifestText = $manifestText.Replace('"kind":"squad"', '"kind":"members"')
            }
            finally {
                $reader.Dispose()
                if ($memory) { $memory.Dispose() }
            }
        }
        finally { $archive.Dispose() }
        Copy-ZipEntry -ArchivePath $stale -EntryPath 'squad-bundle.json' -Bytes ([Text.Encoding]::UTF8.GetBytes($manifestText))
        $staleResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $stale)
        $staleResult.ExitCode | Should -Be 1
        $staleResult.Output | Should -Match 'exportId'

        $secret = Join-Path $script:TempRoot 'secret.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $secret
        Copy-ZipEntry -ArchivePath $secret -EntryPath 'docs/leak.txt' -Bytes (
            [Text.Encoding]::UTF8.GetBytes('ghp_abcdefghijklmnopqrstuvwxyz1234567890')
        )
        $secretResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $secret)
        $secretResult.ExitCode | Should -Be 1
        $secretResult.Output | Should -Match 'probable secret material'

        Import-Module (Join-Path $script:Scripts 'SquadPortability.psm1') -Force
        $lineTwoUnc = [Text.Encoding]::UTF8.GetBytes(("header`n" + '\\server\share\folder\file.txt'))
        @(Test-SquadPortableSecretContent -Bytes $lineTwoUnc -Path 'docs/line-two.txt') |
            Should -Contain 'docs/line-two.txt:unc-user-path'
    }

    It 'rejects unsupported versions and case-colliding or reserved names' {
        $source = Initialize-TestSquadRepository -Name 'version-source'
        $valid = Build-TestPortableBundle -SourceRepo $source -Name 'version-base'
        $versioned = Join-Path $script:TempRoot 'versioned.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $versioned
        $archive = [IO.Compression.ZipFile]::OpenRead($versioned)
        try {
            $reader = $archive.GetEntry('squad-bundle.json').Open()
            try {
                $memory = [IO.MemoryStream]::new()
                $reader.CopyTo($memory)
                $manifestText = [Text.Encoding]::UTF8.GetString($memory.ToArray()).Replace(
                    '"formatVersion":"1.0"', '"formatVersion":"2.0"'
                )
            }
            finally { $reader.Dispose(); $memory.Dispose() }
        }
        finally { $archive.Dispose() }
        Copy-ZipEntry -ArchivePath $versioned -EntryPath 'squad-bundle.json' -Bytes ([Text.Encoding]::UTF8.GetBytes($manifestText))
        $versionResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $versioned)
        $versionResult.ExitCode | Should -Be 1
        $versionResult.Output | Should -Match 'Unsupported portable bundle format'

        $collision = Join-Path $script:TempRoot 'collision.zip'
        $stream = [IO.FileStream]::new($collision, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $false)
            try {
                foreach ($path in @('docs/Case.md', 'docs/case.md', 'CON.txt')) {
                    $entry = $archive.CreateEntry($path)
                    $writer = $entry.Open()
                    try { $bytes = [Text.Encoding]::UTF8.GetBytes('x'); $writer.Write($bytes, 0, $bytes.Length) }
                    finally { $writer.Dispose() }
                }
            }
            finally { $archive.Dispose() }
        }
        finally { $stream.Dispose() }
        $collisionResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $collision)
        $collisionResult.ExitCode | Should -Be 1
        $collisionResult.Output | Should -Match 'duplicate/case-colliding|reserved-device-name'

        $shadow = Join-Path $script:TempRoot 'shadow.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $shadow
        $archive = [IO.Compression.ZipFile]::OpenRead($shadow)
        try {
            $reader = $archive.GetEntry('squad-bundle.json').Open()
            try {
                $memory = [IO.MemoryStream]::new()
                $reader.CopyTo($memory)
                $manifestObj = [Text.Encoding]::UTF8.GetString($memory.ToArray()) | ConvertFrom-Json -AsHashtable -Depth 100
            }
            finally { $reader.Dispose(); $memory.Dispose() }
        }
        finally { $archive.Dispose() }
        $manifestObj.roster[0].teamRows[0]['Role'] = 'coordinator'
        Import-Module (Join-Path $script:Scripts 'SquadPortability.psm1') -Force
        { Assert-SquadPortableManifest -Manifest $manifestObj } | Should -Throw '*protected governance*'
    }

    It 'exports only declared connector-owned dependencies' {
        $workspace = Join-Path $script:TempRoot 'connector-export'
        [IO.Directory]::CreateDirectory($workspace) | Out-Null
        $connector = Invoke-PortableCli -Name 'New-SquadConnector.ps1' -Arguments @(
            '-WorkspaceRoot', $workspace, '-ConnectorId', 'acme-test',
            '-EndpointKind', 'agent', '-Capabilities', 'research',
            '-Roles', 'researcher', '-Contact', 'acme@example.invalid'
        )
        $connector.ExitCode | Should -Be 0
        $squadRoot = Join-Path $workspace '.copilot-tracking/squad'
        [IO.Directory]::CreateDirectory($squadRoot) | Out-Null
        @(
            '# Squad Roster', '',
            '| Role | Member Name | Agent Name (Primary) | Alternate Agents | Selection Cue | Invocation | Model Tier | Deliverable Root |',
            '| --- | --- | --- | --- | --- | --- | --- | --- |',
            '| researcher |  | Squad Researcher |  | Research | task | default | .copilot-tracking/research/ |',
            '', '## Connector Bindings', '',
            '| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |',
            '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |',
            '| acme-test | acme-test | connectors/acme-test.json | agent | replace | role | role:researcher | External |  | researcher | original |'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $squadRoot 'team.md') -Encoding utf8NoBOM
        @(
            '# Squad Routing', '',
            '| Pattern / Keyword | Role(s) | Autonomy Tier | Parallel-Eligible |',
            '| --- | --- | --- | --- |',
            '| research | researcher | auto | yes |'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $squadRoot 'routing.md') -Encoding utf8NoBOM
        Set-Content -LiteralPath (Join-Path $workspace 'scripts/Run-unrelated-Connector.ps1') -Value '# unrelated' -Encoding utf8NoBOM

        $plan = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $workspace, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'connector', '-ConnectorPolicy', 'selected', '-ConnectorIds', 'acme-test',
            '-ConnectorDepth', 'all', '-ExportedAtUtc', '2026-11-30T12:00:00Z'
        )
        $plan.ExitCode | Should -Be 0
        $paths = @(($plan.Output | ConvertFrom-Json).manifest.inventory.path)
        $paths | Should -Contain 'connectors/acme-test.ownership.json'
        $paths | Should -Contain 'scripts/Run-acme-test-Connector.ps1'
        $paths | Should -Not -Contain 'scripts/Run-unrelated-Connector.ps1'
    }

    It 'normalizes comma-separated member and connector selections under pwsh File' {
        $workspace = Join-Path $script:TempRoot 'multi-select-export'
        $federationRoot = Join-Path $workspace '.copilot-tracking/squad'
        [IO.Directory]::CreateDirectory($federationRoot) | Out-Null
        foreach ($id in @('conn-a', 'conn-b', 'conn-c')) {
            $connectorRoot = Join-Path $workspace 'connectors'
            [IO.Directory]::CreateDirectory($connectorRoot) | Out-Null
            @{
                schemaVersion = '1.1'
                connectorId = $id
                endpointKind = 'agent'
            } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $connectorRoot "$id.json") -Encoding utf8NoBOM
        }
        @(
            '# Squad Federation', '',
            '| Sub-squad | Profile | Kind | Location | Owner | Description |',
            '| --- | --- | --- | --- | --- | --- |',
            '| alpha | default | member | members/alpha | test | Alpha |',
            '| beta | default | member | members/beta | test | Beta |',
            '| gamma | default | member | members/gamma | test | Gamma |'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $federationRoot 'federation.md') -Encoding utf8NoBOM
        @(
            '# Meta Routing', '',
            '| Pattern / Domain | Sub-squad | Parallel-Eligible |',
            '| --- | --- | --- |',
            '| alpha | alpha | yes |',
            '| beta | beta | yes |',
            '| gamma | gamma | yes |'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $federationRoot 'meta-routing.md') -Encoding utf8NoBOM
        foreach ($name in @('alpha', 'beta', 'gamma')) {
            $memberRoot = Join-Path $federationRoot "members/$name"
            [IO.Directory]::CreateDirectory($memberRoot) | Out-Null
            @(
                '# Squad Roster', '', 'Model routing: ranked', '',
                '| Role | Member Name | Agent Name (Primary) | Alternate Agents | Selection Cue | Invocation | Model Tier | Model | Deliverable Root |',
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- |',
                '| researcher |  | Squad Researcher |  | Research | task | default |  | .copilot-tracking/research/ |',
                '', '## Connector Bindings', '',
                '| Binding ID | Connector ID | Manifest | Endpoint Kind | Role Mode | Target Kind | Target | Member Name | Added Role | Aligned Role | Default Execution |',
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |',
                '| conn-a | conn-a | connectors/conn-a.json | agent | replace | role | role:researcher | Acme A |  | researcher | original |',
                '| conn-b | conn-b | connectors/conn-b.json | agent | replace | role | role:researcher | Acme B |  | researcher | original |',
                '| conn-c | conn-c | connectors/conn-c.json | agent | replace | role | role:researcher | Acme C |  | researcher | original |'
            ) -join "`n" | Set-Content -LiteralPath (Join-Path $memberRoot 'team.md') -Encoding utf8NoBOM
            @(
                '# Squad Routing', '',
                '| Pattern / Keyword | Role(s) | Autonomy Tier | Parallel-Eligible |',
                '| --- | --- | --- | --- |',
                '| research | researcher | auto | yes |'
            ) -join "`n" | Set-Content -LiteralPath (Join-Path $memberRoot 'routing.md') -Encoding utf8NoBOM
        }

        $plan = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $workspace, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'members', '-MemberNames', 'alpha,beta',
            '-ConnectorPolicy', 'selected', '-ConnectorIds', 'conn-a,conn-b',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z'
        )
        $plan.ExitCode | Should -Be 0 -Because $plan.Output
        $manifest = ($plan.Output | ConvertFrom-Json).manifest
        @($manifest.selectedMembers) | Should -Be @('alpha', 'beta')
        @($manifest.connectors.connectorId | Sort-Object) | Should -Be @('conn-a', 'conn-b')
        @($manifest.connectors.connectorId) | Should -Not -Contain 'conn-c'
        @($manifest.inventory.path) | Should -Not -Contain 'connectors/conn-c.json'
    }

    It 'fails closed on export policies that have no portable implementation' {
        $source = Initialize-TestSquadRepository -Name 'unsupported-policy-source'
        foreach ($policy in @(
                @{ Name = 'StatePolicy'; Value = 'examples' },
                @{ Name = 'StatePolicy'; Value = 'migrations' },
                @{ Name = 'DependencyPolicy'; Value = 'vendor-eligible' }
            )) {
            $arguments = @(
                '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
                '-Scope', 'squad', "-$($policy.Name)", $policy.Value
            )
            $result = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments $arguments
            $result.ExitCode | Should -Be 1
            $result.Output | Should -Match 'is not supported'
        }
    }

    It 'imports a selected connector through the registration transaction' {
        $source = Initialize-TestSquadRepository -Name 'connector-import-source'
        $target = Initialize-TestSquadRepository -Name 'connector-import-target'
        $built = Invoke-PortableCli -Name 'New-SquadConnector.ps1' -Arguments @(
            '-WorkspaceRoot', $source, '-ConnectorId', 'acme-port',
            '-EndpointKind', 'agent', '-Capabilities', 'research',
            '-Roles', 'researcher', '-Contact', 'acme@example.invalid'
        )
        $built.ExitCode | Should -Be 0
        $registered = Invoke-PortableCli -Name 'Register-SquadConnector.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-ManifestPath', 'connectors/acme-port.json', '-BindingId', 'acme-port',
            '-RoleMode', 'replace', '-TargetRole', 'researcher',
            '-MemberName', 'Acme Research', '-DefaultExecution', 'connector',
            '-RunId', 'connector-source', '-Confirmed'
        )
        $registered.ExitCode | Should -Be 0
        $exportPlan = Join-Path $script:TempRoot 'connector-import-export-plan.json'
        $bundle = Join-Path $script:TempRoot 'connector-import.zip'
        $planned = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'connector', '-ConnectorPolicy', 'selected',
            '-ConnectorIds', 'acme-port', '-ConnectorDepth', 'all',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z', '-PlanPath', $exportPlan
        )
        $planned.ExitCode | Should -Be 0
        $planReceipt = $planned.Output | ConvertFrom-Json
        $exported = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $source, '-PlanPath', $exportPlan,
            '-ExpectedPlanSha256', $planReceipt.planSha256,
            '-DestinationPath', $bundle, '-Confirmed'
        )
        $exported.ExitCode | Should -Be 0
        $importPlan = Join-Path $script:TempRoot 'connector-import-plan.json'
        $preview = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $bundle, '-PlanPath', $importPlan
        )
        $preview.ExitCode | Should -Be 0
        $previewReceipt = $preview.Output | ConvertFrom-Json
        $previewReceipt.status | Should -Be 'preview'
        $applied = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $importPlan,
            '-ExpectedPlanSha256', $previewReceipt.planSha256, '-Confirmed'
        )
        $applied.ExitCode | Should -Be 0
        (Get-Content -LiteralPath (Join-Path $target '.copilot-tracking/squad/team.md') -Raw) |
            Should -Match '\| acme-port \| acme-port \| connectors/acme-port\.json \|'
    }

    It 'pins apply-time maps and requires exact target/auth reuse for connector binding IDs' {
        $source = Initialize-TestSquadRepository -Name 'connector-identity-source'
        $built = Invoke-PortableCli -Name 'New-SquadConnector.ps1' -Arguments @(
            '-WorkspaceRoot', $source, '-ConnectorId', 'acme-bound',
            '-EndpointKind', 'agent', '-Capabilities', 'research',
            '-Roles', 'researcher', '-Contact', 'acme@example.invalid'
        )
        $built.ExitCode | Should -Be 0
        $registered = Invoke-PortableCli -Name 'Register-SquadConnector.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-ManifestPath', 'connectors/acme-bound.json', '-BindingId', 'acme-bound',
            '-RoleMode', 'replace', '-TargetRole', 'researcher',
            '-MemberName', 'Acme Research', '-DefaultExecution', 'connector',
            '-RunId', 'connector-bound-source', '-Confirmed'
        )
        $registered.ExitCode | Should -Be 0
        [ordered]@{
            schemaVersion = '1.0'; scope = 'squad'
            defaultBindings = [ordered]@{
                connectors = [ordered]@{ 'acme-bound' = 'portable-ado' }
            }
            bindings = @([ordered]@{
                    bindingId = 'portable-ado'; provider = 'azure-devops'; serverId = 'ado-portable'
                    status = 'active'; target = [ordered]@{ organization = 'source-org'; project = 'Source' }
                    authRef = 'env:ADO_SOURCE'; allowedRoles = @('*')
                    allowedConnectors = @('acme-bound'); allowedOperations = @('read', 'write')
                    isolationMode = 'strict'
                })
        } | ConvertTo-Json -Depth 20 |
            Set-Content -LiteralPath (Join-Path $source '.copilot-tracking/squad/connections.json') -Encoding utf8NoBOM
        $ownershipPath = Join-Path $source 'connectors/acme-bound.ownership.json'
        $ownership = Get-Content -LiteralPath $ownershipPath -Raw | ConvertFrom-Json -AsHashtable -Depth 20
        $ownership.connectionBindingRefs = @('portable-ado')
        $ownership | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $ownershipPath -Encoding utf8NoBOM

        $exportPlan = Join-Path $script:TempRoot 'connector-identity-export-plan.json'
        $bundle = Join-Path $script:TempRoot 'connector-identity.zip'
        $exportPreview = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'connector', '-ConnectorPolicy', 'selected',
            '-ConnectorIds', 'acme-bound', '-ConnectorDepth', 'all',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z', '-PlanPath', $exportPlan
        )
        $exportPreview.ExitCode | Should -Be 0 -Because $exportPreview.Output
        $exportReceipt = $exportPreview.Output | ConvertFrom-Json
        $exported = Invoke-PortableCli -Name 'Export-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $source, '-PlanPath', $exportPlan,
            '-ExpectedPlanSha256', $exportReceipt.planSha256,
            '-DestinationPath', $bundle, '-Confirmed'
        )
        $exported.ExitCode | Should -Be 0 -Because $exported.Output
        $archive = [IO.Compression.ZipFile]::OpenRead($bundle)
        try {
            @($archive.Entries | Where-Object FullName -eq 'squad-bundle.json').Count | Should -Be 1
            @($archive.Entries | Where-Object FullName -match '(^|/)connections\.json$').Count | Should -Be 0
            foreach ($entry in @($archive.Entries | Where-Object Length -gt 0)) {
                $reader = [IO.StreamReader]::new($entry.Open(), [Text.UTF8Encoding]::new($false), $true)
                try {
                    $entryText = $reader.ReadToEnd()
                }
                finally {
                    $reader.Dispose()
                }
                $entryText | Should -Not -Match 'source-org|env:ADO_SOURCE' -Because $entry.FullName
            }
        }
        finally {
            $archive.Dispose()
        }

        $reviewedBinding = @{
            bindingId = 'portable-ado'; provider = 'azure-devops'; serverId = 'ado-portable'
            status = 'active'; target = @{ organization = 'reviewed-org'; project = 'Reviewed' }
            authRef = 'env:ADO_REVIEWED'; allowedRoles = @('*')
            allowedConnectors = @('acme-bound'); allowedOperations = @('read', 'write')
            isolationMode = 'strict'
        }
        $reviewedMap = @{ 'portable-ado' = $reviewedBinding }

        $newTarget = {
            param([string]$Name, [string]$Organization, [string]$AuthRef)
            $repo = Initialize-TestSquadRepository -Name $Name
            [ordered]@{
                schemaVersion = '1.0'; scope = 'squad'
                defaultBindings = [ordered]@{
                    connectors = [ordered]@{ 'acme-bound' = 'portable-ado' }
                }
                bindings = @([ordered]@{
                        bindingId = 'portable-ado'; provider = 'azure-devops'; serverId = 'ado-portable'
                        status = 'active'; target = [ordered]@{ organization = $Organization; project = 'Reviewed' }
                        authRef = $AuthRef; allowedRoles = @('*')
                        allowedConnectors = @('acme-bound'); allowedOperations = @('read', 'write')
                        isolationMode = 'strict'
                    })
            } | ConvertTo-Json -Depth 20 |
                Set-Content -LiteralPath (Join-Path $repo '.copilot-tracking/squad/connections.json') -Encoding utf8NoBOM
            $repo
        }

        $mapTarget = & $newTarget 'connector-map-conflict-target' 'reviewed-org' 'env:ADO_REVIEWED'
        $mapPlan = Join-Path $script:TempRoot 'connector-map-conflict-plan.json'
        $mapPreviewText = & (Join-Path $script:Scripts 'Get-SquadImportPlan.ps1') `
            -RepoRoot $mapTarget -BundlePath $bundle -PlanPath $mapPlan `
            -ConnectionBindingMap $reviewedMap 2>&1 | Out-String
        $mapPreview = $mapPreviewText | ConvertFrom-Json
        @($mapPreview).Count | Should -Be 1
        $mapBeforeTeam = Get-FileHash -LiteralPath (Join-Path $mapTarget '.copilot-tracking/squad/team.md') -Algorithm SHA256
        $changedMap = @{
            'portable-ado' = @{
                bindingId = 'portable-ado'; provider = 'azure-devops'; serverId = 'ado-portable'
                status = 'active'; target = @{ organization = 'unreviewed-org'; project = 'Reviewed' }
                authRef = 'env:ADO_REVIEWED'; allowedRoles = @('*')
                allowedConnectors = @('acme-bound'); allowedOperations = @('read', 'write')
                isolationMode = 'strict'
            }
        }
        $mapConflict = Invoke-PortableImportWithBindingMap `
            -RepoRoot $mapTarget -PlanPath $mapPlan `
            -ExpectedPlanSha256 $mapPreview.planSha256 -BindingMap $changedMap
        $mapConflict.ExitCode | Should -Be 1
        $mapConflict.Output | Should -Match 'conflicts with the reviewed import plan'
        (Get-FileHash -LiteralPath (Join-Path $mapTarget '.copilot-tracking/squad/team.md') -Algorithm SHA256).Hash |
            Should -Be $mapBeforeTeam.Hash

        $collisionTarget = & $newTarget 'connector-id-collision-target' 'other-org' 'env:ADO_OTHER'
        $collisionPlan = Join-Path $script:TempRoot 'connector-id-collision-plan.json'
        $collisionPreviewText = & (Join-Path $script:Scripts 'Get-SquadImportPlan.ps1') `
            -RepoRoot $collisionTarget -BundlePath $bundle -PlanPath $collisionPlan `
            -ConnectionBindingMap $reviewedMap 2>&1 | Out-String
        $collisionPreview = $collisionPreviewText | ConvertFrom-Json
        $collisionTeamBefore = Get-FileHash -LiteralPath (Join-Path $collisionTarget '.copilot-tracking/squad/team.md') -Algorithm SHA256
        $collisionConnBefore = Get-FileHash -LiteralPath (Join-Path $collisionTarget '.copilot-tracking/squad/connections.json') -Algorithm SHA256
        $collision = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $collisionTarget, '-PlanPath', $collisionPlan,
            '-ExpectedPlanSha256', $collisionPreview.planSha256, '-Confirmed'
        )
        $collision.ExitCode | Should -Be 1
        $collision.Output | Should -Match 'Connection binding ID collision'
        (Get-FileHash -LiteralPath (Join-Path $collisionTarget '.copilot-tracking/squad/team.md') -Algorithm SHA256).Hash |
            Should -Be $collisionTeamBefore.Hash
        (Get-FileHash -LiteralPath (Join-Path $collisionTarget '.copilot-tracking/squad/connections.json') -Algorithm SHA256).Hash |
            Should -Be $collisionConnBefore.Hash
        Test-Path -LiteralPath (Join-Path $collisionTarget 'connectors/acme-bound.json') | Should -BeFalse

        $reuseTarget = & $newTarget 'connector-id-reuse-target' 'reviewed-org' 'env:ADO_REVIEWED'
        $reusePlan = Join-Path $script:TempRoot 'connector-id-reuse-plan.json'
        $reusePreviewText = & (Join-Path $script:Scripts 'Get-SquadImportPlan.ps1') `
            -RepoRoot $reuseTarget -BundlePath $bundle -PlanPath $reusePlan `
            -ConnectionBindingMap $reviewedMap 2>&1 | Out-String
        $reusePreview = $reusePreviewText | ConvertFrom-Json
        $reused = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $reuseTarget, '-PlanPath', $reusePlan,
            '-ExpectedPlanSha256', $reusePreview.planSha256, '-Confirmed'
        )
        $reused.ExitCode | Should -Be 0 -Because $reused.Output
        $reusePlanObj = Get-Content -LiteralPath $reusePlan -Raw | ConvertFrom-Json -AsHashtable -Depth 50
        $receipt = Get-Content -LiteralPath (Join-Path $reuseTarget $reusePlanObj.receiptPath) -Raw | ConvertFrom-Json
        $receipt.connectionRefsActivated | Should -BeTrue
        $reuseConnections = Get-Content -LiteralPath (Join-Path $reuseTarget '.copilot-tracking/squad/connections.json') -Raw | ConvertFrom-Json
        $reuseConnections.defaultBindings.connectors.'acme-bound' | Should -Be 'portable-ado'
    }
}

Describe 'Portable Squad import transaction' {
    It 'refuses a v2 source or target before portability can strip, downgrade or activate it' {
        $fixture = Join-Path $script:Root 'tests/fixtures/artifact-connection/registry-v2.json'
        $source = Initialize-TestSquadRepository -Name 'artifact-v2-source'
        $sourceConnections = Join-Path $source '.copilot-tracking/squad/connections.json'
        Copy-Item -LiteralPath $fixture -Destination $sourceConnections
        $sourceHash = (Get-FileHash $sourceConnections).Hash
        $exportPath = Join-Path $script:TempRoot 'artifact-v2-export-plan.json'
        $export = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $source, '-Scope', 'squad',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z', '-PlanPath', $exportPath
        )
        $export.ExitCode | Should -Not -Be 0
        $export.Output | Should -Match 'artifact-portable-disabled'
        (Get-FileHash $sourceConnections).Hash | Should -Be $sourceHash
        Test-Path -LiteralPath $exportPath | Should -BeFalse

        $v1source = Initialize-TestSquadRepository -Name 'artifact-v1-source'
        $valid = Build-TestPortableBundle -SourceRepo $v1source -Name 'artifact-v1-control'
        $target = Join-Path $script:TempRoot 'artifact-v2-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null
        $planPath = Join-Path $script:TempRoot 'artifact-v2-import-plan.json'
        $preview = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $valid.Bundle, '-PlanPath', $planPath
        )
        $preview.ExitCode | Should -Be 0 -Because $preview.Output
        $planReceipt = $preview.Output | ConvertFrom-Json
        $targetSquad = Join-Path $target '.copilot-tracking/squad'
        [IO.Directory]::CreateDirectory($targetSquad) | Out-Null
        $targetConnections = Join-Path $targetSquad 'connections.json'
        Copy-Item -LiteralPath $fixture -Destination $targetConnections
        $targetHash = (Get-FileHash $targetConnections).Hash
        $staleApply = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $planPath,
            '-ExpectedPlanSha256', $planReceipt.planSha256, '-Confirmed'
        )
        $staleApply.ExitCode | Should -Not -Be 0
        $staleApply.Output | Should -Match 'artifact-portable-disabled'
        (Get-FileHash $targetConnections).Hash | Should -Be $targetHash
        Test-Path -LiteralPath (Join-Path $targetSquad 'team.md') | Should -BeFalse
        $replan = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $valid.Bundle
        )
        $replan.ExitCode | Should -Not -Be 0
        $replan.Output | Should -Match 'artifact-portable-disabled'
    }

    It 'creates a fresh squad, validates its ledger, and makes exact repeat import a no-op' {
        $source = Initialize-TestSquadRepository -Name 'round-trip-source'
        $valid = Build-TestPortableBundle -SourceRepo $source -Name 'round-trip'
        $target = Join-Path $script:TempRoot 'round-trip-target'
        [IO.Directory]::CreateDirectory($target) | Out-Null
        $planPath = Join-Path $script:TempRoot 'round-trip-import-plan.json'
        $preview = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $valid.Bundle, '-PlanPath', $planPath
        )
        $preview.ExitCode | Should -Be 0
        $previewReceipt = $preview.Output | ConvertFrom-Json
        $previewReceipt.status | Should -Be 'preview'
        $applied = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $planPath,
            '-ExpectedPlanSha256', $previewReceipt.planSha256, '-Confirmed'
        )
        $applied.ExitCode | Should -Be 0
        ($applied.Output | ConvertFrom-Json).ledgerCheck | Should -Be 'PASS'
        Test-Path -LiteralPath (Join-Path $target '.copilot-tracking/squad/imports') -PathType Container |
            Should -BeTrue

        $repeatPath = Join-Path $script:TempRoot 'round-trip-repeat-plan.json'
        $repeat = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $valid.Bundle, '-PlanPath', $repeatPath
        )
        $repeat.ExitCode | Should -Be 0
        $repeatReceipt = $repeat.Output | ConvertFrom-Json
        $repeatReceipt.status | Should -Be 'no-op'
        $repeatApply = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $repeatPath,
            '-ExpectedPlanSha256', $repeatReceipt.planSha256, '-Confirmed'
        )
        $repeatApply.ExitCode | Should -Be 0
        ($repeatApply.Output | ConvertFrom-Json).status | Should -Be 'no-op'

        $supplied = Get-Content -LiteralPath $repeatPath -Raw | ConvertFrom-Json -AsHashtable -Depth 50
        $supplied.files = @()
        $supplied.manifest.inventory = @()
        $privateBundle = Join-Path $script:TempRoot 'round-trip-no-op-private.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $privateBundle
        Copy-ZipEntry -ArchivePath $privateBundle `
            -EntryPath '.copilot-tracking/squad/members/issue-12/learning-review.json' `
            -Bytes ([Text.Encoding]::UTF8.GetBytes('{"private":"not-for-import"}'))
        $supplied.bundlePath = $privateBundle
        $supplied.bundleSha256 = (Get-FileHash $privateBundle).Hash.ToLowerInvariant()
        $suppliedPath = Join-Path $script:TempRoot 'round-trip-no-op-supplied.json'
        [IO.File]::WriteAllText($suppliedPath, ($supplied | ConvertTo-Json -Depth 50 -Compress))
        $teamFile = Join-Path $target '.copilot-tracking/squad/team.md'
        $teamHash = (Get-FileHash $teamFile).Hash
        $privateApply = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $suppliedPath,
            '-ExpectedPlanSha256', (Get-FileHash $suppliedPath).Hash.ToLowerInvariant(), '-Confirmed'
        )
        $privateApply.ExitCode | Should -Not -Be 0
        $privateApply.Output | Should -Match 'Portable bundle contains private learning state'
        (Get-FileHash $teamFile).Hash | Should -BeExactly $teamHash
        Test-Path -LiteralPath (Join-Path $target '.copilot-tracking/squad/members/issue-12/learning-review.json') |
            Should -BeFalse

        $changedBundle = Join-Path $script:TempRoot 'round-trip-no-op-changed.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $changedBundle
        Copy-ZipEntry -ArchivePath $changedBundle -EntryPath 'public-marker.txt' `
            -Bytes ([Text.Encoding]::UTF8.GetBytes('unreviewed'))
        $supplied.bundlePath = $changedBundle
        $supplied.bundleSha256 = (Get-FileHash $valid.Bundle).Hash.ToLowerInvariant()
        [IO.File]::WriteAllText($suppliedPath, ($supplied | ConvertTo-Json -Depth 50 -Compress))
        $changedApply = Invoke-PortableCli -Name 'Import-SquadBundle.ps1' -Arguments @(
            '-RepoRoot', $target, '-PlanPath', $suppliedPath,
            '-ExpectedPlanSha256', (Get-FileHash $suppliedPath).Hash.ToLowerInvariant(), '-Confirmed'
        )
        $changedApply.ExitCode | Should -Not -Be 0
        $changedApply.Output | Should -Match 'Portable bundle changed after review'
        (Get-FileHash $teamFile).Hash | Should -BeExactly $teamHash

        $unsupported = Join-Path $script:TempRoot 'round-trip-unsupported-migration.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $unsupported
        $archive = [IO.Compression.ZipFile]::OpenRead($unsupported)
        try {
            $reader = $archive.GetEntry('squad-bundle.json').Open()
            try {
                $memory = [IO.MemoryStream]::new()
                try {
                    $reader.CopyTo($memory)
                    $manifest = [Text.Encoding]::UTF8.GetString($memory.ToArray()) | ConvertFrom-Json -AsHashtable -Depth 100
                }
                finally { $memory.Dispose() }
            }
            finally { $reader.Dispose() }
        }
        finally { $archive.Dispose() }
        $manifest.schemaVersions.squad = '9.9'
        $unsupportedDescriptor = [ordered]@{
            formatVersion = $manifest.formatVersion
            product = $manifest.product
            productVersion = $manifest.productVersion
            schemaVersions = $manifest.schemaVersions
            kind = $manifest.kind
            selectedMembers = $manifest.selectedMembers
            inventory = $manifest.inventory
            roster = $manifest.roster
            federation = $manifest.federation
            connectors = $manifest.connectors
            dependencies = $manifest.dependencies
            pathMappings = $manifest.pathMappings
            runtime = $manifest.runtime
            compatibility = $manifest.compatibility
            policies = $manifest.policies
            provenance = $manifest.provenance
        }
        Import-Module (Join-Path $script:Scripts 'SquadPortability.psm1') -Force
        $manifest.exportId = 'sha256:' + (Get-SquadPortableSha256 -Bytes (
                ConvertTo-SquadPortableJsonByteArray -Value $unsupportedDescriptor
            ))
        Copy-ZipEntry -ArchivePath $unsupported -EntryPath 'squad-bundle.json' -Bytes (
            [Text.Encoding]::UTF8.GetBytes(($manifest | ConvertTo-Json -Depth 100))
        )
        $receiptIdentity = [ordered]@{
            exportId = $manifest.exportId
            kind = $manifest.kind
            topology = 'standalone'
            targetRoot = '.copilot-tracking/squad'
            memberName = ''
        }
        $newPlanIdentity = 'sha256:' + (Get-SquadPortableSha256 -Bytes (
                ConvertTo-SquadPortableJsonByteArray -Value $receiptIdentity
            ))
        $oldToken = $valid.Receipt.exportId.Substring(7, 24)
        $newToken = $manifest.exportId.Substring(7, 24)
        $receipt = Get-Content -LiteralPath (Join-Path $target ".copilot-tracking/squad/imports/$oldToken.json") -Raw |
            ConvertFrom-Json -AsHashtable -Depth 50
        $receipt.planIdentity = $newPlanIdentity
        $receipt.exportId = $manifest.exportId
        $receipt.bundleSha256 = (Get-FileHash -LiteralPath $unsupported -Algorithm SHA256).Hash.ToLowerInvariant()
        $receipt | ConvertTo-Json -Depth 50 |
            Set-Content -LiteralPath (Join-Path $target ".copilot-tracking/squad/imports/$newToken.json") -Encoding utf8NoBOM
        $unsupportedPlanPath = Join-Path $script:TempRoot 'round-trip-unsupported-migration-plan.json'
        $unsupportedPreview = Invoke-PortableCli -Name 'Get-SquadImportPlan.ps1' -Arguments @(
            '-RepoRoot', $target, '-BundlePath', $unsupported, '-PlanPath', $unsupportedPlanPath
        )
        $unsupportedPreview.ExitCode | Should -Be 0 -Because $unsupportedPreview.Output
        $unsupportedReceipt = $unsupportedPreview.Output | ConvertFrom-Json
        $unsupportedReceipt.status | Should -Be 'blocked'
        @($unsupportedReceipt.conflicts | Where-Object kind -eq 'migration').Count | Should -Be 1
    }

    It 'inspects a bundle through Squad Doctor without squad state' {
        $source = Initialize-TestSquadRepository -Name 'doctor-source'
        $valid = Build-TestPortableBundle -SourceRepo $source -Name 'doctor'
        $result = Invoke-PortableCli -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $source, '-BundlePath', $valid.Bundle, '-Scope', 'project-planning'
        )
        $result.ExitCode | Should -Be 0
        $receipt = $result.Output | ConvertFrom-Json
        $receipt.status | Should -Be 'healthy'
        @($receipt.findings | Where-Object id -eq 'portable-bundle').Count | Should -Be 1
        $initPreview = Invoke-PortableCli -Name 'Get-SquadInitContext.ps1' -Arguments @(
            '-RepoRoot', $source, '-BundlePath', $valid.Bundle
        )
        $initPreview.ExitCode | Should -Be 0
        ($initPreview.Output | ConvertFrom-Json).status | Should -Be 'blocked'
    }

    It 'enforces shipped Squad/HVE anti-shadowing and inventory count limits' {
        $source = Initialize-TestSquadRepository -Name 'shadow-limit-source'
        $valid = Build-TestPortableBundle -SourceRepo $source -Name 'shadow-limit-base'
        $archive = [IO.Compression.ZipFile]::OpenRead($valid.Bundle)
        try {
            $reader = $archive.GetEntry('squad-bundle.json').Open()
            try {
                $memory = [IO.MemoryStream]::new()
                $reader.CopyTo($memory)
                $baseJson = [Text.Encoding]::UTF8.GetString($memory.ToArray())
            }
            finally { $reader.Dispose(); $memory.Dispose() }
        }
        finally { $archive.Dispose() }

        Import-Module (Join-Path $script:Scripts 'SquadPortability.psm1') -Force

        $badPortableRefs = @(
            [ordered]@{
                bindingId = 'ado--broken'; provider = 'azure-devops'; serverId = 'ado-mcp'
                requiredTargetKeys = @('organization', 'project'); allowedRoles = @('*')
                allowedOperations = @('read'); isolationMode = 'strict'
            },
            [ordered]@{
                bindingId = 'ado-broken-provider'; provider = 'unknown-provider'; serverId = 'ado-mcp'
                requiredTargetKeys = @('organization', 'project'); allowedRoles = @('*')
                allowedOperations = @('read'); isolationMode = 'strict'
            },
            [ordered]@{
                bindingId = 'ado-broken-server'; provider = 'azure-devops'; serverId = 'ado/mcp'
                requiredTargetKeys = @('organization', 'project'); allowedRoles = @('*')
                allowedOperations = @('read'); isolationMode = 'strict'
            },
            [ordered]@{
                bindingId = 'ado-broken-target'; provider = 'azure-devops'; serverId = 'ado-mcp'
                requiredTargetKeys = @('organization', 'unknownTarget'); allowedRoles = @('*')
                allowedOperations = @('read'); isolationMode = 'strict'
            },
            [ordered]@{
                bindingId = 'ado-broken-role'; provider = 'azure-devops'; serverId = 'ado-mcp'
                requiredTargetKeys = @('organization', 'project'); allowedRoles = @('broken--role')
                allowedOperations = @('read'); isolationMode = 'strict'
            },
            [ordered]@{
                bindingId = 'ado-broken-operation'; provider = 'azure-devops'; serverId = 'ado-mcp'
                requiredTargetKeys = @('organization', 'project'); allowedRoles = @('*')
                allowedOperations = @('deploy'); isolationMode = 'strict'
            }
        )
        foreach ($badRef in $badPortableRefs) {
            $badConnectionContract = $baseJson | ConvertFrom-Json -AsHashtable -Depth 100
            $badConnectionContract.roster[0]['connectionBindingRefs'] = @($badRef)
            { Assert-SquadPortableManifest -Manifest $badConnectionContract } |
                Should -Throw '*connectionBindingRef*'
        }

        $agentShadow = $baseJson | ConvertFrom-Json -AsHashtable -Depth 100
        $agentShadow.inventory = @(
            @{
                path = '.github/agents/squad/squad-researcher.agent.md'
                bytes = 12
                sha256 = ('a' * 64)
                classification = 'agent'
                destinationRole = 'squad-agent'
                inclusionReason = 'test'
            }
        )
        { Assert-SquadPortableManifest -Manifest $agentShadow } | Should -Throw '*protected Squad or HVE Core*'

        $roleShadow = $baseJson | ConvertFrom-Json -AsHashtable -Depth 100
        $roleShadow.roster[0].bindingRows = @(
            @{
                'Binding ID' = 'shadow-bind'
                'Connector ID' = 'shadow-conn'
                'Manifest' = 'connectors/shadow-conn.json'
                'Endpoint Kind' = 'agent'
                'Role Mode' = 'add'
                'Target Kind' = 'role'
                'Target' = 'role:deployer'
                'Member Name' = 'Shadow'
                'Added Role' = 'Squad Deployer'
                'Aligned Role' = 'researcher'
                'Default Execution' = 'connector'
            }
        )
        { Assert-SquadPortableManifest -Manifest $roleShadow } | Should -Throw '*cannot shadow*'

        $oversizeInv = $baseJson | ConvertFrom-Json -AsHashtable -Depth 100
        $oversizeInv.inventory = @(
            1..513 | ForEach-Object {
                @{
                    path = ("docs/item-{0:D3}.md" -f $_)
                    bytes = 4
                    sha256 = ('b' * 64)
                    classification = 'runbook'
                    destinationRole = 'connector-dependency'
                    inclusionReason = 'test'
                }
            }
        )
        { Assert-SquadPortableManifest -Manifest $oversizeInv } | Should -Throw '*exceeds 512*'

        $nested = Join-Path $script:TempRoot 'nested-agent-identity.zip'
        Copy-Item -LiteralPath $valid.Bundle -Destination $nested
        $nestedManifest = $baseJson | ConvertFrom-Json -AsHashtable -Depth 100
        $agentOne = [Text.Encoding]::UTF8.GetBytes("---`nname: Duplicate Custom`n---`n")
        $agentTwo = [Text.Encoding]::UTF8.GetBytes("---`nname: Duplicate Custom`n---`n")
        foreach ($agent in @(
                @{ path = '.github/agents/custom/one.agent.md'; bytes = $agentOne },
                @{ path = '.github/agents/custom/two.agent.md'; bytes = $agentTwo }
            )) {
            Copy-ZipEntry -ArchivePath $nested -EntryPath $agent.path -Bytes $agent.bytes
            $nestedManifest.inventory = @($nestedManifest.inventory) + @(
                @{
                    path = $agent.path
                    bytes = $agent.bytes.LongLength
                    sha256 = Get-SquadPortableSha256 -Bytes $agent.bytes
                    classification = 'agent'
                    destinationRole = 'squad-agent'
                    inclusionReason = 'test'
                }
            )
        }
        $descriptor = [ordered]@{
            formatVersion = $nestedManifest.formatVersion
            product = $nestedManifest.product
            productVersion = $nestedManifest.productVersion
            schemaVersions = $nestedManifest.schemaVersions
            kind = $nestedManifest.kind
            selectedMembers = $nestedManifest.selectedMembers
            inventory = $nestedManifest.inventory
            roster = $nestedManifest.roster
            federation = $nestedManifest.federation
            connectors = $nestedManifest.connectors
            dependencies = $nestedManifest.dependencies
            pathMappings = $nestedManifest.pathMappings
            runtime = $nestedManifest.runtime
            compatibility = $nestedManifest.compatibility
            policies = $nestedManifest.policies
            provenance = $nestedManifest.provenance
        }
        $nestedManifest.exportId = 'sha256:' + (Get-SquadPortableSha256 -Bytes (
                ConvertTo-SquadPortableJsonByteArray -Value $descriptor
            ))
        Copy-ZipEntry -ArchivePath $nested -EntryPath 'squad-bundle.json' -Bytes (
            [Text.Encoding]::UTF8.GetBytes(($nestedManifest | ConvertTo-Json -Depth 100))
        )
        $nestedResult = Invoke-PortableCli -Name 'Test-SquadPortableBundle.ps1' -Arguments @('-BundlePath', $nested)
        $nestedResult.ExitCode | Should -Be 1
        $nestedResult.Output | Should -Match 'duplicate agent identity'
    }

    It 'removes excluded connector bindings and additive connector rows during export and blocks pending #298 refs at dispatch' {
        $source = Initialize-TestSquadRepository -Name 'connector-filter-source'
        $built = Invoke-PortableCli -Name 'New-SquadConnector.ps1' -Arguments @(
            '-WorkspaceRoot', $source, '-ConnectorId', 'acme-add',
            '-EndpointKind', 'agent', '-Capabilities', 'research',
            '-Roles', 'external-specialist', '-Contact', 'acme@example.invalid'
        )
        $built.ExitCode | Should -Be 0
        $registered = Invoke-PortableCli -Name 'Register-SquadConnector.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-ManifestPath', 'connectors/acme-add.json', '-BindingId', 'acme-add',
            '-RoleMode', 'add', '-TargetRole', 'external-specialist', '-AlignedRole', 'researcher',
            '-DeliverableRoot', '.copilot-tracking/changes/', '-Route', 'external-specialist',
            '-MemberName', 'Acme Specialist', '-DefaultExecution', 'connector',
            '-RunId', 'connector-add-run', '-Confirmed'
        )
        $registered.ExitCode | Should -Be 0 -Because $registered.Output

        $excludedPlan = Invoke-PortableCli -Name 'Get-SquadExportPlan.ps1' -Arguments @(
            '-RepoRoot', $source, '-SquadRoot', '.copilot-tracking/squad',
            '-Scope', 'squad', '-ConnectorPolicy', 'exclude',
            '-ExportedAtUtc', '2026-11-30T12:00:00Z'
        )
        $excludedPlan.ExitCode | Should -Be 0 -Because $excludedPlan.Output
        $excludedManifest = ($excludedPlan.Output | ConvertFrom-Json).manifest
        @($excludedManifest.connectors).Count | Should -Be 0
        @($excludedManifest.roster[0].bindingRows).Count | Should -Be 0
        @($excludedManifest.roster[0].teamRows | Where-Object { $_.Role -eq 'external-specialist' }).Count | Should -Be 0

        $ownershipPath = Join-Path $source 'connectors/acme-add.ownership.json'
        $ownershipObj = Get-Content -LiteralPath $ownershipPath -Raw | ConvertFrom-Json -AsHashtable -Depth 50
        $ownershipObj['connectionBindingRefs'] = @('azure-openai-prod')
        $ownershipObj | ConvertTo-Json -Depth 50 | Set-Content -LiteralPath $ownershipPath -Encoding utf8NoBOM

        . (Join-Path $script:Scripts 'Resolve-SquadConnectorDispatch.ps1')
        $resolution = Resolve-SquadConnectorExecution -TeamPath (Join-Path $source '.copilot-tracking/squad/team.md') -Role 'external-specialist'
        $resolution.Status | Should -Be 'error'
        $resolution.Reason | Should -Be 'pending-connection-binding-298'

        Remove-Item -LiteralPath $ownershipPath -Force
        $cwdDecoy = Join-Path $script:TempRoot 'cwd-decoy'
        [IO.Directory]::CreateDirectory((Join-Path $cwdDecoy 'connectors')) | Out-Null
        $ownershipObj | ConvertTo-Json -Depth 50 |
            Set-Content -LiteralPath (Join-Path $cwdDecoy 'connectors/acme-add.ownership.json') -Encoding utf8NoBOM
        Push-Location $cwdDecoy
        try {
            $cwdResolution = Resolve-SquadConnectorExecution -TeamPath (Join-Path $source '.copilot-tracking/squad/team.md') -Role 'external-specialist'
        }
        finally { Pop-Location }
        $cwdResolution.Status | Should -Be 'ok'
    }

    It 'previews and applies allowlisted 1.0 connector schema migrations through Doctor and Import' {
        $source = Initialize-TestSquadRepository -Name 'migration-source'
        Set-Content -LiteralPath (Join-Path $source 'inventory.json') -Value '["hve-core:prd-builder"]' -Encoding utf8NoBOM
        $built = Invoke-PortableCli -Name 'New-SquadConnector.ps1' -Arguments @(
            '-WorkspaceRoot', $source, '-ConnectorId', 'acme-v10',
            '-EndpointKind', 'agent', '-Capabilities', 'research',
            '-Roles', 'researcher', '-Contact', 'acme@example.invalid'
        )
        $built.ExitCode | Should -Be 0
        $connManifestPath = Join-Path $source 'connectors/acme-v10.json'
        $v10 = Get-Content -LiteralPath $connManifestPath -Raw | ConvertFrom-Json -AsHashtable -Depth 30
        $v10['schemaVersion'] = '1.0'
        $v10.Remove('endpointKind')
        $v10 | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $connManifestPath -Encoding utf8NoBOM

        $previewDoc = Invoke-PortableCli -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $source, '-InventoryPath', 'inventory.json', '-PreviewMigration', '-Scope', 'project-planning'
        )
        $previewDoc.ExitCode | Should -BeIn @(0, 2) -Because $previewDoc.Output
        $previewDocObj = $previewDoc.Output | ConvertFrom-Json
        @($previewDocObj.migrations | Where-Object migrationId -eq 'connector-manifest-1.0-to-1.1').Count | Should -Be 1

        $staleDir = Join-Path $source '.copilot-tracking/squad/.squad-import-stale'
        [IO.Directory]::CreateDirectory($staleDir) | Out-Null
        $staleDoc = Invoke-PortableCli -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $source, '-InventoryPath', 'inventory.json', '-Scope', 'project-planning'
        )
        ($staleDoc.Output | ConvertFrom-Json).findings.id | Should -Contain 'stale-transaction'
        Remove-Item -LiteralPath $staleDir -Recurse -Force

        $repairDoc = Invoke-PortableCli -Name 'Invoke-SquadDoctor.ps1' -Arguments @(
            '-RepoRoot', $source, '-InventoryPath', 'inventory.json', '-Repair', 'template-migration', '-Confirmed', '-Scope', 'project-planning'
        )
        $repairDoc.ExitCode | Should -Be 0 -Because $repairDoc.Output
        $repairDocObj = $repairDoc.Output | ConvertFrom-Json
        @($repairDocObj.repairs | Where-Object status -eq 'repaired').Count | Should -Be 1
        $repairedManifest = Get-Content -LiteralPath $connManifestPath -Raw | ConvertFrom-Json -AsHashtable -Depth 30
        $repairedManifest.schemaVersion | Should -Be '1.1'
        $repairedManifest.endpointKind | Should -Be 'agent'
        $repairedManifest.Keys | Should -Not -Contain 'connectionBindingRefs'
        $manifestValidation = Invoke-PortableCli -Name 'Test-SquadConnectorManifest.ps1' -Arguments @(
            '-ManifestPath', $connManifestPath
        )
        $manifestValidation.ExitCode | Should -Be 0 -Because $manifestValidation.Output
        ($manifestValidation.Output | ConvertFrom-Json).status | Should -Be 'ok'
        Remove-Item -LiteralPath "$connManifestPath.bak" -Force -ErrorAction SilentlyContinue
    }
}
