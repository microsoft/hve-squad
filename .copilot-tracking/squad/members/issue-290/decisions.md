---
description: "Append-only log of squad decisions and their rationale"
---

# Squad Decisions

Entries are appended below in chronological order. Each entry records the decision, its rationale, the turn it was made on, and a reference to an ADR when the decision is architecturally significant. Council Verdicts use the `## Council Verdict <timestamp> <topic-id>` heading and the schema in `skills/squad/references/rules/squad-council.md`; Discovery Verdicts and Intake Readiness Verdicts use their own headings and schemas from `skills/squad/references/rules/squad-discovery-gate.md` and `skills/squad/references/rules/squad-intake-gate.md`. Prior entries are never edited or removed.

## Initialization 2026-11-29T11:14:05.7281877+00:00

* Turn: 1
* Provenance: security
* Model routing: off

## Model Routing Refresh 2026-11-29T11:26:20.7414174+00:00

* Previous mode: off
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* researcher: (empty) -> gpt-6.2-sol

## Model Routing Refresh 2026-11-29T11:33:52.0121073+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* lead: (empty) -> gemini-4-argon

## Model Routing Refresh 2026-11-29T11:46:57.2111507+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* security: (empty) -> gemini-4-carbon
* rai: (empty) -> gemini-4-carbon

## Council Verdict 2026-11-29T12:06:16.3735087+00:00 issue-290-entra-agent-id

* Topic: Worker-level Microsoft Entra Agent ID support for HVE Squad
* Proposal Ref: .copilot-tracking/squad/members/issue-290/plans/2026-11-29-entra-agent-id-plan.md
* Council Members Dispatched: security, rai
* Council Members Not Proposed: architect — Not on the security roster; repository-owned architecture boundaries were investigated in Research and constrained by the Security and RAI Council lenses.; cost-manager — No task-specific cost or pricing decision is required for the offline repository implementation.; product-owner — Issue #290 supplies settled feature intent and is not a product-discovery decision.
* Verdict: Go-With-Conditions

### Findings by Role

| Role | Verdict | Risk | Blocking Issues | Conditions | Suggested Follow-ups |
|------|---------|------|-----------------|------------|----------------------|
| security | Conditional | Risk: Medium | none | Reject model-authored prompt markers as host-attested identity in strict native task dispatches; prove forged markers are denied.; Package and fail closed on Resolve-SquadIdentityBinding.ps1 for plugin runtime and dispatch-guard loading, including test coverage.; Reconcile impactful-action matcher coverage for multi-token Azure, Terraform destroy, GitHub, and shell hooks without overclaiming plan/what-if operations.; Close strict-mode Researcher, CLI, SQL, and secondary fallback paths and enforce bindings before fast-allow dispatch.; Reject connector schema 1.0 in strict mode, validate identity at publish and resume, pin the canonical identity tuple, and preserve external-unverified provenance.; Place identity provenance after the Consumption JSON block and remain within hot-file budgets. | Bind worker identity to signed host-emitted workload metadata when the supported host exposes it.; Publish a split preview/apply identity reference architecture for external brokered hosts.; Consider doctor and hook linting for identity binding scopes and connector references. |
| rai | Conditional | Risk: Medium | none | Update all named pack platform-option pages and bilingual usage docs so unsupported native/off/advisory modes are not described as RBAC-isolated.; Prevent prompt self-attestation, preserve strict checks with routing off, cover all protected endpoints, package the resolver in plugin runtime, and label host metadata as caller-supplied/unverified.; Make impactful-action hook coverage and documentation consistent and never substitute identity, RBAC, or routing for human gates.; On strict-mode blockage halt autopilot, escalate with a deterministic reason, and never downgrade or delegate through ambient identities or unbound endpoints.; Keep worker identity provenance local, exclude it from remote notifications and tracker writes, and use synthetic UUID placeholders in committed artifacts. | Add local worker-identity conformance summaries to a future governance report.; Add a separate live-tenant non-production conformance track only when an external host adapter exists.; Consider an identity doctor warning for strict mode on unsupported hosts. |

### Synthesis

* Blocking Issues: none
* Conditions: (security) Reject model-authored prompt markers as host-attested identity in strict native task dispatches; prove forged markers are denied.; (security) Package and fail closed on Resolve-SquadIdentityBinding.ps1 for plugin runtime and dispatch-guard loading, including test coverage.; (security) Reconcile impactful-action matcher coverage for multi-token Azure, Terraform destroy, GitHub, and shell hooks without overclaiming plan/what-if operations.; (security) Close strict-mode Researcher, CLI, SQL, and secondary fallback paths and enforce bindings before fast-allow dispatch.; (security) Reject connector schema 1.0 in strict mode, validate identity at publish and resume, pin the canonical identity tuple, and preserve external-unverified provenance.; (security) Place identity provenance after the Consumption JSON block and remain within hot-file budgets.; (rai) Update all named pack platform-option pages and bilingual usage docs so unsupported native/off/advisory modes are not described as RBAC-isolated.; (rai) Prevent prompt self-attestation, preserve strict checks with routing off, cover all protected endpoints, package the resolver in plugin runtime, and label host metadata as caller-supplied/unverified.; (rai) Make impactful-action hook coverage and documentation consistent and never substitute identity, RBAC, or routing for human gates.; (rai) On strict-mode blockage halt autopilot, escalate with a deterministic reason, and never downgrade or delegate through ambient identities or unbound endpoints.; (rai) Keep worker identity provenance local, exclude it from remote notifications and tracker writes, and use synthetic UUID placeholders in committed artifacts.
* Suggested Follow-ups: (security) Bind worker identity to signed host-emitted workload metadata when the supported host exposes it.; (security) Publish a split preview/apply identity reference architecture for external brokered hosts.; (security) Consider doctor and hook linting for identity binding scopes and connector references.; (rai) Add local worker-identity conformance summaries to a future governance report.; (rai) Add a separate live-tenant non-production conformance track only when an external host adapter exists.; (rai) Consider an identity doctor warning for strict mode on unsupported hosts.

### Implementation Gate

* Permits Implementation Dispatch: yes (Go-With-Conditions)
* Conditions Outstanding: 11

## Model Routing Refresh 2026-11-29T12:06:56.9864656+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* developer: (empty) -> gemini-4-argon

## Model Routing Refresh 2026-11-29T16:08:36.4360585+00:00

* Previous mode: ranked
* Mode: ranked
* Source: deterministic dispatch plan over the actual selected role units and host model inputs
* tester: (empty) -> gemini-4-argon
