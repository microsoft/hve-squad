<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# Inert artifact connection preparation

These are **placeholders**, not connected providers, installed clients or
authority to access another corpus. The only configured state is
`configured-not-verified`. The explicit local setup input goes to
`Set-SquadConnectionBinding.ps1`; preview is read-only and apply needs the
exact path, document hash (including `absent`), proposal hash and locked
dependency hash from that preview plus `-Confirmed`. Apply writes only the
separate `artifact-connections.json` (or `workspace-artifact-connections.json`)
beside `connections.json`; the ordinary `connections.json` `1.0` file, its
writer and portable export are never changed. No ordinary Init path
reads these templates. Do not copy tokens, connection strings or signed URLs
into a registry: `authRef` is a host-owned **name**, never a secret value.

The target configurations in `profile-targets.example.json` are illustrative
replacement values. Replace them with identifiers for resources the tenant
already owns; this does not create, discover, verify or contact those resources.
Only the five pinned profiles in
`contracts/artifact-adapter-profiles.v1.json` may be selected. A future
provider needs reviewed schema/profile/operation enrollment and independent
proof; arbitrary strings, logical `serverId`, SDKs, commands, URLs and generic
MCP cannot be used as an adapter.

| Profile | Before a later, separately approved **read-only** verification |
|---|---|
| Local/test | Remain offline. Fake fixtures test authorization, cancellation, stale identity and conditional revision; none demonstrates a live operation. |
| SharePoint library | Pin tenant, Graph cloud/audience, site, library and folder. Establish narrow Selected permission **and** assigned resource, current item ACL, safe redirect handling and version semantics. The library is **storage-only**; IQ/query needs a separately prepared compatible semantic index, canonical Markdown mapping and revocation/deletion proof. |
| Blob | Pin tenant/cloud/HTTPS account host, container and controlled prefix **or** manifest. Establish data-plane permission, isolation independent of the prefix (a prefix is **not an ACL**), and conditional ETag/revision semantics. Raw Blob is **storage-only**, not semantic query or moderation. |
| GitHub | Pin host, repository owner/repository, installation, ref and path. Establish scoped Contents permission and, separately, a protected PR moderator route with its own approval and required action permissions. Repository permission does **not** isolate paths. Raw repository files are **storage-only**; IQ needs a separately prepared index and verified canonical mapping. |
| Foundry/managed | Pin tenant/audience/HTTPS host, immutable KB/index, API revision and **complete reachable source set**. Establish per-principal ACL, current generation, one-to-one canonical mapping and deletion proof. Omitted source parameters or filtered results are **not authorization**. Query does not prove canonical read, propose or write. |

Never infer `read`, `query`, `propose`, status or `write` from another operation.
Saving a proposal destination, folder, prefix, repository or `authRef` does not
grant anyone access, publish a learning, or resume a suspended user action.
Project history has no external operation in this slice.
