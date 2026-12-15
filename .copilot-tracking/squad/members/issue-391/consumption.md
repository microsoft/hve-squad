---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: autopilot-run-49475914885)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | Claude Sonnet 5.5 (copilot) | host-reported | native credits | default |
| lead |  | Squad Lead | Claude Sonnet 5.5 (copilot) | host-reported | native credits | default |
| developer |  | Squad Implementor | Claude Sonnet 5.5 (copilot) | host-reported | native credits | default |
| tester |  | Squad Reviewer | Claude Haiku 5.5 (copilot) | host-reported | native credits | fast |
| orchestration |  | Coordinator+Scribe | claude-sonnet-5 | host-reported | native credits | mixed |

## Usage & Cost

| Role | Requests | In Tokens | Cached | Cache Wr | Out Tokens | Exact Cost (USD) | Exact Credits | Basis |
| ---- | -------- | --------- | ------ | -------- | ---------- | ---------------- | ------------- | ----- |
| researcher | 14 | 1,530 | 554,070 | 61,090 | 10,584 | 0.3170 | 31.70 | exact-native |
| lead | 4 | 2,239 | 123,707 | 25,477 | 6,664 | 0.1472 | 14.72 | exact-native |
| developer | 170 | 20,142 | 30,850,608 | 3,213,426 | 107,130 | 12.2302 | 1223.02 | exact-native |
| tester | 20 | 2,897 | 957,344 | 101,163 | 22,116 | 0.0336 | 3.36 | exact-native |
| orchestration | 156 | 95,887 | 35,362,910 | 593,686 | 108,463 | 9.8332 | 983.32 | exact-native |
| **Total** | **364** | **122,695** | **67,848,639** | **3,994,842** | **254,957** | **22.5612** | **2256.12** | **exact-native** |

### Derivation

```text
autopilot-run-49475914885.md — 0 block(s) — identities: (none)
Squad Implementor.md — 3 block(s) — identities: 8113905a,ad7080f7,63852242
Squad Lead.md — 1 block(s) — identities: 56f282af
Squad Researcher.md — 1 block(s) — identities: 71102e63
Squad Reviewer.md — 3 block(s) — identities: a6e102b2,bc61ad4b,faeca19d
Squad Scribe.md — 10 block(s) — identities: 1ef63407,4cc697cc,2afdb83e,9ea74634,54ade426,f302efb0,3b86f87d,d2a57a1b,43676747,8b7163c9
Native usage snapshot — session: adf16c36-05a3-4987-9185-3129dadc310e; records: 364; through: 2026-12-15T08:44:03.530Z; digest: 7081E7D08DC46DBEE1E44085A1C2D17BC2D0C38B19682317077B3EAB5330CEDF
researcher         requests 14     input 1530       cached 554070     cache-write 61090      output 10584      nano-AIU 31703200000 = 31.70 credits / 0.3170 USD
lead               requests 4      input 2239       cached 123707     cache-write 25477      output 6664       nano-AIU 14718120000 = 14.72 credits / 0.1472 USD
developer          requests 170    input 20142      cached 30850608   cache-write 3213426    output 107130     nano-AIU 1223020980000 = 1223.02 credits / 12.2302 USD
tester             requests 20     input 2897       cached 957344     cache-write 101163     output 22116      nano-AIU 3356651500 = 3.36 credits / 0.0336 USD
orchestration      requests 156    input 95887      cached 35362910   cache-write 593686     output 108463     nano-AIU 983320100000 = 983.32 credits / 9.8332 USD
total nano-AIU 2256119051500 = 2256.12 credits / 22.5612 USD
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
| Deliverables produced | 3 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 3 | derived |
| Dispatches (excluding Scribe) | 8 | derived |
| Rework dispatches | 3 | derived |
| First-pass yield | n/a | derived |
| Exact credits per accepted deliverable | n/a | measured |
| Rework share of exact credits | n/a | unavailable without per-history-run identity |
| Orchestration share of exact credits | 43.6% | measured |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (exact native actual)

| Scenario | Basis | AI Credits | USD |
| -------- | ----- | ----------: | --: |
| With HVE Squad through 2026-12-15T08:44:03.530Z | complete deduplicated native records; coordinator and descendants included | 2256.12 | 22.5612 |
| Without HVE Squad: same exact role-request token categories on `Claude Sonnet 5.5 (copilot)`, no coordinator or Scribe | calculated counterfactual from exact request tokens | 1327.00 | 13.2700 |

HVE Squad is **9.2912 USD (70.0%) higher** than the same exact role traffic on `Claude Sonnet 5.5 (copilot)`.

> The HVE Squad row is exact as of the native session snapshot: 364 complete accounting records, cumulative digest `7081E7D08DC46DBEE1E44085A1C2D17BC2D0C38B19682317077B3EAB5330CEDF`. The without-Squad row is not an observed alternate run; it holds every exact role request's uncached input, cache read, cache write, and output counts constant, reprices them on one model, and excludes coordinator/Scribe overhead. It therefore measures routing savings on identical traffic and does not invent context growth, rework, or behavioral differences for a hypothetical manual run.
