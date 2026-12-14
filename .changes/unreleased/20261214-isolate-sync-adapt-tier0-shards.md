---
bump: patch
type: Fixed
---

- **Sync and Adapt could fail when Tier 0 containers shared a `SquadCoordinator` module loaded from different package roots.** The sovereign dispatch prepass and its regression fixture now invoke the exact imported module, while `.github/workflows/sync-hve-core.yml` validates each Tier 0 shard in an isolated PowerShell process.
