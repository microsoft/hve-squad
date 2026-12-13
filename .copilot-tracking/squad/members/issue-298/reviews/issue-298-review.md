<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Review Log: Isolate External Connections per Session, Workspace, and Squad (Issue #298)

Verdict: Fail

* **Coordinator Disposition**: `Reject / Needs-Remediation` (`Defects found`)
* **Review Execution Status**: `Complete`
* **Review Depth**: `standard` (provenance: default RPI + functional/security/standards/readiness code review across full Issue #298 scope)
* **Decision Participation**: `agent-owned` (provenance: `mode=autopilot`, walkthrough `skipped-auto`)
* **Reviewer Role**: Squad Reviewer (`tester` / `Reviewer`)
* **Squad Root**: `.copilot-tracking/squad/members/issue-298`
* **Review Record Path**: `.copilot-tracking/squad/members/issue-298/reviews/issue-298-review.md`

---

## 1. Executive Summary & Scoped Assessment

The Issue #298 implementation introduces a substantial, well-structured foundation for external connection isolation (`SquadConnectionBinding.psm1`, `Resolve-SquadConnectionBinding.ps1`, `SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1`, `connection-binding-contract.md`, dispatch/model-routing ordering fixes, portability sanitization, and 17 passing Pester tests across `ConnectionIsolation.Tests.ps1` and `ConnectionLifecycle.Tests.ps1`). Hot-file byte budgets (`HotFileBudget.Tests.ps1`, 38/38 passing) and plugin package sync (`Packaging.Tests.ps1`, 197/197 passing) are respected.

However, independent functional and security verification against the closed `1.0` `connections.json` contract, cross-script integration boundaries, and the 15 mandatory Council conditions uncovered **7 material defects (`1 Critical`, `3 High`, `3 Medium`)** that break real-world execution outside synthetic test fixtures and leave two Council conditions (`architect` `C-06` and `cost-manager` `C-04` / `C-05`) and several issue acceptance criteria (`AC-2`, `AC-3`, `AC-6`, `AC-7`, `AC-8`, `AC-9`, `AC-10`) only partially satisfied:

1. **`RV-001` (Critical — `functional` / `security`)**: `scripts/plugin-hooks/dispatch-guards.ps1:171` and `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1:894, 932, 955` query non-schema properties (`id` instead of `bindingId`, and `target.owner` instead of `target.account`) that are **forbidden** by the closed `1.0` `connections.json` schema (`SquadConnectionBinding.psm1:46-49, 73, 421, 535`). Any subagent dispatch carrying `binding=<id>` is unconditionally denied by `dispatch-guards.ps1`, any disk-backed Watch target check against a schema-valid `connections.json` unconditionally fails closed with `connection-target-verification-failed`, and `scripts/plugin-hooks/dispatch-guards.sh` omits the Connection-Isolation Gate entirely.
2. **`RV-002` (High — `functional` / `security`)**: Workspace-scope `connections.json` path split-brain between `.copilot-tracking/squad/workspace-connections.json` (`SquadConnectionBinding.psm1:1383, 2324`, `connection-binding-contract.md:21`, `SquadWatch.Delivery.ps1:886`, `dispatch-guards.ps1:144`) and `.copilot-tracking/connections.json` (`Resolve-SquadConnectorDispatch.ps1:612`, `Invoke-SquadDoctor.ps1:259, 344, 412, 433, 562`, `docs/getting-started.html:632-633`, `docs/fr/getting-started.html:647`). Workspace-scoped bindings written via `Write-SquadConnectionsFile -ExpectedScope 'workspace'` are invisible to connector resolution and Doctor, while files placed at `.copilot-tracking/connections.json` are invisible to the binding resolver, dispatch planner, Watch, and hook guard.
3. **`RV-003` (High — `functional` / `security`)**: `Invoke-SquadConnectorDispatch.ps1:395-399` writes duplicate `<taskId>.state.json` files to both `<dropPath>/.squad-connector/<taskId>.state.json` and `<dropPath>/.squad-connector/partitions/<partitionHash>/<taskId>.state.json`. Because `Get-SquadPendingConnectors` (`SquadCoordinator.psm1:739-769`) recurses `<dropPath>/.squad-connector` and deduplicates by file path rather than `taskId`, every pending connection-bound connector task is returned **twice** in `Get-SquadDispatchBrief.ps1`, leaks across federation members sharing a `dropPath` (no filter on `$state.squadRoot`), and leaves the partition state copy permanently stuck in `status = 'awaiting'` when `-ResumeTaskId` quarantines or completes a task (`Invoke-SquadConnectorDispatch.ps1:221-233, 473-474`).
4. **`RV-004` (High — `functional`)**: Doctor migration and connector-drift checks (`Invoke-SquadDoctor.ps1:318-367, 444-473`) and `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1:2338-2385`) do not match runtime connector state locations or schema rules:
   * `Invoke-DoctorTemplateMigration` (`Invoke-SquadDoctor.ps1:318-367`) bumps `schemaVersion` from `'0.9'` to `'1.0'` without normalizing legacy `0.9` operations (`'write-backlog'` -> `'write'`) or validating with `Test-SquadConnectionBindingSchema`, causing the migrated file to immediately fail `Test-DoctorConnections` (`invalid-allowed-operation`).
   * `Test-DoctorConnections` (`Invoke-SquadDoctor.ps1:444-455`) and `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1:2342`) only inspect `$SquadRoot/.squad-connector` instead of registered connector `<dropPath>/.squad-connector` directories, and `Test-DoctorConnections` checks `$stObj['state'] -ceq 'quarantined-connection-drift'` and `$stObj['consumed']` whereas `Invoke-SquadConnectorDispatch.ps1:221, 390` writes `$stateRecord['status'] = 'quarantined'` / `'awaiting'` / `'completed'` and `$stateRecord['quarantineReason']`.
5. **`RV-005` (Medium — `functional` / `standards`)**: Mandatory Council Condition `architect` `C-06` is unmet despite `issue-298-changes.md:185` claiming it passed: `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1:5` (and `Resolve-SquadModelRoute.ps1:5`) still declares `#Requires -Version 7.0` while importing `SquadConnectionBinding.psm1` (`#Requires -Version 7.4`).
6. **`RV-006` (Medium — `functional` / `security`)**: Mandatory Council Condition `cost-manager` `C-04` is only partially implemented in `Get-SquadConnectionCliCachePaths` (`SquadProviderAdapter.psm1:101-145`): the deterministic `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR` path is keyed on `"$Provider-$safeBinding-$shortAuth"` without `squadRootHash` (`workspaceRootDigest` + `squadRootRel`), so two squads or federation members sharing a `bindingId` and `authRef` against different targets share the same mutable CLI cache directory.
7. **`RV-007` (Medium — `functional`)**: HVE Squad Studio connection support (`squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs:84-132`, `state-reader.mjs:143-204, 531-543`) is unreferenced/incomplete and partially diverges from `architect` `C-07`: `validateAndWriteStudioConnections` is dead code (never imported or wired into `server.mjs`, `extension.mjs`, `ui/app.mjs`, or tests), `state-reader.mjs:151-163` implements a custom 16-hex `computeTargetFingerprint` in JavaScript instead of the canonical `sha256:<64hex>` format, reads only `.copilot-tracking/squad/connections.json`, is never rendered in `ui/app.mjs`, and has zero tests in `tests/tier0/squad-studio/studio.test.mjs`.

---

## 2. Scope Reviewed & Compared Artifacts

| Artifact | Path | Role in Review |
| --- | --- | --- |
| Research Record | `.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md` | Ground-truth requirements (`AC-1`–`AC-11`, `C1`–`C10`, `GAP-01`–`GAP-08`) |
| Implementation Plan | `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` | Planned workstreams `P01`–`P06` and task verification criteria |
| Architect Council Finding | `.copilot-tracking/squad/members/issue-298/reviews/council/architect-finding.md` | Mandatory Council conditions `architect` `C-01`–`C-08` |
| Cost-Manager Council Finding | `.copilot-tracking/squad/members/issue-298/reviews/council/cost-manager-finding.md` | Mandatory Council conditions `cost-manager` `C-01`–`C-07` |
| Decisions Log | `.copilot-tracking/squad/members/issue-298/decisions.md` | Council synthesis (`Go-With-Conditions`) and risk approval |
| Implementer Change Record | `.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md` | Worker claims, file inventory (`82` modified + `6` untracked production/test files), and self-reported test results |
| Responsible-Use Policy | `C:\Users\peternehme\.copilot\installed-plugins\hve-squad-preview\hve-squad\skills\squad\references\responsible-use.md` | Governance, safety, and non-fabrication boundaries |

---

## 3. Severity-Ranked Findings

| ID | Severity | Vector | File & Line | Summary |
| --- | --- | --- | --- | --- |
| `RV-001` | **Critical** | `functional`, `security` | `scripts/plugin-hooks/dispatch-guards.ps1:171`; `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1:894, 932, 955`; `scripts/plugin-hooks/dispatch-guards.sh:1-130` | PreToolUse hook and Watch target verifier inspect `id` and `target.owner` instead of schema-required `bindingId` and `target.account`, breaking all bound dispatches and disk-backed Watch target checks; Bash `dispatch-guards.sh` lacks the Connection-Isolation Gate entirely. |
| `RV-002` | **High** | `functional`, `security` | `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1:1383, 2324`; `Resolve-SquadConnectorDispatch.ps1:612`; `Invoke-SquadDoctor.ps1:259, 344, 412, 433, 562`; `docs/getting-started.html:632-633` | Workspace `connections.json` path split-brain between `.copilot-tracking/squad/workspace-connections.json` and `.copilot-tracking/connections.json` breaks workspace-scoped connector resolution, Doctor checks/migrations, and user docs. |
| `RV-003` | **High** | `functional`, `security` | `squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1:185-233, 395-399, 473-474`; `SquadCoordinator.psm1:732-769` | Dual `.state.json` writes cause `Get-SquadPendingConnectors` to duplicate every pending bound connector task, leak pending tasks across federation members sharing a `dropPath`, and leave partition state copies permanently `awaiting` after resume/quarantine. |
| `RV-004` | **High** | `functional` | `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:318-367, 444-473`; `SquadConnectionBinding.psm1:2338-2385` | Doctor `0.9 -> 1.0` migration produces schema-invalid `1.0` files (`write-backlog` not normalized to `write`), and both Doctor drift checks and `Write-SquadConnectionsFile` in-flight guards inspect the wrong directory (`$SquadRoot/.squad-connector` instead of connector `<dropPath>/.squad-connector`) and wrong state property names (`state`/`consumed` instead of `status`/`quarantineReason`). |
| `RV-005` | **Medium** | `functional`, `standards` | `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1:5`; `Resolve-SquadModelRoute.ps1:5`; `issue-298-changes.md:185` | Council condition `architect` `C-06` is unmet (`Get-SquadDispatchBrief.ps1` still declares `#Requires -Version 7.0` while importing `SquadConnectionBinding.psm1` `#Requires -Version 7.4`), contradicting the change record's claim. |
| `RV-006` | **Medium** | `functional`, `security` | `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1:101-145` | Council condition `cost-manager` `C-04` is incomplete: `Get-SquadConnectionCliCachePaths` omits `squadRootHash` (`workspaceRootDigest` + `squadRootRel`) from `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR` directory keys. |
| `RV-007` | **Medium** | `functional` | `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs:84-132`; `state-reader.mjs:143-204, 531-543`; `tests/tier0/squad-studio/studio.test.mjs` | Studio `validateAndWriteStudioConnections` is dead/unwired code, `state-reader.mjs` uses a divergent 16-hex target fingerprint in JS and ignores workspace/member scopes, `ui/app.mjs` never renders connection bindings, and `studio.test.mjs` has no connection tests. |

---

### Detailed Findings

#### `RV-001` — Critical (`functional`, `security`): Hook & Watch Target Enforcement Query Non-Schema Fields (`id`, `target.owner`) and Omit Bash Hook Parity

* **Locations**:
  * `scripts/plugin-hooks/dispatch-guards.ps1:171` (and synced copies `.github/hooks/hve-squad/dispatch-guards.ps1:171`, `plugins/hve-squad/hooks/scripts/dispatch-guards.ps1:171`)
  * `scripts/plugin-hooks/dispatch-guards.sh:1-130` (and synced copies `.github/hooks/hve-squad/dispatch-guards.sh`, `plugins/hve-squad/hooks/scripts/dispatch-guards.sh`)
  * `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1:894, 932, 955`
  * `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1:46-49, 73, 419-424, 531-540`
  * `tests/tier1/ConnectionLifecycle.Tests.ps1:541-557`
* **Expected Behavior**:
  * `dispatch-guards.ps1` and `dispatch-guards.sh` must validate `binding=<id>` / `connectionBinding=<id>` against the canonical `1.0` `connections.json` schema field `bindingId`.
  * `Test-SquadWatchConnectionTarget` in `SquadWatch.Delivery.ps1` must match GitHub bindings by `bindingId` and compare `$Owner` against `target.account` (the required GitHub target field in `SquadConnectionBinding.psm1:73`).
* **Observed Behavior**:
  * `SquadConnectionBinding.psm1:46-49, 421` enforces a closed schema on `connections.json`: each binding entry must use `bindingId` (rejecting `id` as an unknown field) and GitHub targets (`SquadConnectionBinding.psm1:73, 535`) must use `target.account` and `target.repository` (rejecting `target.owner` as an unknown field).
  * In `scripts/plugin-hooks/dispatch-guards.ps1:171`, the preToolUse Connection-Isolation Gate filters `connections.json` bindings via:
    ```powershell
    $matchedBindings = @($allBindings | Where-Object { [string]$_['id'] -ceq $boundId })
    ```
    Because a schema-valid `connections.json` never has `$_['id']`, `$matchedBindings.Count` is always `0`, causing `dispatch-guards.ps1` to **unconditionally deny every subagent dispatch that includes `binding=<id>`** with `"Connection-Isolation Gate: dispatch connection binding '<id>' does not exist in active connections.json."`
  * In `SquadWatch.Delivery.ps1:894, 932, 955`, `Test-SquadWatchConnectionTarget` matches `$_.id` (line 894), reads `$binding['id']` (line 932), and reads `$target['owner']` / `$target.owner` (line 955). When `Test-SquadWatchConnectionTarget` reads a schema-valid `connections.json` from disk, `$boundOwner` is always empty (`''`), causing line 959 (`-not [string]::Equals($boundOwner, $Owner, [StringComparison]::OrdinalIgnoreCase)`) to **unconditionally fail closed with `connection-target-verification-failed`**.
  * `tests/tier1/ConnectionLifecycle.Tests.ps1:541-557` hid this bug by passing an in-memory hashtable `-ConnectionBinding @{ id = 'gh-watch'; target = @{ owner = 'contoso'; repository = 'app-alpha' } }` that would be rejected by `Test-SquadConnectionBindingSchema`.
  * `scripts/plugin-hooks/dispatch-guards.sh` was not updated with the Connection-Isolation Gate at all, breaking PowerShell/Bash hook parity (`AC-9`).
* **Smallest Resolving Change**:
  * Update `scripts/plugin-hooks/dispatch-guards.ps1:171` to check `([string]$_['bindingId'] -ceq $boundId -or [string]$_['id'] -ceq $boundId)`, add the equivalent `connections.json` check to `scripts/plugin-hooks/dispatch-guards.sh`, update `SquadWatch.Delivery.ps1:894, 932, 955` to read `bindingId` (fallback `id`) and `target.account` (fallback `target.owner`), re-run `scripts/Build-SquadPlugin.ps1`, and add a test in `ConnectionLifecycle.Tests.ps1` that exercises both `Test-SquadWatchConnectionTarget` and `dispatch-guards.ps1`/`.sh` against a disk-backed `connections.json` written by `Write-SquadConnectionsFile`.
* **Route**: `rpi-implement` (`P05-T02`, `P05-T03`, `P06-T02`).

---

#### `RV-002` — High (`functional`, `security`): Workspace `connections.json` Path Split-Brain Across Resolver, Connector Dispatch, Doctor, and Docs

* **Locations**:
  * `squad-src/.github/skills/squad/references/connection-binding-contract.md:21`
  * `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1:1383, 2324`
  * `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1:886`
  * `scripts/plugin-hooks/dispatch-guards.ps1:144`
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:612`
  * `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:259, 344, 412, 433, 562`
  * `docs/getting-started.html:632-633`, `docs/fr/getting-started.html:647`
* **Expected Behavior**:
  * Every runtime resolver, connector dispatcher, Doctor check/migration, hook script, and documentation page must agree on the canonical workspace-scope `connections.json` path.
* **Observed Behavior**:
  * `SquadConnectionBinding.psm1:1383, 2324`, `connection-binding-contract.md:21`, `SquadWatch.Delivery.ps1:886`, and `dispatch-guards.ps1:144` use `.copilot-tracking/squad/workspace-connections.json` (and `Write-SquadConnectionsFile -ExpectedScope 'workspace'` rejects `.copilot-tracking/connections.json` with `scope-path-mismatch`).
  * However, `Resolve-SquadConnectorDispatch.ps1:612` (`Get-ActiveConnectionsIndexLocal`) and `Invoke-SquadDoctor.ps1:259, 344, 412, 433, 562` look for the workspace-scope file at `.copilot-tracking/connections.json` (`Split-Path -Parent $SquadRoot`), and `docs/getting-started.html:632-633` (plus `docs/fr/getting-started.html:647`) document `.copilot-tracking/connections.json`.
  * Even the test suites disagree: `tests/tier0/ConnectionIsolation.Tests.ps1:242` writes `.copilot-tracking/squad/workspace-connections.json`, whereas `tests/tier1/ConnectionLifecycle.Tests.ps1:284` manually writes `.copilot-tracking/connections.json` via `Set-Content` (bypassing `Write-SquadConnectionsFile`) so `Register-SquadConnector.ps1` can find it!
* **Smallest Resolving Change**:
  * Standardize on `.copilot-tracking/squad/workspace-connections.json` across `Resolve-SquadConnectorDispatch.ps1:612`, `Invoke-SquadDoctor.ps1:259, 344, 412, 433, 562`, `site/pages/en/getting-started.njk`, `site/pages/fr/getting-started.njk`, and `docs/` (while optionally allowing `Invoke-SquadDoctor.ps1` to detect and migrate a misplaced `.copilot-tracking/connections.json` into `.copilot-tracking/squad/workspace-connections.json`).
* **Route**: `rpi-implement` (`P01-T02`, `P03-T03`, `P05-T04`, `P06-T03`).

---

#### `RV-003` — High (`functional`, `security`): Connector State Partitioning Duplicates Pending Tasks, Leaks Across Federation Members Sharing a `dropPath`, and Leaves Stale Partition State on Resume/Quarantine

* **Locations**:
  * `squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1:185-233, 395-399, 473-474`
  * `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1:732-769` (`Get-SquadPendingConnectors`)
* **Expected Behavior**:
  * Partitioning `.squad-connector` state by `(squadRoot, memberName, connectorId, connectionSnapshotHash)` must isolate each federation member's pending connector tasks when sharing a `dropPath`, return each pending task once in `Get-SquadPendingConnectors`, and keep partition state synchronized on resume, completion, failure, or quarantine.
* **Observed Behavior**:
  * On initial publish (`Invoke-SquadConnectorDispatch.ps1:395-399`), when `$null -ne $connectionSnapshot`, the script writes the `.state.json` payload to **both** `$statePath` (`<dropPath>/.squad-connector/<taskId>.state.json`) and `$partitionStatePath` (`<dropPath>/.squad-connector/partitions/<partitionHash>/<taskId>.state.json`).
  * `Get-SquadPendingConnectors` (`SquadCoordinator.psm1:739-769`) runs `Get-ChildItem -LiteralPath $privateRoot -File -Filter '*.state.json' -Recurse` and deduplicates via `$seen.Add($path)` (file path) instead of `taskId`. Every connection-bound `awaiting` task is therefore returned **twice** in `Get-SquadDispatchBrief.ps1`'s `pendingConnectors` list.
  * Furthermore, `Get-SquadPendingConnectors` does not filter `$state.squadRoot` against the caller's `$SquadRoot`. When two federation members (`member-a` and `member-b`) share a connector `dropPath`, calling `Get-SquadPendingConnectors` for `member-a` returns `member-b`'s pending tasks as well, violating federation member isolation (`AC-3`, `AC-7`).
  * When `-ResumeTaskId` executes (`Invoke-SquadConnectorDispatch.ps1:185-233, 473-474`), it resolves `$statePath` before `$partitionStatePath` and writes state transitions (`status = 'quarantined'` on `connection-identity-drift`, or `status = 'completed' | 'failed' | 'timed-out'`) **only** to `$statePath`, leaving `$partitionStatePath` permanently stuck in `status = 'awaiting'`.
* **Smallest Resolving Change**:
  * Update `Invoke-SquadConnectorDispatch.ps1` so every state update (`quarantined`, `completed`, `failed`, `timed-out`, `attempts++`) writes to both `$statePath` and `$partitionStatePath` (or store connection-bound state only under `$partitionStatePath`), and update `Get-SquadPendingConnectors` in `SquadCoordinator.psm1:732-769` to deduplicate by `taskId` and filter out state records whose normalized `squadRoot` does not match the caller's `$SquadRoot`.
* **Route**: `rpi-implement` (`P03-T03`, `P06-T01`).

---

#### `RV-004` — High (`functional`): Doctor `0.9 -> 1.0` Migration Produces Schema-Invalid `1.0` Files and Both Doctor & `Write-SquadConnectionsFile` Scan the Wrong Connector State Directory/Fields

* **Locations**:
  * `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:318-367, 444-473`
  * `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1:2338-2385` (`Get-SquadInFlightConnectorTasksForBindingChange`)
  * `tests/tier1/ConnectionLifecycle.Tests.ps1:451-499`
* **Expected Behavior**:
  * `Invoke-SquadDoctor.ps1 -Repair template-migration -Confirmed` must migrate legacy `0.9` `connections.json` files into schema-valid `1.0` files that pass `Test-SquadConnectionBindingSchema` and `Test-DoctorConnections`.
  * Both `Test-DoctorConnections` and `Get-SquadInFlightConnectorTasksForBindingChange` (`cost-manager` `C-05`) must inspect actual connector state directories (`<manifest.dropPath>/.squad-connector`, plus `$SquadRoot/.squad-connector` if present) and read the actual `.state.json` schema written by `Invoke-SquadConnectorDispatch.ps1` (`status`, `quarantineReason`).
* **Observed Behavior**:
  * In `Invoke-SquadDoctor.ps1:318-367`, `Invoke-DoctorTemplateMigration` sets `$connDoc['schemaVersion'] = '1.0'`, sets `scope`, and adds `defaultBindings`, but does **not** normalize legacy `0.9` operation names (such as `'write-backlog'` -> `'write'`, used in `ConnectionLifecycle.Tests.ps1:484`) or synthesize missing `serverId` fields, and writes `$connDoc` without calling `Test-SquadConnectionBindingSchema`. Consequently, right after migration, `Test-DoctorConnections` fails on the migrated file with `Invalid connections.json (invalid-allowed-operation): bindings[0].allowedOperations contains unsupported operation 'write-backlog'`. (`ConnectionLifecycle.Tests.ps1:491-498` missed this because it never asserted `$docRepair.status -eq 'pass'`.)
  * In `Invoke-SquadDoctor.ps1:444-455`, `Test-DoctorConnections` only checks `$stateDir = Join-Path $Root '.squad-connector'` (ignoring connector `<dropPath>/.squad-connector` directories from `team.md`), checks `if ([string]$stObj['state'] -ceq 'quarantined-connection-drift')` (whereas `Invoke-SquadConnectorDispatch.ps1:221` writes `status = 'quarantined'` and `quarantineReason = 'connection-identity-drift'`), and checks `if ([bool]$stObj['consumed'])` (whereas `Invoke-SquadConnectorDispatch.ps1:390` writes `status = 'awaiting'` / `'completed'`).
  * Similarly, `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1:2338-2385`) only checks `Join-Path $SquadRootFull '.squad-connector'`, missing real awaiting connector tasks under `<manifest.dropPath>/.squad-connector` (`cost-manager` `C-05`).
* **Smallest Resolving Change**:
  * In `Invoke-DoctorTemplateMigration` (`Invoke-SquadDoctor.ps1:318-367`), normalize legacy `allowedOperations` entries (`'write-backlog'` -> `'write'`, `'read-backlog'` -> `'read'`), default missing `serverId` to `bindingId`, and validate via `Test-SquadConnectionBindingSchema` before writing.
  * In both `Test-DoctorConnections` (`Invoke-SquadDoctor.ps1:444-473`) and `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1:2338-2385`), resolve connector `<dropPath>/.squad-connector` directories from `team.md` (in addition to `$SquadRoot/.squad-connector`) and check `$stObj['status']` (`'awaiting'`, `'quarantined'`) alongside legacy `$stObj['state']` / `$stObj['consumed']`.
* **Route**: `rpi-implement` (`P01-T01`, `P05-T04`, `P06-T02`).

---

#### `RV-005` — Medium (`functional`, `standards`): Mandatory Council Condition `architect` `C-06` (`#Requires -Version 7.4` Alignment) Unmet and Misreported in Change Record

* **Locations**:
  * `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1:5`
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1:5`
  * `.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md:185`
* **Expected Behavior**:
  * Per `architect` `C-06` (`architect-finding.md:142-145`, `decisions.md:122`, `issue-298-implementation-plan.md:50, 154`), `Get-SquadDispatchBrief.ps1` must be updated from `#Requires -Version 7.0` to `#Requires -Version 7.4` so scripts that import `SquadConnectionBinding.psm1` (`#Requires -Version 7.4`) do not fail at module import time on PowerShell 7.0–7.3 hosts.
* **Observed Behavior**:
  * `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1:5` and `Resolve-SquadModelRoute.ps1:5` still declare `#Requires -Version 7.0` while importing `SquadConnectionBinding.psm1` (`Get-SquadDispatchBrief.ps1:35`, `Resolve-SquadModelRoute.ps1:94`), even though `issue-298-changes.md:185` claims `architect` `C-06` is `Passed`.
* **Smallest Resolving Change**:
  * Update line 5 of `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1` (and `Resolve-SquadModelRoute.ps1:5`) to `#Requires -Version 7.4` and re-run `scripts/Build-SquadPlugin.ps1`.
* **Route**: `rpi-implement` (`P03-T02`).

---

#### `RV-006` — Medium (`functional`, `security`): Council Condition `cost-manager` `C-04` Missing `squadRootHash` in CLI Cache Directory Key

* **Locations**:
  * `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1:101-145` (`Get-SquadConnectionCliCachePaths`)
* **Expected Behavior**:
  * Per `cost-manager` `C-04` (`cost-manager-finding.md`, `decisions.md:130`, `issue-298-implementation-plan.md:51, 98`), `AZURE_CONFIG_DIR` and `GH_CONFIG_DIR` must use deterministic per-`(squadRootHash, bindingId)` paths under `[IO.Path]::GetTempPath()/hve-squad-conn-leases/cli-cache/` so different squads/members never share mutable CLI config state.
* **Observed Behavior**:
  * `Get-SquadConnectionCliCachePaths` (`SquadProviderAdapter.psm1:122-129`) constructs `$cacheKey = "$Provider-$safeBinding-$shortAuth"` using only `provider`, `bindingId`, and `authRefDigest`, ignoring `$Snapshot.workspaceRootDigest` and `$Snapshot.squadRootRel`. Two squads or federation members that use the same `bindingId` (e.g., `azure-default` or `gh-default`) and `authRef` (e.g., `env:AZURE_TOKEN`) against different subscriptions/repositories share the exact same `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR`.
* **Smallest Resolving Change**:
  * Include a short SHA-256 digest of `"$($Snapshot.workspaceRootDigest)|$($Snapshot.squadRootRel)|$($Snapshot.targetFingerprint)"` in `$cacheKey` inside `Get-SquadConnectionCliCachePaths` (`SquadProviderAdapter.psm1:122-129`).
* **Route**: `rpi-implement` (`P02-T01`).

---

#### `RV-007` — Medium (`functional`): HVE Squad Studio Connection Integration Is Incomplete / Unwired and Partially Diverges from `architect` `C-07`

* **Locations**:
  * `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs:84-132`
  * `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs:143-204, 531-543`
  * `squad-src/.github/skills/squad/extensions/hve-squad-studio/ui/app.mjs`
  * `tests/tier0/squad-studio/studio.test.mjs`
* **Expected Behavior**:
  * Per `P04-T02`, `architect` `C-07`, and `AC-7`, Studio should surface sanitized connection-binding summaries in its live snapshot/UI, delegate any `connections.json` validation/writing to PowerShell (`Resolve-SquadConnectionBinding.ps1`) rather than maintaining divergent JS validators/fingerprinters, and include unit test coverage in `studio.test.mjs`.
* **Observed Behavior**:
  * `validateAndWriteStudioConnections` in `squad-initializer.mjs:84-132` is never imported or called anywhere in the repository (`server.mjs`, `extension.mjs`, `ui/app.mjs`, or tests).
  * `state-reader.mjs:151-163` implements a custom 16-hex `computeTargetFingerprint(provider, target)` in JavaScript instead of the canonical `sha256:<64hex>` format, reads only `.copilot-tracking/squad/connections.json` (ignoring `.copilot-tracking/squad/workspace-connections.json`), is not rendered anywhere in `ui/app.mjs`, and has zero test assertions in `tests/tier0/squad-studio/studio.test.mjs`.
* **Smallest Resolving Change**:
  * Wire `validateAndWriteStudioConnections` into `ensurePredefinedSquadInitialized` (when `options.connections` is passed) or `server.mjs`, align `state-reader.mjs` fingerprint/scope handling with `.copilot-tracking/squad/workspace-connections.json` and `.copilot-tracking/squad/connections.json`, render sanitized connection badges in `ui/app.mjs`, and add test coverage in `tests/tier0/squad-studio/studio.test.mjs`.
* **Route**: `rpi-implement` (`P04-T02`, `P06-T02`).

---

## 4. Issue #298 Acceptance Criteria Disposition (`AC-1`–`AC-11`)

| AC | Requirement Summary | Status | Evidence & Disposition Notes |
| --- | --- | --- | --- |
| `AC-1` | Explicit, versioned, secret-free connection binding model (`connections.json` schema `1.0`) | **Pass** | `SquadConnectionBinding.psm1:28-145, 360-740` and `connection-binding-contract.md` enforce closed top-level/binding/provider schemas, reject raw tokens/headers/URL userinfo/PEM keys via `Test-SquadConnectionSecretContent`, and require `authRef` scheme prefixes. |
| `AC-2` | Deterministic precedence (`request -> session -> connector -> member -> squad -> workspace -> legacy-default`) and fail-closed reasons | **Partial (Blocked by `RV-002`)** | Precedence, trusted `-OverrideSource`, parent-scope `allowChildOverride = false` ceiling, and fail-closed reason codes work in `SquadConnectionBinding.psm1:1560-2050`, but workspace-scope file path split-brain (`RV-002`) breaks workspace-level inheritance across connector resolution and Doctor. |
| `AC-3` | Session, workspace, squad, federation member, and connector isolation | **Partial (Blocked by `RV-002`, `RV-003`, `RV-006`)** | `sessionId`, `workspaceRootDigest`, `squadRootRel`, and `memberName` are bound into `dispatchIdentityDigest`, but `Get-SquadPendingConnectors` leaks pending connector tasks across federation members sharing a `dropPath` (`RV-003`) and CLI cache dirs omit `squadRootHash` (`RV-006`). |
| `AC-4` | Provider-neutral adapter contract (ADO, GitHub, Jira, Azure, webhook, custom-connector, generic-mcp) | **Pass** | `SquadProviderAdapter.psm1:27-98, 650-1120` and `Invoke-SquadProviderAdapter.ps1` cover all 7 production provider classes plus `reference-mock` with target-field verification and `allowedOperations` checks. |
| `AC-5` | Immutable per-dispatch connection snapshot & pre-side-effect ordering (`New-SquadDispatchPlan.ps1`, `Set-SquadModelRouting.ps1`) | **Pass** | `New-SquadDispatchPlan.ps1:309-435, 796-845` evaluates connection bindings for all units (including `roleMode=both` dual legs and `backlog-executor`) before `-ApplyModelRouting` mutates `team.md`; `Set-SquadModelRouting.ps1:264-295` enforces `-VerifyConnectionReady`. |
| `AC-6` | Honest host capability handling (`strict` vs. `best-effort` / `legacy-single-target`) & concurrency lease isolation | **Partial (Blocked by `RV-006`)** | `Test-SquadProviderHostIsolation` (`SquadProviderAdapter.psm1:520-645`) fails closed when `isolationMode = 'strict'` and `isolationCheckStatus` is `not-checked`/`unsupported`/`shared-host-global`, and file leases prevent silent overwrite, but CLI cache dir keying omits `squadRootHash` (`RV-006`). |
| `AC-7` | End-to-end integration across Init, Federation, Promotion, Connector runtime, Portability, and Studio | **Partial (Blocked by `RV-002`, `RV-003`, `RV-004`, `RV-007`)** | Init, Federation Init, Promotion (`SquadPromotion.psm1`), and Portability (`SquadPortability.psm1`, `Import-SquadBundle.ps1` `target-specific-pending-298` remap) work well, but Connector pending state (`RV-003`), workspace path (`RV-002`), in-flight binding-change guard (`RV-004`), and Studio (`RV-007`) have integration gaps. |
| `AC-8` | Model-free Watch, approval watcher, and notification target verification | **Fail (`RV-001`)** | `Test-SquadWatchConnectionTarget` in `SquadWatch.Delivery.ps1:894, 932, 955` reads `id` and `target.owner` instead of `bindingId` and `target.account`, failing closed on every schema-valid `connections.json` on disk. |
| `AC-9` | Hook enforcement (`dispatch-guards`, `impactful-action-gate`, `notification-audit`) with PowerShell/Bash parity | **Fail (`RV-001`)** | `dispatch-guards.ps1:171` checks `$_['id']` instead of `$_['bindingId']` (blocking all bound dispatches), and `dispatch-guards.sh` was not updated with the Connection-Isolation Gate at all. (`impactful-action-gate.ps1`/`.sh` and `notification-audit.ps1`/`.sh` were updated.) |
| `AC-10` | Doctor diagnostics, secret-free redaction, stale-lease cleanup, and `0.9 -> 1.0` migration | **Fail (`RV-002`, `RV-004`)** | Doctor checks `.copilot-tracking/connections.json` instead of `.copilot-tracking/squad/workspace-connections.json` (`RV-002`), produces schema-invalid `1.0` files when migrating legacy `write-backlog` operations (`RV-004`), and inspects the wrong directory/fields for connector drift (`RV-004`). |
| `AC-11` | Automated Tier-0/Tier-1 tests, hot-file budget compliance, plugin sync, and EN/FR docs | **Partial (`RV-001`, `RV-002`, `RV-007`)** | 17 new Pester tests, 38 hot-file budget tests, and 197 packaging tests pass, and EN/FR docs were updated, but test fixtures masked `RV-001`/`RV-002`/`RV-004` and `docs/getting-started.html` documents the wrong workspace `connections.json` path. |

---

## 5. Mandatory Council Conditions Disposition (All 15 Conditions)

### 5.1 Architect Council Conditions (`architect` `C-01`–`C-08`)

| Condition | Requirement | Disposition | Evidence |
| --- | --- | --- | --- |
| `architect` `C-01` | Trusted `-OverrideSource` enum (`coordinator-cli`, `trusted-config`, `untrusted-prompt`) + parent-scope `allowChildOverride = false` ceiling | **Honored** | `SquadConnectionBinding.psm1:1568-1575, 1656-1755` rejects `untrusted-prompt` overrides (`untrusted-request-override`) and blocks child overrides when an ancestor sets `allowChildOverride = false` (`child-override-disallowed`). Tested in `ConnectionIsolation.Tests.ps1:264-322`. |
| `architect` `C-02` | Trusted host-session identity derivation (`$PID` + process start time) when `-SessionId` omitted; reject prompt-text session IDs | **Honored** | `Get-SquadTrustedSessionId` (`SquadConnectionBinding.psm1:1418-1452`) derives `host-session-<16hex>` from `$PID` + process start time and rejects prompt-text session claims. |
| `architect` `C-03` | Atomic `roleMode=both` dual-leg evaluation + `backlog-executor` preflight before `-ApplyModelRouting` mutates `team.md` | **Honored** | `New-SquadDispatchPlan.ps1:309-435, 796-845` and `Set-SquadModelRouting.ps1:264-295` block before `team.md` mutation on any leg failure. Tested in `ConnectionIsolation.Tests.ps1:555-615`. |
| `architect` `C-04` | Separate roster `connector:<id>` from external `connectionBindingId`; extend `manifest.json` (`1.1`) with `connectionCapabilities`; pin `connectionSnapshotHash` + `dispatchIdentityDigest` in `.state.json` | **Honored (with `RV-003` state-duplication defect)** | `SquadCoordinator.psm1:347-445`, `Register-SquadConnector.ps1:244-275`, and `Invoke-SquadConnectorDispatch.ps1:198-235, 377-402` implement `1.1` `connectionCapabilities` and snapshot pinning, though dual `.state.json` writing causes `RV-003`. |
| `architect` `C-05` | Include `generic-mcp` provider class and scope `mcp-server.template.json` / `mcp.template.json` placeholders by `{{SQUAD_CONNECTION_BINDING_ID}}` | **Honored** | `SquadConnectionBinding.psm1:33, 99-105`, `SquadProviderAdapter.psm1:32, 91-97`, `mcp-server.template.json`, and `mcp.template.json` include `generic-mcp` and `{{SQUAD_CONNECTION_BINDING_ID}}`. |
| `architect` `C-06` | Hot-file byte discipline (`coordinator-runtime.md` / `federation-runtime.md <= 8,192 B`) **and** update `Get-SquadDispatchBrief.ps1` to `#Requires -Version 7.4` | **Not Honored (`RV-005`)** | Byte budgets pass (`coordinator-runtime.md` = `7,692 B`, `federation-runtime.md` = `5,969 B`), **but** `Get-SquadDispatchBrief.ps1:5` still has `#Requires -Version 7.0`. |
| `architect` `C-07` | Single canonical writer `Write-SquadConnectionsFile`; Studio (`squad-initializer.mjs`) delegates validation/writing to PowerShell | **Partially Honored (`RV-007`)** | `Write-SquadConnectionsFile` (`SquadConnectionBinding.psm1:2295-2440`) is implemented and used across PowerShell scripts, and `validateAndWriteStudioConnections` exists in `squad-initializer.mjs:84`, but it is never wired into Studio runtime and `state-reader.mjs:151` duplicates fingerprinting in JS (`RV-007`). |
| `architect` `C-08` | Unify portable-bundle placeholder token (`target-specific-pending-298`) and reason code (`pending-connection-binding-298`) | **Honored** | `SquadConnectionBinding.psm1:38-41`, `SquadPortability.psm1:308`, `Import-SquadBundle.ps1:1032`, `Resolve-SquadConnectorDispatch.ps1:634`, and `New-SquadDispatchPlan.ps1:352` consistently use `target-specific-pending-298` and `pending-connection-binding-298`. |

### 5.2 Cost-Manager Council Conditions (`cost-manager` `C-01`–`C-07`)

| Condition | Requirement | Disposition | Evidence |
| --- | --- | --- | --- |
| `cost-manager` `C-01` | Zero-LLM-turn connection resolution and pre-side-effect dispatch ordering before `-ApplyModelRouting` | **Honored** | All connection resolution and adapter checks are deterministic PowerShell/shell with zero LLM calls, running before `-ApplyModelRouting` in `New-SquadDispatchPlan.ps1:309-435`. |
| `cost-manager` `C-02` | Hot-file byte budget preservation (`SKILL.md`, `squad-coordinator.agent.md`, `coordinator-runtime.md`, `federation-runtime.md`) | **Honored** | Verified via `HotFileBudget.Tests.ps1` (38/38 passed); `SKILL.md` (`33,401 B`) and `squad-coordinator.agent.md` (`30,715 B` source) were not bloated (`SKILL.md` had +2 lines, `squad-coordinator.agent.md` 0 diff), `coordinator-runtime.md` is `7,692 B` (`<= 8,192 B`), `federation-runtime.md` is `5,969 B` (`<= 8,192 B`). |
| `cost-manager` `C-03` | Single-line `* Connection:` history metadata (`<= 160` chars) and compact `state.json.currentRun.activeConnections` (`<= 512 B` per binding) | **Honored** | `Format-SquadConnectionHistoryLine` (`SquadConnectionBinding.psm1:2204-2245`) enforces `<= 160` chars (`121` chars observed in test), and `New-SquadActiveConnectionStateEntry` enforces `<= 512 B` (`220 B` observed in test). |
| `cost-manager` `C-04` | Deterministic per-`(squadRootHash, bindingId)` `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR` paths under temp lease root + Doctor `-Repair stale-connection-leases -Confirmed` | **Partially Honored (`RV-006`)** | `Get-SquadConnectionCliCachePaths` (`SquadProviderAdapter.psm1:101-145`) and Doctor `-Repair stale-connection-leases -Confirmed` (`Invoke-SquadDoctor.ps1:372-395`) are implemented, **but** `Get-SquadConnectionCliCachePaths` keys only on `"$Provider-$safeBinding-$shortAuth"` without `squadRootHash` (`RV-006`). |
| `cost-manager` `C-05` | Connector `replace` + `ask` fails closed before clarify on `pending-connection-binding-298`; partition `.squad-connector` state by `(squadRoot, memberName, connectorId, connectionSnapshotHash)`; block binding changes that invalidate in-flight tasks unless `-ForceBindingChange` | **Partially Honored (`RV-003`, `RV-004`)** | `replace` + `ask` fails closed before clarify (`Resolve-SquadConnectorDispatch.ps1:784-798`), but dual `.state.json` writes cause duplicate/leaked pending connector entries (`RV-003`) and `Get-SquadInFlightConnectorTasksForBindingChange` (`SquadConnectionBinding.psm1:2342`) only checks `$SquadRootFull/.squad-connector` instead of connector `<dropPath>/.squad-connector` (`RV-004`). |
| `cost-manager` `C-06` | Economy Scribe (`Write-SquadHandoff.ps1 -Quiet`) validates and formats `-ConnectionSnapshot` in-process with `exit 0` unless secret-like content requires redaction (`exit 2`) | **Honored** | `Write-SquadHandoff.ps1:265-266, 991-998, 1612-1678` validates `-ConnectionSnapshot` in-process and only triggers `$needsScribe` (`exit 2`) when `Test-SquadConnectionSecretContent` detects secret-like content. Tested in `ConnectionLifecycle.Tests.ps1:349-449`. |
| `cost-manager` `C-07` | Bounded test runtime (`ConnectionIsolation.Tests.ps1 <= 15s` target, `ConnectionLifecycle.Tests.ps1 <= 30s` target, total `< 45s`) | **Deviated (Non-blocking performance note)** | In our independent Pester run on this Windows worktree, `ConnectionIsolation.Tests.ps1` (9 tests) completed in `27.07s` and `ConnectionLifecycle.Tests.ps1` (8 tests) completed in `65.46s` (`92.75s` combined) due to child `pwsh -NoProfile -File` process spawns per test case. All 17 tests pass deterministically with zero network calls. |

---

## 6. Plan Deviations & Change-Record Challenges

1. **False Claim on `architect` `C-06` in Change Record (`issue-298-changes.md:185`)**:
   * `issue-298-changes.md:185` states: `| architect C-06 | Hot-file byte discipline and #Requires -Version 7.4 alignment | Passed |`.
   * Direct inspection of `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1:5` and `Resolve-SquadModelRoute.ps1:5` proves `#Requires -Version 7.0` was never updated to `#Requires -Version 7.4` (`RV-005`).
2. **Synthetic Test Fixtures Masked Contract Mismatches (`RV-001`, `RV-002`, `RV-004`)**:
   * In `tests/tier1/ConnectionLifecycle.Tests.ps1:541-557`, the Watch test passed an in-memory hashtable `@{ id = 'gh-watch'; target = @{ owner = 'contoso'; repository = 'app-alpha' } }` instead of reading a `1.0` `connections.json` file written by `Write-SquadConnectionsFile` (which requires `bindingId` and `target.account` and forbids `id` and `target.owner`).
   * In `tests/tier1/ConnectionLifecycle.Tests.ps1:284`, the connector registration test bypassed `Write-SquadConnectionsFile` to write `.copilot-tracking/connections.json`, hiding the workspace path split-brain (`RV-002`).
   * In `tests/tier1/ConnectionLifecycle.Tests.ps1:455-498`, the Doctor test fabricated `$SquadRoot/.squad-connector/task-drift-1.state.json` with `state = 'awaiting'` and `consumed = $false` (instead of running `Invoke-SquadConnectorDispatch.ps1`) and did not assert `$docRepair.status -eq 'pass'` after `-Repair template-migration -Confirmed`, hiding `RV-004`.

---

## 7. Independent Validation Executed

| Command | Result | Details |
| --- | --- | --- |
| `Invoke-Pester -Path 'tests/tier0/ConnectionIsolation.Tests.ps1', 'tests/tier1/ConnectionLifecycle.Tests.ps1' -Output Minimal` | **Pass (`17 / 17`)** | `ConnectionIsolation.Tests.ps1`: `9 passed, 0 failed` (`27.07s`); `ConnectionLifecycle.Tests.ps1`: `8 passed, 0 failed` (`65.46s`). |
| `$container = New-PesterContainer -Path 'tests/tier0/HotFileBudget.Tests.ps1' -Data @{ SourceRoot = (Get-Location).ProviderPath }; Invoke-Pester -Container $container -Output Minimal` | **Pass (`38 / 38`)** | All hot-file byte ceilings (`SKILL.md`, `squad-coordinator.agent.md`, `coordinator-runtime.md`, `federation-runtime.md`, `squad-autopilot.instructions.md`, etc.) passed in `1.95s`. |
| `$container = New-PesterContainer -Path 'tests/tier0/Packaging.Tests.ps1' -Data @{ SourceRoot = (Get-Location).ProviderPath }; Invoke-Pester -Container $container -Output Minimal` | **Pass (`197 / 197`, `4` skipped)** | All plugin mirror, hook sync, and package parity checks passed in `25.72s`. |
| `node --test tests/tier0/squad-studio/studio.test.mjs` | **Pass (`7 / 7`)** | Existing Studio unit tests pass in `254ms`, but contain `0` tests for `parseConnectionsJson` or `validateAndWriteStudioConnections` (`RV-007`). |
| `node --test tests/docs/content.test.mjs` | **Environment Skip / Blocked** | `ERR_MODULE_NOT_FOUND: Cannot find package 'cheerio'` in this worktree because `node_modules` is not installed locally. |

---

## 8. Unresolved Human / Impactful Gates & Residual Risks

* **Unresolved Human / Impactful Gates**:
  * None triggered during review (review is strictly read-only with respect to repository code and external systems). Live external mutations remain behind the Impactful-Action Gate (`impactful-action-gate.ps1`/`.sh`).
* **Residual Risks**:
  * Host MCP servers that rely on process-global authentication or ambient OS credential stores cannot be isolated by HVE Squad alone; while `Test-SquadProviderHostIsolation` (`SquadProviderAdapter.psm1:520-645`) honestly blocks `strict` bindings when `isolationCheckStatus` is not `isolated-verified`, operators using `legacy-single-target` mode remain exposed to ambient host state across concurrent sessions on the same machine.
  * Until `RV-001` through `RV-007` are remediated and re-verified, enabling `connections.json` in a live repository will break bound subagent dispatches at the `dispatch-guards.ps1` hook and fail Watch delivery target verification.

---

## 9. Parent Decision Record

### Current Disposition

* **Review Execution**: `Complete`
* **Final Outcome**: `Defects found` (`Verdict: Fail` / Coordinator `Reject / Needs-Remediation`)
* **Accepted Findings for Remediation (`rpi-implement`)**: `RV-001` (Critical), `RV-002` (High), `RV-003` (High), `RV-004` (High), `RV-005` (Medium), `RV-006` (Medium), `RV-007` (Medium).
* **Next Action**: Dispatch `Squad Implementor` (`developer`) for targeted remediation of `RV-001`–`RV-007`, re-run `scripts/Build-SquadPlugin.ps1`, and re-run Tier-0/Tier-1 connection and packaging tests before re-review.

### Decision History

1. `2026-12-01T00:00:00Z` — `participation`: `agent-owned` (`mode=autopilot`, Squad Reviewer `tester` dispatch for `.copilot-tracking/squad/members/issue-298`).
2. `2026-12-01T00:01:00Z` — `walkthrough`: `skipped-auto` (autonomous RPI review under autopilot).
3. `2026-12-01T00:02:00Z` — `execution`: `Complete` (all 82 modified files, 6 untracked implementation/test files, research, plan, council conditions, and targeted Pester suites inspected).
4. `2026-12-01T00:03:00Z` — `route`: `RV-001`, `RV-002`, `RV-003`, `RV-004`, `RV-005`, `RV-006`, `RV-007` accepted and routed to `rpi-implement`.
5. `2026-12-01T00:04:00Z` — `outcome`: `Defects found` (`Verdict: Fail` / `Reject / Needs-Remediation`).
