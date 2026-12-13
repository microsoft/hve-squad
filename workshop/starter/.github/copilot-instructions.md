# Northwind workshop project

This repository is the Northwind Traders workshop project.

- In the default Squad-led workshop, the source of truth is `knowledge-docs/`. Read
  `business-case.md`, `current-state.md` and `engineering-standards.md` before producing
  documents, designs, plans or code. If the participant selects the ADO-led path, the BA-owned
  Azure DevOps backlog is authoritative for work items; keep a deterministic read-only mirror in
  the repository and never regenerate or overwrite those tracker items from Markdown.
- Follow `knowledge-docs/engineering-standards.md` for writing style, traceability, file
  locations, track tags and releases, .NET structure, Azure and Power Platform conventions.
- Honor the source-of-truth ownership, sync and identity rules in ES-40 to ES-43.
- Cite source identifiers (`BR-`, `NFR-`, `C-`, `SM-`, `CS-`, `ES-`, `BA-`). Label anything else
  **ASSUMPTION:** and do not present it as a requirement.
- Each delivery track builds from its own numbered releases in `docs/product/releases/` and
  never waits for another track; record cross-track dependencies as **OPEN:** items. Keep the
  track and release tags on every item, in every tool the backlog is published to (ES-39).
- Do not deploy to Azure, change a Power Platform environment or write to Azure DevOps without
  an explicit human approval.
