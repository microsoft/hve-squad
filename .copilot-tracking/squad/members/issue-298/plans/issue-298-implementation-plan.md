---
description: 'Implementation plan for microsoft/hve-squad#298: provider-neutral external connection isolation across sessions, workspaces, and squads with Azure DevOps as the first conformance adapter'
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Implementation Plan: Isolate External Connections per Session, Workspace, and Squad (Issue #298)

## Executive Summary

Task ID: `issue-298`

GitHub issue `microsoft/hve-squad#298` addresses external connection bleed across concurrent sessions, workspaces, federation members, and external connectors. Today, `hve-squad` seeds a single workspace-wide `@azure-devops/mcp` server alias (`ado`) in [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json) and routes external capabilities by coarse capability name (`capability=<name>`) in [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md). Dispatched subagents, model-free scripts, Watch delivery, remote approvals, and external connector tasks do not carry a closed, target-verified connection identity snapshot. As a result, concurrent sessions or federation members targeting different Azure DevOps organizations/tenants/projects, GitHub repositories, Jira projects, or Azure subscriptions can inherit ambient CLI/MCP credentials or reuse a sibling session's server process.

This plan establishes a **provider-neutral external connection isolation architecture** with **Azure DevOps (`azure-devops`) as the first full conformance adapter** and a reusable adapter isolation contract (`SquadProviderAdapter.psm1` / `Invoke-SquadProviderAdapter.ps1`) for GitHub, Jira, Azure, webhook, and custom connector providers. Work is sequenced into six bounded implementation phases (`P01`–`P06`) that preserve RPI stage and council barriers:

1. **P01 (`Connection Binding Contract & Precedence Resolver`)**: Introduce the closed `1.0` connection binding schema (`connections.json`), `SquadConnectionBinding.psm1`, `Resolve-SquadConnectionBinding.ps1`, and `connection-binding-contract.md` with deterministic six-level scope precedence (`request-override` -> `connector` -> `member` -> `squad` -> `workspace` -> `legacy-default`), secret/path/reparse rejection, and stable fail-closed reason codes.
2. **P02 (`Provider Adapter Contract & Azure DevOps Conformance Adapter`)**: Implement `SquadProviderAdapter.psm1` and `Invoke-SquadProviderAdapter.ps1` with explicit host-vs-script capability separation (`discover-capabilities`, `resolve-auth-ref`, `verify-target`, `acquire-namespace-lease`, `prepare-isolated-launch`, `release-namespace-lease`, `check-isolation`), per-namespace lease locking (`hve-squad-conn-ns-<16hex>.lock`), ADO target/project/operation enforcement, and `connection-isolation-unavailable` fail-closed handling when a host runtime cannot isolate processes or credentials.
3. **P03 (`Init, Studio, Federation, and Portability Binding Lifecycle`)**: Wire optional connection binding seeding, validation, promotion, and portable bundle mapping across `Get-SquadInitContext.ps1`, `Initialize-Squad.ps1`, `Initialize-SquadFederation.ps1`, `Expand-SquadRoster.ps1`, `Promote-SquadFederation.ps1`, `SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`, and HVE Squad Studio (`squad-initializer.mjs`, `state-reader.mjs`), converting `target-specific-pending-298` / `pending-connection-binding-298` placeholders into validated bindings.
4. **P04 (`Immutable Dispatch Snapshots, Model-Free Paths, and Gate Hooks`)**: Embed immutable `connectionSnapshot` and `dispatchIdentityDigest` into `Get-SquadDispatchBrief.ps1` and `New-SquadDispatchPlan.ps1`, enforce snapshot invariance across model routing and fallback in `Resolve-SquadModelRoute.ps1` and `Set-SquadModelRouting.ps1`, bind model-free Watch/notification/approval and specialist charters (`SquadWatch.Delivery.ps1`, `squad-watch.workflow.yml`, `github-approval-watcher.workflow.yml`, `dispatch-guards`, `impactful-action-gate`, `notification-audit`, and external-facing agents), and record non-secret connection provenance in Scribe handoffs (`Write-SquadHandoff.ps1`, `Write-SquadFederationHandoff.ps1`, `Test-SquadTurnCompletion.ps1`).
5. **P05 (`Connector File-Drop Pinning, Doctor Diagnostics, and Allowlisted Migrations`)**: Replace the `pending-connection-binding-298` seam in `Resolve-SquadConnectorDispatch.ps1` and `Invoke-SquadConnectorDispatch.ps1`, pin `connectionSnapshotHash` and `dispatchIdentityDigest` in `.squad-connector/<taskId>.state.json`, enforce restart/resume drift and unbound-task quarantine, sanitize `Invoke-SquadDoctor.ps1` brief output, add static and runtime connection checks (`not-checked`, `unsupported`, `legacy-unisolated`, `verified`), and extend `-Repair template-migration -Confirmed` for safe connection schema migration.
6. **P06 (`Templates, Bilingual Documentation, Package Sync, and Conformance Suite`)**: Update `mcp.template.json` and `mcp-server.template.json`, update English and French documentation (`docs/*.html` and `docs/fr/*.html`), update `COMPATIBILITY-CHECKLIST.md`, synchronize `apm.yml` and `Build-SquadPlugin.ps1`, and add Tier 0 and Tier 1 conformance tests (`ConnectionIsolation.Tests.ps1`, `ConnectionLifecycle.Tests.ps1`, plus updates to existing suites).

## What You May Not Know

* **Host config aliasing alone does not isolate MCP processes or credentials**: Naming two server entries `ado-a` and `ado-b` in `.vscode/mcp.json` does not guarantee that the host spawns separate OS processes or uses separate authentication caches. Furthermore, `@azure-devops/mcp` takes the organization as a positional CLI argument (`${input:ado_org}`) and `--tenant` as an optional flag, while `project` is passed per tool call rather than pinned at server launch. Therefore, the adapter contract explicitly separates **repository-enforced checks** (binding resolution, `project` and operation allowlist enforcement, immutable snapshot hashing, and namespace lease files) from **host-dependent runtime isolation** (separate process/credential environments), failing closed with `connection-isolation-unavailable` whenever strict isolation is required on a host that cannot prove it.
* **Two distinct `bindingId` namespaces coexist by design**: Roster connector bindings in `team.md` (`## Connector Bindings`) already use `bindingId` to map a work role (`replace`/`add`) to an external connector (`connector:<binding-id>`). External connection bindings introduced for Issue #298 use `connectionBindingId` whenever referenced inside connector dispatch, handoff receipts, or portable bundle manifests so role-mode bindings and provider connection bindings never collide.
* **State schema `1.4` (`squad`) and `1.3` (`federation`) remain closed**: `Test-SquadStateJson` in [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) rejects unexpected properties on `state.json`. Connection binding definitions live in dedicated versioned `connections.json` files at the squad root, member root, or workspace root, while `state.json` remains backward-compatible and non-secret connection provenance is recorded in `history/<agent>.md` and `decisions.md`.
* **Four seams for Issue #298 are already pre-wired in the repository**: [squad-src/.github/skills/squad/references/portable-bundle-contract.md](../../../../../squad-src/.github/skills/squad/references/portable-bundle-contract.md) defines `connectionBindingRefs`, [squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1) emits `target-specific-pending-298`, [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) reserves `-ConnectionBinding` and `pending-connection-binding-298`, and [docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md](../../../../../docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md) tracks connection isolation as a pending gate.
* **`Invoke-SquadDoctor.ps1` currently embeds raw `Get-SquadDispatchBrief.ps1` output**: If any downstream brief field or error message ever echoed an unsanitized path or value, Doctor receipts could leak it. Phase `P05` adds explicit secret/credential redaction and non-secret fingerprint projection to both `Get-SquadDispatchBrief.ps1` and `Invoke-SquadDoctor.ps1`.

## Phase Checklist

### Before

```mermaid
flowchart LR
  subgraph TemplatesAndDocs["Templates, Packaging, and Docs"]
    McpTemplates["mcp.template.json & mcp-server.template.json"]
    PluginPack["Build-SquadPlugin.ps1 & apm.yml"]
    DocsEnFr["EN/FR Docs & COMPATIBILITY-CHECKLIST.md"]
  end
  subgraph BindingAndAdapters["Binding & Provider Isolation Layer"]
    CapInstructions["squad-mcp-capability.instructions.md"]
  end
  subgraph LifecycleAndPortability["Init, Federation, Studio, and Portability"]
    InitScripts["Init, Federation, Promotion & Studio"]
    PortabilityScripts["SquadPortability.psm1 & Export/Import Plans"]
  end
  subgraph DispatchAndExecution["Dispatch, Model-Free, Connector, and Doctor"]
    DispatchEngine["Get-SquadDispatchBrief.ps1 & New-SquadDispatchPlan.ps1"]
    ModelRouting["Resolve-SquadModelRoute.ps1 & Set-SquadModelRouting.ps1"]
    WatchAndHooks["SquadWatch.Delivery.ps1, Workflows & Plugin Hooks"]
    ConnectorEngine["Resolve/Invoke-SquadConnectorDispatch.ps1"]
    ScribeHandoff["Write-SquadHandoff.ps1 & Test-SquadTurnCompletion.ps1"]
    DoctorEngine["Invoke-SquadDoctor.ps1"]
  end
  subgraph ExternalTargets["Host & External Provider Runtimes"]
    HostMcp["Shared Workspace MCP Alias / Ambient CLI"]
  end

  McpTemplates -->|"seeds single alias"| HostMcp
  InitScripts -->|"initializes roots"| DispatchEngine
  PortabilityScripts -->|"marks pending-298"| InitScripts
  CapInstructions -->|"guides capability=<name>"| DispatchEngine
  DispatchEngine -->|"routes models via"| ModelRouting
  DispatchEngine -->|"schedules"| ConnectorEngine
  DispatchEngine -->|"records turn via"| ScribeHandoff
  DispatchEngine -->|"probed by"| DoctorEngine
  ConnectorEngine -->|"executes external task"| HostMcp
  WatchAndHooks -->|"invokes gh / webhook"| HostMcp
  DispatchEngine -->|"dispatches subagents to"| HostMcp
```

Changes: Pre-change architecture where dispatched roles, model-free Watch/hooks, and connectors rely on a shared workspace MCP alias or ambient CLI context without closed connection bindings or immutable snapshots.

### After

```mermaid
flowchart LR
  subgraph TemplatesAndDocs["Templates, Packaging, and Docs"]
    McpTemplates["mcp.template.json & mcp-server.template.json ~P06"]
    PluginPack["Build-SquadPlugin.ps1 & apm.yml ~P06"]
    DocsEnFr["EN/FR Docs & COMPATIBILITY-CHECKLIST.md ~P06"]
  end
  subgraph BindingAndAdapters["Binding & Provider Isolation Layer"]
    BindingResolver["SquadConnectionBinding.psm1 & Resolve-SquadConnectionBinding.ps1 +P01"]
    ProviderAdapter["SquadProviderAdapter.psm1 & Invoke-SquadProviderAdapter.ps1 +P02"]
    CapInstructions["squad-mcp-capability.instructions.md ~P04"]
  end
  subgraph LifecycleAndPortability["Init, Federation, Studio, and Portability"]
    InitScripts["Init, Federation, Promotion & Studio ~P03"]
    PortabilityScripts["SquadPortability.psm1 & Export/Import Plans ~P03"]
  end
  subgraph DispatchAndExecution["Dispatch, Model-Free, Connector, and Doctor"]
    DispatchEngine["Get-SquadDispatchBrief.ps1 & New-SquadDispatchPlan.ps1 ~P04"]
    ModelRouting["Resolve-SquadModelRoute.ps1 & Set-SquadModelRouting.ps1 ~P04"]
    WatchAndHooks["SquadWatch.Delivery.ps1, Workflows & Plugin Hooks ~P04"]
    ConnectorEngine["Resolve/Invoke-SquadConnectorDispatch.ps1 ~P05"]
    ScribeHandoff["Write-SquadHandoff.ps1 & Test-SquadTurnCompletion.ps1 ~P04"]
    DoctorEngine["Invoke-SquadDoctor.ps1 ~P05"]
  end
  subgraph ExternalTargets["Host & External Provider Runtimes"]
    HostMcp["Isolated Provider Namespace / Verified Target ~P02"]
  end

  McpTemplates -->|"seeds parameterized aliases"| ProviderAdapter
  PluginPack -->|"packages"| BindingResolver
  PluginPack -->|"packages"| ProviderAdapter
  DocsEnFr -->|"documents"| BindingResolver
  InitScripts -->|"seeds & validates connections.json"| BindingResolver
  PortabilityScripts -->|"maps connectionBindingRefs"| BindingResolver
  CapInstructions -->|"requires resolved snapshot"| DispatchEngine
  DispatchEngine -->|"resolves scope precedence"| BindingResolver
  DispatchEngine -->|"locks immutable snapshot"| ModelRouting
  DispatchEngine -->|"verifies target & lease"| ProviderAdapter
  DispatchEngine -->|"passes snapshot digest"| ConnectorEngine
  DispatchEngine -->|"persists non-secret provenance"| ScribeHandoff
  ConnectorEngine -->|"verifies pinned snapshot"| BindingResolver
  ConnectorEngine -->|"executes isolated task"| ProviderAdapter
  WatchAndHooks -->|"validates target binding"| BindingResolver
  WatchAndHooks -->|"invokes verified target"| ProviderAdapter
  DoctorEngine -->|"audits static & runtime state"| BindingResolver
  DoctorEngine -->|"checks isolation & leases"| ProviderAdapter
  ProviderAdapter -->|"enforces target, authRef & lease"| HostMcp

  style BindingResolver stroke-width:2px
  style ProviderAdapter stroke-width:2px
  style HostMcp stroke-width:2px
  style InitScripts stroke-width:2px
  style PortabilityScripts stroke-width:2px
  style CapInstructions stroke-width:2px
  style DispatchEngine stroke-width:2px
  style ModelRouting stroke-width:2px
  style WatchAndHooks stroke-width:2px
  style ScribeHandoff stroke-width:2px
  style ConnectorEngine stroke-width:2px
  style DoctorEngine stroke-width:2px
  style McpTemplates stroke-width:2px
  style PluginPack stroke-width:2px
  style DocsEnFr stroke-width:2px
```

Changes: +P01, +P02 added, ~P02, ~P03, ~P04, ~P05, ~P06 changed; dashed border = removed.

### [x] P01: Connection Binding Contract, Closed Schema, and Precedence Resolver

**Goals:** Establish the provider-neutral `1.0` connection binding contract (`connections.json`), strict schema/secret/path validation, and deterministic six-level scope precedence resolver so every squad operation can resolve a single verifiable target binding or fail closed with a machine-readable reason code.

**Dependencies:** none

**Changes in the map:** BindingResolver (+P01)

#### [x] P01-T01: Author the normative connection binding reference contract

**Goals:** Define the authoritative specification for `connections.json` (`1.0`), provider target schemas, scope precedence, fail-closed reason codes, non-secret digest rules, and adapter isolation boundaries.

**Requirements:** FR-001, FR-002, FR-003, NFR-001, NFR-003

**Details:**
Create `squad-src/.github/skills/squad/references/connection-binding-contract.md` and register it in [squad-src/.github/skills/squad/SKILL.md](../../../../../squad-src/.github/skills/squad/SKILL.md) and [squad-src/.github/skills/squad/references/00-index.md](../../../../../squad-src/.github/skills/squad/references/00-index.md). Document:
* Closed top-level `connections.json` schema (`schemaVersion: "1.0"`, `scope: "workspace" | "squad" | "member"`, `defaultBindings: {}`, `bindings: []`).
* Closed binding entry properties: `bindingId` (`^[a-z0-9]+(?:-[a-z0-9]+)*$`), `provider` (`azure-devops`, `github`, `jira`, `azure`, `webhook`, `custom-connector`, `generic-mcp`), `serverId`, `target` (closed per-provider required/optional keys: `azure-devops` -> `organization`, `project`, optional `tenant`, `repository`; `github` -> `host`, `account`, `repository`, `purpose` in `work|approval`; `jira` -> `site`, `projectKey`, optional `account`; `azure` -> `tenantId`, `subscriptionId`, optional `resourceGroup`, `environment`; `webhook` -> `endpointHost`, `channelId`, `purpose`; `custom-connector` -> `connectorId`, `endpointNamespace`, `targetId`; `generic-mcp` -> `serverName`, `endpointNamespace`, `targetScope`, optional `resourceId`), `authRef` (`^[A-Za-z0-9._:-]{1,128}$`), `allowedRoles`, `allowedConnectors`, `allowedOperations` (`read`, `write`, `approve`, `notify`, `diagnose`), `isolationMode` (`strict` default, or `legacy-single-target` only when explicitly declared for read-only non-mutating operations), optional `status` (`active` | `pending-connection-binding-298` | `target-specific-pending-298`), and `metadata` (`description`, `updatedAt`).
* Six-level deterministic precedence order without silent fallback across invalid/unauthorized higher-precedence scopes:
  1. `request-override` (explicit authorized `connection=<binding-id>` or role-scoped `connection:<role>=<binding-id>`, gated by trusted `-OverrideSource` in `interactive|workflow` — rejecting `unattended-data` from Watch/issue/PR comments — and constrained to bindings visible and authorized in the active `member`/`squad`/`workspace` hierarchy so a member cannot escalate to a sibling member's binding)
  2. `connector` (`connectionBindingId` on the active connector binding in `team.md`)
  3. `member` (`.copilot-tracking/squad/members/<member>/connections.json`)
  4. `squad` (`<squadRoot>/connections.json`)
  5. `workspace` (`.copilot-tracking/squad/workspace-connections.json`)
  6. `legacy-default` (permitted only when no binding file or policy requires an explicit binding for the capability/role AND the provider adapter proves a single unambiguous target, emitting warning `warn:legacy-unisolated-single-target`).
* Complete fail-closed reason code table: `connection-binding-not-found`, `connection-binding-ambiguous`, `connection-binding-unauthorized-role`, `connection-binding-unauthorized-connector`, `connection-binding-unauthorized-operation`, `connection-binding-invalid-schema`, `connection-binding-secret-rejected`, `connection-binding-authref-unavailable`, `connection-target-verification-failed`, `connection-isolation-unavailable`, `connection-identity-drift`, `legacy-target-ambiguous`, `legacy-target-unverifiable`, and `pending-connection-binding-298`.
* Update [squad-src/.github/skills/squad/references/entry-schemas.md](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) to document the optional non-secret `- Connection: <bindingId> (<provider>, target=<targetFingerprint>, scope=<scope>, isolation=<isolationStatus>)` history metadata bullet and decision provenance fields while keeping `state.json` `1.4` (`squad`) and `1.3` (`federation`) closed and keeping `SKILL.md`, `00-index.md`, and `entry-schemas.md` within `HotFileBudget.Tests.ps1` and `Packaging.Tests.ps1` (`ScribeColdCoreBytes <= 82243`) ceilings.

**References:**
* [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md)
* [squad-src/.github/skills/squad/SKILL.md](../../../../../squad-src/.github/skills/squad/SKILL.md)
* [squad-src/.github/skills/squad/references/00-index.md](../../../../../squad-src/.github/skills/squad/references/00-index.md)
* [squad-src/.github/skills/squad/references/entry-schemas.md](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md)
* [squad-src/.github/skills/squad/references/connection-binding-contract.md](../../../../../squad-src/.github/skills/squad/references/connection-binding-contract.md)

**Dependencies:** none

#### [x] P01-T02: Implement `SquadConnectionBinding.psm1` schema validator, secret guard, and digest builder

**Goals:** Provide reusable PowerShell functions that parse, validate, fingerprint, and resolve connection bindings with strict duplicate-key, secret, and path-traversal rejection.

**Requirements:** FR-001, FR-002, FR-003, FR-004, NFR-001, NFR-002, NFR-003

**Details:**
Create `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1` (`#Requires -Version 7.4`, `Set-StrictMode -Version Latest`) exporting:
* `Test-SquadConnectionSecretContent`: Rejects raw credentials, PATs, Bearer/Basic headers, `azdopat`, `ghp_`, `github_pat_`, `glpat-`, `xox[baprs]-`, `eyJ` JWT prefixes, URL userinfo (`https://user:pass@`), inline private keys, connection strings (`AccountKey=`, `SharedAccessSignature=`), and shell command substitutions (`$(...)`, `` `...` ``) in any binding field, returning `connection-binding-secret-rejected`.
* `Test-SquadConnectionBindingSchema`: Parses JSON with strict UTF-8 and duplicate-property rejection (reusing the `JsonDocument` duplicate-key pattern from [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1)), validates closed top-level and per-provider `target` keys, validates `bindingId` and `authRef` patterns, validates repository containment and reparse-point freedom via `Resolve-SquadRepositoryPath` from [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), and returns structured diagnostics with `reasonCode: "connection-binding-invalid-schema"` on failure.
* `Get-SquadConnectionTargetFingerprint`: Computes a deterministic canonical SHA-256 digest (`sha256:<64hex>`) over `(provider, serverId, canonicalTargetJson)` without including any secret value.
* `New-SquadConnectionDispatchSnapshot`: Produces the closed immutable snapshot object (`schemaVersion: "1.0"`, `bindingId`, `provider`, `serverId`, `scope`, `target`, `targetFingerprint`, `authRef`, `authRefDigest`, `allowedRoles`, `allowedConnectors`, `allowedOperations`, `isolationMode`, `sessionId`, `workspaceRootDigest`, `squadRootRel`, `memberName`, `namespaceKey`, `snapshotHash`, `dispatchIdentityDigest`) and verifies snapshot immutability via `Test-SquadConnectionDispatchSnapshot`.
* `Resolve-SquadConnectionBindingInternal`: Evaluates the six-level precedence chain (`request-override`, `connector`, `member`, `squad`, `workspace`, `legacy-default`), enforces role/connector/operation authorization (`connection-binding-unauthorized-role`, `connection-binding-unauthorized-connector`, `connection-binding-unauthorized-operation`), refuses silent descent when a higher applicable scope is invalid, unauthorized, or ambiguous (`connection-binding-ambiguous`), and blocks unresolved `pending-connection-binding-298` / `target-specific-pending-298` placeholders.

**References:**
* [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md)
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
* [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1)
* [squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1)

**Dependencies:** P01-T01

#### [x] P01-T03: Implement `Resolve-SquadConnectionBinding.ps1` CLI entrypoint

**Goals:** Expose deterministic connection binding resolution and snapshot verification as a standalone JSON-emitting script callable by coordinators, connectors, Watch workflows, hooks, and tests.

**Requirements:** FR-001, FR-002, FR-003, FR-004, NFR-001, NFR-002

**Details:**
Create `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1` accepting:
* `-RepoRoot <string>` (mandatory), `-SquadRoot <string>` (optional), `-MemberName <string>` (optional), `-Role <string>` (optional), `-Capability <string>` (optional), `-Provider <string>` (optional), `-Operation <string>` (`read`, `write`, `approve`, `notify`, `diagnose`; default `read`), `-ConnectorId <string>` (optional), `-ConnectorBindingId <string>` (optional), `-RequestedConnectionBinding <string>` (optional), `-SessionId <string>` (optional), `-VerifyTarget` (switch), `-RequireStrictIsolation` (switch), and `-AsJson` (switch).
* Returns exit code `0` with `{ status: "resolved", reasonCode: "ok", warningCode: ..., binding: ..., snapshot: ... }` when resolution succeeds, or exit code `1` with `{ status: "blocked", reasonCode: "<reason-code>", scope: "<failing-scope>", errors: [...] }` when resolution fails closed.
* Never echoes environment variable values, tokens, or raw host auth material in stdout/stderr.

**References:**
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)
* [squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1)
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1)

**Dependencies:** P01-T02

### [x] P02: Provider Adapter Contract, Namespace Leases, and Azure DevOps Conformance Adapter

**Goals:** Implement the reusable provider adapter isolation contract, per-namespace lease locking, and the Azure DevOps (`azure-devops`) conformance adapter with honest host capability detection and fail-closed `connection-isolation-unavailable` enforcement.

**Dependencies:** P01

**Changes in the map:** ProviderAdapter (+P02), HostMcp (~P02)

#### [x] P02-T01: Implement `SquadProviderAdapter.psm1` and per-namespace lease manager

**Goals:** Provide the provider-neutral adapter interface, deterministic namespace key derivation, per-namespace lock/lease lifecycle, and host isolation capability verifier.

**Requirements:** FR-005, FR-006, FR-007, NFR-001, NFR-002, NFR-004

**Details:**
Create `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1` exporting:
* `Get-SquadConnectionNamespaceKey`: Computes `ns-<16hex>` and full SHA-256 digest from `(sessionId, canonicalWorkspaceRoot, squadRootRel, memberName, bindingId, targetFingerprint, authRefDigest, adapterVersion)`.
* `Enter-SquadConnectionNamespaceLease` / `Exit-SquadConnectionNamespaceLease` / `Test-SquadConnectionNamespaceLease`: Manages per-namespace lease lock files (`hve-squad-conn-ns-<16hex>.lock` and `.lease.json`) under a deterministic owner-restricted temp directory (`[IO.Path]::GetTempPath()` `hve-squad-conn-leases/` or explicit `-LeaseRoot`), using `[System.IO.FileMode]::CreateNew` / `[System.IO.FileShare]::None` (matching `Enter-SquadHandoffLock` in [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1)). Records `namespaceKey`, `bindingId`, `targetFingerprint`, `authRefDigest`, `sessionId`, caller-supplied `ownerPid` and `ownerStartTimeUtc`, `acquiredAtUtc`, mandatory bounded `expiresAtUtc` (`-LeaseTtlSeconds`, default `900`), and `generation`. Treats live PIDs whose `StartTime` throws `AccessDenied`/`Win32Exception` as active leases, rejects any attempt to reuse an active namespace lease with a different `targetFingerprint` or `authRefDigest` (`connection-identity-drift`), and safely reclaims only confirmed dead or expired leases without terminating sibling sessions' processes.
* `Get-SquadProviderAdapterCapabilities`: Returns explicit capability descriptors per provider (`azure-devops`, `github`, `jira`, `azure`, `webhook`, `custom-connector`, `generic-mcp`, plus `reference-mock` for deterministic conformance testing), separating `scriptEnforced` (`targetSchemaValidation`, `projectParameterPinning`, `operationAllowlist`, `snapshotIntegrity`, `namespaceLeaseLock`) from `hostRuntimeRequired` (`perNamespaceProcessLaunch`, `isolatedAuthRefResolution`, `liveTargetIdentityProbe`).
* `Assert-SquadConnectionIsolationCapability`: Evaluates whether the active host/adapter satisfies the binding's `isolationMode`. When `isolationMode: "strict"` is active (or when multiple bindings exist across the workspace/federation or `operation` is mutating: `write`, `approve`, `notify`) and the host cannot satisfy isolated auth/process boundaries, returns `status: "blocked"`, `reasonCode: "connection-isolation-unavailable"`.

**References:**
* [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md)
* [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1)
* [squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1)
* [squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1)

**Dependencies:** P01-T02

#### [x] P02-T02: Implement the Azure DevOps (`azure-devops`) conformance adapter and provider stubs

**Goals:** Deliver the full `azure-devops` provider adapter (`discover-capabilities`, `resolve-auth-ref`, `verify-target`, `acquire-namespace-lease`, `prepare-isolated-launch`, `validate-invocation`, `release-namespace-lease`, `check-isolation`) alongside provider-neutral validation adapters for `github`, `jira`, `azure`, `webhook`, `custom-connector`, and `reference-mock`.

**Requirements:** FR-005, FR-006, FR-007, NFR-001, NFR-002

**Details:**
Create `squad-src/.github/skills/squad/scripts/Invoke-SquadProviderAdapter.ps1` and provider handlers in `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1`:
* **Azure DevOps (`azure-devops`) adapter**:
  * Validates required `target.organization` (`^[A-Za-z0-9][A-Za-z0-9-]{0,62}$`) and `target.project` (`^[^/\\:\x00-\x1F]{1,64}$`), optional `target.tenant` (UUID or verified domain) and `target.repository`.
  * `prepare-isolated-launch`: Emits an isolated MCP server launch specification for `@azure-devops/mcp` with namespace-specific server alias `ado-<bindingId>-<ns8>`, pinned positional organization argument `target.organization`, optional `--tenant <target.tenant>` when `target.tenant` is declared, `--domains` scoped to `allowedOperations` (e.g., `core`, `work`, `work-items`, `repositories` for read/write), and an isolated credential environment reference bound to `authRef` (`ADO_MCP_AUTH_TOKEN_REF` / host profile reference) without writing raw secrets to disk.
  * `validate-invocation`: Verifies every ADO tool call or REST fallback parameter set against the pinned snapshot: requires explicit `project == snapshot.target.project`, `organization == snapshot.target.organization`, and tool classification matching `snapshot.allowedOperations` (blocking `wit_*_write`, `repo_*_write`, `pipelines_write`, `wiki_upsert_page`, `testplan_*_write`, `work_*_write` unless `write` is in `allowedOperations`, returning `connection-binding-unauthorized-operation`).
  * `verify-target`: Compares the active/probed target context (`organization`, `project`, `tenant`, `authRefDigest`) against `snapshot.targetFingerprint`. Mismatch returns `connection-target-verification-failed`; mid-turn or resume change returns `connection-identity-drift`.
  * Legacy default handling: When no binding is configured, inspects whether ambient ADO configuration is requested; if multiple ADO orgs/projects/profiles are present or target identity cannot be verified (`legacy-target-ambiguous` / `legacy-target-unverifiable`), blocks immediately; if a single verifiable read-only target is proven via explicit host probe, allows with `warn:legacy-unisolated-single-target` and blocks all `tracker-write` operations without an explicit binding.
* **Provider-neutral adapters (`github`, `jira`, `azure`, `webhook`, `custom-connector`, `reference-mock`)**:
  * Validate provider-specific `target` and `allowedOperations` schemas, compute `targetFingerprint` and `namespaceKey`, verify `purpose` separation on `github` (`work` vs `approval`) and `webhook` (`notify`), and enforce fail-closed `connection-isolation-unavailable` when live host runtime isolation is requested but not proven by the host.

**References:**
* [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md)
* [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json)
* [squad-src/.github/skills/squad/mcp-server.template.json](../../../../../squad-src/.github/skills/squad/mcp-server.template.json)
* [squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1)
* [squad-src/.github/skills/squad/scripts/Invoke-SquadProviderAdapter.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadProviderAdapter.ps1)

**Dependencies:** P02-T01

### [x] P03: Init, Studio, Federation, and Portability Binding Lifecycle

**Goals:** Integrate connection binding discovery, seeding, roster/member scoping, federation promotion, and portable bundle export/import across all squad lifecycle scripts and HVE Squad Studio without breaking existing `state.json` schemas.

**Dependencies:** P01

**Changes in the map:** InitScripts (~P03), PortabilityScripts (~P03)

#### [x] P03-T01: Extend single-squad and federation Init, roster expansion, and promotion scripts for `connections.json`

**Goals:** Enable deterministic initialization, federation member seeding, roster expansion, and single-to-federation promotion to validate and persist `connections.json` without secret leakage or cross-member bleed.

**Requirements:** FR-001, FR-008, FR-012, NFR-001, NFR-003

**Details:**
Update the lifecycle scripts and shared modules:
* [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1) and [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1): Report existing `connections.json` and `workspace-connections.json` inventory status (`present`, `valid`, `bindingIds`, `pendingBindings`, `reasonCode`) in the init/context summary without reading or emitting any secret environment values.
* [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1), [squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1), and [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1): Accept optional `-ConnectionBindings <array>` / `-ConnectionsPath <string>`, validate via `Test-SquadConnectionBindingSchema`, and seed `<squadRoot>/connections.json` (and per-member `members/<name>/connections.json` in federations) with atomic temp-file-and-rename writes. Ensure federation members with distinct bindings never share a mutable binding object.
* [squad-src/.github/skills/squad/scripts/Get-SquadRosterExpansionPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadRosterExpansionPlan.ps1) and [squad-src/.github/skills/squad/scripts/Expand-SquadRoster.ps1](../../../../../squad-src/.github/skills/squad/scripts/Expand-SquadRoster.ps1): Support optional `-ConnectionBindings` when adding external-facing roles or packs (`ado-backlog-executor`, `github-backlog-executor`, `jira-backlog-executor`, `squad-deployer`, `squad-asbuilt-author`, `squad-azure-diagnose`).
* [squad-src/.github/skills/squad/scripts/SquadPromotion.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1), [squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1), and [squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1): Preserve and scope existing `connections.json` into the promoted member root while keeping root-level federation bindings explicit.
* Update [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md), [squad-src/.github/skills/squad/references/federation-init.md](../../../../../squad-src/.github/skills/squad/references/federation-init.md), [squad-src/.github/skills/squad/references/federation.md](../../../../../squad-src/.github/skills/squad/references/federation.md), [squad-src/.github/skills/squad/references/roster-expansion.md](../../../../../squad-src/.github/skills/squad/references/roster-expansion.md), [squad-src/.github/skills/squad/references/seed-templates.md](../../../../../squad-src/.github/skills/squad/references/seed-templates.md), and [squad-src/.github/skills/squad/references/federation-templates.md](../../../../../squad-src/.github/skills/squad/references/federation-templates.md).

**References:**
* [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1)
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
* [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1)
* [squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1)
* [squad-src/.github/skills/squad/scripts/Get-SquadRosterExpansionPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadRosterExpansionPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Expand-SquadRoster.ps1](../../../../../squad-src/.github/skills/squad/scripts/Expand-SquadRoster.ps1)
* [squad-src/.github/skills/squad/scripts/SquadPromotion.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1)
* [squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1)
* [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md)
* [squad-src/.github/skills/squad/references/federation-init.md](../../../../../squad-src/.github/skills/squad/references/federation-init.md)
* [squad-src/.github/skills/squad/references/federation.md](../../../../../squad-src/.github/skills/squad/references/federation.md)
* [squad-src/.github/skills/squad/references/roster-expansion.md](../../../../../squad-src/.github/skills/squad/references/roster-expansion.md)
* [squad-src/.github/skills/squad/references/seed-templates.md](../../../../../squad-src/.github/skills/squad/references/seed-templates.md)
* [squad-src/.github/skills/squad/references/federation-templates.md](../../../../../squad-src/.github/skills/squad/references/federation-templates.md)

**Dependencies:** P01-T02

#### [x] P03-T02: Wire portable bundle export/import and HVE Squad Studio connection binding support

**Goals:** Export non-secret `connectionBindingRefs` from `connections.json`, resolve or quarantine `target-specific-pending-298` bindings during bundle import, and align HVE Squad Studio's state reader and initializer.

**Requirements:** FR-008, FR-012, NFR-001, NFR-003

**Details:**
* Update [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1), [squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1), [squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1), [squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1), [squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1), [squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1), and [squad-src/.github/skills/squad/references/portable-bundle-contract.md](../../../../../squad-src/.github/skills/squad/references/portable-bundle-contract.md):
  * On export: extract `connectionBindingRefs` (binding IDs, provider names, and required target keys only — stripping organization/tenant/project/account/authRef values) into `squad-bundle.json` (`targetSpecificStripList` includes `connections.json` concrete target/authRef values).
  * On import plan (`Get-SquadImportPlan.ps1`) and transactional import (`Import-SquadBundle.ps1`): accept optional `-ConnectionBindingMap <hashtable>` mapping imported `connectionBindingRefs` to validated target-workspace bindings; any unmapped ref stays `resolution: "target-specific-pending-298"` and stages a stub `connections.json` with `status: "pending-connection-binding-298"` before the in-transaction `Get-SquadDispatchBrief.ps1` and `Invoke-SquadDoctor.ps1` checks with full rollback coverage, blocking live external dispatch for that binding until configured.
* Update [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs) and [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs):
  * Read and expose sanitized `connections.json` binding summaries (`bindingId`, `provider`, `scope`, `targetFingerprint`, `status`) in `state-reader.mjs` (redacting any malformed secret-like strings).
  * Delegate `connections.json` validation and writing in `squad-initializer.mjs` to `pwsh` (`SquadConnectionBinding.psm1` / `Initialize-Squad.ps1`) and include `hve-squad-preview` in `findSquadInitScripts`.

**References:**
* [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1)
* [squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1)
* [squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1)
* [squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1)
* [squad-src/.github/skills/squad/references/portable-bundle-contract.md](../../../../../squad-src/.github/skills/squad/references/portable-bundle-contract.md)
* [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs)
* [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/state-reader.mjs)

**Dependencies:** P03-T01

### [x] P04: Immutable Dispatch Snapshots, Model-Free Paths, Gate Hooks, and Scribe Provenance

**Goals:** Lock immutable connection snapshots into dispatch planning, preserve them across model routing and fallback retries, enforce binding validation across model-free Watch/approval/notification/hook paths, and record non-secret connection provenance in Scribe handoffs.

**Dependencies:** P01, P02, P03

**Changes in the map:** CapInstructions (~P04), DispatchEngine (~P04), ModelRouting (~P04), WatchAndHooks (~P04), ScribeHandoff (~P04)

#### [x] P04-T01: Integrate connection binding resolution and immutable snapshots into `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, and model routing

**Goals:** Resolve each dispatched role's external connection binding before scheduling, attach an immutable `connectionSnapshot` and `dispatchIdentityDigest` to every planned unit, and ensure model route calculation or retry never alters the bound connection snapshot.

**Requirements:** FR-002, FR-003, FR-004, FR-007, FR-009, NFR-001, NFR-002

**Details:**
* Update [squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1):
  * Accept optional `-RequestedConnectionBinding <string>` (`connection=<binding-id>` or comma-separated `role=bindingId` pairs) and `-SessionId <string>`.
  * Discover and validate `connections.json` at the active squad/member/workspace scope via `SquadConnectionBinding.psm1` and emit a sanitized `connectionSummary` (`configured`, `scope`, `bindingCount`, `bindings` with `bindingId`, `provider`, `targetFingerprint`, `isolationMode`, `status`, `reasonCode`) in the brief JSON.
* Update [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1):
  * For every planned unit that declares an external `capability`, `provider`, `connectionBindingId`, or external-facing role/connector, call `Resolve-SquadConnectionBindingInternal` and `Invoke-SquadProviderAdapter.ps1` (`verify-target` / `check-isolation`).
  * Attach `connectionSnapshot` (`bindingId`, `provider`, `serverId`, `scope`, `target`, `targetFingerprint`, `authRefDigest`, `allowedOperations`, `isolationMode`, `namespaceKey`, `snapshotHash`, `dispatchIdentityDigest`) to the unit's planned `endpoint` and `admittedUnits` entry.
  * If any unit's connection binding fails resolution, authorization, target verification, or required strict isolation, set `dispatchReady: false`, populate `connectionBlockers`, and stop before `admittedUnits` are emitted.
* Update [squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1) and [squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1](../../../../../squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1):
  * Treat `connectionSnapshot` and `snapshotHash` as invariant inputs; verify that model fallback, economy escalation, or retry recomputes `dispatchIdentityDigest` over the unchanged `snapshotHash` and throws `connection-identity-drift` if the connection snapshot was mutated.

**References:**
* [squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1)
* [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1)
* [squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1](../../../../../squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1)
* [squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1)
* [squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1)

**Dependencies:** P01-T03, P02-T02, P03-T01

#### [x] P04-T02: Enforce connection isolation across model-free Watch delivery, approval workflows, plugin hooks, and instructions/charters

**Goals:** Require validated target bindings across all model-free external paths (Watch issue/PR comments, remote GitHub approval issues, webhook notifications, and plugin hooks) and align coordinator/specialist instructions and charters.

**Requirements:** FR-004, FR-006, FR-009, NFR-001, NFR-003

**Details:**
* Update [squad-src/.github/skills/squad/scripts/SquadWatch.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadWatch.psm1), [squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1), [squad-src/.github/skills/squad/squad-watch.workflow.yml](../../../../../squad-src/.github/skills/squad/squad-watch.workflow.yml), [.github/workflows/squad-watch.yml](../../../../../.github/workflows/squad-watch.yml), and [squad-src/.github/skills/squad/github-approval-watcher.workflow.yml](../../../../../squad-src/.github/skills/squad/github-approval-watcher.workflow.yml):
  * Before `gh` or git push/PR/comment operations execute in `SquadWatch.Delivery.ps1`, verify that the repository (`Owner`/`Repo`) and purpose (`work` vs `approval`) match the resolved GitHub connection binding (when configured) or the trusted event repository snapshot, rejecting cross-repo or cross-purpose bleed with `connection-target-verification-failed`.
* Update plugin hooks [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1), [scripts/plugin-hooks/dispatch-guards.sh](../../../../../scripts/plugin-hooks/dispatch-guards.sh), [scripts/plugin-hooks/impactful-action-gate.ps1](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1), [scripts/plugin-hooks/impactful-action-gate.sh](../../../../../scripts/plugin-hooks/impactful-action-gate.sh), [scripts/plugin-hooks/notification-audit.ps1](../../../../../scripts/plugin-hooks/notification-audit.ps1), and [scripts/plugin-hooks/notification-audit.sh](../../../../../scripts/plugin-hooks/notification-audit.sh):
  * Surface the resolved `bindingId`, `provider`, `target` summary, and `targetFingerprint` in the Impactful-Action Gate prompt and dispatch guard diagnostics so human approval is explicitly bound to the exact external target (and any target change invalidates prior approval with `connection-identity-drift`).
  * Ensure `notification-audit` logs only `bindingId` and `targetFingerprint` without secret webhook URLs or tokens.
* Update [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md), [squad-src/.github/instructions/squad/squad-notifications.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-notifications.instructions.md), [squad-src/.github/instructions/squad/squad-watch-mode.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-watch-mode.instructions.md), [squad-src/.github/instructions/squad/squad-autopilot.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-autopilot.instructions.md), [squad-src/.github/skills/squad/references/coordinator-runtime.md](../../../../../squad-src/.github/skills/squad/references/coordinator-runtime.md), [squad-src/.github/skills/squad/references/federation-runtime.md](../../../../../squad-src/.github/skills/squad/references/federation-runtime.md), [squad-src/.github/skills/squad/references/gates-and-modes.md](../../../../../squad-src/.github/skills/squad/references/gates-and-modes.md), and external-facing charters ([squad-src/.github/agents/squad/squad-backlog-executor.agent.md](../../../../../squad-src/.github/agents/squad/squad-backlog-executor.agent.md), [squad-src/.github/agents/squad/squad-deployer.agent.md](../../../../../squad-src/.github/agents/squad/squad-deployer.agent.md), [squad-src/.github/agents/squad/squad-asbuilt-author.agent.md](../../../../../squad-src/.github/agents/squad/squad-asbuilt-author.agent.md), [squad-src/.github/agents/squad/squad-azure-diagnose.agent.md](../../../../../squad-src/.github/agents/squad/squad-azure-diagnose.agent.md)) to require the coordinator-supplied `connectionSnapshot` and forbid fallback to an unbound ambient target when a binding is configured or when executing a write/deploy operation.

**References:**
* [squad-src/.github/skills/squad/scripts/SquadWatch.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadWatch.psm1)
* [squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1)
* [squad-src/.github/skills/squad/squad-watch.workflow.yml](../../../../../squad-src/.github/skills/squad/squad-watch.workflow.yml)
* [.github/workflows/squad-watch.yml](../../../../../.github/workflows/squad-watch.yml)
* [squad-src/.github/skills/squad/github-approval-watcher.workflow.yml](../../../../../squad-src/.github/skills/squad/github-approval-watcher.workflow.yml)
* [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1)
* [scripts/plugin-hooks/dispatch-guards.sh](../../../../../scripts/plugin-hooks/dispatch-guards.sh)
* [scripts/plugin-hooks/impactful-action-gate.ps1](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1)
* [scripts/plugin-hooks/impactful-action-gate.sh](../../../../../scripts/plugin-hooks/impactful-action-gate.sh)
* [scripts/plugin-hooks/notification-audit.ps1](../../../../../scripts/plugin-hooks/notification-audit.ps1)
* [scripts/plugin-hooks/notification-audit.sh](../../../../../scripts/plugin-hooks/notification-audit.sh)
* [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md)
* [squad-src/.github/instructions/squad/squad-notifications.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-notifications.instructions.md)
* [squad-src/.github/instructions/squad/squad-watch-mode.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-watch-mode.instructions.md)
* [squad-src/.github/instructions/squad/squad-autopilot.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-autopilot.instructions.md)
* [squad-src/.github/skills/squad/references/coordinator-runtime.md](../../../../../squad-src/.github/skills/squad/references/coordinator-runtime.md)
* [squad-src/.github/skills/squad/references/federation-runtime.md](../../../../../squad-src/.github/skills/squad/references/federation-runtime.md)
* [squad-src/.github/skills/squad/references/gates-and-modes.md](../../../../../squad-src/.github/skills/squad/references/gates-and-modes.md)
* [squad-src/.github/agents/squad/squad-backlog-executor.agent.md](../../../../../squad-src/.github/agents/squad/squad-backlog-executor.agent.md)
* [squad-src/.github/agents/squad/squad-deployer.agent.md](../../../../../squad-src/.github/agents/squad/squad-deployer.agent.md)
* [squad-src/.github/agents/squad/squad-asbuilt-author.agent.md](../../../../../squad-src/.github/agents/squad/squad-asbuilt-author.agent.md)
* [squad-src/.github/agents/squad/squad-azure-diagnose.agent.md](../../../../../squad-src/.github/agents/squad/squad-azure-diagnose.agent.md)

**Dependencies:** P04-T01

#### [x] P04-T03: Record and verify non-secret connection provenance in Scribe handoffs and turn completion

**Goals:** Persist non-secret connection snapshot metadata in `history/<agent>.md` and handoff proofs, and verify snapshot integrity during `Test-SquadTurnCompletion.ps1`.

**Requirements:** FR-004, FR-011, NFR-001, NFR-003

**Details:**
* Update [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1), [squad-src/.github/skills/squad/scripts/Write-SquadFederationHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadFederationHandoff.ps1), and [squad-src/.github/skills/squad/references/economy-scribe.md](../../../../../squad-src/.github/skills/squad/references/economy-scribe.md):
  * Accept optional `connectionSnapshot` metadata per active worker (`bindingId`, `provider`, `scope`, `targetFingerprint`, `snapshotHash`, `dispatchIdentityDigest`, `isolationStatus`), reject any payload containing secret patterns via `Test-SquadConnectionSecretContent`, and emit the non-secret `- Connection: <bindingId> (<provider>, target=<targetFingerprint>, scope=<scope>, isolation=<isolationStatus>)` line in `history/<agent>.md` and in the handoff proof receipt.
* Update [squad-src/.github/skills/squad/scripts/Test-SquadTurnCompletion.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadTurnCompletion.ps1):
  * When a handoff proof includes `connectionSnapshot`, verify that the recorded `snapshotHash` and `targetFingerprint` match the admitted dispatch plan and that no secret patterns appear in history or decisions.

**References:**
* [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1)
* [squad-src/.github/skills/squad/scripts/Write-SquadFederationHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadFederationHandoff.ps1)
* [squad-src/.github/skills/squad/scripts/Test-SquadTurnCompletion.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadTurnCompletion.ps1)
* [squad-src/.github/skills/squad/references/economy-scribe.md](../../../../../squad-src/.github/skills/squad/references/economy-scribe.md)

**Dependencies:** P04-T01

### [x] P05: Connector File-Drop Pinning, Doctor Diagnostics, and Allowlisted Migrations

**Goals:** Complete the `#298` seam across connector registration, resolution, file-drop execution, restart/resume verification, and Squad Doctor static/runtime diagnostics and migrations.

**Dependencies:** P01, P02, P04

**Changes in the map:** ConnectorEngine (~P05), DoctorEngine (~P05)

#### [x] P05-T01: Pin connection snapshots across connector registration, resolution, file-drop execution, and resume

**Goals:** Replace the `pending-connection-binding-298` placeholder in `Resolve-SquadConnectorDispatch.ps1` with full connection binding resolution, pin `connectionSnapshotHash` and `dispatchIdentityDigest` in `.squad-connector/<taskId>.state.json`, and refuse drifted or newly-bound-without-snapshot in-flight tasks on resume.

**Requirements:** FR-003, FR-004, FR-010, FR-012, NFR-001, NFR-002, NFR-003

**Details:**
* Update [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1), [squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1), [squad-src/.github/skills/squad/scripts/Test-SquadConnectorManifest.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadConnectorManifest.ps1), and [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1):
  * Allow optional `connectionCapabilities` (`requiresConnectionBinding`, `supportedProviders`, `supportsSnapshotPin`) in connector manifests (`1.1`) while still rejecting embedded `connectionBindingId` or credentials in `manifest.json` (connection binding selection remains roster/connections-owned via optional `-ConnectionBindingId` in `Register-SquadConnector.ps1` stored in `connections.json` `defaultBindings.connectors` or the `.ownership.json` sidecar).
* Update [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1):
  * Resolve `-ConnectionBinding` (or connector/member/squad/workspace default from `connections.json`) via `Resolve-SquadConnectionBindingInternal`.
  * Keep roster `bindingId` (`connector:<binding-id>`) distinct from `connectionBindingId`.
  * If a binding is still marked `pending-connection-binding-298` / `target-specific-pending-298`, or if the connector manifest lacks `supportsSnapshotPin` when a strict connection binding is required, fail closed before publishing any request file with `pending-connection-binding-298` or `connection-isolation-unavailable`.
* Update [squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1), [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1), [squad-src/.github/agents/squad/squad-connector.agent.md](../../../../../squad-src/.github/agents/squad/squad-connector.agent.md), [squad-src/.github/skills/squad/references/connector-contract.md](../../../../../squad-src/.github/skills/squad/references/connector-contract.md), and [squad-src/.github/skills/squad/references/connector-role-modes.md](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md):
  * On first publication (`Publish-RequestEnvelope`): embed non-secret `connectionBinding` (`connectionBindingId`, `provider`, `targetFingerprint`, `snapshotHash`, `dispatchIdentityDigest`) in the request metadata when a connection binding is active, and persist `connectionSnapshot`, `connectionSnapshotHash`, and `dispatchIdentityDigest` inside `.squad-connector/<taskId>.state.json`.
  * On resume / result consumption: re-verify the active `connections.json` binding against the pinned `connectionSnapshotHash` and `dispatchIdentityDigest` in `.squad-connector/<taskId>.state.json` BEFORE reading or promoting any external result artifacts.
  * If the binding target, `authRefDigest`, or `snapshotHash` changed while the task was `awaiting`, or if an in-flight task was created without a connection snapshot (`connectionSnapshotHash: null`) and the role/connector now requires an explicit binding in `connections.json`, quarantine the task (`state: "quarantined-connection-drift"`) and return `status: "failed"`, `reasonCode: "connection-identity-drift"` without rehashing or accepting the result envelope.

**References:**
* [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1)
* [squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1)
* [squad-src/.github/skills/squad/scripts/Test-SquadConnectorManifest.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadConnectorManifest.ps1)
* [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1)
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)
* [squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1)
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1)
* [squad-src/.github/agents/squad/squad-connector.agent.md](../../../../../squad-src/.github/agents/squad/squad-connector.agent.md)
* [squad-src/.github/skills/squad/references/connector-contract.md](../../../../../squad-src/.github/skills/squad/references/connector-contract.md)
* [squad-src/.github/skills/squad/references/connector-role-modes.md](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md)

**Dependencies:** P01-T03, P02-T02, P04-T01

#### [x] P05-T02: Extend `Invoke-SquadDoctor.ps1` with brief sanitization, static/runtime connection checks, and allowlisted migrations

**Goals:** Add non-secret static and runtime connection isolation diagnostics to Squad Doctor, sanitize embedded dispatch-brief output, and support allowlisted `connections.json` schema migration under `-Repair template-migration -Confirmed`.

**Requirements:** FR-011, FR-012, NFR-001, NFR-003

**Details:**
* Update [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1), [squad-src/.github/skills/squad/references/doctor.md](../../../../../squad-src/.github/skills/squad/references/doctor.md), and [squad-src/.github/agents/squad/squad-doctor.agent.md](../../../../../squad-src/.github/agents/squad/squad-doctor.agent.md):
  * Add `SquadConnectionBinding.psm1`, `Resolve-SquadConnectionBinding.ps1`, `SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1`, and `references/connection-binding-contract.md` to `$script:RequiredRuntimeRelativePaths`.
  * Sanitize `Test-DoctorRoot`'s embedded `brief` projection so only allowlisted non-secret fields (`status`, `kind`, `dispatchReady`, `routingReady`, `ledgerStatus`, `connectionSummary`) are retained and any string matching `Test-SquadConnectionSecretContent` is redacted (`[REDACTED-SECRET]`).
  * Add `Test-DoctorConnections` per root (and workspace root):
    * **Static checks (always run)**: validate `connections.json` schema (`1.0`), duplicate `bindingId` detection, conflicting defaults across scopes, secret-content rejection, unresolved `pending-connection-binding-298` / `target-specific-pending-298` placeholders, stale namespace lease files, and pending `.squad-connector/*.state.json` tasks whose `connectionSnapshotHash` drifts from current `connections.json`.
    * **Runtime isolation check**: report `isolationCheckStatus` explicitly as one of `not-checked` (default offline check), `unsupported` (host cannot provide strict isolation for configured bindings), `legacy-unisolated` (single-target legacy default in use), or `verified` (when `-CheckConnectionIsolation` is passed and adapter `check-isolation` succeeds). Never report `verified` when runtime isolation was not checked.
  * Extend `-PreviewMigration` and `-Repair template-migration -Confirmed` to upgrade legacy/pre-1.0 connection binding stubs or seed a `1.0` `connections.json` skeleton from legacy workspace metadata with content-hash backup (`connections.json.bak-<sha256>`), while refusing to invent `authRef` values, populate credentials, or re-sign drifted pending connector tasks.

**References:**
* [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1)
* [squad-src/.github/skills/squad/references/doctor.md](../../../../../squad-src/.github/skills/squad/references/doctor.md)
* [squad-src/.github/agents/squad/squad-doctor.agent.md](../../../../../squad-src/.github/agents/squad/squad-doctor.agent.md)
* `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1`
* `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1`

**Dependencies:** P05-T01

### [x] P06: Templates, Bilingual Documentation, Package Synchronization, and Conformance Test Matrix

**Goals:** Update MCP templates, English and French documentation, compatibility checklists, plugin packaging manifests, and Tier 0 / Tier 1 conformance tests to lock every Issue #298 requirement against regression.

**Dependencies:** P01, P02, P03, P04, P05

**Changes in the map:** McpTemplates (~P06), PluginPack (~P06), DocsEnFr (~P06)

#### [x] P06-T01: Update MCP templates, compatibility checklist, and bilingual English/French documentation

**Goals:** Provide per-binding parameterized MCP server template patterns, mark the Issue #298 compatibility gate complete with operational guidance, and keep English and French documentation in lockstep.

**Requirements:** FR-013, FR-014, NFR-005, NFR-006

**Details:**
* Update [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json) and [squad-src/.github/skills/squad/mcp-server.template.json](../../../../../squad-src/.github/skills/squad/mcp-server.template.json):
  * Preserve the baseline `ado` entry for single-target backward compatibility while documenting and illustrating per-binding parameterized server aliases (`ado-<bindingId>`) with explicit organization, optional `--tenant`, and scoped `--domains` arguments, plus clear guidance that `.vscode/mcp.json` aliases must pair with `connections.json` bindings for squad/member/session isolation.
* Update [docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md](../../../../../docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md) to replace the pending `#298` blocker note with the concrete `1.0` `connections.json` binding verification steps and `connectionSnapshotHash` resume checks.
* Update English and French documentation in lockstep:
  * [docs/getting-started.html](../../../../../docs/getting-started.html) and [docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html): Document `connections.json` setup, `authRef` references, and per-squad / per-member binding configuration.
  * [docs/connector.html](../../../../../docs/connector.html) and [docs/fr/connector.html](../../../../../docs/fr/connector.html): Document `connectionBindingId` vs roster `bindingId`, `connectionSnapshotHash` pinning, and fail-closed drift quarantine.
  * [docs/troubleshooting.html](../../../../../docs/troubleshooting.html) and [docs/fr/troubleshooting.html](../../../../../docs/fr/troubleshooting.html): Document all connection reason codes (`connection-binding-not-found`, `connection-binding-ambiguous`, `connection-isolation-unavailable`, `connection-identity-drift`, `pending-connection-binding-298`), Doctor `isolationCheckStatus` states (`not-checked`, `unsupported`, `legacy-unisolated`, `verified`), and safe migration recovery.
* Verify documentation parity via [scripts/docs-content.mjs](../../../../../scripts/docs-content.mjs), [scripts/check-docs.mjs](../../../../../scripts/check-docs.mjs), and [tests/docs/content.test.mjs](../../../../../tests/docs/content.test.mjs).

**References:**
* [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json)
* [squad-src/.github/skills/squad/mcp-server.template.json](../../../../../squad-src/.github/skills/squad/mcp-server.template.json)
* [docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md](../../../../../docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md)
* [docs/getting-started.html](../../../../../docs/getting-started.html)
* [docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html)
* [docs/connector.html](../../../../../docs/connector.html)
* [docs/fr/connector.html](../../../../../docs/fr/connector.html)
* [docs/troubleshooting.html](../../../../../docs/troubleshooting.html)
* [docs/fr/troubleshooting.html](../../../../../docs/fr/troubleshooting.html)
* [scripts/docs-content.mjs](../../../../../scripts/docs-content.mjs)
* [scripts/check-docs.mjs](../../../../../scripts/check-docs.mjs)
* [tests/docs/content.test.mjs](../../../../../tests/docs/content.test.mjs)

**Dependencies:** P05-T02

#### [x] P06-T02: Synchronize `apm.yml`, `Build-SquadPlugin.ps1`, and generated plugin distribution

**Goals:** Register all new connection scripts and reference files in the APM manifest and plugin build script so installed packages and synced plugin trees stay byte-synchronized with `squad-src/`.

**Requirements:** FR-014, NFR-007

**Details:**
* Update [apm.yml](../../../../../apm.yml) and [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1) to include:
  * `squad-src/.github/skills/squad/references/connection-binding-contract.md`
  * `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1`
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1`
  * `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1`
  * `squad-src/.github/skills/squad/scripts/Invoke-SquadProviderAdapter.ps1`
* Run `pwsh -NoProfile -File ./scripts/Build-SquadPlugin.ps1 -Refresh` (or check mode) and verify source headers via `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1`.

**References:**
* [apm.yml](../../../../../apm.yml)
* [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1)
* [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1)
* [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1)

**Dependencies:** P01-T03, P02-T02, P06-T01

#### [x] P06-T03: Add Tier 0 and Tier 1 connection isolation test suites and register in `Tier0TestPlan.psm1`

**Goals:** Cover the complete Issue #298 test matrix across unit, integration, concurrency, restart/resume, connector replay, and security/secret-rejection scenarios.

**Requirements:** FR-001, FR-002, FR-003, FR-004, FR-005, FR-006, FR-007, FR-008, FR-009, FR-010, FR-011, FR-012, FR-015, NFR-001, NFR-002, NFR-004, NFR-008

**Details:**
* Create `tests/tier0/ConnectionIsolation.Tests.ps1` and register it in [tests/tier0/Tier0TestPlan.psm1](../../../../../tests/tier0/Tier0TestPlan.psm1) (`Scope = 'Package'; Shard = 'Contracts'`). Cover:
  * Closed `1.0` `connections.json` schema validation, duplicate JSON key rejection, unknown property rejection, and per-provider `target` validation (`azure-devops`, `github`, `jira`, `azure`, `webhook`, `custom-connector`).
  * Secret-value rejection (`PAT`, `Bearer`, `ghp_`, `eyJ`, URL userinfo, connection strings, command substitution) returning `connection-binding-secret-rejected` with zero secret echo in output.
  * Path traversal (`..`), absolute external path, and symlink/junction reparse-point rejection.
  * Six-level precedence resolution (`request-override` > `connector` > `member` > `squad` > `workspace` > `legacy-default`) and fail-closed non-descent when a higher scope is invalid, unauthorized, or tied (`connection-binding-ambiguous`).
  * Legacy single-target compatibility (`warn:legacy-unisolated-single-target` on verified read-only single target) vs multi-target ambiguity (`legacy-target-ambiguous`) and write-without-binding block.
  * ADO conformance adapter (`Invoke-SquadProviderAdapter.ps1`): organization/tenant/project pinning, read vs write operation allowlist enforcement (`connection-binding-unauthorized-operation`), target mismatch failure (`connection-target-verification-failed`), and host isolation unavailability failure (`connection-isolation-unavailable`).
  * Immutable `connectionSnapshot` and `dispatchIdentityDigest` invariance across model routing and fallback in `New-SquadDispatchPlan.ps1` and `Resolve-SquadModelRoute.ps1`.
* Create `tests/tier1/ConnectionLifecycle.Tests.ps1` (executed by [tests/tier1/Invoke-Tier1Tests.ps1](../../../../../tests/tier1/Invoke-Tier1Tests.ps1) `-SelfCheck`). Cover:
  * **Concurrent same-alias sessions/worktrees**: Two parallel PowerShell jobs / sessions targeting different ADO organizations/projects (`org-alpha/proj-1` vs `org-beta/proj-2`) and two federation members (`member-a` vs `member-b`) acquiring distinct namespace leases (`hve-squad-conn-ns-*.lock`) without cross-session bleed, plus detection of forced mid-run target mutation (`connection-identity-drift`).
  * **Stale lease recovery**: Simulating a crashed session PID and verifying stale lease reclamation without disturbing a live sibling lease.
  * **Restart/resume & connector replay**: Publishing a connector request with pinned `connectionSnapshotHash`, mutating `connections.json` before resume, and verifying `Invoke-SquadConnectorDispatch.ps1` quarantines the task with `connection-identity-drift`; plus verifying that an unbound in-flight task is quarantined when `connections.json` adds a required binding before resume.
  * **Watch & notification boundary**: Verifying `SquadWatch.Delivery.ps1` and `notification-audit.ps1` enforce `work` vs `approval` vs `notify` target separation.
* Update existing suites [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1), [tests/tier0/GetSquadDispatchBrief.Tests.ps1](../../../../../tests/tier0/GetSquadDispatchBrief.Tests.ps1), [tests/tier0/PortableSquadBundle.Tests.ps1](../../../../../tests/tier0/PortableSquadBundle.Tests.ps1), [tests/tier0/SquadDoctor.Tests.ps1](../../../../../tests/tier0/SquadDoctor.Tests.ps1), [tests/tier0/WatchMode.Tests.ps1](../../../../../tests/tier0/WatchMode.Tests.ps1), [tests/tier1/ConnectorResumeIntegrity.Tests.ps1](../../../../../tests/tier1/ConnectorResumeIntegrity.Tests.ps1), [tests/tier1/PortableSquadLifecycle.Tests.ps1](../../../../../tests/tier1/PortableSquadLifecycle.Tests.ps1), and [tests/squad-behavior-contract.md](../../../../../tests/squad-behavior-contract.md) to reflect the resolved `#298` behavior.

**References:**
* [tests/tier0/Tier0TestPlan.psm1](../../../../../tests/tier0/Tier0TestPlan.psm1)
* [tests/tier0/Invoke-Tier0Tests.ps1](../../../../../tests/tier0/Invoke-Tier0Tests.ps1)
* [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1)
* [tests/tier0/GetSquadDispatchBrief.Tests.ps1](../../../../../tests/tier0/GetSquadDispatchBrief.Tests.ps1)
* [tests/tier0/PortableSquadBundle.Tests.ps1](../../../../../tests/tier0/PortableSquadBundle.Tests.ps1)
* [tests/tier0/SquadDoctor.Tests.ps1](../../../../../tests/tier0/SquadDoctor.Tests.ps1)
* [tests/tier0/WatchMode.Tests.ps1](../../../../../tests/tier0/WatchMode.Tests.ps1)
* [tests/tier1/Invoke-Tier1Tests.ps1](../../../../../tests/tier1/Invoke-Tier1Tests.ps1)
* [tests/tier1/ConnectorResumeIntegrity.Tests.ps1](../../../../../tests/tier1/ConnectorResumeIntegrity.Tests.ps1)
* [tests/tier1/PortableSquadLifecycle.Tests.ps1](../../../../../tests/tier1/PortableSquadLifecycle.Tests.ps1)
* [tests/squad-behavior-contract.md](../../../../../tests/squad-behavior-contract.md)
* [tests/tier0/ConnectionIsolation.Tests.ps1](../../../../../tests/tier0/ConnectionIsolation.Tests.ps1)
* [tests/tier1/ConnectionLifecycle.Tests.ps1](../../../../../tests/tier1/ConnectionLifecycle.Tests.ps1)

**Dependencies:** P05-T02, P06-T02

## User Decisions and Requirements

### Confirmed User Direction

* Work on `microsoft/hve-squad#298` (`[squad] Isolate external connections per session, workspace, and squad`) under `squad=issue-298`, `mode=autopilot`, `routing=ranked`.
* The architecture and implementation plan must be **provider-neutral** ("not only be related to ADO but everything") while delivering **Azure DevOps (`azure-devops`) as the first full conformance adapter**.
* Cover all 11 acceptance criteria from Issue #298: closed versioned binding schema; deterministic scope/precedence and fail-closed reasons; immutable dispatch snapshots; reusable adapter isolation contract; init/federation/connector/Watch/model-free operations; non-secret diagnostics/Doctor/migrations; single-target legacy compatibility; unit/integration/concurrency/restart/resume/security test matrix; English and French docs/templates; and generated/package synchronization.
* Distinguish proven repository/script capabilities from host runtime capabilities and ensure unsupported host isolation fails closed (`connection-isolation-unavailable`) rather than being claimed from config aliasing alone.
* Produce only `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` during this Squad Lead planning dispatch without modifying production files.

### Planning Decisions and Feedback

Decision participation mode: `agent-owned` (confirmed `mode=autopilot` squad run; all five architectural design decisions `D1`–`D5` surfaced in [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md) are resolved from repository evidence without open user blockers).

| Decision ID | Group | Status | Owner | Selected Option & Rationale | Evidence | Affected Tasks |
|-------------|-------|--------|-------|-----------------------------|----------|----------------|
| `PD-001` (`D1`) | Binding storage topology | `resolved` | `agent-owned` | Store connection bindings in dedicated versioned `connections.json` files (`.copilot-tracking/squad/workspace-connections.json`, `<squadRoot>/connections.json`, and `<squadRoot>/members/<member>/connections.json`) rather than mutating `state.json` (`1.4`/`1.3`) or overloading `team.md`'s 11-column `## Connector Bindings` table. Keeps `Test-SquadStateJson` backward-compatible and separates role-mode bindings (`bindingId`) from provider connection bindings (`connectionBindingId`). | [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), [squad-src/.github/skills/squad/references/entry-schemas.md](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) | `P01-T01`, `P01-T02`, `P03-T01`, `P03-T02` |
| `PD-002` (`D2`) | Host MCP vs Squad-managed adapter boundary | `resolved` | `agent-owned` | Separate script-enforced target/project/operation/snapshot/lease checks from host-runtime process/credential isolation in `SquadProviderAdapter.psm1`. Never claim that `.vscode/mcp.json` server aliases alone isolate credentials or processes; when `isolationMode: "strict"` or multi-target/write isolation is required and the host cannot prove isolated execution, fail closed with `connection-isolation-unavailable`. | [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json), [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md) | `P02-T01`, `P02-T02`, `P04-T01` |
| `PD-003` (`D3`) | Legacy single-target fallback policy | `resolved` | `agent-owned` | Permit `legacy-default` only at precedence level 6 when no explicit binding is configured for the squad/member/role AND the adapter verifies a single unambiguous read-only target, emitting `warn:legacy-unisolated-single-target`. Any mutating operation (`write`, `approve`, `notify`) when bindings exist or any multi-target/unverifiable ambient configuration fails closed (`legacy-target-ambiguous` / `legacy-target-unverifiable`). | [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md) | `P01-T02`, `P02-T02`, `P06-T03` |
| `PD-004` (`D4`) | Connector envelope & state pinning | `resolved` | `agent-owned` | Keep connector transport `1.1` backward-compatible by adding optional `connectionBinding` metadata in request envelopes and mandatory `connectionSnapshotHash` + `dispatchIdentityDigest` in wrapper-owned `.squad-connector/<taskId>.state.json`. Quarantine (`quarantined-connection-drift`) any in-flight task whose binding changes before resume or that was published unbound before an explicit binding was added. | [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1), [squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1) | `P05-T01`, `P06-T03` |
| `PD-005` (`D5`) | Namespace lease lock placement and lifecycle | `resolved` | `agent-owned` | Place per-namespace lock/lease files (`hve-squad-conn-ns-<16hex>.lock` and `.lease.json`) under a deterministic owner-restricted temp directory (`[IO.Path]::GetTempPath()/hve-squad-conn-leases/`) using exclusive file creation (`FileMode::CreateNew`, `FileShare::None`) with caller `ownerPid` + `ownerStartTimeUtc` + mandatory bounded TTL (`expiresAtUtc`) metadata so crashed sessions' leases can be reclaimed deterministically without dirtying `<squadRoot>` or killing sibling sessions. | [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1), [docs/architecture/issue-298-connection-isolation-council.md](../../../../../docs/architecture/issue-298-connection-isolation-council.md) | `P02-T01`, `P05-T02`, `P06-T03` |
| `PD-006` (`Council`) | Council `Go-With-Conditions` constraints (`C-01`–`C-08` architect, `C-01`–`C-07` cost-manager) | `resolved` | `agent-owned` | Fold all 15 mandatory Council conditions into `P01`–`P06`: trusted `-OverrideSource` and member-scope-bounded `request-override`; `generic-mcp` provider and outbound `@hve-squad/mcp` root scoping; `scriptEnforced` vs `hostRuntimeRequired` separation and `preToolUse` target/write hook validation; partitioned connector discovery/locks and `replace`+`ask` pending-298 check; `squad-bundle.json` and transactional import stub staging; Studio delegation to PowerShell; in-process offline preflight before Cost Preflight and `-ApplyModelRouting`; hot-file and Scribe cold-core byte discipline; `Measure-SquadLedger.ps1 -Verify` compatibility; `apm.yml` preservation with `Packaging.Tests.ps1` / `Invoke-Tier1Tests.ps1` registration; and `AC-GAP-01`–`AC-GAP-06` offline tests. | [docs/architecture/issue-298-connection-isolation-council.md](../../../../../docs/architecture/issue-298-connection-isolation-council.md), [.copilot-tracking/squad/members/issue-298/reviews/council/cost-manager-finding.md](../reviews/council/cost-manager-finding.md) | `P01-T01`..`P06-T03` |

## Planning Readiness and Next Step

| Field | Value |
|-------|-------|
| Planning Execution Status | `Complete` |
| Planning Readiness | `Ready` |
| Decision-Participation Mode | `agent-owned` ( provenance: `mode=autopilot` in parent Squad Coordinator dispatch ) |
| Critique Setting | `skip` ( provenance: parent Squad Coordinator single-artifact constraint on Squad Lead; pre-implementation Council / Squad Challenger runs at the Squad Coordinator stage barrier ) |
| Implement Shape | `single-build` ( single artifact-owning implementation role `developer` -> `Squad Implementor` in [.copilot-tracking/squad/members/issue-298/team.md](../team.md), executed in dependency order `P01` -> `P02` -> `P03` -> `P04` -> `P05` -> `P06`, followed by `tester` -> `Squad Reviewer` ) |
| Open Blockers | `none` |

### Squad Deliverables and Owning Roles

Per [.copilot-tracking/squad/members/issue-298/team.md](../team.md), the active member roster contains `researcher` (`Squad Researcher`), `lead` (`Squad Lead`), `developer` (`Squad Implementor`), `tester` (`Squad Reviewer`), `architect` (`System Architecture Reviewer`), `azure-architect` (`Squad Azure Architect`), `cost-manager` (`Squad Cost Manager`), and `scribe` (`Squad Scribe`). Because all repository code, script, template, documentation, and test deliverables for Issue #298 belong to `developer` (`Squad Implementor`) rather than two or more distinct specialist artifact-owning build roles, the coordinator **Implement Shape** is **`single-build`** (executable as sequential phased dispatches `P01`–`P06` to `Squad Implementor`).

| Order | Batch | Deliverable ID | Deliverable | Owning Role (`team.md`) | Agent | Expected Artifact / Write Set | Dependencies |
|-------|-------|----------------|-------------|-------------------------|-------|-------------------------------|--------------|
| 1 | Done | `DEL-00` | Issue #298 Research Artifact | `researcher` | `Squad Researcher` | [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md) | `none` |
| 2 | Current | `DEL-01` | Issue #298 Implementation Plan | `lead` | `Squad Lead` | `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` | `DEL-00` |
| 3 | Wave 1 (`P01`) | `DEL-02` | Connection Binding Contract & Precedence Resolver | `developer` | `Squad Implementor` | `squad-src/.github/skills/squad/references/connection-binding-contract.md`, `squad-src/.github/skills/squad/scripts/SquadConnectionBinding.psm1`, `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectionBinding.ps1`, plus updates to `SKILL.md`, `00-index.md`, `entry-schemas.md` | `DEL-01` (`P01-T01`..`P01-T03`) |
| 4 | Wave 2 (`P02`) | `DEL-03` | Provider Adapter Contract, Namespace Leases & ADO Conformance Adapter | `developer` | `Squad Implementor` | `squad-src/.github/skills/squad/scripts/SquadProviderAdapter.psm1`, `squad-src/.github/skills/squad/scripts/Invoke-SquadProviderAdapter.ps1` | `DEL-02` (`P02-T01`..`P02-T02`) |
| 5 | Wave 2 (`P03`, parallel-safe with `P02` if split, or sequential after `P02`) | `DEL-04` | Init, Studio, Federation, Promotion & Portability Binding Lifecycle | `developer` | `Squad Implementor` | Updates to `Get-SquadInitContext.ps1`, `SquadCoordinator.psm1`, `Initialize-Squad.ps1`, `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, `Get-SquadRosterExpansionPlan.ps1`, `Expand-SquadRoster.ps1`, `SquadPromotion.psm1`, `Get-SquadPromotionPlan.ps1`, `Promote-SquadFederation.ps1`, `SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`, `Test-SquadPortableBundle.ps1`, `portable-bundle-contract.md`, `squad-initializer.mjs`, `state-reader.mjs`, and init/federation references | `DEL-02` (`P03-T01`..`P03-T02`) |
| 6 | Wave 3 (`P04`) | `DEL-05` | Immutable Dispatch Snapshots, Model-Free Paths, Hooks & Scribe Provenance | `developer` | `Squad Implementor` | Updates to `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadModelRoute.ps1`, `Set-SquadModelRouting.ps1`, `SquadWatch.psm1`, `SquadWatch.Delivery.ps1`, `squad-watch.workflow.yml`, `.github/workflows/squad-watch.yml`, `github-approval-watcher.workflow.yml`, `scripts/plugin-hooks/{dispatch-guards,impactful-action-gate,notification-audit}.{ps1,sh}`, `Write-SquadHandoff.ps1`, `Write-SquadFederationHandoff.ps1`, `Test-SquadTurnCompletion.ps1`, instructions, runtime references, and external-facing agent charters | `DEL-03`, `DEL-04` (`P04-T01`..`P04-T03`) |
| 7 | Wave 4 (`P05`) | `DEL-06` | Connector File-Drop Pinning, Doctor Diagnostics & Migrations | `developer` | `Squad Implementor` | Updates to `SquadBuilder.Common.ps1`, `New-SquadConnector.ps1`, `Test-SquadConnectorManifest.ps1`, `Register-SquadConnector.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`, `Resolve-SquadConnectorHistory.ps1`, `squad-connector.agent.md`, `connector-contract.md`, `connector-role-modes.md`, `Invoke-SquadDoctor.ps1`, `doctor.md`, `squad-doctor.agent.md` | `DEL-05` (`P05-T01`..`P05-T02`) |
| 8 | Wave 5 (`P06`) | `DEL-07` | Templates, Bilingual Docs, Package Sync, Conformance Suite & Changes Record | `developer` | `Squad Implementor` | Updates to `mcp.template.json`, `mcp-server.template.json`, `COMPATIBILITY-CHECKLIST.md`, `docs/{getting-started,connector,troubleshooting}.html`, `docs/fr/{getting-started,connector,troubleshooting}.html`, `apm.yml`, `scripts/Build-SquadPlugin.ps1`, `tests/tier0/Tier0TestPlan.psm1`, `tests/tier0/ConnectionIsolation.Tests.ps1`, `tests/tier1/ConnectionLifecycle.Tests.ps1`, existing Tier 0/1 test files, `tests/squad-behavior-contract.md`, and `.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md` | `DEL-06` (`P06-T01`..`P06-T03`) |
| 9 | Review Stage | `DEL-08` | Implementation Conformance & Code Review | `tester` | `Squad Reviewer` | `.copilot-tracking/squad/members/issue-298/reviews/issue-298-review.md` | `DEL-07` |
| 10 | Every Turn | `DEL-09` | Squad State, History & Ledger Persistence | `scribe` | `Squad Scribe` | `.copilot-tracking/squad/members/issue-298/{state.json,decisions.md,consumption.md,history/*.md}` | Per stage |

### Human Gates, Impactful-Action Gates, Migration, and Rollback

* **Pre-Implementation Council Gate**: Before `P01` implementation begins, the Squad Coordinator evaluates the Council trigger (security/governance + architecture across session/workspace/connector boundaries) and records the Council Verdict via `Write-SquadVerdict.ps1`. No implementer runs on the verdict turn.
* **Impactful-Action Gate**: All implementation work in `P01`–`P06` is local repository code/test authoring; no live Azure deployment, live external backlog mutation, or Doctor `-Repair ... -Confirmed` against consumer production state is executed. Within the product runtime itself, `P04-T02` strengthens the Impactful-Action Gate (`impactful-action-gate.ps1`/`.sh`) so future human approvals display and lock the exact `bindingId` and `targetFingerprint`.
* **Migration & Compatibility**: Existing squads without `connections.json` continue to work unchanged for internal roles and for verified single-target read-only operations (`warn:legacy-unisolated-single-target`). Imported bundles with `target-specific-pending-298` and legacy connectors migrated via `Invoke-SquadDoctor.ps1 -PreviewMigration` / `-Repair template-migration -Confirmed` preserve content-hash backups before any write.
* **Rollback**: Every new script/module (`SquadConnectionBinding.psm1`, `Resolve-SquadConnectionBinding.ps1`, `SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1`) and optional `connections.json` file is additive; reverting the feature branch or removing `connections.json` restores baseline `state.json` `1.4` / `1.3` operation without corrupting history or consumption ledgers.

### Validation and Test Commands

```powershell
# 1. Fast targeted unit/contract verification during P01-P05
Invoke-Pester -Path ./tests/tier0/ConnectionIsolation.Tests.ps1 -Output Detailed
Invoke-Pester -Path ./tests/tier0/ConnectorDispatch.Tests.ps1, ./tests/tier0/GetSquadDispatchBrief.Tests.ps1, ./tests/tier0/PortableSquadBundle.Tests.ps1, ./tests/tier0/SquadDoctor.Tests.ps1, ./tests/tier0/WatchMode.Tests.ps1 -Output Detailed

# 2. Plugin synchronization and source header verification in P06
pwsh -NoProfile -File ./scripts/Build-SquadPlugin.ps1 -Refresh
pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1

# 3. Repository-scoped and Package-scoped Tier 0 conformance
pwsh -NoProfile -File ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Scope Repository -Output Detailed
pwsh -NoProfile -File ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Scope Package -Shard Contracts -Output Detailed

# 4. Tier 1 state/lifecycle self-check (including concurrent sessions & connector resume integrity)
pwsh -NoProfile -File ./tests/tier1/Invoke-Tier1Tests.ps1 -SelfCheck -Output Detailed -Parallel 4

# 5. Bilingual docs build and parity verification
npm test
npm --prefix ./tests/docs test
```

## Goals

* Eliminate cross-session, cross-workspace, cross-squad, and cross-connector external connection bleed across all provider families (`azure-devops`, `github`, `jira`, `azure`, `webhook`, `custom-connector`).
* Establish a closed, versioned (`1.0`), secret-free connection binding contract (`connections.json`) and deterministic six-level precedence resolver (`request-override` -> `connector` -> `member` -> `squad` -> `workspace` -> `legacy-default`) with stable fail-closed reason codes.
* Deliver a reusable provider adapter contract and a complete Azure DevOps (`azure-devops`) conformance adapter that pins organization/tenant/project/operation scope, manages per-namespace leases, and fails closed (`connection-isolation-unavailable`) when host runtime isolation cannot be proven.
* Bind every model-routed subagent dispatch, model-free Watch/approval/notification action, and external connector file-drop exchange to an immutable `connectionSnapshot` and `dispatchIdentityDigest`.
* Provide non-secret diagnostics, runtime isolation reporting (`not-checked`, `unsupported`, `legacy-unisolated`, `verified`), and allowlisted migrations in `Invoke-SquadDoctor.ps1`, backed by bilingual EN/FR documentation and Tier 0 / Tier 1 automated tests.

## Scope and Non-Goals

### In Scope

* Closed `1.0` connection binding schema (`connections.json`), `SquadConnectionBinding.psm1`, `Resolve-SquadConnectionBinding.ps1`, and `connection-binding-contract.md`.
* Reusable provider adapter contract (`SquadProviderAdapter.psm1`, `Invoke-SquadProviderAdapter.ps1`) and full Azure DevOps (`azure-devops`) conformance adapter, plus schema/fingerprint/capability adapters for `github`, `jira`, `azure`, `webhook`, `custom-connector`, and `reference-mock`.
* Single-squad and federation Init, roster expansion, promotion, portable bundle export/import (`connectionBindingRefs` and `target-specific-pending-298`), and HVE Squad Studio connection binding integration.
* Immutable `connectionSnapshot` and `dispatchIdentityDigest` in `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadModelRoute.ps1`, `Set-SquadModelRouting.ps1`, `Write-SquadHandoff.ps1`, `Write-SquadFederationHandoff.ps1`, and `Test-SquadTurnCompletion.ps1`.
* Model-free external operation guards in `SquadWatch.Delivery.ps1`, Watch/approval workflows, plugin hooks (`dispatch-guards`, `impactful-action-gate`, `notification-audit`), instructions, and external-facing agent charters.
* Connector `1.1` file-drop connection snapshot pinning (`Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`, `Register-SquadConnector.ps1`), restart/resume drift quarantine, and Doctor static/runtime checks and migrations (`Invoke-SquadDoctor.ps1`).
* MCP templates (`mcp.template.json`, `mcp-server.template.json`), `COMPATIBILITY-CHECKLIST.md`, bilingual EN/FR documentation, `apm.yml` / `Build-SquadPlugin.ps1` sync, and Tier 0 / Tier 1 test suites.

### Out of Scope

* Modifying the VS Code or Copilot CLI host binary to add native OS-level containerization for MCP servers (the adapter detects host capabilities and fails closed with `connection-isolation-unavailable` when the host runtime cannot isolate).
* Storing, encrypting, or brokering raw secrets, PATs, or OAuth tokens inside `.copilot-tracking/squad/` or portable bundles (bindings store only opaque `authRef` identifiers).
* Live Tier 1 benchmark runs that spend Copilot API tokens during pull-request validation (PR validation uses deterministic Tier 0 and Tier 1 `-SelfCheck` suites).

## Functional Requirements

| ID | Requirement | Priority | Verification |
|----|-------------|----------|--------------|
| `FR-001` | Closed versioned `1.0` `connections.json` schema with typed per-provider `target` fields (`azure-devops`, `github`, `jira`, `azure`, `webhook`, `custom-connector`), opaque `authRef`, `allowedRoles`, `allowedConnectors`, `allowedOperations`, and `isolationMode`, rejecting unknown or duplicate JSON keys (`connection-binding-invalid-schema`). | Must | `P01-T01`, `P01-T02`, `P06-T03` |
| `FR-002` | Deterministic six-level scope precedence (`request-override` -> `connector` -> `member` -> `squad` -> `workspace` -> `legacy-default`) that never silently falls back to a lower scope when a higher applicable scope is invalid, unauthorized, missing `authRef`, or ambiguous (`connection-binding-ambiguous`). | Must | `P01-T02`, `P01-T03`, `P04-T01`, `P06-T03` |
| `FR-003` | Stable machine-readable fail-closed reason codes across all resolvers, adapters, connectors, and Doctor checks (`connection-binding-not-found`, `connection-binding-ambiguous`, `connection-binding-unauthorized-role`, `connection-binding-unauthorized-connector`, `connection-binding-unauthorized-operation`, `connection-binding-invalid-schema`, `connection-binding-secret-rejected`, `connection-binding-authref-unavailable`, `connection-target-verification-failed`, `connection-isolation-unavailable`, `connection-identity-drift`, `legacy-target-ambiguous`, `legacy-target-unverifiable`, `pending-connection-binding-298`). | Must | `P01-T01`, `P01-T02`, `P01-T03`, `P06-T03` |
| `FR-004` | Immutable `connectionSnapshot` (`snapshotHash`, `targetFingerprint`, `authRefDigest`, `namespaceKey`, `dispatchIdentityDigest`) computed at dispatch-plan admission and verified before execution, after model routing/fallback, at connector resume, and at turn completion. | Must | `P01-T02`, `P04-T01`, `P04-T03`, `P05-T01`, `P06-T03` |
| `FR-005` | Reusable provider adapter contract (`SquadProviderAdapter.psm1` / `Invoke-SquadProviderAdapter.ps1`) supporting `discover-capabilities`, `resolve-auth-ref`, `verify-target`, `acquire-namespace-lease`, `prepare-isolated-launch`, `validate-invocation`, `release-namespace-lease`, and `check-isolation` with per-namespace lease locking (`hve-squad-conn-ns-<16hex>.lock`). | Must | `P02-T01`, `P02-T02`, `P06-T03` |
| `FR-006` | Azure DevOps (`azure-devops`) conformance adapter that pins `organization`, optional `--tenant`, `project`, and read/write `--domains` / tool allowlists, verifies target identity, and blocks cross-project or unauthorized write calls (`connection-binding-unauthorized-operation`, `connection-target-verification-failed`). | Must | `P02-T02`, `P04-T02`, `P06-T03` |
| `FR-007` | Explicit separation of proven script-enforced checks from host runtime capabilities, failing closed with `connection-isolation-unavailable` whenever `isolationMode: "strict"` (or multi-target / write isolation) requires process or credential separation that the active host cannot provide. | Must | `P02-T01`, `P02-T02`, `P04-T01`, `P06-T03` |
| `FR-008` | Lifecycle support for `connections.json` across single-squad Init, federation Init, roster expansion, single-to-federation promotion, HVE Squad Studio (`squad-initializer.mjs`, `state-reader.mjs`), and portable bundle export/import (`connectionBindingRefs` and `target-specific-pending-298` mapping). | Must | `P03-T01`, `P03-T02`, `P06-T03` |
| `FR-009` | Model-free external operation isolation across `SquadWatch.Delivery.ps1`, `squad-watch.workflow.yml`, `github-approval-watcher.workflow.yml`, `dispatch-guards`, `impactful-action-gate`, and `notification-audit`, keeping `work`, `approval`, and `notify` bindings distinct. | Must | `P04-T02`, `P06-T03` |
| `FR-010` | Connector `1.1` file-drop connection pinning (`connectionBindingId` distinct from roster `bindingId`), storing `connectionSnapshotHash` and `dispatchIdentityDigest` in `.squad-connector/<taskId>.state.json` and quarantining drifted or newly-bound-without-snapshot pending tasks on resume (`connection-identity-drift`). | Must | `P05-T01`, `P06-T03` |
| `FR-011` | Non-secret diagnostics and Squad Doctor (`Invoke-SquadDoctor.ps1`) checks covering brief output sanitization, static `connections.json` validation, pending connector drift detection, explicit `isolationCheckStatus` (`not-checked`, `unsupported`, `legacy-unisolated`, `verified`), and allowlisted `-Repair template-migration -Confirmed`. | Must | `P04-T03`, `P05-T02`, `P06-T03` |
| `FR-012` | Backward compatibility for existing single-target unbound squads (emitting `warn:legacy-unisolated-single-target` only when a single unambiguous read-only target is verified, while blocking ambiguous targets and unbound writes). | Must | `P01-T02`, `P02-T02`, `P03-T01`, `P05-T01`, `P05-T02`, `P06-T03` |
| `FR-013` | Updated `mcp.template.json`, `mcp-server.template.json`, `COMPATIBILITY-CHECKLIST.md`, and synchronized English (`docs/*.html`) and French (`docs/fr/*.html`) documentation. | Must | `P06-T01` |
| `FR-014` | Complete registration and synchronization of new scripts and references across `apm.yml`, `scripts/Build-SquadPlugin.ps1`, `SKILL.md`, and `references/00-index.md`. | Must | `P01-T01`, `P06-T02` |
| `FR-015` | Automated Tier 0 and Tier 1 test coverage across all 11 Issue #298 acceptance criteria, including concurrent same-alias sessions/worktrees, stale lease reclamation, restart/resume drift, connector replay, and secret/path rejection. | Must | `P06-T03` |

## Non-Functional Requirements

| ID | Requirement | Category | Verification |
|----|-------------|----------|--------------|
| `NFR-001` | **Zero secret persistence or echo**: No raw token, PAT, password, authorization header, private key, or secret URL may be stored in `connections.json`, `.squad-connector/*.json`, history, decisions, Doctor receipts, or CLI output (`connection-binding-secret-rejected`). | Security | `P01-T02`, `P04-T03`, `P05-T02`, `P06-T03` |
| `NFR-002` | **Deterministic hashing and canonicalization**: `targetFingerprint`, `snapshotHash`, `namespaceKey`, and `dispatchIdentityDigest` must be byte-deterministic across Windows, macOS, and Linux under PowerShell 7.4+. | Reliability | `P01-T02`, `P02-T01`, `P06-T03` |
| `NFR-003` | **Path containment and reparse-point safety**: Every binding file, lease directory, backup file, and connector state path must resolve inside the authorized workspace/squad root and reject `..` traversal, symlinks, and junctions. | Security | `P01-T02`, `P02-T01`, `P03-T02`, `P05-T02`, `P06-T03` |
| `NFR-004` | **Concurrency safety and stale-lease recovery**: Namespace lease locks (`hve-squad-conn-ns-<16hex>.lock`) must prevent concurrent conflicting target use in the same namespace while reclaiming dead-PID leases without terminating sibling sessions. | Concurrency | `P02-T01`, `P06-T03` |
| `NFR-005` | **Bilingual documentation parity**: English (`docs/*.html`) and French (`docs/fr/*.html`) pages must remain structurally and semantically synchronized and pass `npm test` and `npm --prefix ./tests/docs test`. | Documentation | `P06-T01` |
| `NFR-006` | **Hot-file and agent character budget compliance**: Changes to `SKILL.md`, `00-index.md`, `coordinator-runtime.md`, `federation-runtime.md`, and agent `.agent.md` files must stay within `HotFileBudget.Tests.ps1` and `Packaging.Tests.ps1` byte/character caps. | Performance | `P01-T01`, `P04-T02`, `P06-T02` |
| `NFR-007` | **Package and plugin parity**: `apm.yml`, `squad-src/`, and the generated plugin output from `scripts/Build-SquadPlugin.ps1` must pass `Packaging.Tests.ps1` and `Build-SquadPlugin.Tests.ps1`. | Packaging | `P06-T02`, `P06-T03` |
| `NFR-008` | **Model-free PR gate execution**: All new Tier 0 and Tier 1 `-SelfCheck` tests must execute deterministically offline without live external credentials or paid model calls. | Testability | `P06-T03` |

## Risks and Open Questions

### Risks

| ID | Risk | Severity | Mitigation | Affected Tasks |
|----|------|----------|------------|----------------|
| `R-001` | Host MCP clients (VS Code / Copilot CLI) may share a single background `@azure-devops/mcp` process when only `.vscode/mcp.json` server names differ. | High | `SquadProviderAdapter.psm1` separates script-enforced checks from host runtime capabilities and fails closed with `connection-isolation-unavailable` when strict multi-target or write isolation is required on a host that cannot prove isolated process/credential execution. | `P02-T01`, `P02-T02`, `P04-T01` |
| `R-002` | Adding connection fields directly to `state.json` would break `Test-SquadStateJson` (`1.4`/`1.3`) and existing Tier 0/1 fixtures. | High | Store bindings in dedicated `connections.json` files and record non-secret connection provenance in `history/<agent>.md` and handoff proofs while keeping `state.json` schema unchanged. | `P01-T01`, `P01-T02`, `P03-T01`, `P04-T03` |
| `R-003` | Confusion between roster role-mode `bindingId` (`team.md`) and external provider `bindingId` (`connections.json`). | Medium | Use `connectionBindingId` whenever referenced in connector dispatch, handoff receipts, or portable bundle manifests, and enforce distinct validation in `Resolve-SquadConnectorDispatch.ps1`. | `P01-T01`, `P05-T01`, `P06-T01` |
| `R-004` | Crashed sessions could leave stale `hve-squad-conn-ns-<16hex>.lock` files blocking subsequent turns, or aggressive cleanup could kill a live sibling session. | Medium | Record owning `pid`, `processStartTimeUtc`, and `generation` in `.lease.json`; reclaim only when the owning PID is dead or start time mismatches, and never terminate external processes not owned by the current lease generation. | `P02-T01`, `P05-T02`, `P06-T03` |
| `R-005` | In-flight `.squad-connector/<taskId>.state.json` tasks created before a `connections.json` binding change could resume against a different external target. | High | Pin `connectionSnapshotHash` and `dispatchIdentityDigest` at request publication and quarantine (`quarantined-connection-drift` / `connection-identity-drift`) on mismatch or when an unbound task resumes after a binding becomes required. | `P05-T01`, `P06-T03` |
| `R-006` | Verbose prose additions to `SKILL.md`, `coordinator-runtime.md`, or `.agent.md` charters could breach `HotFileBudget.Tests.ps1` or agent body size caps. | Medium | Place detailed connection schema and adapter rules in `references/connection-binding-contract.md` and keep hot-file and agent charter edits concise. | `P01-T01`, `P04-T02`, `P06-T02` |

### Open Questions

| ID | Question | Status | Owner | Resolution / Notes | Affected Tasks |
|----|----------|--------|-------|--------------------|----------------|
| `OQ-001` | None — all architectural decisions (`PD-001`..`PD-005`) are resolved from repository evidence and Issue #298 acceptance criteria. | `resolved` | `agent-owned` | Proceed to Council Verdict and phased implementation (`P01`–`P06`). | `P01-T01`..`P06-T03` |

## Dependencies

| ID | Dependency | Kind | Status | Impact & Affected Tasks |
|----|------------|------|--------|-------------------------|
| `D-001` | PowerShell 7.4+ (`pwsh`) runtime and `.NET` `System.Text.Json` / `System.Security.Cryptography.SHA256` | Runtime | Available | Used by all squad scripts (`P01-T02`..`P06-T03`). |
| `D-002` | Existing portability and path/lock primitives in [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1), and [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1) | Internal Code | Available | Reused for canonical JSON parsing, duplicate-key rejection, reparse-point checks, and atomic locking (`P01-T02`, `P02-T01`, `P03-T02`). |
| `D-003` | Existing `#298` seams in [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1), [squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1), [squad-src/.github/skills/squad/references/portable-bundle-contract.md](../../../../../squad-src/.github/skills/squad/references/portable-bundle-contract.md), and [docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md](../../../../../docs/templates/connector-example/COMPATIBILITY-CHECKLIST.md) | Internal Seam | Available | Replaced/completed in `P03-T02`, `P05-T01`, and `P06-T01`. |
| `D-004` | Pester 5.7.1+ and Node.js test runner (`npm test`) | Test Harness | Available | Used for Tier 0, Tier 1 `-SelfCheck`, and docs parity validation (`P06-T01`, `P06-T03`). |

## Sources

| ID | Source | Kind | Status | Consumed By |
|----|--------|------|--------|-------------|
| `S-001` | `microsoft/hve-squad#298` (`[squad] Isolate external connections per session, workspace, and squad`) | GitHub Issue | Active | `P01-T01`..`P06-T03` |
| `S-002` | [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md) | Research Artifact | Complete | `P01-T01`..`P06-T03` |
| `S-003` | [.copilot-tracking/squad/members/issue-298/team.md](../team.md), [.copilot-tracking/squad/members/issue-298/state.json](../state.json), [.copilot-tracking/squad/members/issue-298/decisions.md](../decisions.md) | Squad State | Active | `P01-T01`..`P06-T03` |
| `S-004` | [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json) and [squad-src/.github/skills/squad/mcp-server.template.json](../../../../../squad-src/.github/skills/squad/mcp-server.template.json) | Repository Template | Active | `P02-T02`, `P06-T01` |
| `S-005` | [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md) and [squad-src/.github/instructions/squad/squad-notifications.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-notifications.instructions.md) | Repository Instructions | Active | `P01-T01`, `P02-T02`, `P04-T02` |
| `S-006` | [squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1) and [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) | Repository Scripts | Active | `P04-T01`, `P05-T02` |
| `S-007` | [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) and [squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1) | Repository Scripts | Active | `P05-T01`, `P06-T03` |
| `S-008` | [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1), [squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1), and [squad-src/.github/skills/squad/references/portable-bundle-contract.md](../../../../../squad-src/.github/skills/squad/references/portable-bundle-contract.md) | Repository Scripts & Contract | Active | `P01-T02`, `P03-T02`, `P06-T03` |
| `S-009` | [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1) and [squad-src/.github/skills/squad/references/doctor.md](../../../../../squad-src/.github/skills/squad/references/doctor.md) | Repository Script & Reference | Active | `P05-T02`, `P06-T03` |
| `S-010` | [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1), [apm.yml](../../../../../apm.yml), [tests/tier0/Tier0TestPlan.psm1](../../../../../tests/tier0/Tier0TestPlan.psm1), and [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1) | Packaging & Conformance | Active | `P06-T02`, `P06-T03` |
| `S-011` | Business sources search (`**/.adr-config.yml`, `^(brd_id|prd_id):`) | Repository Search | Verified (`no relevant business sources found`) | `P01-T01`..`P06-T03` |

## Critique Disposition

### Critique Summary

| Field | Value |
|-------|-------|
| Critique Setting | `skip` |
| Setting Provenance | Parent Squad Coordinator dispatch boundary (`Produce exactly .copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md. Do not implement code and do not edit outside that exact artifact.`) |
| Execution Status | `skipped` |
| Verdict | `N/A (skipped by parent Squad Coordinator contract; pre-implementation Council / Squad Challenger review runs as the next coordinator-owned stage)` |
| Critique Artifact | `none` |

### Critique Findings

No `rpi-plan-critique` artifact was written during this Squad Lead turn because the calling Squad Coordinator restricted writes to `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` and schedules Council / Squad Challenger review at the squad stage barrier. Test ownership, canonical and generated targets, exact removals (`none`), and semantic-vs-regression coverage are locked in `P06-T02` and `P06-T03`.

## Artifact Self-Check

* [x] Single plan artifact written at `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` with no `applyTo` frontmatter and no edits outside this file.
* [x] Exact template section order preserved (`Executive Summary`, `What You May Not Know`, `Phase Checklist` with `Before`/`After` Mermaid change maps, `User Decisions and Requirements`, `Planning Readiness and Next Step`, `Goals`, `Scope and Non-Goals`, `Functional Requirements`, `Non-Functional Requirements`, `Risks and Open Questions`, `Dependencies`, `Sources`, `Critique Disposition`, `Artifact Self-Check`, `Follow-Up Items`, `Handoff`).
* [x] Every phase (`P01`–`P06`) has `Goals:`, `Dependencies:`, and `Changes in the map:` matching the `After` diagram tags.
* [x] Every task (`P01-T01`..`P06-T03`) has `Goals:`, `Requirements:`, `Details:`, `References:`, and `Dependencies:` blocks in order, citing `FR-nnn`/`NFR-nnn` IDs without forbidden per-task sub-blocks, `#file:` directives, or line numbers.
* [x] All existing repository files use valid plan-relative Markdown links (`../../../../../...` or `../...`) and all not-yet-created files stay in backticks.
* [x] All 11 Issue #298 acceptance criteria, provider-neutral architecture, ADO first conformance adapter, and host-vs-script capability separation are covered.

## Follow-Up Items

* **Live host runtime isolation conformance for non-ADO MCP servers (`github`, `jira`, `@azure/mcp`)**: Phase `P02` implements the provider-neutral adapter contract, target schema validation, and fail-closed `connection-isolation-unavailable` guard for all providers alongside the full `azure-devops` conformance adapter. Deeper provider-specific MCP launch flag adapters for `@azure/mcp`, `github-mcp-server`, and Jira MCP servers can be expanded in follow-up work as those upstream MCP servers expose per-session credential/tenant launch flags.

## Handoff

* **Target Stage**: Pre-implementation Council / Squad Implementor (`developer`) under `.copilot-tracking/squad/members/issue-298`.
* **Plan Artifact**: `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md`
* **Research Evidence**: [.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md](../research/2026-12-01/issue-298-research.md)
* **Downstream Changes Record Path**: `.copilot-tracking/squad/members/issue-298/changes/issue-298-changes.md`
* **Continuation**: Return control to the Squad Coordinator in `mode=autopilot` (`routing=ranked`). Once the Scribe records the planning turn and any required Council gate passes, the coordinator dispatches `Squad Implementor` (`single-build` across `P01`–`P06`) followed by `Squad Reviewer`.
