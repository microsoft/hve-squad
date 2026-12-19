#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Checks the sole inert Copilot-format IQ template before an opt-in copy.
.DESCRIPTION
    Byte equality is intentional: it rejects duplicate keys, alternate
    formats, endpoint substitution, credentials and extra tools even when
    a JSON parser would silently accept them. The .invalid name is reserved
    and cannot be used as a live endpoint. This check is not host admission.
#>

function Assert-SquadIqMcpTemplate {
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Content)

    $canonical = (@'
{
  "mcpServers": {
    "hve-squad-iq": {
      "type": "http",
      "url": "https://squad-iq.invalid/mcp",
      "tools": []
    }
  }
}
'@).Replace("`r`n", "`n") + "`n"
    [byte[]]$expectedLf = [Text.Encoding]::UTF8.GetBytes($canonical)
    [byte[]]$expectedCrLf = [Text.Encoding]::UTF8.GetBytes($canonical.Replace("`n", "`r`n"))
    if (-not [Linq.Enumerable]::SequenceEqual($Content, $expectedLf) -and
        -not [Linq.Enumerable]::SequenceEqual($Content, $expectedCrLf)) {
        throw 'Squad IQ template must match the one inert, secret-free Copilot-format .mcp.json exactly.'
    }
}
