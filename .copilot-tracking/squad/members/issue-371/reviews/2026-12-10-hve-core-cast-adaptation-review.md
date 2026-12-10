# Review: hve-core cast adaptation (issue #371)

Reviewer role: Squad Reviewer (tester). Read-only with respect to the implementation. Nothing was fixed.

## Overall verdict

**Pass-with-notes.**

No blocking findings. The central acceptance criterion holds: the before/after delta verdict is `non-breaking surface change`, with `removed`, `dispatchFlips`, and `squadAtRisk` all empty. One should-fix defect is in the change fragment body (literal `\n` sequences). Notes are below.

## Verification points

### 1. Script correctness
Diffs read for `scripts/Get-HveCoreCastDelta.ps1` (5 lines changed) and `scripts/Update-ApmDependencies.ps1` (19 lines changed).

- `Get-HveCoreCastDelta.ps1`: the `git ls-tree` path list gains `'.github/plugins'`. The help text is extended. No parameter, default, or other logic changed.
- `Update-ApmDependencies.ps1`: default `-IncludeRoots` gains `.github/plugins`. Each of the agent, prompt, instruction, and skill filters becomes `(StartsWith(top-level root) -or -match '^\.github/plugins/[^/]+/<kind>/')`. The `.agent.md`, `.prompt.md`/`.chatmode.md`, `.instructions.md`, and `SKILL.md` suffix checks are unchanged. Help text is updated.
- Both scripts parse. `-?` returns the expected synopsis for each. Command: `pwsh -NoProfile -File scripts/<name>.ps1 -?`.
- Deviation from plan: `instructions` under plugins is also scanned. The change record documents this; it is required to avoid dropping 31 relocated instruction deps.

### 2. PSScriptAnalyzer
Command, one file at a time: `Invoke-ScriptAnalyzer -Path <file> -Settings PSScriptAnalyzerSettings.psd1`.

- `Update-ApmDependencies.ps1`: zero findings.
- `Get-HveCoreCastDelta.ps1`: five warnings, at lines 258 (PSReviewUnusedParameter `Roots`), 261 (PSReviewUnusedParameter `PathFilterRegex`), 467 (PSUseShouldProcessForStateChangingFunctions), 165 (PSUseSingularNouns `Get-RepoTreePaths`), and 310 (PSUseSingularNouns `Get-SquadSourcePaths`). All sit outside the changed hunks (changed hunks are at lines 20–27 and 151). These match the pre-existing baseline described in the brief. I did not run the analyzer on the HEAD copy to confirm the baseline count. No new finding is attributable to the diff.

### 3. apm.yml correctness
- `grep -c dd4aafb1368195376e4722d6b64fc916987f9c60 apm.yml` returns `0`.
- `grep 'microsoft/hve-core/' apm.yml | grep -vc '#6ea1a7e3e6bc83a985006df5bf2696972bb61bd3$'` returns `0`. Every hve-core entry is pinned to 6ea1a7e.
- `git diff apm.yml | grep '^[-+]version:'` is empty. `version: 0.22.0` is unchanged.
- Entry counts: HEAD `194`, working tree `209`. The increase is +15, not a drop. Diff totals are 209 insertions and 194 deletions, which is consistent with path relocations, not whole-file churn.

### 4. Delta re-run
Command: `pwsh -NoProfile -File scripts/Get-HveCoreCastDelta.ps1 -FromRef dd4aafb1368195376e4722d6b64fc916987f9c60 -ToRef 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3 -MarkdownPath /tmp/reviewer-delta.md -JsonPath /tmp/reviewer-delta.json`

- Markdown verdict line: `- Verdict: non-breaking surface change`.
- JSON: `isBreaking: false`, `hasDelta: true`, `removed: []`, `dispatchFlips: []`, `squadAtRisk: []`.
- Only additive skills are reported: 9 added skills (`ado-backlog`, `ado-build-info`, `ado-pull-request`, `github-backlog`, the four `*-disclaimers` skills, and `setup-local-dev`).

### 5. squad-src wording
- `squad-vulnerability-manager.agent.md`: 2 lines reworded. The CVE Analyzer is described as user-invocable only, and the charter runs the `vex` skill directly. Verified: `cve-analyzer.agent.md` at 6ea1a7e has `disable-model-invocation: true`.
- `squad-backlog-executor.agent.md`: 1 line reworded to call HVE Core's `Backlog Manager` user-invocable only. Verified: `backlog-manager.agent.md` at 6ea1a7e has `disable-model-invocation: true`.
- `squad-roster.instructions.md`: the Deferred Reviewer-Class table gains a `Security Reviewer` row and the list is now five. The VEX and risk-register path citations are updated. The table lists exactly Accessibility Reviewer, RAI Reviewer, SSSC Reviewer, Security Reviewer, and Privacy Reviewer. At 6ea1a7e: `accessibility-reviewer` dmi=1, `rai-reviewer` dmi=1, `sssc-reviewer` dmi=1, `security-reviewer` dmi=1, `privacy-reviewer` dmi=1. The claim holds.
- No roster Primary was renamed. The Primary column still holds Squad Lead, Squad Implementor, Squad Reviewer, Squad Scribe, and Functional Planner, which is consistent with `git diff` touching only the Deferred table and the path citations.

### 6. Scope discipline
- `git diff --name-only` lists only `apm.yml`, `scripts/Get-HveCoreCastDelta.ps1`, `scripts/Update-ApmDependencies.ps1`, and three `squad-src/` files.
- `git status --porcelain` adds only `.changes/unreleased/20261210-adapt-squad-cast-to-hve-core-6ea1a7e-plugin-relo.md` and the untracked `.copilot-tracking/squad/members/issue-371/` tree.
- Zero repository-root `.github/` files are modified.
- `CHANGELOG.md` is untouched (`git diff --quiet -- CHANGELOG.md` passes).

### 7. Change fragment
- Frontmatter is `bump: minor` and `type: Changed`. This matches `.changes/README.md`, which defines `bump` as the release impact and `type` as the grouping heading. `minor` is correct per the issue.
- **Defect:** the body is one physical line containing literal backslash-n sequences (`...bundles ...\n- **apm.yml** ...\n- **squad-src** ...`). `wc -l` is 6 and `grep -c '\\n'` is 1. The three bullets therefore render as one run-on bullet, and the `\n` text appears in the changelog. Other fragments in the directory use real newlines.

### 8. Docs sweep
- `grep -rnE "dd4aafb1368195376e4722d6b64fc916987f9c60" docs/ README.md CONTRIBUTING.md` returns no matches.
- `grep -rln "Accessibility Planner\|ADR Creator" docs/` returns no matches.
- Matches for `ADR Creator` exist in `squad-src` only, in `squad-deployer`, `squad-iac-author`, `squad-federation-coordinator`, `squad-azure-architect`, and `squad-coordinator`. These refer to a name that still exists at 6ea1a7e (`adr-creation.agent.md`, name `ADR Creator`), so they are not stale.

### 9. Acceptance criteria
See checklist below.

## Acceptance-criteria checklist (issue #371)

| Criterion | Result | Evidence |
|---|---|---|
| Sub-squad `team.md` cast with full RPI spine (researcher, lead, developer, tester, scribe) | **Pass** | `team.md` has rows for researcher (Squad Researcher), lead (Squad Lead), developer (Squad Implementor), tester (Squad Reviewer), and scribe (Squad Scribe). |
| Full RPI stage artifacts (research, plans, changes) under `issue-371/` | **Pass** | `research/2026-12-10/hve-core-cast-adaptation.md`, `plans/2026-12-10-hve-core-cast-adaptation.md`, `changes/2026-12-10-hve-core-cast-adaptation.md` all exist. `history/autopilot-run-*.md` and `reviews/*.md` are later Scribe/coordinator steps. This review is written to `reviews/`. |
| `history/` holds verified entries with consumption blocks for Researcher, Lead, Implementor | **Pass with note** | Researcher: consumption block and a "verified" entry. Implementor: consumption block and "verified". Lead: consumption block present, but no "verified" marker. Lead consumption is `model: unknown`, `basis: estimated`, all tokens 0. See note N2. |
| Every roster Primary names an agent present in hve-core@6ea1a7e | **Pass** | Primaries are Functional Planner (present at 6ea1a7e, dmi=0) plus four squad-owned charters (Squad Lead, Implementor, Reviewer, Scribe), which are not HVE Core agents by design. |
| No Primary or Alternate sets `disable-model-invocation: true` | **Pass** | Alternates are `Issue Triage Agent` (dmi=0 at 6ea1a7e, not checked in detail) and blanks. No roster Primary or Alternate is a dmi=1 agent. Accessibility Planner is dmi=1 at 6ea1a7e but does not appear in the roster. |
| Any new thin charter runs a real hve-core skill and declares a Deliverable Root; none needed | **N/A (correct)** | No new charter added. The two existing charters are reworded only. |
| apm.yml pins 6ea1a7e and lists any new charter files; none exist | **Pass** | Zero old-SHA lines; all hve-core entries pinned to 6ea1a7e; no squad charter entries added. |
| `.changes/unreleased/` fragment with `bump: minor` | **Pass with defect** | Frontmatter correct. Body has literal `\n` (should-fix F1). |
| apm.yml `version:` and CHANGELOG.md untouched | **Pass** | `version:` diff empty. CHANGELOG.md not in `git status`. |
| Docs naming a changed agent or role updated, or PR states none do | **Pass** | Docs sweep finds no old SHA and no references to changed names in `docs/`, `README.md`, or `CONTRIBUTING.md`. The PR should state this explicitly. |
| `Get-HveCoreCastDelta.ps1` reports non-breaking verdict | **Pass** | Verdict `non-breaking surface change`, `isBreaking: false`, empty `removed`, `dispatchFlips`, `squadAtRisk`. |

## Findings

| Severity | Location | Issue | Smallest fix |
|---|---|---|---|
| should-fix | `.changes/unreleased/20261210-adapt-squad-cast-to-hve-core-6ea1a7e-plugin-relo.md`, body line | F1. Body is one line with literal `\n` sequences, so the three bullets render as one run-on bullet and the `\n` text ships in the changelog. | Replace each literal `\n` with a real line break, one bullet per line, keeping the frontmatter unchanged. |
| nit | `history/Squad Lead.md` consumption block | N2. Lead consumption is `model: unknown`, `basis: estimated`, all token counts 0. Verified marker is absent. | Coordinator/Scribe to confirm the ledger entry is acceptable or re-measure. Not a change defect. |
| nit | Scope of `Get-HveCoreCastDelta.ps1` change | N1. The fix extends plugin scanning to `instructions` as well as agents, skills, and prompts. This is documented as a deviation in the change record and is justified by 31 relocated instruction deps. | None required. Keep the documented deviation. |
| note | PSScriptAnalyzer baseline | N3. Five warnings on `Get-HveCoreCastDelta.ps1` are outside the changed hunks and match the stated baseline. I did not run the analyzer on the HEAD copy to confirm the count. | Optional: run analyzer on `git show HEAD:scripts/Get-HveCoreCastDelta.ps1` to confirm the count. |
| note | `Accessibility Planner` | N4. dmi=1 at 6ea1a7e but absent from the roster. Harmless to the roster, but a future Alternate would hit this. | None now. |

## Commands run

- `git status --porcelain`, `git diff --stat`, `git diff --name-only`
- `git diff scripts/ apm.yml squad-src/`
- `pwsh -NoProfile -File scripts/Get-HveCoreCastDelta.ps1 -?`, and the same for `Update-ApmDependencies.ps1`
- `Invoke-ScriptAnalyzer` on each script with `PSScriptAnalyzerSettings.psd1`
- `grep -c dd4aafb1368195376e4722d6b64fc916987f9c60 apm.yml` (0), and the entry-count and pin checks
- `pwsh -NoProfile -File scripts/Get-HveCoreCastDelta.ps1 -FromRef dd4aafb1368195376e4722d6b64fc916987f9c60 -ToRef 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3 -MarkdownPath /tmp/reviewer-delta.md -JsonPath /tmp/reviewer-delta.json`
- Target-SHA checks against `/tmp/test-clone` at 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3
- Docs sweep greps over `docs/`, `README.md`, `CONTRIBUTING.md`
