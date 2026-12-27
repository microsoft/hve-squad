---
description: "What the HVE Squad Copilot Code build supports, and how runs look and persist there"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# HVE Squad in Copilot Code: facts for coaching

Build {{PACKAGE_VERSION}} ({{CHANNEL}} channel) from `microsoft/hve-squad`
{{UPSTREAM_VERSION}}.

## Entry points

| Goal | Skill | Example prompt in Copilot Code |
|---|---|---|
| Start, run or continue a squad | `hve-squad` | "Start an HVE squad for my-api with the default profile. Goal: research and plan a rate limiter." |
| Advice, profile choice, runbook | `hve-squad-coach` | "Coach me: which HVE Squad profile fits a Power Platform migration?" |
| Health check | `hve-squad-doctor` | "Run the HVE Squad doctor on my-api." |

Optional inputs keep their upstream names and meaning: `profile=`, `pack=`,
`discovery=`, `depth=quick`, `owner=`, `mode=autonomous|autopilot`,
`cost-ceiling=`.

## What a run looks like

1. The coordinator resolves the project folder: a folder the user names, the
   git repository being worked on, or a new `working/hve-squad/<slug>/`.
2. With no squad yet, Init asks four questions in one card (profile with
   packs, member naming, approval channel, and where the squad lives), shows
   the proposed roster, and writes nothing until the user confirms. A
   federation is not offered.
3. Each turn classifies the request against `routing.md`, prechecks the roles,
   dispatches them as Copilot Code subagents, runs the discovery, intake,
   council and implementation gates, and records history, decisions, state and
   the cost ledger with deterministic writers (Node ports of the upstream
   PowerShell writers, under a second per write). Only cold operations, such as
   a roster refresh, still go to the Squad Scribe subagent.
4. Impactful actions (push, PR merge, deploy, publish, delete, secret change,
   tracker write, sending a message) stop for the user's explicit approval.
5. Every turn ends with a tool-run completion check and a summary of roles,
   findings, verified paths and open items.

## Where a squad lives between sessions

Copilot Code workspaces last one session, so Init asks where the squad lives:

- **This session (download):** after each turn the project is published as
  `hve-squad-project-<slug>.zip` in the user's output files; to continue later,
  upload that zip in a new session and ask to continue the squad.
- **My OneDrive:** the archive is kept in `HVE Squad/<slug>/` and pulled and
  pushed automatically; share the folder to add people.
- **A SharePoint site:** the archive is kept in a document library, so several
  teams can open the same squad ("open the squad at <link>") and ask it
  questions. Pushes check the file's version: when someone else pushed first,
  the squad merges their records with this session's instead of overwriting
  them, and asks the user when it cannot merge.

To continue in a new session, say "continue my squad <name>" or paste the
archive's link. The squad searches OneDrive and SharePoint; when more than one
squad could match, it asks which one instead of choosing.

Access to OneDrive and SharePoint folders is granted there, not by sharing the
plugin. A project in the user's own repository keeps its code in place; pushing
code is an impactful action that needs approval.

## Available in this build

Single-squad Init and turns, all eleven profiles and the packs in
`profiles-and-packs.md`, the 89 bundled charters (38 Squad, 51 HVE Core), the
discovery, intake, council and implementation gates, `depth=quick`,
`mode=autonomous` and `mode=autopilot` with their mandatory stops, and Cost
Preflight on tier-default estimates.

## Not available in this build

Federation, Watch Mode and other unattended runs, connectors and Squad
Connection Setup, model routing other than `off` (and `tier=`), team learnings
(end-of-run review and learning stores), the governance report, Squad Studio,
Foundry export, squad bundle export or import, repository memory, and the
PowerShell dispatch-planning runtime (the state writers are available as Node
ports). The twelve external-cast agents
(for example `QA`, `GitHub Actions Expert`, the AWS and Power Platform experts)
are not shipped. HVE Core skills are present as their SKILL.md only, without
their own reference files and scripts. Pack skills that upstream installs from
external sources with `Install-SquadPackResources.ps1` are not installed: a pack
still adds its roles and its bundled guidance, but say that its external skills
are unavailable here.
