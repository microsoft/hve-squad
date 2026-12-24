<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
# External Cast re-gate research: issue #406

## Issue summary

Issue microsoft/hve-squad#406 was raised by the Sync External Cast automation on 2026-12-21. One registered row drifted and needs Verification Gate re-review.

* Role and tier: `tester`, `opt-in`.
* Resource: `exp-mock-usage-analysis`, origin `dotnet/skills`.
* Pinned SHA: `2877c71`. Reported upstream HEAD: `33c0c74`. Verified On: `2026-11-12` (39 days old).
* Reported hazard: `head_path_missing` for `plugins/dotnet-experimental/skills/exp-mock-usage-analysis/SKILL.md`.

## Current registration

`squad-src/.github/skills/squad/references/roster-catalog.md` line 270, in the `dotnet` pack's Registered External Cast table. The columns are paraphrased because the note column is long:

* Role `tester`, tier `opt-in`, resource `exp-mock-usage-analysis`, kind `skill`.
* Origin: `dotnet/skills` (`vendor-official`), path `plugins/dotnet-experimental/skills/exp-mock-usage-analysis/SKILL.md`.
* Install command: `apm install dotnet/skills/plugins/dotnet-experimental/skills/exp-mock-usage-analysis#2877c712edc20643b72f64e2983b168e6661d607 --target copilot`.
* Licence: MIT.
* Notes: preview/experimental, explicit preview approval required (`dotnet-experimental`).

## Independent gate step 1 (origin and redirect check)

Method: I resolved HEAD with `git ls-remote https://github.com/dotnet/skills HEAD`. A shallow blob-less clone was denied by the sandbox, so I read the upstream tree through the public GitHub git-trees API (`recursive=1`, not truncated, 5773 entries) plus raw-content probes.

* Resolved HEAD: `33c0c744b09ba5c8c0f73b0ec12cbedbc8806412`. It matches the issue, so upstream has not moved further.
* Raw fetch of `plugins/dotnet-experimental/skills/exp-mock-usage-analysis/SKILL.md` at that SHA returned HTTP 404.
* The tree has no `plugins/dotnet-experimental` directory. The `plugins/` children are: `dotnet`, `dotnet-advanced`, `dotnet-ai`, `dotnet-aspnetcore`, `dotnet-blazor`, `dotnet-data`, `dotnet-diag`, `dotnet-maui`, `dotnet-msbuild`, `dotnet-nuget`, `dotnet-template-engine`, `dotnet-test`, `dotnet-test-migration`, `dotnet-upgrade`, `dotnet-winforms`, `dotnet11`.
* No path under `plugins/` contains `exp-` or `mock`. Case-insensitive `mock` matches only `docs/dotnet-experimental/exp-mock-usage-analysis-design-notes.md`, a design-notes document and not an installable skill. A sibling `exp-test-maintainability-design-notes.md` sits next to it.
* The `dotnet-test` plugin now lists `dotnet-test-runner`, `dotnet-testability`, `test-authoring`, `test-evidence` and `test-review`. None is a renamed mock-usage analyser, and I did not read their contents. Any successor identification would need a separate review and is out of scope.

**Result: step 1 fails (`head_path_missing`).** The issue's claim is confirmed. The pinned install path cannot be re-pinned to HEAD. The `dotnet-experimental` plugin is gone, and the skill has no discoverable successor. Steps 2-8 are not applicable, which matches the #383 precedent.

## Precedent

The Blocklist row at `roster-catalog.md` line 515 (2026-12-14) covers `test-value-evidence` and `coverage-analysis`. It uses the form "Verification Gate step 1: origin/redirect check — `head_path_missing`. Upstream ... no longer carries `<path>` at head `<sha>`, so the pinned ... install path has drifted | date". The Blocklist heading is at line 457, with entries around lines 460-520.

## Edit surface for the Plan stage

Primary file:

* `squad-src/.github/skills/squad/references/roster-catalog.md`
  * Line 270: delete the Registered row.
  * Line 381: delete `| dotnet | exp-mock-usage-analysis |` from the References Index.
  * Line 560: edit the prose. It currently says "Sixteen core official skills ... and two separately approved preview skills (... `exp-mock-usage-analysis` from `dotnet-experimental`) passed disposable APM install". Reduce it to one preview skill and mention the new blocklist entry.
  * Blocklist table: add `exp-mock-usage-analysis | skill | Verification Gate step 1: origin/redirect check — head_path_missing, head 33c0c74 ... | 2026-12-21`.

Synchronized copies and prose found by grep (none of these was edited by me):

* `squad-src/.github/skills/squad/references/dotnet-platform-options.md`: lines 36 (job table row), 52 and 58 ("eighteen" counts), 57 (dotnet-experimental note), 67 and 91 (paragraph about the skill). The counts become seventeen.
* `squad-src/.github/skills/squad/references/profiles-and-packs.md`: line 73 (pack skill list) and line 87 ("eighteen core entries").
* `squad-src/.github/agents/squad/squad-reviewer.agent.md` line 33 (`.NET` pack skills; the `exp-mock-usage-analysis` mention needs removal or rewording). Other charters that say "user explicitly approved the preview" (`squad-modernization-planner`, `squad-implementor`) are asserted by tests and need a check.
* `tests/squad-behavior-contract.md` line 342 (SRC-15 names `exp-mock-usage-analysis`).
* `docs/usage.html` lines 1932, 1942, 1946 and `docs/fr/usage.html` lines 1958, 1968, 1972: the install command block and guidance.
* `workshop/src/content.ts` line 609 and `content.fr.ts` line 550 say "20 pinned official dotnet/skills entries" and list names. Check whether the count and the name list need updating.
* `apm.yml`: no `exp-mock-usage-analysis` or `dotnet-experimental` entry, so `Update-ApmDependencies.ps1` needs no change for this row.
* The root `.agents/skills/squad/references/*`, `.github/agents/squad-reviewer.agent.md` and `.squad-trusted/` hold mirrored copies of the above. They are likely generated or synced, so confirm the sync flow. Do not hand-edit `.squad-trusted`.
* `CHANGELOG.md` line 187 is historical and should stay unchanged.

Tier 0 tests that currently assert the row exists:

| File and line | Assertion | Change needed? |
| --- | --- | --- |
| `PackRegistry.Tests.ps1` 915-919 | Loop over `migrate-dotnet10-to-dotnet11` and `exp-mock-usage-analysis`, requiring exactly one row with 'Preview' and 'explicit preview approval' | Yes. Remove `exp-mock-usage-analysis` from the loop. |
| `PackRegistry.Tests.ps1` 969 | Docs must match the `exp-mock-usage-analysis#2877c71...` command | Yes. Remove that assertion and update the docs accordingly. |
| `PackRegistry.Tests.ps1` (elsewhere) | Counts of dotnet pack skills (likely 18) and the `dotnet-skills-2877c71` marker | Check the counts. The marker stays because other rows keep that SHA. |
| `CoordinatorRuntime.Tests.ps1` 479, 504-506, 514, 518-522, 539-546 | Pack resource context, decisions, `-Resource` subset install, and the `@($allReceipt.resources) | Should -HaveCount 18` at about line 534 | Yes. Remove the row and the subset test, retarget it to another preview skill if one is wanted, and change the count to 17. |
| `ExpandSquadRoster.Tests.ps1` 214, 1151 | Skill list and a `declined` receipt | Yes, probably. Both assume the resource exists in the catalog. |
| `WatchMode.Tests.ps1` 2458 | Filter excluding it from default install | Yes, probably. The `Where-Object` filter becomes a no-op and can be removed. |

## Sync-ExternalCast.ps1 counting behavior

* The script parses only Registered External Cast table rows, which must have exactly 12 split cells (10 columns), and reports `total_rows=$rows.Count`. The Blocklist table is not counted.
* Removing the row therefore changes the dry-run `Total registered rows` from 154 to 153. Blocklist additions have no effect on the count.
* `-DryRun` suppresses catalog writes. It still emits a summary and `needs_review_count`, which should fall by one.
* The summary reports the total, auto-renewed, escalated and overdue counts.

## Change fragment format

Format example: `.changes/unreleased/20261220-apm-installation-compatibility.md`. The `20261214-re-gate-...` fragment from #383 is not present on this branch.

* YAML front matter with `bump: patch` and `type: fixed`.
* Then the Microsoft licence HTML comment, then bullet text.
* Filename pattern: `YYYYMMDD-slug.md`, for example `20261221-re-gate-drifted-external-cast-rows-for-406.md`.
* `scripts/New-ChangeFragment.ps1` parameters: `-Type` (Added, Changed, Deprecated, Removed, Fixed, Security), `-Bump` (major, minor, patch), `-Title`, plus further optional parameters that I did not read. The issue asks for patch, and `Removed` or `Changed` fits better than `Fixed`.

## Tier 0 commands

From the repo root, run `pwsh -c "Invoke-Pester -Path tests/tier0/PackRegistry.Tests.ps1 -Output Detailed"`. Do the same for `ExpandSquadRoster`, `WatchMode` and `CoordinatorRuntime`. Run the whole tier with `Invoke-Pester -Path tests/tier0`. Also run `./scripts/Sync-ExternalCast.ps1 -DryRun`. Check `package.json` for a Tier 0 npm alias before the final run.

## Finding

**Move `exp-mock-usage-analysis` to the External Cast Blocklist. Do not renew it.**

* Reason: gate step 1 fails with `head_path_missing` at upstream HEAD `33c0c744b09ba5c8c0f73b0ec12cbedbc8806412`, dated 2026-12-21.
* Evidence: the `dotnet-experimental` plugin is absent, and no installable successor exists.
* Consequence: the pinned `2877c71` install command is dead. Registered rows, docs, tests and counts that reference it must be removed, as listed above.
* Open point: the dry-run total goes from 154 to 153, and the "eighteen" and "twenty" resource counts in prose and tests need a consistent update to seventeen and nineteen.
