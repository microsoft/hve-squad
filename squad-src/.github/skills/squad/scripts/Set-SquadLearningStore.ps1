#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Connects existing lesson stores (folder, Azure Blob, SharePoint, Foundry IQ).
.DESCRIPTION
    Nothing is created or installed: the store must already exist. Secrets are
    never written; sign-in uses Azure CLI or an environment variable you name.
    -Scope user applies to all your projects, repo is committed for the team,
    squad applies to this squad or federation. add, remove and trust need
    -Confirmed; without it they only show what would change.
.EXAMPLE
    ./Set-SquadLearningStore.ps1 -Action add -Id company-sharepoint -Type folder -Path "$env:OneDriveCommercial\Engineering\Learnings" -Use read,write -Scope user -Confirmed
.EXAMPLE
    ./Set-SquadLearningStore.ps1 -Action test -Id company-sharepoint -TestWrite
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('list', 'add', 'remove', 'test', 'trust', 'sync')][string]$Action,
    [string]$RepoRoot,
    [string]$SquadRoot = '.copilot-tracking/squad',
    [ValidateSet('user', 'repo', 'squad', 'member')][string]$Scope = 'squad',
    [string]$Id,
    [ValidateSet('folder', 'azure-blob', 'sharepoint', 'foundry-iq')][string]$Type,
    [string]$Label,
    [string[]]$Use,
    [string]$Path,
    [string]$Account,
    [string]$Container,
    [string]$Prefix,
    [string]$SiteUrl,
    [string]$Library,
    [string]$Folder,
    [string]$Endpoint,
    [string]$KnowledgeBase,
    [string]$Auth,
    [string]$TenantId,
    [string]$ClientId,
    [string]$ClientSecretEnv,
    [string]$ApiVersion,
    [ValidateSet('public', 'usgov', 'china')][string]$Cloud,
    [switch]$TestWrite,
    [switch]$Confirmed
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadLearnings.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SquadLearningStores.psm1') -Force

try {
    $context = Get-SquadLearningContext -SquadRoot $SquadRoot -RepoRoot $RepoRoot
    $config = Get-SquadLearningStores -RepoRoot $context.RepoRoot -HomeRoot $context.HomeRoot -SquadRoot $context.SquadRoot
    if ($Id -and $Action -notin @('add', 'list')) {
        $store = @($config.Stores | Where-Object Id -CEQ $Id)
        if ($Action -ne 'remove' -and -not $store.Count) { throw "No configured store named '$Id'." }
    }

    switch ($Action) {
        'list' {
            [ordered]@{
                stores = @($config.Stores | ForEach-Object {
                        [ordered]@{ id = $_.Id; type = $_.Type; use = $_.Use; scope = $_.Scope; trusted = $_.Trusted; location = (Get-SquadStoreLocation $_) }
                    })
                problems = $config.Problems
            } | ConvertTo-Json -Depth 4
        }
        'add' {
            if (-not $Id -or -not $Type) { throw 'add needs -Id and -Type.' }
            if ($Scope -in @('squad', 'member') -and -not (Test-SquadSetUp -Context $context)) {
                throw 'This squad is not set up yet. Run Squad Init first, or use -Scope user (only you) or -Scope repo (the team).'
            }
            $definition = [ordered]@{ id = $Id; type = $Type }
            if ($Use) { $definition.use = @($Use | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ }) }
            else { $definition.use = @('read') }
            $map = [ordered]@{ label = $Label; path = $Path; account = $Account; container = $Container; prefix = $Prefix; siteUrl = $SiteUrl
                library = $Library; folder = $Folder; endpoint = $Endpoint; knowledgeBase = $KnowledgeBase; auth = $Auth; tenantId = $TenantId
                clientId = $ClientId; clientSecretEnv = $ClientSecretEnv; apiVersion = $ApiVersion; cloud = $Cloud
            }
            foreach ($key in $map.Keys) { if ($map[$key]) { $definition[$key] = $map[$key] } }
            $problems = @(Test-SquadStoreDefinition -Store $definition)
            if ($problems.Count) { throw ($problems -join ' ') }
            $configPath = @(Get-SquadStoreConfigPaths -RepoRoot $context.RepoRoot -HomeRoot $context.HomeRoot -SquadRoot $context.SquadRoot |
                    Where-Object { $_.scope -eq $Scope })
            if (-not $configPath.Count) { throw "Scope '$Scope' does not apply here." }
            $configPath = $configPath[0].path
            $existing = @(Read-SquadStoreConfig -Path $configPath | Where-Object { $_['id'] -cne $Id })
            $document = [ordered]@{ schemaVersion = '1.0'; stores = @($existing) + @($definition) }
            if (-not $Confirmed) {
                [ordered]@{ status = 'preview'; file = $configPath; store = $definition; next = 'Rerun with -Confirmed to save.' } | ConvertTo-Json -Depth 5
                break
            }
            $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $configPath))
            [IO.File]::WriteAllText($configPath, (ConvertTo-Json -InputObject $document -Depth 5), [Text.UTF8Encoding]::new($false))
            Set-SquadStoreTrust -Store $definition
            [ordered]@{ status = 'saved'; file = $configPath; store = $definition; next = "Check it with -Action test -Id $Id" } | ConvertTo-Json -Depth 5
        }
        'remove' {
            if (-not $Id) { throw 'remove needs -Id.' }
            $configPath = @(Get-SquadStoreConfigPaths -RepoRoot $context.RepoRoot -HomeRoot $context.HomeRoot -SquadRoot $context.SquadRoot |
                    Where-Object { $_.scope -eq $Scope })
            if (-not $configPath.Count) { throw "Scope '$Scope' does not apply here." }
            $configPath = $configPath[0].path
            $existing = @(Read-SquadStoreConfig -Path $configPath)
            $remaining = @($existing | Where-Object { $_['id'] -cne $Id })
            if ($remaining.Count -eq $existing.Count) { throw "No store '$Id' in $configPath." }
            if (-not $Confirmed) {
                [ordered]@{ status = 'preview'; file = $configPath; remove = $Id; next = 'Rerun with -Confirmed to remove.' } | ConvertTo-Json
                break
            }
            [IO.File]::WriteAllText($configPath, (ConvertTo-Json -InputObject ([ordered]@{ schemaVersion = '1.0'; stores = $remaining }) -Depth 5), [Text.UTF8Encoding]::new($false))
            [ordered]@{ status = 'removed'; file = $configPath; id = $Id } | ConvertTo-Json
        }
        'trust' {
            if (-not $Id) { throw 'trust needs -Id.' }
            if (-not $Confirmed) {
                [ordered]@{ status = 'preview'; store = $store[0].Definition; location = (Get-SquadStoreLocation $store[0]); next = 'Check the location, then rerun with -Confirmed.' } | ConvertTo-Json -Depth 5
                break
            }
            Set-SquadStoreTrust -Store $store[0].Definition
            [ordered]@{ status = 'trusted'; id = $Id } | ConvertTo-Json
        }
        'test' {
            $targets = @(if ($Id) { $store } else { $config.Stores })
            $results = @(foreach ($target in $targets) {
                    if (-not $target.Trusted) { [ordered]@{ id = $target.Id; read = 'not-trusted'; write = 'not-tested' }; continue }
                    Test-SquadLearningStoreAccess -Store $target -RepoRoot $context.RepoRoot -TestWrite:($TestWrite -and 'write' -in $target.Use)
                })
            ConvertTo-Json -InputObject $results -Depth 4
            if (@($results | Where-Object { $_.read -ne 'ok' -or $_.write -like 'failed*' }).Count) { exit 2 }
        }
        'sync' {
            $data = Get-SquadLessons -Context $context -Refresh
            [ordered]@{ status = 'synced'; lessons = $data.Lessons.Count; notes = $data.Notes } | ConvertTo-Json -Depth 3
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine("Set-SquadLearningStore: $($_.Exception.Message)")
    exit 1
}
