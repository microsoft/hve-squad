<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Issue #299 Implementation Review — Portable Squad, Federation, and Connector Configuration Bundles

Verdict: Fail

* **Final Review Decision**: **Request Changes** (`Verdict: Fail`)
* **Task / Issue**: `microsoft/hve-squad#299` — *Portable Squad configuration: export and import teams, sub-squads, and connectors across projects*
* **Squad Root**: `.copilot-tracking/squad/members/issue-299`
* **Review Depth**: `standard` (complete tracked + untracked first-party diff, all 14 acceptance criteria, all 13 Council conditions, and `#298` boundary)
* **Reviewed Artifacts**:
  * Approved Plan: `.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md`
  * Research: `.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md`
  * Architect Council Finding: `docs/architecture/issue-299-council-architect-finding.md` (and `.copilot-tracking/squad/members/issue-299/reviews/council/architect-finding.md`)
  * Cost Manager Council Finding: `.copilot-tracking/squad/members/issue-299/reviews/council/cost-manager-finding.md`
  * Council Verdict: `.copilot-tracking/squad/members/issue-299/decisions.md#council-verdict-2026-11-30t12202215451420000-issue-299-portable-squads` (`Go-With-Conditions`)
  * Implementation Change Record: `.copilot-tracking/squad/members/issue-299/changes/issue-299-implementation-changes.md`

---

## 1. Executive Summary & Rationale

The implementation delivers a clean, zero-AI-token PowerShell portability core (`SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`, `Test-SquadPortableBundle.ps1`), builder ownership sidecar generation (`SquadBuilder.Common.ps1`), Doctor bundle inspection (`Invoke-SquadDoctor.ps1 -BundlePath`), packaging coverage (`Packaging.Tests.ps1`), and passing Tier 0 / Tier 1 / docs test suites (`11/11` portable Pester tests, `46/46` packaging tests, `195/195` docs tests).

However, **Request Changes (`Verdict: Fail`)** is required because the implementation contains **two Critical defects, three High defects, and three Medium defects** that violate mandatory Council `Go-With-Conditions` requirements (`C3`, `C4`, `C5`, `C6`), functional acceptance criteria (`AC-06`, `AC-07`, `AC-08`, `AC-09`, `AC-10`, `AC-12`, `AC-14`), and the `#298` isolation boundary:

1. **Critical (`RV-001` — breaches `C6`, `AC-08`, `AC-12`)**: `Import-SquadBundle.ps1` invokes `Initialize-Squad.ps1` / `Initialize-SquadFederation.ps1` against `-AgentRepoRoot $stageRepo` **before** staging bundled or reused `.github/agents` and `.github/skills` into `$stageRepo`. Any standalone or federation import whose roster references a repo-owned Primary agent fails immediately with `Confirmed Primary '<Name>' is not installed and dispatchable`.
2. **Critical (`RV-002` — breaches `C5`, `AC-09`, `AC-12`)**: In `Import-SquadBundle.ps1`, the cutover `catch` block unconditionally executes `Remove-Item -LiteralPath $targetRoot -Recurse -Force` even when `$stageSquadRoot` was never moved into `$targetRoot`. If `$targetRoot` changed before cutover (or contained empty subdirectories permitted by `Test-PortableRootEmpty`), `Import-SquadBundle.ps1` throws `'Target root changed before publication.'` and then recursively deletes `$targetRoot` in `catch`.
3. **High (`RV-003` — breaches `C5`, `CM3`, `AC-12`)**: `Import-SquadBundle.ps1` never acquires `hve-squad-handoff-<16-uppercase-hex>.lock` writer locks for standalone, federation, or member imports; `Get-SquadPromotionPlan.ps1` does not block on `.squad-import-*` staging directories; and `Get-SquadImportPlan.ps1` marks repeat imports as `no-op` solely from the receipt file even when `$conflicts` exist or imported files were modified/deleted after import.
4. **High (`RV-004` — breaches `C3`, `AC-07`)**: `Read-SquadPortableBundle` checks bundled `.agent.md` and `SKILL.md` frontmatter `name:` only against 11 hardcoded governance names and the bundle's own roster Primary agents, allowing bundled agents/skills to shadow shipped HVE Squad and HVE Core worker/specialist agents (e.g., `Squad Implementor`, `Squad Deployer`, `Squad Researcher`) and skills (e.g., `squad`, `code-review`, `rpi-review`).
5. **High (`RV-005` — breaches `C4`, `AC-06`, `#298` boundary)**: Exporting a Squad or federation with default `-ConnectorPolicy exclude` still copies `bindingRows` into `manifest.roster` and writes dangling `## Connector Bindings` tables into target `team.md` on import; and `-AllowPendingConnectionRefs` imports `Role Mode = add` bindings with `Default Execution = ask` and no runtime block in `Resolve-SquadConnectorDispatch.ps1`, leaving connectors with unresolved `#298` connection references dispatchable.
6. **Medium (`RV-006`, `RV-007`, `RV-008`)**: Archive/path/size limits and schema migration allowlists in `SquadPortability.psm1` / `Get-SquadImportPlan.ps1` diverge from `portable-bundle-contract.md` and `NFR-002`; imported `Packs:` bypass `Initialize-Squad.ps1` pack-resource recording in `decisions.md`; and planned Doctor `-PreviewMigration` / `-Repair template-migration`, skill reference updates (`P06-T01`), and bilingual doc sections outside `maintaining.html` (`P06-T02`) were omitted.

---

## 2. Severity-Graded Findings

| ID | Severity | Vector | Location | Summary |
| :--- | :--- | :--- | :--- | :--- |
| `RV-001` | **Critical** | `functional` | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:675-725` | Standalone and federation imports run `Initialize-Squad.ps1` / `Initialize-SquadFederation.ps1` before staging `.github/agents` and `.github/skills` into `$stageRepo`, breaking all repo-owned Primary agent imports (`C6`, `AC-08`). |
| `RV-002` | **Critical** | `functional` / `security` | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:577, 790-823` | Cutover `catch` block unconditionally deletes `$targetRoot` (`Remove-Item -Recurse -Force`) even when cutover aborted before moving `$stageSquadRoot`, destroying concurrent or pre-existing state (`C5`, `AC-09`, `AC-12`). |
| `RV-003` | **High** | `functional` | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:404-825`, `Get-SquadImportPlan.ps1:171-177` | Missing cooperative `hve-squad-handoff-<16-uppercase-hex>.lock` writer locks, missing `.squad-import-*` guard in `Get-SquadPromotionPlan.ps1`, and false `no-op` re-import detection that ignores post-import file drift/conflicts (`C5`, `CM3`, `AC-12`). |
| `RV-004` | **High** | `security` | `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:23-35, 519-549` | Frontmatter `name:` anti-shadowing check omits shipped HVE Squad and HVE Core worker/specialist agents and all shipped skills (`C3`, `AC-07`). |
| `RV-005` | **High** | `functional` / `security` | `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1:169-196`, `Import-SquadBundle.ps1:55-57, 318-320, 541, 708` | Default `-ConnectorPolicy exclude` leaks `bindingRows` into exported rosters (producing dangling `team.md` bindings on import), and `-AllowPendingConnectionRefs` sets `Role Mode = add` to `ask` with no `#298` dispatch block (`C4`, `AC-06`). |
| `RV-006` | **Medium** | `functional` | `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:20, 178-179, 198, 437-505`, `Get-SquadImportPlan.ps1:67` | Archive/path caps (`1024` entries, `64` segments, `320` chars, no `25 MiB` compressed cap), `.copilot-tracking/squad/connectors/*` rejection, and Squad `1.0`–`1.2` schema rejection contradict `portable-bundle-contract.md` and `NFR-002` (`C1`, `C2`, `AC-07`, `AC-10`). |
| `RV-007` | **Medium** | `functional` | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:145, 536-543, 702-707` | `Get-PortableInitPayload` passes `packs = @()` to `Initialize-Squad.ps1` and patches `Packs:` into `team.md` afterward without recording `* Pack resources:` in `decisions.md` (`CM2`, `AC-13`). |
| `RV-008` | **Medium** | `readiness` / `standards` | `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:169-202`, `SquadBuilder.Common.ps1:245, 431-438`, `tests/tier0/PortableSquadBundle.Tests.ps1:6, 22, 49` | Missing Doctor `-PreviewMigration` / `-Repair template-migration`, missing skill reference updates (`P06-T01`), missing bilingual doc updates outside `maintaining.html` (`P06-T02`), and new PSScriptAnalyzer warnings (`AC-10`, `AC-14`, `NFR-005`). |

---

### Detailed Findings

#### `RV-001` — Critical (`functional`): Standalone and federation imports run `Initialize-Squad.ps1` / `Initialize-SquadFederation.ps1` before staging bundled or reused `.github/agents` and `.github/skills`
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:675-725`:
    * At `line 675` (`federation` topology), `Initialize-SquadFederation.ps1 -RepoRoot $stageRepo` is invoked (which spawns `Initialize-Squad.ps1 -RepoRoot $stageRepo -AgentRepoRoot $stageRepo -Direct`).
    * At `line 695` (`standalone` topology), `Initialize-Squad.ps1 -RepoRoot $stageRepo -AgentRepoRoot $stageRepo -PayloadPath $payloadPath -Direct` is invoked.
    * However, the loop that writes bundled repository assets (`.github/agents/*.agent.md`, `.github/skills/**/SKILL.md`, `connectors/*`, `scripts/*`, `docs/*`) into `$stageRepo` is at `lines 714-725` — **after** `Initialize-Squad.ps1` and `Initialize-SquadFederation.ps1` have already executed.
    * Additionally, `line 714` filters `@($plan.files | Where-Object status -eq 'create')`, so repository-scoped `.github/agents` or `.github/skills` with `status -eq 'exact-match-reuse'` in `$RepoRoot` are never copied into `$stageRepo` at all.
  * `squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1:341-346`:
    * `Initialize-Squad.ps1 -Direct` calls `$AgentIndex = Get-SquadAgentIndex $AgentRepository` (where `$AgentRepository` is `$stageRepo`) and verifies that every `Agent Name (Primary)` in `$Payload.roster` exists in `$AgentIndex` and is dispatchable.
* **Impact**: Any `standalone` or `federation` bundle whose roster references a repo-owned Primary agent in `.github/agents/` fails during staged initialization with `Confirmed Primary '<Name>' is not installed and dispatchable.` This directly violates Council Architect Condition `C6` (*"Stage repository-scoped `.github/agents` and `.github/skills` before running `Initialize-Squad.ps1` or `Initialize-SquadFederation.ps1` against `-AgentRepoRoot $stageRepo`"*), `FR-009`, `P04-T01` Step 3, and `AC-08`.
* **Smallest Corrective Action**: Move the `$stageRepo` file-staging loop (`lines 714-725`) **above** `if ($federationImport)` (`line 600`), and also copy any `status -eq 'exact-match-reuse'` files under `.github/agents/` and `.github/skills/` from `$RepoRoot` into `$stageRepo` for initializer validation while keeping `$stagedAssets` restricted to `status -eq 'create'` files for live cutover.

---

#### `RV-002` — Critical (`functional` / `security`): Pre-cutover failure in `Import-SquadBundle.ps1` recursively deletes `$targetRoot` even when `$stageSquadRoot` was never published
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:106-117, 583, 781-823`:
    * `Test-PortableRootEmpty` (`lines 106-117`) allows `$targetRoot` to exist as an empty directory tree containing empty subdirectories (`foreach ($item in Get-ChildItem -LiteralPath $Path -Recurse -Force) { if (-not $item.PSIsContainer) { throw ... } }`).
    * Inside the cutover `try` block (`lines 783-816`):
      ```powershell
      if (Test-Path -LiteralPath $targetRoot) {
          $empty = Get-Item -LiteralPath $targetRoot -Force
          if (@(Get-ChildItem -LiteralPath $empty.FullName -Force).Count) { throw 'Target root changed before publication.' }
          [IO.Directory]::Delete($empty.FullName, $false)
      }
      [IO.Directory]::Move($stageSquadRoot, $targetRoot)
      ```
    * In the corresponding `catch` block (`lines 817-823`):
      ```powershell
      catch {
          Clear-PortableCreatedPath -Files $createdFiles -Root $RepoRoot
          if (Test-Path -LiteralPath $targetRoot) {
              Remove-Item -LiteralPath $targetRoot -Recurse -Force
          }
          throw
      }
      ```
  * Two failure modes occur:
    1. If `$targetRoot` is an empty directory tree with empty subdirectories (which passed `Test-PortableRootEmpty`), `@(Get-ChildItem -LiteralPath $empty.FullName -Force).Count` is non-zero and throws `'Target root changed before publication.'`.
    2. If `$targetRoot` was populated by another process before `[IO.Directory]::Move($stageSquadRoot, $targetRoot)` (or if `if (Test-Path -LiteralPath $actual) { throw "Target appeared after planning: $actual" }` throws at `line 787`), `catch` runs `Remove-Item -LiteralPath $targetRoot -Recurse -Force`, **deleting the unowned `$targetRoot` tree even though `$stageSquadRoot` was never moved into `$targetRoot`**.
  * Similarly, in `Topology -eq 'member'` (`lines 408, 426-581`), no writer lock is acquired before checking `Test-Path -LiteralPath $targetRoot`, and `catch` at `line 577` unconditionally deletes `$targetRoot` even if `Initialize-SquadFederation.ps1` aborted with exit code 5 because `$targetRoot` already existed.
* **Impact**: Violates Council Condition `C5`, `NFR-003`, `AC-09`, and `AC-12`. Aborted pre-cutover checks can destroy pre-existing or concurrently created target Squad state.
* **Smallest Corrective Action**: Track `$targetRootPublished = $false` and set `$targetRootPublished = $true` only immediately after `[IO.Directory]::Move($stageSquadRoot, $targetRoot)` succeeds (and in `member` topology only after `Initialize-SquadFederation.ps1` succeeds). In `catch`, remove `$targetRoot` only when `$targetRootPublished` is `$true`. Remove empty scaffold directories bottom-up with non-recursive `[IO.Directory]::Delete($dir, $false)` as in `Initialize-Squad.ps1:435-439`.

---

#### `RV-003` — High (`functional`): Missing multi-root cooperative writer locks, missing `.squad-import-*` check in `Get-SquadPromotionPlan.ps1`, and false `no-op` repeat import detection on drifted targets
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:1-857`: Does not acquire `Join-Path ([IO.Path]::GetTempPath()) "hve-squad-handoff-<16-uppercase-hex>.lock"` before mutating standalone, federation, or member roots.
  * `squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1`: Not updated to detect active or stale `.copilot-tracking/.squad-import-*` staging directories alongside `.squad-init-*` and `.squad-federation-init-*`.
  * `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1:171-177`:
    ```powershell
    if (Test-Path -LiteralPath $receiptPath -PathType Leaf) {
        $existingReceipt = Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json -AsHashtable
        if ([string]$existingReceipt.planIdentity -ceq $planIdentity -and [string]$existingReceipt.status -ceq 'imported') {
            $status = 'no-op'
        }
    }
    ```
    This block runs **after** `$status` was computed from `$conflicts` (`line 170`), unconditionally overwriting `$status = 'no-op'` even when `$conflicts.Count -gt 0` (for example, when an imported file in `$RepoRoot` was modified after import) or when `team.md` / `routing.md` / repo assets were deleted after import (`status -eq 'create'`). `Import-SquadBundle.ps1:259-269` then short-circuits on `$plan.status -eq 'no-op'` without checking `$plan.conflicts` or target file integrity.
* **Impact**: Violates Council Conditions `C5` and `CM3`, `P04-T01` Steps 1–2, and `AC-12`. Repeat import returns a false `no-op` when post-commit target files have drifted or been deleted, and concurrent writer transactions are not serialized.
* **Smallest Corrective Action**:
  1. Acquire `hve-squad-handoff-<16-uppercase-hex>.lock` in ascending normalized target-root order in `Import-SquadBundle.ps1`.
  2. Add `.squad-import-*` detection to `Get-SquadPromotionPlan.ps1`.
  3. In `Get-SquadImportPlan.ps1:171-177`, set `$status = 'no-op'` only when `$conflicts.Count -eq 0`, `@($fileActions | Where-Object status -ne 'exact-match-reuse').Count -eq 0`, and the target squad/member root files (`team.md`, `routing.md`, `federation.md`, `state.json`) exist and match the imported projection.

---

#### `RV-004` — High (`security`): Bundled `.agent.md` and `SKILL.md` frontmatter `name:` check does not block shadowing of shipped HVE Squad / HVE Core worker agents or skills
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:23-35, 519-549`:
    * `$script:ProtectedGovernanceAgents` lists only 11 governance agent names (`Squad Coordinator`, `Squad Federation Coordinator`, `Squad Scribe`, `Squad Challenger`, `Council Critic`, `Council Arbiter`, `RPI Plan Critic`, `RPI Reviewer`, `HVE Builder Review`, `BRD Quality Reviewer`, `PRD Quality Reviewer`).
    * `Read-SquadPortableBundle` (`lines 519-526`) populates `$reservedNames` only from `$script:ProtectedGovernanceAgents` and `$row['Agent Name (Primary)']` in `$manifest.roster`.
    * Shipped worker/specialist agents (e.g., `Squad Implementor`, `Squad Lead`, `Squad Researcher`, `Squad Reviewer`, `Squad Deployer`, `Squad Cost Manager`, `Squad Doctor`, `Squad Azure Architect`, etc.) are not checked unless they appear in `$manifest.roster`, and **no shipped skill identities** (e.g., `squad`, `code-review`, `rpi-research`, `rpi-plan`, `rpi-implement`, `rpi-review`) are in `$reservedNames` at all.
* **Impact**: Violates Council Architect Condition `C3` (*"Parse YAML frontmatter `name:` from bundled `.agent.md` and `SKILL.md` entries before staging and reject collisions against shipped HVE Squad/HVE Core identities, governance roles, or duplicate bundle identities"*) and `AC-07`. A bundle can ship `.github/skills/custom/SKILL.md` with `name: squad` or `.github/agents/custom.agent.md` with `name: Squad Deployer` (when not in the bundle's roster) and shadow shipped plugin capabilities in the target repo.
* **Smallest Corrective Action**: In `SquadPortability.psm1` (`Read-SquadPortableBundle`), query shipped (non-repo-local) agent and skill names via `Get-SquadAgentIndex` / `Get-SquadSkillIndex` (with `-RepoRoot ''` or excluding repo-local paths) and add all shipped agent and skill `name` identities to the reserved sets before checking bundled `.agent.md` and `SKILL.md` frontmatter.

---

#### `RV-005` — High (`functional` / `security`): Default `-ConnectorPolicy exclude` leaks `bindingRows` into exported rosters, and `-AllowPendingConnectionRefs` leaves `Role Mode = add` bindings dispatchable without `#298` isolation
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1:169-196`:
    * At `lines 169-172`, `$bindingRows` is filtered only when `$Scope -eq 'connector' -and $ConnectorPolicy -eq 'selected'`. When exporting `-Scope squad`, `-Scope members`, or `-Scope federation` with the default `-ConnectorPolicy exclude` (or `-ConnectorPolicy selected`), `$roster[i].bindingRows` still retains all rows from the source `team.md` `## Connector Bindings` table even though excluded connectors are omitted from `manifest.connectors` and `manifest.inventory`.
    * On import, `Import-SquadBundle.ps1:541, 708` calls `Add-PortableConnectorBindingTable`, writing those `## Connector Bindings` rows into the target `team.md` pointing to `connectors/<id>.json` files that were never exported.
  * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:55-57, 318-320`:
    * When `-AllowPendingConnectionRefs` is passed for a bundle with unresolved `connectionBindingRefs`, `Default Execution` is rewritten to `'ask'` for `Role Mode = add` bindings (`if ([string]$binding['Role Mode'] -eq 'add') { 'ask' } else { 'original' }`).
    * Neither `Register-SquadConnector.ps1` nor `Resolve-SquadConnectorDispatch.ps1` records or checks pending `connectionBindingRefs`. A binding with `Default Execution = ask` (or an explicit connector selection at dispatch time) remains eligible for dispatch in `Resolve-SquadConnectorDispatch.ps1` before `#298` session/workspace isolation is resolved.
* **Impact**: Violates Council Condition `C4`, `AC-06`, and the `#298` boundary. Squads exported with `-ConnectorPolicy exclude` carry broken connector binding rows into target repos, and connectors imported with `-AllowPendingConnectionRefs` are not durably blocked from runtime dispatch.
* **Smallest Corrective Action**:
  1. In `Get-SquadExportPlan.ps1:169-173`, filter `$bindingRows` for all scopes so bindings are empty when `$ConnectorPolicy -eq 'exclude'` and restricted to `$ConnectorIds` when `$ConnectorPolicy -eq 'selected'`.
  2. Persist unresolved `connectionBindingRefs` in the target connector ownership sidecar or binding metadata on import, and make `Resolve-SquadConnectorDispatch.ps1` fail closed when a connector has unresolved `connectionBindingRefs`.

---

#### `RV-006` — Medium (`functional`): Archive/path/size limits and schema compatibility allowlists diverge from `portable-bundle-contract.md` and `NFR-002`
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:20, 178-179, 437-505`:
    * Enforces `$script:PortableMaxEntries = 1024`, `$segments.Count -gt 64`, and `$Path.Length -gt 320`, and does not check compressed archive byte length against `25MB`, whereas `NFR-002` and `P01-T02` specify `512` entries, `16` segments, `240` characters, and `25 MiB` compressed archive size.
  * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1:198`:
    * `$normalized -match '^\.copilot-tracking/squad/'` unconditionally throws `"Live squad state path is forbidden in portable inventory: $Path"`, blocking `.copilot-tracking/squad/connectors/<id>.json` and `.copilot-tracking/squad/connectors/<id>.ownership.json` even though `squad-src/.github/skills/squad/references/portable-bundle-contract.md:50` and `P01-T02` explicitly list `.copilot-tracking/squad/connectors/<id>.json` and `.copilot-tracking/squad/connectors/<id>.ownership.json` as allowed inventory roots.
  * `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1:67` & `Invoke-SquadDoctor.ps1:180`:
    * Only accept `schemaVersions.squad` in `@('1.3', '1.4')`, rejecting `1.0`, `1.1`, and `1.2`, contradicting `portable-bundle-contract.md:107` (*"Allowlisted staged migrations: Squad state `1.0`/`1.1`/`1.2`/`1.3` -> `1.4`; federation state `1.2` -> `1.3`"*).
* **Impact**: Contract-compliant bundles using `.copilot-tracking/squad/connectors/<id>.json` or Squad schema `1.0`–`1.2` fail validation, while archives exceeding `NFR-002` structural caps pass.
* **Smallest Corrective Action**: Update `SquadPortability.psm1` to enforce `512` entries, `16` segments, `240` chars, and `25MB` compressed archive size; allow `.copilot-tracking/squad/connectors/<id>.json` and `.ownership.json` before the `.copilot-tracking/squad/` state block; and include `'1.0', '1.1', '1.2'` in the Squad schema migration allowlist in `Get-SquadImportPlan.ps1` and `Invoke-SquadDoctor.ps1`.

---

#### `RV-007` — Medium (`functional`): Imported `Packs:` bypass `Initialize-Squad.ps1` pack-resource recording in `decisions.md`
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1:145, 536-540, 702-707`:
    * `Get-PortableInitPayload` (`line 145`) passes `packs = @()` to `Initialize-Squad.ps1`, so `Initialize-Squad.ps1` writes `decisions.md` without a `* Pack resources:` line.
    * Then `Import-SquadBundle.ps1` (`lines 538` and `704`) injects `Packs: <packs>` directly into `team.md` after `Initialize-Squad.ps1` (and in `member` topology, after `Initialize-SquadFederation.ps1` has already run `Measure-SquadLedger.ps1 -Write`).
* **Impact**: Imported squads with active packs have `Packs:` in `team.md` without the corresponding `* Pack resources:` entry in `decisions.md`.
* **Smallest Corrective Action**: Record the imported pack resource state (`declined` or host-unverified until `Install-SquadPackResources.ps1` is explicitly approved) in `decisions.md` before `Measure-SquadLedger.ps1 -Write` runs, or pass the packs with `declined` resource decisions through `Initialize-Squad.ps1`.

---

#### `RV-008` — Medium (`readiness` / `standards`): Missing Doctor `-PreviewMigration` / `-Repair template-migration`, missing skill reference and bilingual doc wiring, and new PSScriptAnalyzer warnings
* **Evidence**:
  * `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1:19-30, 170-202`: Adds `-BundlePath` read-only inspection, but omits `-PreviewMigration` and `-Repair template-migration` (with `.doctor-<sha256>.bak` backup and post-repair `Get-SquadDispatchBrief.ps1 -CheckLedger` verification) required by `P05-T01` and `AC-10`.
  * `squad-src/.github/skills/squad/references/`: None of the 6 skill reference files planned in `P06-T01` (`00-index.md`, `coordinator-init.md`, `federation-init.md`, `builder-workflows.md`, `connector-contract.md`, `doctor.md`) were updated.
  * `docs/` & `docs/fr/`: Only `docs/maintaining.html` and `docs/fr/maintaining.html` were updated; `getting-started.html`, `usage.html`, `connector.html`, and `troubleshooting.html` (EN and FR) required by `P06-T02` and `AC-14` were not updated.
  * `Invoke-ScriptAnalyzer -Settings ./PSScriptAnalyzerSettings.psd1 -Severity Warning,Error` reports warnings in modified/new files:
    * `squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1:245, 431-438` (`PSUseShouldProcessForStateChangingFunctions` on `New-SquadConnectorOwnershipEntry`, `PSUseConsistentIndentation`).
    * `tests/tier0/PortableSquadBundle.Tests.ps1:6, 22, 49` (`PSReviewUnusedParameter` on `$SourceRoot` because `line 9` re-resolves `$PSScriptRoot` instead of using `$SourceRoot`, and `PSUseShouldProcessForStateChangingFunctions`).
    * `tests/tier1/PortableSquadLifecycle.Tests.ps1:18` (`PSUseShouldProcessForStateChangingFunctions`).
* **Impact**: Coordinator, Builder, and Doctor prompt references do not surface the new portable bundle workflows; Doctor cannot preview or repair workspace template migrations (`AC-10`); user documentation outside `maintaining.html` is incomplete (`AC-14`); and new PowerShell artifacts have linter warnings (`NFR-005`).
* **Smallest Corrective Action**: Implement `-PreviewMigration` and `-Repair template-migration` in `Invoke-SquadDoctor.ps1`, update the 6 skill reference files and 4 remaining EN/FR docs page pairs, and resolve the PSScriptAnalyzer warnings in `SquadBuilder.Common.ps1`, `PortableSquadBundle.Tests.ps1`, and `PortableSquadLifecycle.Tests.ps1`.

---

## 3. Acceptance Criteria Dispositions (`AC-01` – `AC-14`)

| ID | Criterion | Disposition | Evidence & Notes |
| :--- | :--- | :--- | :--- |
| `AC-01` | Export supports all four scopes: connector-only, single squad, selected federation members, and complete federation. | **partial** | `Get-SquadExportPlan.ps1:22, 95-145` and `Export-SquadBundle.ps1` implement all 4 scopes, but default `-ConnectorPolicy exclude` leaks `bindingRows` into exported Squad/federation rosters (`RV-005`). |
| `AC-02` | Export preview lists every included file, omitted path/reason, pack dependency, connector binding, and target path mapping before any bundle is written. | **satisfied** | `Get-SquadExportPlan.ps1:295-372` emits `manifest`, `files` (with `classification`, `destinationRole`, `inclusionReason`), `dependencies`, and `omitted` before `Export-SquadBundle.ps1 -Confirmed`. |
| `AC-03` | Default export excludes live connector exchanges/results/snapshots, private connector state, history, consumption, sessions, credentials, and host caches. | **satisfied** | `SquadPortability.psm1:198-206` and `Get-SquadExportPlan.ps1:359-363` exclude live `.copilot-tracking/squad/` state, `.connector-drops/**` live envelopes (except `/examples/`), and secrets (`Test-SquadPortableSecretContent`). |
| `AC-04` | Import supports fresh squad creation, fresh federation creation, selected-member import as standalone or federation member, and connector-only import into an existing squad. | **partial** | All 4 target topologies work for built-in agents (`PortableSquadBundle.Tests.ps1`, `PortableSquadLifecycle.Tests.ps1`), but standalone/federation imports fail when a repo-owned Primary agent is in the roster (`RV-001`) and active `Packs:` omit `decisions.md` pack-resource lines (`RV-007`). |
| `AC-05` | Selected federation members imported as a standalone squad have member-scoped deliverable roots and state paths remapped to standalone squad paths. | **satisfied** | `Get-SquadImportPlan.ps1:13-22` (`ConvertTo-PortableProjectedDeliverableRoot`) and `Import-SquadBundle.ps1:94-103` remap `.copilot-tracking/squad/members/<source>/<leaf>/` to `.copilot-tracking/<leaf>/`; verified by `PortableSquadLifecycle.Tests.ps1:109-125`. |
| `AC-06` | Connector export/import supports manifest-only, scaffold, runner, implementation, and full-bundle depths using declared ownership (`connectors/<id>.ownership.json`) while keeping `#298` connection bindings secret-free and inert until resolved. | **blocked** | `SquadBuilder.Common.ps1:245-299` and `Get-SquadExportPlan.ps1:203-256` enforce declared ownership depths, **but** `-AllowPendingConnectionRefs` sets `Role Mode = add` to `ask` with no runtime block in `Resolve-SquadConnectorDispatch.ps1`, and `-ConnectorPolicy exclude` leaks `bindingRows` (`RV-005`). |
| `AC-07` | Archive validation rejects path traversal, absolute/UNC/drive paths, Windows reserved names, links/reparse points, duplicate/case-colliding entries, oversize payloads, duplicate JSON keys, and reserved governance role shadowing before extraction. | **partial** | Traversal, UNC/drive, reserved device names, reparse points, case collisions, duplicate JSON keys (`JsonDocument.Parse` reader), and the 11 governance agent names are rejected (`SquadPortability.psm1`), **but** shipped worker/specialist agents and all shipped skills are not protected from frontmatter `name:` shadowing (`RV-004`), and `NFR-002` archive/entry/segment caps are relaxed (`RV-006`). |
| `AC-08` | Imported squads and federations pass `Measure-SquadLedger.ps1 -Check`, `Get-SquadDispatchBrief.ps1 -CheckLedger`, and `Invoke-SquadDoctor.ps1`. | **partial** | Passes for built-in rosters (`Import-SquadBundle.ps1:730-814`), **but** fails before ledger/brief checks whenever a standalone or federation bundle uses a repo-owned Primary agent (`RV-001`). |
| `AC-09` | Import never silently overwrites existing customized squad, member, connector, agent, skill, or script files; conflicts are surfaced in the preview plan and failed owned writes roll back cleanly. | **blocked** | Preview surfaces conflicts (`Get-SquadImportPlan.ps1:122-170`), **but** pre-cutover failure in `Import-SquadBundle.ps1:790-823` destructively deletes `$targetRoot` via `Remove-Item -Recurse -Force` even when `$stageSquadRoot` was never moved (`RV-002`). |
| `AC-10` | Template and schema version mismatches fail closed with explicit `Invoke-SquadDoctor.ps1` diagnostics and previewable migration plans for allowlisted schema transitions. | **partial** | `Invoke-SquadDoctor.ps1 -BundlePath` and `Get-SquadImportPlan.ps1` inspect bundles and preview `1.3 -> 1.4` / `1.2 -> 1.3` migrations, **but** Squad `1.0`–`1.2` migrations promised in `portable-bundle-contract.md:107` are rejected (`RV-006`), and Doctor `-PreviewMigration` / `-Repair template-migration` on workspace roots were not implemented (`RV-008`). |
| `AC-11` | Exporting the same source state with the same parameters and `-ExportedAtUtc` produces byte-identical bundles and identical `exportId` digests. | **satisfied** | `Export-SquadBundle.ps1:94-112` normalizes ZIP timestamps (`2026-01-01T00:00:00Z`), compression (`Optimal`), and UTF-8 LF JSON; `exportId` hashes the canonical descriptor without `exportedAtUtc`; verified by `PortableSquadBundle.Tests.ps1:89-104`. |
| `AC-12` | Repeating the same confirmed import against an already-imported target is a deterministic `no-op` with zero duplicate rows, history entries, or ledger drift. | **blocked** | `Get-SquadImportPlan.ps1:171-177` forces `status = 'no-op'` whenever the receipt file exists with matching `planIdentity`, ignoring `$conflicts` or post-import modifications/deletions of target files (`RV-003`), and `Import-SquadBundle.ps1` lacks cooperative writer locks (`RV-002`, `RV-003`). |
| `AC-13` | External pack installation, MCP server setup, and host reloads remain explicit user-approved follow-ups and are never executed inside `Import-SquadBundle.ps1`. | **partial** | `Import-SquadBundle.ps1` never invokes `Install-SquadPackResources.ps1`, MCP setup, or host reloads, **but** patches `Packs:` into `team.md` without recording `* Pack resources:` in `decisions.md` (`RV-007`). |
| `AC-14` | All new scripts, contract references, bilingual docs (`docs/` and `docs/fr/`), packaging manifests, and Tier 0 / Tier 1 Pester suites pass validation. | **partial** | `Packaging.Tests.ps1`, `PortableSquadBundle.Tests.ps1`, `PortableSquadLifecycle.Tests.ps1`, `Test-SourceHeaders.ps1`, and `npm run docs:test` pass, **but** skill references (`P06-T01`) and 4 of 5 bilingual doc page pairs (`P06-T02`) were not updated, and PSScriptAnalyzer emits warnings on `SquadBuilder.Common.ps1` and the new test files (`RV-008`). |

---

## 4. Council Condition Dispositions (All 13 Conditions)

### Architect Conditions (`C1` – `C7`)

| ID | Condition | Disposition | Evidence & Notes |
| :--- | :--- | :--- | :--- |
| `C1` | **Deterministic `exportId` and ZIP byte stability**: Compute `exportId` over canonical bundle descriptor excluding `exportedAtUtc` (or require explicit `-ExportedAtUtc` for reproducible builds) and normalize ZIP entry ordering, permissions, and fixed timestamps (`2026-01-01T00:00:00Z`). | **Satisfied** | `Get-SquadExportPlan.ps1:313-336` computes `exportId` over `$descriptor` (which excludes `exportedAtUtc` and `exportId`); `Export-SquadBundle.ps1:83-107` sorts entries ordinally and sets `LastWriteTime = 2026-01-01T00:00:00Z`. |
| `C2` | **Declared connector ownership sidecar (`connectors/<id>.ownership.json`)**: Emit `connectors/<id>.ownership.json` from `SquadBuilder.Common.ps1` and require it for any export depth above `manifest`; forbid heuristic filename or mailbox discovery. | **Partial** | `SquadBuilder.Common.ps1:245-299` emits `connectors/<id>.ownership.json` and `Get-SquadExportPlan.ps1:203-231` requires it above `manifest`, **but** `SquadPortability.psm1:198` rejects `.copilot-tracking/squad/connectors/<id>.json` and `.ownership.json` despite `portable-bundle-contract.md:50` allowing them (`RV-006`). |
| `C3` | **Frontmatter identity & governance anti-shadowing**: Parse YAML frontmatter `name:` from bundled `.agent.md` and `SKILL.md` entries before staging and reject collisions against shipped HVE Squad/HVE Core identities, governance roles, or duplicate bundle identities; reject duplicate JSON keys via `Utf8JsonReader`. | **Blocked** | `SquadPortability.psm1:52-104` rejects duplicate JSON keys via `JsonDocument.Parse` + recursive enumeration, **but** `SquadPortability.psm1:519-549` checks frontmatter `name:` only against 11 governance names and `$manifest.roster` Primary agents, omitting shipped worker/specialist agents and all shipped skills (`RV-004`). |
| `C4` | **Inert connection-binding references until `#298`**: Export/import `connectionBindingRefs` as secret-free logical references (`id`, `provider`, `scope`, `requiredParameters`, `activationPolicy: "manual-post-import"`), keep imported bindings with unresolved `connectionBindingRefs` non-dispatchable until explicit target resolution, and never write live provider bindings during import. | **Blocked** | `Import-SquadBundle.ps1:55-57, 318-320` rewrites `Role Mode = add` bindings to `Default Execution = ask` when `-AllowPendingConnectionRefs` is passed, leaving them dispatchable in `Resolve-SquadConnectorDispatch.ps1`, and `Get-SquadExportPlan.ps1:169-196` leaks `bindingRows` when `-ConnectorPolicy exclude` is used (`RV-005`). |
| `C5` | **Multi-root lock ordering & promotion/init staging hygiene**: Acquire `hve-squad-handoff-<16-uppercase-hex>.lock` in ascending normalized target-root order, stage under `.copilot-tracking/.squad-import-<guid>/`, and teach `Get-SquadPromotionPlan.ps1` and `Invoke-SquadDoctor.ps1` to detect stale `.squad-import-*` directories. | **Blocked** | `Import-SquadBundle.ps1` never acquires `hve-squad-handoff-<16-uppercase-hex>.lock` on standalone, federation, or member roots; `Get-SquadPromotionPlan.ps1` was not updated to detect `.squad-import-*` directories; and pre-cutover failure in `Import-SquadBundle.ps1:819-821` deletes `$targetRoot` (`RV-002`, `RV-003`). |
| `C6` | **Staged repo-owned Primary agent validation order**: Stage repository-scoped `.github/agents` and `.github/skills` before running `Initialize-Squad.ps1` or `Initialize-SquadFederation.ps1` against `-AgentRepoRoot $stageRepo`, then validate with `Get-SquadDispatchBrief.ps1 -CheckLedger` and `Invoke-SquadDoctor.ps1` before cutover. | **Blocked** | `Import-SquadBundle.ps1:675-725` runs `Initialize-SquadFederation.ps1` (`line 675`) and `Initialize-Squad.ps1` (`line 695`) **before** writing bundled `.github/agents` and `.github/skills` to `$stageRepo` (`lines 714-725`), and never stages `exact-match-reuse` agents/skills into `$stageRepo` (`RV-001`). |
| `C7` | **Explicit schema compatibility matrix**: Carry `formatVersion` plus `schemaVersions.squad`, `schemaVersions.connector`, and `schemaVersions.federation` in `squad-bundle.json`, and allow only exact matches or explicitly allowlisted staged projection migrations. | **Partial** | `squad-bundle.json` carries all required version fields (`SquadPortability.psm1:252-270`), **but** `Get-SquadImportPlan.ps1:67` and `Invoke-SquadDoctor.ps1:180` reject Squad `1.0`, `1.1`, and `1.2` migrations that `portable-bundle-contract.md:107` declares allowlisted (`RV-006`). |

### Cost Manager Conditions (`CM1` – `CM6`)

| ID | Condition | Disposition | Evidence & Notes |
| :--- | :--- | :--- | :--- |
| `CM1` | **Zero AI tokens on the portability lifecycle**: Implement export planning, bundle creation, archive validation, import preview, staged import, rollback, and Doctor inspection purely in deterministic PowerShell (`AI cost: none`), without Scribe or worker model dispatches. | **Satisfied** | All 6 new scripts (`SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`, `Test-SquadPortableBundle.ps1`) and `Invoke-SquadDoctor.ps1 -BundlePath` execute in pure PowerShell with zero LLM/subagent dispatches. |
| `CM2` | **Default exclusion of mutable financial/operational ledgers & byte-for-byte preservation on additive imports**: Exclude `consumption.md`, `consumption-rates.md`, `consumption-sessions.json`, and `history/` by default; initialize fresh targets with zero-token deterministic seed entries; preserve existing target ledgers byte-for-byte during connector-only and additive member imports. | **Satisfied** | Mutable ledgers and `history/` are excluded (`SquadPortability.psm1:198-200`, `Get-SquadExportPlan.ps1:359-363`), fresh targets use `Get-PortableZeroUsage` (`Import-SquadBundle.ps1:27-33`), and connector-only import delegates to `Register-SquadConnector.ps1` which preserves `consumption*.md` and `history/` byte-for-byte. |
| `CM3` | **Hash-locked preview-to-apply & zero-write `no-op` re-import**: Bind `Export-SquadBundle.ps1` and `Import-SquadBundle.ps1` to `-ExpectedPlanSha256` and write transport plans outside `.copilot-tracking/squad/`; make repeat import of an already-applied `planIdentity` a zero-write `no-op` when post-commit hashes match. | **Blocked** | `-ExpectedPlanSha256` and `Write-SquadTransportJson` are enforced, **but** `Get-SquadImportPlan.ps1:171-177` marks repeat imports as `no-op` from the receipt file alone without verifying that post-commit target files still match or that `$conflicts.Count -eq 0` (`RV-003`). |
| `CM4` | **Non-portable `economy` consent & model-routing governance**: Never activate `Model routing: economy` silently from an imported bundle; require explicit target `-TargetModelRouting` or target confirmation, and strip unavailable model overrides in preview. | **Satisfied** | `Get-SquadImportPlan.ps1:114-120` flags `modelRouting == 'economy'` as an unresolved target input (`modelRouting=economy (requires explicit target consent or -TargetModelRouting override)`), and `Import-SquadBundle.ps1:594-599, 681-687` refuses `economy` unless explicitly overridden with `-TargetModelRouting ranked|manual|off`. |
| `CM5` | **Mandatory human confirmation before bundle write or import apply**: Require `-Confirmed` on `Export-SquadBundle.ps1` and `Import-SquadBundle.ps1`; keep `Get-SquadExportPlan.ps1`, `Get-SquadImportPlan.ps1`, `Test-SquadPortableBundle.ps1`, and `Invoke-SquadDoctor.ps1 -BundlePath` strictly read-only with respect to Squad state. | **Satisfied** | `Export-SquadBundle.ps1:45` and `Import-SquadBundle.ps1:242` require `-Confirmed`; all preview/validation/doctor bundle paths are read-only with respect to `.copilot-tracking/squad/`. |
| `CM6` | **Sub-squad turn budget discipline**: Keep implementation within a single Implementor pass plus one Reviewer pass and one final Scribe batch without cold-Scribe escalation. | **Satisfied** | Sub-squad `issue-299` executed within the planned single Implementor + Reviewer + Scribe cadence without cold-Scribe escalation. |

---

## 5. Validation Performed

All validation commands were executed read-only without mutating repository source, tests, docs, or Squad state:

1. **Tier 0 & Tier 1 Portable Squad Pester Suites**:
   * Command: `pwsh -NoProfile -Command "Invoke-Pester -Path 'tests/tier0/PortableSquadBundle.Tests.ps1','tests/tier1/PortableSquadLifecycle.Tests.ps1' -Output Detailed"`
   * Result: **PASS** — `11 passed, 0 failed` (`8/8` in `PortableSquadBundle.Tests.ps1`, `3/3` in `PortableSquadLifecycle.Tests.ps1`, duration `319.21s`).
2. **Tier 0 Packaging Verification (`Packaging.Tests.ps1`)**:
   * Command: `pwsh -NoProfile -Command "$c = New-PesterContainer -Path 'tests/tier0/Packaging.Tests.ps1' -Data @{ SourceRoot = (Get-Location).ProviderPath }; Invoke-Pester -Container $c -FullNameFilter @('*D7-1*', '*Deterministic coordinator*') -Output Detailed"`
   * Result: **PASS** — `46 passed, 0 failed` (verifies `portable-bundle-contract.md` and all 6 new portability scripts ship byte-identically in the built plugin output).
3. **Documentation & Bilingual Localization Suite (`npm run docs:test`)**:
   * Command: `npm run docs:test`
   * Result: **PASS** — `195 passed, 0 failed` (`36.6s`).
4. **Source Header Compliance (`Test-SourceHeaders.ps1`) & Whitespace Check (`git diff --check`)**:
   * Command: `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1 ; git --no-pager diff --check`
   * Result: **PASS** — `Eligible=442 Headed=442 Excluded=190`, `git diff --check` clean (exit code `0`).
5. **PSScriptAnalyzer (`Invoke-ScriptAnalyzer -Settings ./PSScriptAnalyzerSettings.psd1 -Severity Warning,Error`)**:
   * Command: Per-file `Invoke-ScriptAnalyzer -Path <file> -Settings ./PSScriptAnalyzerSettings.psd1 -Severity Warning,Error` across all new and modified `#299` PowerShell files.
   * Result: **WARNINGS PRESENT** — `0` warnings in `SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`, and `Test-SquadPortableBundle.ps1`; warnings present in `SquadBuilder.Common.ps1` (`lines 245, 431-438`), `tests/tier0/PortableSquadBundle.Tests.ps1` (`lines 6, 22, 49`), and `tests/tier1/PortableSquadLifecycle.Tests.ps1` (`line 18`) (recorded in `RV-008`).

---

## 6. Plan Deviations & `#298` Boundary Assessment

### Plan Deviations
* **Planned but not done**:
  * `P02-T02` / `P04-T02`: `New-SquadConnector.ps1`, `New-SquadExternalEndpoint.ps1`, `Register-SquadConnector.ps1`, `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, `SquadCoordinator.psm1`, and `Get-SquadPromotionPlan.ps1` were not updated (`Initialize-Squad.ps1` and `Initialize-SquadFederation.ps1` do not accept `-BundlePath`; `Get-SquadPromotionPlan.ps1` does not check `.squad-import-*`).
  * `P05-T01`: `Invoke-SquadDoctor.ps1` implements `-BundlePath` inspection only; `-PreviewMigration` and `-Repair template-migration` on workspace roots were not implemented (`RV-008`).
  * `P06-T01`: The 6 skill reference files (`00-index.md`, `coordinator-init.md`, `federation-init.md`, `builder-workflows.md`, `connector-contract.md`, `doctor.md`) were not updated (`RV-008`).
  * `P06-T02`: Only `docs/maintaining.html` and `docs/fr/maintaining.html` were updated; `getting-started.html`, `usage.html`, `connector.html`, and `troubleshooting.html` (EN and FR) were not updated (`RV-008`).
* **Done differently than planned**:
  * `SquadPortability.psm1` uses `1024` max entries, `64` path segments, `320` path chars, and no `25 MiB` compressed size check instead of the `512` / `16` / `240` / `25 MiB` limits in `P01-T02` / `NFR-002` (`RV-006`).
  * `Invoke-SquadDoctor.ps1:121` removed `'consumption.md'` from `$required` for federation roots so Doctor passes on federation roots created by `Initialize-SquadFederation.ps1` (which writes `consumption-rates.md` and `history/<member>.md` at the federation root rather than `consumption.md`).

### `#298` Boundary Assessment & Remaining Risks
* `#299` rightly avoids implementing live provider connection-binding isolation or secret transport (which belong to `#298`).
* However, as documented in `RV-005`, when a connector with `connectionBindingRefs` is imported with `-AllowPendingConnectionRefs`, `Import-SquadBundle.ps1` sets `Default Execution = ask` for `Role Mode = add` bindings and does not persist any pending-connection-ref guard checked by `Resolve-SquadConnectorDispatch.ps1`. Until `RV-005` is fixed, an imported `add` connector with unresolved `#298` connection references can still be selected and dispatched before `#298` session/workspace isolation is bound.
