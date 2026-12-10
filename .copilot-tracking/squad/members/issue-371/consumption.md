---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: autopilot-run-48486893654)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | Claude Sonnet 5.5 (copilot) | host-reported | native credits | default |
| lead |  | Squad Lead | Claude Sonnet 5.5 (copilot) | host-reported | native credits | default |
| developer |  | Squad Implementor | Claude Sonnet 5.5 (copilot) | host-reported | native credits | default |
| tester |  | Squad Reviewer | Claude Haiku 5.5 (copilot) | host-reported | native credits | fast |
| orchestration |  | Coordinator+Scribe | Claude Haiku 5.5 (copilot), claude-sonnet-5 | host-reported | native credits | mixed |

## Usage & Cost

| Role | Requests | In Tokens | Cached | Cache Wr | Out Tokens | Exact Cost (USD) | Exact Credits | Basis |
| ---- | -------- | --------- | ------ | -------- | ---------- | ---------------- | ------------- | ----- |
| researcher | 19 | 4,090 | 999,545 | 85,265 | 21,786 | 0.5392 | 53.92 | exact-native |
| lead | 3 | 3,154 | 82,827 | 18,767 | 3,928 | 0.1008 | 10.08 | exact-native |
| developer | 12 | 4,603 | 580,828 | 43,881 | 8,239 | 0.2594 | 25.94 | exact-native |
| tester | 16 | 3,323 | 898,639 | 83,701 | 20,111 | 0.0298 | 2.98 | exact-native |
| orchestration | 177 | 77,743 | 33,978,462 | 338,612 | 89,055 | 8.4534 | 845.34 | exact-native |
| **Total** | **227** | **92,913** | **36,540,301** | **570,226** | **143,119** | **9.3825** | **938.25** | **exact-native** |

### Derivation

```text
autopilot-run-48486893654.md — 0 block(s) — identities: (none)
Squad Implementor.md — 1 block(s) — identities: 4e11e3b0
Squad Lead.md — 1 block(s) — identities: 8d7a2ce9
Squad Researcher.md — 1 block(s) — identities: fa49d903
Squad Reviewer.md — 1 block(s) — identities: 66a9cd6a
Squad Scribe.md — 7 block(s) — identities: fb979174,09bf4b60,33afc6a1,fb09fdc6,f07857eb,98a799e9,11b61d04
Native usage snapshot — session: fd17e8a6-0959-4409-8071-2adf362301fa; records: 227; through: 2026-12-10T06:49:02.949Z; digest: B911A065B4E4E5C84040A512AE64965C4EF55EA1B3E6C1817A531AF116AE2056
researcher         requests 19     input 4090       cached 999545     cache-write 85265      output 21786      nano-AIU 53915700000 = 53.92 credits / 0.5392 USD
lead               requests 3      input 3154       cached 82827      cache-write 18767      output 3928       nano-AIU 10078820000 = 10.08 credits / 0.1008 USD
developer          requests 12     input 4603       cached 580828     cache-write 43881      output 8239       nano-AIU 25938130000 = 25.94 credits / 0.2594 USD
tester             requests 16     input 3323       cached 898639     cache-write 83701      output 20111      nano-AIU 2983681500 = 2.98 credits / 0.0298 USD
orchestration      requests 177    input 77743      cached 33978462   cache-write 338612     output 89055      nano-AIU 845337916500 = 845.34 credits / 8.4534 USD
total nano-AIU 938254248000 = 938.25 credits / 9.3825 USD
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
| Dispatches (excluding Scribe) | 4 | derived |
| Rework dispatches | 0 | derived |
| First-pass yield | n/a | derived |
| Exact credits per accepted deliverable | n/a | measured |
| Rework share of exact credits | n/a | unavailable without per-history-run identity |
| Orchestration share of exact credits | 90.1% | measured |

Value is counted only for deliverables an independent review-class verdict accepted; a produced but unaccepted deliverable adds cost and no value. A review that names deliverables covers only those it names. Rework counts a repeat of the same agent and deliverable path only: a fix by a different agent, to a different file, or with no deliverable path is not counted, so the rework figures are a floor. Compare runs only for like work, using medians of several runs. Source: FinOps Foundation unit-economics KPIs (cost per unit of value, error and retry waste).

## Cost Comparison (exact native actual)

| Scenario | Basis | AI Credits | USD |
| -------- | ----- | ----------: | --: |
| With HVE Squad through 2026-12-10T06:49:02.949Z | complete deduplicated native records; coordinator and descendants included | 938.25 | 9.3825 |
| Without HVE Squad: same exact role-request token categories on `Claude Sonnet 5.5 (copilot)`, no coordinator or Scribe | calculated counterfactual from exact request tokens | 140.62 | 1.4062 |

HVE Squad is **7.9763 USD (567.2%) higher** than the same exact role traffic on `Claude Sonnet 5.5 (copilot)`.

> The HVE Squad row is exact as of the native session snapshot: 227 complete accounting records, cumulative digest `B911A065B4E4E5C84040A512AE64965C4EF55EA1B3E6C1817A531AF116AE2056`. The without-Squad row is not an observed alternate run; it holds every exact role request's uncached input, cache read, cache write, and output counts constant, reprices them on one model, and excludes coordinator/Scribe overhead. It therefore measures routing savings on identical traffic and does not invent context growth, rework, or behavioral differences for a hypothetical manual run.
