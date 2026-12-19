// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

import type { Outcome } from "./providers/provider.js";
import type { GlobalGeneration, IndexedGlobalEntry } from "./index-global.js";
import { consumeFakeFeedbackClaim, type FakeFeedbackClaim } from "./feedback-correlation.js";

const WINDOW_MS = 24 * 60 * 60 * 1000;
const STALE_MS = 90 * 24 * 60 * 60 * 1000;
const OUTCOMES = new Set<Outcome>(["helpful", "ignored", "overridden", "outdated"]);

// Ephemeral, outcome-only fake central state; no transport, principal, phase,
// prompt or content is ever recorded. No events from while it was off are
// queued. It cannot change index/corpus/authorization or local precedence.
export class LocalOutcomeRankStore {
  private enabled = false;
  private readonly outcomes = new Map<string, Map<Outcome, number>>();
  private readonly quarantine = new Map<string, number>();
  setOptIn(enabled: boolean) {
    this.enabled = enabled;
    if (!enabled) { this.outcomes.clear(); this.quarantine.clear(); }
  }
  private current(entry: IndexedGlobalEntry, now: number) {
    return Date.parse(`${entry.last_verified}T00:00:00Z`) >= now - STALE_MS;
  }
  private expire(now: number) {
    for (const [id, seen] of this.outcomes) {
      for (const [kind, at] of seen) if (at + WINDOW_MS <= now) seen.delete(kind);
      if (!seen.size) this.outcomes.delete(id);
    }
    for (const [id, until] of this.quarantine) if (until <= now) this.quarantine.delete(id);
  }
  feedback(claim: FakeFeedbackClaim, generation: GlobalGeneration | null,
    now = Date.now()): "recorded" | "duplicate" | "unknown" {
    if (!claim || !consumeFakeFeedbackClaim(claim)) return "unknown";
    const { learningId, outcome } = claim;
    if (!this.enabled || !Number.isSafeInteger(now) || !OUTCOMES.has(outcome) ||
      !/^SL-[0-9a-f]{32}$/.test(learningId) || !generation ||
      generation.deletedIds.includes(learningId) || generation.tombstones.includes(learningId)) return "unknown";
    const entry = generation.entries.find(item => item.id === learningId);
    if (!entry || !this.current(entry, now)) return "unknown";
    this.expire(now);
    const seen = this.outcomes.get(learningId);
    if (seen?.has(outcome)) return "duplicate";
    if (!seen && this.outcomes.size >= 4096) return "unknown";
    // Conflicting evidence within a window is an anomaly, not a vote. Keep
    // only bounded opaque IDs and expiry; no identity or raw evidence.
    if (seen?.size && (outcome === "helpful" || seen.has("helpful"))) {
      this.quarantine.set(learningId, now + WINDOW_MS);
    }
    (seen ?? this.outcomes.set(learningId, new Map()).get(learningId)!).set(outcome, now);
    return "recorded";
  }
  adjustment(entry: IndexedGlobalEntry, now = Date.now()) {
    if (!this.enabled || !this.current(entry, now)) return 0;
    this.expire(now);
    if (this.quarantine.has(entry.id)) return 0;
    // Local/fake overt helpful signal is capped at +0.08; inferred outcomes
    // carry zero weight pending D5. No negative drift may suppress governance
    // rules. Expiry and opt-out reverse every adjustment.
    return this.outcomes.get(entry.id)?.has("helpful") ? 0.08 : 0;
  }
  get size() { return this.outcomes.size; }
  get quarantined() { return this.quarantine.size; }
}
