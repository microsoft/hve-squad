---
name: squad-foundry-exporter
description: "Starts the Squad Foundry Exporter to lift an existing HVE Squad worker role into Microsoft Foundry with compiled instructions, a least-privilege Entra Agent ID RBAC Bicep template, and a validated Connector Contract 1.1 scaffold."
license: MIT
metadata:
  authors: "microsoft/hve-squad"
---

# Squad Foundry Exporter

Read installed `squad/references/responsible-use.md` once.

## Inputs

* **request** (optional): Which Squad work role(s) to lift to Microsoft Foundry and any hosting or RBAC preferences.
* **role** (optional): Shipped Squad work role to export (for example `azure-architect`, `iac-author`, `deployer`, `azure-diagnose`, `asbuilt-author`, `backlog-executor`).
* **connectorId** (optional): Lower-kebab-case connector id (defaults to `foundry-<role>`).
* **contact** (optional): Non-secret contact for the Connector Contract 1.1 manifest.
* **hosting** (optional): `auto`, `prompt-agent`, or `hosted-container`.
* **rbacScope** (optional): `auto`, `none`, `resourceGroup`, or `subscription`.
* **destination** (optional): Existing repository root to scaffold.

## Flow

1. Dispatch supplied values to `Squad Foundry Exporter` and ask only for missing required decisions.
2. Let the exporter preview the Foundry hosting mode, least-privilege Entra Agent ID RBAC assignment, and target paths, then invoke `Export-SquadFoundryAgent.ps1` and `Test-SquadConnectorManifest.ps1`.
3. Return the generated paths, Foundry + Entra Agent ID creation steps, Bicep RBAC command, `Register-SquadConnector.ps1` preview command, and bridge instructions. Never pass credentials.

## Invocation

Dispatch this request to the `Squad Foundry Exporter` agent. The skill does not render files itself.