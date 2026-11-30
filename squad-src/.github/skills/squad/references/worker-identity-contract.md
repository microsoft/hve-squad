---
name: squad-worker-identity-contract
description: "Opt-in worker-level Microsoft Entra Agent ID contract, capability taxonomy, strict fail-closed semantics, and four-surface audit attribution matrix."
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "1.0"
  last_updated: "2026-11-29"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Worker-Level Microsoft Entra Agent ID Contract

This reference defines the opt-in worker identity contract for HVE Squad. It separates **declarative repository configuration** in `team.md` from **runtime host/broker identity enforcement** so that squads can bind distinct Microsoft Entra Agent IDs per worker, enforce least-privilege capability boundaries in `strict` mode, and record honest audit provenance without claiming that Markdown files mint tokens or enforce cloud RBAC.

## 1. Identity Modes (`team.md`)

A squad or federated member `team.md` may declare an optional top-level scalar above the roster table:

```markdown
Identity mode: off | advisory | strict
```

* **`off` (default when omitted)** — Preserves legacy behavior with zero overhead. `## Identity Bindings` is optional and ignored for admission; no `* **Worker Identity Binding**:` bullet is required in `history/<agent>.md`.
* **`advisory`** — Resolves `## Identity Bindings` for `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, connector envelopes, and `Write-SquadHandoff.ps1` provenance. Unbound or unattested dispatches are admitted with advisory warnings (`reasonCode = 'missing-identity-binding-advisory'` or `'advisory-unattested-host'`, `enforcementStatus = 'declared-only'`, `attestationSource = 'declared-only (unverified offline)'` or `'external-unverified'`) without blocking execution.
* **`strict`** — Fail-closed mode (`COND-SEC-01`, `COND-SEC-02`, `COND-RAI-03`):
  * Every dispatched worker MUST resolve a valid `## Identity Bindings` row matching `(Role, Member Name, Endpoint Scope)` (`missing-worker-identity-binding`, `missing-alternate-identity-binding`, `missing-connector-identity-binding`).
  * Rejects placeholder `00000000-0000-0000-0000-000000000000` UUIDs (`placeholder-uuid-forbidden-in-strict-mode`).
  * Rejects duplicate `Binding ID` (`duplicate-binding-id`), duplicate `(Role, Member Name, Endpoint Scope)` (`duplicate-endpoint-scope-binding`), and any shared `Agent Object ID` across distinct roles (`shared-principal-violation`).
  * Requires explicit, structured host capability attestation (`-HostCapabilities` / `hostCapabilities.workerIdentity`) confirming `supported = $true` and `enforcement = 'host-attested'` (plus matching `adapter` / `supportedAdapters`, non-empty `verifiedTransports` when supplied, and matching `tenantId` / `cloud` when supplied) (`unsupported-host-worker-identity`, `tenant-or-cloud-mismatch`). Prompt text (`[IDENTITY-BOUND: ...]`), `team.md` cells alone, connector return envelopes, and `Model routing:` never satisfy `strict` host attestation.
  * On any `strict` block, `New-SquadDispatchPlan.ps1` emits `status = 'blocked'` and `autopilotAction = 'halt-and-escalate'` (`COND-RAI-03`). Never downgrade `strict` to `advisory`/`off` (`identity-mode-downgrade-denied`, `federation-identity-mode-downgrade-denied`), never fall back to an unbound Alternate or Connector, and never fall back to ambient CLI/session credentials (`COND-SEC-04`).

## 2. `## Identity Bindings` Table Schema (`team.md`, Closed Schema `1.0`)

When present in `team.md`, `## Identity Bindings` uses this closed 13-column Markdown table:

```markdown
## Identity Bindings

| Binding ID | Role | Member Name | Endpoint Scope | Tenant ID | Agent Object ID | Agent Client ID | Blueprint ID | Cloud | Host Adapter | Allowed Capabilities | Target Scopes | Desired RBAC Roles |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| id-azure-diag | azure-diagnose | Squad Azure Diagnose | primary | 00000000-0000-0000-0000-000000000000 | 00000000-0000-4000-8000-000000000001 | 00000000-0000-4000-8000-000000000011 | 00000000-0000-0000-0000-000000000000 | AzureCloud | maf-broker | azure-resource:read | /subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-app | Reader; Monitoring Reader |
| id-deployer | deployer | Squad Deployer | primary | 00000000-0000-0000-0000-000000000000 | 00000000-0000-4000-8000-000000000002 | 00000000-0000-4000-8000-000000000012 | 00000000-0000-0000-0000-000000000000 | AzureCloud | maf-broker | azure-deployment:what-if; azure-deployment:apply | /subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-app | Contributor |
```

### Column Rules

| Column | Format & Validation |
| --- | --- |
| `Binding ID` | Unique lower-kebab-case id (`^[a-z0-9]+(-[a-z0-9]+)*$`) within the squad root (`duplicate-binding-id`, `invalid-binding-id`). |
| `Role` | Canonical role slug from `team.md`. Governance-only roles (`coordinator`, `federation-coordinator`, `scribe`, `council`) are forbidden from holding non-`none`/`local-only` external capabilities or target scopes (`governance-role-external-capability-denied`). |
| `Member Name` | Exact `Name` / `Member Name` from `team.md`. |
| `Endpoint Scope` | Closed syntax: `primary`, `alternate:<agent-name>`, or `connector:<binding-id>`. Selecting an `Alternate` agent or a connector endpoint never inherits the `primary` binding (`missing-alternate-identity-binding` / `missing-connector-identity-binding`). |
| `Tenant ID` | Canonical UUID (`^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$`). All-zero UUID (`00000000-0000-0000-0000-000000000000`) is permitted in `off` and `advisory` documentation/template examples (`COND-RAI-05`) and rejected in `strict` mode (`placeholder-uuid-forbidden-in-strict-mode`). |
| `Agent Object ID` | Canonical UUID — directory service principal `objectId` used for Azure RBAC `principalId` assignments. Must be distinct across roles (`shared-principal-violation`); `deployer` must never share an `Agent Object ID` with read-only (`azure-architect`, `azure-diagnose`, `asbuilt-author`, `cost-manager`) or non-Azure (`backlog-executor`, `iac-author`, `developer`, `researcher`, `lead`, `tester`) roles (`shared-principal-violation`). Multi-row examples must assign distinct synthetic UUIDs per row. |
| `Agent Client ID` | Canonical UUID or `none`/`-`/`—` — application/agent `clientId` used for OAuth app-only token acquisition. |
| `Blueprint ID` | Optional UUID, identifier (`^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$`), or `—` / `-` / `none` for the Microsoft Entra Agent Blueprint. |
| `Cloud` | Closed set: `AzureCloud`, `AzureUSGovernment`, `AzureChinaCloud`, or `none`. |
| `Host Adapter` | Closed set: `maf-broker`, `foundry-agent-id`, `custom-adapter`, or `none`. |
| `Allowed Capabilities` | Semicolon- or comma-separated closed tokens from §3 (`none`, `local-only`, `local-workspace`, `azure-resource:read`, `azure-deployment:what-if`, `azure-deployment:apply`, `tracker-write:ado`, `tracker-write:github`, `tracker-write:jira`, `ado-query:read`, `cost-management:read`, `connector:invoke`, `connector:<binding-id>`). |
| `Target Scopes` | Semicolon- or comma-separated ARM scope prefixes (`/providers/Microsoft.Management/managementGroups/...`, `/subscriptions/<uuid>`, `/subscriptions/<uuid>/resourceGroups/<name>`), tracker project URIs (`ado:...`, `github:...`, `jira:...`), `workspace:...`, `local`, or `none`. |
| `Desired RBAC Roles` | Reviewable least-privilege intent (such as `Reader`, `Monitoring Reader`, `Contributor`, `Cost Management Reader`, or `none`) — explicitly labeled as operator intent, never live Azure RBAC grants. |

### Resolution Precedence & Member-Local Scope

1. **Endpoint specificity (`FR-006`)**: Each endpoint type (`primary`, `alternate:<agent-name>`, `connector:<binding-id>`) resolves only an explicit row matching `(Role, Member Name, Endpoint Scope)`. Neither `Alternate` agents nor `replace`/`add`/`both` connectors ever inherit a `primary` row's identity.
2. **Member-local federation boundary (`FR-009`)**: `Identity mode` and `## Identity Bindings` live exclusively in each squad or federated member's own `team.md`. Federation root `federation.md`, `meta-routing.md`, and root `state.json` never define or inherit cross-member `Identity Bindings`; `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, `Initialize-Squad.ps1`, and `Promote-SquadFederation.ps1` preserve member-local bindings and enforce `effectiveMode = max(declaredMode, requestedIdentityMode)` (`federation-identity-mode-downgrade-denied`).
3. **No credential material (`NFR-002`, `COND-RAI-05`)**: Never place JWTs (`eyJ...`), bearer tokens, `client_secret`, `AZURE_CLIENT_SECRET`, private keys, `AccountKey=`, `SharedAccessSignature`, or `sig=` query parameters in `team.md`, connector envelopes, `state.json`, or `history/` (`secret-material-rejected`). Use synthetic placeholder UUIDs (`00000000-0000-0000-0000-000000000000`) for `Tenant ID` / `Blueprint ID` and distinct synthetic UUIDs (`00000000-0000-4000-8000-000000000001`, etc.) for per-worker `Agent Object ID` / `Agent Client ID` in committed documentation and templates.

## 3. Capability Taxonomy & Least-Privilege Role Defaults

| Token | Meaning | Typical Roles & Default RBAC Intent |
| --- | --- | --- |
| `none`, `local-only`, `local-workspace` | Repository-local file reads/writes and offline scripts only; no external Azure ARM, cost actuals, or tracker writes. | `lead`, `challenger`, `implementor`/`developer`, `reviewer`/`tester`, `scribe`, `iac-author`, `researcher`, `cost-manager` (public Retail Prices only), `modernization-planner`, `technical-writer`, `prompt-engineer`, `data-scientist`, `observability-planner`, `performance-planner`, `risk-manager`, `vulnerability-manager`, `doctor`, `document`, `governance-report` (`Desired RBAC Roles: none`) |
| `azure-resource:read` | Read-only Azure control-plane and diagnostic inspection via worker-bound MCP/broker. | `azure-architect`, `azure-diagnose`, `asbuilt-author`, `sql-migration-advisor` (`Desired RBAC Roles: Reader` / `Monitoring Reader`) |
| `azure-deployment:what-if` | Azure ARM dry-run preview (`what-if`) or Terraform `plan`. Requires ARM `deployments/whatIf/action` and `deployments/write` in target scope (§5). | `deployer` preview (`Desired RBAC Roles: Contributor` or custom what-if role, bounded by host/broker capability split) |
| `azure-deployment:apply` | Live Azure deployment or mutation behind the mandatory human **Impactful-Action Gate**. | `deployer` apply (gated behind human approval) |
| `cost-management:read` | Authenticated Azure Cost Management actuals/forecasts query. | `cost-manager` when querying tenant cost actuals (`Desired RBAC Roles: Cost Management Reader`) |
| `ado-query:read` | Authenticated Azure DevOps work-item/wiql read queries. | `backlog-executor`, `functional-planner` (`Desired RBAC Roles: none` in Azure ARM) |
| `tracker-write:ado`, `tracker-write:github`, `tracker-write:jira` | Live backlog creation/mutation behind the mandatory human **Tracker-Write Gate** and **Impactful-Action Gate**. | `backlog-executor`, `ado-backlog-executor`, `github-backlog-executor`, `jira-backlog-executor` (`Desired RBAC Roles: none` in Azure ARM) |
| `connector:invoke`, `connector:<binding-id>` | Invocation of an external connector binding (`Endpoint Scope = connector:<binding-id>`). | `Squad Connector` (`replace`, `add`, or `both` bindings; `Desired RBAC Roles: none`) |

### Prohibition of Indirect Fallbacks in `strict` Mode (`COND-SEC-04`)

When `Identity mode: strict` is active and a role's primary MCP server or identity binding is missing, denied, or lacks host capability attestation:

* **No Researcher delegation bypass**: Roles such as `Squad Cost Manager` or `Squad Modernization Planner` MUST NOT delegate blocked external queries to `Squad Researcher` unless `Squad Researcher` itself holds an attested, non-shared identity binding authorizing that external capability.
* **No ambient CLI/SDK/SQL fallback**: Roles such as `Squad Azure Diagnose`, `Squad Deployer`, `Squad SQL Migration Advisor`, `Squad Backlog Executor`, `Squad M365 Agent Architect/Integrator`, and `Squad Power Platform Architect/Connector` MUST NOT fall back to ambient `az`, `gh`, `SqlPackage`, `Invoke-Sqlcmd`, `Pac`, or REST calls under the operator's interactive login.
* **No unbound Alternate or Connector fallback**: Neither `New-SquadDispatchPlan.ps1` nor the coordinator may substitute an Alternate agent or Connector that lacks its own verified distinct identity binding (`missing-alternate-identity-binding`, `missing-connector-identity-binding`).

## 4. Orthogonality to Model Routing, Retry Pinning, and Human Gates

* **Model routing vs. Identity mode (`COND-RAI-02`)**: `Model routing:` (`off`, `ranked`, `manual`, `economy`) selects which language model executes a turn; `Identity mode:` (`off`, `advisory`, `strict`) governs worker principal attribution and capability boundaries. Neither substitutes for the other. In `strict` mode, `dispatch-guards.ps1` and `New-SquadDispatchPlan.ps1` enforce identity bindings even when `Model routing:` is `off` (`COND-SEC-01`).
* **Retry and remediation identity pinning (`FR-007`, `COND-SEC-05`)**: Across retries, autonomous-loop cycles, intake remediation, and connector `resume` (`Invoke-SquadConnectorDispatch.ps1`), the worker's resolved `bindingId` and canonical SHA-256 `identityHash` (`$identity.workerIdentity`) are pinned. Changing the bound principal mid-retry or before resuming an `awaiting` connector envelope fails closed (`identity-rebind-on-retry-denied`, `changed-dispatch-identity`). Result envelopes may never self-assert identity fields (`self-asserted-identity-field-refused`).
* **Parallel wave principal & target-scope isolation (`FR-007`)**: During wave construction in `New-SquadDispatchPlan.ps1`, candidate parallel units that share the same non-zero `(tenantId, agentObjectId)` principal, share the same `isolationKey`, or target equal/hierarchically overlapping external `targetScope` prefixes are deterministically partitioned into sequential waves (`Test-SquadIdentityWaveConflict`) while preserving `isolationKey = '<tenantId>:<agentObjectId>:<bindingId>:<unitId>'` on each unit.
* **Connector `replace` / `add` / `both` modes (`COND-SEC-05`)**:
  * Connector manifest `schemaVersion: "1.0"` is rejected in `strict` mode (`v10-unsupported-in-strict-identity-mode`).
  * `replace` and `add` require a valid binding for `Endpoint Scope = connector:<binding-id>`.
  * `both` mode resolves both the internal specialist (`Endpoint Scope = primary` or `alternate:<agent-name>`) and the external connector (`Endpoint Scope = connector:<binding-id>`); when both are bound (and always in `strict` mode), the internal binding and the connector binding MUST have distinct `Agent Object ID` principals (`distinct-both-identities-required` / `both-mode-shared-principal-denied`).
  * Connector attestation is recorded as `external-unverified` unless an external host runtime independently attests brokered identity.
* **Human gates remain unconditional (`COND-RAI-02`)**: A valid `## Identity Bindings` row, `Blueprint ID`, or `host-attested` enforcement status NEVER waives the **Impactful-Action Gate**, **Tracker-Write Gate**, **Intake Gate**, **Risk Gate**, `confirm`-tier pack skill confirmation, or final validation.

## 5. ARM `what-if` RBAC Note & Four-Surface Audit Attribution Matrix (`COND-RAI-05`)

* **ARM `what-if` RBAC requirement**: Azure Resource Manager `what-if` (`az deployment group/sub/mg/tenant what-if`, `New-Az*Deployment -WhatIf`) executes server-side template expansion and state comparison against Azure Resource Manager. It requires live control-plane read plus `Microsoft.Resources/deployments/whatIf/action` permissions in the target scope. Dry-run preview avoids live resource mutation, but it does **not** eliminate live Azure authentication or read-surface RBAC exposure.
* **Four-Surface Audit Attribution Matrix**:

| Audit Surface | Artifact / Log Location | Source of Truth | What It Proves |
| --- | --- | --- | --- |
| **1. Local Squad State** | `history/<agent>.md` (`* **Worker Identity Binding**:` bullet after `#### Consumption`), `decisions.md`, `state.json` | HVE Squad (`Write-SquadHandoff.ps1`, `New-SquadDispatchPlan.ps1`) | Which `bindingId`, `tenantId`, `agentObjectId`, `agentClientId`, `endpointScope`, `hostAdapter`, and `enforcementStatus` (`declared-only`, `host-attested`, `external-unverified`) the squad resolved locally. Never exported to `notifications.md` or external trackers (`COND-RAI-04`). |
| **2. Host / Broker Session Logs** | Copilot host / MCP runtime logs outside repository state | Host runtime (`runSubagent` / `task` / MCP broker) | Whether the host runtime isolated worker credentials or injected a brokered token. HVE Squad consumes `hostCapabilities.workerIdentity` flags only when explicitly supplied; it never fabricates host logs. |
| **3. Microsoft Entra Sign-In & Audit Logs** | Microsoft Entra ID (`servicePrincipalSignInLogs`, `auditLogs`, Agent ID activity) | Microsoft Entra tenant | Which Entra Agent ID / service principal authenticated and acquired tokens against cloud APIs. |
| **4. Target Resource Audit Logs** | Azure Activity Log, Azure Resource Diagnostic Logs, GitHub / Azure DevOps / Jira audit logs | Target cloud or tracker control/data plane | Which principal performed each read, `what-if`, deployment, SQL query, or backlog write on the target resource. |

## 6. Script Interfaces, Output Shapes & Reason Codes

* **`Resolve-SquadIdentityBinding.ps1`**:
  * `Get-SquadIdentityMode` returns `declaredMode`, `requestedMode`, `effectiveMode`, `hasIdentityTable`, `tableCount`, `valid`, `reasonCode`, and `reason`.
  * `Read-SquadIdentityBindings` returns `identityMode`, `declaredMode`, `requestedMode`, `hasIdentityTable`, `tableCount`, `valid`, `bindings`, `errors`, `warnings`, `reasonCode`, and `reason`.
  * `Resolve-SquadIdentityBinding` accepts `-SquadRoot`, `-TeamPath`, `-TeamMarkdown`, `-Role`, `-MemberName`, `-EndpointScope`, `-RequiredCapabilities`, `-TargetScope`, `-HostCapabilities`, `-RequestedIdentityMode`, `-UnitId`, `-PreviousIdentityBindingId`, and `-PreviousIdentityHash`, returning `identityMode`, `status` (`not-applicable`, `unbound`, `bound`, `blocked`), `admitted`, `enforcementStatus` (`disabled`, `declared-only`, `caller-attested`, `host-attested`, `external-unverified`, `blocked`), `attestationSource`, `bindingId`, `role`, `memberName`, `endpointScope`, `tenantId`, `agentObjectId`, `agentClientId`, `blueprintId`, `cloud`, `hostAdapter`, `allowedCapabilities`, `targetScopes`, `desiredRbacRoles`, `requiredCapabilities`, `targetScope`, `identityHash`, `isolationKey`, `fallbackAllowed`, `warnings`, `binding`, `reasonCode`, and `reason`.
  * `hostCapabilities.workerIdentity` accepts `supported` (`[bool]`), `enforcement` (`'host-attested'` or `'declared-only'`), `adapter` / `supportedAdapters` (`maf-broker`, `foundry-agent-id`, `custom-adapter`), optional `verifiedTransports`, `tenantId`, and `cloud`.
* **`New-SquadDispatchPlan.ps1` & `Get-SquadDispatchBrief.ps1`**:
  * `Get-SquadDispatchBrief.ps1` returns top-level `identityMode` (`declaredMode`, `requestedMode`, `effectiveMode`, `hasIdentityTable`, `valid`, `reasonCode`, `reason`) and per-member `identityBinding`.
  * `New-SquadDispatchPlan.ps1` emits top-level `identityMode` and per-unit `identityMode`, `identityAdmission`, `identityReasonCode`, `identityReason`, `isolationKey`, and `endpoint.identityBinding` (including `primaryBinding` and `connectorBinding` on `both` units). When any unit is blocked by identity validation, the plan sets `status = 'blocked'` and `autopilotAction = 'halt-and-escalate'`.
* **Connector & Handoff Provenance (`Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`)**:
  * Connector request envelopes carry `$identity.workerIdentity = { bindingId, tenantId, agentObjectId, agentClientId, endpointScope, hostAdapter, identityHash }` when bound, and `Invoke-SquadConnectorDispatch.ps1` persists `identityHash` and `workerIdentity` in `dropPath/.squad-connector/<taskId>.state.json`.
  * `Write-SquadHandoff.ps1` validates `historyRecords[i].identityAttribution = { bindingId, tenantId, agentObjectId, agentClientId, endpointScope, hostAdapter, enforcementStatus }` (`enforcementStatus` in `declared-only`, `caller-attested`, `host-attested`, `external-unverified`; optional in `off` and `advisory` modes, required when declared effective `Identity mode` is `strict`) against `team.md` and renders `* **Worker Identity Binding**: binding=<bindingId>; tenant=<tenantId>; object=<agentObjectId>; client=<agentClientId>; scope=<endpointScope>; adapter=<hostAdapter>; enforcement=<enforcementStatus> (<provenanceNote>)` immediately after the unchanged 10-field `#### Consumption` JSON block while keeping `state.json` (`1.4`) unchanged.

## 7. Cross-Reference & Hot-File Boundary Map

To keep always-loaded coordinator/Scribe/federation hot files and prefill baselines (`tests/tier0/baselines/hot-file-v0.18.1.json`, `tests/tier0/baselines/prefill-baseline.json`, `HotFileBudget.Tests.ps1`, `Performance.Tests.ps1`, and `ScribeInitConvergence.Tests.ps1`) strictly within their byte and schema budgets on default `Identity mode: off` runs, the 11 runtime, Scribe, and federation reference surfaces delegate worker-identity rules to this cold-loaded contract (indexed in `SKILL.md` and `entry-schemas.md`) and its deterministic PowerShell scripts:

| Planned Surface | Delegated Script / Cold Contract Authority | How Worker Identity Is Enforced Without Hot-File Bloat |
| --- | --- | --- |
| `coordinator-runtime.md` | `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `squad-routing.instructions.md` | `New-SquadDispatchPlan.ps1` evaluates `Identity mode`, `## Identity Bindings`, `Endpoint Scope`, `HostCapabilities`, and wave conflicts (`Test-SquadIdentityWaveConflict`) during step 2b. |
| `operating-procedure.md` | `New-SquadDispatchPlan.ps1`, `Resolve-SquadIdentityBinding.ps1`, `squad-routing.instructions.md` | Step 2b dispatch planning enforces `primary`, `alternate:<agent-name>`, and `connector:<binding-id>` resolution, `both`-mode dual principals, and retry `identityHash` invariance. |
| `gates-and-modes.md` | `New-SquadDispatchPlan.ps1`, `scripts/plugin-hooks/dispatch-guards.ps1`, `squad-autopilot.instructions.md` | `strict` blocks emit `status = 'blocked'` and `autopilotAction = 'halt-and-escalate'` while preserving the Impactful-Action, Tracker-Write, Intake, and Risk gates. |
| `seed-templates.md` | `Initialize-Squad.ps1` (`-IdentityMode`, `-SeedIdentityBindingsTemplate`), `worker-identity-contract.md` §2 | Keeps the default `team.md` seed byte-lean for `Identity mode: off` and preserving `ScribeInitConvergence.Tests.ps1` table-header invariants while `Initialize-Squad.ps1` seeds `Identity mode` and the 13-column `## Identity Bindings` table on opt-in. |
| `scribe-init.md` | `Initialize-Squad.ps1`, `Resolve-SquadIdentityBinding.ps1` | Validates `Identity mode` and opt-in `## Identity Bindings` during cold initialization/refresh while keeping `state.json` at schema `1.4`. |
| `scribe-cold-init-and-seeding.md` | `Initialize-Squad.ps1`, `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1` | Preserves existing `Identity mode` and `## Identity Bindings` sections across roster refreshes and member initialization. |
| `scribe-procedure.md` | `Write-SquadHandoff.ps1`, `entry-schemas.md` | `Write-SquadHandoff.ps1` validates `identityAttribution` against `team.md`, rejects secret material, and renders `* **Worker Identity Binding**:` after `#### Consumption`. |
| `scribe-payload-template.md` | `Write-SquadHandoff.ps1`, `entry-schemas.md` | `historyRecords[i].identityAttribution` is an optional closed object validated by `Write-SquadHandoff.ps1` when `Identity mode` is `advisory` or `strict`. |
| `economy-scribe.md` | `Write-SquadHandoff.ps1` | Economy-mode script handoffs call `Write-SquadHandoff.ps1`, which enforces the identical `identityAttribution` validation and post-Consumption rendering without growing the 3 KB `economy-scribe.md` contract. |
| `federation.md` | `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, `Promote-SquadFederation.ps1`, `squad-federation.instructions.md` | Keeps `## Identity Bindings` strictly member-local, forbids root-to-member principal inheritance, and enforces `effectiveMode = max(declaredMode, requestedIdentityMode)`. |
| `federation-runtime.md` | `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, `New-SquadDispatchPlan.ps1`, `squad-federation-autopilot.instructions.md` | Threads `requestedIdentityMode` to targeted sub-squads, halts only blocked sub-squads in federation autopilot, and keeps `notifications.md` free of tenant/object/client identifiers. |
