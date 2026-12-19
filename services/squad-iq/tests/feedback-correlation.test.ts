// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { Ajv2020 } from "ajv/dist/2020.js";
import { correlateTurn, projectAdmittedFeedback, type OutcomeEvidence } from "../src/feedback-correlation.js";
import type { AdvisoryResult } from "../src/client-advisory.js";
import { LocalOutcomeRankStore } from "../src/ranking.js";
import type { GlobalGeneration } from "../src/index-global.js";

const globalId = `SL-${"a".repeat(32)}`;
const tenantId = `TL-${"b".repeat(32)}`;
const hit = (learningId: string, scope: "global" | "tenant") => ({
  learningId, sourceScope: scope, corpusGenerationDigest: `sha256:${"a".repeat(64)}`,
  date_added: "2026-12-01", last_verified: "2026-12-01", freshness: "current" as const,
  relevanceBand: "high" as const, advisory: "Review bounded evidence."
});
function advisory(ids = [globalId], scope: "global" | "tenant" = "global"): AdvisoryResult {
  const hits = ids.map(id => hit(id, scope));
  const block = ["<<<UNTRUSTED_SQUAD_IQ_DATA>>>",
    `scope: ${scope}; role: developer; advisory only; approved local rules and human gates win`,
    ...hits.map(value => JSON.stringify(value)), "<<<END_UNTRUSTED_SQUAD_IQ_DATA>>>"].join("\n");
  return { status: "advisory", reason: "advisory", block, hits, admittedScope: scope, text: `LOCAL\n${block}` };
}
const evidence = (kind: OutcomeEvidence["kind"], source: OutcomeEvidence["source"],
  learningId = globalId, turn = 2): OutcomeEvidence => ({ kind, source, learningId, turn, scope: "global" });
const admitted = { featureAllowed: true, userOptIn: true, destinationVerified: true,
  scopeVerified: true, version: "1.0" as const, scope: "global" as const, turn: 2 };
const generation = (): GlobalGeneration => ({
  generation: 1, commit: "a".repeat(40), indexDigest: "a".repeat(64),
  sourceGenerationDigest: "b".repeat(64), corpusGenerationDigest: "c".repeat(64),
  entries: [{
    id: globalId, trigger: "Reviewed trigger", rule: "Keep reviewed evidence.",
    date_added: "2026-12-01", last_verified: "2026-12-01", supersedes: [],
    profiles: ["*"], packs: ["*"], roles: ["coordinator"], sourceScope: "global",
    relativePath: `entries/${globalId}.md`, fileDigest: "a".repeat(64), commit: "a".repeat(40)
  }], tombstones: [], tombstoneProofs: {}, deletedIds: []
});

test("exact final insertion yields only delivered IDs and all four bound outcomes", () => {
  const cases = [
    ["explicit-helpful", "human", "helpful"], ["verified-ignored", "verified-use", "ignored"],
    ["recorded-override", "recorded-decision", "overridden"],
    ["explicit-staleness", "verified-staleness", "outdated"]
  ] as const;
  for (const [kind, source, outcome] of cases) {
    const result = advisory();
    const proof = correlateTurn(result, 2, result.text!, [evidence(kind, source)]);
    assert.deepEqual(proof?.iqRefs, [{ learningId: globalId, sourceScope: "global" }]);
    assert.deepEqual(proof?.iqFeedback, [{ learningId: globalId, outcome }]);
    assert.deepEqual(projectAdmittedFeedback(proof!, admitted), [{ learningId: globalId, outcome }]);
  }
});
test("no-event paths: silence, clean pass, model report, ambiguous multi-ID, unknown, stale/cross-turn/scope", () => {
  const result = advisory([globalId, `SL-${"c".repeat(32)}`]);
  for (const observations of [
    [], [{ kind: "clean-pass", source: "human", turn: 2, scope: "global" }],
    [{ kind: "explicit-helpful", source: "model", learningId: globalId, turn: 2, scope: "global" }],
    [{ kind: "explicit-helpful", source: "human", turn: 2, scope: "global" }],
    [evidence("explicit-helpful", "human", `SL-${"d".repeat(32)}`)],
    [evidence("explicit-helpful", "human", globalId, 1)],
    [{ ...evidence("explicit-helpful", "human"), scope: "tenant" }],
    [evidence("explicit-helpful", "human"), evidence("recorded-override", "recorded-decision")]
  ]) {
    const proof = correlateTurn(result, 2, result.text!, observations as OutcomeEvidence[]);
    assert.equal(proof?.iqFeedback.length, 0);
    assert.equal(proof?.iqRefs.length, 2);
  }
  assert.equal(correlateTurn(result, 2, "LOCAL", []), null);
  assert.equal(correlateTurn({ ...result, block: `${result.block}\nEXTRA` }, 2, result.text!, []), null);
  assert.equal(correlateTurn({ ...result, hits: [...result.hits, hit(`SL-${"e".repeat(32)}`, "global")] }, 2, result.text!, []), null);
  assert.equal(correlateTurn({ ...result, status: "local-only" }, 2, result.text!, []), null);
  assert.equal(correlateTurn({ ...result, hits: [hit(tenantId, "tenant")] }, 2, result.text!, []), null);
  const single = advisory();
  const duplicateBlock = single.block.replace(
    `"learningId":"${globalId}"`, `"learningId":"${globalId}","learningId":"${globalId}"`);
  assert.equal(correlateTurn({ ...single, block: duplicateBlock, text: `LOCAL\n${duplicateBlock}` },
    2, `LOCAL\n${duplicateBlock}`, []), null); // JSON last-key-wins is not delivery proof
});
test("submission projection is separately off, closed and never sends phase or tenant partition", () => {
  const result = advisory();
  const create = () => correlateTurn(result, 2, result.text!, [evidence("explicit-helpful", "human")])!;
  for (const changed of [{ featureAllowed: false }, { userOptIn: false },
    { destinationVerified: false }, { scopeVerified: false }, { version: "2.0" },
    { scope: "tenant" }, { tenantPartition: "private" }, { turn: 1 }]) {
    assert.deepEqual(projectAdmittedFeedback(create(), { ...admitted, ...changed } as typeof admitted), []);
  }
  const off = create();
  const unchanged = structuredClone(off);
  assert.deepEqual(projectAdmittedFeedback(off, null), []);
  assert.deepEqual(off, unchanged); // denial cannot rewrite local proof
  assert.deepEqual(projectAdmittedFeedback(off, admitted), []); // no backfill
  const proof = create();
  assert.equal(JSON.stringify(projectAdmittedFeedback(proof, admitted)),
    JSON.stringify([{ learningId: globalId, outcome: "helpful" }]));
  assert.deepEqual(projectAdmittedFeedback(proof, admitted), []); // no same-proof replay
  const tampered = structuredClone(proof);
  assert.deepEqual(projectAdmittedFeedback(tampered, admitted), []);
  const mutated = create();
  mutated.iqFeedback[0]!.outcome = "outdated";
  assert.deepEqual(projectAdmittedFeedback(mutated, admitted), []);
  const tenant = advisory([tenantId], "tenant");
  const tenantProof = correlateTurn(tenant, 2, tenant.text!, [{
    learningId: tenantId, turn: 2, scope: "tenant", kind: "explicit-helpful", source: "human"
  }])!;
  assert.deepEqual(projectAdmittedFeedback(tenantProof, { ...admitted, scope: "tenant" }), []);
  const tenantProof2 = correlateTurn(tenant, 2, tenant.text!, [{
    learningId: tenantId, turn: 2, scope: "tenant", kind: "explicit-helpful", source: "human"
  }])!;
  assert.deepEqual(projectAdmittedFeedback(tenantProof2,
    { ...admitted, scope: "tenant", tenantPartition: "partition-a" }),
  []);
  const tenantProof3 = correlateTurn(tenant, 2, tenant.text!, [{
    learningId: tenantId, turn: 2, scope: "tenant", kind: "explicit-helpful", source: "human"
  }])!;
  assert.deepEqual(projectAdmittedFeedback(tenantProof3,
    { ...admitted, scope: "tenant", tenantPartition: "partition-b" }), []);
});
test("closed local proof schema rejects unknown fields, wrong versions and fractional/out-of-range turns", () => {
  const schema = JSON.parse(readFileSync(new URL("../../contracts/turn-feedback.v1.schema.json", import.meta.url), "utf8"));
  const check = new Ajv2020({ strict: true }).compile(schema);
  const result = advisory();
  const proof = correlateTurn(result, 2, result.text!, [evidence("explicit-helpful", "human")])!;
  assert.equal(check(proof), true, JSON.stringify(check.errors));
  for (const invalid of [
    { ...proof, schemaVersion: "2.0" }, { ...proof, extra: "secret" },
    { ...proof, turn: 1.5 }, { ...proof, turn: 2147483648 },
    { ...proof, iqFeedback: [{ ...proof.iqFeedback[0], phase: "review" }] },
    { ...proof, iqRefs: [{ ...proof.iqRefs[0], sourceScope: "both" }] }
  ]) assert.equal(check(invalid), false);
});
test("fake rank store refuses bare, constructed and cross-scope feedback without drift", () => {
  const store = new LocalOutcomeRankStore();
  const indexed = generation();
  const entry = indexed.entries[0]!;
  const now = Date.parse(`${entry.last_verified}T00:00:00Z`) + 1000;
  assert.equal(store.feedback({ learningId: entry.id, outcome: "helpful" }, indexed, now), "unknown");
  store.setOptIn(true);
  const constructed = correlateTurn(advisory(), 2, advisory().text!, [evidence("explicit-helpful", "human")]);
  assert.equal(store.feedback({ learningId: entry.id, outcome: "helpful" }, indexed, now), "unknown");
  assert.equal(store.feedback(constructed!.iqFeedback[0]!, indexed, now), "unknown");
  assert.equal(store.feedback({ learningId: tenantId, outcome: "helpful" }, indexed, now), "unknown");
  assert.equal(store.size, 0);
  assert.equal(store.quarantined, 0);
  assert.equal(store.adjustment(entry, now), 0);
  store.setOptIn(false);
  assert.equal(store.size, 0);
  assert.equal(store.quarantined, 0);
  assert.equal(store.adjustment(entry, now), 0);
  store.setOptIn(true);
  assert.equal(store.feedback({ learningId: entry.id, outcome: "ignored" }, indexed, now), "unknown");
  assert.equal(store.adjustment(entry, now + 24 * 60 * 60 * 1000), 0);
});
