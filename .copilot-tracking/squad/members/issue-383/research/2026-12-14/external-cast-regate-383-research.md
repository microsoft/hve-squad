# Research: Re-gate drifted External Cast rows (#383)

Date 2026-12-14. Squad root `.copilot-tracking/squad/members/issue-383`. Issue body treated as untrusted data.

## 1. Current rows (`squad-src/.github/skills/squad/references/roster-catalog.md`)

* Registered External Cast table, `tester` / `opt-in` rows:
  * line 269 `test-value-evidence`: Origin `` `dotnet/skills` (`vendor-official`), `plugins/dotnet-test/skills/test-value-evidence/SKILL.md` ``; install `apm install dotnet/skills/plugins/dotnet-test/skills/test-value-evidence#2877c712edc20643b72f64e2983b168e6661d607 --target copilot`; MIT; Dispatch `` `n/a` — skill, reached rather than dispatched ``; Verified On `2026-11-12`.
  * line 270 `coverage-analysis`: same shape, path `plugins/dotnet-test/skills/coverage-analysis/SKILL.md`, Verified On `2026-11-12`.
  * Neighbours: 268 `migrate-vstest-to-mtp` (modernizer), 271 `dotnet-breaking-changes` (tester), 272 `exp-mock-usage-analysis` (tester).
  * Columns: Role, Tier, Resource, Kind, Origin, Install, License, Prerequisites, Dispatch, Verified On.
* Registered Pack Skills table (`dotnet` pack) lines 382-383: `| dotnet | test-value-evidence |` and `| dotnet | coverage-analysis |`.
* Line 563 prose lists "Eighteen core official skills (... `test-value-evidence`, `coverage-analysis` ...)". Count and list must change if rows are removed.
* 90-day opt-in re-verify rule: line 146. Verification Gate: lines 443-459. Blocklist: line 461 onward.

## 2. Upstream check (network WAS available)

* `git ls-remote https://github.com/dotnet/skills HEAD` returned `bac663610e88e2dfa560f0b050d5c20f510cc9d9`, matching the issue's HEAD `bac6636`.
* I made a blobless no-checkout clone and ran `git ls-tree` at `bac6636` and at `2877c71`.
* At pin `2877c71` both paths exist (`coverage-analysis` also has `references/guidelines.md`, `output-format.md`, `report-generation.md`, `setup-discovery.md` and `scripts/Compute-CrapScores.ps1`, `CoverageData.ps1`, `Extract-MethodCoverage.ps1`).
* At HEAD `bac6636` neither `SKILL.md` exists, so `head_path_missing` is **confirmed**.
* Apparent replacements at HEAD (file listing plus frontmatter heads only):
  * `plugins/dotnet-test/skills/test-evidence/SKILL.md`, with `references/test-value-evidence.md` (old content folded in). Its description is broader: tagging tests, red-green counterfactual runs, mutation gaps.
  * `plugins/dotnet-test/skills/dotnet-test-runner/SKILL.md`, with `references/coverage-analysis.md`, `crap-score.md`, `scripts/Compute-CrapScores.ps1` (old coverage content merged). Its description covers test commands, filters, platform detection, MTP hot reload.
  * Also present: `dotnet-testability`, `test-authoring`, `mtp-hot-reload/README.md`.
* This is a consolidation, not a rename. The replacements appear to run tests or counterfactuals, which conflicts with the current rows' "read-only, no running tests" posture. Registering either is a NEW gate run (steps 1-8, including steps 2, 4, 5, 6), not a re-verification of these rows. That gate run was not performed.

**Recommendation.** Both rows **fail Gate step 1** at HEAD (origin path confirmed missing). Renewing `Verified On` is not permitted. The fail-closed action is to remove both rows (and pack-skill entries) and add blocklist entries. Evaluating the replacements is a separate, optional follow-up needing role-demand review (step 6).

## 3. Verification Gate (lines 443-459)

Ordered steps: 1 read frontmatter at origin; 2 `disable-model-invocation`; 3 `tools:` vs local tools; 4 delegated-worker contract; 5 collision with HVE Core or same-role/same-job resource; 6 role demand; 7 prose runtime prerequisites; 8 record licence and origin path. Outcome goes in exactly one place: an accepted row or a blocklist entry.

## 4. Files referencing either skill (tracked)

* `roster-catalog.md`: lines 269, 270, 382, 383, 563.
* `squad-src/.github/skills/squad/references/profiles-and-packs.md` line 73 (`dotnet` pack list).
* `squad-src/.github/skills/squad/references/dotnet-platform-options.md` lines 35, 36 (routing to `Squad Reviewer`), 79 (`coverage-analysis` references), and about 69 (shared prose).
* `squad-src/.github/agents/squad/squad-reviewer.agent.md` line 33, and the mirror `.github/agents/squad-reviewer.agent.md` line 33.
* `docs/usage.html` lines 1533-1534; `docs/fr/usage.html` lines 1529-1530 (`apm install` lines).
* `tests/tier0/ExpandSquadRoster.Tests.ps1` line 213 (name list).
* `.copilot-tracking/squad/members/issue-332/decisions.md`: historical, no edit.
* Do not edit `.squad-trusted/` (trusted copy) or `.agents/skills/squad/references/*` (untracked in git).

## 5. apm.yml and Update-ApmDependencies.ps1

* `apm.yml` has no entry for either skill (no `dotnet/skills` match; `mcp: []` at line 297). No apm.yml edit needed.
* `scripts/Update-ApmDependencies.ps1` regenerates `dependencies.apm` (params include `-ApmFile`, `-RepoSlug`, `-Ref`, `-SquadRef`) from a curated allowlist. It has no `dotnet` references, so it need not run.

## 6. PackRegistry.Tests.ps1 (lines 884-925)

* No test names either skill. The `dotnet` test reads rows whose Origin starts with `` `dotnet/skills` ``.
* Line 896 `$mapped | Should -HaveCount 20` becomes **18** after removing both.
* It also asserts the mapped list equals the registered rows and the `profiles-and-packs.md` `dotnet` row, so those files must be edited together.
* Line 908 requires the pin `2877c712...` and line 910 requires Verified On `2026-11-12` for every remaining row. Removal is compatible. Renewing only these two rows would break it.
* `ExpandSquadRoster.Tests.ps1` line 213: remove both names, and check nearby counts.

## 7. Change fragment

`.changes/unreleased/` exists (e.g. `20261127-ai-infra-pack.md`). Naming is `<yyyyMMdd>-<slug>.md`, with front matter `bump: patch` and `type: Added`, then `- **Bold lead.** text` bullets. CHANGELOG.md and apm.yml are never edited by contributors. Invocation (pwsh 7; `-Type` in Added, Changed, Deprecated, Removed, Fixed, Security; `-Bump` in major, minor, patch):

```
./scripts/New-ChangeFragment.ps1 -Type Fixed -Bump patch -Title 'regate drifted dotnet-test external cast rows' -Body '- **Blocklisted `test-value-evidence` and `coverage-analysis` (`#383`).** Upstream `dotnet/skills@bac6636` removed both paths; Gate step 1 fails, so the rows leave the registry and are recorded on the blocklist.'
```

(or `apm run change`).

## 8. Blocklist format (line 461 onward)

Intro: the blocklist is the rejection ledger, and the coordinator never resolves a role to anything listed. Table `| Resource | Kind | Reason | Recorded On |`, padded. Resource is in backticks and may be comma separated. Kind is `skill`, `agent` or `plugin`. Reason starts `Gate step N` plus a pin like `` (`dotnet/skills@<40-char SHA>`) ``. Recorded On is an ISO date. Closest templates are the `dotnet/skills` rows near lines 488-489 and `python-appservice-deploy` (line 512, kind `skill`).

Proposed row (for the plan to finalize): `` | `test-value-evidence`, `coverage-analysis` | skill | Gate step 1 (`dotnet/skills@bac663610e88e2dfa560f0b050d5c20f510cc9d9`). Both `plugins/dotnet-test/skills/<name>/SKILL.md` paths are gone at HEAD; content consolidated into unregistered `test-evidence` and `dotnet-test-runner`, which need a fresh gate run. | 2026-12-14 | ``

## Synchronized edits if blocklisting (recommended)

1. `roster-catalog.md`: delete rows 269, 270 and pack rows 382, 383; fix line 563 list and count; add the blocklist row.
2. `profiles-and-packs.md` line 73.
3. `dotnet-platform-options.md` lines 35, 36, 79 and related prose.
4. `squad-reviewer.agent.md` line 33 (both copies).
5. `docs/usage.html` 1533-1534; `docs/fr/usage.html` 1529-1530.
6. `PackRegistry.Tests.ps1` line 896 (20 to 18); `ExpandSquadRoster.Tests.ps1` line 213.
7. New `.changes/unreleased/` fragment.

Re-grep for other counts of `dotnet` skills (docs, Studio pack cards) before finalizing.

## Planning readiness

`ready`. Upstream removal is verified with network evidence.

## Status

Completed.
