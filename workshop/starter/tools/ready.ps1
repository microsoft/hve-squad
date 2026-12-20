# Northwind workshop readiness check (Windows PowerShell 5.1 or PowerShell 7+).
# Run from the workshop folder:  powershell -ExecutionPolicy Bypass -File tools\ready.ps1
# It only reads versions, then initializes Git for this folder if needed. It installs nothing.

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

$results = New-Object System.Collections.Generic.List[object]
function Add-Result($tool, $neededFor, $status, $detail) {
    $results.Add([pscustomobject]@{ Tool = $tool; NeededFor = $neededFor; Status = $status; Detail = $detail })
}
function Get-FirstLine($command, [string[]]$arguments) {
    try {
        $output = @(& $command @arguments 2>&1)
        if ($LASTEXITCODE -eq 0 -and $output.Count -gt 0) { return ([string]$output[0]).Trim() }
    } catch { }
    return $null
}

Write-Host ''
Write-Host 'Northwind workshop - readiness check' -ForegroundColor Cyan
Write-Host "Folder: $root"
Write-Host ''

if (-not (Test-Path -LiteralPath (Join-Path $root 'knowledge-docs\business-case.md'))) {
    Write-Host 'This does not look like the workshop folder (knowledge-docs\business-case.md is missing).' -ForegroundColor Red
    Write-Host 'Open a terminal in the folder you saved from the guide and run the script again.'
    exit 1
}

# Git - required for every part
$git = Get-FirstLine 'git' @('--version')
if ($git) { Add-Result 'Git' 'All parts' 'OK' $git }
else { Add-Result 'Git' 'All parts' 'MISSING' 'Install: winget install --id Git.Git -e' }

# GitHub Copilot CLI - required only if you use the CLI client (the App and VS Code are checked in the guide)
$copilot = Get-FirstLine 'copilot' @('--version')
if ($copilot) {
    Add-Result 'GitHub Copilot CLI' 'CLI client only' 'OK' $copilot
    $pluginOutput = @(& copilot plugin list 2>&1)
    $pluginExitCode = $LASTEXITCODE
    $plugins = $pluginOutput | Out-String
    $squadId = '(?<![\w-])hve-squad@hve-squad(?=\s|$)'
    $squadMatch = [regex]::Match($plugins, $squadId + '\s*\(v?(\d+\.\d+\.\d+)\)')
    if ($pluginExitCode -ne 0) {
        Add-Result 'HVE Squad plugin' 'CLI client only' 'CHECK FAILED' 'copilot plugin list failed. Run it in this terminal and resolve the error.'
    } elseif ($plugins -match '(?<![\w-])(?:hve-squad|hve-squad-hve-core)@hve-squad-plugin(?=\s|$)') {
        Add-Result 'HVE Squad plugin' 'CLI client only' 'LEGACY' 'Remove the retired two-plugin installation, then install hve-squad@hve-squad. See guide, Part 00, step 3.'
    } elseif ($plugins -match $squadId) {
        if (-not $squadMatch.Success) {
            Add-Result 'HVE Squad plugin' 'CLI client only' 'UNVERIFIED' 'Could not read the hve-squad version. Check copilot plugin list; see guide, Part 00, step 3.'
        } elseif ($squadMatch.Groups[1].Value -ne '{{HVE_SQUAD_VERSION}}') {
            Add-Result 'HVE Squad plugin' 'CLI client only' 'WRONG VERSION' "hve-squad v$($squadMatch.Groups[1].Value) - the guide is built for {{HVE_SQUAD_VERSION}}. Update from microsoft/hve-squad#plugin (replace Peter-N91/hve-squad#plugin if older): see guide, Part 00, step 3"
        } else {
            Add-Result 'HVE Squad plugin' 'CLI client only' 'OK' 'hve-squad@hve-squad v{{HVE_SQUAD_VERSION}} installed (HVE Core bundled)'
        }
    }
    else { Add-Result 'HVE Squad plugin' 'CLI client only' 'MISSING' 'Install hve-squad@hve-squad from microsoft/hve-squad#plugin. See guide, Part 00, step 3.' }
} else {
    Add-Result 'GitHub Copilot CLI' 'CLI client only' 'NOT FOUND' 'Skip if you use the Copilot App or VS Code. Install: winget install GitHub.Copilot'
}
if ($PSVersionTable.PSVersion.Major -ge 7) {
    Add-Result 'PowerShell 7+' 'All parts' 'OK' "pwsh $($PSVersionTable.PSVersion)"
} else {
    $pwsh = Get-FirstLine 'pwsh' @('--version')
    if ($pwsh) { Add-Result 'PowerShell 7+' 'All parts' 'OK' $pwsh }
    else { Add-Result 'PowerShell 7+' 'All parts' 'MISSING' 'The Scribe ledger and model routing need it: winget install --id Microsoft.PowerShell -e' }
}

# .NET 10 SDK - .NET track (Part 06)
$sdks = (& dotnet --list-sdks 2>$null | Out-String)
if ($sdks -match '(?m)^10\.') { Add-Result '.NET 10 SDK' '.NET track' 'OK' (($sdks -split "`n" | Where-Object { $_ -match '^10\.' } | Select-Object -Last 1).Trim()) }
else { Add-Result '.NET 10 SDK' '.NET track' 'MISSING' 'Install: winget install --id Microsoft.DotNet.SDK.10 -e' }

# Azure CLI with Bicep - Azure track (Part 05; local validation only, no sign-in needed)
$az = $null
try {
    $azJson = @(& az version -o json 2>$null)
    if ($LASTEXITCODE -eq 0) { $az = (($azJson -join "`n") | ConvertFrom-Json).'azure-cli' }
} catch { }
if ($az) {
    Add-Result 'Azure CLI' 'Azure track' 'OK' "azure-cli $az"
    $bicep = $null
    try {
        $bicepOut = @(& az bicep version 2>$null)
        if ($LASTEXITCODE -eq 0) { $bicep = $bicepOut | Where-Object { $_ -match 'Bicep CLI version' } | Select-Object -First 1 }
    } catch { }
    if ($bicep) { Add-Result 'Bicep' 'Azure track' 'OK' $bicep }
    else { Add-Result 'Bicep' 'Azure track' 'MISSING' 'Run: az bicep install' }
} else {
    Add-Result 'Azure CLI' 'Azure track' 'OPTIONAL' 'Install: winget install --id Microsoft.AzureCLI -e'
}

# Python/pip and Graphviz - Azure track (Part 05). The guide uses a temporary pip venv, not uv.
$py = Get-FirstLine 'py' @('-3', '--version')
if ($py) {
    Add-Result 'Python 3' 'Azure track' 'OK' $py
    $pip = Get-FirstLine 'py' @('-3', '-m', 'pip', '--version')
    if ($pip) { Add-Result 'pip' 'Azure track' 'OK' $pip }
    else { Add-Result 'pip' 'Azure track' 'MISSING' 'Run: py -3 -m ensurepip --upgrade' }
} else {
    $python = Get-FirstLine 'python' @('--version')
    if ($python) {
        Add-Result 'Python 3' 'Azure track' 'OK' $python
        $pip = Get-FirstLine 'python' @('-m', 'pip', '--version')
        if ($pip) { Add-Result 'pip' 'Azure track' 'OK' $pip }
        else { Add-Result 'pip' 'Azure track' 'MISSING' 'Run: python -m ensurepip --upgrade' }
    } else {
        Add-Result 'Python 3' 'Azure track' 'MISSING' 'Install: winget install --id Python.Python.3.12 -e, then open a new terminal'
    }
}
$dot = Get-FirstLine 'dot' @('-V')
if ($dot) { Add-Result 'Graphviz' 'Azure track' 'OK' $dot }
elseif (Test-Path -LiteralPath 'C:\Program Files\Graphviz\bin\dot.exe') { Add-Result 'Graphviz' 'Azure track' 'NOT ON PATH' "winget does not add it. Run: [Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'User') + ';C:\Program Files\Graphviz\bin', 'User'), then restart the terminal and your Copilot client" }
else { Add-Result 'Graphviz' 'Azure track' 'MISSING' 'Install (elevated): winget install --id Graphviz.Graphviz -e, then run this check again' }

# APM CLI - repository-local fallback or consented external pack resources (Parts 05-07)
$apm = Get-FirstLine 'apm' @('--version')
if ($apm) {
    if ($apm -match '(?<![\d.])1\.0\.0(?![\d.+-])') { Add-Result 'APM CLI' 'Pack skills / APM' 'OK' $apm }
    else { Add-Result 'APM CLI' 'Pack skills / APM' 'WRONG VERSION' "$apm - the workshop needs exactly 1.0.0 for optional pack skills or APM fallback" }
} else {
    Add-Result 'APM CLI' 'Pack skills / APM' 'NOT FOUND' 'Only for optional pack skills/Alternates (azure-cloud, dotnet, power-platform) or the APM fallback. The plugin and bundled roles do not need it.'
}

$results | Format-Table -AutoSize -Wrap

# Prepare Git for this folder. The .NET track compares the tests with the tag "starter".
function Invoke-StarterCommit {
    $identity = @('-c', 'commit.gpgsign=false')
    if (-not (git config user.email)) { $identity += @('-c', 'user.name=Northwind Workshop', '-c', 'user.email=workshop@northwind.example') }
    git -c core.safecrlf=false add -A 2>&1 | Out-Null
    git @identity commit -q -m "Northwind workshop starter" 2>&1 | Out-Null
    return ($LASTEXITCODE -eq 0)
}
if ($git) {
    $isRepo = Test-Path -LiteralPath (Join-Path $root '.git')
    if (-not $isRepo) { git init -b main | Out-Null }
    git rev-parse -q --verify HEAD 2>$null | Out-Null
    $hasCommit = ($LASTEXITCODE -eq 0)
    git rev-parse -q --verify refs/tags/starter 2>$null | Out-Null
    $hasTag = ($LASTEXITCODE -eq 0)
    if ($hasTag) {
        Write-Host 'Git: repository ready, tag "starter" present. Nothing changed.' -ForegroundColor Green
    } elseif (-not $hasCommit) {
        if (Invoke-StarterCommit) {
            git tag starter | Out-Null
            Write-Host 'Git: repository created with a first commit of the starter files (tag "starter").' -ForegroundColor Green
        } else {
            Write-Host 'Git: the first commit failed. Fix the error shown by "git commit -m Starter", then run this script again.' -ForegroundColor Yellow
        }
    } else {
        $roots = @(git rev-list --max-parents=0 HEAD)
        if ($roots.Count -eq 1) {
            git tag starter $roots[0] | Out-Null
            Write-Host "Git: tag ""starter"" added to the first commit ($($roots[0].Substring(0,7)))." -ForegroundColor Green
        } else {
            Write-Host 'Git: no tag "starter" yet. Tag the commit that holds the original starter: git tag starter <commit>' -ForegroundColor Yellow
        }
    }
}

Write-Host ''
Write-Host 'Next: open this folder in your Copilot client and follow Part 01 of the guide.' -ForegroundColor Cyan
if (-not $git) { exit 1 }
exit 0
