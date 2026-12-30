// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// Tests for the Copilot Code package build and its shipped runtime helper.
// Run: node --test tests/copilot-code/*.test.mjs
// The full build against the real plugin output runs when HVE_SQUAD_PLUGIN_DIR
// points at a GitHub Copilot plugin build (the `plugin` branch layout).

import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import {
  assignmentClasses, buildPackage, parseFrontmatter, referencedSkills, renderBundle, resolveChannel, selectFiles, uuidv5,
} from "../../scripts/build-copilot-code-package.mjs";
import {
  buildZip, checkSquad, headingsOf, normalizeRef, parseTables, readZip, scanText, sliceSection,
} from "../../copilot-code/runtime/hve-squad.mjs";

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
const HELPER = path.join(REPO, "copilot-code", "runtime", "hve-squad.mjs");
const tmp = (p) => fs.mkdtempSync(path.join(os.tmpdir(), `hve-cc-${p}-`));
const write = (root, rel, text) => {
  const p = path.join(root, rel);
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, text);
};
const run = (args, opts = {}) => spawnSync(process.execPath, [HELPER, ...args], { encoding: "utf8", ...opts });

test("uuidv5 matches the RFC 4122 reference vector", () => {
  assert.equal(uuidv5("6ba7b810-9dad-11d1-80b4-00c04fd430c8", "www.example.com"), "2ed6657d-e927-568b-95e1-2665a8aea6a2");
});

test("resolveChannel follows publish-plugin.yml versions and keeps preview versions rising", () => {
  assert.deepEqual(resolveChannel("0.23.1"), { channel: "stable", manifestVersion: "0.23.1", label: "" });
  assert.deepEqual(resolveChannel("0.23.1-pre.run.32"), { channel: "preview", manifestVersion: "0.23.1032", label: "pre.run.32" });
  assert.deepEqual(resolveChannel("0.24.0-preview.run.7"), { channel: "preview", manifestVersion: "0.24.7", label: "preview.run.7" });
  assert.throws(() => resolveChannel("0.24.0-pre.run.7", "stable"), /stable channel needs a released/);
  assert.throws(() => resolveChannel("0.23.1", "preview"), /preview channel needs a preview plugin version/);
  assert.throws(() => resolveChannel("0.24.0-pre"), /no run number/);
  // Later publishes of the same channel always get a higher manifest version.
  const seq = ["0.23.1-pre.run.32", "0.23.1-pre.run.33", "0.23.2-pre.run.34", "0.24.0-pre.run.35", "0.24.0-pre.run.1200", "0.24.1-pre.run.1201"];
  const key = (v) => v.split(".").map(Number).reduce((a, n) => a * 1e7 + n, 0);
  const versions = seq.map((v) => resolveChannel(v).manifestVersion);
  for (let i = 1; i < versions.length; i++) assert.ok(key(versions[i]) > key(versions[i - 1]), `${versions[i]} > ${versions[i - 1]}`);
});

test("assignmentClasses reads the routing table that sizes derived consumption", () => {
  const md = "# R\n\n## Assignment Classes\n\n| Class | Roles |\n|---|---|\n| `research` | `researcher`, `azure-diagnose` |\n| `review` | `tester` |\n\n## Next\n| `planning` | `lead` |\n";
  assert.deepEqual(assignmentClasses(md), { researcher: "research", "azure-diagnose": "research", tester: "review" });
});

test("parseFrontmatter reads folded scalars, maps and lists", () => {
  const fm = parseFrontmatter("---\nname: x\ndescription: >-\n  one\n  two\nmetadata:\n  a: \"b\"\nagents:\n  - A B\n  - C\n---\nbody\n");
  assert.equal(fm.data.description, "one two");
  assert.deepEqual(fm.data.metadata, { a: "b" });
  assert.deepEqual(fm.data.agents, ["A B", "C"]);
  assert.equal(fm.body, "body\n");
  assert.deepEqual(fm.keys, ["name", "description", "metadata", "agents"]);
});

test("referencedSkills finds backticked and path references", () => {
  assert.deepEqual(referencedSkills(["use the `rpi-plan` skill", "see .github/skills/shared/x-y/SKILL.md", "`squad` skill"]), ["rpi-plan", "x-y"]);
});

test("renderBundle line ranges return each section verbatim", () => {
  const sections = [
    { key: "a.md", label: "a.md", source: "src/a.md", text: "# A\n\nline\n" },
    { key: "b.md", label: "b|md", source: "src/b.md", text: "B1\nB2" },
  ];
  const { text, ranges } = renderBundle({ title: "T", intro: ["intro"], sections });
  const lines = text.split("\n");
  assert.equal(lines.slice(ranges["a.md"].start - 1, ranges["a.md"].end).join("\n"), "# A\n\nline");
  assert.equal(lines.slice(ranges["b.md"].start - 1, ranges["b.md"].end).join("\n"), "B1\nB2");
  assert.equal(lines[ranges["b.md"].start - 2], '<!-- hve-squad:begin path="b.md" -->');
  assert.equal(lines[ranges["b.md"].end], "<!-- hve-squad:end -->");
  assert.throws(() => renderBundle({ title: "T", sections: [{ key: "x", label: "x", source: "x", text: "<!-- hve-squad:end -->\n" }] }), /end marker/);
});

test("selectFiles supports * and ** globs with excludes", () => {
  const files = ["a/x.md", "a/b/y.md", "a/b/c/z.agent.md", ".github/p/agents/q.agent.md"];
  assert.deepEqual(selectFiles(files, ["a/*.md"]), ["a/x.md"]);
  assert.deepEqual(selectFiles(files, ["**/*.agent.md"]), [".github/p/agents/q.agent.md", "a/b/c/z.agent.md"]);
  assert.deepEqual(selectFiles(files, ["a/**"], ["a/b/**"]), ["a/x.md"]);
});

test("zip writer is deterministic and round-trips", () => {
  const entries = [{ name: "manifest.json", data: Buffer.from("{}\n") }, { name: "skills/s/SKILL.md", data: Buffer.from("x".repeat(5000)) }];
  const z1 = buildZip(entries);
  const z2 = buildZip(entries);
  assert.ok(z1.equals(z2));
  const back = readZip(z1);
  assert.deepEqual(back.map((e) => [e.name, e.data.toString()]), entries.map((e) => [e.name, e.data.toString()]));
});

test("unpack refuses traversal, and pack/unpack round-trips a project with dot folders", () => {
  const dir = tmp("zip");
  // A squad marker is present, so the refusal comes from the path guard itself.
  fs.writeFileSync(path.join(dir, "evil.zip"), buildZip([
    { name: ".copilot-tracking/squad/team.md", data: Buffer.from("# Squad Roster\n") },
    { name: "../evil.txt", data: Buffer.from("x") },
  ]));
  const bad = run(["unpack", "--zip", path.join(dir, "evil.zip"), "--dest", path.join(dir, "out")]);
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /unsafe entry path/);
  assert.equal(fs.existsSync(path.join(dir, "evil.txt")), false);

  const proj = path.join(dir, "proj");
  write(proj, ".copilot-tracking/squad/team.md", "# Squad Roster\n");
  write(proj, "docs/plan.md", "plan\n");
  const packed = run(["pack", "--root", proj, "--out", path.join(dir, "p.zip")]);
  assert.equal(packed.status, 0, packed.stderr);
  const unpacked = run(["unpack", "--zip", path.join(dir, "p.zip"), "--dest", path.join(dir, "restored")]);
  assert.equal(unpacked.status, 0, unpacked.stderr);
  assert.equal(fs.readFileSync(path.join(dir, "restored", ".copilot-tracking/squad/team.md"), "utf8"), "# Squad Roster\n");
  const again = run(["unpack", "--zip", path.join(dir, "p.zip"), "--dest", path.join(dir, "restored")]);
  assert.equal(again.status, 1);
  assert.match(again.stderr, /refusing to overwrite/);
});

test("normalizeRef and parseTables", () => {
  assert.equal(normalizeRef("skills/squad/references/rules/squad-roster.md"), "references/rules/squad-roster.md");
  assert.equal(normalizeRef("rules/squad-council"), "references/rules/squad-council.md");
  assert.equal(normalizeRef("squad/references/consumption.md"), "references/consumption.md");
  const t = parseTables("| A | B |\n|---|---|\n| 1 | 2 |\n\ntext\n| C |\n|:--|\n| 3 |\n");
  assert.equal(t.length, 2);
  assert.deepEqual(t[0].rows, [["1", "2"]]);
});

test("sliceSection returns a complete section and ignores headings inside code fences", () => {
  const doc = "# Top\n\n## Profiles\n\nA\n\n````md\n## Not a heading\n```\ninner\n```\n````\n\n### Sub\n\nB\n\n## Packs\n\nC\n";
  assert.deepEqual(headingsOf(doc).map((h) => `${h.level}:${h.text}`), ["1:Top", "2:Profiles", "3:Sub", "2:Packs"]);
  const s = sliceSection(doc, "profiles");
  assert.equal(s.text, "## Profiles\n\nA\n\n````md\n## Not a heading\n```\ninner\n```\n````\n\n### Sub\n\nB\n\n");
  assert.equal(sliceSection(doc, "## Packs").text, "## Packs\n\nC\n");
  assert.equal(sliceSection(doc, "Missing"), null);
  // shallow: stop at the first subsection; fenced pseudo-headings still do not count.
  assert.equal(sliceSection(doc, "Profiles", { shallow: true }).text, "## Profiles\n\nA\n\n````md\n## Not a heading\n```\ninner\n```\n````\n\n");
  assert.equal(sliceSection(doc, "Top", { shallow: true }).text, "# Top\n\n");
});

test("unpack refuses archives that are not squad projects", () => {
  const dir = tmp("unp");
  fs.writeFileSync(path.join(dir, "plugin.zip"), buildZip([{ name: "manifest.json", data: Buffer.from("{}") }, { name: "skills/a/SKILL.md", data: Buffer.from("x") }]));
  const r1 = run(["unpack", "--zip", path.join(dir, "plugin.zip"), "--dest", path.join(dir, "o1")]);
  assert.equal(r1.status, 1);
  assert.match(r1.stderr, /plugin package/);
  fs.writeFileSync(path.join(dir, "other.zip"), buildZip([{ name: "notes.md", data: Buffer.from("x") }]));
  const r2 = run(["unpack", "--zip", path.join(dir, "other.zip"), "--dest", path.join(dir, "o2")]);
  assert.match(r2.stderr, /not a squad project archive/);
  assert.equal(fs.existsSync(path.join(dir, "o1")) || fs.existsSync(path.join(dir, "o2")), false);
});

test("scanText flags the autonomous escalation triggers", () => {
  const hits = scanText("ok\nVerdict: Stop\nRisk: High on auth\nnothing irreversible here\n");
  assert.deepEqual(hits.map((h) => h.match), ["Verdict: Stop", "Risk: High", "irreversible"]);
  assert.equal(scanText("Verdict: Go\nRisk: Low").length, 0);
});

function seedSquad(project) {
  const sq = path.join(project, ".copilot-tracking", "squad");
  write(sq, "team.md", [
    "# Squad Roster", "", "## Members", "",
    "| Role | Member Name | Agent Name (Primary) | Alternate Agents | Selection Cue | Invocation | Model Tier | Deliverable Root |",
    "|---|---|---|---|---|---|---|---|",
    "| researcher | Alpha | Squad Researcher | — | — | runSubagent / task | default | .copilot-tracking/research/<date>/ |",
    "| lead | Beta | Squad Lead | — | — | runSubagent / task | default | .copilot-tracking/plans/ |",
    "| scribe | | Squad Scribe | — | — | runSubagent / task | fast | (squad state) |", "",
  ].join("\n"));
  write(sq, "routing.md", [
    "# Squad Routing", "", "| Pattern / Keyword | Role(s) | Autonomy Tier | Parallel-Eligible |", "|---|---|---|---|",
    "| research, investigate | researcher | auto | yes |",
    "| validate, council | architect, security, rai (optional) | confirm | yes |", "",
  ].join("\n"));
  write(sq, "decisions.md", "---\ndescription: \"log\"\n---\n\n# Squad Decisions\n\nEntries are appended below.\n");
  write(sq, "notifications.md", "# Squad Notifications\n");
  write(sq, "consumption.md", "# Consumption\n");
  write(sq, "consumption-rates.md", "# Rates\n");
  write(sq, "history/Squad Scribe.md", "# History: Squad Scribe\n\n### 2026-12-23T10:00:00Z init\n\n#### Consumption — Orchestration\n\n```json\n{}\n```\n");
  const state = {
    schemaVersion: "1.4", updated: "2026-12-23T10:00:00Z", turn: 0, mode: "interactive", activeRoles: [], openEscalations: [],
    currentRun: {
      sessionModel: "auto", modelOverrides: {}, estCostUsd: 0, estCreditsTotal: 0,
      costPreflight: { runId: "", roundId: "", ceilingUsd: null, evaluatedSpendUsd: 0, remainingUsd: null, plannedDispatches: 0, projectedCostUsd: 0, reserveMultiplier: 3.0, admissionCostUsd: 0, confidence: "not-applicable", basis: "not-requested", decision: "not-requested", reason: "No cost ceiling configured." },
    },
    notify: { approvalChannel: "in-chat", enabled: false, email: "", github: { handle: "", repo: "" } },
  };
  write(sq, "state.json", JSON.stringify(state, null, 2) + "\n");
  return { sq, state };
}

test("check: a seeded squad is clean; a recorded turn passes; rewrites and missing stages fail", () => {
  const project = tmp("squad");
  const { sq, state } = seedSquad(project);
  const clean = checkSquad({ squadRoot: sq });
  assert.equal(clean.kind, "single");
  assert.deepEqual(clean.findings.filter((f) => f.level === "error"), []);

  const snapPath = path.join(project, "..", `${path.basename(project)}-snap.json`);
  const snap = run(["snapshot", "--root", project, "--out", snapPath]);
  assert.equal(snap.status, 0, snap.stderr);

  // A correct Scribe turn: append history and decision, advance state.
  write(sq, "history/Squad Researcher.md", "# History: Squad Researcher\n\n### 2026-12-23T11:00:00Z research\n\n* Turn: 1\n\n#### Consumption\n\n```json\n{}\n```\n");
  fs.appendFileSync(path.join(sq, "decisions.md"), "\n## Decision 2026-12-23T11:00:00Z\n");
  write(sq, "state.json", JSON.stringify({ ...state, turn: 1, updated: "2026-12-23T11:00:01Z", activeRoles: ["Squad Researcher"] }, null, 2));
  write(project, ".copilot-tracking/research/2026-12-23/r.md", "findings\n");
  const good = run(["check", "--root", project, "--since", snapPath, "--expect-agents", "Squad Researcher", "--expect-files", ".copilot-tracking/research/2026-12-23/r.md"]);
  assert.equal(good.status, 0, good.stdout);

  // A missing stage and a rewritten append-only file are errors.
  const missing = JSON.parse(run(["check", "--root", project, "--since", snapPath, "--expect-agents", "Squad Lead"]).stdout);
  assert.ok(missing.findings.some((f) => f.code === "stage-missing"));
  write(sq, "decisions.md", "# Squad Decisions\n\nrewritten\n");
  const rewritten = JSON.parse(run(["check", "--root", project, "--since", snapPath]).stdout);
  assert.ok(rewritten.findings.some((f) => f.code === "append-only" && /decisions\.md/.test(f.message)));
});

test("check: closed state key set, history heading and federation root", () => {
  const project = tmp("squad2");
  const { sq, state } = seedSquad(project);
  write(sq, "state.json", JSON.stringify({ ...state, scratch: 1 }));
  write(sq, "history/Squad Lead.md", "# Squad Lead\n\n### t x\n");
  const r = checkSquad({ squadRoot: sq });
  const codes = r.findings.filter((f) => f.level === "error").map((f) => f.code);
  assert.ok(codes.includes("state-keys"));
  assert.ok(codes.includes("history-heading"));
  assert.ok(codes.includes("history-consumption"));
  write(sq, "federation.md", "# Federation\n");
  assert.equal(checkSquad({ squadRoot: sq }).kind, "federation");
});

test("precheck reports installed, dispatchable and external-cast agents from a built index", () => {
  const { pluginDir, configObject, srcRoot } = fixture();
  const out = tmp("pc-out");
  buildPackage({ pluginDir, configObject, sourceRoot: srcRoot, outDir: out, upstreamRef: "test" });
  const helper = path.join(out, "stage", "skills", "demo-squad", "scripts", "hve-squad.mjs");
  const project = tmp("pc-proj");
  const { sq } = seedSquad(project);
  const team = fs.readFileSync(path.join(sq, "team.md"), "utf8").replace("Squad Lead", "QA");
  write(sq, "team.md", team);
  const r = spawnSync(process.execPath, [helper, "precheck", "--root", project], { encoding: "utf8" });
  const j = JSON.parse(r.stdout);
  assert.equal(r.status, 1);
  const byRole = Object.fromEntries(j.roles.map((x) => [x.role, x.primaryStatus]));
  assert.equal(byRole.researcher, "ok");
  assert.equal(byRole.scribe, "ok");
  assert.match(byRole.lead, /external cast/);
});

// A minimal plugin build plus a minimal config exercising every build feature.
function fixture({ extraCompanions = 0, version = "9.9.9" } = {}) {
  const pluginDir = tmp("plugin");
  write(pluginDir, "plugin.json", JSON.stringify({ version, skills: [".github/skills/shared/rpi-plan", "skills/squad"] }));
  write(pluginDir, "README.md", `# plugin\n\nbuilt from \`x/y@v${version.replace(/\.run\.\d+$/, "")}\`.\n`);
  const agent = (name, extra = "") => `---\nname: ${name}\ndescription: "${name} charter"\nuser-invocable: false\n${extra}---\n<!-- c -->\n\n# ${name}\n\nUse the \`rpi-plan\` skill and the \`azure-scaffold\` skill.\n`;
  write(pluginDir, "agents/squad/squad-researcher.agent.md", agent("Squad Researcher"));
  write(pluginDir, "agents/squad/squad-scribe.agent.md", agent("Squad Scribe"));
  write(pluginDir, "agents/squad/squad-coordinator.agent.md", "---\nname: Squad Coordinator\ndescription: \"coord\"\nuser-invocable: true\ndisable-model-invocation: true\nagents:\n  - Squad Researcher\n  - QA\n---\n# C\n");
  write(pluginDir, ".github/plugins/base/agents/hve-core/rpi-agent.agent.md", agent("RPI Agent"));
  write(pluginDir, ".github/skills/shared/rpi-plan/SKILL.md", "---\nname: rpi-plan\ndescription: \"plan\"\n---\n# rpi-plan\n");
  write(pluginDir, "skills/squad/references/responsible-use.md", "# Responsible use\n");
  write(pluginDir, "skills/squad/references/rules/squad-floor.md", "# Floor\n");
  write(pluginDir, "skills/squad/references/rules/squad-roster.md", "# Roster rule\n\n## Squad Profiles\n\nP\n\n```md\n## Fenced\n```\n\n## Squad Packs\n\nK\n");
  write(pluginDir, "skills/squad/references/model-routing.md", "# Routing\n\n## Assignment Classes\n\n| Class | Roles |\n|---|---|\n| `research` | `researcher` |\n\n## End\n");
  const srcRoot = tmp("src");
  write(srcRoot, "skills/demo-squad/SKILL.md", "---\nname: demo-squad\ndescription: >-\n  Demo skill for tests. Use when testing.\nlicense: MIT\nmetadata:\n  build: \"{{PACKAGE_VERSION}}\"\n---\n# Demo {{UPSTREAM_VERSION}}\n");
  for (let i = 0; i < extraCompanions; i++) write(srcRoot, `skills/demo-squad/references/extra-${i}.md`, "x\n");
  fs.copyFileSync(HELPER, (fs.mkdirSync(path.join(srcRoot, "runtime"), { recursive: true }), path.join(srcRoot, "runtime", "hve-squad.mjs")));
  fs.mkdirSync(path.join(srcRoot, "icons"), { recursive: true });
  fs.copyFileSync(path.join(REPO, "copilot-code", "icons", "color.png"), path.join(srcRoot, "icons", "color.png"));
  fs.copyFileSync(path.join(REPO, "copilot-code", "icons", "outline.png"), path.join(srcRoot, "icons", "outline.png"));
  const configObject = {
    package: {
      baseName: "demo", manifestVersion: "1.28", upstreamRepo: "x/y",
      channels: {
        stable: { appId: "11111111-2222-5333-8444-555555555555", name: { short: "Demo", full: "Demo full" }, zipName: "demo-{{UPSTREAM_VERSION}}.zip" },
        preview: { appId: "66666666-7777-5888-9999-000000000000", name: { short: "Demo (Preview)", full: "Demo full (preview)" }, zipName: "demo-preview-{{UPSTREAM_VERSION}}.zip" },
      },
    },
    limits: { maxSkills: 20, maxCompanions: 20, maxCompanionBytes: 5242880, maxCompanionTotalBytes: 10485760 },
    manifest: {
      packageName: "com.example.demo",
      developer: { name: "d", websiteUrl: "https://e.example", privacyUrl: "https://e.example/p", termsOfUseUrl: "https://e.example/t" },
      description: { short: "Demo {{PACKAGE_VERSION}}", full: "Demo {{CHANNEL}} from {{UPSTREAM_VERSION}} ({{UPSTREAM_REF}})" },
      accentColor: "#0B5394",
    },
    skills: [{
      name: "demo-squad",
      authored: ["SKILL.md", ...Array.from({ length: extraCompanions }, (_, i) => `references/extra-${i}.md`)],
      runtime: true,
      coordinatorAgentFile: "agents/squad/squad-coordinator.agent.md",
      accountFor: ["skills/squad/references/**"],
      copy: [
        { from: "skills/squad/references/responsible-use.md", to: "references/responsible-use.md" },
        { from: "skills/squad/references/rules/squad-floor.md", to: "references/rules/squad-floor.md" },
      ],
      bundles: [{ to: "references/bundle-rules.md", title: "Rules", include: ["skills/squad/references/rules/*.md"], exclude: ["skills/squad/references/rules/squad-floor.md"] }],
      roleBundles: [
        { to: "roles/squad-agents.md", title: "Squad", include: ["agents/squad/*.agent.md"] },
        { to: "roles/hve-core-agents.md", title: "Core", include: [".github/**/*.agent.md"] },
      ],
      skillBundle: { to: "roles/hve-core-skills.md", title: "Skills" },
      roleClassesFrom: "skills/squad/references/model-routing.md",
      excluded: { "skills/squad/references/model-routing.md": "not here" },
    }],
  };
  return { pluginDir, configObject, srcRoot };
}

test("buildPackage produces a valid skills-only package from a fixture", () => {
  const { pluginDir, configObject, srcRoot } = fixture();
  const out = tmp("out");
  const r = buildPackage({ pluginDir, configObject, sourceRoot: srcRoot, outDir: out, upstreamRef: "abc" });
  assert.equal(r.zip.name, "demo-9.9.9.zip");
  assert.equal(r.channel, "stable");
  assert.equal(r.appId, "11111111-2222-5333-8444-555555555555");
  const entries = readZip(fs.readFileSync(r.zip.path));
  const names = entries.map((e) => e.name);
  assert.deepEqual(names.slice(0, 3), ["manifest.json", "color.png", "outline.png"]);
  const manifest = JSON.parse(entries[0].data.toString());
  assert.equal(manifest.manifestVersion, "1.28");
  assert.equal(manifest.packageName, undefined);
  assert.deepEqual(manifest.agentSkills, [{ folder: "./skills/demo-squad" }]);
  assert.equal(manifest.version, "9.9.9");
  assert.equal(manifest.id, "11111111-2222-5333-8444-555555555555");
  assert.deepEqual(manifest.name, { short: "Demo", full: "Demo full" });
  assert.equal(manifest.description.short, "Demo 9.9.9");
  assert.equal(manifest.description.full, "Demo stable from 9.9.9 (abc)");
  const skillMd = entries.find((e) => e.name === "skills/demo-squad/SKILL.md").data.toString();
  assert.match(skillMd, /build: "9\.9\.9"/);
  assert.match(skillMd, /# Demo 9\.9\.9/);
  const index = JSON.parse(entries.find((e) => e.name.endsWith("package-index.json")).data.toString());
  assert.deepEqual(Object.keys(index.roles).sort(), ["RPI Agent", "Squad Coordinator", "Squad Researcher", "Squad Scribe"]);
  assert.equal(index.roles["Squad Coordinator"].dispatchable, false);
  assert.deepEqual(index.notShipped.roles, ["QA"]);
  assert.deepEqual(index.notShipped.skills, ["azure-scaffold"]);
  assert.ok(index.skills["rpi-plan"]);
  assert.equal(index.excluded["references/model-routing.md"], "not here");
  assert.deepEqual(index.roleClasses, { researcher: "research" });
  assert.equal(index.package.channel, "stable");
  // The staged helper resolves bundled content.
  const helper = path.join(out, "stage", "skills", "demo-squad", "scripts", "hve-squad.mjs");
  const roster = spawnSync(process.execPath, [helper, "ref", "rules/squad-roster.md"], { encoding: "utf8" });
  assert.match(roster.stdout, /# Roster rule/);
  const toc = JSON.parse(spawnSync(process.execPath, [helper, "ref", "rules/squad-roster.md", "--toc"], { encoding: "utf8" }).stdout);
  assert.deepEqual(toc.headings.map((h) => h.heading), ["Roster rule", "Squad Profiles", "Squad Packs"]);
  const bundleLines = fs.readFileSync(path.join(out, "stage", "skills", "demo-squad", "references", "bundle-rules.md"), "utf8").split("\n");
  assert.equal(bundleLines[toc.headings[1].fileLine - 1], "## Squad Profiles");
  const sec = spawnSync(process.execPath, [helper, "ref", "rules/squad-roster.md", "--section", "Squad Profiles"], { encoding: "utf8" });
  assert.equal(sec.status, 0, sec.stderr);
  assert.match(sec.stdout, /## Squad Profiles\n\nP\n\n```md\n## Fenced\n```\n\n$/);
  assert.doesNotMatch(sec.stdout, /Squad Packs/);
  const role = spawnSync(process.execPath, [helper, "role", "Squad Researcher"], { encoding: "utf8" });
  assert.match(role.stdout, /# Squad Researcher/);
  const doctor = spawnSync(process.execPath, [helper, "doctor"], { encoding: "utf8" });
  assert.equal(JSON.parse(doctor.stdout).verdict, "healthy", doctor.stdout);
  // Deterministic: an identical rebuild yields identical bytes.
  const r2 = buildPackage({ pluginDir, configObject, sourceRoot: srcRoot, outDir: tmp("out2"), upstreamRef: "abc" });
  assert.equal(r2.zip.sha256, r.zip.sha256);
});

test("buildPackage enforces the companion limit and reference coverage", () => {
  const big = fixture({ extraCompanions: 16 });
  assert.throws(() => buildPackage({ ...big, sourceRoot: big.srcRoot, outDir: tmp("o") }), /companion files exceeds 20/);
  const f = fixture();
  write(f.pluginDir, "skills/squad/references/new-feature.md", "# New\n");
  assert.throws(() => buildPackage({ ...f, sourceRoot: f.srcRoot, outDir: tmp("o") }), /new-feature\.md is not copied, bundled or excluded/);
  assert.throws(() => buildPackage({ ...fixture(), sourceRoot: f.srcRoot, outDir: tmp("o"), version: "1.0.0" }), /no longer accepted/);
});

test("buildPackage builds the preview channel from a plugin-preview version", () => {
  const f = fixture({ version: "1.4.0-pre.run.21" });
  const r = buildPackage({ ...f, sourceRoot: f.srcRoot, outDir: tmp("prev") });
  assert.equal(r.channel, "preview");
  assert.equal(r.version, "1.4.21");
  assert.equal(r.label, "pre.run.21");
  assert.equal(r.upstream.ref, "v1.4.0-pre");
  assert.equal(r.zip.name, "demo-preview-1.4.0-pre.run.21.zip");
  const manifest = JSON.parse(readZip(fs.readFileSync(r.zip.path))[0].data.toString());
  assert.equal(manifest.id, "66666666-7777-5888-9999-000000000000");
  assert.equal(manifest.name.short, "Demo (Preview)");
  assert.equal(manifest.version, "1.4.21");
  assert.throws(() => buildPackage({ ...f, sourceRoot: f.srcRoot, outDir: tmp("prev2"), channel: "stable" }), /stable channel needs a released/);
});

test("full build against the real plugin output", { skip: !process.env.HVE_SQUAD_PLUGIN_DIR && "set HVE_SQUAD_PLUGIN_DIR to a built plugin" }, () => {
  const r = buildPackage({ pluginDir: process.env.HVE_SQUAD_PLUGIN_DIR, outDir: tmp("real") });
  assert.match(r.version, /^\d+\.\d+\.\d+$/);
  const squad = r.skills.find((s) => s.name === "hve-squad");
  // 42 Squad charters plus the HVE Core agent entries; the older plugin layout ships more.
  assert.ok(squad.roles >= 49, `expected the full cast, got ${squad.roles}`);
  for (const s of r.skills) assert.ok(s.companions <= 20, `${s.name} has ${s.companions} companions`);
  assert.ok(r.zip.bytes < 25 * 1024 * 1024);
});
