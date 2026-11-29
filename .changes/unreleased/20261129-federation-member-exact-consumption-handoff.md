---
bump: patch
type: Fixed
---

- **Federation member exact consumption ledgers froze after a turn closed with a root hand-off or inspected federation scripts in PowerShell.** `Measure-SquadLedger.ps1` marked the entire native session non-exclusive whenever `Write-SquadFederationHandoff.ps1` ran (or any federation script name appeared in a read-only shell command such as `Get-Content` or `Select-String`), freezing `members/<name>/consumption.md` on subsequent turns in the same chat and blocking later-session refreshes. `Read-SessionUsageLocal` now preserves member exclusivity across single-member `Write-SquadFederationHandoff.ps1` hand-offs, requires actual script execution via `Test-ScriptInvocationLocal` for lifecycle and writer checks, rejects sessions with another root's hand-off, and honors explicit `Squad root:` prompt headers over read-only cross-member inputs while keeping single-squad behavior unchanged (`squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1`, `squad-src/.github/skills/squad/references/consumption.md`, `tests/squad-behavior-contract.md`, `tests/tier1/LedgerCalculator.Tests.ps1`).
