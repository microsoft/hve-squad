// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import test from "node:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { IqError } from "../src/errors.js";
import { sha256 } from "../src/policy.js";
import { TenantGitHubProvider } from "../src/providers/tenant-github.js";
import { TenantSharePointProvider } from "../src/providers/tenant-sharepoint.js";
import { TenantFoundryProvider } from "../src/providers/tenant-foundry.js";
import { partitionKey } from "../src/providers/tenant-provider.js";
import type { QueryContext } from "../src/providers/provider.js";
import { selectTenantProvider } from "../src/providers/tenant-selection.js";
import { config, query, snapshot, tenantId } from "./fixtures/fakes.js";
import { adapter, document, FakeTenantModeration, FakeTenantPermissions, FakeTenantRead,
  partition, source } from "./fixtures/tenant-fakes.js";

const signal = new AbortController().signal;
function context(boundaryKey = "member-a", aclDigest = sha256("synthetic-member-acl")): QueryContext {
  return { snapshot: snapshot(config("tenant")), tenant: { boundaryKey, aclDigest } };
}
const scoped = { ...query, scope: "tenant" as const };

test("one persisted 1.0 preference selects exactly one provider, never authorizes or silently switches", () => {
  const read = new FakeTenantRead();
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const github = adapter("organization-github", read, permissions, moderation);
  const sharepoint = adapter("sharepoint-tenant", read, permissions, moderation);
  const managed = adapter("managed-tenant", read, permissions, moderation);
  const lanes = { "organization-github": github, "sharepoint-tenant": sharepoint, "managed-tenant": managed };
  const settings = { schemaVersion: "1.0", storage: "organization-github",
    connectionBindingId: "iq-primary",
    switches: { query: false, propose: false, feedback: false } };
  const binding = config("tenant");
  assert.equal(selectTenantProvider(settings, binding, lanes), github);
  assert.equal(selectTenantProvider({ ...settings, storage: "sharepoint-tenant" }, binding, lanes), sharepoint);
  assert.equal(selectTenantProvider({ ...settings, storage: "managed-tenant" }, binding, lanes), managed);
  for (const bad of [null, undefined, { ...settings, storage: "local-only", connectionBindingId: null },
    { ...settings, storage: "sharepoint-tenant", connectionBindingId: "other" },
    { ...settings, storage: "invalid" }, { ...settings, token: "not-an-auth-grant" },
    { ...settings, switches: { query: true, propose: false } },
    { ...settings, schemaVersion: "2.0" }]) {
    assert.equal(selectTenantProvider(bad, binding, lanes), null);
  }
  assert.equal(selectTenantProvider({ ...settings, storage: "managed-tenant" }, binding,
    { "organization-github": github }), null);
  assert.equal(selectTenantProvider(settings, config("global"), lanes), null);
  assert.deepEqual(settings.switches, { query: false, propose: false, feedback: false });
  assert.equal(permissions.calls.length, 0); // storage selection is not admission
  assert.equal(read.calls.length, 0);
});

test("saved preference is only a single selection; missing/invalid settings leave local intact", () => {
  const root = mkdtempSync(join(tmpdir(), "squad-iq-p05-choice-"));
  const provider = adapter("organization-github", new FakeTenantRead(),
    new FakeTenantPermissions(), new FakeTenantModeration());
  const binding = config("tenant");
  try {
    const saved = join(root, "learning-settings.json");
    const readPreference = () => {
      try { return JSON.parse(readFileSync(saved, "utf8")) as unknown; }
      catch { return null; }
    };
    assert.equal(selectTenantProvider(readPreference(), binding, { "organization-github": provider }), null);
    writeFileSync(saved, JSON.stringify({
      schemaVersion: "1.0", storage: "organization-github",
      connectionBindingId: binding.binding.bindingId,
      switches: { query: false, propose: false, feedback: false }
    }));
    assert.equal(selectTenantProvider(readPreference(), binding, { "organization-github": provider }), provider);
    writeFileSync(saved, '{"storage":"organization-github","connectionBindingId":"other"}');
    assert.equal(selectTenantProvider(readPreference(), binding, { "organization-github": provider }), null);
    assert.equal(readFileSync(saved, "utf8").includes('"other"'), true); // no silent rewrite
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test("GitHub lexical search is explicit degradation, not semantic acceptance", async () => {
  const read = new FakeTenantRead();
  read.mode = "lexical-degraded";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const github = adapter("organization-github", read, permissions, moderation);
  assert.deepEqual(github.capability(), { retrieval: "lexical-degraded", deployment: "fake-only" });
  await assert.rejects(github.query(scoped, context(), signal),
    (error: unknown) => error instanceof IqError && error.code === "lexical-degraded");
  assert.equal(read.calls.length, 0);
  read.mode = "semantic";
  assert.equal(github.capability().retrieval, "lexical-degraded"); // no verified backend yet
  await assert.rejects(github.query(scoped, context(), signal),
    (error: unknown) => error instanceof IqError && error.code === "lexical-degraded");
  read.mode = "unavailable";
  assert.equal(github.capability().retrieval, "unavailable");
});

test("semantic fake top-k resolves only approved canonical Markdown within same partition", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const fixed = { ...source("organization-github"), semanticBackendVerified: true } as const;
  const github = new TenantGitHubProvider(fixed, read, permissions, moderation);
  const original = document(fixed);
  read.add(partition(fixed), original, 0.9);
  read.add(partition(fixed, sha256("other-acl")),
    document(fixed, sha256("other-acl"), "Different ACL advisory."), 0.98);
  const hits = await github.query(scoped, context(), signal);
  assert.equal(hits.length, 1);
  assert.equal(hits[0]?.learningId, tenantId);
  assert.equal(hits[0]?.advisory, "Review the bounded local evidence before deciding.");
  assert.equal(hits[0]?.relevanceBand, "high");
  assert.equal(read.calls.length, 1);
  assert.notEqual(partitionKey(read.calls[0]!), partitionKey(partition(fixed, sha256("other-acl"))));
  permissions.deniedDocuments.add(tenantId);
  assert.deepEqual(await github.query(scoped, context(), signal), []);
  permissions.deniedDocuments.clear();
  original.state = "quarantined";
  assert.deepEqual(await github.query(scoped, context(), signal), []);
  original.state = "approved";
  original.markdownDigest = sha256("tampered");
  await assert.rejects(github.query(scoped, context(), signal),
    (error: unknown) => error instanceof IqError && error.code === "invalid-result");
});

test("nonmember, revoked, wrong tenant and missing grant fail closed before retrieval", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const fixed = { ...source("organization-github"), semanticBackendVerified: true } as const;
  const github = new TenantGitHubProvider(fixed, read, permissions, new FakeTenantModeration());
  const absent = context(); absent.tenant = null;
  await assert.rejects(github.query(scoped, absent, signal), { code: "unauthorized" });
  await assert.rejects(github.query(scoped, context("other-tenant"), signal), { code: "unauthorized" });
  permissions.members.delete("member-a"); // nonmember
  await assert.rejects(github.query(scoped, context(), signal), { code: "unauthorized" });
  permissions.members.add("member-a");
  read.add(partition(fixed), document(fixed));
  assert.equal((await github.query(scoped, context(), signal)).length, 1);
  permissions.members.clear(); // revoked after successful request, no cached grant
  await assert.rejects(github.query(scoped, context(), signal), { code: "unauthorized" });
  assert.equal(read.calls.length, 1);
});

test("SharePoint indexed and remote mode need verified mapping, license/mode and caller ACL", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const unverified = adapter("sharepoint-tenant", read, permissions, moderation);
  assert.equal(unverified.capability().retrieval, "unavailable");
  await assert.rejects(unverified.query(scoped, context(), signal), { code: "provider-unavailable" });
  for (const mode of ["indexed", "remote"] as const) {
    const fixed = { ...source("sharepoint-tenant", "member-a", `source-${mode}`), mode, modeVerified: true,
      markdownMappingVerified: true } as const;
    const sharepoint = new TenantSharePointProvider(fixed, read, permissions, moderation);
    const canonical = document(fixed);
    read.add(partition(fixed), canonical);
    assert.equal(sharepoint.capability().retrieval, "semantic");
    assert.equal((await sharepoint.query(scoped, context(), signal))[0]?.advisory,
      "Review the bounded local evidence before deciding.");
    canonical.derivative = { sourceId: "wrong-source", learningId: tenantId };
    await assert.rejects(sharepoint.query(scoped, context(), signal), { code: "invalid-result" });
    canonical.derivative = { sourceId: fixed.sourceId, learningId: tenantId };
    permissions.deniedDocuments.add(tenantId);
    assert.deepEqual(await sharepoint.query(scoped, context(), signal), []);
    permissions.deniedDocuments.clear();
  }
  assert.equal(read.calls.length, 6);
});

test("managed lane has no default deployment and requires externally ready Entra binding", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const unmanaged = adapter("managed-tenant", read, permissions, moderation);
  assert.equal(unmanaged.deploymentStatus(), "unavailable");
  assert.equal(unmanaged.capability().retrieval, "unavailable");
  await assert.rejects(unmanaged.query(scoped, context(), signal), { code: "provider-unavailable" });
  const fixed = { ...source("managed-tenant"), deploymentStatus: "external-ready",
    entraBindingVerified: true } as const;
  const managed = new TenantFoundryProvider(fixed, read, permissions, moderation);
  read.add(partition(fixed), document(fixed));
  assert.equal(managed.deploymentStatus(), "external-ready");
  assert.equal((await managed.query(scoped, context(), signal)).length, 1);
  permissions.members.clear();
  await assert.rejects(managed.query(scoped, context(), signal), { code: "unauthorized" });
});

test("fake source-specific org/repo, site/library, caller ACL and Entra group gates", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const github = new TenantGitHubProvider({
    ...source("organization-github"), repository: "not-approved", semanticBackendVerified: true
  }, read, permissions, moderation);
  const sharepoint = new TenantSharePointProvider({
    ...source("sharepoint-tenant"), modeVerified: true, markdownMappingVerified: true
  }, read, permissions, moderation);
  const wrongLibrary = new TenantSharePointProvider({
    ...source("sharepoint-tenant"), libraryId: "other-library",
    modeVerified: true, markdownMappingVerified: true
  }, read, permissions, moderation);
  const managed = new TenantFoundryProvider({
    ...source("managed-tenant"), entraGroupScope: "other-group",
    deploymentStatus: "external-ready", entraBindingVerified: true
  }, read, permissions, moderation);
  for (const denied of [github, wrongLibrary, managed]) {
    await assert.rejects(denied.query(scoped, context(), signal), { code: "unauthorized" });
  }
  permissions.callerAclPresent = false;
  await assert.rejects(sharepoint.query(scoped, context(), signal), { code: "unauthorized" });
  assert.equal(read.calls.length, 0);
});

test("moderation uses per-lane/source/ACL dedupe; only a verified moderator changes status", async () => {
  const read = new FakeTenantRead();
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const github = adapter("organization-github", read, permissions, moderation);
  const sharepoint = adapter("sharepoint-tenant", read, permissions, moderation);
  const proposal = { scope: "tenant" as const, trigger: "Repeated review gap",
    rule: "Check an independent boundary.", stack: ["typescript"],
    phase: "implementation", signal: "review-correction" as const };
  const id = "a".repeat(32);
  assert.deepEqual(await github.propose(proposal, id, context(), signal), { operationId: id, status: "pending" });
  assert.equal(await github.status(id, context(), signal), "pending");
  permissions.moderators.clear();
  await assert.rejects(github.moderate(id, "moderated", context(), signal), { code: "unauthorized" });
  permissions.moderators.add("member-a");
  assert.equal(await github.moderate(id, "moderated", context(), signal), "moderated");
  assert.equal(await github.moderate(id, "confirmed", context(), signal), "confirmed");
  assert.equal(await github.status(id, context(), signal), "confirmed");
  assert.equal((await github.propose(proposal, id, context(), signal)).status, "confirmed");
  assert.equal((await sharepoint.propose(proposal, id, context(), signal)).status, "pending");
  const anotherAcl = context("member-a", sha256("different-acl"));
  assert.equal((await github.propose(proposal, id, anotherAcl, signal)).status, "pending");
  assert.equal(moderation.count(), 3); // no cross-source or cross-ACL dedupe
  assert.deepEqual(moderation.destinations, ["iq-primary", "iq-primary", "iq-primary", "iq-primary"]);
  await assert.rejects(github.status("b".repeat(32), context(), signal), { code: "unauthorized" });
  permissions.members.clear();
  await assert.rejects(github.status(id, context(), signal), { code: "unauthorized" });
  await assert.rejects(github.propose(proposal, id, context(), signal), { code: "unauthorized" });
  assert.equal(read.calls.length, 0); // moderation never merges or retrieves
});

test("unexpected credential properties never forward to read/moderation/permissions ports", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const fixed = { ...source("organization-github"), semanticBackendVerified: true } as const;
  const github = new TenantGitHubProvider(fixed, read, permissions, moderation);
  const injected = context();
  (injected.snapshot as unknown as Record<string, unknown>).authorization = "synthetic-secret";
  (injected.tenant as unknown as Record<string, unknown>).token = "synthetic-secret";
  const taintedQuery = { ...scoped, authorization: "synthetic-secret" };
  read.add(partition(fixed), document(fixed));
  assert.equal((await github.query(taintedQuery, injected, signal)).length, 1);
  assert.equal(JSON.stringify(permissions.identitySeen).includes("synthetic-secret"), false);
  assert.equal(JSON.stringify(read.queries).includes("synthetic-secret"), false);
  assert.equal(JSON.stringify(read.calls).includes("synthetic-secret"), false);
  assert.equal(JSON.stringify(moderation.partitions).includes("synthetic-secret"), false);
  const taintedSource = { ...fixed, token: "synthetic-secret" };
  assert.throws(() => new TenantGitHubProvider(taintedSource,
    read, permissions, moderation), { code: "binding-invalid" });
});

test("partition identity includes lane, boundary, ACL, source and schema; wrong source cannot read", async () => {
  const read = new FakeTenantRead();
  read.mode = "semantic";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const fixed = { ...source("organization-github"), semanticBackendVerified: true } as const;
  const base = partition(fixed);
  for (const changed of [
    { ...base, lane: "managed-tenant" as const },
    { ...base, boundaryKey: "another-tenant" },
    { ...base, aclDigest: sha256("other-acl") },
    { ...base, sourceId: "another-repo" },
    { ...base, schemaVersion: "2.0" as "1.0" }
  ]) assert.notEqual(partitionKey(base), partitionKey(changed));
  const github = new TenantGitHubProvider(fixed, read, permissions, moderation);
  read.add(base, { ...document(fixed), partition: { ...base, sourceId: "another-repo" } });
  await assert.rejects(github.query(scoped, context(), signal), { code: "invalid-result" });
});
