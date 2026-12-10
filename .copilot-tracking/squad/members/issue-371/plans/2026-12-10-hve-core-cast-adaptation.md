# Plan: Adapt squad cast to hve-core 6ea1a7e (issue #371)

Research: `.copilot-tracking/squad/members/issue-371/research/2026-12-10/hve-core-cast-adaptation.md`
Target SHA: `6ea1a7e3e6bc83a985006df5bf2696972bb61bd3` (old: `dd4aafb1368195376e4722d6b64fc916987f9c60`)

## Resolution
Fix `scripts/Get-HveCoreCastDelta.ps1` and `scripts/Update-ApmDependencies.ps1` to also scan `.github/plugins/*/agents/**`, `.github/plugins/*/skills/**`, `.github/plugins/*/prompts/**` (plus existing roots), so moved names report "relocated, still dispatchable" (not "removed") and the pin-mover re-pins each dependency to its plugin path. Real code change, not docs only. Then re-pin apm.yml with the script (no hand edits).

## Scope
In: `scripts/`, `apm.yml` (dependency paths/SHAs only), `squad-src/` wording/path citations, `.changes/unreleased/`, relevant `docs/` references.
Out: renaming any roster Primary; new squad-owned thin charters (none needed); `apm.yml` `version:`; `CHANGELOG.md`; anything outside the in-scope list.

## Council applicability
Not applicable: tooling + dependency-manifest change, single domain, no security/RAI/cost-ceiling/architecture tradeoff raised. Squad Reviewer verification suffices.

## Phases

### Phase 1 – Baseline (Implementor)
Files: none modified. Run:
`pwsh scripts/Get-HveCoreCastDelta.ps1 -ToRef 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3 -MarkdownPath .copilot-tracking/squad/members/issue-371/delta-before.md -JsonPath .copilot-tracking/squad/members/issue-371/delta-before.json`
Verify: output shows the current false BREAKING verdict (large "removed" list). Save for PR.

### Phase 2 – Script fix (Implementor)
Files: `scripts/Get-HveCoreCastDelta.ps1`, `scripts/Update-ApmDependencies.ps1` (default `-IncludeRoots` at ~line 101, and any root/regex logic, `Get-RepoTreePaths`, `Build-DependencyList`, `-IncludeRegex`, `Get-SquadSourcePaths`). Add plugin globs for agents/skills/prompts; delta script classifies name present only at plugin path as "relocated"; keep `disable-model-invocation: true` names classified NODISPATCH. Add/extend Pester tests under `tests/` if existing tests cover these scripts.
Verify: `pwsh -Command "Invoke-Pester tests -Output Minimal"` (relevant files) and `pwsh -File scripts/Get-HveCoreCastDelta.ps1 -?` parses; PSScriptAnalyzer: `pwsh -Command "Invoke-ScriptAnalyzer -Path scripts -Settings PSScriptAnalyzerSettings.psd1"`.

### Phase 3 – Re-pin apm.yml (Implementor)
File: `apm.yml`. Run `pwsh scripts/Update-ApmDependencies.ps1 -Ref 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3` (use script's dry-run/WhatIf option first if present).
Verify: `grep -c dd4aafb1 apm.yml` = 0; every hve-core entry ends `#6ea1a7e3...`; entry count not materially lower than the old count (`git diff --stat`, compare `grep -c 'microsoft/hve-core' ` before/after); old `.github/agents/<group>/` paths now `.github/plugins/<plugin>/agents/...` where moved; `git diff apm.yml | grep '^[-+]version'` empty.

### Phase 4 – squad-src wording/path fixes (Implementor)
Files: squad-vulnerability-manager charter (CVE Analyzer, SSSC Reviewer wording), squad-backlog-executor charter (Backlog Manager wording), `squad-src/.github/instructions/squad/squad-roster.instructions.md` "Deferred Reviewer-Class Agents" (~line 111; reconcile count to the 5 NODISPATCH reviewer agents: Accessibility, Privacy, RAI, Security, SSSC Reviewers), plus any literal hve-core `.github/agents/` / `.github/skills/` path citation.
Discover: `grep -rnE "\.github/(agents|skills)/" squad-src | grep -i hve-core` and `grep -rnE "CVE Analyzer|Backlog Manager|RPI Agent|Network ISA-95|Accessibility Planner|Code Review" squad-src`. Bare names that still resolve are NOT edited. Do not touch roster Primaries.
Verify: re-grep shows no stale path citation; `git diff --stat squad-src` limited to wording.

### Phase 5 – Docs sweep (Implementor)
`grep -rnE "<old names from issue>|dd4aafb1|\.github/(agents|skills)/" docs README.md CONTRIBUTING.md`. Update only real references to changed names/paths; if none, PR states "nothing in docs refers to a changed name."

### Phase 6 – Change fragment (Implementor)
`pwsh scripts/New-ChangeFragment.ps1 -Type Changed -Bump minor -Title 'Adapt squad cast to hve-core 6ea1a7e (plugin relocation)' -Body '<bullets: script plugin scanning, apm.yml repin, wording fixes, NODISPATCH reviewer count>'`
Verify: new file in `.changes/unreleased/`; `git diff --name-only | grep -E '^CHANGELOG.md$'` empty.

### Phase 7 – After delta (Implementor)
Run delta script as Phase 1 with `delta-after.*` outputs. Verify: verdict non-breaking, moved names "relocated", only genuinely NODISPATCH names flagged and none are roster Primaries. Paste final output into the PR.

### Phase 8 – Review (Reviewer)
Check every acceptance criterion against `git diff`; rerun Phase 2/3/7 verification commands; confirm out-of-scope files untouched (`git diff --name-only` limited to scripts/, squad-src/, apm.yml, .changes/unreleased/, docs/).

## Deliverables (execution order)
| # | Deliverable | Owner | Artifact | Depends |
|---|---|---|---|---|
| 1 | Baseline delta | Implementor | delta-before.* | – |
| 2 | Script fixes (+tests) | Implementor | scripts/*.ps1 | 1 |
| 3 | apm.yml re-pin | Implementor | apm.yml | 2 |
| 4 | squad-src wording | Implementor | squad-src/** | – (parallel with 2–3) |
| 5 | Docs sweep result | Implementor | docs/ or PR note | – (parallel) |
| 6 | Change fragment | Implementor | .changes/unreleased/*.md | 2–5 |
| 7 | After delta | Implementor | delta-after.* | 3,4 |
| 8 | Verification | Reviewer | review findings | all |

## Acceptance criteria -> phase
- Delta script run before and after, final output in PR: P1, P7
- Verdict no longer false-BREAKING; relocated reported: P2, P7
- All apm.yml deps pinned to new SHA at valid paths, none dropped: P3
- Scripts scan plugin roots (agents/skills/prompts): P2
- NODISPATCH names handled in wording; reviewer-class count correct: P4
- No roster Primary renamed; no new thin charter: P4, P8
- Docs swept, or explicit "nothing refers" statement: P5
- Minor `.changes` fragment; `apm.yml` version and CHANGELOG.md untouched: P6, P8

## Assumptions / open
- Update-ApmDependencies may need network access (GitHub API/clone); if unavailable, Implementor reports blocker rather than hand-editing.
- Plugin-name uniqueness across plugins assumed (research says none collide); script should error on duplicate names.
