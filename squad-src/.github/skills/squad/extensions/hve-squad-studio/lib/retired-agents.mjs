// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Rosters written before the squad role charters name the agents they replaced, while
// dispatches and history use the replacement. Studio matches both from role-charters.json.

import { readFileSync } from 'node:fs';

// Installed copies carry the manifest beside the extension; skill layouts keep it in references/.
const MANIFEST_PATHS = ['../role-charters.json', '../../../references/role-charters.json'];

function loadRetired() {
    for (const path of MANIFEST_PATHS) {
        try {
            const manifest = JSON.parse(readFileSync(new URL(path, import.meta.url), 'utf8'));
            const retired = new Map(Object.entries(manifest.legacy ?? {}));
            for (const [agent, charter] of Object.entries(manifest.charters ?? {})) {
                for (const name of Object.keys(charter.legacy ?? {})) retired.set(name, { agent });
            }
            return retired;
        } catch {
            // Try the next layout.
        }
    }
    return new Map();
}

const RETIRED = loadRetired();

export function currentAgent(name, role = '') {
    const entry = RETIRED.get(name);
    if (!entry) return name;
    return entry.byRole?.[role]?.agent ?? entry.agent;
}
