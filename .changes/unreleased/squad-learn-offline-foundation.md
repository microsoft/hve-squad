---
bump: minor
type: Added
---

- **Local Squad Learn no longer needs a manual command to notice useful outcomes.** Verified verdict, handoff and accepted-review signals can stage bounded sanitized candidates locally; approved rules are selected from a reviewed offline index without a service, account or storage setting. `/squad-learn` remains an optional manual review path, and the user-initiated storage action saves one optional preference without connecting or publishing (`squad-src/.github/skills/squad/scripts/Set-SquadLearningStorage.ps1`, `squad-src/.github/skills/squad/references/squad-learning-contract.md`).
