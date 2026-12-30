// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Closed catalog of native HVE Squad entry points. Studio only composes a visible request for the
// owning agent; the agent keeps every gate, approval, trust prompt and write.

import { PACK_CARDS, sanitizeUserText } from './catalog.mjs';

export const PROFILES = Object.freeze([
    ['default', 'Everyday delivery'],
    ['full', 'Every specialist discipline'],
    ['security', 'Security, privacy and responsible AI'],
    ['design', 'Design and prototyping'],
    ['accessibility', 'Accessibility assessment'],
    ['architecture', 'Architecture and decisions'],
    ['azure', 'Azure design, IaC, cost and deployment'],
    ['modernization', 'Modernization and migration'],
    ['compliance', 'Compliance and governance'],
    ['operations', 'Operations and diagnosis'],
    ['product', 'Product, requirements and discovery'],
].map(([id, summary]) => Object.freeze({ id, summary })));

export const PACKS = Object.freeze(PACK_CARDS.map((pack) => Object.freeze({ id: pack.id, title: pack.title, summary: pack.plainWhy })));

const ENUMS = Object.freeze({
    profile: PROFILES.map((profile) => profile.id),
    discovery: ['quick', 'standard', 'deep', 'skip'],
    depth: ['quick', 'standard'],
    mode: ['interactive', 'autonomous', 'autopilot'],
    routing: ['off', 'ranked', 'economy', 'manual'],
    format: ['md', 'html', 'pdf', 'docx'],
    period: ['all', '30d', '7d'],
    doctorAction: ['check', 'repair'],
    learnTarget: ['upstream', 'tenant'],
    bundleAction: ['preview', 'validate', 'export', 'import'],
});

const RUN_FIELDS = Object.freeze(['request', 'profile', 'packs', 'discovery', 'depth', 'mode', 'routing', 'economyConsent', 'costCeiling']);

const work = (id, title, summary, intent, extra = {}) => ({
    id, family: 'Work', title, summary, agent: 'Squad Coordinator', fields: RUN_FIELDS, required: ['request'], intent, ...extra,
});

const manage = (id, title, summary, intent, extra = {}) => ({
    id, family: 'Squad', title, summary, agent: 'Squad Coordinator', fields: ['request'], required: [], intent, ...extra,
});

const tool = (id, title, summary, skill, intent, extra = {}) => ({
    id, family: 'Tools', title, summary, agent: null, skill, fields: ['request'], required: [], intent, ...extra,
});

const canvas = (id, title, summary, name, intent) => ({
    id, family: 'Canvases', title, summary, agent: null, canvas: name, fields: [], required: [], intent,
});

export const CAPABILITIES = Object.freeze([
    work('research', 'Research', 'Investigate a question and write evidence-backed findings.', 'Research only; do not implement.', { role: 'researcher' }),
    work('plan', 'Plan', 'Turn research or a goal into a sequenced plan.', 'Produce a plan; stop before implementation.', { role: 'lead' }),
    work('implement', 'Build', 'Implement an approved plan or goal.', 'Implement the request through the normal stages.', { role: 'developer' }),
    work('review', 'Review', 'Review changes against the plan; produces the Studio review record.', 'Review the implementation or diff with the tester (Squad Reviewer); use the code-review skill so the captured diff is recorded. Do not change code.', { role: 'tester' }),
    work('test', 'Test', 'Write and run tests.', 'Write and run tests for the request.', { role: 'qa-engineer' }),
    work('challenge', 'Challenge', 'Pressure-test a plan or assumption.', 'Challenge the proposal and report severity-graded objections.', { role: 'challenger' }),
    work('brainstorm', 'Brainstorm', 'Explore options before committing.', 'Brainstorm options and trade-offs; do not implement.'),
    work('requirements', 'Requirements', 'Draft or validate PRD/BRD requirements.', 'Work on requirements and validate them through the intake gate.', { role: 'analyst' }),
    work('accessibility', 'Accessibility audit', 'Assess accessibility (WCAG 2.2, ARIA, 508, EN 301 549).', 'Audit accessibility and report findings.', { role: 'accessibility' }),
    work('security', 'Security review', 'Security model, findings and supply chain.', 'Review security and report findings.', { role: 'security' }),
    work('documentation', 'Documentation', 'Author or update project documentation.', 'Write or update documentation.', { role: 'technical-writer' }),
    work('modernize', 'Modernize', 'Plan language, framework or cloud modernization.', 'Assess and plan modernization.', { role: 'modernizer' }),
    work('diagnose', 'Diagnose', 'Read-only Azure or application incident diagnosis.', 'Diagnose read-only; recommend, never apply remediations.', { role: 'azure-diagnose' }),
    work('deploy', 'Deploy (preview first)', 'Azure deployment, what-if first and gated.', 'Prepare a deployment with a dry run; apply only after my explicit approval.', { role: 'deployer' }),
    work('tracker', 'Backlog handoff', 'Plan Azure DevOps, GitHub or Jira work items.', 'Plan work items; write to the tracker only after my explicit confirmation.', { role: 'product-owner' }),

    manage('init', 'Set up a squad', 'Initialize roster, routing and state.', 'Initialize an HVE Squad in this workspace (/squad init). Ask me for each setup choice.', { fields: ['request', 'profile', 'packs'] }),
    manage('roster', 'Change roster or profile', 'Add, remove or reapply roles and profiles.', 'Preview a roster change and apply it only after I confirm.', { fields: ['request', 'profile'], required: ['request'] }),
    manage('packs', 'Add or remove a pack', 'Specialist resource packs with preview consent.', 'Preview the pack change, including preview resources, and apply it only after I confirm.', { fields: ['request', 'packs'], required: ['packs'] }),
    manage('federation-init', 'Set up a federation', 'Several sub-squads under one root.', 'Plan a federation (init or promote the current squad) and apply it only after I confirm.', { agent: 'Squad Federation Coordinator' }),
    manage('federation-add', 'Add a sub-squad', 'Register another member squad.', 'Add a sub-squad to the federation after previewing it with me.', { agent: 'Squad Federation Coordinator', required: ['request'] }),
    manage('ledger', 'Check the consumption ledger', 'Verify ledger and dispatch proof integrity.', 'Run the ledger check and report mismatches; do not rewrite history.'),
    manage('watch', 'Set up Watch Mode', 'Issue and pull-request triggered runs.', 'Explain and prepare Watch Mode setup. Do not add trigger labels or push for me.'),

    tool('coach', 'Coach me', 'Turn a goal into a checklist and runbook (read-only).', null, 'Prepare a runbook for this goal.', { agent: 'Squad Coach', required: ['request'] }),
    tool('doctor', 'Doctor', 'Check or repair a squad installation.', 'squad-doctor', 'Run the doctor.', { fields: ['request', 'doctorAction'] }),
    tool('document', 'Ask about squad history', 'Answer from decisions and artifacts into a document.', 'squad-document', 'Answer from squad state and write a document.', { fields: ['request', 'format'], required: ['request'] }),
    tool('governance-report', 'Governance report', 'Self-contained HTML governance dashboard.', 'squad-governance-report', 'Generate the governance report.', { fields: ['period'] }),
    tool('learn', 'Promote a learning', 'Sanitized learning proposal upstream or tenant.', 'squad-learn', 'Draft a sanitized learning and show it to me before anything leaves this machine.', { userOnly: true, fields: ['request', 'learnTarget'] }),
    tool('connections', 'Connection setup', 'Bind trackers and approval channels with preview.', 'squad-connection-setup', 'Help me preview and apply one connection binding at a time.', { userOnly: true }),
    tool('connector', 'Build a connector', 'Delegate a role to your own agent.', 'squad-connector-builder', 'Scaffold a connector with me.', { userOnly: true }),
    tool('external-agent', 'Build an external agent', 'Standalone agent or orchestrator for Squad interop.', 'squad-external-agent-builder', 'Create or adapt an external agent with me.', { userOnly: true }),
    tool('foundry-export', 'Export a role to Foundry', 'Foundry agent bundle with least-privilege identity.', 'squad-foundry-exporter', 'Export a role; generate files only, deploy nothing.', { userOnly: true }),
    tool('bundle', 'Portable squad bundle', 'Preview, validate, export or import squad rules.', null, 'Work with the portable squad bundle; export or import only after I confirm.', { agent: 'Squad Coordinator', fields: ['request', 'bundleAction'] }),

    canvas('canvas-rpi', 'RPI Workflow canvas', 'HVE Core research, plan, implement and review view.', 'rpi-workflow', 'Open the HVE Core RPI Workflow canvas (hve-core-rpi-workflow) for this repository.'),
    canvas('canvas-code-review', 'Code Review canvas', 'HVE Core snapshot-backed code review board.', 'code-review', 'Open the HVE Core Code Review canvas (hve-core-code-review) for the latest review in this repository.'),
    canvas('canvas-session-log', 'Session Log canvas', 'Live private log of this session and other local sessions.', 'session-log', 'Open the HVE Core Session Log canvas (hve-core-session-log) for this session.'),
]);

const badRequest = (message) => Object.assign(new Error(message), { status: 400 });

function validateFields(capability, input) {
    const values = {};
    for (const key of Object.keys(input ?? {})) {
        if (!capability.fields.includes(key)) throw badRequest(`"${key}" does not apply to ${capability.title}.`);
    }
    for (const key of capability.fields) {
        const raw = input?.[key];
        if (raw === undefined || raw === null || raw === '' || (Array.isArray(raw) && !raw.length)) continue;
        if (key === 'request') {
            const text = sanitizeUserText(raw, 4096);
            if (text) values.request = text;
        } else if (key === 'packs') {
            const packs = [...new Set((Array.isArray(raw) ? raw : [raw]).map(String))];
            if (packs.some((id) => !PACKS.some((pack) => pack.id === id))) throw badRequest('Unknown pack.');
            values.packs = packs;
        } else if (key === 'economyConsent') {
            values.economyConsent = raw === true;
        } else if (key === 'costCeiling') {
            const ceiling = Number(raw);
            if (!Number.isFinite(ceiling) || ceiling <= 0 || ceiling > 100000) throw badRequest('Cost ceiling must be a positive USD amount.');
            values.costCeiling = Math.round(ceiling * 100) / 100;
        } else {
            const allowed = ENUMS[key];
            if (!allowed?.includes(String(raw))) throw badRequest(`Unsupported ${key}.`);
            values[key] = String(raw);
        }
    }
    for (const key of capability.required ?? []) {
        if (values[key] === undefined) throw badRequest(key === 'request' ? 'Describe what you want first.' : `Choose ${key} first.`);
    }
    if (values.routing === 'economy' && !values.economyConsent) {
        throw badRequest('Economy routing is cost-first; tick the consent box to use it.');
    }
    return values;
}

const PARAMETER_LABELS = Object.freeze({
    request: 'request', profile: 'profile', packs: 'pack', discovery: 'discovery', depth: 'depth', mode: 'mode',
    routing: 'routing', costCeiling: 'cost-ceiling', format: 'format', period: 'period', doctorAction: 'action',
    learnTarget: 'target', bundleAction: 'action',
});

export function composeNativeRequest(capabilityId, input = {}, { root = null } = {}) {
    const capability = CAPABILITIES.find((item) => item.id === capabilityId);
    if (!capability) throw Object.assign(new Error('Unknown capability.'), { status: 404 });
    const values = validateFields(capability, input);
    const lines = [capability.intent];
    for (const [key, label] of Object.entries(PARAMETER_LABELS)) {
        const value = values[key];
        if (value === undefined) continue;
        lines.push(`- ${label}: ${key === 'request' ? JSON.stringify(value) : Array.isArray(value) ? value.join(',') : value}`);
    }
    if (values.economyConsent) lines.push('- economyConsent: explicitly selected in HVE Squad Studio.');

    let agent = capability.agent;
    if (root && capability.family !== 'Canvases') {
        if (root.id !== 'root') lines.push(`- squad: ${root.name} (squadRoot: ${root.path})`);
        // The federation root and its registered members are routed by the federation coordinator.
        if (agent === 'Squad Coordinator' && root.registered) agent = 'Squad Federation Coordinator';
    }
    if (capability.family !== 'Canvases') lines.push('Keep every HVE Squad gate and ask me before any impactful action.');
    const suffix = values.request ? `: ${values.request.slice(0, 140)}` : '';
    return {
        capabilityId,
        title: capability.title,
        agent,
        ...(capability.skill ? { skill: capability.skill, userOnly: capability.userOnly === true } : {}),
        ...(capability.canvas ? { canvas: capability.canvas } : {}),
        prompt: lines.join('\n'),
        displayPrompt: `HVE Squad Studio · ${capability.title}${suffix}`,
    };
}

export function describeCapabilities(roster = []) {
    const roles = new Set(roster.map((row) => row.role));
    return {
        capabilities: CAPABILITIES.map((capability) => ({
            id: capability.id,
            family: capability.family,
            title: capability.title,
            summary: capability.summary,
            agent: capability.agent,
            skill: capability.skill ?? null,
            canvas: capability.canvas ?? null,
            fields: capability.fields,
            required: capability.required ?? [],
            note: capability.role && roster.length && !roles.has(capability.role)
                ? `The roster has no ${capability.role} role yet; the coordinator will propose adding one.`
                : null,
        })),
        profiles: PROFILES,
        packs: PACKS,
        enums: ENUMS,
    };
}
