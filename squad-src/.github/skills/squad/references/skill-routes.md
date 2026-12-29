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

These rules belong to the squad and win over anything a skill says.

## Rules

1. Run only a route your charter lists. With no `Skill-Mode` line, use the
   charter default. With a value the charter does not list, stop and return
   `blocked: unsupported Skill-Mode`, naming the allowed values.
2. Load the named skill by name and read only the references its router assigns
   to that mode or phase. Never preload another mode, and load no skill your
   charter does not name: when the skill routes work to one, report it under
   `## Escalations` with the squad role that owns it. If the skill is absent,
   report a broken installation; do not improvise its method.
3. Pass the argument to the skill exactly as named, plus the execution arguments
   your charter fixes (for example `rpi mode=automatic` or
   `code-review mode=sweep`). Never pass the squad run mode to a skill.
4. You are a subagent and cannot talk to the user. When the skill says to ask,
   confirm, wait, or obtain consent or approval, do not proceed past that point
   and never treat the dispatch prompt as the user's answer. Complete what does
   not depend on it, then return the questions under `## Questions for the User`.
   The coordinator asks and re-dispatches with the answers: a
   `User Answers (verbatim)` block answers those questions only and approves no
   impactful action. The coordinator dispatches a phase only after the squad's
   own gates, so a dispatch requests that phase for the cited scope and approves
   nothing beyond it.
5. Write deliverables under the Deliverable Root the coordinator states from
   `team.md`, not the skill's default `.copilot-tracking/...` path; that root is
   the confirmed destination. Skill working state, such as a requirements
   builder's `<name>.state.json`, is your author file and not squad state: keep
   it where the skill or the brief says, even when the brief forbids squad state.
   Never write squad state, and never copy a secret, token or personal-data value
   into an artifact.
6. Never pass `model`, `reasoning_effort` or `context_tier` to a subagent, even
   when a skill says to choose them: squad routing chose your model. Give every
   subagent you dispatch your write scope, your gates and rules 4, 7 and 8.
   Dispatch the isolated subagents a skill requires when this host lets a
   subagent dispatch. Otherwise do that work yourself, one unit at a time, and
   record `isolation: inline` in the artifact. Never verify your own findings,
   and never run inline a step the skill keeps guard-isolated: mark it
   `NOT_VERIFIED` or `unavailable` and name the squad role that should run it
   (`fact-checker` verifies findings). Never skip a required check.
7. Make no external write (tracker, pull request comment, cloud resource, Figma,
   Mural, publication), create no session and send no session message. Only the
   Squad Backlog Executor writes, under its gate.
8. Keep every unchecked human-review checkbox the skill requires, and keep every
   required disclaimer or data notice in the artifact and your reply. Work items
   from a security, privacy, responsible-AI, supply-chain or accessibility
   assessment or plan carry an unchecked
   `- [ ] Reviewed and validated by a qualified human reviewer` box and no
   credentials, personal data or private URLs.
9. Return the route you ran on its own line, `Skill-Mode: <skill> <argument>=<value>`,
   so the hand-off records it.
