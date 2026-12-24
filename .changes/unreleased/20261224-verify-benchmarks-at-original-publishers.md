---
bump: patch
type: Fixed
---

- **Ranked and Economy routing had benchmark evidence only for implementation work, so research, planning, review, council and intake picks fell back to declared fit.** The benchmark sync now verifies Epoch-run evaluations against their native run records, `HLE` against Scale AI's leaderboard and `GDP.pdf` against Surge AI's, and records native scores instead of the rescaled Epoch Capabilities Index inputs. Research, planning, review, intake and bookkeeping now have comparable evidence panels; council still has only one complete model (`scripts/Sync-ModelBenchmarks.ps1`, `model-benchmarks.md`, `model-scoring.md`).
- **The daily model sync failed once GitHub retired `mai-code-1.1-flash`.** The affected routing and hand-off tests now use frozen fixtures, the sync no longer adds a row for a retired model, and a new check fails a sync that leaves a core assignment class with no complete model (`tests/tier1/ModelRouting.Tests.ps1`, `tests/tier0/WriteSquadHandoff.Tests.ps1`).
- **Every daily catalog sync proposed a change even when nothing moved upstream.** The retired-model sample in `model-catalog.md` came out in a random order. It now lists the newest retirements first and leaves out models that are still offered. The benchmark sync also ignores edits to unused Epoch columns (`scripts/Sync-ModelCatalog.ps1`, `scripts/Sync-ModelBenchmarks.ps1`).
- Refreshed the model catalog, rates and benchmarks: added `claude-opus-5.6`, `claude-sonnet-5.6` and `gemini-helium`; retired `kimi-k3` and `mai-code-1.1-flash`.
