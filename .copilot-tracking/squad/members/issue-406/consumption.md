---
description: "Squad consumption ledger: members, models, estimated tokens, cost, and AI credits"
---

# Squad Consumption Ledger (Run: autopilot-run-50748167316)

## Attribution

| Role | Member | Agent | Model | Model Source | Priced As | Tier |
| ---- | ------ | ----- | ----- | ------------ | --------- | ---- |
| researcher |  | Squad Researcher | unknown | unresolved | Claude Sonnet 4.6 | default |
| lead |  | Squad Lead | unknown | unresolved | Claude Sonnet 4.6 | default |
| developer |  | Squad Implementor | unknown | unresolved | Claude Sonnet 4.6 | default |
| tester |  | Squad Reviewer | unknown | unresolved | Claude Haiku 5.5 | fast |
| orchestration |  | Coordinator+Scribe | unknown | unresolved | Claude Sonnet 4.6 | default |

## Usage & Cost

| Role | Dispatches | In Tokens | Cached | Cache Wr | Out Tokens | Est. Cost (USD) | Est. Credits | Basis |
| ---- | ---------- | --------- | ------ | -------- | ---------- | ---------------- | ------------- | ----- |
| researcher | 1 | 8,000 | 32,000 | 11,000 | 15,000 | 0.1985 | 19.85 | tier-default |
| lead | 1 | 12,000 | 48,000 | 16,800 | 30,000 | 0.3156 | 31.56 | tier-default |
| developer | 2 | 33,000 | 132,000 | 46,200 | 78,000 | 0.8661 | 86.61 | tier-default |
| tester | 2 | 17,000 | 68,000 | 24,000 | 39,000 | 0.1156 | 11.56 | tier-default |
| orchestration | 7 | 168,000 | 672,000 | 252,000 | 35,000 | 2.5620 | 256.20 | tier-default |
| **Total** | **13** | **238,000** | **952,000** | **350,000** | **197,000** | **4.0578** | **405.78** | **tier-default** |

### Derivation

```text
autopilot-run-50748167316.md — 0 block(s) — identities: (none)
Squad Implementor.md — 2 block(s) — identities: (uncalibrated estimate)
Squad Lead.md — 1 block(s) — identities: (uncalibrated estimate)
Squad Researcher.md — 1 block(s) — identities: (uncalibrated estimate)
Squad Reviewer.md — 2 block(s) — identities: (uncalibrated estimate)
Squad Scribe.md — 7 block(s) — identities: (uncalibrated estimate)
```

> This run's dispatches were priced at the `tier-default` fallback rate (the conservative-high tier member) because no host-reported native usage snapshot was captured for this sub-squad's dispatches. `calibration_factor` remains `1.00` (`observations: 0`) per `consumption-rates.md`; every figure above is an uncalibrated estimator floor, not measured billed tokens. Replace with exact-native figures once a native usage snapshot is available for this run. 1 AI credit = 0.01 USD.
