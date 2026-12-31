// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Minimal parsing helpers for the Markdown squad records Mission Control reads.

export const TIMESTAMP_PATTERN = /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?/;

/** Splits on headings of exactly `level` hashes, ignoring headings inside code fences. */
export function splitSections(markdown, level = 2) {
    const marker = `${'#'.repeat(level)} `;
    const sections = [];
    let current = null;
    let fence = null;
    for (const line of String(markdown ?? '').split(/\r?\n/)) {
        const fenceMatch = line.match(/^\s*(`{3,}|~{3,})/);
        if (fenceMatch) {
            if (!fence) fence = fenceMatch[1];
            else if (fenceMatch[1].startsWith(fence[0]) && fenceMatch[1].length >= fence.length) fence = null;
        }
        if (!fence && line.startsWith(marker)) {
            current = { heading: line.slice(marker.length).trim(), body: [] };
            sections.push(current);
        } else if (current) {
            current.body.push(line);
        }
    }
    return sections.map((section) => ({ heading: section.heading, body: section.body.join('\n') }));
}

/** Reads a `* Name: value` bullet (bold name tolerated). */
export function bulletField(body, name) {
    const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const match = String(body ?? '').match(new RegExp(`^[*-]\\s+(?:\\*\\*)?${escaped}(?:\\*\\*)?\\s*:\\s*(.*)$`, 'im'));
    return match ? match[1].trim() : '';
}

function splitRow(line) {
    return line
        .trim()
        .replace(/^\|/, '')
        .replace(/\|$/, '')
        .split(/(?<!\\)\|/)
        .map((cell) => cell.replace(/\\\|/g, '|').trim());
}

/** Returns every pipe table as `{ header: string[], rows: string[][] }`. */
export function parseTables(markdown) {
    const tables = [];
    let table = null;
    for (const line of String(markdown ?? '').split(/\r?\n/)) {
        const trimmed = line.trim();
        if (trimmed.startsWith('|') && trimmed.endsWith('|') && trimmed.length > 1) {
            const cells = splitRow(trimmed);
            if (!table) {
                table = { header: cells, rows: [] };
            } else if (!cells.every((cell) => /^:?-{2,}:?$/.test(cell) || cell === '')) {
                table.rows.push(cells);
            }
        } else if (table) {
            tables.push(table);
            table = null;
        }
    }
    if (table) tables.push(table);
    return tables;
}

/** Maps table rows to objects keyed by lower-cased header names. */
export function tableRecords(table) {
    if (!table) return [];
    const keys = table.header.map((cell) => stripMarkdown(cell).toLowerCase());
    return table.rows.map((row) => Object.fromEntries(keys.map((key, index) => [key, row[index] ?? ''])));
}

export function stripMarkdown(value) {
    return String(value ?? '')
        .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
        .replace(/[*`]+/g, '')
        .trim();
}

/** The squad review verdict: exactly one canonical top-level line, otherwise null. */
export function canonicalVerdict(markdown) {
    const matches = [...String(markdown ?? '').matchAll(/^Verdict:[ \t]*(Pass-With-Findings|Pass|Fail)[ \t]*\r?$/gm)];
    return matches.length === 1 ? matches[0][1] : null;
}

export function truncate(value, max = 240) {
    const text = String(value ?? '').replace(/\s+/g, ' ').trim();
    return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

export function headingSlug(heading) {
    return String(heading ?? '')
        .toLowerCase()
        .replace(/[^\p{L}\p{N}\s-]/gu, '')
        .trim()
        .replace(/\s+/g, '-');
}

/**
 * The `from → to` lines a federation promotion records (with or without the script's `Prefix mapping:`
 * label), longest prefix first.
 */
export function parsePrefixMappings(markdown) {
    const line = /^[*-]\s+(?:Prefix mapping:\s+)?`?(\.copilot-tracking\/[^`\s]*\/)`?\s*(?:→|->)\s*`?(\.copilot-tracking\/squad\/members\/[^`\s]*\/)`?/gm;
    return [...String(markdown ?? '').matchAll(line)]
        .map(([, from, to]) => ({ from, to }))
        .sort((a, b) => b.from.length - a.from.length);
}

/** Where a path recorded before a promotion may now live; append-only history keeps the old path. */
export function movedPaths(relativePath, mappings) {
    return mappings
        .filter(({ from, to }) => relativePath.startsWith(from) && !relativePath.startsWith(to))
        .map(({ from, to }) => to + relativePath.slice(from.length));
}
