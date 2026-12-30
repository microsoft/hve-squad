---
bump: patch
type: Security
---

- **Squad sessions approved commands without asking.** After a chat ran a Squad script or dispatched a Squad agent, the Impactful-Action Gate and the dispatch guard answered `allow` to most calls for four hours, and the state write guard answered `allow` to every file create and edit in any chat, so the host skipped its permission prompts. The hooks now only deny or ask; every other call gets no decision, so the normal prompts apply. Headless Squad runs need the host's allow-all option, which Watch Mode already sets (`scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/state-write-guard.ps1`).
- **Squad sessions could print tokens into the chat.** Environment listings and commands that echo a token or secret variable are now denied in Squad sessions, and nothing changes outside them. Coordinators give the Scribe the paths it needs, so it no longer searches the environment for them (`scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/plugin-hooks/impactful-action-gate.sh`).
- **The append-only guard for squad history never fired on Windows.** It now recognizes Windows paths and applies only to Squad sessions (`scripts/plugin-hooks/state-write-guard.ps1`, `scripts/plugin-hooks/state-write-guard.sh`).
