---
description: "Starts the Squad Foundry Exporter to lift an existing HVE Squad worker role into Microsoft Foundry with a dedicated Entra Agent ID, least-privilege RBAC Bicep template, and Connector Contract 1.1 scaffold"
agent: Squad Foundry Exporter
argument-hint: "[role=<role>] [connectorId=<id>] [contact=<email>] [hosting=auto|prompt-agent|hosted-container] [rbacScope=auto|none|resourceGroup|subscription] [destination=<path>]"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad Foundry Exporter

## Inputs

* `${input:request}` (Optional): Which Squad worker role(s) to lift to Microsoft Foundry and any RBAC scope or hosting preferences.
* `${input:role}` (Optional): Squad work role to export (for example `azure-architect`, `iac-author`, `deployer`, `azure-diagnose`, `asbuilt-author`, `backlog-executor`).
* `${input:connectorId}` (Optional): Lower-kebab-case connector identifier (defaults to `foundry-<role>`).
* `${input:contact}` (Optional): Non-secret team or owner contact recorded in the Connector 1.1 manifest.
* `${input:hosting}` (Optional): `auto`, `prompt-agent`, or `hosted-container`.
* `${input:rbacScope}` (Optional): `auto`, `none`, `resourceGroup`, or `subscription`.
* `${input:destination}` (Optional): Repository root to scaffold. Defaults to the active workspace after confirmation.

## Requirements

1. Hand supplied values to `Squad Foundry Exporter` and ask only for missing required decisions.
2. Preview the role's Foundry hosting mode, Entra Agent ID RBAC scope, and generated paths, then run `scripts/Export-SquadFoundryAgent.ps1` and `scripts/Test-SquadConnectorManifest.ps1` on confirmation.
3. Preserve Squad governance boundaries and never request or write credentials.
