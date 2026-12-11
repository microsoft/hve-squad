# Northwind Traders — HVE Squad hands-on workshop project

This folder is **your** workshop project. You will open it in GitHub Copilot (we recommend the
CLI; the App and VS Code also work) and work with HVE Squad on it. The companion guide is at
<https://microsoft.github.io/hve-squad/workshop/>.

Northwind Traders is a fictitious B2B food distributor. Everything in this folder is
synthetic and safe to share.

## What is inside

| Path | What it is | Used in |
|---|---|---|
| `knowledge-docs/business-case.md` | The customer's business case: problems, requirements (`BR-`), non-functional requirements (`NFR-`), constraints (`C-`), success measures (`SM-`) and the business areas (`BA-`) each delivery track owns. | All parts |
| `knowledge-docs/current-state.md` | How Order Desk runs today and how delivery claims are handled: servers, integrations, known technical facts (`CS-`). | Product and every track |
| `knowledge-docs/engineering-standards.md` | How this team writes documents, tags and releases the backlog, structures code and builds on Azure and Power Platform (`ES-`). | All parts |
| `src/Northwind.OrderDesk.sln` | Order Desk, the legacy ASP.NET MVC 5 application on .NET Framework 4.8 (Core, Web, Tests). | Azure and .NET tracks |
| `database/` | SQL Server schema, sample data and the nightly StockPilot exchange procedures. | Azure track |
| `tools/ready.ps1`, `tools/ready.sh` | Checks your machine and prepares Git for this folder. | Part 00 |

Folders such as `docs/`, `infra/`, `powerplatform/` and `.copilot-tracking/` do not exist yet.
The squads create them during the workshop.

## Delivery tracks

In the guide you choose what to build: all tracks, one track or a selection of **Azure**
(business area BA-01), **.NET** (BA-02) and **Power Platform** (BA-03). The product team tags
every backlog item with its track and, once planned, its release, and writes numbered releases
for each chosen track (`docs/product/releases/<track>-r<n>.md`, Git tag `product/<track>-r<n>`).
Each track's team builds from its own releases and never waits for another track.

## First steps

1. Read the HVE Squad core ideas (about 10 minutes):
   <https://microsoft.github.io/hve-squad/concepts.html> (French:
   <https://microsoft.github.io/hve-squad/fr/concepts.html>). The squad uses a few words from its
   first message (init, promote, team, federation, profile, pack, autopilot), and the guide links
   each one back to that page.
2. Open a terminal **in this folder**.
3. Run the readiness check:
   - Windows: `powershell -ExecutionPolicy Bypass -File tools\ready.ps1`
   - macOS or Linux: `bash tools/ready.sh`
4. Fix anything marked **MISSING**, **LEGACY**, **WRONG VERSION**, **UNVERIFIED** or **CHECK FAILED**
   that the guide says you need for the parts you will do. The CLI check expects the single
   `hve-squad@hve-squad` plugin at **v{{HVE_SQUAD_VERSION}}** from
   `microsoft/hve-squad#plugin`, with HVE Core bundled. If you previously installed from
   `Peter-N91/hve-squad#plugin` or the retired two-plugin `hve-squad-plugin` marketplace, remove
   that old marketplace entry first so updates come from `microsoft/hve-squad#plugin` (see Part 00,
   step 3 of the guide). App and VS Code plugin versions must be checked inside their own client;
   the CLI cannot verify them. APM (`v0.29.0`) is only needed for the repository-local fallback or
   when you consent to installing optional external skills/Alternates from the `azure-cloud`,
   `dotnet` or `power-platform` packs; bundled local agents do not need it.
5. Open this folder in your Copilot client and continue with Part 01 of the guide. The default
   workshop is Squad-led. If your business analysts own Azure DevOps, Part 03 shows the ADO-led
   read-only mirror and Hybrid contract instead of treating Markdown as a competing backlog source.

If you saved this folder for an older workshop, download a fresh starter from the guide to get
the current readiness scripts. Updating the plugin does not update a previously downloaded script.

## Ground rules

- Nothing in this workshop deploys to Azure, changes a Power Platform environment or changes a
  real Azure DevOps project unless you explicitly approve it.
- The legacy solution builds and tests only on Windows with Visual Studio installed. That is
  one of the problems the .NET modernization team solves. You do not need Visual Studio.
