// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const STUDIO_ROOT = path.resolve(
    __dirname,
    '../../../squad-src/.github/skills/squad/extensions/hve-squad-studio',
);

const {
    PACK_CARDS,
    composeHelperBrief,
    composeRefinementLaunch,
    composeStudioLaunch,
    describeRolePlainly,
    detectSuggestedPacks,
} = await import(new URL(`file://${STUDIO_ROOT.replace(/\\/g, '/')}/lib/catalog.mjs`).href);
const { createStudioStore } = await import(
    new URL(`file://${STUDIO_ROOT.replace(/\\/g, '/')}/lib/store.mjs`).href
);
const {
    computeTargetFingerprint,
    parseConnectionsJson,
    parseStructuredVerdicts,
    readLiveWorkspaceSnapshot,
    resolveSafeWorkspacePath,
    saveUploadedDocument,
} = await import(
    new URL(`file://${STUDIO_ROOT.replace(/\\/g, '/')}/lib/state-reader.mjs`).href
);
const {
    ensurePredefinedSquadInitialized,
    validateAndWriteStudioConnections,
} = await import(
    new URL(`file://${STUDIO_ROOT.replace(/\\/g, '/')}/lib/squad-initializer.mjs`).href
);
const {
    classifyPendingQuestion,
    createSessionBridge,
    findCoordinatorAgentName,
    pickRecommendedChoice,
} = await import(
    new URL(`file://${STUDIO_ROOT.replace(/\\/g, '/')}/lib/session-bridge.mjs`).href
);
const { createStudioServer } = await import(
    new URL(`file://${STUDIO_ROOT.replace(/\\/g, '/')}/lib/server.mjs`).href
);

test('composeStudioLaunch translates beginner options into displayPrompt and structured HVE Squad prompt', () => {
    const res = composeStudioLaunch({
        goalId: 'web-app',
        goalText: 'Build a friendly booking website for Sunny Crumb Bakery',
        workingStyle: 'guided-auto',
        budgetStyle: 'saver',
        spendingLimitUsd: 5,
        coordinatorSelected: true,
    });

    assert.equal(res.profile, 'product');
    assert.equal(res.sessionMode, 'autopilot');
    assert.match(res.displayPrompt, /^HVE Squad Studio: Build a friendly booking website/);
    assert.match(res.displayPrompt, /Do most of the work for me/);
    assert.match(res.displayPrompt, /Save budget/);
    assert.match(res.displayPrompt, /Limit \$5/);
    assert.match(res.prompt, /- profile: product/);
    assert.match(res.prompt, /- mode: autopilot/);
    assert.match(res.prompt, /- routing: economy/);
    assert.match(res.prompt, /Write-SquadHandoff\.ps1 -Quiet directly/);
    assert.match(res.prompt, /dispatch Scribe only for exit 2 or genuinely cold operations/);
    assert.match(res.prompt, /- cost-ceiling: 5/);
});

test('composeHelperBrief turns 3-click helper choices into a plain-English HVE Squad goal', () => {
    const brief = composeHelperBrief({
        outcomeId: 'shareable-deck',
        audienceId: 'stakeholders',
        readinessId: 'just-an-idea',
        topicNote: 'Community solar initiative',
    });

    assert.equal(brief.goalId, 'slides-deck');
    assert.equal(brief.discovery, 'quick');
    assert.match(brief.goalText, /HVE Squad/);
    assert.match(brief.goalText, /Community solar initiative/);
});

test('findCoordinatorAgentName resolves plugin-qualified and repository agent identifiers', () => {
    assert.equal(
        findCoordinatorAgentName([
            { name: 'hve-squad:squad-coach', displayName: 'Squad Coach' },
            { name: 'hve-squad:squad-coordinator', displayName: 'Squad Coordinator' },
        ]),
        'hve-squad:squad-coordinator',
    );
    assert.equal(
        findCoordinatorAgentName([{ name: 'Squad Coordinator' }]),
        'Squad Coordinator',
    );
    assert.equal(findCoordinatorAgentName([{ name: 'unrelated-agent' }]), null);
});

test('pickRecommendedChoice prefers choices marked (Recommended)', () => {
    const picked = pickRecommendedChoice([
        'Manual setup',
        'Simple form on the page (Recommended)',
    ]);
    assert.equal(picked, 'Simple form on the page (Recommended)');
});

test('readLiveWorkspaceSnapshot projects chosen squad, history deliverables, and blocks path traversal', async () => {
    const tmpRepo = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-ws-'));
    try {
        const squadDir = path.join(tmpRepo, '.copilot-tracking', 'squad');
        const historyDir = path.join(squadDir, 'history');
        const outDir = path.join(tmpRepo, 'outputs');
        await fs.mkdir(historyDir, { recursive: true });
        await fs.mkdir(outDir, { recursive: true });

        await fs.writeFile(
            path.join(squadDir, 'state.json'),
            JSON.stringify({
                schemaVersion: '1.4',
                turn: 2,
                mode: 'autopilot',
                activeRoles: ['Squad Implementor'],
                currentRun: {
                    estCostUsd: 0.25,
                    costPreflight: { ceilingUsd: 5, remainingUsd: 4.75 },
                },
            }),
            'utf8',
        );
        await fs.writeFile(
            path.join(squadDir, 'team.md'),
            '# Squad Team\n\n* **Profile**: `product`\n\n| Member | Role | Agent |\n| --- | --- | --- |\n| Designer | UX | UX UI Designer |\n| Builder | Dev | Squad Implementor |\n',
            'utf8',
        );
        await fs.writeFile(path.join(outDir, 'index.html'), '<!doctype html><title>Bakery</title><h1>Sunny Crumb</h1>', 'utf8');
        await fs.writeFile(
            path.join(historyDir, 'Squad Implementor.md'),
            '# History: Squad Implementor\n\n### 2026-11-14T10:00:00Z Built bakery homepage\n\n* Turn: 2\n* Request: Build homepage\n* Deliverable: `outputs/index.html` (1 KB)\n* Outcome: Created responsive bakery homepage.\n',
            'utf8',
        );

        const snap = await readLiveWorkspaceSnapshot(tmpRepo);
        assert.equal(snap.hasSquadState, true);
        assert.equal(snap.chosenSquad.profileId, 'product');
        assert.equal(snap.chosenSquad.members.length, 2);
        assert.equal(snap.deliverables.length, 1);
        assert.equal(snap.deliverables[0].relativePath, 'outputs/index.html');
        assert.equal(snap.deliverables[0].friendlyType, 'Interactive Web Page');

        await assert.rejects(() => resolveSafeWorkspacePath(tmpRepo, '../outside.txt'));
        await assert.rejects(() => resolveSafeWorkspacePath(tmpRepo, '/etc/passwd'));
    } finally {
        await fs.rm(tmpRepo, { recursive: true, force: true });
    }
});

test('readLiveWorkspaceSnapshot shows a federation\'s sub-squad members and results', async () => {
    const tmpRepo = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-fed-'));
    const write = async (relative, content) => {
        const target = path.join(tmpRepo, relative);
        await fs.mkdir(path.dirname(target), { recursive: true });
        await fs.writeFile(target, content, 'utf8');
    };
    try {
        const squad = '.copilot-tracking/squad';
        const member = `${squad}/members/product`;
        await write(`${squad}/state.json`, JSON.stringify({ schemaVersion: '1.4', turn: 2, activeRoles: [] }));
        await write(`${squad}/federation.md`, '## Sub-Squads\n\n| Sub-squad | Profile | Kind | Location |\n|---|---|---|---|\n| product | product | in-repo | members/product/ |\n');
        await write(`${squad}/decisions.md`, '## 2026-01-01T00:00:00Z Promote single squad as product\n\n* Prefix mapping: `.copilot-tracking/research/` → `.copilot-tracking/squad/members/product/research/`\n');
        await write(`${member}/decisions.md`, '## Intake Readiness Verdict 2026-01-02T00:00:00Z demo\n\n* Verdict: Ready-With-Gaps\n');
        await write(`${member}/team.md`, '| Role | Member Name | Agent Name (Primary) |\n|---|---|---|\n| analyst |  | Squad Analyst |\n');
        await write(`${member}/research/topic.md`, '# Research\n');
        await write(`${member}/plans/brd.md`, '# BRD\n');
        await write(`${member}/history/Squad Analyst.md`, '### 2026-01-03T00:00:00Z BRD draft\n\n* Deliverable: `plans/brd.md`\n* Outcome: BRD drafted.\n\n### 2026-01-02T00:00:00Z Research before promotion\n\n* Deliverable: `.copilot-tracking/research/topic.md`\n* Outcome: Researched.\n');
        await write(`${member}/history/Squad Scribe.md`, '### 2026-01-03T00:00:01Z Hand-off\n\n* Deliverable: `consumption.md`, `history/Squad Analyst.md`\n');

        const snap = await readLiveWorkspaceSnapshot(tmpRepo);
        assert.equal(snap.chosenSquad.profileId, 'product');
        assert.equal(snap.chosenSquad.members.length, 1);
        assert.deepEqual(snap.deliverables.map((item) => item.relativePath).sort(), [`${member}/plans/brd.md`, `${member}/research/topic.md`]);
        assert.equal(snap.intakeCheckup.verdict, 'Ready-With-Gaps');
        assert.ok(snap.milestones.some((item) => item.title === 'BRD draft'));
    } finally {
        await fs.rm(tmpRepo, { recursive: true, force: true });
    }
});

test('createStudioServer enforces CSRF token, serves CSP headers, and persists preferences across sessions', async () => {
    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-srv-'));
    const store = createStudioStore({ artifactsDir: tmpDir });
    const bridge = createSessionBridge({
        getSession: () => null,
        onStateChanged: () => {},
        log: () => {},
    });
    const server = await createStudioServer({
        instanceId: 'test-1',
        getSessionKey: () => 'session-abc',
        getRepoRoot: () => tmpDir,
        store,
        bridge,
    });

    try {
        const htmlRes = await fetch(server.url);
        assert.equal(htmlRes.status, 200);
        assert.match(htmlRes.headers.get('content-security-policy') ?? '', /default-src 'none'/);
        const htmlText = await htmlRes.text();
        assert.match(htmlText, /HVE Squad Studio/);
        const tokenMatch = htmlText.match(/data-csrf-token="([a-f0-9]+)"/);
        assert.ok(tokenMatch, 'CSRF token must be embedded in document root');
        const token = tokenMatch[1];

        const forbidden = await fetch(`${server.url}api/preferences`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ neverAutoOpen: true }),
        });
        assert.equal(forbidden.status, 403);

        const allowed = await fetch(`${server.url}api/preferences`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Studio-Token': token,
            },
            body: JSON.stringify({ neverAutoOpen: true, theme: 'dark' }),
        });
        assert.equal(allowed.status, 200);
        const prefJson = await allowed.json();
        assert.equal(prefJson.preferences.neverAutoOpen, true);
        assert.equal(prefJson.preferences.theme, 'dark');

        // Verify composeRefinementLaunch and role translation stay jargon-free
        const ref = composeRefinementLaunch({ refinementId: 'visual-polish', details: 'Warmer colors' });
        assert.match(ref.displayPrompt, /HVE Squad Studio/);
        assert.equal(describeRolePlainly('Squad Coordinator').friendlyName, 'HVE Squad Coordinator');

        // Verify document upload over HTTP + auto-detected pack suggestion
        const uploadRes = await fetch(`${server.url}api/upload`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Studio-Token': token,
            },
            body: JSON.stringify({
                fileName: 'teams-catering-spec.md',
                base64Content: Buffer.from('Build a SharePoint and Microsoft 365 catering portal.').toString('base64'),
            }),
        });
        assert.equal(uploadRes.status, 200);
        const uploadJson = await uploadRes.json();
        assert.equal(uploadJson.state.draft.uploadedFiles.length, 1);
        assert.ok(
            uploadJson.state.suggestedPacks.some((p) => p.id === 'm365-copilot'),
            'Should auto-suggest m365-copilot pack from uploaded document text',
        );
    } finally {
        await server.close();
        await fs.rm(tmpDir, { recursive: true, force: true });
    }
});

test('predefined init, intake document upload, pack preview guardrails, and council checkups compose cleanly', async () => {
    const tmpRepo = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-intake-'));
    try {
        const savedDoc = await saveUploadedDocument(tmpRepo, {
            fileName: 'catering-requirements.md',
            base64Content: Buffer.from('# Requirements\nPower Apps order screen with Dataverse.').toString('base64'),
        });
        assert.equal(savedDoc.relativePath, '.copilot-tracking/studio-inputs/catering-requirements.md');

        const suggested = detectSuggestedPacks('', [savedDoc]);
        assert.equal(suggested[0]?.id, 'power-platform');
        assert.ok(
            detectSuggestedPacks('Review FinOps Azure cost guardrails and Azure Local sizing').some(
                (pack) => pack.id === 'azure-cloud',
            ),
        );
        const aiInfraCard = PACK_CARDS.find((pack) => pack.id === 'ai-infra');
        assert.ok(aiInfraCard, 'PACK_CARDS must include ai-infra');
        assert.equal(aiInfraCard.hasPreview, false);
        assert.equal(aiInfraCard.previewNote, '');
        assert.deepEqual(
            composeStudioLaunch({ goalId: 'web-app', goalText: 'Build a bakery site' }).packs,
            [],
        );
        assert.ok(
            detectSuggestedPacks('Design an AI landing zone with InfiniBand RDMA GPU cluster and Managed Lustre').some(
                (pack) => pack.id === 'ai-infra',
            ),
        );
        const cloudNativeCard = PACK_CARDS.find((pack) => pack.id === 'cloud-native');
        assert.ok(cloudNativeCard, 'PACK_CARDS must include cloud-native');
        assert.equal(cloudNativeCard.title, 'Cloud Native Apps & APIs (ACA, App Service & Integration)');
        assert.equal(cloudNativeCard.hasPreview, false);
        assert.equal(cloudNativeCard.previewNote, '');
        assert.ok(
            detectSuggestedPacks('Modernize a Spring Boot service on Azure Container Apps with API Management, Service Bus, and KEDA').some(
                (pack) => pack.id === 'cloud-native',
            ),
        );
        const azureMigrateCard = PACK_CARDS.find((pack) => pack.id === 'azure-migrate');
        assert.ok(azureMigrateCard, 'PACK_CARDS must include azure-migrate');
        assert.equal(azureMigrateCard.title, 'Enterprise Migrate & Modernize (VMs, DBs, AVS & AVD)');
        assert.equal(azureMigrateCard.hasPreview, false);
        assert.equal(azureMigrateCard.previewNote, '');
        assert.ok(
            detectSuggestedPacks('Assess RVTools vSphere estate for Azure Migrate 6R cutover waves, AVS HCX, and AVD FSLogix host pools').some(
                (pack) => pack.id === 'azure-migrate',
            ),
        );
        const sovereignCard = PACK_CARDS.find((pack) => pack.id === 'sovereign-cloud');
        assert.ok(sovereignCard, 'PACK_CARDS must offer the exact opt-in sovereign-cloud pack');
        assert.equal(
            sovereignCard.title,
            'Sovereign Cloud & Landing Zones (SLZ, Confidential Compute & Key Custody)',
        );
        assert.equal(sovereignCard.hasPreview, false);
        assert.equal(sovereignCard.previewNote, '');
        for (const request of [
            'Assess platform/slz for a sovereign landing zone',
            'Map EU Data Boundary and Customer Lockbox requirements',
            'Design confidential computing with Managed HSM key custody',
            'Plan disconnected Azure Local air-gapped operations',
        ]) {
            assert.ok(
                detectSuggestedPacks(request).some((pack) => pack.id === 'sovereign-cloud'),
                `explicit sovereignty signal should suggest sovereign-cloud: ${request}`,
            );
        }
        assert.ok(
            !detectSuggestedPacks('Build a standard Azure App Service with a Key Vault and public Azure SQL').some(
                (pack) => pack.id === 'sovereign-cloud',
            ),
            'generic Azure resources must not silently activate sovereign-cloud',
        );
        const sovereignLaunch = composeStudioLaunch({
            goalId: 'docs-report',
            goalText: 'Assess regional confidential compute, do not deploy',
            selectedPacks: ['sovereign-cloud'],
            allowPackPreviews: false,
        });
        assert.deepEqual(sovereignLaunch.packs, ['sovereign-cloud']);
        assert.match(sovereignLaunch.prompt, /- pack: sovereign-cloud/);
        assert.ok(!sovereignLaunch.packs.includes('azure-cloud'));

        const launch = composeStudioLaunch({
            goalId: 'docs-report',
            goalText: 'Build the catering order workflow from my attached notes',
            selectedPacks: ['power-platform'],
            allowPackPreviews: false,
            requestCouncilCheckup: true,
            validateIntake: true,
            uploadedFiles: [savedDoc],
            coordinatorSelected: true,
            preSeeded: false,
        });

        assert.equal(launch.profile, 'product', 'Uploaded docs with intake checkup ensure intake-validator profile');
        assert.deepEqual(launch.packs, ['power-platform']);
        assert.match(launch.prompt, /- pack: power-platform/);
        assert.match(launch.prompt, /- inputs: \.copilot-tracking\/studio-inputs\/catering-requirements\.md/);
        assert.match(launch.prompt, /layout: single/);
        assert.match(launch.prompt, /naming: skip/);
        assert.match(launch.prompt, /"approvalChannel":"in-chat","enabled":false/);
        assert.match(launch.prompt, /NOT approved \(use core stable pack skills only/);
        assert.match(launch.prompt, /intakeValidation:/);
        assert.match(launch.prompt, /preBuildCheckup:/);

        const verdicts = parseStructuredVerdicts(`# Squad Decisions

## Intake Readiness Verdict 2026-11-14T12:00:00Z catering

* Topic: Catering workflow
* Inputs Reviewed: .copilot-tracking/studio-inputs/catering-requirements.md
* Validator Dispatched: PRD Quality Reviewer
* Verdict: Ready-With-Gaps
* Remediation Cycles: 0

### Findings

| Dimension | Result | Blocking Gaps | Non-Blocking Gaps |
| --- | --- | --- | --- |
| Completeness | pass | none | Assumed single store |
| Clarity | pass | none | none |

## Council Waiver 2026-11-14T12:05:00Z catering
* Decision: waived by user
`);
        assert.equal(verdicts.intakeCheckup?.verdict, 'Ready-With-Gaps');
        assert.equal(verdicts.intakeCheckup?.dimensions.length, 2);
        assert.equal(verdicts.councilCheckup?.verdict, 'Waived');

        const councilQ = classifyPendingQuestion(
            'Propose task-fit council (architect, security, cost-manager) or waive?',
            ['Approve council (Recommended)', 'Skip and waive council'],
        );
        assert.equal(councilQ.kind, 'council');
        assert.equal(councilQ.skipChoice, 'Skip and waive council');
    } finally {
        await fs.rm(tmpRepo, { recursive: true, force: true });
    }
});

test('Studio connection validation, multi-scope snapshot reading, canonical targetFingerprint, and /api/connections endpoint work end-to-end', async () => {
    const tmpRepo = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-conn-e2e-'));
    let server = null;
    try {
        // 1. Canonical sha256:<64hex> fingerprint parity and secret redaction
        const fp = computeTargetFingerprint('azure-devops', 'ado-mcp', {
            organization: 'contoso',
            project: 'alpha',
        });
        assert.match(fp, /^sha256:[a-f0-9]{64}$/);

        const redactedParsed = parseConnectionsJson(
            JSON.stringify({
                schemaVersion: '1.0',
                scope: 'squad',
                bindings: [
                    {
                        bindingId: 'ado-secret-test',
                        provider: 'azure-devops',
                        serverId: 'ado-mcp',
                        target: {
                            organization: 'contoso',
                            project: 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc12345',
                        },
                    },
                ],
            }),
            'squad',
        );
        assert.equal(redactedParsed.configured, true);
        assert.match(redactedParsed.bindings[0].targetFingerprint, /^sha256:[a-f0-9]{64}$/);
        assert.notEqual(redactedParsed.bindings[0].targetFingerprint, fp);

        // 2. Write workspace, squad, and member scopes via canonical PowerShell validation
        const wsValidation = await validateAndWriteStudioConnections({
            repoRoot: tmpRepo,
            expectedScope: 'workspace',
            connections: {
                schemaVersion: '1.0',
                scope: 'workspace',
                bindings: [
                    {
                        bindingId: 'ws-github-work',
                        provider: 'github',
                        serverId: 'github-mcp',
                        target: {
                            host: 'github.com',
                            account: 'contoso',
                            repository: 'platform',
                            purpose: 'work',
                        },
                        authRef: 'gh-ws-ref',
                        allowedRoles: ['*'],
                        allowedOperations: ['read'],
                        isolationMode: 'strict',
                    },
                ],
            },
        });
        assert.equal(wsValidation.status, 'written');

        const squadValidation = await validateAndWriteStudioConnections(
            tmpRepo,
            {
                schemaVersion: '1.0',
                scope: 'squad',
                bindings: [
                    {
                        bindingId: 'squad-ado-alpha',
                        provider: 'azure-devops',
                        serverId: 'ado-mcp',
                        target: {
                            organization: 'contoso',
                            project: 'alpha',
                        },
                        authRef: 'ado-squad-ref',
                        allowedRoles: ['ado-backlog-executor'],
                        allowedOperations: ['read', 'write'],
                        isolationMode: 'strict',
                    },
                ],
            },
            { expectedScope: 'squad' },
        );
        assert.equal(squadValidation.status, 'written');
        assert.equal(squadValidation.bindings[0].targetFingerprint, fp);

        const memberValidation = await validateAndWriteStudioConnections({
            repoRoot: tmpRepo,
            memberName: 'team-alpha',
            expectedScope: 'member',
            connections: {
                schemaVersion: '1.0',
                scope: 'member',
                bindings: [
                    {
                        bindingId: 'member-jira-alpha',
                        provider: 'jira',
                        serverId: 'jira-mcp',
                        target: {
                            site: 'contoso.atlassian.net',
                            projectKey: 'ALPHA',
                        },
                        authRef: 'jira-member-ref',
                        allowedRoles: ['jira-backlog-executor'],
                        allowedOperations: ['read', 'write'],
                        isolationMode: 'strict',
                    },
                ],
            },
        });
        assert.equal(memberValidation.status, 'written');

        // 3. Reject secret-bearing or schema-invalid payloads via canonical PowerShell contract
        const secretRejected = await validateAndWriteStudioConnections({
            repoRoot: tmpRepo,
            expectedScope: 'squad',
            connections: {
                schemaVersion: '1.0',
                scope: 'squad',
                bindings: [
                    {
                        bindingId: 'bad-secret-binding',
                        provider: 'github',
                        serverId: 'github-mcp',
                        target: {
                            host: 'github.com',
                            account: 'contoso',
                            repository: 'platform',
                            purpose: 'work',
                        },
                        authRef: 'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ123456',
                        allowedRoles: ['*'],
                        allowedOperations: ['read'],
                        isolationMode: 'strict',
                    },
                ],
            },
        });
        assert.equal(secretRejected.status, 'blocked');
        assert.equal(secretRejected.reasonCode, 'connection-binding-secret-rejected');

        // 4. Verify readLiveWorkspaceSnapshot aggregates workspace, squad, and member scopes
        const liveSnap = await readLiveWorkspaceSnapshot(tmpRepo);
        assert.equal(liveSnap.connections.configured, true);
        assert.deepEqual(liveSnap.connections.scopesConfigured, ['member', 'squad', 'workspace']);
        assert.equal(liveSnap.connections.bindings.length, 3);
        const squadBound = liveSnap.connections.bindings.find((b) => b.bindingId === 'squad-ado-alpha');
        assert.equal(squadBound?.targetFingerprint, fp);
        assert.equal(squadBound?.sourcePath, '.copilot-tracking/squad/connections.json');
        const wsBound = liveSnap.connections.bindings.find((b) => b.bindingId === 'ws-github-work');
        assert.equal(wsBound?.sourcePath, '.copilot-tracking/squad/workspace-connections.json');
        const memBound = liveSnap.connections.bindings.find((b) => b.bindingId === 'member-jira-alpha');
        assert.equal(memBound?.memberName, 'team-alpha');
        assert.equal(memBound?.sourcePath, '.copilot-tracking/squad/members/team-alpha/connections.json');

        // 5. Verify createStudioServer exposes connections in /api/state and validates via POST /api/connections
        const store = createStudioStore(path.join(tmpRepo, '.studio-store'));
        await store.saveSessionState('sess-conn', { mode: 'live', activeTab: 'progress' });
        const bridge = createSessionBridge({
            getSession: () => null,
            onStateChanged: () => {},
            log: () => {},
        });
        server = await createStudioServer({
            instanceId: 'studio-conn-test',
            getSessionKey: () => 'sess-conn',
            getRepoRoot: () => tmpRepo,
            store,
            bridge,
        });

        const htmlRes = await fetch(server.url);
        const html = await htmlRes.text();
        const token = html.match(/data-csrf-token="([^"]+)"/)?.[1] ?? '';
        assert.ok(token.length >= 32);

        const stateRes = await fetch(`${server.url}api/state`);
        const stateJson = await stateRes.json();
        assert.equal(stateJson.connections?.configured, true);
        assert.equal(stateJson.connections?.bindings?.length, 3);

        const validPostBinding = {
            bindingId: 'squad-ado-alpha',
            provider: 'azure-devops',
            serverId: 'ado-mcp',
            target: {
                organization: 'contoso',
                project: 'alpha',
            },
            authRef: 'ado-squad-ref',
            allowedRoles: ['ado-backlog-executor'],
            allowedOperations: ['read', 'write'],
            isolationMode: 'strict',
        };
        const validPostRes = await fetch(`${server.url}api/connections`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Studio-Token': token,
            },
            body: JSON.stringify({
                expectedScope: 'squad',
                connections: {
                    schemaVersion: '1.0',
                    scope: 'squad',
                    bindings: [validPostBinding],
                },
            }),
        });
        assert.equal(validPostRes.status, 200);
        const validPostJson = await validPostRes.json();
        assert.equal(validPostJson.validation.status, 'written');

        const protectedPath = path.join(tmpRepo, '.copilot-tracking', 'squad', 'team.md');
        await fs.writeFile(protectedPath, '# Protected team roster\n', 'utf8');
        const protectedPostRes = await fetch(`${server.url}api/connections`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Studio-Token': token,
            },
            body: JSON.stringify({
                expectedScope: 'squad',
                destinationPath: '.copilot-tracking/squad/team.md',
                connections: {
                    schemaVersion: '1.0',
                    scope: 'squad',
                    bindings: [validPostBinding],
                },
            }),
        });
        assert.equal(protectedPostRes.status, 400);
        const protectedPostJson = await protectedPostRes.json();
        assert.equal(
            protectedPostJson.validation.reasonCode,
            'connection-binding-invalid-destination',
        );
        assert.equal(await fs.readFile(protectedPath, 'utf8'), '# Protected team roster\n');

        const memberNegativeRes = await fetch(`${server.url}api/connections`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Studio-Token': token,
            },
            body: JSON.stringify({
                expectedScope: 'member',
                connections: {
                    schemaVersion: '1.0',
                    scope: 'member',
                    bindings: [],
                },
            }),
        });
        assert.equal(memberNegativeRes.status, 400);
        const memberNegativeJson = await memberNegativeRes.json();
        assert.equal(memberNegativeJson.validation.reasonCode, 'connection-binding-invalid-schema');

        const badPostRes = await fetch(`${server.url}api/connections`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Studio-Token': token,
            },
            body: JSON.stringify({
                expectedScope: 'squad',
                connections: {
                    schemaVersion: '1.0',
                    scope: 'workspace',
                    bindings: [],
                },
            }),
        });
        assert.equal(badPostRes.status, 400);
        const badPostJson = await badPostRes.json();
        assert.equal(badPostJson.validation.reasonCode, 'connection-binding-invalid-schema');
    } finally {
        if (server) await server.close();
        await fs.rm(tmpRepo, { recursive: true, force: true });
    }
});

test('Studio projects malformed member inventories as invalid and blocks lower-scope effective bindings', async () => {
    const tmpRepo = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-conn-invalid-'));
    try {
        const squadRoot = path.join(tmpRepo, '.copilot-tracking', 'squad');
        const memberRoot = path.join(squadRoot, 'members', 'broken-member');
        await fs.mkdir(memberRoot, { recursive: true });
        await fs.writeFile(
            path.join(squadRoot, 'connections.json'),
            JSON.stringify({
                schemaVersion: '1.0',
                scope: 'squad',
                bindings: [
                    {
                        bindingId: 'lower-squad-binding',
                        provider: 'github',
                        serverId: 'github-mcp',
                        target: {
                            host: 'github.com',
                            account: 'contoso',
                            repository: 'platform',
                            purpose: 'work',
                        },
                        authRef: 'env:GH_LOWER',
                        allowedRoles: ['*'],
                        allowedOperations: ['read'],
                        isolationMode: 'strict',
                    },
                ],
            }),
            'utf8',
        );
        await fs.writeFile(
            path.join(memberRoot, 'connections.json'),
            '{"schemaVersion":"1.0","scope":"member","bindings":oops}',
            'utf8',
        );

        const malformed = parseConnectionsJson(
            '{"schemaVersion":"1.0","scope":"member","bindings":{}}',
            'member',
            {
                memberName: 'broken-member',
                sourcePath: '.copilot-tracking/squad/members/broken-member/connections.json',
            },
        );
        assert.equal(malformed.present, true);
        assert.equal(malformed.valid, false);
        assert.equal(malformed.status, 'invalid');
        assert.equal(malformed.reasonCode, 'connection-binding-invalid-shape');

        const snapshot = await readLiveWorkspaceSnapshot(tmpRepo);
        assert.equal(snapshot.connections.blockedByInvalid, true);
        assert.equal(snapshot.connections.configured, false);
        assert.equal(snapshot.connections.effectiveScope, null);
        assert.deepEqual(snapshot.connections.bindings, []);
        const lowerSquadState = snapshot.connections.inventories.find(
            (entry) => entry.sourcePath === '.copilot-tracking/squad/connections.json',
        );
        assert.ok(lowerSquadState);
        assert.equal(lowerSquadState.valid, true);
        assert.equal(lowerSquadState.bindings.length, 1);
        assert.equal(lowerSquadState.bindings[0].scope, 'squad');
        assert.equal(snapshot.connections.invalidScopes.length, 1);
        assert.equal(snapshot.connections.invalidScopes[0].scope, 'member');
        assert.equal(
            snapshot.connections.invalidScopes[0].sourcePath,
            '.copilot-tracking/squad/members/broken-member/connections.json',
        );
        const memberState = snapshot.connections.inventories.find(
            (entry) => entry.memberName === 'broken-member',
        );
        assert.ok(memberState);
        assert.equal(memberState.present, true);
        assert.equal(memberState.valid, false);
        assert.equal(memberState.reasonCode, 'connection-binding-malformed-json');
        assert.doesNotMatch(JSON.stringify(memberState), /bindings\":oops/);
    } finally {
        await fs.rm(tmpRepo, { recursive: true, force: true });
    }
});

test('Studio connection publication rolls back every binding when one document is rejected', async () => {
    const tmpRepo = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-conn-atomic-'));
    try {
        const squadRoot = path.join(tmpRepo, '.copilot-tracking', 'squad');
        await fs.mkdir(squadRoot, { recursive: true });
        const teamPath = path.join(squadRoot, 'team.md');
        await fs.writeFile(teamPath, '# Existing Squad\n', 'utf8');
        const validSquad = {
            schemaVersion: '1.0',
            scope: 'squad',
            bindings: [
                {
                    bindingId: 'studio-valid',
                    provider: 'github',
                    serverId: 'github-mcp',
                    target: {
                        host: 'github.com',
                        account: 'contoso',
                        repository: 'platform',
                        purpose: 'work',
                    },
                    authRef: 'env:GH_STUDIO',
                    allowedRoles: ['*'],
                    allowedOperations: ['read'],
                    isolationMode: 'strict',
                },
            ],
        };
        const invalidWorkspace = {
            schemaVersion: '1.0',
            scope: 'workspace',
            bindings: [
                {
                    ...validSquad.bindings[0],
                    bindingId: 'studio-invalid',
                    authRef: 'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ123456',
                },
            ],
        };

        const result = await ensurePredefinedSquadInitialized({
            repoRoot: tmpRepo,
            profile: 'default',
            connections: [validSquad, invalidWorkspace],
            modelRouting: 'ranked',
            mode: 'autopilot',
        });
        assert.equal(result.reason, 'invalid-connections');
        assert.equal(await fs.readFile(teamPath, 'utf8'), '# Existing Squad\n');
        await assert.rejects(fs.access(path.join(squadRoot, 'connections.json')));
        await assert.rejects(fs.access(path.join(squadRoot, 'workspace-connections.json')));
    } finally {
        await fs.rm(tmpRepo, { recursive: true, force: true });
    }
});
