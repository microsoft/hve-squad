// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

// Loads the hve-core canvases composed under hve-core/extensions/. Each entry imports
// joinSession from core-canvas-sdk.mjs, so Studio collects its canvas and registers all
// of them with one real join; the upstream code then continues with that session.

import { existsSync } from 'node:fs';

export const CORE_CANVASES = Object.freeze({
    'code-review': 'hve-core-code-review',
    'rpi-workflow': 'hve-core-rpi-workflow',
    'session-log': 'hve-core-session-log',
});

let onJoin = null;

/** Stands in for the SDK joinSession inside a composed hve-core canvas. */
export function joinSession(options = {}) {
    const capture = onJoin;
    if (!capture) return Promise.reject(new Error('Core canvases join only through loadCoreCanvases.'));
    return new Promise((resolve, reject) => capture({ canvases: options.canvases ?? [], resolve, reject }));
}

export async function loadCoreCanvases(root, { log = () => {}, timeoutMs = 15_000, load = (url) => import(url) } = {}) {
    const joins = [];
    const names = [];
    for (const name of Object.keys(CORE_CANVASES)) {
        const entry = new URL(`${name}/canvas.mjs`, root);
        if (!existsSync(entry)) continue;
        let timer;
        let loaded;
        try {
            const join = await new Promise((resolve, reject) => {
                onJoin = resolve;
                timer = setTimeout(() => reject(new Error('it did not join in time')), timeoutMs);
                loaded = load(entry.href);
                loaded.then(() => reject(new Error('it did not join a session')), reject);
            });
            joins.push({ ...join, name, loaded });
            names.push(name);
        } catch (error) {
            log(`The ${name} canvas is unavailable: ${error instanceof Error ? error.message : 'error'}`);
        } finally {
            clearTimeout(timer);
            onJoin = null;
        }
    }
    return {
        names,
        canvases: joins.flatMap((join) => join.canvases),
        connect(session) {
            for (const join of joins) {
                join.resolve(session);
                join.loaded.catch((error) => log(`The ${join.name} canvas stopped: ${error instanceof Error ? error.message : 'error'}`));
            }
        },
    };
}
