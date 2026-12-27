---
bump: patch
type: Fixed
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
- **Findings-only Discovery Gate and council dispatches forced a cold Scribe hand-off.** The ordinary
  writer now records them with `findingsOnly: true` and the roster `role` instead of a deliverable,
  anchored to a `decisionRef` (for example the Discovery Verdict) or to the hand-off's own `decision`,
  and the same payload proves completion. Findings-only is limited to consultative roles, council
  members, and discovery `designer`, `challenger` and `experimenter`; every other role still needs a
  file (`squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1`,
  `squad-src/.github/skills/squad/scripts/Test-SquadTurnCompletion.ps1`).
