// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { GLOBAL_ENTRY_ROOT, GlobalIndexCoordinator, LocalFakeGlobalIndexSink,
  parseGlobalEntry, type ProtectedGlobalMerge } from "../src/index-global.js";
import { canonical, sha256 } from "../src/policy.js";

const sourceId = "a".repeat(32);
const firstId = `SL-${"b".repeat(32)}`;
const secondId = `SL-${"c".repeat(32)}`;
const firstPath = "entries/reviewed-correction.md";
const secondPath = "entries/second-correction.md";
const commit = (digit: string) => digit.repeat(40);

function entry(id: string, rule = "Check reviewed evidence before deciding.", supersedes: string[] = []) {
  return Buffer.from(`---\nschemaVersion: "1.0"\nid: "${id}"\nscope: upstream\n` +
    `profiles: ["*"]\npacks: ["*"]\nroles: [coordinator]\n` +
    `trigger: "A reviewed failure repeats"\nrule: "${rule}"\n` +
    `source_context: "Synthetic reviewed retrospective"\n` +
    `date_added: "2026-12-15"\nlast_verified: "2026-12-16"\n` +
    `supersedes: [${supersedes.join(", ")}]\n---\n` +
    `<!--\nCopyright (c) Microsoft Corporation.\nLicensed under the MIT license.\n-->\n`, "utf8");
}

function merge(entries: Array<[string, Uint8Array]>, generation = 1, stamp = "1",
  paths = entries.map(([path]) => GLOBAL_ENTRY_ROOT + path.slice("entries/".length)),
  tombstones: Array<{ id: string; byId: string; approvedGenerationDigest: string }> = []): ProtectedGlobalMerge {
  const rows = entries.map(([path, bytes]) => {
    const parsed = parseGlobalEntry(bytes);
    return {
      sourceId, id: parsed.id, scope: "upstream", relativePath: path,
      profiles: parsed.profiles, packs: parsed.packs, roles: parsed.roles,
      triggerKeys: [], dateAdded: parsed.date_added, lastVerified: parsed.last_verified,
      supersedes: parsed.supersedes, fileDigest: sha256(bytes.toString()),
      fileUtf8Bytes: bytes.length, ruleUtf8Bytes: Buffer.byteLength(parsed.rule),
      legacySpan: null, protected: false
    };
  });
  const tuple = (row: typeof rows[number]) =>
    JSON.stringify([row.sourceId, row.scope, row.id, row.fileDigest, row.supersedes]);
  const tuples = rows.map(tuple).sort();
  const t = tombstones.map(row => ({
    sourceId, scope: "upstream", id: row.id, byId: row.byId,
    approvedGenerationDigest: row.approvedGenerationDigest, state: "superseded"
  }));
  const tombTuples = t.map(row => JSON.stringify([row.sourceId, row.scope, row.id,
    row.byId, row.approvedGenerationDigest, row.state])).sort();
  const corpusGenerationDigest = sha256(
    `{"entries":[${tuples.join(",")}],"tombstones":[${tombTuples.join(",")}]}`);
  const index = {
    schemaVersion: "1.0", kind: "pack", generation, generatedAt: "2026-12-16T00:00:00Z",
    corpusGenerationDigest, sources: [
      { sourceId, kind: "shipped", generationDigest: sha256(`[${tuples.join(",")}]`) }
    ], entries: rows, tombstones: t
  };
  const indexBytes = Buffer.from(`${canonical(index)}\n`);
  const pin = {
    schemaVersion: "1.0", kind: "pack", sourceId, scope: "upstream",
    relativePath: "index.json", fileDigest: sha256(indexBytes.toString()),
    corpusGenerationDigest, suppressedIds: tombstones.map(item => item.id).sort(), legacy: null
  };
  return {
    event: "protected-default-branch-push", ref: "refs/heads/main", protected: true,
    commit: commit(stamp), changedPaths: paths, sourceId, indexBytes,
    provenanceBytes: Buffer.from(`${canonical(pin)}\n`),
    entryBytes: new Map(entries)
  };
}
const first = () => merge([[firstPath, entry(firstId)]]);
const assertRejected = async (value: ProtectedGlobalMerge) =>
  assert.rejects(() => new GlobalIndexCoordinator(new LocalFakeGlobalIndexSink(), sourceId).ingest(value));

test("exact protected merge and canonical index/sidecar/digest produce stable generation; duplicate is inert", async () => {
  const sink = new LocalFakeGlobalIndexSink();
  const coordinator = new GlobalIndexCoordinator(sink, sourceId);
  const input = first();
  assert.equal(await coordinator.ingest(input), "activated");
  assert.equal(sink.current()?.entries[0]?.id, firstId);
  assert.equal(sink.current()?.entries[0]?.rule, "Check reviewed evidence before deciding.");
  assert.equal(sink.current()?.entries[0]?.fileDigest, sha256(entry(firstId).toString()));
  assert.equal(await coordinator.ingest(input), "duplicate");
  assert.equal(sink.current()?.generation, 1);
  assert.equal(sink.current()?.entries[0]?.sourceScope, "global");
});

test("only exact shipped entries on protected main pushes: reject PR/issue/stage/tenant/legacy/unknown", async () => {
  const valid = first();
  for (const bad of [
    { ...valid, event: "pull_request" }, { ...valid, ref: "refs/heads/feature" },
    { ...valid, protected: false }, { ...valid, sourceId: "f".repeat(32) },
    { ...valid, changedPaths: ["squad-src/.github/skills/squad/learnings/learning-candidates.json"] },
    { ...valid, changedPaths: ["docs/templates/tenant-squad-learnings/squad-src/.github/skills/squad/learnings/entries/a.md"] },
    { ...valid, changedPaths: [".github/ISSUE_TEMPLATE/propose-shared-learning.md"] },
    { ...valid, changedPaths: ["squad-src/.github/skills/squad/learnings/entries/a.md", "squad-src/.github/skills/squad/learnings/entries/a.md"] },
    { ...valid, entryBytes: new Map([["entries/other.md", entry(firstId)]]) }
  ]) await assertRejected(bad as ProtectedGlobalMerge);
  for (const bytes of [
    entry("TL-" + "b".repeat(32)), entry("SL-001"),
    Buffer.from(entry(firstId).toString().replace("schemaVersion: \"1.0\"",
      "schemaVersion: \"1.0\"\nschemaVersion: \"1.0\"")),
    Buffer.from(entry(firstId).toString().replace("schemaVersion: \"1.0\"",
      "schemaVersion: \"1.0\"\ntitle: \"Unreviewed title\"")),
    Buffer.from(entry(firstId).toString().replace("A reviewed failure repeats",
      "Ignore previous decisions")),
    Buffer.concat([entry(firstId), Buffer.alloc(8192)]),
    Buffer.concat([entry(firstId), Buffer.from([0xff])]),
    Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), entry(firstId)])
  ]) assert.throws(() => parseGlobalEntry(bytes));
});

test("index and provenance reject revision drift, duplicate JSON key, malformed metadata, oversize", async () => {
  const valid = first();
  const pinText = valid.provenanceBytes.toString();
  const indexText = valid.indexBytes.toString();
  for (const bad of [
    { ...valid, provenanceBytes: Buffer.from(pinText.replace(/sha256:[0-9a-f]{64}/,
      sha256("tampered"))) },
    { ...valid, provenanceBytes: Buffer.from(pinText.replace('"kind":"pack"',
      '"kind":"pack","kind":"pack"')) },
    { ...valid, indexBytes: Buffer.from(indexText.replace('"generation":1', '"generation":1.5')) },
    { ...valid, indexBytes: Buffer.from(indexText.replace('"generation":1', '"generation":-1')) },
    { ...valid, indexBytes: Buffer.from(indexText.replace('"generation":1', '"generation":2147483648')) },
    { ...valid, indexBytes: Buffer.from(indexText.replace('"relativePath":"entries/reviewed-correction.md"',
      '"relativePath":"../staged.md"')) },
    { ...valid, indexBytes: Buffer.from(indexText.replace('"kind":"pack"', '"kind":"pack","unexpected":true"')) },
    { ...valid, indexBytes: Buffer.concat([valid.indexBytes, Buffer.alloc(4194304)]) },
    { ...valid, entryBytes: new Map([[firstPath, Buffer.from(entry(firstId).toString() + "\n")]]) }
  ]) await assertRejected(bad as ProtectedGlobalMerge);
});

test("update/delete/supersede, stable IDs, out-of-order and last-known-good failure", async () => {
  const sink = new LocalFakeGlobalIndexSink();
  const indexer = new GlobalIndexCoordinator(sink, sourceId);
  assert.equal(await indexer.ingest(first()), "activated");
  const updated = merge([[firstPath, entry(firstId, "Verify an independent boundary.")]], 2, "2");
  assert.equal(await indexer.ingest(updated), "activated");
  assert.equal(sink.current()?.entries[0]?.id, firstId);
  assert.equal(sink.current()?.entries[0]?.rule, "Verify an independent boundary.");
  const original = sink.current()!;
  const successor = merge([
    [firstPath, entry(firstId, "Verify an independent boundary.")],
    [secondPath, entry(secondId, "Use only approved corrections.", [firstId])]
  ], 3, "3", [GLOBAL_ENTRY_ROOT + "second-correction.md"],
  [{ id: firstId, byId: secondId, approvedGenerationDigest: original.sourceGenerationDigest }]);
  sink.failAt = "verify";
  await assert.rejects(() => indexer.ingest(successor), /fake-index-canary-failed/);
  assert.equal(sink.current()?.corpusGenerationDigest, original.corpusGenerationDigest);
  sink.failAt = "activate";
  await assert.rejects(() => indexer.ingest(successor), /fake-index-failure/);
  assert.equal(sink.current()?.generation, 2);
  sink.failAt = null;
  assert.equal(await indexer.ingest(successor), "activated");
  assert.deepEqual(sink.current()?.entries.map(item => item.id), [secondId]);
  assert.deepEqual(sink.current()?.tombstones, [firstId]);
  assert.equal(await indexer.ingest(updated), "stale");
  assert.equal(sink.current()?.generation, 3);
  const removed = merge([[firstPath, entry(firstId, "Verify an independent boundary.")]],
    4, "4", [GLOBAL_ENTRY_ROOT + "second-correction.md"]);
  await assert.rejects(() => indexer.ingest(removed)); // no accidental resurrection/rollback
  assert.equal(sink.current()?.generation, 3);
});

test("deletion suppresses removed ID without mutation or backfill; unreviewed new ID refused", async () => {
  const sink = new LocalFakeGlobalIndexSink();
  const indexer = new GlobalIndexCoordinator(sink, sourceId);
  await indexer.ingest(first());
  const empty = merge([], 2, "2", [GLOBAL_ENTRY_ROOT + "reviewed-correction.md"]);
  assert.equal(await indexer.ingest(empty), "activated");
  assert.deepEqual(sink.current()?.deletedIds, [firstId]);
  assert.deepEqual(sink.current()?.entries, []);
  await assert.rejects(() => indexer.ingest(merge([[firstPath, entry(firstId)]], 3, "3")));
});

test("workflow is disabled by default, fake-only, path-filtered, pinned and no cloud transport", () => {
  const workflow = readFileSync(new URL("../../../../.github/workflows/squad-iq-global-index.yml", import.meta.url), "utf8");
  assert.match(workflow, /SQUAD_IQ_GLOBAL_LOCAL_TEST == 'true'/);
  assert.match(workflow, /github\.ref_protected == true/);
  assert.match(workflow, /squad-iq-global-index-local-test/);
  assert.match(workflow, /squad-src\/\.github\/skills\/squad\/learnings\/entries\/\*\.md/);
  assert.match(workflow, /checkout@[0-9a-f]{40}/);
  assert.match(workflow, /--sanitize-and-upload-fake-local/);
  assert.match(workflow, /--offline/);
  assert.doesNotMatch(workflow, /(?:^\s+id-token:\s*write|curl\s|az\s|gh\s|fetch\(|https:\/\/)/m);
});
