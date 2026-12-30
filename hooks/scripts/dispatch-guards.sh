#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
set -euo pipefail

script_dir="$(dirname "${BASH_SOURCE[0]}")"
payload="$(cat)"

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

# Decide ownership before any runtime starts: a call with no Squad signal gets no decision, so a
# missing or too-old pwsh (or node) never blocks it. The evaluators below decide every call that
# may be Squad-managed.
if ! squad_hook_candidate "$payload"; then
    printf '%s\n' '{}'
    exit 0
fi

if [[ "${HVE_SQUAD_HOOK_NO_PWSH:-0}" != "1" ]] && command -v pwsh >/dev/null 2>&1; then
    if pwsh_output="$(printf '%s' "$payload" | pwsh -NoProfile -File "$script_dir/dispatch-guards.ps1" 2>&1)"; then
        printf '%s\n' "$pwsh_output"
        exit 0
    fi
    printf '%s\n' '{"permissionDecision":"deny","permissionDecisionReason":"dispatch-guards: PowerShell hook evaluation failed before producing a valid decision for this possibly Squad-managed call. The Squad dispatch guard needs PowerShell 7.4 or later; install or update it, then re-run. Calls outside Squad are not affected."}'
    exit 0
fi

if [[ "${HVE_SQUAD_HOOK_NO_NODE:-0}" != "1" ]] && command -v node >/dev/null 2>&1; then
    if node_output="$(printf '%s' "$payload" | HVE_SQUAD_HOOK_DIR="$script_dir" node -e '
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const crypto = require("node:crypto");
const childProcess = require("node:child_process");
const deny = (reason) => {
  process.stdout.write(JSON.stringify({ permissionDecision: "deny", permissionDecisionReason: reason }) + "\n");
  process.exit(0);
};
const allow = () => {
  process.stdout.write(JSON.stringify({ permissionDecision: "allow" }) + "\n");
  process.exit(0);
};
// No opinion: an empty object leaves the host permission flow unchanged. An explicit
// allow is emitted only after a Squad check actually ran and passed.
const noDecision = () => {
  process.stdout.write("{}\n");
  process.exit(0);
};
const sha256Hex = (txt) => "sha256:" + crypto.createHash("sha256").update(String(txt), "utf8").digest("hex");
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
const assertNoDuplicateJsonKeys = (text) => {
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
};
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
const snapshotIdentityMatches = (snapshot, binding, expectedSession) => {
  if (!snapshot || typeof snapshot !== "object" || !binding || typeof binding !== "object") return false;
  const targetFp = targetFingerprint(binding);
  const authDigest = sha256Hex(`authRef:${String(binding.provider || "").trim().toLowerCase()}:${String(binding.authRef || "")}`);
  const squadRootRel = String(snapshot.squadRootRel || "").replace(/\\/g, "/").replace(/^\/+|\/+$/g, "");
  const namespace = "ns-" + crypto.createHash("sha256").update([
    String(snapshot.sessionId || "").trim(),
    String(snapshot.workspaceRootDigest || "").trim(),
    squadRootRel,
    String(snapshot.memberName || "").trim(),
    String(binding.bindingId || "").trim(),
    targetFp,
    authDigest,
    String(snapshot.adapterVersion || "1.0"),
  ].join("|"), "utf8").digest("hex").slice(0, 16);
  const core = {
    schemaVersion: "1.0",
    bindingId: String(binding.bindingId || ""),
    provider: String(binding.provider || ""),
    serverId: String(binding.serverId || ""),
    scope: String(snapshot.scope || ""),
    target: binding.target,
    targetFingerprint: targetFp,
    authRef: String(binding.authRef || ""),
    authRefDigest: authDigest,
    allowedRoles: Array.isArray(binding.allowedRoles) ? binding.allowedRoles.map(String) : [],
    allowedConnectors: Array.isArray(binding.allowedConnectors) ? binding.allowedConnectors.map(String) : [],
    allowedOperations: Array.isArray(binding.allowedOperations) ? binding.allowedOperations.map(String) : [],
    isolationMode: String(binding.isolationMode || "strict"),
    sessionId: String(snapshot.sessionId || ""),
    workspaceRootDigest: String(snapshot.workspaceRootDigest || ""),
    squadRootRel: String(snapshot.squadRootRel || ""),
    memberName: String(snapshot.memberName || ""),
    namespaceKey: namespace,
  };
  return (
    String(snapshot.bindingId || "") === String(binding.bindingId || "") &&
    String(snapshot.targetFingerprint || "") === targetFp &&
    String(snapshot.authRefDigest || "") === authDigest &&
    String(snapshot.namespaceKey || "") === namespace &&
    String(snapshot.snapshotHash || "") === sha256Hex(canonicalJson(core)) &&
    /^sha256:[0-9a-f]{64}$/.test(String(snapshot.dispatchIdentityDigest || "")) &&
    (!expectedSession || String(snapshot.sessionId || "") === expectedSession)
  );
};
const normalizeRole = (value) =>
  String(value || "").trim().toLowerCase().replace(/^squad-/, "");
const isSquadAgent = (identity) => {
  const value = String(identity || "").trim();
  return /^hve-squad:/i.test(value) ||
    /^squad(?:$|[-_: ].*)/i.test(value) ||
    /^(?:ADO|GitHub|Jira) Backlog Executor$/i.test(value);
};
const hostAgentIdentity = (hook) => {
  for (const key of ["agent_type", "agentType", "subagent_type", "subagentType", "agent_name", "agentName"]) {
    if (hook && typeof hook[key] === "string" && hook[key].trim()) return hook[key].trim();
  }
  const agent = hook && hook.agent;
  if (agent && typeof agent === "object") {
    for (const key of ["type", "name", "agentType", "agent_type"]) {
      if (typeof agent[key] === "string" && agent[key].trim()) return agent[key].trim();
    }
  }
  return typeof agent === "string" ? agent.trim() : "";
};
const isUnattended = (hook) => {
  if (!hook || typeof hook !== "object") return false;
  for (const key of ["unattended", "nonInteractive", "watchMode"]) {
    if (hook[key] === true) return true;
  }
  if (hook.interactive === false) return true;
  for (const key of ["mode", "executionMode", "permission_mode"]) {
    if (["unattended", "watch", "autopilot", "autonomous", "batch", "non-interactive"].includes(String(hook[key] || "").toLowerCase())) return true;
  }
  return ["1", "true"].includes(String(process.env.HVE_SQUAD_UNATTENDED || "").toLowerCase());
};
const safeHintValue = (value) => {
  const trimmed = String(value || "").trim();
  if (!trimmed || trimmed.length > 256) return "<confirm in setup>";
  if (/[\x00-\x1F]|`[^`\r\n]+`|\$\([^)]*\)|\bBearer\s+|\bBasic\s+|\b(?:ghp_|github_pat_|glpat-|xox[baprs]-|ATATT3xFfGF0)|-----BEGIN |(?:AccountKey|ClientSecret|Password|ApiKey|AccessToken)\s*=/i.test(trimmed)) {
    return "<redacted; confirm safely in setup>";
  }
  return trimmed;
};
const getTargetHint = (provider, toolArgs) => {
  const keys = {
    "azure-devops": ["organization", "project", "repository", "tenant"],
    github: ["host", "owner", "account", "repo", "repository", "repo_full_name", "purpose"],
    jira: ["site", "projectKey", "project", "account"],
    azure: ["tenantId", "subscriptionId", "resourceGroup", "environment"],
    webhook: ["endpointHost", "channelId", "purpose"],
    "custom-connector": ["connectorId", "endpointNamespace", "targetId"],
    "generic-mcp": ["serverName", "endpointNamespace", "targetScope", "resourceId"],
    "reference-mock": ["namespace", "targetId", "tenant"],
  }[String(provider || "")] || ["target"];
  const parts = [];
  for (const key of keys) {
    const value = String((toolArgs && toolArgs[key]) || "").trim();
    if (value) parts.push(`${key}=${safeHintValue(value)}`);
  }
  return parts.length ? parts.join(", ") : "target=<not supplied; confirm it in setup>";
};
const stopForSetup = (hook, provider, operation, toolName, toolArgs) => {
  const providerLabel = String(provider || "unresolved");
  const interactive = !isUnattended(hook);
  const reason = [
    `Squad Connection Setup (connection-binding-not-found): the Squad-managed \x27${operation}\x27 for provider \x27${providerLabel}\x27 through \x27${toolName}\x27 has no exact active binding.`,
    `Preview the scope, ${getTargetHint(provider, toolArgs)}, credential reference, and minimum allowedOperations=[${operation}] in Squad Connection Setup.`,
    "Save only after the user confirms that exact preview, recheck binding resolution, then return to the normal approval flow.",
    "Do not retry or transform this original tool call.",
    interactive ? "This call was not run; offer Squad Connection Setup now by asking the user to run /squad-connection-setup." : "This host is unattended, so setup cannot run here and the operation remains blocked.",
  ].join(" ");
  // Always deny: approving an ask prompt would run the write with no binding and no isolation.
  deny(reason);
};
const stopForIsolation = (bindingId, toolName) => {
  deny(`Connection-Isolation Gate (connection-isolation-unavailable): binding \x27${bindingId}\x27 exists, but the host did not provide verified per-namespace process and auth isolation or an active lease for \x27${toolName}\x27. Do not create or duplicate a connection file; use the supported Squad provider adapter or a host connection that can prove isolated process/auth, then re-run the call.`);
};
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
const hostRole = (hook) => {
  for (const key of ["role", "targetRole", "target_role", "squadRole", "squad_role"]) {
    const value = String((hook && hook[key]) || "").trim();
    if (value) return value;
  }
  return hostAgentIdentity(hook)
    .replace(/^hve-squad:/i, "")
    .replace(/^squad-/i, "")
    .trim()
    .toLowerCase()
    .replace(/[ _]+/g, "-");
};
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
const rosterRoles = (agent, repoRoot) => {
  const slug = (name) => String(name || "").trim().toLowerCase().replace(/[ _]+/g, "-").replace(/^squad-/, "");
  const wanted = slug(agent);
  const base = path.join(repoRoot, ".copilot-tracking", "squad");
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
};
// Role lists restrict Squad subagents. The root conversation, including the coordinator
// running as it, carries no role, so it keeps the isolation and operation checks only.
const callRoleAuthorized = (hook, allowedRoles, repoRoot) => {
  if (allowedRoles.includes("*")) return true;
  const role = hostRole(hook);
  const subagent = Boolean(hook && (hook.agentId || hook.agent_id));
  if (!subagent && ["", "coordinator", "federation-coordinator"].includes(role.toLowerCase())) return true;
  return [role, ...rosterRoles(role, repoRoot)].some((candidate) => roleAuthorized(candidate, allowedRoles));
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
  const explicit = String((toolArgs && toolArgs.operation) || "").trim().toLowerCase();
  let operation = "read";
  if (provider === "webhook" || /(?:^notify_|^send_notification$|_notification_(?:send|publish)$)/i.test(norm)) operation = "notify";
  else if (provider === "github" && String((toolArgs && toolArgs.event) || "").toUpperCase() === "APPROVE") operation = "approve";
  else if (provider === "github" && /(?:approve|review_approve|pr_review_approve)/i.test(norm)) operation = "approve";
  else if (["POST", "PUT", "PATCH", "DELETE"].includes(String((toolArgs && toolArgs.method) || "").toUpperCase()) ||
    /(?:_write$|^write_|create|update|edit|close|reopen|delete|comment|merge|label|upsert|upload|publish|deploy|transition|mutate|pipelines_run|repo_create_branch|^run_|^send_|^post_|(?:^|[-_])(?:add|remove|push|fork|reply|copy|move|rename|reorder|assign|unassign|archive|restore|star|unstar|dismiss|approve|reject|submit|schedule|lock|unlock|pin|unpin|enable|disable|start|stop|restart|set|rerun|cancel|resolve|unresolve|trigger|execute|invoke|action|do_action|mark_answer|unmark_answer)(?:[-_]|$))/i.test(norm)) operation = "write";
  else if (["read", "write", "approve", "notify", "diagnose"].includes(explicit)) operation = explicit;
  return operation;
};
const providerFromDispatch = (agent, dispatch) => {
  const explicit = String((dispatch && dispatch.provider) || "").trim().toLowerCase();
  const explicitProvider = ["azure-devops", "github", "jira", "azure", "webhook", "custom-connector", "generic-mcp", "reference-mock"].includes(explicit) ? explicit : "";
  const agentLower = String(agent || "").trim().toLowerCase();
  let inferred = "";
  if (["ado backlog executor", "hve-squad:ado-backlog-executor"].includes(agentLower)) inferred = "azure-devops";
  else if (["github backlog executor", "hve-squad:github-backlog-executor"].includes(agentLower)) inferred = "github";
  else if (["jira backlog executor", "hve-squad:jira-backlog-executor"].includes(agentLower)) inferred = "jira";
  else if (/(?:squad deployer|squad-deployer|azure-diagnose|asbuilt-author)/.test(agentLower)) inferred = "azure";
  if (!inferred) {
    const context = `${String((dispatch && dispatch.prompt) || "")} ${String((dispatch && dispatch.capability) || "")}`.toLowerCase();
    if (/(azure[- ]devops|(?:^|\W)ado(?:\W|$)|work[- ]items?)/.test(context)) inferred = "azure-devops";
    else if (/\bgithub\b/.test(context)) inferred = "github";
    else if (/\bjira\b/.test(context)) inferred = "jira";
    else if (/\bazure\b/.test(context)) inferred = "azure";
    else if (/\bwebhook\b/.test(context)) inferred = "webhook";
    else if (/custom[- ]connector/.test(context)) inferred = "custom-connector";
    else if (/\bmcp\b|\bwork iq\b|\bfoundry\b/.test(context)) inferred = "generic-mcp";
  }
  if (explicitProvider && inferred && explicitProvider !== inferred) {
    deny(`Connection-Isolation Gate (connection-provider-mismatch): dispatch metadata provider \x27${explicitProvider}\x27 conflicts with inferred provider \x27${inferred}\x27.`);
  }
  return inferred || explicitProvider;
};
const operationFromDispatch = (dispatch) => {
  const explicit = String((dispatch && dispatch.operation) || "").trim().toLowerCase();
  const text = String((dispatch && dispatch.prompt) || "");
  const purpose = String((dispatch && dispatch.purpose) || "").toLowerCase();
  let inferred = "read";
  if (/\b(?:create|update|edit|publish|merge|push|deploy|delete|remove|close|destroy|drop|rollback|restore|terminate|deallocate|migrate|rotate|rename|transfer|comment|upsert|apply|send|sync|start|stop|restart|cancel)\b/i.test(text)) inferred = "write";
  else if (purpose === "approval" || /\bapprove\b|\bpurpose\s*=\s*approval\b/i.test(text)) inferred = "approve";
  else if (purpose === "notify" || /\bnotify\b|\bpurpose\s*=\s*notify\b/i.test(text)) inferred = "notify";
  if (inferred !== "read") return inferred;
  if (["read", "write", "approve", "notify", "diagnose"].includes(explicit)) return explicit;
  return "read";
};
let raw = "";
try {
  raw = fs.readFileSync(0, "utf8");
} catch {
  deny("dispatch-guards: failed to read hook payload.");
}
if (!raw || !raw.trim()) noDecision();
let data;
try {
  data = JSON.parse(raw);
} catch {
  deny("dispatch-guards: invalid hook JSON payload.");
}
if (Array.isArray(data.toolCalls)) {
  if (data.toolCalls.length === 0) noDecision();
  const decisions = [];
  let childWithoutOpinion = false;
  const evaluatorSource = Array.isArray(process.execArgv) && process.execArgv[0] === "-e" ? process.execArgv[1] : "";
  if (!evaluatorSource) deny("dispatch-guards: batch hook evaluation requires the Node -e runtime.");
  for (const call of data.toolCalls) {
    if (!call || typeof call !== "object" || !call.name) {
      deny("dispatch-guards: invalid batched tool call.");
    }
    const childPayload = { ...data, toolName: String(call.name), toolArgs: call.args !== undefined ? call.args : call.arguments };
    delete childPayload.toolCalls;
    delete childPayload.tool_name;
    delete childPayload.tool_input;
    delete childPayload.arguments;
    const child = childProcess.spawnSync(process.execPath, ["-e", evaluatorSource], {
      input: JSON.stringify(childPayload),
      encoding: "utf8",
      env: process.env,
    });
    if (child.error || child.status !== 0) {
      deny(`dispatch-guards: batched call evaluation failed for \x27${call.name}\x27.`);
    }
    const childOutput = String(child.stdout || "").trim();
    if (!childOutput) {
      childWithoutOpinion = true;
      continue;
    }
    let decision;
    try { decision = JSON.parse(childOutput); } catch {
      deny(`dispatch-guards: batched call \x27${call.name}\x27 returned invalid hook JSON.`);
    }
    if (!decision || typeof decision !== "object" || Array.isArray(decision)) {
      deny(`dispatch-guards: batched call \x27${call.name}\x27 returned an invalid decision.`);
    }
    if (Object.keys(decision).length === 0) {
      childWithoutOpinion = true;
      continue;
    }
    if (!["allow", "ask", "deny"].includes(String(decision.permissionDecision || ""))) {
      deny(`dispatch-guards: batched call \x27${call.name}\x27 returned an invalid decision.`);
    }
    decisions.push(decision);
  }
  const blocking = decisions.find((decision) => decision.permissionDecision === "deny") ||
    decisions.find((decision) => decision.permissionDecision === "ask");
  if (blocking) {
    process.stdout.write(JSON.stringify(blocking) + "\n");
    process.exit(0);
  }
  // Grant only when every batched call passed a Squad check; otherwise keep host defaults.
  if (decisions.length > 0 && !childWithoutOpinion) allow();
  noDecision();
}
const cwd = typeof data.cwd === "string" && data.cwd.trim() ? data.cwd : process.cwd();
const squadBase = path.join(cwd, ".copilot-tracking", "squad");
const argsRaw = data.toolArgs !== undefined ? data.toolArgs : (
  data.tool_input !== undefined ? data.tool_input : (
    data.arguments
  )
);
// Hosts type toolArgs as unknown: most tools send an object or a JSON string, but
// apply_patch sends raw patch text. Parse leniently and decide what an unparseable
// value means only once Squad ownership and the provider are known.
const parseToolArgs = (value) => {
  if (value === undefined || value === null) return { args: {}, error: "" };
  let parsed = value;
  if (typeof value === "string") {
    if (!value.trim()) return { args: {}, error: "" };
    try { parsed = JSON.parse(value); } catch {
      return { args: {}, error: "dispatch-guards: invalid toolArgs JSON." };
    }
  }
  if (parsed === undefined || parsed === null) return { args: {}, error: "" };
  if (typeof parsed !== "object" || Array.isArray(parsed)) {
    return { args: {}, error: "dispatch-guards: invalid tool arguments; expected an object." };
  }
  return { args: parsed, error: "" };
};
const parsedToolArgs = parseToolArgs(argsRaw);
let args = parsedToolArgs.args;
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
      if (
        !String(lease.bindingId || "").trim() ||
        !String(lease.sessionId || "").trim() ||
        String(lease.schemaVersion || "") !== "1.0" ||
        !/^ns-[0-9a-f]{16}$/.test(String(lease.namespaceKey || "")) ||
        !String(lease.provider || "").trim() ||
        !String(lease.serverId || "").trim() ||
        !/^sha256:[0-9a-f]{64}$/.test(String(lease.snapshotHash || "")) ||
        !/^sha256:[0-9a-f]{64}$/.test(String(lease.targetFingerprint || "")) ||
        !/^sha256:[0-9a-f]{64}$/.test(String(lease.authRefDigest || "")) ||
        !String(lease.ownerStartTimeUtc || "").trim() ||
        lease.hostIsolationVerified !== true ||
        entry !== `hve-squad-conn-${String(lease.namespaceKey)}.lease.json` ||
        !lease.snapshot || typeof lease.snapshot !== "object" ||
        String(lease.snapshot.bindingId || "") !== String(lease.bindingId) ||
        String(lease.snapshot.sessionId || "") !== String(lease.sessionId) ||
        String(lease.snapshot.targetFingerprint || "") !== String(lease.targetFingerprint) ||
        String(lease.snapshot.authRefDigest || "") !== String(lease.authRefDigest)
      ) continue;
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
const resolveSquadRoot = (repoRoot, hook) => {
  let rawRoot = String(hook && (hook.squadRoot || hook.squad_root) || process.env.HVE_SQUAD_SQUAD_ROOT || "").trim();
  if (!rawRoot && hook && hook.connectionSnapshot) rawRoot = String(hook.connectionSnapshot.squadRootRel || "").trim();
  if (!rawRoot) {
    const sessionId = String((hook && (hook.sessionId || hook.session_id)) || "").trim();
    if (sessionId) {
      const roots = Array.from(new Set(getActiveLeases(getLeaseRoot())
        .filter((lease) => String(lease.sessionId || "") === sessionId)
        .map((lease) => String((lease.snapshot && lease.snapshot.squadRootRel) || "").trim())
        .filter(Boolean)));
      if (roots.length === 1) rawRoot = roots[0];
    }
  }
  if (!rawRoot) return "";
  try {
    const normalizedRoot = rawRoot.replaceAll("\\", path.sep);
    const root = path.resolve(path.isAbsolute(normalizedRoot) ? normalizedRoot : path.join(repoRoot, normalizedRoot));
    const squadBase = path.resolve(path.join(repoRoot, ".copilot-tracking", "squad"));
    if (root === squadBase || root.startsWith(squadBase + path.sep)) return root;
    deny(`Connection-Isolation Gate (connection-member-context-invalid): trusted Squad root \x27${rawRoot}\x27 is outside the active Squad hierarchy.`);
  } catch (error) {
    deny(`Connection-Isolation Gate (connection-member-context-invalid): trusted Squad root \x27${rawRoot}\x27 cannot be resolved safely.`);
  }
};
const isSquadManagedContext = (repoRoot, hook) => {
  if (!hook || typeof hook !== "object") return false;
  for (const key of ["squadManaged", "squad_managed"]) {
    if (Object.prototype.hasOwnProperty.call(hook, key)) return Boolean(hook[key]);
  }
  if (isSquadAgent(hostAgentIdentity(hook))) return true;
  if (resolveSquadRoot(repoRoot, hook)) return true;
  if (hook.connectionSnapshot && typeof hook.connectionSnapshot === "object") return true;
  if (String(hook.connectionBindingId || hook.connection_binding_id || hook.bindingId || "").trim()) return true;
  if (process.env.HVE_SQUAD_SESSION_ID || process.env.HVE_SQUAD_CONNECTION_BINDING || process.env.HVE_SQUAD_SQUAD_ROOT) return true;
  const sessionId = String(hook.sessionId || hook.session_id || "").trim();
  if (sessionId) {
    if (hasSquadSessionMarker(getLeaseRoot(), sessionId)) return true;
    return getActiveLeases(getLeaseRoot()).some((lease) => String(lease.sessionId || "") === sessionId);
  }
  return false;
};
const getConnectionFiles = (repoRoot, hook) => {
  const squadBase = path.join(repoRoot, ".copilot-tracking", "squad");
  const root = resolveSquadRoot(repoRoot, hook);
  return Array.from(new Set([
    root ? path.join(root, "connections.json") : "",
    path.join(squadBase, "connections.json"),
    path.join(squadBase, "workspace-connections.json"),
    path.join(repoRoot, ".copilot-tracking", "connections.json"),
  ].filter(Boolean))).filter((file) => fs.existsSync(file));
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
    try { assertNoDuplicateJsonKeys(cfText); cfDoc = JSON.parse(cfText); } catch {
      deny(`Connection-Isolation Gate: '\''${cf}'\'' is not valid JSON.`);
    }
    const normalizedPath = String(cf).replace(/\\/g, "/");
    const expectedScope = /\/members\/[^/]+\/connections\.json$/.test(normalizedPath) ? "member" :
      path.basename(cf) === "workspace-connections.json" ? "workspace" : "squad";
    if (
      !cfDoc || cfDoc.schemaVersion !== "1.0" ||
      !["workspace", "squad", "member"].includes(String(cfDoc.scope || "")) ||
      !Array.isArray(cfDoc.bindings)
    ) {
      deny(`Connection-Isolation Gate (connection-binding-invalid-schema): \x27${cf}\x27 is not a closed connections.json 1.0 document.`);
    }
    if (String(cfDoc.scope) !== expectedScope) {
      deny(`Connection-Isolation Gate (connection-binding-invalid-schema): \x27${cf}\x27 scope \x27${cfDoc.scope}\x27 does not match \x27${expectedScope}\x27.`);
    }
    if (Object.keys(cfDoc).some((key) => !["schemaVersion", "scope", "defaultBindings", "bindings"].includes(key))) {
      deny(`Connection-Isolation Gate (connection-binding-invalid-schema): \x27${cf}\x27 has unexpected top-level fields.`);
    }
    if (cfDoc && Array.isArray(cfDoc.bindings)) {
      const docScope = typeof cfDoc.scope === "string" ? cfDoc.scope : "";
      const bindingIds = new Set();
      for (const b of cfDoc.bindings) {
        if (b && typeof b === "object") {
          if (Object.keys(b).some((key) =>
            !["bindingId", "provider", "serverId", "target", "authRef", "allowedRoles", "allowedConnectors", "allowedOperations", "isolationMode", "status", "metadata"].includes(key))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has unexpected fields.`);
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
          const provider = String(b.provider || "");
          if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(String(b.bindingId || "")) ||
              !/^[A-Za-z0-9._:-]{1,128}$/.test(String(b.serverId || "")) ||
              !/^[A-Za-z0-9._:-]{1,128}$/.test(String(b.authRef || "")) ||
              bindingIds.has(String(b.bindingId))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding identity fields are invalid or duplicated.`);
          }
          bindingIds.add(String(b.bindingId));
          if (
            !String(b.bindingId || "").trim() ||
            !Object.prototype.hasOwnProperty.call(requiredTargetKeys, provider) ||
            !String(b.serverId || "").trim() ||
            !String(b.authRef || "").trim() ||
            !b.target || typeof b.target !== "object" || Array.isArray(b.target) ||
            requiredTargetKeys[provider].some((key) => !String(b.target[key] || "").trim())
          ) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 is missing required identity or target fields.`);
          }
          const allowedTargetKeys = requiredTargetKeys[provider].concat(optionalTargetKeys[provider]);
          if (Object.keys(b.target).some((key) => !allowedTargetKeys.includes(key))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has unexpected target fields.`);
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
          }[provider];
          if (Object.entries(targetPatterns).some(([key, pattern]) => !pattern.test(String(b.target[key] || "")))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has invalid target values.`);
          }
          const operations = Array.isArray(b.allowedOperations) ? b.allowedOperations.map(String) : [];
          const roles = Array.isArray(b.allowedRoles) ? b.allowedRoles.map(String) : [];
          if (roles.some((role) => role !== "*" && !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(role))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has invalid allowedRoles.`);
          }
          if (!operations.length || operations.some((op) => !["read", "write", "approve", "notify", "diagnose"].includes(op))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has missing or invalid allowedOperations.`);
          }
          if (!roles.length) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has missing or empty allowedRoles.`);
          }
          if (b.isolationMode !== undefined && !["strict", "legacy-single-target"].includes(String(b.isolationMode))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has invalid isolationMode.`);
          }
          if (b.status !== undefined && !["active", "pending-connection-binding-298", "target-specific-pending-298"].includes(String(b.status))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): binding \x27${b.bindingId || ""}\x27 has invalid status.`);
          }
          if (String(b.isolationMode || "") === "legacy-single-target" &&
              operations.some((operation) => ["write", "approve", "notify"].includes(operation))) {
            deny(`Connection-Isolation Gate (connection-binding-invalid-schema): legacy binding \x27${b.bindingId || ""}\x27 cannot authorize mutating operations.`);
          }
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
    deny(`Connection-Isolation Gate: active lease has unverified host isolation (connection-isolation-unavailable). Do not create another connection file; use an adapter or host that proves isolated process and auth.`);
  }
};
const resolveProvider = (toolName, toolArgs, bindings) => {
  let explicit = String((toolArgs && toolArgs.provider) || "").trim().toLowerCase();
  if (!["azure-devops", "github", "jira", "azure", "webhook", "custom-connector", "generic-mcp", "reference-mock"].includes(explicit)) explicit = "";
  let intrinsic = "";
  if (/^(?:mcp_)?azure[-_]devops[-_]|^ado[-_]/.test(toolName)) intrinsic = "azure-devops";
  else if (/^(?:github-mcp-server-|mcp_github_|gh[-_])|^(?:create_issue|update_issue|create_pull_request|update_pull_request|add_pr_review_comment|add_issue_comment|reply_to_review_thread|reply_and_resolve_review_thread|merge_pull_request)$/.test(toolName)) intrinsic = "github";
  else if (/^(?:create|update|delete|add|edit|remove|merge|fork|list|get|read|search|reorder)_(?:[^_]+_)*(?:issue|issues|pull_request|pr_review|review_thread|review_comment|repository|branch|automation|discussion)(?:_.*)?$/i.test(toolName) ||
    /^(?:reply.*review_thread|sub_issue_(?:read|write)|read_github_image|navigate_to_github_item)$/i.test(toolName)) intrinsic = "github";
  else if (/^(?:mcp_)?jira[-_]/.test(toolName)) intrinsic = "jira";
  else if (/^(?:mcp_)?azure[-_]/.test(toolName)) intrinsic = "azure";
  else if (/^(?:mcp_)?webhook[-_]/.test(toolName)) intrinsic = "webhook";
  else if (/^(?:mcp_)?(?:custom[-_]connector|connector[-_])/.test(toolName)) intrinsic = "custom-connector";
  else if (/^(?:mcp_)?reference[-_]mock[-_]/.test(toolName)) intrinsic = "reference-mock";
  const lowerTool = String(toolName || "").toLowerCase();
  const matches = new Set();
  for (const binding of bindings || []) {
    const provider = String(binding.provider || "").toLowerCase();
    if (!["custom-connector", "generic-mcp", "reference-mock"].includes(provider)) continue;
    const aliases = [
      binding.serverId,
      binding.target && binding.target.serverName,
      binding.target && binding.target.connectorId,
      binding.target && binding.target.endpointNamespace,
      binding.target && binding.target.namespace,
    ].map((value) => String(value || "").trim().toLowerCase()).filter(Boolean);
    if (aliases.some((alias) => {
      const tokens = alias.split(/[^a-z0-9]+/).filter((token) => token.length > 0);
      return tokens.length > 0 && tokens.every((token) => new RegExp(`(^|[^a-z0-9])${token.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}([^a-z0-9]|$)`).test(lowerTool));
    })) matches.add(provider);
  }
  if (matches.size > 1) {
    deny(`Connection-Isolation Gate (connection-binding-ambiguous): tool \x27${toolName}\x27 matches multiple configured MCP providers.`);
  }
  if (!intrinsic && matches.size === 1) intrinsic = Array.from(matches)[0];
  if (!intrinsic && /mcp/i.test(toolName)) intrinsic = "generic-mcp";
  if (explicit && intrinsic && explicit !== intrinsic) {
    deny(`Connection-Isolation Gate (connection-provider-mismatch): tool \x27${toolName}\x27 is intrinsically provider \x27${intrinsic}\x27, not \x27${explicit}\x27.`);
  }
  return intrinsic || explicit;
};
const topToolName = String(data.toolName || data.tool_name || "task");
if (topToolName !== "task" && topToolName !== "Agent") {
  // Ownership reads only top-level hook context, so a standalone call gets no
  // decision before its arguments matter.
  if (!isSquadManagedContext(cwd, data)) noDecision();
  let provider = resolveProvider(topToolName, args, []);
  const existingFiles = getConnectionFiles(cwd, data);
  if (!provider) {
    const aliasBindings = [];
    for (const file of existingFiles) {
      try {
        const document = JSON.parse(fs.readFileSync(file, "utf8"));
        if (Array.isArray(document.bindings)) aliasBindings.push(...document.bindings.filter((binding) => binding && typeof binding === "object"));
      } catch {}
    }
    provider = resolveProvider(topToolName, args, aliasBindings);
    if (!provider) noDecision();
  }
  if (parsedToolArgs.error) {
    deny(`Connection-Isolation Gate (connection-target-verification-failed): provider \x27${provider}\x27 tool \x27${topToolName}\x27 arguments are not a JSON object, so this Squad-managed call cannot be verified.`);
  }
  const allBindings = readAllBindings(existingFiles);
  const pBindings = allBindings.filter((b) => String(b.provider || "") === provider);
  if (pBindings.length === 0) {
    const operation = requiredOperation(provider, topToolName, args);
    if (allBindings.length === 0 && legacyReadSnapshotMatches(provider, operation, data, args, cwd)) allow();
    if (["write", "approve", "notify"].includes(operation)) stopForSetup(data, provider, operation, topToolName, args);
    deny(`Connection-Isolation Gate: provider "${provider}" has no exact active binding or adapter-proven legacy snapshot for this operation (connection-binding-not-found).`);
  }
  const hp = checkHostProof();
  if (hp.provided && !hp.verified) stopForIsolation(String((args && (args.bindingId || args.connectionBindingId)) || (pBindings.length === 1 ? (pBindings[0].bindingId || pBindings[0].id) : "selected")), topToolName);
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
    if (!selB) {
      const operation = requiredOperation(provider, topToolName, args);
      if (["write", "approve", "notify"].includes(operation)) stopForSetup(data, provider, operation, topToolName, args);
      deny("Connection-Isolation Gate: binding does not exist in active connections.json (connection-binding-missing).");
    }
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
  if (data.connectionSnapshot && !snapshotIdentityMatches(data.connectionSnapshot, selB, sessionId)) {
    deny(`Connection-Isolation Gate (connection-identity-drift): host connection snapshot does not match binding \x27${bId}\x27.`);
  }
  const isoMode = String(selB.isolationMode || "strict");
  if (isoMode === "strict" && !matchedLease && !hp.verified) {
    stopForIsolation(bId, topToolName);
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
  if (Array.isArray(selB.allowedRoles) && !callRoleAuthorized(data, selB.allowedRoles, cwd)) {
    deny(`Connection-Isolation Gate: active Squad role could not be authorized by binding \x27${bId}\x27 allowedRoles (connection-binding-unauthorized-role).`);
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
    if (/noodle/i.test(topToolName) && ["write", "approve", "notify"].includes(reqOp)) {
      deny(`Connection-Isolation Gate: GitHub repository binding \x27${bId}\x27 cannot prove Noodle/workstream scope for \x27${topToolName}\x27 (connection-target-verification-failed).`);
    }
    let owner = String(args.owner || args.account || args.organization || "");
    let repo = String(args.repo || args.repository || args.repo_full_name || (/(?:repository)/i.test(topToolName) ? args.name : "") || "");
    if (!owner && /^([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)$/.test(repo)) {
      const slug = repo.match(/^([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)$/);
      owner = slug[1];
      repo = slug[2];
    }
    const expectedSlug = `${String(t.account || "")}/${String(t.repository || "")}`;
    const expectedAuthDigest = String(selB.authRefDigest || "") || (selB.authRef ? sha256Hex(`authRef:${String(selB.provider || "").trim().toLowerCase()}:${selB.authRef}`) : "");
    const hookSnapshot = data.connectionSnapshot;
    const hasPinnedTarget = Boolean(matchedLease) || Boolean(
      hookSnapshot &&
      String(hookSnapshot.bindingId || "") === bId &&
      String(hookSnapshot.targetFingerprint || "") === targetFingerprint(selB) &&
      String(hookSnapshot.authRefDigest || "") === expectedAuthDigest
    );
    if (reqOp === "approve" && String(t.purpose || "") !== "approval") deny("Connection-Isolation Gate: GitHub approval requires an approval binding (connection-binding-unauthorized-operation).");
    if (owner && owner.toLowerCase() !== String(t.account || "").toLowerCase()) deny("Connection-Isolation Gate: GitHub owner mismatch (connection-target-verification-failed).");
    if (repo && repo.toLowerCase() !== String(t.repository || "").toLowerCase() && repo.toLowerCase() !== expectedSlug.toLowerCase()) deny("Connection-Isolation Gate: GitHub repository mismatch (connection-target-verification-failed).");
    if (["write", "approve", "notify"].includes(reqOp) && (!owner || !repo) && !hasPinnedTarget) {
      deny(`Connection-Isolation Gate: GitHub tool \x27${topToolName}\x27 cannot prove exact \x27${expectedSlug}\x27 target identity for operation \x27${reqOp}\x27 (connection-target-verification-failed).`);
    }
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
  } else if (["custom-connector", "generic-mcp", "reference-mock"].includes(provider)) {
    for (const key of Object.keys(t)) {
      if (args[key] !== undefined && String(args[key]) !== String(t[key])) {
        deny(`Connection-Isolation Gate: provider \x27${provider}\x27 tool \x27${topToolName}\x27 target.${key} mismatch (connection-target-verification-failed).`);
      }
    }
  }
  allow();
}
if (parsedToolArgs.error) deny(parsedToolArgs.error);
const dispatches = Array.isArray(args.tasks) ? args.tasks : (Array.isArray(args.dispatches) ? args.dispatches : [args]);
let squadDispatchEvaluated = false;
let squadSessionMarked = false;
for (const d of dispatches) {
  if (!d || typeof d !== "object") continue;
  const agent = String(d.agent_type || d.subagent_type || d.agent || d.name || "");
  if (!agent) {
    if (isSquadManagedContext(cwd, data)) deny("dispatch-guards: task call is missing agent_type or agentName.");
    continue;
  }
  if (!squadSessionMarked && isSquadAgent(agent)) {
    // A dispatch of a Squad agent is an unambiguous Squad signal for this session.
    writeSquadSessionMarker(getLeaseRoot(), String(data.sessionId || data.session_id || "").trim(), "task-dispatch");
    squadSessionMarked = true;
  }
  if (!isSquadAgent(agent) && !isSquadManagedContext(cwd, data)) continue;
  squadDispatchEvaluated = true;
  if (/scribe/i.test(agent)) continue;
  const promptText = String(d.prompt || "");
  const trackerWrite = /\b(?:create|push|apply|sync)\b/i.test(promptText) &&
    /\b(?:work items?|jira(?: issues?| tickets?)?|github issues?|azure devops|ado|issue tracker|backlog handoff)\b/i.test(promptText) &&
    !/\b(?:not|never|without)\s+(?:\w+\s+){0,2}(?:create|push|apply|sync)\b/i.test(promptText);
  if (trackerWrite &&
      !/^(?:Squad Scribe|hve-squad:squad-scribe)$/i.test(agent) &&
      !/^(?:Squad Backlog Executor|hve-squad:squad-backlog-executor)$/i.test(agent)) {
    deny("Tracker-Write Gate: only Squad Backlog Executor may perform a tracker write, with recorded approval.");
  }
  const dispatchProvider = providerFromDispatch(agent, d);
  const dispatchOperation = operationFromDispatch(d);
  const hasDispatchConnectionContext = Boolean(
    d.connectionBindingId || d.connectionBinding || (d.provider && dispatchProvider) ||
    /\b(?:binding|connectionBinding|connectionBindingId)\s*=/i.test(promptText)
  );
  const rootMatch = promptText.match(/\.copilot-tracking[\\/]+squad(?:[\\/]+members[\\/]+[A-Za-z0-9._-]+)?/);
  const rootDir = rootMatch ? path.resolve(cwd, rootMatch[0]) : squadBase;
  const candidates = Array.from(new Set([
    path.join(rootDir, "connections.json"),
    path.join(squadBase, "connections.json"),
    path.join(squadBase, "workspace-connections.json"),
  ])).filter((p) => fs.existsSync(p));
  if (candidates.length === 0) {
    if (externalRe.test(agent) && ["write", "approve", "notify"].includes(dispatchOperation)) {
      stopForSetup(data, dispatchProvider, dispatchOperation, agent, d);
    }
    continue;
  }
  if (!externalRe.test(agent) && !hasDispatchConnectionContext) continue;
  const allBindings = readAllBindings(candidates);
  const providerBindings = allBindings.filter((b) => !dispatchProvider || String(b.provider || "") === dispatchProvider);
  if (externalRe.test(agent) && providerBindings.length === 0 && ["write", "approve", "notify"].includes(dispatchOperation)) {
    stopForSetup(data, dispatchProvider, dispatchOperation, agent, d);
  }
  const snapMatch = promptText.match(/\b(?:binding|connectionBinding|connectionBindingId)=([a-z0-9]+(?:-[a-z0-9]+)*)\b/i);
  const dispatchSnapshot = d.connectionSnapshot && typeof d.connectionSnapshot === "object" ? d.connectionSnapshot : null;
  const bindingClaims = [
    d.connectionBindingId,
    d.connectionBinding,
    snapMatch ? snapMatch[1] : "",
    dispatchSnapshot ? dispatchSnapshot.bindingId : "",
    data.connectionBindingId || data.bindingId || process.env.HVE_SQUAD_CONNECTION_BINDING || "",
  ].map((value) => String(value || "").trim()).filter(Boolean);
  const uniqueBindingClaims = Array.from(new Set(bindingClaims));
  if (uniqueBindingClaims.length > 1) {
    deny(`Connection-Isolation Gate (connection-identity-drift): conflicting dispatch binding identities \x27${uniqueBindingClaims.join(", ")}\x27.`);
  }
  let boundId = uniqueBindingClaims[0] || "";
  const active = providerBindings.filter((b) => !b.status || b.status === "active");
  const pending = providerBindings.filter((b) => b.status === "target-specific-pending-298" || b.status === "pending-connection-binding-298");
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
      if (["write", "approve", "notify"].includes(dispatchOperation)) stopForSetup(data, dispatchProvider, dispatchOperation, agent, d);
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
    if (dispatchSnapshot) {
      if (!snapshotIdentityMatches(dispatchSnapshot, selB, taskSession)) {
        deny(`Connection-Isolation Gate (connection-identity-drift): dispatch snapshot does not match binding \x27${boundId}\x27.`);
      }
      if (d.expectedConnectionSnapshotHash &&
          String(d.expectedConnectionSnapshotHash) !== String(dispatchSnapshot.snapshotHash || "")) {
        deny("Connection-Isolation Gate (connection-identity-drift): expectedConnectionSnapshotHash does not match the dispatch snapshot.");
      }
    } else if (d.expectedConnectionSnapshotHash) {
      deny("Connection-Isolation Gate (connection-identity-drift): expectedConnectionSnapshotHash was supplied without a dispatch snapshot.");
    }
    if (dispatchProvider && String(selB.provider || "") !== dispatchProvider) {
      deny(`Connection-Isolation Gate: dispatch connection binding \x27${boundId}\x27 targets provider \x27${selB.provider}\x27, not \x27${dispatchProvider}\x27 (connection-binding-not-found).`);
    }
    let dispatchRole = inferDispatchRole(agent);
    const mappedDispatchRole = dispatchRole;
    for (const field of ["role", "targetRole", "target_role"]) {
      if (typeof d[field] === "string" && d[field].trim()) {
        const claimedRole = d[field].trim();
        if (mappedDispatchRole && normalizeRole(claimedRole) !== normalizeRole(mappedDispatchRole)) {
          deny(`Connection-Isolation Gate (connection-binding-unauthorized-role): dispatch metadata role \x27${claimedRole}\x27 conflicts with agent-derived role \x27${mappedDispatchRole}\x27.`);
        }
        dispatchRole = claimedRole;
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
    const dispatchAllowedOps = Array.isArray(selB.allowedOperations) ? selB.allowedOperations.map(String) : [];
    if (dispatchAllowedOps.length > 0 && !dispatchAllowedOps.includes(dispatchOperation)) {
      deny(`Connection-Isolation Gate: dispatch requires operation \x27${dispatchOperation}\x27, which is not allowed by binding \x27${boundId}\x27 (connection-binding-unauthorized-operation).`);
    }
    const isoMode = String(selB.isolationMode || "strict");
    if (isoMode === "legacy-single-target" && ["write", "approve", "notify"].includes(dispatchOperation)) {
      deny(`Connection-Isolation Gate: mutating dispatch operation \x27${dispatchOperation}\x27 is blocked under legacy-single-target mode (connection-isolation-unavailable).`);
    }
    const hp = checkHostProof();
    if (hp.provided && !hp.verified) {
      stopForIsolation(boundId, agent);
    }
    const boundLeases = getActiveLeases(getLeaseRoot()).filter((l) => String(l.bindingId || "") === boundId);
    for (const ml of boundLeases) checkLeaseDrift(selB, ml);
    const leases = boundLeases.filter((l) => taskSession && String(l.sessionId || "") === taskSession);
    if (isoMode === "strict" && !hp.verified && leases.length === 0) {
      stopForIsolation(boundId, agent);
    }
  }
}
if (squadDispatchEvaluated) allow();
noDecision();
' 2>&1)"; then
        printf '%s\n' "$node_output"
        exit 0
    fi
    printf '%s\n' '{"permissionDecision":"deny","permissionDecisionReason":"dispatch-guards: Node hook evaluation failed before producing a valid decision."}'
    exit 0
fi

# Neither runtime is available. The pre-check above already returned no decision for every call
# without a Squad signal, so this call may be Squad-managed and cannot be evaluated: fail closed.
printf '%s\n' '{"permissionDecision":"deny","permissionDecisionReason":"dispatch-guards: neither pwsh nor node is available to evaluate this possibly Squad-managed preToolUse call. Install PowerShell 7.4 or later, or expose the packaged Node runtime, then re-run. Calls outside Squad are not affected."}'
