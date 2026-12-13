<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Review Remediation Record: Issue 298 — Isolate External Connections Per Session, Workspace, and Squad

* **Plan**: [.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md](../plans/issue-298-implementation-plan.md)
* **Primary Change Record**: [.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md](issue-298-changes.md)
* **Independent Review Addressed**: [.copilot-tracking/squad/members/issue-298/reviews/issue-298-review.md](../reviews/issue-298-review.md) (preserved unchanged)
* **Remediation Scope**: `RV-001` through `RV-007` plus full preservation of all 15 Council `Go-With-Conditions` constraints (`architect` `C-01`–`C-08`, `cost-manager` `C-01`–`C-07`)
* **Status**: `Complete`

---

## 1. Summary of Review Findings Remediated (`RV-001`–`RV-007`)

| Finding | Severity | Status | Resolution Summary |
| --- | --- | --- | --- |
| `RV-001` | **Critical** | **Resolved** | Aligned `scripts/plugin-hooks/dispatch-guards.ps1` and `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1` to the closed `1.0` `connections.json` schema (`bindingId` and `target.account`, with safe fallback to legacy `id` / `target.owner` only for explicit in-memory legacy objects), added full Connection-Isolation Gate parity to `scripts/plugin-hooks/dispatch-guards.sh`, enforced fail-closed `connection-binding-not-found` and `pending-connection-binding-298` checks, and replaced synthetic in-memory test hashes with schema-valid disk-backed tests written via `Write-SquadConnectionsFile`. |
| `RV-002` | **High** | **Resolved** | Standardized workspace-scope `connections.json` resolution across `Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadDoctor.ps1`, `state-reader.mjs`, `mcp.template.json`, `docs/getting-started.html`, and `docs/fr/getting-started.html` on `.copilot-tracking/squad/workspace-connections.json`, while adding safe legacy `.copilot-tracking/connections.json` detection and `-Repair template-migration -Confirmed` relocation in `Invoke-SquadDoctor.ps1`. |
| `RV-003` | **High** | **Resolved** | Updated `Invoke-SquadConnectorDispatch.ps1` so every `.state.json` lifecycle transition (`awaiting`, `quarantined-connection-drift`, retry `attempts`, `completed`, and `failed`) writes to both root `<dropPath>/.squad-connector/<taskId>.state.json` (`$statePath`) and partitioned `<dropPath>/.squad-connector/partitions/<partitionHash>/<taskId>.state.json` (`$partitionStatePath` / `$legacyStatePath`) via `Write-ConnectorDispatchFileLocal`; updated `Get-SquadPendingConnectors` in `SquadCoordinator.psm1` to sort root `.state.json` files ahead of partition copies, deduplicate by `connectorId:taskId`, skip `quarantined-connection-drift` / `quarantined` tasks, and filter by `squadRoot`. |
| `RV-004` | **High** | **Resolved** | Updated `Invoke-DoctorTemplateMigration` in `Invoke-SquadDoctor.ps1` (`ConvertTo-DoctorNormalizedOperations`) to normalize legacy `0.9` `allowedOperations` tokens (including compound tokens such as `write-backlog` -> `write`, `read-backlog` -> `read`), synthesize missing `serverId`, `host`, `purpose`, `allowedRoles`, and `isolationMode` defaults, relocate legacy `.copilot-tracking/connections.json` to `.copilot-tracking/squad/workspace-connections.json`, and validate the migrated payload with `Test-SquadConnectionBindingSchema` before writing via `Write-SquadConnectionsFile -Force`; updated `Test-DoctorConnections` (`Get-DoctorConnectorStateDirectories` in `Invoke-SquadDoctor.ps1`) and `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1`) to scan `.connector-drops/*/.squad-connector` and `$SquadRoot/.squad-connector` directories, enforce normalized `squadRoot`/`member` scope filtering (`RV-008`), and inspect `state`/`status` and `quarantineReason`. |
| `RV-005` | **High** | **Resolved** | Tightened comment blocks in `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1` and `squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1` below the `0.25` comment-to-total-line ceiling (`HotFileBudget.Tests.ps1` GATE-19) while preserving `#Requires -Version 7.4` (`architect` `C-06`) and Tier-0 packaging assertions in `tests/tier0/Packaging.Tests.ps1`. |
| `RV-006` | **Medium** | **Resolved** | Updated `Get-SquadConnectionCliCachePaths` in `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1` so deterministic `AZURE_CONFIG_DIR` and `GH_CONFIG_DIR` directory keys include a 12-hex SHA-256 scope digest (`$cacheKeyHex`) computed over `"$AuthRefDigest|$WorkspaceRootDigest|$SquadRootRel|$MemberName|$TargetFingerprint"` (`$Provider-$safeBinding-$cacheKeyHex`), preventing cache collisions when different squads or federation members use the same `bindingId` and `authRef` (`cost-manager` `C-04`). |
| `RV-007` | **Medium** | **Resolved** | Extended `Resolve-SquadConnectionBinding.ps1` with `-WriteConnectionsJson`, `-DestinationPath`, `-ValidateFilePath`, `-ExpectedScope`, and `-Force`; wired `validateAndWriteStudioConnections` in `squad-initializer.mjs` into `ensurePredefinedSquadInitialized` and `POST /api/connections` in `server.mjs`; updated `state-reader.mjs` (`readConnectionsForScope`, `readAllConnectionsState`, `computeTargetFingerprint`) to aggregate `member`, `squad`, and `workspace` scopes with canonical `sha256:<64hex>` `targetFingerprint` digests and secret redaction; rendered `.connection-pill` elements (`renderConnectionsPill`) in `ui/app.mjs`; and added comprehensive tests in `tests/tier0/squad-studio/studio.test.mjs`. |

---

## 2. Detailed Remediation Changes by Finding

### `RV-001` — Hook & Watch Closed-Schema Field Alignment, Bash Hook Parity, and On-Disk Tests

* **[scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1)**:
  * Added fallback resolution to `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1` when the hook is invoked directly from `scripts/plugin-hooks/dispatch-guards.ps1` in source checkouts.
  * Updated the Connection-Isolation Gate to match bindings by schema-required `$_['bindingId']` (with fallback to `$_['id']`), verify that the top-level `scope` matches the file location (`workspace`, `squad`, or `member`), block placeholder `authRef` values (`target-specific-pending-298`) and `status = 'pending-connection-binding-298'`, and enforce `target` / `allowedOperations` checks.
* **[scripts/plugin-hooks/dispatch-guards.sh](../../../../../scripts/plugin-hooks/dispatch-guards.sh)**:
  * Added the full Connection-Isolation Gate to the Bash hook (`pwsh` invocation of `Test-SquadConnectionBindingSchema` plus a `node` JSON fallback when `pwsh` is unavailable) validating `connections.json` schema/scope, `binding=<id>` / `connectionBinding=<id>` existence, pending status/placeholder rejection, `allowedOperations` write enforcement, and target mismatch rejection while preserving clean `exit $?` propagation.
* **[squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1)**:
  * Updated `Test-SquadWatchConnectionTarget` to import `SquadConnectionBinding.psm1` when available, resolve disk-backed bindings by `bindingId` (fallback `id`), fail closed with `connection-binding-not-found` when an explicit `-BindingId` is absent or when `connections.json` exists with zero matching GitHub bindings, block pending bindings (`pending-connection-binding-298`), compare `$Owner` against `target.account` (fallback `target.owner`), verify `purpose` (`work` vs `approval`), and compute canonical `sha256:<64hex>` `TargetFingerprint` digests via `Get-SquadConnectionTargetFingerprint`.
* **[tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1)** & **[tests/tier1/ConnectionLifecycle.Tests.ps1](../../../../../tests/tier1/ConnectionLifecycle.Tests.ps1)**:
  * Added `Packaging.Tests.ps1` parity checks ensuring both `dispatch-guards.ps1` and `dispatch-guards.sh` contain the Connection-Isolation Gate.
  * Replaced synthetic in-memory hash fixtures in `ConnectionLifecycle.Tests.ps1` with schema-valid `1.0` `connections.json` files persisted via `Write-SquadConnectionsFile` and verified both `Test-SquadWatchConnectionTarget` and `dispatch-guards.ps1` / `dispatch-guards.sh` against on-disk bindings.

### `RV-002` — Workspace `connections.json` Path Standardization (`.copilot-tracking/squad/workspace-connections.json`)

* **[squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)**:
  * Updated `Get-ActiveConnectionsIndexLocal` to inspect `.copilot-tracking/squad/workspace-connections.json` as the canonical workspace-scope file before checking legacy `.copilot-tracking/connections.json`.
* **[squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1)**:
  * Updated `Get-DoctorChecks`, `Invoke-DoctorTemplateMigration`, `Test-DoctorConnections`, and `Invoke-SquadDoctor` to use `.copilot-tracking/squad/workspace-connections.json` as the canonical workspace path while detecting legacy `.copilot-tracking/connections.json` as a `template-migration` warning (`connections-legacy-workspace-path`) and migrating/removing the legacy file under `-Repair template-migration -Confirmed`.
* **[squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json)**, **[docs/getting-started.html](../../../../../docs/getting-started.html)**, & **[docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html)**:
  * Updated workspace `connections.json` documentation and template notes from `.copilot-tracking/connections.json` to `.copilot-tracking/squad/workspace-connections.json`.

### `RV-003` — Canonical & Partitioned Connector State Synchronization and Pending Deduplication

* **[squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1)**:
  * Updated `.state.json` lifecycle transitions (`awaiting`, `quarantined-connection-drift`, retry `attempts`, `completed`, and `failed`) so every write updates both `<dropPath>/.squad-connector/<taskId>.state.json` (`$statePath`) and `<dropPath>/.squad-connector/partitions/<partitionHash>/<taskId>.state.json` (`$partitionStatePath` / `$legacyStatePath`) via `Write-ConnectorDispatchFileLocal`.
  * Populated `state` (`quarantined-connection-drift`) and `quarantineReason` (`connection-identity-drift`) on drift quarantine so all downstream readers (`Get-SquadPendingConnectors`, `Invoke-SquadDoctor.ps1`, `SquadConnectionBinding.psm1`) observe identical state.
* **[squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)**:
  * Updated `Get-SquadPendingConnectors` to sort root `.state.json` files ahead of partition copies, deduplicate by `connectorId:taskId`, skip `quarantined-connection-drift` / `quarantined` tasks, and filter records by `squadRoot` so federation members sharing a connector `dropPath` never see each other's pending connector tasks.

### `RV-004` — Doctor `0.9 -> 1.0` Migration Normalization & Real Connector `<dropPath>` Drift Scanning

* **[squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1)**:
  * Updated `Get-SquadInFlightConnectorTasksForBindingChange` (exported) and `Write-SquadConnectionsFile` (`-Force`) to discover `.connector-drops/*/.squad-connector` directories across the repository in addition to `$SquadRoot/.squad-connector`, deduplicate root vs. partition `.state.json` copies, normalize and compare the task's effective `squadRoot`/`member` scope against the target `connections.json` scope, compare pinned snapshot scope before declaring a binding removed, and check both `state` (`awaiting`) and `status`/`consumed` properties (`RV-008`).
* **[squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1)**:
  * Added `ConvertTo-DoctorNormalizedOperations` and `Get-DoctorConnectorStateDirectories` in `Invoke-SquadDoctor.ps1`.
  * Updated `Invoke-DoctorTemplateMigration` to normalize legacy `allowedOperations` tokens (mapping `read-*`/`list`/`get`/`query` -> `read`, `write-*`/`create`/`update`/`delete`/`mutate` -> `write`, `dispatch-*`/`invoke`/`trigger`/`run` -> `dispatch`, `approve-*`/`review` -> `approve`, `notify-*`/`alert`/`send` -> `notify`), default missing `serverId` to `bindingId`, default missing `host`, `purpose`, `allowedRoles`, and `isolationMode`, validate via `Test-SquadConnectionBindingSchema`, and persist via `Write-SquadConnectionsFile -Force`.
  * Updated `Test-DoctorConnections` to scan `Get-DoctorConnectorStateDirectories`, normalize and filter tasks by effective `squadRoot`/`member` scope (`Resolve-DoctorTaskScopeInfo`, `RV-008`), and inspect both `$stObj['state']` / `$stObj['quarantineReason']` and `$stObj['status']` / `$stObj['consumed']`.

### `RV-005` — Hot-File Comment-Ratio Ceiling & PowerShell `7.4` `#Requires` Alignment (`architect` `C-06`)

* **[squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1)** & **[squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1)**:
  * Reduced comment-to-total-line density below the `0.25` ceiling (`HotFileBudget.Tests.ps1` GATE-19) while preserving `#Requires -Version 7.4` on line 5 of both scripts.
* **[tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1)**:
  * Added a dedicated test block verifying that `Get-SquadDispatchBrief.ps1`, `Resolve-SquadModelRoute.ps1`, `New-SquadDispatchPlan.ps1`, `Set-SquadModelRouting.ps1`, `Resolve-SquadConnectionBinding.ps1`, `Invoke-SquadProviderAdapter.ps1`, `SquadConnectionBinding.psm1`, and `SquadProviderAdapter.psm1` all declare `#Requires -Version 7.4` in both `squad-src` and the built plugin output.

### `RV-006` — Per-Squad / Per-Member CLI Cache Key Isolation (`cost-manager` `C-04`)

* **[squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1)**:
  * Updated `Get-SquadConnectionCliCachePaths` to compute a 12-hex SHA-256 `$cacheKeyHex` over `"$AuthRefDigest|$WorkspaceRootDigest|$SquadRootRel|$MemberName|$TargetFingerprint"` and append it to `$bindingCacheDir = Join-Path $cacheRoot "$Provider-$safeBinding-$cacheKeyHex"`, guaranteeing distinct `AZURE_CONFIG_DIR` and `GH_CONFIG_DIR` directories across workspaces, squads, federation members, and targets even when `bindingId` and `authRef` are identical.
* **[tests/tier0/ConnectionIsolation.Tests.ps1](../../../../../tests/tier0/ConnectionIsolation.Tests.ps1)**:
  * Added `AC-GAP-02 & RV-006` assertions verifying distinct `AZURE_CONFIG_DIR` and `GH_CONFIG_DIR` paths across squad members/targets while `AZURE_EXTENSION_DIR` remains shared.

### `RV-007` — End-to-End HVE Squad Studio Connection Validation, Inspection, UI Rendering, and Tests (`architect` `C-07`)

* **[squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1)**:
  * Added `-WriteConnectionsJson`, `-DestinationPath`, `-ValidateFilePath`, `-ExpectedScope`, and `-Force` to validate and persist `connections.json` payloads across `workspace` (`.copilot-tracking/squad/workspace-connections.json`), `squad` (`.copilot-tracking/squad/connections.json`), and `member` (`.copilot-tracking/squad/members/<member>/connections.json`) scopes using `Test-SquadConnectionBindingSchema` and `Write-SquadConnectionsFile`.
* **[squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs)** & **[server.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/server.mjs)**:
  * Wired `validateAndWriteStudioConnections` (which invokes `Resolve-SquadConnectionBinding.ps1 -WriteConnectionsJson`) into `ensurePredefinedSquadInitialized` when `options.connections` is supplied and exposed `connections` in `/api/state` and `POST /api/connections` in `server.mjs`.
* **[squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs)** & **[ui/app.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/ui/app.mjs)**:
  * Updated `state-reader.mjs` (`readConnectionsForScope`, `readAllConnectionsState`, `computeTargetFingerprint`) to read and aggregate `member`, `squad`, and `workspace` scopes directly in Node.js, redact secret patterns, and compute canonical `sha256:<64hex>` `targetFingerprint` digests.
  * Updated `ui/app.mjs` (`renderConnectionsPill`) to render sanitized `.connection-pill` elements with `scope` (`member:<name>`) and `#<8hex>` fingerprint without displaying raw `authRef` values or credentials.
* **[tests/tier0/squad-studio/studio.test.mjs](../../../../../tests/tier0/squad-studio/studio.test.mjs)**:
  * Added unit and integration coverage verifying multi-scope (`workspace`, `squad`, `member`) reading, canonical `sha256:<64hex>` `targetFingerprint` format, `validateAndWriteStudioConnections` delegation to PowerShell, and secret-payload rejection.

---

## 3. Mandatory Council Conditions Verification (`15 / 15` Honored)

| Council Condition | Status | Verification Evidence |
| --- | --- | --- |
| `architect` `C-01` | **Honored** | Trusted `-OverrideSource` enum (`coordinator-cli`, `trusted-config`, `untrusted-prompt`) and ancestor `allowChildOverride = false` ceiling enforced in `SquadConnectionBinding.psm1` and tested in `ConnectionIsolation.Tests.ps1`. |
| `architect` `C-02` | **Honored** | Deterministic host-session identity (`Get-SquadTrustedSessionId`) derived from `$PID` + process start time when `-SessionId` is omitted; tested in `ConnectionIsolation.Tests.ps1`. |
| `architect` `C-03` | **Honored** | Atomic `roleMode=both` dual-leg connection preflight and `backlog-executor` validation run before `-ApplyModelRouting` mutates `team.md` in `New-SquadDispatchPlan.ps1`; tested in `ConnectionIsolation.Tests.ps1`. |
| `architect` `C-04` | **Honored** | Roster `connector:<id>` separated from `connectionBindingId`; `manifest.json` `1.1` `connectionCapabilities` validated; `.state.json` pins `connectionSnapshotHash` + `dispatchIdentityDigest` and keeps root + partition copies synchronized (`RV-003`). |
| `architect` `C-05` | **Honored** | `generic-mcp` included in closed `provider` enum and `mcp.template.json` / `mcp-server.template.json` scoped by `{{SQUAD_CONNECTION_BINDING_ID}}`. |
| `architect` `C-06` | **Honored** | Hot-file byte and comment-ratio budgets pass (`HotFileBudget.Tests.ps1`) and both `Get-SquadDispatchBrief.ps1` and `Resolve-SquadModelRoute.ps1` declare `#Requires -Version 7.4` (`RV-005`, enforced in `Packaging.Tests.ps1`). |
| `architect` `C-07` | **Honored** | `Write-SquadConnectionsFile` is the single canonical writer; Studio delegates validation/writing (`validateAndWriteStudioConnections`) to PowerShell (`Resolve-SquadConnectionBinding.ps1 -WriteConnectionsJson`), aggregates multi-scope state with canonical `sha256:<64hex>` fingerprints in `state-reader.mjs`, renders safe `.connection-pill` elements in `ui/app.mjs`, and is tested in `studio.test.mjs` (`RV-007`). |
| `architect` `C-08` | **Honored** | Portable bundle export/import uses `target-specific-pending-298` and fails closed with `pending-connection-binding-298` across planner, connector dispatch, Watch, and hooks (`RV-001`). |
| `cost-manager` `C-01` | **Honored** | Connection resolution and adapter checks execute deterministically in PowerShell/Bash with zero LLM calls before Cost Preflight and `-ApplyModelRouting`. |
| `cost-manager` `C-02` | **Honored** | Hot-file byte ceilings (`HotFileBudget.Tests.ps1`) and `ScribeColdCoreBytes` (`Packaging.Tests.ps1`) preserved. |
| `cost-manager` `C-03` | **Honored** | `* Connection:` history bullet stays `<= 160` chars and `state.json.currentRun.activeConnections` entries stay `<= 512 B`. |
| `cost-manager` `C-04` | **Honored** | `Get-SquadConnectionCliCachePaths` includes `$cacheKeyHex` (`$AuthRefDigest|$WorkspaceRootDigest|$SquadRootRel|$MemberName|$TargetFingerprint`) in `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR` paths while sharing `AZURE_EXTENSION_DIR`, and Doctor supports `-Repair stale-connection-leases -Confirmed` (`RV-006`). |
| `cost-manager` `C-05` | **Honored** | Connector `replace` + `ask` fails closed before clarify on `pending-connection-binding-298`, pending tasks are deduplicated and isolated per `(squadRoot, memberName)` (`RV-003`), and `Get-SquadInFlightConnectorTasksForBindingChange` / `Test-DoctorConnections` scan actual `<dropPath>/.squad-connector` directories with normalized scope filtering (`RV-004`, `RV-008`). |
| `cost-manager` `C-06` | **Honored** | Economy Scribe (`Write-SquadHandoff.ps1 -Quiet`) validates and formats `-ConnectionSnapshot` in-process (`exit 0`) unless secret-like content requires Scribe redaction (`exit 2`); `apm.yml` remains untouched. |
| `cost-manager` `C-07` | **Honored** | All Tier-0 and Tier-1 connection tests execute deterministically offline with zero network or live provider calls. |

---

## 4. Validation Executed & Results

* **`tests/tier0/ConnectionIsolation.Tests.ps1`**:
  * Command: `Invoke-Pester -Path 'tests/tier0/ConnectionIsolation.Tests.ps1' -Output Detailed`
  * Result: **Passed (`16 / 16` passed, `0` failed)** — includes new regression tests for `RV-003` (multi-member shared `dropPath` pending deduplication & isolation), `RV-004` (`Write-SquadConnectionsFile` blocking in-flight tasks in registered connector `<dropPath>/.squad-connector`), and `RV-006` (per-member CLI cache path isolation).
* **`tests/tier1/ConnectionLifecycle.Tests.ps1`**:
  * Command: `Invoke-Pester -Path 'tests/tier1/ConnectionLifecycle.Tests.ps1' -Output Detailed`
  * Result: **Passed (`5 / 5` passed, `0` failed)** — includes on-disk `Write-SquadConnectionsFile` tests for `Test-SquadWatchConnectionTarget` and `dispatch-guards.ps1` / `dispatch-guards.sh` (`RV-001`), workspace `.copilot-tracking/squad/workspace-connections.json` connector registration and legacy `.copilot-tracking/connections.json` relocation (`RV-002`), Doctor `0.9 -> 1.0` `write-backlog -> write` normalization with `$docRepair.status | Should -Be 'pass'` (`RV-004`), and federation member in-flight connector task isolation in Doctor (`RV-008`).
* **`tests/tier0/squad-studio/studio.test.mjs`**:
  * Command: `node --test tests/tier0/squad-studio/studio.test.mjs`
  * Result: **Passed (`8 / 8` passed, `0` failed)** — includes multi-scope (`workspace`, `squad`, `member`) connection reading, canonical `sha256:<64hex>` `targetFingerprint` verification, `validateAndWriteStudioConnections` delegation to PowerShell, and secret rejection (`RV-007`).
* **`tests/tier0/Packaging.Tests.ps1` & `tests/tier0/HotFileBudget.Tests.ps1`**:
  * Command: `Invoke-Pester -Container @(New-PesterContainer -Path 'tests/tier0/Packaging.Tests.ps1' -Data @{ SourceRoot = (Get-Location).ProviderPath }; New-PesterContainer -Path 'tests/tier0/HotFileBudget.Tests.ps1' -Data @{ SourceRoot = (Get-Location).ProviderPath })`
  * Result: **Passed (`243 / 243` passed, `0` failed, `4` skipped)** — `Packaging.Tests.ps1` (`205` passed, including `RV-001` hook parity and `RV-005` `#Requires -Version 7.4` checks) and `HotFileBudget.Tests.ps1` (`38` passed).
* **Hook, Watch, Connector, Portability, Doctor, Federation, and Dispatch Brief Suites**:
  * Command: `Invoke-Pester` across `Build-SquadPlugin.Tests.ps1`, `WatchMode.Tests.ps1`, `ConnectorContract.Tests.ps1`, `ConnectorDispatch.Tests.ps1`, `PortableSquadBundle.Tests.ps1`, `SquadStudioCanvas.Tests.ps1`, `PortableSquadLifecycle.Tests.ps1`
  * Result: **Passed (`493 / 493` passed, `0` failed, `1` skipped)**.
  * Command: `Invoke-Pester` with built `PackageRoot` (`Copy-SquadSource` from `scripts/Build-SquadPlugin.ps1`) across `ConnectorRoleModes.Tests.ps1`, `SquadDoctor.Tests.ps1`, `InitializeSquadFederation.Tests.ps1`, `PromoteSquadFederation.Tests.ps1`, `GetSquadDispatchBrief.Tests.ps1`, `RegisterSquadConnector.Tests.ps1`, and `ConnectorResumeHarness.Tests.ps1`
  * Result: **Passed (`130 / 130` passed, `0` failed)**.
* **Source Headers Check**:
  * Command: `./scripts/Test-SourceHeaders.ps1`
  * Result: **Passed (`Eligible=449 Headed=449 Excluded=190`, exit code `0`)**.
* **Offline Docs Build, Link/Anchor/Host Verification, and Docs Test Suite**:
  * Command: `node scripts/docs-inputs.mjs --clean && npx eleventy && npx pagefind --site _site && node scripts/check-docs.mjs && npm run docs:test` (with offline `.docs-releases.json` fixture)
  * Result: **Passed (`195 / 195` tests passed, `0` failed, exit code `0`)**.
