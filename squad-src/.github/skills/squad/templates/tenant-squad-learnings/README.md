---
title: Optional organization learnings pack
description: A small repository for your organization's reviewed squad lessons, usable as a plugin, an APM package or a folder store.
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Organization Squad learnings (optional)

A small repository for your organization's reviewed lessons. Projects can use it
three ways: install it as a Copilot plugin, add it as an APM dependency, or clone
it and connect the lessons folder as a learning store. HVE Squad does not create
the repository, install anything or publish for you.

## Create the package

Create an empty local folder, then run the helper from your installed Squad skill:

```powershell
New-Item -ItemType Directory -Path C:\work\tenant-learnings
pwsh '<squad skill>\scripts\Initialize-SquadLearningsRepo.ps1' -DestinationRoot C:\work\tenant-learnings
```

It writes this layout and never overwrites a different existing file:

```text
README.md
LICENSE.TXT
plugin.json
.github/plugin/plugin.json
.github/plugin/marketplace.json
apm.yml
squad-src/.github/skills/squad-learnings-tenant/SKILL.md
squad-src/.github/skills/squad-learnings-tenant/tenant-learnings.md
squad-src/.github/skills/squad-learnings-tenant/learnings/entries/.gitkeep
```

## Add a lesson

Add one Markdown file per lesson to
`squad-src/.github/skills/squad-learnings-tenant/learnings/entries/`, in the
format described in the Squad skill's `references/learnings.md`:

```markdown
---
title: "Check upload size before saving"
roles: [developer, security]
tags: [upload, security]
source: "Review of an internal project, generalized"
added: 2026-12-23
---

**When:** adding or changing a file upload

**Do:** reject files over 10 MB before writing them to storage

**Why:** A security review required it.
```

Review every lesson in a pull request: no secrets, names, customer details or
internal addresses that the readers should not see. Rows you already have in
`tenant-learnings.md` keep working.

## Use it

Choose one:

* **Plugin:** publish the repository, add it as a marketplace and install
  `squad-learnings-tenant`. The squad finds it among your installed plugins.
* **APM:** pin an exact commit in the consuming project's `apm.yml`:

  ```yaml
  dependencies:
    apm:
      - OWNER/REPOSITORY/squad-src/.github/skills/squad-learnings-tenant#FULL_40_HEX_COMMIT_SHA
  ```

* **Folder store:** clone the repository and connect the lessons folder:

  ```powershell
  pwsh '<squad skill>\scripts\Set-SquadLearningStore.ps1' -Action add -Scope user -Id org-learnings -Type folder -Path C:\src\tenant-learnings\squad-src\.github\skills\squad-learnings-tenant\learnings\entries -Use read,write -Confirmed
  ```

  With `write`, the end-of-run review can save a lesson straight into the clone;
  commit and open a pull request as usual.

Keep the package and skill name `squad-learnings-tenant`, separate from
`hve-squad` and `squad`, so it never overwrites shipped content. Keep the
Microsoft MIT notices on the unmodified scaffold files.
