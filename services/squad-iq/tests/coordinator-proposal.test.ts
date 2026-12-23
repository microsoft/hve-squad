// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { execFileSync } from "node:child_process";
import { cp, mkdir, mkdtemp, readFile, rm, utimes, writeFile } from "node:fs/promises";
import { readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { actOnCoordinatorHandoff, actOnPendingCandidate, proposalChoices, proposalApprovalDigest,
  actOnReviewedLearning, reviewedApprovalForPreview,
  type ProposalApproval, type ProposalPorts, type ReviewedAction,
  type ReviewedActionPorts, type ReviewedAdmission, type ReviewedApproval,
  type ReviewedPayload
} from "../src/coordinator-proposal.js";
import {
  learningReviewChoices, learningReviewEffects, offerLearningReview, routedLearningDestination,
  attendedLearningOrigin, pendingLearningCandidates,
  type CandidateEvidence,
  type HostReviewIntent, type LearningCandidate, type LearningReviewOffer, type LearningReviewPorts
} from "../src/learning-review.js";
import {
  canonicalDigest, createArtifactSnapshot, selectArtifactRoute,
  type ArtifactBinding, type ArtifactIntent, type Collection, type LearningSettings,
  type ScopedRegistry, type SnapshotContext
} from "../src/artifact-contract.js";
import { LocalModerationQueue } from "../src/moderation.js";
import { canonical, sha256 } from "../src/policy.js";
import type { Proposal } from "../src/providers/provider.js";
import { snapshot, config } from "./fixtures/fakes.js";

const candidateId = `lc-${"a".repeat(32)}`;
const rule = "Verify the gate condition before advancing the task.";
const trigger = "Verified condition signal about gate";
const preview = `Local learning candidate: ${rule}`;
const capturedAt = new Date(Date.now() - 60_000).toISOString().replace(/\.\d{3}Z$/, "Z");
const expiresAt = new Date(Date.now() + 29 * 24 * 60 * 60_000).toISOString().replace(/\.\d{3}Z$/, "Z");
const receipt = {
  status: "written", learningExtensionVersion: "1.0",
  learningStage: { schemaVersion: "1.0", status: "staged", reasonCode: null },
  pendingCandidates: [{ id: candidateId, preview }]
};
const candidate = {
  id: candidateId, trigger, rule, preview, capturedAt, expiresAt, sourceKind: "verdict" as const,
  signalKind: "condition" as const, originMode: "interactive" as const,
  status: "staged" as const
};
function harness() {
  let submitCount = 0;
  let verifyCount = 0;
  let approvalCount = 0;
  let readCount = 0;
  const consumed = new Set<string>();
  const consumedCandidates = new Set<string>();
  const operations = new Map<string, { schemaVersion: "1.0"; operationId: string; status: "pending" | "moderated" | "confirmed" }>();
  const ports: ProposalPorts = {
    async readCandidate() { readCount++; return candidate; },
    async sanitize(value) { return value; },
    async verifyTarget(scope) { return { schemaVersion: "1.0", scope, destination: "iq-primary",
      tool: "squad_iq_propose", operation: "propose", interactive: true, authorized: true,
      targetVerified: true, moderatorVerified: true, toolVersion: "1.0" }; },
    async consumeApproval(value, expected) {
      approvalCount++;
      if (consumed.has(value.receiptId) || consumedCandidates.has(value.candidateId) ||
        canonical(value) !== canonical(expected)) return false;
      consumed.add(value.receiptId);
      consumedCandidates.add(value.candidateId);
      return true;
    },
    async propose(value) {
      submitCount++;
      const result = { schemaVersion: "1.0" as const, operationId: value.approval.receiptId,
        status: "pending" as const };
      operations.set(result.operationId, result);
      return result;
    },
    async verifyOperation(id) { verifyCount++; return operations.get(id) ?? null; }
  };
  return { ports, operations, get counts() { return { submitCount, verifyCount, approvalCount, readCount }; } };
}
function approval(scope: "global" | "tenant" = "global"): ProposalApproval {
  const proposal: Proposal = { scope, trigger, rule, stack: [], phase: "dispatch", signal: "verdict" };
  return {
    schemaVersion: "1.0", receiptId: randomBytes(16).toString("hex"),
    candidateId, scope, tool: "squad_iq_propose", operation: "propose",
    destination: "iq-primary", expiresAt: new Date(Date.now() + 60_000).toISOString(),
    digest: proposalApprovalDigest(candidateId, proposal, "iq-primary")
  };
}
const run = (h: ReturnType<typeof harness>, proof: ProposalApproval | null, choice:
  "Ignore" | "Save to Tenant IQ" | "Propose to Global IQ" | "Stop" | undefined =
  "Propose to Global IQ", source: unknown = receipt) =>
  actOnPendingCandidate(source, candidateId, choice, proof, h.ports);

test("Ignore is default, equal-weight inert choices never prompt or call a port", async () => {
  const h = harness();
  assert.deepEqual(proposalChoices, ["Ignore", "Save to Tenant IQ", "Propose to Global IQ"]);
  for (const choice of [undefined, "Ignore", "Stop"] as const) {
    assert.deepEqual(await actOnPendingCandidate(receipt, candidateId, choice, null, h.ports),
      { status: "ignored", reason: "no-action" });
  }
  assert.deepEqual(h.counts, { submitCount: 0, verifyCount: 0, approvalCount: 0, readCount: 0 });
});
test("closed local action/approval schema excludes raw candidate and identity", () => {
  const schema = JSON.parse(readFileSync(new URL("../../contracts/coordinator-proposal.v1.schema.json",
    import.meta.url), "utf8"));
  assert.equal(schema.additionalProperties, false);
  assert.equal(schema.$defs.approval.additionalProperties, false);
  assert.equal(schema.$defs.pendingCandidate.additionalProperties, false);
  assert.equal(schema.$defs.localCandidate.additionalProperties, false);
  assert.deepEqual(["capturedAt", "expiresAt"].map(key =>
    schema.$defs.localCandidate.required.includes(key)), [true, true]);
  assert.deepEqual(Object.keys(schema.$defs.pendingCandidate.properties), ["id", "preview"]);
  for (const field of ["source", "path", "identity", "prompt", "token"]) {
    assert.equal(JSON.stringify(schema.properties).includes(`"${field}"`), false);
  }
});
test("PowerShell sanitizer byte-parity is checked independently in the fake Coordinator", async () => {
  const script = new URL("../../../../squad-src/.github/skills/squad/scripts/Test-SquadLearningSanitization.ps1",
    import.meta.url);
  const h = harness();
  h.ports.sanitize = async (value, scope) => {
    const output: Record<string, string> = {};
    for (const field of ["trigger", "rule", "preview"] as const) {
      const max = field === "rule" || field === "preview" ? "512" : "160";
      const checked = JSON.parse(execFileSync("pwsh",
        ["-NoProfile", "-File", script.pathname.replace(/^\/([A-Z]:)/i, "$1"), "-Text",
          value[field], "-Scope", scope, "-Field", field, "-MaxBytes", max],
        { encoding: "utf8", timeout: 30_000 })) as { safe: boolean; text: string };
      if (!checked.safe) return null;
      output[field] = checked.text;
    }
    return output as typeof value;
  };
  assert.equal((await run(h, approval())).status, "pending");
  assert.equal(h.counts.submitCount, 1);
});
test("only newly staged closed safe previews can be offered; receipt has no raw source", async () => {
  const h = harness();
  const proof = approval();
  for (const source of [
    { ...receipt, pendingCandidates: undefined },
    { ...receipt, pendingCandidates: [] },
    { ...receipt, learningStage: { ...receipt.learningStage, status: "none" } },
    { ...receipt, label: "Stop" },
    { ...receipt, pendingCandidates: [receipt.pendingCandidates[0], receipt.pendingCandidates[0]] },
    { ...receipt, pendingCandidates: [{ id: candidateId, preview, source: "private" }] },
    { ...receipt, pendingCandidates: [{ id: candidateId, preview: "person@example.com" }] },
    { ...receipt, pendingCandidates: [{ id: candidateId, preview: "Changed preview" }] }
  ]) {
    assert.equal((await run(h, proof, undefined, source)).status, "denied");
  }
  assert.equal(h.counts.submitCount, 0);
  assert.equal(JSON.stringify(receipt).includes("trigger"), false);
});
test("independent exact approval records one moderated operation, replay denied without another attempt", async () => {
  const h = harness();
  const proof = approval();
  assert.deepEqual(await run(h, proof), {
    status: "pending", reason: "moderation-only", operationId: proof.receiptId, moderationStatus: "pending"
  });
  assert.equal((await run(h, proof)).status, "denied");
  assert.deepEqual(h.counts, { submitCount: 1, verifyCount: 1, approvalCount: 2, readCount: 3 });
  assert.equal(h.operations.size, 1);
});
test("expired, changed, wrong scope/tool/operation and withheld proof cannot submit", async () => {
  const h = harness();
  const valid = approval();
  for (const proof of [
    null, { ...valid, expiresAt: new Date(Date.now() - 1).toISOString() },
    { ...valid, expiresAt: new Date(Date.now() + 16 * 60_000).toISOString() },
    { ...valid, digest: sha256("changed bytes") },
    { ...valid, destination: "iq-other" },
    { ...valid, scope: "tenant" as const },
    { ...valid, tool: "other" as ProposalApproval["tool"] },
    { ...valid, operation: "query" as ProposalApproval["operation"] },
    { ...valid, candidateId: `lc-${"b".repeat(32)}` }
  ]) assert.equal((await run(h, proof)).status, "denied");
  assert.equal(h.counts.submitCount, 0);
  assert.equal(h.counts.approvalCount, 0);
});
test("unsupported, mismatched and uncertain authority retain local candidate", async () => {
  const h = harness();
  const proof = approval();
  for (const target of [null, { ...(await h.ports.verifyTarget("global"))!, scope: "tenant" as const },
    { ...(await h.ports.verifyTarget("global"))!, interactive: false as true },
    { ...(await h.ports.verifyTarget("global"))!, moderatorVerified: false as true }]) {
    h.ports.verifyTarget = async () => target;
    assert.equal((await run(h, proof)).status, "unavailable");
  }
  assert.equal(h.counts.approvalCount, 0);
  assert.equal(h.counts.submitCount, 0);
});
test("local/scope sanitizer mismatches, candidate alteration and ambiguity fail before approval", async () => {
  const h = harness();
  h.ports.sanitize = async value => ({ ...value, rule: "Changed rule" });
  assert.equal((await run(h, approval())).reason, "sanitizer-mismatch");
  h.ports.sanitize = async () => null;
  assert.equal((await run(h, approval())).reason, "sanitizer-mismatch");
  h.ports.readCandidate = async () => ({ ...candidate, rule: "Changed rule" });
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  h.ports.readCandidate = async () => ({ ...candidate, trigger: "person@example.com" });
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  h.ports.readCandidate = async () => ({ ...candidate, signalKind: "stop" });
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  h.ports.readCandidate = async () => ({ ...candidate, originMode: "cloud" });
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  h.ports.readCandidate = async () => ({ ...candidate, status: "promoted" as "staged" });
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  assert.equal(h.counts.submitCount + h.counts.approvalCount, 0);
});
test("expired staged candidate is inert without compaction, and late expiry or replacement is inert", async () => {
  const h = harness();
  const expired = { ...candidate, capturedAt: "2026-01-01T00:00:00Z",
    expiresAt: "2026-01-31T00:00:00Z" };
  h.ports.readCandidate = async () => expired;
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  assert.equal(h.counts.approvalCount + h.counts.submitCount, 0);
  let reads = 0;
  h.ports.readCandidate = async () => ++reads === 1 ? candidate : { ...candidate, expiresAt: expired.expiresAt };
  assert.equal((await run(h, approval())).reason, "candidate-unavailable");
  assert.equal(h.counts.submitCount, 0);
  assert.equal(h.counts.approvalCount, 1);
});
test("Tenant and Global cannot share a target approval; no fallback across scopes", async () => {
  const h = harness();
  assert.equal((await run(h, approval("global"), "Save to Tenant IQ")).status, "denied");
  const tenantProof = approval("tenant");
  assert.equal((await run(h, tenantProof, "Save to Tenant IQ")).status, "pending");
  assert.equal((await run(h, tenantProof, "Propose to Global IQ")).status, "denied");
  assert.equal(h.counts.submitCount, 1);
});
test("partial/uncertain result and verification mismatch require reconciliation without retry", async () => {
  for (const mutate of [
    (h: ReturnType<typeof harness>) => { h.ports.propose = async () => { throw Error("unsafe private detail"); }; },
    (h: ReturnType<typeof harness>) => { h.ports.propose = async () => ({ error: "partial" }); },
    (h: ReturnType<typeof harness>) => { h.ports.propose = async () => ({
      structuredContent: { schemaVersion: "1.0", operationId: "other", status: "pending" }, isError: false
    }); },
    (h: ReturnType<typeof harness>) => { h.ports.verifyOperation = async () => null; },
    (h: ReturnType<typeof harness>) => { h.ports.verifyOperation = async id => ({
      schemaVersion: "1.0", operationId: id, status: "confirmed"
    }); }
  ]) {
    const h = harness(); mutate(h);
    const response = await run(h, approval());
    assert.equal(response.status, "reconcile");
    assert.equal(JSON.stringify(response).includes("private"), false);
    assert.equal(h.counts.submitCount <= 1, true);
  }
});
test("real fake moderation queue only stores local pending; confirmed is not publication", async () => {
  const root = await mkdtemp(join(tmpdir(), "squad-proposal-test-"));
  try {
    const h = harness();
    const queue = new LocalModerationQueue(root, "iq-primary");
    const proof = approval();
    h.ports.propose = async input => {
      const { approval: serverReceipt, sanitizationConfirmedByUser, ...proposal } = input;
      assert.equal(sanitizationConfirmedByUser, true);
      const result = await queue.submit(proposal, serverReceipt.receiptId, {
        snapshot: snapshot(config()), tenant: null
      });
      return { schemaVersion: "1.0", ...result };
    };
    h.ports.verifyOperation = async id => {
      const status = await queue.status(id);
      return status ? { schemaVersion: "1.0", operationId: id, status } : null;
    };
    assert.equal((await run(h, proof)).status, "pending");
    const local = JSON.parse(await readFile(join(root, `fake-review-${proof.receiptId}.json`), "utf8"));
    assert.equal(local.kind, "fake-local-review-only");
    assert.equal(local.status, "pending");
    await queue.review(proof.receiptId, "moderated");
    const firstRead = await h.ports.verifyOperation(proof.receiptId);
    const secondRead = await h.ports.verifyOperation(proof.receiptId);
    assert.deepEqual(firstRead, secondRead); // idempotent read, not another submit
    await queue.review(proof.receiptId, "confirmed");
    assert.equal(await queue.status(proof.receiptId), "confirmed");
    assert.equal((await run(h, proof)).status, "denied");
  } finally { await rm(root, { recursive: true, force: true }); }
});

test("actual handoff receipt enters the Coordinator-only fake action, with Ignore and isolated scopes", async () => {
        const fixture = new URL("../../../../tests/fixtures/scribe-benchmark/seed/", import.meta.url);
        const writer = new URL("../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1",
          import.meta.url);
        const workspace = await mkdtemp(join(tmpdir(), "squad-receipt-action-"));
        try {
          for (const scope of ["tenant", "global"] as const) {
            const repo = join(workspace, scope);
            const root = join(repo, ".copilot-tracking", "squad");
            await mkdir(join(repo, ".copilot-tracking"), { recursive: true });
            await cp(fixture, root, { recursive: true });
            await mkdir(join(repo, ".github", "agents", "squad"), { recursive: true });
            for (const role of ["researcher", "scribe"]) {
              await writeFile(join(repo, ".github", "agents", "squad", `squad-${role}.agent.md`),
                `---\nname: Squad ${role === "scribe" ? "Scribe" : "Researcher"}\nmodel: Claude Sonnet 4.6 (copilot)\n---\n`);
            }
            await utimes(join(root, "research", "2026-09-27-fixture-topic.md"),
              new Date("2026-09-27T09:30:00Z"), new Date("2026-09-27T09:30:00Z"));
            await mkdir(join(root, "evidence"), { recursive: true });
            const failure = join(root, "evidence", "failure.xml");
            const success = join(root, "evidence", "success.xml");
            await writeFile(failure, '<test-run><test-case name="test check" result="Failed"/></test-run>');
            await writeFile(success, '<test-run><test-case name="test check" result="Passed"/></test-run>');
            await utimes(failure, new Date("2026-09-27T09:00:00Z"), new Date("2026-09-27T09:00:00Z"));
            await utimes(success, new Date("2026-09-27T09:01:00Z"), new Date("2026-09-27T09:01:00Z"));
            const payload = {
              runId: "rp-fixture-01", turn: 2, mode: "interactive",
              timestamp: "2026-09-27T10:00:00Z", route: "standard",
              learningExtensionVersion: "1.0", learningOriginMode: "interactive",
              learningEvidence: { schemaVersion: "1.0", kind: "verified-fix", checkId: "test check",
                failureResult: "evidence/failure.xml", successResult: "evidence/success.xml" },
              decision: { title: "Adopt the two-role fixture", rationale: "Only local evidence.", adrNoted: false },
              historyRecords: [{
                agent: "Squad Researcher", request: "Survey fixture-topic conventions.",
                deliverable: "research/2026-09-27-fixture-topic.md (~1,800 words)",
                outcome: "Surveyed three fixtures.",
                consumption: { model: "Claude Sonnet 4.6", model_source: "session-inherited",
                  priced_as: "Claude Sonnet 4.6", model_tier: "default", internal_turns: 12,
                  input_tokens: 9600, cached_tokens: 38400, cache_write_tokens: 8000,
                  output_tokens: 15000, basis: "estimated" }
              }],
              orchestration: { consumption: { model: "Claude Haiku 4.5", model_source: "session-inherited",
                priced_as: "Claude Haiku 4.5", model_tier: "fast", internal_turns: 4,
                input_tokens: 3000, cached_tokens: 12000, cache_write_tokens: 1250,
                output_tokens: 3200, basis: "estimated" } },
              stateAdvance: { activeRoles: ["Squad Researcher"] }
            };
            const payloadPath = join(repo, "payload.json");
            await writeFile(payloadPath, JSON.stringify(payload));
            const output = execFileSync("pwsh", ["-NoProfile", "-NonInteractive", "-File",
              writer.pathname.replace(/^\/([A-Z]:)/i, "$1"), "-SquadRoot", root,
              "-PayloadPath", payloadPath, "-Quiet"], { encoding: "utf8", timeout: 30_000 });
            const emitted = JSON.parse(output) as { status: string; ledgerCheck: string;
              pendingCandidates: { id: string; preview: string }[] };
            assert.equal(emitted.status, "written");
            assert.equal(emitted.ledgerCheck, "PASS");
            assert.equal(emitted.pendingCandidates.length, 1);
            const statePath = join(root, "learning-candidates.json");
            const originalState = await readFile(statePath, "utf8");
            const item = (JSON.parse(originalState) as { candidates: typeof candidate[] }).candidates[0];
            const staged = emitted.pendingCandidates[0];
            assert.ok(item && staged);
            assert.equal(item.id, staged.id);
            assert.equal(item.preview, staged.preview);
            const review = reviewHarness();
            review.reviewPorts.verifyCommittedReceipt = async source =>
              canonicalDigest(source) === canonicalDigest(emitted) ? {
                committed: true, rootId: root, memberId: "member-a",
                receiptDigest: canonicalDigest(emitted), receipt: emitted
              } : null;
            review.reviewPorts.readCandidate = async (rootId, memberId, id) =>
              rootId === root && memberId === "member-a" && id === item.id ? {
                candidate: item as LearningCandidate, rootId, memberId, revision: 1,
                committedReceiptDigest: canonicalDigest(emitted),
                sourceVerified: true, unique: true
              } : null;
            review.reviewPorts.verifyHostIntent = async (kind, rootId, memberId) => ({
              ...review.actionIntent, kind, rootId, memberId,
              intentDigest: sha256("real-writer-interactive-intent")
            });
            const realReview = await offerLearningReview({
              settings: reviewSettings, rootId: root, memberId: "member-a",
              mode: "turn-close", receipt: emitted
            }, review.reviewPorts);
            assert.equal(realReview.status, "offered");
            assert.equal(review.calls.delivered, 1);
            const originalHistory = await readFile(join(root, "history", "Squad Scribe.md"), "utf8");
            const originalLedger = await readFile(join(root, "consumption.md"), "utf8");
            const h = harness();
            let reads = 0;
            let submitted = 0;
            const destination = scope === "tenant" ? "tenant-isolated" : "global-public";
            h.ports.readCandidate = async id => {
              reads++;
              const latest = (JSON.parse(await readFile(statePath, "utf8")) as { candidates: typeof candidate[] })
                .candidates.find(value => value.id === id);
              if (!latest) return null;
              const { id: found, trigger, rule, preview, sourceKind, signalKind,
                originMode, status, capturedAt, expiresAt } = latest;
              return { id: found, trigger, rule, preview, sourceKind, signalKind,
                originMode, status, capturedAt, expiresAt };
            };
            h.ports.verifyTarget = async requested => requested === scope ? {
              schemaVersion: "1.0", scope, destination, tool: "squad_iq_propose",
              operation: "propose", interactive: true, authorized: true,
              targetVerified: true, moderatorVerified: true, toolVersion: "1.0"
            } : null;
            const queue = new LocalModerationQueue(join(repo, "fake-queue"), destination);
            const tenantOperations = new Map<string, { schemaVersion: "1.0"; operationId: string; status: "pending" }>();
            h.ports.propose = async input => {
              submitted++;
              const { approval: received, sanitizationConfirmedByUser, ...proposal } = input;
              assert.equal(sanitizationConfirmedByUser, true);
              assert.equal(proposal.scope, scope);
              if (scope === "tenant") {
                const result = { schemaVersion: "1.0" as const, operationId: received.receiptId,
                  status: "pending" as const };
                tenantOperations.set(result.operationId, result);
                return result;
              }
              return { schemaVersion: "1.0", ...await queue.submit(proposal, received.receiptId, {
                snapshot: { ...snapshot(config()), bindingId: destination }, tenant: null
              }) };
            };
            h.ports.verifyOperation = async id => {
              if (scope === "tenant") return tenantOperations.get(id) ?? null;
              const status = await queue.status(id);
              return status ? { schemaVersion: "1.0", operationId: id, status } : null;
            };
            const choice = scope === "tenant" ? "Save to Tenant IQ" : "Propose to Global IQ";
            assert.equal((await actOnCoordinatorHandoff(emitted, undefined, null, h.ports)).status, "ignored");
            assert.equal((await actOnCoordinatorHandoff(emitted, "Ignore", null, h.ports)).status, "ignored");
            assert.equal(submitted + reads, 0);
            const selected: Proposal = { scope, trigger: item.trigger, rule: item.rule,
              stack: [], phase: "dispatch", signal: "handoff" };
            const proof: ProposalApproval = { schemaVersion: "1.0", receiptId: randomBytes(16).toString("hex"),
              candidateId: item.id, scope, destination, tool: "squad_iq_propose",
              operation: "propose", expiresAt: new Date(Date.now() + 60_000).toISOString(),
              digest: proposalApprovalDigest(item.id, selected, destination) };
            const other = scope === "tenant" ? "Propose to Global IQ" : "Save to Tenant IQ";
            assert.equal((await actOnCoordinatorHandoff(emitted, other, proof, h.ports)).status, "unavailable");
            assert.equal(submitted, 0);
            const result = await actOnCoordinatorHandoff(emitted, choice, proof, h.ports);
            assert.equal(result.status, "pending");
            assert.equal(result.operationId, proof.receiptId);
            assert.equal(submitted, 1);
            assert.equal((await actOnCoordinatorHandoff(emitted, choice, proof, h.ports)).status, "denied");
            assert.equal(submitted, 1);
            assert.equal(await readFile(statePath, "utf8"), originalState);
            assert.equal(await readFile(join(root, "history", "Squad Scribe.md"), "utf8"), originalHistory);
            assert.equal(await readFile(join(root, "consumption.md"), "utf8"), originalLedger);
            assert.equal(JSON.stringify(emitted).includes("failureResult"), false);
            const expiredState = JSON.parse(originalState) as { candidates: typeof candidate[] };
            const past = new Date(Date.now() - 31 * 24 * 60 * 60_000);
            expiredState.candidates[0]!.capturedAt = past.toISOString().replace(/\.\d{3}Z$/, "Z");
            expiredState.candidates[0]!.expiresAt =
              new Date(past.getTime() + 30 * 24 * 60 * 60_000).toISOString().replace(/\.\d{3}Z$/, "Z");
            const retained = JSON.stringify(expiredState);
            await writeFile(statePath, retained);
            const freshProof = { ...proof, receiptId: randomBytes(16).toString("hex") };
            assert.equal((await actOnCoordinatorHandoff(emitted, choice, freshProof, h.ports)).status, "denied");
            assert.equal(submitted, 1);
            assert.equal(await readFile(statePath, "utf8"), retained);
          }
        } finally { await rm(workspace, { recursive: true, force: true }); }
});

const reviewRoot = "root-a";
const reviewMember = "member-a";
const stageReceipt = {
  status: "written", ledgerCheck: "PASS", learningExtensionVersion: "1.0",
  learningStage: { schemaVersion: "1.0", status: "staged", reasonCode: null },
  pendingCandidates: [{ id: candidateId, preview }]
};
const reviewCandidate = {
  ...candidate, dedupeKey: `hmac-sha256:${"b".repeat(64)}`,
  eventKey: `hmac-sha256:${"c".repeat(64)}`, ownerRole: "developer",
  surfacedAt: null, dismissedAt: null
};
const reviewSettings: LearningSettings = {
  schemaVersion: "2.0", reviewMode: "ask-per-learning",
  switches: { query: false, propose: false, feedback: false }
};
type ReviewScope = "project" | "organization" | "global";
function reviewedTarget(scope: ReviewScope, identity: HostReviewIntent): ReviewedAdmission {
  const collection: Collection = {
    kind: scope === "global" ? "global-learning" : "learning",
    scopeKind: scope, boundaryId: scope === "global" ? "public-a" :
      scope === "organization" ? "org-a" : "project-a", collectionId: `${scope}-collection`
  };
  const operation = scope === "project" ? "write" : "propose";
  const binding: ArtifactBinding = {
    bindingId: `${scope}-binding`, profile: { id: "fake-artifact", version: "1.0" },
    target: { type: "fake-artifact", targetId: `${scope}-target`,
      audience: scope === "global" ? "public" : scope,
      tenantBoundaryId: collection.boundaryId },
    authRef: "env:FAKE_ONLY", allowedRoles: ["developer", "moderator"],
    allowedConnectors: [], grants: [{ collection, operations: [operation] }],
    status: "configured-disabled"
  };
  const scoped: ScopedRegistry = { scope: "workspace", registry: {
    schemaVersion: "2.0", scope: "workspace", bindings: [], artifactBindings: [binding],
    artifactRoutes: [{ selector: `${scope}-choice`, collection, operation,
      connectionBindingId: binding.bindingId }]
  } };
  const choice: ArtifactIntent = { collection, operation, selector: `${scope}-choice`,
    role: scope === "project" ? "developer" : "moderator" };
  const selection = selectArtifactRoute([scoped], choice);
  assert.equal(selection.status, "selected");
  if (selection.status !== "selected") throw Error("invalid fake selection");
  const context: SnapshotContext = { dispatchIdentityDigest: identity.dispatchIdentityDigest,
    principalDigest: sha256("actor"), aclRevision: "acl-one", policyRevision: "policy-one" };
  return { status: "ready", snapshot: createArtifactSnapshot(selection, context), selection, context,
    verified: true, aclAllowed: true, policyAllowed: true, capabilityVerified: true,
    moderatorVerified: true, stopped: false };
}
function reviewHarness(origin: LearningCandidate["originMode"] = "interactive") {
  let current: LearningCandidate = { ...reviewCandidate, originMode: origin };
  let evidence: CandidateEvidence = {
    candidate: current, rootId: reviewRoot, memberId: reviewMember,
    committedReceiptDigest: canonicalDigest(stageReceipt), revision: 1,
    sourceVerified: true, unique: true
  };
  let stopped = false;
  let receiptValid = true;
  let delivered = true;
  let consent = true;
  let operationConsent = true;
  let unconfigured: ReviewScope | null = null;
  let routeSalt = "one";
  let onConsume = () => {};
  let operationMode: "ok" | "throw" | "partial" | "mismatch" = "ok";
  const claims = new Set<string>();
  const approvals = new Set<string>();
  const operations = new Map<string, { operationId: string; snapshotHash: string;
    status: "saved" | "pending" }>();
  const calls = { claimed: 0, delivered: 0, consumed: 0, project: 0, organization: 0,
    global: 0, reconciled: 0, preview: 0, candidate: 0 };
  const offerIntentExpiry = new Date(Date.now() + 4 * 60_000).toISOString();
  const intent = (kind: HostReviewIntent["kind"]): HostReviewIntent => ({
    kind, rootId: reviewRoot, memberId: reviewMember, verified: true, interactive: true,
    actorDigest: sha256("human-a"), intentDigest: sha256(kind === "turn-close" ?
      "interactive-close" : "explicit-review"), dispatchIdentityDigest: sha256("dispatch-a"),
    expiresAtUtc: offerIntentExpiry
  });
  const actionIntent: HostReviewIntent = { ...intent("manual-review"),
    intentDigest: sha256("fresh-action") };
  const reviewPorts: LearningReviewPorts = {
    async verifyCommittedReceipt(source) {
      return receiptValid && canonicalDigest(source) === canonicalDigest(stageReceipt) ?
        { receipt: stageReceipt, receiptDigest: canonicalDigest(stageReceipt),
          committed: true, rootId: reviewRoot, memberId: reviewMember } : null;
    },
    async readCandidate(rootId, memberId, id) {
      calls.candidate++;
      return rootId === reviewRoot && memberId === reviewMember && id === candidateId ?
        evidence : null;
    },
    async verifyHostIntent(kind) { return intent(kind); },
    async stopped() { return stopped; },
    async sanitize(value) { return value; },
    async claimOffer(value) {
      calls.claimed++;
      const key = `${value.rootId}:${value.memberId}:${value.candidateId}`;
      if (claims.has(key)) return null;
      claims.add(key);
      return { ...value, claimId: "claim-a" };
    },
    async deliver(value) {
      calls.delivered++;
      return delivered ? { claimId: value.claim.claimId, deliveryId: "delivery-a" } : null;
    },
    async verifyDelivery(claim, deliveryId, host) {
      return delivered ? { verified: true, claimId: claim.claimId, deliveryId,
        hostIntentDigest: host.intentDigest, expiresAtUtc: claim.expiresAtUtc } : null;
    }
  };
  const result = (input: { bytes: Uint8Array; operationId: string },
    snapshotHash: string, status: "saved" | "pending") => {
    if (operationMode === "throw") throw Error("private provider error");
    const value = { operationId: input.operationId, snapshotHash, status };
    operations.set(input.operationId, value);
    if (operationMode === "partial") return { status: "unknown" };
    if (operationMode === "mismatch") return { ...value, snapshotHash: sha256("wrong-target") };
    return value;
  };
  const actionPorts: ReviewedActionPorts = {
    readCandidate: reviewPorts.readCandidate,
    async verifyOffer(value) {
      return claims.has(`${value.claim.rootId}:${value.claim.memberId}:${value.claim.candidateId}`) &&
        value.delivery.deliveryId === "delivery-a";
    },
    async verifyActionIntent() { return actionIntent; },
    async verifyOperationConsent() { return operationConsent; },
    stopped: reviewPorts.stopped,
    async sanitize(value) { return value; },
    async resolveTarget(scope, _operation, host) {
      if (unconfigured === scope) return { status: "unconfigured" };
      const target = reviewedTarget(scope, host);
      return routeSalt === "one" ? target : {
        ...target, context: { ...target.context, aclRevision: routeSalt },
        snapshot: createArtifactSnapshot(target.selection,
          { ...target.context, aclRevision: routeSalt })
      };
    },
    async confirmPreview(value) {
      calls.preview++;
      assert.equal(canonicalDigest(JSON.parse(Buffer.from(value.bytes).toString("utf8"))),
        value.payloadDigest);
      return consent;
    },
    async confirmProjectEntry() { return consent; },
    async consumeApproval(value, expected) {
      calls.consumed++;
      if (approvals.has(value.approvalId) || canonical(value) !== canonical(expected)) return false;
      approvals.add(value.approvalId);
      onConsume();
      return true;
    },
    async saveProject(value) {
      calls.project++;
      return result(value, value.snapshot.snapshotHash, "saved");
    },
    async proposeOrganization(value) {
      calls.organization++;
      return result(value, value.snapshot.snapshotHash, "pending");
    },
    async proposeGlobal(value) {
      calls.global++;
      assert.deepEqual(Object.keys(value).sort(), ["bytes", "operationId"]);
      assert.equal(JSON.stringify(value).includes(candidateId), false);
      const body = Buffer.from(value.bytes).toString("utf8");
      for (const secret of [reviewRoot, reviewMember, candidateId, "dedupeKey",
        "eventKey", "sourceKind", "receiptDigest", "actorDigest", "tenant"])
        assert.equal(body.includes(secret), false);
      return result(value, reviewedTarget("global", actionIntent).snapshot.snapshotHash, "pending");
    },
    async verifyOperation(value) {
      calls.reconciled++;
      return operations.get(value.operationId) ?? null;
    }
  };
  return { reviewPorts, actionPorts, calls, actionIntent,
    get evidence() { return evidence; },
    set evidence(value: CandidateEvidence) { evidence = value; },
    get candidate() { return current; },
    set candidate(value: typeof current) { current = value; evidence = { ...evidence, candidate: value }; },
    set stopped(value: boolean) { stopped = value; },
    set receiptValid(value: boolean) { receiptValid = value; },
    set delivered(value: boolean) { delivered = value; },
    set consent(value: boolean) { consent = value; },
    set operationConsent(value: boolean) { operationConsent = value; },
    set unconfigured(value: ReviewScope | null) { unconfigured = value; },
    set routeSalt(value: string) { routeSalt = value; },
    set onConsume(value: () => void) { onConsume = value; },
    set operationMode(value: typeof operationMode) { operationMode = value; }
  };
}
async function offer(h: ReturnType<typeof reviewHarness>, mode: "turn-close" | "manual-review" = "turn-close") {
  const result = await offerLearningReview(mode === "turn-close" ?
    { settings: reviewSettings, rootId: reviewRoot, memberId: reviewMember, mode,
      receipt: stageReceipt } :
    { settings: reviewSettings, rootId: reviewRoot, memberId: reviewMember, mode,
      candidateId }, h.reviewPorts);
  assert.equal(result.status, "offered", JSON.stringify(result));
  if (result.status !== "offered") throw Error("not offered");
  return result.offer;
}
async function reviewApproval(h: ReturnType<typeof reviewHarness>, shown: LearningReviewOffer,
  choice: ReviewedAction): Promise<ReviewedApproval> {
  const scope: ReviewScope = choice === "Save to this project" ? "project" :
    choice === "Propose to organization" ? "organization" : "global";
  const target = await h.actionPorts.resolveTarget(scope, scope === "project" ? "write" : "propose",
    h.actionIntent);
  assert.equal(target.status, "ready");
  if (target.status !== "ready") throw Error("no target");
  const payload: ReviewedPayload = {
    schemaVersion: "1.0", trigger: h.candidate.trigger, rule: h.candidate.rule,
    reach: scope, effect: scope === "project" ? "local-entry-not-indexed" :
      "pending-moderation-not-published"
  };
  return reviewedApprovalForPreview(shown, h.evidence, h.actionIntent, target, payload,
    `ra-${randomBytes(16).toString("hex")}`, new Date(Date.now() + 60_000).toISOString());
}

test("v2 attended turn-close offers exactly one private-first, dismissible candidate from committed delta", async () => {
  const h = reviewHarness();
  const shown = await offer(h);
  assert.deepEqual(shown.choices, learningReviewChoices);
  assert.deepEqual(shown.effects, learningReviewEffects);
  assert.equal(shown.dismissible, true);
  assert.equal(shown.defaultChoice, "Keep private");
  assert.deepEqual(shown.preview, { trigger, rule, effect: "Private until separately approved" });
  assert.equal(JSON.stringify(shown.claim).includes(trigger), false);
  assert.equal(JSON.stringify(shown.claim).includes(rule), false);
  assert.equal((await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
    memberId: reviewMember, mode: "turn-close", receipt: stageReceipt }, h.reviewPorts)).status, "quiet");
  assert.equal(h.calls.delivered, 1);
  assert.equal(h.calls.global + h.calls.organization + h.calls.project, 0);
  for (const choice of [undefined, "Keep private", "Ignore", "Stop"] as const) {
    assert.equal((await actOnReviewedLearning(shown, choice, null, h.actionPorts)).status, "kept-private");
  }
  assert.equal(shown.choices[shown.choices.length - 1], "Ignore");
  assert.equal((await actOnReviewedLearning(shown, "Ignore", null, h.actionPorts)).reason, "no-action");
  assert.equal((await actOnReviewedLearning(shown, "Keep private", null, h.actionPorts)).reason,
    "private-entry-local");
  assert.equal(h.calls.preview + h.calls.consumed, 0);
});
test("route off/v1, unsupported/Stop, forged or stale receipt and invalid provenance cannot offer", async () => {
  const off: LearningSettings = { ...reviewSettings, reviewMode: "route", route: { scope: "off" } };
  const legacy: LearningSettings = { ...reviewSettings, schemaVersion: "1.0" };
  const routed: LearningSettings = { ...reviewSettings, reviewMode: "route", route: { scope: "project" } };
  for (const settings of [off, legacy, routed]) {
    const h = reviewHarness();
    const result = await offerLearningReview({ settings, rootId: reviewRoot,
      memberId: reviewMember, mode: "turn-close", receipt: stageReceipt }, h.reviewPorts);
    assert.equal(result.status, "quiet");
    assert.equal(result.status === "quiet" && result.reason, settings === routed ? "routed" : "review-disabled");
    assert.equal(h.calls.candidate + h.calls.claimed + h.calls.delivered, 0);
  }
  // A saved route applies only its own destination, only for attended origins.
  assert.equal(routedLearningDestination(routed, "interactive"), "project");
  assert.equal(routedLearningDestination(routed, "autopilot"), "project");
  assert.equal(routedLearningDestination(routed, "watch"), null);
  assert.equal(routedLearningDestination(routed, "cloud"), null);
  assert.equal(routedLearningDestination(off, "interactive"), null);
  assert.equal(routedLearningDestination(reviewSettings, "interactive"), null);
  assert.equal(routedLearningDestination(routed, "autonomous"), "project");
  // Autopilot and autonomous learnings wait for the next human stop, in
  // capture order; Watch, Cloud and a live claim are never listed.
  const later = new Date(Date.now() - 30_000).toISOString().replace(/\.\d{3}Z$/, "Z");
  const autopilot = { ...reviewCandidate, id: `lc-${"1".repeat(32)}`, originMode: "autopilot" as const, capturedAt: later };
  const autonomous = { ...reviewCandidate, id: `lc-${"2".repeat(32)}`, originMode: "autonomous" as const };
  const watch = { ...reviewCandidate, id: `lc-${"3".repeat(32)}`, originMode: "watch" as const };
  const cloud = { ...reviewCandidate, id: `lc-${"5".repeat(32)}`, originMode: "cloud" as const };
  const claimed = { ...reviewCandidate, id: `lc-${"4".repeat(32)}` };
  assert.deepEqual(pendingLearningCandidates([autopilot, watch, cloud, autonomous, claimed],
    new Set([claimed.id])).map(item => item.id), [autonomous.id, autopilot.id]);
  assert.equal(attendedLearningOrigin("watch"), false);
  assert.equal(attendedLearningOrigin("autopilot"), true);
  const sources = [
    { ...stageReceipt, label: "Stop" },
    { ...stageReceipt, pendingCandidates: [] },
    { ...stageReceipt, pendingCandidates: [stageReceipt.pendingCandidates[0],
      stageReceipt.pendingCandidates[0]] },
    { ...stageReceipt, pendingCandidates: [{ id: candidateId, preview: "changed" }] },
    { ...stageReceipt, learningStage: { ...stageReceipt.learningStage, status: "failed" } }
  ];
  for (const receipt of sources) {
    const h = reviewHarness();
    const result = await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
      memberId: reviewMember, mode: "turn-close", receipt }, h.reviewPorts);
    assert.notEqual(result.status, "offered");
    assert.equal(h.calls.claimed, 0);
  }
  for (const [index, alter] of [
    (h: ReturnType<typeof reviewHarness>) => { h.receiptValid = false; },
    (h: ReturnType<typeof reviewHarness>) => { h.stopped = true; },
    (h: ReturnType<typeof reviewHarness>) => { h.delivered = false; },
    (h: ReturnType<typeof reviewHarness>) => { h.evidence = { ...h.evidence, unique: false as true }; },
    (h: ReturnType<typeof reviewHarness>) => { h.evidence = {
      ...h.evidence, sourceVerified: false as true }; },
    (h: ReturnType<typeof reviewHarness>) => { h.evidence = {
      ...h.evidence, memberId: "other-member" }; },
    (h: ReturnType<typeof reviewHarness>) => { h.candidate = {
      ...h.candidate, expiresAt: "2026-01-01T00:00:00Z" }; },
    (h: ReturnType<typeof reviewHarness>) => { h.candidate = {
      ...h.candidate, rule: "user@example.com" }; },
    (h: ReturnType<typeof reviewHarness>) => { h.candidate = {
      ...h.candidate, signalKind: "stop" }; }
  ].entries()) {
    const h = reviewHarness();
    alter(h);
    const result = await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
      memberId: reviewMember, mode: "turn-close", receipt: stageReceipt }, h.reviewPorts);
    assert.notEqual(result.status, "offered");
    assert.equal(h.calls.delivered, index === 2 ? 1 : 0);
  }
});
test("noninteractive origin only stages; explicit fresh interactive manual review can offer", async () => {
  for (const origin of ["autonomous", "autopilot", "watch", "cloud"] as const) {
    const h = reviewHarness(origin);
    assert.equal((await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
      memberId: reviewMember, mode: "turn-close", receipt: stageReceipt }, h.reviewPorts)).status,
    "stage-only");
    assert.equal(h.calls.claimed, 0);
    const shown = await offer(h, "manual-review");
    assert.equal(shown.intent.kind, "manual-review");
    assert.notEqual(shown.claim.hostIntentDigest, sha256("interactive-close"));
  }
});
test("per-choice save, org moderation and public moderation use distinct fake-only ports", async () => {
  for (const [choice, sink, status] of [
    ["Save to this project", "project", "saved"],
    ["Propose to organization", "organization", "pending"],
    ["Propose publicly to Global", "global", "pending"]
  ] as const) {
    const h = reviewHarness();
    const shown = await offer(h);
    const proof = await reviewApproval(h, shown, choice);
    const result = await actOnReviewedLearning(shown, choice, proof, h.actionPorts);
    assert.equal(result.status, status);
    assert.equal(result.operationId, proof.approvalId);
    assert.equal(h.calls[sink], 1);
    assert.equal(h.calls.project + h.calls.organization + h.calls.global, 1);
    assert.equal(h.calls.reconciled, 1);
    assert.equal((await actOnReviewedLearning(shown, choice, proof, h.actionPorts)).status, "denied");
    assert.equal(h.calls.project + h.calls.organization + h.calls.global, 1);
  }
});
test("unconfigured external targets return typed setup-required without fallback or mutation", async () => {
  for (const [choice, scope] of [
    ["Propose to organization", "organization"],
    ["Propose publicly to Global", "global"]
  ] as const) {
    const h = reviewHarness();
    const shown = await offer(h);
    h.unconfigured = scope;
    assert.deepEqual(await actOnReviewedLearning(shown, choice, null, h.actionPorts), {
      status: "setup-required", reason: "target-unconfigured", setup: { scope, operation: "propose" }
    });
    h.unconfigured = null;
    // Setup is a separate local preparation, not a resumption or approval.
    assert.equal((await actOnReviewedLearning(shown, choice, null, h.actionPorts)).status, "denied");
    assert.equal(h.calls.project + h.calls.organization + h.calls.global, 0);
  }
});
test("approval binds source, revision, payload, audience, binding, namespace, policy and fresh intent", async () => {
  const h = reviewHarness();
  const shown = await offer(h);
  const choice = "Propose to organization";
  const proof = await reviewApproval(h, shown, choice);
  for (const alteration of [
    { approvalId: candidateId },
    { digest: sha256("other") }, { candidateRevision: proof.candidateRevision + 1 },
    { candidateId: `lc-${"d".repeat(32)}` }, { candidateDigest: sha256("other") },
    { committedReceiptDigest: sha256("other") }, { payloadDigest: sha256("other") },
    { previewDigest: sha256("other") }, { connectionBindingId: "other" },
    { targetFingerprint: sha256("other") }, { namespaceKey: "ns-aaaaaaaaaaaaaaaa" },
    { collectionId: "other" }, { boundaryId: "other" }, { scopeKind: "global" },
    { kind: "global-learning" }, { operation: "write" },
    { tool: "save-project-entry" }, { toolVersion: "2.0" },
    { profileVersion: "2.0" }, { operationVersion: "2.0" },
    { routeDigest: sha256("other") }, { snapshotHash: sha256("other") },
    { principalDigest: sha256("other") }, { aclRevision: "other" },
    { policyRevision: "other" }, { actorDigest: sha256("other") },
    { hostIntentDigest: sha256("other") }, { claimId: "other" }, { deliveryId: "other" },
    { expiresAtUtc: new Date(Date.now() + 6 * 60_000).toISOString() }
  ]) {
    assert.equal((await actOnReviewedLearning(shown, choice,
      { ...proof, ...alteration } as ReviewedApproval, h.actionPorts)).status, "denied");
  }
  assert.equal((await actOnReviewedLearning(shown, "Propose publicly to Global",
    proof, h.actionPorts)).status, "denied");
  assert.equal(h.calls.consumed, 0);
  assert.equal(h.calls.project + h.calls.organization + h.calls.global, 0);
});
test("independent preview and local entry confirmation precede approval consumption", async () => {
  const h = reviewHarness();
  const shown = await offer(h);
  const proof = await reviewApproval(h, shown, "Save to this project");
  h.consent = false;
  assert.equal((await actOnReviewedLearning(shown, "Save to this project", proof, h.actionPorts)).reason,
    "preview-unconfirmed");
  h.consent = true;
  h.actionPorts.confirmProjectEntry = async () => false;
  assert.equal((await actOnReviewedLearning(shown, "Save to this project", proof, h.actionPorts)).reason,
    "preview-unconfirmed");
  assert.equal(h.calls.consumed + h.calls.project, 0);
});
test("post-consumption candidate, Stop, route, ACL and sanitizer drift are zero-mutation", async () => {
  for (const drift of [
    (h: ReturnType<typeof reviewHarness>) => { h.candidate = {
      ...h.candidate, rule: "Verify a changed condition before proceeding." }; },
    (h: ReturnType<typeof reviewHarness>) => { h.evidence = {
      ...h.evidence, revision: h.evidence.revision + 1 }; },
    (h: ReturnType<typeof reviewHarness>) => { h.stopped = true; },
    (h: ReturnType<typeof reviewHarness>) => { h.routeSalt = "acl-two"; },
    (h: ReturnType<typeof reviewHarness>) => {
      h.actionPorts.sanitize = async fields => ({ ...fields, rule: "Changed after approval" });
    },
    (h: ReturnType<typeof reviewHarness>) => {
      h.actionPorts.resolveTarget = async () => ({ status: "denied" });
    }
  ]) {
    const h = reviewHarness();
    const shown = await offer(h);
    const proof = await reviewApproval(h, shown, "Propose to organization");
    h.onConsume = () => drift(h);
    assert.equal((await actOnReviewedLearning(shown, "Propose to organization",
      proof, h.actionPorts)).status, "denied");
    assert.equal(h.calls.consumed, 1);
    assert.equal(h.calls.organization, 0);
    assert.notEqual((await actOnReviewedLearning(shown, "Propose to organization",
      proof, h.actionPorts)).status, "pending");
    assert.equal(h.calls.organization, 0);
  }
});
test("uncertain or mismatched results stop without retry or cross-binding reconciliation", async () => {
  for (const mode of ["throw", "partial", "mismatch"] as const) {
    const h = reviewHarness();
    const shown = await offer(h);
    h.operationMode = mode;
    const proof = await reviewApproval(h, shown, "Propose publicly to Global");
    const result = await actOnReviewedLearning(shown, "Propose publicly to Global", proof, h.actionPorts);
    assert.equal(result.status, "reconcile");
    assert.equal(result.operationId, proof.approvalId);
    assert.equal(h.calls.global, 1);
    assert.equal((await actOnReviewedLearning(shown, "Propose publicly to Global",
      proof, h.actionPorts)).status, "denied");
    assert.equal(h.calls.global, 1);
  }
});
test("concurrent windows share one atomic claim and a failed delivery cannot replay", async () => {
  const h = reviewHarness();
  const input = { settings: reviewSettings, rootId: reviewRoot, memberId: reviewMember,
    mode: "turn-close" as const, receipt: stageReceipt };
  const pair = await Promise.all([
    offerLearningReview(input, h.reviewPorts), offerLearningReview(input, h.reviewPorts)
  ]);
  assert.deepEqual(pair.map(item => item.status).sort(), ["offered", "quiet"]);
  assert.equal(h.calls.delivered, 1);
  const second = reviewHarness();
  second.delivered = false;
  assert.equal((await offerLearningReview(input, second.reviewPorts)).status, "quiet");
  second.delivered = true;
  assert.equal((await offerLearningReview(input, second.reviewPorts)).status, "quiet");
  assert.equal(second.calls.delivered, 1);
  const changed = reviewHarness();
  const original = changed.reviewPorts.claimOffer;
  changed.reviewPorts.claimOffer = async claim => {
    const recorded = await original(claim);
    changed.candidate = { ...changed.candidate, rule: "Verify a new condition before advancing." };
    return recorded;
  };
  assert.equal((await offerLearningReview(input, changed.reviewPorts)).status, "quiet");
  assert.equal(changed.calls.delivered, 0);
});
test("trusted commit and host identity cannot be replaced with caller receipt or an old origin", async () => {
  const h = reviewHarness();
  const trusted = h.reviewPorts.verifyCommittedReceipt;
  h.reviewPorts.verifyCommittedReceipt = async () => trusted(stageReceipt);
  const forged = { ...stageReceipt, pendingCandidates: [{ id: candidateId, preview: "changed" }] };
  assert.equal((await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
    memberId: reviewMember, mode: "turn-close", receipt: forged }, h.reviewPorts)).status, "unavailable");
  const host = reviewHarness();
  host.reviewPorts.verifyHostIntent = async () => null;
  assert.equal((await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
    memberId: reviewMember, mode: "turn-close", receipt: stageReceipt },
  host.reviewPorts)).status, "stage-only");
  const staged = reviewHarness("watch");
  staged.reviewPorts.verifyHostIntent = async () => null;
  assert.notEqual((await offerLearningReview({ settings: reviewSettings, rootId: reviewRoot,
    memberId: reviewMember, mode: "manual-review", candidateId },
  staged.reviewPorts)).status, "offered");
  assert.equal(staged.calls.delivered, 0);
});
test("host-action identity, independent operation consent and target admission fail closed", async () => {
  const h = reviewHarness();
  const shown = await offer(h);
  const choice = "Propose to organization";
  const proof = await reviewApproval(h, shown, choice);
  h.operationConsent = false;
  assert.equal((await actOnReviewedLearning(shown, choice, proof, h.actionPorts)).reason,
    "consent-unverified");
  assert.equal(h.calls.preview + h.calls.consumed, 0);
  h.operationConsent = true;
  const originalIntent = h.actionPorts.verifyActionIntent;
  for (const mismatch of [
    { ...h.actionIntent, actorDigest: sha256("other-actor") },
    { ...h.actionIntent, intentDigest: shown.intent.intentDigest },
    { ...h.actionIntent, interactive: false as true }
  ]) {
    h.actionPorts.verifyActionIntent = async () => mismatch;
    assert.equal((await actOnReviewedLearning(shown, choice, proof, h.actionPorts)).reason,
      "intent-unverified");
  }
  h.actionPorts.verifyActionIntent = originalIntent;
  const originalTarget = h.actionPorts.resolveTarget;
  const valid = reviewedTarget("organization", h.actionIntent);
  for (const wrong of [
    { ...valid, verified: false as true }, { ...valid, moderatorVerified: false },
    { ...valid, aclAllowed: false as true }, { ...valid, capabilityVerified: false as true },
    { ...valid, policyAllowed: false as true },
    { ...valid, snapshot: { ...valid.snapshot, namespaceKey: "ns-aaaaaaaaaaaaaaaa" } },
    reviewedTarget("global", h.actionIntent),
    { status: "denied" as const }
  ]) {
    h.actionPorts.resolveTarget = async () => wrong as ReviewedAdmission;
    assert.equal((await actOnReviewedLearning(shown, choice, proof, h.actionPorts)).status,
      "unavailable");
  }
  h.actionPorts.resolveTarget = originalTarget;
  assert.equal(h.calls.consumed + h.calls.organization + h.calls.global, 0);
});
test("consent revocation after one-use consumption does not start a remote proposal", async () => {
  const h = reviewHarness();
  const shown = await offer(h);
  const proof = await reviewApproval(h, shown, "Propose publicly to Global");
  h.onConsume = () => { h.operationConsent = false; };
  assert.equal((await actOnReviewedLearning(shown, "Propose publicly to Global",
    proof, h.actionPorts)).status, "denied");
  assert.equal(h.calls.consumed, 1);
  assert.equal(h.calls.global, 0);
});
test("public re-sanitization refusal, expiry and read-only status disagreement cannot publish", async () => {
  const h = reviewHarness();
  const shown = await offer(h);
  const proof = await reviewApproval(h, shown, "Propose publicly to Global");
  h.actionPorts.sanitize = async fields => ({ ...fields, rule: "Changed public wording" });
  assert.equal((await actOnReviewedLearning(shown, "Propose publicly to Global",
    proof, h.actionPorts)).reason, "sanitizer-mismatch");
  assert.equal(h.calls.consumed + h.calls.global, 0);
  h.actionPorts.sanitize = async fields => fields;
  h.actionPorts.verifyOperation = async () => ({ operationId: proof.approvalId,
    snapshotHash: sha256("other-route"), status: "pending" });
  assert.equal((await actOnReviewedLearning(shown, "Propose publicly to Global",
    proof, h.actionPorts)).status, "reconcile");
  assert.equal(h.calls.global, 1);
  const changed = reviewHarness();
  const otherOffer = await offer(changed);
  const otherProof = await reviewApproval(changed, otherOffer, "Save to this project");
  changed.onConsume = () => { changed.candidate = {
    ...changed.candidate, expiresAt: "2026-01-01T00:00:00Z" }; };
  assert.equal((await actOnReviewedLearning(otherOffer, "Save to this project",
    otherProof, changed.actionPorts)).status, "denied");
  assert.equal(changed.calls.project, 0);
});
