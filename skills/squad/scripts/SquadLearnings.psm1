# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
 Team learnings. Facts are noted silently during a run, reviewed once at the end
 of the run, saved as small Markdown lessons where the user chooses, and read back
 within a size budget. User guide: references/learnings.md.
#>
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Test-SquadLearningSanitization.ps1')
Import-Module (Join-Path $PSScriptRoot 'SquadLearningStores.psm1')

$script:Utf8 = [Text.UTF8Encoding]::new($false)
$script:SkillRoot = Split-Path -Parent $PSScriptRoot
$script:SyncHours = 12
$script:RetryMinutes = 15
$script:FactKinds = @('blocker', 'condition', 'fix', 'correction', 'decision')
$script:IssueUrl = 'https://github.com/microsoft/hve-squad/issues/new?template=propose-shared-learning.md'
$script:StopWords = [Collections.Generic.HashSet[string]]::new([string[]]@(
        'the', 'and', 'for', 'with', 'that', 'this', 'from', 'into', 'before', 'after', 'when', 'then', 'must', 'should',
        'are', 'was', 'were', 'not', 'any', 'all', 'use', 'add', 'new', 'over', 'per', 'its', 'their', 'them', 'you',
        'your', 'our', 'can', 'will', 'has', 'have', 'been', 'being', 'each', 'only', 'also', 'more', 'than', 'just'),
    [StringComparer]::Ordinal)

function Get-SquadLearningContext {
    <# Resolves the repository, squad and shared (federation) roots for learnings. #>
    param([string]$SquadRoot = '.copilot-tracking/squad', [string]$RepoRoot)
    $current = (Get-Location).ProviderPath
    $repo = if ($RepoRoot) { [IO.Path]::GetFullPath($RepoRoot, $current) } else { '' }
    $squad = [IO.Path]::GetFullPath($SquadRoot, $(if ($repo) { $repo } else { $current })).TrimEnd('\', '/')
    if (-not $repo) {
        $normalized = $squad.Replace('\', '/')
        $index = $normalized.IndexOf('/.copilot-tracking/', [StringComparison]::OrdinalIgnoreCase)
        $repo = if ($index -gt 0) { [IO.Path]::GetFullPath($normalized.Substring(0, $index)) } else { $current }
        # Run from the scripts folder, project and squad settings would silently land inside the install.
        $plugin = Split-Path -Parent (Split-Path -Parent $script:SkillRoot)
        $install = if (Test-Path -LiteralPath (Join-Path $plugin 'plugin.json')) { $plugin } else { $script:SkillRoot }
        $separator = [IO.Path]::DirectorySeparatorChar
        if (($repo.TrimEnd('\', '/') + $separator).StartsWith($install.TrimEnd('\', '/') + $separator, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Run this from your project folder (or pass -RepoRoot). '$repo' is inside the HVE Squad install."
        }
    }
    $homeRoot = $squad
    $parent = Split-Path -Parent $squad
    if ((Split-Path -Leaf $parent) -eq 'members' -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $parent) 'federation.md'))) {
        $homeRoot = Split-Path -Parent $parent
    }
    [pscustomobject]@{ RepoRoot = $repo; SquadRoot = $squad; HomeRoot = $homeRoot; LearningRoot = Join-Path $homeRoot 'learnings' }
}

function Test-SquadSetUp {
    <# Squad Init requires an empty squad folder, so nothing may be written there before it. #>
    param([Parameter(Mandatory)]$Context)
    foreach ($path in @((Join-Path $Context.HomeRoot 'team.md'), (Join-Path $Context.HomeRoot 'federation.md'), (Join-Path $Context.SquadRoot 'team.md'))) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $true }
    }
    $false
}

function Initialize-SquadLearningFolder {
    <# Private learning files are ignored by Git, whatever the repository's .gitignore says. #>
    param([Parameter(Mandatory)][string]$Path)
    $null = [IO.Directory]::CreateDirectory($Path)
    $ignore = Join-Path $Path '.gitignore'
    if (-not (Test-Path -LiteralPath $ignore)) { [IO.File]::WriteAllText($ignore, "*`n", $script:Utf8) }
}

function Get-SquadTextFingerprint {
    param([string[]]$Text)
    $normalized = (($Text -join ' ') -replace '[^\p{L}\p{Nd}]+', ' ').Trim().ToLowerInvariant()
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes($normalized))).ToLowerInvariant().Substring(0, 16)
}

function ConvertTo-SquadSingleLine {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    (([string]$Text) -replace '<<<|>>>', ' ' -replace '\s+', ' ').Trim()
}

function ConvertTo-SquadList {
    param([AllowNull()]$Value)
    $trimmed = ([string]$Value).Trim() -replace '^\[|\]$', ''
    @($trimmed -split ',' | ForEach-Object { $_.Trim().Trim('"', "'").Trim() } | Where-Object { $_ })
}

function ConvertFrom-SquadScalar {
    param([AllowEmptyString()][string]$Value)
    $text = $Value.Trim()
    if ($text.Length -ge 2 -and $text.StartsWith('"')) {
        try { return [string](ConvertFrom-Json -InputObject $text) } catch { return $text.Trim('"') }
    }
    if ($text.Length -ge 2 -and $text.StartsWith("'") -and $text.EndsWith("'")) { return $text.Substring(1, $text.Length - 2).Replace("''", "'") }
    $text
}

function ConvertFrom-SquadLessonMarkdown {
    <# Returns a lesson, or nothing when the file has no title or Do section. #>
    param([AllowEmptyString()][string]$Text, [string]$Id, [string]$Source)
    $match = [regex]::Match(([string]$Text).TrimStart([char]0xFEFF), '\A---[ \t]*\r?\n(?<head>.*?)\r?\n---[ \t]*\r?\n(?<body>.*)\z', 'Singleline')
    if (-not $match.Success) { return }
    $meta = @{}
    foreach ($line in $match.Groups['head'].Value -split '\r?\n') {
        if ($line -cmatch '^([A-Za-z_]+)\s*:\s*(.*)$') { $meta[$Matches[1]] = $Matches[2] }
    }
    $sections = @{}
    foreach ($section in [regex]::Matches($match.Groups['body'].Value, '(?ms)^\*\*(?<name>When|Do|Why):\*\*[ \t]*(?<text>.*?)(?=^\*\*(?:When|Do|Why):\*\*|\z)')) {
        $sections[$section.Groups['name'].Value] = ConvertTo-SquadSingleLine $section.Groups['text'].Value
    }
    $title = ConvertTo-SquadSingleLine (ConvertFrom-SquadScalar ([string]$meta['title']))
    if (-not $title -or -not $sections['Do']) { return }
    $roles = @(ConvertTo-SquadList $meta['roles'])
    $profiles = @(ConvertTo-SquadList $meta['profiles'])
    $packs = @(ConvertTo-SquadList $meta['packs'])
    [pscustomobject]@{
        Id = $Id; Title = $title; When = [string]$sections['When']; Do = [string]$sections['Do']; Why = [string]$sections['Why']
        Roles = $(if ($roles.Count) { $roles } else { @('*') }); Tags = @(ConvertTo-SquadList $meta['tags'])
        Profiles = $(if ($profiles.Count) { $profiles } else { @('*') })
        Packs = $(if ($packs.Count) { $packs } else { @('*') })
        Added = ([string]$meta['added']).Trim().Trim('"'); Source = $Source; Path = ''
    }
}

function ConvertFrom-SquadLegacyTable {
    <# The shipped and organization table format (SL-/TL- rows). Coordinator advice, as before. #>
    param([AllowEmptyString()][string]$Text, [string]$Source)
    foreach ($line in ([string]$Text) -split '\r?\n') {
        if ($line -cnotmatch '^\|\s*(?:SL|TL)-[0-9]{3,}\s*\|') { continue }
        $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { ConvertTo-SquadSingleLine $_ })
        if ($cells.Count -ne 6) { continue }
        $profiles = if ($cells[3] -cmatch '^([A-Z][a-z]+) profile$') { @($Matches[1].ToLowerInvariant()) } else { @('*') }
        [pscustomobject]@{
            Id = $cells[0]; Title = $cells[1]; When = $cells[1]; Do = $cells[2]; Why = $cells[4]
            Roles = @('coordinator'); Tags = @(); Profiles = $profiles; Packs = @('*'); Added = $cells[5]; Source = $Source; Path = ''
        }
    }
}

function ConvertTo-SquadYamlList {
    param([string[]]$Items)
    '[' + (@($Items | ForEach-Object { if ($_ -cmatch '^[a-z0-9-]+$') { $_ } else { ConvertTo-Json -InputObject $_ -Compress } }) -join ', ') + ']'
}

function ConvertTo-SquadLessonMarkdown {
    param([Parameter(Mandatory)][Collections.IDictionary]$Lesson, [Parameter(Mandatory)][string]$Scope)
    $lines = [Collections.Generic.List[string]]::new()
    $lines.AddRange([string[]]@(
            '---',
            "title: $(ConvertTo-Json -InputObject ([string]$Lesson['title']) -Compress)",
            "scope: $Scope",
            "roles: $(ConvertTo-SquadYamlList @($Lesson['roles']))",
            "tags: $(ConvertTo-SquadYamlList @($Lesson['tags']))",
            "source: $(ConvertTo-Json -InputObject ([string]$Lesson['origin']) -Compress)",
            "added: $($Lesson['added'])",
            '---', '',
            "**When:** $($Lesson['when'])", '',
            "**Do:** $($Lesson['do'])"))
    if ($Lesson['why']) { $lines.AddRange([string[]]@('', "**Why:** $($Lesson['why'])")) }
    ($lines -join "`n") + "`n"
}

function Read-SquadLessonDirectory {
    param([string]$Directory, [string]$Source, [switch]$Trusted)
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $Directory -Filter '*.md' -File | Sort-Object Name | Select-Object -First 500)) {
        if ($file.Length -gt 16384) { continue }
        # The name becomes the lesson id, so it must not be able to leave the data block.
        if ($file.BaseName -match '[\x00-\x1f\x7f<>]') { continue }
        $lesson = ConvertFrom-SquadLessonMarkdown -Text ([IO.File]::ReadAllText($file.FullName)) -Id $file.BaseName -Source $Source
        if ($null -eq $lesson) { continue }
        if (-not $Trusted -and -not (Test-SquadLearningText -Text "$($lesson.Title) $($lesson.When) $($lesson.Do) $($lesson.Why)" -MaxBytes 16384).safe) { continue }
        $lesson.Path = $file.FullName
        $lesson
    }
}

function Get-SquadOrganizationSkillDirectories {
    <# An organization learnings pack installed by plugin, APM or in the workspace. #>
    param([Parameter(Mandatory)][string]$RepoRoot)
    $candidates = [Collections.Generic.List[string]]::new()
    foreach ($base in @('.agents/skills', '.github/skills', 'squad-src/.github/skills')) { $candidates.Add((Join-Path $RepoRoot "$base/squad-learnings-tenant")) }
    $copilotHome = Split-Path -Parent (Get-SquadLearningHome)
    $candidates.Add((Join-Path $copilotHome 'skills/squad-learnings-tenant'))
    $pluginRoots = [Collections.Generic.List[string]]::new()
    if ($env:SQUAD_ACTIVE_PLUGIN_ROOTS) {
        try { foreach ($root in @(ConvertFrom-Json -InputObject $env:SQUAD_ACTIVE_PLUGIN_ROOTS)) { $pluginRoots.Add([string]$root) } } catch { Write-Verbose 'Ignored invalid SQUAD_ACTIVE_PLUGIN_ROOTS.' }
    }
    $installed = Join-Path $copilotHome 'installed-plugins'
    if (Test-Path -LiteralPath $installed -PathType Container) {
        foreach ($marketplace in @(Get-ChildItem -LiteralPath $installed -Directory)) {
            foreach ($plugin in @(Get-ChildItem -LiteralPath $marketplace.FullName -Directory)) { $pluginRoots.Add($plugin.FullName) }
        }
    }
    foreach ($root in $pluginRoots) {
        foreach ($sub in @('skills', 'squad-src/.github/skills')) { $candidates.Add((Join-Path $root "$sub/squad-learnings-tenant")) }
    }
    @($candidates | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
}

function Get-SquadStoreDirectory {
    <# A folder store is read in place; remote stores are read from a refreshed local copy. #>
    param($Context, $Store, [switch]$Refresh, [Collections.Generic.List[string]]$Notes)
    $cache = Get-SquadStoreCachePath -Store $Store
    $failed = "$cache.failed"
    $recentlyFailed = (Test-Path -LiteralPath $failed) -and ([DateTime]::UtcNow - (Get-Item -LiteralPath $failed).LastWriteTimeUtc).TotalMinutes -lt $script:RetryMinutes
    if ($Store.Type -eq 'folder') {
        $directory = Resolve-SquadStorePath -Path ([string]$Store.Definition['path']) -RepoRoot $Context.RepoRoot
        # An unreachable share is not probed again for a while, so it cannot slow every turn.
        if ($Refresh -or -not $recentlyFailed) {
            if (Test-SquadFolderReachable -Path $directory) {
                if (Test-Path -LiteralPath $failed) { Remove-Item -LiteralPath $failed -Force }
                return $directory
            }
            $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $failed))
            [IO.File]::WriteAllText($failed, 'folder not found', $script:Utf8)
        }
        $Notes.Add("$($Store.Id): folder not found or unreachable ($directory)")
        return
    }
    $stamp = Join-Path $cache '.synced'
    $fresh = (Test-Path -LiteralPath $stamp) -and ([DateTime]::UtcNow - (Get-Item -LiteralPath $stamp).LastWriteTimeUtc).TotalHours -lt $script:SyncHours
    if ($Refresh -or (-not $fresh -and -not $recentlyFailed)) {
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $cache))
        try {
            $null = Sync-SquadLearningStore -Store $Store -CachePath $cache
            $recentlyFailed = $false
            if (Test-Path -LiteralPath $failed) { Remove-Item -LiteralPath $failed -Force }
        }
        catch {
            [IO.File]::WriteAllText($failed, $_.Exception.Message, $script:Utf8)
            $recentlyFailed = $true
        }
    }
    if ($recentlyFailed) {
        $Notes.Add("$($Store.Id): unavailable ($(Get-Content -LiteralPath $failed -Raw))$(if (Test-Path -LiteralPath $cache) { '; using the last copy' })")
    }
    $cache
}

function Get-SquadLessons {
    <# Every readable lesson, most specific source first, without duplicates. #>
    param([Parameter(Mandatory)]$Context, [switch]$Refresh)
    $lessons = [Collections.Generic.List[object]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    foreach ($lesson in Read-SquadLessonDirectory -Directory (Join-Path $Context.RepoRoot '.github/squad-learnings') -Source 'project') { $lessons.Add($lesson) }
    foreach ($directory in @((Join-Path $Context.LearningRoot 'private'), (Join-Path $Context.SquadRoot 'learnings/private')) | Select-Object -Unique) {
        foreach ($lesson in Read-SquadLessonDirectory -Directory $directory -Source 'private') { $lessons.Add($lesson) }
    }
    $config = Get-SquadLearningStores -RepoRoot $Context.RepoRoot -HomeRoot $Context.HomeRoot -SquadRoot $Context.SquadRoot
    # Never echo file content here: a rejected definition could carry instructions.
    if ($config.Problems.Count) { $notes.Add("$($config.Problems.Count) store definition(s) ignored; see Set-SquadLearningStore.ps1 -Action list") }
    foreach ($store in $config.Stores) {
        if ('read' -cnotin $store.Use -or $store.Type -eq 'foundry-iq') { continue }
        if (-not $store.Trusted) {
            $notes.Add("$($store.Id): not trusted on this machine yet (Set-SquadLearningStore.ps1 -Action trust -Id $($store.Id))")
            continue
        }
        try {
            $directory = Get-SquadStoreDirectory -Context $Context -Store $store -Refresh:$Refresh -Notes $notes
            if (-not $directory) { continue }
            foreach ($lesson in Read-SquadLessonDirectory -Directory $directory -Source $store.Id) { $lessons.Add($lesson) }
        }
        catch { $notes.Add("$($store.Id): unreadable ($($_.Exception.Message))") }
    }
    foreach ($skill in Get-SquadOrganizationSkillDirectories -RepoRoot $Context.RepoRoot) {
        foreach ($lesson in Read-SquadLessonDirectory -Directory (Join-Path $skill 'learnings/entries') -Source 'organization') { $lessons.Add($lesson) }
        $table = Join-Path $skill 'tenant-learnings.md'
        if (Test-Path -LiteralPath $table -PathType Leaf) {
            foreach ($lesson in ConvertFrom-SquadLegacyTable -Text ([IO.File]::ReadAllText($table)) -Source 'organization') {
                if ((Test-SquadLearningText -Text "$($lesson.Id) $($lesson.When) $($lesson.Do) $($lesson.Why)" -MaxBytes 16384).safe) { $lessons.Add($lesson) }
            }
        }
    }
    $shipped = Join-Path $script:SkillRoot 'learnings'
    foreach ($lesson in Read-SquadLessonDirectory -Directory (Join-Path $shipped 'entries') -Source 'builtin' -Trusted) { $lessons.Add($lesson) }
    if (Test-Path -LiteralPath (Join-Path $shipped 'shared-learnings.md')) {
        foreach ($lesson in ConvertFrom-SquadLegacyTable -Text ([IO.File]::ReadAllText((Join-Path $shipped 'shared-learnings.md'))) -Source 'builtin') { $lessons.Add($lesson) }
    }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $unique = @(foreach ($lesson in $lessons) { if ($seen.Add((Get-SquadTextFingerprint @($lesson.When, $lesson.Do)))) { $lesson } })
    [pscustomobject]@{ Lessons = $unique; Notes = $notes.ToArray(); Stores = $config.Stores }
}

function Get-SquadWords {
    param([AllowEmptyString()][string]$Text)
    @([regex]::Matches(([string]$Text).ToLowerInvariant(), '[\p{L}\p{Nd}]{3,}') | ForEach-Object Value |
            Where-Object { -not $script:StopWords.Contains($_) } | Select-Object -Unique)
}

function Select-SquadLessons {
    <# Filters by specialist role, profile and (when given) active packs, then ranks by overlap with the task. #>
    param([object[]]$Lessons = @(), [string]$Role, [string]$Task, [string]$ProfileName, [AllowNull()][string[]]$Packs)
    $filterPacks = $PSBoundParameters.ContainsKey('Packs')
    $taskWords = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($word in Get-SquadWords ([string]$Task)) { $null = $taskWords.Add($word) }
    $weights = @{ project = 5; private = 4; organization = 3; builtin = 1 }
    $scored = foreach ($lesson in $Lessons) {
        if ($Role -and $Role -ne 'coordinator' -and '*' -cnotin $lesson.Roles -and $Role -cnotin $lesson.Roles) { continue }
        if ($ProfileName -and '*' -cnotin $lesson.Profiles -and $ProfileName -cnotin $lesson.Profiles) { continue }
        if ($filterPacks -and '*' -cnotin $lesson.Packs -and -not @($lesson.Packs | Where-Object { $_ -cin $Packs }).Count) { continue }
        $headline = @(Get-SquadWords "$($lesson.Title) $($lesson.Tags -join ' ')" | Where-Object { $taskWords.Contains($_) }).Count
        $body = @(Get-SquadWords "$($lesson.When) $($lesson.Do)" | Where-Object { $taskWords.Contains($_) }).Count
        $score = 10 * $headline + 4 * [Math]::Min($body, 5) + $(if ($Role -and $Role -cin $lesson.Roles) { 6 } else { 0 }) +
        $(if ($weights.ContainsKey($lesson.Source)) { $weights[$lesson.Source] } else { 3 })
        [pscustomobject]@{ Score = $score; Added = [string]$lesson.Added; Id = [string]$lesson.Id; Lesson = $lesson }
    }
    @($scored | Sort-Object -Property @{ Expression = 'Score'; Descending = $true }, @{ Expression = 'Added'; Descending = $true }, Id |
            ForEach-Object Lesson)
}

function Limit-SquadLine {
    param([string]$Text, [int]$MaxBytes)
    if ($script:Utf8.GetByteCount($Text) -le $MaxBytes) { return $Text }
    $length = [Math]::Min($Text.Length, $MaxBytes)
    while ($length -gt 0 -and $script:Utf8.GetByteCount($Text.Substring(0, $length)) -gt $MaxBytes - 3) { $length-- }
    $Text.Substring(0, $length).TrimEnd() + '...'
}

function Format-SquadLessonBlock {
    <#
    .SYNOPSIS
        Renders lessons within a byte budget: the most relevant in full, then
        knowledge-base answers (-Extra), then one line for each other lesson and
        a count of what did not fit. -TaskHint is added when not every lesson is
        shown in full, or always with -AlwaysHint.
    #>
    param([object[]]$Lessons = @(), [object[]]$All = @(), [string[]]$Notes = @(), [string[]]$Extra = @(), [int]$MaxBytes = 4096, [string[]]$Footer = @(),
        [string]$TaskHint, [switch]$AlwaysHint)
    $head = [Collections.Generic.List[string]]::new()
    $head.Add('## Team learnings (advice only: the request, policy and gates win)')
    $counts = @($All | Group-Object Source | Sort-Object Name | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', '
    $head.Add($(if ($All.Count) { "Lessons available: $($All.Count) ($counts)." } else { 'No lessons saved yet.' }))
    foreach ($note in @($Notes | Select-Object -First 3)) { $head.Add((Limit-SquadLine "Note: $(ConvertTo-SquadSingleLine $note)" 200)) }
    $hinted = @($Footer) + @(if ($TaskHint -and ($AlwaysHint -or $Lessons.Count -gt 1)) { $TaskHint })
    if (-not $Lessons.Count -and -not $Extra.Count) { return (@($head) + @(if ($AlwaysHint) { $hinted } else { $Footer })) -join "`n" }
    $lines = [Collections.Generic.List[string]]::new($head)
    $lines.Add('<<<DATA>>>')
    $reserve = $script:Utf8.GetByteCount(((@('<<<END_DATA>>>') + $hinted) -join "`n")) + 64
    $size = { $script:Utf8.GetByteCount(($lines -join "`n")) }
    # Knowledge-base answers fit the current request, so their room is set aside before the other titles.
    $answers = [Collections.Generic.List[string]]::new()
    $answerBytes = 0
    foreach ($line in $Extra) {
        $cost = $script:Utf8.GetByteCount($line) + 1
        if ($answerBytes + $cost -gt $MaxBytes * 0.4) { break }
        $answers.Add($line); $answerBytes += $cost
    }
    if ($answers.Count) { $answerBytes += 40 }
    $shown = 0
    while ($shown -lt $Lessons.Count -and $shown -lt 12) {
        $lesson = $Lessons[$shown]
        $title = $lesson.Title.TrimEnd('.')
        $situation = $lesson.When.TrimEnd('.', ';')
        $when = if ($situation -and $situation -cne $title) { " When: $situation." } else { '' }
        $line = Limit-SquadLine "- [$($lesson.Source)] $title.$when Do: $($lesson.Do.TrimEnd('.')). ($($lesson.Id))" 420
        $next = (& $size) + $script:Utf8.GetByteCount($line) + 1 + $reserve
        if (($shown -and $next -gt $MaxBytes * 0.7) -or $next + $answerBytes -gt $MaxBytes) { break }
        $lines.Add($line); $shown++
    }
    if ($answers.Count) {
        $lines.Add('From connected knowledge bases:')
        $lines.AddRange($answers)
    }
    if ($shown -lt $Lessons.Count) {
        $lines.Add('Also relevant (open one by id):')
        $listed = 0
        foreach ($lesson in $Lessons[$shown..($Lessons.Count - 1)]) {
            $line = Limit-SquadLine "- $($lesson.Id): $($lesson.Title) [$($lesson.Source)]" 160
            if ((& $size) + $script:Utf8.GetByteCount($line) + 1 + $reserve -gt $MaxBytes) { break }
            $lines.Add($line); $listed++
        }
        $hidden = $Lessons.Count - $shown - $listed
        if ($hidden -gt 0) { $lines.Add("- plus $hidden more (search to find them)") }
    }
    $lines.Add('<<<END_DATA>>>')
    foreach ($line in @(if ($AlwaysHint -or $shown -lt $Lessons.Count) { $hinted } else { $Footer })) { $lines.Add($line) }
    $lines -join "`n"
}

function Get-SquadKnowledgeSnippets {
    param($Stores = @(), [string]$Task, [Collections.Generic.List[string]]$Notes)
    if (-not $Task) { return }
    foreach ($store in @($Stores | Where-Object { $_.Type -eq 'foundry-iq' -and $_.Trusted -and 'read' -cin $_.Use })) {
        try {
            foreach ($snippet in Search-SquadFoundryStore -Store $store -Query $Task) {
                if ((Test-SquadLearningText -Text $snippet -MaxBytes 16384).safe) { Limit-SquadLine "- [$($store.Id)] $(ConvertTo-SquadSingleLine $snippet)" 420 }
            }
        }
        catch { $Notes.Add("$($store.Id): unavailable ($($_.Exception.Message))") }
    }
}

function Get-SquadTeamPacks {
    <# The active packs recorded on team.md's "Packs:" line. #>
    param([Parameter(Mandatory)][string]$SquadRoot)
    $path = Join-Path $SquadRoot 'team.md'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $rows = [regex]::Matches([IO.File]::ReadAllText($path), '(?m)^Packs:[ \t]*(?<value>[^\r\n]+)')
    if ($rows.Count) { $rows[-1].Groups['value'].Value -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ } }
}

function Get-SquadLearningBlock {
    <# The lessons for one reader (coordinator or a specialist role) within a budget. #>
    param([Parameter(Mandatory)]$Context, [string]$Role, [string]$Task, [string]$ProfileName, [int]$MaxBytes = 4096, [switch]$Refresh, [string[]]$Footer = @(),
        [string]$TaskHint)
    $data = Get-SquadLessons -Context $Context -Refresh:$Refresh
    $packs = @(Get-SquadTeamPacks -SquadRoot $Context.SquadRoot)
    $ranked = @(Select-SquadLessons -Lessons $data.Lessons -Role $Role -Task $Task -ProfileName $ProfileName -Packs $packs)
    $notes = [Collections.Generic.List[string]]::new([string[]]$data.Notes)
    $extra = @(Get-SquadKnowledgeSnippets -Stores $data.Stores -Task $Task -Notes $notes)
    # Without a task, knowledge bases are not asked and lessons are not ranked for the request.
    $hint = if ($Task) { '' } else { $TaskHint }
    $knowledge = @($data.Stores | Where-Object { $_.Type -eq 'foundry-iq' -and $_.Trusted -and 'read' -cin $_.Use }).Count -gt 0
    [pscustomobject]@{
        block = Format-SquadLessonBlock -Lessons $ranked -All $data.Lessons -Notes $notes.ToArray() -Extra $extra -MaxBytes $MaxBytes -Footer $Footer `
            -TaskHint $hint -AlwaysHint:($knowledge -and [bool]$hint)
        relevant = $ranked.Count; available = $data.Lessons.Count
    }
}

function Read-SquadFactFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if (-not $line.Trim()) { continue }
        try { $item = ConvertFrom-Json -InputObject $line -AsHashtable } catch { continue }
        if ($item -isnot [Collections.IDictionary] -or -not $item.Contains('id') -or -not $item.Contains('fingerprint')) { continue }
        [pscustomobject]@{
            id = [string]$item['id']; kind = [string]$item['kind']; role = [string]$item['role']
            text = [string]$item['text']; source = [string]$item['source']; fingerprint = [string]$item['fingerprint']
        }
    }
}

function Write-SquadFactFile {
    param([string]$Path, [object[]]$Facts = @())
    $content = @($Facts | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress }) -join "`n"
    if ($content) { $content += "`n" }
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, $content, $script:Utf8)
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Get-SquadLearningChoices {
    param([Parameter(Mandatory)]$Context)
    $choices = @{ lastDestination = ''; byKind = @{}; seen = @{} }
    $path = Join-Path $Context.LearningRoot 'choices.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $choices }
    try { $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable } catch { return $choices }
    foreach ($key in @('lastDestination', 'byKind', 'seen')) {
        if ($data -is [Collections.IDictionary] -and $data.Contains($key) -and $null -ne $data[$key]) { $choices[$key] = $data[$key] }
    }
    $choices
}

function Add-SquadLearningFact {
    <#
    .SYNOPSIS
        Notes one fact worth learning, in its own words, for the end-of-run review.
        Unsafe text is dropped; a fact already saved or skipped is not noted again.
    #>
    param(
        [Parameter(Mandatory)][string]$SquadRoot,
        [Parameter(Mandatory)][ValidateSet('blocker', 'condition', 'fix', 'correction', 'decision')][string]$Kind,
        [string]$Role = '', [Parameter(Mandatory)][AllowEmptyString()][string]$Text, [string]$Source = ''
    )
    $line = ConvertTo-SquadSingleLine $Text
    if ($line.Length -gt 600) { $line = $line.Substring(0, 600) + '...' }
    if (-not (Test-SquadLearningText -Text $line -MaxBytes 4096).safe) {
        # Stderr, so a writer's JSON receipt on stdout stays clean.
        [Console]::Error.WriteLine('WARN learnings: a note was not kept; it looks like a secret or an instruction.')
        return
    }
    $context = Get-SquadLearningContext -SquadRoot $SquadRoot
    $fingerprint = Get-SquadTextFingerprint @($line)
    if ((Get-SquadLearningChoices -Context $context)['seen'].Contains($fingerprint)) { return }
    $folder = Join-Path $context.SquadRoot 'learnings'
    Initialize-SquadLearningFolder $folder
    $inbox = Join-Path $folder 'inbox.jsonl'
    $existing = @(Read-SquadFactFile $inbox)
    if (@($existing | Where-Object fingerprint -EQ $fingerprint).Count) { return }
    $fact = [pscustomobject][ordered]@{
        id = "f-$($fingerprint.Substring(0, 10))"; kind = $Kind; role = $Role; text = $line; source = $Source; fingerprint = $fingerprint
    }
    Write-SquadFactFile -Path $inbox -Facts @(@($existing) + $fact | Select-Object -Last 200)
    $fact
}

function Get-SquadLearningFacts {
    <# Facts not yet reviewed; a federation root also collects every member's facts. #>
    param([Parameter(Mandatory)]$Context)
    $roots = [Collections.Generic.List[string]]::new()
    $roots.Add($Context.HomeRoot)
    $members = Join-Path $Context.HomeRoot 'members'
    if ((Test-Path -LiteralPath (Join-Path $Context.HomeRoot 'federation.md')) -and (Test-Path -LiteralPath $members)) {
        foreach ($member in @(Get-ChildItem -LiteralPath $members -Directory)) { $roots.Add($member.FullName) }
    }
    if ($Context.SquadRoot -notin $roots) { $roots.Add($Context.SquadRoot) }
    $seen = (Get-SquadLearningChoices -Context $Context)['seen']
    $known = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($root in $roots) {
        $inbox = Join-Path $root 'learnings/inbox.jsonl'
        foreach ($fact in Read-SquadFactFile $inbox) {
            if ($seen.Contains($fact.fingerprint) -or -not $known.Add($fact.fingerprint)) { continue }
            $fact | Add-Member -NotePropertyName inbox -NotePropertyValue $inbox -PassThru
        }
    }
}

function Test-SquadUnattended {
    if ($env:SQUAD_WATCH_RUN_ID -or $env:COPILOT_CLOUD_AGENT) { return $true }
    foreach ($name in @('CI', 'GITHUB_ACTIONS', 'TF_BUILD', 'GITLAB_CI')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value -and $value -notin @('0', 'false')) { return $true }
    }
    $false
}

function Get-SquadLearningDestinations {
    param([Parameter(Mandatory)]$Context)
    $destinations = [Collections.Generic.List[object]]::new()
    $destinations.Add([ordered]@{ id = 'private'; label = 'Keep private (only you, this clone)' })
    $destinations.Add([ordered]@{ id = 'project'; label = 'This project (.github/squad-learnings, shared through your pull request)' })
    foreach ($store in (Get-SquadLearningStores -RepoRoot $Context.RepoRoot -HomeRoot $Context.HomeRoot -SquadRoot $Context.SquadRoot).Stores) {
        if ($store.Trusted -and 'write' -cin $store.Use) {
            $destinations.Add([ordered]@{ id = $store.Id; label = "$($store.Label) ($($store.Type): $(Get-SquadStoreLocation $store))" })
        }
    }
    $destinations.Add([ordered]@{ id = 'hve-squad'; label = 'Propose to HVE Squad (public; only prepares a file, nothing is sent)' })
    $destinations.Add([ordered]@{ id = 'skip'; label = 'Skip (never ask about this again)' })
    $destinations.ToArray()
}

function Get-SquadLearningReview {
    <# The end-of-run review: noted facts, choices with a suggestion, and what to do next. #>
    param([Parameter(Mandatory)]$Context)
    $facts = @(Get-SquadLearningFacts -Context $Context)
    if (Test-SquadUnattended) {
        return [ordered]@{ status = 'unattended'; pending = $facts.Count; instructions = 'Unattended run: ask nothing and save nothing. The facts wait for an attended run.' }
    }
    $choices = Get-SquadLearningChoices -Context $Context
    $destinations = @(Get-SquadLearningDestinations -Context $Context)
    $valid = @($destinations | ForEach-Object { $_['id'] })
    $lessons = if ($facts.Count) { @((Get-SquadLessons -Context $Context).Lessons) } else { @() }
    $items = @(foreach ($fact in $facts) {
            $words = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($word in Get-SquadWords $fact.text) { $null = $words.Add($word) }
            $related = @($lessons | Where-Object { @(Get-SquadWords "$($_.Title) $($_.Do)" | Where-Object { $words.Contains($_) }).Count -ge 3 } |
                    Select-Object -First 2 | ForEach-Object { "$($_.Id): $($_.Title)" })
            $suggested = if ($choices['byKind'].Contains($fact.kind)) { [string]$choices['byKind'][$fact.kind] } else { [string]$choices['lastDestination'] }
            if ($suggested -cnotin $valid) { $suggested = 'private' }
            [ordered]@{ fact = $fact.id; kind = $fact.kind; role = $fact.role; text = $fact.text; source = $fact.source; suggested = $suggested; similarLessons = $related }
        })
    $instructions = @(
        $(if ($items.Count) { 'Write one clear lesson per fact (merge facts about the same thing): title, when (the situation), do (the action), why (quote the fact). Use only what the facts and this run show.' }
            else { 'No facts were noted. Ask only if this run produced a user correction or a durable decision; otherwise finish.' })
        'You may add a lesson from this conversation (source "conversation") only for a user correction or a durable decision.'
        'Ask the user ONE question listing every lesson with its suggested destination preselected (an ask_user form if available). They may edit the text, choose a destination for each lesson, or skip.'
        'Then write {"lessons":[{"facts":["f-..."],"title":"","when":"","do":"","why":"","roles":["developer"],"tags":[],"destination":"project","source":""}],"skip":["f-..."]} to a temporary file and run Save-SquadLearnings.ps1 -SquadRoot <root> -InputPath <file> -Confirmed. Report what was saved and where.'
    )
    [ordered]@{
        status = $(if ($items.Count) { 'pending' } else { 'none' }); pending = $items.Count
        destinations = $destinations; facts = $items; instructions = $instructions
    }
}

function Get-SquadLessonSlug {
    param([string]$Title)
    $slug = ($Title.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if ($slug.Length -gt 48) { $slug = $slug.Substring(0, 48).TrimEnd('-') }
    if (-not $slug) { $slug = 'lesson' }
    $slug
}

function ConvertTo-SquadLessonRequest {
    <# Validates one reviewed lesson and returns the fields to store. #>
    param([Parameter(Mandatory)]$Item, [hashtable]$FactById)
    if ($Item -isnot [Collections.IDictionary]) { throw 'Each lesson must be an object.' }
    $get = { param($key) if ($Item.Contains($key)) { $Item[$key] } }
    $lesson = [ordered]@{}
    foreach ($field in @(@{ n = 'title'; min = 3; max = 120 }, @{ n = 'when'; min = 3; max = 300 }, @{ n = 'do'; min = 3; max = 600 }, @{ n = 'why'; min = 0; max = 600 })) {
        $value = ConvertTo-SquadSingleLine ([string](& $get $field.n))
        if ($value.Length -lt $field.min -or $value.Length -gt $field.max) { throw "$($field.n) must be $($field.min)-$($field.max) characters." }
        $lesson[$field.n] = $value
    }
    $roles = @(& $get 'roles' | ForEach-Object { [string]$_ } | Where-Object { $_ })
    if (@($roles | Where-Object { $_ -cne '*' -and $_ -cnotmatch '^[a-z][a-z0-9-]{0,63}$' }).Count) { throw 'roles must be role ids such as developer, or *.' }
    $lesson['roles'] = $(if ($roles.Count) { $roles } else { @('*') })
    $tags = @(& $get 'tags' | ForEach-Object { ([string]$_).ToLowerInvariant() } | Where-Object { $_ -cmatch '^[a-z0-9][a-z0-9-]{0,31}$' } | Select-Object -First 8)
    $lesson['tags'] = $tags
    $facts = @(& $get 'facts' | ForEach-Object { [string]$_ } | Where-Object { $_ })
    $unknown = @($facts | Where-Object { -not $FactById.ContainsKey($_) })
    if ($unknown.Count) { throw "Unknown fact id: $($unknown -join ', ')." }
    if (-not $facts.Count -and [string](& $get 'source') -cne 'conversation') { throw 'Name the noted facts, or set source to "conversation".' }
    $lesson['facts'] = $facts
    $origins = @($facts | ForEach-Object { $fact = $FactById[$_]; "$($fact.kind)$(if ($fact.role) { " ($($fact.role))" }): $($fact.source)".TrimEnd(': ') })
    $lesson['origin'] = if ($origins.Count) { $origins -join '; ' } else { 'conversation with the user' }
    $lesson['added'] = [DateTime]::UtcNow.ToString('yyyy-MM-dd')
    $lesson
}

function Save-SquadLessonFile {
    param([string]$Directory, [string]$Name, [string]$Content)
    $null = [IO.Directory]::CreateDirectory($Directory)
    $path = Join-Path $Directory $Name
    if (Test-Path -LiteralPath $path) {
        $existing = ConvertFrom-SquadLessonMarkdown -Text ([IO.File]::ReadAllText($path)) -Id 'existing' -Source 'existing'
        $new = ConvertFrom-SquadLessonMarkdown -Text $Content -Id 'new' -Source 'new'
        if ($existing -and (Get-SquadTextFingerprint @($existing.When, $existing.Do)) -eq (Get-SquadTextFingerprint @($new.When, $new.Do))) { return $path }
        throw "A different lesson already uses the file name $Name."
    }
    [IO.File]::WriteAllText($path, $Content, $script:Utf8)
    $path
}

function Save-SquadLearnings {
    <#
    .SYNOPSIS
        Applies the user's answers from the end-of-run review.
    #>
    param([Parameter(Mandatory)]$Context, [Parameter(Mandatory)][Collections.IDictionary]$Request, [switch]$Confirmed)
    if (Test-SquadUnattended) { throw 'Unattended runs never save or share lessons.' }
    if (-not $Confirmed) { throw 'Ask the user first, then rerun with -Confirmed.' }
    if (-not (Test-SquadSetUp -Context $Context)) { throw 'This squad is not set up yet. Run Squad Init first.' }
    $factById = @{}
    foreach ($fact in Get-SquadLearningFacts -Context $Context) { $factById[$fact.id] = $fact }
    $choices = Get-SquadLearningChoices -Context $Context
    $stores = @{}
    foreach ($store in (Get-SquadLearningStores -RepoRoot $Context.RepoRoot -HomeRoot $Context.HomeRoot -SquadRoot $Context.SquadRoot).Stores) {
        if ($store.Trusted -and 'write' -cin $store.Use) { $stores[$store.Id] = $store }
    }
    $saved = [Collections.Generic.List[object]]::new()
    $failed = [Collections.Generic.List[object]]::new()
    $reviewed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    Initialize-SquadLearningFolder $Context.LearningRoot
    $lessons = @(if ($Request.Contains('lessons')) { $Request['lessons'] })
    foreach ($item in $lessons) {
        $title = if ($item -is [Collections.IDictionary] -and $item.Contains('title')) { [string]$item['title'] } else { '' }
        try {
            $destination = [string]$(if ($item -is [Collections.IDictionary] -and $item.Contains('destination')) { $item['destination'] })
            if ($destination -ceq 'skip') {
                foreach ($id in @($item['facts'])) { if ($factById.ContainsKey([string]$id)) { $null = $reviewed.Add([string]$id); $choices['seen'][$factById[[string]$id].fingerprint] = 'skipped' } }
                continue
            }
            if ($destination -cnotin @('private', 'project', 'hve-squad') -and -not $stores.ContainsKey($destination)) { throw "Unknown or read-only destination '$destination'." }
            $lesson = ConvertTo-SquadLessonRequest -Item $item -FactById $factById
            $tier = switch -CaseSensitive ($destination) { 'private' { 'private' } 'project' { 'project' } 'hve-squad' { 'public' } default { 'shared' } }
            $check = Test-SquadLearningText -Text "$($lesson.title) $($lesson.when) $($lesson.do) $($lesson.why)" -Tier $tier -MaxBytes 8192
            if (-not $check.safe) { throw "Not safe for this destination ($($check.reason)). Reword it, or choose a more private destination." }
            # The source line is generated (it can quote a Council topic): keep only the kind when it is not safe to share.
            if ($tier -eq 'public' -or -not (Test-SquadLearningText -Text $lesson.origin -Tier $tier -MaxBytes 8192).safe) {
                $kindsOnly = @($lesson.facts | ForEach-Object { $factById[$_].kind } | Select-Object -Unique) -join ', '
                $lesson.origin = if ($kindsOnly) { $kindsOnly } else { 'conversation' }
            }
            $id = "$(Get-SquadLessonSlug $lesson.title)-$((Get-SquadTextFingerprint @($lesson.when, $lesson.do)).Substring(0, 6))"
            $scope = switch -CaseSensitive ($destination) { 'private' { 'private' } 'project' { 'project' } 'hve-squad' { 'public-proposal' } default { 'organization' } }
            $content = ConvertTo-SquadLessonMarkdown -Lesson $lesson -Scope $scope
            $location = switch -CaseSensitive ($destination) {
                'private' { Save-SquadLessonFile -Directory (Join-Path $Context.LearningRoot 'private') -Name "$id.md" -Content $content }
                'project' { Save-SquadLessonFile -Directory (Join-Path $Context.RepoRoot '.github/squad-learnings') -Name "$id.md" -Content $content }
                'hve-squad' { Save-SquadLessonFile -Directory (Join-Path $Context.LearningRoot 'proposals') -Name "$id.md" -Content $content }
                default {
                    $store = $stores[$destination]
                    try {
                        $published = Publish-SquadLearningDocument -Store $store -Name "$id.md" -Content $content -RepoRoot $Context.RepoRoot
                        if ($store.Type -ne 'folder') {
                            $cache = Get-SquadStoreCachePath -Store $store
                            $null = [IO.Directory]::CreateDirectory($cache)
                            [IO.File]::WriteAllText((Join-Path $cache "$id.md"), $content, $script:Utf8)
                        }
                        $published
                    }
                    catch {
                        # The id hashes When and Do, so a file with this name is the same lesson.
                        if ($_.Exception.Message -notlike '*already exists*') { throw }
                        "$(Get-SquadStoreLocation $store) ($id.md was already there)"
                    }
                }
            }
            $entry = [ordered]@{ id = $id; title = $lesson.title; destination = $destination; location = [string]$location }
            if ($destination -ceq 'hve-squad') { $entry.next = "Check the file, then paste it into $($script:IssueUrl)" }
            $saved.Add($entry)
            $kinds = @($lesson.facts | ForEach-Object { $factById[$_].kind } | Select-Object -Unique)
            foreach ($kind in $kinds) { $choices['byKind'][$kind] = $destination }
            $choices['lastDestination'] = $destination
            foreach ($factId in $lesson.facts) { $null = $reviewed.Add($factId); $choices['seen'][$factById[$factId].fingerprint] = 'saved' }
        }
        catch { $failed.Add([ordered]@{ title = $title; reason = $_.Exception.Message }) }
    }
    $skipped = 0
    foreach ($id in @(if ($Request.Contains('skip')) { $Request['skip'] })) {
        if (-not $factById.ContainsKey([string]$id) -or $reviewed.Contains([string]$id)) { continue }
        $null = $reviewed.Add([string]$id); $choices['seen'][$factById[[string]$id].fingerprint] = 'skipped'; $skipped++
    }
    foreach ($group in @($reviewed | ForEach-Object { $factById[$_] } | Group-Object inbox)) {
        $remaining = @(Read-SquadFactFile $group.Name | Where-Object { $_.fingerprint -notin @($group.Group.fingerprint) })
        Write-SquadFactFile -Path $group.Name -Facts $remaining
    }
    [IO.File]::WriteAllText((Join-Path $Context.LearningRoot 'choices.json'), (ConvertTo-Json -InputObject $choices -Depth 4), $script:Utf8)
    [ordered]@{
        status = $(if ($failed.Count) { 'partial' } else { 'saved' })
        saved = $saved.ToArray(); skipped = $skipped; failed = $failed.ToArray()
        pending = @(Get-SquadLearningFacts -Context $Context).Count
    }
}

Export-ModuleMember -Function Get-SquadLearningContext, Test-SquadSetUp, Initialize-SquadLearningFolder, Get-SquadTextFingerprint, ConvertFrom-SquadLessonMarkdown,
    Get-SquadLessons, Select-SquadLessons, Format-SquadLessonBlock, Get-SquadTeamPacks, Get-SquadLearningBlock, Add-SquadLearningFact, Get-SquadLearningFacts,
    Get-SquadLearningChoices, Get-SquadLearningDestinations, Get-SquadLearningReview, Save-SquadLearnings, Test-SquadUnattended
