#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# postToolUse (matcher: bash|powershell) — notification-send audit backstop.
# Source: squad-notifications.instructions.md. Log-only: postToolUse runs after the call
# already completed, so this can never block. Real enforcement is the approval watcher.
set -uo pipefail

input="$(cat)"
if command -v node >/dev/null 2>&1; then
  printf '%s' "$input" | node -e '
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const raw = fs.readFileSync(0, "utf8");
const pattern = /gh\s+issue|gh\s+pr\s+(comment|review)|az\s+boards|az\s+devops|jira\s+issue|Invoke-RestMethod|Invoke-WebRequest|curl\s+.*(webhook|hooks\.)/i;
if (!pattern.test(raw)) {
  process.stdout.write("{}\n");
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
const isSquadManaged = (() => {
  if (!payload || typeof payload !== "object") return false;
  if (Object.prototype.hasOwnProperty.call(payload, "squadManaged") || Object.prototype.hasOwnProperty.call(payload, "squad_managed")) {
    return Boolean(payload.squadManaged ?? payload.squad_managed);
  }
  let agent = "";
  for (const key of ["agent_type", "agentType", "subagent_type", "subagentType", "agent_name", "agentName"]) {
    if (typeof payload[key] === "string" && payload[key].trim()) { agent = payload[key].trim(); break; }
  }
  return /^hve-squad:/i.test(agent) ||
    /^squad(?:$|[-_: ].*)/i.test(agent) ||
    /^(?:ADO|GitHub|Jira) Backlog Executor$/i.test(agent) ||
    Boolean(String(payload.squadRoot || payload.squad_root || "").trim()) ||
    Boolean(payload.connectionSnapshot && typeof payload.connectionSnapshot === "object") ||
    Boolean(String(payload.connectionBindingId || payload.connection_binding_id || payload.bindingId || "").trim()) ||
    Boolean(process.env.HVE_SQUAD_SESSION_ID || process.env.HVE_SQUAD_CONNECTION_BINDING);
})();
if (!isSquadManaged) {
  process.stdout.write("{}\n");
  process.exit(0);
}
const cwd = (payload && payload.cwd) ? String(payload.cwd) : process.cwd();
let toolArgs = payload && (payload.toolArgs || payload.tool_input || payload.args);
if (typeof toolArgs === "string" && toolArgs.trim()) {
  try { toolArgs = JSON.parse(toolArgs); } catch {}
}
const cmdText = (toolArgs && typeof toolArgs === "object" && toolArgs.command) ? String(toolArgs.command) : raw;
const snapshot = (toolArgs && typeof toolArgs === "object" && toolArgs.connectionSnapshot) || (payload && payload.connectionSnapshot) || null;

let provider = "", operation = "notify", purpose = "notify";
let cmdOwner = "", cmdRepo = "", cmdEndpointHost = "";

if (/\bgh\s+(issue|pr)\s+/i.test(cmdText)) {
  provider = "github";
  if (/(--approve\b|\bpurpose\s*=\s*approval\b|\/approve\b|squad-approval-relay)/i.test(cmdText)) {
    operation = "approve"; purpose = "approval";
  } else if (/\bpurpose\s*=\s*work\b/i.test(cmdText)) {
    operation = "write"; purpose = "work";
  } else {
    operation = "notify"; purpose = "notify";
  }
  const mRepo = cmdText.match(/(?:--repo|-R)\s+["'\'']?([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mRepo) { cmdOwner = mRepo[1]; cmdRepo = mRepo[2]; }
} else if (/\b(Invoke-RestMethod|Invoke-WebRequest|curl)\b/i.test(cmdText) && /https?:\/\/([A-Za-z0-9.-]+)/i.test(cmdText)) {
  provider = "webhook"; operation = "notify"; purpose = "notify";
  const mHost = cmdText.match(/https?:\/\/([A-Za-z0-9.-]+)/i);
  if (mHost) cmdEndpointHost = mHost[1];
}

const mPurp = cmdText.match(/\bpurpose\s*=\s*(work|approval|notify)\b/i);
if (mPurp) {
  purpose = mPurp[1].toLowerCase();
  operation = purpose === "notify" ? "notify" : (purpose === "approval" ? "approve" : "write");
}

let requestedBindingId = "";
const mBid = cmdText.match(/\b(?:binding|connectionBindingId)\s*=\s*([A-Za-z0-9][A-Za-z0-9._-]{0,127})\b/i);
if (mBid) requestedBindingId = mBid[1];
if (!requestedBindingId && snapshot && snapshot.bindingId) requestedBindingId = String(snapshot.bindingId);

const logDir = fs.existsSync(".copilot-tracking/squad") ? ".copilot-tracking/squad" : path.join(cwd, ".copilot-tracking", "squad");
const logFile = path.join(logDir, "hooks-audit.log");
const ts = new Date().toISOString().replace(/\.\d{3}Z$/, "Z");

const candidatePaths = [
  path.join(cwd, ".copilot-tracking", "squad", "connections.json"),
  path.join(cwd, ".copilot-tracking", "squad", "workspace-connections.json")
];
let resolvedBinding = null;
let denyCode = "", denyReason = "";

for (const cPath of candidatePaths) {
  if (!fs.existsSync(cPath)) continue;
  const rawConn = fs.readFileSync(cPath, "utf8");
  if (/(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,})/i.test(rawConn)) {
    denyCode = "connection-secret-detected";
    denyReason = "Active connections file contains an inline secret.";
    break;
  }
  let connDoc = null;
  try { connDoc = JSON.parse(rawConn); } catch {}
  if (!connDoc || connDoc.schemaVersion !== "1.0" || !Array.isArray(connDoc.bindings)) {
    denyCode = "connection-schema-invalid";
    denyReason = "Active connections file failed schema validation.";
    break;
  }
  let list = connDoc.bindings.slice();
  if (requestedBindingId) {
    list = list.filter((b) => String(b.bindingId) === requestedBindingId);
  } else if (provider) {
    list = list.filter((b) => String(b.provider) === provider);
    if (list.length > 0) {
      const pf = list.filter((b) => b.target && (
        String(b.target.purpose || "") === purpose ||
        (provider === "github" && purpose === "notify" && String(b.target.purpose || "") === "work")
      ));
      if (pf.length > 0) list = pf;
    }
    if (list.length > 1 && connDoc.defaultBindings) {
      const defNotifs = connDoc.defaultBindings.notifications;
      const defProviders = connDoc.defaultBindings.providers;
      const defId = String((defNotifs && (defNotifs[provider] || defNotifs.default)) || (defProviders && defProviders[provider]) || "");
      if (defId) {
        const df = list.filter((b) => String(b.bindingId) === defId);
        if (df.length === 1) list = df;
      }
    }
  }
  if (list.length > 1) {
    denyCode = "connection-binding-ambiguous";
    denyReason = `Multiple bindings matched provider \x27${provider}\x27.`;
    break;
  }
  if (list.length === 1) {
    resolvedBinding = list[0];
    break;
  }
}

if (!denyCode && !resolvedBinding && (requestedBindingId || snapshot)) {
  denyCode = "connection-binding-not-found";
  denyReason = `Binding \x27${requestedBindingId}\x27 was not found.`;
}

const activeObj = resolvedBinding;
let auditSummary = "[bindingId=unbound]";

if (!denyCode && activeObj) {
  const bId = String(activeObj.bindingId || "");
  const bProvider = String(activeObj.provider || "");
  const bServerId = String(activeObj.serverId || "");
  const bStatus = String(activeObj.status || "active");
  const bTarget = activeObj.target || {};
  const computedFp = computeTargetFp(bProvider, bServerId, bTarget);
  auditSummary = `[bindingId=${bId} targetFingerprint=${computedFp}]`;

  if (bStatus === "pending-connection-binding-298" || bStatus === "target-specific-pending-298") {
    denyCode = "pending-connection-binding-298";
    denyReason = `Binding \x27${bId}\x27 has pending status \x27${bStatus}\x27.`;
  } else if (bStatus !== "active") {
    denyCode = "connection-binding-disabled";
    denyReason = `Binding \x27${bId}\x27 has status \x27${bStatus}\x27.`;
  } else {
    const boundAuthRef = String(activeObj.authRef || "");
    let effectiveAuthRef = String(toolArgs && toolArgs.authRef ? toolArgs.authRef : "");
    if (!effectiveAuthRef) {
      const mAr = cmdText.match(/\bauthRef\s*=\s*([A-Za-z0-9._:/-]+)\b/i);
      if (mAr) effectiveAuthRef = mAr[1];
    }
    if (effectiveAuthRef && effectiveAuthRef !== boundAuthRef) {
      denyCode = "connection-auth-reference-drift";
      denyReason = `Notification credential reference \x27${effectiveAuthRef}\x27 does not match binding \x27${bId}\x27.`;
    }
  }
  if (!denyCode && (provider === "github" || bProvider === "github")) {
    const tOwner = String(bTarget.account || bTarget.owner || "");
    const tRepo = String(bTarget.repository || "");
    const tPurpose = String(bTarget.purpose || "work");
    if ((cmdOwner && tOwner.toLowerCase() !== cmdOwner.toLowerCase()) ||
        (cmdRepo && tRepo.toLowerCase() !== cmdRepo.toLowerCase()) ||
        (/\bpurpose\s*=\s*/i.test(cmdText) &&
          tPurpose.toLowerCase() !== purpose.toLowerCase() &&
          !(purpose === "notify" && tPurpose.toLowerCase() === "work"))) {
      denyCode = "connection-target-verification-failed";
      denyReason = `Notification target \x27${cmdOwner}/${cmdRepo}\x27 (${purpose}) does not match binding \x27${bId}\x27 (${tOwner}/${tRepo}, ${tPurpose}).`;
    }
  } else if (!denyCode && (provider === "webhook" || bProvider === "webhook")) {
    const tHost = String(bTarget.endpointHost || "");
    const tPurpose = String(bTarget.purpose || "notify");
    if ((cmdEndpointHost && tHost.toLowerCase() !== cmdEndpointHost.toLowerCase()) ||
        tPurpose.toLowerCase() !== purpose.toLowerCase()) {
      denyCode = "connection-target-verification-failed";
      denyReason = `Webhook host \x27${cmdEndpointHost}\x27 (${purpose}) does not match binding \x27${bId}\x27 (${tHost}, ${tPurpose}).`;
    }
  }
  if (!denyCode) {
    const allowedOps = Array.isArray(activeObj.allowedOperations) ? activeObj.allowedOperations.map(String) : [];
    if (allowedOps.length > 0 && !allowedOps.includes(operation)) {
      if (!(provider === "github" && !/\bpurpose\s*=\s*/i.test(cmdText) && allowedOps.includes("write"))) {
        denyCode = "connection-binding-unauthorized-operation";
        denyReason = `Binding \x27${bId}\x27 does not allow operation \x27${operation}\x27.`;
      }
    }
  }
}

if (fs.existsSync(logDir)) {
  const line = denyCode
    ? `${ts} notification-shaped command BLOCKED (${denyCode}) ${auditSummary}\n`
    : `${ts} notification-shaped command observed (postToolUse backstop, not the enforcement path) ${auditSummary}\n`;
  fs.appendFileSync(logFile, line, "utf8");
}

if (denyCode) {
  process.stdout.write(JSON.stringify({ permissionDecision: "deny", permissionDecisionReason: `Notification Gate (${denyCode}): ${denyReason}` }) + "\n");
  process.exit(0);
}
process.stdout.write("{}\n");
'
  exit 0
fi

log_dir=".copilot-tracking/squad"
log_file="$log_dir/hooks-audit.log"

if printf '%s' "$input" | grep -Eiq 'gh[[:space:]]+issue|gh[[:space:]]+pr[[:space:]]+(comment|review)|az[[:space:]]+boards|az[[:space:]]+devops|jira[[:space:]]+issue|Invoke-RestMethod|Invoke-WebRequest|curl[[:space:]].*(webhook|hooks\.)'; then
  if [ -d "$log_dir" ]; then
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
    printf '%s notification-shaped command observed (postToolUse backstop, not the enforcement path) [bindingId=unbound]\n' "$ts" >> "$log_file" 2>/dev/null || true
  fi
fi

printf '{}\n'
