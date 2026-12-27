// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Mission Control HTTP routes. Every route is POST-only behind the per-instance token. Reads are
// confined to the workspace; the only write is private Studio state, and native work is handed to
// the owning agent only after the user previews and confirms the exact request.

import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';

import { headingSlug } from './markdown.mjs';
import { buildMissionView, buildNeedsYou, fingerprintRoot, listSquadRoots, pickDefaultRoot, parseRoster } from './mission-workspace.mjs';
import { composeNativeRequest, describeCapabilities } from './native-actions.mjs';
import { getCapturedDiff, getReview, listReviews, unseenSevereFindings } from './review-reader.mjs';
import { buildTelemetry, listGovernanceReports } from './telemetry-reader.mjs';
import { CORE_REVIEW_ROOT, readConfinedText, statConfined } from './workspace-files.mjs';

const PREVIEW_EXTENSIONS = new Set(['.md', '.txt', '.json', '.yml', '.yaml', '.csv']);
// What a Studio button asks each composed hve-core canvas to show first.
const CORE_CANVAS_INPUT = Object.freeze({
    'code-review': {},
    'rpi-workflow': { task: 'current' },
    'session-log': { sessionId: 'current' },
});
const PREVIEW_BYTES = 256 * 1024;
const TICKET_TTL_MS = 120000;

const fail = (status, message) => Object.assign(new Error(message), { status });

function trySpawn(command, args) {
    return new Promise((resolve) => {
        try {
            const child = spawn(command, args, { detached: true, stdio: 'ignore', windowsHide: false });
            child.once('error', () => resolve(false));
            child.once('spawn', () => {
                child.unref();
                resolve(true);
            });
        } catch {
            resolve(false);
        }
    });
}

/** Opens a confined file in VS Code without a shell; returns false when no editor is found. */
export async function openFileInEditor(fullPath, line, { platform = process.platform, env = process.env, launch = trySpawn } = {}) {
    const args = ['--reuse-window', '--goto', line ? `${fullPath}:${line}` : fullPath];
    let candidates = ['code', 'code-insiders'];
    if (platform === 'win32') {
        candidates = [];
        for (const [base, folder, executable] of [
            [env.LOCALAPPDATA, 'Programs\\Microsoft VS Code', 'Code.exe'],
            [env.ProgramFiles, 'Microsoft VS Code', 'Code.exe'],
            [env.LOCALAPPDATA, 'Programs\\Microsoft VS Code Insiders', 'Code - Insiders.exe'],
        ]) {
            if (!base) continue;
            const candidate = path.join(base, folder, executable);
            if (await fs.stat(candidate).then((s) => s.isFile(), () => false)) candidates.push(candidate);
        }
    }
    for (const candidate of candidates) {
        if (await launch(candidate, args)) return true;
    }
    return false;
}

export function createMissionRouter({ getRepoRoot, store, bridge, openInEditor = openFileInEditor, now = () => Date.now() }) {
    const tickets = new Map();

    function issueTicket(kind, value) {
        for (const [key, ticket] of tickets) if (ticket.expires < now()) tickets.delete(key);
        const id = randomBytes(18).toString('hex');
        tickets.set(id, { kind, value, expires: now() + TICKET_TTL_MS });
        return id;
    }

    function redeemTicket(id, kind) {
        const ticket = tickets.get(String(id ?? ''));
        tickets.delete(String(id ?? ''));
        return ticket && ticket.kind === kind && ticket.expires >= now() ? ticket.value : null;
    }

    async function selectRoot(rootId) {
        const { roots } = await listSquadRoots(getRepoRoot());
        if (rootId && !roots.some((root) => root.id === rootId)) throw fail(404, 'That squad no longer exists.');
        return roots.find((root) => root.id === rootId) ?? pickDefaultRoot(roots);
    }

    async function view(body) {
        const repoRoot = getRepoRoot();
        const overlay = bridge.getLiveOverlay?.() ?? {};
        const status = await bridge.readAgentStatus?.();
        // Taken before reading, so a write that lands during the read still triggers the next refresh.
        const fingerprint = await fingerprintRoot(repoRoot, body.rootId);
        const mission = await buildMissionView(repoRoot, { rootId: body.rootId, busy: Boolean(status?.busy) });
        const marks = await store.loadMarks(repoRoot);
        const findings = mission.root ? await unseenSevereFindings(repoRoot, mission.root.path, marks) : [];
        const needsYou = buildNeedsYou({
            overlay,
            state: mission.state,
            decisions: mission.allDecisions,
            runOutcome: mission.runOutcome,
            findings,
            rootPath: mission.root?.path,
        });
        const { state, allDecisions, ...publicView } = mission;
        return {
            ...publicView,
            needsYou,
            session: {
                busy: Boolean(status?.busy),
                sessionMode: status?.sessionMode ?? null,
                agent: status?.selectedAgent ?? null,
                pendingQuestion: overlay.pendingQuestion ?? null,
                hostPermissionPending: Boolean(overlay.hostPermissionPending?.active),
            },
            fingerprint,
        };
    }

    async function artifact(body) {
        const repoRoot = getRepoRoot();
        const entry = await statConfined(repoRoot, String(body.path ?? ''));
        if (!entry?.stat.isFile()) throw fail(404, 'That file is not available in this workspace.');
        const allowed = ['.copilot-tracking/', 'docs/', 'outputs/'].some((prefix) => entry.relativePath.startsWith(prefix));
        const extension = path.extname(entry.relativePath).toLowerCase();
        if (!allowed || !PREVIEW_EXTENSIONS.has(extension)) {
            return { path: entry.relativePath, content: null, note: 'Open this file in your editor to read it.' };
        }
        const handle = await fs.open(entry.fullPath, 'r');
        try {
            const buffer = Buffer.alloc(Math.min(entry.stat.size, PREVIEW_BYTES));
            await handle.read(buffer, 0, buffer.length, 0);
            let content = buffer.toString('utf8');
            // Jump straight to the linked decision when it lies beyond the preview window.
            const anchor = String(body.anchor ?? '');
            if (anchor && entry.stat.size > PREVIEW_BYTES) {
                const full = (await readConfinedText(repoRoot, entry.relativePath)) ?? '';
                const lines = full.split('\n');
                const start = lines.findIndex((line) => /^#{1,3}\s/.test(line) && headingSlug(line.replace(/^#+\s*/, '')) === anchor);
                if (start >= 0) content = lines.slice(start, start + 400).join('\n');
            }
            return { path: entry.relativePath, content, truncated: entry.stat.size > PREVIEW_BYTES, note: null };
        } finally {
            await handle.close();
        }
    }

    async function open(body) {
        const entry = await statConfined(getRepoRoot(), String(body.path ?? ''));
        if (!entry?.stat.isFile()) throw fail(404, 'That file is not available in this workspace.');
        const line = Number.isInteger(body.line) && body.line > 0 ? body.line : null;
        const opened = await openInEditor(entry.fullPath, line);
        return {
            path: entry.relativePath,
            opened,
            message: opened ? `Opened ${entry.relativePath} in VS Code.` : `Copy this path into your editor: ${entry.relativePath}${line ? `:${line}` : ''}`,
        };
    }

    async function reviews(body) {
        const root = await selectRoot(body.rootId);
        return { rootId: root?.id ?? null, reviews: await listReviews(getRepoRoot(), root?.path ?? null) };
    }

    async function review(body) {
        const root = await selectRoot(body.rootId);
        const marks = await store.loadMarks(getRepoRoot());
        return getReview(getRepoRoot(), root?.path ?? null, String(body.key ?? ''), { marks });
    }

    async function diff(body) {
        const root = await selectRoot(body.rootId);
        return getCapturedDiff(getRepoRoot(), root?.path ?? null, String(body.key ?? ''), String(body.fileId ?? ''));
    }

    async function marks(body) {
        const key = String(body.key ?? '');
        const findingId = String(body.findingId ?? '');
        if (!key || !findingId || key.length > 600 || findingId.length > 200) throw fail(400, 'Unknown finding.');
        const patch = {};
        if (typeof body.seen === 'boolean') patch.seen = body.seen;
        if (typeof body.bookmark === 'boolean') patch.bookmark = body.bookmark;
        return { mark: await store.saveMark(getRepoRoot(), `${key}::${findingId}`, patch) };
    }

    async function telemetry(body) {
        const root = await selectRoot(body.rootId);
        return buildTelemetry(getRepoRoot(), root, { execution: bridge.getExecutionSnapshot?.() ?? null });
    }

    async function capabilities(body) {
        const root = await selectRoot(body.rootId);
        const roster = root ? parseRoster(await readConfinedText(getRepoRoot(), `${root.path}/team.md`)) : [];
        return describeCapabilities(roster);
    }

    async function action(body) {
        if (body.op === 'preview') {
            const root = await selectRoot(body.rootId);
            const request = composeNativeRequest(String(body.capabilityId ?? ''), body.fields ?? {}, { root });
            return { ...request, ticket: issueTicket('action', request) };
        }
        if (body.op === 'confirm') {
            const request = redeemTicket(body.ticket, 'action');
            if (!request) throw fail(409, 'This preview expired or was already sent. Preview the request again.');
            if (request.canvas) {
                const opened = await bridge.openCoreCanvas?.(request.canvas, CORE_CANVAS_INPUT[request.canvas] ?? {});
                if (opened) return { status: 'opened', ...opened };
            }
            const sent = await bridge.sendNativeRequest(request);
            return { status: sent?.manualCommand ? 'manual' : 'handed-off', ...sent };
        }
        if (body.op === 'open-review') {
            const stateRef = String(body.stateRef ?? '');
            if (!stateRef.startsWith(`${CORE_REVIEW_ROOT}/`) || !stateRef.endsWith('/review-state.json') || stateRef.includes('..')) {
                throw fail(400, 'Unknown review state.');
            }
            const opened = await bridge.openCoreCanvas?.('code-review', { state: stateRef });
            if (!opened) throw fail(409, 'This Studio has no Code Review canvas; ask HVE Squad to open the review.');
            return { status: 'opened', ...opened };
        }
        throw fail(400, 'Unknown action.');
    }

    async function report(body) {
        const requested = String(body.path ?? '');
        if (!(await listGovernanceReports(getRepoRoot())).includes(requested)) throw fail(404, 'That report was not found.');
        return { url: `/report/${issueTicket('report', requested)}` };
    }

    const routes = {
        '/api/mission/view': view,
        '/api/mission/fingerprint': async (body) => ({ fingerprint: await fingerprintRoot(getRepoRoot(), body.rootId) }),
        '/api/mission/artifact': artifact,
        '/api/mission/open': open,
        '/api/mission/reviews': reviews,
        '/api/mission/review': review,
        '/api/mission/diff': diff,
        '/api/mission/marks': marks,
        '/api/mission/telemetry': telemetry,
        '/api/mission/capabilities': capabilities,
        '/api/mission/action': action,
        '/api/mission/report': report,
    };

    return {
        handles: (pathname) => Object.hasOwn(routes, pathname),
        dispatch: (pathname, body) => routes[pathname](body ?? {}),
        async readReport(ticket) {
            const relative = redeemTicket(ticket, 'report');
            if (!relative) return null;
            return readConfinedText(getRepoRoot(), relative, 4 * 1024 * 1024);
        },
    };
}
