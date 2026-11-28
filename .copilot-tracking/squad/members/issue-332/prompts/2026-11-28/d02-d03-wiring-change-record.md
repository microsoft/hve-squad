<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# D02 & D03 Change Record: `cloud-native` Hot Instructions, Catalog Tables, Entrypoints, and Specialist Charters (`P02-T01`, `P02-T02`, `P02-T03`)

* **Task ID:** `issue-332` (`microsoft/hve-squad#332`)
* **Deliverables:** `D02` (`P02-T01`, `P02-T02`) and `D03` (`P02-T03`)
* **Producer:** `Squad Prompt Engineer` (`hve-builder` skill: `create`, `improve`, `refactor`, `review`, `validate`)
* **Date:** `2026-11-28`
* **Authority:** User-approved plan (`.copilot-tracking/squad/members/issue-332/plans/cloud-native-apps-plan.md`, `D1`–`D5` Option A) and `Go-With-Conditions` Council Verdict (`.copilot-tracking/squad/members/issue-332/decisions.md#council-verdict-2026-11-28t11525719803960000-cloud-native-apps-plan`)

## Files Edited and Before/After Byte Measurements

All contract byte figures below are LF-normalized UTF-8 contract bytes measured with `Get-SquadContractByteCount` (`tests/tier0/SquadPackage.psm1`); raw LF UTF-8 bytes include the leading legal header.

### D02 — Hot Instructions, CLI Prompt, Coordinator Init, Profiles/Packs Mirror & External Cast Catalog (`P02-T01`, `P02-T02`)

| File | Contract Before (B) | Contract After (B) | Contract Delta (B) | Budget Limit (B) | Headroom Remaining (B) | Raw LF UTF-8 Before -> After (B) |
|---|---:|---:|---:|---:|---:|---|
| `squad-src/.github/instructions/squad/squad-roster.instructions.md` | 62,882 | 62,907 | +25 | 63,063 | 156 | 62,960 -> 62,985 (+25) |
| `squad-src/.github/instructions/squad/squad-routing.instructions.md` | 29,979 | 30,105 | +126 | 30,149 | 44 | 30,057 -> 30,183 (+126) |
| `squad-src/.github/instructions/squad/squad-federation.instructions.md` | 41,633 | 41,638 | +5 | 41,674 | 36 | 41,711 -> 41,716 (+5) |
| `squad-src/.github/prompts/squad/squad.prompt.md` | 7,257 | 7,252 | -5 | 7,288 (strict no-SHA) / 7,512 | 36 (strict) | 7,335 -> 7,330 (-5) |
| `squad-src/.github/skills/squad/references/coordinator-init.md` | 7,614 | 7,846 | +232 | 8,192 (`COORD-09`) | 346 | 7,692 -> 7,924 (+232) |
| `squad-src/.github/skills/squad/references/profiles-and-packs.md` | 32,776 | 36,178 | +3,402 | cold reference | n/a | 32,854 -> 36,256 (+3,402) |
| `squad-src/.github/skills/squad/references/roster-catalog.md` | 248,092 | 255,218 | +7,126 | cold reference | n/a | 248,170 -> 255,296 (+7,126) |

* **Off-limits cold/runtime files verified untouched (`0 B` delta):**
  * `squad-src/.github/skills/squad/references/00-index.md` (`6,242 B`, `0 B` delta) and Scribe `D7-5` cold core (`82,241 / 82,243 B`, `0 B` delta)
  * `squad-src/.github/skills/squad/references/coordinator-runtime.md` (`8,185 / 8,192 B`, `0 B` delta)
  * `squad-src/.github/skills/squad/references/federation-runtime.md` (`8,185 / 8,192 B`, `0 B` delta)
  * `squad-src/.github/skills/squad/SKILL.md` (`7,205 / 7,206 B`, `0 B` delta)
  * `tests/tier0/baselines/*` (`git diff -- tests/tier0/baselines/` is empty)

### D03 — Specialist Charters (`P02-T03`, Hard Cap `<= 500` Characters Added Per Charter, `PKG-04 <= 30,000` Body Chars)

| Charter File | Contract Before (B) | Contract After (B) | Contract Delta (B) | Added Pointer Length (chars) | Post-Edit Body Chars (`PKG-04 <= 30,000`) |
|---|---:|---:|---:|---:|---:|
| `squad-src/.github/agents/squad/squad-azure-architect.agent.md` | 14,803 | 15,284 | +481 | 480 | 15,178 |
| `squad-src/.github/agents/squad/squad-modernization-planner.agent.md` | 13,491 | 13,971 | +480 | 479 | 13,848 |
| `squad-src/.github/agents/squad/squad-implementor.agent.md` | 12,620 | 13,113 | +493 | 491 | 12,999 |
| `squad-src/.github/agents/squad/squad-iac-author.agent.md` | 7,592 | 8,091 | +499 | 498 | 7,965 |
| `squad-src/.github/agents/squad/squad-deployer.agent.md` | 12,015 | 12,512 | +497 | 496 | 12,431 |
| `squad-src/.github/agents/squad/squad-azure-diagnose.agent.md` | 16,946 | 17,419 | +473 | 472 | 17,223 |
| `squad-src/.github/agents/squad/squad-asbuilt-author.agent.md` | 10,180 | 10,673 | +493 | 492 | 10,527 |
| `squad-src/.github/agents/squad/squad-vulnerability-manager.agent.md` | 8,197 | 8,696 | +499 | 498 | 8,559 |
| `squad-src/.github/agents/squad/squad-cost-manager.agent.md` | 18,633 | 19,126 | +493 | 491 | 19,035 |

## Summary of Changes and Governing Standards

1. **Hot instructions & entrypoints (`P02-T01` — `FR-001`, `FR-011`, `FR-013`, `NFR-001`, `NFR-002`):**
   * `squad-roster.instructions.md`: Added the canonical `cloud-native` row (`architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager`; `cloud-native-blueprint.md; cloud-native-platform-options.md`; `App Service/ACA, APIM/messaging, polyglot modernization, or GitHub IDP`; `Opt-in. No new role`) under `#### Registered Packs` and compacted two non-normative paragraphs at the bottom of `#### Deferred Reviewer-Class Agents` (`-267 B`) while preserving all headings and all `prefill-baseline.json` normative sentences.
   * `squad-routing.instructions.md`: Updated the role-reuse bullet under `### Rows That Need a Word of Explanation` to include `cloud-native` and explicitly state that it activates `cloud-native` cold guidance only while `cloud-native` is active (`zero registered skills in v1`), without claiming registered `cloud-native` skills exist.
   * `squad-federation.instructions.md`: Added `cloud-native` to `Registered packs are ...` under `## When a Pack Is the Answer Instead` with a `-11 B` non-normative trim on the preceding sentence (avoiding `councils that never met`).
   * `squad.prompt.md`: Added `|cloud-native` to frontmatter `argument-hint` and `, \`cloud-native\`` to `* ${input:pack}:`, trimming `34 B` of non-normative wording in `* ${input:tier}:` and `* ${input:owner}:` so net contract change is `-5 B`.
   * `coordinator-init.md`: Added the `cloud-native` domain offer (`App Service/Container Apps selection, APIM/Service Bus/Event Grid/Event Hubs/Logic Apps integration, Java/Node/Python containerization/modernization, or GitHub platform-engineering golden paths and ADE migration`) to `## Propose and Capture`.
2. **Catalog tables & External Cast Blocklist (`P02-T02` — `FR-001`–`FR-004`, `FR-011`, `NFR-004`):**
   * `profiles-and-packs.md`: Updated `last_updated: "2026-11-28"`, added the mirrored `cloud-native` row in `## Registered Packs` linking `[cloud-native-blueprint.md](cloud-native-blueprint.md)` and `[cloud-native-platform-options.md](cloud-native-platform-options.md)`, updated `Seeded Selection Cues`, added the `For \`cloud-native\`, read [cloud-native-platform-options.md]...` preflight paragraph under `### Pack Resource Preflight` (with zero dummy rows in the `Pack Resource Preflight` table), and added the `cloud-native` row to `### Pack Discovery`.
   * `roster-catalog.md`: Updated `last_updated: "2026-11-28"`, updated the `azure-architect` row in `## Cast Catalog` to cite `cloud-native-blueprint.md` and `cloud-native-platform-options.md` when `cloud-native` is active, added the five new rejection rows to `#### External Cast Blocklist` with `Recorded On: 2026-11-28` and verified 40-char SHAs (`assessment`, `create-modernization-plan`, `modernize-java` at `a9c9469d86e9dc078018e8fb391abc7744088078` and `b02350dad12888d3064c07c58fd1cc407e0c7b6f`; `python-appservice-deploy` and `azure-messaging` at `7847020998043c6231929b364c35393b7cdab270`; `azure-logic-apps-standard-cli` and `java-upgrade`, `spring-boot-4-migration`, `javascript-typescript-jest`, `python-pypi-package-builder` at `93fc8b9ee3ef56b9b5e7261e6ce92d314cb2c1cf`), added `docker-build-strategies` (`docker/skills@19943770ff36bcc38582d7df221e9c3679072705`) under `#### Deferred official candidates`, kept `azure-compute` off the blocklist (`PackRegistry.Tests.ps1:1577-1580`), updated `#### Azure Cloud and Cost verification` so `python-appservice-deploy` and `azure-messaging` are no longer described as unblocked, and added `#### Cloud Native Apps verification`.
3. **Specialist charters (`P02-T03` — `FR-005`–`FR-010`, `NFR-002`, `NFR-003`):**
   * Added compact (`472`–`498` chars, `<= 500` chars hard cap) `cloud-native` pointers to `squad-azure-architect`, `squad-modernization-planner`, `squad-implementor`, `squad-iac-author`, `squad-deployer`, `squad-azure-diagnose`, `squad-asbuilt-author`, `squad-vulnerability-manager`, and `squad-cost-manager`, referencing `references/cloud-native-blueprint.md` and `references/cloud-native-platform-options.md` (`PKG-03`), noting zero registered `cloud-native` skills, and enforcing each role's read-only, verbatim-scaffold, OpenVEX fail-closed, FinOps non-duplication, and Impactful-Action Gate boundaries.

## Verification Results

* `Remove-Item Env:\TIER0_BASE_SHA -ErrorAction SilentlyContinue; Invoke-Pester -Container (New-PesterContainer -Path './tests/tier0/HotFileBudget.Tests.ps1' -Data @{ SourceRoot = (Get-Location).Path }) -Output Detailed` -> **38 / 38 Passed** (`0` Failed).
* `Remove-Item Env:\TIER0_BASE_SHA -ErrorAction SilentlyContinue; Invoke-Pester -Container (New-PesterContainer -Path './tests/tier0/Performance.Tests.ps1' -Data @{ SourceRoot = (Get-Location).Path }) -Output Detailed` -> **47 / 47 Passed** (`0` Failed; 100% of `prefill-baseline.json` normative sentences and headings preserved; `C7` byte-budget gates pass).
* `SquadPackage.Tests.ps1` (`*PKG-03*`, `*PKG-04*`, `*PKG-05*`, `*PKG-06*`, `*PKG-07*`, `*PKG-08*`, `*PKG-09*`, `*RQ-*` against overlaid `squad-src/.github` + `squad-src/.github/skills`): **431 / 433 Passed** (all `cloud-native-blueprint.md` and `cloud-native-platform-options.md` `PKG-03` reference claims, all `PKG-04 <= 30,000` body-char checks, all `PKG-08` sibling-relative reference links, and all `RQ-01..15` checks pass; the only 2 failures in the local junction overlay are `requirements-catalog.md` and `vex-status-logic.md` which live in the external `hve-core` APM dependency installed only during full APM package install).
* `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1` -> **PASS** (`Eligible=431 Headed=431 Excluded=190`).
* `Get-SquadInitContext.ps1 -RepoRoot . -Profile azure -Pack @('cloud-native')` -> **PASS** (`cloud-native` resolves with all 10 roles `architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager` and `packResources count: 0`).
* Regex hygiene checks (`D7-2` bare `.github/instructions/squad/` directory strings: `0` hits; static price regex across all 9 charters + catalog files: `0` hits; truncated 38-char SHA `407e0b6f`: `0` hits; verified 40-char `b02350dad12888d3064c07c58fd1cc407e0c7b6f`: `3` hits across `roster-catalog.md` and `cloud-native-platform-options.md`; `git diff -- tests/tier0/baselines/`: `0` lines).

## Contract Notes for Downstream Deliverables (`D04`–`D06`)

* **Canonical pack slug & role set (`D04` `Build-SquadPlugin.ps1` & Studio `catalog.mjs`, `D05` EN/FR `docs/usage.html`, `D06` `PackRegistry.Tests.ps1`):**
  * Pack slug: `cloud-native`
  * `Adds (roles)` (exact order in `squad-roster.instructions.md` and `profiles-and-packs.md`): `architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager` (sorted: `architect,asbuilt-author,azure-architect,azure-diagnose,deployer,iac-author,modernizer,security,supply-chain,vuln-manager`)
  * `Guidance`: `cloud-native-blueprint.md; cloud-native-platform-options.md`
  * `Choose when the project is…` in `squad-roster.instructions.md`: `App Service/ACA, APIM/messaging, polyglot modernization, or GitHub IDP`
  * `Arrival` in `squad-roster.instructions.md`: `Opt-in. No new role`
  * Registered pack skills: `0` (`hasPreview: false`, `skills: []`, no row in `Registered Pack Skills` or `Pack Resource Preflight` table; `azure-aigateway` remains mapped exclusively to `ai-infra,foundry`)
* **Expected cross-deliverable gates until `D04`–`D06` complete:**
  * `Build-SquadPlugin.Tests.ps1` requires `D04` (`scripts/Build-SquadPlugin.ps1` updated with `cloud-native`).
  * `PackRegistry.Tests.ps1` requires `D05` (`<td...><code>cloud-native</code></td>` and `#cloud-native-setup` in `docs/usage.html` and `docs/fr/usage.html`) and `D06` (`cloud-native` test cases).
  * `Packaging.Tests.ps1` `D7-1` / `CI-06` / `CI-07` requires `D04` (`Build-SquadPlugin.ps1`) and `D06` (`*.workflow.yml` count `5 -> 6` in `CI-06` and `CI-07`, plus `cloud-native-blueprint.md` and `cloud-native-platform-options.md` in `D7-1`).
