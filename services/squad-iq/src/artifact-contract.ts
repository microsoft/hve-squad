// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { Ajv2020, type ValidateFunction } from "ajv/dist/2020.js";

type JsonObject = Record<string, unknown>;
export type RegistryScope = "workspace" | "squad" | "member";
export type ArtifactKind = "learning" | "global-learning" | "project-history";
export type ScopeKind = "private" | "project" | "organization" | "global";
export type ArtifactOperation = "read" | "query" | "propose" | "write" | "capability";
export type Collection = {
  kind: ArtifactKind; scopeKind: ScopeKind; boundaryId: string; collectionId: string;
};
// Inert P09-T02 target fields. The canonical v2 schema discriminates by
// target.type and requires the matching shape; this type never carries a token.
export type ArtifactTargetConfiguration =
  | { graphCloud: "public" | "usgov" | "china"; siteId: string; libraryId: string; folderId: string }
  | { cloud: "public" | "usgov" | "china"; accountHost: string; container: string;
      prefix?: string; manifestId?: string }
  | { host: string; owner: string; repository: string; installationId: string;
      ref: string; path: string; moderatorRouteId?: string }
  | { endpointHost: string; apiVersion: string; knowledgeBaseId: string;
      indexId: string; reachableSourceSet: string[] };
export type ArtifactBinding = {
  bindingId: string;
  profile: { id: "fake-artifact" | "sharepoint-library" | "azure-blob" | "github-repository" | "foundry-iq"; version: "1.0" };
  target: { type: ArtifactBinding["profile"]["id"]; targetId: string; audience: string;
    tenantBoundaryId: string; configuration?: ArtifactTargetConfiguration };
  authRef: string; allowedRoles: string[]; allowedConnectors: string[];
  semanticMapping?: { indexId: string; sourceCollectionId: string; generationDigest: string };
  grants: Array<{ collection: Collection; operations: ArtifactOperation[] }>;
  status: "pending-disabled" | "configured-disabled";
};
export type ArtifactRoute = {
  collection: Collection; operation: ArtifactOperation; selector: string;
  connectorId?: string; deny?: true; connectionBindingId?: string; readSetId?: string;
};
export type ReadSet = {
  setId: string;
  sources: Array<{ selector: string; connectionBindingId: string; collection: Collection }>;
};
export type ArtifactRegistry = {
  schemaVersion: "1.0" | "2.0"; scope: RegistryScope;
  bindings: Array<{ bindingId: string; [key: string]: unknown }>;
  defaultBindings?: JsonObject;
  artifactBindings?: ArtifactBinding[]; artifactRoutes?: ArtifactRoute[]; readSets?: ReadSet[];
};
// Mirrors learning-settings.v2: a standing route is required with reviewMode
// route and is the pre-selected destination with ask-per-learning; a binding
// ID is allowed only with organization.
export type LearningRoute = {
  scope: "private" | "project" | "organization" | "global" | "off";
  connectionBindingId?: string;
};
export type LearningSettings = {
  schemaVersion: "1.0" | "2.0"; reviewMode: "ask-per-learning" | "route";
  switches: { query: boolean; propose: boolean; feedback: boolean };
  storage?: "local-only" | "organization-github" | "sharepoint-tenant" | "managed-tenant";
  connectionBindingId?: string | null;
  route?: LearningRoute;
};
export type ArtifactIntent = {
  collection: Collection; operation: ArtifactOperation; selector: string;
  role: string; connector?: string;
};
export type ScopedRegistry = { scope: RegistryScope; registry: ArtifactRegistry };
export type SelectedSource = {
  selector: string; collection: Collection; binding: ArtifactBinding; bindingScope: RegistryScope;
  route: ArtifactRoute;
};
export type ArtifactSelection =
  | { status: "denied"; reason: "no-route" | "explicit-deny" | "invalid-reference" | "unauthorized" }
  | { status: "selected"; route: ArtifactRoute; routeScope: RegistryScope;
      binding?: ArtifactBinding; bindingScope?: RegistryScope; readSetId?: string;
      sources?: SelectedSource[] };
export type ArtifactSnapshot = {
  connectionBindingId: string; routeScope: RegistryScope; bindingScope: RegistryScope;
  routeDigest: string; readSetId?: string; readSetDigest?: string;
  profileId: ArtifactBinding["profile"]["id"]; profileVersion: "1.0"; operationVersion: "1.0";
  targetFingerprint: string; audience: string; namespaceKey: string;
  kind: ArtifactKind; scopeKind: ScopeKind; boundaryId: string; collectionId: string;
  operation: ArtifactOperation; principalDigest: string; aclRevision: string;
  policyRevision: string; dispatchIdentityDigest: string; snapshotHash: string;
};
export type SnapshotContext = {
  dispatchIdentityDigest: string; principalDigest: string; aclRevision: string; policyRevision: string;
};

export class ArtifactContractError extends Error {
  constructor(readonly code: "artifact-invalid" | "artifact-secret-rejected" |
    "artifact-duplicate-key" | "artifact-reference-invalid" | "artifact-identity-drift") {
    super(code);
  }
}

function invalid(): never { throw new ArtifactContractError("artifact-invalid"); }
const id = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const digest = /^sha256:[0-9a-f]{64}$/;
const pathDrift = /(?:^|[/\\])\.\.(?:[/\\]|$)|[\x00-\x1f\x7f-\x9f]/;
const secret = /-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----|\b(?:Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}|\bazdopat[A-Za-z0-9]{10,}\b|\b(?:ghp_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{16,}|gh[osu]_[A-Za-z0-9]{16,}|glpat-[A-Za-z0-9_-]{10,}|xox[baprs]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9_-]{16,})\b|\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}\b|\b[a-z][a-z0-9+.-]*:\/\/[^/\s:@]+:[^/\s@]+@|[?&](?:sig|token|key|client_secret|access_token)=[^&\s]+|\b(?:AccountKey|SharedAccessSignature|SharedAccessKey|ClientSecret|Password|ApiKey|SecretKey|AccessToken|PersonalAccessToken)\s*=\s*[^\s;]{4,}|\$\([^)]+\)|`[^`\r\n]+`/i;
const secretKey = /^(?:password|passwd|secret|secretKey|apiKey|clientSecret|accessToken|privateKey|authorization|connectionString|accountKey|sharedAccessKey|sharedAccessSignature)$/i;

// Keep this independent of the service's 8-KiB config reader: registries may
// contain many bindings. Decode keys before duplicate detection (including
// \u-escaped aliases), and never return rejected text or validator errors.
function parseRaw(source: string | Uint8Array): JsonObject {
  let text: string;
  try {
    text = typeof source === "string" ? source : new TextDecoder("utf-8", { fatal: true }).decode(source);
    if (Buffer.byteLength(text, "utf8") > 262144 || text.charCodeAt(0) === 0xfeff) invalid();
    let pos = 0;
    const space = () => { while (pos < text.length && /[\x20\t\r\n]/.test(text[pos]!)) pos++; };
    const token = (): string => {
      const start = pos++;
      let escaped = false;
      while (pos < text.length) {
        const char = text[pos++]!;
        if (char === '"' && !escaped) return JSON.parse(text.slice(start, pos)) as string;
        if (char === "\\" && !escaped) escaped = true;
        else escaped = false;
      }
      return invalid();
    };
    const value = (depth: number): void => {
      if (depth > 64) invalid();
      space();
      const first = text[pos++];
      if (first === "{") {
        const keys = new Set<string>();
        space();
        if (text[pos] === "}") { pos++; return; }
        do {
          space();
          if (text[pos] !== '"') invalid();
          const key = token();
          if (keys.has(key)) throw new ArtifactContractError("artifact-duplicate-key");
          keys.add(key);
          space();
          if (text[pos++] !== ":") invalid();
          value(depth + 1);
          space();
          const end = text[pos++];
          if (end === "}") return;
          if (end !== ",") invalid();
        } while (pos < text.length);
        invalid();
      }
      if (first === "[") {
        space();
        if (text[pos] === "]") { pos++; return; }
        do {
          value(depth + 1);
          space();
          const end = text[pos++];
          if (end === "]") return;
          if (end !== ",") invalid();
        } while (pos < text.length);
        invalid();
      }
      if (first === '"') { pos--; token(); return; }
      while (pos < text.length && !/[\x20\t\r\n,\]}]/.test(text[pos]!)) pos++;
    };
    value(0);
    space();
    if (pos !== text.length) invalid();
    const parsed: unknown = JSON.parse(text);
    if (!object(parsed)) invalid();
    checkSecrets(parsed);
    return parsed;
  } catch (error) {
    if (error instanceof ArtifactContractError) throw error;
    return invalid();
  }
}

function object(value: unknown): value is JsonObject {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function checkSecrets(node: unknown): void {
  if (typeof node === "string") {
    if (secret.test(node)) throw new ArtifactContractError("artifact-secret-rejected");
  } else if (Array.isArray(node)) {
    for (const value of node) checkSecrets(value);
  } else if (object(node)) {
    for (const [key, value] of Object.entries(node)) {
      if (secretKey.test(key)) throw new ArtifactContractError("artifact-secret-rejected");
      checkSecrets(key);
      checkSecrets(value);
    }
  }
}

const schemaNames = {
  registry: "artifact-registry.v2.schema.json",
  settings: "learning-settings.v2.schema.json",
  envelope: "artifact-envelope.v1.schema.json",
  operation: "artifact-operation.v1.schema.json",
  review: "learning-review.v1.schema.json"
} as const;
type SchemaName = keyof typeof schemaNames;
const validators = new Map<string, ValidateFunction>();
function validDateTime(value: string) {
  const parts = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.exec(value);
  if (!parts || !Number.isFinite(Date.parse(value)) ||
    Number(parts[4]) > 23 || Number(parts[5]) > 59 || Number(parts[6]) > 59) return false;
  const day = new Date(Date.UTC(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3])));
  return day.toISOString().slice(0, 10) === parts[0].slice(0, 10);
}

function schema(name: SchemaName): JsonObject {
  const here = dirname(fileURLToPath(import.meta.url));
  // Source and compiled service have different depths relative to the repository.
  const file = [resolve(here, "../../../squad-src/.github/skills/squad/contracts", schemaNames[name]),
    resolve(here, "../../../../squad-src/.github/skills/squad/contracts", schemaNames[name])]
    .find(candidate => existsSync(candidate));
  if (!file) return invalid();
  return JSON.parse(readFileSync(file, "utf8")) as JsonObject;
}

function validator(name: SchemaName | "legacy-registry") {
  let validate = validators.get(name);
  if (!validate) {
    try {
      const ajv = new Ajv2020({ allErrors: false, strict: true, strictRequired: false });
      ajv.addFormat("date-time", { type: "string", validate: validDateTime });
      const canonical = schema(name === "legacy-registry" ? "registry" : name);
      // The v1 non-artifact shape is derived from the canonical v2 legacy
      // binding definition. It cannot admit v2 routes, bindings or read sets.
      const definition = name === "legacy-registry" ? {
        ...canonical, $id: "https://example.invalid/hve-squad/legacy-registry.runtime.json",
        required: ["schemaVersion", "scope", "bindings"],
        properties: {
          schemaVersion: { const: "1.0" }, scope: (canonical.properties as JsonObject).scope,
          bindings: (canonical.properties as JsonObject).bindings,
          defaultBindings: (canonical.properties as JsonObject).defaultBindings
        }
      } : canonical;
      validate = ajv.compile(definition);
      validators.set(name, validate);
    } catch { return invalid(); }
  }
  return validate;
}

function checked<T>(source: string | Uint8Array, name: SchemaName | "legacy-registry"): T {
  const value = parseRaw(source);
  if (!validator(name)(value)) invalid();
  return value as T;
}

function sameCollection(a: Collection, b: Collection): boolean {
  return a.kind === b.kind && a.scopeKind === b.scopeKind &&
    a.boundaryId === b.boundaryId && a.collectionId === b.collectionId;
}
function collectionKey(c: Collection) {
  return `${c.kind}:${c.scopeKind}:${c.boundaryId}:${c.collectionId}`;
}
const legacyTargetFields: Record<string, { required: string[]; optional?: string[] }> = {
  "azure-devops": { required: ["organization", "project"], optional: ["tenant", "repository"] },
  github: { required: ["host", "account", "repository", "purpose"] },
  jira: { required: ["site", "projectKey"], optional: ["account"] },
  azure: { required: ["tenantId", "subscriptionId"], optional: ["resourceGroup", "environment"] },
  webhook: { required: ["endpointHost", "channelId", "purpose"] },
  "custom-connector": { required: ["connectorId", "endpointNamespace", "targetId"] },
  "generic-mcp": { required: ["serverName", "endpointNamespace", "targetScope"], optional: ["resourceId"] },
  "reference-mock": { required: ["namespace", "targetId"], optional: ["tenant"] }
};
const legacyTargetPatterns: Record<string, Record<string, RegExp>> = {
  "azure-devops": {
    organization: /^[A-Za-z0-9][A-Za-z0-9-]{0,62}$/,
    project: /^[^/\\:\x00-\x1f]{1,64}$/,
    tenant: /^[A-Za-z0-9._-]{1,128}$/,
    repository: /^[^/\\:\x00-\x1f]{1,128}$/
  },
  github: {
    host: /^[A-Za-z0-9.-]{1,128}$/, account: /^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$/,
    repository: /^[A-Za-z0-9._-]{1,100}$/, purpose: /^(?:work|approval)$/
  },
  jira: {
    site: /^[A-Za-z0-9.-]{1,128}$/, projectKey: /^[A-Z][A-Z0-9_]{1,31}$/,
    account: /^[A-Za-z0-9._:@-]{1,128}$/
  },
  azure: {
    tenantId: /^[A-Za-z0-9._-]{1,128}$/, subscriptionId: /^[A-Za-z0-9._-]{1,128}$/,
    resourceGroup: /^[A-Za-z0-9._()-]{1,90}$/, environment: /^[A-Za-z0-9._-]{1,64}$/
  },
  webhook: {
    endpointHost: /^[A-Za-z0-9.-]{1,128}$/, channelId: /^[A-Za-z0-9._:-]{1,128}$/,
    purpose: /^notify$/
  },
  "custom-connector": {
    connectorId: id, endpointNamespace: /^[A-Za-z0-9._:-]{1,128}$/,
    targetId: /^[A-Za-z0-9._:/-]{1,128}$/
  },
  "generic-mcp": {
    serverName: /^[A-Za-z0-9._:-]{1,128}$/, endpointNamespace: /^[A-Za-z0-9._:-]{1,128}$/,
    targetScope: /^[A-Za-z0-9._:/-]{1,128}$/, resourceId: /^[A-Za-z0-9._:/-]{1,128}$/
  },
  "reference-mock": {
    namespace: /^[A-Za-z0-9._:-]{1,128}$/, targetId: /^[A-Za-z0-9._:/-]{1,128}$/,
    tenant: /^[A-Za-z0-9._-]{1,128}$/
  }
};
function legacyTargetValid(binding: ArtifactRegistry["bindings"][number]): boolean {
  const shape = legacyTargetFields[binding.provider as string];
  const patterns = legacyTargetPatterns[binding.provider as string];
  const target = binding.target;
  if (!shape || !patterns || !object(target)) return false;
  const allowed = [...shape.required, ...(shape.optional ?? [])];
  if (shape.required.some(field => !(field in target) ||
    typeof target[field] !== "string") ||
    Object.entries(target).some(([field, value]) =>
      !allowed.includes(field) || typeof value !== "string" ||
      !patterns[field]?.test(value) || pathDrift.test(value))) return false;
  if (binding.isolationMode === "legacy-single-target" &&
      (binding.allowedOperations as string[]).some(op => ["write", "approve", "notify"].includes(op))) return false;
  return true;
}
function referenceValid(registry: ArtifactRegistry): void {
  const ids = new Set<string>();
  for (const defaults of Object.values(registry.defaultBindings ?? {})) {
    if (!object(defaults) || Object.values(defaults).some(bindingId =>
      !registry.bindings.some(binding => binding.bindingId === bindingId))) {
      throw new ArtifactContractError("artifact-reference-invalid");
    }
  }
  for (const binding of registry.bindings) {
    if (ids.has(binding.bindingId)) throw new ArtifactContractError("artifact-reference-invalid");
    ids.add(binding.bindingId);
    if (!legacyTargetValid(binding)) {
      throw new ArtifactContractError("artifact-reference-invalid");
    }
  }
  for (const binding of registry.artifactBindings ?? []) {
    if (ids.has(binding.bindingId) || binding.target.type !== binding.profile.id) {
      throw new ArtifactContractError("artifact-reference-invalid");
    }
    ids.add(binding.bindingId);
    const grants = new Set<string>();
    for (const grant of binding.grants) {
      const key = collectionKey(grant.collection);
      if (grants.has(key) || grant.collection.kind === "project-history" ||
        grant.operations.includes("write") && grant.collection.kind === "global-learning" ||
        grant.collection.scopeKind !== "organization" && grant.collection.scopeKind !== "global" &&
        binding.profile.id !== "fake-artifact" ||
        grant.collection.scopeKind === "organization" &&
        grant.collection.boundaryId !== binding.target.tenantBoundaryId ||
        grant.collection.scopeKind === "global" &&
        grant.collection.boundaryId !== binding.target.tenantBoundaryId ||
        grant.operations.includes("query") &&
        (!["foundry-iq", "fake-artifact"].includes(binding.profile.id) ||
          binding.semanticMapping?.sourceCollectionId !== grant.collection.collectionId)) {
        throw new ArtifactContractError("artifact-reference-invalid");
      }
      grants.add(key);
    }
  }
  const sets = new Set<string>();
  for (const set of registry.readSets ?? []) {
    if (sets.has(set.setId)) throw new ArtifactContractError("artifact-reference-invalid");
    sets.add(set.setId);
    const sources = new Set<string>();
    const selectors = new Set<string>();
    for (const source of set.sources) {
      const key = `${source.connectionBindingId}:${collectionKey(source.collection)}`;
      if (sources.has(key) || selectors.has(source.selector) ||
        source.collection.kind === "project-history" ||
        source.collection.scopeKind !== "organization") {
        throw new ArtifactContractError("artifact-reference-invalid");
      }
      sources.add(key);
      selectors.add(source.selector);
    }
    if (new Set(set.sources.map(source => source.collection.boundaryId)).size !== 1) {
      throw new ArtifactContractError("artifact-reference-invalid");
    }
  }
  const routes = new Set<string>();
  for (const route of registry.artifactRoutes ?? []) {
    const key = `${route.selector}:${route.connectorId ?? ""}:${route.operation}:${collectionKey(route.collection)}`;
    if (routes.has(key) || route.collection.kind === "project-history" && !route.deny ||
      route.collection.kind === "global-learning" && route.operation === "write" ||
      route.readSetId && (!["read", "query"].includes(route.operation) ||
        !sets.has(route.readSetId))) {
      throw new ArtifactContractError("artifact-reference-invalid");
    }
    routes.add(key);
  }
}

export function parseArtifactRegistry(source: string | Uint8Array, expectedScope: RegistryScope): ArtifactRegistry {
  const value = parseRaw(source);
  const version = value.schemaVersion;
  if (version !== "1.0" && version !== "2.0") invalid();
  if (!validator(version === "2.0" ? "registry" : "legacy-registry")(value) ||
    value.scope !== expectedScope) invalid();
  const registry = value as ArtifactRegistry;
  referenceValid(registry);
  return registry;
}

export function parseLearningSettings(source: string | Uint8Array): LearningSettings {
  const value = parseRaw(source);
  if (value.schemaVersion === "2.0") {
    // A legacy reviewMode quiet reads as a route that keeps nothing.
    const mapped = value.reviewMode === "quiet" && !("route" in value) ?
      { ...value, reviewMode: "route", route: { scope: "off" } } : value;
    if (!validator("settings")(mapped)) invalid();
    return mapped as LearningSettings;
  }
  if (value.schemaVersion !== "1.0" ||
    Object.keys(value).sort().join() !== "connectionBindingId,schemaVersion,storage,switches" ||
    !["local-only", "organization-github", "sharepoint-tenant", "managed-tenant"].includes(value.storage as string) ||
    !object(value.switches) ||
    Object.keys(value.switches).sort().join() !== "feedback,propose,query" ||
    Object.values(value.switches).some(item => typeof item !== "boolean") ||
    (value.storage === "local-only" ? value.connectionBindingId !== null :
      typeof value.connectionBindingId !== "string" || value.connectionBindingId.length > 64 ||
      !id.test(value.connectionBindingId))) invalid();
  // No review mode saved yet: effectively a route that keeps nothing.
  return { ...value, reviewMode: "route", route: { scope: "off" } } as LearningSettings;
}

export const parseArtifactEnvelope = (source: string | Uint8Array) =>
  checked<JsonObject>(source, "envelope");
export const parseLearningReview = (source: string | Uint8Array) =>
  checked<JsonObject>(source, "review");
export function parseArtifactOperation(source: string | Uint8Array): JsonObject {
  const operation = checked<JsonObject>(source, "operation");
  const fields: Record<string, string> = {
    capability: "capabilities", result: "result", approval: "approval", status: "status"
  };
  if (Object.entries(fields).some(([type, field]) =>
    type !== operation.type && field in operation)) invalid();
  const snapshot = operation.snapshot as ArtifactSnapshot;
  const { snapshotHash, ...core } = snapshot;
  if (snapshotHash !== canonicalDigest(core)) {
    throw new ArtifactContractError("artifact-identity-drift");
  }
  return operation;
}

// Ordinal UTF-16 key sorting, preserved array order, compact UTF-8 JSON and
// lowercase SHA-256 match ConvertTo-SquadConnectionCanonicalJson/Sha256.
export function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(",")}]`;
  if (object(value)) {
    return `{${Object.entries(value).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)
      .map(([key, item]) => `${JSON.stringify(key)}:${canonicalJson(item)}`).join(",")}}`;
  }
  const scalar = JSON.stringify(value);
  if (scalar === undefined) return invalid();
  return scalar;
}
export function canonicalDigest(value: unknown): string {
  return `sha256:${createHash("sha256").update(canonicalJson(value), "utf8").digest("hex")}`;
}

function ordered(registries: readonly ScopedRegistry[]): readonly ScopedRegistry[] {
  const rank: Record<RegistryScope, number> = { member: 0, squad: 1, workspace: 2 };
  if (registries.some((entry, index) => entry.scope !== entry.registry.scope ||
    (index > 0 && rank[registries[index - 1]!.scope] >= rank[entry.scope]))) invalid();
  return registries;
}
function findBinding(registries: readonly ScopedRegistry[], bindingId: string, from = 0) {
  if (registries.some(entry => entry.registry.bindings.some(binding => binding.bindingId === bindingId))) {
    return undefined;
  }
  const matches = registries.slice(from).flatMap(entry =>
    (entry.registry.artifactBindings ?? []).filter(binding => binding.bindingId === bindingId)
      .map(binding => ({ binding, scope: entry.scope })));
  return matches.length === 1 &&
    registries.slice(0, from).every(entry =>
      !(entry.registry.artifactBindings ?? []).some(binding => binding.bindingId === bindingId)) ?
    matches[0] : undefined;
}
function routeFor(registries: readonly ScopedRegistry[], collection: Collection,
  operation: ArtifactOperation, selector: string, connector?: string): { route: ArtifactRoute; index: number } | undefined {
  for (const exactConnector of connector ? [connector, undefined] : [undefined]) {
    for (let index = 0; index < registries.length; index++) {
      const route = registries[index]!.registry.artifactRoutes?.find(candidate =>
        sameCollection(candidate.collection, collection) &&
        candidate.operation === operation && candidate.selector === selector &&
        candidate.connectorId === exactConnector);
      if (route) return { route, index };
    }
  }
  return undefined;
}
function authorized(binding: ArtifactBinding, intent: ArtifactIntent, collection: Collection) {
  return (binding.allowedRoles.includes("*") || binding.allowedRoles.includes(intent.role)) &&
    (!intent.connector || binding.allowedConnectors.includes("*") ||
      binding.allowedConnectors.includes(intent.connector)) &&
    binding.grants.some(grant => sameCollection(grant.collection, collection) &&
      grant.operations.includes(intent.operation));
}

// Selection is deliberately inert. Configured-disabled is never a live
// entitlement, and neither settings nor legacy defaults enter this resolver.
export function selectArtifactRoute(registries: readonly ScopedRegistry[], intent: ArtifactIntent,
  allowReadSet = false): ArtifactSelection {
  ordered(registries);
  if (!intent || !intent.collection || !id.test(intent.collection.boundaryId) ||
    !id.test(intent.collection.collectionId) ||
    !["learning", "global-learning", "project-history"].includes(intent.collection.kind) ||
    !["private", "project", "organization", "global"].includes(intent.collection.scopeKind) ||
    !id.test(intent.selector) || !id.test(intent.role) ||
    intent.connector && !id.test(intent.connector) ||
    intent.collection.kind === "project-history") {
    return { status: "denied", reason: "unauthorized" };
  }
  const match = routeFor(registries, intent.collection, intent.operation, intent.selector, intent.connector);
  if (!match) return { status: "denied", reason: "no-route" };
  const { route } = match;
  if (route.deny) return { status: "denied", reason: "explicit-deny" };
  if (route.readSetId && !allowReadSet) return { status: "denied", reason: "unauthorized" };
  if (route.connectionBindingId) {
    const bindingMatch = findBinding(registries, route.connectionBindingId, match.index);
    if (!bindingMatch) return { status: "denied", reason: "invalid-reference" };
    const { binding } = bindingMatch;
    if (intent.operation === "query" && !["fake-artifact", "foundry-iq"].includes(binding.profile.id)) {
      return { status: "denied", reason: "unauthorized" };
    }
    // A configured proposal target is not a moderator or approval receipt.
    if (intent.operation === "propose" && !binding.allowedRoles.includes("moderator")) {
      return { status: "denied", reason: "unauthorized" };
    }
    if (intent.collection.kind === "global-learning" && intent.operation === "propose" &&
      registries.some(entry => (entry.registry.artifactRoutes ?? []).some(other =>
        sameCollection(other.collection, intent.collection) && ["read", "query"].includes(other.operation) &&
        other.connectionBindingId === binding.bindingId))) {
      return { status: "denied", reason: "unauthorized" };
    }
    if (!authorized(binding, intent, route.collection)) return { status: "denied", reason: "unauthorized" };
    return { status: "selected", route, routeScope: registries[match.index]!.scope,
      binding, bindingScope: bindingMatch.scope };
  }
  const matchingSets = (registries[match.index]!.registry.readSets ?? [])
    .filter(set => set.setId === route.readSetId).map(set => ({ set, index: match.index }));
  if (matchingSets.length !== 1 || !["read", "query"].includes(intent.operation)) {
    return { status: "denied", reason: "invalid-reference" };
  }
  const { set, index } = matchingSets[0]!;
  if (index < match.index) return { status: "denied", reason: "invalid-reference" };
  const sources: SelectedSource[] = [];
  for (const source of set.sources) {
    const matchingRoute = routeFor(registries, source.collection, intent.operation, source.selector, intent.connector);
    const bindingMatch = findBinding(registries, source.connectionBindingId, index);
    const binding = bindingMatch?.binding;
    if (matchingRoute && (matchingRoute.route.deny ||
      matchingRoute.route.connectionBindingId !== source.connectionBindingId) || !binding ||
      source.collection.kind !== intent.collection.kind ||
      source.collection.scopeKind !== intent.collection.scopeKind ||
      source.collection.boundaryId !== intent.collection.boundaryId ||
      intent.operation === "query" && !["fake-artifact", "foundry-iq"].includes(binding.profile.id) ||
      !authorized(binding, intent, source.collection)) {
      return { status: "denied", reason: "invalid-reference" };
    }
    sources.push({ selector: source.selector, collection: source.collection, binding,
      bindingScope: bindingMatch!.scope, route: matchingRoute?.route ?? {
        selector: source.selector, collection: source.collection, operation: intent.operation,
        connectionBindingId: source.connectionBindingId
      } });
  }
  return { status: "selected", route, routeScope: registries[match.index]!.scope,
    readSetId: set.setId, sources };
}

// Membership and order belong to the parent browse selection, never to an
// individual source's route identity or an ambient server configuration.
export function orderedReadSetDigest(selection: Extract<ArtifactSelection, { status: "selected" }>): string {
  if (!selection.readSetId || !selection.sources) return invalid();
  return canonicalDigest({ route: selection.route, readSetId: selection.readSetId,
    sources: selection.sources.map(source => ({
      selector: source.selector, connectionBindingId: source.binding.bindingId,
      collection: source.collection
    })) });
}

export function createArtifactSnapshot(selection: Extract<ArtifactSelection, { status: "selected" }>,
  context: SnapshotContext, source?: SelectedSource): ArtifactSnapshot {
  if (selection.sources && (!source || !selection.sources.some(item =>
    item.selector === source.selector && item.binding.bindingId === source.binding.bindingId &&
    sameCollection(item.collection, source.collection))) || !selection.sources && source) invalid();
  const binding = source?.binding ?? selection.binding;
  if (!binding || !digest.test(context.dispatchIdentityDigest) || !digest.test(context.principalDigest) ||
    !id.test(context.aclRevision) || !id.test(context.policyRevision)) return invalid();
  const collection = source?.collection ?? selection.route.collection;
  const bindingScope = source?.bindingScope ?? selection.bindingScope;
  if (!bindingScope) invalid();
  const targetFingerprint = canonicalDigest({ profile: binding.profile, target: binding.target });
  const core = {
    connectionBindingId: binding.bindingId,
    routeScope: selection.routeScope, bindingScope,
    routeDigest: canonicalDigest(source ? { route: source.route, selector: source.selector, collection } :
      selection.route),
    ...(selection.readSetId ? { readSetId: selection.readSetId } : {}),
    ...(selection.readSetId ? { readSetDigest: orderedReadSetDigest(selection) } : {}),
    profileId: binding.profile.id, profileVersion: binding.profile.version,
    operationVersion: "1.0" as const, targetFingerprint, audience: binding.target.audience,
    namespaceKey: `ns-${canonicalDigest({
      bindingId: binding.bindingId, targetFingerprint, collection,
      routeScope: selection.routeScope, bindingScope,
      bindingDigest: canonicalDigest(binding),
      authRefDigest: `sha256:${createHash("sha256")
        .update(`authRef:${binding.profile.id}:${binding.authRef}`, "utf8").digest("hex")}`,
      principalDigest: context.principalDigest, aclRevision: context.aclRevision,
      policyRevision: context.policyRevision, dispatchIdentityDigest: context.dispatchIdentityDigest
    }).slice(7, 23)}`,
    ...collection, operation: selection.route.operation, ...context
  };
  return { ...core, snapshotHash: canonicalDigest(core) };
}

export function revalidateArtifactSnapshot(snapshot: ArtifactSnapshot,
  selection: Extract<ArtifactSelection, { status: "selected" }>, context: SnapshotContext,
  source?: SelectedSource): boolean {
  const expected = createArtifactSnapshot(selection, context, source);
  if (canonicalJson(snapshot) !== canonicalJson(expected)) {
    throw new ArtifactContractError("artifact-identity-drift");
  }
  return true;
}
