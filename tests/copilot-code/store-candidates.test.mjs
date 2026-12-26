// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// Tests for `hve-squad.mjs store candidates`: how a new Copilot Code session picks the
// squad to continue from the archives it found in OneDrive and SharePoint. One squad
// opens; several are asked about; copies of one squad count once.
// Run: node --test tests/copilot-code/*.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { buildZip, storeCandidates } from "../../copilot-code/runtime/hve-squad.mjs";

const HELPER = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..", "copilot-code", "runtime", "hve-squad.mjs");
const OD = "https://contoso-my.sharepoint.com/personal/ada_contoso_com/Documents";
const SP = "https://contoso.sharepoint.com/sites/eng/Shared%20Documents";
const storeUrl = (slug) => `${OD}/HVE%20Squad/${slug}/hve-squad-project-${slug}.zip`;
const taskUrl = (task, slug) => `${OD}/Documents/Cowork/Tasks/${task}/output/hve-squad-project-${slug}.zip`;

let seq = 0;
const root = fs.mkdtempSync(path.join(os.tmpdir(), "hve-cand-"));

/** Writes a squad archive the way a session downloads one (cloud/<n>/<name>) and returns its candidate entry. */
function archive({ slug, url = null, etag = null, created = "2026-12-20T10:00:00Z", turn = 1, updated = created, last = null, store = null, extra = "" }) {
  const decisions = `# Squad Decisions\n\n## Initialization ${created}\n\nSeeded.\n${last ? `\n## ${last}\n\nDone.\n` : ""}`;
  const entries = [
    { name: ".copilot-tracking/squad/team.md", data: Buffer.from(`# Squad Roster\n\n${slug}\n${extra}`) },
    { name: ".copilot-tracking/squad/decisions.md", data: Buffer.from(decisions) },
    { name: ".copilot-tracking/squad/state.json", data: Buffer.from(JSON.stringify({ schemaVersion: "1.4", updated, turn, mode: "interactive" })) },
  ];
  if (store) {
    const record = { schema: "hve-squad-store/1", kind: store.kind, scope: "project", access: "write", remote: { fileName: `hve-squad-project-${slug}.zip`, webUrl: store.webUrl }, updated: created };
    entries.push({ name: ".copilot-tracking/hve-squad-store.json", data: Buffer.from(JSON.stringify(record)) });
  }
  const zip = path.join(root, "cloud", String(++seq), `hve-squad-project-${slug}.zip`);
  fs.mkdirSync(path.dirname(zip), { recursive: true });
  fs.writeFileSync(zip, buildZip(entries.sort((a, b) => a.name.localeCompare(b.name)))); // the order `store pack` writes
  return { zip, url, etag };
}
const inStore = (slug, opts = {}) => archive({ slug, url: storeUrl(slug), store: { kind: "onedrive", webUrl: storeUrl(slug) }, ...opts });

test("one squad opens directly, and its pull command keeps the eTag", () => {
  const r = storeCandidates([inStore("alpha", { etag: "\"{A1},3\"", turn: 4, last: "2026-12-20T11:00:00Z Research stage complete; paused before Plan" })]);
  assert.equal(r.decision, "open");
  assert.equal(r.squad.slug, "alpha");
  assert.equal(r.squad.source, "store");
  assert.equal(r.squad.where, "OneDrive › HVE Squad/alpha");
  assert.equal(r.squad.last, "Research stage complete; paused before Plan");
  assert.deepEqual(r.pull.args.slice(0, 4), ["store", "pulled", "--root", "working/hve-squad/alpha"]);
  assert.deepEqual(r.pull.args.slice(-2), ["--etag", "\"{A1},3\""]);
});

test("copies of one squad count once, and the store copy wins over newer copies", () => {
  const r = storeCandidates([
    archive({ slug: "alpha", url: taskUrl("t1", "alpha"), turn: 2, store: { kind: "onedrive", webUrl: storeUrl("alpha") } }),
    inStore("alpha", { turn: 4 }),
    archive({ slug: "alpha", url: taskUrl("t2", "alpha"), turn: 5, store: { kind: "onedrive", webUrl: storeUrl("alpha") }, extra: "unpushed" }),
  ]);
  assert.equal(r.decision, "open");
  assert.equal(r.squads.length, 1);
  assert.equal(r.squads[0].copies, 2);
  assert.equal(r.squad.source, "store");
  assert.equal(r.squad.turn, 4);
  assert.match(r.squad.notes[0], /copy at turn 5, ahead of the store copy \(turn 4\)/);
});

test("several squads: ask with every squad, never pick one", () => {
  const r = storeCandidates([
    archive({ slug: "gamma", url: taskUrl("t3", "gamma"), updated: "2026-12-24T09:00:00Z" }),
    inStore("alpha", { updated: "2026-12-26T11:34:00Z", turn: 4, last: "Research stage complete" }),
    archive({ slug: "beta", url: `${SP}/HVE%20Squad/beta/hve-squad-project-beta.zip`, updated: "2026-12-25T08:00:00Z", store: { kind: "sharepoint", webUrl: `${SP}/HVE%20Squad/beta/hve-squad-project-beta.zip` } }),
  ]);
  assert.equal(r.decision, "ask");
  assert.equal(r.pull, undefined);
  assert.equal(r.question.header, "Squad");
  assert.deepEqual(r.question.options.map((o) => o.label), ["alpha", "beta", "gamma"]);
  assert.match(r.question.options[0].description, /^Turn 4, updated 26 Dec 2026 11:34 UTC\. Last step: Research stage complete\. OneDrive › HVE Squad\/alpha\.$/);
  assert.match(r.question.options[1].description, /SharePoint eng › Shared Documents\/HVE Squad\/beta\.$/);
  assert.match(r.question.options[2].description, /\(kept by a session\)\.$/);
  assert.deepEqual(r.choices.map((c) => c.root), ["working/hve-squad/alpha", "working/hve-squad/beta", "working/hve-squad/gamma"]);
  assert.match(r.next, /never choose for the user/);
});

test("two squads with the same name are told apart by their creation date", () => {
  const r = storeCandidates([
    inStore("hub", { created: "2026-12-26T11:00:43.4210000+00:00", turn: 4 }),
    archive({ slug: "hub", url: taskUrl("t4", "hub"), created: "2026-12-24T09:22:19Z" }),
  ]);
  assert.equal(r.decision, "ask");
  assert.equal(r.squads.length, 2);
  assert.deepEqual(r.question.options.map((o) => o.label), ["hub (created 26 Dec 2026)", "hub (created 24 Dec 2026)"]);
});

test("a squad the user names opens directly; an unknown name finds none", () => {
  const list = [inStore("alpha"), inStore("beta-api")];
  assert.equal(storeCandidates(list, { name: "Alpha" }).squad.slug, "alpha");
  assert.equal(storeCandidates(list, { name: "beta" }).squad.slug, "beta-api");
  const none = storeCandidates(list, { name: "delta" });
  assert.equal(none.decision, "none");
  assert.match(none.reason, /no squad named "delta" among the 2 found/);
  assert.equal(none.squads.length, 2);
  assert.equal(storeCandidates([]).decision, "none");
});

test("session copies: the newest turn wins, and two different copies at that turn are both offered", () => {
  const t2 = archive({ slug: "gamma", url: taskUrl("t5", "gamma"), turn: 2 });
  const t3 = archive({ slug: "gamma", url: taskUrl("t6", "gamma"), turn: 3 });
  const open = storeCandidates([t2, t3]);
  assert.equal(open.decision, "open");
  assert.equal(open.squad.turn, 3);
  const other = archive({ slug: "gamma", url: taskUrl("t7", "gamma"), turn: 3, extra: "different work" });
  const r = storeCandidates([t2, t3, other]);
  assert.equal(r.decision, "ask");
  assert.equal(r.squads.length, 1);
  assert.equal(r.squads[0].diverged, true);
  assert.deepEqual(r.question.options.map((o) => o.label), ["gamma (created 20 Dec 2026) #1", "gamma (created 20 Dec 2026) #2"]);
});

test("only a copy of a OneDrive or SharePoint squad: fetch the squad's own archive first", () => {
  const r = storeCandidates([archive({ slug: "beta", url: taskUrl("t8", "beta"), store: { kind: "sharepoint", webUrl: `${SP}/HVE%20Squad/beta/hve-squad-project-beta.zip` } })]);
  assert.equal(r.decision, "fetch");
  assert.equal(r.fetch, `${SP}/HVE%20Squad/beta/hve-squad-project-beta.zip`);
  assert.equal(r.pull, undefined);
});

test("what is not a squad archive is ignored with a reason, and nothing is written", () => {
  const pluginZip = path.join(root, "cloud", "plugin", "hve-squad-project-fake.zip");
  fs.mkdirSync(path.dirname(pluginZip), { recursive: true });
  fs.writeFileSync(pluginZip, buildZip([{ name: "manifest.json", data: Buffer.from("{}") }, { name: "skills/x/SKILL.md", data: Buffer.from("# x\n") }]));
  const good = inStore("alpha");
  const before = fs.readdirSync(root, { recursive: true }).sort();
  const r = storeCandidates([
    good,
    { ...good },
    { zip: pluginZip, url: `${OD}/x/hve-squad-project-fake.zip` },
    { zip: path.join(root, "missing.zip"), url: `${OD}/y/hve-squad-project-y.zip` },
    { zip: good.zip, url: "http://example.com/a.zip" },
    { url: `${OD}/z.zip` },
  ]);
  assert.equal(r.decision, "open");
  assert.deepEqual(r.ignored.map((i) => i.reason.split(":")[0].split(" (")[0]), [
    "listed twice", "refusing archive", "ENOENT", "url must be the https address the archive was found at", "needs zip",
  ]);
  assert.deepEqual(fs.readdirSync(root, { recursive: true }).sort(), before);
});

test("more than six squads: a free-form question with a numbered list; more than twelve archives is refused", () => {
  const many = Array.from({ length: 7 }, (_, i) => inStore(`squad-${i}`, { updated: `2026-12-1${i}T10:00:00Z` }));
  const r = storeCandidates(many);
  assert.equal(r.decision, "ask");
  assert.deepEqual(r.question.options, []);
  assert.match(r.question.question, /\n1\. squad-6: Turn 1/);
  assert.match(r.question.question, /\n7\. squad-0: /);
  assert.throws(() => storeCandidates(Array.from({ length: 13 }, () => ({ zip: "x" }))), (e) => e.code === 1 && /more than 12/.test(e.message));
});

test("CLI: store candidates prints the decision, and its pull command runs as printed", () => {
  const file = path.join(root, "candidates.json");
  fs.writeFileSync(file, JSON.stringify([inStore("delta", { etag: "\"{D4-'q'},7\"", turn: 2 })]));
  const run = spawnSync(process.execPath, [HELPER, "store", "candidates", "--candidates", file], { encoding: "utf8" });
  assert.equal(run.status, 0, run.stderr);
  const r = JSON.parse(run.stdout);
  assert.equal(r.decision, "open");
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), "hve-cand-pull-"));
  const pulled = spawnSync("sh", ["-c", `"${process.execPath}" "${HELPER}" ${r.pull.command}`], { cwd, encoding: "utf8" });
  assert.equal(pulled.status, 0, pulled.stderr);
  const status = JSON.parse(spawnSync(process.execPath, [HELPER, "store", "status", "--root", "working/hve-squad/delta"], { cwd, encoding: "utf8" }).stdout);
  assert.equal(status.squad, true);
  assert.equal(status.synced.etag, "\"{D4-'q'},7\"");
  assert.equal(status.changedSinceSync, false);
  const usage = spawnSync(process.execPath, [HELPER, "store", "candidates"], { encoding: "utf8" });
  assert.equal(usage.status, 64);
});
