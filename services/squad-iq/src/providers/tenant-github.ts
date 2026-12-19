// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { IqError } from "../errors.js";
import { checkText } from "../policy.js";
import type { TenantModerationPort, TenantPermissionPort, TenantReadPort, TenantSource } from "./tenant-provider.js";
import { TenantProviderBase } from "./tenant-provider.js";

export interface GitHubTenantSource extends TenantSource {
  lane: "organization-github";
  organization: string;
  repository: string;
  // Verified separately by the organization owner. This is NOT a host GitHub
  // MCP authorization, token, or evidence of non-Azure compute/hosting.
  organizationBindingVerified: boolean;
  semanticBackendVerified: boolean;
}

export class TenantGitHubProvider extends TenantProviderBase {
  readonly lane = "organization-github";
  constructor(source: GitHubTenantSource, read: TenantReadPort,
    permissions: TenantPermissionPort, moderation: TenantModerationPort) {
    super(source, read, permissions, moderation);
    if (source.lane !== this.lane ||
      !/^[a-zA-Z0-9][a-zA-Z0-9-]{0,38}$/.test(source.organization) ||
      !/^[a-zA-Z0-9_.-]{1,100}$/.test(source.repository) ||
      typeof source.organizationBindingVerified !== "boolean" ||
      typeof source.semanticBackendVerified !== "boolean") throw new IqError("binding-invalid");
    try { checkText(source.organization, 64, false); checkText(source.repository, 128, false); }
    catch { throw new IqError("binding-invalid"); }
  }

  protected retrievalCapability() {
    const source = this.source as GitHubTenantSource;
    if (!source.organizationBindingVerified) return "unavailable" as const;
    // Repository/keyword search is not scoped semantic top-k. No backend is
    // bundled; fakes require an explicit independent verification flag.
    return source.semanticBackendVerified && this.read.mode === "semantic" ?
      "semantic" as const : this.read.mode === "unavailable" ?
        "unavailable" as const : "lexical-degraded" as const;
  }
}
