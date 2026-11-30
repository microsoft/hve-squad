# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Deterministic offline worker-level Microsoft Entra Agent ID binding resolver and validator.
.DESCRIPTION
    Parses and validates `Identity mode: off|advisory|strict` and the optional
    `## Identity Bindings` table in `.copilot-tracking/squad/team.md` (or a
    federated member `team.md`), enforces secret-free hygiene (`NFR-002`),
    resolves per-endpoint worker identity bindings (`primary`,
    `alternate:<agent-name>`, `connector:<binding-id>`), enforces least-privilege
    and distinct-principal rules (`FR-002`, `FR-005`, `FR-006`), evaluates
    caller-supplied host capability metadata in `strict` mode (`FR-004`,
    `COND-SEC-01`, `COND-RAI-02`), and computes deterministic `identityHash` and
    `isolationKey` values (`FR-007`, `FR-008`, `COND-SEC-05`).

    Executes 100% offline with zero network, Microsoft Entra, or Azure calls.
#>

[CmdletBinding(DefaultParameterSetName = 'Library')]
param(
    [Parameter(ParameterSetName = 'Run', Mandatory)]
    [ValidateSet('resolve-binding', 'validate-team-bindings', 'get-identity-mode')]
    [string]$Operation,

    [Parameter(ParameterSetName = 'Run')]
    [string]$InputPath,

    [Parameter(ParameterSetName = 'Run')]
    [string]$InputJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:WorkerIdentityCanonicalColumns = @(
    'Binding ID',
    'Role',
    'Member Name',
    'Endpoint Scope',
    'Tenant ID',
    'Agent Object ID',
    'Agent Client ID',
    'Blueprint ID',
    'Cloud',
    'Host Adapter',
    'Allowed Capabilities',
    'Target Scopes',
    'Desired RBAC Roles'
)

$script:WorkerIdentityAllowedClouds = @(
    'AzureCloud',
    'AzureUSGovernment',
    'AzureChinaCloud'
)

$script:WorkerIdentityAllowedAdapters = @(
    'maf-broker',
    'foundry-agent-id',
    'custom-adapter',
    'none'
)

$script:WorkerIdentityClosedCapabilities = @(
    'none',
    'local-only',
    'azure-resource:read',
    'azure-deployment:what-if',
    'azure-deployment:apply',
    'tracker-write:ado',
    'tracker-write:github',
    'tracker-write:jira',
    'ado-query:read',
    'cost-management:read'
)

$script:WorkerIdentityGovernanceRoles = @(
    'coordinator',
    'federation-coordinator',
    'scribe',
    'council'
)

$script:WorkerIdentityProtectedReadOnlyAzureRoles = @(
    'azure-architect',
    'azure-diagnose',
    'asbuilt-author',
    'cost-manager',
    'sql-migration-advisor'
)

$script:WorkerIdentityProtectedNonAzureRoles = @(
    'backlog-executor',
    'ado-backlog-executor',
    'github-backlog-executor',
    'jira-backlog-executor',
    'iac-author',
    'developer',
    'implementor',
    'researcher',
    'lead',
    'tester',
    'reviewer',
    'challenger'
)

function Get-SquadProtectedIdentityRoles {
    <#
    .SYNOPSIS
        Returns the canonical list of protected external/cloud/tracker worker roles
        that require an identity binding in strict mode.
    #>
    @(
        'deployer'
        $script:WorkerIdentityProtectedReadOnlyAzureRoles
        'backlog-executor'
        'ado-backlog-executor'
        'github-backlog-executor'
        'jira-backlog-executor'
    ) | Select-Object -Unique
}

function Test-WorkerIdentitySecretLocal {
    <#
    .SYNOPSIS
        Rejects any embedded credential, secret, bearer token, JWT, private key,
        SAS signature, or token endpoint URL in worker identity metadata.
    #>
    param([AllowEmptyString()][AllowNull()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $false }
    if ($Text -match '(?i)\bBearer\s+[A-Za-z0-9._~+/=-]{8,}') { return $true }
    if ($Text -match '\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}') { return $true }
    if ($Text -match '-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----') { return $true }
    if ($Text -match '(?i)\b(?:AccountKey|SharedAccessKey|SharedAccessSignature|client_secret|AZURE_CLIENT_SECRET|password|api[_-]?key|access[_-]?token|refresh[_-]?token)\s*[=:]') { return $true }
    if ($Text -match '(?i)(?:^|[?&;])sig=[A-Za-z0-9%+/=_-]{8,}') { return $true }
    if ($Text -match '(?i)https?://[^/\s:@]+:[^/\s@]+@') { return $true }
    if ($Text -match '(?i)/oauth2/(?:v2\.0/)?token\b') { return $true }
    return $false
}

function Split-WorkerIdentityCellsLocal {
    param([Parameter(Mandatory)][string]$Line)
    @($Line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim().Trim('`').Trim() })
}

function Get-WorkerIdentityTablesFromContentLocal {
    param([AllowEmptyString()][string]$Content)
    if (Get-Command -Name 'Get-MarkdownTablesFromContentLocal' -ErrorAction SilentlyContinue) {
        return @(Get-MarkdownTablesFromContentLocal -Content $Content)
    }
    $tables = [System.Collections.Generic.List[pscustomobject]]::new()
    $lines = $Content -split '\r?\n'
    $run = $null
    foreach ($line in ($lines + @(''))) {
        if ($line -match '^\s*\|') {
            if ($null -eq $run) { $run = [System.Collections.Generic.List[string]]::new() }
            $run.Add($line)
            continue
        }
        if ($null -eq $run) { continue }
        if ($run.Count -ge 2) {
            $header = Split-WorkerIdentityCellsLocal -Line $run[0]
            $rows = [System.Collections.Generic.List[hashtable]]::new()
            foreach ($rowLine in ($run | Select-Object -Skip 1)) {
                if ($rowLine -match '^\s*\|\s*:?-') { continue }
                $cells = Split-WorkerIdentityCellsLocal -Line $rowLine
                $row = @{}
                for ($i = 0; $i -lt $header.Count; $i++) {
                    $row[$header[$i]] = if ($i -lt $cells.Count) { $cells[$i] } else { '' }
                }
                $rows.Add($row)
            }
            $tables.Add([pscustomobject]@{ Header = $header; Rows = $rows.ToArray() })
        }
        $run = $null
    }
    $tables.ToArray()
}

function Get-WorkerIdentityTeamContentLocal {
    param(
        [string]$SquadRoot = '',
        [string]$TeamPath = '',
        [AllowEmptyString()][string]$TeamMarkdown = ''
    )
    if (-not [string]::IsNullOrEmpty($TeamMarkdown)) {
        return $TeamMarkdown
    }
    $resolvedPath = $TeamPath
    if ([string]::IsNullOrWhiteSpace($resolvedPath) -and -not [string]::IsNullOrWhiteSpace($SquadRoot)) {
        $resolvedPath = Join-Path $SquadRoot 'team.md'
    }
    if ([string]::IsNullOrWhiteSpace($resolvedPath) -or -not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        return ''
    }
    [System.IO.File]::ReadAllText($resolvedPath)
}

function Get-SquadIdentityMode {
    <#
    .SYNOPSIS
        Parses `Identity mode: off|advisory|strict` from `team.md` (defaulting to
        `off` when omitted) and enforces the `strict` floor against any parent or
        caller `RequestedIdentityMode`.
    #>
    [CmdletBinding()]
    param(
        [string]$SquadRoot = '',
        [string]$TeamPath = '',
        [AllowEmptyString()][string]$TeamMarkdown = '',
        [AllowEmptyString()][string]$RequestedIdentityMode = ''
    )

    $content = Get-WorkerIdentityTeamContentLocal -SquadRoot $SquadRoot -TeamPath $TeamPath -TeamMarkdown $TeamMarkdown
    $normalized = $content -replace "`r`n", "`n"
    $declaredMode = 'off'
    $explicit = $false
    $valid = $true
    $reasonCode = $null
    $reason = $null

    $matches = @([regex]::Matches($normalized, '(?m)^Identity mode:[ \t]*(?<mode>[^\n]*)$'))
    if ($matches.Count -gt 1) {
        $valid = $false
        $reasonCode = 'duplicate-identity-mode-header'
        $reason = 'team.md declares multiple Identity mode lines; at most one is permitted.'
    }
    elseif ($matches.Count -eq 1) {
        $explicit = $true
        $rawMode = $matches[0].Groups['mode'].Value.Trim().Trim('`').Trim()
        if ($rawMode -cnotin @('off', 'advisory', 'strict')) {
            $valid = $false
            $declaredMode = $rawMode
            $reasonCode = 'invalid-identity-mode'
            $reason = "Invalid Identity mode '$rawMode' in team.md; allowed values are off, advisory, or strict."
        }
        else {
            $declaredMode = $rawMode
        }
    }

    $effectiveMode = $declaredMode
    $downgradeDenied = $false
    if (-not [string]::IsNullOrWhiteSpace($RequestedIdentityMode)) {
        $req = $RequestedIdentityMode.Trim().Trim('`').Trim()
        if ($req -cnotin @('off', 'advisory', 'strict')) {
            $valid = $false
            $reasonCode = 'invalid-requested-identity-mode'
            $reason = "Invalid requestedIdentityMode '$req'; allowed values are off, advisory, or strict."
        }
        else {
            $modeRank = @{ 'off' = 0; 'advisory' = 1; 'strict' = 2 }
            if ($modeRank[$req] -lt $modeRank[$declaredMode]) {
                $downgradeDenied = $true
                $effectiveMode = $declaredMode
                $reasonCode = 'identity-mode-downgrade-denied'
                $reason = "team.md declares 'Identity mode: $declaredMode', which is a floor and cannot be downgraded to '$req' via input; enforcing '$declaredMode'."
            }
            elseif ($modeRank[$req] -gt $modeRank[$declaredMode]) {
                $effectiveMode = $req
                $reasonCode = "upgraded-to-$req"
                $reason = "Effective identity mode elevated from '$declaredMode' to '$req' by requestedIdentityMode floor."
            }
        }
    }

    [pscustomobject][ordered]@{
        declaredMode    = $declaredMode
        recordedMode    = $declaredMode
        effectiveMode   = $effectiveMode
        explicit        = $explicit
        valid           = $valid
        downgradeDenied = $downgradeDenied
        reasonCode      = $reasonCode
        reason          = $reason
    }
}

function Get-SquadRoleDefaultRequiredCapabilities {
    <#
    .SYNOPSIS
        Returns the default capability tokens required by a canonical Squad role
        or specialist agent when explicit `RequiredCapabilities` are not supplied.
    #>
    param(
        [AllowEmptyString()][string]$Role = '',
        [AllowEmptyString()][string]$AgentName = '',
        [AllowEmptyString()][string]$Action = 'default'
    )
    $roleNorm = ($Role.Trim().ToLowerInvariant() -replace '^squad-', '')
    $agentNorm = ($AgentName.Trim().ToLowerInvariant() -replace '^hve-squad:', '')

    if ($roleNorm -eq 'deployer' -or $agentNorm -eq 'squad-deployer') {
        if ($Action -ceq 'apply') { return @('azure-deployment:apply') }
        return @('azure-deployment:what-if')
    }
    if ($roleNorm -in @('azure-architect', 'azure-diagnose', 'asbuilt-author', 'sql-migration-advisor') -or
        $agentNorm -in @('squad-azure-architect', 'squad-azure-diagnose', 'squad-asbuilt-author', 'squad-sql-migration-advisor')) {
        return @('azure-resource:read')
    }
    if ($agentNorm -eq 'ado-backlog-executor') {
        return @('tracker-write:ado')
    }
    if ($agentNorm -eq 'github-backlog-executor') {
        return @('tracker-write:github')
    }
    if ($agentNorm -eq 'jira-backlog-executor') {
        return @('tracker-write:jira')
    }
    if ($roleNorm -eq 'backlog-executor' -or $agentNorm -eq 'squad-backlog-executor') {
        if ($Action -ceq 'github') { return @('tracker-write:github') }
        if ($Action -ceq 'jira') { return @('tracker-write:jira') }
        if ($Action -ceq 'read') { return @('ado-query:read') }
        return @('ado-query:read')
    }
    if ($roleNorm -eq 'cost-manager' -or $agentNorm -eq 'squad-cost-manager') {
        if ($Action -ceq 'actuals') { return @('cost-management:read') }
        return @('none')
    }
    return @('none')
}

function Test-WorkerIdentityCapabilityTokenLocal {
    param([AllowEmptyString()][string]$Token)
    if ([string]::IsNullOrWhiteSpace($Token)) { return $false }
    $trimmed = $Token.Trim()
    if ($trimmed -cin $script:WorkerIdentityClosedCapabilities) { return $true }
    if ($trimmed -cmatch '^(?:mcp|cli|connector|tracker|model):[A-Za-z0-9._*-]+$') { return $true }
    return $false
}

function Test-WorkerIdentityTargetScopeLocal {
    param([AllowEmptyString()][string]$Scope)
    if ([string]::IsNullOrWhiteSpace($Scope)) { return $false }
    $trimmed = $Scope.Trim()
    if ($trimmed -cin @('none', 'local') -or $trimmed -match '^workspace:[^\s;]+$') { return $true }
    if ($trimmed -match '^/providers/Microsoft\.Management/managementGroups/[A-Za-z0-9._()-]+$') { return $true }
    if ($trimmed -match '^/subscriptions/[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}(?:/resourceGroups/[A-Za-z0-9._()-]+(?:/providers/[A-Za-z0-9._/-]+)?)?$') { return $true }
    if ($trimmed -match '^(?:https://(?:dev\.azure\.com|github\.com|[A-Za-z0-9.-]+\.atlassian\.net)/[^\s;]+|(?:ado|github|jira)://[^\s;]+)$') { return $true }
    return $false
}

function Test-WorkerIdentityScopeCoveredLocal {
    param(
        [AllowEmptyString()][string]$RequestedScope,
        [string[]]$AllowedScopes = @()
    )
    if ([string]::IsNullOrWhiteSpace($RequestedScope) -or $RequestedScope.Trim() -cin @('none', 'local') -or $RequestedScope.Trim() -match '^workspace:') {
        return $true
    }
    $req = $RequestedScope.Trim().TrimEnd('/')
    foreach ($allowed in $AllowedScopes) {
        if ([string]::IsNullOrWhiteSpace($allowed) -or $allowed.Trim() -cin @('none', 'local') -or $allowed.Trim() -match '^workspace:') { continue }
        $prefix = $allowed.Trim().TrimEnd('/')
        if ($req.Equals($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($req.StartsWith("$prefix/", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Get-WorkerIdentityCanonicalHashLocal {
    param(
        [Parameter(Mandatory)][string]$IdentityMode,
        [Parameter(Mandatory)][string]$BindingId,
        [Parameter(Mandatory)][string]$TenantId,
        [Parameter(Mandatory)][string]$AgentObjectId,
        [AllowEmptyString()][string]$AgentClientId = '',
        [Parameter(Mandatory)][string]$EndpointScope,
        [string[]]$AllowedCapabilities = @(),
        [string[]]$TargetScopes = @()
    )
    $caps = @($AllowedCapabilities | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Sort-Object -Unique) -join ','
    $scopes = @($TargetScopes | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Sort-Object -Unique) -join ';'
    $canonical = @(
        $IdentityMode.Trim().ToLowerInvariant(),
        $BindingId.Trim(),
        $TenantId.Trim().ToLowerInvariant(),
        $AgentObjectId.Trim().ToLowerInvariant(),
        $AgentClientId.Trim().ToLowerInvariant(),
        $EndpointScope.Trim(),
        $caps,
        $scopes
    ) -join '|'
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($canonical)
    [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Read-SquadIdentityBindings {
    <#
    .SYNOPSIS
        Parses and validates the optional `## Identity Bindings` section from
        `team.md` using the closed 13-column schema (`worker-identity-contract.md`).
    #>
    [CmdletBinding()]
    param(
        [string]$SquadRoot = '',
        [string]$TeamPath = '',
        [AllowEmptyString()][string]$TeamMarkdown = '',
        [AllowEmptyString()][string]$RequestedIdentityMode = ''
    )

    $content = Get-WorkerIdentityTeamContentLocal -SquadRoot $SquadRoot -TeamPath $TeamPath -TeamMarkdown $TeamMarkdown
    $modeInfo = Get-SquadIdentityMode -SquadRoot $SquadRoot -TeamPath $TeamPath -TeamMarkdown $content -RequestedIdentityMode $RequestedIdentityMode
    $errors = [System.Collections.Generic.List[object]]::new()
    if (-not $modeInfo.valid -or $modeInfo.downgradeDenied) {
        $errors.Add([pscustomobject][ordered]@{
                reasonCode = $modeInfo.reasonCode
                message    = $modeInfo.reason
                bindingId  = $null
                role       = $null
            })
    }

    $normalized = $content -replace "`r`n", "`n"
    $sectionMatches = [regex]::Matches($normalized, '(?ms)^## Identity Bindings[ \t]*\n(?<body>.*?)(?=^## |\z)')
    if ($sectionMatches.Count -eq 0) {
        if ($modeInfo.effectiveMode -ceq 'strict') {
            $errors.Add([pscustomobject][ordered]@{
                    reasonCode = 'missing-identity-bindings-table'
                    message    = 'Identity mode is strict, but ## Identity Bindings section is missing in team.md.'
                    bindingId  = $null
                    role       = $null
                })
        }
        return [pscustomobject][ordered]@{
            identityMode     = $modeInfo.effectiveMode
            declaredMode     = $modeInfo.declaredMode
            recordedMode     = $modeInfo.declaredMode
            modeInfo         = $modeInfo
            hasBindingsTable = $false
            tableCount       = 0
            valid            = ($errors.Count -eq 0)
            errors           = $errors.ToArray()
            bindings         = @()
        }
    }

    if ($sectionMatches.Count -gt 1) {
        foreach ($m in $sectionMatches) {
            if (Test-WorkerIdentitySecretLocal -Text $m.Groups['body'].Value) {
                $errors.Add([pscustomobject][ordered]@{
                        reasonCode = 'secret-material-rejected'
                        message    = '## Identity Bindings contains forbidden secret, token, JWT, private key, or credential URL material.'
                        bindingId  = $null
                        role       = $null
                    })
                break
            }
        }
        $errors.Add([pscustomobject][ordered]@{
                reasonCode = 'multiple-identity-bindings-tables'
                message    = 'team.md contains multiple ## Identity Bindings sections; at most one section is permitted.'
                bindingId  = $null
                role       = $null
            })
        return [pscustomobject][ordered]@{
            identityMode     = $modeInfo.effectiveMode
            declaredMode     = $modeInfo.declaredMode
            recordedMode     = $modeInfo.declaredMode
            modeInfo         = $modeInfo
            hasBindingsTable = $true
            tableCount       = $sectionMatches.Count
            valid            = $false
            errors           = $errors.ToArray()
            bindings         = @()
        }
    }

    $sectionBody = $sectionMatches[0].Groups['body'].Value
    if (Test-WorkerIdentitySecretLocal -Text $sectionBody) {
        $errors.Add([pscustomobject][ordered]@{
                reasonCode = 'secret-material-rejected'
                message    = '## Identity Bindings contains forbidden secret, token, JWT, private key, or credential URL material.'
                bindingId  = $null
                role       = $null
            })
    }

    $tables = @(Get-WorkerIdentityTablesFromContentLocal -Content $sectionBody)
    if ($tables.Count -ne 1) {
        $tblReasonCode = if ($tables.Count -gt 1) { 'multiple-identity-bindings-tables' } else { 'invalid-identity-table-header' }
        $tblMessage = if ($tables.Count -gt 1) { '## Identity Bindings contains multiple Markdown tables; at most one table is permitted.' } else { '## Identity Bindings must contain exactly one Markdown table.' }
        $errors.Add([pscustomobject][ordered]@{
                reasonCode = $tblReasonCode
                message    = $tblMessage
                bindingId  = $null
                role       = $null
            })
        return [pscustomobject][ordered]@{
            identityMode     = $modeInfo.effectiveMode
            declaredMode     = $modeInfo.declaredMode
            recordedMode     = $modeInfo.declaredMode
            modeInfo         = $modeInfo
            hasBindingsTable = $true
            tableCount       = $tables.Count
            valid            = $false
            errors           = $errors.ToArray()
            bindings         = @()
        }
    }

    $table = $tables[0]
    $headerMatch = ($table.Header.Count -eq $script:WorkerIdentityCanonicalColumns.Count)
    if ($headerMatch) {
        for ($i = 0; $i -lt $script:WorkerIdentityCanonicalColumns.Count; $i++) {
            if ($table.Header[$i] -cne $script:WorkerIdentityCanonicalColumns[$i]) {
                $headerMatch = $false
                break
            }
        }
    }
    if (-not $headerMatch) {
        $errors.Add([pscustomobject][ordered]@{
                reasonCode = 'invalid-identity-table-header'
                message    = "Expected closed 13-column ## Identity Bindings header ($($script:WorkerIdentityCanonicalColumns -join ' | '))."
                bindingId  = $null
                role       = $null
            })
        return [pscustomobject][ordered]@{
            identityMode     = $modeInfo.effectiveMode
            declaredMode     = $modeInfo.declaredMode
            recordedMode     = $modeInfo.declaredMode
            modeInfo         = $modeInfo
            hasBindingsTable = $true
            valid            = $false
            errors           = $errors.ToArray()
            bindings         = @()
        }
    }

    $uuidRegex = '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'
    $zeroUuid = '00000000-0000-0000-0000-000000000000'
    $seenBindingIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $seenRoleEndpoints = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $parsedRows = [System.Collections.Generic.List[object]]::new()

    foreach ($rawRow in $table.Rows) {
        $bindingId = ([string]$rawRow['Binding ID']).Trim()
        $role = ([string]$rawRow['Role']).Trim()
        $memberName = ([string]$rawRow['Member Name']).Trim()
        $endpointScope = ([string]$rawRow['Endpoint Scope']).Trim()
        $tenantId = ([string]$rawRow['Tenant ID']).Trim()
        $agentObjectId = ([string]$rawRow['Agent Object ID']).Trim()
        $agentClientId = ([string]$rawRow['Agent Client ID']).Trim()
        $blueprintId = ([string]$rawRow['Blueprint ID']).Trim()
        $cloud = ([string]$rawRow['Cloud']).Trim()
        $hostAdapter = ([string]$rawRow['Host Adapter']).Trim()
        $rawCaps = ([string]$rawRow['Allowed Capabilities']).Trim()
        $rawScopes = ([string]$rawRow['Target Scopes']).Trim()
        $rawRbac = ([string]$rawRow['Desired RBAC Roles']).Trim()

        $rowErrors = [System.Collections.Generic.List[object]]::new()
        $addRowError = {
            param([string]$Code, [string]$Msg)
            $err = [pscustomobject][ordered]@{
                reasonCode = $Code
                message    = $Msg
                bindingId  = $bindingId
                role       = $role
            }
            $rowErrors.Add($err)
            $errors.Add($err)
        }

        foreach ($cellVal in @($bindingId, $role, $memberName, $endpointScope, $tenantId, $agentObjectId, $agentClientId, $blueprintId, $cloud, $hostAdapter, $rawCaps, $rawScopes, $rawRbac)) {
            if (Test-WorkerIdentitySecretLocal -Text $cellVal) {
                & $addRowError 'secret-material-rejected' "Binding '$bindingId' contains forbidden secret, token, or credential material."
                break
            }
        }

        if ($bindingId -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') {
            & $addRowError 'invalid-binding-id' "Binding ID '$bindingId' must be lower-kebab-case."
        }
        elseif (-not $seenBindingIds.Add($bindingId)) {
            & $addRowError 'duplicate-binding-id' "Duplicate Binding ID '$bindingId' in ## Identity Bindings."
        }

        if ($role -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') {
            & $addRowError 'invalid-role-slug' "Role '$role' in binding '$bindingId' must be a canonical lower-kebab-case role slug."
        }

        if ([string]::IsNullOrWhiteSpace($memberName)) {
            & $addRowError 'invalid-member-name' "Member Name in binding '$bindingId' must not be empty."
        }

        if ($endpointScope -cne 'primary' -and
            $endpointScope -cnotmatch '^alternate:[A-Za-z0-9][A-Za-z0-9 ._:-]*$' -and
            $endpointScope -cnotmatch '^connector:[a-z0-9]+(-[a-z0-9]+)*$') {
            & $addRowError 'invalid-endpoint-scope' "Endpoint Scope '$endpointScope' in binding '$bindingId' must be 'primary', 'alternate:<agent-name>', or 'connector:<binding-id>'."
        }
        else {
            $normalizedEndpoint = if ($endpointScope -clike 'alternate:*') { ($endpointScope -replace '[\s_]+', '-').ToLowerInvariant() } else { $endpointScope }
            $endpointKey = "$role|$memberName|$normalizedEndpoint"
            if (-not $seenRoleEndpoints.Add($endpointKey)) {
                & $addRowError 'duplicate-endpoint-scope-binding' "Duplicate identity binding row for ($role, $memberName, $endpointScope)."
            }
        }

        if ($tenantId -notmatch $uuidRegex) {
            & $addRowError 'invalid-uuid-format' "Tenant ID '$tenantId' in binding '$bindingId' is not a valid UUID."
        }
        if ($agentObjectId -notmatch $uuidRegex) {
            & $addRowError 'invalid-uuid-format' "Agent Object ID '$agentObjectId' in binding '$bindingId' is not a valid UUID."
        }
        if ($agentClientId -notmatch $uuidRegex -and $agentClientId -notin @('none', '-', [string][char]0x2014)) {
            & $addRowError 'invalid-uuid-format' "Agent Client ID '$agentClientId' in binding '$bindingId' must be a valid UUID or 'none'."
        }

        $isPlaceholderUuid = (
            $tenantId.Equals($zeroUuid, [StringComparison]::OrdinalIgnoreCase) -or
            $agentObjectId.Equals($zeroUuid, [StringComparison]::OrdinalIgnoreCase) -or
            ($agentClientId -match $uuidRegex -and $agentClientId.Equals($zeroUuid, [StringComparison]::OrdinalIgnoreCase))
        )

        if (-not [string]::IsNullOrWhiteSpace($blueprintId) -and
            $blueprintId -notin @('none', '-', [string][char]0x2014) -and
            $blueprintId -notmatch $uuidRegex -and
            $blueprintId -notmatch '^(?:https?|api)://[^\s]+$' -and
            $blueprintId -notmatch '^urn:[A-Za-z0-9._:-]+$') {
            & $addRowError 'invalid-blueprint-id' "Blueprint ID '$blueprintId' in binding '$bindingId' must be a UUID, URI, or '—'."
        }

        if ($cloud -cnotin $script:WorkerIdentityAllowedClouds) {
            & $addRowError 'invalid-cloud-environment' "Cloud '$cloud' in binding '$bindingId' must be one of: $($script:WorkerIdentityAllowedClouds -join ', ')."
        }

        if ($hostAdapter -cnotin $script:WorkerIdentityAllowedAdapters) {
            & $addRowError 'invalid-host-adapter' "Host Adapter '$hostAdapter' in binding '$bindingId' must be one of: $($script:WorkerIdentityAllowedAdapters -join ', ')."
        }

        $capTokens = @($rawCaps -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($capTokens.Count -eq 0) {
            & $addRowError 'invalid-capability-token' "Allowed Capabilities in binding '$bindingId' must not be empty."
        }
        else {
            foreach ($tok in $capTokens) {
                if (-not (Test-WorkerIdentityCapabilityTokenLocal -Token $tok)) {
                    & $addRowError 'invalid-capability-token' "Unknown capability token '$tok' in binding '$bindingId'."
                }
            }
            $hasNone = ('none' -cin $capTokens -or 'local-only' -cin $capTokens)
            if ($hasNone -and $capTokens.Count -gt 1) {
                & $addRowError 'invalid-capability-combination' "Binding '$bindingId' cannot combine 'none'/'local-only' with external capability tokens."
            }
        }

        $scopeTokens = @($rawScopes -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($scopeTokens.Count -eq 0) {
            & $addRowError 'invalid-target-scope' "Target Scopes in binding '$bindingId' must not be empty (use 'none' when no external scope applies)."
        }
        else {
            foreach ($sc in $scopeTokens) {
                if (-not (Test-WorkerIdentityTargetScopeLocal -Scope $sc)) {
                    & $addRowError 'invalid-target-scope' "Invalid Target Scope '$sc' in binding '$bindingId'."
                }
            }
            if ('none' -cin $scopeTokens -and $scopeTokens.Count -gt 1) {
                & $addRowError 'invalid-target-scope' "Binding '$bindingId' cannot combine 'none' with external target scopes."
            }
        }

        if ([string]::IsNullOrWhiteSpace($rawRbac)) {
            & $addRowError 'invalid-desired-rbac-roles' "Desired RBAC Roles in binding '$bindingId' must not be empty (use 'none' when no RBAC role applies)."
        }
        $rbacRoles = @($rawRbac -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })

        $hasExternalCap = @($capTokens | Where-Object { $_ -cnotin @('none', 'local-only') }).Count -gt 0
        $hasExternalScope = @($scopeTokens | Where-Object { $_ -cnotin @('none', 'local') -and $_ -notmatch '^workspace:' }).Count -gt 0
        if ($role -cin $script:WorkerIdentityGovernanceRoles -and ($hasExternalCap -or $hasExternalScope)) {
            & $addRowError 'governance-role-external-capability-denied' "Governance-only role '$role' in binding '$bindingId' cannot be granted external capabilities or target scopes."
        }

        if ($hasExternalCap -and $agentClientId -in @('none', '-', [string][char]0x2014)) {
            & $addRowError 'invalid-uuid-format' "Binding '$bindingId' grants external capabilities and must specify a valid UUID for Agent Client ID."
        }

        $identityHash = if ($rowErrors.Count -eq 0) {
            Get-WorkerIdentityCanonicalHashLocal `
                -IdentityMode $modeInfo.effectiveMode `
                -BindingId $bindingId `
                -TenantId $tenantId `
                -AgentObjectId $agentObjectId `
                -AgentClientId $agentClientId `
                -EndpointScope $endpointScope `
                -AllowedCapabilities $capTokens `
                -TargetScopes $scopeTokens
        }
        else { '' }

        $parsedRows.Add([pscustomobject][ordered]@{
                bindingId                 = $bindingId
                role                      = $role
                memberName                = $memberName
                endpointScope             = $endpointScope
                tenantId                  = $tenantId
                agentObjectId             = $agentObjectId
                agentClientId             = $agentClientId
                blueprintId               = $blueprintId
                cloud                     = $cloud
                hostAdapter               = $hostAdapter
                allowedCapabilities       = $capTokens
                targetScopes              = $scopeTokens
                desiredRbacRoles          = $rbacRoles
                hasExternalCapabilities   = $hasExternalCap
                hasExternalScopes         = $hasExternalScope
                isPlaceholderUuid         = $isPlaceholderUuid
                sharedPrincipalViolation  = $false
                sharedPrincipalReasonCode = $null
                sharedPrincipalMessage    = $null
                identityHash              = $identityHash
                rowValid                  = ($rowErrors.Count -eq 0)
                rowErrors                 = $rowErrors.ToArray()
            })
    }

    # Cross-row principal separation check (FR-005):
    # 1. deployer must never share an Agent Object ID with read-only Azure or non-Azure roles.
    # 2. Distinct roles must not reuse the same Agent Object ID.
    $byObjectId = @{}
    foreach ($r in $parsedRows) {
        if (-not $r.rowValid) { continue }
        $oidKey = $r.agentObjectId.ToLowerInvariant()
        if ($oidKey -eq $zeroUuid -and $modeInfo.effectiveMode -cne 'strict') {
            # Still check deployer vs other roles even if placeholder UUIDs are used, unless all-zero template
        }
        if (-not $byObjectId.ContainsKey($oidKey)) {
            $byObjectId[$oidKey] = [System.Collections.Generic.List[object]]::new()
        }
        $byObjectId[$oidKey].Add($r)
    }

    foreach ($oidKey in $byObjectId.Keys) {
        $group = $byObjectId[$oidKey]
        if ($group.Count -le 1) { continue }
        $distinctRoles = @($group | ForEach-Object { $_.role } | Select-Object -Unique)
        if ($distinctRoles.Count -le 1) { continue }

        $hasDeployer = ('deployer' -cin $distinctRoles)
        $hasReadOnlyOrNonAzure = @($distinctRoles | Where-Object {
                $_ -cne 'deployer' -and (
                    $_ -cin $script:WorkerIdentityProtectedReadOnlyAzureRoles -or
                    $_ -cin $script:WorkerIdentityProtectedNonAzureRoles -or
                    $true
                )
            }).Count -gt 0

        $code = if ($hasDeployer -and $hasReadOnlyOrNonAzure) { 'shared-principal-violation' } else { 'shared-principal-violation' }
        $msg = if ($hasDeployer) {
            "Deployer binding cannot share Agent Object ID '$oidKey' with other roles ($($distinctRoles -join ', ')); least-privilege separation requires a distinct principal."
        }
        else {
            "Agent Object ID '$oidKey' is reused across distinct roles ($($distinctRoles -join ', ')); each worker role requires a distinct principal."
        }

        if ($modeInfo.effectiveMode -ceq 'strict' -or $oidKey -ne $zeroUuid) {
            foreach ($memberRow in $group) {
                $memberRow.sharedPrincipalViolation = $true
                $memberRow.sharedPrincipalReasonCode = $code
                $memberRow.sharedPrincipalMessage = $msg
            }
            $errors.Add([pscustomobject][ordered]@{
                    reasonCode = $code
                    message    = $msg
                    bindingId  = ($group | ForEach-Object { $_.bindingId }) -join ','
                    role       = ($distinctRoles -join ',')
                })
        }
    }

    [pscustomobject][ordered]@{
        identityMode     = $modeInfo.effectiveMode
        declaredMode     = $modeInfo.declaredMode
        recordedMode     = $modeInfo.declaredMode
        modeInfo         = $modeInfo
        hasBindingsTable = $true
        valid            = ($errors.Count -eq 0)
        errors           = $errors.ToArray()
        bindings         = $parsedRows.ToArray()
    }
}

function Resolve-SquadIdentityBinding {
    <#
    .SYNOPSIS
        Resolves and validates the worker identity binding for a specific role,
        member, and endpoint scope (`primary`, `alternate:<agent-name>`, or
        `connector:<binding-id>`).
    #>
    [CmdletBinding()]
    param(
        [string]$SquadRoot = '',
        [string]$TeamPath = '',
        [AllowEmptyString()][string]$TeamMarkdown = '',
        [Parameter(Mandatory)][string]$Role,
        [AllowEmptyString()][string]$MemberName = '',
        [string]$EndpointScope = 'primary',
        [string[]]$RequiredCapabilities = @(),
        [AllowEmptyString()][string]$TargetScope = '',
        [AllowNull()]$HostCapabilities = $null,
        [AllowEmptyString()][string]$RequestedIdentityMode = '',
        [AllowEmptyString()][string]$UnitId = '',
        [AllowEmptyString()][string]$PreviousIdentityBindingId = '',
        [AllowEmptyString()][string]$PreviousIdentityHash = '',
        [AllowNull()]$IdentityData = $null
    )

    $parsed = if ($null -ne $IdentityData) {
        $IdentityData
    }
    else {
        Read-SquadIdentityBindings `
            -SquadRoot $SquadRoot `
            -TeamPath $TeamPath `
            -TeamMarkdown $TeamMarkdown `
            -RequestedIdentityMode $RequestedIdentityMode
    }

    $mode = $parsed.identityMode
    $reqCaps = @(
        if ($RequiredCapabilities -and $RequiredCapabilities.Count -gt 0) {
            $RequiredCapabilities | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }
        }
        else {
            Get-SquadRoleDefaultRequiredCapabilities -Role $Role
        }
    )
    $needsExternalCap = @($reqCaps | Where-Object { $_ -cnotin @('none', 'local-only') }).Count -gt 0
    $needsExternalScope = (-not [string]::IsNullOrWhiteSpace($TargetScope) -and $TargetScope.Trim() -cne 'none')

    # Always fail closed on secret material or mode downgrade violations even if mode is off
    $fatalErrors = @($parsed.errors | Where-Object {
            $_.reasonCode -cin @(
                'secret-material-rejected',
                'invalid-identity-mode',
                'duplicate-identity-mode-header',
                'invalid-requested-identity-mode',
                'identity-mode-downgrade-denied',
                'federation-identity-mode-downgrade-denied'
            )
        })
    if ($fatalErrors.Count -gt 0) {
        $first = $fatalErrors[0]
        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $null
            role                 = $Role
            memberName           = $MemberName
            endpointScope        = $EndpointScope
            tenantId             = $null
            agentObjectId        = $null
            agentClientId        = $null
            blueprintId          = $null
            cloud                = $null
            hostAdapter          = 'none'
            allowedCapabilities  = @()
            targetScopes         = @()
            desiredRbacRoles     = @()
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $null
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = $first.reasonCode
            reason               = $first.message
        }
    }

    if ($mode -ceq 'off') {
        return [pscustomobject][ordered]@{
            identityMode         = 'off'
            status               = 'not-applicable'
            admitted             = $true
            enforcementStatus    = 'disabled'
            attestationSource    = 'none'
            bindingId            = $null
            role                 = $Role
            memberName           = $MemberName
            endpointScope        = $EndpointScope
            tenantId             = $null
            agentObjectId        = $null
            agentClientId        = $null
            blueprintId          = $null
            cloud                = $null
            hostAdapter          = 'none'
            allowedCapabilities  = @()
            targetScopes         = @()
            desiredRbacRoles     = @()
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $null
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $true
            warnings             = @()
            reasonCode           = 'identity-mode-off'
            reason               = 'Identity mode is off; legacy instruction-enforced boundary applies.'
        }
    }

    # Check table-level structural errors (missing/multiple table, invalid header, governance role external cap, duplicate IDs)
    $structuralErrors = @($parsed.errors | Where-Object {
            $_.reasonCode -cin @(
                'missing-identity-bindings-table',
                'multiple-identity-bindings-tables',
                'invalid-identity-table-header',
                'duplicate-binding-id',
                'duplicate-endpoint-scope-binding',
                'governance-role-external-capability-denied'
            )
        })
    if ($structuralErrors.Count -gt 0) {
        $first = $structuralErrors[0]
        if (-not [string]::IsNullOrWhiteSpace($PreviousIdentityBindingId) -or -not [string]::IsNullOrWhiteSpace($PreviousIdentityHash)) {
            return [pscustomobject][ordered]@{
                identityMode         = $mode
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $null
                role                 = $Role
                memberName           = $MemberName
                endpointScope        = $EndpointScope
                tenantId             = $null
                agentObjectId        = $null
                agentClientId        = $null
                blueprintId          = $null
                cloud                = $null
                hostAdapter          = 'none'
                allowedCapabilities  = @()
                targetScopes         = @()
                desiredRbacRoles     = @()
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $null
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'identity-rebind-on-retry-denied'
                reason               = "Retry/replan for role '$Role' cannot verify pinned worker identity because ## Identity Bindings is invalid ($($first.reasonCode))."
            }
        }
        if ($mode -ceq 'advisory') {
            $structWarnings = @(
                foreach ($sErr in $structuralErrors) {
                    [pscustomobject][ordered]@{
                        reasonCode = $sErr.reasonCode
                        message    = $sErr.message
                    }
                }
            )
            return [pscustomobject][ordered]@{
                identityMode         = 'advisory'
                status               = 'unbound'
                admitted             = $true
                enforcementStatus    = $(if ($EndpointScope -clike 'connector:*') { 'external-unverified' } else { 'declared-only' })
                attestationSource    = $(if ($EndpointScope -clike 'connector:*') { 'external-unverified' } else { 'declared-only (unverified offline)' })
                bindingId            = $null
                role                 = $Role
                memberName           = $MemberName
                endpointScope        = $EndpointScope
                tenantId             = $null
                agentObjectId        = $null
                agentClientId        = $null
                blueprintId          = $null
                cloud                = $null
                hostAdapter          = 'none'
                allowedCapabilities  = @()
                targetScopes         = @()
                desiredRbacRoles     = @()
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $null
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $true
                warnings             = $structWarnings
                reasonCode           = $first.reasonCode
                reason               = $first.message
            }
        }
        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $null
            role                 = $Role
            memberName           = $MemberName
            endpointScope        = $EndpointScope
            tenantId             = $null
            agentObjectId        = $null
            agentClientId        = $null
            blueprintId          = $null
            cloud                = $null
            hostAdapter          = 'none'
            allowedCapabilities  = @()
            targetScopes         = @()
            desiredRbacRoles     = @()
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $null
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = $first.reasonCode
            reason               = $first.message
        }
    }

    # Locate matching row for (Role, MemberName, EndpointScope) without falling back from alternate/connector to primary (FR-006)
    $candidates = @(
        foreach ($row in $parsed.bindings) {
            if ($row.role -cne $Role) { continue }
            if ($EndpointScope -clike 'alternate:*' -and $row.endpointScope -clike 'alternate:*') {
                $rowAltNorm = ($row.endpointScope -replace '[\s_]+', '-').ToLowerInvariant()
                $reqAltNorm = ($EndpointScope -replace '[\s_]+', '-').ToLowerInvariant()
                if ($rowAltNorm -cne $reqAltNorm) { continue }
            }
            elseif ($row.endpointScope -cne $EndpointScope) {
                continue
            }
            if (-not [string]::IsNullOrWhiteSpace($MemberName) -and
                $row.memberName -cne $MemberName) {
                continue
            }
            $row
        }
    )

    if ($candidates.Count -eq 0) {
        if (-not [string]::IsNullOrWhiteSpace($PreviousIdentityBindingId) -or -not [string]::IsNullOrWhiteSpace($PreviousIdentityHash)) {
            return [pscustomobject][ordered]@{
                identityMode         = $mode
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $null
                role                 = $Role
                memberName           = $MemberName
                endpointScope        = $EndpointScope
                tenantId             = $null
                agentObjectId        = $null
                agentClientId        = $null
                blueprintId          = $null
                cloud                = $null
                hostAdapter          = 'none'
                allowedCapabilities  = @()
                targetScopes         = @()
                desiredRbacRoles     = @()
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $null
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'identity-rebind-on-retry-denied'
                reason               = "Retry/replan for role '$Role' lost previously pinned worker identity binding '$PreviousIdentityBindingId'."
            }
        }
        $missingCode = if ($EndpointScope -clike 'alternate:*') {
            'missing-alternate-identity-binding'
        }
        elseif ($EndpointScope -clike 'connector:*') {
            'missing-connector-identity-binding'
        }
        else {
            'missing-worker-identity-binding'
        }
        $missingMsg = switch ($missingCode) {
            'missing-alternate-identity-binding' { "No ## Identity Bindings row matches Alternate endpoint '$EndpointScope' for role '$Role'; Alternate agents never inherit a primary binding." }
            'missing-connector-identity-binding' { "No ## Identity Bindings row matches Connector endpoint '$EndpointScope' for role '$Role'; connectors never inherit an internal primary binding." }
            default { "No ## Identity Bindings row matches role '$Role' (member '$MemberName', endpoint '$EndpointScope')." }
        }

        if ($mode -ceq 'advisory') {
            $advisoryReasonCode = if ($EndpointScope -ceq 'primary') { 'missing-identity-binding-advisory' } else { $missingCode }
            return [pscustomobject][ordered]@{
                identityMode         = 'advisory'
                status               = 'unbound'
                admitted             = $true
                enforcementStatus    = $(if ($EndpointScope -clike 'connector:*') { 'external-unverified' } else { 'declared-only' })
                attestationSource    = $(if ($EndpointScope -clike 'connector:*') { 'external-unverified' } else { 'declared-only (unverified offline)' })
                bindingId            = $null
                role                 = $Role
                memberName           = $MemberName
                endpointScope        = $EndpointScope
                tenantId             = $null
                agentObjectId        = $null
                agentClientId        = $null
                blueprintId          = $null
                cloud                = $null
                hostAdapter          = 'none'
                allowedCapabilities  = @()
                targetScopes         = @()
                desiredRbacRoles     = @()
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $null
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $true
                warnings             = @([pscustomobject][ordered]@{ reasonCode = $advisoryReasonCode; message = $missingMsg })
                reasonCode           = $advisoryReasonCode
                reason               = $missingMsg
            }
        }

        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $null
            role                 = $Role
            memberName           = $MemberName
            endpointScope        = $EndpointScope
            tenantId             = $null
            agentObjectId        = $null
            agentClientId        = $null
            blueprintId          = $null
            cloud                = $null
            hostAdapter          = 'none'
            allowedCapabilities  = @()
            targetScopes         = @()
            desiredRbacRoles     = @()
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $null
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = $missingCode
            reason               = $missingMsg
        }
    }

    $row = $candidates[0]

    # Check retry/replan identity invariance first (FR-007)
    if (-not [string]::IsNullOrWhiteSpace($PreviousIdentityBindingId) -and $row.bindingId -cne $PreviousIdentityBindingId.Trim()) {
        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $row.bindingId
            role                 = $row.role
            memberName           = $row.memberName
            endpointScope        = $row.endpointScope
            tenantId             = $row.tenantId
            agentObjectId        = $row.agentObjectId
            agentClientId        = $row.agentClientId
            blueprintId          = $row.blueprintId
            cloud                = $row.cloud
            hostAdapter          = $row.hostAdapter
            allowedCapabilities  = $row.allowedCapabilities
            targetScopes         = $row.targetScopes
            desiredRbacRoles     = $row.desiredRbacRoles
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $row.identityHash
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = 'identity-rebind-on-retry-denied'
            reason               = "Retry/replan for role '$Role' attempted to switch worker identity binding from '$PreviousIdentityBindingId' to '$($row.bindingId)'."
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($PreviousIdentityHash) -and $row.identityHash -cne $PreviousIdentityHash.Trim().ToLowerInvariant()) {
        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $row.bindingId
            role                 = $row.role
            memberName           = $row.memberName
            endpointScope        = $row.endpointScope
            tenantId             = $row.tenantId
            agentObjectId        = $row.agentObjectId
            agentClientId        = $row.agentClientId
            blueprintId          = $row.blueprintId
            cloud                = $row.cloud
            hostAdapter          = $row.hostAdapter
            allowedCapabilities  = $row.allowedCapabilities
            targetScopes         = $row.targetScopes
            desiredRbacRoles     = $row.desiredRbacRoles
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $row.identityHash
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = 'identity-rebind-on-retry-denied'
            reason               = "Retry/replan for role '$Role' detected a modified identity hash for binding '$($row.bindingId)'."
        }
    }

    if (-not $row.rowValid) {
        $firstErr = $row.rowErrors[0]
        if ($mode -ceq 'advisory') {
            $rowWarnings = @(
                foreach ($rErr in $row.rowErrors) {
                    [pscustomobject][ordered]@{
                        reasonCode = $rErr.reasonCode
                        message    = $rErr.message
                    }
                }
            )
            return [pscustomobject][ordered]@{
                identityMode         = 'advisory'
                status               = 'unbound'
                admitted             = $true
                enforcementStatus    = $(if ($EndpointScope -clike 'connector:*') { 'external-unverified' } else { 'declared-only' })
                attestationSource    = $(if ($EndpointScope -clike 'connector:*') { 'external-unverified' } else { 'declared-only (unverified offline)' })
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $null
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $true
                warnings             = $rowWarnings
                reasonCode           = $firstErr.reasonCode
                reason               = $firstErr.message
            }
        }
        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $row.bindingId
            role                 = $row.role
            memberName           = $row.memberName
            endpointScope        = $row.endpointScope
            tenantId             = $row.tenantId
            agentObjectId        = $row.agentObjectId
            agentClientId        = $row.agentClientId
            blueprintId          = $row.blueprintId
            cloud                = $row.cloud
            hostAdapter          = $row.hostAdapter
            allowedCapabilities  = $row.allowedCapabilities
            targetScopes         = $row.targetScopes
            desiredRbacRoles     = $row.desiredRbacRoles
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $null
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = $firstErr.reasonCode
            reason               = $firstErr.message
        }
    }

    # Check placeholder UUID in strict mode (COND-RAI-05)
    if ($mode -ceq 'strict' -and $row.isPlaceholderUuid) {
        return [pscustomobject][ordered]@{
            identityMode         = $mode
            status               = 'blocked'
            admitted             = $false
            enforcementStatus    = 'blocked'
            attestationSource    = 'none'
            bindingId            = $row.bindingId
            role                 = $row.role
            memberName           = $row.memberName
            endpointScope        = $row.endpointScope
            tenantId             = $row.tenantId
            agentObjectId        = $row.agentObjectId
            agentClientId        = $row.agentClientId
            blueprintId          = $row.blueprintId
            cloud                = $row.cloud
            hostAdapter          = $row.hostAdapter
            allowedCapabilities  = $row.allowedCapabilities
            targetScopes         = $row.targetScopes
            desiredRbacRoles     = $row.desiredRbacRoles
            requiredCapabilities = $reqCaps
            targetScope          = $TargetScope
            identityHash         = $row.identityHash
            isolationKey         = $null
            binding              = $null
            fallbackAllowed      = $false
            warnings             = @()
            reasonCode           = 'placeholder-uuid-forbidden-in-strict-mode'
            reason               = "Binding '$($row.bindingId)' uses all-zero placeholder UUIDs (00000000-0000-0000-0000-000000000000), which are forbidden in strict mode."
        }
    }

    $advisoryWarnings = [System.Collections.Generic.List[object]]::new()

    # Check shared principal violation (FR-005)
    if ($row.sharedPrincipalViolation) {
        if ($mode -ceq 'advisory') {
            $advisoryWarnings.Add([pscustomobject][ordered]@{
                    reasonCode = $row.sharedPrincipalReasonCode
                    message    = $row.sharedPrincipalMessage
                })
        }
        else {
            return [pscustomobject][ordered]@{
                identityMode         = $mode
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $row.identityHash
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = $row.sharedPrincipalReasonCode
                reason               = $row.sharedPrincipalMessage
            }
        }
    }

    # Check required capabilities against row's Allowed Capabilities (FR-002)
    foreach ($reqCap in $reqCaps) {
        if ($reqCap -cin @('none', 'local-only')) { continue }
        $capSatisfied = ($reqCap -cin $row.allowedCapabilities)
        if (-not $capSatisfied -and $row.endpointScope -clike 'connector:*') {
            if ($reqCap -ceq 'connector:invoke' -and $row.endpointScope -cin $row.allowedCapabilities) {
                $capSatisfied = $true
            }
            elseif ($reqCap -ceq $row.endpointScope -and 'connector:invoke' -cin $row.allowedCapabilities) {
                $capSatisfied = $true
            }
        }
        if (-not $capSatisfied) {
            $capMsg = "Required capability '$reqCap' is not granted in Allowed Capabilities ($($row.allowedCapabilities -join ', ')) for binding '$($row.bindingId)'."
            if ($mode -ceq 'advisory') {
                $advisoryWarnings.Add([pscustomobject][ordered]@{
                        reasonCode = 'capability-not-allowed-for-worker'
                        message    = $capMsg
                    })
            }
            else {
                return [pscustomobject][ordered]@{
                    identityMode         = $mode
                    status               = 'blocked'
                    admitted             = $false
                    enforcementStatus    = 'blocked'
                    attestationSource    = 'none'
                    bindingId            = $row.bindingId
                    role                 = $row.role
                    memberName           = $row.memberName
                    endpointScope        = $row.endpointScope
                    tenantId             = $row.tenantId
                    agentObjectId        = $row.agentObjectId
                    agentClientId        = $row.agentClientId
                    blueprintId          = $row.blueprintId
                    cloud                = $row.cloud
                    hostAdapter          = $row.hostAdapter
                    allowedCapabilities  = $row.allowedCapabilities
                    targetScopes         = $row.targetScopes
                    desiredRbacRoles     = $row.desiredRbacRoles
                    requiredCapabilities = $reqCaps
                    targetScope          = $TargetScope
                    identityHash         = $row.identityHash
                    isolationKey         = $null
                    binding              = $null
                    fallbackAllowed      = $false
                    warnings             = @()
                    reasonCode           = 'capability-not-allowed-for-worker'
                    reason               = $capMsg
                }
            }
        }
    }

    # Check TargetScope prefix containment when TargetScope is specified
    if ($needsExternalScope -and -not (Test-WorkerIdentityScopeCoveredLocal -RequestedScope $TargetScope -AllowedScopes $row.targetScopes)) {
        $scopeMsg = "Requested target scope '$TargetScope' is outside Target Scopes ($($row.targetScopes -join '; ')) for binding '$($row.bindingId)'."
        if ($mode -ceq 'advisory') {
            $advisoryWarnings.Add([pscustomobject][ordered]@{
                    reasonCode = 'scope-not-allowed-for-worker'
                    message    = $scopeMsg
                })
        }
        else {
            return [pscustomobject][ordered]@{
                identityMode         = $mode
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $row.identityHash
                isolationKey         = $null
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'scope-not-allowed-for-worker'
                reason               = $scopeMsg
            }
        }
    }

    $isolationKey = if (-not [string]::IsNullOrWhiteSpace($UnitId)) {
        "$($row.tenantId.ToLowerInvariant()):$($row.agentObjectId.ToLowerInvariant()):$($row.bindingId):$($UnitId.Trim())"
    }
    else {
        "$($row.bindingId):$($row.agentObjectId.ToLowerInvariant())"
    }

    # Evaluate host capability attestation in advisory vs strict mode (FR-004, COND-SEC-01, COND-RAI-02)
    $workerHostCap = $null
    if ($null -ne $HostCapabilities) {
        if ($HostCapabilities -is [System.Collections.IDictionary] -and $HostCapabilities.Contains('workerIdentity')) {
            $workerHostCap = $HostCapabilities['workerIdentity']
        }
        elseif ($HostCapabilities.PSObject.Properties['workerIdentity']) {
            $workerHostCap = $HostCapabilities.workerIdentity
        }
        elseif (($HostCapabilities -is [System.Collections.IDictionary] -and $HostCapabilities.Contains('supported')) -or
            $HostCapabilities.PSObject.Properties['supported']) {
            $workerHostCap = $HostCapabilities
        }
    }

    $hostSupported = $false
    $hostEnforcement = ''
    $hostAdapters = @()
    $hostTransports = $null
    $hostTenantId = ''
    $hostCloud = ''
    if ($null -ne $workerHostCap) {
        $supVal = if ($workerHostCap -is [System.Collections.IDictionary]) { $workerHostCap['supported'] } else { $workerHostCap.supported }
        if ($supVal -is [bool]) { $hostSupported = $supVal }
        $enfVal = if ($workerHostCap -is [System.Collections.IDictionary]) {
            if ($workerHostCap.Contains('enforcement')) { $workerHostCap['enforcement'] } else { 'host-attested' }
        }
        elseif ($workerHostCap.PSObject.Properties['enforcement']) {
            $workerHostCap.enforcement
        }
        else {
            'host-attested'
        }
        if ($null -ne $enfVal) { $hostEnforcement = ([string]$enfVal).Trim() }
        $adpSingle = if ($workerHostCap -is [System.Collections.IDictionary]) { $workerHostCap['adapter'] } elseif ($workerHostCap.PSObject.Properties['adapter']) { $workerHostCap.adapter } else { $null }
        $adpList = if ($workerHostCap -is [System.Collections.IDictionary]) { $workerHostCap['supportedAdapters'] } elseif ($workerHostCap.PSObject.Properties['supportedAdapters']) { $workerHostCap.supportedAdapters } else { $null }
        if ($null -ne $adpSingle -and -not [string]::IsNullOrWhiteSpace([string]$adpSingle)) {
            $hostAdapters += ([string]$adpSingle).Trim()
        }
        if ($null -ne $adpList) {
            $hostAdapters += @($adpList | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        }
        $hasVerifiedTransports = ($workerHostCap -is [System.Collections.IDictionary] -and $workerHostCap.Contains('verifiedTransports')) -or
            ($workerHostCap -isnot [System.Collections.IDictionary] -and $null -ne $workerHostCap.PSObject.Properties['verifiedTransports'])
        if ($hasVerifiedTransports) {
            $rawTransports = if ($workerHostCap -is [System.Collections.IDictionary]) { $workerHostCap['verifiedTransports'] } else { $workerHostCap.verifiedTransports }
            $hostTransports = @($rawTransports | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        }
        $tidVal = if ($workerHostCap -is [System.Collections.IDictionary]) { $workerHostCap['tenantId'] } elseif ($workerHostCap.PSObject.Properties['tenantId']) { $workerHostCap.tenantId } else { $null }
        if ($null -ne $tidVal) { $hostTenantId = ([string]$tidVal).Trim() }
        $cldVal = if ($workerHostCap -is [System.Collections.IDictionary]) { $workerHostCap['cloud'] } elseif ($workerHostCap.PSObject.Properties['cloud']) { $workerHostCap.cloud } else { $null }
        if ($null -ne $cldVal) { $hostCloud = ([string]$cldVal).Trim() }
    }

    $requiresBrokerAttestation = ($row.hasExternalCapabilities -or $row.hasExternalScopes -or $needsExternalCap -or $needsExternalScope -or $EndpointScope -clike 'connector:*')

    if ($mode -ceq 'strict') {
        if (-not $hostSupported -or $hostEnforcement -cne 'host-attested' -or ($null -ne $hostTransports -and $hostTransports.Count -eq 0)) {
            return [pscustomobject][ordered]@{
                identityMode         = 'strict'
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $row.identityHash
                isolationKey         = $isolationKey
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'unsupported-host-worker-identity'
                reason               = "Identity mode is 'strict' and binding '$($row.bindingId)' requires host capability attestation, but hostCapabilities.workerIdentity.supported is not true with enforcement='host-attested'."
            }
        }
        if (($requiresBrokerAttestation -and $row.hostAdapter -ceq 'none') -or ($hostAdapters.Count -gt 0 -and $row.hostAdapter -cnotin $hostAdapters)) {
            return [pscustomobject][ordered]@{
                identityMode         = 'strict'
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $row.identityHash
                isolationKey         = $isolationKey
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'unsupported-host-worker-identity'
                reason               = "Binding '$($row.bindingId)' requires Host Adapter '$($row.hostAdapter)', which is not supported by the current host ($($hostAdapters -join ', '))."
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($hostTenantId) -and -not $row.tenantId.Equals($hostTenantId, [StringComparison]::OrdinalIgnoreCase)) {
            return [pscustomobject][ordered]@{
                identityMode         = 'strict'
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $row.identityHash
                isolationKey         = $isolationKey
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'tenant-or-cloud-mismatch'
                reason               = "Binding '$($row.bindingId)' Tenant ID '$($row.tenantId)' does not match host tenant '$hostTenantId'."
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($hostCloud) -and $row.cloud -cne $hostCloud) {
            return [pscustomobject][ordered]@{
                identityMode         = 'strict'
                status               = 'blocked'
                admitted             = $false
                enforcementStatus    = 'blocked'
                attestationSource    = 'none'
                bindingId            = $row.bindingId
                role                 = $row.role
                memberName           = $row.memberName
                endpointScope        = $row.endpointScope
                tenantId             = $row.tenantId
                agentObjectId        = $row.agentObjectId
                agentClientId        = $row.agentClientId
                blueprintId          = $row.blueprintId
                cloud                = $row.cloud
                hostAdapter          = $row.hostAdapter
                allowedCapabilities  = $row.allowedCapabilities
                targetScopes         = $row.targetScopes
                desiredRbacRoles     = $row.desiredRbacRoles
                requiredCapabilities = $reqCaps
                targetScope          = $TargetScope
                identityHash         = $row.identityHash
                isolationKey         = $isolationKey
                binding              = $null
                fallbackAllowed      = $false
                warnings             = @()
                reasonCode           = 'tenant-or-cloud-mismatch'
                reason               = "Binding '$($row.bindingId)' Cloud '$($row.cloud)' does not match host cloud '$hostCloud'."
            }
        }
    }

    $isHostAttested = (
        $hostSupported -and
        $hostEnforcement -ceq 'host-attested' -and
        ($row.hostAdapter -cne 'none' -or -not $requiresBrokerAttestation) -and
        ($hostAdapters.Count -eq 0 -or $row.hostAdapter -cin $hostAdapters) -and
        ([string]::IsNullOrWhiteSpace($hostTenantId) -or $row.tenantId.Equals($hostTenantId, [StringComparison]::OrdinalIgnoreCase)) -and
        ([string]::IsNullOrWhiteSpace($hostCloud) -or $row.cloud -ceq $hostCloud)
    )

    if ($mode -ceq 'advisory') {
        if (-not [string]::IsNullOrWhiteSpace($hostTenantId) -and -not $row.tenantId.Equals($hostTenantId, [StringComparison]::OrdinalIgnoreCase)) {
            $advisoryWarnings.Add([pscustomobject][ordered]@{
                    reasonCode = 'tenant-or-cloud-mismatch'
                    message    = "Binding '$($row.bindingId)' Tenant ID '$($row.tenantId)' does not match host tenant '$hostTenantId'."
                })
        }
        elseif (-not [string]::IsNullOrWhiteSpace($hostCloud) -and $row.cloud -cne $hostCloud) {
            $advisoryWarnings.Add([pscustomobject][ordered]@{
                    reasonCode = 'tenant-or-cloud-mismatch'
                    message    = "Binding '$($row.bindingId)' Cloud '$($row.cloud)' does not match host cloud '$hostCloud'."
                })
        }
        if (-not $isHostAttested) {
            $advisoryWarnings.Add([pscustomobject][ordered]@{
                    reasonCode = 'advisory-unattested-host'
                    message    = "Binding '$($row.bindingId)' is active in advisory mode without host-attested worker identity isolation."
                })
        }
    }

    $enforcementStatus = if ($isHostAttested) { 'host-attested' } else { 'declared-only' }

    $attestationSource = if ($EndpointScope -clike 'connector:*') {
        'external-unverified'
    }
    elseif ($isHostAttested) {
        'caller-supplied-adapter-metadata (unverified offline)'
    }
    else {
        'declared-only (unverified offline)'
    }

    $nonAttestationWarnings = @($advisoryWarnings | Where-Object { $_.reasonCode -cne 'advisory-unattested-host' })
    $resolvedReasonCode = if ($nonAttestationWarnings.Count -gt 0) { [string]$nonAttestationWarnings[0].reasonCode } else { 'worker-identity-resolved' }
    $resolvedReason = if ($nonAttestationWarnings.Count -gt 0) { [string]$nonAttestationWarnings[0].message } else { "Resolved worker identity binding '$($row.bindingId)' ($enforcementStatus)." }

    [pscustomobject][ordered]@{
        identityMode         = $mode
        status               = 'bound'
        admitted             = $true
        enforcementStatus    = $enforcementStatus
        attestationSource    = $attestationSource
        bindingId            = $row.bindingId
        role                 = $row.role
        memberName           = $row.memberName
        endpointScope        = $row.endpointScope
        tenantId             = $row.tenantId
        agentObjectId        = $row.agentObjectId
        agentClientId        = $row.agentClientId
        blueprintId          = $row.blueprintId
        cloud                = $row.cloud
        hostAdapter          = $row.hostAdapter
        allowedCapabilities  = $row.allowedCapabilities
        targetScopes         = $row.targetScopes
        desiredRbacRoles     = $row.desiredRbacRoles
        requiredCapabilities = $reqCaps
        targetScope          = $TargetScope
        identityHash         = $row.identityHash
        isolationKey         = $isolationKey
        fallbackAllowed      = ($mode -cne 'strict')
        warnings             = @($advisoryWarnings)
        binding              = [pscustomobject][ordered]@{
            bindingId           = $row.bindingId
            role                = $row.role
            memberName          = $row.memberName
            endpointScope       = $row.endpointScope
            tenantId            = $row.tenantId
            agentObjectId       = $row.agentObjectId
            agentClientId       = $row.agentClientId
            blueprintId         = $row.blueprintId
            cloud               = $row.cloud
            hostAdapter         = $row.hostAdapter
            allowedCapabilities = $row.allowedCapabilities
            targetScopes        = $row.targetScopes
            desiredRbacRoles    = $row.desiredRbacRoles
            identityHash        = $row.identityHash
            isolationKey        = $isolationKey
        }
        reasonCode           = $resolvedReasonCode
        reason               = $resolvedReason
    }
}

if ($PSCmdlet.ParameterSetName -eq 'Run') {
    if ([string]::IsNullOrWhiteSpace($InputPath) -and [string]::IsNullOrWhiteSpace($InputJson)) {
        throw 'Supply -InputPath or -InputJson when invoking Resolve-SquadIdentityBinding.ps1 with -Operation.'
    }
    $rawInput = if (-not [string]::IsNullOrWhiteSpace($InputPath)) {
        [System.IO.File]::ReadAllText($InputPath)
    }
    else {
        $InputJson
    }
    $payload = $rawInput | ConvertFrom-Json -AsHashtable
    $squadRootVal = if ($payload.ContainsKey('squadRoot')) { [string]$payload['squadRoot'] } else { '' }
    $teamPathVal = if ($payload.ContainsKey('teamPath')) { [string]$payload['teamPath'] } else { '' }
    $teamMdVal = if ($payload.ContainsKey('teamMarkdown')) { [string]$payload['teamMarkdown'] } else { '' }
    $reqModeVal = if ($payload.ContainsKey('requestedIdentityMode')) { [string]$payload['requestedIdentityMode'] } else { '' }

    switch ($Operation) {
        'get-identity-mode' {
            $res = Get-SquadIdentityMode -SquadRoot $squadRootVal -TeamPath $teamPathVal -TeamMarkdown $teamMdVal -RequestedIdentityMode $reqModeVal
            $res | ConvertTo-Json -Depth 10
        }
        'validate-team-bindings' {
            $res = Read-SquadIdentityBindings -SquadRoot $squadRootVal -TeamPath $teamPathVal -TeamMarkdown $teamMdVal -RequestedIdentityMode $reqModeVal
            $res | ConvertTo-Json -Depth 10
        }
        'resolve-binding' {
            $roleVal = if ($payload.ContainsKey('role')) { [string]$payload['role'] } else { throw "resolve-binding requires 'role'." }
            $memberVal = if ($payload.ContainsKey('memberName')) { [string]$payload['memberName'] } else { '' }
            $epScopeVal = if ($payload.ContainsKey('endpointScope')) { [string]$payload['endpointScope'] } else { 'primary' }
            $reqCapsVal = if ($payload.ContainsKey('requiredCapabilities') -and $null -ne $payload['requiredCapabilities']) { @($payload['requiredCapabilities'] | ForEach-Object { [string]$_ }) } else { @() }
            $targetScopeVal = if ($payload.ContainsKey('targetScope')) { [string]$payload['targetScope'] } else { '' }
            $hostCapVal = if ($payload.ContainsKey('hostCapabilities')) { $payload['hostCapabilities'] } else { $null }
            $unitIdVal = if ($payload.ContainsKey('unitId')) { [string]$payload['unitId'] } else { '' }
            $prevIdVal = if ($payload.ContainsKey('previousIdentityBindingId')) { [string]$payload['previousIdentityBindingId'] } else { '' }
            $prevHashVal = if ($payload.ContainsKey('previousIdentityHash')) { [string]$payload['previousIdentityHash'] } else { '' }

            $res = Resolve-SquadIdentityBinding `
                -SquadRoot $squadRootVal `
                -TeamPath $teamPathVal `
                -TeamMarkdown $teamMdVal `
                -Role $roleVal `
                -MemberName $memberVal `
                -EndpointScope $epScopeVal `
                -RequiredCapabilities $reqCapsVal `
                -TargetScope $targetScopeVal `
                -HostCapabilities $hostCapVal `
                -RequestedIdentityMode $reqModeVal `
                -UnitId $unitIdVal `
                -PreviousIdentityBindingId $prevIdVal `
                -PreviousIdentityHash $prevHashVal
            $res | ConvertTo-Json -Depth 10
        }
    }
}
