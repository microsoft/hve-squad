#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Inspects one portable Squad archive without extracting or executing it.
.DESCRIPTION
    AI cost: none. Validates strict JSON, the closed v1 manifest, archive paths,
    inventory hashes, streamed limits, file types, collision rules, and probable
    secret material. The archive remains unopened for execution.
#>

[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundlePath)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SquadPortability.psm1') -Force

try {
    $result = Read-SquadPortableBundle -BundlePath $BundlePath
    $multiMemberRoster = @($result.manifest.roster).Count -gt 1
    $connectionBindingRefs = @(
        foreach ($proj in @($result.manifest.roster)) {
            if ($proj.Contains('connectionBindingRefs')) {
                $projMember = [string]$proj.member
                foreach ($ref in @($proj.connectionBindingRefs)) {
                    if ($multiMemberRoster -and -not [string]::IsNullOrWhiteSpace($projMember)) {
                        "$projMember/$([string]$ref.bindingId)"
                    }
                    else {
                        [string]$ref.bindingId
                    }
                }
            }
        }
        foreach ($conn in @($result.manifest.connectors)) {
            foreach ($ref in @($conn.connectionBindingRefs)) { [string]$ref }
        }
    ) | Sort-Object -Unique
    [ordered]@{
        status = 'valid'
        bundlePath = $result.bundlePath
        exportId = $result.manifest.exportId
        kind = $result.manifest.kind
        selectedMembers = @($result.manifest.selectedMembers)
        connectors = @($result.manifest.connectors | ForEach-Object connectorId)
        connectionBindingRefs = @($connectionBindingRefs)
        inventoryCount = $result.inventoryCount
        totalBytes = $result.totalBytes
        compatibility = $result.manifest.compatibility
        policies = $result.manifest.policies
    } | ConvertTo-Json -Depth 12 -Compress
}
catch {
    [Console]::Error.WriteLine("Test-SquadPortableBundle: $($_.Exception.Message)")
    exit 1
}
