<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Final Remediation Record: Issue 298 — Isolate External Connections Per Session, Workspace, and Squad (`RV-008` & `RV-009`)

* **Plan**: [.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md](../plans/issue-298-implementation-plan.md)
* **Primary Change Record**: [.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md](issue-298-changes.md)
* **Prior Remediation Record**: [.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md](issue-298-review-remediation.md)
* **Re-Review Addressed**: [.copilot-tracking/squad/members/issue-298/reviews/issue-298-rereview.md](../reviews/issue-298-rereview.md) (preserved unchanged)
* **Remediation Scope**: `RV-008` (federation member and multi-scope in-flight connector task isolation in `SquadConnectionBinding.psm1` and `Invoke-SquadDoctor.ps1`, plus regression tests) and `RV-009` (alignment of `issue-298-review-remediation.md` with shipped helper/CLI names and behavior)
* **Status**: `Complete`

---

## 1. Summary of Re-Review Findings Remediated (`RV-008`–`RV-009`)

| Finding | Severity | Status | Resolution Summary |
| --- | --- | --- | --- |
| `RV-008` | **Medium** | **Resolved** | Fixed the member-root regex (`'^\.copilot-tracking/squad/members/(?<memberSlug>[a-z0-9]+(?:-[a-z0-9]+)*)$'`), added `ConvertTo-NormalizedSquadRootRelInternal` in `SquadConnectionBinding.psm1` and `ConvertTo-DoctorNormalizedSquadRootRel` / `Resolve-DoctorTaskScopeInfo` in `Invoke-SquadDoctor.ps1`, normalized and compared each in-flight connector task's effective `squadRoot`/`member` scope against the caller scope before evaluating binding drift, skipped tasks whose valid non-empty normalized `squadRoot` belongs to a different squad/member root, compared pinned snapshot scope (and existing bindings in the destination file) before declaring a binding removed, supported compact connector snapshots (`Resolve-SquadConnectorDispatch.ps1`) in `Test-SquadConnectionDispatchSnapshot`, and handled malformed/missing `squadRoot` conservatively without cross-member leakage. Added regression tests in `ConnectionIsolation.Tests.ps1` and `ConnectionLifecycle.Tests.ps1`. |
| `RV-009` | **Low** | **Resolved** | Updated [.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md](issue-298-review-remediation.md) so all cited helper functions, CLI switches, and Studio endpoints match the shipped implementation (`Write-ConnectorDispatchFileLocal` dual-state writes in `Invoke-SquadConnectorDispatch.ps1`, `Get-SquadInFlightConnectorTasksForBindingChange` and `Write-SquadConnectionsFile -Force` in `SquadConnectionBinding.psm1`, `Get-DoctorConnectorStateDirectories` and `ConvertTo-DoctorNormalizedOperations` in `Invoke-SquadDoctor.ps1`, `Resolve-SquadConnectionBinding.ps1 -WriteConnectionsJson`, Node.js multi-scope inspection in `state-reader.mjs`, `POST /api/connections` in `server.mjs`, and `renderConnectionsPill` in `ui/app.mjs`). |

---

## 2. Detailed Code & Test Changes (`RV-008`)

### 2.1 `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1`

* **`Test-SquadConnectionDispatchSnapshot`**:
  * Added fallback from `$Snapshot.bindingId` to `$Snapshot.connectionBindingId` so compact connector `.state.json` snapshots written by `Resolve-SquadConnectorDispatch.ps1` are evaluated alongside full core snapshots (`New-SquadConnectionDispatchSnapshot`).
  * Added a compact-snapshot validation branch when `target`, `serverId`, and `authRef` are omitted from `.state.json`, verifying `targetFingerprint` (`^sha256:[0-9a-f]{64}$`) and `snapshotHash` (`^sha256:[0-9a-f]{64}$`) integrity and comparing `CurrentBinding` (`bindingId`, `provider`, `scope`, `isolationMode`, `targetFingerprint`, and `status`) to detect drift reliably.
* **`ConvertTo-NormalizedSquadRootRelInternal`**:
  * Added deterministic normalization and validation for `squadRoot` and `memberName` metadata on `.state.json` records (rejecting NUL/control characters, `..` traversal, out-of-repo rooted paths, prohibited path characters, and malformed `.copilot-tracking/squad/members/...` paths).
* **`Get-SquadInFlightConnectorTasksForBindingChange` & `Write-SquadConnectionsFile`**:
  * Fixed the member-root regex from `'^\.copilot-tracking/squad/members/'` (previously double-escaped as `'^\\.copilot-tracking/squad/members/'`) to `'^\.copilot-tracking/squad/members/(?<memberSlug>[a-z0-9]+(?:-[a-z0-9]+)*)$'`.
  * Passed `-DestinationFilePath $fullDest` from `Write-SquadConnectionsFile` into `Get-SquadInFlightConnectorTasksForBindingChange` so existing bindings in the destination `connections.json` file are loaded before overwrite.
  * Normalized each task's effective `squadRoot` and `member` scope (`$taskSquadRel`, `$taskMemberName`) and skipped tasks whose valid non-empty scope belongs to a different squad or federation member when examining a scoped `connections.json` file.
  * Treated malformed `squadRoot` values conservatively at `workspace`/`squad` scope (`malformed squadRoot on in-flight task`) while never leaking foreign tasks without a matching `memberName` into a specific member's `connections.json` write.
  * Treated missing/empty `squadRoot` conservatively according to the closed legacy contract (matching explicit `memberName` when present, or treating legacy root tasks as `workspace`/`squad`-scoped without leaking across sibling members).
  * Compared pinned snapshot scope (`$pinnedScope -eq $targetFileScope` or presence in `$existingBindingsById`) before declaring `binding '$bId' removed`, and compared `authRefDigest` against `$existingBindingsById[$bId]` when compact connector snapshots omit `authRefDigest`.

### 2.2 `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1`

* **`ConvertTo-DoctorNormalizedSquadRootRel` & `Resolve-DoctorTaskScopeInfo`**:
  * Added path/member normalization and scope comparison helpers for `.state.json` tasks discovered under `.connector-drops/*/.squad-connector` and `$Root/.squad-connector`.
  * Deduplicated discovered `.state.json` files by placing root `<dropPath>/.squad-connector/<taskId>.state.json` files ahead of `partitions/<partitionHash>/<taskId>.state.json` copies.
* **`Invoke-DoctorTemplateMigration` & `Test-DoctorConnections`**:
  * Filtered `.state.json` tasks via `Resolve-DoctorTaskScopeInfo -StateObject $stObj -DoctorRoot $Root -RepoRoot $repoRoot`, skipping tasks that belong to a different squad or sibling federation member.
  * Included inherited parent squad `.copilot-tracking/squad/connections.json` bindings in `$allConfiguredEntries` when `Test-DoctorConnections` inspects a federation member root (`.copilot-tracking/squad/members/<member>`).
  * Matched `$matchingEntry` by both `bindingId` and pinned snapshot `scope` (when specified on `$pinnedSnapshot`), and verified `Test-SquadConnectionDispatchSnapshot` against the matched binding.
  * Reported `connections-connector-drift` when an applicable in-flight task has a malformed `squadRoot` (`has malformed squadRoot (connection-identity-drift)`), without leaking foreign malformed tasks into unrelated federation members.

### 2.3 Regression Tests (`tests/tier0/ConnectionIsolation.Tests.ps1` & `tests/tier1/ConnectionLifecycle.Tests.ps1`)

* **[tests/tier0/ConnectionIsolation.Tests.ps1](../../../../../tests/tier0/ConnectionIsolation.Tests.ps1)** (`AC-GAP-05 & AC-GAP-06`):
  * Verified that Federation Member A (`.copilot-tracking/squad/members/member-a/connections.json`) can update its `connections.json` without `-Force` while Federation Member B has an active in-flight task (`task-member-b-shared`) in a shared connector drop directory (`.connector-drops/shared-rv008`).
  * Verified that updating the parent `squad`-scope `.copilot-tracking/squad/connections.json` does not falsely declare Member B's `member`-scoped binding `ado-member-b` removed.
  * Verified that mutating Member B's own binding (`ado-member-b` project `MemberBProj` -> `MemberBOtherProj`) still fails closed with `connection-identity-drift` unless `-Force` is passed.
  * Verified that an unconsumed task with a malformed `squadRoot` (`../outside-escape`) in a shared drop directory does not block Member A's write (when `memberName` is empty) but conservatively blocks `squad`-scope writes with `connection-identity-drift`.
* **[tests/tier1/ConnectionLifecycle.Tests.ps1](../../../../../tests/tier1/ConnectionLifecycle.Tests.ps1)** (`isolates federation member in-flight connector tasks in Doctor while detecting same-member drift and malformed squadRoot (RV-008)`):
  * Verified that when Member A has an active in-flight connector task bound to `ado-member-a`, running `Invoke-SquadDoctor.ps1` on Member B (`.copilot-tracking/squad/members/member-b`) or the federation root (`.copilot-tracking/squad`) does not report `ado-member-a` as missing (`$docMemberB.status | Should -Be 'pass'`, `$docRoot.status | Should -Be 'pass'`).
  * Verified that running `Invoke-SquadDoctor.ps1` on Member A passes while `ado-member-a` is intact and reports `[fail]` (`connections-connector-drift`) when `ado-member-a` drifts on disk, while Member B still passes cleanly.
  * Verified that an in-flight task with a malformed `squadRoot` (`../escape-root`) is flagged by `Invoke-SquadDoctor.ps1` at the federation root (`connections-connector-drift`) without leaking to Member B.

---

## 3. Validation Executed & Results

| Suite / Command | Passed | Failed | Skipped | Duration | Result |
| --- | --- | --- | --- | --- | --- |
| `Invoke-Pester tests/tier0/ConnectionIsolation.Tests.ps1, tests/tier1/ConnectionLifecycle.Tests.ps1` | 21 | 0 | 0 | 115.26s | **PASS** |
| `Invoke-Pester tests/tier0/Packaging.Tests.ps1, tests/tier0/HotFileBudget.Tests.ps1` | 243 | 0 | 4 | 27.59s | **PASS** |
| `node --test tests/tier0/squad-studio/studio.test.mjs` | 8 | 0 | 0 | 6.79s | **PASS** |
| `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` | 449 | 0 | 190 (excl.) | 3.0s | **PASS** |
| `Invoke-Pester ConnectorDispatch.Tests.ps1, PortableSquadBundle.Tests.ps1` | 109 | 0 | 0 | 395.67s | **PASS** |
| `Invoke-Pester ConnectorContract.Tests.ps1, WatchMode.Tests.ps1, RegisterSquadConnector.Tests.ps1, InitializeSquadFederation.Tests.ps1, PromoteSquadFederation.Tests.ps1` | 340 | 0 | 0 | 745.51s | **PASS** |
| `Invoke-Pester tests/tier0/SquadDoctor.Tests.ps1` | 18 | 0 | 0 | 77.81s | **PASS** |
| **Total Focused Validation Assertions** | **739 Pester + 8 Node + 449 Headers** | **0** | **4** | — | **PASS** |
