---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: run-332-01)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | gpt-6.2-sol | cli-pinned | GPT-6.2 Sol | default |
| lead |  | Squad Lead | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| developer |  | Squad Implementor | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| tester |  | Squad Reviewer | gemini-4-argon | cli-pinned | Gemini 4 Argon | fast |
| architect |  | System Architecture Reviewer | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| security |  | Security Planner | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| cost-manager |  | Squad Cost Manager | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| challenger |  | Squad Challenger | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| technical-writer |  | Squad Technical Writer | gemini-4-argon | cli-pinned | Gemini 4 Argon | fast |
| prompt-engineer |  | Squad Prompt Engineer | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| orchestration |  | Squad Scribe | claude-sonnet-5.5 | session-inherited | Claude Sonnet 5.5 | mixed |

## Usage & Cost

| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |
| ---- | ----- | --------- | ------ | -------- | ---------- | ---------------- | ------------ | ----- |
| researcher | 87 | 3,688,800 | 14,755,200 | 384,000 | 108,750 | 21.2575 | 2,125.75 | estimated |
| lead | 77 | 3,264,800 | 13,059,200 | 0 | 154,000 | 9.3755 | 937.55 | estimated |
| developer | 217 | 17,947,200 | 71,788,800 | 0 | 434,000 | 47.4133 | 4,741.33 | estimated |
| tester | 87 | 3,862,800 | 15,451,200 | 0 | 130,500 | 10.5757 | 1,057.57 | estimated |
| architect | 66 | 2,376,000 | 9,504,000 | 0 | 99,000 | 6.6924 | 669.24 | estimated |
| security | 59 | 1,958,800 | 7,835,200 | 0 | 88,500 | 5.5861 | 558.61 | estimated |
| cost-manager | 47 | 1,334,800 | 5,339,200 | 0 | 70,500 | 3.9085 | 390.85 | estimated |
| challenger | 94 | 4,436,800 | 17,747,200 | 0 | 141,000 | 12.0583 | 1,205.83 | estimated |
| technical-writer | 71 | 3,834,000 | 15,336,000 | 0 | 142,000 | 10.6216 | 1,062.16 | estimated |
| prompt-engineer | 184 | 16,153,200 | 64,612,800 | 0 | 368,000 | 42.4477 | 4,244.77 | estimated |
| orchestration | 44 | 171,600 | 686,400 | 264,000 | 35,200 | 1.4238 | 142.38 | estimated |
| **Total** | **1,033** | **59,028,800** | **236,115,200** | **648,000** | **1,771,450** | **171.3605** | **17,136.05** | |

### Derivation

```text
Security Planner.md — 1 block(s) — identities: 1b10942b
Squad Challenger.md — 1 block(s) — identities: 5ee115ff
Squad Cost Manager.md — 1 block(s) — identities: 9a7ccb26
Squad Implementor.md — 2 block(s) — identities: d19f1d9f,7c212c5b
Squad Lead.md — 1 block(s) — identities: 2bf337ac
Squad Prompt Engineer.md — 2 block(s) — identities: 8b5ef7aa,ecd036ba
Squad Researcher.md — 1 block(s) — identities: 1f0d6e51
Squad Reviewer.md — 1 block(s) — identities: 775d5acf
Squad Scribe.md — 11 block(s) — identities: 148a4fc9,4516b1c7,779b568f,f9741087,ff3ce4e4,392feec8,26e3a890,a3b0b8b4,b222bc2e,79bd982b,a8a7ccd9
Squad Technical Writer.md — 1 block(s) — identities: 7b91829c
System Architecture Reviewer.md — 1 block(s) — identities: 3e47ef0b
researcher     turns 87           3688800 × 4.00 + 14755200 × 0.20 + 384000 × 5.00 + 108750 × 15.00 = 21257490 / 1e6 = 21.2575
lead           turns 77           3264800 × 2.00 + 13059200 × 0.10 + 0 × 0.00 + 154000 × 10.00 = 9375520 / 1e6 = 9.3755
developer      turns 75+142=217   17947200 × 2.00 + 71788800 × 0.10 + 0 × 0.00 + 434000 × 10.00 = 47413280 / 1e6 = 47.4133
tester         turns 87           3862800 × 2.00 + 15451200 × 0.10 + 0 × 0.00 + 130500 × 10.00 = 10575720 / 1e6 = 10.5757
architect      turns 66           2376000 × 2.00 + 9504000 × 0.10 + 0 × 0.00 + 99000 × 10.00 = 6692400 / 1e6 = 6.6924
security       turns 59           1958800 × 2.00 + 7835200 × 0.10 + 0 × 0.00 + 88500 × 10.00 = 5586120 / 1e6 = 5.5861
cost-manager   turns 47           1334800 × 2.00 + 5339200 × 0.10 + 0 × 0.00 + 70500 × 10.00 = 3908520 / 1e6 = 3.9085
challenger     turns 94           4436800 × 2.00 + 17747200 × 0.10 + 0 × 0.00 + 141000 × 10.00 = 12058320 / 1e6 = 12.0583
technical-writer turns 71           3834000 × 2.00 + 15336000 × 0.10 + 0 × 0.00 + 142000 × 10.00 = 10621600 / 1e6 = 10.6216
prompt-engineer turns 35+149=184   16153200 × 2.00 + 64612800 × 0.10 + 0 × 0.00 + 368000 × 10.00 = 42447680 / 1e6 = 42.4477
orchestration  turns 4+4+4+4+4+4+4+4+4+4+4=44 171600 × 2.00 + 686400 × 0.10 + 264000 × 2.50 + 35200 × 10.00 = 1423840 / 1e6 = 1.4238
                                                                                        total = 171.3605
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
| Deliverables produced | 10 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 10 | derived |
| Dispatches (excluding Scribe) | 12 | derived |
| Rework dispatches | 0 | derived |
| First-pass yield | n/a | derived |
| Est. credits per accepted deliverable | n/a | estimated |
| Rework share of est. credits | 0.0% | estimated |
| Orchestration share of est. credits | 0.8% | estimated |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (illustrative)

This run consumed an estimated **$171.3605 (~17136.05 AI credits)** across 10 specialized agent(s) (squad figure only; native per-role attribution unavailable; manual baseline and saving unavailable).
