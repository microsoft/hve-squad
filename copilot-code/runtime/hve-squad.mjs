#!/usr/bin/env node
// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// hve-squad.mjs: dependency-free helper shipped inside the HVE Squad Copilot
// Code skills. Node.js 22+ only; no network, no PowerShell, no npm packages.
//
//   ref <path> [--toc | --section "<heading>" [--shallow]] | ref --list
//                                       print a bundled upstream reference, its headings, or one section
//                                       (--shallow: the section's own text, without its subsections)
//   role "<Agent Name>" | role --list   print a bundled agent charter
//   skill <name> | skill --list         print a bundled HVE Core SKILL.md
//   precheck --root <project>           Step 1b: roster agents installed + dispatchable
//   snapshot --root <project> [--out f] record append-only files before a Scribe write
//   check --root <project> [--since f] [--expect-agents a,b] [--expect-files x,y] [--expect-advance]
//   scan [--file f]                     escalation triggers in a role return (stdin default)
//   pack --root <dir> --out <zip>       deterministic zip of a project folder
//   unpack --zip <zip> --dest <dir>     safe restore of a packed squad project (refuses other archives)
//   doctor [--root <project>]           host + package (+ state) health, read-only
//   where                               this skill's base directory and package info
//
// Deterministic state writers (Node ports of the upstream PowerShell writers; same
// payloads, receipts and exit codes):
//   init-context [--profile p] [--pack a,b] [--role r] | --choices c.json --payload new.json
//   init --root <project> --payload <payload.json>            Initialize-Squad.ps1 -Direct
//   handoff --squad-root <root> --payload <p.json> [--quiet]   Write-SquadHandoff.ps1
//   handoff --squad-root <root> --run-id r --agent "A" --request x --deliverable f --outcome y [--quiet]
//   verdict --squad-root <root> --payload <v.json> [--quiet]   Write-SquadVerdict.ps1
//   ledger --squad-root <root> [--write | --check [--expected-history-counts "A=1;B=2"]]
//   rates --squad-root <root> [--check | --reseed]
//
// Squad store (where the squad lives between sessions; no network access here):
//   store set|status|pack|pulled|pushed|merge|mark-cold|journal --root <project> ...
//
// Read-only commands never write squad state. `snapshot --out`, `pack --out` and
// `unpack --dest` write only the path given; the writers and `store` write only the
// squad root, the project's .copilot-tracking/ folder, and the path given.

import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";
import zlib from "node:zlib";

const SELF = fileURLToPath(import.meta.url);
const SKILL_DIR = path.resolve(path.dirname(SELF), "..");
const INDEX_REL = "references/package-index.json";
const MARK_BEGIN = (p) => `<!-- hve-squad:begin path="${p}" -->`;
const MARK_END = "<!-- hve-squad:end -->";

// ---------------------------------------------------------------- utilities

export function sha256Hex(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

let CRC_TABLE = null;
export function crc32(buf) {
  if (typeof zlib.crc32 === "function") return zlib.crc32(buf) >>> 0;
  if (!CRC_TABLE) {
    CRC_TABLE = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      CRC_TABLE[n] = c >>> 0;
    }
  }
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function parseArgs(argv) {
  const out = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith("--")) {
      const key = a.slice(2);
      const next = argv[i + 1];
      if (next === undefined || next.startsWith("--")) out[key] = true;
      else { out[key] = next; i++; }
    } else out._.push(a);
  }
  return out;
}

function printJson(obj) {
  process.stdout.write(JSON.stringify(obj, null, 2) + "\n");
}

function splitList(v) {
  if (!v || v === true) return [];
  return String(v).split(",").map((s) => s.trim()).filter(Boolean);
}

function stripFrontmatter(text) {
  const m = /^---\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)/.exec(text);
  return m ? text.slice(m[0].length) : text;
}

/** Parse every GitHub-flavoured Markdown table in a document. */
export function parseTables(md) {
  const tables = [];
  let cur = null;
  for (const raw of md.split(/\r?\n/)) {
    const line = raw.trim();
    if (line.startsWith("|")) {
      const cells = line.replace(/^\|/, "").replace(/\|$/, "").split("|").map((c) => c.trim());
      if (!cur) cur = { header: cells, rows: [] };
      else if (cells.every((c) => /^:?-{2,}:?$/.test(c))) continue;
      else cur.rows.push(cells);
    } else if (cur) { tables.push(cur); cur = null; }
  }
  if (cur) tables.push(cur);
  return tables;
}

// ------------------------------------------------------------ package index

function loadIndexAt(skillDir) {
  const p = path.join(skillDir, INDEX_REL);
  if (!fs.existsSync(p)) return null;
  const idx = JSON.parse(fs.readFileSync(p, "utf8"));
  Object.defineProperty(idx, "__dir", { value: skillDir, enumerable: false });
  return idx;
}

function loadIndexes(skillDir = SKILL_DIR) {
  const own = loadIndexAt(skillDir);
  const list = [];
  const missingSiblings = [];
  if (own) list.push(own);
  for (const s of (own && own.siblingSkills) || []) {
    const sib = loadIndexAt(path.resolve(skillDir, "..", s));
    if (sib) list.push(sib); else missingSiblings.push(s);
  }
  return { list, missingSiblings };
}

function readSection(dir, entry) {
  const text = fs.readFileSync(path.join(dir, entry.file), "utf8");
  if (!entry.start) return text;
  return text.split("\n").slice(entry.start - 1, entry.end).join("\n") + "\n";
}

/** Markdown headings outside fenced code blocks, with 1-based line numbers. */
export function headingsOf(text) {
  const out = [];
  let fence = null;
  text.split("\n").forEach((line, i) => {
    const f = /^\s{0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    if (f) {
      const ch = f[1][0];
      const n = f[1].length;
      if (!fence) fence = { ch, n };
      else if (ch === fence.ch && n >= fence.n && f[2].trim() === "") fence = null;
      return;
    }
    if (fence) return;
    const m = /^(#{1,6})\s+(.+?)\s*#*\s*$/.exec(line);
    if (m) out.push({ line: i + 1, level: m[1].length, text: m[2] });
  });
  return out;
}

/**
 * One heading's complete section: from the heading to the next heading of the
 * same or higher level. With shallow, stop at the next heading of any level
 * (the section's own text before its first subsection).
 */
export function sliceSection(text, heading, { shallow = false } = {}) {
  const hs = headingsOf(text);
  const want = String(heading).trim().replace(/^#+\s*/, "").toLowerCase();
  const matches = hs.filter((h) => h.text.toLowerCase() === want);
  if (!matches.length) return null;
  const h = matches[0];
  const next = hs.find((x) => x.line > h.line && (shallow || x.level <= h.level));
  const lines = text.split("\n");
  const end = next ? next.line - 1 : (lines[lines.length - 1] === "" ? lines.length - 1 : lines.length);
  return { text: lines.slice(h.line - 1, end).join("\n") + "\n", start: h.line, end, matches: matches.length };
}

export function normalizeRef(p) {
  let s = String(p).trim().replace(/\\/g, "/").replace(/^\.\//, "").replace(/^\/+/, "");
  s = s.replace(/^(?:\.github\/)?skills\/squad\//, "").replace(/^squad\//, "");
  if (s.startsWith("rules/")) s = "references/" + s;
  if (!s.startsWith("references/") && !s.includes("/")) s = "references/" + s;
  if (!/\.(md|json|ya?ml)$/i.test(s)) s += ".md";
  return s;
}

function findRef(indexes, wanted) {
  const key = normalizeRef(wanted);
  const base = key.split("/").pop();
  for (const idx of indexes) {
    if (idx.refs && idx.refs[key]) return { idx, key, entry: idx.refs[key] };
  }
  const candidates = [];
  for (const idx of indexes) {
    for (const k of Object.keys(idx.refs || {})) if (k.split("/").pop() === base) candidates.push({ idx, key: k, entry: idx.refs[k] });
  }
  if (candidates.length === 1) return candidates[0];
  for (const idx of indexes) {
    const ex = idx.excluded || {};
    if (ex[key]) return { idx, key, excluded: ex[key] };
    for (const k of Object.keys(ex)) if (k.split("/").pop() === base) return { idx, key: k, excluded: ex[k] };
  }
  if (candidates.length > 1) return { ambiguous: candidates.map((c) => c.key) };
  return null;
}

function findNamed(indexes, kind, name) {
  const want = String(name).trim().toLowerCase();
  for (const idx of indexes) {
    const table = idx[kind] || {};
    for (const [k, v] of Object.entries(table)) {
      const stem = (v.source || "").split("/").pop().replace(/\.agent\.md$|\/SKILL\.md$|\.md$/i, "").toLowerCase();
      if (k.toLowerCase() === want || stem === want) return { idx, name: k, entry: v };
    }
  }
  return null;
}

function notShipped(indexes, kind, name) {
  const want = String(name).trim().toLowerCase();
  for (const idx of indexes) {
    const list = (idx.notShipped && idx.notShipped[kind]) || [];
    if (list.some((n) => n.toLowerCase() === want)) return true;
  }
  return false;
}

// ---------------------------------------------------------------- commands

function cmdRef(args, indexes) {
  if (args.list) {
    const rows = [];
    for (const idx of indexes) {
      for (const [k, v] of Object.entries(idx.refs || {})) rows.push({ ref: k, file: v.file, lines: v.start ? `${v.start}-${v.end}` : "whole file", skill: idx.skill });
      for (const [k, why] of Object.entries(idx.excluded || {})) rows.push({ ref: k, notInThisBuild: why, skill: idx.skill });
    }
    printJson(rows);
    return 0;
  }
  const wanted = args._[1];
  if (!wanted) { process.stderr.write("usage: ref <path> | ref --list\n"); return 64; }
  const hit = findRef(indexes, wanted);
  if (!hit) { process.stderr.write(`not found: ${wanted} (normalized ${normalizeRef(wanted)}); run 'ref --list'\n`); return 2; }
  if (hit.ambiguous) { process.stderr.write(`ambiguous: ${wanted} matches ${hit.ambiguous.join(", ")}\n`); return 2; }
  if (hit.excluded) {
    process.stdout.write(`NOT IN THIS BUILD: ${hit.key}\nReason: ${hit.excluded}\nTreat the feature it belongs to as unavailable in Copilot Code; do not reconstruct it.\n`);
    return 3;
  }
  const where = hit.entry.start ? `${hit.entry.file} lines ${hit.entry.start}-${hit.entry.end}` : hit.entry.file;
  const text = readSection(hit.idx.__dir, hit.entry);
  const offset = hit.entry.start ? hit.entry.start - 1 : 0;
  if (args.toc) {
    printJson({ ref: hit.key, file: hit.entry.file, headings: headingsOf(text).map((h) => ({ level: h.level, heading: h.text, fileLine: h.line + offset })) });
    return 0;
  }
  if (args.section && args.section !== true) {
    const s = sliceSection(text, String(args.section), { shallow: Boolean(args.shallow) });
    if (!s) { process.stderr.write(`section not found in ${hit.key}: "${args.section}"; run 'ref ${hit.key} --toc'\n`); return 2; }
    const dup = s.matches > 1 ? `; ${s.matches} headings match, first shown` : "";
    const scope = args.shallow ? ", without subsections" : "";
    process.stdout.write(`<!-- hve-squad ref ${hit.key} section "${args.section}"${scope} (skill ${hit.idx.skill}: ${hit.entry.file} lines ${s.start + offset}-${s.end + offset}${dup}) -->\n`);
    process.stdout.write(s.text);
    return 0;
  }
  process.stdout.write(`<!-- hve-squad ref ${hit.key} (skill ${hit.idx.skill}: ${where}) -->\n`);
  process.stdout.write(text);
  return 0;
}

function cmdNamed(args, indexes, kind) {
  const label = kind === "roles" ? "role" : "skill";
  if (args.list) {
    const rows = [];
    for (const idx of indexes) for (const [k, v] of Object.entries(idx[kind] || {})) {
      rows.push(kind === "roles"
        ? { agent: k, dispatchable: v.dispatchable, userInvocable: v.userInvocable, source: v.source, description: v.description }
        : { skill: k, source: v.source, description: v.description });
    }
    rows.sort((a, b) => (a.agent || a.skill).localeCompare(b.agent || b.skill));
    printJson(rows);
    return 0;
  }
  const name = args._.slice(1).join(" ");
  if (!name) { process.stderr.write(`usage: ${label} <name> | ${label} --list\n`); return 64; }
  const hit = findNamed(indexes, kind, name);
  if (!hit) {
    const excludedWhy = kind === "skills" && indexes.map((i) => (i.excluded || {})[`skill:${name.trim()}`]).find(Boolean);
    if (excludedWhy) {
      process.stdout.write(`NOT IN THIS BUILD: skill "${name}". Reason: ${excludedWhy}\n`);
      return 3;
    }
    if (notShipped(indexes, kind, name)) {
      const what = kind === "roles" ? "external cast" : "it comes from outside the upstream plugin";
      process.stdout.write(`NOT IN THIS BUILD: ${label} "${name}" is referenced upstream but not shipped in the microsoft/hve-squad plugin (${what}). Treat it as not installed.\n`);
      return 3;
    }
    process.stderr.write(`not found: ${label} "${name}"; run '${label} --list'\n`);
    return 2;
  }
  const where = `${hit.entry.file} lines ${hit.entry.start}-${hit.entry.end}`;
  const extra = kind === "roles" ? ` dispatchable=${hit.entry.dispatchable}` : "";
  process.stdout.write(`<!-- hve-squad ${label} "${hit.name}" from ${hit.entry.source} (skill ${hit.idx.skill}: ${where})${extra} -->\n`);
  process.stdout.write(readSection(hit.idx.__dir, hit.entry));
  return 0;
}

function resolveRoots(args) {
  if (!args.root || args.root === true) throw new Error("--root <project folder> is required");
  const project = path.resolve(String(args.root));
  const squadRoot = args["squad-root"] && args["squad-root"] !== true
    ? path.resolve(String(args["squad-root"]))
    : path.join(project, ".copilot-tracking", "squad");
  return { project, squadRoot };
}

/** Role charters (references/role-charters.json), mirroring scripts/SquadRoleCharters.ps1. */
function roleCharters(indexes) {
  const hit = findRef(indexes, "role-charters.json");
  const data = hit && hit.entry ? JSON.parse(readSection(hit.idx.__dir, hit.entry)) : {};
  const charters = new Map(Object.entries(data.charters || {}).map(([k, v]) => [k.toLowerCase(), v]));
  const retired = new Map();
  for (const [agent, charter] of Object.entries(data.charters || {})) {
    for (const old of Object.keys(charter.legacy || {})) retired.set(old.toLowerCase(), { agent });
  }
  for (const [old, entry] of Object.entries(data.legacy || {})) retired.set(old.toLowerCase(), entry);
  const current = (name, role = "") => {
    const entry = retired.get(String(name).trim().toLowerCase());
    return entry ? (entry.byRole?.[String(role).trim().toLowerCase()]?.agent ?? entry.agent) : name;
  };
  // Retired names (lowercase) that resolve, for this role, to one of the listed names.
  const retiredFor = (names, role) => {
    const listed = new Set(names.map((n) => String(n).toLowerCase()));
    return new Map([...retired.keys()].filter((old) => !listed.has(old))
      .map((old) => [old, current(old, role)])
      .filter(([, replacement]) => listed.has(replacement.toLowerCase())));
  };
  return { charters, current, retiredFor, skillsFirst: Boolean(hit && hit.entry) };
}

function readMembers(squadRoot, current = (name) => name) {
  const teamPath = path.join(squadRoot, "team.md");
  const md = fs.readFileSync(teamPath, "utf8");
  const table = parseTables(md).find((t) => t.header.some((h) => /^Agent Name/i.test(h)));
  if (!table) return { members: [], error: "team.md has no members table with an 'Agent Name (Primary)' column" };
  const col = (re) => table.header.findIndex((h) => re.test(h));
  const ci = { role: col(/^Role$/i), member: col(/^Member Name$/i), primary: col(/^Agent Name/i), alts: col(/^Alternate Agents$/i), root: col(/^Deliverable Root$/i) };
  const members = table.rows.map((r) => {
    const role = r[ci.role] || "";
    const named = r[ci.primary] || "";
    const primary = current(named, role);
    const alternates = ci.alts >= 0 ? (r[ci.alts] || "").split(",").map((s) => s.trim()).filter((s) => s && !/^[—-]+$/.test(s)) : [];
    return {
      role,
      member: ci.member >= 0 ? r[ci.member] || "" : "",
      primary,
      ...(primary !== named ? { replaces: named } : {}),
      alternates: [...new Set(alternates.map((a) => current(a, role)))].filter((a) => a !== primary),
      deliverableRoot: ci.root >= 0 ? r[ci.root] || "" : "",
    };
  });
  return { members };
}

function agentStatus(indexes, name) {
  const hit = findNamed(indexes, "roles", name);
  if (hit) return hit.entry.dispatchable ? "ok" : "not-dispatchable";
  return notShipped(indexes, "roles", name) ? "not-installed (external cast, not shipped)" : "not-installed";
}

function cmdPrecheck(args, indexes) {
  const { squadRoot } = resolveRoots(args);
  if (!fs.existsSync(path.join(squadRoot, "team.md"))) {
    printJson({ ok: false, squadRoot, error: "team.md not found: no squad at this root (Init Mode)" });
    return 1;
  }
  const { members, error } = readMembers(squadRoot, roleCharters(indexes).current);
  if (error) { printJson({ ok: false, squadRoot, error }); return 1; }
  const rows = [];
  let ok = true;
  for (const m of members) {
    const blank = !m.primary || /^[—-]+$/.test(m.primary);
    const primaryStatus = blank ? "unselectable (no backing agent)" : agentStatus(indexes, m.primary);
    if (!blank && primaryStatus !== "ok") ok = false;
    rows.push({
      role: m.role, member: m.member, primary: m.primary, ...(m.replaces ? { replaces: m.replaces } : {}), primaryStatus,
      alternates: m.alternates.map((a) => ({ agent: a, status: agentStatus(indexes, a) })),
    });
  }
  printJson({ ok, squadRoot, note: "Installed = charter bundled in this package; dispatchable = charter does not set disable-model-invocation: true. Alternates only matter when their Selection Cue selects them.", roles: rows });
  return ok ? 0 : 1;
}

const APPEND_ONLY = (rel) => rel === "decisions.md" || rel === "notifications.md" || rel === "federation.md" || /^history\/[^/]+\.md$/.test(rel);
const REQUIRED_FILES = ["team.md", "routing.md", "decisions.md", "notifications.md", "state.json", "consumption.md", "consumption-rates.md"];
const STATE_KEYS = ["schemaVersion", "updated", "turn", "mode", "activeRoles", "openEscalations", "currentRun", "notify"];
const RUN_KEYS = ["sessionModel", "modelOverrides", "estCostUsd", "estCreditsTotal", "costPreflight"];
const PREFLIGHT_KEYS = ["runId", "roundId", "ceilingUsd", "evaluatedSpendUsd", "remainingUsd", "plannedDispatches", "projectedCostUsd", "reserveMultiplier", "admissionCostUsd", "confidence", "basis", "decision", "reason"];

function listStateFiles(squadRoot) {
  const out = [];
  const walk = (dir, rel) => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isDirectory()) walk(path.join(dir, e.name), r);
      else if (e.isFile()) out.push(r);
    }
  };
  if (fs.existsSync(squadRoot)) walk(squadRoot, "");
  return out.sort();
}

function readState(squadRoot) {
  try { return { state: JSON.parse(fs.readFileSync(path.join(squadRoot, "state.json"), "utf8")) }; }
  catch (e) { return { error: e.message }; }
}

function cmdSnapshot(args) {
  const { squadRoot } = resolveRoots(args);
  const files = {};
  for (const rel of listStateFiles(squadRoot)) {
    if (!APPEND_ONLY(rel) && rel !== "state.json") continue;
    const buf = fs.readFileSync(path.join(squadRoot, rel));
    files[rel] = { size: buf.length, sha256: sha256Hex(buf) };
  }
  const { state } = readState(squadRoot);
  const snap = {
    schema: "hve-squad-snapshot/1",
    created: new Date().toISOString(),
    squadRoot,
    files,
    state: state ? { turn: state.turn, updated: state.updated, activeRoles: state.activeRoles } : null,
  };
  const out = args.out && args.out !== true
    ? path.resolve(String(args.out))
    : path.join(os.tmpdir(), `hve-squad-snapshot-${sha256Hex(Buffer.from(squadRoot)).slice(0, 12)}-${Date.now()}.json`);
  if (out.startsWith(squadRoot + path.sep)) throw new Error("--out must be outside squad state");
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, JSON.stringify(snap, null, 2) + "\n");
  printJson({ ok: true, snapshot: out, appendOnlyFiles: Object.keys(files).filter((f) => f !== "state.json").length, state: snap.state });
  return 0;
}

/** Structural and append-only verification of one squad root. Pure: returns findings. */
export function checkSquad({ squadRoot, since = null, expectAgents = [], expectFiles = [], expectAdvance = false }) {
  const findings = [];
  const add = (level, code, message) => findings.push({ level, code, message });
  const exists = (rel) => fs.existsSync(path.join(squadRoot, rel));
  let kind = "none";
  if (exists("federation.md")) {
    kind = "federation";
    add("error", "federation-root", "federation.md is present: this is a federation root, which the Copilot Code build does not run. Do not run a single-squad turn here.");
  } else if (exists("team.md")) kind = "single";
  else {
    add("info", "no-squad", "No team.md or federation.md: Init Mode runs on the first squad turn.");
    return { kind, findings };
  }
  if (kind === "federation") return { kind, findings };

  for (const f of REQUIRED_FILES) if (!exists(f)) add("error", "missing-file", `${f} is missing (Init seeds the whole state tree).`);
  if (!exists("history")) add("error", "missing-file", "history/ is missing.");

  // state.json closed key set (entry-schemas.md).
  const { state, error } = exists("state.json") ? readState(squadRoot) : { state: null };
  if (error) add("error", "state-json", `state.json does not parse: ${error}`);
  if (state) {
    if (typeof state !== "object" || Array.isArray(state)) add("error", "state-json", "state.json is not a JSON object.");
    else {
      for (const k of STATE_KEYS) if (!(k in state)) add("error", "state-keys", `state.json is missing '${k}'.`);
      for (const k of Object.keys(state)) {
        if (k === "trigger") add("warn", "state-keys", "state.json carries a Watch Mode 'trigger'; Watch Mode is not available in the Copilot Code build.");
        else if (!STATE_KEYS.includes(k)) add("error", "state-keys", `state.json has key '${k}' outside the closed key set.`);
      }
      if (!["1.4", "1.3"].includes(state.schemaVersion)) add("error", "state-schema", `schemaVersion '${state.schemaVersion}' is not 1.4 (or legacy 1.3).`);
      else if (state.schemaVersion === "1.3") add("warn", "state-schema", "Legacy schema 1.3: the next Scribe write migrates it to 1.4.");
      if (!Number.isInteger(state.turn) || state.turn < 0) add("error", "state-turn", "turn must be a non-negative integer.");
      if (!Array.isArray(state.activeRoles)) add("error", "state-active", "activeRoles must be an array.");
      if (!Array.isArray(state.openEscalations)) add("error", "state-escalations", "openEscalations must be an array.");
      if (typeof state.updated !== "string" || (state.updated && Number.isNaN(Date.parse(state.updated)))) add("warn", "state-updated", "updated is not an ISO timestamp.");
      const run = state.currentRun;
      if (run && typeof run === "object") {
        for (const k of RUN_KEYS) if (!(k in run)) {
          if (k === "costPreflight" && state.schemaVersion === "1.3") continue;
          add("error", "state-run-keys", `currentRun is missing '${k}'.`);
        }
        for (const k of Object.keys(run)) if (!RUN_KEYS.includes(k)) add("error", "state-run-keys", `currentRun has key '${k}' outside the closed key set.`);
        const cp = run.costPreflight;
        if (cp && typeof cp === "object") {
          for (const k of PREFLIGHT_KEYS) if (!(k in cp)) add("error", "state-preflight-keys", `costPreflight is missing '${k}'.`);
          for (const k of Object.keys(cp)) if (!PREFLIGHT_KEYS.includes(k)) add("error", "state-preflight-keys", `costPreflight has key '${k}' outside the closed key set.`);
        }
      } else if (state.currentRun !== undefined) add("error", "state-run", "currentRun must be an object.");
      const n = state.notify;
      if (n && typeof n === "object") {
        for (const k of ["approvalChannel", "enabled"]) if (!(k in n)) add("error", "state-notify", `notify is missing '${k}'.`);
      }
    }
  }

  // team.md / routing.md consistency.
  let teamRoles = new Set();
  if (exists("team.md")) {
    const { members, error: tErr } = readMembers(squadRoot);
    if (tErr) add("error", "team-table", tErr);
    teamRoles = new Set(members.map((m) => m.role));
    if (members.length && !teamRoles.has("scribe")) add("error", "team-scribe", "team.md has no 'scribe' role (required in every profile).");
    const seen = new Map();
    for (const m of members) {
      const k = `${m.role}\u0000${m.member}`;
      if (seen.has(k) && seen.get(k) > 0) add("error", "team-duplicate", `Role '${m.role}' has two rows with the same Member Name '${m.member}'.`);
      seen.set(k, (seen.get(k) || 0) + 1);
    }
  }
  if (exists("routing.md")) {
    const t = parseTables(fs.readFileSync(path.join(squadRoot, "routing.md"), "utf8")).find((x) => x.header.some((h) => /^Role\(s\)$/i.test(h)));
    if (!t) add("error", "routing-table", "routing.md has no table with a 'Role(s)' column.");
    else {
      const ri = t.header.findIndex((h) => /^Role\(s\)$/i.test(h));
      const pi = t.header.findIndex((h) => /^Pattern/i.test(h));
      for (const row of t.rows) {
        const pattern = pi >= 0 ? row[pi] || "" : "";
        if (/\bcouncil\b/i.test(pattern)) continue; // the council row is kept on every roster
        for (const raw of (row[ri] || "").split(",")) {
          const role = raw.replace(/\(.*?\)/g, "").trim();
          if (role && teamRoles.size && !teamRoles.has(role)) add("warn", "routing-role", `routing.md routes '${pattern.slice(0, 40)}' to role '${role}', which is not on team.md.`);
        }
      }
    }
  }
  if (exists("decisions.md") && !/^# Squad Decisions\s*$/m.test(fs.readFileSync(path.join(squadRoot, "decisions.md"), "utf8"))) {
    add("error", "decisions-header", "decisions.md lacks its '# Squad Decisions' header.");
  }
  if (exists("history")) {
    for (const f of fs.readdirSync(path.join(squadRoot, "history")).filter((x) => x.endsWith(".md")).sort()) {
      const agent = f.slice(0, -3);
      if (/^(autonomous-loop|autopilot-run)-/.test(agent)) continue; // run summaries have their own shape
      const body = stripFrontmatter(fs.readFileSync(path.join(squadRoot, "history", f), "utf8"));
      if (agent === "Squad Scribe") {
        if (!/^#### Consumption — Orchestration\s*$/m.test(body)) add("warn", "history-orchestration", "history/Squad Scribe.md has no '#### Consumption — Orchestration' block.");
        continue;
      }
      const firstHeading = (/^#\s+.*$/m.exec(body) || [""])[0].trim();
      if (firstHeading !== `# History: ${agent}`) add("error", "history-heading", `history/${f} must start with '# History: ${agent}' (found '${firstHeading || "none"}').`);
      const entries = (body.match(/^### /gm) || []).length;
      const blocks = (body.match(/^#### Consumption\s*$/gm) || []).length;
      if (entries === 0) add("error", "history-empty", `history/${f} has no entries; a role file is created only with its first entry.`);
      else if (blocks < entries) add("error", "history-consumption", `history/${f} has ${entries} entries but ${blocks} '#### Consumption' blocks.`);
    }
  }

  // Append-only proof and turn advance against a snapshot taken before the write.
  if (since) {
    for (const [rel, old] of Object.entries(since.files || {})) {
      if (rel === "state.json") continue;
      const p = path.join(squadRoot, rel);
      if (!fs.existsSync(p)) { add("error", "append-only", `${rel} existed before the write and is now missing.`); continue; }
      const buf = fs.readFileSync(p);
      if (buf.length < old.size || sha256Hex(buf.subarray(0, old.size)) !== old.sha256) {
        add("error", "append-only", `${rel} was rewritten, not appended to: earlier bytes changed.`);
      }
    }
    const oldState = since.state;
    if (state && oldState && (expectAdvance || expectAgents.length)) {
      if (!(Number.isInteger(state.turn) && state.turn > oldState.turn)) add("error", "state-advance", `state.json turn did not advance (was ${oldState.turn}, now ${state.turn}).`);
      if (state.updated === oldState.updated) add("error", "state-advance", "state.json 'updated' did not change.");
    }
  }
  for (const agent of expectAgents) {
    const rel = `history/${agent}.md`;
    const p = path.join(squadRoot, rel);
    if (!fs.existsSync(p)) { add("error", "stage-missing", `No ${rel}: the ${agent} stage did not happen (no history entry).`); continue; }
    if (since) {
      const old = (since.files || {})[rel];
      const buf = fs.readFileSync(p);
      const tail = buf.subarray(old ? old.size : 0).toString("utf8");
      if (!/^### /m.test(tail)) add("error", "stage-missing", `${rel} gained no entry since the snapshot: the ${agent} stage is not recorded.`);
      else if (!/^#### Consumption\s*$/m.test(tail)) add("error", "stage-consumption", `The new ${rel} entry has no '#### Consumption' block.`);
    }
    if (state && Array.isArray(state.activeRoles) && !state.activeRoles.includes(agent)) {
      add("warn", "state-active", `state.json activeRoles does not name '${agent}'.`);
    }
  }
  for (const f of expectFiles) {
    const p = path.resolve(f);
    if (!fs.existsSync(p)) add("error", "deliverable-missing", `Deliverable not found: ${p}`);
    else if (fs.statSync(p).isFile() && fs.statSync(p).size === 0) add("error", "deliverable-empty", `Deliverable is empty: ${p}`);
  }
  return { kind, findings };
}

function cmdCheck(args) {
  const { project, squadRoot } = resolveRoots(args);
  const since = args.since && args.since !== true ? JSON.parse(fs.readFileSync(String(args.since), "utf8")) : null;
  const { kind, findings } = checkSquad({
    squadRoot, since,
    expectAgents: splitList(args["expect-agents"]),
    expectFiles: splitList(args["expect-files"]).map((f) => path.resolve(project, f)),
    expectAdvance: Boolean(args["expect-advance"]),
  });
  const errors = findings.filter((f) => f.level === "error").length;
  printJson({ ok: errors === 0, state: kind, squadRoot, errors, warnings: findings.filter((f) => f.level === "warn").length, findings });
  return errors === 0 ? 0 : 1;
}

const ESCALATION = /Verdict:\s*Stop|Risk:\s*High|compliance violation|irreversible/gi;
export function scanText(text) {
  const hits = [];
  text.split(/\r?\n/).forEach((line, i) => {
    for (const m of line.matchAll(ESCALATION)) hits.push({ line: i + 1, match: m[0], text: line.trim().slice(0, 200) });
  });
  return hits;
}

function cmdScan(args) {
  const text = args.file && args.file !== true ? fs.readFileSync(String(args.file), "utf8") : fs.readFileSync(0, "utf8");
  const hits = scanText(text);
  printJson({ escalate: hits.length > 0, triggers: hits, rule: "Stop verdict, Risk: High, compliance violation or irreversible write: stop and escalate in autonomous/autopilot; surface first in interactive mode." });
  return 0;
}

// ------------------------------------------------------------------ zip I/O

const DOS_DATE = (0 << 9) | (1 << 5) | 1; // 1980-01-01, fixed for reproducible archives

/** Build a zip archive. entries: [{ name, data: Buffer }]; order is preserved. */
export function buildZip(entries) {
  const locals = [];
  const centrals = [];
  let offset = 0;
  for (const { name, data } of entries) {
    const nameBuf = Buffer.from(name, "utf8");
    const crc = crc32(data);
    const deflated = zlib.deflateRawSync(data, { level: 9 });
    const useDeflate = deflated.length < data.length;
    const body = useDeflate ? deflated : data;
    const method = useDeflate ? 8 : 0;
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(0x0800, 6);
    lh.writeUInt16LE(method, 8); lh.writeUInt16LE(0, 10); lh.writeUInt16LE(DOS_DATE, 12);
    lh.writeUInt32LE(crc, 14); lh.writeUInt32LE(body.length, 18); lh.writeUInt32LE(data.length, 22);
    lh.writeUInt16LE(nameBuf.length, 26); lh.writeUInt16LE(0, 28);
    locals.push(lh, nameBuf, body);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(0x031e, 4); ch.writeUInt16LE(20, 6);
    ch.writeUInt16LE(0x0800, 8); ch.writeUInt16LE(method, 10); ch.writeUInt16LE(0, 12);
    ch.writeUInt16LE(DOS_DATE, 14); ch.writeUInt32LE(crc, 16); ch.writeUInt32LE(body.length, 20);
    ch.writeUInt32LE(data.length, 24); ch.writeUInt16LE(nameBuf.length, 28); ch.writeUInt16LE(0, 30);
    ch.writeUInt16LE(0, 32); ch.writeUInt16LE(0, 34); ch.writeUInt16LE(0, 36);
    ch.writeUInt32LE((0o100644 << 16) >>> 0, 38); ch.writeUInt32LE(offset, 42);
    centrals.push(ch, nameBuf);
    offset += lh.length + nameBuf.length + body.length;
  }
  const cd = Buffer.concat(centrals);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0); eocd.writeUInt16LE(0, 4); eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8); eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(cd.length, 12); eocd.writeUInt32LE(offset, 16); eocd.writeUInt16LE(0, 20);
  if (entries.length > 0xffff || offset > 0xffffffff) throw new Error("archive too large for a non-zip64 writer");
  return Buffer.concat([...locals, cd, eocd]);
}

/** Read a zip archive into [{ name, data, mode }] with integrity checks. */
export function readZip(buf, { maxEntries = 20000, maxTotal = 500 * 1024 * 1024 } = {}) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 0xffff); i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error("not a zip archive (no end-of-central-directory record)");
  const count = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16);
  if (count > maxEntries) throw new Error(`too many entries (${count})`);
  const out = [];
  let total = 0;
  const seen = new Set();
  for (let n = 0; n < count; n++) {
    if (buf.readUInt32LE(p) !== 0x02014b50) throw new Error("corrupt central directory");
    const method = buf.readUInt16LE(p + 10);
    const crc = buf.readUInt32LE(p + 16);
    const csize = buf.readUInt32LE(p + 20);
    const usize = buf.readUInt32LE(p + 24);
    const nlen = buf.readUInt16LE(p + 28), xlen = buf.readUInt16LE(p + 30), clen = buf.readUInt16LE(p + 32);
    const ext = buf.readUInt32LE(p + 38);
    const lho = buf.readUInt32LE(p + 42);
    const name = buf.subarray(p + 46, p + 46 + nlen).toString("utf8");
    p += 46 + nlen + xlen + clen;
    if (seen.has(name)) throw new Error(`duplicate entry: ${name}`);
    seen.add(name);
    if (name.endsWith("/")) continue;
    total += usize;
    if (total > maxTotal) throw new Error("archive expands beyond the size cap");
    if (buf.readUInt32LE(lho) !== 0x04034b50) throw new Error(`corrupt local header: ${name}`);
    const start = lho + 30 + buf.readUInt16LE(lho + 26) + buf.readUInt16LE(lho + 28);
    const raw = buf.subarray(start, start + csize);
    let data;
    if (method === 0) data = Buffer.from(raw);
    else if (method === 8) data = zlib.inflateRawSync(raw, { maxOutputLength: Math.max(usize, 1) });
    else throw new Error(`unsupported compression method ${method}: ${name}`);
    if (data.length !== usize || crc32(data) !== crc) throw new Error(`integrity check failed: ${name}`);
    out.push({ name, data, mode: (ext >>> 16) & 0xffff });
  }
  return out;
}

function safeEntryPath(name) {
  if (name.includes("\\") || name.includes("\0")) return null;
  if (name.startsWith("/") || /^[A-Za-z]:/.test(name)) return null;
  const parts = name.split("/");
  if (parts.some((s) => s === ".." || s === "")) return null;
  return parts;
}

function cmdPack(args) {
  if (!args.root || !args.out || args.root === true || args.out === true) throw new Error("usage: pack --root <dir> --out <zip>");
  const root = path.resolve(String(args.root));
  const out = path.resolve(String(args.out));
  if (out.startsWith(root + path.sep)) throw new Error("--out must be outside --root");
  const files = [];
  const walk = (dir, rel) => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isSymbolicLink()) continue;
      if (e.isDirectory()) { if (!SKIP_DIRS.has(e.name) && r !== SYNC_DIR) walk(path.join(dir, e.name), r); }
      else if (e.isFile()) files.push(r);
    }
  };
  walk(root, "");
  const zip = buildZip(files.map((r) => ({ name: r, data: fs.readFileSync(path.join(root, r)) })));
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, zip);
  printJson({ ok: true, zip: out, files: files.length, bytes: zip.length, sha256: sha256Hex(zip) });
  return 0;
}

function cmdUnpack(args) {
  if (!args.zip || !args.dest || args.zip === true || args.dest === true) throw new Error("usage: unpack --zip <zip> --dest <dir> [--force]");
  const dest = path.resolve(String(args.dest));
  const entries = readZip(fs.readFileSync(path.resolve(String(args.zip))));
  const names = new Set(entries.map((e) => e.name));
  if (!args.any && !names.has(".copilot-tracking/squad/team.md") && !names.has(".copilot-tracking/squad/federation.md")) {
    const what = names.has("manifest.json") && [...names].some((n) => n.startsWith("skills/"))
      ? "a plugin package (manifest.json + skills/), not a squad project archive"
      : "not a squad project archive (no .copilot-tracking/squad/team.md)";
    throw new Error(`refusing to unpack: ${args.zip} is ${what}`);
  }
  const plan = [];
  for (const e of entries) {
    const parts = safeEntryPath(e.name);
    if (!parts) throw new Error(`refusing unsafe entry path: ${JSON.stringify(e.name)}`);
    if ((e.mode & 0o170000) === 0o120000) throw new Error(`refusing symlink entry: ${e.name}`);
    if (e.name === SYNC_DIR || e.name.startsWith(SYNC_DIR + "/")) throw new Error(`refusing archive that carries sync state: ${e.name}`);
    const target = path.join(dest, ...parts);
    if (!target.startsWith(dest + path.sep)) throw new Error(`refusing entry outside destination: ${e.name}`);
    if (fs.existsSync(target) && !args.force) throw new Error(`refusing to overwrite existing file: ${target} (use --force)`);
    plan.push({ target, data: e.data });
  }
  for (const { target, data } of plan) {
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, data);
  }
  printJson({ ok: true, dest, files: plan.length });
  return 0;
}

// ======================================================== deterministic writers
//
// Node ports of the upstream PowerShell writers in skills/squad/scripts/, for hosts
// without PowerShell 7.4 (Copilot Code has Node, not pwsh). Payload contracts,
// receipts, exit codes and file formats follow the upstream scripts:
//
//   init-context  Get-SquadInitContext.ps1 (and SquadCoordinator New-SquadInitPayload)
//   init          Initialize-Squad.ps1 -Direct
//   rates         Initialize-SquadConsumptionRates.ps1
//   ledger        Measure-SquadLedger.ps1, history-estimator mode (no native session logs)
//   handoff       Write-SquadHandoff.ps1, ordinary hand-off without connectors or ceilings
//   verdict       Write-SquadVerdict.ps1
//
// Exit codes: 0 ok; 1 invalid input, nothing written; 2 needs the cold Scribe path,
// nothing written; 3 write or ledger failure, files restored; 4 the rate table needs
// an operator decision; 8 another writer holds the squad root.

class WriterExit extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

// .NET-compatible number formatting (InvariantCulture), so ledger text matches the
// PowerShell writers byte for byte.
function roundHalfEven(v) {
  const f = Math.floor(v);
  const d = v - f;
  if (d > 0.5) return f + 1;
  if (d < 0.5) return f;
  return f % 2 === 0 ? f : f + 1;
}
/** [math]::Round(x, digits): banker's rounding, as .NET Math.Round(double, int). */
export function netRound(x, digits) {
  const p = 10 ** digits;
  return roundHalfEven(x * p) / p;
}
/** ToString('F<d>'). */
export function fmtF(x, d) { return Number(x).toFixed(d); }
/** ToString('N<d>') / '{0:N<d>}': fixed with comma group separators. */
export function fmtN(x, d) {
  const s = Math.abs(Number(x)).toFixed(d);
  const [i, f] = s.split(".");
  return (Number(x) < 0 ? "-" : "") + i.replace(/\B(?=(\d{3})+(?!\d))/g, ",") + (f !== undefined ? "." + f : "");
}
/** Default double.ToString(): shortest round-trip, scientific below 1e-4 or from 1e15. */
export function fmtG(x) {
  const n = Number(x);
  if (n === 0 || !Number.isFinite(n)) return String(n);
  const [mant, exp] = n.toExponential().split("e");
  const e = Number(exp);
  if (e >= 15 || e < -4) {
    const sign = e < 0 ? "-" : "+";
    return `${mant.replace(/\.?0+$/, "")}E${sign}${String(Math.abs(e)).padStart(2, "0")}`;
  }
  return String(n);
}
function padR(s, w) {
  s = String(s);
  return s.length >= w ? s : s + " ".repeat(w - s.length);
}
const COLLATOR = new Intl.Collator("en-US");

/** DateTimeOffset.ToString('o'): 7 fractional digits and an explicit offset. */
export function roundTripStamp(ms, offsetMinutes = 0) {
  const local = new Date(ms + offsetMinutes * 60000);
  const p = (n, w = 2) => String(n).padStart(w, "0");
  const sign = offsetMinutes < 0 ? "-" : "+";
  const off = Math.abs(offsetMinutes);
  return `${local.getUTCFullYear()}-${p(local.getUTCMonth() + 1)}-${p(local.getUTCDate())}T${p(local.getUTCHours())}:${p(local.getUTCMinutes())}:${p(local.getUTCSeconds())}.${p(local.getUTCMilliseconds(), 3)}0000${sign}${p(Math.floor(off / 60))}:${p(off % 60)}`;
}
/** DateTime.UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'). */
export function utcSecondsStamp(ms = Date.now()) {
  return new Date(Math.floor(ms / 1000) * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");
}
const ISO_STAMP = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d+)?(Z|[+-]\d{2}:\d{2})$/;
/** Parse an ISO 8601 stamp with an explicit zone into { ms, offset } or null. */
export function parseStamp(text) {
  const m = ISO_STAMP.exec(String(text || "").trim());
  if (!m) return null;
  const frac = m[7] ? Number((m[7].slice(1) + "000").slice(0, 3)) : 0;
  let offset = 0;
  if (m[8] !== "Z") offset = (m[8][0] === "-" ? -1 : 1) * (Number(m[8].slice(1, 3)) * 60 + Number(m[8].slice(4, 6)));
  const ms = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6], frac) - offset * 60000;
  return Number.isFinite(ms) ? { ms, offset } : null;
}

// JSON that keeps every number's source text, so a rewrite of state.json changes only
// the values it means to (3.0 stays 3.0), as System.Text.Json JsonNode does upstream.
const HAS_RAW_JSON = typeof JSON.rawJSON === "function";
export function parseJsonRaw(text) {
  if (!HAS_RAW_JSON) return JSON.parse(text);
  return JSON.parse(text, (k, v, ctx) => (typeof v === "number" && ctx && typeof ctx.source === "string" ? JSON.rawJSON(ctx.source) : v));
}
export function numberOf(v) {
  if (typeof v === "number") return v;
  if (HAS_RAW_JSON && v !== null && typeof v === "object" && JSON.isRawJSON(v)) return Number(v.rawJSON);
  return undefined;
}
function isRawNumber(v) { return typeof v === "number" || (HAS_RAW_JSON && v !== null && typeof v === "object" && JSON.isRawJSON(v)); }
function rawIntText(v) {
  if (typeof v === "number") return Number.isInteger(v) ? String(v) : null;
  if (HAS_RAW_JSON && v !== null && typeof v === "object" && JSON.isRawJSON(v)) return /^-?\d+$/.test(v.rawJSON) ? v.rawJSON : null;
  return null;
}
function kindOf(v) {
  if (v === null || v === undefined) return "Null";
  if (isRawNumber(v)) return "Number";
  if (typeof v === "string") return "String";
  if (typeof v === "boolean") return v ? "True" : "False";
  if (Array.isArray(v)) return "Array";
  return "Object";
}
/** Get-NodeInt: a bare non-negative-or-negative integer literal, else null. */
function nodeInt(v) {
  const t = rawIntText(v);
  if (t === null || t.startsWith("-")) return null;
  const n = Number(t);
  return Number.isSafeInteger(n) ? n : null;
}
function nodeString(v) { return typeof v === "string" ? v : null; }

// Markdown tables, in the two flavours the upstream scripts use.
/** Measure-SquadLedger / SquadCoordinator flavour: cells trimmed of backticks. */
export function tablesLedger(content, { codeSpansOnly = false } = {}) {
  const tables = [];
  let header = null;
  let rows = null;
  for (const line of String(content || "").split(/\r?\n/)) {
    if (!/^\s*\|/.test(line)) {
      if (header) tables.push({ header, rows });
      header = null; rows = null;
      continue;
    }
    if (/^\s*\|[\s\-:|]+\|\s*$/.test(line)) continue;
    const cells = line.trim().replace(/^\|+/, "").replace(/\|+$/, "").split("|")
      .map((c) => (codeSpansOnly ? c.trim().replace(/^`([^`]*)`$/, "$1") : c.trim().replace(/^`+|`+$/g, "")).trim());
    if (!header) { header = cells; rows = []; continue; }
    const row = {};
    header.forEach((h, i) => { row[h] = i < cells.length ? cells[i] : ""; });
    rows.push(row);
  }
  if (header) tables.push({ header, rows });
  return tables;
}
/** Initialize-SquadConsumptionRates flavour: raw cells, `__raw` kept for operator rows. */
export function tablesRates(content) {
  const tables = [];
  let header = null;
  let rows = [];
  for (const line of String(content || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n").split("\n")) {
    const trimmed = line.trim();
    if (!trimmed.startsWith("|")) {
      if (header) tables.push({ header, rows });
      header = null; rows = [];
      continue;
    }
    const cells = trimmed.replace(/^\|+/, "").replace(/\|+$/, "").split("|").map((c) => c.trim());
    if (!header) { header = cells; continue; }
    if (cells.every((c) => /^:?-{2,}:?$/.test(c))) continue;
    const row = { __raw: trimmed };
    header.forEach((h, i) => { row[h] = i < cells.length ? cells[i] : ""; });
    rows.push(row);
  }
  if (header) tables.push({ header, rows });
  return tables;
}

// Upstream reference text from this package (bundled verbatim).
function refText(indexes, upstreamPath) {
  const hit = findRef(indexes, upstreamPath);
  if (!hit || hit.ambiguous || hit.excluded) throw new WriterExit(2, `shipped reference ${upstreamPath} is not available in this package`);
  return readSection(hit.idx.__dir, hit.entry);
}
/** Initialize-Squad Get-Seed: the first fenced block of a language after '## <heading>'. */
function getSeed(indexes, name, heading, language = "markdown") {
  const text = refText(indexes, name).replace(/\r\n/g, "\n");
  const at = text.indexOf(`## ${heading}\n`);
  if (at < 0) throw new WriterExit(1, `Missing shipped seed: ${name} / ${heading}`);
  const re = new RegExp("^(`{3,4})" + language + "\\n([\\s\\S]*?)\\n\\1[ \\t]*$", "gm");
  for (const m of text.slice(at).matchAll(re)) {
    if (language === "json" || m[2].startsWith("---")) return m[2] + "\n";
  }
  throw new WriterExit(1, `Missing shipped seed: ${name} / ${heading}`);
}

const SECRET_PATTERN = /\b(password|passwd|pwd|secret|client[_-]?secret|api[_-]?key|access[_-]?key|access[_-]?token|auth[_-]?token|refresh[_-]?token|token|bearer|connection[_-]?string|accountkey|sharedaccesskey|sharedaccesssignature|private[_-]?key)\s*[=:]|\bauthorization\s*:|\bbearer\s+[A-Za-z0-9._~+/=-]{16,}|\beyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]+|\b(?:AKIA|ASIA)[0-9A-Z]{16}\b|\bxox[abprs]-[A-Za-z0-9-]{8,}|\bsig=|\bsv=\d{4}-|-----BEGIN [A-Z ]*PRIVATE KEY|\bgh[pousr]_[A-Za-z0-9]{20,}|\bgithub_pat_[A-Za-z0-9_]{20,}|\bsk-[A-Za-z0-9]{20,}|DefaultEndpointsProtocol=|AccountKey=/i;
const CONTROL_PATTERN = /[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u0085\u2028\u2029]/;
const CONSUMPTION_ORDER = ["model", "model_source", "priced_as", "model_tier", "internal_turns", "input_tokens", "cached_tokens", "cache_write_tokens", "output_tokens", "basis"];
const CONSUMPTION_NUMBER_KEYS = ["internal_turns", "input_tokens", "cached_tokens", "cache_write_tokens", "output_tokens"];
const CONSUMPTION_TEXT_FIELDS = ["model", "model_source", "priced_as", "model_tier", "basis"];
const LEGAL_MODEL_SOURCES = ["cli-pinned", "operator-declared", "dispatch-reported", "agent-pinned", "session-inherited", "unresolved"];
const HANDOFF_MODEL_SOURCES = ["dispatch-reported", "agent-pinned", "operator-declared", "session-inherited", "cli-pinned", "unresolved"];
const MODEL_TIERS = ["fast", "default", "extended"];
const BASES = ["estimated", "tier-default"];
const MODES = ["interactive", "autonomous", "autopilot"];
const REVIEW_ROLES = ["tester", "qa-engineer", "challenger", "fact-checker", "supply-chain", "vuln-manager", "privacy", "accessibility", "risk-manager"];
const SCRIBE_AGENT = "Squad Scribe";
const FENCE = "```";
// Copilot Code dispatches every role as a general-purpose subagent and cannot apply
// an agent's `model:` pin, so a pin is never evidence of the model that ran.
const HOST_APPLIES_AGENT_PINS = false;

function readTextFile(p) {
  if (!fs.existsSync(p)) return null;
  return fs.readFileSync(p).toString("utf8").replace(/^\uFEFF/, "");
}
function newlineOf(text) { return text && text.includes("\r\n") ? "\r\n" : "\n"; }

/** Atomic write: temp file in the same folder, then rename over the target. */
function writeAtomic(target, data) {
  const tmp = path.join(path.dirname(target), `.${path.basename(target)}.${crypto.randomUUID().replace(/-/g, "")}.tmp`);
  try {
    fs.writeFileSync(tmp, data);
    fs.renameSync(tmp, target);
  } finally {
    if (fs.existsSync(tmp)) fs.rmSync(tmp, { force: true });
  }
}

/** Original bytes of every file a writer touches, for an all-or-nothing rollback. */
class Transaction {
  constructor() { this.originals = new Map(); this.created = new Set(); }
  register(p) {
    if (this.originals.has(p) || this.created.has(p)) return;
    if (fs.existsSync(p)) this.originals.set(p, fs.statSync(p).isDirectory() ? "dir" : fs.readFileSync(p));
    else this.created.add(p);
  }
  write(p, data) { this.register(p); writeAtomic(p, data); }
  restore() {
    const failed = [];
    for (const [p, bytes] of this.originals) {
      if (bytes === "dir") continue;
      try { fs.writeFileSync(p, bytes); } catch (e) { failed.push(`${p}: ${e.message}`); }
    }
    for (const p of [...this.created].reverse()) {
      try { fs.rmSync(p, { recursive: true, force: true }); } catch (e) { failed.push(`${p}: ${e.message}`); }
    }
    return failed;
  }
}

/** Per-root writer lock shared by handoff, verdict and init (upstream: an exclusive temp-file handle). */
function withRootLock(squadRoot, timeoutSeconds, fn) {
  const key = sha256Hex(Buffer.from(path.resolve(squadRoot).toLowerCase(), "utf8")).slice(0, 16).toUpperCase();
  const lockPath = path.join(os.tmpdir(), `hve-squad-handoff-${key}.lock`);
  const deadline = Date.now() + timeoutSeconds * 1000;
  let fd = null;
  while (fd === null) {
    try {
      fd = fs.openSync(lockPath, "wx");
      fs.writeSync(fd, String(process.pid));
    } catch (e) {
      if (e.code !== "EEXIST") throw e;
      let holder = NaN;
      try { holder = Number(fs.readFileSync(lockPath, "utf8")); } catch { /* raced */ }
      let alive = false;
      if (Number.isInteger(holder) && holder > 0) {
        try { process.kill(holder, 0); alive = true; } catch (err) { alive = err.code === "EPERM"; }
      }
      if (!alive) { try { fs.rmSync(lockPath, { force: true }); } catch { /* raced */ } continue; }
      if (Date.now() > deadline) throw new WriterExit(8, `another hand-off has held ${squadRoot} for more than ${timeoutSeconds} s; nothing was written. Rerun once it finishes.`);
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    }
  }
  try { return fn(); } finally {
    try { fs.closeSync(fd); } catch { /* closed */ }
    try { fs.rmSync(lockPath, { force: true }); } catch { /* gone */ }
  }
}

// ------------------------------------------------- rates (consumption-rates.md)

const RATE_COLUMNS = ["Input", "Cached", "Cache write", "Output"];
const CALIBRATION_KEYS = ["calibration_factor", "last_reconciled", "observations", "estimator_revision", "calibration_basis"];

function templateSeedBlock(indexes) {
  const text = refText(indexes, "consumption-rates-template.md").replace(/\r\n/g, "\n").replace(/\r/g, "\n");
  const m = /^````markdown\n([\s\S]*?)\n````[ \t]*$/m.exec(text);
  if (!m) throw new WriterExit(1, "No ````markdown fenced seed block found in consumption-rates-template.md");
  return m[1].replace(/\n+$/, "") + "\n";
}
function calibrationBlock(content) {
  const text = String(content || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n");
  const m = /^##[ \t]+Calibration[ \t]*\n[\s\S]*?^```yaml\n([\s\S]*?)\n```[ \t]*$/m.exec(text);
  if (!m) return null;
  const values = {};
  for (const line of m[1].split("\n")) {
    const pair = /^\s*([A-Za-z_]+):\s*(.*?)\s*$/.exec(line);
    if (pair) values[pair[1]] = pair[2].replace(/^"+|"+$/g, "");
  }
  const bodyIndex = m.index + m[0].indexOf("```yaml\n") + "```yaml\n".length;
  return { body: m[1], values, index: bodyIndex, length: m[1].length };
}
function rateNumber(cell) {
  const s = String(cell ?? "").trim();
  return /^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?$/.test(s) ? Number(s) : null;
}
function templateModelRates(seedBlock) {
  const map = new Map();
  for (const t of tablesRates(seedBlock)) {
    if (!t.header.includes("Model (as routed)")) continue;
    for (const row of t.rows) {
      const name = row["Model (as routed)"];
      if (name && !/^\(additional\)/.test(name)) map.set(name, RATE_COLUMNS.map((c) => row[c]));
    }
  }
  return map;
}
function isOperatorRow(row) {
  if (!/^`[^`\s]+`$/.test(row["Model ID"] || "")) return false;
  if (!MODEL_TIERS.includes(row.Tier)) return false;
  return RATE_COLUMNS.every((c) => rateNumber(row[c]) !== null);
}
function ratesShape(content, seedBlock) {
  const failures = [];
  const warnings = [];
  const tables = tablesRates(content);
  const perModel = tables.filter((t) => t.header.includes("Model (as routed)") && RATE_COLUMNS.every((c) => t.header.includes(c)));
  if (!perModel.length) failures.push("No per-model rate table: expected a table with Model (as routed), Input, Cached, Cache write, and Output columns.");
  else {
    const template = templateModelRates(seedBlock);
    const seen = new Set();
    for (const row of perModel[0].rows) {
      const name = row["Model (as routed)"];
      if (!name || /^\(additional\)/.test(name)) continue;
      seen.add(name);
      if (RATE_COLUMNS.some((c) => rateNumber(row[c]) === null)) failures.push(`Per-model row '${name}' has a non-numeric Input/Cached/Cache write/Output cell.`);
      if (!template.has(name)) {
        if (isOperatorRow(row)) warnings.push(`Per-model row '${name}' is not in the template: kept as an operator-added row.`);
        else failures.push(`Per-model row '${name}' is not in the template and is malformed (needs a backticked Model ID, a fast/default/extended Tier, and four numeric rates).`);
      } else if (RATE_COLUMNS.map((c) => row[c]).join("|") !== template.get(name).join("|")) {
        warnings.push(`Per-model row '${name}' rates differ from the current template (rates move between releases).`);
      }
    }
    const missing = [...template.keys()].filter((k) => !seen.has(k)).sort(COLLATOR.compare);
    if (missing.length) failures.push(`Per-model table lacks ${missing.length} of ${template.size} template row(s), e.g. '${missing[0]}'; reseed from the template.`);
    for (const col of ["Model ID", "Tier"]) if (!perModel[0].header.includes(col)) failures.push(`Per-model rate table has no '${col}' column.`);
    if (!seen.size) failures.push("Per-model rate table has no model rows.");
  }
  const tier = tables.filter((t) => t.header.includes("Priced as") && t.header.includes("Tier") && RATE_COLUMNS.every((c) => t.header.includes(c)));
  if (!tier.length) failures.push("No tier-fallback table: expected Tier, Priced as, Input, Cached, Cache write, and Output columns.");
  else for (const t of MODEL_TIERS) if (!tier[0].rows.some((r) => r.Tier === t)) failures.push(`Tier-fallback table has no '${t}' row.`);
  const lf = String(content).replace(/\r\n/g, "\n");
  if (!/^##[ \t]+Dispatch-size estimator/m.test(lf) || !/internal_turns/.test(lf) || !/gross_input/.test(lf)) {
    failures.push('No dispatch-size estimator section (expected a "## Dispatch-size estimator" heading using internal_turns and gross_input).');
  }
  const cal = calibrationBlock(content);
  if (!cal) failures.push('No calibration block: expected a "## Calibration" heading followed by a yaml block.');
  else {
    for (const k of CALIBRATION_KEYS) if (!(k in cal.values)) failures.push(`Calibration block is missing '${k}'.`);
    if ("calibration_factor" in cal.values && rateNumber(cal.values.calibration_factor) === null) failures.push("Calibration block: calibration_factor is not a number.");
    if ("observations" in cal.values && !/^\d+$/.test(cal.values.observations)) failures.push("Calibration block: observations is not a non-negative integer.");
  }
  return { failures, warnings };
}
function ratesBasis(seedBlock) {
  const observed = /^\*[ \t]+Observed-on:[ \t]*(\d{4}-\d{2}-\d{2})/m.exec(seedBlock);
  const cal = calibrationBlock(seedBlock);
  if (!observed || !cal || !("estimator_revision" in cal.values)) return null;
  return `${observed[1]}|${cal.values.estimator_revision}`;
}
function mergeCalibration(seedBlock, existing, notes) {
  const seedCal = calibrationBlock(seedBlock);
  const old = existing ? calibrationBlock(existing) : null;
  if (!old || !seedCal) return seedBlock;
  for (const k of CALIBRATION_KEYS) if (!(k in old.values)) { notes.push("Existing calibration block is incomplete; using the template block."); return seedBlock; }
  if (!/^\d+$/.test(old.values.observations) || rateNumber(old.values.calibration_factor) === null) {
    notes.push("Existing calibration block has a non-numeric calibration_factor or observations; using the template block.");
    return seedBlock;
  }
  const observations = Number(old.values.observations);
  const basis = ratesBasis(seedBlock);
  if (observations > 0 && basis && old.values.calibration_basis !== basis) {
    notes.push(`Calibration reset: its ${observations} observation(s) were measured against basis '${old.values.calibration_basis}', not the template's '${basis}'.`);
    return seedBlock;
  }
  notes.push("Calibration block preserved.");
  return seedBlock.slice(0, seedCal.index) + old.body + seedBlock.slice(seedCal.index + seedCal.length);
}
function existingOperatorRows(existing, seedBlock) {
  if (!existing) return [];
  const template = templateModelRates(seedBlock);
  const ids = new Set();
  for (const t of tablesRates(seedBlock)) {
    if (!t.header.includes("Model ID")) continue;
    for (const r of t.rows) { const id = String(r["Model ID"] || "").trim(); if (id && id !== "—") ids.add(id.toLowerCase()); }
  }
  const table = tablesRates(existing).find((t) => t.header.includes("Model (as routed)") && [...RATE_COLUMNS, "Model ID", "Tier"].every((c) => t.header.includes(c)));
  if (!table) return [];
  return table.rows.filter((r) => {
    const name = r["Model (as routed)"];
    const id = String(r["Model ID"] || "").trim();
    const retired = id === "—" && /\(retired\)$/i.test(name || "");
    return name && !/^\(additional\)/.test(name) && !template.has(name) && !retired && !ids.has(id.toLowerCase());
  });
}
function addOperatorRows(content, existing, seedBlock, notes) {
  const kept = [];
  const names = new Set();
  for (const row of existingOperatorRows(existing, seedBlock)) {
    const name = row["Model (as routed)"];
    if (names.has(name)) continue;
    if (!isOperatorRow(row)) { notes.push(`Dropped malformed operator row '${name}' (-DropMalformedRows).`); continue; }
    names.add(name);
    kept.push(row.__raw);
  }
  if (!kept.length) return content;
  notes.push(`Preserved ${kept.length} operator-added model row(s).`);
  const lines = content.split("\n");
  const anchor = lines.findIndex((l) => /^\|\s*\(additional\)/.test(l));
  if (anchor < 0) return content;
  lines.splice(anchor, 0, ...kept);
  return lines.join("\n");
}

/**
 * Initialize-SquadConsumptionRates.ps1. mode: "seed" (default), "check" or "reseed".
 * Returns { code, lines } where lines are what the PowerShell helper prints.
 */
export function ratesRun(indexes, squadRoot, { mode = "seed", dropMalformed = false, write = (p, d) => writeAtomic(p, d) } = {}) {
  const lines = [];
  const seedBlock = templateSeedBlock(indexes);
  const target = path.join(squadRoot, "consumption-rates.md");
  const report = (shape) => {
    for (const w of shape.warnings) lines.push(`WARN: ${w}`);
    for (const f of shape.failures) lines.push(`FAIL: ${f}`);
    if (!shape.failures.length) lines.push(`OK: ${target} passes the consumption-rates shape check.`);
  };
  if (mode === "check") {
    if (!fs.existsSync(target)) { lines.push(`FAIL: ${target} does not exist.`); return { code: 1, lines }; }
    const shape = ratesShape(readTextFile(target), seedBlock);
    report(shape);
    return { code: shape.failures.length ? 1 : 0, lines };
  }
  const existing = fs.existsSync(target) ? readTextFile(target) : null;
  if (existing && mode !== "reseed") {
    const current = ratesShape(existing, seedBlock);
    if (!current.failures.length) {
      report(current);
      lines.push("UNCHANGED: existing file is valid; pass -Reseed to rewrite it from the template.");
      return { code: 0, lines };
    }
    lines.push(`Existing file failed the shape check (${current.failures.length} problem(s)); reseeding from the template.`);
  }
  const malformed = existingOperatorRows(existing, seedBlock).filter((r) => !isOperatorRow(r));
  if (malformed.length && !dropMalformed) {
    lines.push(`FAIL: refusing to rewrite ${target}; it would delete ${malformed.length} malformed operator-added row(s): ${malformed.map((r) => `'${r["Model (as routed)"]}'`).join(", ")}. File left untouched.`);
    return { code: 1, lines };
  }
  const notes = [];
  let content = mergeCalibration(seedBlock, existing, notes);
  content = addOperatorRows(content, existing, seedBlock, notes);
  fs.mkdirSync(squadRoot, { recursive: true });
  write(target, Buffer.from(content, "utf8"));
  lines.push(...notes);
  const written = ratesShape(readTextFile(target), seedBlock);
  report(written);
  if (written.failures.length) return { code: 1, lines };
  lines.push(`SEEDED: ${target}`);
  return { code: 0, lines };
}

// -------------------------------------------------------- ledger (consumption.md)

const ci = (s) => String(s ?? "").toLowerCase();
function ledgerNumber(v) {
  const c = String(v ?? "").replace(/[*$,]/g, "").trim();
  return /^-?\d+(\.\d+)?$/.test(c) ? Number(c) : null;
}
function lcThreshold(v) {
  const c = String(v ?? "").replace(/\\/g, "").trim();
  const m = /(?:≤|<=)\s*(\d+(?:\.\d+)?)\s*([KMG]?)/i.exec(c);
  if (!m) return null;
  const mult = { K: 1e3, M: 1e6, G: 1e9 }[m[2].toUpperCase()] || 1;
  return Number(m[1]) * mult;
}
export function rateKey(v) {
  const t = String(v ?? "").replace(/`/g, "").replace(/\((copilot|preview)\)/gi, "").trim().toLowerCase();
  const key = t.replace(/[\s_]+/g, "-").replace(/-{2,}/g, "-").replace(/^-+|-+$/g, "");
  if (["fusion", "copilot-fusion", "fusion-standard", "copilot-fusion-standard", "hydrafusion-standard", "hydrafusion-efficiency"].includes(key)) return "fusion-standard";
  if (["hydrafusion", "fusion-high", "copilot-fusion-high", "hydrafusion-high", "hydrafusion-balance"].includes(key)) return "hydrafusion";
  if (["hydrafusion-max", "fusion-max", "copilot-fusion-max"].includes(key)) return "hydrafusion-max";
  return key;
}
/** PowerShell hashtables compare string keys case-insensitively. */
class CiMap {
  constructor() { this.m = new Map(); }
  has(k) { return this.m.has(ci(k)); }
  get(k) { return this.m.get(ci(k)); }
  set(k, v) { this.m.set(ci(k), v); }
  get size() { return this.m.size; }
}
const FUSION_FALLBACKS = [
  { Key: "fusion-standard", Name: "Copilot Fusion Standard", Tier: "fast", Input: 0.40, Cached: 0.025, CacheWrite: 0.50, Output: 2.00, LcInput: 0.80, LcCached: 0.05, LcCacheWrite: 1.00, LcOutput: 3.00,
    Aliases: ["Copilot Fusion Standard", "fusion-standard", "fusion", "copilot-fusion", "copilot-fusion-standard", "hydrafusion-standard", "hydrafusion-efficiency"] },
  { Key: "hydrafusion", Name: "Copilot Fusion High", Tier: "default", Input: 0.60, Cached: 0.04, CacheWrite: 0.75, Output: 3.00, LcInput: 1.20, LcCached: 0.08, LcCacheWrite: 1.50, LcOutput: 4.50,
    Aliases: ["Copilot Fusion High", "HydraFusion", "hydrafusion", "fusion-high", "copilot-fusion-high", "hydrafusion-high", "hydrafusion-balance"] },
  { Key: "hydrafusion-max", Name: "Copilot Fusion Max", Tier: "default", Input: 0.80, Cached: 0.05, CacheWrite: 1.00, Output: 4.00, LcInput: 1.60, LcCached: 0.10, LcCacheWrite: 2.00, LcOutput: 6.00,
    Aliases: ["Copilot Fusion Max", "HydraFusion Max", "hydrafusion-max", "fusion-max", "copilot-fusion-max"] },
];
/** Get-RateTableLocal. */
export function rateTable(content) {
  const byModel = new CiMap();
  const byTier = new CiMap();
  const byNormalized = new CiMap();
  if (!content) return { byModel, byTier, byNormalized };
  const cols = ["Input", "Cached", "Cache write", "Output"];
  const hasCol = (t, c) => t.header.some((h) => ci(h) === ci(c));
  for (const t of tablesLedger(content)) {
    if (cols.some((c) => !hasCol(t, c))) continue;
    const isTier = hasCol(t, "Priced as");
    const keyCol = isTier ? "Priced as" : t.header[0];
    for (const row of t.rows) {
      const key = row[keyCol];
      if (!key) continue;
      const nums = cols.map((c) => ledgerNumber(row[c]));
      if (nums.includes(null)) continue;
      const rate = { input: nums[0], cached: nums[1], cache_write: nums[2], output: nums[3], pricedAsName: key };
      const lcCols = ["LC Input", "LC Cached", "LC Cache write", "LC Output"];
      const thr = hasCol(t, "LC Threshold") ? lcThreshold(row["LC Threshold"]) : null;
      const lcNums = lcCols.filter((c) => hasCol(t, c)).map((c) => ledgerNumber(row[c]));
      if (thr !== null && lcNums.length === lcCols.length) {
        rate.long_context_threshold = thr;
        [rate.lc_input, rate.lc_cached, rate.lc_cache_write, rate.lc_output] = lcNums;
      }
      if (isTier) {
        if (hasCol(t, "Tier")) rate.tier = row.Tier;
        if (!byModel.has(key)) byModel.set(key, rate);
        const nk = rateKey(key);
        if (!byNormalized.has(nk)) byNormalized.set(nk, rate);
        if (rate.tier && !byTier.has(rate.tier)) byTier.set(rate.tier, rate);
      } else {
        byModel.set(key, rate);
        if (hasCol(t, "Model ID")) {
          const id = String(row["Model ID"] || "").replace(/`/g, "").trim();
          if (id && id !== "—" && !byModel.has(id)) byModel.set(id, rate);
          if (id && id !== "—") byNormalized.set(rateKey(id), rate);
        }
        byNormalized.set(rateKey(key), rate);
        if (hasCol(t, "Tier") && row.Tier && !byTier.has(row.Tier)) byTier.set(row.Tier, rate);
      }
    }
  }
  if (byModel.size > 0) {
    for (const s of FUSION_FALLBACKS) {
      if (!byNormalized.has(s.Key)) {
        const r = { input: s.Input, cached: s.Cached, cache_write: s.CacheWrite, output: s.Output, pricedAsName: s.Name, tier: s.Tier,
          long_context_threshold: 272000, lc_input: s.LcInput, lc_cached: s.LcCached, lc_cache_write: s.LcCacheWrite, lc_output: s.LcOutput };
        byModel.set(s.Name, r); byModel.set(s.Key, r); byNormalized.set(s.Key, r);
      }
      const resolved = byNormalized.get(s.Key);
      for (const a of s.Aliases) if (!byModel.has(a)) byModel.set(a, resolved);
    }
  }
  return { byModel, byTier, byNormalized };
}
function calibrationFactor(content) {
  const sec = /^##\s+Calibration\s*$[\s\S]*?```yaml\r?\n([\s\S]*?)\r?\n```/m.exec(content || "");
  if (!sec) return 1.0;
  const m = /^\s*calibration_factor:\s*([\d.]+)\s*$/m.exec(sec[1]);
  return m ? Number(m[1]) : 1.0;
}
/** Get-RosterLocal without connector bindings (refused upstream of this call). */
function rosterOf(teamContent, charters) {
  const roster = [];
  for (const t of tablesLedger(teamContent)) {
    if (!t.header.some((h) => ci(h) === "role")) continue;
    const primaryHeader = ["Agent Name (Primary)", "Primary Agent", "Primary", "Agent"].find((h) => t.header.some((x) => ci(x) === ci(h)));
    if (!primaryHeader) continue;
    const col = (name) => t.header.find((x) => ci(x) === ci(name));
    for (const row of t.rows) {
      const names = [];
      for (const c of [col(primaryHeader), col("Alternate Agents")]) {
        if (!c) continue;
        for (const n of String(row[c] || "").split(/[,;]|\s\/\s/)) {
          const tn = n.trim();
          if (tn && tn !== "—" && tn !== "-") names.push(tn);
        }
      }
      const role = String(row[col("Role")] || "").trim();
      if (!role) continue;
      // History written after an upgrade names the replacement charter.
      for (const n of [...names]) {
        const replacement = charters.current(n, role);
        if (!names.includes(replacement)) names.push(replacement);
      }
      roster.push({
        role,
        agentNames: names,
        // History written before an upgrade keeps the retired name, even after Doctor rewrites the row.
        retiredNames: charters.retiredFor(names, role),
        memberName: col("Member Name") ? String(row[col("Member Name")] || "").trim() : "",
        primaryAgent: String(row[col(primaryHeader)] || "").trim(),
        tier: col("Model Tier") ? String(row[col("Model Tier")] || "").trim() : "",
        alignedRole: "",
        selectionCue: col("Selection Cue") ? String(row[col("Selection Cue")] || "") : "",
        tieBreak: charters.skillsFirst,
      });
    }
    break;
  }
  return roster;
}
// For an agent listed on several roster rows without a Member Name: the only row whose Selection Cue
// contains the recorded cue, else the only row the agent leads.
function selectAgentRow(rows, agent, selectionCue) {
  const cue = ci(selectionCue);
  if (cue) {
    const cued = rows.filter((r) => ci(r.selectionCue).includes(cue));
    if (cued.length === 1) return cued[0];
  }
  const leads = rows.filter((r) => ci(r.primaryAgent) === ci(agent) || ci(r.retiredPrimary) === ci(agent));
  return leads.length === 1 ? leads[0] : null;
}
function resolveRoleForAgent(agentName, memberName, roster, selectionCue = "") {
  const member = String(memberName || "").trim();
  let matches = [];
  roster.forEach((row, i) => { if (row.agentNames.some((n) => ci(n) === ci(agentName))) matches.push({ index: i, row }); });
  if (!matches.length) {
    roster.forEach((row, i) => { if (row.retiredNames.has(ci(agentName))) matches.push({ index: i, row }); });
    // A charter can be listed by several rows; the row it leads is the retired agent's role.
    if (!member && matches.length > 1) {
      const leads = matches.filter((m) => ci(m.row.retiredNames.get(ci(agentName))) === ci(m.row.primaryAgent));
      if (leads.length === 1) matches = leads;
    }
  }
  const base = (status, extra = {}) => ({ index: null, role: agentName, classificationRole: agentName, memberName: "", tier: "", aggregateKey: agentName, status, ...extra });
  if (!matches.length) return base(agentName === "Squad Connector" ? "connector-unregistered" : "unmapped");
  if (member) {
    matches = matches.filter((m) => String(m.row.memberName || "").trim() === member);
    if (!matches.length) return base("member-not-found", { memberName: member, aggregateKey: `${agentName}\n${member}` });
  }
  let shared = false;
  if (!member && matches.length > 1 && agentName !== "Squad Connector" && matches.every((m) => m.row.tieBreak)) {
    const chosen = selectAgentRow(matches.map((m) => m.row), agentName, selectionCue);
    if (chosen) { matches = matches.filter((m) => m.row === chosen); shared = true; }
  }
  if (!member && matches.length > 1) return base("ambiguous-missing-member");
  if (matches.length > 1) return base("ambiguous-member", { memberName: member, aggregateKey: `${agentName}\n${member}` });
  const { index, row } = matches[0];
  const resolvedMember = member || String(row.memberName || "").trim();
  return {
    index, role: row.role, classificationRole: row.alignedRole || row.role, memberName: resolvedMember, tier: row.tier,
    // One agent on two member-less rows keeps one aggregate per role.
    aggregateKey: resolvedMember ? `${agentName}\n${resolvedMember}` : shared ? `${agentName}\n${row.role}\n` : agentName, status: "ok",
  };
}
const H3_HEADING = /^###[ \t]+(\S.*)$/gm;
function historyEntryCount(content) { return (String(content).match(/^###[ \t]+\S/gm) || []).length; }
export function shortIdentityHash(text) { return sha256Hex(Buffer.from(text, "utf8")).slice(0, 8); }
function historyIdentities(content) { return [...String(content).matchAll(H3_HEADING)].map((m) => shortIdentityHash(m[1].trim())); }

function identityGuard(consumptionContent, currentByFile, postWrite) {
  const failures = [];
  const warnings = [];
  const d = /^###\s+Derivation\s*?\r?\n[\s\S]*?```text\r?\n([\s\S]*?)\r?\n```/m.exec(consumptionContent);
  const body = d ? d[1] : "";
  const tagged = (body.match(/^.+\.md — \d+ block\(s\) — identities: .*$/gm) || []).length;
  if (tagged === 0) {
    if (postWrite) return { legacy: true, failures: ["History identity guard: consumption.md's ### Derivation block records no history-entry identities. This is the Scribe's post-write self-check (-ExpectedHistoryCounts was supplied), which always follows a fresh write, so a missing Derivation here is a bad paste, not a legacy ledger -- rerun this helper with -Write, which writes identity lines for every history file."], warnings: [] };
    return { legacy: true, failures: [], warnings: ["consumption.md's ### Derivation block records no history-entry identities yet (an older-format ledger); the C2 overwrite/removal guard cannot check it and only warns until the next rewrite records identities."] };
  }
  const recorded = new Map();
  for (const m of body.matchAll(/^(.+\.md) — \d+ block\(s\)(.*)$/gm)) {
    const file = m[1].trim();
    const ids = /— identities: (.*)$/.exec(m[2]);
    if (!ids) continue;
    const text = ids[1].trim();
    const list = text && text !== "(none)" ? text.split(",").map((s) => s.trim()) : [];
    if (list.some((x) => !/^[0-9a-f]{8}$/i.test(x))) continue;
    recorded.set(file, list);
  }
  for (const file of [...currentByFile.keys()].sort(COLLATOR.compare)) {
    if (!currentByFile.get(file).length || recorded.has(file)) continue;
    const msg = `consumption.md's ### Derivation block has no recorded identities for '${file}', even though other history files in the same block carry them (a partial paste); the C2 guard cannot check '${file}' this run.`;
    if (postWrite) failures.push(`History identity guard: ${msg} This is the Scribe's post-write self-check, so a partial paste must not pass -- rerun this helper with -Write, which writes identity lines for every history file, not just some.`);
    else warnings.push(msg);
  }
  for (const [file, rec] of recorded) {
    if (!rec.length) continue;
    const cur = currentByFile.get(file) || [];
    if (rec.length > cur.length) {
      failures.push(`History identity guard: '${file}' recorded ${rec.length} entry identity(ies) in consumption.md but history/ now holds only ${cur.length}; an entry was removed.`);
      continue;
    }
    if (rec.some((id, i) => ci(id) !== ci(cur[i]))) failures.push(`History identity guard: '${file}' entry identities recorded in consumption.md are not a prefix of history/'s current identities (an entry was overwritten or reordered rather than only appended to).`);
  }
  return { legacy: false, failures, warnings };
}

function consumptionBlocks(content, source) {
  const full = /^####[ \t]+Consumption([ \t]+[-\u2013\u2014][ \t]+Orchestration)?[ \t]*(?:\r?\n)+(`{1,3})json\r?\n([\s\S]*?)\r?\n(`{1,3})[ \t]*(?=\r?\n|$)/gm;
  const heading = /^####[ \t]+Consumption([ \t]+[-\u2013\u2014][ \t]+Orchestration)?[^\r\n]*/gm;
  const byIndex = new Map();
  for (const m of content.matchAll(full)) byIndex.set(m.index, m);
  const out = [];
  let ordinal = 0;
  for (const h of content.matchAll(heading)) {
    ordinal++;
    const m = byIndex.get(h.index);
    if (!m) {
      out.push({ source, isOrchestration: Boolean(h[1]), fields: null, order: [], orderOk: false, nonNumeric: [],
        parseError: "heading found but no valid fenced ```json block follows it (bad fence, or non-JSON content immediately after the heading).",
        collapsedFence: false, ordinal, offset: h.index });
      continue;
    }
    const json = m[3];
    const order = [...json.matchAll(/^\s*"([a-z_]+)"\s*:/gm)].map((x) => x[1]);
    let parsed = null;
    let parseError = null;
    try { parsed = JSON.parse(json); if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) { parseError = "not a JSON object"; parsed = null; } } catch (e) { parseError = e.message; }
    const nonNumeric = parsed ? order.filter((f) => !CONSUMPTION_TEXT_FIELDS.includes(f) && typeof parsed[f] !== "number") : [];
    const orderOk = order.length === CONSUMPTION_ORDER.length && CONSUMPTION_ORDER.every((f, i) => ci(f) === ci(order[i]));
    out.push({ source, isOrchestration: Boolean(m[1]), fields: parsed, order, orderOk, nonNumeric, parseError,
      collapsedFence: m[2].length !== 3 || m[4].length !== 3, ordinal, offset: m.index });
  }
  return out;
}
function resolveRateForBlock(block, rates, warnings) {
  const raw = String(block.fields.priced_as ?? "");
  const trimmed = raw.trim();
  if (raw && rates.byModel.has(raw)) return rates.byModel.get(raw);
  if (trimmed && trimmed !== raw && rates.byModel.has(trimmed)) {
    warnings.push(`WARN: ${block.source}: priced_as '${raw}' only resolves to a rate row after trimming surrounding whitespace (to '${trimmed}').`);
    return rates.byModel.get(trimmed);
  }
  const pk = rateKey(raw);
  if (pk && rates.byNormalized.has(pk)) return rates.byNormalized.get(pk);
  const mk = rateKey(String(block.fields.model ?? ""));
  if (mk && mk !== "unknown" && rates.byNormalized.has(mk)) {
    warnings.push(`WARN: ${block.source}: priced_as '${raw}' has no rate row; priced at its recorded model '${block.fields.model}' instead.`);
    return rates.byNormalized.get(mk);
  }
  const tierRaw = String(block.fields.model_tier ?? "");
  const tierTrim = tierRaw.trim();
  if (tierRaw && rates.byTier.has(tierRaw)) {
    warnings.push(`WARN: ${block.source}: priced_as '${raw}' has no rate row; priced at the '${tierRaw}' tier fallback instead.`);
    return rates.byTier.get(tierRaw);
  }
  if (tierTrim && tierTrim !== tierRaw && rates.byTier.has(tierTrim)) {
    warnings.push(`WARN: ${block.source}: priced_as '${raw}' has no rate row; priced at the '${tierTrim}' tier fallback instead (model_tier resolved only after trimming whitespace).`);
    return rates.byTier.get(tierTrim);
  }
  if (rates.byTier.has("default")) {
    warnings.push(`WARN: ${block.source}: priced_as '${raw}' and model_tier '${tierRaw}' neither resolve to a rate row; this is a pre-baseline/legacy block (or no baseline was supplied to scope it), so it is priced at the 'default' tier rather than failing.`);
    return rates.byTier.get("default");
  }
  throw new WriterExit(3, `Measure-SquadLedger: block in '${block.source}' has priced_as '${raw}' and model_tier '${tierRaw}', neither of which resolves to a rate row. Refusing to price at 0 -- fix consumption-rates.md or the block.`);
}
function newAggregate(label) {
  return { label, blocks: [], turns: 0, input: 0, cached: 0, cacheWrite: 0, output: 0, cost: 0, basis: "estimated", member: "", agent: "", tier: "", models: [], modelSources: [], pricedAsUsed: [] };
}
function addBlock(agg, block, rates, factor, warnings) {
  const rate = resolveRateForBlock(block, rates, warnings);
  const f = block.fields;
  const turns = Number(f.internal_turns), inTok = Number(f.input_tokens), cached = Number(f.cached_tokens), cw = Number(f.cache_write_tokens), out = Number(f.output_tokens);
  let eff = rate;
  if (rate.long_context_threshold !== undefined && inTok + cached > rate.long_context_threshold) {
    eff = { ...rate, input: rate.lc_input, cached: rate.lc_cached, cache_write: rate.lc_cache_write, output: rate.lc_output };
  }
  const cost = ((inTok * eff.input + cached * eff.cached + cw * eff.cache_write + out * eff.output) / 1000000.0) * factor;
  agg.turns += turns; agg.input += inTok; agg.cached += cached; agg.cacheWrite += cw; agg.output += out; agg.cost += cost;
  if (String(f.basis) === "tier-default") agg.basis = "tier-default";
  agg.blocks.push({ block, rate: eff, cost });
  const addCi = (list, v) => { if (v && !list.some((x) => ci(x) === ci(v))) list.push(v); };
  addCi(agg.models, String(f.model ?? ""));
  addCi(agg.modelSources, String(f.model_source ?? ""));
  addCi(agg.pricedAsUsed, String(eff.pricedAsName ?? ""));
}
function entryRecords(content, agentName) {
  const heads = [...content.matchAll(H3_HEADING)];
  return heads.map((h, i) => {
    const start = h.index;
    const end = i + 1 < heads.length ? heads[i + 1].index : content.length;
    const text = content.slice(start, end);
    const field = (name) => {
      const m = new RegExp(`^[ \\t]*[*-][ \\t]+${name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}:[ \\t]*([^\\r\\n]*)`, "mi").exec(text);
      return m ? m[1].trim() : "";
    };
    const title = h[1].trim();
    const stamp = title.split(/\s+/)[0];
    let deliverable = field("Deliverable").replace(/`/g, "").trim().replace(/\\/g, "/").toLowerCase();
    if (["none", "n/a", "-", "—"].includes(deliverable)) deliverable = "";
    return {
      agent: agentName, start, end, timestamp: /^\d{4}-\d\d-\d\dT/.test(stamp) ? stamp : "", identity: shortIdentityHash(title),
      hasConsumption: false, turn: field("Turn"), workstream: field("Workstream").toLowerCase(), memberName: field("Member Name"),
      selectionCue: field("Selection Cue"),
      title, deliverable, request: field("Request"), outcome: field("Outcome"), cost: 0, seq: 0,
    };
  });
}
function unitEconomics(entries, roster, totalCredits, orchestrationCredits) {
  const sorted = [...entries].sort((a, b) => (a.timestamp === b.timestamp ? a.seq - b.seq : COLLATOR.compare(a.timestamp, b.timestamp)));
  const seen = new Set();
  for (const e of sorted) {
    const role = resolveRoleForAgent(e.agent, e.memberName, roster, e.selectionCue).classificationRole;
    e.isReview = REVIEW_ROLES.includes(String(role).toLowerCase());
    e.isRework = false;
    if (e.deliverable) {
      const key = `${e.agent.toLowerCase()}|${e.deliverable}`;
      if (seen.has(key)) e.isRework = true; else seen.add(key);
    }
  }
  const reviews = sorted.filter((e) => e.isReview);
  const verdictOf = (outcome) => {
    const m = /\b(pass-with-findings|pass|approved?|fail(ed)?|reject(ed)?|blocked)\b/i.exec(outcome);
    if (!m) return "unknown";
    return /^(pass|approv)/i.test(m[0]) ? "accepted" : "rejected";
  };
  const reviewText = (r) => `${r.request} ${r.outcome}`.replace(/`/g, "").replace(/\\/g, "/").toLowerCase();
  const leafOf = (p) => p.split("/").pop();
  const mentionsLeaf = (text, p) => { const leaf = leafOf(p); return Boolean(leaf) && new RegExp(`(?<![\\w./-])${leaf.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}(?![\\w-])`).test(text); };
  const mentionsDeliverable = (r, p) => { const t = reviewText(r); return t.includes(p) || mentionsLeaf(t, p); };
  const namesDeliverable = (r, p, groupPaths) => {
    const t = reviewText(r);
    if (t.includes(p)) return true;
    const leaf = leafOf(p);
    return groupPaths.filter((g) => leafOf(g) === leaf).length <= 1 && mentionsLeaf(t, p);
  };
  const latest = new Map();
  const work = sorted.filter((e) => !e.isReview && e.deliverable);
  for (const w of work) {
    const group = reviews.filter((r) => r.turn && r.turn === w.turn && r.workstream === w.workstream);
    const groupPaths = [...new Set(work.filter((x) => x.turn === w.turn && x.workstream === w.workstream).map((x) => x.deliverable))];
    const naming = group.filter((g) => namesDeliverable(g, w.deliverable, groupPaths));
    let covering = null;
    if (naming.length) covering = naming[naming.length - 1];
    else for (const g of group) if (!groupPaths.some((p) => mentionsDeliverable(g, p))) covering = g;
    const status = covering ? verdictOf(covering.outcome) : "unknown";
    latest.set(w.deliverable, status === "unknown" ? "unreviewed" : status);
  }
  const rework = sorted.filter((e) => e.isRework);
  const reworkDeliverables = new Set(rework.map((r) => r.deliverable));
  const acceptedKeys = [...latest.keys()].filter((k) => latest.get(k) === "accepted");
  const accepted = acceptedKeys.length;
  const reworkCredits = rework.reduce((s, r) => s + r.cost / 0.01, 0);
  return {
    deliverablesProduced: latest.size, accepted,
    rejected: [...latest.values()].filter((v) => v === "rejected").length,
    unreviewed: [...latest.values()].filter((v) => v === "unreviewed").length,
    dispatches: sorted.length, reworkDispatches: rework.length,
    firstPassYieldPct: accepted > 0 ? (acceptedKeys.filter((k) => !reworkDeliverables.has(k)).length / accepted) * 100 : null,
    estCreditsPerAccepted: accepted > 0 ? totalCredits / accepted : null,
    reworkSharePct: totalCredits > 0 ? (reworkCredits / totalCredits) * 100 : null,
    orchestrationSharePct: totalCredits > 0 ? (orchestrationCredits / totalCredits) * 100 : null,
  };
}
function unitEconomicsLines(ue) {
  const count = (v) => String(Math.trunc(v));
  const credits = (v) => (v === null ? "n/a" : fmtN(v, 2));
  const pct = (v) => (v === null ? "n/a" : fmtN(v, 1) + "%");
  return [
    "## Unit Economics (value)", "",
    "| Measure | Value | Label |", "| ------- | ----- | ----- |",
    `| Deliverables produced | ${count(ue.deliverablesProduced)} | derived |`,
    `| Accepted by an independent review | ${count(ue.accepted)} | derived |`,
    `| Rejected | ${count(ue.rejected)} | derived |`,
    `| Unreviewed | ${count(ue.unreviewed)} | derived |`,
    `| Dispatches (excluding Scribe) | ${count(ue.dispatches)} | derived |`,
    `| Rework dispatches | ${count(ue.reworkDispatches)} | derived |`,
    `| First-pass yield | ${pct(ue.firstPassYieldPct)} | derived |`,
    `| Est. credits per accepted deliverable | ${credits(ue.estCreditsPerAccepted)} | estimated |`,
    `| Rework share of est. credits | ${pct(ue.reworkSharePct)} | estimated |`,
    `| Orchestration share of est. credits | ${pct(ue.orchestrationSharePct)} | estimated |`,
    "",
    "Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).",
    "",
  ];
}
/** Get-ConsumptionWithSectionLocal: replace a `##` section, or insert it before the first matching heading. */
function withSection(text, sectionLines, headingRe, insertBefore) {
  const nl = text.includes("\r\n") ? "\r\n" : "\n";
  const lines = text.split(/\r?\n/);
  let start = lines.findIndex((l) => headingRe.test(l));
  let insertAt;
  if (start >= 0) {
    let end = lines.length;
    for (let j = start + 1; j < lines.length; j++) if (/^##\s/.test(lines[j])) { end = j; break; }
    lines.splice(start, end - start);
    insertAt = start;
  } else {
    insertAt = lines.length;
    outer: for (const re of insertBefore) {
      for (let i = 0; i < lines.length; i++) if (re.test(lines[i])) { insertAt = i; break outer; }
    }
  }
  lines.splice(insertAt, 0, ...sectionLines);
  return lines.join(nl);
}
function costComparisonUpdate(indexes, text, costUsd, credits, agentCount) {
  const nl = text.includes("\r\n") ? "\r\n" : "\n";
  const issues = [];
  const heading = /^##[ \t]+Cost Comparison[^\r\n]*(?:\r?\n|$)/m.exec(text);
  const added = !heading;
  const start = added ? text.length : heading.index + heading[0].length;
  const next = /^##[ \t]+/m.exec(text.slice(start));
  const length = next ? next.index : text.length - start;
  let body = text.slice(start, start + length);
  const number = "[0-9][0-9,]*(?:\\.\\d+)?";
  const figure = new RegExp(`^\\*\\*\\$(${number}) \\(~(${number}) AI credits\\)\\*\\*$`);
  const line = /^This run consumed an estimated (\*\*\$[^*\r\n]+\*\*)[^\r\n]*/m.exec(body);
  const numeric = line ? figure.exec(line[1]) : null;
  const baselineRe = new RegExp(`estimated at \\*\\*\\$(${number}) \\(~${number} AI credits\\)\\*\\*`);
  if (line && (numeric || baselineRe.test(line[0]))) {
    if (numeric) {
      const qc = Number(numeric[1].replace(/,/g, ""));
      const qr = Number(numeric[2].replace(/,/g, ""));
      if (netRound(qc, 4) !== netRound(costUsd, 4)) issues.push("Cost Comparison estimated cost differs from the derived ledger total.");
      if (netRound(qr, 2) !== netRound(credits, 2)) issues.push("Cost Comparison estimated credits differ from the derived ledger total.");
    } else issues.push("Cost Comparison has no recognizable estimated squad figures; run -Write to finalize it.");
    const figureEnd = line.index + line[0].indexOf(line[1]) + line[1].length;
    let updated = `This run consumed an estimated **$${fmtF(costUsd, 4)} (~${fmtF(credits, 2)} AI credits)**` + body.slice(figureEnd, line.index + line[0].length);
    updated = updated.split("<n>").join(String(agentCount));
    updated = updated.replace(/across \d+ specialized agent\(s\) \(squad figure only;/i, `across ${agentCount} specialized agent(s) (squad figure only;`);
    updated = updated.replace(/ \(stale — refreshed at run end\)$/i, "");
    const baseline = baselineRe.exec(updated);
    const saving = /(?:a )?saving of about \*\*([+-]?\d+(?:\.\d+)?|<savings-pct>)%\*\*/i.exec(updated);
    if (baseline && saving) {
      const manual = Number(baseline[1].replace(/,/g, ""));
      const pctText = saving[1];
      const pctStart = saving.index + saving[0].indexOf(pctText);
      if (manual > 0) {
        const digits = pctText.includes(".") ? Math.min(15, pctText.split(".")[1].length) : 0;
        const expected = fmtF((100.0 * (manual - costUsd)) / manual, digits);
        if (pctText === "<savings-pct>" || Number(pctText) !== Number(expected)) issues.push("Cost Comparison saving differs from the supplied manual baseline and derived total.");
        updated = updated.slice(0, pctStart) + expected + updated.slice(pctStart + pctText.length);
      } else {
        issues.push("Cost Comparison saving is unavailable with a non-positive manual baseline.");
        updated = updated.slice(0, saving.index) + "saving unavailable (non-positive manual baseline)" + updated.slice(saving.index + saving[0].length);
      }
    } else if (saving) {
      issues.push("Cost Comparison saving has no recognizable manual baseline.");
      updated = updated.slice(0, saving.index) + "saving unavailable (manual baseline unavailable)" + updated.slice(saving.index + saving[0].length);
    }
    body = body.slice(0, line.index) + updated + body.slice(line.index + line[0].length);
  } else {
    issues.push("Cost Comparison is missing or has no recognizable estimated squad figures; run -Write to finalize it.");
    const fallback = `This run consumed an estimated **$${fmtF(costUsd, 4)} (~${fmtF(credits, 2)} AI credits)** across ${agentCount} specialized agent(s) (squad figure only; native per-role attribution unavailable; manual baseline and saving unavailable).`;
    const seed = /^(?:n\/a \(initialization\)\.|This run has not yet dispatched|This run consumed an estimated)[^\r\n]*/m.exec(body);
    if (seed) body = body.slice(0, seed.index) + fallback + body.slice(seed.index + seed[0].length);
    else body = `${nl}${fallback}${nl}${nl}` + body;
  }
  let result;
  if (added) {
    const template = refText(indexes, "consumption.md");
    const disclaimer = (/^> Estimates only\.[^\r\n]*/m.exec(template) || [""])[0];
    result = text.replace(/\s+$/, "") + `${nl}${nl}## Cost Comparison (illustrative)${nl}` + body + `${nl}${disclaimer}${nl}`;
  } else result = text.slice(0, start) + body + text.slice(start + length);
  return { text: result, issues, added };
}
function orchestrationLabel(consumptionContent, fallback) {
  if (!consumptionContent) return fallback;
  const agents = [];
  for (const t of tablesLedger(consumptionContent)) {
    if (!t.header.includes("Role") || !t.header.includes("Agent")) continue;
    for (const row of t.rows) {
      if (String(row.Role || "").trim().toLowerCase() !== "orchestration") continue;
      const a = String(row.Agent || "").trim();
      if (a) agents.push(a.replace(/\s*\+\s*/g, "+"));
    }
  }
  if (agents.some((a) => ci(a) === ci("Coordinator+Scribe"))) return "Coordinator+Scribe";
  if (agents.some((a) => ci(a) === ci("Squad Scribe"))) return "Squad Scribe";
  return fallback;
}
function parseExpectedCounts(value) {
  const result = new Map();
  if (value === undefined || value === null || value === true) return result;
  if (typeof value === "object") { for (const [k, v] of Object.entries(value)) result.set(k, Number(v)); return result; }
  const text = String(value).trim();
  if (!text) throw new WriterExit(1, "Measure-SquadLedger: -ExpectedHistoryCounts is blank.");
  const pairs = [];
  if (text.startsWith("{")) {
    let obj;
    try { obj = JSON.parse(text); } catch (e) { throw new WriterExit(1, `Measure-SquadLedger: -ExpectedHistoryCounts JSON is not valid: ${e.message}`); }
    for (const [k, v] of Object.entries(obj)) pairs.push([k, v]);
  } else {
    for (const part of text.replace(/^@\{\s*/, "").replace(/\s*\}$/, "").split(/[;,]/)) {
      if (!part.trim()) continue;
      const m = /^\s*['"]?([^='"]+?)['"]?\s*=\s*(\d+)\s*$/.exec(part);
      if (!m) throw new WriterExit(1, `Measure-SquadLedger: -ExpectedHistoryCounts entry '${part.trim()}' is not 'Agent Name=<count>'.`);
      pairs.push([m[1].trim(), Number(m[2])]);
    }
  }
  const seen = new Set();
  for (const [k, v] of pairs) {
    const n = Number(v);
    if (!Number.isInteger(n) || n < 0) throw new WriterExit(1, `Measure-SquadLedger: -ExpectedHistoryCounts count for '${k}' must be a non-negative integer, got '${v}'.`);
    const norm = k.replace(/\.md$/, "").toLowerCase();
    if (seen.has(norm)) throw new WriterExit(1, `Measure-SquadLedger: -ExpectedHistoryCounts names '${k.replace(/\.md$/, "")}' more than once.`);
    seen.add(norm);
    result.set(k, n);
  }
  if (!result.size) throw new WriterExit(1, `Measure-SquadLedger: -ExpectedHistoryCounts '${text}' contains no 'Agent Name=<count>' entries.`);
  return result;
}
function stateRunTotalsText(stateText, costUsd, credits) {
  let parsed;
  try { parsed = JSON.parse(stateText); } catch (e) { throw new WriterExit(3, `Measure-SquadLedger -Write: state.json failed to parse: ${e.message}`); }
  if (!parsed || typeof parsed.currentRun !== "object" || parsed.currentRun === null || Array.isArray(parsed.currentRun)) throw new WriterExit(3, "Measure-SquadLedger -Write: state.json has no 'currentRun' object; nothing was written.");
  const values = [["estCostUsd", fmtF(costUsd, 4)], ["estCreditsTotal", fmtF(credits, 2)]];
  const reps = values.map(([key, value]) => {
    if (!(key in parsed.currentRun)) throw new WriterExit(3, `Measure-SquadLedger -Write: state.json currentRun has no '${key}' key; nothing was written.`);
    const found = [...stateText.matchAll(new RegExp(`"${key}"\\s*:\\s*(-?\\d+(?:\\.\\d+)?(?:[eE][+-]?\\d+)?|null)`, "g"))];
    if (found.length !== 1) throw new WriterExit(3, `Measure-SquadLedger -Write: expected exactly one numeric '${key}' in state.json, found ${found.length}; nothing was written.`);
    const m = found[0];
    return { index: m.index + m[0].length - m[1].length, length: m[1].length, value };
  }).sort((a, b) => b.index - a.index);
  let text = stateText;
  for (const r of reps) text = text.slice(0, r.index) + r.value + text.slice(r.index + r.length);
  return text;
}
function fragmentReplace(consumptionText, fragmentLines) {
  const nl = consumptionText.includes("\r\n") ? "\r\n" : "\n";
  const lines = consumptionText.split(/\r?\n/);
  let start = -1, derivation = -1, open = -1, close = -1;
  for (let i = 0; i < lines.length; i++) {
    if (start < 0) { if (/^##\s+Attribution\s*$/.test(lines[i])) start = i; }
    else if (derivation < 0) { if (/^###\s+Derivation\s*$/.test(lines[i])) derivation = i; }
    else if (open < 0) { if (/^```/.test(lines[i])) open = i; else if (/^#{1,3}\s/.test(lines[i])) break; }
    else if (/^```\s*$/.test(lines[i])) { close = i; break; }
  }
  if (start < 0 || derivation < 0 || open < 0 || close < 0) throw new WriterExit(3, "Measure-SquadLedger -Write: consumption.md lacks the '## Attribution' ... '### Derivation' fenced block this mode replaces; nothing was written. Restore its shape from the consumption.md template in references/consumption.md first.");
  return [...lines.slice(0, start), ...fragmentLines, ...lines.slice(close + 1)].join(nl);
}

/**
 * Measure-SquadLedger.ps1 in history-estimator mode. mode: "render" | "write" | "check".
 * Returns { code, out: string[], warnings: string[] }.
 */
export function measureLedger(indexes, squadRoot, { mode = "render", expected = null, tx = null } = {}) {
  if (!fs.existsSync(squadRoot) || !fs.statSync(squadRoot).isDirectory()) throw new WriterExit(1, `Measure-SquadLedger: squad root not found at '${squadRoot}'.`);
  const expectedCounts = parseExpectedCounts(expected);
  if (mode === "write" && fs.existsSync(path.join(squadRoot, "federation.md"))) throw new WriterExit(2, "Measure-SquadLedger: -Write does not apply to a federation root.");
  if (fs.existsSync(path.join(squadRoot, "consumption-sessions.json"))) throw new WriterExit(2, "Measure-SquadLedger: this squad root carries an exact native-session journal (consumption-sessions.json) written by a PowerShell host; the Copilot Code writer keeps estimator accounting only. Use the cold Scribe path or a PowerShell host for this root.");
  const historyDir = path.join(squadRoot, "history");
  const historyFiles = fs.existsSync(historyDir)
    ? fs.readdirSync(historyDir, { withFileTypes: true }).filter((e) => e.isFile() && /\.md$/i.test(e.name)).map((e) => e.name).sort(COLLATOR.compare)
    : [];
  const teamContent = readTextFile(path.join(squadRoot, "team.md")) || "";
  if (/^\|.*\bBinding ID\b.*\bConnector ID\b/m.test(teamContent)) throw new WriterExit(2, "Measure-SquadLedger: connector bindings are not supported by the Copilot Code writer; use the cold Scribe path.");
  const roster = rosterOf(teamContent, roleCharters(indexes));
  const ratesPath = path.join(squadRoot, "consumption-rates.md");
  if (!fs.existsSync(ratesPath)) throw new WriterExit(2, `Measure-SquadLedger: '${ratesPath}' not found. Seed it before running this script.`);
  const ratesContent = readTextFile(ratesPath);
  const rates = rateTable(ratesContent);
  const factor = calibrationFactor(ratesContent);

  const warnings = [];
  const attributionIssues = [];
  const historyCounts = new CiMap();
  const identitiesByFile = new Map();
  const enumeration = [];
  const ordered = [];
  let orchestration = null;
  const unitEntries = [];
  for (const file of historyFiles) {
    const agentName = file.replace(/\.md$/i, "");
    const content = readTextFile(path.join(historyDir, file));
    historyCounts.set(agentName, historyEntryCount(content));
    const ids = historyIdentities(content);
    identitiesByFile.set(file, ids);
    const blocks = consumptionBlocks(content, file);
    const allEntries = entryRecords(content, agentName);
    const isScribe = ci(agentName) === ci(SCRIBE_AGENT);
    const fileEntries = isScribe ? [] : allEntries;
    enumeration.push(`${file} — ${blocks.length} block(s) — identities: ${ids.length ? ids.join(",") : "(none)"}`);
    for (const block of blocks) {
      let issue = null;
      if (block.parseError) issue = `${block.source}: JSON parse error: ${block.parseError}`;
      else if (!block.orderOk) issue = `${block.source}: field order/set does not match the contractual ten fields (got: ${block.order.join(", ")})`;
      else if (block.nonNumeric.length) issue = `${block.source}: non-numeric value in field(s): ${block.nonNumeric.join(", ")}`;
      else if (!LEGAL_MODEL_SOURCES.some((s) => ci(s) === ci(block.fields.model_source))) issue = `${block.source}: consumption block ${block.ordinal} has illegal model_source '${block.fields.model_source}' (legal values: ${LEGAL_MODEL_SOURCES.join(", ")}).`;
      if (issue) { warnings.push(`WARN: ${issue} (pre-baseline/legacy block, or no baseline supplied; not scoped for FAIL).`); continue; }
      if (block.collapsedFence) warnings.push(`WARN: ${block.source}: consumption block ${block.ordinal} has a collapsed code fence (fewer than three backticks, the mark of a write through a PowerShell double-quoted string); its JSON is intact, so it is counted. Leave the entry as it is -- never edit it in place -- and write future entries with the file edit or create tool.`);
      if (isScribe) {
        if (!orchestration) { orchestration = newAggregate("orchestration"); orchestration.agent = "Squad Scribe"; orchestration.tier = "mixed"; }
        addBlock(orchestration, block, rates, factor, warnings);
        continue;
      }
      const entry = fileEntries.find((e) => block.offset >= e.start && block.offset < e.end);
      const resolved = resolveRoleForAgent(agentName, entry ? entry.memberName : "", roster, entry ? entry.selectionCue : "");
      if (!["ok", "unmapped"].includes(resolved.status)) {
        const problem = `history/${file} consumption block ${block.ordinal} cannot be attributed for agent '${agentName}'${entry && entry.memberName ? `, member '${entry.memberName}'` : ""} (status: ${resolved.status}).`;
        warnings.push(`WARN: ${problem}`);
        attributionIssues.push(problem);
        continue;
      }
      let existing = ordered.find((o) => o.aggregateKey === resolved.aggregateKey);
      if (!existing) {
        const agg = newAggregate(resolved.role);
        if (resolved.index !== null) { agg.member = resolved.memberName; agg.tier = resolved.tier; }
        agg.agent = agentName;
        existing = { aggregateKey: resolved.aggregateKey, agentName, sortIndex: resolved.index !== null ? resolved.index : Number.MAX_SAFE_INTEGER, aggregate: agg };
        ordered.push(existing);
      }
      addBlock(existing.aggregate, block, rates, factor, warnings);
      if (entry) { entry.cost += existing.aggregate.blocks[existing.aggregate.blocks.length - 1].cost; entry.hasConsumption = true; }
    }
    for (const e of fileEntries) { e.seq = unitEntries.length; unitEntries.push(e); }
  }
  if (attributionIssues.length && mode !== "check") {
    throw new WriterExit(3, `Measure-SquadLedger: ${attributionIssues.length} history entry(ies) could not be attributed to a unique roster identity. Add Member Name to shared-agent entries and rerun. ${attributionIssues.join(" ")}`);
  }
  const roleAggregates = ordered.sort((a, b) => (a.sortIndex - b.sortIndex) || COLLATOR.compare(a.agentName, b.agentName)).map((o) => o.aggregate);
  if (orchestration) roleAggregates.push(orchestration);
  let totalTurns = 0, totalInput = 0, totalCached = 0, totalCacheWrite = 0, totalOutput = 0, totalCost = 0;
  for (const a of roleAggregates) { totalTurns += a.turns; totalInput += a.input; totalCached += a.cached; totalCacheWrite += a.cacheWrite; totalOutput += a.output; totalCost += a.cost; }
  const totalCredits = totalCost / 0.01;

  const statePath = path.join(squadRoot, "state.json");
  let stateCost = null, stateCredits = null, stateReadError = null;
  if (fs.existsSync(statePath)) {
    try {
      const st = JSON.parse(readTextFile(statePath));
      if (st && typeof st === "object" && "currentRun" in st) { stateCost = st.currentRun?.estCostUsd ?? null; stateCredits = st.currentRun?.estCreditsTotal ?? null; }
      else stateReadError = `state.json at '${statePath}' has no 'currentRun' key.`;
    } catch (e) { stateReadError = `state.json at '${statePath}' failed to parse: ${e.message}`; }
  } else stateReadError = `state.json not found at '${statePath}'.`;
  if (stateReadError) warnings.push(`WARN: ${stateReadError}`);
  const consumptionPath = path.join(squadRoot, "consumption.md");
  const existingConsumption = fs.existsSync(consumptionPath) ? readTextFile(consumptionPath) : null;
  const postWrite = mode === "check" && expectedCounts.size > 0;
  const guard = existingConsumption !== null ? identityGuard(existingConsumption, identitiesByFile, postWrite) : null;
  if (orchestration) orchestration.agent = orchestrationLabel(existingConsumption, orchestration.agent);
  if (mode !== "check" && guard) {
    for (const w of guard.warnings) warnings.push(`WARN: ${w}`);
    if (guard.failures.length) throw new WriterExit(3, `Measure-SquadLedger: refusing to render a ledger fragment while consumption.md's existing history-identity guard record fails (${guard.failures.length} failure(s)): ${guard.failures.join(" ")} An entry was overwritten or removed rather than only appended to -- resolve history/ (or the stale consumption.md record) before rerunning.`);
  }
  const initializationOnly = historyFiles.filter((f) => ci(f) !== ci("Squad Scribe.md")).length === 0;
  const initComparison = "n/a (initialization). Setup spend is recorded above using the ledger basis; the first comparison follows the first work dispatch.";
  const agentCount = roleAggregates.filter((a) => ci(a.label) !== "orchestration").length;

  if (mode === "check") {
    const mismatches = [];
    const out = [];
    const content = existingConsumption;
    if (initializationOnly && !(content && new RegExp(`^## Cost Comparison \\(illustrative\\)\\r?\\n\\r?\\n${initComparison.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\r?$`, "m").test(content))) {
      mismatches.push("Initialization Cost Comparison is missing or changed; run -Write to derive it without a fictional baseline.");
    } else if (!initializationOnly && content) {
      for (const issue of costComparisonUpdate(indexes, content, totalCost, totalCredits, agentCount).issues) mismatches.push(issue);
    }
    for (const e of attributionIssues) mismatches.push(`Attribution identity: ${e}`);
    if (content === null) mismatches.push(`consumption.md not found at '${consumptionPath}'.`);
    else {
      if (!/^#\s+Squad Consumption Ledger/m.test(content)) mismatches.push("consumption.md is missing its H1 heading (expected a line matching '# Squad Consumption Ledger ...').");
      if (!/^##\s+Attribution\s*$/m.test(content)) mismatches.push("consumption.md is missing its '## Attribution' heading.");
      if (!/^##\s+Usage & Cost\s*$/m.test(content)) mismatches.push("consumption.md is missing its '## Usage & Cost' heading (exact text, no path decoration).");
      if (!/^###\s+Derivation\s*$/m.test(content)) mismatches.push("consumption.md is missing its '### Derivation' heading.");
      if (/derived from history\/ at/i.test(content)) mismatches.push("consumption.md leaks the helper's own diagnostic heading ('...derived from history/ at <path>...'); paste only the '## Usage & Cost' table and '### Derivation' block, never the helper's console decoration.");
      if (/^state\.json currentRun\./m.test(content)) mismatches.push("consumption.md leaks a helper diagnostic line ('state.json currentRun....'); this belongs only in the helper's own console output, never in the ledger file.");
      const attribution = tablesLedger(content).filter((t) => t.header.includes("Model Source") && t.header.includes("Priced As"));
      if (!attribution.length) mismatches.push("No '## Attribution' table with the contractual 'Model Source' and 'Priced As' columns found in consumption.md.");
      else {
        const rows = new Map();
        for (const row of attribution[0].rows) {
          const role = String(row.Role || "").trim();
          if (!role) continue;
          const member = String(row.Member || "").trim();
          const agent = String(row.Agent || "").trim();
          const key = `${role.toLowerCase()}|${member.toLowerCase()}|${agent.toLowerCase()}`;
          if (rows.has(key)) { mismatches.push(`Attribution: consumption.md has more than one row for role '${role}' agent '${agent}'${member ? ` (member '${member}')` : ""}.`); continue; }
          rows.set(key, { role, member, agent, row, used: false });
        }
        for (const agg of roleAggregates) {
          const agent = String(agg.agent).trim();
          const member = String(agg.member).trim();
          const suffix = member ? ` (member '${member}')` : "";
          const hit = rows.get(`${agg.label.toLowerCase()}|${member.toLowerCase()}|${agent.toLowerCase()}`);
          if (!hit) { mismatches.push(`Attribution: consumption.md is missing a row for role '${agg.label}' agent '${agent}'${suffix}.`); continue; }
          hit.used = true;
          for (const [name, exp] of [["Model", agg.models], ["Model Source", agg.modelSources], ["Priced As", agg.pricedAsUsed]]) {
            const actual = String(hit.row[name] || "").split(",").map((s) => s.trim()).filter(Boolean);
            const expectedCells = exp.map((s) => s.trim());
            if (actual.length !== expectedCells.length || actual.some((v, i) => ci(v) !== ci(expectedCells[i]))) {
              mismatches.push(`Attribution: role '${agg.label}' agent '${agent}' column '${name}'${suffix}: consumption.md says '${hit.row[name]}', derived from history/ is '${expectedCells.join(", ")}'.`);
            }
          }
          for (const v of String(hit.row["Model Source"] || "").split(",").map((s) => s.trim()).filter(Boolean)) {
            if (!LEGAL_MODEL_SOURCES.some((s) => ci(s) === ci(v))) mismatches.push(`Attribution: role '${agg.label}' agent '${agent}' column 'Model Source' has illegal value '${v}'${suffix} (legal values: ${LEGAL_MODEL_SOURCES.join(", ")}).`);
          }
        }
        for (const v of rows.values()) if (!v.used) mismatches.push(`Attribution: consumption.md has an extra row for role '${v.role}' agent '${v.agent}'${v.member ? ` (member '${v.member}')` : ""} with no matching consumption block in history/.`);
      }
      const usage = tablesLedger(content).filter((t) => (t.header.includes("Turns") || t.header.includes("Requests")) && t.header.includes("Basis"));
      let totalRow = null;
      for (const t of usage) {
        const hit = t.rows.find((r) => String(r[t.header[0]] || "").replace(/[\s*_`]/g, "").toLowerCase() === "total");
        if (hit) { totalRow = hit; break; }
      }
      if (!totalRow) mismatches.push("No Total row found in consumption.md Usage & Cost table.");
      else {
        const exact = (name, actual, expectedValue) => {
          if (actual === null || Number(actual) !== Number(expectedValue)) mismatches.push(`${name}: consumption.md says ${actual === null ? "" : fmtG(actual)}, derived from history/ is ${fmtG(expectedValue)}.`);
        };
        exact("Turns", ledgerNumber(totalRow.Turns), totalTurns);
        exact("In Tokens", ledgerNumber(totalRow["In Tokens"]), totalInput);
        exact("Cached", ledgerNumber(totalRow.Cached), totalCached);
        exact("Cache Wr", ledgerNumber(totalRow["Cache Wr"]), totalCacheWrite);
        exact("Out Tokens", ledgerNumber(totalRow["Out Tokens"]), totalOutput);
        const actualCost = ledgerNumber(totalRow["Est. Cost (USD)"]);
        if (actualCost === null) mismatches.push("Est. Cost (USD): consumption.md's Total row cost cell did not parse as a number.");
        else {
          const tol = Math.max(0.0001, Math.abs(totalCost) * 0.001);
          if (Math.abs(actualCost - totalCost) > tol) mismatches.push(`Est. Cost (USD): consumption.md says ${fmtN(actualCost, 4)}, derived from history/ is ${fmtN(totalCost, 4)} (tolerance ${fmtN(tol, 4)}).`);
        }
      }
      if (guard) { for (const w of guard.warnings) warnings.push(`WARN: ${w}`); for (const f of guard.failures) mismatches.push(f); }
    }
    if (roleAggregates.length && (stateCost === null || stateCredits === null)) {
      mismatches.push(`history/ holds consumption block(s) for ${roleAggregates.length} role(s), but state.json's currentRun cost/credits could not be read (${stateReadError || "currentRun.estCostUsd/estCreditsTotal missing."}); the Scribe must overwrite state.json currentRun to match the ledger.`);
    } else if (roleAggregates.length) {
      const costTol = Math.max(0.0001, Math.abs(totalCost) * 0.001);
      const costDelta = Number(stateCost) - totalCost;
      if (Math.abs(costDelta) > costTol) mismatches.push(`Ledger<->state.json currentRun divergence: estCostUsd -- ledger derives ${fmtN(totalCost, 4)}, currentRun says ${fmtN(Number(stateCost), 4)} (delta ${fmtN(costDelta, 4)}, tolerance ${fmtN(costTol, 4)}).`);
      const credTol = Math.max(0.01, Math.abs(totalCredits) * 0.001);
      const credDelta = Number(stateCredits) - totalCredits;
      if (Math.abs(credDelta) > credTol) mismatches.push(`Ledger<->state.json currentRun divergence: estCreditsTotal -- ledger derives ${fmtN(totalCredits, 2)}, currentRun says ${fmtN(Number(stateCredits), 2)} (delta ${fmtN(credDelta, 2)}, tolerance ${fmtN(credTol, 2)}).`);
    }
    for (const [key, exp] of expectedCounts) {
      const norm = key.replace(/\.md$/, "");
      const actual = historyCounts.has(norm) ? historyCounts.get(norm) : 0;
      if (actual !== exp) mismatches.push(`History entry count for '${norm}': expected ${exp}, found ${actual}.`);
    }
    if (mismatches.length) {
      out.push(`Measure-SquadLedger -Check: FAIL (${mismatches.length} mismatch(es))`);
      for (const m of mismatches) out.push(`  - ${m}`);
      const integrity = mismatches.some((m) => /^(History entry count for |Baseline)|History identity guard: .*(an entry was removed|overwritten or reordered)/.test(m));
      out.push(`Measure-SquadLedger -Check: failure class: ${integrity ? "history-integrity" : "ledger-only"}`);
      return { code: 1, out, warnings, mismatches, failureClass: integrity ? "history-integrity" : "ledger-only" };
    }
    out.push("Measure-SquadLedger -Check: PASS");
    return { code: 0, out, warnings, mismatches: [] };
  }

  const ue = unitEconomics(unitEntries, roster, totalCredits, orchestration ? orchestration.cost / 0.01 : 0);
  const frag = ["## Attribution", "", "| Role | Member | Agent | Model | Model Source | Priced As | Tier |", "| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |"];
  for (const a of roleAggregates) frag.push(`| ${a.label} | ${a.member} | ${a.agent} | ${a.models.join(", ")} | ${a.modelSources.join(", ")} | ${a.pricedAsUsed.join(", ")} | ${a.tier} |`);
  frag.push("", "## Usage & Cost", "", "| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |", "| ---- | ----- | --------- | ------ | -------- | ---------- | ---------------- | ------------ | ----- |");
  for (const a of roleAggregates) frag.push(`| ${a.label} | ${fmtN(a.turns, 0)} | ${fmtN(a.input, 0)} | ${fmtN(a.cached, 0)} | ${fmtN(a.cacheWrite, 0)} | ${fmtN(a.output, 0)} | ${fmtN(a.cost, 4)} | ${fmtN(a.cost / 0.01, 2)} | ${a.basis} |`);
  frag.push(`| **Total** | **${fmtN(totalTurns, 0)}** | **${fmtN(totalInput, 0)}** | **${fmtN(totalCached, 0)}** | **${fmtN(totalCacheWrite, 0)}** | **${fmtN(totalOutput, 0)}** | **${fmtN(totalCost, 4)}** | **${fmtN(totalCredits, 2)}** | |`);
  frag.push("", "### Derivation", "", "```text", ...enumeration);
  for (const a of roleAggregates) {
    if (!a.blocks.length) continue;
    const r = a.blocks[0].rate;
    if (a.blocks.some((b) => b.rate.input !== r.input || b.rate.output !== r.output)) frag.push(`NOTE: ${a.label} blocks priced at more than one rate; the line below uses the first block's rate over the aggregated tokens, but the role's Cost column above sums each block at its own rate.`);
    const perBlock = a.blocks.map((b) => Number(b.block.fields.internal_turns));
    const turnsExpr = perBlock.length > 1 ? `${perBlock.map(fmtG).join("+")}=${fmtG(a.turns)}` : fmtG(a.turns);
    const rawSum = netRound(a.input * r.input + a.cached * r.cached + a.cacheWrite * r.cache_write + a.output * r.output, 4);
    const rawLine = `${fmtG(a.input)} × ${fmtN(r.input, 2)} + ${fmtG(a.cached)} × ${fmtN(r.cached, 2)} + ${fmtG(a.cacheWrite)} × ${fmtN(r.cache_write, 2)} + ${fmtG(a.output)} × ${fmtN(r.output, 2)} = ${fmtG(rawSum)} / 1e6 = ${fmtN(a.cost, 4)}`;
    frag.push(`${padR(a.label, 14)} turns ${padR(turnsExpr, 12)} ${rawLine}`);
  }
  frag.push(`${padR("", 14)} ${padR("", 12)} ${padR("", 59)} total = ${fmtN(totalCost, 4)}`);
  frag.push("```");
  if (mode !== "write") {
    return { code: 0, out: [...frag, "", ...unitEconomicsLines(ue)], warnings, totals: { totalCost, totalCredits } };
  }
  if (existingConsumption === null) throw new WriterExit(3, `Measure-SquadLedger -Write: consumption.md not found at '${consumptionPath}'. Seed it from the consumption.md template in references/consumption.md first.`);
  let text = fragmentReplace(existingConsumption, frag);
  const stateText = readTextFile(statePath);
  if (stateText === null) throw new WriterExit(3, `Measure-SquadLedger -Write: state.json not found at '${statePath}'.`);
  const newState = stateRunTotalsText(stateText, totalCost, totalCredits);
  text = withSection(text, [], /^##\s+Observed Usage \(host-reported\)\s*$/, []);
  text = withSection(text, unitEconomicsLines(ue), /^##\s+Unit Economics \(value\)\s*$/, [/^##\s+Cost Comparison/]);
  let appended = false;
  if (initializationOnly) text = withSection(text, ["## Cost Comparison (illustrative)", "", initComparison, ""], /^##\s+Cost Comparison.*$/, []);
  else {
    text = withSection(text, [], /^##\s+Cost Comparison \(exact native actual\)\s*$/, []);
    const cmp = costComparisonUpdate(indexes, text, totalCost, totalCredits, agentCount);
    text = cmp.text;
    appended = cmp.added;
  }
  const own = tx || new Transaction();
  const bom = (p) => { const b = fs.existsSync(p) ? fs.readFileSync(p) : Buffer.alloc(0); return b.length >= 3 && b[0] === 0xef && b[1] === 0xbb && b[2] === 0xbf; };
  const enc = (p, t) => (bom(p) ? Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from(t, "utf8")]) : Buffer.from(t, "utf8"));
  try {
    own.write(consumptionPath, enc(consumptionPath, text));
    own.write(statePath, enc(statePath, newState));
  } catch (e) {
    if (!tx) own.restore();
    throw new WriterExit(3, `Measure-SquadLedger -Write: could not write (${e.message}).`);
  }
  const out = [];
  if (!initializationOnly && appended) out.push("APPENDED Cost Comparison section to consumption.md");
  out.push(`Measure-SquadLedger -Write: rewrote the Attribution, Usage & Cost, Derivation, Unit Economics, and Cost Comparison sections and set state run totals from estimated accounting (estCostUsd=${fmtF(totalCost, 4)}, estCreditsTotal=${fmtF(totalCredits, 2)}).`);
  return { code: 0, out, warnings, totals: { totalCost, totalCredits } };
}

// ------------------------------------------------------------------ init

function agentIndex(indexes) {
  const out = new Map();
  for (const idx of indexes) for (const [name, v] of Object.entries(idx.roles || {})) if (!out.has(name)) out.set(name, v);
  return out;
}
/** Get-SquadInitData: canonical profiles, packs, roots, cast, seeds and aliases. */
function initData(indexes) {
  const rules = refText(indexes, "rules/squad-roster.md");
  // Mirrors Read-SquadTables: skills-first plugins unwrap only a whole-cell code span, older ones trim every backtick.
  const codeSpansOnly = Boolean(findRef(indexes, "role-charters.json"));
  const tablesRoster = (content) => tablesLedger(content, { codeSpansOnly });
  const t = tablesRoster(rules);
  const pick = (pred, what) => {
    const hits = t.filter(pred);
    if (hits.length !== 1) throw new WriterExit(1, `The installation has ambiguous or missing ${what} tables.`);
    return hits[0].rows;
  };
  const profiles = pick((x) => x.header.includes("Profile") && x.header.includes("Members (roles)"), "profile");
  const packs = pick((x) => x.header.includes("Pack") && x.header.includes("Adds (roles)"), "pack");
  const roots = pick((x) => x.header.includes("Role") && x.header.includes("Deliverable Root") && x.header.length === 2, "root");
  const catalog = tablesRoster(refText(indexes, "roster-catalog.md"));
  const castTables = catalog.filter((x) => x.header.includes("Primary Agent (`name:`)"));
  const externalTables = catalog.filter((x) => x.header.includes("Resource") && x.header.includes("Resource Kind") && x.header.includes("Install or Entry"));
  const packSkillTables = catalog.filter((x) => x.header.includes("Pack") && x.header.includes("Skill") && x.header.length === 2);
  const seedTables = tablesRoster(refText(indexes, "seed-templates.md")).filter((x) => x.header.includes("Agent Name (Primary)"));
  if (castTables.length !== 1 || externalTables.length !== 1 || packSkillTables.length !== 1 || seedTables.length !== 1) {
    throw new WriterExit(1, "The installation has ambiguous or missing profile, pack, cast, resource, root, or seed tables.");
  }
  const alias = /^#### Deterministic Alias Wordlist[ \t]*$[\s\S]*?```text\s*\n([\s\S]*?)\n```/m.exec(rules.replace(/\r\n/g, "\n"));
  if (!alias) throw new WriterExit(1, "Missing canonical alias wordlist.");
  return {
    profiles, packs, roots,
    cast: castTables[0].rows, externalResources: externalTables[0].rows, packSkills: packSkillTables[0].rows, seeds: seedTables[0].rows,
    aliases: alias[1].split(/,\s*/).map((s) => s.trim()).filter(Boolean),
  };
}
function packResourceInventory(data, packs, availableSkills) {
  const selected = new Set();
  for (const name of packs) {
    if (!/^[a-z0-9][a-z0-9-]*$/.test(name) || !data.packs.some((p) => p.Pack === name)) throw new WriterExit(1, `Unknown pack: ${name}`);
    selected.add(name);
  }
  if (!selected.size) return [];
  const visible = new Set(availableSkills);
  const inv = new Map();
  for (const mapping of data.packSkills) {
    const packName = String(mapping.Pack);
    if (!selected.has(packName)) continue;
    const resource = String(mapping.Skill).trim().replace(/^`+|`+$/g, "");
    const rows = data.externalResources.filter((r) => String(r.Resource).trim().replace(/^`+|`+$/g, "") === resource && String(r["Resource Kind"]).trim() === "skill" && String(r.Tier).trim() === "opt-in");
    if (!rows.length) throw new WriterExit(1, `Pack '${packName}' references an unregistered opt-in skill: ${resource}`);
    if (!inv.has(resource)) {
      inv.set(resource, {
        resource, packs: [], roles: [...new Set(rows.map((r) => String(r.Role).trim()))].sort(),
        hostVisible: visible.has(resource), installed: visible.has(resource), installedOnDisk: false,
        installOrEntry: String(rows[0]["Install or Entry"]).trim(), origin: String(rows[0].Origin || "").trim(), license: String(rows[0].License || "").trim(),
      });
    }
    if (!inv.get(resource).packs.includes(packName)) inv.get(resource).packs.push(packName);
  }
  return [...inv.values()];
}
function packResourceDecisions(data, packs, decisions, availableSkills) {
  const inventory = packResourceInventory(data, packs, availableSkills);
  if (!inventory.length) {
    if (decisions && (typeof decisions !== "object" || Object.keys(decisions).length)) throw new WriterExit(1, "resourceDecisions names resources that no selected pack owns.");
    return {};
  }
  if (!decisions || typeof decisions !== "object" || Array.isArray(decisions)) throw new WriterExit(1, "Selected packs with registered skills require resourceDecisions.");
  const out = {};
  for (const e of inventory) {
    if (!(e.resource in decisions)) throw new WriterExit(1, `Missing pack resource decision: ${e.resource}`);
    const status = String(decisions[e.resource]);
    if (!["available", "declined"].includes(status)) throw new WriterExit(1, `Invalid pack resource decision for '${e.resource}': ${status}`);
    if (status === "available" && !e.installed) throw new WriterExit(1, `Pack resource '${e.resource}' is not visible in the supplied host or filesystem inventory.`);
    out[e.resource] = status;
  }
  for (const k of Object.keys(decisions)) if (!inventory.some((e) => e.resource === k)) throw new WriterExit(1, `Unknown pack resource decision: ${k}`);
  return out;
}
const METHODOLOGY_ROLES = ["researcher", "lead", "developer", "tester", "scribe"];
/** SquadCoordinator New-SquadInitPayload. */
export function newInitPayload(indexes, choices) {
  const required = ["confirmed", "squadRoot", "runId", "profile", "naming", "notify"];
  const optional = ["packs", "roles", "excludeRoles", "names", "modelRouting", "models", "mode", "sessionModel", "modelOverrides", "usage", "resourceDecisions", "availableSkills", "connections"];
  for (const k of required) if (!(k in choices)) throw new WriterExit(1, `Missing confirmed Init choice: ${k}`);
  for (const k of Object.keys(choices)) if (!required.includes(k) && !optional.includes(k)) throw new WriterExit(1, `Unsupported Init choice: ${k}`);
  if (choices.confirmed !== true) throw new WriterExit(1, "Init requires explicit user confirmation.");
  if (!["skip", "aliases", "custom", "mixed"].includes(choices.naming)) throw new WriterExit(1, "Supply the answered naming policy: skip, aliases, custom, or mixed.");
  if (!choices.notify || typeof choices.notify !== "object" || Array.isArray(choices.notify)) throw new WriterExit(1, "Supply the answered or inherited notify object.");
  if (choices.connections !== undefined && choices.connections !== null) throw new WriterExit(2, "Connection bindings are not available in the Copilot Code build.");
  const relative = String(choices.squadRoot).replace(/\\/g, "/").replace(/\/+$/, "").replace(/^\.\//, "");
  if (!/^\.copilot-tracking\/squad(?:\/members\/[a-z0-9][a-z0-9-]*)?$/.test(relative)) throw new WriterExit(1, "Invalid single-squad/member root.");
  const data = initData(indexes);
  let roles;
  if (choices.profile === "custom") {
    if (!Array.isArray(choices.roles) || !choices.roles.length) throw new WriterExit(1, "Custom Init requires confirmed role IDs.");
    roles = [...choices.roles];
  } else {
    const p = data.profiles.filter((x) => x.Profile === choices.profile);
    if (p.length !== 1 || "roles" in choices) throw new WriterExit(1, "Select a known profile, or use custom with role IDs.");
    roles = p[0]["Members (roles)"].split(/,\s*/);
  }
  const packNames = [];
  if ("packs" in choices) {
    if (!Array.isArray(choices.packs)) throw new WriterExit(1, "packs must be an array.");
    for (const name of choices.packs) {
      const pack = data.packs.filter((x) => x.Pack === name);
      if (pack.length !== 1 || packNames.includes(name)) throw new WriterExit(1, `Unknown or duplicate pack: ${name}`);
      packNames.push(name);
      roles.push(...pack[0]["Adds (roles)"].split(/,\s*/));
    }
  }
  const availableSkills = "availableSkills" in choices ? choices.availableSkills : [];
  if (!Array.isArray(availableSkills)) throw new WriterExit(1, "availableSkills must be an array.");
  const resourceDecisions = packResourceDecisions(data, packNames, choices.resourceDecisions ?? null, availableSkills);
  roles = [...new Set(roles)];
  if ("excludeRoles" in choices) {
    if (!Array.isArray(choices.excludeRoles)) throw new WriterExit(1, "excludeRoles must be an array.");
    for (const r of choices.excludeRoles) if (!roles.includes(r) || METHODOLOGY_ROLES.includes(r)) throw new WriterExit(1, `Cannot exclude missing or methodology role: ${r}`);
    roles = roles.filter((r) => !choices.excludeRoles.includes(r));
  }
  for (const r of METHODOLOGY_ROLES) if (!roles.includes(r)) throw new WriterExit(1, `Confirmed roster is missing methodology role: ${r}`);
  const names = choices.names ?? {};
  if (typeof names !== "object" || Array.isArray(names)) throw new WriterExit(1, "names must be a role-to-name object.");
  for (const [r, n] of Object.entries(names)) if (!roles.includes(r) || typeof n !== "string" || /[\r\n|]/.test(n) || !n.trim()) throw new WriterExit(1, `Invalid confirmed member name for ${r}.`);
  if (choices.naming === "skip" && Object.keys(names).length) throw new WriterExit(1, "Skip naming cannot carry supplied names.");
  if (choices.naming === "custom" && Object.keys(names).length !== roles.length) throw new WriterExit(1, "Custom naming requires a supplied name for every role.");
  const routing = choices.modelRouting ?? "off";
  if (routing !== "off") throw new WriterExit(2, "Model routing is not available in the Copilot Code build; Init with modelRouting off.");
  if (choices.models && Object.keys(choices.models).length) throw new WriterExit(1, "Invalid confirmed model cell: model routing is off.");
  const agents = agentIndex(indexes);
  const used = new Set(Object.values(names).map((n) => n.toLowerCase()));
  let aliasIndex = 0;
  const roster = roles.map((role) => {
    const cast = data.cast.filter((c) => c.Role === role);
    if (cast.length !== 1) throw new WriterExit(1, `Unknown or ambiguous catalog role: ${role}`);
    const primary = cast[0]["Primary Agent (`name:`)"];
    const a = agents.get(primary);
    if (!a || !a.dispatchable) throw new WriterExit(1, `Role '${role}' has no installed dispatchable Primary '${primary}'; confirm another roster or install it.`);
    let name = names[role] || "";
    if (!name && ["aliases", "mixed"].includes(choices.naming)) {
      do {
        const cycle = Math.floor(aliasIndex / data.aliases.length);
        name = data.aliases[aliasIndex % data.aliases.length] + (cycle ? `-${cycle + 1}` : "");
        aliasIndex++;
      } while (used.has(name.toLowerCase()) || !used.add(name.toLowerCase()));
    }
    const seed = data.seeds.filter((s) => s.Role === role);
    const rootRows = data.roots.filter((r) => r.Role.split(/,\s*/).includes(role));
    if (rootRows.length > 1) throw new WriterExit(1, `Ambiguous canonical Deliverable Root for ${role}.`);
    const deliverable = role === "scribe" ? "(squad state)" : rootRows.length ? rootRows[0]["Deliverable Root"] : "—";
    return {
      Role: role, "Member Name": name, "Agent Name (Primary)": primary,
      "Alternate Agents": cast[0]["Alternate Agents (`name:`)"], "Selection Cue": cast[0]["Selection Cue"],
      Invocation: "runSubagent / task", "Model Tier": seed.length ? seed[0]["Model Tier"] : "default", "Deliverable Root": deliverable,
    };
  });
  const payload = { squadRoot: relative, runId: choices.runId, roster, provenance: choices.profile + packNames.map((p) => ` +${p}`).join(""), modelRouting: routing, notify: choices.notify };
  if (packNames.length) payload.packs = packNames;
  if (Object.keys(resourceDecisions).length) payload.packResources = resourceDecisions;
  if (availableSkills.length) payload.availableSkills = availableSkills;
  for (const k of ["mode", "sessionModel", "modelOverrides", "usage"]) if (k in choices) payload[k] = choices[k];
  return payload;
}
/** Get-SquadInitContext without a choices file: compact proposal metadata. */
export function initContext(indexes, { profile = "", packs = [], roles = [], projectRoot = "" } = {}) {
  const data = initData(indexes);
  const agents = agentIndex(indexes);
  const selected = [];
  if (profile && profile !== "custom") {
    const p = data.profiles.filter((x) => x.Profile === profile);
    if (p.length !== 1) throw new WriterExit(1, `Unknown profile: ${profile}`);
    selected.push(...p[0]["Members (roles)"].split(/,\s*/));
  }
  selected.push(...roles);
  for (const name of packs) {
    const p = data.packs.filter((x) => x.Pack === name);
    if (p.length !== 1) throw new WriterExit(1, `Unknown pack: ${name}`);
    selected.push(...p[0]["Adds (roles)"].split(/,\s*/));
  }
  const members = [...new Set(selected)].map((role) => {
    const row = data.cast.filter((c) => c.Role === role);
    if (row.length !== 1) throw new WriterExit(1, `Missing catalog role: ${role}`);
    const primary = row[0]["Primary Agent (`name:`)"];
    const a = agents.get(primary);
    return { role, primary, available: Boolean(a && a.dispatchable) };
  });
  const squadDir = projectRoot ? path.join(projectRoot, ".copilot-tracking", "squad") : "";
  const kind = squadDir && fs.existsSync(path.join(squadDir, "federation.md")) ? "federation" : squadDir && fs.existsSync(path.join(squadDir, "team.md")) ? "squad" : "none";
  const chooseWhen = (row) => row[Object.keys(row).find((k) => k.startsWith("Choose when"))] ?? "";
  return {
    status: "ok", kind,
    profiles: data.profiles.map((p) => ({ profile: p.Profile, chooseWhen: chooseWhen(p), roles: p["Members (roles)"].split(/,\s*/) })),
    packs: data.packs.map((p) => ({ pack: p.Pack, chooseWhen: chooseWhen(p), roles: p["Adds (roles)"].split(/,\s*/) })),
    packResources: packResourceInventory(data, packs, []),
    members, naming: ["skip", "aliases", "custom", "mixed"], aliases: data.aliases,
    requiredAnswers: ["profile and packs", "pack resource dispositions (when listed)", "naming", "notify", "storage (Copilot Code)"],
    confirmationRequired: true, stateWritten: false,
  };
}

function assertKeys(obj, required, optional = []) {
  if (!obj || typeof obj !== "object" || Array.isArray(obj)) throw new WriterExit(1, "Expected a JSON object.");
  for (const k of required) if (!(k in obj)) throw new WriterExit(1, `Missing field: ${k}`);
  for (const k of Object.keys(obj)) if (!required.includes(k) && !optional.includes(k)) throw new WriterExit(1, `Unsupported field: ${k}`);
}
function assertText(v, allowEmpty = false, what = "value") {
  if (typeof v !== "string" || /[\r\n|\x00-\x1f]/.test(v) || (!allowEmpty && !v.trim())) throw new WriterExit(1, `Expected a single-line string without table delimiters or control characters: ${what}`);
}
function modelKeyInit(m) { return String(m).trim().replace(/\s*\((?:copilot|github|anthropic|openai)\)\s*$/i, "").replace(/[\s_]+/g, "-").toLowerCase(); }
function rateSeedTables(seedBlock) {
  const t = tablesRates(seedBlock);
  return {
    modelRows: t.filter((x) => x.header.includes("Model (as routed)")).flatMap((x) => x.rows),
    fallbackRows: t.filter((x) => x.header.includes("Priced as")).flatMap((x) => x.rows),
    floors: t.filter((x) => x.header.includes("Dispatch class")).flatMap((x) => x.rows),
  };
}
function ownRateRow(modelRows, model) {
  const key = modelKeyInit(model);
  return modelRows.find((r) => [String(r["Model (as routed)"]).replace(/\s+/g, "-").toLowerCase(), String(r["Model ID"] || "").replace(/^`+|`+$/g, "").toLowerCase()].includes(key));
}
function initUsage(indexes, sessionModel, scribeTier, actors) {
  const { modelRows, fallbackRows, floors } = rateSeedTables(templateSeedBlock(indexes));
  const floor = floors.filter((r) => r["Dispatch class"] === "Scribe state write");
  if (floor.length !== 1) throw new WriterExit(1, "Missing shipped setup orchestration estimator floor.");
  const sizes = ["Internal turns", "Base context", "Growth/turn", "Output/turn"].map((c) => {
    const n = Number(String(floor[0][c]).replace(/,/g, ""));
    if (!Number.isInteger(n) || n <= 0) throw new WriterExit(1, `Invalid setup estimator floor: ${c}`);
    return n;
  });
  const [turns, base, growth, output] = sizes;
  const gross = turns * (base + (growth * (turns - 1)) / 2.0);
  return actors.map((actor) => {
    const concrete = actor === "coordinator" && !["", "auto", "fast", "default", "extended", "unknown"].includes(String(sessionModel).trim());
    const model = concrete ? sessionModel : "unknown";
    const own = ownRateRow(modelRows, model);
    const tier = own ? own.Tier : actor === "scribe" ? scribeTier : "default";
    const fallback = fallbackRows.find((r) => r.Tier === tier);
    if (!own && !fallback) throw new WriterExit(1, `Missing setup pricing for ${tier}.`);
    const price = own ? own["Model (as routed)"] : fallback["Priced as"];
    const priceRow = modelRows.find((r) => r["Model (as routed)"] === price);
    if (!priceRow) throw new WriterExit(1, "Missing setup pricing row.");
    return { actor, consumption: {
      model, model_source: concrete ? "session-inherited" : "unresolved", priced_as: price, model_tier: tier, internal_turns: turns,
      input_tokens: roundHalfEven(gross * 0.2), cached_tokens: roundHalfEven(gross * 0.8),
      cache_write_tokens: Number(priceRow["Cache write"]) > 0 ? Math.trunc(base + growth * (turns - 1)) : 0,
      output_tokens: Math.trunc(turns * output), basis: concrete ? "estimated" : "tier-default",
    } };
  });
}
function assertInitPricing(indexes, usage, rateContent) {
  const { modelRows, fallbackRows } = rateSeedTables(rateContent);
  for (const entry of usage) {
    const b = entry.consumption;
    const key = modelKeyInit(b.model);
    if (["auto", "fast", "default", "extended"].includes(key) || b.model !== String(b.model).trim()) throw new WriterExit(1, "Consumption requires an actual model or unknown/unresolved, not a tier or auto.");
    const expectedBasis = b.model === "unknown" ? "tier-default" : "estimated";
    if (b.basis !== expectedBasis) throw new WriterExit(1, `Consumption basis must be ${expectedBasis} for the supplied model attribution.`);
    const own = ownRateRow(modelRows, b.model);
    if (own) {
      if (![own["Model (as routed)"], String(own["Model ID"] || "").replace(/^`+|`+$/g, "")].includes(b.priced_as)) throw new WriterExit(1, "Consumption priced_as must name the model's own rate row.");
    } else {
      const fb = fallbackRows.find((r) => r.Tier === b.model_tier);
      if (!fb || ![fb["Priced as"], b.model_tier].includes(b.priced_as)) throw new WriterExit(1, "Consumption priced_as must name the matching tier fallback for an unknown or unlisted model.");
    }
  }
}
function resolveInitDeliverable(value, relative) {
  if (value === "(squad state)" || value === "—") return value;
  return value.split(/\s+or\s+/).map((alt) => {
    const label = (/ \((?:ADO|Jira)\)$/.exec(alt) || [""])[0];
    const p = alt.slice(0, alt.length - label.length).trim().replace(/^`+|`+$/g, "").replace(/\\/g, "/");
    if (/(^|\/)\.\.(\/|$)|^[~/]|:/.test(p)) throw new WriterExit(1, "Unsafe Deliverable Root.");
    let canonical = path.posix.normalize(p).replace(/\/+$/, "");
    if (canonical === "." || /^\.\.(?:\/|$)/.test(canonical)) throw new WriterExit(1, "Unsafe Deliverable Root.");
    if (relative !== ".copilot-tracking/squad" && !/^(?:docs|outputs)(?:\/|$)/.test(canonical)) {
      if (/^\.copilot-tracking\/squad\/members(?:\/|$)/.test(canonical)) {
        if (canonical !== relative && !canonical.startsWith(relative + "/")) throw new WriterExit(1, "Deliverable Root must stay under the selected member.");
      } else {
        if (canonical.startsWith(".copilot-tracking/")) canonical = canonical.slice(".copilot-tracking/".length);
        canonical = `${relative}/${canonical}`;
      }
    }
    return canonical + (p.endsWith("/") ? "/" : "") + label;
  }).join(" or ");
}

/** Initialize-Squad.ps1 -Direct: publish a fresh squad tree from confirmed JSON. */
export function initSquad(indexes, payloadText, repoRoot, { now = Date.now(), direct = true } = {}) {
  let payload;
  try { payload = JSON.parse(payloadText); } catch (e) { throw new WriterExit(1, `payload is not valid JSON: ${e.message}`); }
  assertKeys(payload, ["squadRoot", "runId", "roster", "provenance"], ["timestamp", "usage", "payloadType", "turn", "mode", "modelRouting", "sessionModel", "modelOverrides", "notify", "stateAdvance", "ledgerCommand", "packs", "packResources", "availableSkills", "connections"]);
  if (!("timestamp" in payload)) payload.timestamp = roundTripStamp(now, 0);
  if ("payloadType" in payload && payload.payloadType !== "initialization") throw new WriterExit(1, "Only fresh initialization is supported.");
  if ("turn" in payload && payload.turn !== 1) throw new WriterExit(1, "Init turn must be 1.");
  for (const k of ["squadRoot", "runId", "timestamp", "provenance"]) assertText(payload[k], false, k);
  const stamp = parseStamp(payload.timestamp);
  if (!stamp) throw new WriterExit(1, "timestamp must be ISO 8601 with a zone.");
  if (stamp.ms > now) throw new WriterExit(1, "Future Init timestamp refused; omit timestamp to use the helper UTC clock.");
  if (payload.connections !== undefined && payload.connections !== null) throw new WriterExit(2, "Connection bindings are not available in the Copilot Code build.");
  const repository = path.resolve(repoRoot);
  if (/(^|[\\/])\.\.([\\/]|$)/.test(payload.squadRoot)) throw new WriterExit(1, "Path traversal refused.");
  const root = path.resolve(repository, payload.squadRoot);
  const relative = path.relative(repository, root).split(path.sep).join("/");
  if (!/^\.copilot-tracking\/squad(?:\/members\/[A-Za-z0-9][A-Za-z0-9_-]*)?$/.test(relative)) throw new WriterExit(1, "squadRoot must be the single-squad root or one member root inside RepoRoot.");
  const emptyTree = (dir) => {
    const st = fs.lstatSync(dir);
    if (st.isSymbolicLink()) throw new WriterExit(1, `Linked path refused: ${dir}`);
    if (!st.isDirectory()) throw new WriterExit(1, "Squad root already exists; retry writes nothing. Use roster expansion for additive roles/packs or the cold path for other refreshes.");
    const dirs = [dir];
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      if (e.isSymbolicLink()) throw new WriterExit(1, `Linked path refused: ${path.join(dir, e.name)}`);
      if (!e.isDirectory()) throw new WriterExit(1, "Squad root already exists; retry writes nothing. Use roster expansion for additive roles/packs or the cold path for other refreshes.");
      dirs.push(...emptyTree(path.join(dir, e.name)));
    }
    return dirs;
  };
  const emptyRoot = fs.existsSync(root) ? (emptyTree(root), true) : false;
  const mode = payload.mode ?? "interactive";
  if (!MODES.includes(mode)) throw new WriterExit(1, "Invalid mode.");
  const routing = payload.modelRouting ?? "off";
  if (!["off", "ranked", "economy", "manual"].includes(routing)) throw new WriterExit(1, "Invalid modelRouting.");
  if (routing !== "off") throw new WriterExit(2, "Model routing is not available in the Copilot Code build; Init with modelRouting off.");
  const packs = [];
  if ("packs" in payload) {
    if (!Array.isArray(payload.packs)) throw new WriterExit(1, "packs must be an array.");
    for (const p of payload.packs) {
      assertText(p, false, "pack");
      if (!/^[a-z0-9][a-z0-9-]*$/.test(p) || packs.includes(p)) throw new WriterExit(1, `Invalid or duplicate pack: ${p}`);
      packs.push(p);
    }
  }
  let packResources = {};
  if ("packResources" in payload) {
    if (!payload.packResources || typeof payload.packResources !== "object" || Array.isArray(payload.packResources)) throw new WriterExit(1, "packResources must be an object.");
    for (const [r, s] of Object.entries(payload.packResources)) {
      assertText(r, false, "pack resource");
      if (!/^[a-z0-9][a-z0-9-]*$/.test(r) || !["available", "declined"].includes(String(s))) throw new WriterExit(1, `Invalid pack resource result: ${r}=${s}`);
      packResources[r] = String(s);
    }
  }
  const availableSkills = "availableSkills" in payload ? payload.availableSkills : [];
  if (!Array.isArray(availableSkills)) throw new WriterExit(1, "availableSkills must be an array.");
  if (packs.length || Object.keys(packResources).length) packResources = packResourceDecisions(initData(indexes), packs, packResources, availableSkills);

  const state = parseJsonRaw(getSeed(indexes, "entry-schemas.md", "state.json", "json"));
  state.updated = roundTripStamp(stamp.ms, stamp.offset);
  state.turn = 1;
  state.mode = mode;
  if ("stateAdvance" in payload) {
    assertKeys(payload.stateAdvance, ["activeRoles"], ["mode", "sessionModel", "modelOverrides", "openEscalationsRaised", "openEscalationsResolved"]);
    for (const k of ["sessionModel", "modelOverrides"]) {
      if (k in payload.stateAdvance) {
        if (k in payload) throw new WriterExit(1, `Supply ${k} only once.`);
        payload[k] = payload.stateAdvance[k];
      }
    }
    if ("mode" in payload.stateAdvance) {
      if ("mode" in payload && mode !== payload.stateAdvance.mode) throw new WriterExit(1, "Conflicting mode.");
      state.mode = payload.stateAdvance.mode;
      if (!MODES.includes(state.mode)) throw new WriterExit(1, "Invalid stateAdvance.mode.");
    }
    if ((payload.stateAdvance.activeRoles || []).length) throw new WriterExit(1, "Fresh Init cannot record work roles.");
    for (const k of ["openEscalationsRaised", "openEscalationsResolved"]) if ((payload.stateAdvance[k] || []).length) throw new WriterExit(1, "Fresh Init cannot record escalations.");
  }
  for (const k of ["sessionModel", "modelOverrides"]) if (k in payload) state.currentRun[k] = payload[k];
  assertText(state.currentRun.sessionModel, true, "sessionModel");
  if (!state.currentRun.modelOverrides || typeof state.currentRun.modelOverrides !== "object" || Array.isArray(state.currentRun.modelOverrides)) throw new WriterExit(1, "Expected a JSON object.");
  for (const v of Object.values(state.currentRun.modelOverrides)) assertText(v, false, "modelOverrides");
  const notifyDefaulted = !("notify" in payload);
  if (!notifyDefaulted) {
    assertKeys(payload.notify, ["approvalChannel", "enabled"], ["email", "github"]);
    if (typeof payload.notify.enabled !== "boolean" || !["in-chat", "github-issue", "webhook"].includes(payload.notify.approvalChannel)) throw new WriterExit(1, "Invalid notify configuration.");
    for (const [k, v] of Object.entries(payload.notify)) state.notify[k] = v;
    assertText(state.notify.email, true, "notify.email");
    assertKeys(state.notify.github, ["handle", "repo"]);
    for (const v of Object.values(state.notify.github)) assertText(v, true, "notify.github");
    if (state.notify.enabled && state.notify.approvalChannel === "github-issue") { assertText(state.notify.github.handle, false, "github.handle"); assertText(state.notify.github.repo, false, "github.repo"); }
  }
  const columns = ["Role", "Member Name", "Agent Name (Primary)", "Alternate Agents", "Selection Cue", "Invocation", "Model Tier", "Deliverable Root"];
  if (!Array.isArray(payload.roster) || !payload.roster.length) throw new WriterExit(1, "Missing confirmed roster rows.");
  const identities = new Set();
  const roles = [];
  const rows = payload.roster.map((row) => {
    assertKeys(row, columns.filter((c) => c !== "Member Name"), ["Member Name"]);
    if (!("Member Name" in row)) row["Member Name"] = "";
    for (const c of columns) assertText(row[c], ["Member Name", "Alternate Agents"].includes(c), c);
    if (!/^[a-z][a-z0-9-]*$/.test(row.Role) || /[/\\<>:]/.test(row["Agent Name (Primary)"]) || row["Agent Name (Primary)"] === "—") throw new WriterExit(1, "Invalid role or Agent Name (Primary).");
    if (!MODEL_TIERS.includes(row["Model Tier"])) throw new WriterExit(1, "Invalid Model Tier.");
    const identity = `${row.Role}:${row["Member Name"]}`;
    if (identities.has(identity) || (roles.includes(row.Role) && (!row["Member Name"] || identities.has(`${row.Role}:`)))) throw new WriterExit(1, "Duplicate roles require unique supplied Member Names.");
    identities.add(identity);
    roles.push(row.Role);
    row["Deliverable Root"] = resolveInitDeliverable(row["Deliverable Root"], relative);
    if (row.Role === "intake-validator") {
      const capture = row["Deliverable Root"].replace(/\/+$/, "");
      if (["-", "—", "(squad state)"].includes(capture) || /\s+or\s+|[<>]/.test(capture) || /^\.copilot-tracking\/squad(?:\/members\/[^/]+)?(?:$|\/(?:team\.md|routing\.md|decisions\.md|notifications\.md|state\.json|consumption(?:-rates)?\.md|history|memory)(?:\/|$))/.test(capture)) {
        throw new WriterExit(1, "intake-validator requires an explicit non-state capture directory; no fallback root is allowed.");
      }
    }
    return "| " + columns.map((c) => row[c]).join(" | ") + " |";
  });
  if (!roles.includes("scribe") || payload.roster.filter((r) => r.Role === "scribe" && r["Agent Name (Primary)"] === SCRIBE_AGENT).length !== 1) throw new WriterExit(1, "Confirmed Squad Scribe roster row required.");
  if (direct) {
    const agents = agentIndex(indexes);
    for (const r of payload.roster) {
      const a = agents.get(r["Agent Name (Primary)"]);
      if (!a || !a.dispatchable) throw new WriterExit(1, `Confirmed Primary '${r["Agent Name (Primary)"]}' is not installed and dispatchable.`);
    }
  }
  if ("usage" in payload && (!Array.isArray(payload.usage) || !payload.usage.length)) throw new WriterExit(1, "Supplied usage must be a nonempty array.");
  const requiredActors = direct ? ["coordinator"] : ["coordinator", "scribe"];
  const supplied = (payload.usage || []).filter((u) => u && typeof u === "object").map((u) => u.actor);
  if (supplied.some((a) => !requiredActors.includes(a))) throw new WriterExit(1, "Direct initialization cannot record a Scribe actor.");
  const estimatedActors = requiredActors.filter((a) => !supplied.includes(a));
  if (estimatedActors.length) {
    const scribeRow = payload.roster.find((r) => r.Role === "scribe");
    const derived = initUsage(indexes, state.currentRun.sessionModel, scribeRow["Model Tier"], requiredActors).filter((u) => estimatedActors.includes(u.actor));
    payload.usage = [...(payload.usage || []), ...derived];
  }
  let history = getSeed(indexes, "entry-schemas.md", "history/<agent>.md").split("<agent>").join(SCRIBE_AGENT);
  const actorsSeen = [];
  for (const u of payload.usage) {
    assertKeys(u, ["actor", "consumption"]);
    if (!requiredActors.includes(u.actor) || actorsSeen.includes(u.actor)) throw new WriterExit(1, "Usage must identify an actual setup actor, once each.");
    actorsSeen.push(u.actor);
    assertKeys(u.consumption, CONSUMPTION_ORDER);
    const block = {};
    for (const k of CONSUMPTION_ORDER) {
      const v = u.consumption[k];
      if (CONSUMPTION_NUMBER_KEYS.includes(k)) { if (!Number.isInteger(v) || v < 0) throw new WriterExit(1, `Invalid consumption.${k}`); }
      else assertText(v, false, `consumption.${k}`);
      block[k] = v;
    }
    if (!HANDOFF_MODEL_SOURCES.includes(block.model_source) || !MODEL_TIERS.includes(block.model_tier) || !BASES.includes(block.basis)) throw new WriterExit(1, "Invalid consumption attribution, tier, or basis.");
    if (block.model === "auto" || (block.model_source === "unresolved") !== (block.model === "unknown")) throw new WriterExit(1, "auto is not an actual model; use unknown/unresolved when unreported.");
    if (block.model_source === "session-inherited" && (["", "auto"].includes(state.currentRun.sessionModel) || block.model !== state.currentRun.sessionModel)) throw new WriterExit(1, "session-inherited requires the supplied concrete sessionModel.");
    if (block.model_source === "agent-pinned") throw new WriterExit(1, "Supply actual dispatch-reported usage rather than inferring a pin.");
    const outcome = estimatedActors.includes(u.actor) ? `Estimator-derived setup usage for ${u.actor}; documented orchestration floor, not measured tokens or billed telemetry.` : `Setup usage recorded for ${u.actor}.`;
    history += `\n### ${state.updated} Initialization ${u.actor}\n\n* Turn: 1\n* Request: Confirmed initialization\n* Deliverable: squad state\n* Outcome: ${outcome}\n\n#### Consumption — Orchestration\n\n${FENCE}json\n${JSON.stringify(block, null, 2)}\n${FENCE}\n`;
  }
  let team = getSeed(indexes, "seed-templates.md", "team.md");
  team = team.slice(0, team.indexOf("| Role"));
  const meta = [];
  if (packs.length) meta.push("Packs: " + packs.join(", "));
  if (meta.length) team = team.split("# Squad Roster").join(`# Squad Roster\n${meta.join("\n")}`);
  team += "| " + columns.join(" | ") + " |\n| " + columns.map(() => "---").join(" | ") + " |\n" + rows.join("\n") + "\n";
  const routes = getSeed(indexes, "seed-templates.md", "routing.md").split("\n").filter((line) => {
    if (!/^\| /.test(line) || /^\| Pattern|^\|\s*-/.test(line)) return true;
    const cells = line.replace(/^\|+/, "").replace(/\|+$/, "").split("|");
    const routeRoles = cells[1].trim().split(/,\s*/).map((r) => r.replace(/ \(optional\)$/, ""));
    return /council/i.test(cells[0]) || routeRoles.every((r) => roles.includes(r));
  });
  const parent = path.dirname(root);
  fs.mkdirSync(parent, { recursive: true });
  const stage = path.join(parent, `.squad-init-${crypto.randomUUID().replace(/-/g, "")}`);
  try {
    fs.mkdirSync(path.join(stage, "history"), { recursive: true });
    const w = (name, text) => fs.writeFileSync(path.join(stage, name), text, "utf8");
    w("team.md", team);
    w("routing.md", routes.join("\n"));
    w("state.json", JSON.stringify(state, null, 2));
    const packLine = Object.keys(packResources).length ? "\n* Pack resources: " + Object.entries(packResources).map(([k, v]) => `${k}=${v}`).join("; ") : "";
    w("decisions.md", getSeed(indexes, "entry-schemas.md", "decisions.md") + `\n## Initialization ${state.updated}\n\n* Turn: 1\n* Provenance: ${payload.provenance}\n* Model routing: ${routing}${packLine}\n`);
    w("notifications.md", "---\ndescription: Append-only squad notifications\n---\n\n# Squad Notifications\n");
    w("history/Squad Scribe.md", history);
    w("consumption.md", getSeed(indexes, "consumption.md", "consumption.md").split("<run-id>").join(payload.runId));
    const seeded = ratesRun(indexes, stage, { mode: "seed" });
    if (seeded.code !== 0) throw new WriterExit(1, `Initialize-SquadConsumptionRates.ps1 failed: ${seeded.lines.join(" ")}`);
    assertInitPricing(indexes, payload.usage, readTextFile(path.join(stage, "consumption-rates.md")));
    const ledger = measureLedger(indexes, stage, { mode: "write" });
    const check = measureLedger(indexes, stage, { mode: "check", expected: { [SCRIBE_AGENT]: payload.usage.length } });
    if (check.code !== 0) throw new WriterExit(1, `Ledger returned no PASS: ${check.out.join(" ")}`);
    const warnings = [...new Set([...seeded.lines, ...ledger.warnings, ...check.warnings].filter((l) => /^WARN(?:ING)?[: ]/.test(l)))];
    if (notifyDefaulted) warnings.push("Notifications defaulted to disabled in-chat.");
    if (estimatedActors.length) warnings.push(`Estimator-derived setup usage for ${estimatedActors.join(" and ")}: shipped Scribe state write orchestration floor; estimates are not measured tokens or billed telemetry.`);
    if (fs.readFileSync(path.join(stage, "team.md"), "utf8") !== team || fs.readdirSync(path.join(stage, "history")).length !== 1) throw new WriterExit(1, "Roster/history verification failed.");
    if (emptyRoot) for (const d of emptyTree(root).reverse()) fs.rmdirSync(d);
    fs.renameSync(stage, root);
    return { status: "PASS", verified: true, turn: 1, squadRoot: root, rosterCheck: "PASS", ledgerCheck: "PASS", historyEntries: payload.usage.length, actors: requiredActors, notificationsDefaulted: notifyDefaulted, warnings };
  } finally {
    if (fs.existsSync(stage)) fs.rmSync(stage, { recursive: true, force: true });
  }
}

// ---------------------------------------------------------------- handoff

function modelPinKey(text) {
  const key = String(text).trim().replace(/^["']+|["']+$/g, "").replace(/\s*\((?:copilot|github|anthropic|openai)\)\s*$/i, "").trim().replace(/\s+/g, "-").toLowerCase();
  if (["fusion", "copilot-fusion", "fusion-standard", "copilot-fusion-standard", "hydrafusion-standard", "hydrafusion-efficiency"].includes(key)) return "fusion-standard";
  if (["hydrafusion", "fusion-high", "copilot-fusion-high", "hydrafusion-high", "hydrafusion-balance"].includes(key)) return "hydrafusion";
  if (["hydrafusion-max", "fusion-max", "copilot-fusion-max"].includes(key)) return "hydrafusion-max";
  return key;
}
const isModelLabel = (t) => ["auto", "fast", "default", "extended"].includes(modelPinKey(t));
/** Get-RateRows: name, id, tier and cache-write rate of the per-model table, from file text. */
function rateRowsOf(text) {
  const rows = [];
  if (!text) return rows;
  let inTable = false, tierCol = -1, cwCol = -1;
  for (const line of text.split(/\r?\n/)) {
    if (!inTable) {
      if (/^\|\s*Model \(as routed\)/.test(line)) {
        inTable = true;
        const h = line.trim().replace(/^\|+/, "").replace(/\|+$/, "").split("|").map((c) => c.trim());
        tierCol = h.indexOf("Tier"); cwCol = h.indexOf("Cache write");
      }
      continue;
    }
    if (!/^\|/.test(line)) break;
    const cells = line.trim().replace(/^\|+/, "").replace(/\|+$/, "").split("|").map((c) => c.trim());
    const cell = cells[0];
    if (cell && !/^[-: ]+$/.test(cell) && cell !== "(additional)") {
      const id = cells.length > 1 ? cells[1].replace(/^`+|`+$/g, "") : "";
      rows.push({ name: cell, id: /^[\w.-]+$/.test(id) ? id : "", tier: tierCol >= 0 && cells.length > tierCol ? cells[tierCol] : "", cacheWrite: cwCol >= 0 ? (rateNumber(cells[cwCol]) ?? 0) : 0 });
    }
  }
  return rows;
}
function tierFallbackRow(text, tier) {
  if (!text) return null;
  let inSection = false;
  for (const line of text.split(/\r?\n/)) {
    if (/^##\s+Tier fallback rates/.test(line)) { inSection = true; continue; }
    if (!inSection) continue;
    if (/^##\s/.test(line)) break;
    if (!/^\|/.test(line)) continue;
    const cells = line.trim().replace(/^\|+/, "").replace(/\|+$/, "").split("|").map((c) => c.trim());
    if (cells.length > 1 && ci(cells[0]) === ci(tier)) return cells[1];
  }
  return null;
}
function estimatorFloors(texts, cls) {
  const label = { research: "Research", planning: "Plan", review: "Review", intake: "Review", council: "Council", bookkeeping: "Scribe" }[cls] || "Implement";
  for (const text of texts) {
    if (!text) continue;
    let inTable = false;
    for (const line of text.split(/\r?\n/)) {
      if (!inTable) { if (/^\|\s*Dispatch class\s*\|/.test(line)) inTable = true; continue; }
      if (!/^\|/.test(line)) break;
      const cells = line.trim().replace(/^\|+/, "").replace(/\|+$/, "").split("|").map((c) => c.trim());
      if (cells.length < 5 || !ci(cells[0]).startsWith(ci(label))) continue;
      const nums = cells.slice(1, 5).map((c) => rateNumber(c.replace(/,/g, "")));
      if (nums.includes(null)) continue;
      return { turns: nums[0], base: nums[1], growth: nums[2], output: nums[3] };
    }
  }
  return null;
}
function agentPin(indexes, agent) {
  const a = agentIndex(indexes).get(agent);
  if (!a) return { found: false, models: [] };
  if (!HOST_APPLIES_AGENT_PINS) return { found: true, models: [] };
  return { found: true, models: a.model ? String(a.model).replace(/^\[|\]$/g, "").split(",").map(modelPinKey).filter(Boolean) : [] };
}

/** Write-SquadHandoff.ps1: an ordinary hand-off from a JSON payload, then the ledger check. */
export function writeHandoff(indexes, squadRootArg, payloadText, opts = {}) {
  const now = opts.now ?? Date.now();
  const problems = [];
  const needsScribe = [];
  const warnings = [];
  const stop = (code, msg) => { throw new WriterExit(code, msg); };
  let squadRoot = path.resolve(squadRootArg);
  const p = (name) => path.join(squadRoot, name);
  for (const req of ["state.json", "decisions.md", "consumption.md", "team.md"]) {
    if (!fs.existsSync(p(req))) stop(2, `missing ${p(req)}; an uninitialized or unseeded squad root needs the Squad Scribe.`);
  }
  let preWaitUpdated = null;
  try { preWaitUpdated = nodeString(JSON.parse(readTextFile(p("state.json"))).updated); } catch { /* validated below */ }
  squadRoot = fs.realpathSync(squadRoot);
  return withRootLock(squadRoot, opts.lockTimeout ?? 120, () => {
    if (fs.existsSync(p("federation.md"))) stop(2, "federation roots need the Squad Scribe.");
    if (path.basename(path.dirname(squadRoot)) === "members") stop(2, "sub-squad (federation member) hand-offs need the Squad Scribe in the Copilot Code build.");
    const teamText = readTextFile(p("team.md"));
    const routingMatch = /^Model routing:\s*`?(off|ranked|economy|manual)`?\s*$/m.exec(teamText);
    if (routingMatch && routingMatch[1] !== "off") stop(2, `team.md records model routing '${routingMatch[1]}'; routed hand-offs need the Squad Scribe in the Copilot Code build.`);
    if (/^\|.*\bBinding ID\b.*\bConnector ID\b/m.test(teamText)) stop(2, "connector bindings need the Squad Scribe in the Copilot Code build.");
    const tm = /^(.*?)\/\.copilot-tracking\//.exec(squadRoot.split(path.sep).join("/") + "/");
    const repoBase = tm ? tm[1] : null;
    const ratesText = readTextFile(p("consumption-rates.md"));
    let templateText = null;
    try { templateText = refText(indexes, "consumption-rates-template.md"); } catch { templateText = null; }
    const rateFiles = [ratesText, templateText];
    const rateRows = [...rateRowsOf(ratesText), ...rateRowsOf(templateText)];
    if (!rateRows.length) stop(2, "no rate table can be read (consumption-rates.md or the template); the Squad Scribe seeds it.");
    const rateNames = rateRows.map((r) => r.name);
    const roleClasses = Object.assign({}, ...indexes.map((i) => i.roleClasses || {}));
    const preState = { turn: null, mode: null, sessionModel: null };
    try {
      const pre = parseJsonRaw(readTextFile(p("state.json")));
      if (kindOf(pre) === "Object") {
        preState.turn = nodeInt(pre.turn);
        preState.mode = nodeString(pre.mode);
        if (kindOf(pre.currentRun) === "Object") preState.sessionModel = nodeString(pre.currentRun.sessionModel);
      }
    } catch { /* validated below */ }

    let payload;
    try { payload = parseJsonRaw(payloadText); } catch (e) { stop(1, `payload is not valid JSON (duplicate keys are rejected): ${e.message}`); }
    const walk = (node, where) => {
      const k = kindOf(node);
      if (k === "Object") for (const [key, v] of Object.entries(node)) {
        if (SECRET_PATTERN.test(key)) needsScribe.push(`${where} key '${key}' looks like it carries a secret.`);
        if (CONTROL_PATTERN.test(key)) problems.push(`${where} key contains control characters.`);
        walk(v, `${where}.${key}`);
      } else if (k === "Array") node.forEach((v, i) => walk(v, `${where}[${i}]`));
      else if (k === "String") {
        if (SECRET_PATTERN.test(node)) needsScribe.push(`${where} looks like it carries a secret; the Scribe redacts before writing.`);
        if (CONTROL_PATTERN.test(node)) problems.push(`${where} contains control characters.`);
      }
    };
    const objectKeys = (node, required, optional, where) => {
      if (kindOf(node) !== "Object") { problems.push(`${where} must be a JSON object.`); return false; }
      const present = Object.keys(node);
      for (const r of required) if (!present.includes(r)) problems.push(`${where} is missing '${r}'.`);
      for (const k of present) if (!required.includes(k) && !optional.includes(k)) problems.push(`${where} has unknown key '${k}'; the key set is closed.`);
      return true;
    };
    const textField = (node, key, where, { optional = false, multiLine = false } = {}) => {
      const v = node[key];
      if (v === undefined || v === null) { if (!optional) problems.push(`${where}.${key} is required.`); return null; }
      let t = nodeString(v);
      if (t === null || !t.trim()) { problems.push(`${where}.${key} must be a non-empty string.`); return null; }
      t = t.trim();
      if (CONTROL_PATTERN.test(t)) { problems.push(`${where}.${key} contains control characters.`); return null; }
      if (multiLine) {
        t = t.replace(/\r\n/g, "\n").replace(/\r/g, "\n");
        let fenceChar = null, fenceLen = 0;
        for (const line of t.split("\n")) {
          if (/^\s*#/.test(line)) { problems.push(`${where}.${key} must not contain a line starting with '#'; headings are structural.`); return null; }
          if (/^\s{0,3}(=+|-+|\*{3,}|_{3,})\s*$/.test(line)) { problems.push(`${where}.${key} must not contain a setext underline or thematic break line; it would forge a heading.`); return null; }
          if (/^\s{0,3}</.test(line)) { problems.push(`${where}.${key} must not contain a line starting with '<'; an HTML block would hide later entries.`); return null; }
          const f = /^\s{0,3}(`{3,}|~{3,})(.*)$/.exec(line);
          if (f) {
            if (fenceChar === null) { fenceChar = f[1][0]; fenceLen = f[1].length; }
            else if (f[1][0] === fenceChar && f[1].length >= fenceLen && !f[2].trim()) { fenceChar = null; fenceLen = 0; }
          }
        }
        if (fenceChar !== null) { problems.push(`${where}.${key} has an unclosed code fence (a closing fence must use the same character and at least the same length), which would swallow later entries.`); return null; }
      } else if (/[\r\n]/.test(t)) { problems.push(`${where}.${key} must be a single line.`); return null; }
      if (SECRET_PATTERN.test(t)) needsScribe.push(`${where}.${key} looks like it carries a secret; the Scribe redacts before writing.`);
      return t;
    };
    const derivedPricedAs = (model, tier) => {
      const key = modelPinKey(model);
      const own = rateRows.find((r) => modelPinKey(r.name) === key || (r.id && modelPinKey(r.id) === key));
      if (own) return own.name;
      for (const t of rateFiles) { const fb = tierFallbackRow(t, tier); if (fb) return fb; }
      return null;
    };
    const testConsumption = (node, where) => {
      if (!objectKeys(node, CONSUMPTION_ORDER.filter((k) => k !== "priced_as"), ["priced_as"], where)) return null;
      const before = problems.length;
      const map = {};
      const supplied = node.priced_as !== undefined && node.priced_as !== null ? String(nodeString(node.priced_as) ?? "").trim().replace(/^`+|`+$/g, "").trim() : null;
      for (const k of CONSUMPTION_ORDER) {
        if (k === "priced_as") { map[k] = ""; continue; }
        if (CONSUMPTION_NUMBER_KEYS.includes(k)) {
          const n = nodeInt(node[k]);
          if (n === null) { problems.push(`${where}.${k} must be a bare non-negative integer.`); continue; }
          map[k] = n;
        } else {
          const s = nodeString(node[k]);
          if (s === null || !s.trim()) { problems.push(`${where}.${k} must be a non-empty string.`); continue; }
          map[k] = s.trim().replace(/^`+|`+$/g, "").trim();
        }
      }
      if (problems.length > before) return null;
      if (isModelLabel(map.model)) problems.push(`${where}.model '${map.model}' is a routing label, not an actual model; use unknown with model_source unresolved when unreported.`);
      if (!HANDOFF_MODEL_SOURCES.includes(map.model_source)) problems.push(`${where}.model_source '${map.model_source}' is not one of: ${HANDOFF_MODEL_SOURCES.join(", ")}.`);
      if (!MODEL_TIERS.includes(map.model_tier)) problems.push(`${where}.model_tier must be one of: ${MODEL_TIERS.join(", ")}.`);
      if (!BASES.includes(map.basis)) problems.push(`${where}.basis must be exactly one of: ${BASES.join(", ")}.`);
      if (problems.length === before) {
        const derived = derivedPricedAs(map.model, map.model_tier);
        if (derived) {
          map.priced_as = derived;
          if (supplied && supplied !== derived) {
            const w = `WARN ${where}.priced_as '${supplied}' replaced by '${derived}', the rate row model '${map.model}' prices at`;
            if (!warnings.includes(w)) warnings.push(w);
          }
        } else if (supplied && !/orchestration/i.test(supplied)) map.priced_as = supplied;
        else problems.push(`${where}.priced_as cannot be derived: model '${map.model}' has no rate row and no tier fallback row exists for '${map.model_tier}'.`);
      }
      if (/orchestration/i.test(map.priced_as)) problems.push(`${where}.priced_as must be a rate-row name, never an orchestration label.`);
      if (SECRET_PATTERN.test(map.model) || SECRET_PATTERN.test(map.priced_as)) needsScribe.push(`${where} carries secret-like text.`);
      return problems.length > before ? null : map;
    };
    const testAttribution = (map, where, pinAgent, passedModel) => {
      if (!rateNames.includes(map.priced_as)) problems.push(`${where}.priced_as '${map.priced_as}' is not a rate row in consumption-rates.md or the template.`);
      else {
        const key = modelPinKey(map.model);
        const own = rateRows.find((r) => modelPinKey(r.name) === key || (r.id && modelPinKey(r.id) === key));
        if (own) { if (map.priced_as !== own.name) problems.push(`${where}.priced_as '${map.priced_as}' must be the model's own rate row '${own.name}' for model '${map.model}'.`); }
        else {
          let fb = null;
          for (const t of rateFiles) { fb = tierFallbackRow(t, map.model_tier); if (fb) break; }
          if (fb && map.priced_as !== fb) problems.push(`${where}.model '${map.model}' has no rate row, so priced_as must be the ${map.model_tier} tier fallback '${fb}', not '${map.priced_as}'.`);
        }
      }
      if (!["cli-pinned", "dispatch-reported"].includes(map.model_source) && passedModel && modelPinKey(passedModel) !== modelPinKey(map.model)) problems.push(`${where} passedModel '${passedModel}' differs from model '${map.model}'; record cli-pinned or dispatch-reported attribution for a passed model.`);
      if (map.model_source === "cli-pinned") {
        if (!passedModel) problems.push(`${where}.model_source cli-pinned needs the dispatch's passedModel recorded in the payload.`);
        else if (modelPinKey(passedModel) !== modelPinKey(map.model)) problems.push(`${where}.model '${map.model}' must equal the passedModel '${passedModel}' for cli-pinned.`);
      }
      if (map.model_source === "agent-pinned") {
        const pin = agentPin(indexes, pinAgent);
        if (!pin.found) { needsScribe.push(`${where}.model_source agent-pinned cannot be checked: no agent file named '${pinAgent}' under the installed plugin agent folders.`); return; }
        if (!pin.models.length) { problems.push(`${where}.model_source agent-pinned but '${pinAgent}' declares no model the host applies: Copilot Code does not apply agent model pins.`); return; }
        if (!pin.models.includes(modelPinKey(map.model))) problems.push(`${where}.model '${map.model}' does not equal the frontmatter pin of '${pinAgent}' (${pin.models.join(", ")}).`);
      }
    };
    const derivedConsumption = ({ agent, role, passedModel, where, sessionModel, orchestration = false, reportedModel = null, internalToolCalls = 0 }) => {
      let cls = "bookkeeping";
      if (!orchestration) {
        const resolvedRole = role || agentRoles.get(agent) || "";
        cls = resolvedRole && roleClasses[resolvedRole] ? roleClasses[resolvedRole] : "implementation";
      }
      const floors = estimatorFloors(rateFiles, cls);
      if (!floors) { needsScribe.push(`${where} was omitted and the ${cls} dispatch-size estimator row cannot be read from consumption-rates.md or its template; the Scribe composes the block.`); return null; }
      if (sessionModel && isModelLabel(sessionModel)) sessionModel = "";
      if (passedModel && isModelLabel(passedModel)) { problems.push(`${where} passedModel '${passedModel}' is a routing label, not an actual model.`); return null; }
      let model, source;
      if (reportedModel) { model = reportedModel; source = "dispatch-reported"; }
      else if (orchestration) { if (sessionModel) { model = sessionModel; source = "session-inherited"; } else { model = "unknown"; source = "unresolved"; } }
      else if (passedModel) { model = passedModel; source = "cli-pinned"; }
      else {
        const pin = agentPin(indexes, agent);
        if (!pin.found) { needsScribe.push(`${where} was omitted and no agent file named '${agent}' was found to read its model pin; the Scribe composes the block.`); return null; }
        if (pin.models.length) { model = pin.models[0]; source = "agent-pinned"; }
        else if (sessionModel) { model = sessionModel; source = "session-inherited"; }
        else { model = "unknown"; source = "unresolved"; }
      }
      const own = model !== "unknown" ? rateRows.find((r) => modelPinKey(r.name) === modelPinKey(model) || (r.id && modelPinKey(r.id) === modelPinKey(model))) : null;
      const tier = own && MODEL_TIERS.includes(own.tier) ? own.tier : "default";
      const priced = derivedPricedAs(model, tier);
      if (!priced) { needsScribe.push(`${where} was omitted and model '${model}' has no rate row and no '${tier}' tier fallback row; the Scribe composes the block.`); return null; }
      const pricedRow = rateRows.find((r) => r.name === priced);
      const writesCache = Boolean(pricedRow && pricedRow.cacheWrite > 0);
      const pk = modelPinKey(model);
      const factor = pk === "hydrafusion-max" ? 0.35 : pk === "hydrafusion" ? 0.55 : 1.0;
      const turns = Math.max(Math.trunc(floors.turns), internalToolCalls);
      const average = floors.base + (floors.growth * (turns - 1)) / 2.0;
      const gross = turns * average * factor;
      return {
        model, model_source: source, priced_as: priced, model_tier: tier, internal_turns: turns,
        input_tokens: roundHalfEven(gross * 0.2), cached_tokens: roundHalfEven(gross * 0.8),
        cache_write_tokens: writesCache ? roundHalfEven((floors.base + floors.growth * (turns - 1)) * factor) : 0,
        output_tokens: roundHalfEven(turns * floors.output), basis: model === "unknown" ? "tier-default" : "estimated",
      };
    };

    walk(payload, "payload");
    objectKeys(payload, ["runId", "historyRecords", "stateAdvance"], ["handoff", "turn", "mode", "timestamp", "route", "decision", "since", "orchestration", "connectionAdmissionPath"], "payload");
    if (problems.length) stop(1, "invalid payload: " + problems.join(" "));
    if (payload.connectionAdmissionPath !== undefined) stop(2, "payload.connectionAdmissionPath (connection bindings) needs the Squad Scribe in the Copilot Code build.");
    if (payload.handoff !== undefined && nodeString(payload.handoff) !== "script") problems.push("payload.handoff must be 'script' (economy-mode.md) when present.");
    const runId = nodeString(payload.runId);
    if (runId === null || !/^[A-Za-z0-9._:-]+$/.test(runId)) problems.push("payload.runId must match [A-Za-z0-9._:-]+.");
    let turn = null;
    if (payload.turn !== undefined && payload.turn !== null && !opts.replay) {
      turn = nodeInt(payload.turn);
      if (turn === null || turn < 1) problems.push("payload.turn must be a positive integer.");
    } else if (preState.turn !== null) turn = preState.turn + 1;
    else problems.push("payload.turn was omitted and state.json turn cannot be read.");
    const mode = payload.mode !== undefined && payload.mode !== null ? nodeString(payload.mode) : preState.mode;
    if (!MODES.includes(mode)) problems.push(`payload.mode must be one of: ${MODES.join(", ")}${payload.mode === undefined ? "; it was omitted and state.json carries no legal mode" : ""}.`);
    let timestamp = utcSecondsStamp(now);
    if (payload.timestamp !== undefined && payload.timestamp !== null && !opts.replay) {
      timestamp = nodeString(payload.timestamp);
      if (timestamp === null || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/.test(timestamp)) problems.push("payload.timestamp must be ISO 8601, e.g. 2026-10-04T12:00:00Z.");
    }
    let since = null;
    if (payload.since !== undefined && payload.since !== null && !opts.replay) {
      since = nodeString(payload.since);
      if (since === null || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/.test(since)) { problems.push("payload.since must be ISO 8601 (when this turn's dispatch began)."); since = null; }
    }
    let route = null;
    if (payload.route !== undefined && payload.route !== null) {
      route = textField(payload, "route", "payload");
      if (payload.decision === undefined || payload.decision === null) problems.push("payload.route is recorded in the decision entry; supply decision too.");
    }
    let decision = null;
    if (payload.decision !== undefined && payload.decision !== null) {
      const d = payload.decision;
      if (objectKeys(d, ["title", "rationale", "adrNoted"], [], "decision")) {
        const title = textField(d, "title", "decision");
        const rationale = textField(d, "rationale", "decision", { multiLine: true });
        if (!["True", "False"].includes(kindOf(d.adrNoted))) problems.push("decision.adrNoted must be true or false.");
        else if (title !== null && rationale !== null) decision = { title, rationale, adr: d.adrNoted === true };
      }
    }
    // Roster agents (Primary and Alternates) bound the history file names.
    const rosterAgents = new Set();
    const agentRoles = new CiMap();
    const rowsByAgent = new CiMap();
    const rosterTable = tablesLedger(teamText).find((t) => t.header.includes("Role") && ["Agent Name (Primary)", "Primary Agent", "Primary", "Agent"].some((h) => t.header.includes(h)));
    const charters = roleCharters(indexes);
    if (rosterTable) {
      const primaryHeader = ["Agent Name (Primary)", "Primary Agent", "Primary", "Agent"].find((h) => rosterTable.header.includes(h));
      for (const row of rosterTable.rows) {
        const named = String(row[primaryHeader] || "").trim();
        if (!named || ["—", "-"].includes(named)) continue;
        const roleId = String(row.Role || "").trim().toLowerCase();
        const member = rosterTable.header.includes("Member Name") ? String(row["Member Name"] || "").trim() : "";
        const listed = rosterTable.header.includes("Alternate Agents") ? String(row["Alternate Agents"] || "").split(/[,;]|\s\/\s/).map((s) => s.trim()).filter((s) => s && !["—", "-"].includes(s)) : [];
        const primary = charters.current(named, roleId);
        // Retired names stay listed so records written before an upgrade still match.
        const alternates = [...new Set([...listed.map((a) => charters.current(a, roleId)), ...[named, ...listed].filter((a) => charters.current(a, roleId) !== a)])].filter((a) => a !== primary);
        const rr = { role: roleId, memberName: member, primaryAgent: primary, retiredPrimary: named, selectionCue: String(row["Selection Cue"] || "") };
        rosterAgents.add(primary);
        agentRoles.set(primary, roleId);
        if (!rowsByAgent.has(primary)) rowsByAgent.set(primary, []);
        rowsByAgent.get(primary).push(rr);
        for (const alt of alternates) {
          rosterAgents.add(alt);
          if (!agentRoles.has(alt)) agentRoles.set(alt, roleId);
          if (!rowsByAgent.has(alt)) rowsByAgent.set(alt, []);
          rowsByAgent.get(alt).push(rr);
        }
      }
    }
    const resolveIdentity = (agent, memberName, selectionCue, where) => {
      let candidates = rowsByAgent.has(agent) ? [...rowsByAgent.get(agent)] : [];
      const member = memberName ? memberName.trim() : "";
      if (member && candidates.length) {
        candidates = candidates.filter((c) => c.memberName.trim() === member);
        if (!candidates.length) { problems.push(`${where}.memberName '${memberName}' does not match agent '${agent}' in team.md.`); return null; }
      }
      if (!member && candidates.length > 1) {
        const chosen = charters.skillsFirst ? selectAgentRow(candidates, agent, selectionCue) : null;
        if (!chosen) { problems.push(`${where}.memberName is required for agent '${agent}' because it maps to multiple roster rows.`); return null; }
        candidates = [chosen];
      }
      if (candidates.length > 1) { problems.push(`${where}.memberName '${memberName}' is ambiguous for agent '${agent}'.`); return null; }
      const row = candidates[0];
      return { row, role: row.role, classRole: row.role, isPrimary: row.primaryAgent === agent || row.retiredPrimary === agent };
    };
    let derivationSession = preState.sessionModel;
    if (kindOf(payload.stateAdvance) === "Object" && kindOf(payload.stateAdvance.sessionModel) === "String") derivationSession = payload.stateAdvance.sessionModel;
    const records = [];
    if (kindOf(payload.historyRecords) !== "Array") problems.push("payload.historyRecords must be an array (empty when no dispatch was recorded).");
    else {
      if (mode === "autopilot" && payload.historyRecords.length > 1) problems.push("autopilot records one hand-off per stage: write this stage's record now and verify it before dispatching the next role; never merge stages into one hand-off (squad-autopilot.instructions.md).");
      payload.historyRecords.forEach((node, i) => {
        const where = `historyRecords[${i}]`;
        if (!objectKeys(node, ["agent", "request", "deliverable", "outcome"], ["consumption", "title", "memberName", "selectionCue", "skillMode", "passedModel", "reportedModel", "internalToolCalls", "costPreflightRef", "costPreflightSlot", "routingIdentity", "externalProvenance", "connectionSnapshot", "connectionProvenance"], where)) return;
        const agent = textField(node, "agent", where);
        const request = textField(node, "request", where);
        const deliverable = textField(node, "deliverable", where);
        const outcome = textField(node, "outcome", where);
        const title = textField(node, "title", where, { optional: true });
        const memberName = textField(node, "memberName", where, { optional: true });
        const selectionCue = textField(node, "selectionCue", where, { optional: true });
        const skillMode = textField(node, "skillMode", where, { optional: true });
        const passedModel = textField(node, "passedModel", where, { optional: true });
        const reportedModel = textField(node, "reportedModel", where, { optional: true });
        let internalToolCalls = 0;
        if (node.internalToolCalls !== undefined && node.internalToolCalls !== null) {
          const n = nodeInt(node.internalToolCalls);
          if (n === null || n < 0) problems.push(`${where}.internalToolCalls must be a nonnegative integer.`); else internalToolCalls = n;
        }
        if (reportedModel && (isModelLabel(reportedModel) || reportedModel === "unknown")) problems.push(`${where}.reportedModel must be an actual host/worker-reported model, not a routing label or unknown.`);
        const ref = textField(node, "costPreflightRef", where, { optional: true });
        const slot = textField(node, "costPreflightSlot", where, { optional: true });
        for (const k of ["routingIdentity", "externalProvenance", "connectionSnapshot", "connectionProvenance"]) {
          if (node[k] !== undefined && node[k] !== null) needsScribe.push(`${where}.${k} needs the Squad Scribe in the Copilot Code build (no routing or connectors).`);
        }
        let consumption = null;
        if (node.consumption !== undefined && node.consumption !== null) consumption = testConsumption(node.consumption, `${where}.consumption`);
        if ((ref === null) !== (slot === null)) problems.push(`${where} must supply costPreflightRef and costPreflightSlot together.`);
        if (agent === null || request === null || deliverable === null || outcome === null || (node.consumption !== undefined && node.consumption !== null && consumption === null)) return;
        if (agent === SCRIBE_AGENT) { problems.push(`${where}.agent must not be '${SCRIBE_AGENT}'; its orchestration entry is written from payload.orchestration.`); return; }
        if (/[\\/:*?"<>|=;,]/.test(agent) || /^\./.test(agent)) { problems.push(`${where}.agent '${agent}' is not a valid history file name.`); return; }
        if (!rosterAgents.has(agent)) {
          const replacement = charters.current(agent);
          const hint = replacement === agent ? "" : ` '${agent}' is retired; record '${replacement}'.`;
          needsScribe.push(`${where}.agent '${agent}' is not an Agent Name (Primary) or Alternate in team.md (history file names are the frontmatter name verbatim).${hint}`); return;
        }
        const identity = resolveIdentity(agent, memberName, selectionCue, where);
        if (!identity) return;
        const charter = charters.charters.get(agent.toLowerCase());
        if (skillMode && !charter) problems.push(`${where}.skillMode Agent '${agent}' runs no skill route; omit skillMode.`);
        else if (skillMode && !charter.skillModes.includes(skillMode)) problems.push(`${where}.skillMode '${skillMode}' is not a skill route of '${agent}'. Use one of: ${charter.skillModes.join(", ")}.`);
        if (!identity.isPrimary && !selectionCue) problems.push(`${where}.agent '${agent}' is an Alternate; selectionCue must name the cue that selected it.`);
        // A charter Primary may also record the cue that chose its Skill-Mode.
        if (identity.isPrimary && selectionCue && !(charter && identity.row.selectionCue.toLowerCase().includes(selectionCue.toLowerCase()))) problems.push(`${where}.selectionCue is only for an Alternate; '${agent}' is the Primary.`);
        if (consumption === null) {
          consumption = derivedConsumption({ agent, role: identity.classRole, passedModel, where: `${where}.consumption`, sessionModel: derivationSession, reportedModel, internalToolCalls });
          if (consumption === null) return;
        }
        testAttribution(consumption, `${where}.consumption`, agent, passedModel);
        const deliverablePath = deliverable.replace(/\s+\([^)]*\)\s*$/, "").trim().replace(/^`+|`+$/g, "");
        const sizeMatch = /\s+\(([^)]*)\)\s*$/.exec(deliverable);
        if (/^(n\/?a|none|inline.*|no artifact.*)$/i.test(deliverablePath)) { problems.push(`${where}.deliverable names no artifact; a stage that wrote no file did not run.`); return; }
        records.push({ agent, title: title || request.slice(0, 80), request, deliverablePath, deliverableSize: sizeMatch ? sizeMatch[1] : null, outcome, memberName, selectionCue, skillMode, ref, slot, consumption, resolvedRole: identity.role });
      });
    }
    let orchestration = null;
    const orchNode = payload.orchestration;
    let orchValid = true;
    if (orchNode !== undefined && orchNode !== null) orchValid = objectKeys(orchNode, [], ["consumption", "request", "outcome", "passedModel"], "orchestration");
    if (orchValid) {
      const supplied = orchNode && orchNode.consumption !== undefined && orchNode.consumption !== null;
      let oc = supplied ? testConsumption(orchNode.consumption, "orchestration.consumption") : null;
      const oRequest = orchNode ? textField(orchNode, "request", "orchestration", { optional: true }) : null;
      const oOutcome = orchNode ? textField(orchNode, "outcome", "orchestration", { optional: true }) : null;
      const oPassed = orchNode ? textField(orchNode, "passedModel", "orchestration", { optional: true }) : null;
      if (!supplied) oc = derivedConsumption({ agent: SCRIBE_AGENT, where: "orchestration.consumption", sessionModel: derivationSession, orchestration: true });
      if (oc) {
        if (oc.model_source === "agent-pinned") problems.push("orchestration.consumption.model_source must not be agent-pinned; the coordinator declares no model: pin. Price its turns at the session model with session-inherited.");
        else testAttribution(oc, "orchestration.consumption", SCRIBE_AGENT, oPassed);
        orchestration = { consumption: oc, request: oRequest, outcome: oOutcome };
      }
    }
    let stateAdvance = null;
    const sa = payload.stateAdvance;
    if (objectKeys(sa, ["activeRoles"], ["openEscalationsRaised", "openEscalationsResolved", "sessionModel", "modelOverrides"], "stateAdvance")) {
      const lists = {};
      for (const k of ["activeRoles", "openEscalationsRaised", "openEscalationsResolved"]) {
        lists[k] = [];
        if (sa[k] === undefined || sa[k] === null) continue;
        if (kindOf(sa[k]) !== "Array") { problems.push(`stateAdvance.${k} must be an array of strings.`); continue; }
        const items = sa[k].map(nodeString);
        if (items.some((x) => x === null || !x.trim())) { problems.push(`stateAdvance.${k} must hold non-empty strings.`); continue; }
        lists[k] = items.map((x) => x.trim());
      }
      const sessionModel = sa.sessionModel !== undefined && sa.sessionModel !== null ? textField(sa, "sessionModel", "stateAdvance") : null;
      let overrides = null;
      if (sa.modelOverrides !== undefined && sa.modelOverrides !== null) {
        if (kindOf(sa.modelOverrides) !== "Object") problems.push("stateAdvance.modelOverrides must be an object of strings.");
        else if (Object.values(sa.modelOverrides).some((v) => nodeString(v) === null)) problems.push("stateAdvance.modelOverrides values must be strings.");
        else overrides = sa.modelOverrides;
      }
      stateAdvance = { activeRoles: lists.activeRoles, raised: lists.openEscalationsRaised, resolved: lists.openEscalationsResolved, sessionModel, overrides };
    }
    if (problems.length) stop(1, "invalid payload: " + problems.join(" "));
    if (needsScribe.length) stop(2, "needs the Squad Scribe: " + needsScribe.join(" "));

    const stateBytes = fs.readFileSync(p("state.json"));
    const stateHasBom = stateBytes.length >= 3 && stateBytes[0] === 0xef && stateBytes[1] === 0xbb && stateBytes[2] === 0xbf;
    const stateText = stateBytes.toString("utf8").replace(/^\uFEFF/, "");
    let state;
    try { state = parseJsonRaw(stateText); } catch (e) { stop(1, `state.json is not valid JSON: ${e.message}`); }
    if (kindOf(state) !== "Object") stop(1, "state.json is not an object.");
    for (const k of ["schemaVersion", "updated", "turn", "mode", "activeRoles", "openEscalations", "currentRun", "notify"]) if (state[k] === undefined || state[k] === null) stop(2, `state.json lacks '${k}'; the Squad Scribe repairs state.`);
    if (state.subSquads !== undefined && state.subSquads !== null) stop(2, "federation state needs the Squad Scribe.");
    const schemaVersion = nodeString(state.schemaVersion);
    if (!["1.3", "1.4"].includes(schemaVersion)) stop(2, `state.json schemaVersion '${schemaVersion}' needs the Squad Scribe to upgrade it to 1.4.`);
    const run = state.currentRun;
    if (kindOf(run) !== "Object") stop(2, "state.json currentRun is not an object; the Squad Scribe repairs state.");
    if (run.costPreflight !== undefined && run.costPreflight !== null && kindOf(run.costPreflight) !== "Object") stop(2, "state.json currentRun.costPreflight is not an object; the Squad Scribe repairs state.");
    if (run.costPreflight === undefined || run.costPreflight === null) {
      run.costPreflight = parseJsonRaw('{"runId":"","roundId":"","ceilingUsd":null,"evaluatedSpendUsd":0,"remainingUsd":null,"plannedDispatches":0,"projectedCostUsd":0,"reserveMultiplier":3.0,"admissionCostUsd":0,"confidence":"not-applicable","basis":"not-requested","decision":"not-requested","reason":"No cost ceiling configured."}');
      if (schemaVersion === "1.3") state.schemaVersion = "1.4";
    } else if (schemaVersion !== "1.4") stop(2, `state.json schemaVersion '${schemaVersion}' needs the Squad Scribe to upgrade it to 1.4.`);
    for (const k of ["sessionModel", "modelOverrides", "estCostUsd", "estCreditsTotal", "costPreflight"]) if (run[k] === undefined || run[k] === null) stop(2, `state.json currentRun lacks '${k}'; the Squad Scribe repairs state.`);
    const preflight = run.costPreflight;
    const ceilingActive = (preflight.ceilingUsd !== undefined && preflight.ceilingUsd !== null) || nodeString(preflight.decision) !== "not-requested";
    if (ceilingActive) stop(2, "a cost ceiling is active; ceiling-admitted hand-offs need the Squad Scribe in the Copilot Code build.");
    for (const r of records) if (r.ref || r.slot) stop(1, `Cost Preflight Ref/Slot was supplied for '${r.agent}' but no ceiling is active.`);
    const stateTurn = nodeInt(state.turn);
    if (stateTurn === null || turn !== stateTurn + 1) stop(1, `payload.turn ${turn} must equal state.json turn + 1 (${stateTurn} + 1); a replayed or stale payload writes nothing.`);
    if (stateAdvance.resolved.length && state.openEscalations.some((x) => nodeString(x) === null)) stop(2, "openEscalations holds non-string entries; resolving them needs the Squad Scribe.");
    if (orchestration && orchestration.consumption.model_source === "session-inherited") {
      const eff = stateAdvance.sessionModel || nodeString(run.sessionModel);
      if (eff && modelPinKey(orchestration.consumption.model) !== modelPinKey(eff)) problems.push(`orchestration.consumption.model '${orchestration.consumption.model}' must equal the coordinator's session model '${eff}' for session-inherited.`);
    }
    if (problems.length) stop(1, "invalid payload: " + problems.join(" "));
    const payloadTime = parseStamp(timestamp).ms;
    const futureLimit = now + 120000;
    const isFuture = (ms, value, where) => {
      if (ms <= futureLimit) return false;
      const w = `WARN future timestamp ${value} in ${where} ignored as an ordering floor (likely local time labelled UTC)`;
      if (!warnings.includes(w)) warnings.push(w);
      return true;
    };
    if (payloadTime > futureLimit || (since && parseStamp(since).ms > futureLimit)) stop(1, "timestamp is in the future; stamp with the current UTC time (payload.timestamp and since may not be more than 120 s ahead of now).");
    const stateUpdated = nodeString(state.updated);
    let lastHandoff = -Infinity;
    const su = stateUpdated ? parseStamp(stateUpdated) : null;
    if (su && !isFuture(su.ms, stateUpdated, "state.json")) lastHandoff = su.ms;
    if (lastHandoff > -Infinity && payloadTime < lastHandoff) stop(1, `payload.timestamp ${timestamp} precedes state.json updated ${stateUpdated}; entries stay in chronological order.`);
    let turnFloor = lastHandoff;
    let landedWhileWaiting = false;
    const pw = preWaitUpdated ? parseStamp(preWaitUpdated) : null;
    if (pw && pw.ms < lastHandoff && pw.ms <= futureLimit) { turnFloor = pw.ms; landedWhileWaiting = true; }
    const freshAfter = opts.replay ? -Infinity : since ? parseStamp(since).ms : turnFloor;
    if (since) {
      if (freshAfter < turnFloor) problems.push(`payload.since ${since} precedes state.json updated ${landedWhileWaiting ? preWaitUpdated : stateUpdated}; since must fall within this turn.`);
      if (freshAfter > payloadTime) problems.push(`payload.since ${since} is after payload.timestamp ${timestamp}.`);
    }
    const credited = [];
    if (landedWhileWaiting) {
      const hd = p("history");
      for (const f of fs.existsSync(hd) ? fs.readdirSync(hd).filter((n) => /\.md$/i.test(n)) : []) {
        const text = readTextFile(path.join(hd, f));
        for (const chunk of text.split(/^(?=###[ \t]+\d{4}-)/m).filter((c) => /^###[ \t]+\d{4}-/.test(c))) {
          const t = parseStamp(/^###[ \t]+(\S+)/.exec(chunk)[1]);
          if (!t || t.ms <= turnFloor) continue;
          for (const dl of chunk.matchAll(/^\* Deliverable:(.*)$/gm)) for (const pm of dl[1].matchAll(/`([^`]+)`/g)) {
            credited.push({ path: pm[1].replace(/\\/g, "/").trim().replace(/^\.\//, "").toLowerCase(), time: t.ms, file: f });
          }
        }
      }
    }
    const deliverableBase = repoBase || squadRoot;
    for (const r of records) {
      let resolved = null;
      for (const base of [repoBase, squadRoot].filter(Boolean)) {
        const cand = path.resolve(base, r.deliverablePath);
        if (fs.existsSync(cand) && fs.statSync(cand).isFile()) { resolved = cand; break; }
      }
      if (!resolved) { problems.push(`deliverable '${r.deliverablePath}' for ${r.agent} is not an existing file; a stage without its artifact did not run.`); continue; }
      if (!resolved.toLowerCase().startsWith(deliverableBase.replace(/[\\/]+$/, "").toLowerCase() + path.sep)) { problems.push(`deliverable '${r.deliverablePath}' for ${r.agent} resolves outside the repository.`); continue; }
      const modified = fs.statSync(resolved).mtimeMs;
      if (freshAfter > -Infinity && modified < freshAfter) problems.push(`deliverable '${r.deliverablePath}' for ${r.agent} was last modified before this turn began (${new Date(freshAfter).toISOString()}); a stage that wrote nothing this turn did not run. In a parallel wave pass payload.since.`);
      r.modified = modified;
      const waitKey = r.deliverablePath.replace(/\\/g, "/").trim().replace(/^\.\//, "").toLowerCase();
      const earlier = credited.find((c) => c.path === waitKey && c.time + 5000 >= modified);
      if (earlier) problems.push(`deliverable '${r.deliverablePath}' for ${r.agent} was already credited in history/${earlier.file} at ${new Date(earlier.time).toISOString()} by the hand-off that landed while this one waited for the lock, and has not changed since; a deliverable is credited once. Drop the record, or re-dispatch the stage that rewrites it.`);
      if (!opts.replay && payloadTime < modified - 5000) problems.push(`payload.timestamp ${timestamp} precedes the last write of deliverable '${r.deliverablePath}' for ${r.agent} (${new Date(modified).toISOString()}); stamp the hand-off at or after its last write.`);
    }
    if (problems.length) stop(1, "invalid payload: " + problems.join(" "));
    const reviewRecords = records.filter((r) => REVIEW_ROLES.includes(r.resolvedRole) && r.modified);
    if (reviewRecords.length && !opts.replay) {
      const reviewTime = Math.max(...reviewRecords.map((r) => r.modified));
      for (const r of records.filter((x) => !REVIEW_ROLES.includes(x.resolvedRole) && x.modified)) {
        if (r.modified > reviewTime + 2000) stop(1, `owner deliverable ${r.deliverablePath} changed after the closing review; re-dispatch the review on the final files before the hand-off. Editing the payload does not clear this; re-dispatch the review, then rerun.`);
      }
    }

    // Plans.
    const consumptionText = readTextFile(p("consumption.md"));
    const markers = [/^##\s+Attribution\s*$/m, /^##\s+Usage & Cost\s*$/m, /^###\s+Derivation\s*$/m].filter((re) => re.test(consumptionText || "")).length;
    if (markers > 0 && markers < 3) stop(2, "consumption.md has some but not all of its ledger headings (Attribution, Usage & Cost, Derivation); the Squad Scribe repairs it. Nothing was written.");
    const reseedLedger = markers === 0;
    const block = (map, orch) => [
      orch ? "#### Consumption — Orchestration" : "#### Consumption", "", `${FENCE}json`, "{",
      ...CONSUMPTION_ORDER.map((k, i) => `  "${k}": ${CONSUMPTION_NUMBER_KEYS.includes(k) ? String(map[k]) : JSON.stringify(String(map[k]))}${i < CONSUMPTION_ORDER.length - 1 ? "," : ""}`),
      "}", FENCE,
    ];
    const plans = records.map((r) => {
      const heading = `${timestamp} ${r.title}`;
      const lines = [`### ${heading}`, "", `* Turn: ${turn}`, `* Request: ${r.request}`, `* Deliverable: \`${r.deliverablePath}\`${r.deliverableSize ? ` (${r.deliverableSize})` : ""}`, `* Outcome: ${r.outcome}`];
      if (r.memberName) lines.push(`* Member Name: ${r.memberName}`);
      if (r.selectionCue) lines.push(`* Selection Cue: ${r.selectionCue}`);
      if (r.skillMode) lines.push(`* Skill-Mode: ${r.skillMode}`);
      lines.push("", ...block(r.consumption, false));
      return { agent: r.agent, heading, lines };
    });
    let decisionHeading = null, decisionLines = null;
    if (decision) {
      decisionHeading = `${timestamp} ${decision.title}`;
      decisionLines = [`## ${decisionHeading}`, "", `* Turn: ${turn}`];
      if (route) decisionLines.push(`* Route: ${route}`);
      if (decision.rationale.includes("\n")) decisionLines.push("* Rationale:", "", ...decision.rationale.split("\n"));
      else decisionLines.push(`* Rationale: ${decision.rationale}`);
      if (decision.adr) decisionLines.push("", "* ADR: architecturally significant; the coordinator captures it via the `adr-author` skill and references it here.");
    }
    const deliverableList = [];
    if (decision) deliverableList.push("`decisions.md`");
    deliverableList.push("`state.json`", "`consumption.md`");
    for (const a of [...new Set(plans.map((x) => x.agent))]) deliverableList.push("`history/" + a + ".md`");
    const orchHeading = `${timestamp} Coordinator hand-off, turn ${turn}`;
    const orchLines = [`### ${orchHeading}`, "", `* Turn: ${turn}`,
      `* Request: ${orchestration.request || "Coordinator hand-off recorded deterministically through scripts/Write-SquadHandoff.ps1."}`,
      `* Deliverable: ${deliverableList.join(", ")}`,
      `* Outcome: ${orchestration.outcome || `Recorded ${plans.length} dispatch entr${plans.length === 1 ? "y" : "ies"} and advanced state.`}`,
      "", ...block(orchestration.consumption, true)];
    const targets = new Map();
    for (const pl of plans) { if (!targets.has(pl.agent)) targets.set(pl.agent, []); targets.get(pl.agent).push(pl); }
    if (!targets.has(SCRIBE_AGENT)) targets.set(SCRIBE_AGENT, []);
    targets.get(SCRIBE_AGENT).push({ agent: SCRIBE_AGENT, heading: orchHeading, lines: orchLines });
    const expectedCounts = {};
    const historyDir = p("history");
    const lastStamp = (text, prefix, where) => {
      if (text === null) return null;
      const found = [...text.matchAll(new RegExp(`^${prefix}[ \\t]+(\\d{4}-\\d{2}-\\d{2}T\\S+)`, "gm"))];
      for (let i = found.length - 1; i >= 0; i--) {
        const t = parseStamp(found[i][1]);
        if (t) { if (isFuture(t.ms, found[i][1], where)) continue; return t.ms; }
      }
      return null;
    };
    const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    for (const [agent, list] of targets) {
      const existing = readTextFile(path.join(historyDir, `${agent}.md`));
      expectedCounts[agent] = (existing ? historyEntryCount(existing) : 0) + list.length;
      const last = lastStamp(existing, "###", `history/${agent}.md`);
      if (last !== null && payloadTime < last) stop(1, `payload.timestamp ${timestamp} precedes the last entry in history/${agent}.md (${new Date(last).toISOString()}); entries stay in chronological order.`);
      for (const pl of list) if (existing && new RegExp(`^###[ \\t]+${escapeRe(pl.heading)}[ \\t]*\\r?$`, "m").test(existing)) stop(1, `history/${agent}.md already holds '### ${pl.heading}'; a replayed payload writes nothing.`);
    }
    if (decisionHeading) {
      const existing = readTextFile(p("decisions.md"));
      const last = lastStamp(existing, "##", "decisions.md");
      if (last !== null && payloadTime < last) stop(1, `payload.timestamp ${timestamp} precedes the last entry in decisions.md (${new Date(last).toISOString()}); entries stay in chronological order.`);
      if (new RegExp(`^## ${escapeRe(decisionHeading)}[ \\t]*\\r?$`, "m").test(existing)) stop(1, `decisions.md already holds '## ${decisionHeading}'; a replayed payload writes nothing.`);
    }

    // Rate table before any append, so a refusal writes nothing.
    const tx = new Transaction();
    const written = [];
    const ratesCheck = ratesRun(indexes, squadRoot, { mode: "check" });
    if (ratesCheck.code !== 0) {
      tx.register(p("consumption-rates.md"));
      const seed = ratesRun(indexes, squadRoot, { mode: "seed", write: (pp, d) => tx.write(pp, d) });
      if (seed.code !== 0) {
        const failed = tx.restore();
        stop(4, `the rate table needs an operator decision (never -DropMalformedRows from here): ${seed.lines.join(" ")}${failed.length ? ` RESTORE FAILED: ${failed.join("; ")}` : ""}`);
      }
      written.push("WROTE consumption-rates.md (reseeded from the template)");
    }
    const historyHeader = (agent) => ["---", 'description: "Append-only dispatch history for a single squad agent"', "---", "", `# History: ${agent}`, "",
      "Each entry records a request this agent handled, the findings or outcome it returned, and the turn it was dispatched on. Entries are appended in chronological order and never edited.", "",
      "<!-- Append each new dispatch entry at the end of this file, after the last entry. -->"];
    const append = (file, entryLines, headerLines) => {
      if (fs.existsSync(file)) {
        const original = fs.readFileSync(file);
        const nl = newlineOf(original.toString("utf8"));
        let addition = original.length && original[original.length - 1] !== 10 ? nl : "";
        addition += nl + entryLines.join(nl) + nl;
        tx.write(file, Buffer.concat([original, Buffer.from(addition, "utf8")]));
        return;
      }
      tx.write(file, Buffer.from(headerLines.join("\n") + "\n\n" + entryLines.join("\n") + "\n", "utf8"));
    };
    let ledgerOnly = null;
    try {
      if (!fs.existsSync(historyDir)) { tx.register(historyDir); fs.mkdirSync(historyDir, { recursive: true }); }
      for (const [agent, list] of targets) {
        for (const pl of list) append(path.join(historyDir, `${agent}.md`), pl.lines, historyHeader(agent));
        written.push(`WROTE history/${agent}.md (+${list.length} entr${list.length === 1 ? "y" : "ies"})`);
      }
      if (decisionLines) { append(p("decisions.md"), decisionLines, []); written.push("WROTE decisions.md (+1 decision)"); }
      state.updated = timestamp;
      state.turn = HAS_RAW_JSON ? JSON.rawJSON(String(turn)) : turn;
      state.mode = mode;
      state.activeRoles = [...stateAdvance.activeRoles];
      const open = [];
      for (const item of state.openEscalations) {
        const t = nodeString(item);
        if (t !== null && stateAdvance.resolved.includes(t)) continue;
        open.push(item);
      }
      for (const item of stateAdvance.raised) if (!open.some((x) => nodeString(x) === item)) open.push(item);
      state.openEscalations = open;
      if (stateAdvance.sessionModel) run.sessionModel = stateAdvance.sessionModel;
      if (stateAdvance.overrides) run.modelOverrides = stateAdvance.overrides;
      const nl = newlineOf(stateText);
      let newState = JSON.stringify(state, null, 2).replace(/\r\n/g, "\n").split("\n").join(nl);
      if (stateText.endsWith("\n")) newState += nl;
      let out = Buffer.from(newState, "utf8");
      if (stateHasBom) out = Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), out]);
      tx.write(p("state.json"), out);
      written.push("WROTE state.json (turn, updated, mode, activeRoles, openEscalations)");
      if (reseedLedger) {
        const tmpl = refText(indexes, "consumption.md");
        const m = /````markdown\r?\n([\s\S]*?)\r?\n````/.exec(tmpl);
        if (!m) throw new Error("consumption.md lacks the ledger sections and the consumption.md template block could not be read.");
        tx.write(p("consumption.md"), Buffer.from(m[1].split("<run-id>").join(runId).replace(/\r\n/g, "\n") + "\n", "utf8"));
        written.push("RESEEDED consumption.md from the references/consumption.md template (it lacked the ledger sections)");
      }
      const ledger = measureLedger(indexes, squadRoot, { mode: "write", tx });
      for (const w of ledger.warnings) if (!warnings.includes(w)) warnings.push(w);
      written.push(`WROTE consumption.md (${ledger.out[ledger.out.length - 1]})`);
      if (ledger.out.some((l) => /APPENDED Cost Comparison/.test(l))) written.push("APPENDED Cost Comparison section to consumption.md");
      const lb = fs.readFileSync(p("consumption.md"));
      const lbom = lb.length >= 3 && lb[0] === 0xef && lb[1] === 0xbb && lb[2] === 0xbf;
      const ltext = lb.toString("utf8").replace(/^\uFEFF/, "").replace(/^# Squad Consumption Ledger \(Run: [^)\r\n]*\)/m, `# Squad Consumption Ledger (Run: ${runId})`);
      let lout = Buffer.from(ltext, "utf8");
      if (lbom) lout = Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), lout]);
      tx.write(p("consumption.md"), lout);
      const check = measureLedger(indexes, squadRoot, { mode: "check", expected: expectedCounts });
      if (check.code !== 0) {
        if (check.failureClass !== "ledger-only") throw new Error(`Measure-SquadLedger -Check failed (failure class: ${check.failureClass || "none reported"}): ${check.out.join(" ")}`);
        ledgerOnly = `WARN ledger-only: ${check.mismatches.slice(0, 3).join(" | ")} (writes kept; the next Measure-SquadLedger -Write re-derives consumption.md from history)`;
      }
      for (const w of check.warnings) if (!warnings.includes(w)) warnings.push(w);
    } catch (e) {
      const failed = tx.restore();
      throw new WriterExit(e instanceof WriterExit && e.code === 2 ? 2 : 3, `write failed: ${e.message}${failed.length ? ` RESTORE FAILED: ${failed.join("; ")}` : " Every changed file was restored to its original bytes."}`);
    }
    if (opts.journal) opts.journal({ kind: "handoff", payload: payloadText });
    return { receipt: { status: "written", turn, dispatchEntries: plans.length, historyCounts: expectedCounts, ledgerCheck: ledgerOnly ? "ledger-only" : "PASS" }, warnings, ledgerOnly, written };
  });
}
/** Write-SquadHandoff single-dispatch parameter set: build the same payload. */
export function singleDispatchPayload(args) {
  for (const k of ["run-id", "agent", "request", "deliverable", "outcome"]) if (!args[k] || args[k] === true) throw new WriterExit(1, `single-dispatch mode needs --${k}`);
  const record = { agent: String(args.agent), request: String(args.request), deliverable: String(args.deliverable), outcome: String(args.outcome) };
  for (const [flag, key] of [["member-name", "memberName"], ["selection-cue", "selectionCue"], ["passed-model", "passedModel"]]) if (args[flag] && args[flag] !== true) record[key] = String(args[flag]);
  const payload = { runId: String(args["run-id"]), historyRecords: [record], stateAdvance: { activeRoles: [String(args.agent)] } };
  if (args.mode && args.mode !== true) payload.mode = String(args.mode);
  for (const [flag, target] of [["consumption-path", "record"], ["orchestration-consumption-path", "orchestration"]]) {
    if (!args[flag] || args[flag] === true) continue;
    let usage;
    try { usage = JSON.parse(fs.readFileSync(String(args[flag]), "utf8")); } catch (e) { throw new WriterExit(1, `${flag} cannot be read as JSON: ${e.message}`); }
    if (!usage || typeof usage !== "object" || Array.isArray(usage)) throw new WriterExit(1, `${flag} must contain a consumption object; supplied usage cannot fall back to estimates.`);
    if (target === "record") record.consumption = usage; else payload.orchestration = { consumption: usage };
  }
  return JSON.stringify(payload, null, 2);
}

// ---------------------------------------------------------------- verdict

/** Write-SquadVerdict.ps1: append one Council, Intake Readiness or Discovery Verdict. */
export function writeVerdict(indexes, squadRootArg, payloadText, opts = {}) {
  const now = opts.now ?? Date.now();
  const problems = [];
  const needsScribe = [];
  const stop = (code, msg) => { throw new WriterExit(code, msg); };
  let payload;
  try { payload = parseJsonRaw(payloadText); } catch (e) { stop(1, `payload is not valid JSON: ${e.message}`); }
  if (kindOf(payload) !== "Object") stop(1, "payload must be a JSON object.");
  let squadRoot = path.resolve(squadRootArg);
  if (!fs.existsSync(squadRoot) || !fs.statSync(squadRoot).isDirectory()) stop(2, `missing squad root ${squadRoot}.`);
  squadRoot = fs.realpathSync(squadRoot);
  const decisionsPath = path.join(squadRoot, "decisions.md");
  for (const req of ["team.md", "state.json", "decisions.md"]) if (!fs.existsSync(path.join(squadRoot, req))) stop(2, `missing ${req} under ${squadRoot}; initialize or repair the squad before recording a verdict.`);
  if (fs.existsSync(path.join(squadRoot, "federation.md"))) stop(2, "federation meta-roots do not hold Council, Intake, or Discovery Verdicts; target the selected members/<name> squad root.");
  return withRootLock(squadRoot, opts.lockTimeout ?? 120, () => {
    const keys = (node, required, optional, where) => {
      if (kindOf(node) !== "Object") { problems.push(`${where} must be a JSON object.`); return false; }
      const present = Object.keys(node);
      for (const k of required) if (!present.includes(k)) problems.push(`${where} is missing '${k}'.`);
      for (const k of present) if (!required.includes(k) && !optional.includes(k)) problems.push(`${where} has unknown key '${k}'; the key set is closed.`);
      return true;
    };
    const line = (node, key, where, { optional = false, allowEmpty = false } = {}) => {
      const v = node[key];
      if (v === undefined || v === null) { if (!optional) problems.push(`${where}.${key} is required.`); return null; }
      let t = nodeString(v);
      if (t === null) { problems.push(`${where}.${key} must be a string.`); return null; }
      t = t.trim();
      if (!allowEmpty && !t) { problems.push(`${where}.${key} must be a non-empty string.`); return null; }
      if (/[\r\n]/.test(t) || CONTROL_PATTERN.test(t)) { problems.push(`${where}.${key} must be a single line without control characters.`); return null; }
      if (SECRET_PATTERN.test(t)) needsScribe.push(`${where}.${key} looks like it carries a secret.`);
      return t;
    };
    const array = (node, key, where) => {
      const v = node[key];
      if (v === undefined || v === null) { problems.push(`${where}.${key} is required.`); return []; }
      if (kindOf(v) !== "Array") { problems.push(`${where}.${key} must be an array of strings.`); return []; }
      const items = [];
      v.forEach((item, i) => {
        const t = nodeString(item);
        if (t === null || !t.trim() || /[\r\n]/.test(t) || CONTROL_PATTERN.test(t)) problems.push(`${where}.${key}[${i}] must be a non-empty single-line string.`);
        else {
          if (SECRET_PATTERN.test(t.trim())) needsScribe.push(`${where}.${key}[${i}] looks like it carries a secret.`);
          items.push(t.trim());
        }
      });
      return items;
    };
    const unique = (items, where) => { const seen = new Set(); for (const i of items) { if (seen.has(i)) problems.push(`${where} contains duplicate '${i}'.`); seen.add(i); } };
    const cell = (v) => String(v).replace(/\\/g, "\\\\").replace(/\|/g, "\\|");
    const joinCells = (items) => (items.length ? cell(items.join("; ")) : "none");
    const kind = line(payload, "kind", "payload");
    const topicId = line(payload, "topicId", "payload");
    const topic = line(payload, "topic", "payload");
    if (!["council", "intake", "discovery"].includes(kind)) problems.push("payload.kind must be council, intake, or discovery.");
    if (topicId && !/^[a-z0-9][a-z0-9-]*$/.test(topicId)) problems.push("payload.topicId must be lower-kebab-case.");
    let timestamp = roundTripStamp(now, 0);
    if (payload.timestamp !== undefined && payload.timestamp !== null) {
      const t = line(payload, "timestamp", "payload");
      const parsed = t ? parseStamp(t) : null;
      if (t && !parsed) problems.push("payload.timestamp must be ISO 8601.");
      else if (parsed) timestamp = roundTripStamp(parsed.ms, 0);
    }
    const lines = [];
    let label = "";
    let heading = "";
    if (kind === "council") {
      keys(payload, ["kind", "topicId", "topic", "proposalRef", "membersDispatched", "membersNotProposed", "findings"], ["timestamp"], "payload");
      const proposalRef = line(payload, "proposalRef", "payload");
      const members = array(payload, "membersDispatched", "payload");
      unique(members, "payload.membersDispatched");
      for (const r of members) if (!/^[a-z][a-z0-9-]*$/.test(r)) problems.push(`Council member '${r}' must be a lower-kebab-case role id.`);
      const omitted = [];
      if (kindOf(payload.membersNotProposed) !== "Array") problems.push("payload.membersNotProposed must be an array.");
      else payload.membersNotProposed.forEach((item, i) => {
        const where = `payload.membersNotProposed[${i}]`;
        if (keys(item, ["role", "reason"], [], where)) {
          const role = line(item, "role", where);
          const reason = line(item, "reason", where);
          if (role && !/^[a-z][a-z0-9-]*$/.test(role)) problems.push(`${where}.role must be lower-kebab-case.`);
          if (role && reason) omitted.push({ role, reason });
        }
      });
      unique(omitted.map((o) => o.role), "payload.membersNotProposed roles");
      for (const o of omitted) if (members.includes(o.role)) problems.push(`Council role '${o.role}' cannot be both dispatched and not proposed.`);
      const findings = [];
      if (kindOf(payload.findings) !== "Array") problems.push("payload.findings must be a non-empty array.");
      else payload.findings.forEach((item, i) => {
        const where = `payload.findings[${i}]`;
        if (keys(item, ["role", "verdict", "risk", "blockingIssues", "conditions", "suggestedFollowUps"], [], where)) {
          const role = line(item, "role", where);
          const verdict = line(item, "verdict", where);
          let risk = line(item, "risk", where);
          const rm = risk ? /^Risk:\s*(Low|Medium|High)$/i.exec(risk) : null;
          if (rm) risk = rm[1];
          const blocking = array(item, "blockingIssues", where);
          const conditions = array(item, "conditions", where);
          const followUps = array(item, "suggestedFollowUps", where);
          if (!["Approve", "Conditional", "Concern", "Block"].some((v) => ci(v) === ci(verdict))) problems.push(`${where}.verdict is invalid.`);
          if (!["Low", "Medium", "High"].some((v) => ci(v) === ci(risk))) problems.push(`${where}.risk must be Low, Medium, or High.`);
          if (role) findings.push({ role, verdict, risk, blocking, conditions, followUps });
        }
      });
      if (!findings.length) problems.push("payload.findings must contain at least one council finding.");
      unique(findings.map((f) => f.role), "payload.findings roles");
      if (members.join("\n") !== findings.map((f) => f.role).join("\n")) problems.push("payload.membersDispatched must match payload.findings roles in the same order.");
      const collect = (pick) => { const out = []; const seen = new Set(); for (const f of findings) for (const it of pick(f)) { const v = `(${f.role}) ${it}`; if (!seen.has(v)) { seen.add(v); out.push(v); } } return out; };
      const blockingAll = collect((f) => f.blocking);
      const conditionsAll = collect((f) => f.conditions);
      const followAll = collect((f) => f.followUps);
      const stopLabel = findings.some((f) => ci(f.verdict) === "block" || ci(f.risk) === "high" || f.blocking.length);
      const conditional = findings.some((f) => ci(f.verdict) === "conditional" || f.conditions.length);
      label = stopLabel ? "Stop" : conditional ? "Go-With-Conditions" : "Go";
      heading = `Council Verdict ${timestamp} ${topicId}`;
      lines.push(`## ${heading}`, "", `* Topic: ${topic}`, `* Proposal Ref: ${proposalRef}`, `* Council Members Dispatched: ${members.join(", ")}`,
        `* Council Members Not Proposed: ${omitted.length ? omitted.map((o) => `${o.role} — ${o.reason}`).join("; ") : "none"}`, `* Verdict: ${label}`,
        "", "### Findings by Role", "", "| Role | Verdict | Risk | Blocking Issues | Conditions | Suggested Follow-ups |", "|------|---------|------|-----------------|------------|----------------------|");
      for (const f of findings) lines.push(`| ${cell(f.role)} | ${cell(f.verdict)} | Risk: ${f.risk} | ${joinCells(f.blocking)} | ${joinCells(f.conditions)} | ${joinCells(f.followUps)} |`);
      lines.push("", "### Synthesis", "", `* Blocking Issues: ${blockingAll.length ? blockingAll.join("; ") : "none"}`, `* Conditions: ${conditionsAll.length ? conditionsAll.join("; ") : "none"}`,
        `* Suggested Follow-ups: ${followAll.length ? followAll.join("; ") : "none"}`, "", "### Implementation Gate", "",
        `* Permits Implementation Dispatch: ${label === "Stop" ? "no (Stop)" : `yes (${label})`}`, `* Conditions Outstanding: ${conditionsAll.length}`);
    } else if (kind === "intake") {
      keys(payload, ["kind", "topicId", "topic", "inputsReviewed", "validatorDispatched", "verdict", "remediationCycles", "findings", "clarifyingQuestions", "recordedAssumptions"], ["timestamp"], "payload");
      const inputs = array(payload, "inputsReviewed", "payload");
      if (!inputs.length) problems.push("payload.inputsReviewed must contain at least one input.");
      unique(inputs, "payload.inputsReviewed");
      const validator = line(payload, "validatorDispatched", "payload");
      label = line(payload, "verdict", "payload");
      if (!["Ready", "Ready-With-Gaps", "Not-Ready"].some((v) => ci(v) === ci(label))) problems.push("payload.verdict must be Ready, Ready-With-Gaps, or Not-Ready.");
      const cycles = nodeInt(payload.remediationCycles);
      if (cycles === null || cycles < 0 || cycles > 2) problems.push("payload.remediationCycles must be 0, 1, or 2.");
      const questions = array(payload, "clarifyingQuestions", "payload");
      const assumptions = array(payload, "recordedAssumptions", "payload");
      const dims = ["Completeness", "Clarity", "Testability", "Consistency", "Scope Boundaries"];
      const byDim = new Map();
      if (kindOf(payload.findings) !== "Array") problems.push("payload.findings must be an array.");
      else payload.findings.forEach((item, i) => {
        const where = `payload.findings[${i}]`;
        if (keys(item, ["dimension", "result", "blockingGaps", "nonBlockingGaps"], [], where)) {
          const dim = line(item, "dimension", where);
          const result = line(item, "result", where);
          const blocking = array(item, "blockingGaps", where);
          const nonBlocking = array(item, "nonBlockingGaps", where);
          const canon = dims.find((d) => ci(d) === ci(dim));
          if (!canon) problems.push(`${where}.dimension is invalid.`);
          else if (byDim.has(canon)) problems.push(`payload.findings repeats '${dim}'.`);
          else byDim.set(canon, { result, blocking, nonBlocking });
          if (!["pass", "fail"].some((v) => ci(v) === ci(result))) problems.push(`${where}.result must be pass or fail.`);
        }
      });
      for (const d of dims) if (!byDim.has(d)) problems.push(`payload.findings is missing '${d}'.`);
      let blockingCount = 0, nonBlockingCount = 0;
      for (const f of byDim.values()) { blockingCount += f.blocking.length; nonBlockingCount += f.nonBlocking.length; }
      if (ci(label) === "not-ready" && blockingCount === 0) problems.push("Not-Ready requires at least one blocking gap.");
      if (ci(label) !== "not-ready" && blockingCount > 0) problems.push(`${label} cannot carry blocking gaps.`);
      if (ci(label) === "ready-with-gaps" && nonBlockingCount === 0) problems.push("Ready-With-Gaps requires at least one non-blocking gap.");
      if (ci(label) === "ready" && nonBlockingCount > 0) problems.push("Ready cannot carry non-blocking gaps; use Ready-With-Gaps.");
      if (ci(label) === "ready" && questions.length) problems.push("Ready must have no clarifying questions.");
      heading = `Intake Readiness Verdict ${timestamp} ${topicId}`;
      lines.push(`## ${heading}`, "", `* Topic: ${topic}`, `* Inputs Reviewed: ${inputs.join(", ")}`, `* Validator Dispatched: ${validator}`, `* Verdict: ${label}`, `* Remediation Cycles: ${cycles}`,
        "", "### Findings", "", "| Dimension | Result | Blocking Gaps | Non-Blocking Gaps |", "|-----------|--------|---------------|-------------------|");
      for (const d of dims) { const f = byDim.get(d); if (f) lines.push(`| ${d} | ${f.result} | ${joinCells(f.blocking)} | ${joinCells(f.nonBlocking)} |`); }
      lines.push("", "### Clarifying Questions", "", ...questions.map((q) => `* ${q}`), "", "### Recorded Assumptions", "", ...assumptions.map((a) => `* ${a}`),
        "", "### Intake Gate", "", `* Permits Downstream Dispatch: ${ci(label) === "not-ready" ? "no (Not-Ready)" : `yes (${label})`}`, `* Blocking Gaps Outstanding: ${blockingCount}`);
    } else if (kind === "discovery") {
      keys(payload, ["kind", "topicId", "topic", "optIn", "depth", "rolesDispatched", "brief", "handoff", "framing", "options", "objections", "riskiestAssumption", "openQuestions"], ["timestamp"], "payload");
      const optIn = line(payload, "optIn", "payload");
      const depth = line(payload, "depth", "payload");
      if (!["offer-accepted", "explicit-input", "offer-declined"].some((v) => ci(v) === ci(optIn))) problems.push("payload.optIn is invalid.");
      if (!["quick", "standard", "deep", "skip"].some((v) => ci(v) === ci(depth))) problems.push("payload.depth is invalid.");
      const roles = array(payload, "rolesDispatched", "payload");
      unique(roles, "payload.rolesDispatched");
      const brief = line(payload, "brief", "payload");
      const handoff = line(payload, "handoff", "payload");
      let problem = null, success = null;
      if (keys(payload.framing, ["problem", "successMeasure"], [], "payload.framing")) {
        problem = line(payload.framing, "problem", "payload.framing", { allowEmpty: true });
        success = line(payload.framing, "successMeasure", "payload.framing", { allowEmpty: true });
      }
      const options = [];
      if (kindOf(payload.options) !== "Array") problems.push("payload.options must be an array.");
      else payload.options.forEach((item, i) => {
        const where = `payload.options[${i}]`;
        if (keys(item, ["option", "outcome", "reason"], [], where)) {
          const option = line(item, "option", where);
          const outcome = line(item, "outcome", where);
          const reason = line(item, "reason", where);
          if (!["chosen", "discarded"].some((v) => ci(v) === ci(outcome))) problems.push(`${where}.outcome must be chosen or discarded.`);
          if (option && reason) options.push({ option, outcome, reason });
        }
      });
      const objections = array(payload, "objections", "payload");
      const riskiest = line(payload, "riskiestAssumption", "payload", { allowEmpty: true });
      const questions = array(payload, "openQuestions", "payload");
      const abandoned = ci(handoff) === "abandoned";
      if (ci(depth) === "skip") {
        if (roles.length || ci(brief) !== "none" || problem || success || options.length || objections.length || riskiest || questions.length) problems.push("Depth skip requires no roles, Brief none, and empty body sections.");
        if (!["offer-declined", "explicit-input"].some((v) => ci(v) === ci(optIn))) problems.push("Depth skip requires optIn offer-declined or explicit-input.");
      } else if (!abandoned) {
        if (!roles.length) problems.push("A non-skip Discovery Verdict requires at least one dispatched role.");
        if (ci(brief) === "none") problems.push("A non-skip Discovery Verdict requires a brief path.");
        if (!problem || !success) problems.push("A non-skip Discovery Verdict requires both framing fields.");
        if (!options.length || !options.some((o) => ci(o.outcome) === "chosen")) problems.push("A non-skip Discovery Verdict requires at least one option and one chosen direction.");
      }
      if (ci(depth) !== "deep" && (objections.length || riskiest)) problems.push("Objections and riskiestAssumption are populated only for depth deep.");
      label = depth;
      heading = `Discovery Verdict ${timestamp} ${topicId}`;
      lines.push(`## ${heading}`, "", `* Topic: ${topic}`, `* Opt-In: ${optIn}`, `* Depth: ${depth}`, `* Roles Dispatched: ${roles.length ? roles.join(", ") : "none"}`, `* Brief: ${brief}`, `* Handoff: ${handoff}`,
        "", "### Framing", "", `* Problem: ${problem ?? ""}`, `* Success Measure: ${success ?? ""}`, "", "### Options Considered", "", "| Option | Outcome | Reason |", "|--------|---------|--------|",
        ...options.map((o) => `| ${cell(o.option)} | ${o.outcome} | ${cell(o.reason)} |`), "", "### Objections", "", ...objections.map((o) => `* ${o}`),
        "", "### Riskiest Assumption", "", ...(riskiest ? [`* ${riskiest}`] : []), "", "### Open Questions", "", ...questions.map((q) => `* ${q}`), "", "### Discovery Gate");
    }
    if (problems.length) stop(1, "invalid payload: " + problems.join(" "));
    if (needsScribe.length) stop(2, [...new Set(needsScribe)].join(" "));
    const payloadTime = parseStamp(timestamp).ms;
    const originalBytes = fs.readFileSync(decisionsPath);
    const hasBom = originalBytes.length >= 3 && originalBytes[0] === 0xef && originalBytes[1] === 0xbb && originalBytes[2] === 0xbf;
    const existing = originalBytes.toString("utf8").replace(/^\uFEFF/, "");
    let lastTs = -Infinity;
    for (const m of existing.matchAll(/^## [^\r\n]*?(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2}))/gm)) {
      const t = parseStamp(m[1]);
      if (t && t.ms > lastTs) lastTs = t.ms;
    }
    if (lastTs > -Infinity && payloadTime < lastTs) stop(1, `payload.timestamp ${timestamp} precedes the latest decisions.md verdict/decision timestamp ${roundTripStamp(lastTs, 0)}; entries stay chronological.`);
    const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    if (new RegExp(`^## ${escapeRe(heading)}[ \\t]*\\r?$`, "m").test(existing)) stop(1, `decisions.md already holds '## ${heading}'; a replayed payload writes nothing.`);
    const nl = existing.includes("\r\n") ? "\r\n" : "\n";
    const entry = lines.join("\n").split("\n").join(nl);
    const sep = !existing ? "" : existing.endsWith(nl + nl) ? "" : existing.endsWith(nl) ? nl : nl + nl;
    const newText = existing + sep + entry + nl;
    if (!fs.readFileSync(decisionsPath).equals(originalBytes)) stop(3, "collision: decisions.md changed while the verdict was being prepared; nothing was written.");
    try {
      writeAtomic(decisionsPath, hasBom ? Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from(newText, "utf8")]) : Buffer.from(newText, "utf8"));
      const after = readTextFile(decisionsPath);
      if (!new RegExp(`^## ${escapeRe(heading)}[ \\t]*\\r?$`, "m").test(after)) throw new Error("verdict heading read-back failed.");
    } catch (e) {
      let detail = e.message;
      try { fs.writeFileSync(decisionsPath, originalBytes); detail += " decisions.md restored."; } catch (e2) { detail += ` decisions.md could not be restored: ${e2.message}`; }
      stop(3, `write failed: ${detail}`);
    }
    const norm = squadRoot.split(path.sep).join("/").replace(/\/+$/, "");
    const at = norm.toLowerCase().indexOf("/.copilot-tracking/");
    const decisionPath = at >= 0 ? norm.slice(at + 1) + "/decisions.md" : "decisions.md";
    const anchor = heading.toLowerCase().replace(/[^\p{L}\p{Nd}_ -]/gu, "").replace(/ +/g, "-");
    if (opts.journal) opts.journal({ kind: "verdict", payload: payloadText });
    return { status: "written", kind, label, topicId, path: decisionPath, decisionRef: `${decisionPath}#${anchor}`, timestamp };
  });
}

// ------------------------------------------------------------ squad store
//
// Where a squad lives between Copilot Code sessions. The session workspace is
// temporary, so the project (or just its squad folders) travels as one deterministic
// archive: kept in output/ (kind "local"), or in a OneDrive or SharePoint folder that
// the agent reads and writes with the host's file tools. This helper never touches the
// network; it prepares archives, records what was synced, and merges a concurrent
// remote update by replaying this session's writer payloads on top of it.

const STORE_FILE = ".copilot-tracking/hve-squad-store.json";
const SYNC_DIR = ".copilot-tracking/.hve-squad-sync";
const STORE_KINDS = ["local", "onedrive", "sharepoint"];
const SKIP_DIRS = new Set([".git", "node_modules", ".venv", "__pycache__"]);

function storePaths(project) {
  return {
    config: path.join(project, ...STORE_FILE.split("/")),
    sync: path.join(project, ...SYNC_DIR.split("/")),
    session: path.join(project, ...SYNC_DIR.split("/"), "session.json"),
    base: path.join(project, ...SYNC_DIR.split("/"), "base.zip"),
    pending: path.join(project, ...SYNC_DIR.split("/"), "pending"),
  };
}
export function readStore(project) {
  const p = storePaths(project).config;
  if (!fs.existsSync(p)) return null;
  return JSON.parse(fs.readFileSync(p, "utf8"));
}
function readSession(project) {
  const p = storePaths(project).session;
  return fs.existsSync(p) ? JSON.parse(fs.readFileSync(p, "utf8")) : {};
}
function writeSession(project, data) {
  const sp = storePaths(project);
  fs.mkdirSync(sp.sync, { recursive: true });
  writeAtomic(sp.session, Buffer.from(JSON.stringify(data, null, 2) + "\n", "utf8"));
}
/** Files an archive of this project carries, relative and sorted. */
function scopeFiles(project, scope) {
  const files = [];
  const walk = (dir, rel) => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isSymbolicLink()) continue;
      if (e.isDirectory()) {
        if (SKIP_DIRS.has(e.name) || r === SYNC_DIR) continue;
        walk(path.join(dir, e.name), r);
      } else if (e.isFile()) files.push(r);
    }
  };
  if (scope === "squad") {
    for (const top of [".copilot-tracking", "docs", "outputs"]) if (fs.existsSync(path.join(project, top))) walk(path.join(project, top), top);
  } else walk(project, "");
  return files.sort();
}
function packEntries(project, scope) {
  return scopeFiles(project, scope).map((r) => ({ name: r, data: fs.readFileSync(path.join(project, ...r.split("/"))) }));
}
function entriesMap(entries) { return new Map(entries.map((e) => [e.name, e.data])); }
function journalAppend(project, kind, payloadText) {
  const store = readStore(project);
  if (!store || store.kind === "local") return null;
  const dir = storePaths(project).pending;
  fs.mkdirSync(dir, { recursive: true });
  const seq = fs.readdirSync(dir).filter((n) => /^\d{4}-/.test(n)).length + 1;
  const file = path.join(dir, `${String(seq).padStart(4, "0")}-${kind}.json`);
  fs.writeFileSync(file, JSON.stringify({ kind, recordedAt: new Date().toISOString(), payload: payloadText }, null, 2) + "\n");
  return file;
}
function pendingEntries(project) {
  const dir = storePaths(project).pending;
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir).filter((n) => /^\d{4}-.*\.json$/.test(n)).sort().map((n) => ({ file: n, ...JSON.parse(fs.readFileSync(path.join(dir, n), "utf8")) }));
}
function projectFor(args) {
  if (!args.root || args.root === true) throw new WriterExit(64, "--root <project folder> is required");
  return path.resolve(String(args.root));
}
function slugOf(project) { return path.basename(project).toLowerCase().replace(/[^a-z0-9-]+/g, "-").replace(/^-+|-+$/g, "") || "squad"; }

function storeSet(args) {
  const project = projectFor(args);
  const kind = String(args.kind || "");
  if (!STORE_KINDS.includes(kind)) throw new WriterExit(1, `--kind must be one of ${STORE_KINDS.join(", ")}`);
  const existing = readStore(project) || {};
  const scope = args.scope && args.scope !== true ? String(args.scope) : existing.scope || (fs.existsSync(path.join(project, ".git")) ? "squad" : "project");
  if (!["project", "squad"].includes(scope)) throw new WriterExit(1, "--scope must be project or squad");
  const access = args.access && args.access !== true ? String(args.access) : existing.access || "write";
  if (!["write", "read"].includes(access)) throw new WriterExit(1, "--access must be write or read");
  const remote = { ...(kind === existing.kind ? existing.remote || {} : {}) };
  for (const [flag, key] of [["drive-id", "driveId"], ["folder-id", "folderId"], ["folder-path", "folderPath"], ["folder-url", "folderUrl"], ["file-name", "fileName"], ["item-id", "itemId"], ["web-url", "webUrl"], ["site-id", "siteId"], ["site-name", "siteName"], ["library", "library"]]) {
    if (args[flag] && args[flag] !== true) remote[key] = String(args[flag]);
  }
  if (kind !== "local") {
    remote.fileName = remote.fileName || `hve-squad-project-${slugOf(project)}.zip`;
    if (!/^[^\\/:*?"<>|]+\.zip$/.test(remote.fileName)) throw new WriterExit(1, "--file-name must be a plain .zip file name");
    if (!remote.driveId && !remote.folderUrl && !remote.webUrl) throw new WriterExit(1, "a onedrive or sharepoint store needs --folder-url (durable) or --drive-id with --folder-id (this session)");
    for (const k of ["folderUrl", "webUrl"]) if (remote[k] && !/^https:\/\/[A-Za-z0-9.-]+\.sharepoint\.(com|us|de|cn)\//.test(remote[k])) throw new WriterExit(1, `--${k === "webUrl" ? "web-url" : "folder-url"} must be an https SharePoint or OneDrive URL`);
    for (const [k, v] of Object.entries(remote)) if (SECRET_PATTERN.test(String(v)) || /[\r\n]/.test(String(v))) throw new WriterExit(1, `refusing a secret-like or multi-line ${k}`);
  }
  // driveId, folderId and itemId are the host's session aliases (drive_1, file_72): hints for this
  // session only. folderUrl and webUrl are what a later session or a teammate resolves.
  const config = { schema: "hve-squad-store/1", kind, scope, access, remote: kind === "local" ? {} : remote, updated: new Date().toISOString() };
  fs.mkdirSync(path.dirname(storePaths(project).config), { recursive: true });
  writeAtomic(storePaths(project).config, Buffer.from(JSON.stringify(config, null, 2) + "\n", "utf8"));
  return { ok: true, store: config };
}
function storeStatus(args) {
  const project = projectFor(args);
  const store = readStore(project);
  const session = readSession(project);
  const pending = pendingEntries(project);
  let changed = null;
  let sha = null;
  if (store && fs.existsSync(project)) {
    const zip = buildZip(packEntries(project, store.scope));
    sha = sha256Hex(zip);
    changed = session.baseSha256 ? sha !== session.baseSha256 : true;
  }
  return {
    ok: true, project, store, squad: fs.existsSync(path.join(project, ".copilot-tracking", "squad", "team.md")),
    synced: session.baseSha256 ? { sha256: session.baseSha256, at: session.syncedAt, etag: session.etag || null, cloudPath: session.cloudPath || null } : null,
    localSha256: sha, changedSinceSync: changed, pending: pending.map((e) => ({ file: e.file, kind: e.kind, recordedAt: e.recordedAt })),
    nextStep: !store ? "choose where this squad lives (store set)" : store.kind === "local" ? "after each turn: pack to working/, copy to output/" : !session.baseSha256 ? "pull (ReadFileContent download, then store pulled) or first upload" : changed ? "push this turn's changes (store pack, UploadFileContent, store pushed)" : "nothing to push",
  };
}
function storePack(args) {
  const project = projectFor(args);
  if (!args.out || args.out === true) throw new WriterExit(64, "usage: store pack --root <project> --out <zip>");
  const store = readStore(project);
  const scope = args.scope && args.scope !== true ? String(args.scope) : store ? store.scope : "project";
  const out = path.resolve(String(args.out));
  if (out.startsWith(project + path.sep) && !out.startsWith(storePaths(project).sync + path.sep)) throw new WriterExit(1, "--out must be outside the project");
  const entries = packEntries(project, scope);
  if (!entries.some((e) => e.name === ".copilot-tracking/squad/team.md")) throw new WriterExit(1, "nothing to pack: no .copilot-tracking/squad/team.md under --root");
  const zip = buildZip(entries);
  const sha = sha256Hex(zip);
  const session = readSession(project);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, zip);
  return { ok: true, zip: out, scope, files: entries.length, bytes: zip.length, sha256: sha, changedSinceSync: session.baseSha256 ? sha !== session.baseSha256 : true };
}
function safeArchive(buf) {
  const entries = readZip(buf);
  for (const e of entries) {
    if (!safeEntryPath(e.name)) throw new WriterExit(1, `refusing unsafe entry path: ${JSON.stringify(e.name)}`);
    if ((e.mode & 0o170000) === 0o120000) throw new WriterExit(1, `refusing symlink entry: ${e.name}`);
    if (e.name === SYNC_DIR || e.name.startsWith(SYNC_DIR + "/")) throw new WriterExit(1, `refusing archive that carries sync state: ${e.name}`);
  }
  if (!entries.some((e) => e.name === ".copilot-tracking/squad/team.md")) throw new WriterExit(1, "refusing archive: not a squad project archive (no .copilot-tracking/squad/team.md)");
  return entries;
}
function writeTree(project, entries) {
  for (const e of entries) {
    const target = path.join(project, ...e.name.split("/"));
    if (!target.startsWith(project + path.sep)) throw new WriterExit(1, `refusing entry outside the project: ${e.name}`);
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, e.data);
  }
}
function storePulled(args) {
  const project = projectFor(args);
  if (!args.zip || args.zip === true) throw new WriterExit(64, "usage: store pulled --root <project> --zip <downloaded archive> [--etag <eTag>]");
  const buf = fs.readFileSync(path.resolve(String(args.zip)));
  const entries = safeArchive(buf);
  const pending = pendingEntries(project);
  if (pending.length && !args["discard-pending"]) throw new WriterExit(5, `this session has ${pending.length} unpushed write(s); merge instead (store merge --remote <zip>) or pass --discard-pending`);
  fs.mkdirSync(project, { recursive: true });
  const store = readStore(project);
  const scope = store ? store.scope : "project";
  const remoteNames = new Set(entries.map((e) => e.name));
  for (const rel of fs.existsSync(path.join(project, ".copilot-tracking", "squad")) ? scopeFiles(project, scope) : []) {
    if (!remoteNames.has(rel) && rel.startsWith(".copilot-tracking/squad/")) fs.rmSync(path.join(project, ...rel.split("/")), { force: true });
  }
  writeTree(project, entries);
  const sp = storePaths(project);
  fs.mkdirSync(sp.sync, { recursive: true });
  fs.writeFileSync(sp.base, buf);
  if (args["discard-pending"]) fs.rmSync(sp.pending, { recursive: true, force: true });
  writeSession(project, { ...readSession(project), baseSha256: sha256Hex(buf), syncedAt: new Date().toISOString(), etag: args.etag && args.etag !== true ? String(args.etag) : null, cloudPath: path.resolve(String(args.zip)) });
  return { ok: true, project, files: entries.length, sha256: sha256Hex(buf), store: readStore(project) };
}
function storePushed(args) {
  const project = projectFor(args);
  if (!args.zip || args.zip === true) throw new WriterExit(64, "usage: store pushed --root <project> --zip <uploaded archive> [--etag <eTag>] [--item-id <id>] [--web-url <url>]");
  const buf = fs.readFileSync(path.resolve(String(args.zip)));
  safeArchive(buf);
  const sp = storePaths(project);
  fs.mkdirSync(sp.sync, { recursive: true });
  fs.writeFileSync(sp.base, buf);
  fs.rmSync(sp.pending, { recursive: true, force: true });
  const store = readStore(project);
  if (store && store.kind !== "local") {
    let changed = false;
    for (const [flag, key] of [["item-id", "itemId"], ["web-url", "webUrl"], ["folder-url", "folderUrl"]]) if (args[flag] && args[flag] !== true && store.remote[key] !== String(args[flag])) { store.remote[key] = String(args[flag]); changed = true; }
    if (changed) writeAtomic(sp.config, Buffer.from(JSON.stringify(store, null, 2) + "\n", "utf8"));
  }
  writeSession(project, { ...readSession(project), baseSha256: sha256Hex(buf), syncedAt: new Date().toISOString(), etag: args.etag && args.etag !== true ? String(args.etag) : null, cloudPath: path.resolve(String(args.zip)) });
  return { ok: true, sha256: sha256Hex(buf), cleared: "pending journal" };
}
/**
 * Rebase this session's work on a newer remote archive: the remote squad state wins,
 * this session's deterministic writer payloads are replayed on top, and deliverables
 * changed on both sides keep the remote copy and save this session's copy beside it.
 */
export function storeMerge(indexes, args) {
  const project = projectFor(args);
  if (!args.remote || args.remote === true) throw new WriterExit(64, "usage: store merge --root <project> --remote <remote archive> [--prefer local|remote]");
  const store = readStore(project);
  if (!store || store.kind === "local") throw new WriterExit(1, "no remote store is configured for this project");
  const remoteBuf = fs.readFileSync(path.resolve(String(args.remote)));
  const remote = entriesMap(safeArchive(remoteBuf));
  const sp = storePaths(project);
  const base = fs.existsSync(sp.base) ? entriesMap(readZip(fs.readFileSync(sp.base))) : new Map();
  const local = entriesMap(packEntries(project, store.scope));
  const pending = pendingEntries(project);
  const cold = pending.filter((e) => e.kind === "cold");
  const isState = (n) => n.startsWith(".copilot-tracking/squad/");
  const same = (a, b) => (a === undefined && b === undefined) || (a !== undefined && b !== undefined && a.equals(b));
  const stateChangedLocally = [...new Set([...local.keys(), ...base.keys()])].filter(isState).some((n) => !same(local.get(n), base.get(n)));
  const prefer = args.prefer && args.prefer !== true ? String(args.prefer) : null;
  if (stateChangedLocally && (cold.length || (!pending.length && !prefer))) {
    if (!prefer) {
      return { ok: false, status: "needs-decision", reason: cold.length ? `this session made ${cold.length} squad-state write(s) through the cold Scribe path, which cannot be replayed automatically` : "this session changed squad state outside the deterministic writers", options: ["--prefer remote (keep their squad state, drop this session's state changes)", "--prefer local (overwrite their squad state with this session's)", "save this session's archive as a separate copy and keep theirs"] };
    }
  }
  const stamp = new Date().toISOString().replace(/[:.]/g, "").slice(0, 15);
  const conflicts = [];
  const merged = new Map(remote);
  const names = new Set([...local.keys(), ...base.keys(), ...remote.keys()]);
  for (const n of names) {
    if (isState(n)) continue;
    const l = local.get(n), b = base.get(n), r = remote.get(n);
    if (same(l, b)) continue;
    if (same(r, b) || same(r, l)) { if (l === undefined) merged.delete(n); else merged.set(n, l); continue; }
    if (l === undefined) continue;
    const ext = path.posix.extname(n);
    const copy = `${n.slice(0, n.length - ext.length)}.conflict-${stamp}${ext}`;
    merged.set(copy, l);
    conflicts.push({ path: n, keptRemote: true, savedLocalAs: copy });
  }
  if (prefer === "local") for (const n of names) if (isState(n)) { if (local.has(n)) merged.set(n, local.get(n)); else merged.delete(n); }
  // Replace the project's scoped tree with the merged one.
  for (const n of local.keys()) if (!merged.has(n)) fs.rmSync(path.join(project, ...n.split("/")), { force: true });
  writeTree(project, [...merged].map(([name, data]) => ({ name, data })));
  const replayed = [];
  if (prefer !== "local" && prefer !== "remote") {
    const squadRoot = path.join(project, ".copilot-tracking", "squad");
    for (const e of pending.filter((x) => x.kind !== "cold")) {
      try {
        if (e.kind === "handoff") writeHandoff(indexes, squadRoot, e.payload, { replay: true });
        else if (e.kind === "verdict") {
          const p = JSON.parse(e.payload);
          delete p.timestamp;
          writeVerdict(indexes, squadRoot, JSON.stringify(p));
        } else continue;
        replayed.push(e.file);
      } catch (err) {
        return { ok: false, status: "replay-failed", replayed, failedAt: e.file, error: err.message, conflicts, note: "the project now holds the remote state plus the entries replayed so far; resolve the named payload, or pull again to discard this session's writes" };
      }
    }
  }
  // An explicit preference settles every pending entry; a later conflict asks again only for new writes.
  if (prefer) fs.rmSync(sp.pending, { recursive: true, force: true });
  const check = measureLedger(indexes, path.join(project, ".copilot-tracking", "squad"), { mode: "check" });
  writeSession(project, { ...readSession(project), mergedFromSha256: sha256Hex(remoteBuf), etag: args.etag && args.etag !== true ? String(args.etag) : readSession(project).etag || null });
  fs.mkdirSync(sp.sync, { recursive: true });
  fs.writeFileSync(sp.base, remoteBuf);
  return { ok: true, status: "merged", replayed, conflicts, prefer: prefer || null, ledgerCheck: check.code === 0 ? "PASS" : check.failureClass || "FAIL", nextStep: "store pack --out <the downloaded copy>, then UploadFileContent with acknowledge_remote_etag" };
}
function storeMarkCold(args) {
  const project = projectFor(args);
  const what = args.what && args.what !== true ? String(args.what) : "cold Scribe write";
  const file = journalAppend(project, "cold", JSON.stringify({ what }));
  return { ok: true, journal: file };
}

// ------------------------------------------------ finding the squad to continue
//
// A new session searches OneDrive and SharePoint for squad archives, downloads them and
// runs `store candidates`. Copies of one squad count once: the copy at the squad's own
// store address wins, and session copies rank by turn. One squad is opened; several are
// asked about. Nothing here ranks different squads to pick one for the user.

const SQUAD_ARCHIVE_RE = /^hve-squad-project-([a-z0-9][a-z0-9-]*)\.zip$/i;
const MAX_CANDIDATES = 12;
const MAX_CARD_OPTIONS = 6;
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function slugify(text) {
  return String(text || "").toLowerCase().replace(/[^a-z0-9-]+/g, "-").replace(/-{2,}/g, "-").replace(/^-+|-+$/g, "");
}
function decodeSegment(s) { try { return decodeURIComponent(s); } catch { return s; } }
/** Comparable form of a OneDrive or SharePoint URL: no query, decoded, lower case. */
function urlKey(u) {
  try {
    const x = new URL(String(u));
    return `${x.origin}${x.pathname.split("/").map(decodeSegment).join("/")}`.replace(/\/+$/, "").toLowerCase();
  } catch { return String(u).trim().toLowerCase(); }
}
/** The folder an archive is in, for people: "OneDrive › a/b" or "SharePoint <site> › Library/a". */
function whereOf(u) {
  if (!u) return "a file in this session";
  try {
    const x = new URL(String(u));
    const parts = x.pathname.split("/").filter(Boolean).map(decodeSegment).slice(0, -1);
    if (parts[0] === "personal" && parts.length >= 3) return `OneDrive › ${parts.slice(3).join("/") || "(top level)"}`;
    if ((parts[0] === "sites" || parts[0] === "teams") && parts.length >= 2) return `SharePoint ${parts[1]} › ${parts.slice(2).join("/") || "(top level)"}`;
    return `${x.host} › ${parts.join("/")}`;
  } catch { return String(u); }
}
const ISO_IN_TEXT = /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?/;
function humanDate(iso, withTime) {
  const t = Date.parse(iso || "");
  if (!Number.isFinite(t)) return "an unknown date";
  const d = new Date(t);
  const day = `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
  return withTime ? `${day} ${String(d.getUTCHours()).padStart(2, "0")}:${String(d.getUTCMinutes()).padStart(2, "0")} UTC` : day;
}
function clip(text, max) {
  const s = String(text || "").replace(/\s+/g, " ").trim();
  return s.length > max ? `${s.slice(0, max - 3).trimEnd()}...` : s;
}
function shellQuote(s) { return `'${String(s).replace(/'/g, "'\\''")}'`; }

/** Which squad a downloaded archive holds, how far it got, and whose copy it is. */
function describeArchive(buf, { zip = null, url = null, etag = null } = {}) {
  const files = entriesMap(safeArchive(buf));
  const text = (n) => (files.has(n) ? files.get(n).toString("utf8") : "");
  let store = null;
  try { store = files.has(STORE_FILE) ? JSON.parse(text(STORE_FILE)) : null; } catch { store = null; }
  let state = {};
  try { state = JSON.parse(text(".copilot-tracking/squad/state.json")) || {}; } catch { state = {}; }
  // decisions.md is append-only: its first entry (the initialization) identifies the squad for life.
  const heads = text(".copilot-tracking/squad/decisions.md").split(/\r?\n/).filter((l) => l.startsWith("## ")).map((l) => l.slice(3).trim());
  const urlName = url ? decodeSegment(String(url).split(/[?#]/)[0].split("/").pop() || "") : "";
  const name = [store && store.remote && store.remote.fileName, urlName, zip && path.basename(zip)].find((n) => n && SQUAD_ARCHIVE_RE.test(n));
  const slug = name ? SQUAD_ARCHIVE_RE.exec(name)[1].toLowerCase() : "squad";
  const origin = heads[0] || `team.md ${sha256Hex(files.get(".copilot-tracking/squad/team.md"))}`;
  const storeUrl = store && (store.kind === "onedrive" || store.kind === "sharepoint") && store.remote && store.remote.webUrl ? String(store.remote.webUrl) : null;
  const created = ISO_IN_TEXT.exec(heads[0] || "");
  return {
    id: sha256Hex(Buffer.from(`${slug}\n${origin}`, "utf8")).slice(0, 12),
    slug,
    created: created ? created[0] : null,
    turn: Number.isFinite(Number(state.turn)) ? Number(state.turn) : 0,
    updated: typeof state.updated === "string" ? state.updated : null,
    mode: typeof state.mode === "string" ? state.mode : null,
    last: clip(String(heads[heads.length - 1] || "").replace(new RegExp(`\\s*${ISO_IN_TEXT.source}\\s*`, "g"), " "), 100) || null,
    // store: the squad's own OneDrive or SharePoint archive; copy: a copy of one found elsewhere;
    // session: a squad kept by a session (its archive is the only copy).
    source: storeUrl ? (url && urlKey(url) === urlKey(storeUrl) ? "store" : "copy") : "session",
    store: store && STORE_KINDS.includes(store.kind) ? { kind: store.kind, access: store.access === "read" ? "read" : "write", webUrl: storeUrl } : null,
    where: whereOf(url),
    url, zip, etag,
    sha256: sha256Hex(buf),
  };
}

/**
 * Decide which squad a new session continues, from archives it downloaded. Returns
 * decision open (exactly one squad), ask (several, or diverged copies of one), fetch (only
 * a copy of a OneDrive or SharePoint squad was found) or none. Writes nothing.
 */
export function storeCandidates(candidates, { name = null } = {}) {
  if (!Array.isArray(candidates)) throw new WriterExit(1, "the candidates file must hold a JSON array of {\"zip\", \"url\", \"etag\"}");
  if (candidates.length > MAX_CANDIDATES) throw new WriterExit(1, `${candidates.length} archives is more than ${MAX_CANDIDATES}; ask the user for the squad's name or link instead of downloading them all`);
  const archives = [];
  const ignored = [];
  const seen = new Set();
  for (const c of candidates) {
    const where = { url: (c && c.url) || null, zip: (c && c.zip) || null };
    try {
      if (!c || typeof c !== "object" || typeof c.zip !== "string" || !c.zip) throw new Error("needs zip: the downloaded archive's path");
      if (c.url != null && !/^https:\/\//i.test(String(c.url))) throw new Error("url must be the https address the archive was found at");
      const zip = path.resolve(c.zip);
      const key = c.url ? urlKey(c.url) : `file:${zip}`;
      if (seen.has(key)) throw new Error("listed twice");
      seen.add(key);
      archives.push(describeArchive(fs.readFileSync(zip), { zip, url: c.url ? String(c.url) : null, etag: c.etag != null ? String(c.etag) : null }));
    } catch (e) {
      ignored.push({ ...where, reason: e.message });
    }
  }
  const newest = (a, b) => (b.turn - a.turn) || String(b.updated || "").localeCompare(String(a.updated || "")) || String(a.url || a.zip).localeCompare(String(b.url || b.zip));
  const groups = new Map();
  for (const a of archives) groups.set(a.id, [...(groups.get(a.id) || []), a]);
  const squads = [];
  for (const list of groups.values()) {
    list.sort(newest);
    const stores = list.filter((a) => a.source === "store");
    const pool = stores.length ? stores : list;
    const top = pool[0];
    // Two store archives of one squad (a moved or forked squad), or two session copies at the
    // same turn with different content, have diverged: each is offered.
    const rivals = pool.filter((a) => a !== top && a.sha256 !== top.sha256 && (stores.length > 0 || a.turn === top.turn));
    const notes = stores.length ? list.filter((a) => a.source !== "store" && a.turn > top.turn).map((a) => `${a.where} holds a copy at turn ${a.turn}, ahead of the store copy (turn ${top.turn}): work that was never pushed`) : [];
    squads.push({ open: [top, ...rivals], copies: list.length - 1 - rivals.length, notes });
  }
  const byUpdated = (x, y) => String(y.open[0].updated || "").localeCompare(String(x.open[0].updated || "")) || x.open[0].slug.localeCompare(y.open[0].slug);
  squads.sort(byUpdated);
  const view = (a) => ({ slug: a.slug, created: a.created, turn: a.turn, updated: a.updated, mode: a.mode, last: a.last, source: a.source, where: a.where, url: a.url, store: a.store });
  const wanted = name ? slugify(name) : null;
  let pool = squads;
  if (wanted) {
    pool = squads.filter((s) => s.open[0].slug === wanted);
    if (!pool.length) pool = squads.filter((s) => s.open[0].slug.includes(wanted) || wanted.includes(s.open[0].slug));
  }
  const base = {
    ok: true, found: archives.length,
    squads: squads.map((s) => ({ ...view(s.open[0]), copies: s.copies, diverged: s.open.length > 1, notes: s.notes })),
    ignored,
  };
  const options = pool.flatMap((s) => s.open.map((a) => ({ a, notes: s.notes })));
  if (!options.length) {
    return { ...base, decision: "none", reason: wanted && squads.length ? `no squad named "${wanted}" among the ${squads.length} found` : "no squad archive was found", next: "say what was found, then ask for the squad's link or folder, or offer to start a new squad" };
  }
  const pullOf = (a) => {
    if (a.source === "copy") return { fetch: a.store.webUrl, next: "download fetch with ReadFileContent (mode download), add it to the candidates file and run store candidates again" };
    const root = `working/hve-squad/${a.slug}`;
    const argv = ["store", "pulled", "--root", root, "--zip", a.zip, ...(a.etag ? ["--etag", a.etag] : [])];
    return { root, zip: a.zip, etag: a.etag, args: argv, command: argv.map((x, i) => (i < 2 || x.startsWith("--") ? x : shellQuote(x))).join(" ") };
  };
  if (options.length === 1) {
    const { a, notes } = options[0];
    if (a.source === "copy") {
      return { ...base, decision: "fetch", squad: view(a), ...pullOf(a), ifRefused: "tell the user that only a copy was found and who can share the squad's folder with them" };
    }
    return { ...base, decision: "open", squad: { ...view(a), notes }, pull: pullOf(a), next: "run pull.command, then say which squad you opened, where it is, its turn and its last step" };
  }
  const labels = options.map(({ a }) => a.slug);
  const dedupe = (suffix) => {
    const counts = labels.reduce((m, l) => m.set(l, (m.get(l) || 0) + 1), new Map());
    options.forEach((o, i) => { if (counts.get(labels[i]) > 1) labels[i] = `${labels[i]} ${suffix(o.a, i)}`; });
  };
  dedupe((a) => `(created ${humanDate(a.created)})`);
  dedupe((a, i) => `#${i + 1}`);
  const describe = (a) => clip(`Turn ${a.turn}, updated ${humanDate(a.updated, true)}. Last step: ${a.last || "none recorded"}. ${a.where}${a.source === "session" ? " (kept by a session)" : a.source === "copy" ? " (a copy; the squad's own archive is downloaded first)" : ""}.`, 260);
  const intro = wanted ? `${options.length} squads match "${wanted}".` : `${options.length} squads were found.`;
  const question = options.length <= MAX_CARD_OPTIONS
    ? { header: "Squad", question: `Which squad should this session continue? ${intro} If yours is not listed, cancel and paste its link.`, multiSelect: false, options: options.map((o, i) => ({ label: labels[i], description: describe(o.a) })) }
    : { header: "Squad", question: `Which squad should this session continue? ${intro} Reply with its number or name, or paste the link of one not listed.\n${options.map((o, i) => `${i + 1}. ${labels[i]}: ${describe(o.a)}`).join("\n")}`, multiSelect: false, options: [] };
  return {
    ...base, decision: "ask", question,
    choices: options.map((o, i) => ({ number: i + 1, label: labels[i], squad: { ...view(o.a), notes: o.notes }, ...pullOf(o.a) })),
    next: "ask exactly this question with AskUserQuestion and continue with the chosen entry; never choose for the user",
  };
}

function cmdStore(args, indexes) {
  const sub = args._[1];
  const run = {
    set: () => storeSet(args),
    status: () => storeStatus(args),
    pack: () => storePack(args),
    pulled: () => storePulled(args),
    pushed: () => storePushed(args),
    merge: () => storeMerge(indexes, args),
    "mark-cold": () => storeMarkCold(args),
    journal: () => ({ ok: true, pending: pendingEntries(projectFor(args)).map((e) => ({ file: e.file, kind: e.kind, recordedAt: e.recordedAt })) }),
    candidates: () => {
      if (!args.candidates || args.candidates === true) throw new WriterExit(64, "usage: store candidates --candidates <candidates.json> [--name <squad name>]");
      let list;
      try { list = JSON.parse(fs.readFileSync(path.resolve(String(args.candidates)), "utf8")); } catch (e) { throw new WriterExit(1, `cannot read the candidates file: ${e.message}`); }
      return storeCandidates(list, { name: args.name && args.name !== true ? String(args.name) : null });
    },
  }[sub];
  if (!run) { process.stderr.write("usage: store <set|status|pack|pulled|pushed|merge|mark-cold|journal|candidates> [--root <project>] [options]\n"); return 64; }
  const result = run();
  printJson(result);
  return result.ok === false ? 5 : 0;
}

// ------------------------------------------------------- writer commands

function readPayloadArg(args) {
  if (args.payload && args.payload !== true) {
    const p = path.resolve(String(args.payload));
    if (!fs.existsSync(p)) throw new WriterExit(1, `missing ${p}.`);
    return fs.readFileSync(p, "utf8");
  }
  if (args["payload-json"] && args["payload-json"] !== true) return String(args["payload-json"]);
  return null;
}
function squadRootArg(args) {
  if (args["squad-root"] && args["squad-root"] !== true) return path.resolve(String(args["squad-root"]));
  if (args.root && args.root !== true) return path.join(path.resolve(String(args.root)), ".copilot-tracking", "squad");
  throw new WriterExit(64, "--squad-root <project>/.copilot-tracking/squad (or --root <project>) is required");
}
function projectOfSquadRoot(squadRoot) {
  const m = /^(.*?)[\\/]\.copilot-tracking[\\/]squad(?:[\\/]|$)/.exec(squadRoot);
  return m ? m[1] : null;
}
function writerJournal(squadRoot) {
  const project = projectOfSquadRoot(squadRoot);
  return project ? ({ kind, payload }) => journalAppend(project, kind, payload) : undefined;
}
function emitWarnings(list) { for (const w of list || []) process.stderr.write(`${w}\n`); }

function cmdWriter(cmd, args, indexes) {
  try {
    if (cmd === "init-context") {
      if (args.choices && args.choices !== true) {
        if (!args.payload || args.payload === true) throw new WriterExit(64, "usage: init-context --choices <choices.json> --payload <new-payload.json>");
        const choices = JSON.parse(fs.readFileSync(path.resolve(String(args.choices)), "utf8"));
        const payload = newInitPayload(indexes, choices);
        const dest = path.resolve(String(args.payload));
        if (path.extname(dest) !== ".json" || fs.existsSync(dest)) throw new WriterExit(1, "PayloadPath must be a new JSON transport file.");
        if (/[\\/]\.copilot-tracking[\\/]squad([\\/]|$)/.test(dest)) throw new WriterExit(1, "PayloadPath must be outside squad state.");
        fs.writeFileSync(dest, JSON.stringify(payload, null, 2), { flag: "wx" });
        printJson({ status: "prepared", payloadPath: dest, provenance: payload.provenance, roles: payload.roster.map((r) => r.Role), stateWritten: false });
        return 0;
      }
      printJson(initContext(indexes, { profile: args.profile && args.profile !== true ? String(args.profile) : "", packs: splitList(args.pack), roles: splitList(args.role), projectRoot: args.root && args.root !== true ? path.resolve(String(args.root)) : "" }));
      return 0;
    }
    if (cmd === "init") {
      const text = readPayloadArg(args);
      if (text === null) throw new WriterExit(64, "usage: init --root <project> --payload <payload.json>");
      if (!args.root || args.root === true) throw new WriterExit(64, "--root <project> (the repository or project folder) is required");
      const project = path.resolve(String(args.root));
      const receipt = initSquad(indexes, text, project, {});
      emitWarnings(receipt.warnings);
      process.stdout.write(JSON.stringify(receipt) + "\n");
      return 0;
    }
    if (cmd === "handoff") {
      const squadRoot = squadRootArg(args);
      let text = readPayloadArg(args);
      if (text === null) text = singleDispatchPayload(args);
      const r = writeHandoff(indexes, squadRoot, text, { journal: writerJournal(squadRoot), lockTimeout: Number(args["lock-timeout"]) || 120 });
      emitWarnings(r.warnings);
      if (r.ledgerOnly) process.stderr.write(`${r.ledgerOnly}\n`);
      if (args.quiet) process.stdout.write(JSON.stringify(r.receipt) + "\n");
      else process.stdout.write([...r.written, ...(r.ledgerOnly ? [r.ledgerOnly] : ["Measure-SquadLedger -Check: PASS"])].join("\n") + "\n");
      return 0;
    }
    if (cmd === "verdict") {
      const squadRoot = squadRootArg(args);
      const text = readPayloadArg(args);
      if (text === null) throw new WriterExit(64, "usage: verdict --squad-root <root> --payload <verdict.json> [--quiet]");
      const receipt = writeVerdict(indexes, squadRoot, text, { journal: writerJournal(squadRoot), lockTimeout: Number(args["lock-timeout"]) || 120 });
      if (!args.quiet) process.stdout.write(`WROTE ${receipt.path} (+1 ${receipt.kind} verdict)\n`);
      process.stdout.write(JSON.stringify(receipt) + "\n");
      return 0;
    }
    if (cmd === "ledger") {
      const squadRoot = squadRootArg(args);
      if (args.write && args.check) throw new WriterExit(1, "Measure-SquadLedger: -Write cannot be combined with -Check. Run -Write, then run -Check -ExpectedHistoryCounts separately as the self-check.");
      const mode = args.write ? "write" : args.check ? "check" : "render";
      const r = withRootLock(squadRoot, 120, () => measureLedger(indexes, squadRoot, { mode, expected: args["expected-history-counts"] ?? args.expected ?? null }));
      emitWarnings(r.warnings);
      process.stdout.write(r.out.join("\n") + "\n");
      return r.code;
    }
    if (cmd === "rates") {
      const squadRoot = squadRootArg(args);
      const r = ratesRun(indexes, squadRoot, { mode: args.check ? "check" : args.reseed ? "reseed" : "seed", dropMalformed: Boolean(args["drop-malformed-rows"]) });
      process.stdout.write(r.lines.join("\n") + "\n");
      return r.code;
    }
    if (cmd === "store") return cmdStore(args, indexes);
  } catch (e) {
    if (e instanceof WriterExit) {
      const label = { "init-context": "Get-SquadInitContext", init: "Initialize-Squad", handoff: "Write-SquadHandoff", verdict: "Write-SquadVerdict", ledger: "Measure-SquadLedger", rates: "Initialize-SquadConsumptionRates", store: "hve-squad store" }[cmd];
      process.stderr.write(`${label}: ${e.message}\n`);
      return e.code;
    }
    throw e;
  }
  return 64;
}

// ------------------------------------------------------------------ doctor

function verifyIndex(idx) {
  const problems = [];
  const counts = { refs: 0, roles: 0, skills: 0 };
  const cache = new Map();
  const lines = (file) => {
    if (!cache.has(file)) {
      const p = path.join(idx.__dir, file);
      cache.set(file, fs.existsSync(p) ? fs.readFileSync(p, "utf8").split("\n") : null);
    }
    return cache.get(file);
  };
  for (const kind of ["refs", "roles", "skills"]) {
    for (const [name, e] of Object.entries(idx[kind] || {})) {
      counts[kind]++;
      const l = lines(e.file);
      if (!l) { problems.push(`${kind} '${name}': file ${e.file} is missing`); continue; }
      if (e.start) {
        const begin = l[e.start - 2] || "";
        const end = l[e.end] || "";
        if (!begin.startsWith("<!-- hve-squad:begin ") || end !== MARK_END) problems.push(`${kind} '${name}': markers not found at ${e.file}:${e.start}-${e.end}`);
      }
    }
  }
  return { skill: idx.skill, dir: idx.__dir, version: idx.package && idx.package.version, counts, problems };
}

function cmdDoctor(args, indexes, missingSiblings) {
  const findings = [];
  const major = Number(process.versions.node.split(".")[0]);
  findings.push({ domain: "host", check: "node", result: major >= 22 ? "ok" : "blocked", detail: `Node.js ${process.versions.node} (22 or later required)` });
  const pw = spawnSync(process.platform === "win32" ? "pwsh.exe" : "pwsh", ["-NoProfile", "-Command", "$PSVersionTable.PSVersion.ToString()"], { encoding: "utf8", timeout: 5000 });
  findings.push({ domain: "host", check: "pwsh", result: "info", detail: pw.status === 0 ? `PowerShell ${pw.stdout.trim()} present (not used by this build)` : "PowerShell not present (not needed: the deterministic writers run on Node in this build)" });
  findings.push({ domain: "host", check: "json-raw", result: HAS_RAW_JSON ? "ok" : "warn", detail: HAS_RAW_JSON ? "JSON.rawJSON available: state.json numbers keep their exact text" : "JSON.rawJSON unavailable: state.json numbers may be reformatted (3.0 becomes 3)" });
  if (!indexes.length) findings.push({ domain: "package", check: "index", result: "blocked", detail: `${INDEX_REL} not found next to this script` });
  for (const idx of indexes) {
    const v = verifyIndex(idx);
    findings.push({ domain: "package", check: `skill ${v.skill}`, result: v.problems.length ? "blocked" : "ok", detail: `${v.counts.refs} references, ${v.counts.roles} charters, ${v.counts.skills} HVE Core skills; package ${v.version}`, problems: v.problems });
  }
  for (const s of missingSiblings) findings.push({ domain: "package", check: `sibling ${s}`, result: "blocked", detail: `The ${s} skill folder was not found next to this skill (${path.resolve(SKILL_DIR, "..", s)}); role and reference checks are unverified. Is the full plugin installed?` });
  if (args.root && args.root !== true) {
    const { squadRoot } = resolveRoots(args);
    const { kind, findings: sf } = checkSquad({ squadRoot });
    const errs = sf.filter((f) => f.level === "error");
    findings.push({ domain: "state", check: squadRoot, result: errs.length ? "blocked" : "ok", detail: `state: ${kind}`, problems: sf });
    if (kind === "single") {
      const { members, error } = readMembers(squadRoot, roleCharters(indexes).current);
      const bad = error ? [error] : members.filter((m) => m.primary && !/^[—-]+$/.test(m.primary)).map((m) => [m.role, m.primary, agentStatus(indexes, m.primary)]).filter((r) => r[2] !== "ok").map((r) => `${r[0]} -> ${r[1]}: ${r[2]}`);
      findings.push({ domain: "roster", check: "precheck", result: bad.length ? "blocked" : "ok", detail: `${members.length} roster rows`, problems: bad });
      try {
        const ledger = measureLedger(indexes, squadRoot, { mode: "check" });
        findings.push({ domain: "state", check: "ledger", result: ledger.code === 0 ? "ok" : ledger.failureClass === "ledger-only" ? "warn" : "blocked", detail: ledger.code === 0 ? "consumption.md matches history/ and state.json (Measure-SquadLedger -Check rules)" : `ledger check failed (${ledger.failureClass})`, problems: ledger.mismatches || [] });
      } catch (e) {
        findings.push({ domain: "state", check: "ledger", result: e instanceof WriterExit && e.code === 2 ? "info" : "blocked", detail: e.message });
      }
    }
    const project = path.resolve(String(args.root));
    try {
      const store = readStore(project);
      const st = store ? storeStatus({ root: project }) : null;
      findings.push({
        domain: "storage", check: "store", result: store ? "ok" : "warn",
        detail: !store ? "no store recorded: the squad lives only in this session until it is packed (hve-squad store set)"
          : store.kind === "local" ? "local: kept as an archive in output/"
          : `${store.kind}: ${store.remote.folderUrl || store.remote.folderPath || "folder not recorded"}; ${st.synced ? `last synced ${st.synced.at}` : "not synced in this session"}${st.changedSinceSync ? "; unpushed changes" : ""}${st.pending.length ? `; ${st.pending.length} pending write(s)` : ""}`,
      });
    } catch (e) {
      findings.push({ domain: "storage", check: "store", result: "blocked", detail: `store record unreadable: ${e.message}` });
    }
  }
  const blocked = findings.some((f) => f.result === "blocked");
  printJson({ verdict: blocked ? "blocked" : "healthy", note: "Read-only checks. A healthy result certifies only these checks; this build has no repair path.", findings });
  return blocked ? 1 : 0;
}

function cmdWhere(indexes) {
  printJson({ skillDir: SKILL_DIR, script: SELF, indexes: indexes.map((i) => ({ skill: i.skill, dir: i.__dir, package: i.package })) });
  return 0;
}

// -------------------------------------------------------------------- main

export function main(argv = process.argv.slice(2)) {
  // A reader that stops early (for example `| head`) is not an error.
  process.stdout.on("error", (e) => { if (e.code === "EPIPE") process.exit(0); else throw e; });
  const args = parseArgs(argv);
  const cmd = args._[0];
  const { list: indexes, missingSiblings } = loadIndexes();
  try {
    switch (cmd) {
      case "ref": return cmdRef(args, indexes);
      case "role": return cmdNamed(args, indexes, "roles");
      case "skill": return cmdNamed(args, indexes, "skills");
      case "precheck": return cmdPrecheck(args, indexes);
      case "snapshot": return cmdSnapshot(args);
      case "check": return cmdCheck(args);
      case "scan": return cmdScan(args);
      case "pack": return cmdPack(args);
      case "unpack": return cmdUnpack(args);
      case "doctor": return cmdDoctor(args, indexes, missingSiblings);
      case "where": return cmdWhere(indexes);
      case "init-context": case "init": case "handoff": case "verdict": case "ledger": case "rates": case "store":
        return cmdWriter(cmd, args, indexes);
      default:
        process.stdout.write("usage: hve-squad.mjs <ref|role|skill|precheck|snapshot|check|scan|pack|unpack|doctor|where|init-context|init|handoff|verdict|ledger|rates|store> [options]\n");
        return cmd ? 64 : 0;
    }
  } catch (e) {
    process.stderr.write(`hve-squad: ${e.message}\n`);
    return 1;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  process.exitCode = main();
}
