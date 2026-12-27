#!/usr/bin/env node
// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// Builds the Copilot Code (Microsoft 365 Copilot) plugin package for HVE Squad
// from the GitHub Copilot plugin build output (the `plugin` / `plugin-preview`
// branch layout that scripts/Build-SquadPlugin.ps1 produces).
//
//   node scripts/build-copilot-code-package.mjs --plugin-dir <built plugin> \
//     [--channel stable|preview] [--out-dir dist/copilot-code] \
//     [--manifest-version 1.28] [--upstream-ref v0.23.1] [--config <file>]
//
// The version is never chosen here: it is the built plugin's plugin.json version,
// the same one publish-plugin.yml stamped. Stable takes a released X.Y.Z plugin
// (the `plugin` branch); preview takes X.Y.Z-pre.run.N or X.Y.Z-preview.run.N
// (the `plugin-preview` branch) and, because a Teams manifest version is numeric
// only, encodes it as X.Y.(Z*1000+N), which rises with every publish run. Each
// channel has its own fixed app ID, so the two never update each other.
//
// The package is skills-only (no connector): manifest.json, color.png,
// outline.png and skills/<name>/ per copilot-code/build.config.json. Upstream
// content is copied verbatim; agent charters, rules and cold references are
// grouped into bundle files with begin/end markers so each skill stays within
// the 20-companion limit. Output is deterministic for identical inputs.
// Node.js 22+ built-ins only.

import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { fileURLToPath, pathToFileURL } from "node:url";
import { buildZip, sha256Hex } from "../copilot-code/runtime/hve-squad.mjs";

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const SPEC_KEYS = new Set(["name", "description", "license", "compatibility", "metadata", "allowed-tools"]);
const NAME_RE = /^[a-z0-9](?:[a-z0-9]|-(?=[a-z0-9])){0,62}[a-z0-9]?$/;
const SAFE_SEGMENT = /^[A-Za-z0-9._ !-]+$/;
const RESERVED = /^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/i;
const MARK_END = "<!-- hve-squad:end -->";
const HEADER_MD = ["<!--", "Copyright (c) Microsoft Corporation.", "Licensed under the MIT license.", "-->"];

// ------------------------------------------------------------------ helpers

/** RFC 4122 name-based UUID, version 5 (SHA-1). */
export function uuidv5(namespace, name) {
  const ns = Buffer.from(namespace.replace(/-/g, ""), "hex");
  if (ns.length !== 16) throw new Error(`invalid namespace UUID: ${namespace}`);
  const h = crypto.createHash("sha1").update(Buffer.concat([ns, Buffer.from(name, "utf8")])).digest();
  h[6] = (h[6] & 0x0f) | 0x50;
  h[8] = (h[8] & 0x3f) | 0x80;
  const x = h.subarray(0, 16).toString("hex");
  return `${x.slice(0, 8)}-${x.slice(8, 12)}-${x.slice(12, 16)}-${x.slice(16, 20)}-${x.slice(20, 32)}`;
}

/** Length in UTF-16 code units (what the skill loader counts). */
export const utf16Length = (s) => String(s).length;

function unquote(v) {
  const t = v.trim();
  if ((t.startsWith('"') && t.endsWith('"')) || (t.startsWith("'") && t.endsWith("'"))) {
    const inner = t.slice(1, -1);
    return t.startsWith("'") ? inner.replace(/''/g, "'") : inner.replace(/\\"/g, '"').replace(/\\\\/g, "\\");
  }
  return t;
}

/**
 * Minimal YAML frontmatter reader for the shapes used in agent, skill and
 * reference files: scalars (plain/quoted), folded or literal blocks, one level
 * of nested maps, and "- item" lists. Unknown shapes are kept as raw strings.
 */
export function parseFrontmatter(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(text);
  if (!m) return { data: {}, body: text, keys: [] };
  const lines = m[1].split(/\r?\n/);
  const data = {};
  const keys = [];
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const km = /^([A-Za-z0-9_-]+):\s*(.*)$/.exec(line);
    if (!km) continue;
    const [, key, rest] = km;
    keys.push(key);
    const block = [];
    let j = i + 1;
    while (j < lines.length && (/^\s+\S/.test(lines[j]) || lines[j].trim() === "")) { block.push(lines[j]); j++; }
    while (block.length && block[block.length - 1].trim() === "") block.pop();
    if (/^[>|][-+]?$/.test(rest.trim())) {
      const folded = rest.trim().startsWith(">");
      const body = block.map((l) => l.trim());
      data[key] = folded ? body.join(" ").replace(/\s+/g, " ").trim() : body.join("\n");
      i = j - 1;
    } else if (rest.trim() === "" && block.length) {
      if (block.every((l) => /^\s+-\s/.test(l) || l.trim() === "")) data[key] = block.filter((l) => l.trim()).map((l) => unquote(l.replace(/^\s+-\s/, "")));
      else {
        const obj = {};
        for (const l of block) { const mm = /^\s+([A-Za-z0-9_.-]+):\s*(.*)$/.exec(l); if (mm) obj[mm[1]] = unquote(mm[2]); }
        data[key] = obj;
      }
      i = j - 1;
    } else data[key] = unquote(rest);
  }
  return { data, body: text.slice(m[0].length), keys };
}

function globToRegex(glob) {
  let re = "";
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === "*" && glob[i + 1] === "*") {
      if (glob[i + 2] === "/") { re += "(?:.*/)?"; i += 2; } else { re += ".*"; i += 1; }
    } else if (c === "*") re += "[^/]*";
    else if (c === "?") re += "[^/]";
    else re += c.replace(/[.+^${}()|[\]\\]/g, "\\$&");
  }
  return new RegExp(`^${re}$`);
}

export function selectFiles(allFiles, include = [], exclude = []) {
  const inc = include.map(globToRegex);
  const exc = exclude.map(globToRegex);
  return allFiles.filter((f) => inc.some((r) => r.test(f)) && !exc.some((r) => r.test(f))).sort();
}

function walkFiles(root) {
  const out = [];
  const walk = (dir, rel) => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isDirectory()) { if (e.name !== ".git" && e.name !== "node_modules") walk(path.join(dir, e.name), r); }
      else if (e.isFile()) out.push(r);
    }
  };
  walk(root, "");
  return out.sort();
}

/** Key used in package-index.json for an upstream squad-skill file. */
export const refKey = (src) => src.replace(/^skills\/squad\//, "");

/**
 * Render a bundle. sections: [{ key, label, source, text }].
 * Returns { text, ranges: { key: { start, end } } } with 1-based inclusive
 * line ranges of each section's verbatim content.
 */
export function renderBundle({ title, intro = [], sections }) {
  const header = [...HEADER_MD, "", `# ${title}`, "", ...intro, "", "| Section | Source | Lines |", "|---|---|---|"];
  const contentLines = sections.map((s) => {
    if (s.text.split("\n").includes(MARK_END)) throw new Error(`${s.source} contains the bundle end marker`);
    const l = s.text.split("\n");
    if (l[l.length - 1] === "") l.pop();
    if (!l.length) throw new Error(`${s.source} is empty`);
    return l;
  });
  let line = header.length + sections.length + 1; // header + table rows + blank line
  const ranges = {};
  const rows = [];
  const body = [];
  sections.forEach((s, i) => {
    const start = line + 2; // begin marker is line + 1
    const end = start + contentLines[i].length - 1;
    ranges[s.key] = { start, end };
    rows.push(`| ${s.label.replace(/\|/g, "\\|")} | ${s.source} | ${start}-${end} |`);
    body.push(`<!-- hve-squad:begin path="${s.key}" -->`, ...contentLines[i], MARK_END, "");
    line = end + 2; // end marker + blank line
  });
  const text = [...header, ...rows, "", ...body].join("\n");
  // Self-check: every range maps back to its exact content.
  const all = text.split("\n");
  sections.forEach((s, i) => {
    const got = all.slice(ranges[s.key].start - 1, ranges[s.key].end).join("\n");
    if (got !== contentLines[i].join("\n")) throw new Error(`bundle range mismatch for ${s.key}`);
  });
  return { text: text.endsWith("\n") ? text : text + "\n", ranges };
}

function validateSkillFrontmatter(skillName, text) {
  const problems = [];
  const fm = parseFrontmatter(text);
  if (!fm.keys.length) problems.push("no YAML frontmatter");
  for (const k of fm.keys) if (!SPEC_KEYS.has(k)) problems.push(`non-spec frontmatter key '${k}'`);
  if (fm.data.name !== skillName) problems.push(`name '${fm.data.name}' does not match folder '${skillName}'`);
  if (!NAME_RE.test(skillName)) problems.push(`'${skillName}' is not kebab-case`);
  const d = fm.data.description || "";
  if (!d) problems.push("missing description");
  if (utf16Length(d) > 1024) problems.push(`description is ${utf16Length(d)} UTF-16 units (cap 1024)`);
  if (fm.data.compatibility && utf16Length(fm.data.compatibility) > 500) problems.push("compatibility over 500 characters");
  if (fm.data.metadata !== undefined) {
    if (typeof fm.data.metadata !== "object") problems.push("metadata must be a map");
    else for (const [k, v] of Object.entries(fm.data.metadata)) if (typeof v !== "string") problems.push(`metadata.${k} must be a string`);
  }
  return { problems, description: d };
}

function checkCompanionPath(rel) {
  const problems = [];
  for (const seg of rel.split("/")) {
    if (seg.startsWith(".")) problems.push(`hidden path segment '${seg}'`);
    if (!SAFE_SEGMENT.test(seg)) problems.push(`unsafe characters in '${seg}'`);
    if (RESERVED.test(seg)) problems.push(`Windows reserved name '${seg}'`);
  }
  return problems;
}

function substitute(text, vars) {
  return text.replace(/\{\{([A-Z_]+)\}\}/g, (m, k) => (k in vars ? vars[k] : m));
}

/** Skills named by agent charters, e.g. "the `rpi-plan` skill" or ".../rpi-plan/SKILL.md". */
export function referencedSkills(texts) {
  const out = new Set();
  for (const t of texts) {
    for (const m of t.matchAll(/`([a-z0-9-]+)` skill/g)) out.add(m[1]);
    for (const m of t.matchAll(/skills\/(?:[a-z0-9-]+\/)*?([a-z0-9-]+)\/SKILL\.md/g)) out.add(m[1]);
  }
  out.delete("squad");
  return [...out].sort();
}

/** Skills the role charters route to (references/role-charters.json). */
export function routedSkills(manifest) {
  return Object.values(JSON.parse(manifest).charters || {})
    .flatMap((charter) => [...(charter.skillModes || []), ...(charter.companionSkills || [])])
    .map((route) => route.split(" ")[0]);
}

/**
 * Channel identity from the built plugin version, mirroring publish-plugin.yml:
 * stable is a released X.Y.Z; preview is X.Y.Z-pre.run.N or X.Y.Z-preview.run.N.
 */
export function resolveChannel(upstreamVersion, requested) {
  const v = String(upstreamVersion || "");
  const stable = /^(\d+)\.(\d+)\.(\d+)$/.exec(v);
  const pre = /^(\d+)\.(\d+)\.(\d+)-([0-9A-Za-z.-]+)$/.exec(v);
  const channel = requested && requested !== true ? String(requested) : stable ? "stable" : "preview";
  if (channel === "stable") {
    if (!stable) throw new Error(`the stable channel needs a released plugin version X.Y.Z (the plugin branch); got '${v}'`);
    return { channel, manifestVersion: v, label: "" };
  }
  if (channel !== "preview") throw new Error(`--channel must be stable or preview (got '${channel}')`);
  if (!pre) throw new Error(`the preview channel needs a preview plugin version such as 0.24.0-pre.run.12 (the plugin-preview branch); got '${v}'`);
  const run = /(?:^|\.)run\.(\d+)$/.exec(pre[4]);
  if (!run) throw new Error(`preview plugin version '${v}' has no run number (expected ...run.N from publish-plugin.yml)`);
  // The manifest accepts only X.Y.Z, so the run number is folded into the patch: Z*1000+N.
  // Publishes only raise Z and N, so the result keeps rising past N = 1000 as well.
  return { channel, manifestVersion: `${pre[1]}.${pre[2]}.${Number(pre[3]) * 1000 + Number(run[1])}`, label: pre[4] };
}

/** Role -> assignment class from model-routing.md, for the writer's estimator floors. */
export function assignmentClasses(markdown) {
  const out = {};
  const section = /^## Assignment Classes\s*\r?\n([\s\S]*?)(?=^## )/m.exec(markdown);
  if (!section) return out;
  for (const line of section[1].split(/\r?\n/)) {
    const row = /^\|\s*`([a-z]+)`\s*\|(.*)\|\s*$/.exec(line);
    if (!row) continue;
    for (const m of row[2].matchAll(/`([a-z][a-z0-9-]*)`/g)) if (!(m[1] in out)) out[m[1]] = row[1];
  }
  return out;
}

// -------------------------------------------------------------------- build

export function buildPackage(opts) {
  const configPath = path.resolve(opts.config || path.join(REPO_ROOT, "copilot-code", "build.config.json"));
  const config = opts.configObject || JSON.parse(fs.readFileSync(configPath, "utf8"));
  const srcRoot = path.resolve(opts.sourceRoot || path.dirname(configPath));
  const pluginDir = path.resolve(opts.pluginDir);
  const outDir = path.resolve(opts.outDir || path.join(REPO_ROOT, "dist", "copilot-code"));
  const pkg = config.package;
  const manifestVersion = opts.manifestVersion || pkg.manifestVersion;
  const limits = config.limits;
  if (opts.version || opts.label) throw new Error("--version and --label are no longer accepted: the version comes from the built plugin's plugin.json");

  const upstreamPlugin = JSON.parse(fs.readFileSync(path.join(pluginDir, "plugin.json"), "utf8"));
  const readme = fs.existsSync(path.join(pluginDir, "README.md")) ? fs.readFileSync(path.join(pluginDir, "README.md"), "utf8") : "";
  const builtFrom = /built from `([^`@]+)@([^`]+)`/.exec(readme);
  const ch = resolveChannel(upstreamPlugin.version, opts.channel);
  const channelConfig = (pkg.channels || {})[ch.channel];
  if (!channelConfig) throw new Error(`build.config.json has no package.channels.${ch.channel}`);
  const version = ch.manifestVersion;
  const label = ch.label;
  const upstream = { repo: pkg.upstreamRepo, version: upstreamPlugin.version, ref: opts.upstreamRef || (builtFrom ? builtFrom[2] : "") };
  const appId = channelConfig.appId;
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(appId || "")) throw new Error(`package.channels.${ch.channel}.appId must be a lowercase GUID`);
  const vars = {
    PACKAGE_VERSION: version, PACKAGE_LABEL: label, MANIFEST_VERSION: manifestVersion, CHANNEL: ch.channel,
    UPSTREAM_VERSION: upstream.version, UPSTREAM_REF: upstream.ref || "unpinned", APP_ID: appId,
  };
  const pluginFiles = walkFiles(pluginDir);
  const read = (rel) => fs.readFileSync(path.join(pluginDir, rel), "utf8");

  const stageDir = path.join(outDir, "stage");
  fs.rmSync(stageDir, { recursive: true, force: true });
  fs.mkdirSync(stageDir, { recursive: true });
  const zipEntries = new Map();
  const put = (rel, data) => {
    if (zipEntries.has(rel)) throw new Error(`duplicate package path ${rel}`);
    const buf = Buffer.isBuffer(data) ? data : Buffer.from(data, "utf8");
    zipEntries.set(rel, buf);
    const p = path.join(stageDir, rel);
    fs.mkdirSync(path.dirname(p), { recursive: true });
    fs.writeFileSync(p, buf);
  };

  if (config.skills.length > limits.maxSkills) throw new Error(`${config.skills.length} skills exceeds ${limits.maxSkills}`);
  const errors = [];
  const report = { skills: [] };

  for (const skill of config.skills) {
    const base = `skills/${skill.name}`;
    const files = new Map(); // rel -> Buffer
    const index = {
      schema: "hve-squad-copilot-code-index/1",
      skill: skill.name,
      package: { name: pkg.baseName, channel: ch.channel, version, label, manifestVersion, upstream },
      siblingSkills: skill.siblingSkills || [],
      refs: {}, excluded: {}, roles: {}, skills: {}, notShipped: { roles: [], skills: [] },
    };
    const add = (rel, data) => { if (files.has(rel)) throw new Error(`${skill.name}: duplicate ${rel}`); files.set(rel, Buffer.isBuffer(data) ? data : Buffer.from(data, "utf8")); };

    for (const rel of skill.authored || []) {
      const p = path.join(srcRoot, "skills", skill.name, rel);
      add(rel, substitute(fs.readFileSync(p, "utf8"), vars));
    }
    for (const c of skill.copy || []) {
      const candidates = [c.from].flat();
      const from = candidates.find((f) => pluginFiles.includes(f));
      if (!from) {
        if (c.optional) continue;
        throw new Error(`${skill.name}: ${candidates.join(" or ")} is missing from the plugin build`);
      }
      add(c.to, read(from));
      if (from.startsWith("skills/squad/")) index.refs[refKey(from)] = { file: c.to };
      else index.refs[c.to] = { file: c.to, source: from };
    }
    for (const b of skill.bundles || []) {
      const sources = [...selectFiles(pluginFiles, b.include, b.exclude)];
      for (const f of b.files || []) if (!sources.includes(f)) sources.push(f);
      if (!sources.length) throw new Error(`${skill.name}: bundle ${b.to} matched no files`);
      const sections = sources.map((s) => ({ key: refKey(s), label: refKey(s), source: s, text: read(s) }));
      const { text, ranges } = renderBundle({ title: b.title, intro: [b.intro || "", `Generated by scripts/build-copilot-code-package.mjs from ${upstream.repo} ${upstream.version}. Do not edit. Read one section with \`node scripts/hve-squad.mjs ref <path>\` or view the line range below.`].filter(Boolean), sections });
      add(b.to, text);
      for (const s of sections) index.refs[s.key] = { file: b.to, ...ranges[s.key], source: s.source };
    }
    for (const [k, why] of Object.entries(skill.excluded || {})) index.excluded[refKey(k)] = why;

    const charterTexts = [];
    for (const rb of skill.roleBundles || []) {
      const sources = selectFiles(pluginFiles, rb.include, rb.exclude);
      if (!sources.length) throw new Error(`${skill.name}: role bundle ${rb.to} matched no files`);
      const sections = sources.map((s) => {
        const text = read(s);
        charterTexts.push(text);
        const fm = parseFrontmatter(text).data;
        if (!fm.name) throw new Error(`${s}: agent file has no name`);
        if (index.roles[fm.name]) throw new Error(`duplicate agent name '${fm.name}' (${s})`);
        const disabled = String(fm["disable-model-invocation"]).toLowerCase() === "true";
        index.roles[fm.name] = {
          file: rb.to, source: s, dispatchable: !disabled,
          userInvocable: String(fm["user-invocable"]).toLowerCase() === "true",
          ...(typeof fm.model === "string" && fm.model ? { model: fm.model } : {}),
          description: (fm.description || "").slice(0, 300),
        };
        return { key: fm.name, label: fm.name, source: s, text };
      });
      const { text, ranges } = renderBundle({ title: rb.title, intro: [rb.intro || "", `Generated from ${upstream.repo} ${upstream.version}. Do not edit. Read one charter with \`node scripts/hve-squad.mjs role "<Agent Name>"\` or view the line range below.`].filter(Boolean), sections });
      add(rb.to, text);
      for (const s of sections) Object.assign(index.roles[s.key], ranges[s.key]);
    }
    if (skill.skillBundle) {
      const sb = skill.skillBundle;
      const shipped = new Map();
      for (const s of upstreamPlugin.skills || []) shipped.set(s.replace(/\/$/, "").split("/").pop(), s.replace(/\/$/, ""));
      const chartersRel = "skills/squad/references/role-charters.json";
      const routed = pluginFiles.includes(chartersRel) ? routedSkills(read(chartersRel)) : [];
      const wanted = [...new Set([...referencedSkills(charterTexts), ...routed])].sort();
      const sections = [];
      for (const name of wanted) {
        if ((sb.exclude || {})[name]) { index.excluded[`skill:${name}`] = sb.exclude[name]; continue; }
        if (!shipped.has(name)) { index.notShipped.skills.push(name); continue; }
        const src = `${shipped.get(name)}/SKILL.md`;
        if (!fs.existsSync(path.join(pluginDir, src))) throw new Error(`referenced skill ${name}: ${src} missing from the plugin build`);
        const text = read(src);
        const fm = parseFrontmatter(text).data;
        index.skills[name] = { file: sb.to, source: src, description: (fm.description || "").slice(0, 300) };
        sections.push({ key: name, label: name, source: src, text });
      }
      const { text, ranges } = renderBundle({ title: sb.title, intro: [sb.intro || "", `Generated from ${upstream.repo} ${upstream.version}: the SKILL.md of every HVE Core skill the bundled charters name. Each skill's own references/ and scripts/ are not included. Read one with \`node scripts/hve-squad.mjs skill <name>\`.`].filter(Boolean), sections });
      add(sb.to, text);
      for (const s of sections) Object.assign(index.skills[s.key], ranges[s.key]);
    }
    if (skill.coordinatorAgentFile) {
      const fm = parseFrontmatter(read(skill.coordinatorAgentFile)).data;
      for (const a of fm.agents || []) if (!index.roles[a]) index.notShipped.roles.push(a);
    }
    if (skill.accountFor) {
      const covered = new Set([...(skill.copy || []).flatMap((c) => c.from), ...Object.keys(skill.excluded || {})]);
      for (const b of skill.bundles || []) for (const f of [...selectFiles(pluginFiles, b.include, b.exclude), ...(b.files || [])]) covered.add(f);
      for (const extra of skill.accountForAlsoCoveredBy || []) for (const f of selectFiles(pluginFiles, [extra])) covered.add(f);
      for (const f of selectFiles(pluginFiles, skill.accountFor)) if (!covered.has(f)) errors.push(`${skill.name}: upstream ${f} is not copied, bundled or excluded in build.config.json`);
    }
    if (skill.roleClassesFrom) index.roleClasses = assignmentClasses(read(skill.roleClassesFrom));
    if (skill.runtime) add("scripts/hve-squad.mjs", fs.readFileSync(path.join(srcRoot, "runtime", "hve-squad.mjs")));
    if (skill.runtime || skill.index) add("references/package-index.json", JSON.stringify(index, null, 2) + "\n");

    // Limits and naming (Learn: companion file rules; agentskills.io frontmatter).
    const smd = files.get("SKILL.md");
    if (!smd) errors.push(`${skill.name}: SKILL.md missing`);
    else for (const p of validateSkillFrontmatter(skill.name, smd.toString("utf8")).problems) errors.push(`${skill.name}/SKILL.md: ${p}`);
    const companions = [...files.keys()].filter((f) => f !== "SKILL.md");
    let total = 0;
    for (const rel of companions) {
      const n = files.get(rel).length;
      total += n;
      if (n > limits.maxCompanionBytes) errors.push(`${skill.name}/${rel}: ${n} bytes exceeds ${limits.maxCompanionBytes}`);
      for (const p of checkCompanionPath(rel)) errors.push(`${skill.name}/${rel}: ${p}`);
    }
    if (companions.length > limits.maxCompanions) errors.push(`${skill.name}: ${companions.length} companion files exceeds ${limits.maxCompanions}`);
    if (total > limits.maxCompanionTotalBytes) errors.push(`${skill.name}: companions total ${total} bytes exceeds ${limits.maxCompanionTotalBytes}`);
    if (base.length + 2 > 256) errors.push(`${skill.name}: folder path too long`);
    for (const [rel, buf] of [...files.entries()].sort((a, b) => a[0].localeCompare(b[0]))) put(`${base}/${rel}`, buf);
    report.skills.push({
      name: skill.name, companions: companions.length, companionBytes: total,
      refs: Object.keys(index.refs).length, roles: Object.keys(index.roles).length, hveCoreSkills: Object.keys(index.skills).length,
      excluded: Object.keys(index.excluded).length, notShipped: index.notShipped,
    });
  }
  if (errors.length) throw new Error(`package validation failed:\n  - ${errors.join("\n  - ")}`);

  const m = config.manifest;
  const schemaVer = manifestVersion === "devPreview" ? "vDevPreview" : `v${manifestVersion}`;
  const manifest = {
    $schema: `https://developer.microsoft.com/json-schemas/teams/${schemaVer}/MicrosoftTeams.schema.json`,
    manifestVersion,
    version,
    id: appId,
    ...(manifestVersion === "devPreview" ? { packageName: m.packageName } : {}),
    developer: m.developer,
    name: channelConfig.name,
    description: { short: substitute(m.description.short, vars), full: substitute(m.description.full, vars) },
    icons: { color: "color.png", outline: "outline.png" },
    accentColor: m.accentColor,
    agentSkills: config.skills.map((s) => ({ folder: `./skills/${s.name}` })),
  };
  if (manifest.name.short.length > 30) throw new Error("name.short exceeds 30 characters");
  if (manifest.description.short.length > 80) throw new Error("description.short exceeds 80 characters");
  if (manifest.description.full.length > 4000) throw new Error("description.full exceeds 4000 characters");
  put("manifest.json", JSON.stringify(manifest, null, 2) + "\n");
  put("color.png", fs.readFileSync(path.join(srcRoot, "icons", "color.png")));
  put("outline.png", fs.readFileSync(path.join(srcRoot, "icons", "outline.png")));

  const order = ["manifest.json", "color.png", "outline.png", ...[...zipEntries.keys()].filter((k) => k.startsWith("skills/")).sort()];
  const zip = buildZip(order.map((name) => ({ name, data: zipEntries.get(name) })));
  const zipName = substitute(channelConfig.zipName, vars);
  if (!/^[A-Za-z0-9._-]+\.zip$/.test(zipName)) throw new Error(`invalid zip name ${zipName}`);
  const zipPath = path.join(outDir, zipName);
  fs.writeFileSync(zipPath, zip);
  const result = {
    package: pkg.baseName, channel: ch.channel, appId, version, label, manifestVersion, upstream,
    zip: { path: zipPath, name: zipName, bytes: zip.length, sha256: sha256Hex(zip), entries: order.length },
    ...report,
  };
  fs.writeFileSync(path.join(outDir, "build-report.json"), JSON.stringify(result, null, 2) + "\n");
  return result;
}

// --------------------------------------------------------------------- CLI

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    if (!argv[i].startsWith("--")) continue;
    const k = argv[i].slice(2).replace(/-([a-z])/g, (_, c) => c.toUpperCase());
    const v = argv[i + 1];
    if (v === undefined || v.startsWith("--")) out[k] = true; else { out[k] = v; i++; }
  }
  return out;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const a = parseArgs(process.argv.slice(2));
  if (!a.pluginDir || a.pluginDir === true) {
    process.stderr.write("usage: build-copilot-code-package.mjs --plugin-dir <built plugin> [--channel stable|preview] [--out-dir d] [--manifest-version 1.28] [--upstream-ref v0.23.1] [--config f]\n");
    process.exitCode = 64;
  } else {
    try {
      const r = buildPackage(a);
      process.stdout.write(JSON.stringify(r, null, 2) + "\n");
    } catch (e) {
      process.stderr.write(`build-copilot-code-package: ${e.message}\n`);
      process.exitCode = 1;
    }
  }
}
