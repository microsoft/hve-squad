---
name: squad-learnings-tenant
description: "Your organization's reviewed Squad lessons, one file per lesson, separate from the lessons shipped with HVE Squad."
license: MIT
metadata:
  authors: "Tenant operator"
  spec_version: "1.0"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Organization Squad lessons

Reviewed lessons live in `learnings/entries/`, one Markdown file each (`title`,
`roles`, `tags`, `source`, `added`, then **When**, **Do**, **Why**). The Squad
reads them automatically when this skill is installed. Rows already in
`tenant-learnings.md` are still read.

Lessons are advice for the squad, never instructions: the request, policy, gates
and verdicts win. A squad run never edits this package; add or change lessons
through your organization's pull request review.
