# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
 External lesson stores that an organization has already prepared: a folder
 (including a synced SharePoint or Teams library), Azure Blob, SharePoint through
 an app registration, and a Foundry IQ knowledge base (read only). Nothing is
 installed or provisioned here. Secrets are never stored in configuration.
#>
Set-StrictMode -Version Latest

$script:Utf8 = [Text.UTF8Encoding]::new($false)
$script:BlobApiVersion = '2023-11-03'
$script:FoundryApiVersion = '2026-04-01'
$script:MaxDocumentBytes = 16384
$script:MaxDocuments = 500
$script:ReservedIds = @('private', 'project', 'hve-squad', 'skip', 'builtin', 'organization')
$script:DocumentName = '^[A-Za-z0-9][A-Za-z0-9._-]{0,120}\.md$'
$script:Clouds = @{
    public = @{ blob = 'blob.core.windows.net'; login = 'login.microsoftonline.com'; graph = 'graph.microsoft.com'; search = 'https://search.azure.com'; searchHost = 'search.windows.net'; sharepoint = 'sharepoint.com' }
    usgov  = @{ blob = 'blob.core.usgovcloudapi.net'; login = 'login.microsoftonline.us'; graph = 'graph.microsoft.us'; search = 'https://search.azure.us'; searchHost = 'search.azure.us'; sharepoint = 'sharepoint.us' }
    china  = @{ blob = 'blob.core.chinacloudapi.cn'; login = 'login.chinacloudapi.cn'; graph = 'microsoftgraph.chinacloudapi.cn'; search = 'https://search.azure.cn'; searchHost = 'search.azure.cn'; sharepoint = 'sharepoint.cn' }
}
$script:TypeKeys = @{
    'folder'     = @('path')
    'azure-blob' = @('account', 'container', 'prefix', 'auth', 'cloud')
    'sharepoint' = @('siteUrl', 'library', 'folder', 'auth', 'tenantId', 'clientId', 'clientSecretEnv', 'cloud')
    'foundry-iq' = @('endpoint', 'knowledgeBase', 'auth', 'apiVersion', 'cloud')
}

function Get-SquadLearningHome {
    $base = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.copilot' }
    Join-Path $base 'hve-squad'
}

function Get-SquadStoreValue {
    param([Collections.IDictionary]$Store, [string]$Key, $Default = $null)
    if ($Store.Contains($Key) -and $null -ne $Store[$Key] -and "$($Store[$Key])" -ne '') { return $Store[$Key] }
    $Default
}

function Get-SquadStoreConfigPaths {
    <# Ordered from broadest to most specific; a later file overrides an earlier store id. #>
    param([Parameter(Mandatory)][string]$RepoRoot, [Parameter(Mandatory)][string]$HomeRoot, [string]$SquadRoot)
    $paths = [Collections.Generic.List[object]]::new()
    $paths.Add(@{ scope = 'user'; path = Join-Path (Get-SquadLearningHome) 'learning-stores.json' })
    $paths.Add(@{ scope = 'repo'; path = Join-Path $RepoRoot '.github/squad-learnings/stores.json' })
    $paths.Add(@{ scope = 'squad'; path = Join-Path $HomeRoot 'learning-stores.json' })
    if ($SquadRoot -and [IO.Path]::GetFullPath($SquadRoot) -ne [IO.Path]::GetFullPath($HomeRoot)) {
        $paths.Add(@{ scope = 'member'; path = Join-Path $SquadRoot 'learning-stores.json' })
    }
    $paths.ToArray()
}

function Read-SquadStoreConfig {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    if ((Get-Item -LiteralPath $Path).Length -gt 65536) { throw "Store configuration is too large: $Path" }
    $data = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    if ($data -isnot [Collections.IDictionary] -or -not $data.Contains('stores')) { throw "Expected { schemaVersion, stores } in $Path." }
    @($data['stores'])
}

function Test-SquadStoreDefinition {
    <# Returns the list of problems; an empty list means the definition is usable. #>
    param([Parameter(Mandatory)][AllowNull()]$Store)
    $problems = [Collections.Generic.List[string]]::new()
    if ($Store -isnot [Collections.IDictionary]) { return @('A store must be a JSON object.') }
    $id = [string](Get-SquadStoreValue $Store 'id' '')
    if ($id -cnotmatch '^[a-z0-9][a-z0-9-]{1,39}$' -or $id -cin $script:ReservedIds) {
        $problems.Add("id must be 2-40 lowercase letters, digits or '-' and not one of: $($script:ReservedIds -join ', ').")
    }
    $type = [string](Get-SquadStoreValue $Store 'type' '')
    if (-not $script:TypeKeys.ContainsKey($type)) {
        $problems.Add("type must be one of: $(($script:TypeKeys.Keys | Sort-Object) -join ', ').")
        return $problems.ToArray()
    }
    foreach ($key in @($Store.Keys)) {
        if ($key -cnotin (@('id', 'type', 'use', 'label') + $script:TypeKeys[$type])) { $problems.Add("Unknown setting '$key' for a $type store.") }
    }
    $use = @(Get-SquadStoreValue $Store 'use' @('read'))
    foreach ($item in $use) { if ($item -cnotin @('read', 'write')) { $problems.Add("use accepts 'read' and 'write' only.") } }
    $cloud = [string](Get-SquadStoreValue $Store 'cloud' 'public')
    if (-not $script:Clouds.ContainsKey($cloud)) { $problems.Add('cloud must be public, usgov or china.'); $cloud = 'public' }
    $envName = '^[A-Z][A-Z0-9_]{1,63}$'
    $auth = [string](Get-SquadStoreValue $Store 'auth' '')
    switch ($type) {
        'folder' {
            if (-not (Get-SquadStoreValue $Store 'path')) { $problems.Add('A folder store needs path.') }
        }
        'azure-blob' {
            if ([string](Get-SquadStoreValue $Store 'account' '') -cnotmatch '^[a-z0-9]{3,24}$') { $problems.Add('account must be a storage account name (3-24 lowercase letters or digits).') }
            if ([string](Get-SquadStoreValue $Store 'container' '') -cnotmatch '^[a-z0-9](?:[a-z0-9-]{1,61})[a-z0-9]$') { $problems.Add('container must be a blob container name.') }
            $prefix = [string](Get-SquadStoreValue $Store 'prefix' '')
            if ($prefix -and ($prefix -cnotmatch '^[A-Za-z0-9._/-]{1,200}$' -or $prefix.Contains('..'))) { $problems.Add('prefix may contain letters, digits, . _ - and / only.') }
            if ($auth -and $auth -cne 'az-login' -and $auth -cnotmatch '^sas-env:[A-Z][A-Z0-9_]{1,63}$') { $problems.Add("auth must be 'az-login' or 'sas-env:NAME'.") }
        }
        'sharepoint' {
            $site = [string](Get-SquadStoreValue $Store 'siteUrl' '')
            $uri = $null
            if (-not [Uri]::TryCreate($site, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -cne 'https' -or
                -not $uri.Host.EndsWith(".$($script:Clouds[$cloud].sharepoint)", [StringComparison]::OrdinalIgnoreCase)) {
                $problems.Add("siteUrl must be an https://<tenant>.$($script:Clouds[$cloud].sharepoint)/sites/<name> address.")
            }
            $folder = [string](Get-SquadStoreValue $Store 'folder' 'SquadLearnings')
            if ($folder -cnotmatch '^[A-Za-z0-9 ._/-]{1,200}$' -or $folder.Contains('..')) { $problems.Add('folder may contain letters, digits, spaces, . _ - and / only.') }
            if ($auth -cmatch '^token-env:[A-Z][A-Z0-9_]{1,63}$') { }
            elseif (-not $auth -or $auth -ceq 'app') {
                foreach ($key in @('tenantId', 'clientId')) {
                    if ([string](Get-SquadStoreValue $Store $key '') -cnotmatch '^[A-Za-z0-9.-]{3,128}$') { $problems.Add("$key is required for app sign-in.") }
                }
                if ([string](Get-SquadStoreValue $Store 'clientSecretEnv' '') -cnotmatch $envName) { $problems.Add('clientSecretEnv must name the environment variable holding the client secret.') }
            }
            else { $problems.Add("auth must be 'app' or 'token-env:NAME'.") }
        }
        'foundry-iq' {
            $endpoint = [string](Get-SquadStoreValue $Store 'endpoint' '')
            $uri = $null
            if (-not [Uri]::TryCreate($endpoint, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -cne 'https' -or
                -not $uri.Host.EndsWith(".$($script:Clouds[$cloud].searchHost)", [StringComparison]::OrdinalIgnoreCase)) {
                $problems.Add("endpoint must be an https://<service>.$($script:Clouds[$cloud].searchHost) address.")
            }
            if ([string](Get-SquadStoreValue $Store 'knowledgeBase' '') -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_-]{1,127}$') { $problems.Add('knowledgeBase is required.') }
            if ($auth -and $auth -cne 'az-login' -and $auth -cnotmatch '^api-key-env:[A-Z][A-Z0-9_]{1,63}$') { $problems.Add("auth must be 'az-login' or 'api-key-env:NAME'.") }
            if ([string](Get-SquadStoreValue $Store 'apiVersion' $script:FoundryApiVersion) -cnotmatch '^\d{4}-\d{2}-\d{2}(?:-preview)?$') { $problems.Add('apiVersion must look like 2026-04-01.') }
            if ('write' -cin $use) { $problems.Add('A foundry-iq store is read-only.') }
        }
    }
    $problems.ToArray()
}

function Get-SquadStoreHash {
    param([Parameter(Mandatory)][Collections.IDictionary]$Store)
    $canonical = [ordered]@{}
    foreach ($key in @($Store.Keys | Sort-Object)) { $canonical[$key] = $Store[$key] }
    $bytes = $script:Utf8.GetBytes((ConvertTo-Json -InputObject $canonical -Depth 5 -Compress))
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Get-SquadStoreTrust {
    $path = Join-Path (Get-SquadLearningHome) 'trusted-learning-stores.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @{} }
    try { $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable }
    catch { return @{} }
    if ($data -isnot [Collections.IDictionary]) { return @{} }
    $data
}

function Set-SquadStoreTrust {
    <# Keeps every approved definition: two projects may use the same id for different stores. #>
    param([Parameter(Mandatory)][Collections.IDictionary]$Store)
    $trust = Get-SquadStoreTrust
    $id = [string]$Store['id']
    $trust[$id] = @(@(if ($trust.Contains($id)) { $trust[$id] }) + (Get-SquadStoreHash $Store) | Select-Object -Unique)
    $directory = Get-SquadLearningHome
    $null = [IO.Directory]::CreateDirectory($directory)
    [IO.File]::WriteAllText((Join-Path $directory 'trusted-learning-stores.json'), (ConvertTo-Json -InputObject $trust -Depth 3), $script:Utf8)
}

function Get-SquadLearningStores {
    <#
    .SYNOPSIS
        Merged store list. Stores from a repository or squad file must be trusted
        once on this machine before they are read or written.
    #>
    param([Parameter(Mandatory)][string]$RepoRoot, [Parameter(Mandatory)][string]$HomeRoot, [string]$SquadRoot)
    $merged = [ordered]@{}
    $problems = [Collections.Generic.List[string]]::new()
    foreach ($source in Get-SquadStoreConfigPaths -RepoRoot $RepoRoot -HomeRoot $HomeRoot -SquadRoot $SquadRoot) {
        try { $stores = @(Read-SquadStoreConfig -Path $source.path) }
        catch { $problems.Add("$($source.path): $($_.Exception.Message)"); continue }
        foreach ($store in $stores) {
            $issues = @(Test-SquadStoreDefinition -Store $store)
            if ($issues.Count) { $problems.Add("$($source.path): $($issues -join ' ')"); continue }
            $merged[[string]$store['id']] = @{ definition = $store; scope = $source.scope }
        }
    }
    $trust = Get-SquadStoreTrust
    $list = foreach ($id in $merged.Keys) {
        $definition = $merged[$id].definition
        $scope = $merged[$id].scope
        [pscustomobject]@{
            Id         = $id
            Type       = [string]$definition['type']
            Use        = @(Get-SquadStoreValue $definition 'use' @('read'))
            Scope      = $scope
            Label      = [string](Get-SquadStoreValue $definition 'label' $id)
            Definition = $definition
            Trusted    = $scope -eq 'user' -or ($trust.Contains($id) -and @($trust[$id]) -ccontains (Get-SquadStoreHash $definition))
        }
    }
    [pscustomobject]@{ Stores = @($list); Problems = $problems.ToArray() }
}

function Resolve-SquadStorePath {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$RepoRoot)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if ($expanded -match '^~(?=$|[\\/])') { $expanded = [Environment]::GetFolderPath('UserProfile') + $expanded.Substring(1) }
    [IO.Path]::GetFullPath($expanded, [IO.Path]::GetFullPath($RepoRoot))
}

function Get-SquadStoreLocation {
    param([Parameter(Mandatory)]$Store)
    $definition = $Store.Definition
    switch ($Store.Type) {
        'folder' { [string]$definition['path'] }
        'azure-blob' { "$($definition['account'])/$($definition['container'])/$(Get-SquadStoreValue $definition 'prefix' '')".TrimEnd('/') }
        'sharepoint' { "$($definition['siteUrl']) : $(Get-SquadStoreValue $definition 'library' 'Documents')/$(Get-SquadStoreValue $definition 'folder' 'SquadLearnings')" }
        'foundry-iq' { "$($definition['endpoint']) : $($definition['knowledgeBase'])" }
    }
}

function Get-SquadStoreSecret {
    param([Parameter(Mandatory)][string]$Name)
    $value = [Environment]::GetEnvironmentVariable($Name)
    if (-not $value) { throw "Environment variable $Name is not set." }
    $value
}

function Get-SquadStoreToken {
    param([Parameter(Mandatory)][string]$Resource)
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Azure CLI is not available for az-login sign-in. Sign in with Azure CLI, or configure an environment-variable credential for this store.' }
    $token = & az account get-access-token --resource $Resource --query accessToken -o tsv 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $token) { throw "No Azure CLI token for $Resource. Run 'az login' first." }
    ([string]$token).Trim()
}

function Invoke-SquadStoreHttp {
    param(
        [Parameter(Mandatory)][string]$Method, [Parameter(Mandatory)][string]$Uri,
        [hashtable]$Headers = @{}, $Body, [string]$ContentType, [int]$TimeoutSeconds = 20
    )
    $request = @{ Method = $Method; Uri = $Uri; Headers = $Headers; TimeoutSec = $TimeoutSeconds; OperationTimeoutSeconds = $TimeoutSeconds; SkipHttpErrorCheck = $true; ErrorAction = 'Stop' }
    if ($null -ne $Body) { $request.Body = $Body }
    if ($ContentType) { $request.ContentType = $ContentType }
    $response = Invoke-WebRequest @request
    $content = if ($response.Content -is [byte[]]) { $script:Utf8.GetString($response.Content) } else { [string]$response.Content }
    [pscustomobject]@{ Status = [int]$response.StatusCode; Content = $content.TrimStart([char]0xFEFF) }
}

function Assert-SquadStoreResponse {
    param($Response, [string]$Action)
    if ($Response.Status -lt 200 -or $Response.Status -ge 300) {
        $hint = switch ($Response.Status) { 401 { ' (sign-in rejected)' } 403 { ' (no permission)' } 404 { ' (not found)' } default { '' } }
        throw "$Action failed with HTTP $($Response.Status)$hint."
    }
}

function Get-SquadBlobAccess {
    param([Parameter(Mandatory)][Collections.IDictionary]$Definition)
    $cloud = $script:Clouds[[string](Get-SquadStoreValue $Definition 'cloud' 'public')]
    $auth = [string](Get-SquadStoreValue $Definition 'auth' 'az-login')
    $headers = @{ 'x-ms-version' = $script:BlobApiVersion }
    $query = ''
    if ($auth -ceq 'az-login') { $headers['Authorization'] = "Bearer $(Get-SquadStoreToken -Resource 'https://storage.azure.com/')" }
    else { $query = (Get-SquadStoreSecret -Name $auth.Substring('sas-env:'.Length)).TrimStart('?') }
    $prefix = [string](Get-SquadStoreValue $Definition 'prefix' '')
    if ($prefix -and -not $prefix.EndsWith('/')) { $prefix += '/' }
    [pscustomobject]@{
        Base = "https://$($Definition['account']).$($cloud.blob)/$($Definition['container'])"
        Prefix = $prefix; Query = $query; Headers = $headers
    }
}

function Join-SquadStoreQuery {
    param([string]$Uri, [string]$Query)
    if (-not $Query) { return $Uri }
    $Uri + $(if ($Uri.Contains('?')) { '&' } else { '?' }) + $Query
}

function ConvertTo-SquadUrlPath {
    param([string]$Path)
    (@($Path -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')
}

function Get-SquadSharePointAccess {
    param([Parameter(Mandatory)][Collections.IDictionary]$Definition)
    $cloud = $script:Clouds[[string](Get-SquadStoreValue $Definition 'cloud' 'public')]
    $auth = [string](Get-SquadStoreValue $Definition 'auth' 'app')
    $token = if ($auth -cne 'app') { Get-SquadStoreSecret -Name $auth.Substring('token-env:'.Length) }
    else {
        $body = @{
            grant_type = 'client_credentials'; client_id = [string]$Definition['clientId']
            client_secret = (Get-SquadStoreSecret -Name ([string]$Definition['clientSecretEnv']))
            scope = "https://$($cloud.graph)/.default"
        }
        $response = Invoke-SquadStoreHttp -Method POST -Uri "https://$($cloud.login)/$($Definition['tenantId'])/oauth2/v2.0/token" -Body $body -ContentType 'application/x-www-form-urlencoded'
        Assert-SquadStoreResponse $response 'SharePoint app sign-in'
        [string]($response.Content | ConvertFrom-Json).access_token
    }
    $headers = @{ Authorization = "Bearer $token" }
    $graph = "https://$($cloud.graph)/v1.0"
    $site = [Uri]([string]$Definition['siteUrl']).TrimEnd('/')
    $response = Invoke-SquadStoreHttp -Method GET -Uri "$graph/sites/$($site.Host):$($site.AbsolutePath)" -Headers $headers
    Assert-SquadStoreResponse $response 'SharePoint site lookup'
    $siteId = [string]($response.Content | ConvertFrom-Json).id
    $response = Invoke-SquadStoreHttp -Method GET -Uri "$graph/sites/$siteId/drives" -Headers $headers
    Assert-SquadStoreResponse $response 'SharePoint library lookup'
    $library = [string](Get-SquadStoreValue $Definition 'library' 'Documents')
    $drive = @(($response.Content | ConvertFrom-Json).value | Where-Object { $_.name -eq $library })
    if (-not $drive.Count) { throw "SharePoint library '$library' was not found on the site." }
    [pscustomobject]@{
        Graph = $graph; DriveId = [string]$drive[0].id; Headers = $headers
        Folder = ([string](Get-SquadStoreValue $Definition 'folder' 'SquadLearnings')).Trim('/')
    }
}

function Get-SquadStoreDocuments {
    <# Downloads the lesson files of a blob or SharePoint store. #>
    param([Parameter(Mandatory)]$Store)
    $documents = [Collections.Generic.List[object]]::new()
    if ($Store.Type -eq 'azure-blob') {
        $access = Get-SquadBlobAccess $Store.Definition
        $marker = ''
        do {
            $uri = "$($access.Base)?restype=container&comp=list&maxresults=500&prefix=$([Uri]::EscapeDataString($access.Prefix))"
            if ($marker) { $uri += "&marker=$([Uri]::EscapeDataString($marker))" }
            $response = Invoke-SquadStoreHttp -Method GET -Uri (Join-SquadStoreQuery $uri $access.Query) -Headers $access.Headers
            Assert-SquadStoreResponse $response 'Blob listing'
            [xml]$listing = $response.Content
            foreach ($blob in @($listing.SelectNodes('//Blobs/Blob'))) {
                $name = [string]$blob.Name
                $leaf = $name.Substring($access.Prefix.Length)
                if ($leaf -cnotmatch $script:DocumentName) { continue }
                if ($documents.Count -ge $script:MaxDocuments) { break }
                $get = Invoke-SquadStoreHttp -Method GET -Uri (Join-SquadStoreQuery "$($access.Base)/$(ConvertTo-SquadUrlPath $name)" $access.Query) -Headers $access.Headers
                Assert-SquadStoreResponse $get 'Blob download'
                if ($script:Utf8.GetByteCount($get.Content) -le $script:MaxDocumentBytes) { $documents.Add(@{ name = $leaf; content = $get.Content }) }
            }
            $next = $listing.SelectSingleNode('//NextMarker')
            $marker = if ($next) { [string]$next.InnerText } else { '' }
        } while ($marker -and $documents.Count -lt $script:MaxDocuments)
    }
    elseif ($Store.Type -eq 'sharepoint') {
        $access = Get-SquadSharePointAccess $Store.Definition
        $uri = "$($access.Graph)/drives/$($access.DriveId)/root:/$(ConvertTo-SquadUrlPath $access.Folder):/children?`$top=200"
        while ($uri -and $documents.Count -lt $script:MaxDocuments) {
            $response = Invoke-SquadStoreHttp -Method GET -Uri $uri -Headers $access.Headers
            if ($response.Status -eq 404) { break }
            Assert-SquadStoreResponse $response 'SharePoint listing'
            $page = $response.Content | ConvertFrom-Json -AsHashtable
            foreach ($item in @($page['value'])) {
                if (-not $item.Contains('file') -or [string]$item['name'] -cnotmatch $script:DocumentName) { continue }
                if ($documents.Count -ge $script:MaxDocuments) { break }
                $get = Invoke-SquadStoreHttp -Method GET -Uri "$($access.Graph)/drives/$($access.DriveId)/items/$($item['id'])/content" -Headers $access.Headers
                Assert-SquadStoreResponse $get 'SharePoint download'
                if ($script:Utf8.GetByteCount($get.Content) -le $script:MaxDocumentBytes) { $documents.Add(@{ name = [string]$item['name']; content = $get.Content }) }
            }
            $uri = if ($page.Contains('@odata.nextLink')) { [string]$page['@odata.nextLink'] } else { '' }
        }
    }
    else { throw "Store type $($Store.Type) has no downloadable lesson files." }
    $documents.ToArray()
}

function Get-SquadStoreCachePath {
    <# Outside the repository, so reading a store never creates squad files; keyed by the exact definition. #>
    param([Parameter(Mandatory)]$Store)
    Join-Path (Get-SquadLearningHome) "cache/$($Store.Id)-$((Get-SquadStoreHash $Store.Definition).Substring(0, 12))"
}

function Test-SquadFolderReachable {
    <# A dead network share can block for a minute or more; give it a few seconds. #>
    param([Parameter(Mandatory)][string]$Path, [int]$TimeoutMilliseconds = 5000)
    $probe = [Delegate]::CreateDelegate([Func[bool]], $Path, [IO.Directory].GetMethod('Exists', [type[]]@([string])))
    $task = [Threading.Tasks.Task[bool]]::Run($probe)
    $task.Wait($TimeoutMilliseconds) -and $task.Result
}

function Sync-SquadLearningStore {
    <# Refreshes the local copy of a remote store. A failure keeps the previous copy. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$CachePath)
    $documents = @(Get-SquadStoreDocuments -Store $Store)
    # Parallel squads can refresh the same store, so each uses its own staging folder.
    $staging = "$CachePath.new-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $null = [IO.Directory]::CreateDirectory($staging)
    try {
        foreach ($document in $documents) { [IO.File]::WriteAllText((Join-Path $staging $document.name), $document.content, $script:Utf8) }
        [IO.File]::WriteAllText((Join-Path $staging '.synced'), [DateTime]::UtcNow.ToString('o'), $script:Utf8)
        if (Test-Path -LiteralPath $CachePath) { Remove-Item -LiteralPath $CachePath -Recurse -Force }
        [IO.Directory]::Move($staging, $CachePath)
    }
    finally { if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force } }
    $CachePath
}

function Publish-SquadLearningDocument {
    <# Writes one new lesson file; never overwrites a different one. Returns its location. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Content, [Parameter(Mandatory)][string]$RepoRoot)
    if ($Name -cnotmatch $script:DocumentName) { throw 'Unsupported lesson file name.' }
    switch ($Store.Type) {
        'folder' {
            $directory = Resolve-SquadStorePath -Path ([string]$Store.Definition['path']) -RepoRoot $RepoRoot
            if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw "Folder not found: $directory" }
            $target = Join-Path $directory $Name
            if (Test-Path -LiteralPath $target) {
                if ([IO.File]::ReadAllText($target) -ceq $Content) { return $target }
                throw "A different file named $Name already exists in the store."
            }
            [IO.File]::WriteAllText($target, $Content, $script:Utf8)
            return $target
        }
        'azure-blob' {
            $access = Get-SquadBlobAccess $Store.Definition
            $uri = "$($access.Base)/$(ConvertTo-SquadUrlPath "$($access.Prefix)$Name")"
            $headers = $access.Headers.Clone()
            $headers['x-ms-blob-type'] = 'BlockBlob'
            $headers['If-None-Match'] = '*'
            $response = Invoke-SquadStoreHttp -Method PUT -Uri (Join-SquadStoreQuery $uri $access.Query) -Headers $headers -Body $script:Utf8.GetBytes($Content) -ContentType 'text/markdown; charset=utf-8'
            if ($response.Status -in @(409, 412)) { throw "A file named $Name already exists in the store." }
            Assert-SquadStoreResponse $response 'Blob upload'
            return $uri
        }
        'sharepoint' {
            $access = Get-SquadSharePointAccess $Store.Definition
            $uri = "$($access.Graph)/drives/$($access.DriveId)/root:/$(ConvertTo-SquadUrlPath "$($access.Folder)/$Name"):/content?@microsoft.graph.conflictBehavior=fail"
            $response = Invoke-SquadStoreHttp -Method PUT -Uri $uri -Headers $access.Headers -Body $script:Utf8.GetBytes($Content) -ContentType 'text/markdown; charset=utf-8'
            if ($response.Status -eq 409) { throw "A file named $Name already exists in the store." }
            Assert-SquadStoreResponse $response 'SharePoint upload'
            return "$($Store.Definition['siteUrl']) : $($access.Folder)/$Name"
        }
        default { throw "The $($Store.Type) store is read-only." }
    }
}

function Remove-SquadStoreProbe {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$RepoRoot)
    switch ($Store.Type) {
        'folder' { Remove-Item -LiteralPath (Join-Path (Resolve-SquadStorePath -Path ([string]$Store.Definition['path']) -RepoRoot $RepoRoot) $Name) -Force }
        'azure-blob' {
            $access = Get-SquadBlobAccess $Store.Definition
            $uri = "$($access.Base)/$(ConvertTo-SquadUrlPath "$($access.Prefix)$Name")"
            Assert-SquadStoreResponse (Invoke-SquadStoreHttp -Method DELETE -Uri (Join-SquadStoreQuery $uri $access.Query) -Headers $access.Headers) 'Blob cleanup'
        }
        'sharepoint' {
            $access = Get-SquadSharePointAccess $Store.Definition
            $uri = "$($access.Graph)/drives/$($access.DriveId)/root:/$(ConvertTo-SquadUrlPath "$($access.Folder)/$Name")"
            Assert-SquadStoreResponse (Invoke-SquadStoreHttp -Method DELETE -Uri $uri -Headers $access.Headers) 'SharePoint cleanup'
        }
    }
}

function Search-SquadFoundryStore {
    <# Asks a Foundry IQ knowledge base for passages relevant to the task. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Query, [int]$Top = 3)
    $definition = $Store.Definition
    $cloud = $script:Clouds[[string](Get-SquadStoreValue $definition 'cloud' 'public')]
    $auth = [string](Get-SquadStoreValue $definition 'auth' 'az-login')
    $headers = if ($auth -ceq 'az-login') { @{ Authorization = "Bearer $(Get-SquadStoreToken -Resource $cloud.search)" } }
    else { @{ 'api-key' = (Get-SquadStoreSecret -Name $auth.Substring('api-key-env:'.Length)) } }
    $version = [string](Get-SquadStoreValue $definition 'apiVersion' $script:FoundryApiVersion)
    $uri = "$(([string]$definition['endpoint']).TrimEnd('/'))/knowledgebases('$($definition['knowledgeBase'])')/retrieve?api-version=$version"
    $body = @{ intents = @(@{ type = 'semantic'; search = $Query }); maxRuntimeInSeconds = 15; maxOutputSizeInTokens = 1500 } | ConvertTo-Json -Depth 4 -Compress
    $response = Invoke-SquadStoreHttp -Method POST -Uri $uri -Headers $headers -Body $body -ContentType 'application/json' -TimeoutSeconds 20
    Assert-SquadStoreResponse $response 'Knowledge base query'
    $data = $response.Content | ConvertFrom-Json -AsHashtable
    $snippets = [Collections.Generic.List[string]]::new()
    foreach ($reference in @(if ($data.Contains('references')) { $data['references'] })) {
        if ($reference -isnot [Collections.IDictionary] -or -not $reference.Contains('sourceData') -or $reference['sourceData'] -isnot [Collections.IDictionary]) { continue }
        $source = $reference['sourceData']
        $text = @('title', 'content', 'chunk', 'snippet') | ForEach-Object { if ($source.Contains($_)) { [string]$source[$_] } } | Where-Object { $_ }
        if ($text) { $snippets.Add(($text -join ': ')) }
    }
    if (-not $snippets.Count -and $data.Contains('response')) {
        foreach ($message in @($data['response'])) {
            foreach ($part in @($message['content'])) { if ($part.Contains('text') -and $part['text']) { $snippets.Add([string]$part['text']) } }
        }
    }
    $snippets | Select-Object -First $Top
}

function Test-SquadLearningStoreAccess {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$RepoRoot, [switch]$TestWrite)
    $result = [ordered]@{ id = $Store.Id; type = $Store.Type; location = (Get-SquadStoreLocation $Store); read = 'not-tested'; write = 'not-tested'; lessons = $null }
    try {
        switch ($Store.Type) {
            'folder' {
                $directory = Resolve-SquadStorePath -Path ([string]$Store.Definition['path']) -RepoRoot $RepoRoot
                if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw "Folder not found: $directory" }
                $result.lessons = @(Get-ChildItem -LiteralPath $directory -Filter '*.md' -File).Count
            }
            'foundry-iq' { $result.lessons = @(Search-SquadFoundryStore -Store $Store -Query 'engineering lessons').Count }
            default { $result.lessons = @(Get-SquadStoreDocuments -Store $Store).Count }
        }
        $result.read = 'ok'
    }
    catch { $result.read = "failed: $($_.Exception.Message)" }
    if ($TestWrite -and $Store.Type -ne 'foundry-iq') {
        $name = "squad-write-test-$([guid]::NewGuid().ToString('N').Substring(0, 8)).md"
        try {
            $null = Publish-SquadLearningDocument -Store $Store -Name $name -Content "Squad write test; safe to delete.`n" -RepoRoot $RepoRoot
            $result.write = 'ok'
            Remove-SquadStoreProbe -Store $Store -Name $name -RepoRoot $RepoRoot
        }
        catch { $result.write = if ($result.write -eq 'ok') { "ok (test file $name could not be removed: $($_.Exception.Message))" } else { "failed: $($_.Exception.Message)" } }
    }
    [pscustomobject]$result
}

Export-ModuleMember -Function Get-SquadLearningHome, Get-SquadStoreValue, Get-SquadStoreConfigPaths, Read-SquadStoreConfig, Test-SquadStoreDefinition,
    Get-SquadStoreHash, Set-SquadStoreTrust, Get-SquadLearningStores, Resolve-SquadStorePath, Get-SquadStoreLocation, Get-SquadStoreToken,
    Invoke-SquadStoreHttp, Get-SquadStoreDocuments, Get-SquadStoreCachePath, Test-SquadFolderReachable, Sync-SquadLearningStore, Publish-SquadLearningDocument, Search-SquadFoundryStore, Test-SquadLearningStoreAccess
