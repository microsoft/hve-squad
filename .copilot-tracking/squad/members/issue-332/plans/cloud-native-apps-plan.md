<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
<!-- markdownlint-disable-file -->
# RPI Plan: Cloud Native Apps Pack and Blueprint (`cloud-native`)

## Task Metadata

* Task ID: `issue-332`
* Task slug: `cloud-native-apps`
* Plan date: `2026-11-28`

## Executive Summary

### Decision Summary (One-Screen Review for Council and User Validation)

* **Architecture Decision (Profile-or-Pack Discipline):** Adopt **Option A from Research (`F1`, `D1`)** — ship one opt-in **`cloud-native` guidance pack** with **zero new catalog roles** and **zero new external skills registered in v1**. Under the three Profile-or-Pack tests in [squad-src/.github/instructions/squad/squad-roster.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-roster.instructions.md), Cloud Native Apps has no methodology spine of its own (not a profile), composes non-exclusively with any profile (`azure`, `modernization`, `architecture`, `operations`, `compliance`, `default`, `full`) and with sibling packs (`aks`, `azure-functions`, `dotnet`, `azure-cloud`, `foundry`, `ai-infra`), and answers *"what platform layer is it built on?"*. Option B (extending `azure-cloud`) was rejected because it would force application-platform, messaging, polyglot containerization, and IDP scope onto FinOps/ops adopters; Option C (manual blueprint + separate polyglot pack) was rejected because it sacrifices `Packs:` lifecycle tracking, Studio discoverability, and duplicates pack wiring when zero upstream Java/Node/Python modernization skills pass the gate in v1.
* **What Ships In Scope (4 Capability Gaps Closed):**
  1. **App Service & Azure Container Apps (ACA) Day-0/Day-2 Parity:** Hosting decision matrix (`App Service` vs. `ACA` vs. `AKS` vs. `Azure Functions`), ACA workload-profile vs. legacy Consumption-only environments, internal/external VIP vs. app ingress, KEDA scale rules (`minReplicas >= 1` for latency-sensitive or non-wakeable paths; CPU/memory does not scale to zero), Dapr sidecar scoping, immutable ACA revisions & weighted traffic vs. App Service deployment slots (Standard/Premium/Isolated), workload managed identities vs. AKS OIDC Workload ID vs. GitHub OIDC, and Day-2 diagnostic/rollback parity.
  2. **Enterprise APIs & Event-Driven Integration (Beyond AI Gateway):** Azure API Management (OpenAPI lifecycle, versions vs. revisions, products, subscriptions vs. Entra JWT auth, policy inheritance, Classic Developer/Premium internal/external VNet injection vs. Standard v2/Premium v2 outbound VNet integration + inbound Private Link), messaging selection (**Service Bus** brokered commands/locks/DLQ/sessions vs. **Event Grid** discrete notifications vs. **Event Hubs** partitioned streams vs. **Logic Apps** Consumption vs. Standard `workflowapp` single-tenant runtime), idempotency/DLQ/replay gates, and verified Bicep (`br/public:avm/res/...`) + Terraform (`Azure/avm-res-*/azurerm`) AVM LLD mappings across all 8 resource families.
  3. **Polyglot Application Modernization Parity (Java/Spring, Node.js/TypeScript, Python):** Unified read-only assessment and phased delivery contract in `Squad Modernization Planner` (`modernizer`) + `Squad Implementor` (`developer`) with stack-specific rules: **Java/Spring** (JDK/Maven/Gradle matrix, Spring Boot release-note step upgrades, Jakarta EE namespace/property/actuator checks, layered JARs/multi-stage JRE builds, composing with `azure-upgrade` only when `azure-cloud` is active), **Node.js/TypeScript** (supported LTS, lockfile/package-manager integrity, ESM/CJS & `tsconfig` target alignment, native add-on ABI checks, multi-stage TS build without EOL `node:14-alpine`), and **Python** (supported CPython, `pyproject.toml` + locked wheels, WSGI/ASGI server/port binding, Oryx vs. custom non-root container image, gated DB migrations).
  4. **DevOps with GitHub & Platform Engineering (IDP):** Inert golden-path reusable workflow template (`squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml`) and updated [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md), per-environment OIDC + GitHub Deployment Environments promotion (`dev` -> `staging` -> `prod`) of one immutable image digest (`image@sha256:<digest>`), supply-chain/VEX handoff (`supply-chain` -> `vuln-manager` -> human author-of-record -> `release-engineer`), platform-team vs. app-team federation pattern, and **Azure Deployment Environments (ADE) retirement (2027-02-22) migration playbook** (migration-only; no greenfield ADE onboarding).
* **Explicit Non-Goals (Scope Control):** No duplication of `foundry` GenAI/RAG/agent evaluation flows; `azure-aigateway` stays on `foundry` and `ai-infra` (no `cloud-native` reach added, preserving #333 behavior); zero new external skills or `apm.yml` dependencies installed; no live Azure calls or infrastructure provisioned in this repo; all `azure-scaffold` workflows remain inert `.workflow.yml` templates until explicitly scaffolded by a consumer; no behavior delta for squads that do not activate `cloud-native`; no `git commit`, `git push`, or PR creation/merge without explicit human approval at the Impactful-Action Gate.
* **Upstream Skill Gate Verdict (`F2`):** Audited 17 upstream candidate groups at pinned 40-char SHAs (`W2`–`W9`). **Zero new skills admitted in v1.** Record gate-failing candidates in `External Cast Blocklist` in [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md) (`microsoft/github-copilot-modernization@a9c9469d86e9dc078018e8fb391abc7744088078`, `microsoft/modernize-java@b02350dad12888d3064c07c58fd1cc407e0b6f`, `python-appservice-deploy` and `azure-messaging` at `microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270`, and `azure-logic-apps-standard-cli` at `github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`), while documenting excluded/reference-only repos (`Azure/apiops*`, `Azure/deployment-environments`, `docker/skills`, `java-upgrade`, `spring-boot-4-migration`, `javascript-typescript-jest`, `python-pypi-package-builder`, `azure-compute`) in `cloud-native-platform-options.md`.
* **Budget Strategy (`F1` / `C5`):** Scribe `D7-5` cold core is at **82,241 / 82,243 B (2 B headroom)** — design **0 B growth** on `00-index.md` and all Scribe files; `coordinator-runtime.md` (7 B left), `federation-runtime.md` (7 B left), and `squad/SKILL.md` (1 B left) are **off-limits**. Hot files (`squad-roster.instructions.md` **181 B** left, `squad-routing.instructions.md` **170 B** left, `squad-federation.instructions.md` **41 B** left, `squad.prompt.md` **31 B** left, `coordinator-init.md` **578 B** left) use surgical in-place compaction of non-normative prose in `P02-T01`, preserving 100% of `prefill-baseline.json` `MUST`/`NEVER`/`Never`/`Always` sentences and headings. All specialist charters have `>13,000` chars of `PKG-04` (30,000-char) headroom.
* **Deliverable Fan-Out & Role Ownership:** Implement shape is **`deliverable-fan-out`** across eight deliverables (`D01`–`D08`) in `P01`–`P05` owned by `prompt-engineer` (`D01`–`D03`), `developer` (`D04`, `D06`), `technical-writer` (`D05`), `tester` (`D07`), and `scribe` (`D08`), after the 5-role task-fit Council (`architect`, `security`, `cost-manager`, `supply-chain`, `challenger`) and user validation.
* **Open Questions Resolved with Proposed Defaults (User Can Override Before `P01`):**
  * **D1 (Pack slug & seeded `Adds` roles):** Default to `cloud-native` seeding the 10 built-in roles `architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager` *(Override option: 7-role core omitting `security, supply-chain, vuln-manager`)*.
  * **D2 (`release-engineer` offering & zero-skill v1 preflight):** Default to keeping `release-engineer` (`GitHub Actions Expert`, opt-in external Primary) offered on-demand via standard opt-in role escalation rather than hard-coding it in `Adds (roles)` (so `cloud-native` Init/expansion and `pack-lifecycle` never fail when the external agent is uninstalled), and registering **0 external skills** (`hasPreview: false`) in v1.
  * **D3 (Reference Azure tiers, regions, and GitHub protections in examples/templates):** Default to `<PLACEHOLDER>` tokens with zero hard-coded SKU/region/price matrices; target ACA Workload Profiles, App Service Standard/Premium slots + Private Endpoints, APIM Standard v2/Premium v2 VNet integration + Private Link (distinguishing Classic internal/external VNet injection), Service Bus/Event Grid/Event Hubs + Logic Apps Standard (`workflowapp`), and SHA-pinned GitHub Actions OIDC (`id-token: write` per deploy job) with `dev` -> `staging` -> `prod` Deployment Environments and optional provenance/SBOM attestation.
  * **D4 (Approval ownership in platform-vs-app federation):** Default to platform sub-squad owning reusable workflow contracts, shared AVM network/APIM modules, and Entra OIDC subject guardrails; app sub-squad owning service code, Dockerfiles, app IaC inputs, and revision/slot rollback readiness; human author-of-record owning OpenVEX signoff; and the Squad Impactful-Action Gate governing every live Azure apply.
  * **D5 (ADE retirement 2027-02-22 pointer vs. migration playbook):** Default to including a concise **ADE-to-GitHub+AVM Migration Playbook** (inventory -> extract Bicep/Terraform to `infra/{track}/{project}` -> wire inert reusable OIDC workflow + GitHub Environments -> offboard ADE before Feb 22, 2027) and forbidding greenfield ADE onboarding.

### What You May Not Know

* **`azure-aigateway` is already shared between `foundry` and `ai-infra` (`#333`):** Removing `ai-infra` from `azure-aigateway` would break `#333`. `cloud-native` preserves `foundry` and `ai-infra` reach untouched, adds zero `azure-aigateway` reach of its own, and covers enterprise non-AI APIM governance, products, policies, and VNet/Private Link topology in `cloud-native-blueprint.md`.
* **Zero-skill registered packs work natively in `SquadCoordinator.psm1` (`F1` / `C4`):** `Get-SquadPackResourceInventory` and `Assert-SquadPackResourceDecisions` already return an empty inventory (`@()`) and `[ordered]@{}` when a registered pack has zero rows in `Registered Pack Skills` (the same code path used by `aws`), so `cloud-native` triggers zero spurious install prompts while still participating in `Packs:` provenance, roster expansion/removal, Studio cards, and `pack-lifecycle`.
* **Windows local Tier 0 caveats (`GATE-50` and `ScribeInitConvergence` CRLF):** On Windows, `GATE-50` in [tests/tier0/Performance.Tests.ps1](../../../../../tests/tier0/Performance.Tests.ps1) (WSL bash path handling) and one CRLF byte-length check in `ScribeInitConvergence.Tests.ps1` are known local-only OS differences while Linux CI is green; all other Tier 0 shards, `Get-SquadContractByteCount`, `PackRegistry.Tests.ps1`, `Packaging.Tests.ps1`, and `npm run docs:test` pass locally on Windows.

### Acceptance-Criteria Traceability Matrix

| Issue #332 Acceptance Criterion | Phases & Tasks | Deliverables & Owning Roles | Requirements | Verification Commands |
|---|---|---|---|---|
| **AC-1:** Architecture decision documented under Profile-or-Pack rules defining howACA/App Service, APIs & integration, polyglot modernization, and platform engineering compose with `azure`, `aks`, `azure-functions`, `dotnet`, `azure-cloud`, `foundry`, and `ai-infra` without duplicating roles or breaking existing packs | `P01-T01`, `P01-T02`, `P02-T01`, `P02-T02`, `P04-T01` | `D01`, `D02` (`prompt-engineer`); `D05` (`technical-writer`) | `FR-001`, `FR-002`, `NFR-001` | `Invoke-Pester -Path ./tests/tier0/PackRegistry.Tests.ps1,./tests/tier0/HotFileBudget.Tests.ps1 -Output Detailed` |
| **AC-2:** Candidate official upstream skills (ACA, App Service, APIM/integration, Java/Node/Python modernization, platform engineering/ADE) evaluated via External Cast Verification Gate at pinned SHAs; zero new v1 skills admitted (`opt-in` existing skills preserved) and rejected/superseded candidates recorded in `External Cast Blocklist` | `P01-T02`, `P02-T02`, `P04-T02` | `D01`, `D02` (`prompt-engineer`); `D06` (`developer`) | `FR-003`, `FR-004`, `NFR-004` | `Invoke-Pester -Path ./tests/tier0/PackRegistry.Tests.ps1 -Output Detailed` |
| **AC-3:** Compute-selection and architecture guidance covers App Service, ACA, AKS, and Serverless tradeoffs, microservices/event-driven integration (APIM, Service Bus, Event Grid, Event Hubs, Logic Apps), polyglot modernization (Java/Spring, Node/TS, Python), and verified Bicep/Terraform AVM LLD mappings | `P01-T01`, `P01-T02`, `P02-T03` | `D01`, `D03` (`prompt-engineer`) | `FR-005`, `FR-006`, `FR-007`, `FR-008`, `NFR-003` | `Invoke-Pester -Path ./tests/tier0/Packaging.Tests.ps1,./tests/tier0/PackRegistry.Tests.ps1 -Output Detailed` |
| **AC-4:** Platform engineering templates/guidance extend `azure-scaffold` and `release-engineer` workflows (golden-path reusable workflows, OIDC environment promotion, supply-chain/SBOM/VEX handoffs, ADE 2027-02-22 migration, and platform-vs-app federation) while keeping all templates inert until explicitly scaffolded | `P01-T01`, `P01-T03`, `P02-T03`, `P04-T02` | `D01`, `D03` (`prompt-engineer`); `D06` (`developer`) | `FR-009`, `FR-010` | `Invoke-Pester -Path ./tests/tier0/PackRegistry.Tests.ps1,./tests/tier0/Packaging.Tests.ps1 -Output Detailed` |
| **AC-5:** Pack discovery, roster seeding, routing, preflight/installer zero-skill wiring, plugin build, Studio catalog, and bilingual EN/FR documentation (`docs/usage.html`, `docs/fr/usage.html` `#cloud-native-setup`) updated together | `P02-T01`, `P02-T02`, `P03-T01`, `P03-T02`, `P04-T01` | `D02` (`prompt-engineer`); `D04` (`developer`); `D05` (`technical-writer`) | `FR-011`, `FR-012`, `NFR-005` | `npm run docs:build && npm run docs:test && node --test tests/tier0/squad-studio/studio.test.mjs` |
| **AC-6:** Existing squads that do not activate `cloud-native` keep their current behavior unchanged, and all Tier 0 / Tier 1 conformance, hot-file budget, packaging, and documentation checks pass | `P04-T02`, `P04-T03`, `P05-T01` | `D06` (`developer`); `D07` (`tester`) | `FR-013`, `NFR-001`–`NFR-006` | `$env:TIER0_BASE_SHA=(git rev-parse origin/main); ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Shard Contracts` + `./tests/tier1/Invoke-Tier1LiveRun.ps1 -SourceRoot . -Scenario pack-lifecycle -Pack cloud-native -ProvisionOnly` |

## Phase Checklist

### After

```mermaid
flowchart LR
    accTitle: After: opt-in cloud-native pack connects entrypoints, roster rules, cold guidance, inert scaffold templates, docs, and tests
    accDescr: Prompt, CLI, and Studio entrypoints route cloud-native selection through roster and catalog tables to cold blueprint and platform-options references, specialist charters, and inert azure-scaffold workflow templates, verified by bilingual docs and Tier 0 and Tier 1 suites.
    subgraph entry["`<code>squad-src/ entrypoints & Studio</code>`"]
        prompt["`**<code>squad.prompt.md & coordinator-init.md</code>**
        exposes cloud-native pack option
        changed · P02`"]
        studio["`**<code>Build-SquadPlugin.ps1 & catalog.mjs</code>**
        bundles cloud-native in plugin and Studio
        changed · P03`"]
    end
    subgraph rules["`<code>squad-src/ instructions & catalog</code>`"]
        roster["`**<code>squad-roster, routing & federation</code>**
        seeds 10 roles and routes cloud-native
        changed · P02`"]
        catalog["`**<code>profiles-and-packs & roster-catalog</code>**
        registers zero-skill pack and blocklist
        changed · P02`"]
    end
    subgraph refs["`<code>squad-src/ references, charters & scaffold</code>`"]
        cnRefs["`**<code>cloud-native-blueprint & platform-options</code>**
        4-pillar contract, AVM map, ADE migration
        new · P01`"]
        scaffold["`**<code>azure-scaffold SKILL & reusable workflow</code>**
        inert OIDC digest-promotion template
        changed · P01`"]
        charters["`**<code>8 squad-*.agent.md charters</code>**
        wires pack guidance and read-only bounds
        changed · P02`"]
    end
    subgraph verify["`<code>docs/ & tests/</code>`"]
        docs["`**<code>docs/usage.html & docs/fr/usage.html</code>**
        documents #cloud-native-setup bilingually
        changed · P04`"]
        suites["`**<code>Tier 0, Tier 1 & behavior contract</code>**
        verifies zero-skill pack and budgets
        changed · P04, P05`"]
    end
    prompt -->|selects pack in| roster
    studio -->|generates and lists| roster
    roster -->|resolves pack via| catalog
    catalog -->|links cold guidance in| cnRefs
    roster -->|scopes pack guidance to| charters
    charters -->|reads contracts from| cnRefs
    charters -->|scaffolds templates from| scaffold
    docs -.->|documents| catalog
    suites -.->|validates| roster
    suites -.->|validates| cnRefs
    classDef new stroke-dasharray: 6 4,stroke-width:2px
    classDef changed stroke-width:3px
    class cnRefs new
    class prompt,studio,roster,catalog,scaffold,charters,docs,suites changed
```

Key: arrows point from a part to what it uses; dotted arrows, tests and docs; dashed border, new; thick border, changed; each tag names the phases that make the change.

`squad.prompt.md`, `coordinator-init.md`, `Build-SquadPlugin.ps1`, and Studio `catalog.mjs` expose the opt-in `cloud-native` pack (`P02`, `P03`), which resolves through `squad-roster.instructions.md`, `profiles-and-packs.md`, and `roster-catalog.md` (`P02`) to the new cold `cloud-native-blueprint.md` and `cloud-native-platform-options.md` references plus the inert `azure-scaffold` reusable CI/CD workflow template (`P01`) and eight specialist charters (`P02`). Bilingual `docs/usage.html` and `docs/fr/usage.html` plus Tier 0/Tier 1 suites and the final `Squad Reviewer` pass (`P04`, `P05`) validate the pack end to end.

<!-- rpi:phase id=P01 -->
### [ ] P01: Author Cold Cloud-Native Blueprint, Platform-Options Reference, and Inert Scaffold Templates

Goals:
* Establish the cold-path architecture, compute/integration decision trees, verified AVM LLD mappings, polyglot modernization contracts, IDP/OIDC/supply-chain/ADE-migration playbooks, upstream skill gate dispositions, and inert reusable GitHub Actions workflow template (`D01`, owned by `prompt-engineer`) with zero impact on hot-file or Scribe `D7-5` budgets.

Dependencies:
* None (executes after Council review and user confirmation of `D1`–`D5`).

Changes in the map: adds `cloud-native-blueprint.md` and `cloud-native-platform-options.md` under `squad-src/.github/skills/squad/references/` and updates `squad-src/.github/skills/azure-scaffold/SKILL.md` with new inert `squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml`.

<!-- rpi:task id=P01-T01 -->
#### [ ] P01-T01: Author `cloud-native-blueprint.md` covering the 4 Cloud Native pillars, AVM LLD table, polyglot modernization contract, IDP/ADE migration, and advisory vs. deploy closure

Goals:
* Create `squad-src/.github/skills/squad/references/cloud-native-blueprint.md` defining how `cloud-native` squads design, modernize, govern, and hand off App Service / Container Apps, enterprise APIM & async integration, Java/Node/Python modernization, and GitHub Actions platform engineering across both advisory-only and implementation/gated-deploy engagements.

Requirements:
* `FR-001`, `FR-005`, `FR-006`, `FR-007`, `FR-008`, `FR-009`, `FR-010`, `NFR-001`, `NFR-002`, `NFR-003`, `NFR-004`
* Research `F1`, `F3`, `F4`, `F5`, `D1`, `D2`, `D3`: ship cold under `squad-src/.github/skills/squad/references/cloud-native-blueprint.md` with Microsoft MIT frontmatter and header; never link from `00-index.md` (`D7-5` has 2 B headroom).
* Include the mandatory **4-Pillar Delivery Contract** and **Runtime Evidence & Compatibility Contract**:
  1. *Pillar 1 — Compute Selection & App Service / ACA Day-0/Day-2 Parity (`azure-architect`, `architect`, `cost-manager`, `azure-diagnose`, `asbuilt-author`):*
     * Explicit decision matrix across **Azure App Service** (managed web/API runtime, code or single/compose container, deployment slots on Standard/Premium/Isolated, outbound VNet integration vs. inbound Private Endpoints, slot warm-up/swap/rollback checks), **Azure Container Apps (ACA)** (managed microservices and jobs, **Workload Profiles** environments hosting Consumption + Dedicated profiles vs. legacy Consumption-only environments, environment external/internal VIP separated from app external/internal ingress, KEDA HTTP/TCP/custom scaler rules with `minReplicas >= 1` for latency-sensitive or non-wakeable paths since CPU/memory cannot scale to zero, optional Dapr sidecars scoped by app ID/components, immutable revisions with single-revision vs. multi-revision weighted traffic splitting), **Azure Kubernetes Service (`aks` pack)** (when direct Kubernetes API, custom controllers, CNI/network policy, or node/GPU scheduling control justifies cluster operator overhead), and **Azure Functions (`azure-functions` pack)** (trigger/binding-driven event compute on Flex Consumption, Premium, Dedicated, or Functions on ACA).
     * Identity separation: workload-managed identities (`SystemAssigned` / `UserAssigned` with least-privilege RBAC for ACR pulls, Key Vault, and messaging/data backends) vs. AKS pod OIDC Workload Identity vs. GitHub Actions-to-Entra OIDC CI federation.
     * Day-2 evidence and rollback parity: ACA revision health, replica probes, KEDA scaler backlog/auth, ACR image-pull identity, Dapr component health, and App Service slot warm-up/swap diagnostics via `azure-diagnose` (composing with `azure-diagnostics` when `azure-cloud` is active); rollback to a verified ACA revision or App Service slot stays strictly behind `deployer` and the Impactful-Action Gate.
  2. *Pillar 2 — Enterprise APIs & Event-Driven Integration (`azure-architect`, `security`, `architect`, `iac-author`):*
     * **Enterprise APIM (Beyond AI Gateway):** OpenAPI contract ownership, API versions vs. revisions, products and subscriptions vs. Microsoft Entra ID OAuth2/JWT validation, policy scopes (`global`, `product`, `api`, `operation`), rate-limiting/throttling, backend managed identity, and tier-specific private networking: **Classic Developer/Premium external vs. internal VNet injection** (noting Developer is non-production) vs. **Standard v2 / Premium v2 outbound VNet integration + inbound Private Link**, explicitly validating DNS, portal/management plane, and regional tier support. Keep GenAI token/semantic-cache/model-routing policies on `azure-aigateway` (`foundry` / `ai-infra`).
     * **Async Messaging & Workflow Selection:** **Service Bus** (queues/topics for brokered commands, competing consumers, peek-lock, dead-letter queues, sessions for ordered delivery, transactions/duplicate detection), **Event Grid** (discrete event notifications and reactive pub/sub fan-out without ordering guarantees), **Event Hubs** (high-throughput partitioned event streams, consumer groups, checkpoints, retention/replay), and **Logic Apps** (**Consumption** multitenant single-workflow `Microsoft.Logic/workflows` vs. **Standard** single-tenant multi-workflow `Microsoft.Web/sites` `kind: functionapp,workflowapp` with stateful/stateless workflows, App Service/Workflow Service plan, Storage dependency, outbound VNet integration, and inbound Private Endpoints). Mandate idempotency, retry/backoff, and DLQ re-drive/replay designs (no messaging service guarantees end-to-end exactly-once business effects alone, and live DLQ replay/remediation is gated).
     * **Verified 8-Resource AVM LLD Mapping Table (`F3` / `W15`–`W16`):**
       * ACA Managed Environment: Bicep `br/public:avm/res/app/managed-environment:<tag>` | Terraform `Azure/avm-res-app-managedenvironment/azurerm`
       * ACA Container App: Bicep `br/public:avm/res/app/container-app:<tag>` | Terraform `Azure/avm-res-app-containerapp/azurerm`
       * ACA Job: Bicep `br/public:avm/res/app/job:<tag>` | Terraform verify at point of use (`portfolio_gaps` fallback if absent)
       * App Service Plan: Bicep `br/public:avm/res/web/serverfarm:<tag>` | Terraform `Azure/avm-res-web-serverfarm/azurerm`
       * App Service / Logic Apps Standard Site: Bicep `br/public:avm/res/web/site:<tag>` | Terraform `Azure/avm-res-web-site/azurerm` (validate `workflowapp` kind & storage settings for Logic Apps Standard)
       * API Management: Bicep `br/public:avm/res/api-management/service:<tag>` | Terraform `Azure/avm-res-apimanagement-service/azurerm`
       * Service Bus Namespace: Bicep `br/public:avm/res/service-bus/namespace:<tag>` | Terraform `Azure/avm-res-servicebus-namespace/azurerm`
       * Event Grid Topic / Namespace: Bicep `br/public:avm/res/event-grid/topic:<tag>` and `br/public:avm/res/event-grid/namespace:<tag>` | Terraform `Azure/avm-res-eventgrid-topic/azurerm` (verify namespace module at point of use)
       * Event Hubs Namespace: Bicep `br/public:avm/res/event-hub/namespace:<tag>` | Terraform `Azure/avm-res-eventhub-namespace/azurerm`
       * Logic Apps Consumption Workflow: Bicep `br/public:avm/res/logic/workflow:<tag>` | Terraform `Azure/avm-res-logic-workflow/azurerm`
  3. *Pillar 3 — Multi-Language Application Modernization & Containerization Parity (`modernizer`, `developer`, `security`, `supply-chain`, `vuln-manager`, `tester`):*
     * Unified read-only assessment contract for `Squad Modernization Planner` (`modernizer`, writing under `.copilot-tracking/plans/`) and phased execution contract for `Squad Implementor` (`developer`, writing under `.copilot-tracking/changes/`), keeping hosting migration distinct from in-stack framework upgrades and `re-platform` cross-stack rewrites:
       * **Java / Spring:** JDK LTS + Maven/Gradle wrapper/plugin compatibility matrix, incremental Spring Boot major/minor upgrade sequencing from official release notes, Jakarta EE (`jakarta.*`) namespace/property/actuator/Micrometer/serializer verification, layered JAR / Cloud Native Buildpacks or multi-stage JRE container builds, and optional composition with `azure-upgrade` (when `azure-cloud` is active) strictly for legacy `com.microsoft.azure.*` -> `com.azure.*` SDK migration.
       * **Node.js / TypeScript:** Active Node.js LTS selection compatible with target ACA/App Service runtime (forbidding EOL base images such as `node:14-alpine` found in legacy upstream samples), lockfile (`package-lock.json` / `pnpm-lock.yaml` / `yarn.lock`) deterministic installs (`npm ci`), ESM/CJS & `tsconfig.json` module/target resolution, native C++ add-on (`node-gyp`) glibc vs. musl/Alpine ABI checks, and multi-stage builds compiling TypeScript in builder stage and shipping production dependencies only.
       * **Python:** Supported CPython version + base OS/ABI selection, `pyproject.toml` + locked dependency hashes/wheels, multi-stage wheel builder for native C extensions, explicit WSGI/ASGI production server (`gunicorn`/`uvicorn`) port/worker/signal configuration, distinguishing Linux App Service Oryx source builds from custom container images, and keeping database schema migrations as separate gated steps.
       * **Shared Container & Runtime Readiness Baseline:** Non-root user (`USER`), `.dockerignore` minimal build context, explicit `EXPOSE`/port binding, `/healthz` + `/readyz` liveness/readiness probes, `SIGTERM` graceful shutdown drainage, passwordless `DefaultAzureCredential` / `ManagedIdentityCredential` configuration, SBOM/digest capture, and reversible cutover plan.
  4. *Pillar 4 — DevOps with GitHub, Supply-Chain Hardening & Platform Engineering / ADE Migration (`azure-architect`, `iac-author`, `supply-chain`, `vuln-manager`, `release-engineer`, `deployer`):*
     * **Golden-Path Reusable CI/CD & Digest Promotion:** Build and scan once, generate SBOM + provenance attestation (`actions/attest-build-provenance`, `actions/attest-sbom` when entitled), and promote the **exact immutable image digest (`@sha256:<digest>`)** across `dev` -> `staging` -> `prod` GitHub Deployment Environments using per-environment Microsoft Entra OIDC (`id-token: write` scoped to the executing job, SHA-pinned actions, `persist-credentials: false`, verifying `sub` and `job_workflow_ref` claims).
     * **Supply-Chain & VEX Handoff Chain:** `supply-chain` (`SSSC Planner`) defines SLSA/Scorecard/Sigstore/SBOM controls (`.copilot-tracking/sssc-plans/`); `vuln-manager` (`Squad Vulnerability Manager`) triages CVEs against the image/SBOM and drafts OpenVEX statements (`.copilot-tracking/security/vex/`, keeping unresolved reachability at `under_investigation`) for **human author-of-record merge**; `release-engineer` (`GitHub Actions Expert`, when opted in) wires the verified digest + VEX gate into `.github/workflows/`; `deployer` executes Azure dry-run (`what-if`/`plan`) and stops at the Squad Impactful-Action Gate before live apply.
     * **Platform-Team vs. App-Team Federation Pattern:** Defines how a platform sub-squad (`members/platform`, owning reusable workflows, shared AVM landing-zone/APIM/network modules, OIDC guardrails) and app sub-squads (`members/<app>`, owning service code, Dockerfiles, app `infra/{track}/{project}` parameters, revision/slot rollback readiness) coordinate through read-only artifact handoffs without sharing write authority.
     * **ADE Retirement (February 22, 2027) Migration Playbook:** Explicitly states that Azure Deployment Environments (ADE) retires on **February 22, 2027** (`W17`); forbids greenfield ADE onboarding and provides a 4-step migration path for existing ADE estates: (1) inventory Dev Center projects, catalogs, environment definitions (`environment.yaml`), and managed identities; (2) extract Bicep/Terraform templates into `infra/{track}/{project}` AVM modules; (3) replace ADE environment creation/teardown with `azure-scaffold`'s inert reusable OIDC workflow + GitHub Deployment Environments; (4) preserve shared Dev Center resources only if Microsoft Dev Box still uses them, then offboard ADE environment types before retirement.

Details:
* **Files to create:** `squad-src/.github/skills/squad/references/cloud-native-blueprint.md`.
* **Enforce the no-hard-coded SKU/region/pricing rule:** Include the verbatim guard clause `Use this reference to frame decisions, not to answer volatile product questions from memory`, an explicit **Runtime Evidence Table** contract (verifying regional SKU availability, APIM v2/ACA/Logic Apps feature parity, AVM module version tags via `<https://aka.ms/avm>`, and retail rates via `Squad Cost Manager` / `azure-pricing`), and the unselectable `networking` and `identity` escalation boundary (`networking` and `identity` remain **unselectable** in `roster-catalog.md`).
* **Enforce Advisory (PSA) vs. Implement/Deploy closure:** Define both the *Advisory / Architecture & Modernization Readiness Track* (`iac-author`, `deployer`, and `asbuilt-author` marked `Not applicable (advisory scope)`) and the *Implementation & Gated Deployment Track* (`modernizer` -> `developer` / `iac-author` -> `deployer` OIDC dry-run + Impactful-Action Gate -> `asbuilt-author`).
* **Budget/test impact:** Cold reference file (`D7-1` ships it in plugin package; `PKG-03` verifies reference links; 0 B added to hot files or Scribe `D7-5`).
* **Verification commands:** `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1` and `Invoke-Pester -Path ./tests/tier0/Packaging.Tests.ps1 -Output Detailed`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1`, `F3`, `F4`, `F5`, and `D1`–`D3` under `## Findings` and `## Decisions and Feedback`.
* [squad-src/.github/skills/squad/references/ai-infra-blueprint.md](../../../../../squad-src/.github/skills/squad/references/ai-infra-blueprint.md): structural precedent for blueprint blocks, evidence gates, and advisory vs. implementation tracks.

Dependencies:
* None

<!-- rpi:task id=P01-T02 -->
#### [ ] P01-T02: Author `cloud-native-platform-options.md` documenting zero-skill v1 preflight, cross-pack composition, `azure-aigateway` boundary preservation, and upstream skill gate dispositions

Goals:
* Create `squad-src/.github/skills/squad/references/cloud-native-platform-options.md` documenting role deltas per profile, zero-new-skill v1 preflight behavior, optional `release-engineer` escalation, cross-pack composition (`azure`, `aks`, `azure-functions`, `dotnet`, `azure-cloud`, `foundry`, `ai-infra`), and the pinned SHA verification outcomes (`W2`–`W9`) for blocklisted, excluded, and reference-only upstream candidates.

Requirements:
* `FR-001`, `FR-002`, `FR-003`, `FR-004`, `FR-005`, `NFR-002`, `NFR-003`, `NFR-004`
* Research `F1`, `F2`, `W2`–`W9`, `D1`, `D2`:
  * State that `cloud-native` v1 registers **zero new external skills** (`hasPreview: false`, `Preview is not the default`) and triggers no skill-install prompt when activated alone, while preserving `Host visibility is not selection` and `A declined resource stays unavailable to the squad even if the host exposes it` when composed with skill-bearing packs (`aks`, `azure-functions`, `dotnet`, `azure-cloud`, `foundry`, `ai-infra`).
  * Explicitly document that `azure-aigateway` (`microsoft/azure-skills@968f7bfaa01672e782dae2c6bab4fb9505ae047a`) remains scoped to `foundry` and `ai-infra` (`#333`) and is **not** selected by `cloud-native` alone.

Details:
* **Files to create:** `squad-src/.github/skills/squad/references/cloud-native-platform-options.md`.
* **Required sections in `cloud-native-platform-options.md`:**
  1. *Activation, Zero-Skill v1 Preflight & Role Delta Summary:* States `cloud-native` adds no new catalog role and reuses `architect`, `azure-architect`, `iac-author`, `modernizer`, `deployer`, `azure-diagnose`, `asbuilt-author`, `security`, `supply-chain`, and `vuln-manager` (plus `developer` and `tester` from the methodology spine, and optional `release-engineer` offered via standard opt-in role escalation when CI/CD workflow authoring is requested). Lists exact role deltas per profile:
     * `full +cloud-native` adds no roles.
     * `azure +cloud-native` adds `supply-chain` and `vuln-manager`.
     * `modernization +cloud-native` adds `azure-diagnose`, `deployer`, `security`, `supply-chain`, and `vuln-manager`.
     * `architecture +cloud-native` adds `asbuilt-author`, `azure-diagnose`, `deployer`, `iac-author`, `modernizer`, `security`, `supply-chain`, and `vuln-manager`.
     * `operations +cloud-native` adds `architect`, `azure-architect`, `modernizer`, `security`, `supply-chain`, and `vuln-manager`.
     * `compliance +cloud-native` adds `architect`, `asbuilt-author`, `azure-architect`, `azure-diagnose`, `cost-manager`, `deployer`, `iac-author`, and `modernizer` *(Wait: note `cost-manager` is not in `cloud-native` `Adds`; for `compliance +cloud-native` it adds `architect`, `asbuilt-author`, `azure-architect`, `azure-diagnose`, `deployer`, `iac-author`, `modernizer`)*.
     * `default +cloud-native` adds all ten specialists (`architect`, `asbuilt-author`, `azure-architect`, `azure-diagnose`, `deployer`, `iac-author`, `modernizer`, `security`, `supply-chain`, `vuln-manager`).
     Includes mandatory guard phrases: `Host visibility is not selection`, `A declined resource stays unavailable to the squad even if the host exposes it`, `Preview is not the default`, `hasPreview: false`, `does not uninstall or hide a host-installed skill`, and published setup links `https://microsoft.github.io/hve-squad/usage.html#cloud-native-setup` and `https://microsoft.github.io/hve-squad/fr/usage.html#cloud-native-setup`.
  2. *Paths & Cross-Pack Composition Table:* Maps requests across `Squad Azure Architect` (App Service/ACA/AKS/Functions tradeoffs, enterprise APIM & messaging HLD/LLD, AVM mappings; composes with `azure-reliability`/`azure-quotas` via `azure-cloud`, `azure-kubernetes` via `aks`, and `azure-aigateway` only when `foundry` or `ai-infra` is also active), `Squad Modernization Planner` + `Squad Implementor` (Java/Spring, Node/TS, Python modernization & containerization; composes with `dotnet` for .NET, `azure-functions` for Functions, `aks` for `azure-kubernetes-app-deploy`/`azure-kubernetes-automatic-readiness`, and `azure-cloud` for `azure-cloud-migrate`/`azure-upgrade`), `Squad IaC Author` (`infra/{track}/{project}` AVM Bicep/Terraform + inert `azure-scaffold` copying), `SSSC Planner` + `Squad Vulnerability Manager` + `GitHub Actions Expert` (`supply-chain` posture -> OpenVEX triage -> digest-pinned OIDC reusable workflow promotion), `Squad Deployer` (OIDC dry-run + `azure-deployment-preflight` behind Impactful-Action Gate), `Squad Azure Diagnose` (ACA revisions/KEDA/Dapr, App Service slots/VNet, APIM/messaging read-only triage; composes with `azure-diagnostics` via `azure-cloud`), and `Squad As-Built Author`.
  3. *Audited Upstream Sources, Blocklisted Candidates & Excluded/Reference-Only Dispositions (`F2` / `W2`–`W9`):*
     * **Newly Blocklisted Candidates (recorded in `External Cast Blocklist`):**
       * `microsoft/github-copilot-modernization@a9c9469d86e9dc078018e8fb391abc7744088078` (`assessment`, `create-modernization-plan`, and Modernization plugin/agent) and `microsoft/modernize-java@b02350dad12888d3064c07c58fd1cc407e0b6f` (`modernize-java.agent.md`) — fail Gate steps 3, 4, 5, and 7: bundle `.mcp.json` (`npx` AppMod MCP server) and agent frontmatter `sendTelemetry` hooks with executable telemetry sender scripts, couple `assessment -> create-modernization-plan -> execute` across `modernizer` and `developer` while omitting Python assessment, and collide with `Squad Modernization Planner` (superseding legacy docs-only `microsoft/github-copilot-appmod@f8163e01237c6aa5f35e0d51eca3393d0b19c0d2`).
       * `python-appservice-deploy` (`microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270`) — fails Gate steps 4 and 5: couples Azure resource group/plan/site provisioning, live CLI/`azd` code deployment, and diagnostics across `azure-architect`, `iac-author`, `developer`, `deployer`, and `azure-diagnose`, bypassing `infra/{track}/{project}` and the Impactful-Action Gate.
       * `azure-messaging` (`microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270`) — fails Gate steps 3, 5, and 7: directory contains only `SKILL.md` with no self-contained `references/`, mandates `@azure/mcp` health/docs steps without standalone fallback, depends on external `azure-diagnostics/troubleshooting/messaging/` files already delivered by registered `azure-diagnostics` (`microsoft/azure-skills@65922d293cba61a40d5edf61a9eb4b6b0e799788`), and provides troubleshooting rather than Day-0 messaging architecture.
       * `azure-logic-apps-standard-cli` (`github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`) — fails Gate steps 5 and 7: targets public-preview `az logicapp` (`1.0.0b1`) CLI extension installation and combines local authoring, live Azure workflow/state mutations, and deployment across `developer`, `iac-author`, `deployer`, and `azure-diagnose`.
     * **Pre-existing Blocklisted Entries Retained:** `azure-prepare`, `azure-validate`, `azure-deploy`, `azure-enterprise-infra-planner` (`microsoft/azure-skills@65922d293cba61a40d5edf61a9eb4b6b0e799788` / `7847020998043c6231929b364c35393b7cdab270`), `manage-ai-gateway`, `migrate-apim` (`Azure/aigateway@feac191bd69d7a2fa4fdba5c233f3a1d1c40fc65`), `apim-bicep`, `apim-terraform`, `apim-policies`, `apim-kql` (`Azure-Samples/AI-Gateway@98c242510ba53f4e83e5f4f19595907c8e0b36bc`), `azure-logic-apps-expert`, `devops-expert`, `se-gitops-ci-specialist`, `platform-sre-kubernetes`.
     * **Excluded / Unregistered & Official Reference-Only Sources (Not Blocklisted):** `azure-compute` (`microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270` — VM/VMSS recommender/creator that redirects app hosting to `azure-prepare`), `docker-build-strategies` (`docker/skills@19943770ff36bcc38582d7df221e9c3679072705` — Apache-2.0, deferred for v1 demand/overlap while whole Docker plugin declares remote MCP), `java-upgrade`, `spring-boot-4-migration`, `javascript-typescript-jest`, `python-pypi-package-builder` (`github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`), `Azure/apiops@5b3d0e0733229c83a589dbba0ae22120fdbc740d`, `Azure/azure-api-management-devops-resource-kit@2f0a63a75a3adbae6a1def6cf80b975f65d8e8dc`, `Azure/apiops-cli@129fb326e6878c2bedd45e8ae4ccb8526de688a4` (reference-only APIOps design patterns; do not copy `.mcp.json`), `Azure/deployment-environments@620995c2a0772c2bfed76df894ea5f6bc32db58e` (ADE retiring 2027-02-22), `Azure-Samples/container-apps-store-api-microservice@ac6a0a4f8ba9da0a089babf116ecbf41554c1ae7` (sample only; do not copy EOL `node:14-alpine`), `Azure/bicep-registry-modules@3012ac57d5278fd32cbf7543a9d5f1cc35b77cea`, and whole-plugin forms (`azure@azure-skills`, `ghcfa-telem`).
* **Verification commands:** `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1` and `Invoke-Pester -Path ./tests/tier0/Packaging.Tests.ps1 -Output Detailed`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1`, `F2`, and `W2`–`W9` under `## Findings` and `### Evidence Log`.
* [squad-src/.github/skills/squad/references/ai-infra-platform-options.md](../../../../../squad-src/.github/skills/squad/references/ai-infra-platform-options.md): structural precedent for platform-options references.

Dependencies:
* `P01-T01`

<!-- rpi:task id=P01-T03 -->
#### [ ] P01-T03: Add inert golden-path reusable CI/CD workflow template to `azure-scaffold` and update `azure-scaffold/SKILL.md`

Goals:
* Add an inert reference template `squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml` and document it in [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md) so `iac-author` (scaffolding) and `release-engineer` (pipeline tailoring) have a ready-to-copy platform-engineering golden path for container build, SBOM/provenance attestation, VEX gate verification, and OIDC digest-pinned promotion across `dev` -> `staging` -> `prod` without activating anything in the package.

Requirements:
* `FR-009`, `FR-010`, `NFR-002`, `NFR-004`
* Research `F1` (Inert scaffold), `F5`, `C7`, `W18`:
  * Must carry `.workflow.yml` suffix under `squad-src/.github/skills/azure-scaffold/` (never under `.github/workflows/`), Microsoft MIT header, top-level `permissions: {}`, job-scoped least-privilege permissions (`contents: read`, `packages: write` / `attestations: write` / `id-token: write` only on the jobs that require them), `persist-credentials: false` on `actions/checkout`, SHA-pinned actions matching `deploy-bicep.workflow.yml`, `<PLACEHOLDER>` tokens with zero embedded secrets, and `workflow_call` interface supporting immutable `image_digest` (`sha256:...`) promotion across GitHub Deployment Environments (`dev`, `staging`, `prod`) and ACA revision / App Service slot rollout hooks.
  * Update [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md) `## Bundled Templates` table and add a concise `## Platform Engineering Golden Paths & ADE Migration (2027-02-22)` section keeping existing `deploy-bicep.workflow.yml`, `deploy-terraform.workflow.yml`, `Setup-AzureOidc.template.ps1`, and `devcontainer.template.json` unchanged.

Details:
* **Files to create/modify:**
  * Create `squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml`.
  * Modify [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md) (and update `last_updated: "2026-11-28"`).
* **Template design contract (`reusable-cloud-native-cicd.workflow.yml`):**
  1. `on: workflow_call:` with typed `inputs:` (`app_name`, `compute_target` = `container-app` | `app-service`, `environment` = `dev` | `staging` | `prod`, `image_digest`, `acr_login_server`, `resource_group`, `vex_document_path`) and `outputs:` (`built_image_digest`, `promoted_revision_or_slot`).
  2. `build-and-attest` job: checks out with `persist-credentials: false`, builds/pushes immutable image by digest, emits SPDX/CycloneDX SBOM and `actions/attest-build-provenance` / `actions/attest-sbom` (with comment noting entitlement check), and outputs `sha256` digest.
  3. `verify-supply-chain-and-vex` job: verifies provenance/SBOM attestation and checks that no unresolved exploitable CVE lacks a human-merged OpenVEX disposition (`not_affected` with justification or approved exception).
  4. `promote-environment` job: bound to protected GitHub `environment: ${{ inputs.environment }}` with per-environment Microsoft Entra OIDC (`azure/login@7184910d9eb2b1c5e48f7073824a90609bb9b6d6 # v2.3.1`, `id-token: write` only on this job), promoting the exact verified `@sha256` digest to an ACA revision or App Service staging slot, verifying health probes, and recording rollback revision/slot metadata.
* **Budget/test impact:** `azure-scaffold/SKILL.md` is not in the `HotFileBudget.Tests.ps1` hot list or Scribe `D7-5` cold core; new `.workflow.yml` template ships in both APM and plugin distributions (`D7-1`).
* **Verification commands:** `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1` and `Invoke-Pester -Path ./tests/tier0/Packaging.Tests.ps1,./tests/tier0/Build-SquadPlugin.Tests.ps1 -Output Detailed`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1`, `F5`, `C7`, and `W17`–`W18` under `## Findings` and `### Evidence Log`.
* [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md): bundled template catalog and scaffolding flow.
* [squad-src/.github/skills/azure-scaffold/deploy-bicep.workflow.yml](../../../../../squad-src/.github/skills/azure-scaffold/deploy-bicep.workflow.yml): SHA-pinned actions and OIDC template conventions.

Dependencies:
* `P01-T01`

<!-- rpi:phase id=P02 -->
### [ ] P02: Wire Hot Instructions, Catalog Tables, Entrypoints, and Specialist Charters Within Strict Byte Caps

Goals:
* Register `cloud-native` across canonical and mirrored pack tables, External Cast verification/blocklist, routing/federation/prompt/init entrypoints (`D02`, owned by `prompt-engineer`), and eight specialist agent charters (`D03`, owned by `prompt-engineer`) while measuring before/after byte counts to stay strictly within every hot-file ceiling, preserving 100% of `prefill-baseline.json` normative sentences/headings, keeping `D7-5` Scribe cold core at 0 B growth, and staying well under `PKG-04` (30,000 chars).

Dependencies:
* `P01`

Changes in the map: updates `squad-roster.instructions.md`, `squad-routing.instructions.md`, `squad-federation.instructions.md`, `squad.prompt.md`, `coordinator-init.md`, `profiles-and-packs.md`, `roster-catalog.md`, and eight `squad-*.agent.md` charters.

<!-- rpi:task id=P02-T01 -->
#### [ ] P02-T01: Measure pre-edit budgets, update hot instructions (`squad-roster`, `squad-routing`, `squad-federation`), `squad.prompt.md`, and `coordinator-init.md` with surgical compaction, and verify post-edit budgets

Goals:
* Add `cloud-native` to the canonical `Registered Packs` table, routing guidance, federation pack list, CLI prompt argument hint/description, and `coordinator-init.md` offer list, compacting non-normative prose in-place so every hot file stays strictly below its `HotFileBudget.Tests.ps1` and `COORD-09` byte cap and `Performance.Tests.ps1` passes with zero missing baseline sentences or headings.

Requirements:
* `FR-001`, `FR-011`, `FR-013`, `NFR-001`, `NFR-002`
* Research `F1` (`Live headroom on b15a383`) and `C5`:
  * **Pre-edit vs. Limit table (measured via `Get-SquadContractByteCount`):**
    * [squad-src/.github/instructions/squad/squad-roster.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-roster.instructions.md): Current `62,882 B` | Limit `63,063 B` | Remaining **`181 B`**.
    * [squad-src/.github/instructions/squad/squad-routing.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-routing.instructions.md): Current `29,979 B` | Limit `30,149 B` | Remaining **`170 B`**.
    * [squad-src/.github/instructions/squad/squad-federation.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-federation.instructions.md): Current `41,633 B` | Limit `41,674 B` | Remaining **`41 B`**.
    * [squad-src/.github/prompts/squad/squad.prompt.md](../../../../../squad-src/.github/prompts/squad/squad.prompt.md): Current `7,257 B` | Limit `7,288 B` | Remaining **`31 B`**.
    * [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md): Current `7,614 B` | Limit `8,192 B` (`COORD-09`) | Remaining **`578 B`**.
    * **Off-limits files (0 B growth):** `00-index.md` / Scribe `D7-5` (`82,241 / 82,243 B`, **2 B** left), `coordinator-runtime.md` (`8,185 / 8,192 B`, **7 B** left), `federation-runtime.md` (`8,185 / 8,192 B`, **7 B** left), `squad/SKILL.md` (`7,205 / 7,206 B`, **1 B** left), `squad-federation.prompt.md` (`8,552 / 8,606 B`, **54 B** left), and `tests/tier0/baselines/*.json`.
* Canonical `Registered Packs` row contract in `squad-roster.instructions.md`:
  ```markdown
  | `cloud-native` | architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager | `cloud-native-blueprint.md`; `cloud-native-platform-options.md` | App Service/ACA, APIM/messaging, polyglot modernization, or GitHub IDP | Opt-in. No new role |
  ```

Details:
* **Step 1 — Measure BEFORE byte counts:** Run a quick PowerShell one-liner importing `tests/tier0/SquadPackage.psm1` and invoking `Get-SquadContractByteCount` on the five target files and the Scribe `D7-5` set before editing.
* **Step 2 — Apply surgical edits & non-normative compaction:**
  1. [squad-src/.github/instructions/squad/squad-roster.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-roster.instructions.md) (`181 B` headroom; new row is `~292 B`): Add the `cloud-native` row to `#### Registered Packs` and compact `~160–190 B` of non-normative prose in `#### Deferred Reviewer-Class Agents` or `### Squad Packs` (`**Worked pairings.**` / `Power BI is deliberately absent...` — paragraphs that contain zero `MUST`, `NEVER`, `Never`, `Always`, or `must not` tokens and are not in `prefill-baseline.json`) so post-edit size is `<= 63,015 B` (`>= 48 B` headroom remaining).
  2. [squad-src/.github/instructions/squad/squad-routing.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-routing.instructions.md) (`170 B` headroom): Update the last bullet under `### Rows That Need a Word of Explanation` from `* **\`aks\`, \`azure-functions\`, \`azure-cloud\`, and \`ai-infra\` reuse existing roles.** ...` to include `\`cloud-native\`` (`~+45 B`, leaving `~125 B` headroom).
  3. [squad-src/.github/instructions/squad/squad-federation.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-federation.instructions.md) (`41 B` headroom): In `## When a Pack Is the Answer Instead`, add `\`cloud-native\`` to `Registered packs are ...` (`+16 B`) and tighten 15–20 B of adjacent non-normative prose in the same section (avoiding any line with `never`/`Never`/`MUST`/`Always`) so net growth is `<= +2 B` (`>= 39 B` headroom remaining).
  4. [squad-src/.github/prompts/squad/squad.prompt.md](../../../../../squad-src/.github/prompts/squad/squad.prompt.md) (`31 B` headroom): Add `|cloud-native` to frontmatter `argument-hint` (`+13 B`) and `, \`cloud-native\`` to `* ${input:pack}:` (`+16 B`, total `+29 B`), and trim `~25–35 B` from `* ${input:owner}:` or `* ${input:tier}:` (which have zero `prefill-baseline.json` normative matches) so net growth is `<= +4 B` (`>= 27 B` headroom remaining).
  5. [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md) (`578 B` headroom): Add `and \`cloud-native\` for App Service/ACA, enterprise APIM/messaging integration, polyglot Java/Node/Python modernization, or GitHub Actions platform engineering/ADE migration` to the `Offer packs when their domain fits` sentence (`~+175 B`, leaving `~400 B` headroom).
* **Step 3 — Measure AFTER byte counts & run budget/inventory checks:**
  * Re-run `Get-SquadContractByteCount` on all 5 files and confirm every file is strictly below its limit and `D7-5` is unchanged at `82,241 B`.
  * **Verification commands:** `Invoke-Pester -Path ./tests/tier0/HotFileBudget.Tests.ps1,./tests/tier0/Packaging.Tests.ps1 -Output Detailed`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` (`Live headroom on b15a383`) and `C5`.
* [tests/tier0/HotFileBudget.Tests.ps1](../../../../../tests/tier0/HotFileBudget.Tests.ps1): `Get-SquadContractByteCount` assertions.
* [tests/tier0/Performance.Tests.ps1](../../../../../tests/tier0/Performance.Tests.ps1) and [tests/tier0/baselines/prefill-baseline.json](../../../../../tests/tier0/baselines/prefill-baseline.json): normative sentence and heading inventory checks.

Dependencies:
* `P01-T01`, `P01-T02`, `P01-T03`

<!-- rpi:task id=P02-T02 -->
#### [ ] P02-T02: Update `profiles-and-packs.md` and `roster-catalog.md` (mirror row, Pack Discovery, zero-skill Pack Resource Preflight note, verification narrative, and External Cast Blocklist)

Goals:
* Mirror `cloud-native` in `profiles-and-packs.md` (`Registered Packs`, `Seeded Selection Cues` prose, `Pack Resource Preflight` guidance paragraph, and `Pack Discovery`) and update `roster-catalog.md` (`#### Cloud Native Apps verification` narrative and `External Cast Blocklist` rows at pinned SHAs) with zero dummy skill rows.

Requirements:
* `FR-001`, `FR-002`, `FR-003`, `FR-004`, `FR-011`, `NFR-004`
* Research `F1`, `F2`, `C2`, `C4`, `W2`–`W9`:
  * In [squad-src/.github/skills/squad/references/profiles-and-packs.md](../../../../../squad-src/.github/skills/squad/references/profiles-and-packs.md):
    1. Add `cloud-native` to `Registered Packs` with identical `Adds` (`architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager`) and `Guidance` (`[cloud-native-blueprint.md](cloud-native-blueprint.md); [cloud-native-platform-options.md](cloud-native-platform-options.md)`).
    2. Do **not** add a dummy skill row to the `Pack Resource Preflight` table (just as `aws` has no row in `Pack Resource Preflight` because `Get-SquadPackResourceInventory` returns `@()` for zero-skill packs). Add the preflight paragraph: ``For `cloud-native`, read [cloud-native-platform-options.md](cloud-native-platform-options.md) before asking to install resources, including during an Init proposal. It registers zero external skills and zero preview skills in v1 (`hasPreview: false`; `Preview is not the default`), so applying `cloud-native` alone prompts for no skill installation...``
    3. Add `cloud-native` to `Pack Discovery` (signals: `Microsoft.App/managedEnvironments`, `Microsoft.App/containerApps`, `Microsoft.App/jobs`, `Microsoft.Web/serverfarms`, `Microsoft.Web/sites`, `Microsoft.ApiManagement/service`, `Microsoft.ServiceBus/namespaces`, `Microsoft.EventGrid/topics` or `namespaces`, `Microsoft.EventHub/namespaces`, `Microsoft.Logic/workflows` or `workflowapp`, `pom.xml`/`build.gradle*` Spring Boot, `package.json`/`tsconfig.json` Node/TypeScript, `pyproject.toml`/`requirements.txt` Python container workloads, or ADE `environment.yaml` / `Microsoft.DevCenter/projects` migration files).
  * In [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md):
    1. Do **not** add dummy rows to `Registered External Cast` or `Registered Pack Skills`; keep `azure-aigateway` (`968f7bfaa01672e782dae2c6bab4fb9505ae047a`) scoped to `foundry` and `ai-infra` untouched.
    2. Add `#### Cloud Native Apps verification` under `### External Cast` summarizing the pinned SHA gate evaluations (`W2`–`W9`).
    3. Add the four new rejection rows to `#### External Cast Blocklist` with `Recorded On: 2026-11-28` and exact failing gate steps:
       * `assessment`, `create-modernization-plan`, `modernize-java` (`microsoft/github-copilot-modernization@a9c9469d86e9dc078018e8fb391abc7744088078` and `microsoft/modernize-java@b02350dad12888d3064c07c58fd1cc407e0b6f`, superseding legacy docs-only `microsoft/github-copilot-appmod@f8163e01237c6aa5f35e0d51eca3393d0b19c0d2`) — Gate steps 3, 4, 5, and 7 (`.mcp.json` AppMod MCP server, `sendTelemetry` hooks and sender scripts, coupled assess->plan->execute pipeline across `modernizer` and `developer`, and collision with `Squad Modernization Planner`).
       * `python-appservice-deploy` (`microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270`) — Gate steps 4 and 5 (couples Azure resource creation, live CLI/`azd` deployment, and diagnostics across `azure-architect`, `iac-author`, `developer`, `deployer`, and `azure-diagnose`).
       * `azure-messaging` (`microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270`) — Gate steps 3, 5, and 7 (no standalone `references/`, mandatory `@azure/mcp` steps, depends on external `azure-diagnostics/troubleshooting/messaging/` files already delivered by registered `azure-diagnostics` at `65922d293cba61a40d5edf61a9eb4b6b0e799788`).
       * `azure-logic-apps-standard-cli` (`github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`) — Gate steps 5 and 7 (public-preview `1.0.0b1` CLI extension installation and mixed local authoring, live state mutation, and deployment across `developer`, `iac-author`, and `deployer`).
    4. Update `last_updated: "2026-11-28"` in `profiles-and-packs.md` and `roster-catalog.md` (all opt-in rows in `Registered External Cast` have `Verified On` between `2026-11-11` and `2026-11-23`, which is 5–17 days old and well inside the 90-day backstop).

Details:
* **Files to modify:**
  * [squad-src/.github/skills/squad/references/profiles-and-packs.md](../../../../../squad-src/.github/skills/squad/references/profiles-and-packs.md)
  * [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md)
* **Verification commands:** `Invoke-Pester -Path ./tests/tier0/PackRegistry.Tests.ps1,./tests/tier0/Packaging.Tests.ps1 -Output Detailed`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1`, `F2`, `C2`, `C3`, and `W2`–`W9`.
* [squad-src/.github/skills/squad/references/profiles-and-packs.md](../../../../../squad-src/.github/skills/squad/references/profiles-and-packs.md) and [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md).

Dependencies:
* `P01-T01`, `P01-T02`, `P02-T01`

<!-- rpi:task id=P02-T03 -->
#### [ ] P02-T03: Wire compact `cloud-native` guidance pointers and read-only/gated boundaries into the 8 `Squad` specialist charters

Goals:
* Add compact `cloud-native` pack pointers (`references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md`) and role-boundary guardrails to the eight `Squad`-owned specialist charters (`D03`, owned by `prompt-engineer`) while preserving `PKG-03` reference resolution and `PKG-04` 30,000-character body limits.

Requirements:
* `FR-005`, `FR-006`, `FR-007`, `FR-008`, `FR-009`, `FR-010`, `NFR-002`, `NFR-003`
* Research `F1` (`PKG-04` headroom table), `F3`, `F4`, `F5`:
  * Every modified charter has `>13,000` characters of `PKG-04` headroom (`azure-architect` 15,194 free; `modernizer` 16,641 free; `developer` 17,495 free; `iac-author` 22,535 free; `deployer` 18,067 free; `azure-diagnose` 13,259 free; `asbuilt-author` 19,966 free; `vuln-manager` 21,940 free).
  * Note: `architect` (`System Architecture Reviewer`), `security` (`Security Planner`), and `supply-chain` (`SSSC Planner`) are deployed HVE Core agents, and `release-engineer` (`GitHub Actions Expert`) is an opt-in external agent; none of those four are edited in `squad-src/.github/agents/squad/` — they receive `cloud-native-blueprint.md` / `cloud-native-platform-options.md` sections via coordinator dispatch context.

Details:
* **Files to modify (8 charters under `squad-src/.github/agents/squad/`):**
  1. [squad-src/.github/agents/squad/squad-azure-architect.agent.md](../../../../../squad-src/.github/agents/squad/squad-azure-architect.agent.md): add `cloud-native` bullet under `## Governing Conventions` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `team.md` `Packs:` includes `cloud-native` (covering App Service vs. ACA vs. AKS vs. Functions decision criteria, ACA Workload Profiles/VIP/ingress/KEDA/Dapr/revisions, App Service slots/VNet/Private Endpoints, enterprise APIM governance/VNet injection vs. v2 integration/Private Link without selecting `azure-aigateway` unless `foundry` or `ai-infra` is also active and non-`declined`, Service Bus/Event Grid/Event Hubs/Logic Apps Standard `workflowapp`, verified 8-resource AVM LLD mappings, ADE 2027-02-22 migration architecture, and enterprise `networking`/`identity` escalation, read-only under `docs/architecture/`).
  2. [squad-src/.github/agents/squad/squad-modernization-planner.agent.md](../../../../../squad-src/.github/agents/squad/squad-modernization-planner.agent.md): add `cloud-native` bullet under `## Governing Conventions` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (covering polyglot Java/Spring, Node.js/TypeScript, and Python assessment and containerization planning read-only under `.copilot-tracking/plans/`, delegating version/manifest scans to `Squad Researcher`, composing with `azure-cloud-migrate`/`azure-upgrade` only when `azure-cloud` is also active and non-`declined`, and never invoking blocklisted AppMod telemetry/MCP hooks or `python-appservice-deploy`).
  3. [squad-src/.github/agents/squad/squad-implementor.agent.md](../../../../../squad-src/.github/agents/squad/squad-implementor.agent.md): add `cloud-native` paragraph in `### Step 2: Implement Against the Plan` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (executing approved Java/Spring, Node.js/TypeScript, Python, and multi-stage non-root `Dockerfile`/probe/graceful-shutdown phases under `.copilot-tracking/changes/`, forbidding EOL `node:14-alpine`, live `python-appservice-deploy`, `azure-logic-apps-standard-cli` extension installs, or unapproved DB migrations/commits).
  4. [squad-src/.github/agents/squad/squad-iac-author.agent.md](../../../../../squad-src/.github/agents/squad/squad-iac-author.agent.md): add `cloud-native` bullet under `## Governing Conventions` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (converting approved ACA, App Service, APIM, Service Bus, Event Grid, Event Hubs, and Logic Apps Standard/Consumption LLDs and ADE-migrated templates into AVM-first Bicep/Terraform under `infra/{track}/{project}` and scaffolding `reusable-cloud-native-cicd.workflow.yml` from `azure-scaffold` only on the Implementation Track; `Not applicable` on advisory runs).
  5. [squad-src/.github/agents/squad/squad-deployer.agent.md](../../../../../squad-src/.github/agents/squad/squad-deployer.agent.md): add `cloud-native` item in `### Step 2: Dry-Run` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (keeping OIDC dry-run `what-if`/`plan`, `azure-deployment-preflight`, and the Impactful-Action Gate for ACA revision traffic/rollback, App Service slot swap/rollback, APIM, and messaging/DLQ changes; never chaining into blocklisted `azure-prepare`/`azure-validate`/`azure-deploy` or `python-appservice-deploy`).
  6. [squad-src/.github/agents/squad/squad-azure-diagnose.agent.md](../../../../../squad-src/.github/agents/squad/squad-azure-diagnose.agent.md): add `cloud-native` bullet under `## Governing Conventions` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (triaging ACA revision/replica/probe/KEDA/Dapr/ACR-pull, App Service slot/VNet/SNAT, APIM gateway/backend, and Service Bus/Event Grid/Event Hubs/Logic Apps Standard symptoms strictly read-only with secrets redacted, composing with `azure-diagnostics` when `azure-cloud` is active and non-`declined`, and deferring revision/slot rollback or DLQ replay to `Squad Deployer`).
  7. [squad-src/.github/agents/squad/squad-asbuilt-author.agent.md](../../../../../squad-src/.github/agents/squad/squad-asbuilt-author.agent.md): add `cloud-native` bullet under `## Governing Conventions` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (documenting deployed ACA, App Service, APIM, messaging, and Logic Apps inventory, compliance matrix, operations runbook, and revision/slot DR plan read-only after a verified deploy; `Not applicable` on advisory runs).
  8. [squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md](../../../../../squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md): add `cloud-native` bullet under `## Governing Conventions` pointing to `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` when `Packs:` includes `cloud-native` (triaging container/application SBOMs and CVEs into evidence-backed OpenVEX statements under `.copilot-tracking/security/vex/`, keeping unresolved reachability at `under_investigation`, and handing human-merged dispositions to `release-engineer` for digest-pinned promotion without ever self-merging or signing VEX).
* **Verification commands:** `Invoke-Pester -Path ./tests/tier0/Packaging.Tests.ps1,./tests/tier0/SquadPackage.Tests.ps1,./tests/tier0/PackRegistry.Tests.ps1 -Output Detailed`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` (`PKG-04` role table), `F3`, `F4`, and `F5`.
* [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1) and [tests/tier0/SquadPackage.Tests.ps1](../../../../../tests/tier0/SquadPackage.Tests.ps1): `PKG-03` and `PKG-04` checks.

Dependencies:
* `P01-T01`, `P01-T02`, `P01-T03`

<!-- rpi:phase id=P03 -->
### [ ] P03: Update Plugin Builder, Squad Studio Catalog, and Release Fragment

Goals:
* Align the generated `squad-run` skill in `scripts/Build-SquadPlugin.ps1`, add the optional `cloud-native` card to HVE Squad Studio (`lib/catalog.mjs` and `README.md`), and record the `.changes/unreleased/20261128-cloud-native-pack.md` release fragment (`D04`, owned by `developer`).

Dependencies:
* `P02`

Changes in the map: updates `scripts/Build-SquadPlugin.ps1`, `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs`, `squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md`, and adds `.changes/unreleased/20261128-cloud-native-pack.md`.

<!-- rpi:task id=P03-T01 -->
#### [ ] P03-T01: Update `scripts/Build-SquadPlugin.ps1` and verify zero-resource runtime script compatibility

Goals:
* Add `cloud-native` to the generated `squad-run` skill's literal pack list in `scripts/Build-SquadPlugin.ps1` and verify that `Get-SquadInitContext.ps1`, `SquadCoordinator.psm1`, and `Install-SquadPackResources.ps1` handle `cloud-native` (zero registered pack skills, two cold references, and inert `azure-scaffold` workflow template) cleanly without production script changes.

Requirements:
* `FR-001`, `FR-002`, `FR-011`, `FR-013`, `NFR-002`
* Research `F1` and `C4`: `Get-SquadPackResourceInventory` in [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) returns `@()` when a registered pack has zero rows in `Registered Pack Skills`, and `Assert-SquadPackResourceDecisions` returns `[ordered]@{}` when `$inventory` is empty.

Details:
* **Files to modify:**
  * [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1): update the `squad-run` template's `**pack** (optional)` bullet (`line ~919`) to include `` `cloud-native` `` alongside the existing ten packs (`power-platform`, `m365-copilot`, `aws`, `foundry`, `fabric`, `dotnet`, `aks`, `azure-functions`, `azure-cloud`, `ai-infra`, `cloud-native`).
* **Runtime verification:** Confirm via `Build-SquadPlugin.Tests.ps1` and `Packaging.Tests.ps1` that `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, and `reusable-cloud-native-cicd.workflow.yml` are copied into the generated plugin tree and pass `Assert-PluginTreeConformance`.
* **Verification commands:**
  * `Invoke-Pester -Path ./tests/tier0/Build-SquadPlugin.Tests.ps1,./tests/tier0/Packaging.Tests.ps1 -Output Detailed`
  * `Invoke-ScriptAnalyzer -Path ./scripts/Build-SquadPlugin.ps1 -Settings ./PSScriptAnalyzerSettings.psd1`

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` and `C4`.
* [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1): `New-InvocationSkillContent` (`squad-run`).
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1): `Get-SquadInitData`, `Get-SquadPackResourceInventory`, `Assert-SquadPackResourceDecisions`.

Dependencies:
* `P02-T01`, `P02-T02`

<!-- rpi:task id=P03-T02 -->
#### [ ] P03-T02: Add `cloud-native` to Squad Studio (`lib/catalog.mjs`, `README.md`) and create `.changes/unreleased/20261128-cloud-native-pack.md`

Goals:
* Expose `cloud-native` as an optional, non-default pack in HVE Squad Studio (`PACK_CARDS` in `lib/catalog.mjs` and `README.md`) and create `.changes/unreleased/20261128-cloud-native-pack.md` with exact verified upstream origin attributions (`D04`, owned by `developer`).

Requirements:
* `FR-011`, `FR-012`, `NFR-004`
* Research `F1` (Studio and Release record):
  * Add `cloud-native` to `PACK_CARDS` in [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs) with `hasPreview: false`, `previewNote: ''`.
  * Ensure blocklisted skill repository attributions in `.changes/unreleased/20261128-cloud-native-pack.md` match `roster-catalog.md` and `cloud-native-platform-options.md` verbatim (preventing the `#333` `RV-001` origin-attribution discrepancy).

Details:
* **Files to create/modify:**
  * Modify [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs): add the `cloud-native` card to `PACK_CARDS` (`id: 'cloud-native'`, `title: 'Cloud Native Apps & APIs (ACA, App Service & Integration)'`, `plainWhy: 'Adds Container Apps, App Service, API Management, Service Bus/Event Grid/Event Hubs/Logic Apps, Java/Node/Python modernization, and GitHub Actions platform engineering specialists.'`, `hasPreview: false`, `previewNote: ''`, `keywords: /\b(container\s+apps?|app\s+service|api\s+management|apim\b|service\s+bus|event\s+grid|event\s+hubs?|logic\s+apps?|keda\b|dapr\b|spring\s+boot|cloud[- ]native)\b/i`).
  * Modify [squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md): list `cloud-native` in the supported packs overview.
  * Create `.changes/unreleased/20261128-cloud-native-pack.md` (`bump: patch`, `type: Added`) summarizing the opt-in `cloud-native` pack, `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, `reusable-cloud-native-cicd.workflow.yml`, ADE 2027-02-22 migration guidance, and External Cast Blocklist additions (`microsoft/github-copilot-modernization@a9c9469d86e9dc078018e8fb391abc7744088078`, `microsoft/modernize-java@b02350dad12888d3064c07c58fd1cc407e0b6f`, `microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270` for `python-appservice-deploy` and `azure-messaging`, and `github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf` for `azure-logic-apps-standard-cli`). Do **not** hand-edit `CHANGELOG.md`.
  * Create and maintain `.copilot-tracking/squad/members/issue-332/changes/2026-11-28/cloud-native-apps-changes.md` during implementation.
* **Verification commands:** `node --test squad-src/.github/skills/squad/extensions/hve-squad-studio/studio.test.mjs tests/tier0/squad-studio/studio.test.mjs` and `npm run docs:test`.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` and `F2`.
* [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs): `PACK_CARDS` array.
* [.changes/unreleased/20261127-ai-infra-pack.md](../../../../../.changes/unreleased/20261127-ai-infra-pack.md): release fragment format precedent.

Dependencies:
* `P02-T01`, `P02-T02`

<!-- rpi:phase id=P04 -->
### [ ] P04: Author Bilingual Documentation and Expand Tier 0 / Tier 1 Test Suites

Goals:
* Document `cloud-native` bilingually in `docs/usage.html` and `docs/fr/usage.html` (`D05`, owned by `technical-writer`) with byte-identical `<pre><code>` blocks and HTML tag-sequence parity, and add comprehensive regression/isolation tests across `tests/squad-behavior-contract.md`, Tier 0 Pester/Node suites, and Tier 1 `pack-lifecycle` (`D06`, owned by `developer`).

Dependencies:
* `P02`, `P03`

Changes in the map: updates `docs/usage.html`, `docs/fr/usage.html`, `tests/squad-behavior-contract.md`, six Tier 0 test files, and verifies Tier 1 `pack-lifecycle`.

<!-- rpi:task id=P04-T01 -->
#### [ ] P04-T01: Update bilingual `docs/usage.html` and `docs/fr/usage.html` with `#cloud-native-setup` and byte-identical code blocks

Goals:
* Add the `cloud-native` pack row, `#cloud-native-setup` section, composition recipes (`azure +cloud-native`, `modernization +cloud-native`, `azure +cloud-native,aks,azure-cloud`, `azure +cloud-native,foundry`), optional `release-engineer` (`github-actions-expert`) setup, inert `azure-scaffold` scaffolding, and ADE 2027-02-22 migration guidance to both English and French usage pages (`D05`, owned by `technical-writer`).

Requirements:
* `FR-008`, `FR-009`, `FR-010`, `FR-012`, `NFR-005`
* Research `F1` (Studio and public docs) and `C6`:
  * Both [docs/usage.html](../../../../../docs/usage.html) and [docs/fr/usage.html](../../../../../docs/fr/usage.html) must contain `<td ...><code>cloud-native</code></td>` in the Registered Packs table and a matching `<section data-release-change="20261128-cloud-native-pack">` with `<h3 id="cloud-native-setup">`.
  * Every `<pre><code>` block added to `docs/usage.html` and `docs/fr/usage.html` must be **byte-for-byte identical** across English and French, and HTML tag structure must stay synchronized so [scripts/check-docs.mjs](../../../../../scripts/check-docs.mjs) (`npm run docs:check` / `npm run docs:build`) and `npm run docs:test` pass.

Details:
* **Files to modify:**
  * [docs/usage.html](../../../../../docs/usage.html)
  * [docs/fr/usage.html](../../../../../docs/fr/usage.html)
* **Content to include in both EN and FR:**
  1. Update the `full +foundry` paragraph in `docs/usage.html` and `docs/fr/usage.html` if needed, and add the Registered Packs table row for `<code>cloud-native</code>` listing its 10 seeded roles, `cloud-native-blueprint.md` / `cloud-native-platform-options.md`, and `#cloud-native-setup` link.
  2. Add `<section data-release-change="20261128-cloud-native-pack">` with `<h3 id="cloud-native-setup">` covering:
     * Zero-new-skill v1 setup (`hasPreview: false`, zero install prompts at Init when `cloud-native` is applied alone) and example `/squad` invocations for ACA/App Service + APIM/messaging design, Java/Spring, Node.js/TypeScript, and Python modernization, and platform-vs-app federation.
     * Optional `release-engineer` (`github-actions-expert`) installation (`apm install github/awesome-copilot/agents/github-actions-expert.agent.md#dc0083dbe22133bfa7ce3500dee85e187e0cd47a --target copilot` — or the exact `Install or Entry` from `roster-catalog.md`) and scaffolding `reusable-cloud-native-cicd.workflow.yml` from `azure-scaffold`.
     * Composition with `azure-cloud` (`azure-diagnostics`, `azure-reliability`, `azure-quotas`, `azure-cloud-migrate`, `azure-upgrade`, `cost-*`), `aks`, `azure-functions`, `dotnet`, and `foundry`/`ai-infra` (`azure-aigateway`), plus ADE retirement (`2027-02-22`) migration guidance.
     * Troubleshooting table (`If setup stops` / `Si la configuration s'arrête`).
* **Verification commands:** `npm run docs:build && npm run docs:test` (which runs `eleventy`, `pagefind`, `node scripts/check-docs.mjs`, and `node --test tests/docs/*.test.mjs`).

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` and `C6`.
* [docs/usage.html](../../../../../docs/usage.html) and [docs/fr/usage.html](../../../../../docs/fr/usage.html): `#ai-infra-setup` and `#azure-cloud-setup` sections.
* [scripts/check-docs.mjs](../../../../../scripts/check-docs.mjs): EN/FR localization, link, and tag-sequence checker.

Dependencies:
* `P02-T01`, `P02-T02`, `P03-T02`

<!-- rpi:task id=P04-T02 -->
#### [ ] P04-T02: Update `tests/squad-behavior-contract.md` and Tier 0 suites (`PackRegistry`, `CoordinatorRuntime`, `ExpandSquadRoster`, `InitializeSquadFederation`, `WatchMode`, `Packaging`, `studio.test.mjs`)

Goals:
* Add deterministic Tier 0 test coverage (`D06`, owned by `developer`) proving `cloud-native` table/mirror/prompt/federation/docs parity, zero-resource preflight (`Get-SquadPackResourceInventory` returns `@()` and `Install-SquadPackResources.ps1` succeeds with zero installs), preservation of `foundry`/`ai-infra` shared `azure-aigateway` isolation, role deduplication and partial removal across profiles/packs, federation member opt-in, Watch Mode unattended behavior, `D7-1` packaging of `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, and `reusable-cloud-native-cicd.workflow.yml` without `00-index.md` growth (`D7-5`), and zero static price/SKU tables.

Requirements:
* `FR-001`–`FR-013`, `NFR-001`–`NFR-006`
* Research `F1` (Tier 0 and Budgets) and `C4`–`C6`:
  * Lock test ownership: `developer` (`Squad Implementor`) updates all test files in `D06`; `tester` (`Squad Reviewer`) executes and verifies them read-only in `P05`.
  * Exact test removals: `none` (preserve all existing Tier 0 and Tier 1 test cases).

Details:
* **Files to modify:**
  * [tests/squad-behavior-contract.md](../../../../../tests/squad-behavior-contract.md): add `SRC-28`, `SRC-29`, and `PRF-31` documenting the `cloud-native` pack contract (10 reused roles, zero new external skills in v1, `azure-aigateway` kept on `foundry`/`ai-infra`, pinned SHA blocklist additions, 8-resource AVM LLD mappings, polyglot modernization, inert `reusable-cloud-native-cicd.workflow.yml`, and ADE 2027-02-22 migration).
  * [tests/tier0/PackRegistry.Tests.ps1](../../../../../tests/tier0/PackRegistry.Tests.ps1): add `Describe 'Cloud Native Apps official pack' -Tag 'Unit'` verifying:
    1. `cloud-native` role set (`architect,asbuilt-author,azure-architect,azure-diagnose,deployer,iac-author,modernizer,security,supply-chain,vuln-manager`) matches between `squad-roster.instructions.md` and `profiles-and-packs.md`, adds zero roles to `full`, adds `supply-chain,vuln-manager` to `azure`, adds `azure-diagnose,deployer,security,supply-chain,vuln-manager` to `modernization`, and leaves all 11 base profiles unchanged.
    2. `cloud-native` has **zero** rows in `Registered Pack Skills` and `Pack Resource Preflight`, while `azure-aigateway` remains mapped to `foundry` and `ai-infra` only.
    3. `External Cast Blocklist` contains `assessment`, `create-modernization-plan`, `modernize-java`, `python-appservice-deploy`, `azure-messaging`, and `azure-logic-apps-standard-cli` with their verified 40-char SHAs (`a9c9469d86e9dc078018e8fb391abc7744088078`, `b02350dad12888d3064c07c58fd1cc407e0b6f`, `7847020998043c6231929b364c35393b7cdab270`, `93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`), while keeping `azure-deployment-preflight`, `azure-pricing`, `azure-diagnostics`, `azure-cloud-migrate`, `azure-upgrade`, and `github-actions-expert` unblocked.
    4. `cloud-native-blueprint.md` and `cloud-native-platform-options.md` contain all required guard phrases (`Use this reference to frame decisions, not to answer volatile product questions from memory`, `Host visibility is not selection`, `declined resource stays unavailable`, `Preview is not the default`, `hasPreview: false`, `Not applicable (advisory scope)`, `2027-02-22`, all 8 Bicep AVM IDs `avm/res/app/managed-environment`, `avm/res/app/container-app`, `avm/res/app/job`, `avm/res/web/serverfarm`, `avm/res/web/site`, `avm/res/api-management/service`, `avm/res/service-bus/namespace`, `avm/res/event-grid/topic`, `avm/res/event-hub/namespace`, `avm/res/logic/workflow`, and `#cloud-native-setup`), `reusable-cloud-native-cicd.workflow.yml` exists under `squad-src/.github/skills/azure-scaffold/` (and not under `.github/workflows/`), all 8 wired specialist charters reference `cloud-native-blueprint.md` and `cloud-native-platform-options.md` with `Do not write squad state`, and zero static price patterns appear.
  * [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1): test `Get-SquadPackResourceInventory` and `Assert-SquadPackResourceDecisions` with `-Pack @('cloud-native')` (returns empty inventory `@()`, requires no `resourceDecisions`, rejects stray `resourceDecisions`), `-Pack @('cloud-native', 'azure-cloud')` (returns `azure-cloud`'s 14 skills only), and `Install-SquadPackResources.ps1 -Pack @('cloud-native') -Confirmed` (returns `status = 'PASS'`, `resources = @()`, `restartRequired = $false`).
  * [tests/tier0/ExpandSquadRoster.Tests.ps1](../../../../../tests/tier0/ExpandSquadRoster.Tests.ps1): test mid-project `cloud-native` expansion on `azure` (adds `supply-chain, vuln-manager`), `full` (adds 0 roles, updates `Packs:`), and partial removal when composed with `azure-cloud` or `aks` (shared roles `azure-architect, azure-diagnose, asbuilt-author, modernizer` survive; only pack-exclusive roles drop; re-applying `cloud-native` restores them cleanly).
  * [tests/tier0/InitializeSquadFederation.Tests.ps1](../../../../../tests/tier0/InitializeSquadFederation.Tests.ps1): test platform-vs-app federation initialization (`members/platform` and `members/app` with `cloud-native`) without mutating sibling sub-squads.
  * [tests/tier0/WatchMode.Tests.ps1](../../../../../tests/tier0/WatchMode.Tests.ps1): verify Watch Mode recognizes `cloud-native` as a valid registered pack with zero external resource installs.
  * [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1): verify `D7-1` ships `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, and `reusable-cloud-native-cicd.workflow.yml` while `D7-5` Scribe cold core remains `<= 82,243 B` (`00-index.md` untouched).
  * [tests/tier0/squad-studio/studio.test.mjs](../../../../../tests/tier0/squad-studio/studio.test.mjs): assert `cloud-native` appears in `PACK_CARDS` with `hasPreview: false` and is not selected by default.
* **Verification commands:**
  * `Invoke-Pester -Path ./tests/tier0/PackRegistry.Tests.ps1,./tests/tier0/CoordinatorRuntime.Tests.ps1,./tests/tier0/ExpandSquadRoster.Tests.ps1,./tests/tier0/InitializeSquadFederation.Tests.ps1,./tests/tier0/WatchMode.Tests.ps1,./tests/tier0/Packaging.Tests.ps1,./tests/tier0/HotFileBudget.Tests.ps1 -Output Detailed`
  * `node --test tests/tier0/squad-studio/studio.test.mjs`

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` and `C4`–`C6`.
* [tests/tier0/PackRegistry.Tests.ps1](../../../../../tests/tier0/PackRegistry.Tests.ps1) and [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1).
* [tests/tier0/Tier0TestPlan.psm1](../../../../../tests/tier0/Tier0TestPlan.psm1): Tier 0 shard definitions (`Contracts`, `Handoff`, `Lifecycle`, `Coordinator`).

Dependencies:
* `P02-T01`, `P02-T02`, `P02-T03`, `P03-T01`, `P03-T02`, `P04-T01`

<!-- rpi:task id=P04-T03 -->
#### [ ] P04-T03: Verify Tier 1 `pack-lifecycle` scenario parameterization for `cloud-native` and no-pack backwards-compatibility equivalence

Goals:
* Verify that [tests/tier1/Invoke-Tier1LiveRun.ps1](../../../../../tests/tier1/Invoke-Tier1LiveRun.ps1) accepts `-SourceRoot . -Scenario pack-lifecycle -Pack cloud-native -ProvisionOnly` via its table-driven pack parser, update the `.EXAMPLE` header comment in `Invoke-Tier1LiveRun.ps1` if helpful, and prove non-adopting squads are byte-for-byte unchanged.

Requirements:
* `FR-013`, `NFR-006`
* Research `F1` (Budgets and Tier 1) and `C4`: `Invoke-Tier1LiveRun.ps1` parses registered packs dynamically from `squad-roster.instructions.md`, and all 10 roles in `cloud-native` `Adds` have shipped, always-installed Primaries, so `-Pack cloud-native -ProvisionOnly` succeeds without external agent installation.

Details:
* **Files to verify/update:**
  * [tests/tier1/Invoke-Tier1LiveRun.ps1](../../../../../tests/tier1/Invoke-Tier1LiveRun.ps1)
  * [tests/tier1/scenarios/pack-lifecycle.json](../../../../../tests/tier1/scenarios/pack-lifecycle.json) (verify only; no duplicate JSON needed).
* **No-pack equivalence and Tier 1 provision checks:**
  1. Run `Get-SquadInitContext.ps1 -RepoRoot .` with no `-Pack` and verify `packResources` is empty (`0`) and all 11 profile role sets match baseline byte-for-byte.
  2. Confirm `git diff -- tests/tier0/baselines/ apm.yml squad-src/.github/skills/squad/references/00-index.md CHANGELOG.md` is empty.
  3. Run `pwsh -NoProfile -File ./tests/tier1/Invoke-Tier1LiveRun.ps1 -SourceRoot . -Scenario pack-lifecycle -Pack cloud-native -ProvisionOnly` targeting a temp workspace outside the repo tree, then clean up the temp directory.

References:
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md):
  * `F1` and `C4`.
* [tests/tier1/Invoke-Tier1LiveRun.ps1](../../../../../tests/tier1/Invoke-Tier1LiveRun.ps1): `Get-RegisteredPackData` and `-Scenario pack-lifecycle -Pack <name>`.

Dependencies:
* `P04-T02`

<!-- rpi:phase id=P05 -->
### [ ] P05: Execute Full Validation Suite, Squad Reviewer Conformance Stage, and Impactful-Action Gate Stop

Goals:
* Run the complete validation sequence across source headers, PSScriptAnalyzer, hot-file/packaging budgets, Tier 0 shards, Studio tests, and bilingual docs build/tests, then dispatch `tester` (`Squad Reviewer`) to produce `.copilot-tracking/squad/members/issue-332/reviews/2026-11-28/cloud-native-apps-review.md` (`D07`), persist state via `scribe` (`D08`), and stop before any `git commit` / `git push` / PR action under the Impactful-Action Gate.

Dependencies:
* `P01`, `P02`, `P03`, `P04`

Changes in the map: completes verification of `Tier 0, Tier 1 & behavior contract` and records the `Squad Reviewer` review artifact.

<!-- rpi:task id=P05-T01 -->
#### [ ] P05-T01: Run full validation suite, dispatch `Squad Reviewer` (`tester`), and enforce the Impactful-Action Gate

Goals:
* Verify all repository checks pass (documenting the known Windows-only local `GATE-50` and `ScribeInitConvergence` CRLF caveats), produce the severity-graded review artifact `.copilot-tracking/squad/members/issue-332/reviews/2026-11-28/cloud-native-apps-review.md` (`D07`, owned by `tester`), and return any git commit/push/PR action as a pending Impactful-Action Gate item for human approval.

Requirements:
* `FR-001`–`FR-013`, `NFR-001`–`NFR-006`
* Every acceptance criterion (`AC-1`–`AC-6`) must have passing test evidence recorded in `.copilot-tracking/squad/members/issue-332/reviews/2026-11-28/cloud-native-apps-review.md`.

Details:
* **Validation sequence (run in order before dispatching `tester`):**
  1. Source headers: `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1`
  2. PowerShell static analysis: `Invoke-ScriptAnalyzer -Path ./scripts,./squad-src,./tests -Settings ./PSScriptAnalyzerSettings.psd1 -Recurse`
  3. Hot-file & packaging byte budgets (BEFORE/AFTER verification): `Invoke-Pester -Path ./tests/tier0/HotFileBudget.Tests.ps1,./tests/tier0/Packaging.Tests.ps1,./tests/tier0/SquadPackage.Tests.ps1,./tests/tier0/PackRegistry.Tests.ps1 -Output Detailed`
  4. Tier 0 shards (with `$env:TIER0_BASE_SHA = (git rev-parse origin/main)`):
     * `pwsh -NoProfile -File ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Shard Contracts`
     * `pwsh -NoProfile -File ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Shard Coordinator`
     * `pwsh -NoProfile -File ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Shard Lifecycle`
     * `pwsh -NoProfile -File ./tests/tier0/Invoke-Tier0Tests.ps1 -SourceRoot . -Shard Handoff`
     * *(Known Windows-only local caveats: `GATE-50` in `Performance.Tests.ps1` / `WatchMode.Tests.ps1` fails locally on Windows due to WSL bash path handling, and `ScribeInitConvergence.Tests.ps1` has 1 known Windows CRLF byte-length check; verify all other assertions locally and rely on Linux CI for `GATE-50`.)*
  5. Studio & bilingual docs build/check/test:
     * `node --test squad-src/.github/skills/squad/extensions/hve-squad-studio/studio.test.mjs tests/tier0/squad-studio/studio.test.mjs`
     * `npm run docs:build` (runs `docs-release.mjs`, `docs-inputs.mjs`, `eleventy`, `pagefind`, and `node scripts/check-docs.mjs`)
     * `npm run docs:test` (`node --test tests/docs/*.test.mjs`)
  6. Tier 1 provision check: `pwsh -NoProfile -File ./tests/tier1/Invoke-Tier1LiveRun.ps1 -SourceRoot . -Scenario pack-lifecycle -Pack cloud-native -ProvisionOnly` (in a disposable temp directory).
* **Dispatch `tester` (`Squad Reviewer`):** Review git diff against `.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md` and write `.copilot-tracking/squad/members/issue-332/reviews/2026-11-28/cloud-native-apps-review.md` with a top-level `Verdict: Pass` (or `Pass-With-Findings` / `Fail`).
* **Impactful-Action Gate:** Do **not** run `git commit`, `git push`, `gh pr create`, or `gh pr merge` without explicit human approval.

References:
* [tests/tier0/Invoke-Tier0Tests.ps1](../../../../../tests/tier0/Invoke-Tier0Tests.ps1) and [tests/tier0/Tier0TestPlan.psm1](../../../../../tests/tier0/Tier0TestPlan.psm1): Tier 0 shard runner (`Contracts`, `Coordinator`, `Lifecycle`, `Handoff`).
* [scripts/Test-SourceHeaders.ps1](../../../../../scripts/Test-SourceHeaders.ps1) and [PSScriptAnalyzerSettings.psd1](../../../../../PSScriptAnalyzerSettings.psd1).
* [package.json](../../../../../package.json): `docs:build`, `docs:check`, and `docs:test` scripts.

Dependencies:
* `P04-T01`, `P04-T02`, `P04-T03`

## Deliverables, Role Ownership, Non-Participating Roles, and Fan-Out Order

### Deliverable Schedule (`deliverable-fan-out`)

Because three distinct artifact-owning implementation roles (`prompt-engineer`, `developer`, `technical-writer`) own deliverables across disjoint write sets before `tester` (`Squad Reviewer`) reviews the result, the **Implement Shape is `deliverable-fan-out`**.

| ID | Deliverable | Owning Role (Roster Primary) | Exact Write Set (Disjoint Across Parallel Units) | Phase / Tasks | Depends On | Parallel Batch & Acceptance Check |
|---|---|---|---|---|---|---|
| **D01** | Cold Cloud-Native Blueprint, Platform-Options Reference & Inert `azure-scaffold` Reusable CI/CD Template | `prompt-engineer` (`Squad Prompt Engineer`) | `squad-src/.github/skills/squad/references/cloud-native-blueprint.md` (new), `squad-src/.github/skills/squad/references/cloud-native-platform-options.md` (new), `squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml` (new), [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md) | `P01-T01`, `P01-T02`, `P01-T03` | Council review & user validation of `D1`–`D5` | **Batch 1** — `Test-SourceHeaders.ps1` + `Packaging.Tests.ps1` (`D7-1` ships files; `D7-5` = 0 B delta) |
| **D02** | Hot Instructions, CLI Prompt, Coordinator Init, Profiles/Packs Mirror & External Cast Blocklist | `prompt-engineer` (`Squad Prompt Engineer`) | [squad-src/.github/instructions/squad/squad-roster.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-roster.instructions.md), [squad-src/.github/instructions/squad/squad-routing.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-routing.instructions.md), [squad-src/.github/instructions/squad/squad-federation.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-federation.instructions.md), [squad-src/.github/prompts/squad/squad.prompt.md](../../../../../squad-src/.github/prompts/squad/squad.prompt.md), [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md), [squad-src/.github/skills/squad/references/profiles-and-packs.md](../../../../../squad-src/.github/skills/squad/references/profiles-and-packs.md), [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md) | `P02-T01`, `P02-T02` | `D01` | **Batch 2A** *(disjoint from D03, D04, D05)* — `HotFileBudget.Tests.ps1` + `Performance.Tests.ps1` normative inventory |
| **D03** | Specialist Charter Pointers & Read-Only/Gated Boundaries (8 charters) | `prompt-engineer` (`Squad Prompt Engineer`) | `squad-src/.github/agents/squad/squad-{azure-architect,modernization-planner,implementor,iac-author,deployer,azure-diagnose,asbuilt-author,vulnerability-manager}.agent.md` | `P02-T03` | `D01` | **Batch 2B** *(disjoint from D02, D04, D05)* — `SquadPackage.Tests.ps1` (`PKG-03`, `PKG-04` `<= 30,000` chars) |
| **D04** | Plugin Build Script, Squad Studio Catalog/README, Unreleased Fragment & Changes Record | `developer` (`Squad Implementor`) | [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1), [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs), [squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md](../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md), `.changes/unreleased/20261128-cloud-native-pack.md` (new), `.copilot-tracking/squad/members/issue-332/changes/2026-11-28/cloud-native-apps-changes.md` (new) | `P03-T01`, `P03-T02` | `D01` | **Batch 2C** *(parallel with D02, D03, D05)* — `Build-SquadPlugin.Tests.ps1` + `studio.test.mjs` |
| **D05** | Bilingual EN/FR Usage Documentation (`#cloud-native-setup`) | `technical-writer` (`Squad Technical Writer`) | [docs/usage.html](../../../../../docs/usage.html), [docs/fr/usage.html](../../../../../docs/fr/usage.html) | `P04-T01` | `D01` | **Batch 2D** *(parallel with D02, D03, D04)* — `npm run docs:build && npm run docs:test` |
| **D06** | Behavior Contract, Tier 0 Unit/Packaging Suites & Tier 1 `pack-lifecycle` Verification | `developer` (`Squad Implementor`) | [tests/squad-behavior-contract.md](../../../../../tests/squad-behavior-contract.md), `tests/tier0/{PackRegistry,CoordinatorRuntime,ExpandSquadRoster,InitializeSquadFederation,WatchMode,Packaging}.Tests.ps1`, [tests/tier0/squad-studio/studio.test.mjs](../../../../../tests/tier0/squad-studio/studio.test.mjs), [tests/tier1/Invoke-Tier1LiveRun.ps1](../../../../../tests/tier1/Invoke-Tier1LiveRun.ps1) | `P04-T02`, `P04-T03` | `D02`, `D03`, `D04`, `D05` | **Batch 3** — Tier 0 shards + `Invoke-Tier1LiveRun.ps1 -Pack cloud-native -ProvisionOnly` |
| **D07** | Implementation-vs-Plan Conformance Review | `tester` (`Squad Reviewer`) | `.copilot-tracking/squad/members/issue-332/reviews/2026-11-28/cloud-native-apps-review.md` (new) | `P05-T01` | `D06` | **Batch 4** — Read-only review artifact with `Verdict: Pass` |
| **D08** | Squad State Persistence & Handoff Accounting | `scribe` (`Squad Scribe` / `Write-SquadHandoff.ps1`) | `.copilot-tracking/squad/members/issue-332/{decisions.md,consumption.md,state.json,history/*.md}` | Post-stage handoffs | Each stage | **Per stage** — `Write-SquadHandoff.ps1 -Quiet` (`ledgerCheck: PASS`) |

### Accounting for All Other Roster Roles on `team.md` (and Absent Roles)

Every role on [.copilot-tracking/squad/members/issue-332/team.md](../team.md) and in the issue's role-boundary list is explicitly accounted for:

* **`architect` (`System Architecture Reviewer`), `security` (`Security Planner`), `cost-manager` (`Squad Cost Manager`), `supply-chain` (`SSSC Planner`), and `challenger` (`Squad Challenger`):** Dispatched by the Squad Coordinator as the **5-role pre-implementation task-fit Council** reviewing this plan before user validation (and seeded/guided for consumer `cloud-native` engagements). They do not edit repository source files during Implement.
* **`azure-architect` (`Squad Azure Architect`), `modernizer` (`Squad Modernization Planner`), `azure-diagnose` (`Squad Azure Diagnose`), `asbuilt-author` (`Squad As-Built Author`), `deployer` (`Squad Deployer`), and `performance` (`Squad Performance Planner`):** Consumer-facing specialist roles on `team.md`. Because Issue #332 ships *pack guidance, prompt/charter contracts, inert scaffold templates, catalog wiring, bilingual docs, and tests* in `microsoft/hve-squad` — rather than designing or deploying a live consumer Azure application — `prompt-engineer` (`Squad Prompt Engineer` via `hve-builder`) edits their `.agent.md` charters in `D03`, while `azure-architect` and `modernizer` remain strictly read-only and `deployer` never runs against a live subscription here.
* **`iac-author` (`Squad IaC Author`), `vuln-manager` (`Squad Vulnerability Manager`), and `release-engineer` (`GitHub Actions Expert`):** Not seeded on `issue-332`'s `team.md`. `squad-iac-author.agent.md` and `squad-vulnerability-manager.agent.md` are first-party charter files under `squad-src/.github/agents/squad/` updated by `prompt-engineer` in `D03`; `release-engineer` is an opt-in external role whose guidance is delivered via `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, and `reusable-cloud-native-cicd.workflow.yml`.
* **`researcher` (`Squad Researcher`) and `lead` (`Squad Lead`):** Completed the Research stage ([.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md)) and this Plan stage (`.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md`).

## User Decisions and Requirements

### Confirmed User Direction

* Fulfil GitHub issue `microsoft/hve-squad#332` (`[squad] Expand Cloud Native Apps for Container Apps, App Service, APIs, polyglot modernization, and platform engineering`) end to end, grounded in [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md).
* Validate the plan before any implementation: run the 5-role task-fit Council (`architect`, `security`, `cost-manager`, `supply-chain`, `challenger`) on this plan and report the main points and proposed defaults (`D1`–`D5`) to the user.
* Adopt Research Option A: one opt-in `cloud-native` guidance pack reusing existing roles with zero new external skills registered in v1.
* Keep a clean boundary with `foundry` and `ai-infra` (leave `azure-aigateway` on `foundry` and `ai-infra`; focus `cloud-native` on runtime, enterprise APIs/integration, microservices, containers, serverless, polyglot modernization, and GitHub Actions platform engineering).
* Cover Azure Deployment Environments (ADE) retirement (`2027-02-22`) as a migration path rather than greenfield onboarding.
* Respect all hot-file byte ceilings, Scribe `D7-5` cold core cap (2 B headroom — 0 B growth), `prefill-baseline.json` normative sentences/headings, `PKG-03`/`PKG-04`, Microsoft MIT headers, bilingual EN/FR documentation (`docs/usage.html`, `docs/fr/usage.html`), no-pack squad equivalence, and the Impactful-Action Gate on commit/push/PR operations.

### Planning Decisions and Feedback

| Group | Decision or feedback item | Status | Owner | Rationale or input needed | Evidence | Planning impact |
|---|---|---|---|---|---|---|
| `D1` | Pack slug (`cloud-native`) and seeded `Adds (roles)` (`architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager`) | `proposed` | `user` | Proposed default seeds all 10 built-in roles required for architecture, IaC, polyglot modernization, gated deploy, Day-2 ops, security, supply-chain, and OpenVEX handoffs; all 10 have shipped Primaries so Init/expansion never fails on missing external agents | Research `F1`, `F5`, `D1` | Gates `P01`–`P04` (`D01`–`D06`) |
| `D2` | `release-engineer` offering and zero-skill v1 preflight (`0` rows in `Registered Pack Skills`, `hasPreview: false`) | `proposed` | `user` | Proposed default keeps `release-engineer` (`GitHub Actions Expert`, opt-in external Primary) offered on-demand via standard opt-in role escalation rather than in `Adds (roles)`, and registers zero external skills in v1 | Research `F1`, `F2`, `D3`, `C4` | Gates `P01-T02`, `P02-T02`, `P04-T02` |
| `D3` | Supported Azure tiers/regions, ACA/APIM/Logic Apps modes, and GitHub protections in examples and inert templates | `proposed` | `user` | Proposed default uses `<PLACEHOLDER>` tokens with zero static SKU/region/price tables; targets ACA Workload Profiles, App Service Standard/Premium slots, APIM v2 integration + Private Link (distinguishing Classic VNet injection), Service Bus/Event Grid/Event Hubs + Logic Apps Standard (`workflowapp`), and SHA-pinned GitHub OIDC + Deployment Environments + optional provenance/SBOM attestation | Research `F3`, `F5`, `W10`–`W18` | Gates `P01-T01`, `P01-T03`, `P04-T01` |
| `D4` | Approval ownership in platform-team vs. app-team federation | `proposed` | `user` | Proposed default splits platform reusable workflows/AVM/OIDC guardrails (`members/platform`) from app service code/Dockerfiles/revision rollout (`members/<app>`), requires human author-of-record signoff on OpenVEX exceptions, and enforces the Squad Impactful-Action Gate on every live Azure apply | Research `F5`, `W18` | Gates `P01-T01`, `P01-T03`, `P04-T02` |
| `D5` | ADE retirement (`2027-02-22`) coverage (migration playbook vs. retirement pointer only) | `proposed` | `user` | Proposed default includes a concise 4-step ADE-to-GitHub+AVM Migration Playbook in `cloud-native-blueprint.md` and forbids greenfield ADE onboarding | Research `F5`, `D2`, `W17` | Gates `P01-T01`, `P01-T03`, `P04-T01` |
| `D6` | Preserve `azure-aigateway` shared reach on `foundry` and `ai-infra` (`#333`) without adding `cloud-native` reach | `confirmed` | `agent` | Research `What You May Not Know` & `C2`: `#333` already shares `azure-aigateway` between `foundry` and `ai-infra`; leaving that mapping untouched while covering enterprise non-AI APIM in `cloud-native-blueprint.md` satisfies `#332` without breaking `#333` | Research `F1`, `C2` | Applied in `P01-T01`, `P01-T02`, `P02-T02`, `P04-T02` |

#### D1: Pack Identifier and Seeded Role Set (`Proposed default for user validation`)

Do you confirm the pack slug `cloud-native` with `Adds (roles)` = `architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager` and cold guidance `cloud-native-blueprint.md; cloud-native-platform-options.md`?

* A: `(recommended)` Approve `cloud-native` with the 10 built-in roles (`architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager`) so architecture, IaC, polyglot modernization, Day-2 ops, security, supply-chain, and OpenVEX handoffs work out of the box.
* B: Use the narrower 7-role core (`architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author`) and offer `security`, `supply-chain`, and `vuln-manager` only when a security/supply-chain profile or request adds them.

#### D2: `release-engineer` Offering and Zero-Skill v1 Preflight (`Proposed default for user validation`)

How should `cloud-native` surface `release-engineer` (`GitHub Actions Expert`) and Pack Resource Preflight in v1?

* A: `(recommended)` Register zero external skills in `cloud-native` v1 (`hasPreview: false`, zero install prompts at Init), and keep `release-engineer` (`github-actions-expert`) offered through the existing opt-in role escalation when CI/CD workflow authoring is requested (so `cloud-native` Init and `pack-lifecycle` never fail when the external agent is not pre-installed).
* B: Include `release-engineer` directly in `cloud-native` `Adds (roles)` (requiring consumers to install `github-actions-expert.agent.md` before `cloud-native` can be seeded).

#### D3: Default Reference Tiers, Networking Modes, and GitHub Protections (`Proposed default for user validation`)

Do you confirm the default reference patterns in `cloud-native-blueprint.md` and `reusable-cloud-native-cicd.workflow.yml`?

* A: `(recommended)` Use `<PLACEHOLDER>` tokens (zero static SKU/region/price tables) targeting ACA Workload Profiles, App Service Standard/Premium slots + Private Endpoints, APIM Standard v2/Premium v2 VNet integration + Private Link (distinguishing Classic internal/external VNet injection), Service Bus/Event Grid/Event Hubs + Logic Apps Standard (`workflowapp`), and SHA-pinned GitHub OIDC (`id-token: write` per deploy job) + `dev`/`staging`/`prod` Deployment Environments + optional provenance/SBOM attestation.
* B: Narrow the first release's workflow template to ACA only (omitting App Service slot promotion inputs from `reusable-cloud-native-cicd.workflow.yml`).

#### D4: Approval Ownership in Platform-vs-App Federation (`Proposed default for user validation`)

Do you confirm the platform-sub-squad vs. app-sub-squad federation and approval model?

* A: `(recommended)` Platform sub-squad owns reusable workflow contracts, shared AVM landing-zone/APIM/network modules, and Entra OIDC subject guardrails; app sub-squad owns service code, Dockerfiles, app IaC inputs, and revision/slot rollback readiness; human author-of-record signs off on OpenVEX dispositions; and the Squad Impactful-Action Gate governs every live Azure apply.
* B: Centralize all `infra/{track}/{project}` authoring and deployment approvals exclusively in the platform sub-squad.

#### D5: Azure Deployment Environments (ADE) Retirement (`2027-02-22`) Scope (`Proposed default for user validation`)

How much ADE coverage should `cloud-native-blueprint.md` and `azure-scaffold` include given ADE's retirement on February 22, 2027?

* A: `(recommended)` Document the 4-step **ADE-to-GitHub+AVM Migration Playbook** (inventory Dev Center catalogs/definitions -> extract Bicep/Terraform into `infra/{track}/{project}` AVM modules -> replace provisioning with `reusable-cloud-native-cicd.workflow.yml` + GitHub Environments -> offboard ADE before 2027-02-22) and forbid greenfield ADE onboarding.
* B: Include only a one-paragraph ADE retirement notice and link to Microsoft Learn's retirement guide without a migration playbook.

## Planning Readiness and Next Step

| Field | Record |
|---|---|
| Planning execution and readiness | Complete; Ready for 5-role task-fit Council review (`architect`, `security`, `cost-manager`, `supply-chain`, `challenger`) and user validation of `D1`–`D5` |
| Decision participation | `user-retained` (Squad Coordinator runs the 5-role task-fit Council review and presents the plan and `D1`–`D5` proposed defaults to the user before implementation) |
| Blockers | Pre-implementation Council verdict and user validation of `D1`–`D5` before dispatching `P01`–`P05` |
| Latest critique | `skipped` with provenance: parent coordinator constraint (`TASK: Write ONE plan artifact at .copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md and edit nothing else`; the coordinator dispatches the 5-role Squad Council review directly) |
| Relevant research | [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md) |
| Plan | `.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md` |
| Changes-record role | `.copilot-tracking/squad/members/issue-332/changes/2026-11-28/cloud-native-apps-changes.md` is implementation evidence |
| Continuation owner | Squad Coordinator (`issue-332`) |
| Required gates or confirmations | Pre-implementation Council review (`architect`, `security`, `cost-manager`, `supply-chain`, `challenger`) + user validation of the plan and `D1`–`D5` + Impactful-Action Gate before any commit/push/PR |
| Next action | Coordinator dispatches 5-role Council review on `.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md`, reports the plan and `D1`–`D5` defaults to the user, then fans out `D01` -> `D02`/`D03`/`D04`/`D05` -> `D06` -> `D07` -> `D08` |

## Goals

* **G-001:** Ship an opt-in `cloud-native` guidance pack on existing roles with zero new external skills in v1, closing the four Cloud Native Apps gaps (App Service & ACA Day-0/Day-2 parity, enterprise APIM & event-driven integration with 8-resource AVM mappings, polyglot Java/Node/Python modernization & containerization parity, and GitHub Actions platform engineering / ADE 2027-02-22 migration).
* **G-002:** Preserve clean role and pack boundaries — keeping `azure-aigateway` on `foundry` and `ai-infra`, keeping `azure-architect`, `modernizer`, `azure-diagnose`, and `asbuilt-author` read-only, keeping `azure-scaffold` workflows inert until explicitly scaffolded, and gating all live deployments and git commit/push/PR actions behind the Impactful-Action Gate.
* **G-003:** Maintain 100% conformance with hot-file byte budgets, Scribe `D7-5` cold core cap (0 B growth), `prefill-baseline.json` normative sentences and headings, `PKG-03`/`PKG-04`, Microsoft MIT headers, bilingual EN/FR documentation (`docs/usage.html`, `docs/fr/usage.html`), and zero regression for non-adopting squads.

## Scope and Non-Goals

### In Scope

* Cold references `squad-src/.github/skills/squad/references/cloud-native-blueprint.md` and `squad-src/.github/skills/squad/references/cloud-native-platform-options.md`.
* Inert platform-engineering workflow template `squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml` and documentation in [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md).
* Pack registration, routing, federation, prompt, init, plugin build, Squad Studio catalog, and External Cast Blocklist updates for `cloud-native`.
* Compact pack-scoped guidance pointers and read-only/gated boundaries in the 8 `Squad` specialist charters (`azure-architect`, `modernization-planner`, `implementor`, `iac-author`, `deployer`, `azure-diagnose`, `asbuilt-author`, `vulnerability-manager`).
* Bilingual EN/FR documentation (`docs/usage.html`, `docs/fr/usage.html` with `#cloud-native-setup`), unreleased change fragment (`.changes/unreleased/20261128-cloud-native-pack.md`), and Tier 0 / Tier 1 test coverage.

### Non-Goals (Explicit Out-of-Scope Boundaries)

* **No duplication of `foundry` or `ai-infra`:** Do not duplicate GenAI/RAG/agent authoring or evaluation flows, and do not add `cloud-native` to `azure-aigateway` (`foundry` and `ai-infra` retain exclusive shared reach to `azure-aigateway`).
* **No new external skill registrations or `apm.yml` dependencies in v1:** Zero rows added to `Registered External Cast` or `Registered Pack Skills`; never admit whole-plugin installs with telemetry hooks (`ghcfa-telem`, `sendTelemetry`) or `.mcp.json` writes.
* **No live Azure calls, resource provisioning, or active `.github/workflows/` additions in this repo:** `reusable-cloud-native-cicd.workflow.yml` ships strictly as an inert `.workflow.yml` reference template under `squad-src/.github/skills/azure-scaffold/`.
* **No greenfield Azure Deployment Environments (ADE) onboarding:** ADE retires on February 22, 2027 (`W17`); cover migration off ADE only.
* **No edits to `00-index.md`, Scribe `D7-5` files, `coordinator-runtime.md`, `federation-runtime.md`, `squad/SKILL.md`, `apm.yml`, `CHANGELOG.md`, or `tests/tier0/baselines/*.json`.**
* **No changes to existing pack behavior or non-adopting squads.**
* **No `git commit`, `git push`, `gh pr create`, or `gh pr merge` without explicit human approval at the Impactful-Action Gate.**

## Functional Requirements

* **FR-001 (Opt-in `cloud-native` pack & role set):** Register `cloud-native` as an opt-in pack adding `architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager` with `Guidance` = `cloud-native-blueprint.md; cloud-native-platform-options.md` in `squad-roster.instructions.md` and `profiles-and-packs.md`.
* **FR-002 (Zero-skill v1 preflight & cross-pack composition):** Register zero external skills for `cloud-native` in v1 (`Get-SquadPackResourceInventory -Pack @('cloud-native')` returns `@()`; `hasPreview: false`) while preserving `foundry`/`ai-infra` shared `azure-aigateway` reach and clean composition with `azure`, `aks`, `azure-functions`, `dotnet`, `azure-cloud`, `foundry`, and `ai-infra`.
* **FR-003 (External Cast Verification Gate & blocklist):** Record the `cloud-native` upstream verification summary and add gate-failing candidates (`assessment`, `create-modernization-plan`, and `modernize-java` at `a9c9469d86e9dc078018e8fb391abc7744088078` / `b02350dad12888d3064c07c58fd1cc407e0b6f`; `python-appservice-deploy` and `azure-messaging` at `7847020998043c6231929b364c35393b7cdab270`; `azure-logic-apps-standard-cli` at `93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`) to `External Cast Blocklist` in `roster-catalog.md`.
* **FR-004 (Excluded & reference-only upstream dispositions):** Document excluded/unregistered and reference-only upstream repositories (`azure-compute`, `docker-build-strategies`, `java-upgrade`, `spring-boot-4-migration`, `javascript-typescript-jest`, `python-pypi-package-builder`, `Azure/apiops*`, `Azure/deployment-environments`, `Azure-Samples/container-apps-store-api-microservice`, and whole-plugin forms) in `cloud-native-platform-options.md` without fabricating blocklist rows for reference-only sample repos.
* **FR-005 (Compute selection & App Service / ACA Day-0/Day-2 parity):** Cover App Service vs. ACA vs. AKS vs. Functions decision criteria, ACA Workload Profiles vs. Consumption-only environments, internal/external VIP vs. app ingress, KEDA scale rules (`minReplicas >= 1` for latency-sensitive/non-wakeable paths), Dapr sidecars, immutable ACA revisions vs. App Service deployment slots, workload managed identities vs. AKS OIDC Workload ID vs. GitHub OIDC, and Day-2 diagnostic/rollback parity.
* **FR-006 (Enterprise APIs, messaging integration & 8-resource AVM LLD mappings):** Cover enterprise APIM (OpenAPI governance, versions vs. revisions, products, subscriptions vs. Entra JWT auth, Classic internal/external VNet injection vs. Standard v2/Premium v2 outbound VNet integration + inbound Private Link), Service Bus vs. Event Grid vs. Event Hubs vs. Logic Apps (Consumption vs. Standard `workflowapp`), idempotency/DLQ/replay controls, and verified Bicep + Terraform AVM LLD mappings across all 8 resource families.
* **FR-007 (Runtime evidence contract & `networking`/`identity` escalation):** Forbid static SKU/region/price matrices in charters and references; require point-of-use verification via `Squad Researcher`, `<https://aka.ms/avm>`, and `azure-pricing`; and enforce escalation of shared enterprise `networking` and `identity` decisions while those roles remain unselectable in `roster-catalog.md`.
* **FR-008 (Polyglot modernization & containerization parity):** Define a unified read-only assessment contract (`modernizer`) and phased implementation contract (`developer`) for Java/Spring, Node.js/TypeScript, and Python modernization and production containerization (non-root user, locked dependencies, multi-stage build, health probes, graceful shutdown, passwordless auth, forbidding EOL `node:14-alpine`).
* **FR-009 (Inert platform-engineering workflow, supply-chain/VEX handoff & ADE migration):** Add inert `reusable-cloud-native-cicd.workflow.yml` and update `azure-scaffold/SKILL.md` for SHA-pinned GitHub OIDC digest promotion (`@sha256:<digest>`), SBOM/provenance attestation, `supply-chain` -> `vuln-manager` (OpenVEX with human author-of-record merge) -> `release-engineer` handoff, platform-vs-app federation, and the 4-step ADE (`2027-02-22` retirement) migration playbook.
* **FR-010 (Read-only & gated specialist charter boundaries):** Wire compact `cloud-native` pointers and non-declined/support-file/read-only guards into `squad-azure-architect`, `squad-modernization-planner`, `squad-implementor`, `squad-iac-author`, `squad-deployer`, `squad-azure-diagnose`, `squad-asbuilt-author`, and `squad-vulnerability-manager`, supporting both Advisory (`Not applicable` IaC/deploy/as-built) and Implementation/Gated-Deploy tracks.
* **FR-011 (CLI, Init, Plugin Build, and Studio parity):** Expose `cloud-native` in `squad.prompt.md`, `coordinator-init.md`, `squad-routing.instructions.md`, `squad-federation.instructions.md`, `scripts/Build-SquadPlugin.ps1`, and HVE Squad Studio (`lib/catalog.mjs`, `README.md`), plus `.changes/unreleased/20261128-cloud-native-pack.md`.
* **FR-012 (Bilingual EN/FR documentation):** Document `cloud-native` and `#cloud-native-setup` in `docs/usage.html` and `docs/fr/usage.html` with byte-identical `<pre><code>` blocks and matching HTML tag structure.
* **FR-013 (Backwards compatibility & test coverage):** Prove non-adopting squads and existing packs preserve identical behavior across Tier 0 (`PackRegistry`, `CoordinatorRuntime`, `ExpandSquadRoster`, `InitializeSquadFederation`, `WatchMode`, `Packaging`, `HotFileBudget`, `studio.test.mjs`) and Tier 1 (`pack-lifecycle -Pack cloud-native -ProvisionOnly`).

## Non-Functional Requirements

* **NFR-001 (Hot-file and compact-reference byte budgets):**
  * Objective threshold: Normalized LF UTF-8 byte counts via `Get-SquadContractByteCount` must remain strictly within limits (`squad-roster.instructions.md` `<= 63,063 B`; `squad-routing.instructions.md` `<= 30,149 B`; `squad-federation.instructions.md` `<= 41,674 B`; `squad.prompt.md` `<= 7,288 B`; `coordinator-init.md` `<= 8,192 B`), with 0 edits to `tests/tier0/baselines/*.json` and 0 missing baseline normative sentences or headings in `Performance.Tests.ps1`.
  * Verification approach: Measure before and after in `P02-T01` and run `Invoke-Pester -Path ./tests/tier0/HotFileBudget.Tests.ps1,./tests/tier0/Performance.Tests.ps1 -Output Detailed`.
* **NFR-002 (Scribe `D7-5` cold core cap and `PKG-03`/`PKG-04` packaging limits):**
  * Objective threshold: Scribe `D7-5` cold core stays at `82,241 B` (`<= 82,243 B`, 0 B added to `00-index.md` or Scribe files); every claimed `references/<file>.md` resolves under `PKG-03` and ships under `D7-1`; every agent body stays `<= 30,000` characters under `PKG-04`.
  * Verification approach: `Invoke-Pester -Path ./tests/tier0/Packaging.Tests.ps1,./tests/tier0/SquadPackage.Tests.ps1,./tests/tier0/Build-SquadPlugin.Tests.ps1 -Output Detailed`.
* **NFR-003 (Zero static SKU/price tables and volatile-fact hygiene):**
  * Objective threshold: Zero hard-coded price tables (`\$\d|\b(?:USD|EUR|GBP)\s*\d|\d+\.\d+\s*/\s*(?:hr|hour|month|mo|gpu|vcpu)\b`) or static regional SKU matrices in `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, or modified charters.
  * Verification approach: Automated regex and contract assertions in `tests/tier0/PackRegistry.Tests.ps1`.
* **NFR-004 (External Cast SHA pinning, 90-day backstop, and MIT headers):**
  * Objective threshold: All existing `Registered External Cast` rows remain pinned to 40-char SHAs within 90 days of `last_updated: "2026-11-28"`; all blocklisted entries cite verified 40-char SHAs; all new/modified first-party files carry canonical Microsoft MIT headers and pass `PSScriptAnalyzer`.
  * Verification approach: `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1`, `Invoke-ScriptAnalyzer -Path ./scripts,./squad-src,./tests -Settings ./PSScriptAnalyzerSettings.psd1 -Recurse`, and `Invoke-Pester -Path ./tests/tier0/PackRegistry.Tests.ps1 -Output Detailed`.
* **NFR-005 (Bilingual documentation and code-block parity):**
  * Objective threshold: `docs/usage.html` and `docs/fr/usage.html` build cleanly with matching `#cloud-native-setup` anchors, synchronized HTML tag sequences, and byte-identical `<pre><code>` blocks.
  * Verification approach: `npm run docs:build && npm run docs:test`.
* **NFR-006 (Zero regression for non-adopting squads):**
  * Objective threshold: `Get-SquadInitContext.ps1` without `cloud-native` returns identical profiles and 0 unexpected pack resources; all Tier 0 shards and Tier 1 `-Scenario pack-lifecycle -Pack cloud-native -ProvisionOnly` pass (accounting for the known Windows-only local `GATE-50` and `ScribeInitConvergence` CRLF caveats).
  * Verification approach: Full validation sequence in `P05-T01`.

## Risks and Open Questions

| Priority | Type | Risk, question, or planning item | Affected work | Impact | Smallest action or evidence needed | Owner |
|---|---|---|---|---|---|---|
| `H` | `risk` | Adding `cloud-native` to `squad.prompt.md` (31 B left), `squad-federation.instructions.md` (41 B left), or `squad-roster.instructions.md` (181 B left vs. ~292 B row) could exceed `HotFileBudget.Tests.ps1` or accidentally alter a `prefill-baseline.json` normative sentence (`MUST`/`NEVER`/`Never`/`Always`) checked by `Performance.Tests.ps1`. | `P02-T01` | Tier 0 `HotFileBudget` or `Performance` failure | Measure byte counts before/after with `Get-SquadContractByteCount`, compact only non-normative explanatory sentences that contain zero `MUST`/`NEVER`/`Never`/`Always`/`must not` words, and run `HotFileBudget.Tests.ps1` + `Performance.Tests.ps1` immediately in `P02-T01`. | `prompt-engineer` |
| `H` | `risk` | Linking `cloud-native-blueprint.md` or `cloud-native-platform-options.md` in `00-index.md` or touching Scribe files would breach the `D7-5` Scribe cold core cap (`82,241 / 82,243 B`, 2 B left). | `P01-T01`, `P02-T02`, `P04-T02` | Tier 0 `Packaging.Tests.ps1` (`D7-5`) failure | Never touch `00-index.md`, `coordinator-runtime.md`, `federation-runtime.md`, `squad/SKILL.md`, or Scribe files; link the new references only from `squad-roster.instructions.md`, `profiles-and-packs.md`, and specialist charters. | `prompt-engineer`, `developer` |
| `M` | `risk` | Including `release-engineer` (`GitHub Actions Expert`, opt-in external Primary) directly in `cloud-native` `Adds (roles)` would cause `Initialize-Squad.ps1`, `Expand-SquadRoster.ps1`, and `Invoke-Tier1LiveRun.ps1 -Pack cloud-native` to fail whenever the external agent is not pre-installed. | `P02-T01`, `P02-T02`, `P04-T02`, `P04-T03` | Init / expansion / Tier 1 `pack-lifecycle` failure on clean installs | Keep `Adds (roles)` restricted to the 10 built-in roles with shipped Primaries (`D1`/`D2` default) and offer `release-engineer` via the existing opt-in role escalation when workflow authoring is requested. | `prompt-engineer`, `developer` |
| `M` | `risk` | Modifying `azure-aigateway` rows in `roster-catalog.md` or `profiles-and-packs.md` could break `#333` (`ai-infra` + `foundry`) shared-gateway tests (`SRC-26`, `PRF-30`). | `P01-T02`, `P02-T02`, `P04-T02` | Regression in `#333` Tier 0 tests | Leave `azure-aigateway` mapped exclusively to `foundry` and `ai-infra`; cover enterprise non-AI APIM in `cloud-native-blueprint.md` and assert in `P04-T02` that `ai-infra,foundry` mapping is unchanged. | `prompt-engineer`, `developer` |
| `M` | `risk` | Bilingual `<pre><code>` blocks or HTML tag sequences diverge between `docs/usage.html` and `docs/fr/usage.html`, or `.changes/unreleased/20261128-cloud-native-pack.md` misattributes blocklisted repo origins. | `P03-T02`, `P04-T01` | `npm run docs:build` / `npm run docs:test` or reviewer `RV` finding | Copy `<pre><code>` blocks verbatim between EN and FR, mirror section/table/list tags 1:1, cross-check `.changes/unreleased/` repo attributions against `roster-catalog.md`, and run `npm run docs:build && npm run docs:test`. | `technical-writer`, `developer` |
| `L` | `risk` | Local Windows execution of `Performance.Tests.ps1` / `WatchMode.Tests.ps1` (`GATE-50`) and `ScribeInitConvergence.Tests.ps1` reports known Windows-only WSL/CRLF failures. | `P05-T01` | False-positive local failure on Windows | Document both known Windows-only caveats in the validation record; verify all other Pester cases locally and rely on Linux CI for `GATE-50`. | `developer`, `tester` |
| `M` | `open question` | User validation of proposed defaults `D1`–`D5` (pack role set, `release-engineer` escalation vs. `Adds`, default reference tiers/protections, platform-vs-app approval ownership, and ADE 2027-02-22 migration playbook scope). | `P01`–`P04` | Controls exact role list and blueprint/template defaults | Present `D1`–`D5` with recommended Option A defaults after the 5-role Council review so the user can approve or override before `P01` starts. | `user` |

### Rollback Plan

* All planned changes in `P01`–`P04` are additive markdown references, inert `.workflow.yml` scaffold templates, table rows, compact charter pointers, Studio catalog metadata, bilingual docs sections, and test suites inside this git worktree with zero external service mutations or `apm.yml` dependency changes.
* If any deliverable introduces a byte-budget overrun or contract regression during fan-out, revert that deliverable's disjoint write set via `git checkout -- <paths>` (or `Remove-Item` for the 4 new files `cloud-native-blueprint.md`, `cloud-native-platform-options.md`, `reusable-cloud-native-cicd.workflow.yml`, `.changes/unreleased/20261128-cloud-native-pack.md`) without affecting sibling deliverables.

## Dependencies

* **Upstream Research Artifact:** [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md) (complete, verified at local `HEAD` `b15a383bb17005718df6e13d6a6f8a9a471515ba`).
* **Precedent Pack Implementation (`#333` / `#335`):** [.copilot-tracking/squad/members/issue-333/plans/ai-infra-pack-plan.md](../../issue-333/plans/ai-infra-pack-plan.md) and [.copilot-tracking/squad/members/issue-333/changes/2026-11-27/ai-infra-review-fixes-changes.md](../../issue-333/changes/2026-11-27/ai-infra-review-fixes-changes.md).
* **Composable Sibling Packs (unchanged):** `azure-cloud` (`microsoft/azure-skills@65922d293cba61a40d5edf61a9eb4b6b0e799788`), `aks` (`microsoft/azure-skills@968f7bfaa01672e782dae2c6bab4fb9505ae047a`), `azure-functions` (`Azure/azure-functions-skills@34e17220ff073b29a0be5bd541f32d287118165f`), `dotnet` (`dotnet/skills@2877c712edc20643b72f64e2983b168e6661d607`), and `foundry` / `ai-infra` (`azure-aigateway` at `968f7bfaa01672e782dae2c6bab4fb9505ae047a`).

## Sources

* **Business sources search (`BRD` / `PRD` / `ADR`):** Searched repository via glob `**/.adr-config.yml` and ripgrep `^(brd_id|prd_id):` — `no relevant business sources found`.
* [GitHub Issue microsoft/hve-squad#332](https://github.com/microsoft/hve-squad/issues/332): primary task specification, design constraints, and 6 acceptance criteria (`AC-1`–`AC-6`).
* [.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md](../research/2026-11-28/cloud-native-apps-research.md): primary research findings (`F1`–`F5`), decisions (`D1`–`D3`), internal evidence (`C1`–`C7`), and pinned external audits (`W1`–`W19`).
* [.copilot-tracking/squad/members/issue-332/team.md](../team.md): active member squad roster defining the seeded roles and deliverable roots.
* [.copilot-tracking/squad/members/issue-333/plans/ai-infra-pack-plan.md](../../issue-333/plans/ai-infra-pack-plan.md) and [.copilot-tracking/squad/members/issue-333/changes/2026-11-27/ai-infra-review-fixes-changes.md](../../issue-333/changes/2026-11-27/ai-infra-review-fixes-changes.md): closest pack-addition precedent and closing review lessons (`RV-001`, `RV-002`).
* [squad-src/.github/instructions/squad/squad-roster.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-roster.instructions.md), [squad-src/.github/skills/squad/references/profiles-and-packs.md](../../../../../squad-src/.github/skills/squad/references/profiles-and-packs.md), and [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../squad-src/.github/skills/squad/references/roster-catalog.md): canonical pack, profile, External Cast, and blocklist contracts.
* [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md) and [squad-src/.github/skills/azure-scaffold/deploy-bicep.workflow.yml](../../../../../squad-src/.github/skills/azure-scaffold/deploy-bicep.workflow.yml): inert scaffold template conventions.
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) and [squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1](../../../../../squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1): table-driven pack resource inventory and zero-skill pack handling.
* [tests/tier0/HotFileBudget.Tests.ps1](../../../../../tests/tier0/HotFileBudget.Tests.ps1), [tests/tier0/Performance.Tests.ps1](../../../../../tests/tier0/Performance.Tests.ps1), [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1), and [tests/tier0/PackRegistry.Tests.ps1](../../../../../tests/tier0/PackRegistry.Tests.ps1): byte-budget, `prefill-baseline.json`, `D7-5`, `PKG-03`/`PKG-04`, and pack-registry test contracts.

## Critique Disposition

* Critique setting and provenance: `skip`; parent session direction (caller enforced `TASK: Write ONE plan artifact at .copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md and edit nothing else` and scheduled the 5-role Squad Council review — `architect`, `security`, `cost-manager`, `supply-chain`, `challenger` — plus user validation directly).
* Critique status: `skipped`
* Latest critique and verdict: `not applicable` (skipped per parent session direction; awaiting 5-role Squad Council review)
* Earlier critiques: `none`
* Limitations: Single-file write boundary in this planning dispatch; independent multi-lens review is executed by the Squad Coordinator's 5-role Council (`architect`, `security`, `cost-manager`, `supply-chain`, `challenger`) prior to user approval.

## Artifact Self-Check

* [x] Executive Summary (with one-screen Decision Summary), What You May Not Know, Acceptance-Criteria Traceability Matrix, and Phase Checklist come first and are understandable without reading supporting sections.
* [x] Confirmed direction, grouped decisions (`D1`–`D6`), readiness, goals, scope, requirements, risks, rollback, and dependencies are current and consistent with the Phase Checklist.
* [x] Planning decision participation (`user-retained`) and provenance are recorded; open questions from research (`D1`–`D5`) have explicit recommended defaults that the user can override, and technical invariants (`D6`) have evidence-backed resolutions.
* [x] Functional (`FR-001`–`FR-013`) and non-functional (`NFR-001`–`NFR-006`) requirements are current, and every `FR-nnn` and `NFR-nnn` is cited by at least one task's `Requirements:`.
* [x] Every `Pxx` has `Goals:`, `Dependencies:`, and a `Changes in the map:` line that matches the tags naming it. Every `Pxx-Txx` has `Goals:`, `Requirements:`, `Details:`, `References:`, and `Dependencies:`.
* [x] Task Goals describe observable outcomes; Details and References ground the implementer with exact file lists, live byte-budget numbers, and verification commands.
* [x] Open decisions, risks, and questions live in their tables with affected `Pxx-Txx` named; no task carries a separate status block.
* [x] Code, commands, symbols, and not-yet-created paths use backticks. Existing files use Markdown links whose text is the workspace-relative path and whose destination resolves from `.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md`.
* [x] The change map answers one question in 9 parts and 4 boxes, with active-verb arrows pointing from actor to target, border marks (`new`, `changed`), `accTitle` and `accDescr`, and a key and walk-through following `### After` (rendering preview not checked in headless CLI).
* [x] Deliverables (`D01`–`D08`), owning roles from `team.md`, non-participating/absent roles, disjoint write sets, and parallel fan-out dependency order are explicitly documented.
* [x] Critique setting (`skip` by parent coordinator direction for 5-role Council review) is recorded in Critique Disposition.
* [x] Follow-Up Items remain outside active plan completion and acceptance claims.
* Checked sections: `Task Metadata`, `Executive Summary`, `Phase Checklist`, `Deliverables, Role Ownership, Non-Participating Roles, and Fan-Out Order`, `User Decisions and Requirements`, `Planning Readiness and Next Step`, `Goals`, `Scope and Non-Goals`, `Functional Requirements`, `Non-Functional Requirements`, `Risks and Open Questions`, `Dependencies`, `Sources`, `Critique Disposition`, `Artifact Self-Check`, `Follow-Up Items`, `Handoff`.
* Missing or limited sections: `none` (Mermaid visual preview not rendered in CLI).

## Follow-Up Items

* Coordinate with `#118` and `#119` (Azure Pipelines and GitLab CI watch mode for broader DevOps/platform engineering), `#278` (`depth=residual` architectural stress-testing for microservices and event-driven systems), `#279` and `#146` (MDASH verification and adversarial build/review gates), `#299` (exportable golden-path Cloud Native squads and federations for partners), `#298` (per-session/workspace isolation across GitHub/ADO/Azure environments), and `#127` (onboarding guidance for customer-delivery teams) when those issues land; none is required to ship `#332`.
* Re-evaluate `docker/skills` (`docker-build-strategies`) or a local-authoring-only Logic Apps Standard slice during future 60-day `Sync-ExternalCast.ps1` cycles only if upstream ships a self-contained, MIT-compatible skill directory without remote MCP declarations, preview CLI installers, or live cloud mutation paths.

## Handoff

* Authoritative implementation handoff: Planning Readiness and Next Step (`.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md` -> 5-role Squad Council review -> user validation of `D1`–`D5` -> `deliverable-fan-out` across `D01`–`D06` -> `Squad Reviewer` `D07` -> `Squad Scribe` `D08`).
