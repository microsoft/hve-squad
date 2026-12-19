// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import test from "node:test";
import { approvedProposal, fixture, hit, proposal, query, result } from "./fixtures/fakes.js";

test("fake provider is called once, within same member/ACL boundary, never broadens on denial", async () => {
  const f = fixture("tenant");
  f.admission.allowed = true;
  f.admission.switches.query = true;
  f.admission.tenantAllowed = true;
  f.provider.hits = [hit("tenant")];
  const scoped = { ...query, scope: "tenant" };
  assert.equal((await result(f.call, "squad_iq_query", scoped)).body.coverage, "tenant-only");
  assert.equal(f.provider.queryCalls, 1);
  assert.equal(f.provider.contexts[0]?.tenant?.boundaryKey, "member-a");
  f.admission.tenantAllowed = false; // revoked; cannot use cached grant
  assert.equal((await result(f.call, "squad_iq_query", scoped)).body.code, "unauthorized");
  assert.equal(f.provider.queryCalls, 1);
  f.admission.tenantAllowed = true;
  f.admission.bound = { ...f.admission.bound, memberName: "member-b" };
  f.provider.hits = [hit("tenant", { learningId: `TL-${"c".repeat(32)}` })];
  assert.equal((await result(f.call, "squad_iq_query", scoped)).body.coverage, "tenant-only");
  assert.equal(f.provider.contexts[1]?.tenant?.boundaryKey, "member-b");
  assert.notEqual(f.provider.contexts[0]?.tenant?.boundaryKey, f.provider.contexts[1]?.tenant?.boundaryKey);
});

test("bounded response drops whole overflowing hits only after structural validation", async () => {
  const f = fixture("global", { perHitBytes: 480 });
  f.admission.allowed = true;
  f.admission.switches.query = true;
  f.provider.hits = [
    hit("global", { learningId: `SL-${"b".repeat(32)}`, advisory: "é".repeat(300) }),
    hit("global", { advisory: "Keep one bounded rule." })
  ];
  const response = await result(f.call, "squad_iq_query", query);
  assert.equal(response.body.coverage, "global-only");
  assert.equal((response.body.hits as unknown[]).length, 1);
  assert.ok(Buffer.byteLength(JSON.stringify(response.body)) <= 4096);
  assert.ok(JSON.stringify(response.body).includes("Keep one bounded rule."));
  assert.ok(!JSON.stringify(response.body).includes("é".repeat(300)));
  f.provider.hits = Array.from({ length: 6 }, (_, index) =>
    hit("global", { learningId: `SL-${index.toString(16).repeat(32)}` }));
  assert.equal((await result(f.call, "squad_iq_query", query)).body.code, "invalid-result");
});

test("single deadline includes admission and provider; no retry or leaked exception/console logging", async () => {
  const f = fixture("global", { queryDeadlineMs: 10 });
  f.admission.allowed = true;
  f.admission.switches.query = true;
  const messages: string[] = [];
  const originalLog = console.log;
  const originalError = console.error;
  console.log = (...parts: unknown[]) => { messages.push(parts.join(" ")); };
  console.error = (...parts: unknown[]) => { messages.push(parts.join(" ")); };
  try {
    f.provider.query = async (_q, _c, _signal) => {
      f.provider.queryCalls++;
      await new Promise(resolve => setTimeout(resolve, 40));
      throw new Error("synthetic private provider trace");
    };
    const response = await result(f.call, "squad_iq_query", query);
    assert.equal(response.body.code, "deadline-exceeded");
    assert.equal(f.provider.queryCalls, 1);
    assert.equal(JSON.stringify(response).includes("private provider trace"), false);
    assert.deepEqual(messages, []);
    const later = fixture("global", { queryDeadlineMs: 100 });
    later.admission.allowed = true;
    later.admission.switches.query = true;
    later.provider.query = f.provider.query;
    const failure = await result(later.call, "squad_iq_query", query);
    assert.equal(failure.body.code, "provider-unavailable");
    assert.equal(f.provider.queryCalls, 2); // one attempt per separately initiated call, never retry within one call
    assert.deepEqual(messages, []);
  } finally { console.log = originalLog; console.error = originalError; }
});

test("uncertain fake moderated write never retries, even with repeated receipt", async () => {
  const f = fixture();
  f.admission.allowed = true;
  f.admission.switches.propose = true;
  f.approvals.allowed = true;
  const input = approvedProposal(proposal);
  f.provider.propose = async () => {
    f.provider.proposeCalls++;
    throw new Error("synthetic private provider trace");
  };
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.code, "operation-uncertain");
  assert.equal((await result(f.call, "squad_iq_propose", input)).body.code, "operation-uncertain");
  assert.equal(f.provider.proposeCalls, 1);
  assert.equal(f.approvals.calls, 1); // uncertain receipt is terminal in this process
  assert.equal(f.provider.operations.size, 0);
});

test("write deadline after approval yields operation-uncertain without late provider invocation", async () => {
  const f = fixture("global", { actionDeadlineMs: 10 });
  f.admission.allowed = true;
  f.admission.switches.propose = true;
  f.approvals.allowed = true;
  f.approvals.consume = async (_approval, _expected, _signal) => {
    f.approvals.calls++;
    await new Promise(resolve => setTimeout(resolve, 30));
    return true;
  };
  const response = await result(f.call, "squad_iq_propose", approvedProposal());
  assert.equal(response.body.code, "operation-uncertain");
  await new Promise(resolve => setTimeout(resolve, 45));
  assert.equal(f.provider.proposeCalls, 0);
});
