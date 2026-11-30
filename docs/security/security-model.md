---
title: Security model registry
description: Index of scoped STRIDE models for shipped HVE Squad skill scripts.
ms.date: 2026-10-28
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

## Scope

This registry indexes the available per-skill STRIDE models. It does not claim
a completed repository-wide threat assessment. The repository's supported
versions, reporting process, and broader scope remain in the
[security policy](../../SECURITY.md).

## Skill Security Models

| Skill | Model | Classification | Current scope |
|---|---|---|---|
| squad | [Squad Skill Security Model](../../squad-src/.github/skills/squad/SECURITY.md) | Required: parses separately controlled connector results, local input files, lifecycle/roster/verdict plans, host usage logs, and persisted exact-session snapshots | Persisted work-role defaults, protected coordinators/Scribe, host-bounded actual-unit model routing, opt-in per-worker Microsoft Entra Agent ID binding resolution (`off`, `advisory`, `strict`) with `Primary`/`Alternate`/connector specificity and retry hash pinning (`#290`), hash-bound verdict/roster/federation transactions, cumulative exact per-role native token/credit accounting with unique APM/plugin agent-name canonicalization, digest-bound legacy empty-coverage migration, promotion journal preservation, bounded active-tail bootstrap and completed-session refresh, history-prefix and identity deduplication, file exchange, persistence, and confirmed script-only Doctor rate repairs |

Doctor adds confirmed, shared-lock rate repairs with content-addressed backups
and rechecks; unsupported repairs stay blocked. Its host dispatchable-agent
inventory is caller-supplied, not proof that an agent or hook actually executed.

Primary residual gaps are unauthenticated file-drop producers, consumer-owned
runner/replay lifecycle, host-dependent worktree isolation, and filesystem/content
checks that are not performed by the stateless envelope validator alone.
Model-routing preparation applies the existing hash-bound writer transaction;
native dispatch still depends on host capabilities and coordinator compliance.
Plugin guards compare active cells and enforce `Identity mode: strict` against
top-level hook capability inputs (`$hook['hostCapabilities']` / `hostCapabilities.workerIdentity`),
but cannot enforce an unpersisted routing intent or provision cloud identities.
Curated benchmark verification metadata is also an operator-controlled,
unsigned record, not authenticated proof of a measurement or future task quality.
Consult the model's gap register before deploying an unattended integration.

## Worker-Level Identity & Capability Boundary (`#290`)

See [`worker-identity-contract.md`](../../squad-src/.github/skills/squad/references/worker-identity-contract.md) and [`Resolve-SquadIdentityBinding.ps1`](../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1) for the normative schema and offline resolver.

### Repository-Owned vs. Host/Tenant-Owned Split

| Layer | Enforced by HVE Squad in this repository | Owned by external host/broker and Microsoft Entra / Azure tenant admin |
|---|---|---|
| **Identity declaration & validation** | Validates top-level `Identity mode: off\|advisory\|strict` and the closed 13-column `## Identity Bindings` table in `team.md` (`Binding ID`, `Role`, `Member Name`, `Endpoint Scope`, `Tenant ID`, `Agent Object ID`, `Agent Client ID`, `Blueprint ID`, `Cloud`, `Host Adapter`, `Allowed Capabilities`, `Target Scopes`, `Desired RBAC Roles`); rejects embedded secrets, tokens, JWTs (`eyJ...`), connection strings, and private keys (`secret-material-rejected`); rejects synthetic all-zero UUIDs (`00000000-0000-0000-0000-000000000000`) in `strict` mode (`placeholder-uuid-forbidden-in-strict-mode`). | Provisions Microsoft Entra Agent ID Blueprints, child Agent Identities (`Agent Object ID`, `Agent Client ID`), and only where human mailbox/calendar APIs require one, Agent Users (`user-obo`). |
| **Dispatch & capability boundary** | Enforces exact `Primary` (`primary`), `Alternate` (`alternate:<agent-name>`), and connector (`connector:<binding-id>`) `Endpoint Scope` specificity (`missing-worker-identity-binding`, `missing-alternate-identity-binding`, `missing-connector-identity-binding`); evaluates both internal and external bindings independently in `Role Mode = both` (`distinct-both-identities-required` / `both-mode-shared-principal-denied`); tags dispatch units with `isolationKey = '<tenantId>:<agentObjectId>:<bindingId>:<unitId>'`; fails closed in `strict` mode when a protected capability lacks a host-attested worker-bound adapter (`unsupported-host-worker-identity`, `autopilotAction: 'halt-and-escalate'`); blocks fallback to ambient user `az login` or shared `Squad Researcher` credentials (`no-shared-principal-fallback`). | Acquires tokens via Federated Identity Credentials (`fic-workload-identity`) or Managed Identity (`managed-identity`), brokers per-worker credentials through supported host adapters (`maf-broker`, `foundry-agent-id`, `custom-adapter`), and enforces network/process isolation. |
| **Connector transport & resume integrity** | Rejects legacy Contract `1.0` manifests in `strict` mode (`v10-unsupported-in-strict-identity-mode`); pins `$identity.workerIdentity` and its canonical SHA-256 `identityHash` in `dropPath/.squad-connector/<taskId>.state.json` across initial publish and `awaiting` resume (`changed-dispatch-identity`); refuses self-asserted identity fields in result envelopes (`self-asserted-identity-field-refused`) and keeps external work `external, unverified`. | Authenticates the external producer process and isolates its mailbox and Azure credentials per worker binding. |
| **Federation & handoff provenance** | Keeps `## Identity Bindings` strictly member-local (never inherited downward from federation root `team.md`), applies `effectiveMode = max(declaredMode, requestedIdentityMode)`, and records secret-free `* **Worker Identity Binding**:` provenance in `history/<agent>.md` after `#### Consumption` while keeping `state.json` (`1.4`) and the 10-field `#### Consumption` JSON block unchanged. | Configures tenant-level diagnostic routing and immutable log retention. |

### Entra Agent ID Blueprint vs. Agent Identity vs. Agent User

* **Agent Identity Blueprint**: Tenant-level application/template definition owned by a human sponsor (`Sponsor UPN / Group`) from which individual worker identities are instantiated.
* **Agent Identity (`fic-workload-identity` / `managed-identity`)**: Non-human service principal (`Agent Object ID` / `Agent Client ID`) assigned per squad worker (`azure-architect`, `azure-diagnose`, `asbuilt-author`, `deployer`, `cost-manager`, `backlog-executor`, or connector binding) using passwordless workload federation or managed identity. This is the recommended principal for autonomous or unattended (`strict`) squad workers.
* **Agent User (`user-obo`)**: User-like principal used only when an API explicitly requires a human user or mailbox context; never required for Azure Resource Manager or infrastructure roles and rejected for unattended `strict` automation unless backed by a host-attested broker.

### Azure RBAC Least-Privilege Matrix and ARM `what-if` Limitation

* **Read-only Azure specialists (`azure-architect`, `azure-diagnose`, `asbuilt-author`, `sql-migration-advisor`)**: Declare `azure-resource:read` (`Reader` / `Monitoring Reader` intent at explicit management-group, subscription, or resource-group scope). Under `Identity mode: off` or `advisory` on native Copilot, read-only boundaries remain instruction-enforced.
* **Zero-RBAC local specialists (`iac-author`, `backlog-executor`, public-pricing `cost-manager`)**: Require `none` Azure RBAC by default (`Cost Management Reader` only when `cost-manager` runs authenticated `cost-management:read` queries; `tracker-write:<platform>` behind the Impactful-Action Gate for `backlog-executor`).
* **ARM `what-if` control-plane limitation (`deployer`)**: Azure Resource Manager evaluates `Microsoft.Resources/deployments/whatIf/action` alongside `Microsoft.Resources/deployments/write` and does not simulate target data-plane RBAC. Preview (`azure-deployment:what-if`) vs. apply (`azure-deployment:apply`) separation therefore relies on the host/broker capability split plus HVE Squad's mandatory human Impactful-Action Gate (`impactful-action-gate.ps1`).

### Audit Attribution Matrix

| Log surface | What it captures | What it omits / limitations |
|---|---|---|
| **Microsoft Entra ID Sign-In Logs** | Token issuance per `Agent Client ID` / `Agent Object ID`, `Credential Flow` (`fic-workload-identity`, `managed-identity`, `user-obo`), and `AgentSignIn` filter facets (`isAgent`). | Does not record downstream local file edits or unauthenticated local CLI checks. |
| **Azure Activity Log** | Control-plane write operations (`PUT`, `POST`, `DELETE`) with `claims.oid` = `Agent Object ID` and `claims.appid` = `Agent Client ID`. | **Omits** control-plane `GET` reads, data-plane operations, and pre-authorization `403` RBAC denials. |
| **Azure Monitor Resource / Diagnostic Logs** | Data-plane operations and resource-level authorization denials (`403`) when diagnostic settings are enabled on target Azure resources. | Requires tenant/subscription diagnostic settings to be enabled outside this repository. |
| **Squad Local `history/<agent>.md` & `decisions.md`** | Declared or host-attested `bindingId`, `tenantId`, `agentObjectId`, `agentClientId`, `endpointScope`, `hostAdapter`, `enforcementStatus` (`declared-only` vs. `host-attested`), and human gate approvals inside the repository. | Local git-tracked Markdown evidence; never exported to `.copilot-tracking/squad/notifications/` or external tracker payloads. |

### Shared-Principal Anti-Patterns and Preserved Human Gates

* **No shared-principal fallback in `strict` mode**: A workspace-global stdio `@azure/mcp` server or local `az login` session shares one ambient credential across every agent in the IDE process. Under `Identity mode: strict`, specialists and plugin hooks refuse unbrokered native execution and block fallback to ambient user `az login`, `azd auth login`, `gh`, `glab`, `sqlcmd`, or `Squad Researcher` credentials (`no-shared-principal-fallback`).
* **Preserved human gates**: Worker identity bindings, `Identity mode: strict`, Azure RBAC assignments, and model routing **never** waive or weaken the Impactful-Action Gate (`impactful-action-gate.ps1` / `impactful-action-gate.sh`), Tracker-Write Gate (`dispatch-guards.ps1`), Intake Gate, Risk Manager Gate, `confirm` autonomy tier, or final human validation.