---
bump: minor
type: Added
---

- **Enterprise teams needed per-worker Microsoft Entra Agent Identities and least-privilege Azure RBAC without installing a local credential broker or modifying the Squad Coordinator.** A new standalone `Squad Foundry Exporter` agent (`squad-src/.github/agents/squad/squad-foundry-exporter.agent.md`, `/squad-foundry-exporter`) and deterministic `Export-SquadFoundryAgent.ps1` script (`squad-src/.github/skills/squad/scripts/Export-SquadFoundryAgent.ps1`) lift any shipped Squad work role into a self-contained Microsoft Foundry bundle—compiling Squad instructions with inlined responsible-use rules, generating a least-privilege Entra Agent ID RBAC Bicep template, validating a Connector Contract 1.1 manifest for `mode: replace` registration, and documenting the end-to-end architecture in `docs/worker-identity.html`.
