# Final Review: hve-core@388c482 cast adaptation (issue #391)

Date 2026-12-15. Role: tester (final round, read-only; no implementation changes made).
Supersedes for gate status: `2026-12-15-issue-391-hve-core-388c482-cast-adaptation-review.md` (round 1, `request-changes`). That round-1 record is preserved unchanged.
Inputs: change record incl. "Remediation 2026-12-15" section; the remediated files; the cast-delta gate; `git status`; history and stage artifacts.

## Verdict

Verdict: Pass-With-Findings

Recommendation: **approve-with-notes**. The round-1 blocker (cast-delta BREAKING) is resolved. No genuine blocker remains. Notes below are non-blocking residuals that must be carried into the PR description or CI.

## Commands run

1. `pwsh scripts/Get-HveCoreCastDelta.ps1 -FromRef 35cda9b22393efe80333de26155ae32bba919536 -ToRef 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62`
   Exit code 0. Exact output (header and verdict):
   ```
   Comparing microsoft/hve-core surface: 35cda9b22393efe80333de26155ae32bba919536 -> 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62
   # hve-core surface delta
   - From: `35cda9b22393efe80333de26155ae32bba919536` (currently pinned)
   - To: `388c482e0e7eb8c4a24e667d3f56e2e7103d3d62`
   - Surfaces compared: agents, skills, prompts
   - Verdict: non-breaking surface change
   ```
   Structured fields: `hasDelta : True`, `isBreaking : False`, `squadAtRisk : {}`, `dispatchFlips : {}`, `promptsAdded/Removed : {}`.
   The upstream removals (Documentation, BRD/PRD Quality Reviewer, RPI Agent, etc.) and the six added dispatchable agents are reported as delta, but none is referenced by the squad, so the verdict is non-breaking. This is a genuine from-ref comparison (the round-1 `-ToRef`-only evidence was invalid and is correctly withdrawn by the implementor).

2. Spot-checks of remediation claims (files viewed directly):
   * `squad-src/.github/agents/squad/squad-intake-validator.agent.md:17`: reads "HVE Core removed its PRD and BRD quality-reviewer agents at `388c482…` and now ships requirements review only as part of the consolidated `requirements` skill." Accurate and clearly explanatory. The removed ids are not bound anywhere. The charter's frontmatter is `user-invocable: false`, its description is accurate, and it names the `requirements` skill as its source of truth. Good.
   * `squad-src/.github/instructions/squad/squad-intake-gate.instructions.md:48`: "the HVE Core PRD and BRD quality-reviewer agents were removed at `388c482…`". Conveys the same accurate information as the reworded charter. Consistent.
   * `squad-src/.github/skills/squad/references/connection-binding-contract.md:69`: the provider table cell now reads plain `Jira`. Line 50's quoted enum is unchanged, so the schema value is preserved. Markdown table renders correctly. Confirmed false positive (provider enum, not a skill binding). Good.
   * `squad-src/.github/skills/squad/references/roster-catalog.md:27,52`: row 52 keeps the removal note and now says "Squad-owned charter running the documentation skill; the former Documentation orchestrator agent was removed from hve-core at `388c482…`." The `documentation` skill mention is plain prose. Line 27 is a clear removal summary. Style is consistent with other skill-name mentions (e.g. `requirements`, `architecture`) that remain in backticks, so there is a minor inconsistency, see notes.
   * `squad-src/.github/agents/squad/squad-technical-writer.agent.md:3,16,18,22,29,45`: "runs the documentation skill" reads correctly in both description and body; no broken markdown.

3. `Get-HveCoreCastDelta` residual references are cleared per the change record (BRD Quality Reviewer 2, PRD Quality Reviewer 2, Documentation 9, jira 1 all reworded or confirmed as false positives). The gate result above is the post-remediation run.

4. Git state: `CHANGELOG.md` has no diff. `apm.yml` diff touches only pin and charter lines; `version:` not in diff. `.changes/unreleased/20261215-adapt-squad-cast-to-hve-core-388c482.md` exists. `tests/tier0/baselines/prefill-baseline.json` is not modified.

5. History: `.copilot-tracking/squad/members/issue-391/history/` now contains Squad Researcher, Squad Lead, Squad Implementor, Squad Reviewer, and Squad Scribe. Each carries a consumption block (Reviewer: 1 consumption reference). The round-1 gap (no Reviewer entry) is closed.

## Acceptance-criteria disposition (issue #391)

| Criterion | Disposition | Evidence |
| --- | --- | --- |
| Sub-squad team.md cast per case/ask with full RPI spine | Met | `members/issue-391/team.md`; `routing.md` present |
| Full RPI stage artifacts (research/, plans/, changes/, reviews/) | Met | `research/2026-12-15/…-research.md`; `plans/…-plan.md`; `.copilot-tracking/changes/…-changes.md`; `reviews/…-review.md` plus this final record |
| history/ holds verified entries with consumption blocks for Researcher, Lead, Implementor, Reviewer, Scribe | Met | Five history files, consumption blocks present in each |
| Every roster Primary names an agent present in hve-core@388c482 | Met | Gate reports `squadAtRisk : {}`; Primary rows are squad-owned or hve-core dispatchable ids at the new ref |
| No Primary/Alternate sets `disable-model-invocation: true` | Met | Only `squad-coach`, `squad-federation-coordinator`, `squad-learn`, `squad-observability-planner`, `squad-coordinator` match, and these are not roster Primaries/Alternates (coordinator and squad-owned utilities). See note N3 |
| New thin charters run a real hve-core skill and declare a Deliverable Root | Met | Six new charters (`architect`, `designer`, `analyst`, `accessibility-assessor`, `supply-chain-assessor`, `intake-validator`) each name an existing skill and `user-invocable: false`. Deliverable Root is declared in the roster per the squad convention |
| apm.yml pins 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62 and lists new charter files | Met | Pin move confirmed in round 1 and unchanged; charter entries at apm.yml lines 85–126 |
| .changes/unreleased/ fragment exists with bump: minor | Met | `20261215-adapt-squad-cast-to-hve-core-388c482.md` |
| apm.yml version: and CHANGELOG.md untouched | Met | No diff in either |
| Docs updated or explicitly confirmed unnecessary | Met | Roster catalog, gates-and-modes, and reference docs updated; removal notes carry the ref |
| Get-HveCoreCastDelta.ps1 reports non-breaking | Met | Exact output above, `isBreaking : False` |

## Findings

| Sev | File and line | Issue |
| --- | --- | --- |
| Low | `squad-src/.github/skills/squad/references/roster-catalog.md:27,52` and `squad-technical-writer.agent.md` | Style: `documentation` skill is now unbackticked while other skill names (`requirements`, `architecture`) remain backticked. Cosmetic inconsistency only; renders correctly. Optionally restore backticks on `documentation` skill mentions and accept the gate's case-insensitive agent-match hit, or leave as-is. |
| Low | `scripts/Get-HveCoreCastDelta.ps1` (~L270–280) | The gate is a heuristic: it flags explanatory prose containing backticked ids. Remediation reworded prose to clear it, which is accurate and not misleading, but future removal-history notes will need the same care. Note in the gate's docs; not a blocker. |
| Medium (carry-over, unverified) | `PKG-14` (Contracts shard, `deny` vs `ask`) | Implementor believes it is pre-existing/environmental but did not confirm on clean HEAD. The cast change does not touch hook or install paths, so this is plausible but unproven. Must be re-run in CI on the PR branch before merge. |
| Medium (carry-over, out of scope) | `.squad-trusted/apm.yml` | Still pinned at 35cda9b. It is git-ignored, outside this change's edit scope, and regenerated by its own tooling. Not part of the PR; must be regenerated before any trusted install is exercised. |
| Low (carry-over) | `tests/tier0/AgentDiscovery.Tests.ps1` | Requires `SourceRoot`/`PackageRoot`; not reproduced in this review. Implementor's pass result accepted as plausible; CI should confirm. |
| Low | Plan deviation (six new charters vs demotion) | Accepted in round 1. Change record should state explicitly that the plan's Council decision was "not needed" and that these charters add surface. |

## Notes (non-blocking)

* N1: The delta verdict is non-breaking, but the upstream removals are large (41 agents / 31 skills removed, six added). Squad impact is zero by the gate, which is the criterion that matters. The PR description should list the removals so reviewers see what moved.
* N2: Round-1 PKG-14 and AgentDiscovery items are not blockers for this record but remain CI-gated. Merge should wait for green CI.
* N3: The `disable-model-invocation: true` grep hits are squad-owned coordinator/utility charters, not roster Primaries or Alternates. The acceptance wording is satisfied as the criterion is scoped to roster entries.

## Plan deviations

* Done-differently: supply-chain, accessibility, intake-validator, architect, designer, and analyst chartered as thin read-only wrappers rather than demoted. Justified by the intake-validator hook and profile references. Accepted.
* Done-differently: experimenter merged into Squad Analyst (plan-consistent).

## Review record

Path: `.copilot-tracking/squad/members/issue-391/reviews/2026-12-15-issue-391-hve-core-388c482-cast-adaptation-review-final.md`
