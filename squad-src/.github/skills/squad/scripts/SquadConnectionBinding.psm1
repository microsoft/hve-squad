# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

Set-StrictMode -Version Latest

$script:ConnectionTreeLockOwners = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

if (-not ('Squad.ConnectionJson' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
using System.Text.Json;

namespace Squad
{
    public static class ConnectionJson
    {
        public static string RejectDuplicateProperties(byte[] bytes)
        {
            var reader = new Utf8JsonReader(bytes, new JsonReaderOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow,
                MaxDepth = 64
            });
            var objects = new Stack<HashSet<string>>();

            while (reader.Read())
            {
                switch (reader.TokenType)
                {
                    case JsonTokenType.StartObject:
                        objects.Push(new HashSet<string>(StringComparer.Ordinal));
                        break;
                    case JsonTokenType.PropertyName:
                        if (objects.Count == 0 || !objects.Peek().Add(reader.GetString()))
                        {
                            return "duplicate-json-property:" + reader.GetString();
                        }
                        break;
                    case JsonTokenType.EndObject:
                        if (objects.Count == 0)
                        {
                            return "malformed-json";
                        }
                        objects.Pop();
                        break;
                }
            }
            return null;
        }

        public static string ValidateUtf8(byte[] bytes)
        {
            try
            {
                new UTF8Encoding(false, true).GetString(bytes);
                return null;
            }
            catch (DecoderFallbackException)
            {
                return "invalid-utf8";
            }
        }
    }
}
'@ -Language CSharp
}

$script:ConnectionSchemaVersion = '1.0'
$script:ValidConnectionScopes = @('workspace', 'squad', 'member')
$script:ValidConnectionProviders = @(
    'azure-devops',
    'github',
    'jira',
    'azure',
    'webhook',
    'custom-connector',
    'generic-mcp',
    'reference-mock'
)
$script:ValidConnectionOperations = @('read', 'write', 'approve', 'notify', 'diagnose')
$script:MutatingConnectionOperations = @('write', 'approve', 'notify')
$script:ValidIsolationModes = @('strict', 'legacy-single-target')
$script:ValidBindingStatuses = @('active', 'pending-connection-binding-298', 'target-specific-pending-298')
$script:PendingBindingStatuses = @('pending-connection-binding-298', 'target-specific-pending-298')
$script:ValidOverrideSources = @('interactive', 'workflow', 'unattended-data')
$script:TrustedOverrideSources = @('interactive', 'workflow')
$script:ArtifactKinds = @('learning', 'global-learning', 'project-history')
$script:ArtifactOperations = @('read', 'query', 'propose', 'write', 'capability')

$script:CapabilityToProviderMap = @{
    'azure-devops'     = 'azure-devops'
    'ado'              = 'azure-devops'
    'ado-mcp'          = 'azure-devops'
    'work-items'       = 'azure-devops'
    'github'           = 'github'
    'github-mcp'       = 'github'
    'github-approval'  = 'github'
    'jira'             = 'jira'
    'azure'            = 'azure'
    'azure-resource'   = 'azure'
    'azure-deploy'     = 'azure'
    'webhook'          = 'webhook'
    'notify'           = 'webhook'
    'custom-connector' = 'custom-connector'
    'generic-mcp'      = 'generic-mcp'
    'mcp'              = 'generic-mcp'
    'reference-mock'   = 'reference-mock'
}

$script:RoleToDefaultProviderMap = @{
    'ado-backlog-executor'    = 'azure-devops'
    'github-backlog-executor' = 'github'
    'jira-backlog-executor'   = 'jira'
    'deployer'                = 'azure'
    'squad-deployer'          = 'azure'
    'asbuilt-author'          = 'azure'
    'squad-asbuilt-author'    = 'azure'
    'azure-diagnose'          = 'azure'
    'squad-azure-diagnose'    = 'azure'
}

$script:SecretDetectionRules = @(
    @{ Name = 'auth-header'; Pattern = '(?i)\b(?:Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}' }
    @{ Name = 'ado-pat'; Pattern = '(?i)\bazdopat[A-Za-z0-9]{10,}\b' }
    @{ Name = 'github-pat'; Pattern = '\b(?:ghp_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{16,}|gho_[A-Za-z0-9]{16,}|ghs_[A-Za-z0-9]{16,}|ghu_[A-Za-z0-9]{16,})\b' }
    @{ Name = 'gitlab-pat'; Pattern = '\bglpat-[A-Za-z0-9_-]{10,}\b' }
    @{ Name = 'slack-token'; Pattern = '\bxox[baprs]-[A-Za-z0-9-]{10,}\b' }
    @{ Name = 'atlassian-token'; Pattern = '\bATATT3xFfGF0[A-Za-z0-9_-]{10,}\b' }
    @{ Name = 'jwt-token'; Pattern = '\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}\b' }
    @{ Name = 'url-userinfo'; Pattern = '(?i)\b[a-z][a-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@' }
    @{ Name = 'private-key'; Pattern = '-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----' }
    @{ Name = 'connection-string-secret'; Pattern = '(?i)\b(?:AccountKey|SharedAccessSignature|SharedAccessKey|ClientSecret|Password|ApiKey|SecretKey|AccessToken|PersonalAccessToken)\s*=\s*[^\s;]{4,}' }
    @{ Name = 'command-substitution'; Pattern = '(?:\$\([^)]+\)|`[^`\r\n]+`)' }
)

$script:ProviderTargetSchemas = @{
    'azure-devops' = @{
        Required = @('organization', 'project')
        Optional = @('tenant', 'repository')
        Patterns = @{
            organization = '^[A-Za-z0-9][A-Za-z0-9-]{0,62}$'
            project      = '^[^/\\:\x00-\x1F]{1,64}$'
            tenant       = '^[A-Za-z0-9._-]{1,128}$'
            repository   = '^[^/\\:\x00-\x1F]{1,128}$'
        }
    }
    'github' = @{
        Required = @('host', 'account', 'repository', 'purpose')
        Optional = @()
        Patterns = @{
            host       = '^[A-Za-z0-9.-]{1,128}$'
            account    = '^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$'
            repository = '^[A-Za-z0-9._-]{1,100}$'
            purpose    = '^(?:work|approval)$'
        }
    }
    'jira' = @{
        Required = @('site', 'projectKey')
        Optional = @('account')
        Patterns = @{
            site       = '^[A-Za-z0-9.-]{1,128}$'
            projectKey = '^[A-Z][A-Z0-9_]{1,31}$'
            account    = '^[A-Za-z0-9._:@-]{1,128}$'
        }
    }
    'azure' = @{
        Required = @('tenantId', 'subscriptionId')
        Optional = @('resourceGroup', 'environment')
        Patterns = @{
            tenantId       = '^[A-Za-z0-9._-]{1,128}$'
            subscriptionId = '^[A-Za-z0-9._-]{1,128}$'
            resourceGroup  = '^[A-Za-z0-9._()-]{1,90}$'
            environment    = '^[A-Za-z0-9._-]{1,64}$'
        }
    }
    'webhook' = @{
        Required = @('endpointHost', 'channelId', 'purpose')
        Optional = @()
        Patterns = @{
            endpointHost = '^[A-Za-z0-9.-]{1,128}$'
            channelId    = '^[A-Za-z0-9._:-]{1,128}$'
            purpose      = '^notify$'
        }
    }
    'custom-connector' = @{
        Required = @('connectorId', 'endpointNamespace', 'targetId')
        Optional = @()
        Patterns = @{
            connectorId       = '^[a-z0-9]+(?:-[a-z0-9]+)*$'
            endpointNamespace = '^[A-Za-z0-9._:-]{1,128}$'
            targetId          = '^[A-Za-z0-9._:/-]{1,128}$'
        }
    }
    'generic-mcp' = @{
        Required = @('serverName', 'endpointNamespace', 'targetScope')
        Optional = @('resourceId')
        Patterns = @{
            serverName        = '^[A-Za-z0-9._:-]{1,128}$'
            endpointNamespace = '^[A-Za-z0-9._:-]{1,128}$'
            targetScope       = '^[A-Za-z0-9._:/-]{1,128}$'
            resourceId        = '^[A-Za-z0-9._:/-]{1,128}$'
        }
    }
    'reference-mock' = @{
        Required = @('namespace', 'targetId')
        Optional = @('tenant')
        Patterns = @{
            namespace = '^[A-Za-z0-9._:-]{1,128}$'
            targetId  = '^[A-Za-z0-9._:/-]{1,128}$'
            tenant    = '^[A-Za-z0-9._-]{1,128}$'
        }
    }
}

function Get-SquadConnectionSha256 {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Text')]
        [AllowEmptyString()]
        [string]$Text,

        [Parameter(Mandatory, ParameterSetName = 'Bytes')]
        [byte[]]$Bytes,

        [switch]$BareHex
    )

    $inputBytes = if ($PSCmdlet.ParameterSetName -eq 'Bytes') {
        $Bytes
    }
    else {
        [System.Text.UTF8Encoding]::new($false).GetBytes($Text)
    }
    $hex = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($inputBytes)).ToLowerInvariant()
    if ($BareHex) {
        return $hex
    }
    return "sha256:$hex"
}

function ConvertTo-SquadConnectionCanonicalNode {
    [CmdletBinding()]
    param(
        [AllowNull()]
        $Value
    )

    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $ordered = [ordered]@{}
        $keys = [string[]]@($Value.Keys | ForEach-Object { [string]$_ })
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        foreach ($key in $keys) {
            $ordered[$key] = ConvertTo-SquadConnectionCanonicalNode -Value $Value[$key]
        }
        return $ordered
    }
    if ($Value -is [pscustomobject]) {
        $ordered = [ordered]@{}
        $keys = [string[]]@($Value.PSObject.Properties | ForEach-Object { [string]$_.Name })
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        foreach ($key in $keys) {
            $ordered[$key] = ConvertTo-SquadConnectionCanonicalNode -Value $Value.$key
        }
        return $ordered
    }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string] -and $Value -isnot [byte[]]) {
        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $Value) {
            $items.Add((ConvertTo-SquadConnectionCanonicalNode -Value $item))
        }
        return ,$items.ToArray()
    }
    return $Value
}

function ConvertTo-SquadConnectionCanonicalJson {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        $Value
    )

    $node = ConvertTo-SquadConnectionCanonicalNode -Value $Value
    return (ConvertTo-Json -InputObject $node -Depth 32 -Compress)
}

function Test-SquadConnectionSecretContent {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        $InputObject,

        [string]$FieldPath = 'root'
    )

    $findings = [System.Collections.Generic.List[string]]::new()

    function Search-Node {
        param(
            [AllowNull()]$Node,
            [string]$CurrentPath
        )

        if ($null -eq $Node) {
            return
        }
        if ($Node -is [string]) {
            foreach ($rule in $script:SecretDetectionRules) {
                if ([regex]::IsMatch($Node, $rule.Pattern)) {
                    $findings.Add("Field '$CurrentPath' matched prohibited secret/credential pattern '$($rule.Name)'.")
                }
            }
            return
        }
        if ($Node -is [System.Collections.IDictionary]) {
            foreach ($key in $Node.Keys) {
                $childPath = "$CurrentPath.$key"
                Search-Node -Node ([string]$key) -CurrentPath "$CurrentPath.<key>"
                Search-Node -Node $Node[$key] -CurrentPath $childPath
            }
            return
        }
        if ($Node -is [pscustomobject]) {
            foreach ($prop in $Node.PSObject.Properties) {
                $childPath = "$CurrentPath.$($prop.Name)"
                Search-Node -Node ([string]$prop.Name) -CurrentPath "$CurrentPath.<key>"
                Search-Node -Node $prop.Value -CurrentPath $childPath
            }
            return
        }
        if ($Node -is [System.Collections.IEnumerable] -and $Node -isnot [byte[]]) {
            $idx = 0
            foreach ($item in $Node) {
                Search-Node -Node $item -CurrentPath "$CurrentPath[$idx]"
                $idx++
            }
        }
    }

    Search-Node -Node $InputObject -CurrentPath $FieldPath

    return [pscustomobject][ordered]@{
        isClean    = ($findings.Count -eq 0)
        reasonCode = if ($findings.Count -eq 0) { 'ok' } else { 'connection-binding-secret-rejected' }
        findings   = @($findings)
    }
}

function ConvertTo-SquadRedactedText {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return ''
    }
    $redacted = $Text
    foreach ($rule in $script:SecretDetectionRules) {
        $redacted = [regex]::Replace($redacted, $rule.Pattern, '[REDACTED-SECRET]')
    }
    return $redacted
}

function Get-SquadHostSessionScopeId {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$SessionId = '',

        [ValidateSet('trusted', 'interactive', 'workflow', 'unattended-data', 'untrusted-prompt')]
        [string]$SessionIdSource = 'trusted',

        [string]$WorkspaceRoot = ''
    )

    if ($SessionIdSource -in @('unattended-data', 'untrusted-prompt')) {
        throw "Untrusted session identifier source '$SessionIdSource' cannot establish connection session scope."
    }

    if (-not [string]::IsNullOrWhiteSpace($SessionId)) {
        $trimmed = $SessionId.Trim()
        if ($trimmed -match '[\x00-\x1F]' -or $trimmed -match '<<<DATA' -or $trimmed.Length -gt 128 -or $trimmed -notmatch '^[A-Za-z0-9._:-]+$') {
            throw 'Invalid session identifier format.'
        }
        return $trimmed
    }

    $ownerPid = $PID
    $startUtc = 'unknown'
    try {
        $proc = Get-Process -Id $PID -ErrorAction Stop
        if ($null -ne $proc.Parent) {
            $ownerPid = $proc.Parent.Id
            try {
                $startUtc = $proc.Parent.StartTime.ToUniversalTime().ToString('o')
            }
            catch {
                $startUtc = 'active-protected-parent'
            }
        }
        else {
            try {
                $startUtc = $proc.StartTime.ToUniversalTime().ToString('o')
            }
            catch {
                $startUtc = 'active-protected-self'
            }
        }
    }
    catch {
        $startUtc = 'process-probe-fallback'
    }

    $canonicalRoot = if ([string]::IsNullOrWhiteSpace($WorkspaceRoot)) {
        ''
    }
    else {
        try {
            [System.IO.Path]::GetFullPath($WorkspaceRoot).Replace('\', '/').TrimEnd('/')
        }
        catch {
            $WorkspaceRoot.Replace('\', '/').TrimEnd('/')
        }
    }

    $hex = Get-SquadConnectionSha256 -Text "host-session|$ownerPid|$startUtc|$canonicalRoot" -BareHex
    return "session-host-$($hex.Substring(0, 16))"
}

function Enter-SquadConnectionTreeLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [ValidateRange(1, 3600)][int]$LockTimeoutSeconds = 120
    )
    $repoFull = [IO.Path]::GetFullPath($RepoRoot)
    if ($IsWindows) { $repoFull = $repoFull.ToLowerInvariant() }
    $key = (Get-SquadConnectionSha256 -Text $repoFull -BareHex).Substring(0, 24)
    if ($script:ConnectionTreeLockOwners.Contains($key)) {
        return $null
    }
    $lockPath = Join-Path ([IO.Path]::GetTempPath()) "hve-squad-connections-$key.lock"
    $deadline = [DateTime]::UtcNow.AddSeconds($LockTimeoutSeconds)
    while ($true) {
        try {
            $stream = [IO.FileStream]::new(
                $lockPath,
                [IO.FileMode]::OpenOrCreate,
                [IO.FileAccess]::ReadWrite,
                [IO.FileShare]::None
            )
            [void]$script:ConnectionTreeLockOwners.Add($key)
            return $stream
        }
        catch [IO.IOException] {
            if ([DateTime]::UtcNow -ge $deadline) {
                throw "Connection binding tree lock timed out for '$RepoRoot'."
            }
            Start-Sleep -Milliseconds 50
        }
    }
}

function Exit-SquadConnectionTreeLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [AllowNull()]$Lock
    )
    if ($null -eq $Lock) { return }
    $repoFull = [IO.Path]::GetFullPath($RepoRoot)
    if ($IsWindows) { $repoFull = $repoFull.ToLowerInvariant() }
    $key = (Get-SquadConnectionSha256 -Text $repoFull -BareHex).Substring(0, 24)
    try {
        $Lock.Dispose()
    }
    finally {
        [void]$script:ConnectionTreeLockOwners.Remove($key)
    }
}

function Test-SquadPathSafeWithinRoot {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$RepoRoot,

        [Parameter(Mandatory)]
        [string]$CandidatePath
    )

    if ([string]::IsNullOrWhiteSpace($CandidatePath) -or $CandidatePath.IndexOf([char]0) -ge 0) {
        return [pscustomobject]@{ isSafe = $false; fullPath = $null; error = 'Candidate path is empty or contains a NUL byte.' }
    }

    $normalizedSegments = $CandidatePath -split '[\\/]'
    if ($normalizedSegments -contains '..') {
        return [pscustomobject]@{ isSafe = $false; fullPath = $null; error = "Path '$CandidatePath' contains parent traversal ('..')." }
    }

    $repoFull = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
    $resolvedCandidate = if ([System.IO.Path]::IsPathRooted($CandidatePath)) {
        [System.IO.Path]::GetFullPath($CandidatePath)
    }
    else {
        [System.IO.Path]::GetFullPath((Join-Path $repoFull $CandidatePath))
    }

    $comparison = if ($IsWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    $prefix = $repoFull + [System.IO.Path]::DirectorySeparatorChar
    if (-not $resolvedCandidate.Equals($repoFull, $comparison) -and -not $resolvedCandidate.StartsWith($prefix, $comparison)) {
        return [pscustomobject]@{ isSafe = $false; fullPath = $resolvedCandidate; error = "Path '$CandidatePath' resolves outside repository root '$repoFull'." }
    }

    # Verify no segment from RepoRoot to CandidatePath is a reparse point / symlink
    $current = $repoFull
    $relativePart = if ($resolvedCandidate.Length -gt $repoFull.Length) {
        $resolvedCandidate.Substring($repoFull.Length).TrimStart('\', '/')
    }
    else {
        ''
    }

    if (Test-Path -LiteralPath $repoFull) {
        $rootItem = Get-Item -LiteralPath $repoFull -Force -ErrorAction SilentlyContinue
        if ($null -ne $rootItem -and (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            return [pscustomobject]@{ isSafe = $false; fullPath = $resolvedCandidate; error = "Repository root '$repoFull' is a reparse point." }
        }
    }

    if (-not [string]::IsNullOrEmpty($relativePart)) {
        foreach ($segment in ($relativePart -split '[\\/]')) {
            if ([string]::IsNullOrEmpty($segment)) { continue }
            $current = Join-Path $current $segment
            if (Test-Path -LiteralPath $current) {
                $item = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue
                if ($null -ne $item -and (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
                    return [pscustomobject]@{ isSafe = $false; fullPath = $resolvedCandidate; error = "Path segment '$current' is a symlink or reparse point." }
                }
            }
        }
    }

    return [pscustomobject]@{
        isSafe   = $true
        fullPath = $resolvedCandidate
        error    = $null
    }
}

function Get-ObjectPropertyNameSet {
    param([AllowNull()]$Object)
    if ($null -eq $Object) { return @() }
    if ($Object -is [System.Collections.IDictionary]) {
        return @($Object.Keys | ForEach-Object { [string]$_ })
    }
    if ($Object -is [pscustomobject]) {
        return @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name })
    }
    return @()
}

function Get-ObjectPropertyValue {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name
    )
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    if ($Object -is [pscustomobject]) {
        $prop = $Object.PSObject.Properties[$Name]
        if ($null -ne $prop) { return $prop.Value }
    }
    return $null
}

function Test-ObjectPropertyIsArray {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name
    )
    if ($null -eq $Object) { return $false }
    $val = $null
    if ($Object -is [System.Collections.IDictionary]) {
        if (-not $Object.Contains($Name)) { return $false }
        $val = $Object[$Name]
    }
    elseif ($Object -is [pscustomobject]) {
        $prop = $Object.PSObject.Properties[$Name]
        if ($null -eq $prop) { return $false }
        $val = $prop.Value
    }
    else {
        return $false
    }
    if ($null -eq $val) { return $false }
    return ($val -is [System.Collections.IEnumerable] -and $val -isnot [string] -and $val -isnot [System.Collections.IDictionary] -and $val -isnot [pscustomobject])
}

function Get-SquadConnectionTargetFingerprint {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Provider,

        [Parameter(Mandatory)]
        [string]$ServerId,

        [Parameter(Mandatory)]
        $Target
    )

    $payload = [ordered]@{
        provider = $Provider.Trim().ToLowerInvariant()
        serverId = $ServerId.Trim()
        target   = ConvertTo-SquadConnectionCanonicalNode -Value $Target
    }
    $canonicalJson = ConvertTo-SquadConnectionCanonicalJson -Value $payload
    return (Get-SquadConnectionSha256 -Text $canonicalJson)
}

function Get-SquadConnectionAuthRefDigest {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Provider,

        [Parameter(Mandatory)]
        [string]$AuthRef
    )

    return (Get-SquadConnectionSha256 -Text "authRef:$($Provider.Trim().ToLowerInvariant()):$($AuthRef.Trim())")
}

function Test-SquadArtifactSchemaNode {
    # Evaluate the closed subset of JSON Schema used by the five canonical contracts.
    # Source schemas, not another PowerShell field list, define allowed fields and domains.
    param($Node, [System.Collections.IDictionary]$Schema, [System.Collections.IDictionary]$Root)

    if ($Schema.Contains('$ref')) {
        $parts = [string]$Schema['$ref'] -split '/'
        if ($parts.Count -ne 3 -or $parts[0] -cne '#' -or $parts[1] -cne '$defs' -or
            -not $Root['$defs'].Contains($parts[2])) { return $false }
        return Test-SquadArtifactSchemaNode $Node $Root['$defs'][$parts[2]] $Root
    }
    if ($Schema.Contains('const') -and -not [object]::Equals($Node, $Schema['const'])) { return $false }
    if ($Schema.Contains('enum') -and -not (@($Schema['enum']) -ccontains $Node)) { return $false }
    if ($Schema.Contains('type')) {
        $typeOk = switch ($Schema['type']) {
            'object' { $Node -is [System.Collections.IDictionary] -or $Node -is [pscustomobject] }
            'array' { $Node -is [System.Collections.IList] -and $Node -isnot [string] }
            'string' { $Node -is [string] }
            'boolean' { $Node -is [bool] }
            'integer' { $Node -is [int] -or $Node -is [long] }
            default { $false }
        }
        if (-not $typeOk) { return $false }
    }
    if ($Node -is [string]) {
        if ($Schema.Contains('pattern') -and $Node -cnotmatch [string]$Schema['pattern']) { return $false }
        if ($Schema.Contains('maxLength') -and $Node.Length -gt $Schema['maxLength']) { return $false }
        if ($Schema.Contains('format') -and $Schema['format'] -ceq 'date-time') {
            $date = [DateTimeOffset]::MinValue
            if ($Node -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z$' -or
                -not [DateTimeOffset]::TryParse($Node, [ref]$date)) { return $false }
        }
    }
    if ($Node -is [int] -or $Node -is [long]) {
        if ($Schema.Contains('minimum') -and $Node -lt $Schema['minimum']) { return $false }
        if ($Schema.Contains('maximum') -and $Node -gt $Schema['maximum']) { return $false }
    }
    if ($Node -is [System.Collections.IList] -and $Node -isnot [string]) {
        if ($Schema.Contains('minItems') -and $Node.Count -lt $Schema['minItems']) { return $false }
        if ($Schema.Contains('maxItems') -and $Node.Count -gt $Schema['maxItems']) { return $false }
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($item in $Node) {
            if ($Schema.Contains('items') -and -not (Test-SquadArtifactSchemaNode $item $Schema['items'] $Root)) { return $false }
            if ($Schema.Contains('uniqueItems') -and $Schema['uniqueItems'] -and
                -not $seen.Add((ConvertTo-SquadConnectionCanonicalJson -Value $item))) { return $false }
        }
    }
    if ($Node -is [System.Collections.IDictionary] -or $Node -is [pscustomobject]) {
        $keys = @(Get-ObjectPropertyNameSet -Object $Node)
        if ($Schema.Contains('minProperties') -and $keys.Count -lt $Schema['minProperties']) { return $false }
        if ($Schema.Contains('maxProperties') -and $keys.Count -gt $Schema['maxProperties']) { return $false }
        if ($Schema.Contains('required')) {
            foreach ($requiredKey in $Schema['required']) {
                if ($keys -cnotcontains $requiredKey) { return $false }
            }
        }
        if ($Schema.Contains('dependentRequired')) {
            foreach ($key in $Schema['dependentRequired'].Keys) {
                if ($keys -ccontains $key) {
                    foreach ($dependent in $Schema['dependentRequired'][$key]) {
                        if ($keys -cnotcontains $dependent) { return $false }
                    }
                }
            }
        }
        foreach ($key in $keys) {
            if ($Schema.Contains('propertyNames') -and -not (Test-SquadArtifactSchemaNode $key $Schema['propertyNames'] $Root)) { return $false }
            # Direct indexing retains a one-element JSON array; a PowerShell function
            # return would enumerate it into a scalar and lose its type.
            $value = $null
            if ($Node -is [System.Collections.IDictionary]) {
                $value = $Node[$key]
            }
            else {
                $value = $Node.PSObject.Properties[$key].Value
            }
            if ($Schema.Contains('properties') -and $Schema['properties'].Contains($key)) {
                if (-not (Test-SquadArtifactSchemaNode $value $Schema['properties'][$key] $Root)) { return $false }
            }
            elseif ($Schema.Contains('additionalProperties')) {
                if ($Schema['additionalProperties'] -is [bool]) {
                    if (-not $Schema['additionalProperties']) { return $false }
                }
                elseif (-not (Test-SquadArtifactSchemaNode $value $Schema['additionalProperties'] $Root)) { return $false }
            }
        }
    }
    if ($Schema.Contains('anyOf')) {
        $matches = 0
        foreach ($choice in $Schema['anyOf']) {
            if (Test-SquadArtifactSchemaNode $Node $choice $Root) { $matches++ }
        }
        if ($matches -eq 0) { return $false }
    }
    if ($Schema.Contains('oneOf')) {
        $matches = 0
        foreach ($choice in $Schema['oneOf']) {
            if (Test-SquadArtifactSchemaNode $Node $choice $Root) { $matches++ }
        }
        if ($matches -ne 1) { return $false }
    }
    if ($Schema.Contains('allOf')) {
        foreach ($clause in $Schema['allOf']) {
            if (-not (Test-SquadArtifactSchemaNode $Node $clause $Root)) { return $false }
        }
    }
    if ($Schema.Contains('not') -and (Test-SquadArtifactSchemaNode $Node $Schema['not'] $Root)) { return $false }
    if ($Schema.Contains('if') -and (Test-SquadArtifactSchemaNode $Node $Schema['if'] $Root) -and
        $Schema.Contains('then') -and -not (Test-SquadArtifactSchemaNode $Node $Schema['then'] $Root)) { return $false }
    return $true
}

function Test-SquadArtifactContract {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory, ParameterSetName = 'Value')]$Value,
        [Parameter(Mandatory, ParameterSetName = 'Text')][string]$JsonText)
    if ($Name -notin @('artifact-registry.v2', 'learning-settings.v2', 'artifact-envelope.v1', 'artifact-operation.v1', 'learning-review.v1', 'artifact-adapter-profiles.v1')) {
        return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-contract-unavailable' }
    }
    if ($PSCmdlet.ParameterSetName -eq 'Text') {
        try {
            if ([Text.Encoding]::UTF8.GetByteCount($JsonText) -gt 262144) {
                return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-invalid-schema' }
            }
            $duplicate = [Squad.ConnectionJson]::RejectDuplicateProperties(
                [Text.UTF8Encoding]::new($false, $true).GetBytes($JsonText))
            if ($duplicate) { return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-duplicate-key' } }
            $Value = ConvertFrom-Json -InputObject $JsonText -AsHashtable -Depth 64 -DateKind String -ErrorAction Stop
        }
        catch { return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-invalid-schema' } }
    }
    $schemaPath = Join-Path $PSScriptRoot "../contracts/$Name.schema.json"
    if (-not (Test-Path -LiteralPath $schemaPath -PathType Leaf)) {
        return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-contract-unavailable' }
    }
    $secret = Test-SquadConnectionSecretContent -InputObject $Value
    if (-not $secret.isClean) {
        return [pscustomobject]@{ valid = $false; reasonCode = 'connection-binding-secret-rejected' }
    }
    try {
        $schema = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($schemaPath)) -AsHashtable -Depth 64
        $valid = Test-SquadArtifactSchemaNode $Value $schema $schema
        return [pscustomobject]@{ valid = [bool]$valid; reasonCode = $(if ($valid) { 'ok' } else { 'artifact-invalid-schema' }) }
    }
    catch {
        return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-contract-unavailable' }
    }
}

function Get-SquadArtifactCollectionKey {
    param($Collection)
    return (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        kind = [string](Get-ObjectPropertyValue $Collection 'kind')
        scopeKind = [string](Get-ObjectPropertyValue $Collection 'scopeKind')
        boundaryId = [string](Get-ObjectPropertyValue $Collection 'boundaryId')
        collectionId = [string](Get-ObjectPropertyValue $Collection 'collectionId')
    }))
}

function Test-SquadArtifactRegistrySchema {
    param($Parsed, [string]$ExpectedScope, [string]$Path, [string]$RepoRoot)
    $invalid = {
        param([string]$Code)
        [pscustomobject]@{ valid = $false; status = 'failed'; reasonCode = $Code; schemaVersion = '2.0'
            scope = $ExpectedScope; path = $Path; document = $null; bindings = @(); defaultBindings = [ordered]@{}
            artifactBindings = @(); artifactRoutes = @(); readSets = @(); hasPendingBindings = $false
            pendingBindingIds = @(); errors = @($Code) }
    }
    $shape = Test-SquadArtifactContract -Name 'artifact-registry.v2' -Value $Parsed
    if (-not $shape.valid) { return & $invalid $shape.reasonCode }
    $scope = [string](Get-ObjectPropertyValue $Parsed 'scope')
    if ($ExpectedScope -and $scope -cne $ExpectedScope) { return & $invalid 'artifact-invalid-schema' }
    # The artifact registry is its own file beside connections.json. Ordinary
    # bindings and defaults stay in the unchanged connections.json 1.0 document,
    # so the legacy reader, writer, resolver and portable export never see v2.
    if (@(Get-ObjectPropertyValue $Parsed 'bindings').Count -ne 0 -or
        $null -ne (Get-ObjectPropertyValue $Parsed 'defaultBindings')) {
        return & $invalid 'artifact-invalid-schema'
    }
    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $artifactBindings = @(Get-ObjectPropertyValue $Parsed 'artifactBindings')
    foreach ($b in $artifactBindings) {
        $id = [string](Get-ObjectPropertyValue $b 'bindingId')
        if (-not $ids.Add($id)) { return & $invalid 'artifact-duplicate-id' }
        if ((Get-ObjectPropertyValue (Get-ObjectPropertyValue $b 'profile') 'id') -cne
            (Get-ObjectPropertyValue (Get-ObjectPropertyValue $b 'target') 'type')) { return & $invalid 'artifact-invalid-schema' }
        $grants = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($grant in @(Get-ObjectPropertyValue $b 'grants')) {
            $collection = Get-ObjectPropertyValue $grant 'collection'
            $key = Get-SquadArtifactCollectionKey $collection
            $kind = [string](Get-ObjectPropertyValue $collection 'kind')
            $scopeKind = [string](Get-ObjectPropertyValue $collection 'scopeKind')
            $profileId = [string](Get-ObjectPropertyValue (Get-ObjectPropertyValue $b 'profile') 'id')
            $target = Get-ObjectPropertyValue $b 'target'
            $ops = @(Get-ObjectPropertyValue $grant 'operations')
            $mapping = Get-ObjectPropertyValue $b 'semanticMapping'
            if (-not $grants.Add($key) -or $kind -ceq 'project-history' -or
                ($kind -ceq 'global-learning' -and $ops -ccontains 'write') -or
                ($scopeKind -cnotin @('organization', 'global') -and $profileId -cne 'fake-artifact') -or
                ($scopeKind -cin @('organization', 'global') -and
                    (Get-ObjectPropertyValue $collection 'boundaryId') -cne (Get-ObjectPropertyValue $target 'tenantBoundaryId')) -or
                ($ops -ccontains 'query' -and ($profileId -cnotin @('fake-artifact', 'foundry-iq') -or
                    $null -eq $mapping -or (Get-ObjectPropertyValue $mapping 'sourceCollectionId') -cne
                        (Get-ObjectPropertyValue $collection 'collectionId')))) {
                return & $invalid 'artifact-unauthorized-kind'
            }
        }
    }
    $setIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($set in @(Get-ObjectPropertyValue $Parsed 'readSets')) {
        if (-not $setIds.Add([string](Get-ObjectPropertyValue $set 'setId'))) { return & $invalid 'artifact-duplicate-id' }
        $selectors = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $sourceKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $tenant = ''
        foreach ($source in @(Get-ObjectPropertyValue $set 'sources')) {
            $selector = [string](Get-ObjectPropertyValue $source 'selector')
            $collection = Get-ObjectPropertyValue $source 'collection'
            $kind = [string](Get-ObjectPropertyValue $collection 'kind')
            $sourceId = [string](Get-ObjectPropertyValue $source 'connectionBindingId')
            $sourceKey = $sourceId + ':' + (Get-SquadArtifactCollectionKey $collection)
            $sourceTenant = [string](Get-ObjectPropertyValue $collection 'boundaryId')
            if (-not $selectors.Add($selector) -or -not $sourceKeys.Add($sourceKey) -or
                ($tenant -and $tenant -cne $sourceTenant) -or $kind -ceq 'project-history' -or
                (Get-ObjectPropertyValue $collection 'scopeKind') -cne 'organization') {
                return & $invalid 'artifact-invalid-read-set'
            }
            $tenant = $sourceTenant
            # The complete set is preflighted at resolution. Cross-scope references may be
            # present in a registry but are never treated as authority by this file alone.
            if ($sourceId -notin $ids) { continue }
            $binding = @($artifactBindings | Where-Object { $_.bindingId -ceq $sourceId })
            if ($binding.Count -ne 1) { return & $invalid 'artifact-invalid-read-set' }
            $boundTenant = [string](Get-ObjectPropertyValue (Get-ObjectPropertyValue $binding[0] 'target') 'tenantBoundaryId')
            if ($boundTenant -cne $tenant) { return & $invalid 'artifact-invalid-read-set' }
        }
    }
    $routeKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($route in @(Get-ObjectPropertyValue $Parsed 'artifactRoutes')) {
        $collection = Get-ObjectPropertyValue $route 'collection'
        if ((Get-ObjectPropertyValue $collection 'kind') -ceq 'project-history' -and
            $null -eq (Get-ObjectPropertyValue $route 'deny')) { return & $invalid 'artifact-unauthorized-kind' }
        $key = (Get-SquadArtifactCollectionKey $collection) + '|' +
            [string](Get-ObjectPropertyValue $route 'operation') + '|' +
            [string](Get-ObjectPropertyValue $route 'selector') + '|' + [string](Get-ObjectPropertyValue $route 'connectorId')
        if (-not $routeKeys.Add($key)) { return & $invalid 'artifact-ambiguous-route' }
        $setId = Get-ObjectPropertyValue $route 'readSetId'
        if ($null -ne $setId -and -not $setIds.Contains([string]$setId)) { return & $invalid 'artifact-invalid-read-set' }
        if ($null -ne $setId) {
            $set = @($Parsed.readSets | Where-Object { $_.setId -ceq $setId })[0]
            foreach ($source in @($set.sources)) {
                foreach ($field in @('kind', 'scopeKind', 'boundaryId')) {
                    if ((Get-ObjectPropertyValue $source.collection $field) -cne
                        (Get-ObjectPropertyValue $collection $field)) { return & $invalid 'artifact-invalid-read-set' }
                }
            }
        }
    }
    return [pscustomobject]@{
        valid = $true; status = 'ok'; reasonCode = 'ok'; schemaVersion = '2.0'; scope = $scope; path = $Path
        document = $Parsed; bindings = @(); defaultBindings = [ordered]@{}; artifactBindings = $artifactBindings
        artifactRoutes = @(Get-ObjectPropertyValue $Parsed 'artifactRoutes')
        readSets = @(Get-ObjectPropertyValue $Parsed 'readSets')
        hasPendingBindings = $false; pendingBindingIds = @(); errors = @()
    }
}

function Test-SquadArtifactRegistry {
    <#
    .SYNOPSIS
        Validates one artifact registry document (artifact-connections.json).
    .DESCRIPTION
        Artifact bindings, routes and read sets live in a separate registry file
        beside each connections.json (workspace-artifact-connections.json at
        workspace scope). It uses the closed artifact-registry.v2 schema with an
        empty legacy bindings array. Validation is read-only: it never resolves a
        credential, probes a host or activates a provider.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [string]$Path,

        [AllowEmptyString()]
        [string]$JsonText,

        [AllowNull()]
        $InputObject,

        [string]$RepoRoot,

        [ValidateSet('', 'workspace', 'squad', 'member')]
        [string]$ExpectedScope = ''
    )

    $fail = {
        param([string]$Code)
        [pscustomobject]@{ valid = $false; status = 'failed'; reasonCode = $Code; schemaVersion = '2.0'
            scope = $ExpectedScope; path = $Path; document = $null; bindings = @(); defaultBindings = [ordered]@{}
            artifactBindings = @(); artifactRoutes = @(); readSets = @(); hasPendingBindings = $false
            pendingBindingIds = @(); errors = @($Code) }
    }
    $parsed = $InputObject
    if (-not [string]::IsNullOrWhiteSpace($Path) -and -not $PSBoundParameters.ContainsKey('JsonText') -and
        $null -eq $InputObject) {
        $resolvedPath = $Path
        if (-not [string]::IsNullOrWhiteSpace($RepoRoot)) {
            $pathCheck = Test-SquadPathSafeWithinRoot -RepoRoot $RepoRoot -CandidatePath $Path
            if (-not $pathCheck.isSafe) { return (& $fail 'artifact-invalid-schema') }
            $resolvedPath = $pathCheck.fullPath
        }
        if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) { return (& $fail 'artifact-registry-not-found') }
        $item = Get-Item -LiteralPath $resolvedPath -Force
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or $item.Length -gt 262144) {
            return (& $fail 'artifact-invalid-schema')
        }
        $bytes = [System.IO.File]::ReadAllBytes($resolvedPath)
        if ($null -ne [Squad.ConnectionJson]::ValidateUtf8($bytes)) { return (& $fail 'artifact-invalid-schema') }
        $JsonText = [System.Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    }
    if ($null -eq $parsed) {
        if ([string]::IsNullOrWhiteSpace($JsonText) -or [Text.Encoding]::UTF8.GetByteCount($JsonText) -gt 262144) {
            return (& $fail 'artifact-invalid-schema')
        }
        try {
            $duplicate = [Squad.ConnectionJson]::RejectDuplicateProperties(
                [System.Text.UTF8Encoding]::new($false).GetBytes($JsonText))
            if ($null -ne $duplicate) { return (& $fail 'artifact-duplicate-key') }
            $parsed = ConvertFrom-Json -InputObject $JsonText -Depth 32 -ErrorAction Stop
        }
        catch { return (& $fail 'artifact-invalid-schema') }
    }
    if ($null -eq $parsed -or ($parsed -isnot [System.Collections.IDictionary] -and $parsed -isnot [pscustomobject])) {
        return (& $fail 'artifact-invalid-schema')
    }
    $secretCheck = Test-SquadConnectionSecretContent -InputObject $parsed -FieldPath 'artifactConnections'
    if (-not $secretCheck.isClean) { return (& $fail 'connection-binding-secret-rejected') }
    return (Test-SquadArtifactRegistrySchema -Parsed $parsed -ExpectedScope $ExpectedScope -Path $Path -RepoRoot $RepoRoot)
}

function Test-SquadConnectionBindingSchema {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [string]$Path,

        [AllowEmptyString()]
        [string]$JsonText,

        [AllowNull()]
        $InputObject,

        [string]$RepoRoot,

        [ValidateSet('', 'workspace', 'squad', 'member')]
        [string]$ExpectedScope = ''
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    $resolvedPath = $Path
    $newFailureResult = {
        param([string]$Reason, [string[]]$ErrorList)
        [pscustomobject][ordered]@{
            status             = 'failed'
            valid              = $false
            reasonCode         = $Reason
            scope              = $ExpectedScope
            path               = $Path
            document           = $null
            bindings           = @()
            defaultBindings    = [ordered]@{}
            hasPendingBindings = $false
            pendingBindingIds  = @()
            errors             = @($ErrorList)
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        if (-not [string]::IsNullOrWhiteSpace($RepoRoot)) {
            $pathCheck = Test-SquadPathSafeWithinRoot -RepoRoot $RepoRoot -CandidatePath $Path
            if (-not $pathCheck.isSafe) {
                $errors.Add($pathCheck.error)
                return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
            }
            $resolvedPath = $pathCheck.fullPath
        }

        if (-not $PSBoundParameters.ContainsKey('JsonText') -and $null -eq $InputObject) {
            if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
                $errors.Add("Connections file not found at '$Path'.")
                return (& $newFailureResult 'connection-binding-not-found' @($errors))
            }

            $item = Get-Item -LiteralPath $resolvedPath -Force
            if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                $errors.Add("Connections file '$Path' cannot be a symlink or reparse point.")
                return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
            }

            $bytes = [System.IO.File]::ReadAllBytes($resolvedPath)
            $utf8Err = [Squad.ConnectionJson]::ValidateUtf8($bytes)
            if ($null -ne $utf8Err) {
                $errors.Add("Connections file '$Path' failed UTF-8 validation: $utf8Err")
                return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
            }
            $JsonText = [System.Text.UTF8Encoding]::new($false, $true).GetString($bytes)
        }
    }

    $parsed = $InputObject
    if (-not [string]::IsNullOrWhiteSpace($JsonText) -or ($null -eq $parsed -and $PSBoundParameters.ContainsKey('JsonText'))) {
        if ([string]::IsNullOrWhiteSpace($JsonText)) {
            $errors.Add('Connections JSON text is empty.')
            return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
        }

        $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($JsonText)
        try {
            $dupError = [Squad.ConnectionJson]::RejectDuplicateProperties($bytes)
            if ($null -ne $dupError) {
                $errors.Add("Connections JSON rejected: $dupError")
                return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
            }
            $parsed = ConvertFrom-Json -InputObject $JsonText -Depth 32 -ErrorAction Stop
        }
        catch {
            $errors.Add("Malformed connections JSON: $($_.Exception.Message)")
            return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
        }
    }

    if ($null -eq $parsed -or ($parsed -isnot [System.Collections.IDictionary] -and $parsed -isnot [pscustomobject])) {
        $errors.Add('Top-level connections payload must be a JSON object.')
        return (& $newFailureResult 'connection-binding-invalid-schema' @($errors))
    }

    # Check secret content first so any credential material fails with connection-binding-secret-rejected
    $secretCheck = Test-SquadConnectionSecretContent -InputObject $parsed -FieldPath 'connections'
    if (-not $secretCheck.isClean) {
        return (& $newFailureResult 'connection-binding-secret-rejected' @($secretCheck.findings))
    }

    $topKeys = @(Get-ObjectPropertyNameSet -Object $parsed)
    $allowedTopKeys = @('schemaVersion', 'scope', 'defaultBindings', 'bindings')
    foreach ($key in $topKeys) {
        if ($key -notin $allowedTopKeys) {
            $errors.Add("Unexpected top-level property '$key' in connections.json.")
        }
    }

    $schemaVersion = [string](Get-ObjectPropertyValue -Object $parsed -Name 'schemaVersion')
    if ($schemaVersion -ne $script:ConnectionSchemaVersion) {
        $errors.Add("Unsupported or missing schemaVersion '$schemaVersion'; expected '1.0'.")
    }

    $scope = [string](Get-ObjectPropertyValue -Object $parsed -Name 'scope')
    if ($scope -notin $script:ValidConnectionScopes) {
        $errors.Add("Invalid scope '$scope'; expected one of: $($script:ValidConnectionScopes -join ', ').")
    }
    elseif (-not [string]::IsNullOrWhiteSpace($ExpectedScope) -and $scope -ne $ExpectedScope) {
        $errors.Add("Connections file scope '$scope' does not match expected location scope '$ExpectedScope'.")
    }

    if (-not (Test-ObjectPropertyIsArray -Object $parsed -Name 'bindings')) {
        $errors.Add("Property 'bindings' is required and must be an array.")
        $rawBindings = @()
    }
    else {
        $rawBindings = @(Get-ObjectPropertyValue -Object $parsed -Name 'bindings')
    }

    $normalizedBindings = [System.Collections.Generic.List[object]]::new()
    $normalizedBindingMaps = [System.Collections.Generic.List[object]]::new()
    $seenBindingIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pendingBindingIds = [System.Collections.Generic.List[string]]::new()

    $allowedBindingKeys = @(
        'bindingId',
        'provider',
        'serverId',
        'target',
        'authRef',
        'allowedRoles',
        'allowedConnectors',
        'allowedOperations',
        'isolationMode',
        'status',
        'metadata'
    )

    $idx = 0
    foreach ($entry in @($rawBindings)) {
        $prefix = "bindings[$idx]"
        if ($null -eq $entry -or ($entry -isnot [System.Collections.IDictionary] -and $entry -isnot [pscustomobject])) {
            $errors.Add("$prefix must be a JSON object.")
            $idx++
            continue
        }

        $entryKeys = @(Get-ObjectPropertyNameSet -Object $entry)
        foreach ($key in $entryKeys) {
            if ($key -notin $allowedBindingKeys) {
                $errors.Add("$prefix contains unexpected property '$key'.")
            }
        }

        $bindingId = [string](Get-ObjectPropertyValue -Object $entry -Name 'bindingId')
        if ([string]::IsNullOrWhiteSpace($bindingId) -or $bindingId.Length -gt 64 -or $bindingId -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            $errors.Add("$prefix.bindingId '$bindingId' must match '^[a-z0-9]+(?:-[a-z0-9]+)*$' (1-64 chars).")
        }
        elseif (-not $seenBindingIds.Add($bindingId)) {
            $errors.Add("$prefix.bindingId '$bindingId' is duplicated in connections.json.")
        }

        $statusVal = Get-ObjectPropertyValue -Object $entry -Name 'status'
        $status = if ($null -eq $statusVal -or [string]::IsNullOrWhiteSpace([string]$statusVal)) { 'active' } else { [string]$statusVal }
        if ($status -notin $script:ValidBindingStatuses) {
            $errors.Add("$prefix.status '$status' is invalid; expected one of: $($script:ValidBindingStatuses -join ', ').")
        }
        $isPendingStub = ($status -in $script:PendingBindingStatuses)
        if ($isPendingStub -and -not [string]::IsNullOrWhiteSpace($bindingId)) {
            $pendingBindingIds.Add($bindingId)
        }

        $provider = [string](Get-ObjectPropertyValue -Object $entry -Name 'provider')
        if ($provider -notin $script:ValidConnectionProviders) {
            $errors.Add("$prefix.provider '$provider' is invalid; expected one of: $($script:ValidConnectionProviders -join ', ').")
        }

        $serverId = [string](Get-ObjectPropertyValue -Object $entry -Name 'serverId')
        if ([string]::IsNullOrWhiteSpace($serverId) -or $serverId -notmatch '^[A-Za-z0-9._:-]{1,128}$') {
            $errors.Add("$prefix.serverId must match '^[A-Za-z0-9._:-]{1,128}$'.")
        }

        $authRef = [string](Get-ObjectPropertyValue -Object $entry -Name 'authRef')
        if ([string]::IsNullOrWhiteSpace($authRef) -or $authRef -notmatch '^[A-Za-z0-9._:-]{1,128}$') {
            $errors.Add("$prefix.authRef must match '^[A-Za-z0-9._:-]{1,128}$'.")
        }

        $targetObj = Get-ObjectPropertyValue -Object $entry -Name 'target'
        $normalizedTarget = [ordered]@{}
        if ($null -eq $targetObj -or ($targetObj -isnot [System.Collections.IDictionary] -and $targetObj -isnot [pscustomobject])) {
            $errors.Add("$prefix.target is required and must be a JSON object.")
        }
        elseif ($provider -in $script:ProviderTargetSchemas.Keys) {
            $schema = $script:ProviderTargetSchemas[$provider]
            $targetKeys = @(Get-ObjectPropertyNameSet -Object $targetObj)
            $allowedTargetKeys = @($schema.Required) + @($schema.Optional)
            foreach ($tKey in $targetKeys) {
                if ($tKey -notin $allowedTargetKeys) {
                    $errors.Add("$prefix.target contains unexpected property '$tKey' for provider '$provider'.")
                }
            }
            foreach ($reqKey in $schema.Required) {
                if ($reqKey -notin $targetKeys) {
                    $errors.Add("$prefix.target is missing required property '$reqKey' for provider '$provider'.")
                }
            }
            foreach ($tKey in ($allowedTargetKeys | Where-Object { $_ -in $targetKeys })) {
                $tValObj = Get-ObjectPropertyValue -Object $targetObj -Name $tKey
                if ($null -eq $tValObj -or $tValObj -isnot [string] -or [string]::IsNullOrWhiteSpace($tValObj)) {
                    $errors.Add("$prefix.target.$tKey must be a non-empty string.")
                    continue
                }
                $tVal = [string]$tValObj
                if ($tVal -match '(?:^|[\\/])\.\.(?:[\\/]|$)' -or $tVal -match '[\x00-\x1F]') {
                    $errors.Add("$prefix.target.$tKey contains prohibited path traversal or control characters.")
                    continue
                }
                if (-not ($isPendingStub -and $tVal -in $script:PendingBindingStatuses)) {
                    $pattern = $schema.Patterns[$tKey]
                    if ($null -ne $pattern -and $tVal -notmatch $pattern) {
                        $errors.Add("$prefix.target.$tKey value '$tVal' does not match required format '$pattern' for provider '$provider'.")
                    }
                }
                $normalizedTarget[$tKey] = $tVal
            }
        }

        $allowedRoles = [System.Collections.Generic.List[string]]::new()
        if (-not (Test-ObjectPropertyIsArray -Object $entry -Name 'allowedRoles')) {
            $errors.Add("$prefix.allowedRoles must be a non-empty array of role slugs or ['*'].")
        }
        else {
            foreach ($r in @(Get-ObjectPropertyValue -Object $entry -Name 'allowedRoles')) {
                $roleStr = [string]$r
                if ($roleStr -ne '*' -and $roleStr -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
                    $errors.Add("$prefix.allowedRoles entry '$roleStr' is invalid.")
                }
                else {
                    $allowedRoles.Add($roleStr)
                }
            }
            if ($allowedRoles.Count -eq 0) {
                $errors.Add("$prefix.allowedRoles cannot be empty.")
            }
        }

        $allowedConnectors = [System.Collections.Generic.List[string]]::new()
        if ('allowedConnectors' -in $entryKeys -and $null -ne (Get-ObjectPropertyValue -Object $entry -Name 'allowedConnectors')) {
            if (-not (Test-ObjectPropertyIsArray -Object $entry -Name 'allowedConnectors')) {
                $errors.Add("$prefix.allowedConnectors must be an array of connector IDs or ['*'].")
            }
            else {
                foreach ($c in @(Get-ObjectPropertyValue -Object $entry -Name 'allowedConnectors')) {
                    $connStr = [string]$c
                    if ($connStr -ne '*' -and $connStr -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
                        $errors.Add("$prefix.allowedConnectors entry '$connStr' is invalid.")
                    }
                    else {
                        $allowedConnectors.Add($connStr)
                    }
                }
            }
        }

        $allowedOperations = [System.Collections.Generic.List[string]]::new()
        if (-not (Test-ObjectPropertyIsArray -Object $entry -Name 'allowedOperations')) {
            $errors.Add("$prefix.allowedOperations must be a non-empty array.")
        }
        else {
            foreach ($op in @(Get-ObjectPropertyValue -Object $entry -Name 'allowedOperations')) {
                $opStr = [string]$op
                if ($opStr -notin $script:ValidConnectionOperations) {
                    $errors.Add("$prefix.allowedOperations entry '$opStr' is invalid; expected subset of: $($script:ValidConnectionOperations -join ', ').")
                }
                elseif (-not $allowedOperations.Contains($opStr)) {
                    $allowedOperations.Add($opStr)
                }
            }
            if ($allowedOperations.Count -eq 0) {
                $errors.Add("$prefix.allowedOperations cannot be empty.")
            }
        }

        $isoVal = Get-ObjectPropertyValue -Object $entry -Name 'isolationMode'
        $isolationMode = if ($null -eq $isoVal -or [string]::IsNullOrWhiteSpace([string]$isoVal)) { 'strict' } else { [string]$isoVal }
        if ($isolationMode -notin $script:ValidIsolationModes) {
            $errors.Add("$prefix.isolationMode '$isolationMode' is invalid; expected 'strict' or 'legacy-single-target'.")
        }
        elseif ($isolationMode -eq 'legacy-single-target') {
            $hasMutatingOp = @($allowedOperations | Where-Object { $_ -in $script:MutatingConnectionOperations }).Count -gt 0
            if ($hasMutatingOp) {
                $errors.Add("$prefix.isolationMode 'legacy-single-target' is permitted only for read-only non-mutating bindings.")
            }
        }

        $metaObj = Get-ObjectPropertyValue -Object $entry -Name 'metadata'
        $normalizedMeta = [ordered]@{}
        if ($null -ne $metaObj) {
            if ($metaObj -isnot [System.Collections.IDictionary] -and $metaObj -isnot [pscustomobject]) {
                $errors.Add("$prefix.metadata must be a JSON object.")
            }
            else {
                $metaKeys = @(Get-ObjectPropertyNameSet -Object $metaObj)
                foreach ($mKey in $metaKeys) {
                    if ($mKey -notin @('description', 'updatedAt')) {
                        $errors.Add("$prefix.metadata contains unexpected property '$mKey'.")
                    }
                    else {
                        $mVal = Get-ObjectPropertyValue -Object $metaObj -Name $mKey
                        if ($null -ne $mVal -and $mVal -isnot [string]) {
                            $errors.Add("$prefix.metadata.$mKey must be a string.")
                        }
                        elseif ($null -ne $mVal) {
                            $normalizedMeta[$mKey] = [string]$mVal
                        }
                    }
                }
            }
        }

        $targetFingerprint = if ($provider -in $script:ValidConnectionProviders -and -not [string]::IsNullOrWhiteSpace($serverId) -and $normalizedTarget.Count -gt 0) {
            Get-SquadConnectionTargetFingerprint -Provider $provider -ServerId $serverId -Target $normalizedTarget
        }
        else {
            ''
        }
        $authRefDigest = if ($provider -in $script:ValidConnectionProviders -and -not [string]::IsNullOrWhiteSpace($authRef)) {
            Get-SquadConnectionAuthRefDigest -Provider $provider -AuthRef $authRef
        }
        else {
            ''
        }

        $bindingMap = [ordered]@{
            bindingId         = $bindingId
            provider          = $provider
            serverId          = $serverId
            target            = $normalizedTarget
            authRef           = $authRef
            allowedRoles      = [string[]]@($allowedRoles)
            allowedOperations = [string[]]@($allowedOperations)
            isolationMode     = $isolationMode
            status            = $status
        }
        if ($allowedConnectors.Count -gt 0) {
            $bindingMap['allowedConnectors'] = [string[]]@($allowedConnectors)
        }
        if ($normalizedMeta.Count -gt 0) {
            $bindingMap['metadata'] = $normalizedMeta
        }
        $normalizedBindingMaps.Add($bindingMap)

        $normalizedBindings.Add([pscustomobject][ordered]@{
            bindingId         = $bindingId
            provider          = $provider
            serverId          = $serverId
            target            = [pscustomobject]$normalizedTarget
            targetFingerprint = $targetFingerprint
            authRef           = $authRef
            authRefDigest     = $authRefDigest
            allowedRoles      = @($allowedRoles)
            allowedConnectors = @($allowedConnectors)
            allowedOperations = @($allowedOperations)
            isolationMode     = $isolationMode
            status            = $status
            metadata          = [pscustomobject]$normalizedMeta
        })
        $idx++
    }

    $normalizedDefaults = [ordered]@{
        roles        = [ordered]@{}
        connectors   = [ordered]@{}
        capabilities = [ordered]@{}
        providers    = [ordered]@{}
    }
    $rawDefaults = Get-ObjectPropertyValue -Object $parsed -Name 'defaultBindings'
    if ($null -ne $rawDefaults) {
        if ($rawDefaults -isnot [System.Collections.IDictionary] -and $rawDefaults -isnot [pscustomobject]) {
            $errors.Add("Property 'defaultBindings' must be a JSON object.")
        }
        else {
            $defKeys = @(Get-ObjectPropertyNameSet -Object $rawDefaults)
            foreach ($dKey in $defKeys) {
                if ($dKey -notin @('roles', 'connectors', 'capabilities', 'providers')) {
                    $errors.Add("defaultBindings contains unexpected property '$dKey'.")
                    continue
                }
                $subMap = Get-ObjectPropertyValue -Object $rawDefaults -Name $dKey
                if ($null -eq $subMap) { continue }
                if ($subMap -isnot [System.Collections.IDictionary] -and $subMap -isnot [pscustomobject]) {
                    $errors.Add("defaultBindings.$dKey must be a JSON object mapping keys to bindingId strings.")
                    continue
                }
                foreach ($mapKey in @(Get-ObjectPropertyNameSet -Object $subMap)) {
                    $refBindingId = [string](Get-ObjectPropertyValue -Object $subMap -Name $mapKey)
                    if ([string]::IsNullOrWhiteSpace($refBindingId) -or -not $seenBindingIds.Contains($refBindingId)) {
                        $errors.Add("defaultBindings.$dKey['$mapKey'] references unknown bindingId '$refBindingId'.")
                    }
                    else {
                        $normalizedDefaults[$dKey][$mapKey] = $refBindingId
                    }
                }
            }
        }
    }

    $isValid = ($errors.Count -eq 0)
    $documentMap = if ($isValid) {
        $docObj = [ordered]@{
            schemaVersion = $schemaVersion
            scope         = $scope
            bindings      = [object[]]@($normalizedBindingMaps)
        }
        if ($null -ne $rawDefaults) {
            $docObj['defaultBindings'] = $normalizedDefaults
        }
        $docObj
    }
    else {
        $null
    }

    return [pscustomobject][ordered]@{
        status             = if ($isValid) { 'ok' } else { 'failed' }
        valid              = $isValid
        reasonCode         = if ($isValid) { 'ok' } else { 'connection-binding-invalid-schema' }
        schemaVersion      = $schemaVersion
        scope              = $scope
        path               = $Path
        document           = $documentMap
        bindings           = @($normalizedBindings)
        defaultBindings    = [pscustomobject]$normalizedDefaults
        hasPendingBindings = ($pendingBindingIds.Count -gt 0)
        pendingBindingIds  = @($pendingBindingIds)
        errors             = @($errors)
    }
}

function Get-SquadConnectionNamespaceKeyInternal {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$SessionId,
        [Parameter(Mandatory)][string]$WorkspaceRootDigest,
        [Parameter(Mandatory)][AllowEmptyString()][string]$SquadRootRel,
        [Parameter(Mandatory)][AllowEmptyString()][string]$MemberName,
        [Parameter(Mandatory)][string]$BindingId,
        [Parameter(Mandatory)][string]$TargetFingerprint,
        [Parameter(Mandatory)][string]$AuthRefDigest,
        [string]$AdapterVersion = '1.0'
    )

    $raw = @(
        $SessionId.Trim(),
        $WorkspaceRootDigest.Trim(),
        $SquadRootRel.Replace('\', '/').Trim('/'),
        $MemberName.Trim(),
        $BindingId.Trim(),
        $TargetFingerprint.Trim(),
        $AuthRefDigest.Trim(),
        $AdapterVersion.Trim()
    ) -join '|'
    $hex = Get-SquadConnectionSha256 -Text $raw -BareHex
    return "ns-$($hex.Substring(0, 16))"
}

function New-SquadConnectionDispatchSnapshot {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Binding,

        [Parameter(Mandatory)]
        [string]$Scope,

        [Parameter(Mandatory)]
        [string]$RepoRoot,

        [string]$SquadRoot = '.copilot-tracking/squad',

        [string]$MemberName = '',

        [string]$SessionId = '',

        [string]$Role = '',

        [string]$Stage = '',

        [string]$Capability = '',

        [string]$Operation = 'read',

        [string]$ConnectorId = '',

        [string]$AdapterVersion = '1.0'
    )

    $effectiveSessionId = Get-SquadHostSessionScopeId -SessionId $SessionId -WorkspaceRoot $RepoRoot
    $canonicalRepoRoot = [System.IO.Path]::GetFullPath($RepoRoot).Replace('\', '/').TrimEnd('/')
    $workspaceRootDigest = Get-SquadConnectionSha256 -Text $canonicalRepoRoot

    $squadRootRel = $SquadRoot.Replace('\', '/')
    if ([System.IO.Path]::IsPathRooted($SquadRoot)) {
        $fullSquad = [System.IO.Path]::GetFullPath($SquadRoot).Replace('\', '/').TrimEnd('/')
        if ($fullSquad.StartsWith($canonicalRepoRoot + '/', [System.StringComparison]::OrdinalIgnoreCase)) {
            $squadRootRel = $fullSquad.Substring($canonicalRepoRoot.Length + 1)
        }
    }
    $squadRootRel = $squadRootRel.Trim('/')

    $targetNode = ConvertTo-SquadConnectionCanonicalNode -Value $Binding.target
    $targetFingerprint = Get-SquadConnectionTargetFingerprint -Provider $Binding.provider -ServerId $Binding.serverId -Target $targetNode
    $authRefDigest = Get-SquadConnectionAuthRefDigest -Provider $Binding.provider -AuthRef $Binding.authRef

    $namespaceKey = Get-SquadConnectionNamespaceKeyInternal `
        -SessionId $effectiveSessionId `
        -WorkspaceRootDigest $workspaceRootDigest `
        -SquadRootRel $squadRootRel `
        -MemberName $MemberName `
        -BindingId $Binding.bindingId `
        -TargetFingerprint $targetFingerprint `
        -AuthRefDigest $authRefDigest `
        -AdapterVersion $AdapterVersion

    $coreSnapshot = [ordered]@{
        schemaVersion       = '1.0'
        bindingId           = [string]$Binding.bindingId
        provider            = [string]$Binding.provider
        serverId            = [string]$Binding.serverId
        scope               = $Scope
        target              = $targetNode
        targetFingerprint   = $targetFingerprint
        authRef             = [string]$Binding.authRef
        authRefDigest       = $authRefDigest
        allowedRoles        = @($Binding.allowedRoles | ForEach-Object { [string]$_ })
        allowedConnectors   = @($Binding.allowedConnectors | ForEach-Object { [string]$_ })
        allowedOperations   = @($Binding.allowedOperations | ForEach-Object { [string]$_ })
        isolationMode       = [string]$Binding.isolationMode
        sessionId           = $effectiveSessionId
        workspaceRootDigest = $workspaceRootDigest
        squadRootRel        = $squadRootRel
        memberName          = [string]$MemberName
        namespaceKey        = $namespaceKey
    }

    $snapshotHash = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $coreSnapshot)
    $dispatchIdentityPayload = [ordered]@{
        snapshotHash = $snapshotHash
        role         = [string]$Role
        stage        = [string]$Stage
        capability   = [string]$Capability
        operation    = [string]$Operation
        connectorId  = [string]$ConnectorId
    }
    $dispatchIdentityDigest = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $dispatchIdentityPayload)

    $coreSnapshot['snapshotHash'] = $snapshotHash
    $coreSnapshot['dispatchIdentityDigest'] = $dispatchIdentityDigest

    return [pscustomobject]$coreSnapshot
}

function Test-SquadConnectionDispatchSnapshot {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Snapshot,

        [string]$ExpectedSnapshotHash = '',

        [string]$ExpectedDispatchIdentityDigest = '',

        [AllowNull()]
        $CurrentBinding = $null,

        [string]$Role = '',

        [string]$Stage = '',

        [string]$Capability = '',

        [string]$Operation = 'read',

        [string]$ConnectorId = ''
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $Snapshot) {
        return [pscustomobject][ordered]@{
            valid      = $false
            reasonCode = 'connection-identity-drift'
            errors     = @('Connection snapshot is null.')
        }
    }
    if ((Get-ObjectPropertyValue -Object $Snapshot -Name 'kind') -or
        (Get-ObjectPropertyValue -Object $Snapshot -Name 'routeDigest') -or
        (Get-ObjectPropertyValue -Object $Snapshot -Name 'profileId') -or
        (Get-ObjectPropertyValue -Object $Snapshot -Name 'schemaVersion') -ceq '2.0') {
        return [pscustomobject][ordered]@{
            valid      = $false
            reasonCode = 'connection-identity-drift'
            errors     = @('Artifact snapshots cannot satisfy a legacy connection proof.')
        }
    }

    try {
        $rawTarget = Get-ObjectPropertyValue -Object $Snapshot -Name 'target'
        $targetNode = if ($null -ne $rawTarget) { ConvertTo-SquadConnectionCanonicalNode -Value $rawTarget } else { $null }
        $provider = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'provider')
        $serverId = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'serverId')
        $authRef = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'authRef')
        $bindingId = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'bindingId')
        if ([string]::IsNullOrWhiteSpace($bindingId)) {
            $bindingId = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'connectionBindingId')
        }
        $scope = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'scope')
        $sessionId = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'sessionId')
        $workspaceRootDigest = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'workspaceRootDigest')
        $squadRootRel = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'squadRootRel')
        $memberName = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'memberName')
        $recordedTargetFp = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'targetFingerprint')
        $recordedAuthDigest = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'authRefDigest')
        $recordedSnapshotHash = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'snapshotHash')
        $hasFullCoreSnapshot = ($null -ne $rawTarget) -and (-not [string]::IsNullOrWhiteSpace($serverId)) -and (-not [string]::IsNullOrWhiteSpace($authRef))

        if ($hasFullCoreSnapshot) {
            $recomputedTargetFp = Get-SquadConnectionTargetFingerprint -Provider $provider -ServerId $serverId -Target $targetNode
            $recomputedAuthDigest = Get-SquadConnectionAuthRefDigest -Provider $provider -AuthRef $authRef
            $recomputedNsKey = Get-SquadConnectionNamespaceKeyInternal `
                -SessionId $sessionId `
                -WorkspaceRootDigest $workspaceRootDigest `
                -SquadRootRel $squadRootRel `
                -MemberName $memberName `
                -BindingId $bindingId `
                -TargetFingerprint $recomputedTargetFp `
                -AuthRefDigest $recomputedAuthDigest

            if ($recomputedTargetFp -ne $recordedTargetFp) {
                $errors.Add("Snapshot targetFingerprint drifted (expected '$recordedTargetFp', recomputed '$recomputedTargetFp').")
            }
            if ($recomputedAuthDigest -ne $recordedAuthDigest) {
                $errors.Add("Snapshot authRefDigest drifted.")
            }
            if ($recomputedNsKey -ne [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'namespaceKey')) {
                $errors.Add("Snapshot namespaceKey drifted.")
            }

            $coreSnapshot = [ordered]@{
                schemaVersion       = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'schemaVersion')
                bindingId           = $bindingId
                provider            = $provider
                serverId            = $serverId
                scope               = $scope
                target              = $targetNode
                targetFingerprint   = $recomputedTargetFp
                authRef             = $authRef
                authRefDigest       = $recomputedAuthDigest
                allowedRoles        = @(Get-ObjectPropertyValue -Object $Snapshot -Name 'allowedRoles' | ForEach-Object { [string]$_ })
                allowedConnectors   = @(Get-ObjectPropertyValue -Object $Snapshot -Name 'allowedConnectors' | ForEach-Object { [string]$_ })
                allowedOperations   = @(Get-ObjectPropertyValue -Object $Snapshot -Name 'allowedOperations' | ForEach-Object { [string]$_ })
                isolationMode       = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'isolationMode')
                sessionId           = $sessionId
                workspaceRootDigest = $workspaceRootDigest
                squadRootRel        = $squadRootRel
                memberName          = $memberName
                namespaceKey        = $recomputedNsKey
            }
            $recomputedSnapshotHash = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $coreSnapshot)
            if ($recomputedSnapshotHash -ne $recordedSnapshotHash) {
                $errors.Add("Snapshot hash integrity check failed (recorded '$recordedSnapshotHash', recomputed '$recomputedSnapshotHash').")
            }
        }
        else {
            if ($recordedTargetFp -notmatch '^sha256:[0-9a-f]{64}$') {
                $errors.Add("Snapshot targetFingerprint '$recordedTargetFp' is missing or malformed.")
            }
            if ($recordedSnapshotHash -notmatch '^sha256:[0-9a-f]{64}$') {
                $errors.Add("Snapshot hash '$recordedSnapshotHash' is missing or malformed.")
            }
            $recomputedTargetFp = $recordedTargetFp
            $recomputedAuthDigest = $recordedAuthDigest
            $recomputedSnapshotHash = $recordedSnapshotHash
        }
        if (-not [string]::IsNullOrWhiteSpace($ExpectedSnapshotHash) -and $recordedSnapshotHash -ne $ExpectedSnapshotHash) {
            $errors.Add("Snapshot hash '$recordedSnapshotHash' does not match pinned '$ExpectedSnapshotHash'.")
        }

        if (-not [string]::IsNullOrWhiteSpace($ExpectedDispatchIdentityDigest)) {
            $recordedDigest = [string](Get-ObjectPropertyValue -Object $Snapshot -Name 'dispatchIdentityDigest')
            if ($recordedDigest -ne $ExpectedDispatchIdentityDigest) {
                $errors.Add("Dispatch identity digest '$recordedDigest' does not match pinned '$ExpectedDispatchIdentityDigest'.")
            }
            if ($hasFullCoreSnapshot -and ($PSBoundParameters.ContainsKey('Role') -or $PSBoundParameters.ContainsKey('Stage') -or $PSBoundParameters.ContainsKey('Capability'))) {
                $recomputedDigestPayload = [ordered]@{
                    snapshotHash = $recomputedSnapshotHash
                    role         = [string]$Role
                    stage        = [string]$Stage
                    capability   = [string]$Capability
                    operation    = [string]$Operation
                    connectorId  = [string]$ConnectorId
                }
                $recomputedDigest = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $recomputedDigestPayload)
                if ($recomputedDigest -ne $ExpectedDispatchIdentityDigest) {
                    $errors.Add("Recomputed dispatchIdentityDigest '$recomputedDigest' does not match pinned '$ExpectedDispatchIdentityDigest'.")
                }
            }
        }

        if ($null -ne $CurrentBinding) {
            $currentTargetFp = Get-SquadConnectionTargetFingerprint -Provider $CurrentBinding.provider -ServerId $CurrentBinding.serverId -Target $CurrentBinding.target
            $currentAuthDigest = Get-SquadConnectionAuthRefDigest -Provider $CurrentBinding.provider -AuthRef $CurrentBinding.authRef
            $authMismatch = if (-not [string]::IsNullOrWhiteSpace($recomputedAuthDigest)) { $currentAuthDigest -ne $recomputedAuthDigest } else { $false }
            $providerMismatch = if (-not [string]::IsNullOrWhiteSpace($provider)) { [string]$CurrentBinding.provider -ne $provider } else { $false }
            if ([string]$CurrentBinding.bindingId -ne $bindingId -or $providerMismatch -or $currentTargetFp -ne $recomputedTargetFp -or $authMismatch) {
                $errors.Add("Current binding '$($CurrentBinding.bindingId)' drifted from pinned snapshot binding '$bindingId'.")
            }
        }
    }
    catch {
        $errors.Add("Snapshot verification failed: $($_.Exception.Message)")
    }

    return [pscustomobject][ordered]@{
        valid      = ($errors.Count -eq 0)
        reasonCode = if ($errors.Count -eq 0) { 'ok' } else { 'connection-identity-drift' }
        errors     = @($errors)
    }
}

function Get-SquadConnectionHierarchyPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [string]$SquadRoot = '.copilot-tracking/squad',
        [string]$MemberName = ''
    )

    $repoFull = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
    $squadCheck = Test-SquadPathSafeWithinRoot -RepoRoot $repoFull -CandidatePath $SquadRoot
    if (-not $squadCheck.isSafe) {
        return [pscustomobject]@{
            isSafe    = $false
            error     = $squadCheck.error
            member    = $null
            squad     = $null
            workspace = $null
        }
    }

    $squadFull = $squadCheck.fullPath
    $effectiveMember = $MemberName
    $squadRootForConn = $squadFull

    # Detect if SquadRoot already points inside .copilot-tracking/squad/members/<member>
    $normalizedRel = $squadFull.Substring($repoFull.Length).TrimStart('\', '/').Replace('\', '/')
    if ($normalizedRel -match '^(?<fedRoot>.+?)/members/(?<memberSlug>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
        $squadRootForConn = Join-Path $repoFull ($Matches['fedRoot'] -replace '/', [System.IO.Path]::DirectorySeparatorChar)
        if (-not [string]::IsNullOrWhiteSpace($effectiveMember) -and $effectiveMember -cne $Matches['memberSlug']) {
            return [pscustomobject]@{
                isSafe    = $false
                error     = "SquadRoot member '$($Matches['memberSlug'])' does not match MemberName '$effectiveMember'."
                member    = $null
                squad     = $null
                workspace = $null
            }
        }
        if ([string]::IsNullOrWhiteSpace($effectiveMember)) {
            $effectiveMember = $Matches['memberSlug']
        }
    }

    $memberConnPath = $null
    if (-not [string]::IsNullOrWhiteSpace($effectiveMember)) {
        if ($effectiveMember -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            return [pscustomobject]@{
                isSafe    = $false
                error     = "Invalid member name '$effectiveMember'."
                member    = $null
                squad     = $null
                workspace = $null
            }
        }
        $memberCandidate = Join-Path $squadRootForConn "members/$effectiveMember/connections.json"
        $memberCheck = Test-SquadPathSafeWithinRoot -RepoRoot $repoFull -CandidatePath $memberCandidate
        if (-not $memberCheck.isSafe) {
            return [pscustomobject]@{
                isSafe    = $false
                error     = $memberCheck.error
                member    = $null
                squad     = $null
                workspace = $null
            }
        }
        $memberConnPath = $memberCheck.fullPath

        $federationPath = Join-Path $squadRootForConn 'federation.md'
        if (Test-Path -LiteralPath $federationPath -PathType Leaf) {
            $memberRegistered = $false
            foreach ($line in @([IO.File]::ReadAllLines($federationPath))) {
                if ($line -match '^\|\s*(?<member>[a-z0-9]+(?:-[a-z0-9]+)*)\s*\|(?:[^|]*\|)*\s*in-repo\s*\|\s*(?<location>members/[a-z0-9]+(?:-[a-z0-9]+)*/?)\s*\|') {
                    if ($Matches['member'] -ceq $effectiveMember -and
                        ($Matches['location'] -replace '\\', '/').TrimEnd('/') -ceq "members/$effectiveMember") {
                        $memberRegistered = $true
                        break
                    }
                }
            }
            if (-not $memberRegistered) {
                return [pscustomobject]@{
                    isSafe    = $false
                    error     = "Member '$effectiveMember' is not registered as an in-repository federation member."
                    member    = $null
                    squad     = $null
                    workspace = $null
                }
            }
        }
    }

    $squadConnCandidate = Join-Path $squadRootForConn 'connections.json'
    $squadConnCheck = Test-SquadPathSafeWithinRoot -RepoRoot $repoFull -CandidatePath $squadConnCandidate
    if (-not $squadConnCheck.isSafe) {
        return [pscustomobject]@{
            isSafe    = $false
            error     = $squadConnCheck.error
            member    = $null
            squad     = $null
            workspace = $null
        }
    }

    $workspaceConnCandidate = Join-Path $repoFull '.copilot-tracking/squad/workspace-connections.json'
    $workspaceConnCheck = Test-SquadPathSafeWithinRoot -RepoRoot $repoFull -CandidatePath $workspaceConnCandidate
    if (-not $workspaceConnCheck.isSafe) {
        return [pscustomobject]@{
            isSafe    = $false
            error     = $workspaceConnCheck.error
            member    = $null
            squad     = $null
            workspace = $null
        }
    }

    return [pscustomobject][ordered]@{
        isSafe             = $true
        error              = $null
        effectiveMember    = $effectiveMember
        effectiveSquadRoot = $squadRootForConn
        member             = $memberConnPath
        squad              = $squadConnCheck.fullPath
        workspace          = $workspaceConnCheck.fullPath
    }
}

function Get-SquadArtifactRegistryPaths {
    <#
    .SYNOPSIS
        Returns the artifact registry file paths for the active connection hierarchy.
    .DESCRIPTION
        Each scope keeps artifact bindings, routes and read sets in a separate file
        beside its connections.json: <member>/artifact-connections.json,
        <squadRoot>/artifact-connections.json and
        .copilot-tracking/squad/workspace-artifact-connections.json. The ordinary
        connections.json 1.0 files are never rewritten for artifact intent.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [string]$SquadRoot = '.copilot-tracking/squad',
        [string]$MemberName = ''
    )

    $hierarchy = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot -SquadRoot $SquadRoot -MemberName $MemberName
    if (-not $hierarchy.isSafe) {
        return [pscustomobject][ordered]@{
            isSafe             = $false
            error              = $hierarchy.error
            effectiveMember    = $null
            effectiveSquadRoot = $null
            member             = $null
            squad              = $null
            workspace          = $null
        }
    }

    $repoFull = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
    $mapped = [ordered]@{}
    foreach ($scope in @('member', 'squad', 'workspace')) {
        $legacyPath = $hierarchy.$scope
        if ([string]::IsNullOrWhiteSpace($legacyPath)) {
            $mapped[$scope] = $null
            continue
        }
        $fileName = if ($scope -eq 'workspace') { 'workspace-artifact-connections.json' } else { 'artifact-connections.json' }
        $candidate = Join-Path (Split-Path -Parent $legacyPath) $fileName
        $check = Test-SquadPathSafeWithinRoot -RepoRoot $repoFull -CandidatePath $candidate
        if (-not $check.isSafe) {
            return [pscustomobject][ordered]@{
                isSafe             = $false
                error              = $check.error
                effectiveMember    = $null
                effectiveSquadRoot = $null
                member             = $null
                squad              = $null
                workspace          = $null
            }
        }
        $mapped[$scope] = $check.fullPath
    }

    return [pscustomobject][ordered]@{
        isSafe             = $true
        error              = $null
        effectiveMember    = $hierarchy.effectiveMember
        effectiveSquadRoot = $hierarchy.effectiveSquadRoot
        member             = $mapped['member']
        squad              = $mapped['squad']
        workspace          = $mapped['workspace']
    }
}

function New-SquadArtifactSnapshot {
    param($Binding, $Route, [string]$RouteScope, [string]$SourceScope, [string]$RepoRoot, [string]$SquadRoot,
        [string]$MemberName, [string]$SessionId, [string]$Role, [string]$Stage,
        [string]$ConnectorId, [string]$Operation, [string]$PrincipalDigest,
        [string]$AclRevision, [string]$PolicyRevision, [string]$ReadSetId = '',
        [string]$SourceSelector = '', [string]$ReadSetDigest = '')
    $collection = Get-ObjectPropertyValue $Route 'collection'
    $target = Get-ObjectPropertyValue $Binding 'target'
    $profile = Get-ObjectPropertyValue $Binding 'profile'
    $targetFp = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        profile = $profile; target = $target
    }))
    $workspaceRoot = $RepoRoot.Replace('\', '/')
    $workspaceRoot = if (-not $IsWindows -and $workspaceRoot -cmatch '^[A-Za-z]:/') {
        $workspaceRoot.TrimEnd('/')
    } else {
        [IO.Path]::GetFullPath($RepoRoot).Replace('\', '/').TrimEnd('/')
    }
    $dispatchDigest = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        sessionId = $SessionId; workspaceRoot = $workspaceRoot; squadRoot = $SquadRoot; memberName = $MemberName; role = $Role; stage = $Stage; connectorId = $ConnectorId
    }))
    $core = [ordered]@{
        connectionBindingId = [string](Get-ObjectPropertyValue $Binding 'bindingId'); routeScope = $RouteScope; bindingScope = $SourceScope
        routeDigest = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $(if ($ReadSetId) {
            [ordered]@{ route = $Route; selector = $SourceSelector; collection = $collection }
        } else { $Route }))
        profileId = [string](Get-ObjectPropertyValue $profile 'id'); profileVersion = [string](Get-ObjectPropertyValue $profile 'version'); operationVersion = '1.0'; targetFingerprint = $targetFp; audience = [string](Get-ObjectPropertyValue $target 'audience'); namespaceKey = ''; kind = [string](Get-ObjectPropertyValue $collection 'kind'); scopeKind = [string](Get-ObjectPropertyValue $collection 'scopeKind'); boundaryId = [string](Get-ObjectPropertyValue $collection 'boundaryId'); collectionId = [string](Get-ObjectPropertyValue $collection 'collectionId'); operation = $Operation; principalDigest = $PrincipalDigest; aclRevision = $AclRevision; policyRevision = $PolicyRevision; dispatchIdentityDigest = $dispatchDigest
    }
    if ($ReadSetId) { $core['readSetId'] = $ReadSetId; $core['readSetDigest'] = $ReadSetDigest }
    $nsHash = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
        bindingId = $core.connectionBindingId; targetFingerprint = $targetFp; collection = $collection; routeScope = $RouteScope; bindingScope = $SourceScope; bindingDigest = (Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $Binding))
        authRefDigest =
            (Get-SquadConnectionSha256 -Text "authRef:$($core.profileId):$($Binding.authRef)")
        principalDigest = $PrincipalDigest; aclRevision = $AclRevision; policyRevision = $PolicyRevision; dispatchIdentityDigest = $dispatchDigest
    }))
    $core['namespaceKey'] = 'ns-' + $nsHash.Substring(7, 16)
    $core['snapshotHash'] = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $core)
    return [pscustomobject]$core
}

function Test-SquadArtifactSnapshot {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Snapshot, [Parameter(Mandatory)]$Current,
        [string]$ExpectedSnapshotHash = '')
    $hashes = [Collections.Generic.List[string]]::new()
    foreach ($candidate in @($Snapshot, $Current)) {
        $shape = Test-SquadArtifactContract -Name 'artifact-operation.v1' -Value ([ordered]@{
            schemaVersion = '1.0'; type = 'result'; operationId = 'snapshot-check'; snapshot = $candidate; result = [ordered]@{ status = 'unknown' }
        })
        if (-not $shape.valid) { return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-identity-drift' } }
        $node = ConvertTo-SquadConnectionCanonicalNode -Value $candidate
        $hash = [string](Get-ObjectPropertyValue $node 'snapshotHash')
        $node.Remove('snapshotHash')
        if ($hash -cne (Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $node))) {
            return [pscustomobject]@{ valid = $false; reasonCode = 'artifact-identity-drift' }
        }
        $hashes.Add($hash)
    }
    $valid = $hashes[0] -ceq $hashes[1] -and
        ($ExpectedSnapshotHash -eq '' -or $hashes[0] -ceq $ExpectedSnapshotHash)
    return [pscustomobject]@{ valid = $valid; reasonCode = $(if ($valid) { 'ok' } else { 'artifact-identity-drift' }) }
}

function Find-SquadArtifactRouteInHierarchy {
    param($Docs, [string]$CollectionKey, [string]$Selector, [string]$Operation, [string]$ConnectorId)
    foreach ($connectorOnly in @($true, $false)) {
        if ($connectorOnly -and -not $ConnectorId) { continue }
        foreach ($scope in @('member', 'squad', 'workspace')) {
            if (-not $Docs.Contains($scope) -or $Docs[$scope].schemaVersion -cne '2.0') { continue }
            $matching = @($Docs[$scope].artifactRoutes | Where-Object {
                (Get-SquadArtifactCollectionKey $_.collection) -ceq $CollectionKey -and
                $_.operation -ceq $Operation -and $_.selector -ceq $Selector -and
                $(if ($connectorOnly) { (Get-ObjectPropertyValue $_ 'connectorId') -ceq $ConnectorId }
                    else { -not (Get-ObjectPropertyValue $_ 'connectorId') })
            })
            if ($matching.Count -gt 1) { return [pscustomobject]@{ status = 'ambiguous'; scope = $scope } }
            if ($matching.Count -eq 1) {
                return [pscustomobject]@{ status = 'selected'; route = $matching[0]; scope = $scope }
            }
        }
    }
    return [pscustomobject]@{ status = 'missing' }
}

function Resolve-SquadArtifactBindingInternal {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoRoot, [string]$SquadRoot = '.copilot-tracking/squad',
        [string]$MemberName = '', [string]$Role = '', [string]$Stage = '',
        [string]$ConnectorId = '', [string]$ConnectorBindingId = '',
        [Parameter(Mandatory)][string]$Kind, [Parameter(Mandatory)][string]$ScopeKind,
        [Parameter(Mandatory)][string]$BoundaryId, [Parameter(Mandatory)][string]$CollectionId,
        [Parameter(Mandatory)][string]$Selector, [Parameter(Mandatory)][string]$Operation,
        [string]$RequestedBindingId = '', [string]$OverrideSource = 'interactive',
        [string]$SessionId = '', [string]$SessionIdSource = 'trusted',
        [string]$PrincipalDigest = '', [string]$AclRevision = '', [string]$PolicyRevision = '',
        [switch]$AllowReadSet)
    $blocked = {
        param([string]$Code, [string]$Scope = 'none')
        [pscustomobject]@{ status = 'blocked'; reasonCode = $Code; scope = $Scope; binding = $null
            snapshot = $null; readSet = @(); admission = 'disabled'; errors = @($Code) }
    }
    if ($Kind -cnotin $script:ArtifactKinds -or $Operation -cnotin $script:ArtifactOperations -or
        $ScopeKind -cnotin @('private', 'project', 'organization', 'global') -or
        $BoundaryId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $BoundaryId.Length -gt 64 -or
        $CollectionId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $CollectionId.Length -gt 64 -or
        $Selector -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $Selector.Length -gt 64 -or
        $AclRevision -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
        $PolicyRevision -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or
        $PrincipalDigest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
        ($RequestedBindingId -and ($RequestedBindingId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $RequestedBindingId.Length -gt 64))) {
        return & $blocked 'artifact-invalid-intent'
    }
    if ($Kind -ceq 'project-history' -or
        ($Kind -ceq 'global-learning' -and $ScopeKind -cne 'global') -or
        ($Kind -ceq 'learning' -and $ScopeKind -cnotin @('private', 'project', 'organization')) -or
        ($ScopeKind -ceq 'private')) { return & $blocked 'artifact-unauthorized-kind' }
    if ($OverrideSource -cnotin @('interactive', 'workflow')) { return & $blocked 'artifact-untrusted-selector' }
    try { $session = Get-SquadHostSessionScopeId -SessionId $SessionId -SessionIdSource $SessionIdSource -WorkspaceRoot $RepoRoot }
    catch { return & $blocked 'artifact-untrusted-selector' }
    $paths = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot -SquadRoot $SquadRoot -MemberName $MemberName
    if (-not $paths.isSafe) { return & $blocked 'artifact-invalid-schema' }
    $artifactPaths = Get-SquadArtifactRegistryPaths -RepoRoot $RepoRoot -SquadRoot $SquadRoot -MemberName $MemberName
    if (-not $artifactPaths.isSafe) { return & $blocked 'artifact-invalid-schema' }
    # Artifact routes come only from the separate artifact registry files. The
    # connections.json 1.0 files are read solely to refuse an ordinary binding ID.
    $docs = [ordered]@{}
    $legacyIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $lock = Enter-SquadConnectionTreeLock -RepoRoot $RepoRoot
    try {
        foreach ($scope in @('member', 'squad', 'workspace')) {
            $legacyPath = $paths.$scope
            if ($legacyPath -and (Test-Path -LiteralPath $legacyPath -PathType Leaf)) {
                $legacyDoc = Test-SquadConnectionBindingSchema -Path $legacyPath -RepoRoot $RepoRoot -ExpectedScope $scope
                if (-not $legacyDoc.valid) { return & $blocked $legacyDoc.reasonCode $scope }
                foreach ($legacyBinding in @($legacyDoc.bindings)) { $null = $legacyIds.Add([string]$legacyBinding.bindingId) }
            }
            $path = $artifactPaths.$scope
            if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            $doc = Test-SquadArtifactRegistry -Path $path -RepoRoot $RepoRoot -ExpectedScope $scope
            if (-not $doc.valid) { return & $blocked $doc.reasonCode $scope }
            $docs[$scope] = $doc
        }
    }
    finally { Exit-SquadConnectionTreeLock -RepoRoot $RepoRoot -Lock $lock }
    $collectionKey = Get-SquadArtifactCollectionKey ([ordered]@{
        kind = $Kind; scopeKind = $ScopeKind; boundaryId = $BoundaryId; collectionId = $CollectionId
    })
    # Parent and source use identical connector precedence; denies do not fall back.
    $match = Find-SquadArtifactRouteInHierarchy -Docs $docs -CollectionKey $collectionKey `
        -Selector $Selector -Operation $Operation -ConnectorId $ConnectorId
    if ($match.status -eq 'ambiguous') { return & $blocked 'artifact-ambiguous-route' $match.scope }
    if ($match.status -eq 'missing') { return & $blocked 'artifact-route-not-found' }
    $selected = $match.route; $selectedScope = $match.scope
    if (Get-ObjectPropertyValue $selected 'deny') { return & $blocked 'artifact-route-denied' $selectedScope }
    if ($ConnectorBindingId -and ((Get-ObjectPropertyValue $selected 'connectorId') -cne $ConnectorId -or
        (Get-ObjectPropertyValue $selected 'connectionBindingId') -cne $ConnectorBindingId)) { return & $blocked 'artifact-cross-authority' $selectedScope }
    if ($RequestedBindingId -and (Get-ObjectPropertyValue $selected 'connectionBindingId') -cne $RequestedBindingId) {
        return & $blocked 'artifact-route-denied' $selectedScope
    }
    $routes = @($selected)
    $readSetId = [string](Get-ObjectPropertyValue $selected 'readSetId')
    $readSetDigest = ''
    if ($readSetId) {
        if (-not $AllowReadSet -or $Operation -cnotin @('read', 'query')) {
            return & $blocked 'artifact-read-set-not-ordinary' $selectedScope
        }
        $sets = @($docs[$selectedScope].readSets | Where-Object { $_.setId -ceq $readSetId })
        if ($sets.Count -ne 1) { return & $blocked 'artifact-invalid-read-set' $selectedScope }
        $readSetDigest = Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value ([ordered]@{
            route = $selected; readSetId = $readSetId; sources = @($sets[0].sources)
        }))
        $routes = @($sets[0].sources | ForEach-Object {
            [pscustomobject]@{ collection = $_.collection; connectionBindingId = $_.connectionBindingId; selector = $_.selector }
        })
    }
    $resolved = [Collections.Generic.List[object]]::new()
    foreach ($route in $routes) {
        $sourceCollection = Get-ObjectPropertyValue $route 'collection'
        if ($sourceCollection.kind -cne $Kind -or $sourceCollection.scopeKind -cne $ScopeKind -or
            $sourceCollection.boundaryId -cne $BoundaryId) {
            return & $blocked 'artifact-invalid-read-set' $selectedScope
        }
        $id = [string](Get-ObjectPropertyValue $route 'connectionBindingId')
        $found = [Collections.Generic.List[object]]::new()
        if ($legacyIds.Contains($id)) { return & $blocked 'artifact-cross-authority' $selectedScope }
        foreach ($scope in @('member', 'squad', 'workspace')) {
            if (-not $docs.Contains($scope)) { continue }
            foreach ($binding in @($docs[$scope].artifactBindings | Where-Object { $_.bindingId -ceq $id })) {
                $found.Add([pscustomobject]@{ binding = $binding; scope = $scope })
            }
        }
        if ($found.Count -ne 1) { return & $blocked $(if ($found.Count) { 'artifact-shadowed-binding' } else { 'artifact-binding-not-found' }) $selectedScope }
        $scopeOrder = @('member', 'squad', 'workspace')
        if ([Array]::IndexOf($scopeOrder, [string]$found[0].scope) -lt
            [Array]::IndexOf($scopeOrder, $selectedScope)) {
            return & $blocked 'artifact-cross-authority' $selectedScope
        }
        $binding = $found[0].binding
        $grantKey = Get-SquadArtifactCollectionKey $route.collection
        $grants = @($binding.grants | Where-Object { (Get-SquadArtifactCollectionKey $_.collection) -ceq $grantKey -and $_.operations -ccontains $Operation })
        if ($grants.Count -ne 1 -or $binding.status -cne 'configured-disabled' -or
            $binding.allowedRoles -cnotcontains $Role -and $binding.allowedRoles -cnotcontains '*' -or
            $ConnectorId -and $binding.allowedConnectors -cnotcontains $ConnectorId -and $binding.allowedConnectors -cnotcontains '*') {
            return & $blocked 'artifact-unauthorized-operation' $selectedScope
        }
        if ($Operation -ceq 'query' -and $binding.profile.id -cnotin @('fake-artifact', 'foundry-iq') -or
            $Operation -ceq 'propose' -and $binding.allowedRoles -cnotcontains 'moderator') {
            return & $blocked 'artifact-unauthorized-operation' $selectedScope
        }
        $sourceRoute = $route
        if ($readSetId) {
            $sourceMatch = Find-SquadArtifactRouteInHierarchy -Docs $docs -CollectionKey $grantKey `
                -Selector $route.selector -Operation $Operation -ConnectorId $ConnectorId
            if ($sourceMatch.status -eq 'ambiguous') { return & $blocked 'artifact-invalid-read-set' $selectedScope }
            $sourceRoute = if ($sourceMatch.status -eq 'selected') { $sourceMatch.route } else { $null }
            if ($null -ne $sourceRoute -and
                ((Get-ObjectPropertyValue $sourceRoute 'deny') -or
                    (Get-ObjectPropertyValue $sourceRoute 'connectionBindingId') -cne $id)) {
                return & $blocked 'artifact-invalid-read-set' $selectedScope
            }
            if ($null -eq $sourceRoute) {
                $sourceRoute = [ordered]@{ collection = $sourceCollection; operation = $Operation
                    selector = $route.selector; connectionBindingId = $id }
            }
        }
        $boundTenant = [string]$binding.target.tenantBoundaryId
        if ($boundTenant -cne $BoundaryId) { return & $blocked 'artifact-invalid-read-set' $selectedScope }
        $resolved.Add([pscustomobject]@{
            binding = [pscustomobject]@{
                bindingId = $binding.bindingId; profileId = $binding.profile.id; status = $binding.status
            }
            snapshot = New-SquadArtifactSnapshot -Binding $binding -Route $sourceRoute -RouteScope $selectedScope -SourceScope $found[0].scope `
                -RepoRoot $RepoRoot -SquadRoot $paths.effectiveSquadRoot -MemberName $paths.effectiveMember `
                -SessionId $session -Role $Role -Stage $Stage -ConnectorId $ConnectorId `
                -Operation $Operation -PrincipalDigest $PrincipalDigest -AclRevision $AclRevision `
                -PolicyRevision $PolicyRevision -ReadSetId $readSetId -SourceSelector $route.selector -ReadSetDigest $readSetDigest
        })
    }
    return [pscustomobject]@{
        status = 'resolved'; reasonCode = 'ok'; scope = $selectedScope; admission = 'disabled'
        binding = $(if ($readSetId) { $null } else { $resolved[0].binding })
        snapshot = $(if ($readSetId) { $null } else { $resolved[0].snapshot })
        readSet = $(if ($readSetId) { @($resolved.ToArray()) } else { @() }); errors = @()
    }
}

function Test-SquadBindingAuthorization {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Binding,
        [Parameter(Mandatory)][string]$Scope,
        [string]$Role = '',
        [string]$ConnectorId = '',
        [string]$Operation = 'read'
    )

    if ($Binding.status -in $script:PendingBindingStatuses) {
        return [pscustomobject]@{
            authorized = $false
            reasonCode = 'pending-connection-binding-298'
            error      = "Binding '$($Binding.bindingId)' at scope '$Scope' is marked '$($Binding.status)' and cannot be used until configured."
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Role)) {
        $roleNorm = $Role.Trim().ToLowerInvariant()
        $shortRole = $roleNorm -replace '^squad-', ''
        $roleAllowed = ($Binding.allowedRoles -contains '*') -or ($Binding.allowedRoles -contains $roleNorm) -or ($Binding.allowedRoles -contains $shortRole) -or ($Binding.allowedRoles -contains "squad-$shortRole")
        if (-not $roleAllowed) {
            return [pscustomobject]@{
                authorized = $false
                reasonCode = 'connection-binding-unauthorized-role'
                error      = "Role '$Role' is not authorized for binding '$($Binding.bindingId)' at scope '$Scope' (allowedRoles: $($Binding.allowedRoles -join ', '))."
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($ConnectorId)) {
        $connNorm = $ConnectorId.Trim().ToLowerInvariant()
        $connAllowed = ($Binding.allowedConnectors -contains '*') -or ($Binding.allowedConnectors -contains $connNorm)
        if (-not $connAllowed) {
            return [pscustomobject]@{
                authorized = $false
                reasonCode = 'connection-binding-unauthorized-connector'
                error      = "Connector '$ConnectorId' is not authorized for binding '$($Binding.bindingId)' at scope '$Scope' (allowedConnectors: $($Binding.allowedConnectors -join ', '))."
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Operation)) {
        $opNorm = $Operation.Trim().ToLowerInvariant()
        if ($Binding.allowedOperations -notcontains $opNorm) {
            return [pscustomobject]@{
                authorized = $false
                reasonCode = 'connection-binding-unauthorized-operation'
                error      = "Operation '$Operation' is not permitted by binding '$($Binding.bindingId)' at scope '$Scope' (allowedOperations: $($Binding.allowedOperations -join ', '))."
            }
        }
        if ($Binding.isolationMode -eq 'legacy-single-target' -and $opNorm -in $script:MutatingConnectionOperations) {
            return [pscustomobject]@{
                authorized = $false
                reasonCode = 'connection-binding-unauthorized-operation'
                error      = "Mutating operation '$Operation' is forbidden under isolationMode 'legacy-single-target' on binding '$($Binding.bindingId)'."
            }
        }
    }

    return [pscustomobject]@{
        authorized = $true
        reasonCode = 'ok'
        error      = $null
    }
}

function Select-BindingFromScopeDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$ScopeDoc,
        [Parameter(Mandatory)][string]$ScopeName,
        [string]$ExplicitBindingId = '',
        [string]$Role = '',
        [string]$ConnectorId = '',
        [string]$Capability = '',
        [string]$Provider = '',
        [string]$Purpose = ''
    )

    $bindings = @($ScopeDoc.bindings)
    if ($bindings.Count -eq 0) {
        return [pscustomobject]@{ matched = $false; blocked = $false; binding = $null; reasonCode = 'none'; error = $null }
    }

    if (-not [string]::IsNullOrWhiteSpace($ExplicitBindingId)) {
        $found = @($bindings | Where-Object { $_.bindingId -eq $ExplicitBindingId })
        if ($found.Count -eq 1) {
            return [pscustomobject]@{ matched = $true; blocked = $false; binding = $found[0]; reasonCode = 'ok'; error = $null }
        }
        return [pscustomobject]@{ matched = $false; blocked = $false; binding = $null; reasonCode = 'none'; error = $null }
    }

    # Check explicit defaults in order: connector -> role -> capability -> provider
    $defaults = $ScopeDoc.defaultBindings
    $defaultCandidateId = $null
    if (-not [string]::IsNullOrWhiteSpace($ConnectorId) -and $null -ne $defaults.connectors) {
        $defaultCandidateId = Get-ObjectPropertyValue -Object $defaults.connectors -Name $ConnectorId
    }
    if ([string]::IsNullOrWhiteSpace($defaultCandidateId) -and -not [string]::IsNullOrWhiteSpace($Role) -and $null -ne $defaults.roles) {
        $defaultCandidateId = Get-ObjectPropertyValue -Object $defaults.roles -Name $Role
        if ([string]::IsNullOrWhiteSpace($defaultCandidateId)) {
            $shortRole = $Role -replace '^squad-', ''
            $defaultCandidateId = Get-ObjectPropertyValue -Object $defaults.roles -Name $shortRole
        }
    }
    if ([string]::IsNullOrWhiteSpace($defaultCandidateId) -and -not [string]::IsNullOrWhiteSpace($Capability) -and $null -ne $defaults.capabilities) {
        $defaultCandidateId = Get-ObjectPropertyValue -Object $defaults.capabilities -Name $Capability
    }
    if ([string]::IsNullOrWhiteSpace($defaultCandidateId) -and -not [string]::IsNullOrWhiteSpace($Provider) -and $null -ne $defaults.providers) {
        $defaultCandidateId = Get-ObjectPropertyValue -Object $defaults.providers -Name $Provider
    }

    if (-not [string]::IsNullOrWhiteSpace($defaultCandidateId)) {
        $found = @($bindings | Where-Object { $_.bindingId -eq $defaultCandidateId })
        if ($found.Count -eq 1) {
            $candidate = $found[0]
            if (-not [string]::IsNullOrWhiteSpace($Provider) -and $candidate.provider -ne $Provider) {
                return [pscustomobject]@{
                    matched    = $false
                    blocked    = $true
                    binding    = $null
                    reasonCode = 'connection-binding-invalid-schema'
                    error      = "Default binding '$defaultCandidateId' at scope '$ScopeName' has provider '$($candidate.provider)', expected '$Provider'."
                }
            }
            return [pscustomobject]@{ matched = $true; blocked = $false; binding = $candidate; reasonCode = 'ok'; error = $null }
        }
    }

    # Filter candidate bindings at this scope
    $candidates = @($bindings)
    if (-not [string]::IsNullOrWhiteSpace($Provider)) {
        $candidates = @($candidates | Where-Object { $_.provider -eq $Provider })
    }
    elseif ([string]::IsNullOrWhiteSpace($Capability) -and [string]::IsNullOrWhiteSpace($Purpose)) {
        # When no provider, capability, or purpose was requested, only match bindings that explicitly
        # list the connectorId or role (wildcard bindings apply only when a provider/capability is requested).
        $candidates = @(
            $candidates | Where-Object {
                if (-not [string]::IsNullOrWhiteSpace($ConnectorId)) {
                    return ($_.allowedConnectors -contains $ConnectorId)
                }
                if (-not [string]::IsNullOrWhiteSpace($Role)) {
                    $shortRole = $Role -replace '^squad-', ''
                    return ($_.allowedRoles -contains $Role) -or ($_.allowedRoles -contains $shortRole) -or ($_.allowedRoles -contains "squad-$shortRole")
                }
                return $false
            }
        )
    }
    if (-not [string]::IsNullOrWhiteSpace($Purpose)) {
        $candidates = @(
            $candidates | Where-Object {
                $tPurpose = Get-ObjectPropertyValue -Object $_.target -Name 'purpose'
                [string]::IsNullOrWhiteSpace($tPurpose) -or $tPurpose -eq $Purpose
            }
        )
    }
    if ($candidates.Count -eq 0) {
        return [pscustomobject]@{ matched = $false; blocked = $false; binding = $null; reasonCode = 'none'; error = $null }
    }
    if ($candidates.Count -eq 1) {
        return [pscustomobject]@{ matched = $true; blocked = $false; binding = $candidates[0]; reasonCode = 'ok'; error = $null }
    }

    # If multiple candidates exist for the provider, check if narrowing by role/connector leaves a single binding;
    # only when multiple candidates still match (or neither matches) is it ambiguous at this scope.
    $roleFiltered = @(
        $candidates | Where-Object {
            if (-not [string]::IsNullOrWhiteSpace($ConnectorId)) {
                return ($_.allowedConnectors -contains '*') -or ($_.allowedConnectors -contains $ConnectorId)
            }
            if (-not [string]::IsNullOrWhiteSpace($Role)) {
                $shortRole = $Role -replace '^squad-', ''
                return ($_.allowedRoles -contains '*') -or ($_.allowedRoles -contains $Role) -or ($_.allowedRoles -contains $shortRole) -or ($_.allowedRoles -contains "squad-$shortRole")
            }
            return $true
        }
    )

    if ($roleFiltered.Count -eq 1 -and (-not [string]::IsNullOrWhiteSpace($Role) -or -not [string]::IsNullOrWhiteSpace($ConnectorId))) {
        return [pscustomobject]@{ matched = $true; blocked = $false; binding = $roleFiltered[0]; reasonCode = 'ok'; error = $null }
    }

    if ($roleFiltered.Count -gt 1 -and (-not [string]::IsNullOrWhiteSpace($Role) -or -not [string]::IsNullOrWhiteSpace($ConnectorId))) {
        $specificRoleMatches = @(
            $candidates | Where-Object {
                if (-not [string]::IsNullOrWhiteSpace($Role)) {
                    $shortRole = $Role -replace '^squad-', ''
                    return ($_.allowedRoles -contains $Role) -or ($_.allowedRoles -contains $shortRole) -or ($_.allowedRoles -contains "squad-$shortRole")
                }
                if (-not [string]::IsNullOrWhiteSpace($ConnectorId)) {
                    return ($_.allowedConnectors -contains $ConnectorId)
                }
                return $false
            }
        )
        if ($specificRoleMatches.Count -eq 1) {
            return [pscustomobject]@{ matched = $true; blocked = $false; binding = $specificRoleMatches[0]; reasonCode = 'ok'; error = $null }
        }
    }

    $candidateIds = ($candidates | ForEach-Object { $_.bindingId }) -join ', '
    return [pscustomobject]@{
        matched    = $false
        blocked    = $true
        binding    = $null
        reasonCode = 'connection-binding-ambiguous'
        error      = "Multiple candidate bindings ($candidateIds) match at scope '$ScopeName' without an explicit defaultBindings entry or request override."
    }
}

function ConvertFrom-RequestedConnectionOverride {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$RequestedConnectionBinding = '',
        [string]$Role = ''
    )

    if ([string]::IsNullOrWhiteSpace($RequestedConnectionBinding)) {
        return [pscustomobject]@{ hasOverride = $false; bindingId = ''; isValidFormat = $true; error = $null }
    }

    $raw = $RequestedConnectionBinding.Trim()
    if ($raw -match '^connection=(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
        return [pscustomobject]@{ hasOverride = $true; bindingId = $Matches['id']; isValidFormat = $true; error = $null }
    }
    if ($raw -match '^(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
        return [pscustomobject]@{ hasOverride = $true; bindingId = $Matches['id']; isValidFormat = $true; error = $null }
    }

    $pairs = $raw -split '[,;\s]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $roleNorm = if ([string]::IsNullOrWhiteSpace($Role)) { '' } else { ($Role.Trim().ToLowerInvariant() -replace '^squad-', '') }
    $wildcardId = ''
    foreach ($pair in $pairs) {
        if ($pair -match '^(?:connection:)?(?<r>[a-z0-9-]+)=(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
            $pairRole = $Matches['r'] -replace '^squad-', ''
            if ($pairRole -eq 'connection') {
                $wildcardId = $Matches['id']
            }
            elseif (-not [string]::IsNullOrWhiteSpace($roleNorm) -and $pairRole -eq $roleNorm) {
                return [pscustomobject]@{ hasOverride = $true; bindingId = $Matches['id']; isValidFormat = $true; error = $null }
            }
            elseif ([string]::IsNullOrWhiteSpace($roleNorm) -and [string]::IsNullOrWhiteSpace($wildcardId)) {
                $wildcardId = $Matches['id']
            }
        }
        else {
            return [pscustomobject]@{
                hasOverride   = $true
                bindingId     = ''
                isValidFormat = $false
                error         = "Invalid connection override token '$pair'."
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($wildcardId)) {
        return [pscustomobject]@{ hasOverride = $true; bindingId = $wildcardId; isValidFormat = $true; error = $null }
    }

    return [pscustomobject]@{ hasOverride = $false; bindingId = ''; isValidFormat = $true; error = $null }
}

function Resolve-SquadConnectionBindingInternal {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$RepoRoot,

        [string]$SquadRoot = '.copilot-tracking/squad',

        [string]$MemberName = '',

        [string]$Role = '',

        [string]$Stage = '',

        [string]$Capability = '',

        [string]$Provider = '',

        [string]$Purpose = '',

        [ValidateSet('read', 'write', 'approve', 'notify', 'diagnose')]
        [string]$Operation = 'read',

        [string]$ConnectorId = '',

        [string]$ConnectorBindingId = '',

        [AllowEmptyString()]
        [string]$RequestedConnectionBinding = '',

        [ValidateSet('interactive', 'workflow', 'unattended-data')]
        [string]$OverrideSource = 'interactive',

        [string]$SessionId = '',

        [ValidateSet('trusted', 'interactive', 'workflow', 'unattended-data', 'untrusted-prompt')]
        [string]$SessionIdSource = 'trusted',

        [ValidateSet('none', 'single-verified', 'ambiguous', 'unverifiable')]
        [string]$LegacyTargetStatus = 'none',

        [hashtable]$LegacyTarget = $null,

        [string]$LegacyAuthRef = '',

        [switch]$RequireStrictIsolation
    )

    # Artifact intent never resolves through ordinary connection bindings; it uses
    # Resolve-SquadArtifactBindingInternal and the separate artifact registry files.
    if ($Capability -cin @('artifact', 'learning', 'global-learning', 'project-history') -or
        $Purpose -cin @('artifact', 'learning', 'global-learning', 'project-history') -or
        $Provider -ceq 'artifact') {
        return [pscustomobject][ordered]@{
            status      = 'blocked'
            reasonCode  = 'artifact-cross-authority'
            warningCode = $null
            scope       = 'none'
            binding     = $null
            snapshot    = $null
            errors      = @('artifact-cross-authority')
        }
    }

    # Validate session source first
    try {
        $effectiveSessionId = Get-SquadHostSessionScopeId -SessionId $SessionId -SessionIdSource $SessionIdSource -WorkspaceRoot $RepoRoot
    }
    catch {
        return [pscustomobject][ordered]@{
            status      = 'blocked'
            reasonCode  = 'connection-binding-unauthorized-role'
            warningCode = $null
            scope       = 'request-override'
            binding     = $null
            snapshot    = $null
            errors      = @($_.Exception.Message)
        }
    }

    # Derive effective provider if not explicitly provided
    $effectiveProvider = $Provider.Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($effectiveProvider) -and -not [string]::IsNullOrWhiteSpace($Capability)) {
        $capKey = $Capability.Trim().ToLowerInvariant()
        if ($script:CapabilityToProviderMap.ContainsKey($capKey)) {
            $effectiveProvider = $script:CapabilityToProviderMap[$capKey]
        }
    }
    if ([string]::IsNullOrWhiteSpace($effectiveProvider) -and -not [string]::IsNullOrWhiteSpace($Role)) {
        $roleKey = $Role.Trim().ToLowerInvariant()
        if ($script:RoleToDefaultProviderMap.ContainsKey($roleKey)) {
            $effectiveProvider = $script:RoleToDefaultProviderMap[$roleKey]
        }
    }

    $hierarchy = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot -SquadRoot $SquadRoot -MemberName $MemberName
    if (-not $hierarchy.isSafe) {
        return [pscustomobject][ordered]@{
            status      = 'blocked'
            reasonCode  = 'connection-binding-invalid-schema'
            warningCode = $null
            scope       = 'squad'
            binding     = $null
            snapshot    = $null
            errors      = @($hierarchy.error)
        }
    }

    # Load and validate all existing scope files in the active hierarchy (member -> squad -> workspace).
    # No silent descent: if any existing scope file in the hierarchy is invalid or contains secrets, fail closed immediately.
    $scopeDocs = [ordered]@{}
    $scopeOrder = @(
        @{ Name = 'member'; Path = $hierarchy.member }
        @{ Name = 'squad'; Path = $hierarchy.squad }
        @{ Name = 'workspace'; Path = $hierarchy.workspace }
    )
    $connectionReadLock = Enter-SquadConnectionTreeLock -RepoRoot $RepoRoot
    try {
        foreach ($scopeEntry in $scopeOrder) {
            $sName = $scopeEntry.Name
            $sPath = $scopeEntry.Path
            if ([string]::IsNullOrWhiteSpace($sPath) -or -not (Test-Path -LiteralPath $sPath -PathType Leaf)) {
                continue
            }
            $validation = Test-SquadConnectionBindingSchema -Path $sPath -RepoRoot $RepoRoot -ExpectedScope $sName
            if (-not $validation.valid) {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = $validation.reasonCode
                    warningCode = $null
                    scope       = $sName
                    binding     = $null
                    snapshot    = $null
                    errors      = @($validation.errors)
                }
            }
            $scopeDocs[$sName] = $validation
        }
    }
    finally {
        Exit-SquadConnectionTreeLock -RepoRoot $RepoRoot -Lock $connectionReadLock
    }

    # Precedence Level 1: request-override
    if (-not [string]::IsNullOrWhiteSpace($RequestedConnectionBinding)) {
        if ($OverrideSource -notin $script:TrustedOverrideSources) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-binding-unauthorized-role'
                warningCode = $null
                scope       = 'request-override'
                binding     = $null
                snapshot    = $null
                errors      = @("Connection override '$RequestedConnectionBinding' from untrusted source '$OverrideSource' is forbidden.")
            }
        }

        $parsedOverride = ConvertFrom-RequestedConnectionOverride -RequestedConnectionBinding $RequestedConnectionBinding -Role $Role
        if (-not $parsedOverride.isValidFormat) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-binding-invalid-schema'
                warningCode = $null
                scope       = 'request-override'
                binding     = $null
                snapshot    = $null
                errors      = @($parsedOverride.error)
            }
        }

        if ($parsedOverride.hasOverride) {
            $overrideId = $parsedOverride.bindingId
            if ($overrideId -in $script:PendingBindingStatuses) {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = 'pending-connection-binding-298'
                    warningCode = $null
                    scope       = 'request-override'
                    binding     = $null
                    snapshot    = $null
                    errors      = @("Requested connection binding '$overrideId' is still pending configuration.")
                }
            }

            $matchedBinding = $null
            $matchedFileScope = ''
            foreach ($sName in @('member', 'squad', 'workspace')) {
                if (-not $scopeDocs.Contains($sName)) { continue }
                $sel = Select-BindingFromScopeDocument -ScopeDoc $scopeDocs[$sName] -ScopeName $sName -ExplicitBindingId $overrideId
                if ($sel.matched) {
                    $matchedBinding = $sel.binding
                    $matchedFileScope = $sName
                    break
                }
            }

            if ($null -eq $matchedBinding) {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = 'connection-binding-not-found'
                    warningCode = $null
                    scope       = 'request-override'
                    binding     = $null
                    snapshot    = $null
                    errors      = @("Requested connection binding '$overrideId' was not found in active member, squad, or workspace scopes.")
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($effectiveProvider) -and $matchedBinding.provider -ne $effectiveProvider) {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = 'connection-target-verification-failed'
                    warningCode = $null
                    scope       = 'request-override'
                    binding     = $matchedBinding
                    snapshot    = $null
                    errors      = @("Requested binding '$overrideId' has provider '$($matchedBinding.provider)', which does not match required provider '$effectiveProvider'.")
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($Purpose)) {
                $bPurpose = [string](Get-ObjectPropertyValue -Object $matchedBinding.target -Name 'purpose')
                if (-not [string]::IsNullOrWhiteSpace($bPurpose) -and $bPurpose -ne $Purpose) {
                    return [pscustomobject][ordered]@{
                        status      = 'blocked'
                        reasonCode  = 'connection-target-verification-failed'
                        warningCode = $null
                        scope       = 'request-override'
                        binding     = $matchedBinding
                        snapshot    = $null
                        errors      = @("Binding '$($matchedBinding.bindingId)' selected by request override has purpose '$bPurpose', expected '$Purpose'.")
                    }
                }
            }

            $authz = Test-SquadBindingAuthorization -Binding $matchedBinding -Scope 'request-override' -Role $Role -ConnectorId $ConnectorId -Operation $Operation
            if (-not $authz.authorized) {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = $authz.reasonCode
                    warningCode = $null
                    scope       = 'request-override'
                    binding     = $matchedBinding
                    snapshot    = $null
                    errors      = @($authz.error)
                }
            }

            if ($RequireStrictIsolation -and $matchedBinding.isolationMode -ne 'strict') {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = 'connection-isolation-unavailable'
                    warningCode = $null
                    scope       = 'request-override'
                    binding     = $matchedBinding
                    snapshot    = $null
                    errors      = @("Binding '$($matchedBinding.bindingId)' uses isolationMode '$($matchedBinding.isolationMode)' but strict isolation is required.")
                }
            }

            $snapshot = New-SquadConnectionDispatchSnapshot `
                -Binding $matchedBinding `
                -Scope 'request-override' `
                -RepoRoot $RepoRoot `
                -SquadRoot $hierarchy.effectiveSquadRoot `
                -MemberName $hierarchy.effectiveMember `
                -SessionId $effectiveSessionId `
                -Role $Role `
                -Stage $Stage `
                -Capability $Capability `
                -Operation $Operation `
                -ConnectorId $ConnectorId

            return [pscustomobject][ordered]@{
                status      = 'resolved'
                reasonCode  = 'ok'
                warningCode = $null
                scope       = 'request-override'
                sourceScope = $matchedFileScope
                binding     = $matchedBinding
                snapshot    = $snapshot
                errors      = @()
            }
        }
    }

    # Precedence Level 2: connector explicit binding (when -ConnectorBindingId or connector default is specified)
    $explicitConnectorBindingId = $ConnectorBindingId.Trim()
    if ([string]::IsNullOrWhiteSpace($explicitConnectorBindingId) -and -not [string]::IsNullOrWhiteSpace($ConnectorId)) {
        foreach ($sName in @('member', 'squad', 'workspace')) {
            if (-not $scopeDocs.Contains($sName)) { continue }
            $connMap = $scopeDocs[$sName].defaultBindings.connectors
            $candidateId = Get-ObjectPropertyValue -Object $connMap -Name $ConnectorId
            if (-not [string]::IsNullOrWhiteSpace($candidateId)) {
                $explicitConnectorBindingId = [string]$candidateId
                break
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($explicitConnectorBindingId)) {
        if ($explicitConnectorBindingId -in $script:PendingBindingStatuses) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'pending-connection-binding-298'
                warningCode = $null
                scope       = 'connector'
                binding     = $null
                snapshot    = $null
                errors      = @("Connector connection binding '$explicitConnectorBindingId' is pending configuration.")
            }
        }

        $matchedBinding = $null
        $matchedFileScope = ''
        foreach ($sName in @('member', 'squad', 'workspace')) {
            if (-not $scopeDocs.Contains($sName)) { continue }
            $sel = Select-BindingFromScopeDocument -ScopeDoc $scopeDocs[$sName] -ScopeName $sName -ExplicitBindingId $explicitConnectorBindingId
            if ($sel.matched) {
                $matchedBinding = $sel.binding
                $matchedFileScope = $sName
                break
            }
        }

        if ($null -eq $matchedBinding) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-binding-not-found'
                warningCode = $null
                scope       = 'connector'
                binding     = $null
                snapshot    = $null
                errors      = @("Connector connectionBindingId '$explicitConnectorBindingId' was not found in active member, squad, or workspace scopes.")
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($effectiveProvider) -and $matchedBinding.provider -ne $effectiveProvider) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-target-verification-failed'
                warningCode = $null
                scope       = 'connector'
                binding     = $matchedBinding
                snapshot    = $null
                errors      = @("Connector binding '$($matchedBinding.bindingId)' has provider '$($matchedBinding.provider)', which does not match required provider '$effectiveProvider'.")
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($Purpose)) {
            $bPurpose = [string](Get-ObjectPropertyValue -Object $matchedBinding.target -Name 'purpose')
            if (-not [string]::IsNullOrWhiteSpace($bPurpose) -and $bPurpose -ne $Purpose) {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = 'connection-target-verification-failed'
                    warningCode = $null
                    scope       = 'connector'
                    binding     = $matchedBinding
                    snapshot    = $null
                    errors      = @("Connector binding '$($matchedBinding.bindingId)' has purpose '$bPurpose', expected '$Purpose'.")
                }
            }
        }

        $authz = Test-SquadBindingAuthorization -Binding $matchedBinding -Scope 'connector' -Role $Role -ConnectorId $ConnectorId -Operation $Operation
        if (-not $authz.authorized) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = $authz.reasonCode
                warningCode = $null
                scope       = 'connector'
                binding     = $matchedBinding
                snapshot    = $null
                errors      = @($authz.error)
            }
        }

        if ($RequireStrictIsolation -and $matchedBinding.isolationMode -ne 'strict') {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-isolation-unavailable'
                warningCode = $null
                scope       = 'connector'
                binding     = $matchedBinding
                snapshot    = $null
                errors      = @("Connector binding '$($matchedBinding.bindingId)' uses isolationMode '$($matchedBinding.isolationMode)' but strict isolation is required.")
            }
        }

        $snapshot = New-SquadConnectionDispatchSnapshot `
            -Binding $matchedBinding `
            -Scope 'connector' `
            -RepoRoot $RepoRoot `
            -SquadRoot $hierarchy.effectiveSquadRoot `
            -MemberName $hierarchy.effectiveMember `
            -SessionId $effectiveSessionId `
            -Role $Role `
            -Stage $Stage `
            -Capability $Capability `
            -Operation $Operation `
            -ConnectorId $ConnectorId

        return [pscustomobject][ordered]@{
            status      = 'resolved'
            reasonCode  = 'ok'
            warningCode = $null
            scope       = 'connector'
            sourceScope = $matchedFileScope
            binding     = $matchedBinding
            snapshot    = $snapshot
            errors      = @()
        }
    }

    # Precedence Levels 3 -> 4 -> 5: member -> squad -> workspace
    foreach ($sName in @('member', 'squad', 'workspace')) {
        if (-not $scopeDocs.Contains($sName)) { continue }
        $doc = $scopeDocs[$sName]
        $sel = Select-BindingFromScopeDocument `
            -ScopeDoc $doc `
            -ScopeName $sName `
            -Role $Role `
            -ConnectorId $ConnectorId `
            -Capability $Capability `
            -Provider $effectiveProvider `
            -Purpose $Purpose

        if ($sel.blocked) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = $sel.reasonCode
                warningCode = $null
                scope       = $sName
                binding     = $null
                snapshot    = $null
                errors      = @($sel.error)
            }
        }

        if ($sel.matched) {
            $matchedBinding = $sel.binding
            if (-not [string]::IsNullOrWhiteSpace($Purpose)) {
                $bPurpose = Get-ObjectPropertyValue -Object $matchedBinding.target -Name 'purpose'
                if (-not [string]::IsNullOrWhiteSpace($bPurpose) -and $bPurpose -ne $Purpose) {
                    return [pscustomobject][ordered]@{
                        status      = 'blocked'
                        reasonCode  = 'connection-target-verification-failed'
                        warningCode = $null
                        scope       = $sName
                        binding     = $matchedBinding
                        snapshot    = $null
                        errors      = @("Binding '$($matchedBinding.bindingId)' at scope '$sName' has purpose '$bPurpose', expected '$Purpose'.")
                    }
                }
            }

            $authz = Test-SquadBindingAuthorization -Binding $matchedBinding -Scope $sName -Role $Role -ConnectorId $ConnectorId -Operation $Operation
            if (-not $authz.authorized) {
                # No silent descent: higher-precedence match that denies role/connector/operation fails closed immediately
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = $authz.reasonCode
                    warningCode = $null
                    scope       = $sName
                    binding     = $matchedBinding
                    snapshot    = $null
                    errors      = @($authz.error)
                }
            }

            if ($RequireStrictIsolation -and $matchedBinding.isolationMode -ne 'strict') {
                return [pscustomobject][ordered]@{
                    status      = 'blocked'
                    reasonCode  = 'connection-isolation-unavailable'
                    warningCode = $null
                    scope       = $sName
                    binding     = $matchedBinding
                    snapshot    = $null
                    errors      = @("Binding '$($matchedBinding.bindingId)' at scope '$sName' uses isolationMode '$($matchedBinding.isolationMode)' but strict isolation is required.")
                }
            }

            $snapshot = New-SquadConnectionDispatchSnapshot `
                -Binding $matchedBinding `
                -Scope $sName `
                -RepoRoot $RepoRoot `
                -SquadRoot $hierarchy.effectiveSquadRoot `
                -MemberName $hierarchy.effectiveMember `
                -SessionId $effectiveSessionId `
                -Role $Role `
                -Stage $Stage `
                -Capability $Capability `
                -Operation $Operation `
                -ConnectorId $ConnectorId

            return [pscustomobject][ordered]@{
                status      = 'resolved'
                reasonCode  = 'ok'
                warningCode = $null
                scope       = $sName
                sourceScope = $sName
                binding     = $matchedBinding
                snapshot    = $snapshot
                errors      = @()
            }
        }
    }

    # Precedence Level 6: legacy-default
    $totalConfiguredBindings = @($scopeDocs.Values | ForEach-Object { @($_.bindings) }).Count
    if ($totalConfiguredBindings -gt 0 -and (-not [string]::IsNullOrWhiteSpace($effectiveProvider) -or -not [string]::IsNullOrWhiteSpace($Capability) -or -not [string]::IsNullOrWhiteSpace($Purpose))) {
        return [pscustomobject][ordered]@{
            status      = 'blocked'
            reasonCode  = 'connection-binding-not-found'
            warningCode = $null
            scope       = ($scopeDocs.Keys | Select-Object -First 1)
            binding     = $null
            snapshot    = $null
            errors      = @("No matching connection binding found for provider '$effectiveProvider', capability '$Capability', role '$Role' in configured connections.json scopes ($($scopeDocs.Keys -join ', ')).")
        }
    }

    if ($LegacyTargetStatus -eq 'ambiguous') {
        return [pscustomobject][ordered]@{
            status      = 'blocked'
            reasonCode  = 'legacy-target-ambiguous'
            warningCode = $null
            scope       = 'legacy-default'
            binding     = $null
            snapshot    = $null
            errors      = @('Multiple ambient/legacy external targets exist and no connections.json binding disambiguates them.')
        }
    }

    if ($LegacyTargetStatus -eq 'unverifiable') {
        return [pscustomobject][ordered]@{
            status      = 'blocked'
            reasonCode  = 'legacy-target-unverifiable'
            warningCode = $null
            scope       = 'legacy-default'
            binding     = $null
            snapshot    = $null
            errors      = @('Ambient/legacy external target identity could not be verified.')
        }
    }

    if ($LegacyTargetStatus -eq 'single-verified') {
        if ($Operation -in $script:MutatingConnectionOperations) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-binding-unauthorized-operation'
                warningCode = $null
                scope       = 'legacy-default'
                binding     = $null
                snapshot    = $null
                errors      = @("Mutating operation '$Operation' requires an explicit connections.json binding and cannot run under legacy-default.")
            }
        }
        if ($RequireStrictIsolation) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'connection-isolation-unavailable'
                warningCode = $null
                scope       = 'legacy-default'
                binding     = $null
                snapshot    = $null
                errors      = @('Strict connection isolation is required, so legacy-default single-target fallback is blocked.')
            }
        }

        if ($null -eq $LegacyTarget -or $LegacyTarget.Count -eq 0 -or [string]::IsNullOrWhiteSpace($LegacyAuthRef)) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'legacy-target-unverifiable'
                warningCode = $null
                scope       = 'legacy-default'
                binding     = $null
                snapshot    = $null
                errors      = @('Adapter-produced exact target and authRef proof is required for legacy-default.')
            }
        }
        $legacyProv = if (-not [string]::IsNullOrWhiteSpace($effectiveProvider)) { $effectiveProvider } else { '' }
        if ([string]::IsNullOrWhiteSpace($legacyProv)) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'legacy-target-unverifiable'
                warningCode = $null
                scope       = 'legacy-default'
                binding     = $null
                snapshot    = $null
                errors      = @('Adapter-produced legacy target proof is missing an exact provider.')
            }
        }
        $legacyTargetNode = ConvertTo-SquadConnectionCanonicalNode -Value $LegacyTarget

        $legacyBinding = [pscustomobject][ordered]@{
            bindingId         = 'legacy-default'
            provider          = $legacyProv
            serverId          = "$legacyProv-legacy"
            target            = [pscustomobject]$legacyTargetNode
            targetFingerprint = Get-SquadConnectionTargetFingerprint -Provider $legacyProv -ServerId "$legacyProv-legacy" -Target $legacyTargetNode
            authRef           = $LegacyAuthRef
            authRefDigest     = Get-SquadConnectionAuthRefDigest -Provider $legacyProv -AuthRef $LegacyAuthRef
            allowedRoles      = @('*')
            allowedConnectors = @()
            allowedOperations = @('read', 'diagnose')
            isolationMode     = 'legacy-single-target'
            status            = 'active'
            metadata          = [pscustomobject][ordered]@{ description = 'Unbound single-target legacy fallback' }
        }

        $legacyValidation = Test-SquadConnectionBindingSchema -InputObject ([ordered]@{
                schemaVersion = '1.0'
                scope = 'squad'
                bindings = @([ordered]@{
                    bindingId = $legacyBinding.bindingId
                    provider = $legacyBinding.provider
                    serverId = $legacyBinding.serverId
                    target = $legacyBinding.target
                    authRef = $legacyBinding.authRef
                    allowedRoles = $legacyBinding.allowedRoles
                    allowedConnectors = $legacyBinding.allowedConnectors
                    allowedOperations = $legacyBinding.allowedOperations
                    isolationMode = $legacyBinding.isolationMode
                    status = $legacyBinding.status
                    metadata = $legacyBinding.metadata
                })
            }) -RepoRoot $RepoRoot -ExpectedScope 'squad'
        if (-not $legacyValidation.valid) {
            return [pscustomobject][ordered]@{
                status      = 'blocked'
                reasonCode  = 'legacy-target-unverifiable'
                warningCode = $null
                scope       = 'legacy-default'
                binding     = $null
                snapshot    = $null
                errors      = @($legacyValidation.errors)
            }
        }

        $snapshot = New-SquadConnectionDispatchSnapshot `
            -Binding $legacyBinding `
            -Scope 'legacy-default' `
            -RepoRoot $RepoRoot `
            -SquadRoot $hierarchy.effectiveSquadRoot `
            -MemberName $hierarchy.effectiveMember `
            -SessionId $effectiveSessionId `
            -Role $Role `
            -Stage $Stage `
            -Capability $Capability `
            -Operation $Operation `
            -ConnectorId $ConnectorId

        return [pscustomobject][ordered]@{
            status      = 'resolved'
            reasonCode  = 'ok'
            warningCode = 'warn:legacy-unisolated-single-target'
            scope       = 'legacy-default'
            sourceScope = 'legacy-default'
            binding     = $legacyBinding
            snapshot    = $snapshot
            errors      = @()
        }
    }

    return [pscustomobject][ordered]@{
        status      = 'blocked'
        reasonCode  = 'connection-binding-not-found'
        warningCode = $null
        scope       = 'none'
        binding     = $null
        snapshot    = $null
        errors      = @("No connections.json file or verified single legacy target is available for provider '$effectiveProvider', capability '$Capability', role '$Role'.")
    }
}

function Get-SquadConnectionInventorySummary {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$RepoRoot,

        [string]$SquadRoot = '.copilot-tracking/squad',

        [string]$MemberName = ''
    )

    $hierarchy = Get-SquadConnectionHierarchyPaths -RepoRoot $RepoRoot -SquadRoot $SquadRoot -MemberName $MemberName
    if (-not $hierarchy.isSafe) {
        return [pscustomobject][ordered]@{
            configured         = $false
            valid              = $false
            scope              = 'none'
            bindingCount       = 0
            bindingIds         = @()
            pendingBindings    = @()
            reasonCode         = 'connection-binding-invalid-schema'
            bindings           = @()
            errors             = @((ConvertTo-SquadRedactedText -Text $hierarchy.error))
        }
    }

    $scopes = @(
        @{ Name = 'member'; Path = $hierarchy.member }
        @{ Name = 'squad'; Path = $hierarchy.squad }
        @{ Name = 'workspace'; Path = $hierarchy.workspace }
    )

    $anyConfigured = $false
    $allValid = $true
    $primaryScope = 'none'
    $primaryReason = 'ok'
    $allBindingSummaries = [System.Collections.Generic.List[object]]::new()
    $allBindingIds = [System.Collections.Generic.List[string]]::new()
    $allPendingIds = [System.Collections.Generic.List[string]]::new()
    $allErrors = [System.Collections.Generic.List[string]]::new()

    foreach ($entry in $scopes) {
        $sName = $entry.Name
        $sPath = $entry.Path
        if ([string]::IsNullOrWhiteSpace($sPath) -or -not (Test-Path -LiteralPath $sPath -PathType Leaf)) {
            continue
        }
        $anyConfigured = $true
        if ($primaryScope -eq 'none') { $primaryScope = $sName }
        $val = Test-SquadConnectionBindingSchema -Path $sPath -RepoRoot $RepoRoot -ExpectedScope $sName
        if (-not $val.valid) {
            $allValid = $false
            if ($primaryReason -eq 'ok') { $primaryReason = $val.reasonCode }
            foreach ($err in @($val.errors)) {
                $allErrors.Add((ConvertTo-SquadRedactedText -Text "[$sName] $err"))
            }
            continue
        }
        foreach ($pendingBindingId in @($val.pendingBindingIds)) {
            if (-not $allPendingIds.Contains($pendingBindingId)) { $allPendingIds.Add($pendingBindingId) }
        }
        foreach ($b in @($val.bindings)) {
            if (-not $allBindingIds.Contains($b.bindingId)) { $allBindingIds.Add($b.bindingId) }
            $allBindingSummaries.Add([pscustomobject][ordered]@{
                bindingId         = [string]$b.bindingId
                provider          = [string]$b.provider
                serverId          = [string]$b.serverId
                scope             = $sName
                targetFingerprint = [string]$b.targetFingerprint
                isolationMode     = [string]$b.isolationMode
                status            = [string]$b.status
            })
        }
    }

    if ($allPendingIds.Count -gt 0 -and $primaryReason -eq 'ok') {
        $primaryReason = 'pending-connection-binding-298'
    }

    return [pscustomobject][ordered]@{
        configured         = $anyConfigured
        valid              = $allValid
        scope              = $primaryScope
        bindingCount       = $allBindingSummaries.Count
        bindingIds         = @($allBindingIds)
        pendingBindings    = @($allPendingIds)
        reasonCode         = $primaryReason
        bindings           = @($allBindingSummaries)
        errors             = @($allErrors)
    }
}

function ConvertTo-NormalizedSquadRootRelInternal {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyString()][string]$SquadRootValue = '',
        [AllowEmptyString()][string]$MemberNameValue = '',
        [AllowEmptyString()][string]$RepoRoot = ''
    )

    if ([string]::IsNullOrWhiteSpace($SquadRootValue) -and [string]::IsNullOrWhiteSpace($MemberNameValue)) {
        return [pscustomobject][ordered]@{
            hasValue   = $false
            isValid    = $true
            relative   = ''
            isMember   = $false
            memberName = ''
            fedRoot    = ''
        }
    }

    $trimmed = ([string]$SquadRootValue).Trim()
    if ($trimmed.IndexOf([char]0) -ge 0 -or $trimmed -match '[\x00-\x1F]') {
        return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }
    $segments = $trimmed -split '[\\/]'
    if ($segments -contains '..') {
        return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }

    $rel = $trimmed
    if (-not [string]::IsNullOrWhiteSpace($rel) -and -not [string]::IsNullOrWhiteSpace($RepoRoot) -and [System.IO.Path]::IsPathRooted($rel)) {
        try {
            $repoFull = [System.IO.Path]::GetFullPath($RepoRoot).Replace('\', '/').TrimEnd('/')
            $candFull = [System.IO.Path]::GetFullPath($rel).Replace('\', '/').TrimEnd('/')
            $cmp = if ($IsWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
            if ($candFull.StartsWith($repoFull + '/', $cmp)) {
                $rel = $candFull.Substring($repoFull.Length + 1)
            }
            else {
                return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
            }
        }
        catch {
            return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
        }
    }

    $rel = ($rel -replace '\\', '/').Trim('/')
    while ($rel.StartsWith('./')) {
        $rel = $rel.Substring(2).Trim('/')
    }
    if (-not [string]::IsNullOrWhiteSpace($rel) -and $rel -match '[^A-Za-z0-9._/-]') {
        return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }

    if (-not [string]::IsNullOrWhiteSpace($MemberNameValue)) {
        $mTrim = $MemberNameValue.Trim()
        if ($mTrim -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
        }
        if ([string]::IsNullOrWhiteSpace($rel)) {
            $rel = ".copilot-tracking/squad/members/$mTrim"
        }
        elseif ($rel -notmatch "/members/$([regex]::Escape($mTrim))$") {
            $rel = "$rel/members/$mTrim"
        }
    }

    if ([string]::IsNullOrWhiteSpace($rel)) {
        return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }

    if ($rel -match '(?:^|/)members(?:/|$)') {
        if ($rel -match '^(?<fedRoot>.+?)/members/(?<memberSlug>[a-z0-9]+(?:-[a-z0-9]+)*)$') {
            return [pscustomobject][ordered]@{
                hasValue   = $true
                isValid    = $true
                relative   = $rel
                isMember   = $true
                memberName = $Matches['memberSlug']
                fedRoot    = $Matches['fedRoot']
            }
        }
        return [pscustomobject][ordered]@{ hasValue = $true; isValid = $false; relative = ''; isMember = $false; memberName = ''; fedRoot = '' }
    }

    return [pscustomobject][ordered]@{
        hasValue   = $true
        isValid    = $true
        relative   = $rel
        isMember   = $false
        memberName = ''
        fedRoot    = $rel
    }
}

function Get-SquadInFlightConnectorTasksForBindingChange {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][Alias('SquadRoot')][string]$SquadRootFull,
        [Parameter(Mandatory)]$NewConnectionsObject,
        [AllowEmptyString()][string]$DestinationFilePath = '',
        [AllowEmptyString()][string]$RepoRoot = ''
    )

    $affectedTasks = [System.Collections.Generic.List[string]]::new()
    $stateDirs = [System.Collections.Generic.List[string]]::new()
    $directStateDir = [System.IO.Path]::GetFullPath((Join-Path $SquadRootFull '.squad-connector'))
    if (Test-Path -LiteralPath $directStateDir -PathType Container) {
        $stateDirs.Add($directStateDir)
    }

    $repoRootGuess = if (-not [string]::IsNullOrWhiteSpace($RepoRoot)) {
        [System.IO.Path]::GetFullPath($RepoRoot)
    }
    else {
        $normSquadFull = $SquadRootFull -replace '\\', '/'
        if ($normSquadFull -match '^(?<repo>.+?)/\.copilot-tracking(?:/|$)') {
            $Matches['repo'] -replace '/', [System.IO.Path]::DirectorySeparatorChar
        }
        else {
            Split-Path -Parent $SquadRootFull
        }
    }

    $teamPath = Join-Path $SquadRootFull 'team.md'
    if (Test-Path -LiteralPath $teamPath -PathType Leaf) {
        try {
            $teamRaw = [System.IO.File]::ReadAllText($teamPath)
            foreach ($m in [regex]::Matches($teamRaw, '(?m)\|[^|\r\n]+\|\s*`?(?<manifest>[^|`\r\n]+\.json)`?\s*\|')) {
                $manifestRel = $m.Groups['manifest'].Value.Trim()
                $manifestCand = if ([System.IO.Path]::IsPathRooted($manifestRel)) { $manifestRel }
                elseif ($repoRootGuess -and (Test-Path -LiteralPath (Join-Path $repoRootGuess $manifestRel) -PathType Leaf)) { Join-Path $repoRootGuess $manifestRel }
                else { Join-Path $SquadRootFull $manifestRel }
                if (Test-Path -LiteralPath $manifestCand -PathType Leaf) {
                    $manObj = Get-Content -LiteralPath $manifestCand -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json -Depth 16 -ErrorAction SilentlyContinue
                    if ($null -ne $manObj -and -not [string]::IsNullOrWhiteSpace([string]$manObj.dropPath)) {
                        $dropCand = if ([System.IO.Path]::IsPathRooted([string]$manObj.dropPath)) { [string]$manObj.dropPath }
                        elseif ($repoRootGuess) { Join-Path $repoRootGuess ([string]$manObj.dropPath) }
                        else { Join-Path $SquadRootFull ([string]$manObj.dropPath) }
                        $dropStateDir = [System.IO.Path]::GetFullPath((Join-Path $dropCand '.squad-connector'))
                        if ((Test-Path -LiteralPath $dropStateDir -PathType Container) -and -not $stateDirs.Contains($dropStateDir)) {
                            $stateDirs.Add($dropStateDir)
                        }
                    }
                }
            }
        }
        catch {
            $null = $_
        }
    }

    if ($repoRootGuess) {
        $dropsRoot = Join-Path $repoRootGuess '.connector-drops'
        if (Test-Path -LiteralPath $dropsRoot -PathType Container) {
            foreach ($sub in @(Get-ChildItem -LiteralPath $dropsRoot -Directory -ErrorAction SilentlyContinue)) {
                $subStateDir = [System.IO.Path]::GetFullPath((Join-Path $sub.FullName '.squad-connector'))
                if ((Test-Path -LiteralPath $subStateDir -PathType Container) -and -not $stateDirs.Contains($subStateDir)) {
                    $stateDirs.Add($subStateDir)
                }
            }
        }
    }

    if ($stateDirs.Count -eq 0) {
        return @()
    }

    $callerSquadRel = if ($repoRootGuess) {
        ([System.IO.Path]::GetRelativePath($repoRootGuess, $SquadRootFull) -replace '\\', '/').Trim('/')
    }
    else { '' }
    $callerRootInfo = ConvertTo-NormalizedSquadRootRelInternal -SquadRootValue $callerSquadRel -RepoRoot $repoRootGuess
    $callerIsMemberRoot = ($callerSquadRel -match '^\.copilot-tracking/squad/members/(?<memberSlug>[a-z0-9]+(?:-[a-z0-9]+)*)$') -or $callerRootInfo.isMember
    $targetScope = [string](Get-ObjectPropertyValue -Object $NewConnectionsObject -Name 'scope')
    if ([string]::IsNullOrWhiteSpace($targetScope)) {
        $targetScope = if ($callerIsMemberRoot) { 'member' } else { 'squad' }
    }

    $effectiveDestFile = if (-not [string]::IsNullOrWhiteSpace($DestinationFilePath)) {
        $DestinationFilePath
    }
    elseif ($targetScope -eq 'workspace') {
        Join-Path $SquadRootFull 'workspace-connections.json'
    }
    else {
        Join-Path $SquadRootFull 'connections.json'
    }
    $existingBindingsById = @{}
    if (-not [string]::IsNullOrWhiteSpace($effectiveDestFile) -and (Test-Path -LiteralPath $effectiveDestFile -PathType Leaf)) {
        try {
            $existingDoc = Get-Content -LiteralPath $effectiveDestFile -Raw -ErrorAction Stop | ConvertFrom-Json -Depth 32 -ErrorAction Stop
            $existingArr = Get-ObjectPropertyValue -Object $existingDoc -Name 'bindings'
            if ($null -ne $existingArr) {
                foreach ($eb in @($existingArr)) {
                    $ebId = [string](Get-ObjectPropertyValue -Object $eb -Name 'bindingId')
                    if (-not [string]::IsNullOrWhiteSpace($ebId)) {
                        $existingBindingsById[$ebId] = $eb
                    }
                }
            }
        }
        catch {
            $null = $_
        }
    }

    $newBindingsById = @{}
    $normalizedSource = $NewConnectionsObject
    $rawBindingsArr = Get-ObjectPropertyValue -Object $NewConnectionsObject -Name 'bindings'
    if ($null -ne $rawBindingsArr) {
        $needsSchemaNormalize = $false
        foreach ($rb in @($rawBindingsArr)) {
            if ([string]::IsNullOrWhiteSpace([string](Get-ObjectPropertyValue -Object $rb -Name 'targetFingerprint'))) {
                $needsSchemaNormalize = $true
                break
            }
        }
        if ($needsSchemaNormalize) {
            try {
                $candJson = ConvertTo-Json -InputObject (ConvertTo-SquadConnectionCanonicalNode -Value $NewConnectionsObject) -Depth 32
                $candVal = Test-SquadConnectionBindingSchema -JsonText $candJson -RepoRoot $repoRootGuess -ExpectedScope $targetScope
                if ($candVal.valid) { $normalizedSource = $candVal }
            }
            catch { $null = $_ }
        }
    }
    foreach ($b in @(Get-ObjectPropertyValue -Object $normalizedSource -Name 'bindings')) {
        if ($null -eq $b) { continue }
        $newBindingsById[[string](Get-ObjectPropertyValue -Object $b -Name 'bindingId')] = $b
    }

    $pathCmp = if ($IsWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    $seenTaskIdentities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($sDir in $stateDirs) {
        $files = @(Get-ChildItem -LiteralPath $sDir -Filter '*.state.json' -File -Recurse -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length }, FullName)
        foreach ($file in $files) {
            try {
                $stateObj = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop | ConvertFrom-Json -Depth 16 -ErrorAction Stop
                $taskId = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'taskId')
                $consumed = [bool](Get-ObjectPropertyValue -Object $stateObj -Name 'consumed')
                $stateVal = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'state')
                $statusVal = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'status')
                if ($consumed -or $stateVal -in @('completed', 'failed', 'quarantined-connection-drift') -or $statusVal -in @('completed', 'failed', 'quarantined')) {
                    continue
                }

                $pinnedHash = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'connectionSnapshotHash')
                $pinnedSnapshot = Get-ObjectPropertyValue -Object $stateObj -Name 'connectionSnapshot'
                $bId = ''
                $snapSquadRootRel = ''
                $snapMemberName = ''
                $snapScope = ''
                $snapSourceScope = ''
                if ($null -ne $pinnedSnapshot) {
                    $bId = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'bindingId')
                    if ([string]::IsNullOrWhiteSpace($bId)) {
                        $bId = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'connectionBindingId')
                    }
                    $snapSquadRootRel = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'squadRootRel')
                    $snapMemberName = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'memberName')
                    $snapScope = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'scope')
                    $snapSourceScope = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'sourceScope')
                }

                $isInDirectStateDir = [System.IO.Path]::GetFullPath($file.FullName).StartsWith($directStateDir + [System.IO.Path]::DirectorySeparatorChar, $pathCmp)
                $stateSquadRoot = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'squadRoot')
                if (-not [string]::IsNullOrWhiteSpace($stateSquadRoot)) {
                    $taskRootInfo = ConvertTo-NormalizedSquadRootRelInternal -SquadRootValue $stateSquadRoot -RepoRoot $repoRootGuess
                    if ($taskRootInfo.isValid -and (-not $taskRootInfo.isMember) -and (-not [string]::IsNullOrWhiteSpace($snapMemberName))) {
                        $taskRootInfo = ConvertTo-NormalizedSquadRootRelInternal -SquadRootValue $taskRootInfo.relative -MemberNameValue $snapMemberName -RepoRoot $repoRootGuess
                    }
                }
                elseif (-not [string]::IsNullOrWhiteSpace($snapSquadRootRel) -or -not [string]::IsNullOrWhiteSpace($snapMemberName)) {
                    $taskRootInfo = ConvertTo-NormalizedSquadRootRelInternal -SquadRootValue $snapSquadRootRel -MemberNameValue $snapMemberName -RepoRoot $repoRootGuess
                }
                elseif ($isInDirectStateDir -and -not [string]::IsNullOrWhiteSpace($callerSquadRel)) {
                    $taskRootInfo = ConvertTo-NormalizedSquadRootRelInternal -SquadRootValue $callerSquadRel -RepoRoot $repoRootGuess
                }
                else {
                    $taskRootInfo = ConvertTo-NormalizedSquadRootRelInternal -SquadRootValue ''
                }

                $effectivePinnedScope = if ($snapSourceScope -in @('workspace', 'squad', 'member')) {
                    $snapSourceScope
                }
                elseif ($snapScope -in @('workspace', 'squad', 'member')) {
                    $snapScope
                }
                elseif (-not [string]::IsNullOrWhiteSpace($bId) -and $existingBindingsById.ContainsKey($bId)) {
                    $targetScope
                }
                elseif ($taskRootInfo.isMember) {
                    'member'
                }
                else {
                    'squad'
                }

                if ($taskRootInfo.hasValue -and -not $taskRootInfo.isValid) {
                    if ($targetScope -eq 'member' -or $callerIsMemberRoot) {
                        $matchesThisMember = $isInDirectStateDir -or
                            (-not [string]::IsNullOrWhiteSpace($callerRootInfo.memberName) -and $snapMemberName -ceq $callerRootInfo.memberName) -or
                            (-not [string]::IsNullOrWhiteSpace($bId) -and ($existingBindingsById.ContainsKey($bId) -or $newBindingsById.ContainsKey($bId)))
                        if (-not $matchesThisMember) { continue }
                    }
                    $malformedNamespace = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'namespaceKey')
                    if ([string]::IsNullOrWhiteSpace($malformedNamespace)) {
                        $malformedNamespace = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'namespaceKey')
                    }
                    $malformedIdentity = @(
                        if ($callerRootInfo.isValid) { $callerRootInfo.relative } else { 'malformed-root' }
                        $snapMemberName
                        $malformedNamespace
                        if ([string]::IsNullOrWhiteSpace($taskId)) { $file.FullName } else { $taskId }
                    ) -join '|'
                    if (-not $seenTaskIdentities.Add($malformedIdentity)) { continue }
                    $affectedTasks.Add("$taskId (malformed task squadRoot '$stateSquadRoot')")
                    continue
                }
                elseif ($taskRootInfo.hasValue -and $taskRootInfo.isValid) {
                    if ($targetScope -eq 'member' -or $callerIsMemberRoot) {
                        if ($taskRootInfo.relative -cne $callerRootInfo.relative) {
                            continue
                        }
                    }
                    elseif ($targetScope -eq 'squad') {
                        if (-not $taskRootInfo.isMember) {
                            if (-not [string]::IsNullOrWhiteSpace($callerRootInfo.relative) -and $taskRootInfo.relative -cne $callerRootInfo.relative) {
                                continue
                            }
                        }
                        else {
                            if (-not [string]::IsNullOrWhiteSpace($callerRootInfo.relative) -and $taskRootInfo.fedRoot -cne $callerRootInfo.relative) {
                                continue
                            }
                            if ([string]::IsNullOrWhiteSpace($pinnedHash) -or $null -eq $pinnedSnapshot) {
                                continue
                            }
                            if ($effectivePinnedScope -cne 'squad' -and -not $existingBindingsById.ContainsKey($bId) -and -not $newBindingsById.ContainsKey($bId)) {
                                continue
                            }
                        }
                    }
                    elseif ($targetScope -eq 'workspace') {
                        if ($taskRootInfo.isMember -and ([string]::IsNullOrWhiteSpace($pinnedHash) -or $null -eq $pinnedSnapshot)) {
                            continue
                        }
                        if (-not [string]::IsNullOrWhiteSpace($pinnedHash) -and $null -ne $pinnedSnapshot -and $effectivePinnedScope -cne 'workspace' -and -not $existingBindingsById.ContainsKey($bId) -and -not $newBindingsById.ContainsKey($bId)) {
                            continue
                        }
                    }
                }
                else {
                    if ($targetScope -eq 'member' -or $callerIsMemberRoot) {
                        $matchesLegacyMember = $isInDirectStateDir -or
                            (-not [string]::IsNullOrWhiteSpace($callerRootInfo.memberName) -and $snapMemberName -ceq $callerRootInfo.memberName) -or
                            (-not [string]::IsNullOrWhiteSpace($bId) -and ($existingBindingsById.ContainsKey($bId) -or $newBindingsById.ContainsKey($bId)))
                        if (-not $matchesLegacyMember) { continue }
                    }
                }

                $namespaceIdentity = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'namespaceKey')
                if ([string]::IsNullOrWhiteSpace($namespaceIdentity) -and $null -ne $pinnedSnapshot) {
                    $namespaceIdentity = [string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'namespaceKey')
                }
                if ([string]::IsNullOrWhiteSpace($namespaceIdentity)) {
                    $namespaceIdentity = [string](Get-ObjectPropertyValue -Object $stateObj -Name 'dispatchIdentityDigest')
                }
                if ([string]::IsNullOrWhiteSpace($namespaceIdentity)) {
                    $namespaceIdentity = $pinnedHash
                }
                $memberIdentity = if ($taskRootInfo.isValid -and $taskRootInfo.isMember) {
                    $taskRootInfo.memberName
                }
                elseif (-not [string]::IsNullOrWhiteSpace($snapMemberName)) {
                    $snapMemberName
                }
                else {
                    ''
                }
                $taskIdentity = @(
                    if ($taskRootInfo.isValid) { $taskRootInfo.relative } else { $callerRootInfo.relative }
                    $memberIdentity
                    $namespaceIdentity
                    if ([string]::IsNullOrWhiteSpace($taskId)) { $file.FullName } else { $taskId }
                ) -join '|'
                if (-not $seenTaskIdentities.Add($taskIdentity)) { continue }
                if (-not [string]::IsNullOrWhiteSpace($pinnedHash) -and $null -ne $pinnedSnapshot) {
                    if (-not $newBindingsById.ContainsKey($bId)) {
                        if ($effectivePinnedScope -ceq $targetScope -or $existingBindingsById.ContainsKey($bId)) {
                            $affectedTasks.Add("$taskId (binding '$bId' removed)")
                        }
                    }
                    else {
                        $newB = $newBindingsById[$bId]
                        $check = Test-SquadConnectionDispatchSnapshot -Snapshot $pinnedSnapshot -ExpectedSnapshotHash $pinnedHash -CurrentBinding $newB
                        $authDriftedFromExisting = $false
                        if ($check.valid -and $existingBindingsById.ContainsKey($bId) -and [string]::IsNullOrWhiteSpace([string](Get-ObjectPropertyValue -Object $pinnedSnapshot -Name 'authRefDigest'))) {
                            $existingB = $existingBindingsById[$bId]
                            $oldAuthDigest = Get-SquadConnectionAuthRefDigest -Provider ([string](Get-ObjectPropertyValue -Object $existingB -Name 'provider')) -AuthRef ([string](Get-ObjectPropertyValue -Object $existingB -Name 'authRef'))
                            $newAuthDigest = Get-SquadConnectionAuthRefDigest -Provider $newB.provider -AuthRef $newB.authRef
                            if ($oldAuthDigest -ne $newAuthDigest) {
                                $authDriftedFromExisting = $true
                            }
                        }
                        if (-not $check.valid -or $authDriftedFromExisting) {
                            $affectedTasks.Add("$taskId (binding '$bId' target/authRef changed)")
                        }
                    }
                }
                elseif ([string]::IsNullOrWhiteSpace($pinnedHash) -and $newBindingsById.Count -gt 0) {
                    $affectedTasks.Add("$taskId (unbound in-flight task would be invalidated by new explicit binding)")
                }
            }
            catch {
                continue
            }
        }
    }

    return @($affectedTasks)
}

function Write-SquadConnectionsFile {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$RepoRoot,

        [Parameter(Mandatory)]
        [string]$DestinationPath,

        [Parameter(Mandatory)]
        $ConnectionsObject,

        [ValidateSet('workspace', 'squad', 'member')]
        [string]$ExpectedScope = 'squad',

        [switch]$Force
    )

    $pathCheck = Test-SquadPathSafeWithinRoot -RepoRoot $RepoRoot -CandidatePath $DestinationPath
    if (-not $pathCheck.isSafe) {
        throw "Refusing to write connections.json outside repository root: $($pathCheck.error)"
    }
    $fullDest = $pathCheck.fullPath
    $connectionWriteLock = Enter-SquadConnectionTreeLock -RepoRoot $RepoRoot
    try {
        $jsonText = ConvertTo-Json -InputObject (ConvertTo-SquadConnectionCanonicalNode -Value $ConnectionsObject) -Depth 32
        $validation = Test-SquadConnectionBindingSchema -JsonText $jsonText -RepoRoot $RepoRoot -ExpectedScope $ExpectedScope
        if (-not $validation.valid) {
            throw "Invalid connections.json payload ($($validation.reasonCode)): $($validation.errors -join ' ')"
        }

        $parentDir = Split-Path -Parent $fullDest
        $affectedTasks = @(Get-SquadInFlightConnectorTasksForBindingChange -SquadRootFull $parentDir -NewConnectionsObject $validation -DestinationFilePath $fullDest)
        if ($affectedTasks.Count -gt 0 -and -not $Force) {
            throw "connection-identity-drift: Writing '$DestinationPath' would invalidate in-flight unconsumed connector task(s): $($affectedTasks -join '; '). Consume or cancel pending connector tasks first, or pass -Force to quarantine them."
        }

        if (-not (Test-Path -LiteralPath $parentDir -PathType Container)) {
            New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
        }

        $tempPath = Join-Path $parentDir ".connections.tmp-$([guid]::NewGuid().ToString('N')).json"
        try {
            [System.IO.File]::WriteAllText($tempPath, ($jsonText + "`n"), [System.Text.UTF8Encoding]::new($false))
            Move-Item -LiteralPath $tempPath -Destination $fullDest -Force
        }
        finally {
            if (Test-Path -LiteralPath $tempPath) {
                Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
            }
        }

        return $validation
    }
    finally {
        Exit-SquadConnectionTreeLock -RepoRoot $RepoRoot -Lock $connectionWriteLock
    }
}

Export-ModuleMember -Function @(
    'Get-SquadConnectionSha256',
    'ConvertTo-SquadConnectionCanonicalNode',
    'ConvertTo-SquadConnectionCanonicalJson',
    'Test-SquadConnectionSecretContent',
    'ConvertTo-SquadRedactedText',
    'Get-SquadHostSessionScopeId',
    'Test-SquadPathSafeWithinRoot',
    'Get-SquadConnectionTargetFingerprint',
    'Get-SquadConnectionAuthRefDigest',
    'Test-SquadConnectionBindingSchema',
    'Test-SquadArtifactContract',
    'Test-SquadArtifactRegistry',
    'Get-SquadArtifactRegistryPaths',
    'Resolve-SquadArtifactBindingInternal',
    'Test-SquadArtifactSnapshot',
    'New-SquadConnectionDispatchSnapshot',
    'Test-SquadConnectionDispatchSnapshot',
    'Get-SquadConnectionHierarchyPaths',
    'Resolve-SquadConnectionBindingInternal',
    'Enter-SquadConnectionTreeLock',
    'Exit-SquadConnectionTreeLock',
    'Get-SquadConnectionInventorySummary',
    'Get-SquadInFlightConnectorTasksForBindingChange',
    'Write-SquadConnectionsFile'
)
