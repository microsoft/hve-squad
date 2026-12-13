<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# RV-010 Remediation Record: Issue 298 — Isolate External Connections Per Session, Workspace, and Squad (`RV-010`)

* **Plan**: [.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md](../plans/issue-298-implementation-plan.md)
* **Primary Change Record**: [.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md](issue-298-changes.md)
* **Prior Remediation Records**: [.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md](issue-298-review-remediation.md), [.copilot-tracking/squad/members/issue-298/changes/issue-298-final-remediation.md](issue-298-final-remediation.md)
* **Final Review Addressed**: [.copilot-tracking/squad/members/issue-298/reviews/issue-298-final-review.md](../reviews/issue-298-final-review.md) (preserved unchanged)
* **Remediation Scope**: `RV-010` (missing-binding strict-mode `.Count` guard in `Invoke-SquadDoctor.ps1`, compact `$snapDict` inclusion of `sourceScope` and `authRefDigest` in `Resolve-SquadConnectorDispatch.ps1`, and Tier 0 regression coverage in `tests/tier0/ConnectionIsolation.Tests.ps1`)
* **Status**: `Complete`

---

## 1. Summary of Final Review Finding Remediated (`RV-010`)

| Finding | Severity | Status | Resolution Summary |
| --- | --- | --- | --- |
| `RV-010` | **Medium** | **Resolved** | Wrapped `$matchingEntry` assignment in `@(...)` and used `@($matchingEntry).Count` / `@($candidates).Count` in `Test-DoctorConnections` (`Invoke-SquadDoctor.ps1`) so empty arrays never unroll to `$null` under `Set-StrictMode -Version Latest`, emitting `connections-connector-drift` (`fail`) instead of an unhandled `execution` exception when an applicable in-flight task's binding is missing (including `request-override` and `session-default` scopes). Included `sourceScope` and `authRefDigest` in the compact `$snapDict` emitted by `Resolve-ConnectorBoundConnectionLocal` (`Resolve-SquadConnectorDispatch.ps1`) so `Test-SquadConnectionDispatchSnapshot`, `Invoke-SquadDoctor.ps1`, and resume validation detect `authRef`-only drift from compact connector `.state.json` records while keeping schema and hashes consistent. Added focused Tier 0 regression test `RV-010` in `tests/tier0/ConnectionIsolation.Tests.ps1`. |

---

## 2. Detailed Code & Test Changes (`RV-010`)

### 2.1 [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1)

* **`Test-DoctorConnections` missing-binding branch**:
  * Wrapped the conditional `$matchingEntry` assignment in `@(...)` (`$matchingEntry = @(if (-not [string]::IsNullOrWhiteSpace($pinnedFileScope)) { ... } else { @() })`) and evaluated `@($matchingEntry).Count` and `@($candidates).Count` so empty results never unroll to `$null` under `Set-StrictMode -Version Latest`.
  * Ensured that when an applicable in-flight compact snapshot's binding is missing from `connections.json` (including `request-override` and `session-default` scopes with or without `sourceScope`), Doctor emits `Add-DoctorFinding 'connections-connector-drift' 'fail'` (`"In-flight connector task '$taskId' references missing binding '$bId' (connection-identity-drift)."`) instead of aborting `Test-DoctorConnections` via the top-level `catch` (`id = 'execution'`).

### 2.2 [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)

* **`Resolve-ConnectorBoundConnectionLocal` compact `$snapDict`**:
  * Resolved `$resolvedSourceScope` safely from `$connRes.snapshot` or `$connRes` (`sourceScope`), falling back to `[string]$connRes.snapshot.scope`, and persisted `sourceScope = $resolvedSourceScope` and `authRefDigest = [string]$connRes.snapshot.authRefDigest` in `$snapDict`.
  * Preserved `New-SquadConnectionDispatchSnapshot`'s core snapshot schema and `snapshotHash` / `dispatchIdentityDigest` computation unchanged while supplying `sourceScope` and `authRefDigest` to compact `.state.json` records consumed by `Test-SquadConnectionDispatchSnapshot` and `Invoke-SquadDoctor.ps1`.

### 2.3 [tests/tier0/ConnectionIsolation.Tests.ps1](../../../../../tests/tier0/ConnectionIsolation.Tests.ps1)

* Added focused Tier 0 regression test `RV-010: Doctor returns connections-connector-drift rather than execution error for missing binding and detects authRef-only drift from compact connector state`:
  * Dispatches an in-flight connector task bound via `defaultBindings.connectors` and verifies the persisted compact `.state.json` snapshot records `scope = 'request-override'`, `sourceScope = 'squad'`, and `authRefDigest` (`^sha256:[0-9a-f]{64}$`).
  * Mutates only `authRef` in `connections.json` (`env:ADO_RV010_TOKEN` -> `env:ADO_RV010_TOKEN_ROTATED`) and verifies `Invoke-SquadDoctor.ps1` returns `status = 'attention'`, zero `execution` findings, and `connections-connector-drift` (`fail`) for `connectionSnapshotHash` drift.
  * Replaces `ado-rv010` with `ado-rv010-other` in `connections.json` and verifies `Invoke-SquadDoctor.ps1` emits `connections-connector-drift` (`fail`) referencing missing binding `ado-rv010` with zero `execution` findings, both with `sourceScope = 'squad'` and with `scope = 'session-default'` (`sourceScope` omitted).
  * Restores `ado-rv010` with rotated `authRef` and verifies `Invoke-SquadConnectorDispatch` resume fails closed and quarantines the task with `connection-identity-drift`.

---

## 3. Validation Executed & Results

| Suite / Command | Passed | Failed | Skipped | Duration | Result |
| --- | --- | --- | --- | --- | --- |
| `Invoke-Pester tests/tier0/ConnectionIsolation.Tests.ps1` | 17 | 0 | 0 | 31.16s | **PASS** |
| `Invoke-Pester tests/tier0/SquadDoctor.Tests.ps1` (staged `Copy-SquadSource` package) | 18 | 0 | 0 | 77.65s | **PASS** |
| `Invoke-Pester tests/tier0/ConnectorDispatch.Tests.ps1` | 100 | 0 | 0 | 173.54s | **PASS** |
| `Invoke-Pester tests/tier0/ConnectorContract.Tests.ps1` | 146 | 0 | 0 | 96.85s | **PASS** |
| `Invoke-Pester tests/tier0/Packaging.Tests.ps1` | 206 | 0 | 4 | 21.94s | **PASS** |
| `Invoke-Pester tests/tier0/HotFileBudget.Tests.ps1` | 37 | 0 | 0 | 1.14s | **PASS** |
| `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` | 449 | 0 | 190 (excl.) | <2s | **PASS** |
| `Invoke-ScriptAnalyzer` (`Invoke-SquadDoctor.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `ConnectionIsolation.Tests.ps1`) | 3 files | 0 | 0 | <2s | **PASS** |
| **Total Focused Validation Assertions** | **524 Pester + 449 Headers + 3 Lint** | **0** | **4** | — | **PASS** |
