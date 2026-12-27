---
name: squad-builder-workflows
description: "Progressively loaded decisions and scripted workflows for connector and external endpoint builders."
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "1.0"
  last_updated: "2026-11-18"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Builder Workflows

The two builders own conversation and decisions. These scripts own repeatable
filesystem work:

| Script | Deterministic responsibility |
|---|---|
| `scripts/New-SquadConnector.ps1` | Render a 1.1 manifest, mailbox guidance, examples, removable runner, and connector runbook |
| `scripts/New-SquadExternalEndpoint.ps1` | Create endpoint/worker charters and a skill, or preserve an existing implementation and add only integration artifacts |
| `scripts/Export-SquadFoundryAgent.ps1` | Lift a shipped Squad work role into a Microsoft Foundry + Entra Agent ID bundle (compiled instructions, Foundry YAML, least-privilege RBAC Bicep, 1.1 manifest, bridge runner, and runbook) |
| `scripts/Test-SquadConnectorManifest.ps1` | Reuse the connector validator and reject placeholders or inconsistent builder values |
| `scripts/Register-SquadConnector.ps1` | Preview and confirm a new replace/add binding in an initialized squad without dispatching the Scribe |

Resolve scripts relative to the installed `squad` skill. Typical roots are
`.agents/skills/squad/` for APM and `skills/squad/` for a plugin. Do not copy
their implementation into the agent response.

## Connector builder

### Decision order

1. **Mode** — configured interactive scaffold or editable template.
2. **Destination** — an existing trusted repository root.
3. **Identity** — a stable lower-kebab-case connector id.
4. **Endpoint kind** — `agent` for one endpoint result or `orchestrator` for
   output-slot fan-out.
5. **Capabilities and roles** — factual capabilities and ordinary work-role
   allowlist. HVE coordinators, Scribe, and council cannot be connected.
6. **Operations** — non-secret contact, endpoint version, positive deadline,
   and non-negative retry cap.

Never collect a token, password, connection string, private key, or executable
command. The contract's closed manifest has no place for them.

### Configured invocation

After preview and confirmation, pass arrays as arrays rather than comma-joined
text:

```powershell
pwsh -File "<skill-root>/scripts/New-SquadConnector.ps1" `
  -WorkspaceRoot "<repository-root>" `
  -ConnectorId "org-research" `
  -EndpointKind agent `
  -Capabilities @("Researches approved repository sources") `
  -Roles @("researcher") `
  -Contact "integrations@example.invalid"
```

Then validate:

```powershell
pwsh -File "<skill-root>/scripts/Test-SquadConnectorManifest.ps1" `
  -ManifestPath "<repository-root>/connectors/org-research.json"
```

### Editable-template invocation

```powershell
pwsh -File "<skill-root>/scripts/New-SquadConnector.ps1" `
  -WorkspaceRoot "<repository-root>" `
  -EditableTemplate
```

Report all four placeholders:

* `REPLACE_CONNECTOR_ID`
* `REPLACE_CAPABILITY`
* `REPLACE_ROLE`
* `REPLACE_CONTACT`

Validation must remain red until they are resolved.

### Deterministic registration

After the manifest validates and the squad exists, register one new binding with
the confirmed values:

```powershell
pwsh -NoProfile -File "<skill-root>/scripts/Register-SquadConnector.ps1" `
  -RepoRoot "<repository-root>" `
  -ManifestPath "connectors/org-research.json" `
  -BindingId "research-org" `
  -RoleMode replace `
  -TargetRole researcher `
  -MemberName "Org Researcher" `
  -DefaultExecution connector `
  -RunId "research-connector-registration"
```

The first command is a read-only preview. Inspect its binding, target, member,
manifest, and `aiCost: none` receipt; after human confirmation, rerun it with
`-Confirmed`. The apply transaction writes only `team.md`, `routing.md`, and an
append-only registration decision, checks the ledger read-only, and leaves
history, consumption, notifications, and `state.json` byte-identical. An exact
rerun returns `unchanged`.

For `-RoleMode add`, supply `-AlignedRole`, `-DeliverableRoot`, `-RoutePattern`,
`-AutonomyTier`, and the intended `-ParallelEligible` flag. These values add the
distinct `Squad Connector` member and explicit route. The script intentionally
supports only new registrations: change/removal of an identity-bearing binding
keeps the Scribe-owned retirement-evidence path in `connector-role-modes.md`.

### Output and runner

A configured run creates:

* `connectors/<id>.json` and `connectors/<id>.ownership.json`;
* `.connector-drops/README.md` and an endpoint mailbox;
* request/result examples under `connectors/examples/`;
* `scripts/Run-<id>-Connector.ps1`;
* `docs/<id>-connector-runbook.md`.

The `.ownership.json` sidecar records explicit connector-owned files, external
dependencies, and non-secret `connectionBindingRefs` for portable bundle export
([portable-bundle-contract.md](portable-bundle-contract.md)).

The runner is executable with PowerShell 7.4 and needs no credential. It polls
only requests, ignores snapshots/private state, writes new example artifacts
under request-declared roots, and atomically publishes a result. It deliberately
produces a transport receipt rather than pretending to perform domain work.
Users replace `Invoke-ExampleEndpoint`, replace the whole runner, or remove it.

## External agent/orchestrator builder

### Decision order

1. **Action** — create or adapt. Adaptation never modifies the existing path.
2. **Endpoint kind** — standalone `agent` or multi-agent `orchestrator`.
3. **Execution environment** — the consumer's actual host, SDK, CLI, worktree,
   and secret store. These inform the runbook, never the manifest.
4. **Responsibilities** — bounded, non-overlapping duties. Each responsibility
   becomes a worker in orchestrator create mode.
5. **Skills** — inspect installed HVE Core and consumer skills by exact name.
   Reuse a matching skill. Supply only missing practice requirements to the
   generated editable skill.
6. **Connector values** — capabilities, roles, contact, version, deadline, and
   retry cap as above.

### Create invocation

```powershell
pwsh -File "<skill-root>/scripts/New-SquadExternalEndpoint.ps1" `
  -WorkspaceRoot "<repository-root>" `
  -Mode Create `
  -ConnectorId "org-delivery" `
  -EndpointKind orchestrator `
  -Capabilities @("Implements bounded changes", "Validates changes") `
  -Roles @("developer") `
  -Responsibilities @("Implement the approved change", "Validate the resulting diff") `
  -SkillRequirements @("Follow repository conventions", "Run existing tests") `
  -Contact "integrations@example.invalid"
```

Create mode adds a user-invocable endpoint, non-user-invocable workers when
needed, an editable consumer skill, connector artifacts, and separate endpoint
and connector runbooks. Missing skill requirements remain an explicit `TODO`;
the builder must name it.

### Adapt invocation

```powershell
pwsh -File "<skill-root>/scripts/New-SquadExternalEndpoint.ps1" `
  -WorkspaceRoot "<repository-root>" `
  -Mode Adapt `
  -ConnectorId "org-existing-research" `
  -EndpointKind agent `
  -Capabilities @("Researches approved sources") `
  -Roles @("researcher") `
  -Responsibilities @("Return a cited research note") `
  -ExistingPath "tools/existing-research-agent" `
  -Contact "integrations@example.invalid"
```

Adapt mode checks that the path exists, never edits it, and creates the
connector artifacts plus `docs/<id>-adaptation-runbook.md`. That runbook maps
request fields and output envelopes to the existing implementation and explains
where missing native-host skills must be installed.

## Foundry worker identity exporter

The `squad-foundry-exporter` skill (`/squad-foundry-exporter`) lifts an existing HVE Squad
work role into Microsoft Foundry without modifying `Squad Coordinator` or
requiring a local credential broker:

1. **Role** — choose an eligible shipped work role (`azure-architect`,
   `azure-diagnose`, `asbuilt-author`, `cost-manager`, `observability`,
   `iac-author`, `deployer`, `backlog-executor`, `modernizer`, `performance`,
   `researcher`, `developer`, `technical-writer`, `data-scientist`,
   `vuln-manager`, `risk-manager`). Governance roles (`coordinator`,
   `federation-coordinator`, `scribe`, `council`) are rejected.
2. **Hosting and RBAC posture** — `auto` selects `prompt-agent` for read-only
   or MCP-backed roles and `hosted-container` for CLI-executing roles
   (`iac-author`, `deployer`, `developer`), alongside least-privilege built-in
   Azure RBAC (`Reader`, `Monitoring Reader`, `Log Analytics Reader`,
   `Cost Management Reader`, resource-group `Contributor`, or explicit zero
   Azure RBAC for roles such as `backlog-executor`).
3. **Export invocation**:

```powershell
pwsh -NoProfile -File "<skill-root>/scripts/Export-SquadFoundryAgent.ps1" `
  -WorkspaceRoot "<repository-root>" `
  -Role "azure-architect" `
  -Contact "platform@example.invalid"
```

4. Validate the generated `connectors/<id>.json` with
   `Test-SquadConnectorManifest.ps1`, deploy `docs/foundry/<id>/entra-rbac.bicep`
   against the Foundry worker's Entra Agent Identity `principalId`, and register
   with `Register-SquadConnector.ps1 -RoleMode replace -DefaultExecution connector`.

## Safe reruns and completion

Every script preflights its complete write plan. Existing byte-identical files
are reported `unchanged`; any differing file aborts the entire write before a
new file is created. There is no force switch. To adopt new generated content,
the consumer compares and edits it deliberately.

Before completion:

1. Parse the script's JSON result.
2. Require manifest validation `status: ok` for configured output.
3. Name generated paths, unchanged paths, conflicts, and placeholders.
4. Give the exact `-Once` runner command and prerequisites.
5. Explain direct endpoint testing, trusted adapter mapping, connector
   registration through `Register-SquadConnector.ps1`, first dispatch
   (`awaiting`), same-task resume, and human review of external results.
6. Remind the user that no credential was generated or requested.
