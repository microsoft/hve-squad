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

## 7. Closed artifact registry `2.0` (separate registry file)

The existing `1.0` document, non-artifact parser, writer, six-level
resolution, defaults, snapshot and files remain unchanged and never carry
artifact entries. Artifact bindings, routes and read sets live in a
**separate** registry file beside each connection file:

* **Workspace scope**: `.copilot-tracking/squad/workspace-artifact-connections.json`
* **Single-squad or federation root scope**: `<squadRoot>/artifact-connections.json`
* **Federation member scope**: `<squadRoot>/members/<member>/artifact-connections.json`

Each registry is validated by the canonical
[artifact-registry.v2.schema.json](../contracts/artifact-registry.v2.schema.json)
with an empty `bindings` array and no `defaultBindings`; ordinary bindings and
defaults stay in `connections.json`. `Test-SquadArtifactRegistry` validates a
registry, `Get-SquadArtifactRegistryPaths` names the three files for the active
hierarchy and `Set-SquadArtifactConnection.ps1` is the only writer. Federation
promotion moves a registry with its connection file: the plain squad registry
becomes the member registry (`squad` scope to `member`) and the workspace
registry stays at the root. The existing
IQ `connection.v1` is a separate endpoint admission contract, **not** a
registry or a migration target. Neither GitHub work/approval, generic Azure,
generic MCP nor legacy defaults ever match artifact intent, and an artifact
binding ID never reuses an ordinary binding ID at any scope.

An artifact binding carries a unique `bindingId`, shipped profile ID/pinned
version, typed target identifier/audience/tenant boundary, named `authRef`,
role/connector constraints, independent exact collection/operation grants,
and `pending-disabled` or `configured-disabled`. This reader never interprets
the target as a command or URL, resolves a credential, probes a host, or
activates a provider. Reference it as `connectionBindingId` outside the
registry. Collection authority is the exact tuple `(kind, scopeKind,
boundaryId, collectionId)`: `learning` uses private/project/organization,
`global-learning` uses public Global, and `project-history` uses a stable
project boundary with **no external grant** in this slice. No shared bucket
implies a common ACL. Operation grants are independent: `read`, `query`,
`propose`, `write`, `capability`; only `read`/`query` may select a read set.
`query` additionally needs a closed `semanticMapping` for the exact source
collection/index/generation (an inert declaration, not provider proof);
`propose` needs an
independent moderator and exact approval; direct Global writes are denied.
The [artifact-envelope.v1.schema.json](../contracts/artifact-envelope.v1.schema.json)
references approved canonical bytes/record schema/revision/digest, without
replacing the existing learning Markdown or index. The
[artifact-operation.v1.schema.json](../contracts/artifact-operation.v1.schema.json)
reserves typed capability/result/status/approval and immutable snapshot
identity. Proposal-status lookup is restricted to that operation's receipt,
not a general read grant. The
[learning-review.v1.schema.json](../contracts/learning-review.v1.schema.json)
reserves private local review state for the later writer, not for exports.

For artifact intent, use trusted structured selectors only. Connector-specific
exact route first, then member → squad → workspace; the first exact route
or deny wins wholly, never merging route arrays or trying another target on
miss, denial, ambiguity, invalid schema, policy drift or revocation. A
referenced lower-scope binding must be unique and unshadowed in the active
hierarchy; sibling roots and untrusted text cannot name one. Automatic
consumers use one exact binding. A separate explicit browse may preflight
one named ordered read set of up to three same-tenant organization collections
before any source call; it is never an ordinary query fallback, set union or
cross-tenant/Global fan-out. Use existing stricter byte and deadline caps.

Artifact snapshots pin the winning route scope and binding scope, selection
and dispatch identity, profile/operation
versions, target fingerprint/audience, namespace, kind/scope/collection,
operation, principal/ACL and policy revisions. Re-resolve and compare the
entire identity before use, before returning results and on resume; a copied
snapshot is not admission. Partition future leases/caches/receipts/claims by
these fields and generation where applicable, with no raw client cache or
target IDs/credential references in prompt, export or default log.
`artifact-invalid-schema`, `artifact-duplicate-id`,
`artifact-ambiguous-route`, `artifact-shadowed-binding`,
`artifact-route-denied`, `artifact-route-not-found`,
`artifact-invalid-read-set`, `artifact-unauthorized-kind`,
`artifact-unauthorized-operation`, `artifact-identity-drift`,
`artifact-registry-not-found` and `artifact-cross-authority` are closed,
non-disclosing outcomes; do not silently convert them to a `1.0` route.

Because `connections.json` is never upgraded, `Set-SquadConnectionBinding.ps1`,
`Write-SquadConnectionsFile`, Doctor and portable export/import keep working
beside an artifact registry. Doctor validates an artifact registry read-only
and never migrates, enables or rewrites it. Portable export never copies an
artifact registry (it carries concrete target identifiers and `authRef`
names), and import never creates one; a destination rebinds through a fresh
local setup preview. A later reviewed portability format may carry
pending-disabled identifiers only, with no automatic rebind or activation; it
must never fold artifact entries into `connections.json`.
