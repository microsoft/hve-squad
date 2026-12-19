// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { IqError } from "../errors.js";
import { checkText, sha256 } from "../policy.js";
import type {
  ApprovedHit, Outcome, Proposal, ProviderPort, Query, QueryContext, Snapshot, TenantGrant
} from "./provider.js";

export type TenantLane = "organization-github" | "sharepoint-tenant" | "managed-tenant";
export type RetrievalCapability = "semantic" | "lexical-degraded" | "unavailable";
export type ModerationStatus = "pending" | "moderated" | "confirmed";
export type TenantOperation = "read" | "write" | "status" | "moderate";

// Server-owned source configuration, NEVER tool input or an authentication
// record. The grant from AdmissionPort is independently checked on each call.
export interface TenantSource {
  schemaVersion: "1.0";
  lane: TenantLane;
  boundaryKey: string;
  sourceId: string;
  corpusGenerationDigest: string;
  moderationDestination: string;
}

export interface TenantPartition {
  lane: TenantLane;
  boundaryKey: string;
  aclDigest: string;
  sourceId: string;
  schemaVersion: "1.0";
}

export interface TenantDocument {
  partition: TenantPartition;
  learningId: string;
  markdown: Uint8Array; // approved canonical Markdown, never a search excerpt
  markdownDigest: string;
  date_added: string;
  last_verified: string;
  state: ApprovedHit["state"];
  // For a SharePoint rendered/indexed derivative, exactly one approved
  // canonical entry must be identified, independent of a retrieved excerpt.
  derivative?: { sourceId: string; learningId: string };
}

// These ports are injected fake/local contracts. They carry no credentials,
// host GitHub MCP session, Entra token, HTTP headers or network implementation.
export interface TenantReadPort {
  readonly mode: RetrievalCapability;
  retrieve(query: Query, partition: TenantPartition, signal: AbortSignal):
    Promise<ReadonlyArray<{ learningId: string; nativeScore: number }>>;
  canonical(learningId: string, partition: TenantPartition, signal: AbortSignal):
    Promise<TenantDocument | null>;
}

export type PermissionSnapshot = Pick<Snapshot,
  "memberName" | "namespaceKey" | "bindingId" | "targetFingerprint">;
export interface TenantPermissionPort {
  // A trusted verifier checks current membership, revocation, source scope,
  // caller Entra/ACL and moderator role as applicable on EVERY request.
  authorize(operation: TenantOperation, source: TenantSource, identity: PermissionSnapshot,
    grant: TenantGrant, signal: AbortSignal): Promise<boolean>;
  canRead(document: TenantDocument, source: TenantSource, identity: PermissionSnapshot,
    grant: TenantGrant, signal: AbortSignal): Promise<boolean>;
}

export interface TenantModerationPort {
  // A real implementation must durably dedupe the receipt in its partition
  // and have no corpus writer. In-memory test ports are NOT production-ready.
  submit(partition: TenantPartition, destination: string, proposal: Proposal,
    receiptId: string, signal: AbortSignal):
    Promise<{ operationId: string; status: ModerationStatus }>;
  status(partition: TenantPartition, operationId: string, signal: AbortSignal):
    Promise<ModerationStatus | null>;
  review(partition: TenantPartition, operationId: string,
    status: Exclude<ModerationStatus, "pending">, signal: AbortSignal): Promise<ModerationStatus | null>;
}

// Provider-level status/moderation are trusted-host operations, not extra
// public MCP tools. The host must supply a freshly authorized context.
export interface TenantProviderPort extends ProviderPort {
  readonly lane: TenantLane;
  capability(): { retrieval: RetrievalCapability; deployment: "fake-only" };
  status(operationId: string, context: QueryContext, signal: AbortSignal): Promise<ModerationStatus>;
  moderate(operationId: string, status: Exclude<ModerationStatus, "pending">,
    context: QueryContext, signal: AbortSignal): Promise<ModerationStatus>;
}

const digest = /^sha256:[0-9a-f]{64}$/;
const identifier = /^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}$/;
const tenantId = /^TL-[0-9a-f]{32}$/;
const receipt = /^[0-9a-f]{32}$/;

export function assertTenantSource(source: TenantSource) {
  const extraKeys: Record<TenantLane, string[]> = {
    "organization-github": ["organization", "repository", "organizationBindingVerified", "semanticBackendVerified"],
    "sharepoint-tenant": ["siteId", "libraryId", "existingKnowledgeBaseId", "mode",
      "modeVerified", "markdownMappingVerified"],
    "managed-tenant": ["entraTenantScope", "entraGroupScope", "externalEndpointId",
      "deploymentStatus", "entraBindingVerified"]
  };
  if (source.schemaVersion !== "1.0" || !["organization-github", "sharepoint-tenant", "managed-tenant"].includes(source.lane) ||
    typeof source.boundaryKey !== "string" || !identifier.test(source.boundaryKey) ||
    typeof source.sourceId !== "string" || !identifier.test(source.sourceId) ||
    typeof source.corpusGenerationDigest !== "string" || !digest.test(source.corpusGenerationDigest) ||
    typeof source.moderationDestination !== "string" ||
    !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(source.moderationDestination)) throw new IqError("binding-invalid");
  const required = ["schemaVersion", "lane", "boundaryKey", "sourceId",
    "corpusGenerationDigest", "moderationDestination", ...extraKeys[source.lane]];
  if (Object.keys(source).sort().join(",") !== required.sort().join(",")) throw new IqError("binding-invalid");
}

// All cache, dedupe and moderation identities include the full partition.
// No code may look up a document/receipt with just an ID or a tenant name.
export function partitionKey(partition: TenantPartition) {
  return JSON.stringify([partition.lane, partition.boundaryKey, partition.aclDigest,
    partition.sourceId, partition.schemaVersion]);
}

// Refuse duplicate or malformed frontmatter; the only text returned is the
// canonical rule, not a KB excerpt. The original source/index authority and
// publication proof remain a separate live-provider gate.
function canonicalRule(document: TenantDocument): string {
  if (!(document.markdown instanceof Uint8Array) || document.markdown.length > 8192 ||
    document.markdown.length === 0) throw new IqError("invalid-result");
  let text: string;
  try { text = new TextDecoder("utf-8", { fatal: true }).decode(document.markdown); }
  catch { throw new IqError("invalid-result"); }
  if (text.startsWith("\ufeff") || !text.startsWith("---\n") ||
    !text.includes("\n---\n") || !text.endsWith("\n") ||
    sha256(text) !== document.markdownDigest) throw new IqError("invalid-result");
  const frontmatter = text.slice(4, text.indexOf("\n---\n", 4));
  const fields = new Map<string, unknown>();
  for (const line of frontmatter.split("\n")) {
    const match = /^([a-z][A-Za-z_]*): (.*)$/.exec(line);
    if (!match || fields.has(match[1]!)) throw new IqError("invalid-result");
    const raw = match[2]!;
    if (["id", "schemaVersion", "rule", "date_added", "last_verified"].includes(match[1]!)) {
      try { fields.set(match[1]!, JSON.parse(raw)); }
      catch { throw new IqError("invalid-result"); }
    } else if (match[1] === "scope") fields.set("scope", raw);
  }
  if (fields.get("schemaVersion") !== "1.0" || fields.get("scope") !== "tenant" ||
    fields.get("id") !== document.learningId || typeof fields.get("rule") !== "string" ||
    fields.get("date_added") !== document.date_added ||
    fields.get("last_verified") !== document.last_verified) {
    throw new IqError("invalid-result");
  }
  const rule = fields.get("rule") as string;
  checkText(rule, 512, false);
  return rule;
}

export abstract class TenantProviderBase implements TenantProviderPort {
  abstract readonly lane: TenantLane;
  protected readonly source: TenantSource;
  protected constructor(
    source: TenantSource,
    protected readonly read: TenantReadPort,
    protected readonly permissions: TenantPermissionPort,
    protected readonly moderation: TenantModerationPort
  ) {
    assertTenantSource(source);
    this.source = Object.freeze({ ...source });
  }

  protected abstract retrievalCapability(): RetrievalCapability;
  protected verifyDocument(_document: TenantDocument): void {}
  capability(): { retrieval: RetrievalCapability; deployment: "fake-only" } {
    return { retrieval: this.retrievalCapability(), deployment: "fake-only" };
  }

  protected async admitted(context: QueryContext, operation: TenantOperation, signal: AbortSignal) {
    const { snapshot, tenant } = context;
    if (signal.aborted) throw new IqError("deadline-exceeded");
    if (!tenant || snapshot.schemaVersion !== "1.0" || snapshot.targetScope !== "tenant" ||
      snapshot.provider !== "generic-mcp" || tenant.boundaryKey !== this.source.boundaryKey ||
      !digest.test(tenant.aclDigest) || this.source.lane !== this.lane) throw new IqError("unauthorized");
    // Drop unexpected runtime fields before any injected port receives an
    // identity. No credentials or cross-target token may be forwarded.
    const identity: PermissionSnapshot = {
      memberName: snapshot.memberName, namespaceKey: snapshot.namespaceKey,
      bindingId: snapshot.bindingId, targetFingerprint: snapshot.targetFingerprint
    };
    const grant: TenantGrant = { boundaryKey: tenant.boundaryKey, aclDigest: tenant.aclDigest };
    if (!await this.permissions.authorize(operation, this.source, identity, grant, signal) ||
      signal.aborted) throw new IqError("unauthorized");
    const partition: TenantPartition = {
      lane: this.lane, boundaryKey: grant.boundaryKey, aclDigest: grant.aclDigest,
      sourceId: this.source.sourceId, schemaVersion: this.source.schemaVersion
    };
    return { partition, identity, grant };
  }

  async query(query: Query, context: QueryContext, signal: AbortSignal): Promise<ApprovedHit[]> {
    if (query.scope !== "tenant") throw new IqError("scope-unavailable");
    const { partition, identity, grant } = await this.admitted(context, "read", signal);
    const capability = this.retrievalCapability();
    if (capability !== "semantic") throw new IqError(capability === "lexical-degraded" ?
      "lexical-degraded" : "provider-unavailable");
    const safeQuery: Query = { taskSummary: query.taskSummary, stack: [...query.stack],
      phase: query.phase, roles: [...query.roles], scope: "tenant", maxResults: query.maxResults };
    const candidates = await this.read.retrieve(safeQuery, partition, signal);
    if (signal.aborted || !Array.isArray(candidates) || candidates.length > 10) throw new IqError("invalid-result");
    const seen = new Set<string>();
    const hits: Array<{ hit: ApprovedHit; score: number }> = [];
    for (const candidate of candidates) {
      if (!candidate || !tenantId.test(candidate.learningId) ||
        !Number.isFinite(candidate.nativeScore) || candidate.nativeScore < 0 ||
        candidate.nativeScore > 1 || seen.has(candidate.learningId)) throw new IqError("invalid-result");
      seen.add(candidate.learningId);
      const document = await this.read.canonical(candidate.learningId, partition, signal);
      if (!document) continue; // inaccessible and absent IDs share a response
      if (partitionKey(document.partition) !== partitionKey(partition) ||
        document.learningId !== candidate.learningId ||
        !["approved", "superseded", "quarantined"].includes(document.state)) throw new IqError("invalid-result");
      if (!await this.permissions.canRead(document, this.source, identity, grant, signal) || signal.aborted) continue;
      if (document.state !== "approved") continue;
      this.verifyDocument(document);
      const advisory = canonicalRule(document);
      hits.push({
        hit: {
          learningId: document.learningId, sourceScope: "tenant",
          corpusGenerationDigest: this.source.corpusGenerationDigest,
          date_added: document.date_added, last_verified: document.last_verified,
          relevanceBand: candidate.nativeScore >= 0.75 ? "high" :
            candidate.nativeScore >= 0.4 ? "medium" : "low",
          advisory, state: "approved"
        }, score: candidate.nativeScore
      });
    }
    hits.sort((a, b) => b.score - a.score ||
      a.hit.learningId.localeCompare(b.hit.learningId, "en"));
    return hits.slice(0, Math.min(5, query.maxResults)).map(item => item.hit);
  }

  async propose(proposal: Proposal, receiptId: string, context: QueryContext, signal: AbortSignal) {
    if (proposal.scope !== "tenant") throw new IqError("scope-unavailable");
    const { partition } = await this.admitted(context, "write", signal);
    if (!receipt.test(receiptId)) throw new IqError("operation-uncertain");
    const safeProposal: Proposal = {
      scope: "tenant", trigger: proposal.trigger, rule: proposal.rule,
      stack: [...proposal.stack], phase: proposal.phase, signal: proposal.signal
    };
    return this.moderation.submit(partition, this.source.moderationDestination, safeProposal, receiptId, signal);
  }

  async status(operationId: string, context: QueryContext, signal: AbortSignal) {
    const { partition } = await this.admitted(context, "status", signal);
    if (!receipt.test(operationId)) throw new IqError("unauthorized");
    const status = await this.moderation.status(partition, operationId, signal);
    if (!status) throw new IqError("unauthorized"); // identical denied/not-found
    return status;
  }

  async moderate(operationId: string, status: Exclude<ModerationStatus, "pending">,
    context: QueryContext, signal: AbortSignal) {
    const { partition } = await this.admitted(context, "moderate", signal);
    if (!receipt.test(operationId) || !["moderated", "confirmed"].includes(status)) throw new IqError("unauthorized");
    const result = await this.moderation.review(partition, operationId, status, signal);
    if (!result) throw new IqError("unauthorized");
    return result;
  }

  async feedback(_claim: import("../feedback-correlation.js").FakeFeedbackClaim, _signal: AbortSignal): Promise<"unknown"> {
    // The existing 1.0 wire contract accepts Global feedback only. A future
    // Tenant feedback contract must first add per-request AdmissionPort ACL.
    return "unknown";
  }
}
