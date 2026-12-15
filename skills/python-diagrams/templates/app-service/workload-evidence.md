<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# App Service Internal Workload Evidence

## Scope and ALZ Applicability

* Workload slice: single-subscription internal web application deployed in `sub_workload` / `rg_workload` (`West Europe`).
* Azure Landing Zone applicability: `not-applicable` for this slice because no management group hierarchy, platform connectivity subscription, hub VNet, or Azure Policy assignment is evidenced in the workload source.

## Compute and Outbound VNet Integration

* `app_frontend` (`Microsoft.Web/sites`) and `app_backend` (`Microsoft.Web/sites`) are PaaS resources scoped to `rg_workload` outside `vnet_workload`.
* Only `app_backend` attaches to `snet_integration` (`10.20.1.0/24`, delegated to `Microsoft.Web/serverFarms`) through outbound VNet integration attachment `vnet_int_backend` (`Microsoft.Web/sites/networkConfig`).
* `app_frontend` has no outbound VNet integration attachment in this slice and calls `app_backend` over HTTPS (`443`).

## Private Endpoints and Data Services

* `snet_private_endpoints` (`10.20.2.0/24`) hosts three Private Endpoint network interfaces: `pe_sql`, `pe_storage`, and `pe_kv`.
* Target PaaS resources `sql_db` (`Microsoft.Sql/servers/databases`), `storage_acct` (`Microsoft.Storage/storageAccounts`), and `key_vault` (`Microsoft.KeyVault/vaults`) remain in `rg_workload` outside `vnet_workload` and receive traffic from their respective Private Endpoints over Private Link.

## Unresolved Ingress Boundary

* Upstream caller path, private ingress mechanism, and caller authentication boundary (`ingress_caller` inside `boundary_ingress`) are marked `unresolved` (`assoc_ingress_auth_unresolved`) until Application Gateway, Front Door Premium, or internal corporate routing and identity controls are confirmed; no unverified Entra ID, Managed Identity, RBAC, or Key Vault secret-reference control is claimed as implemented in this slice.

## Operations and Diagnostics View

* Diagnostic settings and platform telemetry from `app_frontend`, `app_backend`, `sql_db`, `storage_acct`, and `key_vault` into `log_analytics` (`Microsoft.OperationalInsights/workspaces`) are isolated in the companion `operations` view (`azure-webapp-ops`) so the primary `lld` view stays focused on runtime traffic and network containment.
