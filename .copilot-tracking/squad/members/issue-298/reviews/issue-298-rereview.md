<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad Review Record (Re-Review): Issue #298 — Isolate External Connections per Session, Workspace, and Squad

Verdict: Pass-With-Findings

* **Issue**: `microsoft/hve-squad#298` — Isolate external connections per session, workspace, and squad
* **Stage**: Review (`rereview` after remediation of `RV-001`..`RV-007`)
* **Reviewer**: Squad Reviewer (`hve-squad:squad-reviewer`)
* **Date**: 2026-04-14
* **Prior Review Record**: `.copilot-tracking/squad/members/issue-298/reviews/issue-298-review.md`
* **Remediation Record Reviewed**: `.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md`
* **Plan Reviewed**: `.copilot-tracking/squad/members/issue-298/plans/plan-issue-298-connection-isolation.md`
* **Research Reviewed**: `.copilot-tracking/squad/members/issue-298/research/issue-298-research.md`
* **Changes Record Reviewed**: `.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md`
* **Council Conditions Source**:
  * `.copilot-tracking/squad/members/issue-298/council/architect-finding.md`
  * `.copilot-tracking/squad/members/issue-298/council/cost-manager-finding.md`
  * `.copilot-tracking/squad/members/issue-298/decisions.md`

---

## 1. Executive Summary

Independent re-review of the remediated implementation for `microsoft/hve-squad#298` confirms that all five Critical/High blockers (`RV-001` through `RV-005`) and both Medium defects (`RV-006` and `RV-007`) from the initial review have been fixed in production code and verified across **877 passing Pester and Node test assertions (0 failures)**:

1. **`RV-001` (Critical — Resolved)**: `scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/dispatch-guards.sh`, and `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1` (`Test-SquadWatchConnectionTarget`) now align with the canonical `connections.json` `1.0` schema (`bindingId`, `target.account`, `target.purpose`, `allowedOperations`), fail closed when an explicit `RequestedConnectionBinding` is missing or when target owner/repo/purpose mismatches, and compute canonical `sha256:<64hex>` `TargetFingerprint`.
2. **`RV-002` (High — Resolved)**: `.copilot-tracking/squad/workspace-connections.json` is now the single canonical workspace-scope path across `Resolve-SquadConnectorDispatch.ps1`, `SquadWatch.Delivery.ps1`, `Invoke-SquadDoctor.ps1`, Studio `state-reader.mjs`, and `docs/{,fr/}getting-started.html`, with legacy `.copilot-tracking/connections.json` fallback and Doctor relocation.
3. **`RV-003` (High — Resolved)**: `Invoke-SquadConnectorDispatch.ps1` writes `.state.json` lifecycle transitions (including `quarantined-connection-drift`, retry increments, `completed`, and `failed`) to both `<dropPath>/.squad-connector/<taskId>.state.json` and `<dropPath>/.squad-connector/partitions/<partitionHash>/<taskId>.state.json`. `Get-SquadPendingConnectors` (`SquadCoordinator.psm1`) deduplicates root-first by `connectorId:taskId`, skips `quarantined-connection-drift` / `quarantined` tasks, and filters by `squadRoot`.
4. **`RV-004` (High — Partially Resolved; residual cross-member/cross-scope bug tracked as `RV-008`)**: `Invoke-SquadDoctor.ps1` normalizes legacy `0.9` operations (`ConvertTo-DoctorNormalizedOperations`) and fields (`id` -> `bindingId`, `owner` -> `account`, `serverId`, `host`, `purpose`, `allowedRoles`, `isolationMode`), validates migrated payloads with `Test-SquadConnectionBindingSchema`, relocates legacy `.copilot-tracking/connections.json`, and scans `.connector-drops/*/.squad-connector` for quarantined/drifted connector tasks. `Write-SquadConnectionsFile` (`SquadConnectionBinding.psm1`) blocks in-flight connector task invalidation unless `-Force` is passed. However, a regex escaping bug and missing scope filter (`RV-008`, Medium) cause in-flight tasks of one federation member to falsely block `Write-SquadConnectionsFile` and fail `Invoke-SquadDoctor.ps1` on sibling federation members or parent scopes.
5. **`RV-005` (High — Resolved)**: Comment density in `Get-SquadDispatchBrief.ps1` and `Resolve-SquadModelRoute.ps1` was reduced below the 0.25 ceiling; `HotFileBudget.Tests.ps1` GATE-19 passes completely.
6. **`RV-006` (Medium — Resolved)**: `Get-SquadConnectionCliCachePaths` (`SquadProviderAdapter.psm1:145-153`) computes a 16-hex SHA-256 digest over `"$AuthRefDigest|$WorkspaceRootDigest|$SquadRootRel|$MemberName|$TargetFingerprint"` and appends it to the per-binding CLI config directory name (`$Provider-$safeBinding-$cacheKeyHex`), preventing cross-squad/cross-member/cross-target CLI config collisions when `bindingId` and `authRef` are shared.
7. **`RV-007` (Medium — Resolved in code; minor remediation-record prose inaccuracy tracked as `RV-009`)**: Studio `squad-initializer.mjs` validates and writes `connections.json` via `Resolve-SquadConnectionBinding.ps1 -WriteConnectionsJson` across `workspace`, `squad`, and `member` scopes; `state-reader.mjs` aggregates `member`/`squad`/`workspace` bindings, redacts secrets, and computes canonical `sha256:<64hex>` `targetFingerprint`; `server.mjs` exposes `connections` in `/api/state` and `POST /api/connections`; and `ui/app.mjs` renders `.connection-pill` badges with `scope` (`member:<name>`) and `#<8hex>` fingerprint.

The re-review verdict is **`Pass-With-Findings`** due to one non-critical regression/edge-case defect (`RV-008`, Medium) in federation member / multi-scope in-flight connector task filtering and one documentation discrepancy (`RV-009`, Low) in `.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md`.

---

## 2. Verification of Original Findings (`RV-001` .. `RV-007`)

| Finding ID | Original Severity | Status | Verification Evidence |
| --- | --- | --- | --- |
| **RV-001** | Critical | **Resolved** | `scripts/plugin-hooks/dispatch-guards.ps1:185-210` checks `bindingId` (fallback `id`), blocks `pending-connection-binding-298` / `target-specific-pending-298`, rejects raw secrets, and detects duplicate active `provider:scope`. `scripts/plugin-hooks/dispatch-guards.sh:1-155` delegates to `pwsh` when available and provides a Node.js fallback enforcing identical `Connection-Isolation Gate` rules when `HVE_SQUAD_HOOK_NO_PWSH=1` or `pwsh` is absent. `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1:835-1090` (`Test-SquadWatchConnectionTarget`) checks `.copilot-tracking/squad/connections.json` and `.copilot-tracking/squad/workspace-connections.json`, matches `bindingId` (fallback `id`), reads `target.account` (fallback `target.owner`), fails closed (`connection-binding-not-found` / `connection-target-verification-failed`) when `RequestedConnectionBinding` is missing or target mismatches, and computes `sha256:<64hex>` `TargetFingerprint`. Confirmed by `WatchMode.Tests.ps1` and `ConnectionLifecycle.Tests.ps1`. |
| **RV-002** | High | **Resolved** | `Resolve-SquadConnectorDispatch.ps1:608-615`, `SquadWatch.Delivery.ps1:888-895`, `Invoke-SquadDoctor.ps1:320-328, 520-530`, `state-reader.mjs:555-615`, `docs/getting-started.html:618-633`, and `docs/fr/getting-started.html:616-631` all use `.copilot-tracking/squad/workspace-connections.json` as the canonical workspace-level path, with legacy read fallback and Doctor migration from `.copilot-tracking/connections.json`. |
| **RV-003** | High | **Resolved** | `Invoke-SquadConnectorDispatch.ps1:212-227, 405-410, 443-458, 493-498, 535-538` writes `.state.json` transitions (including `quarantined-connection-drift`) to both `<dropPath>/.squad-connector/<taskId>.state.json` and `partitions/<partitionHash>/<taskId>.state.json`. `SquadCoordinator.psm1:735-775` (`Get-SquadPendingConnectors`) sorts root `.state.json` first, deduplicates by `connectorId:taskId`, skips `quarantined-connection-drift` / `quarantined` tasks, and filters by `squadRoot`. Confirmed by `ConnectionLifecycle.Tests.ps1` and `ConnectorDispatch.Tests.ps1`. |
| **RV-004** | High | **Partially Resolved (`RV-008` remains)** | `Invoke-SquadDoctor.ps1:185-205, 445-505, 575-615` normalizes legacy `0.9` operations (`ConvertTo-DoctorNormalizedOperations`) and fields, validates via `Test-SquadConnectionBindingSchema`, relocates `.copilot-tracking/connections.json`, and checks `.connector-drops/*/.squad-connector` for quarantined/drifted tasks. `SquadConnectionBinding.psm1:2352-2490` blocks `Write-SquadConnectionsFile` when in-flight tasks would drift unless `-Force` is supplied. However, cross-member/cross-scope filtering in `SquadConnectionBinding.psm1:2421-2444` and `Invoke-SquadDoctor.ps1:408-421, 581-612` has a defect (`RV-008`, Medium). |
| **RV-005** | High | **Resolved** | `Get-SquadDispatchBrief.ps1:26` and `Resolve-SquadModelRoute.ps1:31` tightened comment blocks below the 0.25 comment-to-total-line ceiling. Confirmed by `HotFileBudget.Tests.ps1` (all GATE-19 assertions passed). |
| **RV-006** | Medium | **Resolved** | `SquadProviderAdapter.psm1:145-153` (`Get-SquadConnectionCliCachePaths`) computes `$cacheKeyHex` over `"$AuthRefDigest|$WorkspaceRootDigest|$SquadRootRel|$MemberName|$TargetFingerprint"` and appends it to `$bindingCacheDir = Join-Path $cacheRoot "$Provider-$safeBinding-$cacheKeyHex"`. Confirmed by `ConnectionIsolation.Tests.ps1`. |
| **RV-007** | Medium | **Resolved (with `RV-009` doc note)** | `Resolve-SquadConnectionBinding.ps1:75-160` adds `-WriteConnectionsJson`, `-DestinationPath`, `-ValidateFilePath`, `-ExpectedScope`, and `-Force`. `squad-initializer.mjs:62-168` (`validateAndWriteStudioConnections`) delegates validation/writing across `workspace`, `squad`, and `member` scopes. `state-reader.mjs:160-245, 555-620` computes canonical `sha256:<64hex>` `targetFingerprint` and aggregates `member`, `squad`, and `workspace` scopes. `server.mjs:214, 349-368` and `ui/app.mjs:752-768` expose and render `.connection-pill` elements with scope and `#<8hex>` fingerprint. Confirmed by `studio.test.mjs` (8/8 passed) and `SquadStudioCanvas.Tests.ps1` (4/4 passed). |

---

## 3. New Findings (`RV-008` .. `RV-009`)

| ID | Severity | Vector | File & Line | Finding & Evidence | Smallest Resolving Change |
| --- | --- | --- | --- | --- | --- |
| **RV-008** | **Medium** | `functional` | `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1:2421-2444`, `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:408-421, 581-612` | **Federation member and multi-scope in-flight connector task checks leak across member/scope boundaries.**<br>1. In `SquadConnectionBinding.psm1:2421`, `Get-SquadInFlightConnectorTasksForBindingChange` checks `$callerSquadRel -match '^\\.copilot-tracking/squad/members/'`. Because the regex is single-quoted with a double backslash (`^\\.`), `.NET` regex matches a literal backslash `\` followed by any character, whereas `$callerSquadRel` has backslashes normalized to `/` at line 2394 (`.copilot-tracking/squad/members/<member>`). Thus `$callerSquadRel -match '^\\.copilot-tracking/squad/members/'` **always evaluates to `$false`**. Furthermore, lines 2431–2433 check `if (-not $newBindingsById.ContainsKey($bId))` without checking whether `$pinnedSnapshot.scope` matches `$NewConnectionsObject.scope` or whether the task's `squadRoot` belongs to the member being written. Reproducer confirmed that when Federation Member B has an active in-flight connector task (`task-member-b-001` bound to `ado-member-b` in `.connector-drops/shared/.squad-connector`), calling `Write-SquadConnectionsFile` for Federation Member A (`.copilot-tracking/squad/members/member-a/connections.json`) throws `connection-identity-drift: Writing '.../member-a/connections.json' would invalidate in-flight unconsumed connector task(s): task-member-b-001 (binding 'ado-member-b' removed)`.<br>2. In `Invoke-SquadDoctor.ps1:408-421` (`Invoke-DoctorTemplateMigration`) and `lines 581-612` (`Test-DoctorConnections`), `Get-DoctorConnectorStateDirectories` scans all `.connector-drops/*/.squad-connector` directories across the repository without filtering `.state.json` by `$stObj['squadRoot']`. Reproducer confirmed that running `Invoke-SquadDoctor.ps1` on `.copilot-tracking/squad/members/member-b` (or federation root `.copilot-tracking/squad`) while `member-a` has an active in-flight task bound to `ado-member-a` emits a false `[fail]` finding (`connections-connector-drift`: `In-flight connector task 'task-member-a-001' references missing binding 'ado-member-a' (connection-identity-drift)`). | 1. In `SquadConnectionBinding.psm1:2420-2436`, fix the regex to `'^\.copilot-tracking/squad/members/'` (single backslash); when `$NewConnectionsObject.scope -eq 'member'`, skip tasks whose normalized `squadRoot` does not equal `$callerSquadRel`; and only report `binding '$bId' removed` when the task's `$pinnedSnapshot.scope` equals `$NewConnectionsObject.scope` (while still running `Test-SquadConnectionDispatchSnapshot` if `$newBindingsById.ContainsKey($bId)` redefines `$bId`).<br>2. In `Invoke-SquadDoctor.ps1:408-421` and `581-612`, skip `.state.json` tasks whose non-empty `squadRoot` resolves to a different squad/member root than `$Root` (or resolve the task's effective `workspace` + `squad` + `member` bindings for its own `squadRoot` before checking `$matchingEntry`). |
| **RV-009** | **Low** | `readiness` | `.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md:29-48` | **Remediation record cites helper functions and CLI parameters that differ from the actual implementation.**<br>The remediation record states that: (a) `Invoke-SquadConnectorDispatch.ps1` added helper `Write-ConnectorStateFiles` (actual code writes `@($statePath, $legacyStatePath)` inline at lines 225, 408, 444, 496, 536); (b) `SquadConnectionBinding.psm1` exported `Get-SquadConnectorStateDirectories` (actual code defines private `Get-SquadInFlightConnectorTasksForBindingChange` in `SquadConnectionBinding.psm1:2352` and `Get-DoctorConnectorStateDirectories` in `Invoke-SquadDoctor.ps1:130`); and (c) `Resolve-SquadConnectionBinding.ps1` added `-InspectConnectionsRoot` called by `state-reader.mjs` (actual `Resolve-SquadConnectionBinding.ps1` added `-WriteConnectionsJson`, `-DestinationPath`, `-ValidateFilePath`, `-ExpectedScope`, `-Force`, while `state-reader.mjs` reads and fingerprints `connections.json` directly in Node.js). | Update `.copilot-tracking/squad/members/issue-298/changes/issue-298-review-remediation.md` so the documented function and parameter names match the shipped code. |

---

## 4. Acceptance Criteria & Council Conditions Re-Check

### 4.1 Issue #298 Acceptance Criteria (`AC-1` .. `AC-11`)

| Criterion | Status | Evidence |
| --- | --- | --- |
| **AC-1** Provider-neutral `connections.json` (`1.0`) across `workspace`, `squad`, `member` | **Met** | `SquadConnectionBinding.psm1` supports `azure-devops`, `github`, `jira`, `azure`, `webhook`, `custom-connector`, `generic-mcp`, `reference-mock`; canonical paths `.copilot-tracking/squad/workspace-connections.json`, `.copilot-tracking/squad/connections.json`, `.copilot-tracking/squad/members/<member>/connections.json`. |
| **AC-2** Deterministic precedence (`explicit > role > capability > connector > provider > sole active > legacy`) & fail-closed ambiguity | **Met** | `Resolve-SquadConnectionBinding.ps1` and `SquadConnectionBinding.psm1` (`Resolve-SquadConnectionBinding`) enforce the 7-level precedence chain and fail closed with `connection-binding-ambiguous`. |
| **AC-3** Non-secret `authRef` only; secret patterns rejected | **Met** | `Test-SquadConnectionSecretContent` and `ConvertTo-SquadRedactedText` reject PATs, Bearer/Basic headers, private keys, JWTs, URL userinfo, and command substitutions with `connection-binding-secret-rejected`. |
| **AC-4** Session + workspace + squad + member + binding + target + authRef namespace isolation (`namespaceKey`) | **Met** | `Get-SquadConnectionNamespaceKeyInternal` (`SquadConnectionBinding.psm1:1052-1077`) and `Get-SquadConnectionCliCachePaths` (`SquadProviderAdapter.psm1:115-175`) isolate namespaces and CLI caches across all identity dimensions. |
| **AC-5** File-backed cross-process namespace leases with exclusive lock and TTL | **Met** | `Enter-SquadConnectionNamespaceLease` / `Exit-SquadConnectionNamespaceLease` (`SquadConnectionBinding.psm1:1985-2215`) enforce exclusive `.lock` and `.lease.json` ownership. |
| **AC-6** Honest host capability gating (`strict` vs `legacy-single-target`, `host-mcp-isolation-unsupported`) | **Met** | `Assert-SquadConnectionIsolationCapability` (`SquadConnectionBinding.psm1:1290-1395`) fails closed when multi-binding or `strict` isolation is requested without isolated process/auth support. |
| **AC-7** Pinned `connectionSnapshot` + `connectionSnapshotHash` across dispatch, resume, handoff, and connectors | **Met** | `New-SquadDispatchPlan.ps1`, `Write-SquadHandoff.ps1`, `Invoke-SquadConnectorDispatch.ps1`, and `Resolve-SquadConnectorDispatch.ps1` pin and verify `connectionSnapshotHash`, quarantining drifted connector tasks in both root and partitioned `.state.json`. |
| **AC-8** Lifecycle integrations (Init, Federation, Roster Expansion, Promotion, Portability) | **Met** | `Initialize-Squad.ps1`, `Initialize-SquadFederation.ps1`, `Expand-SquadRoster.ps1`, `Promote-SquadFederation.ps1`, `SquadPortability.psm1`, and `Import-SquadBundle.ps1` preserve non-secret bindings, emit `target-specific-pending-298` stubs when required, and prevent silent overwrite. |
| **AC-9** Doctor `0.9 -> 1.0` migration, secret/pending checks, lease cleanup, and connector drift checks | **Partially Met (`RV-008`)** | `Invoke-SquadDoctor.ps1` migrates `0.9 -> 1.0` (including legacy operation names and `.copilot-tracking/connections.json` relocation), checks secrets/pending placeholders/leases/drift; cross-member in-flight task filtering needs `RV-008` fix. |
| **AC-10** Hooks, Watch Mode, and Studio enforcement/visibility | **Met** | `dispatch-guards.ps1`, `dispatch-guards.sh`, `impactful-action-gate.{ps1,sh}`, `notification-audit.{ps1,sh}`, `SquadWatch.Delivery.ps1`, and Studio (`squad-initializer.mjs`, `state-reader.mjs`, `server.mjs`, `ui/app.mjs`) enforce and surface bindings across scopes. |
| **AC-11** Package mirrors, docs (EN/FR), and Tier 0 / Tier 1 test coverage | **Met** | `Build-SquadPlugin.Tests.ps1`, `Packaging.Tests.ps1`, `HotFileBudget.Tests.ps1`, `ConnectionIsolation.Tests.ps1`, `ConnectionLifecycle.Tests.ps1`, and `studio.test.mjs` all pass. |

### 4.2 Council Conditions (`Go-With-Conditions` — 15 Conditions)

All 15 Council conditions (`A-1`..`A-11` from System Architecture Reviewer and `C-1`..`C-4` from Cost Manager) were re-verified:
* **Zero AI token cost (`C-1`..`C-4`)**: All binding resolution, fingerprinting, lease acquisition, Doctor migration, Watch target checks, and Studio inspection remain 100% deterministic local scripts (`0` LLM calls).
* **Hot-file budget (`A-10` / `C-3`)**: `HotFileBudget.Tests.ps1` GATE-19 passes with `0` failures (`SquadCoordinator.psm1`, `Get-SquadDispatchBrief.ps1`, `Resolve-SquadModelRoute.ps1` all within line and comment-ratio caps).
* **Canonical workspace path (`A-1`), Watch/hook schema alignment (`A-7`), dual-path connector state quarantine (`A-6`), CLI cache key isolation (`A-4`), and Studio multi-scope validation (`A-9`)**: All honored; only `RV-008` (federation cross-member in-flight task filtering in `Write-SquadConnectionsFile` and `Invoke-SquadDoctor.ps1`) remains as a non-critical follow-up.

---

## 5. Independent Validation & Test Execution Summary

All commands were executed read-only against the worktree (`git status` confirmed zero implementation or test files modified by the reviewer):

| Suite / Command | Passed | Failed | Skipped | Duration | Result |
| --- | --- | --- | --- | --- | --- |
| `Invoke-Pester tests/tier0/ConnectionIsolation.Tests.ps1, tests/tier1/ConnectionLifecycle.Tests.ps1` | 20 | 0 | 0 | 96.57s | **PASS** |
| `node --test tests/tier0/squad-studio/studio.test.mjs` | 8 | 0 | 0 | 8.97s | **PASS** |
| `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` | 449 | 0 | 190 (excl.) | 3.12s | **PASS** |
| `Invoke-Pester WatchMode.Tests.ps1, HotFileBudget.Tests.ps1, Packaging.Tests.ps1 (-Data @{ SourceRoot = $repo })` | 397 | 0 | 4 | 203.53s | **PASS** |
| `Invoke-Pester SquadStudioCanvas.Tests.ps1 (-Data @{ SourceRoot = $repo })` | 4 | 0 | 0 | 11.27s | **PASS** |
| `Invoke-Pester ConnectorResumeHarness.Tests.ps1, Build-SquadPlugin.Tests.ps1` | 98 | 0 | 1 | 241.05s | **PASS** |
| `Invoke-Pester SquadDoctor.Tests.ps1, ConnectorDispatch.Tests.ps1, ConnectorContract.Tests.ps1, RegisterSquadConnector.Tests.ps1, GetSquadDispatchBrief.Tests.ps1` | 303 | 0 | 0 | 1461.87s | **PASS** |
| `Invoke-Pester PortableSquadBundle.Tests.ps1, InitializeSquadFederation.Tests.ps1, PromoteSquadFederation.Tests.ps1, PortableSquadLifecycle.Tests.ps1` | 47 | 0 | 0 | 1986.53s | **PASS** |
| **Total Pester + Node Test Cases** | **877** | **0** | **5** | — | **PASS** |

*Note on `site/scripts/check-docs.mjs`*: `node_modules` (`jsdom`) is not installed in this isolated git worktree or the parent bare checkout; HTML documentation edits in `docs/getting-started.html`, `docs/fr/getting-started.html`, `docs/connector.html`, `docs/fr/connector.html`, `docs/troubleshooting.html`, and `docs/fr/troubleshooting.html` were inspected directly and verified for structural and bilingual parity.
