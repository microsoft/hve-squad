#!/usr/bin/env bash
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
set -uo pipefail

input="$(cat)"

# Scanned fields: response (camelCase) or last_assistant_message (VS Code compatible format) -
# both are plain text inside the JSON payload, so a raw pattern match over the whole payload
# covers either without needing to extract the field first.
pattern='Verdict:[[:space:]]*Stop|Risk:[[:space:]]*High|compliance violation|irreversible'

scope="unmanaged"
if command -v node >/dev/null 2>&1; then
  if node_scope="$(printf '%s' "$input" | node -e '
  const fs = require("node:fs");
  let data = {};
  try { data = JSON.parse(fs.readFileSync(0, "utf8")); } catch {}
  let managed = false;
  if (Object.prototype.hasOwnProperty.call(data, "squadManaged") || Object.prototype.hasOwnProperty.call(data, "squad_managed")) {
    managed = Boolean(data.squadManaged ?? data.squad_managed);
  } else {
    let agent = "";
    for (const key of ["agent_type", "agentType", "subagent_type", "subagentType", "agent_name", "agentName"]) {
      if (typeof data[key] === "string" && data[key].trim()) { agent = data[key].trim(); break; }
    }
    managed = /^hve-squad:/i.test(agent) ||
      /^squad(?:$|[-_: ].*)/i.test(agent) ||
      /^(?:ADO|GitHub|Jira) Backlog Executor$/i.test(agent) ||
      Boolean(String(data.squadRoot || data.squad_root || "").trim()) ||
      Boolean(data.connectionSnapshot && typeof data.connectionSnapshot === "object") ||
      Boolean(String(data.connectionBindingId || data.connection_binding_id || data.bindingId || "").trim()) ||
      Boolean(process.env.HVE_SQUAD_SESSION_ID || process.env.HVE_SQUAD_CONNECTION_BINDING);
  }
  process.stdout.write(managed ? "managed" : "unmanaged");
' 2>/dev/null)"; then
    scope="$node_scope"
  else
    printf '%s\n' '{"decision":"block","reason":"Autonomous-loop escalation hook runtime failed before Squad ownership could be established."}'
    exit 0
  fi
elif [ -n "${HVE_SQUAD_SESSION_ID:-}" ] || [ -n "${HVE_SQUAD_CONNECTION_BINDING:-}" ] || [ -n "${HVE_SQUAD_SQUAD_ROOT:-}" ] ||
  printf '%s' "$input" | grep -Eiq '"squadManaged"[[:space:]]*:[[:space:]]*true|"squad_managed"[[:space:]]*:[[:space:]]*true|"(agent_type|agentType|subagent_type|subagentType|agent_name|agentName)"[[:space:]]*:[[:space:]]*"(hve-squad:|Squad[ :_-]|ADO Backlog Executor|GitHub Backlog Executor|Jira Backlog Executor)|"(squadRoot|squad_root|connectionBindingId|connection_binding_id|bindingId|leaseRoot)"[[:space:]]*:|"connectionSnapshot"[[:space:]]*:'; then
  scope="managed"
fi

if [ "$scope" != "managed" ]; then
  printf '%s\n' '{"decision":"allow"}'
elif printf '%s' "$input" | grep -Eiq "$pattern"; then
  printf '%s\n' '{"decision":"block","reason":"Autonomous-loop mandatory escalation (squad-autonomous.instructions.md): this dispatch'\''s response contains a Stop verdict, a Risk: High finding, a compliance violation, or an irreversible-write statement. Do not continue the loop silently - stop and escalate to the user through the coordinator instead of proceeding to the next cycle."}'
else
  printf '%s\n' '{"decision":"allow"}'
fi
