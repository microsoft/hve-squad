<!-- markdownlint-disable-file -->
# RPI Plan: Worker-Level Microsoft Entra Agent ID Contract and Capability Boundary (#290)

## Task Metadata

* Task ID: `issue-290-entra-agent-id`
* Task slug: `entra-agent-id`
* Plan date: `2026-11-29`

## Executive Summary

* Bottom line: Implement an opt-in, fail-closed worker identity binding contract, dispatch capability check, connector/federation identity-isolation rule set, and honest security/audit documentation for `microsoft/hve-squad#290` while preserving `Identity mode: off` as the zero-breakage default and keeping every Impactful-Action, Tracker-Write, Intake, and human-validation gate intact.
* Why this matters: Today, every Squad specialist shares the active session's execution principal (`az login`, `@azure/mcp` user-OBO, or CI workflow OIDC), so read-only vs. deploy vs. tracker-write boundaries rely on prompt and hook conventions rather than tenant-enforced Azure RBAC (`#290`). Defining a deterministic, repository-owned declarative binding and fail-closed host-capability contract lets supporting hosts (`maf-broker`, `foundry-agent-id`, or custom adapters) bind each worker to a distinct Microsoft Entra Agent ID without falsely claiming that a repository Markdown/JSON file or model route is itself a security boundary.
* Planning result: `Ready for implementation` (`P01`–`P04` completed under the Pre-Implementation Council `Go-With-Conditions` verdict in [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md); remediation phase `P05` appended for post-implementation review findings `RV-001` through `RV-006` in [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md), followed by a bounded repeat-review pass limited to confirming `RV-001`..`RV-006` are resolved).
* Confidence and uncertainty: High confidence on repository-owned PowerShell scripts, schemas, hooks, connector envelopes, and documentation; bounded external platform uncertainty on live Microsoft Entra Agent ID / Foundry preview mechanics and `@azure/mcp` per-worker token isolation, which are isolated behind explicit host-capability attestations and marked out of scope for live tenant execution in this checkout.

### What You May Not Know

* **Repository declarations are never principals or security boundaries**: Declaring an Entra `Agent Object ID`, `Agent Client ID`, or `Desired RBAC Roles` row in `team.md` or a connector manifest expresses reviewable operator intent and local validation rules only; actual access control and audit attribution require an external token-brokering host and tenant-level Azure RBAC assignments.
* **Entra Agent ID uses two distinct identifiers (`objectId` vs. `clientId`)**: Azure RBAC role assignments bind to the agent service principal's directory `objectId` (`principalType: ServicePrincipal`), whereas OAuth 2.0 client/blueprint token acquisition uses `clientId` / `AgentBlueprintId`. The binding schema must record both identifiers distinctly.
* **ARM `what-if` is not satisfied by `Reader` alone**: Azure Resource Manager `what-if` (`POST .../deployments/{name}/whatIf`) requires deployment-equivalent write permissions (`Microsoft.Resources/deployments/whatIf/action` and `Microsoft.Resources/deployments/write`) on the target scope. Therefore, separating dry-run preview from live apply in `Squad Deployer` requires host/tool operation allowlists plus the human Impactful-Action Gate rather than assuming `Reader` RBAC alone can run `what-if`.
* **Azure Activity Log omits reads and pre-authorization RBAC denials**: Control-plane `GET` reads and `403` pre-authorization failures do not appear in the Azure Activity Log; full per-worker audit correlation requires Entra Agent ID sign-in logs, Azure Monitor resource logs, and Squad's local `history/<agent>.md` provenance records working together.
* **`strict` mode must disable `az login` and Researcher fallback for protected Azure/tracker paths**: Standard `squad-mcp-capability.instructions.md` allows `azure-resource` to fall back from `@azure/mcp` to `az` CLI / REST under the signed-in human's credentials. In `strict` (`identity-required`) mode, that fallback would violate worker principal isolation and must fail closed (`blocked`) instead.

## Phase Checklist

### After

```mermaid
flowchart TD
    accTitle: After: Opt-in worker Entra Agent ID binding and fail-closed dispatch pipeline
    accDescr: Shows how Resolve-SquadIdentityBinding validates team.md identity bindings and feeds Get-SquadDispatchBrief, New-SquadDispatchPlan, Resolve-SquadConnectorDispatch, Write-SquadHandoff, dispatch-guards, and role charters, covered by Tier 0 and Tier 1 Pester tests.

    subgraph box_scripts ["<code>squad-src/.github/skills/squad/scripts</code>"]
        resolve_id["`
            **<code>Resolve-SquadIdentityBinding.ps1</code>**
            Validates opt-in bindings, secret guards, and host capability match
            new · P01 · changed · P05
        `"]:::new
        brief["`
            **<code>Get-SquadDispatchBrief.ps1</code>**
            Projects <code>identityMode</code> and per-role binding status
            changed · P02
        `"]:::changed
        plan["`
            **<code>New-SquadDispatchPlan.ps1</code>**
            Enforces strict host gate, retry pinning, and parallel isolation keys
            changed · P02, P05
        `"]:::changed
        conn["`
            **<code>Resolve-SquadConnectorDispatch.ps1</code>**
            Binds <code>replace</code>, <code>add</code>, and <code>both</code> endpoints and pins resume hash
            changed · P03
        `"]:::changed
        handoff["`
            **<code>Write-SquadHandoff.ps1</code>**
            Records secret-free identity provenance in <code>history/&lt;agent&gt;.md</code>
            changed · P03, P05
        `"]:::changed
    end

    subgraph box_hooks ["<code>scripts/plugin-hooks</code>"]
        guard["`
            **<code>dispatch-guards.ps1</code>**
            Denies unverified strict-mode protected native dispatches
            changed · P03, P05
        `"]:::changed
    end

    subgraph box_contracts ["<code>squad-src/.github</code>"]
        contract["`
            **<code>worker-identity-contract.md</code>**
            Defines schema, modes, and non-claims for Entra Agent ID bindings
            new · P01 · changed · P05
        `"]:::new
        charters["`
            **<code>squad-mcp-capability.instructions.md</code>**
            Forbids shared-principal CLI fallback in <code>strict</code> mode
            changed · P04
        `"]:::changed
    end

    subgraph box_tests ["<code>tests</code>"]
        pester["`
            **<code>CoordinatorRuntime.Tests.ps1</code>**
            Verifies opt-in compatibility, strict refusal, and connector isolation
            changed · P01, P02, P03, P04, P05
        `"]:::changed
    end

    brief -->|"resolves roster bindings via"| resolve_id
    plan -->|"evaluates unit binding and host gate via"| resolve_id
    conn -->|"validates connector identity binding via"| resolve_id
    handoff -->|"validates attribution metadata via"| resolve_id
    guard -->|"enforces strict-mode binding gate via"| resolve_id
    resolve_id -.->|"conforms to"| contract
    charters -.->|"aligns fallback rules with"| contract
    pester -.->|"verifies"| resolve_id
    pester -.->|"verifies"| plan
    pester -.->|"verifies"| conn
    pester -.->|"verifies"| guard

    classDef new stroke-dasharray: 6 4,stroke-width:2px
    classDef changed stroke-width:3px
```

Key: arrows point from a part to what it uses; dotted arrows, tests and docs; dashed border, new; thick border, changed; each tag names the phases that make the change.

`Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, and `dispatch-guards.ps1` all call the new `Resolve-SquadIdentityBinding.ps1` resolver (`P01`–`P03`) to validate opt-in worker Entra Agent ID bindings and fail closed when `Identity mode: strict` lacks a verified host capability or distinct worker binding. `worker-identity-contract.md` (`P01`) and `squad-mcp-capability.instructions.md` (`P04`) codify the schema, non-claims, and no-fallback rules, while `CoordinatorRuntime.Tests.ps1` and companion Pester suites (`P01`–`P04`) verify every contract invariant offline. `P05` remediates review findings `RV-001` through `RV-006` across `Resolve-SquadConnectorHistory.ps1` (behind `Write-SquadHandoff.ps1`), `worker-identity-contract.md` and consumer templates, `New-SquadDispatchPlan.ps1`, `dispatch-guards.ps1`, and Tier 0 regression suites (`P05`).

* [x] `P01` — Worker identity binding contract, schema reference, and deterministic resolver (`Resolve-SquadIdentityBinding.ps1`)
  * **Goals**: Establish a closed, opt-in declarative schema (`Identity mode: off|advisory|strict` and `## Identity Bindings`) and a side-effect-free PowerShell resolver that validates worker Entra Agent ID bindings, enforces distinct principals between privileged and read-only/non-Azure roles, and rejects embedded secrets or tokens while leaving `off` mode 100% backward-compatible.
  * **Dependencies**: `none`
  * **Changes in the map**: `Resolve-SquadIdentityBinding.ps1`, `worker-identity-contract.md`, `CoordinatorRuntime.Tests.ps1`

  * [x] `P01-T01` — Author the normative worker identity binding contract and entry-schema rules
    * **Goals**: Define the canonical `Identity mode` header field, `## Identity Bindings` table schema, host capability attestation object (`hostCapabilities.workerIdentity`), and history provenance rules without mutating closed `state.json` schema `1.4` or the ten-field `#### Consumption` block.
    * **Requirements**: `FR-001`, `FR-002`, `FR-003`, `FR-011`, `NFR-001`, `NFR-002`, `NFR-003`, `NFR-004`
    * **Details**:
      * Create `squad-src/.github/skills/squad/references/worker-identity-contract.md` defining:
        * **Explicit Non-Claims & Trust Boundary**: A repository declaration in `team.md`, an agent frontmatter block, a connector manifest/envelope, or a model-routing pin is declarative operator intent only—never a security principal, token broker, RBAC grant, or runtime sandbox.
        * **Identity Modes**:
          * `off` (default when `Identity mode:` is omitted from `team.md`): Preserves legacy behavior with zero breaking changes.
          * `advisory`: Validates declared `## Identity Bindings` rows and emits resolved binding metadata (`enforcementStatus: declared-only` unless host-attested) without blocking native Copilot dispatches.
          * `strict` (`identity-required`): Fails closed whenever a dispatched unit requires a protected capability or non-`none` target scope and lacks a valid worker binding, distinct role principal, or verified `hostCapabilities.workerIdentity` attestation.
        * **`## Identity Bindings` Table Columns (Closed Schema `1.0`)**:
          * `Binding ID` (unique lower-kebab-case identifier within the squad root),
          * `Role` (canonical role slug from `team.md`, excluding governance-only roles `coordinator`, `federation-coordinator`, `scribe`, and `council` from external resource-mutation scopes),
          * `Member Name` (exact `Name` from `team.md`),
          * `Endpoint Scope` (`primary`, `alternate:<agent-name>`, or `connector:<binding-id>`),
          * `Tenant ID` (UUID syntax),
          * `Agent Object ID` (UUID syntax — directory service principal `objectId` used for Azure RBAC `principalId` assignments),
          * `Agent Client ID` (UUID syntax — application/agent `clientId` used for OAuth app-only token acquisition),
          * `Blueprint ID` (optional UUID or URI for the Entra Agent Blueprint, or `—`),
          * `Cloud` (`AzureCloud`, `AzureUSGovernment`, or `AzureChinaCloud`),
          * `Host Adapter` (`maf-broker`, `foundry-agent-id`, `custom-adapter`, or `none`),
          * `Allowed Capabilities` (comma-separated closed tokens such as `none`, `azure-resource:read`, `azure-deployment:what-if`, `azure-deployment:apply`, `tracker-write:ado`, `tracker-write:github`, `tracker-write:jira`, `ado-query:read`, `cost-management:read`),
          * `Target Scopes` (semicolon-separated ARM scope prefixes `/providers/Microsoft.Management/managementGroups/...`, `/subscriptions/<uuid>`, `/subscriptions/<uuid>/resourceGroups/<name>`, tracker project URIs, or `none`),
          * `Desired RBAC Roles` (reviewable least-privilege intent such as `Reader`, `Contributor`, `Cost Management Reader`, or `none` — explicitly labeled as intent, never live grants).
        * **Least-Privilege Separation Rules**:
          * In `strict` mode, `deployer` must never share an `Agent Object ID` with read-only Azure roles (`azure-architect`, `azure-diagnose`, `asbuilt-author`, `cost-manager`) or non-Azure roles (`backlog-executor`, `iac-author`, `developer`, `researcher`, `lead`, `tester`).
          * `backlog-executor`, `iac-author`, and `cost-manager` (when using public Retail Prices only) default to `Allowed Capabilities: none` for Azure ARM and `Desired RBAC Roles: none`.
          * Document why `deployer` `what-if` requires ARM deployment-write permissions (`Microsoft.Resources/deployments/whatIf/action` and `Microsoft.Resources/deployments/write`) and why preview-vs-apply separation relies on the host/broker operation allowlist (`azure-deployment:what-if` vs. `azure-deployment:apply`) plus the human Impactful-Action Gate rather than `Reader` RBAC alone.
      * Update [`squad-src/.github/skills/squad/references/entry-schemas.md`](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) to document the optional `Identity mode: off|advisory|strict` header line, the optional `## Identity Bindings` table in `team.md`, and the optional additive identity provenance bullet (`* **Worker Identity Binding**: ...`) in `history/<agent>.md` while keeping `state.json` schema `1.4` and `#### Consumption` unchanged.
      * Update [`squad-src/.github/skills/squad/SKILL.md`](../../../../../squad-src/.github/skills/squad/SKILL.md) to index `references/worker-identity-contract.md` and `scripts/Resolve-SquadIdentityBinding.ps1` within the hot-file line/byte budget.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md) — Findings 1–7 (`C1`–`C11`, `W1`–`W14`)
      * [`squad-src/.github/skills/squad/references/entry-schemas.md`](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) — Closed schema rules for `team.md`, `state.json` `1.4`, and `history/<agent>.md`
      * [`squad-src/.github/skills/squad/SKILL.md`](../../../../../squad-src/.github/skills/squad/SKILL.md) — Squad coordinator skill entrypoint and script/reference index
    * **Dependencies**: `none`

  * [x] `P01-T02` — Implement `Resolve-SquadIdentityBinding.ps1` and `SquadCoordinator.psm1` parser helpers
    * **Goals**: Provide a deterministic, side-effect-free PowerShell resolver and validator for `Identity mode` and `## Identity Bindings` that enforces UUID/scope syntax, secret/token rejection, Primary/Alternate/Connector endpoint specificity, and role-separation rules.
    * **Requirements**: `FR-001`, `FR-002`, `FR-003`, `FR-004`, `FR-005`, `FR-006`, `NFR-001`, `NFR-002`, `NFR-003`, `NFR-005`
    * **Details**:
      * Create `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1` and expose helper functions in [`squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1):
        * Parse `Identity mode:` from `team.md` (defaulting to `off` when absent; rejecting unknown values outside `off`, `advisory`, `strict`).
        * Parse the optional `## Identity Bindings` markdown table in `team.md` into normalized records.
        * Validate each row against:
          * UUID format for `Tenant ID`, `Agent Object ID`, and `Agent Client ID` (when non-`none`),
          * Closed `Endpoint Scope` (`primary`, `alternate:<agent-name>`, `connector:<binding-id>`),
          * Closed `Cloud` (`AzureCloud`, `AzureUSGovernment`, `AzureChinaCloud`),
          * Closed `Host Adapter` (`maf-broker`, `foundry-agent-id`, `custom-adapter`, `none`),
          * Secret/token guard: reject any cell or input string matching `client_secret`, `Bearer\s+`, JWT header `eyJ[A-Za-z0-9_-]+\.`, `AccountKey=`, `SharedAccessSignature`, `sig=`, private key blocks, or credential query parameters,
          * Governance role guard: reject bindings that grant external resource capabilities to `coordinator`, `federation-coordinator`, `scribe`, or `council`,
          * Distinct principal guard: in `strict` mode, reject duplicate `Agent Object ID` reuse across distinct roles (specifically blocking `deployer` from sharing an `Agent Object ID` with read-only or non-Azure roles).
        * Implement endpoint-specific lookup given `(Role, MemberName, SelectedEndpointType, SelectedAgentOrConnectorId, RequestedCapabilities, RequestedIdentityMode, HostCapabilities)`:
          * Selecting an `Alternate` agent (`alternate:<agent-name>`) or a connector (`connector:<binding-id>`) must match an explicit row for that exact `Endpoint Scope`; it must never silently inherit the `primary` binding (`missing-alternate-identity-binding` / `missing-connector-identity-binding`).
          * Return a deterministic object with `identityMode`, `status` (`not-applicable`, `bound`, `unbound`, `blocked`), `reasonCode`, `binding` (resolved fields + `identityHash`), and `enforcementStatus` (`disabled`, `declared-only`, `host-attested`, `blocked`).
      * Add unit tests in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) covering `off` default compatibility, valid `advisory`/`strict` bindings, UUID/scope validation failures, secret/JWT rejection, `deployer` shared-principal rejection, and Primary vs. Alternate non-inheritance.
    * **References**:
      * [`squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) — Shared `team.md` table parser and coordinator helpers
      * [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) — Existing `Test-ConnectorSecretLocal` and closed-schema validation pattern
      * [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) — Tier 0 coordinator runtime test suite
    * **Dependencies**: `P01-T01`

* [x] `P02` — Dispatch brief, dispatch planner, model-routing orthogonality, parallelism, and federation isolation
  * **Goals**: Integrate worker identity resolution into `Get-SquadDispatchBrief.ps1` and `New-SquadDispatchPlan.ps1` so dispatch plans project identity bindings, enforce fail-closed host-capability checks in `strict` mode, keep model routing/retries orthogonal to worker identity, emit parallel cache-isolation keys, and prevent cross-member identity bleed in federated squads.
  * **Dependencies**: `P01`
  * **Changes in the map**: `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `CoordinatorRuntime.Tests.ps1`

  * [x] `P02-T01` — Project `identityMode` and per-member binding status in `Get-SquadDispatchBrief.ps1`
    * **Goals**: Surface the squad's `identityMode` (`off`, `advisory`, `strict`), binding summary, and any invalid/missing binding diagnostics in `Get-SquadDispatchBrief.ps1` (text and `-AsJson`) without extra file writes.
    * **Requirements**: `FR-001`, `FR-004`, `FR-005`, `NFR-001`, `NFR-002`, `NFR-006`
    * **Details**:
      * Update [`squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1) (and its helper in [`squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)) to parse `Identity mode` and `## Identity Bindings` during the single `team.md` read pass.
      * When `identityMode` is `off` and no `## Identity Bindings` table exists, preserve existing brief behavior and include `identityMode = 'off'` in JSON output.
      * When `identityMode` is `advisory` or `strict` (or bindings are present), attach per-roster-member binding summaries (`bindingId`, `endpointScope`, `agentObjectId`, `allowedCapabilities`, `status`) and validation errors so the coordinator sees binding readiness before constructing a dispatch plan.
      * Extend [`tests/tier0/GetSquadDispatchBrief.Tests.ps1`](../../../../../tests/tier0/GetSquadDispatchBrief.Tests.ps1) to verify `off`, `advisory`, and `strict` brief outputs.
    * **References**:
      * [`squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1) — Combined pre-dispatch brief script
      * [`tests/tier0/GetSquadDispatchBrief.Tests.ps1`](../../../../../tests/tier0/GetSquadDispatchBrief.Tests.ps1) — Dispatch brief Pester tests
    * **Dependencies**: `P01-T02`

  * [x] `P02-T02` — Enforce fail-closed host checks, retry identity pinning, and parallel isolation in `New-SquadDispatchPlan.ps1`
    * **Goals**: Resolve `endpoint.identityBinding` per dispatch unit in `New-SquadDispatchPlan.ps1`, fail closed in `strict` mode when host capability attestation or binding coverage is missing, prevent model rerouting/retries from switching worker identities, and attach deterministic `isolationKey` metadata to parallel waves.
    * **Requirements**: `FR-004`, `FR-005`, `FR-007`, `FR-008`, `FR-009`, `NFR-001`, `NFR-002`, `NFR-005`, `NFR-006`
    * **Details**:
      * Extend the closed allowed top-level and unit-level input keys in [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1):
        * Top-level optional keys: `requestedIdentityMode` (`off|advisory|strict`, where `team.md` `strict` mode is a floor that cannot be downgraded via input), `hostCapabilities` (closed object `{ workerIdentity?: { supported: bool, adapter: string, verifiedTransports: string[], tenantId?: string, cloud?: string } }`).
        * Per-unit optional keys: `requiredCapabilities` (string array of capability tokens such as `azure-resource:read`, `azure-deployment:what-if`, `azure-deployment:apply`, `tracker-write:ado`), `targetScope` (ARM or tracker scope string), `previousIdentityBindingId` / `previousIdentityHash` (for retry/replan pinning).
      * **Fail-Closed Host & Capability Gate**:
        * In `strict` mode, if a unit requests a protected capability (or targets an Azure/tracker role with non-`none` scope) and:
          1. no matching binding exists for the selected `primary`, `alternate:<agent-name>`, or `connector:<binding-id>` endpoint (`missing-worker-identity-binding`), or
          2. the unit's `requiredCapabilities` or `targetScope` is outside the binding's `Allowed Capabilities` / `Target Scopes` (`capability-not-allowed-for-worker` / `scope-not-allowed-for-worker`), or
          3. `hostCapabilities.workerIdentity.supported` is not `$true`, or its `adapter`, `tenantId`, `cloud`, or `verifiedTransports` do not satisfy the binding (`unsupported-host-worker-identity` / `tenant-or-cloud-mismatch`),
          then mark the unit `blocked` (`admitted: false`), exclude it from wave scheduling and cost preflight slot counts, and emit a deterministic diagnostic entry.
      * **Model Routing & Retry Orthogonality**:
        * Keep [`squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1) and [`squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Set-SquadModelRouting.ps1) strictly separate from Entra principal selection: changing `endpoint.model` (via `manual`, `economy`, or `ranked` routing or `rejectedModels` fallback) must never alter `endpoint.identityBinding`.
        * When `previousIdentityBindingId` or `previousIdentityHash` is supplied on a unit retry/replan, fail closed with `identity-rebind-on-retry-denied` if the newly resolved binding differs from the prior attempt's binding.
      * **Parallel Wave Isolation Metadata**:
        * For every admitted unit with a resolved binding, populate `endpoint.identityBinding` with `bindingId`, `tenantId`, `agentObjectId`, `agentClientId`, `cloud`, `hostAdapter`, `allowedCapabilities`, `targetScopes`, `enforcementStatus`, `identityHash`, and `isolationKey` (`<tenantId>:<agentObjectId>:<bindingId>:<unitId>`).
        * When a wave contains multiple units (`parallel: true`) in `strict` mode, verify that no two concurrent units targeting mutating or distinct-role scopes collide on a shared mutable credential cache key without explicit isolation metadata.
      * Add/extend tests in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1), [`tests/tier0/AgentDiscovery.Tests.ps1`](../../../../../tests/tier0/AgentDiscovery.Tests.ps1), and [`tests/tier1/ModelRouting.Tests.ps1`](../../../../../tests/tier1/ModelRouting.Tests.ps1).
    * **References**:
      * [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) — Single-call dispatch planner and wave scheduler
      * [`squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadModelRoute.ps1) — Model routing resolver (`routingIdentity`)
      * [`tests/tier1/ModelRouting.Tests.ps1`](../../../../../tests/tier1/ModelRouting.Tests.ps1) — Tier 1 model routing and fallback tests
    * **Dependencies**: `P01-T02`, `P02-T01`

  * [x] `P02-T03` — Enforce member-local identity binding scope in federation initialization and promotion
    * **Goals**: Ensure federated member squads under `.copilot-tracking/squad/members/<name>/` resolve only their own member-local `## Identity Bindings`, prevent cross-member or cross-tenant identity inheritance, and prohibit federation promotion from copying tenant/principal IDs or downgrading a `strict` member.
    * **Requirements**: `FR-009`, `FR-011`, `NFR-001`, `NFR-003`
    * **Details**:
      * Inspect and update [`squad-src/.github/skills/squad/scripts/SquadPromotion.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1), [`squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1), and [`squad-src/.github/skills/squad/references/federation-runtime.md`](../../../../../squad-src/.github/skills/squad/references/federation-runtime.md) so:
        * Federated member dispatch (`Get-SquadDispatchBrief.ps1 -SquadRoot .copilot-tracking/squad/members/<member>` and `New-SquadDispatchPlan.ps1`) resolves bindings strictly from the member's `team.md`, never inheriting a parent or sibling member's `Agent Object ID`.
        * If a federation parent passes `requestedIdentityMode: strict`, member dispatches must honor `strict` as a minimum floor; a parent `off` or `advisory` setting never downgrades a member whose own `team.md` declares `Identity mode: strict`.
        * `Promote-SquadFederation.ps1` / `Get-SquadPromotionPlan.ps1` promotes only `decisions.md` and shared learnings—never promoting `## Identity Bindings`, `Agent Object ID`, `Tenant ID`, or credential/binding state across member boundaries.
      * Extend [`tests/tier0/PromoteSquadFederation.Tests.ps1`](../../../../../tests/tier0/PromoteSquadFederation.Tests.ps1) (or [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)) with federation identity-isolation assertions.
    * **References**:
      * [`squad-src/.github/skills/squad/scripts/SquadPromotion.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1) — Federation promotion module
      * [`squad-src/.github/skills/squad/references/federation-runtime.md`](../../../../../squad-src/.github/skills/squad/references/federation-runtime.md) — Federation routing and runtime isolation contract
      * [`tests/tier0/PromoteSquadFederation.Tests.ps1`](../../../../../tests/tier0/PromoteSquadFederation.Tests.ps1) — Federation promotion tests
    * **Dependencies**: `P02-T02`

* [x] `P03` — Connector modes (`replace`, `add`, `both`), resume integrity, plugin hooks, and handoff provenance
  * **Goals**: Bind external connector dispatches (`replace`, `add`, `both`) to explicit `connector:<binding-id>` worker identities, pin the resolved identity hash across `awaiting` -> resume transitions, enforce `strict`-mode dispatch guards in plugin hooks while preserving `impactful-action-gate.ps1`, and record secret-free identity provenance in `Write-SquadHandoff.ps1`.
  * **Dependencies**: `P01`, `P02`
  * **Changes in the map**: `Resolve-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, `dispatch-guards.ps1`, `CoordinatorRuntime.Tests.ps1`

  * [x] `P03-T01` — Bind connector `replace`, `add`, and `both` modes and pin resume identity hashes
    * **Goals**: Require explicit `connector:<binding-id>` bindings in `strict` mode for `replace` and `add`, require distinct internal (`primary`) and external (`connector:<binding-id>`) bindings in `both` mode, pin worker identity in `.squad-connector/<taskId>.state.json`, and reject connector self-attestation or secrets.
    * **Requirements**: `FR-003`, `FR-006`, `FR-007`, `FR-011`, `NFR-001`, `NFR-002`, `NFR-003`
    * **Details**:
      * Update [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) and [`squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1):
        * Preserve Contract `1.0` and `1.1` envelope schemas when `Identity mode: off` (zero breaking changes).
        * When `Identity mode` is `advisory` or `strict`:
          * For `replace` mode (`connector:<binding-id>`), resolve the `connector:<binding-id>` row in `## Identity Bindings`; in `strict` mode, refuse to inherit the replaced internal `primary` agent's identity (`missing-connector-identity-binding`).
          * For `add` mode (`Squad Connector` row), resolve the `connector:<binding-id>` row for that additive role/member.
          * For `both` mode, resolve both the internal `primary` binding and the external `connector:<binding-id>` binding; in `strict` mode, fail closed with `distinct-both-identities-required` if either binding is missing or if both resolve to the same `Agent Object ID`.
        * Include the resolved `identityBindingId`, `tenantId`, `agentObjectId`, and `identityHash` in the coordinator-owned `.squad-connector/<taskId>.state.json`hash input so resuming an `awaiting` connector task fails closed (`changed-dispatch-identity`) if the worker's identity binding in `team.md` was modified between pause and resume.
        * Reject any `<taskId>.result.json` payload that attempts to inject secret/token material or self-assert a different `agentObjectId` / `tenantId` than the coordinator-pinned state.
      * Update [`squad-src/.github/skills/squad/references/connector-contract.md`](../../../../../squad-src/.github/skills/squad/references/connector-contract.md) and [`squad-src/.github/skills/squad/references/connector-role-modes.md`](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md) to document `replace`, `add`, and `both` worker identity binding rules and non-claims.
      * Extend [`tests/tier0/ConnectorContract.Tests.ps1`](../../../../../tests/tier0/ConnectorContract.Tests.ps1), [`tests/tier0/ConnectorDispatch.Tests.ps1`](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1), [`tests/tier0/ConnectorRoleModes.Tests.ps1`](../../../../../tests/tier0/ConnectorRoleModes.Tests.ps1), and [`tests/tier1/ConnectorResumeIntegrity.Tests.ps1`](../../../../../tests/tier1/ConnectorResumeIntegrity.Tests.ps1).
    * **References**:
      * [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) — Connector manifest/request/result validator and mode resolver
      * [`squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1) — Connector dispatch lifecycle and resume hash verifier
      * [`squad-src/.github/skills/squad/references/connector-contract.md`](../../../../../squad-src/.github/skills/squad/references/connector-contract.md) — Normative connector contract (`1.0` and `1.1`)
      * [`squad-src/.github/skills/squad/references/connector-role-modes.md`](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md) — Role-mode (`replace`, `add`, `both`) resolution contract
      * [`tests/tier1/ConnectorResumeIntegrity.Tests.ps1`](../../../../../tests/tier1/ConnectorResumeIntegrity.Tests.ps1) — Resume integrity Pester suite
    * **Dependencies**: `P01-T02`, `P02-T02`

  * [x] `P03-T02` — Update `dispatch-guards.ps1`, verify `impactful-action-gate.ps1` invariance, and record handoff provenance in `Write-SquadHandoff.ps1`
    * **Goals**: Enforce `strict`-mode worker identity preconditions in `scripts/plugin-hooks/dispatch-guards.ps1`, verify that `scripts/plugin-hooks/impactful-action-gate.ps1` and Tracker-Write / Intake gates remain unbypassable regardless of worker identity, and record secret-free identity attribution in `Write-SquadHandoff.ps1`.
    * **Requirements**: `FR-004`, `FR-005`, `FR-010`, `FR-011`, `NFR-001`, `NFR-002`, `NFR-003`, `NFR-004`
    * **Details**:
      * Update [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) (which [`scripts/plugin-hooks/dispatch-guards.sh`](../../../../../scripts/plugin-hooks/dispatch-guards.sh) delegates to via `pwsh` and [`scripts/Build-SquadPlugin.ps1`](../../../../../scripts/Build-SquadPlugin.ps1) packages):
        * Keep all existing Intake Gate and Tracker-Write Gate checks intact.
        * When the resolved `team.md` sets `Identity mode: strict` and a `task` tool call targets an Azure/tracker specialist (`squad-deployer`, `squad-azure-architect`, `squad-azure-diagnose`, `squad-asbuilt-author`, `squad-cost-manager`, `squad-backlog-executor`, `ado-backlog-executor`, `github-backlog-executor`, `jira-backlog-executor`), verify that:
          1. `team.md` contains a valid `## Identity Bindings` entry for that specialist with no secret/token violations, and
          2. the dispatch prompt/args include the coordinator-resolved `[WorkerIdentityBinding: <bindingId>; Enforcement: host-attested; Adapter: <adapter>]` marker (or the binding explicitly declares `Allowed Capabilities: none` and `Target Scopes: none` for purely local non-Azure work).
          Otherwise return `permissionDecision = 'deny'` with a clear diagnostic explaining that native unbrokered `task` dispatches cannot satisfy `Identity mode: strict` for protected capabilities (`#290`).
      * Verify in [`scripts/plugin-hooks/impactful-action-gate.ps1`](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1) (and document in comments/tests) that `az deployment ... create`, `az group delete`, `terraform apply`, `terraform destroy`, and `gh issue/pr create/close/merge` remain gated (`ask` in interactive sessions, `deny` in Watch Mode) even when `Identity mode: strict` and a valid worker identity binding are present.
      * Update [`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1):
        * Keep `state.json` (`1.4`) and the ten-field `#### Consumption` block untouched.
        * Allow optional `identityAttribution` on `historyRecords` (`bindingId`, `tenantId`, `agentObjectId`, `agentClientId`, `endpointScope`, `hostAdapter`, `enforcementStatus`: `declared-only|host-attested`), validate that it contains no secrets/tokens and matches `team.md` when `team.md` has bindings, and emit a deterministic `* **Worker Identity Binding**: ...` bullet in `history/<agent>.md` before `#### Consumption`.
      * Extend [`tests/tier0/Build-SquadPlugin.Tests.ps1`](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1) and [`tests/tier0/WriteSquadHandoff.Tests.ps1`](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1) to test strict-mode hook denial, impactful-action gate invariance, and handoff provenance validation.
    * **References**:
      * [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) — PreToolUse `task` dispatch guard hook
      * [`scripts/plugin-hooks/impactful-action-gate.ps1`](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1) — PreToolUse shell impactful-action gate hook
      * [`scripts/Build-SquadPlugin.ps1`](../../../../../scripts/Build-SquadPlugin.ps1) — Plugin packaging script
      * [`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1) — Consolidated Scribe handoff writer
      * [`tests/tier0/Build-SquadPlugin.Tests.ps1`](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1) — Plugin and hook Pester tests
      * [`tests/tier0/WriteSquadHandoff.Tests.ps1`](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1) — Handoff persistence Pester tests
    * **Dependencies**: `P01-T02`, `P03-T01`

* [x] `P04` — Role charters, MCP fallback rules, blueprints, security model, documentation, and full validation pass
  * **Goals**: Align MCP capability fallback instructions, Azure/tracker specialist charters, pack blueprints, security documentation, and public HTML/template docs with the repository-owned Entra Agent ID contract and run the full Tier 0, Tier 1, and docs validation suite.
  * **Dependencies**: `P01`, `P02`, `P03`
  * **Changes in the map**: `squad-mcp-capability.instructions.md`, `CoordinatorRuntime.Tests.ps1`

  * [x] `P04-T01` — Update `squad-mcp-capability.instructions.md`, specialist charters, and pack blueprints
    * **Goals**: Prohibit falling back to user `az login` or Researcher shared credentials when `Identity mode: strict` is active, clarify least-privilege and `what-if` RBAC realities across Azure/tracker specialist charters, and update `#290` notes in pack blueprints.
    * **Requirements**: `FR-005`, `FR-010`, `FR-012`, `NFR-002`, `NFR-004`, `NFR-007`
    * **Details**:
      * Update [`squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md):
        * Add a normative **Worker Identity Isolation (`#290`)** subsection under `azure-resource` and `ADO query` / `tracker-write`:
          * In `off` and `advisory` modes, preserve existing `@azure/mcp` -> `az` CLI / REST fallback while stating that `az login` and `@azure/mcp` user-OBO execute under the signed-in user's principal, not a per-worker Entra Agent ID.
          * In `strict` (`identity-required`) mode, **forbid** falling back from a worker-bound MCP/adapter surface to local `az` CLI (`az login`), user PATs, or shared `Squad Researcher` credentials (`no-shared-principal-fallback`). When the worker-bound surface is absent or fails authentication/authorization, the specialist must return `blocked` naming the capability and the `strict` identity-isolation rule.
      * Update [`squad-src/.github/skills/squad/mcp.template.json`](../../../../../squad-src/.github/skills/squad/mcp.template.json) (or its accompanying instructions in [`squad-src/.github/skills/squad/references/roster-catalog.md`](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md) if JSON comments are not permitted) so consumers understand that a workspace-global stdio `@azure/mcp` server shares one credential context unless fronted by a per-worker identity broker.
      * Update specialist agent charters under `squad-src/.github/agents/squad/`:
        * [`squad-src/.github/agents/squad/squad-azure-architect.agent.md`](../../../../../squad-src/.github/agents/squad/squad-azure-architect.agent.md), [`squad-src/.github/agents/squad/squad-azure-diagnose.agent.md`](../../../../../squad-src/.github/agents/squad/squad-azure-diagnose.agent.md), and [`squad-src/.github/agents/squad/squad-asbuilt-author.agent.md`](../../../../../squad-src/.github/agents/squad/squad-asbuilt-author.agent.md): state that read-only Azure inspection uses `azure-resource:read` (`Reader` / `Monitoring Reader` intent in `## Identity Bindings`), remains instruction-enforced when `Identity mode` is `off`/`advisory` on native Copilot, and must return `blocked` rather than falling back to user `az login` when `Identity mode: strict` lacks a host-attested worker-bound `azure-resource:read` channel.
        * [`squad-src/.github/agents/squad/squad-deployer.agent.md`](../../../../../squad-src/.github/agents/squad/squad-deployer.agent.md): state that ARM `what-if` requires deployment-write permissions (`Microsoft.Resources/deployments/whatIf/action` and `Microsoft.Resources/deployments/write`), so preview-vs-apply isolation depends on the host/broker capability split (`azure-deployment:what-if` vs. `azure-deployment:apply`) plus the mandatory human Impactful-Action Gate; note that scaffolded CI OIDC workflows (`azure/login`) authenticate as the CI federated workload identity rather than the local worker Agent ID unless unified by the consumer's host.
        * [`squad-src/.github/agents/squad/squad-iac-author.agent.md`](../../../../../squad-src/.github/agents/squad/squad-iac-author.agent.md), [`squad-src/.github/agents/squad/squad-cost-manager.agent.md`](../../../../../squad-src/.github/agents/squad/squad-cost-manager.agent.md), and [`squad-src/.github/agents/squad/squad-backlog-executor.agent.md`](../../../../../squad-src/.github/agents/squad/squad-backlog-executor.agent.md): state that `iac-author`, `backlog-executor`, and public-pricing `cost-manager` require `none` Azure RBAC by default (`Cost Management Reader` only when `cost-manager` runs authenticated `cost-management:read` actuals/forecasts), and `backlog-executor` uses `tracker-write:<platform>` behind the Impactful-Action Gate without any Azure RBAC grant.
      * Update the `#290` notes in [`squad-src/.github/skills/squad/references/ai-infra-blueprint.md`](../../../../../squad-src/.github/skills/squad/references/ai-infra-blueprint.md), [`squad-src/.github/skills/squad/references/cloud-native-blueprint.md`](../../../../../squad-src/.github/skills/squad/references/cloud-native-blueprint.md), and [`squad-src/.github/skills/squad/references/azure-migrate-blueprint.md`](../../../../../squad-src/.github/skills/squad/references/azure-migrate-blueprint.md) to reference `references/worker-identity-contract.md` and distinguish declarative/`strict` dispatch gating from host-enforced Entra Agent ID RBAC.
    * **References**:
      * [`squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md) — MCP capability and fallback instructions
      * [`squad-src/.github/agents/squad/squad-azure-architect.agent.md`](../../../../../squad-src/.github/agents/squad/squad-azure-architect.agent.md) — Azure Architect charter
      * [`squad-src/.github/agents/squad/squad-azure-diagnose.agent.md`](../../../../../squad-src/.github/agents/squad/squad-azure-diagnose.agent.md) — Azure Diagnose charter
      * [`squad-src/.github/agents/squad/squad-asbuilt-author.agent.md`](../../../../../squad-src/.github/agents/squad/squad-asbuilt-author.agent.md) — As-Built Author charter
      * [`squad-src/.github/agents/squad/squad-deployer.agent.md`](../../../../../squad-src/.github/agents/squad/squad-deployer.agent.md) — Deployer charter
      * [`squad-src/.github/agents/squad/squad-iac-author.agent.md`](../../../../../squad-src/.github/agents/squad/squad-iac-author.agent.md) — IaC Author charter
      * [`squad-src/.github/agents/squad/squad-cost-manager.agent.md`](../../../../../squad-src/.github/agents/squad/squad-cost-manager.agent.md) — Cost Manager charter
      * [`squad-src/.github/agents/squad/squad-backlog-executor.agent.md`](../../../../../squad-src/.github/agents/squad/squad-backlog-executor.agent.md) — Backlog Executor charter
      * [`squad-src/.github/skills/squad/references/ai-infra-blueprint.md`](../../../../../squad-src/.github/skills/squad/references/ai-infra-blueprint.md) — AI infra blueprint (`#290` reference)
      * [`squad-src/.github/skills/squad/references/cloud-native-blueprint.md`](../../../../../squad-src/.github/skills/squad/references/cloud-native-blueprint.md) — Cloud-native blueprint (`#290` reference)
      * [`squad-src/.github/skills/squad/references/azure-migrate-blueprint.md`](../../../../../squad-src/.github/skills/squad/references/azure-migrate-blueprint.md) — Azure migrate blueprint (`#290` reference)
    * **Dependencies**: `P01-T01`, `P03-T02`

  * [x] `P04-T02` — Update security model, connector templates, public documentation, and execute full validation suite
    * **Goals**: Document the worker Entra Agent ID trust boundary, audit attribution matrix, and opt-in configuration in `SECURITY.md`, `docs/security/security-model.md`, connector templates, and Eleventy site sources, then verify all PowerShell and documentation test suites pass.
    * **Requirements**: `FR-001`, `FR-011`, `FR-012`, `NFR-003`, `NFR-004`, `NFR-006`, `NFR-007`, `NFR-008`
    * **Details**:
      * Update [`squad-src/.github/skills/squad/SECURITY.md`](../../../../../squad-src/.github/skills/squad/SECURITY.md) and [`docs/security/security-model.md`](../../../../../docs/security/security-model.md):
        * Add a dedicated **Worker-Level Identity & Capability Boundary (`#290`)** section covering:
          1. **Repository-Owned vs. Host/Tenant-Owned Split**: What HVE Squad enforces locally (schema validation, secret rejection, `Primary`/`Alternate`/connector binding specificity, retry identity pinning, `strict`-mode fail-closed refusal, and `history/<agent>.md` provenance) vs. what requires an external host/broker and tenant admin (Entra Agent Blueprint/Identity provisioning, FIC/Managed Identity token acquisition, per-worker MCP credential brokering, and Azure RBAC assignments).
          2. **Audit Attribution Matrix**: Explain what each log surface captures and omits:
             * **Microsoft Entra ID Sign-In Logs**: Captures token issuance per `Agent Client ID` / `Agent Object ID` and `AgentSignIn` filter facets (`isAgent`),
             * **Azure Activity Log**: Captures control-plane write actions (`PUT`, `POST`, `DELETE`) with `claims.oid` = `Agent Object ID`, but **omits** control-plane `GET` reads, data-plane operations, and pre-authorization `403` RBAC denials,
             * **Azure Monitor Resource / Diagnostic Logs**: Captures data-plane operations and resource-level denials when diagnostic settings are enabled in the tenant,
             * **Squad Local `history/<agent>.md` & `decisions.md`**: Captures declared/host-attested `bindingId`, `agentObjectId`, `enforcementStatus`, and human gate approvals inside the repository.
          3. **Preserved Human Gates**: State unconditionally that `strict` worker identity binding never replaces or weakens the Impactful-Action Gate (`impactful-action-gate.ps1`), Tracker-Write Gate (`dispatch-guards.ps1`), Intake Gate, or final human validation.
      * Update [`docs/templates/connector-example/consumer-team.1.1.md`](../../../../../docs/templates/connector-example/consumer-team.1.1.md) and [`docs/templates/connector-example/CONSUMER-GUIDE.md`](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md) with an opt-in `## Identity Bindings` example using placeholder UUIDs (`00000000-0000-0000-0000-000000000000`) and clear non-claim notes.
      * If public site source pages under `site/` reference `#290` or connector security, update the source templates and run `npm run docs:build` / `npm run docs:check` / `npm run docs:test` to keep generated `docs/` (`EN` and `FR`) synchronized.
      * Run the complete validation suite:
        * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0 -Output Detailed"`
        * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier1 -Output Detailed"`
        * `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1`
        * `npm run docs:check`
        * `npm run docs:test`
    * **References**:
      * [`squad-src/.github/skills/squad/SECURITY.md`](../../../../../squad-src/.github/skills/squad/SECURITY.md) — Skill-level security model and controls
      * [`docs/security/security-model.md`](../../../../../docs/security/security-model.md) — Repository security model and threat register
      * [`docs/templates/connector-example/consumer-team.1.1.md`](../../../../../docs/templates/connector-example/consumer-team.1.1.md) — Sample consumer `team.md` for Contract `1.1`
      * [`docs/templates/connector-example/CONSUMER-GUIDE.md`](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md) — Consumer integration guide
      * [`tests/tier0/HotFileBudget.Tests.ps1`](../../../../../tests/tier0/HotFileBudget.Tests.ps1) — Hot-file line and byte budget check
      * [`tests/tier1/StateContract.Tests.ps1`](../../../../../tests/tier1/StateContract.Tests.ps1) — State contract and schema integrity tests
    * **Dependencies**: `P01-T02`, `P02-T03`, `P03-T02`, `P04-T01`

* [ ] `P05` — Post-review remediation for required findings `RV-001` through `RV-006`
  * **Goals**: Resolve all six required findings (`RV-001`–`RV-006`) from the post-implementation review (`2026-11-29-entra-agent-id-review.md`) without regressing `Identity mode: off` default compatibility, closed `state.json` (`1.4`) and ten-field `#### Consumption` schemas, no-secret guards, prompt-prefill / hot-file / cold-core baselines, human approval gates, or external-host boundaries, then run a bounded repeat-review limited to confirming `RV-001`..`RV-006` are resolved.
  * **Dependencies**: `P01`, `P02`, `P03`, `P04`
  * **Changes in the map**: `Resolve-SquadIdentityBinding.ps1`, `New-SquadDispatchPlan.ps1`, `Write-SquadHandoff.ps1`, `dispatch-guards.ps1`, `worker-identity-contract.md`, `CoordinatorRuntime.Tests.ps1`

  * [ ] `P05-T01` — Disambiguate `## Connector Bindings` vs. `## Identity Bindings` in `Resolve-SquadConnectorHistory.ps1` and restore `WriteSquadHandoff.Tests.ps1` (`RV-001`)
    * **Goals**: Ensure `Get-SquadConnectorBindingIdentityModel` in `Resolve-SquadConnectorHistory.ps1` selects only `## Connector Bindings` tables and never confuses an opt-in `## Identity Bindings` table (which shares the `'Binding ID'` column name) for a malformed connector binding table, restoring 99/99 passing assertions in `tests/tier0/WriteSquadHandoff.Tests.ps1`.
    * **Requirements**: `FR-001`, `FR-002`, `FR-006`, `FR-011`, `NFR-001`, `NFR-003`, `NFR-006`, `NFR-008`
    * **Details**:
      * **Evidence & Root Cause (`RV-001`)**:
        * In [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1), `Get-SquadConnectorBindingIdentityModel` filters candidate tables with `$candidates = @($tables | Where-Object { 'Binding ID' -in $_.Header -or 'Connector ID' -in $_.Header -or 'Role Mode' -in $_.Header })` and rejects the file with `Reason = 'incomplete-binding-columns'` whenever `$candidates.Count -ne $bindingTables.Count`.
        * Because `## Identity Bindings` also uses `'Binding ID'` as its first column, any `team.md` containing both `## Connector Bindings` and `## Identity Bindings` (including [`docs/templates/connector-example/consumer-team.1.1.md`](../../../../../docs/templates/connector-example/consumer-team.1.1.md)) yields `$candidates.Count = 2` vs. `$bindingTables.Count = 1`, causing `Write-SquadHandoff.ps1` to fail closed with `Reason = 'incomplete-binding-columns'` and breaking `It 'persists two file-drop agent results with separate identities under a federation member'` in [`tests/tier0/WriteSquadHandoff.Tests.ps1`](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1).
      * **Concrete Implementation Tasks**:
        * Update `Get-SquadConnectorBindingIdentityModel` in [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1) so `$candidates` explicitly excludes `## Identity Bindings` tables—specifically tables whose header contains worker-identity columns (`'Tenant ID'`, `'Agent Object ID'`, `'Agent Client ID'`, `'Endpoint Scope'`, `'Blueprint ID'`, `'Agent Blueprint ID'`, `'Host Adapter'`, `'Allowed Capabilities'`, `'Target Scopes'`, or `'Desired RBAC Roles'`) without connector-binding columns (`'Connector ID'`, `'Manifest'`, `'Endpoint Kind'`, `'Role Mode'`).
        * Retain fail-closed `incomplete-binding-columns` detection for genuinely truncated or malformed `## Connector Bindings` tables (where `'Connector ID'`, `'Manifest'`, `'Endpoint Kind'`, `'Role Mode'`, or `'Binding ID'` appears without the complete 6-column connector header and without worker-identity columns).
        * Add a dedicated regression test in [`tests/tier0/WriteSquadHandoff.Tests.ps1`](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1) verifying that `Write-SquadHandoff.ps1` succeeds when `team.md` contains both `## Connector Bindings` and `## Identity Bindings` (in both root and federated member squads) and still fails closed with `incomplete-binding-columns` when `## Connector Bindings` itself omits required columns.
      * **Validation Commands & Acceptance Condition**:
        * Run `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/WriteSquadHandoff.Tests.ps1 -Output Detailed"` and verify all 99+ tests pass (`0 Failed`), including `persists two file-drop agent results with separate identities under a federation member`.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) — Required finding `RV-001`
      * [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1) — Connector history identity model parser
      * [`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1) — Consolidated handoff persistence script
      * [`tests/tier0/WriteSquadHandoff.Tests.ps1`](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1) — Tier 0 handoff persistence test suite
    * **Dependencies**: `P03-T02`

  * [ ] `P05-T02` — Align `worker-identity-contract.md`, `consumer-team.1.1.md`, `CONSUMER-GUIDE.md`, and `docs/security/security-model.md` with the closed 13-column schema, header `Identity mode`, valid `Host Adapter` values, and distinct synthetic IDs (`RV-002`)
    * **Goals**: Eliminate schema, header-placement, adapter-enum, and duplicate-UUID drift between the normative contract, consumer example templates, security documentation, and `Read-SquadIdentityBindings` in `Resolve-SquadIdentityBinding.ps1`.
    * **Requirements**: `FR-001`, `FR-002`, `FR-003`, `FR-012`, `NFR-001`, `NFR-002`, `NFR-006`, `NFR-007`
    * **Details**:
      * **Evidence & Root Cause (`RV-002`)**:
        * [`squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1) enforces a closed 13-column `## Identity Bindings` schema (`Binding ID | Role | Member Name | Endpoint Scope | Tenant ID | Agent Object ID | Agent Client ID | Blueprint ID | Cloud | Host Adapter | Allowed Capabilities | Target Scopes | Desired RBAC Roles`), parses `Identity mode:` only from the `team.md` header above the first `## ` heading (`Get-SquadIdentityModeFromTeam`), validates `Host Adapter` against `@('maf-broker', 'foundry-agent-id', 'custom-adapter', 'none')`, and flags shared `Agent Object ID` reuse across roles.
        * However, [`docs/templates/connector-example/consumer-team.1.1.md`](../../../../../docs/templates/connector-example/consumer-team.1.1.md) places `* **Identity mode**: off` inside `## Identity Bindings` (after `## Members` and `## Connector Bindings`), uses an unparseable 12-column schema (`Target Kind | Target | ... | Agent Blueprint ID | ... | Credential Flow | Sponsor UPN / Group | ...`), uses `Host Adapter = connector-broker` (invalid enum), and repeats `00000000-0000-0000-0000-000000000000` for `Agent Object ID` across both `researcher` and `developer`.
        * Similarly, [`docs/templates/connector-example/CONSUMER-GUIDE.md`](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md) and [`docs/security/security-model.md`](../../../../../docs/security/security-model.md) describe the 12-column schema and `connector-broker` / `mcp-broker` adapters, and [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) repeats `00000000-0000-0000-0000-000000000000` across distinct roles (`azure-architect`, `deployer`, `backlog-executor`) in its sample table.
      * **Concrete Implementation Tasks**:
        * Update [`docs/templates/connector-example/consumer-team.1.1.md`](../../../../../docs/templates/connector-example/consumer-team.1.1.md) to:
          1. Place `Identity mode: off` in the top `team.md` header block above `## Members`,
          2. Replace the 12-column `## Identity Bindings` table with the canonical 13-column schema (`Binding ID | Role | Member Name | Endpoint Scope | Tenant ID | Agent Object ID | Agent Client ID | Blueprint ID | Cloud | Host Adapter | Allowed Capabilities | Target Scopes | Desired RBAC Roles`),
          3. Use valid `Host Adapter` values (`custom-adapter`, `maf-broker`, `foundry-agent-id`, or `none`) and valid `Endpoint Scope` tokens (`connector:research-primary`, `connector:dev-second-opinion`), and
          4. Keep `00000000-0000-0000-0000-000000000000` in `Tenant ID` / `Blueprint ID` (preserving the existing regex assertion in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)) while assigning distinct synthetic `Agent Object ID` / `Agent Client ID` values per role (`00000000-0000-4000-8000-000000000001` and `00000000-0000-4000-8000-000000000002`) so `Read-SquadIdentityBindings` validates `consumer-team.1.1.md` with `valid = $true` and zero errors.
        * Update [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) so its sample `## Identity Bindings` table uses distinct synthetic `Agent Object ID` and `Agent Client ID` UUIDs per role (`00000000-0000-4000-8000-000000000001`, `00000000-0000-4000-8000-000000000002`, `00000000-0000-4000-8000-000000000003`) while explaining that all-zero UUIDs (`00000000-0000-0000-0000-000000000000`) are rejected in `strict` mode (`placeholder-uuid-forbidden-in-strict-mode`).
        * Update [`squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1) so if an `off`/`advisory` fixture uses the all-zero placeholder UUID (`00000000-0000-0000-0000-000000000000`), `$memberRow.sharedPrincipalViolation` is only flagged when `$modeInfo.effectiveMode -ceq 'strict'` or `$oidKey -ne $zeroUuid` (matching the existing error gate while keeping non-zero shared principals flagged across modes).
        * Update [`docs/templates/connector-example/CONSUMER-GUIDE.md`](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md) and [`docs/security/security-model.md`](../../../../../docs/security/security-model.md) to list the exact 13 columns, header-level `Identity mode: off|advisory|strict` placement above `## Members`, and the closed `Host Adapter` set (`maf-broker`, `foundry-agent-id`, `custom-adapter`, `none`).
        * Add a Tier 0 test in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) asserting that `Read-SquadIdentityBindings -TeamPath docs/templates/connector-example/consumer-team.1.1.md` returns `valid = $true`, `errors.Count = 0`, `bindings.Count = 2`, and `effectiveMode = 'off'`, and that re-evaluating those rows under `-RequestedIdentityMode 'advisory'` also yields `valid = $true` with zero `sharedPrincipalViolation` flags.
      * **Validation Commands & Acceptance Condition**:
        * Run `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/CoordinatorRuntime.Tests.ps1 -Output Detailed"` and `npm run docs:check` / `npm run docs:test`; verify `Read-SquadIdentityBindings` parses `consumer-team.1.1.md` with `valid = $true` and `errors.Count = 0`.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) — Required finding `RV-002`
      * [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) — Normative worker identity contract
      * [`docs/templates/connector-example/consumer-team.1.1.md`](../../../../../docs/templates/connector-example/consumer-team.1.1.md) — Sample consumer `team.md` (`1.1`)
      * [`docs/templates/connector-example/CONSUMER-GUIDE.md`](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md) — Consumer integration guide
      * [`docs/security/security-model.md`](../../../../../docs/security/security-model.md) — Repository security model
    * **Dependencies**: `P05-T01`

  * [ ] `P05-T03` — Fix `PSCustomObject` dictionary indexing in `New-SquadDispatchPlan.ps1` and add `both`-mode advisory + blocked-dependency regressions (`RV-003`)
    * **Goals**: Eliminate PowerShell runtime indexing exceptions (`Unable to index into an object of type System.Management.Automation.PSCustomObject`) when `New-SquadDispatchPlan.ps1` attaches `connectorBinding` in `both` mode (`off`/`advisory`) or marks a dependent unit's `identityBinding.status = 'blocked'` on upstream dependency failure.
    * **Requirements**: `FR-004`, `FR-006`, `FR-008`, `NFR-001`, `NFR-006`
    * **Details**:
      * **Evidence & Root Cause (`RV-003`)**:
        * `Resolve-SquadIdentityBinding` returns `[pscustomobject]`, not `[hashtable]`.
        * In [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1), two branches index into `$primaryId` / `$node.endpoint['identityBinding']` using dictionary bracket syntax:
          1. When `$selection.Choice -ceq 'both'` and `$identityMode -cne 'strict'`, `$idRes = $primaryId; $idRes['connectorBinding'] = $connectorId` throws `InvalidOperation: Unable to index into an object of type System.Management.Automation.PSCustomObject`.
          2. When a unit is blocked by an upstream dependency (`$blockedDep.Count -gt 0`) and `$null -ne $node.endpoint['identityBinding']`, `$node.endpoint['identityBinding']['status'] = 'blocked'` throws the same `InvalidOperation` exception if `identityBinding` is a `[pscustomobject]`.
      * **Concrete Implementation Tasks**:
        * Update [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) to set or mutate properties on `$idRes` / `$node.endpoint['identityBinding']` safely whether the object is an `[System.Collections.IDictionary]` or `[pscustomobject]` (using `Add-Member -InputObject ... -NotePropertyName ... -NotePropertyValue ... -Force` or constructing an `[ordered]` hashtable / `[pscustomobject]` consistently).
        * Add deterministic Tier 0 regression tests in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) covering:
          1. `New-SquadDispatchPlan.ps1` for a `both`-mode connector role under `Identity mode: advisory` and `Identity mode: off`, verifying `endpoint.identityBinding.connectorBinding` is populated without throwing, and
          2. `New-SquadDispatchPlan.ps1` for a two-unit dependency chain (`unit-a` -> `unit-b`) where `unit-a` is blocked (e.g., in `strict` or `advisory` mode) and `unit-b` has a resolved `[pscustomobject]` `identityBinding`, verifying `unit-b` transitions to `blocked-dependency` (`endpoint.identityBinding.status = 'blocked'`) without throwing.
      * **Validation Commands & Acceptance Condition**:
        * Run `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/CoordinatorRuntime.Tests.ps1 -Output Detailed"` and verify both new regression tests pass with zero runtime exceptions.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) — Required finding `RV-003`
      * [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) — Single-call dispatch planner
      * [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) — Tier 0 coordinator runtime test suite
    * **Dependencies**: `P02-T02`

  * [ ] `P05-T04` — Enforce `isolationKey` / principal / `targetScope`-aware parallel wave partitioning in `New-SquadDispatchPlan.ps1` (`RV-004`)
    * **Goals**: Ensure the wave scheduler in `New-SquadDispatchPlan.ps1` partitions parallel candidate units into separate sequential waves whenever two units share the same non-zero worker principal (`tenantId` + `agentObjectId`), share an `isolationKey`, or have conflicting/overlapping `targetScope` boundaries in `advisory`/`strict` identity modes.
    * **Requirements**: `FR-004`, `FR-008`, `NFR-001`, `NFR-005`, `NFR-006`
    * **Details**:
      * **Evidence & Root Cause (`RV-004`)**:
        * `New-SquadDispatchPlan.ps1` emits `endpoint.identityBinding.isolationKey` (`<tenantId>:<agentObjectId>:<bindingId>:<unitId>`), which is always unique per unit because `<unitId>` is suffixed, and the wave builder checks only `$candidate.parallel` and `writePaths` overlap.
        * As a result, two `parallel: true` units that share the same underlying worker principal (`tenantId` + `agentObjectId`, e.g., two units dispatched to the same bound role or two bindings sharing a principal in `advisory` mode) or target overlapping ARM/tracker `targetScope` prefixes (when at least one unit requests a mutating capability or both contend on the same scope boundary under worker identity isolation) are scheduled in the same wave instead of being partitioned into subsequent waves.
      * **Concrete Implementation Tasks**:
        * Add a deterministic helper `Test-SquadIdentityWaveConflict` in [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) and invoke it alongside the `writePaths` conflict check during wave construction:
          1. Extract each candidate unit's resolved `endpoint.identityBinding` (`tenantId`, `agentObjectId`, `bindingId`, `isolationKey`, `allowedCapabilities`) and unit `targetScope` / `requiredCapabilities`.
          2. Treat two concurrent candidate units as conflicting for the same wave when `identityMode` is `advisory` or `strict` (or both units carry active worker identity bindings) and any of the following holds:
             * Both units resolve to the same non-empty, non-zero `(tenantId, agentObjectId)` worker principal (preventing concurrent token-cache / stdio MCP session contention on the same Entra Agent ID across parallel units),
             * Both units carry identical `isolationKey` values, or
             * Both units specify non-`none` `targetScope` values that are equal or prefix-overlapping (`$scopeA -ceq $scopeB` or one is a `/` prefix of the other) and either `identityMode -ceq 'strict'` or at least one unit requests a mutating capability (`azure-deployment:*`, `tracker-write:*`).
          3. When a conflict is detected, defer the second candidate out of `$waveUnits` so it is scheduled deterministically into the next wave (`wave 2`, etc.) without failing the plan.
        * Add deterministic Tier 0 tests in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) proving:
          1. Two `parallel: true` units with distinct worker principals and disjoint `targetScope` values (`rg-alpha` vs. `rg-beta`) are scheduled in the **same** wave (`waves.Count = 1`),
          2. Two `parallel: true` units sharing the same worker principal `(tenantId, agentObjectId)` are partitioned into **separate** waves (`waves.Count = 2`), and
          3. Two `parallel: true` units with overlapping `targetScope` boundaries (`/subscriptions/.../resourceGroups/rg-shared` or subscription prefix vs. child resource group) in `strict` mode are partitioned into **separate** waves (`waves.Count = 2`).
      * **Validation Commands & Acceptance Condition**:
        * Run `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/CoordinatorRuntime.Tests.ps1 -Output Detailed"` and `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier1/ModelRouting.Tests.ps1 -Output Detailed"`; verify all wave-partitioning tests pass.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) — Required finding `RV-004`
      * [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) — Wave scheduler and dispatch planner
      * [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) — Tier 0 coordinator runtime test suite
    * **Dependencies**: `P05-T03`

  * [ ] `P05-T05` — Canonicalize `strict`-mode `Squad Researcher` (`azure-resource:read` / `ado-query:read`) and `Squad Connector` (`connector:invoke`) capability tokens in `dispatch-guards.ps1` (`RV-005`)
    * **Goals**: Align every capability token passed by `scripts/plugin-hooks/dispatch-guards.ps1` to `Resolve-SquadIdentityBinding` with the closed `$script:WorkerIdentityClosedCapabilities` vocabulary so legitimate host-attested `Squad Researcher` and `Squad Connector` dispatches succeed in `strict` mode while unbrokered or unauthorized dispatches remain denied.
    * **Requirements**: `FR-002`, `FR-004`, `FR-005`, `FR-010`, `NFR-001`, `NFR-006`
    * **Details**:
      * **Evidence & Root Cause (`RV-005`)**:
        * In [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1), when `$isResearcher` matches an Azure/ADO prompt in `strict` mode, the hook calls `Resolve-SquadIdentityBinding` with `-RequiredCapabilities @('azure-read')`.
        * Similarly, `$specialistMap` maps `Squad Connector` to `Capability = 'external-connector'`.
        * In [`squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1), `$script:WorkerIdentityClosedCapabilities` contains `'azure-resource:read'` and `'ado-query:read'` (plus pattern `^connector:[a-z0-9][a-z0-9._:-]*$`), not `'azure-read'` or `'external-connector'`. Consequently, even when `team.md` binds `researcher` with `Allowed Capabilities: azure-resource:read, ado-query:read` (or `Squad Connector` with `connector:invoke`) and supplies a valid `[WorkerIdentityBinding: ...; Enforcement: host-attested; Adapter: ...]` marker, `Resolve-SquadIdentityBinding` returns `status = 'blocked'` (`capability-not-allowed-for-worker`).
      * **Concrete Implementation Tasks**:
        * Update [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) so:
          1. When `$isResearcher` matches an ADO query prompt (`ado\s+query`, `wiql`, `az\s+boards`, `azure-devops`), `$reqCaps` is `@('ado-query:read')`; when it matches an Azure/SQL resource prompt (`@azure/mcp`, `az\s+(resource|group|account|monitor|deployment|sql|arcdata)`, `azure-resource`), `$reqCaps` is `@('azure-resource:read')` (or both when both patterns appear in the prompt).
          2. In `$specialistMap`, `Squad Connector` uses canonical capability token `'connector:invoke'` (matching `^connector:[a-z0-9][a-z0-9._:-]*$`).
        * Add Tier 0 tests in [`tests/tier0/Build-SquadPlugin.Tests.ps1`](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1) or [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) proving for `Identity mode: strict`:
          1. `Squad Researcher` with an Azure resource prompt is **denied** when unbrokered or lacking `azure-resource:read`, and **allowed** (`permissionDecision != 'deny'`) when `team.md` binds `researcher` with `azure-resource:read` and the prompt carries `[WorkerIdentityBinding: <id>; Enforcement: host-attested; Adapter: maf-broker]`,
          2. `Squad Researcher` with an ADO WIQL/query prompt is **denied** when unbrokered or lacking `ado-query:read`, and **allowed** when `team.md` binds `researcher` with `ado-query:read` and the prompt carries the host-attested marker, and
          3. `Squad Connector` is **allowed** when bound with `connector:invoke` + host-attested marker and **denied** when unbrokered.
      * **Validation Commands & Acceptance Condition**:
        * Run `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/Build-SquadPlugin.Tests.ps1, tests/tier0/CoordinatorRuntime.Tests.ps1 -Output Detailed"` and verify both allowed and denied `strict`-mode hook cases pass.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) — Required finding `RV-005`
      * [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) — PreToolUse `task` dispatch guard hook
      * [`squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1) — Closed capability token validator
      * [`tests/tier0/Build-SquadPlugin.Tests.ps1`](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1) — Plugin hook test suite
    * **Dependencies**: `P03-T02`

  * [ ] `P05-T06` — Eliminate contract-to-implementation field/wording drift in `worker-identity-contract.md` and explicitly reconcile the 11 instruction/reference pointer surfaces within hot-file/prefill baselines (`RV-006`)
    * **Goals**: Synchronize every field name, section placement rule, script name, and reason code in `worker-identity-contract.md` (and companion docs) with the implemented PowerShell runtime, and explicitly reconcile the 11 instruction/reference pointer surfaces noted in `RV-006` without violating zero-headroom hot-file, prompt-prefill, cold-core, or table-header baselines.
    * **Requirements**: `FR-002`, `FR-004`, `FR-007`, `FR-009`, `FR-011`, `FR-012`, `NFR-003`, `NFR-005`, `NFR-006`, `NFR-007`
    * **Details**:
      * **Evidence & Root Cause (`RV-006`)**:
        * Review finding `RV-006` identified four concrete contract-to-implementation field/wording drifts in [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md):
          1. **History provenance format**: Section 9 of `worker-identity-contract.md` shows a `#### Identity Provenance` Markdown sub-heading in `history/<agent>.md`, whereas [`squad-src/.github/skills/squad/references/entry-schemas.md`](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) and [`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1) emit a single additive bullet `* **Worker Identity Binding**: mode=<mode>; ...` immediately after the closed ten-field `#### Consumption` JSON block and explicitly forbid adding a `#### Identity Provenance` heading.
          2. **Autopilot escalation field name**: Section 4 of `worker-identity-contract.md` states `New-SquadDispatchPlan.ps1` sets `autopilotHalt = $true`, whereas [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) emits `autopilotAction = 'halt-and-escalate'` (or `'continue'`).
          3. **Host capability input shape**: Section 3 of `worker-identity-contract.md` shows a flat `hostCapabilities` example (`{ "adapter": "maf-broker", "identityBrokered": true, ... }`), whereas `Resolve-SquadIdentityBinding.ps1` and `New-SquadDispatchPlan.ps1` consume the nested shape `hostCapabilities.workerIdentity` (`supported = $true`, `enforcement = 'host-attested'`, `adapter`, `verifiedTransports`, `tenantId`, `cloud`).
          4. **Federation script and reason-code alignment**: `worker-identity-contract.md` references `Initialize-SquadFederation.ps1` (the repository script is [`squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1) / `Initialize-Squad.ps1`) and uses `identity-rebind-denied-on-retry`, `governance-role-binding-prohibited`, `legacy-contract-1.0-strict-identity-unsupported`, and `resume-identity-mismatch` instead of the exact implemented reason codes (`identity-rebind-on-retry-denied`, `governance-role-external-capability-denied`, `v10-unsupported-in-strict-identity-mode`, `changed-dispatch-identity`, `both-mode-shared-principal-denied`, `missing-alternate-identity-binding`, `missing-connector-identity-binding`, `unsupported-host-worker-identity`, `secret-material-rejected`, `placeholder-uuid-forbidden-in-strict-mode`).
        * Additionally, `RV-006` noted 11 instruction/reference files (`squad-roster.instructions.md`, `seed-templates.md`, `00-index.md`, `squad-routing.instructions.md`, `squad-autopilot.instructions.md`, `operating-procedure.md`, `gates-and-modes.md`, `squad-federation.instructions.md`, `squad-state.instructions.md`, `economy-scribe.md`, `scribe-init.md`) where pointer edits were deferred in the initial implementation pass because `HotFileBudget.Tests.ps1`, `PrefillBaseline.Tests.ps1`, `Performance.Tests.ps1`, `Packaging.Tests.ps1`, and `ScribeInitConvergence.Tests.ps1` enforce strict byte/line/token/header budgets (`baselines/hot-file-v0.18.1.json`).
      * **Concrete Implementation Tasks**:
        * Update [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) to fix all four contract-to-implementation drifts:
          1. Replace the `#### Identity Provenance` example in Section 9 with the exact single-line bullet `* **Worker Identity Binding**: mode=<mode>; bindingId=<id>; tenantId=<uuid>; agentObjectId=<uuid>; agentClientId=<uuid>; endpointScope=<scope>; adapter=<adapter>; enforcement=<declared-only|host-attested>` emitted after `#### Consumption` by `Write-SquadHandoff.ps1`, and state explicitly that `#### Identity Provenance` headings are forbidden.
          2. Replace `autopilotHalt = $true` in Section 4 with `autopilotAction = 'halt-and-escalate'` (and `'continue'` when no strict block occurs).
          3. Replace the flat `hostCapabilities` JSON in Section 3 with the canonical nested `hostCapabilities.workerIdentity` object (`{ "workerIdentity": { "supported": true, "enforcement": "host-attested", "adapter": "maf-broker", "verifiedTransports": ["maf-broker"], "tenantId": "...", "cloud": "AzureCloud" } }`), noting that flat fallback keys are accepted by `Resolve-SquadIdentityBinding.ps1` only for backward resilience.
          4. Replace `Initialize-SquadFederation.ps1` with `Get-SquadFederationInitPlan.ps1` / `Initialize-Squad.ps1` and align the Section 4/5/7/8 reason-code tables and prose with the exact reason codes emitted by `Resolve-SquadIdentityBinding.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadConnectorDispatch.ps1`, and `Invoke-SquadConnectorDispatch.ps1`.
        * Explicitly reconcile the 11 instruction/reference pointer surfaces in [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) (by adding a normative **Cross-Reference & Hot-File Boundary Map** table mapping how `SKILL.md`, `entry-schemas.md`, `roster-catalog.md`, `connector-contract.md`, `connector-role-modes.md`, `federation-runtime.md`, and `squad-mcp-capability.instructions.md` serve as the active entrypoint pointers for those 11 hot-file/prefill-locked surfaces under `NFR-005`) and recording the reconciliation in [`.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md`](../changes/2026-11-29-entra-agent-id-changes.md). Where any non-budget-locked reference file among the 11 can accept a compact pointer without breaching `HotFileBudget.Tests.ps1`, `PrefillBaseline.Tests.ps1`, `Performance.Tests.ps1`, `Packaging.Tests.ps1`, or `ScribeInitConvergence.Tests.ps1`, verify with the full Tier 0 suite before keeping the edit.
        * Add a Tier 0 contract-alignment test in [`tests/tier0/CoordinatorRuntime.Tests.ps1`](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) asserting that `worker-identity-contract.md` documents `autopilotAction`, `hostCapabilities.workerIdentity`, `* **Worker Identity Binding**:`, `Get-SquadFederationInitPlan.ps1`, and the canonical implemented reason codes (`identity-rebind-on-retry-denied`, `governance-role-external-capability-denied`, `v10-unsupported-in-strict-identity-mode`, `changed-dispatch-identity`, `both-mode-shared-principal-denied`), and does not prescribe `#### Identity Provenance` or `autopilotHalt`.
        * Run the full validation suite across Tier 0, Tier 1, source headers, and documentation checks, and update [`.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md`](../changes/2026-11-29-entra-agent-id-changes.md) with `P05` remediation evidence.
      * **Validation Commands & Acceptance Condition**:
        * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/WriteSquadHandoff.Tests.ps1, tests/tier0/CoordinatorRuntime.Tests.ps1, tests/tier0/HotFileBudget.Tests.ps1, tests/tier0/PrefillBaseline.Tests.ps1, tests/tier0/Performance.Tests.ps1, tests/tier0/Packaging.Tests.ps1, tests/tier0/ScribeInitConvergence.Tests.ps1 -Output Detailed"`
        * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0 -Output Detailed"`
        * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier1 -Output Detailed"`
        * `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1`
        * `npm run docs:check`
        * `npm run docs:test`
        * All validation commands exit `0` with zero failed Pester assertions, and the subsequent Repeat Review is strictly bounded to confirming `RV-001` through `RV-006` are resolved.
    * **References**:
      * [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) — Required finding `RV-006`
      * [`squad-src/.github/skills/squad/references/worker-identity-contract.md`](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) — Normative worker identity contract
      * [`squad-src/.github/skills/squad/references/entry-schemas.md`](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) — Closed entry and history schemas
      * [`tests/tier0/HotFileBudget.Tests.ps1`](../../../../../tests/tier0/HotFileBudget.Tests.ps1) — Hot-file line and byte budget check
      * [`tests/tier0/PrefillBaseline.Tests.ps1`](../../../../../tests/tier0/PrefillBaseline.Tests.ps1) — Prompt prefill baseline check
    * **Dependencies**: `P05-T01`, `P05-T02`, `P05-T03`, `P05-T04`, `P05-T05`

## Squad Orchestration, Deliverables, and Pre-Implementation Council

### Deliverables and Owning Roles

All roles named below exist on the dispatching sub-squad's [`team.md`](../team.md) (`researcher`, `lead`, `developer`, `tester`, `security`, `supply-chain`, `rai`, `privacy`, `fact-checker`, `scribe`).

| Order | Stage / Batch | Deliverable | Owning Role (`team.md`) | Expected Artifact Path | Dependencies |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | Pre-Implementation Council (Parallel Batch A) | Security Council evaluation of worker identity boundary, fail-closed host attestation, RBAC `what-if` split, and secret-free contract (`CQ-SEC-01`..`CQ-SEC-04`) | `security` (`Security Planner`) | `.copilot-tracking/squad/members/issue-290/decisions.md` (`## Council Verdict` via `scribe`) | Plan artifact (`2026-11-29-entra-agent-id-plan.md`) |
| 2 | Pre-Implementation Council (Parallel Batch A) | RAI Council evaluation of honest capability claims, human-oversight preservation on impactful actions, and autonomous fail-closed behavior (`CQ-RAI-01`..`CQ-RAI-03`) | `rai` (`RAI Planner`) | `.copilot-tracking/squad/members/issue-290/decisions.md` (`## Council Verdict` via `scribe`) | Plan artifact (`2026-11-29-entra-agent-id-plan.md`) |
| 3 | Implement (`P01`) | Worker identity binding contract (`worker-identity-contract.md`), `entry-schemas.md` updates, `Resolve-SquadIdentityBinding.ps1`, `SquadCoordinator.psm1` helpers, and Tier 0 unit tests | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/references/worker-identity-contract.md`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` | Pre-Implementation Council `Go` or `Go-With-Conditions` verdict |
| 4 | Implement (`P02`) | Dispatch brief (`Get-SquadDispatchBrief.ps1`), dispatch planner (`New-SquadDispatchPlan.ps1`), model-routing orthogonality, parallel isolation keys, and federation isolation (`SquadPromotion.psm1`) | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`, `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`, `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` | `P01` |
| 5 | Implement (`P03`) | Connector mode binding (`Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`), plugin hook enforcement (`dispatch-guards.ps1`), and handoff provenance (`Write-SquadHandoff.ps1`) | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`, `scripts/plugin-hooks/dispatch-guards.ps1`, `squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`, `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` | `P01`, `P02` |
| 6 | Implement (`P04`) | MCP capability fallback rules (`squad-mcp-capability.instructions.md`), Azure/tracker agent charters, blueprints, `SECURITY.md`, `docs/security/security-model.md`, connector templates, and full Tier 0/Tier 1/docs test verification | `developer` (`Squad Implementor`) | `squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`, `squad-src/.github/skills/squad/SECURITY.md`, `docs/security/security-model.md`, `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` | `P01`, `P02`, `P03` |
| 7 | Review (Initial) | Post-implementation functional, security-boundary, and test verification review against `P01`–`P04` and Council conditions (`Verdict: Fail` with `RV-001`..`RV-006`) | `tester` (`Squad Reviewer`) | `.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md` | `P01`–`P04` complete |
| 8 | Implement (`P05` Remediation) | Remediate required review findings `RV-001`..`RV-006` across `Resolve-SquadConnectorHistory.ps1`, `Resolve-SquadIdentityBinding.ps1`, `New-SquadDispatchPlan.ps1`, `dispatch-guards.ps1`, `worker-identity-contract.md`, `consumer-team.1.1.md`, `CONSUMER-GUIDE.md`, `docs/security/security-model.md`, and Tier 0 regression suites (`WriteSquadHandoff.Tests.ps1`, `CoordinatorRuntime.Tests.ps1`, `Build-SquadPlugin.Tests.ps1`) | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`, `scripts/plugin-hooks/dispatch-guards.ps1`, `squad-src/.github/skills/squad/references/worker-identity-contract.md`, `docs/templates/connector-example/consumer-team.1.1.md`, `.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md` | `P01`–`P04` complete; Review `RV-001`..`RV-006` |
| 9 | Repeat Review (`P05` Bounded) | Bounded repeat-review pass strictly limited to confirming required findings `RV-001` through `RV-006` are resolved and all validation suites pass | `tester` (`Squad Reviewer`) | `.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md` | `P05` (`P05-T01`..`P05-T06`) complete |

### Implement Shape

* **Implement Shape**: `single-build`
* **Reason**: Within both the initial **Implement** stage (`P01`–`P04`) and the follow-up **Implement (`P05` Remediation)** stage (`P05-T01`–`P05-T06`), `developer` (`Squad Implementor`) is the single artifact-owning implementation role on [`team.md`](../team.md) because all production PowerShell scripts (`Resolve-SquadConnectorHistory.ps1`, `Resolve-SquadIdentityBinding.ps1`, `New-SquadDispatchPlan.ps1`), plugin hooks (`dispatch-guards.ps1`), contract/template docs (`worker-identity-contract.md`, `consumer-team.1.1.md`, `CONSUMER-GUIDE.md`, `docs/security/security-model.md`), and Pester suites are tightly coupled in the same repository checkout. After `developer` completes `P05`, `tester` (`Squad Reviewer`) runs a bounded repeat-review limited to confirming `RV-001`..`RV-006` are resolved.

### Pre-Implementation Council Requirement (`security` and `rai`)

Before dispatching `developer` (`Squad Implementor`) for `P01`–`P04`, the Squad Coordinator must convene a pre-implementation Council with the roster's `security` (`Security Planner`) and `rai` (`RAI Planner`) roles (and optionally `privacy` / `supply-chain` if the coordinator elects full four-pillar coverage) to resolve and record a `## Council Verdict` in [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md) on the following exact plan questions:

1. **`CQ-SEC-01` (Trust Boundary & Host Attestation — `security`)**: Does the planned separation between repository-owned declarative bindings (`## Identity Bindings` + `Resolve-SquadIdentityBinding.ps1`) and caller-supplied `hostCapabilities.workerIdentity` attestation (`declared-only` in `advisory` mode vs. fail-closed `host-attested` in `strict` mode) prevent false claims of runtime principal isolation while remaining testable offline in this checkout?
2. **`CQ-SEC-02` (ARM `what-if` Permission Split & Impactful-Action Gate — `security`)**: Because Azure ARM `what-if` requires deployment-write permissions (`Microsoft.Resources/deployments/whatIf/action` and `Microsoft.Resources/deployments/write`), is separating `azure-deployment:what-if` from `azure-deployment:apply` in `Allowed Capabilities` combined with the mandatory human Impactful-Action Gate (`impactful-action-gate.ps1`) sufficient for `Squad Deployer` in `strict` mode, or must `strict` mode also require separate preview vs. apply `Endpoint Scope` bindings when a host supports split deployment principals?
3. **`CQ-SEC-03` (No-Fallback Rule in `strict` Mode — `security`)**: Does forbidding `azure-resource` -> `az` CLI (`az login`) fallback and shared `Squad Researcher` fallback for authenticated Azure/tracker calls in `strict` mode (`P04-T01`), while preserving fallback in `off` and `advisory` modes, satisfy least-privilege and non-impersonation requirements without breaking existing default squads?
4. **`CQ-SEC-04` (Connector `replace`/`add`/`both` and Resume Pinning — `security`)**: Does requiring explicit `connector:<binding-id>` bindings in `replace`/`add`, distinct `Agent Object ID` principals between internal `primary` and external `connector:<binding-id>` in `both` mode, and `identityHash` pinning across `.squad-connector/<taskId>.state.json` resume cycles close the cross-boundary identity substitution risks identified in Research Finding 5?
5. **`CQ-RAI-01` (Honest Capability & Audit Disclosure — `rai`)**: Do the planned updates to `worker-identity-contract.md`, `SECURITY.md`, `docs/security/security-model.md`, and the pack blueprints (`ai-infra`, `cloud-native`, `azure-migrate`) transparently disclose what native Copilot vs. external brokers (`maf-broker` / `foundry-agent-id`) can enforce and what Azure Activity Log omits (reads and `403` pre-auth denies)?
6. **`CQ-RAI-02` (Preservation of Human Oversight Gates — `rai`)**: Does the plan ensure that a valid worker Entra Agent ID binding or `strict` mode attestation never weakens, auto-approves, or bypasses the human Impactful-Action Gate, Tracker-Write Gate, Intake Gate, or `confirm`-tier autonomy checks?
7. **`CQ-RAI-03` (Fail-Closed Autonomous Refusal — `rai`)**: When an autopilot or autonomous turn encounters a missing binding, unsupported host capability, or retry identity mismatch in `strict` mode, does returning a structured `blocked` status (rather than silently escalating to the human's ambient `az login` identity or guessing a fallback principal) satisfy HVE Squad responsible-use and human-agency requirements?

## User Decisions and Requirements

### Confirmed User Direction

* Proceed with `microsoft/hve-squad#290` in `autopilot` mode using `ranked` model routing under squad root `.copilot-tracking/squad/members/issue-290`.
* Execute the `Plan` stage only (`2026-11-29-entra-agent-id-plan.md`); do not implement production changes or invoke downstream workers during this planning turn.
* For the Follow-up Plan pass after the initial `Review` returned `Fail` ([`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md)): preserve completed `P01`–`P04` (`[x]`), do not rerun `Research` or `Council`, append remediation phase `P05` (`P05-T01`–`P05-T06`) covering required findings `RV-001` through `RV-006`, include a bounded repeat-review condition limited to confirming `RV-001`..`RV-006` are resolved, and leave optional `OPT-001`..`OPT-004` unselected unless a required fix naturally addresses them.
* Define scoped, testable acceptance criteria for what `microsoft/hve-squad` can own in this repository: opt-in declarative worker identity bindings, strict validation, host/adapter capability checks, fail-closed handling, identity-aware dispatch metadata, and honest audit/capability documentation.
* Explicitly separate repository-owned contract/policy work from tenant Entra provisioning, token acquisition, MAF/Foundry/native host enforcement, MCP downstream credential behavior, Azure RBAC grants, and live audit proof that cannot be completed in this checkout.
* Never imply that a repository declaration, prompt, connector file, or model route is itself a security boundary or principal.
* Preserve current behavior by default (`Identity mode: off` when absent).
* Preserve every impactful-action, approval, and final human-validation gate; `strict` mode must refuse protected calls or unsupported execution paths instead of falling back to a human, coordinator, or shared identity.

### Planning Decisions and Feedback

* Decision participation mode: `agent-owned` (`autopilot` mode under parent Squad Coordinator contract)

| Decision ID | Group | Affected Tasks | Question or Choice | Selected Option | Status | Owner | Rationale or Requested Input | Source / Evidence | Readiness Effect |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `PD-001` | Binding storage surface | `P01-T01`, `P01-T02`, `P03-T02` | Where should opt-in worker Entra Agent ID bindings live so `state.json` schema `1.4` remains closed? | Option A: `Identity mode: off\|advisory\|strict` header field plus optional `## Identity Bindings` table in `team.md`, with additive provenance bullets in `history/<agent>.md` | `confirmed` | `agent-owned` | `team.md` is already parsed once by `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, and `Resolve-SquadConnectorDispatch.ps1`; keeping `state.json` (`1.4`) and `#### Consumption` untouched preserves closed-schema invariants (`C10`). | [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md) (`D1`, `C10`) | Unblocks `P01`–`P03` |
| `PD-002` | Native host enforcement posture | `P01-T02`, `P02-T02`, `P03-T02` | How should `New-SquadDispatchPlan.ps1` and `dispatch-guards.ps1` treat `Identity mode: strict` when running on native Copilot (`task`/`runSubagent`) without an external identity broker? | Option A: Fail closed (`blocked` / `deny`) for any unit requiring protected Azure/tracker capabilities unless explicit `hostCapabilities.workerIdentity.supported = true` and matching adapter/tenant attestation are supplied | `confirmed` | `agent-owned` | Native Copilot subagents share the session tool/credential context (`C2`, `C4`, `C7`); failing closed prevents silent fallback to ambient human credentials while allowing external brokers or mock/fixture host attestations in tests. | [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md) (`D2`, `C2`, `C4`, `C7`) | Unblocks `P02`–`P03` |
| `PD-003` | `Squad Deployer` `what-if` vs. `apply` separation | `P01-T01`, `P04-T01`, `P04-T02` | How should the contract model `Squad Deployer` preview (`what-if`/`plan`) vs. live mutation (`create`/`apply`) given ARM `what-if` RBAC requirements? | Option A: Separate capability tokens (`azure-deployment:what-if` vs. `azure-deployment:apply`) enforced by the host/broker + mandatory human Impactful-Action Gate, with honest documentation that ARM `what-if` requires deployment-write RBAC (`W13`) | `confirmed` | `agent-owned` | Azure ARM `what-if` cannot run under `Reader` alone (`W13`); modeling distinct capability tokens lets a broker restrict unapproved calls to `what-if` while `impactful-action-gate.ps1` gates `create`/`apply`. | [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md) (`D3`, `W13`, `C5`) | Unblocks `P01`, `P04` |
| `PD-004` | Post-review remediation & 11-surface hot-file reconciliation | `P05-T01`..`P05-T06` | How should `P05` resolve `RV-001`..`RV-006` while respecting zero-headroom hot-file, prompt-prefill, and cold-core budgets (`NFR-005`) and optional findings `OPT-001`..`OPT-004`? | Remediate `RV-001`..`RV-006` directly in `P05-T01`..`P05-T06`, explicitly reconcile the 11 budget-constrained instruction/reference pointer surfaces in `worker-identity-contract.md` and the change record without breaching `HotFileBudget.Tests.ps1` / `PrefillBaseline.Tests.ps1`, leave `OPT-001`..`OPT-004` unselected unless naturally addressed (`OPT-004` partially covered by `P05-T02`), and bound repeat-review to confirming `RV-001`..`RV-006` are resolved | `confirmed` | `agent-owned` | Directly fixes every required review defect while preserving `baselines/hot-file-v0.18.1.json`, prefill token baselines, and scope discipline. | [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) (`RV-001`..`RV-006`, `OPT-001`..`OPT-004`) | Unblocks `P05` |

## Planning Readiness and Next Step

* Planning execution status: `Completed`
* Planning readiness: `Ready for implementation`
* Readiness rationale: Phases `P01` through `P04` and the Pre-Implementation Council verdict (`Go-With-Conditions` in [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md)) are complete. Remediation phase `P05` (`P05-T01` through `P05-T06`) specifies exact, evidence-backed code, contract, template, and Pester changes for all six required review findings (`RV-001`–`RV-006`) from [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) with zero unresolved dependencies.
* Blockers or required confirmations: `none` (Pre-Implementation Council verdict `Go-With-Conditions` is already recorded in [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md); do not rerun `Research` or `Council`).
* Next eligible step: Dispatch `Squad Implementor` (`developer`) to execute `P05` (`P05-T01` through `P05-T06`), update [`.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md`](../changes/2026-11-29-entra-agent-id-changes.md), and then dispatch `Squad Reviewer` (`tester`) for a bounded repeat-review limited to confirming `RV-001` through `RV-006` are resolved.

## Goals

* Define a deterministic, opt-in declarative worker identity binding schema (`Identity mode: off|advisory|strict` and `## Identity Bindings`) that maps Squad roles, Primary/Alternate agents, and external connectors (`replace`, `add`, `both`) to distinct Microsoft Entra Agent ID metadata (`Tenant ID`, `Agent Object ID`, `Agent Client ID`, `Blueprint ID`, `Cloud`, `Host Adapter`, `Allowed Capabilities`, `Target Scopes`, and `Desired RBAC Roles`).
* Implement side-effect-free validation, secret/token rejection, host/adapter capability verification, retry identity pinning, parallel wave isolation keys, and fail-closed refusal in `Resolve-SquadIdentityBinding.ps1`, `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, and `scripts/plugin-hooks/dispatch-guards.ps1`.
* Update `squad-mcp-capability.instructions.md`, Azure/tracker specialist charters, pack blueprints, `SECURITY.md`, and `docs/security/security-model.md` to forbid shared-principal CLI fallback in `strict` mode and honestly document the boundary between repository declarations, host token brokering, Azure RBAC, and multi-log audit correlation.

## Scope and Non-Goals

### In Scope (Repository-Owned in `microsoft/hve-squad`)

* Opt-in worker identity binding contract (`squad-src/.github/skills/squad/references/worker-identity-contract.md`) and schema updates in [`squad-src/.github/skills/squad/references/entry-schemas.md`](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md).
* Deterministic PowerShell binding resolver and validator (`squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`) integrated with [`squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), [`squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1), and [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1).
* Orthogonal handling of model routing (`Resolve-SquadModelRoute.ps1`), retry identity pinning, parallel wave `isolationKey` generation, and federated member isolation (`SquadPromotion.psm1`).
* Connector `replace`, `add`, and `both` worker identity binding checks and `.squad-connector/<taskId>.state.json` resume identity pinning in [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) and [`squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1).
* PreToolUse `task` hook enforcement for `Identity mode: strict` in [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) and additive history attribution in [`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1).
* Updates to [`squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md), Azure/tracker specialist agent charters, pack blueprints (`ai-infra`, `cloud-native`, `azure-migrate`), [`squad-src/.github/skills/squad/SECURITY.md`](../../../../../squad-src/.github/skills/squad/SECURITY.md), [`docs/security/security-model.md`](../../../../../docs/security/security-model.md), connector example templates, and Tier 0 / Tier 1 Pester tests.

### Out of Scope (External Tenant, Platform, and Live-Resource Dependencies)

* **Live Microsoft Entra tenant provisioning** (out of scope — requires tenant admin approval and live directory access): Creating or modifying Entra Agent Blueprints, Agent Identities, service principals, Federated Identity Credentials (FIC), or Sponsor records in any Microsoft Entra tenant.
* **Live OAuth token acquisition and credential brokering** (out of scope — host/broker runtime responsibility): Performing live MSAL / OBO / client-credentials token exchanges, managing FIC assertions, or injecting live `Authorization: Bearer` headers into model or MCP calls from repository scripts.
* **Native GitHub Copilot / MAF / Foundry host runtime modification** (out of scope — external platform ownership): Modifying the GitHub Copilot CLI/VS Code host (`task` / `runSubagent`), Microsoft Agent Framework (`Microsoft.Agents.AI`), or Microsoft Foundry Agent Service internals.
* **Upstream `@azure/mcp` or Azure DevOps MCP server internals** (out of scope — upstream package ownership): Re-architecting `@azure/mcp` OBO/DefaultAzureCredential internals or external MCP server authentication flows.
* **Live Azure RBAC role assignments and live cloud audit verification** (out of scope — requires live Azure subscription and tenant permissions): Granting `Reader`, `Contributor`, or `Cost Management Reader` on live Azure subscriptions/resource groups, running live `az deployment sub what-if`/`create`, or querying live Entra Sign-In / Azure Activity / Azure Monitor logs.

## Functional Requirements

* `FR-001` (**Opt-In Default & Backward Compatibility**): When `team.md` omits `Identity mode:` or sets `Identity mode: off`, `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, and `dispatch-guards.ps1` must preserve current behavior with zero breaking changes to existing squads, packs, or tests.
* `FR-002` (**Declarative Worker Identity Binding Schema**): `Resolve-SquadIdentityBinding.ps1` must parse and validate `Identity mode: off|advisory|strict` and the `## Identity Bindings` table in `team.md`, recording `Binding ID`, `Role`, `Member Name`, `Endpoint Scope` (`primary`, `alternate:<agent-name>`, `connector:<binding-id>`), `Tenant ID` (`UUID`), `Agent Object ID` (`UUID` for RBAC `principalId`), `Agent Client ID` (`UUID` for OAuth client flows), `Blueprint ID`, `Cloud` (`AzureCloud`, `AzureUSGovernment`, `AzureChinaCloud`), `Host Adapter`, `Allowed Capabilities`, `Target Scopes`, and `Desired RBAC Roles`.
* `FR-003` (**Least-Privilege Role Separation & Governance Exclusion**): In `strict` mode, validation must reject any binding that assigns external resource-mutation capabilities to governance roles (`coordinator`, `federation-coordinator`, `scribe`, `council`) or shares an `Agent Object ID` between `deployer` and any read-only (`azure-architect`, `azure-diagnose`, `asbuilt-author`, `cost-manager`) or non-Azure (`backlog-executor`, `iac-author`, `developer`, `researcher`, `lead`, `tester`) role.
* `FR-004` (**Host Capability Verification & Fail-Closed Refusal**): In `strict` mode, `New-SquadDispatchPlan.ps1` must verify caller-supplied `hostCapabilities.workerIdentity` (`supported`, `adapter`, `verifiedTransports`, `tenantId`, `cloud`) against each unit's resolved binding and `requiredCapabilities` / `targetScope`, failing closed (`admitted: false`, `status: blocked`) with a deterministic `reasonCode` when the host is unsupported, the binding is missing/invalid, or the requested capability/scope exceeds the binding.
* `FR-005` (**No Shared-Principal or Human Fallback in `strict` Mode**): When `Identity mode: strict` is active, neither dispatch planning (`New-SquadDispatchPlan.ps1`), hook enforcement (`dispatch-guards.ps1`), nor specialist capability resolution (`squad-mcp-capability.instructions.md`) may fall back from an unavailable or failed worker-bound surface to ambient user `az login` CLI/REST, user OBO, user PATs, or shared `Squad Researcher` credentials.
* `FR-006` (**Primary/Alternate and Connector `replace`/`add`/`both` Specificity**): Selecting an `Alternate` agent (`selectionCue`) or a connector endpoint (`replace`, `add`, `both`) must resolve an explicit binding for that exact `Endpoint Scope` (`alternate:<agent-name>` or `connector:<binding-id>`) rather than inheriting the `primary` agent's identity; in `both` mode under `strict` policy, internal and external endpoints must resolve to distinct `Agent Object ID` values (`distinct-both-identities-required`), and `.squad-connector/<taskId>.state.json` must pin `identityHash` across `awaiting` -> resume.
* `FR-007` (**Model-Routing and Retry Identity Invariance**): Model routing (`Resolve-SquadModelRoute.ps1`, `Set-SquadModelRouting.ps1`, `manual`/`economy`/`ranked` policies, and `rejectedModels` replanning) must remain orthogonal to worker identity; retrying or rerouting a unit must preserve its resolved `endpoint.identityBinding` and fail closed (`identity-rebind-on-retry-denied`) if a retry attempts to switch the worker's principal or scope.
* `FR-008` (**Parallel Wave Isolation Metadata**): `New-SquadDispatchPlan.ps1` must emit a deterministic `isolationKey` (`<tenantId>:<agentObjectId>:<bindingId>:<unitId>`) on every bound unit's `endpoint.identityBinding` so external hosts/brokers can partition token caches, MCP client sessions, and subprocess environments across parallel waves.
* `FR-009` (**Federation Member Identity Isolation**): Federated member squads under `.copilot-tracking/squad/members/<name>/` must resolve identity bindings strictly from their own member `team.md`, never inherit a parent or sibling member's `Agent Object ID`, treat a parent `requestedIdentityMode: strict` as a non-downgradable floor, and never promote identity bindings across members during `Promote-SquadFederation.ps1`.
* `FR-010` (**Preservation of Human Approval and Impactful-Action Gates**): A valid worker identity binding or `host-attested` `strict` mode dispatch must never bypass, auto-approve, or weaken `scripts/plugin-hooks/impactful-action-gate.ps1`, the Tracker-Write Gate in `scripts/plugin-hooks/dispatch-guards.ps1`, the Intake Gate, `confirm`-tier autonomy checks, or final human validation.
* `FR-011` (**Secret-Free Handoff Provenance & Closed State Schema**): `Write-SquadHandoff.ps1` must support optional validated `identityAttribution` metadata (`bindingId`, `tenantId`, `agentObjectId`, `endpointScope`, `hostAdapter`, `enforcementStatus`: `declared-only|host-attested`) rendered as a bullet in `history/<agent>.md` while keeping `state.json` schema `1.4` and the ten-field `#### Consumption` block unchanged and rejecting any secret/token/JWT material.
* `FR-012` (**Honest Capability, RBAC `what-if`, and Audit Documentation**): Repository documentation (`worker-identity-contract.md`, `SECURITY.md`, `docs/security/security-model.md`, specialist charters, blueprints, and connector examples) must explicitly state that repository files are not security principals, document that ARM `what-if` requires deployment-write RBAC (`Microsoft.Resources/deployments/whatIf/action` and `Microsoft.Resources/deployments/write`), and document the four-surface audit matrix (Entra sign-in logs, Azure Activity Log write-only/post-auth limits, Azure Monitor resource logs, and local `history/<agent>.md`).

## Non-Functional Requirements

* `NFR-001` (**Deterministic Offline Execution**): All new and updated PowerShell logic (`Resolve-SquadIdentityBinding.ps1`, `Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`, `Resolve-SquadConnectorDispatch.ps1`, `Write-SquadHandoff.ps1`, `dispatch-guards.ps1`) must execute deterministically offline with zero live network, Entra, or Azure calls.
* `NFR-002` (**Zero Secret / Token Persistence**): No secret, client secret, certificate private key, bearer token, JWT (`eyJ...`), SAS token, or credential URL may appear in any repository schema, state file, connector envelope, history entry, test fixture, or documentation example.
* `NFR-003` (**Closed Schema Integrity**): `state.json` schema `1.4` (`Test-SquadStateJson`) and the ten-field `#### Consumption` JSON schema in `history/<agent>.md` must remain strictly closed with no unapproved keys added.
* `NFR-004` (**Prompt-Injection & Self-Attestation Resistance**): Worker outputs and connector result envelopes (`<taskId>.result.json`) must be treated as untrusted data; a worker or connector cannot self-attest `host-attested` status or override the coordinator-resolved `bindingId` / `agentObjectId`.
* `NFR-005` (**Single-Pass Performance & Hot-File Budget**): `Get-SquadDispatchBrief.ps1` and `New-SquadDispatchPlan.ps1` must remain within existing latency budgets and `squad-src/.github/skills/squad/SKILL.md` must pass `tests/tier0/HotFileBudget.Tests.ps1`.
* `NFR-006` (**Tier 0 and Tier 1 Pester Coverage**): Every acceptance criterion (`FR-001`–`FR-012`) must be covered by automated offline Pester tests in `tests/tier0/` and `tests/tier1/` with zero regressions.
* `NFR-007` (**Documentation & Bilingual Site Parity**): All documentation and template updates must pass `npm run docs:check`, `npm run docs:test`, and `scripts/Test-SourceHeaders.ps1`.
* `NFR-008` (**Safe Rollback & Compatibility**): Setting `Identity mode: off` (or omitting `Identity mode:` and `## Identity Bindings` from `team.md`) must immediately restore legacy pre-#290 dispatch behavior without requiring state migration.

## Risks and Open Questions

### Risks

| Risk ID | Affected Tasks | Description | Impact | Mitigation |
| :--- | :--- | :--- | :--- | :--- |
| `RISK-001` | `P01-T01`, `P04-T01`, `P04-T02` | Operators may mistake a `## Identity Bindings` table in `team.md` for live Azure RBAC enforcement on native Copilot | High | Require `enforcementStatus: declared-only` in `advisory` mode, fail closed (`blocked` / `deny`) in `strict` mode when `hostCapabilities.workerIdentity.supported` is not `$true`, and state non-claims prominently in `worker-identity-contract.md`, `SECURITY.md`, and `docs/security/security-model.md`. |
| `RISK-002` | `P01-T01`, `P04-T01` | Assigning only Azure `Reader` to `Squad Deployer` breaks ARM `what-if` (`POST .../deployments/{name}/whatIf` requires `Microsoft.Resources/deployments/write`) | Medium | Separate `azure-deployment:what-if` and `azure-deployment:apply` in `Allowed Capabilities` so the host/broker restricts unapproved operations while documenting the exact ARM `what-if` permission requirement and keeping `impactful-action-gate.ps1` mandatory before `apply`. |
| `RISK-003` | `P02-T02`, `P03-T01` | Parallel waves or `both`-mode connector runs could bleed credentials across concurrent workers if the host shares a single token cache or stdio `@azure/mcp` process | High | Emit deterministic per-unit `isolationKey` (`<tenantId>:<agentObjectId>:<bindingId>:<unitId>`) in `New-SquadDispatchPlan.ps1` and require distinct `Agent Object ID` bindings for `both` mode in `Resolve-SquadConnectorDispatch.ps1`. |
| `RISK-004` | `P01-T01`, `P04-T02` | Adding reference entries to `squad-src/.github/skills/squad/SKILL.md` could exceed the hot-file line/byte budget enforced by `tests/tier0/HotFileBudget.Tests.ps1` | Medium | Keep `SKILL.md` index additions concise (at most 1–2 lines) and place detailed contract specifications in `squad-src/.github/skills/squad/references/worker-identity-contract.md`. |

### Open Questions

| Question ID | Affected Tasks | Question | Owner | Status | Impact or Safe Default |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `OQ-001` | `P01-T01`..`P05-T06` | Pre-implementation Council resolution of `CQ-SEC-01`..`CQ-SEC-04` (`security`) and `CQ-RAI-01`..`CQ-RAI-03` (`rai`) | Squad Coordinator (`security` + `rai` Council) | `resolved` (`Go-With-Conditions` recorded in [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md) with conditions `CC-01`..`CC-09`) | Conditions `CC-01`..`CC-09` are enforced across `P01`–`P04` and preserved in `P05` (`P05-T01`..`P05-T06`). |

## Rollback, Backward-Compatibility, and Stopping Gates

### Backward-Compatibility & Rollout Notes

* **Zero-Config Default (`Identity mode: off`)**: Existing repositories, `.copilot-tracking/squad/team.md` files, federation members, and Contract `1.0`/`1.1` connectors that omit `Identity mode:` and `## Identity Bindings` operate identically to current `main`.
* **Graduated Rollout Path**:
  1. `off` (default): Instruction- and hook-enforced read-only and impactful-action boundaries (`#290` baseline).
  2. `advisory`: Teams declare `## Identity Bindings` in `team.md` and validate UUIDs, role separation, and capability scopes via `Get-SquadDispatchBrief.ps1` and `New-SquadDispatchPlan.ps1` (`enforcementStatus: declared-only`) before connecting an external broker.
  3. `strict`: Teams running behind a worker-identity-capable host/broker (`maf-broker`, `foundry-agent-id`, or custom adapter passing `hostCapabilities.workerIdentity`) enable fail-closed enforcement and `dispatch-guards.ps1` protection.
* **Rollback Procedure**: Any consumer squad can roll back from `strict` or `advisory` to legacy behavior by setting `Identity mode: off` in `team.md` (no `state.json` or `consumption.md` schema migration required). In this repository, reverting the `P01`–`P04` commits cleanly restores prior script and hook behavior because `state.json` schema `1.4` is unchanged.

### Stopping Gates

1. **Gate 1 — Pre-Implementation Council Gate (Mandatory before `P01`)**: `security` (`Security Planner`) and `rai` (`RAI Planner`) must evaluate `CQ-SEC-01`..`CQ-SEC-04` and `CQ-RAI-01`..`CQ-RAI-03` and `Squad Scribe` must record a `Go` or `Go-With-Conditions` verdict in [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md) before `developer` (`Squad Implementor`) starts `P01`.
2. **Gate 2 — Secret & Closed-Schema Gate (Mandatory during `P01`–`P03`)**: Any test or implementation change that introduces a secret/token pattern or alters closed `state.json` (`1.4`) / `#### Consumption` keys stops implementation immediately until corrected.
3. **Gate 3 — Hot-File & Full Validation Gate (Mandatory in `P04` before `Review`)**: `tests/tier0`, `tests/tier1`, `scripts/Test-SourceHeaders.ps1`, `npm run docs:check`, and `npm run docs:test` must pass with zero failures before handing off to `tester` (`Squad Reviewer`).
4. **Gate 4 — Out-of-Scope Live Tenant / Cloud Boundary Gate (Permanent for this run)**: Any step that would require live Microsoft Entra tenant access, live OAuth token acquisition, live Azure RBAC role assignment, or live Azure deployment execution must stop and remain out of scope for this automated repository run.

## Dependencies

* PowerShell (`pwsh` 7+) and Pester 5+ (already used by `tests/tier0` and `tests/tier1`).
* Node.js 22+ and npm scripts (`npm run docs:check`, `npm run docs:test`) for documentation verification.
* Completed research artifact at [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md).

## Sources

### Research and Internal Sources

* [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md) — Canonical issue #290 research artifact (`C1`–`C11`, `W1`–`W14`, `Q1`–`Q4`, `D1`–`D3`)
* [`.copilot-tracking/squad/members/issue-290/team.md`](../team.md) — Dispatching sub-squad roster and deliverable roots
* [`.copilot-tracking/squad/members/issue-290/routing.md`](../routing.md) — Ranked model routing table for `issue-290`
* [`.copilot-tracking/squad/members/issue-290/decisions.md`](../decisions.md) — Sub-squad decision log (`#290`)
* [`squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1`](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) — Coordinator runtime module
* [`squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1) — Combined pre-dispatch brief script
* [`squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1`](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) — Single-call dispatch planner
* [`squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) — Connector dispatch validator and mode resolver
* [`squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1) — Connector dispatch lifecycle and resume hash verifier
* [`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1) — Scribe handoff persistence script
* [`scripts/plugin-hooks/dispatch-guards.ps1`](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) — PreToolUse `task` dispatch guard hook
* [`scripts/plugin-hooks/impactful-action-gate.ps1`](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1) — PreToolUse shell impactful-action gate hook
* [`squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md) — MCP capability and fallback rules
* [`squad-src/.github/skills/squad/references/entry-schemas.md`](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md) — Closed schemas for `team.md`, `state.json`, and `history/<agent>.md`
* [`squad-src/.github/skills/squad/references/connector-contract.md`](../../../../../squad-src/.github/skills/squad/references/connector-contract.md) — Connector contract (`1.0` and `1.1`)
* [`squad-src/.github/skills/squad/references/connector-role-modes.md`](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md) — Connector role modes (`replace`, `add`, `both`)
* [`squad-src/.github/skills/squad/SECURITY.md`](../../../../../squad-src/.github/skills/squad/SECURITY.md) — Skill security model
* [`docs/security/security-model.md`](../../../../../docs/security/security-model.md) — Repository security model

### Business Source Search

* Quick search executed (`**/.adr-config.yml` and `^(brd_id|prd_id):` across repository): `no relevant business sources found`.

## Critique Disposition

* Critique setting: `skip`
* Provenance: `parent session direction` (caller prompt instructed: `Stage: Plan only. Research is complete and mechanically verified; do not implement or invoke downstream workers.` and `Draft an implementation-ready plan for issue #290 at: .copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md. Do not modify any other workspace file.`, and routed pre-implementation review to the Squad Council roles `security` and `rai`).
* Critique execution status: `skipped`
* Critique verdict: `N/A (skipped by parent direction; pre-implementation Council gate required before Implement)`
* Critique artifact: `none`

| Finding ID | Severity | Lens | Summary | Action Owner | Disposition | Plan Section Updated | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `none` | `N/A` | `N/A` | Independent `rpi-plan-critique` skipped per parent session single-file write boundary and no-downstream-worker constraint; pre-implementation Council questions `CQ-SEC-01`..`CQ-SEC-04` and `CQ-RAI-01`..`CQ-RAI-03` are queued for `security` and `rai`. | `N/A` | `skipped` | `Critique Disposition` | — |

## Artifact Self-Check

* [x] Every goal, functional requirement (`FR-001`–`FR-012`), and non-functional requirement (`NFR-001`–`NFR-008`) maps to one or more `Pxx-Txx` tasks.
* [x] Every `Pxx` phase includes `Goals:`, `Dependencies:`, and `Changes in the map:`, and every `Pxx-Txx` task includes `Goals:`, `Requirements:`, `Details:`, `References:`, and `Dependencies:` in exact order with no prohibited per-task blocks.
* [x] The `### After` change map diagram obeys box, tag, border, arrow, and caption conventions without internal label backticks.
* [x] Every link to an existing repository file uses its workspace-relative path as link text and a valid relative target from `.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md`; planned non-existent files remain in backticks.
* [x] No `#file:` directives, line-number references, `applyTo` frontmatter, or secret/token values appear in the plan.

## Follow-Up Items

* **Optional Post-Implementation Review Observations (`OPT-001`..`OPT-004` — Unselected for `P05`)**: Per caller scope rules for `P05`, optional review findings from [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md) remain unselected unless naturally addressed by a required `RV-001`..`RV-006` fix:
  * `OPT-001` (`$SquadRoot` parameter binding unused inside `Get-SquadIdentityBriefProjection` in `SquadCoordinator.psm1`),
  * `OPT-002` (`$IdentityMode` parameter in `Resolve-SquadConnectorDispatch.ps1` validated by manual array check rather than `[ValidateSet()]` to preserve custom `invalid-identity-mode` reason code),
  * `OPT-003` (unused `$hasProtectedCap` boolean in `Resolve-SquadIdentityBinding.ps1`), and
  * `OPT-004` (`sharedPrincipalViolation` on all-zero placeholder UUIDs in `off` mode — naturally addressed in `P05-T02` alongside distinct synthetic UUIDs in `consumer-team.1.1.md` and `worker-identity-contract.md`).
* **External Host / Broker Reference Adapter (Future / Out of Scope for #290 Repository Checkout)**: Once Microsoft Agent Framework (`Microsoft.Agents.AI`) and Microsoft Foundry Agent Service Entra Agent ID APIs exit preview, evaluate authoring an optional external host-adapter sample outside the core zero-dependency PowerShell coordinator that populates `hostCapabilities.workerIdentity` from live Entra Agent Blueprint FIC exchanges.
* **Live Tenant Conformance Harness (Future / Out of Scope for #290 Repository Checkout)**: Provide an opt-in Tier 2 live-tenant conformance test script for operators with dedicated non-production Entra tenants to verify `AgentSignIn` log correlation and Azure RBAC `403` enforcement against live subscriptions.

## Handoff

* Implementation plan path: [`.copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md`](2026-11-29-entra-agent-id-plan.md)
* Canonical research path: [`.copilot-tracking/squad/members/issue-290/research/2026-11-29/entra-agent-id-research.md`](../research/2026-11-29/entra-agent-id-research.md)
* Post-implementation review path: [`.copilot-tracking/squad/members/issue-290/reviews/2026-11-29-entra-agent-id-review.md`](../reviews/2026-11-29-entra-agent-id-review.md)
* Downstream changes-record path (owned by `Squad Implementor` during the `Implement` stage): [`.copilot-tracking/squad/members/issue-290/changes/2026-11-29-entra-agent-id-changes.md`](../changes/2026-11-29-entra-agent-id-changes.md) (and [`.copilot-tracking/changes/2026-11-29/entra-agent-id-changes.md`](../../../../changes/2026-11-29/entra-agent-id-changes.md) when dual-recorded)
* Continuation: Return to the parent Squad Coordinator in `autopilot` mode; the coordinator dispatches `Squad Implementor` (`developer`) to execute `P05` (`P05-T01`–`P05-T06`) and then dispatches `Squad Reviewer` (`tester`) for a bounded repeat-review limited to confirming `RV-001` through `RV-006` are resolved.
