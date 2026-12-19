// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { IqError } from "../errors.js";
import { checkText } from "../policy.js";
import type { TenantDocument, TenantModerationPort, TenantPermissionPort,
  TenantReadPort, TenantSource } from "./tenant-provider.js";
import { TenantProviderBase } from "./tenant-provider.js";

export interface SharePointTenantSource extends TenantSource {
  lane: "sharepoint-tenant";
  siteId: string;
  libraryId: string;
  existingKnowledgeBaseId: string;
  mode: "indexed" | "remote";
  // An installed connector is not proof of API version, M365 licensing,
  // Markdown support, source mapping, ACL propagation or revocation latency.
  modeVerified: boolean;
  markdownMappingVerified: boolean;
}

export class TenantSharePointProvider extends TenantProviderBase {
  readonly lane = "sharepoint-tenant";
  constructor(source: SharePointTenantSource, read: TenantReadPort,
    permissions: TenantPermissionPort, moderation: TenantModerationPort) {
    super(source, read, permissions, moderation);
    if (source.lane !== this.lane || !source.siteId || !source.libraryId ||
      !source.existingKnowledgeBaseId || !["indexed", "remote"].includes(source.mode) ||
      typeof source.modeVerified !== "boolean" || typeof source.markdownMappingVerified !== "boolean") {
      throw new IqError("binding-invalid");
    }
    try {
      for (const id of [source.siteId, source.libraryId, source.existingKnowledgeBaseId])
        checkText(id, 128, false);
    } catch { throw new IqError("binding-invalid"); }
  }

  protected retrievalCapability() {
    const source = this.source as SharePointTenantSource;
    if (!source.modeVerified || !source.markdownMappingVerified ||
      this.read.mode === "unavailable") return "unavailable" as const;
    return this.read.mode === "semantic" ? "semantic" as const : "lexical-degraded" as const;
  }

  // No retrieved snippet becomes authority. An indexed/remote derivative must
  // map to exactly one approved canonical Markdown source/ID.
  protected verifyDocument(document: TenantDocument) {
    const source = this.source as SharePointTenantSource;
    if (!document.derivative || document.derivative.sourceId !== source.sourceId ||
      document.derivative.learningId !== document.learningId) throw new IqError("invalid-result");
  }
}
