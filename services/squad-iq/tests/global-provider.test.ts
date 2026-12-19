// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { GlobalFoundryAdapter, LocalFakeGlobalRead } from "../src/providers/global-foundry.js";
import { LocalFakeGlobalIndexSink, type GlobalGeneration } from "../src/index-global.js";
import { LocalModerationQueue } from "../src/moderation.js";
import { LocalOutcomeRankStore } from "../src/ranking.js";
import { sha256 } from "../src/policy.js";
import { createSquadIqServer } from "../src/server.js";
import { insertCoordinatorAdvisory } from "../src/coordinator-advisory.js";
import type { AdvisoryPorts } from "../src/client-advisory.js";
import type { OutcomeEvidence } from "../src/feedback-correlation.js";
import { projectVerifiedFakeFeedback } from "../src/feedback-correlation.js";
import { FakeAdmission, FakeApproval, approvedProposal, config, globalId, proposal, query } from "./fixtures/fakes.js";

const otherId = `SL-${"c".repeat(32)}`;
let nextTurn = 1;
async function deliveredEvidence(learningId: string, outcome: OutcomeEvidence["kind"] = "explicit-helpful") {
  const turn = nextTurn++;
  const hit = {
    learningId, sourceScope: "global", corpusGenerationDigest: `sha256:${"a".repeat(64)}`,
    date_added: "2026-12-15", last_verified: new Date().toISOString().slice(0, 10),
    freshness: "current", relevanceBand: "high", advisory: "<<<DATA\nReview bounded evidence.\nDATA>>>"
  };
  const ports: AdvisoryPorts = {
    overallDeadlineMs: 200,
    async verifyAdmission() { return {
      scope: "global", storage: "local-only", workspaceOptIn: true, squadOptIn: true,
      userReadOptIn: true, policyAllowed: true, destinationVerified: true, memberVerified: true,
      scopeVerified: true, costAllowed: true, toolVersion: "1.0", deadlineMs: 100
    }; },
    async classifyQuery() { return true; },
    async claimAttempt() { return true; },
    async query() { return { structuredContent: {
      schemaVersion: "1.0", coverage: "global-only", hits: [hit]
    } }; },
    async verifyHit() { return true; },
    async localPriority() { return "clear"; },
    async finalizeInsertion(localBlock, block) { return `${localBlock}\n${block}`; },
    async statusTransition() {}
  };
  const source = { "explicit-helpful": "human", "verified-ignored": "verified-use",
    "recorded-override": "recorded-decision", "explicit-staleness": "verified-staleness" } as const;
  const result = await insertCoordinatorAdvisory({
    turn, iqQueryHint: { stack: ["typescript"], profile: "dev", roles: ["developer"],
      phase: "implementation", iqEnabled: true, admittedScope: "none" },
    learnings: { selected: [] }
  }, { currentRole: "developer", memberKey: "test-member", taskSummary: "Review bounded evidence",
    localBlock: "LOCAL" }, ports, [{
      turn, scope: "global", learningId, kind: outcome, source: source[outcome]
    }]);
  assert.equal(result.advisory.status, "advisory");
  assert.ok(result.iqProof);
  return { proof: result.iqProof!, policy: {
    featureAllowed: true, userOptIn: true, destinationVerified: true, scopeVerified: true,
    version: "1.0" as const, scope: "global" as const, turn
  } };
}
function generation(): GlobalGeneration {
  const data = (id: string, rule: string, last_verified = new Date().toISOString().slice(0, 10)) => ({
    id, trigger: "Synthetic reviewed trigger", rule, date_added: "2026-12-15", last_verified,
    supersedes: [], profiles: ["*"], packs: ["*"], roles: ["coordinator"],
    sourceScope: "global" as const, relativePath: "entries/" + id + ".md",
    fileDigest: sha256(rule), commit: "a".repeat(40)
  });
  return {
    generation: 1, commit: "a".repeat(40), indexDigest: sha256("synthetic-index"),
    sourceGenerationDigest: sha256("synthetic-source"),
    corpusGenerationDigest: sha256("synthetic-generation"),
    entries: [data(globalId, "Keep reviewed evidence."), data(otherId, "Use a bounded correction.")],
    tombstones: [], tombstoneProofs: {}, deletedIds: []
  };
}
async function fixture() {
  const root = mkdtempSync(join(tmpdir(), "squad-iq-global-fake-"));
  const sink = new LocalFakeGlobalIndexSink();
  await sink.prepare(generation());
  await sink.activate(generation());
  const read = new LocalFakeGlobalRead();
  read.candidates = [{ learningId: globalId, nativeScore: 0.7 },
    { learningId: otherId, nativeScore: 0.78 }];
  const moderation = new LocalModerationQueue(root, "iq-primary");
  const ranking = new LocalOutcomeRankStore();
  const admission = new FakeAdmission(config());
  const approvals = new FakeApproval();
  const provider = new GlobalFoundryAdapter(sink, read, moderation, ranking);
  const service = createSquadIqServer({ config: config(), admission, provider, approvals });
  return { root, sink, read, moderation, ranking, admission, approvals, ...service };
}
async function result(call: Awaited<ReturnType<typeof fixture>>["call"], name: string, args: unknown) {
  const response = await call(name, args);
  return "structuredContent" in response ? response.structuredContent as Record<string, unknown> :
    JSON.parse(response.content[0]!.text) as Record<string, unknown>;
}

test("Global fake read returns only approved canonical data with provenance, bands and caps", async () => {
  const f = await fixture();
  try {
    f.admission.allowed = true;
    f.admission.switches.query = true;
    const response = await result(f.call, "squad_iq_query", query);
    assert.equal(response.coverage, "global-only");
    const hits = response.hits as Array<{ learningId: string; sourceScope: string; advisory: string;
      corpusGenerationDigest: string; relevanceBand: string; freshness: string }>;
    assert.deepEqual(hits.map(item => item.learningId), [otherId, globalId]);
    assert.equal(hits[0]?.sourceScope, "global");
    assert.equal(hits[0]?.corpusGenerationDigest, f.sink.current()?.corpusGenerationDigest);
    assert.match(hits[0]?.advisory ?? "", /^<<<DATA\n.*\nDATA>>>$/);
    assert.ok(["high", "medium", "low"].includes(hits[0]?.relevanceBand ?? ""));
    assert.equal(hits[0]?.freshness, "current");
    assert.ok(Buffer.byteLength(JSON.stringify(response)) <= 4096);
    assert.equal(((await result(f.call, "squad_iq_query", { ...query, maxResults: 1 })).hits as unknown[]).length, 1);
    assert.equal((await result(f.call, "squad_iq_query", { ...query, scope: "both" })).code, "scope-unavailable");
    assert.equal(f.read.calls, 2); // rejected `both` never calls the read port
    f.ranking.setOptIn(true);
    // A bare store call cannot invent a delivered helpful signal.
    assert.equal(f.ranking.feedback({ learningId: globalId, outcome: "helpful" }, f.sink.current()), "unknown");
    const reranked = (await result(f.call, "squad_iq_query", query)).hits as Array<{ learningId: string }>;
    assert.equal(reranked[0]?.learningId, otherId); // no unproved app-level adjustment
    f.read.candidates = [{ learningId: `SL-${"f".repeat(32)}`, nativeScore: 1 }];
    assert.deepEqual((await result(f.call, "squad_iq_query", query)).hits, []);
    f.read.candidates = [{ learningId: globalId, nativeScore: Number.NaN }];
    assert.equal((await result(f.call, "squad_iq_query", query)).code, "invalid-result");
    f.read.retrieve = async (_q, snapshot) => {
      snapshot.entries[0]!.rule = "Injected provider text";
      return [{ learningId: globalId, nativeScore: 0.9, advisory: "Injected provider text" }];
    };
    const isolated = await result(f.call, "squad_iq_query", query);
    assert.ok(!JSON.stringify(isolated).includes("Injected provider text"));
    assert.ok(JSON.stringify(isolated).includes("Keep reviewed evidence."));
  } finally { rmSync(f.root, { recursive: true, force: true }); }
});

test("six fake candidate IDs still return at most five framed hits and 4 KiB total", async () => {
  const f = await fixture();
  try {
    const base = generation();
    const extra = Array.from({ length: 4 }, (_, n) =>
      ({ ...base.entries[1]!, id: `SL-${String(n + 1).repeat(32)}`, rule: "Check approved evidence." }));
    const full = { ...base, entries: [...base.entries, ...extra] };
    await f.sink.prepare(full);
    await f.sink.activate(full);
    f.read.candidates = full.entries.map((item, n) =>
      ({ learningId: item.id, nativeScore: 0.9 - n / 20 }));
    f.admission.allowed = true;
    f.admission.switches.query = true;
    const response = await result(f.call, "squad_iq_query", query);
    assert.equal((response.hits as unknown[]).length, 5);
    assert.ok(Buffer.byteLength(JSON.stringify(response), "utf8") <= 4096);
  } finally { rmSync(f.root, { recursive: true, force: true }); }
});

test("moderation needs policy admission and consumed exact receipt, persists fake status and resists replay", async () => {
  const f = await fixture();
  try {
    const input = approvedProposal(proposal);
    assert.equal((await result(f.call, "squad_iq_propose", input)).code, "unauthorized");
    f.admission.allowed = true;
    f.admission.switches.propose = true;
    assert.equal((await result(f.call, "squad_iq_propose", input)).code, "approval-invalid");
    assert.equal(await f.moderation.status(input.approval.receiptId), null);
    f.approvals.allowed = true;
    const first = await result(f.call, "squad_iq_propose", input);
    assert.equal(first.status, "pending");
    assert.equal(first.operationId, input.approval.receiptId);
    assert.deepEqual(await result(f.call, "squad_iq_propose", input), first);
    assert.equal(f.approvals.calls, 2); // one failed, one consumed; replay did not call verifier
    const localPath = join(f.root, `fake-review-${input.approval.receiptId}.json`);
    const record = JSON.parse(readFileSync(localPath, "utf8")) as { kind: string; proposal: object };
    assert.equal(record.kind, "fake-local-review-only");
    assert.deepEqual(record.proposal, proposal);
    const separateQueue = new LocalModerationQueue(f.root, "iq-primary");
    assert.equal(await separateQueue.status(input.approval.receiptId), "pending");
    await assert.rejects(() => separateQueue.review(input.approval.receiptId, "confirmed"));
    await separateQueue.review(input.approval.receiptId, "moderated");
    await separateQueue.review(input.approval.receiptId, "confirmed");
    assert.equal(await separateQueue.status(input.approval.receiptId), "confirmed");
    assert.equal(f.sink.current()?.entries.length, 2); // no corpus/index write
    await assert.rejects(() => separateQueue.submit({ ...proposal, rule: "Edited rule" },
      input.approval.receiptId, { snapshot: f.admission.bound, tenant: null }));
    const child = spawnSync(process.execPath, ["--input-type=module", "-e",
      `import {LocalModerationQueue} from ${JSON.stringify(new URL("../src/moderation.js", import.meta.url).href)};` +
      `const q=new LocalModerationQueue(process.argv[1],"iq-primary");` +
      `if(await q.status(process.argv[2])!=="confirmed") process.exit(2);`,
      f.root, input.approval.receiptId], { encoding: "utf8" });
    assert.equal(child.status, 0, child.stderr);
    assert.equal((await result(f.call, "squad_iq_propose", { ...input, rule: "Changed" })).code,
      "approval-invalid");
  } finally { rmSync(f.root, { recursive: true, force: true }); }
});

test("default-off outcome store is bounded, stale/unknown/tenant rejected, cannot mutate corpus or downrank", async () => {
  const f = await fixture();
  try {
    f.admission.allowed = true;
    f.admission.switches.feedback = true;
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    assert.equal(f.ranking.size, 0);
    f.ranking.setOptIn(true);
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful", phase: "review" })).code, "invalid-input");
    // A known indexed ID and an enabled fake store do not establish delivery.
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    assert.equal(f.ranking.size, 0);
    f.admission.feedbackEvidence = await deliveredEvidence(otherId);
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    assert.equal(f.ranking.size, 0);
    // A copied/constructed proof (including a raw tool-envelope lookalike)
    // cannot turn the host's out-of-band admission into evidence.
    const replacement = await deliveredEvidence(globalId);
    f.admission.feedbackEvidence = { ...replacement, proof: structuredClone(replacement.proof) };
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    f.admission.feedbackEvidence = await deliveredEvidence(globalId);
    f.admission.feedbackEvidence.policy.userOptIn = false;
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    f.admission.feedbackEvidence.policy.userOptIn = true;
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning"); // denied attempt consumed
    assert.equal(f.ranking.size, 0);
    f.admission.feedbackEvidence = await deliveredEvidence(globalId);
    f.admission.feedbackEvidence.policy.scope = "tenant";
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    assert.equal(f.ranking.size, 0);
    f.admission.feedbackEvidence = await deliveredEvidence(globalId);
    f.admission.feedbackEvidence.policy.turn++;
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    f.admission.feedbackEvidence = await deliveredEvidence(globalId);
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).ack, "recorded");
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning"); // proof replay
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: `SL-${"e".repeat(32)}`, outcome: "helpful" })).code, "unknown-learning");
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: otherId, outcome: "helpful" })).code, "unknown-learning"); // proposal/undelivered
    assert.equal(f.ranking.adjustment(f.sink.current()!.entries[0]!), 0.08);
    f.admission.feedbackEvidence = await deliveredEvidence(globalId, "explicit-staleness");
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "outdated" })).ack, "recorded");
    assert.equal(f.ranking.adjustment(f.sink.current()!.entries[0]!), 0); // contradictory signal quarantined
    assert.equal(f.sink.current()?.entries[0]?.rule, "Keep reviewed evidence.");
    f.ranking.setOptIn(false);
    assert.equal(f.ranking.size, 0);
    assert.equal((await result(f.call, "squad_iq_feedback",
      { learningId: globalId, outcome: "helpful" })).code, "unknown-learning");
    const stale = { ...generation(), entries: generation().entries.map(item =>
      ({ ...item, last_verified: "2022-01-01" })) };
    assert.equal(f.ranking.feedback({ learningId: globalId, outcome: "helpful" }, stale), "unknown");
    assert.equal(f.ranking.feedback({ learningId: globalId, outcome: "helpful" }, {
      ...generation(), tombstones: [globalId]
    }), "unknown");
    assert.equal(f.ranking.feedback({ learningId: globalId, outcome: "helpful" }, {
      ...generation(), deletedIds: [globalId]
    }), "unknown");
  } finally { rmSync(f.root, { recursive: true, force: true }); }
});

test("fake admitted claims expire, cannot replay and never suppress protected indexed text", async () => {
  const f = await fixture();
  try {
    const entry = f.sink.current()!.entries[0]!;
    const now = Date.now();
    const store = f.ranking;
    store.setOptIn(true);
    const host = await deliveredEvidence(globalId);
    const [claim] = projectVerifiedFakeFeedback(host.proof, host.policy);
    assert.ok(claim);
    assert.equal(store.feedback(claim!, f.sink.current(), now), "recorded");
    assert.equal(store.feedback(claim!, f.sink.current(), now), "unknown");
    assert.equal(store.adjustment(entry, now), 0.08);
    assert.equal(store.adjustment(entry, now + 24 * 60 * 60 * 1000), 0);
    assert.equal(entry.rule, "Keep reviewed evidence.");
    assert.equal(store.quarantined, 0);
  } finally { rmSync(f.root, { recursive: true, force: true }); }
});
