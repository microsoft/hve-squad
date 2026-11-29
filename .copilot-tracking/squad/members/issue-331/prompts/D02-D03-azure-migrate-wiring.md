<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
<!-- markdownlint-disable-file -->
# Change Record: D02 & D03 — `azure-migrate` Hot Instructions, Catalog Tables, Entrypoints, and Specialist Charters (`P02`)

* **Squad Member:** `issue-331` (`microsoft/hve-squad#331`)
* **Stage / Deliverables / Phase:** `IMPLEMENT` / `D02` + `D03` (merged per Council Cost C4) / `P02` (`P02-T01`, `P02-T02`, `P02-T03`)
* **Owner:** `prompt-engineer` (`Squad Prompt Engineer` via `hve-builder` skill, modes: `create,improve,refactor,review,validate`)
* **Date:** `2026-11-28`
* **Authority:** Authoritative plan (`.copilot-tracking/squad/members/issue-331/plans/2026-11-28-issue-331-plan.md`), upstream research (`.copilot-tracking/squad/members/issue-331/research/2026-11-28/issue-331-research.md`), and `Go-With-Conditions` Council Verdict `plan-331-council` (`.copilot-tracking/squad/members/issue-331/decisions.md`)

## 1. Files Changed and Before/After Byte & Character Measurements

All contract byte figures below are LF-normalized UTF-8 contract bytes measured with `Get-SquadContractByteCount` (`tests/tier0/SquadPackage.psm1`); raw LF UTF-8 bytes include the leading legal header.

### D02 — Hot Instructions, CLI Prompt, Coordinator Init, Profiles/Packs Mirror & External Cast Catalog (`P02-T01`, `P02-T02`)

| File | Contract Before (B) | Contract After (B) | Net Delta (B) | Budget Ceiling (B) | Headroom Before (B) | Headroom After (B) | Raw LF UTF-8 Before -> After (B) |
|---|---:|---:|---:|---:|---:|---:|---|
| `squad-src/.github/instructions/squad/squad-roster.instructions.md` | 62,907 | 62,831 | **-76** | 63,063 | 156 | **232** | 62,985 -> 62,909 (-76) |
| `squad-src/.github/instructions/squad/squad-routing.instructions.md` | 30,105 | 30,111 | **+6** | 30,149 | 44 | **38** | 30,183 -> 30,189 (+6) |
| `squad-src/.github/instructions/squad/squad-federation.instructions.md` | 41,638 | 41,636 | **-2** | 41,674 | 36 | **38** | 41,716 -> 41,714 (-2) |
| `squad-src/.github/prompts/squad/squad.prompt.md` | 7,252 | 7,258 | **+6** | 7,288 (strict no-SHA) / 7,508 (PR base) | 36 | **30** (strict) / **250** (PR base) | 7,330 -> 7,336 (+6) |
| `squad-src/.github/skills/squad/references/coordinator-init.md` | 7,846 | 7,960 | **+114** | 8,192 (`COORD-09`) | 346 | **232** | 7,924 -> 8,038 (+114) |
| `squad-src/.github/skills/squad/references/profiles-and-packs.md` | 36,178 | 36,981 | **+803** | <= +950 net growth (Council Cost C4) | 950 (delta cap) | **147** (under +950 cap) | 36,256 -> 37,059 (+803) |
| `squad-src/.github/skills/squad/references/roster-catalog.md` | 255,218 | 261,527 | **+6,309** | Cold reference (uncapped) | n/a | n/a | 255,296 -> 261,605 (+6,309) |

* **Off-limits cold/runtime files verified untouched (`0 B` delta):**
  * `squad-src/.github/skills/squad/references/00-index.md`: `6,242 B -> 6,242 B` (`0 B` delta)
  * Scribe `D7-5` cold core (`squad-scribe.agent.md`, `00-index.md`, `scribe-cold-charter.md`, `scribe-procedure.md`, `entry-schemas.md`, `scribe-payload-template.md`): `82,241 B -> 82,241 B` (`0 B` delta; limit `82,243 B`, `2 B` headroom preserved)
  * `squad-src/.github/agents/squad/squad-sql-migration-advisor.agent.md`: `10,279 B -> 10,279 B` (`0 B` delta; `0` edits)
  * `squad-src/.github/skills/squad/references/seed-templates.md`: `22,358 B -> 22,358 B` (`0 B` delta)
  * `tests/tier0/baselines/*.json`, `apm.yml`, `CHANGELOG.md`: `0` edits (`git diff` empty)

### D03 — Specialist Charters (`P02-T03` + Council Architect Suggested Follow-Up 1, `PKG-04 <= 30,000` Body Chars)

| Charter File | Contract Before (B) | Contract After (B) | Net Delta (B) | Post-Edit Body Chars (`PKG-04 <= 30,000`) | Headroom Under `30,000` Cap (chars) |
|---|---:|---:|---:|---:|---:|
| `squad-src/.github/agents/squad/squad-modernization-planner.agent.md` | 13,971 | 15,178 | +1,207 | 15,048 | 14,952 |
| `squad-src/.github/agents/squad/squad-azure-architect.agent.md` | 15,284 | 16,377 | +1,093 | 16,271 | 13,729 |
| `squad-src/.github/agents/squad/squad-cost-manager.agent.md` | 19,126 | 20,240 | +1,114 | 20,149 | 9,851 |
| `squad-src/.github/agents/squad/squad-iac-author.agent.md` | 8,091 | 8,934 | +843 | 8,808 | 21,192 |
| `squad-src/.github/agents/squad/squad-deployer.agent.md` | 12,512 | 13,203 | +691 | 13,123 | 16,877 |
| `squad-src/.github/agents/squad/squad-asbuilt-author.agent.md` | 10,673 | 11,337 | +664 | 11,191 | 18,809 |
| `squad-src/.github/agents/squad/squad-implementor.agent.md` | 13,113 | 13,687 | +574 | 13,576 | 16,424 |
| `squad-src/.github/agents/squad/squad-sql-migration-advisor.agent.md` *(untouched)* | 10,279 | 10,279 | **0** | 10,141 | 19,859 |

## 2. Summary of Changes and Governing Standards (`hve-builder` Requirements Catalog)

1. **`squad-roster.instructions.md` (`P02-T01` — Instruction-file architecture: concise always-loaded files; Outcome and structure: reference format follows use):**
   * Added the canonical `azure-migrate` row (`modernizer, architect, azure-architect, cost-manager, security, risk-manager, iac-author, deployer, asbuilt-author`; `azure-migrate-blueprint.md; azure-migrate-platform-options.md`; `Legacy VM/DB estate migration, non-SQL DBs, AVS, AVD, or PSA readiness`; `Opt-in. No new role`) under `#### Registered Packs` (`+289 B`).
   * Compacted `365 B` of non-normative illustrative prose in `### Squad Packs` (`**AWS is a pack...**` and `**Worked pairings.**` explanatory paragraphs containing zero `MUST`/`NEVER`/`Never`/`Always`/`must not` tokens and zero headings), achieving a net reduction of **`-76 B`** (`232 B` headroom remaining).
2. **`squad-routing.instructions.md` (`P02-T01` — Instruction-file architecture: deliberate precedence, no contradictions):**
   * Added `` `azure-migrate` `` to the role-reuse bullet under `### Rows That Need a Word of Explanation` and tightened `12 B` of non-normative wording in the same line while preserving `only while that pack is active`, `cloud-native`, `zero registered skills in v1`, and `preview skills need explicit approval` (`+6 B` net delta, `38 B` headroom remaining).
3. **`squad-federation.instructions.md` (`P02-T01` — Context and memory: smallest sufficient context):**
   * Added `, \`azure-migrate\`` to `Registered packs are ...` under `## When a Pack Is the Answer Instead` (`+17 B`) and trimmed `19 B` of non-normative wording in the first bullet (`exactly as on any other roster` -> `as on any roster`, `for no additional reach` -> `for no extra reach`), achieving a net reduction of **`-2 B`** (`38 B` headroom remaining).
4. **`squad.prompt.md` (`P02-T01` — Tool schemas and structured outputs: make invalid states unrepresentable):**
   * Added `|azure-migrate` to frontmatter `argument-hint` (`+14 B`) and `, \`azure-migrate\`` to `* ${input:pack}:` (`+17 B`), trimming `25 B` of non-normative parenthetical prose in `* ${input:discovery}:` and `* ${input:owner}:` (`+6 B` net delta, `30 B` strict headroom remaining).
5. **`coordinator-init.md` (`P02-T01` — Agents and subagents: descriptions drive routing):**
   * Added `, and \`azure-migrate\` for legacy VM/database estate migration, non-SQL databases, AVS, AVD, or PSA migration readiness` to the `Offer packs when their domain fits` sentence (`+114 B` net delta, `232 B` headroom remaining below `8,192 B`).
6. **`profiles-and-packs.md` (`P02-T02` + Council Cost C4 — Instruction-file architecture: reference, do not copy):**
   * Added the mirrored `azure-migrate` row in `## Registered Packs` linking `[azure-migrate-blueprint.md](azure-migrate-blueprint.md)` and `[azure-migrate-platform-options.md](azure-migrate-platform-options.md)`, added the `azure-migrate` sentence in `Seeded Selection Cues`, added the `For \`azure-migrate\`, read [azure-migrate-platform-options.md]...` preflight paragraph under `### Pack Resource Preflight` (with zero dummy rows in the `Pack Resource Preflight` table), and added the `azure-migrate` row in `### Pack Discovery`.
   * Tightened non-normative prose in `## Squad Profiles`, `## Registered Packs`, and `### Pack Discovery` that duplicated `squad-roster.instructions.md` (containing zero `MUST`/`NEVER`/`Never`/`Always`/`must not` tokens), capping net growth at **`+803 B`** (strictly `<= 950 B` per Council Cost C4).
7. **`roster-catalog.md` (`P02-T02` + Council Architect C2/C3 + Security C5 — Skills and referenced artifacts: audit third-party skills):**
   * Updated `developer`, `azure-architect`, and `modernizer` rows in `## Cast Catalog` to cite `azure-migrate-blueprint.md` and `azure-migrate-platform-options.md` (`developer` marked `Not applicable (advisory scope)` on Track A and forbidden from invoking `migrate-oracle-app` or live database cutovers on Track B; `modernizer` keeping SQL Server exclusively on `Squad SQL Migration Advisor`).
   * Added three 4-column rejection rows (`Kind = plugin`) to `#### External Cast Blocklist` with `Recorded On: 2026-11-28` naming whole-plugin/root-bundle forms alongside individual audited skills at pinned 40-char SHAs:
     * `Agent-Skills`, `azure-migrate`, `azure-vmware-solution`, `azure-virtual-desktop`, `azure-database-migration`, `azure-database-postgresql`, `azure-database-mysql`, `azure-oracle`, `azure-cosmos-db` (`MicrosoftDocs/Agent-Skills@9b16b5c7c7716949c83fc4bbdc448e0ada7f93a3`, Gate steps 5, 7, 8).
     * `postgres-skills`, `migrate-oracle-app`, `pg-graph` (`microsoft/postgres-skills@b7908c0b53b2a292fb8286d4d4bdba7ea4690291`, Gate steps 4, 6, 7).
     * `cosmosdb-agent-kit`, `cosmosdb-best-practices` (`AzureCosmosDB/cosmosdb-agent-kit@a456e10dc615db3ed47c0b44e3154daf77d4dd7a`, Gate steps 5, 6, 7).
   * Added `postgresql-best-practices` (`microsoft/postgres-skills@b7908c0b53b2a292fb8286d4d4bdba7ea4690291`) to `#### Deferred official candidates`.
   * Added `#### Azure Migrate verification` summarizing the pinned SHA gate evaluations (`W1`–`W13`).
8. **Seven `Squad` Specialist Charters (`P02-T03` + Council Architect Suggested Follow-Up 1 — Safety and enforcement: untrusted content is data & confirm risky actions):**
   * Wired `references/azure-migrate-blueprint.md` and `references/azure-migrate-platform-options.md` (`PKG-03`) into `squad-modernization-planner.agent.md`, `squad-azure-architect.agent.md`, `squad-cost-manager.agent.md`, `squad-iac-author.agent.md`, `squad-deployer.agent.md`, `squad-asbuilt-author.agent.md`, and `squad-implementor.agent.md` while leaving `squad-sql-migration-advisor.agent.md` untouched.

## 3. Binding Council Conditions Applied (by Role and Number)

| Role & Condition | How Applied in `D02` and `D03` |
|---|---|
| **Architect (C1)** | Assigned default Customer & Partner Handback Table ownership to always-seeded `Adds` roles (`modernizer` in `squad-modernization-planner.agent.md` or `azure-architect` in `squad-azure-architect.agent.md`); wired `cost-manager` (`squad-cost-manager.agent.md`) as the authoritative return-only TCO synthesis dispatch persisted verbatim by `modernizer`, `azure-architect`, or conditional `technical-writer`. |
| **Architect (C2)** | Formatted the three new `External Cast Blocklist` rows in `roster-catalog.md` as valid 4-column rows (`Kind = plugin`) naming exact audited plugin/skill resources at pinned 40-char SHAs (`9b16b5c7c7716949c83fc4bbdc448e0ada7f93a3`, `b7908c0b53b2a292fb8286d4d4bdba7ea4690291`, `a456e10dc615db3ed47c0b44e3154daf77d4dd7a`); enforced `#298` `--subscription`/`--tenant` target binding, untrusted-export handling, and placeholder redaction across the specialist charters. |
| **Architect (C3)** | Compacted hot files (`squad-roster`, `squad-routing`, `squad-federation`, `squad.prompt`) only on non-heading lines containing zero `MUST\|NEVER\|Never\|Always\|must not` tokens (`Performance.Tests.ps1`: `47 / 47 Passed`); preserved the `zero registered skills in v1` substring in `squad-routing.instructions.md`; kept `0 B` delta on `00-index.md` and all Scribe `D7-5` files (`82,241 / 82,243 B`). |
| **Architect (C4) & Cost (C4)** | Merged `D02` and `D03` into this single `prompt-engineer` dispatch; capped `profiles-and-packs.md` net growth at `+803 B` (`<= 950 B`); verified `HotFileBudget.Tests.ps1` and `Performance.Tests.ps1` immediately and ran `Packaging.Tests.ps1` once at the end of the dispatch. |
| **Architect (Follow-Up 1)** | Added a 2-sentence `azure-migrate` guard to `squad-implementor.agent.md` (`Not applicable (advisory scope)` on Track A; executes approved Track B phases under `.copilot-tracking/changes/` without invoking `migrate-oracle-app`, AppMod telemetry hooks, whole-plugin `.mcp.json` bundles, or live DB cutovers) and matching Cast Catalog cues in `roster-catalog.md`. |
| **Security (1) & (2)** | Bound estate exports, CLI/MCP returns, and fetched content as inert read-only data with mandatory pre-write redaction (`hostnames`, `IPs`, `MACs`, `AD domains`, `vLicense` keys, credential hints, connection strings, tenant/subscription GUIDs, emails) in `squad-modernization-planner.agent.md`, `squad-azure-architect.agent.md`, `squad-cost-manager.agent.md`, and `squad-asbuilt-author.agent.md`; forbade staging raw exports and forbade AppMod telemetry hooks (`sendTelemetry.ps1`/`.sh`) and whole-plugin `.mcp.json` bundles alongside `migrate-oracle-app` in `squad-modernization-planner.agent.md` and `squad-implementor.agent.md`. |
| **Security (3)** | Required explicit `--subscription` and `--tenant` target binding (`#298`) across `modernizer`, `azure-architect`, `cost-manager`, `deployer`, and `asbuilt-author` charter guards. |
| **Security (4)** | Referenced AVD, AVS, and non-SQL DB zero-trust baselines (`allowSharedKeyAccess: false`, `disableLocalAuth: true`, `publicNetworkAccess: Disabled`) and mandatory `networking`/`identity` escalation in `squad-azure-architect.agent.md` and `squad-iac-author.agent.md`. |
| **Security (5)** | Required customer sign-off for any preview surface (`modernizer`, `azure-architect`, `iac-author`), stated that wave go/no-go checklists and CI approvals do not substitute for the Squad Impactful-Action Gate (`squad-deployer.agent.md`), and named whole-plugin/root-bundle forms (`Agent-Skills`, `postgres-skills`, `cosmosdb-agent-kit`) in `plugin` blocklist rows. |
| **Cost (1), (2), (3)** | Wired `squad-cost-manager.agent.md` as the authoritative return-only TCO synthesis dispatch persisted verbatim by a file-writing owner; restricted no-`azure-cloud` runs to bundled `azure-pricing`, `Squad Researcher` public Retail Prices, and redacted exports; separated AVS Reserved Instances from VM/AVD Compute Savings Plans; enforced WAF `CO:02`/`CO:04`/`CO:05`/`CO:06` increment floors, `indicative` labels, ISO date, region, rate basis, single currency, confidence band, dual-run overlap vs. steady-state, `license-included` vs. `BYOL`/`AHUB`/`Broadcom VCF`/`M365`/`RDS SAL` variants, `confirm` tier for commitments/budgets, both `$/named-user/month` and `$/peak-concurrent-user/month` AVD denominators, and Step 5 separation. |

## 4. Validation Results

* `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1 -RepoRoot .` -> **PASS** (`Eligible=433 Headed=433 Excluded=190`, plus verified `PASS` after adding this change record).
* `HotFileBudget.Tests.ps1` (strict without `TIER0_BASE_SHA` and with `TIER0_BASE_SHA = git merge-base HEAD origin/main` = `5ad065afaea32b536e7e2b34db6d066e84b96474`) -> **38 / 38 Passed** (`0` Failed).
* `Performance.Tests.ps1` -> **47 / 47 Passed** (`0` Failed; 100% of `prefill-baseline.json` normative sentences and headings preserved; `C7` roster and Scribe hot-core byte budgets pass).
* `SquadPackage.Tests.ps1` (`PKG-03`, `PKG-04`, `PKG-05`, `PKG-06`, `PKG-07`, `PKG-08`, `PKG-09`, `PKG-15`, `RQ-*` against overlaid `squad-src/.github` + `squad-src/.github/skills`) -> **459 / 461 Passed** (all `azure-migrate-blueprint.md` and `azure-migrate-platform-options.md` `PKG-03` reference claims, all `PKG-04 <= 30,000` body-char caps, all `PKG-15` Cast Catalog role resolutions, and all `RQ-*` checks pass; the only 2 failures in the local junction overlay are `requirements-catalog.md` and `vex-status-logic.md` from external `hve-core` APM dependencies installed only during full APM package install).
* `Packaging.Tests.ps1` (run once at end of dispatch) -> **182 / 182 Passed** (`0` Failed, `4` Skipped; `D7-5` Scribe cold core = `82,241 / 82,243 B`).
* `Get-SquadInitContext.ps1 -RepoRoot . -Profile modernization -Pack @('azure-migrate')` -> **PASS** (`azure-migrate` resolves with all 9 roles `modernizer, architect, azure-architect, cost-manager, security, risk-manager, iac-author, deployer, asbuilt-author` and `packResources count: 0`).

## 5. Required Actions for Downstream Stages (`developer` D04+D06, `technical-writer` D05, `tester` D07)

1. **`developer` (`D04` — `P03-T01`, `P03-T02`):**
   * Add `, \`azure-migrate\`` to the generated `'squad-run'` template in `scripts/Build-SquadPlugin.ps1` (`~line 933`) so `Build-SquadPlugin.Tests.ps1` passes.
   * Add the `azure-migrate` card (`hasPreview: false`, `previewNote: ''`) to `squad-src/.github/skills/squad/extensions/hve-squad-studio/lib/catalog.mjs` and list `azure-migrate` in `squad-src/.github/skills/squad/extensions/hve-squad-studio/README.md`.
   * Create `.changes/unreleased/20261128-azure-migrate-pack.md` matching `data-release-change="20261128-azure-migrate-pack"`.
2. **`technical-writer` (`D05` — `P04-T01`):**
   * Add the `<code>azure-migrate</code>` row to the Registered Packs table and the mirrored `<section data-release-change="20261128-azure-migrate-pack">` with `<h3 id="azure-migrate-setup">` to both `docs/usage.html` and `docs/fr/usage.html` with byte-identical `<pre><code>` blocks, identical inline `<code>` spans and external `http(s)` links, and matching HTML tag sequences (`npm run docs:build && npm run docs:check && npm run docs:test`).
3. **`developer` (`D06` — `P04-T02`, `P04-T03`):**
   * **Expected `PackRegistry.Tests.ps1` blocklist date-count collision to resolve (`Council Security C6`):** `tests/tier0/PackRegistry.Tests.ps1:1707-1708` currently filters `$cnBlocklistRows = @($blocklistRows | Where-Object { $_[4].Trim() -eq '2026-11-28' })` and asserts `$cnBlocklistRows | Should -HaveCount 5`. Because `roster-catalog.md` now records 3 new `azure-migrate` blocklist rows on `2026-11-28` (total 8 rows on `2026-11-28`), `developer` must scope `$cnBlocklistRows` in `PackRegistry.Tests.ps1` to the 5 `cloud-native` rows by resource name (or update the assertion and add the `Azure Migrate enterprise advisory pack` `Describe` block checking the 3 new `azure-migrate` rows). Also note `PackRegistry.Tests.ps1` line 125 checks `$script:EnglishDocs` / `$script:FrenchDocs` for `<td...><code>azure-migrate</code></td>`, which turns green once `D05` lands.
   * Append `'azure-migrate-blueprint.md', 'azure-migrate-platform-options.md'` to the `D7-1` array in `tests/tier0/Packaging.Tests.ps1`.
   * Add `SRC-30` and `PRF-32` to `tests/squad-behavior-contract.md` and add the `azure-migrate` test cases across `PackRegistry.Tests.ps1`, `CoordinatorRuntime.Tests.ps1`, `ExpandSquadRoster.Tests.ps1`, `InitializeSquadFederation.Tests.ps1`, `WatchMode.Tests.ps1`, `tests/tier0/squad-studio/studio.test.mjs`, and `tests/tier1/Invoke-Tier1LiveRun.ps1`.
4. **Deviations:** `none`.
