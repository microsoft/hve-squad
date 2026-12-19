// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { canonicalDigest, type ArtifactOperation, type ArtifactSnapshot } from "../src/artifact-contract.js";
import {
  createInertArtifactAdapter, readAdapterProfiles, type AdapterAdmission,
  type AdapterRequest
} from "../src/artifact-adapter.js";

const hash = (letter: string) => `sha256:${letter.repeat(64)}`;
function admission(operation: ArtifactOperation = "read",
  profileId: ArtifactSnapshot["profileId"] = "fake-artifact",
  allowedOperations: ArtifactOperation[] = [operation]): AdapterAdmission {
  const core = {
    connectionBindingId: "fake-a", routeScope: "workspace", bindingScope: "workspace",
    routeDigest: hash("a"), profileId, profileVersion: "1.0", operationVersion: "1.0",
    targetFingerprint: hash("b"), audience: "tenant-a", namespaceKey: "ns-aaaaaaaaaaaaaaaa",
    kind: "learning", scopeKind: "organization", boundaryId: "tenant-a",
    collectionId: "alpha", operation, principalDigest: hash("c"),
    aclRevision: "acl-one", policyRevision: "policy-one",
    dispatchIdentityDigest: hash("d")
  } as const;
  const snapshot = Object.freeze({ ...core, snapshotHash: canonicalDigest(core) });
  return {
    snapshot, currentSnapshotHash: snapshot.snapshotHash,
    principal: Object.freeze({ verified: true, principalDigest: hash("c"),
      aclRevision: "acl-one", policyRevision: "policy-one" }),
    allowedOperations
  };
}
const controller = new AbortController();
const invoke = (adapter: ReturnType<typeof createInertArtifactAdapter>,
  auth: AdapterAdmission, request: AdapterRequest, signal = controller.signal) =>
  adapter.invoke({ admission: auth, request, signal, deadlineEpochMs: Date.now() + 5000 });
const bytes = new TextEncoder().encode("approved fixture");

test("the only shipped profile IDs, versions and prerequisite fields are closed and unverified", () => {
  const { profiles, schemaVersion } = readAdapterProfiles();
  assert.equal(schemaVersion, "1.0");
  assert.deepEqual(Object.keys(profiles).sort(), ["azure-blob", "fake-artifact",
    "foundry-iq", "github-repository", "sharepoint-library"]);
  for (const profile of Object.values(profiles)) {
    assert.equal(profile.version, "1.0");
    assert.equal(profile.state, "profile-only");
    assert.ok(Object.values(profile.prerequisites).every(value => value === "required-unverified"));
  }
  assert.ok(!profiles["azure-blob"].potentialOperations.includes("query"));
  assert.ok(!profiles["sharepoint-library"].potentialOperations.includes("query"));
  assert.ok(!profiles["github-repository"].potentialOperations.includes("query"));
  assert.deepEqual(profiles["foundry-iq"].potentialOperations, ["capability", "query"]);
});

test("fake adapter uses bounded conditional canonical bytes; read never becomes write", async () => {
  const adapter = createInertArtifactAdapter();
  const writer = admission("write");
  assert.deepEqual(await invoke(adapter, admission("read"), { type: "capability" }),
    { ok: false, code: "denied" });
  const write: AdapterRequest = { type: "write", recordId: "one", bytes, expectedRevision: 0 };
  assert.deepEqual(await invoke(adapter, admission("read"), write), { ok: false, code: "denied" });
  const result = await invoke(adapter, writer, write);
  assert.equal(result.ok && result.type, "write");
  if (result.ok && result.type === "write") {
    assert.equal(result.provenance.revision, 1);
    assert.equal(result.provenance.contentDigest, hashBytes(bytes));
  }
  assert.deepEqual(await invoke(adapter, writer, write), { ok: false, code: "revision-conflict" });
  const read = await invoke(adapter, admission("read"), { type: "read", recordId: "one", maxBytes: 32 });
  assert.equal(read.ok && read.type, "read");
  if (read.ok && read.type === "read") {
    assert.equal(new TextDecoder().decode(read.bytes), "approved fixture");
    assert.equal(read.provenance.principalDigest, hash("c"));
  }
  assert.deepEqual(await invoke(adapter, admission("read"),
    { type: "read", recordId: "one", maxBytes: 1 }), { ok: false, code: "invalid-request" });
});
test("a distinct authorized reader reaches canonical bytes only after its own snapshot and ACL checks", async () => {
  const adapter = createInertArtifactAdapter();
  const writer = admission("write");
  assert.equal((await invoke(adapter, writer,
    { type: "write", recordId: "shared", bytes, expectedRevision: 0 })).ok, true);
  const earlier = admission("read");
  const fields = { ...earlier.snapshot, principalDigest: hash("f"), aclRevision: "acl-two",
    dispatchIdentityDigest: hash("e"), namespaceKey: "ns-bbbbbbbbbbbbbbbb" };
  const { snapshotHash: _unused, ...core } = fields;
  const readerSnapshot = Object.freeze({ ...core, snapshotHash: canonicalDigest(core) });
  const reader = { ...earlier, snapshot: readerSnapshot, currentSnapshotHash: readerSnapshot.snapshotHash,
    principal: Object.freeze({ verified: true as const, principalDigest: hash("f"),
      aclRevision: "acl-two", policyRevision: "policy-one" }) };
  assert.deepEqual(await invoke(adapter, { ...reader, principal: earlier.principal },
    { type: "read", recordId: "shared", maxBytes: 32 }), { ok: false, code: "identity-drift" });
  assert.deepEqual(await invoke(adapter, { ...reader, currentSnapshotHash: earlier.snapshot.snapshotHash },
    { type: "read", recordId: "shared", maxBytes: 32 }), { ok: false, code: "identity-drift" });
  const read = await invoke(adapter, reader, { type: "read", recordId: "shared", maxBytes: 32 });
  assert.equal(read.ok && read.type, "read");
  if (read.ok && read.type === "read") {
    assert.equal(new TextDecoder().decode(read.bytes), "approved fixture");
    assert.equal(read.provenance.principalDigest, hash("f"));
    assert.equal(read.provenance.revision, 1);
  }
  const otherCollection = { ...readerSnapshot, collectionId: "beta" };
  const { snapshotHash: _hash, ...otherCore } = otherCollection;
  const other = Object.freeze({ ...otherCore, snapshotHash: canonicalDigest(otherCore) });
  assert.deepEqual(await invoke(adapter, { ...reader, snapshot: other, currentSnapshotHash: other.snapshotHash },
    { type: "read", recordId: "shared", maxBytes: 32 }), { ok: false, code: "not-found" });
});
function hashBytes(value: Uint8Array): string {
  return `sha256:${createHash("sha256").update(value).digest("hex")}`;
}

test("raw storage is not semantic query; even fake query needs separate prepared index and generation", async () => {
  const adapter = createInertArtifactAdapter();
  const query: AdapterRequest = { type: "query", term: "alpha", maxRecords: 3, generationDigest: hash("e") };
  for (const profile of ["azure-blob", "github-repository", "sharepoint-library"] as const) {
    assert.deepEqual(await invoke(adapter, admission("query", profile), query),
      { ok: false, code: "unsupported-capability" });
  }
  assert.deepEqual(await invoke(adapter, admission("query"), query), { ok: false, code: "denied" });
  const indexed = { ...admission("query"), semanticIndex: {
    generationDigest: hash("e"), sourceCollectionId: "alpha"
  } };
  const matched = await invoke(adapter, indexed, query);
  assert.equal(matched.ok && matched.type, "query");
  assert.deepEqual(await invoke(adapter, indexed, { ...query, generationDigest: hash("f") }),
    { ok: false, code: "denied" });
  assert.deepEqual(await invoke(adapter, indexed, { ...query, maxRecords: 11 }),
    { ok: false, code: "invalid-request" });
});

test("propose/receipt status require moderator, proposal grant and exact proposal snapshot", async () => {
  const adapter = createInertArtifactAdapter();
  const proposal = { ...admission("propose"), moderator: true as const };
  const input: AdapterRequest = { type: "propose", candidateDigest: hash("a"), approvalDigest: hash("b") };
  assert.deepEqual(await invoke(adapter, admission("propose"), input), { ok: false, code: "denied" });
  const result = await invoke(adapter, proposal, input);
  assert.equal(result.ok && result.type, "propose");
  if (!result.ok || result.type !== "propose") return;
  const status = await invoke(adapter, proposal, { type: "status", receiptId: result.receiptId });
  assert.equal(status.ok && status.type === "status" && status.state, "pending");
  assert.deepEqual(await invoke(adapter, admission("read"),
    { type: "status", receiptId: result.receiptId }), { ok: false, code: "denied" });
});

test("cancel, timeout, denied, noop, drift, unknown profile and live descriptors do not call providers", async () => {
  const originalFetch = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = (() => { calls++; throw new Error("forbidden transport"); }) as typeof fetch;
  try {
    const request: AdapterRequest = { type: "read", recordId: "one", maxBytes: 32 };
    for (const [mode, code] of [
      ["unsupported", "unsupported-capability"], ["denied", "denied"], ["timeout", "timeout"],
      ["drift", "identity-drift"], ["noop", "not-found"]
    ] as const) {
      assert.deepEqual(await invoke(createInertArtifactAdapter(mode), admission(), request),
        { ok: false, code });
    }
    const cancelled = new AbortController(); cancelled.abort();
    assert.deepEqual(await invoke(createInertArtifactAdapter(), admission(),
      request, cancelled.signal), { ok: false, code: "cancelled" });
    const invalid = { ...admission(), currentSnapshotHash: hash("f") };
    assert.deepEqual(await invoke(createInertArtifactAdapter(), invalid, request),
      { ok: false, code: "identity-drift" });
    const live = admission("capability", "foundry-iq");
    const capability = await invoke(createInertArtifactAdapter(), live, { type: "capability" });
    assert.equal(capability.ok && capability.type === "capability" && capability.state,
      "configured-not-verified");
    if (capability.ok && capability.type === "capability") assert.deepEqual(capability.capabilities, []);
    assert.deepEqual(await invoke(createInertArtifactAdapter(), admission("read", "foundry-iq"), request),
      { ok: false, code: "unsupported-capability" });
    assert.deepEqual(await createInertArtifactAdapter().invoke(null as unknown as never),
      { ok: false, code: "invalid-request" });
    assert.equal(calls, 0);
  } finally { globalThis.fetch = originalFetch; }
});
