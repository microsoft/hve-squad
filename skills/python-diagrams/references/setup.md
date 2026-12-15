<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->
# Python Diagrams Setup, Prerequisites, and Status Reference

## Overview

This reference covers cross-channel skill discovery, Windows preview (`azure-diagrams-windows-v1`) and canonical Linux CI (`azure-diagrams-ci-v1`) prerequisites, human-gated Microsoft V25 icon cache preparation, offline/locked-down operation, the shipped `scripts/diagram.py` CLI, and `ready` / `pending` / `blocked` status reporting for `python-diagrams`.

* **Zero bundled icon assets**: HVE Squad ships zero raw, extracted, converted, or generated Microsoft Azure icon files (`.svg`, `.png`, `.zip`, `.pyc`) in the repository or plugin package. Consumers acquire the official V25 icon archive explicitly for local cache preparation; standalone SVG embedding applies only to consumer-generated architecture diagrams under the consumer's policy approval.
* **No implicit installation, network access, or elevation**: Do not run `pip install`, `winget`, `choco`, `apt-get`, `uv --with`, or network downloads automatically during an agent turn. Inspect local prerequisites read-only and report exact remediation commands when a layer is missing.
* **Human-gated external actions**: Three external prerequisites require explicit human or platform administrator action outside agent turns:
  1. Acquiring Microsoft's official `Azure_Public_Service_Icons_V25.zip` archive and running `diagram.py icons prepare` against the verified `config/azure-icons-v25.lock.json` (`member_hashes_verified: true`, all 24 official member SHA-256 digests backfilled; no `--allow-unverified` flag exists).
  2. Ensuring native Graphviz system binaries (`dot`), required fonts (`Segoe UI` on Windows; `DejaVu Sans` / `fonts-dejavu-core` on Ubuntu), and the profile's offline SVG-to-PNG converter (preinstalled Microsoft Edge `msedge.exe` on Windows; `rsvg-convert` from `librsvg2-bin` on Ubuntu) are available on the workstation or runner.
  3. Provisioning and running canonical committed rendering and replay on a Linux `x86_64` (`ubuntu-24.04`) self-hosted runner or host matching `config/azure-diagrams-ci-v1.json` (canonical runner provisioning remains external evidence).

## 1. Channel-Aware Skill Root Discovery

Resolve `<skill-root>` dynamically across APM `.agents/skills/python-diagrams/`, native plugin `<installed-plugin-root>/skills/python-diagrams/`, and this repository source `squad-src/.github/skills/python-diagrams/` before referencing scripts, profiles, or references:

| Installation Channel | Resolved `<skill-root>` |
|---|---|
| APM / Copilot workspace install | `.agents/skills/python-diagrams/` |
| Native plugin install | `<installed-plugin-root>/skills/python-diagrams/` |
| Repository source checkout | `squad-src/.github/skills/python-diagrams/` |

In PowerShell (Windows-first):

```powershell
$skillCandidates = @(
    ".agents/skills/python-diagrams",
    "skills/python-diagrams",
    "squad-src/.github/skills/python-diagrams"
)
$skill = $skillCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
```

## 2. Independent Prerequisite Layers

Verify each prerequisite layer independently so diagnostics identify the exact missing dependency rather than conflating Python package errors with native Graphviz, profile, or icon cache issues:

### Layer A — Python Interpreter and Isolated Virtual Environment

* **Requirement**: Python `3.12.` (`python_version_prefix: "3.12."` in both `azure-diagrams-windows-v1` and `azure-diagrams-ci-v1`) in a dedicated virtual environment (`.venv-diagrams` outside committed source paths) with hash-locked packages installed from `<skill-root>/requirements.txt` via `--require-hashes`:
  * `diagrams==0.25.1`
  * `graphviz==0.20.3`
  * `Pillow==12.3.0`
  * `jsonschema==4.26.0`
  * `defusedxml==0.7.1`
* **Read-only check**:
  ```powershell
  python -c "import diagrams, graphviz, PIL, jsonschema, defusedxml; print('python-packages-ok')"
  ```
* **Consumer remediation (manual, explicit)**:
  ```powershell
  py -3.12 -m venv .venv-diagrams
  .\.venv-diagrams\Scripts\python -m pip install --require-hashes -r "$skill/requirements.txt"
  ```

### Layer B — Native Graphviz `dot` Binary and Fonts

* **Requirement**: Native Graphviz `dot` on `PATH`, matching the active render profile's OS/arch/distro, Graphviz version prefix, format backends (probed directly without fallback), font family, and offline SVG-to-PNG icon converter (`svg_to_png`):
  * **Windows preview/smoke profile (`config/azure-diagrams-windows-v1.json`, `profile_id: "azure-diagrams-windows-v1"`)**: `canonical: false`, `os: "windows"`, `distro: "windows-11"`, `arch: "x86_64"`, `python_version_prefix: "3.12."`, Graphviz `version_prefix: "16."`, `svg_renderer: "svg"`, `png_renderer: "png"`, `fonts.family: "Segoe UI"` (`monospace_family: "Consolas"`, `fallback_family: "DejaVu Sans"`), `svg_to_png`: `{"converter": "msedge-headless", "candidates": ["C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe", "C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe"], "width": 64, "height": 64, "background": "00000000"}`, `png_dpi: 96`, `allow_committed_root_write: false`. Install native Graphviz 16.x via `winget install --id Graphviz.Graphviz -e` (user-run), ensure `C:\Program Files\Graphviz\bin` is on `PATH`, and ensure preinstalled Microsoft Edge (`msedge.exe`) and `Segoe UI` are present (Edge is checked as a runtime prerequisite, never auto-installed). Because `allow_committed_root_write` is `false`, Windows renders require `--scratch <dir>` and never write to committed root paths.
  * **Canonical Linux CI profile (`config/azure-diagrams-ci-v1.json`, `profile_id: "azure-diagrams-ci-v1"`)**: `canonical: true`, `os: "linux"`, `distro: "ubuntu-24.04"`, `arch: "x86_64"`, `python_version_prefix: "3.12."`, Graphviz `version_prefix: "2.43."`, `svg_renderer: "svg:cairo"`, `png_renderer: "png:cairo:gd"`, `fonts.family: "DejaVu Sans"` (`monospace_family: "DejaVu Sans Mono"`), `svg_to_png`: `{"converter": "rsvg-convert", "binary": "rsvg-convert", "apt_package": "librsvg2-bin", "width": 64, "height": 64}`, `png_dpi: 96`, `allow_committed_root_write: true`. Install `graphviz`, `librsvg2-bin`, `fonts-dejavu-core`, and `fontconfig` on Ubuntu 24.04; canonical self-hosted runner provisioning (`[self-hosted, linux, x64, azure-diagrams-canonical]`) remains external platform evidence.
* **Why checked separately**: In `graphviz==0.20.3`, a missing native `dot` binary raises `ExecutableNotFound` at render time rather than `ImportError` at import time (`GRAPHVIZ_DOT_MISSING`, exit `13`), version mismatches fail (`GRAPHVIZ_VERSION_MISMATCH`, exit `13`), missing Cairo/GD or format backends fail `-T<svg_renderer>` / `-T<png_renderer>` smoke checks without fallback (`GRAPHVIZ_BACKEND_UNAVAILABLE`, exit `13`), missing or failed SVG-to-PNG icon converters fail (`SVG_TO_PNG_CONVERTER_MISSING` / `SVG_TO_PNG_CONVERTER_FAILED`, exit `13`), missing configured fonts fail (`FONT_MISSING`, exit `14`), and host OS/arch/distro mismatches fail closed (`RENDER_PROFILE_MISMATCH`, exit `15`).
* **Read-only check**:
  ```powershell
  dot -V
  ```

### Layer C — Official Microsoft V25 Icon Archive and Local Cache

* **Requirement**: Local icon cache prepared from Microsoft's official `Azure_Public_Service_Icons_V25.zip` archive against `config/azure-icons-v25.lock.json`:
  * **Download URL**: `https://arch-center.azureedge.net/icons/Azure_Public_Service_Icons_V25.zip`
  * **Expected Size**: `1,045,239` bytes
  * **Expected Archive SHA-256**: `f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`
  * **License Terms**: Review Microsoft's usage terms at `https://learn.microsoft.com/en-us/azure/architecture/icons/#icon-terms` before downloading or embedding icons in consumer diagrams.
  * **Verified lock and fail-closed digest verification (`member_hashes_verified: true`)**: In `config/azure-icons-v25.lock.json`, the archive size, archive SHA-256, and all 24 official V25 SVG member SHA-256 digests are backfilled and verified offline (`member_hashes_verified: true`). Both `diagram.py icons prepare` and `diagram.py preflight --require-icons` succeed directly when pointed at an explicitly acquired local `Azure_Public_Service_Icons_V25.zip` archive or prepared cache directory. No raw, extracted, or generated icon assets are bundled in the repository, and no `--allow-unverified` option exists (`ICON_HASH_MISMATCH` or `ICON_LOCK_UNVERIFIED`, exit `16`, still fails closed if a lock or cache entry is tampered with).
* **Explicit consumer acquisition and verification (Windows PowerShell)**:
  ```powershell
  $v25Zip = Join-Path $env:LOCALAPPDATA "hve-squad\cache\Azure_Public_Service_Icons_V25.zip"
  $iconCache = ".cache/azure-icons/v25"
  New-Item -ItemType Directory -Force -Path (Split-Path $v25Zip) | Out-Null
  Invoke-WebRequest -Uri "https://arch-center.azureedge.net/icons/Azure_Public_Service_Icons_V25.zip" -OutFile $v25Zip
  $hash = (Get-FileHash -Path $v25Zip -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($hash -ne "f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339") {
      throw "SHA-256 mismatch for Azure_Public_Service_Icons_V25.zip: $hash"
  }
  ```
* **Offline / Air-Gapped / Locked-Down Environments**:
  * Do not attempt outbound network access from restricted workstations or runners.
  * Pre-stage `Azure_Public_Service_Icons_V25.zip` (verified against SHA-256 `f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`) and the wheelhouse matching `<skill-root>/requirements.txt` on an approved internal artifact share or CI cache volume, then pass the local paths via `--archive` and `--cache-dir` / `--icon-cache`.

## 3. CLI Interfaces: Unified `diagram.py` Verifier and Compatibility Wrappers

### Shipped Unified CLI (`<skill-root>/scripts/diagram.py`)

`<skill-root>/scripts/diagram.py` is the authoritative CLI for icon cache preparation, environment preflight, deterministic rendering, and structural/replay verification:

1. **Prepare verified V25 icon cache (`icons prepare`)**:
   ```powershell
   python "$skill/scripts/diagram.py" icons prepare --archive "$v25Zip" --cache-dir .cache/azure-icons-v25 --json
   ```
   * Flags: `--archive <path>` (required), `--cache-dir <dir>` (default `<skill-root>/.cache/azure-icons-v25`), `--json` (uses the verified lock directly; no `--allow-unverified` option exists).
   * Verifies archive size (`1,045,239` bytes), archive SHA-256 (`f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339`), zip-slip safety, all 24 locked per-member 64-hex SHA-256 digests (`member_hashes_verified: true`; `ICON_HASH_MISMATCH` or `ICON_LOCK_UNVERIFIED`, exit `16`, on mismatch), and SVG element/attribute safety before writing `<cache-dir>/<icon_id>.svg`.
2. **Run environment, profile, backend, converter, font, and icon-cache preflight (`preflight`)**:
   ```powershell
   python "$skill/scripts/diagram.py" preflight --profile azure-diagrams-windows-v1 --icon-cache .cache/azure-icons-v25 --require-icons --json
   ```
   * Flags: `--profile <id-or-json-path>` (defaults to `azure-diagrams-windows-v1` on Windows and `azure-diagrams-ci-v1` on Linux), `--icon-cache <dir>` (default `<skill-root>/.cache/azure-icons-v25`), `--require-icons`, `--json`.
   * Checks host OS/arch/distro against the profile, Python `3.12.` and pinned package versions, `dot -V` version prefix (`16.` on Windows; `2.43.` on Ubuntu CI), two-format backend smoke (`svg_renderer` and `png_renderer` without fallback), profile `svg_to_png` converter readiness (`msedge-headless` `msedge.exe` on Windows; `rsvg-convert` on Ubuntu CI; `SVG_TO_PNG_CONVERTER_MISSING` / `SVG_TO_PNG_CONVERTER_FAILED`, exit `13`), configured font availability (`Segoe UI` on Windows; `DejaVu Sans` on Ubuntu CI; `FONT_MISSING`, exit `14`), and (when `--require-icons` is set) all 24 locked V25 SVG cache members.
3. **Render views (`render`)**:
   ```powershell
   # Non-canonical Windows preview render (--scratch is required when allow_committed_root_write is false)
   python "$skill/scripts/diagram.py" render --index docs/architecture/diagram-index.json --workload-root docs/architecture --profile azure-diagrams-windows-v1 --icon-cache .cache/azure-icons-v25 --scratch .tmp/diagrams-preview --json

   # Canonical Linux CI render to committed output paths (views/<id>.svg, views/<id>.png, views/<id>.render.json)
   python "$skill/scripts/diagram.py" render --index docs/architecture/diagram-index.json --workload-root docs/architecture --profile azure-diagrams-ci-v1 --icon-cache .cache/azure-icons-v25 --json
   ```
   * Flags: `(--source <view.diagram.json> | --index <diagram-index.json>)`, `--workload-root <dir>`, `--profile <id-or-json-path>`, `--icon-cache <dir>`, `--scratch [<dir>]`, `--json`.
   * Normalizes XML prologs on scratch `.svg` icons for Graphviz SVG slot detection, rasterizes `64x64` `.png` icons in temporary scratch via the profile converter, writes separate temporary `<diagram_id>.svg.dot` and `<diagram_id>.png.dot` files, sanitizes and inlines SVG vectors so standalone `.svg` outputs contain zero external `<image>` tags, and emits `<view-id>.svg`, `<view-id>.png`, and `<view-id>.render.json` receipt alongside `<view-id>.diagram.json`.
   * Requires a canonical profile (`azure-diagrams-ci-v1`) when `--scratch` is omitted; attempting a committed-root render with `azure-diagrams-windows-v1` fails closed (`NONCANONICAL_RENDER_TARGET`, exit `15`). Requires a prepared V25 icon cache whenever any `azure.*` icon ID appears in the view (`ICON_CACHE_MISSING`, exit `16`, or `ICON_HASH_MISMATCH`, exit `16`). Rejects symlinks in `--source`, `--index`, `--workload-root`, `--scratch`, or output targets (`DIAGRAM_PATH_ESCAPE`, exit `22`).
4. **Verify committed views, freshness receipts, replay parity, and retirements (`check`)**:
   ```bash
   # Full canonical CI check (requires canonical profile, prepared V25 icon cache, committed outputs/receipts, and byte-for-byte replay parity)
   python -B "$skill/scripts/diagram.py" check --index docs/architecture/diagram-index.json --workload-root docs/architecture --profile azure-diagrams-ci-v1 --icon-cache .cache/azure-icons-v25 --base-ref 0123456789abcdef --json

   # Structural-only check for source-only package fixtures (no Graphviz execution required)
   python -B "$skill/scripts/diagram.py" check --index "$skill/templates/app-service/diagram-index.json" --structural-only --allow-missing-outputs --json
   ```
   * Flags: `(--source <view.diagram.json> | --index <diagram-index.json>)`, `--workload-root <dir>`, `--profile <id-or-json-path>`, `--icon-cache <dir>`, `--base-ref <7-64-hex-sha>`, `--structural-only`, `--allow-missing-outputs`, `--json`.
   * Normal `check` verifies schema, WAF/CAF rules (`config/azure-waf-caf-v1.json`), evidence refs, same-directory/same-stem path ownership, symlink containment, orphan views in `views/` (`ORPHAN_DIAGRAM_ARTIFACT`, exit `23`), committed `views/<id>.svg`, `views/<id>.png`, and `views/<id>.render.json` freshness hashes (`$defs.render_receipt`), and byte-for-byte scratch replay under the canonical profile.
   * `--structural-only` validates schema, WAF/CAF rules, evidence refs, orphan views, and committed output/receipt hashes without running Graphviz; `--allow-missing-outputs` is valid only alongside `--structural-only` for source-only package fixtures.
   * `--base-ref` requires `--index` and a 7–64 character hexadecimal commit SHA (`^[0-9a-fA-F]{7,64}$`; non-hex branch names or unresolvable refs fail with `INVALID_BASE_REF`, exit `21`) and verifies that any view removed since `<base-ref>` has a matching entry in `retirements` (`UNDECLARED_VIEW_REMOVAL`, exit `21`).

### Compatibility Wrappers (`verify_installation.py` and `templates/azure-webapp-lld.py`)

* `<skill-root>/scripts/verify_installation.py` delegates directly to `scripts/diagram.py preflight` (defaulting to `azure-diagrams-windows-v1` on Windows and `azure-diagrams-ci-v1` on Linux).
* `<skill-root>/templates/azure-webapp-lld.py` is a thin compatibility wrapper that forwards CLI arguments to `scripts/diagram.py` (defaulting with no arguments to `check --index <skill-root>/templates/app-service/diagram-index.json --structural-only --allow-missing-outputs`).

## 4. Layer-Specific Diagnostics and Status Contract (`ready` / `pending` / `blocked`)

When reporting `diagram_views[*]` in `squad-azure-architect` or capability status in `skills/squad/references/rules/squad-mcp-capability.md`, set `status` using these rules:

| Condition | `status` | `planned_paths` vs. `validated_paths` | Required Fields (`failed_check`, `remediation`, `owner_or_job`) |
|---|---|---|---|
| `docs/architecture/views/<view-id>.diagram.json`, standalone `docs/architecture/views/<view-id>.svg`, `docs/architecture/views/<view-id>.png`, and `docs/architecture/views/<view-id>.render.json` all exist and pass verification in the current run | `ready` | All four paths (`json`, `svg`, `png`, `receipt`) in both `planned_paths` and `validated_paths` | `null` |
| `docs/architecture/views/<view-id>.diagram.json` is written and structurally valid, local canonical rendering is unavailable in the current shell, and an existing authorized canonical CI render job is already configured and named to produce `views/<view-id>.svg`, `views/<view-id>.png`, and `views/<view-id>.render.json` | `pending` | `json` in `validated_paths`; `svg`, `png`, and `receipt` in `planned_paths` only | Name the missing local check (`failed_check`, such as `RENDER_PROFILE_MISMATCH` or `ICON_CACHE_MISSING`), exact render/check command (`remediation`), and the concrete existing job or owner (`owner_or_job`) |
| Any prerequisite or validation check fails (`SKILL_CONFIG_INVALID`, `PYTHON_VERSION_MISMATCH`, `PYTHON_DEPENDENCY_MISSING`, `PYTHON_DEPENDENCY_MISMATCH`, `GRAPHVIZ_DOT_MISSING`, `GRAPHVIZ_VERSION_MISMATCH`, `GRAPHVIZ_BACKEND_UNAVAILABLE`, `SVG_TO_PNG_CONVERTER_MISSING`, `SVG_TO_PNG_CONVERTER_FAILED`, `GRAPHVIZ_RENDER_FAILED`, `FONT_MISSING`, `RENDER_PROFILE_MISMATCH`, `NONCANONICAL_RENDER_TARGET`, `ICON_CACHE_MISSING`, `ICON_HASH_MISMATCH`, `ICON_LOCK_UNVERIFIED`, `DIAGRAM_SCHEMA_INVALID`, `INDEX_VIEW_MISMATCH`, `DIAGRAM_PATH_ESCAPE`, `DUPLICATE_AUTHORITATIVE_SOURCE`, `ORPHAN_DIAGRAM_ARTIFACT`, `UNDECLARED_VIEW_REMOVAL`, `COMMITTED_OUTPUT_MISSING`, `RECEIPT_FRESHNESS_MISMATCH`, `REPLAY_DRIFT_DETECTED`) and no existing authorized canonical render job owns completion | `blocked` | `json` in `validated_paths` if structurally valid on disk; unrendered/invalid `svg`, `png`, and `receipt` targets in `planned_paths` only | Name the specific failed code (`failed_check`), exact user-run setup/render steps (`remediation`), and `"user"` or the responsible role (`owner_or_job`) |

Do not report `pending` when no concrete authorized canonical job or owner exists to complete rendering, and do not silently downgrade a `committed` diagram view to `inline` Mermaid or `drawio` to mask a `blocked` environment.
