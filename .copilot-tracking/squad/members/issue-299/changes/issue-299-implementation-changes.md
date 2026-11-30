# Issue #299 implementation changes

## Outcome

Implemented and finalized the portable Squad configuration bundle workflow for
connector-only, single-squad, selected federation-member, and full-federation
exports and imports (`P01` through `P04`, tasks `P01-T01` through `P04-T02`).
The delivery also includes Doctor/initialization integration, synchronized English
and French documentation, packaging registration, and Tier 0/Tier 1 validation
(`P05` through `P07`).
The implementation includes additive import of a selected member into an existing
federation, connector-only registration into an existing squad, deterministic
canonical content digests (`exportId`), non-executing archive inspection,
transaction rollback, and all 13 Council conditions (`C1`–`C7`, `CM1`–`CM6`).

## Changed files

### Runtime, contract, and documentation artifacts

* [squad-src/.github/skills/squad/scripts/SquadPortability.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPortability.psm1) — Added portable bundle contract module with canonical JSON serialization (`[StringComparer]::Ordinal` key ordering, array preservation, `-DateKind String` JSON reparse stability), duplicate-key AST rejection, closed-schema manifest validation, explicit operational state and live `.connector-drops/` path rejection, streamed ZIP type/size/`25x`-ratio checks, secret and machine-path scanning, non-executing archive inspection, and protected governance role/identity guards.
* [squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1) — Added read-only deterministic export planner across `connector`, `squad`, `members`, and `federation` scopes with deterministic scriptblock sorting across `IDictionary` and object collections, connector ownership sidecar closure (`manifest`, `adapter`, `package`), pack/external dependency disclosure, and omitted-item accounting.
* [squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1) — Added confirmed deterministic ZIPpackager revalidating `ExpectedPlanSha256`, source file hashes, secret checks, fixed archive timestamps (`1980-01-01T00:00:00Z`), and post-write `Read-SquadPortableBundle` verification.
* [squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1) — Added read-only import planner with conflict classification (`identical`, `conflicting`, `missing-dependency`, `incompatible-version`), migration steps (`1.3 -> 1.4` squad, `1.2 -> 1.3` federation), path mapping preview, `#298` fail-closed `connectionBindingRefs` disclosure, and external dependency disclosure.
* [squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1) — Added confirmed atomic import transaction supporting `single`, `federation`, `member`, and `connector-only` topologies; bidirectional deliverable-root remapping (`ConvertTo-PortableDeliverableRoot`); full target squad/federation snapshot and rollback (`Restore-PortableFederationRootSnapshot`, `Clear-PortableCreatedPath`); zero-spend `tier-default` seed accounting; live `Invoke-SquadDoctor.ps1`, connector dispatch-state, and `Measure-SquadLedger.ps1 -Check` validation; and receipt-backed idempotent no-op.
* [squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1) — Added standalone CLI verifier for portable `.zip` bundles.
* [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1) — Extended Squad Doctor with `-BundlePath` non-executing inspection and fixed `portable-bundle-migration` subexpression formatting (`$(if ($needed.Count) { ... } else { ... })`).
* [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1) — Extended initialization context discovery with `-BundlePath` preview integration.
* [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1) — Updated staging identity resolution to support `.squad-import-*` staging directories alongside `.squad-federation-init-*`.
* [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1) — Extended connector scaffolding to emit `connectors/<id>.ownership.json` declared dependency sidecars.
* [squad-src/.github/skills/squad/references/portable-bundle-contract.md](../../../../../squad-src/.github/skills/squad/references/portable-bundle-contract.md) — Added cold reference specification for portable bundle format `1.0`, scopes, security boundaries, and CLI parameters.
* [docs/maintaining.html](../../../../../docs/maintaining.html) and [docs/fr/maintaining.html](../../../../../docs/fr/maintaining.html) — Added synchronized English and French operator documentation for exporting, inspecting, and importing portable Squad bundles.
* [.changes/unreleased/20261130-portable-squad-bundles.md](../../../../../.changes/unreleased/20261130-portable-squad-bundles.md) — Added release change fragment.

### Test suites and harness registration

* [tests/tier0/PortableSquadBundle.Tests.ps1](../../../../../tests/tier0/PortableSquadBundle.Tests.ps1) — Added Tier 0 contract tests covering deterministic export, canonical `exportId` stability, archive traversal and duplicate JSON key rejection, stale hash and probable secret rejection, unsupported version/case-collision/reserved-name/protected-governance-role rejection, connector ownership closure, connector registration transaction, fresh squad import + idempotent repeat no-op, and Doctor/Init bundle inspection.
* [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1) — Registered `portable-bundle-contract.md` in `D7-1` cold reference checks and added `SquadPortability.psm1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`, and `Test-SquadPortableBundle.ps1` to runtime packaging assertions.
* [tests/tier0/Tier0TestPlan.psm1](../../../../../tests/tier0/Tier0TestPlan.psm1) — Registered `PortableSquadBundle.Tests.ps1` in the `Contracts` shard (`Scope = 'Repository'`).
* [tests/tier1/PortableSquadLifecycle.Tests.ps1](../../../../../tests/tier1/PortableSquadLifecycle.Tests.ps1) — Added Tier 1 `PORT` lifecycle suite covering full federation round-trip, selected member to standalone squad projection (with deliverable root remapped to `.copilot-tracking/<domain>/`), and selected member addition into an existing federation under a new target member name (with deliverable root remapped to `.copilot-tracking/squad/members/<target>/<domain>/`).
* [tests/tier1/Invoke-Tier1Tests.ps1](../../../../../tests/tier1/Invoke-Tier1Tests.ps1) — Added `PORT` category to the Tier 1 test runner.

## Council conditions disposition (all 13 satisfied)

### Architect conditions (`C1`–`C7`)

* **`C1` (Archive & Path Safety)**: Enforced in `Assert-SquadPortablePath`, `Assert-SquadPortableManifest`, and `Read-SquadPortableBundle` (`SquadPortability.psm1`) — rejects relative traversal, drive/UNC roots, Windows reserved device names, invalid path characters, NUL/control bytes, symlinks/reparse points, duplicate/case-colliding/NFC-colliding entries, file/directory prefix collisions, nested archives/executables, >`240` path characters, >`16` segments, >`5 MiB` single file, >`50 MiB` inflated cumulative size, >`25 MiB` compressed archive, >`512` entries, and >`25x` streamed expansion ratio.
* **`C2` (Duplicate-Key & Closed-Schema Validation)**: Enforced via `Squad.PortabilityJson.RejectDuplicateProperties` (strict UTF-8 JSON token inspection before hashtable conversion), `Assert-SquadPortableFieldSet` closed-world property checks, and canonical `exportId` content digest (`sha256:<hex>`) excluding `exportId` and `exportedAtUtc`; timestamp-preserving `-DateKind String` is used when the installed PowerShell exposes it.
* **`C3` (No-Execution Inspection & Protected Identity Guards)**: Validation and Doctor/Init inspection never execute bundled scripts, hooks, or MCP installers. `.github/workflows/**`, `.github/hooks/**`, and `.github/instructions/**` are rejected. Protected governance roles (`coordinator`, `federation-coordinator`, `council`) and protected agent/skill names (`Squad Coordinator`, `Squad Federation Coordinator`, `Squad Scribe`, `Squad Challenger`, `squad`, `squad-*`) are blocked from redefinition or shadowing, and `scribe` remains exclusively bound to `Squad Scribe`.
* **`C4` (Connector Dependency Closure & Secret Hygiene)**: Export defaults to `manifest` depth and requires `connectors/<id>.ownership.json` with matching `owner = "connector:<id>"` for `adapter` or `package` depth. Live `.connector-drops/` runtime files outside `/examples/`, credentials, tokens, private keys, and local user home paths are blocked on both export and import.
* **`C5` (State Schema Compatibility & Explicit Migration)**: Supported source state projections (`1.3 -> 1.4` squad, `1.2 -> 1.3` federation) are rematerialized through current initializers and recorded in the import receipt; unsupported older/newer versions fail closed with `incompatible-version`.
* **`C6` (Atomic Staging, Post-Import Verification & Idempotent Re-Import)**: Imports stage in `.squad-import-<guid>`, remap member/standalone `Deliverable Root` cells (`ConvertTo-PortableDeliverableRoot`), run live `Invoke-SquadDoctor.ps1`, `Resolve-SquadConnectorDispatch.ps1`, and `Measure-SquadLedger.ps1 -Check` before commit, roll back target state and created files on any failure, and return `status = "noop"` when `.copilot-tracking/squad/imports/<exportId>.json` matches the target topology.
* **`C7` (Hot-File Isolation & Packaging Parity)**: `SKILL.md` and `squad-Watch.workflow.yml` are untouched (`0` bytes added to hot files). All new scripts and `portable-bundle-contract.md` live under `squad-src/.github/skills/squad/` and are verified by `Packaging.Tests.ps1` and `HotFileBudget.Tests.ps1`.

### Cost Manager conditions (`CM1`–`CM6`)

* **`CM1` (Script-First Zero-Model-Turn Execution)**: All 5 portability scripts and `Invoke-SquadDoctor.ps1 -BundlePath` / `Get-SquadInitContext.ps1 -BundlePath` execute deterministically in PowerShell (`AI cost: none`) with zero LLM dispatches.
* **`CM2` (Read-Only Preview Before Confirmation & Stale-Plan Refusal)**: `Get-SquadExportPlan.ps1` and `Get-SquadImportPlan.ps1` are read-only previews; apply requires `-Confirmed` and verifies `-ExpectedPlanSha256`. The sealed import plan also carries and rechecks `bundleSha256`.
* **`CM3` (Historical Spend Isolation & Zero-Spend Seeding)**: Source `consumption.md`, `consumption-rates.md`, `consumption-sessions.json`, `history/**`, `decisions.md`, `state.json`, and `imports/**` are excluded from bundles and rejected by `Assert-SquadPortablePath`. Fresh imports seed zero-token `tier-default` (`priced_as = "Claude Sonnet 4.6"`) orchestration entries and pass `Measure-SquadLedger.ps1 -Check`.
* **`CM4` (Default `manifest` Depth & Size Caps)**: `Get-SquadExportPlan.ps1` defaults `-ConnectorDepth` to `manifest` and enforces the `512`-file / `5 MiB`-per-file / `50 MiB`-inflated / `25 MiB`-compressed caps.
* **`CM5` (Hot-Path Prompt Budget Preservation)**: Cold reference documentation lives in `references/portable-bundle-contract.md`; `HotFileBudget.Tests.ps1` passes all 38 budget checks.
* **`CM6` (Non-Executing Pack & External Dependency Disclosure)**: Pack and external dependencies are emitted as `reference-only` metadata with `installDisclosure`, `approvalRequired = true`, and `hostReloadRequired = true`; import never invokes `Install-SquadPackResources.ps1` or external package managers.

## `#298` fail-closed boundary

`connectionBindingRefs` remain secret-free metadata. Until `#298` lands, `Get-SquadImportPlan.ps1` discloses pending target references and `Import-SquadBundle.ps1` fails closed unless `-AllowPendingConnectionRefs` is explicitly supplied, in which case connector bindings are staged in `original` (for `replace`) or `ask` (for `add`) mode and never activate ambient provider credentials.

## Review remediation turn (`RV-001` through `RV-008`)

Remediated all eight review findings from `.copilot-tracking/squad/members/issue-299/reviews/issue-299-review.md` and added five regression tests across `tests/tier0/PortableSquadBundle.Tests.ps1` (`11 Passed, 0 Failed`) and `tests/tier1/PortableSquadLifecycle.Tests.ps1` (`5 Passed, 0 Failed`):

* **`RV-001` (Critical — Pre-init staging of bundled repo-owned `.github/agents/**` and `.github/skills/**`, including `exact-match-reuse`)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1` (`Get-RepositoryCustomIdentityInventory`, lines `176`–`246`, invoked at line `498`): discovers repo-owned `.github/agents/*.agent.md`, `.agents/agents/*.agent.md`, `.github/skills/*/SKILL.md`, and `.agents/skills/*/SKILL.md` referenced by roster `teamRows` (`Primary`, `Alternate Agents`, and `Selection Cue`) and includes non-protected custom definitions in the portable bundle inventory alongside `dependencies.externalIdentities`.
    * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (lines `900`–`908` and `979`): stages every `create` and `exact-match-reuse` bundle entry into `$stageRepo` before invoking `Initialize-Squad.ps1` or `Initialize-SquadFederation.ps1`, and passes `-AgentRepoRoot $stageRepo` so `Assert-SquadValidPrimaryAgent` resolves bundled custom agents and skills during staged initialization; only `create` entries are added to `$stagedAssets` for live cutover.
    * **Regression test**: `PortableSquadLifecycle.Tests.ps1` — `imports a squad with bundled repo-owned custom agents, skills, and packs while preserving pack accounting`.
* **`RV-002` (Critical — Safe rollback of pre-existing or pre-cutover `targetRoot`)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (lines `517`–`519`, `656`–`660`, `696`, `873`–`879`, `884`, `1027`, `1085`–`1087`): tracks `$publishedTargetRoot` (for `single`/`federation` cutover) and `$publishedMemberRoot` (for `member` expansion) and snapshots pre-existing targets via `Get-PortableFederationRootSnapshot` / `Restore-PortableFederationRootSnapshot`. Outer and inner `catch` blocks delete `$targetRoot` only when the current transaction itself published that root (`if ($publishedTargetRoot -and (Test-Path -LiteralPath $targetRoot))`); pre-cutover validation/planning failures and `connector-only` rollbacks never delete a pre-existing squad root.
    * **Regression test**: `PortableSquadLifecycle.Tests.ps1` — `detects post-image drift after import, blocks stale .squad-import-* stages, and preserves existing squad roots on rollback`.
* **`RV-003` (High — Canonical writer lock acquisition, `.squad-import-*` stale-stage checks, and post-image `no-op` verification)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (lines `40`–`96`, `449`–`495`, `587`–`595`, `797`–`806`, `1091`–`1093`): acquires canonical `FileShare.None` `.squad-writer.lock` handles via `Get-PortableWriterLockTargetList` / `Enter-PortableWriterLock` / `Exit-PortableWriterLock` across target and parent federation roots, temporarily releasing and re-acquiring around nested child scripts (`Register-SquadConnector.ps1`, `Initialize-SquadFederation.ps1`) that acquire the same lock in a child process.
    * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (`Test-PortableNoStaleTransactionDirectory`, lines `98`–`109`), `squad-src/.github/skills/squad/scripts/Get-SquadPromotionPlan.ps1` (lines `51`–`64`), and `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1` (lines `357`–`365`): scan both `.copilot-tracking` and `$SquadRoot` for `.squad-import-*` and `.squad-promotion-*` directories and fail closed (`stale-transaction-directory` / `stale-transaction`).
    * `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1` (`Test-PortableTargetStateMatchesReceipt`, lines `92`–`127`, and lines `363`–`384`) and `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (`Get-PortableTargetStateHashTable`, lines `111`–`123`, and lines `424`–`447`): record `targetStateHashes` (`team.md`, `routing.md`, `federation.md`, `meta-routing.md`, `members/*/team.md`, `members/*/routing.md`) and `migratedFileHashes` in the import receipt and require both zero file conflicts and exact post-image hash equality before classifying a repeat import as `no-op`.
    * **Regression test**: `PortableSquadLifecycle.Tests.ps1` — `detects post-image drift after import, blocks stale .squad-import-* stages, and preserves existing squad roots on rollback`.
* **`RV-004` (High — Comprehensive anti-shadowing against shipped Squad and installed HVE Core agents and skills)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` (`Get-SquadPortableProtectedIdentitySet`, lines `342`–`460`, and `Assert-SquadPortableManifest`, lines `519`–`597`): builds the protected identity set from all shipped `squad-src/.github/agents/**`, `squad-src/.github/skills/**`, and `Get-HveCoreInstalledAssetMap` (`SquadAgentDiscovery.ps1`), covering display names, frontmatter `name:` attributes, file stems (`AgentIdentities`, `SkillIdentities`), and `ProtectedRelativePaths`. Rejects any bundled `.github/agents/**`, `.agents/agents/**`, `.github/skills/**`, or `.agents/skills/**` inventory path, `Primary` agent, `Role`, or connector `Added Role` that shadows a shipped Squad or HVE Core identity.
    * **Regression test**: `PortableSquadBundle.Tests.ps1` — `enforces shipped Squad/HVE anti-shadowing and inventory count limits`.
* **`RV-005` (High — Excluded connector filtering on export and fail-closed runtime block for pending `#298` `connectionBindingRefs`)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1` (lines `357`–`418`): filters `roster[].bindingRows` to the selected `$exportedConnectorIds` set, removes additive `Squad Connector` rows from `teamRows` for excluded bindings, and strips orphaned route references from `routeRows`.
    * `squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1` (`Resolve-ConnectorProjectRootLocal` and `Get-BindingPendingConnectionRefsLocal`, lines `571`–`624`, and `Resolve-SquadConnectorExecution`, lines `556`–`565`, `776`–`808`, `866`–`930`): resolves `$projectRoot` from `TeamPath` and inspects `connectors/<id>.ownership.json` for `connectionBindingRefs`; any connector execution path (`connector` or `both`, including additive roles where `$originalRow` is `$null`) fails closed with `Status = 'error'` and `Reason = 'pending-connection-binding-298'`.
    * **Regression test**: `PortableSquadBundle.Tests.ps1` — `removes excluded connector bindings and additive connector rows during export and blocks pending #298 refs at dispatch`.
* **`RV-006` (Medium — Contract limit/path/migration alignment across `SquadPortability.psm1`, `SquadBuilder.Common.ps1`, `Import-SquadBundle.ps1`, `Invoke-SquadDoctor.ps1`, and docs)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`: aligned `Assert-SquadPortableManifest` entry-count error message (`exceeds 512`), validated `connectionBindingRefs` slug syntax (`^[a-z0-9][a-z0-9-]{0,62}$`), and aligned `portable-bundle-contract.md` and `docs/{,fr/}maintaining.html` with the enforced runtime limits (`1 MiB` manifest, `5 MiB` per file, `50 MiB` cumulative uncompressed, `25 MiB` archive, `512` entries, `25x` ratio, `240` path length, `16` path depth).
    * `squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1` (`Get-SquadConnectorOwnershipContent`, lines `195`–`206`): emits repo-relative `files` (`connectors/<id>.json`, `scripts/Invoke-SquadConnectorFileDrop.ps1`, `docs/connectors/<id>-runbook.md`, `.connector-drops/<id>/examples/...`) and `connectionBindingRefs = @()` in `connectors/<id>.ownership.json`.
    * `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1` (lines `256`–`281`), `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (`ConvertTo-PortableStagedFileByteArray`, lines `111`–`128`), and `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1` (`Invoke-DoctorTemplateMigration`, lines `226`–`282`): added allowlisted `connector-manifest-1.0-to-1.1` migration preview (`-PreviewMigration`) and repair (`-Repair template-migration -Confirmed`) plus staging conversion during import.
    * **Regression test**: `PortableSquadBundle.Tests.ps1` — `previews and applies allowlisted 1.0 connector schema migrations through Doctor and Import`.
* **`RV-007` (Medium — Preserve pack-resource state and decision records on import without auto-approving installs)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` (`Write-PortablePackProjectionAndDecision`, lines `127`–`189`, called for both staged `single`/`federation` imports at line `983` and `member` imports at line `808`): writes `Packs: <packs>` to `team.md`, validates all pack resources as `'declined'` via `Get-SquadPackResourceInventory` and `Assert-SquadPackResourceDecisions`, persists `packResources` in `state.json`, and writes `* Pack resources: ...` and `### Pack Configuration — <pack>` sections into `decisions.md` without invoking `Install-SquadPackResources.ps1`.
    * **Regression test**: `PortableSquadLifecycle.Tests.ps1` — `imports a squad with bundled repo-owned custom agents, skills, and packs while preserving pack accounting`.
* **`RV-008` (Medium — Squad reference docs, bilingual HTML docs, and PSScriptAnalyzer hygiene)**:
  * **Disposition**: **Fixed**.
  * **Evidence**:
    * Updated `squad-src/.github/skills/squad/references/doctor.md`, `00-index.md`, `coordinator-init.md`, `federation-init.md`, `builder-workflows.md`, `connector-contract.md`, and `portable-bundle-contract.md`.
    * Updated `docs/maintaining.html`, `docs/fr/maintaining.html`, `docs/getting-started.html`, and `docs/fr/getting-started.html`.
    * Renamed `New-Portable*` test helpers in `tests/tier0/PortableSquadBundle.Tests.ps1` and `tests/tier1/PortableSquadLifecycle.Tests.ps1` to `Initialize-Test*` / `Build-Test*` and resolved all PSScriptAnalyzer warnings across all portability and Doctor scripts (`0 Error` and `0 Warning` findings).

## Validation commands and results

| Command | Scope | Result | Summary |
| --- | --- | --- | --- |
| `Invoke-Pester ./tests/tier0/PortableSquadBundle.Tests.ps1` | Tier 0 portable bundle contract & regression suite | **PASS** | `11 Passed, 0 Failed` |
| `Invoke-Pester ./tests/tier1/PortableSquadLifecycle.Tests.ps1` | Tier 1 `PORT` portable federation/member lifecycle & regression suite | **PASS** | `5 Passed, 0 Failed` |
| `Invoke-Pester ./tests/tier0/Packaging.Tests.ps1, ./tests/tier0/HotFileBudget.Tests.ps1` | Tier 0 packaging parity, Scribe cold budget, and hot-file budget gates | **PASS** | `231 Passed, 0 Failed, 4 Skipped` |
| `Invoke-ScriptAnalyzer -Settings ./PSScriptAnalyzerSettings.psd1` (portability, Doctor, and test files) | PowerShell lint & security rules gate | **PASS** | `0 Error` and `0 Warning` findings across all 9 portability, Doctor, and test files (`0 Error` across all squad scripts) |
| `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1` | SPDX / copyright header gate | **PASS** | Exit code `0` |
| `npm run docs:test` | Bilingual documentation unit tests (`docs/*.html`, `docs/fr/*.html`) | **PASS** | `195 Passed, 0 Failed` |
| `git --no-pager diff --check` | Whitespace and conflict marker check | **PASS** | Exit code `0` (clean) |

## Open risks

Cryptographic publisher signing (`provenance.signed`) and live provider connection binding activation remain reserved for a future signed-bundle contract and `#298` respectively. Unsupported bundle formats or schema migrations fail closed rather than attempting ad-hoc repair.
