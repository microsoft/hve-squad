# Plan: Adapt squad cast to hve-core@388c482 (issue #391)

Date 2026-12-15. Research: `../research/2026-12-15/hve-core-388c482-cast-adaptation-research.md`.
Pin: `35cda9b22393efe80333de26155ae32bba919536` -> `388c482e0e7eb8c4a24e667d3f56e2e7103d3d62`.
Governing rule read: `squad-roster.instructions.md` *Dispatchability* (no `disable-model-invocation: true` agent as Primary/Alternate; "thin charter needed" or escalate) and *Deliverable Roots*.

## Constraints
* Edit only `squad-src/` (never repo-root `.github/`), `apm.yml` dependency lines (never `version:`), never `CHANGELOG.md`.
* Output is a draft PR. No merge, deploy, push of anything else.

## Council decision: NOT needed
Change is roster/charter text, pin metadata, and tests. No security posture, cost, infrastructure architecture, or RAI production behavior changes; no new runtime capability is granted (new charters only wrap skills/agents that already exist upstream and inherit the existing Impactful-Action Gate). The post-implementation Reviewer pass plus the cast-delta gate are the controls. Escalate to a council only if Phase 3 adds a charter with write/deploy tools.

## Mapping decisions (resolves research Q1/Q2/W1)
Implementor MUST first read the new `SKILL.md` of each target (W1) and may amend a row below only with a one-line note in the changes log.

| Removed skill id | New target |
|---|---|
| rpi-research, rpi-plan, rpi-implement, rpi-review, rpi-challenger, rpi-plan-critique, rpi-refine, rpi-walkthrough | `rpi` |
| evaluation-design | `ai-evaluation` |
| data-catalog, dataops, analysis-authoring | `data-engineering` |
| feasibility, ml-experimentation, experiment-design, statistical-hypothesis-testing | `data-science` |
| requirements-author | `requirements` |
| adr-author, architecture-review, c4-architecture, performance-slo-planner, telemetry-foundations | `architecture` (telemetry/SLO charters state the vocabulary now lives in `architecture`/`copilot-otel-metrics` per SKILL.md read) |
| vex, supply-chain-security | `supply-chain` |
| risk-register, secure-by-design, owasp-* | `security` |
| rai-*, privacy-* | `responsible-ai`, `privacy` |
| incident-response, root-cause-analysis | `investigation` |
| ado/github/jira-backlog, backlog-* | `backlog` |
| dt-*, ux-* | `design-thinking`, `ux-design` |
| synth-data-generate | no successor: keep escalate-to-user wording, drop skill path |
Skills that still exist (`documentation`, `hve-builder`, `code-review`, `accessibility`, `mural`) are only re-checked for path, not renamed.
Roles without a successor skill: charter states the capability is retired upstream and what the charter does instead (escalate or use nearest skill). No silent fallbacks.

## Phases

### Phase 1: Baseline and mapping verification
1. Re-run `pwsh scripts/Get-HveCoreCastDelta.ps1 -ToRef 388c482e...`; save output as the removed-id list (/tmp/names.txt).
2. Read the new SKILL.md for each mapping target; finalize table above.
3. Check W4 (`HVE Artifact Tester`, external agents) and W5 (`.squad-trusted/` mirror: regenerate by its own script, do not hand-edit).
Success: final mapping and removed-id regex agree with C1 (41 agents, 31 skills).

### Phase 2: RPI Researcher fix (only live `agents:` binding)
Files: `squad-src/.github/agents/squad/squad-researcher.agent.md`.
* Frontmatter L7: replace `RPI Researcher` with `evidence-collector` (verify its frontmatter has no `disable-model-invocation: true` and its input contract). If its contract does not fit bounded-lane research, drop the `agents:` entry and have Squad Researcher run lanes itself (record in decisions).
* Body (~14 hits): rename worker, rewrite its input/return contract to `evidence-collector`'s, and `rpi-research` -> `rpi`.
* Also update `squad-roster.instructions.md`, `roster-catalog.md`, and any coordinator text naming "RPI Researcher".

### Phase 3: Charter skill-reference sweep (22 files)
Method: scripted, reviewed replacement, not blind sed.
1. Generate hit list: `grep -rnE '<removed-skill-regex>' squad-src/.github` -> per-file worklist (researcher, data-scientist, challenger, vulnerability-manager, prompt-engineer, performance-planner, implementor, lead, reviewer, risk-manager, observability-planner, technical-writer, backlog-executor, iac-author, deployer, cost-manager, azure-architect, asbuilt-author, discovery-gate instruction, coordinator, federation-coordinator, etc.).
2. Apply mapping table per file; fix skill paths to plugin layout (`.github/plugins/*/skills/...` as in tree); adjust prose where a skill split (e.g. data-scientist now picks `data-engineering` vs `data-science` per task; Lead/Implementor/Reviewer/Challenger name `rpi` plus the mode/section).
3. `squad-backlog-executor.agent.md`: replace ADO/GitHub/Jira Backlog Executor agent refs with `backlog` skill; keep the Impactful-Action Gate.
4. Gate-listed single-hit files (F5): review each line individually.
5. Re-scan: zero removed ids remain except historical notes (`coordinator-legacy.md`).

### Phase 4: Roster catalog, roster instructions, seed templates
Files: `squad-src/.../roster-catalog.md`, `squad-roster.instructions.md`, `seed-templates.md`.
* Real replacements: security -> `security-assessor` + `security-verifier`, alt `cve-reachability-assessor` (vuln triage); fact-checker -> `security-verifier`; rai -> `rai-governance-assessor`; privacy -> `privacy-control-assessor`; product-owner keeps `Issue Triage Agent` (+ `backlog` skill instead of Functional Planner); reporting -> `outlook-drafter`; researcher alts -> `evidence-collector`; remove Codebase Profiler, Meeting Analyst.
* New squad-owned thin charters (pattern of Lead/Implementor/Reviewer/Technical Writer: `user-invocable: false`, `squad/` folder, wraps one skill): `Squad Architect` (`architecture`), `Squad Designer` (`design-thinking` + `ux-design`), `Squad Analyst` (`requirements`; also covers experimenter via `data-science`, so no separate role). Each adds its Deliverable Root, charter file, package-membership entries and AgentDiscovery/package manifests as required by existing charter conventions.
* Demote to "No agent / escalate to user" (visible deferral like `devrel`): supply-chain (folded into security role via `supply-chain` skill note), accessibility (user runs `accessibility` skill), intake-validator (PRD/BRD Quality Reviewers removed; Squad Reviewer covers readiness), experimenter (merged to analyst).
* Refresh the F4 wording (Backlog Manager, Code Review, Documentation, RPI Agent, Security Reviewer, Network ISA-95 Planner are now *removed*, not merely non-dispatchable) and the Dispatchability list of charters/skills (rpi-* names -> `rpi`, etc.). Update Deliverable Roots table for added/removed roles.
* Update the Deferred Reviewer-Class Agents section: those four agents no longer exist.

### Phase 5: Tests and baselines
Update `tests/tier0/{ExpandSquadRoster,AgentDiscovery,Packaging,WatchMode,WriteSquadVerdict,SquadUsage,GovernanceReport,InitializeSquadFederation,Build-SquadPlugin}.Tests.ps1`, `baselines/prefill-baseline.json`, `scripts/Measure-SquadPerformance.ps1` for renamed/removed roles and new charters. Regenerate baseline with its documented script. Run tier0 suite; all green.

### Phase 6: Pin move
1. `pwsh scripts/Update-ApmDependencies.ps1 -Ref 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62` (re-derives all 209 entries against the new plugin tree; drop entries for removed paths, add new subagent/skill paths). Do not touch `version:`.
2. Resolve `.squad-trusted/apm.yml` via its own tooling (Phase 1 W5 finding). Diff-review for stale 35cda9b strings (expected remaining only in `CHANGELOG.md`).

### Phase 7: Change fragment
`pwsh scripts/New-ChangeFragment.ps1 -Type Changed -Bump minor -Title 'Adapt squad cast to hve-core 388c482' -Body '<41 agents/31 skills removed upstream; roster, charters, and apm pin repointed; new Squad Architect/Designer/Analyst charters; roles demoted: ...>'`. Fragment goes in `.changes/unreleased/`.

### Phase 8: Docs
No doc changes needed: research F6 confirmed `README.md`, `CONTRIBUTING.md`, and non-HTML `docs/` have no hits for removed names. `docs/demo-3.html`, `docs/fr/demo-3.html`, `docs/squad-governance-report-2026-08-04.html` are historical generated artifacts, left as is. Exception: if Phase 4 adds a charter, update any charter count/list in README only if it enumerates them (re-grep to confirm).

### Phase 9: Verification
* Re-run `Get-HveCoreCastDelta.ps1 -ToRef 388c482e...`: must report non-BREAKING (no removed ids referenced by squad-src).
* Run repo lint/validation (`npm` scripts, PSScriptAnalyzer, tier0 Pester), confirm `git diff --stat` touches only `squad-src/`, `tests/`, `scripts/` (Measure-SquadPerformance only), `apm.yml`, `.squad-trusted/apm.yml`, `.changes/unreleased/`.
* Open draft PR (no merge).

## Deliverables (execution order)
| # | Deliverable | Owner | Artifact | Depends on | Batch |
|---|---|---|---|---|---|
| 1 | Verified mapping + baseline delta | researcher | `.copilot-tracking/squad/members/issue-391/research/` addendum | - | A |
| 2 | RPI Researcher fix | prompt-engineer | `squad-researcher.agent.md` | 1 | B |
| 3 | Charter skill-reference sweep (22+ files) | prompt-engineer | `squad-src/.github/agents/squad/*`, instructions | 1 | B (parallel with 2, disjoint files except researcher) |
| 4 | Roster catalog/instructions/seed-templates + new/demoted roles | prompt-engineer (new charters authored via hve-builder) | `squad-src/.../roster-catalog.md` etc. | 2, 3 | C |
| 5 | Tests and baselines | developer | `tests/tier0/*` | 4 | D |
| 6 | apm.yml pin re-derivation | developer | `apm.yml`, `.squad-trusted/apm.yml` | 1 (independent of 4) | B |
| 7 | Change fragment (minor) | developer | `.changes/unreleased/*.md` | 4 | D |
| 8 | Doc sync (confirmed none) | technical-writer | note in changes log | 4 | D |
| 9 | Cast-delta re-run + review | reviewer | `.copilot-tracking/reviews/` | 2-8 | E |
| 10 | Draft PR | coordinator | PR | 9 | F |

Implement shape: deliverable-fan-out (artifact-owning roles prompt-engineer, developer, technical-writer all appear).

## Assumptions / open decisions
* Mapping table is the plan's informed decision; Phase 1 verifies against SKILL.md.
* Merging experimenter into analyst and demoting supply-chain/accessibility/intake-validator is the plan's choice for research Q2; reviewer may reverse.
* Invalidating if false: `evidence-collector` cannot take bounded research lanes (fallback in Phase 2); `Update-ApmDependencies.ps1` cannot map new plugin paths (then hand-derive from tree).
