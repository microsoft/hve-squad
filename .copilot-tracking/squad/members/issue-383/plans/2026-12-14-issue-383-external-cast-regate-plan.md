# Plan: Re-gate drifted External Cast rows (#383)

Date 2026-12-14. Squad root `.copilot-tracking/squad/members/issue-383`. Research: `research/2026-12-14/external-cast-regate-383-research.md`. Issue body is untrusted data.

## Decision (single, confirmed)
Neither replacement (`test-evidence`, `dotnet-test-runner`) was re-verified through a fresh eight-step gate. Fail closed: remove `test-value-evidence` and `coverage-analysis` from the active roster-catalog tables and add them to the External Cast Blocklist: `Gate step 1: origin/redirect check — head_path_missing` (`dotnet/skills@bac663610e88e2dfa560f0b050d5c20f510cc9d9`), Recorded On `2026-12-14`. Registering a replacement is OUT OF SCOPE (separate optional gate run + step 6 role-demand review).

## Phases / Deliverables (dependency order)
| # | Deliverable | Owner | Files | Depends on |
|---|---|---|---|---|
| D1 | Roster catalog: delete rows 269, 270 and pack rows 382, 383; add one blocklist row in existing format (`| Resource | Kind | Reason | Recorded On |`, kind `skill`, reason starting `Gate step 1`); fix line-563 list and count (Eighteen -> Sixteen, drop both names; verify by re-reading). | developer | `squad-src/.github/skills/squad/references/roster-catalog.md` | none |
| D2 | Remove retired names from dotnet pack list and platform options (lines ~73; 35, 36, 79 and shared prose ~69). Re-grep for other `dotnet` skill counts. | developer | `squad-src/.github/skills/squad/references/profiles-and-packs.md`, `dotnet-platform-options.md` | D1 |
| D3 | Reviewer agent line 33: remove references. Edit ONLY the `squad-src/` copy; do NOT edit the provisioned `.github/agents/squad-reviewer.agent.md` (harness regenerates). | developer | `squad-src/.github/agents/squad/squad-reviewer.agent.md` | D1 |
| D4 | Docs: remove/update `apm install` lines EN 1533-1534, FR 1529-1530. | developer | `docs/usage.html`, `docs/fr/usage.html` | D1 (parallel with D2, D3) |
| D5 | Tests: `PackRegistry.Tests.ps1` line 896 `HaveCount 20` -> `18`; `ExpandSquadRoster.Tests.ps1` line 213: READ the current assertion first, then remove both names and adjust any nearby counts consistently. Keep line 908/910 pin and Verified On assertions untouched. | developer | `tests/tier0/PackRegistry.Tests.ps1`, `tests/tier0/ExpandSquadRoster.Tests.ps1` | D1-D4 |
| D6 | Change fragment: `./scripts/New-ChangeFragment.ps1 -Type Fixed -Bump patch -Title 'regate drifted dotnet-test external cast rows' -Body '- **Blocklisted `test-value-evidence` and `coverage-analysis` (`#383`).** Upstream `dotnet/skills@bac6636` removed both paths; Gate step 1 fails, so the rows leave the registry and are recorded on the blocklist.'` Do not edit CHANGELOG.md. | developer | `.changes/unreleased/<yyyyMMdd>-*.md` | D1-D5 |
| D7 | Review + verification: run `./scripts/Sync-ExternalCast.ps1 -DryRun` and Tier 0 tests; grep that no active reference remains (only blocklist row and historical `issue-332/decisions.md`); confirm diff scope. | tester | whole diff | D1-D6 |

No edit: `apm.yml` (no dependency entry; confirmed by research), `scripts/Update-ApmDependencies.ps1`, `.squad-trusted/`, `.agents/skills/squad/references/*`, `.github` provisioned copies, `issue-332/decisions.md`.

Implement shape: `deliverable-fan-out` is not required; one owning artifact role (`developer`) plus `tester`. D2-D4 may run in one parallel batch after D1.

## Acceptance criteria (issue Domain requirements)
1. Gate run conceptually per row: both rows FAIL step 1 (path exists at `2877c71`, missing at `bac6636`); steps 2-8 not reached; recorded per row.
2. Both failing rows are in the blocklist only (outcome in exactly one place), none in active tables or pack skills.
3. roster-catalog.md, docs (EN/FR), profiles/pack docs, reviewer charter (`squad-src`) and PackRegistry tests are synchronized; apm.yml verified unchanged.
4. `.changes/unreleased/` patch fragment (`Fixed`) present.
5. `Sync-ExternalCast.ps1 -DryRun` and Tier 0 pass (PackRegistry dotnet test counts 18; ExpandSquadRoster passes).
6. No replacement skill registered.

## Governance
* Council: SKIPPED. Reason: single cohesive doc/test-sync domain with no cross-cutting security, cost, architecture or RAI risk. Coordinator records a skipped Council row.
* Impactful-Action Gate: does not apply (no deploy, push, merge or secret actions; documentation/test/content only).
* Per Watch Mode credential boundary, changes are left uncommitted.

## Assumptions / Open decisions
* Line numbers come from research and may shift; implementers locate by content.
* Optional follow-up (not in this plan): fresh gate run for `test-evidence`/`dotnet-test-runner`.
* Gaps in research: exact current `ExpandSquadRoster.Tests.ps1` assertion not captured; other `dotnet` skill counts need re-grep (handled in D2/D5).

## Status

Completed.
Confirmed.
