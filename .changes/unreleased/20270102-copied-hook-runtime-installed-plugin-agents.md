---
bump: patch
type: Fixed
---

- **The copied hook runtime denied Squad agents in a plugin-only project.** A runtime installed by `squad-init-hooks` now resolves the installed `hve-squad` plugin agents when no active plugin inventory is set, while repository-local agents stay first and an explicit inventory stays authoritative (`SquadAgentDiscovery.ps1`).
