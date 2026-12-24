<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
# Plan: re-gate External Cast row `exp-mock-usage-analysis` (issue #406)

Research: `.copilot-tracking/squad/members/issue-406/research/2026-12-21/external-cast-regate-406-research.md`.

## Decision

Verification Gate step 1 fails (`head_path_missing`) at upstream head `33c0c744b09ba5c8c0f73b0ec12cbedbc8806412`. The `plugins/dotnet-experimental` directory is gone and there is no successor. Move the row to the Blocklist. Steps 2-8 do not apply. This follows the #383 precedent.

## Governance

* Council: **not applicable.** This is a single-domain documentation, governance and test-sync change. It has no cross-cutting architecture, security, cost or RAI risk, the same as #383. The coordinator can skip Stage 3.
* Never edit `.squad-trusted/`. It is a read-only pinned trusted checkout for Watch Mode verification and is gitignored.
* Do not edit `CHANGELOG.md` (line 187 is history) or `apm.yml` (it has no entry for this row).
* Stay inside the scope above. Do not hunt for a successor skill.

## Phases

### Phase 1: mirror check (first, read-only)

Root `.agents/` and `.github/**` are gitignored, and no files under `.agents/` are tracked. They are generated or provisioned copies. Confirm by reading `scripts/Build-SquadPlugin.ps1` and `scripts/Set-SquadSelfRefPin.ps1`. Edit only the tracked sources under `squad-src/`, `docs/`, `workshop/` and `tests/`. Do not hand-edit `.agents/`, `.github/agents/squad-reviewer.agent.md` or `.squad-trusted/`. If a test reads the mirror rather than the source, record that and regenerate through the script. Never patch the mirror by hand.

### Phase 2: `roster-catalog.md`

File: `squad-src/.github/skills/squad/references/roster-catalog.md`.

* Delete the Registered External Cast row for `exp-mock-usage-analysis` (about line 270).
* Delete the References Index entry `| dotnet | exp-mock-usage-analysis |` (about line 381).
* Edit the "Sixteen core official skills ..." paragraph (about line 560). Keep one separately approved preview skill (`migrate-dotnet10-to-dotnet11`). Drop the `exp-mock-usage-analysis` mention and the `dotnet-experimental` reference. Point to the new blocklist entry. Fix any total that included it.
* Add a Blocklist row, copying the column format and wording of the 2026-12-14 `test-value-evidence`/`coverage-analysis` row (about line 515): `exp-mock-usage-analysis | skill | Verification Gate step 1: origin/redirect check — head_path_missing. Upstream dotnet/skills no longer carries plugins/dotnet-experimental/skills/exp-mock-usage-analysis/SKILL.md at head 33c0c74, so the pinned 2877c71 install path has drifted | 2026-12-21`.

### Phase 3: synchronized locations

Grep each file for `exp-mock-usage-analysis`, `dotnet-experimental`, `eighteen`, `18`, `twenty` and `20`. Make these changes, and confirm every other count by reading it in context:

| File | Change |
| --- | --- |
| `squad-src/.github/skills/squad/references/dotnet-platform-options.md` | Remove the job-table row (~36). Change "eighteen" to "seventeen" (~52, 58). Reword the `dotnet-experimental` note (~57) and the paragraphs (~67, 91) to name only the remaining preview skill. |
| `squad-src/.github/skills/squad/references/profiles-and-packs.md` | Remove the skill from the pack list (~73). Change "eighteen core entries" to "seventeen" (~87). |
| `squad-src/.github/agents/squad/squad-reviewer.agent.md` | Remove or reword the `.NET` pack mention (~33). Check that the "user explicitly approved the preview" charter wording in `squad-modernization-planner` and `squad-implementor` still passes the tests. |
| `tests/squad-behavior-contract.md` | SRC-15 (~342): remove the skill name and keep the remaining preview skill. |
| `docs/usage.html` (~1932, 1942, 1946) and `docs/fr/usage.html` (~1958, 1968, 1972) | Remove the install-command block line and guidance for the skill. Keep the English and French versions equivalent. |
| `workshop/src/content.ts` (~609) and `content.fr.ts` (~550) | The "20 pinned official dotnet/skills entries" count and name list: change to 19 and drop the name only if the figure includes this row. Otherwise leave it and note why. |

### Phase 4: Tier 0 tests (`tests/tier0/`)

| File | Change |
| --- | --- |
| `PackRegistry.Tests.ps1` | Loop at ~915-919: drop `exp-mock-usage-analysis`, leaving `migrate-dotnet10-to-dotnet11`. Remove the docs assertion for the `exp-mock-usage-analysis#2877c71...` command (~969). Review hard-coded dotnet pack counts (18 to 17). Keep the `dotnet-skills-2877c71` marker. Optionally assert the Blocklist row exists. |
| `CoordinatorRuntime.Tests.ps1` | ~479, 504-506, 514, 518-522, 539-546: remove the row from pack resource context and decisions. Retarget the `-Resource` subset install to another preview/opt-in skill, or delete it. Change the `HaveCount 18` (~534) to 17. |
| `ExpandSquadRoster.Tests.ps1` | ~214: remove it from the skill list. ~1151: retarget the `declined` receipt to a still-registered resource, or delete the case. |
| `WatchMode.Tests.ps1` | ~2458: remove the now no-op `Where-Object` exclusion. Check that the default-install expectation still holds. |

### Phase 5: change fragment

```powershell
./scripts/New-ChangeFragment.ps1 -Type Changed -Bump patch `
  -Title 're-gate-drifted-external-cast-rows-for-406' `
  -Body 'Move the External Cast row `exp-mock-usage-analysis` to the Blocklist after Verification Gate step 1 failed (`head_path_missing`): upstream `dotnet/skills` removed `plugins/dotnet-experimental` at head 33c0c74. Update dependent catalog counts, docs and Tier 0 tests (#406).'
```

Expected output: `.changes/unreleased/20261221-re-gate-drifted-external-cast-rows-for-406.md`. It has front matter `bump: patch` and `type: changed`, then the Microsoft licence comment, then a bullet. This matches `20261220-apm-installation-compatibility.md`. If the script's `-Title`/`-Body` parameters differ, read `Get-Help` and adapt. Keep the output identical in shape.

### Phase 6: verification (acceptance)

1. `./scripts/Sync-ExternalCast.ps1 -DryRun`. Expect `Total registered rows` to drop 154 to 153 and `needs_review_count` to drop by one. Blocklist rows are not counted.
2. Each file on its own: `pwsh -c "Invoke-Pester -Path tests/tier0/<File> -Output Detailed"` for `PackRegistry.Tests.ps1`, `CoordinatorRuntime.Tests.ps1`, `ExpandSquadRoster.Tests.ps1` and `WatchMode.Tests.ps1`.
3. All four together, then `tests/tier0` as a whole. Check `package.json` for a Tier 0 alias.
4. Final `grep -rn exp-mock-usage-analysis` over tracked files. Only the Blocklist row, the fragment, the change history and `.copilot-tracking` may remain.

## Assumptions and risks

* `.agents/` and `.github/` mirrors are generated and not tracked. Phase 1 confirms this.
* Counts such as 18 and 20 may be derived from several sources. Judge each by context.
* If the sandbox blocks pwsh or Pester, the developer must report that and not claim a pass.

## Deliverables (execution order)

| # | Deliverable | Owner | Artifact | Depends on |
| --- | --- | --- | --- | --- |
| D1 | Mirror/sync-flow check, recorded in the change summary | developer | note in change record | none |
| D2 | Catalog edits: row removal, index entry, prose, Blocklist row | developer | `roster-catalog.md` | D1 |
| D3 | Synchronized prose and doc edits | developer | `dotnet-platform-options.md`, `profiles-and-packs.md`, `squad-reviewer.agent.md`, `squad-behavior-contract.md`, both `usage.html`, `content.ts`/`content.fr.ts` | D2 |
| D4 | Tier 0 test updates | developer | four `tests/tier0/*.Tests.ps1` files | D2, D3 |
| D5 | Change fragment | developer | `.changes/unreleased/20261221-re-gate-drifted-external-cast-rows-for-406.md` | D2 |
| D6 | Run verification commands | developer | recorded command output | D2-D5 |
| D7 | Review against this plan and the acceptance checks | tester | review under `reviews/` | D6 |

Implement shape: `deliverable-fan-out` is not needed. D2-D6 touch coupled counts, so one `developer` build is best, followed by `tester` review. Only the `developer` and `tester` roles are involved.
