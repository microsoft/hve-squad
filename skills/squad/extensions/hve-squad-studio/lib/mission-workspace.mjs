// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Read-only projection of squad state, decisions, histories and artifacts for Mission Control.
// Every status comes from recorded evidence; anything not recorded stays "not-recorded".

import { createHash } from 'node:crypto';
import path from 'node:path';

import {
    bulletField,
    canonicalVerdict,
    headingSlug,
    movedPaths,
    parsePrefixMappings,
    parseTables,
    splitSections,
    stripMarkdown,
    tableRecords,
    TIMESTAMP_PATTERN,
    truncate,
} from './markdown.mjs';
import { currentAgent } from './retired-agents.mjs';
import {
    CORE_REVIEW_ROOT,
    listConfinedDir,
    readConfinedJson,
    readConfinedText,
    SQUAD_BASE,
    statConfined,
    walkConfinedFiles,
} from './workspace-files.mjs';

const MEMBER_NAME = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
// Watch Mode event members: issue-<N>, pr-<N>, dispatch-<runId>, sweep-<date>, push-[<branch>-]<sha7>.
const WATCH_MEMBER = /^(?:(?:issue|pr|dispatch)-\d+|sweep-\d{4}-\d{2}-\d{2}|push-(?:[a-z0-9-]+-)?[0-9a-f]{7})$/;

export const STAGES = Object.freeze([
    { id: 'discovery', label: 'Discovery' },
    { id: 'intake', label: 'Intake' },
    { id: 'research', label: 'Research' },
    { id: 'plan', label: 'Plan' },
    { id: 'council', label: 'Council' },
    { id: 'implement', label: 'Implement' },
    { id: 'review', label: 'Review' },
    { id: 'outcome', label: 'Outcome' },
]);

const ROLE_STAGE = Object.freeze({
    designer: 'discovery',
    experimenter: 'discovery',
    'intake-validator': 'intake',
    researcher: 'research',
    analyst: 'plan',
    lead: 'plan',
    'product-owner': 'plan',
    developer: 'implement',
    'iac-author': 'implement',
    'prompt-engineer': 'implement',
    'technical-writer': 'implement',
    modernizer: 'implement',
    'data-scientist': 'implement',
    'backlog-executor': 'implement',
    deployer: 'implement',
    'release-engineer': 'implement',
    'pp-connector': 'implement',
    'm365-agent-integrator': 'implement',
    'asbuilt-author': 'implement',
    tester: 'review',
    'qa-engineer': 'review',
    'fact-checker': 'review',
});

const AGENT_STAGE = Object.freeze({
    'Squad Researcher': 'research',
    'Squad Lead': 'plan',
    'Squad Implementor': 'implement',
    'Squad Reviewer': 'review',
    'PRD Quality Reviewer': 'intake',
    'BRD Quality Reviewer': 'intake',
    'Squad Intake Validator': 'intake',
});

const COUNCIL_ROLES = new Set([
    'architect', 'security', 'cost-manager', 'rai', 'privacy', 'accessibility', 'performance',
    'risk-manager', 'supply-chain', 'vuln-manager', 'observability', 'azure-architect', 'challenger',
]);

export function stageForRole(roleId, agentName) {
    if (roleId && ROLE_STAGE[roleId]) return ROLE_STAGE[roleId];
    if (roleId && COUNCIL_ROLES.has(roleId)) return 'council';
    return AGENT_STAGE[agentName] ?? null;
}

function toInt(value) {
    const n = Number.parseInt(String(value ?? ''), 10);
    return Number.isFinite(n) ? n : null;
}

function matchOne(value, allowed) {
    const clean = stripMarkdown(value);
    return allowed.find((item) => clean.toLowerCase().startsWith(item.toLowerCase())) ?? null;
}

function splitItems(value, separator = /\.;\s*|;\s+(?=[A-Z(])/) {
    const text = stripMarkdown(value);
    if (!text || /^none$/i.test(text)) return [];
    return text.split(separator).map((item) => item.trim()).filter(Boolean).slice(0, 60);
}

export function parseFederationMarkdown(markdown) {
    if (!markdown) return [];
    const section = splitSections(markdown, 2).find((item) => /^sub-squads\b/i.test(item.heading));
    const table = parseTables(section?.body ?? markdown).find((item) => item.header.some((h) => /sub-squad/i.test(h)));
    return tableRecords(table)
        .map((row) => ({
            name: stripMarkdown(row['sub-squad']),
            profile: stripMarkdown(row.profile),
            kind: stripMarkdown(row.kind),
            location: stripMarkdown(row.location),
            owner: stripMarkdown(row.owner),
            description: truncate(stripMarkdown(row.description), 160),
        }))
        .filter((member) => MEMBER_NAME.test(member.name));
}

export async function listSquadRoots(repoRoot) {
    const federationText = await readConfinedText(repoRoot, `${SQUAD_BASE}/federation.md`);
    const federation = parseFederationMarkdown(federationText);
    const roots = [];
    const baseState = await readConfinedJson(repoRoot, `${SQUAD_BASE}/state.json`);
    const baseTeam = await statConfined(repoRoot, `${SQUAD_BASE}/team.md`);
    if (baseState || baseTeam || federationText) {
        roots.push({
            id: 'root',
            name: federationText ? 'Federation root' : 'Default squad',
            kind: federationText ? 'federation' : 'default',
            path: SQUAD_BASE,
            registered: Boolean(federationText),
            updated: typeof baseState?.updated === 'string' ? baseState.updated : null,
        });
    }
    for (const entry of await listConfinedDir(repoRoot, `${SQUAD_BASE}/members`)) {
        if (!entry.isDirectory() || !MEMBER_NAME.test(entry.name)) continue;
        const memberPath = `${SQUAD_BASE}/members/${entry.name}`;
        const state = await readConfinedJson(repoRoot, `${memberPath}/state.json`);
        const present = state
            || await statConfined(repoRoot, `${memberPath}/team.md`)
            || await statConfined(repoRoot, `${memberPath}/history`);
        if (!present) continue;
        const registered = federation.find((member) => member.name === entry.name);
        roots.push({
            id: `member:${entry.name}`,
            name: entry.name,
            kind: WATCH_MEMBER.test(entry.name) || state?.trigger ? 'watch' : 'member',
            path: memberPath,
            registered: Boolean(registered),
            profile: registered?.profile ?? null,
            updated: typeof state?.updated === 'string' ? state.updated : null,
        });
    }
    return { roots, federation };
}

export function pickDefaultRoot(roots) {
    const base = roots.find((root) => root.id === 'root' && root.updated);
    if (base) return base;
    const recent = roots.filter((root) => root.updated).sort((a, b) => b.updated.localeCompare(a.updated));
    return recent[0] ?? roots[0] ?? null;
}

export function parseRoster(teamMarkdown) {
    const table = parseTables(teamMarkdown).find((item) => {
        const header = item.header.map((cell) => stripMarkdown(cell).toLowerCase());
        return header.includes('role') && header.some((cell) => cell.startsWith('agent'));
    });
    return tableRecords(table)
        .map((row) => ({
            role: stripMarkdown(row.role),
            member: stripMarkdown(row['member name']),
            agent: stripMarkdown(row['agent name (primary)'] ?? row['agent name'] ?? row.agent),
            alternates: splitItems(row['alternate agents'], /,\s*/).filter((item) => item !== '—'),
            cue: truncate(stripMarkdown(row['selection cue']), 220),
            tier: stripMarkdown(row['model tier']),
            model: stripMarkdown(row.model),
            deliverableRoot: stripMarkdown(row['deliverable root']),
        }))
        .filter((row) => row.role && !/^-+$/.test(row.role))
        .map((row) => ({
            ...row,
            current: [...new Set([row.agent, ...row.alternates].map((name) => currentAgent(name, row.role)))]
                .filter((name) => name && name !== row.agent && !row.alternates.includes(name)),
        }));
}

/**
 * Exact roster names win, and the row an agent leads beats a row that lists it as an alternate (as the
 * Squad writers pick it). Replacements cover pre-charter rosters and pre-upgrade history.
 */
export function findRosterRow(roster, agent) {
    return roster.find((row) => row.agent === agent)
        ?? roster.find((row) => row.alternates.includes(agent))
        ?? roster.find((row) => row.current?.includes(agent))
        ?? roster.find((row) => row.agent === currentAgent(agent, row.role))
        ?? roster.find((row) => row.alternates.includes(currentAgent(agent, row.role)))
        ?? null;
}

export function parseTeamHeader(teamMarkdown) {
    const text = String(teamMarkdown ?? '');
    const profile = text.match(/^\s*(?:[*-]\s*)?(?:\*\*)?Profile(?:\*\*)?\s*:\s*`?([a-z0-9-]+)/im)?.[1] ?? null;
    const packsLine = text.match(/^\s*(?:[*-]\s*)?(?:\*\*)?Packs(?:\*\*)?\s*:\s*(.+)$/im)?.[1] ?? '';
    const packs = packsLine.split(/[,+]/).map((item) => stripMarkdown(item).toLowerCase()).filter((item) => /^[a-z0-9-]+$/.test(item) && item !== 'none');
    const routing = text.match(/^Model routing:\s*(\w+)/im)?.[1] ?? null;
    return { profile, packs, routing };
}

function parseCouncil(body) {
    const lensSection = splitSections(body, 3).find((item) => /findings by role/i.test(item.heading));
    const lenses = tableRecords(parseTables(lensSection?.body ?? '')[0]).map((row) => ({
        role: stripMarkdown(row.role),
        verdict: matchOne(row.verdict, ['Approve', 'Conditional', 'Concern', 'Block']),
        risk: stripMarkdown(row.risk).replace(/^Risk:\s*/i, '') || null,
        blocking: splitItems(row['blocking issues']),
        conditions: splitItems(row.conditions),
    }));
    const notProposed = splitItems(bulletField(body, 'Council Members Not Proposed'), /;\s+(?=[a-z-]+\s+—)/)
        .map((item) => {
            const [role, ...reason] = item.split('—');
            return { role: role.trim(), reason: truncate(reason.join('—'), 240) };
        });
    return {
        verdict: matchOne(bulletField(body, 'Verdict'), ['Go-With-Conditions', 'Stop', 'Go']),
        dispatched: splitItems(bulletField(body, 'Council Members Dispatched'), /,\s*/),
        notProposed,
        lenses,
        conditions: lenses.flatMap((lens) => lens.conditions.map((text) => ({ role: lens.role, text }))),
        outstanding: toInt(body.match(/Conditions Outstanding:\s*(\d+)/i)?.[1]),
        permits: truncate(bulletField(body, 'Permits Implementation Dispatch'), 80),
        proposal: truncate(bulletField(body, 'Proposal Ref'), 200),
    };
}

function firstProseLine(body) {
    return String(body ?? '')
        .split('\n')
        .map((line) => line.replace(/^[*>-]\s*/, '').trim())
        .find((line) => line.length > 12 && !/^(---|```|\||#|Turn:|Rationale:)/.test(line)) ?? '';
}

export function parseDecisions(markdown) {
    return splitSections(markdown, 2).map(({ heading, body }, index) => {
        const timestamp = heading.match(TIMESTAMP_PATTERN)?.[0] ?? null;
        const entry = {
            index,
            kind: 'decision',
            heading,
            anchor: headingSlug(heading),
            timestamp,
            turn: toInt(bulletField(body, 'Turn')),
            topic: timestamp ? truncate(heading.slice(heading.indexOf(timestamp) + timestamp.length), 160) : '',
            title: truncate(heading.replace(TIMESTAMP_PATTERN, ''), 160),
        };
        if (/^Intake Readiness Verdict\b/i.test(heading)) {
            const table = parseTables(body).find((item) => item.header.some((h) => /dimension/i.test(h)));
            const gap = (value) => {
                const text = stripMarkdown(value);
                return /^(?:none|n\/a|-|—)?\.?$/i.test(text) ? '' : truncate(text, 200);
            };
            return {
                ...entry,
                kind: 'intake',
                verdict: matchOne(bulletField(body, 'Verdict'), ['Ready-With-Gaps', 'Not-Ready', 'Ready']),
                inputs: truncate(bulletField(body, 'Inputs Reviewed'), 240),
                dimensions: tableRecords(table).map((row) => ({
                    name: stripMarkdown(row.dimension),
                    result: stripMarkdown(row.result),
                    blocking: gap(row['blocking gaps']),
                    other: gap(row['non-blocking gaps']),
                })),
            };
        }
        if (/^Discovery Verdict\b/i.test(heading)) {
            return { ...entry, kind: 'discovery', depth: bulletField(body, 'Depth'), optIn: bulletField(body, 'Opt-In'), handoff: truncate(bulletField(body, 'Handoff'), 80) };
        }
        if (/^Council Verdict\b/i.test(heading)) return { ...entry, kind: 'council', ...parseCouncil(body) };
        if (/^Council Waiver\b/i.test(heading)) return { ...entry, kind: 'waiver', verdict: 'Waived' };
        if (/^Cost Preflight\b/i.test(heading)) {
            return {
                ...entry,
                kind: 'cost',
                decision: bulletField(body, 'Decision'),
                ceiling: bulletField(body, 'Ceiling USD'),
                remaining: bulletField(body, 'Remaining USD'),
                reason: truncate(bulletField(body, 'Reason'), 200),
            };
        }
        if (/^Model Routing Refresh\b/i.test(heading)) return { ...entry, kind: 'routing' };
        if (/^Initialization\b/i.test(heading)) return { ...entry, kind: 'init' };
        return { ...entry, summary: truncate(bulletField(body, 'Rationale') || firstProseLine(body), 260) };
    });
}

export function parseHistory(markdown, agent) {
    return splitSections(markdown, 3).map(({ heading, body }, index) => {
        const timestamp = heading.match(TIMESTAMP_PATTERN)?.[0] ?? null;
        const raw = bulletField(body, 'Deliverable');
        const backticked = [...raw.matchAll(/`([^`]+)`/g)].map((match) => match[1]);
        const deliverables = (backticked.length ? backticked : [raw.split(' (')[0]])
            .map((item) => item.trim().replace(/\\/g, '/'))
            // Coordinator entries write phrases such as "federation state", which are not files.
            .filter((item) => /[/.]/.test(item) && !/^(n\/?a|none)$/i.test(item))
            .slice(0, 8);
        let consumption = null;
        const block = body.match(/^####\s+Consumption[^\n]*\n+```json\n([\s\S]*?)\n```/m);
        if (block) {
            try {
                consumption = JSON.parse(block[1]);
            } catch {
                consumption = null;
            }
        }
        const identity = (label) => body.match(new RegExp(`^[*-]\\s+\\*\\*${label}\\*\\*\\s+—\\s+(.+)$`, 'm'))?.[1]?.trim() ?? null;
        return {
            agent,
            index,
            timestamp,
            title: truncate(heading.replace(TIMESTAMP_PATTERN, ''), 120),
            anchor: headingSlug(heading),
            turn: toInt(bulletField(body, 'Turn')),
            deliverables,
            outcome: truncate(bulletField(body, 'Outcome'), 400),
            orchestration: /^####\s+Consumption\s+—\s+Orchestration/m.test(body),
            consumption,
            requestedModel: identity('Requested model'),
            effectiveModel: identity('Effective model'),
            observedModel: identity('Observed model'),
            routeRationale: identity('Route rationale') ? truncate(identity('Route rationale'), 200) : null,
        };
    });
}

export async function readRootHistory(repoRoot, rootPath) {
    const entries = [];
    for (const item of await listConfinedDir(repoRoot, `${rootPath}/history`)) {
        if (!item.isFile() || !item.name.endsWith('.md') || /^(autopilot-run|autonomous-loop)-/.test(item.name)) continue;
        const relative = `${rootPath}/history/${item.name}`;
        const text = await readConfinedText(repoRoot, relative);
        if (text) entries.push(...parseHistory(text, item.name.slice(0, -3)).map((entry) => ({ ...entry, path: relative })));
    }
    return entries.sort((a, b) => (a.turn ?? 0) - (b.turn ?? 0) || String(a.timestamp).localeCompare(String(b.timestamp)));
}

export async function readRunOutcome(repoRoot, rootPath) {
    let latest = null;
    for (const item of await listConfinedDir(repoRoot, `${rootPath}/history`)) {
        if (!item.isFile() || !/^(autopilot-run|autonomous-loop)-.*\.md$/.test(item.name)) continue;
        const relative = `${rootPath}/history/${item.name}`;
        const text = await readConfinedText(repoRoot, relative);
        const outcome = [...String(text ?? '').matchAll(/^[*-]\s*Outcome:\s*(.+)$/gm)].at(-1)?.[1]?.trim();
        if (!outcome) continue;
        const stamp = [...text.matchAll(new RegExp(TIMESTAMP_PATTERN, 'g'))].map((match) => match[0]).sort().at(-1) ?? '';
        if (!latest || stamp > latest.timestamp) latest = { path: relative, outcome: truncate(outcome, 200), timestamp: stamp };
    }
    return latest;
}

/** Promotion moves records but never rewrites the append-only history that names their old paths. */
export async function readPromotionMappings(repoRoot, rootPath) {
    const text = await readConfinedText(repoRoot, `${SQUAD_BASE}/decisions.md`);
    return parsePrefixMappings(text).filter(({ to }) => to.startsWith(`${rootPath}/`));
}

/** Deliverables are recorded relative to the repository or to the squad root. */
export async function resolveDeliverable(repoRoot, rootPath, deliverable, mappings = []) {
    for (const candidate of [deliverable, `${rootPath}/${deliverable}`, ...movedPaths(deliverable, mappings)]) {
        const entry = await statConfined(repoRoot, candidate);
        if (entry?.stat.isFile()) return entry.relativePath;
    }
    return null;
}

const COMPLETE = 'complete';

export function buildStageRail({ decisions, history, roleFor, runOutcome, reviewVerdict, activeRoles = [], busy = false, rootPath }) {
    const latest = (...kinds) => [...decisions].reverse().find((item) => kinds.includes(item.kind)) ?? null;
    const byStage = new Map(STAGES.map((stage) => [stage.id, []]));
    for (const entry of history) {
        if (entry.orchestration) continue;
        const stage = stageForRole(roleFor(entry.agent), entry.agent);
        if (stage) byStage.get(stage).push(entry);
    }
    const activeStages = new Set(activeRoles.map((name) => stageForRole(roleFor(name) ?? name, name)).filter(Boolean));
    const decisionEvidence = (item) => ({ label: item.title, path: `${rootPath}/decisions.md`, anchor: item.anchor });
    const historyEvidence = (stage) => byStage.get(stage).slice(-3).reverse().map((entry) => ({
        label: `${entry.agent}${entry.turn ? ` · turn ${entry.turn}` : ''}`,
        path: entry.artifacts?.find((artifact) => artifact.exists)?.path ?? entry.path,
        missing: entry.artifacts?.length > 0 && !entry.artifacts.some((artifact) => artifact.exists),
    }));
    const fromHistory = (stage) => {
        const entry = byStage.get(stage).at(-1);
        if (!entry) return { status: 'not-recorded', detail: 'No dispatch recorded.', evidence: [] };
        const missing = entry.artifacts?.length > 0 && !entry.artifacts.some((artifact) => artifact.exists);
        return {
            status: missing ? 'attention' : COMPLETE,
            detail: missing ? 'Recorded, but the artifact is missing.' : entry.outcome || entry.title,
            evidence: historyEvidence(stage),
        };
    };

    const lastTurn = (stage) => Math.max(0, ...byStage.get(stage).map((entry) => entry.turn ?? 0));

    const rail = STAGES.map(({ id, label }) => {
        let result = fromHistory(id);
        if (id === 'discovery') {
            const verdict = latest('discovery');
            if (!verdict) {
                // A designer or experimenter dispatch alone is not a discovery gate.
                result = { status: 'not-recorded', detail: 'No Discovery verdict recorded.', evidence: result.evidence };
            } else if (/skip/i.test(verdict.depth) || /declined/i.test(verdict.optIn)) {
                result = { status: 'skipped', detail: 'Discovery skipped by choice.', evidence: [decisionEvidence(verdict)] };
            } else if (/^abandoned\b/i.test(verdict.handoff)) {
                result = { status: 'attention', detail: 'Discovery was abandoned before completion.', evidence: [decisionEvidence(verdict)] };
            } else {
                result = { status: COMPLETE, detail: `Discovery ${verdict.depth || ''}`.trim(), evidence: [decisionEvidence(verdict)] };
            }
        } else if (id === 'intake') {
            const verdict = latest('intake');
            if (verdict?.verdict) {
                result = {
                    status: verdict.verdict === 'Not-Ready' ? 'blocked' : verdict.verdict === 'Ready' ? COMPLETE : 'conditions',
                    detail: verdict.verdict,
                    evidence: [decisionEvidence(verdict)],
                };
            } else if (result.status === COMPLETE) {
                result = { ...result, status: 'attention', detail: 'Intake ran, but no readiness verdict is recorded.' };
            }
        } else if (id === 'council') {
            const verdict = latest('council', 'waiver');
            if (verdict) {
                const status = verdict.kind === 'waiver' ? 'skipped'
                    : verdict.verdict === 'Stop' ? 'blocked'
                        : verdict.verdict === 'Go' ? COMPLETE
                            : verdict.verdict === 'Go-With-Conditions' ? 'conditions' : 'attention';
                const detail = verdict.kind === 'waiver' ? 'Council waived by the user.'
                    : `${verdict.verdict ?? 'Unrecognized verdict'}${verdict.outstanding ? ` · ${verdict.outstanding} condition(s) outstanding` : ''}`;
                result = { status, detail, evidence: [decisionEvidence(verdict)] };
            } else if (result.status === COMPLETE) {
                result = { ...result, status: 'attention', detail: 'Council lenses ran, but no verdict is recorded.' };
            }
        } else if (id === 'review' && byStage.get('review').length > 0 && result.status === COMPLETE) {
            if (lastTurn('implement') > lastTurn('review')) {
                result = { ...result, status: 'attention', detail: `Implementation changed at turn ${lastTurn('implement')}, after the latest review (turn ${lastTurn('review')}).` };
            } else {
                const status = reviewVerdict === 'Fail' ? 'blocked'
                    : reviewVerdict === 'Pass' ? COMPLETE
                        : reviewVerdict === 'Pass-With-Findings' ? 'conditions' : 'attention';
                result = { ...result, status, detail: reviewVerdict ? `Latest verdict: ${reviewVerdict}` : 'No single canonical verdict line in the latest review.' };
            }
        } else if (id === 'outcome') {
            if (runOutcome) {
                const awaiting = /awaiting final validation/i.test(runOutcome.outcome);
                const stopped = /^(escalated|stopped|incomplete)/i.test(runOutcome.outcome);
                result = {
                    status: awaiting ? 'attention' : stopped ? 'blocked' : COMPLETE,
                    detail: awaiting ? 'Completed — awaiting your final validation.' : runOutcome.outcome,
                    evidence: [{ label: 'Run summary', path: runOutcome.path }],
                };
            } else {
                result = { status: 'not-recorded', detail: 'No run summary recorded.', evidence: [] };
            }
        }
        const current = activeStages.has(id);
        if (current && busy && result.status !== 'blocked') result = { ...result, status: 'active' };
        return { id, label, ...result, current };
    });
    return rail;
}

export function buildNeedsYou({ overlay = {}, state, decisions = [], runOutcome, findings = [], rootPath }) {
    const items = [];
    const push = (item) => items.push(item);
    if (overlay.pendingQuestion) {
        push({ id: `question:${overlay.pendingQuestion.requestId}`, priority: 1, kind: 'question', title: 'HVE Squad is asking you a question', detail: truncate(overlay.pendingQuestion.question, 200), target: { view: 'question' } });
    }
    if (overlay.hostPermissionPending?.active) {
        push({ id: 'permission', priority: 1, kind: 'permission', title: 'A permission prompt is waiting in chat', detail: 'Approve or deny it in the main conversation.', target: { view: 'question' } });
    }
    for (const escalation of Array.isArray(state?.openEscalations) ? state.openEscalations : []) {
        push({ id: `escalation:${escalation}`, priority: 2, kind: 'escalation', title: 'Open escalation', detail: truncate(escalation, 200), target: { view: 'workflow', stage: 'outcome' } });
    }
    const lastGate = [...decisions].reverse().find((item) => item.kind === 'council' || item.kind === 'waiver');
    if (lastGate?.verdict === 'Stop') {
        push({ id: `stop:${lastGate.anchor}`, priority: 2, kind: 'council-stop', title: 'Latest Council verdict is Stop', detail: lastGate.topic || lastGate.title, target: { view: 'workflow', stage: 'council', path: `${rootPath}/decisions.md`, anchor: lastGate.anchor } });
    }
    const intake = [...decisions].reverse().find((item) => item.kind === 'intake');
    if (intake?.verdict === 'Not-Ready') {
        push({ id: `intake:${intake.anchor}`, priority: 2, kind: 'intake', title: 'Intake is Not-Ready', detail: intake.topic || intake.title, target: { view: 'workflow', stage: 'intake', path: `${rootPath}/decisions.md`, anchor: intake.anchor } });
    }
    const preflight = state?.currentRun?.costPreflight;
    if (preflight && ['over-ceiling', 'cannot-confirm'].includes(preflight.decision)) {
        push({ id: `cost:${preflight.roundId}`, priority: 2, kind: 'cost', title: `Cost Preflight: ${preflight.decision}`, detail: truncate(preflight.reason, 200), target: { view: 'telemetry' } });
    }
    if (runOutcome && /awaiting final validation/i.test(runOutcome.outcome)) {
        push({ id: `validate:${runOutcome.path}`, priority: 3, kind: 'validation', title: 'Final validation is yours', detail: 'The run finished and is waiting for human validation.', target: { view: 'workflow', stage: 'outcome', path: runOutcome.path } });
    }
    for (const finding of findings) {
        push({ id: `finding:${finding.reviewKey}:${finding.id}`, priority: finding.severity === 'Critical' ? 3 : 4, kind: 'finding', title: `${finding.severity} finding not yet seen`, detail: truncate(finding.label, 200), target: { view: 'review', reviewKey: finding.reviewKey, findingId: finding.id } });
    }
    return items.sort((a, b) => a.priority - b.priority || a.id.localeCompare(b.id));
}

function summarizeTrigger(trigger) {
    if (!trigger || typeof trigger !== 'object') return null;
    return Object.fromEntries(
        Object.entries(trigger)
            .filter(([, value]) => ['string', 'number', 'boolean'].includes(typeof value))
            .slice(0, 8)
            .map(([key, value]) => [key, truncate(value, 120)]),
    );
}

export async function buildMissionView(repoRoot, { rootId, busy = false } = {}) {
    const { roots, federation } = await listSquadRoots(repoRoot);
    const root = roots.find((item) => item.id === rootId) ?? pickDefaultRoot(roots);
    const repoName = path.basename(repoRoot);
    if (!root) {
        return {
            repoName, roots, federation, root: null, run: null, cost: null, stages: [],
            council: [], intake: null, discovery: null, costPreflights: [], decisions: [],
            roster: [], artifacts: [], watch: null, runOutcome: null, state: null, allDecisions: [],
        };
    }

    const [state, teamText, decisionsText, ledgerText] = await Promise.all([
        readConfinedJson(repoRoot, `${root.path}/state.json`),
        readConfinedText(repoRoot, `${root.path}/team.md`),
        readConfinedText(repoRoot, `${root.path}/decisions.md`),
        readConfinedText(repoRoot, `${root.path}/consumption.md`),
    ]);
    const roster = parseRoster(teamText);
    const roleFor = (agent) => findRosterRow(roster, agent)?.role ?? null;
    const decisions = parseDecisions(decisionsText);
    const history = await readRootHistory(repoRoot, root.path);
    const runOutcome = await readRunOutcome(repoRoot, root.path);
    const mappings = await readPromotionMappings(repoRoot, root.path);

    const resolved = new Map();
    for (const entry of history) {
        entry.artifacts = [];
        for (const deliverable of entry.deliverables) {
            if (!resolved.has(deliverable)) resolved.set(deliverable, await resolveDeliverable(repoRoot, root.path, deliverable, mappings));
            entry.artifacts.push({ path: resolved.get(deliverable) ?? deliverable, exists: Boolean(resolved.get(deliverable)) });
        }
    }

    const lastReview = [...history].reverse().find((entry) => !entry.orchestration && stageForRole(roleFor(entry.agent), entry.agent) === 'review');
    const reviewArtifact = lastReview?.artifacts.find((artifact) => artifact.exists && artifact.path.endsWith('.md'));
    const reviewVerdict = reviewArtifact ? canonicalVerdict(await readConfinedText(repoRoot, reviewArtifact.path)) : null;

    const activeRoles = Array.isArray(state?.activeRoles) ? state.activeRoles.map(String) : [];
    const stages = buildStageRail({ decisions, history, roleFor, runOutcome, reviewVerdict, activeRoles, busy, rootPath: root.path });

    const artifacts = [];
    const seen = new Set();
    for (const entry of [...history].reverse()) {
        if (entry.orchestration) continue;
        for (const artifact of entry.artifacts) {
            if (seen.has(artifact.path)) continue;
            seen.add(artifact.path);
            artifacts.push({
                ...artifact,
                agent: entry.agent,
                role: roleFor(entry.agent),
                stage: stageForRole(roleFor(entry.agent), entry.agent),
                turn: entry.turn,
            });
        }
    }

    const lastByAgent = new Map();
    for (const entry of history) if (!entry.orchestration) lastByAgent.set(entry.agent, entry);
    const header = parseTeamHeader(teamText);
    const preflight = state?.currentRun?.costPreflight ?? null;

    let watch = null;
    if (root.kind === 'watch' || state?.trigger) {
        const audit = [];
        for (const candidate of [`${SQUAD_BASE}/watch-audit/${root.name}/AUDIT.md`, `${SQUAD_BASE}/watch-audit/${root.name}/watch-publication.json`, `${root.path}/watch-publication.json`]) {
            if (await statConfined(repoRoot, candidate)) audit.push(candidate);
        }
        watch = { member: root.name, trigger: summarizeTrigger(state?.trigger), audit };
    }

    return {
        repoName,
        roots,
        federation,
        root,
        run: {
            runId: ledgerText?.match(/^# Squad Consumption Ledger \(Run: ([^)\r\n]+)\)/m)?.[1] ?? null,
            turn: state?.turn ?? null,
            mode: state?.mode ?? null,
            updated: state?.updated ?? null,
            activeRoles,
            profile: header.profile,
            packs: header.packs,
            routing: header.routing,
            sessionModel: state?.currentRun?.sessionModel ?? null,
        },
        cost: state?.currentRun
            ? { estCostUsd: state.currentRun.estCostUsd ?? null, estCreditsTotal: state.currentRun.estCreditsTotal ?? null, preflight }
            : null,
        stages,
        council: decisions.filter((item) => item.kind === 'council' || item.kind === 'waiver').slice(-6).reverse(),
        intake: [...decisions].reverse().find((item) => item.kind === 'intake') ?? null,
        discovery: [...decisions].reverse().find((item) => item.kind === 'discovery') ?? null,
        costPreflights: decisions.filter((item) => item.kind === 'cost').slice(-4).reverse(),
        decisions: decisions.filter((item) => item.kind === 'decision').slice(-15).reverse(),
        roster: roster.map(({ current, ...row }) => {
            const names = new Set([row.agent, ...row.alternates, ...current]);
            const last = [...lastByAgent].filter(([agent]) => names.has(agent) || names.has(currentAgent(agent, row.role)))
                .map(([, entry]) => entry)
                .sort((a, b) => (b.turn ?? 0) - (a.turn ?? 0))[0];
            return { ...row, lastTurn: last?.turn ?? null, lastOutcome: last ? truncate(last.outcome, 160) : null };
        }),
        artifacts: artifacts.slice(0, 80),
        watch,
        runOutcome,
        state,
        allDecisions: decisions,
    };
}

/** Cheap change detector so the canvas only re-reads when records actually change. */
export async function fingerprintRoot(repoRoot, rootId) {
    const { roots } = await listSquadRoots(repoRoot);
    const root = roots.find((item) => item.id === rootId) ?? pickDefaultRoot(roots);
    const paths = [`${SQUAD_BASE}/federation.md`, ...roots.map((item) => `${item.path}/state.json`)];
    if (root) {
        for (const file of ['team.md', 'decisions.md', 'consumption.md', 'consumption-sessions.json']) paths.push(`${root.path}/${file}`);
        paths.push(...await walkConfinedFiles(repoRoot, `${root.path}/history`, { maxDepth: 1 }));
        paths.push(...await walkConfinedFiles(repoRoot, `${root.path}/reviews`, { maxDepth: 3 }));
    }
    paths.push(...await walkConfinedFiles(repoRoot, CORE_REVIEW_ROOT, { maxDepth: 3, filter: (name) => name === 'review-state.json' }));
    const hash = createHash('sha256');
    for (const relative of paths) {
        const entry = await statConfined(repoRoot, relative);
        hash.update(`${relative}|${entry ? `${entry.stat.size}|${entry.stat.mtimeMs}` : '-'}\n`);
    }
    return hash.digest('hex').slice(0, 16);
}
