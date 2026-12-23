// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  ArtifactContractError, canonicalDigest, canonicalJson, createArtifactSnapshot,
  parseArtifactEnvelope, parseArtifactOperation, parseArtifactRegistry, parseLearningReview,
  parseLearningSettings, orderedReadSetDigest, revalidateArtifactSnapshot, selectArtifactRoute,
  type ArtifactBinding, type ArtifactIntent, type ArtifactRegistry, type Collection,
  type ScopedRegistry, type SnapshotContext
} from "../src/artifact-contract.js";

const collection = (collectionId = "alpha", boundaryId = "tenant-a"): Collection =>
  ({ kind: "learning", scopeKind: "organization", boundaryId, collectionId });
const binding = (bindingId = "art-a", grants = [collection()]): ArtifactBinding => ({
  bindingId, profile: { id: "fake-artifact", version: "1.0" },
  target: { type: "fake-artifact", targetId: "target-a", audience: "tenant-a", tenantBoundaryId: "tenant-a" },
  authRef: "env:TEST_AUTH", allowedRoles: ["developer"], allowedConnectors: ["iq"],
  semanticMapping: {
    indexId: "fake-index", sourceCollectionId: grants[0]?.collectionId ?? "alpha",
    generationDigest: `sha256:${"c".repeat(64)}`
  },
  grants: grants.map(entry => ({ collection: entry, operations: ["read", "query"] })),
  status: "configured-disabled"
});
const legacyBinding = {
  bindingId: "gh-work", provider: "github", serverId: "github",
  target: { host: "github.com", account: "example", repository: "repo", purpose: "work" },
  authRef: "env:GH_TEST", allowedRoles: ["developer"], allowedOperations: ["read", "write"]
};
const registry = (scope: "workspace" | "squad" | "member" = "workspace"): ArtifactRegistry => ({
  schemaVersion: "2.0", scope, bindings: [legacyBinding],
  defaultBindings: { providers: { github: "gh-work" } },
  artifactBindings: [binding()],
  artifactRoutes: [{ selector: "source-a", collection: collection(), operation: "read",
    connectionBindingId: "art-a" }],
  readSets: []
});
const parse = (value: unknown, scope: "workspace" | "squad" | "member" = "workspace") =>
  parseArtifactRegistry(JSON.stringify(value), scope);
const scoped = (value: ArtifactRegistry): ScopedRegistry => ({ scope: value.scope, registry: parse(value, value.scope) });
const intent = (changes: Partial<ArtifactIntent> = {}): ArtifactIntent => ({
  selector: "source-a", collection: collection(), operation: "read", role: "developer", connector: "iq",
  ...changes
});
const context: SnapshotContext = {
  dispatchIdentityDigest: `sha256:${"a".repeat(64)}`,
  principalDigest: `sha256:${"b".repeat(64)}`,
  aclRevision: "acl-one", policyRevision: "policy-one"
};
const code = (expected: ArtifactContractError["code"]) => (error: unknown) =>
  error instanceof ArtifactContractError && error.message === expected && error.code === expected;

test("PowerShell canonical JSON/digest vector preserves sorted keys and array order", () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const fixture = ["../../../tests/fixtures/artifact-connection/digest-vectors.json",
    "../../../../tests/fixtures/artifact-connection/digest-vectors.json"]
    .map(relative => resolve(here, relative)).find(path => existsSync(path));
  assert.ok(fixture);
  const vectors = JSON.parse(readFileSync(fixture, "utf8")) as {
    vectors: Array<{ value: unknown; canonical: string; digest: string }>
  };
  for (const vector of vectors.vectors) {
    assert.equal(canonicalJson(vector.value), vector.canonical);
    assert.equal(canonicalDigest(vector.value), vector.digest);
  }
});

test("PowerShell and TypeScript snapshots use the same fixed scope-pinned golden vector", () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const root = ["../../..", "../../../.."].map(relative => resolve(here, relative))
    .find(path => existsSync(resolve(path, "tests/fixtures/artifact-connection/registry-v2.json")));
  assert.ok(root);
  const registryFile = JSON.parse(readFileSync(resolve(root,
    "tests/fixtures/artifact-connection/registry-v2.json"), "utf8")) as ArtifactRegistry;
  const vector = JSON.parse(readFileSync(resolve(root,
    "tests/fixtures/artifact-connection/digest-vectors.json"), "utf8")) as {
    snapshotVector: { context: SnapshotContext; expected: unknown }
  };
  const selected = selectArtifactRoute([scoped(registryFile)], {
    selector: "source-fixture", collection: registryFile.artifactRoutes![0]!.collection,
    operation: "read", role: "developer"
  });
  test("PowerShell two-collection source and ordered-set digest vector matches both TypeScript snapshots", () => {
    const here = dirname(fileURLToPath(import.meta.url));
    const root = ["../../..", "../../../.."].map(relative => resolve(here, relative))
      .find(path => existsSync(resolve(path, "tests/fixtures/artifact-connection/read-set-two-collections.json")));
    assert.ok(root);
    const fixture = JSON.parse(readFileSync(resolve(root,
      "tests/fixtures/artifact-connection/read-set-two-collections.json"), "utf8")) as {
        registry: ArtifactRegistry; expected: { readSetDigest: string; routeDigests: string[] }
      };
    const selected = selectArtifactRoute([scoped(fixture.registry)], {
      selector: "browse", collection: fixture.registry.artifactRoutes![2]!.collection,
      operation: "read", role: "developer"
    }, true);
    assert.equal(selected.status, "selected");
    if (selected.status !== "selected") return;
    assert.equal(orderedReadSetDigest(selected), fixture.expected.readSetDigest);
    assert.deepEqual(selected.sources?.map(source => {
      const snapshot = createArtifactSnapshot(selected, context, source);
      assert.equal(snapshot.readSetDigest, fixture.expected.readSetDigest);
      return [snapshot.collectionId, snapshot.routeDigest];
    }), [["alpha", fixture.expected.routeDigests[0]], ["beta", fixture.expected.routeDigests[1]]]);
    const otherTenant = structuredClone(fixture.registry);
    for (const binding of otherTenant.artifactBindings!) {
      binding.target.tenantBoundaryId = "tenant-b";
      binding.grants[0]!.collection.boundaryId = "tenant-b";
    }
    for (const route of otherTenant.artifactRoutes!.slice(0, 2)) route.collection.boundaryId = "tenant-b";
    for (const source of otherTenant.readSets![0]!.sources) source.collection.boundaryId = "tenant-b";
    assert.equal(selectArtifactRoute([scoped(otherTenant)], {
      selector: "browse", collection: fixture.registry.artifactRoutes![2]!.collection,
      operation: "read", role: "developer"
    }, true).status, "denied");
  });
  assert.equal(selected.status, "selected");
  if (selected.status !== "selected") return;
  assert.equal(vector.snapshotVector.context.dispatchIdentityDigest, canonicalDigest({
    sessionId: "session-x", workspaceRoot: "C:/squad-fixture",
    squadRoot: ".copilot-tracking/squad", memberName: "", role: "developer",
    stage: "read", connectorId: ""
  }));
  assert.deepEqual(createArtifactSnapshot(selected, vector.snapshotVector.context),
    vector.snapshotVector.expected);
});

test("closed v1 and v2 coexist: old defaults remain non-artifact, settings never grant a route", () => {
  const v1: ArtifactRegistry = { schemaVersion: "1.0", scope: "workspace", bindings: [legacyBinding],
    defaultBindings: { providers: { github: "gh-work" } } };
  assert.deepEqual(parse(v1), v1);
  const v2 = parse(registry());
  assert.deepEqual(v2.bindings, v1.bindings);
  assert.deepEqual(v2.defaultBindings, v1.defaultBindings);
  assert.deepEqual(selectArtifactRoute([scoped(v1)], intent()), { status: "denied", reason: "no-route" });
  assert.equal(selectArtifactRoute([scoped(registry())], intent({ selector: "gh-work" })).status, "denied");
  const oldSettings = {
    schemaVersion: "1.0", storage: "organization-github", connectionBindingId: "gh-work",
    switches: { query: true, propose: false, feedback: true }
  };
  assert.deepEqual(parseLearningSettings(JSON.stringify(oldSettings)),
    { ...oldSettings, reviewMode: "route", route: { scope: "off" } });
  assert.deepEqual(oldSettings.switches, { query: true, propose: false, feedback: true });
  assert.equal(selectArtifactRoute([scoped(registry())], intent({ selector: "gh-work" })).status, "denied");
  const newSettings = { schemaVersion: "2.0", reviewMode: "ask-per-learning",
    switches: { query: true, propose: false, feedback: false },
    route: { scope: "organization", connectionBindingId: "art-a" } };
  assert.deepEqual(parseLearningSettings(JSON.stringify(newSettings)), newSettings);
  const routed = { schemaVersion: "2.0", reviewMode: "route",
    switches: { query: false, propose: false, feedback: false }, route: { scope: "project" } };
  assert.deepEqual(parseLearningSettings(JSON.stringify(routed)), routed);
  // A legacy quiet mode reads as a route that keeps nothing.
  const { route: _route, ...unrouted } = routed;
  assert.deepEqual(parseLearningSettings(JSON.stringify({ ...unrouted, reviewMode: "quiet" })),
    { ...unrouted, reviewMode: "route", route: { scope: "off" } });
  for (const bad of [
    unrouted,
    { ...routed, route: { scope: "private", connectionBindingId: "art-a" } },
    { ...routed, route: { scope: "sometimes" } },
    { ...routed, route: { scope: "project", extra: true } },
    { ...newSettings, suggestedDestination: { ...collection(), connectionBindingId: "art-a" } }
  ]) {
    assert.throws(() => parseLearningSettings(JSON.stringify(bad)), code("artifact-invalid"));
  }
  assert.equal(selectArtifactRoute([scoped(v1)], intent()).status, "denied");
  assert.throws(() => parseLearningSettings(JSON.stringify({ ...oldSettings, reviewMode: "ask-per-learning" })),
    code("artifact-invalid"));
});

test("raw duplicate keys including escaped aliases, malformed bytes and unknown versions are refused", () => {
  const valid = JSON.stringify(registry());
  for (const raw of [
    valid.replace('"schemaVersion":"2.0"', '"schemaVersion":"2.0","schemaVersion":"1.0"'),
    valid.replace('"bindingId":"art-a"', '"bindingId":"art-a","binding\\u0049d":"other"'),
    valid.replace('"kind":"learning"', '"kind":"learning","kind":"global-learning"')
  ]) assert.throws(() => parseArtifactRegistry(raw, "workspace"), code("artifact-duplicate-key"));
  for (const raw of [`\ufeff${valid}`, `${valid} ` + "x".repeat(2), '{"schemaVersion":"3.0"}']) {
    assert.throws(() => parseArtifactRegistry(raw, "workspace"), code("artifact-invalid"));
  }
  assert.throws(() => parseArtifactRegistry(Uint8Array.from([0xff]), "workspace"), code("artifact-invalid"));
  assert.throws(() => parseArtifactRegistry(valid, "member"), code("artifact-invalid"));
});

test("secret detection precedes schema validation and never includes rejected material in errors", () => {
  const payloads = [
    { ...registry(), surprise: { password: "unsafe-value" } },
    { ...registry(), artifactBindings: [binding("art-a", [collection()]),
      { ...binding("art-b"), authRef: "Bearer PLACEHOLDER123456789" }] },
    { ...registry(), artifactBindings: [{ ...binding(), target: { ...binding().target,
      targetId: "$(run-malicious-command)" } }] },
    { ...registry(), artifactBindings: [{ ...binding(), target: { ...binding().target,
      targetId: "ghp_abcdefghijklmnopqrstuvwxyz123456" } }] }
  ];
  for (const payload of payloads) {
    let message = "";
    try { parse(payload); } catch (error) { message = (error as Error).message; }
    assert.equal(message, "artifact-secret-rejected");
    assert.equal(message.includes("PLACEHOLDER"), false);
    assert.equal(message.includes("unsafe-value"), false);
  }
  assert.throws(() => parse({
    schemaVersion: "1.0", scope: "workspace", bindings: [{
      ...legacyBinding, target: { ...legacyBinding.target, host: "https://example.com/?sig=not-for-logs" }
    }]
  }), code("artifact-secret-rejected"));
});

test("v2 closed schema, unique IDs, kind/scope, typed targets and grants fail closed", () => {
  const duplicate = registry(); duplicate.artifactBindings!.push(binding());
  const ambiguous = registry(); ambiguous.artifactRoutes!.push({ ...ambiguous.artifactRoutes![0]! });
  const collisions = registry(); collisions.artifactBindings![0]!.bindingId = "gh-work";
  const wrongTarget = registry(); wrongTarget.artifactBindings![0]!.target.type = "foundry-iq";
  const wrongScope = registry(); wrongScope.artifactRoutes![0]!.collection = {
    ...collection(), kind: "global-learning"
  };
  const history = registry(); history.artifactRoutes![0]!.collection = {
    ...collection(), kind: "project-history", scopeKind: "project"
  };
  const rawSearch = registry(); rawSearch.artifactBindings![0]!.profile.id = "github-repository";
  rawSearch.artifactBindings![0]!.target.type = "github-repository";
  const missingMapping = registry();
  delete missingMapping.artifactBindings![0]!.semanticMapping;
  const examples = [
    { ...registry(), unexpected: true }, duplicate, ambiguous, collisions, wrongTarget,
    wrongScope, history, rawSearch, missingMapping
  ];
  for (const value of examples) assert.throws(() => parse(value),
    error => error instanceof ArtifactContractError &&
      ["artifact-invalid", "artifact-reference-invalid"].includes(error.code));
  assert.throws(() => parse({ schemaVersion: "1.0", scope: "workspace", bindings: [
    { ...legacyBinding, target: { ...legacyBinding.target, host: "github.com", repository: "../other" } }
  ] }), code("artifact-reference-invalid"));
  assert.throws(() => parse({ schemaVersion: "1.0", scope: "workspace", bindings: [
    { ...legacyBinding, target: { ...legacyBinding.target, host: "invalid host" } }
  ] }), code("artifact-reference-invalid"));
  assert.throws(() => parse({
    schemaVersion: "1.0", scope: "workspace", bindings: [legacyBinding],
    defaultBindings: { providers: { github: "missing" } }
  }), code("artifact-reference-invalid"));
  const wrongGrant = registry();
  wrongGrant.artifactBindings![0]!.grants[0]!.collection = collection("alpha", "tenant-b");
  assert.throws(() => parse(wrongGrant), code("artifact-reference-invalid"));
});

test("member deny beats squad route; lower binding is visible only when unique and granted", () => {
  const squad = registry("squad");
  squad.artifactBindings = [];
  const member = registry("member");
  member.artifactBindings = [];
  member.artifactRoutes = [{ ...member.artifactRoutes![0]!, deny: true, connectionBindingId: undefined }];
  const hierarchy = [scoped(member), scoped(squad), scoped(registry())];
  assert.deepEqual(selectArtifactRoute(hierarchy, intent()), { status: "denied", reason: "explicit-deny" });
  member.artifactRoutes = [];
  assert.equal(selectArtifactRoute([scoped(member), scoped(squad), scoped(registry())], intent()).status, "selected");
  const overlap = registry("member"); overlap.artifactRoutes = [];
  assert.deepEqual(selectArtifactRoute([scoped(overlap), scoped(squad), scoped(registry())], intent()),
    { status: "denied", reason: "invalid-reference" });
  assert.deepEqual(selectArtifactRoute([scoped(squad), scoped(registry())], intent({ role: "tester" })),
    { status: "denied", reason: "unauthorized" });
  assert.deepEqual(selectArtifactRoute([scoped(squad), scoped(registry())], intent({ connector: "other" })),
    { status: "denied", reason: "unauthorized" });
  const upper = registry("member");
  upper.artifactRoutes = [];
  const lower = registry();
  lower.artifactBindings = [];
  assert.deepEqual(selectArtifactRoute([scoped(upper), scoped(lower)], intent()),
    { status: "denied", reason: "invalid-reference" });
  const higherBinding = registry("squad");
  higherBinding.artifactRoutes = [];
  const lowerRoute = registry();
  lowerRoute.artifactBindings = [];
  assert.deepEqual(selectArtifactRoute([scoped(higherBinding), scoped(lowerRoute)], intent()),
    { status: "denied", reason: "invalid-reference" });
  assert.throws(() => selectArtifactRoute([scoped(registry()), scoped(squad)], intent()),
    code("artifact-invalid"));
});

test("exact connector route outranks ordinary scope and cannot fall back on deny", () => {
  const squad = registry("squad");
  const workspace = registry();
  workspace.artifactBindings = [];
  workspace.artifactRoutes = [{ collection: collection(), selector: "source-a",
    operation: "read", connectorId: "iq", deny: true }];
  assert.deepEqual(selectArtifactRoute([scoped(squad), scoped(workspace)], intent()),
    { status: "denied", reason: "explicit-deny" });
  assert.equal(selectArtifactRoute([scoped(squad), scoped(workspace)],
    intent({ connector: undefined })).status, "selected");
});

test("named read set uses exact same-tenant sources and independent operation grants", () => {
  const config = registry();
  const second = collection("beta");
  config.artifactBindings!.push(binding("art-b", [second]));
  config.artifactRoutes!.push({ selector: "source-b", collection: second, operation: "read",
    connectionBindingId: "art-b" });
  config.readSets = [{ setId: "both-sources", sources: [
    { selector: "source-b", connectionBindingId: "art-b", collection: second },
    { selector: "source-a", connectionBindingId: "art-a", collection: collection() }
  ] }];
  config.artifactRoutes!.push({ selector: "browse", collection: collection(), operation: "read",
    readSetId: "both-sources" });
  assert.deepEqual(selectArtifactRoute([scoped(config)], intent({ selector: "browse" })),
    { status: "denied", reason: "unauthorized" });
  const selection = selectArtifactRoute([scoped(config)], intent({ selector: "browse" }), true);
  assert.equal(selection.status, "selected");
  if (selection.status !== "selected") return;
  assert.deepEqual(selection.sources?.map(source => source.binding.bindingId), ["art-b", "art-a"]);
  const sourceSnapshot = createArtifactSnapshot(selection, context, selection.sources![0]!);
  assert.equal(sourceSnapshot.readSetId, "both-sources");
  assert.equal(sourceSnapshot.collectionId, "beta");
  assert.equal(revalidateArtifactSnapshot(sourceSnapshot, selection, context, selection.sources![0]!), true);
  assert.throws(() => createArtifactSnapshot(selection, context), code("artifact-invalid"));
  const missing = registry();
  missing.artifactBindings = config.artifactBindings;
  missing.readSets = config.readSets;
  missing.artifactRoutes!.push({ selector: "source-b", collection: second, operation: "read",
    deny: true });
  missing.artifactRoutes!.push(config.artifactRoutes!.at(-1)!);
  assert.deepEqual(selectArtifactRoute([scoped(missing)], intent({ selector: "browse" }), true),
    { status: "denied", reason: "invalid-reference" });
  const onlyNamedSet = registry();
  onlyNamedSet.artifactBindings = config.artifactBindings;
  onlyNamedSet.readSets = config.readSets;
  onlyNamedSet.artifactRoutes!.push(config.artifactRoutes!.at(-1)!);
  assert.deepEqual(selectArtifactRoute([scoped(onlyNamedSet)], intent({ selector: "browse" }), true).status,
    "selected");
  const mixed = registry();
  mixed.artifactBindings!.push(binding("art-b", [collection("beta", "tenant-b")]));
  mixed.readSets = [{ setId: "mixed", sources: [
    { selector: "source-a", connectionBindingId: "art-a", collection: collection() },
    { selector: "source-b", connectionBindingId: "art-b", collection: collection("beta", "tenant-b") }
  ] }];
  assert.throws(() => parse(mixed), code("artifact-reference-invalid"));
  const alias = registry();
  alias.readSets = [{ setId: "aliases", sources: [
    { selector: "source-a", connectionBindingId: "art-a", collection: collection() },
    { selector: "source-duplicate", connectionBindingId: "art-a", collection: collection() }
  ] }];
  assert.throws(() => parse(alias), code("artifact-reference-invalid"));
  const noQuery = registry();
  noQuery.artifactRoutes![0]!.operation = "query";
  noQuery.artifactBindings![0]!.grants[0]!.operations = ["read"];
  assert.deepEqual(selectArtifactRoute([scoped(noQuery)], intent({ operation: "query" })),
    { status: "denied", reason: "unauthorized" });
});

test("history, direct Global writes and unmoderated proposals never gain a selection", () => {
  assert.deepEqual(selectArtifactRoute([scoped(registry())],
    intent({ collection: { ...collection(), kind: "project-history", scopeKind: "project" } })),
  { status: "denied", reason: "unauthorized" });
  const publicCollection: Collection = { ...collection(), kind: "global-learning", scopeKind: "global" };
  const direct = registry();
  direct.artifactBindings![0]!.grants[0] = {
    collection: publicCollection, operations: ["write"]
  };
  assert.throws(() => parse(direct), code("artifact-reference-invalid"));
  const proposal = registry();
  proposal.artifactBindings![0]!.grants[0] = {
    collection: publicCollection, operations: ["propose"]
  };
  proposal.artifactRoutes![0] = {
    selector: "propose-global", collection: publicCollection, operation: "propose",
    connectionBindingId: "art-a"
  };
  assert.deepEqual(selectArtifactRoute([scoped(proposal)], intent({
    selector: "propose-global", collection: publicCollection, operation: "propose"
  })), { status: "denied", reason: "unauthorized" });
  const moderator = binding("art-moderator", [publicCollection]);
  moderator.allowedRoles.push("moderator");
  moderator.grants[0]!.operations = ["propose"];
  proposal.artifactBindings!.push(moderator);
  proposal.artifactRoutes![0]!.connectionBindingId = "art-moderator";
  const selected = selectArtifactRoute([scoped(proposal)], intent({
    selector: "propose-global", collection: publicCollection, operation: "propose"
  }));
  assert.equal(selected.status, "selected");
  if (selected.status === "selected") assert.equal(selected.binding?.status, "configured-disabled");
});

test("snapshot pins route, target, principal and policy; canonical operation/envelope/review schemas load", () => {
  const selected = selectArtifactRoute([scoped(registry())], intent());
  assert.equal(selected.status, "selected");
  if (selected.status !== "selected") return;
  const snapshot = createArtifactSnapshot(selected, context);
  assert.match(snapshot.namespaceKey, /^ns-[0-9a-f]{16}$/);
  assert.equal(snapshot.routeDigest, canonicalDigest(selected.route));
  assert.equal(snapshot.targetFingerprint, canonicalDigest({
    profile: selected.binding!.profile, target: selected.binding!.target
  }));
  assert.equal(revalidateArtifactSnapshot(snapshot, selected, context), true);
  assert.deepEqual(parseArtifactOperation(JSON.stringify({
    schemaVersion: "1.0", type: "result", operationId: "op-one", snapshot,
    result: { status: "verified", revision: 1 }
  })).snapshot, snapshot);
  assert.throws(() => parseArtifactOperation(JSON.stringify({
    schemaVersion: "1.0", type: "status", operationId: "op-one", snapshot, status: "pending"
  })), code("artifact-invalid"));
  assert.deepEqual(parseArtifactEnvelope(JSON.stringify({
    schemaVersion: "1.0", ...collection(), recordId: "LL-01", recordSchema: "learning.v1",
    revision: 1, contentDigest: canonicalDigest("approved")
  })).revision, 1);
  assert.deepEqual(parseLearningReview('{"schemaVersion":"1.0","claims":[]}').claims, []);
  assert.throws(() => parseArtifactOperation(JSON.stringify({
    schemaVersion: "1.0", type: "result", operationId: "op-one",
    snapshot: { ...snapshot, policyRevision: "policy-two" }, result: { status: "verified" }
  })), code("artifact-identity-drift"));
  assert.throws(() => revalidateArtifactSnapshot(snapshot, selected,
    { ...context, aclRevision: "acl-two" }), code("artifact-identity-drift"));
  const changedAuth = registry();
  changedAuth.artifactBindings![0]!.authRef = "env:OTHER_AUTH";
  const selectedWithNewAuth = selectArtifactRoute([scoped(changedAuth)], intent());
  assert.equal(selectedWithNewAuth.status, "selected");
  if (selectedWithNewAuth.status === "selected") {
    assert.throws(() => revalidateArtifactSnapshot(snapshot, selectedWithNewAuth, context),
      code("artifact-identity-drift"));
  }
  const memberRoute = registry("member");
  memberRoute.artifactBindings = [];
  const moved = selectArtifactRoute([scoped(memberRoute), scoped(registry("squad"))], intent());
  assert.equal(moved.status, "selected");
  if (moved.status === "selected") {
    assert.throws(() => revalidateArtifactSnapshot(snapshot, moved, context),
      code("artifact-identity-drift"));
  }
  assert.throws(() => parseArtifactEnvelope(JSON.stringify({
    schemaVersion: "1.0", ...collection(), kind: "project-history", recordId: "LL-01",
    recordSchema: "learning.v1", revision: 1, contentDigest: canonicalDigest("approved")
  })), code("artifact-invalid"));
  assert.throws(() => parseLearningReview(JSON.stringify({
    schemaVersion: "1.0", claims: [{
      candidateId: "candidate-a", candidateDigest: canonicalDigest("candidate"),
      claimId: "claim-a", state: "decided", expiresAtUtc: "2026-12-19T10:00:00Z"
    }]
  })), code("artifact-invalid"));
  assert.throws(() => parseLearningReview(JSON.stringify({
    schemaVersion: "1.0", claims: [{
      candidateId: "candidate-a", candidateDigest: canonicalDigest("candidate"),
      claimId: "claim-a", state: "offered", expiresAtUtc: "2026-02-30T10:00:00Z"
    }]
  })), code("artifact-invalid"));
});
