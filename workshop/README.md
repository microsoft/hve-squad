# HVE Squad hands-on workshop

An interactive, self-contained bilingual (**English / Français**) workshop guide for
[HVE Squad](https://microsoft.github.io/hve-squad/), always built for the latest stable
`microsoft/hve-squad` release. Participants work in one repository for a fictitious customer,
**Northwind Traders**, whose business case is split into three business areas, each owned by a
**delivery track**:

1. **Squad Coach** helps participants inspect the starter repository and re-imagine what is there
   before locking a plan, and participants pick their **model routing** (`off`, `ranked`,
   `economy`, `manual`) and **work depth** (`standard`, `quick`);
2. a **product** squad turns the business case into a BRD, a PRD, Minimum Viable Experiments and a
   backlog where every item carries a track tag and, once planned, a release tag. Each chosen track
   gets **numbered releases** (`r1`, `r2`…), each marked with a Git tag (`product/<track>-r<n>`), so
   the releases stay identifiable when the backlog is published to Azure DevOps, GitHub or Jira.
   At the start of this part participants choose what to build — all tracks, one track or selected
   tracks — and whether the product covers the whole case or only the business areas of those tracks;
3. optionally, the team aligns the repository with **Azure DevOps** using an explicitly selected
   Squad-led, ADO-led or Hybrid ownership model; BA-owned ADO remains a supported read-only path
   for the workshop rather than forcing business analysts into VS Code or Markdown;
4. the squad is promoted to a federation;
5. one team per chosen track builds from its own release, independently of the others, using the
   official technology packs:
   - **Azure** (BA-01) plans the migration of Order Desk to Azure with the `azure-cloud` pack, with
     HLD and LLD diagrams drawn with the Python `diagrams` library (0.25.1+) and Graphviz, using
     a temporary `pip` virtual environment and self-contained base64 SVG icons;
   - **.NET** (BA-02) upgrades Order Desk from .NET Framework 4.8 to .NET 10 with the `dotnet` pack;
   - **Power Platform** (BA-03) designs a delivery-claims solution with the `power-platform` pack;
6. participants bring every team together (`Squad Federation Coordinator`, plus optional
   `Squad Document` and `Squad Governance Report`), and can optionally extend a squad with their own
   custom agent or multi-agent orchestrator via **Squad Connector** (Contract 1.1, `add` or
   `replace`). A related zero-deploy enterprise lab uses **Squad Foundry Exporter** to inspect a
   shipped Azure worker's dedicated Microsoft Entra Agent Identity posture, least-privilege RBAC
   Bicep and Connector 1.1 bridge without provisioning or assigning anything.

A track the participant does not choose is hidden from the guide. Part numbers stay stable, so a
facilitator can split tracks across tables in a group session, and estimated durations adapt to the
chosen tracks, scope and work depth.

Published with the HVE Squad documentation at
<https://microsoft.github.io/hve-squad/workshop/>.

## Repository layout

| Path | Contents |
|---|---|
| `src/types.ts` | Shared types, URLs (`microsoft/hve-squad` & `microsoft.github.io/hve-squad`) and release helpers. |
| `src/content.ts`, `src/content.fr.ts` | Complete English and French workshop content: delivery tracks, lessons, copy-ready requests, review keys, prerequisites, troubleshooting and glossary links (`docs/` and `docs/fr/`). |
| `src/state.ts` | Browser progress, Session setup (language, client, routing, depth, tracks, scope, team names), dynamic time estimates, setup-chain locking and the pure request renderer. |
| `src/hve-squad-release.ts` | Generated: the latest stable `microsoft/hve-squad` release the guide targets. |
| `scripts/hve-squad-release.mjs` | Asks GitHub for the latest stable `microsoft/hve-squad` release and regenerates `src/hve-squad-release.ts`. Runs before `dev`, `build` and the starter; keeps the committed value when offline or with `HVE_SQUAD_RELEASE_OFFLINE=1`. CI sets `HVE_SQUAD_RELEASE_REQUIRED=1` so a failed lookup cannot publish a stale guide. |
| `src/starter.ts` | The one-button starter: writes the folder through the File System Access API, or falls back to a zip download. |
| `src/App.tsx`, `src/index.css` | The guide UI, using the HVE Squad documentation identity (tokens, gradient, Manrope / Source Sans 3 / JetBrains Mono). |
| `starter/` | The participant solution: knowledge-docs, the legacy Order Desk solution (28 MSTest v1 tests), database scripts and readiness scripts. |
| `scripts/build-starter.mjs` | Packages `starter/` into `public/starter/manifest.json` and `northwind-workshop.zip` (no dependencies), replacing `{{HVE_SQUAD_VERSION}}` and `{{HVE_SQUAD_MINOR}}` with the targeted release. Runs before `dev` and `build`. |
| `tests/workshop.test.mjs` | Content, bilingual parity, renderer, routing/depth, progress and starter integrity tests, including cross-checks that every identifier and file the guide cites exists in the starter. |
| `tests/readiness.test.mjs` | Runs the packaged readiness scripts with stubbed tools, covering the self-contained plugin, retired installations, version mismatches and failed or unreadable version checks. |

## Develop

From the `microsoft/hve-squad` repository root, with Node 24+:

```powershell
npm ci
npm run workshop:dev
npm run workshop:lint
npm run workshop:test
npm run workshop:build
```

## Add a delivery track

1. Add the business area (`BA-`) and its requirements to `starter/knowledge-docs/business-case.md`,
   its facts to `current-state.md`, and its tag and standards to `engineering-standards.md` (ES-30).
2. Add the track to `tracks` in `src/content.ts`, with a `SquadKey`, a `SetupId` and a lesson whose
   `track` names it. Its setup step must require only `promote`, so the track stays independent.
3. Add its agenda row and its suggested team name, add its id to the Part 08 status question's
   `requiresSetup`, and run `npm run workshop:test` from the repository root: the tests check
   every combination of tracks and scope.

Lesson and prompt text can adapt to the participant's choices with `{trackList}`, `{areaList}`,
`{teamList}`, `{releaseTags}`, `{releaseList}` and `[[condition:text]]` (see `src/content.ts`).

## Link terms to the HVE Squad docs

The guide never explains a squad term on its own: it links it to the section of the HVE Squad
documentation that does (`docs/concepts.html` and `docs/fr/concepts.html` in `microsoft/hve-squad`).

- `glossary` in `src/content.ts` and `src/content.fr.ts` maps a term id to its label, one-sentence meaning and docs URL. The anchors
  are heading ids on the docs pages: when you rename one there, change it here.
- In lesson, step, hint and FAQ text, write `[label](term:id)` to turn words into a link. Keep it out of
  anything a participant pastes: messages stay plain text, and a test fails if the markup leaks into one.
- Under every setup and work message the guide lists the terms it uses. The defaults come from the kind of
  message (`promptTermIds` in `src/state.ts`); set `terms` on a prompt to override them.
- A team setup step can carry `questions`: what the coordinator is likely to ask (profile, packs, names…) and
  what to answer in this workshop.

## HVE Squad version

The guide never hard-codes the HVE Squad version. The workspace build runs
`scripts/hve-squad-release.mjs`, which writes the latest stable release to
`src/hve-squad-release.ts` (set `GITHUB_TOKEN` or `GH_TOKEN` to avoid anonymous rate limits).
The install commands, prerequisites, links and the starter's readiness check all read it.
Commit the regenerated file when it changes. The root documentation workflow also refreshes on
every HVE Squad release, so the published guide follows new releases.

All three clients use the stable, self-contained plugin from `microsoft/hve-squad#plugin`
(`hve-squad@hve-squad` in the CLI). It bundles the HVE Core commit pinned by that release.
The guide includes switching instructions from pre-transfer `Peter-N91/hve-squad#plugin` installs
as well as migration from the retired `hve-squad-plugin` two-plugin marketplace; APM (`v1.0.0`)
remains only a repository-local VS Code fallback or an opt-in installer for optional external pack
skills/Alternates (`azure-cloud`, `dotnet`, `power-platform`). Both readiness scripts require the
exact targeted plugin version, flag legacy or mixed installations, and never report an unreadable
version as OK. App and VS Code installs must be checked within those clients (and verified with
`Squad Doctor`). Existing participants must download a fresh starter to get updated readiness
scripts.
The APM fallback requires a Squad release containing the dependency-alias fix. Older tagged
manifests are not repaired by upgrading the CLI alone; use the fixed preview until it ships.

## Change the starter

Edit files under `starter/`. Keep the identifiers (`BA-`, `BR-`, `NFR-`, `C-`, `SM-`, `CS-`, `ES-`, `OQ-`, `P-`)
stable: the guide's review keys and tests depend on them. The legacy solution must keep building
with Visual Studio MSBuild and its tests must pass with `vstest.console.exe`; the guide promises
28 tests. Run `npm run workshop:test` after any change.

## Publish

The root `Deploy Docs to GitHub Pages` workflow builds this workspace into `_site/workshop/` and
publishes it in the same artifact as the HVE Squad documentation. Workshop source changes trigger
that workflow; there is no independent workshop Pages deployment.

## Privacy

No analytics, no remote fonts, no server. Progress and Session setup stay in the participant's
browser. The starter is generated from this repository and contains only synthetic data.

## License

MIT. The imported workshop retains its original copyright and MIT license in `LICENSE`. The HVE
Squad logo is MIT licensed; the fonts are under the SIL Open Font License. See
`public/THIRD-PARTY-NOTICES.txt`.
