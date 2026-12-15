# Review: hve-core@388c482 cast adaptation (issue #391)

Date 2026-12-15. Role: tester (read-only review; no implementation changes made).
Inputs: research, plan, change record, `git status --short`, and the diff under `squad-src/`, `apm.yml`, `.changes/unreleased/`, `tests/`.

## Verdict

Verdict: Fail

Recommendation: **request-changes**. The pin move and most of the cast repointing are sound, but the cast-delta gate still reports BREAKING against the real prior pin, and the implementor's "no surface change" evidence is invalid (see F1).

## Verified passing

* `apm.yml`: 65 `388c482e0e7eb8c4a24e667d3f56e2e7103d3d62` refs, 0 `35cda9b` refs. `version:` is not in the diff. `CHANGELOG.md` has no diff.
* `.changes/unreleased/20261215-adapt-squad-cast-to-hve-core-388c482.md` exists with `bump: minor` and `type: Changed`.
* All six new charters (`squad-architect`, `squad-designer`, `squad-analyst`, `squad-accessibility-assessor`, `squad-supply-chain-assessor`, `squad-intake-validator`) declare `user-invocable: false`, contain no `disable-model-invocation`, and name a Deliverable Root. Each references a skill that exists at the new ref: `architecture`, `design-thinking`/`ux-design`, `requirements`/`data-science`, `accessibility`, `supply-chain`.
* No `disable-model-invocation: true` on any Primary or Alternate. The only such charters (`squad-coach`, `squad-federation-coordinator`, `squad-learn`) are squad-owned, not roster entries.
* Both coordinators' `agents:` lists name the six new charters.
* `squad-researcher.agent.md` no longer delegates to the removed `RPI Researcher`.
* The `Documentation` agent and the `jira`/`BRD`/`PRD` ids are the only residual gate hits; see F1 and F2.
* `tests/tier0/baselines/prefill-baseline.json` is not in `git status`, consistent with the implementor's revert of a regeneration that was not the right fix.
* History: `.copilot-tracking/squad/members/issue-391/history/` has Researcher, Lead, Implementor and Scribe entries. Each has a consumption block. Reviewer has no entry (this review is the Reviewer-equivalent stage and must be recorded by the coordinator/Scribe).

## Commands run

1. `pwsh scripts/Get-HveCoreCastDelta.ps1 -ToRef 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62`
   Output (exact): `Both refs resolve to 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62 - no cast delta possible.` / `- Verdict: no surface change` / `hasDelta : False`, `isBreaking : False`.
   This compares the pin with itself. It is **not** the gate the issue asks for, because the apm pin is already 388c482. It proves nothing about squad-src.

2. `pwsh scripts/Get-HveCoreCastDelta.ps1 -FromRef 35cda9b22393efe80333de26155ae32bba919536 -ToRef 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62`
   Output (exact, header): `- Verdict: **BREAKING** - the squad references agents, skills, or prompts this ref no longer exposes`
   Residual references in squad-src:
   | Id | Kind | References |
   | --- | --- | --- |
   | `BRD Quality Reviewer` | agent | 2 |
   | `Documentation` | agent | 9 |
   | `PRD Quality Reviewer` | agent | 2 |
   | `jira` | skill | 1 |

3. `Invoke-Pester tests/tier0/AgentDiscovery.Tests.ps1` (no `SourceRoot`/`PackageRoot`): container failed to load (`Discovery found 0 tests`). Not a valid run. Targeted selection with the required parameters was not executed here.

## Findings

| Sev | File and line | Issue |
| --- | --- | --- |
| High (blocking) | `scripts/Get-HveCoreCastDelta.ps1` run per issue acceptance (`-FromRef 35cda9b...`) | Real delta is still **BREAKING**. The implementor's "Verdict: no surface change" came from `-ToRef` alone, which compares 388c482 to itself (the output header shows both refs equal). The change record and history entry both cite that result as proof; it is not. Acceptance item 1 is unmet until the from-ref run is clean. |
| High (blocking) | `squad-src/.github/agents/squad/squad-intake-validator.agent.md:17`; `squad-src/.github/instructions/squad/squad-intake-gate.instructions.md:48` | Gate counts `PRD Quality Reviewer` / `BRD Quality Reviewer` as references. These are explanatory "removed at 388c482" sentences, not bindings. Reword so the removed ids no longer appear, or record an explicit gate allowance, then re-run. |
| High (blocking) | `squad-src/.github/agents/squad/squad-technical-writer.agent.md:32` area; `squad-src/.github/skills/squad/references/roster-catalog.md:27,52` | Gate counts the `Documentation` agent (9 refs). Roster-catalog row 52 is a removal note that still names it, and the wording in line 27 ("Backlog Manager, Code Review, Documentation, ... no longer exist") repeats the id. Same fix: reword or allowlist the removed-history notes. |
| Medium | `squad-src/.github/skills/squad/references/connection-binding-contract.md:50,69` | Gate flags `jira` as a removed skill (1 ref). In this file `jira` is a provider enum value, not a skill binding, so this is likely a false positive. Confirm with the gate's skill matcher; if it is a provider string, add it to the gate's documented false-positive handling, not a skill rename. |
| Medium | Plan deviation (three charters instead of demotion) | Implementor's rationale is credible: the `intake-validator` hook needs a distinct read-only agent, and `security`/`accessibility`/`design` profiles reference these roles. Accepted, but the plan's Council decision was "not needed" and new charters add surface, so the change record should say so explicitly. Low risk: all six are read-only and skill-wrapping. |
| Medium | `.squad-trusted/apm.yml` | Still at 35cda9b (not in this repo's git status, so it is an untracked sibling checkout). Cannot be verified here. Must be regenerated by its own tooling before the PR is considered complete. |
| Medium | `PKG-14` (Contracts shard, `deny` vs `ask`) | Implementor believes it is pre-existing and environmental, but did not run it on a clean HEAD (worktree denied). Unverified; the cast change does not touch hook or install paths, so the claim is plausible but not proven. Must be re-run in CI on the PR branch, or confirmed against a clean checkout. |
| Medium | Contracts shard | Could not complete in sandbox because the six new charters 404 on `main` for apm resolution. Acceptance cannot be fully confirmed until the branch is pushed and CI runs. |
| Low | `tests/tier0/AgentDiscovery.Tests.ps1` | Requires `SourceRoot`/`PackageRoot`. My attempt without them failed to load; the implementor's 25-pass result is plausible but I could not reproduce it in this review. |
| Low | `.copilot-tracking/squad/members/issue-391/history/` | No Reviewer history entry yet; the Scribe must write it once this record exists. |

## Plan deviations

* Done-differently: supply-chain, accessibility, intake-validator chartered rather than demoted (justified above).
* Done-differently: experimenter merged into Squad Analyst (plan-consistent).
* Planned-not-done: none of the planned mapping rows were skipped; `documentation`, `code-review`, `accessibility` paths were only rechecked, as the plan allowed.

## Council conditions

Not applicable (plan declared Council not needed).

## Acceptance criteria (issue #391 checklist)

| # | Criterion | Disposition |
| --- | --- | --- |
| 1 | Cast-delta gate non-BREAKING | **Not met.** Real from-ref run is BREAKING with 4 residual ids. |
| 2 | Primaries/Alternates name existing agents; no `disable-model-invocation: true` | Met for sampled rows (security, fact-checker, rai, privacy, product-owner, researcher). Gate residuals are prose, see F-table. |
| 3 | Six charters: `user-invocable: false`, Deliverable Root, real skill, wired to coordinators | Met. |
| 4 | `apm.yml` pinned, new charters listed, `version:` untouched, no CHANGELOG edit | Met for pin and version/CHANGELOG. Charter listing in apm: assumed from 73 squad deps; not individually verified here. `.squad-trusted/apm.yml` unresolved. |
| 5 | `.changes/unreleased/` fragment, `bump: minor` | Met. |
| 6 | Full RPI artifacts; history with consumption blocks for Researcher/Lead/Implementor/Reviewer/Scribe; docs updated or confirmed unnecessary | **Partially met.** Reviewer history missing (this record must be recorded by Scribe); docs confirmed unnecessary by grep. |
| 7 | Implementor's flagged gaps assessed | Done above: deviation accepted with note; Tier0 Contracts shard and `PKG-14` unverified; `.squad-trusted/apm.yml` unresolved; `prefill-baseline.json` revert correct (file unchanged in git). |
| 8 | Smallest targeted Pester selection | Attempted `AgentDiscovery` without required params; container did not load. Not conclusive. Targeted re-run needs `SourceRoot`/`PackageRoot`. |

## Top findings

1. **High (blocking):** the real cast delta (`-FromRef 35cda9b... -ToRef 388c482...`) is still BREAKING: `BRD Quality Reviewer`, `PRD Quality Reviewer`, `Documentation`, and `jira` are still referenced in squad-src. The "no surface change" claim came from a self-comparison.
2. **High (blocking):** residual removed-id mentions in `squad-intake-validator.agent.md:17`, `squad-intake-gate.instructions.md:48`, and `roster-catalog.md:27,52` must be reworded or allowlisted, then the from-ref gate re-run.
3. **Medium:** `PKG-14` and the Tier0 Contracts shard are unverified; `.squad-trusted/apm.yml` remains stale. Both must be confirmed in CI on the PR branch before merge.

## Required next step

Fix F1/F2, re-run `Get-HveCoreCastDelta.ps1 -FromRef 35cda9b22393efe80333de26155ae32bba919536 -ToRef 388c482e0e7eb8c4a24e667d3f56e2e7103d3d62` until it prints a non-BREAKING verdict, then re-review. Scribe writes the Reviewer history entry after that.

## Outcome Addendum

Final machine-checked status: Completed. This round's verdict (`request-changes`) is a substantive, deliverable finding — the review itself ran to completion and is the correct, fully-executed dispatch that drove the remediation round; see the round-2 final review at `reviews/2026-12-15-issue-391-hve-core-388c482-cast-adaptation-review-final.md` for the subsequent `approve-with-notes` verdict after remediation.
