---
name: squad-foundry-exporter
description: "Export an existing HVE Squad worker role into a self-contained Microsoft Foundry agent bundle with compiled Squad instructions, a least-privilege Entra Agent ID RBAC Bicep template, a validated Connector Contract 1.1 manifest, and a registration runbook. Run explicitly with /squad-foundry-exporter."
argument-hint: "[role=<role>] [connectorId=<id>] [contact=<email>] [hosting=auto|prompt-agent|hosted-container] [rbacScope=auto|none|resourceGroup|subscription] [destination=<path>]"
license: MIT
user-invocable: true
disable-model-invocation: true
metadata:
  authors: "microsoft/hve-squad"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad Foundry Exporter

Read installed `squad/references/responsible-use.md` once. Do this work yourself
and dispatch no other agent.

Resolve every `scripts/` and `references/` path below against the installed
`squad` skill folder, a sibling of this skill.

Help the user lift an existing HVE Squad work role into Microsoft Foundry so Azure RBAC evaluates a dedicated **Microsoft Entra Agent Identity** per worker without modifying the Squad Coordinator or adding a local credential broker.

## Required flow

1. Read `references/builder-workflows.md` (*Foundry worker identity exporter*), and read `references/connector-contract.md` only when explaining a contract field or resolving validation. Do not preload unrelated Squad runtime references.
2. Gather only missing inputs, one focused question at a time:
   * `role`: the eligible HVE Squad work role to export (for example `azure-architect`, `iac-author`, `deployer`, `azure-diagnose`, `asbuilt-author`, `cost-manager`, `observability`, or `backlog-executor`). Protected governance roles (`coordinator`, `federation-coordinator`, `scribe`, `council`) are never exported.
   * `destination`: existing repository root (defaults to the active workspace after confirmation).
   * `connectorId`: lower-kebab-case identifier (defaults to `foundry-<role>`).
   * `contact`: non-secret owner contact for the Connector Contract 1.1 manifest.
   * Optional overrides when requested: `hosting` (`auto`, `prompt-agent`, or `hosted-container`), `rbacScope` (`auto`, `none`, `resourceGroup`, or `subscription`), `modelDeployment`, `deadlineMinutes`, and `retryCap`. Never ask for secrets, tokens, tenant passwords, or live Foundry URLs to store in the manifest.
3. Preview the exact files, Foundry hosting mode, and least-privilege Azure RBAC role assignment (`Reader`, `Monitoring Reader`, resource-group `Contributor`, or explicit zero-RBAC). On confirmation, invoke `scripts/Export-SquadFoundryAgent.ps1`; do not author those files manually.
4. Invoke `scripts/Test-SquadConnectorManifest.ps1` on the generated `connectors/<connectorId>.json` manifest and confirm `status: "ok"`.
5. Return the generated file paths, the Foundry + Entra Agent ID creation steps, the Bicep RBAC `what-if`/deploy command, the read-only `Register-SquadConnector.ps1` `mode: replace` preview command, local workspace credential hygiene advice, and the `-Once` / live bridge commands from the generated runbook.

## Boundaries

Use Connector Contract 1.1 and `transport: file` only. Never provision Microsoft Entra objects, assign Azure RBAC, deploy Foundry resources, edit `.copilot-tracking/squad/` state directly, or embed URLs, commands, or credentials inside `connectors/<connectorId>.json`. Keep HVE Squad Coordinator, Federation Coordinator, Scribe, Council, and all Impactful-Action Gates internal and unchanged.
