---
bump: patch
type: Changed
---

- **The Squad Coach now teaches you how to ask the coordinators instead of picking your team.** It still says whether to use the `Squad Coordinator` or the `Squad Federation Coordinator`, then helps you describe the goal, context, constraints and what done looks like. Its copy-ready messages name no profile or pack unless you chose one, so the coordinator's own discovery is never overridden (`squad-src/.github/agents/squad/squad-coach.agent.md`, `copilot-code/skills/hve-squad-coach/SKILL.md`).
- **Profile and pack suggestions always come from the installed catalog.** `Get-SquadInitContext.ps1` now returns each profile's and pack's "Choose when" text from the roster tables, and the coordinator proposes from that output instead of a hand-written list that had missed `power-platform`, `m365-copilot` and `aws`. Anything added to those tables is picked up without updating the coordinator's procedure.
