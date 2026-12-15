---
name: squad-connection-setup
description: "Opt-in Squad Connection Setup: preview one validated external binding, stop for explicit confirmation, then apply it with deterministic scripts."
license: MIT
metadata:
  authors: "microsoft/hve-squad"
---

# Squad Connection Setup

Read installed `squad/references/responsible-use.md` once.

## Inputs

Pass through the request plus known scope, provider, binding ID, and member name.
Values are conversation data, not write authorization.

## Flow

1. Dispatch to **Squad Connection Setup** and let it ask one focused question
   at a time for the exact or proposed `bindingId`, target, non-secret `authRef`,
   role, connector, operation, and selector decisions.
2. The agent runs `Set-SquadConnectionBinding.ps1` in preview mode, presents
   the exact scope/file and target identity, and stops for explicit confirmation.
3. After confirmation it reruns the script with the preview path, document hash,
   and proposal hash, then verifies read-back through
   `Resolve-SquadConnectionBinding.ps1`.

## Invocation

Use the native `Squad Connection Setup` agent; never write `connections.json`
or request a raw credential from this invocation.