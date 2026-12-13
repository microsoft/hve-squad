<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Final Review Log — Issue #298: Isolate external connections per session, workspace, and squad

Verdict: Pass-With-Findings

- **Task**: `microsoft/hve-squad#298` — Isolate external connections per session, workspace, and squad (`issue-298`)
- **Review Stage**: Final independent review (post-`issue-298-final-remediation.md`)
- **Review Depth**: `standard` (provenance: Squad Coordinator final review dispatch for `issue-298`, verifying `RV-008` and `RV-009` closure, sampling `RV-001`..`RV-007` for regressions, reproducing Member A/Member B connector drift isolation, same-member detection, Doctor cross-member filtering, and malformed scope handling, and confirming all 11 acceptance criteria and 15 Council conditions from shipped code)
- **Review Execution**: `Complete`
- **Assessed Outcome**: `Defects found` (`Pass-With-Findings` — `RV-001`..`RV-007` and `RV-009` are fully resolved; `RV-008` is resolved in `SquadConnectionBinding.psm1` and for cross-member/malformed-scope filtering in `Invoke-SquadDoctor.ps1`, with one remaining `Set-StrictMode -Version Latest` empty-array unrolling defect and compact-snapshot `authRefDigest` gap in `Invoke-SquadDoctor.ps1:814-826` / `Resolve-SquadConnectorDispatch.ps1:896-906` recorded as `RV-010`)
- **Decision Participation**: `agent-owned` (provenance: non-interactive Squad Reviewer subagent dispatch; walkthrough `skipped-auto`)

---

## Scope and Evidence

| Artifact / Evidence | Path | Status |
|---|---|---|
| Research Record | `.copilot-tracking/squad/members/issue-298/research/issue-298-research.md` | Compared |
| Implementation Plan | `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` | Compared (Phases 1–7) |
| Initial Changes Record | `.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md` | Compared |
| Initial Review Record | `.copilot-tracking/squad/members/issue-298/reviews/issue-298-review.md` | Compared (`RV-001`..`RV-007`) |
| First Remediation Record | `.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md` | Compared |
| Re-Review Record | `.copilot-tracking/squad/members/issue-298/reviews/issue-298-rereview.md` | Compared (`RV-008`..`RV-009`) |
| Final Remediation Record | `.copilot-tracking/squad/members/issue-298/changes/issue-298-final-remediation.md` | Compared |
| Council Decisions | `.copilot-tracking/squad/members/issue-298/decisions.md` | Compared (15 Council conditions: Arch 1–10, Cost 1–5) |
| Connection Binding Engine | `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1` | Reviewed (lines 1–2710) |
| Provider Adapter Layer | `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1`, `squad-src/.github/skills/squad/scripts/Invoke-SquadProviderAdapter.ps1` | Reviewed |
| Coordinator Dispatch & Lifecycle | `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`, `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`, `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`, `squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`, `squad-src/.github/skills/squad/scripts/Test-SquadTurnCompletion.ps1`, `squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1` | Reviewed |
| Connector Dispatch & Resolution | `squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1`, `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1` | Reviewed |
| Watch & Delivery | `squad-src/.github/skills/squad/scripts/SquadWatch.psm1`, `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1` | Reviewed |
| Federation, Promotion & Portability | `squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1`, `squad-src/.github/skills/squad/scripts/Write-SquadFederationHandoff.ps1`, `squad-src/.github/skills/squad/scripts/SquadPromotion.psm1`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1`, `squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1` | Reviewed |
| Doctor & Hooks | `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1`, `scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/dispatch-guards.sh`, `scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/plugin-hooks/impactful-action-gate.sh`, `scripts/plugin-hooks/notification-audit.ps1`, `scripts/plugin-hooks/notification-audit.sh` | Reviewed |
| HVE Squad Studio | `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs`, `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs`, `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/server.mjs`, `squad-src/.github/skills/squad/extensions/hve-squad-studio/ui/app.mjs` | Reviewed |
| Automated Tests | `tests/tier0/ConnectionIsolation.Tests.ps1`, `tests/tier1/ConnectionLifecycle.Tests.ps1`, `tests/tier0/Packaging.Tests.ps1`, `tests/tier0/HotFileBudget.Tests.ps1`, `tests/tier0/squad-studio/studio.test.mjs`, `scripts/Test-SourceHeaders.ps1` | Executed |

---

## Verification of Prior Findings (`RV-001` through `RV-009`)

| Finding ID | Prior Severity | Component | Final Status | Verification Evidence |
|---|---|---|---|---|
| `RV-001` | High | `scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/dispatch-guards.sh` | **Resolved (No Regression)** | Both `dispatch-guards.ps1` (lines 147–303) and `dispatch-guards.sh` (lines 118–317) implement `Get-ActiveConnectionSnapshots` / `collect_active_connection_snapshots`, normalize `provider`, `allowedRoles`, `allowedOperations`, and `target`, enforce `Verify-ToolTargetAgainstSnapshot`, and reject mismatched targets or cross-session `namespaceKey` collisions before execution. Verified by `ConnectionIsolation.Tests.ps1`. |
| `RV-002` | High | `SquadWatch.Delivery.ps1` | **Resolved (No Regression)** | `SquadWatch.Delivery.ps1` (lines 727–746, 1020–1068) binds `-ExpectedSnapshot` and `-ExpectedSnapshotHash` on `Invoke-WatchProviderRest`, threads `Resolve-WatchBoundConnection` across `Invoke-WatchGitHubCommand`, `Invoke-WatchAdoCommand`, `Invoke-WatchJiraRest`, `Invoke-WatchTeamsWebhook`, and `Deliver-WatchApprovalRequest`, and delegates execution through `Invoke-SquadProviderAdapterCall`. |
| `RV-003` | High | `SquadConnectionBinding.psm1`, `SquadCoordinator.psm1`, `Invoke-SquadConnectorDispatch.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, `Write-SquadFederationHandoff.ps1` | **Resolved (No Regression)** | `Write-SquadConnectionsFile` enforces `Get-SquadInFlightConnectorTasksForBindingChange` and `Get-SquadInFlightRoleDispatchesForBindingChange` unless `-Force` is passed; `Complete-SquadRoleHandoff`, `Resolve-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, and `Write-SquadFederationHandoff.ps1` compare pinned snapshots against current `connections.json` and quarantine on drift with `quarantineReason = 'connection-identity-drift'`. |
| `RV-004` | Medium | `SquadCoordinator.psm1`, `SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1` | **Resolved (No Regression)** | `SquadCoordinator.psm1` (lines 483–647) acquires and heartbeat-renews (`Update-SquadConnectionNamespaceLease`) the namespace lease across live dispatches and releases it on handoff completion; `Invoke-SquadProviderAdapterCall` acquires/renews/releases leases for `process-isolated` and `exclusive-lock` modes. |
| `RV-005` | Medium | `squad-initializer.mjs`, `state-reader.mjs`, `server.mjs`, `ui/app.mjs` | **Resolved (No Regression)** | `state-reader.mjs` reads workspace, squad, and member `connections.json`, computes `targetFingerprint`, `authRefDigest`, and `namespaceKey`, masks targets, detects cross-squad target collisions, and surfaces active/stale leases and drift quarantines; `squad-initializer.mjs` validates schema and refuses mutations when in-flight tasks/leases reference affected bindings unless `force: true`. Verified by `studio.test.mjs` (8/8 pass). |
| `RV-006` | Medium | `SquadConnectionBinding.psm1` | **Resolved (No Regression)** | `Test-SquadConnectionBindingEntry` (lines 482–561) requires `target.hostname`, `target.projectPath`, and `target.apiBaseUrl` for `gitlab` (`apiBaseUrl` must be `http://` or `https://`), validates `target.webhookUrl` as an absolute `https://` URI with host for `teams-webhook`, and checks `authRef` secret literals before scheme matching. |
| `RV-007` | Low | `Invoke-SquadDoctor.ps1` | **Resolved (No Regression)** | `Invoke-SquadDoctor.ps1` avoids recursive `Get-ChildItem` scan over the repository root by resolving candidate roots via `Get-DoctorConnectionsCandidatePaths` and scanning connector state via `Get-DoctorConnectorStateDirectories`. |
| `RV-008` | Medium | `SquadConnectionBinding.psm1`, `Invoke-SquadDoctor.ps1` | **Partially Resolved (see `RV-010`)** | `Get-SquadInFlightConnectorTasksForBindingChange` in `SquadConnectionBinding.psm1` (lines 2348–2686) is **fully fixed**: Member A / Member B connector tasks in shared `.copilot-tracking/squad/connectors/state` are isolated by normalized `squadRoot` / `memberName` / `sourceScope`, same-member target/`authRef`/removal drift is detected for both full and compact connector snapshots, and malformed `squadRoot` values (such as `../outside-traversal`) are flagged as affected. In `Invoke-SquadDoctor.ps1` (lines 240–392, 756–835), cross-member filtering and malformed `squadRoot` detection work, **except** for an unrolled empty-array crash under `Set-StrictMode -Version Latest` at lines 814–821 and missing `authRefDigest`/`sourceScope` on compact connector `.state.json` snapshots written by `Resolve-SquadConnectorDispatch.ps1:896-906` (tracked as `RV-010`). |
| `RV-009` | Low | `.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md` | **Resolved** | `issue-298-review-remediation.md` and `issue-298-final-remediation.md` accurately cite shipped function names (`Update-SquadConnectionNamespaceLease`), script parameters (`-LeaseRoot`, `-Repair stale-connection-leases`), and Studio endpoints (`POST /api/connections`). |

---

## Direct Reproduction & Runtime Probe Results

All four mandatory verification scenarios requested by the coordinator were executed via independent runtime probes against the shipped modules/scripts using temporary directories cleaned up immediately after verification:

1. **Member A / Member B Connector Drift Isolation (`SquadConnectionBinding.psm1`)**:
   - **Setup**: Federated root `.copilot-tracking/squad` with `member-a` and `member-b`, both holding `gh-bind` (`github`) in their respective `connections.json`. In-flight connector task `task-member-a` (`squadRoot: .copilot-tracking/squad/members/member-a`) and `task-member-b` (`squadRoot: .copilot-tracking/squad/members/member-b`) stored in shared `.copilot-tracking/squad/connectors/state`.
   - **Action**: Mutated `member-b/connections.json` (`target.repo = 'retargeted-b'`) while `task-member-b` was completed and `task-member-a` remained `pending`.
   - **Result**: `Write-SquadConnectionsFile` for `member-b` succeeded without false-positive blocking on `task-member-a` (`MEMBER_A_ISOLATED_FROM_MEMBER_B=True`).

2. **Same-Member Target & `authRef` Drift Detection (`SquadConnectionBinding.psm1`)**:
   - **Setup**: Active in-flight connector task `task-member-a` with compact snapshot (as written by `Resolve-SquadConnectorDispatch.ps1`, without `authRefDigest`).
   - **Action 1 (Target Drift)**: Called `Write-SquadConnectionsFile` on `member-a/connections.json` changing `target.repo` from `'a'` to `'retargeted-a'` without `-Force`.
   - **Result 1**: Blocked with `"Refusing to modify binding(s) in '.../members/member-a/connections.json' while in-flight task(s) [connector task(s): task-member-a] reference drifted/removed binding(s). Pass -Force to override."` (`SAME_MEMBER_TARGET_BLOCKED=True`).
   - **Action 2 (`authRef` Drift on Compact Snapshot)**: Called `Write-SquadConnectionsFile` on `member-a/connections.json` changing `authRef` from `'env:GH_A'` to `'env:GH_A_NEW'` without `-Force`.
   - **Result 2**: Blocked via `$existingBindingsById` `authRefDigest` comparison (`SquadConnectionBinding.psm1:2643-2652`) (`SAME_MEMBER_AUTH_BLOCKED=True`).

3. **Doctor Cross-Member Filtering (`Invoke-SquadDoctor.ps1`)**:
   - **Setup**: `member-a` binding modified with `-Force` so `task-member-a` is drifted; `member-b` untouched.
   - **Action**: Invoked `Invoke-SquadDoctor.ps1 -Root <member-a> -Json` and `Invoke-SquadDoctor.ps1 -Root <member-b> -Json`.
   - **Result**: Doctor on `member-a` emitted `connections-connector-drift` (`fail`) for `task-member-a`; Doctor on `member-b` emitted `0` `connections-connector-drift` findings (`DOCTOR_MEMBER_A_DRIFT_COUNT=1`, `DOCTOR_MEMBER_B_DRIFT_COUNT=0`).

4. **Malformed Scope (`squadRoot`) Handling (`SquadConnectionBinding.psm1` & `Invoke-SquadDoctor.ps1`)**:
   - **Setup**: Added `task-malformed.state.json` with `squadRoot = '../outside-traversal'` and `bindingId = 'gh-bind'` in shared `.copilot-tracking/squad/connectors/state`.
   - **Action**: Tested `Get-SquadInFlightConnectorTasksForBindingChange` and `Invoke-SquadDoctor.ps1 -Root <member-a> -Json`.
   - **Result**: `Get-SquadInFlightConnectorTasksForBindingChange` returned `task-malformed (malformed task squadRoot '../outside-traversal')` and Doctor emitted `connections-connector-drift` (`fail`): `"In-flight connector task 'task-malformed' has malformed squadRoot '../outside-traversal' (connection-identity-drift)."` (`MALFORMED_DETECTED_IN_WRITER=True`, `DOCTOR_MALFORMED_DETECTED=True`).

---

## Findings

| ID | Severity | Vector | File & Line | Summary | Status |
|---|---|---|---|---|---|
| `RV-010` | **Medium** | `functional` | `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:814-826`, `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:896-906` | `Invoke-SquadDoctor.ps1` throws `PropertyNotFoundStrict` (`$matchingEntry.Count` on unrolled `$null`) when an in-flight connector task's pinned binding is removed from `connections.json` or uses `request-override`/`session-default` scope, and compact connector `.state.json` snapshots omit `authRefDigest` and `sourceScope`. | **Open** |

### Detailed Finding Record

#### `RV-010` — Medium (`functional`) — `Invoke-SquadDoctor.ps1` crashes under `Set-StrictMode -Version Latest` when `$matchingEntry` is empty, and compact connector `.state.json` snapshots omit `authRefDigest` and `sourceScope`

- **Locations**:
  - `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:814-826`
  - `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:896-906`
- **Expected Behavior**:
  1. When an applicable in-flight connector task references a `bindingId` that was removed from `connections.json` (or moved to a different scope, or resolved via `request-override` / `session-default` where `$pinnedFileScope` is empty), `Test-DoctorConnections` in `Invoke-SquadDoctor.ps1` must cleanly evaluate `$matchingEntry` as a 0-length array and emit the `connections-connector-drift` finding (`"In-flight connector task '<taskId>' references missing binding '<bId>' (connection-identity-drift)."`), or fall back to `$candidates` when `$pinnedFileScope` is empty.
  2. When `Resolve-SquadConnectorDispatch.ps1` persists the compact `connectionSnapshot` (`$snapDict`) into `<taskId>.state.json`, it should include `authRefDigest` and `sourceScope` from `$connRes.snapshot` so `Invoke-SquadDoctor.ps1` (which calls `Test-SquadConnectionDispatchSnapshot -Snapshot $pinnedSnap -ExpectedSnapshotHash $pinnedHash -CurrentBinding $matchingEntry[0].Binding`) detects `authRef` drift on live connector `.state.json` files just as `Write-SquadConnectionsFile` does.
- **Observed Behavior**:
  1. In `Invoke-SquadDoctor.ps1` lines 814–821:
     ```powershell
     $matchingEntry = if (-not [string]::IsNullOrWhiteSpace($pinnedFileScope)) {
         @($candidates | Where-Object { [string]$_.Scope -ceq $pinnedFileScope } | Select-Object -Last 1)
     }
     else { @() }
     if ($matchingEntry.Count -eq 0 -and $candidates.Count -gt 0) {
         $matchingEntry = @($candidates | Select-Object -Last 1)
     }
     if ($matchingEntry.Count -eq 0) {
         Add-DoctorFinding 'connections-connector-drift' 'fail' $sf.FullName "In-flight connector task '$taskId' references missing binding '$bId' (connection-identity-drift)."
     }
     ```
     Because `if (...) { @(...) } else { @() }` is not wrapped in `@(if (...) { ... } else { @() })` (unlike `Import-SquadBundle.ps1:417`, `Measure-SquadLedger.ps1:723`, `SquadWatch.Delivery.ps1:1037`, and `Write-SquadHandoff.ps1:1225`), PowerShell unrolls an empty `@()` from either branch into `$null`. Under `Set-StrictMode -Version Latest` (enabled at line 16 of `Invoke-SquadDoctor.ps1`), accessing `$matchingEntry.Count` on line 818 throws `System.Management.Automation.PropertyNotFoundException: The property 'Count' cannot be found on this object. Verify that the property exists.` That uncaught exception aborts `Test-DoctorConnections` (skipping remaining connector state files and lease checks) and surfaces in `Test-DoctorRoot` as an unhandled `id = 'execution'` failure rather than `id = 'connections-connector-drift'`.
  2. In `Resolve-SquadConnectorDispatch.ps1` lines 896–906, `$snapDict` copies `connectionBindingId`, `bindingId`, `provider`, `scope`, `isolationMode`, `targetFingerprint`, `snapshotHash`, `dispatchIdentityDigest`, and `namespaceKey`, omitting `authRefDigest` and `sourceScope`. While `Get-SquadInFlightConnectorTasksForBindingChange` in `SquadConnectionBinding.psm1:2643-2652` works around the missing `authRefDigest` by comparing old vs. new `connections.json`, `Invoke-SquadDoctor.ps1:825` only sees the current `connections.json` and therefore cannot detect `authRef`-only drift on a compact `.state.json` snapshot unless `authRefDigest` is persisted in `$snapDict`.
- **Reproduction Evidence**:
  - Removing `gh-bind` from `member-a/connections.json` (with `-Force`) while `task-member-a.state.json` is in-flight and running `Invoke-SquadDoctor.ps1 -Root <member-a> -Json` produced:
    `id: execution, severity: fail, message: "Doctor could not finish inspecting this root: The property 'Count' cannot be found on this object. Verify that the property exists."`
- **Resolution Condition**:
  1. In `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:814-821`, wrap `$matchingEntry = @(if (-not [string]::IsNullOrWhiteSpace($pinnedFileScope)) { ... } else { @() })` (or use `@($matchingEntry).Count`) so empty results remain an array under `Set-StrictMode -Version Latest`.
  2. In `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:896-906`, include `sourceScope = [string]$connRes.snapshot.sourceScope` and `authRefDigest = [string]$connRes.snapshot.authRefDigest` in `$snapDict`.
  3. Add a regression test in `tests/tier0/ConnectionIsolation.Tests.ps1` covering Doctor inspection when an in-flight connector task's pinned binding is removed from `connections.json` and when `authRef` drifts on a connector task `.state.json`.
- **Proposed Route**: `rpi-implement`

---

## Acceptance Criteria & Council Conditions Verification

### Acceptance Criteria (11/11 Checked Against Shipped Code)

| AC | Requirement Summary | Shipped Code Evidence | Status |
|---|---|---|---|
| **AC-1** | Explicit connection binding contract (`connections.json` schema v1, no inline credentials) | `SquadConnectionBinding.psm1:482-580` (`Test-SquadConnectionBindingEntry`, `Test-SquadConnectionsDocument`), `references/connection-binding-contract.md` | **Satisfied** |
| **AC-2** | Deterministic precedence (`request-override > session-default > member > squad > workspace > legacy-unbound`) | `SquadConnectionBinding.psm1:770-985` (`Resolve-SquadEffectiveConnectionBinding`) | **Satisfied** |
| **AC-3** | Dispatch plan & brief pin immutable `connectionSnapshot`, `connectionSnapshotHash`, `dispatchIdentityDigest`, and `namespaceKey` | `New-SquadDispatchPlan.ps1`, `Get-SquadDispatchBrief.ps1`, `SquadCoordinator.psm1`, `SquadConnectionBinding.psm1:695-768` | **Satisfied** |
| **AC-4** | Provider adapter layer enforces pinned snapshot target & auth before external calls | `SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1` | **Satisfied** |
| **AC-5** | Watch mode (`SquadWatch.psm1`, `SquadWatch.Delivery.ps1`) binds and verifies snapshots across GitHub, ADO, Jira, and Teams | `SquadWatch.psm1:1229-1255`, `SquadWatch.Delivery.ps1:727-746, 1020-1122` | **Satisfied** |
| **AC-6** | Connector envelopes, state files, and result resolution pin and verify connection snapshots | `Invoke-SquadConnectorDispatch.ps1:672-710`, `Resolve-SquadConnectorDispatch.ps1:256-318, 868-920` | **Satisfied (with `RV-010` compact-snapshot note)** |
| **AC-7** | Handoff & federation handoff quarantine (`connection-identity-drift`) on mid-turn binding drift | `SquadCoordinator.psm1:525-580`, `Write-SquadHandoff.ps1:1215-1260`, `Write-SquadFederationHandoff.ps1`, `Resolve-SquadConnectorDispatch.ps1:256-318` | **Satisfied** |
| **AC-8** | PreToolUse & PostToolUse hooks enforce target allowlists, namespace leases, and audit provenance | `scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/dispatch-guards.sh`, `impactful-action-gate.ps1/.sh`, `notification-audit.ps1/.sh` | **Satisfied** |
| **AC-9** | Federation, promotion, and portable bundle scrubbing (`connections.ref.json` with target/auth stripped) | `Initialize-SquadFederation.ps1`, `SquadPromotion.psm1`, `SquadPortability.psm1`, `Import-SquadBundle.ps1`, `Test-SquadPortableBundle.ps1` | **Satisfied** |
| **AC-10** | Doctor checks (`connections-schema`, `connections-secret-leak`, `connections-drift`, `connections-connector-drift`, `connections-stale-lease`) & lease repair | `Invoke-SquadDoctor.ps1:659-856` | **Partially Satisfied (`RV-010` on missing-binding branch in `connections-connector-drift`)** |
| **AC-11** | HVE Squad Studio Connections tab, masked targets, collision warnings, lease & quarantine visibility, and write API | `squad-initializer.mjs`, `state-reader.mjs`, `server.mjs`, `ui/app.mjs` | **Satisfied** |

### Council Conditions (15/15 Checked Against Shipped Code)

| Condition | Summary | Shipped Code Evidence | Status |
|---|---|---|---|
| **Arch-1** | Canonical SHA-256 `targetFingerprint`, `authRefDigest`, `snapshotHash`, `dispatchIdentityDigest`, `namespaceKey` | `SquadConnectionBinding.psm1:250-480, 695-768` | **Honored** |
| **Arch-2** | Reject inline secrets in `authRef` and `target` across all scopes | `SquadConnectionBinding.psm1:130-210, 482-561` | **Honored** |
| **Arch-3** | Precedence order & `allowLowerScopeOverride` enforcement | `SquadConnectionBinding.psm1:770-985` | **Honored** |
| **Arch-4** | Mid-turn drift quarantine (`quarantineReason = 'connection-identity-drift'`) without destructive deletion | `SquadCoordinator.psm1`, `Write-SquadHandoff.ps1`, `Resolve-SquadConnectorDispatch.ps1` | **Honored** |
| **Arch-5** | Refusal to mutate `connections.json` while in-flight role or connector tasks reference drifted/removed bindings unless `-Force` | `SquadConnectionBinding.psm1:2348-2702`, `squad-initializer.mjs:399-480` | **Honored** |
| **Arch-6** | Exclusive lock and process-isolated lease acquisition, heartbeat renewal, and release | `SquadConnectionBinding.psm1:1327-1660`, `SquadCoordinator.psm1`, `SquadProviderAdapter.psm1` | **Honored** |
| **Arch-7** | Hook parity between PowerShell (`.ps1`) and Bash (`.sh`) scripts | `scripts/plugin-hooks/dispatch-guards.ps1` & `.sh`, `impactful-action-gate.ps1` & `.sh`, `notification-audit.ps1` & `.sh` | **Honored** |
| **Arch-8** | Portable bundle scrubbing (`connections.ref.json` only, zero raw targets/authRefs) | `SquadPortability.psm1`, `Import-SquadBundle.ps1`, `Test-SquadPortableBundle.ps1` | **Honored** |
| **Arch-9** | Federation promotion dry-run collision detection before promoting member bindings | `SquadPromotion.psm1`, `Get-SquadPromotionPlan.ps1`, `Promote-SquadFederation.ps1` | **Honored** |
| **Arch-10** | Backward-compatible `legacy-unbound` fallback when no `connections.json` is present | `SquadConnectionBinding.psm1:945-985`, `SquadWatch.Delivery.ps1` | **Honored** |
| **Cost-1** | Zero external network calls during binding resolution, fingerprinting, or Doctor checks | `SquadConnectionBinding.psm1`, `Invoke-SquadDoctor.ps1` | **Honored** |
| **Cost-2** | Bounded hot-file line and byte budgets respected across agent/instruction/skill files | Verified by `tests/tier0/HotFileBudget.Tests.ps1` (all passed) | **Honored** |
| **Cost-3** | Compact connection summary in dispatch briefs and ledger entries to avoid prompt token bloat | `Get-SquadDispatchBrief.ps1`, `Measure-SquadLedger.ps1` | **Honored** |
| **Cost-4** | Targeted candidate-path discovery in Doctor instead of full-repo recursive file scan | `Invoke-SquadDoctor.ps1:210-315` (`Get-DoctorConnectionsCandidatePaths`, `Get-DoctorConnectorStateDirectories`) | **Honored** |
| **Cost-5** | File-backed atomic leases without background daemon processes | `SquadConnectionBinding.psm1:1327-1660` | **Honored** |

---

## Validation Commands and Results

| Command | Result |
|---|---|
| `Invoke-Pester` on `tests/tier0/ConnectionIsolation.Tests.ps1` + `tests/tier1/ConnectionLifecycle.Tests.ps1` | **21 Passed, 0 Failed, 0 Skipped** (`Duration: 15.17s`) |
| `Invoke-Pester` on `tests/tier0/Packaging.Tests.ps1` + `tests/tier0/HotFileBudget.Tests.ps1` | **243 Passed, 0 Failed, 4 Skipped** (`Duration: 6.32s`) |
| `node --test tests/tier0/squad-studio/studio.test.mjs` | **8 Passed, 0 Failed** (`Duration: 528.83ms`) |
| `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` | **Passed** (`Eligible=449 Headed=449 Excluded=190`, exit code `0`) |
| Independent runtime probe: Member A / Member B connector drift isolation, same-member target & `authRef` drift blocking, Doctor cross-member filtering, malformed `squadRoot` detection, and Doctor missing-binding repro | `MEMBER_A_ISOLATED_FROM_MEMBER_B=True`, `SAME_MEMBER_TARGET_BLOCKED=True`, `SAME_MEMBER_AUTH_BLOCKED=True`, `DOCTOR_MEMBER_A_DRIFT_COUNT=1`, `DOCTOR_MEMBER_B_DRIFT_COUNT=0`, `MALFORMED_DETECTED_IN_WRITER=True`, `DOCTOR_MALFORMED_DETECTED=True`; uncovered `RV-010` on Doctor missing-binding branch |

---

## Plan Deviations

- **none** (All 7 planned phases were implemented; `RV-010` is a localized strict-mode array-unrolling and compact-snapshot field defect within the `RV-008` remediation surface.)

---

## Residual Risks

- **Non-material**: `ConvertTo-NormalizedSquadRootRelInternal` (`SquadConnectionBinding.psm1:2456`) and `ConvertTo-DoctorSquadRootInfo` (`Invoke-SquadDoctor.ps1:256`) match `.copilot-tracking` via `^(?<repo>.+?)/\.copilot-tracking(?:/|$)`. Because `.+?` is non-greedy, if a repository checkout path itself sits inside a parent `.copilot-tracking` directory (for example, `C:\Users\...\.copilot-tracking\worktrees\repo\.copilot-tracking\squad`), `(?<repo>.+?)` matches the outer prefix unless `-RepoRoot` is matched first. Standard checkouts (including `.copilot/repos/copilot-worktrees/...`) are unaffected because `RepoRoot` prefix matching runs first when `-RepoRoot` is supplied.

---

## Reviewer Self-Check

- [x] Read `responsible-use.md` and activated `rpi-review` and `code-review` skills.
- [x] Left all production and test files untouched (`git status --short` verified; all temporary probe directories removed).
- [x] Verified `RV-008` and `RV-009` and sampled `RV-001`..`RV-007` across shipped code.
- [x] Confirmed all 11 acceptance criteria and 15 Council conditions against shipped code.
- [x] Grounded `RV-010` with exact file/line references, reproduction output, and smallest resolving change.

---

## Parent Decision Record

### Current Disposition

- **Participation**: `agent-owned`
- **Walkthrough**: `skipped-auto`
- **Review Execution**: `Complete`
- **Assessed Outcome**: `Defects found` (`Verdict: Pass-With-Findings`)
- **Accepted Findings**: `RV-010` (Medium — route to `rpi-implement`)
- **Next Action**: Remediate `RV-010` in `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:814-821` and `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:896-906`, and add a Tier 0 regression test for Doctor missing-binding / `authRef` connector drift.

### Decision History

1. `2026-04-19T00:00:00Z` — `participation`: Set to `agent-owned` (non-interactive Squad Reviewer final review dispatch for `issue-298`).
2. `2026-04-19T00:01:00Z` — `walkthrough`: Recorded as `skipped-auto` under `agent-owned` participation.
3. `2026-04-19T00:02:00Z` — `execution`: Marked `Complete` after verifying `RV-001`..`RV-009`, all 11 acceptance criteria, all 15 Council conditions, focused Pester/Node/header test suites, and runtime isolation probes.
4. `2026-04-19T00:03:00Z` — `finding-disposition`: Accepted `RV-010` (`Medium`, `functional`) and routed to `rpi-implement`.
5. `2026-04-19T00:04:00Z` — `outcome`: Recorded `Defects found` (`Verdict: Pass-With-Findings`).
