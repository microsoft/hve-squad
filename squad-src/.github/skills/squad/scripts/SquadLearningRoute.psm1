# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

# Shared entry, index and outbox paths for an attended learning decision and
# for the saved standing route. A saved route is the user's standing consent
# for that destination's routed action only: it never selects a different
# destination, never falls back to private or Global, and a Global batch still
# needs its own confirmation. Private and project saves reuse the same entry
# writer and index refresh as the one decide action; organization and Global
# destinations write a sanitized projection to the private outbox
# (<squadRoot>/learning-outbox/<organization|global>/<id>.json) until an
# explicit export, and nothing is ever pushed or proposed remotely here.
Import-Module (Join-Path $PSScriptRoot 'SquadLearningCandidates.psm1') -Force
. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1')

$script:Utf8 = [Text.UTF8Encoding]::new($false, $true)
$script:CandidatePattern = '^Verified (condition|verified-fix|accepted-correction) signal about (allowlist|test|privacy|access|rollback|contract|gate)$'
$script:RoutedContext = 'routed by a saved Squad learning route'
$script:ReviewedContext = 'reviewed in an attended Squad session'
# Unsent items per scope folder, and the exported history kept per scope.
$script:OutboxCapacity = 256
$script:OutboxScopes = @{ organization = 'tenant'; global = 'upstream' }
$script:OutboxPrefixes = @{ tenant = 'TL'; upstream = 'SL' }
# The closed outbox lifecycle. exported is the only terminal (submitted) status.
$script:OutboxStatuses = @{
    organization = @('queued', 'setup-required', 'exported')
    global = @('awaiting-batch-confirmation', 'exported')
}
$script:RouteReasonCodes = @('entry-candidate', 'entry-collision', 'entry-capacity', 'entry-path', 'entry-date',
    'entry-identity', 'entry-applicability', 'entry-scope', 'entry-unavailable', 'entry-invalid',
    'entry-confirmation', 'invalid-length', 'invalid-field', 'sanitize-control', 'sanitize-encoded',
    'sanitize-secret-pattern', 'sanitize-personal-identifier', 'sanitize-network-locator',
    'sanitize-private-path', 'sanitize-cloud-identifier', 'sanitize-org-identifier',
    'sanitize-directive-injection', 'outbox-invalid', 'outbox-capacity', 'outbox-collision',
    'route-busy', 'route-unavailable')

function Get-LearningRouteHash {
    param([string]$Text)
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes($Text))).ToLowerInvariant()
}

function Get-LearningRouteToday {
    [DateTimeOffset]::UtcNow.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
}

function Get-LearningRouteRootRelative {
    param([string]$Root)
    $normalized = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/').Replace('\', '/')
    $match = [regex]::Match($normalized, '(?i)/(?<root>\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?)$')
    if (-not $match.Success) { return $null }
    $match.Groups['root'].Value
}

function Get-LearningRouteRepo {
    param([string]$Root)
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $repo = [regex]::Match($full.Replace('\', '/'), '(?i)^(?<repo>.+?)/\.copilot-tracking/squad(?:/members/[a-z0-9][a-z0-9-]*)?$')
    if (-not $repo.Success) { return $null }
    $repo.Groups['repo'].Value
}

function Get-LearningPrivateSourceId {
    # The stable source ID of the private index, derived from the active root
    # and never from model input; an existing index keeps its own.
    param([string]$Root)
    $relative = Get-LearningRouteRootRelative $Root
    if (-not $relative) { return $null }
    (Get-LearningRouteHash "hve-squad-local-learnings|$($relative.ToLowerInvariant())").Substring(0, 32)
}

function Get-LearningRouteCandidate {
    # The verified staged candidate's signal, category, default role and text.
    param([string]$Root, [string]$Candidate)
    $state = Read-SquadLearningCandidateState -SquadRoot $Root
    if ($null -eq $state) { return $null }
    $item = @($state.candidates | Where-Object { $_.id -ceq $Candidate -and $_.status -ceq 'staged' })
    if ($item.Count -ne 1 -or $item[0].trigger -cnotmatch $script:CandidatePattern) { return $null }
    $signal = $Matches[1]; $category = $Matches[2]
    # Stop and condition -> coordinator, verified fix -> developer,
    # accepted correction -> its owner role.
    $role = switch ($signal) { condition { 'coordinator' } 'verified-fix' { 'developer' } default { [string]$item[0].ownerRole } }
    [ordered]@{ Signal = $signal; Category = $category; Role = $role
        Trigger = [string]$item[0].trigger; Rule = [string]$item[0].rule }
}

function Get-LearningDecisionEntry {
    # The exact entry a private or project answer or route writes. Every field
    # is derived from the verified staged candidate and the active root, so
    # the preview shown with the question and the write recheck match byte
    # for byte.
    param([string]$Root, [string]$Candidate, [string]$Decision, [switch]$Routed)
    $info = Get-LearningRouteCandidate $Root $Candidate
    $repo = Get-LearningRouteRepo $Root
    if (-not $info -or -not $repo) { return $null }
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $project = $Decision -ceq 'Save to this project'
    $today = Get-LearningRouteToday
    [ordered]@{
        CandidateId = $Candidate; SquadRoot = $full
        DestinationRoot = $(if ($project) { Join-Path $repo '.github/squad-learnings' } else { $full })
        Slug = "$($info.Category)-$($info.Signal)-$($Candidate.Substring(3, 8))"
        SourceContext = "Verified $($info.Signal) signal $(if ($Routed) { $script:RoutedContext } else { $script:ReviewedContext })"
        Profiles = @('*'); Packs = @('*'); Roles = @($info.Role)
        DateAdded = $today; LastVerified = $today
        Scope = $(if ($project) { 'project' } else { 'local' }); Action = $(if ($project) { 'project' } else { 'local' })
    }
}

function Get-LearningDecisionPreview {
    param([string]$Root, [string]$Candidate, [string]$Decision, [switch]$Routed)
    try {
        $entry = Get-LearningDecisionEntry $Root $Candidate $Decision -Routed:$Routed
        if (-not $entry) { return [ordered]@{ status = 'unavailable'; reasonCode = 'entry-candidate' } }
        $preview = & (Join-Path $PSScriptRoot 'New-SquadLearningEntry.ps1') @entry | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview') {
            return [ordered]@{ status = 'unavailable'
                reasonCode = $(if ($preview.reasonCode) { [string]$preview.reasonCode } else { 'entry-invalid' }) }
        }
        $project = $Decision -ceq 'Save to this project'
        # Fixed targets derived from the active root, shown beside the entry.
        $target = if ($project) {
            'project:' + (Get-LearningRouteHash 'hve-squad-project-learnings|.github/squad-learnings').Substring(0, 32)
        } else { "private:$(Get-LearningPrivateSourceId $Root)" }
        [ordered]@{
            status = 'preview'; choice = $Decision; id = $preview.id; target = $target
            destination = $(if ($project) { ".github/squad-learnings/$($preview.entryPath)" } else { "$(Get-LearningRouteRootRelative $Root)/$($preview.entryPath)" })
            audience = $(if ($project) { 'everyone working in this repository once the pull request merges' } else { 'only your briefs in this clone' })
            entryPath = $preview.entryPath; entryContent = $preview.entryContent
            previewDigest = $preview.digest; utf8Bytes = $preview.utf8Bytes; entry = $entry
        }
    } catch { [ordered]@{ status = 'unavailable'; reasonCode = 'entry-invalid' } }
}

function Get-LearningLocalIndexPreview {
    param([string]$Root)
    try {
        $sourceId = Get-LearningPrivateSourceId $Root
        if (-not $sourceId) { return [ordered]@{ status = 'unavailable'; reasonCode = 'index-path' } }
        $corpus = Join-Path ([IO.Path]::GetFullPath($Root)) 'learnings'
        $arguments = [ordered]@{
            CorpusRoot = $corpus; SourceId = $sourceId; SourceKind = 'workspace'; Scope = 'local'
            Generation = 1; GeneratedAt = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        }
        $indexPath = Join-Path $corpus 'index.json'
        if (Test-Path -LiteralPath $indexPath) {
            # The next generation keeps the existing index's reviewed source ID.
            # JsonNode keeps generatedAt as its exact text, not a parsed date.
            $old = [Text.Json.Nodes.JsonNode]::Parse([IO.File]::ReadAllText($indexPath))
            $sources = @($old['sources'] | Where-Object { $_['kind'].GetValue[string]() -ceq 'workspace' })
            if ($sources.Count -ne 1) { return [ordered]@{ status = 'unavailable'; reasonCode = 'index-source' } }
            $arguments.SourceId = $sources[0]['sourceId'].GetValue[string]()
            $arguments.Generation = [int]($old['generation'].GetValue[long]() + 1)
            $previous = $old['generatedAt'].GetValue[string]()
            if ($arguments.GeneratedAt -clt $previous) { $arguments.GeneratedAt = $previous }
        }
        $preview = & (Join-Path $PSScriptRoot 'New-SquadLearningIndex.ps1') @arguments | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview') {
            return [ordered]@{ status = 'unavailable'
                reasonCode = $(if ($preview.reasonCode) { [string]$preview.reasonCode } else { 'index-invalid' }) }
        }
        [ordered]@{
            status = 'preview'; arguments = $arguments; digest = $preview.digest
            utf8Bytes = $preview.utf8Bytes; generation = $preview.generation
            entries = $preview.entries; tombstones = $preview.tombstones
        }
    } catch { [ordered]@{ status = 'unavailable'; reasonCode = 'index-invalid' } }
}

function Update-LearningDecisionIndex {
    # A decided or routed entry needs no second index confirmation. A failed
    # refresh leaves the entry saved and reports the repair; it is never a
    # reason to retry the entry write. -LockHeld: the caller already holds
    # the per-root lock (a writer's routed step or a settings reroute).
    param([string]$Root, [bool]$Project, [switch]$LockHeld)
    try {
        if ($Project) {
            $result = & (Join-Path $PSScriptRoot 'Update-SquadProjectLearningIndex.ps1') -SquadRoot $Root -LockHeld:$LockHeld |
                ConvertFrom-Json
            if ($LASTEXITCODE -eq 0 -and $result.status -cin @('rebuilt', 'current', 'absent')) {
                return [ordered]@{ indexStatus = 'refreshed'; indexReasonCode = $null }
            }
            return [ordered]@{ indexStatus = 'repair-needed'
                indexReasonCode = $(if ($result.reasonCode -and $result.reasonCode -cne 'ok') { [string]$result.reasonCode } else { 'project-index-stale' }) }
        }
        $preview = Get-LearningLocalIndexPreview $Root
        if ($preview.status -cne 'preview') {
            return [ordered]@{ indexStatus = 'repair-needed'; indexReasonCode = [string]$preview.reasonCode }
        }
        $arguments = $preview.arguments
        $written = & (Join-Path $PSScriptRoot 'New-SquadLearningIndex.ps1') @arguments -Write -Confirmed `
            -ExpectedDigest $preview.digest -ExpectedBytes ([string]$preview.utf8Bytes) | ConvertFrom-Json
        if ($LASTEXITCODE -eq 0 -and $written.status -ceq 'written-local') {
            return [ordered]@{ indexStatus = 'refreshed'; indexReasonCode = $null }
        }
        [ordered]@{ indexStatus = 'repair-needed'
            indexReasonCode = $(if ($written.reasonCode) { [string]$written.reasonCode } else { 'index-invalid' }) }
    } catch { [ordered]@{ indexStatus = 'repair-needed'; indexReasonCode = 'index-invalid' } }
}

function Get-LearningActiveApplicability {
    # Organization and Global projections apply to the active profile and
    # packs, read the same way as the dispatch brief; anything unreadable or
    # non-canonical falls back to all ("*").
    param([string]$Root)
    $profiles = @('*'); $packs = @('*')
    try {
        $decisions = Join-Path $Root 'decisions.md'
        if (Test-Path -LiteralPath $decisions -PathType Leaf) {
            $rows = [regex]::Matches([IO.File]::ReadAllText($decisions), '(?m)^\* (?:Provenance|Profile):[ \t]*(?<value>[^\r\n]+)')
            if ($rows.Count) {
                $value = ($rows[-1].Groups['value'].Value.Trim() -split '\s+\+')[0].Trim('`').ToLowerInvariant()
                if ($value -cmatch '^[a-z][a-z0-9-]{0,63}$') { $profiles = @($value) }
            }
        }
        $team = Join-Path $Root 'team.md'
        if (Test-Path -LiteralPath $team -PathType Leaf) {
            $rows = [regex]::Matches([IO.File]::ReadAllText($team), '(?m)^Packs:[ \t]*(?<value>[^\r\n]+)')
            if ($rows.Count) {
                $active = @($rows[-1].Groups['value'].Value -split ',' | ForEach-Object { $_.Trim().Trim('`') } |
                        Where-Object { $_ -cmatch '^[a-z][a-z0-9-]{0,63}$' } | Select-Object -Unique)
                if ($active.Count -ge 1 -and $active.Count -le 16) { $packs = $active }
            }
        }
    } catch { Write-Verbose "Active applicability unavailable: $($_.Exception.GetType().Name)" }
    [ordered]@{ Profiles = @($profiles); Packs = @($packs) }
}

function Get-LearningOutboxId {
    param($Entry)
    "$($script:OutboxPrefixes[$Entry.scope])-$((Get-LearningRouteHash "squad-learning-v1`n$($Entry.scope)`n$($Entry.slug)").Substring(0, 32))"
}

function Test-LearningOutboxEntry {
    # Returns a closed reason code, or $null when the projection passes the
    # destination's sanitizer (tenant for organization, upstream for Global).
    param($Entry)
    if ($Entry.scope -cnotin @('tenant', 'upstream') -or
        $Entry.slug -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $Entry.slug.Length -gt 64) { return 'entry-identity' }
    $screen = Test-SquadLearningFields -Fields ([ordered]@{
            trigger = $Entry.trigger; rule = $Entry.rule; source_context = $Entry.source_context }) -Scope $Entry.scope
    if (-not $screen.safe) { return [string]$screen.reasonCode }
    if ($screen.fields.trigger -cne $Entry.trigger -or $screen.fields.rule -cne $Entry.rule -or
        $screen.fields.source_context -cne $Entry.source_context) { return 'entry-invalid' }
    foreach ($value in @($Entry.slug) + @($Entry.profiles) + @($Entry.packs) + @($Entry.roles)) {
        $violation = Get-SquadLearningViolation -Value $value -Scope $Entry.scope
        if ($violation) { return [string]$violation }
    }
    $null
}

function Get-LearningOutboxPreview {
    # The exact organization (tenant) or Global (upstream) projection a
    # routed or decided learning queues. The slug suffix is a hash of the
    # private candidate ID, so the projection never carries that ID.
    param([string]$Root, [string]$Candidate, [ValidateSet('organization', 'global')][string]$Scope,
        [string]$BindingId, [switch]$Routed)
    try {
        $info = Get-LearningRouteCandidate $Root $Candidate
        if (-not $info) { return [ordered]@{ status = 'unavailable'; reasonCode = 'entry-candidate' } }
        $applicability = Get-LearningActiveApplicability $Root
        $today = Get-LearningRouteToday
        $entry = [ordered]@{
            schemaVersion = '1.0'
            slug = "$($info.Category)-$($info.Signal)-$((Get-LearningRouteHash "hve-squad-outbox|$Candidate").Substring(0, 8))"
            scope = $script:OutboxScopes[$Scope]
            profiles = @($applicability.Profiles); packs = @($applicability.Packs); roles = @($info.Role)
            trigger = $info.Trigger; rule = $info.Rule
            source_context = "Verified $($info.Signal) signal $(if ($Routed) { $script:RoutedContext } else { $script:ReviewedContext })"
            date_added = $today; last_verified = $today; supersedes = @()
        }
        $reason = Test-LearningOutboxEntry $entry
        if ($reason) { return [ordered]@{ status = 'unavailable'; reasonCode = $reason } }
        $id = Get-LearningOutboxId $entry
        $status = if ($Scope -ceq 'global') { 'awaiting-batch-confirmation' } elseif ($BindingId) { 'queued' } else { 'setup-required' }
        [ordered]@{
            status = 'preview'; choice = $(if ($Scope -ceq 'global') { 'Propose publicly to Global' } else { 'Propose to organization' })
            id = $id; scope = $Scope; outboxStatus = $status
            destination = "$(Get-LearningRouteRootRelative $Root)/learning-outbox/$Scope/$id.json"
            audience = $(if ($Scope -ceq 'global') { 'everyone, after one batch confirmation, an exported pull request and maintainer moderation' }
                else { 'your organization, after an exported pull request and moderation' })
            entry = $entry
            previewDigest = 'sha256:' + (Get-LearningRouteHash (ConvertTo-Json -InputObject $entry -Compress -Depth 5))
        }
    } catch { [ordered]@{ status = 'unavailable'; reasonCode = 'entry-invalid' } }
}

function Get-LearningOutboxDirectory {
    # The active folder holds only unsent items; -Exported is its exported/
    # subfolder, kept apart so delivered items never use up active capacity.
    param([string]$Root, [string]$Scope, [switch]$Create, [switch]$Exported)
    $base = Join-Path $Root 'learning-outbox'
    $directory = Join-Path $base $Scope
    $paths = @($base, $directory)
    if ($Exported) { $directory = Join-Path $directory 'exported'; $paths += $directory }
    foreach ($path in $paths) {
        if (-not (Test-Path -LiteralPath $path)) {
            if (-not $Create) { return $null }
            [void][IO.Directory]::CreateDirectory($path)
        }
        $item = Get-Item -LiteralPath $path -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'outbox-invalid' }
    }
    $directory
}

function ConvertFrom-LearningOutboxElement {
    # JsonElement to ordered hashtables, arrays and exact strings: timestamps
    # and dates are never coerced into DateTime.
    param([Text.Json.JsonElement]$Element)
    switch ($Element.ValueKind) {
        ([Text.Json.JsonValueKind]::Object) {
            $value = [ordered]@{}
            $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($property in $Element.EnumerateObject()) {
                if (-not $seen.Add($property.Name)) { throw 'outbox-invalid' }
                $value[$property.Name] = ConvertFrom-LearningOutboxElement $property.Value
            }
            return $value
        }
        ([Text.Json.JsonValueKind]::Array) {
            $items = [Collections.Generic.List[object]]::new()
            foreach ($child in $Element.EnumerateArray()) { $items.Add((ConvertFrom-LearningOutboxElement $child)) }
            return , $items.ToArray()
        }
        ([Text.Json.JsonValueKind]::String) { return $Element.GetString() }
        ([Text.Json.JsonValueKind]::Null) { return $null }
        default { throw 'outbox-invalid' }
    }
}

function Test-LearningOutboxKeys {
    param($Value, [string[]]$Keys)
    $Value -is [Collections.IDictionary] -and @($Value.Keys).Count -eq $Keys.Count -and
        @($Value.Keys | Where-Object { $_ -cnotin $Keys }).Count -eq 0
}

function Read-LearningOutboxItem {
    param([string]$Path, [string]$Scope)
    $file = Get-Item -LiteralPath $Path -Force
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint -or $file.Length -lt 2 -or $file.Length -gt 8192) { throw 'outbox-invalid' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes[0] -eq 0xef) { throw 'outbox-invalid' }
    $document = [Text.Json.JsonDocument]::Parse($script:Utf8.GetString($bytes))
    try { $item = ConvertFrom-LearningOutboxElement $document.RootElement } finally { $document.Dispose() }
    $utc = '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$'
    if (-not (Test-LearningOutboxKeys $item @('schemaVersion', 'id', 'scope', 'status', 'connectionBindingId',
                'queuedAt', 'exportedAt', 'entry')) -or
        $item.schemaVersion -cne '1.0' -or $item.scope -cne $Scope -or
        $item.status -cnotin $script:OutboxStatuses[$Scope] -or
        "$($item.id).json" -cne $file.Name -or
        ($null -ne $item.connectionBindingId -and ($Scope -cne 'organization' -or
            $item.connectionBindingId -isnot [string] -or $item.connectionBindingId.Length -gt 64 -or
            $item.connectionBindingId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$')) -or
        $item.queuedAt -isnot [string] -or $item.queuedAt -cnotmatch $utc -or
        (($item.status -ceq 'exported') -ne ($item.exportedAt -is [string] -and $item.exportedAt -cmatch $utc)) -or
        ($item.status -cne 'exported' -and $null -ne $item.exportedAt)) { throw 'outbox-invalid' }
    $entry = $item.entry
    if (-not (Test-LearningOutboxKeys $entry @('schemaVersion', 'slug', 'scope', 'profiles', 'packs', 'roles',
                'trigger', 'rule', 'source_context', 'date_added', 'last_verified', 'supersedes')) -or
        $entry.schemaVersion -cne '1.0' -or $entry.scope -cne $script:OutboxScopes[$Scope] -or
        @($entry.supersedes).Count -ne 0 -or (Get-LearningOutboxId $entry) -cne $item.id -or
        (Test-LearningOutboxEntry $entry)) { throw 'outbox-invalid' }
    [pscustomobject]@{ Item = $item; Path = $Path; Bytes = $bytes }
}

function Get-SquadLearningOutbox {
    # Every unsent outbox item of this root, validated, in ID order per scope;
    # -IncludeExported also returns the bounded exported/ history.
    param([string]$Root, [string[]]$Scope = @('organization', 'global'), [switch]$IncludeExported)
    $records = [Collections.Generic.List[object]]::new()
    foreach ($name in $Scope) {
        foreach ($exported in @($false, $true)) {
            if ($exported -and -not $IncludeExported) { continue }
            $directory = Get-LearningOutboxDirectory -Root $Root -Scope $name -Exported:$exported
            if (-not $directory) { continue }
            $files = @([IO.Directory]::EnumerateFiles($directory, '*.json') | Sort-Object { [IO.Path]::GetFileName($_) } -CaseSensitive)
            if ($files.Count -gt $script:OutboxCapacity) { throw 'outbox-capacity' }
            foreach ($path in $files) {
                $record = Read-LearningOutboxItem -Path $path -Scope $name
                # Unsent items live only in the active folder, exported ones only in exported/.
                if (($record.Item.status -ceq 'exported') -ne $exported) { throw 'outbox-invalid' }
                $records.Add($record)
            }
        }
    }
    $records.ToArray()
}

function Test-LearningOutboxSpace {
    # Closed pre-check before an answer is consumed: a full active folder or
    # an existing item with the same ID is refused while the claim is live.
    param([string]$Root, [string]$Scope, [string]$Id)
    $directory = Get-LearningOutboxDirectory -Root $Root -Scope $Scope
    if (-not $directory) { return $null }
    if (@([IO.Directory]::EnumerateFiles($directory, '*.json')).Count -ge $script:OutboxCapacity) { return 'outbox-capacity' }
    if ((Test-Path -LiteralPath (Join-Path $directory "$Id.json")) -or
        (Test-Path -LiteralPath (Join-Path $directory "exported/$Id.json"))) { return 'outbox-collision' }
    $null
}

function Complete-LearningOutboxItem {
    # Records a delivered item in exported/ and removes it from the active
    # folder; the exported history keeps only the newest items.
    param([string]$Root, $Record)
    $item = $Record.Item
    $item.status = 'exported'
    $item.exportedAt = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $directory = Get-LearningOutboxDirectory -Root $Root -Scope $item.scope -Exported -Create
    Write-LearningOutboxItem -Path (Join-Path $directory "$($item.id).json") -Item $item -Replace
    Remove-Item -LiteralPath $Record.Path -Force
    $files = @([IO.Directory]::EnumerateFiles($directory, '*.json') | ForEach-Object { [IO.FileInfo]::new($_) } |
            Sort-Object -Property LastWriteTimeUtc, Name -Descending)
    foreach ($old in @($files | Select-Object -Skip $script:OutboxCapacity)) { $old.Delete() }
    $item
}

function Get-LearningOutboxBatchDigest {
    # Binds the exact bytes of every item in the batch shown to the user.
    param([object[]]$Records)
    if (@($Records).Count -eq 0) { return $null }
    $lines = @($Records | ForEach-Object {
            "$($_.Item.id)|$([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($_.Bytes)).ToLowerInvariant())" })
    'sha256:' + (Get-LearningRouteHash ($lines -join "`n"))
}

function Write-LearningOutboxItem {
    param([string]$Path, $Item, [switch]$Replace)
    $bytes = $script:Utf8.GetBytes((ConvertTo-Json -InputObject $Item -Compress -Depth 6))
    if ($bytes.Length -gt 8192) { throw 'outbox-capacity' }
    $temporary = Join-Path ([IO.Path]::GetDirectoryName($Path)) ('.outbox-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $bytes)
        [IO.File]::Move($temporary, $Path, [bool]$Replace)
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Add-LearningOutboxItem {
    # Queues one projection; never overwrites an existing item.
    param([string]$Root, [string]$Scope, $Entry, [string]$BindingId)
    $directory = Get-LearningOutboxDirectory -Root $Root -Scope $Scope -Create
    $id = Get-LearningOutboxId $Entry
    $reason = Test-LearningOutboxSpace -Root $Root -Scope $Scope -Id $id
    if ($reason) { throw $reason }
    $path = Join-Path $directory "$id.json"
    $item = [ordered]@{
        schemaVersion = '1.0'; id = $id; scope = $Scope
        status = $(if ($Scope -ceq 'global') { 'awaiting-batch-confirmation' } elseif ($BindingId) { 'queued' } else { 'setup-required' })
        connectionBindingId = $(if ($Scope -ceq 'organization' -and $BindingId) { $BindingId } else { $null })
        queuedAt = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
        exportedAt = $null; entry = $Entry
    }
    Write-LearningOutboxItem -Path $path -Item $item
    $item
}

function Open-LearningRouteLock {
    # The same per-root lock as the handoff, verdict and review writers.
    param([string]$Root)
    $key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes($Root.ToLowerInvariant()))).Substring(0, 16)
    $path = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-$key.lock"
    for ($attempt = 0; $attempt -lt 50; $attempt++) {
        try { return [IO.FileStream]::new($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
        catch [IO.IOException] { Start-Sleep -Milliseconds 100 }
    }
    throw 'route-busy'
}

function Get-LearningRouteSetting {
    # The saved standing route for this root (a federation member without its
    # own settings file inherits the federation root's), or $null. -AnyMode
    # also returns the destination pre-selected under ask-per-learning.
    param([string]$Root, [switch]$AnyMode)
    $path = Join-Path $PSScriptRoot 'SquadLearnings.psm1'
    $module = Import-Module $path -PassThru -ErrorAction Stop | Select-Object -First 1
    if ($null -eq $module) { $module = Import-Module $path -Force -PassThru -ErrorAction Stop }
    $settings = & $module { param($directory) Read-LearningSettings $directory -Inherit } $Root
    if ($settings -is [string] -or [string]$settings.status -cne 'configured-disabled' -or
        (-not $AnyMode -and [string]$settings.reviewMode -cne 'route') -or $null -eq $settings.route) { return $null }
    $settings.route
}

function Set-LearningCandidatePromoted {
    # A routed or decided candidate is no longer pending; dedupe keys stay.
    param([string]$Root, [string]$Candidate)
    try {
        $state = Read-SquadLearningCandidateState -SquadRoot $Root
        $item = @($state.candidates | Where-Object { $_.id -ceq $Candidate -and $_.status -ceq 'staged' })
        if ($item.Count -ne 1 -or $state.generation -ge [int]::MaxValue) { return }
        $item[0].status = 'promoted'
        $state.generation++
        $state.updatedAt = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
        Write-LearningState -SquadRoot $Root -State $state
    } catch { Write-Verbose "Candidate status unchanged: $($_.Exception.GetType().Name)" }
}

function Save-LearningRouteEntry {
    # Private and project saves through the same entry writer and index
    # refresh as the decide action.
    param([string]$Root, [string]$Candidate, [string]$Decision, [switch]$Routed, [switch]$LockHeld)
    $preview = Get-LearningDecisionPreview $Root $Candidate $Decision -Routed:$Routed
    if ($preview.status -cne 'preview') { throw [string]$preview.reasonCode }
    $entry = $preview.entry
    $saved = & (Join-Path $PSScriptRoot 'New-SquadLearningEntry.ps1') @entry -Write -Confirmed `
        -ExpectedDigest $preview.previewDigest -ExpectedBytes ([string]$preview.utf8Bytes) | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or -not $saved -or $saved.status -cne 'written-local') {
        throw $(if ($saved -and $saved.reasonCode) { [string]$saved.reasonCode } else { 'entry-invalid' })
    }
    $index = Update-LearningDecisionIndex $Root ($Decision -ceq 'Save to this project') -LockHeld:$LockHeld
    [ordered]@{ id = [string]$saved.id; destination = $preview.destination; audience = $preview.audience
        indexStatus = $index.indexStatus; indexReasonCode = $index.indexReasonCode }
}

function Get-LearningRouteReason {
    param($ErrorRecord)
    $code = [string]$ErrorRecord.Exception.Message
    if ($code -cin $script:RouteReasonCodes) { return $code }
    'route-unavailable'
}

function Invoke-SquadLearningRoute {
    <#
    .SYNOPSIS
        Runs the saved standing route for one newly staged candidate.
    .DESCRIPTION
        Called by the verdict, handoff and acceptance writers after a
        successful stage, under the per-root lock they already hold, for an
        attended origin (interactive, autopilot or autonomous). Returns the
        closed learningRoute receipt {status, scope, id, reasonCode}, or $null
        when no route applies (ask-per-learning, route off, no settings, an
        unattended origin, a Stop candidate or no candidate). A failure only
        reports status failed; it never touches the primary commit.
    #>
    param(
        [Parameter(Mandatory)][string]$SquadRoot,
        [string]$OriginMode = '',
        [object[]]$PendingCandidates = @()
    )
    if (@($PendingCandidates).Count -ne 1 -or $OriginMode -cnotin @('interactive', 'autopilot', 'autonomous')) { return $null }
    $route = $null
    try { $route = Get-LearningRouteSetting $SquadRoot } catch { return $null }
    if ($null -eq $route -or $route.scope -ceq 'off') { return $null }
    $result = [ordered]@{ status = 'failed'; scope = [string]$route.scope; id = $null; reasonCode = $null }
    try {
        $candidate = [string]$PendingCandidates[0].id
        if ($candidate -cnotmatch '^lc-[0-9a-f]{32}$') { throw 'entry-candidate' }
        if ($route.scope -cin @('private', 'project')) {
            $saved = Save-LearningRouteEntry -Root $SquadRoot -Candidate $candidate `
                -Decision $(if ($route.scope -ceq 'project') { 'Save to this project' } else { 'Keep private' }) -Routed -LockHeld
            $result.status = 'saved'; $result.id = $saved.id; $result.reasonCode = $saved.indexReasonCode
        } else {
            $binding = if ($route.Contains('connectionBindingId')) { [string]$route.connectionBindingId } else { '' }
            $preview = Get-LearningOutboxPreview -Root $SquadRoot -Candidate $candidate -Scope $route.scope -BindingId $binding -Routed
            if ($preview.status -cne 'preview') { throw [string]$preview.reasonCode }
            $item = Add-LearningOutboxItem -Root $SquadRoot -Scope $route.scope -Entry $preview.entry -BindingId $binding
            $result.status = $item.status; $result.id = $item.id
            # Organization without a binding stays queued for setup; never a fallback.
            if ($item.status -ceq 'setup-required') { $result.reasonCode = 'binding-unconfigured' }
        }
        Set-LearningCandidatePromoted $SquadRoot $candidate
    } catch {
        $result.status = 'failed'; $result.id = $null
        $result.reasonCode = Get-LearningRouteReason $_
    }
    $result
}

function Remove-SquadLearningRouted {
    <#
    .SYNOPSIS
        Undoes one learning routed or decided in this session.
    .DESCRIPTION
        An unsent outbox item (any status but exported) is removed. A private
        or project entry is removed only when it was written today (UTC) by a
        route or a decide action, then its index is refreshed. Saved entries
        from earlier sessions, hand-written entries and exported items never
        move.
    #>
    param([Parameter(Mandatory)][string]$Root, [string]$Id)
    if ($Id -cnotmatch '^(?<prefix>TL|SL|LL|PL)-[0-9a-f]{32}$') {
        return [ordered]@{ status = 'denied'; reasonCode = 'undo-invalid' }
    }
    $prefix = $Matches['prefix']
    $lock = Open-LearningRouteLock $Root
    try {
        if ($prefix -cin @('TL', 'SL')) {
            $scope = if ($prefix -ceq 'TL') { 'organization' } else { 'global' }
            $record = @(Get-SquadLearningOutbox -Root $Root -Scope $scope -IncludeExported | Where-Object { $_.Item.id -ceq $Id })
            if ($record.Count -ne 1) { return [ordered]@{ status = 'denied'; reasonCode = 'undo-unavailable' } }
            if ($record[0].Item.status -ceq 'exported') { return [ordered]@{ status = 'denied'; reasonCode = 'already-exported' } }
            Remove-Item -LiteralPath $record[0].Path -Force
            return [ordered]@{ status = 'undone'; id = $Id; scope = $scope; indexStatus = $null; indexReasonCode = $null }
        }
        $project = $prefix -ceq 'PL'
        $repo = Get-LearningRouteRepo $Root
        if (-not $repo) { return [ordered]@{ status = 'denied'; reasonCode = 'undo-unavailable' } }
        $entries = if ($project) { Join-Path $repo '.github/squad-learnings/entries' } else { Join-Path $Root 'learnings/entries' }
        if (-not (Test-Path -LiteralPath $entries -PathType Container)) {
            return [ordered]@{ status = 'denied'; reasonCode = 'undo-unavailable' }
        }
        $module = Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force -PassThru
        $null = & $module { param($path) Assert-LearningUnlinked $path } $entries
        $today = Get-LearningRouteToday
        $context = "^Verified (condition|verified-fix|accepted-correction) signal ($([regex]::Escape($script:RoutedContext))|$([regex]::Escape($script:ReviewedContext)))$"
        $match = $null
        foreach ($path in [IO.Directory]::EnumerateFiles($entries, '*.md')) {
            if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            try { $entry = & $module { param($content) Read-LearningEntry -Bytes $content } ([IO.File]::ReadAllBytes($path)) }
            catch { continue }
            if ($entry['id'] -ceq $Id) { $match = @{ Path = $path; Entry = $entry }; break }
        }
        if (-not $match) { return [ordered]@{ status = 'denied'; reasonCode = 'undo-unavailable' } }
        if ($match.Entry['date_added'] -cne $today -or $match.Entry['source_context'] -cnotmatch $context) {
            return [ordered]@{ status = 'denied'; reasonCode = 'undo-not-session' }
        }
        Remove-Item -LiteralPath $match.Path -Force
        $index = Update-LearningDecisionIndex $Root $project -LockHeld
        [ordered]@{ status = 'undone'; id = $Id; scope = $(if ($project) { 'project' } else { 'private' })
            indexStatus = $index.indexStatus; indexReasonCode = $index.indexReasonCode }
    } finally { $lock.Dispose() }
}

function Save-LearningOutboxEntryLocally {
    # Rerouting an unsent projection to private or project writes it through
    # the entry writer's payload path with that scope's applicability.
    param([string]$Root, $Item, [ValidateSet('private', 'project')][string]$Target)
    $repo = Get-LearningRouteRepo $Root
    if (-not $repo) { throw 'entry-path' }
    $today = Get-LearningRouteToday
    $payload = [ordered]@{
        schemaVersion = '1.0'; slug = $Item.entry.slug; scope = $(if ($Target -ceq 'project') { 'project' } else { 'local' })
        profiles = @('*'); packs = @('*'); roles = @($Item.entry.roles)
        trigger = $Item.entry.trigger; rule = $Item.entry.rule; source_context = $Item.entry.source_context
        date_added = $today; last_verified = $today; supersedes = @()
    }
    $directory = Get-LearningOutboxDirectory -Root $Root -Scope $Item.scope -Create
    $temporary = Join-Path ([IO.Path]::GetDirectoryName($directory)) ('.payload-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $script:Utf8.GetBytes((ConvertTo-Json -InputObject $payload -Compress -Depth 5)))
        $arguments = @{
            PayloadPath = $temporary; Action = $payload.scope
            DestinationRoot = $(if ($Target -ceq 'project') { Join-Path $repo '.github/squad-learnings' } else { $Root })
        }
        $script = Join-Path $PSScriptRoot 'New-SquadLearningEntry.ps1'
        $preview = & $script @arguments | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $preview.status -cne 'preview') { throw 'entry-invalid' }
        $written = & $script @arguments -Write -Confirmed -ExpectedDigest $preview.digest `
            -ExpectedBytes ([string]$preview.utf8Bytes) | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $written.status -cne 'written-local') { throw 'entry-invalid' }
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Move-SquadLearningOutbox {
    <#
    .SYNOPSIS
        Applies a changed route to this root's unsent outbox items.
    .DESCRIPTION
        The caller (Set-SquadLearningStorage.ps1) holds the per-root lock. An
        organization route with a binding binds every setup-required
        organization item (bound). With -Reroute, every unsent item of another
        scope moves to the new route (moved); off drops them (dropped); an
        item the new destination's sanitizer refuses stays where it is
        (kept). Exported items and saved entries never move.
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)]$Route, [switch]$Reroute)
    $counts = [ordered]@{ moved = 0; kept = 0; dropped = 0; bound = 0 }
    $target = [string]$Route.scope
    $binding = if ($Route.Contains('connectionBindingId')) { [string]$Route.connectionBindingId } else { '' }
    $refresh = @{}
    foreach ($record in @(Get-SquadLearningOutbox -Root $Root)) {
        $item = $record.Item
        if ($item.status -ceq 'exported') { continue }
        if ($target -ceq 'organization' -and $item.scope -ceq 'organization' -and $binding -and
            $item.status -ceq 'setup-required') {
            $item.status = 'queued'; $item.connectionBindingId = $binding
            Write-LearningOutboxItem -Path $record.Path -Item $item -Replace
            $counts['bound'] += 1
            continue
        }
        if (-not $Reroute -or $target -ceq $item.scope) { continue }
        if ($target -ceq 'off') {
            Remove-Item -LiteralPath $record.Path -Force
            $counts['dropped'] += 1
            continue
        }
        try {
            if ($target -cin @('private', 'project')) {
                Save-LearningOutboxEntryLocally -Root $Root -Item $item -Target $target
                $refresh[$target] = $true
            } else {
                $entry = [ordered]@{}
                foreach ($key in $item.entry.Keys) { $entry[$key] = $item.entry[$key] }
                $entry.scope = $script:OutboxScopes[$target]
                if (Test-LearningOutboxEntry $entry) { $counts['kept'] += 1; continue }
                $null = Add-LearningOutboxItem -Root $Root -Scope $target -Entry $entry -BindingId $binding
            }
            Remove-Item -LiteralPath $record.Path -Force
            $counts['moved'] += 1
        } catch { $counts['kept'] += 1 }
    }
    foreach ($scope in $refresh.Keys) { $null = Update-LearningDecisionIndex $Root ($scope -ceq 'project') -LockHeld }
    $counts
}

Export-ModuleMember -Function Get-LearningDecisionEntry, Get-LearningDecisionPreview, Update-LearningDecisionIndex,
    Get-LearningOutboxPreview, Add-LearningOutboxItem, Get-SquadLearningOutbox, Get-LearningOutboxBatchDigest,
    Test-LearningOutboxSpace, Complete-LearningOutboxItem,
    Write-LearningOutboxItem, Open-LearningRouteLock, Save-LearningRouteEntry, Set-LearningCandidatePromoted,
    Invoke-SquadLearningRoute, Remove-SquadLearningRouted, Move-SquadLearningOutbox, Get-LearningRouteRootRelative,
    Get-LearningRouteSetting
