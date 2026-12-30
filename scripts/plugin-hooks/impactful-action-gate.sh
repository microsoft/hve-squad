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
if [[ "${HVE_SQUAD_HOOK_NO_NODE:-0}" != "1" ]] && command -v node >/dev/null 2>&1; then
  node_output="$(printf '%s' "$input" | HVE_SQUAD_HOOK_DIR="$(dirname "${BASH_SOURCE[0]}")" node -e '
const fs = require("fs");
const path = require("path");
const os = require("os");
const crypto = require("crypto");
const childProcess = require("child_process");

// >>> squad-session-marker (keep identical in dispatch-guards.sh and impactful-action-gate.sh)
// Root-agent hook input carries no agent identity, so a session is recognized as Squad from its
// first unambiguous Squad signal: a task dispatch of a Squad agent, or a shell command that runs a
// script from the installed squad skill. The marker lives under the lease root, is keyed by a
// digest of the host sessionId, and expires unless a later signal refreshes it.
const squadSessionMarkerTtlSeconds = 4 * 60 * 60;
const squadSessionDigest = (sessionId) => crypto.createHash("sha256").update(String(sessionId), "utf8").digest("hex");
const squadSessionMarkerPath = (leaseRoot, sessionId) =>
  path.join(String(leaseRoot), "hve-squad-session-" + squadSessionDigest(sessionId) + ".json");
const hasSquadSessionMarker = (leaseRoot, sessionId) => {
  const id = String(sessionId || "").trim();
  if (!id || !leaseRoot) return false;
  try {
    const marker = JSON.parse(fs.readFileSync(squadSessionMarkerPath(leaseRoot, id), "utf8"));
    const expiresAtEpoch = Number(marker && marker.expiresAtEpoch);
    return Boolean(marker) && typeof marker === "object" &&
      marker.kind === "hve-squad-session-marker" &&
      marker.sessionDigest === "sha256:" + squadSessionDigest(id) &&
      Number.isFinite(expiresAtEpoch) && expiresAtEpoch > Math.floor(Date.now() / 1000);
  } catch {
    return false;
  }
};
const writeSquadSessionMarker = (leaseRoot, sessionId, signal) => {
  const id = String(sessionId || "").trim();
  if (!id || !leaseRoot) return false;
  let temp = "";
  try {
    fs.mkdirSync(String(leaseRoot), { recursive: true });
    const nowSeconds = Math.floor(Date.now() / 1000);
    const expiresAtEpoch = nowSeconds + squadSessionMarkerTtlSeconds;
    const marker = {
      schemaVersion: "1.0",
      kind: "hve-squad-session-marker",
      sessionDigest: "sha256:" + squadSessionDigest(id),
      signal: String(signal || "").replace(/[^A-Za-z0-9:._-]/g, ""),
      refreshedAtUtc: new Date(nowSeconds * 1000).toISOString().replace(/\.\d{3}Z$/, "Z"),
      expiresAtUtc: new Date(expiresAtEpoch * 1000).toISOString().replace(/\.\d{3}Z$/, "Z"),
      expiresAtEpoch,
    };
    const target = squadSessionMarkerPath(leaseRoot, id);
    temp = target + "." + process.pid + "." + crypto.randomBytes(6).toString("hex") + ".tmp";
    fs.writeFileSync(temp, JSON.stringify(marker) + "\n", { encoding: "utf8", mode: 0o600 });
    fs.renameSync(temp, target);
    temp = "";
    return true;
  } catch {
    return false;
  } finally {
    if (temp) {
      try { fs.unlinkSync(temp); } catch {}
    }
  }
};
const squadSkillScriptPath = /skills[\\/]+squad[\\/]+scripts[\\/]+[A-Za-z0-9._-]+\.psm?1(?![A-Za-z0-9._-])/i;
const runsSquadSkillScript = (command) => {
  const text = String(command || "");
  if (!squadSkillScriptPath.test(text)) return false;
  for (const segment of text.split(/\r?\n|;|&&|\|\||\|/)) {
    if (!squadSkillScriptPath.test(segment)) continue;
    const words = segment.trim().replace(/^[({\s]+/, "");
    if (/(?:^|[\s=(`"\x27])(?:pwsh|powershell)(?:\.exe)?(?=\s|$|["\x27])/i.test(words)) return true;
    if (/^(?:&|\.)\s*["\x27]?[^\s"\x27]*skills[\\/]+squad[\\/]+scripts[\\/]/i.test(words)) return true;
    if (/^(?:Import-Module|ipmo)\s/i.test(words)) return true;
    if (/^["\x27]?[^\s"\x27]*skills[\\/]+squad[\\/]+scripts[\\/]+[A-Za-z0-9._-]+\.ps1["\x27]?(?:\s|$)/i.test(words)) return true;
  }
  return false;
};
// <<< squad-session-marker

const raw = fs.readFileSync(0, "utf8");
const impactfulPattern = /git\s+push|terraform\s+apply|az\s+(?!(?:config|configure|extension|cache)\s)[a-zA-Z-]+(?:\s+[a-zA-Z-]+)?\s+(create|delete|deploy|update|set|start|stop|restart|publish|up)|az\s+boards\s+work-item\s+(create|update|delete)|az\s+devops\s+configure|jira\s+issue\s+(create|edit|delete)|az\s+keyvault\s+secret|gh\s+pr\s+merge|kubectl\s+(apply|delete)|npm\s+publish|helm\s+(install|upgrade|uninstall)|rm\s+-rf|Remove-Item.*-Recurse.*-Force|DROP\s+TABLE|DROP\s+DATABASE/i;
const gitGlobalOptions = String.raw`(?:\s+(?:-c(?:=|\s+)\S+|-C(?:=|\s+)\S+|--[A-Za-z0-9-]+(?:=\S+)?))*`;
const gitPushPattern = new RegExp(String.raw`\bgit${gitGlobalOptions}\s+push\b`, "i");

function emit(decision, reason) {
  if (reason) {
    process.stdout.write(JSON.stringify({ permissionDecision: decision, permissionDecisionReason: reason }) + "\n");
  } else {
    process.stdout.write(JSON.stringify({ permissionDecision: decision }) + "\n");
  }
  process.exit(0);
}

// No opinion: an empty object leaves the host permission flow unchanged.
function noDecision() {
  process.stdout.write("{}\n");
  process.exit(0);
}

function assertNoDuplicateJsonKeys(text) {
  let index = 0;
  const skipWhitespace = () => { while (/\s/.test(text[index] || "")) index++; };
  const parseString = () => {
    const start = index++;
    while (index < text.length) {
      if (text[index] === "\\") { index += 2; continue; }
      if (text[index] === "\"") { index++; break; }
      index++;
    }
    return JSON.parse(text.slice(start, index));
  };
  const parseValue = () => {
    skipWhitespace();
    if (text[index] === "{") return parseObject();
    if (text[index] === "[") return parseArray();
    if (text[index] === "\"") { parseString(); return; }
    while (index < text.length && !/[,\]\}]/.test(text[index]) && !/\s/.test(text[index])) index++;
  };
  const parseArray = () => {
    index++;
    skipWhitespace();
    if (text[index] === "]") { index++; return; }
    while (index < text.length) {
      parseValue();
      skipWhitespace();
      if (text[index] === "]") { index++; return; }
      if (text[index] !== ",") throw new Error("invalid JSON array");
      index++;
    }
  };
  const parseObject = () => {
    index++;
    const keys = new Set();
    skipWhitespace();
    if (text[index] === "}") { index++; return; }
    while (index < text.length) {
      skipWhitespace();
      if (text[index] !== "\"") throw new Error("invalid JSON object key");
      const key = parseString();
      if (keys.has(key)) throw new Error(`duplicate JSON key: ${key}`);
      keys.add(key);
      skipWhitespace();
      if (text[index] !== ":") throw new Error("invalid JSON object separator");
      index++;
      parseValue();
      skipWhitespace();
      if (text[index] === "}") { index++; return; }
      if (text[index] !== ",") throw new Error("invalid JSON object");
      index++;
    }
  };
  parseValue();
  skipWhitespace();
  if (index !== text.length) throw new Error("invalid JSON tail");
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

function isSquadManaged(payload) {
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
    Boolean(process.env.HVE_SQUAD_SESSION_ID || process.env.HVE_SQUAD_CONNECTION_BINDING || process.env.HVE_SQUAD_SQUAD_ROOT) ||
    hasSquadSessionMarker(hookLeaseRoot(payload), String(payload.sessionId || payload.session_id || "").trim()) ||
    Boolean(getLeaseSquadRoot(String(payload.cwd || process.cwd()), payload));
}

function hookLeaseRoot(payload) {
  return String((payload && payload.leaseRoot) || process.env.HVE_SQUAD_LEASE_ROOT || path.join(os.tmpdir(), "hve-squad-conn-leases"));
}

function isUnattended(payload) {
  if (!payload || typeof payload !== "object") return false;
  if (payload.unattended === true || payload.nonInteractive === true || payload.watchMode === true || payload.interactive === false) return true;
  for (const key of ["mode", "executionMode", "permission_mode"]) {
    if (["unattended", "watch", "autopilot", "autonomous", "batch", "non-interactive"].includes(String(payload[key] || "").toLowerCase())) return true;
  }
  return ["1", "true"].includes(String(process.env.HVE_SQUAD_UNATTENDED || "").toLowerCase());
}

function hookRole(payload) {
  for (const key of ["role", "targetRole", "target_role", "squadRole", "squad_role"]) {
    const value = String((payload && payload[key]) || "").trim();
    if (value) return value;
  }
  let agent = "";
  for (const key of ["agent_type", "agentType", "subagent_type", "subagentType", "agent_name", "agentName"]) {
    const value = String((payload && payload[key]) || "").trim();
    if (value) { agent = value; break; }
  }
  return agent.replace(/^hve-squad:/i, "").replace(/^squad-/i, "").trim().toLowerCase().replace(/[ _]+/g, "-");
}

function roleAuthorized(role, allowedRoles) {
  const normalizedAllowed = Array.isArray(allowedRoles) ? allowedRoles.map((value) => String(value).trim().toLowerCase()) : [];
  if (normalizedAllowed.includes("*")) return true;
  const normalized = String(role || "").trim().toLowerCase().replace(/^squad-/, "").replace(/[ _]+/g, "-");
  if (!normalized) return false;
  return normalizedAllowed.some((value) => value.replace(/^squad-/, "").replace(/[ _]+/g, "-") === normalized);
}

// Retired agent name -> replacement charter (role-charters.json); other names are unchanged.
const charterName = (() => {
  let aliases = null;
  return (name, role) => {
    if (!aliases) {
      aliases = new Map();
      const dir = process.env.HVE_SQUAD_HOOK_DIR;
      for (const relative of dir ? ["../../skills/squad/references", "../../squad-src/.github/skills/squad/references", "runtime"] : []) {
        try {
          const data = JSON.parse(fs.readFileSync(path.join(dir, relative, "role-charters.json"), "utf8"));
          for (const [agent, charter] of Object.entries(data.charters || {})) {
            for (const old of Object.keys(charter.legacy || {})) aliases.set(old.toLowerCase(), { agent });
          }
          for (const [old, entry] of Object.entries(data.legacy || {})) aliases.set(old.toLowerCase(), entry);
          break;
        } catch {}
      }
    }
    const entry = aliases.get(String(name || "").trim().toLowerCase());
    if (!entry) return name;
    return (entry.byRole && entry.byRole[role] && entry.byRole[role].agent) || entry.agent;
  };
})();

// Roles whose Primary or Alternate agent this is, e.g. squad-implementor fills developer.
function rosterRoles(agent, cwd) {
  const slug = (name) => String(name || "").trim().toLowerCase().replace(/[ _]+/g, "-").replace(/^squad-/, "");
  const wanted = slug(agent);
  const base = path.join(cwd, ".copilot-tracking", "squad");
  const rosters = [path.join(base, "team.md")];
  try {
    for (const entry of fs.readdirSync(path.join(base, "members"), { withFileTypes: true })) {
      if (entry.isDirectory()) rosters.push(path.join(base, "members", entry.name, "team.md"));
    }
  } catch {}
  const roles = [];
  for (const roster of rosters) {
    let text = "";
    try { text = fs.readFileSync(roster, "utf8"); } catch {}
    let header = null;
    for (const line of wanted ? text.split(/\r?\n/) : []) {
      if (!line.startsWith("|")) { header = null; continue; }
      const cells = line.trim().replace(/^\||\|$/g, "").split("|").map((cell) => cell.trim());
      if (!header) { header = cells; continue; }
      const role = header.indexOf("Role");
      const primary = header.indexOf("Agent Name (Primary)");
      if (role < 0 || primary < 0) continue;
      const alternate = header.indexOf("Alternate Agents");
      const names = [cells[primary], ...(alternate < 0 ? [] : String(cells[alternate] || "").split(","))];
      if ([...names, ...names.map((name) => charterName(name, cells[role]))].some((name) => slug(name) === wanted)) roles.push(cells[role]);
    }
  }
  return roles;
}

// Role lists restrict Squad subagents. The root conversation, including the coordinator
// running as it, carries no role, so it keeps the approval flow.
function callRoleAuthorized(payload, allowedRoles, cwd) {
  if (Array.isArray(allowedRoles) && allowedRoles.includes("*")) return true;
  const role = hookRole(payload);
  const subagent = Boolean(payload && (payload.agentId || payload.agent_id));
  if (!subagent && ["", "coordinator", "federation-coordinator"].includes(role.toLowerCase())) return true;
  return [role, ...rosterRoles(role, cwd)].some((candidate) => roleAuthorized(candidate, allowedRoles));
}

function emitSetup(payload, provider, operation, targetSummary) {
  const interactive = !isUnattended(payload);
  // Always deny: approving an ask prompt would run the command with no binding and no isolation.
  emit("deny", [
    `Squad Connection Setup (connection-binding-not-found): this Squad-managed \x27${operation}\x27 for provider \x27${provider || "unresolved"}\x27 has no exact active binding.`,
    `Preview the scope, ${targetSummary}, credential reference, and minimum allowedOperations=[${operation}] in Squad Connection Setup.`,
    "Save only after explicit confirmation, recheck the binding, then return to the normal approval flow.",
    "Do not retry this original command.",
    interactive ? "This command was not run; offer Squad Connection Setup now by asking the user to run /squad-connection-setup." : "This host is unattended, so setup cannot run here and the command remains blocked.",
  ].join(" "));
}

function getLeaseSquadRoot(cwd, payload) {
  const sessionId = String((payload && (payload.sessionId || payload.session_id)) || process.env.HVE_SQUAD_SESSION_ID || "").trim();
  if (!sessionId) return "";
  const leaseRoot = String((payload && payload.leaseRoot) || process.env.HVE_SQUAD_LEASE_ROOT || path.join(os.tmpdir(), "hve-squad-conn-leases"));
  if (!fs.existsSync(leaseRoot)) return "";
  const roots = new Set();
  for (const name of fs.readdirSync(leaseRoot)) {
    if (!/^hve-squad-conn-.*\.lease\.json$/.test(name)) continue;
    try {
      const lease = JSON.parse(fs.readFileSync(path.join(leaseRoot, name), "utf8"));
      if (String(lease.sessionId || "") !== sessionId) continue;
      if (
        String(lease.schemaVersion || "") !== "1.0" ||
        !String(lease.bindingId || "").trim() ||
        !/^sha256:[0-9a-f]{64}$/.test(String(lease.targetFingerprint || "")) ||
        !/^sha256:[0-9a-f]{64}$/.test(String(lease.authRefDigest || "")) ||
        !String(lease.ownerStartTimeUtc || "").trim() ||
        lease.hostIsolationVerified !== true ||
        !lease.snapshot || typeof lease.snapshot !== "object"
      ) continue;
      if (!Number.isFinite(Date.parse(String(lease.expiresAtUtc || ""))) || Date.parse(String(lease.expiresAtUtc || "")) <= Date.now()) continue;
      const pid = Number(lease.ownerPid || 0);
      if (pid <= 0) continue;
      try { process.kill(pid, 0); } catch { continue; }
      const root = String((lease.snapshot && lease.snapshot.squadRootRel) || "").trim();
      if (root) roots.add(root);
    } catch {}
  }
  if (roots.size > 1) emit("deny", "Impactful-Action Gate (connection-member-context-invalid): active leases identify conflicting trusted Squad roots.");
  return Array.from(roots)[0] || "";
}

// Squad sessions refuse commands that would print environment secrets into the conversation.
// Commands are matched in command position and outside quotes, so searching for these words is fine.
const secretName = (name) => !/_(?:FILE|PATH|DIR|URL|URI|ENDPOINT|NAME|ID)$/i.test(name) &&
  /TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|CREDENTIAL|CONNECTION_?STRING|(?:^|_)(?:PAT|SAS|KEY)(?:$|_)/i.test(name);

function shellSegments(command, shell) {
  const escape = shell === "bash" ? "\\" : "`";
  const segments = [""];
  let quote = "";
  let previous = "";
  for (const ch of command) {
    if (quote) {
      if (ch === quote && !(quote === "\"" && previous === escape)) quote = "";
      segments[segments.length - 1] += ch;
    } else if (ch === "\"" || ch === "\x27") {
      quote = ch;
      segments[segments.length - 1] += ch;
    } else if (";|&}\n\r".includes(ch) || (ch === "{" && previous !== "$")) {
      segments.push("");
    } else {
      segments[segments.length - 1] += ch;
    }
    previous = ch;
  }
  return segments;
}

function printsSecret(command, shell, depth = 0) {
  if (!command.trim() || depth > 2) return false;
  for (const segment of shellSegments(command, shell)) {
    let text = segment.trim();
    if (!text) continue;
    for (const sub of text.matchAll(/\$\(([^()]*)\)/g)) {
      if (printsSecret(sub[1], shell, depth + 1)) return true;
    }
    // Listing names only is safe.
    if (/^(?:\$\w+\s*=\s*)?\(\s*(?:Get-ChildItem|gci|ls|dir)\s+(?:-Path\s+)?env:[\\/]?\*?\s*\)\.(?:Name|Key)\b/i.test(text)) continue;
    text = text.replace(/^[({\s]+/, "");
    const nested = /^(pwsh|powershell|bash|sh|zsh|cmd)(?:\.exe)?\b.*?\s(?:-c|-command|-lc|\/c)\s+([\s\S]+)$/i.exec(text);
    if (nested) {
      const inner = nested[2].trim().replace(/^(["\x27])([\s\S]*)\1$/, "$2");
      const innerShell = /^(?:bash|sh|zsh)$/i.test(nested[1]) ? "bash" : "powershell";
      if (/^cmd$/i.test(nested[1]) && (/^set(?:\s+\w+)?\s*(?:$|[|>&])/i.test(inner) || /%[^%]*(?:TOKEN|SECRET|PASSWORD|KEY)[^%]*%/i.test(inner))) return true;
      if (printsSecret(inner, innerShell, depth + 1)) return true;
      continue;
    }
    const assignment = /^\$[\w:]+\s*[-+*/]?=/.test(text);
    const body = text.replace(/^\$[\w:]+\s*[-+*/]?=\s*/, "").replace(/^[({\s]+/, "");
    if (/^(?:Get-ChildItem|gci|ls|dir|Get-Item|gi|Get-Content|gc|cat|type|Get-ItemProperty)\b/i.test(body)) {
      for (const reference of body.matchAll(/(?<![\w$])env:[\\/]?([\w*?\[\]]*)/gi)) {
        if (!reference[1] || /[*?\[]/.test(reference[1]) || secretName(reference[1])) return true;
      }
    }
    const code = body.replace(/\x27[^\x27]*\x27|"(?:(?!\$\()[^"])*"/g, "\"\"");
    if (/\[(?:System\.)?Environment\]::GetEnvironmentVariables\s*\([^)]*\)(?!\s*\.Keys)/i.test(code)) return true;
    if (/\/proc\/(?:self|\d+|\$\$)\/environ/i.test(body)) return true;
    if (/^(?:env|printenv)(?:\s+(?:-0|--null))?\s*(?:$|[>)])/i.test(body) ||
      /^(?:export\s+-p|declare\s+-[xp]+)\s*(?:$|[>)])/i.test(body) ||
      /^set\s*(?:$|[>)])/i.test(body)) return true;
    const printenv = /^printenv\s+([^>]+)/i.exec(body);
    if (printenv && printenv[1].split(/\s+/).some((name) => secretName(name))) return true;
    if (assignment) continue;
    if (/^(?:(?:Write-Output|Write-Host|echo)\s+)?\[(?:System\.)?Environment\]::GetEnvironmentVariable\s*\(/i.test(code)) {
      const variable = /GetEnvironmentVariable\s*\(\s*["\x27]?(\w+)/i.exec(body);
      if (variable && secretName(variable[1])) return true;
    }
    // Tests such as [bool]$env:X or $env:X.Length print no value.
    const visible = body.replace(/\x27[^\x27]*\x27/g, "\x27\x27")
      .replace(/(?:\[bool\]|-not\s+|!)\s*\$env:\w+|\[string\]::IsNullOr(?:Empty|WhiteSpace)\(\s*\$env:\w+\s*\)|\$env:\w+\.Length/gi, "");
    const prints = /^(?:echo|printf|write|Write-Output|Write-Host|Write-Information|Write-Warning|Write-Error|Write-Verbose|Out-Host|Out-Default|Out-String)\b/i.test(visible) ||
      visible.startsWith("\"") ||
      /^\$\{?env:\w+\}?(?:\.\w+(?:\(\))?)*\s*(?:$|[>)])/i.test(visible);
    if (!prints) continue;
    const references = [...visible.matchAll(/\$\{?env:(\w+)/gi)].map((match) => match[1]);
    if (shell === "bash") references.push(...[...visible.matchAll(/\$\{?([A-Z_][A-Z0-9_]*)(?!\w|:\+)/g)].map((match) => match[1]));
    if (references.some((name) => secretName(name))) return true;
  }
  return false;
}

let payload = null;
try { payload = JSON.parse(raw); } catch {}
if (payload && Array.isArray(payload.toolCalls)) {
  const evaluatorSource = Array.isArray(process.execArgv) && process.execArgv[0] === "-e" ? process.execArgv[1] : "";
  if (!evaluatorSource) emit("deny", "Impactful-Action Gate (hook-runtime-failure): cannot resolve the Node evaluator for batch execution.");
  const decisions = [];
  for (const call of payload.toolCalls) {
    if (!call || typeof call !== "object" || !call.name) emit("deny", "Impactful-Action Gate: invalid batched tool call.");
    const childPayload = { ...payload };
    delete childPayload.toolCalls;
    delete childPayload.toolArgs;
    delete childPayload.tool_input;
    delete childPayload.arguments;
    childPayload.toolName = String(call.name);
    childPayload.toolArgs = call.args !== undefined ? call.args : call.arguments;
    const child = childProcess.spawnSync(process.execPath, ["-e", evaluatorSource], {
      input: JSON.stringify(childPayload),
      encoding: "utf8",
      env: process.env,
    });
    if (child.error || child.status !== 0) {
      emit("deny", `Impactful-Action Gate (hook-runtime-failure): batched call \x27${call.name}\x27 failed evaluation.`);
    }
    const childOutput = String(child.stdout || "").trim();
    if (!childOutput) continue;
    let decision;
    try { decision = JSON.parse(childOutput); } catch {
      emit("deny", `Impactful-Action Gate: batched call \x27${call.name}\x27 returned invalid JSON.`);
    }
    if (!decision || typeof decision !== "object" || Array.isArray(decision)) {
      emit("deny", `Impactful-Action Gate: batched call \x27${call.name}\x27 returned an invalid decision.`);
    }
    if (Object.keys(decision).length === 0) continue;
    if (!["allow", "ask", "deny"].includes(String(decision.permissionDecision || ""))) {
      emit("deny", `Impactful-Action Gate: batched call \x27${call.name}\x27 returned an invalid decision.`);
    }
    decisions.push(decision);
  }
  const blocking = decisions.find((decision) => decision.permissionDecision === "deny") ||
    decisions.find((decision) => decision.permissionDecision === "ask");
  if (blocking) emit(blocking.permissionDecision, blocking.permissionDecisionReason);
  noDecision();
}
const cwd = (payload && payload.cwd) ? String(payload.cwd) : process.cwd();
let toolArgs = payload && (payload.toolArgs || payload.tool_input || payload.args);
if (typeof toolArgs === "string" && toolArgs.trim()) {
  try { toolArgs = JSON.parse(toolArgs); } catch {}
}
const originalCmdText = (toolArgs && typeof toolArgs === "object" && toolArgs.command) ? String(toolArgs.command) : raw;
const cmdText = originalCmdText
  .replace(/\x27([A-Za-z0-9._-]+)\x27/g, "$1")
  .replace(/"([A-Za-z0-9._-]+)"/g, "$1")
  .replace(/\bgh\.exe\b/ig, "gh")
  .replace(/\baz\.exe\b/ig, "az")
  .replace(/\bgit\.exe\b/ig, "git")
  .replace(/\bjira\.exe\b/ig, "jira");
const snapshot = (toolArgs && typeof toolArgs === "object" && toolArgs.connectionSnapshot) || (payload && payload.connectionSnapshot) || null;
const explicitSquadFlag = Boolean(payload) && typeof payload === "object" &&
  (Object.prototype.hasOwnProperty.call(payload, "squadManaged") || Object.prototype.hasOwnProperty.call(payload, "squad_managed"));
const squadSkillScriptSignal = !explicitSquadFlag &&
  runsSquadSkillScript(toolArgs && typeof toolArgs === "object" ? toolArgs.command : "");
if (squadSkillScriptSignal) {
  // Running a script from the installed squad skill is an unambiguous Squad signal for this session.
  writeSquadSessionMarker(hookLeaseRoot(payload), String(payload.sessionId || payload.session_id || "").trim(), "squad-skill-script");
}
if (!squadSkillScriptSignal && !isSquadManaged(payload)) noDecision();
if (printsSecret(String((toolArgs && typeof toolArgs === "object" && toolArgs.command) || ""), payload && payload.toolName === "powershell" ? "powershell" : "bash")) {
  emit("deny", "Impactful-Action Gate (connection-secret-read-blocked): this command would print environment secrets into the session, which Squad sessions never allow. Read only the non-secret variable you need, for example $env:COPILOT_HOME, or list names with (Get-ChildItem Env:).Name (bash: compgen -e).");
}
let isGitPush = gitPushPattern.test(cmdText) || gitPushPattern.test(raw);
let gitAliasPush = /\bgit\b[^\r\n]*-c(?:=|\s+)alias\.[A-Za-z0-9._-]+=[^\s]*push\b/i.test(cmdText);
// A git invocation with its global options and subcommand; ".git" paths are not invocations.
const gitValue = String.raw`(?:"[^"]*"|\x27[^\x27]*\x27|[^\s"\x27;&|])+`;
const gitInvocationPattern = new RegExp(String.raw`(?<![\w.-])git(?![\w.-])(?:\s+(?:-[cC](?:=|\s+)?${gitValue}|--(?:git-dir|work-tree|namespace|exec-path|super-prefix|config-env|attr-source)(?:=|\s+)${gitValue}|-[pP]|--[A-Za-z0-9-]+(?:=${gitValue})?))*\s+([A-Za-z][A-Za-z0-9_-]*)`, "i");
// Built-in subcommands (plus lfs and subtree) that do not push; send-pack, send-email, svn, p4,
// credential and unknown names stay unverifiable and fail closed below.
const knownSubcommands = new Set((
  "add am annotate apply archive backfill bisect blame branch bugreport bundle cat-file check-attr check-ignore " +
  "check-mailmap check-ref-format checkout checkout-index cherry cherry-pick clean clone column commit commit-graph " +
  "commit-tree config count-objects describe diagnose diff diff-files diff-index diff-tree difftool fast-export " +
  "fast-import fetch fetch-pack filter-branch fmt-merge-msg for-each-ref format-patch fsck gc grep hash-object help " +
  "hook index-pack init init-db interpret-trailers lfs log ls-files ls-remote ls-tree mailinfo mailsplit maintenance " +
  "merge merge-base merge-file merge-index merge-tree mergetool mktag mktree multi-pack-index mv name-rev notes " +
  "pack-objects pack-refs patch-id prune prune-packed pull range-diff read-tree rebase reflog refs remote repack " +
  "replace replay request-pull rerere reset restore rev-list rev-parse revert rm shortlog show show-branch " +
  "show-index show-ref sparse-checkout stage stash status stripspace submodule subtree switch symbolic-ref tag " +
  "unpack-file unpack-objects update-index update-ref update-server-info var verify-commit verify-pack verify-tag " +
  "version whatchanged worktree write-tree"
).split(" "));
const firstGit = cmdText.match(gitInvocationPattern);
if (!isGitPush && !gitAliasPush && firstGit && fs.existsSync(path.join(cwd, ".git", "config"))) {
  const config = fs.readFileSync(path.join(cwd, ".git", "config"), "utf8");
  const aliasBlock = config.match(/^\[alias\]([^\[]*)/ims);
  if (aliasBlock) {
    const aliasPattern = new RegExp(String.raw`^\s*${firstGit[1].replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\s*=\s*[^\r\n]*\bpush\b`, "im");
    gitAliasPush = aliasPattern.test(aliasBlock[1]);
  }
}
isGitPush = isGitPush || gitAliasPush;
// A later "push" word counts unless the segment\x27s subcommand cannot push ("git stash push",
// a commit message); subcommands that run commands count when they invoke git again.
for (const segment of cmdText.split(/[\r\n;&|]+/)) {
  if (isGitPush || !/\bgit\b.*\spush(?:\s|$)/i.test(segment)) continue;
  const invocation = segment.match(gitInvocationPattern);
  const subcommand = invocation ? invocation[1].toLowerCase() : "";
  isGitPush = !invocation || !knownSubcommands.has(subcommand) || ["lfs", "subtree"].includes(subcommand) ||
    (["bisect", "filter-branch", "rebase", "submodule"].includes(subcommand) && (segment.match(/\bgit\b/ig) || []).length > 1);
}
const isImpactful = impactfulPattern.test(cmdText) || impactfulPattern.test(raw) || isGitPush;
const isUnresolvedGitCommand = !isGitPush && Boolean(firstGit) && !knownSubcommands.has(firstGit[1].toLowerCase());

let provider = "", operation = "", purpose = "work";
let cmdOwner = "", cmdRepo = "", cmdHost = String(process.env.GH_HOST || "github.com").trim(), cmdApiUnpinnedTarget = false;
let cmdRawHttpUnpinnedTarget = false;
let cmdRawHttpHost = "";
let cmdGitRemote = "origin";
let cmdGitPushTargetsAmbiguous = false;
let cmdRepositorySelectorAmbiguous = false, cmdHostSelectorAmbiguous = false;
let cmdOrg = "", cmdProject = "", cmdSiteUrl = "", cmdEndpointHost = "";
let cmdChannelId = "";
let cmdTenantId = "", cmdSubscriptionId = "", cmdResourceGroup = "";

// Local-only commands (version, help, config, local builds) reach no provider, and neither does
// HTTP that stays on this machine, so both are dropped before provider classification. Sign-in and
// account or default-repository switches stay classified: they change what later calls reach.
const localCliPattern = /(?<![\w.-])(?:gh\s+(?:--version|version|help|--help|completion|config|alias|extension(?!\s+exec)|browse)|az\s+(?:--version|version|--help|find|feedback|config|configure|extension|cache|account\s+(?:show|list)|bicep\s+(?!publish\b)[a-z-]+))(?![\w-])|(?<![\w.-])(?:gh|az|jira)(?:\s+[a-z][a-z-]*)*\s+--help(?=\s*(?:$|[;&|]))/ig;
let classificationText = cmdText.replace(localCliPattern, " ");
const httpHosts = Array.from(cmdText.matchAll(/https?:\/\/(?:[^@\/\s"\x27]*@)?(\[[0-9a-f:.]+\]|[A-Za-z0-9.-]+)/ig), (match) => match[1]);
const loopbackHosts = /^(?:localhost|127(?:\.\d{1,3}){3}|\[::1\])$/i;
const loopbackOnlyHttp = !/\s(?:-K|-x|--config|--input-file|--resolve|--connect-to|--proxy|--preproxy)(?:\s|=)/.test(cmdText) &&
  (httpHosts.length > 0 ? httpHosts.every((host) => loopbackHosts.test(host)) :
    /\s["\x27]?(?:localhost|127\.0\.0\.1)(?::\d+)?(?:[\/"\x27]|\s|$)/i.test(cmdText));
if (loopbackOnlyHttp) classificationText = classificationText.replace(/(?<![\w.-])(?:curl|wget|Invoke-RestMethod|Invoke-WebRequest)(?![\w-])/ig, " ");

if (isGitPush) {
  provider = "github"; operation = "write"; purpose = "work";
  const remote = cmdText.match(new RegExp(String.raw`\bgit${gitGlobalOptions}\s+push(?:\s+--?[^\s]+)*\s+([^\s]+)`, "i"));
  if (remote) cmdGitRemote = remote[1];
  else cmdGitPushTargetsAmbiguous = true;
  const hasGitConfigEnvironment = Boolean(
    process.env.GIT_DIR ||
    (process.env.GIT_CONFIG_GLOBAL && process.env.GIT_CONFIG_GLOBAL !== "/dev/null") ||
    (process.env.GIT_CONFIG_SYSTEM && process.env.GIT_CONFIG_SYSTEM !== "/dev/null") ||
    Object.keys(process.env).some((name) =>
      /^GIT_CONFIG_KEY_\d+$/.test(name) &&
      /^(?:remote\.|url\.|include(?:If)?\.|branch\..*pushRemote$)/i.test(String(process.env[name] || ""))
    )
  );
  if (/\bgit\b[^\r\n]*(?:-C(?:=|\s+)|--git-dir(?:=|\s+)|--config-env(?:=|\s+)|\s-c(?:=|\s+)|\s-o(?:=|\s+)|--push-option(?:=|\s+)|--repo(?:=|\s+))/i.test(cmdText) ||
      hasGitConfigEnvironment) {
    cmdGitPushTargetsAmbiguous = true;
  }
  const m = cmdText.match(/(?:https?:\/\/(?:[^@\s]+@)?|ssh:\/\/(?:[^@\s]+@)?|git@)([A-Za-z0-9.-]+)[:/]([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)(?:\.git)?(?:[\s"'\'']|$)/i);
  if (m) { cmdHost = m[1]; cmdOwner = m[2]; cmdRepo = m[3]; }
} else if (isUnresolvedGitCommand) {
  provider = "github"; operation = "write"; purpose = "work";
  cmdGitPushTargetsAmbiguous = true;
} else if (/\bgh\s+pr\s+(create|edit|comment|review|merge|close|reopen|ready|lock|unlock|update-branch)\b/i.test(classificationText)) {
  const mSub = classificationText.match(/\bgh\s+pr\s+(create|edit|comment|review|merge|close|reopen|ready|lock|unlock|update-branch)\b/i);
  const sub = mSub[1].toLowerCase();
  provider = "github";
  if (sub === "review" && /(?:--approve|-a)(?:\s*=\s*true)?(?:\s|$)/i.test(cmdText)) {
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
} else if (/\bgh\s+issue\s+(create|edit|comment|close|reopen|lock|unlock|transfer|pin|unpin)\b/i.test(classificationText)) {
  const issueSub = classificationText.match(/\bgh\s+issue\s+(create|edit|comment|close|reopen|lock|unlock|transfer|pin|unpin)\b/i)[1].toLowerCase();
  provider = "github";
  if (issueSub === "comment" && /\bpurpose\s*=\s*approval\b|\/approve\b|squad-approval-relay/i.test(cmdText)) {
    operation = "approve"; purpose = "approval";
  } else if (issueSub === "comment" && /\bpurpose\s*=\s*notify\b|Squad Watch Stop verdict/i.test(cmdText)) {
    operation = "notify"; purpose = "notify";
  } else {
    operation = "write"; purpose = "work";
  }
  const mRepo = cmdText.match(/(?:--repo|-R)\s+["'\'']?([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mRepo) { cmdOwner = mRepo[1]; cmdRepo = mRepo[2]; }
} else if (/\bgh\s+/i.test(classificationText)) {
  provider = "github"; purpose = "work";
  const mMethod = cmdText.match(/(?:--method(?:=|\s+)|-X(?:=|\s+)?)["\x27]?(GET|POST|PUT|PATCH|DELETE)\b/i);
  const apiMethod = mMethod ? mMethod[1].toUpperCase() : "";
  const isApiFieldMutation = /\bgh\s+api\b/i.test(cmdText) && /(?:--field(?:=|\s+)|--raw-field(?:=|\s+)|--input(?:=|\s+)|-F\S*|-f\S*)/i.test(cmdText);
  // An inline GraphQL query cannot change anything; a file, stdin or substituted query might.
  const isGraphqlRead = /\bgh\s+api\s+(?:[^;&|]*\s)?graphql(?:\s|$)/i.test(cmdText) &&
    /(?:-f|-F|--field|--raw-field)(?:=|\s*)["\x27]?query=["\x27]?\s*(?:query\b|\{)/i.test(cmdText) &&
    !/\bmutation\b|=@|--input\b|\$\(|`(?!\$)/i.test(cmdText);
  const isCommandMutation = /\bgh\s+(?:workflow|release|repo|run|gist|codespace|label|secret|variable|project|cache|attestation|ruleset|ssh-key|gpg-key)\b[^\r\n]*\b(create|delete|edit|update|close|reopen|merge|fork|transfer|rerun|cancel|run|upload|archive|unarchive|rename|set|remove|add|sync|item-add|item-delete|item-edit|enable|disable|rebuild)\b/i.test(cmdText);
  const isKnownRead = (
    isGraphqlRead ||
    (/\bgh\s+api\b/i.test(cmdText) && ["", "GET"].includes(apiMethod) && !isApiFieldMutation) ||
    /\bgh\s+auth\s+status\b/i.test(cmdText) ||
    /\bgh\s+(?:status|search)\b/i.test(cmdText) ||
    /\bgh\s+(?:pr|issue|workflow|release|repo|run|gist|codespace|label|secret|variable|project|cache|attestation|ruleset|ssh-key|gpg-key|org)\s+(?:list|view|status|diff|checks|checkout|watch|download|clone|show|verify|get|search|export|item-list|field-list|logs|ports)\b/i.test(cmdText)
  );
  operation = !isGraphqlRead && (["POST", "PUT", "PATCH", "DELETE"].includes(apiMethod) || isApiFieldMutation || isCommandMutation) ? "write" : (isKnownRead ? "read" : "write");
  const apiRepo = cmdText.match(/\brepos\/([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)(?:\/|\s|$)/i);
  const repoCreate = cmdText.match(/\bgh\s+repo\s+create\s+["'\'']?([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (apiRepo) { cmdOwner = apiRepo[1]; cmdRepo = apiRepo[2]; }
  else if (repoCreate) { cmdOwner = repoCreate[1]; cmdRepo = repoCreate[2]; }
  const optionRepo = cmdText.match(/(?:--repo|-R)\s+["'\'']?([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (optionRepo) { cmdOwner = optionRepo[1]; cmdRepo = optionRepo[2]; }
  const hostname = cmdText.match(/--hostname(?:=|\s+)([A-Za-z0-9.-]+)/i);
  const endpointUrl = cmdText.match(/https?:\/\/([A-Za-z0-9.-]+)/i);
  if (hostname) cmdHost = hostname[1];
  else if (endpointUrl) cmdHost = endpointUrl[1];
  if (/\bgh\s+api\b/i.test(cmdText)) {
    cmdApiUnpinnedTarget = !/(?:\/|\s)repos\/[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+(?:\/|\s|$)/i.test(cmdText) &&
      !/(?:\/|\s)repos\/\{owner\}\/\{repo\}(?:\/|\s|$)/i.test(cmdText);
  }
} else if (/\baz\s+(boards|repos|devops)\b/i.test(classificationText)) {
  const azureDevOpsPrefix = cmdText.split(/\s+--?[A-Za-z]/, 1)[0];
  provider = "azure-devops"; operation = /\b(?:list|show|view|get|query|search|status|exists)\b/i.test(azureDevOpsPrefix) ? "read" : "write"; purpose = "work";
  const mOrg = cmdText.match(/--org(?:anization)?\s+["'\'']?(?:https?:\/\/dev\.azure\.com\/)?([A-Za-z0-9._-]+?)\/?["'\'']?(?:\s|$)/i);
  if (mOrg) cmdOrg = mOrg[1];
  const mProj = cmdText.match(/(?:--project|-p)\s+["'\'']?([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mProj) cmdProject = mProj[1];
} else if (/\baz\s+(?!boards\b|repos\b|devops\b)[a-zA-Z-]+/i.test(classificationText)) {
  provider = "azure";
  const mAzMethod = cmdText.match(/--method(?:=|\s+)["\x27]?(GET|HEAD|POST|PUT|PATCH|DELETE)\b/i);
  const azMethod = mAzMethod ? mAzMethod[1].toUpperCase() : "";
  if (/\baz\s+rest\b/i.test(cmdText)) operation = ["", "GET", "HEAD"].includes(azMethod) ? "read" : "write";
  else operation = /\b(?:list|show|view|get|query|search|status|exists|validate|what-if)\b/i.test(cmdText.split(/\s+--?[A-Za-z]/, 1)[0]) ? "read" : "write";
  purpose = "work";
  const mSub = cmdText.match(/--subscription\s+["'\'']?([A-Za-z0-9-]+?)["'\'']?(?:\s|$)/i);
  const mTenant = cmdText.match(/--tenant\s+["'\'']?([A-Za-z0-9.-]+?)["'\'']?(?:\s|$)/i);
  const mRg = cmdText.match(/(?:--resource-group|-g)\s+["'\'']?([A-Za-z0-9._()-]+?)["'\'']?(?:\s|$)/i);
  if (mSub) cmdSubscriptionId = mSub[1];
  if (mTenant) cmdTenantId = mTenant[1];
  if (mRg) cmdResourceGroup = mRg[1];
  const urlSub = cmdText.match(/\/subscriptions\/([A-Za-z0-9._-]+)/i);
  const urlRg = cmdText.match(/\/resourceGroups\/([A-Za-z0-9._()-]+)/i);
  if (urlSub) cmdSubscriptionId = urlSub[1];
  if (urlRg) cmdResourceGroup = urlRg[1];
} else if (/\bjira\s+issue\s+(create|edit|delete|comment|move|transition|assign|unassign)\b/i.test(classificationText)) {
  provider = "jira"; operation = "write"; purpose = "work";
  const mProj = cmdText.match(/(?:--project|-p)\s+["'\'']?([A-Za-z0-9._-]+?)["'\'']?(?:\s|$)/i);
  if (mProj) cmdProject = mProj[1];
  const mSite = cmdText.match(/(?:--server|--site|-s)\s+["'\'']?(https?:\/\/[^\s"'\'']+)["'\'']?/i);
  if (mSite) {
    try { cmdSiteUrl = new URL(mSite[1]).host; }
    catch { cmdSiteUrl = mSite[1]; }
  }
} else if (/\bjira\s+issue\s+/i.test(classificationText)) {
  provider = "jira"; operation = /\b(?:list|view|show|get|search)\b/i.test(cmdText) ? "read" : "write"; purpose = "work";
} else if (/\b(Invoke-RestMethod|Invoke-WebRequest|curl|wget)\b/i.test(classificationText) && /https?:\/\/([A-Za-z0-9.-]+)/i.test(cmdText) && /(webhook|hooks\.|notify|\bpurpose\s*=\s*notify\b)/i.test(cmdText)) {
  provider = "webhook"; operation = "notify"; purpose = "notify";
  const mHost = cmdText.match(/https?:\/\/([A-Za-z0-9.-]+)/i);
  if (mHost) cmdEndpointHost = mHost[1];
  const webhookUrl = cmdText.match(/https?:\/\/[^\s"'\'']+/i);
  if (webhookUrl) {
    try {
      const parsed = new URL(webhookUrl[0]);
      cmdChannelId = parsed.searchParams.get("channelId") || parsed.pathname.split("/").filter(Boolean).at(-1) || "";
    } catch {}
  }
} else if (/\b(Invoke-RestMethod|Invoke-WebRequest|curl|wget)\b/i.test(classificationText) && /https?:\/\/([A-Za-z0-9.-]+)/i.test(cmdText)) {
  const hostMatch = cmdText.match(/https?:\/\/([A-Za-z0-9.-]+)/i);
  const httpHost = hostMatch ? hostMatch[1] : "";
  cmdRawHttpHost = httpHost;
  const methodMatch = cmdText.match(/(?:(?:-Method|--request)(?:=|\s+)|-X(?:=|\s+)?)["\x27]?(GET|HEAD|POST|PUT|PATCH|DELETE)\b/i);
  const hasData = /(?:--data(?:-raw|-binary)?|--post-data(?:=|\s+)|--post-file(?:=|\s+)|--body-data(?:=|\s+)|--body-file(?:=|\s+)|--json|-d\S*|-F\S*|--form|--form-string|-T\S*|--upload-file)/i.test(cmdText);
  const httpMethod = methodMatch ? methodMatch[1].toUpperCase() : (hasData ? "POST" : "GET");
  const mutating = ["POST", "PUT", "PATCH", "DELETE"].includes(httpMethod);
  const rawRepoPath = cmdText.match(/\/(?:api\/v3\/)?repos\/([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)/i);
  if (httpHost === "api.github.com" || httpHost === "github.com" || rawRepoPath) {
    provider = "github"; operation = mutating ? "write" : "read"; purpose = "work";
    cmdHost = httpHost === "api.github.com" ? "github.com" : httpHost;
    if (rawRepoPath) { cmdOwner = rawRepoPath[1]; cmdRepo = rawRepoPath[2]; }
    else cmdApiUnpinnedTarget = true;
  } else if (httpHost.toLowerCase() === "management.azure.com") {
    provider = "azure"; operation = mutating ? "write" : "read"; purpose = "work";
    const subscription = cmdText.match(/\/subscriptions\/([A-Za-z0-9._-]+)/i);
    const resourceGroup = cmdText.match(/\/resourceGroups\/([A-Za-z0-9._()-]+)/i);
    if (subscription) cmdSubscriptionId = subscription[1];
    if (resourceGroup) cmdResourceGroup = resourceGroup[1];
  } else if (/\.atlassian\.net$/i.test(httpHost)) {
    provider = "jira"; operation = mutating ? "write" : "read"; purpose = "work"; cmdSiteUrl = httpHost;
    const issue = cmdText.match(/\/issue\/([A-Z][A-Z0-9_]{1,31})-[0-9]+/i);
    if (issue) cmdProject = issue[1];
  } else {
    provider = "generic-mcp"; operation = mutating ? "write" : "read"; purpose = "work";
    cmdRawHttpUnpinnedTarget = true;
  }
} else if (/\b(Invoke-RestMethod|Invoke-WebRequest|curl|wget)\b/i.test(classificationText) &&
    /(?:--config|-K|--input-file|-i|--method|--request|-X|--data|--post-data|--post-file|--body-data|--body-file|--form|--upload-file|-d|-F|-T|-Method)/i.test(cmdText)) {
  provider = "generic-mcp"; operation = "write"; purpose = "work"; cmdRawHttpUnpinnedTarget = true;
}

if (!provider && toolArgs && typeof toolArgs === "object") provider = String(toolArgs.provider || "").trim().toLowerCase();
if (provider === "github" &&
    (/\bgh\s+auth\s+token\b/i.test(cmdText) ||
      /\bgh\s+auth\s+status\b[^\r\n]*(?:--show-token|-t)(?:\s*=\s*true)?(?:\s|$)/i.test(cmdText))) {
  emit("deny", "Impactful-Action Gate (connection-secret-read-blocked): token-value reads are never authorized by a Squad connection binding.");
}
if (["github", "azure", "azure-devops", "jira", "webhook", "custom-connector", "generic-mcp"].includes(provider) &&
    /(?:^|\s)(?:GH_REPO|GH_HOST|GIT_DIR|GIT_CONFIG_GLOBAL|GIT_CONFIG_SYSTEM|GIT_CONFIG_COUNT|GIT_CONFIG_KEY_\d+|GIT_CONFIG_VALUE_\d+|GIT_CONFIG_PARAMETERS)=/i.test(cmdText)) {
  emit("deny", "Impactful-Action Gate (connection-target-environment-ambiguous): command-local provider/Git environment assignments must not alter target resolution.");
}
if (!operation && toolArgs && typeof toolArgs === "object" && ["read", "write", "approve", "notify", "diagnose"].includes(String(toolArgs.operation || "").toLowerCase())) {
  operation = String(toolArgs.operation).toLowerCase();
}
if (!cmdSubscriptionId && toolArgs && toolArgs.subscriptionId) cmdSubscriptionId = String(toolArgs.subscriptionId);
if (!cmdTenantId && toolArgs && toolArgs.tenantId) cmdTenantId = String(toolArgs.tenantId);
if (!cmdResourceGroup && toolArgs && toolArgs.resourceGroup) cmdResourceGroup = String(toolArgs.resourceGroup);

const mPurp = cmdText.match(/\bpurpose\s*=\s*(work|approval|notify)\b/i);
if (mPurp) {
  purpose = mPurp[1].toLowerCase();
}

const providerInvocationCount = Array.from(classificationText.matchAll(/(?:^|[\s;&|])(?:gh|az|jira|curl|wget|Invoke-RestMethod|Invoke-WebRequest)(?:\s|$)/ig)).length;
if ((provider || providerInvocationCount > 1) && /&&|\|\||;|\r?\n|(?<!\|)\|(?!\|)|(?:^|\s)&(?:\s|$)/.test(cmdText)) {
  emit("deny", "Impactful-Action Gate (connection-command-ambiguous): chained or piped provider commands are not atomically target-verifiable; split the command into one provider invocation.");
}
if (provider && (/\bgh\s+api\b/i.test(cmdText) || /\b(?:curl|wget|Invoke-RestMethod|Invoke-WebRequest)\b/i.test(cmdText))) {
  const urls = Array.from(cmdText.matchAll(/https?:\/\//ig));
  const rawHttp = /\b(?:curl|wget|Invoke-RestMethod|Invoke-WebRequest)\b/i.test(cmdText);
  if ((rawHttp && urls.length !== 1) || (!rawHttp && urls.length > 1)) {
    emit("deny", "Impactful-Action Gate (connection-command-ambiguous): provider commands must contain exactly one canonical URL target.");
  }
}

if (provider === "github") {
  const optionRepoValues = Array.from(cmdText.matchAll(/(?:--repo(?:=|\s+)|-R(?:=|\s+)?)["'\'']?([A-Za-z0-9._/-]+?)["'\'']?(?:\s|$)/ig));
  if (optionRepoValues.length > 1) cmdRepositorySelectorAmbiguous = true;
  if (optionRepoValues.length > 0) {
    const parts = optionRepoValues[optionRepoValues.length - 1][1].split("/");
    if (parts.length === 2) { [cmdOwner, cmdRepo] = parts; }
    else if (parts.length === 3) { [cmdHost, cmdOwner, cmdRepo] = parts; }
  }
  const globalHostnames = Array.from(cmdText.matchAll(/--hostname(?:=|\s+)([A-Za-z0-9.-]+)/ig));
  if (globalHostnames.length > 1) cmdHostSelectorAmbiguous = true;
  const globalHostname = globalHostnames[globalHostnames.length - 1];
  const globalUrlHost = cmdText.match(/https?:\/\/([A-Za-z0-9.-]+)/i);
  if (globalHostname) cmdHost = globalHostname[1];
  else if (/\bgh\s+api\b/i.test(cmdText) && globalUrlHost) cmdHost = globalUrlHost[1];
}

if (provider === "github" && (!cmdOwner || !cmdRepo)) {
  if (!isGitPush && process.env.GH_REPO) {
    const parts = String(process.env.GH_REPO).split("/");
    if (parts.length === 2) [cmdOwner, cmdRepo] = parts;
    else if (parts.length === 3) [cmdHost, cmdOwner, cmdRepo] = parts;
  }
  const configPath = path.join(cwd, ".git", "config");
  if ((!cmdOwner || !cmdRepo) && fs.existsSync(configPath)) {
    let effectivePushUrls = [];
    if (isGitPush && /^[A-Za-z0-9._-]+$/.test(cmdGitRemote)) {
      const gitResult = childProcess.spawnSync("git", ["-C", cwd, "remote", "get-url", "--push", "--all", cmdGitRemote], { encoding: "utf8" });
      if (!gitResult.error && gitResult.status === 0) {
        effectivePushUrls = String(gitResult.stdout || "").split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
      }
    }
    if (effectivePushUrls.length === 0) {
      const remoteText = fs.readFileSync(configPath, "utf8");
      const escapedRemote = cmdGitRemote.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      const remoteMatch = remoteText.match(new RegExp(`\\[remote\\s+"${escapedRemote}"\\]([^\\[]*)`, "is"));
      if (remoteMatch) {
        const remoteBody = remoteMatch[1];
        effectivePushUrls = Array.from(remoteBody.matchAll(/^\s*pushurl\s*=\s*([^\r\n]+)$/gim), (match) => match[1].trim());
        if (effectivePushUrls.length === 0) {
          const urlMatch = remoteBody.match(/^\s*url\s*=\s*([^\r\n]+)$/im);
          if (urlMatch) effectivePushUrls = [urlMatch[1].trim()];
        }
      }
    }
    const effectiveTargets = Array.from(new Set(effectivePushUrls.flatMap((pushUrl) => {
      const match = pushUrl.match(/^(?:https?:\/\/(?:[^@/]+@)?|ssh:\/\/(?:[^@/]+@)?|git@)([A-Za-z0-9.-]+)[:/]([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)(?:\.git)?$/i);
      return match ? [`${match[1].toLowerCase()}/${match[2].toLowerCase()}/${match[3].toLowerCase()}`] : [];
    })));
    if (effectiveTargets.length === 1) {
      [cmdHost, cmdOwner, cmdRepo] = effectiveTargets[0].split("/");
    } else if (isGitPush) {
      cmdGitPushTargetsAmbiguous = true;
    }
  }
}

let requestedBindingId = String(
  (toolArgs && (toolArgs.connectionBindingId || toolArgs.bindingId)) ||
  (payload && (payload.connectionBindingId || payload.bindingId)) ||
  process.env.HVE_SQUAD_CONNECTION_BINDING ||
  ""
).trim();
const mBid = cmdText.match(/\b(?:binding|connectionBindingId)\s*=\s*([A-Za-z0-9][A-Za-z0-9._-]{0,127})\b/i);
if (!requestedBindingId && mBid) requestedBindingId = mBid[1];
if (!requestedBindingId && snapshot && snapshot.bindingId) requestedBindingId = String(snapshot.bindingId);

let boundTargetSummary = "";
// Bindings gate external writes. A shell read keeps the host flow, as before this hook checked
// reads, unless the call pins a binding itself.
const unpinnedRead = operation === "read" && !requestedBindingId && !snapshot;
if (!unpinnedRead && (provider || requestedBindingId || snapshot)) {
  const candidates = [];
  const trustedRoot = String((payload && (payload.squadRoot || payload.squad_root)) || process.env.HVE_SQUAD_SQUAD_ROOT || getLeaseSquadRoot(cwd, payload) || "").trim();
  if (trustedRoot) {
    const srFull = path.isAbsolute(trustedRoot) ? trustedRoot : path.join(cwd, trustedRoot);
    const squadBase = path.resolve(path.join(cwd, ".copilot-tracking", "squad"));
    const resolvedRoot = path.resolve(srFull);
    if (resolvedRoot !== squadBase && !resolvedRoot.startsWith(squadBase + path.sep)) {
      emit("deny", `Impactful-Action Gate (connection-member-context-invalid): trusted squad root \x27${trustedRoot}\x27 escapes the active repository.`);
    }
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
    try { assertNoDuplicateJsonKeys(rawConn); connDoc = JSON.parse(rawConn); } catch {}
    const normalizedPath = String(cPath).replace(/\\/g, "/");
    const expectedScope = /\/members\/[^/]+\/connections\.json$/.test(normalizedPath) ? "member" :
      path.basename(cPath) === "workspace-connections.json" ? "workspace" : "squad";
    if (!connDoc || connDoc.schemaVersion !== "1.0" || connDoc.scope !== expectedScope || !Array.isArray(connDoc.bindings)) {
      emit("deny", `Impactful-Action Gate (connection-schema-invalid): active connections file \x27${cPath}\x27 failed schema validation.`);
    }
    if (Object.keys(connDoc).some((key) => !["schemaVersion", "scope", "defaultBindings", "bindings"].includes(key))) {
      emit("deny", `Impactful-Action Gate (connection-schema-invalid): active connections file \x27${cPath}\x27 has unexpected top-level fields.`);
    }
    const bindingIds = new Set();
    for (const b of connDoc.bindings) {
      if (!b || !b.bindingId || !b.authRef || !/^[A-Za-z0-9._:-]{1,128}$/.test(String(b.authRef))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): active connections file \x27${cPath}\x27 contains an invalid binding or authRef.`);
      }
      if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(String(b.bindingId)) ||
          !/^[A-Za-z0-9._:-]{1,128}$/.test(String(b.serverId || "")) ||
          bindingIds.has(String(b.bindingId))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding identity fields are invalid or duplicated.`);
      }
      bindingIds.add(String(b.bindingId));
      if (Object.keys(b).some((key) =>
        !["bindingId", "provider", "serverId", "target", "authRef", "allowedRoles", "allowedConnectors", "allowedOperations", "isolationMode", "status", "metadata"].includes(key))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding \x27${b.bindingId}\x27 has unexpected fields.`);
      }
      const requiredTargetKeys = {
        "azure-devops": ["organization", "project"],
        github: ["host", "account", "repository", "purpose"],
        jira: ["site", "projectKey"],
        azure: ["tenantId", "subscriptionId"],
        webhook: ["endpointHost", "channelId", "purpose"],
        "custom-connector": ["connectorId", "endpointNamespace", "targetId"],
        "generic-mcp": ["serverName", "endpointNamespace", "targetScope"],
        "reference-mock": ["namespace", "targetId"],
      };
      const optionalTargetKeys = {
        "azure-devops": ["tenant", "repository"],
        github: [],
        jira: ["account"],
        azure: ["resourceGroup", "environment"],
        webhook: [],
        "custom-connector": [],
        "generic-mcp": ["resourceId"],
        "reference-mock": ["tenant"],
      };
      const providerName = String(b.provider || "");
      if (
        !Object.prototype.hasOwnProperty.call(requiredTargetKeys, providerName) ||
        !String(b.serverId || "").trim() ||
        !b.target || typeof b.target !== "object" || Array.isArray(b.target) ||
        requiredTargetKeys[providerName].some((key) => !String(b.target[key] || "").trim())
      ) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding \x27${b.bindingId}\x27 is missing required identity or target fields.`);
      }
      const allowedTargetKeys = requiredTargetKeys[providerName].concat(optionalTargetKeys[providerName]);
      if (Object.keys(b.target).some((key) => !allowedTargetKeys.includes(key))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding \x27${b.bindingId}\x27 has unexpected target fields.`);
      }
      const targetPatterns = {
        "azure-devops": { organization: /^[A-Za-z0-9][A-Za-z0-9-]{0,62}$/, project: /^[^/\\:\x00-\x1F]{1,64}$/ },
        github: { host: /^[A-Za-z0-9.-]{1,128}$/, account: /^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$/, repository: /^[A-Za-z0-9._-]{1,100}$/, purpose: /^(?:work|approval)$/ },
        jira: { site: /^[A-Za-z0-9.-]{1,128}$/, projectKey: /^[A-Z][A-Z0-9_]{1,31}$/ },
        azure: { tenantId: /^[A-Za-z0-9._-]{1,128}$/, subscriptionId: /^[A-Za-z0-9._-]{1,128}$/ },
        webhook: { endpointHost: /^[A-Za-z0-9.-]{1,128}$/, channelId: /^[A-Za-z0-9._:-]{1,128}$/, purpose: /^notify$/ },
        "custom-connector": { connectorId: /^[a-z0-9]+(?:-[a-z0-9]+)*$/, endpointNamespace: /^[A-Za-z0-9._:-]{1,128}$/, targetId: /^[A-Za-z0-9._:/-]{1,128}$/ },
        "generic-mcp": { serverName: /^[A-Za-z0-9._:-]{1,128}$/, endpointNamespace: /^[A-Za-z0-9._:-]{1,128}$/, targetScope: /^[A-Za-z0-9._:/-]{1,128}$/ },
        "reference-mock": { namespace: /^[A-Za-z0-9._:-]{1,128}$/, targetId: /^[A-Za-z0-9._:/-]{1,128}$/ },
      }[providerName];
      if (Object.entries(targetPatterns).some(([key, pattern]) => !pattern.test(String(b.target[key] || "")))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding \x27${b.bindingId}\x27 has invalid target values.`);
      }
      const operations = Array.isArray(b.allowedOperations) ? b.allowedOperations.map(String) : [];
      const roles = Array.isArray(b.allowedRoles) ? b.allowedRoles.map(String) : [];
      if (roles.some((role) => role !== "*" && !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(role))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding \x27${b.bindingId}\x27 has invalid allowedRoles.`);
      }
      const isolationMode = String(b.isolationMode || "");
      if (
        !operations.length ||
        operations.some((operation) => !["read", "write", "approve", "notify", "diagnose"].includes(operation)) ||
        !roles.length ||
        (isolationMode && !["strict", "legacy-single-target"].includes(isolationMode))
      ) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): binding \x27${b.bindingId}\x27 has invalid allowedRoles, allowedOperations, or isolationMode.`);
      }
      if (isolationMode === "legacy-single-target" &&
          operations.some((operation) => ["write", "approve", "notify"].includes(operation))) {
        emit("deny", `Impactful-Action Gate (connection-schema-invalid): legacy binding \x27${b.bindingId}\x27 cannot authorize mutating operations.`);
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
    if (provider && ["write", "approve", "notify"].includes(operation)) {
      emitSetup(payload, provider, operation, "target=<confirm command target in setup>");
    }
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
    const effectiveAuthRef = String(toolArgs && toolArgs.authRef ? toolArgs.authRef : "");
    if (effectiveAuthRef && effectiveAuthRef !== boundAuthRef) {
      emit("deny", `Impactful-Action Gate (connection-auth-reference-drift): command credential reference \x27${effectiveAuthRef}\x27 does not match binding \x27${bId}\x27 authRef \x27${boundAuthRef}\x27.`);
    }
    if (provider && bProvider && bProvider !== provider) {
      emit("deny", `Impactful-Action Gate (connection-target-verification-failed): binding \x27${bId}\x27 provider \x27${bProvider}\x27 does not match command provider \x27${provider}\x27.`);
    }
    if (provider === "github" || bProvider === "github") {
      const tHost = String(bTarget.host || "");
      const tOwner = String(bTarget.account || bTarget.owner || "");
      const tRepo = String(bTarget.repository || "");
      const tPurp = String(bTarget.purpose || "work");
      if (cmdGitPushTargetsAmbiguous || cmdRepositorySelectorAmbiguous || cmdHostSelectorAmbiguous ||
          cmdApiUnpinnedTarget || !cmdOwner || !cmdRepo ||
          tHost.toLowerCase() !== cmdHost.toLowerCase() ||
          tOwner.toLowerCase() !== cmdOwner.toLowerCase() ||
          tRepo.toLowerCase() !== cmdRepo.toLowerCase() ||
          (purpose &&
            tPurp.toLowerCase() !== purpose.toLowerCase() &&
            !(provider === "github" && purpose === "notify" && tPurp.toLowerCase() === "work"))) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): command target \x27${cmdHost}/${cmdOwner}/${cmdRepo}\x27 (${purpose}) cannot be proven as binding \x27${bId}\x27 target \x27${tHost}/${tOwner}/${tRepo}\x27 (${tPurp}).`);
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
      const tSite = String(bTarget.site || bTarget.siteUrl || "").replace(/\/+$/, "");
      if (!cmdProject || !cmdSiteUrl ||
          tProjKey.toLowerCase() !== cmdProject.toLowerCase() ||
          tSite.toLowerCase() !== cmdSiteUrl.replace(/\/+$/, "").toLowerCase()) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): command target \x27${cmdProject}\x27 does not match binding \x27${bId}\x27 target \x27${tProjKey}\x27.`);
      }
    } else if (provider === "azure" || bProvider === "azure") {
      const tTenant = String(bTarget.tenantId || "");
      const tSubscription = String(bTarget.subscriptionId || "");
      const tResourceGroup = String(bTarget.resourceGroup || "");
      if (!cmdSubscriptionId ||
          tSubscription.toLowerCase() !== cmdSubscriptionId.toLowerCase() ||
          (cmdTenantId && tTenant.toLowerCase() !== cmdTenantId.toLowerCase()) ||
          (tResourceGroup && tResourceGroup.toLowerCase() !== cmdResourceGroup.toLowerCase())) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): Azure command target \x27${cmdTenantId}/${cmdSubscriptionId}/${cmdResourceGroup}\x27 does not match binding \x27${bId}\x27 target \x27${tTenant}/${tSubscription}/${tResourceGroup}\x27.`);
      }
    } else if (provider === "webhook" || bProvider === "webhook") {
      const tHost = String(bTarget.endpointHost || "");
      const tChannel = String(bTarget.channelId || "");
      const tPurp = String(bTarget.purpose || "notify");
      if (!cmdEndpointHost || !cmdChannelId ||
          tHost.toLowerCase() !== cmdEndpointHost.toLowerCase() ||
          tChannel !== cmdChannelId ||
          (purpose && tPurp.toLowerCase() !== purpose.toLowerCase())) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): webhook \x27${cmdEndpointHost}/${cmdChannelId}\x27 (${purpose}) does not match binding \x27${bId}\x27 \x27${tHost}/${tChannel}\x27 (${tPurp}).`);
      }
    } else if (["custom-connector", "generic-mcp", "reference-mock"].includes(bProvider)) {
      if (cmdRawHttpUnpinnedTarget) {
        emit("deny", `Impactful-Action Gate (connection-target-verification-failed): raw HTTP endpoint \x27${cmdRawHttpHost}\x27 cannot be proven against binding \x27${bId}\x27.`);
      }
      for (const key of Object.keys(bTarget)) {
        const actual = String((toolArgs && toolArgs[key]) || "");
        if (actual && actual !== String(bTarget[key] || "")) {
          emit("deny", `Impactful-Action Gate (connection-target-verification-failed): provider \x27${bProvider}\x27 target ${key}=\x27${actual}\x27 does not match binding \x27${bId}\x27.`);
        }
      }
    }
    const allowedOps = Array.isArray(activeObj.allowedOperations) ? activeObj.allowedOperations.map(String) : [];
    if (operation && allowedOps.length > 0 && !allowedOps.includes(operation)) {
      emit("deny", `Impactful-Action Gate (connection-binding-unauthorized-operation): binding \x27${bId}\x27 does not allow operation \x27${operation}\x27.`);
    }
    if (!callRoleAuthorized(payload, activeObj.allowedRoles, cwd)) {
      emit("deny", `Impactful-Action Gate (connection-binding-unauthorized-role): active Squad role is not authorized by binding \x27${bId}\x27.`);
    }
    const computedFp = computeTargetFp(bProvider, bServerId, bTarget);
    const liveAuthDigest = "sha256:" + crypto.createHash("sha256").update(`authRef:${String(bProvider).toLowerCase()}:${String(activeObj.authRef || "")}`, "utf8").digest("hex");
    // No host can prove process/auth isolation for its shell, so shell commands rely on the
    // exact target match and the approval prompt; MCP calls and dispatches still require it.
    if (snapshot) {
      if (((snapshot.bindingId || snapshot.connectionBindingId) && String(snapshot.bindingId || snapshot.connectionBindingId) !== bId) ||
          (snapshot.targetFingerprint && String(snapshot.targetFingerprint) !== computedFp) ||
          (snapshot.authRefDigest && String(snapshot.authRefDigest) !== liveAuthDigest)) {
        emit("deny", `Impactful-Action Gate (connection-identity-drift): snapshot binding/fingerprint drifted from active binding \x27${bId}\x27.`);
      }
    }
    boundTargetSummary = ` [bindingId=${bId} targetFingerprint=${computedFp}]`;
  }
}

if (provider && ["write", "approve", "notify"].includes(operation) && !boundTargetSummary) {
  let targetSummary = `provider=${provider}, command target must be confirmed in setup`;
  if (provider === "github") targetSummary = `host=${cmdHost}, target=${cmdOwner}/${cmdRepo}, purpose=${purpose}`;
  else if (provider === "azure-devops") targetSummary = `organization=${cmdOrg}, project=${cmdProject}`;
  else if (provider === "azure") targetSummary = `tenantId=${cmdTenantId}, subscriptionId=${cmdSubscriptionId}, resourceGroup=${cmdResourceGroup}`;
  else if (provider === "jira") targetSummary = `site=${cmdSiteUrl}, projectKey=${cmdProject}`;
  else if (provider === "webhook") targetSummary = `endpointHost=${cmdEndpointHost}, channelId=${cmdChannelId}, purpose=${purpose}`;
  emitSetup(payload, provider, operation, targetSummary);
}

if (isImpactful) {
  emit("ask", "Impactful-Action Gate (squad-autopilot.instructions.md): this command matches a deploy, force-push/push, PR merge, schema migration, secret rotation, or destructive infrastructure/data operation. Confirm it is the action you intend, then approve to let it run. On a non-interactive surface this prompt is converted to a denial, which is the Watch Mode absolute variant — there, re-run the command yourself outside the session." + boundTargetSummary);
} else {
  // The gate only restricts: an allow here would skip the host\x27s own permission prompt.
  noDecision();
}
' 2>&1)"
  node_status=$?
  if [ "$node_status" -ne 0 ] || [ -z "$node_output" ]; then
    printf '%s\n' '{"permissionDecision":"deny","permissionDecisionReason":"Impactful-Action Gate (hook-runtime-failure): the Node evaluator failed or emitted no decision."}'
    exit 0
  fi
  printf '%s\n' "$node_output"
  exit 0
fi

# >>> squad-hook-ownership-precheck (keep identical in dispatch-guards.sh and impactful-action-gate.sh)
# A cheap ownership pre-check that runs before any runtime starts. It is deliberately broader
# than the evaluators' ownership checks: a payload with no Squad signal gets no decision here,
# and everything else goes to the evaluator, which makes the actual decision.
squad_hook_trim() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

squad_hook_sha256() {
    local digest=""
    if command -v sha256sum >/dev/null 2>&1; then
        digest="$(printf '%s' "$1" | sha256sum)" || digest=""
    elif command -v shasum >/dev/null 2>&1; then
        digest="$(printf '%s' "$1" | shasum -a 256)" || digest=""
    elif command -v openssl >/dev/null 2>&1; then
        digest="$(printf '%s' "$1" | openssl dgst -sha256 -r)" || digest=""
    fi
    digest="${digest%% *}"
    case "$digest" in
        "" | *[!0-9a-f]*) return 1 ;;
    esac
    [ "${#digest}" -eq 64 ] || return 1
    printf '%s' "$digest"
}

squad_hook_lease_roots() {
    local temp_root
    if [ -n "${HVE_SQUAD_LEASE_ROOT:-}" ]; then printf '%s\n' "$HVE_SQUAD_LEASE_ROOT"; fi
    for temp_root in "${TMPDIR:-}" "${TMP:-}" "${TEMP:-}" /tmp; do
        [ -n "$temp_root" ] || continue
        printf '%s\n' "${temp_root%/}/hve-squad-conn-leases"
    done
}

# A session marker is active while its expiresAtEpoch is in the future.
squad_hook_marker_active() {
    local file="$1/hve-squad-session-$2.json" expires="" now=""
    [ -f "$file" ] || return 1
    expires="$(tr -d '\r\n' < "$file" | grep -oE '"expiresAtEpoch"[[:space:]]*:[[:space:]]*[0-9]+' | grep -oE '[0-9]+$')" || expires=""
    expires="${expires%%$'\n'*}"
    [ -n "$expires" ] || return 1
    [ "${#expires}" -le 12 ] || return 0
    now="$(date +%s)" || return 0
    [ "$expires" -gt "$now" ]
}

squad_hook_lease_claims() {
    local lease
    for lease in "$1"/hve-squad-conn-*.lease.json; do
        [ -f "$lease" ] || continue
        if grep -qF -- "\"$2\"" "$lease" 2>/dev/null; then return 0; fi
    done
    return 1
}

# Agents defined under an agents/squad folder count as Squad agents to the PowerShell evaluator.
squad_hook_folder_agent() {
    local dir pattern stem
    stem="${2##*:}"
    pattern="$(printf '%s' "$2" | sed -e 's/[][\.*^$(){}?+|/]/\\&/g')" || return 1
    for dir in "$1/.github/agents/squad" "$1/.agents/agents/squad" "$1/.claude/agents/squad" "$1/squad-src/.github/agents/squad"; do
        [ -d "$dir" ] || continue
        if [ "$stem" != "$2" ] && [ -n "$stem" ] && [ -n "$(find "$dir" -type f -name "$stem.agent.md" 2>/dev/null)" ]; then
            return 0
        fi
        if grep -rqiE --include='*.agent.md' "^name:[[:space:]]*[\"']?$pattern[\"']?[[:space:]]*\$" "$dir" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

squad_hook_candidate() {
    local payload="$1" trimmed scan tool_name cwd names name sessions session digest roots root
    local identity='[[:space:]]*(hve-squad:|squad[[:space:]"_:-]|(ado|github|jira) backlog executor[[:space:]]*")'
    if [ -n "${HVE_SQUAD_SESSION_ID:-}" ] || [ -n "${HVE_SQUAD_CONNECTION_BINDING:-}" ] || [ -n "${HVE_SQUAD_SQUAD_ROOT:-}" ]; then
        return 0
    fi
    trimmed="$(squad_hook_trim "$payload")"
    [ -n "$trimmed" ] || return 1
    # Anything other than a JSON object goes to the evaluator, which rejects it.
    [ "${trimmed:0:1}" = "{" ] || return 0
    # Undo JSON string escaping so toolArgs sent as a JSON string are scanned like an object:
    # lines are joined, escaped whitespace becomes a space and every other backslash is dropped.
    scan="$(tr '\r\n' '  ' <<<"$payload" | sed -e 's/\\[tnrbf]/ /g' -e 's/\\//g')" || scan="${payload//\\/}"
    if grep -Eiq '"(squadManaged|squad_managed|squadRoot|squad_root|connectionSnapshot|connectionBindingId|connection_binding_id|bindingId|leaseRoot)"[[:space:]]*:' <<<"$scan"; then
        return 0
    fi
    if grep -Eiq "\"(agent_type|agentType|subagent_type|subagentType|agent_name|agentName|agentId|agent_id)\"[[:space:]]*:[[:space:]]*\"$identity" <<<"$scan"; then
        return 0
    fi
    if grep -Eiq "\"agent\"[[:space:]]*:[[:space:]]*(\"|\\{[^{}]*\"(type|name|agentType|agent_type)\"[[:space:]]*:[[:space:]]*\")$identity" <<<"$scan"; then
        return 0
    fi
    tool_name="$(grep -oE '"(toolName|tool_name)"[[:space:]]*:[[:space:]]*"[^"]*"' <<<"$payload" | sed -E 's/^[^:]*:[[:space:]]*"//; s/"$//')" || true
    tool_name="${tool_name%%$'\n'*}"
    if [ -z "$tool_name" ] || [ "$tool_name" = "task" ] || [ "$tool_name" = "Agent" ] || grep -q '"toolCalls"' <<<"$payload"; then
        if grep -Eiq "\"(name|agent)\"[[:space:]]*:[[:space:]]*\"$identity" <<<"$scan"; then
            return 0
        fi
        cwd="$(grep -oE '"cwd"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' <<<"$payload" | sed -E 's/^[^:]*:[[:space:]]*"//; s/"$//; s/\\\\/\\/g')" || true
        cwd="${cwd%%$'\n'*}"
        [ -n "$cwd" ] || cwd="$PWD"
        names="$(grep -oE '"(agent_type|agentType|subagent_type|subagentType|agent_name|agentName|agent|name)"[[:space:]]*:[[:space:]]*"[^"]{1,200}"' <<<"$scan" | sed -E 's/^[^:]*:[[:space:]]*"//; s/"$//')" || true
        while IFS= read -r name; do
            name="$(squad_hook_trim "$name")"
            [ -n "$name" ] || continue
            if squad_hook_folder_agent "$cwd" "$name"; then return 0; fi
        done <<SQUAD_HOOK_NAMES
$names
SQUAD_HOOK_NAMES
    fi
    # A session id the scan cannot read exactly goes to the evaluator.
    if grep -Eq '"(sessionId|session_id)"[[:space:]]*:[[:space:]]*"[^"]*\\' <<<"$payload"; then
        return 0
    fi
    sessions="$(grep -oE '"(sessionId|session_id)"[[:space:]]*:[[:space:]]*("[^"]*"|[0-9]+)' <<<"$payload" | sed -E 's/^[^:]*:[[:space:]]*//; s/^"//; s/"$//')" || true
    roots="$(squad_hook_lease_roots)"
    while IFS= read -r session; do
        session="$(squad_hook_trim "$session")"
        [ -n "$session" ] || continue
        digest="$(squad_hook_sha256 "$session")" || digest=""
        while IFS= read -r root; do
            [ -n "$root" ] && [ -d "$root" ] || continue
            if [ -n "$digest" ]; then
                if squad_hook_marker_active "$root" "$digest"; then return 0; fi
            elif ls "$root"/hve-squad-session-*.json >/dev/null 2>&1; then
                return 0
            fi
            if squad_hook_lease_claims "$root" "$session"; then return 0; fi
        done <<SQUAD_HOOK_ROOTS
$roots
SQUAD_HOOK_ROOTS
    done <<SQUAD_HOOK_SESSIONS
$sessions
SQUAD_HOOK_SESSIONS
    return 1
}
# <<< squad-hook-ownership-precheck

# Node is unavailable, so bindings cannot be checked. A Squad call asks before an impactful
# command; every other call keeps the host permission flow.
if squad_hook_candidate "$input" &&
  grep -Eiq 'git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+push|terraform[[:space:]]+apply|az[[:space:]]+[a-zA-Z-]+[[:space:]]+(create|delete)|az[[:space:]]+boards[[:space:]]+work-item[[:space:]]+(create|update|delete)|az[[:space:]]+devops[[:space:]]+configure|jira[[:space:]]+issue[[:space:]]+(create|edit|delete)|az[[:space:]]+keyvault[[:space:]]+secret|gh[[:space:]]+pr[[:space:]]+merge|kubectl[[:space:]]+(apply|delete)|npm[[:space:]]+publish|helm[[:space:]]+(install|upgrade|uninstall)|rm[[:space:]]+-rf|Remove-Item.*-Recurse.*-Force|DROP[[:space:]]+TABLE|DROP[[:space:]]+DATABASE' <<<"$input"; then
  printf '%s\n' '{"permissionDecision":"ask","permissionDecisionReason":"Impactful-Action Gate (squad-autopilot.instructions.md): this command matches a deploy, push, PR merge, or destructive operation, and Node is unavailable, so its connection binding could not be checked. Confirm the target and account, then approve to let it run."}'
else
  printf '%s\n' '{}'
fi
