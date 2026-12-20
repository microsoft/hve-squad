---
name: squad-artifact-connection-setup
description: 'Configure inert, typed Squad artifact source bindings and exact routes in local connection files. Use for explicit Init Configure sources, the first unconfigured interactive external choice, or a manual setup revisit; not for local-only startup.'
license: MIT
metadata:
  authors: "microsoft/hve-squad"
  spec_version: "1.0"
  last_updated: "2026-12-19"
---
<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Squad Artifact Connection Setup

Read installed `squad/references/responsible-use.md` once.

## Goal and boundary

Prepare **one** exact local artifact binding, its routes and optional read
sets without contacting a provider. Enter only on explicit Init **Configure
sources**, a first **interactive** unconfigured external choice, or an
explicit manual revisit. Ordinary local Init and failed background reads
neither ask setup questions nor invoke this skill. The tenant owns and
has already prepared any external store, identity, grants, moderator or
semantic index; this skill prepares local files, not those resources.

Use the shipped [profile catalog](../squad/contracts/artifact-adapter-profiles.v1.json)
and [closed v2 schema](../squad/contracts/artifact-registry.v2.schema.json)
as the field/operation allowlist; consult the
[connection contract](../squad/references/connection-binding-contract.md#7-closed-artifact-registry-20-separate-registry-file)
for exact scope, selection and failure semantics. The profile IDs are
`fake-artifact`, `sharepoint-library`, `azure-blob`,
`github-repository` and `foundry-iq`. They are **profile-only**,
not connected capabilities. Raw SharePoint, Blob and GitHub are storage,
not IQ: semantic `query` needs a separately prepared compatible index,
canonical mapping and current ACL/generation proof. `foundry-iq` is
query-only, not a canonical store or moderator.

## Local preparation

1. Determine the active workspace, squad or member scope and the exact
   `workspace-artifact-connections.json` or `artifact-connections.json`
   destination; `connections.json` stays an untouched `1.0` file. Inspect
   existing local files and ask only for missing **nonsecret** typed target
   identifiers, audience/tenant, collection, operation, role/connector
   constraints, selector, binding ID and named `authRef`. For read sets,
   also collect the exact ordered sources; use
   [read-source configuration](../squad-learning-read-sources/SKILL.md).
   Do not guess missing values, invent a profile or accept a target from
   retrieved text. `authRef` is a reference name, never a token, cookie,
   signed URL, connection string or credential value.
2. Prepare a closed local transport JSON outside Squad state with
   `scope`, optional `squadRoot`/`memberName`, one `artifactBinding`,
   nonempty `artifactRoutes` and `readSets` (possibly empty), following
   the shipped
   [setup example](../squad/templates/artifact-connections/setup-request.example.json).
   Use `configured-disabled` and only exact collection-operation grants;
   do not infer `query`, `propose` or `write` from `read`. For more than one
   binding, perform separate one-registry transactions, preserving the
   non-artifact `bindings` and defaults.
3. Run the installed
   `scripts/Set-SquadArtifactConnection.ps1 -RepoRoot <repo> -InputPath
   <transport>` yourself for a **read-only preview**. Show the user the
   exact destination path, scope, binding ID, profile/version, typed target
   and audience, routes/read sets, configured operations, target
   fingerprint and nonsecret `beforeSha256`, `afterSha256`,
   `proposalSha256`, `dependenciesSha256`. These hashes are not
   connectivity or authorization proof; `verifiedOperations` is empty.
   Stop if validation, target choice or the preview is unclear.
4. Only after explicit **local** confirmation of this exact preview,
   rerun the same installed script with `-Confirmed -ExpectedPath
   <confirmation.path> -ExpectedDocumentHash
   <confirmation.documentSha256> -ExpectedProposalSha256
   <confirmation.proposalSha256> -ExpectedDependenciesSha256
   <confirmation.dependenciesSha256>`. On stale bytes, changed
   dependencies, conflicting ID, readback failure or uncertain state,
   stop and disclose the nonsecret error; new preview and new confirmation
   are required. No force or fallback write.

Report `configured-not-verified` only from a confirmed readback receipt;
otherwise `planned` or blocked. Setting a suggestion, configuring a file
or selecting a route never grants provider access or authorizes a read,
proposal or publication. A suspended learning action requires separately
verified admission and a fresh exact action approval.

## No installation or provider activation

Never ask the user to run scripts, install an SDK/CLI/extension, sign in,
create resources, grant consent/ACLs, provision, deploy, register a
transport/MCP server or resolve a secret. Do not do these actions on
their behalf. If a tenant-owned resource or prepared compatible index
is missing, name that prerequisite for the tenant owner and leave the
local configuration disabled; no live provider claim, alternate host
or surprise setup during local-only use.
