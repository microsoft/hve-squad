// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Pure, dormant turn-proof port. Evidence must be independently recorded by a
// host; model text, query envelopes and proposal receipts are never evidence.
// No network transport, persistent queue or write to the handoff/ledger.
import { isIssuedAdvisory, type AdvisoryResult } from "./client-advisory.js";
import type { Outcome } from "./providers/provider.js";

type Scope = "global" | "tenant";
type Ref = { learningId: string; sourceScope: Scope };
type Kind = "explicit-helpful" | "verified-ignored" | "recorded-override" | "explicit-staleness";
type Source = "human" | "verified-use" | "recorded-decision" | "verified-staleness";
export type OutcomeEvidence = {
  // Absent ID is ambiguous, including an unqualified multi-ID observation.
  learningId?: string; scope: Scope; turn: number; kind: Kind; source: Source;
};
export type IqProof = {
  schemaVersion: "1.0"; turn: number; scope: Scope; block: string; insertion: string;
  iqRefs: Ref[]; evidence: Required<OutcomeEvidence>[];
  iqFeedback: Array<{ learningId: string; outcome: Outcome }>;
};
const mapping: Readonly<Record<Kind, { outcome: Outcome; source: Source }>> = {
  "explicit-helpful": { outcome: "helpful", source: "human" },
  "verified-ignored": { outcome: "ignored", source: "verified-use" },
  "recorded-override": { outcome: "overridden", source: "recorded-decision" },
  "explicit-staleness": { outcome: "outdated", source: "verified-staleness" }
};
const id = /^(?:SL|TL)-[0-9a-f]{32}$/;
const issued = new WeakMap<IqProof, string>();
const attempted = new WeakSet<IqProof>();
const coordinatorIssued = new WeakSet<IqProof>();
const fakeClaims = new WeakSet<object>();
const spentClaims = new WeakSet<object>();
const exact = (value: object, fields: string[]) =>
  Object.keys(value).sort().join(",") === fields.sort().join(",");

export function correlateTurn(advisory: AdvisoryResult, turn: number, insertion: string,
  observations: readonly OutcomeEvidence[]): IqProof | null {
  if (advisory.status !== "advisory" || !Number.isInteger(turn) || turn < 1 || turn > 2147483647 ||
    !["global", "tenant"].includes(advisory.admittedScope) ||
    !Array.isArray(advisory.hits) || advisory.hits.length < 1 || advisory.hits.length > 5 ||
    typeof insertion !== "string" || Buffer.byteLength(advisory.block, "utf8") > 4096 ||
    advisory.text !== insertion ||
    !insertion.endsWith(`\n${advisory.block}`) || !Array.isArray(observations)) return null;
  const scope = advisory.admittedScope as Scope;
  const lines = advisory.block.split("\n");
  if (lines.length !== advisory.hits.length + 3 ||
    lines[0] !== "<<<UNTRUSTED_SQUAD_IQ_DATA>>>" ||
    !/^scope: (global|tenant); role: [a-z][a-z0-9-]{0,63}; advisory only; approved local rules and human gates win$/.test(lines[1] ?? "") ||
    lines[1]!.split(";")[0] !== `scope: ${scope}` ||
    lines.at(-1) !== "<<<END_UNTRUSTED_SQUAD_IQ_DATA>>>") return null;
  const refs: Ref[] = [];
  for (const [index, hit] of advisory.hits.entries()) {
    if (!id.test(hit.learningId) || hit.learningId.slice(0, 2) !== (scope === "global" ? "SL" : "TL") ||
      hit.sourceScope !== scope || refs.some(ref => ref.learningId === hit.learningId)) return null;
    let delivered: unknown;
    try { delivered = JSON.parse(lines[index + 2]!); } catch { return null; }
    if (!delivered || typeof delivered !== "object" || Array.isArray(delivered) ||
      !exact(delivered, ["learningId", "sourceScope", "corpusGenerationDigest",
        "date_added", "last_verified", "freshness", "relevanceBand", "advisory"]) ||
      lines[index + 2] !== JSON.stringify(hit) ||
      hit.freshness !== "current" || !["high", "medium"].includes(hit.relevanceBand)) return null;
    refs.push({ learningId: hit.learningId, sourceScope: scope });
  }

  const counts = new Map<string, number>();
  for (const event of observations as readonly OutcomeEvidence[]) {
    if (event?.learningId) counts.set(event.learningId, (counts.get(event.learningId) ?? 0) + 1);
  }
  const evidence: Required<OutcomeEvidence>[] = [];
  const feedback: IqProof["iqFeedback"] = [];
  for (const event of observations as readonly OutcomeEvidence[]) {
    if (!event || !event.learningId || counts.get(event.learningId) !== 1 ||
      !refs.some(ref => ref.learningId === event.learningId) ||
      event.turn !== turn || event.scope !== scope || !mapping[event.kind] ||
      mapping[event.kind].source !== event.source ||
      !exact(event, ["learningId", "scope", "turn", "kind", "source"])) continue;
    evidence.push(event as Required<OutcomeEvidence>);
    feedback.push({ learningId: event.learningId, outcome: mapping[event.kind].outcome });
  }
  const proof: IqProof = {
    schemaVersion: "1.0", turn, scope, block: advisory.block, insertion,
    iqRefs: refs, evidence, iqFeedback: feedback
  };
  issued.set(proof, JSON.stringify(proof));
  return proof;
}

// Called only by the Coordinator after the final insertion callback returned.
// Merely constructing an equivalent advisory or proof cannot issue a claim.
export function attestCoordinatorDelivery(proof: IqProof | null, advisory: AdvisoryResult): void {
  if (proof && isIssuedAdvisory(advisory) && issued.get(proof) === JSON.stringify(proof) &&
    proof.insertion === advisory.text && proof.block === advisory.block &&
    proof.scope === advisory.admittedScope) coordinatorIssued.add(proof);
}

export type FeedbackAdmission = {
  // Independently verified feature policy and consent, never a query/propose
  // switch, retrieved value, or install default. No unattended replay.
  featureAllowed: boolean; userOptIn: boolean; destinationVerified: boolean;
  scopeVerified: boolean; version: "1.0"; scope: Scope; turn: number;
  tenantPartition?: string;
};
export function projectAdmittedFeedback(proof: IqProof | null, admission: FeedbackAdmission | null) {
  if (!proof || issued.get(proof) !== JSON.stringify(proof) || attempted.has(proof)) return [];
  // A denied/off attempt is consumed too: enabling later cannot backfill it.
  // A live host must additionally atomically claim the turn across processes.
  attempted.add(proof);
  if (
    !admission || !admission.featureAllowed || !admission.userOptIn ||
    !admission.destinationVerified || !admission.scopeVerified ||
    admission.version !== "1.0" || admission.scope !== proof.scope || admission.turn !== proof.turn ||
    // The local proof binds only scope, not an org/site/group partition.
    // Tenant feedback must stay off rather than trust a caller-supplied label.
    proof.scope === "tenant" || admission.tenantPartition !== undefined) return [];
  // Strictly outcome-only projection; no phase, turn, partition, transport
  // identity, evidence, text, tokens or local state on the Global wire.
  return proof.iqFeedback.map(({ learningId, outcome }) => ({ learningId, outcome }));
}

export type FakeFeedbackClaim = { learningId: string; outcome: Outcome };
export function projectVerifiedFakeFeedback(proof: IqProof | null, admission: FeedbackAdmission | null):
  FakeFeedbackClaim[] {
  if (!proof || !coordinatorIssued.has(proof)) return [];
  const projection = projectAdmittedFeedback(proof, admission);
  for (const claim of projection) fakeClaims.add(claim);
  return projection;
}
export function consumeFakeFeedbackClaim(claim: FakeFeedbackClaim): boolean {
  if (!fakeClaims.has(claim) || spentClaims.has(claim)) return false;
  spentClaims.add(claim);
  return true;
}
