<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# P06-T02: local/fake Coordinator proposal boundary

The only proposal call site for a Coordinator is the injected
`actOnCoordinatorHandoff` entry in `src/coordinator-proposal.ts`. It accepts
the **actual writer receipt** and derives the single ID from its closed
`pendingCandidates` projection; a caller does not supply or reconstruct an
ID from preview text. The Coordinator calls this entry only after a handoff
or verdict writer returned `status=written` and a newly staged preview.
This file does not register or activate
an MCP tool, connect an account, construct a network client, change
storage selection or publish a learning. The default installation and
local staging remain unchanged. The optional writer receipt contains
only a newly staged local ID and safe preview, not a remote export.

The host must display the one-time plain-text preview, target scope and
destination with equal-weight choices: **Ignore** (default), **Save to
Tenant IQ** (isolated organization scope), and **Propose to Global IQ**
(public, maintainer-moderated scope). Use semantic controls with keyboard
focus and screen-reader labels; avoid repeat prompts, install/setup
questions and inferred consent. `Stop`, silence, unavailable host and
ambiguous target do nothing. Keep the candidate available for the
manual `/squad-learn` process.

The trusted local candidate reader projects the exact staged ID,
generalized trigger/rule, safe preview, source/signal kind and status;
the receipt is not a source of proposal content. Independently run
`Test-SquadLearningSanitization.ps1` on all three text fields with
`-Scope tenant` or `-Scope upstream` and their field-specific byte caps.
Require unchanged exact UTF-8 bytes from that sanitizer as well as the
client lexical checks; normalization after approval is forbidden. Verify
the existing candidate has not changed or been superseded. Only
`originMode=interactive` may enter the one-time action; Cloud, Watch
and unattended candidates remain local. No raw
candidate/source/path/identity appears in a receipt or a refusal.
The trusted reader also supplies the bound `capturedAt` and `expiresAt`
from the local candidate (not the receipt). The action rejects an expired
or malformed 30-day TTL immediately, and reads the unchanged candidate
again after asynchronous approval consumption, just before its sole
operation. Optional cold compaction never authorizes or deletes an expired
record in the action path. The host must serialize approval and candidate
state with its proposal attempt if concurrent mutations are possible.
The closed local candidate projection is described separately from the
receipt and action envelope in `contracts/coordinator-proposal.v1.schema.json`.

An interactive host must independently prove exact scope/binding,
version, policy, member permissions and constrained moderator rights.
The host-owned approval is short-lived (at most 15 minutes), single-use
and bound to the exact canonical proposal bytes, candidate ID, selected
destination/scope, operation and tool. The digest is **not** consent;
`consumeApproval` must atomically verify and consume an actual human
decision, including `Stop`/supersession/replay rejection. The service
revalidates its own receipt/ACL/schema under the bounded fake path.
Any missing proof means no operation; a partial/uncertain result is
terminal and requires read-only reconciliation/human follow-up.

Only the injected fake moderation queue is exercised: `pending` means
the stable operation identity was verified but moderation has not
accepted it; `moderated` and `confirmed` are recorded moderation
states, not merged/indexed/public content. A read-only identity/status
check is not a second proposal. No alternate server, `gh`, broadened
credential, fallback target or retry is allowed. The old handoff,
turn/ledger proof, storage preference, query and feedback paths never
change. The closed local action shape is in
`contracts/coordinator-proposal.v1.schema.json`.

Live host proof, moderator identity/rights, provider-side reconciliation
and the GitHub lane's zero-Azure semantic/hosting proof remain open.
No live proposal, account, endpoint, transport or publication is
claimed by this fake-only contract.
