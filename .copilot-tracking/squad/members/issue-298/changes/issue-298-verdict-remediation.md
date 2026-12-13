<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Verdict Remediation Record: Issue 298 / PR 355

* **Source verdict**: PR #355 maintainer verdict supplied on 2026-12-02.
* **Scope**: Provider-neutral external-connection isolation for issue #298.
* **Status**: Implementation and controlled-host verification complete; independent review pending.
* **Publication boundary**: PR #355 remains open and unmerged. No live ADO, GitHub, Jira, Azure, webhook, deployment, credential, or release action was performed.

## Dispatch

* Updated the PowerShell and Node plugin hook paths to accept host isolation capability proof only from hook-level host data or a live namespace lease, never from dispatched tool arguments.
* Strict leases now require explicit isolated-process and isolated-auth proof; missing proof is `connection-isolation-unavailable`.
* Direct provider calls now match a lease by session, namespace, target fingerprint, and canonical provider-qualified `authRef` digest.
* Added target and operation checks for direct MCP tools, including alternate ADO repository parameter names and GitHub, Jira, Azure, and webhook target fields.
* Kept the no-connection legacy path unchanged.

## Connectors

* Connector resume acquires the task lock before re-resolving the current connection and treats persisted snapshots only as comparison evidence.
* Resume rejects target, credential-reference, scope, and snapshot-hash drift and no longer restores a removed connector default from saved state.
* Connector registration persists both the roster binding and connector-ID defaults, accepts a valid rebinding update, and rejects ambiguous automatic selections.
* File connectors with `requiresConnectionBinding=false` no longer inspect unrelated pending external bindings.

## Lifecycle and Studio

* Doctor refuses legacy migration when an active workspace or squad connection file already exists and uses no-overwrite staging for legacy workspace migration.
* Federation promotion validates, relocates, and preserves workspace-scope bindings.
* Portable federation import qualifies connection-map keys by source member, so two members may reuse one `bindingId` without collapsing their distinct targets or `authRef` values.
* Valid roster/connector registration updates now write the selected connection mapping while preserving an exact no-op replay.
* Studio validates all connection documents first, writes them in one publication attempt, and restores or removes transaction-owned files and state on failure.

## Watch, Approval, and Notification

* Watch push and PR publication now run a binding/credential preflight against the pinned trusted base before the real push.
* Applied-patch publication and marked PR/comment output continue to re-check target, operation, and `authRef`.
* GitHub approval workflow metadata can require one binding, target, purpose, and credential reference; incomplete or mismatched approval metadata stops the signal.
* Unauthorized and failure-escalation jobs check the trusted notification binding before posting.
* Shell-side impactful and notification commands resolve their effective GitHub remote and fail before push, PR update, approval, or notification when target, operation, or credential reference drifts.

## Controlled Host-Path Evidence

Tier 1 starts two real child PowerShell host processes with the same `serverId=shared-ado-alias`, distinct ADO projects/organizations, distinct `authRef` values, distinct namespace keys, and verified host lease records. The shipped `dispatch-guards.ps1` pre-tool path allows each session only its admitted project, denies a cross-session project and caller-self-attested proof, terminates one host, starts a replacement host, re-acquires its lease, resumes the unchanged pending file task, then rejects an `authRef`-only rebind.

## Regression and Base Comparison

| Surface | PR base | Remediated branch | Result |
| --- | ---: | ---: | --- |
| Existing Tier 0 Connector/Watch suites | 400 passed | 400 passed | No regression |
| New/extended Tier 0 connection and registration cases | Not present | 27 passed | Added coverage |
| Existing portable Tier 1 | 5 passed | 6 passed | Added member-qualified duplicate-ID coverage |
| New Tier 1 connection lifecycle | Not present | 7 passed | Host concurrency, restart/resume, Doctor, promotion |
| Studio | 7 passed | 9 passed | Added publication rollback coverage |
| Package/build/budget conformance | N/A for focused delta | 314 passed, 5 skipped | Passed |

Focused branch totals were 427 affected Tier 0, 13 affected Tier 1, and 9 Studio tests with zero failures. Controlled host-path regression: 1 passed. `scripts/Test-SourceHeaders.ps1` reported Eligible=449, Headed=449, exit 0. Hot-file budgets reported 38 passed, 0 failed. `git diff --check` passed.

## Remaining Gate

The implementation meets the requested demonstration exit criterion. It remains at review/STOP for merge pending independent review and the human PR decision; this record does not merge PR #355 or waive that gate.

## Independent Review Closure

The first post-verdict review reported five follow-up findings (`RV-001` through `RV-005`). They were closed as follows:

* **RV-001**: Hook session identity in `scripts/plugin-hooks/dispatch-guards.ps1` and `scripts/plugin-hooks/dispatch-guards.sh` is taken only from host hook metadata (`sessionId` / `session_id`) or `$env:HVE_SQUAD_SESSION_ID`. Any mismatched `toolArgs.sessionId` / `dispatch.sessionId` is denied (`connection-session-lease-mismatch; connection-isolation-unavailable`), unleased or sessionless invocations never fall back to matching active leases by `bindingId` or single-lease count, and sessions holding a lease for one binding cannot switch to an unleased `bindingId`.
* **RV-002**: Watch `apply`, `post-review`, `Invoke-SquadWatchMarkedBody.ps1`, `Invoke-SquadWatchAppliedPatch.ps1`, `escalate-unauthorized`, and `escalate-failure` paths across `.github/workflows/squad-watch.yml` and `squad-src/.github/skills/squad/squad-watch.workflow.yml` consistently pass `-ExpectedAuthRef 'env:GH_TOKEN'`, while `squad-src/.github/skills/squad/github-approval-watcher.workflow.yml` accepts both `env:GITHUB_TOKEN` and `env:GH_TOKEN` on approval-channel metadata.
* **RV-003**: `scripts/plugin-hooks/notification-audit.ps1` and `scripts/plugin-hooks/notification-audit.sh` accept GitHub `purpose: "work"` bindings for `purpose=notify`, resolve `defaultBindings.notifications` before falling back to `defaultBindings.providers[provider]`, and enforce `authRef` drift checks (`connection-auth-reference-drift`) across `toolArgs.authRef`, `authRef=` command markers, and the default `env:GH_TOKEN` GitHub CLI reference.
* **RV-004**: `scripts/plugin-hooks/dispatch-guards.sh` enforces Node hook parity for `legacy-single-target` mutating blocks, `authRef` and `authRefDigest` drift checks, GitHub `approve` operation `target.purpose="approval"` enforcement, and normalized ADO repository diagnostics matching `scripts/plugin-hooks/dispatch-guards.ps1`.
* **RV-005**: The temporary `.base-compare-355` directory was removed and `git status --short` is clean of scratch comparison directories.

Focused regressions were extended to assert both caller-forged `sessionId`/`bindingId` denial and sessionless `bindingId` lease-fallback denial, as well as valid GitHub notification auditing (`ConnectionIsolation.Tests.ps1`: `19/19`, `RegisterSquadConnector.Tests.ps1`: `8/8`, `WatchMode.Tests.ps1`: `154/154`, `studio.test.mjs`: `9/9`, `ConnectionLifecycle.Tests.ps1`: `7/7`, `PortableSquadLifecycle.Tests.ps1`: `6/6`). The controlled two-host same-alias ADO restart/resume proof remains passing.
