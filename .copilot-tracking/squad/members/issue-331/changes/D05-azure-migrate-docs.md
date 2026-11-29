<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
<!-- markdownlint-disable-file -->
# Change Record: D05 — Bilingual EN/FR Usage Documentation for `azure-migrate` (`P04-T01`)

* **Squad Member:** `issue-331` (`microsoft/hve-squad#331`)
* **Stage / Deliverable / Task:** `IMPLEMENT` / `D05` / `P04-T01` (`FR-008`, `FR-009`, `FR-011`, `NFR-005`)
* **Owner:** `technical-writer` (`Squad Technical Writer` via `documentation` skill, modes: `author,validate`)
* **Date:** `2026-11-29`
* **Grounding:** `.copilot-tracking/squad/members/issue-331/plans/2026-11-28-issue-331-plan.md`, `.copilot-tracking/squad/members/issue-331/decisions.md` (`plan-331-council`), `.copilot-tracking/squad/members/issue-331/reviews/2026-11-28-council-{architect,security,cost}-findings.md`, `squad-src/.github/skills/squad/references/azure-migrate-blueprint.md`, `squad-src/.github/skills/squad/references/azure-migrate-platform-options.md`, `.copilot-tracking/squad/members/issue-331/prompts/D01-azure-migrate-references.md`, and `.copilot-tracking/squad/members/issue-331/prompts/D02-D03-azure-migrate-wiring.md`.

## 1. Files Changed and Anchors Added

| File | Change Summary | Anchors / Release Attributes Added |
|---|---|---|
| `docs/usage.html` | Added `<code>pack=azure-migrate</code>` to the `Optional inputs` `pack=` bullet; added the `<tr><td><code>azure-migrate</code></td>...</tr>` row to the Registered Packs table; added `<section data-release-change="20261128-azure-migrate-pack">` with `<h3 id="azure-migrate-setup">Enterprise Migrate and Modernize setup, with help from HVE Squad</h3>`, a 5-command canonical `/squad` `<pre><code>` block, a 4-item `<ol>`, and an `<h4>If setup stops</h4>` troubleshooting `<table>`; added the `profile=modernization pack=azure-migrate` row to the `Worked combinations` table. | `id="azure-migrate-setup"`, `data-release-change="20261128-azure-migrate-pack"` |
| `docs/fr/usage.html` | Mirrored all 4 touchpoints in natural French (`Paramètres facultatifs` `pack=` bullet, Registered Packs table row, `<section data-release-change="20261128-azure-migrate-pack">` with `<h3 id="azure-migrate-setup">Configurer Enterprise Migrate and Modernize avec l'aide de HVE Squad</h3>` and `<h4>Si la configuration s'arrête</h4>`, and `Exemples de combinaisons` row) with 1:1 HTML tag sequence, byte-identical `<pre><code>` blocks, identical inline `<code>` spans, and identical external links. | `id="azure-migrate-setup"`, `data-release-change="20261128-azure-migrate-pack"` |
| `.copilot-tracking/squad/members/issue-331/changes/D05-azure-migrate-docs.md` | Created this deliverable change and validation record. | n/a |

**Boundary Verification:** Zero edits to squad state files (`team.md`, `routing.md`, `decisions.md`, `state.json`, `history/*`, `consumption*`), `.changes/unreleased/` (owned by `developer` in `D04`), hot files, or test files.

## 2. Parity Decisions (`scripts/check-docs.mjs:44-59` & `tests/docs/site.test.mjs`)

1. **HTML Tag Sequence (`shape`):** Mirrored every HTML element inside `main` 1:1 between `docs/usage.html` and `docs/fr/usage.html` (`section > h3, p, pre > code, ol > li (x4), h4, table > thead + tbody > tr (x3)`).
2. **Byte-Identical `<pre><code>` Blocks (`code`):** Kept the 5-line canonical `/squad request="..."` command block in `#azure-migrate-setup` byte-for-byte identical across English and French with zero localized comments inside `<pre><code>`. Kept runnable `/squad` invocations exclusively inside `<pre><code>` (never in inline `<code>`) per `tests/docs/site.test.mjs:67`.
3. **Inline `<code>` Spans (`inline`):** Preserved identical text and exact element order across all 13 inline `<code>` spans in the Registered Packs `<tr>`, all 135 inline `<code>` spans in `#azure-migrate-setup`, and the `<code>profile=modernization pack=azure-migrate</code>` cell in `Worked combinations` / `Exemples de combinaisons`. Used `<em>` (`<em>Preview is not the default</em>` / `<em>la préversion n'est pas le choix par défaut</em>`) rather than `<code>` for localized prose.
4. **External Links (`externalLinks`):** Placed the three external `https://` links in identical order in both languages: `https://aka.ms/alz`, `https://aka.ms/avm`, and `https://learn.microsoft.com/azure/migrate/`.
5. **Release Marker (`releaseMarkers`):** Annotated both `<section>` elements with `data-release-change="20261128-azure-migrate-pack"`. Per plan ordering, `developer` (`D04` / `P03-T02`) creates `.changes/unreleased/20261128-azure-migrate-pack.md` next; `scripts/docs-release.mjs` (`addReleaseBadges`) validates the attribute syntax now and activates the pre-release badge once `D04` adds the fragment.

## 3. Binding Council Conditions Applied

| Role & Condition | How Applied in `docs/usage.html` and `docs/fr/usage.html` |
|---|---|
| **Architect (C1)** | Documented conditional `technical-writer` on Track A (used when already on the roster via `full` or added via roster expansion for `docs/` deliverables, never silently substituted), default Customer & Partner Handback Table ownership by an always-seeded `Adds` role (`modernizer` under `.copilot-tracking/plans/` or `azure-architect` under `docs/architecture/`), and `cost-manager` as a return-only authoritative synthesis dispatch (`history/Squad Cost Manager.md`) persisted verbatim by `modernizer`, `azure-architect`, or conditional `technical-writer`. |
| **Architect (C2)** | Documented `#298` explicit `--subscription` and `--tenant` target binding (failing closed on ambiguity), untrusted inert read-only export handling, placeholder redaction (`00000000-0000-0000-0000-000000000000`, `<subscription-id>`, `<tenant-id>`), `#278` `depth=residual` cutover/rollback stress-testing, and the blocklisted (`Agent-Skills`, `postgres-skills`, `migrate-oracle-app`, `pg-graph`, `cosmosdb-agent-kit`, `cosmosdb-best-practices`) vs. deferred (`postgresql-best-practices`) upstream candidates. |
| **Architect (C5)** | Maintained 100% parity of inline `<code>` spans, external `http(s)` links, `<pre><code>` blocks, HTML tag sequences, and `data-release-change="20261128-azure-migrate-pack"` between `docs/usage.html` and `docs/fr/usage.html`. |
| **Security (1) & (2)** | Documented the ban on staging or committing raw Azure Migrate CSV/JSON, dependency, or RVTools exports in git-tracked paths or `.copilot-tracking/squad/members/{issue,pr}-*/**`; required pre-write redaction of hostnames/FQDNs, IPs, MACs, AD domain names, RVTools `vLicense` keys, credential hints, DB connection strings, tenant/subscription GUIDs, and emails; forbade customer identifiers in outbound queries; and bound exports/CLI/MCP/fetched content as untrusted inert read-only data with zero `sendTelemetry.ps1`/`sendTelemetry.sh` hooks or whole-plugin `.mcp.json` bundles. |
| **Security (3), (4), (5)** | Documented explicit `--subscription` and `--tenant` (`#298`), AVD/AVS/non-SQL DB zero-trust baselines (`allowSharedKeyAccess: false`, `publicNetworkAccess: Disabled`, `minimumTlsVersion: 'TLS1_2'`, no inbound `3389`, vaulted `cloudadmin`, `disableLocalAuth: true`, `minTlsVersion: '1.2'`), mandatory escalation of unselectable `networking` and `identity`, explicit customer sign-off for any preview surface, and non-substitution of wave go/no-go checklists or CI/CD approvals for the Squad Impactful-Action Gate on `deployer` and `backlog-executor`. |
| **Cost (1), (2), (3)** | Documented return-only `cost-manager` synthesis, FinOps isolation when `azure-migrate` runs without `azure-cloud` (using only bundled `azure-pricing`, `Squad Researcher` public Retail Prices, and read-only exports; never `cost-estimation`, `cost-optimization`, `cost-analysis`, or `cost-governance` without active non-`declined` `azure-cloud`), AVS Reserved Instances vs. VM/AVD Compute Savings Plans, WAF `CO:02`/`CO:04`/`CO:05`/`CO:06` increment floors, plain-text `indicative` labels, ISO retrieval date, `armRegionName`, rate basis, single currency, confidence band, dual-run overlap vs. steady-state, side-by-side `license-included` vs. `BYOL`/`AHUB`/`Broadcom VCF`/`M365`/`RDS SAL` (`confirm` tier), and both `$/named-user/month` and `$/peak-concurrent-user/month` for AVD. |

## 4. Validation Results

* `npm ci` (installed worktree root dependencies required by `eleventy`, `cheerio`, `jsdom`, `mermaid`, and `pagefind`) -> **PASS** (`added 296 packages`, exit `0`).
* `npm run docs:build` (`node scripts/docs-release.mjs --refresh && node scripts/docs-inputs.mjs --clean && eleventy && pagefind --site _site && node scripts/check-docs.mjs`) -> **PASS** (`Wrote 29 files`, `Indexed 2 languages / 28 pages`, `Documentation: 28 pages; source prose, technical examples, languages, local links and search indexes preserved.`, exit `0`).
* `npm run docs:check` (`node scripts/check-docs.mjs`) -> **PASS** (`Documentation: 28 pages; source prose, technical examples, languages, local links and search indexes preserved.`, exit `0`).
* `npm run docs:test` (`node --test tests/docs/*.test.mjs`) -> **PASS** (`195 / 195 Passed`, `0 Failed`, exit `0`).
* `pwsh -NoProfile -File ./scripts/Test-SourceHeaders.ps1 -RepoRoot .` -> **PASS** (`Eligible=434 Headed=434 Excluded=190`, exit `0`).
* **Note on `.changes/unreleased/20261128-azure-migrate-pack.md`:** Not created in this turn per prompt instructions (`developer` creates `.changes/unreleased/20261128-azure-migrate-pack.md` in `D04`). `docs-release.mjs` and `check-docs.mjs` pass cleanly with `data-release-change="20261128-azure-migrate-pack"` in place and will render the pre-release badge automatically once `D04` adds the fragment.
