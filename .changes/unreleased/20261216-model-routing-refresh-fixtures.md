---
bump: patch
type: Fixed
---

- **A live model catalog refresh could invalidate routing tests that intentionally cover retired models.** Pin the affected scenarios to the frozen routing catalog and complete the standalone benchmark fallback fixture with Fable 5.2 and Gemini 4 Carbon rows (`tests/tier1/ModelRouting.Tests.ps1`, `tests/tier1/fixtures/model-routing/model-catalog.md`).
