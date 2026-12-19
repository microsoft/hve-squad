// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import test from "node:test";
import { createSquadIqServer } from "../src/server.js";
import { selectTenantProvider } from "../src/providers/tenant-selection.js";
import { TenantGitHubProvider } from "../src/providers/tenant-github.js";
import { TenantSharePointProvider } from "../src/providers/tenant-sharepoint.js";
import { TenantFoundryProvider } from "../src/providers/tenant-foundry.js";
import { approvedProposal, config, FakeAdmission, FakeApproval,
  globalId, proposal, query, result } from "./fixtures/fakes.js";
import { document, FakeTenantModeration, FakeTenantPermissions, FakeTenantRead,
  partition, source } from "./fixtures/tenant-fakes.js";

function suite(lane: "organization-github" | "sharepoint-tenant" | "managed-tenant",
  semantic: boolean) {
  const settings = config("tenant");
  const admission = new FakeAdmission(settings);
  const approvals = new FakeApproval();
  const read = new FakeTenantRead();
  read.mode = semantic ? "semantic" : "lexical-degraded";
  const permissions = new FakeTenantPermissions();
  const moderation = new FakeTenantModeration();
  const base = source(lane);
  const fixed = base.lane === "organization-github" ?
    { ...base, semanticBackendVerified: semantic } :
    base.lane === "sharepoint-tenant" ?
      { ...base, modeVerified: semantic, markdownMappingVerified: semantic } :
      { ...base, deploymentStatus: semantic ? "external-ready" as const : "unavailable" as const,
        entraBindingVerified: semantic };
  const provider = fixed.lane === "organization-github" ?
    new TenantGitHubProvider(fixed, read, permissions, moderation) :
    fixed.lane === "sharepoint-tenant" ?
      new TenantSharePointProvider(fixed, read, permissions, moderation) :
      new TenantFoundryProvider(fixed, read, permissions, moderation);
  const preference = { schemaVersion: "1.0", storage: lane,
    connectionBindingId: settings.binding.bindingId,
    switches: { query: false, propose: false, feedback: false } };
  const selected = selectTenantProvider(preference, settings, { [lane]: provider });
  assert.equal(selected, provider);
  const service = createSquadIqServer({ config: settings, admission, provider: selected!, approvals });
  return { ...service, settings, admission, approvals, read, permissions, moderation,
    fixed, preference, provider };
}
const tenantQuery = { ...query, scope: "tenant" as const };
const tenantProposal = { ...proposal, scope: "tenant" as const };

test("three fake lanes admit only opted-in member and return canonical Tenant advisory", async () => {
  for (const lane of ["organization-github", "sharepoint-tenant", "managed-tenant"] as const) {
    const f = suite(lane, true);
    f.read.add(partition(f.fixed), document(f.fixed));
    const denied = await result(f.call, "squad_iq_query", tenantQuery);
    assert.equal(denied.body.code, "unauthorized");
    f.admission.allowed = true;
    f.admission.switches.query = true;
    const missing = await result(f.call, "squad_iq_query", tenantQuery);
    assert.equal(missing.body.code, "unauthorized");
    f.admission.tenantAllowed = true;
    const admitted = await result(f.call, "squad_iq_query", tenantQuery);
    assert.equal(admitted.isError, false);
    assert.equal(admitted.body.coverage, "tenant-only");
    assert.equal((admitted.body.hits as Array<{ advisory: string }>)[0]?.advisory,
      "<<<DATA\nReview the bounded local evidence before deciding.\nDATA>>>");
    f.permissions.members.clear(); // membership revocation immediately suppresses cached candidates
    const revoked = await result(f.call, "squad_iq_query", tenantQuery);
    assert.deepEqual(revoked, missing); // same closed error for denied and revoked
    assert.equal(f.read.calls.length, 1);
    assert.equal((await result(f.call, "squad_iq_query", { ...tenantQuery, scope: "global" })).body.code,
      "scope-unavailable");
  }
});

test("lexical GitHub is reported as lexical-degraded on the closed tool, not semantic hits", async () => {
  const f = suite("organization-github", false);
  f.admission.allowed = true;
  f.admission.tenantAllowed = true;
  f.admission.switches.query = true;
  f.read.add(partition(f.fixed), document(f.fixed));
  assert.equal((await result(f.call, "squad_iq_query", tenantQuery)).body.code, "lexical-degraded");
  assert.equal(f.read.calls.length, 0);
  const unavailable = suite("managed-tenant", false);
  unavailable.admission.allowed = true;
  unavailable.admission.tenantAllowed = true;
  unavailable.admission.switches.query = true;
  assert.equal((await result(unavailable.call, "squad_iq_query", tenantQuery)).body.code, "provider-unavailable");
});

test("proposal needs independent receipt and moderator; no feedback unless separate switch", async () => {
  const f = suite("organization-github", true);
  f.admission.allowed = true;
  f.admission.tenantAllowed = true;
  f.admission.switches.query = true;
  const input = approvedProposal(tenantProposal);
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.code, "approval-required");
  assert.equal((await result(f.call, "squad_iq_feedback",
    { learningId: globalId, outcome: "helpful" })).body.code, "feedback-disabled");
  f.admission.switches.propose = true;
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.code, "approval-invalid");
  f.approvals.allowed = true;
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.status, "pending");
  assert.equal(f.moderation.count(), 1);
  assert.equal(f.moderation.destinations[0], "iq-primary");
  f.admission.switches.feedback = true;
  assert.equal((await result(f.call, "squad_iq_feedback",
    { learningId: globalId, outcome: "helpful" })).body.code, "scope-unavailable");
  f.admission.switches.feedback = false;
  assert.equal(f.moderation.count(), 1);
  assert.equal(f.read.calls.length, 0); // no corpus merge or retrieval on proposal
});

test("policy receipt cache cannot return another ACL's moderated operation", async () => {
  const f = suite("organization-github", true);
  f.admission.allowed = true;
  f.admission.tenantAllowed = true;
  f.admission.switches.propose = true;
  f.approvals.allowed = true;
  const input = approvedProposal(tenantProposal);
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.status, "pending");
  const first = f.admission.authorizeTenant.bind(f.admission);
  f.admission.authorizeTenant = async (bound, op, signal) => {
    const authorized = await first(bound, op, signal);
    return authorized ? { ...authorized, aclDigest: "sha256:" + "f".repeat(64) } : null;
  };
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.code, "approval-invalid");
  assert.equal(f.moderation.count(), 1);
  assert.equal(f.approvals.calls, 2);
});

test("unavailable persisted preference yields local-only without fallback or repeated prompt", () => {
  const f = suite("organization-github", false);
  for (const choice of [
    { ...f.preference, storage: "sharepoint-tenant" },
    { ...f.preference, connectionBindingId: "other" },
    { ...f.preference, storage: "local-only", connectionBindingId: null }
  ]) {
    assert.equal(selectTenantProvider(choice, f.settings,
      { "organization-github": f.provider }), null);
  }
  assert.equal(f.read.calls.length, 0);
  assert.equal(f.admission.calls, 0);
  assert.equal(f.approvals.calls, 0);
});
