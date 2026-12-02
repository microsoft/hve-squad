<!-- markdownlint-disable-file -->
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Issue #298 / PR #355 Maintainer-Verdict Re-Review

Verdict: Pass

* **Maintainer Gate Verdict**: `Pass` (all five prior review findings `RV-001` through `RV-005` resolved; PR `#355` remains unmerged pending human PR merge decision)
* **Issue / PR**: `microsoft/hve-squad#298` / PR `#355` (`peter-n91-init-issue-298`)
* **Change Record Reviewed**: `.copilot-tracking/squad/members/issue-298/changes/issue-298-verdict-remediation.md`
* **Prior Verdict Review**: `.copilot-tracking/squad/members/issue-298/reviews/issue-298-verdict-review.md`
* **Plan Reviewed**: `.copilot-tracking/squad/members/issue-298/plans/issue-298-implementation-plan.md`
* **Reviewer**: Squad Reviewer (read-only verification)
* **Review Date**: 2026-12-02

---

## Executive Assessment

All five findings from `.copilot-tracking/squad/members/issue-298/reviews/issue-298-verdict-review.md` (`RV-001` through `RV-005`) have been verified resolved across the uncommitted diff, and all maintainer-verdict requirements are satisfied with automated Tier 0, Tier 1, Studio, and controlled two-host same-alias ADO runtime evidence:

1. **RV-001 Resolved — Authoritative Host Session Identity & Strict Lease Matching (`scripts/plugin-hooks/dispatch-guards.ps1`, `scripts/plugin-hooks/dispatch-guards.sh`)**:
   - Both PowerShell (`dispatch-guards.ps1:259-349, 623-719`) and Bash/Node (`dispatch-guards.sh:164-213, 286-331`) derive session identity exclusively from host hook metadata (`sessionId` / `session_id`) or `$env:HVE_SQUAD_SESSION_ID`.
   - Any caller-supplied `toolArgs.sessionId` / `toolArgs.session_id` or `dispatch.sessionId` / `dispatch.session_id` that is present when the host session is empty or that differs from the host session is immediately denied with `connection-session-lease-mismatch; connection-isolation-unavailable` (`dispatch-guards.ps1:286-295, 700-709`; `dispatch-guards.sh:166-168, 288-290`).
   - Active lease lookup filters strictly by `$callerSessionId` (`dispatch-guards.ps1:298-311`, `dispatch-guards.sh:171-178`). If a session holds an active lease and passes a `bindingId` belonging to another binding or session, it is denied (`connection-session-lease-mismatch; connection-isolation-unavailable`). If a sessionless or unleased call targets a `strict` binding, `$matchedLease` remains `$null` and execution fails closed at `if ($isoMode -ceq 'strict' -and $null -eq $matchedLease)` (`dispatch-guards.ps1:346-348`, `dispatch-guards.sh:198-200`).

2. **RV-002 Resolved — Consistent Watch/Approval `ExpectedAuthRef` & Marked-Body Check (`.github/workflows/squad-watch.yml`, `squad-src/.github/skills/squad/squad-watch.workflow.yml`, `Invoke-SquadWatchMarkedBody.ps1`, `Invoke-SquadWatchAppliedPatch.ps1`, `github-approval-watcher.workflow.yml`)**:
   - `.github/workflows/squad-watch.yml:1765, 1945, 1989` and `squad-src/.github/skills/squad/squad-watch.workflow.yml:1749, 1986, 2033` consistently pass `-ExpectedAuthRef 'env:GH_TOKEN'` across `apply`, `escalate-unauthorized`, and `escalate-failure`.
   - `squad-src/.github/skills/squad/scripts/Invoke-SquadWatchMarkedBody.ps1:91-102` and `Invoke-SquadWatchAppliedPatch.ps1:71-86` pass `-ExpectedAuthRef 'env:GH_TOKEN'` before rendering or validating `pr`, `comment`, `review`, or applied patch output.
   - `squad-src/.github/skills/squad/github-approval-watcher.workflow.yml:116` accepts both `env:github_token` and `env:gh_token` on approval issue metadata while enforcing `Connection Purpose: approval` and target repository match.

3. **RV-003 Resolved — Notification Audit Work-Purpose Compatibility, Default Binding Fallback, and `authRef` Drift (`scripts/plugin-hooks/notification-audit.ps1`, `scripts/plugin-hooks/notification-audit.sh`)**:
   - `notification-audit.ps1:156-160, 217-227` and `notification-audit.sh:113-118, 165-174` accept GitHub `target.purpose = 'work'` bindings when auditing `purpose = 'notify'` commands.
   - `notification-audit.ps1:162-172` and `notification-audit.sh:120-128` resolve `defaultBindings.notifications[provider]`, then `defaultBindings.notifications.default`, and fall back to `defaultBindings.providers[provider]`.
   - `notification-audit.ps1:203-215` and `notification-audit.sh:153-163` enforce `authRef` drift checks (`connection-auth-reference-drift`) against `toolArgs.authRef`, `authRef=<ref>` command markers, and the default `env:GH_TOKEN` GitHub CLI reference.

4. **RV-004 Resolved — PowerShell/Bash Hook Guard Parity & ADO Repository Diagnostic (`scripts/plugin-hooks/dispatch-guards.sh`, `scripts/plugin-hooks/dispatch-guards.ps1`)**:
   - `dispatch-guards.sh:181-235` verifies `matchedLease.authRefDigest` against the binding (`lines 184-185`), enforces `authRef` and `authRefDigest` drift checks (`lines 201-207`), blocks `legacy-single-target` on mutating operations `write`, `approve`, and `notify` (`lines 213-215`), requires `target.purpose === 'approval'` on GitHub `approve` operations (`line 232`), and checks `repository || repositoryId || repositoryNameOrId` on ADO calls (`lines 226-229`).
   - `dispatch-guards.ps1:414-415` interpolates `$actualRepo` in the Azure DevOps repository mismatch diagnostic.

5. **RV-005 Resolved — Working Tree Clean of Temporary Comparison Directories**:
   - `.base-compare-355/` has been removed; `git status --short` contains only the tracked remediation files and `.copilot-tracking/squad/members/issue-298/` artifacts.

---

## Per-Finding Disposition Table

| Finding ID | Prior Severity | Prior Issue | Current Disposition | Exact Verification Evidence |
| --- | --- | --- | --- | --- |
| **RV-001** | Critical (Blocker) | Caller `toolArgs.sessionId` / `dispatch.sessionId` trusted over host session; unleased `bindingId` fallthrough across sessions | **Closed / Verified Fixed** | `scripts/plugin-hooks/dispatch-guards.ps1:259-349, 623-719`; `scripts/plugin-hooks/dispatch-guards.sh:164-200, 286-331`; verified by `forgedSession` and `unleasedByBinding` assertions in `tests/tier1/ConnectionLifecycle.Tests.ps1:615-628` (`7/7` passed). |
| **RV-002** | High (Blocker) | Conflicting `env:GH_TOKEN` vs `env:GITHUB_TOKEN` in Watch workflows and missing `-ExpectedAuthRef` in `Invoke-SquadWatchMarkedBody.ps1` | **Closed / Verified Fixed** | `.github/workflows/squad-watch.yml:1765, 1945, 1989`; `squad-src/.github/skills/squad/squad-watch.workflow.yml:1749, 1986, 2033`; `squad-src/.github/skills/squad/scripts/Invoke-SquadWatchMarkedBody.ps1:91-102`; `squad-src/.github/skills/squad/scripts/Invoke-SquadWatchAppliedPatch.ps1:71-86`; `squad-src/.github/skills/squad/github-approval-watcher.workflow.yml:108-123`. |
| **RV-003** | High | `notification-audit.{ps1,sh}` rejected GitHub `purpose: "work"` bindings on `purpose=notify` and omitted `defaultBindings.providers` fallback and `authRef` drift checks | **Closed / Verified Fixed** | `scripts/plugin-hooks/notification-audit.ps1:155-172, 203-227`; `scripts/plugin-hooks/notification-audit.sh:112-128, 153-174`; verified in `tests/tier0/ConnectionIsolation.Tests.ps1:1221-1238` (`19/19` passed). |
| **RV-004** | Medium | Node fallback in `dispatch-guards.sh` lacked `legacy-single-target` mutating block, `authRefDigest` check, and GitHub `approve` purpose check; `dispatch-guards.ps1` interpolated `$ToolArgs['repository']` instead of `$actualRepo` | **Closed / Verified Fixed** | `scripts/plugin-hooks/dispatch-guards.sh:181-235`; `scripts/plugin-hooks/dispatch-guards.ps1:401-415`. |
| **RV-005** | Medium | Untracked `.base-compare-355/` directory in repository root | **Closed / Verified Fixed** | `git --no-pager status --short` confirms `.base-compare-355/` is absent. |

---

## Controlled Two-Host Same-Alias ADO Restart/Resume Status

* **Status**: **Verified Passing (`tests/tier1/ConnectionLifecycle.Tests.ps1:492-732`)**
* **Evidence**:
  1. Two real child `pwsh` host processes (`$hostA`, `$hostB`) start concurrently against the same `serverId = 'shared-ado-alias'` with distinct bindings (`ado-alpha` -> `contoso-alpha/AlphaProject` + `env:ADO_ALPHA_TOKEN` under `host-session-a`; `ado-beta` -> `contoso-beta/BetaProject` + `env:ADO_BETA_TOKEN` under `host-session-b`) and acquire distinct namespace leases (`$snapA.namespaceKey -ne $snapB.namespaceKey`).
  2. Real `scripts/plugin-hooks/dispatch-guards.ps1` `preToolUse` invocations allow `host-session-a` on `AlphaProject` and `host-session-b` on `BetaProject`, deny cross-project calls (`connection-target-verification-failed`), deny unleased sessions with forged `toolArgs.hostIsolationCapabilities` (`connection-isolation-unavailable`), deny caller-forged `toolArgs.sessionId = 'host-session-b'` / `bindingId = 'ado-beta'` from `host-session-a` (`connection-session-lease-mismatch; connection-isolation-unavailable`), and deny sessionless `bindingId = 'ado-beta'` lease fallback (`connection-isolation-unavailable`).
  3. A file connector task (`host-connector-binding` -> `ado-alpha`) is published (`status = 'awaiting'`), `$hostA` is stopped and restarted in a new `pwsh` process (`$restartedA`) that re-acquires the namespace lease, and `Invoke-SquadConnectorDispatch -Resume` succeeds unchanged (`status = 'awaiting'`) under the task lock.
  4. Rotating `ado-alpha`'s `authRef` to `env:ADO_ALPHA_ROTATED` causes `Invoke-SquadConnectorDispatch` to fail closed with `connection-identity-drift`.

---

## Independent Verification Runs

| Check / Suite | Command | Result |
| --- | --- | --- |
| Tier 0 Connection Isolation | `Invoke-Pester -Path 'tests/tier0/ConnectionIsolation.Tests.ps1' -Output Minimal` | **19 Passed, 0 Failed** (37.54s) |
| Tier 0 Connector Registration | `$c = New-PesterContainer -Path 'tests/tier0/RegisterSquadConnector.Tests.ps1' -Data @{ PackageRoot = (Resolve-Path '.').Path }; Invoke-Pester -Container $c -Output Minimal` | **8 Passed, 0 Failed** (93.37s) |
| Tier 0 Squad Studio (Node) | `node --test tests/tier0/squad-studio/studio.test.mjs` | **9 Passed, 0 Failed** (9.17s) |
| Tier 1 Connection Lifecycle (incl. 2-host ADO concurrency + restart/resume) | `Invoke-Pester -Path 'tests/tier1/ConnectionLifecycle.Tests.ps1' -Output Minimal` | **7 Passed, 0 Failed** (89.18s) |
| Source Headers & Diff Hygiene | `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` & `git --no-pager diff --check` | **Eligible=449, Headed=449, Exit 0**; diff check clean |

---

## Remaining Blockers & Publication Gate

* **Remaining Code/Test Blockers**: `none`
* **Publication Boundary**: PR `#355` was not committed, pushed, or merged during this review, and no live external provider calls were executed.
