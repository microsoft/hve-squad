---
bump: minor
type: Changed
---

- **Dependency sync tooling** now scans microsoft/hve-core's `.github/plugins/*/{agents,skills,prompts,instructions}` bundles in addition to its top-level `.github` folders, so `Get-HveCoreCastDelta.ps1` and `Update-ApmDependencies.ps1` treat an agent or skill relocated into a plugin as still dispatchable instead of reporting it removed.
- **`apm.yml`** is re-pinned to hve-core `6ea1a7e3e6bc83a985006df5bf2696972bb61bd3` with relocated dependency paths updated to their new `.github/plugins/<plugin>/...` location.
- **`squad-src`** charters and roster instructions are reworded for agents that lost model dispatch at this revision (`Backlog Manager`, `CVE Analyzer`, and five Reviewer-class agents), and the deferred Reviewer-class list now counts five.
