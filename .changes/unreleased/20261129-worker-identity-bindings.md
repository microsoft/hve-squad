---
bump: minor
type: Added
---

- **Squads could not associate protected worker roles with distinct Microsoft Entra Agent IDs.** Add opt-in `off`, `advisory`, and `strict` worker identity bindings, fail-closed dispatch and connector checks, member-local federation isolation, secret-free identity provenance, and bilingual guidance for Entra, Azure RBAC, and host/broker integration (`squad-src/.github/skills/squad/references/worker-identity-contract.md`, `squad-src/.github/skills/squad/scripts/Resolve-SquadIdentityBinding.ps1`, `docs/worker-identity.html`).
