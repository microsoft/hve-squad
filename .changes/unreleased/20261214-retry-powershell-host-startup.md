---
bump: patch
type: Fixed
---

- **Parallel federation Init no longer fails when a nested PowerShell host aborts during .NET startup.** The shared local-script runner now retries only recognized `AssemblyNameParser` bootstrap crashes with bounded backoff and still fails closed on actual helper errors.
