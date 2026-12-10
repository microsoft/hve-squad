<!-- Ported from squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md by scripts/Build-SquadPlugin.ps1. Source of truth lives in hve-squad; do not hand-edit here. -->

<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad MCP Capability Conventions

These conventions tell the Squad Coordinator and every dispatched role how to choose between a Model Context Protocol (MCP) server and a non-MCP default for a given capability. Dispatched roles do not assume an MCP is present. They name the capability they need, check whether a preferred MCP is configured in the workspace, and either use it or fall back to the named default without breaking the flow.

The hve-squad package ships a small reference template at `.github/skills/squad/mcp.template.json` (alongside the squad skill `SKILL.md`) that the consumer may merge into their own `.vscode/mcp.json`. The package never reads or writes the consumer's `.vscode/mcp.json`.

## Capability Map

The coordinator passes a capability hint to each dispatched role when the role needs a tool that varies by workspace configuration. The role consults the capability map below, prefers the listed MCP when present, and otherwise uses the named fallback.

| Capability         | Preferred MCP                                | Non-MCP Fallback                                                                |
|--------------------|----------------------------------------------|---------------------------------------------------------------------------------|
| diagram-rendering  | Select mode from request first: explicit draw.io uses a configured draw.io MCP/extension | Committed diagram (default): `python-diagrams` skill (JSON + SVG + PNG; `pending`/`blocked` if unavailable). Explicit inline sketch: Mermaid |
| ADO query          | `@azure-devops/mcp` (Microsoft official)     | Squad Researcher against the Azure DevOps REST API with a user-supplied PAT  |
| tracker-write      | `@azure-devops/mcp` (ADO), `github` MCP (GitHub), or the `jira` skill (Jira) | **None.** The role returns `blocked` — see *No Fallback for Writes* below   |
| Azure-pricing      | `msftnadavbh/AzurePricingMCP` community server | Squad Researcher against the Azure Retail Prices REST API (`https://prices.azure.com/api/retail/prices`) |
| azure-resource     | `@azure/mcp` (official Azure MCP server)      | Squad Researcher against the Azure CLI (`az`) and the Azure Resource Graph / Resource Manager REST APIs using the user's `az login` context |
| architecture-docs  | `microsoft-docs` MCP when configured         | Squad Researcher against `learn.microsoft.com` via web fetch                 |
| code-context       | `context7` MCP when configured               | Squad Researcher against the published library documentation                 |
| github-issue       | `github` MCP (GitHub official) when configured | The `gh` CLI when authenticated; otherwise an in-chat ping (no remote approval) |

Power Platform, Dataverse, and Agents SDK MCPs are used only if the consumer already installed them. Otherwise author files or escalate. Never install, consent, or provision.

The "Preferred MCP" column names the server the role tries first. The "Non-MCP Fallback" column is what the role does when the preferred MCP is not configured, is unreachable, or returns an error during the dispatched turn.

The `github-issue` capability backs the remote approval channel in `skills/squad/references/rules/squad-notifications.md`. Its fallback chain is `github` MCP → `gh` CLI → in-chat: on a headless VM an authenticated `gh` CLI is sufficient and the MCP is not required, and when neither is available the squad degrades to an in-chat approval (the user simply cannot approve remotely).

The `azure-resource` capability backs the squad's Azure governance discovery, as-built inventory, and diagnose roles. It reads Azure control-plane data such as policy assignments, Resource Graph results, and Azure Monitor logs through `@azure/mcp`, and falls back to the `az` CLI and the Azure Resource Graph and Resource Manager REST APIs under the user's `az login` context when that MCP is absent. All reads on this path are non-destructive.

### No Fallback for Writes

`tracker-write` is the one capability with no fallback, and the exception is deliberate. Every other row in the map is a **read**, so a fallback that reaches the same data by another route is strictly better than blocking. A write is not: falling back would mean creating real work items in a real team's backlog through a path the user never configured, and the failure mode of guessing wrong is unrecallable rather than merely unhelpful.

So when the ADO MCP is absent for `tracker=ado`, or the `jira` skill is unavailable for `tracker=jira`, the role returns `blocked` naming the missing capability. It does not fall back to the Azure DevOps REST API with a user-supplied PAT, even though the `ADO query` row permits exactly that for reads. Read access and write access are separate grants, and the squad never promotes one into the other.

The *Graceful Degradation* rule below therefore does not apply to `tracker-write`; the escalation path in its last paragraph does.

## Capability Hint Contract

The Squad Coordinator passes `capability=<name>` when a role needs a configurable tool:

1. Select `diagram-rendering` mode (`committed`, `inline`, `drawio`) from request intent before tool detection; for other rows, check whether the preferred MCP is configured.
2. When the selected mode's surface or preferred MCP is healthy, use it for the turn.
3. For read rows, fall back to the named default when the MCP is absent or errors. For `diagram-rendering`, do not switch modes: if `committed` prerequisites or an explicit `drawio` surface cannot run, return `pending` (only with an existing authorized CI render job) or `blocked` with remediation instead of substituting Mermaid or draw.io.
4. Record `used: <preferred-mcp>`, `used: <fallback-name>`, or the diagram `mode`/`renderer`/`status` for the Scribe.

## Graceful Degradation

For read rows, dispatched roles use the named fallback when an MCP is absent and surface the choice in the response.

When neither path can satisfy a read row, or when `tracker-write` or `diagram-rendering` (`committed`/`drawio`) lacks prerequisites and has no authorized `pending` CI job, return `blocked` (or `pending` where eligible) naming the capability, failed check, and remediation without auto-installing, consenting, provisioning, or silently falling back.

## Out-of-Band Fallbacks

Select `diagram-rendering` mode from request intent before probing tools (see `python-diagrams` cold `references/committed-azure-diagrams.md` and `references/setup.md`).

### Draw.io

Used only when explicitly requested (`mode=drawio`), never as a committed default or fallback. Use an installed `hediet.vscode-drawio` extension (`.drawio`, `.dio`, `.drawio.svg`, `.drawio.png`) or configured draw.io MCP; otherwise return `blocked` without installing extensions or substituting Mermaid.

### Python `diagrams` Library

Default for plain-language committed Azure HLD/LLD/diagram requests (`mode=committed`). Resolve `python-diagrams` across APM `.agents/skills/python-diagrams/`, native plugin `<installed-plugin-root>/skills/python-diagrams/`, or this repository source `squad-src/.github/skills/python-diagrams/` and follow `references/committed-azure-diagrams.md` and `references/setup.md` to emit one editable JSON source + SVG + PNG per view under `docs/architecture/`. Package discovery allows copying the tool bundle, but discovery is not runtime health: check Python, hashed packages, Graphviz `dot`, profile, and V25 icons separately without auto-installing, consenting, provisioning, or falling back to Mermaid.

## Consumer Override

The consumer owns every write to `.vscode/mcp.json`. The hve-squad APM package ships only the reference template at `.github/skills/squad/mcp.template.json` and never overwrites the consumer's MCP configuration. Consumers are free to:

* Adopt the template verbatim by copying its `inputs` and `servers` entries into their `.vscode/mcp.json`.
* Merge only selected entries from the template with servers they already have configured.
* Add servers the template does not include (for example, a community draw.io MCP, an Azure Cost MCP when one ships, or any other server they trust).
* Remove servers from their own `.vscode/mcp.json` at any time; dispatched roles will fall back per the capability map.

The HVE Core installer follows the same boundary. For the canonical merge pattern that consumers may reuse when seeding `.vscode/mcp.json` from multiple templates, see `apm_modules/microsoft/hve-core/.github/skills/installer/hve-core-installer/SKILL.md`. Treat that skill as a reference; do not duplicate its content into the squad package.
