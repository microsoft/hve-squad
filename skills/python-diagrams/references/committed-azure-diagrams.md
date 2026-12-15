<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
# Committed Azure Architecture Diagrams Reference

## Purpose and Scope

This reference defines the visual, structural, and evidence contract for committed Azure architecture diagrams produced through the `python-diagrams` skill. It backs `squad-azure-architect` and `python-diagrams/SKILL.md` so hot files remain compact while preserving the full Well-Architected Framework (WAF), Cloud Adoption Framework (CAF), and Azure Landing Zone (ALZ) diagram standards.

* **Mechanical validation versus architecture review**: Passing JSON schema validation (`config/azure-diagram-v1.schema.json`), WAF/CAF structural rule evaluation (`config/azure-waf-caf-v1.json`), standalone SVG safety inspection, PNG dimension verification, or `.render.json` receipt replay confirms only that the diagram artifacts are mechanically well-formed and synchronized. Mechanical check success does not establish WAF or CAF compliance, security posture, or design fitness; architecture and visual review remain separate steps.
* **No invented topology**: Every rendered container, node, edge, association, and ALZ context record requires an explicit `evidence_refs` pointer to repository-relative documentation or source files (with an optional `#heading` anchor). Do not invent services, hub networks, landing zones, private DNS resolvers, firewalls, or security controls to fill out a template.

## Request Mode Selection

Select the diagram mode from the user's request intent before inspecting local tools, Python environments, or MCP servers:

| Request Intent | `mode` | `renderer` | Output Contract |
|---|---|---|---|
| Plain-language committed Azure HLD, LLD, or architecture diagram (`docs/architecture/...`, repo documentation, design handoff) | `committed` | `python-diagrams` | Four-file view set registered in `diagram-index.json` sharing the same registered directory and stem: `views/<view-id>.diagram.json` + `views/<view-id>.svg` + `views/<view-id>.png` + `views/<view-id>.render.json` |
| Explicit inline chat or PR sketch ("inline Mermaid", "quick Mermaid sketch in chat") | `inline` | `mermaid` | Inline ` ```mermaid ` fenced block (`hld_mermaid` when representing the HLD) |
| Explicit draw.io / diagrams.net request ("draw.io", `.drawio`, `.drawio.svg`) | `drawio` | `drawio` | Draw.io artifact or MCP editor workflow only |

Do not substitute Mermaid or draw.io when the request is a committed diagram and the `python-diagrams` environment is unavailable. Instead, author or update `diagram-index.json` and `views/<view-id>.diagram.json` and report `status: pending` or `status: blocked` per the status contract in `references/setup.md`.

## Source, Output, and Receipt Freshness Contract (`azure-diagram-v1`)

Committed diagram files use `schema_version: "1.0.0"` as validated by `config/azure-diagram-v1.schema.json` (whereas `diagram_contract_version: 2` is the `squad-azure-architect` response envelope version, not the file schema version). Every committed workload maintains a workload index (`docs/architecture/diagram-index.json`) and a four-file committed artifact set per view:

1. **Workload index (`docs/architecture/diagram-index.json`)**:
   * Required fields (`$defs.diagram_index`, `additionalProperties: false`): `schema_version` (`"1.0.0"`), `workload_id` (lower-kebab-case `^[a-z0-9]+(?:-[a-z0-9]+)*$`), `title`, `evidence_doc` (workload-root-relative path with optional `#heading`), and non-empty `views`.
   * Each entry in `views` requires `diagram_id`, `kind` (`hld | lld | landing-zone | operations | recovery`), `scope` (`platform | workload | shared | single-subscription`), `source` (`views/<view-id>.diagram.json`), `svg` (`views/<view-id>.svg`), `png` (`views/<view-id>.png`), and `receipt` (`views/<view-id>.render.json`), plus optional `legacy_adapter` (`.py`).
   * **Same-stem, same-directory, and path-ownership invariants**: All four paths for a view (`source`, `svg`, `png`, `receipt`) must share the exact same resolved parent directory and non-suffix stem (such as `views/<view-id>.diagram.json`, `views/<view-id>.svg`, `views/<view-id>.png`, `views/<view-id>.render.json`). `diagram.py` enforces a case-insensitive path-ownership registry across `diagram-index.json`, `evidence_doc`, every view's `source`, `svg`, `png`, `receipt`, and any `legacy_adapter` (`DUPLICATE_AUTHORITATIVE_SOURCE` / `INDEX_VIEW_MISMATCH`), rejects symlinks in `--source`, `--index`, `--workload-root`, or target paths before resolution (`DIAGRAM_PATH_ESCAPE`, exit `22`), and scans `views/` to reject any unregistered `.diagram.json`, `.svg`, `.png`, or `.render.json` file (`ORPHAN_DIAGRAM_ARTIFACT`, exit `23`).
   * Optional `retirements`: array of retired view records, each requiring `diagram_id`, `rationale`, and `evidence_ref` (workload-root-relative path with optional `#heading`). When `diagram.py check --index ... --base-ref <7-64-hex-sha>` runs, every view present at `<base-ref>` and removed from `views` is verified against `retirements` (`UNDECLARED_VIEW_REMOVAL`, exit `21`).
2. **Editable view source (`docs/architecture/views/<view-id>.diagram.json`)**:
   * Required top-level fields (`additionalProperties: false`): `schema_version` (`"1.0.0"`), `diagram_id` (lower-kebab-case matching the index entry), `title`, nested `view`, `profile_ref` (`"azure-diagrams-ci-v1"` | `"azure-diagrams-windows-v1"`), `rule_pack_ref` (`"azure-waf-caf-v1"`), `icon_lock_ref` (`"azure-icons-v25"`), `evidence_refs`, `alz_context`, closed `legend`, `containers`, `nodes`, `edges`, and `associations` (plus optional `notes`).
   * Nested `view` object (`additionalProperties: false`): required `kind` (`hld | lld | landing-zone | operations | recovery`) and `scope` (`platform | workload | shared | single-subscription`), plus optional `direction` (`LR | TB`, default `LR`), `description`, and `companion_views` (array of companion `diagram_id` values).
   * Closed `legend` object (`additionalProperties: false`): required string keys `primary_flow`, `private_link_or_integration`, `governance_or_association`, `ownership_badges`, and `lifecycle_states`.
3. **Standalone vector (`docs/architecture/views/<view-id>.svg`)**:
   * Rendered through Graphviz `dot` from a temporary `<diagram_id>.svg.dot` file (whose HTML `<TABLE>` `<IMG SRC=...>` slots reference XML-prolog-normalized scratch `<icon_id>.svg` icons prepared by `ensure_svg_xml_prolog`) using the active profile's exact configured `svg_renderer` without fallback (`svg:cairo` on canonical Ubuntu CI; `svg` on Windows preview), and post-processed by `scripts/diagram_io.py` so each `azure.*` node's official V25 SVG icon is sanitized and embedded inline as `<g id="icon_<node_id>__root" transform="translate(...) scale(...)">` at the exact Graphviz image-slot `(x, y, width, height)` coordinates, with internal SVG element IDs and `#fragment` / `url(#...)` references namespaced as `icon_<node_id>__<id>`, a rendered `cluster_diagram_legend` subgraph, and `[owner: ... | state: ...]` cues on containers and nodes.
   * Standalone SVGs contain zero external `<image>`, `<script>`, `<foreignObject>`, `on*` event attributes, duplicate XML IDs, broken `#fragment` targets, or `http(s)://` / `file:` / `data:` external references (exit `31` on portability violation).
4. **Raster companion (`docs/architecture/views/<view-id>.png`)**:
   * Rendered from a separate temporary `<diagram_id>.png.dot` file using the profile's exact configured `png_renderer` (`png:cairo:gd` on canonical Ubuntu CI; `png` on Windows preview) at `96` DPI without fallback, binding `64x64` PNG icons rasterized in render scratch via the profile's offline `svg_to_png` converter (`rsvg-convert` from `librsvg2-bin` on canonical Ubuntu CI; `msedge-headless` `msedge.exe` on Windows preview) for `azure.*` nodes and geometric shapes (`octagon`, `ellipse`, `diamond`) for `generic.*` nodes, stripped of non-deterministic metadata chunks (`tIME`, `tEXt`, `zTXt`, `iTXt`), and verified for PNG signature, chunk CRCs, and positive dimensions (`width > 0`, `height > 0`, exit `32` on violation).
5. **Cryptographic render receipt (`docs/architecture/views/<view-id>.render.json`)**:
   * Defined by `$defs.render_receipt` (`additionalProperties: false`) in `config/azure-diagram-v1.schema.json` and emitted alongside `<view-id>.diagram.json`, `<view-id>.svg`, and `<view-id>.png` as the fourth file of the committed view set.
   * Required fields: `schema_version` (`"1.0.0"`), `diagram_id`, `profile_id`, `distro`, `graphviz_version_prefix`, `layout_engine`, `svg_renderer`, `png_renderer`, `profile_sha256`, `schema_sha256`, `rule_pack_sha256`, `icon_lock_sha256`, `renderer_sha256`, `source_sha256`, `required_icons` (map of each official `azure.*` icon ID used in the view to its verified 64-hex SHA-256 digest), `svg_sha256`, and `png_sha256` (zero timestamps or absolute paths).

Noncopyable top-level schematic of `templates/app-service/views/azure-webapp-lld.diagram.json` (showing top-level metadata, `evidence_refs`, `alz_context`, and `legend` from the fixture; `containers` and `nodes` require at least one item in `config/azure-diagram-v1.schema.json` and are elided as `[]` here, so copy `templates/app-service/views/azure-webapp-lld.diagram.json` as the valid starting point):

```json
{
  "schema_version": "1.0.0",
  "diagram_id": "azure-webapp-lld",
  "title": "Azure Internal Web App - Runtime and Network LLD",
  "view": {
    "kind": "lld",
    "scope": "single-subscription",
    "direction": "LR",
    "description": "Runtime request path, backend outbound VNet integration, and Private Endpoint containment without telemetry fan-in clutter.",
    "companion_views": ["azure-webapp-ops"]
  },
  "profile_ref": "azure-diagrams-ci-v1",
  "rule_pack_ref": "azure-waf-caf-v1",
  "icon_lock_ref": "azure-icons-v25",
  "evidence_refs": [
    "workload-evidence.md#scope-and-alz-applicability",
    "workload-evidence.md#compute-and-outbound-vnet-integration",
    "workload-evidence.md#private-endpoints-and-data-services"
  ],
  "alz_context": {
    "applicability": "not-applicable",
    "scope": "single-subscription",
    "evidence_refs": ["workload-evidence.md#scope-and-alz-applicability"],
    "rationale": "Single-subscription workload slice with no platform management-group or hub-VNet evidence; ALZ platform topology is not fabricated.",
    "workload_subscriptions": ["sub_workload"]
  },
  "legend": {
    "primary_flow": "Solid arrow with step number and protocol/TLS: synchronous runtime request flow",
    "private_link_or_integration": "Dashed arrow: outbound VNet integration attachment or Private Endpoint / Private Link path",
    "governance_or_association": "Dotted arrow: non-traffic control-plane or diagnostic association (rendered in companion operations view)",
    "ownership_badges": "[owner: workload] single-subscription workload scope",
    "lifecycle_states": "[state: existing] solid border; [state: unresolved] dotted border for unresolved upstream ingress caller"
  },
  "containers": [],
  "nodes": [],
  "edges": [],
  "associations": []
}
```

## WAF and CAF Visual Contract

### 1. Official V25 Semantic IDs and Icon Catalog

Committed Azure nodes and optional container icons reference exact semantic IDs from `config/azure-icons-v25.lock.json`, pinned to Microsoft's official `Azure_Public_Service_Icons_V25.zip` archive (`1,045,239` bytes, SHA-256 `f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`; usage governed by Microsoft's icon terms at `https://learn.microsoft.com/en-us/azure/architecture/icons/#icon-terms`). All 24 exact archive member paths and their offline-verified 64-character lowercase hex SHA-256 digests are locked in `config/azure-icons-v25.lock.json` (`member_hashes_verified: true`), so `diagram.py icons prepare` and `diagram.py preflight --require-icons` succeed directly from an explicitly acquired local V25 archive or prepared cache while HVE Squad ships zero raw, extracted, or generated icon assets. Do not use bare short names in `<view-id>.diagram.json`; use the full `azure.<category>.<service>` or `generic.<shape>` semantic ID:

| Semantic `icon_id` | Archive Member Path in `Azure_Public_Service_Icons_V25.zip` | Verified Member SHA-256 (`member_hashes_verified: true`) | Category & Usage Notes |
|---|---|---|---|
| `azure.compute.app_service` | `Azure_Public_Service_Icons/Icons/app services/10035-icon-service-App-Services.svg` | `529d83fc80637a96b6d27f6cfac7536e1c5f9b1b67f58aef4e2e3d6f47fd4925` | Azure App Service web/API app (place outside subnet containers) |
| `azure.compute.app_service_plan` | `Azure_Public_Service_Icons/Icons/app services/00046-icon-service-App-Service-Plans.svg` | `76763e2d29dc7315305c578af6f7ca19310670805749ca3b332a1e8cfe45ddd3` | Azure App Service Plan compute stamp |
| `azure.networking.virtual_network` | `Azure_Public_Service_Icons/Icons/networking/10061-icon-service-Virtual-Networks.svg` | `64a5e75ecef2f9f69067faa2eb131266cb8f2858706f8ab74bfea5ad0d98b14d` | Azure Virtual Network container or peer target |
| `azure.networking.subnet` | `Azure_Public_Service_Icons/Icons/networking/02742-icon-service-Subnet.svg` | `f36f20495639268f84b6ab101949b630fc89923ed7e1b4c6242dbcca933e0e15` | Subnet container icon |
| `azure.networking.private_endpoint` | `Azure_Public_Service_Icons/Icons/other/02579-icon-service-Private-Endpoints.svg` | `96de0bb7f0aeb1220d0fd6d337578d5e93dca017d6ea7d42d887aa329b2fd90d` | Private Endpoint (`role: "private_endpoint"`) inside a private-endpoint subnet |
| `azure.networking.private_link` | `Azure_Public_Service_Icons/Icons/networking/00427-icon-service-Private-Link.svg` | `9990bbce78fc1ef3838fbe86e2ff3b297e721b1f6a6d037b4d3f3ce9abf4a5a2` | Azure Private Link service/connection icon |
| `azure.networking.private_dns_zone` | `Azure_Public_Service_Icons/Icons/networking/10064-icon-service-DNS-Zones.svg` | `e6aaa1380e974af7d0aba1bb8380ecfab3f95182a595a28692aa3f963bcf9fac` | Azure Private DNS Zone (`privatelink.*`); label explicitly as `"Private DNS Zone"` and do not substitute `azure.networking.private_dns_resolver` |
| `azure.networking.private_dns_resolver` | `Azure_Public_Service_Icons/Icons/networking/02882-icon-service-DNS-Private-Resolver.svg` | `990d109df8bac6312c886afdf0b521145baa88df78701afca51d7c8f8eaba9ce` | Azure DNS Private Resolver (use only when an inbound/outbound resolver is evidenced) |
| `azure.networking.network_security_group` | `Azure_Public_Service_Icons/Icons/networking/10067-icon-service-Network-Security-Groups.svg` | `cf4023ddaa11961904e1e4601864ccd20b9f60686cb38ad7f8ff8385d855c4de` | Network Security Group (`nsg_association` target) |
| `azure.networking.application_gateway` | `Azure_Public_Service_Icons/Icons/networking/10076-icon-service-Application-Gateways.svg` | `531e668e47cf61872b2811ec67dcc103cee2ecc1d272f07132d6196d68ba6c19` | Azure Application Gateway / WAF ingress |
| `azure.networking.route_table` | `Azure_Public_Service_Icons/Icons/networking/10082-icon-service-Route-Tables.svg` | `17ba16b418d7110c555190e7265eb5441b5058132727fb83df57f6384bc0db22` | User-Defined Route Table (`route_table_association` target) |
| `azure.networking.firewall` | `Azure_Public_Service_Icons/Icons/networking/10084-icon-service-Firewalls.svg` | `154c416cc15b95b7c6c1ab61a5ecb33f14845197b7d163bd9dc6f1968c14be1e` | Azure Firewall hub inspection appliance |
| `azure.databases.sql_database` | `Azure_Public_Service_Icons/Icons/databases/10130-icon-service-SQL-Database.svg` | `a26124a2b188ccf910520c935c726f7364e0f5935d7a4319ebcab9c80a40e475` | Azure SQL Database |
| `azure.databases.sql_server` | `Azure_Public_Service_Icons/Icons/databases/10132-icon-service-SQL-Server.svg` | `72c6104c5f2199f6eaebbc215c5cb78dea9c1d571b95f470341ca7f83eee5be8` | Logical Azure SQL Server |
| `azure.storage.storage_account` | `Azure_Public_Service_Icons/Icons/storage/10086-icon-service-Storage-Accounts.svg` | `7190d3bb14ce30ce74bd0af873915830fe821e8c5f6ef6f3149e6f7cfb2aa4f7` | Azure Storage Account |
| `azure.security.key_vault` | `Azure_Public_Service_Icons/Icons/security/10245-icon-service-Key-Vaults.svg` | `712b426f54f0fc50d0816dc79df709daa7ac5f93ccaf4e9b3527f627f6e9ad97` | Azure Key Vault |
| `azure.identity.managed_identities` | `Azure_Public_Service_Icons/Icons/identity/10227-icon-service-Entra-Managed-Identities.svg` | `2100bf636095348d0b75220450b5d88672c720f49c79972e95916e41e91ae169` | Microsoft Entra Managed Identity |
| `azure.management_and_governance.log_analytics_workspaces` | `Azure_Public_Service_Icons/Icons/management + governance/00009-icon-service-Log-Analytics-Workspaces.svg` | `7a244a8d7260e84be5c904185db7b04994fe6ed345e2b224163bc5f7e3d97ce0` | Azure Monitor Log Analytics Workspace (`operations` view) |
| `azure.management_and_governance.application_insights` | `Azure_Public_Service_Icons/Icons/management + governance/00012-icon-service-Application-Insights.svg` | `36c73dea8b1598fbfff84890a2b409600f1339eec8c1bf1a896439e9da8f9dca` | Azure Application Insights (`operations` view) |
| `azure.management_and_governance.monitor` | `Azure_Public_Service_Icons/Icons/management + governance/00001-icon-service-Monitor.svg` | `1396f59a7d8fd7505a423842b987c9b343a092263d1ab5c7b0d94d58d8b17448` | Azure Monitor (`operations` view) |
| `azure.management_and_governance.policy` | `Azure_Public_Service_Icons/Icons/management + governance/10316-icon-service-Policy.svg` | `c3dc70003e793bf73b497f8d8501cdc81f930ce1777fdbfe9b7450afe477771a` | Azure Policy (`landing-zone` or `operations` view) |
| `azure.management_and_governance.subscriptions` | `Azure_Public_Service_Icons/Icons/general/10002-icon-service-Subscriptions.svg` | `d69843a70bd38eefa5b70a4d0b803502f95cdf061c59aed48b435170a15919b4` | Azure Subscription container icon |
| `azure.management_and_governance.resource_groups` | `Azure_Public_Service_Icons/Icons/general/10007-icon-service-Resource-Groups.svg` | `4d2b2eacb37735849d2e556074ac8564f92fada70672b40985c77ea666e82977` | Azure Resource Group container icon |
| `azure.management_and_governance.management_groups` | `Azure_Public_Service_Icons/Icons/general/10011-icon-service-Management-Groups.svg` | `d8371735319fa4971c01e682810d0b67207c2c901f4fd19c2374a80c3e328829` | Azure Management Group container icon |

**Allowlisted `generic.*` non-product geometric shapes** (defined under `generic_shapes` in `config/azure-icons-v25.lock.json` and rendered without external icon files):

* `generic.client` (`shape: "octagon"`) — external user, browser, or calling system.
* `generic.internet` (`shape: "ellipse"`) — public ingress or egress origin.
* `generic.integration_attachment` (`shape: "diamond"`) — logical subnet attachment point (`role: "integration_attachment"`, `integration_service_id: "<paas-node-id>"`), such as App Service Regional VNet Integration inside a subnet delegated to `Microsoft.Web/serverFarms`. Do not use a NIC product icon because App Service does not expose a standalone `Microsoft.Network/networkInterfaces` resource.

### 2. Primary Flow Direction and Connectors

* **Initiator-to-dependency direction (`edges`)**: Each edge in `edges` requires `id`, `from_id`, `to_id`, `flow_kind` (`request | outbound_integration | private_link | peering | routing | replication | telemetry`), `protocol`, `direction` (`forward | bidirectional`), `state` (`existing | proposed | inherited | unresolved`), and `evidence_refs`, plus optional `label`, integer `step` (`1`..`99`), and `boundary_crossings` (array of container `id` values crossed by the edge).
* **Single-headed request flows**: Edges with `flow_kind: "request"` use `direction: "forward"` (single-headed solid arrows ordered `LR` or `TB` from caller to dependency). Control-plane, identity, RBAC, secret-reference, policy, and Private DNS tokens (`forbidden_edge_tokens` in `config/azure-waf-caf-v1.json`) are rejected on transport `edges` (`AUTH_OR_CONTROL_PLANE_ON_TRANSPORT_EDGE`, exit `21`) and belong in `associations`.
* **Protocol and trust-crossing labels**: Every edge declares a non-empty `protocol` (for example `HTTPS 443`, `TCP 1433`, `Regional VNet Integration`, `Azure Private Link`) and lists any crossed container IDs in `boundary_crossings` (`UNKNOWN_BOUNDARY_CROSSING`, exit `21` if an ID is not in `containers`).
* **App Service, VNet integration, and Private Endpoint placement**:
  * Non-VNet PaaS services (`non_vnet_resource_types` in `config/azure-waf-caf-v1.json`, including `Microsoft.Web/sites`, `Microsoft.Web/serverFarms`, `Microsoft.Sql/servers/databases`, `Microsoft.KeyVault/vaults`, and `Microsoft.Storage/storageAccounts`) sit in a subscription or resource-group container outside any `virtual_network` or `subnet` container (`ILLEGAL_VNET_CONTAINMENT`, exit `21`).
  * Outbound VNet integration uses a `role: "integration_attachment"` node (`icon_id: "generic.integration_attachment"`, `integration_service_id` pointing to the PaaS compute node) placed inside a `kind: "subnet"` container with `delegated_to: "Microsoft.Web/serverFarms"` (`INTEGRATION_SUBNET_DELEGATION_REQUIRED` / `INTEGRATION_SERVICE_TARGET_REQUIRED`, exit `21`).
  * Inbound Private Link access uses a `role: "private_endpoint"` node (`icon_id: "azure.networking.private_endpoint"`, `private_endpoint_target_id` pointing to the target PaaS node outside the VNet) placed inside a non-delegated `kind: "subnet"` container (`PRIVATE_ENDPOINT_SUBNET_REQUIRED` / `PRIVATE_ENDPOINT_IN_DELEGATED_SUBNET` / `PRIVATE_ENDPOINT_TARGET_REQUIRED`, exit `21`), paired with a `flow_kind: "private_link"` edge (`INVALID_PRIVATE_LINK_EDGE`, exit `21`).

### 3. Nested Boundaries and Ownership

Model containment hierarchies explicitly in `containers` from outer scope to inner scope:

* **Container schema (`containers`)**: Each container requires `id`, `label`, `kind` (`tenant_root_group | management_group | subscription | region | availability_zone | resource_group | virtual_network | subnet | security_boundary | external_boundary`), `parent_id` (parent container `id` or `null`), `owner` (`platform | workload | shared`), `state` (`existing | proposed | inherited | unresolved`), and `evidence_refs`, plus optional `icon_id`, `subtitle`, `cidr`, and `delegated_to`.
* **Platform, workload, and shared ownership**: Every container and node declares `owner` (`platform`, `workload`, or `shared`) and renders an explicit `[owner: <owner> | state: <state>]` cue.
* **Exact `alz_context` object**: `alz_context` is a closed object requiring `applicability` (`"applies"` | `"not-applicable"` | `"unknown"`), `scope` (`"platform"` | `"workload"` | `"shared"` | `"single-subscription"`), non-empty `evidence_refs`, and `rationale`, plus optional `platform_subscriptions`, `workload_subscriptions`, and `shared_services` string arrays. When `alz_context.applicability` is `"not-applicable"` or `"unknown"`, `containers` cannot include `tenant_root_group` or `management_group` kinds and neither containers nor nodes may declare `owner: "platform"` (`FABRICATED_ALZ_CONTEXT`, exit `21`).

### 4. Policy, Governance, and Operations Separation

* **Governance and non-traffic bindings (`associations`)**: Each item in `associations` requires `id`, `source_id`, `target_id`, `association_kind` (`dns_resolution | identity_binding | rbac_role_assignment | secret_reference | diagnostic_settings | policy_assignment | route_table_association | nsg_association`), `label`, `state`, and `evidence_refs`, plus optional boolean `render_in_view` (default `false` when omitted).
* **Separate operations, recovery, and landing-zone views**: Every view enforces readability budgets from `config/azure-waf-caf-v1.json` (`max_nodes_per_view: 20`, `max_containers_per_view: 12`, `max_edges_per_view: 24`, `max_containment_depth: 5`; `VIEW_BUDGET_EXCEEDED`, exit `21`). Primary views (`view.kind` in `hld | lld | landing-zone`) cannot include `flow_kind: "telemetry"` edges or edges targeting `role: "observability"` nodes (`TELEMETRY_FAN_IN_ON_PRIMARY_VIEW`, exit `21`) and cannot render `diagnostic_settings` associations (`render_in_view: true`, `DIAGNOSTIC_ASSOCIATION_RENDERED_IN_PRIMARY_VIEW`, exit `21`). Place telemetry and diagnostic fan-in in a companion `kind: "operations"` or `kind: "recovery"` view, and management-group/subscription hierarchy in `kind: "landing-zone"`.

### 5. Lifecycle State, Legend, and Evidence Provenance

* **Lifecycle state (`state`)**: Every container, node, edge, and association declares `state` (`"existing"` | `"proposed"` | `"inherited"` | `"unresolved"`).
* **Required closed `legend`**: Every `<view-id>.diagram.json` includes the closed `legend` object with non-empty `primary_flow`, `private_link_or_integration`, `governance_or_association`, `ownership_badges`, and `lifecycle_states` descriptions (`minLength: 3`, `maxLength: 240`), rendered as `cluster_diagram_legend` in the output diagram.
* **Evidence references (`evidence_refs`)**: Every `evidence_doc`, `evidence_ref`, and `evidence_refs` item is a workload-root- or repo-relative path with an optional Markdown heading anchor matching `^(?![/\\]|[A-Za-z]:)(?!.*(?:^|[/\\])\.\.(?:[/\\]|$))(?!.*://)[A-Za-z0-9._/-]+(?:#[A-Za-z0-9._-]+)?$` (for example, `workload-evidence.md#private-endpoints-and-data-services` or `docs/requirements.md#network-isolation`). Do not append colon-delimited line-range suffixes in diagram `evidence_refs` (colons are rejected by the schema pattern and path-resolution check).

## `diagram_contract_version: 2` Response Schema

When `squad-azure-architect` returns its response envelope, `diagram_contract_version` is `2` (while the files on disk use `schema_version: "1.0.0"`), `lld_table` retains its six columns (`Resource Type`, `Name Pattern`, `SKU`, `Region`, `Dependencies`, `AVM Module`), and `diagram_views` contains one entry per view with all four committed artifact paths (`json`, `svg`, `png`, `receipt`) sharing the same registered directory and stem (`docs/architecture/views/<view-id>.*`):

```yaml
diagram_contract_version: 2
diagram_views:
  - view_id: "azure-webapp-lld"
    kind: "lld" # hld | lld | landing-zone | operations | recovery
    mode: "committed" # committed | inline | drawio
    renderer: "python-diagrams" # python-diagrams | mermaid | drawio
    scope: "workload"
    evidence_refs:
      - "docs/requirements.md#network-isolation"
    status: "ready" # ready | pending | blocked
    planned_paths:
      json: "docs/architecture/views/azure-webapp-lld.diagram.json"
      svg: "docs/architecture/views/azure-webapp-lld.svg"
      png: "docs/architecture/views/azure-webapp-lld.png"
      receipt: "docs/architecture/views/azure-webapp-lld.render.json"
    validated_paths:
      json: "docs/architecture/views/azure-webapp-lld.diagram.json"
      svg: "docs/architecture/views/azure-webapp-lld.svg"
      png: "docs/architecture/views/azure-webapp-lld.png"
      receipt: "docs/architecture/views/azure-webapp-lld.render.json"
    failed_check: null
    remediation: null
    owner_or_job: null
```

* Populate `validated_paths` only for files that exist on disk and pass verification in the current run. When `status` is `pending` or `blocked` after writing `views/<view-id>.diagram.json`, include `json` in `validated_paths` (once `diagram.py check --structural-only --allow-missing-outputs` passes) and keep `svg`, `png`, and `receipt` in `planned_paths` only.
* Include `hld_mermaid` at the top level of the architect response only when `mode` is `inline` (`renderer: "mermaid"`); omit `hld_mermaid` for `committed` and `drawio` views.
