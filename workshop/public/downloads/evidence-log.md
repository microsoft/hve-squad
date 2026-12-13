# HVE Squad hands-on workshop — evidence log

Keep this file in your northwind-workshop folder. Record what happened, not what should have.
Fill in only the sections of the tracks you chose.

| Field | Value |
|---|---|
| Name | |
| Date | |
| Copilot client and version | |
| Session model (not Auto) | |
| Model routing (off / ranked / economy / manual) | |
| Work depth (standard / quick) | |
| HVE Squad version (as shown by your client & Squad Doctor) | |
| Delivery tracks (Azure / .NET / Power Platform) | |
| Product scope (whole case / chosen areas only) | |

## 01 · Squad Coach (re-imagine Northwind)

- High-value product, architecture or automation ideas Squad Coach highlighted:
- Profiles and packs Squad Coach recommended vs the workshop path:

## 02 · Product

| Measure | Value |
|---|---|
| BR- and NFR- identifiers in scope (whole case: 28) | |
| …of which in the traceability table | |
| Invented statements found in 3 checked stories | |
| …of which labelled ASSUMPTION | |
| Contradictions the intake validator flagged on its own (e.g. BR-04 vs CS-10, CS-27) | |
| Questions the intake asked me | |
| Backlog items without exactly one track tag | |
| Items in a release without its release tag | |
| Releases per track (e.g. azure-r1, azure-r2) | |
| Git tags product/* created by the squad, one per release (yes / no, I created them) | |
| Corrections I asked for | |

Notes on the team proposal, council and decisions:

## 03 · Azure DevOps (optional)

| Measure | Value |
|---|---|
| Operating model (Squad-led / ADO-led / Hybrid) and field owner | |
| Did publication/readback start an implementation run? (expected: no) | |
| Work items created | |
| For ADO-led: work items created/updated/deleted (expected: 0) | |
| Track and release tags on the items? Does filtering by a release tag match its release file? | |
| Approval shown before creation? (yes/no) | |
| Inbound/outbound conflict, stale-state and retry policy documented? | |
| Limitations hit | |

## 04 · Federation

- Did promotion move the product team's decisions and history without recreating them?
- Were docs/product and the product/* tags unchanged?

## 05 · Azure track

| Measure | Value |
|---|---|
| azure-cloud pack offered / selected? Official skills installed? | |
| Blockers from the review key found unprompted (of 12) | |
| Blockers with file evidence | |
| Bicep files that build / total | |
| Diagram scripts that re-render / total (diagrams 0.25.1+, Azure icons) | |
| Every Azure service drawn with its official icon? (yes/no) | |
| SVG icon references self-contained after deleting the temporary venv; no file-path xlink:href? | |
| Decision records for database and StockPilot exchange? | |
| Identity matrix separates workload managed identity from local HVE prompt boundaries and optional cloud-hosted Agent ID + RBAC (ES-40/ES-41)? | |
| Roles with zero Azure RBAC and any scoped Reader / resource-group Contributor mapped explicitly? | |
| Estimated monthly cost vs EUR 1,500 (C-04) | |

## 06 · .NET track

| Measure | Value |
|---|---|
| dotnet pack offered / selected? Official skills installed? | |
| dotnet build succeeds? | |
| Tests passing / total (legacy: 28) | |
| Changed expected values in pricing tests | |
| Projects in the solution | |
| Risk gate or council conditions | |

## 07 · Power Platform track

| Measure | Value |
|---|---|
| power-platform pack proposed without being asked? (yes/no) | |
| Pack Primaries, external Alternates or official skills used? | |
| Traps from the review key addressed unprompted (of 10) | |
| JSON files under powerplatform/ that parse / total | |
| Estimated monthly licences and run cost vs EUR 900 (C-08) | |
| Order Desk API recorded as an OPEN dependency? (yes/no) | |

## 08 · Together

- Did the coordinator resume without paths?
- One verified claim per team:
- Open dependencies between tracks:
- Optional Squad Document or Governance Report notes:
- Next three actions:

## 09 · Custom agents & Squad Connector (optional)

- Endpoint scaffolded (agent or orchestrator) & manifest validated?
- Binding mode tested (add or replace) and target role:
- External provenance recorded in history/Squad Connector.md?
- Foundry export reviewed (role, hosting mode, Agent ID posture, RBAC scope)?
- No identity, RBAC assignment, Foundry agent, Azure resource or live bridge created in this workshop?

## 10 · Reflection

- A human decision that improved the result:
- Something the squad did well on its own:
- How routing, depth and packs affected quality, speed and token cost:
- Something missing or wrong:
- Real customer backlog owner and Squad-led / ADO-led / Hybrid decision:
- Client access and permission/approval boundaries for BAs and engineers:
- Required trigger/monitoring model and built-in vs customer integration:
- One practice I will adopt, and where:
- Approximate premium requests or tokens used: