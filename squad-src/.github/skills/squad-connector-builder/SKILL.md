---
name: squad-connector-builder
description: "Prepare or template a contract-compatible Squad Connector, validate it, and leave a runnable removable adapter example and step-by-step runbook. Run explicitly with /squad-connector-builder."
argument-hint: "[request=...] [mode=interactive|template] [destination=<path>]"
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

# Squad Connector Builder

Read installed `squad/references/responsible-use.md` once. Do this work yourself
and dispatch no other agent.

Help the user create a connector without inventing a transport or schema.

Resolve every `scripts/` and `references/` path below against the installed
`squad` skill folder, a sibling of this skill.

## Inputs

The request (what to connect and any known connector values), `mode`
(`interactive` scaffold or `template` placeholders), and `destination`
(repository root, confirmed before writing). Do not ask again for values already
present, and never accept credentials.

## Required flow

1. Read `references/builder-workflows.md`, then read
   `references/connector-contract.md` only when explaining a contract field or
   resolving validation. Do not preload other Squad operating references.
2. Ask whether the user wants a configured interactive scaffold or editable
   placeholders. For a configured scaffold, gather only missing values:
   destination, connector id, `agent` or `orchestrator`, capabilities, allowed
   work roles, contact, endpoint version, deadline, and retry cap. Ask one
   focused question at a time; never request a credential.
3. Show the proposed files and values. On confirmation, invoke
   `scripts/New-SquadConnector.ps1`; do not recreate its deterministic file work
   manually.
4. Invoke `scripts/Test-SquadConnectorManifest.ps1` for a configured manifest.
   For a template, name every reported `REPLACE_*` placeholder.
5. Return the generated paths, validation status, prerequisites, runner command,
   the `Register-SquadConnector.ps1` preview/confirmation handoff, customization
   points, and safe-rerun behavior. Point the user to the generated runbook for
   the full end-to-end sequence.

## Boundaries

Use connector contract 1.1 and `transport: file` only. Never add command, URL,
agent-path, or secret fields to a manifest. Never overwrite a customized file,
run an external endpoint, register a binding, or edit squad state on the user's
behalf. The generated runner is removable consumer-owned example code, not an
HVE execution authority.
