<!-- markdownlint-disable-file -->
# RPI Plan: Portable Squads, Federations, and Connectors (#299)

## Task Metadata

* Task ID: `issue-299`
* Task slug: `issue-299-implementation`
* Plan date: `2026-11-30`
* Squad root: [.copilot-tracking/squad/members/issue-299](../)
* Source issue: `microsoft/hve-squad#299` (`[squad] Export and import portable squads, federations, and connectors`)
* Coordinated upstream issue: `microsoft/hve-squad#298` (`[squad] Isolate external connections per session, workspace, and squad`)

## Executive Summary

* Bottom line: Implement a deterministic, versioned portable bundle workflow (`formatVersion: "1.0"`) that exports and imports proven HVE Squad configurations across four scopes (`connector-only`, `single-squad`, `selected-federation-members`, and `complete-federation`) using typed configuration projections, an explicit connector ownership dependency graph sidecar (`connectors/<id>.ownership.json`), a non-executing archive/path/secret validator, an initialization-integrated read-only import preview and conflict mapper, one sealed multi-path apply transaction with content-addressed rollback and byte-equivalent idempotence, Squad Doctor bundle inspection and customization-preserving template migration, bilingual English/French documentation, and packaged Tier 0 / Tier 1 conformance suites.
* Why this matters: Teams can package curated squads, sub-squad slices, full federations, and repository-owned connector implementations once, start new repositories from those bundles without manually re-entering rosters, routes, bindings, packs, naming policies, deliverable roots, or model-routing preferences, and safely upgrade/re-export templates through Squad Doctor while strictly preserving the "no secrets or source authority in portable state" boundary.
* Planning result: **Complete and Ready for Pre-Implementation Council Review** (`architect` and `cost-manager`) for the full this-run executable scope (`P01`–`P07`), with live external provider connection activation explicitly gated behind a fail-closed reference-only adapter until `microsoft/hve-squad#298` lands.
* Confidence and uncertainty: **High confidence** in the repository's existing initialization, federation, promotion, connector registration, pack inventory, ledger, and Doctor contracts ([.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `C1`–`C15`). The only external dependency is `#298`'s concrete provider-binding runtime schema; this plan isolates `#298` behind a strict reference-only adapter (`Test-SquadPortableConnectionBindingRef`) so all bundle, graph, preview, transaction, Doctor, documentation, and conformance work ships cleanly without inventing `#298` runtime authority.

### What You May Not Know

* **A connector `Binding ID` in `team.md` is not a `#298` provider connection**: `Binding ID` binds a squad role (`add` or `replace`) to `connectors/<id>.json`. It can be exported and imported today, whereas a `#298` connection-binding reference identifies an external provider target/auth reference that must remain fail-closed (`unverified-provider-binding`) until validated at the destination.
* **Runtime connector manifests (`1.0`/`1.1`) are closed schemas and do not record file ownership**: `Test-SquadConnectorManifestShape` in [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) rejects unknown properties. Rather than mutating connector `1.0`/`1.1`, builder and registration flows emit a sibling `connectors/<id>.ownership.json` sidecar that declares the connector's dependency graph across drops, examples, runners, runbooks, endpoint agents/workers/orchestrators, skills, and dependency pins.
* **Existing writers own narrow write sets and cannot simply be chained**: `Initialize-Squad.ps1`, `Initialize-SquadFederation.ps1`, `Register-SquadConnector.ps1`, and `SquadBuilder.Common.ps1` each lock and roll back only their own slice. Portable import requires one transaction coordinator (`Import-SquadBundle.ps1`) that locks the target squad/federation root and repository asset destinations together, validates the staged projection and per-member ledgers before publication, and rolls back all owned writes together on failure.
* **Preferences travel, but operational history and human consent never travel**: `Model routing: economy`, external notification channels, pack installations, and `.vscode/mcp.json` changes are represented as portable intent and preflight disclosures in the bundle, but target import always seeds fresh local `state.json`, `consumption.md`, `history/`, and `decisions.md` and requires explicit target-side confirmation before any package install, external notification activation, or economy-mode consent.

## Phase Checklist

### Before

```mermaid
flowchart LR
    accTitle: Before: initialization, connector registration, and Doctor operate only on local catalog and live workspace state
    accDescr: Tests and docs cover separate initialization, connector builder, and Doctor scripts that each validate and write only their own local state slice.
    subgraph verify["`<code>tests/</code> and <code>docs/</code>`"]
        suites["`**<code>tests/tier0/</code> and <code>tests/tier1/</code>**
        changed · P06, P07`"]
        guides["`**<code>docs/</code> and <code>docs/fr/</code>**
        changed · P06`"]
    end
    subgraph entry["`<code>squad-src/.github/skills/squad/scripts/</code> (Entrypoints)`"]
        init["`**<code>Initialize-Squad.ps1</code> and <code>Initialize-SquadFederation.ps1</code>**
        changed · P03, P04`"]
        builder["`**<code>SquadBuilder.Common.ps1</code> and <code>Register-SquadConnector.ps1</code>**
        changed · P02`"]
        doctor["`**<code>Invoke-SquadDoctor.ps1</code>**
        changed · P05`"]
    end
    subgraph refs["`<code>squad-src/.github/skills/squad/references/</code>`"]
        contracts["`**<code>coordinator-init.md</code>, <code>connector-contract.md</code>, and <code>doctor.md</code>**
        changed · P01, P05, P06`"]
        ledger["`<code>Measure-SquadLedger.ps1</code>`"]
    end
    suites -.->|checks| init
    suites -.->|checks| builder
    suites -.->|checks| doctor
    guides -.->|documents| init
    init -->|reads| contracts
    init -->|verifies| ledger
    builder -->|reads| contracts
    doctor -->|verifies| ledger
    classDef changed stroke-width:3px
    class suites,guides,init,builder,doctor,contracts changed
```

### After

```mermaid
flowchart LR
    accTitle: After: portable bundle export, import transactions, and Doctor template migrations share SquadPortability
    accDescr: Initialization, connector builders, and Doctor connect through the new SquadPortability module and scripts to export, validate, preview, atomically import, and migrate portable bundles.
    subgraph verify["`<code>tests/</code> and <code>docs/</code>`"]
        suites["`**<code>tests/tier0/</code> and <code>tests/tier1/</code>**
        validates portable lifecycle
        changed · P06, P07`"]
        guides["`**<code>docs/</code> and <code>docs/fr/</code>**
        documents EN and FR workflows
        changed · P06`"]
    end
    subgraph entry["`<code>squad-src/.github/skills/squad/scripts/</code> (Entrypoints)`"]
        init["`**<code>Initialize-Squad.ps1</code> and <code>Initialize-SquadFederation.ps1</code>**
        accepts approved export projections
        changed · P03, P04`"]
        builder["`**<code>SquadBuilder.Common.ps1</code> and <code>Register-SquadConnector.ps1</code>**
        emits connector ownership sidecars
        changed · P02`"]
        doctor["`**<code>Invoke-SquadDoctor.ps1</code>**
        inspects and migrates bundles and templates
        changed · P05`"]
    end
    subgraph port["`<code>squad-src/.github/skills/squad/scripts/SquadPortability.psm1</code>`
    new module · P01"]
        codec["`**<code>Test-SquadPortableBundle.ps1</code> and <code>SquadPortability.psm1</code>**
        validates archives, paths, and secrets
        new · P01`"]
        export["`**<code>Get-SquadExportPlan.ps1</code> and <code>Export-SquadBundle.ps1</code>**
        projects scopes and packages archives
        new · P02`"]
        import["`**<code>Get-SquadImportPlan.ps1</code> and <code>Import-SquadBundle.ps1</code>**
        previews conflicts and commits transactions
        new · P03, P04`"]
    end
    subgraph refs["`<code>squad-src/.github/skills/squad/references/</code>`"]
        contracts["`**<code>portable-bundle-contract.md</code> and <code>doctor.md</code>**
        defines bundle, sidecar, and migration schemas
        changed · P01, P05, P06`"]
        ledger["`<code>Measure-SquadLedger.ps1</code>`"]
    end
    suites -.->|checks| codec
    suites -.->|checks| export
    suites -.->|checks| import
    suites -.->|checks| doctor
    guides -.->|documents| export
    guides -.->|documents| import
    builder -->|writes ownership graph for| export
    export -->|packages with| codec
    init -->|delegates bundle init to| import
    import -->|validates bundles with| codec
    import -->|verifies target ledgers with| ledger
    doctor -->|inspects and migrates with| codec
    codec -->|enforces| contracts
    classDef new stroke-dasharray: 6 4,stroke-width:2px
    classDef changed stroke-width:3px
    class port,codec,export,import new
    class suites,guides,init,builder,doctor,contracts changed
```

Key: arrows point from a part to what it uses; dotted arrows, tests and docs; dashed border, new; thick border, changed; each tag names the phases that make the change.

`SquadPortability.psm1` and `Test-SquadPortableBundle.ps1` establish the closed bundle contract, archive/path guards, and secret scanner enforced against `portable-bundle-contract.md` (P01). `SquadBuilder.Common.ps1` and `Register-SquadConnector.ps1` emit connector ownership sidecars consumed by `Get-SquadExportPlan.ps1` and `Export-SquadBundle.ps1` (P02), while `Initialize-Squad.ps1` and `Initialize-SquadFederation.ps1` delegate bundle-backed initialization to `Get-SquadImportPlan.ps1` and `Import-SquadBundle.ps1` (P03, P04). `Invoke-SquadDoctor.ps1` inspects bundles and migrates templates for deterministic re-export (P05), backed by bilingual documentation in `docs/` and `docs/fr/` (P06) and conformance suites in `tests/tier0/` and `tests/tier1/` (P06, P07).

<!-- rpi:phase id=P01 -->
### [ ] P01: Closed Bundle Manifest, Archive Validator, and Secret/Path Guardrails

Goals:
* Establish the normative portable bundle specification (`formatVersion: "1.0"`), canonical digest calculation, non-executing ZIP archive validator, cross-platform path/reparse-point canonicalization, and positive-allowlist secret/machine-path scanner so every downstream export, import, and Doctor command operates on a single fail-closed trust boundary.

Dependencies:
* None

Changes in the map: adds the new `SquadPortability.psm1` module and `Test-SquadPortableBundle.ps1` validator (`codec` in `port`), and adds `portable-bundle-contract.md` (`contracts` in `refs`).

<!-- rpi:task id=P01-T01 -->
#### [ ] P01-T01: Author the normative portable bundle and connector ownership contract

Goals:
* Define the closed schema, canonical serialization rules, compatibility matrix, archive bounds, and `#298` connection-binding reference adapter specification in `squad-src/.github/skills/squad/references/portable-bundle-contract.md`.

Requirements:
* `FR-001`, `FR-004`, `FR-010`, `FR-015`, `NFR-001`, `NFR-002`, `NFR-004`, `AC-01`, `AC-04`, `AC-09`, `AC-11`.
* Research `C4`, `C5`, `C6`, `C11`, `W1`, `W2`, `W3`, `W4`, `D1`, `D3`, `D5`.
* The manifest contract (`squad-bundle.json` at archive root) must be closed (rejecting unknown or duplicate JSON keys) and conform to the following binding structure:

```json
{
  "formatVersion": "1.0",
  "producer": {
    "product": "hve-squad",
    "version": "0.22.0",
    "surfaceSchemas": {
      "squadState": "1.4",
      "federationState": "1.3",
      "connectorManifest": "1.1",
      "connectorOwnership": "1.0"
    }
  },
  "exportId": "sha256:<64-lower-hex-canonical-content-digest>",
  "exportedAtUtc": "2026-11-30T00:00:00Z",
  "objectKind": "connector-only | single-squad | selected-federation-members | complete-federation",
  "scope": {
    "sourceTopology": "single-squad | federation",
    "selectedMembers": ["<member-slug>"],
    "connectorPolicy": "none | all | named",
    "selectedConnectors": ["<connector-id>"],
    "connectorDepth": "metadata-only | drops-and-examples | runner-and-runbook | agents-and-skills | full-graph",
    "statePolicy": "config-only | redacted-examples-runbooks | migrations | redacted-audit-attachment",
    "dependencyPolicy": "reference-by-pin | vendor-eligible-repo-owned"
  },
  "compatibility": {
    "minSquadVersion": "0.22.0",
    "maxSquadVersion": "1.x",
    "migrationFloor": "1.0",
    "migrationCeiling": "1.0",
    "requiredCapabilities": ["powershell-7", "deterministic-init"],
    "supportedHosts": ["cli", "vscode", "app"],
    "connectionIsolationContract": "none | reference-only-298-pending | isolate-298-v1"
  },
  "migrationProvenance": {
    "sourceFormatVersion": "1.0",
    "sourceSquadVersion": "0.22.0",
    "targetSquadVersion": "0.22.0",
    "appliedMigrationIds": [],
    "migratedAtUtc": null
  },
  "projection": {
    "profile": "<profile-id-or-unknown>",
    "namingPolicy": "<naming-policy-or-unknown>",
    "modelRouting": "off | economy | ranked | manual",
    "economyRequiresTargetConsent": false,
    "packs": ["<pack-id>"],
    "federation": null,
    "members": [],
    "connectors": [],
    "connectionBindingRefs": [],
    "notificationDeclarations": []
  },
  "dependencies": {
    "externalRefs": [],
    "hostNativeResources": [],
    "mcpRequirements": []
  },
  "pathRemapRules": [],
  "inventory": [
    {
      "archivePath": "payload/...",
      "sourceRelativePath": "...",
      "destinationRole": "squad-config | member-config | connector-manifest | connector-ownership | connector-drop-guidance | connector-example | connector-runner | connector-runbook | endpoint-agent | worker-agent | orchestrator-agent | connector-skill | supporting-script | redacted-audit",
      "contentClass": "json | markdown | yaml | powershell | text",
      "ownerScope": "root | member:<slug> | connector:<id> | shared",
      "inclusionReasons": ["..."],
      "redistributionClass": "repo-owned-redistributable | template-generated",
      "license": "MIT | consumer-owned",
      "byteSize": 0,
      "sha256": "<64-lower-hex>"
    }
  ],
  "provenance": {
    "signatureScheme": "none",
    "signature": null,
    "publisherHint": null,
    "trustLevel": "unsigned-content-addressed"
  }
}
```

Details:
* Document that `exportId` is computed over the canonical UTF-8 JSON representation of `squad-bundle.json` with `exportId`, `exportedAtUtc`, and `provenance.signature` normalized to empty/null, and with all map keys and `inventory` entries sorted ordinally (`[System.StringComparer]::Ordinal`), while preserving the semantic array order of `routing` and `metaRouting` rules.
* Specify the closed `connectors/<id>.ownership.json` sidecar schema (`schemaVersion: "1.0"`) so `connectors/<id>.json` (`1.0`/`1.1`) remains untouched.
* Specify the `#298` connection-binding reference object (`bindingRefId`, `connectorId`, `ownerScope`, `providerKind`, `logicalTarget`, `authReferenceName`, `isolationScope`, `status: "reference-only-298-pending"`), prohibiting any secret value, token, header, webhook URL, or runtime snapshot/session cache.
* Add the reference entry to [squad-src/.github/skills/squad/references/00-index.md](../../../../../squad-src/.github/skills/squad/references/00-index.md).

References:
* [squad-src/.github/skills/squad/references/entry-schemas.md](../../../../../squad-src/.github/skills/squad/references/entry-schemas.md): closed state schema conventions.
* [squad-src/.github/skills/squad/references/connector-contract.md](../../../../../squad-src/.github/skills/squad/references/connector-contract.md): connector 1.0/1.1 transport contract and private state exclusions.
* [squad-src/.github/skills/squad/references/00-index.md](../../../../../squad-src/.github/skills/squad/references/00-index.md): skill reference index.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 3 and Finding 4 under `## Findings` define the closed manifest and ownership sidecar requirements.

Dependencies:
* None

<!-- rpi:task id=P01-T02 -->
#### [ ] P01-T02: Implement SquadPortability.psm1 and Test-SquadPortableBundle.ps1 for archive, path, and secret validation

Goals:
* Implement the core validation, canonical hashing, bounded ZIP inspection, path canonicalization, and secret/machine-path scanning functions in `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` and expose read-only bundle validation through `squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1`.

Requirements:
* `FR-001`, `FR-004`, `FR-009`, `FR-010`, `NFR-001`, `NFR-002`, `NFR-003`, `NFR-004`, `AC-01`, `AC-04`, `AC-09`.
* Research `C5`, `C6`, `C10`, `W1`, `W3`, `W4`, `D1`, `D5`.
* Enforce the following deterministic archive and content bounds before extracting any entry to disk:
  * Max compressed archive size: `25 MiB` (`26214400` bytes); max `squad-bundle.json` size: `1 MiB` (`1048576` bytes); max single entry inflated size: `5 MiB` (`5242880` bytes); max total inflated size: `50 MiB` (`52428800` bytes); max entry count: `512`; max per-entry and total expansion ratio: `25:1`; max relative path length: `240` chars; max path depth: `16` segments.
  * Reject any entry with absolute paths, leading `/` or `\`, backslash separators in ZIP entry names, drive letters (`C:`), UNC prefixes (`\\`), `.` or `..` segments, colon/ADS (`:`), trailing dots or spaces on any segment, ASCII control characters (`0x00`–`0x1F`, `0x7F`), Windows reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `LPT1`–`LPT9`, case-insensitive, bare or with extensions like `aux.json`), duplicate normalized paths under Unicode NFC + invariant lowercase folding, or file-vs-directory prefix collisions (`a/b` and `a/b/c`).
  * Reject non-regular ZIP entries, Unix symlink mode bits (`(ExternalAttributes -shr 16) -band 0xF000 -eq 0xA000`), Windows reparse-point attributes (`ExternalAttributes -band 0x0400`), encrypted entries, unsupported compression methods, undeclared archive entries not in `inventory`, and missing `inventory` entries.
  * Stream each entry in bounded chunks to verify exact inflated byte length, SHA-256 digest, UTF-8 decoding (without BOM requirement, rejecting invalid UTF-8 or binary payloads), and secret/path safety before any extraction.

Details:
* Generalize the closed-schema key and duplicate-key checks from `Get-ClosedSchemaIssuesLocal` and secret/reparse-point helpers in [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1).
* Build `Test-SquadPortableContentSafety` in `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` to detect:
  * PEM/OpenSSH private keys, GitHub/ADO/AWS/Slack/OpenAI/Azure token patterns, Bearer/Basic `Authorization` headers, `AccountKey=`/`SharedAccessSignature=`/`sig=` signed URLs and connection strings, webhook URLs (`hooks.slack.com`, `webhook.office.com`, `logic.azure.com`), `.env` credential assignments, and high-entropy secret assignments on sensitive key names (`secret`, `token`, `password`, `apiKey`, `clientSecret`, `connectionString`, `webhookUrl`).
  * Embedded absolute local machine paths (`C:\Users\...`, `/Users/...`, `/home/...`, `\\?\...`, `\\server\share`) and forbidden operational filenames (`*.request.json`, `*.result.json`, `*.snapshot.json`, `.squad-connector/*`, `*.lock`, `state.json` raw copy, `consumption.md` raw copy, `history/*.md` raw copy).
  * Return sanitized findings (`code`, `severity`, `archivePath`, `lineNumber`, `ruleId`, `message`, `canOverrideAsFalsePositive`) that never echo the matched secret value. Real private keys, known token prefixes, signed URLs, symlinks/reparse points, and out-of-root paths must have `canOverrideAsFalsePositive: false`.
* Never invoke `Invoke-Expression`, `&`, `.`, script blocks, or network fetches during `Test-SquadPortableBundle.ps1`.
* Run `Invoke-ScriptAnalyzer -Path squad-src/.github/skills/squad/scripts/SquadPortability.psm1,squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1 -Settings PSScriptAnalyzerSettings.psd1`.

References:
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1): `Get-ClosedSchemaIssuesLocal`, `Test-ConnectorSecretLocal`, and `Test-ConnectorReparsePointInChainLocal` precedents.
* [squad-src/.github/skills/squad/scripts/Test-SquadConnectorManifest.ps1](../../../../../squad-src/.github/skills/squad/scripts/Test-SquadConnectorManifest.ps1): read-only validator CLI return-shape precedent.
* [PSScriptAnalyzerSettings.psd1](../../../../../PSScriptAnalyzerSettings.psd1): repository PowerShell lint rules.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 4 under `## Findings` details pre-extraction archive, path, and secret checks.

Dependencies:
* `P01-T01`

<!-- rpi:phase id=P02 -->
### [ ] P02: Connector Ownership Graph Sidecar and Multi-Scope Export Engine

Goals:
* Make connector asset ownership explicit through a declared dependency graph sidecar (`connectors/<id>.ownership.json`) and implement the read-only export planner (`Get-SquadExportPlan.ps1`) and deterministic archive packager (`Export-SquadBundle.ps1`) across all four export scopes and five connector implementation depth tiers.

Dependencies:
* `P01`

Changes in the map: updates `SquadBuilder.Common.ps1` and `Register-SquadConnector.ps1` (`builder` in `entry`) and adds `Get-SquadExportPlan.ps1` and `Export-SquadBundle.ps1` (`export` in `port`).

<!-- rpi:task id=P02-T01 -->
#### [ ] P02-T01: Emit and validate connector ownership sidecars in builder and registration workflows

Goals:
* Extend connector scaffolding and registration so every scaffolded or registered connector produces or validates a deterministic `connectors/<id>.ownership.json` dependency graph sidecar without altering the closed runtime `connectors/<id>.json` (`1.0`/`1.1`) manifest.

Requirements:
* `FR-003`, `FR-004`, `FR-011`, `NFR-001`, `NFR-005`, `AC-03`, `AC-04`, `AC-11`.
* Research `C5`, `C6`, `C7`, `W5`, `W8`, `D1`.
* `connectors/<id>.ownership.json` must conform to the following closed contract:

```json
{
  "schemaVersion": "1.0",
  "connectorId": "<id>",
  "manifestPath": ".copilot-tracking/squad/connectors/<id>.json",
  "ownerScope": "root | member:<slug>",
  "nodes": [
    {
      "nodeId": "runner:<id>",
      "path": "scripts/Run-<id>-Connector.ps1",
      "role": "connector-runner",
      "minDepth": "runner-and-runbook",
      "required": true,
      "redistributionClass": "repo-owned-redistributable",
      "license": "MIT",
      "sha256": "<64-lower-hex>"
    }
  ],
  "edges": [
    {
      "from": "manifest:<id>",
      "to": "runner:<id>",
      "relationship": "invokes-runner",
      "required": true
    }
  ],
  "externalDependencies": [],
  "connectionBindingRefs": []
}
```

Details:
* Update `Get-SquadConnectorScaffoldPlan` and `Get-SquadExternalEndpointScaffoldPlan` in [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1), plus [squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1) and [squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1), to include `connectors/<id>.ownership.json` in the scaffold plan with exact nodes and edges for:
  * `metadata-only`: `connectors/<id>.json`, `connectors/<id>.ownership.json`, and `team.md`/`routing.md` binding rows.
  * `drops-and-examples`: adds `.connector-drops/<id>/README.md` and non-runtime `*.example.json` files while explicitly excluding `*.request.json`, `*.result.json`, `*.snapshot.json`, `.squad-connector/`, and `*.lock`.
  * `runner-and-runbook`: adds `scripts/Run-<id>-Connector.ps1` and `docs/<id>-connector-runbook.md` (plus endpoint runbooks).
  * `agents-and-skills`: adds declared endpoint agents, worker agents, orchestrators under `.github/agents/`, and connector-owned skills under `.github/skills/`.
  * `full-graph`: adds all transitive declared `supporting-script` nodes, external dependency pins, and `#298` connection-binding references reachable in `connectors/<id>.ownership.json`.
* Update [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1) to validate `connectors/<id>.ownership.json` when present (or accept `-OwnershipPath` / `-GenerateOwnershipSidecar` for legacy connectors with explicit operator classification rather than directory globbing).
* Add `Resolve-SquadConnectorOwnershipGraph` to `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` to traverse selected connectors at the requested depth, verify node reachability and file SHA-256 digests, deduplicate shared nodes across multiple selected connectors (combining all `inclusionReasons`), and fail closed if an edge points to an unselected connector's private mailbox/output root or an undeclared file.

References:
* [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1): `Get-SquadConnectorScaffoldPlan` and `Get-SquadExternalEndpointScaffoldPlan`.
* [squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1): connector builder entrypoint.
* [squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1): external endpoint builder entrypoint.
* [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1): deterministic connector registration transaction.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 3 under `## Findings` establishes why connector ownership requires a sidecar graph rather than runtime manifest fields or filename guessing.

Dependencies:
* `P01-T01`, `P01-T02`

<!-- rpi:task id=P02-T02 -->
#### [ ] P02-T02: Implement Get-SquadExportPlan.ps1 and Export-SquadBundle.ps1 across all four scopes

Goals:
* Implement the read-only export preview (`squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1`) and deterministic bundle writer (`squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1`) for `connector-only`, `single-squad`, `selected-federation-members`, and `complete-federation` scopes.

Requirements:
* `FR-002`, `FR-003`, `FR-004`, `FR-005`, `FR-011`, `NFR-001`, `NFR-002`, `NFR-005`, `AC-01`, `AC-02`, `AC-03`, `AC-04`, `AC-05`, `AC-11`.
* Research `C1`, `C2`, `C3`, `C4`, `C9`, `C11`, `W1`, `D1`, `D4`, `D5`.
* `Get-SquadExportPlan.ps1` must remain strictly read-only and enforce scope isolation:
  * `connector-only`: exports exactly one connector manifest, its ownership sidecar, its `team.md` binding row and affected `routing.md` rows, and the selected depth closure from `Resolve-SquadConnectorOwnershipGraph`.
  * `single-squad`: exports effective `team.md` and `routing.md` projection, active `Packs:`, allowlisted initialization provenance (`profile`, `namingPolicy`, `modelRouting`) from `decisions.md`, non-secret notification channel declarations from `notifications.md`, and `none`/`all`/`named` connectors belonging to that squad. When a connector is excluded: if its binding mode was `replace`, restore the internal role row; if its binding mode was `add`, remove the additive role and block export if any remaining route still targets that removed role unless the operator updates or excludes the orphaned route.
  * `selected-federation-members`: slices `federation.md` and `meta-routing.md` to the selected member slugs, preserves alignment metadata so the slice can import either as a standalone squad (when 1 member is selected) or as a new/additive federation slice, and checks for cross-member route or connector references to unselected sibling members (surfacing them as explicit externalized requirements or blocking until resolved, never copying unselected sibling state).
  * `complete-federation`: exports root `federation.md`, ordered `meta-routing.md`, and every registered in-repository member's effective configuration and selected connectors; rejects `Kind=repo` members as unsupported in v1.
  * State policy defaults to `config-only` (excluding `state.json` runtime counters/overrides, `history/`, `consumption.md`, session journals, `.squad-connector/`, `*.request.json`, `*.result.json`, `*.snapshot.json`, and lock files). Explicit opt-in flags control `redacted-examples-runbooks`, `migrations`, and `redacted-audit-attachment` (which exports only allowlisted, secret-scanned summary metadata as an inert attachment under `payload/audit/`, never executable or replayable history).
  * Dependency policy defaults to `reference-by-pin` (recording pack/plugin/skill pins from `Get-SquadPackResourceInventory` and `apm.yml`, host-native resource requirements, and consumer-owned `.vscode/mcp.json` server declarations without copying external packages or host MCP files) and allows `vendor-eligible-repo-owned` only for files classified as `repo-owned-redistributable` with explicit license/provenance metadata.

Details:
* Any secret finding, embedded machine path, external path outside the repository, symlink/reparse point, oversized file, or unresolved required dependency edge sets `canExport: false` in the preview plan until excluded or resolved.
* `Export-SquadBundle.ps1` requires `-PlanPath` (or inline parameters with `-ExpectedPlanHash`) and `-Confirmed`, re-verifies every included source file's SHA-256 hash and non-reparse status before writing, writes entries in ordinal `archivePath` order with normalized ZIP entry timestamps (`1980-01-01T00:00:00Z`) and fixed file permissions (`0644`), and runs `Test-SquadPortableBundle.ps1` on the written archive before moving it into the destination path.

References:
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1): `Get-SquadPackResourceInventory`, `Get-SquadFederationSnapshot`, and roster/route parsers.
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1): `Get-SquadConnectorRosterState` and `Get-ConnectorBindingIssuesLocal`.
* [apm.yml](../../../../../apm.yml): dependency pins.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 1, Finding 2, and Finding 6 under `## Findings` define effective configuration projection, scope boundaries, and dependency policies.

Dependencies:
* `P02-T01`

<!-- rpi:phase id=P03 -->
### [ ] P03: Import Preview, Path Remapping, Conflict Resolution, and Preflight Disclosures

Goals:
* Provide a complete read-only import preview (`Get-SquadImportPlan.ps1`) and initialization integration (`Get-SquadInitContext.ps1`, `Get-SquadFederationInitPlan.ps1`) that validates a bundle before extraction, maps paths and topologies to the target repository, detects file and identity conflicts, evaluates pack/MCP/host preflight and `#298` connection-binding references, and isolates only genuinely unresolvable target-specific inputs.

Dependencies:
* `P01`, `P02`

Changes in the map: adds `Get-SquadImportPlan.ps1` (`import` in `port`) and updates `Initialize-Squad.ps1` and `Initialize-SquadFederation.ps1` companion planning entrypoints (`init` in `entry`).

<!-- rpi:task id=P03-T01 -->
#### [ ] P03-T01: Implement Get-SquadImportPlan.ps1 for topology projection, typed path remapping, and conflict detection

Goals:
* Build `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1` to validate an archive without extraction, map the bundle projection onto a fresh or existing target repository, and produce an immutable, hash-pinned conflict and remap plan.

Requirements:
* `FR-006`, `FR-007`, `FR-009`, `FR-011`, `NFR-002`, `NFR-003`, `NFR-005`, `AC-06`, `AC-07`, `AC-08`, `AC-11`.
* Research `C1`, `C2`, `C3`, `C5`, `C7`, `C12`, `W1`, `D1`, `D2`, `D4`.
* Support the following source-to-target topology projections without asking the consumer to re-enter roster, routes, bindings, packs, member names, deliverable roots, or model-routing choices:
  * `single-squad` -> fresh standalone squad root (default `.copilot-tracking/squad/`) or additive new member under an existing federation (`.copilot-tracking/squad/members/<slug>/`).
  * `selected-federation-members` (1 member) -> fresh standalone squad root OR additive member in a new/existing federation.
  * `selected-federation-members` (N members) -> fresh federation root OR additive members in an existing federation (never merging distinct sub-squad rosters into one flat `team.md`).
  * `complete-federation` -> fresh federation root (or explicit additive member merge when `-AllowAdditiveFederationMerge` is selected).
  * `connector-only` -> additive binding into an explicitly named compatible target squad or federation member (or staged unbound connector asset when `-StageUnbound` is specified).
* Enforce typed path remapping and collision rules:
  * Rebase `.copilot-tracking/squad/...` and `.copilot-tracking/squad/members/<slug>/...` deliverable roots, connector `manifestPath`, and `.connector-drops/<id>/` roots to match the target topology using field-scoped table/JSON remapping (adapting `ConvertTo-SquadPromotionTeam` in [squad-src/.github/skills/squad/scripts/SquadPromotion.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1)).
  * Preserve repository-relative `docs/` and `outputs/` deliverable roots without copying source deliverable artifacts.
  * Scan declared runner scripts (`scripts/Run-<id>-Connector.ps1`) for hard-coded source squad root paths; if a customized runner contains a non-parameterized source root path that cannot be remapped deterministically, record a targeted `runner-path-conflict` item requiring operator confirmation or parameter binding.
  * Disallow ancestor/descendant overlap across unrelated member roots, connector drop roots, and deliverable roots.
  * Prevent any imported roster row or connector binding from targeting or replacing protected governance roles (`coordinator`, `scribe`, `council-critic`, `council-arbiter`) or bypassing the Impactful-Action Gate (`Assert-NoProtectedGovernanceBinding`).
  * Classify every planned target path against the current workspace baseline:
    * `absent`: target file does not exist (`baselineSha256: null`).
    * `exact-match-reuse`: target file exists and its SHA-256 matches the planned post-remap bytes (`action: "reuse"`).
    * `additive-state-merge`: target `team.md`, `routing.md`, `federation.md`, or `meta-routing.md` exists and an explicit additive mode (`-ImportMode Additive`) was requested; computes exact non-destructive row additions and rejects any row overwrite.
    * `conflict-requires-resolution`: target file or connector ID exists with differing bytes or incompatible bindings; blocks apply unless resolved via `-ConflictResolutions` (`skip-optional`, `rename-connector`, `rebind-path`, or `abort`).

Details:
* Extend [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1) and [squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1) with optional `-FromBundlePath <string>` and `-ImportOptionsPath <string>` parameters that delegate to `Get-SquadImportPlan.ps1`, so CLI, App, and VS Code Squad Studio (`squad-initializer.mjs`) share the same deterministic backend.

References:
* [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1): single-squad init context entrypoint.
* [squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1): federation init plan entrypoint.
* [squad-src/.github/skills/squad/scripts/SquadPromotion.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1): `ConvertTo-SquadPromotionTeam` field-scoped root remapping precedent.
* [squad-src/.github/skills/squad/references/connector-role-modes.md](../../../../../squad-src/.github/skills/squad/references/connector-role-modes.md): protected governance roles and binding rules.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 1, Finding 2, and Finding 5 under `## Findings` cover init extension, path remapping, and conflict policy.

Dependencies:
* `P01-T02`, `P02-T02`

<!-- rpi:task id=P03-T02 -->
#### [ ] P03-T02: Implement pack/MCP/host preflight disclosure and the #298 connection-binding reference adapter

Goals:
* Integrate read-only pack, plugin, skill, host-native resource, model-routing, and MCP preflight checks plus the fail-closed `#298` connection-binding reference adapter into `Get-SquadImportPlan.ps1`.

Requirements:
* `FR-005`, `FR-007`, `FR-012`, `FR-015`, `NFR-004`, `NFR-005`, `AC-05`, `AC-06`, `AC-07`, `AC-11`.
* Research `C4`, `C11`, `C12`, `W1`, `W2`, `W6`, `W9`, `D2`, `D3`, `D4`.
* Preflight must evaluate and disclose without performing any write or package installation:
  * **Pack and skill resources**: call `Get-SquadPackResourceInventory` in [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) across all required packs; classify each resource as `installed-verified-pin`, `installed-unverified-pin` (present on disk/host list without version proof), `missing-installable` (with registry install command, package/version/source, license, prerequisites, network requirement, and `restartRequired: true`), or `host-native-missing` (cannot be installed by script; requires host capability). Deduplicate shared pack resources across federation members while preserving per-member attribution.
  * **MCP server requirements**: compare bundle `dependencies.mcpRequirements` against `.vscode/mcp.json` (read-only if present) and [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json); emit consumer-owned setup instructions and required server names without ever writing `.vscode/mcp.json` or exporting/importing credentials.
  * **Model routing and local consent**: verify Manual or `ranked` model IDs against `-AvailableModels` when supplied; if a configured model is unavailable on the target host, surface an isolated `unresolvedTargetInputs` entry (`model-unavailable`) rather than silently substituting a model. If the bundle declares `modelRouting: "economy"`, set `requiresEconomyConsent: true` so the target operator explicitly confirms Economy mode locally (`Research C4, D4`). If the bundle declares non-secret notification routing, keep remote notifications disabled until target `SQUAD_WEBHOOK_URL` and local notification consent are provided.
  * **`#298` connection-binding reference adapter (`Test-SquadPortableConnectionBindingRef`)**:
    * Validate each entry in `projection.connectionBindingRefs` against the closed reference schema (`bindingRefId`, `connectorId`, `ownerScope`, `providerKind`, `logicalTarget`, `authReferenceName`, `isolationScope`).
    * Check whether a `#298` provider-isolation resolver is registered in the runtime. In this run (where `#298` is not yet shipped), classify every provider binding reference as `status: "blocked-on-298"` (when runtime external provider dispatch is required) or `status: "reference-recorded-inactive"` (when staged as inactive configuration metadata), never infer a default host account or adopt ambient `az`/`gh` global session state, and emit an explicit compatibility warning in the import preview.

Details:
* Ensure `unresolvedTargetInputs` in the preview JSON contains only unresolved target-specific items (`connectionBindingTarget`, `connectorIdCollision`, `deliverableRootCollision`, `missingModelReplacement`, `economyModeConsent`, `notificationChannelConsent`), each with `inputId`, `prompt`, `choices`, `default`, and `blocking: true|false`.
* Compute `previewHash` (`sha256:<hex>`) over the canonical JSON of the resolved import plan, including `exportId`, target path mappings, baseline file SHA-256 digests, conflict resolutions, migration IDs, and resolved target inputs.

References:
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1): `Get-SquadPackResourceInventory` and `Assert-SquadPackResourceDecisions`.
* [squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1](../../../../../squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1): `ConvertTo-SquadPackInstallSteps` and installation disclosure fields.
* [squad-src/.github/skills/squad/mcp.template.json](../../../../../squad-src/.github/skills/squad/mcp.template.json): consumer-owned MCP template.
* [squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md](../../../../../squad-src/.github/instructions/squad/squad-mcp-capability.instructions.md): consumer-owned MCP write rule.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 6 and Finding 7 under `## Findings` define pack/MCP preflight and the `#298` adapter boundary.

Dependencies:
* `P03-T01`

<!-- rpi:phase id=P04 -->
### [ ] P04: Atomic Multi-Path Import Transaction, Rollback, Receipts, and Idempotence

Goals:
* Implement the sealed import transaction coordinator (`Import-SquadBundle.ps1`) and wire it into `Initialize-Squad.ps1` and `Initialize-SquadFederation.ps1` so approved imports apply atomically across squad/federation state and selected repository assets, roll back all owned writes on failure, emit reproducible receipts, and no-op deterministically on byte-equivalent re-imports.

Dependencies:
* `P03`

Changes in the map: adds `Import-SquadBundle.ps1` (`import` in `port`) and updates `Initialize-Squad.ps1` and `Initialize-SquadFederation.ps1` (`init` in `entry`).

<!-- rpi:task id=P04-T01 -->
#### [ ] P04-T01: Implement Import-SquadBundle.ps1 with multi-root locking, staged validation, and journaled rollback

Goals:
* Create `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` to execute an approved import preview plan (`-PlanPath`, `-ExpectedPreviewHash`, `-Confirmed`) as one coordinated transaction across squad/federation roots and repository-owned connector/agent/skill/script paths.

Requirements:
* `FR-006`, `FR-008`, `FR-013`, `FR-014`, `NFR-003`, `NFR-006`, `AC-06`, `AC-07`, `AC-08`, `AC-12`.
* Research `C1`, `C3`, `C7`, `C8`, `C9`, `C10`, `W1`, `D2`.
* The import transaction and receipt contract must enforce the following sequence and receipt schema:
  1. **Pre-transaction idempotence short-circuit**: Before creating staging directories or touching any state/history/ledger file, check whether the target projection already satisfies `ExpectedPreviewHash` (all planned owned files exist at their mapped paths with post-image SHA-256 hashes matching the plan, and target `team.md`/`routing.md`/`federation.md`/`meta-routing.md` contain the exact projected rows). If satisfied, return `status: "no-op"` with the existing receipt reference and zero file writes.
  2. **Ordered cooperative locks**: Acquire `hve-squad-handoff-...` writer locks in deterministic order: federation root (if applicable) -> sorted member roots -> repository-asset lock (`hve-squad-handoff-repo-assets-<hash>`).
  3. **Baseline and TOCTOU revalidation**: Re-run `Test-SquadPortableBundle.ps1` on the archive (verifying `exportId`), verify `previewHash`, re-check every target path's baseline SHA-256 (`absent` or `present` digest), and verify `Test-ConnectorReparsePointInChainLocal` across every target ancestor chain. Any mismatch aborts with `status: "stale-preview"` before any write.
  4. **Private same-volume staging and fresh local state seeding**: Stage all bundle payload files and generated projections in a private temp directory on the same volume (`<target-parent>/.squad-import-stage-<guid>`). Seed fresh target `state.json` (`1.4` squad / `1.3` federation), `consumption-rates.md`, empty `consumption.md`, default disabled `notifications.md` (carrying only non-secret channel metadata), `decisions.md` (with `## Initialization <timestamp>` and `## Portable Import <timestamp>` entries recording `exportId`, `previewHash`, and `migrationProvenance`), and `history/Squad Scribe.md`. Never copy source turns, run IDs, escalations, session journals, or source approval verdicts.
  5. **Pre-publication validation**: Validate staged `team.md`, `routing.md`, `federation.md`, `meta-routing.md`, `connectors/<id>.json`, and `connectors/<id>.ownership.json`, and run [squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1](../../../../../squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1) `-Check` on every staged squad/member root.
  6. **Journaled publication and read-back verification**: Record a transaction journal in the stage directory with content-addressed backups for any additive files (`team.md`, `routing.md`, `federation.md`, `meta-routing.md`). Use directory move for fresh squad/member roots where possible; for repository-owned assets (`.github/agents/`, `.github/skills/`, `scripts/`, `docs/`, `.connector-drops/`), write new files with `[System.IO.FileMode]::CreateNew` (or skip when `exact-match-reuse`), and verify read-back SHA-256 digests under the lock.
  7. **Post-publication Doctor and ledger verification**: Run `Invoke-SquadDoctor.ps1` (treating `unverified` host agent inventory as non-blocking warning while treating any structural/schema/ledger failure as a blocking transaction error) and `Measure-SquadLedger.ps1 -Check` across all live roots.
  8. **Deterministic rollback on failure**: If any step in 4–7 fails or throws, roll back in reverse journal order: restore backed-up additive files only if their current on-disk bytes still match the transaction's written digest (never overwriting a concurrent external human edit), delete newly created files whose on-disk bytes match the transaction's written digest, remove newly created empty parent directories, and write a diagnostic rollback receipt.

```json
{
  "receiptVersion": "1.0",
  "status": "applied | no-op | rolled-back",
  "exportId": "sha256:<64-lower-hex>",
  "previewHash": "sha256:<64-lower-hex>",
  "appliedAtUtc": "2026-11-30T12:00:00Z",
  "selectedScope": {},
  "mappedFiles": [
    {
      "archivePath": "payload/...",
      "targetRelativePath": "...",
      "action": "created | reused | additive-updated | skipped | rolled-back",
      "baselineSha256": null,
      "finalSha256": "<64-lower-hex>"
    }
  ],
  "conflictsAndSkips": [],
  "appliedMigrations": [],
  "validation": {
    "ledgerCheck": "passed",
    "doctorStatus": "healthy | healthy-with-unverified-host-inventory | failed"
  },
  "externalDependencies": {
    "packInstallExecuted": false,
    "installedResources": [],
    "nonRollbackableResidue": []
  }
}
```

Details:
* Store receipts under `<squadRoot>/imports/<exportIdShort>-<previewHashShort>-receipt.json` (and rollback receipts under `<squadRoot>/imports/<timestamp>-rollback.json`, or in the caller-supplied `-ReceiptPath` when a fresh root roll-back removes `<squadRoot>`).
* Support deterministic failure injection in tests via `-TestFailAtStage <AfterStage|AfterStatePublish|AfterRepoAssetWrite|AfterDoctorCheck>` (following the precedent in [squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Promote-SquadFederation.ps1) and [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1)).
* Keep external pack resource installation outside the file transaction: if `-InstallApprovedPacks` is explicitly passed alongside `-ApprovedPackDecisionsPath`, invoke [squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1](../../../../../squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1) `-Confirmed` only after the file transaction commits (or record any partial installer side effects in `externalDependencies.nonRollbackableResidue`).

References:
* [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1): staged fresh root creation and `Measure-SquadLedger` verification.
* [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1): `Get-TreeSnapshot`, `Assert-FederationBaseline`, `Restore-Expansion`, and `Restore-Root`.
* [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1): `Enter-RegistrationWriterLock` and `Restore-RegistrationOutput`.
* [squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1](../../../../../squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1): `-Check` ledger validation.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 5 under `## Findings` specifies the single transaction coordinator, rollback safety, receipt contents, and idempotence short-circuit.

Dependencies:
* `P03-T01`, `P03-T02`

<!-- rpi:task id=P04-T02 -->
#### [ ] P04-T02: Wire Initialize-Squad.ps1 and Initialize-SquadFederation.ps1 to support start-from-export

Goals:
* Extend [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1), [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1), and [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) so single-squad and federation initialization accept an approved import plan or bundle without losing custom route rows, connector bindings, or custom member selections.

Requirements:
* `FR-006`, `FR-008`, `NFR-003`, `AC-06`, `AC-08`, `AC-12`.
* Research `C1`, `C3`, `C12`, `D1`, `D2`.
* Preserve 100% backward compatibility for existing catalog-driven `Initialize-Squad.ps1 -ChoicesPath` and `Initialize-SquadFederation.ps1 -PlanPath` callers while adding `-ImportPlanPath <string>` / `-ExpectedPreviewHash <string>` parameters that route through `Import-SquadBundle.ps1`.

Details:
* Ensure `SquadCoordinator.psm1` exposes `New-SquadProjectedTeamMarkdown` and `New-SquadProjectedRoutingMarkdown` so `Import-SquadBundle.ps1` and `Initialize-Squad.ps1` render effective `team.md` (including `Binding ID`, `Binding Mode`, `External Member`, `Default Execution`, custom deliverable roots, and exact model picks) and `routing.md` (preserving custom route order and connector route cues) without regenerating them from profile defaults.
* Verify existing Tier 0 suites ([tests/tier0/InitializeSquadFederation.Tests.ps1](../../../../../tests/tier0/InitializeSquadFederation.Tests.ps1), [tests/tier0/PromoteSquadFederation.Tests.ps1](../../../../../tests/tier0/PromoteSquadFederation.Tests.ps1), [tests/tier0/RegisterSquadConnector.Tests.ps1](../../../../../tests/tier0/RegisterSquadConnector.Tests.ps1)) continue to pass with zero regressions.

References:
* [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1): single-squad initializer.
* [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1): federation initializer.
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1): shared initialization helpers.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 1 under `## Findings` explains why effective roster and routes must bypass profile-only regeneration during import.

Dependencies:
* `P04-T01`

<!-- rpi:phase id=P05 -->
### [ ] P05: Squad Doctor Bundle Inspection, Template Migration, and Deterministic Re-Export

Goals:
* Extend Squad Doctor (`Invoke-SquadDoctor.ps1`) to inspect bundles without importing or executing them, preview and apply allowlisted idempotent schema/layout migrations on bundles and maintained templates while preserving human customizations, and prepare refreshed layouts for deterministic re-export.

Dependencies:
* `P01`, `P02`, `P04`

Changes in the map: updates `Invoke-SquadDoctor.ps1` (`doctor` in `entry`) and updates `doctor.md` and `portable-bundle-contract.md` (`contracts` in `refs`).

<!-- rpi:task id=P05-T01 -->
#### [ ] P05-T01: Add read-only bundle inspection and allowlisted migration transforms to Invoke-SquadDoctor.ps1

Goals:
* Extend [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1) and `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` with read-only bundle inspection (`-BundlePath`), migration preview (`-PreviewMigration`), and confirmed template/projection migration (`-Repair template-migration -Confirmed`).

Requirements:
* `FR-010`, `FR-014`, `NFR-001`, `NFR-003`, `AC-10`, `AC-12`.
* Research `C8`, `C9`, `W6`, `W7`, `D1`, `D2`.
* Support the following explicit compatibility and allowlisted migration catalog in `SquadPortability.psm1`:
  * `squad-state-1.3-to-1.4`: upgrades squad `state.json` schema `1.3` -> `1.4` (adding cost-preflight fields if absent, matching [squad-src/.github/skills/squad/scripts/Set-SquadCostPreflight.ps1](../../../../../squad-src/.github/skills/squad/scripts/Set-SquadCostPreflight.ps1)).
  * `federation-state-1.2-to-1.3`: upgrades federation `state.json` schema `1.2` -> `1.3`.
  * `connector-manifest-1.0-to-1.1`: upgrades connector manifest `1.0` -> `1.1` (adding default `endpointKind: "agent"` when declared in ownership metadata, preserving closed schema).
  * `connector-ownership-bootstrap-1.0`: generates `connectors/<id>.ownership.json` from a verified builder plan or explicit operator asset declaration when refreshing a pre-`#299` connector template.
  * `bundle-manifest-1.0-refresh`: refreshes producer version, surface schema versions, canonical inventory hashes, and `migrationProvenance` (`sourceFormatVersion`, `sourceSquadVersion`, `targetSquadVersion`, `appliedMigrationIds`, `migratedAtUtc`) for deterministic re-export.
* Enforce customization preservation and fail-closed boundaries:
  * Unsupported major versions (`formatVersion` outside `1.x` or schema below `migrationFloor`) must report `status: "blocked-unsupported-version"` and never attempt ad hoc repair.
  * Before modifying any generated file during template migration, compare its current SHA-256 against the recorded ownership sidecar or template baseline hash; if a human customized the file outside the migration's allowlisted structural fields, report a `customization-conflict` diagnostic and refuse to overwrite unless an explicit conflict resolution is supplied.
  * Never pass archive files into `Invoke-DoctorRateRepair` without operator request, and never execute scripts inside a bundle during `-BundlePath` inspection.
  * After applying any template migration on a workspace root, run full roster, route, connector, and per-member `Measure-SquadLedger.ps1 -Check` validation and record the migration entry in `decisions.md` so a subsequent `Export-SquadBundle.ps1` produces a deterministic refreshed archive.

Details:
* Keep existing `Invoke-SquadDoctor.ps1` parameters and output fields backward-compatible for `SDOC-01`–`SDOC-05` in [tests/tier0/SquadDoctor.Tests.ps1](../../../../../tests/tier0/SquadDoctor.Tests.ps1).
* Update [squad-src/.github/skills/squad/references/doctor.md](../../../../../squad-src/.github/skills/squad/references/doctor.md) to document `-BundlePath`, `-PreviewMigration`, and the `template-migration` repair allowlist entry alongside `rates`.

References:
* [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1): existing Doctor script and `rates` repair lock/backup pattern.
* [squad-src/.github/skills/squad/references/doctor.md](../../../../../squad-src/.github/skills/squad/references/doctor.md): Doctor script contract and repair allowlist.
* [squad-src/.github/skills/squad/scripts/Set-SquadCostPreflight.ps1](../../../../../squad-src/.github/skills/squad/scripts/Set-SquadCostPreflight.ps1): `1.3` -> `1.4` and `1.2` -> `1.3` schema migration precedent.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 6 under `## Findings` defines Doctor bundle inspection and narrow allowlisted migration rules.

Dependencies:
* `P01-T02`, `P02-T02`, `P04-T01`

<!-- rpi:phase id=P06 -->
### [ ] P06: Bilingual Documentation (EN/FR), Skill References, and Packaging Alignment

Goals:
* Document portable export/import, bundle trust and provenance, initialization from an export, conflict resolution, credential and `#298` boundaries, connector ownership depth, and Doctor template migration/re-export in both English and French (`docs/` and `docs/fr/`), update skill references, and verify APM and plugin packaging parity.

Dependencies:
* `P02`, `P03`, `P04`, `P05`

Changes in the map: updates `docs/` and `docs/fr/` (`guides` in `verify`), updates skill references (`contracts` in `refs`), and updates packaging checks (`suites` in `verify`).

<!-- rpi:task id=P06-T01 -->
#### [ ] P06-T01: Update English and French documentation pages and skill operational references

Goals:
* Author synchronized English and French user/maintainer guidance across all five target documentation pages and update the Squad skill operational reference files.

Requirements:
* `FR-016`, `NFR-007`, `AC-14`.
* Research `C11`, `C15`, `W1`, `D1`, `D2`, `D3`, `D4`, `D5`.
* Update the following English and French HTML documentation pairs with matching headings, anchor IDs, code examples, and warnings:
  * [docs/getting-started.html](../../../../../docs/getting-started.html) and [docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html): starting Squad Init from an exported bundle (`-FromBundlePath`), reviewing the read-only preview, approving disclosed pack installations separately, and running post-import Doctor verification.
  * [docs/usage.html](../../../../../docs/usage.html) and [docs/fr/usage.html](../../../../../docs/fr/usage.html): exporting and importing `single-squad`, `selected-federation-members` (to standalone or federation target), and `complete-federation` scopes; state policy defaults (`config-only`) vs opt-in redacted audit/example modes; model-routing (`economy` local re-consent) and notification boundaries.
  * [docs/connector.html](../../../../../docs/connector.html) and [docs/fr/connector.html](../../../../../docs/fr/connector.html): connector ownership sidecar (`connectors/<id>.ownership.json`), the five connector depth tiers, exclusion of live `*.request.json`/`*.result.json`/`*.snapshot.json`/`.squad-connector/` state, shared dependency deduplication, and the `#298` connection-binding reference boundary.
  * [docs/maintaining.html](../../../../../docs/maintaining.html) and [docs/fr/maintaining.html](../../../../../docs/fr/maintaining.html): curating reusable squad/federation templates, running `Invoke-SquadDoctor.ps1 -BundlePath` and `template-migration`, preserving human customizations, deterministic re-export (`Export-SquadBundle.ps1`), and third-party license/redistribution boundaries.
  * [docs/troubleshooting.html](../../../../../docs/troubleshooting.html) and [docs/fr/troubleshooting.html](../../../../../docs/fr/troubleshooting.html): resolving blocked secret/path/reparse-point export findings, handling import path/connector collisions, interpreting rollback receipts and non-rollbackable package residue, and handling `unverified` host inventory or `blocked-on-298` connection references.
* Update skill references to wire coordinator and builder procedures to the new scripts:
  * [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md)
  * [squad-src/.github/skills/squad/references/federation-init.md](../../../../../squad-src/.github/skills/squad/references/federation-init.md)
  * [squad-src/.github/skills/squad/references/builder-workflows.md](../../../../../squad-src/.github/skills/squad/references/builder-workflows.md)
  * [squad-src/.github/skills/squad/references/connector-contract.md](../../../../../squad-src/.github/skills/squad/references/connector-contract.md)

Details:
* Run `npm run docs:test` and `npm run docs:build` to verify Eleventy rendering, link integrity, and EN/FR parity checks in [tests/docs/](../../../../../tests/docs/).
* Verify [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1) includes all new scripts (`SquadPortability.psm1`, `Test-SquadPortableBundle.ps1`, `Get-SquadExportPlan.ps1`, `Export-SquadBundle.ps1`, `Get-SquadImportPlan.ps1`, `Import-SquadBundle.ps1`) and `portable-bundle-contract.md` in the built plugin tree while preserving `Assert-PluginTreeConformance` (including no automatic MCP registration).

References:
* [docs/getting-started.html](../../../../../docs/getting-started.html) and [docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html): getting started guides.
* [docs/usage.html](../../../../../docs/usage.html) and [docs/fr/usage.html](../../../../../docs/fr/usage.html): squad and federation usage guides.
* [docs/connector.html](../../../../../docs/connector.html) and [docs/fr/connector.html](../../../../../docs/fr/connector.html): connector guides.
* [docs/maintaining.html](../../../../../docs/maintaining.html) and [docs/fr/maintaining.html](../../../../../docs/fr/maintaining.html): maintenance guides.
* [docs/troubleshooting.html](../../../../../docs/troubleshooting.html) and [docs/fr/troubleshooting.html](../../../../../docs/fr/troubleshooting.html): troubleshooting guides.
* [scripts/Build-SquadPlugin.ps1](../../../../../scripts/Build-SquadPlugin.ps1): plugin build and conformance verifier.
* [package.json](../../../../../package.json): `docs:test` and `docs:build` scripts.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 8 under `## Findings` identifies the exact EN/FR documentation files and packaging invariants.

Dependencies:
* `P02-T02`, `P03-T02`, `P04-T02`, `P05-T01`

<!-- rpi:phase id=P07 -->
### [ ] P07: Packaged Tier 0 and End-to-End Tier 1 Conformance Suites

Goals:
* Prove every acceptance criterion of `#299` across offline Tier 0 unit/contract tests (`PortableBundleContract`, `SquadExportPlan`, `SquadImportTransaction`, `SquadDoctorPortability`, `Packaging`) and end-to-end Tier 1 scenario tests (`PortableSquadLifecycle` and `portable-federation-slice.json`).

Dependencies:
* `P01`, `P02`, `P03`, `P04`, `P05`, `P06`

Changes in the map: adds and updates test suites under `tests/tier0/` and `tests/tier1/` (`suites` in `verify`).

<!-- rpi:task id=P07-T01 -->
#### [ ] P07-T01: Author Tier 0 conformance suites for bundle validation, export scopes, import transactions, Doctor migrations, and packaging

Goals:
* Create the four dedicated Tier 0 Pester suites and extend [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1) to cover all deterministic contracts, security rejections, failure injections, and packaging boundaries.

Requirements:
* `FR-001`–`FR-015`, `NFR-001`–`NFR-006`, `AC-01`–`AC-13`.
* Research `C13`, `Finding 8`.
* Author the following test files and stable test IDs:
  * `tests/tier0/PortableBundleContract.Tests.ps1` (`PBUN-01`–`PBUN-12`):
    * `PBUN-01`: Closed `squad-bundle.json` and `connectors/<id>.ownership.json` schema validation; rejects unknown and duplicate keys.
    * `PBUN-02`: Canonical `exportId` digest stability across key reorderings and repeatable timestamp mode.
    * `PBUN-03`: Rejects path traversal (`..`), absolute paths, UNC paths, drive-qualified paths, and backslash entry names before extraction.
    * `PBUN-04`: Rejects Windows reserved device names (`CON`, `NUL`, `AUX.json`, `COM1.ps1`), colon/ADS (`file.txt:stream`), trailing dots/spaces, and control chars.
    * `PBUN-05`: Rejects case-folded and Unicode NFC duplicate collisions (`Agents/Foo.md` vs `agents/foo.md`) and file-vs-directory prefix collisions.
    * `PBUN-06`: Rejects ZIP symlink entries, Windows reparse attributes, non-regular entries, undeclared archive files, and missing inventory files.
    * `PBUN-07`: Enforces archive size, entry count, single-entry inflated size, total inflated size, and expansion ratio (`25:1`) caps on synthetic zip-bomb fixtures.
    * `PBUN-08`: Detects probable secrets (private keys, tokens, Bearer headers, SAS URLs, connection strings, webhook URLs) and embedded machine paths (`C:\Users\...`, `/home/...`) without echoing secret values.
    * `PBUN-09`: Distinguishes non-overrideable findings (real keys/tokens/links/out-of-root) from operator-classifiable false positives.
    * `PBUN-10`: Verifies `Test-SquadPortableBundle.ps1` is strictly read-only and never executes embedded PowerShell scripts or network calls.
    * `PBUN-11`: Rejects stale/mismatched SHA-256 inventory digests.
    * `PBUN-12`: Validates `#298` connection-binding reference schema and rejects embedded credential values or runtime snapshots.
  * `tests/tier0/SquadExportPlan.Tests.ps1` (`PEXP-01`–`PEXP-10`):
    * `PEXP-01`: Exports `connector-only` scope across all 5 depth levels (`metadata-only` through `full-graph`).
    * `PEXP-02`: Exports `single-squad` scope with `none`, `all`, and `named` connector policies; verifies orphaned additive route blocking vs replacement role restoration.
    * `PEXP-03`: Exports `selected-federation-members` (single member and multi-member subset) with alignment metadata and cross-member reference detection; verifies zero unselected sibling state leakage.
    * `PEXP-04`: Exports `complete-federation` preserving `federation.md`, ordered `meta-routing.md`, and per-member state boundaries; blocks `Kind=repo`.
    * `PEXP-05`: Deduplicates shared skills/scripts across multiple selected connectors with combined `inclusionReasons` and prevents cross-connector private asset capture.
    * `PEXP-06`: Excludes live `*.request.json`, `*.result.json`, `*.snapshot.json`, `.squad-connector/`, locks, `history/`, `consumption.md`, session journals, and `state.json` runtime counters by default.
    * `PEXP-07`: Verifies opt-in `redacted-examples-runbooks`, `migrations`, and `redacted-audit-attachment` state policies.
    * `PEXP-08`: Verifies `reference-by-pin` vs `vendor-eligible-repo-owned` dependency policies and blocks restricted/unknown license vendoring.
    * `PEXP-09`: Produces byte-identical archives on repeated `Export-SquadBundle.ps1` runs with unchanged input and deterministic timestamp.
    * `PEXP-10`: Blocks export when a source file changes after `Get-SquadExportPlan.ps1` or when a symlink/reparse point is introduced.
  * `tests/tier0/SquadImportTransaction.Tests.ps1` (`PIMP-01`–`PIMP-12`):
    * `PIMP-01`: Initializes a fresh single squad from a `single-squad` bundle and from a 1-member `selected-federation-members` bundle without re-entering roster, routes, bindings, packs, naming, roots, or model routing.
    * `PIMP-02`: Initializes a fresh federation from a `complete-federation` bundle and from a multi-member subset bundle.
    * `PIMP-03`: Applies additive `connector-only` and additive federation member imports into an existing target without overwriting existing initialized roots or sibling operational state.
    * `PIMP-04`: Remaps `.copilot-tracking` deliverable roots, connector manifest paths, and mailbox drop paths while preserving `docs/` and `outputs/` roots and flagging hard-coded runner paths.
    * `PIMP-05`: Reuses byte-identical existing agent/skill/script/connector files (`exact-match-reuse`) and blocks conflicting customized files unless resolved via rename/rebind.
    * `PIMP-06`: Blocks any imported roster or connector binding that targets protected governance roles (`coordinator`, `scribe`, council) or bypasses Impactful-Action gates.
    * `PIMP-07`: Evaluates pack/plugin/skill/MCP preflight disclosures, records `unverified` host pins and `restartRequired`, never writes `.vscode/mcp.json`, and never runs `Install-SquadPackResources.ps1` without explicit separate confirmation.
    * `PIMP-08`: Gates `#298` connection-binding references as `blocked-on-298` / `reference-recorded-inactive` without inventing credentials or adopting ambient host auth state.
    * `PIMP-09`: Rejects stale preview hashes, concurrent target edits, and symlink/reparse-point TOCTOU swaps before publication.
    * `PIMP-10`: Rolls back all owned squad/federation state AND newly created repository assets on injected failures (`-TestFailAtStage AfterStage`, `AfterStatePublish`, `AfterRepoAssetWrite`, `AfterDoctorCheck`), preserves concurrent human edits outside owned bytes, and writes a rollback receipt including non-rollbackable external install notes.
    * `PIMP-11`: Short-circuits repeated imports with identical `previewHash` and byte-equivalent target as `status: "no-op"` with zero new `decisions.md`, `history/`, `state.json`, or `consumption.md` writes.
    * `PIMP-12`: Isolates target-specific unresolved inputs (`economy` re-consent, unavailable Manual model, notification destination, connector ID collision) without re-prompting resolved configuration.
  * `tests/tier0/SquadDoctorPortability.Tests.ps1` (`PDOC-01`–`PDOC-07`):
    * `PDOC-01`: Inspects a bundle (`Invoke-SquadDoctor.ps1 -BundlePath`) without extracting to the workspace or executing scripts.
    * `PDOC-02`: Reports supported migration paths (`1.3`->`1.4` squad, `1.2`->`1.3` federation, `1.0`->`1.1` connector manifest, ownership bootstrap) and blocks unsupported major/floor versions.
    * `PDOC-03`: Previews migrations read-only (`-PreviewMigration`) with exact diff/transform summary.
    * `PDOC-04`: Applies approved template migrations under lock with content-addressed backup and verifies per-member ledger and Doctor health.
    * `PDOC-05`: Preserves human customizations by surfacing modified generated files as `customization-conflict` rather than overwriting.
    * `PDOC-06`: Records `migrationProvenance` and produces a deterministic refreshed bundle upon re-export.
    * `PDOC-07`: Preserves existing Doctor `rates` repair and runtime check behavior (`SDOC-01`–`SDOC-05` parity).
  * Update [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1) to verify all new scripts, module, and reference files are packaged and pass plugin conformance.

Details:
* Follow the fixture isolation and temp-directory cleanup patterns in [tests/tier0/InitializeSquadFederation.Tests.ps1](../../../../../tests/tier0/InitializeSquadFederation.Tests.ps1), [tests/tier0/PromoteSquadFederation.Tests.ps1](../../../../../tests/tier0/PromoteSquadFederation.Tests.ps1), and [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1).

References:
* [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1): `CONN-02`–`CONN-07` schema, path, and secret test patterns.
* [tests/tier0/InitializeSquadFederation.Tests.ps1](../../../../../tests/tier0/InitializeSquadFederation.Tests.ps1): federation init transaction test patterns.
* [tests/tier0/PromoteSquadFederation.Tests.ps1](../../../../../tests/tier0/PromoteSquadFederation.Tests.ps1): rollback and baseline drift test patterns.
* [tests/tier0/RegisterSquadConnector.Tests.ps1](../../../../../tests/tier0/RegisterSquadConnector.Tests.ps1): connector registration transaction test patterns.
* [tests/tier0/SquadDoctor.Tests.ps1](../../../../../tests/tier0/SquadDoctor.Tests.ps1): `SDOC-01`–`SDOC-05` Doctor test patterns.
* [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1): runtime packaging assertions.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 8 under `## Findings` maps the required Tier 0 test coverage.

Dependencies:
* `P01-T02`, `P02-T02`, `P03-T02`, `P04-T02`, `P05-T01`, `P06-T01`

<!-- rpi:task id=P07-T02 -->
#### [ ] P07-T02: Author targeted Tier 1 end-to-end portable lifecycle tests and scenario fixture

Goals:
* Create `tests/tier1/PortableSquadLifecycle.Tests.ps1` and `tests/tier1/scenarios/portable-federation-slice.json` to validate the full end-to-end scenario from issue `#299` across real file projections, ledger checks, Doctor validation, idempotent re-import, Doctor upgrade migration, and deterministic re-export.

Requirements:
* `FR-001`–`FR-015`, `NFR-001`–`NFR-006`, `AC-01`–`AC-13`.
* Research `C14`, `Finding 8`, `W1`.
* `tests/tier1/PortableSquadLifecycle.Tests.ps1` (`PORT-01`–`PORT-06`) and `tests/tier1/scenarios/portable-federation-slice.json` must execute the exact 7-step end-to-end scenario in `#299`:
  1. Seed a two-sub-squad (`alpha`, `beta`), three-connector (`conn-arch`, `conn-sec`, `conn-beta`) federation including a generated external orchestrator, a shared custom skill, and live mailbox `*.request.json`/`*.snapshot.json` plus member consumption/history records.
  2. Export only sub-squad `alpha` and select its two connectors (`conn-arch`, `conn-sec`) at `full-graph` depth, including runners, repository-owned agents/orchestrator, shared skill, and runbooks while excluding live mailbox state, history, and sub-squad `beta` plus `conn-beta`.
  3. Start Squad Init in a fresh target project using `-FromBundlePath`.
  4. Verify the read-only preview lists the required profile/packs, unavailable host resources, secret-free connection references (`reference-only-298-pending`), exact path mappings from `.copilot-tracking/squad/members/alpha/` to `.copilot-tracking/squad/`, and the two connector-dependent agents plus shared skill (included once with both connectors' inclusion reasons).
  5. Supply only the unresolved target-specific inputs, then confirm the atomic apply and verify separate pack install disclosure gating.
  6. Verify Init creates the standalone squad atomically, `Test-SquadConnectorManifest.ps1` and `Measure-SquadLedger.ps1 -Check` pass, `Invoke-SquadDoctor.ps1` reports healthy status, live mailbox/history/sibling `beta` bytes are absent, and an immediate repeat `Import-SquadBundle.ps1` call returns `status: "no-op"` with zero state/history/ledger mutations.
  7. Simulate an HVE Squad schema upgrade (`1.3` -> `1.4` state / `1.0` -> `1.1` connector manifest), run `Invoke-SquadDoctor.ps1` to preview and apply the approved migration while preserving a non-conflicting human customization and blocking a conflicting one, and re-export the refreshed template deterministically (`Export-SquadBundle.ps1`).

Details:
* Register `PortableSquadLifecycle.Tests.ps1` in [tests/tier1/Invoke-Tier1Tests.ps1](../../../../../tests/tier1/Invoke-Tier1Tests.ps1) so `pwsh -NoProfile -File tests/tier1/Invoke-Tier1Tests.ps1 -Lane fixture` executes it offline without live LLM calls or external network writes.

References:
* [tests/tier1/Invoke-Tier1Tests.ps1](../../../../../tests/tier1/Invoke-Tier1Tests.ps1): Tier 1 test runner.
* [tests/tier1/StateContract.Tests.ps1](../../../../../tests/tier1/StateContract.Tests.ps1): Tier 1 state contract assertions.
* [tests/tier1/LedgerCalculator.Tests.ps1](../../../../../tests/tier1/LedgerCalculator.Tests.ps1): Tier 1 ledger parity assertions.
* [tests/tier1/ConnectorResumeIntegrity.Tests.ps1](../../../../../tests/tier1/ConnectorResumeIntegrity.Tests.ps1): Tier 1 connector integrity assertions.
* [tests/tier1/scenarios/federation-promotion.json](../../../../../tests/tier1/scenarios/federation-promotion.json): Tier 1 scenario fixture format.
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md):
  * Finding 8 under `## Findings` outlines the Tier 1 end-to-end scenario verification.

Dependencies:
* `P07-T01`

## User Decisions and Requirements

### Confirmed User Direction

* Work on `microsoft/hve-squad#299` in `autopilot` mode with `ranked` model routing under sub-squad `.copilot-tracking/squad/members/issue-299` without asking redundant clarification questions ("everything is already there, just check it deeply and do the work").
* Deliver a first-class, versioned export/import workflow supporting four scopes (`connector-only`, `single-squad`, `selected-federation-members`, `complete-federation`), explicit connector policy (`none`, `all`, `named`), five connector implementation depth tiers, state policy (`config-only` default), and dependency policy (`reference-by-pin` default, `vendor-eligible-repo-owned` opt-in) (`microsoft/hve-squad#299`).
* Enforce the "no secrets in squad state" and responsible-use boundaries: preserve secret references and connection-binding IDs, never export credential values, live mailbox requests/results/snapshots, locks, host credential caches, or operational run history/ledgers by default (`microsoft/hve-squad#299`, [squad-src/.github/skills/squad/references/responsible-use.md](../../../../../squad-src/.github/skills/squad/references/responsible-use.md)).
* Coordinate with `microsoft/hve-squad#298` by preserving binding identity and logical target metadata while gating live external provider connection activation until `#298` lands ([.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 7`, `D3`).
* In this Plan stage, write only `.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md` (`issue299-plan-dispatch.json`).

### Planning Decisions and Feedback

No human question is required; all planning decisions are resolved via evidence-backed defaults in `agent-owned` autopilot mode (`D1`–`D8`).

| Group | Decision or feedback item | Status | Owner | Rationale or input needed | Evidence | Planning impact |
|---|---|---|---|---|---|---|
| `D1` | Portable payload representation: typed effective configuration projection + declared asset inventory rather than raw squad tree copy or profile-only regeneration | Confirmed (default) | Agent (`lead`) | Raw tree copy leaks local run history, session journals, and operational authority; profile-only regeneration drops human-edited routes and connector bindings. Effective `team.md`/`routing.md`/`federation.md`/`meta-routing.md` projection preserves exact behavior while seeding fresh local state at import. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 1`, `D1` | Governs `P01-T01`, `P02-T02`, `P03-T01`, `P04-T01`, `P04-T02` |
| `D2` | Connector dependency discovery: sibling `connectors/<id>.ownership.json` sidecar (`schemaVersion: "1.0"`) rather than mutating connector `1.0`/`1.1` or directory globbing | Confirmed (default) | Agent (`lead`) | Runtime connector manifests `1.0`/`1.1` are closed schemas (`Get-ClosedSchemaIssuesLocal`). A sibling ownership sidecar emitted by builders and validated by registration records exact nodes, edges, depth tiers, and SHA-256 digests without breaking runtime dispatch. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 3`, `D1` | Governs `P01-T01`, `P02-T01`, `P02-T02` |
| `D3` | Archive format and determinism: bounded ZIP archive (`.squad-bundle.zip`) with root `squad-bundle.json`, `payload/...` entries, ordinal sorting, fixed `1980-01-01T00:00:00Z` entry timestamps, and pre-extraction streaming validation | Confirmed (default) | Agent (`lead`) | `.NET` `System.IO.Compression.ZipArchive` is available in PowerShell 7 across Windows, Linux, and macOS without external binary dependencies; enforcing entry caps, expansion ratios, attribute masks, and streaming SHA-256/secret checks before extraction prevents zip-slip, symlink, and zip-bomb attacks. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 4`, `W3`, `W4` | Governs `P01-T01`, `P01-T02`, `P02-T02` |
| `D4` | Single transaction coordinator for import (`Import-SquadBundle.ps1`) with separate post-commit confirmation for external pack installation and consumer-owned `.vscode/mcp.json` | Confirmed (default) | Agent (`lead`) | HVE-owned state and repository assets can be staged, validated, journaled, and rolled back deterministically under cooperative locks, whereas marketplace/plugin/pack installs and host MCP config cannot be rolled back atomically and must remain behind separate explicit disclosures. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 5`, `Finding 6`, `D2` | Governs `P03-T02`, `P04-T01`, `P04-T02` |
| `D5` | `#298` connection-isolation coordination: implement closed `connectionBindingRefs` schema and fail-closed `Test-SquadPortableConnectionBindingRef` adapter now; gate live external provider connection activation on `#298` | Confirmed (boundary) | Downstream (`#298` owner) / Agent (`lead`) | `#298` is open and has not shipped a runtime provider-binding schema in the checkout. Reference-only preservation satisfies `#299`'s secret-free portability contract today without inventing `#298` authority or silently adopting ambient host credentials. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 7`, `D3`, `W2` | Governs `P01-T01`, `P03-T02`, `P04-T01`, `P07-T01` |
| `D6` | Portable consent and local authority: preserve `modelRouting` (`economy`/`ranked`/`manual`) and notification channel structures as intent, but require fresh target-side consent for Economy mode, remote notifications, and pack installations | Confirmed (default) | Agent (`lead`) | Source repository approvals and webhook secrets are not portable across repositories or operators under `responsible-use.md` and `economy-mode.md`. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 1`, `C4`, `D4` | Governs `P02-T02`, `P03-T02`, `P04-T01` |
| `D7` | Signed provenance and optional audit export: reserve `provenance.signatureScheme: "none"` in v1 and restrict `redacted-audit-attachment` to allowlisted, secret-scanned inert summary metadata | Confirmed (default) | Agent (`lead`) | Cryptographic signing infrastructure and cross-org legal attestation are out of scope for v1; reserving schema fields and keeping optional audit exports inert avoids false trust claims. | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) `Finding 4`, `D5` | Governs `P01-T01`, `P02-T02` |
| `D8` | Implement stage execution shape: `single-build` owned by `developer` (`Squad Implementor`) in dependency order `P01` -> `P07`, followed by `tester` (`Squad Reviewer`) verification | Confirmed (default) | Agent (`lead`) | On [.copilot-tracking/squad/members/issue-299/team.md](../team.md), `developer` (`Squad Implementor`) is the sole implementation role owning code, scripts, tests, and user-facing docs; `architect` (`System Architecture Reviewer`) and `cost-manager` (`Squad Cost Manager`) serve on the pre-implementation Council rather than owning separate build deliverables. | [.copilot-tracking/squad/members/issue-299/team.md](../team.md), [.copilot-tracking/squad/members/issue-299/routing.md](../routing.md) | Governs Implement stage dispatch |

### Acceptance Criteria Traceability Matrix (`AC-01`–`AC-14`)

Every acceptance criterion from `microsoft/hve-squad#299` maps to concrete requirements, tasks, repository files, and automated tests:

| AC ID | Issue #299 Acceptance Criterion | Requirements | Tasks | Concrete Scripts / Modules / Docs Owned | Verification Tests |
|---|---|---|---|---|---|
| `AC-01` | Documented, versioned, closed bundle manifest and archive/extraction contract with deterministic inventory, hashes, scope, dependencies, compatibility metadata, and no executable manifest fields | `FR-001`, `NFR-001`, `NFR-002` | `P01-T01`, `P01-T02` | `squad-src/.github/skills/squad/references/portable-bundle-contract.md`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1` | `PBUN-01`, `PBUN-02`, `PBUN-10`, `PBUN-11` (`tests/tier0/PortableBundleContract.Tests.ps1`) |
| `AC-02` | Export supports connector-only, single-squad, selected federation-member, and full-federation scopes, with explicit connector and content-depth selection | `FR-002`, `FR-011` | `P02-T02` | `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1`, `squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` | `PEXP-01`, `PEXP-02`, `PEXP-03`, `PEXP-04`, `PEXP-09` (`tests/tier0/SquadExportPlan.Tests.ps1`), `PORT-01`, `PORT-02` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-03` | Export includes repository-owned connector manifests, selected bindings, runners, agents/workers/orchestrators, skills, scripts, runbooks, examples, and dependency declarations according to a validated dependency graph | `FR-003`, `FR-011` | `P02-T01`, `P02-T02` | `squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1`, `squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1`, `squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1`, `squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` | `PEXP-01`, `PEXP-05` (`tests/tier0/SquadExportPlan.Tests.ps1`), `PORT-02` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-04` | Live connector requests/results/snapshots/private state, locks, credentials, host credential caches, transient session data, and operational history are excluded by default | `FR-004`, `NFR-004` | `P01-T02`, `P02-T01`, `P02-T02` | `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1` | `PBUN-08`, `PBUN-12` (`tests/tier0/PortableBundleContract.Tests.ps1`), `PEXP-06`, `PEXP-07` (`tests/tier0/SquadExportPlan.Tests.ps1`), `PORT-02`, `PORT-05` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-05` | Pack/plugin/skill/MCP dependencies are represented with pinned references, install disclosures, redistribution classification, and target preflight results; import never installs them without approval | `FR-005`, `FR-012` | `P02-T02`, `P03-T02`, `P04-T01` | `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1`, `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1`, `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1` | `PEXP-08` (`tests/tier0/SquadExportPlan.Tests.ps1`), `PIMP-07` (`tests/tier0/SquadImportTransaction.Tests.ps1`), `PORT-03`, `PORT-04` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-06` | Import can be selected as the starting point during single-squad or federation initialization and avoids re-entering already defined roster, route, connector, pack, naming, root, and model-routing choices | `FR-006`, `FR-007` | `P03-T01`, `P03-T02`, `P04-T02` | `squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1`, `squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1`, `squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1`, `squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1`, `squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1` | `PIMP-01`, `PIMP-02`, `PIMP-12` (`tests/tier0/SquadImportTransaction.Tests.ps1`), `PORT-03`, `PORT-04` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-07` | Import provides a complete read-only preview, conflict mapping, target-specific unresolved values, and an explicit confirmation boundary before any write or installation | `FR-007`, `FR-012`, `FR-015` | `P03-T01`, `P03-T02` | `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` | `PIMP-04`, `PIMP-05`, `PIMP-07`, `PIMP-08`, `PIMP-12` (`tests/tier0/SquadImportTransaction.Tests.ps1`), `PORT-03` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-08` | Import is staged and atomic for HVE-owned files, with conflict-safe reuse, rollback on failure, and no overwrite of customized files without operator resolution | `FR-008`, `FR-009`, `NFR-003` | `P03-T01`, `P04-T01`, `P04-T02` | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` | `PIMP-03`, `PIMP-05`, `PIMP-06`, `PIMP-09`, `PIMP-10` (`tests/tier0/SquadImportTransaction.Tests.ps1`), `PORT-04` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-09` | Bundle validation rejects path traversal, unsafe names/types, symlinks/reparse points, duplicate/case-colliding paths, oversize content, malformed hashes, unknown schema fields, and probable secrets before extraction or API execution | `FR-001`, `FR-004`, `FR-009`, `NFR-002`, `NFR-004` | `P01-T01`, `P01-T02` | `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1` | `PBUN-01`–`PBUN-12` (`tests/tier0/PortableBundleContract.Tests.ps1`), `PEXP-10` (`tests/tier0/SquadExportPlan.Tests.ps1`) |
| `AC-10` | Doctor can inspect old bundles, preview/apply supported layout/schema migrations, preserve customizations, validate the imported projection, and prepare a refreshed deterministic re-export | `FR-010`, `FR-014` | `P05-T01` | `squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1`, `squad-src/.github/skills/squad/references/doctor.md`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` | `PDOC-01`–`PDOC-07` (`tests/tier0/SquadDoctorPortability.Tests.ps1`), `PORT-06` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-11` | Connector, agent, skill, and pack selections do not leak into unrelated connectors or federation members; shared dependencies are included once with auditable reasons | `FR-002`, `FR-003`, `FR-011`, `NFR-005` | `P02-T01`, `P02-T02`, `P03-T01` | `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1`, `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1` | `PEXP-03`, `PEXP-05` (`tests/tier0/SquadExportPlan.Tests.ps1`), `PORT-02`, `PORT-03` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-12` | A failed, cancelled, partial, or repeated import is safe and diagnosable, and exact re-imports are idempotent where target state remains byte-equivalent | `FR-008`, `FR-013`, `NFR-003`, `NFR-006` | `P04-T01`, `P05-T01` | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1`, `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` | `PIMP-09`, `PIMP-10`, `PIMP-11` (`tests/tier0/SquadImportTransaction.Tests.ps1`), `PORT-05` (`tests/tier1/PortableSquadLifecycle.Tests.ps1`) |
| `AC-13` | Tests cover export scope, dependency closure, secret/path rejection, stale hashes, version incompatibility, malformed archives, connector multiplicity, selected federation members, path remapping, pack preflight, rollback, Doctor migration, and repeat export/import determinism | `FR-001`–`FR-015`, `NFR-001`–`NFR-006` | `P07-T01`, `P07-T02` | `tests/tier0/PortableBundleContract.Tests.ps1`, `tests/tier0/SquadExportPlan.Tests.ps1`, `tests/tier0/SquadImportTransaction.Tests.ps1`, `tests/tier0/SquadDoctorPortability.Tests.ps1`, [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1), `tests/tier1/PortableSquadLifecycle.Tests.ps1`, `tests/tier1/scenarios/portable-federation-slice.json` | All `PBUN-*`, `PEXP-*`, `PIMP-*`, `PDOC-*`, `PORT-*` suites |
| `AC-14` | English/French documentation includes export selection, bundle trust/provenance, import/init flow, conflict resolution, credential boundaries, connector inclusion choices, Doctor migration, and re-export guidance | `FR-016`, `NFR-007` | `P06-T01` | [docs/getting-started.html](../../../../../docs/getting-started.html), [docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html), [docs/usage.html](../../../../../docs/usage.html), [docs/fr/usage.html](../../../../../docs/fr/usage.html), [docs/connector.html](../../../../../docs/connector.html), [docs/fr/connector.html](../../../../../docs/fr/connector.html), [docs/maintaining.html](../../../../../docs/maintaining.html), [docs/fr/maintaining.html](../../../../../docs/fr/maintaining.html), [docs/troubleshooting.html](../../../../../docs/troubleshooting.html), [docs/fr/troubleshooting.html](../../../../../docs/fr/troubleshooting.html) | `npm run docs:test`, `npm run docs:build` |

### This-Run Scope vs. Blocked-on-#298 Scope

| Surface | This-Run Executable Scope (`P01`–`P07`) | Blocked-on-#298 Scope (Deferred until `#298` lands) |
|---|---|---|
| Bundle manifest & archive codec (`P01`) | Full implementation of `squad-bundle.json` (`1.0`), `connectors/<id>.ownership.json` (`1.0`), canonical `exportId` SHA-256, non-executing ZIP/path/reparse/secret validator (`Test-SquadPortableBundle.ps1`), and closed `connectionBindingRefs` array schema. | None (schema reserves `connectionBindingRefs` and `compatibility.connectionIsolationContract`). |
| Export scopes & connector dependency graph (`P02`) | Full implementation of all 4 scopes (`connector-only`, `single-squad`, `selected-federation-members`, `complete-federation`), 5 connector depth levels, ownership sidecar emission in builders/registration, shared-asset deduplication, and live mailbox/history/secret exclusion. | Exporting live `#298`-validated provider connection definitions from a `#298` connection registry (until `#298` defines that registry file/API). |
| Import preview, conflict remap & preflight (`P03`) | Full implementation of `Get-SquadImportPlan.ps1`, `-FromBundlePath` in `Get-SquadInitContext.ps1` and `Get-SquadFederationInitPlan.ps1`, path remapping, collision classification, pack/MCP/host preflight, and fail-closed `Test-SquadPortableConnectionBindingRef` adapter reporting `reference-only-298-pending` / `blocked-on-298`. | Resolving `connectionBindingRefs` against a live `#298` per-session/per-workspace provider connection store or verifying target-side `#298` process/cache isolation. |
| Atomic import transaction, rollback & idempotence (`P04`) | Full implementation of `Import-SquadBundle.ps1`, multi-root locking, staged validation, journaled apply and rollback across squad state + repo assets, reproducible receipts, and byte-equivalent idempotent no-op. | Activating `#298` external provider bindings for live connector dispatch during post-import runtime turns. |
| Doctor inspection, template migration & re-export (`P05`) | Full implementation of `Invoke-SquadDoctor.ps1 -BundlePath`, allowlisted state/manifest/ownership migrations (`1.3`->`1.4`, `1.2`->`1.3`, `1.0`->`1.1`), customization conflict preservation, and deterministic re-export. | Doctor live health probes against `#298` isolated provider connection processes/caches. |
| Bilingual docs & Tier 0/Tier 1 conformance (`P06`, `P07`) | Full implementation of EN/FR documentation, packaging assertions, Tier 0 suites (`PBUN`, `PEXP`, `PIMP`, `PDOC`), and Tier 1 end-to-end scenario (`PORT`). | Live `#298` multi-account provider isolation conformance tests (covered when `#298` lands). |

### Deliverables and Role Ownership

Per [.copilot-tracking/squad/members/issue-299/team.md](../team.md), the active roster roles are `researcher`, `lead`, `developer` (`Squad Implementor`), `tester` (`Squad Reviewer`), `architect` (`System Architecture Reviewer`), `azure-architect` (`Squad Azure Architect`), `cost-manager` (`Squad Cost Manager`), and `scribe` (`Squad Scribe`). Because `developer` (`Squad Implementor`) is the single artifact-owning build role for repository scripts, references, user docs, and tests (while `architect` and `cost-manager` execute in the Pre-Implementation Council and `tester` executes in the Review stage), the **Implement Shape is `single-build`**.

| Order | Deliverable ID | Deliverable | Owning Role (`team.md`) | Expected Artifact Path(s) | Dependencies | Parallel Batch |
|---|---|---|---|---|---|---|
| 1 | `DEL-01` | Normative portable bundle & ownership sidecar contract and core `SquadPortability` validator (`P01`) | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/references/portable-bundle-contract.md`, [squad-src/.github/skills/squad/references/00-index.md](../../../../../squad-src/.github/skills/squad/references/00-index.md), `squad-src/.github/skills/squad/scripts/SquadPortability.psm1`, `squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1` | Pre-Implementation Council approval (`architect`, `cost-manager`) | Sequential (`P01`) |
| 2 | `DEL-02` | Connector ownership sidecar emission and multi-scope export planner/packager (`P02`) | `developer` (`Squad Implementor`) | [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1), [squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadConnector.ps1), [squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadExternalEndpoint.ps1), [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1), `squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1`, `squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1` | `DEL-01` | Sequential (`P02`) |
| 3 | `DEL-03` | Read-only import preview, conflict/path remapper, pack/MCP preflight, and `#298` reference adapter (`P03`) | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1`, [squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadInitContext.ps1), [squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/Get-SquadFederationInitPlan.ps1) | `DEL-01`, `DEL-02` | Sequential (`P03`) |
| 4 | `DEL-04` | Sealed atomic import transaction, rollback coordinator, receipts, and initializer integration (`P04`) | `developer` (`Squad Implementor`) | `squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1`, [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1), [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1), [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1) | `DEL-03` | Sequential (`P04`) |
| 5 | `DEL-05` | Squad Doctor bundle inspection, customization-preserving template migration, and deterministic re-export (`P05`) | `developer` (`Squad Implementor`) | [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1), [squad-src/.github/skills/squad/references/doctor.md](../../../../../squad-src/.github/skills/squad/references/doctor.md) | `DEL-01`, `DEL-02`, `DEL-04` | Sequential (`P05`) |
| 6 | `DEL-06` | Bilingual English/French documentation, skill reference updates, and plugin packaging verification (`P06`) | `developer` (`Squad Implementor`) | [docs/getting-started.html](../../../../../docs/getting-started.html), [docs/fr/getting-started.html](../../../../../docs/fr/getting-started.html), [docs/usage.html](../../../../../docs/usage.html), [docs/fr/usage.html](../../../../../docs/fr/usage.html), [docs/connector.html](../../../../../docs/connector.html), [docs/fr/connector.html](../../../../../docs/fr/connector.html), [docs/maintaining.html](../../../../../docs/maintaining.html), [docs/fr/maintaining.html](../../../../../docs/fr/maintaining.html), [docs/troubleshooting.html](../../../../../docs/troubleshooting.html), [docs/fr/troubleshooting.html](../../../../../docs/fr/troubleshooting.html), [squad-src/.github/skills/squad/references/coordinator-init.md](../../../../../squad-src/.github/skills/squad/references/coordinator-init.md), [squad-src/.github/skills/squad/references/federation-init.md](../../../../../squad-src/.github/skills/squad/references/federation-init.md), [squad-src/.github/skills/squad/references/builder-workflows.md](../../../../../squad-src/.github/skills/squad/references/builder-workflows.md), [squad-src/.github/skills/squad/references/connector-contract.md](../../../../../squad-src/.github/skills/squad/references/connector-contract.md) | `DEL-02`, `DEL-03`, `DEL-04`, `DEL-05` | Sequential (`P06`) |
| 7 | `DEL-07` | Tier 0 and Tier 1 conformance test suites and implementation change record (`P07`) | `developer` (`Squad Implementor`) | `tests/tier0/PortableBundleContract.Tests.ps1`, `tests/tier0/SquadExportPlan.Tests.ps1`, `tests/tier0/SquadImportTransaction.Tests.ps1`, `tests/tier0/SquadDoctorPortability.Tests.ps1`, [tests/tier0/Packaging.Tests.ps1](../../../../../tests/tier0/Packaging.Tests.ps1), `tests/tier1/PortableSquadLifecycle.Tests.ps1`, `tests/tier1/scenarios/portable-federation-slice.json`, [tests/tier1/Invoke-Tier1Tests.ps1](../../../../../tests/tier1/Invoke-Tier1Tests.ps1), `.copilot-tracking/squad/members/issue-299/changes/2026-11-30/issue-299-implementation-changes.md` | `DEL-01`–`DEL-06` | Sequential (`P07`) |
| 8 | `DEL-08` | Post-implementation plan-vs-diff review artifact | `tester` (`Squad Reviewer`) | `.copilot-tracking/squad/members/issue-299/reviews/2026-11-30/issue-299-review.md` | `DEL-07` | Post-Implement Review stage |

### Required Pre-Implementation Council Domains & Verification Conditions

Per [.copilot-tracking/squad/members/issue-299/team.md](../team.md) and [.copilot-tracking/squad/members/issue-299/routing.md](../routing.md), the active pre-implementation Council domains on this `architecture`-profile roster are **`architect`** (`System Architecture Reviewer`) and **`cost-manager`** (`Squad Cost Manager`) (note: `security`, `product-owner`, and `rai` are not present on `team.md`, so architectural security/trust-boundary verification is explicitly assigned to `architect`):

| Council Role (`team.md`) | Agent Name | Mandatory Conditions to Verify Before `P01`–`P07` Implementation |
|---|---|---|
| `architect` | `System Architecture Reviewer` | 1. **Closed Schema & Non-Execution Boundary**: Verify `squad-bundle.json` (`1.0`) and `connectors/<id>.ownership.json` (`1.0`) are strictly closed, keep connector runtime manifests (`1.0`/`1.1`) unchanged, and require zero script/hook/agent execution during inspection or preflight.<br>2. **Archive, Path & Secret Safety**: Verify pre-extraction bounds (size, entry count, `25:1` expansion ratio, regular-file/reparse-point attribute masks, device-name/ADS/case-fold/NFC collision checks) and positive-allowlist + secret/machine-path scanning block unsafe bundles without echoing secret values.<br>3. **Multi-Path Transaction & Rollback Atomicity**: Verify `Import-SquadBundle.ps1` holds ordered writer locks across federation root, member roots, and repository assets, revalidates `previewHash` and reparse-point chains before publication, rolls back only transaction-owned bytes on failure without clobbering concurrent human edits, and keeps non-rollbackable pack installs and `.vscode/mcp.json` outside the file transaction.<br>4. **Protected Governance & `#298` Fail-Closed Isolation**: Verify imported projections cannot bind or replace `coordinator`, `scribe`, or council roles, and that `connectionBindingRefs` remain fail-closed (`reference-only-298-pending` / `blocked-on-298`) without adopting ambient host auth state. |
| `cost-manager` | `Squad Cost Manager` | 1. **Zero Ledger / Consumption Inflation on Export, Preview, and Idempotent Re-Import**: Verify `consumption.md`, session journals, and historical token/credit caches are excluded from configuration exports, target imports seed a clean local ledger verified by `Measure-SquadLedger.ps1 -Check`, and byte-equivalent repeat imports short-circuit as `status: "no-op"` before writing any `decisions.md`, `history/`, or `consumption.md` entries.<br>2. **Non-Portable Economy & Paid Reserve Consent**: Verify `modelRouting: "economy"` and model overrides are treated as portable preferences only, requiring explicit target-side operator confirmation before activating Economy mode or incurring paid model spend on the target host.<br>3. **Offline Conformance Efficiency**: Verify all new Tier 0 (`PBUN`, `PEXP`, `PIMP`, `PDOC`) and Tier 1 fixture (`PORT`) tests run deterministically offline in PowerShell without live LLM calls or external cloud spend. |

### Validation Commands and Stopping / Rollback Criteria

#### Validation Commands (for the Implement Stage)

1. **PowerShell Static Analysis (PSScriptAnalyzer)**:
   * `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path squad-src/.github/skills/squad/scripts/SquadPortability.psm1,squad-src/.github/skills/squad/scripts/Test-SquadPortableBundle.ps1,squad-src/.github/skills/squad/scripts/Get-SquadExportPlan.ps1,squad-src/.github/skills/squad/scripts/Export-SquadBundle.ps1,squad-src/.github/skills/squad/scripts/Get-SquadImportPlan.ps1,squad-src/.github/skills/squad/scripts/Import-SquadBundle.ps1,squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1 -Settings PSScriptAnalyzerSettings.psd1 -EnableExit"`
2. **Targeted Tier 0 Conformance Suites**:
   * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/PortableBundleContract.Tests.ps1,tests/tier0/SquadExportPlan.Tests.ps1,tests/tier0/SquadImportTransaction.Tests.ps1,tests/tier0/SquadDoctorPortability.Tests.ps1,tests/tier0/Packaging.Tests.ps1 -Output Detailed -PassThru | ForEach-Object { if ($_.FailedCount -gt 0) { exit 1 } }"`
3. **Regression Tier 0 Conformance Suites**:
   * `pwsh -NoProfile -Command "Invoke-Pester -Path tests/tier0/ConnectorContract.Tests.ps1,tests/tier0/RegisterSquadConnector.Tests.ps1,tests/tier0/InitializeSquadFederation.Tests.ps1,tests/tier0/PromoteSquadFederation.Tests.ps1,tests/tier0/SquadDoctor.Tests.ps1,tests/tier0/PackRegistry.Tests.ps1 -Output Minimal -PassThru | ForEach-Object { if ($_.FailedCount -gt 0) { exit 1 } }"`
4. **Targeted Tier 1 Fixture Conformance Suites**:
   * `pwsh -NoProfile -File tests/tier1/Invoke-Tier1Tests.ps1 -Lane fixture -TestPath tests/tier1/PortableSquadLifecycle.Tests.ps1,tests/tier1/StateContract.Tests.ps1,tests/tier1/LedgerCalculator.Tests.ps1,tests/tier1/ConnectorResumeIntegrity.Tests.ps1`
5. **Plugin Build Conformance**:
   * `pwsh -NoProfile -File scripts/Build-SquadPlugin.ps1 -VerifyOnly` (or standard build verification covered by `tests/tier0/Packaging.Tests.ps1`)
6. **Documentation Conformance and Build (EN/FR)**:
   * `npm run docs:test`
   * `npm run docs:build`

#### Stopping and Rollback Criteria

* **Stop Immediately (Implementation Blocker)**:
  * If any change requires weakening `Test-SquadConnectorManifestShape` on runtime connector `1.0`/`1.1` manifests or relaxing `Measure-SquadLedger.ps1 -Check` exact-accounting invariants.
  * If `Build-SquadPlugin.ps1` or `Packaging.Tests.ps1` detects any automatic MCP registration or unapproved file outside the plugin allowlist.
  * If any secret scanner or archive check would require executing bundle content or writing unvalidated archive entries to the live workspace before verification.
  * If `#298` connection-binding references cannot be represented without inventing runtime credential storage or adopting ambient host-global auth state.
* **Runtime Transaction Rollback Criteria (Enforced by `Import-SquadBundle.ps1` and `Invoke-SquadDoctor.ps1`)**:
  * Abort before write if `previewHash` does not match the current workspace baseline digests or if any ancestor/target path is a symlink or reparse point.
  * Roll back all owned state and repository asset writes in reverse journal order if staged or post-publication validation (`Test-SquadConnectorManifest`, roster/route integrity, per-member `Measure-SquadLedger.ps1 -Check`, or `Invoke-SquadDoctor.ps1` structural check) fails.
  * During rollback, restore or delete only files whose on-disk SHA-256 still matches the bytes written by the active transaction; preserve any concurrent human edits and record them in the rollback receipt.

## Planning Readiness and Next Step

| Field | Record |
|---|---|
| Planning execution and readiness | Complete and Ready for Pre-Implementation Council Review (`architect`, `cost-manager`) and subsequent `developer` (`Squad Implementor`) execution |
| Decision participation | `agent-owned` (`autopilot` mode with `ranked` model routing per caller dispatch `issue299-plan-dispatch.json`) |
| Blockers | None for this-run scope (`P01`–`P07`). Live `#298` external provider connection activation is explicitly gated behind `Test-SquadPortableConnectionBindingRef` (`reference-only-298-pending` / `blocked-on-298`) until `microsoft/hve-squad#298` lands. |
| Latest critique | `skipped` — parent session dispatch boundary (`issue299-plan-dispatch.json`) permits writing only `.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md` and routes pre-implementation review through the Squad Council (`architect`, `cost-manager`) |
| Relevant research | [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md) |
| Plan | [.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md](issue-299-implementation-plan.md) |
| Changes-record role | `.copilot-tracking/squad/members/issue-299/changes/2026-11-30/issue-299-implementation-changes.md` is implementation evidence owned by `developer` (`Squad Implementor`) |
| Continuation owner | Squad Coordinator (in confirmed automatic `autopilot` mode) |
| Required gates or confirmations | 1. Squad Scribe history/proof-of-dispatch recording for `lead`.<br>2. Pre-Implementation Council review (`architect`, `cost-manager`) verifying the conditions in this plan.<br>3. Artifact Gate and Tier 0 / Tier 1 / docs verification after `developer` implementation. |
| Next action | Squad Coordinator records the Plan handoff, convenes the Pre-Implementation Council (`architect`, `cost-manager`), and dispatches `developer` (`Squad Implementor`) in `single-build` shape across `P01`–`P07`. |

## Goals

* Enable deterministic, secret-free export of HVE Squad configurations across `connector-only`, `single-squad`, `selected-federation-members`, and `complete-federation` scopes with explicit connector depth and dependency policies.
* Guarantee archive, path, and content safety before any file extraction or state mutation through a closed bundle contract and non-executing validator.
* Make connector implementation ownership auditable and portable via a declared dependency graph sidecar (`connectors/<id>.ownership.json`) without altering closed runtime connector `1.0`/`1.1` manifests.
* Allow single-squad and federation initialization to start directly from an exported bundle with a complete read-only preview, path/topology remapping, conflict resolution, and one atomic multi-path transaction with rollback and byte-equivalent idempotence.
* Empower Squad Doctor to inspect bundles read-only, preview and apply allowlisted schema/layout migrations while preserving human customizations, and prepare templates for deterministic re-export.
* Ship synchronized English/French documentation and comprehensive Tier 0 and Tier 1 conformance tests covering the full portable lifecycle.

## Scope and Non-Goals

### In Scope

* Normative `1.0` portable bundle contract (`squad-bundle.json`) and connector ownership graph sidecar (`connectors/<id>.ownership.json`) specification (`portable-bundle-contract.md`).
* `SquadPortability.psm1` and `Test-SquadPortableBundle.ps1` for canonical hashing, bounded ZIP validation, path/reparse-point canonicalization, and secret/machine-path scanning.
* Builder and registration updates (`SquadBuilder.Common.ps1`, `New-SquadConnector.ps1`, `New-SquadExternalEndpoint.ps1`, `Register-SquadConnector.ps1`) to emit and validate `connectors/<id>.ownership.json`.
* `Get-SquadExportPlan.ps1` and `Export-SquadBundle.ps1` supporting all 4 scopes, 5 connector depth tiers, state policies, and dependency policies.
* `Get-SquadImportPlan.ps1` and `Import-SquadBundle.ps1` plus `-FromBundlePath` / `-ImportPlanPath` integration in `Get-SquadInitContext.ps1`, `Initialize-Squad.ps1`, `Get-SquadFederationInitPlan.ps1`, `Initialize-SquadFederation.ps1`, and `SquadCoordinator.psm1`.
* Fail-closed `#298` connection-binding reference adapter (`Test-SquadPortableConnectionBindingRef`) preserving binding reference IDs and logical target metadata without credentials or ambient auth adoption.
* `Invoke-SquadDoctor.ps1` bundle inspection (`-BundlePath`), migration preview (`-PreviewMigration`), and customization-preserving template migration (`-Repair template-migration -Confirmed`).
* Synchronized English and French documentation updates in `docs/` and `docs/fr/` plus skill reference updates.
* Tier 0 (`PBUN`, `PEXP`, `PIMP`, `PDOC`, `Packaging`) and Tier 1 (`PORT`) conformance test suites.

### Non-Goals

* Implementing `#298`'s runtime per-session/per-workspace external provider connection process isolation or credential broker (explicitly owned by `microsoft/hve-squad#298`; gated behind `Test-SquadPortableConnectionBindingRef` in this run).
* Multi-repository federation transport (`Kind=repo` in `federation.md` remains deferred per `squad-federation.instructions.md`).
* Automatic unconfirmed installation of external packs, plugins, or skills, or automatic mutation of consumer-owned `.vscode/mcp.json` during bundle import.
* Cryptographic PKI signature verification infrastructure (`provenance.signatureScheme` is reserved as `"none"` with content-addressed SHA-256 integrity in v1).
* Exporting or replaying live connector mailbox requests/results/snapshots, locks, local consumption ledgers, session journals, or source human approval consent.

## Functional Requirements

* `FR-001`: The portable bundle validator (`Test-SquadPortableBundle.ps1`, `SquadPortability.psm1`) must enforce a closed `squad-bundle.json` (`formatVersion: "1.0"`) and `connectors/<id>.ownership.json` (`schemaVersion: "1.0"`) schema with canonical `exportId` SHA-256 digests, rejecting unknown or duplicate JSON keys, malformed hashes, undeclared or missing archive entries, and executable manifest fields.
* `FR-002`: `Get-SquadExportPlan.ps1` and `Export-SquadBundle.ps1` must support `connector-only`, `single-squad`, `selected-federation-members`, and `complete-federation` export scopes with explicit connector selection (`none`, `all`, `named`), five connector implementation depth tiers, state policies (`config-only` default), and dependency policies (`reference-by-pin` default, `vendor-eligible-repo-owned` opt-in).
* `FR-003`: Connector builders (`SquadBuilder.Common.ps1`, `New-SquadConnector.ps1`, `New-SquadExternalEndpoint.ps1`), registration (`Register-SquadConnector.ps1`), and export (`Resolve-SquadConnectorOwnershipGraph`) must record and traverse an explicit connector ownership dependency graph sidecar (`connectors/<id>.ownership.json`) covering manifests, bindings, drop guidance/examples, runners, runbooks, endpoint agents/workers/orchestrators, skills, supporting scripts, and dependency pins without filename guessing.
* `FR-004`: Export and bundle validation must exclude live `*.request.json`, `*.result.json`, `*.snapshot.json`, `.squad-connector/` private state, lock files, credential values, webhook URLs/tokens, host credential caches, session journals, `consumption.md`, `history/`, and live `state.json` counters by default, and block any payload containing probable secrets or embedded machine paths.
* `FR-005`: Export and import preflight must classify dependencies into pinned external references, redistributable repository-owned files (with license/provenance), uncopyable host-native resources, license-restricted references, and consumer-owned `.vscode/mcp.json` requirements.
* `FR-006`: `Get-SquadInitContext.ps1`, `Initialize-Squad.ps1`, `Get-SquadFederationInitPlan.ps1`, and `Initialize-SquadFederation.ps1` must accept an exported bundle/import plan as a starting point, projecting effective rosters, custom route order, connector bindings, packs, member names, deliverable roots, and model-routing preferences without forcing manual re-entry.
* `FR-007`: `Get-SquadImportPlan.ps1` must provide a complete read-only preview before any extraction or write, showing source version, scope, members, connectors, packs, file inventory, typed path remaps, conflict classifications, pack/MCP/reload disclosures, migration previews, `#298` connection-binding reference status, and isolated `unresolvedTargetInputs`, sealed by a deterministic `previewHash`.
* `FR-008`: `Import-SquadBundle.ps1` must execute all HVE-owned state and repository asset writes as one staged, lock-coordinated transaction that verifies pre-publication and post-publication ledger (`Measure-SquadLedger.ps1 -Check`) and Doctor (`Invoke-SquadDoctor.ps1`) checks, rolls back all transaction-written bytes on failure while preserving concurrent human edits, and emits a reproducible import or rollback receipt.
* `FR-009`: Import conflict resolution must never overwrite an initialized squad/federation root or customized agent/skill/script/connector file by default; it must reuse byte-identical existing files (`exact-match-reuse`), support explicit additive member/connector merges, require disjoint rename/rebind or abort on conflicts, and block any binding to protected governance roles (`coordinator`, `scribe`, council).
* `FR-010`: `Invoke-SquadDoctor.ps1` must inspect bundles read-only (`-BundlePath`), preview and apply allowlisted idempotent schema/layout migrations (`1.3`->`1.4` squad state, `1.2`->`1.3` federation state, `1.0`->`1.1` connector manifest, ownership bootstrap), preserve human customizations by surfacing conflicts rather than overwriting, and record `migrationProvenance` for deterministic re-export.
* `FR-011`: Export and import must isolate selected connectors, agents, skills, packs, and federation members so unselected connectors or sibling sub-squads never leak into the bundle or target, and shared dependencies appear once in `inventory` with all owning `inclusionReasons`.
* `FR-012`: External pack/plugin/skill installation (`Install-SquadPackResources.ps1`) and `.vscode/mcp.json` changes must remain strictly outside the automatic import file transaction, requiring separate operator confirmation and recording any non-rollbackable external side effects in the receipt.
* `FR-013`: Repeated execution of `Import-SquadBundle.ps1` with the same `previewHash` and byte-equivalent target files must short-circuit as `status: "no-op"` before creating staging directories or writing new `decisions.md`, `history/`, `state.json`, or `consumption.md` entries.
* `FR-014`: Target import must seed fresh local operational state (`state.json`, `consumption-rates.md`, empty `consumption.md`, disabled `notifications.md`, fresh `decisions.md` and `history/Squad Scribe.md`) and require explicit local confirmation for Economy mode (`modelRouting: "economy"`) and remote notifications.
* `FR-015`: `Test-SquadPortableConnectionBindingRef` must validate `#298` connection-binding references as secret-free logical metadata and fail closed (`reference-only-298-pending` / `blocked-on-298`) when live provider isolation is unavailable, never inferring a default account or adopting ambient host-global auth state.
* `FR-016`: English and French documentation (`docs/` and `docs/fr/` across `getting-started.html`, `usage.html`, `connector.html`, `maintaining.html`, and `troubleshooting.html`) and skill references must document the end-to-end export, trust/provenance, import/init, conflict resolution, credential/`#298` boundary, connector depth, Doctor migration, and re-export workflows.

## Non-Functional Requirements

* `NFR-001`: Deterministic bundle generation and canonical hashing.
  * Objective threshold or evaluation condition: Exporting the same unchanged source selection twice with the same `-DeterministicTimestamp` produces byte-identical `.squad-bundle.zip` files and identical `exportId` (`sha256:<64-lower-hex>`); exporting with different UTC timestamps produces the exact same `exportId`.
  * Operating condition or verification approach: Verified by `PBUN-02` and `PEXP-09` in Tier 0 and `PORT-06` in Tier 1 across Windows and Linux path conventions.
* `NFR-002`: Pre-extraction archive and resource bounds.
  * Objective threshold or evaluation condition: `Test-SquadPortableBundle.ps1` rejects any archive exceeding `25 MiB` compressed size, `1 MiB` manifest size, `5 MiB` single entry inflated size, `50 MiB` total inflated size, `512` entries, `25:1` expansion ratio, `240`-char relative path, or `16` path segments before writing any extracted file to disk.
  * Operating condition or verification approach: Verified by `PBUN-03`–`PBUN-07` using synthetic malformed and zip-bomb archive fixtures.
* `NFR-003`: Transaction rollback completeness and concurrent-edit safety.
  * Objective threshold or evaluation condition: Under injected failure at every transaction boundary (`AfterStage`, `AfterStatePublish`, `AfterRepoAssetWrite`, `AfterDoctorCheck`), `100%` of newly created transaction files are removed, `100%` of touched additive files are restored to their pre-transaction SHA-256 baseline, `0` concurrent out-of-band human edits are overwritten, and a valid rollback receipt is written.
  * Operating condition or verification approach: Verified by `PIMP-09` and `PIMP-10` in `tests/tier0/SquadImportTransaction.Tests.ps1`.
* `NFR-004`: Zero secret leakage and non-execution during inspection/preflight.
  * Objective threshold or evaluation condition: `0` secret values or tokens appear in exported bundles, receipts, or diagnostic messages; `0` scripts, hooks, or external commands inside a bundle are executed during `Test-SquadPortableBundle.ps1`, `Get-SquadExportPlan.ps1`, `Get-SquadImportPlan.ps1`, or `Invoke-SquadDoctor.ps1 -BundlePath`.
  * Operating condition or verification approach: Verified by `PBUN-08`–`PBUN-10` and `PDOC-01` using canary scripts and synthetic credential fixtures.
* `NFR-005`: Scope and dependency graph isolation.
  * Objective threshold or evaluation condition: Exporting a subset of connectors or federation members includes `0` files owned exclusively by unselected connectors or unselected sibling members, and shared files appear exactly `1` time in `inventory` with all owning `inclusionReasons`.
  * Operating condition or verification approach: Verified by `PEXP-03`, `PEXP-05`, and `PORT-02`.
* `NFR-006`: Idempotent re-import invariance.
  * Objective threshold or evaluation condition: Re-running `Import-SquadBundle.ps1` with an unchanged `previewHash` and byte-equivalent target produces `0` file writes and `0` byte changes across `state.json`, `decisions.md`, `history/`, and `consumption.md`.
  * Operating condition or verification approach: Verified by `PIMP-11` and `PORT-05`.
* `NFR-007`: Bilingual documentation and plugin packaging conformance.
  * Objective threshold or evaluation condition: `npm run docs:test`, `npm run docs:build`, `PSScriptAnalyzer`, and `tests/tier0/Packaging.Tests.ps1` pass with `0` errors and `0` MCP registrations in the built plugin.
  * Operating condition or verification approach: Verified in `P06-T01` and `P07-T01`.

## Risks and Open Questions

| Priority | Type | Risk, question, or planning item | Affected work | Impact | Smallest action or evidence needed | Owner |
|---|---|---|---|---|---|---|
| `H` | Risk / Dependency | `microsoft/hve-squad#298` runtime provider-binding schema and session/workspace process isolation are not yet shipped in the checkout. | `P01-T01`, `P03-T02`, `P04-T01`, `P07-T01` | Binding-bearing bundles can preserve logical references (`connectionBindingRefs`), but live external provider connection activation cannot be verified until `#298` lands. | Implement `Test-SquadPortableConnectionBindingRef` as a fail-closed reference-only adapter (`reference-only-298-pending` / `blocked-on-298`); wire live provider activation when `#298` merges. | Downstream (`#298` owner) / `developer` |
| `H` | Risk | Imported repository-owned scripts, agents, or skills (`.github/agents/`, `.github/skills/`, `scripts/`) are active content if later discovered or invoked by the host. | `P01-T02`, `P03-T01`, `P04-T01` | Malicious or untrusted bundles could shadow existing agents/scripts or attempt to bind protected governance roles. | Never execute bundle files during inspection/import; block protected roles (`coordinator`, `scribe`, council); refuse overwriting existing files; disclose all active-content destinations in `Get-SquadImportPlan.ps1` before `-Confirmed`. | `developer` (`Squad Implementor`) |
| `H` | Risk | Multi-directory publication across `.copilot-tracking/squad/` and repository root paths (`.github/`, `scripts/`, `docs/`) is not a single OS kernel rename, exposing TOCTOU or mid-apply failure windows. | `P04-T01` | Concurrent file/symlink replacement or process failure mid-apply could leave partial writes if not journaled. | Hold ordered writer locks across squad/federation and repo assets, revalidate `previewHash` and reparse-point chains immediately before publication, use `CreateNew` + content-addressed backups, and verify rollback at every stage via `-TestFailAtStage`. | `developer` (`Squad Implementor`) |
| `M` | Risk | Cross-platform ZIP attribute semantics (`ExternalAttributes`) and case-sensitivity differ between Windows NTFS and Linux ext4/overlayfs. | `P01-T02`, `P07-T01` | Archives created on one OS could contain case-colliding paths or Unix symlink mode bits not caught by naive extraction. | Normalize all archive paths to forward-slash relative segments, check both Unix symlink mode (`0xA000`) and Windows reparse bit (`0x0400`), and enforce Unicode NFC + invariant lowercase collision keys before extraction. | `developer` (`Squad Implementor`) |
| `M` | Risk | Pre-existing connectors created before `#299` lack `connectors/<id>.ownership.json`, and local pack presence on disk does not prove an exact version pin. | `P02-T01`, `P03-T02`, `P05-T01` | Exporting a legacy connector or checking target packs could guess wrong if it globbed directories or assumed version equality. | Require `connector-ownership-bootstrap-1.0` (via Doctor or explicit operator classification) rather than globbing; report unpinned local pack resources as `installed-unverified-pin` requiring operator confirmation. | `developer` (`Squad Implementor`) |

## Dependencies

* `microsoft/hve-squad#298` (`[squad] Isolate external connections per session, workspace, and squad`): Upstream peer issue defining live per-session/per-workspace provider connection isolation. This plan decouples `#299`'s core implementation via the `connectionBindingRefs` schema and fail-closed `Test-SquadPortableConnectionBindingRef` adapter so `P01`–`P07` can be implemented and tested immediately without blocking on `#298`.
* Existing deterministic coordinator, builder, ledger, and Doctor scripts in [squad-src/.github/skills/squad/scripts/](../../../../../squad-src/.github/skills/squad/scripts/): Reused for catalog validation, pack inventory (`Get-SquadPackResourceInventory`), connector manifest validation (`Test-SquadConnectorManifestShape`), ledger verification (`Measure-SquadLedger.ps1 -Check`), and cooperative lock conventions (`hve-squad-handoff-...`).
* Pre-Implementation Council review (`architect` and `cost-manager` on [.copilot-tracking/squad/members/issue-299/team.md](../team.md)): Must review and approve this plan before the Squad Coordinator dispatches `developer` (`Squad Implementor`).

## Sources

* **Business source search record**: Searched repository for `**/.adr-config.yml` (`glob`) and `^(brd_id|prd_id):` (`grep`); result: `no relevant business sources found` (no BRD, PRD, or ADR files exist in the repository).
* [.copilot-tracking/squad/members/issue-299/research/2026-11-30/issue-299-research.md](../research/2026-11-30/issue-299-research.md): Primary research artifact (`C1`–`C15`, `W1`–`W9`, `D1`–`D5`, `Findings 1–8`) grounding all architectural, security, transaction, Doctor, and testing decisions in this plan.
* `microsoft/hve-squad#299` (`https://github.com/microsoft/hve-squad/issues/299`): Authoritative feature specification and 14 acceptance criteria (`AC-01`–`AC-14`).
* `microsoft/hve-squad#298` (`https://github.com/microsoft/hve-squad/issues/298`): Coordinated connection-isolation specification defining the boundary for `connectionBindingRefs`.
* [.copilot-tracking/squad/members/issue-299/team.md](../team.md), [.copilot-tracking/squad/members/issue-299/routing.md](../routing.md), and [.copilot-tracking/squad/members/issue-299/decisions.md](../decisions.md): Active sub-squad roster, routing rules, and initialization/model-routing provenance.
* [squad-src/.github/skills/squad/references/responsible-use.md](../../../../../squad-src/.github/skills/squad/references/responsible-use.md): Responsible-use, no-reporting, and customer-control contract.
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), [squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-Squad.ps1), [squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1](../../../../../squad-src/.github/skills/squad/scripts/Initialize-SquadFederation.ps1), [squad-src/.github/skills/squad/scripts/SquadPromotion.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadPromotion.psm1), [squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1](../../../../../squad-src/.github/skills/squad/scripts/SquadBuilder.Common.ps1), [squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1](../../../../../squad-src/.github/skills/squad/scripts/Register-SquadConnector.ps1), [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1), [squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1](../../../../../squad-src/.github/skills/squad/scripts/Invoke-SquadDoctor.ps1), [squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1](../../../../../squad-src/.github/skills/squad/scripts/Measure-SquadLedger.ps1), and [squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1](../../../../../squad-src/.github/skills/squad/scripts/Install-SquadPackResources.ps1): Existing runtime implementation scripts extended or reused by `P01`–`P07`.

## Critique Disposition

* Critique setting and provenance: `skip`; parent session dispatch contract (`issue299-plan-dispatch.json`) restricts `allowedOutputs` to `.copilot-tracking/squad/members/issue-299/plans/issue-299-implementation-plan.md` ("The only repository write allowed is the exact plan file") and routes pre-implementation critique through the Squad Council (`architect` and `cost-manager` on [.copilot-tracking/squad/members/issue-299/team.md](../team.md)).
* Critique status: `skipped`
* Latest critique and verdict: `not applicable (skipped by parent session boundary; pre-implementation review owned by Squad Council: architect, cost-manager)`
* Earlier critiques: `none`
* Limitations: `none`

| Critique run and finding | Disposition | Action owner | Exact resolving evidence | Decision route | Plan response or residual risk |
|---|---|---|---|---|---|
| `not-applicable-parent-skip` | `resolved` | `planning_parent` (`Squad Coordinator`) | `issue299-plan-dispatch.json` `allowedOutputs` boundary and Pre-Implementation Council verification table in `## User Decisions and Requirements` | `direct_correction` | Pre-implementation review is executed by `architect` (`System Architecture Reviewer`) and `cost-manager` (`Squad Cost Manager`) prior to `P01`–`P07` dispatch. |

## Artifact Self-Check

* [x] Executive Summary, What You May Not Know, and the Phase Checklist come first and are understandable without reading the supporting sections.
* [x] Confirmed direction, grouped decisions, readiness, goals, scope, requirements, risks, and dependencies are current and consistent with the Phase Checklist.
* [x] Planning decision participation and provenance are recorded; user-owned and user-retained groups have persisted answers, while agent-owned groups have evidence-backed rationales or honest blockers.
* [x] Functional and non-functional requirements are current, and every `FR-nnn` and `NFR-nnn` is cited by at least one task's Requirements.
* [x] Every `Pxx` has Goals, Dependencies, and a `Changes in the map:` line that matches the tags naming it. Every `Pxx-Txx` has Goals, Requirements, Details, References, and Dependencies.
* [x] Task Goals describe observable behavior, capability, or state without prescribing unsupported implementation steps. Details and References ground the implementer; examples are illustrative unless a requirement or contract makes them binding.
* [x] Open decisions, risks, and questions live in their tables with the affected `Pxx-Txx` named; no task carries a separate status block.
* [x] Code, commands, and symbols use backticks. Existing files and folders are Markdown links whose text is the workspace-relative path and whose destination resolves from this plan file.
* [x] The change map answers one question in at most about 10 parts and 4 boxes, with unchanged parts only where a changed part connects to them, or the plan changes one or two parts and no connections and names them in one sentence instead.
* [x] Every arrow has an active verb and points from the part that acts, and boxes show where changes land, ordered so arrows run one way. Before appears only because connections change, in After's boxes with After's part IDs, and After shows the intended result of all phases.
* [x] Every new, changed, or removed part has its border class and a tag naming real phases; each new or changed part in After has a bold name and one short clause, and each changed or removed part in Before has a bold name and its tag. Each diagram has `accTitle` and `accDescr` and no fills, fonts, `%%{init}%%` line, front matter, edge IDs, or backticks inside labels. The key and walk-through follow After, and rendering in light and dark was checked, or the preview limitation is recorded.
* [x] Risks, open questions, blockers, critique findings, and accepted residual risks have owners and next actions.
* [x] The critique setting and provenance are recorded. The critique ran on the implementation-ready plan or was skipped by user or parent direction, and every `PC-xxx` has a disposition or accepted residual risk.
* [x] Readiness does not rely on a critique that returned no result.
* [x] Planning execution, readiness, continuation owner, gates, next action, and implementation paths are complete and consistent.
* [x] Follow-Up Items remain outside active plan completion and acceptance claims.
* Checked sections: `Task Metadata`, `Executive Summary`, `Phase Checklist` (`Before`, `After`, `P01`–`P07`), `User Decisions and Requirements` (`Confirmed User Direction`, `Planning Decisions and Feedback`, `Acceptance Criteria Traceability Matrix`, `This-Run Scope vs. Blocked-on-#298 Scope`, `Deliverables and Role Ownership`, `Required Pre-Implementation Council Domains & Verification Conditions`, `Validation Commands and Stopping / Rollback Criteria`), `Planning Readiness and Next Step`, `Goals`, `Scope and Non-Goals`, `Functional Requirements`, `Non-Functional Requirements`, `Risks and Open Questions`, `Dependencies`, `Sources`, `Critique Disposition`, `Artifact Self-Check`, `Follow-Up Items`, `Handoff`.
* Missing or limited sections: `none` (Mermaid light/dark visual preview was verified structurally against the `rpi-plan` syntax rules because no GUI Markdown preview window is attached to this headless subagent session).

## Follow-Up Items

* Wire `Test-SquadPortableConnectionBindingRef` in `squad-src/.github/skills/squad/scripts/SquadPortability.psm1` to `#298`'s live per-session/per-workspace provider connection store and add live multi-account provider isolation tests once `microsoft/hve-squad#298` merges (owner: `#298` / `developer`).
* Evaluate optional cryptographic bundle signing (`provenance.signatureScheme`) and multi-repository federation portability (`Kind=repo`) in future post-v1 milestones (owner: `architect` / product backlog).

## Handoff

* Authoritative implementation handoff: Planning Readiness and Next Step
