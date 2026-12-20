---
name: squad-learning-review
description: 'Review one eligible staged Squad learning after an attended, committed turn whose writer receipt names learningReview, or on explicit interactive review. Use for private/project/organization/Global per-candidate decisions and the first-learning review preference; never for ordinary no-candidate turns, unattended runs or installation.'
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "1.0"
  last_updated: "2026-12-20"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad Learning Review

Read installed `squad/references/responsible-use.md` once.

## Goal and boundary

Offer **one** independently verified, sanitized candidate at a time, with
**Keep private / Ignore** as the default. A decision is for this candidate
and this destination only. No standalone Learn agent is needed for capture,
review or publication. Read the cold
[learning contract](../squad/references/squad-learning-contract.md) only on
entry; use the installed Squad scripts, not a copied implementation.

Enter automatically only at Coordinator closeout **after the primary state
commit, Section 5 proof and safe staging**, when the writer receipt carries a
real versioned `pendingCandidates` delta and `learningReview`:

* `first-learning`: no review mode is saved yet. Ask where this learning
  goes **and**, in the same prompt, **Ask me where each new learning goes?**
  Yes saves `scripts/Set-SquadLearningStorage.ps1 -SquadRoot <root>
  -ReviewMode ask-per-learning`; No saves `-ReviewMode quiet`. Dismissal,
  silence or `Stop` saves no preference.
* `offer`: the saved review mode is `ask-per-learning`.

Writers omit `learningReview` for quiet/unreadable settings and for
Autopilot, Watch, Cloud or autonomous origins. An explicit user-initiated
interactive review can instead select an eligible staged candidate.
Duplicate, unsafe, expired, `Stop` or no-candidate turns do not open an
automatic decision. Never run on install, scan raw history/memory, stage on
behalf of a prompt or dispatch an agent to manufacture a candidate. Primary
work remains committed even if review is unavailable. A preference answer
never confirms a save or proposal.

## Review one candidate

1. Pass the committed receipt through the installed
   `scripts/Invoke-SquadLearningReview.ps1 -SquadRoot <root> -ReceiptPath
   <saved receipt> -HostIdentity <host label>` (lowercase, such as
   `copilot-cli`) or an independently available P10 fake port to verify
   active root/member, receipt/provenance, freshness, host intent and single
   claim. The source-only
   `services/squad-iq/src/learning-review.ts` names the port contract;
   it is not a required installed-file read. On an explicit revisit, read only the
   existing validated `learning-candidates.json` in the active root via
   `Read-SquadLearningCandidateState` in the installed
   `scripts/SquadLearningCandidates.psm1`, then start a fresh
   `manual-review` transaction (also after a claim expires). Do not invoke
   `Get-SquadLearningCandidates.ps1`: even without `-Stage` it scans
   source windows. Never replay a turn-close receipt or trust an ID, an
   old flag or candidate text as proof of origin, delivery or approval.
2. Show only the safe plain-text trigger/rule preview and the exact
   destination, audience and effect for each choice:
   * **Keep private / Ignore (default):** active root/member only; no
     approved reuse or send.
   * **Save to this project:** project-only local entry after a separate
     exact-byte confirmation; independent corpus/index review before reuse.
   * **Propose to organization:** exact bound organization moderator/PR
     destination (or `setup-required` if unbound), organization audience;
     proposal only, not approval, publication or index inclusion.
   * **Propose publicly to Global:** exact public moderator destination
     (or `setup-required` if unbound) and public audience; separately
     sanitized public proposal only, never an organization fallback or
     direct Global write.
   An optional saved destination is a display suggestion, not a selection,
   configured permission or approval. Dismissal, silence, denial or `Stop`
   stays private and does not replay other pending candidates.
3. Use the installed `scripts/Invoke-SquadLearningReview.ps1` lifecycle on
   the active root (`offer`, `claim`, `choose`, `approve`, `consume` and the
   separate `save-local` entry confirmation). For **Save to this project**,
   pass no target values: `choose` derives the fixed project target and
   returns it as `localTarget` to show. Preview
   `scripts/New-SquadLearningEntry.ps1 -Action local -Scope local`
   with the generalized entry fields and show its `entryContent`; after
   `approve -HumanConfirmed`, run `save-local` with the same choice, claim and
   entry fields plus `-EntryConfirmed -ExpectedEntryDigest
   -ExpectedEntryBytes`. The entry is used only once indexed: offer the
   returned `indexPreview` as its own decision; on fresh confirmation run
   `scripts/New-SquadLearningIndex.ps1` with its `arguments` plus `-Write
   -Confirmed -ExpectedDigest -ExpectedBytes`. The P10 fake-only
   per-choice port lives at `services/squad-iq/src/coordinator-proposal.ts`;
   use it only if the host independently exposes it, not by reading source
   as a provider.
   Before any content-affecting action, have a human verify
   names, incident details and indirect identifiers are generalized.
   Require its own fresh exact confirmation of candidate/revision,
   sanitized bytes, scope, binding, target fingerprint, namespace/collection,
   operation and current host/actor intent. A choice,
   configured binding, settings switch or delivery marker cannot confirm the
   next action. Recheck current policy, ACL, route and expiry before execution;
   drift needs a new preview and confirmation. Uncertain outcome permits
   only read-only reconciliation of that same operation/binding, never a
   blind retry.
4. An unconfigured external choice (`setup-required`) continues into
   [artifact connection setup](../squad-artifact-connection-setup/SKILL.md)
   interactively for that destination (local files only, nothing installed).
   Suspend the original action; successful local setup is
   `configured-not-verified`, not authority to resume a proposal. Require
   separate current admission and fresh action approval. Public projection
   excludes project/tenant identity, private candidate ID, history and proof.

Autopilot, Watch, Cloud and other unattended origins **stage only**. Only a
later explicitly initiated, independently host-verified interactive review
can start a new transaction for such a staged candidate. An unlabeled host,
or `-FakeDisposableRoot` outside a disposable test root, returns
`unsupported-host`; report that private/local outcome without a fake
approval, sidecar write, provider call or alternate route. No networking,
raw history scan or direct Global writes belong to this skill.

## Manual compatibility path

`/squad-learn` candidate/action flags focus the preview only. If the
user separately requests local organization bootstrap, preview with
`scripts/New-SquadLearningEntry.ps1 -Bootstrap -DestinationRoot
<existing-local-directory>`; only on separate local consent use
`scripts/Initialize-SquadLearningsRepo.ps1` for that directory.
Bootstrap never creates a remote repository, installs or publishes.
Legacy private tenant PR, public fork/PR and public `[learning]` issue
remain distinct plans, not executions: each remote action needs a new
exact-target/byte Impactful-Action Gate and human moderation. No
preview, local entry or alias flag authorizes fork, push, PR or issue.

## Result

Lead with **kept private**, **offered**, **saved locally**, **indexed**,
**proposal prepared for separate approval**, **preference saved** or
**unavailable** as actually proved. Identify the selected root, candidate,
audience, destination, effect and missing gate without echoing rejected
text, secrets, private proofs or a fabricated URL. Never describe a fake
receipt as a live provider or host confirmation.
