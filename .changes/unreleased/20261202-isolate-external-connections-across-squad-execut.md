---
bump: minor
type: Added
---

- **External connections could bleed across concurrent sessions, workspaces, squads, and connectors.** HVE Squad now resolves closed, versioned provider-neutral connection bindings and pins isolated target snapshots across initialization, dispatch, connector resume, Watch, Doctor, Studio, portability, and diagnostics, with Azure DevOps as the first full conformance adapter (`squad-src/.github/skills/squad/references/connection-binding-contract.md`).
