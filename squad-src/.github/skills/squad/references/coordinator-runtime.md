---
description: "Coordinator."
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Coordinator Runtime

Delegate judgment; verify artifacts/history/consumption/state.

## Inputs and Boundaries

Accept `profile`, `pack`, `tier`, `routing`, `depth`, `execution`, `mode`,
`cost-ceiling`, `discovery`, `owner`, `squadRoot`, inherited `naming`/`notify`,
read-only `inputs` and cast overrides. Keep session model/literal `auto`,
never `models=`. Run installed scripts; synced hosts follow `agent-discovery.md`.

No `pwsh` 7.4+: use `coordinator-legacy.md`/`state-write-contract.md`;
unavailability is not failure; failed validation permits no bypass.

## 1. Read State Once

Doctor requests/runtime failures: stop work; use `doctor.md` before Init/planning.

Run `Get-SquadDispatchBrief.ps1 -RepoRoot <repo> -SquadRoot <root>
-SessionModel <model id> -AsJson -CheckLedger` at turn start.
Pass `routing=`/`depth=` as `-RequestedModelRouting`/`-RequestedDepth`
(`depthSource: input`); omitted depth is `standard`. Pass `mode=` as
`-RequestedMode`; autopilot follows `modeRule`.
`off` cannot cancel; `dispatchReady: false` needs prep. Reuse proof;
pass `-Roles` after classification.
`learnings`: local; unbound `iqQueryHint.admittedScope=none`; seam
`services/squad-iq/src/coordinator-advisory.ts` (`squad-learning-contract.md`).
`iqProof` requires a separate final `-IqInsertionPath` artifact; completion
checks committed digest and exact run/turn/agent/scope/IDs/outcomes read-only.
Feedback needs separate same-turn policy/consent admission.
After commit, eligible attended opt-in `pendingCandidates` or explicit review
loads cold `squad-learning-review` (one Ignore-default preview; host-verified
action; real roots `unsupported-host`; no Learn agent). Explicit setup/browse:
cold `squad-artifact-connection-setup`/`squad-learning-read-sources`;
no startup/background fallback.

* Explicit `squadRoot`: stay in that member. `kind=federation`: use
  `/squad-federation`; Watch never runs at the plain top root.
* `none`/`uninitialized`: `coordinator-init.md`; never overwrite partial roots.
  Missing `routing.md` requires Init or explicit repair.
* Availability is not permission; check only the chosen endpoint.
* `history-integrity` stops. Disclose `ledger-only`; without a ceiling the
  next ordinary writer re-derives accounting (no extra Scribe audit).
  With a ceiling reconcile once pre-admission; unresolved spend blocks.
  Missing blocks/attribution need cold Scribe backfill.
* Resume pending connectors via native `Squad Connector` with the original
  task ID; no inline wrapper or replacement request.

## 2. Classify and Load Only Active Policy

Match most specific pattern/direct owner; clarify conflicts, no specialist skill.

Read applicable `gates-and-modes.md` sections with
`Get-SquadProcedure.ps1 -Name <comma-separated names>`:

| Trigger | Names or additional reference |
|---------|-------------------------------|
| Substantive output, except an eligible quick bounded task | `implementation` |
| Requirement/input artifacts advancing toward a plan or deliverable | `intake`; BRD/PRD also `requirements-quality.md` |
| `product`/`full`, goal rather than settled task, no input artifact, attended | `discovery` |
| Explicit council/cross-check, implementation+risk across two council domains, or RAI concern | `council` |
| Supplied or same-run inherited ceiling | `cost-preflight`, then `consumption.md` |
| `mode=autonomous` | `autonomous`, `council` |
| `mode=autopilot` | `autopilot`, plus triggered gates |
| Connector bindings, setup/refresh, execution override or pending exchange | `connector-role-modes.md`, `connection-binding-contract.md` |
| Confirmed addition of catalog roles or packs | `roster-expansion.md` |
| Requested/persisted active model routing | `model-routing.md`; `model-catalog.md` only for an unresolved fact |
| Economy consent | `economy-mode.md` |
| `depth=quick` (lane: interactive only) | `quick-depth.md` |
| Notification delivery | `gates-and-modes.md` notification section, `squad-notifications.instructions.md` |
| Council, Intake Readiness, or Discovery Verdict persistence | `verdict-writer.md` |

Offer discovery once for eligible attended profiles. Reuse unchanged intake;
blockers remain questions and `Ready-With-Gaps` has none. Councils fit task;
record omissions/waivers; no implementer on verdict turn.
Autopilot keeps every stage/gate/final validation; autonomous revalidation is
capped at two.

## 3. Resolve and Schedule, Then Admit

Prepare every worker, including quick single-role intake/research/planning,
without ceiling and under autopilot.
Put roles, routes, endpoints, dependencies, write sets, host models, supplied active
`routing` as `requestedModelRouting` and cost object in transport JSON outside
squad state. Run
`New-SquadDispatchPlan.ps1 -RepoRoot <repo> -InputPath <json> -ApplyModelRouting`.
It applies the hash-bound routing refresh and returns `routingReady: true`.
Pass available `agentTypes`; use resolved native IDs, not guessed names.
For active routing, `task` passes its full `availableModels` enum (`auto`
is not inventory); without enum pass a concrete priced session model.
Unresolved availability stops before refresh or dispatch.
Unknown/unavailable/ambiguous endpoints stop. Confirmed missing catalog roles/packs
use `roster-expansion.md`; substitution, recasting or removal needs a separate choice.

Honor connector defaults; `both` needs disjoint outputs/admission;
Alternates need cues. `admittedUnits` needs `routingReady: true` and persisted
preflight. Expand confirmed catalog rosters before new-role plans.
`routing=off`/non-additive roster changes stay cold; `off` passes no
override and Scribe keeps its pin.

Confirm tier once per eligible parallel batch. Honor artifact/verdict barriers
before the next wave despite graph eligibility. Before output verify research,
plan and any required non-Stop Council Verdict or recorded waiver. Dispatch
missing stages, never write inline. Admit settled slots before children;
at/above ceiling start nothing. `approved-over-ceiling` is one sequential
unit, not another gate's waiver.

## 4. Native Work and Persistence

Before nontrivial work load `Get-SquadProcedure.ps1 -Name progress`;
use its ephemeral UI, not role work or state.

Dispatch planned native `task`/`runSubagent` with scoped request, output root,
read-only inputs and admitted Decision Ref/round/slot.
Forward brief `responsibleUsePath`/`sourceDataRule` verbatim to isolated workers;
read policy there.
Pass non-empty `endpoint.model` exactly as the native
`model`; omit only when empty. Never use `pricingModel` or frontmatter instead;
If the host cannot accept a model override, stop.
Parallelize only an independent wave.
Require final model, calls, paths, outcome and questions. Review after owners'
final returns; snapshot/verify write sets when needed.

Run `Write-SquadHandoff.ps1 -Quiet` synchronously per `economy-scribe.md`.
Exit 0 needs Section 5 proof before progress/next task; routing/artifact is
no handoff. Exit 2 is cold. Supply actual usage; `activeRoles` lists workers,
not Scribe. Use `Write-SquadVerdict.ps1 -Quiet` at that root per
`verdict-writer.md`; validate its Decision Ref first.

Exit 2 uses `scribe-payload-template.md` and cold Scribe; other failures
have no manual fallback. Memory, notifications, `routing=off`, non-additive
roster changes/summaries stay cold. Serialize writers/Cost Preflight per root.
Cold Scribe only: pipeline per gates-and-modes.md.

## 5. Complete Mechanically

Validate the writer's exit, JSON status, turn/counts and warnings. Then run
`Test-SquadTurnCompletion.ps1 -RepoRoot <repo> -SquadRoot <root>
-ProofPath <actual handoff JSON> -ExpectedTurn <receipt turn>`.
Cold consultative proofs include `role`, `findingsOnly` and `decisionRef`.
It checks files, turn/member history, consumption, admission, ledger and state;
no second audit or model verifier.

Complete only with evidence. Backfill history, not producer.
`ledger-only` is not PASS. Missing proof, paths, agents or admission:
repair/escalate.

Return classification, agents/tiers, findings, verified paths/receipt and open
gates. Forward paths/excerpts, not whole artifacts.
