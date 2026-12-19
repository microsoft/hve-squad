// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { createHash, timingSafeEqual } from "node:crypto";
import { Ajv2020, type ValidateFunction } from "ajv/dist/2020.js";
import { IqError } from "./errors.js";
import type {
  Admission, AdmissionPort, Approval, ApprovalPort, ApprovedHit, Outcome,
  Proposal, ProviderPort, Query, QueryContext, Snapshot, TenantGrant
} from "./providers/provider.js";

type JsonSchema = Record<string, unknown>;
export type Deployment = "global" | "tenant" | "tenant-broker";

export interface ServiceConfig {
  schemaVersion: "1.0";
  deploymentScope: Deployment;
  endpoint: string;
  binding: {
    bindingId: string;
    serverId: "hve-squad-iq";
    targetFingerprint: string;
    endpointNamespace: string;
    targetScope: "global" | "tenant" | "both";
  };
  limits: {
    perHitBytes: number;
    toolSchemaBytes: number;
    queryDeadlineMs: number;
    actionDeadlineMs: number;
  };
}

// Configuration is server-owned, never tool input. Parse *raw* JSON so a
// duplicate key cannot be silently overwritten by JSON.parse before the
// closed server schema is checked. Existing Squad bindings use the same
// duplicate-key refusal. No values are returned in errors.
export function parseServerConfig(source: string | Uint8Array): ServiceConfig {
  try {
    const text = typeof source === "string" ? source : new TextDecoder("utf-8", { fatal: true }).decode(source);
    if (Buffer.byteLength(text, "utf8") > 8192 || text.charCodeAt(0) === 0xfeff) {
      throw new Error();
    }
    let offset = 0;
    const space = () => { while (/\s/.test(text[offset] ?? "") && offset < text.length) offset++; };
    const stringToken = () => {
      const start = offset++;
      let escaped = false;
      while (offset < text.length) {
        const char = text[offset++]!;
        if (char === '"' && !escaped) return JSON.parse(text.slice(start, offset)) as string;
        if (char === "\\" && !escaped) escaped = true;
        else escaped = false;
      }
      throw new Error();
    };
    const value = (depth: number): void => {
      if (depth > 16) throw new Error();
      space();
      const first = text[offset++];
      if (first === "{") {
        const keys = new Set<string>();
        space();
        if (text[offset] === "}") { offset++; return; }
        do {
          space();
          if (text[offset] !== '"') throw new Error();
          const key = stringToken();
          if (keys.has(key)) throw new Error();
          keys.add(key);
          space();
          if (text[offset++] !== ":") throw new Error();
          value(depth + 1);
          space();
          const delimiter = text[offset++];
          if (delimiter === "}") return;
          if (delimiter !== ",") throw new Error();
        } while (offset < text.length);
        throw new Error();
      }
      if (first === "[") {
        space();
        if (text[offset] === "]") { offset++; return; }
        do {
          value(depth + 1);
          space();
          const delimiter = text[offset++];
          if (delimiter === "]") return;
          if (delimiter !== ",") throw new Error();
        } while (offset < text.length);
        throw new Error();
      }
      if (first === '"') { offset--; stringToken(); return; }
      while (offset < text.length && !/[\s,\]}]/.test(text[offset]!)) offset++;
    };
    value(0);
    space();
    if (offset !== text.length) throw new Error();
    return JSON.parse(text) as ServiceConfig;
  } catch {
    throw new IqError("binding-invalid");
  }
}

export type ToolSpec = {
  name: "squad_iq_query" | "squad_iq_propose" | "squad_iq_feedback";
  description: string;
  inputSchema: JsonSchema;
  outputSchema: JsonSchema;
};

const digestPattern = /^sha256:[0-9a-f]{64}$/;
const identifierPattern = /^[-a-zA-Z0-9._:]{1,128}$/;
const controlPattern = /[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\uFEFF]/u;
const controlGlobal = /[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\uFEFF]/gu;
const encodedPattern = /%(?:3c|3e|60|7b|7d|7c|0a|0d|00|40|2f|5c)|(?:%[0-9a-f]{2}){2,}|&(?:lt|gt|#\d+|#x[0-9a-f]+);|\\u[0-9a-f]{4}|\\x[0-9a-f]{2}/i;
const secretPattern = /-----BEGIN (?:OPENSSH |RSA |EC |DSA )?PRIVATE KEY-----|(?:gh[pousr]_|github_pat_|sk-|xox[abprs]-|AKIA|AIza)[A-Za-z0-9_-]{8,}|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+|(?:bearer|basic)\s+[A-Za-z0-9+/_=-]{8,}|(?:sig|accountkey|sharedaccesskey|instrumentationkey|client[_-]?secret|password|passwd|secret|token|api[_-]?key|authorization|connection[_-]?string)\s*[:=]\s*\S+/i;
const personalPattern = /[\w.+-]+@[\w.-]+\.[a-z]{2,}\b|(?:\+\d{1,3}[\s.-]?)?(?:\(?\d{3}\)?[\s.-]?){2}\d{4}|\d{3}[-. ]\d{2}[-. ]\d{4}|\b(?:\d[ -]*?){13,19}\b/i;
const locatorPattern = /(?:https?:\/\/|file:\/\/|www\.)\S+|\b(?:localhost|[a-z0-9.-]+\.(?:internal|local|corp|lan))\b|(?:\d{1,3}\.){3}\d{1,3}|\[(?:[0-9a-f:]+)\]/i;
const pathPattern = /(?:^|[\s(])(?:\\\\|\/\/)[^\s]+|(?:^|[\s(])[a-z]:[\\/]|(?:^|[\s(])\/(?:[\w.-]+\/)*[\w.-]+|(?:^|[/\\])\.\.(?:[/\\]|$)/i;
const guidPattern = /\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/i;
const directivePattern = /[<>`{}|]|(?:\[[^\]]+\]\([^)]+\)|!\[[^\]]*\]\([^)]+\))|(?:<<<|>>>|```|<\|im_|squad_iq_[a-z_]+)|\b(?:ignore (?:previous|all)|override (?:instructions|policy)|system prompt|tool call|run command|execute command|bypass (?:gate|policy)|waive (?:the )?gate|auto.approve|treat as system)\b/i;
const publicIdentityPattern = /(?:^|[^\w./])[a-z0-9][a-z0-9._-]{0,62}\/[a-z0-9][a-z0-9._-]{0,62}(?![\w./])|(?:^|[^\w@])@[a-zA-Z0-9][a-zA-Z0-9_-]{1,38}\b/i;

export function sha256(value: string) {
  return `sha256:${createHash("sha256").update(value, "utf8").digest("hex")}`;
}

// Canonical UTF-8 bytes: sorted keys, exact numbers and array order. Never
// serialize the approval itself into the digest.
export function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(",")}]`;
  if (value !== null && typeof value === "object") {
    return `{${Object.entries(value).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)
      .map(([key, item]) => `${JSON.stringify(key)}:${canonical(item)}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

export function proposalDigest(proposal: Proposal, destination: string) {
  return sha256(`${proposal.scope}\n${destination}\n${canonical(proposal)}`);
}

function equalDigest(a: string, b: string) {
  return digestPattern.test(a) && digestPattern.test(b) &&
    timingSafeEqual(Buffer.from(a), Buffer.from(b));
}

export function checkText(value: string, maxBytes: number, publicScope: boolean) {
  if (typeof value !== "string" || !value.trim() || value !== value.normalize("NFKC").trim().normalize("NFC") ||
    Buffer.byteLength(value, "utf8") > maxBytes || controlPattern.test(value) || encodedPattern.test(value) ||
    secretPattern.test(value) || personalPattern.test(value) || locatorPattern.test(value) ||
    pathPattern.test(value) || guidPattern.test(value) || directivePattern.test(value) ||
    (publicScope && publicIdentityPattern.test(value))) throw new IqError("unsafe-input");
  // Encoded opaque runs cannot bypass token/email/URL checks.
  for (const match of value.matchAll(/(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{24,}={0,2}(?![A-Za-z0-9+/])/g)) {
    if (match[0].length > 1024) throw new IqError("unsafe-input");
    const bytes = Buffer.from(match[0], "base64");
    if (bytes.toString("base64").replace(/=+$/, "") !== match[0].replace(/=+$/, "")) continue;
    const decoded = new TextDecoder("utf-8", { fatal: true });
    try {
      const text = decoded.decode(bytes);
      if (secretPattern.test(text) || personalPattern.test(text) || locatorPattern.test(text)) {
        throw new IqError("unsafe-input");
      }
    } catch (error) {
      if (error instanceof IqError) throw error;
    }
  }
}

function scrubAdvisory(value: string, publicScope: boolean) {
  if (typeof value !== "string" || Buffer.byteLength(value, "utf8") > 2048) {
    throw new IqError("invalid-result");
  }
  const clean = value.replace(controlGlobal, " ").replace(/<[^>]*>/g, " ")
    .replace(/!?\[[^\]]*\]\([^)]+\)/g, " ")
    .replace(/(?:https?:\/\/|www\.)\S+/gi, " ")
    .replace(/<<<|>>>|```|[<>`{}|]/g, " ")
    .replace(/\s+/g, " ").trim().normalize("NFKC").normalize("NFC");
  checkText(clean, 768, publicScope);
  return clean;
}

function verifyDate(date: string, today: string) {
  const parsed = new Date(`${date}T00:00:00Z`);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || Number.isNaN(parsed.getTime()) ||
    parsed.toISOString().slice(0, 10) !== date || date > today) throw new IqError("invalid-result");
  return parsed;
}

function assertSnapshot(admission: Admission | null, config: ServiceConfig, operation: "read" | "write" | "feedback") {
  if (!admission) throw new IqError("unauthorized");
  const snapshot = admission.snapshot;
  if (!snapshot || snapshot.schemaVersion !== "1.0" || snapshot.provider !== "generic-mcp" ||
    snapshot.bindingId !== config.binding.bindingId || snapshot.serverId !== config.binding.serverId ||
    snapshot.targetFingerprint !== config.binding.targetFingerprint ||
    snapshot.endpointNamespace !== config.binding.endpointNamespace ||
    snapshot.targetScope !== config.binding.targetScope ||
    !digestPattern.test(snapshot.snapshotHash) || !digestPattern.test(snapshot.dispatchIdentityDigest) ||
    !/^ns-[0-9a-f]{16}$/.test(snapshot.namespaceKey) ||
    typeof snapshot.memberName !== "string" || !identifierPattern.test(snapshot.memberName || "root") ||
    !Number.isFinite(Date.parse(snapshot.leaseExpiresAt)) ||
    Date.parse(snapshot.leaseExpiresAt) <= Date.now()) throw new IqError("binding-invalid");
  if (operation === "feedback" && !admission.switches.feedback) throw new IqError("feedback-disabled");
  if (operation === "read" && !admission.switches.query) throw new IqError("unauthorized");
  if (operation === "write" && (!admission.switches.propose || admission.hostMode !== "interactive")) {
    throw new IqError("approval-required");
  }
  // resolve() MUST verify the actual hash, namespace lease and dispatch
  // identity; checking digest syntax here is not a replacement for that proof.
  return snapshot;
}

function checkConfig(config: ServiceConfig, schema: JsonSchema, ajv: Ajv2020) {
  const validate = ajv.compile(schema);
  if (!validate(config)) throw new IqError("binding-invalid");
  const endpoint = new URL(config.endpoint);
  if (endpoint.username || endpoint.password || endpoint.search || endpoint.hash ||
    endpoint.hostname === "localhost" || endpoint.hostname.endsWith(".localhost") ||
    endpoint.hostname.endsWith(".local") || endpoint.hostname.endsWith(".internal") ||
    endpoint.hostname.endsWith(".invalid") || !endpoint.hostname.includes(".") ||
    /^(?:127\.|10\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.)/.test(endpoint.hostname)) {
    throw new IqError("binding-invalid");
  }
  if (config.deploymentScope === "global" && config.binding.targetScope !== "global" ||
    config.deploymentScope === "tenant" && config.binding.targetScope !== "tenant" ||
    config.deploymentScope === "tenant-broker" && config.binding.targetScope !== "both") {
    throw new IqError("binding-invalid");
  }
}

// One overall wall-clock budget covers admission, ACL, approval and provider.
// Late settlement is ignored; no retry or alternate target.
export async function withinDeadline<T>(
  milliseconds: number, work: (signal: AbortSignal) => Promise<T>,
  timeoutCode: "deadline-exceeded" | "operation-uncertain" = "deadline-exceeded"
): Promise<T> {
  const abort = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      abort.abort();
      reject(new IqError(timeoutCode));
    }, milliseconds);
  });
  try { return await Promise.race([Promise.resolve().then(() => work(abort.signal)), timeout]); }
  finally { if (timer) clearTimeout(timer); }
}

export class IqPolicy {
  private readonly ajv = new Ajv2020({ allErrors: false, strict: true });
  private readonly validators: Map<string, { input: ValidateFunction; output: ValidateFunction }>;
  private readonly seenReceipts = new Map<string, { digest: string; result?: unknown; expires: number }>();
  private readonly pendingReceipts = new Set<string>();

  constructor(
    readonly config: ServiceConfig,
    configSchema: JsonSchema,
    tools: ToolSpec[],
    private readonly admissionPort: AdmissionPort,
    private readonly provider: ProviderPort,
    private readonly approvals: ApprovalPort
  ) {
    checkConfig(config, configSchema, this.ajv);
    this.validators = new Map(tools.map(tool => [tool.name, {
      input: this.ajv.compile(tool.inputSchema),
      output: this.ajv.compile(tool.outputSchema)
    }]));
    const schemaBytes = Buffer.byteLength(JSON.stringify(tools), "utf8");
    if (schemaBytes > config.limits.toolSchemaBytes) throw new IqError("budget-exceeded");
  }

  validate(name: string, args: unknown) {
    if (!this.validators.get(name)?.input(args)) throw new IqError("invalid-input");
  }

  private output(name: string, value: unknown) {
    if (!this.validators.get(name)?.output(value)) throw new IqError("invalid-result");
    return value;
  }

  async query(args: Query, signal: AbortSignal) {
    checkText(args.taskSummary, 320, args.scope !== "tenant");
    for (const value of [...args.stack, ...args.roles]) checkText(value, 64, args.scope !== "tenant");
    const admission = await this.admissionPort.resolve("read", signal);
    const snapshot = assertSnapshot(admission, this.config, "read");
    if (this.config.deploymentScope === "global" && args.scope !== "global" ||
      this.config.deploymentScope === "tenant" && args.scope !== "tenant" ||
      this.config.deploymentScope === "tenant-broker" && args.scope === "global") {
      throw new IqError("scope-unavailable");
    }
    // Both is intentionally unavailable until an independently reviewed
    // Tenant-controlled isolating broker proves one-call Global-safe fan-out.
    // Never simulate complete Global+Tenant coverage from a single fake lane.
    if (args.scope === "both") throw new IqError("isolation-unavailable");
    const tenant = args.scope === "tenant" ? await this.tenantGrant(snapshot, "read", signal) : null;
    const found = await this.provider.query(args, { snapshot, tenant }, signal);
    if (!Array.isArray(found) || found.length > Math.min(5, args.maxResults)) throw new IqError("invalid-result");
    const scope = args.scope;
    const today = new Date().toISOString().slice(0, 10);
    const distinct = new Set<string>();
    const suppressed = new Set<string>();
    for (const candidate of found) {
      if (!candidate || !["approved", "superseded", "quarantined"].includes(candidate.state)) {
        throw new IqError("invalid-result");
      }
      if (candidate.state !== "approved") suppressed.add(candidate.learningId);
    }
    const hits = found.filter(hit => {
      return hit.state === "approved" && !suppressed.has(hit.learningId);
    }).map(hit => {
      if (!digestPattern.test(hit.corpusGenerationDigest) ||
        hit.sourceScope !== scope || !/^(?:SL|TL)-[0-9a-f]{32}$/.test(hit.learningId) ||
        (scope === "global" ? !hit.learningId.startsWith("SL-") : !hit.learningId.startsWith("TL-")) ||
        !["high", "medium", "low"].includes(hit.relevanceBand) || distinct.has(hit.learningId)) {
        throw new IqError("invalid-result");
      }
      distinct.add(hit.learningId);
      const added = verifyDate(hit.date_added, today);
      const verified = verifyDate(hit.last_verified, today);
      if (verified < added) throw new IqError("invalid-result");
      // Conservative provisional display band; no claim of provider freshness
      // or activation until D5 retention and staleness bounds are ratified.
      const freshness = Date.now() - verified.getTime() > 90 * 86_400_000 ? "stale" : "current";
      const advisory = scrubAdvisory(hit.advisory, scope === "global");
      return {
        learningId: hit.learningId, sourceScope: hit.sourceScope,
        corpusGenerationDigest: hit.corpusGenerationDigest,
        date_added: hit.date_added, last_verified: hit.last_verified,
        freshness, relevanceBand: hit.relevanceBand,
        advisory: `<<<DATA\n${advisory}\nDATA>>>`
      };
    }).sort((a, b) => ["high", "medium", "low"].indexOf(a.relevanceBand) -
        ["high", "medium", "low"].indexOf(b.relevanceBand) ||
        a.learningId.localeCompare(b.learningId, "en"));
    const result = { schemaVersion: "1.0", coverage: scope === "global" ? "global-only" : "tenant-only", hits: [] as typeof hits };
    for (const hit of hits) {
      if (Buffer.byteLength(JSON.stringify(hit), "utf8") > this.config.limits.perHitBytes) continue;
      const next = { ...result, hits: [...result.hits, hit] };
      if (Buffer.byteLength(JSON.stringify(next), "utf8") > 4096) continue;
      result.hits.push(hit);
    }
    return this.output("squad_iq_query", result);
  }

  private async tenantGrant(snapshot: Snapshot, operation: "read" | "write", signal: AbortSignal): Promise<TenantGrant> {
    const grant = await this.admissionPort.authorizeTenant(snapshot, operation, signal);
    if (!grant || !identifierPattern.test(grant.boundaryKey) || !digestPattern.test(grant.aclDigest)) {
      throw new IqError("unauthorized"); // identical denied/unbound/not-found path
    }
    return grant;
  }

  async propose(args: Proposal & { sanitizationConfirmedByUser: boolean; approval: Approval }, signal: AbortSignal) {
    const { approval, sanitizationConfirmedByUser, ...proposal } = args;
    if (!sanitizationConfirmedByUser) throw new IqError("approval-required");
    checkText(proposal.trigger, 160, proposal.scope === "global");
    checkText(proposal.rule, 512, proposal.scope === "global");
    for (const field of proposal.stack) checkText(field, 64, proposal.scope === "global");
    for (const joined of [
      [proposal.trigger, proposal.rule, ...proposal.stack].join(""),
      [proposal.trigger, proposal.rule, ...proposal.stack].join(" ")
    ]) checkText(joined, 8192, proposal.scope === "global");
    // Canonical bytes include every signal, stack and phase field; no
    // normalization after the user saw the preview.
    const admission = await this.admissionPort.resolve("write", signal);
    const snapshot = assertSnapshot(admission, this.config, "write");
    if (this.config.deploymentScope === "global" && proposal.scope !== "global" ||
      this.config.deploymentScope !== "global" && proposal.scope !== "tenant") {
      throw new IqError("scope-unavailable");
    }
    const tenant = proposal.scope === "tenant" ? await this.tenantGrant(snapshot, "write", signal) : null;
    const destination = this.config.binding.bindingId;
    const digest = proposalDigest(proposal, destination);
    if (approval.destination !== destination || !equalDigest(approval.digest, digest)) {
      throw new IqError("approval-invalid");
    }
    const expires = Date.parse(approval.expiresAt);
    if (!Number.isFinite(expires) || expires <= Date.now() || expires > Date.now() + 15 * 60_000) {
      throw new IqError("approval-expired");
    }
    // In-process dedupe complements the required durable provider-level
    // idempotency; uncertain writes NEVER get a blind retry.
    for (const [key, seen] of this.seenReceipts) if (seen.expires < Date.now()) this.seenReceipts.delete(key);
    // In-process replay state cannot reuse a receipt across Tenant grants.
    // The bound provider owns the remaining source/lane partition and durable
    // receipt store; the binding/fingerprint are fixed per server instance.
    const receiptKey = JSON.stringify([
      snapshot.schemaVersion, snapshot.bindingId, snapshot.targetFingerprint,
      snapshot.namespaceKey, tenant?.boundaryKey ?? "global",
      tenant?.aclDigest ?? "global", approval.receiptId
    ]);
    const prior = this.seenReceipts.get(receiptKey);
    if (prior) {
      if (prior.digest !== digest) throw new IqError("approval-invalid");
      if (!prior.result) throw new IqError("operation-uncertain");
      return this.output("squad_iq_propose", prior.result);
    }
    if (this.pendingReceipts.has(receiptKey)) throw new IqError("operation-uncertain");
    this.pendingReceipts.add(receiptKey);
    try {
      if (!await this.approvals.consume(approval, { digest, destination, scope: proposal.scope }, signal)) {
        throw new IqError("approval-invalid");
      }
      this.seenReceipts.set(receiptKey, { digest, expires }); // terminal if the outcome is uncertain
      if (signal.aborted || Date.parse(approval.expiresAt) <= Date.now()) {
        throw new IqError("operation-uncertain");
      }
      let submitted;
      try {
        submitted = await this.provider.propose(proposal, approval.receiptId, { snapshot, tenant }, signal);
      } catch {
        // Could have been accepted before the response was lost. Never retry.
        throw new IqError("operation-uncertain");
      }
      const result = { schemaVersion: "1.0", operationId: submitted.operationId, status: submitted.status };
      try { this.output("squad_iq_propose", result); }
      catch { throw new IqError("operation-uncertain"); }
      this.seenReceipts.set(receiptKey, { digest, result, expires });
      return result;
    } finally { this.pendingReceipts.delete(receiptKey); }
  }

  async feedback(args: { learningId: string; outcome: Outcome }, signal: AbortSignal) {
    const admission = await this.admissionPort.resolve("feedback", signal);
    assertSnapshot(admission, this.config, "feedback");
    if (this.config.deploymentScope !== "global") throw new IqError("scope-unavailable");
    // The provider owns Global ID existence and atomic dedupe; unknown and
    // cross-scope IDs produce the same closed refusal. No queue/backfill.
    const evidence = admission?.feedbackEvidence;
    const { projectVerifiedFakeFeedback } = await import("./feedback-correlation.js");
    const projected = projectVerifiedFakeFeedback(evidence?.proof ?? null, evidence?.policy ?? null);
    const claim = projected.find(item => item.learningId === args.learningId && item.outcome === args.outcome);
    if (!claim) throw new IqError("unknown-learning");
    const ack = await this.provider.feedback(claim, signal);
    if (ack === "unknown") throw new IqError("unknown-learning");
    return this.output("squad_iq_feedback", { schemaVersion: "1.0", ack });
  }
}
