// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';

import { describeProfilePlainly, describeRolePlainly, PACK_CARDS } from './catalog.mjs';
import { movedPaths, parsePrefixMappings, parseTables, stripMarkdown, tableRecords, TIMESTAMP_PATTERN } from './markdown.mjs';

const MAX_READ_BYTES = 128 * 1024;
export const MAX_UPLOAD_FILE_BYTES = 8 * 1024 * 1024;
export const UPLOAD_ALLOWED_EXTENSIONS = new Set([
    '.md', '.txt', '.docx', '.pdf', '.pptx', '.xlsx', '.csv', '.json', '.yml', '.yaml', '.html', '.htm',
]);
const TEXT_EXTENSIONS = new Set(['.md', '.txt', '.html', '.htm', '.css', '.js', '.mjs', '.json', '.yml', '.yaml', '.csv']);

async function statSafe(target) {
    try {
        return await fs.lstat(target);
    } catch {
        return null;
    }
}

/**
 * Resolves a workspace-relative path safely without traversing outside `repoRoot`
 * or following symbolic links / reparse points.
 *
 * @param {string} repoRoot
 * @param {string} relativePath
 */
export async function resolveSafeWorkspacePath(repoRoot, relativePath) {
    if (typeof relativePath !== 'string' || !relativePath.trim()) {
        throw new Error('File path is required.');
    }
    const normalizedInput = relativePath.trim().replace(/\\/g, '/');
    if (normalizedInput.startsWith('/') || /^[A-Za-z]:/.test(normalizedInput) || normalizedInput.split('/').includes('..')) {
        throw new Error('Path must stay inside the current project folder.');
    }

    const rootResolved = path.resolve(repoRoot);
    const targetResolved = path.resolve(rootResolved, normalizedInput);
    const rel = path.relative(rootResolved, targetResolved);
    if (!rel || rel.startsWith('..') || path.isAbsolute(rel)) {
        throw new Error('Path leaves the project folder.');
    }

    let cursor = rootResolved;
    for (const part of rel.split(path.sep)) {
        cursor = path.join(cursor, part);
        const st = await statSafe(cursor);
        if (st && st.isSymbolicLink()) {
            throw new Error('Symbolic links are not read by HVE Squad Studio.');
        }
    }
    return { fullPath: targetResolved, relativePath: rel.replace(/\\/g, '/') };
}

async function readSmallText(repoRoot, relativePath) {
    try {
        const { fullPath } = await resolveSafeWorkspacePath(repoRoot, relativePath);
        const st = await statSafe(fullPath);
        if (!st || !st.isFile() || st.size > MAX_READ_BYTES) return null;
        return await fs.readFile(fullPath, 'utf8');
    } catch {
        return null;
    }
}

async function readConnectionTextState(repoRoot, relativePath) {
    const lexicalPath = path.resolve(repoRoot, String(relativePath).replace(/\//g, path.sep));
    let resolvedPath = lexicalPath;
    try {
        const resolved = await resolveSafeWorkspacePath(repoRoot, relativePath);
        resolvedPath = resolved.fullPath;
    } catch {
        const linked = await statSafe(lexicalPath);
        return {
            present: Boolean(linked),
            raw: null,
            reasonCode: linked ? 'connection-binding-unreadable-file' : '',
        };
    }

    const st = await statSafe(resolvedPath);
    if (!st) {
        return { present: false, raw: null, reasonCode: '' };
    }
    if (!st.isFile() || st.isSymbolicLink() || st.size > MAX_READ_BYTES) {
        return {
            present: true,
            raw: null,
            reasonCode: 'connection-binding-unreadable-file',
        };
    }
    try {
        return {
            present: true,
            raw: await fs.readFile(resolvedPath, 'utf8'),
            reasonCode: '',
        };
    } catch {
        return {
            present: true,
            raw: null,
            reasonCode: 'connection-binding-unreadable-file',
        };
    }
}

/**
 * Saves an uploaded requirement/input document safely into `.copilot-tracking/studio-inputs/`
 * so HVE Squad can run its Intake Gate against it without polluting `.copilot-tracking/squad/`.
 *
 * @param {string} repoRoot
 * @param {{ fileName: string, base64Content: string }} payload
 */
export async function saveUploadedDocument(repoRoot, payload) {
    if (!repoRoot) throw new Error('Open a project folder before attaching a document.');
    const rawName = path.basename(String(payload?.fileName ?? '').trim());
    const ext = path.extname(rawName).toLowerCase();
    if (!rawName || !UPLOAD_ALLOWED_EXTENSIONS.has(ext)) {
        throw new Error(
            'Supported file types: Word (.docx), PDF (.pdf), PowerPoint (.pptx), Excel/CSV (.xlsx, .csv), Markdown (.md), Text (.txt), JSON/YAML, or HTML.',
        );
    }

    const b64 = String(payload?.base64Content ?? '').trim();
    if (!b64) throw new Error('Uploaded file appears to be empty.');
    const buffer = Buffer.from(b64, 'base64');
    if (buffer.length === 0) throw new Error('Uploaded file appears to be empty.');
    if (buffer.length > MAX_UPLOAD_FILE_BYTES) {
        throw new Error('Each attached document must be 8 MB or smaller.');
    }

    const stem = path.basename(rawName, ext).replace(/[^A-Za-z0-9._-]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 64) || 'document';
    const safeFileName = `${stem}${ext}`;
    const relativePath = `.copilot-tracking/studio-inputs/${safeFileName}`;
    const { fullPath } = await resolveSafeWorkspacePath(repoRoot, relativePath);

    await fs.mkdir(path.dirname(fullPath), { recursive: true });
    const dirStat = await statSafe(path.dirname(fullPath));
    if (!dirStat || dirStat.isSymbolicLink()) {
        throw new Error('Refusing to write to a linked directory.');
    }

    await fs.writeFile(fullPath, buffer);

    let excerpt = '';
    if (TEXT_EXTENSIONS.has(ext)) {
        excerpt = buffer
            .subarray(0, 4096)
            .toString('utf8')
            .replace(/\s+/g, ' ')
            .trim()
            .slice(0, 360);
    }

    return {
        relativePath,
        originalName: rawName,
        sizeBytes: buffer.length,
        excerpt,
    };
}

/**
 * Removes a previously uploaded file confined strictly under `.copilot-tracking/studio-inputs/`.
 *
 * @param {string} repoRoot
 * @param {string} relativePath
 */
export async function removeUploadedDocument(repoRoot, relativePath) {
    const { fullPath, relativePath: safeRel } = await resolveSafeWorkspacePath(repoRoot, relativePath);
    if (!safeRel.startsWith('.copilot-tracking/studio-inputs/')) {
        throw new Error('Only studio-uploaded input files can be removed here.');
    }
    await fs.rm(fullPath, { force: true });
    return { removed: safeRel };
}

const SECRET_LIKE_REGEX = /(?:-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----|(?:\bBearer\s+|\bBasic\s+)[A-Za-z0-9._~+/=-]{8,}|\bazdopat[A-Za-z0-9]{10,}\b|\b(?:gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,}|glpat-[A-Za-z0-9_-]{10,}|xox[baprs]-[A-Za-z0-9-]{10,}|ATATT3xFfGF0[A-Za-z0-9_-]{10,}|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}|sk-[A-Za-z0-9_-]{16,}|azd[p]_[A-Za-z0-9]{20,})\b|\b[a-z][a-z0-9+.-]*:\/\/[^/\s:@]+:[^/\s@]+@|\b(?:AccountKey|SharedAccessSignature|SharedAccessKey|ClientSecret|Password|Pwd|ApiKey|SecretKey|AccessToken|PersonalAccessToken)\s*=\s*[^\s;]{4,}|(?:\$\([^)]+\)|`[^`\r\n]+`))/gi;

function redactSecretText(value) {
    const str = String(value ?? '');
    if (!str) return '';
    return str.replace(SECRET_LIKE_REGEX, '[REDACTED]');
}

function canonicalizeTargetNode(value) {
    if (value === null || value === undefined) return null;
    if (Array.isArray(value)) {
        return value.map((item) => canonicalizeTargetNode(item));
    }
    if (typeof value === 'object') {
        const sorted = {};
        for (const key of Object.keys(value).sort()) {
            const rawVal = value[key];
            sorted[key] = typeof rawVal === 'string' ? redactSecretText(rawVal) : canonicalizeTargetNode(rawVal);
        }
        return sorted;
    }
    return typeof value === 'string' ? redactSecretText(value) : value;
}

/**
 * Computes the canonical `sha256:<64hex>` target fingerprint matching
 * `Get-SquadConnectionTargetFingerprint` in `SquadConnectionBinding.psm1`.
 *
 * @param {string} provider
 * @param {string | Record<string, unknown>} serverIdOrTarget
 * @param {Record<string, unknown>} [maybeTarget]
 */
export function computeTargetFingerprint(provider, serverIdOrTarget, maybeTarget) {
    const hasExplicitServerId = maybeTarget !== undefined;
    const prov = redactSecretText(provider).trim().toLowerCase();
    const srv = hasExplicitServerId
        ? redactSecretText(serverIdOrTarget).trim()
        : redactSecretText(serverIdOrTarget?.serverId || `${prov}-mcp`).trim();
    const targetObj = hasExplicitServerId ? maybeTarget : serverIdOrTarget;
    const payload = {
        provider: prov,
        serverId: srv,
        target: canonicalizeTargetNode(targetObj && typeof targetObj === 'object' && !Array.isArray(targetObj) ? targetObj : {}),
    };
    const hex = createHash('sha256')
        .update(JSON.stringify(payload), 'utf8')
        .digest('hex')
        .toLowerCase();
    return `sha256:${hex}`;
}

/**
 * Parses a `connections.json` document into sanitized binding summaries for HVE Squad Studio.
 *
 * @param {string | null} connectionsRaw
 * @param {string} fallbackScope
 * @param {{ memberName?: string, sourcePath?: string }} [meta]
 */
export function parseConnectionsJson(connectionsRaw, fallbackScope = 'squad', meta = {}) {
    const inventory = {
        present: connectionsRaw !== null && connectionsRaw !== undefined,
        valid: false,
        status: 'invalid',
        configured: false,
        scope: fallbackScope,
        bindings: [],
    };
    if (meta?.memberName) {
        inventory.memberName = redactSecretText(meta.memberName).trim();
    }
    if (meta?.sourcePath) {
        inventory.sourcePath = redactSecretText(meta.sourcePath).trim();
    }
    if (!inventory.present) {
        return {
            ...inventory,
            valid: true,
            status: 'missing',
            reasonCode: '',
            errors: [],
        };
    }
    try {
        const parsed = JSON.parse(connectionsRaw);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
            return {
                ...inventory,
                reasonCode: 'connection-binding-invalid-shape',
                errors: ['Connection inventory must be a JSON object.'],
            };
        }
        if (!Array.isArray(parsed.bindings)) {
            return {
                ...inventory,
                reasonCode: 'connection-binding-invalid-shape',
                errors: ['Connection inventory bindings must be an array.'],
            };
        }
        const parsedScope = String(parsed.scope || fallbackScope).trim().toLowerCase();
        if (!['workspace', 'squad', 'member'].includes(parsedScope) || parsedScope !== fallbackScope) {
            return {
                ...inventory,
                scope: fallbackScope,
                reasonCode: 'connection-binding-scope-mismatch',
                errors: [`Connection inventory scope does not match its ${fallbackScope} location.`],
            };
        }
        const docScope = parsedScope;
        if (String(parsed.schemaVersion || '') !== '1.0') {
            return {
                ...inventory,
                scope: docScope,
                reasonCode: 'connection-binding-invalid-schema',
                errors: ['Connection inventory schemaVersion must be 1.0.'],
            };
        }
        const bindings = [];
        for (const item of parsed.bindings.slice(0, 32)) {
            if (!item || typeof item !== 'object') continue;
            const bindingId = redactSecretText(item.bindingId || item.id).trim();
            const provider = redactSecretText(item.provider).trim().toLowerCase();
            if (!bindingId || !provider) continue;
            const serverId = redactSecretText(item.serverId || `${provider}-mcp`).trim();
            const entry = {
                bindingId,
                provider,
                serverId,
                scope: docScope,
                targetFingerprint: computeTargetFingerprint(provider, serverId, item.target),
                isolationMode: redactSecretText(item.isolationMode || 'strict'),
                status: redactSecretText(item.status || 'active'),
            };
            if (meta?.memberName) {
                entry.memberName = redactSecretText(meta.memberName).trim();
            }
            if (meta?.sourcePath) {
                entry.sourcePath = redactSecretText(meta.sourcePath).trim();
            }
            bindings.push(entry);
        }
        if (parsed.bindings.length > 0 && bindings.length === 0) {
            return {
                ...inventory,
                scope: docScope,
                reasonCode: 'connection-binding-invalid-shape',
                errors: ['Connection inventory contains no readable binding identities.'],
            };
        }
        return {
            ...inventory,
            valid: true,
            status: 'valid',
            configured: bindings.length > 0,
            scope: docScope,
            bindings,
            reasonCode: '',
            errors: [],
        };
    } catch {
        return {
            ...inventory,
            reasonCode: 'connection-binding-malformed-json',
            errors: ['Connection inventory is not valid JSON.'],
        };
    }
}

/**
 * Parses `team.md` to extract the chosen squad profile, active packs, and friendly member cards.
 *
 * @param {string | null} teamMarkdown
 */
export function parseTeamMarkdown(teamMarkdown) {
    if (!teamMarkdown) {
        return { profileId: null, profileTitle: 'Not chosen yet', activePacks: [], members: [] };
    }
    const profileMatch = teamMarkdown.match(/^\s*(?:\*\s*)?(?:\*\*Profile\*\*|Profile)\s*[:—-]\s*`?([a-z0-9-]+)`?/im);
    const profileId = profileMatch ? profileMatch[1].toLowerCase() : 'default';

    const packsMatch = teamMarkdown.match(/^\s*(?:\*\s*)?(?:\*\*Packs\*\*|Packs)\s*[:—-]\s*(.+)$/im);
    const activePacks = packsMatch
        ? packsMatch[1]
            .split(/[,+]/)
            .map((s) => s.replace(/`/g, '').trim().toLowerCase())
            .filter((s) => s && s !== 'none' && s !== '—')
            .map((id) => ({
                id,
                title: PACK_CARDS.find((p) => p.id === id)?.title ?? id,
            }))
        : [];

    const members = [];
    const seen = new Set();
    for (const line of teamMarkdown.split(/\r?\n/)) {
        if (!line.trim().startsWith('|')) continue;
        const cells = line.split('|').slice(1, -1).map((c) => c.trim());
        if (cells.length < 2) continue;
        const first = cells[0].replace(/`/g, '');
        if (!first || /^[-:]+$/.test(first) || /^(member|role|name)$/i.test(first)) continue;
        const candidateAgent = (cells[2] || cells[1] || first).replace(/`/g, '').trim();
        const roleInfo = describeRolePlainly(candidateAgent);
        if (seen.has(roleInfo.friendlyName)) continue;
        seen.add(roleInfo.friendlyName);
        members.push(roleInfo);
    }

    return {
        profileId,
        profileTitle: describeProfilePlainly(profileId),
        activePacks,
        members: members.slice(0, 12),
    };
}

/**
 * Parses structured Intake Readiness and Council / Council Waiver verdicts from `decisions.md`.
 *
 * @param {string | null} decisionsMarkdown
 */
export function parseStructuredVerdicts(decisionsMarkdown) {
    if (!decisionsMarkdown) {
        return { intakeCheckup: null, councilCheckup: null };
    }

    let intakeCheckup = null;
    let councilCheckup = null;
    const sections = decisionsMarkdown.split(/^##\s+/m).slice(1);

    for (const raw of sections) {
        const heading = (raw.split(/\r?\n/)[0] ?? '').trim();

        if (/^Intake Readiness Verdict\b/i.test(heading)) {
            const verdictMatch = raw.match(/^\*\s*Verdict:\s*(Ready-With-Gaps|Not-Ready|Ready)\b/im);
            const inputsMatch = raw.match(/^\*\s*Inputs Reviewed:\s*(.+)$/im);
            const verdict = verdictMatch ? verdictMatch[1] : 'Ready';
            const dimensions = [];
            for (const line of raw.split(/\r?\n/)) {
                if (!line.trim().startsWith('|')) continue;
                const cells = line.split('|').slice(1, -1).map((c) => c.trim());
                if (cells.length < 4 || /^[-:]+$/.test(cells[0]) || /^dimension$/i.test(cells[0])) continue;
                const passed = /pass/i.test(cells[1]);
                const gapNote = !passed && cells[2] && !/^none$/i.test(cells[2])
                    ? cells[2]
                    : (cells[3] && !/^none$/i.test(cells[3]) ? cells[3] : 'Looks clear');
                dimensions.push({
                    name: cells[0],
                    passed,
                    note: gapNote,
                });
            }
            intakeCheckup = {
                verdict,
                friendlyTitle: verdict === 'Ready'
                    ? 'Document Checkup: Ready to Build'
                    : verdict === 'Ready-With-Gaps'
                        ? 'Document Checkup: Ready (helpful assumptions noted)'
                        : 'Document Checkup: Needs one quick detail from you',
                inputsReviewed: inputsMatch ? inputsMatch[1].trim() : 'Attached document',
                dimensions,
            };
        } else if (/^Council Verdict\b/i.test(heading)) {
            const verdictMatch = raw.match(/^\*\s*Verdict:\s*(Go-With-Conditions|Stop|Go)\b/im);
            const membersMatch = raw.match(/^\*\s*Council Members Dispatched:\s*(.+)$/im);
            const condMatch = raw.match(/^\*\s*Conditions:\s*(.+)$/im);
            const verdict = verdictMatch ? verdictMatch[1] : 'Go';
            councilCheckup = {
                verdict,
                friendlyTitle: verdict === 'Go'
                    ? 'Pre-Build Safety & Design Checkup: Approved'
                    : verdict === 'Go-With-Conditions'
                        ? 'Pre-Build Checkup: Approved with helpful guardrails'
                        : 'Pre-Build Checkup: Paused — needs your review',
                members: membersMatch ? membersMatch[1].trim() : 'Task-fit specialists',
                note: condMatch && !/^none$/i.test(condMatch[1].trim())
                    ? condMatch[1].trim()
                    : 'Safety, structure, and budget checks passed.',
            };
        } else if (/^Council Waiver\b/i.test(heading)) {
            councilCheckup = {
                verdict: 'Waived',
                friendlyTitle: 'Pre-Build Extra Checkup: Skipped by your choice',
                members: 'Waived',
                note: 'Recorded cleanly so your chosen squad can keep building without delay.',
            };
        }
    }

    return { intakeCheckup, councilCheckup };
}

/**
 * Parses `decisions.md` headings and first summary lines into plain-English cards.
 *
 * @param {string | null} decisionsMarkdown
 */
export function parseDecisionsMarkdown(decisionsMarkdown) {
    if (!decisionsMarkdown) return [];
    const entries = [];
    const sections = decisionsMarkdown.split(/^##\s+/m).slice(1);
    for (const rawSection of sections.slice(-6).reverse()) {
        const lines = rawSection.split(/\r?\n/);
        const rawHeading = (lines[0] ?? '').trim();
        if (!rawHeading) continue;
        const cleanTitle = rawHeading
            .replace(/\b\d{4}-\d{2}-\d{2}T[\d:.+-]+Z?\b/g, '')
            .replace(/\s+/g, ' ')
            .trim();
        const bodyLine = lines
            .slice(1)
            .map((l) => l.replace(/^[*>-]\s*/, '').trim())
            .find((l) => l.length > 12 && !l.startsWith('---') && !l.startsWith('```'));
        entries.push({
            title: cleanTitle || 'Recorded choice',
            summary: bodyLine ? bodyLine.slice(0, 220) : 'Recorded in your chosen squad decision notes.',
        });
    }
    return entries;
}

function classifyDeliverable(relativePath) {
    const ext = path.extname(relativePath).toLowerCase();
    const base = path.basename(relativePath);
    if (['.html', '.htm'].includes(ext)) {
        return { kind: 'web', friendlyType: 'Interactive Web Page' };
    }
    if (['.pptx', '.ppt'].includes(ext)) {
        return { kind: 'slides', friendlyType: 'Slide Presentation' };
    }
    if (['.docx', '.pdf'].includes(ext)) {
        return { kind: 'doc', friendlyType: 'Formatted Document' };
    }
    if (['.xlsx', '.csv'].includes(ext)) {
        return { kind: 'data', friendlyType: 'Spreadsheet / Data' };
    }
    if (/plan|roadmap|prd|brd|adr/i.test(base)) {
        return { kind: 'plan', friendlyType: 'Step-by-Step Plan' };
    }
    return { kind: 'doc', friendlyType: 'Plain-English Guide' };
}

function humanizeFileName(relativePath) {
    const stem = path.basename(relativePath, path.extname(relativePath));
    if (stem.toLowerCase() === 'index') {
        const parent = path.basename(path.dirname(relativePath));
        if (parent && parent !== '.' && parent !== 'outputs') {
            return parent.replace(/[-_]+/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
        }
        return 'Main Web Page';
    }
    return stem.replace(/[-_]+/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
}

/** Sub-squad names and profiles from the federation registry; empty outside a federation. */
async function readFederationMembers(repoRoot) {
    const text = await readSmallText(repoRoot, '.copilot-tracking/squad/federation.md');
    const table = parseTables(text).find((item) => item.header.some((cell) => /sub-squad/i.test(cell)));
    return tableRecords(table)
        .map((row) => ({ name: stripMarkdown(row['sub-squad']), profile: stripMarkdown(row.profile) }))
        .filter((member) => /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(member.name));
}

/** A federation keeps each roster under its sub-squad; the registry names the profiles. */
function federationTeamInfo(members, rosters) {
    const teams = rosters.map((roster) => parseTeamMarkdown(roster));
    const unique = (items, key) => [...new Map(items.map((item) => [item[key], item])).values()];
    return {
        profileId: members.length === 1 ? members[0].profile || null : null,
        profileTitle: members.length === 1
            ? describeProfilePlainly(members[0].profile)
            : `Squad federation: ${members.map((member) => member.name).join(', ')}`,
        activePacks: unique(teams.flatMap((team) => team.activePacks), 'id'),
        members: unique(teams.flatMap((team) => team.members), 'friendlyName').slice(0, 12),
    };
}

/** Orders the root and sub-squad decision logs by entry time, so "latest" means latest anywhere. */
function mergeDecisionLogs(logs) {
    const stamp = (section) => section.split('\n', 1)[0].match(TIMESTAMP_PATTERN)?.[0] ?? '';
    return logs
        .flatMap((log) => String(log ?? '').split(/^(?=##\s)/m).filter((section) => /^##\s/.test(section)))
        .sort((a, b) => stamp(a).localeCompare(stamp(b)))
        .join('\n');
}

/** Squad bookkeeping is not a deliverable; a sub-squad's work in its own folders is. */
function isDeliverablePath(candidate) {
    if (!candidate || candidate.includes('state.json') || candidate.endsWith('/')) return false;
    return !candidate.startsWith('.copilot-tracking/squad/')
        || /^\.copilot-tracking\/squad\/members\/[a-z0-9-]+\/(?!history\/)[^/]+\//.test(candidate);
}

/**
 * Extracts completed history milestones and deliverable paths from a squad root's `history/`.
 *
 * @param {string} repoRoot
 * @param {string} squadRoot
 * @param {Array<{ from: string, to: string }>} mappings  Promotion prefix mappings.
 */
async function readSquadHistory(repoRoot, squadRoot, mappings) {
    const historyDir = path.join(repoRoot, ...squadRoot.split('/'), 'history');
    const st = await statSafe(historyDir);
    if (!st || !st.isDirectory() || st.isSymbolicLink()) {
        return { completedMilestones: [], deliverableCandidates: [] };
    }

    let names = [];
    try {
        names = await fs.readdir(historyDir);
    } catch {
        return { completedMilestones: [], deliverableCandidates: [] };
    }

    const completedMilestones = [];
    const deliverableCandidates = [];
    const member = squadRoot.includes('/members/') ? path.posix.basename(squadRoot) : '';
    const moves = mappings.filter(({ to }) => to.startsWith(`${squadRoot}/`));

    for (const fileName of names.filter((n) => n.endsWith('.md')).slice(0, 20)) {
        const relPath = `${squadRoot}/history/${fileName}`;
        const content = await readSmallText(repoRoot, relPath);
        if (!content) continue;
        const agentName = fileName.replace(/\.md$/i, '');
        const role = describeRolePlainly(agentName);

        const sections = content.split(/^###\s+/m).slice(1);
        for (const section of sections.slice(-3)) {
            const lines = section.split(/\r?\n/);
            const heading = (lines[0] ?? '').replace(/^\S+\s+/, '').trim();
            const at = (lines[0] ?? '').match(TIMESTAMP_PATTERN)?.[0] ?? '';
            const outcomeMatch = section.match(/^\*\s*Outcome:\s*(.+)$/im);
            const deliverableMatch = section.match(/^\*\s*Deliverable:\s*(.+)$/im);
            const outcome = outcomeMatch ? outcomeMatch[1].trim() : '';

            if (agentName !== 'Squad Scribe' && (heading || outcome)) {
                completedMilestones.push({
                    id: `hist-${member ? `${member}-` : ''}${agentName}-${completedMilestones.length}`,
                    status: 'done',
                    title: heading || `${role.friendlyName} completed a step`,
                    detail: outcome || role.roleSummary,
                    at,
                });
            }

            if (deliverableMatch) {
                const rawDeliv = deliverableMatch[1];
                const backticked = [...rawDeliv.matchAll(/`([^`]+)`/g)].map((m) => m[1]);
                const candidates = backticked.length > 0 ? backticked : [rawDeliv.split('(')[0].trim()];
                for (const candidate of candidates) {
                    const cleaned = candidate.trim().replace(/\\/g, '/');
                    if (cleaned) {
                        const local = member && !cleaned.startsWith('.copilot-tracking/') ? [`${squadRoot}/${cleaned}`] : [];
                        deliverableCandidates.push({
                            paths: [cleaned, ...local, ...movedPaths(cleaned, moves)].filter(isDeliverablePath),
                            summary: outcome || `Created by ${role.friendlyName}`,
                            at,
                        });
                    }
                }
            }
        }
    }

    return { completedMilestones, deliverableCandidates };
}

/**
 * Reads a safe plain-text preview of a deliverable file in the workspace.
 *
 * @param {string} repoRoot
 * @param {string} relativePath
 */
export async function readDeliverablePreview(repoRoot, relativePath) {
    const { fullPath, relativePath: safeRel } = await resolveSafeWorkspacePath(repoRoot, relativePath);
    const st = await statSafe(fullPath);
    if (!st || !st.isFile()) {
        throw new Error('That file could not be found in your project folder.');
    }
    const ext = path.extname(safeRel).toLowerCase();
    if (!TEXT_EXTENSIONS.has(ext)) {
        return {
            relativePath: safeRel,
            readableText: false,
            content: null,
            note: `This file (${path.basename(safeRel)}) opens best in its own app or editor.`,
        };
    }
    if (st.size > MAX_READ_BYTES) {
        return {
            relativePath: safeRel,
            readableText: false,
            content: null,
            note: 'This file is large — open it directly in your editor to view the full contents.',
        };
    }
    const content = await fs.readFile(fullPath, 'utf8');
    return {
        relativePath: safeRel,
        readableText: true,
        content,
        note: null,
    };
}

/**
 * Reads the live `.copilot-tracking/squad/` workspace state and turns it into a
 * beginner-friendly snapshot for HVE Squad Studio.
 *
 * @param {string | null | undefined} repoRoot
 */
export async function readLiveWorkspaceSnapshot(repoRoot) {
    if (!repoRoot) {
        return {
            hasSquadState: false,
            chosenSquad: {
                initialized: false,
                profileId: null,
                profileTitle: 'Selected automatically when you start',
                activePacks: [],
                turn: 0,
                spending: { estCostUsd: 0, ceilingUsd: null, remainingUsd: null },
                members: [],
            },
            connections: {
                configured: false,
                scope: 'squad',
                effectiveScope: null,
                scopesConfigured: [],
                bindings: [],
                effectiveBindings: [],
                inventories: [],
                invalidScopes: [],
                blockedByInvalid: false,
            },
            intakeCheckup: null,
            councilCheckup: null,
            milestones: [],
            decisions: [],
            deliverables: [],
        };
    }

    const stateRaw = await readSmallText(repoRoot, '.copilot-tracking/squad/state.json');
    const teamRaw = await readSmallText(repoRoot, '.copilot-tracking/squad/team.md');
    const decisionsRaw = await readSmallText(repoRoot, '.copilot-tracking/squad/decisions.md');
    const squadConnectionFile = await readConnectionTextState(
        repoRoot,
        '.copilot-tracking/squad/connections.json',
    );
    const workspaceCanonicalFile = await readConnectionTextState(
        repoRoot,
        '.copilot-tracking/squad/workspace-connections.json',
    );
    const workspaceLegacyFile = workspaceCanonicalFile.present
        ? null
        : await readConnectionTextState(repoRoot, '.copilot-tracking/connections.json');

    let parsedState = null;
    if (stateRaw) {
        try {
            parsedState = JSON.parse(stateRaw);
        } catch {
            parsedState = null;
        }
    }

    const federation = await readFederationMembers(repoRoot);
    const memberRoots = federation.map((member) => `.copilot-tracking/squad/members/${member.name}`);
    const readMemberFiles = (file) => Promise.all(memberRoots.map((root) => readSmallText(repoRoot, `${root}/${file}`)));
    const teamInfo = federation.length
        ? federationTeamInfo(federation, await readMemberFiles('team.md'))
        : parseTeamMarkdown(teamRaw);
    const combinedBindings = [];
    const scopesConfigured = [];
    const inventories = [];

    const addInventory = (fileState, fallbackScope, meta) => {
        if (fileState.reasonCode) {
            const unreadable = parseConnectionsJson(null, fallbackScope, meta);
            return {
                ...unreadable,
                present: true,
                valid: false,
                status: 'invalid',
                reasonCode: fileState.reasonCode,
                errors: ['Connection inventory could not be safely read.'],
            };
        }
        return parseConnectionsJson(fileState.raw, fallbackScope, meta);
    };
    const recordInventory = (inventory) => {
        inventories.push(inventory);
        if (inventory.valid && inventory.configured) {
            if (!scopesConfigured.includes(inventory.scope)) scopesConfigured.push(inventory.scope);
            combinedBindings.push(...inventory.bindings);
        }
        return inventory;
    };

    const membersRoot = path.join(repoRoot, '.copilot-tracking', 'squad', 'members');
    const membersStat = await statSafe(membersRoot);
    if (membersStat && membersStat.isDirectory() && !membersStat.isSymbolicLink()) {
        const memberEntries = await fs.readdir(membersRoot, { withFileTypes: true }).catch(() => []);
        for (const entry of memberEntries.sort((a, b) => a.name.localeCompare(b.name))) {
            if (!entry.isDirectory() || entry.isSymbolicLink() || !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(entry.name)) {
                continue;
            }
            const relMemberPath = `.copilot-tracking/squad/members/${entry.name}/connections.json`;
            const memberFile = await readConnectionTextState(repoRoot, relMemberPath);
            if (!memberFile.present) continue;
            recordInventory(addInventory(memberFile, 'member', {
                memberName: entry.name,
                sourcePath: relMemberPath,
            }));
        }
    }

    recordInventory(addInventory(squadConnectionFile, 'squad', {
        sourcePath: '.copilot-tracking/squad/connections.json',
    }));

    const workspaceFile = workspaceCanonicalFile.present
        ? workspaceCanonicalFile
        : (workspaceLegacyFile ?? { present: false, raw: null, reasonCode: '' });
    const workspacePath = workspaceCanonicalFile.present || !workspaceLegacyFile?.present
        ? '.copilot-tracking/squad/workspace-connections.json'
        : '.copilot-tracking/connections.json';
    recordInventory(addInventory(workspaceFile, 'workspace', {
        sourcePath: workspacePath,
    }));

    const invalidScopes = inventories
        .filter((inventory) => inventory.present && !inventory.valid)
        .map((inventory) => ({
            scope: inventory.scope,
            memberName: inventory.memberName ?? '',
            sourcePath: inventory.sourcePath ?? '',
            status: inventory.status,
            reasonCode: inventory.reasonCode,
        }));
    const blockedByInvalid = invalidScopes.length > 0;
    const effectiveBindings = blockedByInvalid ? [] : combinedBindings;
    const connectionsInfo = {
        configured: !blockedByInvalid && combinedBindings.length > 0,
        scope: blockedByInvalid ? invalidScopes[0].scope : (scopesConfigured[0] ?? 'squad'),
        effectiveScope: blockedByInvalid ? null : (scopesConfigured[0] ?? null),
        scopesConfigured,
        bindings: effectiveBindings,
        effectiveBindings,
        inventories,
        invalidScopes,
        blockedByInvalid,
    };
    const decisionLog = federation.length
        ? mergeDecisionLogs([decisionsRaw, ...await readMemberFiles('decisions.md')])
        : decisionsRaw;
    const decisions = parseDecisionsMarkdown(decisionLog);
    const { intakeCheckup, councilCheckup } = parseStructuredVerdicts(decisionLog);
    const mappings = parsePrefixMappings(decisionsRaw);
    const histories = await Promise.all(['.copilot-tracking/squad', ...memberRoots]
        .map((root) => readSquadHistory(repoRoot, root, mappings)));
    const completedMilestones = histories.flatMap((history) => history.completedMilestones);
    const deliverableCandidates = histories.flatMap((history) => history.deliverableCandidates);
    if (federation.length) {
        completedMilestones.sort((a, b) => a.at.localeCompare(b.at));
        deliverableCandidates.sort((a, b) => a.at.localeCompare(b.at));
    }

    const activeRoles = Array.isArray(parsedState?.activeRoles) ? parsedState.activeRoles : [];
    const activeMilestones = activeRoles.map((roleName, idx) => {
        const info = describeRolePlainly(roleName);
        return {
            id: `active-${idx}-${info.friendlyName}`,
            status: 'active',
            title: info.milestoneActive,
            detail: `${info.friendlyName} — ${info.roleSummary}`,
        };
    });

    const deliverables = [];
    const seenPaths = new Set();
    for (const item of deliverableCandidates.reverse()) {
        for (const candidate of item.paths) {
            try {
                const { fullPath, relativePath } = await resolveSafeWorkspacePath(repoRoot, candidate);
                const st = await statSafe(fullPath);
                if (!st || !st.isFile()) continue;
                if (seenPaths.has(relativePath)) break;
                seenPaths.add(relativePath);
                const kindInfo = classifyDeliverable(relativePath);
                let previewExcerpt = '';
                if (TEXT_EXTENSIONS.has(path.extname(relativePath).toLowerCase()) && st.size <= 32768) {
                    const rawText = await fs.readFile(fullPath, 'utf8').catch(() => '');
                    previewExcerpt = rawText
                        .replace(/^---[\s\S]*?---/, '')
                        .replace(/<[^>]+>/g, ' ')
                        .replace(/\s+/g, ' ')
                        .trim()
                        .slice(0, 180);
                }
                deliverables.push({
                    id: `deliv-${deliverables.length + 1}`,
                    kind: kindInfo.kind,
                    title: humanizeFileName(relativePath),
                    friendlyType: kindInfo.friendlyType,
                    relativePath,
                    summary: item.summary,
                    previewExcerpt,
                    isPreviewOnly: false,
                });
                break;
            } catch {
                // Ignore unsafe or missing paths
            }
        }
    }

    const preflight = parsedState?.currentRun?.costPreflight ?? {};
    const estCostUsd = Number(parsedState?.currentRun?.estCostUsd ?? 0) || 0;
    const ceilingUsd = typeof preflight.ceilingUsd === 'number' ? preflight.ceilingUsd : null;
    const remainingUsd = typeof preflight.remainingUsd === 'number' ? preflight.remainingUsd : null;

    const initialized = Boolean(parsedState || teamRaw || federation.length);

    return {
        hasSquadState: initialized,
        chosenSquad: {
            initialized,
            profileId: teamInfo.profileId,
            profileTitle: initialized ? teamInfo.profileTitle : 'Selected automatically when you start',
            activePacks: teamInfo.activePacks,
            turn: Number(parsedState?.turn ?? 0) || 0,
            spending: {
                estCostUsd: Math.round(estCostUsd * 100) / 100,
                ceilingUsd,
                remainingUsd: remainingUsd !== null ? Math.round(remainingUsd * 100) / 100 : null,
            },
            members: teamInfo.members,
        },
        connections: connectionsInfo,
        intakeCheckup,
        councilCheckup,
        milestones: [...activeMilestones, ...completedMilestones.slice(-6).map(({ at, ...milestone }) => milestone)],
        decisions,
        deliverables,
    };
}
