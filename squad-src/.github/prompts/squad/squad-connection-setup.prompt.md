---
description: "Starts Squad Connection Setup to gather, preview, confirm, and deterministically apply one external connection binding at a time."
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

1. Pass supplied inputs to Squad Connection Setup without asking for known values again.
2. Let the agent discover existing connection documents, gather missing target and authorization decisions, preview the deterministic script receipt, and stop for explicit confirmation before writing.
3. Never request or place a raw credential in arguments, transport JSON, documentation, or state.
4. Use the hook's provider, operation, and safe target hints when setup starts from a blocked Squad write, but do not retry or mutate the original tool call.
5. Reuse an already valid exact binding. If the remaining blocker is host isolation, report that capability gap instead of requesting another connection file.
