<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
# `{{CONNECTOR_ID}}` Foundry worker identity runbook

This export lifts the HVE Squad **`{{ROLE}}`** worker (`{{SOURCE_AGENT_NAME}}`) into **Microsoft Foundry** so Azure RBAC evaluates the worker's dedicated **Microsoft Entra Agent Identity** rather than the Squad Coordinator or the local human user.

## Generated artifacts

* Compiled Foundry system instructions (charter + inlined Squad rules): `docs/foundry/{{CONNECTOR_ID}}/instructions.md`
* Foundry agent specification (`{{FOUNDRY_HOSTING}}`): `docs/foundry/{{CONNECTOR_ID}}/foundry-agent.yaml`
* Least-privilege Azure RBAC Bicep (`{{RBAC_SCOPE}}`): `docs/foundry/{{CONNECTOR_ID}}/entra-rbac.bicep`
* Connector Contract 1.1 manifest: `{{MANIFEST_PATH}}`
* Mailbox & examples: `.connector-drops/{{CONNECTOR_ID}}/`, `{{REQUEST_EXAMPLE_PATH}}`, `{{RESULT_EXAMPLE_PATH}}`
* File-drop bridge script: `{{RUNNER_PATH}}`

## Step 1: Create the worker in Microsoft Foundry and enable its Entra Agent ID

1. Open your Microsoft Foundry project (or deploy via `microsoft-foundry` / `azd`) and create an agent matching `docs/foundry/{{CONNECTOR_ID}}/foundry-agent.yaml`:
   * **Hosting mode:** `{{FOUNDRY_HOSTING}}`
   * **System instructions:** paste or upload `docs/foundry/{{CONNECTOR_ID}}/instructions.md`
   * **Identity:** assign a dedicated **Microsoft Entra Agent Identity** (never share this identity with other Squad roles).
2. Copy the new agent's **Entra Object ID (`principalId`)**, **Foundry Project HTTPS Endpoint**, and **Foundry Agent ID**.

## Step 2: Assign least-privilege Azure RBAC to the worker's Entra Agent ID

Review `docs/foundry/{{CONNECTOR_ID}}/entra-rbac.bicep` (`{{RBAC_SUMMARY}}`), preview with `what-if`, and apply at the intended scope:

```powershell
{{RBAC_DEPLOY_COMMAND}}
```

## Step 3: Validate and bind the worker in HVE Squad (`mode: replace`)

1. Validate the closed Connector Contract 1.1 manifest:

```powershell
pwsh -NoProfile -File ".agents/skills/squad/scripts/Test-SquadConnectorManifest.ps1" -ManifestPath "{{MANIFEST_PATH}}"
```

2. Preview the `replace` binding so `{{ROLE}}` routes exclusively to this Foundry worker (add `-Confirmed` after reviewing the preview):

```powershell
pwsh -NoProfile -File ".agents/skills/squad/scripts/Register-SquadConnector.ps1" `
  -RepoRoot "." `
  -ManifestPath "{{MANIFEST_PATH}}" `
  -BindingId "{{CONNECTOR_ID}}-binding" `
  -RoleMode replace `
  -TargetRole {{ROLE}} `
  -MemberName "{{DISPLAY_NAME}}" `
  -DefaultExecution connector `
  -RunId "{{CONNECTOR_ID}}-registration"
```

## Step 4: Enforce local credential hygiene and run the bridge

1. Keep `@azure/mcp` and ambient Azure deployment credentials out of local `.vscode/mcp.json` when you want non-connected local roles (such as `researcher`, `lead`, or `backlog-executor`) to have zero direct Azure access.
2. Verify transport locally without credentials first:

```powershell
pwsh -NoProfile -File "{{RUNNER_PATH}}" -Once
```

3. Connect the bridge to your live Foundry worker (the bridge requests an Entra token only for `https://ai.azure.com`; downstream Azure calls inside Foundry execute under the worker's own **Entra Agent ID**):

```powershell
$env:FOUNDRY_PROJECT_ENDPOINT = "https://<your-foundry-resource>.services.ai.azure.com/api/projects/<project>"
$env:FOUNDRY_AGENT_ID = "<foundry-agent-id>"
pwsh -NoProfile -File "{{RUNNER_PATH}}"
```

4. Dispatch work normally through `/squad`. First dispatch writes `<taskId>.request.json` and returns `awaiting`; once the bridge writes `<taskId>.result.json`, resume the same `taskId`. Every external output remains marked `external, unverified` and human Impactful-Action Gates remain enforced.
