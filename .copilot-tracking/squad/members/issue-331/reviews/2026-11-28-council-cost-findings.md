<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Council finding: cost-manager (Squad Cost Manager)

Coordinator-transcribed record of the consultative, findings-only return for the plan `.copilot-tracking/squad/members/issue-331/plans/2026-11-28-issue-331-plan.md`. Model: gemini-4-carbon (roster route). Tool calls reported: 30, zero writes.

* Verdict: Conditional
* Risk: Medium
* Blocking issues: none

## Conditions

1. C1: `cost-manager` has Deliverable Root `-` (response-only), conflicting with the Track A Artifact Gate; require it to run as the authoritative TCO/per-user synthesis dispatch (logged in `history/Squad Cost Manager.md`) with its verbatim `indicative` table persisted by a named file-writing owner (`azure-architect`, `modernizer` or `technical-writer`), and forbid those roles from authoring cost figures without a `cost-manager` dispatch.
2. C2: State that with `azure-migrate` active without `azure-cloud`, `cost-manager` uses only bundled `azure-pricing`, Researcher public Retail Prices and user-supplied read-only exports (never EA/MCA Price Sheet, live RI/SP sweeps, actuals or budgets, which need active, non-declined `azure-cloud`); distinguish AVS Reserved Instances from VM/AVD Savings Plans (Azure Compute Savings Plans do not cover `Microsoft.AVS` hosts) and evaluate WAF `CO:02/04/05/06` increment floors (AVS 3-node minimum, ANF pool minimums, ExpressRoute fixed and egress meters, AVD FSLogix/OS-disk baselines); keep customer migration TCO separate from Step 5 squad AI-spend reviews.
3. C3: Every Track A/B cost output records plain-text `indicative` labels on baseline and 1-3 ranked alternatives, ISO retrieval date, target `armRegionName`, rate basis, unmixed currency, export-timestamp/coverage confidence band, dual-run overlap separated from steady-state run rate, side-by-side license-included vs BYOL/AHUB/Broadcom VCF/M365/RDS SAL variants when entitlement is unverified (`confirm` tier for any commitment, SKU or budget recommendation), and both `$/named-user/month` and `$/peak-concurrent-user/month` for AVD; add guard-phrase assertions in `PackRegistry.Tests.ps1`.
4. C4: `profiles-and-packs.md` loads unconditionally into every coordinator session (`prefill-baseline.json:35-41`, 92,620 B); cap additions at 950 B or less (not about 1.8 KB), verify HotFileBudget and Performance tests immediately in P02-T01, merge D02+D03 into one `prompt-engineer` dispatch and D04+D06 into one `developer` dispatch after D05, and avoid running `Packaging.Tests.ps1` five separate times before P05-T01.

Verdict synthesis: recorded by `Write-SquadVerdict.ps1` as `plan-331-council`; this record is the third and last per-role handoff.

## Suggested follow-ups

1. Set an explicit run cost ceiling before P01-P05 (state shows `ceilingUsd: null` after about $2.90 across researcher and lead).
2. Keep Tier 0 pack assertions data-driven; qualify metadata-only Bicep AVM paths with the audited SHA and runtime verification at `https://aka.ms/avm`.
3. Track a post-#331 structural compaction of `squad.prompt.md`, `squad-federation.instructions.md` and `squad-routing.instructions.md` before any further pack (headroom after compaction is about 30-39 B).
