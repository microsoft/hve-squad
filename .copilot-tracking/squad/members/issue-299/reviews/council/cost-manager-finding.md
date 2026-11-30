---
title: Council Finding - Squad Cost Manager (Issue #299)
description: Pre-implementation cost, ledger accounting, consent portability, and execution boundary review for portable squads, federations, and connectors
role: cost-manager
verdict: Conditional
risk: Medium
---

# Council Finding: `cost-manager`

* **Role**: `cost-manager`
* **Verdict**: `Conditional`
* **Risk**: `Medium`
* **Target Plan**: `.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md`
* **Target Research**: `.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md`
* **Issue**: `microsoft/hve-squad#299`

## Structured Council Payload (`Write-SquadVerdict.ps1` Compatible)

```json
{
  "role": "cost-manager",
  "verdict": "Conditional",
  "risk": "Medium",
  "blockingIssues": [],
  "conditions": [
    "P04-T01 and FR-014 must seed fresh deterministic CLI imports with zero synthetic model spend (unmetered history/Squad Scribe.md import entry, Initialize-SquadConsumptionRates.ps1, and Measure-SquadLedger.ps1 -Write producing estCostUsd 0.0000 and estCreditsTotal 0.00 with Measure-SquadLedger.ps1 -Check PASS on squad and federation roots) rather than invoking Initialize-Squad.ps1 Get-InitUsage estimator blocks or leaving an unrendered empty consumption.md that fails C2/C3.",
    "P04-T01 and P05-T01 must preserve existing consumption.md, consumption-rates.md, optional consumption-sessions.json, notifications.md, state.json run totals/costPreflight, and history/ byte-for-byte on additive imports and Doctor template-migration repairs (or call Measure-SquadLedger.ps1 -AdvanceUnmeteredHistory before -Check whenever an unmetered history/Squad Scribe.md entry is appended on a root with consumption-sessions.json), while keeping internal Members rows intact on replace connector bindings so prior history attribution never shifts.",
    "P01-T02, P02-T02, P03-T02, and P04-T01 must explicitly denylist consumption-sessions.json (plus backup/unreadable variants), consumption-rates.md, and imports/*-receipt.json from config-only export, keep preview plan files outside .copilot-tracking/squad, and detect post-commit byte-equivalent target state in Get-SquadImportPlan.ps1 so re-importing an already-applied bundle resolves to status no-op before previewHash drift creates duplicate receipts or decisions.md entries.",
    "P03-T02 and P04-T01 must never carry over source Economy consent or costPreflight approvals, refusing to write Model routing economy without fresh interactive target economyConsent (writing ## Economy Mode Accepted with Scope all-roles in target decisions.md, never auto-accepted in unattended/autopilot runs, and falling back to ranked or off when declined), validating imported ranked/manual Model cells against target model-catalog.md allowlist and consequence floors, and resetting fresh state.json currentRun.costPreflight to not-requested with ceilingUsd null.",
    "P03-T02 and P04-T01 must record uninstalled or post-install-reload pack resources as unverified or declined (never available before host visibility) during the local file commit so Assert-SquadPackResourceDecisions does not fail or enable premature paid dispatches, and must require explicit human Impactful-Action confirmation for -InstallApprovedPacks even when local file import runs under autopilot or unattended mode.",
    "P07-T02 must register PortableSquadLifecycle.Tests.ps1 in tests/tier1/Invoke-Tier1Tests.ps1 under the existing -SelfCheck ($selfCheckPath / -Parallel) offline contract rather than the nonexistent -Lane fixture switch cited in the plan, ensuring zero live model dispatches and zero parameter-binding rework."
  ],
  "suggestedFollowUps": [
    "Mark SquadPortability.psm1 and all five portability scripts with explicit AI cost none headers and assert in Tier 0/Tier 1 tests that export, bundle inspection, preview, import, no-op re-import, and Doctor migration emit zero LLM or MCP calls.",
    "Stream each ZIP entry in a single bounded read pass inside Test-SquadPortableBundle.ps1 (enforcing the 5 MiB entry / 50 MiB archive cap while computing SHA-256 and running UTF-8, symlink, and safety scans together) and reuse archiveSha256 + file-handle locking in Import-SquadBundle.ps1 to avoid redundant multi-pass decompression.",
    "When Get-SquadImportPlan.ps1 imports ranked Model cells without a caller-supplied availableModels snapshot, flag unverified cells for deterministic refresh on the first New-SquadDispatchPlan.ps1 / Set-SquadModelRouting.ps1 pass so stale source model picks never misroute target spend."
  ]
}
```

## Concise Rationale by Cost & Accounting Lens

1. **Zero Ledger / Consumption Inflation on Export, Preview, Inspection, and Re-Import (`FR-001`, `FR-004`, `FR-009`, `FR-014`, `P02-T01`..`P04-T01`)**:
   * **Sound foundation**: All five portability scripts (`Test-SquadPortableBundle.ps1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`) are deterministic local PowerShell tools requiring zero LLM or Scribe dispatches.
   * **Gap requiring Condition 1**: `P04-T01` Step 4 states that fresh import seeds *"empty `consumption.md`"* and `history/Squad Scribe.md`, then Step 5 runs `Measure-SquadLedger.ps1 -Check`. In the current runtime, `Initialize-Squad.ps1` (lines 317–385) always synthesizes `Get-InitUsage` estimator blocks (`#### Consumption — Orchestration`) and runs `Measure-SquadLedger.ps1 -Write`, yielding nonzero `estCostUsd` / `estCreditsTotal`, whereas an unrendered empty `consumption.md` fails `Measure-SquadLedger.ps1 -Check` C2/C3 invariants. Fresh CLI imports must write an unmetered `history/Squad Scribe.md` import entry, seed `consumption-rates.md` via `Initialize-SquadConsumptionRates.ps1`, and run `Measure-SquadLedger.ps1 -Write` + `-Check` so target `estCostUsd = 0.0000` and `estCreditsTotal = 0.00` without fictional setup tokens.
   * **Gap requiring Condition 2**: `P04-T01` Step 4 omits the additive-import accounting contract established by `Register-SquadConnector.ps1` (lines 331–363, 729–777) and `Expand-SquadRoster.ps1` (lines 24–27, 73–101), which assert byte-identity of `consumption.md`, `consumption-rates.md`, optional `consumption-sessions.json`, `state.json`, `notifications.md`, and `history/` (or invoke `Measure-SquadLedger.ps1 -AdvanceUnmeteredHistory` as in `Promote-SquadFederation.ps1` lines 387–405 when appending unmetered Scribe history alongside an exact native session journal).

2. **Safe No-Op / Idempotent Behavior & Export Exclusions (`FR-004`, `FR-014`, `AC-08`, `P01-T02`, `P03-T02`, `P04-T01`)**:
   * **Gap requiring Condition 3**:
     1. `P01-T02` and `P02-T02` list excluded state files (`state.json`, `consumption.md`, `history/*.md`, `.squad-connector/*`, `*.lock`) but omit `consumption-sessions.json` (`Measure-SquadLedger.ps1` line 30, 6016 exact native session/credit cache), `consumption-rates.md` / `consumption-rates.doctor-*.bak`, and `<squadRoot>/imports/*-receipt.json` from the explicit filename denylist.
     2. Preview plan files must be written outside `.copilot-tracking/squad` (matching `Expand-SquadRoster.ps1` line 213) so previewing never mutates squad tree digests.
     3. Because `P03-T02` computes `previewHash` over `archiveSha256` + target root state digest, target root state changes from `clean` to `initialized` after commit #1; `Get-SquadImportPlan.ps1` must recognize post-commit normalized state equivalence as `already-satisfied` / `no-op` so re-importing the same bundle (`AC-08`) returns the prior receipt with zero writes rather than computing a new `previewHash` and appending duplicate `decisions.md` entries or receipts.

3. **Pack / MCP / External Install Approval Boundaries (`FR-008`, `FR-011`, `FR-012`, `P03-T02`, `P04-T01`)**:
   * **Sound foundation**: External pack installation (`Install-SquadPackResources.ps1 -Confirmed`) is opt-in (`-InstallApprovedPacks` off by default) and isolated outside the local file transaction; `.vscode/mcp.json` is never edited and `connector-adapter` commands are never executed during preview or import.
   * **Gap requiring Condition 5**: `Initialize-Squad.ps1` (`Assert-SquadPackResourceDecisions`) rejects marking a pack resource `available` before host visibility exists, while `P04-T01` runs `Install-SquadPackResources.ps1` *after* the file commit (and APM installs require session reload). Uninstalled/pending-reload pack resources must be persisted as `unverified` or `declined` at commit time, and `-InstallApprovedPacks` must require explicit interactive human approval even when local file writes run under `autopilot`/unattended mode (`responsible-use.md` *Impactful-Action Gate*).

4. **Portability of `ranked` / `economy` / `manual` Consent & `costPreflight` (`FR-004`, `FR-009`, `P03-T02`, `P04-T01`)**:
   * **Gap requiring Condition 4**:
     * In `economy-mode.md` and `Set-SquadModelRouting.ps1` (line 73), active `Model routing: economy` requires a `## Economy Mode Accepted <timestamp>` entry (`* Scope: all-roles`) in `decisions.md`, and unattended/autopilot runs are forbidden from accepting Economy for the user. `Import-SquadBundle.ps1` must never copy source consent, must write a fresh target `## Economy Mode Accepted` block only when interactive target `economyConsent` is supplied, and must downgrade to `ranked` or `off` when declined.
     * Imported `ranked` and `manual` `Model` column pins are snapshot-relative (`model-routing.md`) and must be checked against target `model-catalog.md` allowlist and consequence floors (`security-planner`, `rai-planner`, `privacy-planner`, `council-arbiter`).
     * Source `state.json.currentRun.costPreflight` (`ceilingUsd` and `approved-over-ceiling` reserve overrides in `Set-SquadCostPreflight.ps1`) must never carry over; fresh target roots must initialize `costPreflight.decision = "not-requested"` and `ceilingUsd = null`.

5. **Cost of Archive Scanning & Determinism (`NFR-001`, `NFR-002`, `NFR-004`, `P01-T02`, `P02-T02`)**:
   * Hard ZIP bounds (`<= 512` entries, `<= 5 MiB` entry, `<= 25 MiB` archive, `<= 50 MiB` uncompressed, ratio `<= 25:1`) and fixed UTC Epoch `1980-01-01T00:00:00Z` keep CPU, RAM, and disk I/O strictly bounded with zero AI credit cost. Single-pass stream scanning in `Test-SquadPortableBundle.ps1` is recommended as a follow-up so preview + locked commit checks do not decompress entries multiple times.

6. **Offline Tier 0 / Tier 1 Execution (`NFR-006`, `AC-14`, `P07-T01`, `P07-T02`)**:
   * **Gap requiring Condition 6**: `P07-T02` (lines 382, 417, 466) instructs running `Invoke-Tier1Tests.ps1 -Lane fixture`, but `tests/tier1/Invoke-Tier1Tests.ps1` (lines 48–143) defines `-SelfCheck` (`$selfCheckPath`, optional `-Parallel`) and `-SquadRoot` (`Assert`), with **no `-Lane` parameter**. Aligning `P07-T02` to register `PortableSquadLifecycle.Tests.ps1` in `$selfCheckPath` under `-SelfCheck` keeps conformance 100% offline (`AI cost: none`) and avoids immediate Phase 7 test-harness failure and rework spend.

7. **Spend Duplication / Misattribution Prevention**:
   * `Measure-SquadLedger.ps1` (lines 1450–1474) keys its `Attribution` verification on `(Role, Member, Agent)`. Preserving internal `Members` rows during additive `replace` connector imports (matching `Register-SquadConnector.ps1` lines 555–573) prevents historical role spend from being orphaned or misattributed to newly imported external connectors.

## Evidence Paths & Sections

* `.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md` — `FR-001`, `FR-004`, `FR-008`, `FR-009`, `FR-011`, `FR-012`, `FR-014`, `NFR-001`..`NFR-006`, `AC-08`, `AC-14`, `P01-T02`, `P02-T01`, `P02-T02`, `P03-T02`, `P04-T01` (Steps 1–6), `P05-T01`, `P07-T01`, `P07-T02` (lines 382, 417, 466).
* `.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md` — Findings 1–8; Evidence `C4`–`C6`, `C9`–`C15`; Risks `W1`–`W9`; Decisions `D1`–`D5`.
* `microsoft/hve-squad#299` — Scope, Non-Goals (no history/ledger/secret export), Acceptance Criteria (preview before write, external pack/MCP gating, Tier 0/Tier 1 offline validation).
* `C:\Users\peternehme\.copilot\installed-plugins\hve-squad-preview\hve-squad\skills\squad\references\responsible-use.md` — *Untrusted Content and Prompt-Injection Boundary*, *Impactful-Action Gate*, *Multi-Agent Safety*.
* `squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1` (lines 317–397) — `Get-InitUsage` setup orchestration estimation, `Initialize-SquadConsumptionRates.ps1`, `Measure-SquadLedger.ps1 -Write` / `-Check`.
* `squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1` (lines 30, 95–156, 243–285, 1450–1474, 1579–1693, 6016–6096, 6340–6506) — C2/C3 invariants, `consumption-sessions.json` exact native journal, `-AdvanceUnmeteredHistory`, and `(Role, Member, Agent)` attribution check.
* `squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1` (lines 331–363, 555–573, 729–777) & `Expand-SquadRoster.ps1` (lines 16–29, 73–101, 206–215) — byte-identical accounting/session-journal preservation, internal `Members` preservation on `replace` bindings, and plan-outside-squad-state invariant.
* `squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1` (lines 240–277, 380–405) & `Invoke-SquadDoctor.ps1` (lines 37–156) — federation root `consumption.md`/`consumption-rates.md` seeding, `-AdvanceUnmeteredHistory`, and Doctor `rates` repair separation.
* `squad-src/.github/skills/squad/references/economy-mode.md`, `squad-src/.github/skills/squad/references/model-routing.md`, `squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1` (lines 60–90), & `squad-src/.github/skills/squad/scripts/Set-SquadCostPreflight.ps1` — `## Economy Mode Accepted` (`Scope: all-roles`), unattended non-consent rule, model allowlist/consequence floors, and `currentRun.costPreflight` ceiling/reserve admission.
* `squad-src/.github/skills/squad/scripts/tests/tier1` / `tests/tier1/Invoke-Tier1Tests.ps1` (lines 48–143) — `-SelfCheck` (`$selfCheckPath`) and `-Parallel` offline runner contract (confirming absence of `-Lane`).
