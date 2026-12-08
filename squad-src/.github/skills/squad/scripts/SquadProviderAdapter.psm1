# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

Set-StrictMode -Version Latest

if (-not (Get-Module -Name 'SquadConnectionBinding')) {
    Import-Module (Join-Path $PSScriptRoot 'SquadConnectionBinding.psm1') -Global -Force
}

$script:AdapterContractVersion = '1.0'
$script:DefaultLeaseTtlSeconds = 900

$script:AdoWriteToolPatterns = @(
    '^wit_work_item_write$',
    '^wit_backlog_write$',
    '^wit_work_item_comment_write$',
    '^wit_work_item_link_write$',
    '^wit_work_item_attachment_upload$',
    '^wit_work_item_attachment_link$',
    '^repo_create_branch$',
    '^repo_pull_request_write$',
    '^repo_pull_request_thread_write$',
    '^pipelines_run$',
    '^pipelines_write$',
    '^wiki_upsert_page$',
    '^testplan_test_case_write$',
    '^testplan_test_plan_write$',
    '^testplan_test_run_write$',
    '^testplan_test_suite_write$',
    '^work_capacity_write$',
    '^work_iteration_write$',
    '_write$'
)

function Get-SquadConnectionLeaseRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$LeaseRoot = ''
    )

    $resolved = if (-not [string]::IsNullOrWhiteSpace($LeaseRoot)) {
        [System.IO.Path]::GetFullPath($LeaseRoot)
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:HVE_SQUAD_LEASE_ROOT)) {
        [System.IO.Path]::GetFullPath($env:HVE_SQUAD_LEASE_ROOT)
    }
    else {
        Join-Path ([System.IO.Path]::GetTempPath()) 'hve-squad-conn-leases'
    }

    if (-not (Test-Path -LiteralPath $resolved -PathType Container)) {
        $null = New-Item -Path $resolved -ItemType Directory -Force
        if (-not $IsWindows) {
            try {
                & chmod 700 $resolved 2>$null
            }
            catch {
                $null = $_
            }
        }
    }

    return $resolved
}

function Get-SquadConnectionNamespaceKey {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$SessionId,

        [Parameter(Mandatory)]
        [string]$WorkspaceRootDigest,

        [Parameter(Mandatory)]
        [string]$SquadRootRel,

        [AllowEmptyString()]
        [string]$MemberName = '',

        [Parameter(Mandatory)]
        [string]$BindingId,

        [Parameter(Mandatory)]
        [string]$TargetFingerprint,

        [Parameter(Mandatory)]
        [string]$AuthRefDigest,

        [string]$AdapterVersion = $script:AdapterContractVersion
    )

    $seed = "$SessionId|$WorkspaceRootDigest|$SquadRootRel|$MemberName|$BindingId|$TargetFingerprint|$AuthRefDigest|$AdapterVersion"
    $fullHex = Get-SquadConnectionSha256 -Text $seed -BareHex
    return [pscustomobject][ordered]@{
        namespaceKey    = "ns-$($fullHex.Substring(0, 16))"
        namespaceDigest = "sha256:$fullHex"
        adapterVersion  = $AdapterVersion
    }
}

function Get-SquadConnectionCliCachePaths {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        $Snapshot = $null,

        [string]$Provider = '',

        [string]$BindingId = '',

        [string]$AuthRefDigest = '',

        [string]$WorkspaceRootDigest = '',

        [string]$SquadRootRel = '',

        [string]$MemberName = '',

        [string]$TargetFingerprint = '',

        [string]$SessionId = '',

        [string]$NamespaceKey = '',

        [string]$NamespaceDigest = '',

        [string]$AdapterVersion = $script:AdapterContractVersion,

        [string]$LeaseRoot = ''
    )

    if ($null -ne $Snapshot) {
        if ([string]::IsNullOrWhiteSpace($Provider)) { $Provider = [string]$Snapshot.provider }
        if ([string]::IsNullOrWhiteSpace($BindingId)) { $BindingId = [string]$Snapshot.bindingId }
        if ([string]::IsNullOrWhiteSpace($AuthRefDigest)) { $AuthRefDigest = [string]$Snapshot.authRefDigest }
        if ([string]::IsNullOrWhiteSpace($WorkspaceRootDigest)) { $WorkspaceRootDigest = [string]$Snapshot.workspaceRootDigest }
        if ([string]::IsNullOrWhiteSpace($SquadRootRel)) { $SquadRootRel = [string]$Snapshot.squadRootRel }
        if ([string]::IsNullOrWhiteSpace($MemberName)) { $MemberName = [string]$Snapshot.memberName }
        if ([string]::IsNullOrWhiteSpace($TargetFingerprint)) { $TargetFingerprint = [string]$Snapshot.targetFingerprint }
        if ([string]::IsNullOrWhiteSpace($SessionId)) { $SessionId = [string]$Snapshot.sessionId }
        if ([string]::IsNullOrWhiteSpace($NamespaceKey)) { $NamespaceKey = [string]$Snapshot.namespaceKey }
        $snapshotAdapterVersion = if ($Snapshot -is [Collections.IDictionary]) {
            if ($Snapshot.Contains('adapterVersion')) { $Snapshot['adapterVersion'] } else { $null }
        }
        else {
            $property = $Snapshot.PSObject.Properties['adapterVersion']
            if ($null -ne $property) { $property.Value } else { $null }
        }
        if (-not [string]::IsNullOrWhiteSpace([string]$snapshotAdapterVersion)) {
            $AdapterVersion = [string]$snapshotAdapterVersion
        }
        $snapshotNamespaceDigest = if ($Snapshot -is [Collections.IDictionary]) {
            if ($Snapshot.Contains('namespaceDigest')) { $Snapshot['namespaceDigest'] } else { $null }
        }
        else {
            $property = $Snapshot.PSObject.Properties['namespaceDigest']
            if ($null -ne $property) { $property.Value } else { $null }
        }
        if ([string]::IsNullOrWhiteSpace($NamespaceDigest) -and -not [string]::IsNullOrWhiteSpace([string]$snapshotNamespaceDigest)) {
            $NamespaceDigest = [string]$snapshotNamespaceDigest
        }
    }

    $baseRoot = Get-SquadConnectionLeaseRoot -LeaseRoot $LeaseRoot
    $cacheRoot = Join-Path $baseRoot 'cli-cache'
    if (-not (Test-Path -LiteralPath $cacheRoot -PathType Container)) {
        $null = New-Item -Path $cacheRoot -ItemType Directory -Force
    }

    if ([string]::IsNullOrWhiteSpace($NamespaceDigest) -and
        -not [string]::IsNullOrWhiteSpace($SessionId) -and
        -not [string]::IsNullOrWhiteSpace($WorkspaceRootDigest) -and
        -not [string]::IsNullOrWhiteSpace($BindingId) -and
        -not [string]::IsNullOrWhiteSpace($TargetFingerprint) -and
        -not [string]::IsNullOrWhiteSpace($AuthRefDigest)) {
        $namespace = Get-SquadConnectionNamespaceKey `
            -SessionId $SessionId `
            -WorkspaceRootDigest $WorkspaceRootDigest `
            -SquadRootRel $SquadRootRel `
            -MemberName $MemberName `
            -BindingId $BindingId `
            -TargetFingerprint $TargetFingerprint `
            -AuthRefDigest $AuthRefDigest `
            -AdapterVersion $AdapterVersion
        if ([string]::IsNullOrWhiteSpace($NamespaceKey)) { $NamespaceKey = [string]$namespace.namespaceKey }
        $NamespaceDigest = [string]$namespace.namespaceDigest
    }
    if ([string]::IsNullOrWhiteSpace($NamespaceKey) -or [string]::IsNullOrWhiteSpace($NamespaceDigest)) {
        throw 'CLI cache isolation requires a complete session namespace identity (namespaceKey and namespaceDigest).'
    }

    $safeBinding = ($BindingId -replace '[^a-zA-Z0-9_-]', '-')
    $cacheIdentity = [ordered]@{
        adapterVersion     = $AdapterVersion
        authRefDigest      = $AuthRefDigest
        bindingId          = $BindingId
        memberName         = $MemberName
        namespaceDigest    = $NamespaceDigest
        namespaceKey       = $NamespaceKey
        provider           = $Provider
        sessionId          = $SessionId
        squadRootRel       = $SquadRootRel
        targetFingerprint  = $TargetFingerprint
        workspaceRootDigest = $WorkspaceRootDigest
    }
    $cacheKeyHex = (Get-SquadConnectionSha256 -Text (ConvertTo-SquadConnectionCanonicalJson -Value $cacheIdentity) -BareHex).Substring(0, 12)
    $bindingCacheDir = Join-Path $cacheRoot "$Provider-$safeBinding-$cacheKeyHex"
    $azureConfigDir = Join-Path $bindingCacheDir 'azure-config'
    $ghConfigDir = Join-Path $bindingCacheDir 'gh-config'

    $sharedAzureExtDir = if (-not [string]::IsNullOrWhiteSpace($env:AZURE_EXTENSION_DIR)) {
        $env:AZURE_EXTENSION_DIR
    }
    else {
        Join-Path ([Environment]::GetFolderPath('UserProfile')) '.azure/cliextensions'
    }

    return [pscustomobject][ordered]@{
        cacheRoot         = $cacheRoot
        bindingCacheDir   = $bindingCacheDir
        azureConfigDir    = $azureConfigDir
        azureExtensionDir = $sharedAzureExtDir
        ghConfigDir       = $ghConfigDir
        namespaceKey      = $NamespaceKey
        namespaceDigest   = $NamespaceDigest
    }
}

function Get-SquadProcessOwnerMetadata {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [int]$OwnerPid = $PID,

        [string]$OwnerStartTimeUtc = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($OwnerStartTimeUtc)) {
        return [pscustomobject]@{
            ownerPid          = $OwnerPid
            ownerStartTimeUtc = $OwnerStartTimeUtc
            isAlive           = $true
            startTimeReadable = $true
        }
    }

    $proc = Get-Process -Id $OwnerPid -ErrorAction SilentlyContinue
    if ($null -eq $proc) {
        return [pscustomobject]@{
            ownerPid          = $OwnerPid
            ownerStartTimeUtc = $null
            isAlive           = $false
            startTimeReadable = $false
        }
    }

    try {
        $startTimeUtc = $proc.StartTime.ToUniversalTime().ToString('o')
        return [pscustomobject]@{
            ownerPid          = $OwnerPid
            ownerStartTimeUtc = $startTimeUtc
            isAlive           = $true
            startTimeReadable = $true
        }
    }
    catch {
        # Per Council C-08: When StartTime throws AccessDenied/Win32Exception on a live process,
        # treat the process as alive and rely on bounded expiresAtUtc.
        return [pscustomobject]@{
            ownerPid          = $OwnerPid
            ownerStartTimeUtc = $null
            isAlive           = $true
            startTimeReadable = $false
        }
    }
}

function ConvertTo-SquadUtcDateTimeOffset {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [DateTimeOffset]) { return $Value.ToUniversalTime() }
    if ($Value -is [datetime]) {
        $utcDt = if ($Value.Kind -eq [DateTimeKind]::Unspecified) { [datetime]::SpecifyKind($Value, [DateTimeKind]::Utc) } else { $Value.ToUniversalTime() }
        return [DateTimeOffset]$utcDt
    }
    $str = [string]$Value
    if ([string]::IsNullOrWhiteSpace($str)) { return $null }
    $parsed = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($str, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
        return $parsed.ToUniversalTime()
    }
    if ([DateTimeOffset]::TryParse($str, [ref]$parsed)) {
        return $parsed.ToUniversalTime()
    }
    return $null
}

function Test-SquadLeaseProcessActive {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $LeaseRecord
    )

    $nowUtc = [DateTimeOffset]::UtcNow
    $isExpired = $true
    $parsedExpires = ConvertTo-SquadUtcDateTimeOffset -Value $LeaseRecord.expiresAtUtc
    $expiresAtStr = if ($null -ne $parsedExpires) { $parsedExpires.ToString('o') } else { [string]$LeaseRecord.expiresAtUtc }
    if ($null -ne $parsedExpires) {
        $isExpired = ($nowUtc -ge $parsedExpires)
    }

    $ownerPid = 0
    if ($null -ne $LeaseRecord.ownerPid) {
        $ownerPid = [int]$LeaseRecord.ownerPid
    }

    $isProcessAlive = $false
    $isPidRecycled = $false
    if ($ownerPid -gt 0) {
        $proc = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
        if ($null -ne $proc) {
            try {
                $liveStartUtc = [DateTimeOffset]($proc.StartTime.ToUniversalTime())
                $recordedStartUtc = ConvertTo-SquadUtcDateTimeOffset -Value $LeaseRecord.ownerStartTimeUtc
                if ($null -ne $recordedStartUtc) {
                    $diffSeconds = [Math]::Abs(($liveStartUtc - $recordedStartUtc).TotalSeconds)
                    if ($diffSeconds -gt 2.0) {
                        $isPidRecycled = $true
                        $isProcessAlive = $false
                    }
                    else {
                        $isProcessAlive = $true
                    }
                }
                else {
                    $isProcessAlive = $true
                }
            }
            catch {
                # Unreadable StartTime on a live process is treated as active until expiresAtUtc
                $isProcessAlive = $true
            }
        }
    }

    $isActive = ($isProcessAlive -and (-not $isExpired) -and (-not $isPidRecycled))
    return [pscustomobject][ordered]@{
        isActive        = $isActive
        isProcessAlive  = $isProcessAlive
        isExpired       = $isExpired
        isPidRecycled   = $isPidRecycled
        ownerPid        = $ownerPid
        expiresAtUtc    = $expiresAtStr
    }
}

function Enter-SquadConnectionNamespaceLease {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        $Snapshot = $null,

        [string]$NamespaceKey = '',

        [string]$BindingId = '',

        [string]$TargetFingerprint = '',

        [string]$AuthRefDigest = '',

        [string]$SessionId = '',

        [string]$LeaseRoot = '',

        [int]$OwnerPid = $PID,

        [string]$OwnerStartTimeUtc = '',

        [ValidateRange(1, 86400)]
        [int]$LeaseTtlSeconds = $script:DefaultLeaseTtlSeconds,

        [switch]$HostSupportsIsolatedProcess,

        [switch]$HostSupportsIsolatedAuth
    )

    $provider = ''
    $serverId = ''
    $isolationMode = 'strict'
    $snapshotHash = ''
    if ($null -ne $Snapshot) {
        if ([string]::IsNullOrWhiteSpace($NamespaceKey)) { $NamespaceKey = [string]$Snapshot.namespaceKey }
        if ([string]::IsNullOrWhiteSpace($BindingId)) { $BindingId = [string]$Snapshot.bindingId }
        if ([string]::IsNullOrWhiteSpace($TargetFingerprint)) { $TargetFingerprint = [string]$Snapshot.targetFingerprint }
        if ([string]::IsNullOrWhiteSpace($AuthRefDigest)) { $AuthRefDigest = [string]$Snapshot.authRefDigest }
        if ([string]::IsNullOrWhiteSpace($SessionId)) { $SessionId = [string]$Snapshot.sessionId }
        if ($null -ne $Snapshot.PSObject.Properties['provider']) { $provider = [string]$Snapshot.provider }
        if ($null -ne $Snapshot.PSObject.Properties['serverId']) { $serverId = [string]$Snapshot.serverId }
        if ($null -ne $Snapshot.PSObject.Properties['isolationMode'] -and -not [string]::IsNullOrWhiteSpace([string]$Snapshot.isolationMode)) { $isolationMode = [string]$Snapshot.isolationMode }
        if ($null -ne $Snapshot.PSObject.Properties['snapshotHash']) { $snapshotHash = [string]$Snapshot.snapshotHash }
    }

    $hasExplicitHostFlags = ($PSBoundParameters.ContainsKey('HostSupportsIsolatedProcess') -or $PSBoundParameters.ContainsKey('HostSupportsIsolatedAuth'))
    $isoProcVal = if ($hasExplicitHostFlags) { [bool]$HostSupportsIsolatedProcess } else { $false }
    $isoAuthVal = if ($hasExplicitHostFlags) { [bool]$HostSupportsIsolatedAuth } else { $false }
    $hostIsoVerified = ($isoProcVal -and $isoAuthVal)
    if ($isolationMode -eq 'strict' -and -not $hostIsoVerified) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-isolation-unavailable'
            leasePath  = $null
            lockPath   = $null
            lease      = $null
            errors     = @("Strict connection isolation for binding '$BindingId' requires verified host isolation capabilities (isolatedProcess and isolatedAuth) before acquiring a namespace lease.")
        }
    }

    if ([string]::IsNullOrWhiteSpace($NamespaceKey) -or $NamespaceKey -notmatch '^ns-[0-9a-f]{16}$') {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-binding-invalid-schema'
            leasePath  = $null
            lockPath   = $null
            lease      = $null
            errors     = @("Invalid or missing namespaceKey '$NamespaceKey'.")
        }
    }

    $resolvedLeaseRoot = Get-SquadConnectionLeaseRoot -LeaseRoot $LeaseRoot
    $lockPath = Join-Path $resolvedLeaseRoot "hve-squad-conn-$NamespaceKey.lock"
    $leasePath = Join-Path $resolvedLeaseRoot "hve-squad-conn-$NamespaceKey.lease.json"

    $ownerMeta = Get-SquadProcessOwnerMetadata -OwnerPid $OwnerPid -OwnerStartTimeUtc $OwnerStartTimeUtc
    if (-not $ownerMeta.isAlive) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-isolation-unavailable'
            leasePath  = $leasePath
            lockPath   = $lockPath
            lease      = $null
            errors     = @("Caller ownerPid '$OwnerPid' is not an active process.")
        }
    }

    $generation = 1
    if (Test-Path -LiteralPath $leasePath -PathType Leaf) {
        try {
            $existingRaw = [System.IO.File]::ReadAllText($leasePath, [System.Text.UTF8Encoding]::new($false))
            $existingLease = ConvertFrom-Json -InputObject $existingRaw -Depth 16 -ErrorAction Stop
            $leaseState = Test-SquadLeaseProcessActive -LeaseRecord $existingLease
            if ($null -ne $existingLease.generation) {
                $generation = [int]$existingLease.generation
            }

            if ($leaseState.isActive) {
                if ([string]$existingLease.targetFingerprint -ne $TargetFingerprint -or [string]$existingLease.authRefDigest -ne $AuthRefDigest) {
                    return [pscustomobject][ordered]@{
                        status     = 'blocked'
                        reasonCode = 'connection-identity-drift'
                        leasePath  = $leasePath
                        lockPath   = $lockPath
                        lease      = $existingLease
                        errors     = @("Active namespace lease '$NamespaceKey' is bound to a different targetFingerprint or authRefDigest.")
                    }
                }

                if (-not [string]::IsNullOrWhiteSpace($SessionId) -and [string]$existingLease.sessionId -ne $SessionId) {
                    return [pscustomobject][ordered]@{
                        status     = 'blocked'
                        reasonCode = 'connection-isolation-unavailable'
                        leasePath  = $leasePath
                        lockPath   = $lockPath
                        lease      = $existingLease
                        errors     = @("Namespace '$NamespaceKey' is currently leased by active session '$($existingLease.sessionId)'.")
                    }
                }

                # Same active session & target identity: renew lease in place
                $generation++
                $nowUtc = [DateTimeOffset]::UtcNow
                $renewedLease = [pscustomobject][ordered]@{
                    schemaVersion             = '1.0'
                    namespaceKey              = $NamespaceKey
                    bindingId                 = $BindingId
                    provider                  = $provider
                    serverId                  = $serverId
                    isolationMode             = $isolationMode
                    snapshotHash              = $snapshotHash
                    targetFingerprint         = $TargetFingerprint
                    authRefDigest             = $AuthRefDigest
                    sessionId                 = $SessionId
                    ownerPid                  = $ownerMeta.ownerPid
                    ownerStartTimeUtc         = $ownerMeta.ownerStartTimeUtc
                    hostIsolationVerified     = $hostIsoVerified
                    hostIsolationCapabilities = [ordered]@{
                        isolatedProcess = $isoProcVal
                        isolatedAuth    = $isoAuthVal
                    }
                    snapshot                  = $Snapshot
                    acquiredAtUtc             = [string]$existingLease.acquiredAtUtc
                    renewedAtUtc              = $nowUtc.ToString('o')
                    expiresAtUtc              = $nowUtc.AddSeconds($LeaseTtlSeconds).ToString('o')
                    generation                = $generation
                }
                $jsonBytes = [System.Text.UTF8Encoding]::new($false).GetBytes(($renewedLease | ConvertTo-Json -Depth 10))
                [System.IO.File]::WriteAllBytes($leasePath, $jsonBytes)
                return [pscustomobject][ordered]@{
                    status     = 'acquired'
                    reasonCode = 'ok'
                    reclaimed  = $false
                    renewed    = $true
                    leasePath  = $leasePath
                    lockPath   = $lockPath
                    lease      = $renewedLease
                    errors     = @()
                }
            }
            else {
                # Stale/expired lease: reclaim safely without killing any process
                $generation++
                Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $leasePath -Force -ErrorAction SilentlyContinue
            }
        }
        catch {
            # Corrupted lease file: remove if lock can be reclaimed
            Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $leasePath -Force -ErrorAction SilentlyContinue
        }
    }
    elseif (Test-Path -LiteralPath $lockPath -PathType Leaf) {
        # Orphaned lock file without lease metadata: check age or remove
        $lockItem = Get-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
        if ($null -ne $lockItem -and (([DateTimeOffset]::UtcNow - $lockItem.LastWriteTimeUtc).TotalSeconds -gt $LeaseTtlSeconds)) {
            Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
        }
    }

    # Acquire exclusive lock file using FileMode::CreateNew
    $lockStream = $null
    try {
        $lockStream = [System.IO.File]::Open(
            $lockPath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        $nowUtc = [DateTimeOffset]::UtcNow
        $leaseRecord = [pscustomobject][ordered]@{
            schemaVersion             = '1.0'
            namespaceKey              = $NamespaceKey
            bindingId                 = $BindingId
            provider                  = $provider
            serverId                  = $serverId
            isolationMode             = $isolationMode
            snapshotHash              = $snapshotHash
            targetFingerprint         = $TargetFingerprint
            authRefDigest             = $AuthRefDigest
            sessionId                 = $SessionId
            ownerPid                  = $ownerMeta.ownerPid
            ownerStartTimeUtc         = $ownerMeta.ownerStartTimeUtc
            hostIsolationVerified     = $hostIsoVerified
            hostIsolationCapabilities = [ordered]@{
                isolatedProcess = $isoProcVal
                isolatedAuth    = $isoAuthVal
            }
            snapshot                  = $Snapshot
            acquiredAtUtc             = $nowUtc.ToString('o')
            renewedAtUtc              = $nowUtc.ToString('o')
            expiresAtUtc              = $nowUtc.AddSeconds($LeaseTtlSeconds).ToString('o')
            generation                = $generation
        }
        $leaseJson = $leaseRecord | ConvertTo-Json -Depth 10
        $leaseBytes = [System.Text.UTF8Encoding]::new($false).GetBytes($leaseJson)
        $lockStream.Write($leaseBytes, 0, $leaseBytes.Length)
        $lockStream.Flush()
        $lockStream.Dispose()
        $lockStream = $null

        $tempLeasePath = "$leasePath.tmp-$PID-$([Guid]::NewGuid().ToString('N'))"
        [System.IO.File]::WriteAllBytes($tempLeasePath, $leaseBytes)
        Move-Item -LiteralPath $tempLeasePath -Destination $leasePath -Force

        return [pscustomobject][ordered]@{
            status     = 'acquired'
            reasonCode = 'ok'
            reclaimed  = ($generation -gt 1)
            renewed    = $false
            leasePath  = $leasePath
            lockPath   = $lockPath
            lease      = $leaseRecord
            errors     = @()
        }
    }
    catch {
        if ($null -ne $lockStream) {
            $lockStream.Dispose()
        }
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-isolation-unavailable'
            leasePath  = $leasePath
            lockPath   = $lockPath
            lease      = $null
            errors     = @("Failed to acquire exclusive namespace lease '$NamespaceKey': $($_.Exception.Message)")
        }
    }
}

function Test-SquadConnectionNamespaceLease {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        $Snapshot = $null,

        [string]$NamespaceKey = '',

        [string]$ExpectedTargetFingerprint = '',

        [string]$ExpectedAuthRefDigest = '',

        [string]$ExpectedSessionId = '',

        [string]$LeaseRoot = ''
    )

    if ($null -ne $Snapshot) {
        if ([string]::IsNullOrWhiteSpace($NamespaceKey)) { $NamespaceKey = [string]$Snapshot.namespaceKey }
        if ([string]::IsNullOrWhiteSpace($ExpectedTargetFingerprint)) { $ExpectedTargetFingerprint = [string]$Snapshot.targetFingerprint }
        if ([string]::IsNullOrWhiteSpace($ExpectedAuthRefDigest)) { $ExpectedAuthRefDigest = [string]$Snapshot.authRefDigest }
        if ([string]::IsNullOrWhiteSpace($ExpectedSessionId)) { $ExpectedSessionId = [string]$Snapshot.sessionId }
    }

    $resolvedLeaseRoot = Get-SquadConnectionLeaseRoot -LeaseRoot $LeaseRoot
    $leasePath = Join-Path $resolvedLeaseRoot "hve-squad-conn-$NamespaceKey.lease.json"
    if (-not (Test-Path -LiteralPath $leasePath -PathType Leaf)) {
        return [pscustomobject][ordered]@{
            status     = 'missing'
            reasonCode = 'connection-isolation-unavailable'
            isActive   = $false
            lease      = $null
            errors     = @("No namespace lease exists for '$NamespaceKey'.")
        }
    }

    try {
        $raw = [System.IO.File]::ReadAllText($leasePath, [System.Text.UTF8Encoding]::new($false))
        $lease = ConvertFrom-Json -InputObject $raw -Depth 16 -ErrorAction Stop
        $state = Test-SquadLeaseProcessActive -LeaseRecord $lease

        if (-not [string]::IsNullOrWhiteSpace($ExpectedTargetFingerprint) -and [string]$lease.targetFingerprint -ne $ExpectedTargetFingerprint) {
            return [pscustomobject][ordered]@{
                status     = 'blocked'
                reasonCode = 'connection-identity-drift'
                isActive   = $state.isActive
                lease      = $lease
                errors     = @("Namespace lease '$NamespaceKey' targetFingerprint '$($lease.targetFingerprint)' drifted from expected '$ExpectedTargetFingerprint'.")
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($ExpectedAuthRefDigest) -and [string]$lease.authRefDigest -ne $ExpectedAuthRefDigest) {
            return [pscustomobject][ordered]@{
                status     = 'blocked'
                reasonCode = 'connection-identity-drift'
                isActive   = $state.isActive
                lease      = $lease
                errors     = @("Namespace lease '$NamespaceKey' authRefDigest '$($lease.authRefDigest)' drifted from expected '$ExpectedAuthRefDigest'.")
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($ExpectedSessionId) -and [string]$lease.sessionId -ne $ExpectedSessionId) {
            return [pscustomobject][ordered]@{
                status     = 'blocked'
                reasonCode = 'connection-isolation-unavailable'
                isActive   = $state.isActive
                lease      = $lease
                errors     = @("Namespace lease '$NamespaceKey' is owned by session '$($lease.sessionId)', not '$ExpectedSessionId'.")
            }
        }

        if (-not $state.isActive) {
            return [pscustomobject][ordered]@{
                status     = 'stale'
                reasonCode = 'connection-isolation-unavailable'
                isActive   = $false
                lease      = $lease
                errors     = @("Namespace lease '$NamespaceKey' is stale or expired.")
            }
        }

        return [pscustomobject][ordered]@{
            status     = 'ok'
            reasonCode = 'ok'
            isActive   = $true
            lease      = $lease
            errors     = @()
        }
    }
    catch {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-isolation-unavailable'
            isActive   = $false
            lease      = $null
            errors     = @("Failed to inspect namespace lease '$NamespaceKey': $($_.Exception.Message)")
        }
    }
}

function Exit-SquadConnectionNamespaceLease {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        $Snapshot = $null,

        [string]$NamespaceKey = '',

        [string]$SessionId = '',

        [string]$LeaseRoot = '',

        [switch]$Force
    )

    if ($null -ne $Snapshot) {
        if ([string]::IsNullOrWhiteSpace($NamespaceKey)) { $NamespaceKey = [string]$Snapshot.namespaceKey }
        if ([string]::IsNullOrWhiteSpace($SessionId)) { $SessionId = [string]$Snapshot.sessionId }
    }

    $resolvedLeaseRoot = Get-SquadConnectionLeaseRoot -LeaseRoot $LeaseRoot
    $lockPath = Join-Path $resolvedLeaseRoot "hve-squad-conn-$NamespaceKey.lock"
    $leasePath = Join-Path $resolvedLeaseRoot "hve-squad-conn-$NamespaceKey.lease.json"

    if (-not $Force -and (Test-Path -LiteralPath $leasePath -PathType Leaf)) {
        try {
            $raw = [System.IO.File]::ReadAllText($leasePath, [System.Text.UTF8Encoding]::new($false))
            $lease = ConvertFrom-Json -InputObject $raw -Depth 16 -ErrorAction Stop
            $state = Test-SquadLeaseProcessActive -LeaseRecord $lease
            if ($state.isActive -and -not [string]::IsNullOrWhiteSpace($SessionId) -and [string]$lease.sessionId -ne $SessionId) {
                return [pscustomobject][ordered]@{
                    status     = 'blocked'
                    reasonCode = 'connection-isolation-unavailable'
                    released   = $false
                    errors     = @("Cannot release active lease '$NamespaceKey' owned by session '$($lease.sessionId)'.")
                }
            }
        }
        catch {
            $null = $_
        }
    }

    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $leasePath -Force -ErrorAction SilentlyContinue

    return [pscustomobject][ordered]@{
        status     = 'released'
        reasonCode = 'ok'
        released   = $true
        errors     = @()
    }
}

function Get-SquadConnectionLeaseDiagnostics {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [string]$LeaseRoot = ''
    )

    $resolvedLeaseRoot = Get-SquadConnectionLeaseRoot -LeaseRoot $LeaseRoot
    $activeLeases = [System.Collections.Generic.List[object]]::new()
    $staleLeases = [System.Collections.Generic.List[object]]::new()

    if (Test-Path -LiteralPath $resolvedLeaseRoot -PathType Container) {
        $leaseFiles = @(Get-ChildItem -LiteralPath $resolvedLeaseRoot -Filter 'hve-squad-conn-*.lease.json' -File -ErrorAction SilentlyContinue)
        foreach ($file in $leaseFiles) {
            try {
                $raw = [System.IO.File]::ReadAllText($file.FullName, [System.Text.UTF8Encoding]::new($false))
                $lease = ConvertFrom-Json -InputObject $raw -Depth 16 -ErrorAction Stop
                $state = Test-SquadLeaseProcessActive -LeaseRecord $lease
                $entry = [pscustomobject][ordered]@{
                    namespaceKey      = [string]$lease.namespaceKey
                    bindingId         = [string]$lease.bindingId
                    sessionId         = [string]$lease.sessionId
                    ownerPid          = $state.ownerPid
                    isActive          = $state.isActive
                    isExpired         = $state.isExpired
                    isProcessAlive    = $state.isProcessAlive
                    expiresAtUtc      = $state.expiresAtUtc
                    leasePath         = $file.FullName
                }
                if ($state.isActive) {
                    $activeLeases.Add($entry)
                }
                else {
                    $staleLeases.Add($entry)
                }
            }
            catch {
                $staleLeases.Add([pscustomobject][ordered]@{
                    namespaceKey   = $file.BaseName
                    bindingId      = 'corrupt'
                    sessionId      = ''
                    ownerPid       = 0
                    isActive       = $false
                    isExpired      = $true
                    isProcessAlive = $false
                    expiresAtUtc   = ''
                    leasePath      = $file.FullName
                })
            }
        }
    }

    $cacheRoot = Join-Path $resolvedLeaseRoot 'cli-cache'
    $cliCacheDirs = @()
    if (Test-Path -LiteralPath $cacheRoot -PathType Container) {
        $cliCacheDirs = @(Get-ChildItem -LiteralPath $cacheRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    }

    return [pscustomobject][ordered]@{
        leaseRoot         = $resolvedLeaseRoot
        activeLeaseCount  = $activeLeases.Count
        staleLeaseCount   = $staleLeases.Count
        activeLeases      = @($activeLeases)
        staleLeases       = @($staleLeases)
        cliCacheDirCount  = $cliCacheDirs.Count
        cliCacheDirs      = $cliCacheDirs
    }
}

function Get-SquadProviderAdapterCapabilities {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('azure-devops', 'github', 'jira', 'azure', 'webhook', 'custom-connector', 'generic-mcp', 'reference-mock')]
        [string]$Provider
    )

    $scriptEnforced = [pscustomobject][ordered]@{
        targetSchemaValidation  = $true
        projectParameterPinning = $true
        operationAllowlist      = $true
        snapshotIntegrity       = $true
        namespaceLeaseLock      = $true
    }

    $hostRuntimeRequired = [pscustomobject][ordered]@{
        perNamespaceProcessLaunch = ($Provider -ne 'reference-mock')
        isolatedAuthRefResolution = ($Provider -ne 'reference-mock')
        liveTargetIdentityProbe   = ($Provider -ne 'reference-mock')
    }

    return [pscustomobject][ordered]@{
        provider            = $Provider
        adapterVersion      = $script:AdapterContractVersion
        conformanceLevel    = if ($Provider -in @('azure-devops', 'reference-mock')) { 'full' } else { 'contract-and-invocation' }
        scriptEnforced      = $scriptEnforced
        hostRuntimeRequired = $hostRuntimeRequired
    }
}

function Test-SquadProviderLegacyTargetProof {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('azure-devops', 'github', 'jira', 'azure', 'webhook', 'custom-connector', 'generic-mcp', 'reference-mock')]
        [string]$Provider,

        [Parameter(Mandatory)]
        $CandidateTarget,

        [Parameter(Mandatory)]
        $ProbedTarget,

        [ValidateSet('read', 'diagnose')]
        [string]$Operation = 'read'
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    $capabilities = Get-SquadProviderAdapterCapabilities -Provider $Provider
    if ($ProbedTarget -isnot [Collections.IDictionary]) {
        return [pscustomobject]@{
            status = 'blocked'; reasonCode = 'legacy-target-unverifiable'; verified = $false
            provider = $Provider; target = $null; authRef = ''; errors = @('Adapter target proof must be an object.')
        }
    }
    if (-not $ProbedTarget.Contains('verified') -or $ProbedTarget['verified'] -isnot [bool] -or -not [bool]$ProbedTarget['verified']) {
        $errors.Add('Adapter target proof does not attest verified=true.')
    }
    if (-not $ProbedTarget.Contains('proofSource') -or [string]$ProbedTarget['proofSource'] -cne 'provider-adapter') {
        $errors.Add("Adapter target proofSource must be 'provider-adapter'.")
    }
    if (-not $ProbedTarget.Contains('adapterVersion') -or [string]$ProbedTarget['adapterVersion'] -cne [string]$capabilities.adapterVersion) {
        $errors.Add("Adapter target proof adapterVersion must be '$($capabilities.adapterVersion)'.")
    }
    if ($ProbedTarget.Contains('provider') -and [string]$ProbedTarget['provider'] -cne $Provider) {
        $errors.Add("Adapter target proof provider '$($ProbedTarget['provider'])' does not match '$Provider'.")
    }

    $targetProof = if ($ProbedTarget.Contains('target') -and $ProbedTarget['target'] -is [Collections.IDictionary]) {
        $ProbedTarget['target']
    }
    else {
        $targetProofNode = [ordered]@{}
        foreach ($k in $ProbedTarget.Keys) {
            if ([string]$k -notin @('verified', 'proofSource', 'adapterVersion', 'provider', 'authRef', 'authRefDigest')) {
                $targetProofNode[[string]$k] = $ProbedTarget[$k]
            }
        }
        $targetProofNode
    }
    $candidateNode = if ($CandidateTarget -is [Collections.IDictionary]) {
        ConvertTo-SquadConnectionCanonicalNode -Value $CandidateTarget
    }
    else {
        $null
    }
    if ($null -eq $candidateNode -or $candidateNode.Count -eq 0) {
        $errors.Add('Adapter target proof candidate target is empty or invalid.')
    }
    else {
        $proofNode = ConvertTo-SquadConnectionCanonicalNode -Value $targetProof
        $sameKeys = $candidateNode.Keys.Count -eq $proofNode.Keys.Count
        if ($sameKeys) {
            foreach ($key in $candidateNode.Keys) {
                if (-not $proofNode.Contains($key) -or [string]$proofNode[$key] -cne [string]$candidateNode[$key]) {
                    $sameKeys = $false
                    break
                }
            }
        }
        if (-not $sameKeys) {
            $errors.Add('Adapter-produced target does not exactly match the sole ambient candidate.')
        }
    }

    $authRef = if ($ProbedTarget.Contains('authRef')) { ([string]$ProbedTarget['authRef']).Trim() } else { '' }
    if ([string]::IsNullOrWhiteSpace($authRef)) {
        $errors.Add('Adapter target proof is missing exact authRef.')
    }
    elseif ($ProbedTarget.Contains('authRefDigest') -and
        [string]$ProbedTarget['authRefDigest'] -cne (Get-SquadConnectionAuthRefDigest -Provider $Provider -AuthRef $authRef)) {
        $errors.Add('Adapter target proof authRefDigest does not match authRef.')
    }

    if ($null -ne $candidateNode) {
        $validation = Test-SquadConnectionBindingSchema -InputObject ([ordered]@{
                schemaVersion = '1.0'
                scope = 'squad'
                bindings = @([ordered]@{
                    bindingId = 'legacy-default'
                    provider = $Provider
                    serverId = "$Provider-legacy"
                    target = $candidateNode
                    authRef = $authRef
                    allowedRoles = @('*')
                    allowedConnectors = @('*')
                    allowedOperations = @($Operation)
                    isolationMode = 'legacy-single-target'
                })
            }) -ExpectedScope 'squad'
        if (-not $validation.valid) {
            $errors.AddRange([string[]]@($validation.errors))
        }
    }

    return [pscustomobject][ordered]@{
        status = if ($errors.Count -eq 0) { 'ok' } else { 'blocked' }
        reasonCode = if ($errors.Count -eq 0) { 'ok' } else { 'legacy-target-unverifiable' }
        verified = ($errors.Count -eq 0)
        provider = $Provider
        target = $candidateNode
        authRef = $authRef
        errors = @($errors)
    }
}

function Assert-SquadConnectionIsolationCapability {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Snapshot,

        [ValidateSet('read', 'write', 'approve', 'notify', 'diagnose')]
        [string]$Operation = 'read',

        [switch]$HostSupportsIsolatedProcess,

        [switch]$HostSupportsIsolatedAuth,

        [switch]$MultiBindingActive
    )

    $snapCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $Snapshot
    if (-not $snapCheck.valid) {
        return [pscustomobject][ordered]@{
            status              = 'blocked'
            reasonCode          = $snapCheck.reasonCode
            isolationStatus     = 'blocked'
            capabilities        = $null
            errors              = @($snapCheck.errors)
        }
    }

    $provider = [string]$Snapshot.provider
    $capabilities = Get-SquadProviderAdapterCapabilities -Provider $provider
    $isolationMode = [string]$Snapshot.isolationMode
    $isMutating = ($Operation -in @('write', 'approve', 'notify'))

    if ($isolationMode -eq 'legacy-single-target' -and ($isMutating -or $MultiBindingActive)) {
        return [pscustomobject][ordered]@{
            status          = 'blocked'
            reasonCode      = 'connection-isolation-unavailable'
            isolationStatus = 'blocked'
            capabilities    = $capabilities
            errors          = @("isolationMode 'legacy-single-target' cannot be used for mutating operation '$Operation' or when multiple bindings are active.")
        }
    }

    # reference-mock is self-contained for deterministic offline conformance tests unless explicitly simulating host lack of isolation
    if ($provider -eq 'reference-mock' -and -not $PSBoundParameters.ContainsKey('HostSupportsIsolatedProcess') -and -not $PSBoundParameters.ContainsKey('HostSupportsIsolatedAuth')) {
        $HostSupportsIsolatedProcess = $true
        $HostSupportsIsolatedAuth = $true
    }

    if ($isolationMode -eq 'strict' -or $isMutating -or $MultiBindingActive) {
        if (-not ($HostSupportsIsolatedProcess -and $HostSupportsIsolatedAuth)) {
            $missing = [System.Collections.Generic.List[string]]::new()
            if (-not $HostSupportsIsolatedProcess) { $missing.Add('perNamespaceProcessLaunch') }
            if (-not $HostSupportsIsolatedAuth) { $missing.Add('isolatedAuthRefResolution') }
            return [pscustomobject][ordered]@{
                status          = 'blocked'
                reasonCode      = 'connection-isolation-unavailable'
                isolationStatus = 'unsupported'
                capabilities    = $capabilities
                errors          = @("Strict connection isolation for provider '$provider' (binding '$($Snapshot.bindingId)') requires host capabilities [$($missing -join ', ')] which are not satisfied in the current host context.")
            }
        }
    }

    $isoStatus = if ($isolationMode -eq 'legacy-single-target') { 'legacy-unisolated' } else { 'verified' }
    return [pscustomobject][ordered]@{
        status          = 'ok'
        reasonCode      = 'ok'
        isolationStatus = $isoStatus
        capabilities    = $capabilities
        errors          = @()
    }
}

function Test-SquadProviderTargetContext {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Snapshot,

        [AllowNull()]
        $ProbedTarget = $null,

        [switch]$DetectIdentityDrift
    )

    $snapCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $Snapshot
    if (-not $snapCheck.valid) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = $snapCheck.reasonCode
            errors     = @($snapCheck.errors)
        }
    }

    if ($null -eq $ProbedTarget) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-target-verification-failed'
            errors     = @("Target verification requested for binding '$($Snapshot.bindingId)', but no probed target context was provided.")
        }
    }

    $failReason = if ($DetectIdentityDrift) { 'connection-identity-drift' } else { 'connection-target-verification-failed' }
    $errors = [System.Collections.Generic.List[string]]::new()

    $expectedTarget = ConvertTo-SquadConnectionCanonicalNode -Value $Snapshot.target
    foreach ($key in $expectedTarget.Keys) {
        $expectedVal = [string]$expectedTarget[$key]
        $actualVal = if ($ProbedTarget -is [System.Collections.IDictionary]) {
            if ($ProbedTarget.Contains($key)) { [string]$ProbedTarget[$key] } else { $null }
        }
        else {
            $prop = $ProbedTarget.PSObject.Properties[$key]
            if ($null -ne $prop) { [string]$prop.Value } else { $null }
        }

        if ([string]::IsNullOrWhiteSpace($actualVal) -or -not $actualVal.Equals($expectedVal, [System.StringComparison]::Ordinal)) {
            $errors.Add("Target property '$key' mismatch for binding '$($Snapshot.bindingId)': expected '$expectedVal', got '$actualVal'.")
        }
    }

    # Check optional authRef / authRefDigest on probed target if supplied
    $probedAuthRef = if ($ProbedTarget -is [System.Collections.IDictionary] -and $ProbedTarget.Contains('authRef')) { [string]$ProbedTarget['authRef'] } elseif ($ProbedTarget -is [pscustomobject] -and $null -ne $ProbedTarget.PSObject.Properties['authRef']) { [string]$ProbedTarget.authRef } else { $null }
    if (-not [string]::IsNullOrWhiteSpace($probedAuthRef) -and $probedAuthRef -ne [string]$Snapshot.authRef) {
        $errors.Add("Probed authRef '$probedAuthRef' does not match snapshot authRef '$($Snapshot.authRef)'.")
    }

    $probedAuthDigest = if ($ProbedTarget -is [System.Collections.IDictionary] -and $ProbedTarget.Contains('authRefDigest')) { [string]$ProbedTarget['authRefDigest'] } elseif ($ProbedTarget -is [pscustomobject] -and $null -ne $ProbedTarget.PSObject.Properties['authRefDigest']) { [string]$ProbedTarget.authRefDigest } else { $null }
    if (-not [string]::IsNullOrWhiteSpace($probedAuthDigest) -and $probedAuthDigest -ne [string]$Snapshot.authRefDigest) {
        $errors.Add("Probed authRefDigest '$probedAuthDigest' does not match snapshot authRefDigest '$($Snapshot.authRefDigest)'.")
    }

    if ($errors.Count -gt 0) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = $failReason
            errors     = @($errors)
        }
    }

    return [pscustomobject][ordered]@{
        status            = 'ok'
        reasonCode        = 'ok'
        targetFingerprint = [string]$Snapshot.targetFingerprint
        errors            = @()
    }
}

function New-SquadIsolatedLaunchSpec {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Snapshot,

        [string]$LeaseRoot = ''
    )

    $snapCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $Snapshot
    if (-not $snapCheck.valid) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = $snapCheck.reasonCode
            launchSpec = $null
            errors     = @($snapCheck.errors)
        }
    }

    $provider = [string]$Snapshot.provider
    $bindingId = [string]$Snapshot.bindingId
    $nsKey = [string]$Snapshot.namespaceKey
    $nsShort = ($nsKey -replace '^ns-', '').Substring(0, 8)
    $cliCache = Get-SquadConnectionCliCachePaths -Snapshot $Snapshot -LeaseRoot $LeaseRoot
    $ops = @($Snapshot.allowedOperations | ForEach-Object { [string]$_ })

    switch ($provider) {
        'azure-devops' {
            $org = [string]$Snapshot.target.organization
            $proj = [string]$Snapshot.target.project
            $tenant = if ($Snapshot.target -is [System.Collections.IDictionary] -and $Snapshot.target.Contains('tenant')) { [string]$Snapshot.target['tenant'] } elseif ($null -ne $Snapshot.target.PSObject.Properties['tenant']) { [string]$Snapshot.target.tenant } else { '' }
            $repo = if ($Snapshot.target -is [System.Collections.IDictionary] -and $Snapshot.target.Contains('repository')) { [string]$Snapshot.target['repository'] } elseif ($null -ne $Snapshot.target.PSObject.Properties['repository']) { [string]$Snapshot.target.repository } else { '' }

            $domains = [System.Collections.Generic.List[string]]::new()
            $domains.Add('core')
            $domains.Add('work')
            $domains.Add('work-items')
            if (-not [string]::IsNullOrWhiteSpace($repo)) {
                $domains.Add('repositories')
            }

            $argsList = [System.Collections.Generic.List[string]]::new()
            $argsList.Add('-y')
            $argsList.Add('@azure-devops/mcp')
            $argsList.Add($org)
            if (-not [string]::IsNullOrWhiteSpace($tenant)) {
                $argsList.Add('--tenant')
                $argsList.Add($tenant)
            }
            $argsList.Add('--domains')
            foreach ($d in $domains) {
                $argsList.Add($d)
            }

            $spec = [pscustomobject][ordered]@{
                provider          = $provider
                serverAlias       = if (-not [string]::IsNullOrWhiteSpace([string]$Snapshot.serverId)) {
                    [string]$Snapshot.serverId
                }
                else {
                    "ado-$bindingId-$nsShort"
                }
                namespaceKey      = $nsKey
                command           = 'npx'
                args              = @($argsList)
                pinnedTarget      = [ordered]@{
                    organization = $org
                    project      = $proj
                    tenant       = $tenant
                    repository   = $repo
                }
                authRef           = [string]$Snapshot.authRef
                authRefDigest     = [string]$Snapshot.authRefDigest
                environmentRefs   = [ordered]@{
                    ADO_MCP_AUTH_TOKEN_REF = [string]$Snapshot.authRef
                    AZURE_CONFIG_DIR       = $cliCache.azureConfigDir
                    AZURE_EXTENSION_DIR    = $cliCache.azureExtensionDir
                }
                allowedOperations = $ops
            }
            return [pscustomobject][ordered]@{
                status     = 'ok'
                reasonCode = 'ok'
                launchSpec = $spec
                errors     = @()
            }
        }
        'github' {
            $ghHost = [string]$Snapshot.target.host
            $account = [string]$Snapshot.target.account
            $repository = [string]$Snapshot.target.repository
            $purpose = [string]$Snapshot.target.purpose
            $spec = [pscustomobject][ordered]@{
                provider          = $provider
                serverAlias       = "github-$bindingId-$nsShort"
                namespaceKey      = $nsKey
                command           = 'gh'
                args              = @('--repo', "$account/$repository")
                pinnedTarget      = [ordered]@{
                    host       = $ghHost
                    account    = $account
                    repository = $repository
                    purpose    = $purpose
                }
                authRef           = [string]$Snapshot.authRef
                authRefDigest     = [string]$Snapshot.authRefDigest
                environmentRefs   = [ordered]@{
                    GH_HOST       = $ghHost
                    GH_REPO       = "$account/$repository"
                    GH_AUTH_REF   = [string]$Snapshot.authRef
                    GH_CONFIG_DIR = $cliCache.ghConfigDir
                }
                allowedOperations = $ops
            }
            return [pscustomobject][ordered]@{
                status     = 'ok'
                reasonCode = 'ok'
                launchSpec = $spec
                errors     = @()
            }
        }
        default {
            $spec = [pscustomobject][ordered]@{
                provider          = $provider
                serverAlias       = "$provider-$bindingId-$nsShort"
                namespaceKey      = $nsKey
                command           = 'provider-adapter'
                args              = @('--provider', $provider, '--namespace', $nsKey)
                pinnedTarget      = ConvertTo-SquadConnectionCanonicalNode -Value $Snapshot.target
                authRef           = [string]$Snapshot.authRef
                authRefDigest     = [string]$Snapshot.authRefDigest
                environmentRefs   = [ordered]@{
                    SQUAD_AUTH_REF        = [string]$Snapshot.authRef
                    AZURE_CONFIG_DIR      = $cliCache.azureConfigDir
                    AZURE_EXTENSION_DIR   = $cliCache.azureExtensionDir
                    GH_CONFIG_DIR         = $cliCache.ghConfigDir
                }
                allowedOperations = $ops
            }
            return [pscustomobject][ordered]@{
                status     = 'ok'
                reasonCode = 'ok'
                launchSpec = $spec
                errors     = @()
            }
        }
    }
}

function Get-SquadToolRequiredOperation {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Provider,

        [AllowEmptyString()]
        [string]$ToolName = '',

        [ValidateSet('read', 'write', 'approve', 'notify', 'diagnose')]
        [string]$DefaultOperation = 'read'
    )

    if ([string]::IsNullOrWhiteSpace($ToolName)) {
        return $DefaultOperation
    }

    switch ($Provider) {
        'azure-devops' {
            $normalizedTool = $ToolName -replace '^(?:(?:mcp_)?azure[-_]devops[-_]|ado[-_])', ''
            foreach ($pattern in $script:AdoWriteToolPatterns) {
                if ($normalizedTool -match $pattern -or $ToolName -match $pattern) {
                    return 'write'
                }
            }
            return $DefaultOperation
        }
        'github' {
            if ($ToolName -match '(?i)(?:approve|review_approve|pr_review_approve)') {
                return 'approve'
            }
            if ($ToolName -match '(?i)(?:create|update|edit|close|delete|write|comment|merge|label)') {
                return 'write'
            }
            return $DefaultOperation
        }
        'webhook' {
            return 'notify'
        }
        default {
            if ($ToolName -match '(?i)(?:_write$|^write_|create|update|delete|mutate|upsert|publish|deploy|transition)') {
                return 'write'
            }
            return $DefaultOperation
        }
    }
}

function Test-SquadProviderInvocation {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Snapshot,

        [AllowEmptyString()]
        [string]$ToolName = '',

        [ValidateSet('read', 'write', 'approve', 'notify', 'diagnose')]
        [string]$Operation = 'read',

        [AllowNull()]
        $ToolParameters = $null
    )

    $snapCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $Snapshot
    if (-not $snapCheck.valid) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = $snapCheck.reasonCode
            errors     = @($snapCheck.errors)
        }
    }

    $provider = [string]$Snapshot.provider
    $effectiveOp = Get-SquadToolRequiredOperation -Provider $provider -ToolName $ToolName -DefaultOperation $Operation
    $allowedOps = @($Snapshot.allowedOperations | ForEach-Object { [string]$_ })

    if ($effectiveOp -notin $allowedOps) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-binding-unauthorized-operation'
            errors     = @("Invocation '$ToolName' requires operation '$effectiveOp', which is not permitted by binding '$($Snapshot.bindingId)' (allowed: $($allowedOps -join ', ')).")
        }
    }

    if ([string]$Snapshot.isolationMode -eq 'legacy-single-target' -and $effectiveOp -in @('write', 'approve', 'notify')) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-isolation-unavailable'
            errors     = @("Mutating operation '$effectiveOp' is blocked under 'legacy-single-target' isolationMode.")
        }
    }

    $paramDict = [ordered]@{}
    if ($null -ne $ToolParameters) {
        if ($ToolParameters -is [System.Collections.IDictionary]) {
            foreach ($k in $ToolParameters.Keys) {
                $paramDict[[string]$k] = $ToolParameters[$k]
            }
        }
        elseif ($ToolParameters -is [pscustomobject]) {
            foreach ($p in $ToolParameters.PSObject.Properties) {
                $paramDict[[string]$p.Name] = $p.Value
            }
        }
    }

    $errors = [System.Collections.Generic.List[string]]::new()

    if ($paramDict.Contains('authRef') -and -not [string]::IsNullOrWhiteSpace([string]$paramDict['authRef'])) {
        if (([string]$paramDict['authRef']) -cne [string]$Snapshot.authRef) {
            return [pscustomobject][ordered]@{
                status     = 'blocked'
                reasonCode = 'connection-identity-drift'
                errors     = @("Invocation authRef '$($paramDict['authRef'])' drifted from pinned snapshot authRef '$($Snapshot.authRef)'.")
            }
        }
    }
    if ($paramDict.Contains('authRefDigest') -and -not [string]::IsNullOrWhiteSpace([string]$paramDict['authRefDigest'])) {
        if (([string]$paramDict['authRefDigest']) -cne [string]$Snapshot.authRefDigest) {
            return [pscustomobject][ordered]@{
                status     = 'blocked'
                reasonCode = 'connection-identity-drift'
                errors     = @("Invocation authRefDigest '$($paramDict['authRefDigest'])' drifted from pinned snapshot authRefDigest '$($Snapshot.authRefDigest)'.")
            }
        }
    }

    switch ($provider) {
        'azure-devops' {
            $expectedOrg = [string]$Snapshot.target.organization
            $expectedProj = [string]$Snapshot.target.project
            $expectedRepo = if ($Snapshot.target -is [System.Collections.IDictionary] -and $Snapshot.target.Contains('repository')) { [string]$Snapshot.target['repository'] } elseif ($null -ne $Snapshot.target.PSObject.Properties['repository']) { [string]$Snapshot.target.repository } else { '' }

            $actualProj = if ($paramDict.Contains('project')) { [string]$paramDict['project'] } else { '' }
            if ([string]::IsNullOrWhiteSpace($actualProj) -or -not $actualProj.Equals($expectedProj, [System.StringComparison]::Ordinal)) {
                $errors.Add("Azure DevOps invocation requires explicit project '$expectedProj'; got '$actualProj'.")
            }

            if ($paramDict.Contains('organization') -and -not [string]::IsNullOrWhiteSpace([string]$paramDict['organization'])) {
                $actualOrg = [string]$paramDict['organization']
                if (-not $actualOrg.Equals($expectedOrg, [System.StringComparison]::Ordinal)) {
                    $errors.Add("Azure DevOps invocation organization '$actualOrg' does not match pinned target organization '$expectedOrg'.")
                }
            }

            $actualRepo = if ($paramDict.Contains('repository')) {
                [string]$paramDict['repository']
            }
            elseif ($paramDict.Contains('repositoryId')) {
                [string]$paramDict['repositoryId']
            }
            elseif ($paramDict.Contains('repositoryNameOrId')) {
                [string]$paramDict['repositoryNameOrId']
            }
            else {
                ''
            }
            if (-not [string]::IsNullOrWhiteSpace($expectedRepo) -and -not [string]::IsNullOrWhiteSpace($actualRepo)) {
                if (-not $actualRepo.Equals($expectedRepo, [System.StringComparison]::Ordinal)) {
                    $errors.Add("Azure DevOps invocation repository '$actualRepo' does not match pinned target repository '$expectedRepo'.")
                }
            }
        }
        'github' {
            $expectedHost = [string]$Snapshot.target.host
            $expectedAccount = [string]$Snapshot.target.account
            $expectedRepo = [string]$Snapshot.target.repository
            $expectedPurpose = [string]$Snapshot.target.purpose

            if ($effectiveOp -eq 'approve' -and $expectedPurpose -ne 'approval') {
                return [pscustomobject][ordered]@{
                    status     = 'blocked'
                    reasonCode = 'connection-binding-unauthorized-operation'
                    errors     = @("GitHub approval operation requires a binding with target.purpose == 'approval'; binding '$($Snapshot.bindingId)' has purpose '$expectedPurpose'.")
                }
            }
            if ($effectiveOp -eq 'write' -and $expectedPurpose -eq 'approval' -and $ToolName -notmatch '(?i)approve|review') {
                return [pscustomobject][ordered]@{
                    status     = 'blocked'
                    reasonCode = 'connection-binding-unauthorized-operation'
                    errors     = @("GitHub work-item write operation requires target.purpose == 'work'; binding '$($Snapshot.bindingId)' is scoped to 'approval'.")
                }
            }

            $ownerVal = if ($paramDict.Contains('owner')) { [string]$paramDict['owner'] } elseif ($paramDict.Contains('account')) { [string]$paramDict['account'] } else { '' }
            if (-not [string]::IsNullOrWhiteSpace($ownerVal) -and -not $ownerVal.Equals($expectedAccount, [System.StringComparison]::OrdinalIgnoreCase)) {
                $errors.Add("GitHub invocation owner/account '$ownerVal' does not match pinned target account '$expectedAccount'.")
            }

            $repoVal = if ($paramDict.Contains('repo')) { [string]$paramDict['repo'] } elseif ($paramDict.Contains('repository')) { [string]$paramDict['repository'] } elseif ($paramDict.Contains('repo_full_name')) { [string]$paramDict['repo_full_name'] } else { '' }
            if (-not [string]::IsNullOrWhiteSpace($repoVal)) {
                $expectedSlug = "$expectedAccount/$expectedRepo"
                if (-not $repoVal.Equals($expectedRepo, [System.StringComparison]::OrdinalIgnoreCase) -and -not $repoVal.Equals($expectedSlug, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $errors.Add("GitHub invocation repository '$repoVal' does not match pinned target '$expectedSlug'.")
                }
            }

            if ($paramDict.Contains('host') -and -not [string]::IsNullOrWhiteSpace([string]$paramDict['host'])) {
                $actualHost = [string]$paramDict['host']
                if (-not $actualHost.Equals($expectedHost, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $errors.Add("GitHub invocation host '$actualHost' does not match pinned target host '$expectedHost'.")
                }
            }
        }
        'jira' {
            $expectedSite = [string]$Snapshot.target.site
            $expectedKey = [string]$Snapshot.target.projectKey
            $actualKey = if ($paramDict.Contains('projectKey')) { [string]$paramDict['projectKey'] } elseif ($paramDict.Contains('project')) { [string]$paramDict['project'] } else { '' }
            if ([string]::IsNullOrWhiteSpace($actualKey) -or -not $actualKey.Equals($expectedKey, [System.StringComparison]::Ordinal)) {
                $errors.Add("Jira invocation requires explicit projectKey '$expectedKey'; got '$actualKey'.")
            }
            if ($paramDict.Contains('site') -and -not [string]::IsNullOrWhiteSpace([string]$paramDict['site'])) {
                if (-not ([string]$paramDict['site']).Equals($expectedSite, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $errors.Add("Jira invocation site '$($paramDict['site'])' does not match pinned target site '$expectedSite'.")
                }
            }
        }
        'azure' {
            $expectedTenant = [string]$Snapshot.target.tenantId
            $expectedSub = [string]$Snapshot.target.subscriptionId
            $actualSub = if ($paramDict.Contains('subscriptionId')) { [string]$paramDict['subscriptionId'] } else { '' }
            if ([string]::IsNullOrWhiteSpace($actualSub) -or -not $actualSub.Equals($expectedSub, [System.StringComparison]::OrdinalIgnoreCase)) {
                $errors.Add("Azure invocation requires explicit subscriptionId '$expectedSub'; got '$actualSub'.")
            }
            if ($paramDict.Contains('tenantId') -and -not [string]::IsNullOrWhiteSpace([string]$paramDict['tenantId'])) {
                if (-not ([string]$paramDict['tenantId']).Equals($expectedTenant, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $errors.Add("Azure invocation tenantId '$($paramDict['tenantId'])' does not match pinned target tenantId '$expectedTenant'.")
                }
            }
        }
        'webhook' {
            $expectedHost = [string]$Snapshot.target.endpointHost
            $expectedChannel = [string]$Snapshot.target.channelId
            $actualHost = if ($paramDict.Contains('endpointHost')) { [string]$paramDict['endpointHost'] } else { '' }
            $actualChannel = if ($paramDict.Contains('channelId')) { [string]$paramDict['channelId'] } else { '' }
            if ([string]::IsNullOrWhiteSpace($actualHost) -or -not $actualHost.Equals($expectedHost, [System.StringComparison]::OrdinalIgnoreCase)) {
                $errors.Add("Webhook invocation endpointHost '$actualHost' does not match pinned target '$expectedHost'.")
            }
            if ([string]::IsNullOrWhiteSpace($actualChannel) -or -not $actualChannel.Equals($expectedChannel, [System.StringComparison]::Ordinal)) {
                $errors.Add("Webhook invocation channelId '$actualChannel' does not match pinned target '$expectedChannel'.")
            }
        }
        'custom-connector' {
            $expectedConn = [string]$Snapshot.target.connectorId
            $expectedNs = [string]$Snapshot.target.endpointNamespace
            $expectedTargetId = [string]$Snapshot.target.targetId
            if ($paramDict.Contains('connectorId') -and ([string]$paramDict['connectorId']) -ne $expectedConn) {
                $errors.Add("Custom connector invocation connectorId '$($paramDict['connectorId'])' does not match '$expectedConn'.")
            }
            if ($paramDict.Contains('endpointNamespace') -and ([string]$paramDict['endpointNamespace']) -ne $expectedNs) {
                $errors.Add("Custom connector invocation endpointNamespace '$($paramDict['endpointNamespace'])' does not match '$expectedNs'.")
            }
            if ($paramDict.Contains('targetId') -and ([string]$paramDict['targetId']) -ne $expectedTargetId) {
                $errors.Add("Custom connector invocation targetId '$($paramDict['targetId'])' does not match '$expectedTargetId'.")
            }
        }
        'generic-mcp' {
            $expectedServer = [string]$Snapshot.target.serverName
            $expectedNs = [string]$Snapshot.target.endpointNamespace
            $expectedScope = [string]$Snapshot.target.targetScope
            if ($paramDict.Contains('serverName') -and ([string]$paramDict['serverName']) -ne $expectedServer) {
                $errors.Add("Generic MCP invocation serverName '$($paramDict['serverName'])' does not match '$expectedServer'.")
            }
            if ($paramDict.Contains('endpointNamespace') -and ([string]$paramDict['endpointNamespace']) -ne $expectedNs) {
                $errors.Add("Generic MCP invocation endpointNamespace '$($paramDict['endpointNamespace'])' does not match '$expectedNs'.")
            }
            if ($paramDict.Contains('targetScope') -and ([string]$paramDict['targetScope']) -ne $expectedScope) {
                $errors.Add("Generic MCP invocation targetScope '$($paramDict['targetScope'])' does not match '$expectedScope'.")
            }
        }
        'reference-mock' {
            $expectedNs = [string]$Snapshot.target.namespace
            $expectedTargetId = [string]$Snapshot.target.targetId
            if ($paramDict.Contains('namespace') -and ([string]$paramDict['namespace']) -ne $expectedNs) {
                $errors.Add("Reference-mock invocation namespace '$($paramDict['namespace'])' does not match '$expectedNs'.")
            }
            if ($paramDict.Contains('targetId') -and ([string]$paramDict['targetId']) -ne $expectedTargetId) {
                $errors.Add("Reference-mock invocation targetId '$($paramDict['targetId'])' does not match '$expectedTargetId'.")
            }
        }
    }

    if ($errors.Count -gt 0) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-target-verification-failed'
            errors     = @($errors)
        }
    }

    return [pscustomobject][ordered]@{
        status             = 'ok'
        reasonCode         = 'ok'
        effectiveOperation = $effectiveOp
        errors             = @()
    }
}

function Resolve-SquadProviderAuthRefMetadata {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Snapshot,

        [switch]$RequirePresentInEnvironment
    )

    $snapCheck = Test-SquadConnectionDispatchSnapshot -Snapshot $Snapshot
    if (-not $snapCheck.valid) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = $snapCheck.reasonCode
            errors     = @($snapCheck.errors)
        }
    }

    $authRef = [string]$Snapshot.authRef
    $secCheck = Test-SquadConnectionSecretContent -InputObject $authRef -FieldPath 'authRef'
    if (-not $secCheck.isClean) {
        return [pscustomobject][ordered]@{
            status     = 'blocked'
            reasonCode = 'connection-binding-secret-rejected'
            errors     = @($secCheck.findings)
        }
    }

    if ($RequirePresentInEnvironment) {
        $environmentName = if ($authRef -match '^(?i)env:(?<name>.+)$') {
            $Matches.name
        }
        else {
            $authRef
        }
        $envVal = [Environment]::GetEnvironmentVariable($environmentName)
        if ([string]::IsNullOrWhiteSpace($envVal)) {
            return [pscustomobject][ordered]@{
                status        = 'blocked'
                reasonCode    = 'connection-binding-authref-unavailable'
                authRef       = $authRef
                authRefDigest = [string]$Snapshot.authRefDigest
                errors        = @("Symbolic authRef '$authRef' is not available in the host environment as '$environmentName'.")
            }
        }
    }

    return [pscustomobject][ordered]@{
        status        = 'ok'
        reasonCode    = 'ok'
        authRef       = $authRef
        authRefDigest = [string]$Snapshot.authRefDigest
        errors        = @()
    }
}

Export-ModuleMember -Function @(
    'Get-SquadConnectionLeaseRoot',
    'Get-SquadConnectionNamespaceKey',
    'Get-SquadConnectionCliCachePaths',
    'Enter-SquadConnectionNamespaceLease',
    'Test-SquadConnectionNamespaceLease',
    'Exit-SquadConnectionNamespaceLease',
    'Get-SquadConnectionLeaseDiagnostics',
    'Get-SquadProviderAdapterCapabilities',
    'Test-SquadProviderLegacyTargetProof',
    'Assert-SquadConnectionIsolationCapability',
    'Test-SquadProviderTargetContext',
    'New-SquadIsolatedLaunchSpec',
    'Get-SquadToolRequiredOperation',
    'Test-SquadProviderInvocation',
    'Resolve-SquadProviderAuthRefMetadata'
)
