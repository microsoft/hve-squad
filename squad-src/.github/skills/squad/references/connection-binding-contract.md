---
name: squad-connection-binding-contract
description: "Authoritative contract for connections.json (1.0), provider target schemas, six-level precedence resolution, immutable dispatch snapshots, namespace leases, and fail-closed reason codes."
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "1.0"
  last_updated: "2026-12-01"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# External Connection Binding and Isolation Contract (`1.0`)

This reference defines the closed `1.0` schema for `connections.json`, deterministic six-level scope precedence, immutable dispatch and connector snapshots, provider adapter capability boundaries, per-namespace lease locking, and fail-closed reason codes for external capabilities across sessions, workspaces, squads, federation members, and external connectors.

## 1. Storage Topology and Separation of Concerns

Connection bindings live in dedicated versioned JSON files rather than in `state.json` (`1.4` single-squad / `1.3` federation) or the 11-column `## Connector Bindings` table in `team.md`:

* **Workspace scope**: `.copilot-tracking/squad/workspace-connections.json` (`scope: "workspace"`)
* **Single-squad or federation root scope**: `<squadRoot>/connections.json` (`scope: "squad"`)
* **Federation member scope**: `<squadRoot>/members/<member>/connections.json` (`scope: "member"`)

Two distinct binding identifier namespaces coexist by design:

* **`bindingId` in `team.md` (`## Connector Bindings`)**: Identifies a work-role binding (`connector:<binding-id>`) that attaches an external connector in `replace` or `add` mode.
* **`bindingId` in `connections.json` (referenced externally as `connectionBindingId`)**: Identifies a provider-neutral external target and credential reference (for example `ado-alpha-core`, `gh-work-main`, `azure-prod-rg`). Whenever a connection binding is referenced inside connector envelopes, `.ownership.json` sidecars, portable bundle manifests (`squad-bundle.json`), or dispatch plans, the field name is `connectionBindingId`.

## 2. Closed `connections.json` (`1.0`) Schema

Every `connections.json` or `workspace-connections.json` file is parsed as strict UTF-8 JSON with duplicate-key rejection (`connection-binding-invalid-schema`).

### 2.1 Top-Level Object Keys (Closed)

| Property | Type | Required | Constraints |
|----------|------|----------|-------------|
| `schemaVersion` | `string` | Yes | Literal `"1.0"` |
| `scope` | `string` | Yes | `"workspace"`, `"squad"`, or `"member"` (must match the file's location) |
| `defaultBindings` | `object` | No | Closed optional map containing `roles`, `connectors`, `capabilities`, and/or `providers` string maps (`key -> bindingId`) |
| `bindings` | `array` | Yes | Array of closed binding objects with unique `bindingId` values within the file |

### 2.2 Binding Object Keys (Closed)

| Property | Type | Required | Constraints |
|----------|------|----------|-------------|
| `bindingId` | `string` | Yes | Matches `^[a-z0-9]+(?:-[a-z0-9]+)*$` (1–64 chars) |
| `provider` | `string` | Yes | One of `"azure-devops"`, `"github"`, `"jira"`, `"azure"`, `"webhook"`, `"custom-connector"`, `"generic-mcp"` (plus `"reference-mock"` in offline test harnesses) |
| `serverId` | `string` | Yes | Logical MCP server alias or adapter endpoint identifier matching `^[A-Za-z0-9._:-]{1,128}$` |
| `target` | `object` | Yes | Closed provider-specific target object (see §2.3) |
| `authRef` | `string` | Yes | Named host/environment/vault credential reference matching `^[A-Za-z0-9._:-]{1,128}$` (never a raw token, secret, URL userinfo, or command substitution) |
| `allowedRoles` | `array<string>` | Yes | Non-empty list of authorized squad role IDs or `["*"]` |
| `allowedConnectors` | `array<string>` | No | List of authorized connector IDs or `["*"]` (defaults to `[]`) |
| `allowedOperations` | `array<string>` | Yes | Non-empty subset of `"read"`, `"write"`, `"approve"`, `"notify"`, `"diagnose"` |
| `isolationMode` | `string` | No | `"strict"` (default) or `"legacy-single-target"` (valid only when `allowedOperations` contains no mutating operation `write`, `approve`, `notify`) |
| `status` | `string` | No | `"active"` (default), `"pending-connection-binding-298"`, or `"target-specific-pending-298"` |
| `metadata` | `object` | No | Closed optional object with `description` (`string`) and/or `updatedAt` (ISO-8601 UTC `string`) |

### 2.3 Closed Per-Provider `target` Schemas

No `target` field may contain path traversal (`..`), NUL bytes, control characters, shell substitutions (`$(...)`, `` `...` ``), URL userinfo (`user:pass@`), or secret token patterns:

| Provider | Required `target` Keys | Optional `target` Keys | Additional Constraints |
|----------|------------------------|------------------------|------------------------|
| `azure-devops` | `organization`, `project` | `tenant`, `repository` | `organization` matches `^[A-Za-z0-9][A-Za-z0-9-]{0,62}$`; `project` matches `^[^/\\:\x00-\x1F]{1,64}$`; `tenant` is UUID or verified domain |
| `github` | `host`, `account`, `repository`, `purpose` | — | `purpose` is `"work"` or `"approval"` (enforces separation between code/PR work and remote gate approval issues) |
| `jira` | `site`, `projectKey` | `account` | `projectKey` matches `^[A-Z][A-Z0-9_]{1,31}$` |
| `azure` | `tenantId`, `subscriptionId` | `resourceGroup`, `environment` | `tenantId` and `subscriptionId` match UUID format or verified identifier |
| `webhook` | `endpointHost`, `channelId`, `purpose` | — | `purpose` is literal `"notify"` |
| `custom-connector` | `connectorId`, `endpointNamespace`, `targetId` | — | Matches registered connector identity when used by a connector |
| `generic-mcp` | `serverName`, `endpointNamespace`, `targetScope` | `resourceId` | Covers non-ADO MCP servers (Figma, Work IQ, Foundry, GitHub MCP, custom MCP servers) |
| `reference-mock` | `namespace`, `targetId` | `tenant` | Offline deterministic conformance adapter only |

## 3. Six-Level Deterministic Scope Precedence

When resolving a connection binding for a capability, provider, role, or connector, `Resolve-SquadConnectionBindingInternal` evaluates scopes in strict order from highest (1) to lowest (6):

1. **`request-override`**: Explicit `connection=<binding-id>` or role-scoped `connection:<role>=<binding-id>` passed via `-RequestedConnectionBinding`.
   * **Trust boundary**: Honored only when `-OverrideSource` is `"interactive"` or `"workflow"`. Any override originating from `"unattended-data"` (such as Watch Mode issue/PR/comment text or `<<<DATA ... DATA>>>` blocks) is rejected fail-closed with `connection-binding-unauthorized-role`.
   * **Scope boundary**: A request override may select only a binding defined in the active `member`, active `squad`, or `workspace` scope hierarchy and authorized for the requesting role/connector/operation. It can never select a sibling federation member's binding.
2. **`connector`**: Explicit `connectionBindingId` bound to the active connector in `connections.json` (`defaultBindings.connectors.<connectorId>`) or `.ownership.json`.
3. **`member`**: `.copilot-tracking/squad/members/<member>/connections.json` (`scope: "member"`).
4. **`squad`**: `<squadRoot>/connections.json` (`scope: "squad"`).
5. **`workspace`**: `.copilot-tracking/squad/workspace-connections.json` (`scope: "workspace"`).
6. **`legacy-default`**: Fallback when **no** `connections.json` file in the active hierarchy configures bindings for the requested provider/capability/role. Permitted only for non-mutating (`read` / `diagnose`) operations when the provider adapter proves a single unambiguous target (`warn:legacy-unisolated-single-target`). Any mutating operation (`write`, `approve`, `notify`) or multi-target/unverifiable ambient environment fails closed (`legacy-target-ambiguous` or `legacy-target-unverifiable`).

**No silent descent**: If a higher applicable scope file exists and is malformed (`connection-binding-invalid-schema`), contains secret material (`connection-binding-secret-rejected`), names an unknown or pending binding (`connection-binding-not-found`, `pending-connection-binding-298`), has multiple matching candidate bindings without an explicit default (`connection-binding-ambiguous`), or denies the active role/connector/operation (`connection-binding-unauthorized-role`, `connection-binding-unauthorized-connector`, `connection-binding-unauthorized-operation`), resolution **stops immediately and fails closed** at that scope without falling back to a lower scope.

### 3.1 Remote Approval Issue Binding

Before mutating a `github-issue` approval issue, resolve one active GitHub binding in the initiating work checkout for `target.purpose: approval` and operation `approve`. Reuse an open issue only when its complete marker identity below already matches; otherwise create a new issue and preserve the old issue unchanged.

```text
Work Squad Repository: <owner/repo>
Work Squad Ref: <full-commit-sha>
Work Squad Connection Path: <validated-connections-json-path>
Target: <approval-owner/repo>
Connection Purpose: approval
Connection Binding: <bindingId>
Connection Auth Ref: <validated-authRef>
Approver: @<handle>
```

The watcher reads the pinned work repository/ref/path to validate the admitted identity, then reloads the same binding and notification state from the work repository's current trusted default branch. Both pinned identity and current policy must match; the approval repository is never the configuration authority. Missing markers, path/ref drift, later disabling or revocation, disabled or unauthorized bindings, unavailable cross-repository reads, and credential-reference drift block the relay; retain the in-chat gate. Marker values are identity references, never credentials or authorization by themselves.

## 4. Fingerprints, Session Identity, and Immutable Dispatch Snapshots

* **`targetFingerprint`**: Deterministic `sha256:<64hex>` over canonical UTF-8 JSON `{ provider, serverId, target }` with keys sorted ordinal-asciibetical.
* **`authRefDigest`**: Deterministic `sha256:<64hex>` over `authRef:<provider>:<authRef>` (never over the secret value itself).
* **Session Scope Derivation**: When `-SessionId` is omitted by the caller, `SquadConnectionBinding.psm1` derives a deterministic host-process session identifier (`session-host-<16hex>`) from `(parentOrCurrentPid, processStartTimeUtc, canonicalWorkspaceRoot)`. Untrusted prompt-text session strings are never accepted as resume authority.
* **`namespaceKey`**: Deterministic `ns-<16hex>` derived from `(sessionId, workspaceRootDigest, squadRootRel, memberName, bindingId, targetFingerprint, authRefDigest, adapterVersion)`.
* **Immutable `connectionSnapshot`**: Contains `schemaVersion` (`"1.0"`), `bindingId`, `provider`, `serverId`, `scope`, `target`, `targetFingerprint`, `authRef`, `authRefDigest`, `allowedRoles`, `allowedConnectors`, `allowedOperations`, `isolationMode`, `sessionId`, `workspaceRootDigest`, `squadRootRel`, `memberName`, `namespaceKey`, `snapshotHash` (`sha256:<64hex>`), and `dispatchIdentityDigest` (`sha256:<64hex>` binding the unit's role/stage/capability to `snapshotHash`). Model routing, economy fallback, or retry preserves `snapshotHash` unchanged; any mutation raises `connection-identity-drift`. Connector publication and planning carry this full snapshot, and the snapshot's `bindingId` remains evidence rather than becoming a new request override.

## 5. Provider Adapter Capabilities, Namespace Leases, and Bounded Caches

`SquadProviderAdapter.psm1` separates **script-enforced guarantees** from **host-runtime isolation requirements**:

* **`scriptEnforced`**: `targetSchemaValidation`, `projectParameterPinning`, `operationAllowlist`, `snapshotIntegrity`, `namespaceLeaseLock`.
* **`hostRuntimeRequired`**: `perNamespaceProcessLaunch`, `isolatedAuthRefResolution`, `liveTargetIdentityProbe`.
* **Direct Host MCP vs Adapter Mediation**: `.vscode/mcp.json` server aliases alone do not isolate OS processes or credential caches. When `isolationMode: "strict"` (or multi-target/write isolation) is active, direct unmediated host MCP calls without verified hook/adapter isolation fail closed with `connection-isolation-unavailable`.
* **Hook Scope**: The presence of `.copilot-tracking/squad/` state is discovery evidence, not proof that a tool call belongs to Squad. Hook enforcement applies only when trusted host context identifies a Squad agent, explicit Squad root/snapshot, active session lease, or HVE adapter process. Hosts add `agentId` and `agentType` only to hooks that fire inside a subagent, so a root-agent Squad session, such as the Squad Coordinator's own calls, is recognized through the HVE adapter environment (`HVE_SQUAD_SESSION_ID`, `HVE_SQUAD_CONNECTION_BINDING`, `HVE_SQUAD_SQUAD_ROOT`), an active namespace lease for the host `sessionId` (such as the lease `launch-isolated-host` acquires), or a **session marker**. The session's first unambiguous Squad signal writes the marker: a `task` dispatch of a Squad agent, which includes every `hve-squad:` plugin agent (dispatch guard), or a `bash`/`powershell` command that runs a script from the installed `squad` skill's `scripts/` folder (impactful-action gate); reading such a script is not a signal. The marker is `hve-squad-session-<sha256 of the sessionId>.json` under the lease root (`HVE_SQUAD_LEASE_ROOT`, else the temp `hve-squad-conn-leases` folder), is written atomically, stores only the digest, and expires four hours after the latest signal, which each new signal renews. Until it expires, every call with that `sessionId` is Squad-managed, including calls from a non-Squad subagent dispatched in the session. Squad state on disk never writes a marker; a session with none of these signals is standalone. Standalone Copilot App, MCP, CLI, and subagent calls retain the host/provider's normal permissions. The hooks never grant permission: a call they do not deny or escalate gets `{}`, so the host's own permission prompts apply inside Squad sessions too. In Squad sessions the impactful-action gate also denies shell commands that would print environment secrets (`connection-secret-read-blocked`), such as environment listings or a token variable echoed to output. Hooks read tool arguments only after ownership is established, so host tools that pass raw text, such as `apply_patch`, are never blocked outside Squad, while a Squad-managed provider call whose arguments are not a JSON object fails closed. The plugin's dispatch guard does not match host built-in tools, and it decides ownership before any runtime starts with a pre-check that is broader than the evaluators' own check: a call with no Squad signal gets `{}` without starting `pwsh` or `node`. On Windows its hook command runs `dispatch-guards-entry.ps1` under Windows PowerShell 5.1, which passes a call that may be Squad-managed to `dispatch-guards.ps1` under PowerShell 7.4 or later and denies it with install guidance when no such `pwsh` is available. The Bash wrapper runs the same pre-check before `pwsh` and `node`, and its no-runtime fallback denies only a call that may be Squad-managed. A missing binding on an interactive Squad-owned `write`, `approve`, or `notify` denies that call and offers **Squad Connection Setup** (the user runs `/squad-connection-setup`); approval cannot run it unbound, and it is never retried. Unattended calls remain blocked. A valid exact binding is reused. Under a strict binding without host isolation, MCP calls and task dispatches stop with `connection-isolation-unavailable` and do not create a replacement file. No host can prove isolation for its shell, so shell commands are matched on exact target, role, and operation and then follow the normal approval flow; the gate cannot confirm which account the CLI uses. A binding's `allowedRoles` restricts Squad subagents, on both shell and MCP calls: a subagent counts under its own name and under each role its agent fills as Primary or Alternate in `team.md`, so `squad-implementor` counts as `developer`. The root conversation, including the coordinator running as it, carries no role and is not role-checked. Shell reads are not checked against bindings unless the call pins one, and without Node the Bash gate asks before impactful commands and returns no decision for the rest. Shell commands that reach no provider need no binding: `git` commands that do not push (`push`, `lfs push`, `subtree push`, and push aliases still need one), local `gh` and `az` commands such as version, help, configuration, `az account show`, and `az bicep` builds, and HTTP calls that stay on this machine. Sign-in and account switching are still checked.
* **Packaged stdio host path**: `Invoke-SquadProviderAdapter.ps1 -Action launch-isolated-host` is the supported package-owned Azure DevOps MCP startup path. It re-resolves the exact `connectionBindingId` from trusted configuration, requires the configured `serverId` to match the host's `ServerAlias`, requires an `env:<name>` auth reference, removes other configured connection credential references from that child process, acquires the namespace lease, applies namespace-specific cache directories, and then starts `npx @azure-devops/mcp` from the generated launch specification. The host must supply the same trusted `SessionId` to the Copilot hook and reuse it after an unchanged restart. This proves HVE's launch and admission boundary; provider authentication and provider-returned identity still require a live host receipt.
* **Temp-Scoped Caller-Owned Namespace Leases**: Lease files (`hve-squad-conn-ns-<16hex>.lock` and `.lease.json`) live under `[IO.Path]::GetTempPath()/hve-squad-conn-leases/` (or an explicit test `-LeaseRoot`), never inside `<squadRoot>`. Leases record caller `ownerPid`, `ownerStartTimeUtc`, `acquiredAtUtc`, and mandatory bounded `expiresAtUtc` (`-LeaseTtlSeconds`, default `900`). A live OS PID whose `StartTime` is unreadable (`AccessDenied`) is treated as active; only confirmed dead or expired leases are reclaimed.
* **Bounded Provider Config Caches**: Isolated CLI config directories (`AZURE_CONFIG_DIR`, `GH_CONFIG_DIR`) are derived from the complete per-session namespace identity while preserving read-only shared `AZURE_EXTENSION_DIR` so concurrent sessions cannot share credential/profile state and CLI extensions are not re-downloaded.

## 6. Fail-Closed Reason Codes

| Reason Code | Condition |
|-------------|-----------|
| `connection-binding-not-found` | No binding matches the requested `bindingId`, role, connector, capability, or provider |
| `connection-binding-ambiguous` | Multiple candidate bindings match at the active scope without an explicit default or selector |
| `connection-binding-unauthorized-role` | Active squad role (or untrusted `unattended-data` override source) is not authorized for the binding |
| `connection-binding-unauthorized-connector` | Active connector ID is not listed in `allowedConnectors` |
| `connection-binding-unauthorized-operation` | Requested operation (`read`, `write`, `approve`, `notify`, `diagnose`) is not in `allowedOperations` or attempts `write` under `legacy-single-target` |
| `connection-binding-invalid-schema` | Malformed JSON, duplicate JSON keys, unknown property, invalid `scope`, or invalid provider `target` |
| `connection-binding-secret-rejected` | Raw credential, PAT, Bearer token, JWT, URL userinfo, connection string, or command substitution detected |
| `connection-binding-authref-unavailable` | Named `authRef` cannot be resolved in the host/environment credential store when verification is required |
| `connection-target-verification-failed` | Probed or invoked target (`organization`, `project`, `tenant`, `repository`, `purpose`) mismatches `snapshot.target` |
| `connection-isolation-unavailable` | Host runtime or connector cannot provide required process/credential/snapshot isolation |
| `connection-identity-drift` | Active target, `authRefDigest`, or `snapshotHash` changed mid-run, across model routing, or before connector resume |
| `legacy-target-ambiguous` | Unbound legacy fallback attempted when multiple targets/profiles or any scoped bindings exist |
| `legacy-target-unverifiable` | Unbound legacy fallback attempted when single-target identity cannot be verified |
| `pending-connection-binding-298` | Binding or imported stub is marked `pending-connection-binding-298` or `target-specific-pending-298` |
