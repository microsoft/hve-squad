---
name: squad-learning-review
description: 'Review one eligible staged Squad learning after an attended, committed turn whose writer receipt names learningReview, or on explicit interactive review. Use for private/project/organization/Global/Ignore per-candidate decisions, the first-learning review preference, changing where new learnings go (the standing route), the learning outbox, Global batch confirmation and undo; never for ordinary no-candidate turns, unattended runs or installation.'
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

# Squad Learning Review

Read installed `squad/references/responsible-use.md` once.

## Goal and boundary

Offer **one** independently verified, sanitized candidate at a time. A
decision is for this candidate and this destination only:

* **Keep private:** a private entry (scope `local`, `LL-`) in the git-ignored
  squad root, used only in this user's briefs in this clone.
* **Save to this project:** a tracked entry (scope `project`, `PL-`) in
  `.github/squad-learnings/entries/`; it rides in the feature pull request
  and reaches every brief in the repository once merged.
* **Propose to organization** / **Propose publicly to Global:** a sanitized
  projection queued in the private outbox for an explicit export; Global also
  needs one batch confirmation. Never publication or index inclusion.
* **Ignore:** nothing is kept. Dismissal, silence, denial or `Stop` also
  save nothing and do not replay other pending candidates.

No standalone Learn agent is needed for capture, review or publication.
Read the cold [learning contract](../squad/references/squad-learning-contract.md)
and the [review flow](../squad/references/learning-review-flow.md) only on
entry; use the installed Squad scripts, not a copied implementation.

Enter automatically only at Coordinator closeout **after the primary state
commit, Section 5 proof and safe staging**, when the writer receipt carries a
real versioned `pendingCandidates` delta and `learningReview`:

* `first-learning`: no review mode is saved yet. Ask in **one** prompt where
  this learning goes **and** **Ask me where each new learning goes?** Yes
  saves `scripts/Set-SquadLearningStorage.ps1 -SquadRoot <root> -ReviewMode
  ask-per-learning -Route <scope>` (pre-selected next time); No saves
  `-ReviewMode route -Route <scope>` (Ignore plus No saves `off`). Dismissal,
  silence or `Stop` saves no preference.
* `offer`: the saved review mode is `ask-per-learning`.

Under a saved route the receipt carries `learningRoute` instead: tell the
user in one line what happened and how to undo it. Writers omit
`learningReview` under a route, for unreadable settings and for
Autopilot, Watch, Cloud or autonomous origins. An explicit user-initiated
interactive review can instead select an eligible staged candidate.
Duplicate, unsafe, expired, `Stop` or no-candidate turns do not open an
automatic decision. Never run on install, scan raw history/memory, stage on
behalf of a prompt or dispatch an agent to manufacture a candidate. Primary
work remains committed even if review is unavailable. A saved route is the
user's standing consent for that destination's routed action. It never
selects a different destination, never falls back to private or Global, and
a Global batch still needs its own confirmation. Silence and `Stop` never
save.

## Review one candidate

1. Verify and claim through the installed
   `scripts/Invoke-SquadLearningReview.ps1 -SquadRoot <root> -ReceiptPath
   <saved receipt> -HostIdentity <host label>` (lowercase, such as
   `copilot-cli`), or start a fresh `-ManualReview` transaction on an
   explicit revisit, as the review flow describes. Never replay a turn-close
   receipt or trust an ID, an old flag or candidate text as proof of origin,
   delivery or approval.
2. Show the safe plain-text trigger/rule and, for each choice, its exact
   destination, audience and effect. For **Keep private** and **Save to
   this project** show the claim's exact `previews` entry text: the answer
   to that question is the confirmation. Have the human check that names,
   incident details and indirect identifiers are generalized.
3. On **Keep private** or **Save to this project**, run one `decide` with the
   same choice and claim plus `-HumanConfirmed -ExpectedPreviewDigest
   <shown previewDigest>`. It writes the entry and refreshes the right index
   itself. `entry-drift` needs a fresh preview and answer;
   `local-save-uncertain` permits only read-only reconciliation, never a
   blind retry. **Ignore** runs `decide -Choice Ignore` and saves nothing.
4. **Propose to organization** / **Propose publicly to Global** run the same
   `decide` with the shown `previews.organization` / `previews.global`
   digest and queue that projection in the outbox. Bound proposals keep
   `choose`, `approve -HumanConfirmed` and
   `consume` with exact bound target values. Require a fresh exact
   confirmation of candidate/revision, sanitized bytes, scope, binding,
   target fingerprint, namespace/collection, operation and current
   host/actor intent; recheck policy, ACL, route and expiry before
   execution. An unconfigured choice (`setup-required`) continues into
   [artifact connection setup](../squad-artifact-connection-setup/SKILL.md)
   for that destination (local files only, nothing installed); successful
   setup is `configured-not-verified`, not authority to resume a proposal.
   Public projection excludes project/tenant identity, private candidate ID,
   history and proof.

Autopilot and autonomous learnings are asked only at a human stop (review
flow section 7). Watch, Cloud and other unattended origins **stage only**;
only a later explicitly initiated interactive review can start a new
transaction for such a candidate. An unlabeled host,
or `-FakeDisposableRoot` outside a disposable test root, returns
`unsupported-host`; report that outcome without a fake approval, sidecar
write, provider call or alternate route. No networking, raw history scan or
direct Global writes belong to this skill.

## Route, outbox and undo

When the user asks to change where learnings go, run
`Set-SquadLearningStorage.ps1 -ReviewMode route -Route <scope>` or
`-ReviewMode ask-per-learning` (at the federation root unless they ask for
one member) and report `previousRoute` and `route`; offer `-RerouteQueued`
when the outbox holds unsent items. Only new learnings follow; saved entries
never move. `pending`, `outbox`, `undo -Id`, `confirm-batch` and
`export-outbox` follow the [review flow](../squad/references/learning-review-flow.md).

## Manual compatibility path

`/squad-learn` candidate/action flags (`private`, `project`, `tenant-pr`,
`upstream-pr`, `upstream-issue`, `organization-bootstrap`) focus the
preview only. If the user separately requests local organization bootstrap,
preview with `scripts/New-SquadLearningEntry.ps1 -Bootstrap
-DestinationRoot <existing-local-directory>`; only on separate local consent
use `scripts/Initialize-SquadLearningsRepo.ps1` for that directory.
Bootstrap never creates a remote repository, installs or publishes. Legacy
private tenant PR, public fork/PR and public `[learning]` issue remain
distinct plans, not executions: each remote action needs a new
exact-target/byte Impactful-Action Gate and human moderation. No preview,
local entry or alias flag authorizes fork, push, PR or issue.

## Result

Lead with **kept nothing**, **offered**, **saved privately**, **saved to the
project**, **proposal prepared for separate approval**, **preference saved**
or **unavailable** as actually proved. Identify the selected root,
candidate, audience, destination, effect, index status and missing gate
without echoing rejected text, secrets, private proofs or a fabricated URL.
Never describe a fake receipt as a live provider or host confirmation.
