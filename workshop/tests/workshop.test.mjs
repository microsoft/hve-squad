import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import {
  agenda, autopilotMode, clientAdvice, coachQuestion, conceptsUrl, contentByLocale, depthOptions, diagramsRequirement,
  diagramsVersion, doctorCheck, docsUrl, docsUrlFor, englishContent, frenchContent, glossary, guideUrl, installation,
  legacyRepoMarketplace, lessons, lifecycleExplainers, lifecycleSteps, locales, modeRule, newConversation, pluginId,
  pluginMarketplace, prerequisites, readFirst, readinessQuestion, readyScript, releaseName, releaseTag, routingOptions,
  scopeOptions, sources, squadReleaseUrl, squadVersion, startHereTerms, suggestedSquads, trackIds, trackModeOptions,
  tracks, troubleshooting,
} from '../src/content.ts'
import { hveSquadRelease } from '../src/hve-squad-release.ts'
import {
  addTrack, agendaMinutes, agentSelection, checkIds, checkLabel, coreCheckIds, decodeState, defaults, depths, fillNames,
  lessonMinutes, missingSetup, newConversationHow, normalizeTracks, optionalCheckIds, pickTrack, progress,
  promptBlockers, promptTermIds, promptTerms, renderPrompt, resolveConditions, routings, sessionTotals, setTrackMode,
  setupCheckId, squadNameError, storageKey, stripTerms, termById, termParts, toggleCheck, toggleTrack, visibleAgenda,
  visibleAnswers, visibleLessons, visiblePrerequisites,
} from '../src/state.ts'
import { applyRelease, collectStarter, crc32, createZip, starterFolder } from '../scripts/build-starter.mjs'
import { parseRelease, readCommittedRelease, renderReleaseModule, resolveRelease } from '../scripts/hve-squad-release.mjs'

const allPrompts = [
  readinessQuestion, readyScript, doctorCheck, installation.cli, installation.cliUpdate, installation.cliSwitchRepo, installation.cliMigrate, installation.apm,
  ...lessons.flatMap(lesson => [
    ...(lesson.setup ?? []).map(step => step.request),
    ...(lesson.flow ?? []).map(item => item.prompt),
    ...lesson.steps.flatMap(step => step.prompt ? [step.prompt] : []),
  ]),
]
const allChecked = [...coreCheckIds, ...optionalCheckIds]
const starterFiles = await collectStarter()
const starterText = path => starterFiles.find(file => file.path === path)?.content ?? ''
const knowledge = ['knowledge-docs/business-case.md', 'knowledge-docs/current-state.md', 'knowledge-docs/engineering-standards.md'].map(starterText).join('\n')
const guideText = JSON.stringify({ lessons, troubleshooting, readinessQuestion, french: { lessons: frenchContent.lessons, troubleshooting: frenchContent.troubleshooting, readinessQuestion: frenchContent.readinessQuestion } })
const lesson = id => lessons.find(item => item.id === id)
const workPrompt = id => lesson(id).flow[0].prompt
const publication = { organization: 'contoso', project: 'Northwind', participant: 'AB-', documentTarget: 'wiki:/Northwind' }

// Every non-empty set of tracks, with both product scopes.
const trackSets = Array.from({ length: 2 ** trackIds.length - 1 }, (_, mask) => trackIds.filter((_, bit) => (mask + 1) & (1 << bit)))
const combinations = trackSets.flatMap(set => scopeOptions.map(option => ({ ...defaults, ...publication, trackMode: set.length === trackIds.length ? 'all' : set.length === 1 ? 'one' : 'selected', tracks: set, scope: option.value })))
const lessonStrings = item => [
  item.goal, item.concept, item.recovery, item.timing, ...item.inputs, ...item.evidence, ...item.checks, ...(item.behaviors ?? []),
  ...(item.reviewKey ? [item.reviewKey.intro, ...item.reviewKey.items.map(entry => entry.detail)] : []),
  ...item.steps.map(step => step.body), ...(item.flow ?? []).map(flow => flow.hint),
  ...(item.setup ?? []).flatMap(step => [step.description, step.checkpoint, ...step.expected, ...(step.questions ?? []).flatMap(question => [question.ask, question.answer])]),
]

test('the agenda follows the lessons and dynamically estimates time by tracks, scope and depth', () => {
  const ordered = agenda.filter(item => item.lesson).map(item => item.lesson)
  assert.deepEqual(ordered, lessons.map(item => item.id))
  const fullTotals = sessionTotals(defaults)
  assert.equal(fullTotals.coreMinutes, 441)
  assert.equal(fullTotals.optionalMinutes, 85)
  assert.equal(fullTotals.totalMinutes, 526)
  const quickTotals = sessionTotals({ ...defaults, depth: 'quick' })
  assert.ok(quickTotals.coreMinutes < fullTotals.coreMinutes, 'quick depth shortens core session time')
  assert.equal(quickTotals.coreMinutes, 345)
  const oneFocused = sessionTotals({ ...defaults, tracks: ['powerPlatform'], scope: 'focused' })
  assert.equal(oneFocused.coreMinutes, 185)
  const oneFocusedQuick = sessionTotals({ ...defaults, tracks: ['powerPlatform'], scope: 'focused', depth: 'quick' })
  assert.equal(oneFocusedQuick.coreMinutes, 160)
  for (const item of lessons) {
    assert.ok(item.timing && item.timing.includes('min'), `${item.id} has a timing breakdown`)
    assert.ok(lessonMinutes(item, { ...defaults, depth: 'quick' }) <= lessonMinutes(item, defaults), item.id)
  }
  for (const row of visibleAgenda(defaults)) assert.ok(agendaMinutes(row, defaults) >= 0, row.title)
  assert.equal(agenda.at(-1).lesson, 'reflect')
  assert.equal(agenda.find(item => item.lesson === 'ado').optional, true)
  assert.equal(agenda.find(item => item.lesson === 'connector').optional, true)
  assert.equal(lesson('migration').minutes, 191)
  assert.match(lesson('migration').timing, /3 h 11 min/)
  assert.match(lesson('migration').flow[0].hint, /resumable/)
})

test('every lesson is complete and uniquely identified', () => {
  assert.equal(new Set(lessons.map(item => item.id)).size, lessons.length)
  assert.deepEqual(lessons.map(item => item.number), lessons.map((_, index) => String(index).padStart(2, '0')))
  for (const item of lessons) {
    assert.ok(item.goal && item.concept && item.recovery && item.timing, item.id)
    assert.ok(item.steps.length && item.checks.length && item.evidence.length && item.inputs.length, item.id)
  }
  assert.deepEqual(lessons.filter(item => item.optional).map(item => item.id), ['ado', 'connector'])
})

test('each track owns one lesson, one setup step and one team name', () => {
  assert.deepEqual(trackIds, ['azure', 'dotnet', 'powerPlatform'])
  for (const track of tracks) {
    const owned = lessons.filter(item => item.track === track.id)
    assert.deepEqual(owned.map(item => item.id), [track.lessonId], track.id)
    assert.deepEqual(owned[0].setup.map(step => step.id), [track.setupId], track.id)
    assert.ok(track.squadKey in suggestedSquads, track.id)
    assert.equal(owned[0].flow[0].prompt.squadTarget, track.squadKey, track.id)
    assert.match(knowledge, new RegExp(`\\| ${track.area} \\|[^\\n]*\\*\\*${track.label.replace('.', '\\.')}\\*\\*`), `${track.area} is delivered by ${track.label}`)
    assert.match(knowledge, new RegExp(`track-${track.slug}`), `ES-30 names the tag of ${track.id}`)
  }
})

test('every BR- and NFR- identifier belongs to a business area', () => {
  const table = starterText('knowledge-docs/business-case.md').split('\n').filter(line => /^\| BA-\d{2} \|/.test(line)).join('\n')
  const covered = new Set()
  for (const [, prefix, from, to] of table.matchAll(/\b(BR|NFR)-(\d{2})(?: to (?:BR|NFR)-(\d{2}))?/g)) {
    for (let n = Number(from); n <= Number(to ?? from); n++) covered.add(`${prefix}-${String(n).padStart(2, '0')}`)
  }
  const defined = [...starterText('knowledge-docs/business-case.md').matchAll(/^\| ((?:BR|NFR)-\d{2}) \|/gm)].map(match => match[1])
  assert.equal(defined.length, 19 + 9)
  for (const id of defined) assert.ok(covered.has(id), `${id} has a business area`)
})

test('setup: product → promote, then every track team needs only the promotion', () => {
  assert.deepEqual(lifecycleSteps.map(step => step.id), ['product-team', 'promote', 'migration-team', 'modernization-team', 'power-platform-team'])
  for (const track of tracks) {
    const step = lifecycleSteps.find(item => item.id === track.setupId)
    assert.deepEqual(step.request.requiresSetup, ['promote'], track.id)
    assert.equal(step.request.requiresChecks, undefined, track.id)
    assert.deepEqual(missingSetup({ requiresSetup: [track.setupId] }, []).map(item => item.id), ['product-team', 'promote', track.setupId])
  }
  assert.deepEqual(lifecycleSteps.find(step => step.id === 'promote').request.requiresChecks, ['product-3'])
  assert.match(checkLabel('product-3').text, /release/)
})

test('prompt metadata is consistent', () => {
  const placeholders = new Set([...Object.keys(suggestedSquads), 'trackList', 'areaList', 'teamList', 'releaseNames', 'releaseTags', 'releaseList'])
  for (const prompt of allPrompts) {
    assert.ok(['setup', 'work', 'question', 'plain', 'shell'].includes(prompt.kind), prompt.title)
    if (prompt.kind === 'setup') {
      assert.ok(prompt.lifecycle, prompt.title)
      assert.ok(prompt.text.startsWith(`${prompt.lifecycle}\n\n`), prompt.title)
    } else assert.equal(prompt.lifecycle, undefined, prompt.title)
    if (prompt.squadTarget) assert.ok(prompt.entry === 'squad-federation' && prompt.kind === 'work', prompt.title)
    if (['setup', 'work', 'question'].includes(prompt.kind)) assert.ok(prompt.entry, prompt.title)
    if (prompt.kind !== 'shell') for (const match of prompt.text.matchAll(/\{(\w+)\}/g)) assert.ok(placeholders.has(match[1]), `${prompt.title}: {${match[1]}}`)
  }
  const federationWork = allPrompts.filter(prompt => prompt.kind === 'work' && prompt.entry === 'squad-federation')
  assert.deepEqual(federationWork.map(prompt => prompt.squadTarget), ['migrationSquad', 'modernizationSquad', 'powerPlatformSquad'])
})

test('every request and lesson text renders cleanly for every choice of tracks and scope', () => {
  for (const settings of combinations) {
    for (const prompt of allPrompts) {
      if (prompt.kind === 'shell') continue
      const text = renderPrompt(prompt, settings)
      assert.doesNotMatch(text, /\{(productSquad|migrationSquad|modernizationSquad|powerPlatformSquad|trackList|areaList|teamList|releaseNames|releaseTags|releaseList)\}|\[\[|\]\]/, `${settings.tracks}/${settings.scope} · ${prompt.title}`)
    }
    for (const item of visibleLessons(settings)) {
      for (const text of lessonStrings(item)) assert.doesNotMatch(fillNames(text, settings), /\[\[|\]\]|\{(trackList|areaList|teamList|releaseNames|releaseTags|releaseList)\}/, `${item.id}: ${text.slice(0, 40)}`)
    }
  }
  assert.throws(() => resolveConditions('[[cloud:x]]', defaults), /Unknown text condition/)
})

test('only work requests carry autopilot, for every client', () => {
  for (const experience of ['app', 'cli', 'vscode']) {
    const settings = { ...defaults, ...publication, experience }
    for (const prompt of allPrompts) {
      const text = renderPrompt(prompt, settings)
      assert.equal(text.includes(autopilotMode), prompt.kind === 'work', `${experience} · ${prompt.title}`)
    }
  }
})

test('every client puts the mode, routing, depth and squad target on the first line', () => {
  for (const experience of ['app', 'cli', 'vscode']) {
    const settings = { ...defaults, experience }
    const text = renderPrompt(workPrompt('migration'), settings)
    assert.ok(text.startsWith(`${autopilotMode} routing="off" depth="standard" squad="azure-migration"\n\nPlan the move`), `${experience}: ${text.slice(0, 95)}`)
    const power = renderPrompt(workPrompt('powerplatform'), settings)
    assert.ok(power.startsWith(`${autopilotMode} routing="off" depth="standard" squad="power-platform"\n\nDesign the delivery-claims`), `${experience}: ${power.slice(0, 95)}`)
    const promote = lifecycleSteps.find(step => step.id === 'promote').request
    assert.ok(renderPrompt(promote, settings).startsWith('promote\n\n'), experience)
  }
})

test('every autopilot request carries the chosen routing (including economy) and depth, and nothing else does', () => {
  assert.deepEqual(routingOptions.map(option => option.value), ['off', 'ranked', 'economy', 'manual'])
  assert.deepEqual(routings, ['off', 'ranked', 'economy', 'manual'])
  assert.deepEqual(depthOptions.map(option => option.value), ['standard', 'quick'])
  assert.deepEqual(depths, ['standard', 'quick'])
  for (const option of [...routingOptions, ...depthOptions]) assert.ok(option.summary && option.detail, option.value)
  assert.equal(defaults.routing, 'off')
  assert.equal(defaults.depth, 'standard')
  for (const routing of routings) {
    for (const depth of depths) {
      for (const experience of ['app', 'cli', 'vscode']) {
        const settings = { ...defaults, ...publication, experience, routing, depth }
        for (const prompt of allPrompts) {
          const text = renderPrompt(prompt, settings)
          const header = text.split('\n')[0]
          if (prompt.kind === 'work') assert.ok(header.includes(`${autopilotMode} routing="${routing}" depth="${depth}"`), `${experience} ${routing} ${depth} ${prompt.title}: ${header}`)
          else assert.doesNotMatch(text, /^mode="autopilot"|\brouting="|\bdepth="/, `${experience} ${prompt.title}`)
        }
      }
    }
  }
  assert.equal(decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', routing: 'economy', depth: 'quick' } })).settings.routing, 'economy')
  assert.equal(decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', routing: 'economy', depth: 'quick' } })).settings.depth, 'quick')
  assert.equal(decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli' } })).settings.routing, 'off')
  assert.equal(decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli' } })).settings.depth, 'standard')
  assert.throws(() => decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', routing: 'fast' } })), /routing/)
  assert.throws(() => decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', depth: 'deep' } })), /depth/)
})

test('the product lesson leaves intake to the squad', () => {
  const product = lesson('product')
  assert.equal(product.flow.length, 1)
  assert.equal(product.flow[0].prompt.kind, 'work')
  assert.ok(!allPrompts.some(prompt => prompt.kind === 'question' && prompt.entry === 'squad'))
  assert.match(product.flow[0].hint, /intake validator/)
  assert.doesNotMatch(product.flow[0].prompt.text, /answers I gave/)
  assert.ok(product.answers.length >= 7)
})

test('the product request asks for numbered, tagged releases for each chosen track, in the chosen scope', () => {
  const product = workPrompt('product')
  const all = renderPrompt(product, defaults)
  assert.match(all, /tracks, each run by its own team that builds only from its own releases: Azure, \.NET and Power Platform\./)
  assert.match(all, /Cover the whole business case/)
  for (const track of tracks) {
    assert.ok(all.includes(`track tag track-${track.slug}; release tags ${releaseName(track, 1)}, ${releaseName(track, 2)} and so on`), track.id)
    assert.ok(all.includes(`Git tags ${releaseTag(track, '<n>')}`), track.id)
  }
  assert.equal(releaseTag(tracks[0], 2), 'product/azure-r2')
  assert.match(all, /Tag every item with the track that delivers it \(ES-30\)/)
  assert.match(all, /identity and authorization enabler covering workload managed identities and any per-worker HVE delivery identity boundary required by ES-40 and ES-41/)
  assert.match(all, /A track can have several releases, numbered r1, r2… in delivery order/)
  assert.match(all, /Every item planned in a release carries that release's tag as well as its track tag/)
  assert.match(all, /Azure DevOps, GitHub or Jira \(ES-39\)/)
  assert.match(all, /commit the product documents and create the Git tag of each approved release/)

  const focused = renderPrompt(product, { ...defaults, tracks: ['powerPlatform'], scope: 'focused' })
  assert.match(focused, /these tracks, each run by its own team that builds only from its own releases: Power Platform\./)
  assert.match(focused, /Cover only the business areas of those tracks — BA-03 \(Delivery claims and credit notes\) — and list the other areas as out of scope/)
  assert.match(focused, /product\/power-platform-r<n>/)
  assert.doesNotMatch(focused, /product\/azure-r|product\/dotnet-r|whole business case/)

  const init = renderPrompt(lifecycleSteps[0].request, { ...defaults, tracks: ['azure', 'dotnet'], scope: 'focused' })
  assert.match(init, /in the business areas BA-01 \(Platform and data-centre exit\) and BA-02 \(Ordering and customer self-service\)/)
  assert.match(init, /tagged releases for each delivery track \(Azure and \.NET\)/)
})

test('tracks are independent: hidden parts, answers, prerequisites and progress follow the choice', () => {
  const powerOnly = { ...defaults, tracks: ['powerPlatform'] }
  assert.deepEqual(visibleLessons(powerOnly).map(item => item.id), ['prepare', 'orient', 'product', 'ado', 'federation', 'powerplatform', 'together', 'connector', 'reflect'])
  assert.ok(!visiblePrerequisites(powerOnly).some(item => item.what.startsWith('.NET') || item.what.startsWith('Azure CLI')))
  assert.equal(visiblePrerequisites(defaults).length, prerequisites.length)
  assert.deepEqual(visibleAnswers(lesson('product').answers, { ...powerOnly, scope: 'focused' }).map(answer => answer.question.slice(0, 5)), ['OQ-04', 'OQ-05'])
  assert.equal(visibleAnswers(lesson('product').answers, { ...powerOnly, scope: 'full' }).length, lesson('product').answers.length)

  const ids = checkIds(powerOnly)
  assert.ok(!ids.core.some(id => id.startsWith('migration-') || id.startsWith('modernize-') || id.includes('migration-team')))
  assert.equal(progress(ids.core, powerOnly).percent, 100)
  assert.ok(progress(ids.core, defaults).percent < 100)

  assert.deepEqual(trackModeOptions.map(option => option.value), ['all', 'one', 'selected'])
  assert.deepEqual(normalizeTracks('all', ['dotnet']), { trackMode: 'all', tracks: trackIds })
  assert.deepEqual(normalizeTracks('one', ['powerPlatform', 'azure']), { trackMode: 'one', tracks: ['azure'] })
  assert.deepEqual(normalizeTracks('selected', []), { trackMode: 'selected', tracks: ['azure'] })
  assert.deepEqual(setTrackMode(defaults, 'one'), { trackMode: 'one', tracks: ['azure'] })
  assert.deepEqual(pickTrack({ trackMode: 'one', tracks: ['azure'] }, 'powerPlatform'), { trackMode: 'one', tracks: ['powerPlatform'] })
  assert.deepEqual(pickTrack({ trackMode: 'selected', tracks: ['azure'] }, 'dotnet'), { trackMode: 'selected', tracks: ['azure', 'dotnet'] })
  assert.deepEqual(pickTrack({ trackMode: 'selected', tracks: ['azure'] }, 'azure'), { trackMode: 'selected', tracks: ['azure'] })
  assert.deepEqual(pickTrack(defaults, 'azure'), { trackMode: 'all', tracks: trackIds })
  assert.deepEqual(addTrack({ trackMode: 'one', tracks: ['dotnet'] }, 'azure'), { trackMode: 'selected', tracks: ['azure', 'dotnet'] })
  assert.deepEqual(addTrack({ trackMode: 'selected', tracks: ['azure', 'dotnet'] }, 'powerPlatform'), { trackMode: 'all', tracks: trackIds })
  assert.ok(lesson('product').concept.includes('all tracks, one track or selected tracks'))
  assert.ok(!lesson('orient').checks.some(check => /chose my delivery tracks/.test(check)))

  assert.deepEqual(toggleTrack(['azure', 'dotnet'], 'azure'), ['dotnet'])
  assert.deepEqual(toggleTrack(['dotnet'], 'dotnet'), ['dotnet'])
  assert.deepEqual(toggleTrack(['powerPlatform'], 'azure'), ['azure', 'powerPlatform'])
})

test('the status question lists only the chosen teams and waits only for their setup', () => {
  const together = workPrompt('together')
  const all = renderPrompt(together, defaults)
  assert.match(all, /"product", "azure-migration", "dotnet-modernization" and "power-platform"/)
  assert.match(all, /Is every application change listed by "azure-migration" either done by "dotnet-modernization"/)
  const power = { ...defaults, tracks: ['powerPlatform'] }
  const powerText = renderPrompt(together, power)
  assert.match(powerText, /For each team — "product" and "power-platform" —/)
  assert.doesNotMatch(powerText, /azure-migration|dotnet-modernization/)
  assert.deepEqual(missingSetup(together, [], power).map(step => step.id), ['product-team', 'promote', 'power-platform-team'])
  assert.deepEqual(promptBlockers(together, { ...power, migrationSquad: 'Bad Name' }, ['setup:product-team', 'setup:promote', 'setup:power-platform-team']), [])
  assert.ok(promptBlockers(together, { ...power, powerPlatformSquad: '' }, allChecked).some(item => item.includes('Power Platform team name')))
})

test('the .NET track never waits for the Azure track', () => {
  const modernize = workPrompt('modernize')
  const alone = renderPrompt(modernize, { ...defaults, tracks: ['dotnet'] })
  assert.doesNotMatch(alone, /azure-migration/)
  assert.match(alone, /identify what blocks it/)
  assert.match(renderPrompt(modernize, defaults), /If the "azure-migration" team has already listed application changes, use the approaches its design selected; do not wait for it\./)
  assert.deepEqual(promptBlockers(modernize, { ...defaults, tracks: ['dotnet'] }, ['setup:product-team', 'setup:promote', 'setup:modernization-team']), [])
})

test('the Azure track treats prompt boundaries and cloud-enforced worker identity as different controls', () => {
  const migration = renderPrompt(workPrompt('migration'))
  assert.match(migration, /read-only boundaries are instruction-enforced and omit ambient Azure credentials/)
  assert.match(migration, /dedicated Microsoft Entra Agent Identities or CI OIDC with least-privilege RBAC scope/)
  assert.match(migration, /without provisioning identities, assigning RBAC or creating a Foundry resource/)
  assert.match(migration, /keep the Impactful-Action Gate/)
  assert.match(migration, /Do not deploy, sign in to Azure or create any resource/)
  assert.match(lesson('migration').steps.find(step => step.title === 'Review the identity and authorization matrix').body, /local prompt restrictions alone are not a security boundary/)
})

test('every client gets the same message, and only utility skills use a slash command', () => {
  const settings = { ...defaults, ...publication }
  for (const prompt of allPrompts) {
    if (prompt.kind === 'shell') continue
    const reference = renderPrompt(prompt, { ...settings, experience: 'cli' })
    for (const experience of ['app', 'vscode']) assert.equal(renderPrompt(prompt, { ...settings, experience }), reference, `${experience} · ${prompt.title}`)
    const { identifier } = agentSelection(prompt, { experience: 'cli' })
    if (identifier.startsWith('/')) assert.ok(reference.startsWith(`${identifier} `), prompt.title)
    else assert.doesNotMatch(reference, /^\//, prompt.title)
    assert.doesNotMatch(reference, /request="/, prompt.title)
  }
  const vscode = { ...defaults, experience: 'vscode' }
  assert.equal(renderPrompt(doctorCheck, vscode), '/squad-doctor check')
  assert.ok(renderPrompt(lifecycleSteps[0].request, vscode).startsWith('init\n\nUse the documents in knowledge-docs'))
  assert.ok(renderPrompt(lifecycleSteps[1].request, vscode).startsWith('promote\n\nWe want'))
  assert.ok(renderPrompt(lifecycleSteps[2].request, vscode).startsWith('init\n\nAdd a new team named "azure-migration"'))
  const modernize = renderPrompt(workPrompt('modernize'), vscode)
  assert.ok(modernize.startsWith(`${autopilotMode} routing="off" depth="standard" squad="dotnet-modernization"\n\nModernize`), modernize.slice(0, 110))
  assert.match(renderPrompt(workPrompt('product'), vscode), /\n- Azure: track tag track-azure; release tags azure-r1, azure-r2 and so on; release files docs\/product\/releases\/azure-r<n>\.md; Git tags product\/azure-r<n>/)
  assert.equal(renderPrompt(readinessQuestion, vscode), readinessQuestion.text)
})

test('no obsolete VS Code slash-command guidance remains', () => {
  const copy = JSON.stringify({ lessons, troubleshooting, prerequisites, installation, glossary, readFirst, clientAdvice, newConversation, lifecycleExplainers })
  const withoutSkills = copy.replaceAll(/\/squad-(?:doctor|document|governance-report|learn|connection-setup|connector-builder|external-agent-builder|foundry-exporter)(?![\w-])/g, '')
  assert.doesNotMatch(withoutSkills, /(?<![\w.-])\/squad(?:-[a-z-]+)?(?![\w/-])/)
  assert.doesNotMatch(copy, /request=|Hands a request to|skill with the same name/)
  assert.match(clientAdvice.vscode, /agents dropdown/)
})

test('every guide entry is a user-invocable agent or a utility skill that ships', async () => {
  const source = path => readFile(new URL(`../../squad-src/.github/${path}`, import.meta.url), 'utf8')
  for (const prompt of allPrompts.filter(prompt => prompt.kind !== 'shell' && prompt.kind !== 'plain')) {
    const { identifier } = agentSelection(prompt, { experience: 'cli' })
    const path = identifier.startsWith('/')
      ? `skills/${identifier.slice(1)}/SKILL.md`
      : `agents/squad/${identifier.replace('hve-squad:', '')}.agent.md`
    assert.match(await source(path), /^user-invocable: true\r?$/m, `${prompt.title} · ${path}`)
  }
})

test('every glossary term links to a section of the microsoft/hve-squad docs (in English and French)', () => {
  assert.equal(docsUrl, 'https://microsoft.github.io/hve-squad/')
  assert.equal(docsUrlFor('fr'), 'https://microsoft.github.io/hve-squad/fr/')
  assert.equal(guideUrl, 'https://microsoft.github.io/hve-squad/workshop/')
  assert.equal(new Set(glossary.map(term => term.id)).size, glossary.length)
  for (const term of glossary) {
    assert.ok(term.label && term.meaning, term.id)
    assert.match(term.url, /^https:\/\/microsoft\.github\.io\/hve-squad\/[a-z0-9-]+\.html(#[a-z0-9-]+)?$/, term.id)
    assert.ok(term.url.startsWith(docsUrl), term.id)
  }
  assert.deepEqual(frenchContent.glossary.map(term => term.id), glossary.map(term => term.id))
  for (const term of frenchContent.glossary) {
    assert.ok(term.label && term.meaning, `fr:${term.id}`)
    assert.match(term.url, /^https:\/\/microsoft\.github\.io\/hve-squad\/fr\/[a-z0-9-]+\.html(#[a-z0-9-]+)?$/, `fr:${term.id}`)
    assert.ok(term.url.startsWith(docsUrlFor('fr')), `fr:${term.id}`)
  }
  assert.equal(conceptsUrl, `${docsUrl}concepts.html`)
  assert.equal(termById('init').url, `${conceptsUrl}#init-promote-and-work-requests`)
  assert.equal(termById('init', 'fr').url, `${docsUrlFor('fr')}concepts.html#init-promote-and-work-requests`)
  assert.equal(termById('profile-table').url, `${docsUrl}usage.html#profiles`)
  assert.equal(termById('economy').url, `${docsUrl}usage.html#routing-economy`)
  assert.equal(termById('depth').url, `${docsUrl}usage.html#work-depth`)
  assert.equal(termById('connector').url, `${docsUrl}connector.html#consumer-walkthrough`)
  assert.equal(termById('worker-identity').url, `${docsUrl}worker-identity.html#why-per-worker-identity`)
  assert.equal(termById('worker-identity', 'fr').url, `${docsUrlFor('fr')}worker-identity.html#why-per-worker-identity`)
  assert.throws(() => termById('nope'), /Unknown glossary term/)
  assert.ok(startHereTerms.every(id => glossary.some(term => term.id === id)))
  for (const id of ['init', 'promote', 'profile', 'pack', 'autopilot', 'team', 'federation', 'routing', 'depth']) assert.ok(startHereTerms.includes(id), id)
})

test('lesson text links the terms it names, and the markup never leaks into what you paste', () => {
  assert.deepEqual(termParts('A [team](term:team) and [pack](term:pack).'), ['A ', { term: termById('team'), label: 'team' }, ' and ', { term: termById('pack'), label: 'pack' }, '.'])
  assert.equal(stripTerms('See [init](term:init) now'), 'See init now')
  assert.throws(() => termParts('[x](term:unknown)'), /Unknown glossary term/)
  const texts = [...lessons.flatMap(lessonStrings), ...troubleshooting.map(([, body]) => body), modeRule.body, newConversation.why]
  const linked = new Set()
  for (const text of texts) {
    for (const part of termParts(text)) if (typeof part !== 'string') linked.add(part.term.id)
    assert.doesNotMatch(stripTerms(fillNames(text, defaults)), /\]\(term:/, text.slice(0, 40))
  }
  for (const id of ['init', 'promote', 'profile', 'pack', 'autopilot', 'team', 'federation', 'routing', 'depth', 'economy', 'connector', 'doctor', 'coach']) {
    assert.ok(linked.has(id), `${id} is linked in the guide`)
  }
  for (const prompt of allPrompts) assert.doesNotMatch(prompt.text, /\]\(term:/, prompt.title)
})

test('a copied message lists the terms it uses', () => {
  const [productInit, promote, azureInit] = lifecycleSteps.map(step => step.request)
  assert.deepEqual(promptTermIds(productInit), ['init', 'team', 'profile', 'pack'])
  assert.deepEqual(promptTermIds(azureInit), ['init', 'team', 'federation', 'profile', 'pack'])
  assert.deepEqual(promptTermIds(promote), ['promote', 'federation', 'state'])
  assert.deepEqual(promptTermIds(workPrompt('product')), ['work-request', 'autopilot', 'routing', 'depth'])
  assert.deepEqual(promptTermIds(workPrompt('together')), ['federation', 'state', 'new-chat'])
  assert.ok(promptTermIds(coachQuestion).includes('coach'))
  assert.deepEqual(promptTermIds(doctorCheck), ['doctor', 'hve-core'])
  assert.deepEqual(promptTermIds(readinessQuestion), [])
  assert.deepEqual(promptTermIds(installation.cli), [])
  for (const prompt of allPrompts) for (const term of promptTerms(prompt)) assert.ok(term.url.startsWith(docsUrl), prompt.title)
  for (const prompt of allPrompts) for (const term of promptTerms(prompt, 'fr')) assert.ok(term.url.startsWith(docsUrlFor('fr')), prompt.title)
})

test('the guide asks for the core ideas to be read before Part 00', () => {
  const prepare = lesson('prepare')
  assert.match(readFirst.action, /core ideas/)
  assert.match(readFirst.body, /init, promote, team, federation, profile, pack, autopilot/)
  assert.match(readFirst.eyebrow, /before Part 00/)
  assert.match(prepare.checks.at(-1), /core ideas/)
  assert.match(prepare.checks[0], /^My northwind-workshop folder exists/)
  assert.match(prepare.checks[3], /^Copilot read the case/)
  assert.match(prepare.concept, /core ideas/)
  assert.equal(sources[1].url, conceptsUrl)
  assert.match(agenda.find(item => item.lesson === 'prepare').note, /35–45 min/)
})

test('each team setup explains what the coordinator asks and guides the new azure-cloud, dotnet and power-platform packs', () => {
  for (const step of lifecycleSteps) {
    assert.ok(lifecycleExplainers[step.request.lifecycle], step.id)
    assert.ok(step.questions?.length, step.id)
    for (const question of step.questions) assert.ok(question.ask && question.answer, step.id)
  }
  const product = lifecycleSteps[0].questions
  assert.ok(product.some(question => /federation/.test(question.ask)))
  assert.match(product.find(question => /profile/.test(question.ask)).answer, /product/)
  assert.ok(product.find(question => /profile/.test(question.ask)).terms.includes('profile-table'))
  const packs = product.find(question => /pack/.test(question.ask))
  assert.match(packs.answer, /^None\./)
  assert.match(packs.answer, /menu, not a recommendation/)
  assert.ok(packs.terms.includes('pack'))
  const azurePack = lifecycleSteps.find(step => step.id === 'migration-team').questions.find(question => /packs/.test(question.ask))
  assert.match(azurePack.answer, /^Yes to azure-cloud/)
  assert.match(azurePack.answer, /microsoft\/azure-skills/)
  assert.match(azurePack.answer, /Skip aks \(C-06/)
  assert.ok(azurePack.terms.includes('azure-cloud-pack'))
  const dotnetPack = lifecycleSteps.find(step => step.id === 'modernization-team').questions.find(question => /packs/.test(question.ask))
  assert.match(dotnetPack.answer, /^Yes to dotnet/)
  assert.match(dotnetPack.answer, /dotnet\/skills/)
  assert.match(dotnetPack.answer, /migrate-dotnet10-to-dotnet11/)
  assert.ok(dotnetPack.terms.includes('dotnet-pack'))
  const power = lifecycleSteps.find(step => step.id === 'power-platform-team').questions.find(question => /packs/.test(question.ask))
  assert.match(power.answer, /^Yes to power-platform/)
  assert.match(power.answer, /decline the preview Copilot Studio skills/)
  assert.ok(power.terms.includes('power-platform-pack'))
  assert.match(lifecycleExplainers.init.doesNot.join(' '), /no requirements, backlog, plan or code/)
  assert.match(lifecycleExplainers.init.does.join(' '), /\.copilot-tracking\/squad\//)
  assert.match(lifecycleExplainers.promote.doesNot.join(' '), /docs\/, knowledge-docs and the product\/\* Git tags stay/)
})

test('the guide explains why a new conversation is safe, and how to start one in each client', () => {
  assert.match(newConversation.why, /files under \.copilot-tracking\/squad\//)
  assert.match(newConversation.why, /nothing is lost/i)
  assert.match(newConversationHow(lifecycleSteps[0].request, { experience: 'cli' }), /type \/new, then \/agent and choose Squad Coordinator/)
  assert.match(newConversationHow(lifecycleSteps[1].request, { experience: 'app' }), /new chat[\s\S]*Squad Federation Coordinator/)
  assert.match(newConversationHow(lifecycleSteps[1].request, { experience: 'vscode' }), /agents dropdown/)
  for (const experience of ['cli', 'app', 'vscode']) assert.doesNotMatch(newConversationHow(lifecycleSteps[0].request, { experience }), /\{agent\}/)
  assert.match(lesson('together').flow[0].hint, /\[new conversation\]\(term:new-chat\)/)
  assert.ok(troubleshooting.some(([title]) => /new conversation/.test(title)))
})

test('Copilot CLI is recommended, and every client has guidance', () => {
  assert.match(clientAdvice.cli, /^Recommended/)
  assert.match(clientAdvice.app, /terminal/)
  assert.equal(defaults.experience, 'cli')
  assert.match(prerequisites.find(item => item.what === 'One Copilot client').why, /We recommend Copilot CLI/)
  assert.ok(troubleshooting.some(([title, body]) => title === 'Which Copilot client should I use?' && /Copilot CLI is recommended/.test(body)))
})

test('Part 01 prompts Squad Coach as a core step to re-imagine Northwind before planning', () => {
  const step = lesson('orient').steps.find(item => item.prompt === coachQuestion)
  assert.ok(step)
  assert.match(step.title, /Re-imagine/i)
  assert.match(step.body, /read-only/)
  assert.equal(coachQuestion.kind, 'question')
  assert.equal(coachQuestion.entry, 'squad-coach')
  assert.match(coachQuestion.text, /re-imagine/i)
  assert.match(coachQuestion.text, /azure-cloud, dotnet, power-platform/)
  assert.match(coachQuestion.text, /per-worker Entra Agent ID and least-privilege RBAC/)
  assert.match(coachQuestion.text, /Do not create or change any files/)
  assert.doesNotMatch(renderPrompt(coachQuestion, defaults), /^mode=|routing="off" depth=/)
  assert.match(agentSelection(coachQuestion, defaults).instruction, /choose Squad Coach/)
  assert.equal(agentSelection(coachQuestion, { ...defaults, experience: 'vscode' }).identifier, 'Squad Coach')
  assert.match(agentSelection(coachQuestion, { ...defaults, experience: 'app' }).identifier, /squad-coach$/)
  assert.ok(allPrompts.filter(prompt => prompt.entry === 'squad-coach').every(prompt => prompt.kind === 'question'))
  assert.ok(allPrompts.filter(prompt => prompt.kind === 'work' || prompt.kind === 'setup').every(prompt => prompt.entry !== 'squad-coach'))
})

test('optional Part 09 covers custom agents, Connector 1.1 and a zero-deploy Foundry worker identity export', () => {
  const conn = lesson('connector')
  assert.ok(conn && conn.optional)
  assert.equal(conn.number, '09')
  assert.equal(conn.minutes, 45)
  assert.equal(conn.flow.length, 3)
  assert.equal(conn.flow[0].prompt.entry, 'squad-external-agent-builder')
  assert.match(conn.flow[0].prompt.text, /Contract 1\.1/)
  assert.match(conn.flow[0].prompt.text, /transport: file/)
  assert.equal(conn.flow[1].prompt.entry, 'squad-federation')
  assert.deepEqual(conn.flow[1].prompt.requiresSetup, ['promote'])
  assert.match(conn.concept, /add/)
  assert.match(conn.concept, /replace/)
  assert.match(conn.behaviors.join(' '), /External provenance/)
  assert.equal(agentSelection(conn.flow[0].prompt, { experience: 'vscode' }).identifier, '/squad-external-agent-builder')
  assert.match(agentSelection(conn.flow[0].prompt, { experience: 'cli' }).instruction, /No agent to select[\s\S]*\/squad-external-agent-builder/)
  assert.deepEqual(conn.reviewKey.items.map(item => item.label).slice(0, 4), ['backlog-executor', 'azure-architect', 'iac-author', 'deployer'])
  assert.match(conn.reviewKey.items.find(item => item.label === 'deployer').detail, /Impactful-Action Gate/)
  const identity = conn.flow[2].prompt
  assert.equal(identity.entry, 'squad-foundry-exporter')
  assert.deepEqual(identity.requiresSetup, ['promote'])
  assert.match(identity.text, /backlog-executor/)
  assert.match(identity.text, /rbacScope=none/)
  assert.match(identity.text, /zero-Azure-ARM-RBAC/)
  assert.match(identity.text, /Do not sign in, create/)
  assert.match(identity.text, /Wait for my confirmation before generating/)
  assert.equal(agentSelection(identity, { experience: 'vscode' }).identifier, '/squad-foundry-exporter')
  assert.equal(agentSelection(identity, { experience: 'cli' }).identifier, '/squad-foundry-exporter')
  const validate = conn.steps.find(step => step.prompt?.promptId === 'connector-validate').prompt
  assert.match(validate.text, /Name -notlike "\*\.ownership\.json"/)
  assert.match(conn.steps.find(step => step.prompt?.promptId === 'foundry-identity-inspect').body, /without running a live bridge/)
})

test('custom team names flow through every request and are validated', () => {
  const settings = { ...defaults, migrationSquad: 'cloud', productSquad: 'planning' }
  const init = renderPrompt(lifecycleSteps[2].request, settings)
  assert.match(init, /named "cloud"/)
  assert.match(init, /"planning" team/)
  assert.equal(fillNames('{modernizationSquad}', settings), 'dotnet-modernization')
  for (const bad of ['', 'Azure Migration', '-x', 'azure_migration']) assert.ok(squadNameError(bad), bad)
  assert.equal(squadNameError('azure-migration'), '')
  const migration = workPrompt('migration')
  assert.throws(() => renderPrompt(migration, { ...defaults, migrationSquad: 'Bad Name' }), /lowercase/)
  assert.ok(promptBlockers(migration, { ...defaults, migrationSquad: '' }, allChecked).some(item => item.includes('Azure team name')))
})

test('Azure DevOps publication needs the Session setup details and supports Squad-led, ADO-led and Hybrid paths', async () => {
  const ado = lesson('ado')
  assert.equal(ado.flow.length, 3)
  assert.deepEqual(ado.reviewKey.items.map(item => item.label).slice(0, 3), ['Squad-led', 'ADO-led', 'Hybrid'])
  const publish = workPrompt('ado')
  assert.throws(() => renderPrompt(publish, defaults), /Session setup needs/)
  const text = renderPrompt(publish, { ...defaults, ...publication, process: '' })
  assert.match(text, /Azure DevOps organization: "contoso"/)
  assert.match(text, /Participant prefix: "AB-"/)
  assert.match(text, /its track tag \(ES-30\) and, if it is planned in a release, its release tag such as azure-r1 \(ES-31, ES-39\)/)
  assert.doesNotMatch(text, /Process:/)
  const read = ado.flow[1].prompt
  assert.equal(read.kind, 'work')
  assert.deepEqual(read.requiresChecks, undefined)
  assert.match(renderPrompt(read, { ...defaults, ...publication }), /authoritative system of record/)
  assert.match(read.text, /create no ADO item, update, comment or deletion/)
  assert.match(read.text, /ES-42/)
  assert.match(ado.flow[2].prompt.text, /ES-42 and ES-43/)
  const app = await readFile(new URL('../src/App.tsx', import.meta.url), 'utf8')
  assert.match(app, /X-MCP-Readonly/)
  assert.match(app, /X-MCP-Toolsets/)
})

test('copy stays blocked until earlier setup is confirmed', () => {
  const modernize = workPrompt('modernize')
  assert.equal(promptBlockers(modernize, defaults, []).filter(item => item.startsWith('Confirm the setup')).length, 3)
  assert.deepEqual(promptBlockers(modernize, defaults, allChecked), [])
  const promote = lifecycleSteps.find(step => step.id === 'promote').request
  const setupOnly = ['setup:product-team']
  assert.deepEqual(promptBlockers(promote, defaults, setupOnly), ['Part 02 checkpoint: "I approved the releases of each chosen track, and git tag -l "product/*" lists one tag per release."'])
  assert.deepEqual(promptBlockers(promote, defaults, [...setupOnly, 'product-3']), [])
  for (const prompt of allPrompts) for (const id of prompt.requiresChecks ?? []) assert.ok(checkLabel(id).text, id)
  assert.throws(() => checkLabel('product-99'), /Unknown checkpoint/)
})

test('unchecking a setup step also unchecks the steps that depend on it', () => {
  const all = lifecycleSteps.map(step => setupCheckId(step.id))
  assert.deepEqual(toggleCheck('setup:promote', all), ['setup:product-team'])
  assert.deepEqual(toggleCheck('setup:migration-team', all), all.filter(id => id !== 'setup:migration-team'))
  assert.deepEqual(toggleCheck('product-0', ['setup:product-team']), ['setup:product-team', 'product-0'])
})

test('saved state is validated, deduplicated, filtered and backward compatible', () => {
  const state = decodeState(JSON.stringify({ schema: 1, checked: ['product-0', 'product-0', 'gone-9'], settings: { experience: 'app', project: 'X' } }))
  assert.deepEqual(state.checked, ['product-0'])
  assert.equal(state.settings.project, 'X')
  assert.equal(state.settings.migrationSquad, 'azure-migration')
  assert.deepEqual(state.settings.tracks, trackIds)
  assert.equal(state.settings.trackMode, 'all')
  assert.equal(state.settings.scope, 'full')
  const chosen = decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', tracks: ['powerPlatform', 'azure'], scope: 'focused' } }))
  assert.deepEqual(chosen.settings.tracks, ['azure', 'powerPlatform'])
  assert.equal(chosen.settings.trackMode, 'selected')
  assert.equal(chosen.settings.scope, 'focused')
  const one = decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', trackMode: 'one', tracks: ['dotnet', 'azure'] } }))
  assert.deepEqual(one.settings, { ...one.settings, trackMode: 'one', tracks: ['azure'] })
  for (const raw of [
    'not json', '{}', 'null', '{"schema":2}',
    JSON.stringify({ schema: 1, checked: [1], settings: defaults }),
    JSON.stringify({ schema: 1, checked: [], settings: { ...defaults, experience: 'emacs' } }),
    JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', tracks: [] } }),
    JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', tracks: ['sap'] } }),
    JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', scope: 'some' } }),
    JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', trackMode: 'two' } }),
  ]) {
    assert.throws(() => decodeState(raw), raw)
  }
  assert.equal(storageKey, 'hve-squad-hands-on-workshop-v1')
})

test('progress counts core checkpoints and keeps optional parts separate', () => {
  assert.ok(optionalCheckIds.length > 0 && optionalCheckIds.every(id => id.startsWith('ado-') || id.startsWith('connector-')))
  const result = progress([...optionalCheckIds])
  assert.equal(result.core, 0)
  assert.equal(result.percent, 0)
  assert.equal(progress(coreCheckIds).percent, 100)
})

test('agent selection matches each client', () => {
  assert.match(agentSelection({ entry: 'squad', kind: 'work' }, defaults).instruction, /type \/agent/)
  assert.match(agentSelection({ entry: 'squad-federation', kind: 'setup' }, { ...defaults, experience: 'app' }).instruction, /agent list/)
  const vscode = agentSelection({ entry: 'squad-federation', kind: 'work' }, { ...defaults, experience: 'vscode' })
  assert.equal(vscode.identifier, 'Squad Federation Coordinator')
  assert.match(vscode.instruction, /agents dropdown/)
  assert.doesNotMatch(vscode.instruction, /\/squad|prompt/)
  assert.match(agentSelection({ kind: 'plain' }, defaults).instruction, /do not select a squad/)
})

test('every identifier the guide cites exists in the starter knowledge-docs', () => {
  const cited = new Set(guideText.match(/\b(BR|NFR|C|SM|CS|ES|OQ|BA|P)-\d{2}\b/g))
  assert.ok(cited.size > 40)
  for (const id of cited) assert.match(knowledge, new RegExp(`\\b${id}\\b`), id)
  for (const track of tracks) assert.match(knowledge, new RegExp(`\\| ${track.area} \\| ${track.areaName} \\|`), track.area)
})

test('every starter file the guide cites exists', () => {
  const cited = ['InvoiceStore.cs', 'EventLogErrorLogger.cs', 'OrdersController.cs', 'Web.config', 'database/003-stockpilot-exchange.sql', 'src/Northwind.OrderDesk.sln', 'src/Northwind.OrderDesk.Tests/PricingServiceTests.cs', 'tools/ready.ps1', 'tools/ready.sh']
  for (const name of cited) assert.ok(guideText.includes(name) || [readyScript.text, readyScript.bash].join().includes(name.replace('/', '\\')) || name.startsWith('tools/'), `guide mentions ${name}`)
  for (const name of cited) assert.ok(starterFiles.some(file => file.path.endsWith(name)), `starter has ${name}`)
  const legacy = starterText('database/003-stockpilot-exchange.sql')
  for (const blocker of ['xp_cmdshell', 'BULK INSERT', 'SQL Server Agent']) assert.ok(legacy.includes(blocker), blocker)
  assert.match(starterText('src/Northwind.OrderDesk.Web/Web.config'), /Integrated Security=SSPI[\s\S]*InvoiceSharePath[\s\S]*authentication mode="Windows"[\s\S]*sessionState mode="InProc"/)
})

test('the legacy suite has the 28 tests the guide promises', () => {
  const count = starterFiles.filter(file => file.path.startsWith('src/Northwind.OrderDesk.Tests/'))
    .reduce((total, file) => total + (file.content.match(/\[TestMethod\]/g) ?? []).length, 0)
  assert.equal(count, 28)
  assert.match(guideText, /28 tests/)
})

test('the starter is clean, normalized and checks the latest HVE Squad release', () => {
  const paths = starterFiles.map(file => file.path)
  for (const required of ['README.md', '.gitignore', '.gitattributes', '.github/copilot-instructions.md', 'knowledge-docs/business-case.md', 'src/Northwind.OrderDesk.sln', 'tools/ready.ps1', 'tools/ready.sh']) {
    assert.ok(paths.includes(required), required)
  }
  const standards = starterText('knowledge-docs/engineering-standards.md')
  assert.match(standards, /ES-40[\s\S]*least privilege/)
  assert.match(standards, /ES-41[\s\S]*prompt boundary/)
  assert.match(standards, /Connector 1\.1 transport provides routing and provenance, not authorization/)
  assert.match(standards, /Azure DevOps permissions are application-specific and separate from Azure ARM RBAC/)
  assert.match(standards, /ES-42[\s\S]*One system of record/)
  assert.match(standards, /ES-43[\s\S]*interactive, least-privilege reads/)
  assert.ok(!paths.some(path => /(^|\/)(bin|obj|packages|\.vs|\.git)\//.test(path)))
  for (const file of starterFiles) {
    if (/\.(ps1|sln)$/.test(file.path)) assert.ok(!/[^\r]\n/.test(file.content), `${file.path} uses CRLF`)
    else assert.ok(!file.content.includes('\r'), `${file.path} uses LF`)
    assert.doesNotMatch(file.content, /\{\{HVE_SQUAD_/, `${file.path} has no unresolved release placeholder`)
  }
  for (const script of ['tools/ready.ps1', 'tools/ready.sh']) {
    assert.match(starterText(script), /git tag starter/)
    assert.match(starterText(script), /refs\/tags\/starter/, `${script} repairs a missing tag`)
    assert.match(starterText(script), /commit\.gpgsign=false/, `${script} never prompts for signing`)
    assert.ok(starterText(script).includes(pluginId), `${script} checks the self-contained plugin`)
    assert.ok(starterText(script).includes('UNVERIFIED'), `${script} never accepts an unreadable version`)
    assert.ok(starterText(script).includes(`the guide is built for ${squadVersion}`), `${script} names ${squadVersion}`)
  }
  assert.equal(applyRelease('{{HVE_SQUAD_MINOR}}.* / {{HVE_SQUAD_VERSION}}', '1.2.3'), '1.2.* / 1.2.3')
  assert.ok(guideText.includes('git diff starter'))
})

test('the starter zip is a valid archive with matching checksums', () => {
  const zip = createZip(starterFiles)
  const end = zip.length - 22
  assert.equal(zip.readUInt32LE(end), 0x06054b50)
  assert.equal(zip.readUInt16LE(end + 10), starterFiles.length)
  let offset = zip.readUInt32LE(end + 16)
  for (const file of starterFiles) {
    assert.equal(zip.readUInt32LE(offset), 0x02014b50)
    const nameLength = zip.readUInt16LE(offset + 28)
    const name = zip.subarray(offset + 46, offset + 46 + nameLength).toString('utf8')
    assert.equal(name, `${starterFolder}/${file.path}`)
    const local = zip.readUInt32LE(offset + 42)
    const size = zip.readUInt32LE(local + 18)
    const data = zip.subarray(local + 30 + zip.readUInt16LE(local + 26), local + 30 + zip.readUInt16LE(local + 26) + size)
    assert.equal(zip.readUInt16LE(local + 8), 0)
    assert.equal(crc32(data), zip.readUInt32LE(local + 14), name)
    assert.equal(data.toString('utf8'), file.content)
    offset += 46 + nameLength
  }
})

test('the guide targets one microsoft/hve-squad release, everywhere, with pre-transfer migration', async () => {
  assert.match(squadVersion, /^\d+\.\d+\.\d+$/)
  assert.equal(squadVersion, hveSquadRelease.version)
  assert.equal(squadReleaseUrl, `https://github.com/microsoft/hve-squad/releases/tag/v${squadVersion}`)
  assert.match(installation.apm.text, new RegExp(`microsoft/hve-squad#v${squadVersion.replaceAll('.', '\\.')}`))
  assert.ok(installation.cli.text.includes(`marketplace add ${pluginMarketplace}`))
  assert.ok(installation.cli.text.includes(`plugin install ${pluginId}`))
  assert.doesNotMatch(installation.cli.text, /hve-squad-plugin|hve-squad-hve-core|Peter-N91/)
  assert.ok(installation.cliUpdate.text.includes('marketplace update hve-squad'))
  assert.ok(installation.cliUpdate.text.includes(`plugin update ${pluginId}`))
  assert.doesNotMatch(installation.cliUpdate.text, /hve-squad-plugin|hve-squad-hve-core/)
  assert.ok(installation.cliSwitchRepo.text.endsWith(installation.cli.text))
  assert.match(installation.cliSwitchRepo.text, /copilot plugin uninstall hve-squad@hve-squad\ncopilot plugin marketplace remove hve-squad/)
  assert.equal(legacyRepoMarketplace, 'Peter-N91/hve-squad#plugin')
  assert.ok(installation.cliMigrate.text.endsWith(installation.cli.text))
  assert.match(installation.cliMigrate.text, /uninstall hve-squad@hve-squad-plugin\ncopilot plugin uninstall hve-squad-hve-core@hve-squad-plugin\ncopilot plugin marketplace remove hve-squad-plugin/)
  assert.ok(sources.some(source => source.url === squadReleaseUrl))
  assert.ok(prerequisites.some(item => item.what === `HVE Squad ${squadVersion}`))
  const committed = await readCommittedRelease()
  assert.deepEqual(committed, { ...hveSquadRelease })
  assert.equal(renderReleaseModule(committed), (await readFile(new URL('../src/hve-squad-release.ts', import.meta.url), 'utf8')).replace(/\r\n/g, '\n'))
  const release = { tag_name: 'v9.8.7', html_url: 'https://github.com/microsoft/hve-squad/releases/tag/v9.8.7', published_at: '2027-01-01T00:00:00Z', draft: false, prerelease: false }
  assert.deepEqual(parseRelease(release), { version: '9.8.7', tag: 'v9.8.7', url: release.html_url, publishedAt: release.published_at })
  assert.throws(() => parseRelease({ ...release, prerelease: true }), /pre-release/)
  assert.throws(() => parseRelease({ ...release, tag_name: 'v0.19.0-pre' }), /unexpected release tag/)
})

test('release discovery uses the latest stable upstream microsoft/hve-squad release and surfaces lookup failures', async () => {
  const release = { tag_name: 'v0.22.0', html_url: 'https://github.com/microsoft/hve-squad/releases/tag/v0.22.0', published_at: '2026-11-24T23:31:48Z', draft: false, prerelease: false }
  const result = await resolveRelease({
    token: 'test-token',
    fetchImpl: async (url, options) => {
      assert.equal(url, 'https://api.github.com/repos/microsoft/hve-squad/releases/latest')
      assert.equal(options.headers.authorization, 'Bearer test-token')
      assert.ok(options.signal instanceof AbortSignal)
      return { ok: true, json: async () => release }
    },
  })
  assert.equal(result.version, '0.22.0')
  await assert.rejects(resolveRelease({ fetchImpl: async () => ({ ok: false, status: 403 }) }), /HTTP 403/)
  await assert.rejects(resolveRelease({ fetchImpl: async () => ({ ok: true, json: async () => ({ ...release, prerelease: true }) }) }), /pre-release/)
})

test('all clients use the self-contained microsoft/hve-squad plugin, with APM only as a fallback or pack-skill installer', async () => {
  const app = await readFile(new URL('../src/App.tsx', import.meta.url), 'utf8')
  assert.equal(pluginMarketplace, 'microsoft/hve-squad#plugin')
  assert.equal(pluginId, 'hve-squad@hve-squad')
  assert.match(englishContent.ui.vscodeInstallBody(pluginMarketplace, legacyRepoMarketplace, squadVersion), /Chat: Manage Plugin Marketplaces/)
  assert.match(englishContent.ui.vscodeInstallBody(pluginMarketplace, legacyRepoMarketplace, squadVersion), /Chat: Open Customizations → Plugins/)
  assert.match(englishContent.ui.vscodeApmSummary, /Fallback: install into the repository with APM/)
  assert.doesNotMatch(app, /Install both|pair must be installed|VS Code uses the APM package|hve-squad-plugin\/install-|peter-n91\.github\.io\/hve-squad\//)
  assert.match(prerequisites.find(item => item.what.startsWith('APM CLI')).why, /do not need APM/)
  assert.match(lesson('prepare').steps.find(step => step.title === 'Install HVE Squad in your client').body, /One self-contained plugin/)
  assert.ok(sources.every(source => !source.url.includes('hve-squad-plugin/') && !source.url.includes('peter-n91.github.io/hve-squad/')))
  const yaml = await readFile(new URL('../../.github/workflows/docs.yml', import.meta.url), 'utf8')
  assert.match(yaml, /HVE_SQUAD_RELEASE_REQUIRED: '1'/)
  assert.match(yaml, /'workshop\/\*\*'/)
  assert.match(yaml, /npm run docs:build/)
})

test('a required release lookup fails closed while offline development keeps the committed release', () => {
  const mockFetch = 'data:text/javascript,globalThis.fetch = async () => { throw new Error("simulated GitHub outage") }'
  const script = fileURLToPath(new URL('../scripts/hve-squad-release.mjs', import.meta.url))
  for (const [required, offline, status, message] of [
    ['1', '0', 1, /simulated GitHub outage/],
    ['0', '0', 0, /could not check the latest release: simulated GitHub outage/],
    ['0', '1', 0, /offline, committed value/],
  ]) {
    const result = spawnSync(process.execPath, ['--import', mockFetch, script], {
      encoding: 'utf8',
      timeout: 10000,
      env: { ...process.env, HVE_SQUAD_RELEASE_REQUIRED: required, HVE_SQUAD_RELEASE_OFFLINE: offline },
    })
    assert.ifError(result.error)
    assert.equal(result.status, status, result.stderr)
    assert.match(result.stdout + result.stderr, message)
  }
})

test('default settings keep routing="off" and depth="standard", while governance and pack safeguards stay explicit', () => {
  for (const settings of combinations) {
    for (const prompt of allPrompts) {
      if (prompt.kind === 'shell') continue
      const rendered = renderPrompt(prompt, settings)
      if (prompt.kind === 'work') assert.match(rendered, /^mode="autopilot" routing="off" depth="standard"/)
      assert.doesNotMatch(rendered, /^mode="autopilot"[^\n]*(?:depth="quick"|routing="economy")/)
    }
  }
  assert.match(troubleshooting.find(([title]) => title.includes('Economy'))[1], /per-turn only: quick shrinks/)
  const report = lesson('together').steps.find(step => step.title === 'Optional: a governance report').body
  for (const basis of ['exact-native', 'estimated', 'modeled', 'host-billed']) assert.ok(report.includes(basis))
  assert.match(report, /modeled counterfactual, not a measured saving/)
  const power = lesson('powerplatform')
  assert.match(power.concept, /bundled local Primary agents/)
  assert.match(power.setup[0].description, /do not silently substitute the Primary/)
  assert.match(power.setup[0].description, /no Dataverse connection, deployment or tenant changes/)
  assert.match(power.setup[0].questions.find(item => item.ask === 'Which packs?').answer, /Official skills require separate opt-in/)
  assert.doesNotMatch(lessonStrings(power).join('\n'), /install its two specialists|not seeded before they are installed|go on without those roles/)
})

test('French localization has full structural parity, clean rendering, French docs links and French prompts', () => {
  assert.deepEqual(locales, ['en', 'fr'])
  assert.equal(contentByLocale('en'), englishContent)
  assert.equal(contentByLocale('fr'), frenchContent)
  assert.deepEqual(frenchContent.lessons.map(item => item.id), lessons.map(item => item.id))
  assert.deepEqual(frenchContent.lessons.map(item => item.number), lessons.map(item => item.number))
  assert.deepEqual(frenchContent.lessons.map(item => Boolean(item.optional)), lessons.map(item => Boolean(item.optional)))
  assert.deepEqual(frenchContent.lessons.map(item => item.track), lessons.map(item => item.track))
  assert.deepEqual(frenchContent.lessons.map(item => item.checks.length), lessons.map(item => item.checks.length))
  assert.deepEqual(frenchContent.agenda.map(item => item.lesson), agenda.map(item => item.lesson))

  const frPrompts = [
    frenchContent.readinessQuestion, frenchContent.readyScript, frenchContent.doctorCheck,
    ...Object.values(frenchContent.installation),
    ...frenchContent.lessons.flatMap(item => [
      ...(item.setup ?? []).map(step => step.request),
      ...(item.flow ?? []).map(flow => flow.prompt),
      ...item.steps.flatMap(step => step.prompt ? [step.prompt] : []),
    ]),
  ]
  for (const prompt of frPrompts) {
    assert.doesNotMatch(prompt.text, /\]\(term:/, `fr:${prompt.title}`)
    if (prompt.kind === 'setup') assert.ok(prompt.text.startsWith(`${prompt.lifecycle}\n\n`), `fr:${prompt.title}`)
  }

  for (const base of combinations) {
    const frSettings = { ...base, language: 'fr' }
    for (const prompt of [...allPrompts, ...frPrompts]) {
      if (prompt.kind === 'shell') continue
      const text = renderPrompt(prompt, frSettings)
      assert.doesNotMatch(text, /\{(productSquad|migrationSquad|modernizationSquad|powerPlatformSquad|trackList|areaList|teamList|releaseNames|releaseTags|releaseList)\}|\[\[|\]\]/, `fr ${frSettings.tracks}/${frSettings.scope} · ${prompt.title}`)
    }
    for (const item of visibleLessons(frSettings)) {
      for (const text of lessonStrings(item)) {
        for (const part of termParts(text, 'fr')) {
          if (typeof part !== 'string') assert.ok(part.term.url.startsWith('https://microsoft.github.io/hve-squad/fr/'), part.term.id)
        }
        assert.doesNotMatch(stripTerms(fillNames(text, frSettings)), /\]\(term:|\[\[|\]\]|\{(trackList|areaList|teamList|releaseNames|releaseTags|releaseList)\}/, `fr:${item.id}`)
      }
    }
  }

  const frProduct = renderPrompt(workPrompt('product'), { ...defaults, language: 'fr', routing: 'economy', depth: 'quick' })
  assert.ok(frProduct.startsWith('mode="autopilot" routing="economy" depth="quick"\n\nÀ partir du dossier knowledge-docs'))
  assert.match(frProduct, /Azure, \.NET et Power Platform/)
  assert.match(frProduct, /tag de chantier track-azure/)

  const frPublish = renderPrompt(workPrompt('ado'), { ...defaults, ...publication, language: 'fr' })
  assert.match(frPublish, /Nos paramètres Azure DevOps :\nOrganisation Azure DevOps: "contoso"/)
  assert.equal(decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', language: 'fr' } })).settings.language, 'fr')
  assert.throws(() => decodeState(JSON.stringify({ schema: 1, checked: [], settings: { experience: 'cli', language: 'de' } })), /language/)
  assert.match(agentSelection(coachQuestion, { experience: 'cli', language: 'fr' }).instruction, /Dans Copilot CLI, saisissez \/agent et choisissez Squad Coach/)
})

test('sources are https and the prerequisites are tied to their part or track', () => {
  const pwsh = prerequisites.find(item => item.what.startsWith('PowerShell 7'))
  assert.equal(pwsh?.scope, 'everyone')
  assert.match(pwsh.mac, /brew install --cask powershell/)
  assert.match(starterText('tools/ready.ps1'), /'PowerShell 7\+' 'All parts'/)
  assert.match(starterText('tools/ready.sh'), /command -v pwsh[\s\S]*"PowerShell 7\+" "All parts"/)
  for (const source of sources) assert.match(source.url, /^https:\/\//)
  assert.ok(sources.some(source => source.url === `${docsUrl}worker-identity.html`))
  assert.equal(prerequisites.find(item => item.what === '.NET 10 SDK').track, 'dotnet')
  assert.equal(prerequisites.find(item => item.what === 'Azure CLI with Bicep').track, 'azure')
})

test('the Azure track draws its diagrams with the Python diagrams library and the latest Azure icons', () => {
  assert.equal(diagramsRequirement, `diagrams>=${diagramsVersion}`)
  assert.ok(Number(diagramsVersion.split('.')[1]) >= 25, 'diagrams 0.25 moved to Azure icons V18')
  const plan = renderPrompt(workPrompt('migration'), defaults)
  assert.ok(plan.includes('python-diagrams skill'), 'names the HVE Squad skill')
  assert.ok(plan.includes(`use ${diagramsRequirement} and only diagrams.azure nodes`))
  assert.match(plan, /Do not use uv\. Use system Python or a temporary Python virtual environment/)
  assert.match(plan, /embeds icon images as base64 data URIs/)
  assert.match(plan, /no SVG has a file-path xlink:href/)
  assert.match(plan, /Do not replace the diagrams with Mermaid/)
  assert.match(plan, /\(ES-38\)/)
  for (const what of ['Python 3, pip and the diagrams library', 'Graphviz']) {
    const row = prerequisites.find(item => item.what.startsWith(what))
    assert.equal(row?.track, 'azure', what)
    assert.match(row.part, /required/, what)
  }
  assert.ok(prerequisites.find(item => item.what === 'Graphviz').check === 'dot -V')
  assert.ok(!visiblePrerequisites({ tracks: ['dotnet'] }).some(item => item.what === 'Graphviz'))
  assert.match(knowledge, /\| ES-38 \|[^\n]*Python `diagrams` library \*\*0\.25\.1 or later\*\*/)
  assert.match(knowledge, /not `uv`[\s\S]*base64 `data:` URIs/)
  assert.match(starterText('tools/ready.ps1'), /Get-FirstLine 'py'[\s\S]*Get-FirstLine 'dot' @\('-V'\)/)
  assert.match(starterText('tools/ready.sh'), /command -v python3[\s\S]*command -v dot/)
  const render = lesson('migration').steps.find(step => step.title === 'Render the diagrams yourself').prompt
  assert.ok(render.text.includes(diagramsRequirement) && render.bash.includes(diagramsRequirement))
  assert.match(render.text, /py -3 -m venv/)
  assert.match(render.bash, /python3 -m venv/)
  assert.match(render.bash, /embed_svg_icons\.py/)
  const portable = lesson('migration').steps.find(step => step.title === 'Verify that SVG icons are portable').prompt
  assert.ok(portable.text.includes('xlink:)?href'))
  assert.ok(troubleshooting.some(([title]) => title === 'The architecture diagrams do not render'))
  assert.doesNotMatch(lesson('migration').recovery, /Mermaid diagrams are fine/)
})

test('the stylesheet uses the HVE Squad identity', async () => {
  const css = await readFile(new URL('../src/index.css', import.meta.url), 'utf8')
  for (const token of ['#2563eb', '#06b6d4', '#22c55e', '"Manrope"', '"Source Sans 3"', '"JetBrains Mono"', 'html[data-theme="dark"]', '@media print', '.track-option']) {
    assert.ok(css.includes(token), token)
  }
})
