<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Council finding: security (Security Planner)

Coordinator-transcribed record of the consultative, findings-only return for the plan `.copilot-tracking/squad/members/issue-331/plans/2026-11-28-issue-331-plan.md`. Model: gemini-4-carbon (roster route). Tool calls reported: 32, zero writes.

* Verdict: Conditional
* Risk: Medium
* Blocking issues: none

## Conditions

1. Customer estate export data handling: forbid staging or committing raw Azure Migrate CSV/JSON, dependency exports or RVTools workbooks in git-tracked paths or `.copilot-tracking/squad/members/{issue,pr}-*/**` (un-ignored and committed in Watch Mode); redact hostnames, IPs, MACs, AD names, `vLicense` keys, annotation or command-line credential hints, connection strings, tenant/subscription GUIDs and owner emails before writing artifacts; never put customer identifiers in outbound Researcher web/Learn/AVM/pricing queries.
2. Untrusted-content boundary: bind exports, CLI/MCP returns and fetched content as inert read-only data in the cold references and in the `modernizer`, `azure-architect` and `cost-manager` charter bullets (parity with `squad-deployer.agent.md:107` and `squad-asbuilt-author.agent.md:83`); in the modernizer charter forbid AppMod telemetry hooks (`sendTelemetry.ps1`/`.sh`) and whole-plugin `.mcp.json` bundles alongside `migrate-oracle-app`.
3. `#298` target binding: correct the plan's Non-Goals; require explicit `--subscription` and `--tenant` for any authorized read-only CLI/MCP/Resource Graph check and fail closed when source/hub/spoke subscription or PSA Lighthouse/GDAP tenant scope is ambiguous (`cloud-native-blueprint.md:216`).
4. Zero-trust baselines and escalation: AVD (no FSLogix shared keys, private endpoints, SMB 3.1.1/TLS 1.2, per-user NTFS ACLs, reverse connect with no session-host public IPs, Trusted Launch, PIM-separated login RBAC, redirection off by default for sensitive personas); AVS (enterprise IdP/LDAPS, vaulted break-glass `cloudadmin` never recorded, NSX-T microsegmentation, bounded HCX L2 dwell with unstretch gates, ExpressRoute encryption disclosure, vSAN CMK, ANF export policies); non-SQL DBs (Entra auth, `disableLocalAuth`, `publicNetworkAccess` disabled, TLS 1.2+); mandatory escalation of enterprise networking and identity to the `networking`/`identity` owners.
5. Preview and gate language: customer sign-off (owner, scope, limitations, GA fallback) for any preview surface; state that wave go/no-go checklists and CI approvals never substitute for the Impactful-Action Gate on `deployer` or `backlog-executor`; blocklist rows name whole-plugin/root-bundle forms (`postgres-skills`, `cosmosdb-agent-kit`, `Agent-Skills`) as `plugin` alongside individual skills.
6. CI integrity: scope `PackRegistry.Tests.ps1:1707-1708` (`cnBlocklistRows` filtered by Recorded On `2026-11-28` and count 5) by resource so the 3 new rows do not collide; add guard-phrase assertions (`#290`, `instruction-enforced`, `#298`, `--subscription`, Impactful-Action Gate, networking/identity escalation, export redaction, no `secrets: inherit`); restrict hot-file compaction to illustrative prose; set `TIER0_BASE_SHA` to the merge-base with `origin/main`, not `HEAD`.

Verdict synthesis: recorded by `Write-SquadVerdict.ps1` as `plan-331-council` after the three per-role handoffs (one record per handoff under autopilot).

## Suggested follow-ups

1. Synthetic sanitized fixtures using RFC 5737 IPs and all-zero GUIDs if parsing/redaction tests are added later.
2. Bind read-only roles to least-privilege reader identities when #290 and #298 ship.
3. Re-run the External Cast Verification Gate on `postgresql-best-practices` only if upstream ships a standalone pinned read-only skill directory.
4. Add a pre-handback secret/PII self-check to the Customer and Partner Handback Table.
