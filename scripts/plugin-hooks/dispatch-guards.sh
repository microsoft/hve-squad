#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
set -euo pipefail

script_dir="$(dirname "${BASH_SOURCE[0]}")"
payload="$(cat)"

if [[ "${HVE_SQUAD_HOOK_NO_PWSH:-0}" != "1" ]] && command -v pwsh >/dev/null 2>&1; then
    printf '%s' "$payload" | pwsh -NoProfile -File "$script_dir/dispatch-guards.ps1"
    exit $?
fi

if command -v node >/dev/null 2>&1; then
    printf '%s' "$payload" | node -e '
const fs = require("node:fs");
const path = require("node:path");
const deny = (reason) => {
  process.stdout.write(JSON.stringify({ permissionDecision: "deny", permissionDecisionReason: reason }) + "\n");
  process.exit(0);
};
const allow = () => {
  process.stdout.write(JSON.stringify({ permissionDecision: "allow" }) + "\n");
  process.exit(0);
};
let raw = "";
try {
  raw = fs.readFileSync(0, "utf8");
} catch {
  deny("dispatch-guards: failed to read hook payload.");
}
if (!raw || !raw.trim()) allow();
let data;
try {
  data = JSON.parse(raw);
} catch {
  deny("dispatch-guards: invalid hook JSON payload.");
}
const cwd = typeof data.cwd === "string" && data.cwd.trim() ? data.cwd : process.cwd();
const squadBase = path.join(cwd, ".copilot-tracking", "squad");
const argsRaw = data.toolArgs !== undefined ? data.toolArgs : (data.tool_input !== undefined ? data.tool_input : data.arguments);
let args = argsRaw;
if (typeof argsRaw === "string" && argsRaw.trim()) {
  try { args = JSON.parse(argsRaw); } catch { deny("dispatch-guards: invalid toolArgs JSON."); }
}
if (!args || typeof args !== "object") allow();
const dispatches = Array.isArray(args.tasks) ? args.tasks : (Array.isArray(args.dispatches) ? args.dispatches : [args]);
const secretKeyRe = /"(pat|token|accessToken|refreshToken|password|clientSecret|connectionString|bearer|apiKey|webhookSecret)"\s*:/i;
const secretValRe = /(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,})/;
const externalRe = /(backlog-executor|deployer|azure-diagnose|asbuilt-author|squad-connector|Squad Backlog Executor|ADO Backlog Executor|GitHub Backlog Executor|Jira Backlog Executor|Squad Deployer|Squad Azure Diagnose|Squad As-Built Author|Squad Connector)/i;
for (const d of dispatches) {
  if (!d || typeof d !== "object") continue;
  const agent = String(d.agent_type || d.subagent_type || d.agent || d.name || "");
  if (/scribe/i.test(agent)) continue;
  const promptText = String(d.prompt || "");
  const rootMatch = promptText.match(/\.copilot-tracking[\\/]+squad(?:[\\/]+members[\\/]+[A-Za-z0-9._-]+)?/);
  const rootDir = rootMatch ? path.resolve(cwd, rootMatch[0]) : squadBase;
  const candidates = Array.from(new Set([
    path.join(rootDir, "connections.json"),
    path.join(squadBase, "connections.json"),
    path.join(squadBase, "workspace-connections.json"),
  ])).filter((p) => fs.existsSync(p));
  if (candidates.length === 0) continue;
  const allBindings = [];
  for (const cf of candidates) {
    const cfText = fs.readFileSync(cf, "utf8");
    if (secretKeyRe.test(cfText) || secretValRe.test(cfText)) {
      deny(`Connection-Isolation Gate: '\''${cf}'\'' contains prohibited raw secret material.`);
    }
    let cfDoc;
    try { cfDoc = JSON.parse(cfText); } catch {
      deny(`Connection-Isolation Gate: '\''${cf}'\'' is not valid JSON.`);
    }
    if (cfDoc && Array.isArray(cfDoc.bindings)) {
      const docScope = typeof cfDoc.scope === "string" ? cfDoc.scope : "";
      for (const b of cfDoc.bindings) {
        if (b && typeof b === "object") {
          if (!b.scope && docScope) b.scope = docScope;
          allBindings.push(b);
        }
      }
    }
  }
  const snapMatch = promptText.match(/\b(?:binding|connectionBinding|connectionBindingId)=([a-z0-9]+(?:-[a-z0-9]+)*)\b/i);
  const boundId = String(d.connectionBindingId || d.connectionBinding || (snapMatch ? snapMatch[1] : "")).trim();
  if (boundId) {
    const matched = allBindings.filter((b) => String(b.bindingId || b.id || "") === boundId);
    if (matched.length === 0) {
      deny(`Connection-Isolation Gate: dispatch connection binding '\''${boundId}'\'' does not exist in active connections.json.`);
    }
    const statusVal = String(matched[0].status || "active");
    if (statusVal !== "active") {
      deny(`Connection-Isolation Gate: dispatch connection binding '\''${boundId}'\'' has non-active status '\''${statusVal}'\''.`);
    }
  }
  if (externalRe.test(agent)) {
    const active = allBindings.filter((b) => !b.status || b.status === "active");
    const pending = allBindings.filter((b) => b.status === "target-specific-pending-298" || b.status === "pending-connection-binding-298");
    if (pending.length > 0 && active.length === 0) {
      deny("Connection-Isolation Gate: external connection binding is pending target remediation (pending-connection-binding-298).");
    }
    if (!boundId && active.length > 1) {
      const counts = new Map();
      for (const b of active) {
        const key = `${b.provider || ""}:${b.scope || ""}`;
        counts.set(key, (counts.get(key) || 0) + 1);
      }
      for (const c of counts.values()) {
        if (c > 1) {
          deny("Connection-Isolation Gate: multiple active connection bindings exist for the same provider and scope; include an explicit binding=<id> snapshot from New-SquadDispatchPlan.ps1.");
        }
      }
    }
  }
}
allow();
'
    exit $?
fi

printf '{"permissionDecision":"deny","permissionDecisionReason":"dispatch-guards: neither pwsh nor node is available to evaluate preToolUse guards."}\n'
