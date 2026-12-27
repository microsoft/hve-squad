---
description: "Contract for Squad role charters that run a bundled HVE Core skill: the Skill-Mode line, subagent limits, write boundaries, and what each charter returns."
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Skill Routes

Role charters listed in `role-charters.json` run a bundled HVE Core skill. The
dispatch names the skill and that skill's own argument on one line:

`Skill-Mode: <skill> <argument>=<value>`

For example `Skill-Mode: rpi phase=research`, `Skill-Mode: architecture mode=adr`
or `Skill-Mode: ux-design mode=coach`. `Skill-Mode` is not the squad run mode
(`mode=interactive|autopilot|autonomous`) and never changes it.

## Rules

1. Run only a route your charter lists. With no `Skill-Mode` line, use the
   charter default. With a value the charter does not list, stop and return
   `blocked: unsupported Skill-Mode`, naming the allowed values.
2. Load the named skill by name and read only the references its router assigns
   to that mode or phase. Never preload another mode. If the skill is absent,
   report a broken installation; do not improvise its method.
3. Pass the argument to the skill exactly as named, plus the execution arguments
   your charter fixes (for example `rpi mode=automatic` or
   `code-review mode=sweep`). Never pass the squad run mode to a skill.
4. You are a subagent and cannot talk to the user. When the skill says to ask,
   confirm, wait, or obtain consent or approval, do not proceed past that point
   and never treat the dispatch prompt as the user's answer. Complete what does
   not depend on it, then return the questions under `## Questions for the User`.
   The coordinator asks and re-dispatches with the answers. The coordinator
   dispatches a phase only after the squad's own gates, so a dispatch requests
   that phase for the cited scope and approves nothing beyond it.
5. Write deliverables under the Deliverable Root the coordinator states from
   `team.md`, not the skill's default `.copilot-tracking/...` path. Skill working
   state may stay in its default location. Never write squad state.
6. Dispatch the isolated subagents a skill requires when this host lets a
   subagent dispatch. Otherwise do that work yourself in this already isolated
   context, one unit at a time, and record `isolation: inline` in the artifact.
   Never skip a required check.
7. Make no external write (tracker, pull request comment, cloud resource, Figma,
   Mural, publication). Only the Squad Backlog Executor writes, under its gate.
8. Keep every disclaimer and unchecked human-review checkbox the skill requires.
9. Return the route you ran on its own line, `Skill-Mode: <skill> <argument>=<value>`,
   so the hand-off records it.
