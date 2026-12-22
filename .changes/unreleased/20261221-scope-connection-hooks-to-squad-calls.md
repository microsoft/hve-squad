---
bump: patch
type: Fixed
---

- **Standalone Copilot App connections could be blocked by Squad state.** Scope provider and escalation hooks to trusted Squad context, stop every supported provider's first unbound Squad-managed write with the existing preview-and-confirm connection setup, and keep unattended or unisolated calls fail-closed. Calls outside Squad now get no hook decision, so the host's normal permission prompts apply, and host built-in tools such as `apply_patch` no longer reach the dispatch guard (`scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/Build-SquadPlugin.ps1`).
- **A binding added only to work around the old standalone denial is no longer needed.** Standalone reads no longer consult `connections.json`. A strict binding left in place still applies to Squad-dispatched calls, which report `connection-isolation-unavailable` until the provider runs through the isolated host launch, so remove it unless Squad agents use that connection (`.copilot-tracking/squad/connections.json`, `scripts/plugin-hooks/dispatch-guards.ps1`).
