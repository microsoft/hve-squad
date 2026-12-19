// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { execFileSync } from "node:child_process";
import { readFileSync, readdirSync, lstatSync, mkdirSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { canonical, checkText, sha256 } from "./policy.js";

// This is an offline, reviewed-generation adapter, NOT a Search/Foundry
// client. The event and trusted source identity must come from an independently
// protected merge runner; neither an entry nor a proposal can grant approval.
export const GLOBAL_ENTRY_ROOT = "squad-src/.github/skills/squad/learnings/entries/";
const digest = /^sha256:[0-9a-f]{64}$/;
const hex32 = /^[0-9a-f]{32}$/;
const id = /^SL-[0-9a-f]{32}$/;
const anyId = /^SL-(?:[0-9a-f]{32}|[0-9]{3,})$/;
const entryPath = /^entries\/[a-z0-9]+(?:-[a-z0-9]+)*\.md$/;
const changedPath = /^squad-src\/\.github\/skills\/squad\/learnings\/entries\/[a-z0-9]+(?:-[a-z0-9]+)*\.md$/;
const today = () => new Date().toISOString().slice(0, 10);
const ordinal = (a: string, b: string) => a < b ? -1 : a > b ? 1 : 0;
function fail(): never { throw new Error("global-index-invalid"); }
const exactKeys = (value: unknown, keys: string[]): value is Record<string, unknown> =>
  !!value && typeof value === "object" && !Array.isArray(value) &&
  Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key));
const integer = (value: unknown, min: number, max: number): value is number =>
  Number.isInteger(value) && (value as number) >= min && (value as number) <= max;
const validDate = (value: unknown): value is string =>
  typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
  !Number.isNaN(Date.parse(`${value}T00:00:00Z`)) &&
  new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value && value <= today();
const arrayOf = (value: unknown, pattern: RegExp, min: number, max: number): value is string[] =>
  Array.isArray(value) && value.length >= min && value.length <= max &&
  value.every(item => typeof item === "string" && pattern.test(item)) &&
  new Set(value).size === value.length && (!value.includes("*") || value.length === 1);

function strictUtf8(bytes: Uint8Array, max: number) {
  if (!(bytes instanceof Uint8Array) || bytes.length < 1 || bytes.length > max) fail();
  let text: string;
  try { text = new TextDecoder("utf-8", { fatal: true }).decode(bytes); } catch { return fail(); }
  if (text.startsWith("\ufeff") || Buffer.byteLength(text, "utf8") !== bytes.length) fail();
  return text;
}

function canonicalDocument(bytes: Uint8Array, max: number): Record<string, unknown> {
  const text = strictUtf8(bytes, max);
  let parsed: unknown;
  try { parsed = JSON.parse(text); } catch { return fail(); }
  // The cold publisher writes canonical, sorted-key JSON and one LF. Exact
  // re-encoding also rejects duplicate/escaped duplicate keys and coercions.
  if (text !== `${canonical(parsed)}\n` || !parsed || typeof parsed !== "object" ||
    Array.isArray(parsed)) fail();
  return parsed as Record<string, unknown>;
}

export interface CanonicalGlobalEntry {
  id: string;
  trigger: string;
  rule: string;
  date_added: string;
  last_verified: string;
  supersedes: string[];
  profiles: string[];
  packs: string[];
  roles: string[];
}

// Strict subset of the shipped 1.0 frontmatter: text is validated here and
// again by the existing cold publisher. A future YAML variant fails closed.
export function parseGlobalEntry(bytes: Uint8Array): CanonicalGlobalEntry {
  const text = strictUtf8(bytes, 8192);
  const match = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(text);
  if (!match || Buffer.byteLength(match[0], "utf8") > 2048) fail();
  const keys = ["schemaVersion", "id", "scope", "profiles", "packs", "roles", "trigger",
    "rule", "source_context", "date_added", "last_verified", "supersedes"];
  const fields: Record<string, unknown> = Object.create(null) as Record<string, unknown>;
  for (const line of match[1]!.split(/\r?\n/)) {
    const pair = /^([a-z][A-Za-z_]*): (.*)$/.exec(line);
    if (!pair || !keys.includes(pair[1]!) || Object.hasOwn(fields, pair[1]!)) fail();
    const key = pair[1]!;
    const raw = pair[2]!;
    let value: unknown;
    if (["profiles", "packs", "roles", "supersedes"].includes(key)) {
      if (!/^\[(?:[^\[\]{}#\n]*)\]$/.test(raw)) fail();
      const inner = raw.slice(1, -1);
      value = inner ? inner.split(/, /).map(part => {
        if (part.startsWith('"')) { try { return JSON.parse(part) as unknown; } catch { return fail(); } }
        return part;
      }) : [];
    } else if (raw.startsWith('"')) {
      try { value = JSON.parse(raw); } catch { return fail(); }
    } else if (raw.startsWith("'") && raw.endsWith("'")) {
      value = raw.slice(1, -1).replace(/''/g, "'");
    } else {
      if (!raw || /[!&*#<>`{}|\\]/.test(raw) || /^(?:true|false|null|\d{4}-\d{2}-\d{2})$/.test(raw)) fail();
      value = raw;
    }
    fields[key] = value;
  }
  if (!exactKeys(fields, keys) || fields.schemaVersion !== "1.0" ||
    fields.scope !== "upstream" || typeof fields.id !== "string" || !id.test(fields.id) ||
    !arrayOf(fields.profiles, /^(?:[a-z][a-z0-9-]{0,63}|\*)$/, 1, 16) ||
    !arrayOf(fields.packs, /^(?:[a-z][a-z0-9-]{0,63}|\*)$/, 1, 16) ||
    !arrayOf(fields.roles, /^(?:[a-z][a-z0-9-]{0,63}|\*)$/, 1, 16) ||
    !arrayOf(fields.supersedes, anyId, 0, 16) ||
    fields.supersedes.includes(fields.id) ||
    !validDate(fields.date_added) || !validDate(fields.last_verified) ||
    fields.last_verified < fields.date_added) fail();
  for (const key of ["trigger", "rule", "source_context"]) {
    const value = fields[key];
    if (typeof value !== "string") fail();
    checkText(value, key === "rule" ? 512 : 160, true);
  }
  checkText([fields.trigger, fields.rule, fields.source_context].join(""), 832, true);
  checkText([fields.trigger, fields.rule, fields.source_context].join(" "), 834, true);
  const body = text.slice(match[0].length).replace(/^<!--\r?\nCopyright \(c\) Microsoft Corporation\.\r?\nLicensed under the MIT license\.\r?\n-->\r?\n/, "").trim();
  if (Buffer.byteLength(body, "utf8") > 6144) fail();
  const lines = body.split(/\r?\n/).filter(Boolean);
  for (const line of lines) checkText(line, 6144, true);
  if (body) {
    checkText([fields.trigger, fields.rule, fields.source_context, ...lines].join(""), 8192, true);
    checkText([fields.trigger, fields.rule, fields.source_context, ...lines].join(" "), 8192, true);
  }
  return {
    id: fields.id as string, trigger: fields.trigger as string, rule: fields.rule as string,
    date_added: fields.date_added, last_verified: fields.last_verified,
    supersedes: fields.supersedes, profiles: fields.profiles,
    packs: fields.packs, roles: fields.roles
  } as CanonicalGlobalEntry;
}

export interface IndexedGlobalEntry extends CanonicalGlobalEntry {
  sourceScope: "global";
  relativePath: string;
  fileDigest: string;
  commit: string;
}

export interface GlobalGeneration {
  generation: number;
  commit: string;
  corpusGenerationDigest: string;
  sourceGenerationDigest: string;
  indexDigest: string;
  entries: IndexedGlobalEntry[];
  tombstones: string[];
  tombstoneProofs: Record<string, string>;
  deletedIds: string[];
}

export interface ProtectedGlobalMerge {
  event: "protected-default-branch-push";
  ref: string;
  protected: boolean;
  commit: string;
  changedPaths: string[];
  sourceId: string;
  indexBytes: Uint8Array;
  provenanceBytes: Uint8Array;
  // Complete reviewed per-file corpus, not PR/staging/issue/tenant input.
  entryBytes: ReadonlyMap<string, Uint8Array>;
}

function assertMergeSource(input: ProtectedGlobalMerge, trustedSourceId: string, defaultRef: string) {
  if (input.event !== "protected-default-branch-push" || input.protected !== true ||
    input.ref !== defaultRef || !/^refs\/heads\/[a-z0-9-]+$/.test(defaultRef) ||
    !/^[0-9a-f]{40}$/.test(input.commit) || input.sourceId !== trustedSourceId ||
    !hex32.test(trustedSourceId) || !Array.isArray(input.changedPaths) ||
    input.changedPaths.length < 1 || input.changedPaths.length > 4096 ||
    new Set(input.changedPaths).size !== input.changedPaths.length ||
    input.changedPaths.some(path => typeof path !== "string" || !changedPath.test(path)) ||
    !(input.entryBytes instanceof Map) || input.entryBytes.size > 4096) fail();
}

function validateMerge(input: ProtectedGlobalMerge, prior: GlobalGeneration | null,
  trustedSourceId: string, defaultRef: string): GlobalGeneration {
  assertMergeSource(input, trustedSourceId, defaultRef);
  const index = canonicalDocument(input.indexBytes, 4194304);
  const pin = canonicalDocument(input.provenanceBytes, 32768);
  if (!exactKeys(index, ["schemaVersion", "kind", "generation", "generatedAt",
    "corpusGenerationDigest", "sources", "entries", "tombstones"]) ||
    index.schemaVersion !== "1.0" || index.kind !== "pack" ||
    !integer(index.generation, 1, 2147483647) ||
    typeof index.generatedAt !== "string" ||
    !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(index.generatedAt) ||
    Number.isNaN(Date.parse(index.generatedAt)) ||
    new Date(index.generatedAt).toISOString().slice(0, 19) !== index.generatedAt.slice(0, 19) ||
    Date.parse(index.generatedAt) > Date.now() ||
    typeof index.corpusGenerationDigest !== "string" || !digest.test(index.corpusGenerationDigest) ||
    !Array.isArray(index.sources) || index.sources.length < 1 || index.sources.length > 2 ||
    !Array.isArray(index.entries) || index.entries.length > 4096 ||
    !Array.isArray(index.tombstones) || index.tombstones.length > 4096 ||
    !exactKeys(pin, ["schemaVersion", "kind", "sourceId", "scope", "relativePath",
      "fileDigest", "corpusGenerationDigest", "suppressedIds", "legacy"]) ||
    pin.schemaVersion !== "1.0" || pin.kind !== "pack" || pin.scope !== "upstream" ||
    pin.relativePath !== "index.json" || pin.fileDigest !== sha256(strictUtf8(input.indexBytes, 4194304)) ||
    pin.corpusGenerationDigest !== index.corpusGenerationDigest ||
    !Array.isArray(pin.suppressedIds) || pin.suppressedIds.length > 4096) fail();
  const sources = new Map<string, { kind: string; generationDigest: string }>();
  for (const source of index.sources) {
    if (!exactKeys(source, ["sourceId", "kind", "generationDigest"]) ||
      typeof source.sourceId !== "string" || !hex32.test(source.sourceId) ||
      typeof source.generationDigest !== "string" || !digest.test(source.generationDigest) ||
      sources.has(source.sourceId) ||
      (source.sourceId === trustedSourceId ? source.kind !== "shipped" : source.kind !== "legacy-shared")) fail();
    sources.set(source.sourceId, { kind: source.kind as string, generationDigest: source.generationDigest });
  }
  if (!sources.has(trustedSourceId)) fail();

  const tuples: string[] = [];
  const ownTuples: string[] = [];
  const knownIds = new Set<string>();
  const rowSources = new Map<string, string>();
  const active = new Map<string, IndexedGlobalEntry>();
  const pathIds = new Map<string, string>();
  let legacySourceId: string | null = null;
  let legacyDigest: string | null = null;
  for (const row of index.entries) {
    if (!exactKeys(row, ["sourceId", "id", "scope", "relativePath", "profiles", "packs",
      "roles", "triggerKeys", "dateAdded", "lastVerified", "supersedes", "fileDigest",
      "fileUtf8Bytes", "ruleUtf8Bytes", "legacySpan", "protected"]) ||
      typeof row.sourceId !== "string" || !sources.has(row.sourceId) ||
      row.scope !== "upstream" || typeof row.id !== "string" ||
      !anyId.test(row.id) || knownIds.has(row.id) ||
      typeof row.fileDigest !== "string" || !digest.test(row.fileDigest) ||
      !validDate(row.dateAdded) || !validDate(row.lastVerified) ||
      row.lastVerified < row.dateAdded ||
      !arrayOf(row.profiles, /^(?:[a-z][a-z0-9-]{0,63}|\*)$/, 1, 16) ||
      !arrayOf(row.packs, /^(?:[a-z][a-z0-9-]{0,63}|\*)$/, 1, 16) ||
      !arrayOf(row.roles, /^(?:[a-z][a-z0-9-]{0,63}|\*)$/, 1, 16) ||
      !arrayOf(row.supersedes, anyId, 0, 16) ||
      !arrayOf(row.triggerKeys, /^[a-z][a-z0-9-]{0,31}$/, 0, 8) ||
      row.supersedes.includes(row.id) || typeof row.protected !== "boolean") fail();
    knownIds.add(row.id);
    rowSources.set(row.id, row.sourceId);
    const tuple = JSON.stringify([row.sourceId, row.scope, row.id, row.fileDigest, row.supersedes]);
    tuples.push(tuple);
    if (row.sourceId === trustedSourceId) {
      if (typeof row.relativePath !== "string" || !entryPath.test(row.relativePath) ||
        !id.test(row.id) || row.legacySpan !== null || row.protected !== false ||
        !integer(row.fileUtf8Bytes, 1, 8192) || !integer(row.ruleUtf8Bytes, 1, 512) ||
        Buffer.byteLength(canonical(row), "utf8") > 768 ||
        pathIds.has(row.relativePath)) fail();
      const bytes = input.entryBytes.get(row.relativePath);
      if (!bytes || bytes.length !== row.fileUtf8Bytes ||
        sha256(strictUtf8(bytes, 8192)) !== row.fileDigest) fail();
      const entry = parseGlobalEntry(bytes);
      if (entry.id !== row.id || entry.date_added !== row.dateAdded ||
        entry.last_verified !== row.lastVerified ||
        Buffer.byteLength(entry.rule, "utf8") !== row.ruleUtf8Bytes ||
        canonical(entry.profiles) !== canonical(row.profiles) ||
        canonical(entry.packs) !== canonical(row.packs) ||
        canonical(entry.roles) !== canonical(row.roles) ||
        canonical(entry.supersedes) !== canonical(row.supersedes)) fail();
      pathIds.set(row.relativePath, row.id);
      active.set(row.id, {
        ...entry, sourceScope: "global", relativePath: row.relativePath,
        fileDigest: row.fileDigest, commit: input.commit
      });
      ownTuples.push(tuple);
    } else {
      // Reviewed legacy rows remain metadata only. They are never uploaded
      // or made queryable by this adapter without a separately approved conversion.
      if (!/^SL-[0-9]{3,}$/.test(row.id) || row.relativePath !== "shared-learnings.md" ||
        !integer(row.fileUtf8Bytes, 1, 1048576) || !integer(row.ruleUtf8Bytes, 1, 512) ||
        !exactKeys(row.legacySpan, ["offset", "utf8Bytes", "digest"]) ||
        !integer(row.legacySpan.offset, 0, 1048575) ||
        !integer(row.legacySpan.utf8Bytes, 1, 1024) ||
        typeof row.legacySpan.digest !== "string" || !digest.test(row.legacySpan.digest) ||
        row.protected !== false || row.supersedes.length !== 0 ||
        Buffer.byteLength(canonical(row), "utf8") > 768) fail();
      if (legacySourceId !== null && legacySourceId !== row.sourceId) fail();
      legacySourceId = row.sourceId;
      legacyDigest = row.fileDigest;
    }
  }
  if (input.entryBytes.size !== active.size ||
    [...input.entryBytes.keys()].some(path => !pathIds.has(path)) ||
    sources.size !== (legacySourceId === null ? 1 : 2) ||
    sources.get(trustedSourceId)?.generationDigest !== sha256(`[${ownTuples.sort(ordinal).join(",")}]`) ||
    (legacySourceId !== null && (sources.get(legacySourceId)?.generationDigest !== legacyDigest ||
      !exactKeys(pin.legacy, ["relativePath", "digest"]) ||
      pin.legacy.relativePath !== "shared-learnings.md" || pin.legacy.digest !== legacyDigest)) ||
    (legacySourceId === null && pin.legacy !== null) ||
    pin.sourceId !== (legacySourceId ?? trustedSourceId)) fail();

  const tombTuples: string[] = [];
  const suppressed = new Set<string>();
  const proofs: Record<string, string> = Object.create(null) as Record<string, string>;
  for (const tomb of index.tombstones) {
    if (!exactKeys(tomb, ["sourceId", "scope", "id", "byId", "approvedGenerationDigest", "state"]) ||
      tomb.scope !== "upstream" || tomb.state !== "superseded" ||
      typeof tomb.sourceId !== "string" || !sources.has(tomb.sourceId) ||
      typeof tomb.id !== "string" || !knownIds.has(tomb.id) || suppressed.has(tomb.id) ||
      rowSources.get(tomb.id) !== tomb.sourceId ||
      typeof tomb.byId !== "string" || !active.has(tomb.byId) ||
      !(active.get(tomb.byId)?.supersedes.includes(tomb.id)) ||
      typeof tomb.approvedGenerationDigest !== "string" ||
      !digest.test(tomb.approvedGenerationDigest) ||
      (!prior && tomb.sourceId === trustedSourceId) ||
      (prior?.tombstoneProofs[tomb.id] !== undefined &&
        prior.tombstoneProofs[tomb.id] !== tomb.approvedGenerationDigest) ||
      (prior?.entries.some(item => item.id === tomb.id) &&
        tomb.approvedGenerationDigest !== prior.sourceGenerationDigest) ||
      (legacySourceId !== null && tomb.sourceId === legacySourceId &&
        tomb.approvedGenerationDigest !== legacyDigest)) fail();
    suppressed.add(tomb.id);
    proofs[tomb.id] = tomb.approvedGenerationDigest;
    tombTuples.push(JSON.stringify([tomb.sourceId, tomb.scope, tomb.id, tomb.byId,
      tomb.approvedGenerationDigest, tomb.state]));
  }
  for (const entry of active.values()) {
    if (entry.supersedes.some(target => !suppressed.has(target))) fail();
    const visited = new Set<string>();
    let cursor = entry.id;
    while (true) {
      if (visited.has(cursor)) fail();
      visited.add(cursor);
      const current = active.get(cursor);
      const next = current?.supersedes[0];
      if (!next || !active.has(next)) break;
      cursor = next;
    }
  }
  if (canonical([...suppressed].sort(ordinal)) !== canonical(pin.suppressedIds) ||
    index.corpusGenerationDigest !== sha256(`{"entries":[${tuples.sort(ordinal).join(",")}],"tombstones":[${tombTuples.sort(ordinal).join(",")}]}`)) fail();
  const retained = [...active.values()].filter(item => !suppressed.has(item.id));
  const deleted = prior?.entries.filter(old => !active.has(old.id) && !suppressed.has(old.id)) ?? [];
  if (prior) {
    const paths = new Set(input.changedPaths.map(path => `entries/${path.slice(GLOBAL_ENTRY_ROOT.length)}`));
    if (retained.some(item => {
      const old = prior.entries.find(candidate => candidate.id === item.id);
      return old && (old.relativePath !== item.relativePath ||
        (old.fileDigest !== item.fileDigest && !paths.has(item.relativePath)));
    }) || deleted.some(item => !paths.has(item.relativePath)) ||
      retained.some(item => !prior.entries.some(old => old.id === item.id) &&
        !paths.has(item.relativePath)) ||
      retained.some(item => prior.deletedIds.includes(item.id)) ||
      prior.tombstones.some(value => !suppressed.has(value)) ||
      prior.deletedIds.some(value => active.has(value))) fail();
  }
  return {
    generation: index.generation, commit: input.commit,
    corpusGenerationDigest: index.corpusGenerationDigest,
    sourceGenerationDigest: sources.get(trustedSourceId)!.generationDigest,
    indexDigest: pin.fileDigest as string,
    entries: retained.sort((a, b) => ordinal(a.id, b.id)),
    tombstones: [...suppressed].sort(ordinal),
    tombstoneProofs: proofs,
    deletedIds: [...new Set([...(prior?.deletedIds ?? []), ...deleted.map(item => item.id)])].sort(ordinal)
  };
}

export interface GlobalIndexSink {
  current(): GlobalGeneration | null;
  // prepare/verify/activate are local fake ports. A real index swap and
  // retrieval canary are NOT implemented or authorized here.
  prepare(generation: GlobalGeneration): Promise<void>;
  verify(generation: GlobalGeneration): Promise<boolean>;
  activate(generation: GlobalGeneration): Promise<void>;
}

export class LocalFakeGlobalIndexSink implements GlobalIndexSink {
  private good: GlobalGeneration | null = null;
  private staging: GlobalGeneration | null = null;
  failAt: "prepare" | "verify" | "activate" | null = null;
  current() { return this.good ? structuredClone(this.good) : null; }
  async prepare(next: GlobalGeneration) {
    if (this.failAt === "prepare") throw new Error("fake-index-failure");
    this.staging = structuredClone(next);
  }
  async verify(next: GlobalGeneration) {
    return this.failAt !== "verify" && this.staging !== null &&
      canonical(this.staging) === canonical(next) &&
      this.staging.entries.every(item => item.sourceScope === "global" &&
        item.commit === next.commit);
  }
  async activate(next: GlobalGeneration) {
    if (this.failAt === "activate" || !await this.verify(next)) throw new Error("fake-index-failure");
    this.good = structuredClone(this.staging);
    this.staging = null;
  }
}

export class GlobalIndexCoordinator {
  private queue: Promise<unknown> = Promise.resolve();
  constructor(private readonly sink: GlobalIndexSink, private readonly trustedSourceId: string,
    private readonly defaultRef = "refs/heads/main") {}
  ingest(input: ProtectedGlobalMerge): Promise<"activated" | "duplicate" | "stale"> {
    const work = this.queue.catch(() => undefined).then(async () => {
      const prior = this.sink.current();
      assertMergeSource(input, this.trustedSourceId, this.defaultRef);
      if (prior) {
        const old = canonicalDocument(input.indexBytes, 4194304);
        if (integer(old.generation, 1, 2147483647) &&
          old.generation < prior.generation) {
          // Ignore older protected pushes without examining their older
          // supersession against the current generation or ever rolling back.
          const pin = canonicalDocument(input.provenanceBytes, 32768);
          if (pin.fileDigest !== sha256(strictUtf8(input.indexBytes, 4194304)) ||
            pin.corpusGenerationDigest !== old.corpusGenerationDigest ||
            pin.scope !== "upstream") fail();
          return "stale";
        }
      }
      const candidate = validateMerge(input, prior, this.trustedSourceId, this.defaultRef);
      if (prior && candidate.generation === prior.generation) {
        if (candidate.commit !== prior.commit ||
          candidate.corpusGenerationDigest !== prior.corpusGenerationDigest ||
          candidate.indexDigest !== prior.indexDigest) fail();
        return "duplicate";
      }
      if (prior && candidate.generation !== prior.generation + 1) fail();
      await this.sink.prepare(candidate);
      if (!await this.sink.verify(candidate)) throw new Error("fake-index-canary-failed");
      await this.sink.activate(candidate);
      return "activated";
    });
    this.queue = work;
    return work;
  }
}

// An explicit local test interface for the disabled workflow. No fetch,
// Azure/GitHub/Foundry SDK, credential, upload endpoint or OIDC call exists.
export async function uploadFakeMerge(root: string, tempRoot: string, commit: string,
  before: string, ref: string, protectedRef: boolean) {
  if (!/^[0-9a-f]{40}$/.test(before) || !/^[0-9a-f]{40}$/.test(commit) ||
    !protectedRef || ref !== "refs/heads/main") fail();
  const base = resolve(root);
  const changedPaths = execFileSync("git", ["diff", "--name-only", "-z", before, commit,
    "--", `${GLOBAL_ENTRY_ROOT}*.md`], { cwd: base, encoding: "utf8" }).split("\0").filter(Boolean);
  const corpus = join(base, "squad-src/.github/skills/squad/learnings");
  const entries = new Map<string, Uint8Array>();
  for (const dirent of readdirSync(join(corpus, "entries"), { withFileTypes: true })) {
    if (dirent.name === ".gitkeep") continue;
    if (!dirent.isFile() || !entryPath.test(`entries/${dirent.name}`)) fail();
    const path = `entries/${dirent.name}`;
    if (!lstatSync(join(corpus, path)).isFile()) fail();
    entries.set(path, readFileSync(join(corpus, path)));
  }
  const index = readFileSync(join(corpus, "index.json"));
  const pin = readFileSync(join(corpus, "provenance.json"));
  // Shipped identity is a separate operator-bound input, never a self-asserted
  // sourceId from the index, entry metadata or a proposed review object.
  const sourceId = process.env.SQUAD_IQ_TRUSTED_SHIPPED_SOURCE_ID;
  if (!sourceId) fail();
  const sink = new LocalFakeGlobalIndexSink();
  const result = await new GlobalIndexCoordinator(sink, sourceId).ingest({
    event: "protected-default-branch-push", ref, protected: protectedRef, commit, sourceId,
    changedPaths, indexBytes: index, provenanceBytes: pin, entryBytes: entries
  });
  if (result !== "activated") fail();
  mkdirSync(tempRoot, { recursive: true });
  const generation = sink.current();
  if (!generation) fail();
  writeFileSync(join(tempRoot, "squad-iq-global-FAKE-LOCAL-ONLY.json"),
    `${canonical(generation)}\n`, { flag: "wx" });
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  if (process.argv[2] !== "--sanitize-and-upload-fake-local") process.exitCode = 2;
  else uploadFakeMerge(process.cwd(), process.env.RUNNER_TEMP ?? "", process.env.GITHUB_SHA ?? "",
    process.env.GITHUB_BEFORE ?? "", process.env.GITHUB_REF ?? "",
    process.env.GITHUB_REF_PROTECTED === "true").catch(() => { process.exitCode = 2; });
}
