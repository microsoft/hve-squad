// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT

import { execFile } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const EXTENSION_DIR = path.dirname(fileURLToPath(import.meta.url));

async function isRegularFile(filePath) {
    try {
        const st = await fs.lstat(filePath);
        return st.isFile() && !st.isSymbolicLink();
    } catch {
        return false;
    }
}

async function pathExists(target) {
    try {
        await fs.lstat(target);
        return true;
    } catch {
        return false;
    }
}

/**
 * Locates the installed `Get-SquadInitContext.ps1` and `Initialize-Squad.ps1` scripts
 * across plugin, APM (`.agents/skills/squad`), and repository layouts.
 *
 * @param {string} repoRoot
 */
export async function findSquadInitScripts(repoRoot) {
    const copilotHome = process.env.COPILOT_HOME?.trim()
        ? path.resolve(process.env.COPILOT_HOME.trim())
        : path.join(os.homedir(), '.copilot');

    const candidateDirs = [
        path.resolve(EXTENSION_DIR, '..', '..', '..', 'scripts'),
        path.join(repoRoot, '.agents', 'skills', 'squad', 'scripts'),
        path.join(repoRoot, '.github', 'skills', 'squad', 'scripts'),
        path.join(repoRoot, 'squad-src', '.github', 'skills', 'squad', 'scripts'),
        path.join(copilotHome, 'installed-plugins', 'hve-squad-preview', 'hve-squad', 'skills', 'squad', 'scripts'),
        path.join(copilotHome, 'installed-plugins', 'hve-squad-preview', 'hve-squad', '.github', 'skills', 'squad', 'scripts'),
        path.join(copilotHome, 'installed-plugins', 'hve-squad', 'hve-squad', 'skills', 'squad', 'scripts'),
        path.join(copilotHome, 'installed-plugins', 'hve-squad', 'hve-squad', '.github', 'skills', 'squad', 'scripts'),
    ];

    for (const dir of candidateDirs) {
        const contextScript = path.join(dir, 'Get-SquadInitContext.ps1');
        const initScript = path.join(dir, 'Initialize-Squad.ps1');
        const resolveConnectionScript = path.join(dir, 'Resolve-SquadConnectionBinding.ps1');
        if ((await isRegularFile(contextScript)) && (await isRegularFile(initScript))) {
            return {
                dir,
                contextScript,
                initScript,
                resolveConnectionScript: (await isRegularFile(resolveConnectionScript)) ? resolveConnectionScript : null,
            };
        }
    }
    return null;
}

/**
 * Delegates `connections.json` schema validation and atomic writing to the canonical
 * PowerShell connection binding contract (`Resolve-SquadConnectionBinding.ps1`).
 *
 * Supports both `validateAndWriteStudioConnections({ repoRoot, connections, ... })`
 * and `validateAndWriteStudioConnections(repoRoot, connections, options)`.
 *
 * @param {string | {
 *   repoRoot: string,
 *   squadRoot?: string,
 *   memberName?: string,
 *   destinationPath?: string,
 *   connections: Record<string, unknown>,
 *   expectedScope?: string,
 *   forceBindingChange?: boolean,
 *   force?: boolean
 * }} optionsOrRepoRoot
 * @param {Record<string, unknown>} [maybeConnections]
 * @param {Record<string, unknown>} [maybeExtraOptions]
 */
export async function validateAndWriteStudioConnections(optionsOrRepoRoot, maybeConnections, maybeExtraOptions = {}) {
    const normalized = typeof optionsOrRepoRoot === 'string'
        ? {
            repoRoot: optionsOrRepoRoot,
            connections: maybeConnections,
            ...(maybeExtraOptions && typeof maybeExtraOptions === 'object' ? maybeExtraOptions : {}),
        }
        : (optionsOrRepoRoot ?? {});

    const {
        repoRoot,
        squadRoot = '.copilot-tracking/squad',
        memberName = '',
        destinationPath = '',
        connections,
        expectedScope,
        validateOnly = false,
        forceBindingChange = false,
        force = false,
    } = normalized;

    if (!repoRoot || !connections || typeof connections !== 'object' || Array.isArray(connections)) {
        return {
            status: 'blocked',
            valid: false,
            reasonCode: 'connection-binding-invalid-schema',
            errors: ['Top-level connections payload must be a JSON object.'],
        };
    }

    const effScope = String(expectedScope || connections.scope || 'squad').trim().toLowerCase();
    if (!['workspace', 'squad', 'member'].includes(effScope)) {
        return {
            status: 'blocked',
            valid: false,
            reasonCode: 'connection-binding-invalid-schema',
            scope: effScope,
            errors: [`Invalid scope '${effScope}'; expected workspace, squad, or member.`],
        };
    }
    if (effScope === 'member' && !memberName && !destinationPath) {
        return {
            status: 'blocked',
            valid: false,
            reasonCode: 'connection-binding-invalid-schema',
            scope: effScope,
            errors: ["Member-scoped connections require 'memberName' or 'destinationPath'."],
        };
    }

    const scripts = await findSquadInitScripts(repoRoot);
    if (!scripts?.resolveConnectionScript) {
        return {
            status: 'error',
            valid: false,
            reasonCode: 'scripts-not-found',
            errors: ['Resolve-SquadConnectionBinding.ps1 could not be located.'],
        };
    }

    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-conn-'));
    const candidatePath = path.join(tmpDir, 'connections.json');
    try {
        await fs.writeFile(candidatePath, `${JSON.stringify(connections, null, 2)}\n`, 'utf8');
        const args = [
            '-NoLogo',
            '-NoProfile',
            '-File',
            scripts.resolveConnectionScript,
            '-RepoRoot',
            repoRoot,
            '-SquadRoot',
            squadRoot,
            '-ExpectedScope',
            effScope,
            '-WriteConnectionsJson',
            candidatePath,
            '-AsJson',
        ];
        if (memberName) {
            args.push('-MemberName', String(memberName).trim());
        }
        if (destinationPath) {
            args.push('-DestinationPath', String(destinationPath).trim());
        }
        if (validateOnly) {
            args.push('-ValidateOnly');
        }
        if (forceBindingChange || force) {
            args.push('-Force');
        }
        const { stdout } = await execFileAsync('pwsh', args, { timeout: 25000, windowsHide: true });
        return JSON.parse(stdout.trim());
    } catch (err) {
        const stdoutText = typeof err?.stdout === 'string' ? err.stdout.trim() : '';
        if (stdoutText.startsWith('{')) {
            try {
                return JSON.parse(stdoutText);
            } catch {
                // Fall through
            }
        }
        return {
            status: 'error',
            valid: false,
            reasonCode: 'pwsh-validation-failed',
            message: err instanceof Error ? err.message : 'PowerShell connection validation failed.',
            errors: [err instanceof Error ? err.message : 'PowerShell connection validation failed.'],
        };
    } finally {
        await fs.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
    }
}

/**
 * Pre-initializes `.copilot-tracking/squad/` deterministically using HVE Squad's
 * predefined beginner defaults (single squad, matched profile, `naming: "skip"`,
 * `notify: { approvalChannel: "in-chat", enabled: false }`) when no squad exists yet
 * and no external pack preflight requires interactive skill installation first.
 *
 * @param {{
 *   repoRoot: string,
 *   profile: string,
 *   packs?: string[],
 *   modelRouting?: string,
 *   mode?: string,
 *   connections?: Record<string, unknown> | Array<Record<string, unknown>> | null,
 *   memberName?: string,
 *   log?: (msg: string, level?: 'info' | 'warning' | 'error') => void
 * }} options
 */
export async function ensurePredefinedSquadInitialized(options) {
    const {
        repoRoot,
        profile,
        packs = [],
        modelRouting = 'ranked',
        mode = 'autopilot',
        connections = null,
        memberName = '',
        log,
    } = options;
    if (!repoRoot) {
        return { alreadyInitialized: false, preSeeded: false, reason: 'no-repo-root' };
    }

    const trackingDir = path.join(repoRoot, '.copilot-tracking');
    const squadRoot = path.join(trackingDir, 'squad');
    const teamPath = path.join(squadRoot, 'team.md');
    const fedPath = path.join(squadRoot, 'federation.md');
    const membersDir = path.join(squadRoot, 'members');

    const alreadyInitialized = (await pathExists(teamPath)) || (await pathExists(fedPath));
    const hadTrackingDir = await pathExists(trackingDir);
    const hadSquadDir = await pathExists(squadRoot);
    const hadMembersDir = await pathExists(membersDir);
    const preExistingSquadEntries = hadSquadDir
        ? new Set(await fs.readdir(squadRoot).catch(() => []))
        : new Set();

    const connectionDocs = Array.isArray(connections)
        ? connections.filter((c) => c && typeof c === 'object')
        : (connections && typeof connections === 'object' ? [connections] : []);

    const resolveTargetConnFile = (connDoc) => {
        const docScope = String(connDoc.scope || 'squad').trim().toLowerCase();
        const docMember = String(connDoc.memberName || memberName || '').trim();
        if (docScope === 'workspace') {
            return path.join(squadRoot, 'workspace-connections.json');
        }
        if (docScope === 'member' && docMember) {
            return path.join(squadRoot, 'members', docMember, 'connections.json');
        }
        return path.join(squadRoot, 'connections.json');
    };

    const fileBackups = new Map();
    const memberDirExisted = new Map();
    for (const connDoc of connectionDocs) {
        const targetFile = resolveTargetConnFile(connDoc);
        if (!fileBackups.has(targetFile)) {
            const existed = await pathExists(targetFile);
            const content = existed ? await fs.readFile(targetFile).catch(() => null) : null;
            fileBackups.set(targetFile, { existed: Boolean(existed && content !== null), content });
        }
        const docScope = String(connDoc.scope || 'squad').trim().toLowerCase();
        const docMember = String(connDoc.memberName || memberName || '').trim();
        if (docScope === 'member' && docMember) {
            const mDir = path.join(squadRoot, 'members', docMember);
            if (!memberDirExisted.has(mDir)) {
                memberDirExisted.set(mDir, await pathExists(mDir));
            }
        }
    }

    const rollbackStudioPublication = async () => {
        for (const [targetFile, backup] of fileBackups.entries()) {
            if (backup.existed && backup.content !== null) {
                await fs.mkdir(path.dirname(targetFile), { recursive: true }).catch(() => {});
                await fs.writeFile(targetFile, backup.content).catch(() => {});
            } else {
                await fs.rm(targetFile, { force: true }).catch(() => {});
            }
        }
        for (const [mDir, existed] of memberDirExisted.entries()) {
            if (!existed) {
                await fs.rm(mDir, { recursive: true, force: true }).catch(() => {});
            }
        }
        if (!alreadyInitialized) {
            if (!hadSquadDir) {
                await fs.rm(squadRoot, { recursive: true, force: true }).catch(() => {});
            } else {
                const currentEntries = await fs.readdir(squadRoot).catch(() => []);
                for (const entry of currentEntries) {
                    if (!preExistingSquadEntries.has(entry)) {
                        await fs.rm(path.join(squadRoot, entry), { recursive: true, force: true }).catch(() => {});
                    }
                }
                if (!hadMembersDir) {
                    await fs.rm(membersDir, { recursive: true, force: true }).catch(() => {});
                }
            }
            if (!hadTrackingDir) {
                await fs.rmdir(trackingDir).catch(() => {});
            }
        }
    };

    const connectionResults = [];
    for (const connDoc of connectionDocs) {
        const docScope = String(connDoc.scope || 'squad').trim().toLowerCase();
        const docMember = String(connDoc.memberName || memberName || '').trim();
        const cleanDoc = { ...connDoc };
        delete cleanDoc.memberName;
        const valRes = await validateAndWriteStudioConnections({
            repoRoot,
            squadRoot: '.copilot-tracking/squad',
            memberName: docMember,
            connections: cleanDoc,
            expectedScope: docScope,
            validateOnly: !alreadyInitialized,
        });
        connectionResults.push(valRes);
        const expectedStatus = alreadyInitialized ? 'written' : 'valid';
        if (valRes.status !== expectedStatus || !valRes.valid) {
            await rollbackStudioPublication();
            return {
                alreadyInitialized,
                preSeeded: false,
                reason: 'invalid-connections',
                connectionValidation: valRes,
                connectionResults,
            };
        }
    }

    if (alreadyInitialized) {
        return {
            alreadyInitialized: true,
            preSeeded: false,
            reason: 'existing-squad',
            connectionResults,
        };
    }

    // When opt-in packs are requested, let Squad Coordinator run Pack Resource Preflight
    // using the predefined single-squad/naming/notify choices passed in the prompt.
    if (Array.isArray(packs) && packs.length > 0) {
        await rollbackStudioPublication();
        return {
            alreadyInitialized: false,
            preSeeded: false,
            reason: 'deferred-for-pack-preflight',
            connectionResults,
        };
    }

    const scripts = await findSquadInitScripts(repoRoot);
    if (!scripts) {
        await rollbackStudioPublication();
        return { alreadyInitialized: false, preSeeded: false, reason: 'scripts-not-found', connectionResults };
    }

    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'hve-squad-studio-init-'));
    const choicesPath = path.join(tmpDir, 'choices.json');
    const payloadPath = path.join(tmpDir, 'payload.json');

    const squadScopedDoc = connectionDocs.find((d) => String(d.scope || 'squad').toLowerCase() === 'squad') ?? null;
    const choices = {
        confirmed: true,
        squadRoot: '.copilot-tracking/squad',
        runId: `studio-${randomUUID().slice(0, 8)}`,
        profile,
        naming: 'skip',
        notify: {
            approvalChannel: 'in-chat',
            enabled: false,
        },
        modelRouting: ['off', 'ranked', 'economy', 'manual'].includes(modelRouting) ? modelRouting : 'ranked',
        mode: ['interactive', 'autonomous', 'autopilot'].includes(mode) ? mode : 'autopilot',
        sessionModel: 'auto',
    };
    if (squadScopedDoc) {
        const cleanSquadDoc = { ...squadScopedDoc };
        delete cleanSquadDoc.memberName;
        choices.connections = cleanSquadDoc;
    }

    try {
        await fs.writeFile(choicesPath, `${JSON.stringify(choices, null, 2)}\n`, 'utf8');
        await execFileAsync(
            'pwsh',
            [
                '-NoProfile',
                '-File',
                scripts.contextScript,
                '-RepoRoot',
                repoRoot,
                '-ChoicesPath',
                choicesPath,
                '-PayloadPath',
                payloadPath,
            ],
            { timeout: 25000, windowsHide: true },
        );

        await execFileAsync(
            'pwsh',
            [
                '-NoProfile',
                '-File',
                scripts.initScript,
                '-RepoRoot',
                repoRoot,
                '-PayloadPath',
                payloadPath,
                '-Direct',
            ],
            { timeout: 30000, windowsHide: true },
        );

        const writtenConnectionResults = [];
        for (const connDoc of connectionDocs) {
            const docScope = String(connDoc.scope || 'squad').trim().toLowerCase();
            const docMember = String(connDoc.memberName || memberName || '').trim();
            const cleanDoc = { ...connDoc };
            delete cleanDoc.memberName;
            const writeRes = await validateAndWriteStudioConnections({
                repoRoot,
                squadRoot: '.copilot-tracking/squad',
                memberName: docMember,
                connections: cleanDoc,
                expectedScope: docScope,
                forceBindingChange: true,
            });
            writtenConnectionResults.push(writeRes);
            if (writeRes.status !== 'written' || !writeRes.valid) {
                await rollbackStudioPublication();
                return {
                    alreadyInitialized: false,
                    preSeeded: false,
                    reason: 'invalid-connections',
                    connectionValidation: writeRes,
                    connectionResults: writtenConnectionResults,
                };
            }
        }

        const squadPublished = (await pathExists(teamPath)) || (await pathExists(fedPath));
        if (!squadPublished) {
            throw new Error('Squad state was not published by Initialize-Squad.');
        }

        return {
            alreadyInitialized: false,
            preSeeded: true,
            profile,
            reason: 'initialized-direct',
            connectionResults: writtenConnectionResults,
        };
    } catch (err) {
        await rollbackStudioPublication();
        log?.(
            `Predefined direct Init fell back to coordinator prompt (${err instanceof Error ? err.message : 'error'})`,
            'warning',
        );
        return { alreadyInitialized: false, preSeeded: false, reason: 'fallback-to-coordinator', connectionResults: [] };
    } finally {
        await fs.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
    }
}
