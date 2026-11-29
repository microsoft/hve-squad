---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: run-331-01)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | gpt-6.2-sol | cli-pinned | GPT-6.2 Sol | default |
| lead |  | Squad Lead | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| developer |  | Squad Implementor | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| tester |  | Squad Reviewer | gemini-4-argon | cli-pinned | Gemini 4 Argon | fast |
| architect |  | System Architecture Reviewer | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| cost-manager |  | Squad Cost Manager | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| prompt-engineer |  | Squad Prompt Engineer | gemini-4-argon, claude-opus-4-6 | cli-pinned, dispatch-reported | Gemini 4 Argon, Claude Sonnet 4.6 | default |
| technical-writer |  | Squad Technical Writer | claude-opus-4-6 | dispatch-reported | Claude Sonnet 4.6 | fast |
| security |  | Security Planner | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| orchestration |  | Squad Scribe | unknown | unresolved | Claude Sonnet 4.6 | mixed |

## Usage & Cost

| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |
| ---- | ----- | --------- | ------ | -------- | ---------- | ---------------- | ------------ | ----- |
| researcher | 12 | 148,800 | 595,200 | 84,000 | 15,000 | 1.3592 | 135.92 | estimated |
| lead | 15 | 264,000 | 1,056,000 | 0 | 30,000 | 0.9336 | 93.36 | estimated |
| developer | 35 | 1,134,000 | 4,536,000 | 0 | 70,000 | 3.4216 | 342.16 | estimated |
| tester | 18 | 302,400 | 1,209,600 | 0 | 27,000 | 0.9958 | 99.58 | estimated |
| architect | 10 | 136,000 | 544,000 | 0 | 15,000 | 0.4764 | 47.64 | estimated |
| cost-manager | 10 | 136,000 | 544,000 | 0 | 15,000 | 0.4764 | 47.64 | estimated |
| prompt-engineer | 70 | 2,268,000 | 9,072,000 | 264,000 | 140,000 | 10.2244 | 1,022.44 | estimated |
| technical-writer | 35 | 1,134,000 | 4,536,000 | 264,000 | 70,000 | 6.8028 | 680.28 | estimated |
| security | 10 | 136,000 | 544,000 | 0 | 15,000 | 0.4764 | 47.64 | estimated |
| orchestration | 44 | 171,600 | 686,400 | 264,000 | 35,200 | 2.2387 | 223.87 | tier-default |
| **Total** | **259** | **5,830,800** | **23,323,200** | **876,000** | **432,200** | **27.4053** | **2,740.53** | |

### Derivation

```text
Security Planner.md — 1 block(s) — identities: d94292d9
Squad Cost Manager.md — 1 block(s) — identities: 18ad9cb2
Squad Implementor.md — 1 block(s) — identities: 43b44a8f
Squad Lead.md — 1 block(s) — identities: e73bc170
Squad Prompt Engineer.md — 2 block(s) — identities: 822729e2,0311ddac
Squad Researcher.md — 1 block(s) — identities: 763348b2
Squad Reviewer.md — 1 block(s) — identities: 394ac443
Squad Scribe.md — 11 block(s) — identities: 324b0dfe,d3c33e23,e2c3be06,5505b9a8,1fc4939f,2bb6af56,411e0743,f8435489,c660f2f7,c5bf8442,15677017
Squad Technical Writer.md — 1 block(s) — identities: 6806aef0
System Architecture Reviewer.md — 1 block(s) — identities: d08eb986
researcher     turns 12           148800 × 4.00 + 595200 × 0.20 + 84000 × 5.00 + 15000 × 15.00 = 1359240 / 1e6 = 1.3592
lead           turns 15           264000 × 2.00 + 1056000 × 0.10 + 0 × 0.00 + 30000 × 10.00 = 933600 / 1e6 = 0.9336
developer      turns 35           1134000 × 2.00 + 4536000 × 0.10 + 0 × 0.00 + 70000 × 10.00 = 3421600 / 1e6 = 3.4216
tester         turns 18           302400 × 2.00 + 1209600 × 0.10 + 0 × 0.00 + 27000 × 10.00 = 995760 / 1e6 = 0.9958
architect      turns 10           136000 × 2.00 + 544000 × 0.10 + 0 × 0.00 + 15000 × 10.00 = 476400 / 1e6 = 0.4764
cost-manager   turns 10           136000 × 2.00 + 544000 × 0.10 + 0 × 0.00 + 15000 × 10.00 = 476400 / 1e6 = 0.4764
NOTE: prompt-engineer blocks priced at more than one rate; the line below uses the first block's rate over the aggregated tokens, but the role's Cost column above sums each block at its own rate.
prompt-engineer turns 35+35=70     2268000 × 2.00 + 9072000 × 0.10 + 264000 × 0.00 + 140000 × 10.00 = 6843200 / 1e6 = 10.2244
technical-writer turns 35           1134000 × 3.00 + 4536000 × 0.30 + 264000 × 3.75 + 70000 × 15.00 = 6802800 / 1e6 = 6.8028
security       turns 10           136000 × 2.00 + 544000 × 0.10 + 0 × 0.00 + 15000 × 10.00 = 476400 / 1e6 = 0.4764
orchestration  turns 4+4+4+4+4+4+4+4+4+4+4=44 171600 × 3.00 + 686400 × 0.30 + 264000 × 3.75 + 35200 × 15.00 = 2238720 / 1e6 = 2.2387
                                                                                        total = 27.4053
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
| Deliverables produced | 9 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 9 | derived |
| Dispatches (excluding Scribe) | 10 | derived |
| Rework dispatches | 0 | derived |
| First-pass yield | n/a | derived |
| Est. credits per accepted deliverable | n/a | estimated |
| Rework share of est. credits | 0.0% | estimated |
| Orchestration share of est. credits | 8.2% | estimated |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (illustrative)

This run consumed an estimated **$27.4053 (~2740.53 AI credits)** across 9 specialized agent(s) (squad figure only; native per-role attribution unavailable; manual baseline and saving unavailable).
