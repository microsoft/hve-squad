// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Execution and consumption projection from Squad's native ledger, journal and history.
// Exposes metadata, counts, durations, models and artifact links only; no prompts or payloads.

import { parseTables, splitSections, stripMarkdown, tableRecords } from './markdown.mjs';
import { findRosterRow, parseRoster, readPromotionMappings, readRootHistory, resolveDeliverable } from './mission-workspace.mjs';
import { listConfinedDir, readConfinedJson, readConfinedText } from './workspace-files.mjs';

function toNumber(value) {
    const cleaned = stripMarkdown(value).replace(/[$,~\s]/g, '');
    if (!cleaned) return null;
    const number = Number(cleaned);
    return Number.isFinite(number) ? number : null;
}

function column(row, pattern) {
    const key = Object.keys(row).find((name) => pattern.test(name));
    return key ? row[key] : '';
}

export function parseLedger(markdown) {
    if (!markdown) return null;
    const section = (prefix) => splitSections(markdown, 2).find((item) => item.heading.toLowerCase().startsWith(prefix))?.body ?? '';
    const attribution = tableRecords(parseTables(section('attribution'))[0]).map((row) => ({
        role: stripMarkdown(row.role),
        agent: stripMarkdown(row.agent),
        model: stripMarkdown(row.model),
        modelSource: stripMarkdown(column(row, /model source/)),
        pricedAs: stripMarkdown(column(row, /priced/)),
        tier: stripMarkdown(row.tier),
    }));
    const rows = tableRecords(parseTables(section('usage'))[0]).map((row) => ({
        role: stripMarkdown(row.role),
        turns: toNumber(column(row, /^(turns|requests)$/)),
        input: toNumber(column(row, /^in(put)? tokens$/)),
        cacheRead: toNumber(column(row, /^cached/)),
        cacheWrite: toNumber(column(row, /^cache w/)),
        output: toNumber(column(row, /^out(put)? tokens$/)),
        costUsd: toNumber(column(row, /cost/)),
        credits: toNumber(column(row, /credits/)),
        basis: stripMarkdown(row.basis),
    }));
    const total = rows.find((row) => /^total$/i.test(row.role)) ?? null;
    const usage = rows.filter((row) => !/^total$/i.test(row.role));
    const bases = new Set(usage.map((row) => row.basis).filter(Boolean));
    const exactCount = [...bases].filter((basis) => basis === 'exact-native').length;
    return {
        runId: markdown.match(/^# Squad Consumption Ledger \(Run: ([^)\r\n]+)\)/m)?.[1] ?? null,
        basis: !bases.size ? 'unknown' : exactCount === bases.size ? 'exact' : exactCount === 0 ? 'estimated' : 'mixed',
        asOf: markdown.match(/\bas of\s+(\d{4}-\d{2}-\d{2}T[\d:.]+(?:Z|[+-]\d{2}:\d{2}))/i)?.[1] ?? null,
        attribution,
        usage,
        total,
        unitEconomics: tableRecords(parseTables(section('unit economics'))[0]).map((row) => ({
            measure: stripMarkdown(row.measure), value: stripMarkdown(row.value), label: stripMarkdown(row.label),
        })),
        notes: [...markdown.matchAll(/^.*\bNOTE:\s*(.+)$/gm)].slice(0, 6).map((match) => match[1].trim().slice(0, 240)),
    };
}

export function summarizeJournal(journal) {
    if (journal?.schemaVersion !== 1 || !Array.isArray(journal.sessions)) return null;
    const through = journal.sessions.map((session) => String(session?.through ?? '')).filter(Boolean).sort().at(-1) ?? null;
    return { sessions: journal.sessions.length, through };
}

export function costCeiling(preflight) {
    if (!preflight) return { state: 'unavailable' };
    const ceiling = Number(preflight.ceilingUsd);
    if (preflight.ceilingUsd === null || preflight.ceilingUsd === undefined || !Number.isFinite(ceiling) || ceiling <= 0) {
        return { state: 'not-configured', reason: preflight.reason ?? null };
    }
    const spent = Number(preflight.evaluatedSpendUsd ?? 0);
    return {
        state: preflight.decision ?? 'unknown',
        ceilingUsd: ceiling,
        spentUsd: spent,
        admissionUsd: Number(preflight.admissionCostUsd ?? 0),
        remainingUsd: preflight.remainingUsd ?? null,
        percent: Math.min(100, Math.max(0, Math.round((spent / ceiling) * 100))),
        confidence: preflight.confidence ?? null,
        basis: preflight.basis ?? null,
        reason: preflight.reason ?? null,
    };
}

export async function listGovernanceReports(repoRoot) {
    return (await listConfinedDir(repoRoot, 'docs'))
        .filter((item) => item.isFile() && /^squad-governance-report.*\.html$/i.test(item.name))
        .map((item) => `docs/${item.name}`)
        .reverse()
        .slice(0, 10);
}

export async function buildTelemetry(repoRoot, root, { execution = null } = {}) {
    const reports = await listGovernanceReports(repoRoot);
    if (!root) return { ledger: null, journal: null, ceiling: { state: 'unavailable' }, timeline: [], agents: [], reports, live: execution };
    const [ledgerText, journal, state, teamText, history] = await Promise.all([
        readConfinedText(repoRoot, `${root.path}/consumption.md`),
        readConfinedJson(repoRoot, `${root.path}/consumption-sessions.json`),
        readConfinedJson(repoRoot, `${root.path}/state.json`),
        readConfinedText(repoRoot, `${root.path}/team.md`),
        readRootHistory(repoRoot, root.path),
    ]);
    const roster = parseRoster(teamText);
    const roleFor = (agent) => findRosterRow(roster, agent)?.role ?? null;
    const mappings = await readPromotionMappings(repoRoot, root.path);

    const agents = new Map();
    const timeline = [];
    for (const entry of history.slice(-200)) {
        const usage = entry.consumption;
        const tokens = usage
            ? {
                input: Number(usage.input_tokens) || 0,
                cacheRead: Number(usage.cached_tokens) || 0,
                cacheWrite: Number(usage.cache_write_tokens) || 0,
                output: Number(usage.output_tokens) || 0,
            }
            : null;
        const artifacts = [];
        for (const deliverable of entry.orchestration ? [] : entry.deliverables) {
            const resolved = await resolveDeliverable(repoRoot, root.path, deliverable, mappings);
            artifacts.push({ path: resolved ?? deliverable, exists: Boolean(resolved) });
        }
        timeline.push({
            turn: entry.turn,
            timestamp: entry.timestamp,
            agent: entry.agent,
            role: entry.orchestration ? 'coordinator' : roleFor(entry.agent),
            title: entry.orchestration ? 'Coordinator hand-off' : entry.title,
            orchestration: entry.orchestration,
            historyPath: entry.path,
            historyAnchor: entry.anchor,
            artifacts,
            model: usage?.model ?? null,
            modelSource: usage?.model_source ?? null,
            observedModel: entry.observedModel,
            requestedModel: entry.requestedModel,
            route: entry.routeRationale,
            tier: usage?.model_tier ?? null,
            basis: usage?.basis ?? null,
            internalTurns: usage?.internal_turns ?? null,
            tokens,
        });
        const bucket = agents.get(entry.agent) ?? { agent: entry.agent, role: entry.orchestration ? 'coordinator' : roleFor(entry.agent), dispatches: 0, input: 0, cacheRead: 0, cacheWrite: 0, output: 0, models: new Set() };
        bucket.dispatches += 1;
        if (tokens) {
            bucket.input += tokens.input;
            bucket.cacheRead += tokens.cacheRead;
            bucket.cacheWrite += tokens.cacheWrite;
            bucket.output += tokens.output;
        }
        if (usage?.model) bucket.models.add(usage.model);
        agents.set(entry.agent, bucket);
    }

    return {
        ledger: parseLedger(ledgerText),
        journal: summarizeJournal(journal),
        ceiling: costCeiling(state?.currentRun?.costPreflight),
        timeline,
        agents: [...agents.values()].map((bucket) => {
            const prompt = bucket.input + bucket.cacheRead + bucket.cacheWrite;
            return { ...bucket, models: [...bucket.models], cacheHitRate: prompt ? Math.round((bucket.cacheRead / prompt) * 100) : null };
        }),
        reports,
        live: execution,
    };
}
