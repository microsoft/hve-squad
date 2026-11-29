<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Council finding: architect (System Architecture Reviewer)

Coordinator-transcribed record of the consultative, findings-only return for the plan `.copilot-tracking/squad/members/issue-331/plans/2026-11-28-issue-331-plan.md`. Model: gemini-4-carbon (roster route). Tool calls reported: 54, zero writes.

* Verdict: Conditional
* Risk: Medium
* Blocking issues: none

## Conditions

1. C1: Make `technical-writer` conditional for Track A (it is in neither `azure-migrate` Adds nor `modernization`); assign the default Customer and Partner Handback Table to an always-seeded Adds owner (`modernizer` under `.copilot-tracking/plans/` or `azure-architect` under `docs/architecture/`). Treat `cost-manager` (Deliverable Root is `-`) as a return-only specialist dispatch whose structured TCO is folded into `modernizer` or `azure-architect` artifacts, matching `cloud-native-blueprint.md`.
2. C2: Mirror `cloud-native-blueprint.md` in `azure-migrate-blueprint.md`: unified Runtime Evidence Table across workflows (a)-(e); explicit `#298` target binding (`--subscription`/`--tenant`, fail closed on ambiguity); Azure Migrate/RVTools exports as untrusted read-only data; placeholder redaction. The three new External Cast Blocklist rows must use valid 4-column `Kind` values (`skill` or `plugin`) naming exact audited resources; correct the Related Issue Touchpoints for #127, #278, #118 and #119.
3. C3: During hot-file compaction, change only lines free of `MUST|NEVER|Never|Always|must not` tokens and Markdown headings (`Measure-SquadPerformance.ps1:536-550` hashes whole lines); keep the substring `zero registered skills in v1` asserted by `PackRegistry.Tests.ps1:1803`; keep 0 B delta on `00-index.md` and the Scribe D7-5 files.
4. C4: Fix the nonexistent Studio test path (use `node --test tests/tier0/squad-studio/studio.test.mjs`); honour the real ordering D02 -> D04 (`Build-SquadPlugin.Tests.ps1`) and D04 -> D05 (`.changes/unreleased/...` referenced by `data-release-change`); one `prompt-engineer` row owns D02 and D03.
5. C5: Keep every inline `<code>` span in `main`, every external `http(s)` link and every `data-release-change` attribute identical and identically ordered between `docs/usage.html` and `docs/fr/usage.html` (`scripts/check-docs.mjs:48-55`).

## Suggested follow-ups

1. Add a compact azure-migrate Track A/B guard to `squad-implementor.agent.md` and a cue in the roster-catalog Cast Catalog, mirroring `cloud-native`.
2. Keep `postgresql-best-practices` deferred until upstream ships an isolated read-only skill directory without `.mcp.json`.
3. Align #290, #298, #299, #278, #118 and #119 as they land.
