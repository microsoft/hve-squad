---
bump: major
type: Changed
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
- **HVE Squad 1.0.0 moves to HVE Core's skills-first layout (#396).** The HVE Core pin moves to a
  commit where the cast ships as skills under `plugins/**`; most HVE Core agents the squad used to
  dispatch no longer exist. Twelve new role charters (Squad Accessibility, Analyst, Architect,
  Designer, Experimenter, Fact Checker, Intake Validator, Privacy, Product Owner, RAI, Security and
  Supply Chain) and the updated existing charters run HVE Core skills on an explicit
  `Skill-Mode: <skill> <argument>=<value>` line, mapped in
  `squad-src/.github/skills/squad/references/role-charters.json`.
- **Rosters that name a retired agent keep working.** Every reader translates the name to its
  replacement charter and route when it runs, including history written before the upgrade; Squad
  Doctor can rewrite `team.md` after you confirm, keeping a backup to restore before any rollback
  to 0.x. A custom agent of your own with the same name as a retired HVE Core agent is replaced the
  same way, so rename it.
- **Breaking: the eight Squad utility agents are now skills.** Run `/squad-doctor`,
  `/squad-learn`, `/squad-document`, `/squad-governance-report`, `/squad-connection-setup`,
  `/squad-connector-builder`, `/squad-external-agent-builder` or `/squad-foundry-exporter` instead of
  selecting an agent; their separate prompts are removed.
- **The coding standards that HVE Core removed now ship with the squad** under
  `instructions/coding-standards/` (MIT), so projects keep the same rules.
- **Implementation reviews have a published contract.** `review-record.json` now follows
  `references/review-record.schema.json` and names the reviewed base and head, plan, research,
  changes, acceptance criteria and Council conditions. `Get-SquadReviewStatus.ps1` reports
  Fresh, Stale or Unknown from chat, a terminal or CI, and Watch Mode uploads the record for pull
  request reviews. The producer is renamed to `Write-SquadReviewRecord.ps1`; re-run the Studio
  installer for user-scope copies so they can read new records.
- **HVE Squad Studio includes HVE Core's Code Review, RPI Workflow and Session Log canvases.** They
  are composed from a pinned, hash-checked copy (`hve-core.lock.json`) when the plugin is built or
  Studio is installed, not copied into this repository. The HVE Core delta report now lists new or
  changed canvas actions on every pin move.
- **The HVE Core sync checks the new layout.** It flags removed or renamed components the squad
  uses, new untriaged components and charter routes that no longer exist, and holds those pin moves
  for a maintainer.
- **The Copilot Code build accepts both plugin layouts**, translates retired agent names and records
  `Skill-Mode` like the PowerShell writers.
- **Squad rules win over skill instructions.** Workers never pick their own subagent models, never
  self-verify or run guard-isolated checks inline, and relay user questions and disclaimers through
  the coordinator. Council roles return the full finding with its risk label, read-only fact-check
  and intake roles are tool-limited, plans keep their standard critique, and every authored BRD or
  PRD gets an independent `intake-validator` review.
- **Exact ledgers cover promoted squads and compacted sessions.** A federation's only sub-squad now
  records the whole session exactly, including work from before its promotion, so planning after a
  promotion appears in its main usage table, and the federation total adds no estimate for usage that
  ledger already holds. Compaction records no longer force a whole ledger back to estimates. In
  federations with several sub-squads, dispatches no exact snapshot covers appear under *Usage Not in
  Exact Totals* and in the run total.
- **An agent that serves two roles no longer needs a Member Name.** A record without one goes to the
  role its Selection Cue names, else the role the agent leads, and the ledger and completion check
  resolve it the same way. Charters also treat a skill's own state file, such as a requirements builder's, as theirs to
  write, and the model passed on a dispatch outranks the agent's pin when a record is backfilled.
