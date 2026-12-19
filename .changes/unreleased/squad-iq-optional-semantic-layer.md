---
bump: minor
type: Added
---

- **Optional IQ advisory has a bounded, default-off local/fake contract, not live activation.** The inert query, proposal and feedback ports test independent consent, fail-local fallback, exact human proposal approval and outcome-only feedback; they do not register a host, connect to a provider, publish a corpus or make IQ necessary for ordinary local operation (`services/squad-iq/README.md`, `squad-src/.github/skills/squad/references/squad-learning-contract.md`). Real host/provider admission and release remain separate gates.
