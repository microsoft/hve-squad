// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// End-to-end tests for the Node ports of the upstream state writers and for the
// squad store, run against a package built from a real plugin output.
// Run: HVE_SQUAD_PLUGIN_DIR=<built plugin> node --test tests/copilot-code/*.test.mjs

import { test, before } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { buildPackage } from "../../scripts/build-copilot-code-package.mjs";

const PLUGIN = process.env.HVE_SQUAD_PLUGIN_DIR;
const skip = !PLUGIN && "set HVE_SQUAD_PLUGIN_DIR to a built plugin";
const tmp = (p) => fs.mkdtempSync(path.join(os.tmpdir(), `hve-cw-${p}-`));
let helper;
const H = (...args) => spawnSync(process.execPath, [helper, ...args], { encoding: "utf8" });
const json = (r) => { const t = r.stdout.trim(); try { return JSON.parse(t); } catch { return JSON.parse(t.split("\n").filter((l) => l.startsWith("{")).pop()); } };
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
const write = (root, rel, text) => { const p = path.join(root, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text); return p; };

before(() => {
  if (!PLUGIN) return;
  const out = tmp("pkg");
  buildPackage({ pluginDir: PLUGIN, outDir: out });
  helper = path.join(out, "stage", "skills", "hve-squad", "scripts", "hve-squad.mjs");
});

function initSquad(project, extra = {}) {
  const x = tmp("x");
  const choices = { confirmed: true, squadRoot: ".copilot-tracking/squad", runId: "run-01", profile: "default", naming: "aliases", notify: { approvalChannel: "in-chat", enabled: false }, sessionModel: "auto", ...extra };
  write(x, "choices.json", JSON.stringify(choices));
  const prep = H("init-context", "--choices", path.join(x, "choices.json"), "--payload", path.join(x, "payload.json"));
  assert.equal(prep.status, 0, prep.stderr);
  const init = H("init", "--root", project, "--payload", path.join(x, "payload.json"));
  assert.equal(init.status, 0, init.stderr);
  return { x, receipt: json(init) };
}

test("init publishes a verified squad tree with seeded rates and an initialization ledger", { skip }, () => {
  const project = tmp("init");
  const { receipt } = initSquad(project);
  assert.equal(receipt.status, "PASS");
  assert.equal(receipt.ledgerCheck, "PASS");
  assert.deepEqual(receipt.actors, ["coordinator"]);
  const sq = path.join(project, ".copilot-tracking", "squad");
  for (const f of ["team.md", "routing.md", "decisions.md", "notifications.md", "state.json", "consumption.md", "consumption-rates.md", "history/Squad Scribe.md"]) assert.ok(fs.existsSync(path.join(sq, f)), f);
  const state = fs.readFileSync(path.join(sq, "state.json"), "utf8");
  assert.match(state, /"reserveMultiplier": 3\.0/, "raw number text is kept");
  assert.equal(JSON.parse(state).turn, 1);
  assert.match(fs.readFileSync(path.join(sq, "consumption.md"), "utf8"), /^n\/a \(initialization\)\./m);
  assert.match(fs.readFileSync(path.join(sq, "team.md"), "utf8"), /\| researcher \| Alpha \| Squad Researcher \|/);
  const again = H("init", "--root", project, "--payload", path.join(initSquad(tmp("other")).x, "payload.json"));
  assert.equal(again.status, 1, "re-init of an existing root writes nothing");
  assert.equal(H("ledger", "--root", project, "--check", "--expected-history-counts", "Squad Scribe=1").status, 0);
});

test("handoff appends history, advances state, derives consumption and passes the ledger check", { skip }, () => {
  const project = tmp("ho");
  const { x } = initSquad(project);
  const sq = path.join(project, ".copilot-tracking", "squad");
  sleep(1100);
  write(project, ".copilot-tracking/research/2026-12-24/topic.md", "# Topic\n");
  sleep(1100); // hand-off stamps are whole seconds: keep this file older than turn 2's stamp
  write(x, "h1.json", JSON.stringify({ runId: "run-01", historyRecords: [{ agent: "Squad Researcher", request: "Survey the topic.", deliverable: ".copilot-tracking/research/2026-12-24/topic.md", outcome: "Survey complete.", internalToolCalls: 14 }], decision: { title: "Pick option A", rationale: "Fits.", adrNoted: false }, stateAdvance: { activeRoles: ["Squad Researcher"] } }));
  const r = H("handoff", "--squad-root", sq, "--payload", path.join(x, "h1.json"), "--quiet");
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(json(r), { status: "written", turn: 2, dispatchEntries: 1, historyCounts: { "Squad Researcher": 1, "Squad Scribe": 2 }, ledgerCheck: "PASS" });
  const hist = fs.readFileSync(path.join(sq, "history", "Squad Researcher.md"), "utf8");
  assert.match(hist, /^# History: Squad Researcher$/m);
  assert.match(hist, /"model": "unknown",\n  "model_source": "unresolved",/);
  assert.match(hist, /"internal_turns": 14,/, "reported tool calls raise the estimator turns");
  assert.match(fs.readFileSync(path.join(sq, "decisions.md"), "utf8"), /^## \S+Z Pick option A$/m);
  const state = JSON.parse(fs.readFileSync(path.join(sq, "state.json"), "utf8"));
  assert.equal(state.turn, 2);
  assert.deepEqual(state.activeRoles, ["Squad Researcher"]);
  assert.ok(state.currentRun.estCostUsd > 0);
  // A replayed payload (its recorded turn) writes nothing.
  write(x, "h1-replay.json", JSON.stringify({ ...JSON.parse(fs.readFileSync(path.join(x, "h1.json"), "utf8")), turn: 2 }));
  const replay = H("handoff", "--squad-root", sq, "--payload", path.join(x, "h1-replay.json"), "--quiet");
  assert.equal(replay.status, 1);
  assert.match(replay.stderr, /must equal state\.json turn \+ 1/);
  // Single-dispatch mode builds the same payload; a stale deliverable is refused.
  const stale = H("handoff", "--squad-root", sq, "--run-id", "run-01", "--agent", "Squad Lead", "--request", "Plan.", "--deliverable", ".copilot-tracking/research/2026-12-24/topic.md", "--outcome", "Plan.", "--quiet");
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /last modified before this turn began/);
  sleep(1100);
  write(project, ".copilot-tracking/plans/plan.md", "# Plan\n");
  const single = H("handoff", "--squad-root", sq, "--run-id", "run-01", "--agent", "Squad Lead", "--request", "Plan the work.", "--deliverable", ".copilot-tracking/plans/plan.md", "--outcome", "Plan written.", "--quiet");
  assert.equal(single.status, 0, single.stderr);
  assert.equal(json(single).turn, 3);
  assert.equal(H("ledger", "--squad-root", sq, "--check", "--expected-history-counts", "Squad Scribe=3;Squad Researcher=1;Squad Lead=1").status, 0);
});

test("handoff refusals: secret-like text and unsupported features go to the cold path; bad input writes nothing", { skip }, () => {
  const project = tmp("ref");
  const { x } = initSquad(project);
  const sq = path.join(project, ".copilot-tracking", "squad");
  const before = fs.readFileSync(path.join(sq, "state.json"));
  sleep(1100);
  write(project, ".copilot-tracking/research/r.md", "# R\n");
  const base = { runId: "run-01", historyRecords: [{ agent: "Squad Researcher", request: "Look.", deliverable: ".copilot-tracking/research/r.md", outcome: "Done." }], stateAdvance: { activeRoles: ["Squad Researcher"] } };
  write(x, "secret.json", JSON.stringify({ ...base, historyRecords: [{ ...base.historyRecords[0], outcome: "token: abcdefghijklmnopqrstu" }] }));
  assert.equal(H("handoff", "--squad-root", sq, "--payload", path.join(x, "secret.json")).status, 2);
  write(x, "unknown-agent.json", JSON.stringify({ ...base, historyRecords: [{ ...base.historyRecords[0], agent: "Nobody" }] }));
  assert.equal(H("handoff", "--squad-root", sq, "--payload", path.join(x, "unknown-agent.json")).status, 2);
  write(x, "closed.json", JSON.stringify({ ...base, extra: 1 }));
  assert.equal(H("handoff", "--squad-root", sq, "--payload", path.join(x, "closed.json")).status, 1);
  write(x, "missing.json", JSON.stringify({ ...base, historyRecords: [{ ...base.historyRecords[0], deliverable: "nope.md" }] }));
  assert.equal(H("handoff", "--squad-root", sq, "--payload", path.join(x, "missing.json")).status, 1);
  assert.ok(fs.readFileSync(path.join(sq, "state.json")).equals(before), "refusals leave state untouched");
  assert.equal(fs.existsSync(path.join(sq, "history", "Squad Researcher.md")), false);
});

test("ledger still attributes history under a retired name after the roster is rewritten", { skip }, (t) => {
  const project = tmp("retired");
  initSquad(project, { profile: "security" });
  const sq = path.join(project, ".copilot-tracking", "squad");
  const team = path.join(sq, "team.md");
  const current = fs.readFileSync(team, "utf8");
  const retired = current.replace(/^(\| security \|[^|]*\| )Squad Security /m, "$1Security Planner ");
  // The published stable plugin may predate the role charters.
  if (retired === current) return t.skip("plugin has no role charters");
  fs.writeFileSync(team, retired);
  const consumption = { model: "unknown", model_source: "unresolved", priced_as: "Claude Sonnet 5.5", model_tier: "default", internal_turns: 10, input_tokens: 136000, cached_tokens: 544000, cache_write_tokens: 86000, output_tokens: 15000, basis: "estimated" };
  write(sq, "history/Security Planner.md", `# History: Security Planner\n\n### 2026-12-24T10:00:00Z Assess\n\n* Turn: 2\n* Request: Assess\n* Outcome: Reviewed.\n\n#### Consumption\n\n\`\`\`json\n${JSON.stringify(consumption, null, 2)}\n\`\`\`\n`);
  assert.equal(H("ledger", "--squad-root", sq, "--write").status, 0);
  fs.writeFileSync(team, current); // the roster after Doctor's legacy-roster repair
  const check = H("ledger", "--squad-root", sq, "--check");
  assert.equal(check.status, 0, check.stdout + check.stderr);
});

test("verdict appends a council verdict with the derived synthesis and a stable Decision Ref", { skip }, () => {
  const project = tmp("v");
  const { x } = initSquad(project);
  const sq = path.join(project, ".copilot-tracking", "squad");
  write(x, "v.json", JSON.stringify({ kind: "council", topicId: "pick-a", topic: "Pick A", proposalRef: "plans/p.md", membersDispatched: ["tester"], membersNotProposed: [], findings: [{ role: "tester", verdict: "Approve", risk: "Risk: High", blockingIssues: [], conditions: [], suggestedFollowUps: [] }] }));
  const r = H("verdict", "--squad-root", sq, "--payload", path.join(x, "v.json"), "--quiet");
  assert.equal(r.status, 0, r.stderr);
  const receipt = json(r);
  assert.equal(receipt.label, "Stop", "Risk: High forces Stop (most restrictive wins)");
  assert.match(receipt.decisionRef, /^\.copilot-tracking\/squad\/decisions\.md#council-verdict-\d{4}-\d{2}-\d{2}t\d+-pick-a$/);
  assert.match(fs.readFileSync(path.join(sq, "decisions.md"), "utf8"), /\* Permits Implementation Dispatch: no \(Stop\)/);
  assert.equal(H("verdict", "--squad-root", sq, "--payload", path.join(x, "v.json")).status, 0, "a later timestamp is a new verdict");
  write(x, "bad.json", JSON.stringify({ kind: "intake", topicId: "x", topic: "x" }));
  assert.equal(H("verdict", "--squad-root", sq, "--payload", path.join(x, "bad.json")).status, 1);
});

test("store: two sessions share one remote archive; a late push merges by replaying its writes", { skip }, () => {
  const a = tmp("A");
  initSquad(a);
  const cloud = tmp("cloud");
  const remote = path.join(cloud, "remote.zip");
  assert.equal(H("store", "set", "--root", a, "--kind", "sharepoint", "--drive-id", "drive_1", "--folder-url", "https://contoso.sharepoint.com/sites/eng/Shared%20Documents/HVE%20Squad/a").status, 0);
  assert.equal(H("store", "pack", "--root", a, "--out", remote).status, 0);
  assert.equal(H("store", "pushed", "--root", a, "--zip", remote).status, 0);
  const b = tmp("B");
  fs.copyFileSync(remote, path.join(cloud, "b.zip"));
  assert.equal(H("store", "pulled", "--root", b, "--zip", path.join(cloud, "b.zip")).status, 0);
  sleep(1100);
  write(b, ".copilot-tracking/research/b.md", "# B\n");
  assert.equal(H("handoff", "--root", b, "--run-id", "run-01", "--agent", "Squad Researcher", "--request", "B research.", "--deliverable", ".copilot-tracking/research/b.md", "--outcome", "B done.", "--quiet").status, 0);
  assert.equal(H("store", "pack", "--root", b, "--out", remote).status, 0);
  sleep(1100);
  write(a, ".copilot-tracking/plans/a.md", "# A\n");
  assert.equal(H("handoff", "--root", a, "--run-id", "run-01", "--agent", "Squad Lead", "--request", "A plan.", "--deliverable", ".copilot-tracking/plans/a.md", "--outcome", "A done.", "--quiet").status, 0);
  assert.equal(json(H("store", "journal", "--root", a)).pending.length, 1);
  const merged = H("store", "merge", "--root", a, "--remote", remote);
  assert.equal(merged.status, 0, merged.stdout + merged.stderr);
  const m = JSON.parse(merged.stdout);
  assert.equal(m.status, "merged");
  assert.equal(m.replayed.length, 1);
  assert.equal(m.ledgerCheck, "PASS");
  const sq = path.join(a, ".copilot-tracking", "squad");
  assert.equal(JSON.parse(fs.readFileSync(path.join(sq, "state.json"), "utf8")).turn, 3, "B's turn 2, then A's replayed turn 3");
  assert.ok(fs.existsSync(path.join(a, ".copilot-tracking", "research", "b.md")));
  assert.ok(fs.existsSync(path.join(a, ".copilot-tracking", "plans", "a.md")));
  assert.equal(H("ledger", "--root", a, "--check", "--expected-history-counts", "Squad Scribe=3;Squad Researcher=1;Squad Lead=1").status, 0);
  // A cold write cannot be replayed: the merge asks.
  assert.equal(H("store", "pack", "--root", a, "--out", remote).status, 0);
  assert.equal(H("store", "pushed", "--root", a, "--zip", remote).status, 0);
  fs.copyFileSync(remote, path.join(cloud, "c.zip"));
  const c = tmp("C");
  assert.equal(H("store", "pulled", "--root", c, "--zip", path.join(cloud, "c.zip")).status, 0);
  fs.appendFileSync(path.join(c, ".copilot-tracking", "squad", "notifications.md"), "\n## C note\n");
  assert.equal(H("store", "pack", "--root", c, "--out", remote).status, 0);
  H("store", "mark-cold", "--root", a, "--what", "roster refresh");
  fs.appendFileSync(path.join(sq, "notifications.md"), "\n## A note\n");
  const ask = H("store", "merge", "--root", a, "--remote", remote);
  assert.equal(ask.status, 5);
  assert.equal(JSON.parse(ask.stdout).status, "needs-decision");
  const keepTheirs = JSON.parse(H("store", "merge", "--root", a, "--remote", remote, "--prefer", "remote").stdout);
  assert.equal(keepTheirs.status, "merged");
  assert.match(fs.readFileSync(path.join(sq, "notifications.md"), "utf8"), /C note/);
  assert.equal(json(H("store", "journal", "--root", a)).pending.length, 0);
});

test("store refuses archives that are not squad projects or that carry sync state", { skip }, () => {
  const p = tmp("S");
  initSquad(p);
  const cloud = tmp("cl");
  const zip = path.join(cloud, "x.zip");
  H("store", "set", "--root", p, "--kind", "local");
  H("store", "pack", "--root", p, "--out", zip);
  const notSquad = tmp("N");
  write(notSquad, "manifest.json", "{}");
  H("pack", "--root", notSquad, "--out", path.join(cloud, "plugin.zip"));
  assert.equal(H("store", "pulled", "--root", tmp("D"), "--zip", path.join(cloud, "plugin.zip")).status, 1);
  assert.equal(H("store", "pulled", "--root", tmp("E"), "--zip", zip).status, 0);
});
