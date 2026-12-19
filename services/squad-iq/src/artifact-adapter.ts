// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// This module has no provider transport or credential lookup. A profile is a
// descriptor, never a URL, executable, SDK, MCP fallback, or authority.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { Ajv2020 } from "ajv/dist/2020.js";
import {
  canonicalDigest, type ArtifactOperation, type ArtifactSnapshot
} from "./artifact-contract.js";

type ProfileId = ArtifactSnapshot["profileId"];
export type AdapterErrorCode = "unsupported-capability" | "denied" | "timeout" |
  "cancelled" | "identity-drift" | "revision-conflict" | "invalid-request" | "not-found";
export type AdapterFailure = Readonly<{ ok: false; code: AdapterErrorCode }>;
export type AdapterProvenance = Readonly<{
  snapshotHash: string; targetFingerprint: string; principalDigest: string;
  aclRevision: string; policyRevision: string; collectionId: string;
  contentDigest?: string; revision?: number; generationDigest?: string;
}>;
export type AdapterSuccess =
  | Readonly<{ ok: true; type: "capability"; capabilities: readonly ArtifactOperation[];
      state: "fake-only" | "configured-not-verified"; provenance: AdapterProvenance }>
  | Readonly<{ ok: true; type: "read"; recordId: string; bytes: Uint8Array;
      provenance: AdapterProvenance }>
  | Readonly<{ ok: true; type: "query"; recordIds: readonly string[];
      provenance: AdapterProvenance }>
  | Readonly<{ ok: true; type: "write"; recordId: string; provenance: AdapterProvenance }>
  | Readonly<{ ok: true; type: "propose"; receiptId: string; state: "pending";
      provenance: AdapterProvenance }>
  | Readonly<{ ok: true; type: "status"; receiptId: string; state: "pending" | "unknown";
      provenance: AdapterProvenance }>;
export type AdapterResult = AdapterSuccess | AdapterFailure;
export type AdapterRequest =
  | Readonly<{ type: "capability" }>
  | Readonly<{ type: "read"; recordId: string; maxBytes: number }>
  | Readonly<{ type: "query"; term: string; maxRecords: number; generationDigest: string }>
  | Readonly<{ type: "write"; recordId: string; bytes: Uint8Array; expectedRevision: number }>
  | Readonly<{ type: "propose"; candidateDigest: string; approvalDigest: string }>
  | Readonly<{ type: "status"; receiptId: string }>;
export type VerifiedAdapterPrincipal = Readonly<{
  verified: true; principalDigest: string; aclRevision: string; policyRevision: string;
}>;
export type AdapterAdmission = Readonly<{
  snapshot: Readonly<ArtifactSnapshot>; principal: VerifiedAdapterPrincipal;
  allowedOperations: readonly ArtifactOperation[];
  // A separately prepared fake semantic index and moderator are explicit grants.
  semanticIndex?: Readonly<{ generationDigest: string; sourceCollectionId: string }>;
  moderator?: true;
  currentSnapshotHash: string;
}>;
export type AdapterInvocation = Readonly<{
  admission: AdapterAdmission; request: AdapterRequest; deadlineEpochMs: number;
  signal: AbortSignal;
}>;
export interface ArtifactAdapterPort {
  invoke(input: AdapterInvocation): Promise<AdapterResult>;
}
type Descriptor = Readonly<{ version: "1.0"; state: "profile-only";
  potentialOperations: readonly ArtifactOperation[]; prerequisites: Readonly<Record<string, "required-unverified">> }>;
type Catalog = Readonly<{ schemaVersion: "1.0"; profiles: Readonly<Record<ProfileId, Descriptor>> }>;
const profileIds = ["fake-artifact", "sharepoint-library", "azure-blob",
  "github-repository", "foundry-iq"] as const;
const digest = /^sha256:[0-9a-f]{64}$/;
const recordId = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const failure = (code: AdapterErrorCode): AdapterFailure => ({ ok: false, code });
export function readAdapterProfiles(): Catalog {
  const here = dirname(fileURLToPath(import.meta.url));
  const bases = ["../../../squad-src/.github/skills/squad/contracts",
    "../../../../squad-src/.github/skills/squad/contracts"];
  for (const base of bases) {
    try {
      const location = resolve(here, base);
      const schema = JSON.parse(readFileSync(resolve(location,
        "artifact-adapter-profiles.v1.schema.json"), "utf8")) as object;
      const data = JSON.parse(readFileSync(resolve(location,
        "artifact-adapter-profiles.v1.json"), "utf8")) as unknown;
      const validate = new Ajv2020({ strict: true }).compile(schema);
      if (!validate(data) || typeof data !== "object" || data === null ||
        !("profiles" in data)) throw new Error("profile-catalog-invalid");
      const catalog = data as Catalog;
      if (Object.keys(catalog.profiles).sort().join() !== [...profileIds].sort().join()) {
        throw new Error("profile-catalog-invalid");
      }
      return catalog;
    } catch (error) {
      if (error instanceof Error && error.message === "profile-catalog-invalid") throw error;
      if (base === bases[bases.length - 1]) throw new Error("profile-catalog-unavailable");
    }
  }
  throw new Error("profile-catalog-unavailable");
}

function provenance(snapshot: ArtifactSnapshot, extra: Partial<AdapterProvenance> = {}): AdapterProvenance {
  return {
    snapshotHash: snapshot.snapshotHash, targetFingerprint: snapshot.targetFingerprint,
    principalDigest: snapshot.principalDigest, aclRevision: snapshot.aclRevision,
    policyRevision: snapshot.policyRevision, collectionId: snapshot.collectionId, ...extra
  };
}
function requestOperation(type: AdapterRequest["type"]): ArtifactOperation {
  return type === "status" ? "propose" : type;
}
function withinBounds(request: AdapterRequest): boolean {
  switch (request.type) {
    case "capability": return true;
    case "read": return recordId.test(request.recordId) && request.recordId.length <= 64 &&
      Number.isInteger(request.maxBytes) && request.maxBytes >= 1 && request.maxBytes <= 16384;
    case "query": return request.term.length >= 1 && Buffer.byteLength(request.term, "utf8") <= 1024 &&
      !/[\x00-\x1f\x7f-\x9f]/.test(request.term) &&
      Number.isInteger(request.maxRecords) && request.maxRecords >= 1 &&
      request.maxRecords <= 10 && digest.test(request.generationDigest);
    case "write": return recordId.test(request.recordId) && request.recordId.length <= 64 &&
      request.bytes instanceof Uint8Array && request.bytes.length >= 1 &&
      request.bytes.length <= 16384 && Number.isInteger(request.expectedRevision) &&
      request.expectedRevision >= 0 && request.expectedRevision <= 2147483647;
    case "propose": return digest.test(request.candidateDigest) && digest.test(request.approvalDigest);
    case "status": return recordId.test(request.receiptId) && request.receiptId.length <= 64;
  }
}
// No registry, endpoint, or authRef string can construct an external adapter.
export function createInertArtifactAdapter(mode: "success" | "noop" | "unsupported" |
  "denied" | "timeout" | "drift" = "success"): ArtifactAdapterPort {
  const records = new Map<string, { collectionKey: string; recordId: string;
    bytes: Uint8Array; revision: number }>();
  const receipts = new Set<string>();
  const catalog = readAdapterProfiles();
  return {
    async invoke(input): Promise<AdapterResult> {
      if (!input || !input.admission || !input.request || !input.signal ||
        !input.admission.snapshot || !input.admission.principal) return failure("invalid-request");
      try {
      const { admission, request, deadlineEpochMs, signal } = input;
      if (signal.aborted) return failure("cancelled");
      if (!Number.isSafeInteger(deadlineEpochMs) || Date.now() >= deadlineEpochMs ||
        deadlineEpochMs - Date.now() > 5000 ||
        mode === "timeout") return failure("timeout");
      const snapshot = admission.snapshot;
      if (!Object.isFrozen(snapshot) || !Object.isFrozen(admission.principal) ||
        snapshot.operationVersion !== "1.0" ||
        !digest.test(snapshot.snapshotHash) ||
        snapshot.snapshotHash !== canonicalDigest((({ snapshotHash: _unused, ...fields }) => fields)(snapshot)) ||
        snapshot.snapshotHash !== admission.currentSnapshotHash || mode === "drift" ||
        snapshot.principalDigest !== admission.principal.principalDigest ||
        snapshot.aclRevision !== admission.principal.aclRevision ||
        snapshot.policyRevision !== admission.principal.policyRevision ||
        admission.principal.verified !== true) return failure("identity-drift");
      if (!withinBounds(request)) return failure("invalid-request");
      const profile = catalog.profiles[snapshot.profileId];
      if (!profile || profile.version !== snapshot.profileVersion ||
        !profile.potentialOperations.includes(requestOperation(request.type))) {
        return failure("unsupported-capability");
      }
      if (request.type === "capability") {
        if (snapshot.operation !== "capability" ||
          !admission.allowedOperations.includes("capability")) return failure("denied");
        return { ok: true, type: "capability", capabilities: snapshot.profileId === "fake-artifact" ?
          [...admission.allowedOperations].filter(op => profile.potentialOperations.includes(op)) : [],
          state: snapshot.profileId === "fake-artifact" ? "fake-only" : "configured-not-verified",
          provenance: provenance(snapshot) };
      }
      // Shipped live profiles are descriptors only; no provider can be reached.
      if (snapshot.profileId !== "fake-artifact" || mode === "unsupported") {
        return failure("unsupported-capability");
      }
      const operation = requestOperation(request.type);
      if (snapshot.operation !== operation || !admission.allowedOperations.includes(operation) ||
        mode === "denied" || snapshot.kind === "project-history" ||
        snapshot.kind === "global-learning" && operation === "write") return failure("denied");
      if (signal.aborted) return failure("cancelled");
      if (Date.now() >= deadlineEpochMs) return failure("timeout");
      // Canonical identity is stable across separately admitted readers and
      // turns. The snapshot, principal, ACL, policy and lease above remain
      // invocation-specific admission; they never partition approved bytes.
      const collectionKey = canonicalDigest({ kind: snapshot.kind, scopeKind: snapshot.scopeKind,
        boundaryId: snapshot.boundaryId, collectionId: snapshot.collectionId });
      const key = (id: string) => canonicalDigest({ collectionKey, recordId: id,
        recordSchema: "squad-learning.v1" });
      if (request.type === "query") {
        if (!admission.semanticIndex ||
          request.generationDigest !== admission.semanticIndex.generationDigest ||
          admission.semanticIndex.sourceCollectionId !== snapshot.collectionId) return failure("denied");
        return { ok: true, type: "query", recordIds: mode === "noop" ? [] :
          [...records.values()].filter(item => item.collectionKey === collectionKey)
            .map(item => item.recordId).sort().slice(0, request.maxRecords),
          provenance: provenance(snapshot, { generationDigest: request.generationDigest }) };
      }
      if (request.type === "read") {
        const found = records.get(key(request.recordId));
        if (!found || mode === "noop") return failure("not-found");
        if (found.bytes.length > request.maxBytes) return failure("invalid-request");
        return { ok: true, type: "read", recordId: request.recordId,
          bytes: new Uint8Array(found.bytes), provenance: provenance(snapshot, {
            revision: found.revision, contentDigest: canonicalBytesDigest(found.bytes)
          }) };
      }
      if (request.type === "write") {
        const previous = records.get(key(request.recordId));
        if ((previous?.revision ?? 0) !== request.expectedRevision ||
          request.expectedRevision === 2147483647) return failure("revision-conflict");
        if (mode === "noop") return failure("denied");
        const revision = request.expectedRevision + 1;
        records.set(key(request.recordId), {
          collectionKey, recordId: request.recordId, bytes: new Uint8Array(request.bytes), revision
        });
        return { ok: true, type: "write", recordId: request.recordId,
          provenance: provenance(snapshot, { revision, contentDigest: canonicalBytesDigest(request.bytes) }) };
      }
      if (!admission.moderator) return failure("denied");
      if (request.type === "propose") {
        if (mode === "noop") return failure("denied");
        const receiptId = `fake-${request.candidateDigest.slice(7, 23)}`;
        if (receipts.has(`${snapshot.snapshotHash}:${receiptId}`)) return failure("denied");
        receipts.add(`${snapshot.snapshotHash}:${receiptId}`);
        return { ok: true, type: "propose", receiptId, state: "pending", provenance: provenance(snapshot) };
      }
      return { ok: true, type: "status", receiptId: request.receiptId,
        state: receipts.has(`${snapshot.snapshotHash}:${request.receiptId}`) ? "pending" : "unknown",
        provenance: provenance(snapshot) };
      } catch {
        return failure("invalid-request");
      }
    }
  };
}
function canonicalBytesDigest(bytes: Uint8Array): string {
  return `sha256:${createHash("sha256").update(bytes).digest("hex")}`;
}
