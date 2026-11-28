<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
<!-- markdownlint-disable-file -->
# RPI Changes: Cloud Native Apps Pack and Blueprint (`issue-332` — `D04` / `P03`)

## Metadata

* Task ID: `issue-332` (`microsoft/hve-squad#332`)
* Related plan: [.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md](../../plans/cloud-native-apps-plan.md)
* Implementation date: `2026-11-28`

## Execution Status

* Status: Complete (for declared scope `P03` / `D04`)
* Declared invocation scope: `P03` (`P03-T01`, `P03-T02` — deliverable `D04`)
* Completed scope markers: `P03`, `P03-T01`, `P03-T02` (alongside previously landed `P01-T01`, `P01-T02`, `P01-T03`, `P02-T01`, `P02-T02`, and `P02-T03`)
* All remaining active-plan markers: `P04` (`P04-T01` — `D05`; `P04-T02`, `P04-T03` — `D06`), `P05` (`P05-T01` — `D07`)
* Status basis: All `P03-T01` and `P03-T02` requirements and binding `Go-With-Conditions` Council conditions (`C1`, `C2`, `C3`, `Security-1`, `Challenger-1`, `Challenger-2`, `Challenger-3`) hold, all four `D04` repository files are updated/created within the strict `D04` write set, and plugin build, `Build-SquadPlugin.Tests.ps1`, `PSScriptAnalyzer`, `Test-SourceHeaders.ps1`, `HotFileBudget.Tests.ps1`, Squad Studio `studio.test.mjs`, `docs-release.mjs` fragment parsing, and zero-resource coordinator runtime checks pass.

## Execution Summary

Completed deliverable `D04` (`P03-T01`, `P03-T02`) for `microsoft/hve-squad#332`:
* Added `cloud-native` to the generated `squad-run` invocation skill's `**pack** (optional)` enumeration in [scripts/Build-SquadPlugin.ps1](../../../../../../scripts/Build-SquadPlugin.ps1) and verified that `Build-SquadPlugin.ps1` copies [squad-src/.github/skills/squad/references/cloud-native-blueprint.md](../../../../../../squad-src/.github/skills/squad/references/cloud-native-blueprint.md) and [squad-src/.github/skills/squad/references/cloud-native-platform-options.md](../../../../../../squad-src/.github/skills/squad/references/cloud-native-platform-options.md) into `skills/squad/references/`, while [squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml](../../../../../../squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml) ships through the directory-mapped `azure-scaffold` skill in [apm.yml](../../../../../../apm.yml) and [tests/lib/SquadInstall.psm1](../../../../../../tests/lib/SquadInstall.psm1) (`P03-T01`).
* Verified zero-resource runtime compatibility in [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1), and [squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1](../../../../../../squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1) (`Get-SquadPackResourceInventory` returns `@()`, `Assert-SquadPackResourceDecisions` returns `[ordered]@{}`, `Install-SquadPackResources.ps1 -Pack @('cloud-native') -Confirmed` returns `status = 'PASS'`, `resources = @()`, `restartRequired = $false`) without production coordinator script changes (`P03-T01`).
* Added the opt-in `cloud-native` card (`hasPreview: false`, `previewNote: ''`, zero static prices or SKUs) to exported `PACK_CARDS` in [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs) and listed `cloud-native` in [squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md) (`P03-T02`).
* Created [.changes/unreleased/20261128-cloud-native-pack.md](../../../../../../.changes/unreleased/20261128-cloud-native-pack.md) with release marker ID `20261128-cloud-native-pack`, documenting the opt-in `cloud-native` pack and recording the External Cast Blocklist additions with the corrected 40-character SHA `microsoft/modernize-java@b02350dad12888d3064c07c58fd1cc407e0c7b6f` (`P03-T02`).

## Completed Work

### Align Generated `squad-run` Pack Enumeration and Verify Plugin & Zero-Resource Runtime Compatibility

* Related phase or task: `P03-T01`
* Files:
  * [scripts/Build-SquadPlugin.ps1](../../../../../../scripts/Build-SquadPlugin.ps1)
* Behavior or functionality changed: Updated the generated `squad-run` invocation skill template (`skills/squad/invocations/squad-run/SKILL.md` in built plugins) so its `**pack** (optional)` parameter list includes `` `cloud-native` `` alongside the ten existing packs (`power-platform`, `m365-copilot`, `aws`, `foundry`, `fabric`, `dotnet`, `aks`, `azure-functions`, `azure-cloud`, `ai-infra`), matching the canonical `Registered Packs` table in [squad-src/.github/instructions/squad/squad-roster.instructions.md](../../../../../../squad-src/.github/instructions/squad/squad-roster.instructions.md). Verified that `Build-SquadPlugin.ps1` ports all 15 instruction rule files, copies both new cold references (`cloud-native-blueprint.md` and `cloud-native-platform-options.md`) into `skills/squad/references/`, passes `Assert-PluginTreeConformance`, and leaves `azure-scaffold` (`reusable-cloud-native-cicd.workflow.yml`) packaged via its separate APM skill directory mapping in [apm.yml](../../../../../../apm.yml) and [tests/lib/SquadInstall.psm1](../../../../../../tests/lib/SquadInstall.psm1) with zero changes to `apm.yml`. Confirmed `Get-SquadInitContext.ps1`, `SquadCoordinator.psm1`, and `Install-SquadPackResources.ps1` handle `cloud-native` natively as a zero-skill pack (`inventoryCount = 0`, `decisionsCount = 0`, `status = 'PASS'`, `restartRequired = $false`).
* Validation: Passed (`Build-SquadPlugin.ps1` to disposable scratch directory outside repo: exit `0`, both cold reference files present, `squad-run` contains `` `cloud-native` ``; [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1): `71 Passed, 0 Failed, 1 Skipped`, including `offers exactly the registered packs in the generated invocation`; `Invoke-ScriptAnalyzer -Path ./scripts/Build-SquadPlugin.ps1 -Settings ./PSScriptAnalyzerSettings.psd1`: `0 Errors`; [tests/tier0/HotFileBudget.Tests.ps1](../../../../../../tests/tier0/HotFileBudget.Tests.ps1): `38 Passed, 0 Failed`).

### Expose `cloud-native` in HVE Squad Studio (`PACK_CARDS`, `README.md`) and Add Unreleased Release Fragment

* Related phase or task: `P03-T02`
* Files:
  * [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs)
  * [squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md)
  * [.changes/unreleased/20261128-cloud-native-pack.md](../../../../../../.changes/unreleased/20261128-cloud-native-pack.md)
* Behavior or functionality changed: Added the `cloud-native` card (`id: 'cloud-native'`, `title: 'Cloud Native Apps & APIs (ACA, App Service & Integration)'`, `plainWhy: 'Adds Container Apps, App Service, API Management, Service Bus/Event Grid/Event Hubs/Logic Apps, Java/Node/Python modernization, and GitHub Actions platform engineering specialists.'`, `hasPreview: false`, `previewNote: ''`, `keywords: /\b(container\s+apps?|app\s+service|api\s+management|apim\b|service\s+bus|event\s+grid|event\s+hubs?|logic\s+apps?|keda\b|dapr\b|spring\s+boot|cloud[- ]native)\b/i`) to exported `PACK_CARDS` in [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs) so `detectSuggestedPacks`, `composeStudioLaunch`, `store.mjs`, `state-reader.mjs`, and `server.mjs` recognize and suggest `cloud-native` without selecting it by default, and listed `cloud-native` in the Specialist Add-Ons overview in [squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md). Created [.changes/unreleased/20261128-cloud-native-pack.md](../../../../../../.changes/unreleased/20261128-cloud-native-pack.md) (`bump: patch`, `type: Added`, release marker ID `20261128-cloud-native-pack`) with exact verified 40-character SHA attributions (`microsoft/github-copilot-modernization@a9c9469d86e9dc078018e8fb391abc7744088078`, `microsoft/modernize-java@b02350dad12888d3064c07c58fd1cc407e0c7b6f`, `microsoft/azure-skills@7847020998043c6231929b364c35393b7cdab270`, `github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`, and deferred `docker/skills@19943770ff36bcc38582d7df221e9c3679072705`) matching [squad-src/.github/skills/squad/references/roster-catalog.md](../../../../../../squad-src/.github/skills/squad/references/roster-catalog.md) and [squad-src/.github/skills/squad/references/cloud-native-platform-options.md](../../../../../../squad-src/.github/skills/squad/references/cloud-native-platform-options.md) verbatim.
* Validation: Passed (`node --test tests/tier0/squad-studio/studio.test.mjs`: `7 Passed, 0 Failed`; Node module probe for `PACK_CARDS`, `detectSuggestedPacks`, `composeStudioLaunch`, and `resolveReleaseInfo` in [scripts/docs-release.mjs](../../../../../../scripts/docs-release.mjs): `PASS`; `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1`: `Eligible=431 Headed=431 Excluded=190`, exit `0`).

## Repository-Wide Pack Enumeration Audit (`cloud-native` Touch Sites)

| Category | File / Surface | Disposition | Owner / Deliverable |
|---|---|---|---|
| **Plugin Builder Script** | [scripts/Build-SquadPlugin.ps1](../../../../../../scripts/Build-SquadPlugin.ps1) (`squad-run` skill `**pack** (optional)` bullet) | **Updated in `D04`** — added `` `cloud-native` `` so generated `squad-run` matches `squad-roster.instructions.md` | `developer` (`D04` / `P03-T01`) |
| **Squad Studio Catalog & Docs** | [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs) (`PACK_CARDS`) & [squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md) | **Updated in `D04`** — added `cloud-native` (`hasPreview: false`, `previewNote: ''`) to `PACK_CARDS` and `README.md` | `developer` (`D04` / `P03-T02`) |
| **Squad Studio Consumers** | `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/{server,store,state-reader}.mjs` | **No edit needed (table-driven)** — dynamically read `PACK_CARDS` from `lib/catalog.mjs` | Verified in `D04` |
| **Unreleased Release Fragment** | [.changes/unreleased/20261128-cloud-native-pack.md](../../../../../../.changes/unreleased/20261128-cloud-native-pack.md) | **Created in `D04`** — provides release marker ID `20261128-cloud-native-pack` for `docs/usage.html` and `docs/fr/usage.html` | `developer` (`D04` / `P03-T02`) |
| **Coordinator & Runtime Scripts** | `squad-src/.github/skills/squad/scripts/{SquadCoordinator.psm1,Get-SquadInitContext.ps1,Install-SquadPackResources.ps1,Get-SquadRosterExpansionPlan.ps1,Expand-SquadRoster.ps1}` | **No edit needed (table-driven)** — parse `squad-roster.instructions.md`, `profiles-and-packs.md`, and `roster-catalog.md` dynamically and return `@()` inventory for zero-skill packs | Verified in `D04` (`P03-T01`) |
| **APM Manifest & Install Overlay** | [apm.yml](../../../../../../apm.yml), [tests/lib/SquadInstall.psm1](../../../../../../tests/lib/SquadInstall.psm1) | **No edit needed** — `squad-src/.github/skills/azure-scaffold` is mapped at directory level (`apm.yml:274`, `SquadInstall.psm1:64`), so `reusable-cloud-native-cicd.workflow.yml` ships automatically | Verified in `D04` (`P03-T01`) |
| **Cold References & Scaffold Template** | [squad-src/.github/skills/squad/references/cloud-native-blueprint.md](../../../../../../squad-src/.github/skills/squad/references/cloud-native-blueprint.md), [squad-src/.github/skills/squad/references/cloud-native-platform-options.md](../../../../../../squad-src/.github/skills/squad/references/cloud-native-platform-options.md), [squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml](../../../../../../squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml), [squad-src/.github/skills/azure-scaffold/SKILL.md](../../../../../../squad-src/.github/skills/azure-scaffold/SKILL.md) | **Completed in `D01`** (`P01-T01`–`P01-T03`) | `prompt-engineer` (`D01`) |
| **Hot Instructions, Prompt, Init & Catalog Tables** | `squad-src/.github/instructions/squad/squad-{roster,routing,federation}.instructions.md`, [squad-src/.github/prompts/squad/squad.prompt.md](../../../../../../squad-src/.github/prompts/squad/squad.prompt.md), `squad-src/.github/skills/squad/references/{coordinator-init,profiles-and-packs,roster-catalog}.md` | **Completed in `D02`** (`P02-T01`, `P02-T02`) | `prompt-engineer` (`D02`) |
| **Specialist Agent Charters (9 files)** | `squad-src/.github/agents/squad/squad-{azure-architect,modernization-planner,implementor,iac-author,deployer,azure-diagnose,asbuilt-author,vulnerability-manager,cost-manager}.agent.md` | **Completed in `D03`** (`P02-T03`) | `prompt-engineer` (`D03`) |
| **Bilingual Usage Docs** | [docs/usage.html](../../../../../../docs/usage.html), [docs/fr/usage.html](../../../../../../docs/fr/usage.html) | **Out of scope for `D04` (assigned to `D05`)** | `technical-writer` (`D05` / `P04-T01`) |
| **Behavior Contract & Tier 0 / Tier 1 Suites** | [tests/squad-behavior-contract.md](../../../../../../tests/squad-behavior-contract.md), `tests/tier0/{PackRegistry,CoordinatorRuntime,ExpandSquadRoster,InitializeSquadFederation,WatchMode,Packaging}.Tests.ps1`, [tests/tier0/squad-studio/studio.test.mjs](../../../../../../tests/tier0/squad-studio/studio.test.mjs), [tests/tier1/Invoke-Tier1LiveRun.ps1](../../../../../../tests/tier1/Invoke-Tier1LiveRun.ps1) | **Out of scope for `D04` (assigned to `D06`)** | `developer` (`D06` / `P04-T02`, `P04-T03`) |

## Implementation-Time Plan Updates and Deviations

* **No deviations from approved design; Council conditions applied directly:**
  1. **Council `C1` / `Security-1` / `Challenger-1` (40-char SHA for `microsoft/modernize-java`):** Used the verified 40-character SHA `b02350dad12888d3064c07c58fd1cc407e0c7b6f` (and included the four rejected `github/awesome-copilot@93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf` polyglot skills `java-upgrade`, `spring-boot-4-migration`, `javascript-typescript-jest`, `python-pypi-package-builder` plus deferred `docker/skills@19943770ff36bcc38582d7df221e9c3679072705` `docker-build-strategies`) in [.changes/unreleased/20261128-cloud-native-pack.md](../../../../../../.changes/unreleased/20261128-cloud-native-pack.md) instead of the plan's truncated 38-character string.
  2. **Council `C2` / `C3` / `Challenger-2` / `Challenger-3` (verification paths and cross-deliverable gates):** Executed `node --test tests/tier0/squad-studio/studio.test.mjs` (omitting the nonexistent `squad-src/.../studio.test.mjs` path) and left `Packaging.Tests.ps1` `CI-06`/`CI-07` (`*.workflow.yml` template count `5 -> 6`) and `D7-1` (`cloud-native-blueprint.md`, `cloud-native-platform-options.md` only) to `D06` (`P04-T02`), and `docs/usage.html` + `docs/fr/usage.html` build checks to `D05` (`P04-T01`).

## Business Alignment

* None

## Validation Record

| Check | Scope | Status | Evidence or reason |
|---|---|---|---|
| `pwsh -NoProfile -File ./scripts/Build-SquadPlugin.ps1` (to disposable scratch dir outside repo) | `P03-T01` | Passed | Exit code `0`; `Conform: one self-contained plugin, no MCP registration, valid component paths, and no unauthored files`; `skills/squad/references/cloud-native-blueprint.md` and `skills/squad/references/cloud-native-platform-options.md` present; `skills/squad/invocations/squad-run/SKILL.md` contains `` `cloud-native` ``; scratch dir cleaned up |
| `Invoke-Pester` on [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1) | `P03-T01` | Passed | `71 Passed, 0 Failed, 1 Skipped` in `117.86s` (including `offers exactly the registered packs in the generated invocation` at line 480) |
| `Invoke-ScriptAnalyzer -Path ./scripts/Build-SquadPlugin.ps1 -Settings ./PSScriptAnalyzerSettings.psd1` | `P03-T01` | Passed | `0 Errors` (`4` pre-existing function-level warnings at lines `450`, `465`, `569`, `819`; `0` issues on modified `squad-run` block) |
| Zero-resource coordinator runtime check (`SquadCoordinator.psm1`, `Get-SquadInitContext.ps1`, `Install-SquadPackResources.ps1`) | `P03-T01` | Passed | `Get-SquadPackResourceInventory -Pack @('cloud-native')` returns `0` items; `Assert-SquadPackResourceDecisions` returns `0` keys; `Get-SquadInitContext.ps1 -Profile azure -Pack @('cloud-native')` resolves all 10 roles (`architect,azure-architect,iac-author,modernizer,deployer,azure-diagnose,asbuilt-author,security,supply-chain,vuln-manager`) with `0` pack resources; `Install-SquadPackResources.ps1 -Pack @('cloud-native') -Confirmed` returns `status = 'PASS'`, `resources = @()`, `restartRequired = $false` |
| `node --test tests/tier0/squad-studio/studio.test.mjs` | `P03-T02` | Passed | `7 Passed, 0 Failed` in `300.56ms` |
| Node module check on `lib/catalog.mjs` & `scripts/docs-release.mjs` (`resolveReleaseInfo`) | `P03-T02` | Passed | `PACK_CARDS` includes `cloud-native` (`hasPreview: false`, `previewNote: ''`), `detectSuggestedPacks` matches Cloud Native terms, `composeStudioLaunch` keeps default `packs: []` and accepts `selectedPacks: ['cloud-native']`, and `resolveReleaseInfo` returns `pendingChanges: ['20261128-cloud-native-pack']` |
| `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1` | `P03` | Passed | `Eligible=431 Headed=431 Excluded=190` (exit code `0`) |
| `Invoke-Pester` on [tests/tier0/HotFileBudget.Tests.ps1](../../../../../../tests/tier0/HotFileBudget.Tests.ps1) (without `TIER0_BASE_SHA`) | `P03` | Passed | `38 Passed, 0 Failed` in `2.37s` |

## Contract Notes for Downstream Deliverables (`D05` and `D06`)

* **For `D05` (`P04-T01` — Bilingual EN/FR Docs in `docs/usage.html` and `docs/fr/usage.html`):**
  * Release change marker ID (must match [.changes/unreleased/20261128-cloud-native-pack.md](../../../../../../.changes/unreleased/20261128-cloud-native-pack.md)): `data-release-change="20261128-cloud-native-pack"`
  * Required section heading ID in both `docs/usage.html` and `docs/fr/usage.html`: `<h3 id="cloud-native-setup">` inside `<section data-release-change="20261128-cloud-native-pack">`
  * Required Registered Packs table cell in both `docs/usage.html` and `docs/fr/usage.html`: `<td><code>cloud-native</code></td>` (or with `data-release-change="20261128-cloud-native-pack"` if used on row/cell, matching `check-docs.mjs` parity across EN and FR)
  * Required `Optional inputs` `pack=` bullet update (`docs/usage.html:76` and `docs/fr/usage.html`) and `Worked pairings` table update (`docs/usage.html:2625` and `docs/fr/usage.html`)
  * Seeded `Adds (roles)` order: `architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager`
  * Guidance references: `cloud-native-blueprint.md`, `cloud-native-platform-options.md`
  * Scaffold workflow template name: `reusable-cloud-native-cicd.workflow.yml` (consumer path `.github/workflows/reusable-cloud-native-cicd.yml`; never `secrets: inherit`)
* **For `D06` (`P04-T02`, `P04-T03` — Tier 0 & Tier 1 Tests):**
  * Studio `PACK_CARDS` entry in [squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs](../../../../../../squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs):
    * `id`: `'cloud-native'`
    * `title`: `'Cloud Native Apps & APIs (ACA, App Service & Integration)'`
    * `plainWhy`: `'Adds Container Apps, App Service, API Management, Service Bus/Event Grid/Event Hubs/Logic Apps, Java/Node/Python modernization, and GitHub Actions platform engineering specialists.'`
    * `hasPreview`: `false`
    * `previewNote`: `''`
    * `keywords`: `/\b(container\s+apps?|app\s+service|api\s+management|apim\b|service\s+bus|event\s+grid|event\s+hubs?|logic\s+apps?|keda\b|dapr\b|spring\s+boot|cloud[- ]native)\b/i`
  * `Packaging.Tests.ps1`:
    * `D7-1` (`tests/tier0/Packaging.Tests.ps1:253-262`): add `'cloud-native-blueprint.md'` and `'cloud-native-platform-options.md'` (do **not** add `reusable-cloud-native-cicd.workflow.yml`, which lives under `azure-scaffold`, not `skills/squad/references/`).
    * `CI-06` (`tests/tier0/Packaging.Tests.ps1:993`) and `CI-07` (`tests/tier0/Packaging.Tests.ps1:1205`): update expected shipped `*.workflow.yml` template count under `squad-src/` from `5` to `6`.
  * `PackRegistry.Tests.ps1`:
    * Assert the verified 40-char SHA `b02350dad12888d3064c07c58fd1cc407e0c7b6f` for `microsoft/modernize-java` (alongside `a9c9469d86e9dc078018e8fb391abc7744088078`, `7847020998043c6231929b364c35393b7cdab270`, and `93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`), keep `azure-compute` off the blocklist (`PackRegistry.Tests.ps1:1577-1580`), and include all 9 modified charters (`squad-azure-architect`, `squad-modernization-planner`, `squad-implementor`, `squad-iac-author`, `squad-deployer`, `squad-azure-diagnose`, `squad-asbuilt-author`, `squad-vulnerability-manager`, `squad-cost-manager`) in charter pointer and static-price regex checks.

## Pre-Review Reconciliation

* Plan markers and task-local context: Current for `P03` (`P03-T01`, `P03-T02` complete; plan file kept read-only per `D04` write-set constraint).
* Completed-work entries and handoff prose: Current and reconciled with all four modified/created repository files.
* Validation, blockers, remaining work, and follow-up items: Current; all `D04`-scoped checks passed with zero blockers.
* Review readiness: Ready for `D05` (`P04-T01` bilingual docs) and `D06` (`P04-T02`, `P04-T03` test suite expansion), followed by `D07` (`P05-T01` `Squad Reviewer`).

## Blockers

* None

## Remaining Work

* `P04-T01` (`D05`, owned by `technical-writer`): Update bilingual [docs/usage.html](../../../../../../docs/usage.html) and [docs/fr/usage.html](../../../../../../docs/fr/usage.html) with the `cloud-native` row, `pack=cloud-native` option, Worked pairings, and `<section data-release-change="20261128-cloud-native-pack">` / `<h3 id="cloud-native-setup">`.
* `P04-T02`, `P04-T03` (`D06`, owned by `developer`): Expand [tests/squad-behavior-contract.md](../../../../../../tests/squad-behavior-contract.md), Tier 0 suites (`PackRegistry`, `CoordinatorRuntime`, `ExpandSquadRoster`, `InitializeSquadFederation`, `WatchMode`, `Packaging`, `studio.test.mjs`), and Tier 1 `pack-lifecycle` verification.
* `P05` (`P05-T01`, `D07`, owned by `tester` / `Squad Reviewer`): Execute full validation sequence and write `.copilot-tracking/squad/members/issue-332/reviews/2026-11-28/cloud-native-apps-review.md`.

## Follow-Up Items

* Canonical plan list: [.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md](../../plans/cloud-native-apps-plan.md), `## Follow-Up Items`
* None added by `D04`.

## Return-to-Caller State

* Implementation execution status: Complete for declared scope `P03` (`P03-T01`, `P03-T02` / deliverable `D04`); Partial across full plan (`P04-T01`, `P04-T02`, `P04-T03`, and `P05-T01` remain).
* Declared scope and markers: `P03` (`P03-T01`, `P03-T02` completed); remaining active-plan markers: `P04` (`P04-T01`, `P04-T02`, `P04-T03`), `P05` (`P05-T01`).
* Validation coverage: All 8 `D04` verification checks passed (`Build-SquadPlugin.ps1` scratch build, `Build-SquadPlugin.Tests.ps1` `71/71`, `PSScriptAnalyzer` `0` errors, zero-resource runtime probes, `studio.test.mjs` `7/7`, `docs-release.mjs` `resolveReleaseInfo`, `Test-SourceHeaders.ps1` `431/431`, `HotFileBudget.Tests.ps1` `38/38`).
* Blockers: None.
* Current plan updates: None (plan file kept read-only per `D04` write-set boundary; Council conditions applied directly).
* Business alignment entries: None.
* Planning and critique state: Ready (`Go-With-Conditions` Council verdict + validated human decisions `D1`–`D5` Option A).
* Follow-up items: None.
* Review readiness or no-handoff reason: `D04` (`P03`) is complete; full-plan review (`D07` / `P05-T01`) awaits `D05` (`P04-T01`) and `D06` (`P04-T02`, `P04-T03`).
* Continuation owner: Parent Squad Coordinator (`issue-332`).
