# Council Finding — Cost & Operations Lens (`microsoft/hve-squad#298`)

- **Issue**: `microsoft/hve-squad#298` — `[squad] Isolate external connections per session, workspace, and squad`
- **Squad / Mode / Routing**: `issue-298` / `autopilot` / `ranked`
- **Reviewer Role**: `Squad Cost Manager` (Pre-Implementation Cost & Operations Council Lens)
- **Artifacts Reviewed**:
  - Issue `microsoft/hve-squad#298` (summary, proposed design 1–6, security/privacy, compatibility/migration, example scenario, AC 1–11)
  - Research `.copilot-tracking/squad/members/issue-298/research/2026-12-01/issue-298-research.md` (`F1`–`F5`, `D1`–`D5`)
  - Plan `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md` (`P01`–`P06`, `PD-001`–`PD-005`, `FR-001`–`FR-015`, `NFR-001`–`NFR-008`, `R-001`–`R-006`, `DEL-00`–`DEL-09`)
  - Squad ledger & state (`.copilot-tracking/squad/members/issue-298/consumption.md`, `state.json`, `team.md`) and live repository gates/scripts

---

## 1. Council Verdict & Risk Summary

- **Verdict**: **`Go-With-Conditions`**
- **Overall Risk / Severity**: **High** (contains deterministic Tier 0 byte-budget collisions, a broken ephemeral-CLI-PID lease lifecycle in `P02-T01`, an unexecuted Tier 1 test registration omission in `P06-T03`, and avoidable subprocess/rework cost exposure unless gated by conditions `C-01` through `C-07` below).
- **Autonomy Tier Note**: All runtime/AI cost estimates below are **indicative** (`estimated` from `Measure-SquadLedger.ps1` `dispatch-size` fallback; `$0` live Azure cloud billing impact during offline implementation/testing). Any squad ceiling pin (`Set-SquadCostPreflight.ps1`) or operator mutation of bound external connection targets (`connections.json` in active consumer workspaces) remains **`confirm`-tier** work.

---

## 2. Current Run FinOps Baseline (`Measure-SquadLedger.ps1`)

Measured read-only via `Measure-SquadLedger.ps1 -SquadRoot ./.copilot-tracking/squad/members/issue-298 -SessionLog auto -Format json`:

| Metric | Value | Basis / Label | Notes |
| --- | --- | --- | --- |
| Total spend to date | `177.73` AI credits (`$1.7773` USD) | `estimated` (indicative) | `118` estimated turns (`Squad Researcher`: `139.62` cr / `87` turns; `Squad Lead`: `32.90` cr / `21` turns; orchestration: `5.21` cr) |
| Deliverables produced / accepted | `2` produced / `0` accepted | `estimated` | Cost per accepted deliverable is currently `null` until council/review acceptance completes |
| First-pass yield / Rework share | `null` / `0%` (`0` rework dispatches) | `estimated` | Clean pre-implementation pass so far; protecting first-pass yield during `P01`–`P06` is the primary cost lever |
| Orchestration share | `2.93%` (`5.21 / 177.73` cr) | `estimated` | Well within healthy bounds (`< 10%`), preserved only if hot-file byte caps hold |
| Active Cost Preflight ceiling | `not-requested` (`ceilingUsd: null`) | `state.json` | `haltPolicy: confirm`, `reservedUsd: 0` |

---

## 3. Detailed Findings & Evidence References

### CM-01 (Critical / Cost & CI Blocker): Hot-File Prompt-Token Byte Ceilings Have 1–9 Bytes of Headroom Against Planned Edits
- **Plan tasks affected**: `P01-T01`, `P03-T01`, `P04-T02`, `P04-T03`
- **Repository evidence**:
  - `tests/tier0/HotFileBudget.Tests.ps1:107-245` and `tests/tier0/baselines/hot-file-v0.18.1.json:1-90`
  - `tests/tier0/Packaging.Tests.ps1:221-244,373-401` (`D7-5` hot and legacy cold Scribe budgets)
  - `tests/tier0/Performance.Tests.ps1:340-455,744-797` (`OBJ-02` correctness inventory and `C7` byte-budget gate)
- **Measured contract byte counts (`Get-SquadContractByteCount`)**:
  - `squad-src/.github/skills/squad/SKILL.md` (scheduled in `P01-T01`): `7,205` current vs `7,206` max (`5,862` baseline + `1,024` threshold + `320` every-mode allowance) -> **`1 byte` remaining headroom**.
  - `squad-src/.github/instructions/squad/squad-notifications.instructions.md`: `netDelta = 255 / 256` -> **`1 byte` remaining headroom**.
  - Aggregate `ScribeColdCoreBytes` (`squad-scribe.agent.md` + `scribe-cold-charter.md` + `00-index.md` + `scribe-procedure.md` + `entry-schemas.md` + `scribe-payload-template.md` in `Packaging.Tests.ps1:233-238,394`): `82,241` current vs `82,243` baseline ceiling -> **`2 bytes` aggregate remaining headroom** across all six files (`P01-T01` edits `entry-schemas.md` and `P04-T03` edits `scribe-payload-template.md`).
  - `squad-src/.github/skills/squad/references/coordinator-runtime.md` (`P04-T02`): `8,185 / 8,192` (`COORD-09` hard cap) -> **`7 bytes` remaining headroom**.
  - `squad-src/.github/skills/squad/references/federation-runtime.md` (`P04-T02`): `8,185 / 8,192` (`COORD-09` hard cap) -> **`7 bytes` remaining headroom**.
  - `squad-src/.github/skills/squad/references/economy-scribe.md` (`P04-T03`): `3,063 / 3,072` (`D7-5` / `HotFileBudget` hard cap) -> **`9 bytes` remaining headroom**.
- **Cost & operational impact**: Every byte added to hot files permanently taxes input prefill tokens on every coordinator and Scribe turn across all squad runs. Worse, `P01-T01`, `P04-T02`, and `P04-T03` will deterministically fail Tier 0 gates if implemented as additive prose, and `Squad Implementor` cannot arbitrarily delete normative sentences in baseline files without tripping `Performance.Tests.ps1` correctness-inventory assertions (`OBJ-02`).

### CM-02 (High / Concurrency & Operational Correctness): Ephemeral CLI `$PID` Lease Model and In-Workspace `.squad-connections/leases/` Placement Are Defective
- **Plan tasks affected**: `P02-T01`, `PD-005`, `P04-T01`, `P05-T01`, `P05-T02`
- **Repository evidence**:
  - `squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1:1019-1025` (`[IO.Path]::GetTempPath()`, `hve-squad-handoff-<key>.lock`, synchronous in-process `[IO.FileStream]` with `FileShare::None`)
  - `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:64-73`, `Register-SquadConnector.ps1:464-475`, `Import-SquadBundle.ps1:43-50`
  - `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:210-216` (denies `.squad-connector/` and `*.lock`, **not** `.squad-connections/` or `*.lease.json`)
- **Analysis**:
  1. **Dead-on-exit CLI PID**: `P02-T01` exposes CLI actions `acquire-namespace-lease` and `release-namespace-lease` on `Invoke-SquadProviderAdapter.ps1`, recording `pid` + `processStartTimeUtc` and reclaiming leases when `pid` is no longer alive. When invoked as a standalone CLI command (`pwsh -File Invoke-SquadProviderAdapter.ps1 acquire-namespace-lease ...`), that child `pwsh` process exits as soon as the command returns: its OS `FileStream` handle closes immediately and its recorded `pid` is already dead. A second concurrent session checking `pid` liveness milliseconds later will treat an active multi-step dispatch lease as crashed/stale and steal the shared namespace.
  2. **Wrong directory & scope**: Placing `.squad-connections/leases/*.lease.json` inside `<squadRoot>/` fails to coordinate two worktrees/checkouts contending on the *same* host-user cache namespace, exposes `.lease.json` to `SquadPortability.psm1` export/import scans or git dirty status, and interferes with `Write-SquadHandoff.ps1` directory snapshot checks (`-VerifySnapshotPath`, exit code `5`).

### CM-03 (High / Runtime Overhead & Cost Preflight Ordering): Subprocess Adapter Calls and Late Gating in `New-SquadDispatchPlan.ps1`
- **Plan tasks affected**: `P04-T01`, `P02-T01`, `P02-T02`
- **Repository evidence**:
  - `squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1:1-25,88-100,315-325,634-845`
  - `squad-src/.github/skills/squad/scripts/Get-SquadDispatchBrief.ps1:250-355`
- **Analysis**:
  1. **Subprocess & network overhead**: `New-SquadDispatchPlan.ps1` is a deterministic offline scheduler (`AI cost: none`). Spawning `Invoke-SquadProviderAdapter.ps1` as a child `pwsh` process per planned unit adds `~300–600 ms` per unit on Windows, and executing live `verify-target` CLI/network probes during dispatch planning violates offline determinism and risks hanging wave calculation on expired cloud tokens or network timeouts.
  2. **Output schema mismatch & Cost Preflight ordering**: `P04-T01` instructs setting `dispatchReady: false` on `New-SquadDispatchPlan.ps1`, but `New-SquadDispatchPlan.ps1:803-832` emits `status`, `admission`, `admittedUnits`, and `routingReady` (`dispatchReady` exists on `Get-SquadDispatchBrief.ps1`, not `New-SquadDispatchPlan.ps1`). Furthermore, if `connectionBlockers` are evaluated *after* Cost Preflight (`lines 634-765`) or `-ApplyModelRouting` (`lines 834-845`), a blocked wave will prematurely mutate `team.md`, emit non-empty `Permitted Next Dispatch Set` in `costDecisionText`, or trigger wasted `Set-SquadCostPreflight.ps1` reservations.
  3. **Azure CLI cache bloat**: Creating fresh per-session `AZURE_CONFIG_DIR` trees without sharing read-only `AZURE_EXTENSION_DIR` or scoping directories per `(squadId, bindingId)` risks re-downloading/duplicating `50–250 MB` `azure-devops` CLI extensions across sessions and orphaning temp directories.

### CM-04 (Medium-High / Failure-Mode Economics): Stranded Specialist Spend on Dual-Leg (`both`) Connector Waves and Unbound-to-Bound Drift Quarantine
- **Plan tasks affected**: `P04-T01`, `P05-T01`, `P05-T02`
- **Repository evidence**:
  - `squad-src/.github/skills/squad/scripts/Invoke-SquadConnectorDispatch.ps1:215-350`
  - `.copilot-tracking/squad/members/issue-298/consumption.md` (`32.90–139.62` AI credits per specialist turn)
- **Analysis**:
  - Under Squad FinOps unit economics (`creditsPerAccepted`), any specialist turn whose output is rejected or stranded due to connection failure yields `$0` accepted value.
  - When a role is bound with `executionChoice: "both"` (native agent + external connector), launching the native specialist (`30–140` AI credits) before verifying the connector leg's connection binding strands the native turn's token spend if the connector leg fails closed.
  - When an operator runs `Initialize-SquadConnections.ps1` (`P03-T01`) to add `connections.json` while `.squad-connector/<taskId>.state.json` has `consumed: false` (`awaiting` external completion), `P05-T01` quarantines the result (`quarantined-connection-drift`), discarding already-incurred external execution cost unless `Initialize-SquadConnections.ps1` / `Register-SquadConnector.ps1` detects in-flight tasks and warns prior to mutation.

### CM-05 (High / Test, Packaging & Ledger Coupling): Unexecuted Tier 1 Suite in `Invoke-Tier1Tests.ps1`, `apm.yml` Misattribution, and Ledger History Guard
- **Plan tasks affected**: `P04-T03`, `P06-T02`, `P06-T03`, `P03-T03`
- **Repository evidence**:
  - `tests/tier1/Invoke-Tier1Tests.ps1:109-124` (hardcoded `$selfCheckPath` array)
  - `apm.yml:1-150` vs `scripts/Build-SquadPlugin.ps1:1-160` and `tests/tier0/Packaging.Tests.ps1:249-305,420-620`
  - `squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1:75-100,6535-6630` (`C2` history-identity guard)
- **Analysis**:
  1. **Silent Tier 1 skip**: `P06-T03` creates `tests/tier1/ConnectionLifecycle.Tests.ps1` assuming `Invoke-Tier1Tests.ps1 -SelfCheck` runs it automatically, **but `Invoke-Tier1Tests.ps1:109-124` hardcodes the exact 8 test files in `$selfCheckPath`** and omits `Invoke-Tier1Tests.ps1` from `DEL-06`. Without updating `$selfCheckPath`, `ConnectionLifecycle.Tests.ps1` executes **zero tests** in `-SelfCheck` and CI.
  2. **`apm.yml` vs `Packaging.Tests.ps1` manifest**: `P06-T02` / `DEL-07` targets `apm.yml` to ship new `.psm1`/`.ps1` files, whereas `apm.yml` pins external `microsoft/hve-core` dependencies; shipped Squad scripts and references are governed by `Build-SquadPlugin.ps1`, `Install-Squad.ps1`, and the explicit hash-verified lists in `Packaging.Tests.ps1` (`D7-1` and `Deterministic coordinator transactions ship with the runtime`).
  3. **Ledger history parser**: `P04-T03` adds `connectionSnapshot` / `- Connection:` metadata to `Write-SquadHandoff.ps1` and `history/<agent>.md`. Because `Measure-SquadLedger.ps1` parses `history/*.md` for fallback turn attribution and `C2` exact-session identity coverage, unverified formatting changes in `history/<agent>.md` can break `Measure-SquadLedger.ps1 -Verify`.
  4. **Hook & Watch workflow gates**: Hook edits (`P05-T03`) must remain `< 25 ms` offline JSON/env checks (zero CLI subprocesses), and `squad-watch.yml` edits (`P03-T03`) must satisfy `Packaging.Tests.ps1` `GATE-48` / `GATE-50` / `CI-06` (SHA-pinned actions, zero `${{ }}` inside `run:`, explicit `env:` bindings).

---

## 4. Material Omissions in the Plan

1. **Zero-headroom hot/cold byte-rebalancing plan** for `SKILL.md` (`1 B` left), `ScribeColdCoreBytes` (`2 B` left across `00-index.md` + `entry-schemas.md` + `scribe-procedure.md` + `scribe-payload-template.md`), `coordinator-runtime.md` (`7 B` left), `federation-runtime.md` (`7 B` left), and `economy-scribe.md` (`9 B` left).
2. **`tests/tier1/Invoke-Tier1Tests.ps1` (`$selfCheckPath`)** omitted from `P06-T03` / `DEL-06`.
3. **`tests/tier0/Packaging.Tests.ps1` shipping arrays** (`D7-1` reference list and `Deterministic coordinator transactions ship with the runtime` script hash list) omitted from `P06-T02` / `P06-T03`, while `apm.yml` is erroneously listed for local script packaging.
4. **Parent-owner / TTL lease semantics & temp-root placement** for `PD-005` (`acquire-namespace-lease` currently specifies ephemeral child `$PID` and in-repo `<squadRoot>/.squad-connections/leases/` without `SquadPortability.psm1` / `.gitignore` / handoff-snapshot exclusions).
5. **Exact schema reconciliation in `New-SquadDispatchPlan.ps1`** (`status` / `admission` / `admittedUnits` / `connectionBlockers` ordering relative to Cost Preflight `3.0x` reservation and `-ApplyModelRouting`, rather than nonexistent `dispatchReady`).
6. **`Measure-SquadLedger.ps1 -Verify` compatibility check** for `- Connection:` history metadata in `P04-T03`.
7. **Azure CLI isolated-directory hygiene** (`AZURE_EXTENSION_DIR` reuse + deterministic per-`(squadRootHash, bindingId)` cache reuse + Doctor stale-cache pruning) so isolated sessions do not multiply `50–250 MB` extension payloads.

---

## 5. Mandatory Conditions for `Go-With-Conditions`

Implementation is cleared to proceed **only** if all seven conditions below are enforced across `P01`–`P06`:

- **`C-01` (Cold-Reference Offload & Zero Net Hot-Byte Growth — Gate on `P01`, `P03`, `P04`)**:
  - Put all detailed connection schemas, provider matrices, and remediation tables into cold `squad-src/.github/skills/squad/references/connection-binding-contract.md`.
  - Keep `SKILL.md` (`<= 7,206 B`), `coordinator-runtime.md` (`<= 8,192 B`), `federation-runtime.md` (`<= 8,192 B`), `economy-scribe.md` (`<= 3,072 B`), and aggregate `ScribeColdCoreBytes` (`<= 82,243 B`) strictly at or below current byte ceilings via byte-neutral wording trims that preserve every normative sentence/heading tracked by `Performance.Tests.ps1` (`OBJ-02`). Run `HotFileBudget.Tests.ps1`, `Packaging.Tests.ps1`, and `Performance.Tests.ps1` at the close of **every** phase touching `.md` files (`P01`, `P03`, `P04`, `P06`).
- **`C-02` (Temp-Scoped Lease Files + Caller Owner-PID / Bounded TTL — Gate on `P02`)**:
  - Relocate namespace locks and `.lease.json` out of `<squadRoot>` into `[IO.Path]::GetTempPath()` (for example `Join-Path ([IO.Path]::GetTempPath()) 'hve-squad-conn-leases'`), keyed by `sha256(provider + '|' + normalizedNamespace + '|' + normalizedIsolatedCachePath)` so concurrent worktrees sharing one host user profile coordinate properly and never dirty `<squadRoot>`, portable bundles, or `Write-SquadHandoff.ps1` snapshots. (If any runtime directory under `<squadRoot>` is ever retained, explicitly exclude it in `SquadPortability.psm1`, `.gitignore`, and handoff snapshots.)
  - Use short-lived OS `FileStream` (`FileShare::None`) locks to guard lease-file mutations, and record an explicit `-OwnerPid` / `-OwnerStartTimeUtc` (passed from the long-lived host/parent process or wrapper) **plus a mandatory bounded `-LeaseTtlSeconds` (`expiresAtUtc`, default `<= 900s`)** — never the ephemeral child `pwsh` `$PID` of `acquire-namespace-lease`.
- **`C-03` (In-Process Offline Dispatch Preflight Before Cost Preflight & Routing — Gate on `P04`)**:
  - In `New-SquadDispatchPlan.ps1` and `Get-SquadDispatchBrief.ps1`, import `SquadConnectionBinding.psm1` and `SquadProviderAdapter.psm1` **in-process** with zero child `pwsh` spawns and zero network/CLI calls (`check-isolation` only; reserve live `verify-target` CLI calls for actual execution boundaries and explicit Doctor checks).
  - Reconcile `New-SquadDispatchPlan.ps1` output fields with its real contract (`status = 'connection-blocked'` or `connectionReady = $false`, `connectionBlockers = @(...)`, `admittedUnits = @()`) and run connection gating **before** Cost Preflight reservation calculation (`admissionCostUsd`, `Permitted Next Dispatch Set: none`) and **before** `-ApplyModelRouting` mutates `team.md`. Validate both legs atomically when `executionChoice == 'both'`.
- **`C-04` (Bounded Provider Cache Footprint & Hook Latency — Gate on `P02`, `P05`)**:
  - Scope isolated `AZURE_CONFIG_DIR` / `GH_CONFIG_DIR` deterministically per `(squadRootHash, connectionBindingId)` (not random per-invocation temp folders), preserve read-only shared `AZURE_EXTENSION_DIR` when already installed so `azure-devops` extensions are not re-downloaded (`50–250 MB` avoidance), and add orphaned-cache cleanup diagnostics to `Invoke-SquadDoctor.ps1`.
  - Keep `hooks/scripts/dispatch-guards.{ps1,sh}`, `impactful-action-gate.{ps1,sh}`, and `notification-audit.{ps1,sh}` strictly offline (`< 25 ms`, zero `az`/`gh`/`git` subprocess spawns).
- **`C-05` (In-Flight Connector Drift Guard — Gate on `P03`, `P05`)**:
  - Before `Initialize-SquadConnections.ps1` (`-Apply`) or `Register-SquadConnector.ps1` writes or modifies `connections.json` on a squad with `.squad-connector/*.state.json` tasks in `consumed: false` state, emit an explicit blocker/warning (unless `-Force` is confirmed) so operators do not accidentally trigger `quarantined-connection-drift` and waste already-executed external work.
- **`C-06` (Register Tier 1 Suite, Packaging Manifests & Ledger Verification — Gate on `P04`, `P06`)**:
  - Add `ConnectionLifecycle.Tests.ps1` to `$selfCheckPath` in `tests/tier1/Invoke-Tier1Tests.ps1:109-124`.
  - Register `connection-binding-contract.md` in `Packaging.Tests.ps1` (`D7-1`) and add the new `.psm1`/`.ps1` files to `Deterministic coordinator transactions ship with the runtime` in `Packaging.Tests.ps1:274-303`; do **not** add local `squad-src` script entries to `apm.yml` (which only pins external `microsoft/hve-core` dependencies).
  - Verify `Write-SquadHandoff.ps1` history `- Connection:` / `connectionSnapshot` changes against `Measure-SquadLedger.ps1 -Verify` in automated tests.
- **`C-07` (Per-Phase Bounded Validation & Wave Discipline — Gate on Execution `P01`–`P06`)**:
  - Run targeted offline Pester gates (`ConnectionIsolation.Tests.ps1`, `HotFileBudget.Tests.ps1`, `Packaging.Tests.ps1` when scripts/references change) inside **each** implementation phase before Scribe handoff rather than deferring all validation to `P06`, preventing cascading multi-wave rework.

---

## 6. Acceptable Cost Envelope & Cost Avoidance

- **Azure / External Cloud Spend Envelope**: **`$0.00` USD** (indicative & actual). All unit, contract, Studio, hook, and lifecycle tests must run 100% offline against mocked CLI shims, synthetic env vars, and local temp directories — zero live Azure, ADO, GitHub, or Jira API calls in Tier 0 / Tier 1 CI.
- **Squad AI Execution Envelope (`issue-298` run, indicative `estimated` basis)**:
  - Spent so far (Research + Plan + Orchestration): **`177.73` AI credits (`$1.78` USD)** (`estimated`).
  - Acceptable remaining envelope (Council + Phased Implementation + Review + Verification + Scribe): **`240–420` additional AI credits (`$2.40–$4.20` USD indicative)**, for a total run envelope of **`420–600` AI credits (`$4.20–$6.00` USD indicative)** assuming `<= 1` minor review fix pass (`first-pass yield >= 80%`).
  - **Recommended `confirm`-tier Cost Preflight guardrail** (advisory for Coordinator/user if budget enforcement is desired): `$6.50` USD soft ceiling (`650` AI credits).
- **Quantified Cost Avoidance Delivered by Conditions `C-01`–`C-07`**:
  1. **Zero permanent prompt-token tax (`C-01`)**: Keeping hot files within existing byte caps avoids `+500 to +1,500` extra input tokens per coordinator/Scribe turn across every future consumer run.
  2. **Rework avoidance (`C-01`, `C-06`, `C-07`)**: Catching the 1-byte `SKILL.md` / 2-byte `ScribeColdCoreBytes` ceilings, `Packaging.Tests.ps1` script hash lists, and `Invoke-Tier1Tests.ps1` registration up front avoids `2–4` failed review/CI rework cycles (`~150–350` AI credits / `$1.50–$3.50` USD saved on this run).
  3. **Zero-token fail-closed preflight (`C-03`, `C-05`)**: Resolving connection/isolation blockers in `New-SquadDispatchPlan.ps1` ahead of subagent launch prevents `30–140+` wasted AI credits per misconfigured external specialist dispatch in consumer runs.
  4. **Local disk & subprocess avoidance (`C-03`, `C-04`)**: Eliminates `O(N)` `pwsh` startup overhead during wave planning and avoids `50–250 MB` duplicate Azure CLI extension trees per session.

---

## 7. Implementation Disposition

- **Disposition**: **Approve to enter implementation (`P01` -> `P06`) once the Squad Lead / Coordinator folds Conditions `C-01` through `C-07` into the dispatch briefs (or a compact plan addendum) prior to `P01` execution.** No architectural re-research is required; `PD-001` through `PD-004` are sound, backward-compatible for unbound squads, and bounded for offline deterministic validation.
