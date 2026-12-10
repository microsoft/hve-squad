---
name: python-diagrams
description: 'Default committed Azure architecture diagram contract (editable JSON source + standalone SVG + PNG + render receipt via Python Diagrams and Graphviz) with WAF/CAF visual rules, pinned V25 icon catalog, and prerequisite diagnostics. Use when a request asks for a committed Azure HLD, LLD, landing-zone, operations, or recovery diagram; keep Mermaid for explicit inline sketches and draw.io for explicit requests.'
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "2.0"
  last_updated: "2026-12-08"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Python Diagrams

Read installed `squad/references/responsible-use.md` once.

## Overview

This skill defines the **default committed-artifact contract** (`mode: committed`) for rendering WAF- and CAF-aligned Azure architecture diagrams using the Python [`diagrams`](https://diagrams.mingrammer.com/) library on a native Graphviz `dot` backend. For every agreed committed view, the workflow maintains one authoritative editable JSON graph (`docs/architecture/views/<view-id>.diagram.json` registered in `docs/architecture/diagram-index.json`, both at `schema_version: "1.0.0"`) and renders a four-file committed view set in the same registered directory and stem: `docs/architecture/views/<view-id>.diagram.json`, standalone `docs/architecture/views/<view-id>.svg`, raster `docs/architecture/views/<view-id>.png`, and cryptographic `docs/architecture/views/<view-id>.render.json` receipt. Inline chat sketches (`mode: inline`) stay in Mermaid and explicit interactive diagrams (`mode: drawio`) stay in draw.io, as routed by `.github/instructions/squad/squad-mcp-capability.instructions.md`.

Resolve the installed `<skill-root>` from the active distribution channel rather than assuming a single static path:

* **APM package install:** `.agents/skills/python-diagrams/`
* **Native Copilot plugin install:** `<installed-plugin-root>/skills/python-diagrams/`
* **Repository source checkout:** `squad-src/.github/skills/python-diagrams/`

Discovering `<skill-root>` proves only that the first-party skill payload is present on disk, **not** that the rendering runtime is healthy. Nothing executes from the package cache, and discovery never runs templates, installs packages, fetches icon archives, or writes to the consumer repository. Read the cold references in this skill for full contract and setup rules:

* [references/committed-azure-diagrams.md](references/committed-azure-diagrams.md) — `schema_version: "1.0.0"` view, index, and receipt contracts, `diagram_contract_version: 2` architect response envelope, WAF/CAF visual and topological rules, App Service and landing-zone placement, pinned Microsoft V25 `azure.*` and `generic.*` semantic icon IDs, and the boundary between mechanical checks and architecture/visual review.
* [references/setup.md](references/setup.md) — Windows preview (`azure-diagrams-windows-v1`) and canonical Linux CI (`azure-diagrams-ci-v1`) prerequisite diagnostics, isolated `--require-hashes` Python environment setup from `<skill-root>/requirements.txt`, native Graphviz `dot` backend, font, and profile SVG-to-PNG converter (`msedge-headless` on Windows; `rsvg-convert` from `librsvg2-bin` on canonical Ubuntu CI) checks, explicit consumer-acquired Microsoft V25 icon cache preparation, `scripts/diagram.py` CLI commands, and `ready` / `pending` / `blocked` status reporting.

## When to use

* A user or squad role (typically **Squad Azure Architect**) asks for a committed Azure HLD, LLD, landing-zone context, operations, or recovery diagram intended for the repository—including plain-language requests that do not name a renderer.
* You need one versioned, human-editable JSON topology source alongside diffable, standalone `views/<view-id>.svg`, `views/<view-id>.png`, and `views/<view-id>.render.json` receipt outputs sharing the same registered directory and stem under `docs/architecture/views/`.

Does **not**: silently substitute Mermaid or draw.io when committed rendering cannot run, produce inline chat sketches (use Mermaid for `mode: inline`), drive draw.io unless explicitly requested (`mode: drawio`), bundle raw or converted Microsoft icon assets, auto-install dependencies, claim WAF/CAF compliance from mechanical validation, author Bicep/Terraform, or deploy resources.

## Bundled files

Copy the allowed first-party tool bundle as a unit from `<skill-root>` into `docs/architecture/tools/azure-diagrams/` in the consumer repository; never copy or rewrite helpers independently per view.

| Path under `<skill-root>` | Consumer destination | Status and purpose |
| --- | --- | --- |
| [references/committed-azure-diagrams.md](references/committed-azure-diagrams.md) | read from `<skill-root>` (or copied with tool bundle) | Cold reference: WAF/CAF visual contract, `schema_version: "1.0.0"` JSON source/index/receipt rules, V25 `azure.*` and `generic.*` icon catalog, and review separation. |
| [references/setup.md](references/setup.md) | read from `<skill-root>` (or copied with tool bundle) | Cold reference: Windows preview and canonical Ubuntu CI setup, verified V25 cache preparation, `scripts/diagram.py` CLI reference, and `ready` / `pending` / `blocked` diagnostics. |
| [requirements.txt](requirements.txt) | `docs/architecture/tools/azure-diagrams/requirements.txt` | Hash-pinned Python dependency manifest (`diagrams==0.25.1`, `graphviz==0.20.3`, `Pillow==12.3.0`, `jsonschema==4.26.0`, `defusedxml==0.7.1`) installed with `pip install --require-hashes -r <skill-root>/requirements.txt`. |
| [config/azure-diagram-v1.schema.json](config/azure-diagram-v1.schema.json) | `docs/architecture/tools/azure-diagrams/config/azure-diagram-v1.schema.json` | Authoritative JSON Schema (`schema_version: "1.0.0"`) for `diagram-index.json`, `views/<view-id>.diagram.json`, and `views/<view-id>.render.json` (`$defs.render_receipt`). |
| [config/azure-waf-caf-v1.json](config/azure-waf-caf-v1.json) | `docs/architecture/tools/azure-diagrams/config/azure-waf-caf-v1.json` | Deterministic WAF/CAF structural rule pack (`rule_pack_id: "azure-waf-caf-v1"`). |
| [config/azure-icons-v25.lock.json](config/azure-icons-v25.lock.json) | `docs/architecture/tools/azure-diagrams/config/azure-icons-v25.lock.json` | Official Microsoft V25 archive lock (`f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`, `member_hashes_verified: true`), 24 locked `azure.*` semantic icon mappings with offline-verified per-member SHA-256 digests, and 3 `generic.*` geometric shapes (zero raw, extracted, or generated icon assets bundled). |
| [config/azure-diagrams-ci-v1.json](config/azure-diagrams-ci-v1.json) | `docs/architecture/tools/azure-diagrams/config/azure-diagrams-ci-v1.json` | Canonical Linux `x86_64` (`ubuntu-24.04`, Python `3.12.`, Graphviz `2.43.`, `svg:cairo`, `png:cairo:gd`, `rsvg-convert` from `librsvg2-bin` at `64x64`, `DejaVu Sans`, `96` DPI) render profile. |
| [config/azure-diagrams-windows-v1.json](config/azure-diagrams-windows-v1.json) | `docs/architecture/tools/azure-diagrams/config/azure-diagrams-windows-v1.json` | Non-canonical Windows 11 `x86_64` preview/smoke render profile (Python `3.12.`, Graphviz `16.`, `svg` / `png`, `Segoe UI` with `Consolas` monospace and `DejaVu Sans` fallback, `msedge-headless` `msedge.exe` SVG-to-PNG converter at `64x64`, `allow_committed_root_write: false`, requires `render --scratch`). |
| [scripts/diagram.py](scripts/diagram.py) | `docs/architecture/tools/azure-diagrams/scripts/diagram.py` | Shipped unified CLI for `icons prepare`, `preflight`, `render`, and `check`. |
| [scripts/diagram_io.py](scripts/diagram_io.py) | `docs/architecture/tools/azure-diagrams/scripts/diagram_io.py` | Shared deterministic DOT, XML-prolog SVG slot normalization, sanitized HTML wrapper, standalone inline-SVG namespacing, PNG verification, `.render.json` receipt, and `diagram_kwargs` helper module. |
| [scripts/verify_installation.py](scripts/verify_installation.py) | `docs/architecture/tools/azure-diagrams/scripts/verify_installation.py` | Shipped compatibility preflight wrapper that delegates to `scripts/diagram.py preflight`. |
| [templates/app-service/diagram-index.json](templates/app-service/diagram-index.json) | `docs/architecture/diagram-index.json` | Shipped declarative App Service workload index (`views/<id>.diagram.json`, `views/<id>.svg`, `views/<id>.png`, `views/<id>.render.json`) and companion `views/azure-webapp-lld.diagram.json` + `views/azure-webapp-ops.diagram.json` templates. |
| [templates/azure-webapp-lld.py](templates/azure-webapp-lld.py) | `docs/architecture/azure-webapp-lld.py` | Shipped thin compatibility adapter forwarding to `scripts/diagram.py` against `templates/app-service/diagram-index.json`. |
| [templates/ci/azure-diagram-check.yml](templates/ci/azure-diagram-check.yml) | `.github/workflows/azure-diagram-check.yml` | Shipped canonical Ubuntu 24.04 GitHub Actions workflow template for `diagram.py preflight` and `diagram.py check`. |

## Prerequisites

Committed rendering requires five verified layers outside the package cache (see [references/setup.md](references/setup.md) for exact commands, human gates, and failure remedies):

1. **Complete skill payload** discovered at the channel's `<skill-root>`.
2. **Supported Python 3.12 interpreter** (Windows first: check `py -0p`, `py -3.12 --version`, or `python --version` to rule out the Windows Store stub before starting a Python script) and an **isolated virtual environment** installed from `<skill-root>/requirements.txt` with `python -m pip install --require-hashes -r <skill-root>/requirements.txt`.
3. **Native Graphviz `dot` binary, format backends, fonts, and profile SVG-to-PNG icon converter** on the host, checked independently of the Python `graphviz` wrapper via `Get-Command dot` / `command -v dot`, `dot -V`, two-format backend smoke, font checks, and converter probes (`SVG_TO_PNG_CONVERTER_MISSING` / `SVG_TO_PNG_CONVERTER_FAILED`, exit `13` on failure):
   * **Canonical Linux (`azure-diagrams-ci-v1`)**: `ubuntu-24.04` `x86_64`, Python `3.12.`, Graphviz `2.43.` (`svg:cairo` + `png:cairo:gd`), `rsvg-convert` (`librsvg2-bin` apt package, `64x64`), and `DejaVu Sans` (`fonts-dejavu-core`); canonical self-hosted runner provisioning remains external platform evidence.
   * **Windows non-canonical preview/smoke (`azure-diagrams-windows-v1`)**: `windows-11` `x86_64`, Python `3.12.`, Graphviz `16.` (`svg` + `png`), `Segoe UI` (`Consolas` monospace, `DejaVu Sans` fallback), and preinstalled Microsoft Edge (`msedge-headless`, `msedge.exe` at `64x64`); requires `--scratch <dir>` (`allow_committed_root_write: false`). Preinstalled Edge is a runtime prerequisite checked in preflight, never auto-installed.
4. **Render profile** (`azure-diagrams-windows-v1` / `config/azure-diagrams-windows-v1.json` for non-canonical Windows scratch preview/smoke, or `azure-diagrams-ci-v1` / `config/azure-diagrams-ci-v1.json` for canonical Linux `x86_64` committed rendering and replay).
5. **Verified Microsoft V25 icon cache** prepared outside the repository from an explicitly acquired local archive (`Azure_Public_Service_Icons_V25.zip`, `1,045,239` bytes, SHA-256 `f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`). HVE Squad ships zero raw, extracted, or generated icon assets. In `config/azure-icons-v25.lock.json`, all 24 official V25 member SHA-256 digests are backfilled and verified (`member_hashes_verified: true`), so `diagram.py icons prepare` and `diagram.py preflight --require-icons` succeed directly from an explicitly acquired local V25 archive or prepared cache (no `--allow-unverified` option exists).

> **Windows diagnostics.** On Windows, `python` may resolve to the Microsoft Store stub (`WindowsApps\python.exe`), `ExecutableNotFound` during render means `dot` could not be resolved or executed, and `azure-diagrams-windows-v1` forbids writing directly to committed output paths (`allow_committed_root_write: false`). Diagnose with `py -0p`, `Get-Command dot`, `dot -V`, and `diagram.py preflight`, and pass `--scratch <dir>` when running `diagram.py render` on Windows per [references/setup.md](references/setup.md). Do not run unpinned `uv run --with diagrams` or perform silent installs, network fetches, or privilege elevation without explicit user approval.

## Usage

Follow the end-to-end workflow in [references/committed-azure-diagrams.md](references/committed-azure-diagrams.md) and [references/setup.md](references/setup.md):

1. **Resolve `<skill-root>` and copy the tool bundle as a unit** into `docs/architecture/tools/azure-diagrams/`. Do not rewrite `scripts/diagram_io.py` or author per-view Python topology scripts.
2. **Author the declarative view contract** under `docs/architecture/diagram-index.json` and `docs/architecture/views/<view-id>.diagram.json` (`schema_version: "1.0.0"`), registering `views/<view-id>.diagram.json`, `views/<view-id>.svg`, `views/<view-id>.png`, and `views/<view-id>.render.json` in the same directory and stem, using lower-kebab-case `diagram_id`, nested `view` (`kind`: `hld | lld | landing-zone | operations | recovery`, `scope`, `direction`: `LR | TB`), `profile_ref`, `rule_pack_ref`, `icon_lock_ref`, repo-relative `evidence_refs` (`path.md#heading`), closed `alz_context`, closed `legend`, `containers`, `nodes`, `edges`, and `associations`. Keep App Service compute outside the VNet, outbound integration attachments (`generic.integration_attachment`) inside the delegated `Microsoft.Web/serverFarms` subnet, private endpoints (`azure.networking.private_endpoint`) in their own subnet, and diagnostics in a separate `operations` view.
3. **Run preflight, render, and verification through `scripts/diagram.py`**:
   * `python <skill-root>/scripts/diagram.py icons prepare --archive <zip-path> [--cache-dir <dir>] [--json]`
   * `python <skill-root>/scripts/diagram.py preflight [--profile <id-or-path>] [--icon-cache <dir>] [--require-icons] [--json]`
   * `python <skill-root>/scripts/diagram.py render (--source <view.diagram.json> | --index <diagram-index.json>) [--workload-root <dir>] [--profile <id-or-path>] [--icon-cache <dir>] [--scratch [<dir>]] [--json]`
   * `python <skill-root>/scripts/diagram.py check (--source <view.diagram.json> | --index <diagram-index.json>) [--workload-root <dir>] [--profile <id-or-path>] [--icon-cache <dir>] [--base-ref <7-64-hex-sha>] [--structural-only] [--allow-missing-outputs] [--json]`
4. **Report status honestly** in `diagram_views`: list `validated_paths` and `status: ready` only when `docs/architecture/views/<view-id>.diagram.json`, standalone `docs/architecture/views/<view-id>.svg`, decodable `docs/architecture/views/<view-id>.png`, and `docs/architecture/views/<view-id>.render.json` all pass validation. Otherwise report `status: pending` (only when an existing authorized canonical CI render job is named in `owner_or_job`) or `status: blocked` with `failed_check` and `remediation`.

## Dual-output contract

Every committed view produces a four-file artifact set in the same registered directory and stem from one declarative source (`views/<view-id>.diagram.json`): standalone `views/<view-id>.svg`, raster `views/<view-id>.png`, and a cryptographic `views/<view-id>.render.json` receipt (`$defs.render_receipt`: `schema_version`, `diagram_id`, `profile_id`, `distro`, `graphviz_version_prefix`, `layout_engine`, `svg_renderer`, `png_renderer`, `profile_sha256`, `schema_sha256`, `rule_pack_sha256`, `icon_lock_sha256`, `renderer_sha256`, `source_sha256`, `required_icons`, `svg_sha256`, `png_sha256`). During `render`, `scripts/diagram.py` and `scripts/diagram_io.py` prepare XML-prolog-normalized `<icon_id>.svg` files for Graphviz SVG slot detection and rasterize `64x64` `<icon_id>.png` icons in temporary scratch via the active profile's offline `svg_to_png` converter (`msedge-headless` via preinstalled `msedge.exe` on Windows; `rsvg-convert` from `librsvg2-bin` on canonical Linux CI), write separate temporary `<diagram_id>.svg.dot` (referencing scratch `.svg` icons in HTML `<TABLE>` `<IMG SRC=...>` cells) and `<diagram_id>.png.dot` (referencing scratch `.png` icons) files, and sanitize and inline every SVG vector slot into the standalone SVG as `<g id="icon_<node_id>__root">` positioned via `viewBox`-derived `translate(...) scale(...)` transforms, with internal SVG IDs and `#fragment` / `url(#...)` references namespaced as `icon_<node_id>__<id>`, a rendered `cluster_diagram_legend` subgraph, `[owner: ... | state: ...]` container/node cues, and zero external `<image>`, `<script>`, `<foreignObject>`, `on*`, or external/local file references:

```python
from diagrams import Diagram
from diagram_io import diagram_kwargs

with Diagram("Azure Web App - LLD", **diagram_kwargs("azure-webapp-lld", direction="LR")):
    ...  # compatibility seam retained by scripts/diagram_io.py and templates/azure-webapp-lld.py
```

## Azure node reference

Committed Azure views bind nodes and optional container icons by **exact semantic icon ID** from `config/azure-icons-v25.lock.json` (pinned to official Microsoft Azure Public Service Icons V25, SHA-256 `f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`), never by bare short names, guessed `diagrams.azure.*` class names, numeric filename prefixes, or bare strings. See [references/committed-azure-diagrams.md](references/committed-azure-diagrams.md) for the full 24-icon V25 catalog, archive member paths, and visual rules:

* **Official V25 `azure.*` semantic IDs (24 locked archive members with verified per-member SHA-256 digests in `config/azure-icons-v25.lock.json`, `member_hashes_verified: true`):**
  * **Compute:** `azure.compute.app_service`, `azure.compute.app_service_plan`
  * **Networking:** `azure.networking.virtual_network`, `azure.networking.subnet`, `azure.networking.private_endpoint`, `azure.networking.private_link`, `azure.networking.private_dns_zone` (label explicitly as Private DNS Zone and never substitute `azure.networking.private_dns_resolver` unless a DNS Private Resolver is in scope), `azure.networking.private_dns_resolver`, `azure.networking.network_security_group`, `azure.networking.application_gateway`, `azure.networking.route_table`, `azure.networking.firewall`
  * **Databases and Storage:** `azure.databases.sql_database`, `azure.databases.sql_server`, `azure.storage.storage_account`
  * **Security and Identity:** `azure.security.key_vault`, `azure.identity.managed_identities`
  * **Management and Governance:** `azure.management_and_governance.log_analytics_workspaces`, `azure.management_and_governance.application_insights`, `azure.management_and_governance.monitor`, `azure.management_and_governance.policy`, `azure.management_and_governance.subscriptions`, `azure.management_and_governance.resource_groups`, `azure.management_and_governance.management_groups`
* **Allowlisted `generic.*` non-product geometric shapes (3 locked IDs):** `generic.client` (`octagon`), `generic.internet` (`ellipse`), and `generic.integration_attachment` (`diamond`, logical outbound VNet integration marker inside a delegated subnet; never use a deployed NIC product icon where App Service owns the virtual interface).
* **Legacy Python adapter imports:** When maintaining the trusted renderer or `templates/azure-webapp-lld.py` adapter, every endpoint is a typed object (never a Python `str`), and unknown semantic IDs fail closed (`UNKNOWN_ICON_ID`, exit `21`) rather than falling back to wheel icons or lookalikes.

## Fallback ladder

Per `.github/instructions/squad/squad-mcp-capability.instructions.md`, `diagram-rendering` selects the mode from request intent **before** probing tools:

1. **Committed Azure diagram (`mode: committed`, default for plain-language HLD/LLD/diagram requests):** uses this `python-diagrams` skill to produce editable JSON source + standalone SVG + PNG + `.render.json` receipt under `docs/architecture/views/<view-id>.*` (registered in `docs/architecture/diagram-index.json`). If any prerequisite or validation check fails, report `status: pending` (only when an existing authorized canonical CI render job is configured) or `status: blocked` with the failing check, remediation, and `owner_or_job`. Do **not** silently substitute Mermaid, ASCII, draw.io, unofficial icons, or a single image format.
2. **Explicit inline sketch (`mode: inline`):** uses Mermaid in chat (`hld_mermaid` / `mermaid_source`) without Python, Graphviz, or icon preflight.
3. **Explicit draw.io request (`mode: drawio`):** uses an already verified `.drawio` editor extension or consumer-configured draw.io MCP, or returns `status: blocked` if unavailable.
