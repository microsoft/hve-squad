---
bump: patch
type: Fixed
---

- **A pull request could push a hot file past its byte budget and still pass Tier 0.** The pull request ratchet added a file's every-mode allowance on top of the base's growth, counting it twice. It now ratchets against the combined limit, matching the push check, and `squad-state.instructions.md` drops a redundant sentence to get back within budget (`tests/tier0/HotFileBudget.Tests.ps1`, `squad-src/.github/instructions/squad/squad-state.instructions.md`).
