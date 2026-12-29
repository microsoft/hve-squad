// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// Parity between the Node writers shipped in the Copilot Code helper and the
// upstream PowerShell writers they port: Get-SquadInitContext, Initialize-Squad
// -Direct, Write-SquadHandoff (payload and single-dispatch), Write-SquadVerdict
// and Measure-SquadLedger.
//
// Each implementation runs the same scenario in its own fresh project. The two
// .copilot-tracking trees must then match byte for byte once wall-clock values are
// masked: timestamps, the timestamp slug in Decision Refs, and the ledger's entry
// identities (hashes of timestamped headings, masked to their count). Identities
// are still verified: each side's ledger -Check runs on the other side's tree, and
// -Check recomputes every identity from the history headings.
//
// Model attribution is pinned with passedModel on both sides. Without it the two
// builds differ on purpose: the upstream writer records an agent file's `model:`
// pin (agent-pinned) because GitHub Copilot applies it, while Copilot Code's
// subagents do not apply agent pins, so the Node writer records unknown/unresolved.
//
// Needs pwsh 7.4+ and HVE_SQUAD_PLUGIN_DIR pointing at a built plugin that ships
// skills/squad/scripts (the `plugin` branch); skipped otherwise. Set
// HVE_SQUAD_PARITY_REFERENCE=node to run the harness with Node on both sides: that
// self-tests the masking where pwsh is not available.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { buildPackage } from "../../scripts/build-copilot-code-package.mjs";

const PLUGIN = process.env.HVE_SQUAD_PLUGIN_DIR ? path.resolve(process.env.HVE_SQUAD_PLUGIN_DIR) : "";
const SCRIPTS = PLUGIN && path.join(PLUGIN, "skills", "squad", "scripts");
const SELF_TEST = process.env.HVE_SQUAD_PARITY_REFERENCE === "node";
const hasPwsh = () => spawnSync("pwsh", ["-NoProfile", "-NonInteractive", "-Command", "exit 0"], { encoding: "utf8" }).status === 0;
const skip = !PLUGIN ? "set HVE_SQUAD_PLUGIN_DIR to a built plugin"
  : SELF_TEST ? false
    : !fs.existsSync(path.join(SCRIPTS, "Write-SquadHandoff.ps1")) ? "the plugin has no skills/squad/scripts"
      : !hasPwsh() ? "pwsh is not installed"
        : false;

const tmp = (p) => fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), `hve-parity-${p}-`)));
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
let helper;
let copilotHome;

before(() => {
  if (skip) return;
  const out = tmp("pkg");
  buildPackage({ pluginDir: PLUGIN, outDir: out });
  helper = path.join(out, "stage", "skills", "hve-squad", "scripts", "hve-squad.mjs");
  copilotHome = tmp("home"); // no Copilot session logs: -SessionLog auto falls back to estimates
});

function env() {
  const e = { ...process.env, COPILOT_HOME: copilotHome };
  delete e.COPILOT_AGENT_SESSION_ID;
  return e;
}

/** One writer call, spelled for each implementation. */
function run(side, call) {
  const r = side.impl === "pwsh"
    ? spawnSync("pwsh", ["-NoProfile", "-NonInteractive", "-File", path.join(SCRIPTS, call.ps[0]), ...call.ps.slice(1)], { encoding: "utf8", env: env() })
    : spawnSync(process.execPath, [helper, ...call.node], { encoding: "utf8", env: env() });
  assert.equal(r.status, 0, `${side.impl} ${call.ps[0]} exited ${r.status}\n${r.stdout}\n${r.stderr}`);
  return r;
}

const calls = {
  initContext: (s) => ({ ps: ["Get-SquadInitContext.ps1", "-RepoRoot", s.project, "-ChoicesPath", s.choices, "-PayloadPath", s.payload], node: ["init-context", "--choices", s.choices, "--payload", s.payload] }),
  init: (s) => ({ ps: ["Initialize-Squad.ps1", "-PayloadPath", s.payload, "-RepoRoot", s.project, "-Direct"], node: ["init", "--root", s.project, "--payload", s.payload] }),
  handoff: (s, payload) => ({ ps: ["Write-SquadHandoff.ps1", "-SquadRoot", s.squad, "-PayloadPath", payload, "-Quiet"], node: ["handoff", "--squad-root", s.squad, "--payload", payload, "--quiet"] }),
  single: (s, a) => ({
    ps: ["Write-SquadHandoff.ps1", "-SquadRoot", s.squad, "-RunId", a.runId, "-Agent", a.agent, "-Request", a.request, "-Deliverable", a.deliverable, "-Outcome", a.outcome, "-PassedModel", a.passedModel, "-Quiet"],
    node: ["handoff", "--squad-root", s.squad, "--run-id", a.runId, "--agent", a.agent, "--request", a.request, "--deliverable", a.deliverable, "--outcome", a.outcome, "--passed-model", a.passedModel, "--quiet"],
  }),
  verdict: (s, payload) => ({ ps: ["Write-SquadVerdict.ps1", "-SquadRoot", s.squad, "-PayloadPath", payload, "-Quiet"], node: ["verdict", "--squad-root", s.squad, "--payload", payload, "--quiet"] }),
  check: (squad, counts) => ({ ps: ["Measure-SquadLedger.ps1", "-SquadRoot", squad, "-Check", "-ExpectedHistoryCounts", counts], node: ["ledger", "--squad-root", squad, "--check", "--expected-history-counts", counts] }),
};

/** Masks the values that depend on when and where a writer ran. */
export function mask(text, roots = []) {
  let t = text;
  for (const r of roots) t = t.split(r).join("<root>");
  return t
    .replace(/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,7})?(?:Z|[+-]\d{2}:\d{2})/g, "<ts>")
    .replace(/\d{4}-\d{2}-\d{2}t\d{6,}/g, "<ts-slug>")
    .replace(/identities: ([0-9a-f]{8}(?:,[0-9a-f]{8})*)/g, (_, ids) => `identities: <${ids.split(",").length}>`);
}

function tree(root) {
  const files = new Map();
  const walk = (dir) => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      const p = path.join(dir, e.name);
      if (e.isDirectory()) walk(p);
      else files.set(path.relative(root, p).split(path.sep).join("/"), fs.readFileSync(p, "utf8"));
    }
  };
  if (fs.existsSync(root)) walk(root);
  return files;
}

/** Empty lists mean the two .copilot-tracking trees match after masking. */
function compareTrees(ref, cand) {
  const a = tree(path.join(ref.project, ".copilot-tracking"));
  const b = tree(path.join(cand.project, ".copilot-tracking"));
  // Team learnings are not in the Copilot Code build, so only the PowerShell writers note them.
  for (const k of a.keys()) if (k.startsWith("squad/learnings/")) a.delete(k);
  const report = { onlyReference: [], onlyCandidate: [], differing: [] };
  for (const k of a.keys()) if (!b.has(k)) report.onlyReference.push(k);
  for (const k of b.keys()) if (!a.has(k)) report.onlyCandidate.push(k);
  for (const [file, text] of a) {
    if (!b.has(file)) continue;
    const x = mask(text, [ref.project, ref.x]).split("\n");
    const y = mask(b.get(file), [cand.project, cand.x]).split("\n");
    let at = x.findIndex((line, n) => line !== y[n]);
    if (at < 0 && x.length !== y.length) at = x.length;
    if (at >= 0) report.differing.push({ file, line: at + 1, reference: x[at] ?? "<end of file>", candidate: y[at] ?? "<end of file>" });
  }
  return report;
}

const receipt = (side, r) => {
  const line = r.stdout.trim().split(/\r?\n/).filter((l) => l.startsWith("{")).pop();
  assert.ok(line, `${side.impl}: no JSON receipt on stdout\n${r.stdout}`);
  const parsed = JSON.parse(mask(line, [side.project, side.x]));
  if (side.impl === "pwsh") delete parsed.learningsPending;
  return parsed;
};

test("mask hides wall-clock values and keeps everything else", () => {
  const text = "## Council Verdict 2026-12-24T10:20:30.2120000+00:00 pick-a\n#council-verdict-2026-12-24t10203021200000000-pick-a\n### 2026-12-24T10:19:52Z Survey\nidentities: 58371472,e97abf25\nturn 2 cost 0.8485";
  assert.equal(mask(text), "## Council Verdict <ts> pick-a\n#council-verdict-<ts-slug>-pick-a\n### <ts> Survey\nidentities: <2>\nturn 2 cost 0.8485");
  assert.equal(mask("/tmp/a/x.md", ["/tmp/a"]), "<root>/x.md");
});

test(`Node writers match the ${SELF_TEST ? "Node (self-test)" : "upstream PowerShell"} writers after masking`, { skip }, async (t) => {
  const side = (impl, label) => {
    const project = tmp(label);
    const x = tmp(`${label}-x`);
    return { impl, project, x, squad: path.join(project, ".copilot-tracking", "squad"), choices: path.join(x, "choices.json"), payload: path.join(x, "init-payload.json") };
  };
  const ref = side(SELF_TEST ? "node" : "pwsh", "ref");
  const cand = side("node", "node");
  const both = (fn) => [ref, cand].map((s) => fn(s));
  const write = (rel, text) => both((s) => { const p = path.join(s.project, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text); });
  const transport = (name, value) => both((s) => { const p = path.join(s.x, name); fs.writeFileSync(p, JSON.stringify(value, null, 2)); return p; });
  const sameTree = () => assert.deepEqual(compareTrees(ref, cand), { onlyReference: [], onlyCandidate: [], differing: [] });

  await t.test("init-context builds the same Init payload", () => {
    transport("choices.json", { confirmed: true, squadRoot: ".copilot-tracking/squad", runId: "run-parity", profile: "default", naming: "aliases", notify: { approvalChannel: "in-chat", enabled: false }, sessionModel: "auto" });
    both((s) => run(s, calls.initContext(s)));
    assert.deepEqual(JSON.parse(fs.readFileSync(cand.payload, "utf8")), JSON.parse(fs.readFileSync(ref.payload, "utf8")));
  });

  await t.test("Initialize-Squad -Direct writes the same squad tree", () => {
    const [r, c] = both((s) => receipt(s, run(s, calls.init(s))));
    assert.deepEqual(c, r);
    sameTree();
  });

  await t.test("payload hand-off appends the same history, decision, state and ledger", () => {
    sleep(1100);
    write(".copilot-tracking/research/parity/topic.md", "# Topic\n");
    sleep(1100);
    const payloads = transport("handoff-1.json", {
      runId: "run-parity",
      historyRecords: [{ agent: "Squad Researcher", request: "Survey the topic.", deliverable: ".copilot-tracking/research/parity/topic.md", outcome: "Survey complete.", passedModel: "claude-sonnet-5.5", internalToolCalls: 14 }],
      decision: { title: "Pick option A", rationale: "Fits the constraints.", adrNoted: false },
      stateAdvance: { activeRoles: ["Squad Researcher"] },
    });
    const [r, c] = [ref, cand].map((s, i) => receipt(s, run(s, calls.handoff(s, payloads[i]))));
    assert.deepEqual(c, r);
    sameTree();
  });

  await t.test("single-dispatch hand-off matches", () => {
    sleep(1100);
    write(".copilot-tracking/plans/parity/plan.md", "# Plan\n");
    sleep(1100);
    const a = { runId: "run-parity", agent: "Squad Lead", request: "Plan the work.", deliverable: ".copilot-tracking/plans/parity/plan.md", outcome: "Plan written.", passedModel: "claude-sonnet-5.5" };
    const [r, c] = both((s) => receipt(s, run(s, calls.single(s, a))));
    assert.deepEqual(c, r);
    sameTree();
  });

  await t.test("council verdict matches", () => {
    const payloads = transport("verdict.json", {
      kind: "council", topicId: "pick-a", topic: "Pick option A", proposalRef: ".copilot-tracking/plans/parity/plan.md",
      membersDispatched: ["tester"], membersNotProposed: [],
      findings: [{ role: "tester", verdict: "Conditional", risk: "Risk: Medium", blockingIssues: [], conditions: ["Add a rollback step."], suggestedFollowUps: ["Track the rollback drill."] }],
    });
    const [r, c] = [ref, cand].map((s, i) => receipt(s, run(s, calls.verdict(s, payloads[i]))));
    assert.deepEqual(c, r);
    sameTree();
  });

  const chartered = !SELF_TEST && fs.existsSync(path.join(PLUGIN, "skills", "squad", "references", "role-charters.json"));
  await t.test("a shared agent without a Member Name matches", { skip: !chartered && "plugin has no role charters" }, () => {
    both((s) => {
      const team = path.join(s.squad, "team.md");
      const text = fs.readFileSync(team, "utf8")
        .replace(/^\| researcher \| [^|]* \|/m, "| researcher |  |")
        .replace(/^(\| researcher \|[^\n]*)$/m, "$1\n| analyst |  | Squad Analyst | — | Business requirements | runSubagent / task | default | .copilot-tracking/plans/ |");
      fs.writeFileSync(team, text);
    });
    sleep(1100);
    write(".copilot-tracking/plans/parity/brd.md", "# BRD\n");
    write(".copilot-tracking/research/parity/transcript.md", "# Transcript\n");
    sleep(1100);
    const payloads = transport("handoff-shared.json", {
      runId: "run-parity",
      historyRecords: [
        { agent: "Squad Analyst", request: "Draft the requirements.", deliverable: ".copilot-tracking/plans/parity/brd.md", outcome: "Draft written.", passedModel: "claude-sonnet-5.5", internalToolCalls: 5 },
        { agent: "Squad Analyst", request: "Mine the transcript.", deliverable: ".copilot-tracking/research/parity/transcript.md", outcome: "Extracted.", selectionCue: "Meeting-transcript mining", passedModel: "claude-sonnet-5.5", internalToolCalls: 3 },
      ],
      stateAdvance: { activeRoles: ["Squad Analyst"] },
    });
    const [r, c] = [ref, cand].map((s, i) => receipt(s, run(s, calls.handoff(s, payloads[i]))));
    assert.deepEqual(c, r);
    sameTree();
    const ledger = fs.readFileSync(path.join(cand.squad, "consumption.md"), "utf8");
    assert.match(ledger, /\| analyst \|\s*\| Squad Analyst \|/);
    assert.match(ledger, /\| researcher \|\s*\| Squad Analyst \|/);
  });

  await t.test("each ledger check accepts the other implementation's tree", () => {
    const counts = `Squad Scribe=${chartered ? 4 : 3};Squad Researcher=1;Squad Lead=1${chartered ? ";Squad Analyst=2" : ""}`;
    run(ref, calls.check(cand.squad, counts));
    run(cand, calls.check(ref.squad, counts));
  });
});
