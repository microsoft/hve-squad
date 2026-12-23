// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Dormant Coordinator-only local/fake action. No transport, tool registration,
// credential, provider or queue is created by importing this module.
import { canonical, checkText, proposalDigest, sha256 } from "./policy.js";
import {
  canonicalDigest, canonicalJson, revalidateArtifactSnapshot,
  type ArtifactSelection, type ArtifactSnapshot, type SnapshotContext
} from "./artifact-contract.js";
import {
  learningReviewEffects, reviewClaimMatches, verifiedCandidate, verifiedReviewIntent,
  type CandidateEvidence, type HostReviewIntent, type LearningReviewChoice,
  type LearningReviewOffer
} from "./learning-review.js";
import type { Approval, Proposal } from "./providers/provider.js";

type Scope = "tenant" | "global";
type Choice = "Ignore" | "Save to Tenant IQ" | "Propose to Global IQ";
type Moderation = "pending" | "moderated" | "confirmed";
type Candidate = {
  id: string; trigger: string; rule: string; preview: string;
  capturedAt: string; expiresAt: string;
  sourceKind: "verdict" | "handoff" | "review-correction";
  signalKind: "stop" | "condition" | "verified-fix" | "accepted-correction";
  originMode: "interactive" | "autonomous" | "autopilot" | "watch" | "cloud";
  status: "staged";
};
type Pending = { id: string; preview: string };
type Authority = {
  schemaVersion: "1.0"; scope: Scope; destination: string;
  tool: "squad_iq_propose"; operation: "propose";
  interactive: true; authorized: true; targetVerified: true;
  moderatorVerified: true; toolVersion: "1.0";
};
export type ProposalApproval = {
  schemaVersion: "1.0"; receiptId: string; digest: string;
  destination: string; scope: Scope; tool: "squad_iq_propose";
  operation: "propose"; candidateId: string; expiresAt: string;
};
export type ProposalPorts = {
  // Trusted local candidate reader. Never resolve a candidate from the
  // receipt preview alone. No candidate/source/path leaves these ports.
  readCandidate(id: string): Promise<Candidate | null>;
  // Independent deterministic Test-SquadLearningSanitization equivalent:
  // scope=upstream for Global; return null on ANY refusal or changed bytes.
  sanitize(fields: { trigger: string; rule: string; preview: string },
    scope: "tenant" | "upstream"): Promise<typeof fields | null>;
  // Host-owned, currently admitted exact target and constrained moderator
  // proof. An unsupported/unbound host returns null, never another target.
  verifyTarget(scope: Scope): Promise<Authority | null>;
  // Independent host-owned, durable single-use approval consumer. Atomically
  // refuse expired, replayed, superseded, ambiguous or Stop decisions.
  consumeApproval(receipt: ProposalApproval, expected: ProposalApproval): Promise<boolean>;
  // The only native proposal call site. A host must inject a versioned,
  // admitted operation; fake tests inject a no-network moderation port.
  propose(proposal: Proposal & { sanitizationConfirmedByUser: true; approval: Approval }):
    Promise<unknown>;
  // Read-only lookup by stable operation identity, NEVER a second propose.
  verifyOperation(operationId: string): Promise<unknown>;
};
export type ProposalResult = {
  status: "ignored" | "unavailable" | "denied" | "pending" | "recorded" | "reconcile";
  reason: string; operationId?: string; moderationStatus?: Moderation;
};

const idPattern = /^lc-[0-9a-f]{32}$/;
const receiptPattern = /^[0-9a-f]{32}$/;
const digestPattern = /^sha256:[0-9a-f]{64}$/;
const destinationPattern = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
// This exact byte digest is handed to the independent host confirmation UI;
// it is NOT itself permission to call a tool.
export function proposalApprovalDigest(candidateId: string, proposal: Proposal, destination: string) {
  return sha256(canonical({
    schemaVersion: "1.0", candidateId, scope: proposal.scope, destination,
    tool: "squad_iq_propose", operation: "propose", proposal
  }));
}
const plain = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value) &&
  Object.getPrototypeOf(value) === Object.prototype;
const keys = (value: Record<string, unknown>, expected: string[]) =>
  Object.keys(value).sort().join(",") === expected.sort().join(",");
function safe(value: string, max: number, publicScope: boolean): boolean {
  try { checkText(value, max, publicScope); return true; } catch { return false; }
}
function candidateIsCurrent(candidate: Candidate): boolean {
  const utc = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/;
  if (typeof candidate.capturedAt !== "string" || typeof candidate.expiresAt !== "string" ||
    !utc.test(candidate.capturedAt) || !utc.test(candidate.expiresAt)) return false;
  const captured = Date.parse(candidate.capturedAt);
  const expires = Date.parse(candidate.expiresAt);
  return Number.isFinite(captured) && Number.isFinite(expires) &&
    new Date(captured).toISOString() === candidate.capturedAt.replace("Z", ".000Z") &&
    new Date(expires).toISOString() === candidate.expiresAt.replace("Z", ".000Z") &&
    captured <= Date.now() && expires > Date.now() &&
    expires > captured && expires <= captured + 30 * 24 * 60 * 60_000;
}
function pendingFromReceipt(receipt: unknown, candidateId: string): Pending | null {
  if (!plain(receipt) || receipt.status !== "written" || receipt.label === "Stop" ||
    receipt.learningExtensionVersion !== "1.0" ||
    !plain(receipt.learningStage) ||
    !keys(receipt.learningStage, ["schemaVersion", "status", "reasonCode"]) ||
    receipt.learningStage.schemaVersion !== "1.0" ||
    receipt.learningStage.status !== "staged" ||
    receipt.learningStage.reasonCode !== null ||
    !Array.isArray(receipt.pendingCandidates) ||
    receipt.pendingCandidates.length !== 1) return null;
  const item: unknown = receipt.pendingCandidates[0];
  if (!plain(item) || !keys(item, ["id", "preview"]) ||
    item.id !== candidateId || !idPattern.test(candidateId) ||
    typeof item.preview !== "string" ||
    !safe(item.preview, 512, true)) return null;
  return item as Pending;
}
function validAuthority(value: unknown, scope: Scope): value is Authority {
  return plain(value) && keys(value, ["schemaVersion", "scope", "destination",
    "tool", "operation", "interactive", "authorized", "targetVerified",
    "moderatorVerified", "toolVersion"]) &&
    value.schemaVersion === "1.0" && value.scope === scope &&
    typeof value.destination === "string" && destinationPattern.test(value.destination) &&
    value.tool === "squad_iq_propose" && value.operation === "propose" &&
    value.interactive === true && value.authorized === true &&
    value.targetVerified === true && value.moderatorVerified === true &&
    value.toolVersion === "1.0";
}
function validApproval(value: unknown, expected: ProposalApproval): value is ProposalApproval {
  if (!plain(value) || !keys(value, Object.keys(expected)) ||
    Object.entries(expected).some(([key, item]) =>
      key !== "receiptId" && key !== "expiresAt" && value[key] !== item) ||
    typeof value.receiptId !== "string" || !receiptPattern.test(value.receiptId) ||
    typeof value.digest !== "string" || !digestPattern.test(value.digest) ||
    typeof value.expiresAt !== "string" ||
    !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(value.expiresAt)) return false;
  const expires = Date.parse(value.expiresAt);
  return Number.isFinite(expires) && new Date(expires).toISOString() ===
    new Date(value.expiresAt).toISOString() &&
    expires > Date.now() && expires <= Date.now() + 15 * 60_000;
}
function verifiedResult(value: unknown, receiptId: string):
  { operationId: string; status: Moderation } | null {
  const body = plain(value) && "structuredContent" in value ?
    (value.isError === undefined || value.isError === false) && !("error" in value) &&
      keys(value, ["structuredContent", "content", "isError"].filter(key => key in value)) ?
      value.structuredContent : null : value;
  if (!plain(body) || !keys(body, ["schemaVersion", "operationId", "status"]) ||
    body.schemaVersion !== "1.0" || body.operationId !== receiptId ||
    !["pending", "moderated", "confirmed"].includes(String(body.status))) return null;
  return body as { operationId: string; status: Moderation };
}

// A caller may display the three equal-weight labels, with Ignore selected by
// default. This function does not prompt, schedule, retry or publish.
export const proposalChoices: readonly Choice[] =
  ["Ignore", "Save to Tenant IQ", "Propose to Global IQ"];
// Coordinator entry consumes the actual writer receipt. The caller cannot
// choose a different ID or reconstruct proposal content from its preview.
export async function actOnCoordinatorHandoff(
  receipt: unknown, choice: Choice | "Stop" | undefined,
  approval: ProposalApproval | null, ports: ProposalPorts
): Promise<ProposalResult> {
  if (!choice || choice === "Ignore" || choice === "Stop")
    return { status: "ignored", reason: "no-action" };
  if (choice !== "Save to Tenant IQ" && choice !== "Propose to Global IQ")
    return { status: "denied", reason: "invalid-action" };
  if (!plain(receipt) || !Array.isArray(receipt.pendingCandidates) ||
    receipt.pendingCandidates.length !== 1 || !plain(receipt.pendingCandidates[0]) ||
    typeof receipt.pendingCandidates[0].id !== "string")
    return { status: "denied", reason: "invalid-preview" };
  return actOnPendingCandidate(receipt, receipt.pendingCandidates[0].id, choice, approval, ports);
}
export async function actOnPendingCandidate(
  receipt: unknown, candidateId: string, choice: Choice | "Stop" | undefined,
  approval: ProposalApproval | null, ports: ProposalPorts
): Promise<ProposalResult> {
  if (!choice || choice === "Ignore" || choice === "Stop")
    return { status: "ignored", reason: "no-action" };
  if (choice !== "Save to Tenant IQ" && choice !== "Propose to Global IQ")
    return { status: "denied", reason: "invalid-action" };
  const scope: Scope = choice === "Save to Tenant IQ" ? "tenant" : "global";
  const pending = pendingFromReceipt(receipt, candidateId);
  if (!pending) return { status: "denied", reason: "invalid-preview" };
  try {
    const candidate = await ports.readCandidate(candidateId);
    if (!candidate || !keys(candidate, ["id", "trigger", "rule", "preview", "capturedAt", "expiresAt", "sourceKind",
      "signalKind", "originMode", "status"]) ||
      candidate.id !== candidateId || candidate.status !== "staged" ||
      candidate.originMode !== "interactive" ||
      !["verdict", "handoff", "review-correction"].includes(candidate.sourceKind) ||
      candidate.signalKind === "stop" ||
      (candidate.sourceKind === "verdict" && candidate.signalKind !== "condition") ||
      (candidate.sourceKind === "handoff" && candidate.signalKind !== "verified-fix") ||
      (candidate.sourceKind === "review-correction" && candidate.signalKind !== "accepted-correction") ||
      candidate.preview !== pending.preview ||
      candidate.preview !== `Local learning candidate: ${candidate.rule}` ||
      !candidateIsCurrent(candidate) ||
      !safe(candidate.trigger, 160, scope === "global") ||
      !safe(candidate.rule, 512, scope === "global") ||
      !safe(candidate.preview, 512, scope === "global")) {
      return { status: "denied", reason: "candidate-unavailable" };
    }
    const fields = { trigger: candidate.trigger, rule: candidate.rule, preview: candidate.preview };
    const sanitized = await ports.sanitize(fields, scope === "global" ? "upstream" : "tenant");
    if (!plain(sanitized) || !keys(sanitized, Object.keys(fields)) ||
      (["trigger", "rule", "preview"] as const).some(key => sanitized[key] !== fields[key])) {
      return { status: "denied", reason: "sanitizer-mismatch" };
    }
    const target = await ports.verifyTarget(scope);
    if (!validAuthority(target, scope)) return { status: "unavailable", reason: "target-unavailable" };
    const proposal: Proposal = {
      scope, trigger: candidate.trigger, rule: candidate.rule, stack: [],
      phase: "dispatch", signal: candidate.sourceKind
    };
    const expected: ProposalApproval = {
      schemaVersion: "1.0", receiptId: "", candidateId, scope,
      destination: target.destination, tool: "squad_iq_propose", operation: "propose",
      digest: proposalApprovalDigest(candidateId, proposal, target.destination),
      expiresAt: ""
    };
    if (!validApproval(approval, expected)) return { status: "denied", reason: "approval-invalid" };
    // The host consumes the exact immutable receipt before the sole attempt.
    // Boolean tool input is not proof; a replay must never reach this call.
    if (!await ports.consumeApproval(approval, { ...expected,
      receiptId: approval.receiptId, expiresAt: approval.expiresAt }) ||
      Date.parse(approval.expiresAt) <= Date.now()) {
      return { status: "denied", reason: "approval-invalid" };
    }
    // Re-read after async host proof and consumption: compaction is optional,
    // so the bound candidate's own TTL and unchanged state gate the operation.
    const current = await ports.readCandidate(candidateId);
    if (!current || !keys(current, Object.keys(candidate)) ||
      canonical(current) !== canonical(candidate) || !candidateIsCurrent(current))
      return { status: "denied", reason: "candidate-unavailable" };
    let response: unknown;
    try {
      response = await ports.propose({ ...proposal, sanitizationConfirmedByUser: true,
        approval: { receiptId: approval.receiptId, digest: proposalDigest(proposal, target.destination),
          destination: target.destination, expiresAt: approval.expiresAt } });
    } catch { return { status: "reconcile", reason: "operation-uncertain" }; }
    const submitted = verifiedResult(response, approval.receiptId);
    if (!submitted) return { status: "reconcile", reason: "operation-uncertain" };
    const verified = verifiedResult(await ports.verifyOperation(submitted.operationId), approval.receiptId);
    if (!verified || verified.status !== submitted.status)
      return { status: "reconcile", reason: "operation-uncertain" };
    return { status: verified.status === "pending" ? "pending" : "recorded",
      reason: "moderation-only", operationId: verified.operationId,
      moderationStatus: verified.status };
  } catch { return { status: "reconcile", reason: "verification-uncertain" }; }
}

// Separate v2 per-learning action. The v1 interactive-origin action above is
// deliberately unchanged. No port here implements a provider or a root writer.
// Keep private and Ignore never reach a port: the local decide action saves
// the private entry, and Ignore keeps nothing. Under a saved standing route
// (SquadLearningRoute.psm1) the organization and Global destinations only
// queue a private outbox projection; these bound ports remain the separate,
// exactly confirmed proposal path.
export type ReviewedAction = Exclude<LearningReviewChoice, "Keep private" | "Ignore">;
type ReviewedScope = "project" | "organization" | "global";
type ReviewedOperation = "write" | "propose";
export type ReviewedAdmission = Readonly<{
  status: "ready"; snapshot: ArtifactSnapshot;
  selection: Extract<ArtifactSelection, { status: "selected" }>;
  context: SnapshotContext;
  verified: true; aclAllowed: true; policyAllowed: true; capabilityVerified: true;
  moderatorVerified: boolean; stopped: false;
}>;
export type ReviewedTarget =
  | ReviewedAdmission
  | Readonly<{ status: "unconfigured" | "denied" }>;
export type ReviewedPayload = Readonly<{
  schemaVersion: "1.0"; trigger: string; rule: string;
  reach: ReviewedScope; effect: "local-entry-not-indexed" | "pending-moderation-not-published";
}>;
export type ReviewedApproval = Readonly<{
  schemaVersion: "1.0"; approvalId: string; claimId: string; deliveryId: string;
  candidateId: string; candidateRevision: number; committedReceiptDigest: string;
  candidateDigest: string; payloadDigest: string; previewDigest: string;
  connectionBindingId: string; targetFingerprint: string; namespaceKey: string;
  collectionId: string; boundaryId: string; scopeKind: ReviewedScope;
  kind: "learning" | "global-learning"; operation: ReviewedOperation;
  tool: "save-project-entry" | "artifact-propose"; toolVersion: "1.0";
  profileVersion: "1.0"; operationVersion: "1.0"; routeDigest: string;
  snapshotHash: string; principalDigest: string; aclRevision: string;
  policyRevision: string; actorDigest: string; hostIntentDigest: string;
  expiresAtUtc: string; digest: string;
}>;
export type ReviewedActionPorts = {
  readCandidate(rootId: string, memberId: string, candidateId: string): Promise<CandidateEvidence | null>;
  verifyOffer(offer: LearningReviewOffer): Promise<boolean>;
  verifyActionIntent(offer: LearningReviewOffer, choice: ReviewedAction):
    Promise<HostReviewIntent | null>;
  verifyOperationConsent(scope: "organization" | "global", operation: "propose",
    intent: HostReviewIntent): Promise<boolean>;
  stopped(rootId: string, memberId: string): Promise<boolean>;
  sanitize(fields: { trigger: string; rule: string; preview: string },
    scope: ReviewedScope): Promise<typeof fields | null>;
  resolveTarget(scope: ReviewedScope, operation: ReviewedOperation,
    intent: HostReviewIntent): Promise<ReviewedTarget>;
  // Host shows the exact canonical payload, reach, target and effect, with
  // a distinct confirmation for the local entry. Neither is approval.
  confirmPreview(preview: { bytes: Uint8Array; payloadDigest: string; previewDigest: string;
    snapshot: ArtifactSnapshot; effect: ReviewedPayload["effect"];
    intent: HostReviewIntent; choice: ReviewedAction }): Promise<boolean>;
  confirmProjectEntry(previewDigest: string, intent: HostReviewIntent): Promise<boolean>;
  consumeApproval(approval: ReviewedApproval, expected: ReviewedApproval): Promise<boolean>;
  saveProject(input: { bytes: Uint8Array; operationId: string; snapshot: ArtifactSnapshot }):
    Promise<unknown>;
  proposeOrganization(input: { bytes: Uint8Array; operationId: string; snapshot: ArtifactSnapshot }):
    Promise<unknown>;
  // Global wire carries only the public projection and an unrelated operation
  // nonce, not a local candidate ID, root, source proof, actor or snapshot.
  proposeGlobal(input: { bytes: Uint8Array; operationId: string }): Promise<unknown>;
  // Host-local read-only lookup on the original operation and exact snapshot.
  verifyOperation(input: { operationId: string; snapshot: ArtifactSnapshot }): Promise<unknown>;
};
export type ReviewedActionResult = {
  status: "kept-private" | "denied" | "setup-required" | "unavailable" |
    "saved" | "pending" | "reconcile";
  reason: string; operationId?: string;
  setup?: { scope: "organization" | "global"; operation: "propose" };
};
const reviewedId = /^ra-[0-9a-f]{32}$/;
const reviewedDigest = /^sha256:[0-9a-f]{64}$/;
const maxApprovalMs = 5 * 60_000;
function choiceTarget(choice: ReviewedAction): { scope: ReviewedScope; operation: ReviewedOperation } {
  if (choice === "Save to this project") return { scope: "project", operation: "write" };
  if (choice === "Propose to organization") return { scope: "organization", operation: "propose" };
  return { scope: "global", operation: "propose" };
}
function validReviewedTarget(target: ReviewedTarget, scope: ReviewedScope,
  operation: ReviewedOperation, intent: HostReviewIntent): target is ReviewedAdmission {
  if (target.status !== "ready") return false;
  const { snapshot, selection, context } = target;
  try {
    if (target.verified !== true || target.aclAllowed !== true ||
      target.policyAllowed !== true || target.capabilityVerified !== true ||
      target.stopped !== false || operation === "propose" && target.moderatorVerified !== true ||
      !snapshot || !selection || selection.sources || !selection.binding ||
      selection.route.deny || selection.route.readSetId ||
      selection.binding.profile.id !== "fake-artifact" ||
      selection.binding.profile.version !== "1.0" ||
      selection.binding.status !== "configured-disabled" ||
      snapshot.profileId !== "fake-artifact" ||
      snapshot.operation !== operation ||
      snapshot.kind !== (scope === "global" ? "global-learning" : "learning") ||
      snapshot.scopeKind !== scope || snapshot.operationVersion !== "1.0" ||
      context.dispatchIdentityDigest !== intent.dispatchIdentityDigest ||
      snapshot.dispatchIdentityDigest !== intent.dispatchIdentityDigest ||
      scope === "project" && (selection.routeScope !== "workspace" ||
        selection.bindingScope !== "workspace") ||
      !selection.binding.grants.some(grant =>
        canonicalJson(grant.collection) === canonicalJson(selection.route.collection) &&
        grant.operations.includes(operation)) ||
      selection.route.connectionBindingId !== selection.binding.bindingId ||
      selection.route.operation !== operation ||
      operation === "propose" && !selection.binding.allowedRoles.includes("moderator"))
      return false;
    return revalidateArtifactSnapshot(snapshot, selection, context);
  } catch { return false; }
}
function validReviewedOffer(offer: LearningReviewOffer): boolean {
  return !!offer && verifiedReviewIntent(offer.intent, offer.intent.kind,
    offer.claim.rootId, offer.claim.memberId) &&
    offer.defaultChoice === "Keep private" &&
    offer.dismissible === true &&
    offer.choices.length === 5 && offer.choices.every((item, index) =>
      item === ["Keep private", "Save to this project",
        "Propose to organization", "Propose publicly to Global", "Ignore"][index]) &&
    canonicalJson(offer.effects) === canonicalJson(learningReviewEffects) &&
    offer.claim.rootId === offer.intent.rootId && offer.claim.memberId === offer.intent.memberId &&
    offer.claim.hostIntentDigest === offer.intent.intentDigest &&
    offer.delivery.verified === true && offer.delivery.claimId === offer.claim.claimId &&
    offer.delivery.hostIntentDigest === offer.intent.intentDigest &&
    Date.parse(offer.claim.expiresAtUtc) > Date.now() &&
    Date.parse(offer.claim.expiresAtUtc) <= Date.now() + maxApprovalMs &&
    Date.parse(offer.delivery.expiresAtUtc) > Date.now() &&
    Date.parse(offer.delivery.expiresAtUtc) <= Date.parse(offer.claim.expiresAtUtc);
}
function approvalBody(offer: LearningReviewOffer, evidence: CandidateEvidence,
  intent: HostReviewIntent, target: ReviewedAdmission, payload: ReviewedPayload,
  approvalId: string, expiresAtUtc: string): Omit<ReviewedApproval, "digest"> {
  const s = target.snapshot;
  return {
    schemaVersion: "1.0", approvalId,
    claimId: offer.claim.claimId, deliveryId: offer.delivery.deliveryId,
    candidateId: evidence.candidate.id, candidateRevision: evidence.revision,
    committedReceiptDigest: evidence.committedReceiptDigest,
    candidateDigest: canonicalDigest(evidence.candidate), payloadDigest: canonicalDigest(payload),
    previewDigest: canonicalDigest({ payload, target: s, effect: payload.effect }),
    connectionBindingId: s.connectionBindingId, targetFingerprint: s.targetFingerprint,
    namespaceKey: s.namespaceKey, collectionId: s.collectionId, boundaryId: s.boundaryId,
    scopeKind: s.scopeKind as ReviewedScope, kind: s.kind as ReviewedApproval["kind"],
    operation: s.operation as ReviewedOperation,
    tool: payload.reach === "project" ? "save-project-entry" : "artifact-propose",
    toolVersion: "1.0", profileVersion: s.profileVersion,
    operationVersion: s.operationVersion, routeDigest: s.routeDigest,
    snapshotHash: s.snapshotHash, principalDigest: s.principalDigest,
    aclRevision: s.aclRevision, policyRevision: s.policyRevision,
    actorDigest: intent.actorDigest, hostIntentDigest: intent.intentDigest, expiresAtUtc
  };
}
// Computes the exact preview/approval envelope for a trusted host to show and
// record. A digest or an unconsumed receipt alone is not authorization.
export function reviewedApprovalForPreview(offer: LearningReviewOffer,
  evidence: CandidateEvidence, intent: HostReviewIntent, target: ReviewedAdmission,
  payload: ReviewedPayload, approvalId: string, expiresAtUtc: string): ReviewedApproval {
  const body = approvalBody(offer, evidence, intent, target, payload, approvalId, expiresAtUtc);
  return { ...body, digest: canonicalDigest(body) };
}
function validReviewedApproval(value: ReviewedApproval | null, expected: ReviewedApproval): value is ReviewedApproval {
  if (!value || !plain(value) || !keys(value, Object.keys(expected)) ||
    typeof value.approvalId !== "string" || !reviewedId.test(value.approvalId) ||
    value.approvalId.length > 64 || typeof value.digest !== "string" ||
    !reviewedDigest.test(value.digest) ||
    typeof value.expiresAtUtc !== "string" ||
    !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(value.expiresAtUtc))
    return false;
  const expires = Date.parse(value.expiresAtUtc);
  return Number.isFinite(expires) && expires > Date.now() &&
    expires <= Date.now() + maxApprovalMs &&
    expires <= Date.parse(expected.expiresAtUtc) &&
    canonicalJson(value) === canonicalJson(expected);
}
function recorded(value: unknown, operationId: string, snapshotHash: string,
  status: "saved" | "pending"): boolean {
  return plain(value) && keys(value, ["operationId", "snapshotHash", "status"]) &&
    value.operationId === operationId && value.snapshotHash === snapshotHash &&
    value.status === status;
}

export async function actOnReviewedLearning(offer: LearningReviewOffer, choice: LearningReviewChoice |
  "Stop" | undefined, approval: ReviewedApproval | null,
  ports: ReviewedActionPorts): Promise<ReviewedActionResult> {
  if (choice === undefined || choice === "Ignore" || choice === "Stop")
    return { status: "kept-private", reason: "no-action" };
  if (choice === "Keep private") return { status: "kept-private", reason: "private-entry-local" };
  if (!["Save to this project", "Propose to organization",
    "Propose publicly to Global"].includes(choice))
    return { status: "denied", reason: "invalid-choice" };
  try {
    if (!validReviewedOffer(offer) || !await ports.verifyOffer(offer))
      return { status: "denied", reason: "offer-unverified" };
    const rootId = offer.claim.rootId;
    const memberId = offer.claim.memberId;
    const evidence = await ports.readCandidate(rootId, memberId, offer.claim.candidateId);
    if (!verifiedCandidate(evidence, rootId, memberId, offer.claim.candidateId,
      offer.claim.committedReceiptDigest) ||
      evidence.candidate.preview !== `Local learning candidate: ${offer.preview.rule}` ||
      evidence.candidate.trigger !== offer.preview.trigger ||
      !reviewClaimMatches(offer.claim, offer.intent, evidence) ||
      canonicalDigest(evidence.candidate) !== offer.claim.candidateDigest)
      return { status: "denied", reason: "candidate-changed" };
    const intent = await ports.verifyActionIntent(offer, choice);
    if (!verifiedReviewIntent(intent, "manual-review", rootId, memberId) ||
      intent.actorDigest !== offer.intent.actorDigest ||
      intent.intentDigest === offer.intent.intentDigest ||
      await ports.stopped(rootId, memberId))
      return { status: "denied", reason: "intent-unverified" };
    const { scope, operation } = choiceTarget(choice);
    if (scope !== "project" && !await ports.verifyOperationConsent(scope, "propose", intent))
      return { status: "denied", reason: "consent-unverified" };
    const fields = { trigger: evidence.candidate.trigger, rule: evidence.candidate.rule,
      preview: evidence.candidate.preview };
    const sanitized = await ports.sanitize(fields, scope);
    if (!plain(sanitized) || !keys(sanitized, Object.keys(fields)) ||
      (["trigger", "rule", "preview"] as const).some(key => sanitized[key] !== fields[key]) ||
      !safe(sanitized.trigger, 160, scope === "global") ||
      !safe(sanitized.rule, 512, scope === "global") ||
      !safe(sanitized.preview, 512, scope === "global"))
      return { status: "denied", reason: "sanitizer-mismatch" };
    const target = await ports.resolveTarget(scope, operation, intent);
    if (target.status === "unconfigured")
      return scope === "project" ? { status: "unavailable", reason: "project-unavailable" } :
        { status: "setup-required", reason: "target-unconfigured",
          setup: { scope, operation: "propose" } };
    if (!validReviewedTarget(target, scope, operation, intent))
      return { status: "unavailable", reason: "target-unavailable" };
    const payload: ReviewedPayload = {
      schemaVersion: "1.0", trigger: sanitized.trigger, rule: sanitized.rule,
      reach: scope, effect: scope === "project" ? "local-entry-not-indexed" :
        "pending-moderation-not-published"
    };
    const bytes = Buffer.from(canonicalJson(payload), "utf8");
    if (bytes.length > 1536) return { status: "denied", reason: "payload-invalid" };
    const payloadDigest = canonicalDigest(payload);
    const previewDigest = canonicalDigest({ payload, target: target.snapshot, effect: payload.effect });
    if (!await ports.confirmPreview({ bytes, payloadDigest, previewDigest,
      snapshot: target.snapshot, effect: payload.effect, intent, choice }) ||
      scope === "project" && !await ports.confirmProjectEntry(previewDigest, intent))
      return { status: "denied", reason: "preview-unconfirmed" };
    const expected = approvalBody(offer, evidence, intent, target, payload,
      approval?.approvalId ?? "", approval?.expiresAtUtc ?? "");
    const signed: ReviewedApproval = { ...expected, digest: canonicalDigest(expected) };
    if (!validReviewedApproval(approval, signed) ||
      Date.parse(approval.expiresAtUtc) > Date.parse(intent.expiresAtUtc) ||
      Date.parse(approval.expiresAtUtc) > Date.parse(offer.claim.expiresAtUtc) ||
      Date.parse(approval.expiresAtUtc) > Date.parse(evidence.candidate.expiresAt))
      return { status: "denied", reason: "approval-invalid" };
    if (!await ports.consumeApproval(approval, signed))
      return { status: "denied", reason: "approval-invalid" };
    // Consumption is single-use even if the following checks or the mutation
    // fail. Never send or save on stale bytes, consent, route, ACL or Stop.
    const current = await ports.readCandidate(rootId, memberId, evidence.candidate.id);
    const currentFields = current && { trigger: current.candidate.trigger, rule: current.candidate.rule,
      preview: current.candidate.preview };
    const currentSanitized = currentFields && await ports.sanitize(currentFields, scope);
    const currentTarget = await ports.resolveTarget(scope, operation, intent);
    const currentIntent = await ports.verifyActionIntent(offer, choice);
    if (!verifiedCandidate(current, rootId, memberId, evidence.candidate.id,
      evidence.committedReceiptDigest) || current.revision !== evidence.revision ||
      canonicalDigest(current.candidate) !== signed.candidateDigest ||
      !plain(currentSanitized) || canonicalJson(currentSanitized) !== canonicalJson(fields) ||
      !validReviewedTarget(currentTarget, scope, operation, intent) ||
      currentTarget.snapshot.snapshotHash !== signed.snapshotHash ||
      !verifiedReviewIntent(currentIntent, "manual-review", rootId, memberId) ||
      canonicalJson(currentIntent) !== canonicalJson(intent) ||
      scope !== "project" && !await ports.verifyOperationConsent(scope, "propose", intent) ||
      !await ports.verifyOffer(offer) || await ports.stopped(rootId, memberId) ||
      Date.parse(approval.expiresAtUtc) <= Date.now())
      return { status: "denied", reason: "state-changed" };
    const operationId = approval.approvalId;
    let response: unknown;
    try {
      response = scope === "project" ?
        await ports.saveProject({ bytes, operationId, snapshot: target.snapshot }) :
        scope === "organization" ?
          await ports.proposeOrganization({ bytes, operationId, snapshot: target.snapshot }) :
          await ports.proposeGlobal({ bytes, operationId });
    } catch { return { status: "reconcile", reason: "operation-uncertain", operationId }; }
    const status = scope === "project" ? "saved" : "pending";
    if (!recorded(response, operationId, signed.snapshotHash, status))
      return { status: "reconcile", reason: "operation-uncertain", operationId };
    const verified = await ports.verifyOperation({ operationId, snapshot: target.snapshot });
    if (!recorded(verified, operationId, signed.snapshotHash, status))
      return { status: "reconcile", reason: "operation-uncertain", operationId };
    return { status, reason: scope === "project" ? "entry-not-indexed" : "moderation-only",
      operationId };
  } catch {
    return { status: "reconcile", reason: "verification-uncertain" };
  }
}
