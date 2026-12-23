---
name: squad-learning-review-flow
description: "Cold procedure for the squad-learning-review skill: claim, the one decide action, the standing route, the outbox, Global batch confirmation, export, undo, index refresh and pending learnings at Autopilot and autonomous human stops."
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "1.0"
  last_updated: "2026-12-23"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Learning Review Flow

Cold detail for the `squad-learning-review` skill. Load it only on entry to
that skill. The [learning contract](squad-learning-contract.md) stays the
authority for entries, indexes and settings.

## Where each choice goes

| Choice | Destination | Scope and ID | Used in | In git |
|---|---|---|---|---|
| Keep private | `<squadRoot>/learnings/entries/<slug>.md` | `local`, `LL-` | Only this user's briefs in this clone (the selected root or member) | No |
| Save to this project | `.github/squad-learnings/entries/<slug>.md` | `project`, `PL-` | Every brief in the repository once merged; every member squad shares the one folder | Yes: it rides in the feature pull request and is reviewed with the code |
| Propose to organization | `<squadRoot>/learning-outbox/organization/<id>.json` until exported | `tenant` projection, `TL-` | Organization consumers after an exported pull request and moderation | No |
| Propose publicly to Global | `<squadRoot>/learning-outbox/global/<id>.json` until one batch confirmation | `upstream` projection, `SL-` | Everyone after an exported pull request and maintainer moderation | No |
| Ignore | Nothing | none | n/a | n/a |

Dismissal, silence, denial and `Stop` save nothing for that candidate.

## 1. Verify and claim

* Turn close: pass the committed receipt to
  `scripts/Invoke-SquadLearningReview.ps1 -SquadRoot <root> -ReceiptPath
  <saved receipt> -HostIdentity <host label>` with `-Action offer`, then
  `-Action claim`. It verifies the active root or member, receipt and
  provenance, freshness, host intent and a single live claim.
* Autopilot or autonomous human stop: see section 7.
* Explicit revisit: read only the existing validated
  `learning-candidates.json` in the active root through
  `Read-SquadLearningCandidateState` in `scripts/SquadLearningCandidates.psm1`,
  then start a fresh `-ManualReview -ManualIntentId <new 32-hex>`
  transaction (also after a claim expires). Do not invoke
  `Get-SquadLearningCandidates.ps1`: even without `-Stage` it scans source
  windows.
* The source-only `services/squad-iq/src/learning-review.ts` and
  `coordinator-proposal.ts` name the port contract; they are not required
  installed-file reads. Use a fake port only if the host independently
  exposes it, never by reading source as a provider.

`offer` and `claim` return `choices` (Keep private, Save to this project,
Propose to organization, Propose publicly to Global, Ignore), the
`defaultChoice` to pre-select, `previews.private` / `previews.project` (the
exact `entryContent`, `destination`, `audience` and `previewDigest` that the
answer writes) and `previews.organization` / `previews.global` (the exact
sanitized projection `entry`, its outbox `destination`, `outboxStatus` and
`previewDigest`). Pre-select the saved route's destination when
`ask-per-learning` has one. A preview with `status: unavailable` (for
example `entry-collision` or a sanitizer reason) cannot be chosen until it
is fixed.

Every field of a decided entry is derived from the verified staged
candidate and the active root, never from model input:

* slug `<category>-<signal>-<8 hex of the candidate ID>`;
* `roles`: `coordinator` for a council stop or condition, `developer` for a
  verified fix, the owner role for an accepted correction;
* `profiles` and `packs`: `["*"]` for private and project; the active
  profile and packs for organization and Global (a slug suffix hashed from
  the candidate ID, so the projection never carries that ID);
* `date_added` and `last_verified`: today's UTC date (the answer, or the
  saved route, is the recorded human approval);
* a generic `source_context`.

## 2. Decide

The question already shows the exact entry bytes, so the answer is the
confirmation. Run once, within five minutes of the claim:

```text
Invoke-SquadLearningReview.ps1 -Action decide -SquadRoot <root> -CandidateId <id>
  -ClaimId <claimId> -HostIdentity <host label> [-ReceiptPath <receipt> | -ManualReview -ManualIntentId <id>]
  -Choice 'Keep private'|'Save to this project' -HumanConfirmed -ExpectedPreviewDigest <previewDigest>
```

The wrapper recomputes the preview; a different digest returns
`entry-drift` with nothing written. It then consumes the claim, writes the
entry through `New-SquadLearningEntry.ps1` and refreshes the right index:

* Keep private: the private index under `<squadRoot>/learnings/`, keeping
  its existing source ID and next generation.
* Save to this project: `Update-SquadProjectLearningIndex.ps1` rebuilds the
  derived, git-ignored index under `<squadRoot>/learnings/project-index/`.
  The tracked folder never holds its own index.

The result is `saved-private` or `saved-project` with the entry `id`,
`entryPath`, `audience` and `indexStatus` (`refreshed`, or `repair-needed`
with `indexReasonCode`; the entry stays saved either way). Tell the user a
project entry is in the working tree and goes into the next commit.
`local-save-uncertain` (`no-retry`) means the claim was consumed before an
uncertain write: reconcile read-only, never retry blindly. `decide -Choice
Ignore` dismisses the claim and saves nothing.

**Propose to organization** and **Propose publicly to Global** run the same
`decide` with `-ExpectedPreviewDigest <previews.organization|global
previewDigest>` and queue that projection: organization `queued` (with a
binding from `-ConnectionBindingId` or the saved organization route) or
`setup-required`, Global `awaiting-batch-confirmation`.

## 3. Bound proposals (organization and Global)

`choose`, `approve -HumanConfirmed -ExpectedChoiceDigest` and `consume` keep
their exact bound target values (binding, target fingerprint,
namespace/collection, adapter, policy, tool, ACL, route and actor). Without
a binding `choose` returns `setup-required` and suspends the choice; the
review may continue into the local artifact connection setup skill, after
which a fresh choice is required. `consume` returns
`separate-action-required`: nothing is sent by this flow. A saved route is
consent only for its own destination's routed action, never a selection,
permission or approval of a bound proposal.

## 4. First learning and the standing route

The `first-learning` question is **one** prompt with two parts: "Where should
this learning go?" (the five choices) and "Ask me where each new learning
goes?". Decide this learning as chosen, then save the preference with
`scripts/Set-SquadLearningStorage.ps1 -SquadRoot <root>` (the federation
root unless the user asks for one member; a member without its own file
inherits the root's):

* Yes: `-ReviewMode ask-per-learning -Route <scope>`; the destination is
  pre-selected next time.
* No: `-ReviewMode route -Route <scope>`, where scope is `private`,
  `project`, `organization` (add `-ConnectionBindingId` when bound) or
  `global`; Ignore plus No saves `off`.

Under a route every new attended learning (interactive, Autopilot or
autonomous origin) follows it at stage closeout, under the writer's lock,
without a question. The receipt then carries `learningRoute` `{status,
scope, id, reasonCode}` instead of `learningReview`; print one line per
receipt:

| `status` | Meaning and the one line to show |
|---|---|
| `saved` | Private or project entry `id` saved and its index refreshed (a non-null `reasonCode` names an index repair). A project entry is in the working tree and goes into the next commit. Offer undo. |
| `queued` | Organization projection `id` queued for export. Offer undo. |
| `setup-required` | Organization projection queued without a binding (`binding-unconfigured`). Run artifact connection setup once; if declined it stays queued, with one reminder per session. Never falls back to private or Global. |
| `awaiting-batch-confirmation` | Global projection queued; it leaves only through one batch confirmation. |
| `failed` | Nothing routed (`reasonCode`); the primary commit stands. The candidate stays private and staged. |

`off` keeps nothing and adds no `learningRoute`. A route never selects a
different destination.

**Changing the route.** On "send learnings to the project from now on", "ask
me for each learning again" or "stop keeping learnings", run `-ReviewMode
route -Route <scope>` or `-ReviewMode ask-per-learning` and report
`previousRoute` and `route`. If `outbox` lists unsent items, offer
`-ReviewMode route -Route <scope> -RerouteQueued` (`rerouted`: `moved`,
`kept` when the new destination's sanitizer refuses, `dropped` for `off`).
An organization route with a binding marks `setup-required` items `queued`.
Only new learnings follow; saved entries never move.

## 5. Outbox, Global batch and export

Outbox items are private JSON files under
`<squadRoot>/learning-outbox/<organization|global>/<id>.json` with the closed
statuses `queued`, `setup-required`, `awaiting-batch-confirmation` and
`exported` (the only terminal status; it moves to `<scope>/exported/`, which
keeps the newest 256, and a key rotation drops every other item). At most
256 unsent items fit per scope; a full outbox refuses `decide` with
`outbox-capacity` and the claim stays live. Run `Invoke-SquadLearningReview.ps1 -SquadRoot <root>` with:

* `-Action pending`: read-only; staged candidates still to decide (from
  interactive, Autopilot and autonomous origins, in capture order, each with
  `payloadDigest` and `digestTag`), outbox items awaiting a batch
  confirmation or setup, and `globalBatch` (`count`, `batchDigest`).
* `-Action outbox`: every item with its projection, plus
  `batches.organization` / `batches.global` (`count`, `batchDigest`).
* `-Action confirm-batch -Scope global -Confirmed -ExpectedBatchDigest
  <batchDigest> -DestinationRoot <local clone of microsoft/hve-squad>`: at
  the end of the interactive turn (or the next human stop), show every
  queued Global item and ask one confirmation for the whole batch; this
  writes ready-to-PR `SL-` entries and change fragments. A changed batch
  returns `batch-drift`.
* `-Action export-outbox -Scope organization -DestinationRoot <local clone of
  the organization learnings repository>` (or
  `Export-SquadLearningOutbox.ps1`): writes ready-to-PR `TL-` entries.
* `-Action undo -Id <id>`: removes an unsent outbox item, or a private or
  project entry routed or decided today, and refreshes its index.

Nothing is committed or pushed; the push and the pull request stay an
Impactful-Action Gate.

## 6. Project index freshness

The dispatch brief compares the tracked folder listing (file names and byte
sizes) with the derived index manifest and never rebuilds. When they
differ it serves only the verified indexed rows and reports `learnings.status:
repair-needed` with `learnings.reasonCode: project-index-stale`. Rebuild with
`scripts/Update-SquadProjectLearningIndex.ps1 -SquadRoot <root>` at turn
start, or through Doctor `-Repair project-learning-index -Confirmed`.

## 7. Autopilot and autonomous human stops

Interactive, Autopilot and autonomous origins are attended; Watch and Cloud
stay stage-only. A learning staged in Autopilot or autonomous mode gets no
question at stage closeout (the receipt has no `learningReview`), and a
learning never stops the run on its own. Under a route its routed action
already ran at closeout, so only a Global batch and organization setup can
remain.

At each human stop the run already makes (a Human Gate, the autonomous
loop's escalation or end, final-outcome validation), run
`Invoke-SquadLearningReview.ps1 -Action pending`. If it lists nothing, load
nothing. Otherwise ask the gate question first, then each listed learning
through a fresh attended transaction: `offer`, `claim` and `decide` with
`-ManualReview -ManualIntentId <new 32-hex>` (a new ID for each candidate
claimed at this stop) and `-Origin autopilot|autonomous`. Never replay a turn
receipt: a receipt-driven offer still needs an `interactive` candidate, and
`-Origin watch|cloud` returns `staged-private`. Ask a queued Global batch
(`globalBatch`) with `confirm-batch` and offer organization setup for
`setup-required` items. Always ask before the run ends.

The gate answer and the learning answers are independent: approving,
changing or stopping the gate never decides, consumes or delays a learning,
and a learning answer never approves, blocks or delays the gate. An
unanswered learning stays private and staged and is listed again at the
next stop or in a later attended session; nothing is decided by a timeout
(an unconsumed claim simply expires after five minutes).

### Remote approval (`github-issue`)

Add the pending learnings to the same gate or final-outcome comment, after
the gate's own **How to respond** block:

```text
## Pending learnings

1. [ld-<12 hex>] <trigger> - <rule>
2. [ld-<12 hex>] <trigger> - <rule>
Global batch: <count> item(s) [ld-<12 hex of batchDigest>]

- Decide learning <n>: /learning <n> private|project|organization|global|ignore
- Change where new learnings go: /learning-route private|project|organization|global|off|ask
- Global batch: /learning-batch approve|hold
```

Post only the sanitized `trigger` and `rule` from `pending` (they are the
exact text a save writes), never evidence, IDs, paths or history. Keep the
number, candidate ID and full `payloadDigest` of each posted item with the
pending gate. The watcher workflow relays only an authorized keyword (the
registered handle or a write collaborator, exactly as for `/approve`); one
keyword per comment, as the whole first line, and prose is never executed.
A learning keyword never approves the gate and a gate keyword never decides
a learning.

On a relayed `/learning <n> <destination>` (an optional `ld-` tag must equal
the tag posted for `<n>`), run one step:

```text
Invoke-SquadLearningReview.ps1 -Action remote-decide -SquadRoot <root> -CandidateId <posted id>
  -Choice 'Keep private'|'Save to this project'|'Propose to organization'|'Propose publicly to Global'|'Ignore'
  -ExpectedPayloadDigest <posted payloadDigest> -HostIdentity <host label>
  -Origin autopilot|autonomous -ManualIntentId <new 32-hex>
```

(`private`, `project`, `organization`, `global` and `ignore` map to those
choices in order.) It first checks the destination preview (and outbox
space for organization and Global), then claims at the moment the answer
arrives, so the five-minute claim window starts then, and decides in the
same step. Results:

| Result | Meaning and reply |
|---|---|
| `saved-private`, `saved-project`, `queued`, `setup-required`, `awaiting-batch-confirmation`, `private` (`ignored`) | Decided, exactly as `decide`. |
| `expired` (`candidate-changed`, `candidate-drift`, `claim-expired-or-closed`, `claim-invalid`) | The candidate is no longer pending, its posted digest no longer matches, or its claim or candidate drifted. Reply exactly `message`: "expired, kept private". |
| `denied` with a preview reason (for example `entry-collision`), `outbox-capacity`, `outbox-collision`, `entry-drift` | Nothing written; fix the cause and ask again. |
| `denied` (`remote-answer-invalid`) | Malformed arguments; nothing written. |
| `private` (`review-already-active`, `manual-intent-replayed`) | Another claim is live, or the intent ID was reused; ask again. |
| `local-save-uncertain` (`no-retry`) | Reconcile read-only, never retry blindly. |

Every outcome that leaves the claim unconsumed releases it (the module's
`release` action drops the live claim without dismissing), so no other
learning is blocked and this one is listed again at the next stop.
`/learning-route` runs
`Set-SquadLearningStorage.ps1 -ReviewMode route -Route <scope>` or
`-ReviewMode ask-per-learning` and replies with `previousRoute` and
`route`. `/learning-batch approve` runs `confirm-batch` with the posted
`batchDigest` (a changed batch returns `batch-drift`; ask in chat for the
local clone if no `-DestinationRoot` is known); `hold` leaves the batch
queued. `webhook` is outbound only, so learnings fall back to in-chat, as
gates do.
