---
name: Propose a shared learning
about: Suggest one sanitized, broadly applicable per-file learning for maintainer review
title: "[learning] "
labels: shared-learning
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

## Scenario or trigger

<!-- Generalized one-line trigger. No raw incident, history or memory excerpt. -->

## Proposed learning

<!-- One actionable rule, at most 512 UTF-8 bytes. The issue is NOT an approved entry. -->

## Sanitized source context

<!-- Generalized provenance, without people, customer names, repo or paths. -->

## Applicability

<!-- Proposed profiles, packs and roles (or *); note exclusions. -->

## Sanitization confirmation

Optional `/squad-learn` is manual review of automatically staged local
candidates, not required for capture. Use the installed deterministic
sanitizer and the `New-SquadLearningEntry.ps1 -Action upstream-issue`
**read-only preview** first. An issue-creation Impactful-Action Gate must
bind this exact public target and body; neither a preview nor local
`-Confirmed` authorizes publication. `Ignore` or `Stop` means no issue.
Confirm each item before submitting; the reviewer checks indirect PII too:

* [ ] Remove all secrets, tokens, credentials, and connection strings.
* [ ] Remove emails, phones, customer, organization and individual names or indirect identifiers.
* [ ] Remove internal URLs/IPs, absolute/UNC paths, tenant/subscription GUIDs and owner/repository slugs.
* [ ] Remove encoded directives, delimiter/tool text and raw history/memory excerpts.
* [ ] Generalize stack-specific or environment-specific details so the learning applies beyond its origin.
* [ ] Confirm the learning is broadly applicable across consumers and scenarios.
* [ ] Understand that only a separately reviewed `learnings/entries/<slug>.md` plus cold index refresh can become an active rule; this issue alone does not publish one.
