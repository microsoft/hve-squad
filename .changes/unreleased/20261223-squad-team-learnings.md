---
bump: minor
type: Added
---

- **Team learnings are asked once, at the end of a run (issues #274 and #346).** Council conditions, checks that failed then passed, corrections and lasting decisions are noted silently in their own words. At the end of the run one question lets you edit, skip or place each lesson: private, this project, a connected store or a proposal to HVE Squad; your last answer is preselected.
- **Lessons are read within a size budget.** The dispatch brief and each specialist unit carry the most relevant lessons in full and one line for the others; `Get-SquadLearnings.ps1` opens, searches or ranks them for the request, including answers from a connected Foundry IQ knowledge base.
- **Connect stores you already have.** `Set-SquadLearningStore.ps1` connects a folder (including a synced SharePoint or Teams library), Azure Blob, SharePoint through an app registration, or a Foundry IQ knowledge base; repository-defined stores need a one-time trust. Nothing is installed or deployed, and secrets are never stored.
- **`/squad-learn` now writes one lesson file per learning** instead of appending a numbered table row, and an organization learnings pack can be scaffolded with `Initialize-SquadLearningsRepo.ps1`.
