// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { randomBytes } from "node:crypto";
import { proposalDigest, sha256 } from "../../src/policy.js";
import { createSquadIqServer } from "../../src/server.js";
import type { ServiceConfig } from "../../src/policy.js";
import type {
  Admission, AdmissionPort, Approval, ApprovalPort, ApprovedHit,
  Outcome, Proposal, ProviderPort, Query, QueryContext, Snapshot, TenantGrant
} from "../../src/providers/provider.js";

export const globalId = `SL-${"a".repeat(32)}`;
export const tenantId = `TL-${"b".repeat(32)}`;

export function config(deploymentScope: ServiceConfig["deploymentScope"] = "global"): ServiceConfig {
  return {
    schemaVersion: "1.0", deploymentScope, endpoint: "https://iq.example.com/mcp",
    binding: {
      bindingId: "iq-primary", serverId: "hve-squad-iq",
      targetFingerprint: sha256("synthetic-nonsecret-target"),
      endpointNamespace: "squad.iq",
      targetScope: deploymentScope === "tenant-broker" ? "both" : deploymentScope
    },
    limits: { perHitBytes: 768, toolSchemaBytes: 8192, queryDeadlineMs: 200, actionDeadlineMs: 200 }
  };
}

export function snapshot(settings: ServiceConfig): Snapshot {
  return {
    schemaVersion: "1.0", bindingId: settings.binding.bindingId,
    provider: "generic-mcp", serverId: "hve-squad-iq",
    targetFingerprint: settings.binding.targetFingerprint,
    endpointNamespace: settings.binding.endpointNamespace,
    targetScope: settings.binding.targetScope,
    snapshotHash: sha256("synthetic-snapshot"), dispatchIdentityDigest: sha256("synthetic-dispatch"),
    namespaceKey: "ns-1234567890abcdef", memberName: "member-a",
    leaseExpiresAt: new Date(Date.now() + 30_000).toISOString()
  };
}

export function hit(sourceScope: "global" | "tenant" = "global", overrides: Partial<ApprovedHit> = {}): ApprovedHit {
  const today = new Date().toISOString().slice(0, 10);
  return {
    learningId: sourceScope === "global" ? globalId : tenantId, sourceScope,
    corpusGenerationDigest: sha256("synthetic-approved-generation"),
    date_added: today, last_verified: today, relevanceBand: "high",
    advisory: "Review the bounded local evidence before deciding.",
    state: "approved", ...overrides
  };
}

export const query: Query = {
  taskSummary: "Review a bounded task", stack: ["typescript"],
  phase: "implementation", roles: ["developer"], scope: "global", maxResults: 5
};
export const proposal: Proposal = {
  scope: "global", trigger: "Repeated review gap", rule: "Check an independent boundary.",
  stack: ["typescript"], phase: "implementation", signal: "review-correction"
};
export function approvedProposal(value: Proposal = proposal, destination = "iq-primary") {
  return {
    ...value, sanitizationConfirmedByUser: true,
    approval: {
      receiptId: randomBytes(16).toString("hex"),
      digest: proposalDigest(value, destination), destination,
      expiresAt: new Date(Date.now() + 5 * 60_000).toISOString()
    }
  };
}

export class FakeAdmission implements AdmissionPort {
  calls = 0;
  tenantCalls = 0;
  allowed = false;
  tenantAllowed = false;
  hostMode: Admission["hostMode"] = "interactive";
  switches = { query: false, propose: false, feedback: false };
  feedbackEvidence?: Admission["feedbackEvidence"];
  settings: ServiceConfig;
  bound: Snapshot;
  constructor(settings: ServiceConfig) {
    this.settings = settings;
    this.bound = snapshot(settings);
  }
  async resolve(_operation: "read" | "write" | "feedback", _signal: AbortSignal) {
    this.calls++;
    return this.allowed ? { snapshot: this.bound, switches: this.switches,
      hostMode: this.hostMode, feedbackEvidence: this.feedbackEvidence } : null;
  }
  async authorizeTenant(_snapshot: Snapshot, _operation: "read" | "write", _signal: AbortSignal): Promise<TenantGrant | null> {
    this.tenantCalls++;
    return this.tenantAllowed ?
      { boundaryKey: this.bound.memberName, aclDigest: sha256("synthetic-member-acl") } : null;
  }
}

export class FakeProvider implements ProviderPort {
  queryCalls = 0;
  proposeCalls = 0;
  feedbackCalls = 0;
  hits: ApprovedHit[] = [];
  contexts: QueryContext[] = [];
  operations = new Map<string, { operationId: string; status: "pending" | "moderated" | "confirmed" }>();
  recorded = new Set<string>();
  async query(_query: Query, context: QueryContext, _signal: AbortSignal) {
    this.queryCalls++;
    this.contexts.push(context);
    return this.hits;
  }
  async propose(_proposal: Proposal, receiptId: string, context: QueryContext, _signal: AbortSignal) {
    this.proposeCalls++;
    this.contexts.push(context);
    let result = this.operations.get(receiptId);
    if (!result) {
      result = { operationId: receiptId, status: "pending" };
      this.operations.set(receiptId, result);
    }
    return result;
  }
  async feedback(claim: import("../../src/feedback-correlation.js").FakeFeedbackClaim, _signal: AbortSignal) {
    const { learningId, outcome } = claim;
    this.feedbackCalls++;
    if (learningId !== globalId) return "unknown" as const;
    const key = `${learningId}:${outcome}`;
    if (this.recorded.has(key)) return "duplicate" as const;
    this.recorded.add(key);
    return "recorded" as const;
  }
}

export class FakeApproval implements ApprovalPort {
  calls = 0;
  allowed = false;
  receipts = new Set<string>();
  async consume(approval: Approval, expected: { digest: string; destination: string; scope: Proposal["scope"] }, _signal: AbortSignal) {
    this.calls++;
    if (!this.allowed || this.receipts.has(approval.receiptId) ||
      approval.digest !== expected.digest || approval.destination !== expected.destination) return false;
    this.receipts.add(approval.receiptId);
    return true;
  }
}

export function fixture(
  deploymentScope: ServiceConfig["deploymentScope"] = "global",
  limits: Partial<ServiceConfig["limits"]> = {}
) {
  const settings = config(deploymentScope);
  settings.limits = { ...settings.limits, ...limits };
  const admission = new FakeAdmission(settings);
  const provider = new FakeProvider();
  const approvals = new FakeApproval();
  const service = createSquadIqServer({ config: settings, admission, provider, approvals });
  return { settings, admission, provider, approvals, ...service };
}

export async function result(call: ReturnType<typeof fixture>["call"], name: string, args: unknown) {
  const response = await call(name, args);
  return {
    isError: "isError" in response ? response.isError : false,
    body: "structuredContent" in response ?
      response.structuredContent as Record<string, unknown> :
      JSON.parse(response.content[0]!.text) as Record<string, unknown>
  };
}
