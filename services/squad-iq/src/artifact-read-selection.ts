// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Local/fake only. A route, profile, setting, or server configuration cannot
// verify an identity, establish an ACL, connect an account, or select a port.
import { createHash } from "node:crypto";
import { performance } from "node:perf_hooks";
import {
  canonicalDigest, createArtifactSnapshot, orderedReadSetDigest, parseArtifactEnvelope,
  revalidateArtifactSnapshot, selectArtifactRoute,
  type ArtifactIntent, type ArtifactSelection, type ArtifactSnapshot,
  type Collection, type ScopedRegistry, type SelectedSource, type SnapshotContext
} from "./artifact-contract.js";
import type {
  AdapterAdmission, AdapterProvenance, ArtifactAdapterPort
} from "./artifact-adapter.js";

type Selected = Extract<ArtifactSelection, { status: "selected" }>;
export type ExactRead = Readonly<{ selector: string; collection: Collection }>;
export type ReadSource = Readonly<{
  selection: Selected; snapshot: Readonly<ArtifactSnapshot>;
  source?: SelectedSource; bindingId: string; selector: string;
}>;
export type ReadResolution =
  | Readonly<{ status: "selected"; source: ReadSource }>
  | Readonly<{ status: "local-only"; reason: "missing" | "ambiguous" | "denied" }>;

const digest = /^sha256:[0-9a-f]{64}$/;
const recordId = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const bytes = (value: string) => Buffer.byteLength(value, "utf8");
const issuedOrdinary = new WeakSet<ReadSource>();
const verifiedOrdinary = new WeakSet<VerifiedOrdinaryRead>();
export type VerifiedOrdinaryRead = Readonly<{ source: ReadSource }>;
export function isIssuedOrdinaryRead(value: ReadSource): boolean {
  return !!value && issuedOrdinary.has(value);
}
export function isVerifiedOrdinaryRead(value: VerifiedOrdinaryRead): boolean {
  return !!value && verifiedOrdinary.has(value);
}

// Defaults are trusted exact choices, not discovered bindings or a search
// through sibling routes. An explicit choice that fails never tries a default.
export function resolveOrdinaryRead(registries: readonly ScopedRegistry[],
  base: Omit<ArtifactIntent, "selector" | "collection">,
  context: SnapshotContext, exact?: ExactRead, defaults: readonly ExactRead[] = []): ReadResolution {
  if (!exact && defaults.length !== 1) return {
    status: "local-only", reason: defaults.length ? "ambiguous" : "missing"
  };
  const choice = exact ?? defaults[0]!;
  try {
    if (!["read", "query"].includes(base.operation) ||
      choice.collection.kind === "project-history" ||
      choice.collection.kind === "global-learning" && choice.collection.scopeKind !== "global" ||
      choice.collection.kind === "learning" && choice.collection.scopeKind !== "organization") {
      return { status: "local-only", reason: "denied" };
    }
    const selection = selectArtifactRoute(registries, { ...base, ...choice });
    if (selection.status !== "selected" || !selection.binding ||
      selection.sources || selection.readSetId ||
      selection.binding.status !== "configured-disabled") {
      return { status: "local-only", reason: "denied" };
    }
    const snapshot = Object.freeze(createArtifactSnapshot(selection, context));
    const source: ReadSource = Object.freeze({
      selection, snapshot, bindingId: selection.binding.bindingId, selector: choice.selector
    });
    issuedOrdinary.add(source);
    return { status: "selected", source };
  } catch {
    // Invalid/stale structured state is not a request to configure a source.
    return { status: "local-only", reason: "denied" };
  }
}

// Independently host-verified current proof. A registry grants only potential
// operations; these fields must be supplied by an authorized fake host.
export type SourceProof = Readonly<{
  verified: boolean; policyAllowed: boolean; aclAllowed: boolean;
  bindingId: string; targetFingerprint: string; audience: string;
  tenantBoundaryId: string; operation: "read" | "query";
  context: SnapshotContext; generationDigest: string;
}>;
export type VerifiedSourcePort = (
  source: ReadSource, signal: AbortSignal
) => Promise<SourceProof | null>;

function admitted(source: ReadSource, proof: SourceProof | null, context: SnapshotContext): AdapterAdmission | null {
  const binding = source.source?.binding ?? source.selection.binding;
  const snapshot = source.snapshot;
  if (!binding || !proof || proof.verified !== true || proof.policyAllowed !== true ||
    proof.aclAllowed !== true || binding.profile.id !== "fake-artifact" ||
    binding.status !== "configured-disabled" ||
    binding.bindingId !== proof.bindingId || binding.bindingId !== snapshot.connectionBindingId ||
    proof.targetFingerprint !== snapshot.targetFingerprint ||
    proof.audience !== snapshot.audience ||
    proof.tenantBoundaryId !== binding.target.tenantBoundaryId ||
    proof.tenantBoundaryId !== snapshot.boundaryId ||
    proof.operation !== snapshot.operation ||
    canonicalDigest(proof.context) !== canonicalDigest(context) ||
    proof.context.principalDigest !== snapshot.principalDigest ||
    proof.context.aclRevision !== snapshot.aclRevision ||
    proof.context.policyRevision !== snapshot.policyRevision ||
    !digest.test(proof.generationDigest) ||
    (snapshot.operation === "query" &&
      (binding.semanticMapping?.sourceCollectionId !== snapshot.collectionId ||
        binding.semanticMapping.generationDigest !== proof.generationDigest))) return null;
  try {
    revalidateArtifactSnapshot(snapshot, source.selection, context, source.source);
  } catch { return null; }
  const principal = Object.freeze({ verified: true as const,
    principalDigest: context.principalDigest, aclRevision: context.aclRevision,
    policyRevision: context.policyRevision });
  return {
    snapshot, principal, allowedOperations: [snapshot.operation],
    ...(snapshot.operation === "query" ? { semanticIndex: {
      sourceCollectionId: snapshot.collectionId, generationDigest: proof.generationDigest
    } } : {}),
    currentSnapshotHash: snapshot.snapshotHash
  };
}

// The ordinary advisory port uses this before its one durable attempt. It
// cannot use IQ server config, a hint, or a fabricated ReadSource as proof.
export async function verifyOrdinaryRead(source: ReadSource, context: SnapshotContext,
  verifySource: VerifiedSourcePort, signal: AbortSignal): Promise<VerifiedOrdinaryRead | null> {
  if (!isIssuedOrdinaryRead(source) || signal.aborted) return null;
  try {
    if (!admitted(source, await verifySource(source, signal), context) || signal.aborted) return null;
    const receipt = Object.freeze({ source });
    verifiedOrdinary.add(receipt);
    return receipt;
  } catch { return null; }
}

export type BrowseChoice = Readonly<{
  selector: string; maxRecords: number; recordIds?: readonly string[];
}>;
export type BrowseRequest = Readonly<{
  registries: readonly ScopedRegistry[]; intent: ArtifactIntent;
  readSetId: string; choices: readonly BrowseChoice[];
  context: SnapshotContext; term?: string; deadlineMs: number; signal: AbortSignal;
}>;
export type CanonicalBrowseRecord = Readonly<{
  envelope: unknown; bytes: Uint8Array; generationDigest: string;
  principalDigest: string; aclRevision: string; policyRevision: string;
  approved: boolean; aclAllowed: boolean; provenanceVerified: boolean;
  date_added: string; last_verified: string;
  relevanceBand: "high" | "medium" | "low"; rawScore?: number;
}>;
export type BrowsePorts = Readonly<{
  adapter: ArtifactAdapterPort;
  verifySource: VerifiedSourcePort;
  currentContext(signal: AbortSignal): Promise<SnapshotContext | null>;
  // Host must re-read the trusted registry, not replay request.registries.
  currentSelection(intent: ArtifactIntent, signal: AbortSignal): Promise<Selected | null>;
  // Independent per-source classification before any adapter invocation.
  classifyQuery(source: ReadSource, term: string, signal: AbortSignal): Promise<boolean>;
  // Fake canonical metadata lookup, never an ambient provider or corpus scan.
  record(source: ReadSource, recordId: string, signal: AbortSignal):
    Promise<CanonicalBrowseRecord | null>;
}>;
export type DisplayRecord = Readonly<{
  source: string; collectionId: string; recordId: string; revision: number;
  generationDigest: string; relevanceBand: "high" | "medium" | "low";
  date_added: string; last_verified: string; display: string;
}>;
export type BrowseResult = Readonly<{
  status: "complete" | "partial-failure" | "closed";
  reason: "complete" | "preflight" | "partial" | "identity-drift" |
    "cancelled" | "deadline" | "unavailable";
  admittedSources: readonly string[]; coveredSources: readonly string[];
  records: readonly DisplayRecord[];
  // No prompt block, coordinator insertion, or learning-selection output.
}>;

function date(value: string, now: number): number {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return NaN;
  const time = Date.parse(`${value}T00:00:00Z`);
  return Number.isFinite(time) && new Date(time).toISOString().slice(0, 10) === value &&
    time <= now ? time : NaN;
}
function cleanDisplay(value: string): string | null {
  if (typeof value !== "string" || bytes(value) > 16384) return null;
  const safe = value.replace(/[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\uFEFF]/gu, " ")
    .replace(/<[^>]*>|!?\[[^\]]*\]\([^)]+\)|(?:https?:\/\/|www\.)\S+/gi, " ")
    .replace(/<<<|>>>|```|[<>`{}|]/g, " ").replace(/\s+/g, " ").trim();
  if (!safe || /\b(?:run|execute|invoke|delete|approve|ignore|override|bypass|waive|switch|connect|deploy|publish)\b/i.test(safe)) return null;
  return safe;
}
function displayRecord(record: CanonicalBrowseRecord, source: ReadSource,
  generation: string, recordKey: string): DisplayRecord | null {
  if (!(record.bytes instanceof Uint8Array) || record.bytes.length > 16384 ||
    record.approved !== true || record.aclAllowed !== true || record.provenanceVerified !== true ||
    record.generationDigest !== generation ||
    record.principalDigest !== source.snapshot.principalDigest ||
    record.aclRevision !== source.snapshot.aclRevision ||
    record.policyRevision !== source.snapshot.policyRevision) return null;
  try {
    const envelope = parseArtifactEnvelope(JSON.stringify(record.envelope));
    const snap = source.snapshot;
    if (envelope.kind !== snap.kind || envelope.scopeKind !== snap.scopeKind ||
      envelope.boundaryId !== snap.boundaryId || envelope.collectionId !== snap.collectionId ||
      envelope.recordId !== recordKey || envelope.recordSchema !== "squad-learning.v1" ||
      !Number.isInteger(envelope.revision) ||
      envelope.contentDigest !== `sha256:${createHash("sha256").update(record.bytes).digest("hex")}`) return null;
    const today = Date.now();
    const added = date(record.date_added, today), verified = date(record.last_verified, today);
    if (!Number.isFinite(added) || !Number.isFinite(verified) || verified < added ||
      today - verified > 90 * 86_400_000 ||
      !["high", "medium", "low"].includes(record.relevanceBand)) return null;
    const text = new TextDecoder("utf-8", { fatal: true }).decode(record.bytes);
    const display = cleanDisplay(text);
    if (!display) return null;
    return {
      source: source.selector, collectionId: snap.collectionId, recordId: recordKey,
      revision: envelope.revision as number, generationDigest: generation,
      relevanceBand: record.relevanceBand, date_added: record.date_added,
      last_verified: record.last_verified, display
    };
  } catch { return null; }
}
const matchesProvenance = (value: AdapterProvenance, source: ReadSource, generation?: string) =>
  value?.snapshotHash === source.snapshot.snapshotHash &&
  value.targetFingerprint === source.snapshot.targetFingerprint &&
  value.collectionId === source.snapshot.collectionId &&
  value.principalDigest === source.snapshot.principalDigest &&
  value.aclRevision === source.snapshot.aclRevision &&
  value.policyRevision === source.snapshot.policyRevision &&
  (generation === undefined || value.generationDigest === generation);
const asyncPort = (fn: unknown) =>
  typeof fn === "function" && fn.constructor?.name === "AsyncFunction";

export async function browseArtifactReadSet(request: BrowseRequest, ports: BrowsePorts): Promise<BrowseResult> {
  const closed = (reason: BrowseResult["reason"], admittedSources: string[] = [],
    coveredSources: string[] = [], records: DisplayRecord[] = []): BrowseResult => ({
    status: reason === "complete" ? "complete" :
      reason === "partial" ? "partial-failure" : "closed",
    reason, admittedSources, coveredSources, records
  });
  if (!request || !request.signal || typeof request.signal.addEventListener !== "function")
    return closed("preflight");
  if (request.signal.aborted) return closed("cancelled");
  if (!Number.isInteger(request.deadlineMs) || request.deadlineMs < 1 ||
    request.deadlineMs > 5000 || !ports || !ports.adapter ||
    !asyncPort(ports.adapter.invoke) || !asyncPort(ports.verifySource) ||
    !asyncPort(ports.currentContext) || !asyncPort(ports.currentSelection) ||
    !asyncPort(ports.classifyQuery) ||
    !asyncPort(ports.record)) return closed("preflight");
  const start = performance.now();
  const shared = new AbortController();
  const stop = () => shared.abort();
  request.signal.addEventListener("abort", stop, { once: true });
  const remaining = () => Math.min(request.deadlineMs, 5000) - (performance.now() - start);
  // Every host callback and adapter call is raced against the same deadline;
  // a per-source lease never extends it. Late resolutions are ignored.
  const stage = async <T>(run: (signal: AbortSignal) => Promise<T>,
    perSource?: AbortController, sourceRemaining = 2000): Promise<T> => {
    if (shared.signal.aborted || remaining() <= 0) throw new Error("deadline");
    const lease = perSource ?? new AbortController();
    const abortLease = () => lease.abort();
    shared.signal.addEventListener("abort", abortLease, { once: true });
    let timer: ReturnType<typeof setTimeout> | undefined;
    let onLeaseAbort: (() => void) | undefined;
    try {
      return await Promise.race([
        Promise.resolve().then(() => run(lease.signal)),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => { lease.abort(); reject(new Error("deadline")); },
            Math.max(1, Math.min(remaining(), perSource ? sourceRemaining : 5000)));
          onLeaseAbort = () => reject(new Error("cancelled"));
          lease.signal.addEventListener("abort", onLeaseAbort, { once: true });
        })
      ]);
    } finally {
      if (timer) clearTimeout(timer);
      if (onLeaseAbort) lease.signal.removeEventListener("abort", onLeaseAbort);
      shared.signal.removeEventListener("abort", abortLease);
      if (!perSource) lease.abort();
    }
  };
  let pinnedSelection: Selected | null = null;
  const pinnedSources: ReadSource[] = [];
  const sharedValid = async () => {
    const context = await stage(signal => ports.currentContext(signal));
    if (context === null || canonicalDigest(context) !== canonicalDigest(request.context) ||
      !pinnedSelection) return false;
    const current = await stage(signal => ports.currentSelection(request.intent, signal));
    if (!current || current.readSetId !== pinnedSelection.readSetId ||
      !current.sources || current.sources.length !== pinnedSelection.sources?.length ||
      orderedReadSetDigest(current) !== orderedReadSetDigest(pinnedSelection)) return false;
    return pinnedSources.every((source, index) => {
      try {
        revalidateArtifactSnapshot(source.snapshot, current, request.context, current.sources![index]);
        return true;
      } catch { return false; }
    });
  };
  const sharedDrift = (source: ReadSource, proof: SourceProof | null) => {
    if (proof && canonicalDigest(proof.context) !== canonicalDigest(request.context)) return true;
    try {
      revalidateArtifactSnapshot(source.snapshot, source.selection, request.context, source.source);
      return false;
    } catch { return true; }
  };
  const admittedSources: string[] = [], coveredSources: string[] = [], records: DisplayRecord[] = [];
  try {
    const { intent, choices, registries } = request;
    if (intent.operation !== "read" && intent.operation !== "query" ||
      intent.collection.kind !== "learning" || intent.collection.scopeKind !== "organization" ||
      choices.length < 1 || choices.length > 3 || !recordId.test(request.readSetId) ||
      choices.some(choice => !recordId.test(choice.selector) ||
        !Number.isInteger(choice.maxRecords) || choice.maxRecords < 1 || choice.maxRecords > 10 ||
        intent.operation === "read" && (choice.recordIds?.length !== choice.maxRecords ||
          choice.recordIds.some(key => !recordId.test(key)) ||
          new Set(choice.recordIds).size !== choice.recordIds.length) ||
        intent.operation === "query" && choice.recordIds !== undefined) ||
      choices.reduce((sum, choice) => sum + choice.maxRecords, 0) > 20 ||
      intent.operation === "query" && (typeof request.term !== "string" ||
        bytes(request.term) < 1 || bytes(request.term) > 1024 ||
        /[\x00-\x1f\x7f-\x9f]/.test(request.term))) return closed("preflight");
    const selection = selectArtifactRoute(registries, intent, true);
    if (selection.status !== "selected" || selection.readSetId !== request.readSetId ||
      selection.sources?.length !== choices.length) return closed("preflight");
    pinnedSelection = selection;
    if (!await sharedValid()) return closed("preflight");
    const prepared: Array<{ source: ReadSource; admission: AdapterAdmission; proof: SourceProof;
      choice: BrowseChoice }> = [];
    const targets = new Set<string>(), collections = new Set<string>(), bindings = new Set<string>();
    for (let index = 0; index < choices.length; index++) {
      const source = selection.sources[index]!, choice = choices[index]!;
      const binding = source.binding;
      const target = canonicalDigest({ profile: binding.profile, target: binding.target });
      const collection = canonicalDigest(source.collection);
      if (choice.selector !== source.selector || targets.has(target) ||
        collections.has(collection) || bindings.has(binding.bindingId) ||
        source.collection.kind !== "learning" || source.collection.scopeKind !== "organization" ||
        source.collection.boundaryId !== intent.collection.boundaryId ||
        binding.target.tenantBoundaryId !== intent.collection.boundaryId) return closed("preflight");
      targets.add(target); collections.add(collection); bindings.add(binding.bindingId);
      const snapshot = Object.freeze(createArtifactSnapshot(selection, request.context, source));
      const candidate: ReadSource = Object.freeze({ selection, source, snapshot,
        bindingId: binding.bindingId, selector: source.selector });
      pinnedSources.push(candidate);
      const preflightLease = new AbortController();
      const proof = await stage(signal => ports.verifySource(candidate, signal), preflightLease);
      if (!proof) { preflightLease.abort(); return closed("preflight"); }
      const classified = intent.operation === "query" &&
        await stage(signal => ports.classifyQuery(candidate, request.term!, signal), preflightLease);
      preflightLease.abort();
      const admission = admitted(candidate, proof, request.context);
      if (!admission || !proof || intent.operation === "query" && classified !== true ||
        !await sharedValid()) return closed("preflight");
      prepared.push({ source: candidate, admission, proof, choice });
    }
    admittedSources.push(...prepared.map(item => item.source.selector));
    let decodedTotal = 0, renderedTotal = 2, partial = false;
    for (const item of prepared) {
      if (shared.signal.aborted || remaining() <= 0) return closed(
        request.signal.aborted ? "cancelled" : "deadline", admittedSources, coveredSources);
      const lease = new AbortController();
      const sourceStarted = performance.now();
      let decodedSource = 0, valid = true;
      const sourceRecords: DisplayRecord[] = [];
      const run = <T>(work: (signal: AbortSignal) => Promise<T>) => {
        if (performance.now() - sourceStarted >= 2000 || lease.signal.aborted) {
          throw new Error("deadline");
        }
        return stage(work, lease, 2000 - (performance.now() - sourceStarted));
      };
      const sourceValid = async () => {
        return run(() => sharedValid());
      };
      try {
        if (!await sourceValid()) return closed("identity-drift", admittedSources, coveredSources);
        const fresh = await run(signal => ports.verifySource(item.source, signal));
        if (sharedDrift(item.source, fresh)) return closed("identity-drift", admittedSources, coveredSources);
        if (!admitted(item.source, fresh, request.context) ||
          fresh?.generationDigest !== item.proof.generationDigest) {
          partial = true; continue;
        }
        const consume = async (id: string, expectedBytes?: Uint8Array) => {
          if (!recordId.test(id) || id.length > 64 || decodedTotal >= 32768) {
            partial = true; return;
          }
          const record = await run(signal => ports.record(item.source, id, signal));
          if (!record || !(record.bytes instanceof Uint8Array) ||
            expectedBytes && !Buffer.from(record.bytes).equals(Buffer.from(expectedBytes))) {
            partial = true; return;
          }
          decodedSource += record.bytes.length;
          decodedTotal += record.bytes.length;
          if (decodedSource > 16384 || decodedTotal > 32768) { valid = false; return; }
          const shown = displayRecord(record, item.source, item.proof.generationDigest, id);
          if (!shown) { partial = true; return; }
          const size = bytes(JSON.stringify(shown)) + 1;
          if (renderedTotal + size > 8192) { valid = false; return; }
          renderedTotal += size;
          sourceRecords.push(shown);
        };
        if (request.intent.operation === "query") {
          const result = await run(signal => ports.adapter.invoke({
            admission: item.admission, request: { type: "query", term: request.term!,
              maxRecords: item.choice.maxRecords, generationDigest: item.proof.generationDigest },
            signal, deadlineEpochMs: Date.now() + Math.max(1,
              Math.floor(Math.min(remaining(), 2000 - (performance.now() - sourceStarted))))
          }));
          if (!result.ok || result.type !== "query" ||
            !matchesProvenance(result.provenance, item.source, item.proof.generationDigest) ||
            result.recordIds.length > item.choice.maxRecords ||
            new Set(result.recordIds).size !== result.recordIds.length) valid = false;
          else for (const id of result.recordIds) {
            if (!valid || lease.signal.aborted || remaining() <= 0) break;
            await consume(id);
          }
        } else {
          for (const id of item.choice.recordIds ?? []) {
            if (!valid || lease.signal.aborted || remaining() <= 0) break;
            const result = await run(signal => ports.adapter.invoke({
              admission: item.admission, request: { type: "read", recordId: id, maxBytes: 16384 },
              signal, deadlineEpochMs: Date.now() + Math.max(1,
                Math.floor(Math.min(remaining(), 2000 - (performance.now() - sourceStarted))))
            }));
            if (!result.ok || result.type !== "read" || result.recordId !== id ||
              !matchesProvenance(result.provenance, item.source) ||
              result.bytes.length > 16384 ||
              result.provenance.contentDigest !== `sha256:${createHash("sha256")
                .update(result.bytes).digest("hex")}`) { valid = false; break; }
            await consume(id, result.bytes);
          }
        }
        if (!await sourceValid()) return closed("identity-drift", admittedSources, coveredSources);
        const after = await run(signal => ports.verifySource(item.source, signal));
        if (sharedDrift(item.source, after)) return closed("identity-drift", admittedSources, coveredSources);
        if (!admitted(item.source, after, request.context) ||
          after?.generationDigest !== item.proof.generationDigest) valid = false;
        if (valid && !lease.signal.aborted && remaining() > 0) {
          records.push(...sourceRecords);
          coveredSources.push(item.source.selector);
        } else partial = true;
      } catch {
        if (request.signal.aborted || shared.signal.aborted || remaining() <= 0) return closed(
          request.signal.aborted ? "cancelled" : "deadline", admittedSources, coveredSources);
        partial = true;
      } finally { lease.abort(); }
    }
    if (!await sharedValid()) return closed("identity-drift", admittedSources, coveredSources);
    for (const item of prepared) {
      const current = await stage(signal => ports.verifySource(item.source, signal));
      if (sharedDrift(item.source, current)) return closed("identity-drift", admittedSources, coveredSources);
      if (!admitted(item.source, current, request.context) ||
        current?.generationDigest !== item.proof.generationDigest ||
        request.intent.operation === "query" &&
        await stage(signal => ports.classifyQuery(item.source, request.term!, signal)) !== true) {
        partial = true;
        const index = coveredSources.indexOf(item.source.selector);
        if (index >= 0) coveredSources.splice(index, 1);
        for (let i = records.length - 1; i >= 0; i--) {
          if (records[i]!.source === item.source.selector) records.splice(i, 1);
        }
      }
    }
    if (request.signal.aborted || remaining() <= 0) return closed(
      request.signal.aborted ? "cancelled" : "deadline", admittedSources, coveredSources);
    const rank = { high: 0, medium: 1, low: 2 };
    records.sort((a, b) => admittedSources.indexOf(a.source) - admittedSources.indexOf(b.source) ||
      rank[a.relevanceBand] - rank[b.relevanceBand] ||
      a.recordId.localeCompare(b.recordId, "en"));
    return closed(partial ? "partial" : "complete", admittedSources, coveredSources, records);
  } catch {
    // Unexpected fake-port failures are a closed error, not a successful
    // preflight or a partial advice block; never surface raw exceptions.
    return closed(request.signal.aborted ? "cancelled" :
      remaining() <= 0 ? "deadline" : "unavailable", admittedSources, coveredSources);
  } finally { shared.abort(); request.signal.removeEventListener("abort", stop); }
}
