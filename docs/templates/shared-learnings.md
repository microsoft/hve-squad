---
title: Shared learnings
description: Pending local-learning foundation and optional, human-reviewed promotion to a separate tenant package or public upstream corpus.
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

## Automatic locally; sharing only by choice

**Preview status:** The automatic candidate staging and reviewed per-file
selection below are pending local-foundation behavior, not a promise of the
current stable installation. Existing offline learning remains available
without IQ or a service.

Verified verdict, handoff and accepted-review signals can stage a compact
sanitized candidate automatically in the selected Squad/member root. The
offline selector uses only **approved** entries; a candidate is not an active
rule. Ordinary plugin/APM installation and local learning need no account,
storage setting, service or `/squad-learn` invocation. Live memory stays local,
is not exported, and cannot authorize publication. `/squad-learn` is an
optional manual review surface with **Ignore** as the default equal choice.

The cold `squad/references/squad-learning-contract.md` `1.0` format is one
entry per `learnings/entries/<slug>.md`, with closed YAML frontmatter:
`schemaVersion`, opaque `id` (`SL-`, `TL-` or `LL-`), `scope`, `profiles`,
`packs`, `roles`, `trigger`, `rule`, `source_context`, `date_added`,
`last_verified` and `supersedes`. Stable slug and ID do not use a sequential
counter or a title. Approved old `shared-learnings.md`/`tenant-learnings.md`
rows remain readable for compatibility; new work does not append to them.
The installed selector reads a bounded validated index, not all entries or
staged candidates on every turn. After review and a local write, publish a
separately cold-validated index generation before the rule is selectable. The
index is a disposable derivative of an already approved corpus, not an
approval. Neither entry writing nor ordinary dispatch auto-runs the publisher.

## Prepare one exact-byte preview

Use the installed `Test-SquadLearningSanitization.ps1` and
`New-SquadLearningEntry.ps1` before any local write or remote proposal.
Supply a closed local JSON payload (or an explicit staged candidate ID and
human-supplied applicability, context, slug and dates) and the existing
scope-bound authoring root. Preview returns canonical UTF-8 bytes, their
digest and byte count, and a **non-executing** promotion plan. If a human
chooses the local write, rerun with `-Write -Confirmed -ExpectedDigest
<preview-digest> -ExpectedBytes <preview-utf8Bytes>`. Changed bytes, unsafe
fields, collisions and unknown supersession are refused without overwrite.
The local confirmation is not permission to publish.

## Independently publish one cold local generation

After confirming the entry write, review **all** entries under the selected
root, any legacy row, the source registry binding and the publisher preview.
The installed helper `New-SquadLearningIndex.ps1` never contacts a network or
model and does not infer a tenant or trust from entry text. Supply an explicit
stable, externally reviewed 32-lowercase-hex source ID, `-SourceKind workspace`
and `-Scope local`; use generation `1` for the first index, otherwise exactly
the previous generation plus one. Supply an explicit UTC seconds timestamp
and reuse it on confirmation:

```powershell
$publisher = './squad-src/.github/skills/squad/scripts/New-SquadLearningIndex.ps1' # Source checkout; replace with the installed skill path elsewhere.
$corpusRoot = '<absolute-selected-squad-root>/learnings'
$sourceId = '<reviewed-32-lowercase-hex-source-id>'
$generation = 1 # Or the next generation after the existing index.
$generatedAt = '2026-12-16T12:00:00Z' # Replace with the reviewed UTC seconds.
$preview = & $publisher -CorpusRoot $corpusRoot -SourceId $sourceId `
    -SourceKind workspace -Scope local -Generation $generation `
    -GeneratedAt $generatedAt | ConvertFrom-Json
# A separate human reviews the entire approved corpus, identity,
# and $preview.indexContent before confirming the exact index bytes.
& $publisher -CorpusRoot $corpusRoot -SourceId $sourceId `
    -SourceKind workspace -Scope local -Generation $generation `
    -GeneratedAt $generatedAt -Write -Confirmed `
    -ExpectedDigest $preview.digest -ExpectedBytes $preview.utf8Bytes
```

In the shipped upstream source use `-SourceKind shipped -Scope upstream`;
the private tenant source uses `-SourceKind workspace -Scope tenant`. When
a reviewed `SL-001` or `TL-001` table row is included, supply a **distinct**
`-LegacySourceId`, matching `-LegacyKind legacy-shared|legacy-tenant`, and
human-verified `-LegacyLastVerified YYYY-MM-DD` in both calls. Empty legacy
tables are not indexed. A linked path, unsafe or oversized entry, ambiguous
supersession, changed identity or stale confirmation refuses without replacing
the previous index. Never run this during an ordinary turn or as a substitute
for source review, tenant moderation, or an external action gate.

Deterministic checks reject secrets, credentials, email, network locators,
absolute/UNC paths, GUIDs, upstream organization/repository slugs,
delimiter/control and instruction-like text, including split cross-field
identifiers. The reviewer must additionally check customer/individual names,
unique incident details and indirect identifiers, and generalize them.
Never paste memory, raw history or a rejected value into a PR or issue.

## Choose a separately gated destination

* **Local organization bootstrap:** An optional `-Bootstrap` preview names
  `Initialize-SquadLearningsRepo.ps1`. On explicit local request, this helper
  copies an empty [dual plugin/APM tenant package](tenant-squad-learnings/README.md)
  into an existing local directory. It does not create a remote repository,
  install, connect or choose storage. Any later remote step has its own gate.
* **Private tenant PR:** Prepare `scope: tenant`, `TL-` entry files in the
  separate `squad-learnings-tenant` source. Verify the existing organization
  repository binding. Request distinct exact-target/byte approvals before a
  push and a PR; an organization's reviewers control the merge. **No direct
  tenant push** or automatic fallback when the selected target is unavailable.
* **Public upstream fork/PR:** Prepare `scope: upstream`, `SL-` entry files
  under `squad-src/.github/skills/squad/learnings/entries/`, with the Microsoft
  MIT header and a `.changes/unreleased/` fragment. Fork, push and PR each
  require their own Impactful-Action Gate. A maintainer reviews and merges;
  no direct write to the public corpus or automatic publication.
* **Public `[learning]` issue:** If no fork is preferred, preview a sanitized
  issue body using the [issue template](../../.github/ISSUE_TEMPLATE/propose-shared-learning.md).
  Issue creation is separately gated; maintainer triage is not approval.

Neither a plan, local `-Confirmed`, storage preference nor candidate status is
a remote approval. Silence, `Ignore`, denial or `Stop` means no external call.
Approved and pinned plugin/APM copies retain the same entry bytes and ID;
consumers opt into a new reviewed version rather than following a mutable
branch. See [Contributing](../../CONTRIBUTING.md) for upstream change
fragments and [tenant scaffold](tenant-squad-learnings/README.md) for local
bootstrap and immutable APM pinning.
