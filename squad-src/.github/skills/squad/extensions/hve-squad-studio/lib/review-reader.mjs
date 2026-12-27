// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Squad Implementation Review projection. Reads the versioned review-record.json produced by
// Write-SquadReviewRecord.ps1 (references/review-record.schema.json), legacy Markdown verdicts, and
// HVE Core snapshot-backed reviews. Never writes to source, never publishes, never substitutes a
// live diff for a capture.

import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';

import { canonicalVerdict, parseTables, stripMarkdown, truncate } from './markdown.mjs';
import {
    CORE_REVIEW_ROOT,
    readConfinedBytes,
    readConfinedJson,
    readConfinedText,
    SQUAD_BASE,
    statConfined,
    walkConfinedFiles,
} from './workspace-files.mjs';

export const RECORD_NAME = 'review-record.json';
export const SEVERITIES = Object.freeze(['Critical', 'High', 'Medium', 'Low']);
export const LANES = Object.freeze(['needs-review', 'in-progress', 'reviewed', 'blocked', 'unavailable', 'not-assessed']);

const MAX_REVIEW_BYTES = 2 * 1024 * 1024;
const MAX_DIFF_LINES = 4000;
const SHA_PATTERN = /^[0-9a-f]{7,64}$/i;

export const RECORD_KEYS = Object.freeze({
    root: ['schemaVersion', 'runId', 'topicId', 'reviewId', 'revision', 'origin', 'createdAt', 'source', 'captureRef', 'target', 'observation', 'verdict', 'status', 'reasons', 'trace', 'changeReasons', 'areas', 'omissions', 'findings'],
    source: ['markdownRef', 'markdownDigest', 'historyRef', 'captureRef'],
    captureRef: ['schemaVersion', 'captureId', 'reviewId', 'fingerprint', 'manifestDigest', 'capturedAt', 'manifestRef', 'stateRef', 'stateRevision'],
    target: ['kind', 'id', 'repositoryId', 'baseSha', 'headSha', 'mergeBaseSha', 'selectionFingerprint', 'basis'],
    observation: ['sameTargetId', 'headSha', 'observedAt', 'basis'],
    trace: ['status', 'researchRefs', 'planRefs', 'conditionRefs', 'implementationRefs', 'acceptanceRefs'],
    changeReason: ['id', 'title', 'why', 'fileIds'],
    area: ['id', 'label', 'fileIds', 'paths', 'reason', 'status', 'trace'],
    omission: ['fileId', 'path', 'kind'],
    finding: ['id', 'areaId', 'severity', 'label', 'category', 'pack', 'disposition', 'location', 'anchor'],
    location: ['path', 'line'],
    anchor: ['fileId', 'hunkId', 'side', 'line'],
    reason: ['code', 'message'],
});

function isObject(value) {
    return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

/** Returns a list of contract violations; an empty list means the record is usable. */
export function validateReviewRecord(record) {
    const errors = [];
    const closed = (value, keys, where) => {
        if (!isObject(value)) {
            errors.push(`${where} must be an object`);
            return false;
        }
        for (const key of Object.keys(value)) if (!keys.includes(key)) errors.push(`${where} has unknown key "${key}"`);
        return true;
    };
    const oneOf = (value, allowed, where) => {
        if (!allowed.includes(value)) errors.push(`${where} has an unsupported value`);
    };
    const sha = (value, where) => {
        if (value !== null && value !== undefined && !SHA_PATTERN.test(String(value))) errors.push(`${where} is not a commit id`);
    };
    const list = (value, max, where) => {
        if (!Array.isArray(value) || value.length > max) {
            errors.push(`${where} must be an array of at most ${max}`);
            return [];
        }
        return value;
    };
    const str = (value, where) => {
        if (typeof value !== 'string') errors.push(`${where} must be a string`);
    };
    const optStr = (value, where) => {
        if (value !== null && value !== undefined) str(value, where);
    };
    const strList = (value, where) => {
        if (!Array.isArray(value) || value.some((item) => typeof item !== 'string')) errors.push(`${where} must be a list of strings`);
    };
    const optLine = (value, where) => {
        if (value !== null && value !== undefined && !Number.isInteger(value)) errors.push(`${where} must be a line number`);
    };
    const trace = (value, where) => {
        if (!closed(value, RECORD_KEYS.trace, where)) return;
        oneOf(value.status, ['linked', 'partial', 'not-assessed'], `${where}.status`);
        for (const key of ['researchRefs', 'planRefs', 'conditionRefs', 'implementationRefs', 'acceptanceRefs']) strList(value[key] ?? [], `${where}.${key}`);
    };

    if (!isObject(record)) return ['record must be an object'];
    if (record.schemaVersion !== 1) return [`unsupported schemaVersion ${record.schemaVersion}`];
    closed(record, RECORD_KEYS.root, 'record');
    for (const key of ['reviewId', 'createdAt']) if (typeof record[key] !== 'string' || !record[key]) errors.push(`${key} is required`);
    if (!Number.isInteger(record.revision) || record.revision < 1) errors.push('revision must be a positive integer');
    oneOf(record.origin, ['interactive', 'watch'], 'origin');
    oneOf(record.verdict, [null, 'Pass', 'Pass-With-Findings', 'Fail'], 'verdict');
    oneOf(record.status, ['pending', 'complete', 'incomplete', 'unavailable'], 'status');
    if (closed(record.source, RECORD_KEYS.source, 'source')) {
        str(record.source.markdownRef, 'source.markdownRef');
        str(record.source.markdownDigest, 'source.markdownDigest');
    }
    if (record.captureRef !== null && record.captureRef !== undefined && closed(record.captureRef, RECORD_KEYS.captureRef, 'captureRef')) {
        str(record.captureRef.stateRef, 'captureRef.stateRef');
        str(record.captureRef.manifestDigest, 'captureRef.manifestDigest');
    }
    if (closed(record.target, RECORD_KEYS.target, 'target')) {
        oneOf(record.target.kind, ['pr', 'branch', 'commit', 'worktree', 'selection', 'unknown'], 'target.kind');
        sha(record.target.headSha, 'target.headSha');
        sha(record.target.baseSha, 'target.baseSha');
        optStr(record.target.id, 'target.id');
        optStr(record.target.repositoryId, 'target.repositoryId');
        if (record.target.basis !== undefined) oneOf(record.target.basis, ['captured', 'declared', 'hand-off'], 'target.basis');
    }
    if (record.observation) {
        closed(record.observation, RECORD_KEYS.observation, 'observation');
        sha(record.observation.headSha, 'observation.headSha');
    }
    if (record.trace) trace(record.trace, 'trace');
    for (const item of list(record.reasons ?? [], 20, 'reasons')) {
        if (!closed(item, RECORD_KEYS.reason, 'reasons[]')) continue;
        str(item.code, 'reasons[].code');
        str(item.message, 'reasons[].message');
    }
    for (const item of list(record.changeReasons ?? [], 20, 'changeReasons')) {
        if (!closed(item, RECORD_KEYS.changeReason, 'changeReasons[]')) continue;
        optStr(item.title, 'changeReasons[].title');
        optStr(item.why, 'changeReasons[].why');
        strList(item.fileIds ?? [], 'changeReasons[].fileIds');
    }
    for (const area of list(record.areas, 500, 'areas')) {
        if (!closed(area, RECORD_KEYS.area, 'areas[]')) continue;
        oneOf(area.status, LANES, 'areas[].status');
        str(area.label, 'areas[].label');
        strList(area.fileIds, 'areas[].fileIds');
        strList(area.paths ?? [], 'areas[].paths');
        optStr(area.reason, 'areas[].reason');
        if (area.trace) trace(area.trace, 'areas[].trace');
    }
    for (const item of list(record.omissions ?? [], 2000, 'omissions')) closed(item, RECORD_KEYS.omission, 'omissions[]');
    for (const finding of list(record.findings, 1000, 'findings')) {
        if (!closed(finding, RECORD_KEYS.finding, 'findings[]')) continue;
        oneOf(finding.severity, SEVERITIES, 'findings[].severity');
        str(finding.id, 'findings[].id');
        str(finding.label, 'findings[].label');
        if (finding.location && closed(finding.location, RECORD_KEYS.location, 'findings[].location')) {
            str(finding.location.path, 'findings[].location.path');
            optLine(finding.location.line, 'findings[].location.line');
        }
        if (finding.anchor && closed(finding.anchor, RECORD_KEYS.anchor, 'findings[].anchor')) {
            oneOf(finding.anchor.side, ['old', 'new'], 'findings[].anchor.side');
            str(finding.anchor.fileId, 'findings[].anchor.fileId');
            optLine(finding.anchor.line, 'findings[].anchor.line');
        }
    }
    return errors.slice(0, 20);
}

function normalizeSeverity(value) {
    const match = String(value ?? '').match(/\b(Critical|High|Medium|Low)\b/i);
    return match ? match[1][0].toUpperCase() + match[1].slice(1).toLowerCase() : null;
}

const LOCATION = /((?:[A-Za-z0-9_@.-]+[\\/])*[A-Za-z0-9_@.-]+\.[A-Za-z0-9]{1,8}):(\d+)/;
// Severity summaries ("Critical | 0", "- High: none") are counts, not findings.
const PLACEHOLDER_LABEL = /^(?:\d+(?:\s+(?:findings?|issues?|open|resolved|closed|total|items?|remaining|new))*|none(?:\s+(?:found|identified|observed|recorded))?|no\s+(?:\w+\s+)?(?:findings?|issues?)(?:\s+(?:found|identified))?|n\/?a|nil|zero|[-–—]+)\.?$/i;

// Rereview tables record closure in a status column or the severity cell; only its first clause
// decides, and anything hedged ("partially", "not fixed", "pending") stays open.
const STATUS_HEADER = /^(?:(?:current|final|closeout|resolution)\s+)?(?:status|disposition)\b/;
// "None (0 High, 0 Low)" in a severity cell reports the absence of findings.
const NO_SEVERITY = /^(?:none\b|n\/a\b|nil\b|0\b|[-–—]+\s*$)/i;
const CLOSED_TEXT = /\b(?:fixed|resolved|closed|remediated|withdrawn|dismissed|superseded)\b/i;
const OPEN_TEXT = /\b(?:not|never|unresolved|unfixed|partial(?:ly)?|pending|re-?open(?:ed)?|regress(?:ed|ion)|(?:still|remains?)\s+open|(?:must|should|needs?|to)\s+(?:be\s+)?(?:fixed|resolved|closed|remediated))\b/i;

function recordsClosure(cell) {
    const clause = stripMarkdown(String(cell ?? '').split(/<br\s*\/?>/i)[0]).split(/[.;](?=\s|$)|,/)[0].slice(0, 120);
    return CLOSED_TEXT.test(clause) && !OPEN_TEXT.test(clause.replace(/\bno\s+regressions?\b/gi, ''));
}

// Core's `rejected` and a recorded Markdown closure no longer count as open.
export const isOpenFinding = (finding) => !['rejected', 'resolved'].includes(finding?.disposition);

/** Best-effort findings from a canonical Markdown review; coverage is never inferred from it. */
export function parseReviewMarkdown(markdown) {
    const findings = [];
    const add = (severity, label, text, closed = false) => {
        const clean = stripMarkdown(label);
        if (!clean || PLACEHOLDER_LABEL.test(clean)) return;
        const location = stripMarkdown(text).match(LOCATION);
        findings.push({
            id: `md-${createHash('sha256').update(`${severity}|${label}|${findings.length}`).digest('hex').slice(0, 10)}`,
            severity,
            label: truncate(clean, 300),
            disposition: closed ? 'resolved' : null,
            location: location ? { path: location[1].replace(/\\/g, '/'), line: Number(location[2]) } : null,
            anchor: null,
        });
    };
    for (const table of parseTables(markdown)) {
        const header = table.header.map((cell) => stripMarkdown(cell).toLowerCase());
        const severityIndex = header.findIndex((cell) => cell.includes('severity'));
        if (severityIndex < 0) continue;
        const column = (pattern) => header.findIndex((cell, index) => index !== severityIndex && pattern.test(cell));
        // A summary column beats an ID-like "Finding ID" column.
        const described = column(/issue|description|claim|summary|problem|title|observation|defect/);
        const labelIndex = described >= 0 ? described : column(/finding/);
        // A findings table names a finding or a location; severity legends and count tables do neither.
        if (labelIndex < 0 && column(/file|location|line|path/) < 0) continue;
        const statusIndex = column(STATUS_HEADER);
        for (const row of table.rows) {
            const severity = NO_SEVERITY.test(stripMarkdown(row[severityIndex])) ? null : normalizeSeverity(row[severityIndex]);
            if (!severity) continue;
            const label = row[labelIndex >= 0 ? labelIndex : row.length - 1] || row.join(' ');
            add(severity, label, row.join(' '), recordsClosure((statusIndex >= 0 && row[statusIndex]) || row[severityIndex]));
        }
    }
    for (const match of String(markdown ?? '').matchAll(/^\s*[-*]\s+(?:\*\*)?\[?(Critical|High|Medium|Low)\]?(?:\*\*)?\s*(?::|—|–)\s+(.+)$/gm)) {
        add(match[1], match[2], match[2]);
    }
    const title = markdown?.match(/^#\s+(.+)$/m)?.[1] ?? null;
    return { verdict: canonicalVerdict(markdown), title: title ? truncate(stripMarkdown(title), 140) : null, findings: findings.slice(0, 200) };
}

export async function loadCoreReview(repoRoot, directory) {
    if (!directory || !directory.startsWith(`${CORE_REVIEW_ROOT}/`) || directory.includes('..')) return null;
    const state = await readConfinedJson(repoRoot, `${directory}/review-state.json`);
    if (state?.schemaVersion !== 1 || typeof state.snapshotPath !== 'string') return null;
    if (!/^snapshots\/[A-Za-z0-9._-]+\/snapshot\.json$/.test(state.snapshotPath)) return null;
    const manifestRef = `${directory}/${state.snapshotPath}`;
    const entry = await statConfined(repoRoot, manifestRef);
    if (!entry?.stat.isFile() || entry.stat.size > 8 * 1024 * 1024) return null;
    const bytes = await fs.readFile(entry.fullPath);
    let snapshot;
    try {
        snapshot = JSON.parse(bytes.toString('utf8'));
    } catch {
        return null;
    }
    if (snapshot?.schemaVersion !== 1 || !Array.isArray(snapshot.files)) return null;
    return {
        directory,
        state,
        snapshot,
        manifestRef,
        manifestDigest: `sha256:${createHash('sha256').update(bytes).digest('hex')}`,
    };
}

/** HVE Core's coverage rule: Reviewed only when every reviewer completed and covered every file. */
export function areaStatus(area, workItems = []) {
    const relevant = workItems.filter((item) => item?.required !== false
        && Array.isArray(item.areaIds) && item.areaIds.includes(area.id)
        && !['context', 'investigation'].includes(item.perspective));
    if (!relevant.length) return 'not-assessed';
    const has = (status) => relevant.some((item) => item.status === status);
    if (has('stale')) return 'needs-review';
    if (has('blocked')) return 'blocked';
    if (has('unavailable')) return 'unavailable';
    if (has('skipped')) return 'not-assessed';
    const covered = relevant.every(({ perspective }) => (area.fileIds ?? []).every((fileId) =>
        relevant.some((item) => item.perspective === perspective && item.fileIds?.includes(fileId))));
    if (covered && relevant.every((item) => item.status === 'completed')) return 'reviewed';
    return relevant.some((item) => item.status !== 'pending') ? 'in-progress' : 'needs-review';
}

const TARGET_KINDS = Object.freeze({ pr: 'pr', branch: 'branch', commit: 'commit', local: 'worktree', selected: 'selection' });

/** Maps HVE Core parent state + snapshot onto the Studio review view. */
export function normalizeCore(capture) {
    const { state, snapshot } = capture;
    const files = new Map(snapshot.files.map((file) => [file.id, file]));
    const pathOf = (id) => files.get(id)?.newPath ?? files.get(id)?.oldPath ?? String(id);
    const changeReasons = (state.reasons ?? []).slice(0, 9).map((reason) => ({
        id: String(reason.id ?? ''),
        title: truncate(reason.title, 100),
        why: truncate(reason.why, 400),
        fileIds: reason.fileIds ?? [],
    }));
    let areas = (state.areas ?? []).map((area) => {
        const fileIds = area.fileIds ?? [];
        const reason = changeReasons.find((item) => item.fileIds.some((id) => fileIds.includes(id)));
        return {
            id: String(area.id),
            label: truncate(area.title || area.id, 160),
            fileIds,
            paths: fileIds.map(pathOf),
            reason: reason?.why ?? (area.summary ? truncate(area.summary, 400) : null),
            status: areaStatus(area, state.workItems ?? []),
        };
    });
    if (!areas.length) {
        const fileIds = snapshot.files.map((file) => file.id);
        areas = [{ id: 'captured', label: 'Captured files', fileIds, paths: fileIds.map(pathOf), reason: null, status: 'not-assessed' }];
    }
    const areaFor = (fileId) => areas.find((area) => area.fileIds.includes(fileId))?.id ?? null;
    const findings = (state.findings ?? []).map((finding, index) => {
        const anchor = (finding.anchors ?? []).find((item) => ['old', 'new'].includes(item?.side) && Number.isInteger(item.startLine));
        const fileId = anchor?.fileId ?? finding.anchors?.[0]?.fileId ?? null;
        return {
            id: String(finding.id ?? `core-${index}`),
            areaId: fileId ? areaFor(fileId) : null,
            severity: normalizeSeverity(finding.severity) ?? 'Low',
            label: truncate(finding.claim, 300),
            category: finding.vector ?? null,
            pack: null,
            disposition: finding.disposition ?? null,
            location: fileId ? { path: pathOf(fileId), line: anchor?.startLine ?? null } : null,
            anchor: anchor ? { fileId, hunkId: anchor.hunkId, side: anchor.side, line: anchor.startLine } : null,
        };
    });
    const omissions = snapshot.files.filter((file) => file.omission).map((file) => ({
        fileId: file.id, path: pathOf(file.id), kind: /budget/i.test(file.omission) ? 'capped' : 'unsupported',
    }));
    const target = snapshot.target ?? {};
    return {
        status: state.status === 'completed' ? 'complete' : state.status === 'incomplete' ? 'incomplete' : 'pending',
        coreOutcome: state.outcome ?? null,
        target: {
            kind: TARGET_KINDS[target.kind] ?? 'unknown',
            id: String(target.provider?.id ?? target.provider?.number ?? target.head ?? target.kind ?? ''),
            baseSha: SHA_PATTERN.test(target.base ?? '') ? target.base : null,
            headSha: SHA_PATTERN.test(target.head ?? '') ? target.head : null,
            mergeBaseSha: SHA_PATTERN.test(target.mergeBase ?? '') ? target.mergeBase : null,
        },
        areas,
        findings,
        omissions,
        changeReasons,
    };
}

export function runGit(repoRoot, args) {
    return new Promise((resolve) => {
        execFile('git', ['-C', repoRoot, ...args], { timeout: 5000, windowsHide: true, maxBuffer: 1024 * 1024 }, (error, stdout) => {
            resolve({ code: error ? (typeof error.code === 'number' ? error.code : 128) : 0, stdout: String(stdout ?? '').trim() });
        });
    });
}

const CAPTURE_SKEW_MS = 1000;
const MAX_FRESHNESS_FILES = 500;
const OUTSIDE_TRACKING = Object.freeze(['--', '.', ':(exclude).copilot-tracking']);

const nulList = (stdout) => String(stdout ?? '').split('\0').filter((name) => name && !name.startsWith('.copilot-tracking/'));
const nameList = (names) => `${names.slice(0, 4).join(', ')}${names.length > 4 ? '…' : ''}`;

async function uncommittedPaths(repoRoot, git) {
    const [tracked, untracked] = await Promise.all([
        git(repoRoot, ['diff', '--name-only', '-z', 'HEAD', ...OUTSIDE_TRACKING]),
        git(repoRoot, ['ls-files', '--others', '--exclude-standard', '-z', ...OUTSIDE_TRACKING]),
    ]);
    if (tracked.code !== 0 || untracked.code !== 0) return null;
    return [...new Set([...nulList(tracked.stdout), ...nulList(untracked.stdout)])];
}

async function modifiedAfter(repoRoot, name, since) {
    const entry = await statConfined(repoRoot, name);
    return Boolean(entry) && entry.stat.mtimeMs > since + CAPTURE_SKEW_MS;
}

/** Working-tree reviews: captured files touched after the capture are stale; other edits are unreviewed. */
async function localChanges(repoRoot, capture, git) {
    const since = Date.parse(capture.snapshot.capturedAt ?? '');
    const uncommitted = await uncommittedPaths(repoRoot, git);
    if (!Number.isFinite(since) || uncommitted === null) return null;
    const changed = [];
    const unreviewed = [];
    const captured = new Set();
    for (const file of capture.snapshot.files.slice(0, MAX_FRESHNESS_FILES)) {
        const name = file.newPath ?? file.oldPath;
        captured.add(name);
        if (/symbolic link|submodule/i.test(file.omission ?? '')) continue;
        const exists = Boolean(await statConfined(repoRoot, name));
        if (file.status === 'D' ? exists : !exists || await modifiedAfter(repoRoot, name, since)) changed.push(name);
    }
    const target = capture.snapshot.target ?? {};
    if (target.kind === 'selected') return { changed, unreviewed };
    for (const name of uncommitted) {
        if (captured.has(name)) continue;
        if (await modifiedAfter(repoRoot, name, since)) changed.push(name);
        else unreviewed.push(name);
    }
    // A staged-only or unstaged-only capture never saw the other half of the working tree.
    if (target.localMode === 'staged' || target.localMode === 'unstaged') {
        const other = await git(repoRoot, ['diff', '--name-only', '-z', ...(target.localMode === 'unstaged' ? ['--cached'] : []), ...OUTSIDE_TRACKING]);
        if (other.code !== 0) return null;
        for (const name of nulList(other.stdout)) if (!unreviewed.includes(name)) unreviewed.push(name);
    }
    return { changed, unreviewed };
}

/**
 * Local, read-only freshness. "Fresh" requires an intact capture and nothing changed since it. A
 * remote PR head is never fetched, so a matching local HEAD is reported only as such.
 */
export async function checkFreshness(repoRoot, view, capture, git = runGit) {
    const kind = view.target?.kind;
    const sha = view.target?.headSha ?? view.observation?.headSha ?? null;
    const declared = view.target?.basis === 'declared';
    const basis = !view.target?.headSha || view.target.basis === 'hand-off'
        ? 'HEAD recorded at hand-off'
        : declared ? 'declared reviewed commit' : 'reviewed commit';
    const checkedAt = new Date().toISOString();
    const result = (state, detail) => ({ state, detail, checkedAt, sha });
    if (!sha || !SHA_PATTERN.test(sha)) return result('unknown', 'No reviewed head was recorded.');
    if (kind === 'commit' && capture) return result('fresh', 'A specific commit was reviewed; checkout changes do not alter it.');
    const head = await git(repoRoot, ['rev-parse', '--verify', 'HEAD']);
    if (head.code !== 0) return result('unknown', 'Git HEAD could not be read.');
    if (head.stdout !== sha) {
        const ancestor = await git(repoRoot, ['merge-base', '--is-ancestor', sha, head.stdout]);
        if (ancestor.code !== 0) return result('unknown', `The current branch does not contain the ${basis}.`);
        const count = await git(repoRoot, ['rev-list', '--count', `${sha}..${head.stdout}`]);
        return result('stale', `The repository moved ${count.stdout || 'some'} commit(s) past the ${basis}.`);
    }
    if (!capture) {
        // A declared commit range is only unchanged when nothing is left uncommitted on top of it.
        if (declared && view.target.baseSha && view.target.baseSha !== sha) {
            const uncommitted = await uncommittedPaths(repoRoot, git);
            if (uncommitted?.length === 0) return result('fresh', `HEAD matches the ${basis} and the working tree is clean.`);
        }
        return result('unknown', `HEAD matches the ${basis}, but without an intact captured diff Studio cannot tell whether the reviewed files changed.`);
    }
    if (kind === 'worktree' || kind === 'selection') {
        const changes = await localChanges(repoRoot, capture, git);
        if (!changes) return result('unknown', 'Working-tree changes could not be compared with the capture.');
        if (changes.changed.length) return result('stale', `Files changed since review: ${nameList(changes.changed)}`);
        if (changes.unreviewed.length) return result('unknown', `Uncommitted changes outside this review: ${nameList(changes.unreviewed)}`);
        return result('fresh', 'Reviewed files are unchanged since the capture.');
    }
    const uncommitted = await uncommittedPaths(repoRoot, git);
    if (uncommitted === null) return result('unknown', 'Working-tree state could not be read.');
    const captured = new Set(capture.snapshot.files.map((file) => file.newPath ?? file.oldPath));
    const touched = uncommitted.filter((name) => captured.has(name));
    if (kind === 'branch' && touched.length) return result('stale', `Reviewed files have uncommitted edits: ${nameList(touched)}`);
    const note = uncommitted.length ? ' Uncommitted local changes were not reviewed.' : '';
    return result('fresh', `${kind === 'pr' ? 'Local HEAD matches the reviewed commit. The remote PR head was not checked.' : `HEAD matches the ${basis}.`}${note}`);
}

function countSeverities(findings) {
    const counts = { Critical: 0, High: 0, Medium: 0, Low: 0, closed: 0 };
    for (const finding of findings) counts[isOpenFinding(finding) ? finding.severity : 'closed'] += 1;
    return counts;
}

async function modifiedAt(repoRoot, relative) {
    const entry = await statConfined(repoRoot, relative);
    return entry ? entry.stat.mtime.toISOString() : null;
}

/** Lists review records, legacy verdict Markdown and unbound Core reviews for one squad root. */
export async function listReviews(repoRoot, rootPath) {
    const files = rootPath
        ? await walkConfinedFiles(repoRoot, `${rootPath}/reviews`, { maxDepth: 3, filter: (name) => name === RECORD_NAME || name.endsWith('.md') })
        : [];
    if (rootPath === SQUAD_BASE) {
        const shared = await walkConfinedFiles(repoRoot, '.copilot-tracking/reviews', { maxDepth: 3, filter: (name) => name.endsWith('.md') });
        files.push(...shared.filter((file) => !file.startsWith(`${CORE_REVIEW_ROOT}/`)));
    }

    const records = [];
    const boundMarkdown = new Set();
    const boundCore = new Set();
    const outdated = new Set();
    for (const file of files.filter((item) => item.endsWith(`/${RECORD_NAME}`))) {
        const record = await readConfinedJson(repoRoot, file, MAX_REVIEW_BYTES);
        const errors = record ? validateReviewRecord(record) : ['unreadable record'];
        if (errors.length) {
            records.push({ key: `record:${file}`, type: 'record', title: file, verdict: null, status: 'unsupported', error: errors[0], counts: countSeverities([]), reviewedAt: await modifiedAt(repoRoot, file) });
            continue;
        }
        const markdown = await readConfinedBytes(repoRoot, record.source.markdownRef, MAX_REVIEW_BYTES);
        const title = path.posix.basename(record.source.markdownRef, '.md');
        if (markdown === null) {
            records.push({ key: `record:${file}`, type: 'record', title, verdict: null, status: 'unsupported', error: 'The review Markdown no longer exists.', counts: countSeverities([]), reviewedAt: record.createdAt, markdownRef: record.source.markdownRef });
            continue;
        }
        // A rewritten review must not be shown with the verdict of the record made for its old text.
        if (`sha256:${createHash('sha256').update(markdown).digest('hex')}` !== record.source.markdownDigest) {
            outdated.add(record.source.markdownRef);
            continue;
        }
        boundMarkdown.add(record.source.markdownRef);
        if (record.captureRef?.stateRef) boundCore.add(path.posix.dirname(record.captureRef.stateRef));
        const { target } = record;
        records.push({
            key: `record:${file}`,
            type: 'record',
            title,
            targetKey: target.kind === 'unknown' ? null : `${target.kind}|${target.repositoryId}|${target.id}`,
            verdict: record.verdict,
            status: record.status,
            origin: record.origin,
            counts: countSeverities(record.findings),
            reviewedAt: record.createdAt,
            markdownRef: record.source.markdownRef,
        });
    }
    // A rewritten review keeps one row: the newest record wins.
    const latestByMarkdown = new Map();
    for (const item of records) {
        const id = item.markdownRef ?? item.key;
        if (!latestByMarkdown.has(id) || item.reviewedAt > latestByMarkdown.get(id).reviewedAt) latestByMarkdown.set(id, item);
    }
    const items = [...latestByMarkdown.values()];
    for (const reference of boundMarkdown) outdated.delete(reference);
    for (const reference of outdated) if (!files.includes(reference)) files.push(reference);

    for (const file of files.filter((item) => item.endsWith('.md') && !boundMarkdown.has(item))) {
        const text = await readConfinedText(repoRoot, file, MAX_REVIEW_BYTES);
        if (!canonicalVerdict(text) && !outdated.has(file)) continue;
        const parsed = parseReviewMarkdown(text);
        items.push({
            key: `markdown:${file}`,
            type: 'markdown',
            title: path.posix.basename(file, '.md'),
            outdated: outdated.has(file),
            verdict: parsed.verdict,
            status: 'unavailable',
            counts: countSeverities(parsed.findings),
            reviewedAt: await modifiedAt(repoRoot, file),
        });
    }

    const states = await walkConfinedFiles(repoRoot, CORE_REVIEW_ROOT, { maxDepth: 3, filter: (name) => name === 'review-state.json' });
    for (const stateFile of states.slice(-40)) {
        const directory = path.posix.dirname(stateFile);
        if (boundCore.has(directory)) continue;
        const capture = await loadCoreReview(repoRoot, directory);
        if (!capture) continue;
        const normalized = normalizeCore(capture);
        items.push({
            key: `core:${directory}`,
            type: 'core',
            title: path.posix.basename(directory),
            verdict: null,
            status: normalized.status,
            coreOutcome: normalized.coreOutcome,
            counts: countSeverities(normalized.findings),
            reviewedAt: capture.snapshot.capturedAt ?? null,
        });
    }
    return items.sort((a, b) => String(b.reviewedAt).localeCompare(String(a.reviewedAt))).slice(0, 60);
}

function areaFiles(areas, capture) {
    const files = new Map((capture?.snapshot.files ?? []).map((file) => [file.id, file]));
    return areas.map((area) => ({
        ...area,
        files: area.fileIds.map((id, index) => {
            const file = files.get(id);
            return {
                fileId: id,
                path: file?.newPath ?? file?.oldPath ?? area.paths?.[index] ?? id,
                status: file?.status ?? null,
                omission: file?.omission ?? null,
            };
        }),
    }));
}

async function loadReviewContext(repoRoot, rootPath, key) {
    const item = (await listReviews(repoRoot, rootPath)).find((entry) => entry.key === key);
    if (!item) throw Object.assign(new Error('That review is not part of the selected squad.'), { status: 404 });
    const reference = key.slice(key.indexOf(':') + 1);
    if (item.type === 'core') return { item, capture: await loadCoreReview(repoRoot, reference), record: null, reference };
    if (item.type === 'markdown') return { item, capture: null, record: null, reference };
    if (item.status === 'unsupported') return { item, capture: null, record: null, reference };
    const record = await readConfinedJson(repoRoot, reference, MAX_REVIEW_BYTES);
    let capture = record.captureRef?.stateRef ? await loadCoreReview(repoRoot, path.posix.dirname(record.captureRef.stateRef)) : null;
    let captureStatus = record.captureRef ? 'bound' : 'none';
    if (record.captureRef && !capture) captureStatus = 'missing';
    else if (capture && capture.manifestDigest !== record.captureRef.manifestDigest) {
        captureStatus = 'changed';
        capture = null;
    }
    return { item, capture, record, reference, captureStatus };
}

export async function getReview(repoRoot, rootPath, key, { marks = {}, git = runGit } = {}) {
    const context = await loadReviewContext(repoRoot, rootPath, key);
    const { item, capture, record, reference } = context;
    let view;
    if (item.status === 'unsupported') {
        view = { verdict: null, status: 'unavailable', reasons: [{ code: 'unsupported-record', message: item.error }], target: { kind: 'unknown' }, areas: [], findings: [], omissions: [], changeReasons: [], captureStatus: 'none' };
    } else if (record) {
        view = {
            verdict: record.verdict,
            status: record.status,
            origin: record.origin,
            revision: record.revision,
            runId: record.runId,
            createdAt: record.createdAt,
            reasons: record.reasons ?? [],
            target: record.target,
            observation: record.observation ?? null,
            trace: record.trace ?? { status: 'not-assessed', researchRefs: [], planRefs: [], conditionRefs: [], implementationRefs: [] },
            changeReasons: record.changeReasons ?? [],
            areas: record.areas,
            omissions: record.omissions ?? [],
            findings: record.findings,
            source: record.source,
            captureStatus: context.captureStatus,
        };
    } else if (item.type === 'markdown') {
        const parsed = parseReviewMarkdown(await readConfinedText(repoRoot, reference, MAX_REVIEW_BYTES));
        const paths = [...new Set(parsed.findings.map((finding) => finding.location?.path).filter(Boolean))];
        view = {
            verdict: parsed.verdict,
            status: 'unavailable',
            reasons: [item.outdated
                ? { code: 'record-outdated', message: 'The review changed after its Studio record was written, so coverage, captured diff and freshness are unavailable.' }
                : { code: 'no-record', message: 'Legacy Markdown review: coverage, captured diff and freshness are unavailable.' }],
            target: { kind: 'unknown' },
            areas: paths.map((file, index) => ({ id: `file-${index}`, label: file, fileIds: [], paths: [file], reason: null, status: 'not-assessed' })),
            findings: parsed.findings,
            omissions: [],
            changeReasons: [],
            source: { markdownRef: reference },
            captureStatus: 'none',
        };
    } else {
        if (!capture) throw Object.assign(new Error('The captured review could not be read.'), { status: 404 });
        view = { ...normalizeCore(capture), verdict: null, origin: 'core', reasons: [], captureStatus: 'bound', source: {} };
    }
    view.trace ??= { status: 'not-assessed', researchRefs: [], planRefs: [], conditionRefs: [], implementationRefs: [] };
    view.freshness = view.status === 'unavailable' && !view.target?.headSha && !view.observation?.headSha
        ? { state: 'unknown', detail: 'No reviewed head was recorded.', checkedAt: new Date().toISOString(), sha: null }
        : await checkFreshness(repoRoot, view, capture, git);
    view.areas = areaFiles(view.areas, capture);
    view.diffAvailable = Boolean(capture);
    view.coreStateRef = capture ? `${capture.directory}/review-state.json` : null;
    view.discussion = (capture?.snapshot.discussion?.items ?? []).slice(0, 40).map((entry) => ({
        author: truncate(entry.author, 80),
        body: truncate(entry.body, 600),
        path: entry.path ?? entry.originalPath ?? null,
        line: entry.line ?? entry.originalLine ?? null,
        resolution: entry.resolution ?? entry.resolutionState ?? 'unknown',
    }));
    view.perspectives = (capture?.state.reviewers ?? []).map((entry) => ({
        perspective: entry.perspective,
        decision: entry.decision,
        reason: truncate(entry.reason, 200),
    }));
    view.findings = view.findings.map((finding) => ({ ...finding, ...(marks[`${key}::${finding.id}`] ?? {}) }));
    return { key, type: item.type, title: item.title, coreOutcome: view.coreOutcome ?? item.coreOutcome ?? null, ...view };
}

export async function getCapturedDiff(repoRoot, rootPath, key, fileId) {
    const { capture } = await loadReviewContext(repoRoot, rootPath, key);
    if (!capture) throw Object.assign(new Error('No intact captured diff is bound to this review.'), { status: 404 });
    const file = capture.snapshot.files.find((entry) => entry.id === fileId);
    if (!file) throw Object.assign(new Error('That file is not part of the captured review.'), { status: 404 });
    const base = { fileId, path: file.newPath ?? file.oldPath, oldPath: file.oldPath, status: file.status, capturedAt: capture.snapshot.capturedAt };
    if (file.omission || !/^snapshots\/[A-Za-z0-9._-]+\/files\/[A-Za-z0-9._-]+\.json$/.test(file.evidencePath ?? '')) {
        return { ...base, lines: [], omission: file.omission ?? 'No captured text for this file.' };
    }
    const evidence = await readConfinedJson(repoRoot, `${capture.directory}/${file.evidencePath}`);
    if (!Array.isArray(evidence?.lines)) return { ...base, lines: [], omission: 'Captured evidence could not be read.' };
    return {
        ...base,
        omission: null,
        truncated: evidence.lines.length > MAX_DIFF_LINES,
        lines: evidence.lines.slice(0, MAX_DIFF_LINES).map((line) => ({
            kind: line.kind, oldLine: line.oldLine, newLine: line.newLine, text: String(line.text ?? '').slice(0, 2000),
        })),
    };
}

// Re-reviews of one subject usually only add a revision suffix (…-review-v3, …-revalidation).
const reviewSeries = (title) => String(title).toLowerCase().replace(/(?:[-_ ](?:v\d+|r\d+|re-?review|revalidation|rerun|follow-?up))+$/, '');

/** Unseen Critical/High findings of open reviews feed the Needs You list. */
export async function unseenSevereFindings(repoRoot, rootPath, marks = {}, limit = 12) {
    // Newest first: a passing review supersedes only older reviews of the same series or target.
    const cleared = new Set();
    const items = [];
    for (const item of await listReviews(repoRoot, rootPath)) {
        // Unbound Core reviews are workspace-wide, so a member squad never claims them.
        if (item.type === 'core' && rootPath !== SQUAD_BASE) continue;
        const subjects = [`series:${reviewSeries(item.title)}`, item.targetKey].filter(Boolean);
        if (item.verdict === 'Pass') {
            for (const subject of subjects) cleared.add(subject);
            continue;
        }
        if (subjects.some((subject) => cleared.has(subject))) continue;
        if (item.status !== 'unsupported' && (item.counts.Critical || item.counts.High)) items.push(item);
        if (items.length >= 3) break;
    }
    const results = [];
    for (const item of items) {
        const reference = item.key.slice(item.key.indexOf(':') + 1);
        let findings = [];
        if (item.type === 'record') findings = (await readConfinedJson(repoRoot, reference, MAX_REVIEW_BYTES))?.findings ?? [];
        else if (item.type === 'markdown') findings = parseReviewMarkdown(await readConfinedText(repoRoot, reference, MAX_REVIEW_BYTES)).findings;
        else {
            const capture = await loadCoreReview(repoRoot, reference);
            findings = capture ? normalizeCore(capture).findings : [];
        }
        for (const finding of findings) {
            if (!['Critical', 'High'].includes(finding.severity) || !isOpenFinding(finding)) continue;
            if (marks[`${item.key}::${finding.id}`]?.seen) continue;
            results.push({ reviewKey: item.key, id: finding.id, severity: finding.severity, label: finding.label });
            if (results.length >= limit) return results;
        }
    }
    return results;
}
