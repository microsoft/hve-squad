// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Dormant Coordinator-side contract port. This file does not register tools,
// load their schemas, connect accounts or create a transport. A host must
// independently prove every admission field and atomically claim the turn.
import { checkText } from "./policy.js";
import { performance } from "node:perf_hooks";
import {
  isVerifiedOrdinaryRead, type ExactRead, type VerifiedOrdinaryRead
} from "./artifact-read-selection.js";

type Scope = "global" | "tenant";
type Hit = {
  learningId: string; sourceScope: Scope; corpusGenerationDigest: string;
  date_added: string; last_verified: string; freshness: "current" | "stale";
  relevanceBand: "high" | "medium" | "low"; advisory: string;
};
export type QueryHint = {
  stack: string[]; profile: string; roles: string[];
  phase: string; iqEnabled: boolean;
  admittedScope: "none" | Scope | "both";
  // Trusted structured hint only; never admission or a route chosen from text.
  artifactRead?: ExactRead;
};
export type ClientAdmission = {
  // Host-verified, exact target and member/scope proof, not data from a
  // repository, model, setting, tool result or caller-supplied query.
  scope: Scope; storage: "local-only" | "organization-github" |
    "sharepoint-tenant" | "managed-tenant";
  workspaceOptIn: boolean; squadOptIn: boolean; userReadOptIn: boolean;
  policyAllowed: boolean; destinationVerified: boolean;
  memberVerified: boolean; scopeVerified: boolean; costAllowed: boolean;
  toolVersion: "1.0"; deadlineMs: number;
};
export type AdvisoryRequest = {
  hint: QueryHint; currentRole: string; taskSummary: string;
  turn: number; memberKey: string;
  // Already selected locally, never serialized onto the remote wire.
  localRules: readonly { id: string; rule: string }[];
  // The Coordinator's existing local text; inserted inside the deadline.
  localBlock?: string;
};
export type AdvisoryPorts = {
  // Inert scalar configuration. All host callbacks below MUST be native async
  // functions that yield promptly, never block the event loop, and honor abort
  // before side effects. Synchronous proof callbacks are rejected before use.
  // Host work that cannot cooperate must be isolated outside this process.
  overallDeadlineMs: number;
  // Durable, atomic compare-and-set keyed by the actual turn and member.
  // On resume or uncertainty it MUST return false, even in a new process.
  claimAttempt(turn: number, memberKey: string, signal: AbortSignal): Promise<boolean>;
  verifyAdmission(signal: AbortSignal): Promise<ClientAdmission | null>;
  // Host-approved public classification, independent of lexical validation.
  // No prompt, source or local rules are passed to this proof.
  classifyQuery(hint: Readonly<QueryHint>, taskSummary: string, scope: Scope,
    signal: AbortSignal): Promise<boolean>;
  // Host resolves exactly one preconfigured source using canonical registry
  // selection and independently verified current policy/ACL. No setup path.
  verifyArtifactRead?(hint: ExactRead, signal: AbortSignal): Promise<VerifiedOrdinaryRead | null>;
  // Exactly one call to the verified destination. No retries or alternate
  // destinations inside this port, including authentication and discovery.
  query(args: {
    taskSummary: string; stack: string[]; phase: string; roles: string[];
    scope: Scope; maxResults: 5;
  }, signal: AbortSignal): Promise<unknown>;
  // Separate host-local port: the immutable source stays outside query args
  // and must never be serialized onto a Global/Tenant request wire.
  queryArtifact?(args: {
    taskSummary: string; stack: string[]; phase: string; roles: string[];
    scope: Scope; maxResults: 5;
  }, source: VerifiedOrdinaryRead["source"], signal: AbortSignal): Promise<unknown>;
  // Independent approved-generation/role proof; unknown is not success.
  verifyHit(hit: Readonly<Hit>, role: string, scope: Scope, signal: AbortSignal,
    source?: VerifiedOrdinaryRead["source"]): Promise<boolean>;
  // Compare across IDs against locally reviewed rules; unknown must not
  // displace local guidance. Must not reread the corpus or call a provider.
  localPriority(hit: Readonly<Hit>, localRules: AdvisoryRequest["localRules"], signal: AbortSignal):
    Promise<"clear" | "conflict" | "unknown">;
  // Pure cooperative final formatting. Must return the exact local text
  // followed by the validated block; no external write or local-rule edit.
  finalizeInsertion(localBlock: string, block: string, signal: AbortSignal): Promise<string>;
  // Cooperative, abort-aware host-persisted transition comparison. Commit
  // atomically only on completion while live; no raw error or query in status.
  statusTransition(reason: string, signal: AbortSignal): Promise<void>;
};
export type AdvisoryResult = {
  status: "local-only" | "advisory"; reason: string;
  block: string; hits: readonly Hit[];
  admittedScope: "none" | Scope;
  text?: string;
};

const digest = /^sha256:[0-9a-f]{64}$/;
const id = /^(?:SL|TL)-[0-9a-f]{32}$/;
const slug = /^[a-z][a-z0-9-]{0,63}$/;
const phaseSlug = /^[a-z][a-z0-9-]{0,31}$/;
// Reviewed public taxonomy: lexical validity or a read switch is not proof
// that a local project codename can be sent to a public Global destination.
const publicStack = new Set(["typescript", "javascript", "python", "go", "java", "powershell", "dotnet", "react"]);
const publicRoles = new Set(["coordinator", "developer", "tester", "reviewer", "architect"]);
const publicProfiles = new Set(["", "dev", "default"]);
const publicSummaries = new Set(["Review bounded evidence", "Implement reviewed change", "Test reviewed change"]);
const publicPhases = new Set(["dispatch", "implementation"]);
const keys = (value: object, expected: string[]) =>
  Object.keys(value).sort().join(",") === expected.sort().join(",");
const object = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value) &&
  Object.getPrototypeOf(value) === Object.prototype;
const bytes = (value: string) => Buffer.byteLength(value, "utf8");
const cleanDate = (value: string, now: number) => {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return NaN;
  const parsed = Date.parse(`${value}T00:00:00Z`);
  return Number.isFinite(parsed) && new Date(parsed).toISOString().slice(0, 10) === value &&
    parsed <= now ? parsed : NaN;
};
function safeQuery(request: AdvisoryRequest, scope: Scope) {
  const hint = request.hint;
  if (!hint || !object(hint) ||
    !keys(hint, hint.artifactRead === undefined ?
      ["stack", "profile", "roles", "phase", "iqEnabled", "admittedScope"] :
      ["stack", "profile", "roles", "phase", "iqEnabled", "admittedScope", "artifactRead"]) ||
    hint.iqEnabled !== true || !Array.isArray(hint.stack) ||
    hint.stack.length > 8 || !Array.isArray(hint.roles) ||
    hint.roles.length !== 1 || hint.roles[0] !== request.currentRole ||
    !slug.test(request.currentRole) || !phaseSlug.test(hint.phase) ||
    (hint.profile && !slug.test(hint.profile)) ||
    new Set(hint.stack).size !== hint.stack.length) return null;
  if (scope === "global" && (!publicSummaries.has(request.taskSummary) ||
    !publicRoles.has(request.currentRole) || !publicProfiles.has(hint.profile) ||
    !publicPhases.has(hint.phase) || hint.stack.some(token => !publicStack.has(token)))) return null;
  try {
    for (const token of hint.stack) {
      if (typeof token !== "string" || !slug.test(token)) return null;
      checkText(token, 64, scope === "global");
    }
    // Supplied by trusted local classification, never derived from raw prompt.
    // No path, repo/tenant identity, token, or private hint goes to Global.
    checkText(request.taskSummary, 320, scope === "global");
    checkText(request.currentRole, 64, scope === "global");
    checkText([request.taskSummary, ...hint.stack, request.currentRole].join(" "), 1024, scope === "global");
  } catch { return null; }
  return {
    taskSummary: request.taskSummary, stack: [...hint.stack], phase: hint.phase,
    roles: [request.currentRole], scope, maxResults: 5 as const
  };
}
function projectedScope(admission: ClientAdmission | null): "none" | Scope {
  if (!admission || !["global", "tenant"].includes(admission.scope) ||
    !["local-only", "organization-github", "sharepoint-tenant", "managed-tenant"].includes(admission.storage) ||
    !admission.workspaceOptIn || !admission.squadOptIn ||
    !admission.userReadOptIn || !admission.policyAllowed || !admission.destinationVerified ||
    !admission.memberVerified || !admission.scopeVerified || !admission.costAllowed ||
    admission.toolVersion !== "1.0" ||
    !Number.isInteger(admission.deadlineMs) || admission.deadlineMs < 1 ||
    admission.deadlineMs > 5000 ||
    (admission.scope === "tenant" && admission.storage === "local-only") ||
    (admission.scope === "global" && admission.storage !== "local-only")) return "none";
  return admission.scope;
}
function cleanAdvisory(value: string, scope: Scope) {
  if (typeof value !== "string" || bytes(value) > 1024 ||
    !value.startsWith("<<<DATA\n") || !value.endsWith("\nDATA>>>")) return null;
  const raw = value.slice(8, -8);
  const cleaned = raw.replace(/[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\uFEFF]/gu, " ")
    .replace(/<[^>]*>/g, " ").replace(/!?\[[^\]]*\]\([^)]+\)/g, " ")
    .replace(/(?:https?:\/\/|www\.)\S+/gi, " ")
    .replace(/<<<|>>>|```|[<>`{}|]/g, " ")
    .replace(/\s+/g, " ").trim().normalize("NFKC").normalize("NFC");
  if (!cleaned || /\b(?:run|execute|invoke|delete|approve|ignore|override|bypass|waive|switch|connect|deploy|publish)\b/i.test(cleaned)) return null;
  try { checkText(cleaned, 768, scope === "global"); } catch { return null; }
  return cleaned;
}
async function validate(response: unknown, scope: Scope, role: string, ports: AdvisoryPorts,
  localRules: AdvisoryRequest["localRules"],
  stage: <T>(work: () => Promise<T>) => Promise<T>, signal: AbortSignal,
  source?: VerifiedOrdinaryRead["source"]): Promise<Hit[] | null> {
  if (!object(response) || ("isError" in response && response.isError !== false) ||
    "error" in response || Object.keys(response).some(key =>
      !["structuredContent", "content", "isError", "_meta"].includes(key)) ||
    !object(response.structuredContent)) return null;
  const payload = response.structuredContent;
  if (bytes(JSON.stringify(payload)) > 8192 ||
    !keys(payload, ["schemaVersion", "coverage", "hits"]) ||
    payload.schemaVersion !== "1.0" ||
    payload.coverage !== (scope === "global" ? "global-only" : "tenant-only") ||
    !Array.isArray(payload.hits) || payload.hits.length > 5) return null;
  const now = Date.now();
  const seen = new Set<string>();
  const accepted: Hit[] = [];
  for (const value of payload.hits) {
    if (!object(value) || !keys(value, [
      "learningId", "sourceScope", "corpusGenerationDigest", "date_added",
      "last_verified", "freshness", "relevanceBand", "advisory"
    ])) return null;
    const hit = value as Hit;
    if (typeof hit.learningId !== "string" || !id.test(hit.learningId) ||
      hit.learningId.slice(0, 2) !== (scope === "global" ? "SL" : "TL") ||
      seen.has(hit.learningId) || hit.sourceScope !== scope ||
      typeof hit.corpusGenerationDigest !== "string" || !digest.test(hit.corpusGenerationDigest) ||
      typeof hit.date_added !== "string" || typeof hit.last_verified !== "string" ||
      !Number.isFinite(cleanDate(hit.date_added, now)) ||
      !Number.isFinite(cleanDate(hit.last_verified, now)) ||
      cleanDate(hit.last_verified, now) < cleanDate(hit.date_added, now) ||
      now - cleanDate(hit.last_verified, now) > 90 * 86_400_000 ||
      hit.freshness !== "current" ||
      source && hit.corpusGenerationDigest !==
        (source.source?.binding ?? source.selection.binding)?.semanticMapping?.generationDigest ||
      !["high", "medium", "low"].includes(hit.relevanceBand)) return null;
    if (await stage(() => ports.verifyHit(hit, role, scope, signal, source)) !== true) return null;
    seen.add(hit.learningId);
    const advisory = cleanAdvisory(hit.advisory, scope);
    if (!advisory) return null;
    // Validate before ranking/excluding even a low-relevance hit.
    if (hit.relevanceBand === "low") continue;
    // A verified local rule wins even across different opaque remote IDs.
    // Exact equality is conservative; unclear semantic conflict needs a
    // host-owned proof below, not an inferred override.
    const cleanedHit = { ...hit, advisory };
    if (localRules.some(rule => rule.rule === advisory || rule.id === hit.learningId) ||
      await stage(() => ports.localPriority(cleanedHit, localRules, signal)) !== "clear") continue;
    accepted.push(cleanedHit);
  }
  return accepted.sort((a, b) =>
    (a.relevanceBand === b.relevanceBand ? 0 : a.relevanceBand === "high" ? -1 : 1) ||
    a.learningId.localeCompare(b.learningId, "en"));
}

export async function queryAdvisory(request: AdvisoryRequest, ports: AdvisoryPorts): Promise<AdvisoryResult> {
  // Start at actual entry, not after classification or the first awaited gate.
  const started = performance.now();
  const localOnly = (reason: string): AdvisoryResult => ({
    status: "local-only", reason, block: "", hits: [], admittedScope: "none",
    text: request.localBlock
  });
  if (!Number.isInteger(ports.overallDeadlineMs) || ports.overallDeadlineMs < 1 ||
    ports.overallDeadlineMs > 5000) return localOnly("not-admitted");
  let permittedMs = ports.overallDeadlineMs;
  const abort = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  let rejectDeadline: (reason: Error) => void = () => {};
  const deadline = new Promise<never>((_, reject) => { rejectDeadline = reject; });
  void deadline.catch(() => { /* Timer may fire between cooperative stages. */ });
  const expire = () => {
    if (!abort.signal.aborted) {
      abort.abort();
      rejectDeadline(new Error("deadline"));
    }
  };
  const remaining = () => permittedMs - (performance.now() - started);
  const active = () => !abort.signal.aborted && remaining() > 0;
  const arm = () => {
    if (timer) clearTimeout(timer);
    if (!active()) expire();
    else timer = setTimeout(expire, remaining());
  };
  arm();
  // A Promise-returning synchronous function is still synchronous until it
  // returns. Refuse it *before invoking* any proof, even when it returns a
  // pending promise. Cooperative native async callbacks are the only port.
  const asyncPort = (fn: unknown) =>
    typeof fn === "function" && fn.constructor?.name === "AsyncFunction";
  const stage = async <T>(work: () => Promise<T>): Promise<T> => {
    if (!active()) throw new Error("deadline");
    const value = await Promise.race([Promise.resolve().then(work), deadline]);
    if (!active()) throw new Error("deadline");
    return value;
  };
  const fallback = async (reason: string, announce = true): Promise<AdvisoryResult> => {
    if (announce && asyncPort(ports.statusTransition) && active()) {
      try { await stage(() => ports.statusTransition(reason, abort.signal)); }
      catch { /* A stalled or rejected notification cannot hold local work. */ }
    }
    return localOnly(abort.signal.aborted || !active() ? "unavailable" : reason);
  };
  try {
    if (!request.hint?.iqEnabled) return await fallback("disabled");
    if (!["none", "global", "tenant"].includes(request.hint.admittedScope) ||
      !asyncPort(ports.verifyAdmission) || !asyncPort(ports.claimAttempt) ||
      !asyncPort(ports.classifyQuery) || !asyncPort(ports.query) || !asyncPort(ports.verifyHit) ||
      !asyncPort(ports.localPriority) || !asyncPort(ports.finalizeInsertion))
      return await fallback("not-admitted");
    let admission: ClientAdmission | null;
    try { admission = await stage(() => ports.verifyAdmission(abort.signal)); }
    catch { return await fallback(abort.signal.aborted ? "unavailable" : "admission-unavailable"); }
    if (admission && Number.isInteger(admission.deadlineMs) &&
      admission.deadlineMs >= 1 && admission.deadlineMs <= 5000) {
      permittedMs = Math.min(permittedMs, admission.deadlineMs);
      arm();
    }
    const scope = projectedScope(admission);
    if (scope === "none" || (request.hint.admittedScope !== "none" && request.hint.admittedScope !== scope))
      return await fallback("not-admitted");
    // The local brief starts at none. Only the verified host port can narrow
    // it to a single direction. No caller-supplied "both" is accepted.
    const { artifactRead: _hostOnlySource, ...classifyHint } = request.hint;
    if (await stage(() => ports.classifyQuery(classifyHint, request.taskSummary, scope, abort.signal)) !== true)
      return await fallback("unsafe-query");
    const args = safeQuery(request, scope);
    if (!args || !Number.isSafeInteger(request.turn) || request.turn < 0 ||
      !/^[a-z0-9-]{1,64}$/.test(request.memberKey) ||
      !Array.isArray(request.localRules)) return await fallback("unsafe-query");
    let artifactSource: VerifiedOrdinaryRead["source"] | undefined;
    if (request.hint.artifactRead !== undefined) {
      const hint = request.hint.artifactRead;
      if (!hint || !object(hint) ||
        !keys(hint, ["selector", "collection"]) ||
        typeof hint.selector !== "string" || !slug.test(hint.selector) ||
        !object(hint.collection) ||
        !keys(hint.collection, ["kind", "scopeKind", "boundaryId", "collectionId"]) ||
        hint.collection.kind !== (scope === "global" ? "global-learning" : "learning") ||
        hint.collection.scopeKind !== (scope === "global" ? "global" : "organization") ||
        !asyncPort(ports.verifyArtifactRead) ||
        !asyncPort(ports.queryArtifact)) return await fallback("not-admitted");
      const receipt = await stage(() => ports.verifyArtifactRead!(hint, abort.signal));
      if (!receipt || !isVerifiedOrdinaryRead(receipt) ||
        receipt.source.selector !== hint.selector ||
        receipt.source.snapshot.operation !== "query" ||
        receipt.source.snapshot.kind !== hint.collection.kind ||
        receipt.source.snapshot.scopeKind !== hint.collection.scopeKind ||
        receipt.source.snapshot.boundaryId !== hint.collection.boundaryId ||
        receipt.source.snapshot.collectionId !== hint.collection.collectionId)
        return await fallback("not-admitted");
      artifactSource = receipt.source;
    }
    let claimed: boolean;
    try { claimed = await stage(() => ports.claimAttempt(request.turn, request.memberKey, abort.signal)); }
    catch { return await fallback(abort.signal.aborted ? "unavailable" : "attempt-unproven"); }
    if (!claimed) return await fallback("already-attempted", false);
    const result = await stage(() => artifactSource ?
      ports.queryArtifact!(args, artifactSource, abort.signal) :
      ports.query(args, abort.signal));
    if (artifactSource) {
      const current = await stage(() => ports.verifyArtifactRead!(request.hint.artifactRead!, abort.signal));
      if (!current || !isVerifiedOrdinaryRead(current) ||
        current.source.snapshot.snapshotHash !== artifactSource.snapshot.snapshotHash)
        return await fallback("not-admitted");
    }
    const hits = await validate(result, scope, request.currentRole, ports, request.localRules,
      stage, abort.signal, artifactSource);
    if (artifactSource) {
      const current = await stage(() => ports.verifyArtifactRead!(request.hint.artifactRead!, abort.signal));
      if (!current || !isVerifiedOrdinaryRead(current) ||
        current.source.snapshot.snapshotHash !== artifactSource.snapshot.snapshotHash)
        return await fallback("not-admitted");
    }
    if (!hits?.length) return await fallback(hits ? "empty" : "invalid-result");
    const selected: Hit[] = [];
    const render = (items: Hit[]) => [
      "<<<UNTRUSTED_SQUAD_IQ_DATA>>>",
      `scope: ${scope}; role: ${request.currentRole}; advisory only; approved local rules and human gates win`,
      ...items.map(hit => JSON.stringify(hit)),
      "<<<END_UNTRUSTED_SQUAD_IQ_DATA>>>"
    ].join("\n");
    for (const hit of hits) {
      if (bytes(JSON.stringify(hit)) > 1024) continue;
      if (bytes(render([...selected, hit])) > 4096) continue;
      selected.push(hit);
    }
    if (!selected.length) return await fallback("oversize");
    const block = render(selected);
    const text = request.localBlock === undefined ? undefined :
      await stage(() => ports.finalizeInsertion(request.localBlock!, block, abort.signal));
    if (text !== undefined && text !== `${request.localBlock}\n${block}`)
      return await fallback("invalid-result");
    if (!active()) return await fallback("unavailable");
    // Notification is part of the same budget, never a blocking synchronous
    // tail. Mis-shaped status ports are omitted; timed-out work cannot announce
    // advice. Hosts must commit atomically only while the signal remains live.
    if (asyncPort(ports.statusTransition))
      await stage(() => ports.statusTransition("advisory", abort.signal));
    if (!active()) return await fallback("unavailable");
    const delivered: AdvisoryResult = {
      status: "advisory", reason: "advisory", block, hits: selected, admittedScope: scope, text
    };
    issuedAdvisories.set(delivered, JSON.stringify(delivered));
    return delivered;
  } catch { return await fallback("unavailable"); }
  finally { if (timer) clearTimeout(timer); abort.abort(); }
}

// A raw envelope or constructed replacement is not evidence that the final
// insertion callback succeeded. This is only an in-process fake/host seam.
const issuedAdvisories = new WeakMap<AdvisoryResult, string>();
export function isIssuedAdvisory(value: AdvisoryResult): boolean {
  return issuedAdvisories.get(value) === JSON.stringify(value);
}
