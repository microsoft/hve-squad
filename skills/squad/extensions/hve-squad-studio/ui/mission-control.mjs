// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Mission Control: the engineering view of HVE Squad Studio. All values are rendered with
// textContent; the only writes are private preferences/marks and user-confirmed native requests.

const STATUS = {
    complete: ['✓', 'Complete'],
    conditions: ['◐', 'With conditions'],
    active: ['▶', 'Active'],
    blocked: ['✕', 'Blocked'],
    skipped: ['↷', 'Skipped'],
    attention: ['!', 'Needs attention'],
    'not-recorded': ['–', 'Not recorded'],
};
const LANES = [
    ['needs-review', 'Needs review'],
    ['in-progress', 'In progress'],
    ['reviewed', 'Reviewed'],
    ['not-cleared', 'Blocked / not assessed'],
];
const SEVERITIES = ['Critical', 'High', 'Medium', 'Low'];
const CLOSED_DISPOSITIONS = ['rejected', 'resolved'];
const TABS = [['workflow', 'Workflow & Governance'], ['review', 'Implementation Review'], ['telemetry', 'Execution & Telemetry'], ['capabilities', 'Capabilities']];
const POLL_MS = 2000;

function h(tag, props = {}, ...children) {
    const element = document.createElement(tag);
    for (const [key, value] of Object.entries(props ?? {})) {
        if (value === null || value === undefined || value === false) continue;
        if (key === 'class') element.className = value;
        else if (key === 'text') element.textContent = value;
        else if (key.startsWith('on')) element.addEventListener(key.slice(2).toLowerCase(), value);
        else element.setAttribute(key, value === true ? '' : String(value));
    }
    for (const child of children.flat(3)) {
        if (child === null || child === undefined || child === false) continue;
        element.append(child instanceof Node ? child : document.createTextNode(String(child)));
    }
    return element;
}

const shortSha = (sha) => (sha ? String(sha).slice(0, 7) : '—');
const number = (value) => (value === null || value === undefined ? '—' : Number(value).toLocaleString());
const money = (value) => (value === null || value === undefined ? '—' : `$${Number(value).toFixed(2)}`);
const when = (value) => (value ? new Date(value).toLocaleString() : '—');
const duration = (ms) => (Number.isFinite(ms) ? (ms < 60000 ? `${Math.round(ms / 1000)}s` : `${(ms / 60000).toFixed(1)}m`) : '—');

export function createMissionControl({ root, apiPost, announce, showToast, onSwitchToGuided }) {
    const ui = {
        active: false,
        rootId: null,
        tab: 'workflow',
        density: 'focused',
        live: true,
        follow: false,
        drawer: null,
        view: null,
        reviews: [],
        reviewKey: null,
        review: null,
        shownFindings: new Map(),
        pendingNew: 0,
        bookmarksOnly: false,
        telemetry: null,
        capabilities: null,
        capabilitySearch: '',
        stage: null,
        filter: '',
        attention: -1,
        openDetails: new Map(),
        timer: null,
        inFlight: null,
        queued: false,
        fingerprint: null,
        activeStage: null,
        sessionSignature: '',
    };

    const dialog = h('dialog', { class: 'mc-dialog', 'aria-labelledby': 'mcDialogTitle' });
    const header = h('div', { class: 'mc-header' });
    const tabs = h('div', { class: 'mc-tabs', role: 'tablist', 'aria-label': 'Mission Control views' });
    const navigator = h('aside', { class: 'mc-drawer mc-nav', id: 'mcNavigator', 'aria-label': 'Navigator' });
    const main = h('section', { class: 'mc-main', id: 'mcMain', role: 'tabpanel', tabindex: '-1' });
    const steering = h('aside', { class: 'mc-drawer mc-steer', id: 'mcSteering', 'aria-label': 'Steering' });
    const backdrop = h('div', { class: 'mc-backdrop', 'aria-hidden': 'true', onClick: () => ui.drawer && toggleDrawer(ui.drawer) });
    root.replaceChildren(header, tabs, h('div', { class: 'mc-body' }, navigator, main, steering), backdrop, dialog);

    async function call(route, body = {}) {
        return apiPost(route, { rootId: ui.rootId, ...body });
    }

    async function savePreference(patch) {
        try {
            await apiPost('/api/preferences', patch);
        } catch (err) {
            showToast(err.message);
        }
    }

    // ---- rendering helpers -------------------------------------------------

    function keepPlace(container, render) {
        // Dialog content is never re-rendered, so only restore focus for the page itself.
        const active = dialog.contains(document.activeElement) ? null : document.activeElement;
        const focused = active?.dataset?.focusKey;
        const scroll = [window.scrollX, window.scrollY, container.scrollTop];
        const caret = active?.selectionStart;
        const caretEnd = active?.selectionEnd;
        render();
        if (focused) {
            const target = root.querySelector(`[data-focus-key="${CSS.escape(focused)}"]`);
            target?.focus({ preventScroll: true });
            if (target?.setSelectionRange && typeof caret === 'number') target.setSelectionRange(caret, caretEnd);
        }
        container.scrollTop = scroll[2];
        window.scrollTo(scroll[0], scroll[1]);
    }

    function button(label, onClick, options = {}) {
        return h('button', {
            type: 'button',
            class: options.class ?? 'ghost-btn mc-btn',
            'data-focus-key': options.key ?? label,
            'aria-pressed': options.pressed === undefined ? null : String(options.pressed),
            'aria-label': options.ariaLabel,
            title: options.title,
            disabled: options.disabled,
            onClick,
        }, label);
    }

    function statusBadge(status) {
        const [glyph, label] = STATUS[status] ?? ['?', status];
        return h('span', { class: `mc-status mc-status-${status}` }, h('span', { 'aria-hidden': 'true' }, glyph), ` ${label}`);
    }

    function chip(text, extra = '') {
        return h('span', { class: `mc-chip ${extra}`.trim() }, text);
    }

    function details(key, summary, open, ...children) {
        const isOpen = ui.openDetails.has(key) ? ui.openDetails.get(key) : open;
        const element = h('details', { class: 'mc-details', open: isOpen }, h('summary', { 'data-focus-key': `sum:${key}` }, summary), ...children);
        element.addEventListener('toggle', () => ui.openDetails.set(key, element.open));
        return element;
    }

    function artifactLinks(path, options = {}) {
        if (!path) return null;
        return h('span', { class: 'mc-links' },
            button(options.label ?? path.split('/').slice(-2).join('/'), () => previewArtifact(path, options.anchor), { class: 'link-btn', key: `art:${path}:${options.anchor ?? ''}`, title: path }),
            button('Open in Editor', () => openInEditor(path, options.line), { class: 'link-btn mc-subtle', key: `open:${path}:${options.line ?? ''}`, ariaLabel: `Open ${path} in editor` }),
        );
    }

    function empty(message) {
        return h('p', { class: 'muted' }, message);
    }

    function table(headers, rows, caption) {
        return h('div', { class: 'mc-table-wrap' }, h('table', { class: 'mc-table' },
            caption ? h('caption', { class: 'visually-hidden' }, caption) : null,
            h('thead', {}, h('tr', {}, headers.map((name) => h('th', { scope: 'col' }, name)))),
            h('tbody', {}, rows.map((cells) => h('tr', {}, cells.map((cell) => h('td', {}, cell ?? '—')))))));
    }

    // ---- dialogs -------------------------------------------------------------

    function showDialog(title, ...content) {
        const opener = document.activeElement;
        dialog.replaceChildren(
            h('div', { class: 'mc-dialog-head' },
                h('h2', { id: 'mcDialogTitle' }, title),
                button('Close', () => dialog.close(), { key: 'dialog-close' })),
            h('div', { class: 'mc-dialog-body' }, content),
        );
        if (!dialog.open) {
            dialog.showModal();
            const openerKey = opener?.dataset?.focusKey;
            dialog.addEventListener('close', () => {
                const target = opener?.isConnected ? opener : openerKey && root.querySelector(`[data-focus-key="${CSS.escape(openerKey)}"]`);
                (target || main).focus({ preventScroll: true });
            }, { once: true });
        }
    }

    async function previewArtifact(path, anchor) {
        try {
            const result = await call('/api/mission/artifact', { path, anchor });
            if (result.content === null) {
                showDialog(path, empty(result.note), button('Open in Editor', () => openInEditor(path), { class: 'primary-btn', key: 'dialog-open' }));
                return;
            }
            const lines = result.content.split('\n');
            let target = null;
            const body = h('div', { class: 'mc-code', tabindex: '0', 'aria-label': `Contents of ${path}` }, lines.map((line) => {
                const element = h('div', {}, line || ' ');
                if (anchor && !target && /^#{1,3}\s/.test(line)) {
                    const slug = line.replace(/^#+\s*/, '').toLowerCase().replace(/[^\p{L}\p{N}\s-]/gu, '').trim().replace(/\s+/g, '-');
                    if (slug === anchor) {
                        element.className = 'mc-highlight';
                        target = element;
                    }
                }
                return element;
            }));
            showDialog(path, result.truncated ? empty('Preview truncated; open the file for the full content.') : null, body,
                button('Open in Editor', () => openInEditor(path), { class: 'primary-btn', key: 'dialog-open' }));
            target?.scrollIntoView({ block: 'start' });
        } catch (err) {
            showToast(err.message);
        }
    }

    async function openInEditor(path, line) {
        try {
            const result = await call('/api/mission/open', { path, line });
            showToast(result.message);
        } catch (err) {
            showToast(err.message);
        }
    }

    async function showDiff(reviewKey, fileId, anchor) {
        try {
            const diff = await call('/api/mission/diff', { key: reviewKey, fileId });
            let target = null;
            const body = diff.omission
                ? empty(diff.omission)
                : h('div', { class: 'mc-code mc-diff', tabindex: '0', 'aria-label': `Captured diff of ${diff.path}` }, diff.lines.map((line) => {
                    const marker = line.kind === 'add' ? '+' : line.kind === 'delete' ? '-' : ' ';
                    const hit = anchor && (anchor.side === 'new' ? line.newLine : line.oldLine) === anchor.line;
                    const element = h('div', { class: `mc-diff-${line.kind}${hit ? ' mc-highlight' : ''}` },
                        h('span', { class: 'mc-gutter' }, line.oldLine ?? ''),
                        h('span', { class: 'mc-gutter' }, line.newLine ?? ''),
                        h('span', { class: 'mc-marker' }, marker),
                        h('span', {}, line.text));
                    if (hit) target = element;
                    return element;
                }));
            showDialog(`Captured diff · ${diff.path}`,
                empty(`Captured ${when(diff.capturedAt)}. This is the reviewed snapshot, not the live file.`),
                body,
                diff.truncated ? empty('Diff truncated.') : null,
                button('Open current file', () => openInEditor(diff.path, anchor?.line), { key: 'dialog-open' }));
            target?.scrollIntoView({ block: 'center' });
        } catch (err) {
            showToast(err.message);
        }
    }

    // ---- native requests --------------------------------------------------

    function fieldControl(name, capability, enums, values) {
        const id = `mcField-${name}`;
        const label = (text) => h('label', { for: id, class: 'field-label' }, text, capability.required.includes(name) ? ' (required)' : '');
        if (name === 'request') {
            const input = h('textarea', { id, class: 'goal-textarea', rows: '3', maxlength: '4096', 'data-focus-key': id });
            input.addEventListener('input', () => { values.request = input.value; });
            return h('div', { class: 'field-block' }, label('What do you want?'), input);
        }
        if (name === 'packs') {
            values.packs = [];
            return h('fieldset', { class: 'mc-fieldset' }, h('legend', {}, 'Packs'), (ui.capabilities.packs ?? []).map((pack) => h('label', { class: 'toggle-row' },
                h('input', {
                    type: 'checkbox',
                    value: pack.id,
                    'data-focus-key': `pack:${pack.id}`,
                    onChange: (event) => {
                        values.packs = event.target.checked ? [...values.packs, pack.id] : values.packs.filter((p) => p !== pack.id);
                    },
                }), h('span', {}, pack.title))));
        }
        if (name === 'economyConsent') {
            return h('label', { class: 'toggle-row' },
                h('input', { type: 'checkbox', id, 'data-focus-key': id, onChange: (event) => { values.economyConsent = event.target.checked; } }),
                h('span', {}, 'I accept cost-first economy routing'));
        }
        if (name === 'costCeiling') {
            return h('div', { class: 'field-block' }, label('Cost ceiling (USD, optional)'),
                h('input', { id, type: 'number', min: '0.5', step: '0.5', class: 'text-input', 'data-focus-key': id, onInput: (event) => { values.costCeiling = event.target.value; } }));
        }
        return h('div', { class: 'field-block' }, label(name),
            h('select', { id, class: 'select-input', 'data-focus-key': id, onChange: (event) => { values[name] = event.target.value; } },
                h('option', { value: '' }, 'Default'),
                (enums[name] ?? []).map((option) => h('option', { value: option }, option))));
    }

    async function openCapability(capabilityId) {
        ui.capabilities ??= await call('/api/mission/capabilities');
        const capability = ui.capabilities.capabilities.find((item) => item.id === capabilityId);
        if (!capability) return;
        const values = {};
        const preview = h('div', { class: 'mc-preview', 'aria-live': 'polite' });
        const form = h('form', {}, capability.fields.map((name) => fieldControl(name, capability, ui.capabilities.enums, values)),
            h('button', { type: 'submit', class: 'secondary-btn', 'data-focus-key': 'preview' }, 'Preview request'));
        form.addEventListener('submit', async (event) => {
            event.preventDefault();
            try {
                const result = await call('/api/mission/action', { op: 'preview', capabilityId, fields: values });
                const send = button(result.canvas ? 'Open canvas' : 'Send to HVE Squad', async () => {
                    send.disabled = true;
                    try {
                        const sent = await call('/api/mission/action', { op: 'confirm', ticket: result.ticket });
                        dialog.close();
                        showToast(sent.status === 'opened' ? `Opened ${result.title}.`
                            : sent.status === 'manual' ? `Type ${sent.manualCommand} in chat to run this.`
                                : `Sent "${result.title}" to chat. Approvals stay with you there.`);
                    } catch (err) {
                        showToast(err.message);
                    }
                }, { class: 'primary-btn', key: 'send' });
                preview.replaceChildren(
                    h('p', {}, h('strong', {}, result.skill ? 'Skill: ' : 'Agent: '), result.skill ?? result.agent ?? 'current agent'),
                    h('pre', { class: 'mc-code' }, result.prompt),
                    send);
                send.focus();
            } catch (err) {
                preview.replaceChildren(h('p', { class: 'mc-error' }, err.message));
            }
        });
        showDialog(capability.title, h('p', { class: 'muted' }, capability.summary),
            capability.note ? h('p', { class: 'mc-note' }, capability.note) : null, form, preview);
    }

    // ---- header, navigator, steering ----------------------------------------

    function renderHeader() {
        const view = ui.view;
        const run = view?.run ?? {};
        const ceiling = view?.cost?.preflight?.ceilingUsd;
        const needs = view?.needsYou?.length ?? 0;
        const select = h('select', { class: 'select-input mc-root-select', id: 'mcRootSelect', 'data-focus-key': 'root-select' },
            (view?.roots ?? []).map((item) => h('option', { value: item.id, selected: item.id === view.root?.id },
                `${item.name}${item.kind === 'watch' ? ' · Watch' : item.kind === 'member' ? (item.registered ? ' · member' : ' · standalone') : ''}`)));
        select.addEventListener('change', () => switchRoot(select.value));
        header.replaceChildren(...[
            button('☰ Navigator', () => toggleDrawer('nav'), { class: 'ghost-btn mc-btn mc-drawer-toggle', key: 'toggle-nav', pressed: ui.drawer === 'nav' }),
            h('label', { class: 'mc-root', for: 'mcRootSelect' }, h('span', { class: 'visually-hidden' }, 'Squad or federation member'), select),
            chip(`Run ${run.runId ?? '—'}${run.turn !== null && run.turn !== undefined ? ` · turn ${run.turn}` : ''}`, 'mc-chip-run'),
            chip(`Mode: ${run.mode ?? '—'}`),
            chip(`Cost cap: ${ceiling ? money(ceiling) : 'none'}`),
            button(`Needs You ${needs}`, () => nextAttention(), { class: `ghost-btn mc-btn mc-needs${needs ? ' has-items' : ''}`, key: 'needs-you', ariaLabel: `Needs you: ${needs}. Jump to next item.` }),
            chip('Review & Send: Phase 2 · not connected', 'mc-muted-chip'),
            button(ui.live ? 'Live: on' : 'Live: off', () => { ui.live = !ui.live; savePreference({ missionLive: ui.live }); schedule(); if (ui.live) refresh(); else render(); }, { key: 'live', pressed: ui.live }),
            button(ui.follow ? 'Follow: on' : 'Follow: off', () => { ui.follow = !ui.follow; savePreference({ missionFollow: ui.follow }); render(); }, { key: 'follow', pressed: ui.follow }),
            !ui.live ? button('Refresh', () => refresh(true), { key: 'refresh' }) : null,
            h('span', { class: 'mc-segment', role: 'group', 'aria-label': 'Detail level' },
                button('Focused', () => setDensity('focused'), { key: 'density-focused', pressed: ui.density === 'focused' }),
                button('Full detail', () => setDensity('full'), { key: 'density-full', pressed: ui.density === 'full' })),
            button('Steering ▸', () => toggleDrawer('steer'), { class: 'ghost-btn mc-btn mc-drawer-toggle', key: 'toggle-steer', pressed: ui.drawer === 'steer' }),
        ].filter(Boolean));
    }

    function renderTabs() {
        tabs.replaceChildren(...TABS.map(([id, label]) => h('button', {
            type: 'button', role: 'tab', class: 'tab-btn', id: `mcTab-${id}`, 'data-focus-key': `tab-${id}`,
            'aria-selected': String(ui.tab === id), 'aria-controls': 'mcMain', tabindex: ui.tab === id ? '0' : '-1',
            onClick: () => selectTab(id),
            onKeydown: (event) => {
                const index = TABS.findIndex(([tabId]) => tabId === id);
                const next = event.key === 'ArrowRight' ? index + 1 : event.key === 'ArrowLeft' ? index - 1 : null;
                if (next === null) return;
                event.preventDefault();
                const [nextId] = TABS[(next + TABS.length) % TABS.length];
                selectTab(nextId);
                root.querySelector(`#mcTab-${nextId}`)?.focus();
            },
        }, label)));
        main.setAttribute('aria-labelledby', `mcTab-${ui.tab}`);
    }

    // Below 980px a drawer covers its own header toggle, so it carries its own close button.
    function drawerHead(name, label) {
        return h('div', { class: 'mc-drawer-head' }, h('strong', {}, label),
            button('✕ Close', () => toggleDrawer(name), { key: `close-${name}`, ariaLabel: `Close ${label}` }));
    }

    /** Picking something from an open drawer closes it, so the result is visible. */
    async function pickFromDrawer(select, focusSelector) {
        const inDrawer = Boolean(ui.drawer);
        ui.drawer = null;
        await select();
        if (inDrawer) (focusSelector ? root.querySelector(focusSelector) : main)?.focus();
    }

    function renderNavigator() {
        const view = ui.view;
        if (!view?.root) {
            navigator.replaceChildren(drawerHead('nav', 'Navigator'), empty('No squad state yet.'));
            return;
        }
        const roles = [...new Set(view.artifacts.map((item) => item.role ?? item.agent))].sort();
        const search = h('input', { type: 'search', class: 'text-input', placeholder: 'Filter artifacts, roles…', 'aria-label': 'Filter', value: ui.filter, 'data-focus-key': 'filter' });
        search.addEventListener('input', () => { ui.filter = search.value; keepPlace(main, renderMain); });
        navigator.replaceChildren(
            drawerHead('nav', 'Navigator'),
            h('h3', {}, 'Stages'),
            h('ul', { class: 'mc-list' }, view.stages.map((stage) => h('li', {}, button(
                `${STATUS[stage.status]?.[0] ?? '?'} ${stage.label}`, () => pickFromDrawer(() => selectStage(stage.id), `#mcStage-${stage.id}`),
                { class: 'link-btn', key: `nav-stage:${stage.id}`, pressed: ui.stage === stage.id, ariaLabel: `${stage.label}: ${STATUS[stage.status]?.[1] ?? stage.status}` })))),
            h('h3', {}, 'Filter'),
            search,
            h('ul', { class: 'mc-list' }, roles.slice(0, 20).map((role) => h('li', {}, button(role, () => pickFromDrawer(() => {
                ui.filter = ui.filter === role ? '' : role;
                return selectTab('workflow');
            }), { class: 'link-btn', key: `nav-role:${role}`, pressed: ui.filter === role })))),
        );
    }

    function renderSteering() {
        const view = ui.view;
        if (!view) {
            steering.replaceChildren(drawerHead('steer', 'Steering'));
            return;
        }
        const gate = view.council[0];
        steering.replaceChildren(...[
            drawerHead('steer', 'Steering'),
            h('h3', {}, `Needs You (${view.needsYou.length})`),
            view.needsYou.length
                ? h('ol', { class: 'mc-list' }, view.needsYou.slice(0, ui.density === 'full' ? 30 : 8).map((item) => h('li', {},
                    button(item.title, () => jumpTo(item), { class: 'link-btn', key: `needs:${item.id}` }),
                    h('div', { class: 'muted mc-small' }, item.detail))))
                : empty('Nothing is waiting on you.'),
            view.session.pendingQuestion
                ? h('div', { class: 'mc-note' }, h('p', {}, view.session.pendingQuestion.question),
                    button('Answer in Guided view', () => onSwitchToGuided('progress'), { key: 'answer-guided' }))
                : null,
            h('h3', {}, 'Latest recorded gate'),
            gate ? h('p', {}, `${gate.verdict ?? 'Unknown'} — ${gate.topic || gate.title}`) : empty('No Council verdict recorded.'),
            h('h3', {}, 'Queued feedback'),
            empty('The review composer and Review & Send batching are planned for Phase 2.'),
            h('p', { class: 'muted mc-small' }, 'Keys: n next item · Esc close drawer or dialog.'),
        ].filter(Boolean));
    }

    // ---- workflow view ---------------------------------------------------

    function stageRail(view) {
        return h('ol', { class: 'mc-rail', 'aria-label': 'Workflow stages' }, view.stages.map((stage) => h('li', { class: `mc-stage mc-stage-${stage.status}${stage.current ? ' is-current' : ''}` },
            h('button', {
                type: 'button', class: 'mc-stage-btn', 'data-focus-key': `stage:${stage.id}`, id: `mcStage-${stage.id}`,
                'aria-expanded': String(ui.stage === stage.id), onClick: () => selectStage(ui.stage === stage.id ? null : stage.id),
            },
                h('strong', {}, stage.label),
                statusBadge(stage.status),
                stage.current ? h('span', { class: 'mc-small' }, view.session.busy ? 'in progress' : 'most recent') : null),
        )));
    }

    function stageDetail(view) {
        const stage = view.stages.find((item) => item.id === ui.stage);
        if (!stage) return null;
        return h('div', { class: 'surface-card mc-card' },
            h('h3', {}, `${stage.label} evidence`),
            h('p', {}, stage.detail),
            stage.evidence.length ? h('ul', { class: 'mc-list' }, stage.evidence.map((item) => h('li', {},
                h('span', {}, `${item.label}${item.missing ? ' (artifact missing)' : ''} `),
                artifactLinks(item.path, { anchor: item.anchor })))) : empty('No evidence recorded.'));
    }

    function councilCard(view, gate, index) {
        const decisions = `${view.root.path}/decisions.md`;
        if (gate.kind === 'waiver') {
            return h('div', { class: 'surface-card mc-card' }, h('h4', {}, 'Council waived'), artifactLinks(decisions, { anchor: gate.anchor, label: gate.title }));
        }
        return details(`council:${gate.anchor}`, h('span', {},
            statusBadge(gate.verdict === 'Go' ? 'complete' : gate.verdict === 'Stop' ? 'blocked' : 'conditions'),
            ` ${gate.verdict ?? 'Unrecognized'}${gate.turn ? ` · turn ${gate.turn}` : ''} · ${gate.topic || gate.title}`), index === 0,
        table(['Lens', 'Verdict', 'Risk', 'Blocking', 'Conditions'], gate.lenses.map((lens) => [
            lens.role, lens.verdict, lens.risk ? `Risk: ${lens.risk}` : '—', String(lens.blocking.length), String(lens.conditions.length),
        ]), `Council lenses for ${gate.topic}`),
        gate.lenses.some((lens) => lens.blocking.length)
            ? details(`blocking:${gate.anchor}`, 'Blocking issues', gate.verdict === 'Stop',
                h('ul', {}, gate.lenses.flatMap((lens) => lens.blocking.map((text) => h('li', {}, `(${lens.role}) ${text}`)))))
            : null,
        gate.conditions.length
            ? details(`conditions:${gate.anchor}`, `Conditions carried (${gate.outstanding ?? gate.conditions.length} outstanding)`, ui.density === 'full',
                h('ul', {}, gate.conditions.map((item) => h('li', {}, `(${item.role}) ${item.text}`))))
            : null,
        gate.notProposed.length
            ? h('p', { class: 'mc-small' }, h('strong', {}, 'Council Members Not Proposed: '), gate.notProposed.map((item) => `${item.role} (${item.reason})`).join('; '))
            : null,
        gate.permits ? h('p', { class: 'mc-small' }, `Permits implementation: ${gate.permits}`) : null,
        artifactLinks(decisions, { anchor: gate.anchor, label: 'Recorded verdict' }));
    }

    function gates(view) {
        const cards = [];
        if (view.intake) {
            cards.push(details('intake', h('span', {}, statusBadge(view.intake.verdict === 'Not-Ready' ? 'blocked' : view.intake.verdict === 'Ready' ? 'complete' : 'conditions'), ` Intake: ${view.intake.verdict}`), false,
                table(['Dimension', 'Result', 'Blocking gaps', 'Other gaps'], view.intake.dimensions.map((d) => [d.name, d.result, d.blocking || '—', d.other || '—']), 'Intake dimensions'),
                artifactLinks(`${view.root.path}/decisions.md`, { anchor: view.intake.anchor, label: 'Recorded verdict' })));
        }
        const council = ui.density === 'full' ? view.council : view.council.slice(0, 2);
        cards.push(...council.map((gate, index) => councilCard(view, gate, index)));
        const preflight = view.cost?.preflight;
        if (preflight && preflight.decision !== 'not-requested') {
            cards.push(h('div', { class: 'surface-card mc-card' }, h('h4', {}, `Cost Preflight: ${preflight.decision}`),
                h('p', {}, `Ceiling ${money(preflight.ceilingUsd)} · spent ${money(preflight.evaluatedSpendUsd)} · next wave ${money(preflight.admissionCostUsd)} · ${preflight.basis}`),
                h('p', { class: 'muted' }, preflight.reason)));
        }
        return cards.length ? cards : [empty('No gate verdicts recorded yet.')];
    }

    function workflowView() {
        const view = ui.view;
        if (!view?.root) {
            return [h('div', { class: 'surface-card mc-card' }, h('h2', {}, 'No squad state yet'),
                h('p', {}, 'Initialize a squad to see stages, gates and artifacts here.'),
                button('Set up a squad', () => openCapability('init'), { class: 'primary-btn', key: 'init' }))];
        }
        const filter = ui.filter.toLowerCase();
        const artifacts = view.artifacts.filter((item) => !filter || `${item.path} ${item.agent} ${item.role ?? ''} ${item.stage ?? ''}`.toLowerCase().includes(filter));
        const shown = ui.density === 'full' ? artifacts : artifacts.slice(0, 12);
        return [
            h('h2', { class: 'visually-hidden' }, 'Workflow and governance'),
            stageRail(view),
            stageDetail(view),
            h('h3', {}, 'Gates'),
            ...gates(view),
            h('h3', {}, `Deliverables (${artifacts.length})`),
            shown.length ? table(['Artifact', 'Role', 'Stage', 'Turn', 'Status'], shown.map((item) => [
                artifactLinks(item.path), item.role ?? item.agent, item.stage, item.turn, item.exists ? 'Present' : 'Missing',
            ]), 'Deliverables') : empty('No deliverables match.'),
            view.watch ? details('watch', `Watch Mode trail · ${view.watch.member}`, true,
                view.watch.trigger ? table(['Trigger', 'Value'], Object.entries(view.watch.trigger), 'Watch trigger') : empty('No trigger recorded.'),
                h('ul', {}, view.watch.audit.map((path) => h('li', {}, artifactLinks(path))))) : null,
            view.federation.length ? details('federation', `Federation members (${view.federation.length})`, false,
                table(['Sub-squad', 'Profile', 'Kind', 'Owner', 'Description'], view.federation.map((m) => [m.name, m.profile, m.kind, m.owner, m.description]), 'Federation members')) : null,
            details('decisions', `Recorded decisions (${view.decisions.length})`, ui.density === 'full',
                h('ul', { class: 'mc-list' }, view.decisions.map((item) => h('li', {},
                    artifactLinks(`${view.root.path}/decisions.md`, { anchor: item.anchor, label: item.title }),
                    h('div', { class: 'muted mc-small' }, item.summary))))),
        ];
    }

    // ---- review view -------------------------------------------------------

    function verdictBadge(verdict, status) {
        const tone = verdict === 'Pass' ? 'complete' : verdict === 'Fail' ? 'blocked' : verdict ? 'conditions' : 'not-recorded';
        const [glyph] = STATUS[tone];
        return h('span', { class: `mc-status mc-status-${tone}` }, `${glyph} ${verdict ?? `No verdict (${status})`}`);
    }

    function reviewList() {
        if (!ui.reviews.length) return empty('No reviews yet. Records appear after the Squad Reviewer finishes a review.');
        return h('ul', { class: 'mc-review-list' }, ui.reviews.map((item) => h('li', {}, h('button', {
            type: 'button', class: 'mc-review-item', 'data-focus-key': `review:${item.key}`,
            'aria-current': item.key === ui.reviewKey ? 'true' : null,
            onClick: () => selectReview(item.key),
        },
            h('strong', {}, item.title),
            verdictBadge(item.verdict, item.status),
            h('span', { class: 'mc-small muted' }, `${item.type === 'record' ? 'Squad record' : item.type === 'markdown' ? 'Markdown only' : 'Workspace Code Review (HVE Core, not squad-bound)'} · ${SEVERITIES.map((s) => `${item.counts[s]} ${s}`).join(' · ')}${item.counts.closed ? ` · ${item.counts.closed} closed` : ''}`)))));
    }

    function freshnessBanner(review) {
        const state = review.freshness?.state ?? 'unknown';
        const label = state === 'stale' ? '⚠ Stale' : state === 'fresh' ? '✓ Fresh' : '? Unknown';
        return h('div', { class: `mc-banner mc-banner-${state}`, role: state === 'stale' ? 'alert' : 'status' },
            h('strong', {}, label), ` ${review.freshness?.detail ?? ''} `,
            h('span', { class: 'mc-small muted' }, `Checked ${when(review.freshness?.checkedAt)}`));
    }

    function coverageBoard(review) {
        const laneOf = (area) => (['needs-review', 'in-progress', 'reviewed'].includes(area.status) ? area.status : 'not-cleared');
        return h('div', { class: 'mc-board' }, LANES.map(([lane, label]) => {
            const areas = review.areas.filter((area) => laneOf(area) === lane);
            return h('section', { class: `mc-lane mc-lane-${lane}`, 'aria-label': `${label}: ${areas.length}` },
                h('h4', {}, `${label} (${areas.length})`),
                areas.map((area) => h('article', { class: 'mc-area' },
                    h('strong', {}, area.label),
                    lane === 'not-cleared' ? h('div', { class: 'mc-small' }, area.status.replace('-', ' ')) : null,
                    h('ul', { class: 'mc-list mc-small' }, area.files.slice(0, ui.density === 'full' ? 50 : 4).map((file) => h('li', {},
                        review.diffAvailable
                            ? button(file.path, () => showDiff(review.key, file.fileId), { class: 'link-btn', key: `file:${area.id}:${file.fileId}` })
                            : h('span', {}, file.path),
                        file.omission ? h('span', { class: 'muted' }, ' (not captured)') : null))))));
        }));
    }

    function traceSection(review) {
        const trace = review.trace ?? { status: 'not-assessed' };
        const chain = [['Research', trace.researchRefs], ['Acceptance criteria', trace.acceptanceRefs], ['Plan', trace.planRefs], ['Council conditions', trace.conditionRefs], ['Implementation', trace.implementationRefs]];
        return h('div', { class: 'surface-card mc-card' },
            h('h3', {}, 'Why these changes & plan traceability'),
            review.changeReasons?.length
                ? h('ol', {}, review.changeReasons.map((reason) => h('li', {}, h('strong', {}, reason.title), ` — ${reason.why}`)))
                : h('ul', {}, review.areas.filter((a) => a.reason).map((area) => h('li', {}, h('strong', {}, area.label), ` — ${area.reason}`))),
            h('p', {}, h('strong', {}, `Plan conformance: ${trace.status}`), trace.status !== 'not-assessed' ? ' (as cited by the review record)' : ''),
            h('ul', { class: 'mc-chain' }, chain.map(([label, refs]) => h('li', {}, h('span', { class: 'mc-chain-step' }, label),
                refs?.length ? refs.map((ref) => artifactLinks(ref)) : h('span', { class: 'muted' }, 'not cited')))));
    }

    async function setMark(reviewKey, finding, patch) {
        try {
            const { mark } = await call('/api/mission/marks', { key: reviewKey, findingId: finding.id, ...patch });
            Object.assign(finding, mark);
            keepPlace(main, renderMain);
            refresh();
        } catch (err) {
            showToast(err.message);
        }
    }

    function findingItem(review, finding) {
        const where = finding.location ? `${finding.location.path}${finding.location.line ? `:${finding.location.line}` : ''}` : null;
        return h('li', { class: `mc-finding${finding.seen ? ' is-seen' : ''}`, id: `mcFinding-${finding.id}`, tabindex: '-1', 'data-focus-key': `finding:${finding.id}` },
            h('div', {},
                chip(finding.severity, `mc-sev mc-sev-${finding.severity}`),
                finding.category ? chip(finding.category) : null,
                finding.pack ? chip(`pack: ${finding.pack}`) : null,
                finding.disposition ? chip(finding.disposition) : null),
            h('p', {}, finding.label),
            h('div', { class: 'mc-links' },
                where && finding.anchor && review.diffAvailable
                    ? button(where, () => showDiff(review.key, finding.anchor.fileId, finding.anchor), { class: 'mc-evidence', key: `ev:${finding.id}`, ariaLabel: `Show captured diff at ${where}` })
                    : where ? button(where, () => openInEditor(finding.location.path, finding.location.line), { class: 'mc-evidence', key: `ev:${finding.id}`, ariaLabel: `Open ${where} in editor (no captured diff)` }) : h('span', { class: 'muted' }, 'No file anchor'),
                button('Seen', () => setMark(review.key, finding, { seen: !finding.seen }), { key: `seen:${finding.id}`, pressed: Boolean(finding.seen) }),
                button('Bookmark', () => setMark(review.key, finding, { bookmark: !finding.bookmark }), { key: `bm:${finding.id}`, pressed: Boolean(finding.bookmark) })));
    }

    function findingsSection(review) {
        const shown = ui.shownFindings.get(ui.reviewKey) ?? new Set();
        let findings = review.findings.filter((finding) => shown.has(finding.id));
        if (ui.bookmarksOnly) findings = findings.filter((finding) => finding.bookmark);
        const open = findings.filter((finding) => !CLOSED_DISPOSITIONS.includes(finding.disposition));
        const closed = findings.filter((finding) => CLOSED_DISPOSITIONS.includes(finding.disposition));
        return h('div', { class: 'mc-card' },
            h('h3', {}, `Findings & evidence (${closed.length ? `${open.length} open · ${closed.length} closed` : open.length})`),
            ui.pendingNew ? button(`Show ${ui.pendingNew} new finding${ui.pendingNew > 1 ? 's' : ''}`, revealFindings, { class: 'primary-btn', key: 'show-new' }) : null,
            button(ui.bookmarksOnly ? 'Show all' : 'Bookmarked only', () => { ui.bookmarksOnly = !ui.bookmarksOnly; keepPlace(main, renderMain); }, { key: 'bookmarks', pressed: ui.bookmarksOnly }),
            SEVERITIES.map((severity) => {
                const group = open.filter((finding) => finding.severity === severity);
                if (!group.length) return null;
                const expanded = ['Critical', 'High'].includes(severity) || ui.density === 'full';
                return details(`sev:${ui.reviewKey}:${severity}`, `${severity} (${group.length})`, expanded,
                    h('ul', { class: 'mc-findings' }, group.map((finding) => findingItem(review, finding))));
            }),
            closed.length ? details(`closed:${ui.reviewKey}`, `Resolved or rejected (${closed.length})`, ui.density === 'full',
                h('ul', { class: 'mc-findings' }, closed.map((finding) => findingItem(review, finding)))) : null,
            !review.findings.length ? empty(review.status === 'complete' ? 'No findings recorded.' : 'No findings recorded; coverage is incomplete, so this is not a clean result.') : null);
    }

    function reviewDetail() {
        const review = ui.review;
        if (!review) return empty('Select a review.');
        const target = review.target ?? {};
        return h('div', {},
            h('div', { class: 'surface-card mc-card' },
                h('h2', {}, review.title),
                h('p', {}, verdictBadge(review.verdict, review.status), ' ',
                    chip(`status: ${review.status}`), review.origin ? chip(review.origin) : null,
                    review.coreOutcome ? chip(`Core outcome: ${review.coreOutcome}`) : null),
                h('p', {}, `Target: ${target.kind ?? 'unknown'}${target.id ? ` ${String(target.id).slice(0, 60)}` : ''} · base ${shortSha(target.baseSha)} → head ${shortSha(target.headSha)}`,
                    target.basis === 'hand-off' && target.headSha ? ' (HEAD at hand-off)' : target.basis === 'declared' ? ' (declared by the reviewer)' : '',
                    !target.headSha && review.observation?.headSha ? ` · HEAD at hand-off ${shortSha(review.observation.headSha)}` : ''),
                review.source?.markdownRef ? h('p', {}, artifactLinks(review.source.markdownRef, { label: 'Canonical review record' })) : null,
                freshnessBanner(review),
                review.reasons?.map((reason) => h('p', { class: 'mc-note' }, reason.message)),
                review.captureStatus === 'changed' ? h('p', { class: 'mc-error' }, 'The captured snapshot changed after this record was written; its diff is not shown.') : null,
                review.captureStatus === 'missing' ? h('p', { class: 'mc-error' }, 'The captured snapshot is missing.') : null,
                review.coreStateRef ? button('Open in Code Review', async () => {
                    try {
                        await call('/api/mission/action', { op: 'open-review', stateRef: review.coreStateRef });
                    } catch (err) {
                        showToast(err.message);
                    }
                }, { key: 'open-code-review' }) : null),
            review.areas.length ? h('div', { class: 'mc-card' }, h('h3', {}, 'Coverage board'), coverageBoard(review),
                review.omissions?.length ? h('p', { class: 'mc-small muted' }, `${review.omissions.length} file(s) not captured (${[...new Set(review.omissions.map((o) => o.kind))].join(', ')}).`) : null)
                : h('p', { class: 'mc-note' }, 'Coverage is not assessed for this review.'),
            traceSection(review),
            findingsSection(review),
            ui.density === 'full' && review.perspectives?.length ? details('perspectives', 'Review perspectives', false,
                table(['Perspective', 'Decision', 'Reason'], review.perspectives.map((p) => [p.perspective, p.decision, p.reason]), 'Perspectives')) : null,
            review.discussion?.length ? details('discussion', `Captured PR discussion (${review.discussion.length})`, false,
                h('ul', { class: 'mc-list' }, review.discussion.map((item) => h('li', {}, h('strong', {}, item.author || 'unknown'), item.path ? ` · ${item.path}${item.line ? `:${item.line}` : ''}` : '', ` · ${item.resolution}`, h('p', {}, item.body))))) : null,
            h('p', { class: 'mc-small muted' }, 'Read-only: Studio never edits source, posts comments, approves or merges. Your sign-off stays explicit.'));
    }

    function reviewView() {
        return [h('div', { class: 'mc-split' },
            h('nav', { 'aria-label': 'Reviews', class: 'mc-split-list' }, h('h3', {}, 'Reviews'), reviewList(),
                button('Request a review', () => openCapability('review'), { key: 'request-review' })),
            h('div', { class: 'mc-split-detail' }, reviewDetail()))];
    }

    // ---- telemetry view ---------------------------------------------------

    function ceilingBlock(ceiling) {
        if (ceiling.state === 'not-configured' || ceiling.state === 'unavailable') {
            return h('p', {}, ceiling.state === 'unavailable' ? 'No state recorded.' : 'No cost ceiling is configured for this run.');
        }
        return h('div', {},
            h('p', {}, `${money(ceiling.spentUsd)} of ${money(ceiling.ceilingUsd)} (${ceiling.percent}%) · next admitted wave ${money(ceiling.admissionUsd)} · ${ceiling.state}`),
            h('progress', { max: '100', value: String(ceiling.percent), 'aria-label': 'Cost ceiling used' }),
            h('p', { class: 'muted mc-small' }, `${ceiling.basis ?? ''} · confidence ${ceiling.confidence ?? '—'} · ${ceiling.reason ?? ''}`));
    }

    function telemetryView() {
        const data = ui.telemetry;
        if (!data) return [empty('Loading telemetry…')];
        const ledger = data.ledger;
        const total = ledger?.total;
        const turns = new Map();
        for (const entry of data.timeline) {
            const key = entry.turn ?? '—';
            if (!turns.has(key)) turns.set(key, []);
            turns.get(key).push(entry);
        }
        const ordered = [...turns.entries()].reverse();
        return [
            h('h2', { class: 'visually-hidden' }, 'Execution and telemetry'),
            h('div', { class: 'mc-metrics' },
                [['Basis', ledger ? ledger.basis : 'no ledger'], ['Cost', total ? money(total.costUsd) : '—'], ['Credits', total ? number(total.credits) : '—'],
                    ['Uncached input', total ? number(total.input) : '—'], ['Cache read', total ? number(total.cacheRead) : '—'],
                    ['Cache write', total ? number(total.cacheWrite) : '—'], ['Output', total ? number(total.output) : '—']]
                    .map(([label, value]) => h('div', { class: 'mc-metric' }, h('span', { class: 'mc-small muted' }, label), h('strong', {}, value)))),
            data.journal ? h('p', { class: 'mc-note' }, `Exact host accounting recorded through ${when(data.journal.through)} (${data.journal.sessions} session(s)).`) : null,
            ledger?.notes?.map((note) => h('p', { class: 'mc-small muted' }, note)),
            h('div', { class: 'surface-card mc-card' }, h('h3', {}, 'Cost ceiling'), ceilingBlock(data.ceiling)),
            ledger?.usage?.length ? h('div', { class: 'mc-card' }, h('h3', {}, 'Per-role ledger'),
                table(['Role', 'Turns', 'Input', 'Cache read', 'Cache write', 'Output', 'Cost', 'Basis'], ledger.usage.map((row) => [
                    row.role, number(row.turns), number(row.input), number(row.cacheRead), number(row.cacheWrite), number(row.output), money(row.costUsd), row.basis,
                ]), 'Per-role usage')) : null,
            data.agents.length ? details('agents', 'Per-agent history totals and cache efficiency', ui.density === 'full',
                table(['Agent', 'Role', 'Dispatches', 'Models', 'Cache hit'], data.agents.map((a) => [a.agent, a.role, number(a.dispatches), a.models.join(', '), a.cacheHitRate === null ? '—' : `${a.cacheHitRate}%`]), 'Per-agent totals')) : null,
            h('h3', {}, 'Role & subagent timeline'),
            ordered.length ? h('ul', { class: 'mc-tree' }, ordered.slice(0, ui.density === 'full' ? 100 : 8).map(([turn, entries], index) => h('li', {},
                details(`turn:${turn}`, `Turn ${turn} · Coordinator → ${entries.filter((e) => !e.orchestration).map((e) => e.agent).join(', ') || 'no dispatch'}`, index < 2,
                    h('ul', {}, entries.map((entry) => h('li', { class: 'mc-timeline-item' },
                        h('strong', {}, entry.agent), entry.role ? ` (${entry.role})` : '', ` — ${entry.title}`,
                        h('div', { class: 'mc-small muted' }, [
                            when(entry.timestamp),
                            entry.model ? `${entry.model}${entry.modelSource ? ` [${entry.modelSource}]` : ''}` : null,
                            entry.observedModel ? `observed ${entry.observedModel}` : null,
                            entry.route,
                            entry.tokens ? `in ${number(entry.tokens.input)} · cache ${number(entry.tokens.cacheRead)}/${number(entry.tokens.cacheWrite)} · out ${number(entry.tokens.output)} (${entry.basis})` : null,
                        ].filter(Boolean).join(' · ')),
                        h('div', {}, entry.artifacts.map((a) => artifactLinks(a.path)), artifactLinks(entry.historyPath, { label: 'history' }))))))))) : empty('No history recorded.'),
            h('h3', {}, 'Live session subagents'),
            data.live?.runs?.length ? table(['Agent', 'Status', 'Started', 'Duration', 'Model', 'Tokens'], data.live.runs.slice(0, 40).map((run) => [
                run.parentId ? `↳ ${run.agent}` : run.agent, run.status, when(run.startedAt), duration(run.durationMs), run.model, number(run.totalTokens),
            ]), 'Live subagents') : empty('No subagent events observed in this session.'),
            data.live?.compactions ? h('p', { class: 'mc-small' }, `Context compactions this session: ${data.live.compactions}`) : null,
            h('h3', {}, 'Governance report'),
            data.reports.length ? h('ul', { class: 'mc-list' }, data.reports.map((path) => h('li', {}, h('span', {}, path, ' '),
                button('Preview', () => previewReport(path), { class: 'link-btn', key: `report:${path}` }),
                button('Open in Editor', () => openInEditor(path), { class: 'link-btn', key: `report-open:${path}` })))) : empty('No governance report has been generated.'),
            button('Generate governance report', () => openCapability('governance-report'), { key: 'gen-report' }),
            h('p', { class: 'mc-small muted' }, 'Metadata, counts, models and artifact links only; prompts and tool payloads are never shown here.'),
        ];
    }

    async function previewReport(path) {
        try {
            const { url } = await call('/api/mission/report', { path });
            showDialog(path, h('iframe', { src: url, sandbox: '', class: 'mc-report', title: `Governance report ${path}` }));
        } catch (err) {
            showToast(err.message);
        }
    }

    // ---- capabilities view ---------------------------------------------------

    function capabilitiesView() {
        const data = ui.capabilities;
        if (!data) return [empty('Loading capabilities…')];
        const search = h('input', { type: 'search', class: 'text-input', placeholder: 'Search every HVE Squad capability…', 'aria-label': 'Search capabilities', value: ui.capabilitySearch, 'data-focus-key': 'cap-search' });
        search.addEventListener('input', () => { ui.capabilitySearch = search.value; keepPlace(main, renderMain); });
        const query = ui.capabilitySearch.toLowerCase();
        const families = [...new Set(data.capabilities.map((c) => c.family))];
        const view = ui.view;
        const activePacks = new Set(view?.run?.packs ?? []);
        return [
            h('h2', { class: 'visually-hidden' }, 'Capabilities'),
            h('p', {}, 'Every request is previewed first, then handed to the owning HVE Squad agent. Gates and approvals stay in chat.'),
            search,
            families.map((family) => {
                const items = data.capabilities.filter((c) => c.family === family && (!query || `${c.title} ${c.summary} ${c.agent ?? ''} ${c.skill ?? ''}`.toLowerCase().includes(query)));
                if (!items.length) return null;
                return h('section', {}, h('h3', {}, family), h('div', { class: 'mc-grid' }, items.map((c) => h('article', { class: 'surface-card mc-capability' },
                    h('h4', {}, c.title), h('p', { class: 'muted' }, c.summary),
                    h('p', { class: 'mc-small' }, c.skill ? `Skill: ${c.skill}` : c.canvas ? 'Canvas' : c.agent ?? 'Current agent'),
                    c.note ? h('p', { class: 'mc-small mc-note' }, c.note) : null,
                    button('Prepare request', () => openCapability(c.id), { key: `cap:${c.id}`, ariaLabel: `Prepare ${c.title} request` })))));
            }),
            view?.roster?.length ? details('roster', `Roster explorer (${view.roster.length} roles)`, ui.density === 'full',
                table(['Role', 'Primary agent', 'Alternates', 'Selection cue', 'Tier', 'Model', 'Last activity'], view.roster.map((r) => [
                    r.role, r.agent, r.alternates.join(', '), r.cue, r.tier, r.model, r.lastTurn ? `turn ${r.lastTurn}: ${r.lastOutcome}` : 'none',
                ]), 'Roster')) : null,
            details('profiles', `Profiles (${data.profiles.length})`, false,
                table(['Profile', 'For'], data.profiles.map((p) => [`${p.id}${view?.run?.profile === p.id ? ' (active)' : ''}`, p.summary]), 'Profiles')),
            details('packs', `Packs (${data.packs.length})`, false,
                table(['Pack', 'What it adds', 'In this squad'], data.packs.map((p) => [p.title, p.summary, activePacks.has(p.id) ? 'Active' : 'Not enabled']), 'Packs')),
        ];
    }

    // ---- orchestration ---------------------------------------------------------

    function renderMain() {
        const content = ui.tab === 'review' ? reviewView() : ui.tab === 'telemetry' ? telemetryView() : ui.tab === 'capabilities' ? capabilitiesView() : workflowView();
        main.replaceChildren(...content.flat(3).filter(Boolean));
    }

    function render() {
        root.dataset.drawer = ui.drawer ?? '';
        keepPlace(main, () => {
            renderHeader();
            renderTabs();
            renderNavigator();
            renderMain();
            renderSteering();
        });
    }

    function trackFindings(review) {
        const shown = ui.shownFindings.get(review.key);
        const ids = review.findings.map((finding) => finding.id);
        if (!shown) {
            ui.shownFindings.set(review.key, new Set(ids));
            ui.pendingNew = 0;
        } else {
            ui.pendingNew = ids.filter((id) => !shown.has(id)).length;
        }
    }

    function revealFindings() {
        if (!ui.review) return;
        ui.shownFindings.set(ui.review.key, new Set(ui.review.findings.map((finding) => finding.id)));
        ui.pendingNew = 0;
        keepPlace(main, renderMain);
        announce('New findings are shown.');
    }

    async function loadTab() {
        const rootId = ui.rootId;
        const sameRoot = () => rootId === ui.rootId;
        if (ui.tab === 'review') {
            const { reviews } = await call('/api/mission/reviews');
            if (!sameRoot()) return;
            ui.reviews = reviews;
            if (!ui.reviews.some((item) => item.key === ui.reviewKey)) ui.reviewKey = ui.reviews[0]?.key ?? null;
            await loadReview(ui.reviewKey);
        } else if (ui.tab === 'telemetry') {
            const telemetry = await call('/api/mission/telemetry');
            if (sameRoot()) ui.telemetry = telemetry;
        } else if (ui.tab === 'capabilities') {
            const capabilities = await call('/api/mission/capabilities');
            if (sameRoot()) ui.capabilities = capabilities;
        }
    }

    /** Applies a review only if it is still the selected one when it arrives. */
    async function loadReview(key) {
        const rootId = ui.rootId;
        const review = key ? await call('/api/mission/review', { key }) : null;
        if (rootId !== ui.rootId || key !== ui.reviewKey) return;
        ui.review = review;
        if (review) trackFindings(review);
    }

    async function load() {
        const rootId = ui.rootId;
        const view = await call('/api/mission/view');
        // Another squad was picked meanwhile; the queued pass loads it.
        if (rootId !== ui.rootId) return false;
        ui.view = view;
        ui.rootId = view.root?.id ?? null;
        ui.fingerprint = view.fingerprint;
        await loadTab();
        const active = view.stages.find((stage) => stage.current)?.id ?? null;
        if (ui.follow && active && active !== ui.activeStage) {
            ui.stage = active;
            announce(`Following: ${active} stage.`);
        }
        ui.activeStage = active;
        return true;
    }

    /** Single-flight refresh: concurrent requests coalesce into one more pass. */
    async function refresh(manual = false) {
        if (!ui.active) return;
        ui.queued = true;
        ui.inFlight ??= (async () => {
            while (ui.queued) {
                ui.queued = false;
                try {
                    if (await load()) render();
                } catch (err) {
                    showToast(`Mission Control: ${err.message}`);
                }
            }
            ui.inFlight = null;
        })();
        await ui.inFlight;
        if (manual) announce('Refreshed.');
    }

    async function poll() {
        if (!ui.active || !ui.live || document.hidden || ui.inFlight) return;
        try {
            const { fingerprint } = await call('/api/mission/fingerprint');
            if (fingerprint !== ui.fingerprint) await refresh();
        } catch {
            // The next tick retries.
        }
    }

    function schedule() {
        clearInterval(ui.timer);
        ui.timer = ui.active && ui.live ? setInterval(poll, POLL_MS) : null;
    }

    async function switchRoot(rootId) {
        ui.rootId = rootId;
        ui.reviewKey = null;
        ui.review = null;
        ui.telemetry = null;
        ui.stage = null;
        ui.filter = '';
        ui.attention = -1;
        ui.pendingNew = 0;
        await refresh();
        main.focus({ preventScroll: true });
        announce(`Showing ${ui.view?.root?.name ?? 'squad'}.`);
    }

    async function selectTab(id) {
        ui.tab = id;
        render();
        try {
            await loadTab();
        } catch (err) {
            showToast(err.message);
        }
        render();
    }

    async function selectReview(key) {
        ui.reviewKey = key;
        ui.pendingNew = 0;
        try {
            await loadReview(key);
        } catch (err) {
            showToast(err.message);
        }
        keepPlace(main, renderMain);
    }

    async function selectStage(id) {
        ui.stage = id;
        if (ui.tab !== 'workflow') await selectTab('workflow');
        else render();
    }

    function setDensity(density) {
        ui.density = density;
        ui.openDetails.clear();
        savePreference({ missionDensity: density });
        render();
    }

    function toggleDrawer(name) {
        ui.drawer = ui.drawer === name ? null : name;
        render();
        if (ui.drawer) {
            const drawer = name === 'nav' ? navigator : steering;
            drawer.querySelector('button, input, a')?.focus();
        } else {
            root.querySelector(`[data-focus-key="toggle-${name}"]`)?.focus();
        }
    }

    async function jumpTo(item) {
        if (ui.drawer) toggleDrawer(ui.drawer);
        const target = item.target ?? {};
        if (target.view === 'question') {
            onSwitchToGuided('progress');
            return;
        }
        if (target.view === 'review') {
            ui.tab = 'review';
            ui.reviewKey = target.reviewKey;
            await loadTab();
            ui.shownFindings.set(target.reviewKey, new Set(ui.review?.findings.map((f) => f.id)));
            ui.bookmarksOnly = false;
            const finding = ui.review?.findings.find((f) => f.id === target.findingId);
            if (finding) ui.openDetails.set(`sev:${target.reviewKey}:${finding.severity}`, true);
            render();
            const element = root.querySelector(`#mcFinding-${CSS.escape(target.findingId)}`);
            element?.scrollIntoView({ block: 'center' });
            element?.focus();
        } else if (target.view === 'telemetry') {
            await selectTab('telemetry');
            main.focus();
        } else {
            ui.stage = target.stage ?? null;
            await selectTab('workflow');
            root.querySelector(`#mcStage-${target.stage}`)?.focus();
            if (target.path) await previewArtifact(target.path, target.anchor);
        }
        announce(item.title);
    }

    function nextAttention() {
        const items = ui.view?.needsYou ?? [];
        if (!items.length) {
            announce('Nothing needs your attention.');
            showToast('Nothing needs your attention.');
            return;
        }
        ui.attention = (ui.attention + 1) % items.length;
        jumpTo(items[ui.attention]);
    }

    document.addEventListener('keydown', (event) => {
        if (!ui.active) return;
        if (event.key === 'Escape' && ui.drawer && !dialog.open) {
            event.preventDefault();
            toggleDrawer(ui.drawer);
            return;
        }
        const typing = event.target.closest?.('input, textarea, select, [contenteditable="true"]');
        if (event.key === 'n' && !event.ctrlKey && !event.metaKey && !event.altKey && !typing && !dialog.open) {
            event.preventDefault();
            nextAttention();
        }
    });
    document.addEventListener('visibilitychange', () => { if (!document.hidden && ui.active && ui.live) poll(); });

    return {
        async setActive(active, preferences = {}) {
            const changed = active !== ui.active;
            ui.active = active;
            if (!active) {
                ui.drawer = null;
                root.dataset.drawer = '';
            }
            root.hidden = !active;
            root.parentElement?.classList.toggle('is-mission', active);
            if (!changed) return;
            ui.density = preferences.missionDensity ?? ui.density;
            ui.live = preferences.missionLive ?? ui.live;
            ui.follow = preferences.missionFollow ?? ui.follow;
            schedule();
            if (active) await refresh();
        },
        /** Called for each Guided state event so questions and activity show up quickly. */
        sessionChanged(state) {
            const signature = `${state.pendingQuestion?.requestId ?? ''}|${Boolean(state.hostPermissionPending)}|${Boolean(state.agentStatus?.busy)}`;
            if (ui.active && ui.live && signature !== ui.sessionSignature) refresh();
            ui.sessionSignature = signature;
        },
    };
}
