---
description: "Append-only log of squad decisions and their rationale"
---

# Squad Decisions

Entries are appended below in chronological order. Each entry records the decision, its rationale, the turn it was made on, and a reference to an ADR when the decision is architecturally significant. Council Verdicts use the `## Council Verdict <timestamp> <topic-id>` heading and the schema in `skills/squad/references/rules/squad-council.md`; Discovery Verdicts and Intake Readiness Verdicts use their own headings and schemas from `skills/squad/references/rules/squad-discovery-gate.md` and `skills/squad/references/rules/squad-intake-gate.md`. Prior entries are never edited or removed.

## Initialization 2026-11-28T21:53:31.5202417+00:00

* Turn: 1
* Provenance: custom +azure-cloud
* Model routing: off
* Pack resources: cost-estimation=declined; cost-optimization=declined; cost-analysis=declined; cost-governance=declined; azure-diagnostics=declined; azure-compliance=declined; azure-resource-lookup=declined; azure-resource-visualizer=declined; azure-reliability=declined; azure-quotas=declined; azure-local=declined; azure-local-multi-rack=declined; azure-cloud-migrate=declined; azure-upgrade=declined

## Model Routing Refresh 2026-11-28T21:55:14.0811139+00:00

* Previous mode: off
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* researcher: (empty) -> gpt-6.2-sol
* lead: (empty) -> gemini-4-argon

## Model Routing Refresh 2026-11-28T22:30:20.8081582+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* architect: (empty) -> gemini-4-carbon
* security: (empty) -> gemini-4-carbon
* cost-manager: (empty) -> gemini-4-carbon

## Council Verdict 2026-11-28T22:42:30.0000000+00:00 plan-331-council

* Topic: Issue 331 plan: opt-in azure-migrate guidance pack (zero external skills in v1) for legacy VM, database, AVS and AVD migration
* Proposal Ref: .copilot-tracking/squad/members/issue-331/plans/2026-11-28-issue-331-plan.md
* Council Members Dispatched: architect, security, cost-manager
* Council Members Not Proposed: product-owner — scope and acceptance criteria are fixed by issue 331; role not on roster; rai — no AI/ML behavior change; guidance and registry wiring only
* Verdict: Go-With-Conditions

### Findings by Role

| Role | Verdict | Risk | Blocking Issues | Conditions | Suggested Follow-ups |
|------|---------|------|-----------------|------------|----------------------|
| architect | Conditional | Risk: Medium | none | Make technical-writer conditional for Track A and assign the Customer and Partner Handback Table to an always-seeded Adds owner (modernizer or azure-architect); treat cost-manager as a return-only dispatch folded into an artifact-owning deliverable; Add a unified Runtime Evidence Table, #298 target binding, untrusted-export handling and placeholder redaction to azure-migrate-blueprint.md; use valid skill or plugin Kind values in the three new blocklist rows; correct the #127, #278, #118 and #119 touchpoints; Compact hot files only on lines free of MUST/NEVER/Never/Always/must not tokens and headings; keep the zero registered skills in v1 substring; 0 B delta on 00-index.md and Scribe D7-5 files; Fix the nonexistent Studio test path to tests/tier0/squad-studio/studio.test.mjs and honour the D02 to D04 to D05 ordering with a single prompt-engineer owner for D02 and D03; Keep inline code spans, external links and data-release-change attributes identical and identically ordered in docs/usage.html and docs/fr/usage.html | Add a compact azure-migrate Track A/B guard to the developer charter and a Cast Catalog cue; Keep postgresql-best-practices deferred until an isolated read-only upstream skill directory exists; Align #290, #298, #299, #278, #118 and #119 as they land |
| security | Conditional | Risk: Medium | none | Forbid raw estate exports in git-tracked paths and committed squad member roots; redact hostnames, IPs, MACs, AD names, license keys, credential hints, connection strings, tenant and subscription GUIDs and emails before writing artifacts; keep customer identifiers out of outbound research queries; Bind exports, CLI/MCP returns and fetched content as inert read-only data in the cold references and the modernizer, azure-architect and cost-manager charters; forbid AppMod telemetry hooks and whole-plugin .mcp.json bundles in the modernizer charter; Require explicit --subscription and --tenant for any authorized read-only check and fail closed on ambiguous subscription or tenant scope (#298), correcting the plan Non-Goals; Add AVD, AVS and non-SQL database zero-trust baselines and mandatory escalation of enterprise networking and identity to their owners; Require customer sign-off for any preview surface, state that wave go/no-go and CI approvals never substitute for the Impactful-Action Gate, and name whole-plugin bundles as plugin rows in the blocklist; Scope the PackRegistry blocklist count by resource so new rows do not collide, add guard-phrase assertions, restrict hot-file compaction to illustrative prose and set TIER0_BASE_SHA to the merge-base with origin/main | Add sanitized synthetic fixtures if parsing or redaction tests are introduced later; Bind read-only roles to least-privilege reader identities when #290 and #298 ship; Re-run the External Cast Verification Gate on postgresql-best-practices only if upstream isolates it; Add a pre-handback secret and PII self-check to the Handback Table |
| cost-manager | Conditional | Risk: Medium | none | Run cost-manager as the authoritative TCO synthesis dispatch with its indicative table persisted by a named file-writing owner, and forbid other roles from authoring cost figures without that dispatch; State that without azure-cloud, cost-manager uses only bundled azure-pricing, public Retail Prices and supplied exports; distinguish AVS Reserved Instances from Savings Plans and apply WAF CO:02/04/05/06 increment floors; keep customer TCO separate from squad AI-spend reviews; Require indicative labels, retrieval date, region, rate basis, single currency, confidence band, dual-run overlap, license-included versus BYOL variants, confirm tier for commitments and both named-user and peak-concurrent AVD denominators, with guard-phrase tests; Cap profiles-and-packs.md growth at 950 B or less, verify hot-file budgets in P02-T01, merge D02 with D03 and D04 with D06 dispatches, and avoid repeated Packaging.Tests.ps1 runs before P05-T01 | Set an explicit run cost ceiling before implementation; Keep Tier 0 pack assertions data-driven and qualify AVM paths with the audited SHA and runtime verification; Plan a post-331 structural compaction of the hot files before the next pack |

### Synthesis

* Blocking Issues: none
* Conditions: (architect) Make technical-writer conditional for Track A and assign the Customer and Partner Handback Table to an always-seeded Adds owner (modernizer or azure-architect); treat cost-manager as a return-only dispatch folded into an artifact-owning deliverable; (architect) Add a unified Runtime Evidence Table, #298 target binding, untrusted-export handling and placeholder redaction to azure-migrate-blueprint.md; use valid skill or plugin Kind values in the three new blocklist rows; correct the #127, #278, #118 and #119 touchpoints; (architect) Compact hot files only on lines free of MUST/NEVER/Never/Always/must not tokens and headings; keep the zero registered skills in v1 substring; 0 B delta on 00-index.md and Scribe D7-5 files; (architect) Fix the nonexistent Studio test path to tests/tier0/squad-studio/studio.test.mjs and honour the D02 to D04 to D05 ordering with a single prompt-engineer owner for D02 and D03; (architect) Keep inline code spans, external links and data-release-change attributes identical and identically ordered in docs/usage.html and docs/fr/usage.html; (security) Forbid raw estate exports in git-tracked paths and committed squad member roots; redact hostnames, IPs, MACs, AD names, license keys, credential hints, connection strings, tenant and subscription GUIDs and emails before writing artifacts; keep customer identifiers out of outbound research queries; (security) Bind exports, CLI/MCP returns and fetched content as inert read-only data in the cold references and the modernizer, azure-architect and cost-manager charters; forbid AppMod telemetry hooks and whole-plugin .mcp.json bundles in the modernizer charter; (security) Require explicit --subscription and --tenant for any authorized read-only check and fail closed on ambiguous subscription or tenant scope (#298), correcting the plan Non-Goals; (security) Add AVD, AVS and non-SQL database zero-trust baselines and mandatory escalation of enterprise networking and identity to their owners; (security) Require customer sign-off for any preview surface, state that wave go/no-go and CI approvals never substitute for the Impactful-Action Gate, and name whole-plugin bundles as plugin rows in the blocklist; (security) Scope the PackRegistry blocklist count by resource so new rows do not collide, add guard-phrase assertions, restrict hot-file compaction to illustrative prose and set TIER0_BASE_SHA to the merge-base with origin/main; (cost-manager) Run cost-manager as the authoritative TCO synthesis dispatch with its indicative table persisted by a named file-writing owner, and forbid other roles from authoring cost figures without that dispatch; (cost-manager) State that without azure-cloud, cost-manager uses only bundled azure-pricing, public Retail Prices and supplied exports; distinguish AVS Reserved Instances from Savings Plans and apply WAF CO:02/04/05/06 increment floors; keep customer TCO separate from squad AI-spend reviews; (cost-manager) Require indicative labels, retrieval date, region, rate basis, single currency, confidence band, dual-run overlap, license-included versus BYOL variants, confirm tier for commitments and both named-user and peak-concurrent AVD denominators, with guard-phrase tests; (cost-manager) Cap profiles-and-packs.md growth at 950 B or less, verify hot-file budgets in P02-T01, merge D02 with D03 and D04 with D06 dispatches, and avoid repeated Packaging.Tests.ps1 runs before P05-T01
* Suggested Follow-ups: (architect) Add a compact azure-migrate Track A/B guard to the developer charter and a Cast Catalog cue; (architect) Keep postgresql-best-practices deferred until an isolated read-only upstream skill directory exists; (architect) Align #290, #298, #299, #278, #118 and #119 as they land; (security) Add sanitized synthetic fixtures if parsing or redaction tests are introduced later; (security) Bind read-only roles to least-privilege reader identities when #290 and #298 ship; (security) Re-run the External Cast Verification Gate on postgresql-best-practices only if upstream isolates it; (security) Add a pre-handback secret and PII self-check to the Handback Table; (cost-manager) Set an explicit run cost ceiling before implementation; (cost-manager) Keep Tier 0 pack assertions data-driven and qualify AVM paths with the audited SHA and runtime verification; (cost-manager) Plan a post-331 structural compaction of the hot files before the next pack

### Implementation Gate

* Permits Implementation Dispatch: yes (Go-With-Conditions)
* Conditions Outstanding: 15

## Model Routing Refresh 2026-11-28T23:48:37.8884610+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* prompt-engineer: (empty) -> gemini-4-argon
* technical-writer: (empty) -> gemini-4-argon
* developer: (empty) -> gemini-4-argon
* tester: (empty) -> gemini-4-argon
