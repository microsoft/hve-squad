---
description: "Capability-aware MCP routing for squad dispatched roles, with named fallbacks when an MCP is absent"
applyTo: '**/.copilot-tracking/squad/**/team.md'
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad MCP Capability Conventions

These conventions tell the Squad Coordinator and every dispatched role how to choose between an MCP server and a non-MCP default for a capability. Dispatched roles name the capability they need, check whether a preferred MCP is configured in the workspace, and either use it or fall back to the named default without breaking the flow.

The hve-squad package ships a reference template at `.github/skills/squad/mcp.template.json` (alongside the squad skill `SKILL.md`) that the consumer may merge into `.vscode/mcp.json`. The package does not read or write `.vscode/mcp.json`.

## Capability Map

The coordinator passes a capability hint to each dispatched role when the role needs a tool that varies by workspace configuration. The role consults the capability map below, prefers the listed MCP when present, and otherwise uses the named fallback.

| Capability         | Preferred MCP                                | Non-MCP Fallback                                                                |
|--------------------|----------------------------------------------|---------------------------------------------------------------------------------|
| diagram-rendering  | A draw.io MCP server when one is configured  | Render Mermaid in chat; or author Mermaid in repository markdown                |
| ADO query          | `@azure-devops/mcp` (Microsoft official)     | Squad Researcher against the Azure DevOps REST API with a user-supplied PAT  |
| tracker-write      | `@azure-devops/mcp` (ADO), `github` MCP (GitHub), or the `jira` skill (Jira) | **None.** The role returns `blocked` — see *No Fallback for Writes* below   |
| Azure-pricing      | `msftnadavbh/AzurePricingMCP` community server | Squad Researcher against the Azure Retail Prices REST API (`https://prices.azure.com/api/retail/prices`) |
| azure-resource     | `@azure/mcp` (official Azure MCP server)      | Squad Researcher against the Azure CLI (`az`) and the Azure Resource Graph / Resource Manager REST APIs using the user's `az login` context |
| architecture-docs  | `microsoft-docs` MCP when configured         | Squad Researcher against `learn.microsoft.com` via web fetch                 |
| code-context       | `context7` MCP when configured               | Squad Researcher against the published library documentation                 |
| github-issue       | `github` MCP (GitHub official) when configured | The `gh` CLI when authenticated; otherwise an in-chat ping (no remote approval) |

Power Platform, Dataverse, and Agents SDK MCPs are used only if the consumer already installed them. Otherwise author files or escalate. Never install, consent, or provision.

"Preferred MCP" names the server the role tries first; "Non-MCP Fallback" is what the role uses when that MCP is absent, unreachable, or returns an error.

The `github-issue` capability backs the remote approval channel in `.github/instructions/squad/squad-notifications.instructions.md`. Its fallback chain is `github` MCP → `gh` CLI → in-chat: on a headless VM an authenticated `gh` CLI is sufficient, and when neither is available the squad degrades to in-chat approval.

The `azure-resource` capability backs the squad's Azure governance discovery, as-built inventory, and diagnose roles. It reads Azure control-plane data (policy assignments, Resource Graph results, and Azure Monitor logs) through `@azure/mcp`, and falls back to the `az` CLI and Azure Resource Graph / Resource Manager REST APIs under the user's `az login` context in `off` and `advisory` identity modes when that MCP is absent. All reads on this path are non-destructive.

### No Fallback for Writes

`tracker-write` has no fallback by design. Read rows can safely reach the same data by another route, whereas a write creates real work items in a team's backlog through a path the user did not configure.

When the ADO MCP is absent for `tracker=ado`, or the `jira` skill is unavailable for `tracker=jira`, the role returns `blocked` naming the missing capability rather than falling back to the Azure DevOps REST API with a user PAT. Read access and write access are separate grants. The *Graceful Degradation* rule below does not apply to `tracker-write`; its escalation path does.

### Worker Identity Isolation (#290)

See `.github/skills/squad/references/worker-identity-contract.md`:

* **`off` and `advisory` modes**: Preserve the `@azure/mcp` → `az` CLI / REST and `@azure-devops/mcp` → PAT REST fallbacks above. Local `az login`, user PATs, and workspace-shared stdio `@azure/mcp` execute under the signed-in user's principal (`declared-only` or unbrokered), not a per-worker Entra Agent ID.
* **`strict` (`identity-required`) mode**: Shared-principal fallback (`no-shared-principal-fallback`) is forbidden for `azure-resource`, `ADO query`, `tracker-write`, and authenticated `cost-management:read` or SQL queries. Specialists do not fall back from a worker-bound MCP/broker surface to local `az login`, `Invoke-Sqlcmd` / `sqlcmd`, user PATs, or shared `Squad Researcher` credentials; when the host-attested worker-bound surface is absent or fails auth, return `blocked` naming the capability and the `strict` identity-isolation rule.

## Capability Hint Contract

The Squad Coordinator includes `capability=<name>` in the subagent invocation when a dispatched role needs a configurable tool:

1. Check whether the preferred MCP for `<name>` is configured in the active workspace.
2. When configured and reachable (and worker-bound in `strict` mode), use it for the turn.
3. When absent or failing, use the named fallback in `off`/`advisory` mode, or return `blocked` in `strict` mode for protected capabilities.
4. Record `used: <preferred-mcp>` or `used: <fallback-name>` in the response so the Scribe records the path in `history/<agent>.md`.

## Graceful Degradation

In `off` and `advisory` modes, dispatched roles use the named fallback when the preferred MCP is unavailable and surface the choice in their response. When neither the preferred MCP nor an allowed fallback can satisfy the capability (including `strict` mode without a host-attested worker-bound surface), the role returns `blocked` naming the capability and failed paths, and the coordinator escalates per the routing rules.

## Out-of-Band Fallbacks

Two capabilities have no official MCP server and use out-of-band tools alongside VS Code rather than `.vscode/mcp.json`.

### Draw.io

Install the `hediet.vscode-drawio` VS Code extension to edit `.drawio`, `.dio`, `.drawio.svg`, and `.drawio.png` files offline. Dispatched roles needing richer diagrams than Mermaid ask the user to open or create a `.drawio` file in the workspace.

### Python `diagrams` Library

Run the Python `diagrams` library through the `python-foundational` skill or terminal to render PNG/SVG architecture diagrams via Graphviz, and reference the output in the response.

## Consumer Override

The consumer owns `.vscode/mcp.json`. The hve-squad package ships only `.github/skills/squad/mcp.template.json` and does not overwrite `.vscode/mcp.json`. Consumers may adopt the template verbatim, merge selected entries, add trusted servers, or remove servers at any time. For the canonical merge pattern across templates, see `apm_modules/microsoft/hve-core/.github/skills/installer/hve-core-installer/SKILL.md`.
