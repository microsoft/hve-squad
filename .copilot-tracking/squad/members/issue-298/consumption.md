---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: issue-298-verdict-rereview)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | gpt-6.2-sol | dispatch-reported | GPT-6.2 Sol | default |
| lead |  | Squad Lead | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| developer |  | Squad Implementor | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| tester |  | Squad Reviewer | gemini-4-argon | cli-pinned | Gemini 4 Argon | fast |
| architect |  | System Architecture Reviewer | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| cost-manager |  | Squad Cost Manager | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| orchestration |  | Squad Scribe | mai-code-2 | session-inherited | MAI Code 2 | mixed |

## Usage & Cost

| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |
| ---- | ----- | --------- | ------ | -------- | ---------- | ---------------- | ------------ | ----- |
| researcher | 51 | 69 | 1,936,792 | 141,615 | 20,033 | 1.3962 | 139.62 | estimated |
| lead | 55 | 92,000 | 0 | 0 | 14,500 | 0.3290 | 32.90 | estimated |
| developer | 419 | 28,095,600 | 112,382,400 | 0 | 838,000 | 75.8094 | 7,580.94 | estimated |
| tester | 318 | 10,913,600 | 43,654,400 | 0 | 477,000 | 30.9626 | 3,096.26 | estimated |
| architect | 115 | 3,994,000 | 15,976,000 | 0 | 172,500 | 11.3106 | 1,131.06 | estimated |
| cost-manager | 39 | 982,800 | 3,931,200 | 0 | 58,500 | 2.9437 | 294.37 | estimated |
| orchestration | 92 | 358,800 | 1,435,200 | 0 | 73,600 | 0.3993 | 39.93 | estimated |
| **Total** | **1,089** | **44,436,869** | **179,315,992** | **141,615** | **1,654,133** | **123.1509** | **12,315.09** | |

### Derivation

```text
autopilot-run-issue-298-autopilot-2026-12-01.md — 0 block(s) — identities: (none)
Squad Cost Manager.md — 1 block(s) — identities: 293d6baf
Squad Implementor.md — 7 block(s) — identities: 243ba457,6a3d3923,13ec8906,5a26c82f,d2270fdc,2de15e2c,f31ebbb7
Squad Lead.md — 1 block(s) — identities: a8957492
Squad Researcher.md — 1 block(s) — identities: 9033438c
Squad Reviewer.md — 7 block(s) — identities: 1ae8f291,4a3756cc,da5d37cf,9e62e882,61bf8d4c,93b6e9be,93be3ca8
Squad Scribe.md — 23 block(s) — identities: 3214ce4a,0dd1b69b,0bc51f5f,f5a6ab36,7104449a,dc593424,ff856e91,6d9288ab,1898abf2,451a195f,e9e1106c,7712ec19,01b84604,f633a18a,636b2f30,454d8b2c,1713ebea,8141620b,a83c537a,c25f4c16,1587a05f,94620e7a,fccb2659
System Architecture Reviewer.md — 2 block(s) — identities: fb88d6a3,a880c383
researcher     turns 51           69 × 4.00 + 1936792 × 0.20 + 141615 × 5.00 + 20033 × 15.00 = 1396204.4 / 1e6 = 1.3962
lead           turns 55           92000 × 2.00 + 0 × 0.10 + 0 × 0.00 + 14500 × 10.00 = 329000 / 1e6 = 0.3290
developer      turns 165+68+46+35+35+35+35=419 28095600 × 2.00 + 112382400 × 0.10 + 0 × 0.00 + 838000 × 10.00 = 75809440 / 1e6 = 75.8094
tester         turns 97+61+53+52+19+18+18=318 10913600 × 2.00 + 43654400 × 0.10 + 0 × 0.00 + 477000 × 10.00 = 30962640 / 1e6 = 30.9626
architect      turns 75+40=115    3994000 × 2.00 + 15976000 × 0.10 + 0 × 0.00 + 172500 × 10.00 = 11310600 / 1e6 = 11.3106
cost-manager   turns 39           982800 × 2.00 + 3931200 × 0.10 + 0 × 0.00 + 58500 × 10.00 = 2943720 / 1e6 = 2.9437
orchestration  turns 4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4+4=92 358800 × 0.50 + 1435200 × 0.03 + 0 × 0.00 + 73600 × 2.50 = 399280 / 1e6 = 0.3993
                                                                                        total = 123.1509
```

> This is the initialization and fallback shape. Exact mode replaces `Turns` with
> `Requests`, `Est. Cost` / `Est. Credits` with `Exact Cost` / `Exact Credits`, and
> every row's basis with `exact-native`. Its input column is uncached billed input;
> cache read and cache write remain separate, so the four token columns are
> disjoint and reproduce native token-detail charges. The exact Attribution table
> uses `host-reported` and `native credits`; fallback Attribution preserves the
> existing model-source ladder. 1 AI credit = 0.01 USD.
>
> The `<file>.md — <n> block(s) — identities: <hash>,<hash>,...` line uses the history file's basename, without a `history/` prefix. It is the ledger's own record of which `###` entries it has already folded in, one short deterministic hash per entry in file order. The initial Scribe-only seed records an empty prefix; the first ledger write replaces it with actual identities. A rewrite that finds this run's recorded identities are not an ordered prefix of the file's current identities — same count but different hashes, or fewer current entries than recorded — means an entry was overwritten, reordered, or removed since the last rewrite rather than only appended to, and `Measure-SquadLedger.ps1 -Check` (or render mode) refuses rather than silently accepting it. A pre-existing ledger with no recorded identities at all (an older-format entry) only warns when checked plainly; it never fails on that account alone. But the Scribe's own post-write self-check always runs `-Check` together with `-ExpectedHistoryCounts` (*scribe-procedure.md*'s Write-Completeness Self-Check Step 3), and in that combination a Derivation missing identities entirely, or missing them for only some of the touched files (a partial paste), FAILS instead of warning — that call always follows a fresh write, so a missing or partial paste there is this run's own defect, never a genuinely old ledger.

## Unit Economics (value)

| Measure | Value | Label |
| ------- | ----- | ----- |
| Deliverables produced | 11 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 11 | derived |
| Dispatches (excluding Scribe) | 19 | derived |
| Rework dispatches | 1 | derived |
| First-pass yield | n/a | derived |
| Est. credits per accepted deliverable | n/a | estimated |
| Rework share of est. credits | 2.8% | estimated |
| Orchestration share of est. credits | 0.3% | estimated |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (illustrative)

This run consumed an estimated **$123.1509 (~12315.09 AI credits)** across 6 specialized agent(s) (squad figure only; native per-role attribution unavailable; manual baseline and saving unavailable).
