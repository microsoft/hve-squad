#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# preToolUse (matcher: bash|powershell) — Impactful-Action Gate backstop.
# Source: squad-autopilot.instructions.md (Impactful-Action Gate), squad-watch-mode.instructions.md
# (the absolute unattended variant).
#
# Decision is 'ask', not 'deny': the gate is documented as stop -> human approval -> proceed, and
# only 'ask' can complete that third step. Interactive CLI prompts the human; cloud agent and other
# non-interactive surfaces convert 'ask' to 'deny' automatically.
set -uo pipefail

input="$(cat)"
if command -v node >/dev/null 2>&1; then
  printf '%s' "$input" | node -e '
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const raw = fs.readFileSync(0, "utf8");
const impactfulPattern = /git\s+push|terraform\s+apply|az\s+[a-zA-Z-]+\s+(create|delete)|az\s+boards\s+work-item\s+(create|update|delete)|az\s+devops\s+configure|jira\s+issue\s+(create|edit|delete)|az\s+keyvault\s+secret|gh\s+pr\s+merge|kubectl\s+(apply|delete)|npm\s+publish|helm\s+(install|upgrade|uninstall)|rm\s+-rf|Remove-Item.*-Recurse.*-Force|DROP\s+TABLE|DROP\s+DATABASE/i;

function emit(decision, reason) {
  if (reason) {
    process.stdout.write(JSON.stringify({ permissionDecision: decision, permissionDecisionReason: reason }) + "\n");
  } else {
    process.stdout.write(JSON.stringify({ permissionDecision: decision }) + "\n");
  }
  process.exit(0);
}

function computeTargetFp(provider, serverId, target) {
  const effServer = (serverId && String(serverId).trim()) ? String(serverId).trim() : String(provider || "").toLowerCase();
  const canonTarget = {};
  if (target && typeof target === "object") {
    for (const k of Object.keys(target).sort()) {
      canonTarget[k] = String(target[k] ?? "");
    }
  }
  const json = JSON.stringify({ provider: String(provider || "").toLowerCase(), serverId: effServer, target: canonTarget });
  return "sha256:" + crypto.createHash("sha256").update(json, "utf8").digest("hex");
}

let payload = null;
try { payload = JSON.parse(raw); } catch {}
const cwd = (payload && payload.cwd) ? String(payload.cwd) : process.cwd();
let toolArgs = payload && (payload.toolArgs || payload.tool_input || payload.args);
if (typeof toolArgs === "string" && toolArgs.trim()) {
  try { toolArgs = JSON.parse(toolArgs); } catch {}
}
const cmdText = (toolArgs && typeof toolArgs === "object" && toolArgs.command) ? String(toolArgs.command) : raw;
const snapshot = (toolArgs && typeof toolArgs === "object" && toolArgs.connectionSnapshot) || (payload && payload.connectionSnapshot) || null;
const isImpactful = impactfulPattern.test(cmdText) || impactfulPattern.test(raw);

let provider = "", operation = "", purpose = "work";
let cmdOwner = "", cmdRepo = "", cmdOrg = "", cmdProject = "", cmdSiteUrl = "", cmdEndpointHost = "";

if (/\bgit\s+push\b/i.test(cmdText)) {
  provider = "github"; operation = "write"; purpose = "work";
  const m = cmdText.match(/github\.com[:/]([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)(?:\.git)?(?:[\s"'\'']|$)/i);
  if (m) { cmdOwner = m[1]; cmdRepo = m[2]; }
} else if (/\bgh\s+pr\s+(create|edit|comment|review|merge)\b/i.test(cmdText)) {
  const mSub = cmdText.match(/\bgh\s+pr\s+(create|edit|comment|review|merge)\b/i);
  const sub = mSub[1].toLowerCase();
  provider = "github";
  if (sub === "review" && /--approve\b/i.test(cmdText)) {
    operation = "approve"; purpose = "approval";
  } else if (sub === "merge") {
    const isApp = /\bpurpose\s*=\s*approval\b/i.test(cmdText);
    operation = isApp ? "approve" : "write";
    purpose = isApp ? "approval" : "work";
  } else {
    operation = "write"; purpose = "work";
  }
  const mRepo = cmdText.match(/(?:--repo|-R)\s+["'\'']?([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mRepo) { cmdOwner = mRepo[1]; cmdRepo = mRepo[2]; }
} else if (/\bgh\s+issue\s+(create|edit|comment|close)\b/i.test(cmdText)) {
  provider = "github";
  if (/\bpurpose\s*=\s*approval\b|\/approve\b|squad-approval-relay/i.test(cmdText)) {
    operation = "approve"; purpose = "approval";
  } else if (/\bpurpose\s*=\s*notify\b|Squad Watch Stop verdict/i.test(cmdText)) {
    operation = "notify"; purpose = "notify";
  } else {
    operation = "write"; purpose = "work";
  }
  const mRepo = cmdText.match(/(?:--repo|-R)\s+["'\'']?([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mRepo) { cmdOwner = mRepo[1]; cmdRepo = mRepo[2]; }
} else if (/\baz\s+(boards|repos|devops)\b/i.test(cmdText)) {
  provider = "azure-devops"; operation = "write"; purpose = "work";
  const mOrg = cmdText.match(/--org(?:anization)?\s+["'\'']?(?:https?:\/\/dev\.azure\.com\/)?([A-Za-z0-9._-]+?)\/?["'\'']?(?:\s|$)/i);
  if (mOrg) cmdOrg = mOrg[1];
  const mProj = cmdText.match(/(?:--project|-p)\s+["'\'']?([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mProj) cmdProject = mProj[1];
} else if (/\bjira\s+issue\s+(create|edit|delete|comment)\b/i.test(cmdText)) {
  provider = "jira"; operation = "write"; purpose = "work";
  const mProj = cmdText.match(/(?:--project|-p)\s+["'\'']?([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mProj) cmdProject = mProj[1];
  const mSite = cmdText.match(/(?:--server|--site|-s)\s+["'\'']?(https?:\/\/[^\s"'\'']+)["'\'']?/i);
  if (mSite) cmdSiteUrl = mSite[1];
} else if (/\b(Invoke-RestMethod|Invoke-WebRequest|curl)\b/i.test(cmdText) && /https?:\/\/([A-Za-z0-9.-]+)/i.test(cmdText) && /(webhook|hooks\.|notify|\bpurpose\s*=\s*notify\b)/i.test(cmdText)) {
  provider = "webhook"; operation = "notify"; purpose = "notify";
  const mHost = cmdText.match(/https?:\/\/([A-Za-z0-9.-]+)/i);
  if (mHost) cmdEndpointHost = mHost[1];
}

const mPurp = cmdText.match(/\bpurpose\s*=\s*(work|approval|notify)\b/i);
if (mPurp) {
  purpose = mPurp[1].toLowerCase();
  if (purpose === "notify") operation = "notify";
  else if (purpose === "approval") operation = "approve";
}

if (provider === "github" && (!cmdOwner || !cmdRepo)) {
  const configPath = path.join(cwd, ".git", "config");
  if (fs.existsSync(configPath)) {
    const remoteText = fs.readFileSync(configPath, "utf8");
    const remoteMatch = remoteText.match(/\[remote\s+"origin"\][^\[]*?url\s*=\s*(?:https?:\/\/|git@)github\.com[:/]([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)(?:\.git)?\s*(?:\r?\n|$)/is);
    if (remoteMatch) {
      cmdOwner = remoteMatch[1];
      cmdRepo = remoteMatch[2];
    }
  }
  if ((!cmdOwner || !cmdRepo) && process.env.GH_REPO && /^([^/]+)\/(.+)$/.test(process.env.GH_REPO)) {
    const ghRepo = process.env.GH_REPO.match(/^([^/]+)\/(.+)$/);
    cmdOwner = ghRepo[1];
    cmdRepo = ghRepo[2];
  }
}

let requestedBindingId = "";
const mBid = cmdText.match(/\b(?:binding|connectionBindingId)\s*=\s*([A-Za-z0-9][A-Za-z0-9._-]{0,127})\b/i);
if (mBid) requestedBindingId = mBid[1];
if (!requestedBindingId && snapshot && snapshot.bindingId) requestedBindingId = String(snapshot.bindingId);

let boundTargetSummary = "";
if (provider || requestedBindingId || snapshot) {
  const candidates = [];
  const mSr = cmdText.match(/Squad root:\s*([^\r\n]+)/i);
  if (mSr) {
    const sr = mSr[1].trim().replace(/^["'\'']|["'\'']$/g, "");
    const srFull = path.isAbsolute(sr) ? sr : path.join(cwd, sr);
    candidates.push(path.join(srFull, "connections.json"));
  }
  if (cwd) {
    candidates.push(path.join(cwd, ".copilot-tracking", "squad", "connections.json"));
    candidates.push(path.join(cwd, ".copilot-tracking", "squad", "workspace-connections.json"));
  }

  let resolvedBinding = null;
  for (const cPath of candidates) {
    if (!fs.existsSync(cPath)) continue;
    const rawConn = fs.readFileSync(cPath, "utf8");
    if (/(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,}|Basic\s+[A-Za-z0-9+/=]{16,})/i.test(rawConn)) {
      emit("deny", `Impactful-Action Gate (connection-secret-detected): active connections file \x27${cPath}\x27 contains an inline secret.`);
    }
    let connDoc = null;
    try { connDoc = JSON.parse(rawConn); } catch {}
    if (!connDoc || connDoc.schemaVersion !== "1.0" || !Array.isArray(connDoc.bindings)) {
      emit("deny", `Impactful-Action Gate (connection-schema-invalid): active connections file \x27${cPath}\x27 failed schema validation.`);
    }
    for (const b of connDoc.bindings) {
      if (!b || !b.bindingId || (b.authRef && !/^(env|secret|keyvault|var|mcp-auth|workload-identity):[A-Za-z0-9._/-]+$/.test(String(b.authRef)))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): active connections file \x27${cPath}\x27 contains an invalid binding or authRef.`);
      }
    }
    let list = connDoc.bindings.slice();
    if (requestedBindingId) {
      list = list.filter((b) => String(b.bindingId) === requestedBindingId);
    } else if (provider) {
      list = list.filter((b) => String(b.provider) === provider);
      if (list.length > 0 && (provider === "github" || provider === "webhook")) {
        const pf = list.filter((b) => b.target && (
          String(b.target.purpose || "") === purpose ||
          (provider === "github" && purpose === "notify" && String(b.target.purpose || "") === "work")
        ));
        if (pf.length > 0) list = pf;
      }
      if (list.length > 1 && connDoc.defaultBindings && connDoc.defaultBindings.providers && connDoc.defaultBindings.providers[provider]) {
        const defId = String(connDoc.defaultBindings.providers[provider]);
        const df = list.filter((b) => String(b.bindingId) === defId);
        if (df.length === 1) list = df;
      }
    }
    if (list.length > 1) {
      emit("deny", `Impactful-Action Gate (connection-binding-ambiguous): multiple bindings matched provider \x27${provider}\x27 in \x27${cPath}\x27.`);
    }
    if (list.length === 1) {
      resolvedBinding = list[0];
      break;
    }
  }

  if (!resolvedBinding && (requestedBindingId || snapshot)) {
    emit("deny", `Impactful-Action Gate (connection-binding-not-found): binding \x27${requestedBindingId}\x27 does not exist in active connections.json.`);
  }

  const activeObj = resolvedBinding;
  if (activeObj) {
    const bId = String(activeObj.bindingId || "");
    const bProvider = String(activeObj.provider || "");
    const bServerId = String(activeObj.serverId || "");
    const bStatus = String(activeObj.status || "active");
    if (bStatus === "pending-connection-binding-298" || bStatus === "target-specific-pending-298") {
      emit("deny", `Impactful-Action Gate (pending-connection-binding-298): binding \x27${bId}\x27 has non-active status \x27${bStatus}\x27.`);
    }
    if (bStatus !== "active") {
      emit("deny", `Impactful-Action Gate (connection-binding-disabled): binding \x27${bId}\x27 has status \x27${bStatus}\x27.`);
    }
    const bTarget = activeObj.target || {};
    const boundAuthRef = String(activeObj.authRef || "");
    const effectiveAuthRef = String(toolArgs && toolArgs.authRef ? toolArgs.authRef : (provider === "github" ? "env:GH_TOKEN" : ""));
    if (!effectiveAuthRef || effectiveAuthRef !== boundAuthRef) {
      emit("deny", `Impactful-Action Gate (connection-auth-reference-drift): command credential reference \x27${effectiveAuthRef}\x27 does not match binding \x27${bId}\x27 authRef \x27${boundAuthRef}\x27.`);
    }
    if (provider && bProvider && bProvider !== provider) {
      emit("deny", `Impactful-Action Gate (connection-target-verification-failed): binding \x27${bId}\x27 provider \x27${bProvider}\x27 does not match command provider \x27${provider}\x27.`);
    }
    if (provider === "github" || bProvider === "github") {
      const tOwner = String(bTarget.account || bTarget.owner || "");
      const tRepo = String(bTarget.repository || "");
      const tPurp = String(bTarget.purpose || "work");
      if (!cmdOwner || !cmdRepo ||
          tOwner.toLowerCase() !== cmdOwner.toLowerCase() ||
          tRepo.toLowerCase() !== cmdRepo.toLowerCase() ||
          (purpose &&
            tPurp.toLowerCase() !== purpose.toLowerCase() &&
            !(provider === "github" && purpose === "notify" && tPurp.toLowerCase() === "work"))) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): command target \x27${cmdOwner}/${cmdRepo}\x27 (${purpose}) does not match binding \x27${bId}\x27 target \x27${tOwner}/${tRepo}\x27 (${tPurp}).`);
      }
    } else if (provider === "azure-devops" || bProvider === "azure-devops") {
      const tOrg = String(bTarget.organization || "");
      const tProj = String(bTarget.project || "");
      if (!cmdOrg || !cmdProject ||
          tOrg.toLowerCase() !== cmdOrg.toLowerCase() ||
          tProj.toLowerCase() !== cmdProject.toLowerCase()) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): command target \x27${cmdOrg}/${cmdProject}\x27 does not match binding \x27${bId}\x27 target \x27${tOrg}/${tProj}\x27.`);
      }
    } else if (provider === "jira" || bProvider === "jira") {
      const tProjKey = String(bTarget.projectKey || "");
      const tSite = String(bTarget.siteUrl || "").replace(/\/+$/, "");
      if (!cmdProject || !cmdSiteUrl ||
          tProjKey.toLowerCase() !== cmdProject.toLowerCase() ||
          tSite.toLowerCase() !== cmdSiteUrl.replace(/\/+$/, "").toLowerCase()) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): command target \x27${cmdProject}\x27 does not match binding \x27${bId}\x27 target \x27${tProjKey}\x27.`);
      }
    } else if (provider === "webhook" || bProvider === "webhook") {
      const tHost = String(bTarget.endpointHost || "");
      const tPurp = String(bTarget.purpose || "notify");
      if (!cmdEndpointHost ||
          tHost.toLowerCase() !== cmdEndpointHost.toLowerCase() ||
          (purpose && tPurp.toLowerCase() !== purpose.toLowerCase())) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): webhook host \x27${cmdEndpointHost}\x27 (${purpose}) does not match binding \x27${bId}\x27 host \x27${tHost}\x27 (${tPurp}).`);
      }
    }
    const allowedOps = Array.isArray(activeObj.allowedOperations) ? activeObj.allowedOperations.map(String) : [];
    if (operation && allowedOps.length > 0 && !allowedOps.includes(operation)) {
      emit("deny", `Impactful-Action Gate (connection-binding-unauthorized-operation): binding \x27${bId}\x27 does not allow operation \x27${operation}\x27.`);
    }
    const computedFp = computeTargetFp(bProvider, bServerId, bTarget);
    if (snapshot) {
      const liveAuthDigest = "sha256:" + crypto.createHash("sha256").update(`authRef:${String(bProvider).toLowerCase()}:${String(activeObj.authRef || "")}`, "utf8").digest("hex");
      if (((snapshot.bindingId || snapshot.connectionBindingId) && String(snapshot.bindingId || snapshot.connectionBindingId) !== bId) ||
          (snapshot.targetFingerprint && String(snapshot.targetFingerprint) !== computedFp) ||
          (snapshot.authRefDigest && String(snapshot.authRefDigest) !== liveAuthDigest)) {
        emit("deny", `Impactful-Action Gate (connection-identity-drift): snapshot binding/fingerprint drifted from active binding \x27${bId}\x27.`);
      }
    }
    boundTargetSummary = ` [bindingId=${bId} targetFingerprint=${computedFp}]`;
  }
}

if (isImpactful) {
  emit("ask", "Impactful-Action Gate (squad-autopilot.instructions.md): this command matches a deploy, force-push/push, PR merge, schema migration, secret rotation, or destructive infrastructure/data operation. Confirm it is the action you intend, then approve to let it run. On a non-interactive surface this prompt is converted to a denial, which is the Watch Mode absolute variant — there, re-run the command yourself outside the session." + boundTargetSummary);
} else {
  emit("allow");
}
'
  exit 0
fi

pattern='git[[:space:]]+push|terraform[[:space:]]+apply|az[[:space:]]+[a-zA-Z-]+[[:space:]]+(create|delete)|az[[:space:]]+boards[[:space:]]+work-item[[:space:]]+(create|update|delete)|az[[:space:]]+devops[[:space:]]+configure|jira[[:space:]]+issue[[:space:]]+(create|edit|delete)|az[[:space:]]+keyvault[[:space:]]+secret|gh[[:space:]]+pr[[:space:]]+merge|kubectl[[:space:]]+(apply|delete)|npm[[:space:]]+publish|helm[[:space:]]+(install|upgrade|uninstall)|rm[[:space:]]+-rf|Remove-Item.*-Recurse.*-Force|DROP[[:space:]]+TABLE|DROP[[:space:]]+DATABASE'

if printf '%s' "$input" | grep -Eiq "$pattern"; then
  printf '%s\n' '{"permissionDecision":"ask","permissionDecisionReason":"Impactful-Action Gate (squad-autopilot.instructions.md): this command matches a deploy, force-push/push, PR merge, schema migration, secret rotation, or destructive infrastructure/data operation. Confirm it is the action you intend, then approve to let it run. On a non-interactive surface this prompt is converted to a denial, which is the Watch Mode absolute variant — there, re-run the command yourself outside the session."}'
else
  printf '%s\n' '{"permissionDecision":"allow"}'
fi
