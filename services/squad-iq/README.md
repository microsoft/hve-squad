<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad IQ contract service (fake-only)

This is an **optional, unregistered** MCP service. It is not a root workspace
dependency, plugin asset, live provider implementation or deployment. Ordinary Squad
installation and the local learning resolver do not load this package. The
official MCP SDK exposes exactly the three tools in
[contracts/tools.v1.json](contracts/tools.v1.json). No stdio or HTTP listener
is started by `createSquadIqServer`; tests use an in-memory SDK transport.
Do not treat a successful local test as host support, a connected account,
consent, a provider-backed response or authorization to publish a transport.
The [P06 dormant Coordinator client contract](docs/p06-client-advisory.md)
also runs only on injected offline ports: it is not packaged into the
default installer, and has no real host or provider activation.

## User path for the cold connection plane

A person runs one Squad, or a Federation of named squads, without choosing
a learning destination at install time. Verified outcomes stage privately.
The first eligible candidate in an attended session asks where it goes and
whether to **Ask for each new learning**; with that mode saved, each later
candidate has its own **Keep private** (a private entry for this clone),
**Save to this project** (a tracked entry that rides in the pull request),
**Propose to organization**, **Propose publicly to Global** or **Ignore**
(nothing kept) choice. A saved destination is only a suggestion; an Autopilot run stages and
never auto-publishes. The PowerShell review writer runs on real project roots;
the TypeScript ports in this service remain fake and cannot prove host approval.

An explicit external choice can call the cold local source-setup skill,
which prepares one typed binding and stops at `configured-not-verified`.
The tenant owner must first provide storage/index, identity, ACL and
moderation as applicable. SharePoint/Blob/GitHub raw storage alone is
not semantic IQ. Several named read connections can be configured for a
new project; ordinary IQ advisory selects one source/one attempt, while
explicit same-tenant browse is bounded and display-only. Approved
organization or public Global learning belongs to its own audience;
project history remains project-scoped and is never a learning source.
Disabling query, proposal and feedback independently, then denying/removing
the selected route/binding, preserves local learning with no fallback or
replay. None of these cold profiles register a server, connect an account,
grant access or establish a real provider.

## Dormant Global IQ test adapter (`P05-T01`)

The local adapter in `src/index-global.ts` verifies a protected-default-branch
push envelope with an externally pinned shipped source identity, a path-only
allowlist for `squad-src/.github/skills/squad/learnings/entries/*.md`, exact
canonical 1.0 entry/index/provenance bytes and the cold publisher's
digest/generation tuples. Unlisted entries, staged candidates, issue and PR
body data, Tenant records and legacy table rows never become Global hits.
Supersession and deletion suppress stale IDs; bad or out-of-order generations
cannot replace the last known-good in-memory fake. This is **not proof** of
the actual repository's branch protection or of a human review.

`src/providers/global-foundry.ts` implements the existing `ProviderPort` using
an injected, local `GlobalReadPort`. The test read port supplies IDs and
heuristic native scores only; the adapter resolves text from the verified
generation, never from retrieved text, and the MCP policy independently
sanitizes and caps five hits / 4,096 encoded bytes. The name describes a
future integration boundary, **not** a working Foundry IQ KB, Search index,
semantic scoring, Azure authentication, or an endpoint. Relevance bands are
uncalibrated display hints. `src/moderation.ts` writes only exact sanitized,
receipt-gated *fake review* objects under OS scratch, persists idempotency
across processes and permits fake status transitions; a "confirmed" review
status never merges, indexes or publishes. `src/ranking.ts` has an independent,
default-off, outcome-only, in-memory bounded rank adjustment; no negative
drift or replay, no identity, phase, text or transport. The fake store refuses
bare outcome calls: only a single-use claim issued from an actual final
Coordinator insertion and separately admitted same-turn evidence can adjust it.
`src/feedback-correlation.ts` is a separate inert Coordinator-local proof and
projection port. It binds only the final selected advisory hit lines to one
turn and host-recorded, uniquely attributed outcome evidence. The optional
closed [local proof schema](contracts/turn-feedback.v1.schema.json) is not an
MCP tool or provider receipt. Submission projection requires independent
feature-policy, user opt-in and target admission; it sends nothing by itself.
The fake MCP feedback tool accepts only opaque ID/outcome on its wire, but
requires an independently injected, in-process Coordinator-issued proof and
feedback-policy/consent admission before the fake provider is called. A copied
proof, missing/denied admission, proposal ID or repeated claim is inert. This
is **not** live host outcome provenance, durable cross-process admission,
privacy-safe ingress or a production feedback submitter; Tenant stays off.

The path-filtered workflow `../../.github/workflows/squad-iq-global-index.yml`
has a false-by-default `SQUAD_IQ_GLOBAL_LOCAL_TEST` job gate, a protected
environment name, read-only checkout, pinned action SHA and an **ungranted**
OIDC permission placeholder. Even when explicitly enabled it only builds
offline and invokes `--sanitize-and-upload-fake-local` with a separately
configured nonsecret `SQUAD_IQ_TRUSTED_SHIPPED_SOURCE_ID`; the local sink writes
to `RUNNER_TEMP/squad-iq-global-FAKE-LOCAL-ONLY.json`. There are **no cloud
steps** or live upload APIs. The present shipped index is legacy-only and
does not provide an approved per-file Global corpus: a reviewed new generation
and its provenance are required before even the fake workflow can index it.
Do not treat repository variables, the environment name or these local tests
as evidence that environment protection, OIDC trust, Search/KB versions,
retrieval canaries, data residency, hosting, identity separation, central
operator/payer, budget circuit breaker, retention, privacy-safe upstream
telemetry or any real deployment has been configured or verified. Keep live
operation off until separately approved and independently validated.

## Optional Tenant lanes (`P05-T02`, local/fake only)

The three adapters in `src/providers/tenant-github.ts`,
`tenant-sharepoint.ts` and `tenant-foundry.ts` reuse `ProviderPort`,
`AdmissionPort`, `TenantGrant`, the closed policy and the existing
`learning-settings.json` 1.0 preference. The host can select **one**
provider via `selectTenantProvider` only after it has loaded the existing
persisted setting and verified the same connection binding. An absent,
malformed, denied or unavailable choice returns to local-only without
changing the preference, retrying, prompting or selecting another remote
provider. A preference is not identity, consent, entitlement or an endpoint.
This service neither reads the user's settings nor starts a host listener;
connecting it to the Coordinator is later integration work.

Every fake port is scoped by lane, Tenant boundary, ACL digest, source ID and
schema version; the admission and provider permission checks repeat on each
query/proposal, and only independently authorized moderators can change
fake review status. Status and moderation exist at the provider boundary,
**not** as additional MCP tools. A `confirmed` fake review never merges,
indexes or publishes. Neither a GitHub host MCP token nor an Entra credential
is forwarded into another lane. The GitHub adapter reports
`lexical-degraded` rather than returning keyword hits as semantic results.
The SharePoint adapter refuses unverified indexed/remote modes and requires
one-to-one canonical Markdown mapping; the managed adapter defaults to
unavailable until an externally created endpoint is independently bound.
Fake semantic-mode tests exercise the local port contract, not actual
semantic quality or platform readiness. Tenant feedback remains unavailable
in the existing Global-only 1.0 feedback tool even when that independent
switch is enabled.

See the [P05 local decision matrix](docs/p05-tenant-providers.md) for lane
trade-offs, unresolved real-provider gates and the explicit `D8` managed
infrastructure blocker. No Azure resource, GitHub API write, installation
requirement or deployment accompanies these adapters.

## Contracts and admission

* [contracts/connection.v1.schema.json](contracts/connection.v1.schema.json)
  closes **server-owned, nonsecret** endpoint/binding/limit metadata. Its
  `endpoint` is a pinned HTTPS identity, not a caller-supplied route or live
  listener. Raw server JSON rejects duplicate keys before closed validation.
  Real credentials, authentication, provider ACL configuration,
  moderation destinations and storage remain server-scoped and absent here.
* There is **one** selected `connectionBindingId` from a version `1.0`
  `connections.json` record (`provider: generic-mcp`, `serverId:
  hve-squad-iq`, matching `target.endpointNamespace` and
  `target.targetScope`). The optional `learning-settings.json` storage choice
  references that binding; it cannot grant consent, name a second destination,
  supply secrets or override the binding. Default local-only and disabled
  switches require no service call. A Global binding handles Global requests
  only; a selected Tenant binding denied/unbound at any layer yields **local
  #274 only**, not a fallback to Global.
* A future trusted host admission implementation must use the existing
  `SquadConnectionBinding.psm1` resolution semantics: request override (only
  interactive/workflow, never unattended data), connector, current federation
  member, squad, workspace, then non-mutating unambiguous legacy default.
  Malformed/denied/pending higher precedence stops resolution; no silent
  descent or sibling-member selection. It must verify the full immutable
  `connectionSnapshot` hash and dispatch digest, scoped auth reference,
  target fingerprint, current namespace lease and member/root confinement
  **before** constructing the trusted `AdmissionPort` result for each call.
  String-shape checks in this service are not cryptographic proof. No custom
  local client adapter is introduced.
* Every Tenant query/proposal also calls `AdmissionPort.authorizeTenant`
  against the chosen member and caller ACL. Neither caller tool args nor
  provider data select a tenant. The public Global service rejects `tenant`
  and `both`; Tenant `both` currently returns `isolation-unavailable` until
  a separately reviewed, Tenant-controlled one-call broker can prove that
  only a Global-safe summary (no private stack/roles/pack text) leaves the
  tenant boundary. A Global-only client can separately request `global` and
  combine it with local #274 rules, but must label that **partial** rather
  than claim complete remote `both` coverage.

## Safety and operational limits

Query text is strictly checked before provider access. At most five approved
hits are returned, with stale/current **display** freshness and bounded
high/medium/low relevance bands, never calibrated correctness probabilities.
Unknown, superseded and quarantined hits are not exposed. Unsafe markup, links,
Unicode controls and delimiters are removed before a single structurally
framed untrusted advisory; directive-like text is refused. Per-hit JSON bytes
are bounded by the configured `perHitBytes` (maximum `768`), whole structured
query output including framing/provenance by `4,096` UTF-8 bytes, and exact
tool schemas/descriptions by `toolSchemaBytes` (maximum `16,384`). Over-limit
valid hits are omitted whole, after validation and deterministic ranking.
Each operation has one deadline encompassing admission, ACL, approval and
provider work, one attempt, no fallback endpoint and no retry. The local
fixture uses `200 ms`; upper schema limit is `1,500 ms`.

The proposal boolean is **not** evidence of approval. A server-owned
`ApprovalPort` must atomically verify and consume a short-lived human receipt
bound to `sha256(scope + "\n" + destination + "\n" +
canonical UTF-8 proposal bytes)`, with an exact `receiptId`, destination and
expiry no more than 15 minutes away. The canonical proposal includes trigger,
rule, stack, phase and abstract signal. `pending`, `moderated` and `confirmed`
mean moderated **operation** states, never a corpus/index merge. Provider
implementations must durably dedupe the receipt; an uncertain result is not
retried, but reconciled by an authorized operation identity outside this
contract. Unattended hosts cannot propose. Feedback is an independent
default-off switch: **Global-only** wire input is `{learningId, outcome}`;
`phase`, identity, Tenant IDs, extra fields, and historical replay are
rejected. The server performs no raw payload/exception logging or telemetry.

The provisional freshness window, schema/token budget, deadline, retention,
provider identity, live approval verifier, host transport/auth, broker
feasibility and upstream telemetry **remain unratified/unavailable** for
activation. This package cannot prove a full security boundary without
those ports and the separate host/provider gates.

## Local checks

From the repository root, with Node `>=22.12.0` and **already installed**
local test dependencies (the no-install matrix does not run `npm ci`):

```text
npm --prefix services/squad-iq run typecheck
npm --prefix services/squad-iq test
npm --prefix services/squad-iq run test:integration
```

No e2e/live test command exists in this package. All fixtures use synthetic
IDs, no account, external provider or network service.
