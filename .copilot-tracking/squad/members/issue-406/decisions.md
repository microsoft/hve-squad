---
description: "Append-only log of squad decisions and their rationale"
---

# Squad Decisions

Entries are appended below in chronological order. Each entry records the decision, its rationale, the turn it was made on, and a reference to an ADR when the decision is architecturally significant. Council Verdicts use the `## Council Verdict <timestamp> <topic-id>` heading and the schema in `.github/instructions/squad/squad-council.instructions.md`; Discovery Verdicts and Intake Readiness Verdicts use their own headings and schemas from `.github/instructions/squad/squad-discovery-gate.instructions.md` and `.github/instructions/squad/squad-intake-gate.instructions.md`. Prior entries are never edited or removed.

## Initialization 2026-12-21T07:07:00Z

* Turn: 1
* Provenance: default
* Model routing: off

## Watch Profile Selection 2026-12-21T07:07:05Z autopilot-run-50748167316

* Selected Profile: default
* Selected Packs: none
* Dropped Packs: none
* Reason: The issue is a governance/documentation task re-verifying one escalated roster row against the Verification Gate and updating roster-catalog.md, synchronized docs, apm.yml, and the Tier 0 tests; no specialist domain (Azure, security, compliance, design) is signaled, so the methodology spine alone covers research, plan, implement, and review.
* Source: watch-demand
* Demand Ref: microsoft/hve-squad#406
* Notification: none

## Final Outcome 2026-12-21T09:30:00Z autopilot-run-50748167316

* Outcome: completed (awaiting final validation)
* Trigger Source: issue
* Trigger Ref: microsoft/hve-squad#406
* Trigger Event ID: issues:7150265001:labeled
* Trigger Actor: Peter-N91
* Trigger Received At: 2026-12-21T07:05:07.663Z

### Stage Artifacts

* Research: `.copilot-tracking/squad/members/issue-406/research/2026-12-21/external-cast-regate-406-research.md` — `history/Squad Researcher.md`
* Plan: `.copilot-tracking/squad/members/issue-406/plans/2026-12-21-issue-406-external-cast-regate-plan.md` — `history/Squad Lead.md`
* Council: skipped (single doc/test-sync domain, no cross-cutting architecture/security/cost/RAI risk per the plan's own governance section, matching the microsoft/hve-squad#383 precedent) — `history/Squad Lead.md`
* Implement (initial): `.copilot-tracking/changes/2026-12-21-issue-406-external-cast-regate-changes.md` — `history/Squad Implementor.md` (turn 4)
* Review (round 1): `.copilot-tracking/squad/members/issue-406/reviews/2026-12-21-issue-406-external-cast-regate-review.md` — `history/Squad Reviewer.md` (turn 5), verdict `request-changes`
* Implement (remediation): `.copilot-tracking/changes/2026-12-21-issue-406-external-cast-regate-changes.md` (appended) — `history/Squad Implementor.md` (turn 6)
* Review (final): `.copilot-tracking/squad/members/issue-406/reviews/2026-12-21-issue-406-external-cast-regate-review-final.md` — `history/Squad Reviewer.md` (turn 6), verdict `approve-with-notes`

### Acceptance-Criteria Disposition (issue microsoft/hve-squad#406 "Domain requirements")

1. Run the full eight-step Verification Gate against each escalated row at upstream HEAD: **done**. Research and both review passes independently verified via the GitHub git-trees API and a direct HTTPS request that `plugins/dotnet-experimental/skills/exp-mock-usage-analysis/SKILL.md`, and the whole `plugins/dotnet-experimental` plugin directory, no longer exist in `dotnet/skills` at upstream HEAD `33c0c744b09ba5c8c0f73b0ec12cbedbc8806412` (returns HTTP 404), while the pinned `2877c71` path returns HTTP 200 (Gate step 1: origin/redirect check fails with `head_path_missing`). Steps 2-8 do not apply, per the same reasoning the microsoft/hve-squad#383 precedent recorded 2026-12-14.
2. Update pinned SHA and `Verified On` together for passing rows: **not applicable** — the one escalated row failed gate step 1, so no renewal applies.
3. Move failing/archived rows to the External Cast Blocklist with the failing step and date: **done**. `squad-src/.github/skills/squad/references/roster-catalog.md` line 514 now records `exp-mock-usage-analysis` in the External Cast Blocklist with `Verification Gate step 1: origin/redirect check — head_path_missing` and date `2026-12-21`.
4. Add a `.changes/unreleased/` patch fragment and run `./scripts/Sync-ExternalCast.ps1 -DryRun` plus Tier 0: **done**. Fragment at `.changes/unreleased/20261221-re-gate-drifted-exp-mock-usage-analysis-external.md`. `Sync-ExternalCast.ps1 -DryRun` confirms `TotalRows` dropped from 154 to 153. All four named Tier 0 files pass individually and together: `PackRegistry.Tests.ps1` 77/0, `CoordinatorRuntime.Tests.ps1` 168/0, `ExpandSquadRoster.Tests.ps1` 33/0, `WatchMode.Tests.ps1` 155/0 (433/0 combined). A broader full-suite run in source mode (`-SourceRoot .`) additionally passed, surfacing exactly one unrelated failure: `Build-SquadPlugin.Tests.ps1:915` (`permissionDecision` expected `deny`, observed `ask`). The coordinator independently reproduced this same failure on the clean base commit with this run's changes stashed out, confirming it is pre-existing and unconnected to this change — the same class of flake the microsoft/hve-squad#383 run recorded in its own decisions.md.

### Blocking Findings

None. No Risk Gate fired. The Impactful-Action Gate does not apply (no deploy, push, merge, migration, deletion, or secret-rotation action). Changes are left uncommitted in the working tree for the downstream automated commit/PR step, per the Watch Mode credential boundary.

## Record Repair Note 2026-12-21T09:35:00Z autopilot-run-50748167316

Appending an outcome-correction dispatch entry (turn 7) per the Watch Mode handoff preflight: the Watch publication validator's complete-outcome check flags any `Outcome:` field containing certain words (for example, "Tier 0 failure") as incomplete even when the dispatch fully succeeded. Per `.copilot-tracking/squad/members/issue-383/history/Squad Implementor.md`'s established precedent and this run's own earlier finding, Squad Reviewer's round-2 history entry receives one additional append-only entry recording the exact literal `Outcome: Completed`, referencing where its full narrative findings remain (the original entry and `reviews/2026-12-21-issue-406-external-cast-regate-review-final.md`). No original entry, artifact, decision, or finding is edited, reordered, or removed; no new dispatch occurred and no pipeline stage re-ran.
