<!-- markdownlint-disable-file -->
# Review Log: Closeout Independent Review — External Connection Isolation (Issue #298)

Verdict: Pass

**Final Review Verdict**: **Approve**
**Task**: `issue-298` — Isolate external connections per session, workspace, and squad (`microsoft/hve-squad#298`)
**Review Date**: 2026-04-17
**Review Depth**: `surface` (provenance: coordinator-requested independent closeout review verifying `RV-010` remediation and final regression scan across `RV-001` through `RV-010`)
**Decision Participation**: `agent-owned` (provenance: automatic Squad Reviewer closeout dispatch)
**Review Execution**: `Complete`
**Final Outcome**: `Conformant`

---

## Scoped Assessment & Executive Summary

All ten review findings raised across the initial review, re-review, and final review (`RV-001` through `RV-010`) are **Verified Fixed** in the current working tree and covered by passing automated Tier 0 and Tier 1 tests.

Specifically for **`RV-010`**:

1. **Doctor missing-binding strict-mode crash resolved (`squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:803-832`)**:
   - `$matchingEntry` is wrapped in `@(...)` (`$matchingEntry = @(if (-not [string]::IsNullOrWhiteSpace($pinnedFileScope)) { $candidates | Where-Object { [string]$_.Scope -ceq $pinnedFileScope } | Select-Object -Last 1 } else { @() })`) and all subsequent emptiness checks use `@($matchingEntry).Count` and `@($candidates).Count`.
   - Under `Set-StrictMode -Version Latest`, when an in-flight connector task's pinned binding is removed from `connections.json` (or when `$pinnedFileScope` is empty for `request-override` / `session-default` without `sourceScope`), `$matchingEntry` evaluates cleanly as a 0-length array and Doctor emits `connections-connector-drift` (`fail`, `"In-flight connector task '<taskId>' references missing binding '<bId>' (connection-identity-drift)."`) with zero `execution` error findings.
2. **Compact connector `.state.json` snapshot carries `sourceScope` and `authRefDigest` (`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:885-907`)**:
   - `Resolve-ConnectorBoundConnectionLocal` resolves `$resolvedSourceScope` from `$connRes.snapshot.sourceScope` (falling back to `$connRes.sourceScope`, then `[string]$connRes.snapshot.scope`) and persists both `sourceScope = $resolvedSourceScope` and `authRefDigest = [string]$connRes.snapshot.authRefDigest` into the compact `$snapDict` written to `<taskId>.state.json` (both root `.squad-connector/<taskId>.state.json` and partitioned `.squad-connector/partitions/<partitionHash>/<taskId>.state.json`).
   - Core `New-SquadConnectionDispatchSnapshot` (`SquadConnectionBinding.psm1:1148-1180`) is unchanged, preserving closed-schema handoff provenance compatibility (`Write-SquadHandoff.ps1` / `Write-SquadFederationHandoff.ps1`) and deterministic `snapshotHash` / `dispatchIdentityDigest` computation.
   - `Invoke-SquadDoctor.ps1:825` (`Test-SquadConnectionDispatchSnapshot`) now detects `authRef`-only rotation directly from compact connector `.state.json` files (`$currentAuthDigest -ne $recomputedAuthDigest`), and `Resolve-DoctorTaskScopeInfo` (`Invoke-SquadDoctor.ps1:208`) plus `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1:2585, 2610`) accurately resolve the originating file scope (`workspace`, `squad`, `member`) even when `scope` is `request-override` or `connector`.
3. **Comprehensive test coverage (`tests/tier0/ConnectionIsolation.Tests.ps1:1150-1337`)**:
   - `It 'RV-010: Doctor returns connections-connector-drift rather than execution error for missing binding and detects authRef-only drift from compact connector state'` verifies:
     - Compact `.state.json` persistence of `scope = 'request-override'`, `sourceScope = 'squad'`, and `authRefDigest` (`^sha256:[0-9a-f]{64}$`).
     - `authRef`-only rotation (`env:ADO_RV010_TOKEN` -> `env:ADO_RV010_TOKEN_ROTATED`) flagged by `Invoke-SquadDoctor.ps1` as `connections-connector-drift` (`fail`) with zero `execution` findings.
     - Missing binding (`ado-rv010` removed from `connections.json`) flagged by `Invoke-SquadDoctor.ps1` as `connections-connector-drift` (`fail`, `"references missing binding 'ado-rv010' (connection-identity-drift)"`) with zero `execution` findings.
     - Missing binding when `scope = 'session-default'` and `sourceScope` is omitted (`$pinnedFileScope` empty) flagged by `Invoke-SquadDoctor.ps1` as `connections-connector-drift` (`fail`) with zero `execution` findings.
     - Connector resume (`Invoke-SquadConnectorDispatch.ps1 -Phase resume`) after `authRef` rotation failing closed with `status = 'failed'`, `reasons` containing `'connection-identity-drift'`, and `quarantineReason = 'connection-identity-drift'`.
4. **No same-member or cross-member regressions**:
   - `tests/tier1/ConnectionLifecycle.Tests.ps1` (`isolates federation member in-flight connector tasks in Doctor while detecting same-member drift and malformed squadRoot (RV-008)`) passes alongside all 17 `ConnectionIsolation.Tests.ps1` tests and 96 `ConnectorDispatch.Tests.ps1` tests.

---

## Status of Findings (`RV-001` through `RV-010`)

| Finding ID | Severity | Title / Summary | Closeout Status | Verification Evidence |
| --- | --- | --- | --- | --- |
| `RV-001` | High (Major) | Disk-backed `connections.json` enforcement in plugin hooks and `SquadWatch.Delivery.ps1` | **Verified Fixed** | `scripts/plugin-hooks/dispatch-guards.ps1`, `dispatch-guards.sh`, `impactful-action-gate.ps1`, `impactful-action-gate.sh`, `notification-audit.ps1`, `notification-audit.sh`, `SquadWatch.Delivery.ps1`; `ConnectionIsolation.Tests.ps1` (`RV-001` hook + Watch tests pass) |
| `RV-002` | High (Major) | Canonical workspace connections path `.copilot-tracking/squad/workspace-connections.json` in connector preflight | **Verified Fixed** | `Resolve-SquadConnectorDispatch.ps1:830-866` (`Resolve-WorkspaceRootFromSquadRoot`); `ConnectionIsolation.Tests.ps1` (`RV-002` test passes) |
| `RV-003` | Medium (Minor) | Single-member federation collapse rewrites member-scoped `connections.json` `"scope": "member"` to `"squad"` | **Verified Fixed** | `SquadPromotion.psm1:878-941` (`Convert-CollapsedMemberConnectionsScope`); `ConnectionLifecycle.Tests.ps1` passes |
| `RV-004` | Medium (Minor) | In-flight connector task protection on binding mutation (`authRef` drift, `request-override` `sourceScope`, partitioned `.state.json`) | **Verified Fixed** | `SquadConnectionBinding.psm1:2445-2685` (`Get-SquadInFlightConnectorTasksForBindingChange`); `ConnectionIsolation.Tests.ps1` passes |
| `RV-005` | Low (Minor) | Squad Studio `/api/connections` canonical `targetFingerprint` and multi-scope connection reporting | **Verified Fixed** | `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs:233-536`, `server.mjs:754-836`; `studio.test.mjs` (8/8 pass) |
| `RV-006` | High (Major) | Provider adapter cache key includes `namespaceKey` (`sessionId` + `workspaceRootDigest` + `squadRootRel` + `memberName` + `provider` + `bindingId` + `targetFingerprint`) | **Verified Fixed** | `SquadProviderAdapter.psm1:525-541`; `ConnectionIsolation.Tests.ps1` (`AC-GAP-02 & RV-006` test passes) |
| `RV-007` | High (Major) | Bash plugin hooks (`dispatch-guards.sh`, `impactful-action-gate.sh`, `notification-audit.sh`) invoke `Resolve-SquadConnectionBinding.ps1` for full closed-schema & target validation | **Verified Fixed** | `scripts/plugin-hooks/dispatch-guards.sh:64-156`, `impactful-action-gate.sh:162-254`, `notification-audit.sh:104-198`; `ConnectionIsolation.Tests.ps1` (`RV-001` Bash hook tests pass) |
| `RV-008` | Medium (Minor) | `Invoke-SquadDoctor.ps1` partitions in-flight connector task checks per federation member (`squadRoot` / `partitionHash`) and flags malformed `squadRoot` | **Verified Fixed** | `Invoke-SquadDoctor.ps1:203-273, 748-845`; `ConnectionLifecycle.Tests.ps1` (`RV-008` test passes) |
| `RV-009` | Low (Minor) | Studio `readLiveWorkspaceSnapshot` resolves workspace-level `workspace-connections.json` when viewing a federation member (`stateRoot !== root`) | **Verified Fixed** | `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs:398-401`; `studio.test.mjs` passes |
| `RV-010` | Medium (Minor) | `Invoke-SquadDoctor.ps1` returns `connections-connector-drift` on missing binding without strict-mode crash, and compact connector `.state.json` persists `sourceScope` and `authRefDigest` | **Verified Fixed** | `Invoke-SquadDoctor.ps1:812-829`, `Resolve-SquadConnectorDispatch.ps1:885-907`, `ConnectionIsolation.Tests.ps1:1150-1337` (`RV-010` test passes) |

---

## Final Regression Scan Across Critical Areas

| Area | Files Inspected | Scan Result |
| --- | --- | --- |
| **Plugin Hooks (PowerShell & Bash)** | `scripts/plugin-hooks/dispatch-guards.{ps1,sh}`, `impactful-action-gate.{ps1,sh}`, `notification-audit.{ps1,sh}` | **Pass** — Disk-backed `connections.json` and `workspace-connections.json` resolved via `SquadConnectionBinding.psm1` / `Resolve-SquadConnectionBinding.ps1`; fail-closed on invalid schema, raw secrets, target mismatch, or `pending-connection-binding-298`. |
| **Watch Delivery** | `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1`, `SquadWatch.psm1` | **Pass** — Disk-backed connection binding verified against delivery repository before outbound GitHub comments/labels; fail-closed on mismatch. |
| **Connector Partitioning & Resume** | `Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1` | **Pass** — `.squad-connector/partitions/<partitionHash>/` isolates concurrent federation members; compact `.state.json` carries `sourceScope` and `authRefDigest`; resume recomputes `snapshotHash` and `dispatchIdentityDigest` and quarantines on drift (`connection-identity-drift`). |
| **Squad Doctor** | `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1` | **Pass** — Validates workspace, squad, and member `connections.json`; partitions in-flight connector state checks per member; cleanly reports `connections-connector-drift` on missing bindings, `authRef` rotation, or snapshot hash drift without strict-mode exceptions. |
| **Squad Studio** | `extensions/hve-squad-studio/lib/{state-reader,server,scenarios,squad-initializer}.mjs`, `ui/app.mjs` | **Pass** — Computes canonical `sha256:<64hex>` `targetFingerprint`, validates closed schema and secret rules in `/api/connections`, and reads `workspace`, `squad`, and `member` scopes accurately across root and member views. |
| **Binding Resolver & Lease Guard** | `SquadConnectionBinding.psm1`, `Resolve-SquadConnectionBinding.ps1` | **Pass** — Enforces 6-level scope precedence (`request-override -> session-default -> member -> squad -> workspace -> connector`) with fail-closed non-descent, `StartTime`-tolerant active-PID lease protection, and in-flight task mutation protection (`Write-SquadConnectionsFile`). |
| **Provider Adapter & Cache Namespace** | `SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1` | **Pass** — Isolates adapter cache entries by `namespaceKey` + `provider` + `bindingId` + `targetFingerprint`, bounds `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR` paths (`<= 39` chars relative), and preserves `AZURE_EXTENSION_DIR`. |
| **Packaging, Headers & Hot-File Budgets** | `scripts/Build-SquadPlugin.ps1`, `tests/tier0/HotFileBudget.Tests.ps1`, `scripts/Test-SourceHeaders.ps1` | **Pass** — All 38 hot-file budget tests pass, all 449 eligible source files pass `Test-SourceHeaders.ps1`, and `Invoke-ScriptAnalyzer` reports 0 `Error`-severity findings. |

---

## Material Residual Risks

* **Material Blocking Risks**: `none`.
* **Non-Blocking Residual Observation**:
  * In `Invoke-SquadDoctor.ps1:817-819`, when `$pinnedFileScope` (`workspace`, `squad`, or `member`) has no matching binding in that specific file scope (`@($matchingEntry).Count -eq 0`), Doctor falls back to `@($candidates | Select-Object -Last 1)` if an identically named `bindingId` exists in another active scope for the same member. If that fallback binding has a different target or `authRef`, `Test-SquadConnectionDispatchSnapshot` immediately flags `connections-connector-drift`; if it has an identical target and `authRef`, Doctor treats the binding as satisfied while `Invoke-SquadConnectorDispatch.ps1 -Phase resume` (for scope-hierarchy-resolved tasks whose `snapshot.scope` changed) or `Write-SquadConnectionsFile` (at removal time from `$effectivePinnedScope`) still enforces strict scope-level drift protection.

---

## Validation Commands & Exact Results

| Command | Result |
| --- | --- |
| `Invoke-Pester -Path 'tests/tier0/ConnectionIsolation.Tests.ps1', 'tests/tier1/ConnectionLifecycle.Tests.ps1' -Output Detailed` | **Passed: 22, Failed: 0, Skipped: 0** (`ConnectionIsolation.Tests.ps1`: 17/17 passed including `RV-010`; `ConnectionLifecycle.Tests.ps1`: 5/5 passed including `RV-008`) |
| `$c = New-PesterContainer -Path 'tests/tier0/ConnectorDispatch.Tests.ps1' -Data @{ SourceRoot = (Get-Location).Path }; Invoke-Pester -Container $c` | **Passed: 96, Failed: 0, Skipped: 0** (196.93s) |
| `$c = New-PesterContainer -Path 'tests/tier0/HotFileBudget.Tests.ps1' -Data @{ SourceRoot = (Get-Location).Path }; Invoke-Pester -Container $c` | **Passed: 38, Failed: 0, Skipped: 0** (1.82s) |
| `node --test tests/tier0/squad-studio/studio.test.mjs` | **pass 8, fail 0** (6021.34ms) |
| `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` | **Pass** (`Eligible=449 Headed=449 Excluded=190`, exit code `0`) |
| `@('squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1', 'squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1', 'tests/tier0/ConnectionIsolation.Tests.ps1') \| ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Settings PSScriptAnalyzerSettings.psd1 \| Where-Object { $_.Severity -eq 'Error' } }` | **0 Error-severity findings** |

---

## Parent Decision Record

### Current Disposition

* **Participation**: `agent-owned`
* **Walkthrough**: `skipped-auto`
* **Review Execution**: `Complete`
* **Final Outcome**: `Conformant`
* **Verdict**: `Pass` (`Approve`)
* **Next Action**: `none` (ready for closeout handoff)

### Decision History

| Event ID | Kind | Value | Provenance / Notes |
| --- | --- | --- | --- |
| `PDR-001` | `participation` | `agent-owned` | Automatic Squad Reviewer closeout dispatch for `issue-298` |
| `PDR-002` | `walkthrough` | `skipped-auto` | No open findings remain; `RV-001` through `RV-010` verified fixed |
| `PDR-003` | `execution` | `Complete` | `RV-010` remediation diff, compact snapshot schema, Doctor drift handling, and regression tests verified |
| `PDR-004` | `outcome` | `Conformant` | All 10 review items (`RV-001`..`RV-010`) resolved; 164 focused tests (`17 + 5 + 96 + 38 + 8`), header checks, and analyzer checks pass |
