// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Server-side ports only. No provider, credential, transport, caller-identity
// forwarding or corpus/index writer is bundled with this contract-only service.
export type Scope = "global" | "tenant" | "both";
export type Outcome = "helpful" | "ignored" | "overridden" | "outdated";

export interface Snapshot {
  schemaVersion: "1.0";
  bindingId: string;
  provider: "generic-mcp";
  serverId: "hve-squad-iq";
  targetFingerprint: string;
  endpointNamespace: string;
  targetScope: Scope;
  snapshotHash: string;
  dispatchIdentityDigest: string;
  namespaceKey: string;
  memberName: string;
  leaseExpiresAt: string;
}

export interface Admission {
  // Produced ONLY by a host-owned verifier of the immutable 1.0 snapshot and
  // active lease, after six-level precedence, member confinement, policy and
  // per-operation opt-in. Tool arguments must never construct this object.
  snapshot: Snapshot;
  switches: Readonly<{ query: boolean; propose: boolean; feedback: boolean }>;
  hostMode: "interactive" | "unattended";
  // Host-owned, out-of-band same-turn evidence; never a tool argument.
  feedbackEvidence?: {
    proof: import("../feedback-correlation.js").IqProof;
    policy: import("../feedback-correlation.js").FeedbackAdmission;
  };
}

export interface TenantGrant {
  // ACL partition identity, not a caller ID or portable credential.
  boundaryKey: string;
  aclDigest: string;
}

export interface AdmissionPort {
  resolve(operation: "read" | "write" | "feedback", signal: AbortSignal): Promise<Admission | null>;
  // Verify caller identity, ACL, revocation and target for EVERY tenant request.
  authorizeTenant(snapshot: Snapshot, operation: "read" | "write", signal: AbortSignal): Promise<TenantGrant | null>;
}

export interface ApprovedHit {
  learningId: string;
  sourceScope: "global" | "tenant";
  corpusGenerationDigest: string;
  date_added: string;
  last_verified: string;
  relevanceBand: "high" | "medium" | "low";
  advisory: string;
  // The provider MUST consult a verified approved generation. The server
  // independently suppresses superseded/quarantined/unknown states.
  state: "approved" | "superseded" | "quarantined";
}

export interface Query {
  taskSummary: string;
  stack: string[];
  phase: string;
  roles: string[];
  scope: Scope;
  maxResults: number;
}

export interface Proposal {
  scope: "global" | "tenant";
  trigger: string;
  rule: string;
  stack: string[];
  phase: string;
  signal: "verdict" | "handoff" | "review-correction";
}

export interface Approval {
  receiptId: string;
  digest: string;
  destination: string;
  expiresAt: string;
}

export interface QueryContext {
  snapshot: Snapshot;
  tenant: TenantGrant | null;
}

export interface ProviderPort {
  // One bounded attempt; provider must not retry or select another target.
  // Tenant access is *only* to the grant's ACL partition. No broad cache.
  query(query: Query, context: QueryContext, signal: AbortSignal): Promise<ApprovedHit[]>;
  // An idempotent moderated submission, never a corpus/index mutation.
  // Must durably dedupe receiptId before an external implementation is enabled.
  propose(proposal: Proposal, receiptId: string, context: QueryContext, signal: AbortSignal):
    Promise<{ operationId: string; status: "pending" | "moderated" | "confirmed" }>;
  // Central Global rank store only: unknown/cross-scope ID => unknown.
  // No query/feedback correlation or caller identity, no content writes.
  feedback(claim: import("../feedback-correlation.js").FakeFeedbackClaim, signal: AbortSignal):
    Promise<"recorded" | "duplicate" | "unknown">;
}

export interface ApprovalPort {
  // Independent human-gate verifier. Atomically consume the single-use
  // receipt under its expiry, bound to exact digest, destination and scope;
  // do not infer proof from the boolean or model/host tool availability.
  consume(approval: Approval, expected: { digest: string; destination: string; scope: Proposal["scope"] },
    signal: AbortSignal): Promise<boolean>;
}
