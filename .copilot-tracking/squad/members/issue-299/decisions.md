---
description: "Append-only log of squad decisions and their rationale"
---

# Squad Decisions

Entries are appended below in chronological order. Each entry records the decision, its rationale, the turn it was made on, and a reference to an ADR when the decision is architecturally significant. Council Verdicts use the `## Council Verdict <timestamp> <topic-id>` heading and the schema in `.github/instructions/squad/squad-council.instructions.md`; Discovery Verdicts and Intake Readiness Verdicts use their own headings and schemas from `.github/instructions/squad/squad-discovery-gate.instructions.md` and `.github/instructions/squad/squad-intake-gate.instructions.md`. Prior entries are never edited or removed.

## Initialization 2026-11-30T10:50:35.8419616+00:00

* Turn: 1
* Provenance: architecture
* Model routing: off

## Model Routing Refresh 2026-11-30T10:57:09.8861935+00:00

* Previous mode: off
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* researcher: (empty) -> gpt-6.2-sol

## Model Routing Refresh 2026-11-30T11:10:15.4913729+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* lead: (empty) -> gemini-4-argon

## Model Routing Refresh 2026-11-30T11:25:17.3214300+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* architect: (empty) -> gemini-4-carbon
* cost-manager: (empty) -> gemini-4-carbon

## Council Verdict 2026-11-30T12:20:22.1545142+00:00 issue-299-portable-squads

* Topic: Portable squad, federation, and connector export/import implementation plan
* Proposal Ref: .copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md
* Council Members Dispatched: architect, cost-manager
* Council Members Not Proposed: security — Not seeded in the confirmed architecture profile; archive, trust, governance, and secret boundaries are covered by the architect finding and its mandatory implementation conditions.; product-owner — The issue provides settled product scope and acceptance criteria; no product-fit decision remains.; rai — No responsible-AI system behavior or impact assessment is introduced; portability trust controls are handled in the architecture review.
* Verdict: Go-With-Conditions

### Findings by Role

| Role | Verdict | Risk | Blocking Issues | Conditions | Suggested Follow-ups |
|------|---------|------|-----------------|------------|----------------------|
| architect | Conditional | Risk: Medium | none | Reject duplicate JSON keys before projection and enforce archive limits on actual streamed bytes.; Walk all existing ancestors for reparse points and enforce an explicit portable destination allowlist and governance-surface denylist.; Guard protected governance roles and shipped agent/skill frontmatter identity collisions.; Fail closed on unresolved #298 connection binding references before connector dispatch.; Use canonical cross-writer lock keys, locked no-op checks, and stale import-stage detection.; Separate state-root and deliverable-root remapping and support staged repo-owned primary agents during import.; Define connector-only receipt roots, Doctor tolerance, packaging registration, and protected documentation path hygiene. | Add a federation-member to standalone-squad round trip followed by promotion.; Block bundled agent or skill identities that shadow shipped governance agents.; Define a reserved provenance/signature object for future signed bundle formats. |
| cost-manager | Conditional | Risk: Medium | none | Seed fresh deterministic imports with verified zero-spend accounting.; Preserve existing accounting, state, and history bytes for additive imports and Doctor migration, including stable agent attribution.; Denylist operational accounting and receipts from export and detect byte-equivalent idempotent imports before writing duplicate receipts.; Require fresh target consent for economy mode and reset imported cost-preflight state.; Keep pack resource availability unverified until host visibility and require separate approval for external installation.; Register the portable lifecycle suite under the existing offline Tier 1 runner contract. | Exercise no-op re-import accounting.; Cover federation aggregate/member ledger preservation.; Verify external install and reload remain outside the rollbackable local commit. |

### Synthesis

* Blocking Issues: none
* Conditions: (architect) Reject duplicate JSON keys before projection and enforce archive limits on actual streamed bytes.; (architect) Walk all existing ancestors for reparse points and enforce an explicit portable destination allowlist and governance-surface denylist.; (architect) Guard protected governance roles and shipped agent/skill frontmatter identity collisions.; (architect) Fail closed on unresolved #298 connection binding references before connector dispatch.; (architect) Use canonical cross-writer lock keys, locked no-op checks, and stale import-stage detection.; (architect) Separate state-root and deliverable-root remapping and support staged repo-owned primary agents during import.; (architect) Define connector-only receipt roots, Doctor tolerance, packaging registration, and protected documentation path hygiene.; (cost-manager) Seed fresh deterministic imports with verified zero-spend accounting.; (cost-manager) Preserve existing accounting, state, and history bytes for additive imports and Doctor migration, including stable agent attribution.; (cost-manager) Denylist operational accounting and receipts from export and detect byte-equivalent idempotent imports before writing duplicate receipts.; (cost-manager) Require fresh target consent for economy mode and reset imported cost-preflight state.; (cost-manager) Keep pack resource availability unverified until host visibility and require separate approval for external installation.; (cost-manager) Register the portable lifecycle suite under the existing offline Tier 1 runner contract.
* Suggested Follow-ups: (architect) Add a federation-member to standalone-squad round trip followed by promotion.; (architect) Block bundled agent or skill identities that shadow shipped governance agents.; (architect) Define a reserved provenance/signature object for future signed bundle formats.; (cost-manager) Exercise no-op re-import accounting.; (cost-manager) Cover federation aggregate/member ledger preservation.; (cost-manager) Verify external install and reload remain outside the rollbackable local commit.

### Implementation Gate

* Permits Implementation Dispatch: yes (Go-With-Conditions)
* Conditions Outstanding: 13

## Model Routing Refresh 2026-11-30T12:21:19.6813100+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* developer: (empty) -> gemini-4-argon

## Model Routing Refresh 2026-11-30T15:02:50.7244687+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* tester: (empty) -> gemini-4-argon

## 2026-11-30T17:30:15Z Issue #299 final outcome ready for human validation

* Turn: 11
* Rationale: Research, plan, council, implementation, Request Changes review, remediation, and approving re-review are all verified through turn 10. The current implementation passes focused Tier 0/Tier 1 portability, connector, package, hot-file, documentation, header, and patch checks. No commit, push, pull request, merge, release, deployment, or external installation was performed; final human validation remains the only release-gate action.
