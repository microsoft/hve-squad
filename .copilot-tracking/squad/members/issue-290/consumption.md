---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: issue-290-autopilot-025a9708)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | gpt-6.2-sol | dispatch-reported | GPT-6.2 Sol | default |
| lead |  | Squad Lead | gemini-4-argon | dispatch-reported, cli-pinned | Gemini 4 Argon | default |
| developer |  | Squad Implementor | gemini-4-argon | cli-pinned | Gemini 4 Argon | default |
| tester |  | Squad Reviewer | gemini-4-argon | cli-pinned | Gemini 4 Argon | fast |
| security |  | Security Planner | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| rai |  | RAI Planner | gemini-4-carbon | cli-pinned | Gemini 4 Carbon | default |
| orchestration |  | Squad Scribe | unknown | unresolved | Claude Sonnet 4.6 | mixed |

## Usage & Cost

| Role | Turns | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |
| ---- | ----- | --------- | ------ | -------- | ---------- | ---------------- | ------------ | ----- |
| researcher | 58 | 1,583,571 | 1,442,624 | 138,926 | 17,058 | 7.5733 | 757.33 | estimated |
| lead | 72 | 2,028,800 | 8,115,200 | 0 | 144,000 | 6.3091 | 630.91 | estimated |
| developer | 105 | 3,402,000 | 13,608,000 | 0 | 210,000 | 10.2648 | 1,026.48 | estimated |
| tester | 126 | 3,723,200 | 14,892,800 | 0 | 189,000 | 10.8257 | 1,082.57 | estimated |
| security | 35 | 826,000 | 3,304,000 | 0 | 52,500 | 2.5074 | 250.74 | estimated |
| rai | 15 | 234,000 | 936,000 | 0 | 22,500 | 0.7866 | 78.66 | estimated |
| orchestration | 48 | 187,200 | 748,800 | 288,000 | 38,400 | 2.4422 | 244.22 | tier-default |
| **Total** | **459** | **11,984,771** | **43,047,424** | **426,926** | **673,458** | **40.7091** | **4,070.91** | |

### Derivation

```text
autopilot-run-issue-290-autopilot-025a9708.md — 0 block(s) — identities: 25dd8f9c,6dbac575,6c7586df
RAI Planner.md — 1 block(s) — identities: 0bf17cdb
Security Planner.md — 1 block(s) — identities: d08c305e
Squad Implementor.md — 3 block(s) — identities: b97ab3da,2d8483a6,2fb12b99
Squad Lead.md — 2 block(s) — identities: 37e116ad,57af2795
Squad Researcher.md — 1 block(s) — identities: a12e508c
Squad Reviewer.md — 3 block(s) — identities: 9d235154,e75616f9,4da8b114
Squad Scribe.md — 12 block(s) — identities: 8057d4f5,12957640,5b27475c,87c8ec51,f343273f,17a1f45c,de0456cc,08acb24a,2261473d,0678e34e,0ca4b775,652100e1
researcher     turns 58           1583571 × 4.00 + 1442624 × 0.20 + 138926 × 5.00 + 17058 × 15.00 = 7573308.8 / 1e6 = 7.5733
lead           turns 50+22=72     2028800 × 2.00 + 8115200 × 0.10 + 0 × 0.00 + 144000 × 10.00 = 6309120 / 1e6 = 6.3091
developer      turns 35+35+35=105 3402000 × 2.00 + 13608000 × 0.10 + 0 × 0.00 + 210000 × 10.00 = 10264800 / 1e6 = 10.2648
tester         turns 46+62+18=126 3723200 × 2.00 + 14892800 × 0.10 + 0 × 0.00 + 189000 × 10.00 = 10825680 / 1e6 = 10.8257
security       turns 35           826000 × 2.00 + 3304000 × 0.10 + 0 × 0.00 + 52500 × 10.00 = 2507400 / 1e6 = 2.5074
rai            turns 15           234000 × 2.00 + 936000 × 0.10 + 0 × 0.00 + 22500 × 10.00 = 786600 / 1e6 = 0.7866
orchestration  turns 4+4+4+4+4+4+4+4+4+4+4+4=48 187200 × 3.00 + 748800 × 0.30 + 288000 × 3.75 + 38400 × 15.00 = 2442240 / 1e6 = 2.4422
                                                                                        total = 40.7091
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
| Deliverables produced | 6 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 6 | derived |
| Dispatches (excluding Scribe) | 14 | derived |
| Rework dispatches | 3 | derived |
| First-pass yield | n/a | derived |
| Est. credits per accepted deliverable | n/a | estimated |
| Rework share of est. credits | 27.0% | estimated |
| Orchestration share of est. credits | 6.0% | estimated |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (illustrative)

This run consumed an estimated **$40.7091 (~4070.91 AI credits)** across 6 specialized agent(s) (squad figure only; native per-role attribution unavailable; manual baseline and saving unavailable).
