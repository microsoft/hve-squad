---
bump: patch
type: Fixed
---

- **PowerShell and Bash tool calls were blocked in GitHub Copilot App on Windows with `connection-member-context-invalid`.** Normalized Win32 verbatim `\\?\` and `\\?\UNC\` `cwd` paths across the PowerShell plugin hooks (`scripts/plugin-hooks/impactful-action-gate.ps1`, `scripts/plugin-hooks/notification-audit.ps1`, `scripts/plugin-hooks/session-start-check.ps1`, and `scripts/plugin-hooks/dispatch-guards.ps1`) so Windows PowerShell 5.1 `Join-Path` calls succeed, and added regression tests in `tests/tier0/ConnectionIsolation.Tests.ps1`.
