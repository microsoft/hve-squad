// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { IqError } from "../errors.js";
import { checkText } from "../policy.js";
import type { TenantModerationPort, TenantPermissionPort, TenantReadPort, TenantSource } from "./tenant-provider.js";
import { TenantProviderBase } from "./tenant-provider.js";

export interface ManagedTenantSource extends TenantSource {
  lane: "managed-tenant";
  entraTenantScope: string;
  entraGroupScope: string;
  externalEndpointId: string; // identity only; no URL/token or endpoint construction
  deploymentStatus: "external-ready" | "unavailable";
  entraBindingVerified: boolean;
}

export class TenantFoundryProvider extends TenantProviderBase {
  readonly lane = "managed-tenant";
  constructor(source: ManagedTenantSource, read: TenantReadPort,
    permissions: TenantPermissionPort, moderation: TenantModerationPort) {
    super(source, read, permissions, moderation);
    if (source.lane !== this.lane || !source.entraTenantScope ||
      !source.entraGroupScope || !source.externalEndpointId ||
      source.entraTenantScope !== source.boundaryKey ||
      !["external-ready", "unavailable"].includes(source.deploymentStatus) ||
      typeof source.entraBindingVerified !== "boolean") throw new IqError("binding-invalid");
    try {
      for (const id of [source.entraTenantScope, source.entraGroupScope, source.externalEndpointId])
        checkText(id, 128, false);
    } catch { throw new IqError("binding-invalid"); }
  }

  protected retrievalCapability() {
    const source = this.source as ManagedTenantSource;
    if (source.deploymentStatus !== "external-ready" || !source.entraBindingVerified ||
      this.read.mode === "unavailable") return "unavailable" as const;
    return this.read.mode === "semantic" ? "semantic" as const : "lexical-degraded" as const;
  }
  deploymentStatus() {
    return (this.source as ManagedTenantSource).deploymentStatus;
  }
}
