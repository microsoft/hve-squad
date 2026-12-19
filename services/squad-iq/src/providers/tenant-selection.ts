// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import type { ServiceConfig } from "../policy.js";
import type { TenantLane, TenantProviderPort } from "./tenant-provider.js";

// Projection of the EXISTING learning-settings.json 1.0 preference. The host
// still owns parsing, persistence and connection/admission verification. This
// selector never reads/writes settings, prompts, grants auth, or changes the
// selected binding, and does not add a second service configuration.
export function selectTenantProvider(preference: unknown, config: ServiceConfig,
  providers: Partial<Record<TenantLane, TenantProviderPort>>): TenantProviderPort | null {
  if (!preference || typeof preference !== "object" || Array.isArray(preference) ||
    config.deploymentScope !== "tenant" || config.binding.targetScope !== "tenant") return null;
  const record = preference as Record<string, unknown>;
  if (Object.keys(record).sort().join(",") !== "connectionBindingId,schemaVersion,storage,switches" ||
    record.schemaVersion !== "1.0" || !record.switches || typeof record.switches !== "object" ||
    Array.isArray(record.switches)) return null;
  const switches = record.switches as Record<string, unknown>;
  if (Object.keys(switches).sort().join(",") !== "feedback,propose,query" ||
    Object.values(switches).some(value => typeof value !== "boolean")) return null;
  if (record.storage === "local-only" && record.connectionBindingId === null) return null;
  if (record.connectionBindingId !== config.binding.bindingId ||
    !["organization-github", "sharepoint-tenant", "managed-tenant"].includes(record.storage as string)) return null;
  const lane = record.storage as TenantLane;
  const provider = providers[lane];
  return provider?.lane === lane ? provider : null;
}
