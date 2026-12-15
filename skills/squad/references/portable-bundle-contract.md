---
description: "Closed, deterministic Squad portable-bundle and import transaction contract."
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Portable Bundle Contract

Portable bundles package selected repository-owned Squad configuration. They never
claim that an inspected archive, a hash, or a generated agent is safe to execute.

## Bundle format

Format `1.0` is a ZIP archive with one `squad-bundle.json` manifest and an
ordinally sorted, bounded inventory. The manifest is strict UTF-8 JSON with no
duplicate keys, comments, trailing commas, executable fields, or unknown fields.
Entries and manifest inventory must match exactly.

The manifest records:

* `formatVersion`, producer `product`, pinned `productVersion`, and source
  schema versions;
* canonical content-based `exportId` and UTC `exportedAtUtc`;
* object `kind` and selected federation members;
* effective roster, routes, connector bindings, and federation alignment;
* each inventory path, byte count, SHA-256, classification, destination role,
  and inclusion reason;
* connector ownership and declared dependencies;
* external pack, plugin, skill, MCP, and host dependency pins/disclosures;
* typed root mappings, runtime capabilities, compatibility range, policy, and
  reserved provenance/signature fields.

Archive entries use forward-slash repository-relative paths. Absolute, drive,
UNC, dot-segment, alternate-stream, reserved-device, control-character,
trailing-dot/space, duplicate, or case-colliding names are refused. Directory
entries, links, symlinks, reparse-point sources and destinations, unknown file
types, oversized entries/inventories, and excessive expansion are refused
before extraction. The current limits are 512 inventory entries, 240 characters
and 16 segments per path, 5 MiB per file, 25 MiB compressed archive, 50 MiB
inflated total, 1 MiB manifest, and a 25:1 per-entry expansion ceiling.

Files are regular ZIP entries with normalized `1980-01-01T00:00:00Z` timestamps.
The canonical descriptor excludes the separately reported export timestamp.
Repeated exports with the same selected content and supplied `-ExportedAtUtc`
must have explainable or identical archive bytes.

## Export scopes and exclusions

`Get-SquadExportPlan.ps1` previews one connector, one squad, selected members, or
an entire federation. Connectors are excluded by default; excluded connectors
and their additive `Squad Connector` roster/route rows are omitted from the
exported projection. Deeper connector selection requires
`connectors/<id>.ownership.json` (or `.copilot-tracking/squad/connectors/<id>.ownership.json`);
it never infers ownership from filenames or a mailbox walk. Shared dependencies
appear once.

Exporting configuration does not include:

* `*.request.json`, `*.result.json`, `*.snapshot.json`, `.squad-connector/`,
  private connector state, locks, or pending tasks;
* credentials, host credential stores, connection strings, signed URLs, private
  keys, bearer tokens, absolute machine paths, or session caches;
* consumption ledgers, rates, run history, decisions, notifications, import
  receipts, or mutable operational state.

Probable secret findings block the export and import. Real secret material is not
overrideable or silently redacted. A history mode is separate from configuration
export and remains disabled in this format.

## Import and trust boundary

`Get-SquadImportPlan.ps1` validates the complete archive without extraction and
shows selected scope, members, connectors, dependency disclosures, typed target
paths, exact-match reuse, blockers, migrations, and unresolved target-only
values. `Import-SquadBundle.ps1` requires the exact reviewed plan hash and
`-Confirmed`.

Fresh single-squad and federation projections are staged through the supported
initializers after staging bundled repo-owned `.github/agents` and `.github/skills`.
Existing initialized roots are never overwritten by default, and pre-existing
target directories are never deleted on pre-cutover rollback. Connector-only
import uses `Register-SquadConnector.ps1`; conflicting binding identity, role,
path, agent, skill, or script bytes block the transaction. Content-identical
target files may be reused. Repeat import returns `no-op` only when the receipt,
all inventory hashes, and all `targetStateHashes` (`team.md`, `routing.md`,
`federation.md`, `meta-routing.md`, `decisions.md`, `state.json`) match on disk.

Owned writes acquire the canonical per-root `hve-squad-handoff-<16hex>.lock`,
refuse stale `.squad-import-*` or `.squad-promotion-*` directories, and publish
atomically. Failure restores touched state and removes only files that the
transaction created. Pack projections record explicit `declined` external-skill
decisions in `decisions.md` rather than auto-approving external packs. External
package installation and MCP/host writes are disclosed separately and are never
performed by the importer. Receipts record bundle and plan hashes, selected
scope, imported/skipped files, `targetStateHashes`, `migratedFileHashes`,
conflicts, migrations, dependency outcomes, and validation.

Imported Markdown, JSON, scripts, agents, skills, runbooks, and manifests remain
untrusted. Inspection does not execute them. All shipped/installed HVE Squad and
HVE Core agent and skill identities, protected governance roles, connector
bypasses, workflow/hook/instruction destinations, and ambient credential use are
refused or staged inactive.

## Connection references

Connector `Binding ID` is a portable role-to-manifest identity. Provider
connection identity is governed by `connection-binding-contract.md` (#298).
During `Get-SquadExportPlan.ps1`, concrete target values (`organization`, `project`,
`owner`, `repo`, `site`, `tenantId`, `subscriptionId`, `endpointHost`, etc.) and
`authRef` references in `connections.json` are stripped; only `connectionBindingRefs`
(`bindingId`, `provider`, `serverId`, `requiredTargetKeys`, `allowedRoles`,
`allowedOperations`, `isolationMode`) are recorded in `squad-bundle.json`.
On `Get-SquadImportPlan.ps1` and `Import-SquadBundle.ps1`, callers may pass
`-ConnectionBindingMap <hashtable>` to map imported `connectionBindingRefs` to
validated target-workspace bindings (`status: "active"`). Unmapped references remain
`status: "target-specific-pending-298"` and require `-AllowPendingConnectionRefs` to
stage an inactive stub `connections.json` (`status: "pending-connection-binding-298"`)
and change connector defaults to `original` (or `ask` for additive roles) until
rebound. `Resolve-SquadConnectorDispatch.ps1` and `New-SquadDispatchPlan.ps1` fail
closed (`pending-connection-binding-298`) if dispatch targets an unresolved binding.
Neither bundle import nor inspection activates ambient host credentials.

## Doctor and re-export

`Invoke-SquadDoctor.ps1 -BundlePath <bundle>` performs the same non-executing
bundle validation without requiring a squad root, and `-PreviewMigration` /
`-Repair template-migration -Confirmed` previews or applies allowlisted schema
migrations (`squad` `1.0`..`1.3` -> `1.4`, `federation` `1.0`..`1.2` -> `1.3`,
`connector` `1.0` -> `1.1`). Unsupported migrations block; the current writer
accepts format `1.0` only. A migration must be allowlisted, idempotent, preserve
customizations, run against a staged projection, and record source/target
versions before deterministic re-export.

## Commands

1. Run `Get-SquadExportPlan.ps1`; review every inclusion, omission, dependency,
   and secret/path finding.
2. Run `Export-SquadBundle.ps1` with the exact plan hash and `-Confirmed`.
3. Run `Test-SquadPortableBundle.ps1` or `Invoke-SquadDoctor.ps1 -BundlePath`.
4. Run `Get-SquadImportPlan.ps1` in the target and resolve every blocker.
5. Run `Import-SquadBundle.ps1` with the exact plan hash and `-Confirmed`.
6. Re-run Doctor and ledger checks, then retain the import receipt for diagnosis
   and exact re-import no-op detection.
