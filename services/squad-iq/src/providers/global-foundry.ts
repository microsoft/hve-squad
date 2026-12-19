// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import { IqError } from "../errors.js";
import type { GlobalGeneration, GlobalIndexSink, IndexedGlobalEntry } from "../index-global.js";
import type { LocalModerationQueue } from "../moderation.js";
import type { LocalOutcomeRankStore } from "../ranking.js";
import type { ApprovedHit, Proposal, ProviderPort, Query, QueryContext } from "./provider.js";
import type { FakeFeedbackClaim } from "../feedback-correlation.js";

// Retrieval is an injected, strictly local fake. It returns IDs/scores only:
// never trust a retrieved extract as the corpus authority. A real Foundry IQ
// Search index/KB, API version, identity and costs are NOT configured here.
export interface GlobalReadPort {
  retrieve(query: Query, generation: GlobalGeneration, signal: AbortSignal):
    Promise<ReadonlyArray<{ learningId: string; nativeScore: number }>>;
}

export class LocalFakeGlobalRead implements GlobalReadPort {
  calls = 0;
  candidates: Array<{ learningId: string; nativeScore: number }> = [];
  async retrieve(_query: Query, _generation: GlobalGeneration, signal: AbortSignal) {
    this.calls++;
    if (signal.aborted) throw new IqError("deadline-exceeded");
    return this.candidates;
  }
}

export class GlobalFoundryAdapter implements ProviderPort {
  constructor(private readonly index: GlobalIndexSink, private readonly read: GlobalReadPort,
    private readonly moderation: LocalModerationQueue, private readonly ranking: LocalOutcomeRankStore) {}

  async query(query: Query, context: QueryContext, signal: AbortSignal): Promise<ApprovedHit[]> {
    if (query.scope !== "global" || context.tenant !== null ||
      context.snapshot.targetScope !== "global") throw new IqError("scope-unavailable");
    const generation = this.index.current();
    if (!generation || signal.aborted) throw new IqError("provider-unavailable");
    // The read port is untrusted: it may supply IDs/scores, never mutate the
    // verified generation used for resolving canonical advisory bytes.
    const found = await this.read.retrieve(query, structuredClone(generation), signal);
    if (signal.aborted || !Array.isArray(found) || found.length > 10) throw new IqError("invalid-result");
    const seen = new Set<string>();
    const ranked: Array<{ entry: IndexedGlobalEntry; nativeScore: number; score: number }> = [];
    for (const item of found) {
      if (!item || typeof item.learningId !== "string" ||
        !/^SL-[0-9a-f]{32}$/.test(item.learningId) ||
        !Number.isFinite(item.nativeScore) || item.nativeScore < 0 ||
        item.nativeScore > 1 || seen.has(item.learningId)) throw new IqError("invalid-result");
      seen.add(item.learningId);
      const entry = generation.entries.find(candidate => candidate.id === item.learningId);
      if (!entry || generation.tombstones.includes(item.learningId) ||
        generation.deletedIds.includes(item.learningId)) continue;
      ranked.push({
        entry, nativeScore: item.nativeScore,
        score: Math.min(1, item.nativeScore + this.ranking.adjustment(entry))
      });
    }
    ranked.sort((a, b) => b.score - a.score ||
      b.nativeScore - a.nativeScore || (a.entry.id < b.entry.id ? -1 : 1));
    return ranked.slice(0, Math.min(5, query.maxResults)).map(({ entry, score }) => ({
      learningId: entry.id, sourceScope: "global", corpusGenerationDigest: generation.corpusGenerationDigest,
      date_added: entry.date_added, last_verified: entry.last_verified,
      // Heuristic relevance band, never a correctness probability.
      relevanceBand: score >= 0.75 ? "high" : score >= 0.4 ? "medium" : "low",
      advisory: entry.rule, state: "approved"
    }));
  }

  // Policy checks the independent receipt and sanitizes every exact byte
  // before invoking this port; the queue itself cannot merge or index.
  async propose(proposal: Proposal, receiptId: string, context: QueryContext, signal: AbortSignal) {
    if (signal.aborted) throw new IqError("operation-uncertain");
    return this.moderation.submit(proposal, receiptId, context);
  }
  async feedback(claim: FakeFeedbackClaim, signal: AbortSignal) {
    if (signal.aborted) throw new IqError("deadline-exceeded");
    return this.ranking.feedback(claim, this.index.current());
  }
}
