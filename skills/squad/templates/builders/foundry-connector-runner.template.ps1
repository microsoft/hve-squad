#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
#Requires -Version 7.4

<#
.SYNOPSIS
    Runs the Connector Contract 1.1 file-drop bridge for exported Foundry worker {{CONNECTOR_ID}}.
.DESCRIPTION
    Polls request envelopes at .connector-drops/{{CONNECTOR_ID}}/. When -FoundryEndpoint
    (or FOUNDRY_PROJECT_ENDPOINT + FOUNDRY_AGENT_ID) is provided, invokes the Microsoft
    Foundry Agent endpoint using an Entra caller token scoped strictly to https://ai.azure.com
    so Azure resource operations inside Foundry execute under the worker's own Microsoft
    Entra Agent Identity rather than the local user's Azure ARM credentials. Without a
    Foundry endpoint, runs a credential-free transport verification receipt.
#>

[CmdletBinding()]
param(
    [string]$WorkspaceRoot = '.',
    [string]$ManifestPath = '{{MANIFEST_PATH}}',
    [string]$FoundryEndpoint = $env:FOUNDRY_PROJECT_ENDPOINT,
    [string]$FoundryAgentId = $env:FOUNDRY_AGENT_ID,
    [string]$FoundryApiVersion = '2025-05-01',
    [ValidateRange(1, 3600)]
    [int]$PollSeconds = 3,
    [switch]$Once
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-RequiredValue {
    param(
        [Parameter(Mandatory)]$Object,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) {
        throw "Missing required request field '$Name'."
    }
    $property.Value
}

function Get-RequestDeadlineError {
    param([Parameter(Mandatory)][string]$RequestJson)

    $document = [System.Text.Json.JsonDocument]::Parse($RequestJson)
    try {
        $value = [System.Text.Json.JsonElement]::new()
        $deadline = [DateTimeOffset]::MinValue
        if (-not $document.RootElement.TryGetProperty('deadline', [ref]$value) -or
            $value.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
            $value.GetString() -cnotmatch '(?:Z|[+-][0-9]{2}:[0-9]{2})\z' -or
            -not $value.TryGetDateTimeOffset([ref]$deadline)) {
            return 'Request deadline must be an ISO 8601 timestamp with an explicit UTC offset.'
        }
        if ([DateTimeOffset]::UtcNow -ge $deadline) {
            return "Request deadline '$($deadline.UtcDateTime.ToString('o'))' has expired."
        }
    }
    finally { $document.Dispose() }
}

function Assert-SafeIdentifier {
    param(
        [Parameter(Mandatory)][string]$Value,
        [Parameter(Mandatory)][string]$Name
    )

    if ($Value -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$') {
        throw "Request field '$Name' is not a safe identifier."
    }
}

function Resolve-SafeChildPath {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath) -or
        [IO.Path]::IsPathRooted($RelativePath) -or
        $RelativePath -match '^[A-Za-z]:' -or
        $RelativePath -match ':') {
        throw "Expected a repository-relative path, received '$RelativePath'."
    }

    $segments = @($RelativePath.Replace('\', '/').Split('/', [StringSplitOptions]::RemoveEmptyEntries))
    if ($segments.Count -eq 0 -or @($segments | Where-Object { $_ -in '.', '..' }).Count -gt 0) {
        throw "Path '$RelativePath' contains an unsafe segment."
    }

    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $candidate = [IO.Path]::GetFullPath((Join-Path $rootFull ($segments -join [IO.Path]::DirectorySeparatorChar)))
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $candidate.StartsWith("$rootFull$([IO.Path]::DirectorySeparatorChar)", $comparison)) {
        throw "Path '$RelativePath' escapes the workspace."
    }

    $cursor = $rootFull
    foreach ($segment in $segments) {
        $cursor = Join-Path $cursor $segment
        if (-not (Test-Path -LiteralPath $cursor)) { continue }
        $item = Get-Item -LiteralPath $cursor -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Path '$RelativePath' crosses a symbolic link or reparse point."
        }
    }
    $candidate
}

function Write-AtomicNewFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content
    )

    if (Test-Path -LiteralPath $Path) {
        throw "Refusing to overwrite '$Path'."
    }
    $parent = Split-Path -Parent $Path
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    $temporary = Join-Path $parent ".$([IO.Path]::GetFileName($Path)).$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temporary, $Content, [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($temporary, $Path)
    }
    finally {
        if (Test-Path -LiteralPath $temporary) {
            Remove-Item -LiteralPath $temporary -Force
        }
    }
}

function Invoke-FoundryJsonRequest {
    param(
        [Parameter(Mandatory)][System.Net.Http.HttpClient]$Client,
        [Parameter(Mandatory)][ValidateSet('GET', 'POST')][string]$Method,
        [Parameter(Mandatory)][string]$Uri,
        [string]$JsonBody = ''
    )

    $httpMethod = if ($Method -eq 'POST') {
        [System.Net.Http.HttpMethod]::Post
    }
    else {
        [System.Net.Http.HttpMethod]::Get
    }
    $message = [System.Net.Http.HttpRequestMessage]::new($httpMethod, $Uri)
    try {
        if ($Method -eq 'POST') {
            $message.Content = [System.Net.Http.StringContent]::new($JsonBody, [Text.Encoding]::UTF8, 'application/json')
        }
        $response = $Client.SendAsync($message).GetAwaiter().GetResult()
        try {
            $payload = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if (-not $response.IsSuccessStatusCode) {
                throw "Foundry HTTP $([int]$response.StatusCode) from '$Uri'."
            }
            return ($payload | ConvertFrom-Json -Depth 32)
        }
        finally {
            $response.Dispose()
        }
    }
    finally {
        $message.Dispose()
    }
}

function Invoke-FoundryAgentCall {
    param(
        [Parameter(Mandatory)][string]$Endpoint,
        [Parameter(Mandatory)][string]$AgentId,
        [Parameter(Mandatory)][string]$ApiVersion,
        [Parameter(Mandatory)][string]$TaskPrompt
    )

    $endpointTrimmed = $Endpoint.TrimEnd('/')
    if ($endpointTrimmed -notmatch '^https://') {
        throw 'FoundryEndpoint must use HTTPS.'
    }
    # Acquire an Entra caller token strictly for the Foundry control/data plane (https://ai.azure.com).
    # Never forward an Azure Resource Manager token; Foundry executes downstream Azure tools under the
    # worker agent's own Microsoft Entra Agent Identity.
    $callerJwt = (& az account get-access-token --resource 'https://ai.azure.com' --query accessToken -o tsv 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($callerJwt)) {
        throw 'Could not acquire an Entra caller token for https://ai.azure.com via az CLI.'
    }

    $client = [System.Net.Http.HttpClient]::new()
    try {
        $scheme = 'Bearer'
        $client.DefaultRequestHeaders.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new($scheme, $callerJwt)
        $runBody = [ordered]@{
            assistant_id = $AgentId
            thread       = [ordered]@{
                messages = @(
                    [ordered]@{
                        role    = 'user'
                        content = $TaskPrompt
                    }
                )
            }
        } | ConvertTo-Json -Depth 10

        $run = Invoke-FoundryJsonRequest -Client $client -Method 'POST' `
            -Uri "$endpointTrimmed/threads/runs?api-version=$ApiVersion" `
            -JsonBody $runBody

        $threadId = [string]$run.thread_id
        $runId = [string]$run.id
        while ($run.status -in @('queued', 'in_progress')) {
            Start-Sleep -Seconds 2
            $run = Invoke-FoundryJsonRequest -Client $client -Method 'GET' `
                -Uri "$endpointTrimmed/threads/$threadId/runs/$runId`?api-version=$ApiVersion"
        }
        if ($run.status -ne 'completed') {
            throw "Foundry run '$runId' finished with non-completed status '$($run.status)'."
        }

        $messages = Invoke-FoundryJsonRequest -Client $client -Method 'GET' `
            -Uri "$endpointTrimmed/threads/$threadId/messages?api-version=$ApiVersion"
        $assistantMsg = @($messages.data | Where-Object role -eq 'assistant' | Select-Object -First 1)
        if ($assistantMsg.Count -eq 0) {
            throw "Foundry run '$runId' returned no assistant message."
        }
        $parts = @(
            foreach ($block in @($assistantMsg[0].content)) {
                if ($null -ne $block.text -and $null -ne $block.text.value) {
                    [string]$block.text.value
                }
            }
        )
        return ($parts -join "`n`n").Trim()
    }
    finally {
        $client.Dispose()
    }
}

function Invoke-ExampleEndpoint {
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)]$Manifest,
        [Parameter(Mandatory)][string]$Workspace,
        [string]$Endpoint = '',
        [string]$AgentId = '',
        [string]$ApiVersion = '2025-05-01'
    )

    $taskId = [string](Get-RequiredValue -Object $Request -Name 'taskId')
    $role = [string](Get-RequiredValue -Object $Request -Name 'role')
    $taskText = [string](Get-RequiredValue -Object $Request -Name 'task')
    Assert-SafeIdentifier -Value $taskId -Name 'taskId'
    Assert-SafeIdentifier -Value $role -Name 'role'

    $rootRelative = [string](Get-RequiredValue -Object $Request -Name 'deliverableRoot')
    $rootPath = Resolve-SafeChildPath -Root $Workspace -RelativePath $rootRelative
    $artifactName = "foundry-$($Manifest.connectorId)-$taskId.md"
    $artifactPath = Join-Path $rootPath $artifactName
    if (Test-Path -LiteralPath $artifactPath) {
        throw "Refusing to overwrite task artifact '$artifactPath'."
    }

    $liveMode = (-not [string]::IsNullOrWhiteSpace($Endpoint)) -and (-not [string]::IsNullOrWhiteSpace($AgentId))
    $content = if ($liveMode) {
        Invoke-FoundryAgentCall `
            -Endpoint $Endpoint `
            -AgentId $AgentId `
            -ApiVersion $ApiVersion `
            -TaskPrompt $taskText
    }
    else {
        $requestReference = ".connector-drops/$($Manifest.connectorId)/$taskId.request.json"
        @"
# Foundry worker transport example (`$($Manifest.connectorId)`)

This removable bridge processed a bounded Connector Contract 1.1 request in dry-run transport mode.

* Connector: ``$($Manifest.connectorId)``
* Role: ``$role``
* Source Squad charter: ``{{SOURCE_AGENT_NAME}}``
* Task: ``$taskId``
* Request envelope: ``$requestReference``

This receipt demonstrates transport compatibility only. Set ``FOUNDRY_PROJECT_ENDPOINT`` and
``FOUNDRY_AGENT_ID`` (or pass ``-FoundryEndpoint`` and ``-FoundryAgentId``) after provisioning
``docs/foundry/{{CONNECTOR_ID}}/foundry-agent.yaml`` and ``docs/foundry/{{CONNECTOR_ID}}/entra-rbac.bicep``
so Microsoft Foundry executes this worker under its own Microsoft Entra Agent Identity.
"@
    }

    Write-AtomicNewFile -Path $artifactPath -Content "$content`n"
    @([pscustomobject]@{
            OutputId = 'agent-result'
            FullPath = $artifactPath
            LiveMode = $liveMode
            Artifact = [ordered]@{ path = $artifactName; type = 'md' }
        })
}

function Invoke-PendingRequest {
    param(
        [Parameter(Mandatory)][IO.FileInfo]$RequestFile,
        [Parameter(Mandatory)]$Manifest,
        [Parameter(Mandatory)][string]$Workspace,
        [Parameter(Mandatory)][string]$DropDirectory,
        [string]$Endpoint = '',
        [string]$AgentId = '',
        [string]$ApiVersion = '2025-05-01'
    )

    $requestJson = Get-Content -LiteralPath $RequestFile.FullName -Raw
    $request = ConvertFrom-Json -InputObject $requestJson -Depth 32
    $taskId = [string](Get-RequiredValue -Object $request -Name 'taskId')
    $connectorId = [string](Get-RequiredValue -Object $request -Name 'connectorId')
    $bindingId = [string](Get-RequiredValue -Object $request -Name 'bindingId')
    $role = [string](Get-RequiredValue -Object $request -Name 'role')
    Assert-SafeIdentifier -Value $taskId -Name 'taskId'
    Assert-SafeIdentifier -Value $bindingId -Name 'bindingId'

    if ($connectorId -cne $Manifest.connectorId) {
        throw "Request connectorId '$connectorId' does not match '$($Manifest.connectorId)'."
    }
    if ($RequestFile.Name -cne "$taskId.request.json") {
        throw "Request filename does not match taskId '$taskId'."
    }

    $resultPath = Join-Path $DropDirectory "$taskId.result.json"
    if (Test-Path -LiteralPath $resultPath) { return }

    $result = [ordered]@{
        taskId      = $taskId
        connectorId = $connectorId
        bindingId   = $bindingId
        role        = $role
        status      = 'failed'
        artifacts   = @()
    }
    $deadlineError = Get-RequestDeadlineError -RequestJson $requestJson
    if ($deadlineError) {
        $result.narrative = $deadlineError
    }
    else {
        try {
            $planned = @(Invoke-ExampleEndpoint `
                    -Request $request `
                    -Manifest $Manifest `
                    -Workspace $Workspace `
                    -Endpoint $Endpoint `
                    -AgentId $AgentId `
                    -ApiVersion $ApiVersion)
            $result.artifacts = @($planned[0].Artifact)
            $result.status = 'completed'
            $result.narrative = if ($planned[0].LiveMode) {
                "Foundry worker '$connectorId' completed task '$taskId' under its configured Microsoft Entra Agent Identity."
            }
            else {
                'The removable Foundry connector bridge completed a dry-run transport demonstration; set FOUNDRY_PROJECT_ENDPOINT and FOUNDRY_AGENT_ID for live Foundry execution.'
            }
        }
        catch {
            $result.narrative = "Foundry endpoint invocation failed: $($_.Exception.Message)"
        }
    }
    $result.createdAt = [DateTimeOffset]::UtcNow.ToString('o')

    Write-AtomicNewFile -Path $resultPath -Content (($result | ConvertTo-Json -Depth 16) + "`n")
    Write-Host "Published $resultPath" -ForegroundColor Green
}

$workspace = (Resolve-Path -LiteralPath $WorkspaceRoot).Path
$manifestFullPath = Resolve-SafeChildPath -Root $workspace -RelativePath $ManifestPath
$manifest = Get-Content -LiteralPath $manifestFullPath -Raw | ConvertFrom-Json -Depth 16
if ($manifest.schemaVersion -cne '1.1' -or $manifest.transport -cne 'file') {
    throw 'The Foundry connector bridge supports only connector contract 1.1 file transport.'
}
if ($manifest.connectorId -cne '{{CONNECTOR_ID}}') {
    throw "Manifest connectorId '$($manifest.connectorId)' does not match this runner."
}
if ($manifest.endpointKind -cne 'agent') {
    throw "Unsupported endpointKind '$($manifest.endpointKind)'."
}

$dropDirectory = Resolve-SafeChildPath -Root $workspace -RelativePath ([string]$manifest.dropPath)
New-Item -ItemType Directory -Path $dropDirectory -Force | Out-Null

do {
    foreach ($requestFile in @(Get-ChildItem -LiteralPath $dropDirectory -File -Filter '*.request.json' | Sort-Object Name)) {
        try {
            Invoke-PendingRequest `
                -RequestFile $requestFile `
                -Manifest $manifest `
                -Workspace $workspace `
                -DropDirectory $dropDirectory `
                -Endpoint $FoundryEndpoint `
                -AgentId $FoundryAgentId `
                -ApiVersion $FoundryApiVersion
        }
        catch {
            Write-Warning "Skipping '$($requestFile.Name)': $($_.Exception.Message)"
        }
    }
    if ($Once) {
        break
    }
    Start-Sleep -Seconds $PollSeconds
} while ($true)
