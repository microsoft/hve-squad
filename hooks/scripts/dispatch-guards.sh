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
const os = require("node:os");
const crypto = require("node:crypto");
const deny = (reason) => {
  process.stdout.write(JSON.stringify({ permissionDecision: "deny", permissionDecisionReason: reason }) + "\n");
  process.exit(0);
};
const allow = () => {
  process.stdout.write(JSON.stringify({ permissionDecision: "allow" }) + "\n");
  process.exit(0);
};
const sha256Hex = (txt) => "sha256:" + crypto.createHash("sha256").update(String(txt), "utf8").digest("hex");
const canonicalNode = (value) => {
  if (Array.isArray(value)) return value.map(canonicalNode);
  if (value && typeof value === "object") {
    const sorted = {};
    for (const key of Object.keys(value).sort()) sorted[key] = canonicalNode(value[key]);
    return sorted;
  }
  return value;
};
const canonicalJson = (value) => JSON.stringify(canonicalNode(value));
const targetFingerprint = (b) => {
  if (b && b.targetFingerprint) return String(b.targetFingerprint);
  const target = {};
  if (b && b.target && typeof b.target === "object") {
    for (const key of Object.keys(b.target).sort()) target[key] = b.target[key];
  }
  return sha256Hex(JSON.stringify({
    provider: String((b && b.provider) || "").trim().toLowerCase(),
    serverId: String((b && b.serverId) || "").trim(),
    target,
  }));
};
const normalizeRole = (value) =>
  String(value || "").trim().toLowerCase().replace(/^squad-/, "");
const roleAuthorized = (role, allowedRoles) => {
  const normalized = normalizeRole(role);
  if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(normalized)) return false;
  if (!Array.isArray(allowedRoles) || allowedRoles.length === 0) return false;
  const aliases = new Set([normalized, `squad-${normalized}`]);
  if (allowedRoles.includes("*")) return true;
  for (const rawAllowed of allowedRoles) {
    const allowed = String(rawAllowed || "").trim().toLowerCase();
    if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(allowed)) return false;
    if (aliases.has(allowed) || normalizeRole(allowed) === normalized) return true;
  }
  return false;
};
const inferDispatchRole = (agent) => {
  const name = String(agent || "").toLowerCase().replace(/\s+/g, "-");
  if (name.includes("backlog-executor")) return "backlog-executor";
  if (name.includes("deployer")) return "deployer";
  if (name.includes("azure-diagnose")) return "azure-diagnose";
  if (name.includes("asbuilt-author")) return "asbuilt-author";
  return "";
};
const requiredOperation = (provider, toolName, toolArgs) => {
  const norm = String(toolName || "").replace(/^(?:(?:mcp_)?azure[-_]devops[-_]|ado[-_]|github-mcp-server-|mcp_github_|gh[-_]|(?:mcp_)?jira[-_]|(?:mcp_)?azure[-_]|(?:mcp_)?webhook[-_])/, "");
  let operation = String((toolArgs && toolArgs.operation) || "read");
  if (provider === "webhook") operation = "notify";
  else if (provider === "github" && /(?:approve|review_approve|pr_review_approve)/i.test(norm)) operation = "approve";
  else if (/(?:_write$|^write_|create|update|edit|close|delete|comment|merge|label|upsert|upload|pipelines_run|repo_create_branch)/i.test(norm)) operation = "write";
  return operation;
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
const secretKeyRe = /"(pat|token|accessToken|refreshToken|password|clientSecret|connectionString|bearer|apiKey|webhookSecret)"\s*:/i;
const secretValRe = /(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|Bearer\s+[A-Za-z0-9._~+/=-]{16,})/;
const externalRe = /(backlog-executor|deployer|azure-diagnose|asbuilt-author|squad-connector|Squad Backlog Executor|ADO Backlog Executor|GitHub Backlog Executor|Jira Backlog Executor|Squad Deployer|Squad Azure Diagnose|Squad As-Built Author|Squad Connector)/i;
const getLeaseRoot = () => {
  if (typeof data.leaseRoot === "string" && data.leaseRoot.trim()) return path.resolve(data.leaseRoot);
  if (process.env.HVE_SQUAD_LEASE_ROOT && process.env.HVE_SQUAD_LEASE_ROOT.trim()) return path.resolve(process.env.HVE_SQUAD_LEASE_ROOT);
  return path.join(os.tmpdir(), "hve-squad-conn-leases");
};
const getActiveLeases = (leaseRoot) => {
  if (!leaseRoot || !fs.existsSync(leaseRoot)) return [];
  const out = [];
  const nowMs = Date.now();
  for (const entry of fs.readdirSync(leaseRoot)) {
    if (!/^hve-squad-conn-.*\.lease\.json$/.test(entry)) continue;
    try {
      const lease = JSON.parse(fs.readFileSync(path.join(leaseRoot, entry), "utf8"));
      const expMs = Date.parse(String(lease.expiresAtUtc || ""));
      if (!Number.isFinite(expMs) || nowMs >= expMs) continue;
      const pid = Number(lease.ownerPid || 0);
      if (pid <= 0) continue;
      try { process.kill(pid, 0); } catch { continue; }
      if (lease.ownerStartTimeUtc) {
        const procStat = fs.readFileSync(`/proc/${pid}/stat`, "utf8");
        const closeParen = procStat.lastIndexOf(")");
        const fields = procStat.slice(closeParen + 2).trim().split(/\s+/);
        const ticksSinceBoot = Number(fields[19] || 0);
        const uptimeSeconds = Number(String(fs.readFileSync("/proc/uptime", "utf8")).trim().split(/\s+/)[0] || 0);
        const actualStart = Date.now() - (uptimeSeconds * 1000) + (ticksSinceBoot * 10);
        const expectedStart = Date.parse(String(lease.ownerStartTimeUtc));
        if (!Number.isFinite(expectedStart) || !Number.isFinite(actualStart) || Math.abs(actualStart - expectedStart) > 2000) continue;
      }
      out.push(lease);
    } catch { continue; }
  }
  return out;
};
const checkHostProof = () => {
  const caps = data.hostIsolationCapabilities;
  if (caps === undefined || caps === null) return { provided: false, verified: false };
  if (typeof caps !== "object") return { provided: true, verified: false };
  const proc = typeof caps.perNamespaceProcessLaunch === "boolean" ? caps.perNamespaceProcessLaunch : (typeof caps.isolatedProcess === "boolean" ? caps.isolatedProcess : false);
  const auth = typeof caps.isolatedAuthRefResolution === "boolean" ? caps.isolatedAuthRefResolution : (typeof caps.isolatedAuth === "boolean" ? caps.isolatedAuth : false);
  return { provided: true, verified: Boolean(proc && auth) };
};
const legacyReadSnapshotMatches = (provider, operation, hookObj, toolArgs, repoRoot) => {
  if (!["read", "diagnose"].includes(operation)) return false;
  const snapshot = hookObj && hookObj.connectionSnapshot;
  if (!snapshot || typeof snapshot !== "object" || Array.isArray(snapshot)) return false;
  if (
    snapshot.schemaVersion !== "1.0" ||
    snapshot.bindingId !== "legacy-default" ||
    snapshot.provider !== provider ||
    snapshot.scope !== "legacy-default" ||
    snapshot.isolationMode !== "legacy-single-target" ||
    !snapshot.target ||
    typeof snapshot.target !== "object" ||
    !Array.isArray(snapshot.allowedOperations) ||
    !snapshot.allowedOperations.includes(operation) ||
    !snapshot.authRef ||
    !/^sha256:[0-9a-f]{64}$/.test(String(snapshot.targetFingerprint || "")) ||
    !/^sha256:[0-9a-f]{64}$/.test(String(snapshot.authRefDigest || "")) ||
    !/^sha256:[0-9a-f]{64}$/.test(String(snapshot.snapshotHash || "")) ||
    !/^sha256:[0-9a-f]{64}$/.test(String(snapshot.dispatchIdentityDigest || "")) ||
    !/^ns-[0-9a-f]{16}$/.test(String(snapshot.namespaceKey || ""))
  ) return false;

  const targetFp = sha256Hex(canonicalJson({
    provider: String(snapshot.provider || "").trim().toLowerCase(),
    serverId: String(snapshot.serverId || "").trim(),
    target: snapshot.target,
  }));
  const authDigest = sha256Hex(`authRef:${String(snapshot.provider || "").trim().toLowerCase()}:${String(snapshot.authRef || "")}`);
  const squadRootRel = String(snapshot.squadRootRel || "").replace(/\\/g, "/").replace(/^\/+|\/+$/g, "");
  const namespace = "ns-" + crypto.createHash("sha256").update([
    String(snapshot.sessionId || "").trim(),
    String(snapshot.workspaceRootDigest || "").trim(),
    squadRootRel,
    String(snapshot.memberName || "").trim(),
    String(snapshot.bindingId || "").trim(),
    targetFp,
    authDigest,
    "1.0",
  ].join("|"), "utf8").digest("hex").slice(0, 16);
  const canonicalRepoRoot = path.resolve(repoRoot).replace(/\\/g, "/").replace(/\/+$/, "");
  if (
    targetFp !== String(snapshot.targetFingerprint || "") ||
    authDigest !== String(snapshot.authRefDigest || "") ||
    namespace !== String(snapshot.namespaceKey || "") ||
    sha256Hex(canonicalRepoRoot) !== String(snapshot.workspaceRootDigest || "")
  ) return false;

  const coreSnapshot = {
    schemaVersion: snapshot.schemaVersion,
    bindingId: snapshot.bindingId,
    provider: snapshot.provider,
    serverId: snapshot.serverId,
    scope: snapshot.scope,
    target: snapshot.target,
    targetFingerprint: targetFp,
    authRef: snapshot.authRef,
    authRefDigest: authDigest,
    allowedRoles: Array.isArray(snapshot.allowedRoles) ? snapshot.allowedRoles.map(String) : [],
    allowedConnectors: Array.isArray(snapshot.allowedConnectors) ? snapshot.allowedConnectors.map(String) : [],
    allowedOperations: snapshot.allowedOperations.map(String),
    isolationMode: snapshot.isolationMode,
    sessionId: String(snapshot.sessionId || ""),
    workspaceRootDigest: String(snapshot.workspaceRootDigest || ""),
    squadRootRel: String(snapshot.squadRootRel || ""),
    memberName: String(snapshot.memberName || ""),
    namespaceKey: namespace,
  };
  if (sha256Hex(canonicalJson(coreSnapshot)) !== String(snapshot.snapshotHash || "")) return false;
  const hookSession = String(hookObj.sessionId || hookObj.session_id || "").trim();
  if (hookSession && hookSession !== String(snapshot.sessionId || "")) return false;
  if (toolArgs.authRef && String(toolArgs.authRef) !== String(snapshot.authRef)) return false;
  if (toolArgs.authRefDigest && String(toolArgs.authRefDigest) !== String(snapshot.authRefDigest)) return false;

  const target = snapshot.target;
  if (provider === "azure-devops") {
    if (!toolArgs.project || String(toolArgs.project) !== String(target.project || "")) return false;
    if (toolArgs.organization && String(toolArgs.organization) !== String(target.organization || "")) return false;
    const repository = toolArgs.repository || toolArgs.repositoryId || toolArgs.repositoryNameOrId || "";
    if (target.repository && repository && String(repository) !== String(target.repository)) return false;
  } else if (provider === "github") {
    const owner = toolArgs.owner || toolArgs.account || "";
    const repo = toolArgs.repo || toolArgs.repository || toolArgs.repo_full_name || "";
    if (owner && String(owner).toLowerCase() !== String(target.account || "").toLowerCase()) return false;
    if (repo) {
      const expected = `${String(target.account || "")}/${String(target.repository || "")}`.toLowerCase();
      if (![String(target.repository || "").toLowerCase(), expected].includes(String(repo).toLowerCase())) return false;
    }
    if (toolArgs.host && String(toolArgs.host).toLowerCase() !== String(target.host || "").toLowerCase()) return false;
  } else if (provider === "jira") {
    const project = toolArgs.projectKey || toolArgs.project || "";
    if (!project || String(project) !== String(target.projectKey || "")) return false;
    if (toolArgs.site && String(toolArgs.site).toLowerCase() !== String(target.site || "").toLowerCase()) return false;
  } else if (provider === "azure") {
    if (!toolArgs.subscriptionId || String(toolArgs.subscriptionId) !== String(target.subscriptionId || "")) return false;
    if (toolArgs.tenantId && String(toolArgs.tenantId).toLowerCase() !== String(target.tenantId || "").toLowerCase()) return false;
  } else if (provider === "custom-connector" || provider === "generic-mcp" || provider === "reference-mock") {
    for (const key of Object.keys(target)) {
      if (toolArgs[key] !== undefined && String(toolArgs[key]) !== String(target[key])) return false;
    }
  }
  return true;
};
const readAllBindings = (files) => {
  const all = [];
  for (const cf of files) {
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
          all.push(b);
        }
      }
    }
  }
  return all;
};
const checkLeaseDrift = (b, lease) => {
  if (lease.targetFingerprint && targetFingerprint(b) !== String(lease.targetFingerprint)) {
    deny(`Connection-Isolation Gate: active lease targetFingerprint drifted from live binding (connection-identity-drift).`);
  }
  const bAuthDigest = b.authRefDigest ? String(b.authRefDigest) : (b.authRef ? sha256Hex(`authRef:${String(b.provider || "").trim().toLowerCase()}:${b.authRef}`) : "");
  if (bAuthDigest && lease.authRefDigest && bAuthDigest !== String(lease.authRefDigest)) {
    deny(`Connection-Isolation Gate: active lease authRefDigest drifted from live binding (connection-identity-drift).`);
  }
  if (lease.hostIsolationVerified === false) {
    deny(`Connection-Isolation Gate: active lease has unverified host isolation (connection-isolation-unavailable).`);
  }
};
const topToolName = String(data.toolName || data.tool_name || "task");
if (topToolName !== "task" && topToolName !== "Agent") {
  let provider = typeof args.provider === "string" ? args.provider : "";
  if (!provider) {
    if (/^(?:mcp_)?azure[-_]devops[-_]|^ado[-_]/.test(topToolName)) provider = "azure-devops";
    else if (/^(?:github-mcp-server-|mcp_github_|gh[-_])|^(?:create_issue|create_pull_request|update_pull_request|add_pr_review_comment|reply_to_review_thread|reply_and_resolve_review_thread)$/.test(topToolName)) provider = "github";
    else if (/^(?:mcp_)?jira[-_]/.test(topToolName)) provider = "jira";
    else if (/^(?:mcp_)?azure[-_]/.test(topToolName)) provider = "azure";
    else if (/^(?:mcp_)?webhook[-_]/.test(topToolName)) provider = "webhook";
    else if (/^mcp[-_]/.test(topToolName)) provider = "generic-mcp";
  }
  if (!provider) allow();
  const cands = [
    path.join(squadBase, "connections.json"),
    path.join(squadBase, "workspace-connections.json"),
    path.join(cwd, ".copilot-tracking", "connections.json"),
  ];
  const membersDir = path.join(squadBase, "members");
  if (fs.existsSync(membersDir)) {
    for (const m of fs.readdirSync(membersDir)) {
      cands.push(path.join(membersDir, m, "connections.json"));
    }
  }
  const existingFiles = Array.from(new Set(cands)).filter((p) => fs.existsSync(p));
  const allBindings = readAllBindings(existingFiles);
  const pBindings = allBindings.filter((b) => String(b.provider || "") === provider);
  if (pBindings.length === 0) {
    if (allBindings.length === 0 && legacyReadSnapshotMatches(provider, requiredOperation(provider, topToolName, args), data, args, cwd)) allow();
    deny(`Connection-Isolation Gate: provider "${provider}" has no exact active binding or adapter-proven legacy snapshot for this operation (connection-binding-not-found).`);
  }
  const hp = checkHostProof();
  if (hp.provided && !hp.verified) deny(`Connection-Isolation Gate: unverifiable host isolation proof for '\''${topToolName}'\'' (connection-isolation-unavailable).`);
  const sessionId = String(data.sessionId || data.session_id || process.env.HVE_SQUAD_SESSION_ID || "").trim();
  const argSessionId = String(args.sessionId || args.session_id || "").trim();
  if (argSessionId && (!sessionId || argSessionId !== sessionId)) {
    deny(`Connection-Isolation Gate: direct provider tool '\''${topToolName}'\'' sessionId '\''${argSessionId}'\'' does not match host session '\''${sessionId}'\'' (connection-session-lease-mismatch; connection-isolation-unavailable).`);
  }
  const expBid = String(args.bindingId || args.connectionBindingId || data.bindingId || process.env.HVE_SQUAD_CONNECTION_BINDING || "");
  const leases = getActiveLeases(getLeaseRoot());
  let matchedLease = null;
  if (sessionId) {
    const callerLeases = leases.filter((l) => String(l.sessionId || "") === sessionId);
    matchedLease = callerLeases.find((l) => !expBid || String(l.bindingId || "") === expBid) || null;
    if (!matchedLease && callerLeases.length > 0 && expBid) {
      deny(`Connection-Isolation Gate: direct provider tool '\''${topToolName}'\'' binding '\''${expBid}'\'' does not match the active lease owned by session '\''${sessionId}'\'' (connection-session-lease-mismatch; connection-isolation-unavailable).`);
    }
  }
  let selB = null;
  if (matchedLease) {
    const leaseMatches = pBindings.filter((b) =>
      String(b.bindingId || b.id || "") === String(matchedLease.bindingId || "") &&
      (!matchedLease.targetFingerprint || targetFingerprint(b) === String(matchedLease.targetFingerprint)) &&
      (!matchedLease.authRefDigest || (String(b.authRefDigest || "") || (b.authRef ? sha256Hex(`authRef:${String(b.provider || "").trim().toLowerCase()}:${b.authRef}`) : "")) === String(matchedLease.authRefDigest)));
    if (leaseMatches.length !== 1) deny("Connection-Isolation Gate: active lease binding no longer uniquely matches active connections.json (connection-binding-missing).");
    selB = leaseMatches[0];
    checkLeaseDrift(selB, matchedLease);
  } else if (expBid) {
    selB = pBindings.find((b) => String(b.bindingId || b.id || "") === expBid) || null;
    if (!selB) deny("Connection-Isolation Gate: binding does not exist in active connections.json (connection-binding-missing).");
  } else if (pBindings.length === 1) {
    selB = pBindings[0];
  } else {
    deny("Connection-Isolation Gate: multiple bindings exist for provider; an active session lease is required (connection-isolation-unavailable).");
  }
  const bId = String(selB.bindingId || selB.id || "");
  const st = String(selB.status || "active");
  if (st !== "active" || selB.targetFingerprint === "target-specific-pending-298" || bId === "pending-connection-binding-298") {
    deny(`Connection-Isolation Gate: binding '\''${bId}'\'' is not active (connection-binding-pending).`);
  }
  const isoMode = String(selB.isolationMode || "strict");
  if (isoMode === "strict" && !matchedLease) {
    deny(`Connection-Isolation Gate: direct provider tool '\''${topToolName}'\'' under strict binding '\''${bId}'\'' requires an active namespace lease owned by the hook session (connection-isolation-unavailable).`);
  }
  if (args.authRef && String(args.authRef) !== String(selB.authRef || "")) {
    deny("Connection-Isolation Gate: tool invocation authRef drifted from pinned binding (connection-identity-drift).");
  }
  const selAuthDigest = String(selB.authRefDigest || "") || (selB.authRef ? sha256Hex(`authRef:${String(selB.provider || "").trim().toLowerCase()}:${selB.authRef}`) : "");
  if (args.authRefDigest && selAuthDigest && String(args.authRefDigest) !== selAuthDigest) {
    deny("Connection-Isolation Gate: tool invocation authRefDigest drifted from pinned binding (connection-identity-drift).");
  }
  const reqOp = requiredOperation(provider, topToolName, args);
  if (isoMode === "legacy-single-target" && ["write", "approve", "notify"].includes(reqOp)) {
    deny(`Connection-Isolation Gate: mutating operation '\''${reqOp}'\'' is blocked under legacy-single-target mode (connection-isolation-unavailable).`);
  }
  if (Array.isArray(selB.allowedOperations) && selB.allowedOperations.length > 0 && !selB.allowedOperations.includes(reqOp)) {
    deny(`Connection-Isolation Gate: operation '\''${reqOp}'\'' is not allowed by binding '\''${bId}'\'' (connection-binding-unauthorized-operation).`);
  }
  const t = selB.target || {};
  if (provider === "azure-devops") {
    if (!args.project || String(args.project) !== String(t.project || "")) {
      deny("Connection-Isolation Gate: Azure DevOps project mismatch (connection-target-verification-failed).");
    }
    if (args.organization && String(args.organization) !== String(t.organization || "")) {
      deny("Connection-Isolation Gate: Azure DevOps organization mismatch (connection-target-verification-failed).");
    }
    const actualRepo = args.repository || args.repositoryId || args.repositoryNameOrId || "";
    if (t.repository && actualRepo && String(actualRepo) !== String(t.repository)) {
      deny(`Connection-Isolation Gate: Azure DevOps repository '\''${actualRepo}'\'' does not match bound repository '\''${t.repository}'\'' (connection-target-verification-failed).`);
    }
  } else if (provider === "github") {
    const owner = String(args.owner || args.account || "");
    const repo = String(args.repo || args.repository || args.repo_full_name || "");
    const expectedSlug = `${String(t.account || "")}/${String(t.repository || "")}`;
    if (reqOp === "approve" && String(t.purpose || "") !== "approval") deny("Connection-Isolation Gate: GitHub approval requires an approval binding (connection-binding-unauthorized-operation).");
    if (owner && owner.toLowerCase() !== String(t.account || "").toLowerCase()) deny("Connection-Isolation Gate: GitHub owner mismatch (connection-target-verification-failed).");
    if (repo && repo.toLowerCase() !== String(t.repository || "").toLowerCase() && repo.toLowerCase() !== expectedSlug.toLowerCase()) deny("Connection-Isolation Gate: GitHub repository mismatch (connection-target-verification-failed).");
    if (args.host && String(args.host).toLowerCase() !== String(t.host || "").toLowerCase()) deny("Connection-Isolation Gate: GitHub host mismatch (connection-target-verification-failed).");
  } else if (provider === "jira") {
    if (!args.projectKey && !args.project) deny("Connection-Isolation Gate: Jira project is required (connection-target-verification-failed).");
    const project = String(args.projectKey || args.project || "");
    if (project !== String(t.projectKey || "")) deny("Connection-Isolation Gate: Jira project mismatch (connection-target-verification-failed).");
    if (args.site && String(args.site).toLowerCase() !== String(t.site || "").toLowerCase()) deny("Connection-Isolation Gate: Jira site mismatch (connection-target-verification-failed).");
  } else if (provider === "azure") {
    if (!args.subscriptionId || String(args.subscriptionId) !== String(t.subscriptionId || "")) deny("Connection-Isolation Gate: Azure subscription mismatch (connection-target-verification-failed).");
    if (args.tenantId && String(args.tenantId).toLowerCase() !== String(t.tenantId || "").toLowerCase()) deny("Connection-Isolation Gate: Azure tenant mismatch (connection-target-verification-failed).");
  } else if (provider === "webhook") {
    if (!args.endpointHost || String(args.endpointHost).toLowerCase() !== String(t.endpointHost || "").toLowerCase() || !args.channelId || String(args.channelId) !== String(t.channelId || "")) deny("Connection-Isolation Gate: Webhook target mismatch (connection-target-verification-failed).");
  }
  allow();
}
const dispatches = Array.isArray(args.tasks) ? args.tasks : (Array.isArray(args.dispatches) ? args.dispatches : [args]);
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
  const allBindings = readAllBindings(candidates);
  const snapMatch = promptText.match(/\b(?:binding|connectionBinding|connectionBindingId)=([a-z0-9]+(?:-[a-z0-9]+)*)\b/i);
  let boundId = String(d.connectionBindingId || d.connectionBinding || (snapMatch ? snapMatch[1] : "")).trim();
  const active = allBindings.filter((b) => !b.status || b.status === "active");
  const pending = allBindings.filter((b) => b.status === "target-specific-pending-298" || b.status === "pending-connection-binding-298");
  if (externalRe.test(agent)) {
    if (pending.length > 0 && active.length === 0) {
      deny("Connection-Isolation Gate: external connection binding is pending target remediation (pending-connection-binding-298).");
    }
    if (!boundId && active.length > 1) deny("Connection-Isolation Gate: multiple active bindings are configured; include the exact admitted connection snapshot.");
    if (!boundId && active.length === 1) {
      boundId = String(active[0].bindingId || active[0].id || "");
    }
  }
  if (boundId) {
    let matched = allBindings.filter((b) => String(b.bindingId || b.id || "") === boundId);
    if (matched.length === 0) {
      deny(`Connection-Isolation Gate: dispatch connection binding '\''${boundId}'\'' does not exist in active connections.json.`);
    }
    const taskSession = String(data.sessionId || data.session_id || process.env.HVE_SQUAD_SESSION_ID || "").trim();
    const dispatchSessionId = String(d.sessionId || d.session_id || "").trim();
    if (dispatchSessionId && (!taskSession || dispatchSessionId !== taskSession)) {
      deny(`Connection-Isolation Gate: task dispatch sessionId '\''${dispatchSessionId}'\'' does not match host session '\''${taskSession}'\'' (connection-session-lease-mismatch; connection-isolation-unavailable).`);
    }
    if (matched.length > 1) {
      const scopeLeases = getActiveLeases(getLeaseRoot()).filter((l) =>
        taskSession && String(l.bindingId || "") === boundId && String(l.sessionId || "") === taskSession);
      if (scopeLeases.length === 1) {
        const scopeLease = scopeLeases[0];
        matched = matched.filter((b) =>
          targetFingerprint(b) === String(scopeLease.targetFingerprint || "") &&
          (String(b.authRefDigest || "") || sha256Hex(`authRef:${String(b.provider || "").trim().toLowerCase()}:${String(b.authRef || "")}`)) === String(scopeLease.authRefDigest || ""));
      }
      if (matched.length !== 1) deny(`Connection-Isolation Gate: dispatch connection binding '\''${boundId}'\'' is duplicated across scopes; provide a host-owned lease that identifies the exact target and credential reference.`);
    }
    const selB = matched[0];
    let dispatchRole = inferDispatchRole(agent);
    for (const field of ["role", "targetRole", "target_role"]) {
      if (typeof d[field] === "string" && d[field].trim()) {
        dispatchRole = d[field].trim();
        break;
      }
    }
    if (!dispatchRole) {
      const roleMatch = String(d.prompt || "").match(
        /\b(?:target[ _-]?role|role)\s*(?:=|:)\s*`?([a-z0-9]+(?:-[a-z0-9]+)*)/im
      );
      if (roleMatch) dispatchRole = roleMatch[1];
    }
    if (externalRe.test(agent) && !roleAuthorized(dispatchRole, selB.allowedRoles)) {
      deny(`Connection-Isolation Gate: role "${dispatchRole}" is not authorized by allowedRoles for binding "${boundId}" (connection-binding-unauthorized-role).`);
    }
    const statusVal = String(selB.status || "active");
    if (statusVal !== "active" || selB.targetFingerprint === "target-specific-pending-298" || boundId === "pending-connection-binding-298") {
      deny(`Connection-Isolation Gate: dispatch connection binding '\''${boundId}'\'' has non-active status '\''${statusVal}'\''.`);
    }
    const isoMode = String(selB.isolationMode || "strict");
    const hp = checkHostProof();
    if (hp.provided && !hp.verified) {
      deny(`Connection-Isolation Gate: missing or unverifiable host isolation proof for binding '\''${boundId}'\'' (connection-isolation-unavailable).`);
    }
    const boundLeases = getActiveLeases(getLeaseRoot()).filter((l) => String(l.bindingId || "") === boundId);
    for (const ml of boundLeases) checkLeaseDrift(selB, ml);
    const leases = boundLeases.filter((l) => taskSession && String(l.sessionId || "") === taskSession);
    if (isoMode === "strict" && !hp.verified && leases.length === 0) {
      deny(`Connection-Isolation Gate: strict binding '\''${boundId}'\'' requires verified host isolation proof (isolatedProcess + isolatedAuth) or an active namespace lease before dispatch (connection-isolation-unavailable).`);
    }
  }
}
allow();
'
    exit $?
fi

printf '{"permissionDecision":"deny","permissionDecisionReason":"dispatch-guards: neither pwsh nor node is available to evaluate preToolUse guards."}\n'
