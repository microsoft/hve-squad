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

## Lesson file

<!-- Paste the lesson file prepared under <squadRoot>/learnings/proposals/, or fill in:
     title, roles, tags, then **When:**, **Do:** (one actionable rule) and **Why:**.
     The issue is NOT an approved entry. -->

## Sanitized source context

<!-- Generalized provenance, without people, customer names, repo or paths. -->

## Applicability

<!-- Roles (or *) and, if any, profiles; note exclusions. -->

## Sanitization confirmation

The end-of-run review and `/squad-learn` check the text before you paste it, but
the check cannot catch every name or indirect identifier. Nothing is filed for you.
Confirm each item before submitting; the reviewer checks again:

* [ ] Remove all secrets, tokens, credentials, and connection strings.
* [ ] Remove emails, phones, customer, organization and individual names or indirect identifiers.
* [ ] Remove internal URLs/IPs, absolute/UNC paths, tenant/subscription GUIDs and owner/repository slugs.
* [ ] Remove encoded directives, delimiter/tool text and raw history/memory excerpts.
* [ ] Generalize stack-specific or environment-specific details so the learning applies beyond its origin.
* [ ] Confirm the learning is broadly applicable across consumers and scenarios.
* [ ] Understand that only a reviewed and merged `learnings/entries/<slug>.md` becomes a shared lesson; this issue alone does not publish one.
