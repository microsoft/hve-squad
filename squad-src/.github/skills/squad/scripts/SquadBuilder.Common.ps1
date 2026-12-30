# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

Set-StrictMode -Version Latest

$script:SquadBuilderTemplateRoot = [IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot '../templates/builders')
)

function Assert-SquadBuilderIdentifier {
    param(
        [Parameter(Mandatory)][string]$Value,
        [Parameter(Mandatory)][string]$Name
    )

    if ($Value -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
        throw "$Name must use lower-kebab-case."
    }
}

function Resolve-SquadBuilderWorkspace {
    param([Parameter(Mandatory)][string]$WorkspaceRoot)

    if (-not (Test-Path -LiteralPath $WorkspaceRoot -PathType Container)) {
        throw "WorkspaceRoot '$WorkspaceRoot' is not a directory."
    }
    (Resolve-Path -LiteralPath $WorkspaceRoot).Path
}

function Resolve-SquadBuilderChildPath {
    param(
        [Parameter(Mandatory)][string]$WorkspaceRoot,
        [Parameter(Mandatory)][string]$RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath) -or
        [IO.Path]::IsPathRooted($RelativePath) -or
        $RelativePath -match '^[A-Za-z]:' -or
        $RelativePath -match ':') {
        throw "Generated path '$RelativePath' must be repository-relative."
    }
    $segments = @($RelativePath.Replace('\', '/').Split('/', [StringSplitOptions]::RemoveEmptyEntries))
    if ($segments.Count -eq 0 -or @($segments | Where-Object { $_ -in '.', '..' }).Count -gt 0) {
        throw "Generated path '$RelativePath' contains an unsafe segment."
    }

    $root = [IO.Path]::GetFullPath($WorkspaceRoot).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    $candidate = [IO.Path]::GetFullPath((Join-Path $root ($segments -join [IO.Path]::DirectorySeparatorChar)))
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $candidate.StartsWith("$root$([IO.Path]::DirectorySeparatorChar)", $comparison)) {
        throw "Generated path '$RelativePath' escapes WorkspaceRoot."
    }
    $candidate
}

function Get-SquadBuilderTemplate {
    param([Parameter(Mandatory)][string]$Name)

    if ($Name -notmatch '^[a-z0-9-]+\.template\.(?:md|ps1|yaml|bicep)$') {
        throw "Invalid builder template name '$Name'."
    }
    $path = Join-Path $script:SquadBuilderTemplateRoot $Name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Builder template '$Name' was not installed."
    }
    Get-Content -LiteralPath $path -Raw
}

function Expand-SquadBuilderTemplate {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][hashtable]$Tokens
    )

    $content = Get-SquadBuilderTemplate -Name $Name
    foreach ($key in $Tokens.Keys) {
        $content = $content.Replace("{{$key}}", [string]$Tokens[$key])
    }
    $unresolved = @([regex]::Matches($content, '\{\{[A-Z0-9_]+\}\}') | ForEach-Object Value | Sort-Object -Unique)
    if ($unresolved.Count -gt 0) {
        throw "Template '$Name' has unresolved token(s): $($unresolved -join ', ')."
    }
    if (-not $content.EndsWith("`n")) { $content += "`n" }
    $content
}

function ConvertTo-SquadBuilderDisplayName {
    param([Parameter(Mandatory)][string]$Identifier)

    $textInfo = [Globalization.CultureInfo]::InvariantCulture.TextInfo
    ($Identifier.Split('-') | ForEach-Object { $textInfo.ToTitleCase($_) }) -join ' '
}

function ConvertTo-SquadBuilderYamlText {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Value)

    ($Value -replace '\s+', ' ').Trim().Replace('\', '\\').Replace('"', '\"')
}

function ConvertTo-SquadBuilderBulletList {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Values,
        [string]$Fallback = 'TODO: describe this requirement before production use.'
    )

    $items = @($Values | ForEach-Object { ([string]$_ -replace '\s+', ' ').Trim() } | Where-Object { $_ })
    if ($items.Count -eq 0) { $items = @($Fallback) }
    ($items | ForEach-Object { "* $_" }) -join "`n"
}

function New-SquadBuilderPlanEntry {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content
    )

    [pscustomobject]@{
        Path    = $Path.Replace('\', '/')
        Content = if ($Content.EndsWith("`n")) { $Content } else { "$Content`n" }
    }
}

function ConvertTo-SquadBuilderJson {
    param([Parameter(Mandatory)]$Value)

    ($Value | ConvertTo-Json -Depth 32) + "`n"
}

function New-SquadConnectorManifestObject {
    param(
        [Parameter(Mandatory)][string]$ConnectorId,
        [Parameter(Mandatory)][ValidateSet('agent', 'orchestrator')][string]$EndpointKind,
        [Parameter(Mandatory)][string[]]$Capabilities,
        [Parameter(Mandatory)][string[]]$Roles,
        [Parameter(Mandatory)][string]$Contact,
        [Parameter(Mandatory)][string]$Version,
        [Parameter(Mandatory)][int]$DeadlineMinutes,
        [Parameter(Mandatory)][int]$RetryCap,
        [hashtable]$ConnectionCapabilities = $null
    )

    $manifestObj = [ordered]@{
        connectorId            = $ConnectorId
        schemaVersion          = '1.1'
        transport              = 'file'
        endpointKind           = $EndpointKind
        capabilities           = @($Capabilities)
        roles                  = @($Roles)
        dropPath               = ".connector-drops/$ConnectorId/"
        deadlineMinutesDefault = $DeadlineMinutes
        retryCapDefault        = $RetryCap
        contact                = $Contact
        version                = $Version
    }
    if ($null -ne $ConnectionCapabilities -and $ConnectionCapabilities.Count -gt 0) {
        $capsOrdered = [ordered]@{}
        if ($ConnectionCapabilities.ContainsKey('requiresConnectionBinding')) {
            $capsOrdered['requiresConnectionBinding'] = [bool]$ConnectionCapabilities['requiresConnectionBinding']
        }
        if ($ConnectionCapabilities.ContainsKey('supportedProviders')) {
            $capsOrdered['supportedProviders'] = @($ConnectionCapabilities['supportedProviders'] | ForEach-Object { [string]$_ })
        }
        if ($ConnectionCapabilities.ContainsKey('supportsSnapshotPin')) {
            $capsOrdered['supportsSnapshotPin'] = [bool]$ConnectionCapabilities['supportsSnapshotPin']
        }
        if ($capsOrdered.Count -gt 0) {
            $manifestObj['connectionCapabilities'] = $capsOrdered
        }
    }
    $manifestObj
}

function New-SquadConnectorRequestExample {
    param(
        [Parameter(Mandatory)][string]$ConnectorId,
        [Parameter(Mandatory)][ValidateSet('agent', 'orchestrator')][string]$EndpointKind,
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][int]$RetryCap
    )

    $bindingId = "$ConnectorId-binding"
    $outputs = if ($EndpointKind -eq 'orchestrator') {
        @(
            [ordered]@{
                outputId       = 'primary-note'
                role           = $Role
                deliverableRoot = "connector-output/$ConnectorId/primary"
            },
            [ordered]@{
                outputId       = 'validation-note'
                role           = $Role
                deliverableRoot = "connector-output/$ConnectorId/validation"
            }
        )
    }
    else {
        @([ordered]@{
                outputId       = 'agent-result'
                role           = $Role
                deliverableRoot = "connector-output/$ConnectorId"
            })
    }

    [ordered]@{
        taskId          = "example-$ConnectorId-001"
        connectorId     = $ConnectorId
        role            = $Role
        deliverableRoot = "connector-output/$ConnectorId"
        bindingId       = $bindingId
        targetKind      = 'role'
        executionChoice = "connector:$bindingId"
        allowedOutputs  = $outputs
        task            = 'Demonstrate one bounded connector exchange using the generated removable runner.'
        deadline        = '2099-01-01T00:00:00Z'
        retryCap        = $RetryCap
        createdAt       = '2026-10-24T00:00:00Z'
    }
}

function New-SquadConnectorResultExample {
    param(
        [Parameter(Mandatory)][string]$ConnectorId,
        [Parameter(Mandatory)][ValidateSet('agent', 'orchestrator')][string]$EndpointKind,
        [Parameter(Mandatory)][string]$Role
    )

    $result = [ordered]@{
        taskId     = "example-$ConnectorId-001"
        connectorId = $ConnectorId
        bindingId  = "$ConnectorId-binding"
        role       = $Role
        status     = 'completed'
        artifacts  = @()
    }
    if ($EndpointKind -eq 'orchestrator') {
        $result.outputs = @(
            [ordered]@{
                outputId = 'primary-note'
                artifacts = @([ordered]@{ path = "connector-example-example-$ConnectorId-001-primary-note.md"; type = 'md' })
            },
            [ordered]@{
                outputId = 'validation-note'
                artifacts = @([ordered]@{ path = "connector-example-example-$ConnectorId-001-validation-note.md"; type = 'md' })
            }
        )
    }
    else {
        $result.artifacts = @(
            [ordered]@{ path = "connector-example-example-$ConnectorId-001-agent-result.md"; type = 'md' }
        )
    }
    $result.narrative = 'The removable example runner completed a transport demonstration.'
    $result.createdAt = '2026-10-24T00:01:00Z'
    $result
}

function New-SquadConnectorOwnershipEntry {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param(
        [Parameter(Mandatory)][string]$ConnectorId,
        [Parameter(Mandatory)][object[]]$Plan,
        [string]$Path = "connectors/$ConnectorId.ownership.json"
    )

    $dependencies = @(
        foreach ($entry in @($Plan | Where-Object { $_.Path -ne $Path })) {
            $candidate = [string]$entry.Path
            $minimumDepth = 'all'
            $classification = 'configuration'
            if ($candidate -ceq "connectors/$ConnectorId.json") {
                $minimumDepth = 'manifest'
                $classification = 'connector'
            }
            elseif ($candidate -match '^\.connector-drops/|/examples/') {
                $minimumDepth = 'scaffold'
                $classification = if ($candidate -match '/examples/') { 'example' } else { 'connector' }
            }
            elseif ($candidate -match '^scripts/Run-.*-Connector\.ps1$') {
                $minimumDepth = 'runner'
                $classification = 'script'
            }
            elseif ($candidate -match '^docs/.*-runbook\.md$') {
                $minimumDepth = 'runner'
                $classification = 'runbook'
            }
            elseif ($candidate -match '^\.github/agents/') {
                $minimumDepth = 'implementation'
                $classification = 'agent'
            }
            elseif ($candidate -match '^\.github/skills/') {
                $minimumDepth = 'implementation'
                $classification = 'skill'
            }
            [ordered]@{
                path = $candidate
                minimumDepth = $minimumDepth
                classification = $classification
                required = $true
                owner = "connector:$ConnectorId"
                inclusionReason = 'builder-plan'
            }
        }
    )
    $ownership = [ordered]@{
        schemaVersion = '1.0'
        connectorId = $ConnectorId
        dependencies = $dependencies
        externalDependencies = @()
        connectionBindingRefs = @()
    }
    New-SquadBuilderPlanEntry -Path $Path -Content (ConvertTo-SquadBuilderJson $ownership)
}

function Get-SquadConnectorScaffoldPlan {
    [CmdletBinding()]
    param(
        [string]$ConnectorId,
        [ValidateSet('agent', 'orchestrator')][string]$EndpointKind = 'agent',
        [string[]]$Capabilities = @(),
        [string[]]$Roles = @(),
        [string]$Contact = '',
        [string]$Version = '0.1.0',
        [ValidateRange(1, [int]::MaxValue)][int]$DeadlineMinutes = 60,
        [ValidateRange(0, [int]::MaxValue)][int]$RetryCap = 2,
        [hashtable]$ConnectionCapabilities = $null,
        [switch]$EditableTemplate
    )

    if ($EditableTemplate) {
        $manifestConnectorId = 'REPLACE_CONNECTOR_ID'
        $fileStem = 'connector-template'
        $manifestPath = 'connectors/connector.template.json'
        $capabilityValues = @('REPLACE_CAPABILITY')
        $roleValues = @('REPLACE_ROLE')
        $contactValue = 'REPLACE_CONTACT'
    }
    else {
        Assert-SquadBuilderIdentifier -Value $ConnectorId -Name 'ConnectorId'
        $capabilityValues = @($Capabilities | ForEach-Object { ([string]$_ -replace '\s+', ' ').Trim() } | Where-Object { $_ })
        $roleValues = @($Roles | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        if ($capabilityValues.Count -eq 0) { throw 'At least one capability is required.' }
        if ($roleValues.Count -eq 0) { throw 'At least one role is required.' }
        foreach ($role in $roleValues) { Assert-SquadBuilderIdentifier -Value $role -Name 'Role' }
        if ([string]::IsNullOrWhiteSpace($Contact)) { throw 'Contact is required.' }
        if ([string]::IsNullOrWhiteSpace($Version)) { throw 'Version is required.' }
        $manifestConnectorId = $ConnectorId
        $fileStem = $ConnectorId
        $manifestPath = "connectors/$ConnectorId.json"
        $contactValue = $Contact.Trim()
    }

    $runnerPath = "scripts/Run-$fileStem-Connector.ps1"
    $requestExamplePath = "connectors/examples/$fileStem.request.example.json"
    $resultExamplePath = "connectors/examples/$fileStem.result.example.json"
    $runbookPath = "docs/$fileStem-connector-runbook.md"
    $manifest = New-SquadConnectorManifestObject `
        -ConnectorId $manifestConnectorId `
        -EndpointKind $EndpointKind `
        -Capabilities $capabilityValues `
        -Roles $roleValues `
        -Contact $contactValue `
        -Version $Version `
        -DeadlineMinutes $DeadlineMinutes `
        -RetryCap $RetryCap `
        -ConnectionCapabilities $ConnectionCapabilities
    $request = New-SquadConnectorRequestExample `
        -ConnectorId $manifestConnectorId `
        -EndpointKind $EndpointKind `
        -Role $roleValues[0] `
        -RetryCap $RetryCap
    $result = New-SquadConnectorResultExample `
        -ConnectorId $manifestConnectorId `
        -EndpointKind $EndpointKind `
        -Role $roleValues[0]

    $entries = @(
        New-SquadBuilderPlanEntry -Path $manifestPath -Content (ConvertTo-SquadBuilderJson $manifest)
        New-SquadBuilderPlanEntry -Path '.connector-drops/README.md' -Content (
            Get-SquadBuilderTemplate -Name 'connector-drop-root.template.md'
        )
        New-SquadBuilderPlanEntry -Path ".connector-drops/$manifestConnectorId/README.md" -Content (
            Expand-SquadBuilderTemplate -Name 'connector-drop-endpoint.template.md' -Tokens @{
                CONNECTOR_ID = $manifestConnectorId
                MANIFEST_PATH = $manifestPath
                RUNNER_PATH = $runnerPath
            }
        )
        New-SquadBuilderPlanEntry -Path $runnerPath -Content (
            Expand-SquadBuilderTemplate -Name 'connector-runner.template.ps1' -Tokens @{
                CONNECTOR_ID = $manifestConnectorId
                MANIFEST_PATH = $manifestPath
            }
        )
        New-SquadBuilderPlanEntry -Path $requestExamplePath -Content (ConvertTo-SquadBuilderJson $request)
        New-SquadBuilderPlanEntry -Path $resultExamplePath -Content (ConvertTo-SquadBuilderJson $result)
        New-SquadBuilderPlanEntry -Path $runbookPath -Content (
            Expand-SquadBuilderTemplate -Name 'connector-runbook.template.md' -Tokens @{
                CONNECTOR_ID = $manifestConnectorId
                MANIFEST_PATH = $manifestPath
                RUNNER_PATH = $runnerPath
                REQUEST_EXAMPLE_PATH = $requestExamplePath
                RESULT_EXAMPLE_PATH = $resultExamplePath
                ENDPOINT_KIND = $EndpointKind
                ROLES = ($roleValues -join ', ')
            }
        )
    )
    if (-not $EditableTemplate) {
        $ownershipPath = "connectors/$ConnectorId.ownership.json"
        $entries += @(New-SquadConnectorOwnershipEntry -ConnectorId $ConnectorId -Plan $entries -Path $ownershipPath)
    }
    $entries
}

function Get-SquadExternalEndpointScaffoldPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Create', 'Adapt')][string]$Mode,
        [Parameter(Mandatory)][string]$ConnectorId,
        [Parameter(Mandatory)][ValidateSet('agent', 'orchestrator')][string]$EndpointKind,
        [Parameter(Mandatory)][string[]]$Capabilities,
        [Parameter(Mandatory)][string[]]$Roles,
        [Parameter(Mandatory)][string[]]$Responsibilities,
        [string[]]$SkillRequirements = @(),
        [Parameter(Mandatory)][string]$Contact,
        [string]$EndpointName,
        [string]$ExistingPath,
        [string]$Version = '0.1.0',
        [ValidateRange(1, [int]::MaxValue)][int]$DeadlineMinutes = 60,
        [ValidateRange(0, [int]::MaxValue)][int]$RetryCap = 2,
        [Parameter(Mandatory)][string]$WorkspaceRoot
    )

    Assert-SquadBuilderIdentifier -Value $ConnectorId -Name 'ConnectorId'
    $name = if ([string]::IsNullOrWhiteSpace($EndpointName)) {
        ConvertTo-SquadBuilderDisplayName -Identifier $ConnectorId
    }
    else {
        ($EndpointName -replace '\s+', ' ').Trim()
    }
    $responsibilityValues = @($Responsibilities | ForEach-Object { ([string]$_ -replace '\s+', ' ').Trim() } | Where-Object { $_ })
    if ($responsibilityValues.Count -eq 0) { throw 'At least one responsibility is required.' }

    $plan = [Collections.Generic.List[object]]::new()
    foreach ($entry in @(Get-SquadConnectorScaffoldPlan `
            -ConnectorId $ConnectorId `
            -EndpointKind $EndpointKind `
            -Capabilities $Capabilities `
            -Roles $Roles `
            -Contact $Contact `
            -Version $Version `
            -DeadlineMinutes $DeadlineMinutes `
            -RetryCap $RetryCap)) {
        $plan.Add($entry)
    }
    $ownershipPath = "connectors/$ConnectorId.ownership.json"
    foreach ($entry in @($plan | Where-Object Path -eq $ownershipPath)) { [void]$plan.Remove($entry) }

    $runnerPath = "scripts/Run-$ConnectorId-Connector.ps1"
    $manifestPath = "connectors/$ConnectorId.json"
    $connectorRunbookPath = "docs/$ConnectorId-connector-runbook.md"
    if ($Mode -eq 'Adapt') {
        if ([string]::IsNullOrWhiteSpace($ExistingPath)) { throw 'ExistingPath is required in Adapt mode.' }
        $workspace = Resolve-SquadBuilderWorkspace -WorkspaceRoot $WorkspaceRoot
        $resolvedExisting = if ([IO.Path]::IsPathRooted($ExistingPath)) {
            [IO.Path]::GetFullPath($ExistingPath)
        }
        else {
            [IO.Path]::GetFullPath((Join-Path $workspace $ExistingPath))
        }
        if (-not (Test-Path -LiteralPath $resolvedExisting)) {
            throw "ExistingPath '$ExistingPath' does not exist."
        }
        $displayPath = if ($resolvedExisting.StartsWith(
                "$workspace$([IO.Path]::DirectorySeparatorChar)",
                $(if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal })
            )) {
            [IO.Path]::GetRelativePath($workspace, $resolvedExisting).Replace('\', '/')
        }
        else {
            $resolvedExisting
        }
        $content = Expand-SquadBuilderTemplate -Name 'external-adapt-runbook.template.md' -Tokens @{
            EXISTING_PATH = $displayPath
            CONNECTOR_ID = $ConnectorId
            ENDPOINT_KIND = $EndpointKind
            MANIFEST_PATH = $manifestPath
            RUNNER_PATH = $runnerPath
            CONNECTOR_RUNBOOK_PATH = $connectorRunbookPath
        }
        if (@($SkillRequirements | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
            $content += "`n## Skill requirements to map`n`n$(ConvertTo-SquadBuilderBulletList -Values $SkillRequirements)`n"
        }
        $plan.Add((New-SquadBuilderPlanEntry -Path "docs/$ConnectorId-adaptation-runbook.md" -Content $content))
        $plan.Add((New-SquadConnectorOwnershipEntry -ConnectorId $ConnectorId -Plan $plan.ToArray() -Path $ownershipPath))
        return $plan.ToArray()
    }

    $skillName = $ConnectorId
    $endpointPath = ".github/agents/$ConnectorId.agent.md"
    $description = ConvertTo-SquadBuilderYamlText -Value (
        "Consumer-owned $EndpointKind for $($responsibilityValues -join '; ')."
    )
    $workerEntries = [Collections.Generic.List[object]]::new()
    if ($EndpointKind -eq 'orchestrator') {
        for ($index = 0; $index -lt $responsibilityValues.Count; $index++) {
            $number = $index + 1
            $workerName = "$name Worker $number"
            $workerPath = ".github/agents/$ConnectorId-worker-$number.agent.md"
            $workerContent = Expand-SquadBuilderTemplate -Name 'external-worker.template.md' -Tokens @{
                WORKER_NAME = $workerName
                DESCRIPTION = ConvertTo-SquadBuilderYamlText -Value $responsibilityValues[$index]
                SKILL_NAME = $skillName
                RESPONSIBILITY = $responsibilityValues[$index]
            }
            $workerEntries.Add([pscustomobject]@{
                    Name = $workerName
                    Path = $workerPath
                    Content = $workerContent
                })
        }
        $agentList = ($workerEntries | ForEach-Object { "  - $($_.Name)" }) -join "`n"
        $endpointContent = Expand-SquadBuilderTemplate -Name 'external-orchestrator.template.md' -Tokens @{
            ENDPOINT_NAME = $name
            DESCRIPTION = $description
            AGENTS = $agentList
            RESPONSIBILITIES = ConvertTo-SquadBuilderBulletList -Values $responsibilityValues
        }
    }
    else {
        $endpointContent = Expand-SquadBuilderTemplate -Name 'external-agent.template.md' -Tokens @{
            ENDPOINT_NAME = $name
            DESCRIPTION = $description
            SKILL_NAME = $skillName
            RESPONSIBILITIES = ConvertTo-SquadBuilderBulletList -Values $responsibilityValues
        }
    }
    $plan.Add((New-SquadBuilderPlanEntry -Path $endpointPath -Content $endpointContent))
    foreach ($worker in $workerEntries) {
        $plan.Add((New-SquadBuilderPlanEntry -Path $worker.Path -Content $worker.Content))
    }

    $skillContent = Expand-SquadBuilderTemplate -Name 'external-skill.template.md' -Tokens @{
        SKILL_NAME = $skillName
        DESCRIPTION = ConvertTo-SquadBuilderYamlText -Value "Guidance for the $name external endpoint."
        ENDPOINT_NAME = $name
        CAPABILITIES = ConvertTo-SquadBuilderBulletList -Values $Capabilities
        SKILL_REQUIREMENTS = ConvertTo-SquadBuilderBulletList -Values $SkillRequirements
    }
    $skillPath = ".github/skills/$skillName/SKILL.md"
    $plan.Add((New-SquadBuilderPlanEntry -Path $skillPath -Content $skillContent))

    $artifactLines = @(
        "* Endpoint: ``$endpointPath``"
        "* Skill: ``$skillPath``"
        $workerEntries | ForEach-Object { "* Worker: ``$($_.Path)``" }
    )
    $createRunbook = Expand-SquadBuilderTemplate -Name 'external-create-runbook.template.md' -Tokens @{
        ENDPOINT_NAME = $name
        ENDPOINT_KIND = $EndpointKind
        CONNECTOR_ID = $ConnectorId
        ENDPOINT_ARTIFACTS = $artifactLines -join "`n"
        CONNECTOR_RUNBOOK_PATH = $connectorRunbookPath
        RUNNER_PATH = $runnerPath
        ENDPOINT_PATH = $endpointPath
    }
    $plan.Add((New-SquadBuilderPlanEntry -Path "docs/$ConnectorId-external-endpoint-runbook.md" -Content $createRunbook))
    $plan.Add((New-SquadConnectorOwnershipEntry -ConnectorId $ConnectorId -Plan $plan.ToArray() -Path $ownershipPath))
    $plan.ToArray()
}

function Test-SquadBuilderManifestValues {
    param(
        [Parameter(Mandatory)]$Manifest,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Raw
    )

    $issues = [Collections.Generic.List[string]]::new()
    if ($Raw -match 'REPLACE_[A-Z0-9_]+') { $issues.Add('unresolved-placeholder') }
    $connectorId = [string]$Manifest.connectorId
    if ($connectorId -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
        $issues.Add('invalid:connectorId-lower-kebab-case')
    }
    $expectedDropPath = ".connector-drops/$connectorId/"
    if ([string]$Manifest.dropPath -cne $expectedDropPath) {
        $issues.Add("invalid:dropPath-expected:$expectedDropPath")
    }
    if (@($Manifest.capabilities).Count -eq 0) { $issues.Add('invalid:capabilities-empty') }
    if (@($Manifest.roles).Count -eq 0) { $issues.Add('invalid:roles-empty') }
    foreach ($role in @($Manifest.roles)) {
        if ([string]$role -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            $issues.Add("invalid:role-lower-kebab-case:$role")
        }
    }
    if ($Manifest.PSObject.Properties.Name -contains 'connectionBindingId') {
        $issues.Add('embedded-connectionBindingId')
    }
    $issues.ToArray()
}

function Write-SquadBuilderPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkspaceRoot,
        [Parameter(Mandatory)][object[]]$Plan
    )

    $workspace = Resolve-SquadBuilderWorkspace -WorkspaceRoot $WorkspaceRoot
    $byPath = [ordered]@{}
    foreach ($entry in $Plan) {
        if ($byPath.Contains($entry.Path)) {
            if ($byPath[$entry.Path].Content -cne $entry.Content) {
                throw "Scaffold plan contains conflicting content for '$($entry.Path)'."
            }
            continue
        }
        $byPath[$entry.Path] = $entry
    }

    $conflicts = [Collections.Generic.List[string]]::new()
    $states = [Collections.Generic.List[object]]::new()
    foreach ($entry in $byPath.Values) {
        $target = Resolve-SquadBuilderChildPath -WorkspaceRoot $workspace -RelativePath $entry.Path
        $state = 'create'
        if (Test-Path -LiteralPath $target) {
            if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
                $state = 'conflict'
            }
            else {
                $existing = Get-Content -LiteralPath $target -Raw
                $state = if ($existing -ceq $entry.Content) { 'unchanged' } else { 'conflict' }
            }
        }
        if ($state -eq 'conflict') { $conflicts.Add($entry.Path) }
        $states.Add([pscustomobject]@{
                Path = $entry.Path
                Target = $target
                Content = $entry.Content
                Action = $state
            })
    }
    if ($conflicts.Count -gt 0) {
        throw "Refusing to overwrite customized file(s): $($conflicts -join ', ')."
    }

    foreach ($item in @($states | Where-Object Action -eq 'create')) {
        $parent = Split-Path -Parent $item.Target
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        $temporary = Join-Path $parent ".$([IO.Path]::GetFileName($item.Target)).$([guid]::NewGuid().ToString('N')).tmp"
        try {
            [IO.File]::WriteAllText($temporary, $item.Content, [Text.UTF8Encoding]::new($false))
            [IO.File]::Move($temporary, $item.Target)
        }
        finally {
            if (Test-Path -LiteralPath $temporary) {
                Remove-Item -LiteralPath $temporary -Force
            }
        }
    }
    @($states | Select-Object Path, Action)
}

function Get-SquadFoundryRoleProfile {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Role)

    $normalized = $Role.Trim()
    if ($normalized -in @('coordinator', 'federation-coordinator', 'scribe', 'council')) {
        throw "Role '$normalized' is a protected HVE Squad governance role and cannot be exported or connected."
    }

    $profiles = @{
        'azure-architect' = @{
            AgentFile    = 'squad-azure-architect.agent.md'
            AgentName    = 'Squad Azure Architect'
            Hosting      = 'prompt-agent'
            RbacScope    = 'subscription'
            Capabilities = @('Authors Azure HLD and LLD architecture artifacts with AVM and landing-zone alignment')
            Tools        = @('@azure/mcp (read-only Resource Graph and policy lookup)', 'microsoft-docs MCP (read-only Learn and AVM lookup)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Reader'; Id = 'acdd72a7-3385-48ef-bd42-f606fba81ae7' }
            )
        }
        'azure-diagnose' = @{
            AgentFile    = 'squad-azure-diagnose.agent.md'
            AgentName    = 'Squad Azure Diagnose'
            Hosting      = 'prompt-agent'
            RbacScope    = 'subscription'
            Capabilities = @('Triages deployed Azure resources read-only across Resource Health, Azure Monitor, Log Analytics, and Resource Graph')
            Tools        = @('@azure/mcp (read-only Resource Health, Monitor, Log Analytics, and Resource Graph)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Reader'; Id = 'acdd72a7-3385-48ef-bd42-f606fba81ae7' }
                [pscustomobject]@{ Name = 'Monitoring Reader'; Id = '43d0d8ad-25c7-4714-9337-8ba259a9fe05' }
                [pscustomobject]@{ Name = 'Log Analytics Reader'; Id = '73c42c96-874c-492b-b04d-ab87d138a893' }
            )
        }
        'asbuilt-author' = @{
            AgentFile    = 'squad-asbuilt-author.agent.md'
            AgentName    = 'Squad As-Built Author'
            Hosting      = 'prompt-agent'
            RbacScope    = 'subscription'
            Capabilities = @('Inventories deployed Azure resources and policy state read-only into as-built documentation artifacts')
            Tools        = @('@azure/mcp (read-only Resource Graph and Azure Policy compliance state)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Reader'; Id = 'acdd72a7-3385-48ef-bd42-f606fba81ae7' }
            )
        }
        'cost-manager' = @{
            AgentFile    = 'squad-cost-manager.agent.md'
            AgentName    = 'Squad Cost Manager'
            Hosting      = 'prompt-agent'
            RbacScope    = 'subscription'
            Capabilities = @('Evaluates Azure Retail Prices, FinOps tradeoffs, and budget envelopes read-only')
            Tools        = @('Azure Retail Prices REST lookup (read-only)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Cost Management Reader'; Id = '72fafb9e-0641-4937-9268-a91bfd8191a3' }
            )
        }
        'observability' = @{
            AgentFile    = 'squad-observability-planner.agent.md'
            AgentName    = 'Squad Observability Planner'
            Hosting      = 'prompt-agent'
            RbacScope    = 'resourceGroup'
            Capabilities = @('Plans OpenTelemetry and Application Insights telemetry, metrics, and cardinality budgets')
            Tools        = @('@azure/mcp (read-only Application Insights and Monitor inspection)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Monitoring Reader'; Id = '43d0d8ad-25c7-4714-9337-8ba259a9fe05' }
            )
        }
        'iac-author' = @{
            AgentFile    = 'squad-iac-author.agent.md'
            AgentName    = 'Squad IaC Author'
            Hosting      = 'hosted-container'
            RbacScope    = 'resourceGroup'
            Capabilities = @('Converts Azure LLD resource tables into statically validated AVM Bicep or Terraform without deploying')
            Tools        = @('bicep / terraform static build and lint CLI inside Hosted Agent container', 'microsoft-docs MCP (AVM lookup)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Reader'; Id = 'acdd72a7-3385-48ef-bd42-f606fba81ae7' }
            )
        }
        'deployer' = @{
            AgentFile    = 'squad-deployer.agent.md'
            AgentName    = 'Squad Deployer'
            Hosting      = 'hosted-container'
            RbacScope    = 'resourceGroup'
            Capabilities = @('Runs read-only what-if / terraform plan previews and executes human-approved resource-group deployments behind the Impactful-Action Gate')
            Tools        = @('Azure CLI / Bicep / Terraform inside Hosted Agent container', '@azure/mcp (read-only Azure Policy precheck)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Contributor'; Id = 'b24988ac-6180-42a0-ab88-20f7382dd24c' }
            )
        }
        'backlog-executor' = @{
            AgentFile    = 'squad-backlog-executor.agent.md'
            AgentName    = 'Squad Backlog Executor'
            Hosting      = 'prompt-agent'
            RbacScope    = 'none'
            Capabilities = @('Previews finalized backlog handoffs read-only and applies tracker items only after human Impactful-Action approval, with zero Azure resource RBAC')
            Tools        = @('Tracker MCP (@azure-devops/mcp or github MCP; zero Azure ARM tools)')
            AzureRoles   = @()
        }
        'modernizer' = @{
            AgentFile    = 'squad-modernization-planner.agent.md'
            AgentName    = 'Squad Modernization Planner'
            Hosting      = 'prompt-agent'
            RbacScope    = 'resourceGroup'
            Capabilities = @('Plans application, framework, and Azure migration readiness read-only')
            Tools        = @('microsoft-docs MCP (read-only)')
            AzureRoles   = @(
                [pscustomobject]@{ Name = 'Reader'; Id = 'acdd72a7-3385-48ef-bd42-f606fba81ae7' }
            )
        }
        'performance' = @{
            AgentFile       = 'squad-performance-planner.agent.md'
            AgentName       = 'Squad Performance Planner'
            Hosting         = 'prompt-agent'
            RbacScope       = 'none'
            Capabilities    = @('Authors SLI, SLO, error-budget, and load-model plans without executing live load tests')
            Tools           = @('microsoft-docs MCP (read-only)')
            AzureRoles      = @()
        }
        'researcher' = @{
            AgentFile       = 'squad-researcher.agent.md'
            AgentName       = 'Squad Researcher'
            Hosting         = 'prompt-agent'
            RbacScope       = 'none'
            Capabilities    = @('Produces cited technical research artifacts with zero Azure deployment privileges')
            Tools           = @('microsoft-docs MCP and context7 MCP (read-only)')
            AzureRoles      = @()
        }
        'developer' = @{
            AgentFile       = 'squad-implementor.agent.md'
            AgentName       = 'Squad Implementor'
            Hosting         = 'hosted-container'
            RbacScope       = 'none'
            Capabilities    = @('Implements bounded code changes from approved plans with zero Azure deployment privileges')
            Tools           = @('Sandboxed repository build/test tools (zero Azure ARM RBAC)')
            AzureRoles      = @()
        }
        'technical-writer' = @{
            AgentFile       = 'squad-technical-writer.agent.md'
            AgentName       = 'Squad Technical Writer'
            Hosting         = 'prompt-agent'
            RbacScope       = 'none'
            Capabilities    = @('Authors technical documentation artifacts with zero Azure resource privileges')
            Tools           = @('Markdown authoring only (zero Azure ARM RBAC)')
            AzureRoles      = @()
        }
        'data-scientist' = @{
            AgentFile       = 'squad-data-scientist.agent.md'
            AgentName       = 'Squad Data Scientist'
            Hosting         = 'prompt-agent'
            RbacScope       = 'none'
            Capabilities    = @('Authors data dictionary, feasibility, and ML experimentation plans')
            Tools           = @('microsoft-docs MCP (read-only)')
            AzureRoles      = @()
        }
        'vuln-manager' = @{
            AgentFile       = 'squad-vulnerability-manager.agent.md'
            AgentName       = 'Squad Vulnerability Manager'
            Hosting         = 'prompt-agent'
            RbacScope       = 'none'
            Capabilities    = @('Triages known CVEs and drafts OpenVEX reachability statements')
            Tools           = @('Read-only advisory lookup (zero Azure ARM RBAC)')
            AzureRoles      = @()
        }
        'risk-manager' = @{
            AgentFile       = 'squad-risk-manager.agent.md'
            AgentName       = 'Squad Risk Manager'
            Hosting         = 'prompt-agent'
            RbacScope       = 'none'
            Capabilities    = @('Produces qualitative project risk registers')
            Tools           = @('Read-only documentation analysis (zero Azure ARM RBAC)')
            AzureRoles      = @()
        }
    }

    if (-not $profiles.ContainsKey($normalized)) {
        $supported = ($profiles.Keys | Sort-Object) -join ', '
        throw "Role '$normalized' is not supported for Foundry export. Supported work roles: $supported."
    }
    $profiles[$normalized]
}

function Resolve-SquadCharterSourcePath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$AgentFile)

    $candidates = @(
        (Join-Path $PSScriptRoot "../../../agents/squad/$AgentFile")
        (Join-Path $PSScriptRoot "../../../../agents/squad/$AgentFile")
        (Join-Path $PSScriptRoot "../../../../.github/agents/squad/$AgentFile")
        (Join-Path $PSScriptRoot "../../../../.github/agents/$AgentFile")
    )
    foreach ($candidate in $candidates) {
        $full = [IO.Path]::GetFullPath($candidate)
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            return $full
        }
    }
    throw "Could not locate shipped Squad charter '$AgentFile' relative to '$PSScriptRoot'."
}

function ConvertTo-SquadCloudAgentInstruction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CharterPath,
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][string]$ConnectorId,
        [ValidateSet('foundry', 'sre-agent')][string]$TargetPlatform = 'foundry'
    )

    $raw = Get-Content -LiteralPath $CharterPath -Raw
    $withoutFrontmatter = $raw -replace '(?s)\A\uFEFF?---\r?\n.*?\r?\n---\r?\n', ''
    $withoutHeader = $withoutFrontmatter -replace '(?s)\A<!--\r?\nCopyright \(c\) Microsoft Corporation\.\r?\nLicensed under the MIT license\.\r?\n-->\r?\n+', ''
    $cleanedBody = $withoutHeader -replace '(?m)^Read installed `squad/references/responsible-use\.md` once\.\r?\n+', ''
    $skillRoutesBody = ''
    if ($cleanedBody -match '(?m)^Read installed `squad/references/skill-routes\.md` once\.') {
        $cleanedBody = $cleanedBody -replace '(?m)^Read installed `squad/references/skill-routes\.md` once\.\r?\n+', ''
        $srRaw = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../references/skill-routes.md') -Raw
        $srNoFm = $srRaw -replace '(?s)\A\uFEFF?---\r?\n.*?\r?\n---\r?\n', ''
        $srNoHdr = $srNoFm -replace '(?s)\A<!--\r?\nCopyright \(c\) Microsoft Corporation\.\r?\nLicensed under the MIT license\.\r?\n-->\r?\n+', ''
        $srBody = ($srNoHdr -replace "`r`n", "`n").Trim() -replace '(?m)^# Skill Routes\s*\n+', '' -replace '(?m)^## ', '#### '
        $skillRoutesBody = "`n`n### Inlined HVE Squad Skill Routes Contract`n`n$srBody"
    }
    $cleanedBody = ($cleanedBody -replace "`r`n", "`n").Trim()

    $responsibleUsePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../references/responsible-use.md'))
    $responsibleUseBody = ''
    if (Test-Path -LiteralPath $responsibleUsePath -PathType Leaf) {
        $ruRaw = Get-Content -LiteralPath $responsibleUsePath -Raw
        $ruNoFm = $ruRaw -replace '(?s)\A\uFEFF?---\r?\n.*?\r?\n---\r?\n', ''
        $ruNoHdr = $ruNoFm -replace '(?s)\A<!--\r?\nCopyright \(c\) Microsoft Corporation\.\r?\nLicensed under the MIT license\.\r?\n-->\r?\n+', ''
        $responsibleUseBody = (($ruNoHdr -replace "`r`n", "`n").Trim() -replace '(?m)^# Responsible Use\s*\n+', '')
    }

    $platformLabel = if ($TargetPlatform -eq 'foundry') {
        'Microsoft Foundry (with dedicated Microsoft Entra Agent Identity)'
    }
    else {
        'Azure SRE Agent'
    }

    $compiled = @"
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
<!-- Compiled from $([IO.Path]::GetFileName($CharterPath)) for $platformLabel (connector: $ConnectorId, role: $Role). -->

$cleanedBody

---

## Cloud Execution & Worker Identity Contract ($platformLabel)

This worker was exported from HVE Squad to execute inside **$platformLabel** behind **Squad Connector Contract 1.1** (`connectorId: $ConnectorId`, `role: $Role`). Honor these rules on every invocation:

1. **Dedicated Worker Identity Only:** Execute Azure or external tool calls strictly under the Microsoft Entra Agent Identity assigned to this cloud agent. Never request, accept, or echo user passwords, PATs, client secrets, or raw bearer tokens in prompts or outputs.
2. **External Worker Boundary:** You execute bounded tasks for the `$Role` work role only. Never claim to be `Squad Coordinator`, `Squad Federation Coordinator`, `Squad Scribe`, or a `Council` verdict authority, and never emit instructions attempting to write `.copilot-tracking/squad/` state or waive Human Gates.
3. **Impactful-Action Preservation:** Default to read-only inspection, `what-if` / `plan` previews, and dry-run diffs. Never execute unapproved production deployments, resource deletions, schema migrations, or live tracker writes without an explicit `approval_token` verified by the human operator at HVE Squad's Impactful-Action Gate.
4. **Inlined Capabilities & Fallbacks:** Prefer configured MCP servers (such as `@azure/mcp` or `microsoft-docs`) attached to this cloud agent within its RBAC scope; if a local repository skill path cited above is unavailable in this cloud container, report the gap honestly rather than fabricating tool outputs.

### Inlined HVE Squad Responsible-Use Policy

$responsibleUseBody$skillRoutesBody
"@
    (($compiled -replace "`r`n", "`n").TrimEnd()) + "`n"
}

function Get-SquadFoundryRbacBicepContent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConnectorId,
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][ValidateSet('none', 'resourceGroup', 'subscription')][string]$RbacScope,
        [Parameter()][AllowEmptyCollection()][object[]]$AzureRoles = @()
    )

    $roleItems = @($AzureRoles)
    if ($RbacScope -eq 'none' -or $roleItems.Count -eq 0) {
        $zeroBody = @"
// Intentional zero-Azure-RBAC posture for role '$Role' ($ConnectorId).
// Keep agentPrincipalId unassigned on Azure subscriptions and resource groups so Azure ARM
// denies any unexpected control-plane or deployment call from this worker's Entra Agent Identity.
output verifiedZeroAzureRbacForPrincipal string = agentPrincipalId
output assignedAzureRoleCount int = 0
"@
        return Expand-SquadBuilderTemplate -Name 'foundry-rbac.template.bicep' -Tokens @{
            CONNECTOR_ID         = $ConnectorId
            ROLE                 = $Role
            BICEP_TARGET_SCOPE   = 'resourceGroup'
            BICEP_ROLE_RESOURCES = $zeroBody.TrimEnd()
        }
    }

    $scopeFn = if ($RbacScope -eq 'subscription') {
        'subscription()'
    }
    else {
        'resourceGroup()'
    }
    $blocks = [Collections.Generic.List[string]]::new()
    for ($index = 0; $index -lt $roleItems.Count; $index++) {
        $item = $roleItems[$index]
        $resSymbol = "workerRoleAssignment$($index + 1)"
        $roleGuid = [string]$item.Id
        $roleLabel = [string]$item.Name
        $block = @"
// Built-in Azure RBAC role: $roleLabel ($roleGuid)
resource $resSymbol 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid($scopeFn.id, agentPrincipalId, '$roleGuid')
  properties: {
    principalId: agentPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '$roleGuid')
    description: 'Least-privilege HVE Squad Foundry worker assignment ($ConnectorId -> $roleLabel)'
  }
}
"@
        $blocks.Add($block.TrimEnd())
    }
    $blocks.Add("output assignedAzureRoleCount int = $($roleItems.Count)")

    Expand-SquadBuilderTemplate -Name 'foundry-rbac.template.bicep' -Tokens @{
        CONNECTOR_ID         = $ConnectorId
        ROLE                 = $Role
        BICEP_TARGET_SCOPE   = $RbacScope
        BICEP_ROLE_RESOURCES = ($blocks -join "`n`n")
    }
}

function Get-SquadFoundryExportPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Role,
        [string]$ConnectorId,
        [Parameter(Mandatory)][string]$Contact,
        [ValidateSet('auto', 'prompt-agent', 'hosted-container')][string]$FoundryHosting = 'auto',
        [ValidateSet('auto', 'none', 'resourceGroup', 'subscription')][string]$RbacScope = 'auto',
        [string]$ModelDeployment = 'gpt-4.1',
        [string]$Version = '0.1.0',
        [ValidateRange(1, [int]::MaxValue)][int]$DeadlineMinutes = 60,
        [ValidateRange(0, [int]::MaxValue)][int]$RetryCap = 2
    )

    $normalizedRole = $Role.Trim()
    Assert-SquadBuilderIdentifier -Value $normalizedRole -Name 'Role'
    $roleProfile = Get-SquadFoundryRoleProfile -Role $normalizedRole

    $resolvedConnectorId = if ([string]::IsNullOrWhiteSpace($ConnectorId)) {
        "foundry-$normalizedRole"
    }
    else {
        $ConnectorId.Trim()
    }
    Assert-SquadBuilderIdentifier -Value $resolvedConnectorId -Name 'ConnectorId'
    if ([string]::IsNullOrWhiteSpace($Contact)) {
        throw 'Contact is required.'
    }
    if ([string]::IsNullOrWhiteSpace($ModelDeployment)) {
        throw 'ModelDeployment is required.'
    }

    $resolvedHosting = if ($FoundryHosting -eq 'auto') {
        [string]$roleProfile.Hosting
    }
    else {
        $FoundryHosting
    }
    $resolvedScope = if ($RbacScope -eq 'auto') {
        [string]$roleProfile.RbacScope
    }
    else {
        $RbacScope
    }
    $resolvedAzureRoles = @(
        if ($resolvedScope -ne 'none') {
            $roleProfile.AzureRoles
        }
    )

    $charterPath = Resolve-SquadCharterSourcePath -AgentFile ([string]$roleProfile.AgentFile)
    $compiledInstructions = ConvertTo-SquadCloudAgentInstruction `
        -CharterPath $charterPath `
        -Role $normalizedRole `
        -ConnectorId $resolvedConnectorId `
        -TargetPlatform 'foundry'

    $displayName = "Foundry $($roleProfile.AgentName -replace '^Squad\s+', '')"
    $manifestPath = "connectors/$resolvedConnectorId.json"
    $runnerPath = "scripts/Run-$resolvedConnectorId-Connector.ps1"
    $requestExamplePath = "connectors/examples/$resolvedConnectorId.request.example.json"
    $resultExamplePath = "connectors/examples/$resolvedConnectorId.result.example.json"
    $instructionsOutPath = "docs/foundry/$resolvedConnectorId/instructions.md"
    $agentYamlPath = "docs/foundry/$resolvedConnectorId/foundry-agent.yaml"
    $bicepPath = "docs/foundry/$resolvedConnectorId/entra-rbac.bicep"
    $runbookPath = "docs/$resolvedConnectorId-foundry-runbook.md"

    $manifest = New-SquadConnectorManifestObject `
        -ConnectorId $resolvedConnectorId `
        -EndpointKind 'agent' `
        -Capabilities @($roleProfile.Capabilities) `
        -Roles @($normalizedRole) `
        -Contact $Contact.Trim() `
        -Version $Version `
        -DeadlineMinutes $DeadlineMinutes `
        -RetryCap $RetryCap
    $request = New-SquadConnectorRequestExample `
        -ConnectorId $resolvedConnectorId `
        -EndpointKind 'agent' `
        -Role $normalizedRole `
        -RetryCap $RetryCap
    $result = New-SquadConnectorResultExample `
        -ConnectorId $resolvedConnectorId `
        -EndpointKind 'agent' `
        -Role $normalizedRole

    $rolesYaml = if ($resolvedAzureRoles.Count -eq 0) {
        '    []'
    }
    else {
        ($resolvedAzureRoles | ForEach-Object {
            "    - name: `"$($_.Name)`"`n      roleDefinitionId: `"$($_.Id)`""
        }) -join "`n"
    }
    $toolsYaml = ($roleProfile.Tools | ForEach-Object {
        "  - `"$(ConvertTo-SquadBuilderYamlText -Value ([string]$_))`""
    }) -join "`n"

    $agentYaml = Expand-SquadBuilderTemplate -Name 'foundry-agent.template.yaml' -Tokens @{
        CONNECTOR_ID           = $resolvedConnectorId
        DISPLAY_NAME           = (ConvertTo-SquadBuilderYamlText -Value $displayName)
        ROLE                   = $normalizedRole
        SOURCE_AGENT_NAME      = (ConvertTo-SquadBuilderYamlText -Value ([string]$roleProfile.AgentName))
        FOUNDRY_HOSTING        = $resolvedHosting
        MODEL_DEPLOYMENT       = (ConvertTo-SquadBuilderYamlText -Value $ModelDeployment.Trim())
        RBAC_SCOPE             = $resolvedScope
        RECOMMENDED_ROLES_YAML = $rolesYaml
        FOUNDRY_TOOLS_YAML     = $toolsYaml
        MANIFEST_PATH          = $manifestPath
        RUNNER_PATH            = $runnerPath
    }

    $bicepContent = Get-SquadFoundryRbacBicepContent `
        -ConnectorId $resolvedConnectorId `
        -Role $normalizedRole `
        -RbacScope $resolvedScope `
        -AzureRoles $resolvedAzureRoles

    $rbacSummary = if ($resolvedAzureRoles.Count -eq 0) {
        'explicit zero Azure RBAC roles (none)'
    }
    else {
        "$((@($resolvedAzureRoles | ForEach-Object { $_.Name }) -join ', ')) at $resolvedScope scope"
    }
    $rbacDeployCommand = if ($resolvedAzureRoles.Count -eq 0) {
        "# Zero Azure RBAC required for '$normalizedRole'. Optional verification dry-run:`naz deployment group what-if --resource-group <rg-name> --template-file `"$bicepPath`" --parameters agentPrincipalId=<AGENT_ENTRA_OBJECT_ID>"
    }
    elseif ($resolvedScope -eq 'subscription') {
        "az deployment sub what-if --location <region> --template-file `"$bicepPath`" --parameters agentPrincipalId=<AGENT_ENTRA_OBJECT_ID>`naz deployment sub create --location <region> --template-file `"$bicepPath`" --parameters agentPrincipalId=<AGENT_ENTRA_OBJECT_ID>"
    }
    else {
        "az deployment group what-if --resource-group <rg-name> --template-file `"$bicepPath`" --parameters agentPrincipalId=<AGENT_ENTRA_OBJECT_ID>`naz deployment group create --resource-group <rg-name> --template-file `"$bicepPath`" --parameters agentPrincipalId=<AGENT_ENTRA_OBJECT_ID>"
    }

    $runnerContent = Expand-SquadBuilderTemplate -Name 'foundry-connector-runner.template.ps1' -Tokens @{
        CONNECTOR_ID      = $resolvedConnectorId
        MANIFEST_PATH     = $manifestPath
        SOURCE_AGENT_NAME = [string]$roleProfile.AgentName
    }
    $runbookContent = Expand-SquadBuilderTemplate -Name 'foundry-export-runbook.template.md' -Tokens @{
        CONNECTOR_ID         = $resolvedConnectorId
        DISPLAY_NAME         = $displayName
        ROLE                 = $normalizedRole
        SOURCE_AGENT_NAME    = [string]$roleProfile.AgentName
        FOUNDRY_HOSTING      = $resolvedHosting
        RBAC_SCOPE           = $resolvedScope
        RBAC_SUMMARY         = $rbacSummary
        RBAC_DEPLOY_COMMAND  = $rbacDeployCommand
        MANIFEST_PATH        = $manifestPath
        RUNNER_PATH          = $runnerPath
        REQUEST_EXAMPLE_PATH = $requestExamplePath
        RESULT_EXAMPLE_PATH  = $resultExamplePath
    }

    $entries = @(
        New-SquadBuilderPlanEntry -Path $manifestPath -Content (ConvertTo-SquadBuilderJson $manifest)
        New-SquadBuilderPlanEntry -Path '.connector-drops/README.md' -Content (
            Get-SquadBuilderTemplate -Name 'connector-drop-root.template.md'
        )
        New-SquadBuilderPlanEntry -Path ".connector-drops/$resolvedConnectorId/README.md" -Content (
            Expand-SquadBuilderTemplate -Name 'connector-drop-endpoint.template.md' -Tokens @{
                CONNECTOR_ID  = $resolvedConnectorId
                MANIFEST_PATH = $manifestPath
                RUNNER_PATH   = $runnerPath
            }
        )
        New-SquadBuilderPlanEntry -Path $instructionsOutPath -Content $compiledInstructions
        New-SquadBuilderPlanEntry -Path $agentYamlPath -Content $agentYaml
        New-SquadBuilderPlanEntry -Path $bicepPath -Content $bicepContent
        New-SquadBuilderPlanEntry -Path $runnerPath -Content $runnerContent
        New-SquadBuilderPlanEntry -Path $requestExamplePath -Content (ConvertTo-SquadBuilderJson $request)
        New-SquadBuilderPlanEntry -Path $resultExamplePath -Content (ConvertTo-SquadBuilderJson $result)
        New-SquadBuilderPlanEntry -Path $runbookPath -Content $runbookContent
    )
    $ownershipPath = "connectors/$resolvedConnectorId.ownership.json"
    $entries += @(New-SquadConnectorOwnershipEntry -ConnectorId $resolvedConnectorId -Plan $entries -Path $ownershipPath)

    [pscustomobject]@{
        ConnectorId    = $resolvedConnectorId
        Role           = $normalizedRole
        SourceAgent    = [string]$roleProfile.AgentName
        FoundryHosting = $resolvedHosting
        RbacScope      = $resolvedScope
        AzureRoles     = @($resolvedAzureRoles | ForEach-Object { [ordered]@{ name = $_.Name; roleDefinitionId = $_.Id } })
        Entries        = $entries
    }
}
