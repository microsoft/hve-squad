<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# P06-T01: offline Coordinator advisory port

`src/client-advisory.ts` and `src/coordinator-advisory.ts` form an unregistered,
injected-port Coordinator consumption/insertion seam. Given the ordinary JSON
brief's `turn`, `iqQueryHint` and already selected `learnings`, and the host's
current role/member and generalized task category, `insertCoordinatorAdvisory`
keeps the existing local block unchanged on refusal or appends only the
validated advisory block **after** it. Workers never call this seam. An
offline fake exercises the complete shape; the normal Coordinator has no host
IQ adapter, so its brief projects `admittedScope=none` and no remote call.
An actual host adapter is neither registered nor approved.
It has no endpoint, credential, tool registration, automatic discovery,
network adapter, provider switch or writable remote cache. The normal HVE
Squad installer does not ship or import the service. In particular, an
`iqEnabled=false` brief never loads an IQ tool schema or starts a listener.
`Get-SquadDispatchBrief.ps1` computes only the small local hint using the
already selected learning metadata and one read of the optional preference.
`stack`, `profile` and `roles` use a fixed, independently public-classified
taxonomy, not arbitrary local labels with safe spelling; unknown values are
omitted and disable the hint. `phase` generalizes to `dispatch`. A host must
choose a reviewed public task category, not raw prompt text; lexical safety
alone never approves Global export. No root-federation hint exists.

Live host integration is **not implemented or approved**. Any eventual
integration must furnish trusted, separately verified ports:

1. `verifyAdmission` proves host policy, all three independent read opt-ins,
   exact destination, selected storage/tenant member and scope, valid
   snapshot/lease, pinned tool version, cost envelope and a hard wall-clock
   deadline starting at optional-operation entry, covering classification,
   admission, durable claim, query, response/provenance validation, local
   precedence, insertion and final status settlement.
   The persisted setting alone proves none of these. Only a
   separately admitted Global read can accompany `local-only` storage.
   Tenant selection binds one chosen lane; `both` is unavailable without an
   independently verified isolating broker. Do not log in, change settings,
   register a server or fall through to another target.
2. `claimAttempt` must atomically and durably reserve the **real** turn/member
   key before the one query; it must retain claims across processes, resume,
   waves and brief re-reads. If this port or its proof is unavailable, skip
   the call. A unit/federation specialist must not claim for the Coordinator.
3. Construct a short generalized `taskSummary` from trusted classification,
   not raw prompt/source/paths. The client refuses unsafe combined values
   before the query, emits only the versioned query schema, requests at most
   five hits and passes an abort signal. A timeout, 429/5xx, thrown provider
   error or HTTP-success MCP error has no second attempt. No exception
   content appears in the status.
4. `verifyHit` must prove each opaque ID and digest refer to the current
   approved generation, the bound scope and **current role**, with
   suppression/quarantine/revocation already applied. `localPriority` must
   identify conflicts across different IDs without rereading the corpus;
   unknown and conflict never displace locally reviewed guidance.
   Neither is proof just because a boolean is present in tool data.
5. Every host callback (`verifyAdmission`, `classifyQuery`, `claimAttempt`,
   `query`, `verifyHit`, `localPriority`, `finalizeInsertion`,
   `statusTransition`) is a native
   `async` function, yields promptly, and cooperates with its `AbortSignal`.
   A synchronous proof function, including one that returns a promise after
   doing synchronous work, is refused **before invocation**. A mis-shaped
   synchronous status hook is omitted. A function declared `async` that
   blocks before yielding violates this contract: JavaScript cannot preempt
   arbitrary synchronous work in-process; isolate such work in a separate
   worker/process with its own deadline instead of attaching it as a port.
   `finalizeInsertion` is pure formatting of the already selected local text
   plus the validated advisory block, not a durable write; the client checks
   its exact output before releasing it. The host supplies inert plain JSON data (no getters/proxies or executable
   deserialization) and an inert scalar overall deadline. Aborted ports
   cannot write status or insert advice, and must check cancellation before
   any delayed side effect. A durable claim already made is never undone,
   retried, replayed or moved to another target on timeout.
6. `statusTransition` compares its nonsecret reason with the host-owned
   persisted last state and commits atomically only on cooperative completion
   while its signal is live; it displays once only when changing. A stalled
   transition is timed out and cannot turn the result into advice; an expired
   operation returns local-only without waiting for another notification.
   The caller-visible result itself carries the nonsecret timeout reason.
   The client changes no preference or squad history and retains no remote
   response. The final Coordinator text is constructed inside the deadline,
   and a late proof or provider result is never inserted after settlement.

Closed v1 response validation requires exact envelope fields, up to five
unique scope-matching random handles, a generation digest, real ordered UTC
dates not future or older than 90 days, current freshness, relevance bands
and local proof. Low-band results are not injected. Reject malformed or
unsafe hits; strip invisible/control/bidi text, HTML, links and delimiter
breakouts from framed advice. Ranked high-before-medium results use stable
ID ties. Whole oversized hits are excluded only **after** structural
validation and ranking; final JSON-string-escaped, structurally framed
advisory text is measured as UTF-8 and capped at 4,096 bytes. The local
selection budget (two Coordinator plus two current-role rules, 512 bytes
each, 2,048 framed bytes) remains independent. Never execute commands or
links or let advice alter routing, Council, verdicts, roles, Stop, budget,
moderation, approval or final-human-validation gates.

The tests use only fake local ports. `D2`/`D5` numerical/host admission,
`P04` registration, `P05` real semantic/permission/payer evidence, `D3`/`D4`
provider design, `D8` ownership, formal strict-evidence closure and live
ordinary-user acceptance remain separate gates. Passing the fake client
does not establish any live route, connected account, provider, correctness
score or an entitlement to publish/deploy.
