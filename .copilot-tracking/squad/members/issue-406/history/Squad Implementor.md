---
description: "Append-only dispatch history for a single squad agent"
---

# History: Squad Implementor

Each entry records a request this agent handled, the findings or outcome it returned, and the turn it was dispatched on. Entries are appended in chronological order and never edited.

### Dispatch 1 Implement microsoft/hve-squad#406 external cast re-gate

* Turn: 4
* Request: Execute the plan's deliverables D1-D6: move the `exp-mock-usage-analysis` row to the External Cast Blocklist, update every synchronized location, update the affected Tier 0 tests, add a change fragment, and verify.
* Deliverable: `.copilot-tracking/changes/2026-12-21-issue-406-external-cast-regate-changes.md`
* Outcome: Completed. Removed the Registered External Cast row and References Index entry for `exp-mock-usage-analysis` from `squad-src/.github/skills/squad/references/roster-catalog.md`, added a Blocklist row (step 1, `head_path_missing`, dated 2026-12-21) in the 2026-12-14 row's format, and fixed the core-skills prose paragraph. Updated synchronized counts and mentions in `dotnet-platform-options.md`, `profiles-and-packs.md`, `squad-reviewer.agent.md`, `tests/squad-behavior-contract.md`, `docs/usage.html`, `docs/fr/usage.html`, `workshop/src/content.ts`, `workshop/src/content.fr.ts`. Updated `tests/tier0/PackRegistry.Tests.ps1`, `CoordinatorRuntime.Tests.ps1`, `ExpandSquadRoster.Tests.ps1`, `WatchMode.Tests.ps1` assertions from 18 to 17 registered resources and retargeted list-membership/subset-install cases. Added change fragment `.changes/unreleased/20261221-re-gate-drifted-exp-mock-usage-analysis-external.md` via `New-ChangeFragment.ps1 -Type Changed -Bump patch`. Verified `./scripts/Sync-ExternalCast.ps1 -DryRun` reports `TotalRows: 153` (down from 154). Did not edit `.squad-trusted/` or any gitignored provisioned runtime copy. No commit or push performed.

#### Consumption

```json
{
  "model": "unknown",
  "model_source": "unresolved",
  "priced_as": "Claude Sonnet 4.6",
  "model_tier": "default",
  "internal_turns": 35,
  "input_tokens": 120000,
  "cached_tokens": 480000,
  "cache_write_tokens": 180000,
  "output_tokens": 60000,
  "basis": "tier-default"
}
```

### Dispatch 2 Remediation (review round 1 findings F1-F4)

* Turn: 6
* Request: Fix review findings F1-F4: stale "eighteen"/"dix-huit"/"20 pinned"/"20 compétences" counts in `docs/usage.html`, `docs/fr/usage.html`, `tests/squad-behavior-contract.md`, `workshop/src/content.ts`, `workshop/src/content.fr.ts`.
* Deliverable: `.copilot-tracking/changes/2026-12-21-issue-406-external-cast-regate-changes.md` (appended)
* Outcome: Completed. Updated `docs/usage.html` (lines 1870, 1875-1876, 1913) and `docs/fr/usage.html` (lines 1888, 1895-1896, 1938) from "eighteen"/"dix-huit" to "sixteen"/"seize" core plus "seventeen"/"dix-sept" total pinned commands. Updated `tests/squad-behavior-contract.md` SRC-14 from "eighteen" to "seventeen". Updated `workshop/src/content.ts` (lines 69, 596, 609) and `workshop/src/content.fr.ts` (lines 97, 537, 550) from "20 pinned"/"20 compétences" to "17 pinned"/"17 compétences", with the reasoning recorded that "20" never matched the registry (18 before this change) and was itself stale against the same dotnet pack count. Confirmed via grep that no other stale "eighteen"/"dix-huit"/"20 pinned" occurrence remains outside `CHANGELOG.md`'s unrelated historical "eighteen backlog prompts" entry, and that `exp-mock-usage-analysis` remains only in the Blocklist row, the change fragment, tracking artifacts, `CHANGELOG.md` history, and the negative-assertion test case. No test file assertions changed in this pass, so no additional Tier 0 re-run was required.

#### Consumption

```json
{
  "model": "unknown",
  "model_source": "unresolved",
  "priced_as": "Claude Sonnet 4.6",
  "model_tier": "default",
  "internal_turns": 14,
  "input_tokens": 45000,
  "cached_tokens": 180000,
  "cache_write_tokens": 66000,
  "output_tokens": 18000,
  "basis": "tier-default"
}
```
