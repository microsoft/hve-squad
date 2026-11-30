# PR #345 review remediation

## Outcome

Remediated every blocker and hardening item in the 2026-11-30 review verdict for
the portable Squad bundle implementation.

## Runtime fixes

* Doctor `template-migration` now preserves the closed connector-manifest
  schema, adds `endpointKind: agent` when missing, and uses the canonical
  per-root writer lock before connector writes.
* Portable exports normalize comma-separated member and connector selections
  under `pwsh -File` and reject unsupported state/dependency policies instead of
  recording silent no-op behavior.
* Bundle inspection detects UNC paths after the first line and rejects every
  non-regular/non-directory POSIX archive mode.
* Connector ownership sidecars resolve only under the repository root.
* Nested repo-owned agent identities are checked consistently during manifest
  and archive validation.
* Unsupported migrations clear receipt-derived no-op status and block import.
* Doctor documentation and the release fragment now describe the exact
  migration scope and use a minor bump.

## Regression coverage

`tests/tier0/PortableSquadBundle.Tests.ps1` now covers the exact reviewed
regressions, including Doctor manifest revalidation, comma-separated multi-value
CLI arguments, line-two UNC paths, FIFO ZIP entries, unsupported policies,
current-directory sidecar decoys, nested duplicate agent identities, and
unsupported migration versus receipt no-op behavior.

Focused validation:

```text
pwsh -NoProfile -Command '$r = Invoke-Pester -Path ''tests/tier0/PortableSquadBundle.Tests.ps1'' -Output Detailed -PassThru; if ($r.FailedCount -gt 0 -or $r.Result -ne ''Passed'') { exit 1 }'
13 passed, 0 failed
```

Requested broad validation:

| Command | Result |
|---|---|
| `npm run docs:test` | 195 passed, 0 failed |
| `pwsh -NoProfile -File scripts/Test-SourceHeaders.ps1` | 442 eligible files passed; 0 failures |
| `pwsh -NoProfile -File tests/tier1/Invoke-Tier1Tests.ps1 -SelfCheck -Output Detailed` | 734 passed, 5 failed; all portable lifecycle cases passed, and the five failures are in untouched model-benchmark original-source verification cases |
| `apm run test` | 2,555 passed, 11 failed, 10 skipped, 57 not run; failures are in untouched exact-decimal/usage/report tests plus the pre-existing `scribe-init.md` 8,060-byte brief-budget case |

No broad failure references a changed portability runtime, Doctor, test, or
release fragment file. The review-delta-owned suite and all five
`PortableSquadLifecycle.Tests.ps1` cases pass.

Behavior IDs `PORT-01` through `PORT-08` are registered in
`tests/squad-behavior-contract.md`.
