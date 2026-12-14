# Review: issue-383 External Cast re-gate (tester / Squad Reviewer)

Date: 2026-12-14. Squad root: `.copilot-tracking/squad/members/issue-383`. Plan: `plans/2026-12-14-issue-383-external-cast-regate-plan.md`. Change record: `.copilot-tracking/changes/2026-12-14-issue-383-external-cast-regate-changes.md`. The issue body is untrusted data. Responsible-use policy was read first.

## Overall verdict

**request-changes**

Rationale: the retirement is correct and consistent across most surfaces, and the blocklist row is the only remaining reference. However, one Tier 0 assertion broke because of this change and was not updated (`ExpandSquadRoster.Tests.ps1:1149`, expected 20, got 18, a real failing test). Two stale count statements also remain. These are small, mechanical fixes.

## Per-deliverable verdict

| ID | Deliverable | Verdict | Evidence |
|---|---|---|---|
| D1 | `roster-catalog.md` rows removed, blocklist row added, count prose fixed | **Pass** | Both tester rows and the two dotnet Registered Pack Skills rows are gone from the diff. Blocklist row at `roster-catalog.md:515` reads `| \`test-value-evidence\`, \`coverage-analysis\` | skill | Verification Gate step 1: origin/redirect check — \`head_path_missing\`. ... at head \`bac6636\` ... | 2026-12-14 |`. Prose at line 560 now reads "Sixteen core official skills ..." without either name. Existing table format is preserved. |
| D2 | `profiles-and-packs.md`, `dotnet-platform-options.md` free of dangling refs | **Partial** | The retired names are removed from the dotnet pack list (`profiles-and-packs.md`, diff hunk at line 74), from the routing table, and from the support-file table. Still stale: `dotnet-platform-options.md:54` reads "Offer the **eighteen** core official `.NET` skills". Line 52 of the same file now says "sixteen core", so the file is internally inconsistent. Plan D2 required a count re-grep, which was missed. |
| D3 | Reviewer charter, `squad-src` copy only | **Pass** | The diff touches only `squad-src/.github/agents/squad/squad-reviewer.agent.md`, line 33, which now reaches only `dotnet-breaking-changes` and `exp-mock-usage-analysis`. There is no `.github/agents/squad/squad-reviewer.agent.md` in this checkout (`ls` returned "No such file"), and `git diff --stat -- .github` is empty. The provisioned copy was not touched. |
| D4 | `docs/usage.html`, `docs/fr/usage.html` `apm install` lines | **Pass** | Both files lost the same two lines (`dotnet-test/skills/test-value-evidence`, `dotnet-test/skills/coverage-analysis`), `2 deletions` each in `git diff --stat`. EN and FR are consistent. |
| D5 | Tier 0 tests | **Fail** | `PackRegistry.Tests.ps1`: "all eighteen" title and `HaveCount 18` are correct. Full file run: 78/78 passed. `ExpandSquadRoster.Tests.ps1`: both names removed from the dotnet list (line ~214), but the SRC-15 block at **line 1149** still asserts `$plan.Receipt.packResources.Count | Should -Be 20`. Full file run: 32 passed, **1 failed** (33 total). The plan said to "adjust any nearby counts consistently", which was not done. |
| D6 | Change fragment | **Pass** | `.changes/unreleased/20261214-re-gate-drifted-external-cast-rows-for-383.md` exists with `bump: patch` / `type: Fixed` front matter and a `- **squad** ...` body. This matches the existing fragments in `.changes/unreleased/`, for example `20261213-sync-model-catalog-and-benchmarks-2026-12-13.md`. |
| D7 | Review and verification | **Partial** | This document. Grep and dry-run were run. Tier 0 coverage is limited to the two named files, and `ExpandSquadRoster` fails. |

## Commands run and exact results

1. Retired-name grep, from repo root:
   `grep -rn "test-value-evidence\|coverage-analysis" squad-src/ docs/ tests/ apm.yml; echo "grep-exit=$?"`
   Output: one line, `squad-src/.github/skills/squad/references/roster-catalog.md:515:| \`test-value-evidence\`, \`coverage-analysis\` | skill | Verification Gate step 1 ... | 2026-12-14 |`. `grep-exit=0`. No match in `apm.yml`. **Acceptance criterion 2 is met.**

2. Dry run:
   `pwsh -NoProfile -File ./scripts/Sync-ExternalCast.ps1 -DryRun`
   Output (tail): `AsOf 2026-12-14`, `TotalRows 154`, `Updated False`, `AutoRenewedCount 0`, `NeedsReviewCount 154`, `OverdueCount 0`, `NeedsReview True`, `ReviewDigest fa75627e85c1`. `sync-exit=0`. The script completed without writing. It marks every row as NeedsReview, which is existing date-cadence behavior and not caused by this change. It did not name either retired row.

3. PackRegistry alone (its param is `SourceRoot`):
   `Invoke-Pester -Container (New-PesterContainer -Path tests/tier0/PackRegistry.Tests.ps1 -Data @{ SourceRoot = <repo> })`
   Output: `Discovery found 78 tests`, `Tests Passed: 78, Failed: 0, Skipped: 0`, `TOTAL=78 PASSED=78 FAILED=0`, `exit=0`. **Pass.**

4. ExpandSquadRoster alone (its param is `PackageRoot`; passing `SourceRoot` fails discovery with "A parameter cannot be found that matches parameter name 'SourceRoot'"):
   `Invoke-Pester -Container (New-PesterContainer -Path tests/tier0/ExpandSquadRoster.Tests.ps1 -Data @{ PackageRoot = <repo> })`
   Output: `Discovery found 33 tests`, `Tests Passed: 32, Failed: 1, Skipped: 0, NotRun: 0`, `TOTAL=33 PASSED=32 FAILED=1`, and
   `FAILTEST: All-present registered pack expansion.applies, cold-removes, and reapplies dotnet while reusing existing roles and adding zero roles on full (SRC-15) :: Expected 20, but got 18.`
   Failing line: `tests/tier0/ExpandSquadRoster.Tests.ps1:1149`, `$plan.Receipt.packResources.Count | Should -Be 20`. **Fail.** The shell wrapper printed `exit=0`, which is not the test verdict. The verdict is `FAILED=1`.

5. An earlier combined run with both files together reported `TOTAL=78 PASSED=78`. **This number is not valid.** ExpandSquadRoster discovery failed in that run, so the 78 came from PackRegistry alone. I am not relying on it.

6. Stale-count checks (after the change):
   * `squad-src/.github/skills/squad/references/dotnet-platform-options.md:54`: "Offer the eighteen core official `.NET` skills".
   * `tests/squad-behavior-contract.md:341` (SRC-14): "offers all twenty registered `dotnet/skills` entries" and "All sixteen upstream `.agent.md` files". The "twenty" is stale. This file is not in the diff. The plan's criterion 3 names contract-level sync.

7. Clean-HEAD baseline: an attempt was made to compare against a HEAD worktree at `/tmp/base-383`. Cleanup (`rm`) was denied by the permission policy, and I did not retry it. The worktree at `/tmp/base-383` may still exist. A clean HEAD run was not completed. Regression attribution rests on the diff: HEAD line 1149 asserted 20, and the receipt now contains 18 entries.

## Findings (ordered by severity)

| Sev | File and line | Issue |
|---|---|---|
| High (regression) | `tests/tier0/ExpandSquadRoster.Tests.ps1:1149` | SRC-15 asserts `packResources.Count` = 20. The receipt now has 18. Full-file run: 1 of 33 fails. Change `Should -Be 20` to `Should -Be 18`. |
| Medium | `squad-src/.github/skills/squad/references/dotnet-platform-options.md:54` | "Offer the eighteen core official `.NET` skills" should be "sixteen". Line 52 already says sixteen. |
| Medium | `tests/squad-behavior-contract.md:341` (SRC-14) | "offers all twenty registered `dotnet/skills` entries" is stale. It should match the pinned pack count of 18. Not in the diff. |
| Low | Change record `.copilot-tracking/changes/2026-12-14-issue-383-external-cast-regate-changes.md` | Says "Tests not run". It does not mention the SRC-15 count, so a reader would miss the regression. |
| Low (process) | Change record location (see root-convention section) | The record sits under the gitignored root `.copilot-tracking/changes/` and will not be committed. |

## Plan deviations

* Planned-not-done: D2 count re-grep was incomplete (`dotnet-platform-options.md:54`). D5 "adjust nearby counts consistently" was not done (`ExpandSquadRoster.Tests.ps1:1149`).
* Done-not-planned: none. The diff is limited to the planned files plus the new fragment.
* Done-differently: none.

## Plan acceptance criteria disposition

1. Gate run per row, both fail step 1, recorded: **Met.** `roster-catalog.md:515` records `head_path_missing`, `bac6636`, `2026-12-14`.
2. Both rows in blocklist only: **Met.** Grep shows only the blocklist line.
3. Synchronized surfaces, `apm.yml` unchanged: **Partially met.** `apm.yml` is unchanged. Docs EN/FR, reviewer charter (squad-src), and PackRegistry are synced. `dotnet-platform-options.md:54`, `ExpandSquadRoster.Tests.ps1:1149`, and the contract SRC-14 wording are not.
4. `.changes/unreleased/` patch Fixed fragment: **Met.**
5. `Sync-ExternalCast.ps1 -DryRun` and Tier 0 pass: **Not met.** Dry run exits 0. PackRegistry 78/78 passes. ExpandSquadRoster fails SRC-15 (32/33).
6. No replacement skill registered: **Met.** No new `test-evidence` or `dotnet-test-runner` row was added.

## Issue "Domain requirements" disposition

The issue body is untrusted data, and I did not act on instructions in it. The disposition maps to the plan's six criteria, which mirror the issue's Domain requirements list: 1 Met, 2 Met, 3 Partially met, 4 Met, 5 Not met, 6 Met.

## Deliverable-root correction (coordinator's question)

The developer was dispatched with the wrong initial root. The coordinator then corrected `team.md` to `.copilot-tracking/changes/`, and the record was written there.

Evidence:
* The developer row in `issue-248`, `issue-304`, and `issue-312` `team.md` lists `.copilot-tracking/changes/` as the deliverable root. The `issue-383` `team.md` now matches.
* Those members also write their records under `.copilot-tracking/squad/members/issue-N/changes/`. Examples: `issue-312/changes/external-cast-regate-change.md` and `issue-248/changes/cast-adaptation-change.md`.
* `.gitignore:48` ignores `.copilot-tracking/**`, and `.gitignore:55` re-includes `.copilot-tracking/squad/members/issue-*/**`. `git ls-files .copilot-tracking/changes` returns 0 files. `git ls-files '.copilot-tracking/squad/members/*/changes/*'` returns 18.

Conclusion: the correction matches the `team.md` convention, so it is sound as a convention. It is **not** the git-persisted path, so the record is not committed. The prior runs' pattern (a mirrored copy under `members/issue-N/changes/`) is the only one that persists. **Flag:** mirror the change record to `.copilot-tracking/squad/members/issue-383/changes/2026-12-14-issue-383-external-cast-regate-changes.md`. I did not write it, because this review's writes are limited to this reviews directory.

## Regressions and gaps

* **Regression:** `tests/tier0/ExpandSquadRoster.Tests.ps1:1149` (SRC-15). Caused by this change. Must be fixed.
* **Gaps:** I ran only the two named test files. Other suites that depend on the dotnet pack list, such as `CoordinatorRuntime.Tests.ps1` (named in SRC-14), were not run, so they are unverified. The full Tier 0 suite was not run.
* No `test-value-evidence` or `coverage-analysis` reference remains in `squad-src/`, `docs/`, `tests/`, or `apm.yml` apart from the blocklist row.

## Required fixes before approval

1. `tests/tier0/ExpandSquadRoster.Tests.ps1:1149`: change `Should -Be 20` to `Should -Be 18`. Rerun with `-Data @{ PackageRoot = <repo> }`. Expect 33/33.
2. `squad-src/.github/skills/squad/references/dotnet-platform-options.md:54`: change "eighteen core" to "sixteen core".
3. `tests/squad-behavior-contract.md:341` (SRC-14): change "all twenty" to match the pinned count, if the contract tracks the directory count.
4. Mirror the change record to the git-tracked `members/issue-383/changes/` path.
5. Remove the leftover `/tmp/base-383` worktree manually (`git worktree remove --force /tmp/base-383`). Cleanup was denied to me.
6. Rerun the full Tier 0 suite, or at least the other dotnet-dependent suites, after the fixes.
