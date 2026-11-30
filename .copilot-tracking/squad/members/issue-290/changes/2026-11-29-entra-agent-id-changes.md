<!-- markdownlint-disable-file -->
# Changes Log: Worker-Level Microsoft Entra Agent ID Contract and Capability Boundary

**Plan**: [2026-11-29-entra-agent-id-plan.md](../plans/2026-11-29-entra-agent-id-plan.md)
**Research**: [entra-agent-id-research.md](../research/2026-11-29/entra-agent-id-research.md)
**Security Council**: [2026-11-29-entra-agent-id-council.md](../security-plans/2026-11-29-entra-agent-id-council.md)
**RAI Council**: [2026-11-29-entra-agent-id-council.md](../rai-plans/2026-11-29-entra-agent-id-council.md)
**Council Verdict**: [decisions.md#council-verdict-2026-11-29t12061637350870000-issue-290-entra-agent-id](../decisions.md#council-verdict-2026-11-29t12061637350870000-issue-290-entra-agent-id) (`Go-With-Conditions`)
**Execution Mode**: `autopilot` (`ranked` routing)
**Declared Scope**: Full plan (`P01` through `P05`, tasks `P01-T01` through `P05-T06`)

## Summary

Implementing the opt-in worker-level Microsoft Entra Agent ID contract (`Identity mode: off | advisory | strict` and `## Identity Bindings` in `team.md`), deterministic offline resolver (`Resolve-SquadIdentityBinding.ps1` and `SquadCoordinator.psm1` helpers), coordinator dispatch brief and plan enforcement (`Get-SquadDispatchBrief.ps1`, `New-SquadDispatchPlan.ps1`), federation member-local isolation (`SquadPromotion.psm1`, `Promote-SquadFederation.ps1`, `Get-SquadFederationInitPlan.ps1`, `federation-runtime.md`), connector identity binding and resume hash pinning (`Resolve-SquadConnectorDispatch.ps1`, `Invoke-SquadConnectorDispatch.ps1`), plugin hook enforcement (`dispatch-guards.ps1`, `Build-SquadPlugin.ps1`, `impactful-action-gate.ps1`, `impactful-action-gate.sh`), post-Consumption history provenance (`Write-SquadHandoff.ps1`), role charter and pack capability boundaries, and bilingual documentation parity.

## Completed Work

### P01-T01: Worker Identity Contract Reference and Schema Index

Authored the canonical worker-level Microsoft Entra Agent ID contract (`worker-identity-contract.md`) defining `Identity mode: off | advisory | strict`, the closed 13-column `## Identity Bindings` table in `team.md`, the capability taxonomy (`none`, `local-only`, `azure-resource:read`, `azure-deployment:what-if`, `azure-deployment:apply`, `tracker-write:ado`, `tracker-write:github`, `tracker-write:jira`, `ado-query:read`, `cost-management:read`), `strict` fail-closed semantics, prohibition of indirect Researcher/CLI/SDK/Alternate fallbacks (`COND-SEC-04`), orthogonality to `Model routing:` and human gates (`COND-RAI-02`, `COND-RAI-03`), the ARM `what-if` control-plane RBAC requirement, synthetic placeholder UUID rules (`COND-RAI-04`, `COND-RAI-05`), and the four-surface audit attribution matrix. Updated `entry-schemas.md` and `SKILL.md` to reference `worker-identity-contract.md` and document `* **Worker Identity Binding**:` provenance placement after `#### Consumption` while keeping hot-file byte counts within `HotFileBudget.Tests.ps1` and `Packaging.Tests.ps1` ceilings.

* **Files**:
  * [squad-src/.github/skills/squad/references/worker-identity-contract.md](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md)
  * [squad-src/.github/skills/squad/references/entry-schemas.md](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md)
  * [squad-src/.github/skills/squad/SKILL.md](../../../../../squad-src/.github/skills/squad/SKILL.md)
* **Validation**: `tests/tier0/HotFileBudget.Tests.ps1` (`38/38` passed).

### P01-T02: Deterministic Offline Identity Resolver and Validator

Implemented `Resolve-SquadIdentityBinding.ps1` and exported `Get-SquadIdentityMode`, `Read-SquadIdentityBindings`, `Test-WorkerIdentitySecretLocal`, `Resolve-SquadIdentityBinding`, and `Get-SquadRoleDefaultRequiredCapabilities` from `SquadCoordinator.psm1`. Enforced the closed 13-column `## Identity Bindings` schema, UUID format checks, strict placeholder UUID rejection (`placeholder-uuid-forbidden-in-strict-mode`), secret/token/JWT/key-material scanning (`secret-material-rejected`), distinct principal enforcement across roles (`shared-principal-violation`), capability and hierarchical target-scope validation (`capability-not-allowed-for-worker`, `scope-not-allowed-for-worker`), host capability attestation (`unsupported-host-worker-identity`, `tenant-or-cloud-mismatch`), explicit `alternate:<agent-name>` and `connector:<binding-id>` bindings without fallback, and retry/replan identity pinning (`identity-rebind-on-retry-denied`).

* **Files**:
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1)
  * [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
* **Validation**: `tests/tier0/CoordinatorRuntime.Tests.ps1` (`resolves worker identity bindings offline across off, advisory, and strict modes...` passed).

### P02-T01: Dispatch Brief Identity Mode and Roster Binding Projection

Updated `Get-SquadDispatchBrief.ps1` to project `identityMode`, `declaredIdentityMode`, `identityValid`, `identityErrors`, `identityBindings`, and per-member `identityBinding` summary objects (`bindingId`, `endpointScope`, `tenantId`, `agentObjectId`, `cloud`, `hostAdapter`, `allowedCapabilities`, `targetScopes`, `desiredRbacRoles`, `identityHash`, `status`) in both human-readable and `-AsJson` brief output while keeping default `off` output concise within inline budget ceilings.

* **Files**:
  * [squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1)
  * [tests/tier0/GetSquadDispatchBrief.Tests.ps1](../../../../../tests/tier0/GetSquadDispatchBrief.Tests.ps1)
* **Validation**: `tests/tier0/GetSquadDispatchBrief.Tests.ps1` (`33/33` passed).

### P02-T02: Dispatch Plan Worker Identity Enforcement, Wave Exclusion, and Autopilot Halt

Updated `New-SquadDispatchPlan.ps1` to resolve worker identity bindings per dispatch unit across `primary`, `alternate:<agent-name>`, `connector:<binding-id>`, and `both` modes (requiring distinct principals for internal and external legs in `both` mode), exclude identity-blocked units from execution waves and Cost Preflight token totals, tag admitted endpoints with `isolationKey = '<tenantId>:<agentObjectId>:<bindingId>:<unitId>'` (`FR-008`), and emit `status = 'blocked'`, `fallbackAllowed = $false`, and `autopilotAction = 'halt-and-escalate'` when `strict` mode blocks any unit (`COND-RAI-01`).

* **Files**:
  * [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1)
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
* **Validation**: `tests/tier0/CoordinatorRuntime.Tests.ps1` (`enforces strict worker identity bindings in New-SquadDispatchPlan.ps1...` passed).

### P02-T03: Federation Member-Local Identity Isolation and Promotion Preservation

Updated `SquadPromotion.psm1`, `Get-SquadPromotionPlan.ps1`, `Get-SquadFederationInitPlan.ps1`, `Initialize-Squad.ps1`, `SquadCoordinator.psm1`, `New-SquadDispatchPlan.ps1`, and `federation-runtime.md` so `Identity mode:` and `## Identity Bindings` remain strictly member-local inside `members/<name>/team.md` on promotion, initialization, and expansion, never copy into root federation files (`federation.md`, `meta-routing.md`, `state.json`), enforce `requestedIdentityMode` as a floor (`strict` cannot be downgraded by a member's `off` or `advisory` declaration), and fail closed with `federation-identity-mode-downgrade-denied` when expanding an existing federation that contains a `strict` member with a weaker `identityMode`.

* **Files**:
  * [squad-src/.github/skills/squad/scripts/SquadPromotion.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1)
  * [squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1)
  * [squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1)
  * [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1)
  * [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
  * [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
  * [squad-src/.github/skills/squad/references/federation-runtime.md](../../../../../squad-src/.github/skills/squad/references/federation-runtime.md)
  * [tests/tier0/PromoteSquadFederation.Tests.ps1](../../../../../tests/tier0/PromoteSquadFederation.Tests.ps1)
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
* **Validation**: `tests/tier0/PromoteSquadFederation.Tests.ps1` (`13/13` passed), `tests/tier0/HotFileBudget.Tests.ps1` (`38/38` passed), and `tests/tier0/CoordinatorRuntime.Tests.ps1` (`propagates federation requestedIdentityMode floor...` passed).

### Connector Identity Enforcement, Resume Pinning, and Result Self-Attestation Refusal (`P03-T01`)

* **Plan item**: `P03-T01` (`COND-SEC-05`)
* **Summary**: Extended `Resolve-SquadConnectorDispatch.ps1` and `Invoke-SquadConnectorDispatch.ps1` to enforce worker identity bindings across `replace`, `add`, and `both` modes without inheritance (`missing-connector-identity-binding`), require distinct `Agent Object ID`s in `strict` `both` mode (`distinct-both-identities-required`), reject legacy schema `1.0` under `Identity mode: strict` (`v10-unsupported-in-strict-identity-mode`), validate worker identity on both initial publish and `awaiting` resume, fold the canonical worker identity tuple into `.squad-connector/<taskId>.state.json` `identityHash` without altering its closed key set (`changed-dispatch-identity`), refuse self-asserted identity fields in result envelopes (`self-asserted-identity-field-refused`), keep completed connector results marked `external, unverified`, and updated `connector-contract.md`, `connector-role-modes.md`, and the connector Tier 0 suites.
* **Affected files**:
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1)
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)
  * [squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1)
  * [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
  * [squad-src/.github/skills/squad/references/connector-contract.md](../../../../../squad-src/.github/skills/squad/references/connector-contract.md)
  * [squad-src/.github/skills/squad/references/connector-role-modes.md](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md)
  * [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1)
  * [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1)
  * [tests/tier0/ConnectorRoleModes.Tests.ps1](../../../../../tests/tier0/ConnectorRoleModes.Tests.ps1)
* **Validation**: `tests/tier0/ConnectorContract.Tests.ps1`, `tests/tier0/ConnectorDispatch.Tests.ps1`, `tests/tier0/ConnectorRoleModes.Tests.ps1` (`18/18` passed), and `tests/tier0/HotFileBudget.Tests.ps1` (`38/38` passed).

### Plugin Hook Hardening and Handoff Identity Provenance (`P03-T02`)

* **Plan item**: `P03-T02` (`COND-SEC-01`, `COND-SEC-02`, `COND-SEC-03`, `COND-SEC-04`, `COND-SEC-06`)
* **Summary**: Packaged `Resolve-SquadIdentityBinding.ps1` in `Build-SquadPlugin.ps1` runtime scripts and verified fail-closed behavior in `dispatch-guards.ps1` when missing; updated `dispatch-guards.ps1` to enforce `Identity mode: strict` even when `Model routing:` is `off` or omitted, reject forged prompt/toolArgs identity markers (`forged-or-unverified-prompt-identity-marker`), block indirect `Squad Researcher` cloud/Azure/ADO/SQL fallbacks (`COND-SEC-04`), and enforce federation parent `strict` floor; hardened `impactful-action-gate.ps1` and `impactful-action-gate.sh` for multi-token Azure (`az ad`, `az sql`, `az aks`), Terraform (`terraform destroy`), and GitHub CLI (`gh api -X POST|PUT|PATCH|DELETE`) mutations while preserving `what-if` and `plan`; and extended `Write-SquadHandoff.ps1` with optional `identityAttribution` validated against `team.md` `## Identity Bindings` and rendered after the `**Consumption**:` JSON line (`* **Worker Identity Binding**: ...`).
* **Affected files**:
  * [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1)
  * [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1)
  * [scripts/plugin-hooks/impactful-action-gate.ps1](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1)
  * [scripts/plugin-hooks/impactful-action-gate.sh](../../../../../scripts/plugin-hooks/impactful-action-gate.sh)
  * [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1)
  * [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1)
  * [tests/tier0/WriteSquadHandoff.Tests.ps1](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1)
* **Validation**: `tests/tier0/WriteSquadHandoff.Tests.ps1` (`139/139` passed) and `tests/tier0/Build-SquadPlugin.Tests.ps1` (`#290` tests passed).

### MCP Capability Fallback Rules, Specialist Charters, and Pack Blueprints (`P04-T01`)

* **Plan item**: `P04-T01` (`COND-SEC-04`, `COND-RAI-01`, `COND-RAI-04`, `COND-RAI-05`)
* **Summary**: Updated `squad-mcp-capability.instructions.md` (within its `8859`-byte hot-file ceiling) to enforce `Identity mode: strict` on `azure-resource`, `tracker-write`, and `Squad Researcher` fallbacks without substituting ambient user `az login` / `gh` / `glab` / `sqlcmd` credentials; documented workspace-global stdio `@azure/mcp` shared credential posture in `roster-catalog.md`; added `#290` worker identity isolation rules across 8 Azure/tracker specialist charters (`squad-azure-architect.agent.md`, `squad-azure-diagnose.agent.md`, `squad-asbuilt-author.agent.md`, `squad-deployer.agent.md`, `squad-iac-author.agent.md`, `squad-cost-manager.agent.md`, `squad-backlog-executor.agent.md`, `squad-sql-migration-advisor.agent.md`) while preserving all human gates and `prefill-baseline.json` invariants; and updated the `#290` disclosures in `ai-infra-blueprint.md`, `ai-infra-platform-options.md`, `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, `azure-migrate-blueprint.md`, and `azure-migrate-platform-options.md` (`COND-RAI-01`).
* **Affected files**:
  * [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md)
  * [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md)
  * [squad-src/.github/agents/squad/squad-azure-architect.agent.md](../../../../../squad-src/.github/agents/squad/squad-azure-architect.agent.md)
  * [squad-src/.github/agents/squad/squad-azure-diagnose.agent.md](../../../../../squad-src/.github/agents/squad/squad-azure-diagnose.agent.md)
  * [squad-src/.github/agents/squad/squad-asbuilt-author.agent.md](../../../../../squad-src/.github/agents/squad/squad-asbuilt-author.agent.md)
  * [squad-src/.github/agents/squad/squad-deployer.agent.md](../../../../../squad-src/.github/agents/squad/squad-deployer.agent.md)
  * [squad-src/.github/agents/squad/squad-iac-author.agent.md](../../../../../squad-src/.github/agents/squad/squad-iac-author.agent.md)
  * [squad-src/.github/agents/squad/squad-cost-manager.agent.md](../../../../../squad-src/.github/agents/squad/squad-cost-manager.agent.md)
  * [squad-src/.github/agents/squad/squad-backlog-executor.agent.md](../../../../../squad-src/.github/agents/squad/squad-backlog-executor.agent.md)
  * [squad-src/.github/agents/squad/squad-sql-migration-advisor.agent.md](../../../../../squad-src/.github/agents/squad/squad-sql-migration-advisor.agent.md)
  * [squad-src/.github/skills/squad/references/ai-infra-blueprint.md](../../../../../squad-src/.github/skills/squad/references/ai-infra-blueprint.md)
  * [squad-src/.github/skills/squad/references/ai-infra-platform-options.md](../../../../../squad-src/.github/skills/squad/references/ai-infra-platform-options.md)
  * [squad-src/.github/skills/squad/references/cloud-native-blueprint.md](../../../../../squad-src/.github/skills/squad/references/cloud-native-blueprint.md)
  * [squad-src/.github/skills/squad/references/cloud-native-platform-options.md](../../../../../squad-src/.github/skills/squad/references/cloud-native-platform-options.md)
  * [squad-src/.github/skills/squad/references/azure-migrate-blueprint.md](../../../../../squad-src/.github/skills/squad/references/azure-migrate-blueprint.md)
  * [squad-src/.github/skills/squad/references/azure-migrate-platform-options.md](../../../../../squad-src/.github/skills/squad/references/azure-migrate-platform-options.md)
* **Validation**: `tests/tier0/HotFileBudget.Tests.ps1` (`38/38` passed), `tests/tier0/PackRegistry.Tests.ps1` (`31/31` passed), and `tests/tier0/Performance.Tests.ps1` (`47/47` passed).

### Security Model, Connector Example Template, and Bilingual Usage Docs (`P04-T02`)

* **Plan item**: `P04-T02` (`COND-RAI-01` through `COND-RAI-05`)
* **Summary**: Updated `squad-src/.github/skills/squad/SECURITY.md` (`## Scope`, `## Trust Boundaries`, `## STRIDE per Element`, `## Mitigations Implemented`, `## Residual Risks and Gaps`, `## Verdict`, and `## Related References`) and `docs/security/security-model.md` (`## Skill Security Models` and `## Worker-Level Identity & Capability Boundary (#290)`) with the repository-owned vs. host/tenant-owned enforcement matrix, Entra Agent ID Blueprint vs. Agent Identity (`fic-workload-identity` / `managed-identity`) vs. Agent User (`user-obo`) separation, ARM `what-if` control-plane limitation, 4-surface Audit Attribution Matrix, and preserved human gates. Added a synthetic `00000000-...` `Identity mode: advisory` + `## Identity Bindings` example to `docs/templates/connector-example/consumer-team.1.1.md` and `docs/templates/connector-example/CONSUMER-GUIDE.md` (`COND-RAI-04`). Updated `docs/usage.html` and `docs/fr/usage.html` in English/French parity to replace the pre-`#290` caveat and accurately disclose `Identity mode: off|advisory|strict` and `## Identity Bindings`.
* **Affected files**:
  * [squad-src/.github/skills/squad/SECURITY.md](../../../../../squad-src/.github/skills/squad/SECURITY.md)
  * [docs/security/security-model.md](../../../../../docs/security/security-model.md)
  * [docs/templates/connector-example/consumer-team.1.1.md](../../../../../docs/templates/connector-example/consumer-team.1.1.md)
  * [docs/templates/connector-example/CONSUMER-GUIDE.md](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md)
  * [docs/usage.html](../../../../../docs/usage.html)
  * [docs/fr/usage.html](../../../../../docs/fr/usage.html)
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
* **Validation**: `scripts/Test-SourceHeaders.ps1` (`435/435` passed), `npm run docs:check` (passed), `npm run docs:test` (`195/195` passed), `tests/tier0/ConnectorContract.Tests.ps1` (`100/100` passed), and `tests/tier0/CoordinatorRuntime.Tests.ps1` (`93/93` passed).

### P05 Follow-Up Implementation: Review Finding Remediation (`P05-T01` through `P05-T06`)

* **Plan items**: `P05-T01` (`RV-001`), `P05-T02` (`RV-002`, `OPT-004`), `P05-T03` (`RV-003`), `P05-T04` (`RV-004`), `P05-T05` (`RV-005`), `P05-T06` (`RV-006`, `OPT-002`)
* **Summary**:
  * **`P05-T01` (`RV-001`) — Connector History Table Disambiguation**: Updated `Get-SquadConnectorBindingIdentityModel` in `Resolve-SquadConnectorHistory.ps1` so worker-level `## Identity Bindings` tables (identified by worker-identity columns such as `Agent Object ID`, `Agent Client ID`, `Blueprint ID`, or `Credential Flow` without connector-specific columns) are excluded from connector `$candidates` instead of being misclassified as `incomplete-binding-columns`, while preserving `incomplete-binding-columns` rejection for truncated `## Connector Bindings` tables. Restored the federation `consumer-team.1.1.md` test in `tests/tier0/WriteSquadHandoff.Tests.ps1` and added a dedicated regression test (`allows connector provenance alongside a canonical Identity Bindings table and still rejects truncated Connector Bindings tables (#290 RV-001)`).
  * **`P05-T02` (`RV-002`, `OPT-004`) — Canonical 13-Column Connector Example and Synthetic Placeholder Rules**: Updated `docs/templates/connector-example/consumer-team.1.1.md` and `docs/templates/connector-example/CONSUMER-GUIDE.md` so `Identity mode: off` appears in the top-level `team.md` header above `## Members`, the `## Identity Bindings` table uses the closed 13-column schema (`Host Adapter = custom-adapter`, `Allowed Capabilities = connector:example-org-research` / `connector:example-platform-dev`), and multi-row synthetic examples use distinct non-zero RFC 9562 v4 placeholder `Agent Object ID` (`00000000-0000-4000-8000-000000000001`, `00000000-0000-4000-8000-000000000002`) and `Agent Client ID` values while retaining `00000000-0000-0000-0000-000000000000` for `Tenant ID` and `Blueprint ID`. Updated `Resolve-SquadIdentityBinding.ps1` so `sharedPrincipalViolation` row flagging matches the `strict -or $oidKey -ne $zeroUuid` gate, `placeholder-uuid-forbidden-in-strict-mode` runs ahead of `sharedPrincipalViolation`, and `connector:invoke` and matching `connector:<binding-id>` capability tokens are accepted interchangeably on `connector:<binding-id>` endpoints. Added `validates consumer-team.1.1.md through Read-SquadIdentityBindings and Resolve-SquadIdentityBinding (#290 RV-002)` in `tests/tier0/CoordinatorRuntime.Tests.ps1`.
  * **`P05-T03` (`RV-003`) — `New-SquadDispatchPlan.ps1` `PSCustomObject` Indexing and `both`-Mode Serialization Fix**: Replaced dictionary-style indexing (`$idRes['...']`, `$depIdRes['...']`) on `[pscustomobject]` return values in `New-SquadDispatchPlan.ps1` with a clean `[pscustomobject][ordered]@{ ... }` wrapper for `both` mode (eliminating the self-referencing `$idRes.primaryBinding = $primaryId` cycle) and safe `IDictionary` vs. `PSObject.Properties` handling when propagating `dependency-identity-blocked`. Added `handles both-mode advisory/off identity bindings and downstream dependency-identity-blocked propagation without PSCustomObject indexing errors (#290 RV-003)` in `tests/tier0/CoordinatorRuntime.Tests.ps1`.
  * **`P05-T04` (`RV-004`) — Deterministic Principal/Target-Scope Wave Partitioning**: Added `Test-SquadIdentityWaveConflict` in `New-SquadDispatchPlan.ps1` so parallel-eligible units that share a bound non-zero `agentObjectId`/`connectorAgentObjectId` or have overlapping external `targetScope`/`targetScopes` (`subscription:...`, `resource-group:...`, `ado:...`, `github:...`, `jira:...`) are deterministically partitioned into sequential execution waves (`Wave 1`, `Wave 2`, ...) rather than co-scheduled in the same parallel wave. Added `partitions parallel-eligible units into sequential waves when they share a bound principal or overlapping external targetScope (#290 RV-004)` in `tests/tier0/CoordinatorRuntime.Tests.ps1`.
  * **`P05-T05` (`RV-005`) — Canonical Hook Required Capabilities and Protected Role Export**: Updated `scripts/plugin-hooks/dispatch-guards.ps1` to derive canonical required capabilities (`azure-resource:read`, `ado-query:read`, `connector:invoke`) instead of legacy non-taxonomy strings (`azure-read`, `external-connector`), exported `Get-SquadProtectedIdentityRoles` from `Resolve-SquadIdentityBinding.ps1` and `SquadCoordinator.psm1`, and added `local` and `workspace:<path>` scope validation in `Resolve-SquadIdentityBinding.ps1`. Extended `tests/tier0/Build-SquadPlugin.Tests.ps1` to verify both allow and deny (`capability-not-allowed-for-worker`) paths for `Squad Researcher` and `squad-connector` without prompt markers.
  * **`P05-T06` (`RV-006`, `OPT-002`) — Contract, Docs, Reason Code, and 11-Surface Cross-Reference Reconciliation**: Reconciled `worker-identity-contract.md`, `docs/security/security-model.md`, `squad-src/.github/skills/squad/SECURITY.md`, and `docs/templates/connector-example/CONSUMER-GUIDE.md` so all schema columns (`Endpoint Scope`, `Host Adapter`, `Allowed Capabilities`, `Target Scopes`, `Desired RBAC Roles`), reason codes (`secret-material-rejected`, `v10-unsupported-in-strict-identity-mode`, `distinct-both-identities-required` / `both-mode-shared-principal-denied`, `changed-dispatch-identity`, `self-asserted-identity-field-refused`, `identity-rebind-on-retry-denied`, `governance-role-external-capability-denied`), federation writer script references (`Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, `Initialize-Squad.ps1`), and the 11-row Section 7 cross-reference table match the shipped implementation. Removed trailing EOF blank lines in `docs/security/security-model.md`, `tests/tier0/ConnectorContract.Tests.ps1`, and `tests/tier0/ConnectorDispatch.Tests.ps1` (`OPT-002`).
* **Affected files**:
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorHistory.ps1)
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1)
  * [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
  * [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
  * [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1)
  * [squad-src/.github/skills/squad/references/worker-identity-contract.md](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md)
  * [squad-src/.github/skills/squad/SECURITY.md](../../../../../squad-src/.github/skills/squad/SECURITY.md)
  * [docs/security/security-model.md](../../../../../docs/security/security-model.md)
  * [docs/templates/connector-example/consumer-team.1.1.md](../../../../../docs/templates/connector-example/consumer-team.1.1.md)
  * [docs/templates/connector-example/CONSUMER-GUIDE.md](../../../../../docs/templates/connector-example/CONSUMER-GUIDE.md)
  * [tests/tier0/WriteSquadHandoff.Tests.ps1](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1)
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
  * [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1)
  * [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1)
  * [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1)
* **Validation**:
  * Focused `#290` regressions in `tests/tier0/CoordinatorRuntime.Tests.ps1` and `tests/tier0/Build-SquadPlugin.Tests.ps1`: `6/6` passed (`36.23s`).
  * `tests/tier0/WriteSquadHandoff.Tests.ps1`: `140/140` passed (including restored `consumer-team.1.1.md` federation handoff test and new `RV-001` regression test).
  * `tests/tier0/CoordinatorRuntime.Tests.ps1`: `96/96` passed.
  * `tests/tier0/Build-SquadPlugin.Tests.ps1`: `89/89` passed.
  * `tests/tier0/ConnectorContract.Tests.ps1`: `100/100` passed.
  * `tests/tier0/ConnectorDispatch.Tests.ps1`: `69/69` passed.
  * `tests/tier0/ConnectorRoleModes.Tests.ps1`: `18/18` passed.
  * `tests/tier0/HotFileBudget.Tests.ps1`: `38/38` passed.
  * `tests/tier0/Performance.Tests.ps1`: `47/47` passed.
  * `tests/tier0/Invoke-SquadPowerShellProbe.Tests.ps1`: `6/6` passed.
  * `tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Scope Repository -Output Normal`: Passed (`953` passed, `0` failed, `5` skipped across `17` files in `1493.14s`).
  * `scripts/Test-SourceHeaders.ps1`: Passed (`Eligible=435 Headed=435 Excluded=190`, exit code `0`).
  * `git --no-pager diff --check`: Passed (exit code `0`, zero whitespace/EOF warnings).

### PR #341 Review Remediation (`RV-341-01` through `RV-341-07`)

* **Findings addressed**: `RV-341-01`, `RV-341-02`, `RV-341-03`, `RV-341-04`, `RV-341-05`, `RV-341-06`, `RV-341-07`
* **Summary**:
  * **`RV-341-01` — Impactful-Action Gate GitHub CLI Scope & POSIX ERE**: Reverted GitHub CLI matching in `scripts/plugin-hooks/impactful-action-gate.ps1` and `scripts/plugin-hooks/impactful-action-gate.sh` to destructive/irreversible operations only (`gh pr merge`, `gh (issue|repo|release) delete`, `gh api ... -X/--method DELETE`), allowing routine `gh issue/pr create|close|reopen|edit` and non-`DELETE` `gh api` calls, and removed POSIX-incompatible `\b` from ERE in `.sh`.
  * **`RV-341-02` — True Non-Blocking Advisory Mode**: Updated `Resolve-SquadIdentityBinding.ps1` and `New-SquadDispatchPlan.ps1` so `advisory` mode admits with `admitted = $true`, `fallbackAllowed = $true`, and structured `warnings` across missing primary/alternate/connector bindings, capability/scope mismatches, and non-fatal structural/row/shared-principal/host-attestation gaps, while keeping fatal security/mode errors (`secret-material-rejected`, invalid/duplicate mode headers, `invalid-requested-identity-mode`, `identity-mode-downgrade-denied`, `federation-identity-mode-downgrade-denied`) and retry pinning (`identity-rebind-on-retry-denied`) as hard blocks.
  * **`RV-341-03` — Strict Squad Connector Target Candidate Pinning**: Updated `scripts/plugin-hooks/dispatch-guards.ps1` so strict `Squad Connector` dispatches resolve the uniquely targeted connector binding when `bindingId`, `connectorId`, `manifestPath`, or `dropPath` is present in the dispatch payload, and require all candidate connector bindings for the role to be admitted when the target is ambiguous, preventing a valid connector binding from authorizing a sibling unbound/denied connector binding.
  * **`RV-341-04` — Fail-Closed Connector Strict Identity When `HostCapabilities` Is Omitted**: Removed the `$HasHostCapabilities` bypass in `Complete-ConnectorExecutionIdentityLocal` (`Resolve-SquadConnectorDispatch.ps1`) so `Identity mode: strict` fails closed (`Status = 'error'`, `Reason = 'unsupported-host-worker-identity'`) when `HostCapabilities` is omitted.
  * **`RV-341-05` — Zero-Overhead Legacy/Off Behavior When Identity Resolver Is Absent**: Guarded dot-sourcing `Resolve-SquadIdentityBinding.ps1` in `dispatch-guards.ps1`, `SquadCoordinator.psm1`, and `Resolve-SquadConnectorDispatch.ps1` so missing `Resolve-SquadIdentityBinding.ps1` only hard-denies when `team.md` declares a non-`off` `Identity mode` or a non-`off` `requestedIdentityMode` is active, preserving legacy `off`/no-mode drop behavior.
  * **`RV-341-06` — Docs, Duplicate `## Identity Bindings` Section Detection, and `Write-SquadHandoff.ps1` Alignment**: Replaced fictional `COPILOT_WORKER_IDENTITY_ATTESTATIONS_JSON` in `docs/security/security-model.md` with `$hook['hostCapabilities']` / `hostCapabilities.workerIdentity`; updated `Read-SquadIdentityBindings` to detect duplicate `## Identity Bindings` sections via `[regex]::Matches` and emit `multiple-identity-bindings-tables`; and updated `Write-SquadHandoff.ps1` and `worker-identity-contract.md` to accept `external-unverified` in `enforcementStatus` and require `identityAttribution` when effective `Identity mode` is `strict` while keeping it optional in `off`/`advisory`.
  * **`RV-341-07` — PR #341 Issue Linkage**: Updated `.copilot-tracking/pr/pr.md` and live PR #341 body from `Closes #290` to `Refs #290`.
* **Affected files**:
  * [scripts/plugin-hooks/impactful-action-gate.ps1](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1)
  * [scripts/plugin-hooks/impactful-action-gate.sh](../../../../../scripts/plugin-hooks/impactful-action-gate.sh)
  * [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1)
  * [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1)
  * [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
  * [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)
  * [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1)
  * [squad-src/.github/skills/squad/references/worker-identity-contract.md](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md)
  * [docs/security/security-model.md](../../../../../docs/security/security-model.md)
  * [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1)
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
  * [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1)
  * [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1)
  * [tests/tier0/WriteSquadHandoff.Tests.ps1](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1)

## Review Findings Disposition (`RV-001` through `RV-006`, `OPT-001` through `OPT-004`)

| Finding | Severity | Status | Resolution Summary |
|---|---|---|---|
| `RV-001` | Critical (Must-Fix) | Resolved (`P05-T01`) | Excluded worker `## Identity Bindings` tables from connector table candidates in `Resolve-SquadConnectorHistory.ps1`; restored `WriteSquadHandoff.Tests.ps1` (`140/140` passed) and added `RV-001` regression test. |
| `RV-002` | Major (Must-Fix) | Resolved (`P05-T02`) | Aligned `consumer-team.1.1.md`, `CONSUMER-GUIDE.md`, and `worker-identity-contract.md` to the closed 13-column schema, top-level `Identity mode: off`, `Host Adapter = custom-adapter`, `Allowed Capabilities = connector:<binding-id>`, and distinct synthetic v4 UUIDs (`00000000-0000-4000-8000-000000000001` / `00000000-0000-4000-8000-000000000002`); added real `Read-SquadIdentityBindings` + `Resolve-SquadIdentityBinding` validation test in `CoordinatorRuntime.Tests.ps1`. |
| `RV-003` | Major (Must-Fix) | Resolved (`P05-T03`) | Replaced `PSCustomObject` dictionary indexing in `New-SquadDispatchPlan.ps1` with a non-cyclic `[pscustomobject][ordered]@{ ... }` wrapper for `both` mode and safe property/dictionary mutation for `dependency-identity-blocked`; added `RV-003` regression test in `CoordinatorRuntime.Tests.ps1`. |
| `RV-004` | Major (Must-Fix) | Resolved (`P05-T04`) | Implemented `Test-SquadIdentityWaveConflict` in `New-SquadDispatchPlan.ps1` to partition parallel-eligible units that share a bound non-zero principal or overlapping external `targetScope` into sequential waves; added `RV-004` regression test in `CoordinatorRuntime.Tests.ps1`. |
| `RV-005` | Major (Must-Fix) | Resolved (`P05-T05`) | Updated `scripts/plugin-hooks/dispatch-guards.ps1` to pass canonical `azure-resource:read` / `ado-query:read` / `connector:invoke` capabilities and exported `Get-SquadProtectedIdentityRoles` from `SquadCoordinator.psm1`; proved both allow and deny (`capability-not-allowed-for-worker`) hook paths in `Build-SquadPlugin.Tests.ps1`. |
| `RV-006` | Minor (Must-Fix) | Resolved (`P05-T06`) | Reconciled `worker-identity-contract.md`, `docs/security/security-model.md`, `squad-src/.github/skills/squad/SECURITY.md`, and `CONSUMER-GUIDE.md` field names, shapes, reason codes, federation writer scripts, and the 11-row Section 7 cross-reference table; verified in `CoordinatorRuntime.Tests.ps1`. |
| `OPT-001` | Minor (Optional) | Out of Scope (Preserved) | Preserved `HotFileBudget.Tests.ps1` byte ceilings without expanding scope into `SKILL.md` / `squad-coordinator.agent.md` hot-file prose edits. |
| `OPT-002` | Nit (Optional) | Resolved (via `P05-T06`) | Removed trailing blank lines at EOF in `docs/security/security-model.md`, `tests/tier0/ConnectorContract.Tests.ps1`, and `tests/tier0/ConnectorDispatch.Tests.ps1`; `git --no-pager diff --check` passes cleanly. |
| `OPT-003` | Minor (Optional) | Out of Scope (Preserved) | Preserved `Resolve-SquadConnectorHistory.ps1` script-load topology; fixed `RV-001` directly inside `Get-SquadConnectorBindingIdentityModel`. |
| `OPT-004` | Minor (Optional) | Resolved (via `P05-T02`) | Aligned `Read-SquadIdentityBindings` row-level `sharedPrincipalViolation` flagging with the `strict -or $oidKey -ne $zeroUuid` gate and ordered `placeholder-uuid-forbidden-in-strict-mode` ahead of `shared-principal-violation`. |

## Council Conditions Traceability (`Go-With-Conditions`)

| Condition | Status | Implementation Evidence |
|---|---|---|
| `COND-SEC-01` — Reject forged/model-authored identity markers; strict checks use non-prompt-editable host capability inputs and run even when model routing is `off` | Fulfilled | `scripts/plugin-hooks/dispatch-guards.ps1` (`Test-ForgedIdentityMarker`, `$hook['hostCapabilities']` / `hostCapabilities.workerIdentity`, `Identity mode: strict` branch independent of `Model routing:`), `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, `tests/tier0/Build-SquadPlugin.Tests.ps1` |
| `COND-SEC-02` — Package `Resolve-SquadIdentityBinding.ps1` into plugin runtime and fail closed if resolver or `team.md` parse fails | Fulfilled | `scripts/Build-SquadPlugin.ps1` (`$runtimeScripts`), `scripts/plugin-hooks/dispatch-guards.ps1` (`worker-identity-resolver-missing`), `tests/tier0/Build-SquadPlugin.Tests.ps1` |
| `COND-SEC-03` — Reconcile and test impactful-action matcher coverage across PowerShell and shell hooks; preserve `what-if`/`plan` distinctions and human gates | Fulfilled | `scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/plugin-hooks/impactful-action-gate.sh`, `tests/tier0/Build-SquadPlugin.Tests.ps1` |
| `COND-SEC-04` — Close indirect Researcher/CLI/SQL/tracker fallbacks in `strict` mode, including fast-allow and Alternate/Connector paths | Fulfilled | `scripts/plugin-hooks/dispatch-guards.ps1`, `squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, specialist charters (`squad-azure-architect.agent.md`, `squad-azure-diagnose.agent.md`, `squad-asbuilt-author.agent.md`, `squad-deployer.agent.md`, `squad-cost-manager.agent.md`, `squad-backlog-executor.agent.md`, `squad-sql-migration-advisor.agent.md`) |
| `COND-SEC-05` — Connector `strict` mode rejects schema `1.0`, validates initial publish and `awaiting` resume, pins identity tuple/hash, preserves distinct `both`-mode identities, and keeps external verification `unverified` | Fulfilled | `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1`, `squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1`, `tests/tier0/ConnectorDispatch.Tests.ps1`, `tests/tier1/ConnectorRoleModes.Tests.ps1` |
| `COND-SEC-06` — Keep identity provenance after `#### Consumption` JSON and remain schema/hot-file compatible | Fulfilled | `squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`, `squad-src/.github/skills/squad/references/entry-schemas.md`, `tests/tier0/WriteSquadHandoff.Tests.ps1`, `tests/tier0/HotFileBudget.Tests.ps1` |
| `COND-RAI-01` — Update all named blueprint/platform-option and bilingual usage surfaces to accurately state `off`/`advisory`/unbrokered limitations | Fulfilled | `squad-src/.github/skills/squad/references/ai-infra-blueprint.md`, `ai-infra-platform-options.md`, `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, `azure-migrate-blueprint.md`, `azure-migrate-platform-options.md`, `docs/usage.html`, `docs/fr/usage.html`, `docs/security/security-model.md`, `squad-src/.github/skills/squad/SECURITY.md` |
| `COND-RAI-02` — On `strict` blockage halt autopilot with a deterministic reason; no downgrade, unbound fallback, or ambient identity delegation | Fulfilled | `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1` (`status = 'blocked'`, `fallbackAllowed = $false`, `autopilotAction = 'halt-and-escalate'`), `squad-src/.github/skills/squad/scripts/SquadPromotion.psm1` (`federation-identity-mode-downgrade-denied`), `tests/tier0/CoordinatorRuntime.Tests.ps1` |
| `COND-RAI-03` — Explicitly preserve all Impactful-Action, Tracker-Write, Intake, Risk, `confirm`-tier, and final-validation gates; identity/RBAC/model routing never waive approval | Fulfilled | `squad-src/.github/skills/squad/references/worker-identity-contract.md`, `squad-src/.github/skills/squad/SECURITY.md`, `docs/security/security-model.md`, `scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/plugin-hooks/dispatch-guards.ps1`, specialist charters |
| `COND-RAI-04` — Keep provenance local and out of notifications/tracker payloads, with synthetic UUID placeholders only in committed docs/templates/tests | Fulfilled | `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, `squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`, `docs/templates/connector-example/consumer-team.1.1.md`, `docs/templates/connector-example/CONSUMER-GUIDE.md` |
| `COND-RAI-05` — ARM `what-if` RBAC, external host capability, live audit, token acquisition, RBAC assignments, and cloud enforcement remain documented limitations | Fulfilled | `squad-src/.github/skills/squad/references/worker-identity-contract.md`, `squad-src/.github/agents/squad/squad-deployer.agent.md`, `squad-src/.github/skills/squad/SECURITY.md`, `docs/security/security-model.md` |

## Validation Summary

* **Source Headers (`scripts/Test-SourceHeaders.ps1`)**: Passed (`Eligible=437 Headed=437 Excluded=190`, exit code `0`).
* **Git Diff Check (`git --no-pager diff --check`)**: Passed (exit code `0`).
* **Documentation Checks (`npm run docs:check` & `npm run docs:test`)**: Passed (`docs:check` exit code `0`; `docs:test` `195/195` tests passed across `7` suites).
* **Tier 0 Suites**:
  * `tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Scope Repository -Output Normal`: Passed (`953` passed, `0` failed, `5` skipped across `17` files).
  * `tests/tier0/CoordinatorRuntime.Tests.ps1`: Passed (`96/96`, including `RV-341-02` advisory and `RV-341-06` duplicate-table tests).
  * `tests/tier0/Build-SquadPlugin.Tests.ps1`: Passed (`91/91`, including `RV-341-01` GitHub CLI gate, `RV-341-03` multi-connector candidate pinning, and `RV-341-05` legacy/off missing-resolver tests).
  * `tests/tier0/ConnectorContract.Tests.ps1`: Passed (`100/100`).
  * `tests/tier0/GetSquadDispatchBrief.Tests.ps1`: Passed (`33/33`).
  * `tests/tier0/PromoteSquadFederation.Tests.ps1`: Passed (`13/13`).
  * `tests/tier0/WriteSquadHandoff.Tests.ps1`: Passed (`140/140`, including `RV-341-06` `external-unverified` and strict missing-`identityAttribution` tests).
  * `tests/tier0/ConnectorDispatch.Tests.ps1`: Passed (`102/102`, including `RV-341-04` missing-`HostCapabilities` fail-closed test).
  * `tests/tier0/HotFileBudget.Tests.ps1`: Passed (`38/38`).
  * `tests/tier1/ConnectorRoleModes.Tests.ps1`: Passed (`18/18`).
  * `tests/tier0/Invoke-SquadPowerShellProbe.Tests.ps1`: Passed (`6/6`).
* **Tier 1 Self-Check (`tests/tier1/Invoke-Tier1Tests.ps1 -SelfCheck -Parallel 4`)**:
  * `13/14` bundles (`b01`..`b07`, `b09`..`b14`, including `Assertions.Tests.ps1` `111/111`, `LedgerCalculator.Tests.ps1` all bundles, `Tier1Parallel.Tests.ps1` `40/40`, `ConnectorRoleModes.Tests.ps1` `68/68`) passed with `0` failures (`729/734` total cases passed).
  * In `b08` (`ModelRouting.Tests.ps1`), `206/211` passed; the `5` failures in `Describe 'Sync original-source verification is a real check, not a new timestamp (SQ-33e,h)'` are an unrelated baseline issue in `tests/tier1/ModelRouting.Tests.ps1` line 2740 (`Get-SyntheticPublisherHtml` declares `[decimal]$FirstScore = 0.600` where PowerShell parses the `0.600` literal as `[double]` `0.5999999999999999777955395075` before converting to `[decimal]`, causing `ConvertTo-Json` to emit `0.5999999999999999777955395075` instead of `0.600`). Per instructions, `ModelRouting.Tests.ps1` was not modified.
