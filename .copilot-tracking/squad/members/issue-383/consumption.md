---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: autopilot-run-49233861290)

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
| researcher | 9 | 2,373 | 376,420 | 63,983 | 11,901 | 0.3214 | 32.14 | exact-native |
| lead | 3 | 1,915 | 85,794 | 20,239 | 3,337 | 0.0964 | 9.64 | exact-native |
| developer | 20 | 3,012 | 773,514 | 127,327 | 9,168 | 0.4934 | 49.34 | exact-native |
| tester | 32 | 3,121 | 1,566,594 | 236,609 | 33,291 | 0.0622 | 6.22 | exact-native |
| orchestration | 331 | 65,003 | 75,154,570 | 1,426,857 | 174,542 | 20.4735 | 2047.35 | exact-native |
| **Total** | **395** | **75,424** | **77,956,892** | **1,875,015** | **232,239** | **21.4468** | **2144.68** | **exact-native** |

### Derivation

```text
autopilot-run-49233861290.md — 0 block(s) — identities: (none)
Squad Implementor.md — 4 block(s) — identities: fbdce482,ff2afd90,0f391ce5,2943491a
Squad Lead.md — 3 block(s) — identities: 16244aee,a53b21d1,e012c2dd
Squad Researcher.md — 3 block(s) — identities: c419452c,3fcbf71b,d4c41802
Squad Reviewer.md — 4 block(s) — identities: 7f84582b,1ebc7919,28475564,a1da4511
Squad Scribe.md — 15 block(s) — identities: e6a2e365,53316662,2a532887,a3fbf54c,3bd81863,e8471c5e,d0863580,e8da533d,5753ef62,10ec5743,4a48c68e,7c24c197,9d01533c,ad453cde,3f071dc6
Native usage snapshot — session: 7a0143e4-e711-4574-ab1a-f12294435109; records: 395; through: 2026-12-14T10:25:56.987Z; digest: F391EE7E4B79C715F94EB7B9484CBA915AC4B71C3D370B701DD4B4465D78B4C7
researcher         requests 9      input 2373       cached 376420     cache-write 63983      output 11901      nano-AIU 32135550000 = 32.14 credits / 0.3214 USD
lead               requests 3      input 1915       cached 85794      cache-write 20239      output 3337       nano-AIU 9637690000 = 9.64 credits / 0.0964 USD
developer          requests 20     input 3012       cached 773514     cache-write 127327     output 9168       nano-AIU 49337290000 = 49.34 credits / 0.4934 USD
tester             requests 32     input 3121       cached 1566594    cache-write 236609     output 33291      nano-AIU 6219966500 = 6.22 credits / 0.0622 USD
orchestration      requests 331    input 65003      cached 75154570   cache-write 1426857    output 174542     nano-AIU 2047348250000 = 2047.35 credits / 20.4735 USD
total nano-AIU 2144678746500 = 2144.68 credits / 21.4468 USD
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
| Deliverables produced | 4 | derived |
| Accepted by an independent review | 0 | derived |
| Rejected | 0 | derived |
| Unreviewed | 4 | derived |
| Dispatches (excluding Scribe) | 14 | derived |
| Rework dispatches | 5 | derived |
| First-pass yield | n/a | derived |
| Exact credits per accepted deliverable | n/a | measured |
| Rework share of exact credits | n/a | unavailable without per-history-run identity |
| Orchestration share of exact credits | 95.5% | measured |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (exact native actual)

| Scenario | Basis | AI Credits | USD |
| -------- | ----- | ----------: | --: |
| With HVE Squad through 2026-12-14T10:25:56.987Z | complete deduplicated native records; coordinator and descendants included | 2144.68 | 21.4468 |
| Without HVE Squad: same exact role-request token categories on `Claude Sonnet 5.5 (copilot)`, no coordinator or Scribe | calculated counterfactual from exact request tokens | 199.84 | 1.9984 |

HVE Squad is **19.4483 USD (973.2%) higher** than the same exact role traffic on `Claude Sonnet 5.5 (copilot)`.

> The HVE Squad row is exact as of the native session snapshot: 395 complete accounting records, cumulative digest `F391EE7E4B79C715F94EB7B9484CBA915AC4B71C3D370B701DD4B4465D78B4C7`. The without-Squad row is not an observed alternate run; it holds every exact role request's uncached input, cache read, cache write, and output counts constant, reprices them on one model, and excludes coordinator/Scribe overhead. It therefore measures routing savings on identical traffic and does not invent context growth, rework, or behavioral differences for a hypothetical manual run.
