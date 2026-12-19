---
description: "Routes artifact-source configuration to the cold setup skill and preserves the existing agent path for non-artifact connections."
agent: Squad Connection Setup
argument-hint: "[request=...] [scope=workspace|squad|member] [provider=...] [bindingId=...] [memberName=...]"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad Connection Setup

## Inputs

* `${input:request}` (Optional): The connection or imported binding reference the user wants to configure. Continue from conversation context when omitted.
* `${input:scope}` (Optional): `workspace`, `squad`, or `member`.
* `${input:provider}` (Optional): Provider identifier when already known.
* `${input:bindingId}` (Optional): Exact imported ID or proposed lower-kebab binding ID.
* `${input:memberName}` (Optional): Lower-kebab federation member name for member scope.

## Requirements

1. If the request is about artifact learning sources, read sets, or an exact
   learning collection/route, invoke the installed
   `squad-artifact-connection-setup` skill directly; for named read-set
   editing or explicit browse also use `squad-learning-read-sources`.
   Supplied scope/provider/bindingId/memberName are hints to validate,
   not proof of permission or an approval. Do not route this artifact
   path through the non-artifact agent's v1 writer or replay a prior flag.
2. Otherwise pass supplied inputs to Squad Connection Setup without asking
   for known values again. Preserve its existing non-artifact
   workspace/squad/member binding and connector flow.
3. Let the non-artifact agent discover existing connection documents,
   gather missing target and authorization decisions, preview the
   deterministic script receipt, and stop for explicit confirmation
   before writing. Artifact setup uses its own closed v2 preview and
   local CAS confirmation, never an ambient host/provider action.
4. Never request or place a raw credential in arguments, transport JSON,
   documentation, or state. Setup requires no user-run scripts, install
   or provider connection; configuration is not verification.
