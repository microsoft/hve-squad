#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# preToolUse (matcher: bash|powershell) — Impactful-Action Gate backstop.
# Source: squad-autopilot.instructions.md (Impactful-Action Gate), squad-watch-mode.instructions.md
# (the absolute unattended variant).
#
# Decision is 'ask', not 'deny': the gate is documented as stop -> human approval -> proceed, and
# only 'ask' can complete that third step. Interactive CLI prompts the human; cloud agent and other
# non-interactive surfaces convert 'ask' to 'deny' automatically.
$ErrorActionPreference = 'SilentlyContinue'

$input_raw = [Console]::In.ReadToEnd()
$impactfulPattern = 'git\s+push|terraform\s+apply|az\s+[a-zA-Z-]+\s+(create|delete)|az\s+boards\s+work-item\s+(create|update|delete)|az\s+devops\s+configure|jira\s+issue\s+(create|edit|delete)|az\s+keyvault\s+secret|gh\s+pr\s+merge|kubectl\s+(apply|delete)|npm\s+publish|helm\s+(install|upgrade|uninstall)|rm\s+-rf|Remove-Item.*-Recurse.*-Force|DROP\s+TABLE|DROP\s+DATABASE'

function Get-PropValue {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p) { return $p.Value }
    return $null
}

function Test-PropPresent {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $false }
    if ($Obj -is [System.Collections.IDictionary]) { return $Obj.Contains($Name) }
    return ($null -ne $Obj.PSObject.Properties[$Name])
}

function Get-CanonicalTargetFingerprint {
    param([string]$Provider, [string]$ServerId, $TargetObj)
    $effServer = if ([string]::IsNullOrWhiteSpace($ServerId)) { $Provider } else { $ServerId.Trim() }
    $pairs = New-Object 'System.Collections.Generic.List[string]'
    if ($null -ne $TargetObj) {
        $names = @()
        if ($TargetObj -is [System.Collections.IDictionary]) {
            $names = @($TargetObj.Keys | ForEach-Object { [string]$_ })
        } else {
            $names = @($TargetObj.PSObject.Properties | ForEach-Object { [string]$_.Name })
        }
        $names = @($names | Sort-Object)
        foreach ($k in $names) {
            $v = [string](Get-PropValue $TargetObj $k)
            $kEsc = $k.Replace('\', '\\').Replace('"', '\"')
            $vEsc = $v.Replace('\', '\\').Replace('"', '\"')
            [void]$pairs.Add(('"{0}":"{1}"' -f $kEsc, $vEsc))
        }
    }
    $pEsc = $Provider.ToLowerInvariant().Replace('\', '\\').Replace('"', '\"')
    $sEsc = $effServer.Replace('\', '\\').Replace('"', '\"')
    $canon = '{{"provider":"{0}","serverId":"{1}","target":{{{2}}}}}' -f $pEsc, $sEsc, ($pairs -join ',')
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($canon))
        return 'sha256:' + ([System.BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
    } finally {
        $sha.Dispose()
    }
}

function ConvertFrom-VerbatimWindowsPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if ($Path.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
        return '\\' + $Path.Substring(8)
    }
    if ($Path.StartsWith('\\?\', [System.StringComparison]::Ordinal)) {
        return $Path.Substring(4)
    }
    return $Path
}

function Get-TrustedSquadMemberContext {
    param($HookPayload, [string]$RepoRoot, [string]$Provider)

    $normalizedRepoRoot = ConvertFrom-VerbatimWindowsPath $RepoRoot
    $repoFull = [System.IO.Path]::GetFullPath($normalizedRepoRoot).TrimEnd('\', '/')
    if ([string]::IsNullOrWhiteSpace($repoFull)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = "Invalid repository root '$RepoRoot'." }
    }
    $squadBase = Join-Path $repoFull '.copilot-tracking/squad'
    $contexts = New-Object 'System.Collections.Generic.List[string]'
    $addContext = {
        param([string]$Name)
        if (-not [string]::IsNullOrWhiteSpace($Name) -and -not $contexts.Contains($Name)) {
            [void]$contexts.Add($Name)
        }
    }
    $addRootContext = {
        param([string]$RawRoot)
        if ([string]::IsNullOrWhiteSpace($RawRoot)) { return }
        $normalizedRawRoot = ConvertFrom-VerbatimWindowsPath $RawRoot
        $fullRoot = if ([System.IO.Path]::IsPathRooted($normalizedRawRoot)) {
            [System.IO.Path]::GetFullPath($normalizedRawRoot)
        }
        else {
            [System.IO.Path]::GetFullPath((Join-Path $repoFull $normalizedRawRoot))
        }
        if ([string]::IsNullOrWhiteSpace($squadBase)) { return }
        $rootPrefix = $squadBase.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar + 'members' + [System.IO.Path]::DirectorySeparatorChar
        if ($fullRoot.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $relativeMember = $fullRoot.Substring($rootPrefix.Length).TrimEnd('\', '/')
            if ($relativeMember -match '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
                & $addContext $relativeMember
            }
            else {
                return "Invalid squad member root '$fullRoot'."
            }
        }
    }

    $rootError = & $addRootContext ([string](Get-PropValue $HookPayload 'squadRoot'))
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }
    $rootError = & $addRootContext ([string](Get-PropValue $HookPayload 'squad_root'))
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }
    $rootError = & $addRootContext $env:HVE_SQUAD_SQUAD_ROOT
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }
    $rootError = & $addRootContext $RepoRoot
    if (-not [string]::IsNullOrWhiteSpace($rootError)) {
        return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = $rootError }
    }

    $memberHint = [string](Get-PropValue $HookPayload 'memberName')
    if ([string]::IsNullOrWhiteSpace($memberHint)) { $memberHint = [string](Get-PropValue $HookPayload 'member_name') }
    if ([string]::IsNullOrWhiteSpace($memberHint)) { $memberHint = [string]$env:HVE_SQUAD_MEMBER }
    if (-not [string]::IsNullOrWhiteSpace($memberHint)) {
        if ($memberHint -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            return [pscustomobject]@{ Ok = $false; MemberName = ''; Error = "Invalid squad member context '$memberHint'." }
        }
        & $addContext $memberHint
    }

    $sessionId = [string](Get-PropValue $HookPayload 'sessionId')
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = [string](Get-PropValue $HookPayload 'session_id') }
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = [string]$env:HVE_SQUAD_SESSION_ID }
    $leaseRoot = [string](Get-PropValue $HookPayload 'leaseRoot')
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = [string]$env:HVE_SQUAD_LEASE_ROOT }
    if ([string]::IsNullOrWhiteSpace($leaseRoot)) { $leaseRoot = Join-Path ([IO.Path]::GetTempPath()) 'hve-squad-conn-leases' }
    if (-not [string]::IsNullOrWhiteSpace($sessionId) -and (Test-Path -LiteralPath $leaseRoot -PathType Container)) {
        $nowUtc = [DateTimeOffset]::UtcNow
        foreach ($leaseFile in @(Get-ChildItem -LiteralPath $leaseRoot -Filter 'hve-squad-conn-*.lease.json' -File -ErrorAction SilentlyContinue)) {
            try {
                $lease = [IO.File]::ReadAllText($leaseFile.FullName) | ConvertFrom-Json
                if ($null -eq $lease -or [string](Get-PropValue $lease 'sessionId') -cne $sessionId) { continue }
                if (-not [string]::IsNullOrWhiteSpace($Provider) -and [string](Get-PropValue $lease 'provider') -cne $Provider) { continue }
                $expiresAt = [DateTimeOffset]::MinValue
                if (-not [DateTimeOffset]::TryParse([string](Get-PropValue $lease 'expiresAtUtc'), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$expiresAt) -or
                    $expiresAt -le $nowUtc) { continue }
                $leaseSnapshot = Get-PropValue $lease 'snapshot'
                $leaseMember = [string](Get-PropValue $leaseSnapshot 'memberName')
                if (-not [string]::IsNullOrWhiteSpace($leaseMember)) {
                    & $addContext $leaseMember
                }
                else {
                    $leaseSquadRoot = [string](Get-PropValue $leaseSnapshot 'squadRootRel') -replace '\\', '/'
                    if ($leaseSquadRoot -match '/members/(?<member>[a-z0-9]+(?:-[a-z0-9]+)*)/?$') {
                        & $addContext $Matches['member']
                    }
                }
            }
            catch {
                continue
            }
        }
    }

    if ($contexts.Count -gt 1) {
        return [pscustomobject]@{
            Ok = $false
            MemberName = ''
            Error = "Conflicting trusted squad member contexts: $($contexts -join ', ')."
        }
    }
    if ($contexts.Count -eq 0) {
        return [pscustomobject]@{ Ok = $true; MemberName = ''; Error = '' }
    }

    $memberName = $contexts[0]
    $federationPath = Join-Path $squadBase 'federation.md'
    if (Test-Path -LiteralPath $federationPath -PathType Leaf) {
        $registered = $false
        foreach ($line in @([IO.File]::ReadAllLines($federationPath))) {
            if ($line -match '^\|\s*(?<member>[a-z0-9]+(?:-[a-z0-9]+)*)\s*\|(?:[^|]*\|)*\s*in-repo\s*\|\s*(?<location>members/[a-z0-9]+(?:-[a-z0-9]+)*/?)\s*\|') {
                if ($Matches['member'] -ceq $memberName -and
                    ($Matches['location'] -replace '\\', '/').TrimEnd('/') -ceq "members/$memberName") {
                    $registered = $true
                    break
                }
            }
        }
        if (-not $registered) {
            return [pscustomobject]@{
                Ok = $false
                MemberName = ''
                Error = "Trusted squad member '$memberName' is not registered as an in-repository federation member."
            }
        }
    }
    return [pscustomobject]@{ Ok = $true; MemberName = $memberName; Error = '' }
}

$payload = $null
try { $payload = $input_raw | ConvertFrom-Json } catch { $payload = $null }

$cwd = ConvertFrom-VerbatimWindowsPath ([string](Get-PropValue $payload 'cwd'))
if ([string]::IsNullOrWhiteSpace($cwd)) { $cwd = ConvertFrom-VerbatimWindowsPath (Get-Location).Path }

$toolArgs = Get-PropValue $payload 'toolArgs'
if ($null -eq $toolArgs) { $toolArgs = Get-PropValue $payload 'tool_input' }
if ($null -eq $toolArgs) { $toolArgs = Get-PropValue $payload 'args' }
if ($toolArgs -is [string] -and -not [string]::IsNullOrWhiteSpace($toolArgs)) {
    try { $toolArgs = $toolArgs | ConvertFrom-Json } catch { $toolArgs = $null }
}

$cmdText = [string](Get-PropValue $toolArgs 'command')
if ([string]::IsNullOrWhiteSpace($cmdText)) { $cmdText = $input_raw }

$snapshot = Get-PropValue $toolArgs 'connectionSnapshot'
if ($null -eq $snapshot) { $snapshot = Get-PropValue $payload 'connectionSnapshot' }

$isImpactful = [bool]($cmdText -match $impactfulPattern -or $input_raw -match $impactfulPattern)

$provider = ''
$operation = ''
$purpose = 'work'
$cmdOwner = ''
$cmdRepo = ''
$cmdOrg = ''
$cmdProject = ''
$cmdSiteUrl = ''
$cmdEndpointHost = ''

if ($cmdText -match '(?i)\bgit\s+push\b') {
    $provider = 'github'
    $operation = 'write'
    $purpose = 'work'
    if ($cmdText -match '(?i)github\.com[:/](?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)(?:\.git)?(?:[\s"'']|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
} elseif ($cmdText -match '(?i)\bgh\s+pr\s+(?<subcmd>create|edit|comment|review|merge)\b') {
    $sub = $Matches['subcmd'].ToLowerInvariant()
    $provider = 'github'
    if ($sub -eq 'review' -and $cmdText -match '(?i)--approve\b') {
        $operation = 'approve'
        $purpose = 'approval'
    } elseif ($sub -eq 'merge') {
        $operation = if ($cmdText -match '(?i)\bpurpose\s*=\s*approval\b') { 'approve' } else { 'write' }
        $purpose = if ($cmdText -match '(?i)\bpurpose\s*=\s*approval\b') { 'approval' } else { 'work' }
    } else {
        $operation = 'write'
        $purpose = 'work'
    }
    if ($cmdText -match '(?i)(?:--repo|-R)\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
} elseif ($cmdText -match '(?i)\bgh\s+issue\s+(?<subcmd>create|edit|comment|close)\b') {
    $provider = 'github'
    if ($cmdText -match '(?i)(\bpurpose\s*=\s*approval\b|/approve\b|squad-approval-relay)') {
        $operation = 'approve'
        $purpose = 'approval'
    } elseif ($cmdText -match '(?i)(\bpurpose\s*=\s*notify\b|Squad Watch Stop verdict)') {
        $operation = 'notify'
        $purpose = 'notify'
    } else {
        $operation = 'write'
        $purpose = 'work'
    }
    if ($cmdText -match '(?i)(?:--repo|-R)\s+["'']?(?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdOwner = [string]$Matches['owner']
        $cmdRepo = [string]$Matches['repo']
    }
} elseif ($cmdText -match '(?i)\baz\s+(boards|repos|devops)\b') {
    $provider = 'azure-devops'
    $operation = 'write'
    $purpose = 'work'
    if ($cmdText -match '(?i)--org(?:anization)?\s+["'']?(?:https?://dev\.azure\.com/)?(?<org>[A-Za-z0-9._-]+?)/?["'']?(?:\s|$)') {
        $cmdOrg = [string]$Matches['org']
    }
    if ($cmdText -match '(?i)(?:--project|-p)\s+["'']?(?<proj>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdProject = [string]$Matches['proj']
    }
} elseif ($cmdText -match '(?i)\bjira\s+issue\s+(create|edit|delete|comment)\b') {
    $provider = 'jira'
    $operation = 'write'
    $purpose = 'work'
    if ($cmdText -match '(?i)(?:--project|-p)\s+["'']?(?<proj>[A-Za-z0-9._-]+?)["'']?(?:\s|$)') {
        $cmdProject = [string]$Matches['proj']
    }
    if ($cmdText -match '(?i)(?:--server|--site|-s)\s+["'']?(?<site>https?://[^\s"'']+)["'']?') {
        $cmdSiteUrl = [string]$Matches['site']
    }
} elseif ($cmdText -match '(?i)\b(Invoke-RestMethod|Invoke-WebRequest|curl)\b' -and $cmdText -match '(?i)https?://(?<host>[A-Za-z0-9.-]+)' -and $cmdText -match '(?i)(webhook|hooks\.|notify|\bpurpose\s*=\s*notify\b)') {
    $provider = 'webhook'
    $operation = 'notify'
    $purpose = 'notify'
    $cmdEndpointHost = [string]$Matches['host']
}

if ($cmdText -match '(?i)\bpurpose\s*=\s*(?<p>work|approval|notify)\b') {
    $purpose = $Matches['p'].ToLowerInvariant()
    if ($purpose -eq 'notify') { $operation = 'notify' }
    elseif ($purpose -eq 'approval') { $operation = 'approve' }
}

if ($provider -eq 'github' -and ([string]::IsNullOrWhiteSpace($cmdOwner) -or [string]::IsNullOrWhiteSpace($cmdRepo))) {
    $gitConfig = Join-Path $cwd '.git/config'
    if (Test-Path -LiteralPath $gitConfig -PathType Leaf) {
        $gitRemoteText = [IO.File]::ReadAllText($gitConfig)
        $remoteMatch = [regex]::Match($gitRemoteText,
            '(?ms)^\[remote\s+"origin"\][^\[]*?url\s*=\s*(?:https?://|git@)github\.com[:/](?<owner>[A-Za-z0-9._-]+)/(?<repo>[A-Za-z0-9._-]+?)(?:\.git)?\s*(?:\r?\n|$)')
        if ($remoteMatch.Success) {
            $cmdOwner = $remoteMatch.Groups['owner'].Value
            $cmdRepo = $remoteMatch.Groups['repo'].Value
        }
    }
    if (([string]::IsNullOrWhiteSpace($cmdOwner) -or [string]::IsNullOrWhiteSpace($cmdRepo)) -and
        -not [string]::IsNullOrWhiteSpace($env:GH_REPO) -and $env:GH_REPO -match '^(?<owner>[^/]+)/(?<repo>.+)$') {
        $cmdOwner = $Matches['owner']
        $cmdRepo = $Matches['repo']
    }
}

$requestedBindingId = [string](Get-PropValue $toolArgs 'connectionBindingId')
if ([string]::IsNullOrWhiteSpace($requestedBindingId)) { $requestedBindingId = [string](Get-PropValue $toolArgs 'bindingId') }
if ([string]::IsNullOrWhiteSpace($requestedBindingId)) { $requestedBindingId = [string](Get-PropValue $payload 'connectionBindingId') }
if ([string]::IsNullOrWhiteSpace($requestedBindingId) -and $null -ne $snapshot) {
    $requestedBindingId = [string](Get-PropValue $snapshot 'bindingId')
}

$memberContext = Get-TrustedSquadMemberContext -HookPayload $payload -RepoRoot $cwd -Provider $provider
if (-not $memberContext.Ok) {
    Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-member-context-invalid): $($memberContext.Error)" } | ConvertTo-Json -Compress)
    exit 0
}

$boundTargetSummary = ''
if (-not [string]::IsNullOrWhiteSpace($provider) -or -not [string]::IsNullOrWhiteSpace($requestedBindingId) -or $null -ne $snapshot) {
    $candidateEntries = New-Object 'System.Collections.Generic.List[object]'
    if (-not [string]::IsNullOrWhiteSpace($memberContext.MemberName)) {
        [void]$candidateEntries.Add(@{
            Path = (Join-Path $cwd ".copilot-tracking/squad/members/$($memberContext.MemberName)/connections.json")
            Scope = 'member'
        })
    }
    if (-not [string]::IsNullOrWhiteSpace($cwd)) {
        [void]$candidateEntries.Add(@{ Path = (Join-Path $cwd '.copilot-tracking/squad/connections.json'); Scope = 'squad' })
        [void]$candidateEntries.Add(@{ Path = (Join-Path $cwd '.copilot-tracking/squad/workspace-connections.json'); Scope = 'workspace' })
    }

    $resolvedBinding = $null
    foreach ($entry in $candidateEntries) {
        $cPath = [string]$entry.Path
        if (-not (Test-Path -LiteralPath $cPath -PathType Leaf)) { continue }
        $rawConn = Get-Content -LiteralPath $cPath -Raw -Encoding UTF8
        if ($rawConn -match '(?i)(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,}|Basic\s+[A-Za-z0-9+/=]{16,})') {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-secret-detected): active connections file '$cPath' contains an inline secret." } | ConvertTo-Json -Compress)
            exit 0
        }
        $connDoc = $null
        try { $connDoc = $rawConn | ConvertFrom-Json } catch { $connDoc = $null }
        if ($null -eq $connDoc -or [string](Get-PropValue $connDoc 'schemaVersion') -ne '1.0' -or
            -not (Test-PropPresent -Obj $connDoc -Name 'bindings')) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): active connections file '$cPath' failed schema validation." } | ConvertTo-Json -Compress)
            exit 0
        }
        $allBindings = @(Get-PropValue $connDoc 'bindings')
        foreach ($bItem in $allBindings) {
            $bIdCheck = [string](Get-PropValue $bItem 'bindingId')
            $bAuthRef = [string](Get-PropValue $bItem 'authRef')
            if ([string]::IsNullOrWhiteSpace($bIdCheck) -or (-not [string]::IsNullOrWhiteSpace($bAuthRef) -and $bAuthRef -notmatch '^(env|secret|keyvault|var|mcp-auth|workload-identity):[A-Za-z0-9._/-]+$')) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-schema-invalid): active connections file '$cPath' contains an invalid binding or authRef." } | ConvertTo-Json -Compress)
                exit 0
            }
        }

        $matchesList = @($allBindings)
        if (-not [string]::IsNullOrWhiteSpace($requestedBindingId)) {
            $matchesList = @($matchesList | Where-Object { [string](Get-PropValue $_ 'bindingId') -eq $requestedBindingId })
        } elseif (-not [string]::IsNullOrWhiteSpace($provider)) {
            $matchesList = @($matchesList | Where-Object { [string](Get-PropValue $_ 'provider') -eq $provider })
            if ($matchesList.Count -gt 0 -and $provider -in @('github', 'webhook')) {
                $pFiltered = @($matchesList | Where-Object {
                    $tObj = Get-PropValue $_ 'target'
                    $tPurp = [string](Get-PropValue $tObj 'purpose')
                    $tPurp -eq $purpose -or ($provider -eq 'github' -and $purpose -eq 'notify' -and $tPurp -eq 'work')
                })
                if ($pFiltered.Count -gt 0) { $matchesList = $pFiltered }
            }
            if ($matchesList.Count -gt 1) {
                $defBindings = Get-PropValue $connDoc 'defaultBindings'
                $defProviders = Get-PropValue $defBindings 'providers'
                $defId = [string](Get-PropValue $defProviders $provider)
                if (-not [string]::IsNullOrWhiteSpace($defId)) {
                    $dFiltered = @($matchesList | Where-Object { [string](Get-PropValue $_ 'bindingId') -eq $defId })
                    if ($dFiltered.Count -eq 1) { $matchesList = $dFiltered }
                }
            }
        }

        if ($matchesList.Count -gt 1) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-ambiguous): multiple bindings matched provider '$provider' in '$cPath'." } | ConvertTo-Json -Compress)
            exit 0
        }
        if ($matchesList.Count -eq 1) {
            $resolvedBinding = $matchesList[0]
            break
        }
    }

    if ($null -eq $resolvedBinding -and (-not [string]::IsNullOrWhiteSpace($requestedBindingId) -or $null -ne $snapshot)) {
        Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-not-found): binding '$requestedBindingId' does not exist in active connections.json." } | ConvertTo-Json -Compress)
        exit 0
    }

    $activeObj = $resolvedBinding
    if ($null -ne $activeObj) {
        $bId = [string](Get-PropValue $activeObj 'bindingId')
        $bProvider = [string](Get-PropValue $activeObj 'provider')
        $bServerId = [string](Get-PropValue $activeObj 'serverId')
        $bStatus = [string](Get-PropValue $activeObj 'status')
        if ([string]::IsNullOrWhiteSpace($bStatus)) { $bStatus = 'active' }
        if ($bStatus -in @('pending-connection-binding-298', 'target-specific-pending-298')) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (pending-connection-binding-298): binding '$bId' has non-active status '$bStatus'." } | ConvertTo-Json -Compress)
            exit 0
        }
        if ($bStatus -ne 'active') {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-disabled): binding '$bId' has status '$bStatus'." } | ConvertTo-Json -Compress)
            exit 0
        }

        $bTarget = Get-PropValue $activeObj 'target'
        $boundAuthRef = [string](Get-PropValue $activeObj 'authRef')
        $effectiveAuthRef = [string](Get-PropValue $toolArgs 'authRef')
        if ([string]::IsNullOrWhiteSpace($effectiveAuthRef) -and $provider -eq 'github') {
            $effectiveAuthRef = 'env:GH_TOKEN'
        }
        if ([string]::IsNullOrWhiteSpace($effectiveAuthRef) -or $effectiveAuthRef -cne $boundAuthRef) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-auth-reference-drift): command credential reference '$effectiveAuthRef' does not match binding '$bId' authRef '$boundAuthRef'." } | ConvertTo-Json -Compress)
            exit 0
        }
        if (-not [string]::IsNullOrWhiteSpace($provider) -and -not [string]::IsNullOrWhiteSpace($bProvider) -and $bProvider -ne $provider) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): binding '$bId' provider '$bProvider' does not match command provider '$provider'." } | ConvertTo-Json -Compress)
            exit 0
        }

        if ($provider -eq 'github' -or $bProvider -eq 'github') {
            $tOwner = [string](Get-PropValue $bTarget 'account')
            if ([string]::IsNullOrWhiteSpace($tOwner)) { $tOwner = [string](Get-PropValue $bTarget 'owner') }
            $tRepo = [string](Get-PropValue $bTarget 'repository')
            $tPurpose = [string](Get-PropValue $bTarget 'purpose')
            if ([string]::IsNullOrWhiteSpace($tPurpose)) { $tPurpose = 'work' }
            if ([string]::IsNullOrWhiteSpace($cmdOwner) -or [string]::IsNullOrWhiteSpace($cmdRepo) -or
                -not [string]::Equals($tOwner, $cmdOwner, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tRepo, $cmdRepo, [System.StringComparison]::OrdinalIgnoreCase) -or
                (-not [string]::IsNullOrWhiteSpace($purpose) -and
                    -not [string]::Equals($tPurpose, $purpose, [System.StringComparison]::OrdinalIgnoreCase) -and
                    -not ($provider -eq 'github' -and $purpose -eq 'notify' -and $tPurpose -eq 'work'))) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): command target '$cmdOwner/$cmdRepo' ($purpose) does not match binding '$bId' target '$tOwner/$tRepo' ($tPurpose)." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'azure-devops' -or $bProvider -eq 'azure-devops') {
            $tOrg = [string](Get-PropValue $bTarget 'organization')
            $tProj = [string](Get-PropValue $bTarget 'project')
            if ([string]::IsNullOrWhiteSpace($cmdOrg) -or [string]::IsNullOrWhiteSpace($cmdProject) -or
                -not [string]::Equals($tOrg, $cmdOrg, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tProj, $cmdProject, [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): command target '$cmdOrg/$cmdProject' does not match binding '$bId' target '$tOrg/$tProj'." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'jira' -or $bProvider -eq 'jira') {
            $tProjKey = [string](Get-PropValue $bTarget 'projectKey')
            $tSite = [string](Get-PropValue $bTarget 'siteUrl')
            if ([string]::IsNullOrWhiteSpace($cmdProject) -or [string]::IsNullOrWhiteSpace($cmdSiteUrl) -or
                -not [string]::Equals($tProjKey, $cmdProject, [System.StringComparison]::OrdinalIgnoreCase) -or
                -not [string]::Equals($tSite.TrimEnd('/'), $cmdSiteUrl.TrimEnd('/'), [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): command target '$cmdProject' does not match binding '$bId' target '$tProjKey'." } | ConvertTo-Json -Compress)
                exit 0
            }
        } elseif ($provider -eq 'webhook' -or $bProvider -eq 'webhook') {
            $tHost = [string](Get-PropValue $bTarget 'endpointHost')
            $tPurpose = [string](Get-PropValue $bTarget 'purpose')
            if ([string]::IsNullOrWhiteSpace($tPurpose)) { $tPurpose = 'notify' }
            if ([string]::IsNullOrWhiteSpace($cmdEndpointHost) -or
                -not [string]::Equals($tHost, $cmdEndpointHost, [System.StringComparison]::OrdinalIgnoreCase) -or
                (-not [string]::IsNullOrWhiteSpace($purpose) -and -not [string]::Equals($tPurpose, $purpose, [System.StringComparison]::OrdinalIgnoreCase))) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-target-verification-failed): webhook host '$cmdEndpointHost' ($purpose) does not match binding '$bId' host '$tHost' ($tPurpose)." } | ConvertTo-Json -Compress)
                exit 0
            }
        }

        $allowedOps = @(Get-PropValue $activeObj 'allowedOperations') | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        if (-not [string]::IsNullOrWhiteSpace($operation) -and $allowedOps.Count -gt 0 -and ($allowedOps -notcontains $operation)) {
            Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-binding-unauthorized-operation): binding '$bId' does not allow operation '$operation' (allowed: $($allowedOps -join ', '))." } | ConvertTo-Json -Compress)
            exit 0
        }

        $computedFp = Get-CanonicalTargetFingerprint -Provider $bProvider -ServerId $bServerId -TargetObj $bTarget
        $authDigestText = "authRef:$($bProvider.ToLowerInvariant()):$([string](Get-PropValue $activeObj 'authRef'))"
        $authDigest = [Security.Cryptography.SHA256]::Create()
        try {
            $computedAuthDigest = 'sha256:' + ([System.BitConverter]::ToString(
                    $authDigest.ComputeHash([Text.Encoding]::UTF8.GetBytes($authDigestText))
                ).Replace('-', '').ToLowerInvariant())
        }
        finally {
            $authDigest.Dispose()
        }
        if ($null -ne $snapshot) {
            $snapBid = [string](Get-PropValue $snapshot 'bindingId')
            if ([string]::IsNullOrWhiteSpace($snapBid)) {
                $snapBid = [string](Get-PropValue $snapshot 'connectionBindingId')
            }
            $snapFp = [string](Get-PropValue $snapshot 'targetFingerprint')
            $snapAuthDigest = [string](Get-PropValue $snapshot 'authRefDigest')
            $liveAuthDigest = $computedAuthDigest
            if ((-not [string]::IsNullOrWhiteSpace($snapBid) -and $snapBid -ne $bId) -or
                (-not [string]::IsNullOrWhiteSpace($snapFp) -and $snapFp -ne $computedFp) -or
                (-not [string]::IsNullOrWhiteSpace($snapAuthDigest) -and $snapAuthDigest -ne $liveAuthDigest)) {
                Write-Output (@{ permissionDecision = 'deny'; permissionDecisionReason = "Impactful-Action Gate (connection-identity-drift): snapshot binding/fingerprint drifted from active binding '$bId'." } | ConvertTo-Json -Compress)
                exit 0
            }
        }
        $memberSummary = if (-not [string]::IsNullOrWhiteSpace($memberContext.MemberName)) { " member=$($memberContext.MemberName)" } else { '' }
        $boundTargetSummary = " [$($memberSummary.Trim()) bindingId=$bId targetFingerprint=$computedFp authRefDigest=$computedAuthDigest]".Replace('[  ', '[ ')
    }
}

if (-not [string]::IsNullOrWhiteSpace($provider) -and
    $operation -in @('write', 'approve', 'notify') -and
    [string]::IsNullOrWhiteSpace($boundTargetSummary)) {
    Write-Output (@{
        permissionDecision = 'deny'
        permissionDecisionReason = "Impactful-Action Gate (connection-binding-not-found): operation '$operation' for provider '$provider' cannot be pinned to an exact active target."
    } | ConvertTo-Json -Compress)
    exit 0
}

if ($isImpactful) {
    $reason = 'Impactful-Action Gate (squad-autopilot.instructions.md): this command matches a deploy, force-push/push, PR merge, schema migration, secret rotation, or destructive infrastructure/data operation. Confirm it is the action you intend, then approve to let it run. On a non-interactive surface this prompt is converted to a denial, which is the Watch Mode absolute variant — there, re-run the command yourself outside the session.' + $boundTargetSummary
    $out = @{ permissionDecision = 'ask'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress
    Write-Output $out
} else {
    Write-Output '{"permissionDecision":"allow"}'
}
