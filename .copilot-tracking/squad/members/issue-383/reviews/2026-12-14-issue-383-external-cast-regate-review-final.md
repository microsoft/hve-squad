# Final Re-Review: issue-383 External Cast Re-Gate

* Squad root: `.copilot-tracking/squad/members/issue-383`
* Role: tester (Squad Reviewer)
* Watch Mode run: `autopilot-run-49233861290`
* Prior review: `.copilot-tracking/squad/members/issue-383/reviews/2026-12-14-issue-383-external-cast-regate-review.md` (request-changes)
* Remediation record: `.copilot-tracking/changes/2026-12-14-issue-383-external-cast-regate-changes.md` (Remediation round)

Verdict: approve-with-notes

## Remediation Items

| # | Item | Result | Evidence |
|---|---|---|---|
| 1 | `tests/tier0/ExpandSquadRoster.Tests.ps1` packResources.Count 20 -> 18 | Pass | Line 1149 reads `$plan.Receipt.packResources.Count \| Should -Be 18`. No `-Be 20` remains in the file. The Pester run passed 33/33. |
| 2 | `dotnet-platform-options.md` "eighteen core" -> "sixteen core" | Pass | Line 54 now reads "Offer the sixteen core official `.NET` skills". Line 52 still says `Registered Pack Skills` maps "all eighteen `.NET` skills" with "sixteen core ... and two separately approved preview entries". Line 58 says "All eighteen entries install". The counts are consistent (16 core + 2 preview = 18). No "eighteen core" remains. |
| 3 | `tests/squad-behavior-contract.md` SRC-14 "all twenty" -> "all eighteen" | Pass | Line 341 reads "offers all eighteen registered `dotnet/skills` entries". No "all twenty" remains. |

## Test Commands and Results

Pester 5.9.0 with `New-PesterContainer` and absolute paths. The bare hashtable form of `Invoke-Pester -Script` failed discovery and was not counted.

1. `pwsh -NoProfile` with `New-PesterContainer -Path tests/tier0/ExpandSquadRoster.Tests.ps1 -Data @{PackageRoot=<repo root>}`
   * Result: **Passed 33, Failed 0, Skipped 0**
2. `pwsh -NoProfile` with `New-PesterContainer -Path tests/tier0/PackRegistry.Tests.ps1 -Data @{SourceRoot=<repo root>}`
   * Result: **Passed 78, Failed 0, Skipped 0**
   * The file has a mandatory `-SourceRoot` parameter. Passing `-PackageRoot` failed discovery; that was a harness error, not a test failure.

## Grep Check

`grep -rn "test-value-evidence\|coverage-analysis" squad-src/ docs/ tests/ apm.yml`

Matches found, all in one file:
* `squad-src/.github/skills/squad/references/roster-catalog.md:515`: the External Cast Blocklist row for `test-value-evidence`, `coverage-analysis` (`head_path_missing`, dated 2026-12-14).

No other matches in `squad-src/`, `docs/`, `tests/`, or `apm.yml`. The fix is clean.

## Acceptance-Criteria Disposition

This re-review covered the three remediation items and the five-step check. Disposition for the issue's Domain requirements list:

* Eight-step Verification Gate recorded pass/fail with failing rows moved to blocklist: **Partially verified in this round.** The `roster-catalog.md` blocklist row for the `head_path_missing` failure is present. I did not re-run the full eight-step gate or re-derive its results.
* `roster-catalog.md`, `docs`, `apm.yml`, `PackRegistry.Tests.ps1` synced: **Partially verified.** The grep shows the blocklist row is consistent across `squad-src/`, `docs/`, `tests/`, and `apm.yml`. `PackRegistry.Tests.ps1` passes 78/78.
* `.changes/unreleased/` patch fragment added: **Verified present.** `.changes/unreleased/20261214-re-gate-drifted-external-cast-rows-for-383.md`.
* `Sync-ExternalCast.ps1 -DryRun` runs clean: **Not verified.** I did not run it in this round.
* Tier 0 runs clean: **Not verified in full.** I ran only `ExpandSquadRoster.Tests.ps1` and `PackRegistry.Tests.ps1`, not the full Tier 0 suite.

## Notes

1. The remediation fixes are correct and the counts are consistent. Nothing here blocks the remediation items.
2. Full Tier 0 and `Sync-ExternalCast.ps1 -DryRun` were not run, so the Domain requirements cannot be fully approved from this round alone. The coordinator should run those, or confirm they were run in the prior round, before closing issue 383.
3. The verdict is approve-with-notes for the remediation scope. This is not a blanket approval of the issue.

## Status

Completed.
Confirmed.
