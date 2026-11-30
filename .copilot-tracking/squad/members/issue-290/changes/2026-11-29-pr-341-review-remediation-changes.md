<!-- markdownlint-disable-file -->
# PR #341 Review Remediation Deliverable (`RV-341-01` through `RV-341-07`)

**Squad Root**: `.copilot-tracking/squad/members/issue-290`
**Plan**: [2026-11-29-entra-agent-id-plan.md](../plans/2026-11-29-entra-agent-id-plan.md)
**Primary Changes Log**: [2026-11-29-entra-agent-id-changes.md](2026-11-29-entra-agent-id-changes.md)

## Findings Addressed

| Finding | Summary of Fix |
|---|---|
| `RV-341-01` | Reverted GitHub CLI matching in [scripts/plugin-hooks/impactful-action-gate.ps1](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1) and [scripts/plugin-hooks/impactful-action-gate.sh](../../../../../scripts/plugin-hooks/impactful-action-gate.sh) to destructive/irreversible operations only (`gh pr merge`, `gh (issue\|repo\|release) delete`, `gh api ... -X/--method DELETE`), allowing routine `gh issue/pr create\|close\|reopen\|edit` and non-`DELETE` `gh api` calls. Removed POSIX-incompatible `\b` from ERE in `impactful-action-gate.sh` in favor of portable `(^\|[^[:alnum:]_-])...($\|[^[:alnum:]_-])` boundary syntax. Updated [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1). |
| `RV-341-02` | Updated [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1) and [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1) so `advisory` mode is genuinely non-blocking (`admitted = $true`, `fallbackAllowed = $true`, structured `warnings`, `identityDiagnostics[].status = 'advisory'`) for missing primary/alternate/connector bindings, capability mismatches, scope mismatches, and non-fatal structural/row/shared-principal/host-attestation gaps. Preserved fail-closed blocks for fatal security/mode errors (`secret-material-rejected`, invalid/duplicate mode headers, `invalid-requested-identity-mode`, `identity-mode-downgrade-denied`, `federation-identity-mode-downgrade-denied`) and retry pinning (`identity-rebind-on-retry-denied`). Added Tier 0 tests in [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1). |
| `RV-341-03` | Updated strict `Squad Connector` candidate resolution in [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1) so a valid connector candidate never authorizes a different unbound or denied connector candidate. When the dispatch payload uniquely identifies a connector binding (`bindingId`, `connectorId`, `manifestPath`, or `dropPath`), only that exact binding is evaluated; when ambiguous across multiple connector bindings for the role, all candidates must be admitted. Added multi-binding regression coverage in [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1). |
| `RV-341-04` | Removed the `$HasHostCapabilities` bypass in `Complete-ConnectorExecutionIdentityLocal` in [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) so `Identity mode: strict` fails closed (`Status = 'error'`, `Reason = 'unsupported-host-worker-identity'`) when `HostCapabilities` is omitted. Updated strict connector tests in [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1) and [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1) and added a focused missing-`HostCapabilities` regression test. |
| `RV-341-05` | Guarded `Resolve-SquadIdentityBinding.ps1` dot-sourcing in [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1), [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1), and [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1) so missing `Resolve-SquadIdentityBinding.ps1` only denies when `team.md` declares a non-`off` `Identity mode` or a non-`off` `requestedIdentityMode` is active, preserving legacy `off`/no-mode behavior while still failing closed on `strict` drops. Updated [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1). |
| `RV-341-06` | Replaced fictional `COPILOT_WORKER_IDENTITY_ATTESTATIONS_JSON` in [docs/security/security-model.md](../../../../../docs/security/security-model.md) (and `COND-SEC-01` traceability in `2026-11-29-entra-agent-id-changes.md`) with `$hook['hostCapabilities']` / `hostCapabilities.workerIdentity`; updated `Read-SquadIdentityBindings` in [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1) to detect duplicate `## Identity Bindings` sections via `[regex]::Matches` and emit `multiple-identity-bindings-tables`; and aligned [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1) and [squad-src/.github/skills/squad/references/worker-identity-contract.md](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md) so `enforcementStatus` accepts `external-unverified` and `identityAttribution` is required when effective `Identity mode` is `strict` while remaining optional in `off`/`advisory`. Added tests in [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1) and [tests/tier0/WriteSquadHandoff.Tests.ps1](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1). |
| `RV-341-07` | Updated local PR description `.copilot-tracking/pr/pr.md` and live GitHub PR #341 (`microsoft/hve-squad#341`) body to change `Closes #290` to `Refs #290`. |

## Changed Paths

* [scripts/plugin-hooks/impactful-action-gate.ps1](../../../../../scripts/plugin-hooks/impactful-action-gate.ps1)
* [scripts/plugin-hooks/impactful-action-gate.sh](../../../../../scripts/plugin-hooks/impactful-action-gate.sh)
* [scripts/plugin-hooks/dispatch-guards.ps1](../../../../../scripts/plugin-hooks/dispatch-guards.ps1)
* [squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1](../../../../../squad-src/.github/skills/squad/scripts/SquadCoordinator.psm1)
* [squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1)
* [squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1](../../../../../squad-src/.github/skills/squad/scripts/New-SquadDispatchPlan.ps1)
* [squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1](../../../../../squad-src/.github/skills/squad/scripts/Resolve-SquadConnectorDispatch.ps1)
* [squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1](../../../../../squad-src/.github/skills/squad/scripts/Write-SquadHandoff.ps1)
* [squad-src/.github/skills/squad/references/worker-identity-contract.md](../../../../../squad-src/.github/skills/squad/references/worker-identity-contract.md)
* [docs/security/security-model.md](../../../../../docs/security/security-model.md)
* `.copilot-tracking/pr/pr.md` (local PR description artifact)
* [tests/tier0/Build-SquadPlugin.Tests.ps1](../../../../../tests/tier0/Build-SquadPlugin.Tests.ps1)
* [tests/tier0/CoordinatorRuntime.Tests.ps1](../../../../../tests/tier0/CoordinatorRuntime.Tests.ps1)
* [tests/tier0/ConnectorContract.Tests.ps1](../../../../../tests/tier0/ConnectorContract.Tests.ps1)
* [tests/tier0/ConnectorDispatch.Tests.ps1](../../../../../tests/tier0/ConnectorDispatch.Tests.ps1)
* [tests/tier0/WriteSquadHandoff.Tests.ps1](../../../../../tests/tier0/WriteSquadHandoff.Tests.ps1)

## Validation

* `npm run docs:test`: Passed (`195/195` tests across `7` suites).
* `tests/tier0/Build-SquadPlugin.Tests.ps1`: Passed (`91/91` tests).
* `tests/tier0/ConnectorContract.Tests.ps1`: Passed (`100/100` tests).
* `tests/tier0/CoordinatorRuntime.Tests.ps1`: Passed (`96/96` tests, including updated `RV-341-02` advisory and `RV-341-06` duplicate-table tests).
* `tests/tier0/ConnectorDispatch.Tests.ps1`: Passed (`102/102` tests, including `RV-341-04` missing-`HostCapabilities` test).
* `tests/tier0/WriteSquadHandoff.Tests.ps1`: Passed (`140/140` tests, including `RV-341-06` `external-unverified` and strict missing-`identityAttribution` tests).
* `tests/tier0/HotFileBudget.Tests.ps1`: Passed (`38/38` tests).
* `scripts/Test-SourceHeaders.ps1`: Passed (`Eligible=437 Headed=437 Excluded=190`, exit code `0`).
* `PSScriptAnalyzer` (`Error` severity across all modified PowerShell scripts/tests): Passed (`0` errors).
* `git --no-pager diff --check`: Passed (exit code `0`).
