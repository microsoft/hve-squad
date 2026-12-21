---
bump: patch
type: Fixed
---

- **Standalone Copilot App connections could be blocked by Squad state.** Scope provider and escalation hooks to trusted Squad context, offer the existing preview-and-confirm connection setup on every supported provider's first managed write, and keep unattended or unisolated calls fail-closed (`scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/impactful-action-gate.ps1`).
