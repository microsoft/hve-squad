// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

// Inert host seam: consumes the ordinary JSON dispatch-brief shape and
// inserts only validated advisory data after the already selected local
// learning block. Nothing here registers an MCP tool or creates a transport.
import { queryAdvisory, type AdvisoryPorts, type AdvisoryResult, type QueryHint } from "./client-advisory.js";
import { attestCoordinatorDelivery, correlateTurn, type IqProof, type OutcomeEvidence } from "./feedback-correlation.js";

export type CoordinatorBrief = {
  turn: number;
  iqQueryHint: QueryHint;
  learnings: {
    selected: readonly { id: string; rule: string }[];
  };
};
export type CoordinatorContext = {
  currentRole: string;
  memberKey: string;
  // Host-generalized public task category, never the raw user request.
  taskSummary: string;
  localBlock: string;
};

export async function insertCoordinatorAdvisory(
  brief: CoordinatorBrief, context: CoordinatorContext, ports: AdvisoryPorts,
  observations: readonly OutcomeEvidence[] = []
): Promise<{ text: string; advisory: AdvisoryResult; iqQueryHint: QueryHint; iqProof?: IqProof }> {
  // The actual brief's local selection is authoritative. The caller cannot
  // supply a second corpus or override those rules through remote content.
  const advisory = await queryAdvisory({
    hint: brief.iqQueryHint, currentRole: context.currentRole,
    taskSummary: context.taskSummary, turn: brief.turn, memberKey: context.memberKey,
    localRules: brief.learnings.selected, localBlock: context.localBlock
  }, ports);
  const text = advisory.text ?? context.localBlock;
  const iqProof = correlateTurn(advisory, brief.turn, text, observations);
  attestCoordinatorDelivery(iqProof, advisory);
  // The exact structured artifact hint is private host routing data. It is
  // neither a browse request nor prompt-visible advice or permission.
  const { stack, profile, roles, phase, iqEnabled } = brief.iqQueryHint;
  return {
    text,
    advisory,
    ...(iqProof ? { iqProof } : {}),
    // This projection is produced by verified ports, never supplied by a
    // Coordinator caller; refusal remains none and never broadens scope.
    iqQueryHint: { stack, profile, roles, phase, iqEnabled,
      admittedScope: advisory.admittedScope }
  };
}
