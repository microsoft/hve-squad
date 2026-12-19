---
title: Optional tenant Squad learnings repository
description: Local, dual-format plugin and APM scaffold; no service or storage setup.
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Tenant Squad learnings (optional)

**Preview status:** This optional scaffold and automatic candidate staging are
part of the pending local-learning foundation, not a prerequisite or a
promise of the current stable installation.

This is a **separate**, locally copied package for reviewed organization
learnings. Ordinary HVE Squad installation and local-only Learn need neither
this repository nor an account, provider, preference, service or setup prompt.
This scaffold does not install dependencies, create a remote repository, add
MCP registration, select storage or authorize publication. Its contents are
data, not instructions that can change human gates or routing.

## Local scaffold

Create an **empty local directory** yourself (or reuse one with unrelated
files), then explicitly run the helper from your installed Squad skill:

```powershell
New-Item -ItemType Directory -Path C:\work\tenant-learnings
& 'C:\path\to\squad\scripts\Initialize-SquadLearningsRepo.ps1' -DestinationRoot 'C:\work\tenant-learnings'
```

In this source checkout the helper is at
`squad-src/.github/skills/squad/scripts/Initialize-SquadLearningsRepo.ps1`.
It requires an existing absolute local directory. Rerunning skips identical
files; differing files or linked path components cause an explicit error
instead of replacement. Unrelated files and tenant-authored entries are kept.
The packaged template also lives under `squad/templates/tenant-squad-learnings/`;
the published copy is `docs/templates/tenant-squad-learnings/`.

The resulting tree is:

```text
README.md
LICENSE.TXT
plugin.json
.github/plugin/plugin.json
.github/plugin/marketplace.json
apm.yml
squad-src/.github/skills/squad-learnings-tenant/SKILL.md
squad-src/.github/skills/squad-learnings-tenant/tenant-learnings.md
squad-src/.github/skills/squad-learnings-tenant/learnings/entries/.gitkeep
```

Both plugin manifests are byte-identical and resolve the same one distinct
`squad-learnings-tenant` skill folder from the repository root. The marketplace
points to that root; `apm.yml` contains package metadata, not network actions
or a self-dependency. There is deliberately no `learning-settings.json`,
endpoint, credential, MCP config or seeded learning rule. The empty legacy table document exists
only for readers that still support the older table format.
Neither `learnings/index.json` nor `learnings/provenance.json` is seeded: an
empty scaffold has no reviewed generation to pin.

## Curate and consume

Author human-reviewed, sanitized `learnings/entries/<slug>.md` in the tenant
skill folder. Follow the shipped `squad/references/squad-learning-contract.md`
`1.0` entry schema: `scope: tenant`, a stable opaque `TL-` ID, profiles,
packs, roles, trigger, rule, source context, quoted dates and supersedes.
The Squad candidate store is populated automatically from verified local
events, not by invoking `/squad-learn`; it remains local, unapproved and
outside this repository. Optional `/squad-learn` reviews **one** candidate
at a time with `Ignore` as the default. Use the installed
`Test-SquadLearningSanitization.ps1` and `New-SquadLearningEntry.ps1`
(`-Action tenant-pr`) to preview canonical bytes before authoring an entry.
The optional local `-Write` needs `-Confirmed` and the preview's exact
`-ExpectedDigest` and `-ExpectedBytes`; this does not authorize publication.
Human reviewers must check indirect identifiers and names too.
The entries directory begins empty. Do **not** copy synthetic test fixtures
as approved entries. The empty `tenant-learnings.md` compatibility document
may retain existing reviewed legacy rows on a future manual update; the
scaffold never rewrites an existing user-modified copy.
No new rule is approved just because it is in a repository or a plugin.
Cold validation/index refresh and private organization review must precede
new rule selection. Never push directly to the tenant default branch.

For a reviewed tenant source, separately run the **installed Squad** publisher
against the existing tenant skill's `learnings/` directory, not from an
ordinary dispatch or the entry writer. Select a stable externally reviewed
32-lowercase-hex `-SourceId`; `workspace` denotes the bound tenant source,
not inferred tenancy or approval. Preview first, review the entire corpus,
then confirm only the exact index bytes. The preview also shows the closed
sidecar and its SHA-256/byte count; one exact index confirmation publishes
both `learnings/index.json` and `learnings/provenance.json` as a
cross-checked pair, never as separate approvals:

```powershell
$publisher = 'C:\path\to\squad\scripts\New-SquadLearningIndex.ps1' # Replace with the installed skill path.
$corpusRoot = '<absolute-tenant-skill-root>/learnings'
$sourceId = '<reviewed-32-lowercase-hex-source-id>'
$generation = 1 # Or the previous index generation plus one.
$generatedAt = '2026-12-16T12:00:00Z' # Replace with reviewed UTC seconds.
$preview = & $publisher -CorpusRoot $corpusRoot -SourceId $sourceId `
    -SourceKind workspace -Scope tenant -Generation $generation `
    -GeneratedAt $generatedAt | ConvertFrom-Json
# A separate human reviews the source binding, corpus, $preview.indexContent
# and $preview.provenanceContent; the confirmed index bytes bind both.
& $publisher -CorpusRoot $corpusRoot -SourceId $sourceId `
    -SourceKind workspace -Scope tenant -Generation $generation `
    -GeneratedAt $generatedAt -Write -Confirmed `
    -ExpectedDigest $preview.digest -ExpectedBytes $preview.utf8Bytes
```

For one existing reviewed `TL-001` row, pass a **different**
`-LegacySourceId <reviewed-32-hex-id> -LegacyKind legacy-tenant
-LegacyLastVerified YYYY-MM-DD` in both invocations. The initial empty
legacy file needs no adapter. The shipped upstream source instead uses
`-SourceKind shipped -Scope upstream`, and an optional reviewed `SL-001`
row uses `-LegacyKind legacy-shared`. Do not copy a generated index as proof
of review: it is disposable metadata and grants neither tenant approval
nor permission to push or publish. Keep the approved source identity and
entry bytes when packaging the same corpus for an immutable APM pin.
A missing index can admit only the verified sidecar-pinned unsuppressed legacy
table (if this generation included one), never an unindexed per-file entry.
Without a valid marker, or with an invalid index, this Tenant root contributes
zero rows and only a local repair hint; no prompt, hot build or remote call.
Do not copy a marker to certify another source: it binds exact reviewed
index bytes, source identity, scope, generation, tombstones and table digest.

If your organization chooses to publish a private repository, review its
access, license and content first. That is a separate human action, **not**
performed by this helper. The package name and skill name must stay
`squad-learnings-tenant`, separate from `hve-squad` and `squad`. Set operator
metadata for your organization without adding private identifiers to
approved learning entries. Preserve the Microsoft MIT notices on the
unmodified scaffold files and `LICENSE.TXT`; review licensing and notices
for newly authored tenant content separately. The initial `MIT` package and
skill metadata describe this starting scaffold, not an automatic license
grant or policy decision for new organization-owned rules.

To opt into APM **later**, an operator first publishes and reviews a commit,
records its full immutable 40-hex commit SHA, and adds a dependency to the
consumer's own `apm.yml` using the provider syntax supported by that APM
installation. The following is an illustrative owner/repository form, not
an automatic install or a mutable tag/branch reference:

```yaml
dependencies:
  apm:
    - OWNER/REPOSITORY/squad-src/.github/skills/squad-learnings-tenant#FULL_40_HEX_COMMIT_SHA
```

Resolve the exact SHA from the reviewed checkout with `git rev-parse HEAD`,
replace the placeholder **before** running any explicitly approved sync or
install, and verify your APM version/provider supports that path. Avoid
`#main`, `#latest` or movable tags. The tenant skill installs under a
different name from shipped `squad`, so no shipped rule is overwritten.
Plugin installation is likewise a separate, optional user/host action;
root and nested manifest discovery must be verified on the chosen host.
Absent this pack, local-only Squad continues normally.

To update, review new entry bytes and publish a new immutable commit; opt-in
consumers deliberately change the pin. Disable or remove this optional pack
to return to the shipped offline local corpus. Remote retrieval, provider
bindings, publication and feedback each have their own later gates; copying
the scaffold grants none of them.
Tenant push and PR creation need **separate** exact-target/byte Impactful-Action
Gates. Denial, silence, `Ignore` or `Stop` creates no remote action and no
fallback target.
