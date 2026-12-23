---
bump: minor
type: Added
---

- **HVE Squad Studio gained an opt-in Mission Control workspace (issue #397).** A persistent Guided / Mission Control switch adds a live stage rail with gate, Council and cost cards, federation and Watch roots, an Implementation Review view backed by a new local `review-record.json`, an execution and telemetry inspector, and a capability directory that previews each native request before handing it to the owning agent. Canvas declarations and agent prompts are unchanged.
- **`Write-SquadHandoff.ps1` now records Squad Reviewer results for Studio.** `Write-SquadStudioReviewRecord.ps1` binds a review only to a Code Review capture the reviewer explicitly referenced; hand-off output and verdicts are unchanged.
