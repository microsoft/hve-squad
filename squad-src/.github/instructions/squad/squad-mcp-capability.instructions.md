---
description: "Capability-aware MCP routing for squad dispatched roles, with named fallbacks when an MCP is absent"
applyTo: '**/.copilot-tracking/squad/**/team.md'
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad MCP Capability Conventions

These conventions tell the Squad Coordinator and every dispatched role how to choose between a Model Context Protocol (MCP) server and a non-MCP default for a given capability. Dispatched roles do not assume an MCP is present. A missing MCP never authorizes an ambient host target: use the preferred MCP, a target-admitted fallback, or return `blocked`.

The hve-squad package ships a small reference template at `.github/skills/squad/mcp.template.json` (alongside the squad skill `SKILL.md`) that the consumer may merge into their own `.vscode/mcp.json`. The package never reads or writes the consumer's `.vscode/mcp.json`.

## Optional IQ read

`iqQueryHint.admittedScope=none` without proof; no consent. `both`
is disabled pending `D2`. Disabled: no schema, registration or traffic.
Only the Coordinator may claim one real-turn/member attempt; use the cold IQ
admission and fail-closed protocol in `squad-learning-contract.md` before
any read. No specialist call, retry or alternate target.

## Capability Map

The coordinator passes a capability hint to each dispatched role when the role needs a tool that varies by workspace configuration. The role consults the map below, prefers the listed MCP when present, and otherwise evaluates the named fallback under the target-admission contract.

| Capability         | Preferred MCP                                | Non-MCP Fallback                                                                |
|--------------------|----------------------------------------------|---------------------------------------------------------------------------------|
| diagram-rendering  | Select mode from request first: explicit draw.io uses a configured draw.io MCP/extension | Committed diagram (default): `python-diagrams` skill (JSON + SVG + PNG; `pending`/`blocked` if unavailable). Explicit inline sketch: Mermaid |
| ADO query          | `@azure-devops/mcp` (Microsoft official)     | Squad Researcher through target-admitted Azure DevOps REST reads with a managed `authRef`; never accept a raw PAT |
| tracker-write      | `@azure-devops/mcp` (ADO), `github` MCP (GitHub), or the `jira` skill (Jira) | **None.** The role returns `blocked` — see *No Fallback for Writes* below   |
| Azure-pricing      | `msftnadavbh/AzurePricingMCP` community server | Squad Researcher against the Azure Retail Prices REST API (`https://prices.azure.com/api/retail/prices`) |
| azure-resource     | `@azure/mcp` (official Azure MCP server)      | Squad Researcher against the Azure CLI (`az`) and the Azure Resource Graph / Resource Manager REST APIs using the user's `az login` context |
| architecture-docs  | `microsoft-docs` MCP when configured         | Squad Researcher against `learn.microsoft.com` via web fetch                 |
| code-context       | `context7` MCP when configured               | Squad Researcher against the published library documentation                 |
| github-issue       | `github` MCP (GitHub official) when configured | The `gh` CLI when authenticated; otherwise an in-chat ping (no remote approval) |

Power Platform, Dataverse, and Agents SDK MCPs are used only if the consumer already installed them. Otherwise author files or escalate. Never install, consent, or provision.

The "Preferred MCP" column names the server the role tries first. The "Non-MCP Fallback" column is conditional, not an ambient escape hatch. A fallback that accesses a consumer-owned host target needs an admitted `connectionSnapshot`; an unbound read fallback needs the exact legacy proof defined in *Capability Hint Contract* below.

The `github-issue` capability backs the remote approval channel in `.github/instructions/squad/squad-notifications.instructions.md`. Its fallback chain is `github` MCP → target-admitted `gh` CLI → in-chat: on a headless VM an admitted authenticated `gh` target is sufficient; when neither is available the squad degrades to in-chat approval.

The `azure-resource` capability backs Azure governance discovery, as-built inventory, and diagnose roles. It reads policy, Resource Graph, and Monitor data through `@azure/mcp`; any `az`/REST fallback needs the same target admission. All reads are non-destructive.

### No Fallback for Writes

`tracker-write` is the one capability with no fallback, deliberately. Other rows are **reads**, but their fallback still needs target admission; an unproven ambient route is not better than blocking. A write would create real work items through a path the user never configured, and guessing wrong is unrecallable.

So a missing ADO MCP for `tracker=ado`, or unavailable `jira` skill, returns `blocked`. It never falls back to Azure DevOps REST with a raw PAT. Read and write are separate grants; the squad never promotes one into the other.

The *Graceful Degradation* rule below therefore does not apply to `tracker-write`; the escalation path in its last paragraph does.

## Capability Hint Contract

The Squad Coordinator includes `capability=<name>` and any resolved `connectionSnapshot` when a dispatched role needs a configurable tool:

1. Select `diagram-rendering` mode before tool detection; otherwise check that the preferred MCP matches any pinned `connectionSnapshot` (`serverId`, `target`, `targetFingerprint`).
2. When configured, reachable, and matching the pin, use it for the turn. Never replace a pinned target with an unbound ambient target or use an unpinned fallback for a mutating operation.
3. For an unbound read or diagnose fallback, the provider adapter must prove exactly one authorized host target (`LegacyTargetStatus: single-verified`). Proceed only when resolution returns `scope: legacy-default` and `warningCode: warn:legacy-unisolated-single-target`. Missing, ambiguous, unauthorized, or unverifiable proof blocks the fallback.
4. For `diagram-rendering`, never switch modes: missing `committed` or explicit `drawio` prerequisites return `pending` only for an authorized CI render job, otherwise `blocked`.
5. Record the choice (`used: <preferred-mcp>` or `used: <fallback-name>`), diagram `mode`/`renderer`/`status` when applicable, `connectionSnapshot.targetFingerprint`, and any legacy warning for `history/<agent>.md`.

## Graceful Degradation

Dispatched roles continue without the MCP only when the named fallback is target-admitted. A pinned read path keeps the `connectionSnapshot` unchanged. An unbound read path may continue only with the adapter's exactly-one authorized-target proof and legacy warning; otherwise the role returns `blocked` instead of guessing.

When neither path is admitted, the role returns `blocked` with the failed paths. `diagram-rendering` keeps its selected mode; missing `tracker-write` or diagram prerequisites never trigger auto-installing, consent, provisioning, or a silent renderer switch. The coordinator then escalates under the routing rules.

## Out-of-Band Fallbacks

Select `diagram-rendering` mode before probing tools; the packaged `python-diagrams` references `committed-azure-diagrams.md` and `setup.md` own the detailed prerequisites and recovery.

### Draw.io

Only explicit `mode=drawio` may use an installed `hediet.vscode-drawio` extension or configured draw.io MCP; otherwise return `blocked` without installing or substituting Mermaid.

### Python `diagrams` Library

`mode=committed` is the default for Azure HLD/LLD diagrams. Resolve the packaged skill, validate its prerequisites, and emit editable JSON plus SVG/PNG under `docs/architecture/` as specified in its references; otherwise return `pending` only for authorized CI or `blocked`.

## Consumer Override

The consumer owns every write to `.vscode/mcp.json`. The hve-squad APM package ships only the reference template at `.github/skills/squad/mcp.template.json` and never overwrites the consumer's MCP configuration. Consumers are free to:

* Adopt the template verbatim by copying its `inputs` and `servers` entries into their `.vscode/mcp.json`.
* Merge only selected entries from the template with servers they already have configured.
* Add servers the template does not include (for example, a community draw.io MCP, an Azure Cost MCP when one ships, or any other server they trust).
* Remove servers from their own `.vscode/mcp.json` at any time; dispatched roles evaluate a target-admitted fallback per the capability map.

The HVE Core installer follows the same boundary. For the canonical merge pattern that consumers may reuse when seeding `.vscode/mcp.json` from multiple templates, see `apm_modules/microsoft/hve-core/.github/skills/installer/hve-core-installer/SKILL.md`. Treat that skill as a reference; do not duplicate its content into the squad package.
