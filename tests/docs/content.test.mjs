// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { load } from "../../scripts/docs-dom.mjs";
import nunjucks from "nunjucks";
import { assembleContent, buildPages, embedConnectorTemplates, enhanceContent, headingIds, readLocales, pageOrder, readSource } from "../../scripts/docs-content.mjs";
import { resolveReleaseInfo } from "../../scripts/docs-release.mjs";
import { validateWorkshopInputs } from "../../scripts/docs-inputs.mjs";

test("workshop validation ignores installed dependencies but rejects source symlinks", () => {
  const temp = mkdtempSync(join(tmpdir(), "hve-doc-inputs-"));
  try {
    const workshop = join(temp, "workshop");
    const installed = join(temp, "installed");
    mkdirSync(join(workshop, "node_modules"), { recursive: true });
    mkdirSync(join(workshop, "src"), { recursive: true });
    mkdirSync(installed);
    const type = process.platform === "win32" ? "junction" : "dir";
    symlinkSync(installed, join(workshop, "node_modules", ".bin"), type);
    assert.doesNotThrow(() => validateWorkshopInputs(temp));
    symlinkSync(installed, join(workshop, "src", "linked"), type);
    assert.throws(() => validateWorkshopInputs(temp), /Symlinks must not be published/);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});

test("shared pages load Google Fonts without local binaries or a JavaScript font dependency", () => {
  const latest = {
    tag_name: "v1.0.0", draft: false, prerelease: false, published_at: "2024-01-01T00:00:00Z",
  };
  const release = resolveReleaseInfo({ latest, releases: [latest] }, []);
  const environment = new nunjucks.Environment(new nunjucks.FileSystemLoader(
    fileURLToPath(new URL("../../site/_includes/", import.meta.url))));
  environment.addFilter("jsonScript", value => JSON.stringify(value).replace(/</g, "\\u003c"));
  const template = readFileSync(new URL("../../site/pages.njk", import.meta.url), "utf8")
    .replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n/, "");
  for (const doc of buildPages(undefined, release).filter(page => page.slug === "index")) {
    const $ = load(environment.renderString(template, { doc }));
    const links = $('link[rel="stylesheet"]').toArray().map(element => $(element).attr("href"));
    const url = new URL(links.find(href => href.startsWith("https://fonts.googleapis.com/")));
    assert.equal(url.pathname, "/css2");
    assert.deepEqual(url.searchParams.getAll("family"), [
      "JetBrains Mono:wght@100..800",
      "Manrope:wght@200..800",
      "Source Sans 3:ital,wght@0,200..900;1,200..900",
    ]);
    assert.equal(url.searchParams.get("display"), "swap");
    assert.equal($('link[rel="preconnect"][href="https://fonts.gstatic.com"][crossorigin]').length, 1);
    assert.equal($('link[rel="preload"][as="font"], [href$=".woff2"], [src$=".woff2"]').length, 0);
    assert.equal($('script[src*="fonts.googleapis.com"], script[src*="fonts.gstatic.com"]').length, 0);
    assert.equal($('.site-footer a[href="https://policies.google.com/privacy"]').text(),
      doc.language === "fr" ? "Confidentialité Google" : "Google privacy");
    assert($("main").text().trim(), "Content must be delivered independently of fonts and JavaScript.");
  }
});

test("Google Fonts failure leaves system-font fallbacks and no hidden-content dependency", () => {
  const css = readFileSync(new URL("../../site/assets/site.css", import.meta.url), "utf8");
  assert.doesNotMatch(css, /@font-face|\.woff2\b/i);
  assert.match(css, /--sans:\s*"Source Sans 3",\s*"Segoe UI",\s*sans-serif;/);
  assert.match(css, /--display:\s*"Manrope",\s*"Segoe UI",\s*sans-serif;/);
  assert.match(css, /--mono:\s*"JetBrains Mono",\s*Consolas,\s*monospace;/);
  const template = readFileSync(new URL("../../site/pages.njk", import.meta.url), "utf8");
  assert.doesNotMatch(template + css, /fonts-loading|fonts-loaded|document\.fonts|visibility:\s*hidden/);
});

test("every declared language has the complete navigation and UI contract", () => {
  const locales = readLocales();
  assert(locales.en && locales.fr);
  for (const locale of Object.values(locales)) {
    assert.equal(Object.keys(locale.pages).length, pageOrder.length);
    for (const value of Object.values(locale.ui)) assert(value);
  }
});

test("the workshop is a same-site guide in every language", () => {
  const latest = {
    tag_name: "v1.0.0", draft: false, prerelease: false, published_at: "2024-01-01T00:00:00Z",
  };
  const release = resolveReleaseInfo({ latest, releases: [latest] }, []);
  for (const page of buildPages(undefined, release).filter(item => item.slug === "index")) {
    const workshop = page.nav.flatMap(group => group.pages).find(item => item.id === "workshop");
    assert(workshop);
    assert.equal(workshop.url, page.language === "fr" ? "../workshop/" : "workshop/");
    assert.equal(workshop.external, false);
  }
});

test("section anchors preserve existing IDs and disambiguate repeated headings", () => {
  const $ = load('<main><h2 id="kept">One</h2><h2>Déjà vu</h2><h2>Déjà vu</h2><h3 id="deja-vu">Nested</h3></main>');
  assert.deepEqual(headingIds($), ["kept", "deja-vu-2", "deja-vu-3", "deja-vu"]);
});

test("translated pages use their English section identity and preserve code", () => {
  const $ = load('<main><h1>Test</h1><h2>Préparation</h2><pre><code>const x = "&lt;value&gt;";\n</code></pre><table><thead><tr><th>Nom</th></tr></thead></table></main>');
  const ui = readLocales().fr.ui;
  const result = enhanceContent($, ["preparation"], ui, "../");
  assert.equal(result.toc[0].id, "preparation");
  assert.equal(result.toc[0].text, "Préparation");
  assert.equal($("pre code").text(), 'const x = "<value>";\n');
  assert.equal($(".copy-button").text(), "Copier");
  assert.equal($("th").attr("scope"), "col");
  assert.equal($(".table-scroll").attr("tabindex"), "0");
});

test("incomplete translations fail rather than silently dropping sections", () => {
  assert.throws(() => enhanceContent(load("<main><h2>Un</h2></main>"), ["one", "two"], readLocales().fr.ui, "../"), /preserve all section/);
});

test("connection troubleshooting examples use resolver-supported overrides in both languages", () => {
  for (const prefix of ["", "fr/"]) {
    const { $, raw } = readSource("troubleshooting", prefix);
    const text = $("main").text();
    assert(raw.includes("connection=&lt;bindingId&gt;"),
      `${prefix}troubleshooting: missing supported binding override`);
    assert(raw.includes("connection:&lt;role&gt;=&lt;bindingId&gt;"),
      `${prefix}troubleshooting: missing role-scoped override`);
    assert(!raw.includes("connection-binding=&lt;bindingId&gt;"),
      `${prefix}troubleshooting: legacy resolver syntax must not remain`);
    assert(text.includes("connection=<bindingId>"), `${prefix}troubleshooting: rendered override changed`);
  }
});

test("paired local learning and inert IQ guides disclose choices, denial and rollback", () => {
  const slugs = ["getting-started", "usage", "concepts", "contributing",
    "troubleshooting", "maintaining"];
  const root = readFileSync(new URL("../../README.md", import.meta.url), "utf8");
  const contributors = readFileSync(new URL("../../CONTRIBUTING.md", import.meta.url), "utf8");
  assert.match(root, /no deployment, Azure account, endpoint/i);
  assert.match(root, /\/squad-learn.*optional manual review/i);
  assert.match(contributors, /denied or unavailable selection[\s\S]*saved choice/i);
  assert.match(contributors, /pending Squad Learn foundation \(not yet a stable-install promise\)/);
  for (const path of [
    "../../docs/templates/shared-learnings.md",
    "../../docs/templates/tenant-squad-learnings/README.md",
  ]) {
    assert.match(readFileSync(new URL(path, import.meta.url), "utf8"), /\*\*Preview status:\*\*.*pending/s,
      `${path}: pending source template must disclose preview status`);
  }
  for (const prefix of ["", "fr/"]) {
    const sources = Object.fromEntries(slugs.map(slug =>
      [slug, readSource(slug, prefix).raw]));
    for (const slug of slugs) {
      assert.match(sources[slug], /data-release-change="squad-learn-offline-foundation"/,
        `${prefix}${slug}: local fragment marker missing`);
    }
    for (const slug of ["usage", "concepts", "troubleshooting", "maintaining"]) {
      assert.match(sources[slug], /data-release-change="squad-iq-optional-semantic-layer"/,
        `${prefix}${slug}: IQ fragment marker missing`);
    }
    const usage = sources.usage;
    for (const choice of ["local-only", "GitHub", "SharePoint", "managed tenant hosting"]) {
      const localized = choice === "managed tenant hosting" && prefix
        ? "hébergement tenant géré" : choice;
      assert(usage.includes(localized), `${prefix}usage: missing choice ${localized}`);
    }
    for (const status of ["binding-unverified", "selection-unchanged", "denied"]) {
      assert(usage.includes(status), `${prefix}usage: missing status ${status}`);
    }
    const $ = readSource("usage", prefix).$;
    assert.equal($("#squad-iq-availability").length, 1);
    assert.equal($("#squad-iq-availability + .table-wrap thead th[scope=col]").length, 3);
    assert.equal($("#squad-iq-availability + .table-wrap tbody th[scope=row]").length, 5);
    assert.match(sources.troubleshooting, /settings-invalid/);
    assert.match(sources.troubleshooting, /settings-unavailable/);
    assert.match(sources.maintaining, /New-SquadLearningIndex\.ps1/);
    assert.match(sources.maintaining, /azd up/);
    assert.match(sources.usage, /Ignore|Ignorer/);
  }
  for (const slug of slugs) {
    const english = readSource(slug, "").$("pre code").toArray()
      .map(node => readSource(slug, "").$(node).text());
    const french = readSource(slug, "fr/").$("pre code").toArray()
      .map(node => readSource(slug, "fr/").$(node).text());
    assert.deepEqual(french, english, `${slug}: French command examples must equal English bytes`);
  }
  const fragments = ["squad-learn-offline-foundation", "squad-iq-optional-semantic-layer"];
  for (const slug of fragments) {
    const body = readFileSync(new URL(`../../.changes/unreleased/${slug}.md`, import.meta.url), "utf8");
    assert.match(body, /^---\r?\nbump: minor\r?\ntype: Added\r?\n---\r?\n/);
    assert.match(body, /^-\s\*\*/m);
  }
  assert.match(readFileSync(new URL("../../.changes/unreleased/squad-iq-optional-semantic-layer.md", import.meta.url), "utf8"),
    /not live activation/i);
});

test("pending automatic learning claims carry paired fragment badges, not stable install promises", () => {
  const published = {
    latest: { tag_name: "v1.0.0", draft: false, prerelease: false, published_at: "2024-01-01T00:00:00Z" },
    releases: [{ tag_name: "v1.1.0-pre", draft: false, prerelease: true, published_at: "2024-02-01T00:00:00Z" }],
  };
  const fragments = ["squad-learn-offline-foundation", "squad-iq-optional-semantic-layer"].map(name => ({
    name: `${name}.md`,
    content: readFileSync(new URL(`../../.changes/unreleased/${name}.md`, import.meta.url), "utf8"),
  }));
  const pages = buildPages(undefined, resolveReleaseInfo(published, fragments));
  for (const prefix of ["", "fr/"]) {
    const page = slug => load(pages.find(item => item.outputPath === `${prefix}${slug}.html`).content);
    const usage = page("usage");
    const gettingStarted = page("getting-started");
    const concepts = page("concepts");
    const pending = 'squad-learn-offline-foundation';
    const requireBadge = (node, context) => {
      assert.equal(node.attr("data-release-change"), pending, `${prefix}${context}: wrong fragment`);
      assert.equal(node.children(".prerelease-badge").length, 1, `${prefix}${context}: missing badge`);
    };
    requireBadge(usage("#squad-learn-offline"), "learning heading");
    usage("#squad-learn-offline").nextAll("p").slice(0, 2).each((index, element) =>
      requireBadge(usage(element), `initial learning claim ${index + 1}`));
    requireBadge(gettingStarted('p[data-release-change="squad-learn-offline-foundation"]')
      .filter((_, node) => gettingStarted(node).text().includes(prefix ? "instructions d'installation stable" : "stable installation instructions")),
    "getting-started stable/pending distinction");
    const glossary = concepts('tr[data-release-change="squad-learn-offline-foundation"]')
      .filter((_, node) => concepts(node).text().includes("Squad Learn"));
    assert.equal(glossary.length, 1, `${prefix}glossary: missing pending entry`);
    assert.equal(glossary.find("td:first-child > .prerelease-badge").length, 1,
      `${prefix}glossary: missing pending badge`);
    requireBadge(concepts("#local-squad-learn"), "concept heading");
    const localRow = usage("#squad-iq-availability + .table-scroll tbody tr").first();
    assert.equal(localRow.attr("data-release-change"), pending,
      `${prefix}availability: local foundation must not inherit only the IQ marker`);
    assert.equal(localRow.find("th > .prerelease-badge").length, 1,
      `${prefix}availability: local foundation badge missing`);
    assert.equal(usage("#squad-iq-availability").children(".prerelease-badge").length, 1,
      `${prefix}IQ boundary should carry its own fragment badge`);
    assert.equal(gettingStarted(".installation-guide pre .prerelease-badge").length, 0,
      `${prefix}stable install command should not be badged as new learning`);
  }
});

test("four saved suggestions remain available without exposing script internals in the user journey", () => {
  const script = readFileSync(new URL("../../squad-src/.github/skills/squad/scripts/Set-SquadLearningStorage.ps1", import.meta.url), "utf8");
  const choices = ["local-only", "organization-github", "sharepoint-tenant", "managed-tenant"];
  for (const choice of choices) assert(script.includes(`'${choice}'`), `script does not accept ${choice}`);
  for (const prefix of ["", "fr/"]) {
    const $ = readSource("usage", prefix).$;
    assert.equal($("main pre code").filter((_, node) =>
      $(node).text().includes("Set-SquadLearningStorage.ps1")).length, 0,
    `${prefix}usage: a user should not need a path-dependent script invocation`);
    const text = $("#squad-learn-offline").nextAll("p").slice(0, 8).text();
    assert.match(text, /binding-unverified/);
    assert.match(text, /denied/);
    assert.match(text, /local-only/);
    assert.match(text, /approval|approbation/);
    assert.match(text, /suggestion/i);
  }
});

test("paired cold learning journey has equal named choices, cancellation, status and no live proof claim", () => {
  const slugs = ["getting-started", "usage", "concepts", "contributing",
    "troubleshooting", "maintaining"];
  const fragment = readFileSync(new URL("../../.changes/unreleased/squad-learning-connection-plane.md", import.meta.url), "utf8");
  assert.match(fragment, /^---\r?\nbump: minor\r?\ntype: Added\r?\n---\r?\n/);
  for (const prefix of ["", "fr/"]) {
    const sources = Object.fromEntries(slugs.map(slug =>
      [slug, readSource(slug, prefix).raw]));
    for (const slug of slugs) {
      assert.match(sources[slug], /data-release-change="squad-learning-connection-plane"/,
        `${prefix}${slug}: new fragment marker missing`);
    }
    const $ = readSource("usage", prefix).$;
    const choices = $("#learning-connection-plane ~ ul[data-release-change='squad-learning-connection-plane']").first()
      .find("li strong").toArray().map(node => $(node).text());
    assert.deepEqual(choices, prefix
      ? ["Garder privé", "Enregistrer dans ce projet", "Proposer à l'organisation", "Proposer publiquement à Global", "Ignorer"]
      : ["Keep private", "Save to this project", "Propose to organization", "Propose publicly to Global", "Ignore"]);
    assert.match(sources.usage, prefix ? /Annuler \/ Fermer/ : /Cancel \/ Dismiss/);
    assert.match(sources.usage, prefix ? /focus doit atteindre/ : /focus must reach/);
    assert.match(sources.usage, prefix ? /état doit être annoncé/ : /status must be/);
    assert.match(sources.usage, /unsupported-host/);
    assert.match(sources.usage, /configured-not-verified/);
    assert.match(sources.usage, prefix ? /stockage brut n'est pas IQ/ : /Raw storage alone is\s+not IQ/);
    assert.match(sources.usage, prefix ? /l'historique du projet reste séparé/ : /project history remains separate/i);
    assert.match(sources.maintaining, prefix ? /Désactivez\s+indépendamment/ : /Disable query,\s+proposal and feedback independently/);
    assert.match(sources.maintaining, prefix ? /Ne choisissez aucune\s+source de repli/ : /Do not select an alternate source/);
    assert.match(sources.maintaining, prefix ? /ne rejouez ni les\s+approbations/ : /replay pending approvals/);
  }
});

test("focusable IQ availability regions have localized subject-specific accessible names", () => {
  const published = {
    latest: { tag_name: "v1.0.0", draft: false, prerelease: false, published_at: "2024-01-01T00:00:00Z" },
    releases: [],
  };
  for (const prefix of ["", "fr/"]) {
    const outputPath = `${prefix}usage.html`;
    const $ = load(buildPages(undefined, resolveReleaseInfo(published, []))
      .find(page => page.outputPath === outputPath).content);
    const region = $("#squad-iq-availability + .table-scroll");
    assert.equal(region.length, 1);
    assert.equal(region.attr("role"), "region");
    assert.equal(region.attr("tabindex"), "0");
    const caption = region.find("table caption").text().trim();
    assert.match(caption, prefix ? /Disponibilité.*IQ/ : /IQ.*availability/);
    assert.equal(region.attr("aria-label"), caption);
    assert.notEqual(caption, prefix ? "Tableau défilant" : "Scrollable table");
  }
});

test("package and bilingual docs describe opt-in preview-before-confirm connection setup", () => {
  const apm = readFileSync(new URL("../../apm.yml", import.meta.url), "utf8");
  const readme = readFileSync(new URL("../../README.md", import.meta.url), "utf8");
  const packageJson = JSON.parse(readFileSync(new URL("../../package.json", import.meta.url), "utf8"));
  const pullRequestTemplate = readFileSync(
    new URL("../../.github/pull_request_template.md", import.meta.url), "utf8");
  assert.match(apm, /opt-in Squad Connection Setup agent for preview-before-confirm/i);
  assert.match(readme, /opt-in Squad Connection Setup agent previews external binding writes/i);
  assert.match(packageJson.description, /opt-in preview-before-confirm connection setup/i);
  assert.match(pullRequestTemplate,
    /Adding, removing, or regenerating `apm\.yml` dependency entries is valid/i);
  for (const prefix of ["", "fr/"]) {
    const docs = ["index", "getting-started", "concepts"]
      .map(slug => readSource(slug, prefix).raw).join("\n");
    assert.match(docs, /Squad Connection Setup/);
    assert.match(docs, /opt-in/i);
    assert.match(docs, prefix ? /aperçu/i : /preview/i);
    assert.match(docs, prefix ? /confirmation/i : /confirmation|confirm/i);
  }
});

test("linked card headings do not acquire nested anchors or clutter the contents", () => {
  const $ = load('<main><h2>Next steps</h2><a class="card" href="tools.html"><h3>Tools</h3><p>Reference.</p></a></main>');
  const result = enhanceContent($, ["next-steps", "tools"], readLocales().en.ui, "");
  assert.equal($("a.card a").length, 0);
  assert.equal($("a.card h3").attr("id"), "tools");
  assert.deepEqual(result.toc.map(item => item.id), ["next-steps"]);
});

test("labelled code and table containers are enhanced rather than nested", () => {
  const $ = load('<main><section id="setup"><h2>Setup</h2><div class="code-block"><div class="code-heading">Code example</div><pre><code>await RunAsync();</code></pre></div><div class="table-wrap"><table><tr><td>Value</td></tr></table></div></section></main>');
  const ids = headingIds($);
  enhanceContent($, ids, readLocales().en.ui, "");
  assert.equal($(".code-block").length, 1);
  assert.equal($(".code-heading .copy-button").length, 1);
  assert.equal($(".table-wrap.table-scroll").length, 1);
  assert.equal($("main > nav.toc").length, 0);
  assert.equal($("section").attr("id"), "setup");
  assert.notEqual($("h2").attr("id"), "setup");
});

test("the original external hero is included without discarding its headline or introduction", () => {
  const $ = load('<body><header class="hero"><h1>The Squad, installable.</h1><p>Original introduction.</p><div class="hero-logo"><img src="assets/logo.svg" alt="Three nodes"><span class="wordmark">old-wordmark</span></div></header><main><h2>Setup</h2><p>Instructions.</p></main></body>');
  assembleContent($);
  enhanceContent($, headingIds($), readLocales().en.ui, "../");
  assert.equal($("main h1").text(), "The Squad, installable.");
  assert.equal($("main [data-source-hero] p").text(), "Original introduction.");
  assert.equal($("main img").attr("src"), "../assets/logo.svg");
  assert.equal($("main img").attr("alt"), "Three nodes");
  assert.equal($("main .wordmark").text(), "HVE Squad");
  assert.equal($("main [data-source-body] p").text(), "Instructions.");
});

test("connector guides explain consumer seats, arbitrary additions, and squad-local outputs in both languages", () => {
  for (const prefix of ["", "fr/"]) {
    const { $, raw } = readSource("connector", prefix);
    const text = $("main").text();
    for (const contractTerm of ["research-org", "implementation-org", "developer-delivery-orchestrator",
      "dotnet-practices", "data-quality", "squadRoot", "history/Squad Connector.md", "external, unverified"]) {
      assert(text.includes(contractTerm), `${prefix}connector: missing ${contractTerm}`);
    }
    for (const example of ["CONSUMER-GUIDE.md", "consumer-team.1.1.md"]) {
      assert($(`a[href$="/docs/templates/connector-example/${example}"]`).length > 0);
    }
    assert(!raw.includes("/blob/main/templates/connector-example/"));
    assert(!raw.includes("OneDrive"));
    assert(text.includes("/squad mode=autopilot"));
    assert.equal($("main h2").first().attr("id"), "consumer-walkthrough");
    assert($('a[href="#copy-the-templates"]').length > 0);
  }
});

test("connector guides document both builders and safe end-to-end runs in both languages", () => {
  for (const prefix of ["", "fr/"]) {
    const { $, raw } = readSource("connector", prefix);
    const text = $("main").text();
    for (const term of [
      "Squad Connector Builder", "Squad External Agent Builder",
      "New-SquadConnector.ps1", "Test-SquadConnectorManifest.ps1",
      "New-SquadExternalEndpoint.ps1", "Run-<id>-Connector.ps1",
      "Invoke-ExampleEndpoint", "REPLACE_CONNECTOR_ID", "unchanged",
      "awaiting", "external, unverified",
    ]) {
      assert(text.includes(term), `${prefix}connector: missing builder runbook term ${term}`);
    }
    assert(raw.includes("/squad-connector-builder mode=interactive"));
    assert(raw.includes("/squad-connector-builder mode=template"));
    assert(raw.includes("/squad-external-agent-builder action=create kind=orchestrator"));
    assert(raw.includes("/squad-external-agent-builder action=adapt kind=agent"));
    assert.match(text, prefix ? /identique octet par octet/ : /byte-identical/);
    assert.match(text, prefix ? /ne demande d'identifiants secrets/ : /asks for credentials/);
  }
});

test("connector guides keep retry exhaustion aligned with the unreachable runtime status", () => {
  for (const prefix of ["", "fr/"]) {
    const { $ } = readSource("connector", prefix);
    const rowFor = label => $("tr").filter((_, row) => $(row).find("td code").first().text() === label).first().text().replace(/\s+/g, " ");
    for (const label of ["retryCapDefault", "retryCap"]) {
      const row = rowFor(label);
      assert(row.includes("unreachable"), `${prefix}connector: ${label} must terminate as unreachable`);
      assert(!row.includes("failed"), `${prefix}connector: ${label} must not terminate as failed`);
    }
    assert(rowFor("unreachable").includes("retryCap"), `${prefix}connector: unreachable status must name retryCap exhaustion`);
  }
});

test("connector guides preserve the collision snapshot across ordinary resume", () => {
  for (const prefix of ["", "fr/"]) {
    const { $ } = readSource("connector", prefix);
    const text = $("main").text();
    const failedRow = $("tr").filter((_, row) => $(row).find("td code").first().text() === "failed").first().text();
    for (const term of ["<taskId>.snapshot.json", "<taskId>.request.json", "*.snapshot.json"]) {
      assert(text.includes(term), `${prefix}connector: missing durable resume term ${term}`);
    }
    assert(text.includes("validate") || text.includes("valide"));
    assert(text.includes("never") || text.includes("jamais"));
    assert(failedRow.includes("snapshot") || failedRow.includes("photographie"),
      `${prefix}connector: failed status must cover invalid collision snapshots`);
  }
});

test("connector guides retain completed history across confirmed binding changes", () => {
  for (const prefix of ["", "fr/"]) {
    const { $ } = readSource("connector", prefix);
    const paragraph = $("main p").filter((_, element) => $(element).text().includes("Connector Binding Retirement")).text();
    assert(paragraph.includes("decisions.md"), `${prefix}connector: retirement must be Scribe-owned decision evidence`);
    assert(paragraph.includes("Attribution"), `${prefix}connector: completed attribution must survive a binding change`);
    assert.match(paragraph, prefix ? /n'autorise aucune nouvelle/ : /grants no new dispatch/);
    assert.match(paragraph, prefix ? /confirmation de l'opérateur/ : /operator confirmation/);
    for (const term of ["Measure-SquadLedger.ps1", "Resolve-SquadConnectorHistory.ps1"]) {
      assert(paragraph.includes(term), `${prefix}connector: production ledger must preserve retired attribution`);
    }
    assert.match(paragraph, prefix ? /entiers/ : /integers/);
    assert.match(paragraph, prefix ? /dupliquée/ : /duplicate/);
    assert.match(paragraph, prefix ? /distinctes/ : /Disjoint/);
  }
});

test("connector guides explain the thin scripted lifecycle and durable private replay state", () => {
  for (const prefix of ["", "fr/"]) {
    const { $ } = readSource("connector", prefix);
    const paragraph = $("main p").filter((_, element) => $(element).text().includes("Invoke-SquadConnectorDispatch.ps1")).text();
    for (const term of ["Resolve-SquadConnectorDispatch.ps1", "dropPath/.squad-connector/<taskId>.state.json",
      "JSON", "narrative", "Scribe"]) {
      assert(paragraph.includes(term), `${prefix}connector: missing lifecycle boundary ${term}`);
    }
    assert.match(paragraph, prefix ? /jamais le/ : /never raw external/);
    assert.match(paragraph, prefix ? /entre processus/ : /across processes/);
    assert(paragraph.includes("taskId"), `${prefix}connector: native resume must retain its task id`);
    assert.match(paragraph, prefix ? /agent natif/ : /native/);
    assert.match(paragraph, prefix ? /renommage/ : /renaming/);
    assert.match(paragraph, prefix ? /JSON de délégation exact/ : /exact dispatch JSON/);
    assert.match(paragraph, prefix ? /premier résultat/ : /first result/);
    assert(paragraph.includes("* "), `${prefix}connector: provenance must keep its literal bullet prefix`);
  }
});

test("the consumer companion teaches onboarding rather than developer smoke tests", () => {
  const guide = readFileSync(new URL("../../docs/templates/connector-example/CONSUMER-GUIDE.md", import.meta.url), "utf8");
  for (let step = 1; step <= 6; step++) assert.match(guide, new RegExp(`^## Step ${step}:`, "m"));
  for (const term of ["connectors/research-agent.json", "connectors/delivery-workflow.json",
    "Default Execution", "Org Delivery", "dotnet-assessor", "gcp-assessor", "copy buttons"]) {
    assert(guide.includes(term), `Missing consumer instruction: ${term}`);
  }
  assert.match(guide, /asks for missing decisions one at a time/);
  assert.match(guide, /implementation coordinator/);
  assert.match(guide, /<taskId>\.snapshot\.json/);
  assert.match(guide, /ignores and never edits `\*\.snapshot\.json`/);
  assert.match(guide, /`Connector Binding Retirement`/);
  assert.match(guide, /cannot\s+authorize a new dispatch or an unlisted entry/);
  assert(!guide.includes("Build-SquadPlugin.ps1"));
  assert(!guide.includes("configuration-only test"));
});

test("both published connector guides embed eight downloadable templates with copy controls and normalized line endings", () => {
  const expected = [
    "manifest.research-agent.1.1.json", "manifest.delivery-workflow.1.1.json", "manifest.capability-assessor.1.1.json",
    "agents/consumer-research.agent.md", "agents/consumer-implementation-orchestrator.agent.md",
    "agents/consumer-implementation.agent.md", "agents/consumer-validation.agent.md", "agents/consumer-capability-assessor.agent.md",
  ];
  for (const prefix of ["", "fr/"]) {
    const { $ } = readSource("connector", prefix);
    const blocks = $("[data-connector-template]");
    assert.deepEqual(blocks.toArray().map(element => $(element).attr("data-connector-template")), expected);
    const tree = $("pre code").first().text();
    assert(tree.includes("connectors\\"));
    assert(tree.includes("delivery-workflow.json"));
    assert(tree.includes(".connector-drops\\"));
    assert(tree.includes("HVE/Scribe-managed squad state"));
    const ids = headingIds($);
    enhanceContent($, ids, readLocales()[prefix ? "fr" : "en"].ui, prefix ? "../" : "");
    for (const element of blocks.toArray()) {
      const block = $(element);
      const filename = block.attr("data-connector-template");
      const source = readFileSync(new URL(`../../docs/templates/connector-example/${filename}`, import.meta.url), "utf8").replace(/\r\n?/g, "\n");
      assert.equal(block.find("pre code").text(), source, `Template content drift: ${filename}`);
      assert.equal(block.find("[data-copy-target]").length, 1);
      const button = block.find("[data-copy-target]");
      assert.equal(button.attr("data-copy-target"), block.find("pre").attr("id"));
      assert(button.attr("aria-label").includes(block.find(".code-heading").clone().children().remove().end().text().trim()));
      assert.equal(block.find("a[download]").length, 1);
      assert(block.find("a[download]").attr("href").includes(filename));
      if (filename.endsWith(".json")) {
        const manifest = JSON.parse(source);
        assert.equal(manifest.schemaVersion, "1.1");
        assert.equal(manifest.transport, "file");
        if (filename.includes("delivery-workflow")) {
          assert.equal(manifest.endpointKind, "orchestrator");
          assert.deepEqual(manifest.roles, ["developer"]);
        }
      }
    }
  }
});

test("connector guides document adapter patterns for remote agents and privately hosted prompts in both languages", () => {
  for (const prefix of ["", "fr/"]) {
    const { $ } = readSource("connector", prefix);
    assert.equal($("main h2#adapter-patterns").length, 1, `${prefix}connector: missing #adapter-patterns section`);
    const text = $("main").text();
    for (const term of [
      "Microsoft Foundry", "SQUAD_REMOTE_AGENT_URI", "SharePoint", "Microsoft Graph",
      "Resolve-SafeChildPath", "Write-AtomicNewFile", "Get-RequestDeadlineError",
    ]) {
      assert(text.includes(term), `${prefix}connector: missing adapter pattern term ${term}`);
    }
  }
});

test("connector template embedding rejects unsupported paths and missing code containers", () => {
  for (const filename of ["../package.json", "agents/../../package.json", "C:\\private.json", "README.md"]) {
    const $ = load(`<main><details data-connector-template="${filename}"><pre><code></code></pre></details></main>`);
    assert.throws(() => embedConnectorTemplates($), /Invalid connector template path/);
  }
  assert.throws(() => embedConnectorTemplates(load('<main><div data-connector-template="manifest.research-agent.1.1.json"></div></main>')),
    /exactly one code block/);
  assert.throws(() => embedConnectorTemplates(load('<main><div data-connector-template="missing-template.json"><pre><code></code></pre></div></main>')),
    /ENOENT/);
});

test("worker-identity guides document Foundry Entra Agent ID export, least-privilege RBAC, and local hygiene in both languages", () => {
  for (const prefix of ["", "fr/"]) {
    const { $, raw } = readSource("worker-identity", prefix);
    const text = $("main").text();
    for (const term of [
      "Squad Foundry Exporter",
      "Export-SquadFoundryAgent.ps1",
      "Register-SquadConnector.ps1",
      "foundry-azure-architect",
      "foundry-iac-author",
      "foundry-deployer",
      "backlog-executor",
      "entra-rbac.bicep",
      "foundry-agent.yaml",
      "https://ai.azure.com",
      "external, unverified",
    ]) {
      assert(text.includes(term), `${prefix}worker-identity: missing ${term}`);
    }
    assert(raw.includes("/squad-foundry-exporter role=azure-architect contact=platform@contoso.com"));
    assert.equal($("main h2").first().attr("id"), "why-per-worker-identity");
  }
});
