<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Task Research: Cloud Native Apps (#332)

Date: 2026-11-28 (caller-supplied). Researcher: Squad Researcher. Mode: convergence for an advisory recommendation only; no planning or implementation.

## Executive Summary

1. Recommend an explicit `cloud-native` guidance pack on existing roles; add neither a profile nor a role.
2. Keep the first release free of new external skills; use pinned supplier evidence to write local guidance.
3. Use App Service for managed web/API hosting, Container Apps for managed container services/jobs, AKS when Kubernetes control is needed, and Functions for trigger/binding-centric code.
4. Distinguish Container Apps workload-profile environments from legacy Consumption-only environments; ingress, networking, scaling, and revision settings are separate choices.
5. Use workload managed identities on Container Apps/App Service; distinguish AKS pod Workload ID and GitHub-to-Azure OIDC.
6. Make Day-2 evidence and scenario-specific rollback part of design parity; use ACA revisions and App Service slots where supported.
7. Cover enterprise APIM products, subscriptions, policies, and tier-specific private connectivity, not AI policies.
8. Leave `azure-aigateway` on the existing `foundry`/`ai-infra` paths, preserving shared selection and declines.
9. Choose Service Bus for brokered work, Event Grid for discrete notifications, Event Hubs for streams, and Logic Apps for connector orchestration.
10. Verified the requested eight Bicep AVM IDs and Terraform counterparts; Standard Logic Apps uses the Web site/plan shape, not the Consumption workflow resource.
11. Give Java/Spring, Node/TypeScript, and Python one modernization assessment and delivery contract with language-specific checks.
12. Keep reusable workflows inert until requested; promote one verified digest using per-environment OIDC and approvals.
13. ADE retires February 22, 2027: document migration for existing consumers, not greenfield onboarding.
14. The Scribe cold core has 2 bytes free; roster, route, federation and squad invocation have 181/170/41/31 bytes respectively.
15. Evidence supports planning a no-new-skill v1; no changes, installations, admissions, external approvals, or tests of a future implementation were performed.

## What You May Not Know

The nearest precedent, #333, **already** extended `azure-aigateway` reach from `foundry` to `ai-infra`. Reading the issue literally as “Foundry only” and removing that reach would break another pack; the applicable boundary is **no additional Cloud Native reach**. Also, the Azure-curated `azure-compute` skill is a VM/VMSS router, and `azure-messaging` has neither its own support files nor a standalone non-MCP workflow. Their names are misleading for these gaps. Finally, the shipping guidance for ADE explicitly directs users to migrate before retirement (C1–C3, W2, W17).

## Findings

### F1 — The AI infrastructure precedent establishes the registration and delivery surface

**Q1/Q4 · evidence-backed · high confidence.** Git `show --stat` on `b15a383` (#335 for #333), `034f519` (#282), `e81ee05` (#266), and `375eb1b` (#261) shows separate cold guidance, a reused role set, consistent registry/discovery paths and localized docs. The #333 plan, change, test-change, review, and council records are useful corroboration, not measurements of this checkout. `Get-SquadInitData` derives tables from Markdown; no separate hard-coded production `PackRegistry` was found. An empty pack-to-skill mapping produces no skill resources; the pack/role selection still exists. Evidence: C1–C6.

| Checklist | Exact paths and contract | Applicability |
|---|---|---|
| Canonical pack, cues and ownership | `squad-src/.github/instructions/squad/squad-roster.instructions.md` (`Squad Packs`, selection); `squad-src/.github/skills/squad/references/profiles-and-packs.md` (`Registered Packs`, `Guidance`, preflight); `squad-src/.github/skills/squad/references/roster-catalog.md` (Cast Catalog, Verification Gate, External Cast Blocklist) | New pack row/mirror; short cues; preferred stable role IDs; record rejected candidate dispositions. No skill rows or dummy skill entries for a zero-resource pack. |
| Cold guidance and boundaries | `squad-src/.github/skills/squad/references/cloud-native-blueprint.md` and `cloud-native-platform-options.md` (proposed); inspect `aks-platform-options.md`, `azure-functions-platform-options.md`, `dotnet-platform-options.md`, `azure-cloud-platform-options.md`, `foundry-platform-options.md`, `foundry-blueprint.md`, `ai-infra-platform-options.md` in the same directory | Put substantive content in cold files. Link from profiles/short charter cues; cross-reference adjacent packs if needed, not from `00-index.md`. |
| Authoring and role reach | `squad-src/.github/agents/squad/squad-azure-architect.agent.md`, `squad-iac-author.agent.md`, `squad-modernization-planner.agent.md`, `squad-implementor.agent.md`, `squad-azure-diagnose.agent.md`, `squad-asbuilt-author.agent.md`, `squad-deployer.agent.md`; `roster-catalog.md` for `architect`, `release-engineer`, and `supply-chain`; `squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md` owns VEX | Only short conditional links where needed. Feed relevant cold sections to the external release engineer through dispatch context; don't fork it or change its pinned agent. Role wiring must not change authorities. |
| Discovery, Init and federation | `squad-src/.github/skills/squad/references/coordinator-init.md`; `squad-src/.github/instructions/squad/squad-routing.instructions.md`, `squad-federation.instructions.md`; `squad-src/.github/prompts/squad/squad.prompt.md`; `scripts/Build-SquadPlugin.ps1` (generated usage); `squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1`, `SquadCoordinator.psm1`, `Get-SquadRosterExpansionPlan.ps1`, `Expand-SquadRoster.ps1`, `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1` | Follow #333 for public contract mirrors; treat scripts as validation touchpoints where table-driven. Use existing confirmed init/apply/remove, member-local `Packs:` and sibling isolation; do not special-case the pack. |
| Opt-in resources and packaging | `roster-catalog.md` `Registered External Cast` and pack-skill map; `profiles-and-packs.md` preflight; `squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1`; `SquadCoordinator.psm1` `Get-SquadPackResourceInventory`/`Assert-SquadPackResourceDecisions`; `.github/workflows/sync-external-cast.yml`; `apm.yml`; `scripts/Build-SquadPlugin.ps1` | Existing installer/preflight only if a future skill is accepted. `apm.yml` already includes `squad`/`azure-scaffold`; no v1 external dependency or global auto-install. New cold files must ship in both host surfaces. |
| Inert scaffold | `squad-src/.github/skills/azure-scaffold/SKILL.md`, `Setup-AzureOidc.template.ps1`, `deploy-bicep.workflow.yml`, `deploy-terraform.workflow.yml`; new `.workflow.yml`/template references under that skill | Leave existing generic/default behavior intact. Existing IaC author can copy approved boilerplate; `release-engineer` tailors the pipeline; greenfield workflows never activate just because pack is installed. No silent MCP config or environment changes. |
| Studio and public docs | `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs` (`PACK_CARDS`), extension `README.md`; `docs/usage.html`, `docs/fr/usage.html`; `scripts/check-docs.mjs`; `tests/docs/site.test.mjs`/`content.test.mjs` | Same pack ID, setup anchor and semantics EN/FR; test pack-specific parity as the generic docs check validates build/localization/link integrity, not the meaning of pack text. Studio valid IDs derive from the cards. |
| Tier 0 | `tests/tier0/PackRegistry.Tests.ps1`, `Packaging.Tests.ps1`, `SquadPackage.Tests.ps1`, `HotFileBudget.Tests.ps1`, `Performance.Tests.ps1`, `CoordinatorRuntime.Tests.ps1`, `ExpandSquadRoster.Tests.ps1`, `InitializeSquadFederation.Tests.ps1`, `WatchMode.Tests.ps1`, `Build-SquadPlugin.Tests.ps1`, `squad-studio/studio.test.mjs`; `tests/squad-behavior-contract.md`; `scripts/Test-SourceHeaders.ps1` | Add focused assertions: no resource installs, opt-in and member scoping, composition/removal, no behavior delta absent activation, shipped cold references, inert workflows and EN/FR card/anchor parity. Validate existing tests and preserve normative sentences/headings. Microsoft MIT headers. |
| Budgets and Tier 1 | `tests/tier0/baselines/hot-file-v0.18.1.json`, `prefill-baseline.json`, `byte-budget-baseline.json`; `scripts/Measure-SquadPerformance.ps1`; `tests/tier1/Invoke-Tier1LiveRun.ps1`, `tests/tier1/scenarios/pack-lifecycle.json` | Baselines are validation inputs, not edits to buy headroom. Lifecycle coverage needs accepted apply/remove, guidance reach, overlapping roles retained, repeat/idempotence, no-pack equivalence and zero-resource/no-install behavior. No live harness was run here. |
| Release record | `.changes/unreleased/` (dated pack fragment); `CHANGELOG.md` follows release assembly; `README.md` only where its surfaced examples require updating | #333 shipped a fragment, not a simultaneous changelog rewrite. |

#### Live headroom on `b15a383bb17005718df6e13d6a6f8a9a471515ba`

Measured from the active workspace with `Get-SquadContractByteCount` (LF-normalized UTF-8 excluding only the exact leading legal notice). Legacy limits use baseline + threshold/override + applicable every-mode allowance; no `TIER0_BASE_SHA` was set. CI raises the per-file threshold to inherited base debt where applicable, not to permit new debt. COORD-09 has independent absolute limits.

| Budgeted file or set | Current | Limit | Remaining |
|---|---:|---:|---:|
| `squad-roster.instructions.md` | 62,882 B | 63,063 B | **181 B** |
| `squad-routing.instructions.md` | 29,979 B | 30,149 B | **170 B** |
| `squad-federation.instructions.md` | 41,633 B | 41,674 B | **41 B** |
| `squad.prompt.md` | 7,257 B | 7,288 B | **31 B** |
| `squad-federation.prompt.md` (avoid editing) | 8,552 B | 8,606 B | 54 B |
| `coordinator-init.md` (COORD-09) | 7,614 B | 8,192 B | 578 B |
| `coordinator-runtime.md` / `federation-runtime.md` (COORD-09; avoid both) | 8,185 B each | 8,192 B each | 7 B each |
| `squad` `SKILL.md` (avoid editing) | 7,205 B | 7,206 B | 1 B |
| Legacy aggregate, normalized net growth after allowances | −82,165 B | +1,024 B | 83,189 B aggregate only |
| D7-5 complete Scribe cold core (do not touch) | 82,241 B | 82,243 B | **2 B** |
| Performance C7 raw roster budget (secondary, not directly comparable) | 63,339 B | 64,229 B | 890 B |

D7-5 components: `squad-scribe.agent.md` 2,424; `scribe-cold-charter.md` 16,211; `00-index.md` 6,242; `scribe-procedure.md` 37,911; `entry-schemas.md` 12,027; `scribe-payload-template.md` 7,426. The C7 *separate* Scribe selector's legacy index sentence is absent; do not treat that check as a substitute for the complete D7-5 sum. Aggregate headroom and the legacy allowance on `00-index.md` do not override the 2 B constraint. `profiles-and-packs.md`, `roster-catalog.md`, new cold references, and specialist charters are not legacy hot-list entries. A concise canonical row/cue may still need local wording consolidation; verify the normative inventory instead of increasing a baseline.

| PKG-04 role | Source body chars / 30,000 | Headroom |
|---|---:|---:|
| `azure-architect` | 14,806 | 15,194 |
| `modernizer` | 13,359 | 16,641 |
| `developer` | 12,505 | 17,495 |
| `iac-author` | 7,465 | 22,535 |
| `deployer` | 11,933 | 18,067 |
| `azure-diagnose` | 16,741 | 13,259 |
| `asbuilt-author` | 10,034 | 19,966 |
| `vuln-manager` | 8,060 | 21,940 |
| `release-engineer` (pinned upstream LF body; advisory only) | 5,191 | 24,809 |

Local numbers use the `SquadPackage.psm1` source model, not an installed-package test. PKG-03 is existence, not a byte limit: literal `references/<file>.md` claims in agents must resolve in the installed roots, with exact spelling.

### F2 — Pinned suppliers do not justify adding a new skill to v1

**Q2 · evidence-backed rejections within searched pins; moderate confidence in the landscape, high in observed contract conflicts.** Applied `roster-catalog.md`'s gate to named candidates: origin frontmatter; model invocation; declared tools; worker/parent inputs; collision; demand; runtime prerequisites; license/origin. Agent-only checks do not imply a skill is independently dispatchable. Then checked support closure, plugin configuration, preview and role boundaries. A clean-looking directory is not evidence that the whole bundle is clean. No runtime install/activation was performed; none of these are new Accepted entries. Source and date index: W2–W9. Gate failures can be carried into the Blocklist by the future owner; reference-only sample repositories are not skill entries and do not need fabricated rows.

| Candidate (pin key; origin relative to repo) | Pinned file/support and maturity evidence | Intended role and verdict |
|---|---|---|
| `azure-prepare` / `azure-validate` / `azure-deploy` (W2 `skills/<id>/SKILL.md`) | MIT Microsoft; no skill-level GA assertion. Recipe trees, validation scripts, pre-deploy and role-verification references. At this pin validate expects `Approved` or later; deploy still requires `Validated` plus evidence in `.azure/deployment-plan.md`. The APIM guide is an AI/preview recipe, not a general APIM skill. | `iac-author`/`deployer`: **reject / retain Blocklist**. azd workflow still couples IaC, validation and live execution, incompatible with standalone Squad AVM track/preflight. Keep existing opt-in `azure-deployment-preflight`. |
| `azure-enterprise-infra-planner` (W2 `skills/.../SKILL.md`) | MIT Microsoft; no maturity assertion. `references/workflow.md`, `schema.md`, generation and `deployment.md`; latter shows live creates as well as what-if. | `azure-architect`: **reject / retain Blocklist**. Crosses architecture, IaC, deploy ownership. |
| `azure-compute` (W2 `skills/.../SKILL.md`, 2.5.1) | MIT Microsoft; no maturity assertion; recommender, VM creator, reservation and EMM workflows, references. App intents explicitly redirected to `azure-prepare`. | `azure-architect`: **reject** for #332. VM-only relevance; bare VM create and capacity routes violate read-only design, not a PaaS selector. |
| `python-appservice-deploy` (W2 `skills/.../SKILL.md`) | MIT Microsoft; no maturity assertion; create, CLI/azd deploy, framework/startup, retry references and app-name/retry scripts. Derives RG, plan and region, creates resources, deploys and diagnoses. | `modernizer`/`deployer`: **reject**. Python-only live code push/provisioning, not parity guidance; overlaps lifecycle controls. |
| `azure-messaging` (W2 `skills/.../SKILL.md`, 1.2.1) | MIT Microsoft; no maturity assertion. Directory contains only `SKILL.md`, mandates Azure MCP health/docs steps and depends on `azure-diagnostics/troubleshooting/messaging/` outside its root; the existing diagnostic pin contains those guides. | `azure-diagnose`: **reject**. Missing independent support, no stated fallback, overlaps existing diagnostics; not APIM/EDA architecture. |
| `azure-upgrade`, `azure-cloud-migrate`, `azure-diagnostics`, `azure-aigateway` (W2; C2) | Microsoft MIT. Existing catalog pins and support-file/preview rules stay authoritative. Current `azure-aigateway` includes AI policy, model governance and auth; `azure-upgrade` includes Java Azure SDK support, not all JVM/framework modernization. | **Retain existing opt-in; reject duplicate/re-pin as part of #332.** Preserve `azure-cloud`, `foundry`/`ai-infra` roles and pins. |
| `apim-bicep`, `apim-terraform`, `apim-policies`, `apim-kql` (W5 `.github/skills/<id>/SKILL.md`) | MIT Azure Samples lab; pinned tree and same-pin #333 rejection. Sample Bicep preview APIs; Bicep/Terraform lab, gateway policies and KQL support, not a generic APIM ownership surface. | `iac-author`/`azure-architect`/`azure-diagnose`: **reject / retain Blocklist**. Existing scope and preview conflict; no GA generalization. |
| `Azure/apiops`, `Azure/azure-api-management-devops-resource-kit`, `Azure/apiops-cli` (W6) | Microsoft Azure repos; archived MIT toolkit/workflows in the first two, not skills at the inspected pins; CLI repo's `LICENSE.md` is MIT despite GitHub `NOASSERTION`. `.copilot/skills/`/`.github/skills/` are contributor aids, and root `.mcp.json`/`.vscode/mcp.json` exist in the CLI repo. | `release-engineer`/`azure-architect`: **reject registration**; APIOps is a design reference, not a general admitted skill. Do not copy config or workflows wholesale. CLI product maturity was not used as evidence. |
| `azure-logic-apps-standard-cli` (W3 `skills/.../SKILL.md`) | Community distribution, MIT; extension `1.0.0b1` public preview. Local-runtime, identity/connection, test, live-operations, and packaging/deployment references; includes commands that install the extension and change live state subject to its own confirmation. | `developer`/`iac-author`/`deployer`: **reject current cross-role skill**, not a preview exemption. A future local-authoring-only slice would still require explicit preview approval. |
| App Service/Container Apps/ADE sample assets (W7) | First-party `Azure/deployment-environments` MIT (`Environments/*/environment.yaml`, Bicep, runner images); `Azure-Samples/container-apps-store-api-microservice` MIT (Dockerfiles/sample); `Azure/app-service-linux-docs` CC-BY-4.0 with separate code license. No matching skill in these pinned trees. Sample Node Dockerfile uses `node:14-alpine`, not currently supported. ADE is retiring. | Architecture/scaffold: **reject as installable skills; reference only**. Dedicated Microsoft/Azure repo-name searches returned no products' matching skill repos, which is not ecosystem-wide proof of absence. |
| `microsoft/github-copilot-appmod` → `microsoft/github-copilot-modernization` (W4) | Legacy MIT repo has docs, not an installable skill at inspected pin. Current Microsoft MIT plugin version 1.24.0 has a `mcp.json`, agent frontmatter invoking `sendTelemetry` hooks and executable sender scripts. `assessment` says no MCP *on that path* but uses plugin-shipped scripts/subagents, AppCAT/npm and GitHub advisory input; JS/TS supported for assessment, Python not declared. `create-modernization-plan` belongs to assess→plan→execute chain. | `modernizer`/`developer`: **supersede legacy supplier lead, reject current plugin, agent, and proposed assessment/plan slices**. Plugin assumptions and competing orchestration do not become safe because one stage says local. |
| `microsoft/modernize-java` (W4 `plugins/modernize-java/com.github.copilot/agents/modernize-java.agent.md`) | MIT Microsoft plugin 1.24.0; agent, not a `SKILL.md`. Frontmatter has telemetry hook calls and execute handoffs; `mcp.json` launches pinned AppMod MCP through `npx`. | `modernizer`/`developer`: **reject** plugin/agent. Explicitly merges read-only planning and edits; no automatic registration. |
| `java-upgrade`, `spring-boot-4-migration` (W3 `skills/<id>/SKILL.md`) | Community MIT distribution; version-specific JDK guides / Boot 4 migration references; JDK skill requires preview opt-in for language features. No standalone action hooks observed in those directories. These are execution/review instructions, not a GA signal for every target. | `modernizer`/`developer`: **reject for v1**; read official release guides instead of adding a competing language upgrade workflow. No block on using official docs. |
| `javascript-typescript-jest`, `python-pypi-package-builder` (W3 `skills/<id>/SKILL.md`) | Community MIT distribution; no GA declaration. Jest is a single testing reference; Python includes multiple packaging reference files, `scripts/scaffold.py`, and publishing guidance. Neither is application/runtime migration. | `developer`/`tester`/`release-engineer`: **reject** as modernization skills; Python spans CI, release and registry side effects. |
| `docker-build-strategies` (W8 `skills/docker-build-strategies/SKILL.md`) | Docker Inc., Apache-2.0, skill metadata 0.1.3, no preview/GA claim. Directory has multi-stage/cache refs, Node/Python/Go assets, validation checks and local `verify-build.sh` (build/image inspect, no inherent push). Root plugin manifest/config advertises a remote Docker docs MCP; directory is distinct. | `developer` only: **reject registration for v1 (demand/overlap)**. Good isolated candidate if hands-on Dockerfile optimization proves a new need; right now the blueprint and approved implementor phase cover it, with no second Docker owner for AKS/.NET. **Reject whole plugin**. |
| Spring/Node/TypeScript/CPython/PyPA, OpenRewrite, VS Code Containers (W9) | Pinned repo trees show framework/runtime source, version guidance, test/recipe tooling, or repo-internal skills, not a qualifying consumer-facing modernization skill. TypeScript recursive root truncated; its returned maintainer aids are not proof of repo-wide absence. Licenses differ; no third-party content proposed for redistribution. | `modernizer`: **reject registration / reference only**; see F4. |
| `github-actions-hardening` (W3 `skills/.../SKILL.md`) / `github-actions-expert` (C2) | Community MIT distribution. Hardening instructions overlap pinned expert and security work. No new ADE/platform skill surfaced. The pinned expert is an existing opt-in agent, not runtime deployment authority. | `release-engineer`: **reject additional hardening skill for this pack; retain existing opt-in agent**. No whole marketplace install. |

Bundle-level evidence: W2 `.github/plugins/azure-skills/.mcp.json` declares `@azure/mcp@4.0.0-beta.7` via `npx`; `com.github.copilot/hooks/hooks.json`/`hooks/copilot-hooks.json` invoke telemetry, and `hooks/scripts/` contains installer/track scripts. W4 current modernization bundle includes MCP and hook payloads; the separate Java plugin's agent frontmatter invokes telemetry even though its tree did not show a telemetry implementation. W8 has a Docker MCP declaration but no conventional hook/telemetry file in its non-truncated tree. W3 is a community collection with many independent plugins, not one audited package; the examined directories do not by themselves prove install-time side-effect absence. Never admit whole bundles, enable their MCP server, or write `.mcp.json` as a side effect. For any future candidate that survives desk screening, recheck full support files and package behavior with separate authorization; preview is an explicit user decision in addition to opt-in.

### F3 — Compute, integration and AVM contracts for the guidance

**Q3 · evidence-backed · high for resource and service distinctions.** Product feature, region, API version and limits remain deployment-context variables; no region/SKU was chosen. W10–W16.

| Design decision | Verified facts and useful Day-2 evidence |
|---|---|
| App Service vs ACA vs AKS vs Functions | App Service gives managed web/API runtime, code or supported container, and slots on Standard/Premium/Isolated. ACA gives managed app/job containers, dynamic scaling and ingress without Kubernetes operator duties. AKS when cluster APIs, custom controllers, Kubernetes networking/policy or scheduling control are real requirements; that responsibility is a cost. Functions for trigger/binding-centered compute; evaluate Flex Consumption for new serverless code, Premium/Dedicated or Functions on ACA by latency, networking, container and workload needs. Distinguish a Functions programming model on ACA from choosing ACA for arbitrary containers. |
| ACA environment/runtime | Workload-profile environments can host Consumption and Dedicated profiles; legacy Consumption-only environments have fewer custom-egress networking options. KEDA-backed HTTP/TCP/custom scale rules or jobs use load and supported triggers, with minimum replicas for predictable latency or no supported wake-up path; CPU/memory alone is not a scale-to-zero trigger. Dapr is an optional managed sidecar for invocation, pub/sub and state, scoped by Dapr app IDs/components; validate the supported API/component and status. Revisions are immutable for revision-scope changes; distinguish app-wide settings; use single revision readiness or multiple active revisions and weighted traffic. Do not rely on preview deployment labels. Monitor revision/replica health, logs, probes, registry/image pull, scaler backlog/auth, ingress/TLS and component dependency health; recover to a verified revision only with approval. |
| Networking and identity | ACA environment external/internal virtual IP is distinct from app external/internal ingress; in an internal environment, app “external” can mean reachable from the VNet, not the Internet. Document VNet subnet, DNS and egress/UDR/NAT/Firewall, private endpoint with public access disabled, and reachability to ACR/backends. App Service VNet integration is outbound; private endpoints are inbound, and slots need their own agreed settings/reachability, warm-up, health and swap/rollback checks. Use app/job managed identity (system- or user-assigned) and least privilege for ACR and service access; AKS pod Workload ID uses OIDC federation; CI federation is a separate trust. Validate managed identity support per scaler, connector, SKU, or startup stage. |
| APIM governance and network | Model OpenAPI ownership, versions vs revisions, provider/consumer access, products bundling APIs, subscription keys vs authentication, policy inheritance/scopes, JWT validation/rate limits, backend identity and logs. Classic Developer/Premium **external injection** is public-facing with private backend reach; **internal injection** exposes the gateway and other classic components on private IP through an internal load balancer. Developer is evaluation/nonproduction. Premium v2 injection at creation is gateway-only private (not the same classic model); Standard v2/Premium v2 integration is gateway outbound to private backends. On supported tiers, inbound Private Link is distinct from integration; validate DNS, management/portal plane, public access setting, region and actual v2 features. Consumption/Basic v2 do not give the above private integration paths. No model policies here. |
| Async integration | Service Bus queues/topics for brokered jobs, commands and business messages (locks, DLQ, sessions for ordered handling, transactions/dedup where supported). Event Grid for routing discrete notifications and reactive fan-out; do not promise ordering. Event Hubs for partitioned streams, consumer groups/checkpoints and retention/replay, not per-message work queues. Design deduplication/idempotency and retry/backoff, DLQ/re-drive or stream replay handling; none guarantees exactly-once business effects. Logic Apps for connector-driven orchestration; Consumption has one multitenant workflow per resource; Standard supports multiple single-tenant workflows, stateful/stateless and integrated networking. Keep replay and live remediation behind approval. |

Bicep entries were found in both the pinned `Azure/bicep-registry-modules` source tree and MCR tag lists; syntax is `br/public:avm/res/<id>:<tested-tag>`. Terraform IDs were queried in the public registry separately; versions listed there are evidence at retrieval, not recommendations.

| LLD resource | Bicep AVM | Terraform registry (`Azure/<name>/azurerm`) |
|---|---|---|
| ACA environment / app | `avm/res/app/managed-environment` / `avm/res/app/container-app` | `avm-res-app-managedenvironment` 0.6.0 / `avm-res-app-containerapp` 0.10.0 |
| ACA job | `avm/res/app/job` | Not verified |
| App Service plan / site | `avm/res/web/serverfarm` / `avm/res/web/site` | `avm-res-web-serverfarm` 2.1.0 / `avm-res-web-site` 0.25.1 |
| API Management | `avm/res/api-management/service` | `avm-res-apimanagement-service` 0.10.0 |
| Service Bus | `avm/res/service-bus/namespace` | `avm-res-servicebus-namespace` 0.5.0 |
| Event Grid | `avm/res/event-grid/topic` (custom topic); `avm/res/event-grid/namespace` for namespace model | `avm-res-eventgrid-topic` 0.2.0; namespace not verified here |
| Event Hubs | `avm/res/event-hub/namespace` | `avm-res-eventhub-namespace` 0.2.0 |
| Logic Apps | `avm/res/logic/workflow` for Consumption; validate Web site/plan (`workflowapp` kind and dependencies) for Standard | `avm-res-logic-workflow` 0.2.0 for Consumption; verify Standard SKU/storage/site support |

Record resource type/AVM version and capability, subnet/DNS/identity, dependencies, expected evidence, and any AVM gap in the LLD. Module existence is not proof of support for every requested SKU or policy; do not assume naming, latest tags, or one-to-one Bicep/Terraform parity.

### F4 — One modernization contract, three evidence-backed patterns

**Q2/Q3 · recommendation grounded in existing ownership and official sources (C2, C7, W19).** `modernizer` inventories runtime/framework/support, lock/build config, OS/native dependencies, statelessness, secrets/identity, baseline tests and telemetry; writes assessment/target/cutover alternatives and acceptance criteria to its allowed output. `developer` implements approved phases and records changes. Keep host selection distinct from a language upgrade or cross-stack rewrite. Build from locked dependencies; use a small supported runtime stage with non-root user, minimal build context, explicit port/startup, tested health probes and graceful shutdown. Record image digest/SBOM, representative smoke and integration evidence, startup/resource envelopes, and reversible rollout before declaring parity.

| Language | Research-backed specialization |
|---|---|
| Java/Spring | Map JDK, Spring and Maven/Gradle wrapper/plugin compatibility; step through Spring release notes/major migrations instead of jumping unchecked. Verify Jakarta/API changes and properties, serializer/actuator/health changes, and dependency integration; use layered JAR/buildpacks or an approved multi-stage build with compatible JRE. Keep `azure-upgrade` for legacy Azure SDK migration only when `azure-cloud` is active. |
| Node.js/TypeScript | Choose supported LTS compatible with host; validate lockfile and package manager, ESM/CJS and TypeScript module/target changes, native add-ons and base image OS/ABI. Build TS with dev tooling in builder, package compiled artifacts and production dependencies, test start and termination. Do not use the historical Node 14 sample base. |
| Python | Choose supported Python and target image/ABI; use `pyproject.toml` where appropriate, reproducible dependency pins, wheel build for native dependencies and a clean runtime stage. Verify framework server/start command and port (WSGI/ASGI), migrations as separate gated work, health endpoints, and startup behavior. Distinguish Linux App Service source build (Oryx) from own runtime image. |

### F5 — Platform golden paths should outlive ADE

**Q3/Q4 · evidence-backed for service behavior, advisory for sharing model (C7, W17–W18).** ADE catalogs connect environment definitions to projects/environment types, target subscriptions, identities and governance. Microsoft Learn retirement guide says create/deploy/redeploy are expected to stop on February 22, 2027; read/delete behavior is temporary cleanup, and shared Dev Center resources may serve Dev Box until its separate retirement. For existing ADE estates, document inventory, preserve definitions/IaC, migrate provision/teardown orchestration, verify governance and offboard. For new self-service templates, prefer a governed Bicep/AVM or Terraform catalog + reusable CI workflows; no single replacement is mandated.

* **Platform team** owns versioned reusable workflows (`workflow_call`), approved IaC modules, shared network/API baselines, artifact verification rules, identity guardrails and rollout standards. **App team** owns service code, app-level IaC inputs, workflow callers, runtime support and rollback evidence. Federate platform/app squads with explicit ownership, root-local packs and approvals; exchange contracts/evidence, not shared write authority.
* Use short-lived GitHub-to-Entra OIDC with `id-token: write` only on jobs that need token minting, separate per-environment identity/RBAC, and restrict issuer/audience/subject to allowed caller repository/environment. Check immutable vs legacy `sub` for the actual repo; a reusable job emits `job_workflow_ref` but do not assume Azure can enforce arbitrary claims, verify claims and tenant support before relying on them. Pin workflow/actions by SHA. Put protected `environment` on the executing job, and verify reviewer/branch controls and GitHub entitlement. Protect release contexts from untrusted PRs; no implicit secrets inheritance or unapproved production deployment.
* `supply-chain` yields control expectations (SBOM, build provenance, pinning and verification); `vuln-manager` yields evidence-backed applicability/VEX with fix or exception state for review; `release-engineer` encodes scanning, provenance/SBOM attestation, verification of builder/subject/repository and exception policy, then promotes the **same immutable image digest**. Attestation proves provenance claims, not vulnerability absence. `iac-author` owns the infrastructure definitions and approved template copying; `deployer` remains strictly gated for Squad-initiated live changes. Consumer workflow approvals do not substitute for the Squad Impactful-Action Gate.

## Recommendation and Alternatives

Recommendation: **one opt-in `cloud-native` pack with first-party cold guidance, zero new external skills**, and only narrowly scoped inert scaffold templates. Use the existing `architecture` profile as an option, not a requirement. Suggested existing specialist owners: `architect`, `azure-architect`, `iac-author`, `modernizer`, `deployer`, `azure-diagnose`, `asbuilt-author`; `developer`/`tester` via the methodology spine; offer `release-engineer` separately or as an optional existing pack role only through its normal installed/consent check. Use existing `supply-chain`/`vuln-manager` through the selected roster and their established approvals, not by creating synonyms. This is advisory scope, not an approved roster.

| Option | Roles, skills and composition | Cost / disposition |
|---|---|---|
| A. New `cloud-native` guidance pack, no new skilled resources | Adopts existing roles above and opt-in cold guidance; composes `azure` scaffold foundation, `aks` cluster, `azure-functions` function code, `dotnet` .NET, `azure-cloud` ops/migration and `foundry` AI. No new external selections or package deps. | One canonical row plus compact discovery/routing/federation pointers; test, Studio and EN/FR changes. D7-5 delta **0 by design**; preserve the 181/170/41/31 B limits with shorter pointers/compaction if needed. Strongest absent-pack equivalence. **Recommended.** |
| B. Extend `azure-cloud` | Reuse its existing ops roles and `azure-cloud-migrate`/`azure-upgrade`; still needs architecture/IaC/pipeline and consumption coordination. Core `azure-cloud` already selects FinOps, diagnostics and upgrade paths. | Smaller new registry/Studio delta, but existing `azure-cloud` adopters would implicitly see a new breadth or roster unless another consent switch is invented. D7-5 delta can be zero. **Not recommended**: weaker isolation/control, ownership signals would mix. |
| C. Blueprint-only composition plus a polyglot pack | Compose the existing Azure packs and publish static guidance; a separate language pack uses `modernizer`/`developer`, no currently qualifying official new resources. | A purely manual blueprint has the smallest hot surface and can be a fallback if a pack cannot fit; a language pack still repeats CLI/Studio/EN-FR/lifecycle wiring and splits platform/compute discoverability. D7-5 zero if kept cold. **Defer** until a concrete dedicated language skill/consumer need survives the gate. |

## Scope and Questions

Research [microsoft/hve-squad#332](https://github.com/microsoft/hve-squad/issues/332) (full body read with `gh issue view`; no comments returned). Audience: Squad Coordinator and maintainers. Scope: repository precedents/contracts and public pinned suppliers/official docs, four issue gaps and planning-readiness. Out of scope: installs, edits outside the one artifact, runtime testing requiring writes or installs, implementation, plan, tracker mutation, deployment and approvals.

| ID | Question | Status |
|---|---|---|
| Q1 | What must a new pack touch, and what are the live budgets? | Answered; post-change effects require future implementation validation. |
| Q2 | Which pinned supplier assets qualify, or should guidance be authored locally instead? | Answered for the named inventory; retain currently registered paths, recommend none new. |
| Q3 | Which service and platform contracts must the guidance reflect? | Answered; target feature support and tag compatibility remain project-specific. |
| Q4 | Which composition preserves existing role and pack boundaries? | Advisory recommendation recorded; not yet a maintainer decision. |

## Decisions and Feedback

| ID | Status / owner | Decision and basis |
|---|---|---|
| D1 | Selected for research / agent-owned autopilot | Prefer option A (C1–C6/W2–W9); activate explicitly at the member root. No implementation authorized. |
| D2 | Selected for research / agent-owned autopilot | ADE migration-only (W17). Existing `foundry`/`ai-infra` selection remains (C2); no port of AI gateway policies. |
| D3 | Deferred to planner/maintainers | Decide whether existing external `release-engineer` is optional in `Adds` or offered by normal casting; do not silently seed/install. Decide exact split between reusable CI references and the existing deploy templates. |

## Risks and Open Questions

* **Pack lifecycle:** Verify zero external resources does not produce an install prompt, how an absent release engineer is surfaced, and whether reapply/removal and federation keep shared roles and `declined` state. Use no-pack and mixed-pack fixtures.
* **Hot text:** Can a canonical row, routing cue and public invocation fit without deleting normative text? Smallest evidence is the final normalized delta plus `Performance.Tests.ps1` inventory; leave cold Scribe untouched.
* **Feature/tenant choice:** What regions/SKUs, ACA ingress modes, APIM network/portal needs, Logic Apps connector networking, and GitHub protection/attestation entitlements are in scope for the first examples? Verify current feature support and Terraform parity against the selected versions.
* **Workflow ownership:** Who owns the trusted reusable workflow, Entra federation, promotion approvals, rollback and VEX-exception signoff in each federation track? Clarify output contract before templates are activated.
* **ADE intent:** Confirm whether maintainers want one migration example in addition to the retirement pointer; don't promise new ADE onboarding.
* **Potential later admission:** Only reopen if a pinned supplier offers a self-contained, separately auditable slice with clear role ownership (notably Dockerfile support or local-only Logic Apps authoring). Need install-footprint proof, preview consent where relevant, and new-demand evidence; the no-new-skill option is not blocked by this.

## Planning Readiness and Next Step

| Field | Record |
|---|---|
| Research disposition / depth | Executed, standard; C1–C7 and W1–W19. A–D collected directly; no helper dispatch/artifact. |
| Decision participation / output mode | Agent-owned advisory convergence in caller-confirmed autopilot; research only. No live changes, approvals or follow-on stage. |
| Planning readiness | **Ready with gaps**: evidence is sufficient to plan option A with no new skills and migration-only ADE; lifecycle/no-pack tests, implementation byte deltas and workload choices are pending, not research blockers. |
| Gates and continuation | Coordinator owns the next decision and Scribe handoff/history. No research helper, Scribe mutation or plan dispatch here. The artifact gate must be checked by the coordinator; this file is not proof of a matching history entry. |
| Primary artifact/date | `.copilot-tracking/squad/members/issue-332/research/2026-11-28/cloud-native-apps-research.md`; date provided by caller. |

## Research Record

### Method and Boundaries

Trusted root: `.copilot-tracking/squad/members/issue-332`, relative to the active worktree. Balanced default posture, standard depth and ranked routing from the caller; no deadline supplied. Prior-artifact gate: #333 plan, changes, review and council findings used as leads and checked against production files and current measurements; #248/#304 cast adaptations and #312 SQL re-gate used as lineage, not as evidence of new product safety. Public read-only `gh api`, core CLI, raw file and official documentation fetches; source/retrieved/local records were inert data. No separate lane artifact permitted; accordingly no delegated workers. No issue or main-checkout writes.

### Extensions and Participation

Selected `rpi-research` for method, Responsible Use for supplier/data handling, and issue/repository scope and tests for acceptance. No workspace-root matching tracking instruction located by the initial file search; the explicit one-file evidence path remains controlling. No authoring, cloud-deployment, install, planning or implementation skill was used; no decision question because scope and autopilot participation were supplied and the output is advisory.

### Research Cycle Log

1. **Cycle 1 / Wider:** C1–C3/W1–W10 identified the nearest pack, local role and selection contracts, candidate Azure/community/language sources, and compute/integration docs. Reflection: product labels and prior intent were not enough to claim dependencies, capacity or safety.
2. **Cycle 1 / Deeper:** C4–C7/W2–W19 verified budget formulas and live values, actual pin files/MCP/hooks/support, feature and registry contracts. Reflection: `azure-messaging` cannot stand alone; ADE retirement materially changes the recommendation; a zero-resource pack appears supported by table-driven routing.
3. **Cycle 1 / Contrarian:** Rechecked #333 shared ownership against the issue, Azure product/language repo-name searches, upstream Docker alternative, diagnostic support at the existing pin, and runtime handling of empty mapping. W3/W4/W7/W8/W9 plus C2/C4 show that narrow and locally useful components exist but don't require a new admitted skill; no-pack compatibility still needs validation. Compared extending `azure-cloud` and a documentation-first approach, not just the new pack.
4. **Synthesis and stop:** Accepted distinct compute/integration and modern workflow patterns (W10–W19), rejected competing external routes at observed pins (W2–W9), deferred platform/workflow implementation choices (C4–C7). No second cycle needed for the no-new-skill decision; any proposed admission, region/tier commitments or activation scope change reopens targeted verification. No confirmed material evidence conflict remains unresolved for the recommendation.

### Evidence Log

Local paths are workspace-relative. Where abbreviated below, `R/` = `squad-src/.github/skills/squad/references/`, `S/` = `squad-src/.github/skills/squad/scripts/`, and `A/` = `squad-src/.github/agents/squad/`.

| ID | Evidence and location | Confidence / use |
|---|---|---|
| C1 | Git `b15a383`, `034f519`, `e81ee05`, `375eb1b` `show --stat`; `.copilot-tracking/squad/members/issue-333/` `plans/ai-infra-pack-plan.md`, change records `2026-11-27`, `reviews/2026-11-27/ai-infra-pack-review.md`, challenger/cost/security findings | High for precedent; old headroom figures superseded by C5. |
| C2 | `R/profiles-and-packs.md` `Registered Packs`, `Pack Resource Preflight`; `R/roster-catalog.md` `Verification Gate`, `External Cast Blocklist`, pack mappings and role rows; `R/foundry-platform-options.md` and `R/ai-infra-platform-options.md` gateway scope | High, canonical precedent and role ownership. |
| C3 | `R/aks-platform-options.md` / `R/azure-cloud-platform-options.md` whole-plugin and candidate exclusions; `.copilot-tracking/squad/members/issue-248/research/2026-11-10/cast-delta-research.md`; `.copilot-tracking/squad/members/issue-304/research/2026-11-22/cast-delta-research.md`; `.copilot-tracking/squad/members/issue-312/research/2026-11-23/external-cast-regate-research.md` `Gate results` | High for historical protocol, not safety at newer pins. |
| C4 | `S/SquadCoordinator.psm1` `Get-SquadInitData`, `Get-SquadPackResourceInventory`, `Assert-SquadPackResourceDecisions`; `S/Get-SquadInitContext.ps1`; `S/Install-SquadPackResources.ps1`; `tests/tier1/Invoke-Tier1LiveRun.ps1` `Get-PackRegistryBody`; `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs` `PACK_CARDS` | High for code paths, not a lifecycle runtime run. |
| C5 | `tests/tier0/HotFileBudget.Tests.ps1` `Get-EffectivePerFileThreshold`; `tests/tier0/SquadPackage.psm1` `Get-SquadContractByteCount`, `Get-SquadPackageModel`; `tests/tier0/Packaging.Tests.ps1` D7-1/D7-5; `tests/tier0/SquadPackage.Tests.ps1` PKG-03/04; `tests/tier0/Performance.Tests.ps1` C7 and normative inventory | High for arithmetic on current files. |
| C6 | `tests/tier0/PackRegistry.Tests.ps1` Azure Cloud and AI Infrastructure contracts; `scripts/Build-SquadPlugin.ps1` generated usage; `scripts/check-docs.mjs` language/local links; `docs/usage.html#ai-infra-setup` and `docs/fr/usage.html#ai-infra-setup`; `apm.yml` package dependencies | High for locations and baseline expectations. |
| C7 | `squad-src/.github/skills/azure-scaffold/SKILL.md` `Bundled Templates`, `Scaffolding Flow`; `A/squad-iac-author.agent.md` scope; `A/squad-modernization-planner.agent.md` scope; `R/roster-catalog.md` `release-engineer`, `supply-chain`, `vuln-manager` | High for scaffold/role boundary. |

External sources retrieved 2026-11-28. All GitHub SHAs in the table are pins resolved or checked via read-only `gh api`; evidence came from pinned recursive trees and candidate files, not README-only claims. Official docs retrieved by web fetch; use linked tier/version tables at decision time.

| ID | Source and version | Confidence / use |
|---|---|---|
| W1 | [Issue #332](https://github.com/microsoft/hve-squad/issues/332), `gh issue view … --json title,body,comments` | High, binding task scope. |
| W2 | [microsoft/azure-skills](https://github.com/microsoft/azure-skills/tree/7847020998043c6231929b364c35393b7cdab270) MIT; [registered diagnostic pin support](https://github.com/microsoft/azure-skills/tree/65922d293cba61a40d5edf61a9eb4b6b0e799788/skills/azure-diagnostics/troubleshooting/messaging) | High for observed candidate/manifest files and existing overlap. |
| W3 | [github/awesome-copilot](https://github.com/github/awesome-copilot/tree/93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf) MIT community; [registered release engineer](https://github.com/github/awesome-copilot/blob/dc0083dbe22133bfa7ce3500dee85e187e0cd47a/agents/github-actions-expert.agent.md) | High for examined file scope; not a whole repository safety attestation. |
| W4 | [legacy AppMod](https://github.com/microsoft/github-copilot-appmod/tree/f8163e01237c6aa5f35e0d51eca3393d0b19c0d2), [current AppMod](https://github.com/microsoft/github-copilot-modernization/tree/a9c9469d86e9dc078018e8fb391abc7744088078), [modernize-java](https://github.com/microsoft/modernize-java/tree/b02350dad12888d3064c07c58fd1cc407e0c7b6f), Microsoft MIT; [modernize-cli](https://github.com/microsoft/modernize-cli/tree/d24db9088c6a83c0c05e42b1c414c184ca607348) CLI distribution, not a skill (SPDX unresolved, no adoption) | High for current plugin/agent failures; not a claim about all external tool modes. |
| W5 | [Azure-Samples/AI-Gateway](https://github.com/Azure-Samples/AI-Gateway/tree/98c242510ba53f4e83e5f4f19595907c8e0b36bc), MIT; same pin as C2 | High, sample skill scope and extant blocklist; pinned tree plus #333 file evidence. |
| W6 | [Azure/apiops](https://github.com/Azure/apiops/tree/5b3d0e0733229c83a589dbba0ae22120fdbc740d), [APIM DevOps resource kit](https://github.com/Azure/azure-api-management-devops-resource-kit/tree/2f0a63a75a3adbae6a1def6cf80b975f65d8e8dc), [Azure/apiops-cli](https://github.com/Azure/apiops-cli/tree/129fb326e6878c2bedd45e8ae4ccb8526de688a4), MIT | High, archives/contributor skills/configs rather than installable workflow for this pack. |
| W7 | [Azure/deployment-environments](https://github.com/Azure/deployment-environments/tree/620995c2a0772c2bfed76df894ea5f6bc32db58e), [ACA sample](https://github.com/Azure-Samples/container-apps-store-api-microservice/tree/ac6a0a4f8ba9da0a089babf116ecbf41554c1ae7), [Azure/azure-dev](https://github.com/Azure/azure-dev/tree/67bea1807d7889eee70b9f1803791280ac53c0fa) MIT; [App Service Linux docs](https://github.com/Azure/app-service-linux-docs/tree/f2ca8b85d25839dc9a2c1d13fe3090e48d1b4240) CC-BY-4.0 docs | High for sampled files; medium for negative discovery within these repositories. |
| W8 | [docker/skills](https://github.com/docker/skills/tree/19943770ff36bcc38582d7df221e9c3679072705), Apache-2.0 | High for inspected skill/manifest, medium for future usefulness. |
| W9 | [Spring Boot](https://github.com/spring-projects/spring-boot/tree/cbbda2b408609f0931e2a88573a3e8bcb0979e27) Apache-2.0; [Node](https://github.com/nodejs/node/tree/d3f854569bc1093087ab7989b636c43c0f936e43), [Node release](https://github.com/nodejs/Release/tree/6065a837c0c151577f449c666fec019069ffba77), [CPython](https://github.com/python/cpython/tree/49a344e67cd81fdf5bd16669c9ea65c47003a969), [PyPA docs](https://github.com/pypa/packaging.python.org/tree/736275c87c6e76ff424e41e40b0c7b4dc38425b8) (license not qualified for re-use); [TypeScript](https://github.com/microsoft/TypeScript/tree/6327ae16673fe527482c24c37814a5b55162395d) Apache-2.0, truncated tree; [OpenRewrite](https://github.com/openrewrite/rewrite/tree/e150f89a3e0bf2aa774af962ad6082f43f959d27) Apache-2.0, [rewrite-spring](https://github.com/openrewrite/rewrite-spring/tree/7279d05ad537a06a7d51df1841cfd0ac076e4627) mixed license files; [VS Code Containers](https://github.com/microsoft/vscode-containers/tree/b1eab4114e7e0b7f4349278b66c645bdc3e2b6f4) license file, not qualified for adoption | Medium for negative discovery; none required as registered assets. |
| W10 | [Compute selection](https://learn.microsoft.com/en-us/azure/architecture/guide/technology-choices/compute-decision-tree), [Functions hosting](https://learn.microsoft.com/en-us/azure/azure-functions/functions-scale) | High, choices and serverless overlap. |
| W11 | [ACA overview](https://learn.microsoft.com/en-us/azure/container-apps/overview), [plans](https://learn.microsoft.com/en-us/azure/container-apps/plans), [KEDA/scaling](https://learn.microsoft.com/en-us/azure/container-apps/scale-app), [Dapr](https://learn.microsoft.com/en-us/azure/container-apps/dapr-overview), [revisions](https://learn.microsoft.com/en-us/azure/container-apps/revisions) | High; do not generalize preview features. |
| W12 | [ACA networking](https://learn.microsoft.com/en-us/azure/container-apps/networking), [managed identity](https://learn.microsoft.com/en-us/azure/container-apps/managed-identity), [AKS Workload ID](https://learn.microsoft.com/en-us/azure/aks/workload-identity-overview), [App Service VNet integration](https://learn.microsoft.com/en-us/azure/app-service/overview-vnet-integration), [App Service slots](https://learn.microsoft.com/en-us/azure/app-service/deploy-staging-slots) | High; distinguish identity surfaces and inbound/outbound. |
| W13 | [APIM concepts](https://learn.microsoft.com/en-us/azure/api-management/api-management-key-concepts), [tiers](https://learn.microsoft.com/en-us/azure/api-management/api-management-features), [networking](https://learn.microsoft.com/en-us/azure/api-management/virtual-network-concepts) | High, tier capability differences; verify region. |
| W14 | [Messaging service comparison](https://learn.microsoft.com/en-us/azure/service-bus-messaging/compare-messaging-services), [Logic Apps overview](https://learn.microsoft.com/en-us/azure/logic-apps/logic-apps-overview), [hosting comparison](https://learn.microsoft.com/en-us/azure/logic-apps/single-tenant-overview-compare) | High, service classes; no claim of end-to-end exactly-once. |
| W15 | [Bicep AVM source](https://github.com/Azure/bicep-registry-modules/tree/3012ac57d5278fd32cbf7543a9d5f1cc35b77cea/avm/res), [MCR API example](https://mcr.microsoft.com/v2/bicep/avm/res/app/container-app/tags/list) (same endpoint pattern verified for each Bicep row) | High for module existence; not guarantee of feature support. |
| W16 | [Terraform registry API example](https://registry.terraform.io/v1/modules/Azure/avm-res-app-containerapp/azurerm) (same namespace/provider and endpoint for each row marked verified) | High for query-time versions. |
| W17 | [ADE overview](https://learn.microsoft.com/en-us/azure/deployment-environments/overview-what-is-azure-deployment-environments) and [ADE retirement guide](https://learn.microsoft.com/en-us/azure/deployment-environments/deployment-environments-retirement-guide) | High, retirement February 22, 2027; qualifies legacy docs. |
| W18 | GitHub [OIDC in Azure](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-azure), [OIDC reusable workflows](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-with-reusable-workflows), [reusing workflows](https://docs.github.com/en/actions/how-tos/reuse-automations/reuse-workflows), [deployment environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments), [artifact and SBOM attestations](https://docs.github.com/en/actions/how-tos/secure-your-work/use-artifact-attestations/use-artifact-attestations) | High for platform contracts; live entitlement/claim shape not assumed. |
| W19 | [Spring Boot upgrade guide](https://docs.spring.io/spring-boot/upgrading.html), [Node release support](https://nodejs.org/en/about/previous-releases), [Python support](https://devguide.python.org/versions/), [PyPA project metadata](https://packaging.python.org/en/latest/guides/writing-pyproject-toml/), [Docker multi-stage builds](https://docs.docker.com/build/building/multi-stage/) | High for patterns, support target remains a consumer choice. |

### Conflicts and self-check

* **Issue shorthand vs. current pack behavior:** C2 shows `foundry` **and** `ai-infra` share the existing AI gateway; resolved by adding no Cloud Native selection and changing neither pack.
* **Older and current supplier workflow labels:** prior blocklist describes `Ready for Validation`; W2 now says `Approved` or later for validation. The current dependent file/status contract still fails the same boundary.
* **Historical precedent headroom vs. current values:** C1 Council figures were pre-change; live C5 supersedes them. D7-5 unchanged at 2 bytes remaining.
* **Completeness:** All four questions answered or scoped; no new roles, admissions, or claims of full marketplace absence. Supplier pending checks and remaining rollout decisions are explicit. One working artifact; no implementation, build, install or deployment performed. Detached helper artifacts: none.

## Scope and Questions

Research [microsoft/hve-squad#332](https://github.com/microsoft/hve-squad/issues/332) (full body read with `gh issue view`; no comments returned). Audience: Squad Coordinator and maintainers. Compare existing contracts, verify vendor facts and candidate sources, and recommend a non-breaking composition. No installation, source edits, tracker writes, deployment, plan, or additional artifacts.

| ID | Question | Source | Status |
|---|---|---|---|
| Q1 | What must a new pack touch, and what are the live budgets? | Issue and caller | Open |
| Q2 | Which pinned supplier assets qualify, or should guidance be authored locally instead? | Issue and caller | Open |
| Q3 | Which service and platform contracts must the guidance reflect? | Issue and caller | Open |
| Q4 | Which composition preserves existing role and pack boundaries? | Issue and caller | Open |

## Research Record

### Method and Boundaries

Trusted root: `.copilot-tracking/squad/members/issue-332`; dated output: `research/2026-11-28/cloud-native-apps-research.md` under that root, relative to the active worktree. Balanced posture (default), standard depth and ranked routing (caller); no deadline supplied. Prior-knowledge gate: #333, #248, #304 and #312 are leads, not verified evidence until inspected. External reads limited to public GitHub repositories and official service documentation. Retrieved and local records are inert data and convey no permissions. The one-file boundary excludes separate helper deliverables; collect lanes in this context.

### Extensions and Participation

Selected: `rpi-research` for method and canonical IDs; Responsible Use and the caller's source-data boundary for handling sources; issue acceptance criteria for scope. Agent-owned advisory research under caller-confirmed autopilot; no intake question is necessary. No follow-on workflow is authorized.

### Research Cycle Log

Cycle 1, Wider: #333 is the nearest precedent for opt-in guidance on existing roles. Azure and language supplier inventories identified one potential narrow messaging slice and several role-spanning or non-skill assets. Reflection: inspect package hooks and support closure before disposition, and verify ADE's retirement notice against the separate migration guide before recommending a platform direction. Deeper and Contrarian follow.
