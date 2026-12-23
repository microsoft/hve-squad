// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Offline contract only. Ports must not be wired to a real-root claim writer
// until independent private-state Git, portability and Watch egress checks pass.
import { canonicalDigest, type LearningSettings } from "./artifact-contract.js";
import { checkText } from "./policy.js";

export type LearningCandidate = Readonly<{
  id: string; dedupeKey: string; eventKey: string;
  sourceKind: "verdict" | "handoff" | "review-correction";
  signalKind: "stop" | "condition" | "verified-fix" | "accepted-correction";
  ownerRole: string;
  originMode: "interactive" | "autonomous" | "autopilot" | "watch" | "cloud";
  trigger: string; rule: string; preview: string;
  capturedAt: string; expiresAt: string; status: "staged" | "dismissed" | "promoted" | "expired";
  surfacedAt: string | null; dismissedAt: string | null;
}>;
export type CandidateEvidence = Readonly<{
  candidate: LearningCandidate; rootId: string; memberId: string;
  committedReceiptDigest: string; revision: number; sourceVerified: true; unique: true;
}>;
export type HostReviewIntent = Readonly<{
  kind: "turn-close" | "manual-review"; rootId: string; memberId: string;
  actorDigest: string; intentDigest: string; dispatchIdentityDigest: string;
  verified: true; interactive: true; expiresAtUtc: string;
}>;
export type CommittedLearningReceipt = Readonly<{
  committed: true; rootId: string; memberId: string; receiptDigest: string; receipt: unknown;
}>;
export type ReviewClaim = Readonly<{
  claimId: string; rootId: string; memberId: string; candidateId: string;
  candidateDigest: string; committedReceiptDigest: string;
  hostIntentDigest: string; expiresAtUtc: string;
}>;
export type DeliveryProof = Readonly<{
  verified: true; claimId: string; deliveryId: string;
  hostIntentDigest: string; expiresAtUtc: string;
}>;
// Mirrors SquadLearningReview.psm1: Keep private saves a private entry used
// only in this clone; Ignore, dismissal, silence and Stop keep nothing.
export const learningReviewChoices = [
  "Keep private", "Save to this project", "Propose to organization", "Propose publicly to Global",
  "Ignore"
] as const;
export type LearningReviewChoice = typeof learningReviewChoices[number];
export const learningReviewEffects = {
  "Keep private": "Private entry used only in this clone's briefs",
  "Save to this project": "Tracked project entry reviewed in the pull request",
  "Propose to organization": "Organization moderator; not the approved corpus",
  "Propose publicly to Global": "Public moderator; not published or indexed",
  "Ignore": "Nothing kept"
} as const;
export type LearningReviewOffer = Readonly<{
  claim: ReviewClaim; delivery: DeliveryProof; intent: HostReviewIntent;
  preview: Readonly<{ trigger: string; rule: string; effect: "Private until separately approved" }>;
  choices: typeof learningReviewChoices; effects: typeof learningReviewEffects;
  defaultChoice: "Keep private"; dismissible: true;
}>;
export type LearningReviewPorts = {
  // This port independently locates the committed primary transaction; a
  // caller's receipt or candidate ID is not a commit or provenance proof.
  verifyCommittedReceipt(receipt: unknown): Promise<CommittedLearningReceipt | null>;
  readCandidate(rootId: string, memberId: string, candidateId: string): Promise<CandidateEvidence | null>;
  verifyHostIntent(kind: HostReviewIntent["kind"], rootId: string, memberId: string):
    Promise<HostReviewIntent | null>;
  stopped(rootId: string, memberId: string): Promise<boolean>;
  sanitize(fields: { trigger: string; rule: string; preview: string }):
    Promise<typeof fields | null>;
  // Atomic, durable, bounded CAS in the active private root/member. A claim
  // records only digests and IDs, never a raw preview or approval.
  claimOffer(claim: Omit<ReviewClaim, "claimId">): Promise<ReviewClaim | null>;
  deliver(offer: Omit<LearningReviewOffer, "delivery">): Promise<{ claimId: string; deliveryId: string } | null>;
  verifyDelivery(claim: ReviewClaim, deliveryId: string, intent: HostReviewIntent):
    Promise<DeliveryProof | null>;
};
// Mirrors SquadLearningRoute.psm1 Invoke-SquadLearningRoute: a saved route
// applies its own destination to a newly staged attended learning without a
// question; off, ask-per-learning and Watch/Cloud origins route nothing. It
// never selects another destination or falls back to private or Global, and
// a Global batch still needs its own confirmation.
export const learningRouteScopes = ["private", "project", "organization", "global", "off"] as const;
// Mirrors SquadLearningReview.psm1: interactive, Autopilot and autonomous are
// attended origins. Autopilot and autonomous learnings are asked only at a
// human stop the run already makes, through a fresh manual transaction; a
// turn-close offer still needs an interactive candidate. Watch and Cloud stay
// stage-only.
export const attendedLearningOrigins = ["interactive", "autopilot", "autonomous"] as const;
export function attendedLearningOrigin(origin: unknown): origin is typeof attendedLearningOrigins[number] {
  return (attendedLearningOrigins as readonly unknown[]).includes(origin);
}
export type LearningRouteScope = typeof learningRouteScopes[number];
export function routedLearningDestination(settings: LearningSettings,
  originMode: LearningCandidate["originMode"]): Exclude<LearningRouteScope, "off"> | null {
  if (settings?.schemaVersion !== "2.0" || settings.reviewMode !== "route" || !settings.route ||
    !attendedLearningOrigin(originMode) || settings.route.scope === "off") return null;
  return settings.route.scope;
}
export type LearningReviewResult =
  | { status: "offered"; offer: LearningReviewOffer }
  | { status: "quiet" | "stage-only" | "unavailable"; reason: string };

const digest = /^sha256:[0-9a-f]{64}$/;
const candidateId = /^lc-[0-9a-f]{32}$/;
const id = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const hmac = /^hmac-sha256:[0-9a-f]{64}$/;
const utc = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/;
const fiveMinutes = 5 * 60_000;
const thirtyDays = 30 * 24 * 60 * 60_000;
const plain = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value) &&
  Object.getPrototypeOf(value) === Object.prototype;
const exact = (value: Record<string, unknown>, fields: readonly string[]) =>
  Object.keys(value).sort().join(",") === [...fields].sort().join(",");
function time(value: unknown, secondsOnly = false): number {
  if (typeof value !== "string" ||
    (secondsOnly ? !utc.test(value) : !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(value)))
    return NaN;
  const parsed = Date.parse(value);
  return Number.isFinite(parsed) && new Date(parsed).toISOString() ===
    (secondsOnly || !value.includes(".") ? value.replace("Z", ".000Z") : value) ? parsed : NaN;
}
function safe(value: unknown, max: number): value is string {
  if (typeof value !== "string") return false;
  try { checkText(value, max, true); return true; } catch { return false; }
}
export function eligibleLearningCandidate(value: unknown, now = Date.now()): value is LearningCandidate {
  if (!plain(value) || !exact(value, ["id", "dedupeKey", "eventKey", "sourceKind",
    "signalKind", "ownerRole", "originMode", "trigger", "rule", "preview",
    "capturedAt", "expiresAt", "status", "surfacedAt", "dismissedAt"]) ||
    typeof value.id !== "string" || !candidateId.test(value.id) ||
    typeof value.dedupeKey !== "string" || !hmac.test(value.dedupeKey) ||
    typeof value.eventKey !== "string" || !hmac.test(value.eventKey) ||
    typeof value.ownerRole !== "string" || !/^[a-z][a-z0-9-]{0,63}$/.test(value.ownerRole) ||
    !["interactive", "autonomous", "autopilot", "watch", "cloud"].includes(String(value.originMode)) ||
    !((value.sourceKind === "verdict" && value.signalKind === "condition") ||
      (value.sourceKind === "handoff" && value.signalKind === "verified-fix") ||
      (value.sourceKind === "review-correction" && value.signalKind === "accepted-correction")) ||
    value.status !== "staged" || value.dismissedAt !== null || value.surfacedAt !== null ||
    !safe(value.trigger, 160) || !safe(value.rule, 512) ||
    !safe(value.preview, 512) || value.preview !== `Local learning candidate: ${value.rule}`)
    return false;
  const captured = time(value.capturedAt, true);
  const expires = time(value.expiresAt, true);
  return Number.isFinite(captured) && Number.isFinite(expires) &&
    captured <= now && expires > now && expires > captured && expires <= captured + thirtyDays &&
    Buffer.byteLength(JSON.stringify(value), "utf8") <= 1536;
}
// Mirrors Get-SquadLearningPending: eligible staged candidates from an
// attended origin with no live claim, in capture order, offered at the next
// human stop. Read-only; nothing is decided by a timeout.
export function pendingLearningCandidates(candidates: readonly unknown[], liveClaims: ReadonlySet<string>,
  now = Date.now()): LearningCandidate[] {
  return candidates.filter((value): value is LearningCandidate =>
    eligibleLearningCandidate(value, now) && attendedLearningOrigin(value.originMode) && !liveClaims.has(value.id))
    .sort((a, b) => a.capturedAt < b.capturedAt ? -1 : a.capturedAt > b.capturedAt ? 1 :
      a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
}
export function verifiedCandidate(evidence: CandidateEvidence | null, rootId: string, memberId: string,
  candidate: string, receiptDigest?: string): evidence is CandidateEvidence {
  return !!evidence && evidence.sourceVerified === true && evidence.unique === true &&
    evidence.rootId === rootId && evidence.memberId === memberId &&
    Number.isSafeInteger(evidence.revision) && evidence.revision > 0 &&
    evidence.revision <= 2147483647 &&
    digest.test(evidence.committedReceiptDigest) &&
    (!receiptDigest || receiptDigest === evidence.committedReceiptDigest) &&
    evidence.candidate.id === candidate && eligibleLearningCandidate(evidence.candidate);
}
export function verifiedReviewIntent(value: HostReviewIntent | null, kind: HostReviewIntent["kind"],
  rootId: string, memberId: string): value is HostReviewIntent {
  if (!value || value.kind !== kind || value.rootId !== rootId || value.memberId !== memberId ||
    value.verified !== true || value.interactive !== true ||
    ![value.actorDigest, value.intentDigest, value.dispatchIdentityDigest].every(item =>
      typeof item === "string" && digest.test(item))) return false;
  const expires = time(value.expiresAtUtc);
  return expires > Date.now() && expires <= Date.now() + fiveMinutes;
}
function pending(receipt: unknown): { id: string; preview: string } | null {
  if (!plain(receipt) || receipt.status !== "written" || receipt.label === "Stop" ||
    receipt.learningExtensionVersion !== "1.0" || !plain(receipt.learningStage) ||
    !exact(receipt.learningStage, ["schemaVersion", "status", "reasonCode"]) ||
    receipt.learningStage.schemaVersion !== "1.0" ||
    receipt.learningStage.status !== "staged" || receipt.learningStage.reasonCode !== null ||
    !Array.isArray(receipt.pendingCandidates) || receipt.pendingCandidates.length !== 1)
    return null;
  const item: unknown = receipt.pendingCandidates[0];
  return plain(item) && exact(item, ["id", "preview"]) &&
    typeof item.id === "string" && candidateId.test(item.id) && safe(item.preview, 512) ?
    { id: item.id, preview: item.preview } : null;
}
export function reviewClaimMatches(claim: ReviewClaim, intent: HostReviewIntent,
  evidence: CandidateEvidence): boolean {
  return claim.rootId === intent.rootId && claim.memberId === intent.memberId &&
    claim.candidateId === evidence.candidate.id &&
    claim.candidateDigest === canonicalDigest(evidence.candidate) &&
    claim.committedReceiptDigest === evidence.committedReceiptDigest &&
    claim.hostIntentDigest === intent.intentDigest &&
    typeof claim.claimId === "string" && id.test(claim.claimId) && claim.claimId.length <= 64 &&
    time(claim.expiresAtUtc) > Date.now() &&
    time(claim.expiresAtUtc) <= Date.now() + fiveMinutes &&
    time(claim.expiresAtUtc) <= time(evidence.candidate.expiresAt) &&
    time(claim.expiresAtUtc) <= time(intent.expiresAtUtc);
}

export async function offerLearningReview(input: {
  settings: LearningSettings; rootId: string; memberId: string;
  mode: "turn-close"; receipt: unknown;
} | {
  settings: LearningSettings; rootId: string; memberId: string;
  mode: "manual-review"; candidateId: string;
}, ports: LearningReviewPorts): Promise<LearningReviewResult> {
  if (input.settings?.schemaVersion !== "2.0" ||
    input.mode === "turn-close" && input.settings.reviewMode !== "ask-per-learning")
    return { status: "quiet", reason: input.settings?.reviewMode === "route" &&
      input.settings.route?.scope !== "off" ? "routed" : "review-disabled" };
  try {
    let evidence: CandidateEvidence | null;
    if (input.mode === "turn-close") {
      const committed = await ports.verifyCommittedReceipt(input.receipt);
      if (!committed || committed.committed !== true ||
        committed.rootId !== input.rootId || committed.memberId !== input.memberId ||
        !digest.test(committed.receiptDigest) ||
        committed.receiptDigest !== canonicalDigest(committed.receipt) ||
        canonicalDigest(committed.receipt) !== canonicalDigest(input.receipt))
        return { status: "unavailable", reason: "receipt-unverified" };
      const item = pending(committed.receipt);
      if (!item) return { status: "quiet", reason: "no-eligible-delta" };
      evidence = await ports.readCandidate(input.rootId, input.memberId, item.id);
      if (!verifiedCandidate(evidence, input.rootId, input.memberId, item.id, committed.receiptDigest) ||
        evidence.candidate.preview !== item.preview)
        return { status: "unavailable", reason: "candidate-unverified" };
      if (evidence.candidate.originMode !== "interactive")
        return { status: "stage-only", reason: "noninteractive-origin" };
    } else {
      if (!candidateId.test(input.candidateId)) return { status: "unavailable", reason: "candidate-unverified" };
      evidence = await ports.readCandidate(input.rootId, input.memberId, input.candidateId);
      if (!verifiedCandidate(evidence, input.rootId, input.memberId, input.candidateId))
        return { status: "unavailable", reason: "candidate-unverified" };
    }
    const intent = await ports.verifyHostIntent(input.mode, input.rootId, input.memberId);
    if (!verifiedReviewIntent(intent, input.mode, input.rootId, input.memberId))
      return { status: "stage-only", reason: "host-unverified" };
    if (await ports.stopped(input.rootId, input.memberId))
      return { status: "quiet", reason: "stopped" };
    const { trigger, rule, preview } = evidence.candidate;
    const sanitized = await ports.sanitize({ trigger, rule, preview });
    if (!plain(sanitized) || !exact(sanitized, ["trigger", "rule", "preview"]) ||
      sanitized.trigger !== trigger || sanitized.rule !== rule || sanitized.preview !== preview ||
      !safe(sanitized.trigger, 160) || !safe(sanitized.rule, 512) || !safe(sanitized.preview, 512))
      return { status: "unavailable", reason: "sanitizer-mismatch" };
    const claimInput = {
      rootId: input.rootId, memberId: input.memberId, candidateId: evidence.candidate.id,
      candidateDigest: canonicalDigest(evidence.candidate),
      committedReceiptDigest: evidence.committedReceiptDigest,
      hostIntentDigest: intent.intentDigest,
      expiresAtUtc: new Date(Math.min(Date.now() + fiveMinutes,
        time(intent.expiresAtUtc), time(evidence.candidate.expiresAt))).toISOString()
    };
    const claim = await ports.claimOffer(claimInput);
    if (!claim || !reviewClaimMatches(claim, intent, evidence) ||
      canonicalDigest(claim) !== canonicalDigest({ ...claimInput, claimId: claim.claimId }))
      return { status: "quiet", reason: "already-claimed" };
    const base = { claim, intent, preview: {
      trigger, rule, effect: "Private until separately approved" as const
    }, choices: learningReviewChoices, effects: learningReviewEffects,
    defaultChoice: "Keep private" as const, dismissible: true as const };
    const current = await ports.readCandidate(input.rootId, input.memberId, claim.candidateId);
    if (await ports.stopped(input.rootId, input.memberId) ||
      !verifiedCandidate(current, input.rootId, input.memberId, claim.candidateId,
        claim.committedReceiptDigest) ||
      canonicalDigest(current.candidate) !== claim.candidateDigest)
      return { status: "quiet", reason: "state-changed" };
    const delivered = await ports.deliver(base);
    if (!delivered || delivered.claimId !== claim.claimId ||
      typeof delivered.deliveryId !== "string" || !id.test(delivered.deliveryId))
      return { status: "quiet", reason: "delivery-unverified" };
    const delivery = await ports.verifyDelivery(claim, delivered.deliveryId, intent);
    if (!delivery || delivery.verified !== true || delivery.claimId !== claim.claimId ||
      delivery.deliveryId !== delivered.deliveryId ||
      delivery.hostIntentDigest !== intent.intentDigest ||
      !(time(delivery.expiresAtUtc) > Date.now()) ||
      time(delivery.expiresAtUtc) > time(claim.expiresAtUtc))
      return { status: "quiet", reason: "delivery-unverified" };
    return { status: "offered", offer: { ...base, delivery } };
  } catch {
    return { status: "unavailable", reason: "review-unavailable" };
  }
}
