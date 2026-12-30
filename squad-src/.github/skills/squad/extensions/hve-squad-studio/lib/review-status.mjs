// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Computed staleness of a Squad Implementation Review for chat, CLI and CI, using the same rules as
// Studio. Usage: review-status.mjs [--repo dir] [--root squadRoot] [--record file] [--head commit]
// Exit codes: 0 fresh, 2 stale, 3 unknown, 1 error.

import path from 'node:path';
import { parseArgs } from 'node:util';

import { getReview, listReviews, runGit } from './review-reader.mjs';
import { SQUAD_BASE } from './workspace-files.mjs';

const EXIT = Object.freeze({ fresh: 0, stale: 2, unknown: 3 });

async function main() {
    const { values } = parseArgs({
        options: { repo: { type: 'string' }, root: { type: 'string' }, record: { type: 'string' }, head: { type: 'string' } },
    });
    const repo = path.resolve(values.repo ?? process.cwd());
    const relative = (value) => path.relative(repo, path.resolve(repo, value)).split(path.sep).join('/');
    const record = values.record ? relative(values.record) : null;
    const root = values.root ? relative(values.root) : record?.replace(/\/reviews\/.*$/, '') ?? SQUAD_BASE;

    let head = values.head ?? null;
    if (head) {
        const resolved = await runGit(repo, ['rev-parse', '--verify', '--quiet', '--end-of-options', `${head}^{commit}`]);
        if (resolved.code === 0) head = resolved.stdout;
        else if (!/^[0-9a-f]{40}$/i.test(head)) throw new Error(`The head commit could not be resolved: ${head}`);
    }
    const git = head
        ? async (repoRoot, args) => (args.join(' ') === 'rev-parse --verify HEAD' ? { code: 0, stdout: head.toLowerCase() } : runGit(repoRoot, args))
        : runGit;

    const items = await listReviews(repo, root);
    const item = record ? items.find((entry) => entry.key === `record:${record}`) : items[0];
    if (!item) {
        if (!record) throw new Error(`No review found under ${root}/reviews.`);
        return { state: 'unknown', detail: 'That record is missing, outdated or replaced by a newer one.', record };
    }
    const review = await getReview(repo, root, item.key, { git });
    const note = item.outdated || item.status === 'unsupported' ? review.reasons?.[0]?.message : null;
    return {
        state: review.freshness.state,
        detail: note ?? review.freshness.detail,
        checkedAt: review.freshness.checkedAt,
        reviewedSha: review.freshness.sha,
        verdict: review.verdict,
        status: review.status,
        record: item.key.slice(item.key.indexOf(':') + 1),
    };
}

try {
    const result = await main();
    process.stdout.write(`${JSON.stringify(result)}\n`);
    process.exitCode = EXIT[result.state] ?? EXIT.unknown;
} catch (error) {
    process.stderr.write(`${error.message}\n`);
    process.exitCode = 1;
}
