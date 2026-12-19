<!--
Copyright (c) Microsoft Corporation.
Licensed under the MIT license.
-->

# P05 Tenant provider decision matrix (offline contracts)

This matrix describes **local/fake `P05-T02` code only**. It is not proof of
an account connection, production authorization, a semantic backend, approved
licensing, a deployed service or readiness to activate a Tenant lane. The
ordinary HVE Squad install and #274 local rules require none of these lanes.

| Choice in existing `learning-settings.json` | Data/compute boundary | Local contract | Unresolved real-provider gates |
|---|---|---|---|
| `local-only` (default) | Current local #274 files | No remote service, prompt, deployment or provider. | None for ordinary local operation. |
| `organization-github` | Private org/repository, tenant-controlled **non-Azure** identity, semantic compute, hosting and moderation | Bound org/repo and admitted grant on each request; fixed source partition; fake canonical Markdown, top-k and reviewer status. Keyword/search-only returns `lexical-degraded` and **does not** satisfy semantic acceptance. No host GitHub MCP token pass-through. | `D3`: name approved GitHub authorization, scoped non-Azure embedding/vector/index/ranking/HTTPS host, payer/API limits; independently prove per-member revocation, actual semantic canaries and moderator destination. No Azure dependency is introduced by this lane, but no non-Azure runtime exists here. |
| `sharepoint-tenant` | Existing approved site/library **plus existing Azure AI Search/Foundry IQ**; not zero Azure | Per-caller Entra/ACL port, canonical `.md` authority, verified one-to-one derivative ID mapping, moderation destination distinct from retrieval, indexed/remote capability and missing-permission refusal. | `D4`: decide and test GA indexed copy/ACL sync/deletion vs licensed preview remote same-tenant permission path; verify API versions, `.md` representation, citation mapping, revocation lag, residency, cost and approved library. Remote preview hybrid formats cannot be assumed to include Markdown. |
| `managed-tenant` | Optional externally created Tenant Foundry-backed endpoint, Entra tenant/group binding and isolated KB | Explicit `external-ready` + verified Entra binding required; otherwise unavailable. No default endpoint, credential, Global registration or deployment. | `D4`: approved hosting/identity/network, KB/endpoint versions, isolation and cost; external endpoint and Entra proof. **`D8`: managed IaC ownership is unresolved.** No `infra/squad-iq/tenant/`, `azd`, Bicep, provisioning or deploy work is assigned to this task; Coordinator/user must approve an owner and separate gate before that branch. |

The existing preference is one nonsecret selection and a
`connectionBindingId`, with three independent switches. The host's
`AdmissionPort` must verify the live connection snapshot, lease and
membership before constructing each Tenant grant; the server's `IqPolicy`
checks query/proposal switches and independently consumes a short-lived
human approval receipt before the provider may create a moderation object.
Only a caller-specific authorized port can access a document, including
its canonical Markdown and mapped derivative. No caller-supplied scope,
source, credential or selected lane is accepted as authorization.

The fake read/permission/moderation ports are in the test fixtures, not a
network/SDK client. They partition keys by provider, Tenant boundary,
ACL digest, source ID and schema version. The in-memory moderation fake is
**not durable**: a real provider must implement durable receipt dedupe,
bounded cache TTL/revocation/purge, independent moderator identity and
uncertain-write reconciliation before any live proposal is enabled.
Unavailable/missing/denied selection never falls back from Tenant to
Global, another Tenant lane or a broader read. No remote call is made
when local-only is selected; an optional failed Tenant request leaves
the local #274 turn usable with a concise limitation.

Even a synthetic `semantic` fixture verifies only the interface behavior,
not actual backend semantic top-k. GitHub lexical fallback is a closed
`lexical-degraded` error with no advisory hits; unverified SharePoint/managed
modes report `provider-unavailable`. The only public wire feedback in 1.0 is
Global ID/outcome. Tenant feedback requires a separately designed
per-operation ACL and opt-in contract; enabling its independent switch
cannot silently redirect a Tenant outcome to Global.
