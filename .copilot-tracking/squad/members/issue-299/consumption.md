---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: pr345-review-remediation)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | gpt-6.2-sol | cli-pinned | GPT-6.2 Sol | default |
| lead |  | Squad Lead | gemini-4-argon | dispatch-reported | Gemini 4 Argon | default |
| developer |  | Squad Implementor | Claude Opus 4.6 (copilot), gemini-4-argon | dispatch-reported, cli-pinned | Claude Sonnet 4.6, Gemini 4 Argon | default |
| tester |  | Squad Reviewer | claude-opus-4-6, claude-opus-4.6, mai-code-2 | dispatch-reported | Claude Sonnet 4.6, MAI Code 2 | fast |
| architect |  | System Architecture Reviewer | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| cost-manager |  | Squad Cost Manager | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| orchestration |  | Squad Scribe | mai-code-2 | session-inherited | MAI Code 2 | mixed |

## Usage & Cost

| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |
| ---- | ----- | --------- | ------ | -------- | ---------- | ---------------- | ------------ | ----- |
| researcher | 26 | 468,000 | 1,872,000 | 140,000 | 32,500 | 3.4339 | 343.39 | estimated |
| lead | 21 | 420,000 | 1,680,000 | 0 | 42,000 | 1.4280 | 142.80 | estimated |
| developer | 404 | 48,356,400 | 193,425,600 | 2,322,000 | 808,000 | 221.5332 | 22,153.32 | estimated |
| tester | 191 | 6,909,200 | 27,636,800 | 672,000 | 286,500 | 30.3368 | 3,033.68 | estimated |
| architect | 66 | 1,928,000 | 7,712,000 | 0 | 99,000 | 5.6172 | 561.72 | estimated |
| cost-manager | 10 | 136,000 | 544,000 | 0 | 15,000 | 0.4764 | 47.64 | estimated |
| orchestration | 52 | 202,800 | 811,200 | 0 | 41,600 | 0.2257 | 22.57 | estimated |
| **Total** | **770** | **58,420,400** | **233,681,600** | **3,134,000** | **1,324,600** | **263.0512** | **26,305.12** | |

### Derivation

```text
Squad Cost Manager.md — 1 block(s) — identities: bb2aa401
Squad Implementor.md — 3 block(s) — identities: 1569dd1c,4d8ccb19,79fb8682
Squad Lead.md — 1 block(s) — identities: 742d648b
Squad Researcher.md — 1 block(s) — identities: 0e99af9e
Squad Reviewer.md — 3 block(s) — identities: 098dd111,a1e5c3e4,bd942b3c
Squad Scribe.md — 13 block(s) — identities: 9b27c0b2,ea409fb5,9f9edc92,e7b4af89,49d992b2,1a5f6a56,9e7a3e05,d4f05ec9,1c032d7c,77f51298,3687dd3e,66aaa440,c28af9a2
System Architecture Reviewer.md — 2 block(s) — identities: 81dbe0f7,11ee5f59
researcher     turns 26           468000 × 4.00 + 1872000 × 0.20 + 140000 × 5.00 + 32500 × 15.00 = 3433900 / 1e6 = 3.4339
lead           turns 21           420000 × 2.00 + 1680000 × 0.10 + 0 × 0.00 + 42000 × 10.00 = 1428000 / 1e6 = 1.4280
NOTE: developer blocks priced at more than one rate; the line below uses the first block's rate over the aggregated tokens, but the role's Cost column above sums each block at its own rate.
developer      turns 142+227+35=404 48356400 × 3.00 + 193425600 × 0.30 + 2322000 × 3.75 + 808000 × 15.00 = 223924380 / 1e6 = 221.5332
NOTE: tester blocks priced at more than one rate; the line below uses the first block's rate over the aggregated tokens, but the role's Cost column above sums each block at its own rate.
tester         turns 67+78+46=191 6909200 × 3.00 + 27636800 × 0.30 + 672000 × 3.75 + 286500 × 15.00 = 35836140 / 1e6 = 30.3368
architect      turns 56+10=66     1928000 × 2.00 + 7712000 × 0.10 + 0 × 0.00 + 99000 × 10.00 = 5617200 / 1e6 = 5.6172
cost-manager   turns 10           136000 × 2.00 + 544000 × 0.10 + 0 × 0.00 + 15000 × 10.00 = 476400 / 1e6 = 0.4764
orchestration  turns 4+4+4+4+4+4+4+4+4+4+4+4+4=52 202800 × 0.50 + 811200 × 0.03 + 0 × 0.00 + 41600 × 2.50 = 225680 / 1e6 = 0.2257
                                                                                        total = 263.0512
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
| Deliverables produced | 7 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 7 | derived |
| Dispatches (excluding Scribe) | 11 | derived |
| Rework dispatches | 1 | derived |
| First-pass yield | n/a | derived |
| Est. credits per accepted deliverable | n/a | estimated |
| Rework share of est. credits | 58.1% | estimated |
| Orchestration share of est. credits | 0.1% | estimated |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (illustrative)

This run consumed an estimated **$263.0512 (~26305.12 AI credits)** across 6 specialized agent(s) (squad figure only; native per-role attribution unavailable; manual baseline and saving unavailable).
