// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { IqError } from "../../src/errors.js";
import { proposalDigest, sha256 } from "../../src/policy.js";
import { TenantGitHubProvider, type GitHubTenantSource } from "../../src/providers/tenant-github.js";
import { TenantSharePointProvider, type SharePointTenantSource } from "../../src/providers/tenant-sharepoint.js";
import { TenantFoundryProvider, type ManagedTenantSource } from "../../src/providers/tenant-foundry.js";
import { partitionKey, type ModerationStatus, type RetrievalCapability, type TenantDocument,
  type TenantLane, type TenantModerationPort, type TenantOperation, type TenantPartition,
  type TenantPermissionPort, type TenantReadPort, type TenantSource, type PermissionSnapshot
} from "../../src/providers/tenant-provider.js";
import type { Proposal, Query, TenantGrant } from "../../src/providers/provider.js";
import { tenantId } from "./fakes.js";

export class FakeTenantRead implements TenantReadPort {
  mode: RetrievalCapability = "unavailable";
  readonly candidates = new Map<string, Array<{ learningId: string; nativeScore: number }>>();
  readonly documents = new Map<string, TenantDocument>();
  readonly calls: TenantPartition[] = [];
  readonly queries: Query[] = [];
  async retrieve(query: Query, partition: TenantPartition, _signal: AbortSignal) {
    this.calls.push({ ...partition });
    this.queries.push(query);
    return this.candidates.get(partitionKey(partition)) ?? [];
  }
  async canonical(id: string, partition: TenantPartition, _signal: AbortSignal) {
    return this.documents.get(`${partitionKey(partition)}:${id}`) ?? null;
  }
  add(partition: TenantPartition, document: TenantDocument, nativeScore = 0.9) {
    const key = partitionKey(partition);
    this.documents.set(`${key}:${document.learningId}`, document);
    this.candidates.set(key, [...this.candidates.get(key) ?? [],
      { learningId: document.learningId, nativeScore }]);
  }
}

export class FakeTenantPermissions implements TenantPermissionPort {
  members = new Set(["member-a"]);
  moderators = new Set(["member-a"]);
  callerAclPresent = true;
  deniedDocuments = new Set<string>();
  calls: TenantOperation[] = [];
  identitySeen: PermissionSnapshot[] = [];
  async authorize(operation: TenantOperation, source: TenantSource,
    identity: PermissionSnapshot, grant: TenantGrant, _signal: AbortSignal) {
    this.calls.push(operation);
    this.identitySeen.push(identity);
    const sourceAllowed = source.lane === "organization-github" ?
      (source as GitHubTenantSource).organization === "example-org" &&
        (source as GitHubTenantSource).repository === "private-rules" :
      source.lane === "sharepoint-tenant" ?
        (source as SharePointTenantSource).siteId === "site-a" &&
          (source as SharePointTenantSource).libraryId === "library-a" &&
          this.callerAclPresent :
        (source as ManagedTenantSource).entraTenantScope === grant.boundaryKey &&
          (source as ManagedTenantSource).entraGroupScope === "group-a";
    return this.members.has(identity.memberName) && sourceAllowed &&
      source.boundaryKey === grant.boundaryKey &&
      (operation !== "moderate" || this.moderators.has(identity.memberName));
  }
  async canRead(document: TenantDocument, _source: TenantSource, _identity: PermissionSnapshot,
    _grant: TenantGrant, _signal: AbortSignal) {
    return !this.deniedDocuments.has(document.learningId);
  }
}

export class FakeTenantModeration implements TenantModerationPort {
  private readonly records = new Map<string, { digest: string; status: ModerationStatus }>();
  readonly destinations: string[] = [];
  readonly partitions: TenantPartition[] = [];
  private key(partition: TenantPartition, id: string) { return `${partitionKey(partition)}:${id}`; }
  async submit(partition: TenantPartition, destination: string, proposal: Proposal,
    receiptId: string, _signal: AbortSignal) {
    this.destinations.push(destination);
    this.partitions.push({ ...partition });
    const key = this.key(partition, receiptId);
    const digest = proposalDigest(proposal, destination);
    const existing = this.records.get(key);
    if (existing && existing.digest !== digest) throw new IqError("operation-uncertain");
    if (!existing) this.records.set(key, { digest, status: "pending" });
    return { operationId: receiptId, status: this.records.get(key)!.status };
  }
  async status(partition: TenantPartition, operationId: string, _signal: AbortSignal) {
    return this.records.get(this.key(partition, operationId))?.status ?? null;
  }
  async review(partition: TenantPartition, operationId: string,
    status: Exclude<ModerationStatus, "pending">, _signal: AbortSignal) {
    const existing = this.records.get(this.key(partition, operationId));
    if (!existing || (status === "confirmed" && existing.status === "pending") ||
      (existing.status === "confirmed" && status !== "confirmed")) return null;
    existing.status = status;
    return existing.status;
  }
  count() { return this.records.size; }
}

export function source(lane: "organization-github", boundaryKey?: string, sourceId?: string): GitHubTenantSource;
export function source(lane: "sharepoint-tenant", boundaryKey?: string, sourceId?: string): SharePointTenantSource;
export function source(lane: "managed-tenant", boundaryKey?: string, sourceId?: string): ManagedTenantSource;
export function source(lane: TenantLane, boundaryKey?: string, sourceId?: string):
  GitHubTenantSource | SharePointTenantSource | ManagedTenantSource;
export function source(lane: TenantLane, boundaryKey = "member-a", sourceId = "source-a"):
  GitHubTenantSource | SharePointTenantSource | ManagedTenantSource {
  const shared = {
    schemaVersion: "1.0" as const, lane, boundaryKey, sourceId,
    corpusGenerationDigest: sha256("approved-corpus-a"),
    moderationDestination: "iq-primary"
  };
  switch (lane) {
    case "organization-github":
      return { ...shared, lane, organization: "example-org", repository: "private-rules",
        organizationBindingVerified: true, semanticBackendVerified: false };
    case "sharepoint-tenant":
      return { ...shared, lane, siteId: "site-a", libraryId: "library-a",
        existingKnowledgeBaseId: "kb-a", mode: "indexed",
        modeVerified: false, markdownMappingVerified: false };
    case "managed-tenant":
      return { ...shared, lane, entraTenantScope: boundaryKey,
        entraGroupScope: "group-a", externalEndpointId: "external-a",
        deploymentStatus: "unavailable", entraBindingVerified: false };
  }
}

export function adapter(lane: "organization-github", read: FakeTenantRead,
  permissions: FakeTenantPermissions, moderation: FakeTenantModeration,
  config?: GitHubTenantSource): TenantGitHubProvider;
export function adapter(lane: "sharepoint-tenant", read: FakeTenantRead,
  permissions: FakeTenantPermissions, moderation: FakeTenantModeration,
  config?: SharePointTenantSource): TenantSharePointProvider;
export function adapter(lane: "managed-tenant", read: FakeTenantRead,
  permissions: FakeTenantPermissions, moderation: FakeTenantModeration,
  config?: ManagedTenantSource): TenantFoundryProvider;
export function adapter(lane: TenantLane, read: FakeTenantRead,
  permissions: FakeTenantPermissions, moderation: FakeTenantModeration,
  config = source(lane)) {
  if (lane === "organization-github" && config.lane === lane)
    return new TenantGitHubProvider(config, read, permissions, moderation);
  if (lane === "sharepoint-tenant" && config.lane === lane)
    return new TenantSharePointProvider(config, read, permissions, moderation);
  if (lane === "managed-tenant" && config.lane === lane)
    return new TenantFoundryProvider(config, read, permissions, moderation);
  throw new Error("lane mismatch");
}

export function partition(config: TenantSource, aclDigest = sha256("synthetic-member-acl")): TenantPartition {
  return { lane: config.lane, boundaryKey: config.boundaryKey,
    aclDigest, sourceId: config.sourceId, schemaVersion: config.schemaVersion };
}

export function document(config: TenantSource, aclDigest = sha256("synthetic-member-acl"),
  rule = "Review the bounded local evidence before deciding."): TenantDocument {
  const today = new Date().toISOString().slice(0, 10);
  const markdown = new TextEncoder().encode([
    "---", 'schemaVersion: "1.0"', `id: "${tenantId}"`, "scope: tenant",
    `rule: ${JSON.stringify(rule)}`, `date_added: "${today}"`,
    `last_verified: "${today}"`, "---", "# Approved synthetic rule", ""
  ].join("\n"));
  return {
    partition: partition(config, aclDigest), learningId: tenantId,
    markdown, markdownDigest: sha256(new TextDecoder().decode(markdown)),
    date_added: today, last_verified: today, state: "approved",
    derivative: { sourceId: config.sourceId, learningId: tenantId }
  };
}
