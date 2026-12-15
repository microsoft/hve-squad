// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// Least-privilege Azure RBAC template for exported Foundry worker: {{CONNECTOR_ID}} (role: {{ROLE}})

targetScope = '{{BICEP_TARGET_SCOPE}}'

@description('Object ID (principalId) of the Microsoft Entra Agent Identity assigned to this Microsoft Foundry worker agent.')
param agentPrincipalId string

{{BICEP_ROLE_RESOURCES}}
