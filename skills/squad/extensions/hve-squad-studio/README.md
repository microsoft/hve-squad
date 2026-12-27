<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# HVE Squad Studio

**HVE Squad Studio** (`hve-squad-studio`) is an opt-in visual canvas for **HVE Squad** with two modes. **Guided** (default) lets non-technical and first-time users build websites, plans, presentations, and documents through plain-language cards instead of chat commands. **Mission Control** gives engineers a live view of squad workflow, governance, implementation reviews, telemetry, and every native capability.

## Where It Runs & How to Install It

**HVE Squad Studio** runs as an interactive side-panel canvas in the **GitHub Copilot app** (and any Copilot host that renders SDK extension canvases).

- **Plugin installation (`hve-squad`) — ready automatically:**
  Add `microsoft/hve-squad#plugin` under **Customize → Plugins** in the GitHub Copilot app and install `hve-squad`, then start a new project session. `plugin.json` registers `skills/squad/extensions`, so **HVE Squad Studio** is available right away with no extra setup.
- **APM repository fallback (`apm install`) — one-time helper step:**
  Because APM deploys skill directories under `.agents/skills/squad/` rather than `.github/extensions/`, materialize the extension once into your repository (`.github/extensions/hve-squad-studio/`) or user profile (`~/.copilot/extensions/hve-squad-studio/`):

```powershell
pwsh -File .agents/skills/squad/scripts/Install-SquadStudioExtension.ps1 -Scope repository
```

  Use `-Scope user` to make **HVE Squad Studio** available across all repositories on your machine, then start a new session (or reload extensions).

## How to Start HVE Squad Studio

You **do not** need to select an agent first or run `init` in chat. In a project session inside the GitHub Copilot app, start **HVE Squad Studio** in either of two ways:

1. **Click in the UI:** Open the **Canvas** panel in the session header and choose **HVE Squad Studio**.
2. **Ask in plain language in chat:** Send `Open HVE Squad Studio` in the chat box (with or without an agent selected) and Copilot opens the **HVE Squad Studio** side panel for you.

## Step-by-Step Workflow

1. **Step 1 — Choose What to Build**
   - Pick a starter card (*Website or Landing Page*, *Project or Business Plan*, *Presentation Deck*, *Polished Document or Report*, or *Fix or Improve Existing Files*), or click **Not sure where to start?** for a 3-question guided helper.
   - Optionally drag-and-drop or upload existing notes or documents (`.docx`, `.pdf`, `.pptx`, `.xlsx`, `.md`, `.txt`, `.csv`, `.json`) to run HVE Squad's **Intake Gate** checkup automatically before building.
   - Review any auto-detected **Specialist Add-Ons** (`m365-copilot`, `power-platform`, `dotnet`, `azure-functions`, `aks`, `azure-cloud`, `ai-infra`, `cloud-native`, `azure-migrate`, `sovereign-cloud`, `foundry`, `fabric`, `aws`)—experimental preview helpers stay off by default unless you opt in—and toggle optional **Safety, Budget & Design Checkups** (councils).
   - Choose how HVE Squad works (*Do most of the work for me* vs. *Check with me step by step*), pace/budget (*Best quality*, *Save budget*, *Quick first draft*), and an optional USD spending limit.
   - Click **Start Building with HVE Squad**. Behind the scenes, **HVE Squad Studio** automatically selects `Squad Coordinator` if needed and pre-initializes a **single chosen squad** under `.copilot-tracking/squad/` (`layout: single`, auto-matched `profile`, `naming: skip`, `notify: { approvalChannel: "in-chat", enabled: false }`) via `Get-SquadInitContext.ps1` and `Initialize-Squad.ps1 -Direct`—no `init` questions interrupt you.
2. **Step 2 — Watch Progress & Decide**
   - Watch plain-English progress for your chosen squad, inspect **Document Checkup** (`## Intake Readiness Verdict`) and **Safety, Budget & Design Checkup** (`## Council Verdict`) cards, answer one-question decision cards with a single click (or click **Skip extra checkup** on optional checkups), and follow clear **Allow** cues when the host app asks for a security confirmation.
3. **Step 3 — Your Finished Work**
   - Open finished files directly in your editor, read plain-English summaries, or click one-button adjustments (*Change how it looks*, *Add a feature*, *Fix something*).

## Mission Control (engineering view)

Use the **Guided | Mission Control** switch in the header. The choice is stored in `preferences.json` (`workspaceMode`); Guided remains the default and the walkthrough always renders in Guided. Mission Control reads only workspace records and shows missing evidence as *not recorded* or *unavailable*, never as a pass.

| View | What it shows | Source |
|---|---|---|
| Workflow & Governance | Discovery → Outcome stage rail, Intake and Council cards (lens verdicts, risk, conditions, members not proposed), Cost Preflight, deliverables, federation members, Watch Mode roots | `.copilot-tracking/squad/{team.md,state.json,decisions.md,history/*.md}`, `federation.md`, `watch-audit/` |
| Implementation Review | Target, `baseSha` → `headSha`, verdict, **Fresh / Stale / Unknown**, coverage board, why-these-changes and plan traceability, severity-grouped findings with captured-diff anchors, private Seen/Bookmark marks, "Show N new findings" | `reviews/**/review-record.json`, legacy verdict Markdown, HVE Core `code-reviews/*/review-state.json` |
| Execution & Telemetry | Turn timeline (Coordinator → roles), models and model source, uncached/cache-read/cache-write/output tokens, exact vs. estimated basis, cost-ceiling progress, live subagent metadata, governance report preview | `consumption.md`, `consumption-sessions.json`, history, session events, `docs/squad-governance-report-*.html` |
| Capabilities | Every work, squad and lifecycle entry point, all 11 profiles and 13 packs, the roster, and HVE Core canvas openers | Closed catalog in `lib/native-actions.mjs` |

Keyboard: `n` jumps to the next item that needs you, `Esc` closes a drawer or dialog, arrow keys move between view tabs. Side panels collapse into drawers below 980 px; close one with **✕ Close**, by clicking outside it, or with `Esc`.

**Authority boundary.** Every request is shown in full before it is sent, is single-use, and goes to the owning agent. Studio never edits source, posts comments, approves, merges, answers a gate, or changes the session mode. Seen/Bookmark marks live in the Studio artifacts folder, never in the repository.

**Not in this release (Phase 2):** the review composer (Explain, Investigate, Dispute, Draft comment), Review & Send batching, and the Before/Changes/After component map.

### `review-record.json`

`Write-SquadHandoff.ps1` calls `scripts/Write-SquadStudioReviewRecord.ps1` after it records a `Squad Reviewer` result (interactive and Watch Mode). The record lands in `<squadRoot>/reviews/<runId>/<reviewId>/`, is local, and does not change hand-off output or the verdict.

- The verdict is copied from the single canonical `Verdict:` line, or left empty.
- Without a bound capture, findings come from the review's severity tables. Rows the review records as fixed, resolved or closed (status column or severity cell) stay listed under **Resolved or rejected** and don't count as open; hedged wording such as *partially resolved* stays open.
- A diff, coverage lanes and anchors are bound only when the review references exactly one HVE Core code-review capture (`.copilot-tracking/reviews/code-reviews/<date>/<id>/`). No replacement diff is captured after the review.
- An area is **Reviewed** only when every reviewer completed and covered every file in it (HVE Core's rule).
- The reader accepts only the closed `schemaVersion: 1` shape and verifies the capture's manifest digest before showing captured evidence.

## 100% Coexistence with Technical Chat Users

- **Completely opt-in:** Technical users in VS Code, Copilot CLI, and the GitHub Copilot app can continue using chat and slash commands without ever opening **HVE Squad Studio**.
- **Manual-only preference:** Toggle **Keep HVE Squad Studio manual-only (never auto-open)** inside **Settings** (`$COPILOT_HOME/extensions/hve-squad-studio/artifacts/preferences.json`).
- **Zero prompt-budget overhead:** All studio UI and logic live in the extension process, adding 0 bytes to HVE Squad's hot-file and agent prompt budgets.

