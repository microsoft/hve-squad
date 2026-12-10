# Research: adapting `squad-src/` to hve-core `6ea1a7e` (issue #371)

Date: 2026-12-10 · Role: Squad Researcher · Posture: focused, no lane delegation (single continuous trace).

## 1. Executive summary

1. **The `.squad-trusted/` checkout is NOT hve-core.** It is a copy of `microsoft/hve-squad` itself (HEAD `e6b499d`, no hve-core `.github/agents/*.agent.md` outside `squad/`). Per-name verification was therefore done against the real hve-core tree at `6ea1a7e3e6bc83a985006df5bf2696972bb61bd3` through the GitHub API (read-only tree + raw frontmatter reads). Treat that as the evidence base; the Plan stage should know the trusted mirror is unusable for hve-core lookups.
2. **Most "removed" names were not removed; they were relocated.** At `6ea1a7e` hve-core's deployable surface moved from `.github/agents|skills/**` into plugin bundles under `.github/plugins/<plugin>/{agents,skills}/**` (plugins: `base`, `project-planning`, `sdlc`, `sdlc-security`, `sdlc-git`, `sdlc-azure-devops`). Only 13 agents remain under `.github/agents/` (agentic-workflows, backlog-grooming, DS&E coach, dependency-reviewer, DT Coach, DT Learning Tutor, 5 engagement-reporting agents, HVE Demo Material Builder, Issue Triage) and ~40 skills under `.github/skills/` (data-science-engineering, design-thinking, engagement-reporting, experimental, installer, security/owasp-docker, shared, setup-local-dev, session-log-canvas-update). The issue's "removed" list is the path-based diff of `.github/agents` and `.github/skills`; the **`name:` values still resolve** from the plugin paths, with the dispatchability shown below. The delta script and `Update-ApmDependencies.ps1` (`IncludeRoots` = `.github/agents|prompts|skills|instructions`) do not see `.github/plugins/**`, which is why `apm.yml` would lose these entries on a naive re-pin. This is the central decision for Plan (Section 8, Q1).
3. **The real behavioural breaks are dispatchability flips**, i.e. names that exist but now set `disable-model-invocation: true` (NODISPATCH below): `Code Review`, `RPI Agent`, `Documentation`, `Backlog Manager`, `Network ISA-95 Planner`, `Accessibility Planner`, `Accessibility Reviewer`, `Privacy Reviewer`, `RAI Reviewer`, `Security Reviewer`, `SSSC Reviewer`, `CVE Analyzer`; skills `git-commit`, `git-merge`, `git-setup`, `accessibility-coverage-matrix`, `incident-response`, `risk-register`. Only `CVE Analyzer` (Squad Vulnerability Manager narrative) and the two skills `incident-response` / `risk-register` (wrapped by `Squad Azure Diagnose` / `Squad Risk Manager`) touch squad bindings; the roster already permits charters to wrap user-invocable skills.
4. **Every roster Primary that is an hve-core agent is still dispatchable**: System Architecture Reviewer, Security Planner, SSSC Planner, RAI Planner, Privacy Planner, Accessibility Framework Assessor, Finding Deep Verifier, UX UI Designer, Functional Planner, PRD Builder, Experiment Designer, PRD Quality Reviewer, Dependency Reviewer, Issue Triage Agent, DT Coach/Tutor (all `ok`). No roster row needs a *new* thin charter on dispatchability grounds alone. Skill-backed charters (`rpi-research`, `rpi-plan`, `rpi-implement`, `rpi-review`, `rpi-challenger`, `rpi-plan-critique`, `hve-builder`, `documentation`, `code-review`, `adr-author`, `backlog-*`, `jira`, `performance-slo-planner`, `vex`, `architecture-diagrams`, `requirements-author`, `gh-code-scanning`, `gitlab`, `owasp-*`, `rai-standards`, `pull-request`, `python-foundational`) all still exist and are model-invocable under plugin paths.
5. If Plan instead decides the issue's premise (names gone) is authoritative, the fallback is: those names must be removed from roster text and charters re-pointed. Evidence says that is **not** needed for resolution; what is needed is (a) apm.yml path updates / generator fix, (b) charter+reference wording where the premise is "path `.github/skills/...`", (c) the NODISPATCH ones above.

## 2. Dispatchability and Deliverable Roots (squad-roster.instructions.md)

* **Dispatchability** (lines 102-109): a Primary must be reachable via `runSubagent`/`task`. An agent is dispatchable only when its frontmatter does NOT set `disable-model-invocation: true`; HVE Core sets that on user-invocable entry points. Never seed a NODISPATCH agent as Primary **or Alternate** (dispatch silently returns nothing and a light model does the work inline, violating Dispatch Discipline). If the only fitting agent is user-invocable the role is "thin charter needed" (squad-owned charter running the same skill) or escalated to the user. Ten squad charters exist for this reason (Researcher, Lead, Implementor, Reviewer, Challenger, Technical Writer, Prompt Engineer, Performance Planner, Observability Planner, Vulnerability Manager). A user-invocable `disable-model-invocation: true` **skill** is also not dispatchable, but a charter may wrap one. `.github/prompts/` was removed upstream at `727e262d`. A "Deferred Reviewer-Class Agents" subsection (line 111) lists four deferred *Reviewer* agents.
* **Deliverable Roots** (lines 137+): fixed per role so the Artifact Gate is a path lookup; recorded by the Scribe in `team.md`. researcher `.copilot-tracking/research/<date>/`; lead `.copilot-tracking/plans/`; developer/iac-author/pp-connector/m365-agent-integrator `.copilot-tracking/changes/`; tester/challenger/intake-validator `.copilot-tracking/reviews/`; qa-engineer `.copilot-tracking/qa/<date>/`; prompt-engineer `.copilot-tracking/prompts/`; security `.copilot-tracking/security-plans/`; (further rows follow in the file). No Deliverable Root changes are implied by this adaptation.

## 3. Current `apm.yml`

* `version: 0.22.0`; `targets: [copilot]`; `dependencies.apm` list. **194 lines contain `dd4aafb1368195376e4722d6b64fc916987f9c60`** (97 `.github/skills/...` dirs, rest agents/prompts/instructions + squad entries pinned to squad ref). Confirmed pin = `dd4aafb…`, not `6ea1a7e…`.
* Entries look like `microsoft/hve-core/.github/agents/<group>/<file>.agent.md#<sha>` and `microsoft/hve-core/.github/skills/<group>/<skill>#<sha>`; hve-core first, external cast next, squad entries last (generated by `Update-ApmDependencies.ps1`, which rewrites only `dependencies.apm`).
* Under the relocation finding, entries such as `.github/agents/accessibility/accessibility-planner.agent.md` and `.github/skills/hve-core/hve-builder` no longer exist at `6ea1a7e`; new paths are `.github/plugins/<plugin>/agents|skills/...` (list in Appendix A).

## 4. Scripts (all `#Requires -Version 7.0`, pwsh)

* `scripts/Get-HveCoreCastDelta.ps1` — read-only. Params: `-FromRef` (default: SHA pinned in apm file), `-ToRef` (default `main`), `-ApmFile apm.yml`, `-RepoSlug microsoft/hve-core`, `-SquadSourceRoot` (cross-checks removed ids against squad-src), `-MarkdownPath`, `-JsonPath`, `-GitHubOutput` (emits has_delta, is_breaking, added/removed/flipped/skill_delta/prompt_delta counts). Scans `.github/agents/**/*.agent.md`, `.github/skills/**/SKILL.md`, `.github/prompts/**/*.prompt.md` only. Example: `pwsh -File scripts/Get-HveCoreCastDelta.ps1 -ToRef 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3 -MarkdownPath delta.md -JsonPath delta.json`.
* `scripts/Update-ApmDependencies.ps1` — params `-ApmFile`, `-RepoSlug`, `-Ref` (default: current pin; resolved to commit SHA), `-IncludeRoots` (default `.github/agents`, `.github/prompts`, `.github/skills`, `.github/instructions`), `-IncludeRegex '\.md$'`, `-SquadSourceRoot`, `-SquadRepoSlug`, `-SquadRef`, plus external-cast allowlist. Clones hve-core. Moving the pin is a separate reviewed op: `pwsh -File scripts/Update-ApmDependencies.ps1 -Ref 6ea1a7e3e6bc83a985006df5bf2696972bb61bd3`. **It will not enumerate `.github/plugins/**` unless `-IncludeRoots` is extended** (verify before running; needs network/clone, which this researcher could not do: `git clone` was denied).
* `scripts/New-ChangeFragment.ps1` — params `-Type` (Added|Changed|Deprecated|Removed|Fixed|Security), `-Bump` (major|minor|patch), `-Title`, `-Body` (bullets; non-`- ` text is wrapped), `-FragmentDir`, `-Force`; `SupportsShouldProcess`. Example: `pwsh -File scripts/New-ChangeFragment.ps1 -Type Changed -Bump patch -Title 'adapt cast to hve-core 6ea1a7e' -Body '- **...** ...'`. Also `apm run change`.

## 5. `.changes/` fragment format

`.changes/unreleased/YYYYMMDD-<slug>.md`, e.g. `20261208-sync-hve-core-dd4aafb.md`:

```markdown
---
bump: patch
type: Changed
---

- Updated hve-core dependency pin to `dd4aafb` (dd4aafb1368195376e4722d6b64fc916987f9c60).
```

README rules: one new file per idea; never edit `CHANGELOG.md` or `apm.yml` `version:`; bullets start `- ` with a bold problem sentence then explanation and backticked paths; `patch` for anything extending a shipped idea (a cast adaptation = `patch`; `major` only if consumers must change something). Docs describing unreleased behaviour use `data-release-change="<fragment-name>"` markers (EN and FR sources).

## 6. At-risk names: verdicts (evidence = hve-core `6ea1a7e` tree + frontmatter)

Legend — Role: **P** roster Primary (binding), **A** Alternate, **D** descriptive/narrative/selection cue, **C** a squad charter's skill binding. "Disp." = dispatchable at `6ea1a7e`. All plugin paths are under `.github/plugins/`.

### Agents

| Name | Where used in squad-src | Verdict | Exists at 6ea1a7e? | Disp. | Replacement / action |
|---|---|---|---|---|---|
| System Architecture Reviewer | roster `architect` Primary | P | yes, `project-planning/agents/project-planning/` | yes | none; fix path/pin only |
| Security Planner | `security` Primary | P | yes `sdlc-security` | yes | same |
| SSSC Planner | `supply-chain` Primary | P | yes `sdlc-security` | yes | same |
| RAI Planner | `rai` Primary | P | yes | yes | same |
| Privacy Planner | `privacy` Primary | P | yes | yes | same |
| Accessibility Framework Assessor | `accessibility` Primary | P | yes (subagent) | yes | same |
| Finding Deep Verifier | `fact-checker` Primary | P | yes | yes | same |
| UX UI Designer | `designer` Primary | P | yes | yes | same |
| Functional Planner | `product-owner` Primary | P | yes | yes | same |
| PRD Builder | `analyst` Primary | P | yes | yes | same |
| Experiment Designer | `experimenter` Primary | P | yes (`project-planning/agents/experimental/`) | yes | same |
| PRD Quality Reviewer | `intake-validator` Primary | P | yes | yes | same |
| ADR Creator | architect Alt; many charters cite | A/D | yes (`adr-creation.agent.md`) | yes | none |
| Accessibility Surface Inventory | Alt, coordinator | A | yes | yes | none |
| BRD Builder / BRD Quality Reviewer | analyst/intake Alts, discovery gate | A | yes | yes | none |
| Meeting Analyst | researcher/analyst Alt | A | yes | yes | none |
| Codebase Profiler, Skill Assessor, Supply Chain Skill Assessor, Report Generator, RAI Skill Assessor | Alts | A | yes | yes | none |
| Vally Test Author | prompt-engineer Alt | A | yes (`sdlc`) | yes | none |
| ADO / GitHub / Jira Backlog Executor | `squad-backlog-executor` narrative | D | yes | yes | none |
| HVE Builder Reviewer | skill/narrative | D | yes (`hve-builder-review.agent.md`) | yes | none |
| RPI Researcher / RPI Plan Critic / RPI Reviewer | `squad-researcher` (8x), roster | C (lane workers) | yes, `base/agents/hve-core/subagents/` | yes | none; Researcher charter depends on RPI Researcher |
| **Backlog Manager** | backlog-executor row/charter narrative, roster-catalog (3x) | D | yes | **NO** | remove as Alternate/dispatch target; text must say user-invocable only (Squad Backlog Executor already covers it) |
| **Network ISA-95 Planner** | roster-catalog `networking` (2x) | D | yes | NO | already documented as NODISPATCH; keep wording, fix nothing but pin |
| **RPI Agent** | roster-catalog (1x) | D | yes | NO | already charter-replaced by Lead/Implementor/Researcher/Reviewer |
| **CVE Analyzer** | `squad-vulnerability-manager` (4x), roster-catalog | D/C | yes | **NO** | charter must not dispatch it; run `vex` skill directly (charter already runs `vex`); reword the 4 mentions |
| **Accessibility Reviewer**, **Privacy Reviewer**, **RAI Reviewer**, **Security Reviewer**, **SSSC Reviewer** | roster *Deferred Reviewer-Class* section, roster-catalog | D | yes | NO | consistent with existing deferral text; roster text lists four, hve-core now has five NODISPATCH reviewers (see Q4) |
| Accessibility Planner, Documentation, Code Review | roster-catalog descriptive (Planner 1x) | D | yes | NO | Documentation/Code Review are covered by Squad Technical Writer / Squad Reviewer skills |

### Skills

| Skill | Used by | Verdict | At 6ea1a7e | Model-invocable | Action |
|---|---|---|---|---|---|
| rpi-research, rpi-plan, rpi-implement, rpi-review, rpi-challenger, rpi-plan-critique | Researcher, Lead, Implementor, Reviewer, Challenger (C) | binding to charter | `base/skills/rpi/*` | yes | none (path only) |
| hve-builder | Prompt Engineer (C) | binding | `base/skills/hve-core/hve-builder` | yes | none |
| documentation | Technical Writer (C) | binding | `sdlc/skills/hve-core/documentation` | yes | none |
| code-review | Reviewer (C) | binding | `base/skills/coding-standards/code-review` | yes | none |
| adr-author, architecture-diagrams, architecture-review, c4-architecture | Azure Architect, As-Built, Cost, Deployer, IaC, Scribe docs | C/D | `project-planning` | yes | none |
| backlog-execute, backlog-management, jira, gitlab | Backlog Executor, mcp-capability, routing | C/D | `project-planning` | yes | none |
| performance-slo-planner | Performance Planner | C | `project-planning` | yes | none |
| requirements-author, outcome-hypothesis, experiment-design, functional-planner, proposal-response | requirements-quality, roster | C/D | `project-planning` | yes | none |
| vex, supply-chain-security, secure-by-design, owasp-agentic/cicd/infrastructure/llm/mcp/top-10, mcsb, security-planning, security-reviewer-formats, gh-code-scanning, rai-standards, rai-planner, privacy-by-design, privacy-standards, accessibility | various | D/C | `sdlc-security` | yes | none |
| **incident-response** | Azure Diagnose (C) | binding | `sdlc-security/skills/security/incident-response` | **NO** | allowed: charter wraps a user-invocable skill, but add explicit note; verify the charter reads it via path not via the Skill tool |
| **risk-register** | Risk Manager (C) | binding | `sdlc-security/.../risk-register` | **NO** | same |
| **accessibility-coverage-matrix**, **git-commit/merge/setup** | not referenced in squad-src | n/a | NODISPATCH | NO | nothing to change |
| pr-reference, pull-request, python-foundational, vally-tests, root-cause-analysis, causal-evidence-likelihood, statistical-hypothesis-testing, rpi, rpi-refine, rpi-walkthrough, hve-artifact-authoring | cloud-native-blueprint, mcp-capability, roster | D | `sdlc*`/`base` | yes | none |
| **setup-local-dev** (added, `.github/skills/setup-local-dev`) | none | new | root skills | check | no squad reference; optional mention only |

Also new at `.github/skills/`: `session-log-canvas-update`, `data-science-engineering/synth-data-generate`, `experimental/caveman|copilot-otel-metrics|cspell-config`; plugin-only extras: `project-planning-disclaimers`, `privacy-disclaimers`, `rai-disclaimers`, `security-disclaimers`, `ado-backlog`, `ado-build-info`, `ado-pull-request`, `github-backlog`. Prompts: none left in hve-core; squad references to `.github/prompts/...` of hve-core should be grepped (squad's own `squad.prompt.md` is squad-owned).

## 7. Per-file change list

Counts are exact grep hits of the removed names in `squad-src/.github`. Because the evidence says names still resolve, the "change" for most is **none on the name**; edits listed are for (a) NODISPATCH names, (b) wording that asserts the premise "agent/skill removed" if Plan chooses to follow the issue literally. Plan must choose A (relocation, minimal) or B (issue-literal) first (Q1).

Per-file occurrences found (agent names, skill ids):

### `squad-src/.github/agents/squad/squad-asbuilt-author.agent.md`
- Agent names present: ADR Creator x1
- Skill ids present: `adr-author` x5
### `squad-src/.github/agents/squad/squad-azure-architect.agent.md`
- Agent names present: ADR Creator x1, System Architecture Reviewer x2
- Skill ids present: `adr-author` x1, `architecture-diagrams` x1
### `squad-src/.github/agents/squad/squad-azure-diagnose.agent.md`
- Skill ids present: `incident-response` x4
### `squad-src/.github/agents/squad/squad-backlog-executor.agent.md`
- Agent names present: ADO Backlog Executor x2, Backlog Manager x1, GitHub Backlog Executor x2, Jira Backlog Executor x2
- Skill ids present: `backlog-execute` x3, `backlog-management` x1, `jira` x2
### `squad-src/.github/agents/squad/squad-challenger.agent.md`
- Skill ids present: `rpi-challenger` x4, `rpi-plan-critique` x4
### `squad-src/.github/agents/squad/squad-coordinator.agent.md`
- Agent names present: ADO Backlog Executor x1, ADR Creator x1, Accessibility Framework Assessor x1, Accessibility Surface Inventory x1, BRD Builder x1, BRD Quality Reviewer x1, Codebase Profiler x1, Experiment Designer x1, Finding Deep Verifier x1, Functional Planner x1, GitHub Backlog Executor x1, Jira Backlog Executor x1, Meeting Analyst x1, PRD Builder x1, PRD Quality Reviewer x1, Privacy Planner x1, RAI Planner x1, RAI Skill Assessor x1, Report Generator x1, SSSC Planner x1, Security Planner x1, Skill Assessor x1, Supply Chain Skill Assessor x1, System Architecture Reviewer x1, UX UI Designer x1
### `squad-src/.github/agents/squad/squad-cost-manager.agent.md`
- Agent names present: ADR Creator x1
- Skill ids present: `adr-author` x1
### `squad-src/.github/agents/squad/squad-deployer.agent.md`
- Agent names present: ADR Creator x1
- Skill ids present: `adr-author` x1
### `squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- Agent names present: ADO Backlog Executor x1, ADR Creator x1, Accessibility Framework Assessor x1, Accessibility Surface Inventory x1, BRD Builder x1, BRD Quality Reviewer x1, Codebase Profiler x1, Experiment Designer x1, Finding Deep Verifier x1, Functional Planner x1, GitHub Backlog Executor x1, Jira Backlog Executor x1, Meeting Analyst x1, PRD Builder x1, PRD Quality Reviewer x1, Privacy Planner x1, RAI Planner x1, RAI Skill Assessor x1, Report Generator x1, SSSC Planner x1, Security Planner x1, Skill Assessor x1, Supply Chain Skill Assessor x1, System Architecture Reviewer x1, UX UI Designer x1
### `squad-src/.github/agents/squad/squad-iac-author.agent.md`
- Agent names present: ADR Creator x1
- Skill ids present: `adr-author` x1
### `squad-src/.github/agents/squad/squad-implementor.agent.md`
- Skill ids present: `rpi-implement` x6
### `squad-src/.github/agents/squad/squad-lead.agent.md`
- Skill ids present: `rpi-plan` x5
### `squad-src/.github/agents/squad/squad-performance-planner.agent.md`
- Skill ids present: `performance-slo-planner` x5
### `squad-src/.github/agents/squad/squad-prompt-engineer.agent.md`
- Skill ids present: `hve-builder` x10
### `squad-src/.github/agents/squad/squad-researcher.agent.md`
- Agent names present: RPI Researcher x8
- Skill ids present: `rpi-research` x5
### `squad-src/.github/agents/squad/squad-reviewer.agent.md`
- Skill ids present: `code-review` x5, `rpi-review` x4
### `squad-src/.github/agents/squad/squad-risk-manager.agent.md`
- Skill ids present: `risk-register` x4
### `squad-src/.github/agents/squad/squad-technical-writer.agent.md`
- Skill ids present: `documentation` x5
### `squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md`
- Agent names present: CVE Analyzer x4, SSSC Reviewer x4
- Skill ids present: `vex` x6
### `squad-src/.github/instructions/squad/squad-discovery-gate.instructions.md`
- Agent names present: BRD Builder x3, BRD Quality Reviewer x1, Experiment Designer x2, PRD Builder x3, PRD Quality Reviewer x1
### `squad-src/.github/instructions/squad/squad-federation.instructions.md`
- Skill ids present: `accessibility` x1
### `squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`
- Skill ids present: `jira` x2, `python-foundational` x2
### `squad-src/.github/instructions/squad/squad-roster.instructions.md`
- Agent names present: Accessibility Framework Assessor x1, Accessibility Reviewer x1, Accessibility Surface Inventory x1, Codebase Profiler x1, Experiment Designer x1, Finding Deep Verifier x2, Functional Planner x1, Meeting Analyst x1, Privacy Planner x2, Privacy Reviewer x1, RAI Planner x1, RAI Reviewer x1, RAI Skill Assessor x1, RPI Researcher x2, Report Generator x1, SSSC Planner x2, SSSC Reviewer x2, Supply Chain Skill Assessor x2
- Skill ids present: `accessibility` x3, `documentation` x1, `hve-builder` x3, `incident-response` x1, `performance-slo-planner` x1, `risk-register` x1, `rpi-challenger` x1, `rpi-implement` x1, `rpi-plan` x1, `rpi-research` x1, `rpi-review` x1, `vex` x1
### `squad-src/.github/instructions/squad/squad-routing.instructions.md`
- Agent names present: SSSC Planner x1, Supply Chain Skill Assessor x1
- Skill ids present: `accessibility` x3, `gitlab` x1
### `squad-src/.github/instructions/squad/squad-state.instructions.md`
- Skill ids present: `adr-author` x2
### `squad-src/.github/prompts/squad/squad.prompt.md`
- Skill ids present: `accessibility` x1
### `squad-src/.github/skills/squad/SKILL.md`
- Agent names present: Finding Deep Verifier x1, RAI Planner x1, Security Planner x1, System Architecture Reviewer x1, UX UI Designer x1
### `squad-src/.github/skills/squad/references/ai-infra-blueprint.md`
- Agent names present: System Architecture Reviewer x1
### `squad-src/.github/skills/squad/references/ai-infra-platform-options.md`
- Agent names present: Security Planner x1, System Architecture Reviewer x1
- Skill ids present: `adr-author` x1, `documentation` x1
### `squad-src/.github/skills/squad/references/azure-migrate-platform-options.md`
- Agent names present: Security Planner x2, System Architecture Reviewer x1
- Skill ids present: `risk-register` x1
### `squad-src/.github/skills/squad/references/cloud-native-blueprint.md`
- Agent names present: SSSC Planner x1
- Skill ids present: `pull-request` x1
### `squad-src/.github/skills/squad/references/cloud-native-platform-options.md`
- Agent names present: SSSC Planner x1, Security Planner x1, System Architecture Reviewer x1
- Skill ids present: `rpi-implement` x1, `vex` x1
### `squad-src/.github/skills/squad/references/coordinator-legacy.md`
- Agent names present: Codebase Profiler x1, Functional Planner x1
- Skill ids present: `accessibility` x1
### `squad-src/.github/skills/squad/references/economy-mode.md`
- Skill ids present: `accessibility` x1
### `squad-src/.github/skills/squad/references/entry-schemas.md`
- Agent names present: BRD Builder x1
### `squad-src/.github/skills/squad/references/foundry-blueprint.md`
- Agent names present: RAI Planner x1, RAI Skill Assessor x1, Security Planner x1
- Skill ids present: `accessibility` x1, `owasp-agentic` x1, `rai-standards` x1
### `squad-src/.github/skills/squad/references/foundry-platform-options.md`
- Agent names present: RAI Planner x3, RAI Skill Assessor x2, Security Planner x3
### `squad-src/.github/skills/squad/references/gates-and-modes.md`
- Agent names present: BRD Quality Reviewer x1, PRD Quality Reviewer x2
### `squad-src/.github/skills/squad/references/model-routing.md`
- Skill ids present: `accessibility` x1
### `squad-src/.github/skills/squad/references/operating-procedure.md`
- Skill ids present: `adr-author` x2
### `squad-src/.github/skills/squad/references/profiles-and-packs.md`
- Skill ids present: `accessibility` x1
### `squad-src/.github/skills/squad/references/requirements-quality.md`
- Skill ids present: `requirements-author` x2
### `squad-src/.github/skills/squad/references/roster-catalog.md`
- Agent names present: ADR Creator x2, Accessibility Framework Assessor x3, Accessibility Planner x1, Accessibility Reviewer x1, Accessibility Surface Inventory x2, BRD Builder x3, BRD Quality Reviewer x2, Backlog Manager x3, CVE Analyzer x1, Codebase Profiler x5, Experiment Designer x2, Finding Deep Verifier x4, Functional Planner x3, Meeting Analyst x4, Network ISA-95 x2, PRD Builder x4, PRD Quality Reviewer x4, Privacy Planner x2, RAI Planner x5, RAI Skill Assessor x3, RPI Agent x1, RPI Researcher x1, Report Generator x2, SSSC Planner x5, SSSC Reviewer x1, Security Planner x7, Security Reviewer x1, Skill Assessor x2, Supply Chain Skill Assessor x4, System Architecture Reviewer x4, UX UI Designer x3, Vally Test Author x3
- Skill ids present: `adr-author` x1, `code-review` x1, `documentation` x2, `gh-code-scanning` x1, `gitlab` x1, `hve-builder` x5, `incident-response` x3, `owasp-agentic` x2, `performance-slo-planner` x1, `risk-register` x2, `rpi-challenger` x1, `rpi-implement` x1, `rpi-plan-critique` x1, `rpi-plan` x1, `rpi-research` x1, `security-planning` x1, `vex` x1
### `squad-src/.github/skills/squad/references/scribe-cold-charter.md`
- Skill ids present: `adr-author` x1
### `squad-src/.github/skills/squad/references/scribe-procedure.md`
- Skill ids present: `adr-author` x1
### `squad-src/.github/skills/squad/references/seed-templates.md`
- Agent names present: ADR Creator x2, Accessibility Framework Assessor x1, Accessibility Surface Inventory x2, BRD Builder x2, BRD Quality Reviewer x2, Codebase Profiler x2, Experiment Designer x1, Finding Deep Verifier x3, Functional Planner x1, Meeting Analyst x4, PRD Builder x1, PRD Quality Reviewer x1, Privacy Planner x1, RAI Planner x1, RAI Skill Assessor x2, SSSC Planner x3, Security Planner x1, Skill Assessor x2, Supply Chain Skill Assessor x2, System Architecture Reviewer x1, UX UI Designer x1, Vally Test Author x2
### `squad-src/.github/skills/squad/references/state-write-contract.md`
- Agent names present: BRD Builder x1

Specific edits under Option A (recommended):

| File | Required change |
|---|---|
| `agents/squad/squad-vulnerability-manager.agent.md` | 4x `CVE Analyzer` and 4x `SSSC Reviewer`: state that both are `disable-model-invocation: true` (user-invocable) and never dispatched; charter runs `vex` skill directly. Wording only. |
| `agents/squad/squad-backlog-executor.agent.md` | `Backlog Manager` (1x): label as user-invocable only, not dispatchable; `ADO/GitHub/Jira Backlog Executor` stay valid dispatch targets (dispatchable). |
| `agents/squad/squad-azure-diagnose.agent.md` | `incident-response` is NODISPATCH skill: add note that charter wraps it (roster lines 109 allow); no rename. |
| `agents/squad/squad-risk-manager.agent.md` | `risk-register` same note. |
| `agents/squad/squad-researcher.agent.md` | 8x `RPI Researcher`: unchanged (dispatchable); update only if the skill path is cited as `.github/skills/rpi/...` -> `.github/plugins/base/skills/rpi/...` if paths are cited (grep found none by path). |
| `squad-coordinator`, `squad-federation-coordinator` | Each lists ~25 hve-core agent names (ADO/GitHub/Jira Executor, ADR Creator, Accessibility Framework Assessor/Surface Inventory, BRD*, PRD*, Codebase Profiler, Experiment Designer, Finding Deep Verifier, Functional Planner, Meeting Analyst, Privacy/RAI/SSSC/Security Planner, RAI Skill Assessor, Report Generator, Skill Assessor, Supply Chain Skill Assessor, System Architecture Reviewer, UX UI Designer): all dispatchable; no rename. Only edit if Plan wants a stated "installed via plugin paths" note. |
| `instructions/squad/squad-roster.instructions.md` | Update "Deferred Reviewer-Class" list/count (Accessibility Reviewer, Privacy Reviewer, RAI Reviewer, Security Reviewer, SSSC Reviewer = five NODISPATCH Reviewers; text says four, verify which are named); `Accessibility Planner` and `Documentation`/`Code Review`/`RPI Agent`/`Backlog Manager`/`CVE Analyzer`/`Network ISA-95 Planner` should be named as NODISPATCH examples. Keep Dispatchability rules. |
| `skills/squad/references/roster-catalog.md` | Rows: security Alts fine; `networking` already correct; `vuln-manager`: reword CVE Analyzer; `release-engineer`, `aws-*`, `Power Platform Expert` etc. are external cast (outside scope). Remove nothing from Primary column. |
| `skills/squad/references/seed-templates.md` | Seed rows mirror catalog Primaries/Alts; all dispatchable; no change except if catalog row text changes (keep in sync). |
| `instructions/squad/squad-discovery-gate.instructions.md`, `squad-routing`, `squad-mcp-capability`, `squad-federation`, `squad-state`, `squad.prompt.md` | Names/skills cited (BRD/PRD/Experiment Designer; `accessibility`, `gitlab`, `jira`, `python-foundational`, `adr-author`) all resolve and are invocable; no edit unless path form `.github/skills/<group>/...` of hve-core appears. |
| `skills/squad/references/{ai-infra,azure-migrate,cloud-native,foundry}-*.md`, `coordinator-legacy`, `economy-mode`, `model-routing`, `profiles-and-packs`, `operating-procedure`, `scribe-*`, `requirements-quality` | Narrative names/skills only (Security Planner, RAI Planner, SSSC Planner, System Architecture Reviewer, `accessibility`, `owasp-agentic`, `rai-standards`, `risk-register`, `rpi-implement`, `vex`, `pull-request`, `adr-author`, `documentation`, `requirements-author`): all resolve; no change under Option A. |
| Charters: lead, implementor, reviewer, challenger, technical-writer, prompt-engineer, performance-planner, observability-planner, cost-manager, deployer, iac-author, asbuilt-author, azure-architect | Skill bindings (`rpi-plan`, `rpi-implement`, `rpi-review`/`code-review`, `rpi-challenger`/`rpi-plan-critique`, `documentation`, `hve-builder`, `performance-slo-planner`, `adr-author`, `architecture-diagrams`) all resolve and invocable. No change. `squad-observability-planner` cites telemetry-foundations (present, `shared/`). |

Cross-cutting required edits regardless of option: `apm.yml` entry paths (Appendix A) or generator fix; a `.changes/unreleased/` fragment (`Changed`, `patch`); tests in `tests/` that assert the roster (check tier0 roster/delta tests).

Option B (issue-literal) would instead replace each Primary above with a thin charter; this is not supported by evidence and would break roster semantics.

## 8. Open questions and risks for Plan

1. **Premise mismatch (critical):** names resolve under `.github/plugins/**`. Is the intended fix to teach `Update-ApmDependencies.ps1`/`Get-HveCoreCastDelta.ps1` about plugin roots (`-IncludeRoots` + scanning `.github/plugins/*/(agents|skills)`), or does apm accept `microsoft/hve-core/.github/plugins/...` virtual paths? Needs a maintainer decision and a network-enabled run (my `git clone` and tool access were denied; verification used GitHub API only).
2. `.squad-trusted/` contains hve-squad, not hve-core; the task's stated trust source is wrong. Plan should not rely on it.
3. Dependency duplication risk: plugin bundles may also be the unit hve-core expects consumers to install (`plugin.json`, `.github/plugin`); installing by file path could drift. Confirm with hve-core docs.
4. Reviewer-class list: five NODISPATCH reviewers now (Accessibility, Privacy, RAI, Security, SSSC) vs the four in roster; confirm which were previously listed.
5. `Accessibility Planner` is NODISPATCH — verify squad-src does not seed it as Primary (grep: only roster-catalog 1x, narrative).
6. `incident-response` and `risk-register` skills are user-invocable only; charters `Squad Azure Diagnose`/`Squad Risk Manager` rely on them. Confirm they load them by file read (allowed) rather than the Skill tool.
7. `Backlog Manager` flipped NODISPATCH: confirm it is not an Alternate anywhere (found only in backlog-executor charter and roster-catalog narrative).
8. Frontmatter checks read only the first 1500 chars of each file; a `disable-model-invocation` beyond that is unlikely but unverified.
9. Tests: unexamined `tests/` suites may pin agent lists; run tier0/tier1 after changes. Docs (EN/FR) under `docs/` referencing paths were not scanned.
10. Fragment: use `Changed`/`patch`; split into two fragments if both a script fix and a cast text change ship.

## Appendix A: plugin path map at `6ea1a7e` (name -> `.github/plugins/...`)

* `base`: agents `hve-core/rpi-agent`(NO), `coding-standards/code-review`(NO), subagents `rpi-researcher`, `rpi-plan-critic`, `rpi-reviewer`, `hve-builder-review`; skills `rpi/{rpi,rpi-research,rpi-plan,rpi-implement,rpi-review,rpi-challenger,rpi-plan-critique,rpi-refine,rpi-walkthrough}`, `hve-core/hve-builder`, `coding-standards/{code-review,hve-artifact-authoring}`.
* `project-planning`: agents `adr-creation`, `brd-builder`, `prd-builder`, `functional-planner`, `meeting-analyst`, `system-architecture-reviewer`, `ux-ui-designer`, `backlog-manager`(NO), `network-isa95-planner`(NO), `experimental/experiment-designer`, subagents `brd-quality-reviewer`, `prd-quality-reviewer`, `jira-backlog-executor`; skills adr-author, architecture-review, backlog-execute/management/plan, experiment-design, functional-planner, gitlab, jira, outcome-hypothesis, performance-slo-planner, proposal-response, requirements-author, architecture-diagrams, c4-architecture.
* `sdlc`: agents `hve-core/documentation`(NO), subagent `vally-test-author`; skills `hve-core/{documentation,vally-tests}`, `coding-standards/python-foundational`, `root-cause-analysis/*`.
* `sdlc-security`: agents accessibility-planner(NO)/reviewer(NO)/framework-assessor/surface-inventory, privacy-planner/reviewer(NO), rai-planner/reviewer(NO)/skill-assessor, security-planner, security-reviewer(NO), sssc-planner, sssc-reviewer(NO), subagents codebase-profiler, cve-analyzer(NO), finding-deep-verifier, report-generator, skill-assessor, supply-chain-skill-assessor; skills accessibility, accessibility-coverage-matrix(NO), privacy-*, rai-*, security-*, owasp-*, mcsb, vex, supply-chain-security, secure-by-design, gh-code-scanning, incident-response(NO), risk-register(NO).
* `sdlc-git`: github-backlog-executor, github-backlog, pull-request, pr-reference, git-commit/merge/setup(NO). `sdlc-azure-devops`: ado-backlog-executor, ado-backlog, ado-build-info, ado-pull-request.
* Root `.github/agents/`: 13 agents listed in the summary (all dispatchable except agentic-workflows and the DS&E coach).
