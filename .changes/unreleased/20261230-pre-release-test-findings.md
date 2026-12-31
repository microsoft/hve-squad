---
bump: patch
type: Fixed
---

- **The exact cost ledger stopped when the host billed 1-hour cache writes.** Duration-suffixed cache writes such as `cache_write_1h` now count as cache writes, and other unknown token types keep the billed amount with a warning instead of falling back to estimates (`scripts/SquadUsage.psm1`, `scripts/Measure-SquadLedger.ps1`).
- **A federation root could keep a stale total.** When the baseline was captured after the sub-squad's work, the federation hand-off now recomputes the coordinator overhead from the root history instead of refusing (`scripts/Write-SquadFederationHandoff.ps1`).
- **Intake remediation could deny the analyst.** An agent that is both Primary of one role and Alternate of another, such as Squad Analyst in the `product` profile, can remediate again (`scripts/plugin-hooks/dispatch-guards.ps1`).
- **A passed intake now teaches something.** When intake passes after a Not-Ready verdict, the fixed gaps are noted for the end-of-run learning review, and coordinators run that review before their final answer. CI, Azure Pipelines and GitLab runs count as unattended (`scripts/Write-SquadVerdict.ps1`, `scripts/SquadLearnings.psm1`).
- **Studio misread federations.** The Guided view now shows every sub-squad's members, results and checkups; files recorded before a promotion resolve at their new location; an analyst's work is no longer credited to the researcher; and a Squad session warns when an older user-scope Studio hides the plugin's (`extensions/hve-squad-studio/`, `scripts/plugin-hooks/session-start-check.ps1`).
- **Smaller fixes.** Squad Init reads the documents the request names and writes nothing until you confirm; the Coach states only constraints it observed; promotion requests point to the Squad Federation Coordinator; Scribe payloads record `skillMode`; and `New-SquadExternalEndpoint.ps1` no longer fails without `-SkillRequirements` (`scripts/SquadBuilder.Common.ps1`).
