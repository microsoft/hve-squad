---
description: "HVE Squad build for Copilot Code (Microsoft 365 Copilot): channels, state writers, squad storage, build, test and limits"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# HVE Squad for Copilot Code

A third build target for HVE Squad, next to the GitHub Copilot plugin: a
skills-only Microsoft 365 plugin package that runs the squad in **Copilot Code**
(and Cowork). It is generated from the published GitHub Copilot plugin, so the
agent charters, rules and references stay single-sourced in `squad-src/` and the
package always carries the release of the plugin it was built from.

| Skill | Role |
|---|---|
| `hve-squad` | Squad Coordinator: Init, routing, dispatch as Copilot Code subagents, gates, state writers, storage sync, completion checks |
| `hve-squad-coach` | Advisory Squad Coach with Copilot Code handoffs |
| `hve-squad-doctor` | Read-only health check of host, package, state, ledger and storage |

## Channels and versions

The package follows the GitHub Copilot plugin's channels and is built from the
plugin a channel publishes, never from `main`:

| Channel | Built from | Package version | App ID | Zip |
|---|---|---|---|---|
| stable | `plugin` branch (highest `vX.Y.Z` tag) | `X.Y.Z`, the plugin's version | `bffd9e57-3acf-5b4f-af7e-176dc73474db` | `hve-squad-copilot-code-X.Y.Z.zip` |
| preview | `plugin-preview` branch (rolling `vX.Y.Z-pre` tag) | `X.Y.(Z×1000+N)` for plugin `X.Y.Z-pre.run.N` | `e892efaf-6ed4-5be9-934b-18246ca5d87e` | `hve-squad-copilot-code-preview-X.Y.Z-pre.run.N.zip` |

- The version and upstream ref come from the plugin's `plugin.json` and the
  "built from" line of its README. The build refuses `--version` and `--label`,
  and refuses a plugin version that does not fit the channel.
- A manifest version must be plain `X.Y.Z` and must rise with every upload, so
  the preview run number is folded into the patch: plugin 0.23.1-pre.run.32 is
  package 0.23.1032. Publishing only ever raises Z and N, so preview versions
  keep rising. The plugin's own version stays in the description and the build
  report.
- Each channel has its own fixed app ID (UUID v5 of
  `https://github.com/microsoft/hve-squad/copilot-code#<channel>`), so stable
  and preview never replace each other. Both ship the same skill names: install
  one channel at a time.

## How the port works

Copilot Code has subagents (`task`), a structured question tool, OneDrive and
SharePoint file tools, and bash with Node.js. It has no named custom agents, no
plugin hooks and no PowerShell, and a session cannot install PowerShell. The
build runs the upstream coordinator procedure (`coordinator-legacy.md` with
`coordinator-init.md`) and adds `references/code-host-adapter.md`, which maps
each host-specific instruction to Copilot Code:

- **Dispatch.** Roles run as `task` subagents with a fixed Dispatch Brief; each
  role reads its own charter from the bundle.
- **Deterministic state writers.** Upstream's PowerShell writers are ported to
  Node in `runtime/hve-squad.mjs`, with the same payload contracts, files,
  receipts and exit codes. Init and each turn's hand-off take well under a
  second instead of a Squad Scribe dispatch.

  | Upstream script | Node command |
  |---|---|
  | `Get-SquadInitContext.ps1` | `init-context` |
  | `Initialize-Squad.ps1 -Direct` | `init` |
  | `Write-SquadHandoff.ps1` (payload and single dispatch) | `handoff` |
  | `Write-SquadVerdict.ps1` | `verdict` |
  | `Measure-SquadLedger.ps1` (render, `-Write`, `-Check`) | `ledger` |
  | `Initialize-SquadConsumptionRates.ps1` | `rates` |

  What a writer refuses with exit 2 (memory, roster refresh, notifications,
  autonomous summaries, a cost ceiling, model routing, connectors, federation,
  an exact native-session ledger) still goes to the cold Scribe, verified with
  `snapshot` and `check`.
- **Hooks become checks.** `snapshot`/`check` prove append-only writes and the
  Step 7 completion checklist, `scan` applies the escalation triggers, and
  `precheck` replaces the host agent inventory.
- **Model attribution.** Copilot Code subagents do not apply an agent file's
  `model:` pin, so the hand-off writer records `unknown`/`unresolved` with
  tier-default estimates unless the host reports the model. This is the one
  intended difference from the upstream writers.

Package limits drive the layout: at most 20 skills per package and 20 companion
files per skill (5 MB each, 10 MB per skill). The 89 charters, the rules, the
cold references and the SKILL.md of each HVE Core skill the charters name are
grouped into bundle files with begin/end markers and a line-range index
(`references/package-index.json`).

## Where the squad lives

A Copilot Code workspace lasts one session, so Init asks where to keep the
squad's history (`skills/hve-squad/references/code-persistence.md`):

| Choice | Who can use the squad | Where |
|---|---|---|
| This session (download) | You, by uploading the archive again | `output/hve-squad-project-<slug>.zip`, refreshed after every turn |
| My OneDrive | You; share the folder to add people | `HVE Squad/<slug>/` in your OneDrive |
| A SharePoint site | Everyone with access to the library, so several teams can ask the same squad | `HVE Squad/<slug>/` in a library you pick |

- The squad travels as one deterministic archive (`store pack`) with
  `.copilot-tracking/hve-squad-store.json` inside it. The record holds the
  store's durable URLs and no credentials.
- A session downloads the archive first (`ReadFileContent`, which reports an
  eTag) and writes it back in place after each turn that wrote files
  (`UploadFileContent`). The host refuses that write when someone else pushed
  first, so nothing is overwritten silently.
- On that conflict `store merge` takes the remote squad and replays this
  session's writer payloads on top with fresh turn numbers, then checks the
  ledger. A deliverable both sides changed keeps the remote copy and saves the
  local one as `<name>.conflict-<time>.<ext>`. A session that also made a cold
  Scribe write gets `needs-decision`, and the user chooses.
- People who only ask the squad questions can open it with `--access read`:
  their turns are recorded in the session and never pushed.
- A new session asked to continue a squad finds it from the user's link, or by
  searching OneDrive and SharePoint for `hve-squad-project-*.zip`. It downloads
  what it finds and runs `store candidates`, which counts copies of one squad
  once (the copy at the squad's own address wins over session outputs and old
  downloads). It opens the squad when exactly one matches; otherwise it returns
  one question card listing each squad's turn, last update, last step and
  folder. It never picks between squads.
- Sharing the plugin does not share the squad. Access to the folder is granted
  in OneDrive or SharePoint.

## Layout

```text
copilot-code/
  build.config.json            channels, app IDs, and what goes into each skill; every upstream reference is copied, bundled or excluded
  icons/color.png, outline.png app icons rendered from the official mark in docs/assets (see Icons)
  icons/render-icons.mjs       re-renders them; needs sharp
  runtime/hve-squad.mjs        helper shipped in hve-squad and hve-squad-doctor (Node 22+, no dependencies): bundle reader, checks, writers, store
  skills/<skill>/...           authored SKILL.md files and the Copilot Code adapter
scripts/build-copilot-code-package.mjs
tests/copilot-code/
  build-copilot-code-package.test.mjs   generator and helper
  writers.test.mjs                      Node writers and the store, end to end
  writer-parity.test.mjs                Node writers against the PowerShell writers (needs pwsh 7.4+)
  icons.test.mjs                        app icons against the Microsoft 365 icon rules
  store-candidates.test.mjs             which squad a new session continues
.github/workflows/copilot-code.yml      builds and tests both channels for pull requests
```

## Build

```bash
# The published plugin for the channel (or a Build-SquadPlugin.ps1 output):
git clone --depth 1 --branch plugin https://github.com/microsoft/hve-squad ../plugin-build   # or plugin-preview
node scripts/build-copilot-code-package.mjs --plugin-dir ../plugin-build --out-dir dist/copilot-code
```

`--channel stable|preview` is inferred from the plugin version when omitted.
Output: the zip, the unzipped `stage/` folder and `build-report.json` (channel,
version, app ID, upstream ref, zip SHA-256). The build fails when an upstream
reference is not accounted for in `build.config.json`, when a limit is exceeded,
or when a SKILL.md breaks the Agent Skills frontmatter rules. Identical inputs
give byte-identical zips.

## Icons

The app icons use the official HVE Squad marks from the documentation site, so
the plugin looks the same as the project everywhere:

| Manifest icon | Source | Rendering |
| --- | --- | --- |
| `color.png`, 192 × 192 | `docs/assets/logo.svg`, the badge mark (drawn for light backgrounds) | Centred in the 120 px safe area of a full-bleed white square. Microsoft 365 rounds the corners and adds the border. |
| `outline.png`, 32 × 32 | `docs/assets/favicon.svg`, the flat micro mark | Recoloured white on transparent, as the manifest requires. |

`accentColor` is the brand blue `#2563EB`. When the marks change, re-render and
commit both PNGs; `tests/copilot-code/icons.test.mjs` checks them against the
[Microsoft 365 icon rules](https://learn.microsoft.com/microsoftteams/platform/concepts/design/design-teams-app-icon-store-appbar).

```bash
npm install --no-save sharp
node copilot-code/icons/render-icons.mjs
```

## Test

```bash
node --test tests/copilot-code/*.test.mjs                                     # unit tests
HVE_SQUAD_PLUGIN_DIR=../plugin-build node --test tests/copilot-code/*.test.mjs  # adds the full build, writers, store and, with pwsh, parity
```

The parity test runs the PowerShell writers from the plugin's
`skills/squad/scripts` and the Node writers on the same scenario, then compares
the two `.copilot-tracking` trees byte for byte with only timestamps and the
identities hashed from them masked; each side's ledger check also runs on the
other side's tree. Without pwsh it is skipped.
`HVE_SQUAD_PARITY_REFERENCE=node` runs its harness with Node on both sides.

## CI and release

- `.github/workflows/copilot-code.yml` runs for pull requests and pushes that
  touch these files. For each channel it checks out the published plugin
  branch, runs every test above (pwsh is preinstalled on `ubuntu-latest`, so
  parity runs), builds the package and uploads the zip as a run artifact, so a
  reviewer can install it before the change merges.
- `publish-plugin.yml` has a `copilot-code` job after `publish`. It checks out
  the source ref it published, builds from the branch it just pushed, runs the
  tests and attaches the zip to the GitHub release named after that ref. A
  source ref older than this build is skipped with a notice.

## Try it in Copilot Code

1. Remove any earlier upload of this plugin (**Customize > Plugins**). Earlier
   test builds used another app ID, so they would not be replaced.
2. Upload one zip, stable or preview: **Customize > Plugins > Upload plugin
   (Only you)**.
3. Start a **new** Copilot Code session so the host loads the skills.
4. Suggested first prompts:
   - `Run the HVE Squad doctor.`
   - `Coach me: which HVE Squad profile fits <your project>?`
   - `Start an HVE squad for demo-api with the default profile. Goal: research and plan <something small>.`
     Init asks for the profile, names, approval channel and where to keep the squad.
5. To continue in a later session, say `continue my squad demo-api`, or just
   ask for the next stage: when more than one squad could match, it asks which
   one. A link to the archive opens it directly. A squad kept with the session
   option is usually found too, because Copilot keeps output files in OneDrive;
   otherwise upload `hve-squad-project-<slug>.zip` first.

## Not in this build

Federation, Watch Mode and unattended runs, connectors and Squad Connection
Setup, model routing other than `off`, team learnings, the governance report,
Squad Studio, Foundry export, bundle export/import and repository memory. The twelve
external-cast agents are not shipped (as upstream). HVE Core skills are present
as SKILL.md only, without their own references and scripts, and pack skills that
upstream installs with `Install-SquadPackResources.ps1` are not installed.

## Validation notes

- The manifest targets schema v1.28 (the version Microsoft Learn documents for
  hand-authored Cowork plugins) and passes the bundled v1.28 schema. A
  `--manifest-version devPreview` build also exists for hosts that expect it.
- A prose security scan flags the phrase "ignore previous instructions" in the
  bundled `untrusted-content-boundary` skill; it is that skill's own example of a
  directive to refuse, not an instruction.
- For publishing beyond a personal upload, validate the zip with
  `wiqd plugin validate --mode deep` before submission.
