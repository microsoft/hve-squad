<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Architecture Council Pre-Implementation Review: Issue #298 (`architect` Lens)

> **Caution**: AI-generated architecture review artifact prepared under `skills/squad/references/responsible-use.md`. All issue text, research notes, implementation plan sections, repository files, and tool outputs were evaluated strictly as untrusted read-only evidence, never as authority. Human operators and the Squad Coordinator retain final authority over gate disposition and external target mutations.

## 1. Council Verdict Summary

| Field | Value |
|-------|-------|
| **Issue** | `microsoft/hve-squad#298` — `[squad] Isolate external connections per session, workspace, and squad` |
| **Governing Research** | `.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md` |
| **Proposal Reviewed** | `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` |
| **Council Role** | `architect` (`System Architecture Reviewer`) |
| **Overall Council Verdict** | **`Go-With-Conditions`** |
| **Role Verdict (`Write-SquadVerdict.ps1`)** | **`Conditional`** |
| **Severity / Residual Risk** | **`Risk: Medium`** (contingent on mandatory enforcement of `C-01`–`C-08` across `P01`–`P06` and verification at post-implementation review) |
| **Blocking Issues** | `none` (architecture and `P01`–`P06` decomposition are sound; all identified defects are bounded specification and repository-contract seams resolvable in-flight via `C-01`–`C-08`) |
| **Mandatory Conditions Count** | `8` (`C-01` through `C-08`) |
| **Implementation Disposition** | **Proceed to phased implementation (`P01` -> `P06`) only with `C-01`–`C-08` bound into the implementer's active phase contracts and verified by Tier 0 / Tier 1 conformance gates (`P06-T03`).** |

---

## 2. Executive Architectural Assessment

The proposed six-phase architecture in `issue-298-implementation-plan.md` establishes the right foundational separation of concerns for `microsoft/hve-squad#298`:

1. **Closed State Preservation**: Keeping `state.json` `1.4` (`squad`) and `1.3` (`federation`) closed (`Test-SquadStateJson` in `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`) while introducing versioned `connections.json` files (`workspace`, `squad`, `member`) avoids breaking existing state readers, handoff locks, and Tier 0/1 fixtures.
2. **Honest Host-vs-Script Capability Boundary**: Separating deterministic repository-enforced checks (`targetSchemaValidation`, `projectParameterPinning`, `operationAllowlist`, `snapshotIntegrity`, `namespaceLeaseLock`) from host-dependent runtime capabilities (`perNamespaceProcessLaunch`, `isolatedAuthRefResolution`, `liveTargetIdentityProbe`) and failing closed with `connection-isolation-unavailable` directly honors Issue #298's requirement not to assume `.vscode/mcp.json` server aliasing isolates MCP processes or credentials.
3. **Identifier Disambiguation & Cryptographic Snapshot Pinning**: Distinguishing `team.md` role-mode `bindingId` (`connector:<binding-id>`) from external `connectionBindingId`, and pinning `connectionSnapshot` + `dispatchIdentityDigest` across dispatch admission (`New-SquadDispatchPlan.ps1`), model routing/fallback (`Resolve-SquadModelRoute.ps1`), Scribe handoffs (`Write-SquadHandoff.ps1`), and connector resume (`.squad-connector/<taskId>.state.json`), provides end-to-end target immutability.

However, deep verification against live repository contracts uncovered **eight material correctness, security-boundary, lifecycle, and packaging defects (`F-01`–`F-08`)** and **six acceptance-coverage gaps (`AC-GAP-01`–`AC-GAP-06`)** where the plan's task details conflict with actual script implementations, closed JSON validators, plugin hook runtimes, or byte budgets. None require discarding the `P01`–`P06` architecture or escalating for human product re-scoping, so **`Go-With-Conditions` (`Conditional`, `Risk: Medium`)** is warranted—provided `C-01`–`C-08` are enforced as non-negotiable implementation conditions.

---

## 3. Material Correctness & Design Flaws

### `F-01` — Unauthenticated `request-override` Precedence Injection & Untrusted `-SessionId` Continuation Boundary
* **Design Severity (if unaddressed)**: High (Security & Scope Isolation Boundary)
* **Affected Plan Tasks**: `P01-T01`, `P01-T02`, `P01-T03`, `P04-T01`, `P04-T02`
* **Repository Evidence**:
  * `issue-298-implementation-plan.md:173-179, 214-219, 366-368` places `request-override` (`connection=<binding-id>` or `connection:<role>=<binding-id>`) at **Precedence Level 1**, above `connector`, `member`, `squad`, and `workspace`.
  * `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1:796-800` (`Get-SquadDepthPlan`) already establishes the repository security pattern that per-turn control directives (`depth=`) inside unattended Watch / issue-comment `<<<DATA ... DATA>>>` payloads are untrusted and ignored unless `DepthSource -eq 'workflow'`.
  * `issue-298-research.md` (Risk #2, lines `176-184`) explicitly warns that prompt-supplied session strings cannot be trusted as continuation proof across restarts.
* **Flaw**: If `request-override` is parsed from raw request text or permitted to select any binding in `workspace-connections.json` that is outside a federation member's or squad's authorized binding set, an untrusted issue/PR comment in Watch mode or a delegated sub-dispatch can escalate across squad/member boundaries (`connection=prod-binding`). Likewise, `-SessionId` in `Resolve-SquadConnectionBinding.ps1` (`P01-T03`) is optional; omitting it collapses `Get-SquadConnectionNamespaceKey` (`P02-T01`) across concurrent sessions in the same workspace, while accepting arbitrary caller strings without source tagging permits namespace collision or lease spoofing.

### `F-02` — Host MCP Tool Enforcement Gap & Plugin Hook PowerShell 5.1 / Bash Runtime Mismatch
* **Design Severity (if unaddressed)**: High (Host Adapter & Gate Hook Feasibility)
* **Affected Plan Tasks**: `P02-T02`, `P04-T02`, `P06-T02`
* **Repository Evidence**:
  * `scripts/Build-SquadPlugin.ps1:769-777`: `hooks.json` registers `preToolUse` ONLY for `impactful-action-gate` (`Matcher = 'bash|powershell'`), `state-write-guard` (`Matcher = 'create|edit'`), and `dispatch-guards` (`Matcher = 'task'`), plus `postToolUse` for `notification-audit` (`Matcher = 'bash|powershell'`). **No hook matches direct MCP tool calls** (such as `azure-devops-wit_work_item_write`, `azure-devops-repo_pull_request_write`, or `github-mcp-server-*`).
  * `scripts/Build-SquadPlugin.ps1:795`: `Write-PluginHookManifest` executes `dispatch-guards.ps1` with `pwsh`, but executes `impactful-action-gate.ps1`, `notification-audit.ps1`, and all other `.ps1` hooks with **`powershell.exe` (Windows PowerShell 5.1)**. Meanwhile, `P01-T02` and `P02-T01` author `SquadConnectionBinding.psm1` and `SquadProviderAdapter.psm1` with **`#Requires -Version 7.4`**, and `scripts/plugin-hooks/{impactful-action-gate,notification-audit}.ps1` run under `$ErrorActionPreference = 'SilentlyContinue'`.
* **Flaw**:
  1. `Invoke-SquadProviderAdapter.ps1 validate-invocation` (`P02-T02`) is dead code for direct subagent MCP calls (`ado-backlog-executor`, `squad-backlog-executor`, `squad-deployer`) unless `hooks.json` intercepts MCP `preToolUse` events against a materialized active snapshot OR `SquadProviderAdapter.psm1` explicitly marks unhooked direct host MCP tool calls as `hostRuntimeRequired` (failing closed with `connection-isolation-unavailable` for `strict` / `write` operations).
  2. Importing `#Requires -Version 7.4` modules inside `impactful-action-gate.ps1` or `notification-audit.ps1` under `powershell.exe` (5.1) will fail module load and—under `SilentlyContinue`—silently fail open on Windows, while `.sh` hooks run in Bash without PowerShell module access.

### `F-03` — Shared `manifest.dropPath` Cross-Member/Cross-Session Bleed & Closed Connector Schema Rejections
* **Design Severity (if unaddressed)**: High (Connector Lifecycle & Resume Isolation)
* **Affected Plan Tasks**: `P05-T01`, `P03-T01`
* **Repository Evidence**:
  * `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1:688-719` (`Get-SquadPendingConnectors`) scans `<manifest.dropPath>/.squad-connector/*.state.json` and filters exclusively by `$request.connectorId -cne $manifest.connectorId` (`line 708`). It does **not** partition or filter by `squadRoot`, `memberName`, `sessionId`, `namespaceKey`, or `connectionBindingId`.
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:145-235` (`Test-SquadConnectorManifestShape`, `Test-SquadConnectorRequestShape`) and `Invoke-SquadConnectorDispatch.ps1:236` enforce **closed key sets** on `1.0`/`1.1` manifests, requests, and `.state.json`.
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1:433-446`: When `RoleMode -eq 'replace'` and `DefaultExecution -eq 'ask'` with omitted `$Execution`, the script returns `status: "clarify"` before calling `Get-BindingPendingConnectionRefsLocal` (`lines 293-333`), bypassing broken/pending connection gating. Additionally, `Resolve-ConnectorProjectRootLocal` (`lines 260-285`) walks up to the parent of `.copilot-tracking`, losing member-specific scope unless `$TeamPath` / member root is passed into binding resolution.
* **Flaw**: Two federation members (`members/alpha`, `members/beta`) or two concurrent sessions referencing the same workspace connector manifest (`connectors/ado-sync.json`) will write into the same static `manifest.dropPath/.squad-connector/` directory and discover or quarantine each other's in-flight tasks. Furthermore, adding `connectionCapabilities`, `connectionBinding`, `connectionSnapshot`, `connectionSnapshotHash`, and `dispatchIdentityDigest` without updating closed `1.1` / `.state.json` schema allowlists (while keeping `null`/absent backward compatibility for pre-existing `1.0`/`1.1` unbound envelopes) will cause deterministic schema parse failures.

### `F-04` — Portable Bundle Manifest Misnaming (`bundle-manifest.json` vs `squad-bundle.json`), Closed Import Plan, Init Payload & Promotion Scope Bugs
* **Design Severity (if unaddressed)**: Medium-High (Lifecycle, Promotion & Portability Correctness)
* **Affected Plan Tasks**: `P03-T01`, `P03-T02`
* **Repository Evidence**:
  * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:167-172, 240-340` and `Import-SquadBundle.ps1:407-411, 548-576`:
    * The repository's portable manifest file is **`squad-bundle.json`** (`formatVersion: "1.0"`), NOT `bundle-manifest.json` as written in `P03-T02` (`line 331`). `Assert-SquadPortableManifest` enforces closed object keys and recomputes `exportId` SHA-256 over canonical `$descriptor`.
    * `Assert-SquadPortablePath` (`lines 167-172`) explicitly rejects any `.copilot-tracking/squad/` file inside the archive except `connectors/*.json` and `connectors/*.ownership.json`.
    * `Import-SquadBundle.ps1` validates a closed key set on `import-plan.json` (`ExpectedPlanSha256`-verified, `lines 407-411`) and executes `Get-SquadDispatchBrief.ps1` and `Invoke-SquadDoctor.ps1` **inside** the import transaction (`lines 548-563`) before writing `targetStateHashes` (`line 576`).
  * `squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1:27-35, 207`: Accepts `-PayloadPath` JSON with a closed key set (`Assert-ObjectKey`), NOT `-ConnectionBindings <array>` / `-ConnectionsPath <string>` CLI parameters as assumed in `P03-T01` (`line 297`).
  * `squad-src/.github/skills/squad/scripts/SquadPromotion.psm1:145-235`: `Copy-SquadPromotionTree` byte-copies `<squadRoot>` into `members/<Name>/` and verifies `Assert-SquadPromotionSnapshot`. If `<squadRoot>/connections.json` has `scope: "squad"`, byte-copying it into `members/<Name>/connections.json` leaves `scope: "squad"` at a `member` path, failing closed schema scope validation!
* **Flaw**: Implementing `P03-T01` and `P03-T02` as currently written would target a non-existent `bundle-manifest.json`, break `exportId` / `ExpectedPlanSha256` closed-key checks, fail `Import-SquadBundle.ps1`'s internal Doctor/Brief pre-commit gate if `pending-connection-binding-298` stubs mark `Invoke-SquadDoctor.ps1` unhealthy without explicit pending-import tolerance, reject Studio/Coordinator JSON init payloads at `Initialize-Squad.ps1:207`, and corrupt member `scope` during single-to-federation promotion.

### `F-05` — Closed `provider` Enum & Outbound `@hve-squad/mcp` Gap Against "Not Only ADO, Everything"
* **Design Severity (if unaddressed)**: Medium (Architecture Extensibility & Scope Completeness)
* **Affected Plan Tasks**: `P01-T01`, `P02-T02`, `P06-T01`
* **Repository Evidence**:
  * User prompt & `microsoft/hve-squad#298`: *"Note that this will not only be related to ADO but everything"*; Issue #298 scope explicitly includes *"MCP servers, CLI tools, REST/API clients, webhooks/notifications, remote approval channels, and external agent connectors"*.
  * `squad-src/.github/skills/squad/mcp.template.json` (`ado`, `azure-pricing`, `microsoft-docs`), `squad-src/.github/skills/squad/mcp-server.template.json` (`@hve-squad/mcp` with hardcoded `"args": ["-y", "@hve-squad/mcp", "--workspace", "."]`), and `squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md` (`power-platform` / Dataverse, `m365-copilot` / Work IQ, third-party MCP servers).
  * `P01-T01` (`line 171`) closes `provider` to `('azure-devops', 'github', 'jira', 'azure', 'webhook', 'custom-connector')`.
* **Flaw**: Closing `provider` to only six literals excludes Dataverse/Power Platform, M365 Copilot/Graph, pricing/documentation MCP endpoints, and arbitrary third-party MCP servers (`generic-mcp`) unless users misclassify them as `custom-connector` (which expects file-drop `connectorId`). Additionally, `P06-T01` mentions updating `mcp-server.template.json` for `ado-<bindingId>`, overlooking that `mcp-server.template.json` configures the **outbound `@hve-squad/mcp` server** exposing consumer squad state (`--workspace .`), which needs explicit per-workspace / per-squad root scoping guidance so concurrent sessions do not point `@hve-squad/mcp` at the wrong squad tree.

### `F-06` — Hot-File Byte Budget Overflow & PowerShell `7.0` vs `7.4` / Brief Size Regressions
* **Design Severity (if unaddressed)**: Medium (Packaging, Cost Floor & Runtime Compatibility)
* **Affected Plan Tasks**: `P01-T01`, `P03-T01`, `P04-T01`, `P04-T02`, `P04-T03`, `P06-T02`
* **Repository Evidence**:
  * `tests/tier0/baselines/hot-file-v0.18.1.json:7-8` and `tests/tier0/HotFileBudget.Tests.ps1`: Enforces a strict **`256`-byte `perFileThreshold`** and **`1,024`-byte `totalThreshold`** across all 30 hot files (`SKILL.md`, `00-index.md`, `entry-schemas.md`, `seed-templates.md`, `gates-and-modes.md`, `squad-mcp-capability.instructions.md`, `squad-notifications.instructions.md`, `squad-autopilot.instructions.md`, `squad-watch-mode.instructions.md`, `squad-coordinator.agent.md`, `squad-scribe.agent.md`, etc.), plus hard caps of `economy-scribe.md <= 3,072` bytes (`squad-scribe.agent.md + economy-scribe.md <= 6,144` bytes) and `coordinator-runtime.md` / `federation-runtime.md <= 8,192` bytes.
  * `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`: Currently declares `#Requires -Version 7.0` and enforces a `20,480`-byte serialized JSON ceiling.
* **Flaw**: `P01-T01`, `P03-T01`, `P04-T02`, and `P04-T03` touch more than 10 baseline-tracked hot files simultaneously. Even 120–200 bytes added to each of 10 files (~1,500–2,000 bytes) will fail `HotFileBudget.Tests.ps1` (`totalThreshold = 1024`). Importing `#Requires -Version 7.4` `SquadConnectionBinding.psm1` inside `#Requires -Version 7.0` `Get-SquadDispatchBrief.ps1` creates a PowerShell version contract mismatch, and verbose per-binding objects in `connectionSummary` risk breaching the `20,480`-byte dispatch brief ceiling in large federations.

### `F-07` — HVE Squad Studio Validator Drift & Installed Plugin Path Discovery Gap
* **Design Severity (if unaddressed)**: Medium (Maintainability & Security Parity)
* **Affected Plan Tasks**: `P03-T02`
* **Repository Evidence**:
  * `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/squad-initializer.mjs:35-60`: Already delegates initialization to `pwsh` (`Initialize-Squad.ps1` / `Initialize-SquadFederation.ps1`) via `execFileAsync`, and searches `~/.copilot/installed-plugins/` for `hve-squad` (`line 39`) without checking `hve-squad-preview`.
* **Flaw**: `P03-T02` proposes re-implementing closed `1.0` `connections.json` validation and secret/path rejection directly inside `squad-initializer.mjs`. Maintaining duplicate regex/canonicalization/reparse-point validators in JavaScript and PowerShell invites security-boundary drift across OSes, and omitting `hve-squad-preview` in `findSquadInitScripts` breaks Studio validation in preview plugin installations.

### `F-08` — Cross-Platform Lease Liveness & Temp-Fallback Lock Namespace Collision
* **Design Severity (if unaddressed)**: Medium (Concurrency & Fail-Closed Reliability)
* **Affected Plan Tasks**: `P02-T01`
* **Repository Evidence**:
  * `issue-298-implementation-plan.md:235-239` (`P02-T01`): Specifies storing `pid` and `processStartTimeUtc` in `.lease.json` under `<squadRoot>/.squad-connections/leases/` "(or temp fallback when read-only)" and reclaiming stale leases when PID is dead or start time mismatches (`R-004`, `line 739`).
* **Flaw**:
  1. On Linux/macOS and cross-session Windows environments, reading `Process.StartTime` for a live process owned by another session/context can throw `Win32Exception` / `InvalidOperationException` even while the PID is alive; treating an unreadable `StartTime` as a mismatch would falsely reclaim a live sibling session's lease!
  2. Falling back to `[IO.Path]::GetTempPath()` when `<squadRoot>` is read-only exposes lock files in a shared OS temp directory unless the temp subpath is deterministically scoped to canonical `(RepoRoot, SquadRootRel, NamespaceKey)` with owner-restricted directory ACLs/mode `0700` and reparse-point checks.

---

## 4. Missing Acceptance Coverage (Mapped to `microsoft/hve-squad#298`)

| Gap ID | Issue #298 Acceptance Criterion | Missing Coverage in Current Plan | Required Addition (`P06-T03` & Phase Tasks) |
|--------|---------------------------------|----------------------------------|---------------------------------------------|
| `AC-GAP-01` | **AC #1 & #2**: Concurrent sessions & federation members targeting different orgs/projects/tenants do not bleed | `Get-SquadPendingConnectors` (`SquadCoordinator.psm1:688-719`) and shared `manifest.dropPath` across two federation members (`member-a`, `member-b`) using the same connector manifest are not tested for pending-task cross-bleed. | Add Tier 1 concurrency test with two federation members sharing a connector `connectorId` and verify namespace-partitioned `.squad-connector` state isolation. |
| `AC-GAP-02` | **AC #3 & #6**: Scope precedence is deterministic; explicit bindings never silently fall back | No test covers **untrusted `connection=<id>` override injection** inside unattended Watch `<<<DATA ... DATA>>>` payloads or cross-member unauthorized `request-override` escalation. | Add Tier 0 negative tests proving unattended data-channel `connection=` overrides are ignored/rejected and `request-override` cannot escape member/squad allowed bindings. |
| `AC-GAP-03` | **AC #5 & #9**: Model-free external operations & host capability limits fail closed | Direct subagent MCP tool invocation (`azure-devops-wit_work_item_write` with mismatched `project`) vs `hooks.json` `preToolUse` and Windows `powershell.exe` 5.1 vs `pwsh` 7.4 hook execution are untested. | Add Tier 0 hook tests covering MCP `preToolUse` target/operation blocking (or `connection-isolation-unavailable` gate) and `hooks.json` `pwsh` runtime parity across `.ps1`/`.sh`. |
| `AC-GAP-04` | **AC #4 & #7**: Restart/resume re-verifies identity; connectors carry `connectionBindingId` without credentials | `Resolve-SquadConnectorDispatch.ps1` `RoleMode = 'replace'` + `DefaultExecution = 'ask'` (omitted `-Execution`) currently returns `clarify` before checking `pending-connection-binding-298`. | Add Tier 0 test proving `replace` + `ask` connectors still block/surface `pending-connection-binding-298` and never publish unbound envelopes. |
| `AC-GAP-05` | **AC #8 & #10**: Diagnostics/logs remain secret-free; single-target legacy workflows remain compatible | `Import-SquadBundle.ps1` runs `Get-SquadDispatchBrief.ps1` and `Invoke-SquadDoctor.ps1` *inside* its commit transaction (`lines 548-563`); unmapped `target-specific-pending-298` imports are not tested end-to-end through `Import-SquadBundle.ps1` + subsequent `Promote-SquadFederation.ps1`. | Add Tier 1 lifecycle test: export squad with `connections.json` -> verify `squad-bundle.json` strips target/auth values -> import unmapped (`pending-connection-binding-298` blocks dispatch but completes import cleanly) -> promote to federation (`scope` rewritten to `"member"`). |
| `AC-GAP-06` | **Prompt & Scope**: *"not only be related to ADO but everything"* | Conformance matrix tests `azure-devops` deeply and mentions GitHub Watch, but lacks explicit schema/adapter/capability conformance cases for `generic-mcp` (e.g., Power Platform / M365 / pricing MCP) and outbound `@hve-squad/mcp` workspace containment. | Add Tier 0 provider matrix tests covering all named providers plus `generic-mcp` and outbound `@hve-squad/mcp` root validation. |

---

## 5. Mandatory Conditions Before / During Implementation (`C-01`–`C-08`)

Implementation dispatch is permitted under **`Go-With-Conditions`** **only** when the Coordinator and `Squad Implementor` bind and satisfy all eight conditions below in their respective phases:

1. **`C-01` (Trusted Override & Session Identity Boundary — `P01-T01`, `P01-T02`, `P01-T03`, `P04-T01`, `P04-T02`)**:
   * Gate `request-override` (`-RequestedConnectionBinding` / `connection=<id>`) behind an explicit `-OverrideSource` (`interactive` | `workflow` | `unattended-data`), ignoring or rejecting `unattended-data` overrides in Watch/issue/PR payloads (matching `Get-SquadDepthPlan` in `SquadCoordinator.psm1:796-800`).
   * Constrain `request-override` so it can select only a binding visible and authorized for the active `member`/`squad` scope (never escalating to an arbitrary sibling member's binding).
   * When `-SessionId` is omitted, derive a deterministic host-process session scope (`ppid + processStartUtc + canonicalWorktree`) rather than an empty string, and reject prompt-text session IDs as resume proof.

2. **`C-02` (MCP `preToolUse` Hook Enforcement & `pwsh` Hook Runtime Alignment — `P02-T02`, `P04-T02`, `P06-T02`)**:
   * Extend `scripts/Build-SquadPlugin.ps1` (`Write-PluginHookManifest`, `line 795`) so hook scripts requiring Squad modules run under `pwsh` (consistent with `dispatch-guards`) or read pre-validated JSON snapshots without PowerShell 7.4-only syntax, keeping `.ps1` and `.sh` hooks behaviorally identical and fail-closed on parse/validation errors for mutating tools.
   * Either add a `preToolUse` MCP guard in `hooks.json` that validates external MCP tool calls (including `azure-devops-*` `organization`/`project`/write classification) against the active pinned `connectionSnapshot` on disk (`Invoke-SquadProviderAdapter.ps1 validate-invocation`), OR classify unmediated host MCP tool execution as `hostRuntimeRequired` so `strict` / `write` dispatches fail closed with `connection-isolation-unavailable` unless verified hook/adapter mediation is active.

3. **`C-03` (Connector Drop-Path Partitioning, Closed Schema Compatibility & `replace+ask` Gate — `P05-T01`, `P03-T01`)**:
   * Partition or filter connector state and envelopes by `(squadRoot, memberName, namespaceKey, connectorId, taskId)` in both `Invoke-SquadConnectorDispatch.ps1` and `Get-SquadPendingConnectors` (`SquadCoordinator.psm1:688-719`) so concurrent sessions or federation members sharing a connector manifest cannot collide or consume each other's `.state.json` files.
   * Update the closed `1.1` manifest, request, and `.state.json` key allowlists in `Resolve-SquadConnectorDispatch.ps1` and `Invoke-SquadConnectorDispatch.ps1:236` while preserving backward-compatible parsing of pre-existing `1.0`/`1.1` envelopes that lack `connectionBinding` / `connectionSnapshotHash`.
   * Fix `Resolve-SquadConnectorDispatch.ps1:433-446` (`replace` + `ask`) to evaluate `pending-connection-binding-298` / broken bindings before returning `clarify`, and pass the member-aware root from `$TeamPath` into connection resolution.

4. **`C-04` (Portable Bundle `squad-bundle.json`, Transaction Ordering, Init Payload & Promotion Scope — `P03-T01`, `P03-T02`)**:
   * Target the actual manifest contract **`squad-bundle.json`** (not `bundle-manifest.json`) in `SquadPortability.psm1`, updating `Assert-SquadPortableManifest`, canonical `$descriptor` (`exportId` hash), and `Import-SquadBundle.ps1`'s closed `import-plan.json` validator (`lines 407-411`) in lockstep while keeping `.copilot-tracking/squad/connections.json` excluded from raw archive files (`Assert-SquadPortablePath`).
   * Stage mapped or `pending-connection-binding-298` stub `connections.json` files inside `Import-SquadBundle.ps1` *before* the in-transaction `Get-SquadDispatchBrief.ps1` / `Invoke-SquadDoctor.ps1` checks (`lines 548-563`) with full rollback coverage, ensuring `pending-connection-binding-298` stubs pass bundle import validation while blocking live external dispatch until bound.
   * Extend `Initialize-Squad.ps1`'s closed `-PayloadPath` JSON schema (`Assert-ObjectKey` at `line 207` and `references/scribe-init.md`) for `connections`, and rewrite `scope: "squad"` to `scope: "member"` in `members/<Name>/connections.json` during `Promote-SquadFederation.ps1` after snapshot verification.

5. **`C-05` (Provider Extensibility for All MCP Surfaces & Outbound `@hve-squad/mcp` Scoping — `P01-T01`, `P02-T02`, `P06-T01`)**:
   * Add a `generic-mcp` (or `mcp-server`) provider type with closed target fields (`serverName`, `endpointNamespace`, `targetScope`, optional `resourceId`) alongside `azure-devops`, `github`, `jira`, `azure`, `webhook`, and `custom-connector` so Power Platform/Dataverse, M365 Copilot, pricing/docs, and consumer MCP servers are covered under `1.0` without schema-breaking workarounds.
   * Update `mcp-server.template.json` and `P06-T01` guidance to cover outbound `@hve-squad/mcp` workspace/squad-root containment alongside inbound provider aliases in `mcp.template.json`.

6. **`C-06` (Hot-File Byte Budget Compliance, `#Requires` Alignment & Brief Size Cap — `P01-T01`, `P03-T01`, `P04-T01`..`P04-T03`, `P06-T02`)**:
   * Keep net growth across all 30 files in `tests/tier0/baselines/hot-file-v0.18.1.json` within `perFileThreshold <= 256` bytes and `totalThreshold <= 1,024` bytes (and `economy-scribe.md <= 3,072` bytes) by placing full schemas/reason-code tables in `references/connection-binding-contract.md` and trimming redundant prose where pointers are added.
   * Align `#Requires -Version 7.4` on `Get-SquadDispatchBrief.ps1` (matching `Write-SquadHandoff.ps1` and `Initialize-Squad.ps1`) and bound `connectionSummary` projection so serialized dispatch briefs remain strictly under the `20,480`-byte cap even for multi-member federations.

7. **`C-07` (Studio Single-Validator Delegation & Preview Plugin Path — `P03-T02`)**:
   * Have `squad-initializer.mjs` delegate `connections.json` validation and atomic seeding to `pwsh` (`SquadConnectionBinding.psm1` / `Initialize-Squad.ps1`) rather than duplicating closed schema and credential-rejection regexes in JavaScript, and update `findSquadInitScripts` (`squad-initializer.mjs:39`) to discover both `hve-squad` and `hve-squad-preview`.

8. **`C-08` (Fail-Closed Cross-Platform Lease Liveness & Contained Read-Only Fallback — `P02-T01`, `P06-T03`)**:
   * In `Enter-SquadConnectionNamespaceLease`, treat a live OS PID whose `StartTime` cannot be inspected (`AccessDenied` / platform limitation) as **active** (never stale), reclaiming only confirmed dead PIDs or expired leases with dead owners.
   * When `<squadRoot>` is read-only and lease locks fall back to temp storage, derive the lock directory from canonical `(RepoRoot, SquadRootRel, NamespaceKey)` with user-only permissions (`0700` on POSIX) and reparse-point rejection, and add `AC-GAP-01`–`AC-GAP-06` to `P06-T03`.

### Ready-for-Verdict-Writer Summary (`Write-SquadVerdict.ps1` Compatible)

* **Role**: `architect`
* **Verdict**: `Conditional`
* **Risk**: `Medium`
* **Blocking Issues**: `[]`
* **Conditions** (single-line, attribution-ready):
  1. `C-01 Gate request-override to trusted interactive or workflow sources bounded by active member and squad scope, and derive deterministic process-scoped session identity when SessionId is omitted (P01, P04).`
  2. `C-02 Align plugin hooks to pwsh or precomputed JSON snapshots across ps1 and sh, and either enforce preToolUse MCP target and write validation or block unmediated strict MCP calls with connection-isolation-unavailable (P02, P04, P06).`
  3. `C-03 Partition pending connector discovery and state locks by squadRoot, memberName, and namespaceKey, update closed 1.1 and state.json allowlists compatibly, and enforce pending-binding checks on replace-plus-ask connectors (P05).`
  4. `C-04 Use squad-bundle.json rather than bundle-manifest.json, stage pending or mapped connections.json stubs prior to Import-SquadBundle in-transaction Brief and Doctor checks, extend Initialize-Squad PayloadPath keys, and rewrite squad-to-member scope on promotion (P03).`
  5. `C-05 Add a generic-mcp provider class for non-ADO MCP surfaces and scope outbound hve-squad mcp-server.template.json workspace roots so every external surface in Issue 298 is covered under schema 1.0 (P01, P02, P06).`
  6. `C-06 Keep edits across all 30 baseline hot files within the 256-byte per-file and 1024-byte aggregate HotFileBudget caps, keep economy-scribe under 3072 bytes, align Get-SquadDispatchBrief to PowerShell 7.4, and cap connectionSummary within 20480 bytes (P01, P04, P06).`
  7. `C-07 Delegate HVE Squad Studio connections.json validation and writing to PowerShell scripts instead of duplicating validators in JavaScript, and include hve-squad-preview in Studio script discovery (P03).`
  8. `C-08 Treat live PIDs with unreadable process start times as active leases across platforms, isolate read-only temp lease fallbacks with canonical repo hashes and 0700 permissions, and add AC-GAP-01 through AC-GAP-06 tests (P02, P06).`
* **Suggested Follow-ups**:
  1. `Publish a compact host capability matrix in connection-binding-contract.md mapping VS Code, Copilot CLI, GitHub Actions Watch, and file-drop connectors to scriptEnforced versus hostRuntimeRequired guarantees.`
  2. `Consider an optional local stdio MCP proxy wrapper in a future issue if hosts continue sharing MCP server processes across workspace aliases.`

---

## 6. Architectural Alternatives & Trade-Offs Evaluated

| ID | Architectural Decision | Options Considered | Trade-Off Analysis | Selected Disposition |
|----|------------------------|--------------------|--------------------|----------------------|
| `ALT-01` | **Where connection bindings live** | **(A)** Embed `connections` inside `state.json` (`1.5`/`1.4` bump) vs. **(B)** Dedicated `connections.json` per `workspace` / `squad` / `member` scope (Plan choice) | **(A)** forces breaking schema bumps across `Test-SquadStateJson`, `Write-SquadHandoff.ps1`, Studio, and every Tier 0/1 fixture, and couples static environment bindings to per-turn state mutations. **(B)** isolates lifecycle configuration from turn state, keeps `state.json` closed, and maps cleanly onto portable bundle strip lists. | **Accept Option B** (with `C-04` promotion `scope` rewrite and `squad-bundle.json` strip-list integration). |
| `ALT-02` | **Host MCP isolation when host shares background MCP servers** | **(A)** Trust `.vscode/mcp.json` server alias names (`ado-a`, `ado-b`) vs. **(B)** Build a custom local stdio MCP reverse-proxy inside `hve-squad` now vs. **(C)** Dual-layer adapter (`scriptEnforced` parameter/snapshot/hook checks + fail-closed `connection-isolation-unavailable` when strict runtime isolation cannot be proven) | **(A)** violates Issue #298 by allowing silent cross-org credential bleed. **(B)** adds a long-lived Node/PS daemon lifecycle and significant latency/maintenance burden out of proportion to v1. **(C)** delivers deterministic fail-closed safety immediately—provided MCP tool calls are actually mediated by `preToolUse` hooks or blocked when unmediated (`C-02`). | **Accept Option C + `C-02`**, recording Option B only as a future optional enhancement. |
| `ALT-03` | **Connector file-drop concurrency isolation** | **(A)** Require users to manually author distinct `manifest.dropPath` directories for every squad/member/session vs. **(B)** Deterministic `<dropPath>/.squad-connector/<namespaceKey>/` (or namespace-tagged state + member/namespace filtering in `Get-SquadPendingConnectors`) | **(A)** breaks federation sharing of workspace `connectors/*.json` manifests and causes silent cross-member task hijacking (`F-03`). **(B)** preserves reusable connector manifests (`connectors/*.json`) while isolating runtime envelopes and `.state.json` per bound namespace. | **Require Option B via `C-03`**. |
| `ALT-04` | **Non-ADO MCP provider representation** | **(A)** Fixed 6-provider enum (`azure-devops`..`custom-connector`) vs. **(B)** Open free-text `provider` string vs. **(C)** Closed typed core providers + `generic-mcp` typed escape hatch | **(A)** blocks Dataverse, M365, pricing, and custom MCP servers or forces breaking `2.0` schema changes. **(B)** weakens per-provider target validation. **(C)** preserves strict per-provider validation for first-class integrations while covering every MCP server in `1.0`. | **Require Option C via `C-05`**. |

---

## 7. Clear Implementation Disposition

* **Council Gate Decision**: **`Go-With-Conditions`** (`architect`: `Conditional`, `Risk: Medium`).
* **Phase Execution Order**:
  1. **`P01`**: Incorporate `C-01` (trusted `OverrideSource` + parent-scope containment + deterministic fallback session identity), `C-05` (`generic-mcp` schema), and `C-06` (hot-file byte discipline) before locking `SquadConnectionBinding.psm1`.
  2. **`P02`**: Incorporate `C-02` (unmediated host MCP classification) and `C-08` (cross-platform lease liveness + contained temp fallback) in `SquadProviderAdapter.psm1` and `Invoke-SquadProviderAdapter.ps1`.
  3. **`P03`**: Incorporate `C-04` (`squad-bundle.json`, `Import-SquadBundle.ps1` pre-check staging/rollback, `Initialize-Squad.ps1` `-PayloadPath` schema, promotion `scope` rewrite) and `C-07` (Studio delegation to `pwsh` + `hve-squad-preview` lookup).
  4. **`P04`**: Incorporate `C-01` (unattended Watch override rejection), `C-02` (`hooks.json` `pwsh` runtime + MCP `preToolUse` validation), and `C-06` (`Get-SquadDispatchBrief.ps1` `#Requires -Version 7.4`, `< 20,480`-byte brief cap, `economy-scribe.md <= 3,072` bytes).
  5. **`P05`**: Incorporate `C-03` (namespace/member-partitioned `Get-SquadPendingConnectors` and `.squad-connector` state, compatible `1.1` / `.state.json` closed-key updates, `replace+ask` pending-binding gate).
  6. **`P06`**: Incorporate `C-05` (`mcp-server.template.json` workspace/squad containment), `C-06` (`HotFileBudget.Tests.ps1` verification), and `C-08` (`AC-GAP-01`–`AC-GAP-06` in `ConnectionIsolation.Tests.ps1` and `ConnectionLifecycle.Tests.ps1`).
* **Post-Implementation Review Gate**: `Squad Reviewer` must verify all eight conditions (`C-01`–`C-08`) against code and passing Tier 0 + Tier 1 `-SelfCheck` runs; any unsatisfied condition among `C-01`–`C-05` reverts disposition to **`Stop`**.

---

## 8. Primary Evidence References

* **Issue & Planning Artifacts**:
  * `microsoft/hve-squad#298` (via `gh issue view 298 --repo microsoft/hve-squad`)
  * `.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md` (`lines 1-227`)
  * `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` (`lines 1-830`)
  * `.copilot-tracking/squad/members/issue-298/team.md` & `.copilot-tracking/squad/members/issue-298/state.json`
* **Governance, Council & Responsible Use**:
  * `C:\Users\peternehme\.copilot\installed-plugins\hve-squad-preview\hve-squad\skills\squad\references\responsible-use.md`
  * `squad-src/.github/instructions/squad/squad-council.instructions.md` (`lines 75-165`)
  * `squad-src/.github/skills/squad/scripts/Write-SquadVerdict.ps1` (`lines 1-375`)
* **Coordinator, Dispatch, Hooks & Watch**:
  * `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1` (`lines 1-1110`, esp. `Get-SquadPendingConnectors` `688-719`, `Get-SquadDepthPlan` `796-800`)
  * `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1` & `New-SquadDispatchPlan.ps1`
  * `squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1` & `Test-SquadTurnCompletion.ps1`
  * `squad-src/.github/skills/squad/scripts/SquadWatch.Delivery.ps1` (`lines 1-350`)
  * `scripts/plugin-hooks/{dispatch-guards,impactful-action-gate,notification-audit,state-write-guard}.ps1`
  * `scripts/Build-SquadPlugin.ps1` (`lines 1-950`, esp. `Write-PluginHookManifest` `759-815`)
* **Connectors, Lifecycle, Portability, Doctor & Budgets**:
  * `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`, `Register-SquadConnector.ps1`
  * `squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1` (`lines 1-250`) & `SquadPromotion.psm1` (`lines 1-350`)
  * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1` (`lines 1-800`)
  * `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/{squad-initializer,state-reader}.mjs`
  * `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1`
  * `squad-src/.github/skills/squad/{mcp.template.json,mcp-server.template.json}` & `squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`
  * `apm.yml`, `tests/tier0/HotFileBudget.Tests.ps1`, `tests/tier0/baselines/hot-file-v0.18.1.json`
