#Requires -Modules Pester
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# Checks PR/release workflow safeguards and change-fragment policy.
# AI cost: none; validates source files without starting CI or a benchmark campaign.

param(
    [Parameter(Mandatory)]
    [string]$SourceRoot
)

BeforeAll {
    $workflow = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/pr-validation.yml') -Raw
    $script:SyncWorkflow = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/sync-hve-core.yml') -Raw
    $script:Tier0Workflow = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/tier0-conformance.yml') -Raw
    $script:ReleaseWorkflow = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/release.yml') -Raw
    $script:ReleasePrepWorkflow = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/release-prep.yml') -Raw
    $script:LintWorkflow = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/lint-powershell.yml') -Raw
    function Get-WorkflowStepScript([string]$Name) {
        $step = [regex]::Match($workflow, "(?ms)^      - name: $([regex]::Escape($Name))\r?`n.*?(?=^      - name:|\z)").Value
        $body = [regex]::Match($step, '(?ms)^        run: \|\r?\n(?<body>.*?)(?=^ {0,9}\S|\z)').Groups['body'].Value
        if (-not $body) { throw "Missing workflow script: $Name" }
        $body -replace '(?m)^ {10}', ''
    }
    function Get-WorkflowStepBlock([string]$Body, [string]$Name) {
        $step = [regex]::Match($Body, "(?ms)^      - name: $([regex]::Escape($Name))\r?`n.*?(?=^      - name:|\z)").Value
        if (-not $step) { throw "Missing workflow step: $Name" }
        $step
    }
    $compute = (Get-WorkflowStepScript 'Compute diff against base').Replace('/tmp/changed.txt', 'changed.txt')
    $guard = Get-WorkflowStepScript 'Reject an unreviewed hve-core pin move'
    function Invoke-FixtureGit {
        & git @args 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Fixture git failed: $args" }
    }
}

Describe 'CI-01 Release-state checks compare the tested merge parent' {
    It '<Case>' -Skip:($IsWindows -or -not (Get-Command bash -ErrorAction SilentlyContinue)) -ForEach @(
        @{ Case = 'accepts an upstream-only pin update despite a stale event base'; ChangePin = $false; SameRepository = $false; IsBreaking = $false; ExpectedExit = 0 }
        @{ Case = 'rejects a fork PR pin update'; ChangePin = $true; SameRepository = $false; IsBreaking = $false; ExpectedExit = 1 }
        @{ Case = 'accepts a reviewed same-repository pin update'; ChangePin = $true; SameRepository = $true; IsBreaking = $false; ExpectedExit = 0 }
        @{ Case = 'rejects a breaking same-repository pin update'; ChangePin = $true; SameRepository = $true; IsBreaking = $true; ExpectedExit = 1 }
    ) {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repo | Out-Null
        Push-Location $repo
        $oldBase = $env:BASE_SHA
        $oldOutput = $env:GITHUB_OUTPUT
        $oldHeadRepository = $env:HEAD_REPOSITORY
        $oldRepository = $env:REPOSITORY
        $oldRunnerTemp = $env:RUNNER_TEMP
        $oldPath = $env:PATH
        $oldBreaking = $env:HVE_CORE_CAST_IS_BREAKING
        try {
            Invoke-FixtureGit init --quiet --initial-branch=main
            Invoke-FixtureGit config user.email fixture@example.invalid
            Invoke-FixtureGit config user.name Fixture
            Set-Content apm.yml 'microsoft/hve-core/path#aaaaaaaa'
            Invoke-FixtureGit add apm.yml
            Invoke-FixtureGit commit --quiet -m initial
            $env:BASE_SHA = (& git rev-parse HEAD).Trim()
            Invoke-FixtureGit switch --quiet -c candidate
            Set-Content candidate.txt candidate
            Invoke-FixtureGit add candidate.txt
            Invoke-FixtureGit commit --quiet -m candidate
            Invoke-FixtureGit switch --quiet main
            Set-Content apm.yml 'microsoft/hve-core/path#bbbbbbbb'
            Invoke-FixtureGit add apm.yml
            Invoke-FixtureGit commit --quiet -m upstream
            $upstream = (& git rev-parse HEAD).Trim()
            Invoke-FixtureGit merge --quiet --no-ff --no-edit candidate
            if ($ChangePin) {
                Set-Content apm.yml 'microsoft/hve-core/path#cccccccc'
                Invoke-FixtureGit add apm.yml
                Invoke-FixtureGit -c core.editor=true commit --quiet --amend --no-edit
            }
            $env:RUNNER_TEMP = $repo
            $env:HEAD_REPOSITORY = if ($SameRepository) { 'microsoft/hve-squad' } else { 'contributor/hve-squad' }
            $env:REPOSITORY = 'microsoft/hve-squad'
            $env:HVE_CORE_CAST_IS_BREAKING = if ($IsBreaking) { 'true' } else { 'false' }
            $stubDir = Join-Path $repo 'bin'
            New-Item -ItemType Directory -Path $stubDir | Out-Null
            $pwshStub = Join-Path $stubDir 'pwsh'
            [IO.File]::WriteAllText($pwshStub, @'
#!/usr/bin/env bash
set -eu
json_path=
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "-JsonPath" ]]; then
        json_path=$2
        shift 2
    else
        shift
    fi
done
[[ -n "$json_path" ]]
printf '{"isBreaking":%s}\n' "$HVE_CORE_CAST_IS_BREAKING" > "$json_path"
'@, [Text.UTF8Encoding]::new($false))
            & chmod +x $pwshStub
            $env:PATH = "$stubDir$([IO.Path]::PathSeparator)$oldPath"
            $env:GITHUB_OUTPUT = Join-Path $repo 'output.txt'
            $script = Join-Path $repo 'check.sh'
            [IO.File]::WriteAllText($script, "set -eu`n$compute`n$guard", [Text.UTF8Encoding]::new($false))
            $output = & bash $script 2>&1 | Out-String
            $LASTEXITCODE | Should -Be $ExpectedExit -Because $output
            Get-Content $env:GITHUB_OUTPUT | Should -Contain "base_sha=$upstream"
            $changed = Get-Content changed.txt
            $changed | Should -Contain 'candidate.txt'
            if ($ChangePin) {
                $changed | Should -Contain 'apm.yml'
                if (-not $SameRepository) {
                    $output | Should -Match 'Fork pull requests cannot move'
                }
                elseif ($IsBreaking) {
                    $output | Should -Match 'breaking cast delta'
                }
            }
            else {
                $changed | Should -Not -Contain 'apm.yml'
            }
        }

        finally {
            $env:BASE_SHA = $oldBase
            $env:GITHUB_OUTPUT = $oldOutput
            $env:HEAD_REPOSITORY = $oldHeadRepository
            $env:REPOSITORY = $oldRepository
            $env:RUNNER_TEMP = $oldRunnerTemp
            $env:PATH = $oldPath
            $env:HVE_CORE_CAST_IS_BREAKING = $oldBreaking
            Pop-Location
        }
    }
}

Describe 'CI-02 hve-core sync validates before publication' {
    It 'runs candidate Tier 0 after regeneration and before fragment creation or PR proposal' {
        $names = @(
            'Regenerate apm.yml dependencies'
            'Install the APM CLI for candidate conformance'
            'Install Pester for candidate conformance'
            'Validate candidate package before push'
            'Record the pin move'
            'Propose sync pull request'
        )
        $positions = @($names | ForEach-Object { $script:SyncWorkflow.IndexOf("- name: $_") })
        $positions | ForEach-Object { $_ | Should -BeGreaterOrEqual 0 }
        for ($i = 1; $i -lt $positions.Count; $i++) {
            $positions[$i] | Should -BeGreaterThan $positions[$i - 1]
        }

        $validation = Get-WorkflowStepBlock -Body $script:SyncWorkflow -Name 'Validate candidate package before push'
        $validation | Should -Match '(?s)& pwsh .*?Invoke-Tier0Tests\.ps1 `\s*\r?\n\s*-SourceRoot \. -Output Detailed -Shard \$shard'
        $validation | Should -Match '\$shards = @\(''Contracts'', ''Handoff'', ''Lifecycle'', ''Coordinator''\)'
        $validation | Should -Match "steps\.castguard\.outputs\.is_breaking == 'false'"
        $validation | Should -Match "inputs\.dry_run != 'true'"
        $script:SyncWorkflow | Should -Not -Match 'git push origin main'
    }

    It 'keeps dependency pushes on rolling preview and releases only by explicit dispatch' {
        $script:ReleaseWorkflow | Should -Match '(?m)^  workflow_dispatch:\s*$'
        $script:ReleaseWorkflow | Should -Not -Match '(?m)^  push:\s*$'
        $script:ReleasePrepWorkflow | Should -Match 'gh workflow run release\.yml --ref main'
        $script:SyncWorkflow | Should -Match 'refresh the rolling preview'
    }

    It 'retries the exact Pester install shared by PR, sync, and reusable release conformance' {
        foreach ($entry in @(
                @{ Body = $script:Tier0Workflow; Name = 'Install Pester' }
                @{ Body = $script:SyncWorkflow; Name = 'Install Pester for candidate conformance' }
            )) {
            $step = Get-WorkflowStepBlock -Body $entry.Body -Name $entry.Name
            $step | Should -Match ([regex]::Escape('for ($attempt = 1; $attempt -le 3; $attempt++)'))
            $step | Should -Match 'Install-Module Pester -RequiredVersion 5\.7\.1.+-ErrorAction Stop'
            $step | Should -Match ([regex]::Escape('Start-Sleep -Seconds (5 * $attempt)'))
        }
    }

    Describe 'CI-03 Isolated CI shards retain a fail-closed required check' {
        It 'freezes the planned checkout and preserves the aggregate check name' {
            $script:Tier0Workflow | Should -Match 'name: Resolve current pull request refs'
            $script:Tier0Workflow | Should -Match 'github\.rest\.pulls\.get'
            $script:Tier0Workflow | Should -Match "\['base_sha', pull\.base\.sha\]"
            $script:Tier0Workflow | Should -Match "\['head_sha', pull\.head\.sha\]"
            $script:Tier0Workflow | Should -Match 'core\.setOutput\(name, sha\)'
            $script:Tier0Workflow | Should -Match 'ref: \$\{\{ needs\.plan\.outputs\.sha \}\}'
            $script:Tier0Workflow | Should -Match 'ref: \$\{\{ needs\.plan\.outputs\.head_sha \}\}'
            $script:Tier0Workflow | Should -Match 'shard: \$\{\{ fromJSON\(needs\.plan\.outputs\.shards\) \}\}'
            $script:Tier0Workflow | Should -Match 'fail-fast: true'
            $script:Tier0Workflow | Should -Match '(?s)required:\s+name: Package conformance\s+if: always\(\)\s+needs: \[plan, conformance, apm-compatibility\]'
            $script:Tier0Workflow | Should -Match 'Native APM installation checks did not pass'
            $script:Tier0Workflow | Should -Match '\$PLAN_RESULT" != success \|\| "\$SHARD_RESULT" != success'
            $script:Tier0Workflow | Should -Match 'name: tier0-\$\{\{ inputs.scope \|\| ''All'' \}\}-\$\{\{ matrix.shard \}\}'
            $script:Tier0Workflow | Should -Match 'path: tests/tier0/tier0-results\.xml'
        }

        It 'rebuilds the current pull request merge instead of trusting a stale event merge SHA' {
            @([regex]::Matches($script:Tier0Workflow, [regex]::Escape('name: Rebuild current pull request merge'))).Count | Should -Be 2
            @([regex]::Matches($script:Tier0Workflow, [regex]::Escape('path: .git/tier0-pr-head'))).Count | Should -Be 2
            @([regex]::Matches($script:Tier0Workflow, [regex]::Escape('git -c user.name='))).Count | Should -Be 2
            $script:Tier0Workflow | Should -Match 'merge --no-ff --no-edit FETCH_HEAD'
            $script:Tier0Workflow | Should -Match 'parents\[0\] -ne \$env:PR_BASE_SHA'
            $script:Tier0Workflow | Should -Match 'parents\[1\] -ne \$env:PR_HEAD_SHA'
            $script:Tier0Workflow | Should -Not -Match 'ref: \$\{\{ inputs\.source-ref \|\| github\.sha \}\}'
        }

        It 'covers shared installer, canonical hooks, and live workflow changes' {
            foreach ($path in @('tests/lib/**', 'scripts/plugin-hooks/**', '.github/workflows/release.yml', '.github/workflows/squad-watch.yml')) {
                @([regex]::Matches($script:Tier0Workflow, [regex]::Escape("'$path'"))).Count | Should -Be 2
            }
            $script:Tier0Workflow | Should -Match 'group: \$\{\{ github.workflow \}\}-tier0-'
        }

        It 'keeps legacy hotfix runners unsharded and passes selectors only to capable runners' {
            $script:Tier0Workflow | Should -Match 'Parameters\.ContainsKey\(''Scope''\).*Parameters\.ContainsKey\(''Shard''\)'
            $script:Tier0Workflow | Should -Match ([regex]::Escape('$shards = @(''All'')'))
            $script:Tier0Workflow | Should -Match '(?s)if \(\$env:MODERN_RUNNER -eq ''true''\).*?\$testArgs\.Scope.*?\$testArgs\.Shard'
        }
    }

    Describe 'CI-04 Complementary release validation gates publication' {
        It 'checks repository contracts at the frozen candidate before creating a tag' {
            $script:ReleaseWorkflow | Should -Match '(?s)source_conformance:.*?source-ref: \$\{\{ needs.candidate.outputs.sha \}\}\s+scope: Repository'
            $script:ReleaseWorkflow | Should -Match 'needs: \[candidate, source_conformance\]'
            $script:ReleaseWorkflow | Should -Match 'needs.source_conformance.result == ''success'''
        }

        It 'runs all installed-package cases at the tagged identity before publishing' {
            $script:ReleaseWorkflow | Should -Match '(?s)published_conformance:.*?ref: \$\{\{ needs.tag.outputs.tag \}\}\s+source-ref: \$\{\{ needs.tag.outputs.sha \}\}\s+scope: Package'
            $script:ReleaseWorkflow | Should -Match 'needs: \[candidate, tag, published_conformance\]'
            $script:ReleaseWorkflow | Should -Match 'needs.published_conformance.result == ''success'''
            $script:ReleaseWorkflow | Should -Match '(?s)Checkout verified tag.*?ref: \$\{\{ needs.tag.outputs.sha \}\}'
            @([regex]::Matches($script:ReleaseWorkflow, 'uses: \./\.github/workflows/tier0-conformance\.yml')).Count | Should -Be 2
            $script:ReleaseWorkflow | Should -Not -Match 'run: \./tests/tier0/Invoke-Tier0Tests\.ps1'
        }
    }

    Describe 'CI-05 PowerShell lint installation is reproducible and resilient' {
        It 'uses the checksummed pinned GitHub release instead of the transient gallery index' {
            $script:LintWorkflow | Should -Match 'PSSCRIPTANALYZER_VERSION: ''1\.25\.0'''
            $script:LintWorkflow | Should -Match "PSSCRIPTANALYZER_SHA256: '[A-F0-9]{64}'"
            $script:LintWorkflow | Should -Match 'github\.com/PowerShell/PSScriptAnalyzer/releases/download/\$version/PSScriptAnalyzer\.\$version\.nupkg'
            $script:LintWorkflow | Should -Match 'Get-FileHash -LiteralPath \$package -Algorithm SHA256'
            $script:LintWorkflow | Should -Match 'Import-Module PSScriptAnalyzer -RequiredVersion \$version'
            $script:LintWorkflow | Should -Not -Match 'Install-Module PSScriptAnalyzer'
        }

        It 'uploads SARIF only when the analyzer actually produced it' {
            @([regex]::Matches($script:LintWorkflow, "hashFiles\('results\.sarif'\) != ''")).Count | Should -Be 2
        }
    }

    Describe 'CI-08 Organization token, environment, and PR governance' {
        BeforeAll {
            $script:SourceRootCi08 = (Resolve-Path -LiteralPath $SourceRoot).Path
            $script:PrValidationRaw = Get-Content -LiteralPath (Join-Path $script:SourceRootCi08 '.github/workflows/pr-validation.yml') -Raw
        }

        It 'scopes GitHub App key and Copilot headless tokens to dedicated non-deployment environments without PR key exposure' {
            $python = Get-Command python -ErrorAction Stop
            $inspector = @'
import json, sys, yaml
from pathlib import Path

root = Path(sys.argv[1]) / ".github" / "workflows"
app_jobs = []
app_pr_triggers = []
copilot_jobs = []
for p in sorted(root.glob("*.yml")):
    raw = p.read_text(encoding="utf-8")
    doc = yaml.safe_load(raw)
    on_block = doc.get("on") or doc.get(True) or {}
    on_keys = list(on_block.keys()) if isinstance(on_block, dict) else []
    if "secrets.AUTOMATION_APP_PRIVATE_KEY" in raw:
        if "pull_request" in on_keys or "pull_request_target" in on_keys or "github.event.pull_request" in raw:
            app_pr_triggers.append(p.name)
    for job_name, job in (doc.get("jobs") or {}).items():
        if not isinstance(job, dict) or "uses" in job:
            continue
        job_json = json.dumps(job)
        env_cfg = job.get("environment") or {}
        if "secrets.AUTOMATION_APP_PRIVATE_KEY" in job_json:
            token_steps = [
                s for s in (job.get("steps") or [])
                if isinstance(s, dict) and str(s.get("uses") or "").startswith("actions/create-github-app-token@")
            ]
            perms = []
            uses_vals = []
            for ts in token_steps:
                uses_vals.append(str(ts.get("uses") or ""))
                w = ts.get("with") or {}
                perms.append(sorted([k for k in w.keys() if str(k).startswith("permission-")]))
            app_jobs.append({
                "workflow": p.name,
                "job": job_name,
                "envName": env_cfg.get("name") if isinstance(env_cfg, dict) else env_cfg,
                "deployment": env_cfg.get("deployment") if isinstance(env_cfg, dict) else None,
                "uses": uses_vals,
                "permKeys": perms,
            })
        if "COPILOT_GITHUB_TOKEN" in job_json or "secrets.copilot-token" in job_json:
            copilot_jobs.append({
                "workflow": p.name,
                "job": job_name,
                "envName": env_cfg.get("name") if isinstance(env_cfg, dict) else env_cfg,
                "deployment": env_cfg.get("deployment") if isinstance(env_cfg, dict) else None,
                "ifExpr": str(job.get("if") or ""),
            })

print(json.dumps({
    "appJobs": app_jobs,
    "appPrTriggers": app_pr_triggers,
    "copilotJobs": copilot_jobs,
}))
'@
            $json = & $python.Source -c $inspector $script:SourceRootCi08
            $LASTEXITCODE | Should -Be 0 -Because ($json -join "`n")
            $data = $json | ConvertFrom-Json

            @($data.appPrTriggers) | Should -BeNullOrEmpty -Because 'no workflow reading AUTOMATION_APP_PRIVATE_KEY may trigger on pull_request or pull_request_target'
            @($data.appJobs).Count | Should -Be 7 -Because 'sync-hve-core, sync-model-benchmarks, sync-external-cast, release-prep (prepare + dispatch-release), and release (tag + release) must mint scoped GitHub App tokens'
            foreach ($job in @($data.appJobs)) {
                $job.envName | Should -BeExactly 'automation-governance' -Because "$($job.workflow)/$($job.job) must bind to automation-governance"
                $job.deployment | Should -BeFalse -Because "$($job.workflow)/$($job.job) must set deployment: false"
                foreach ($u in @($job.uses)) {
                    $u | Should -MatchExactly '\Aactions/create-github-app-token@(f418cff399f7aef4c2f0ad47e25ca7a6abbdd6fc|acaece7d8da19e4b5d04e168913c70a76932682e)\z'
                }
                foreach ($pk in @($job.permKeys)) {
                    @($pk).Count | Should -BeGreaterOrEqual 1 -Because "$($job.workflow)/$($job.job) must request explicit permission-* inputs"
                }
            }

            $copilotTargets = @($data.copilotJobs | ForEach-Object { "$($_.workflow):$($_.job)" } | Sort-Object)
            $copilotTargets | Should -Be @('squad-watch.yml:interpret', 'tier1-behavior.yml:live', 'tier2-semantic.yml:compare')
            foreach ($cjob in @($data.copilotJobs)) {
                $cjob.envName | Should -BeExactly 'copilot-headless' -Because "$($cjob.workflow)/$($cjob.job) must bind to copilot-headless"
                $cjob.deployment | Should -BeFalse -Because "$($cjob.workflow)/$($cjob.job) must set deployment: false"
            }
            $watchJob = @($data.copilotJobs | Where-Object { $_.workflow -eq 'squad-watch.yml' })[0]
            $watchJob.ifExpr | Should -Match "vars\.SQUAD_WATCH_ENABLED == 'true'"
            $watchJob.ifExpr | Should -Match "github\.event\.pull_request\.head\.repo\.full_name == github\.repository"
        }

        It 'eliminates direct-to-main automation pushes and enforces same-repo PR scope guards in pr-validation.yml' {
            $script:SyncWorkflow | Should -Match 'chore/sync-hve-core'
            $script:SyncWorkflow | Should -Match 'gh pr create'
            $script:SyncWorkflow | Should -Not -Match 'git push origin main'

            $script:ReleasePrepWorkflow | Should -Match 'chore/release-prep'
            $script:ReleasePrepWorkflow | Should -Match 'gh pr create'
            $script:ReleasePrepWorkflow | Should -Not -Match 'git push origin "HEAD:\$\{REF\}"'
            $script:ReleaseWorkflow | Should -Match 'Run Release Prep first so the version bump lands on main through a reviewed pull request'

            $script:PrValidationRaw | Should -Match '- name: Validate Release Prep pull request scope'
            $script:PrValidationRaw | Should -Match '- name: Validate Sync and Adapt pull request scope'
            $script:PrValidationRaw | Should -Match '- name: Validate External Cast sync pull request scope'
            $pinStep = Get-WorkflowStepBlock -Body $script:PrValidationRaw -Name 'Reject an unreviewed hve-core pin move'
            $pinStep | Should -Match 'HEAD_REPOSITORY: \$\{\{ github\.event\.pull_request\.head\.repo\.full_name \}\}'
            $pinStep | Should -Match 'Get-HveCoreCastDelta\.ps1'
            $pinStep | Should -Match 'isBreaking'
        }

        It 'apm.yml sets Microsoft package authorship' {
            $apm = Get-Content -LiteralPath (Join-Path $script:SourceRootCi08 'apm.yml') -Raw
            $apm | Should -Match '(?m)^author:\s*Microsoft\s*$'
        }
    }
}

Describe 'CI-09 First-party source files carry Microsoft MIT copyright headers' {
    BeforeAll {
        $script:HeaderAuditScript = Join-Path $SourceRoot 'scripts/Test-SourceHeaders.ps1'
        $script:PrValidationCi09 = Get-Content -LiteralPath (Join-Path $SourceRoot '.github/workflows/pr-validation.yml') -Raw
    }

    It 'runs Test-SourceHeaders.ps1 in pr-validation.yml on every pull request' {
        $step = Get-WorkflowStepBlock -Body $script:PrValidationCi09 -Name 'Verify Microsoft copyright headers'
        $step | Should -Match 'shell:\s*pwsh'
        $step | Should -Match '\./scripts/Test-SourceHeaders\.ps1'
        $step | Should -Not -Match '(?m)^\s*if:'
    }

    It 'passes Test-SourceHeaders.ps1 across every eligible repository file' {
        $output = & $script:HeaderAuditScript -RepoRoot $SourceRoot 2>&1 | Out-String
        $output | Should -Match 'Eligible=(?<n>\d+) Headed=\k<n>' -Because $output
    }

    It 'rejects unheaded first-party files and accepts them once the Microsoft MIT notice is added' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $repo 'squad-src/.github/agents/squad') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $repo '.github') -Force | Out-Null
        Push-Location $repo
        try {
            Invoke-FixtureGit init --quiet --initial-branch=main
            Invoke-FixtureGit config user.email fixture@example.invalid
            Invoke-FixtureGit config user.name Fixture
            $agentPath = Join-Path $repo 'squad-src/.github/agents/squad/sample.agent.md'
            $workflowPath = Join-Path $repo '.github/github-app.yml'
            [IO.File]::WriteAllText($agentPath, "---`nname: Sample`n---`n`n# Sample`n", [Text.UTF8Encoding]::new($false))
            [IO.File]::WriteAllText($workflowPath, "feature: true`n", [Text.UTF8Encoding]::new($false))
            Invoke-FixtureGit add .

            { & $script:HeaderAuditScript -RepoRoot $repo } | Should -Throw '*squad-src/.github/agents/squad/sample.agent.md*'

            $mdNotice = "<!--`nCopyright (c) Microsoft Corporation.`nLicensed under the MIT license.`n-->`n"
            [IO.File]::WriteAllText($agentPath, "---`nname: Sample`n---`n$mdNotice`n# Sample`n", [Text.UTF8Encoding]::new($false))
            [IO.File]::WriteAllText($workflowPath, "# Copyright (c) Microsoft Corporation.`n# Licensed under the MIT license.`nfeature: true`n", [Text.UTF8Encoding]::new($false))

            $out = & $script:HeaderAuditScript -RepoRoot $repo 2>&1 | Out-String
            $out | Should -Match 'Eligible=2 Headed=2' -Because $out
        }
        finally {
            Pop-Location
        }
    }
}

