// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Confined, bounded, read-only access to workspace records. Links and reparse points are refused.

import fs from 'node:fs/promises';
import path from 'node:path';

import { resolveSafeWorkspacePath } from './state-reader.mjs';

export const MAX_RECORD_BYTES = 8 * 1024 * 1024;
export const SQUAD_BASE = '.copilot-tracking/squad';
export const CORE_REVIEW_ROOT = '.copilot-tracking/reviews/code-reviews';

export async function statConfined(repoRoot, relativePath) {
    try {
        const { fullPath, relativePath: safe } = await resolveSafeWorkspacePath(repoRoot, relativePath);
        const stat = await fs.lstat(fullPath);
        if (stat.isSymbolicLink()) return null;
        return { stat, fullPath, relativePath: safe };
    } catch {
        return null;
    }
}

export async function readConfinedBytes(repoRoot, relativePath, maxBytes = MAX_RECORD_BYTES) {
    const entry = await statConfined(repoRoot, relativePath);
    if (!entry || !entry.stat.isFile() || entry.stat.size > maxBytes) return null;
    try {
        return await fs.readFile(entry.fullPath);
    } catch {
        return null;
    }
}

export async function readConfinedText(repoRoot, relativePath, maxBytes = MAX_RECORD_BYTES) {
    const bytes = await readConfinedBytes(repoRoot, relativePath, maxBytes);
    return bytes === null ? null : bytes.toString('utf8');
}

export async function readConfinedJson(repoRoot, relativePath, maxBytes = MAX_RECORD_BYTES) {
    const text = await readConfinedText(repoRoot, relativePath, maxBytes);
    if (text === null) return null;
    try {
        return JSON.parse(text.replace(/^\uFEFF/, ''));
    } catch {
        return null;
    }
}

export async function listConfinedDir(repoRoot, relativePath) {
    const entry = await statConfined(repoRoot, relativePath);
    if (!entry || !entry.stat.isDirectory()) return [];
    try {
        const entries = await fs.readdir(entry.fullPath, { withFileTypes: true });
        return entries.filter((item) => !item.isSymbolicLink()).sort((a, b) => a.name.localeCompare(b.name));
    } catch {
        return [];
    }
}

/** Lists workspace-relative files below a directory with depth and count bounds. */
export async function walkConfinedFiles(repoRoot, relativeDir, { maxDepth = 3, limit = 300, filter = () => true } = {}) {
    const results = [];
    async function visit(dir, depth) {
        if (depth > maxDepth || results.length >= limit) return;
        for (const item of await listConfinedDir(repoRoot, dir)) {
            if (results.length >= limit) return;
            const child = `${dir}/${item.name}`;
            if (item.isDirectory()) await visit(child, depth + 1);
            else if (item.isFile() && filter(item.name)) results.push(child);
        }
    }
    await visit(relativeDir.replace(/\/+$/, ''), 1);
    return results;
}

export function toRepoRelative(repoRoot, baseRelative, reference) {
    const cleaned = String(reference ?? '').trim().replace(/\\/g, '/').replace(/[#?].*$/, '');
    if (!cleaned || cleaned.startsWith('/') || /^[A-Za-z][A-Za-z0-9+.-]*:/.test(cleaned)) return null;
    const joined = cleaned.startsWith('.copilot-tracking/') || cleaned.startsWith('docs/') || cleaned.startsWith('outputs/')
        ? cleaned
        : path.posix.join(baseRelative, cleaned);
    const normalized = path.posix.normalize(joined);
    return normalized.startsWith('..') ? null : normalized;
}
