// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { mkdir, open, readFile, rename, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve, sep } from "node:path";
import { canonical, proposalDigest } from "./policy.js";
import type { Proposal, QueryContext } from "./providers/provider.js";

type Status = "pending" | "moderated" | "confirmed";
interface LocalProposal {
  schemaVersion: "1.0";
  kind: "fake-local-review-only";
  operationId: string;
  receiptDigest: string;
  proposal: Proposal;
  status: Status;
}
function fail(): never { throw new Error("moderation-uncertain"); }
const receiptPattern = /^[0-9a-f]{32}$/;

// Only the policy's consumed human receipt can reach submit via ProviderPort.
// This adapter is intentionally not an upstream PR/issue writer. The local
// JSON file is a PR-like *review object*, never a canonical entry or index.
export class LocalModerationQueue {
  private readonly root: string;
  constructor(localRoot: string, private readonly destination: string) {
    if (!localRoot || !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(destination)) fail();
    this.root = resolve(localRoot);
    // A fake review can only persist under OS scratch, never under a checked
    // out learnings corpus, candidate staging root or repository directory.
    if (!this.root.startsWith(resolve(tmpdir()) + sep)) fail();
  }
  private path(receiptId: string) {
    if (!receiptPattern.test(receiptId)) fail();
    return join(this.root, `fake-review-${receiptId}.json`);
  }
  private async get(receiptId: string): Promise<LocalProposal | null> {
    let text: string;
    try { text = await readFile(this.path(receiptId), "utf8"); }
    catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw error;
    }
    if (Buffer.byteLength(text, "utf8") > 2048) fail();
    let value: LocalProposal;
    try { value = JSON.parse(text) as LocalProposal; } catch { return fail(); }
    if (text !== `${canonical(value)}\n` || value.schemaVersion !== "1.0" ||
      value.kind !== "fake-local-review-only" || value.operationId !== receiptId ||
      !["pending", "moderated", "confirmed"].includes(value.status) ||
      !Object.keys(value).every(key => ["schemaVersion", "kind", "operationId",
        "receiptDigest", "proposal", "status"].includes(key)) ||
      Object.keys(value).length !== 6) fail();
    return value;
  }
  async submit(proposal: Proposal, receiptId: string, context: QueryContext):
    Promise<{ operationId: string; status: Status }> {
    if (!receiptPattern.test(receiptId) || proposal.scope !== "global" ||
      context.tenant !== null || context.snapshot.targetScope !== "global" ||
      context.snapshot.bindingId !== this.destination) fail();
    const receiptDigest = proposalDigest(proposal, this.destination);
    const existing = await this.get(receiptId);
    if (existing) {
      if (existing.receiptDigest !== receiptDigest ||
        canonical(existing.proposal) !== canonical(proposal)) fail();
      return { operationId: receiptId, status: existing.status };
    }
    const record: LocalProposal = {
      schemaVersion: "1.0", kind: "fake-local-review-only", operationId: receiptId,
      receiptDigest, proposal: structuredClone(proposal), status: "pending"
    };
    await mkdir(this.root, { recursive: true });
    try {
      const handle = await open(this.path(receiptId), "wx", 0o600);
      try { await handle.writeFile(`${canonical(record)}\n`, "utf8"); await handle.sync(); }
      finally { await handle.close(); }
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
      // Another process may still be writing: a partial file fails closed.
      const other = await this.get(receiptId);
      if (!other || other.receiptDigest !== receiptDigest ||
        canonical(other.proposal) !== canonical(proposal)) fail();
      return { operationId: receiptId, status: other.status };
    }
    return { operationId: receiptId, status: "pending" };
  }
  async status(receiptId: string): Promise<Status | null> {
    return (await this.get(receiptId))?.status ?? null;
  }
  // Fake moderator action affects only the local review object. "confirmed"
  // is a review status, not a merge, indexing event or publication receipt.
  async review(receiptId: string, status: Exclude<Status, "pending">) {
    const existing = await this.get(receiptId);
    if (!existing || (existing.status === "confirmed" && status !== "confirmed") ||
      (existing.status === "pending" && status === "confirmed")) fail();
    if (existing.status === status) return;
    const path = this.path(receiptId);
    const temporary = join(this.root, `fake-review-${receiptId}-${process.pid}.tmp`);
    try {
      await writeFile(temporary, `${canonical({ ...existing, status })}\n`, { flag: "wx", mode: 0o600 });
      await rename(temporary, path);
    } catch { return fail(); }
  }
}
