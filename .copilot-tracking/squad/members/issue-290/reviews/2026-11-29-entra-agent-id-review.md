<!-- markdownlint-disable-file -->
# Post-Implementation Review: Worker-Level Microsoft Entra Agent ID Contract and Capability Boundary (`microsoft/hve-squad#290`)

Verdict: Pass

* **Overall Repeat Verdict**: `Pass` (initial review was `Incomplete/Fail` prior to `P05` remediation; all 6 required findings `RV-001`..`RV-006` are now **Resolved**)
* **Task ID / Issue**: `microsoft/hve-squad#290`
* **Stage**: Post-Implementation Review (`standard` depth initial pass + `surface` depth Bounded Repeat Review after `P05` remediation, read-only against implementation)
* **Date**: 2026-11-29
* **Decision Participation**: `agent-owned` (`autopilot` mode, walkthrough `skipped-auto`)
* **Review Execution Status**: `Complete`
* **Final Outcome**: `Conformant` (`Pass` — all `RV-001` through `RV-006` resolved in `P05`; `0` unresolved required findings; `0` new required issues induced)
* **Proceed to Final Human Validation**: **Yes** — all 6 required findings (`RV-001`..`RV-006`) and all 11 Council conditions (`COND-SEC-01`..`COND-SEC-06`, `COND-RAI-01`..`COND-RAI-05`) are verified resolved and covered by passing Tier 0 regression tests. See [Section 10 (`## Bounded Repeat Review`)](#bounded-repeat-review) for the post-`P05` verification record.

---

## 1. Scope and Compared Evidence

| Artifact | Path | Status |
| --- | --- | --- |
| Research | `.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md` | Verified |
| Implementation Plan | `.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md` | Verified (`P01`..`P04`, `FR-001`..`FR-012`, `NFR-001`..`NFR-008`) |
| Security Council Verdict | `.copilot-tracking/squad/members/issue-290/security-plans/2026-11-29-entra-agent-id-council.md` | Verified (`COND-SEC-01`..`COND-SEC-06`) |
| RAI Council Verdict | `.copilot-tracking/squad/members/issue-290/rai-plans/2026-11-29-entra-agent-id-council.md` | Verified (`COND-RAI-01`..`COND-RAI-05`) |
| Consolidated Council Decisions | `.copilot-tracking/squad/members/issue-290/decisions.md` | Verified (`Go-With-Conditions`, 11 mandatory conditions) |
| Implementation Change Record | `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` | Verified |
| Live Workspace Diff | 51 modified/untracked files across `squad-src/`, `scripts/`, `docs/`, and `tests/tier0/` | Verified |

---

## 2. Executive Summary

The implementation delivers substantial, well-structured offline enforcement for the Worker-Level Microsoft Entra Agent ID contract in `Resolve-SquadIdentityBinding.ps1`, `Get-SquadDispatchBrief.ps1`, `Invoke-SquadConnectorDispatch.ps1`, `Get-SquadFederationInitPlan.ps1`, `Promote-SquadFederation.ps1`, `Write-SquadHandoff.ps1`, `Measure-SquadLedger.ps1`, and the PowerShell/Bash `PreToolUse` hooks (`dispatch-guards.ps1` / `dispatch-guards.sh`). Strict-mode fail-closed behavior, legacy `schemaVersion = "1.0"` rejection (`v10-unsupported-in-strict-identity-mode`), self-asserted connector result identity refusal (`self-asserted-identity-field-refused`), federation anti-downgrade checks (`federation-identity-mode-downgrade`, `cross-squad-shared-worker-identity`), secret/JWT/PEM rejection (`secret-material-in-identity-table`), reserved/production GUID refusal in repository fixtures (`non-synthetic-guid-in-fixture`), and hot-file budgets all pass independent verification.

However, **6 required findings (`RV-001`..`RV-006`)** prevent acceptance and block progression to final human validation:

1. **`RV-001` (Critical)**: `Resolve-SquadConnectorHistory.ps1` misclassifies `## Identity Bindings` as an incomplete `## Connector Bindings` table (`incomplete-binding-columns`) because both tables contain a `'Binding ID'` column, causing `Write-SquadHandoff.ps1` and `Measure-SquadLedger.ps1 -Write` to fail and roll back whenever a `team.md` defines both tables (breaking `tests/tier0/WriteSquadHandoff.Tests.ps1:1386`).
2. **`RV-002` (Critical)**: `worker-identity-contract.md`, `docs/templates/connector-example/consumer-team.1.1.md`, and `docs/templates/connector-example/CONSUMER-GUIDE.md` define a 12-column `## Identity Bindings` schema (`Target Kind | Target | ... | Credential Flow | Sponsor UPN / Group`) and `Host Adapter` values (`connector-broker`, `mcp-broker`) that are rejected by `Resolve-SquadIdentityBinding.ps1`'s closed 13-column parser (`invalid-identity-table-header`).
3. **`RV-003` (High)**: `New-SquadDispatchPlan.ps1` indexes `[pscustomobject]` return values from `Resolve-SquadIdentityBinding` as dictionaries (`$idRes['connectorBinding']` at line 614 and `$node.endpoint['identityBinding']['status']` at lines 765–766), throwing unhandled runtime exceptions on `both` execution in `off`/`advisory` mode and on dependency chains downstream of an identity-blocked unit.
4. **`RV-004` (High)**: `New-SquadDispatchPlan.ps1` computes `isolationKey` per worker identity binding but never inspects `isolationKey` or `targetScopes` in its parallel wave-partitioning loop (`lines 783-801`), leaving `FR-006` / `P02-T02` unimplemented in wave scheduling despite the change record claiming completion.
5. **`RV-005` (High)**: `scripts/plugin-hooks/dispatch-guards.ps1:231` requires capability token `'azure-read'` for `Squad Researcher` prompts mentioning Azure/ADO commands, but `'azure-read'` is not in the closed `$script:WorkerIdentityClosedCapabilities` enum (`'azure-resource:read'` and `'ado-query:read'` are canonical), causing `Identity mode: strict` to unconditionally deny legitimate `Squad Researcher` Azure/ADO read dispatches.
6. **`RV-006` (Medium)**: Eleven instruction/reference files marked `[x]` in `2026-11-29-entra-agent-id-plan.md` were not updated, and `worker-identity-contract.md` contradicts the implemented scripts on 4 contract fields (`#### Identity Provenance` vs `* **Worker Identity Binding**:`, `autopilotHalt` vs `autopilotAction`, `identityBrokered` vs `hostCapabilities.workerIdentity.supported`, and `Initialize-SquadFederation.ps1` vs `Get-SquadFederationInitPlan.ps1`).

---

## 3. Required Findings

| ID | Severity | Vector | Location | Summary |
| --- | --- | --- | --- | --- |
| `RV-001` | Critical | `functional` / `compatibility` | `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1:18-26`, `tests/tier0/WriteSquadHandoff.Tests.ps1:1386` | `Resolve-SquadConnectorHistory.ps1` misclassifies `## Identity Bindings` as an incomplete `## Connector Bindings` table (`incomplete-binding-columns`), causing `Measure-SquadLedger.ps1 -Write` and `Write-SquadHandoff.ps1` to fail and roll back whenever `team.md` contains both tables. |
| `RV-002` | Critical | `functional` / `standards` | `squad-src/.github/skills/squad/references/worker-identity-contract.md:57-83`, `docs/templates/connector-example/consumer-team.1.1.md:33-40`, `docs/templates/connector-example/CONSUMER-GUIDE.md:306-331`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1:35-63` | Incompatible 12-column vs 13-column `## Identity Bindings` table schema and `Host Adapter` enum between `Resolve-SquadIdentityBinding.ps1` and the reference contract / consumer templates; `consumer-team.1.1.md` fails parser validation with `invalid-identity-table-header`. |
| `RV-003` | High | `functional` | `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:612-615`, `764-767` | Dictionary indexing (`[...]`) on `[pscustomobject]` returned by `Resolve-SquadIdentityBinding` throws unhandled `InvalidOperation` exceptions on non-strict `both` choices and downstream dependency-blocked units. |
| `RV-004` | High | `functional` / `security` | `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:783-801` | Parallel wave partitioning ignores `isolationKey` and overlapping `targetScopes`, violating `FR-006` and `P02-T02`. |
| `RV-005` | High | `functional` / `security` | `scripts/plugin-hooks/dispatch-guards.ps1:230-232`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1:68-82` | `dispatch-guards.ps1` checks non-existent capability token `'azure-read'` (instead of `'azure-resource:read'` / `'ado-query:read'`) for `Squad Researcher`, unconditionally blocking legitimate read-only Azure/ADO research dispatches in `Identity mode: strict`. |
| `RV-006` | Medium | `functional` / `readiness` | `squad-src/.github/skills/squad/references/worker-identity-contract.md:166-278`, `.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md:173-398` | 11 plan-checked instruction/reference files were never updated, and `worker-identity-contract.md` drifts from the implemented runtime contract on history format, autopilot field name, host-capability shape, and federation script name. |

### `RV-001` — Critical: `Resolve-SquadConnectorHistory.ps1` Misclassifies `## Identity Bindings` as an Incomplete `## Connector Bindings` Table (`incomplete-binding-columns`)

* **Severity**: Critical (`functional`, `compatibility`)
* **Requirements / Conditions Affected**: `FR-001`, `FR-009`, `FR-010`, `NFR-001`, `P02-T03`, `P03-T01`
* **Evidence**:
  * In `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1:18-26`, `Get-SquadConnectorBindingIdentityModel` detects candidate connector binding tables across the entire `team.md` document using:
    ```powershell
    $candidates = @($tables | Where-Object { 'Binding ID' -in $_.Header -or 'Connector ID' -in $_.Header -or 'Role Mode' -in $_.Header })
    $bindingTables = @(
        $candidates | Where-Object {
            $header = $_.Header
            @($requiredColumns | Where-Object { $_ -notin $header }).Count -eq 0
        }
    )
    if ($candidates.Count -gt $bindingTables.Count) { [void]$issues.Add('incomplete-binding-columns') }
    ```
  * Because `## Identity Bindings` also includes `'Binding ID'` as its first column (`Binding ID | Role | Member Name | ...`) without `'Connector ID'`, `'Manifest'`, `'Endpoint Kind'`, etc., any `team.md` containing both `## Connector Bindings` and `## Identity Bindings` yields `$candidates.Count = 2` and `$bindingTables.Count = 1`, adding `'incomplete-binding-columns'` to `$issues` and returning `Status = 'invalid'`.
  * When `Write-SquadHandoff.ps1` invokes `Measure-SquadLedger.ps1 -Write`, `Measure-SquadLedger.ps1` refuses to attribute `Squad Connector` history entries, logs `WARNING: Connector identity: incomplete-binding-columns`, exits 3, and rolls back all touched state files.
  * Independent Pester execution of `tests/tier0/WriteSquadHandoff.Tests.ps1` fails at line `1386` (`It 'persists two file-drop agent results with separate identities under a federation member'`):
    ```text
    Expected 0, but got 3.
    Measure-SquadLedger.ps1 -Write exited 3; rolling back all touched files.
    AVERTISSEMENT : Connector identity: incomplete-binding-columns
    ```
  * Note on validation claim in `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md:94`: running `Invoke-Pester -Path tests/tier0/WriteSquadHandoff.Tests.ps1` without `-Data @{ PackageRoot = ... }` fails discovery, and running only `-FullName '*Worker Identity*'` skips line 1386 where the test fixture was updated to include both `## Connector Bindings` and `## Identity Bindings`.
* **Impact**: Any squad or federation member that declares both `## Connector Bindings` and `## Identity Bindings` in `team.md` (including the canonical connector 1.1 + worker identity setup and `docs/templates/connector-example/consumer-team.1.1.md`) cannot persist connector handoffs or pass `Measure-SquadLedger.ps1 -Check` / `-Write`.
* **Resolution Condition / Remediation**: Update `Get-SquadConnectorBindingIdentityModel` in `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1:18-26` so `## Identity Bindings` tables (for example tables containing `'Agent Object ID'` / `'Tenant ID'` or tables outside `## Connector Bindings`) are excluded from `$candidates` before checking `$candidates.Count -gt $bindingTables.Count`, and verify that all 29 tests in `tests/tier0/WriteSquadHandoff.Tests.ps1` pass.

### `RV-002` — Critical: Incompatible 12-Column vs 13-Column `## Identity Bindings` Schema Across Runtime Scripts, `worker-identity-contract.md`, and Consumer Templates

* **Severity**: Critical (`functional`, `standards`, `readiness`)
* **Requirements / Conditions Affected**: `FR-001`, `FR-002`, `FR-009`, `P01-T01`, `P01-T02`, `P04-T01`
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1:35-49` enforces a closed 13-column header:
    `Binding ID | Role | Member Name | Endpoint Scope | Tenant ID | Agent Object ID | Agent Client ID | Blueprint ID | Cloud | Host Adapter | Allowed Capabilities | Target Scopes | Desired RBAC Roles`
    and closed `Host Adapter` values `@('maf-broker', 'foundry-agent-id', 'custom-adapter', 'none')` (`lines 58-63`).
  * However, `squad-src/.github/skills/squad/references/worker-identity-contract.md:57-83`, `docs/templates/connector-example/consumer-team.1.1.md:37-40`, and `docs/templates/connector-example/CONSUMER-GUIDE.md:306-331` specify an incompatible 12-column header:
    `Binding ID | Target Kind | Target | Tenant ID | Agent Blueprint ID | Agent Object ID | Agent Client ID | Credential Flow | Sponsor UPN / Group | Allowed Capabilities | Target Scopes | Host Adapter`
    and use `Host Adapter` values `connector-broker` (`consumer-team.1.1.md:39-40`, `worker-identity-contract.md:82`) and `mcp-broker` (`worker-identity-contract.md:77`).
  * Furthermore, `docs/templates/connector-example/consumer-team.1.1.md:33` places `Identity mode: off` inside `## Identity Bindings` (where `Read-SquadIdentityBindings` ignores it because `Resolve-SquadIdentityBinding.ps1:318-326` only scans lines before the first `## ` heading) and reuses the same `Agent Object ID` (`33333333-3333-4333-8333-333333333333`) across two distinct worker rows (`replace-research` and `add-compliance`), violating `duplicate-agent-object-id` (`Resolve-SquadIdentityBinding.ps1:545-552`).
* **Impact**: Passing `docs/templates/connector-example/consumer-team.1.1.md` or any `team.md` authored from `worker-identity-contract.md` / `CONSUMER-GUIDE.md` into `Resolve-SquadIdentityBinding.ps1`, `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, or `Invoke-SquadConnectorDispatch.ps1` fails immediately with `reasonCode = 'invalid-identity-table-header'`.
* **Resolution Condition / Remediation**: Align `squad-src/.github/skills/squad/references/worker-identity-contract.md`, `docs/templates/connector-example/consumer-team.1.1.md`, `docs/templates/connector-example/CONSUMER-GUIDE.md`, `docs/security/entra-agent-id-boundary.md`, `docs/usage.html`, and `docs/fr/usage.html` to the exact closed 13-column schema and `Host Adapter` enum implemented in `Resolve-SquadIdentityBinding.ps1` (with `Identity mode: off` in the `team.md` header and distinct synthetic `Agent Object ID` values per row), and add a Tier 0 test that parses `docs/templates/connector-example/consumer-team.1.1.md` through `Read-SquadIdentityBindings`.

### `RV-003` — High: `New-SquadDispatchPlan.ps1` Crashes by Indexing `[pscustomobject]` Return Values from `Resolve-SquadIdentityBinding` as Dictionaries

* **Severity**: High (`functional`)
* **Requirements / Conditions Affected**: `FR-006`, `FR-008`, `FR-009`, `P02-T02`
* **Evidence**:
  * `Resolve-SquadIdentityBinding.ps1:945` and `:1227` return `[pscustomobject]$result`.
  * In `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:612-615`, when `$selection.Choice -ceq 'both'` and `$identityMode -cne 'strict'` (`off` or `advisory` mode), the script executes:
    ```powershell
    $idRes = $primaryId
    $idRes['connectorBinding'] = $connectorId
    ```
    Because `$primaryId` is a `[pscustomobject]`, indexing `['connectorBinding']` throws `Unable to index into an object of type "System.Management.Automation.PSCustomObject"`.
  * In `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:764-767`, when a dispatch unit depends on an earlier unit that failed identity resolution (`$blockedReason = 'dependency-blocked'`), the script executes:
    ```powershell
    if ($null -ne $node.endpoint -and $node.endpoint.Contains('identityBinding') -and $null -ne $node.endpoint['identityBinding']) {
        $node.endpoint['identityBinding']['status'] = 'blocked'
        $node.endpoint['identityBinding']['reasonCode'] = $blockedReason
    }
    ```
    Because `$node.endpoint['identityBinding']` is a `[pscustomobject]`, indexing `['status']` and `['reasonCode']` throws the same unhandled exception instead of emitting a structured blocked dispatch plan.
* **Impact**: `New-SquadDispatchPlan.ps1` crashes with an unhandled exception (`invalid-dispatch-units` when invoked via CLI) whenever a `both` binding is planned in `off` or `advisory` mode or whenever any dispatch unit depends on an identity-blocked upstream unit.
* **Resolution Condition / Remediation**: Replace `['connectorBinding']`, `['status']`, and `['reasonCode']` indexing on `[pscustomobject]` instances in `New-SquadDispatchPlan.ps1:612-615` and `:764-767` with `Add-Member -NotePropertyName ... -NotePropertyValue ... -Force` or direct property assignment (`$node.endpoint['identityBinding'].status = 'blocked'`), and add Tier 0 regression tests in `tests/tier0/ConnectorContract.Tests.ps1`.

### `RV-004` — High: `New-SquadDispatchPlan.ps1` Computes `isolationKey` But Never Uses It During Parallel Wave Partitioning

* **Severity**: High (`functional`, `security`)
* **Requirements / Conditions Affected**: `FR-006`, `P02-T02`
* **Evidence**:
  * Plan `FR-006` (`.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md:97`) and `P02-T02` (`lines 254-260`) require `New-SquadDispatchPlan.ps1` to include worker identity binding isolation in wave-partitioning keys so parallel waves do not co-schedule units that violate worker identity / target scope isolation.
  * The changes record (`.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md:45`) claims: `Added -HostCapabilitiesPath / -HostCapabilitiesJson parameters, identity binding resolution per unit, strict-mode both-choice distinct-identity checks, and isolationKey wave partitioning.`
  * In `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:783-801`, the wave-partitioning loop only checks `$ready[0].parallel` and `Test-DispatchWriteOverlapLocal -Left $batch[$i].writePaths -Right $batch[$j].writePaths`. Neither `isolationKey` nor `targetScopes` is ever inspected when admitting units into `$waveUnits`.
* **Impact**: Parallel wave admission in `New-SquadDispatchPlan.ps1` ignores worker identity and target-scope boundaries, failing `FR-006` and `P02-T02`.
* **Resolution Condition / Remediation**: Update the wave-building loop in `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:783-801` to partition parallel waves when active worker identity `isolationKey` / overlapping `targetScopes` conflict, and add a Tier 0 test in `tests/tier0/ConnectorContract.Tests.ps1` asserting wave separation.

### `RV-005` — High: `scripts/plugin-hooks/dispatch-guards.ps1` Checks Non-Existent Capability Token `'azure-read'` for `Squad Researcher`

* **Severity**: High (`functional`, `security`)
* **Requirements / Conditions Affected**: `FR-001`, `FR-011`, `COND-SEC-03`, `P03-T02`
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1:68-82` defines the closed capability allowlist `$script:WorkerIdentityClosedCapabilities` (`'azure-resource:read'`, `'ado-query:read'`, etc.). `'azure-read'` is not a valid token in `$script:WorkerIdentityClosedCapabilities` and cannot be declared in `team.md` (`invalid-capability-token`).
  * In `scripts/plugin-hooks/dispatch-guards.ps1:230-232`, when `Squad Researcher` is dispatched with a prompt matching `\b(az\s+|Get-Az|Invoke-AzRestMethod|azure-resource|ado-query|/subscriptions/)\b`, the hook sets:
    ```powershell
    elseif ($role -ceq 'researcher' -and $prompt -match '\b(az\s+|Get-Az|Invoke-AzRestMethod|azure-resource|ado-query|/subscriptions/)\b') {
        $requiredCaps = @('azure-read')
    }
    ```
    and passes `-RequiredCapabilities $requiredCaps` to `Resolve-SquadIdentityBinding.ps1` (`line 244`).
  * Because no valid `## Identity Bindings` row can contain `'azure-read'`, `Resolve-SquadIdentityBinding.ps1:1143-1149` unconditionally returns `status = 'blocked'`, `reasonCode = 'capability-not-allowed-for-worker'`.
* **Impact**: Under `Identity mode: strict`, the `PreToolUse` hook blocks every `Squad Researcher` dispatch whose prompt references Azure CLI, Az PowerShell, `azure-resource`, `ado-query`, or `/subscriptions/`, even when the researcher worker binding explicitly declares `azure-resource:read` and `ado-query:read`.
* **Resolution Condition / Remediation**: Update `scripts/plugin-hooks/dispatch-guards.ps1:230-232` to map `ado-query` prompts to `'ado-query:read'` and Azure resource inspection prompts (`az `, `Get-Az`, `Invoke-AzRestMethod`, `azure-resource`, `/subscriptions/`) to `'azure-resource:read'`, and add a Tier 0 test in `tests/tier0/Build-SquadPlugin.Tests.ps1` verifying that a `Squad Researcher` dispatch with `Allowed Capabilities = azure-resource:read` is permitted in `strict` mode.

### `RV-006` — Medium: Unapplied Plan File Updates and 4 Contract Drifts in `worker-identity-contract.md`

* **Severity**: Medium (`functional`, `readiness`)
* **Requirements / Conditions Affected**: `FR-001`, `FR-005`, `FR-008`, `FR-010`, `P01-T01`, `P02-T01`, `P02-T02`, `P03-T01`, `P03-T02`, `P04-T01`
* **Evidence**:
  * `.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md` marks all tasks `[x]` and `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md:62` states `All planned tasks P01-T01 through P04-T03 were implemented as specified with no skipped tasks or unapproved scope additions.`
  * However, 11 files explicitly listed for modification across `P01-T01`, `P02-T01`, `P02-T02`, `P03-T01`, `P03-T02`, and `P04-T01` have zero diff in the workspace:
    1. `squad-src/.github/instructions/squad-roster.instructions.md` (`P01-T01`)
    2. `squad-src/.github/skills/squad/references/init/seed-templates.md` (`P01-T01`)
    3. `squad-src/.github/skills/squad/references/00-index.md` (`P01-T01`, `P04-T01`)
    4. `squad-src/.github/instructions/squad-routing.instructions.md` (`P02-T01`)
    5. `squad-src/.github/instructions/squad-autopilot.instructions.md` (`P02-T02`)
    6. `squad-src/.github/skills/squad/references/coordinator/operating-procedure.md` (`P02-T02`)
    7. `squad-src/.github/skills/squad/references/coordinator/gates-and-modes.md` (`P02-T02`)
    8. `squad-src/.github/instructions/squad-federation.instructions.md` (`P03-T01`)
    9. `squad-src/.github/instructions/squad-state.instructions.md` (`P03-T02`)
    10. `squad-src/.github/skills/squad/references/rules/economy-scribe.md` (`P03-T02`)
    11. `squad-src/.github/skills/squad/references/init/scribe-init.md` (`P03-T02`)
  * In addition to `RV-002`, `squad-src/.github/skills/squad/references/worker-identity-contract.md` contradicts the implemented runtime scripts in 4 places:
    1. **History provenance format (`lines 269-280`)**: specifies a `#### Identity Provenance` sub-heading with `- **Identity Mode**: ...`, whereas `Write-SquadHandoff.ps1:678` writes bullet `* **Worker Identity Binding**: mode=<mode>; ...` and `Measure-SquadLedger.ps1:425-445` rejects unknown `#### ` headings in `history.md`.
    2. **Autopilot escalation field (`line 198`)**: specifies `autopilotHalt = $true`, whereas `Resolve-SquadIdentityBinding.ps1:940` and `Get-SquadDispatchBrief.ps1:1005` emit `autopilotAction = 'halt-and-escalate'`.
    3. **Host capability input shape (`lines 166-176`)**: specifies flat `identityBrokered = true`, whereas `Resolve-SquadIdentityBinding.ps1:963-1028` requires nested `hostCapabilities.workerIdentity.supported = $true` and `enforcement = 'host-attested'`.
    4. **Federation init script name (`line 249`)**: references non-existent `Initialize-SquadFederation.ps1` instead of `Get-SquadFederationInitPlan.ps1`.
* **Impact**: Reference documentation and coordinator/Scribe instructions are out of sync with the actual script contracts and parser rules.
* **Resolution Condition / Remediation**: Reconcile `squad-src/.github/skills/squad/references/worker-identity-contract.md` with the implemented script contracts, and either apply the planned concise pointer updates to the 11 untouched instruction/reference files (preserving hot-file budgets) or record their explicit disposition in the plan and change record.

---

## 4. Optional Findings

| ID | Severity | Vector | Location | Summary & Suggested Change |
| --- | --- | --- | --- | --- |
| `OPT-001` | Low | `readiness` | `docs/security/security-model.md:78`, `tests/tier0/ConnectorContract.Tests.ps1:1975`, `tests/tier0/ConnectorDispatch.Tests.ps1:782` | `git diff --check` reports 3 `new blank line at EOF` warnings. Strip the trailing blank lines at EOF in these 3 files. |
| `OPT-002` | Low | `functional` | `tests/tier0/ConnectorDispatch.Tests.ps1:122,131` | `$first \| ConvertTo-Json` and `$completed \| ConvertTo-Json` in `Should -Be ... -Because (...)` omit `-Depth`, emitting PowerShell depth-2 JSON truncation warnings because `Invoke-SquadConnectorDispatch` now attaches nested `identityBinding` metadata. Add `-Depth 10`. |
| `OPT-003` | Low | `readiness` | `docs/fr/usage.html:727` | `docs/fr/usage.html:727` uses `<span>markdown — .copilot-tracking/squad/team.md</span>` without `translate="no"`, whereas `docs/usage.html:727` uses `<span translate="no">markdown — .copilot-tracking/squad/team.md</span>`. Add `translate="no"` for exact HTML attribute parity. |
| `OPT-004` | Low | `security` | `scripts/plugin-hooks/dispatch-guards.ps1:242` | `Test-PreToolUseWorkerIdentityGuard` hardcodes `-EndpointScope 'primary'` for all `runSubagent`/`task` calls. Passing `-EndpointScope 'alternate'` when the target agent matches the role's `Agent Name (Alternate)` in `team.md` would add hook-layer defense-in-depth alongside `Get-SquadDispatchBrief.ps1`. |

---

## 5. Council-Condition Coverage (`COND-SEC-01`..`COND-SEC-06`, `COND-RAI-01`..`COND-RAI-05`)

| Condition ID | Summary | Status | Evidence |
| --- | --- | --- | --- |
| `COND-SEC-01` | Strict-mode fail-closed execution & host-capability attestation gate | **Met in runtime scripts; doc drift in `worker-identity-contract.md` (`RV-006`)** | `Resolve-SquadIdentityBinding.ps1:960-1085` validates closed-schema `hostCapabilities.workerIdentity` (`supported = $true`, `enforcement = 'host-attested'`, `tenantId`, `authorityCloud`, `hostAdapter`), fails closed with `unattested-host-identity`, `host-tenant-mismatch`, `host-cloud-mismatch`, `host-adapter-mismatch`, `missing-worker-identity-binding`, and refuses fast-allow (`fastAllowPermitted = $false`, `Get-SquadDispatchBrief.ps1:796-805`). |
| `COND-SEC-02` | Prohibition of credential material, secrets, and token artifacts | **Met** | `Resolve-SquadIdentityBinding.ps1:88-96,431-452,980-991` rejects secret/token/JWT/PEM/key fields and values (`secret-material-in-identity-table`, `secret-material-in-host-capabilities`). `Write-SquadHandoff.ps1:108-127` blocks secret/JWT/bearer patterns in `-IdentityBindingsJson`. `dispatch-guards.ps1` and `dispatch-guards.sh` never log raw tokens or environment variables. |
| `COND-SEC-03` | Capability boundary enforcement on privileged workers & ambient CLI isolation | **Partially Met — blocked by `RV-005` (`azure-read` typo in `dispatch-guards.ps1:231`)** | All 30 worker `*.agent.md` charters include the Worker Identity & Ambient Credential Boundary (`ambientCredentialFallback = 'prohibited'`, `Resolve-SquadIdentityBinding.ps1:928`). However, `scripts/plugin-hooks/dispatch-guards.ps1:231` checks `'azure-read'` instead of `'azure-resource:read'` / `'ado-query:read'`, breaking strict-mode `Squad Researcher` Azure/ADO read dispatches (`RV-005`). |
| `COND-SEC-04` | Strict anti-impersonation across Alternate reroutes, model routing, and sub-squad federation | **Met** | `Resolve-SquadIdentityBinding.ps1:1096-1127` requires explicit `endpointScope = 'alternate'` with a distinct `Agent Object ID` (`missing-alternate-identity-binding`, `shared-primary-alternate-identity`). `Resolve-SquadModelRoute.ps1` has zero access to `## Identity Bindings`. `Get-SquadFederationInitPlan.ps1:287-339` and `Promote-SquadFederation.ps1:310-374` enforce `federation-identity-mode-downgrade`, `cross-squad-shared-worker-identity`, and `unverified-member-identity-provenance`. |
| `COND-SEC-05` | Connector `1.1` identity pinning, `both`-mode distinct identity enforcement, and result envelope sanitization | **Partially Met — runtime dispatch passes, but `New-SquadDispatchPlan.ps1` (`RV-003`) and `Resolve-SquadConnectorHistory.ps1` (`RV-001`) have defects** | `Invoke-SquadConnectorDispatch.ps1:174-200,298-358` rejects schema `1.0` in `strict` mode (`v10-unsupported-in-strict-identity-mode`), enforces distinct `Agent Object ID` values for `both` (`distinct-both-identities-required`), pins `workerIdentity` into `identityHash` across `awaiting` -> `resume` (`changed-dispatch-identity`), and `Test-SquadConnectorResultShape` (`Resolve-SquadConnectorContract.ps1:608-624`) refuses self-asserted identity fields (`self-asserted-identity-field-refused`) while preserving `verification = 'external, unverified'`. |
| `COND-SEC-06` | Placeholder & synthetic identifier hygiene | **Met** | `Resolve-SquadIdentityBinding.ps1:98-120,468-525` rejects nil/all-one/sequential placeholder GUIDs in active bindings (`placeholder-guid-rejected`) and enforces synthetic RFC 9562 documentation-range GUIDs when `-FixtureSafety` is set (`non-synthetic-guid-in-fixture`). All docs, templates, and tests use only synthetic RFC 9562 documentation GUIDs. |
| `COND-RAI-01` | Truthful capability disclosure (local policy & metadata contract vs. cloud runtime enforcement) | **Met** | `docs/security/entra-agent-id-boundary.md:10-20`, `docs/security/security-model.md:67-77`, `docs/templates/connector-example/CONSUMER-GUIDE.md:292-304`, `docs/usage.html:713-723`, and `docs/fr/usage.html:713-723` clearly disclose that HVE Squad validates static roster declarations and caller-supplied metadata offline and does not acquire Entra tokens or verify live cloud RBAC/FIC state. |
| `COND-RAI-02` | Preservation of Human Impactful-Action Gate & autopilot halt-and-escalate | **Met in runtime scripts; field-name drift in `worker-identity-contract.md` (`RV-006`)** | `Resolve-SquadIdentityBinding.ps1:939-940` and `Get-SquadDispatchBrief.ps1:1004-1005` set `humanApprovalRequired = $true` and `autopilotAction = 'halt-and-escalate'` on strict-mode failure (`strict-identity-escalation-required`) and always preserve the Impactful-Action Gate for mutating roles (`humanGatePreserved = $true`). |
| `COND-RAI-03` | Non-escalation of trust for connector & federated outputs | **Met** | `Invoke-SquadConnectorDispatch.ps1:493-495` and `Promote-SquadFederation.ps1` keep connector and federated deliverables labeled `external, unverified` / `external-unverified` regardless of worker identity attestation. |
| `COND-RAI-04` | Privacy, zero-telemetry, and synthetic identifier hygiene | **Met** | No `Invoke-RestMethod`, `Invoke-WebRequest`, `az rest`, `Connect-MgGraph`, or Graph/IMDS calls exist in any new or modified runtime/hook script; `Sponsor UPN / Group` is omitted from the closed 13-column runtime parser and forbidden in `state.json`/`history.md`/`consumption.md`. |
| `COND-RAI-05` | Actionable, human-centered remediation guidance on strict-mode blocks | **Met** | `Resolve-SquadIdentityBinding.ps1:122-218` (`$script:WorkerIdentityRemediationMap`) provides deterministic, actionable operator remediation guidance for every failure reason code without exposing secrets. |

---

## 6. Requirement and Plan Phase Coverage (`FR-001`..`FR-012`, `NFR-001`..`NFR-008`, `P01`..`P04`)

| Requirement / Phase | Description | Status | Notes / Finding Reference |
| --- | --- | --- | --- |
| `FR-001` | Opt-in `## Identity Bindings` table & `Identity mode:` header in `team.md` | **Partial (`RV-001`, `RV-002`, `RV-006`)** | Implemented in `Resolve-SquadIdentityBinding.ps1`, but schema conflicts with `worker-identity-contract.md` / `consumer-team.1.1.md` (`RV-002`) and triggers `incomplete-binding-columns` in `Resolve-SquadConnectorHistory.ps1` (`RV-001`). |
| `FR-002` | Closed-world offline validation of GUIDs, cloud enums, adapters, capabilities, and scopes | **Partial (`RV-002`)** | Implemented in `Resolve-SquadIdentityBinding.ps1:35-86,300-620`; documentation/template mismatch tracked in `RV-002`. |
| `FR-003` | Per-worker capability & scope enforcement in `Get-SquadDispatchBrief.ps1` | **Met** | `Get-SquadDispatchBrief.ps1:497-524,785-808,975-1035` resolves primary and alternate worker identity bindings, blocks unauthorized capabilities/scopes in `strict` mode, and disables fast-allow on strict failure. |
| `FR-004` | Alternate & model-routing anti-bypass | **Met** | `Resolve-SquadIdentityBinding.ps1:1096-1127` and `Get-SquadDispatchBrief.ps1:509-522` enforce distinct `alternate` bindings and prevent silent fallback. |
| `FR-005` | Host capability attestation gate (`hostCapabilities.workerIdentity`) | **Partial (`RV-006`)** | Implemented in `Resolve-SquadIdentityBinding.ps1:960-1085`; `worker-identity-contract.md` documents `identityBrokered = true` instead (`RV-006`). |
| `FR-006` | Parallel wave isolation & ambient credential prohibition | **Fail (`RV-003`, `RV-004`)** | `ambientCredentialFallback = 'prohibited'` is emitted in `Resolve-SquadIdentityBinding.ps1:928` and all 30 worker charters, but `New-SquadDispatchPlan.ps1:783-801` does not partition parallel waves by `isolationKey` / `targetScopes` (`RV-004`) and crashes on `PSCustomObject` indexing (`RV-003`). |
| `FR-007` | Privilege-bearing worker charter alignment | **Met** | All 30 non-coordinator, non-council worker charters under `squad-src/.github/agents/hve-squad/` include the concise `## Worker Identity & Ambient Credential Boundary` section within the `<= 30,000`-char body cap. |
| `FR-008` | Impactful-Action Gate & autopilot halt-and-escalate preservation | **Partial (`RV-006`)** | Runtime scripts emit `humanApprovalRequired = $true`, `humanGatePreserved = $true`, and `autopilotAction = 'halt-and-escalate'`; `worker-identity-contract.md` names `autopilotHalt` (`RV-006`). |
| `FR-009` | Connector `1.1` identity binding, `both`-mode separation, and resume pinning | **Partial (`RV-001`, `RV-002`, `RV-003`)** | `Invoke-SquadConnectorDispatch.ps1` and `Resolve-SquadConnectorContract.ps1` implement `CONN-31` and `COND-SEC-05`, but `Resolve-SquadConnectorHistory.ps1` (`RV-001`), `consumer-team.1.1.md` (`RV-002`), and `New-SquadDispatchPlan.ps1` (`RV-003`) require fixes. |
| `FR-010` | Sub-squad federation anti-downgrade & promotion provenance verification | **Partial (`RV-001`, `RV-006`)** | `Get-SquadFederationInitPlan.ps1` and `Promote-SquadFederation.ps1` enforce anti-downgrade, distinct `Agent Object ID` across members, and `history.md` provenance verification, but federated connector+identity `team.md` files hit `RV-001` in `Write-SquadHandoff.ps1`. |
| `FR-011` | Scribe `history.md` audit trail & plugin hook enforcement (`dispatch-guards.ps1` / `.sh`) | **Partial (`RV-005`, `RV-006`)** | `Write-SquadHandoff.ps1` writes `* **Worker Identity Binding**:` and `Measure-SquadLedger.ps1` accepts it while keeping `state.json` and `consumption.md` schemas closed; `dispatch-guards.ps1:231` has the `'azure-read'` capability bug (`RV-005`). |
| `FR-012` | Truthful security documentation, consumer guide, and bilingual HTML parity (`docs/usage.html`, `docs/fr/usage.html`) | **Partial (`RV-002`, `OPT-003`)** | Bilingual code blocks (lines 727–745) and disclosures are present in `docs/usage.html` and `docs/fr/usage.html`, but `consumer-team.1.1.md` / `CONSUMER-GUIDE.md` use the 12-column schema (`RV-002`). |
| `NFR-001`..`NFR-008` | Zero break when omitted (`NFR-001`, except when combined with `## Connector Bindings` per `RV-001`), zero network/telemetry (`NFR-002`), no secrets (`NFR-003`), synthetic GUIDs (`NFR-004`), closed schemas (`NFR-005`), hot-file budgets (`NFR-006`), bilingual parity (`NFR-007`), PowerShell 7.4+ / Bash parity (`NFR-008`) | **Partial (`RV-001`, `RV-005`)** | `HotFileBudget.Tests.ps1` (8/8) and `Performance.Tests.ps1` (24/24) pass; zero network calls or secrets; `RV-001` and `RV-005` must be fixed for full NFR compliance. |
| `P01` (`P01-T01`, `P01-T02`) | Worker Identity Contract Reference & Validator Script | **Incomplete (`RV-002`, `RV-006`)** | `Resolve-SquadIdentityBinding.ps1` is implemented, but `worker-identity-contract.md` uses a 12-column schema and 3 planned files (`squad-roster.instructions.md`, `seed-templates.md`, `00-index.md`) were not updated. |
| `P02` (`P02-T01`..`P02-T03`) | Coordinator Dispatch Brief, Parallel Wave Isolation, Connector `1.1` Identity Pinning | **Incomplete (`RV-001`, `RV-003`, `RV-004`, `RV-006`)** | `Get-SquadDispatchBrief.ps1` and `Invoke-SquadConnectorDispatch.ps1` work as designed; `New-SquadDispatchPlan.ps1` has `RV-003` and `RV-004`; 4 planned instruction/reference files were not updated (`RV-006`). |
| `P03` (`P03-T01`..`P03-T03`) | Federation Anti-Downgrade, Scribe History, Hook Guards, Worker Charters | **Incomplete (`RV-001`, `RV-005`, `RV-006`)** | Federation scripts, `Write-SquadHandoff.ps1`, `Measure-SquadLedger.ps1`, `dispatch-guards.sh`, and all 30 worker charters are updated; `dispatch-guards.ps1:231` has `RV-005`, `WriteSquadHandoff.Tests.ps1:1386` fails due to `RV-001`, and 4 planned instruction/reference files were not updated (`RV-006`). |
| `P04` (`P04-T01`..`P04-T03`) | Security Docs, Consumer Templates, Bilingual Docs, Tier 0/Tier 1 Validation | **Incomplete (`RV-001`..`RV-005`)** | Security docs and bilingual HTML docs are authored, but `consumer-team.1.1.md` / `CONSUMER-GUIDE.md` use the 12-column schema (`RV-002`) and `WriteSquadHandoff.Tests.ps1:1386` fails (`RV-001`). |

---

## 7. Independent Validation Results

All validation commands were executed read-only against the live workspace (`C:\Users\peternehme\.copilot\repos\copilot-worktrees\microsoft_hve-squad\peter-n91-solid-fiesta`):

| Suite / Check | Command / Container | Result | Details |
| --- | --- | --- | --- |
| Tier 0: Connector & Identity Contract | `tests/tier0/ConnectorContract.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`158/158`)** | All `CONN-*` and `ID-01..ID-16` tests pass in `8.25s`. |
| Tier 0: Connector Dispatch & Resume | `tests/tier0/ConnectorDispatch.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`30/30`) with warnings** | All 30 tests pass in `3.05s`, including `CONN-31` (`5/5`); emits depth-2 `ConvertTo-Json` truncation warnings from test helper lines 122/131 (`OPT-002`). |
| Tier 0: Plugin Build & Hook Guards | `tests/tier0/Build-SquadPlugin.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`24/24`)** | All 24 tests pass in `8.75s`, including `HOOK-ID-01` (`6/6`). Does not test `Squad Researcher` with `azure-read` (`RV-005`). |
| Tier 0: Hot-File Budgets | `tests/tier0/HotFileBudget.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`8/8`)** | `coordinator.md` (`10,602 <= 10,800`), `scribe.md` (`6,854 <= 7,000`), `operating-procedure.md` (`9,202 <= 9,600`), `squad-state.md` (`21,046 <= 23,500`), Startup-Tax (`128,895 <= 130,000`), and all agent body caps (`<= 30,000`) pass. |
| Tier 0: Script Performance Budgets | `tests/tier0/Performance.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`24/24`)** | All 24 latency/budget checks pass in `22.91s`. |
| Tier 0: Dispatch Brief | `tests/tier0/GetSquadDispatchBrief.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`28/28`)** | All 28 tests pass in `9.54s`. |
| Tier 0: Federation Promotion | `tests/tier0/PromoteSquadFederation.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`12/12`)** | All 12 tests pass in `5.11s`. |
| Tier 0: Connector Role Modes | `tests/tier0/ConnectorRoleModes.Tests.ps1` (`-Data @{ SourceRoot = $PWD }`) | **PASS (`10/10`)** | All 10 tests pass in `4.16s`. |
| Tier 0: Coordinator Runtime | `tests/tier0/CoordinatorRuntime.Tests.ps1` (`-Data @{ PackageRoot = 'squad-src' }`) | **PASS (`93/93`)** | All 93 tests pass in `661.84s`. |
| Tier 0: Write-SquadHandoff | `tests/tier0/WriteSquadHandoff.Tests.ps1` (`-Data @{ PackageRoot = 'squad-src' }`) | **FAIL (`28/29` passed, `1` failed)** | Line `1386` (`It 'persists two file-drop agent results with separate identities under a federation member'`) fails with exit code 3 (`Connector identity: incomplete-binding-columns`) — see **`RV-001`**. |
| Tier 1: Self-Check Suite | `pwsh -NoProfile -File tests/tier1/Invoke-Tier1Tests.ps1 -SelfCheck -Parallel 8 -Output Normal` | **`729/734` passed (`5` pre-existing failures)** | Independently verified: 13 of 14 bundles pass (`Assertions.Tests.ps1` 111/111, `LedgerCalculator.Tests.ps1` 304/304, `Tier1Parallel.Tests.ps1` 40/40, `ConnectorRoleModes.Tests.ps1` + `ConnectorResumeHarness.Tests.ps1` + `PipeliningClassification.Tests.ps1` 68/68). The 5 failures are in `tests/tier1/ModelRouting.Tests.ps1:2792,2800,2808,2814,2823` (`Sync original-source verification is a real check, not a new timestamp (SQ-33e,h)`), which inspect `scripts/Sync-ModelBenchmarks.ps1`. Both `tests/tier1/ModelRouting.Tests.ps1` and `scripts/Sync-ModelBenchmarks.ps1` have **0 diff lines** relative to `HEAD`, confirming the 5 failures are pre-existing and unrelated to `#290`. |
| Git Whitespace Check | `git --no-pager diff --check` | **3 EOF warnings (`OPT-001`)** | `docs/security/security-model.md:78`, `tests/tier0/ConnectorContract.Tests.ps1:1975`, `tests/tier0/ConnectorDispatch.Tests.ps1:782` (`new blank line at EOF`). |

---

## 8. Residual External Boundaries

Even after `RV-001`..`RV-006` are remediated, the following external trust boundaries remain outside the offline repository boundary by design (`COND-RAI-01`, `COND-SEC-01`, `COND-SEC-02`):

1. **Live Entra Token Brokerage & OBO/S2S Exchange**: Token acquisition (`aud`, `tid`, `oid`, `azp`/`appid`, `xms_act_fct`, `idtyp`) and credential lifecycle management must be performed by the external host runtime (Microsoft Agent Framework, Azure AI Foundry Agent Service, or consumer host adapter), never by HVE Squad scripts or markdown artifacts.
2. **Cloud-Side Azure RBAC, Graph App Roles, and Conditional Access Enforcement**: `Desired RBAC Roles`, `Allowed Capabilities`, and `Target Scopes` in `team.md` are local pre-dispatch policy declarations; actual resource authorization is enforced by Microsoft Entra ID and Azure Resource Manager at the cloud control/data plane.
3. **Host Capability Attestation Integrity**: When `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, or `Invoke-SquadConnectorDispatch.ps1` are invoked directly via CLI with `-HostCapabilitiesPath` / `-HostCapabilitiesJson`, the caller supplies that attestation metadata; production enforcement relies on the host harness / plugin hook supplying trusted host capabilities rather than untrusted agent self-assertion.

---

## 9. Parent Decision Record

* **Review Depth**: `standard` (initial review) → `surface` (post-`P05` bounded repeat review; provenance: caller prompt for `#290` post-`P05` remediation confirmation)
* **Decision Participation**: `agent-owned` (provenance: `autopilot` mode; per-item walkthrough `skipped-auto`)
* **Review Execution**: `Complete`
* **Final Outcome**: `Conformant` (`Pass`)
* **Unresolved Required Findings**: `0` (`RV-001` through `RV-006` all `Resolved`; `0` new required issues induced by `P05`)
* **Proceed to Final Human Validation**: **Yes**

### Decision History

| Event | Decision | Disposition & Route |
| --- | --- | --- |
| `EV-01` | Participation set to `agent-owned` (`autopilot`, `skipped-auto`) | Active |
| `EV-02` | `RV-001` (`Critical`) accepted | Route to `rpi-implement` (`Resolve-SquadConnectorHistory.ps1:18-26` + `WriteSquadHandoff.Tests.ps1:1386`) |
| `EV-03` | `RV-002` (`Critical`) accepted | Route to `rpi-implement` (`worker-identity-contract.md`, `consumer-team.1.1.md`, `CONSUMER-GUIDE.md`, and Tier 0 template test) |
| `EV-04` | `RV-003` (`High`) accepted | Route to `rpi-implement` (`New-SquadDispatchPlan.ps1:612-615,764-767` + `ConnectorContract.Tests.ps1`) |
| `EV-05` | `RV-004` (`High`) accepted | Route to `rpi-implement` (`New-SquadDispatchPlan.ps1:783-801` wave partitioning by `isolationKey` / `targetScopes` + `ConnectorContract.Tests.ps1`) |
| `EV-06` | `RV-005` (`High`) accepted | Route to `rpi-implement` (`scripts/plugin-hooks/dispatch-guards.ps1:230-232` `'azure-resource:read'` / `'ado-query:read'` + `Build-SquadPlugin.Tests.ps1`) |
| `EV-07` | `RV-006` (`Medium`) accepted | Route to `rpi-implement` (`worker-identity-contract.md` contract alignment + 11 planned instruction/reference pointers or explicit plan reconciliation) |
| `EV-08` | `OPT-001`..`OPT-004` (`Low`) recorded as optional cleanup | Include opportunistically during the `rpi-implement` remediation pass |
| `EV-09` | Final outcome recorded as `Defects found` (`Incomplete/Fail`); implementation **cannot** proceed to final human validation until `RV-001`..`RV-006` are resolved | Route back to `Squad Implementor` (`rpi-implement`) |
| `EV-10` | Bounded repeat review (`surface` depth) started after `P05` (`P05-T01`..`P05-T06`) under `agent-owned` (`autopilot`, `skipped-auto`) | Active |
| `EV-11` | `RV-001` (`Critical`) verified **Resolved** (`Resolve-SquadConnectorHistory.ps1:18-36`, `WriteSquadHandoff.Tests.ps1:1563-1590`) | Closed (`Resolved`) |
| `EV-12` | `RV-002` (`Critical`) verified **Resolved** (`worker-identity-contract.md:31-67`, `consumer-team.1.1.md:11,36-39`, `CONSUMER-GUIDE.md:308-367`, `Resolve-SquadIdentityBinding.ps1:705-718`, `CoordinatorRuntime.Tests.ps1:2545-2564`) | Closed (`Resolved`) |
| `EV-13` | `RV-003` (`High`) verified **Resolved** (`New-SquadDispatchPlan.ps1:636-688,876-888`, `CoordinatorRuntime.Tests.ps1:2566-2651`) | Closed (`Resolved`) |
| `EV-14` | `RV-004` (`High`) verified **Resolved** (`New-SquadDispatchPlan.ps1:80-148,899-917`, `CoordinatorRuntime.Tests.ps1:2653-2727`) | Closed (`Resolved`) |
| `EV-15` | `RV-005` (`High`) verified **Resolved** (`scripts/plugin-hooks/dispatch-guards.ps1:221-278`, `Resolve-SquadIdentityBinding.ps1:100-112`, `SquadCoordinator.psm1:1066`, `Build-SquadPlugin.Tests.ps1:853-912`) | Closed (`Resolved`) |
| `EV-16` | `RV-006` (`Medium`) verified **Resolved** (`worker-identity-contract.md:27-28,72,105,122-149`, `2026-11-29-entra-agent-id-plan.md:173-348,476-508`, `CoordinatorRuntime.Tests.ps1:2519-2543`) | Closed (`Resolved`) |
| `EV-17` | Repeat review execution `Complete`; overall repeat verdict updated to `Conformant` (`Pass`) with `0` unresolved required findings; ready for final human validation | Proceed to Final Human Validation |

---

<a id="bounded-repeat-review"></a>
## Bounded Repeat Review

* **Repeat Review Stage**: Post-`P05` Remediation Bounded Repeat Review (`surface` depth)
* **Overall Repeat Verdict**: `Pass`
* **Ready for Final Human Validation**: **Yes**
* **Unresolved Required Findings Count**: `0` (all 6 required findings `RV-001` through `RV-006` are `Resolved`)
* **New Directly Induced Required Issues**: `0` (`none`)
* **Compared Remediation Artifacts**:
  * `.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md` (`P05-T01` through `P05-T06`, lines `350-530`)
  * `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` (Phase `P05` remediation log, lines `140-235`)
  * Live workspace files (`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`, `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`, `scripts/plugin-hooks/dispatch-guards.ps1`, `squad-src/.github/skills/squad/references/worker-identity-contract.md`, `docs/templates/connector-example/consumer-team.1.1.md`, `docs/templates/connector-example/CONSUMER-GUIDE.md`, `docs/security/security-model.md`, `squad-src/.github/skills/squad/SECURITY.md`, `tests/tier0/WriteSquadHandoff.Tests.ps1`, `tests/tier0/CoordinatorRuntime.Tests.ps1`, `tests/tier0/Build-SquadPlugin.Tests.ps1`)

### 10.1 Required Findings Resolution Summary (`RV-001`..`RV-006`)

| Finding ID | Initial Severity | Post-`P05` Classification | Implementation & Regression Evidence | Newly Induced Issues |
| --- | --- | --- | --- | --- |
| `RV-001` | Critical | **Resolved** | `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1:18-36` distinguishes `## Connector Bindings` from `## Identity Bindings` by requiring connector-specific columns (`Connector ID`, `Manifest`, `Endpoint Kind`, `Role Mode`) or the absence of identity-specific columns (`Tenant ID`, `Agent Object ID`, `Agent Client ID`, `Endpoint Scope`, `Blueprint ID`, `Agent Blueprint ID`, `Host Adapter`, `Allowed Capabilities`, `Target Scopes`, `Desired RBAC Roles`) before flagging truncated connector tables as `incomplete-binding-columns`. Regression test at `tests/tier0/WriteSquadHandoff.Tests.ps1:1563-1590` passes (`9.84s`). | `none` |
| `RV-002` | Critical | **Resolved** | `docs/templates/connector-example/consumer-team.1.1.md:11,36-39`, `docs/templates/connector-example/CONSUMER-GUIDE.md:308-367`, and `squad-src/.github/skills/squad/references/worker-identity-contract.md:31-67` all use the exact 13-column `## Identity Bindings` header (`Binding ID \| Role \| Member Name \| Endpoint Scope \| Tenant ID \| Agent Object ID \| Agent Client ID \| Blueprint ID \| Cloud \| Host Adapter \| Allowed Capabilities \| Target Scopes \| Desired RBAC Roles`), closed `Host Adapter` values (`custom-adapter`, `maf-broker`, `foundry-agent-id`, `none`), `Identity mode: off` in the top-level `team.md` header, and distinct synthetic v4 UUIDs (`00000000-0000-4000-8000-000000000001` / `00000000-0000-4000-8000-000000000002`). `Resolve-SquadIdentityBinding.ps1:705-718` also exempts all-zero placeholder UUIDs from `shared-principal-violation` when `effectiveMode -cne 'strict'`. Regression test at `tests/tier0/CoordinatorRuntime.Tests.ps1:2545-2564` passes (`339ms`). | `none` |
| `RV-003` | High | **Resolved** | `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:636-688` constructs a clean composite `[pscustomobject]` (`primaryBinding = $primaryId; connectorBinding = $connectorId; connectorBindingId = $connectorId.bindingId; connectorAgentObjectId = $connectorId.agentObjectId`) instead of dictionary-indexing `$primaryId['connectorBinding']` or creating a self-reference cycle. Lines `876-888` guard downstream `dependency-identity-blocked` mutation with `if ($ib -is [Collections.IDictionary]) { ... } else { $ib.status = 'blocked'; $ib.reasonCode = 'dependency-identity-blocked'; ... }`. Regression test at `tests/tier0/CoordinatorRuntime.Tests.ps1:2566-2651` passes (`8.52s`). | `none` |
| `RV-004` | High | **Resolved** | `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:80-148` defines `Test-SquadIdentityWaveConflict` and invokes it during wave construction at lines `908-915`. Parallel-eligible units sharing a non-zero `isolationKey` prefix (`<tenantId>:<agentObjectId>:<bindingId>`), sharing a bound `agentObjectId` / `connectorAgentObjectId` principal, or requesting equal/hierarchically prefix-overlapping external `targetScope` values (`/` or `:`) are partitioned into sequential waves while disjoint scopes remain in Wave 1. Regression test at `tests/tier0/CoordinatorRuntime.Tests.ps1:2653-2727` passes (`9.73s`). | `none` |
| `RV-005` | High | **Resolved** | `scripts/plugin-hooks/dispatch-guards.ps1:221-233` maps `Squad Researcher` Azure resource probes (`$hasAzureQuery`) to `'azure-resource:read'` and Azure DevOps probes (`$hasAdoQuery`) to `'ado-query:read'` (both in `$script:WorkerIdentityClosedCapabilities`), and line `274` maps `Squad Connector` to `RequiredCapabilities = @('connector:invoke')`. `Get-SquadProtectedIdentityRoles` is defined in `Resolve-SquadIdentityBinding.ps1:100-112` and exported in `SquadCoordinator.psm1:1066`. Regression test at `tests/tier0/Build-SquadPlugin.Tests.ps1:853-912` passes (`7.26s`). | `none` |
| `RV-006` | Medium | **Resolved** | `squad-src/.github/skills/squad/references/worker-identity-contract.md` now aligns with the implemented runtime across all 4 drift points: `* **Worker Identity Binding**:` bullet after `#### Consumption` (lines `105, 130`), `autopilotAction = 'halt-and-escalate'` (lines `28, 126`), `hostCapabilities.workerIdentity` (`supported`, `enforcement = 'host-attested'`, `adapter` / `supportedAdapters`, `verifiedTransports`, `tenantId`, `cloud` at lines `27, 122`), and `Get-SquadFederationInitPlan.ps1` / `Initialize-SquadFederation.ps1` / `Initialize-Squad.ps1` (line `72`). Section 7 (`## 7. Cross-Reference & Hot-File Boundary Map`, lines `132-149`) and `2026-11-29-entra-agent-id-plan.md:173-348,476-508` explicitly reconcile the 11 reference/instruction surfaces against the hot-file and prefill budgets (`HotFileBudget.Tests.ps1` passes). Regression test at `tests/tier0/CoordinatorRuntime.Tests.ps1:2519-2543` passes (`229ms`). | `none` |

### 10.2 Detailed Verification of `RV-001`..`RV-006`

1. **`RV-001` — Resolved**:
   * **Implementation verified**: `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1:18-36` defines `$connectorSpecificColumns = @('Connector ID', 'Manifest', 'Endpoint Kind', 'Role Mode')` and `$identitySpecificColumns = @('Tenant ID', 'Agent Object ID', 'Agent Client ID', 'Endpoint Scope', 'Blueprint ID', 'Agent Blueprint ID', 'Host Adapter', 'Allowed Capabilities', 'Target Scopes', 'Desired RBAC Roles')`. `Get-SquadConnectorBindingIdentityModel` selects a candidate table only when `$hasConnectorMarker -and ($hasConnectorSpecific -or -not $hasIdentitySpecific)`.
   * **Regression evidence**: `tests/tier0/WriteSquadHandoff.Tests.ps1:1563-1590` (`allows connector provenance alongside a canonical Identity Bindings table and still rejects truncated Connector Bindings tables (#290 RV-001)`) verifies both that a canonical 13-column `## Identity Bindings` table alongside `## Connector Bindings` succeeds through `Write-SquadHandoff.ps1` and `Measure-SquadLedger.ps1 -Write`, and that a truncated `## Connector Bindings` table still fails closed with `incomplete-binding-columns`.

2. **`RV-002` — Resolved**:
   * **Implementation verified**:
     * `docs/templates/connector-example/consumer-team.1.1.md:11` places `Identity mode: off` in the top-level header above `## Members`, and lines `36-39` use the exact 13-column `## Identity Bindings` table with `Endpoint Scope = connector:research-org` / `connector:implementation-org`, `Host Adapter = custom-adapter`, `Allowed Capabilities = connector:research-org` / `connector:implementation-org`, and distinct synthetic v4 UUIDs (`00000000-0000-4000-8000-000000000001` / `00000000-0000-4000-8000-000000000002` for `Agent Object ID`, `00000000-0000-4000-8000-000000000011` / `00000000-0000-4000-8000-000000000012` for `Agent Client ID`, and `00000000-0000-0000-0000-000000000000` for `Tenant ID` / `Blueprint ID`).
     * `docs/templates/connector-example/CONSUMER-GUIDE.md:308-367` and `squad-src/.github/skills/squad/references/worker-identity-contract.md:31-67` match the exact 13-column schema and closed `Host Adapter` enum (`maf-broker`, `foundry-agent-id`, `custom-adapter`, `none`).
     * `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1:705-718` gates `shared-principal-violation` on `if ($modeInfo.effectiveMode -ceq 'strict' -or $oidKey -ne $zeroUuid)` so all-zero placeholder UUIDs in `off` or `advisory` mode do not false-positive when multiple rows use placeholder UUIDs, while `strict` mode still rejects placeholder UUIDs with `placeholder-uuid-forbidden-in-strict-mode`.
   * **Regression evidence**: `tests/tier0/CoordinatorRuntime.Tests.ps1:2545-2564` (`validates consumer-team.1.1.md through Read-SquadIdentityBindings and Resolve-SquadIdentityBinding (#290 RV-002)`) and `tests/tier0/ConnectorContract.Tests.ps1` (196/196 passing) confirm `consumer-team.1.1.md` parses cleanly with `$idData.valid -eq $true` in `off` mode and blocks with `placeholder-uuid-forbidden-in-strict-mode` under `-RequestedIdentityMode 'strict'`.

3. **`RV-003` — Resolved**:
   * **Implementation verified**: `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:636-688` handles `both` mode in `off`/`advisory` and `strict` modes by constructing a fresh `[pscustomobject]` with `primaryBinding = $primaryId` and `connectorBinding = $connectorId` rather than indexing `$primaryId['connectorBinding']` or mutating `$primaryId` into a cycle. Lines `876-888` check `if ($ib -is [Collections.IDictionary])` before setting `status = 'blocked'` and `reasonCode = 'dependency-identity-blocked'` on downstream units.
   * **Regression evidence**: `tests/tier0/CoordinatorRuntime.Tests.ps1:2566-2651` (`handles both-mode advisory/off identity bindings and downstream dependency-identity-blocked propagation without PSCustomObject indexing errors (#290 RV-003)`) exercises both `advisory`-mode `both` execution and a 3-unit `strict`-mode dependency chain (`u-blocked` → `u-downstream-single` → `u-downstream-both`) and passes.

4. **`RV-004` — Resolved**:
   * **Implementation verified**: `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:80-148` implements `Test-SquadIdentityWaveConflict`, comparing non-zero `isolationKey` values (including the 3-segment `<tenantId>:<agentObjectId>:<bindingId>` prefix), bound `agentObjectId` and `connectorAgentObjectId` principals across `Left` and `Right`, and equal or hierarchical prefix overlaps (`/` or `:`) across external `targetScope` values (`local`, `none`, and `workspace:*` are excluded from external targetScope serialization since write-path overlap handles workspace paths). Wave construction at lines `908-915` calls `Test-SquadIdentityWaveConflict` alongside `Test-SquadPathSetOverlap`.
   * **Regression evidence**: `tests/tier0/CoordinatorRuntime.Tests.ps1:2653-2727` (`partitions parallel-eligible units into sequential waves when they share a bound principal or overlapping external targetScope (#290 RV-004)`) verifies all 3 cases (shared `Agent Object ID` → 2 waves; distinct `Agent Object ID`s with `/resourceGroups/rg-shared` vs `/resourceGroups/rg-shared/providers/.../sa1` → 2 waves; distinct `Agent Object ID`s with `/resourceGroups/rg-a` vs `/resourceGroups/rg-b` → 1 wave).

5. **`RV-005` — Resolved**:
   * **Implementation verified**: `scripts/plugin-hooks/dispatch-guards.ps1:221-233` builds `$resReqCaps` using canonical capability tokens `'azure-resource:read'` (when `$hasAzureQuery`) and `'ado-query:read'` (when `$hasAdoQuery`), and line `274` sets `RequiredCapabilities = @('connector:invoke')` for `Squad Connector`. `Get-SquadProtectedIdentityRoles` is defined in `Resolve-SquadIdentityBinding.ps1:100-112` and exported in `SquadCoordinator.psm1:1066`.
   * **Regression evidence**: `tests/tier0/Build-SquadPlugin.Tests.ps1:853-912` (`enforces Identity mode: strict when Model routing is off, blocks forged prompt markers, and blocks Researcher cloud fallback (#290)`) verifies that in `Identity mode: strict` with `hostCapabilities.workerIdentity.supported = $true`, a bound `Squad Researcher` with `azure-resource:read, ado-query:read` is allowed (`permissionDecision = 'allow'`), a bound `Squad Connector` with `connector:sec-bind` is allowed (`permissionDecision = 'allow'`), and downgrading either binding to `local-only` fails closed (`permissionDecision = 'deny'`, `capability-not-allowed-for-worker`).

6. **`RV-006` — Resolved**:
   * **Implementation verified**: `squad-src/.github/skills/squad/references/worker-identity-contract.md` now matches the implemented scripts on all 4 contract points (`* **Worker Identity Binding**:` after `#### Consumption` at lines `105, 130`; `autopilotAction = 'halt-and-escalate'` at lines `28, 126`; `hostCapabilities.workerIdentity` at lines `27, 122`; and `Get-SquadFederationInitPlan.ps1` / `Initialize-SquadFederation.ps1` / `Initialize-Squad.ps1` at line `72`) and stays under the `12,288`-byte reference budget (`11,834` UTF-8 bytes). Section 7 (`lines 132-149`) and `2026-11-29-entra-agent-id-plan.md` (`lines 173-348, 476-508`) document the hot-file and prefill budget trade-off for the 11 reference/instruction surfaces.
   * **Regression evidence**: `tests/tier0/CoordinatorRuntime.Tests.ps1:2519-2543` and `tests/tier0/HotFileBudget.Tests.ps1` (87/87 passing) confirm contract/field alignment and zero hot-file budget regressions.

### 10.3 Status of Optional Observations (`OPT-001`..`OPT-004`)

* **`OPT-001` (Trailing blank lines at EOF / `git diff --check`)**: **Resolved** — `git --no-pager diff --check` exits `0` with zero whitespace or EOF warnings across the entire working tree. (In addition, the `P05-T05` optional items from `changes.md` — `Get-SquadProtectedIdentityRoles` helper in `Resolve-SquadIdentityBinding.ps1:100-112`, `Squad Connector` capability check in `dispatch-guards.ps1:274`, and `Audit Attribution Matrix` in `docs/security/security-model.md:191-202` and `squad-src/.github/skills/squad/SECURITY.md:45-58` — are all implemented and verified.)
* **`OPT-002`..`OPT-004` (`ConvertTo-Json -Depth` in `ConnectorDispatch.Tests.ps1`, `translate="no"` spans in `docs/fr/usage.html`, and alternate `endpointScope` inference in `dispatch-guards.ps1`)**: **Unchanged / Non-blocking Optional** — As stated in the initial review and repeat-review instructions, these low-severity polish observations are not acceptance blockers.

### 10.4 Validation Suites Executed in Repeat Review

| Check / Suite | Scope Covered | Result |
| --- | --- | --- |
| `git --no-pager diff --check` | Working tree whitespace / EOF integrity (`OPT-001`) | **Pass** (`exit code 0`, 0 errors) |
| `tests/tier0/WriteSquadHandoff.Tests.ps1` (focused connector provenance + `#290 RV-001`) | `RV-001` (`Resolve-SquadConnectorHistory.ps1` coexistence of `## Identity Bindings` + `## Connector Bindings` and truncated connector table rejection) | **Pass** (`3 passed, 0 failed`) |
| `tests/tier0/CoordinatorRuntime.Tests.ps1` (focused `#290` + `RV-002`..`RV-004`, `RV-006`) | `RV-002`, `RV-003`, `RV-004`, `RV-006`, offline worker identity binding resolution, strict dispatch plan, federation floor propagation | **Pass** (`7 passed, 0 failed`) |
| `tests/tier0/Build-SquadPlugin.Tests.ps1` (focused `#290` + `RV-005` + hook export) | `RV-005` (`dispatch-guards.ps1` canonical `azure-resource:read` / `ado-query:read` / `connector:invoke` tokens, strict mode when routing is off, forged prompt marker denial, impactful-action gate) | **Pass** (`3 passed, 0 failed`) |
| `tests/tier0/ConnectorContract.Tests.ps1` (full container) | `CONN-01`..`CONN-12`, `consumer-team.1.1.md`, `CONSUMER-GUIDE.md`, `connector-contract.md` (`RV-002`) | **Pass** (`196 passed, 0 failed`) |
| `tests/tier0/ConnectorDispatch.Tests.ps1` (full container) | `CONN-08/28/30` connector lifecycle, strict v1.0 rejection, resume identity hash pinning, self-asserted identity field refusal | **Pass** (`14 passed, 0 failed`) |
| `tests/tier0/HotFileBudget.Tests.ps1` (full container) | Hot-file byte budgets and universal ordinary path ceiling (`NFR-002`, `RV-006`) | **Pass** (`87 passed, 0 failed`) |
| `tests/tier0/PromoteSquadFederation.Tests.ps1` (focused `#290` test) | Member-local `## Identity Bindings` preservation and strict federation expansion | **Pass** (`1 passed, 0 failed`) |
| `tests/tier0/ConnectorRoleModes.Tests.ps1`, `GetSquadDispatchBrief.Tests.ps1`, `ResponsibleUse.Tests.ps1`, `Manifest.Tests.ps1`, `Packaging.Tests.ps1`, `PrValidation.Tests.ps1` | Full containers covering connector role modes, dispatch brief identity projection, responsible use, manifest, packaging, and PR validation | **Pass** (`326 passed, 0 failed, 6 skipped`) |
| `Invoke-ScriptAnalyzer` (`PSScriptAnalyzerSettings.psd1`) | All `P05` modified PowerShell scripts and test files (`Error` and security rules) | **Pass** (`0 errors, 0 security-rule findings`) |
| Tier 1 (`tests/tier1/SquadArtifacts.Tests.ps1`) reassessment | Non-regression check against the 5 pre-existing Tier 1 failures | **Verified unrelated** — `P05` touched no external skill pins or PP/M365 agent fixtures; the 5 Tier 1 failures remain pre-existing upstream pin drift unrelated to `#290`. |
