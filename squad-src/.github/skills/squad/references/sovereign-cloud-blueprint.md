---
description: End-to-end blueprint, Track A/Track B lifecycle, shared evidence contract, role ownership, and six architecture pillars for the opt-in Sovereign Cloud & Regulated Workloads (sovereign-cloud) pack
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Sovereign Cloud & Regulated Workloads Blueprint (`sovereign-cloud` Pack)

This cold reference defines the end-to-end delivery lifecycle, shared evidence contract, role ownership matrix, active-pack routing and target-binding contracts, and six architecture pillars for the opt-in `sovereign-cloud` pack. The coordinator loads the relevant section of this file and [sovereign-cloud-platform-options.md](sovereign-cloud-platform-options.md) only when `team.md`'s `Packs:` line includes `sovereign-cloud` and the current request touches Microsoft Cloud for Sovereignty, Sovereign Landing Zones (`platform/slz`), jurisdictional data residency or EU Data Boundary controls, confidential computing and hardware attestation (`MAA`/`SKR`), external or hardware key custody (`CMK`, `Managed HSM`, `EKM`/`HYOK`, `M365 DKE`), Customer Lockbox / PIM / 4-plane telemetry governance, disconnected or air-gapped Azure Local and Azure Arc operations, or Sovereign AI within strict regional boundaries.

---

## 1. Profile-or-Pack Decision & Ten-Role Union

### Why `sovereign-cloud` Is an Opt-In Pack (Not a 12th Profile or In-Place Profile Mutation)

Under *Profile or Pack* in `.github/instructions/squad/squad-roster.instructions.md`, a **profile** defines the methodology spine and default work shape (`default`, `full`, `security`, `design`, `accessibility`, `architecture`, `azure`, `modernization`, `compliance`, `operations`, `product`), whereas a **pack** is an opt-in platform or regulatory vertical that composes with any profile:

1. **No separate methodology spine.** Sovereign Cloud delivery still follows Research → Plan → Implement → Review (`researcher`, `lead`, `developer`, `tester`, plus `scribe`).
2. **Composes across multiple work shapes.** A greenfield Sovereign Landing Zone uses `architecture +sovereign-cloud` or `azure +sovereign-cloud`; a DPIA/residency and policy audit uses `compliance +sovereign-cloud` or `security +sovereign-cloud`; a regulated legacy migration uses `modernization +azure-migrate +sovereign-cloud`; and Day-2 incident triage in a sovereign estate uses `operations +sovereign-cloud`.
3. **Avoids bloating non-sovereign Azure squads.** Extending `azure`, `compliance`, or `azure-cloud` in place would force `privacy`, `risk-manager`, `fact-checker`, `cost-manager`, and `iac-author` onto every commercial Azure squad. Keeping `sovereign-cloud` opt-in preserves unpacked profile budgets while adding the exact 10-role union when sovereignty is in scope.

### Exact Ten-Role `Adds` Union

```text
azure-architect, architect, security, privacy, risk-manager, cost-manager, fact-checker, iac-author, deployer, asbuilt-author
```

* **Zero new roles and zero registered external skills in v1 (`hasPreview: false`).** All ten roles already exist in `references/roster-catalog.md`. Applying `sovereign-cloud` alone triggers no external skill installation (`Get-SquadPackResourceInventory -Pack @('sovereign-cloud')` returns `@()`).
* **Profile composition deltas and removal parity:** Applying `+sovereign-cloud` adds 3 roles to `azure`, 7 to `compliance`, 0 to `full`, and 10 to `default`. Removing `sovereign-cloud` preserves shared/custom roles, decline decisions, ledgers/history, and sibling resources without uninstalling anything.
* **Why other catalog roles are not in `Adds`:**
  * `researcher`, `lead`, `developer`, `tester`, and `scribe` arrive from the base profile's methodology spine.
  * `azure-diagnose` is intentionally omitted from `Adds` so design, compliance, and IaC squads do not inherit a live-ops incident responder by default; it enters when the profile is `azure`, `operations`, or `full` (or when composed with `azure-cloud`, `aks`, `azure-functions`, `ai-infra`, or `cloud-native`) and is governed by the mandatory `#298` `targetBinding` contract below when `sovereign-cloud` is active.
  * Other catalog roles enter only through their actual canonical profile or sibling-pack memberships (or explicit opt-in):
    * `rai` enters via `security`, `compliance`, `full`, or opted-in `foundry` / explicit roster expansion as applicable;
    * `observability` enters via `operations` (and `full`) or `ai-infra` / `foundry` when active;
    * `supply-chain` enters via `security`, `compliance`, `full`, or `cloud-native` as applicable, whereas `vuln-manager` enters via `compliance`, `full`, or `cloud-native` as applicable (not seeded by the `security` profile);
    * `modernizer` enters via `modernization` (as well as `azure` and `full`) or Azure packs where rostered (`azure-migrate`, `azure-cloud`, `cloud-native`, `aks`, `azure-functions`, `dotnet`);
    * `release-engineer` is an explicit opt-in role (`GitHub Actions Expert`) added only for a confirmed workflow-authoring need (never profile-seeded or pack-seeded).

### Unselectable `networking` and `identity` Escalation Boundary

`networking` and `identity` remain unselectable (`Primary: —`) in `references/roster-catalog.md`. Under `sovereign-cloud`:

* **Azure-specific network topology and sovereign perimeter resources** — hub-spoke or Virtual WAN (`avm/ptn/alz/*`), Azure Firewall Premium, Private Link / Private Endpoints, Private DNS zones, NSGs, UDR forced tunneling, ExpressRoute Private Peering, and no-public-IP enforcement — belong to `azure-architect` (HLD/LLD) and `iac-author` (`infra/{track}/{project}`).
* **Identity, access, cryptographic, and data-protection controls** — Entra RBAC least privilege, PIM JIT activation policies, Conditional Access control requirements, Managed Identities, CMK/Managed HSM/EKM/DKE key custody, Customer Lockbox, and DPIA data-subject safeguards — belong to `security` and `privacy`.
* **Mandatory escalation and Customer & Partner Handback for out-of-scope enterprise controls.** Workload VNets/NSGs, Private Endpoints/DNS integration, egress, and workload identities/controls are design work for `azure-architect` and `security` with `privacy`. When a prompt asks for vendor-neutral enterprise WAN/MPLS/SD-WAN/campus/hub/transit/firewall/address/interconnect/DNS architecture (`networking`), enterprise PKI, standalone multi-forest Active Directory / tenant / third-party IdP federation / Conditional Access / break-glass / key-lifecycle custody (`identity`), or operator/legal/offline operations outside Azure workload and landing-zone controls, the squad **stops and hands back to named customer owners** rather than inventing a role or using a point-tool substitute (`entra-agent-user` or `azure-role-selector`).
* **Customer & Partner Handback table columns (`azure-architect` in `docs/architecture/`):** Every handback table records `scope/control and gap`, `accountable owner`, `allowed evidence and needed approval`, `effort/lead-time low/high`, `Day-2 run-rate owner`, `residual risk/expiry`, and `next decision`. Any unnamed owner or missing mandatory evidence blocks affected Track B delivery.

---

## 2. Two-Track Delivery Lifecycle (Track A vs. Track B)

Every `sovereign-cloud` turn declares its active execution track before dispatching domain roles:

| Dimension | Track A — Sovereign Readiness, Policy & Residency Assessment (Advisory) | Track B — Sovereign Landing Zone, Confidential Workload & Regulated Delivery |
|---|---|---|
| **Goal** | Classify workload sovereignty level (`L1`–`L3`), map jurisdictional residency and Data Boundary obligations, audit SLZ/ALZ policy posture, evaluate confidential-compute/key-custody/Lockbox/disconnected readiness, and model sovereign FinOps/TCO deltas | Author WAF/CAF/SLZ-aligned HLD/LLD (`platform/slz` + AVM), ADRs, threat models, DPIAs, risk registers, and `infra/{track}/{project}` Bicep/Terraform, followed by gated dry-run validation, gated deployment, and as-built compliance documentation |
| **Live Cloud / Tenant Access** | **Strictly zero.** Repository files, exported policy JSON/CSV snapshots, architecture artifacts, and current public Microsoft Learn / Retail Prices documentation only | Read-only preflight / `what-if` / `plan` and post-Approval deployment via `deployer` behind the Impactful-Action Gate; read-only live incident triage via `azure-diagnose` requires user-confirmed `targetBinding` |
| **Cloud Spend** | Zero billable live cloud spend | Dry-run is read-only; live provisioning, Managed HSM allocation, confidential compute deployment, or policy assignment requires explicit human approval at the Impactful-Action Gate |
| **Primary Roles** | `researcher`, `architect`, `azure-architect`, `security`, `privacy`, `risk-manager`, `cost-manager`, `fact-checker` (finding verification only) | All Track A roles plus `lead`, `iac-author`, `developer` (when workload code is in scope), `tester`, `deployer`, and `asbuilt-author` |
| **`iac-author` / `developer` / `deployer` Disposition** | Record `Not applicable (Track A advisory scope)` unless the user explicitly requests Track B IaC or code artifacts | Active in their respective RPI phases (`iac-author` under `infra/{track}/{project}`, `developer` under `.copilot-tracking/changes/`, `deployer` dry-run first and live apply only after human gate approval) |

### Retained Track B Target, Artifact & Scaffold Contract (`BLK-01`, `C-R2-3`, `COND-R2-01`)

* **Resource-group deploy ceiling and customer handback:** Track A closes on advisory evidence and named customer handback, never IaC, deployment, as-built, or live probing. On Track B, Bicep execution stays **resource-group (`RG`) only** (`az deployment group what-if` / `create`); Terraform is eligible only with exact supported RG provider, state, and diff evidence. Unsupported subscription, management-group (`MG`), tenant, or bootstrap scopes, enterprise networking/identity/PKI, and privileged policy, lock, key-custody, or operator-access changes hand back to a **named customer owner**; missing owner or evidence blocks.
* **Active-pack `azure-scaffold` verbatim-copy veto (wired in P03):** In `azure-scaffold/SKILL.md` (**Scaffolding Flow** Steps 1–2 and **Security Posture**), active `sovereign-cloud` vetoes verbatim copying of commercial setup, workflow, and MCP template files while keeping those template files unchanged for non-sovereign runs. When vetoed and no rostered eligible `release-engineer` is present, `iac-author` returns `clarifying_questions` / customer handback and **never** invents GitHub Actions YAML, PR subscription `Contributor` bindings, inherited secrets, push-to-main apply, or unbound `terraform apply -auto-approve`.
* **Nine-field Track B (`S7`) target and artifact binding fixture:**
  Every Track B dry-run and apply binds to the exact 9-field contract:
  `cloud_environment`, `tenant_id`, `subscription_id`, `resource_group` (exact `target_scope`), `git_commit_sha`, `template_or_module_hash`, `parameter_or_tfvars_hash`, `plan_or_whatif_hash`, and `oidc_subject_and_role_scope`.
  * **Identity and digest binding:** Require one separate RG-scoped OIDC preview/read identity and one protected apply identity per environment, bound to the exact ARM endpoint/audience and protected subject, plus exact SHA-256 saved plan or what-if/template/parameter digests and git revision (no replan-on-apply).
  * **Two-stage human confirmation:** Require explicit human target confirmation **before** Deployer Steps 2–3 live reads; only then verify exact `az cloud set` context, `az cloud show --query name -o tsv`, `--tenant`, `--subscription`, `azure/login` `environment`/audience, and Terraform `ARM_ENVIRONMENT`/backend (no ambient fallback). Drift, unsupported scope, missing binding, or expired approval stops immediately. Require a **separate post-dry-run human Impactful-Action Gate** for exact apply, which is never satisfied by diagnosis `targetBinding`, OIDC configuration, GitHub Environment rules, Council verdicts, or issue text. `asbuilt-author` runs only after verified deployment success and separately approved read.

---

## 3. Shared Sovereign Evidence Contract & Unconditional Redaction

### Shared `sovereignContext` Evidence Block

Every sovereign research, plan, architecture, security, privacy, risk, cost, IaC, and as-built artifact anchors its decisions to a shared 10-field `sovereignContext` block (marking unknown fields `[Needs user input]` rather than guessing):

| Field | Required Content |
|---|---|
| `jurisdictionAndRegime` | Applicable country/region, public-sector or regulated-industry classification, and named regulatory/policy frameworks (such as EU Data Boundary, national cloud residency mandate, financial/healthcare/defense classification) |
| `cloudEnvironment` | Target cloud environment: `AzurePublic`, `AzureUSGovernment`, `AzureChina21Vianet`, or `SovereignPartnerOrDisconnected` (such as Bleu, Delos Cloud, or disconnected Azure Local) |
| `sovereigntyLevel` | Target control tier: `L1` (Residency, Sovereign Policy Baseline, and Data Boundary), `L2` (Confidential Computing, MAA Attestation, SKR, and Customer-Managed/HSM/EKM/DKE Key Custody), or `L3` (Disconnected / Air-Gapped Control Plane or National/Partner Cloud Isolation) |
| `landingZoneArchetype` | Canonical `Azure/Azure-Landing-Zones-Library` `platform/slz` archetype (`sovereign_root`, `confidential_corp`, `confidential_online` on `platform/alz` `2026.01.0`) or brownfield legacy `Azure/sovereign-landing-zone` migration status |
| `dataResidencyAndBoundary` | Allowed Azure regions, paired-region or single-region DR constraints, non-regional service exclusions, and Microsoft 365 / Entra / telemetry residency boundaries |
| `confidentialComputeProfile` | Enclave/TEE model: Standard compute (`L1`), Confidential VMs (`AMD SEV-SNP` / `Intel TDX`), Confidential Containers on AKS/ACA, and Microsoft Azure Attestation (`MAA`) + Secure Key Release (`SKR`) |
| `keyCustodyPosture` | Platform-managed keys (refused for `L2`/`L3`), Key Vault Premium HSM-backed CMK, Azure Key Vault Managed HSM (FIPS 140-3 Level 3 single-tenant), External Key Management (`EKM` / `HYOK`), or Microsoft Purview Double Key Encryption (`DKE`) |
| `operatorAccessAndTelemetry` | Customer Lockbox requirement, Entra PIM JIT elevation, support-plane approval workflow, and 4-plane telemetry residency/redaction rules |
| `connectivityPosture` | Connected private hub-spoke/vWAN (Private Link, forced tunneling, zero public IP), semi-connected/hybrid Azure Arc, or fully disconnected/air-gapped Azure Local |
| `targetBinding` | For guarded `azure-diagnose` units: `{ cloud, tenant, subscription, resourceScope, confirmedByUser }` (plus optional compare-only `targetHints`); for Track B `deployer` (`S7`): the 9-field target/artifact/OIDC/digest binding above |

### Unconditional Secret, Key, Attestation & Personal-Data Redaction (`C-SEC-2`)

Across both Track A and Track B, every role enforces unconditional redaction:

* **Never read, echo, log, commit, or persist** raw cryptographic keys, BYOK/HYOK key blobs, `.pfx`/`.pem`/`.key` certificates, HSM security-domain recovery shares, raw MAA JWT attestation tokens, Customer Lockbox request payloads, Microsoft support-ticket attachments, SAS tokens, connection strings, or unmasked personal data (`PII`/`PHI`) in `.copilot-tracking/`, `docs/`, `infra/`, or chat output.
* Reference keys, certificates, attestation endpoints, and Lockbox/support artifacts **solely by ARM resource ID, symbolic Bicep/Terraform reference, Key Vault / Managed HSM URI (without secret material), policy definition ID, or redacted metadata placeholder**.

---

## 4. Role Ownership, Active-Pack Routing & `#298` Target-Binding Contracts

### Role Ownership & Deliverable Matrix

| Role | Primary Agent | Sovereign Cloud Responsibility | Deliverable Root / Proof |
|---|---|---|---|
| `researcher` | `Squad Researcher` | Verifies current regional service availability, sovereign cloud parity (`AzurePublic` vs `AzureUSGovernment` vs `AzureChina21Vianet`), `platform/slz` and AVM module versions, built-in policy definitions, and live Azure Retail Prices API queries | `.copilot-tracking/research/` |
| `azure-architect` | `Squad Azure Architect` | Authors sovereign HLD/LLD across `platform/slz` (`sovereign_root`, `confidential_corp`, `confidential_online`), regional residency, private networking, confidential compute, Managed HSM/EKM/DKE topology, disconnected Azure Local/Arc, and Sovereign AI | `docs/architecture/` (`JSON` + `SVG` + `PNG` diagrams, LLD tables) |
| `architect` | `System Architecture Reviewer` | Reviews WAF/CAF and sovereign control trade-offs (availability vs single-region residency, latency/throughput vs confidential compute/EKM/DKE, connected vs air-gapped operations) and authors ADRs | `docs/architecture/` / `docs/adrs/` |
| `security` | `Security Planner` | Threat-models sovereign boundaries, maps `Sovereign Baseline` / MCSB / NIST / ISO controls, designs MAA + SKR attestation policy, Managed HSM / EKM / DKE key-custody controls, Customer Lockbox / PIM governance, and 4-plane telemetry security | `.copilot-tracking/security/` |
| `privacy` | `Privacy Planner` | Maps cross-border data flows, EU Data Boundary and national residency compliance, DPIA assessments, processor/subprocessor telemetry transfers, Customer Lockbox privacy gates, and M365 DKE / pseudonymization controls (`gdpr-compliant`) | `.copilot-tracking/privacy/` |
| `risk-manager` | `Squad Risk Manager` | Maintains the sovereign risk register (`docs/risks/`): single-region outage risk under no-cross-border DR, HSM quorum/key-loss risk, EKM/DKE availability risk, disconnected update lag, and regulatory non-compliance exposure | `docs/risks/` |
| `cost-manager` | `Squad Cost Manager` | Models sovereign FinOps and TCO deltas using live retail price evidence from `Squad Researcher` (Managed HSM pool vs Key Vault Premium, CVM/confidential AKS overhead, sovereign region price variance, egress/Private Link/Firewall/Log Analytics retention, disconnected Azure Local amortization, Sovereign AI PTU vs PAYG) | History entry (`SQ-20a` exemption; embeds FinOps tables in plan/architecture artifacts) |
| `fact-checker` | `Finding Deep Verifier` | **Finding verification only:** adversarially verifies repository-resolvable `FAIL` and `PARTIAL` security/compliance/sovereign assessment findings (`findingVerification` contract). Never used for general web or doc claim lookups | History entry (`SQ-20a` exemption) |
| `iac-author` | `Squad IaC Author` | Converts the approved sovereign LLD into Bicep or Terraform under `infra/{track}/{project}` using canonical `platform/slz` and AVM modules (`avm/ptn/alz/*`, `avm/res/key-vault/vault`, `avm/res/compute/virtual-machine`, `avm/res/container-service/managed-cluster`, `avm/res/cognitive-services/account`); never deploys | `infra/{track}/{project}` |
| `deployer` | `Squad Deployer` | Runs resource-group-only read-only preflight / `what-if` / `plan` validation first and executes gated resource-group `az deployment group` (`what-if` / `create`) or resource-group-bound Terraform deployments strictly after explicit human approval at the Impactful-Action Gate, handing subscription, management-group, and tenant scopes back to a named customer owner (approval cannot elevate the resource-group ceiling) | History entry (`SQ-20a` exemption) |
| `asbuilt-author` | `Squad As-Built Author` | Documents post-deploy sovereign resource inventory, `Sovereign Baseline` policy compliance matrix, key-custody/attestation evidence pointers, Customer Lockbox/PIM runbook, and region-constrained backup/DR plan; strictly read-only | `docs/asbuilt/` (or history entry per `SQ-20a`) |

### Active-Pack Routing Split: `researcher` vs. `fact-checker` (`BLK-02`, `C-R2-1`, `COND-R2-02`)

When `sovereign-cloud` is active, the squad replaces the default `researcher` / `fact-checker` routing pair in memory with these exact effective cells (implemented in P03 in `squad-routing.instructions.md`, `seed-templates.md`, and `New-SquadDispatchPlan.ps1`):

```text
| research, investigate, explore, find out, confirm claim, fact-check | researcher | auto | yes |
| verify finding | fact-checker | auto | yes |
```

1. **General claim verification → `researcher` (`Squad Researcher`).** Requests to verify, confirm a claim, or fact-check whether an Azure service, SKU, confidential VM family, Managed HSM feature, policy initiative, or AI model is available in a sovereign region or national cloud route to `researcher`. Broad verifier selectors containing `confirm claim` or `fact-check` (including stale or custom rows) are refused on `fact-checker` with `SOVEREIGN_FINDING_ROUTE_REFUSED` and are never silently rerouted.
2. **Adversarial `FAIL` / `PARTIAL` finding verification → `fact-checker` (`Finding Deep Verifier`).** `fact-checker` (and any selected `Finding Deep Verifier` identity) requires a unit-level `findingVerification` object with exact case-sensitive keys `ref`, `result`, and `claim`:
   * `ref`: nonblank single-line relative path inside `RepoRoot` (rejecting URLs, absolute/UNC/device/drive/stream paths, `..` segments, wildcards, symlinks/reparse points, directories, missing, blank, or binary files) pointing to a UTF-8 JSON finding object or array of finding objects with exact `result`/`claim` strings and optional exact `id`.
   * `result`: case-sensitive `FAIL` or `PARTIAL`.
   * `claim`: nonblank single-line string matching the full `claim` or exact `id` of exactly one finding entry whose `result` agrees ordinally.

### `#298` Target-Binding Contract for `azure-diagnose` (`BLK-03`, `C-R2-1`, `COND-R2-02`)

In a sovereign or national-cloud estate, running `az account show`, Resource Graph queries, or Azure Monitor / Log Analytics reads against an unconfirmed ambient CLI context risks cross-cloud or cross-tenant data leakage (Issue `#298`). Whenever `sovereign-cloud` is active and `azure-diagnose` (or any `Squad Azure Diagnose` identity) is selected, two defense-in-depth guards apply (implemented in P03):

1. **Layer 1 — Early planner prepass (`New-SquadDispatchPlan.ps1` in P03):** Checked after static roster/binding metadata and **before** `Get-SquadAgentIndex`, `Resolve-SquadConnectorExecution`, `Resolve-SquadModelRoute.ps1`, refresh, reservations, or Cost Preflight:
   * `targetBinding` has exact case-sensitive keys `cloud`, `tenant`, `subscription`, `resourceScope`, and `confirmedByUser`.
   * `cloud`, `tenant`, `subscription`, and `resourceScope` are nonblank single-line literal strings (no control characters, wildcards, ambient aliases, query/credential or shell syntax), with exact GUID-form `tenant` and `subscription` IDs and an ARM `resourceScope` rooted in `/subscriptions/{subscription}` with an equal subscription segment.
   * `confirmedByUser` is JSON boolean `true` (not `"true"` or `1`), set only from authentic current human confirmation of all four exact values and the permitted read.
   * Optional comparison-only `targetHints` (`{unit, output, request}`, each a nonempty subset of `{cloud, tenant, subscription, resourceScope}`) must match `targetBinding` ordinally; any mismatch or unrepresentable hint fails closed with `SOVEREIGN_TARGET_BINDING_MISMATCH`.
   * The ordinary connection-isolation planner must also resolve an Azure connection snapshot for `azure-diagnose`. Its `target.environment`, `target.tenantId`, `target.subscriptionId`, and optional `target.resourceGroup` must exactly match the sovereign `cloud`, `tenant`, `subscription`, and ARM `resourceScope` RG segment. `targetBinding` never substitutes for connection admission, and a missing or differently bound connection fails before model-routing refresh or dispatch.
   * Guarded `fact-checker` and `azure-diagnose` units reject connector replacement/add/`both`/resume or unsupported delegate endpoints with `SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED`.
2. **Exact P03 planner refusal table (`New-SquadDispatchPlan: <code>: <reason>`, exit `1`, empty stdout):**

| Code | Exact Reason |
|---|---|
| `SOVEREIGN_PACK_CONTEXT_INVALID` | `Cannot verify the active pack at the selected squad root.` |
| `SOVEREIGN_ROUTE_CONTRACT_INVALID` | `The active sovereign route contract is missing or invalid.` |
| `SOVEREIGN_FINDING_ROUTE_REFUSED` | `Use researcher for general claims; the selected finding route was not rerouted.` |
| `SOVEREIGN_FINDING_VERIFICATION_REQUIRED` | `Supply one repository-resolvable FAIL or PARTIAL finding with an exact claim or finding identifier.` |
| `SOVEREIGN_TARGET_BINDING_REQUIRED` | `Supply a user-confirmed cloud, tenant, subscription, and exact resource scope.` |
| `SOVEREIGN_TARGET_BINDING_MISMATCH` | `The requested Azure target does not match the confirmed binding.` |
| `SOVEREIGN_GUARDED_ENDPOINT_UNSUPPORTED` | `The selected endpoint cannot carry the applicable sovereign guard.` |

3. **Layer 2 — Pre-Step-1 charter backstop (`squad-azure-diagnose.agent.md` in P03):** One active-pack paragraph before Azure Diagnose's first step overrides `auto`, helper skills, and every fallback: it compares the unchanged planner `endpoint.targetBinding` and `endpoint.connectionSnapshot` with the trusted request (`resource_scope` included) and exact tool parameters. If either is missing, changed, mismatched, or unenforceable, it executes **zero** `@azure/mcp`, `az`, ARG, ARM, or other live calls, requires `used: none` (reporting that no capability ran) with redacted/no scope identifiers in `symptom` and `evidence`, and hands back:
   `clarifying_questions: Confirm the exact cloud, tenant, subscription, and resource scope; no live calls were made.`
   (`#290` remains instruction-only at the worker; `#298` is not verified IAM isolation.)

---

## 5. Six Sovereign Architecture Pillars

### Pillar 1: Jurisdiction, Cloud Environment & Data Residency (`L1`–`L3`)

* **Distinguish cloud environment from regional residency:**
  * `AzurePublic` with regional residency + Sovereign Landing Zone policy controls + EU Data Boundary (when applicable).
  * `AzureUSGovernment` (`AzureUSGovernment` cloud endpoints, FedRAMP High / DoD SRG / CJIS isolation, US-person operational boundary).
  * `AzureChina21Vianet` (`AzureChinaCloud` operated by 21Vianet under Chinese regulatory jurisdiction, physically and logically separate identity/billing/endpoints).
  * `SovereignPartnerOrDisconnected` (national partner clouds under local legal operation or fully disconnected Azure Local).
* **Never hardcode regional SKU or service parity tables.** Cloud parity and regional availability change continuously; `researcher` verifies current availability on Microsoft Learn during each turn (`[sovereign-cloud-platform-options.md](sovereign-cloud-platform-options.md)` Section 1).
* **Non-regional and cross-region spillover controls:** Audit global/non-regional services (DNS, CDN/Front Door, global traffic routing, Entra directory metadata, Defender/Sentinel global connectors, preview AI endpoints) and document explicit allow/deny dispositions in `sovereignContext.dataResidencyAndBoundary`.
* **Distinguish ARM posture from runtime processing, support, log residency, and legal authority:**
  * ARM policy compliance state (`Microsoft.PolicyInsights`) proves resource configuration posture, **not** runtime data-in-use encryption, support-plane residency, or legal adequacy; legal/regulatory interpretation hands back to customer legal/privacy counsel.
  * Policy assignment and Sovereign Control Panel (`SCP`, `W6` — `Azure/sovereign-control-panel-preview@48ff76399302eecba9ea09a2d4419d7713595397`) writes (including `enforcementMode: 'DoNotEnforce'` exemptions, regional view metadata such as Sweden Central, and mutating `bicep/register-scopes.ps1`, `create-policy-assignments.ps1`, `bicep/2026-10-31-preview/main.bicep`, or ARM `PUT` operations, which are not authorized and must never be copied or run while only read-only `arg-queries/` and API reference text are consulted) require recorded approved-date, named owner, expiry, and point-of-use recheck; expired or unowned exemptions are treated as non-compliant posture, not proof.
* **Single-region vs. paired-region DR:** When a jurisdiction forbids cross-border paired-region replication (for example when the default Azure region pair crosses a national border), `azure-architect`, `architect`, and `risk-manager` document Availability Zone (`Zone 1/2/3`) resilience, region-locked backup (`ZRS`/`LRS` instead of cross-border `GRS`), and the residual regional-outage risk in `docs/risks/`.

### Pillar 2: Sovereign Landing Zones (`platform/slz` vs. Legacy SLZ)

* **Greenfield standard — Azure Landing Zones with built-in sovereignty (`platform/slz` + AVM):**
  * Starting September 2025, standalone legacy `Azure/sovereign-landing-zone` (`W7` / `R06`, `778c5df2aee5e398e1e4a752befd06b8c5cc613d`, where `README.md` announces H1 2026 archival while GitHub REST metadata still reports `archived: false` as a dated conflict) is superseded by **Azure Landing Zones (`platform/slz`)** in `Azure/Azure-Landing-Zones-Library` (`W8`, `948c9a88b2d3089a7f93c4cd096ce9236ed32098`) and **Azure Verified Modules (`avm/ptn/alz/*`)** governed by `Azure/Azure-Verified-Modules` (`W9`, `741327654fae0071b1c17c13137cf1d4a190c44d`, official AVM index, specifications, and `docs/content/help-support/telemetry.md` guidance rather than a single Bicep registry repository), `Azure/alz-bicep-accelerator` (`W12`, `67bf96e74d75b149136ebf144d8f56b729954c0f`, `examples/slz/`), and `Azure/terraform-azurerm-avm-ptn-alz` (`W13`, `f54efbeefa1cc7c8a4cb5cf28b44635c069a6b43`).
  * `Azure/cloud-for-sovereignty-policy-portfolio` (`W3`, `abe29a8dd2ddf3792d941248096cf611a10c1bd2`, `README.md`, `cloud-for-sovereignty/NIS2 (Preview)/README.md`, `cloud-for-sovereignty/ARMTemplates/Network_and_Information_Security_Directive_2.json`) serves as a policy/framework mapping reference with preview entries kept opt-in/deferred and its moving `refs/heads/main` `nis2-preview` portal deploy link never followed, copied, or executed, while `Azure/cloud-for-sovereignty-quickstarts` (`W4` / `R05`, `c10532e7fd921858f5118858ca84fa8173dfae16`) is rejected for unattended/packaged execution.
  * `platform/slz` extends `platform/alz` (`2026.01.0`) with the `slz` architecture definition (`sovereign_root` above `platform`, `landingzones`, `sandbox`, `decommissioned`, plus `confidential_corp` and `confidential_online` under `landingzones`).
  * Core policy assignments at `sovereign_root` and confidential archetypes enforce allowed locations, confidential compute (`ConfidentialVM` / confidential node pools), CMK encryption at rest, no public IP / private link enforcement, and sovereign baseline compliance (`Sovereign Baseline` global and EU Data Boundary initiatives).
* **Brownfield legacy SLZ migration path:**
  * When a repository contains legacy `Azure/sovereign-landing-zone` (`W7` / `R06`, `orchestration/`, `modules/`, AzOps custom scripts) or `Azure/cloud-for-sovereignty-policy-portfolio` (`W3`) custom policy definitions/assignments, treat legacy SLZ artifacts as brownfield migration inputs and `W3` as a policy-mapping reference.
  * `azure-architect` and `iac-author` map existing management groups, custom policy definitions, and parameters onto `platform/slz` archetypes (`sovereign_root`, `confidential_corp`, `confidential_online`) and `avm/ptn/alz/*` modules without mutating live management-group hierarchies outside the Impactful-Action Gate.

### Pillar 3: Confidential Computing, Hardware Attestation & Key Custody (`L2`)

* **Confidential compute selection:**
  * **Confidential VMs (`CVMs`):** AMD SEV-SNP (`DCasv5`/`ECasv5`, `DCadsv5`/`ECadsv5`, `DCasv6`/`ECasv6`) or Intel TDX (`DCesv5`/`ECesv5`, `DCedsv5`/`ECedsv5`) with `securityType: 'ConfidentialVM'`, vTPM, Secure Boot, and confidential OS disk encryption (`DiskWithVMGuestState`).
  * **Confidential GPU VMs:** `NCCadsH100v5` (NVIDIA H100 Tensor Core with AMD SEV-SNP confidential VM isolation) when confidential AI/ML acceleration is required and verified available in the target sovereign region.
  * **Confidential Containers:** AKS confidential node pools (`ConfidentialVM` agent pools) or Kata Confidential Containers (`kata-cc` isolated pods with hardware TEE per pod) and Confidential Containers on Azure Container Apps where supported.
* **Attestation & Secure Key Release (`MAA` + `SKR`):**
  * Pair hardware TEEs with Microsoft Azure Attestation (`Microsoft.Attestation/attestationProviders`) and Key Vault / Managed HSM **Secure Key Release (`SKR`)** policies so cryptographic keys are released only to enclaves whose hardware attestation report matches the approved `x-ms-isolation-tee` / `x-ms-sevsnpvm-*` claims.
* **Key custody hierarchy (`security` + `privacy` policy ownership; `azure-architect` + `iac-author` topology/IaC ownership):**
  * **Platform-Managed Keys (`PMK`):** Refused for `L2`/`L3` sovereign workloads.
  * **Customer-Managed Keys (`CMK` in Key Vault Premium):** HSM-backed keys (`RSA-HSM` / `EC-HSM`) in multi-tenant FIPS 140-3 Level 3 HSMs; baseline for `L1` and standard `L2`.
  * **Azure Key Vault Managed HSM:** Single-tenant, customer-controlled FIPS 140-3 Level 3 HSM cluster with customer-owned Security Domain quorum (`>= 3` quorum keys held offline by customer custodians) and SKR support; required for strict `L2` hardware key isolation.
  * **External Key Management (`EKM` / `HYOK`) & Double Key Encryption (`M365 DKE`):** Customer holds keys in an on-premises or third-party HSM outside Azure (`EKM`) or pairs an Azure RMS key with a customer-hosted DKE key service (`M365 DKE`) for ultra-sensitive Microsoft 365 / Purview content. `architect`, `security`, `privacy`, and `risk-manager` document the latency, PaaS feature restrictions, and customer key-loss/availability blast radius before adoption.

### Pillar 4: Sovereign Operations, Zero-Standing-Access & 4-Plane Telemetry Governance

* **Zero-standing operator access:**
  * Enforce **Customer Lockbox for Microsoft Azure** (`Microsoft.CustomerLockbox`) so Microsoft support engineers cannot access customer data or control-plane content without explicit customer workflow approval.
  * Enforce **Microsoft Entra Privileged Identity Management (`PIM`)** with time-bound JIT activation, MFA/Conditional Access step-up, approval workflows, and zero permanent `Owner` / `Contributor` / `Key Vault Crypto Officer` assignments.
* **Four-plane telemetry governance (`privacy`, `security`, `azure-architect`, and `observability` when present):**

| Telemetry Plane | Scope | Sovereign Governance Requirement |
|---|---|---|
| **1. Control Plane** | Azure Activity Logs, Azure Policy compliance state, Resource Graph change history, Entra audit/sign-in logs | Route exclusively to region-locked Log Analytics / Storage within `sovereignContext.dataResidencyAndBoundary`; enforce CMK/Managed HSM encryption and immutable retention where required |
| **2. Data Plane** | Key Vault / Managed HSM audit logs, Storage/SQL/Cosmos data-access logs, NSG flow logs / VNet flow logs, Azure Firewall logs | Keep inside the sovereign landing zone's regional sink; never forward raw payloads to cross-border SIEM/SaaS collectors |
| **3. Operator Access Plane** | Customer Lockbox requests/decisions, PIM activation audit trails, Azure Support ticket metadata, break-glass account alerts | Require dual-custodian alerting and audit retention; never copy support-ticket attachments or Lockbox content into repository artifacts (`C-SEC-2`) |
| **4. Workload & Agent Telemetry Plane** | Application OpenTelemetry traces, metrics, logs, AI prompt/completion diagnostics, and IaC deployment telemetry (`pid-*` / AVM `enableTelemetry`) | Redact PII/secrets at source (`privacy` + `observability`); disable cross-border application insights/exporter endpoints; set `enableTelemetry: false` on root and nested AVM modules when strict telemetry suppression is required; for Sovereign AI, disable prompt/completion content logging unless stored in a customer-owned regional CMK workspace |

### Pillar 5: Disconnected, Hybrid & Air-Gapped Operations (`L3`)

* **Azure Local (`Microsoft.AzureStackHCI`) & Azure Arc connectivity spectrum:**
  * **Connected Hybrid:** Azure Local / Arc-enabled servers and Kubernetes (`AKS enabled by Azure Arc`) with continuous outbound HTTPS (`443`) to regional Azure Arc control-plane endpoints via Private Link / ExpressRoute / proxy.
  * **Semi-Connected / Intermittent:** Periodic metadata/policy sync window (check-in intervals governed by Azure Local / Arc support windows); local workloads continue operating during link loss, with drift and certificate-renewal windows tracked in `docs/risks/`.
  * **Fully Disconnected / Air-Gapped (`L3`):** Azure Local with the **disconnected control plane appliance** (local management portal/CLI, local Active Directory / PKI certificate authority, local key store, offline update/OS image import bundle, and local observability sink). Cloud-dependent Arc extensions, cloud-managed Defender cloud-sync, and cloud-hosted Key Vault SKR are **refused** in air-gapped mode unless a verified local equivalent is documented.
* **Sibling pack boundary:** Standard connected Azure Local readiness (`azure-local` and preview `azure-local-multi-rack`) lives in the `azure-cloud` pack (`[azure-cloud-platform-options.md](azure-cloud-platform-options.md)`). When `sovereign-cloud` is active, it adds the `L3` disconnected control-plane, local PKI/identity, offline patch/bundle lifecycle, and sovereign residency/key-custody constraints on top of (or independently of) `azure-cloud`.

### Pillar 6: Sovereign AI & Regulated Model Boundaries

* **Deployment type & residency enforcement (`Standard Regional` vs. `Global Standard` / `DataZone`):**
  * Under strict single-country or sovereign-region mandates, **refuse `GlobalStandard` and multi-country `DataZoneStandard` / `DataZoneProvisionedManaged` deployments** whenever cross-border inference routing violates `sovereignContext.dataResidencyAndBoundary`. Require **`Standard` (Regional)** or **`ProvisionedManaged` (Regional PTU)** deployments pinned to approved sovereign regions (`[sovereign-cloud-platform-options.md](sovereign-cloud-platform-options.md)` Section 6).
  * Where EU Data Boundary compliance permits EU-wide processing without single-country pinning, `DataZoneStandard` / `DataZoneProvisionedManaged` (`EU`) may be evaluated only if `privacy` and `security` record explicit EU-wide processor approval in `.copilot-tracking/privacy/` and `.copilot-tracking/security/`.
* **Network, key, and content-safety isolation:**
  * Enforce `publicNetworkAccess: 'Disabled'`, Private Endpoints (`privatelink.openai.azure.com` / `privatelink.services.ai.azure.com`), Managed Identity authentication (`disableLocalAuth: true`), CMK / Managed HSM encryption for model fine-tuning/assistants/threads/search indexes, and verified regional abuse-monitoring/human-review exemption or enterprise boundary controls.
  * Treat `Azure/SAIL` (`W5`, `4f2886971b9e80eacf5afe3e5ace5bc5ca6bb522`, `README.md`, `infra/DEPLOYMENT.md`, `infra/deploy.ps1`, `infra/foundry-basic.bicep`, `infra/modules/aml-workspace.bicep`, `infra/modules/dependent/storage.bicep`, `aml/deployment/deployment-vllm.yml`, `aml/deployment/env/Dockerfile-vLLM`) strictly as a Sovereign AI architecture reference (not the ALZ library): never copy or run `infra/deploy.ps1` or preview APIs, and never treat its sample `AllowInternetOutbound` AML setting or `Microsoft.Storage`-managed storage keys as satisfying `L2`/`L3` private-only or CMK requirements.
* **Composition with `foundry` and `ai-infra`:**
  * When `sovereign-cloud` composes with `foundry` or `ai-infra`, `sovereign-cloud` governs the jurisdictional residency, `platform/slz` `confidential_online` / `confidential_corp` archetype placement, CMK/Managed HSM/SKR key custody, and cross-border spillover refusal, while `foundry` (`[foundry-blueprint.md](foundry-blueprint.md)`) and `ai-infra` (`[ai-infra-blueprint.md](ai-infra-blueprint.md)`) govern agent/gateway/GPU/HPC implementation inside that boundary.

---

## 6. Sovereign FinOps & TCO Handoff Contract (`cost-manager`)

`cost-manager` (`Squad Cost Manager`) owns the sovereign cost-delta and TCO analysis across Track A and Track B (`CC-R2-01`, `CC-R2-03`):

1. **Sovereignty filter before `CO:05` comparison, single currency, and zero static rates:** Filter out options that fail `sovereignContext` residency, attestation, key-custody, or connectivity requirements **before** `CO:05` cost ranking. Use a single currency and dated exact operator/contract basis (never extrapolate commercial rates to national/partner clouds or embed static currency figures, hourly or monthly SKU rates, or regional multipliers). Delegate all live price queries (`https://prices.azure.com/api/retail/prices`) to `researcher`.
2. **Dual-phase TCO without double counting or mixing AI spend:** Separate **Phase 1 (transition, qualification, dual-run migration overlap, and private CI/CD setup)** from **Phase 2 (steady-state sovereign run, Day-2 operations owner, and nested AVM telemetry opt-out verification)** without double-counting overlapping resources or mixing Squad AI token spend with customer Azure workload TCO.
3. **Six mandatory sovereign cost lanes (with low/high sensitivity, fixed floors `CO:02/04/05/06`, outage/DR/quota/retention, named owners, `confirm` on purchase/commitment/budget recommendations, and no binding quote):**
   * **Lane 1 — Confidential compute (`CVM` / `CoCo`):** `DCasv5`/`ECasv5`, `DCesv5`/`ECesv5`, `NCCadsH100v5`, and confidential AKS node pools vs. non-TEE SKUs, plus confidential OS disk encryption and quota constraints.
   * **Lane 2 — Key custody (`Managed HSM` / `EKM` / `M365 DKE`):** Single-tenant Managed HSM cluster fixed pool floor (active + standby regions) vs. Key Vault Premium per-key/per-operation meters vs. external EKM/DKE appliance and custodian operations.
   * **Lane 3 — Operator access (`Customer Lockbox` / `Entra PIM`):** Licensing/governance floor (`CO:02`/`CO:06`) and dual-custodian operational approval overhead.
   * **Lane 4 — Disconnected `Azure Local` (`L3`):** Dedicated physical cluster hardware, local HSM/PKI appliances, air-gap media transfer, and offline operations staffing.
   * **Lane 5 — Private network, 4-plane SIEM & SCP governance:** Azure Firewall Premium, Private Endpoints, Private DNS resolvers, ExpressRoute Private Peering, high-volume 4-plane Log Analytics/Storage immutable retention, and private CI runner infrastructure.
   * **Lane 6 — Strict-region Sovereign AI capacity:** Regional `ProvisionedManaged` (`PTU`) reservation minimums and quota floors (`CO:04`/`CO:05`) vs. Regional `Standard` PAYG meters without cross-border burst.
4. **Verbatim redacted persistence:** Only active, non-declined supported sibling FinOps skills may be consulted; `azure-architect` persists the redacted `cost-manager` return verbatim after a logged dispatch.

---

## 7. Impactful-Action Gate & Anti-Drift Rules

* **Read-only by default; human gate on every impactful action.** No role in `sovereign-cloud` may run `az deployment * create`, `azd up`, `terraform apply`, `bicep publish`, `az policy assignment create/delete`, `az keyvault/HSM` key creation/rotation/purge, Customer Lockbox approval/rejection, PIM activation, or live Azure Local / Arc control-plane mutation without stopping at the Squad Impactful-Action Gate (`skills/squad/references/rules/squad-autopilot.md`) and receiving explicit human approval.
* **No unapproved external installs or hooks.** `sovereign-cloud` v1 registers zero external skills and blocklists form-specific `microsoft/azure-skills` whole-repo and plugin bundles (`R01`–`R03`) and `azure-enterprise-infra-planner` (`R04`) in `references/roster-catalog.md`. Never invoke `npx`, plugin installers, telemetry hooks (`ghcfa-telem`), or unpinned MCP servers.
* **Runtime volatile-fact recheck.** Before finalizing any sovereign HLD/LLD, policy table, or `infra/{track}/{project}` module version, `researcher` re-verifies current `Azure/Azure-Landing-Zones-Library` (`W8`, `platform/slz`), `Azure/Azure-Verified-Modules` (`W9`), `Azure/alz-bicep-accelerator` (`W12`), `Azure/terraform-azurerm-avm-ptn-alz` (`W13`), and regional service parity on Microsoft Learn.
