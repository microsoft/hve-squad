// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SKILL_ROOT = path.resolve(HERE, '../../../squad-src/.github/skills/squad');
const STUDIO_ROOT = path.join(SKILL_ROOT, 'extensions/hve-squad-studio');
const PRODUCER = path.join(SKILL_ROOT, 'scripts/Write-SquadReviewRecord.ps1');
const SCHEMA = path.join(SKILL_ROOT, 'references/review-record.schema.json');
const STATUS_CLI = path.join(STUDIO_ROOT, 'lib/review-status.mjs');
const lib = (name) => import(pathToFileURL(path.join(STUDIO_ROOT, 'lib', name)).href);

const { buildMissionView, buildNeedsYou, buildStageRail, findRosterRow, listSquadRoots, fingerprintRoot, parseRoster } = await lib('mission-workspace.mjs');
const { joinSession: joinCoreSession, loadCoreCanvases } = await lib('core-canvases.mjs');
const { areaStatus, checkFreshness, getCapturedDiff, getReview, listReviews, parseReviewMarkdown, RECORD_KEYS, unseenSevereFindings, validateReviewRecord } = await lib('review-reader.mjs');
const { buildTelemetry, costCeiling, parseLedger } = await lib('telemetry-reader.mjs');
const { CAPABILITIES, composeNativeRequest, PACKS, PROFILES } = await lib('native-actions.mjs');
const { createStudioServer } = await lib('server.mjs');
const { createStudioStore } = await lib('store.mjs');
const { createSessionBridge, findAgentName } = await lib('session-bridge.mjs');

const HAS_PWSH = spawnSync('pwsh', ['-NoProfile', '-Command', '$PSVersionTable.PSVersion.Major'], { encoding: 'utf8' }).status === 0;
const SQUAD = '.copilot-tracking/squad';
const CAPTURE = '.copilot-tracking/reviews/code-reviews/2026-01-05/review-one';

async function write(repo, relative, content) {
    const target = path.join(repo, relative);
    await fs.mkdir(path.dirname(target), { recursive: true });
    await fs.writeFile(target, typeof content === 'string' ? content : JSON.stringify(content, null, 2), 'utf8');
}

const git = (repo, ...args) => execFileSync('git', ['-C', repo, ...args], { encoding: 'utf8' }).trim();

function historyEntry(turn, title, deliverable, model = 'gpt-test') {
    return `\n### 2026-01-05T1${turn}:00:00Z ${title}\n\n* Turn: ${turn}\n* Request: Sensitive request text SECRET-PROMPT\n* Deliverable: \`${deliverable}\`\n* Outcome: ${title} done.\n\n#### Consumption\n\n\`\`\`json\n{"model": "${model}", "model_source": "cli-pinned", "model_tier": "default", "internal_turns": 2, "input_tokens": 100, "cached_tokens": 300, "cache_write_tokens": 0, "output_tokens": 50, "basis": "estimated"}\n\`\`\`\n`;
}

/** A small git repository with a squad, a federation, a watch member and a Core-shaped capture. */
async function createFixture() {
    const repo = await fs.mkdtemp(path.join(os.tmpdir(), 'studio-mission-'));
    git(repo, 'init', '-q');
    git(repo, 'config', 'user.email', 'test@example.com');
    git(repo, 'config', 'user.name', 'test');
    git(repo, 'config', 'core.autocrlf', 'false');
    await write(repo, '.gitignore', '.copilot-tracking/\n');
    await write(repo, 'src/app.js', 'export function add(a, b) {\n    return a - b;\n}\n');
    git(repo, 'add', '.');
    git(repo, 'commit', '-qm', 'base');
    const head = git(repo, 'rev-parse', 'HEAD');

    await write(repo, `${SQUAD}/state.json`, {
        schemaVersion: '1.4', updated: '2026-01-05T16:00:00Z', turn: 4, mode: 'autopilot', activeRoles: ['Squad Reviewer'], openEscalations: ['risk-gate'],
        currentRun: { estCostUsd: 1.5, estCreditsTotal: 150, costPreflight: { roundId: 'r1', ceilingUsd: 10, evaluatedSpendUsd: 2.5, admissionCostUsd: 3, remainingUsd: 7.5, decision: 'within-ceiling', basis: 'estimated', confidence: 'medium', reason: 'ok' } },
    });
    await write(repo, `${SQUAD}/team.md`, '# Squad Roster\n\n## Members\n\n| Role | Member Name | Agent Name (Primary) | Alternate Agents | Selection Cue | Invocation | Model Tier | Model | Deliverable Root |\n| --- | --- | --- | --- | --- | --- | --- | --- | --- |\n| researcher | | Squad Researcher | — | research | task | default | | research/ |\n| lead | | Squad Lead | — | plan | task | default | | plans/ |\n| tester | | Squad Reviewer | — | review | task | fast | | reviews/ |\n');
    await write(repo, `${SQUAD}/decisions.md`, '# Squad Decisions\n\n## Intake Readiness Verdict 2026-01-05T10:00:00Z demo\n\n* Turn: 1\n* Verdict: Ready-With-Gaps\n\n| Dimension | Result | Blocking Gaps | Non-Blocking Gaps |\n|---|---|---|---|\n| Clarity | pass | none | none |\n| Testability | fail | no acceptance criteria | none |\n\n## Council Verdict 2026-01-05T12:00:00Z demo-topic\n\n* Topic: demo\n* Council Members Dispatched: security, architect\n* Council Members Not Proposed: rai — no AI surface.\n* Verdict: Stop\n\n### Findings by Role\n\n| Role | Verdict | Risk | Blocking Issues | Conditions | Suggested Follow-ups |\n|---|---|---|---|---|---|\n| security | Block | Risk: High | Secret exposure; Token logged | Rotate keys.; Add tests. | none |\n\n### Implementation Gate\n\n* Permits Implementation Dispatch: no (Stop)\n* Conditions Outstanding: 2\n');
    await write(repo, `${SQUAD}/plans/plan.md`, '# Plan\n');
    await write(repo, `${SQUAD}/changes/changes.md`, '# Changes\n');
    await write(repo, `${SQUAD}/research/topic.md`, '# Research\n');
    await write(repo, `${SQUAD}/reviews/review.md`, `# Review of add\n\nPlan: plans/plan.md; changes in changes/changes.md.\nCapture: ${CAPTURE}/review.md\n\nVerdict: Fail\n\n| Severity | File | Finding |\n|---|---|---|\n| High | src/app.js:2 | add() subtracts |\n`);
    await write(repo, `${SQUAD}/history/Squad Researcher.md`, `# History: Squad Researcher\n${historyEntry(1, 'Research add', `${SQUAD}/research/topic.md`)}`);
    await write(repo, `${SQUAD}/history/Squad Lead.md`, `# History: Squad Lead\n${historyEntry(2, 'Plan add', `${SQUAD}/plans/plan.md`)}`);
    await write(repo, `${SQUAD}/history/Squad Reviewer.md`, `# History: Squad Reviewer\n${historyEntry(3, 'Review add', `${SQUAD}/reviews/review.md`)}`);
    await write(repo, `${SQUAD}/consumption.md`, '# Squad Consumption Ledger (Run: demo-run)\n\n## Attribution\n\n| Role | Member | Agent | Model | Model Source | Priced As | Tier |\n|---|---|---|---|---|---|---|\n| tester | | Squad Reviewer | gpt-test | cli-pinned | GPT | fast |\n\n## Usage & Cost\n\n| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |\n|---|---|---|---|---|---|---|---|---|\n| tester | 2 | 1,000 | 3,000 | 0 | 500 | 0.0100 | 1.00 | estimated |\n| **Total** | **2** | **1,000** | **3,000** | **0** | **500** | **0.0100** | **1.00** | |\n');

    await write(repo, `${SQUAD}/federation.md`, '# Squad Federation\n\n## Sub-Squads\n\n| Sub-squad | Profile | Kind | Location | Owner | Description |\n|---|---|---|---|---|---|\n| payments | default | in-repo | members/payments/ | team | Payments |\n');
    await write(repo, `${SQUAD}/members/payments/state.json`, { schemaVersion: '1.4', updated: '2026-01-04T00:00:00Z', turn: 1, mode: 'interactive', activeRoles: [] });
    await write(repo, `${SQUAD}/members/pr-12/state.json`, { schemaVersion: '1.4', updated: '2026-01-03T00:00:00Z', turn: 1, mode: 'autopilot', trigger: { event: 'pull_request', number: 12 } });
    await write(repo, `${SQUAD}/watch-audit/pr-12/AUDIT.md`, '# Audit\n');

    const line = (kind, oldLine, newLine, text) => ({ hunkId: 'h1', kind, oldLine, newLine, text });
    await write(repo, `${CAPTURE}/snapshots/snap-1/snapshot.json`, {
        schemaVersion: 1, reviewId: 'review-one', snapshotId: 'snap-1', capturedAt: '2026-01-05T13:00:00Z', repository: repo,
        target: { kind: 'branch', base: head, head, mergeBase: head, fingerprint: null, provider: null, selection: null, localMode: null },
        files: [
            { id: 'file-1', status: 'M', oldPath: 'src/app.js', newPath: 'src/app.js', evidencePath: 'snapshots/snap-1/files/file-1.json', omission: null, hunks: [] },
            { id: 'file-2', status: 'A', oldPath: null, newPath: 'logo.png', evidencePath: null, omission: 'Preview unavailable (binary).', hunks: [] },
        ],
        discussion: { status: 'not_applicable', items: [], limitations: [] }, omissions: [],
    });
    await write(repo, `${CAPTURE}/snapshots/snap-1/files/file-1.json`, {
        schemaVersion: 1, snapshotId: 'snap-1', fileId: 'file-1',
        lines: [line('context', 1, 1, 'export function add(a, b) {'), line('delete', 2, null, '    return a + b;'), line('add', null, 2, '    return a - b;')],
    });
    await write(repo, `${CAPTURE}/review-state.json`, {
        schemaVersion: 1, reviewId: 'review-one', snapshotId: 'snap-1', revision: 3, status: 'incomplete', snapshotPath: 'snapshots/snap-1/snapshot.json',
        areas: [
            { id: 'logic', title: 'Add logic', fileIds: ['file-1'], summary: '' },
            { id: 'assets', title: 'Assets', fileIds: ['file-2'], summary: '' },
        ],
        workItems: [
            { id: 'w1', perspective: 'functional', areaIds: ['logic'], fileIds: ['file-1'], required: true, status: 'completed' },
            { id: 'w2', perspective: 'functional', areaIds: ['assets'], fileIds: ['file-2'], required: true, status: 'blocked' },
        ],
        findings: [{ id: 'F1', severity: 'High', claim: 'add() subtracts instead of adding.', vector: 'functional', disposition: 'accepted', anchors: [{ fileId: 'file-1', hunkId: 'h1', side: 'new', startLine: 2, endLine: 2 }] }],
        reasons: [{ id: 'R1', title: 'Arithmetic change', why: 'The operator changed.', fileIds: ['file-1'] }],
        outcome: null, limitations: [],
    });
    return { repo, head };
}

const removeFixture = (repo) => fs.rm(repo, { recursive: true, force: true });

test('mission view projects stages, gates and Needs You from recorded evidence only', async () => {
    const { repo } = await createFixture();
    try {
        const view = await buildMissionView(repo, { rootId: 'root', busy: false });
        const status = Object.fromEntries(view.stages.map((stage) => [stage.id, stage.status]));
        assert.deepEqual(status, {
            discovery: 'not-recorded', intake: 'conditions', research: 'complete', plan: 'complete',
            council: 'blocked', implement: 'not-recorded', review: 'blocked', outcome: 'not-recorded',
        });
        const council = view.council[0];
        assert.equal(council.verdict, 'Stop');
        assert.equal(council.lenses[0].risk, 'High');
        assert.equal(council.lenses[0].blocking.length, 2);
        assert.equal(view.intake.dimensions.find((d) => d.name === 'Testability').blocking, 'no acceptance criteria');
        assert.deepEqual(council.conditions.map((c) => c.text), ['Rotate keys', 'Add tests.']);
        assert.equal(council.notProposed[0].role, 'rai');
        assert.equal(view.run.runId, 'demo-run');
        assert.ok(view.stages.find((s) => s.id === 'review').current);

        const needs = buildNeedsYou({ state: view.state, decisions: view.allDecisions, rootPath: view.root.path, overlay: { pendingQuestion: { requestId: 'q', question: 'Proceed?' } } });
        assert.deepEqual(needs.map((item) => item.kind), ['question', 'escalation', 'council-stop']);
    } finally {
        await removeFixture(repo);
    }
});

test('federation members and watch trails stay isolated per selected root', async () => {
    const { repo } = await createFixture();
    try {
        const { roots } = await listSquadRoots(repo);
        assert.deepEqual(roots.map((r) => [r.id, r.kind, r.registered]), [
            ['root', 'federation', true], ['member:payments', 'member', true], ['member:pr-12', 'watch', false],
        ]);
        const payments = await buildMissionView(repo, { rootId: 'member:payments' });
        assert.equal(payments.council.length, 0, 'a member never borrows the federation root verdicts');
        assert.ok(payments.stages.every((s) => s.status === 'not-recorded'));
        const watch = await buildMissionView(repo, { rootId: 'member:pr-12' });
        assert.equal(watch.watch.trigger.number, '12');
        assert.deepEqual(watch.watch.audit, [`${SQUAD}/watch-audit/pr-12/AUDIT.md`]);
    } finally {
        await removeFixture(repo);
    }
});

test('records written before a promotion still resolve after the move', async () => {
    const { repo } = await createFixture();
    try {
        await write(repo, `${SQUAD}/decisions.md`, '## 2026-01-04T00:00:00Z Promote single squad as payments\n\n* Prefix mapping: `.copilot-tracking/squad/` → `.copilot-tracking/squad/members/payments/`\n* Prefix mapping: `.copilot-tracking/plans/` → `.copilot-tracking/squad/members/payments/plans/`\n');
        await write(repo, `${SQUAD}/members/payments/plans/old.md`, '# Plan\n');
        await write(repo, `${SQUAD}/members/payments/history/Squad Lead.md`, `# History: Squad Lead\n${historyEntry(1, 'Plan', '.copilot-tracking/plans/old.md')}`);
        await write(repo, `${SQUAD}/members/payments/history/Squad Scribe.md`, '### 2026-01-04T00:00:00Z Federation promotion\n\n* Turn: 1\n* Deliverable: federation state\n');
        const view = await buildMissionView(repo, { rootId: 'member:payments' });
        assert.deepEqual(view.artifacts.map((item) => [item.path, item.exists]), [[`${SQUAD}/members/payments/plans/old.md`, true]]);
    } finally {
        await removeFixture(repo);
    }
});

test('review records: producer binds the referenced capture and the reader verifies it', { skip: !HAS_PWSH && 'pwsh is not available' }, async () => {
    const { repo, head } = await createFixture();
    try {
        const run = () => JSON.parse(execFileSync('pwsh', ['-NoProfile', '-File', PRODUCER, '-SquadRoot', path.join(repo, SQUAD), '-ReviewPath', `${SQUAD}/reviews/review.md`, '-RunId', 'demo-run', '-Turn', '3'], { encoding: 'utf8' }));
        const first = run();
        assert.equal(first.status, 'written');
        assert.equal(first.verdict, 'Fail');
        assert.equal(first.captureBound, true);
        assert.equal(run().status, 'unchanged');

        const record = JSON.parse(await fs.readFile(path.join(repo, first.path), 'utf8'));
        assert.deepEqual(validateReviewRecord(record), []);
        assert.equal(record.target.headSha, head);
        assert.equal(record.trace.status, 'linked');
        assert.deepEqual(record.areas.map((a) => [a.label, a.status]), [['Add logic', 'reviewed'], ['Assets', 'blocked']]);
        assert.deepEqual(record.findings[0].anchor, { fileId: 'file-1', hunkId: 'h1', side: 'new', line: 2 });

        const items = await listReviews(repo, SQUAD);
        assert.deepEqual(items.map((i) => i.type), ['record'], 'the Markdown and capture collapse into one record');
        const review = await getReview(repo, SQUAD, items[0].key);
        assert.equal(review.captureStatus, 'bound');
        assert.equal(review.freshness.state, 'fresh');
        assert.equal(review.areas[1].files[0].omission, 'Preview unavailable (binary).');
        const diff = await getCapturedDiff(repo, SQUAD, items[0].key, 'file-1');
        assert.deepEqual(diff.lines.map((l) => l.kind), ['context', 'delete', 'add']);

        await write(repo, 'src/other.js', 'export const x = 1;\n');
        git(repo, 'add', '.');
        git(repo, 'commit', '-qm', 'move head');
        const stale = await getReview(repo, SQUAD, items[0].key);
        assert.equal(stale.freshness.state, 'stale');
        assert.match(stale.freshness.detail, /1 commit\(s\) past the reviewed commit/);

        await fs.appendFile(path.join(repo, `${CAPTURE}/snapshots/snap-1/snapshot.json`), '\n');
        const tampered = await getReview(repo, SQUAD, items[0].key);
        assert.equal(tampered.captureStatus, 'changed');
        assert.equal(tampered.diffAvailable, false);
        await assert.rejects(() => getCapturedDiff(repo, SQUAD, items[0].key, 'file-1'), /No intact captured diff/);

        await write(repo, `${SQUAD}/reviews/review.md`, '# Review of add\n\nVerdict: Pass\n');
        const rewritten = (await listReviews(repo, SQUAD)).filter((i) => i.type !== 'core');
        assert.deepEqual(rewritten.map((i) => [i.type, i.verdict]), [['markdown', 'Pass']], 'a rewritten review never keeps the old record verdict');
        assert.equal((await getReview(repo, SQUAD, rewritten[0].key)).reasons[0].code, 'record-outdated');
    } finally {
        await removeFixture(repo);
    }
});

test('an area is Reviewed only when every reviewer covered every file', { skip: !HAS_PWSH && 'pwsh is not available' }, async () => {
    const { repo } = await createFixture();
    try {
        const statePath = path.join(repo, `${CAPTURE}/review-state.json`);
        const state = JSON.parse(await fs.readFile(statePath, 'utf8'));
        const work = (id, perspective, fileIds) => ({ id, perspective, areaIds: ['logic'], fileIds, required: true, status: 'completed' });
        state.areas = [{ id: 'logic', title: 'Add logic', fileIds: ['file-1', 'file-2'], summary: '' }];
        // Every reviewer finished, but "standards" never looked at file-2.
        state.workItems = [work('w1', 'functional', ['file-1', 'file-2']), work('w2', 'standards', ['file-1'])];
        const recordedStatus = async () => {
            // HVE Core bumps the revision on every state change, which is what refreshes the record.
            state.revision += 1;
            await fs.writeFile(statePath, JSON.stringify(state));
            const output = JSON.parse(execFileSync('pwsh', ['-NoProfile', '-File', PRODUCER, '-SquadRoot', path.join(repo, SQUAD), '-ReviewPath', `${SQUAD}/reviews/review.md`], { encoding: 'utf8' }));
            return JSON.parse(await fs.readFile(path.join(repo, output.path), 'utf8')).areas[0].status;
        };
        assert.equal(areaStatus(state.areas[0], state.workItems), 'in-progress');
        assert.equal(await recordedStatus(), 'in-progress');
        state.workItems.push(work('w3', 'standards', ['file-2']));
        assert.equal(areaStatus(state.areas[0], state.workItems), 'reviewed');
        assert.equal(await recordedStatus(), 'reviewed');
    } finally {
        await removeFixture(repo);
    }
});

test('a review without a capture reference reports coverage and diff as unavailable', { skip: !HAS_PWSH && 'pwsh is not available' }, async () => {
    const { repo } = await createFixture();
    try {
        await write(repo, `${SQUAD}/reviews/plain.md`, '# Plain\n\nVerdict: Pass\nVerdict: Pass\n\n- **Critical** — src/app.js:2 is wrong\n\n| Severity | Count |\n|---|---|\n| Critical | 0 |\n| High | none |\n');
        const output = JSON.parse(execFileSync('pwsh', ['-NoProfile', '-File', PRODUCER, '-SquadRoot', path.join(repo, SQUAD), '-ReviewPath', `${SQUAD}/reviews/plain.md`], { encoding: 'utf8' }));
        assert.equal(output.verdict, null);
        const record = JSON.parse(await fs.readFile(path.join(repo, output.path), 'utf8'));
        assert.deepEqual(validateReviewRecord(record), []);
        assert.equal(record.status, 'unavailable');
        assert.deepEqual(record.reasons.map((r) => r.code), ['verdict-ambiguous', 'capture-not-referenced']);
        assert.deepEqual(record.areas.map((a) => a.status), ['not-assessed']);
        assert.deepEqual(record.findings.map((f) => f.severity), ['Critical'], 'severity count rows are not findings');
    } finally {
        await removeFixture(repo);
    }
});

test('the published review schema and the reader accept the same keys', async () => {
    const schema = JSON.parse(await fs.readFile(SCHEMA, 'utf8'));
    const root = schema.properties;
    const finding = root.findings.items.properties;
    const nodes = {
        root: schema, source: root.source, captureRef: root.captureRef, target: root.target, observation: root.observation,
        trace: schema.$defs.trace, changeReason: root.changeReasons.items, area: root.areas.items, omission: root.omissions.items,
        finding: root.findings.items, location: finding.location, anchor: finding.anchor, reason: root.reasons.items,
    };
    assert.deepEqual(Object.keys(nodes).sort(), Object.keys(RECORD_KEYS).sort());
    for (const [name, node] of Object.entries(nodes)) assert.deepEqual(Object.keys(node.properties).sort(), [...RECORD_KEYS[name]].sort(), name);
});

const produce = (repo, review, ...args) => JSON.parse(execFileSync('pwsh', ['-NoProfile', '-File', PRODUCER, '-SquadRoot', path.join(repo, SQUAD), '-ReviewPath', `${SQUAD}/reviews/${review}`, ...args], { encoding: 'utf8' }));

test('review inputs name the reviewed range and traceability, and the status CLI reports staleness', { skip: !HAS_PWSH && 'pwsh is not available' }, async () => {
    const { repo, head: base } = await createFixture();
    try {
        await write(repo, 'src/app.js', 'export function add(a, b) {\n    return a + b;\n}\n');
        await write(repo, 'docs/acceptance.md', '# Criteria\n');
        git(repo, 'add', '.');
        git(repo, 'commit', '-qm', 'fix add');
        const head = git(repo, 'rev-parse', 'HEAD');
        await write(repo, `${SQUAD}/reviews/inputs.md`, `# Inputs\n\nVerdict: Pass\n\n## Review Inputs\n\n- Base: ${base.slice(0, 12)}\n- **Head:** \`${head}\`\n- Plan: plans/plan.md\n- Changes: changes/changes.md\n- Research: not applicable\n- Acceptance Criteria: docs/acceptance.md, docs/missing.md\n- Council Conditions: none\n`);

        const output = produce(repo, 'inputs.md');
        const record = JSON.parse(await fs.readFile(path.join(repo, output.path), 'utf8'));
        assert.deepEqual(validateReviewRecord(record), []);
        execFileSync('pwsh', ['-NoProfile', '-Command', `if (-not (Test-Json -Json (Get-Content -LiteralPath '${path.join(repo, output.path)}' -Raw) -SchemaFile '${SCHEMA}')) { exit 1 }`]);
        assert.deepEqual([record.target.basis, record.target.kind, record.target.baseSha, record.target.headSha], ['declared', 'branch', base, head]);
        assert.deepEqual(record.trace.planRefs, [`${SQUAD}/plans/plan.md`]);
        assert.deepEqual(record.trace.researchRefs, []);
        assert.deepEqual(record.trace.acceptanceRefs, ['docs/acceptance.md']);
        assert.match(record.reasons.find((reason) => reason.code === 'input-missing').message, /docs\/missing\.md/);

        const status = () => spawnSync(process.execPath, [STATUS_CLI, '--repo', repo, '--record', output.path], { encoding: 'utf8' });
        const fresh = status();
        assert.equal(fresh.status, 0, fresh.stderr);
        assert.equal(JSON.parse(fresh.stdout).state, 'fresh');
        await write(repo, 'src/app.js', 'export const add = (a, b) => a + b;\n');
        assert.equal(status().status, 3, 'uncommitted edits cannot be checked without a captured diff');
        git(repo, 'commit', '-qam', 'rewrite add');
        const stale = status();
        assert.equal(stale.status, 2, stale.stderr);
        assert.match(JSON.parse(stale.stdout).detail, /1 commit\(s\) past the declared reviewed commit/);
    } finally {
        await removeFixture(repo);
    }
});

test('a missing verdict comes from the capture outcome and a pull request names the target', { skip: !HAS_PWSH && 'pwsh is not available' }, async () => {
    const { repo, head } = await createFixture();
    try {
        const statePath = path.join(repo, `${CAPTURE}/review-state.json`);
        const state = JSON.parse(await fs.readFile(statePath, 'utf8'));
        await fs.writeFile(statePath, JSON.stringify({ ...state, outcome: 'approve_with_comments' }));
        await write(repo, `${SQUAD}/reviews/quiet.md`, `# Quiet\n\nCapture: ${CAPTURE}/review.md\n`);

        const output = produce(repo, 'quiet.md', '-PullRequest', '12', '-Repository', 'owner/repo', '-HeadSha', 'b'.repeat(40));
        assert.equal(output.verdict, 'Pass-With-Findings');
        const record = JSON.parse(await fs.readFile(path.join(repo, output.path), 'utf8'));
        assert.deepEqual(validateReviewRecord(record), []);
        assert.deepEqual([record.target.basis, record.target.kind, record.target.id, record.target.repositoryId, record.target.headSha], ['captured', 'pr', '12', 'owner/repo', head]);
        assert.deepEqual(record.reasons.map((reason) => reason.code), ['verdict-from-capture', 'capture-head-differs']);
    } finally {
        await removeFixture(repo);
    }
});

test('record validation is closed and legacy Markdown parsing keeps the canonical verdict', async () => {
    assert.deepEqual(validateReviewRecord({ schemaVersion: 2 }), ['unsupported schemaVersion 2']);
    const errors = validateReviewRecord({ schemaVersion: 1, reviewId: 'r', createdAt: 'x', revision: 1, origin: 'interactive', verdict: 'Approved', status: 'complete', source: { markdownRef: 'a' }, target: { kind: 'pr' }, areas: [], findings: [{ id: 'f', severity: 'Severe', label: 'x', html: '<b>' }], extra: 1 });
    assert.ok(errors.some((e) => e.includes('unknown key "extra"')));
    assert.ok(errors.some((e) => e.startsWith('verdict')));
    assert.ok(errors.some((e) => e.includes('findings[] has unknown key "html"')));
    const parsed = parseReviewMarkdown('# T\n\nVerdict: Pass-With-Findings\n\n| ID / severity | Exact file and line | Issue |\n|---|---|---|\n| RV-1 / High | a/b.py:12 | Boom |\n');
    assert.equal(parsed.verdict, 'Pass-With-Findings');
    assert.deepEqual(parsed.findings.map((f) => [f.severity, f.location.path, f.location.line]), [['High', 'a/b.py', 12]]);
    const summary = parseReviewMarkdown('| Severity | Count |\n|---|---|\n| Critical | 0 |\n| High | 2 |\n\n| Severity | Meaning |\n|---|---|\n| Critical | data loss |\n\n- **Critical**: None\n- High: no findings found\n');
    assert.deepEqual(summary.findings, []);
    const work = (perspective, status) => ({ perspective, status, areaIds: ['a'] });
    assert.equal(areaStatus({ id: 'a' }, [work('functional', 'completed'), work('standards', 'skipped')]), 'not-assessed');
});

test('freshness never claims a remote pull request is current', async () => {
    const git2 = async (_root, args) => {
        if (args[0] === 'rev-parse') return { code: 0, stdout: 'a'.repeat(40) };
        if (args[0] === 'diff' || args[0] === 'ls-files') return { code: 0, stdout: '' };
        return { code: 1, stdout: '' };
    };
    const capture = { snapshot: { files: [] } };
    const pr = await checkFreshness('.', { target: { kind: 'pr', headSha: 'a'.repeat(40) } }, capture, git2);
    assert.equal(pr.state, 'fresh');
    assert.match(pr.detail, /remote PR head was not checked/);
    const other = await checkFreshness('.', { target: { kind: 'pr', headSha: 'b'.repeat(40) } }, capture, git2);
    assert.equal(other.state, 'unknown');
    const none = await checkFreshness('.', { target: { kind: 'unknown' } }, null, git2);
    assert.equal(none.state, 'unknown');
    const unbound = await checkFreshness('.', { target: { kind: 'unknown' }, observation: { headSha: 'a'.repeat(40) } }, null, git2);
    assert.equal(unbound.state, 'unknown', 'an unchanged HEAD alone never proves the reviewed files are unchanged');
});

test('working-tree reviews go stale or unknown when files change after the capture', async () => {
    const { repo, head } = await createFixture();
    try {
        const capturedAt = new Date(Date.now() + 3_600_000).toISOString();
        const capture = { snapshot: { capturedAt, target: { kind: 'local', localMode: 'combined' }, files: [{ newPath: 'src/app.js', status: 'M' }] } };
        const view = { target: { kind: 'worktree', headSha: head } };
        assert.equal((await checkFreshness(repo, view, capture)).state, 'fresh');

        await write(repo, 'src/new.js', 'export const y = 2;\n');
        const outside = await checkFreshness(repo, view, capture);
        assert.equal(outside.state, 'unknown');
        assert.match(outside.detail, /src\/new\.js/);

        const later = new Date(Date.parse(capturedAt) + 10_000);
        await fs.utimes(path.join(repo, 'src/app.js'), later, later);
        const touched = await checkFreshness(repo, view, capture);
        assert.equal(touched.state, 'stale');
        assert.match(touched.detail, /src\/app\.js/);
    } finally {
        await removeFixture(repo);
    }
});

test('a passing review only clears older findings of the same review series', async () => {
    const repo = await fs.mkdtemp(path.join(os.tmpdir(), 'studio-series-'));
    try {
        const addReview = async (name, verdict, minute, table = '') => {
            await write(repo, `${SQUAD}/reviews/${name}.md`, `# ${name}\n\nVerdict: ${verdict}\n\n${table}`);
            const at = new Date(Date.UTC(2026, 0, 5, 10, minute));
            await fs.utimes(path.join(repo, `${SQUAD}/reviews/${name}.md`), at, at);
        };
        await addReview('auth-review', 'Fail', 1, '| Severity | Finding |\n|---|---|\n| High | token logged |\n');
        await addReview('docs-review', 'Pass', 2);
        assert.deepEqual((await unseenSevereFindings(repo, SQUAD)).map((f) => f.label), ['token logged']);
        await addReview('auth-review-v2', 'Pass', 3);
        assert.deepEqual(await unseenSevereFindings(repo, SQUAD), []);
    } finally {
        await removeFixture(repo);
    }
});

test('recorded closures stay listed but no longer count as open, in both parsers', { skip: !HAS_PWSH && 'pwsh is not available' }, async () => {
    const { repo } = await createFixture();
    try {
        await write(repo, `${SQUAD}/reviews/rereview.md`, [
            '# Rereview', '', 'Verdict: Fail', '',
            '| Finding ID | Severity | Title / Summary | Closeout Status |', '|---|---|---|---|',
            '| RV-1 | High | token logged | **Verified Fixed** |',
            '| RV-2 | High | race on save | **Partially Resolved (`RV-3` remains)** |',
            '| RV-3 | Critical | data loss | **Open** |',
            '| RV-4 | Medium | stale cache | Resolved for the fixture, not production |',
            '| - | None (`0` High, `0` Low) | Zero defects found | n/a |',
            '',
            '| Severity / disposition | File and line | Evidence |', '|---|---|---|',
            '| **Prior RV-5 / High — closed** | `src/a.js:3` | prior leak |',
            '| **RV-6 / High — not fixed** | `src/a.js:4` | still leaks |',
        ].join('\n'));
        const expected = [
            ['token logged', 'resolved'], ['race on save', null], ['data loss', null],
            ['stale cache', 'resolved'], ['prior leak', 'resolved'], ['still leaks', null],
        ];
        const pairs = (findings) => findings.map((f) => [f.label, f.disposition]);
        assert.deepEqual(pairs(parseReviewMarkdown(await fs.readFile(path.join(repo, `${SQUAD}/reviews/rereview.md`), 'utf8')).findings), expected);
        const open = (await unseenSevereFindings(repo, SQUAD)).filter((f) => f.reviewKey.endsWith('rereview.md'));
        assert.deepEqual(open.map((f) => f.label), ['race on save', 'data loss', 'still leaks']);

        const output = JSON.parse(execFileSync('pwsh', ['-NoProfile', '-File', PRODUCER, '-SquadRoot', path.join(repo, SQUAD), '-ReviewPath', `${SQUAD}/reviews/rereview.md`], { encoding: 'utf8' }));
        const record = JSON.parse(await fs.readFile(path.join(repo, output.path), 'utf8'));
        assert.deepEqual(validateReviewRecord(record), []);
        assert.deepEqual(pairs(record.findings), expected);
        const item = (await listReviews(repo, SQUAD)).find((i) => i.title.includes('rereview'));
        assert.deepEqual(item.counts, { Critical: 1, High: 2, Medium: 0, Low: 0, closed: 3 });
    } finally {
        await removeFixture(repo);
    }
});

test('stages need current evidence, not just a dispatch', () => {
    const entry = (agent, turn) => ({ agent, turn, title: agent, outcome: '', deliverables: [], artifacts: [] });
    const rail = buildStageRail({
        decisions: [{ kind: 'discovery', depth: 'standard', optIn: 'offer-accepted', handoff: 'abandoned', title: 'd', anchor: 'd' }],
        history: [entry('PRD Quality Reviewer', 1), entry('Squad Reviewer', 3), entry('Squad Implementor', 4)],
        roleFor: () => null,
        reviewVerdict: 'Pass',
        rootPath: SQUAD,
    });
    const status = Object.fromEntries(rail.map((stage) => [stage.id, stage.status]));
    assert.equal(status.discovery, 'attention');
    assert.equal(status.intake, 'attention');
    assert.equal(status.review, 'attention');
});

test('telemetry reports native buckets, cost ceiling and metadata-only timeline', async () => {
    const { repo } = await createFixture();
    try {
        const { roots } = await listSquadRoots(repo);
        const telemetry = await buildTelemetry(repo, roots[0], { execution: { runs: [], compactions: 0 } });
        assert.equal(telemetry.ledger.basis, 'estimated');
        assert.equal(telemetry.ledger.total.cacheRead, 3000);
        assert.equal(telemetry.ceiling.percent, 25);
        assert.equal(telemetry.timeline.length, 3);
        assert.equal(telemetry.agents.find((a) => a.agent === 'Squad Reviewer').cacheHitRate, 75);
        assert.doesNotMatch(JSON.stringify(telemetry), /SECRET-PROMPT/);
        assert.equal(costCeiling({ ceilingUsd: null, decision: 'not-requested' }).state, 'not-configured');
        assert.equal(parseLedger('# Squad Consumption Ledger (Run: x)\n\n## Usage & Cost\n\n| Role | Requests | In Tokens | Exact Cost (USD) | Basis |\n|---|---|---|---|---|\n| lead | 3 | 10 | 0.5 | exact-native |\n').basis, 'exact');
    } finally {
        await removeFixture(repo);
    }
});

test('capability directory covers every profile and pack and composes only admitted fields', () => {
    assert.equal(PROFILES.length, 11);
    assert.equal(PACKS.length, 13);
    assert.equal(new Set(CAPABILITIES.map((c) => c.id)).size, CAPABILITIES.length);
    const request = composeNativeRequest('plan', { request: 'Add billing', profile: 'azure', packs: ['dotnet'], mode: 'autopilot', costCeiling: '5' }, { root: { id: 'member:payments', name: 'payments', path: `${SQUAD}/members/payments`, registered: true } });
    assert.equal(request.agent, 'Squad Federation Coordinator');
    assert.match(request.prompt, /- request: "Add billing"\n- profile: azure\n- pack: dotnet\n- mode: autopilot\n- cost-ceiling: 5\n- squad: payments/);
    assert.throws(() => composeNativeRequest('plan', { request: 'x', command: 'rm -rf' }), /does not apply/);
    assert.throws(() => composeNativeRequest('plan', {}), /Describe what you want/);
    assert.throws(() => composeNativeRequest('implement', { request: 'x', routing: 'economy' }), /consent/);
    assert.throws(() => composeNativeRequest('implement', { request: 'x', profile: 'root' }), /Unsupported profile/);
});

test('mission routes require the token, confine reads, keep marks private and confirm native sends once', async () => {
    const { repo } = await createFixture();
    const home = await fs.mkdtemp(path.join(os.tmpdir(), 'studio-mission-home-'));
    const sent = [];
    const opened = [];
    const bridge = createSessionBridge({ getSession: () => ({ send: async (options) => { sent.push(options); return 'm1'; } }), onStateChanged: () => {}, log: () => {} });
    const server = await createStudioServer({
        instanceId: 'mission', getSessionKey: () => 's', getRepoRoot: () => repo,
        store: createStudioStore({ artifactsDir: home }), bridge,
        openInEditor: async (file, line) => { opened.push([file, line]); return true; },
    });
    try {
        const html = await (await fetch(server.url)).text();
        const token = html.match(/data-csrf-token="([a-f0-9]+)"/)[1];
        const post = async (route, body, headers = { 'X-Studio-Token': token }) => {
            const res = await fetch(`${server.url}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) });
            return { status: res.status, body: await res.json() };
        };
        assert.equal((await post('api/mission/view', {}, {})).status, 403);
        const port = new URL(server.url).port;
        const rebound = await new Promise((resolve, reject) => {
            import('node:http').then(({ default: http }) => {
                http.get({ host: '127.0.0.1', port, path: '/api/state', headers: { host: `attacker.example:${port}` } }, (res) => resolve(res.statusCode)).on('error', reject);
            });
        });
        assert.equal(rebound, 421);

        const view = await post('api/mission/view', { rootId: 'root' });
        assert.equal(view.status, 200);
        assert.equal(view.body.root.id, 'root');
        assert.ok(view.body.needsYou.some((item) => item.kind === 'finding'));
        assert.equal(view.body.state, undefined);
        assert.equal(view.body.fingerprint, await fingerprintRoot(repo, 'root'));

        for (const relative of ['../outside.md', 'src/app.js', '.git/config', 'C:/Windows/win.ini']) {
            const result = await post('api/mission/artifact', { path: relative });
            assert.ok(result.status >= 400 || result.body.content === null, `must not preview ${relative}`);
        }
        const preview = await post('api/mission/artifact', { path: `${SQUAD}/decisions.md` });
        assert.match(preview.body.content, /Council Verdict/);
        await post('api/mission/open', { path: 'src/app.js', line: 2 });
        assert.equal(opened[0][1], 2);

        const reviews = await post('api/mission/reviews', { rootId: 'root' });
        const key = reviews.body.reviews[0].key;
        const before = await fs.readFile(path.join(repo, `${SQUAD}/reviews/review.md`), 'utf8');
        const review = await post('api/mission/review', { rootId: 'root', key });
        const finding = review.body.findings[0];
        await post('api/mission/marks', { key, findingId: finding.id, seen: true, bookmark: true });
        const marked = await post('api/mission/review', { rootId: 'root', key });
        assert.equal(marked.body.findings[0].seen, true);
        assert.equal(marked.body.verdict, 'Fail', 'private marks never change the verdict');
        assert.equal(await fs.readFile(path.join(repo, `${SQUAD}/reviews/review.md`), 'utf8'), before);
        assert.equal(git(repo, 'status', '--porcelain'), '');
        await assert.rejects(() => fs.stat(path.join(repo, 'marks.json')));
        assert.equal((await post('api/mission/review', { rootId: 'root', key: 'markdown:../secrets.md' })).status, 404);

        const previewRequest = await post('api/mission/action', { op: 'preview', capabilityId: 'research', fields: { request: 'Investigate' } });
        assert.equal(sent.length, 0, 'preview never sends');
        const confirmed = await post('api/mission/action', { op: 'confirm', ticket: previewRequest.body.ticket });
        assert.equal(confirmed.body.status, 'handed-off');
        assert.equal(sent.length, 1);
        assert.match(sent[0].prompt, /^Use the Squad Federation Coordinator agent\.\nResearch only/, 'a federation root is routed by the federation coordinator');
        assert.equal((await post('api/mission/action', { op: 'confirm', ticket: previewRequest.body.ticket })).status, 409);
        assert.equal((await post('api/mission/action', { op: 'open-review', stateRef: `${CAPTURE}/review-state.json` })).status, 409, 'no Code Review canvas in this Studio');
        assert.equal((await post('api/mission/action', { op: 'open-review', stateRef: `${CAPTURE}/../../../../secrets/review-state.json` })).status, 400);

        await write(repo, 'docs/squad-governance-report-2026-01-05.html', '<h1>Report</h1><script>alert(1)</script>');
        const ticket = await post('api/mission/report', { path: 'docs/squad-governance-report-2026-01-05.html' });
        const report = await fetch(new URL(ticket.body.url, server.url));
        assert.match(report.headers.get('content-security-policy'), /sandbox/);
        assert.equal((await fetch(new URL(ticket.body.url, server.url))).status, 404);

        const prefs = await post('api/preferences', { workspaceMode: 'mission', missionDensity: 'full' });
        assert.equal(prefs.body.preferences.workspaceMode, 'mission');
        assert.equal(prefs.body.preferences.theme, 'system');
    } finally {
        await server.close();
        await removeFixture(repo);
        await fs.rm(home, { recursive: true, force: true });
    }
});

test('composed core canvases join once through Studio and a broken one is skipped', async () => {
    const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'studio-core-'));
    try {
        for (const name of ['code-review', 'rpi-workflow']) await write(dir, `${name}/canvas.mjs`, '// composed at install time\n');
        const connected = [];
        const logs = [];
        const loaded = await loadCoreCanvases(pathToFileURL(`${dir}${path.sep}`), {
            log: (message) => logs.push(message),
            load: async (url) => {
                if (url.includes('rpi-workflow')) throw new Error('boom');
                connected.push(await joinCoreSession({ canvases: [{ id: 'hve-core-code-review' }] }));
            },
        });
        assert.deepEqual(loaded.names, ['code-review']);
        assert.deepEqual(loaded.canvases, [{ id: 'hve-core-code-review' }]);
        assert.match(logs.join('\n'), /rpi-workflow canvas is unavailable: boom/);
        loaded.connect('session');
        await new Promise((resolve) => setImmediate(resolve));
        assert.deepEqual(connected, ['session']);
        await assert.rejects(joinCoreSession(), /only through loadCoreCanvases/);
    } finally {
        await fs.rm(dir, { recursive: true, force: true });
    }
});

test('utility skills run as slash commands and core canvases open directly', async () => {
    const calls = [];
    let queued = true;
    const session = {
        send: async (options) => { calls.push(['send', options.prompt]); return 'id'; },
        rpc: {
            commands: { enqueue: async ({ command }) => { calls.push(['command', command]); return { queued }; } },
            canvas: { open: async (input) => calls.push(['canvas', input]) },
        },
    };
    const bridge = createSessionBridge({
        getSession: () => session, onStateChanged: () => {}, log: () => {},
        getCoreCanvas: (name) => (name === 'code-review' ? { canvasId: 'hve-core-code-review', extensionId: 'studio' } : null),
    });
    await bridge.sendNativeRequest({ skill: 'squad-doctor', prompt: 'Check the squad.', displayPrompt: 'Doctor' });
    queued = false;
    const manual = await bridge.sendNativeRequest({ skill: 'squad-learn', userOnly: true, prompt: 'Draft it.', displayPrompt: 'Learn' });
    await bridge.sendNativeRequest({ skill: 'squad-doctor', prompt: 'Check the squad.', displayPrompt: 'Doctor' });
    assert.equal(manual.manualCommand, '/squad-learn');
    assert.deepEqual(calls.map((call) => call.slice(0, 2)), [
        ['command', '/squad-doctor Check the squad.'],
        ['command', '/squad-learn Draft it.'],
        ['command', '/squad-doctor Check the squad.'],
        ['send', 'Use the `squad-doctor` skill.\nCheck the squad.'],
    ]);

    calls.length = 0;
    assert.deepEqual(await bridge.openCoreCanvas('code-review', { state: '.copilot-tracking/reviews/code-reviews/2026-01-05/a/review-state.json' }), { canvasId: 'hve-core-code-review' });
    assert.match(calls[0][1].instanceId, /^studio-code-review-[0-9a-f]{8}$/);
    assert.equal(await bridge.openCoreCanvas('session-log'), null);
});

test('rosters that name retired agents still match the replacement charters', () => {
    const roster = parseRoster('| Role | Member Name | Agent Name (Primary) | Alternate Agents |\n| --- | --- | --- | --- |\n| privacy | | Privacy Planner | — |\n| security | | Security Planner | Skill Assessor |\n');
    assert.equal(findRosterRow(roster, 'Squad Privacy')?.role, 'privacy');
    assert.equal(findRosterRow(roster, 'Squad Security')?.role, 'security');
    assert.equal(findRosterRow(roster, 'Security Planner')?.role, 'security');

    // History written before Doctor rewrote the roster keeps the retired name.
    const repaired = parseRoster('| Role | Member Name | Agent Name (Primary) | Alternate Agents |\n| --- | --- | --- | --- |\n| security | | Squad Security | Squad Fact Checker |\n| fact-checker | | Squad Fact Checker | — |\n');
    assert.equal(findRosterRow(repaired, 'Security Planner')?.role, 'security');
    assert.equal(findRosterRow(repaired, 'Finding Deep Verifier')?.role, 'fact-checker');

    // The row an agent leads wins over an earlier row that lists it as an alternate.
    const shared = parseRoster('| Role | Member Name | Agent Name (Primary) | Alternate Agents |\n| --- | --- | --- | --- |\n| researcher | | Squad Researcher | Squad Analyst |\n| analyst | | Squad Analyst | — |\n');
    assert.equal(findRosterRow(shared, 'Squad Analyst')?.role, 'analyst');
});

test('session bridge records subagent metadata only and selects the owning agent without changing mode', async () => {
    let handler = null;
    const calls = [];
    const session = {
        on: (callback) => { handler = callback; },
        getEvents: async () => [{ type: 'subagent.started', timestamp: '2026-01-05T10:00:00Z', data: { toolCallId: 't1', agentDisplayName: 'Squad Researcher', agentDescription: 'SECRET-PROMPT' } }],
        send: async (options) => { calls.push(['send', options]); return 'id'; },
        rpc: {
            agent: { list: async () => ({ agents: [{ name: 'hve-squad:squad-doctor' }] }), select: async (input) => calls.push(['select', input]) },
            mode: { set: async () => calls.push(['mode']) },
        },
    };
    const bridge = createSessionBridge({ getSession: () => session, onStateChanged: () => {}, log: () => {} });
    bridge.attachSessionListeners(session);
    await new Promise((resolve) => setImmediate(resolve));
    handler({ type: 'subagent.completed', timestamp: '2026-01-05T10:01:00Z', data: { toolCallId: 't1', agentDisplayName: 'Squad Researcher', durationMs: 60000, totalTokens: 900 } });
    const snapshot = bridge.getExecutionSnapshot();
    assert.deepEqual(snapshot.runs.map((r) => [r.agent, r.status, r.durationMs, r.totalTokens]), [['Squad Researcher', 'completed', 60000, 900]]);
    assert.doesNotMatch(JSON.stringify(snapshot), /SECRET-PROMPT/);

    assert.equal(findAgentName([{ name: 'plugin:squad-doctor' }], 'Squad Doctor'), 'plugin:squad-doctor');
    await bridge.sendNativeRequest({ agent: 'Squad Doctor', prompt: 'Run the doctor.', displayPrompt: 'Doctor' });
    assert.deepEqual(calls.map((c) => c[0]), ['select', 'send']);
    assert.equal(calls[1][1].prompt, 'Run the doctor.');
});
