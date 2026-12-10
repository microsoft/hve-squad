<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Shared Azure Landing Zone Workload Evidence

## Platform and Workload Ownership

* `alz_context.applicability` is `applies` with `scope: shared`.
* Platform Connectivity subscription (`sub_platform_connectivity`, owner `platform`) hosts the central Private DNS zone `privatelink.database.windows.net` (`dns_sql_private`).
* Platform Management subscription (`sub_platform_management`, owner `platform`) hosts the central Log Analytics workspace (`law_platform`).
* Workload subscription (`sub_workload_app`, owner `workload`) hosts `rg_workload_app`, `vnet_spoke_app` (`10.40.0.0/16`), `app_api` (`Microsoft.Web/sites`), and `sql_orders` (`Microsoft.Sql/servers/databases`).
* No hub VNet, VNet peering, Azure Firewall, or DNS Private Resolver is evidenced in this slice, and none is fabricated.

## Spoke Networking and Private Endpoint

* `app_api` resides in `rg_workload_app` outside `vnet_spoke_app` and attaches to `snet_api_integration` (`10.40.1.0/24`, delegated to `Microsoft.Web/serverFarms`) through `vnet_int_api`.
* `pe_sql_orders` resides in `snet_spoke_pe` (`10.40.2.0/24`) and connects to `sql_orders` over Azure Private Link.
* Private DNS resolution (`assoc_pe_dns_zone`) links `pe_sql_orders` to the platform-owned `dns_sql_private` zone in `sub_platform_connectivity` as a control-plane association.

## Platform Diagnostics and Governance

* Workload resources `app_api` and `sql_orders` forward diagnostic telemetry to the platform-owned `law_platform` workspace in `sub_platform_management`, isolated in the `shared-alz-ops` operations view.
