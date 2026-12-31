#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT

# preToolUse (matcher: create|edit) - squad-state append-only guard, active only in Squad sessions.
# It denies a full overwrite, via create, of an append-only squad-state file and never grants
# permission: every other call gets no decision, so the host's normal permission prompts apply.
# This hook cannot verify caller identity.
set -uo pipefail

input="$(cat)"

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

# Undo JSON escaping, including a toolArgs sent as a JSON string, and use "/" separators.
scan="$(tr '\r\n' '  ' <<<"$input" | sed -E 's/\\"/"/g; s/\\+/\//g')"
field() {
    grep -oE "\"($1)\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" <<<"$scan" | head -1 | sed -E 's/^[^:]*:[[:space:]]*"//; s/"$//'
}
tool_name="$(field 'toolName|tool_name')"
target="$(field 'path|filePath|file_path')"
append_only='(^|/)\.copilot-tracking/squad/([^/]+/)*((decisions|notifications|federation)\.md|history/[^/]+\.md)$'

if [ "$tool_name" = "create" ] && [[ "$target" =~ $append_only ]]; then
    file="$target"
    case "$file" in
        /* | [A-Za-z]:/*) ;;
        *) file="$(field 'cwd')/$file" ;;
    esac
    if [ -f "$file" ] &&
        ! grep -Eq '"(squadManaged|squad_managed)"[[:space:]]*:[[:space:]]*false' <<<"$scan" &&
        squad_hook_candidate "$input"; then
        printf '{"permissionDecision":"deny","permissionDecisionReason":"squad-state append-only guard: %s already exists and is an append-only squad-state file (decisions.md, notifications.md, federation.md, or a history/*.md file). A full overwrite via the create tool is denied; append to the end of the file instead. Note: this hook cannot verify the calling agent is the Squad Scribe (preToolUse payloads carry no caller identity)."}\n' "$target"
        exit 0
    fi
fi

printf '%s\n' '{}'
