<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# D01 Change Record: Cloud Native blueprint, platform options and scaffold template

Producer: Squad Prompt Engineer (requested model `gemini-4-argon`; the agent self-reported `gpt-5.6-luna`, unverified). Transcribed by the coordinator from the agent's return; the files below were spot-checked on disk.

## Files

| Path | Action | Bytes |
|---|---|---:|
| `squad-src/.github/skills/squad/references/cloud-native-blueprint.md` | created | 51,749 |
| `squad-src/.github/skills/squad/references/cloud-native-platform-options.md` | created | 25,343 |
| `squad-src/.github/skills/azure-scaffold/reusable-cloud-native-cicd.workflow.yml` | created | 20,156 |
| `squad-src/.github/skills/azure-scaffold/SKILL.md` | edited | 14,252 |

## Reported verification

* Action tag SHAs resolved with `gh api`; all four `uses:` pins are 40-char commits.
* `Test-SourceHeaders.ps1` PASS; workflow YAML parses; `zizmor` 1.30.1 reports no findings; `checkov` not installed locally (skipped).
* Zero static-price matches, zero 38-char SHAs, zero scratch notes, zero `secrets: inherit`, zero bare instruction-directory strings.
* `HotFileBudget.Tests.ps1` 5/5; Scribe D7-5 cold core unchanged at 82,241 of 82,243 B.

## Contract for later deliverables

* Pack slug `cloud-native`; Adds (roles): architect, azure-architect, iac-author, modernizer, deployer, azure-diagnose, asbuilt-author, security, supply-chain, vuln-manager; cold guidance `cloud-native-blueprint.md; cloud-native-platform-options.md`; zero registered skills, `hasPreview: false`.
* Docs anchor `#cloud-native-setup`; scaffold template `reusable-cloud-native-cicd.workflow.yml` (consumer path `.github/workflows/reusable-cloud-native-cicd.yml`).
* D6 test work: add the two references (not the workflow) to D7-1, and raise the shipped `*.workflow.yml` count from 5 to 6 in CI-06 and CI-07.
* D2 catalog work: the corrected 40-char `modernize-java` pin, the four awesome-copilot rejections, `docker-build-strategies` as deferred, `azure-compute` kept off the blocklist, and the `roster-catalog.md` "unregistered and unblocked" prose fixed.
* D3 charter work: compact `cloud-native` pointers (500 chars or fewer each), including `squad-cost-manager.agent.md`.
