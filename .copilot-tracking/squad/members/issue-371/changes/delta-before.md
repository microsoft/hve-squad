# hve-core surface delta

- Repository: `microsoft/hve-core`
- From: `dd4aafb1368195376e4722d6b64fc916987f9c60` (currently pinned)
- To: `6ea1a7e3e6bc83a985006df5bf2696972bb61bd3` (`6ea1a7e3e6bc83a985006df5bf2696972bb61bd3`)
- Surfaces compared: agents, skills, prompts
- Verdict: **BREAKING** - the squad references agents, skills, or prompts this ref no longer exposes

## Squad references that will stop resolving

| Id | Kind | Why | References in squad-src |
| --- | --- | --- | --- |
| `Accessibility Framework Assessor` | agent | removed from hve-core | 5 |
| `Accessibility Planner` | agent | removed from hve-core | 1 |
| `Accessibility Reviewer` | agent | removed from hve-core | 2 |
| `Accessibility Surface Inventory` | agent | removed from hve-core | 5 |
| `ADO Backlog Executor` | agent | removed from hve-core | 4 |
| `ADR Creator` | agent | removed from hve-core | 9 |
| `Backlog Manager` | agent | removed from hve-core | 3 |
| `BRD Builder` | agent | removed from hve-core | 6 |
| `BRD Quality Reviewer` | agent | removed from hve-core | 5 |
| `Code Review` | agent | removed from hve-core | 1 |
| `Codebase Profiler` | agent | removed from hve-core | 4 |
| `CVE Analyzer` | agent | removed from hve-core | 5 |
| `Documentation` | agent | removed from hve-core | 10 |
| `Experiment Designer` | agent | removed from hve-core | 6 |
| `Finding Deep Verifier` | agent | removed from hve-core | 5 |
| `Functional Planner` | agent | removed from hve-core | 6 |
| `GitHub Backlog Executor` | agent | removed from hve-core | 4 |
| `Jira Backlog Executor` | agent | removed from hve-core | 4 |
| `Meeting Analyst` | agent | removed from hve-core | 3 |
| `Network ISA-95 Planner` | agent | removed from hve-core | 2 |
| `PRD Builder` | agent | removed from hve-core | 8 |
| `PRD Quality Reviewer` | agent | removed from hve-core | 5 |
| `Privacy Planner` | agent | removed from hve-core | 5 |
| `Privacy Reviewer` | agent | removed from hve-core | 1 |
| `RAI Planner` | agent | removed from hve-core | 11 |
| `RAI Reviewer` | agent | removed from hve-core | 1 |
| `RAI Skill Assessor` | agent | removed from hve-core | 9 |
| `Report Generator` | agent | removed from hve-core | 3 |
| `RPI Agent` | agent | removed from hve-core | 1 |
| `RPI Researcher` | agent | removed from hve-core | 10 |
| `Security Planner` | agent | removed from hve-core | 16 |
| `Security Reviewer` | agent | removed from hve-core | 1 |
| `Skill Assessor` | agent | removed from hve-core | 2 |
| `SSSC Planner` | agent | removed from hve-core | 9 |
| `SSSC Reviewer` | agent | removed from hve-core | 5 |
| `Supply Chain Skill Assessor` | agent | removed from hve-core | 7 |
| `System Architecture Reviewer` | agent | removed from hve-core | 10 |
| `UX UI Designer` | agent | removed from hve-core | 4 |
| `Vally Test Author` | agent | removed from hve-core | 1 |
| `accessibility` | skill | removed from hve-core | 11 |
| `adr-author` | skill | removed from hve-core | 17 |
| `architecture-diagrams` | skill | removed from hve-core | 1 |
| `backlog-execute` | skill | removed from hve-core | 2 |
| `backlog-management` | skill | removed from hve-core | 1 |
| `code-review` | skill | removed from hve-core | 6 |
| `documentation` | skill | removed from hve-core | 10 |
| `gh-code-scanning` | skill | removed from hve-core | 1 |
| `gitlab` | skill | removed from hve-core | 2 |
| `hve-builder` | skill | removed from hve-core | 11 |
| `incident-response` | skill | removed from hve-core | 7 |
| `jira` | skill | removed from hve-core | 4 |
| `owasp-agentic` | skill | removed from hve-core | 3 |
| `performance-slo-planner` | skill | removed from hve-core | 7 |
| `pull-request` | skill | removed from hve-core | 1 |
| `python-foundational` | skill | removed from hve-core | 1 |
| `rai-standards` | skill | removed from hve-core | 1 |
| `requirements-author` | skill | removed from hve-core | 2 |
| `risk-register` | skill | removed from hve-core | 7 |
| `rpi-challenger` | skill | removed from hve-core | 6 |
| `rpi-implement` | skill | removed from hve-core | 9 |
| `rpi-plan` | skill | removed from hve-core | 7 |
| `rpi-plan-critique` | skill | removed from hve-core | 5 |
| `rpi-research` | skill | removed from hve-core | 7 |
| `rpi-review` | skill | removed from hve-core | 5 |
| `security-planning` | skill | removed from hve-core | 1 |
| `vex` | skill | removed from hve-core | 8 |

An agent must be repointed at a shipped, dispatchable agent or replaced by a squad-owned thin charter. A skill or prompt must be replaced by a shipped equivalent, or the charter that names it must state what it does instead. Either way, before the pin moves.

### `Accessibility Framework Assessor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Accessibility Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Accessibility Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Accessibility Surface Inventory` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `ADO Backlog Executor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`

### `ADR Creator` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-asbuilt-author.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-azure-architect.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-cost-manager.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-deployer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-iac-author.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Backlog Manager` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `BRD Builder` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-discovery-gate.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `BRD Quality Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-discovery-gate.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Code Review` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Codebase Profiler` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `CVE Analyzer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Documentation` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-technical-writer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/ai-infra-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Experiment Designer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-discovery-gate.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Finding Deep Verifier` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Functional Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/coordinator-legacy.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `GitHub Backlog Executor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`

### `Jira Backlog Executor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`

### `Meeting Analyst` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`

### `Network ISA-95 Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `PRD Builder` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-discovery-gate.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `PRD Quality Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-discovery-gate.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Privacy Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Privacy Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`

### `RAI Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `RAI Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`

### `RAI Skill Assessor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Report Generator` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`

### `RPI Agent` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `RPI Researcher` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-researcher.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Security Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/ai-infra-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/azure-migrate-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Security Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Skill Assessor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`

### `SSSC Planner` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-routing.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `SSSC Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `Supply Chain Skill Assessor` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-routing.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `System Architecture Reviewer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-azure-architect.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/ai-infra-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/ai-infra-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/azure-migrate-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `UX UI Designer` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-federation-coordinator.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/seed-templates.md`

### `Vally Test Author` (agent) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `accessibility` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-federation.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-routing.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/prompts/squad/squad.prompt.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/coordinator-legacy.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/economy-mode.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/model-routing.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/profiles-and-packs.md`

### `adr-author` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-asbuilt-author.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-azure-architect.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-cost-manager.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-deployer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-iac-author.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-state.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/ai-infra-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/operating-procedure.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/scribe-cold-charter.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/scribe-procedure.md`

### `architecture-diagrams` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-azure-architect.agent.md`

### `backlog-execute` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`

### `backlog-management` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`

### `code-review` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-reviewer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `documentation` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-technical-writer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/ai-infra-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `gh-code-scanning` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `gitlab` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-routing.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `hve-builder` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-prompt-engineer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `incident-response` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-azure-diagnose.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `jira` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-backlog-executor.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`

### `owasp-agentic` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-blueprint.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `performance-slo-planner` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-performance-planner.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `pull-request` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-blueprint.md`

### `python-foundational` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md`

### `rai-standards` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/foundry-blueprint.md`

### `requirements-author` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/requirements-quality.md`

### `risk-register` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-risk-manager.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/azure-migrate-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `rpi-challenger` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-challenger.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `rpi-implement` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-implementor.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `rpi-plan` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-lead.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `rpi-plan-critique` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-challenger.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `rpi-research` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-researcher.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `rpi-review` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-reviewer.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`

### `security-planning` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

### `vex` (skill) - files to update

- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/instructions/squad/squad-roster.instructions.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/cloud-native-platform-options.md`
- `/home/runner/work/hve-squad/hve-squad/squad-src/.github/skills/squad/references/roster-catalog.md`

## Removed from hve-core

- `Accessibility Framework Assessor` (was `.github/agents/accessibility/subagents/accessibility-framework-assessor.agent.md`)
- `Accessibility Planner` (was `.github/agents/accessibility/accessibility-planner.agent.md`)
- `Accessibility Reviewer` (was `.github/agents/accessibility/accessibility-reviewer.agent.md`)
- `Accessibility Surface Inventory` (was `.github/agents/accessibility/subagents/accessibility-surface-inventory.agent.md`)
- `ADO Backlog Executor` (was `.github/agents/project-planning/subagents/ado-backlog-executor.agent.md`)
- `ADR Creator` (was `.github/agents/project-planning/adr-creation.agent.md`)
- `Backlog Manager` (was `.github/agents/project-planning/backlog-manager.agent.md`)
- `BRD Builder` (was `.github/agents/project-planning/brd-builder.agent.md`)
- `BRD Quality Reviewer` (was `.github/agents/project-planning/subagents/brd-quality-reviewer.agent.md`)
- `Code Review` (was `.github/agents/coding-standards/code-review.agent.md`)
- `Codebase Profiler` (was `.github/agents/security/subagents/codebase-profiler.agent.md`)
- `CVE Analyzer` (was `.github/agents/security/subagents/cve-analyzer.agent.md`)
- `Documentation` (was `.github/agents/hve-core/documentation.agent.md`)
- `Experiment Designer` (was `.github/agents/experimental/experiment-designer.agent.md`)
- `Finding Deep Verifier` (was `.github/agents/security/subagents/finding-deep-verifier.agent.md`)
- `Functional Planner` (was `.github/agents/project-planning/functional-planner.agent.md`)
- `GitHub Backlog Executor` (was `.github/agents/project-planning/subagents/github-backlog-executor.agent.md`)
- `HVE Builder Reviewer` (was `.github/agents/hve-core/subagents/hve-builder-review.agent.md`)
- `Jira Backlog Executor` (was `.github/agents/project-planning/subagents/jira-backlog-executor.agent.md`)
- `Meeting Analyst` (was `.github/agents/project-planning/meeting-analyst.agent.md`)
- `Network ISA-95 Planner` (was `.github/agents/project-planning/network-isa95-planner.agent.md`)
- `PRD Builder` (was `.github/agents/project-planning/prd-builder.agent.md`)
- `PRD Quality Reviewer` (was `.github/agents/project-planning/subagents/prd-quality-reviewer.agent.md`)
- `Privacy Planner` (was `.github/agents/privacy/privacy-planner.agent.md`)
- `Privacy Reviewer` (was `.github/agents/privacy/privacy-reviewer.agent.md`)
- `RAI Planner` (was `.github/agents/rai-planning/rai-planner.agent.md`)
- `RAI Reviewer` (was `.github/agents/rai-planning/rai-reviewer.agent.md`)
- `RAI Skill Assessor` (was `.github/agents/rai-planning/subagents/rai-skill-assessor.agent.md`)
- `Report Generator` (was `.github/agents/security/subagents/report-generator.agent.md`)
- `RPI Agent` (was `.github/agents/hve-core/rpi-agent.agent.md`)
- `RPI Plan Critic` (was `.github/agents/hve-core/subagents/rpi-plan-critic.agent.md`)
- `RPI Researcher` (was `.github/agents/hve-core/subagents/rpi-researcher.agent.md`)
- `RPI Reviewer` (was `.github/agents/hve-core/subagents/rpi-reviewer.agent.md`)
- `Security Planner` (was `.github/agents/security/security-planner.agent.md`)
- `Security Reviewer` (was `.github/agents/security/security-reviewer.agent.md`)
- `Skill Assessor` (was `.github/agents/security/subagents/skill-assessor.agent.md`)
- `SSSC Planner` (was `.github/agents/security/sssc-planner.agent.md`)
- `SSSC Reviewer` (was `.github/agents/security/sssc-reviewer.agent.md`)
- `Supply Chain Skill Assessor` (was `.github/agents/security/subagents/supply-chain-skill-assessor.agent.md`)
- `System Architecture Reviewer` (was `.github/agents/project-planning/system-architecture-reviewer.agent.md`)
- `UX UI Designer` (was `.github/agents/project-planning/ux-ui-designer.agent.md`)
- `Vally Test Author` (was `.github/agents/hve-core/subagents/vally-test-author.agent.md`)

## Skills

- Removed: `accessibility` (was `.github/skills/accessibility/accessibility/SKILL.md`)
- Removed: `accessibility-coverage-matrix` (was `.github/skills/accessibility/accessibility-coverage-matrix/SKILL.md`)
- Removed: `adr-author` (was `.github/skills/project-planning/adr-author/SKILL.md`)
- Removed: `architecture-diagrams` (was `.github/skills/hve-core/architecture-diagrams/SKILL.md`)
- Removed: `architecture-review` (was `.github/skills/project-planning/architecture-review/SKILL.md`)
- Removed: `backlog-execute` (was `.github/skills/project-planning/backlog-execute/SKILL.md`)
- Removed: `backlog-management` (was `.github/skills/project-planning/backlog-management/SKILL.md`)
- Removed: `backlog-plan` (was `.github/skills/project-planning/backlog-plan/SKILL.md`)
- Removed: `c4-architecture` (was `.github/skills/hve-core/c4-architecture/SKILL.md`)
- Removed: `causal-evidence-likelihood` (was `.github/skills/root-cause-analysis/causal-evidence-likelihood/SKILL.md`)
- Removed: `code-review` (was `.github/skills/coding-standards/code-review/SKILL.md`)
- Removed: `documentation` (was `.github/skills/hve-core/documentation/SKILL.md`)
- Removed: `experiment-design` (was `.github/skills/project-planning/experiment-design/SKILL.md`)
- Removed: `functional-planner` (was `.github/skills/project-planning/functional-planner/SKILL.md`)
- Removed: `gh-code-scanning` (was `.github/skills/security/gh-code-scanning/SKILL.md`)
- Removed: `git-commit` (was `.github/skills/hve-core/git-commit/SKILL.md`)
- Removed: `git-merge` (was `.github/skills/hve-core/git-merge/SKILL.md`)
- Removed: `git-setup` (was `.github/skills/hve-core/git-setup/SKILL.md`)
- Removed: `gitlab` (was `.github/skills/project-planning/gitlab/SKILL.md`)
- Removed: `hve-artifact-authoring` (was `.github/skills/coding-standards/hve-artifact-authoring/SKILL.md`)
- Removed: `hve-builder` (was `.github/skills/hve-core/hve-builder/SKILL.md`)
- Removed: `incident-response` (was `.github/skills/security/incident-response/SKILL.md`)
- Removed: `jira` (was `.github/skills/project-planning/jira/SKILL.md`)
- Removed: `mcsb` (was `.github/skills/security/mcsb/SKILL.md`)
- Removed: `outcome-hypothesis` (was `.github/skills/project-planning/outcome-hypothesis/SKILL.md`)
- Removed: `owasp-agentic` (was `.github/skills/security/owasp-agentic/SKILL.md`)
- Removed: `owasp-cicd` (was `.github/skills/security/owasp-cicd/SKILL.md`)
- Removed: `owasp-infrastructure` (was `.github/skills/security/owasp-infrastructure/SKILL.md`)
- Removed: `owasp-llm` (was `.github/skills/security/owasp-llm/SKILL.md`)
- Removed: `owasp-mcp` (was `.github/skills/security/owasp-mcp/SKILL.md`)
- Removed: `owasp-top-10` (was `.github/skills/security/owasp-top-10/SKILL.md`)
- Removed: `performance-slo-planner` (was `.github/skills/project-planning/performance-slo-planner/SKILL.md`)
- Removed: `pr-reference` (was `.github/skills/shared/pr-reference/SKILL.md`)
- Removed: `privacy-by-design` (was `.github/skills/project-planning/privacy-by-design/SKILL.md`)
- Removed: `privacy-standards` (was `.github/skills/project-planning/privacy-standards/SKILL.md`)
- Removed: `proposal-response` (was `.github/skills/project-planning/proposal-response/SKILL.md`)
- Removed: `pull-request` (was `.github/skills/hve-core/pull-request/SKILL.md`)
- Removed: `python-foundational` (was `.github/skills/coding-standards/python-foundational/SKILL.md`)
- Removed: `rai-planner` (was `.github/skills/project-planning/rai-planner/SKILL.md`)
- Removed: `rai-standards` (was `.github/skills/rai/rai-standards/SKILL.md`)
- Removed: `requirements-author` (was `.github/skills/project-planning/requirements-author/SKILL.md`)
- Removed: `risk-register` (was `.github/skills/security/risk-register/SKILL.md`)
- Removed: `root-cause-analysis` (was `.github/skills/root-cause-analysis/root-cause-analysis/SKILL.md`)
- Removed: `rpi` (was `.github/skills/rpi/rpi/SKILL.md`)
- Removed: `rpi-challenger` (was `.github/skills/rpi/rpi-challenger/SKILL.md`)
- Removed: `rpi-implement` (was `.github/skills/rpi/rpi-implement/SKILL.md`)
- Removed: `rpi-plan` (was `.github/skills/rpi/rpi-plan/SKILL.md`)
- Removed: `rpi-plan-critique` (was `.github/skills/rpi/rpi-plan-critique/SKILL.md`)
- Removed: `rpi-refine` (was `.github/skills/rpi/rpi-refine/SKILL.md`)
- Removed: `rpi-research` (was `.github/skills/rpi/rpi-research/SKILL.md`)
- Removed: `rpi-review` (was `.github/skills/rpi/rpi-review/SKILL.md`)
- Removed: `rpi-walkthrough` (was `.github/skills/rpi/rpi-walkthrough/SKILL.md`)
- Removed: `secure-by-design` (was `.github/skills/security/secure-by-design/SKILL.md`)
- Removed: `security-planning` (was `.github/skills/project-planning/security-planning/SKILL.md`)
- Removed: `security-reviewer-formats` (was `.github/skills/security/security-reviewer-formats/SKILL.md`)
- Removed: `statistical-hypothesis-testing` (was `.github/skills/root-cause-analysis/statistical-hypothesis-testing/SKILL.md`)
- Removed: `supply-chain-security` (was `.github/skills/security/supply-chain-security/SKILL.md`)
- Removed: `vally-tests` (was `.github/skills/hve-core/vally-tests/SKILL.md`)
- Removed: `vex` (was `.github/skills/security/vex/SKILL.md`)
- Added: `setup-local-dev` - `.github/skills/setup-local-dev/SKILL.md`

