// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.

export const ERROR_CODES = [
  "invalid-input", "unsafe-input", "unauthorized", "scope-unavailable",
  "binding-invalid", "isolation-unavailable", "approval-required",
  "approval-invalid", "approval-expired", "feedback-disabled",
  "unknown-learning", "invalid-result", "budget-exceeded",
  "deadline-exceeded", "provider-unavailable", "operation-uncertain",
  "lexical-degraded"
] as const;

export type ErrorCode = typeof ERROR_CODES[number];

export class IqError extends Error {
  constructor(readonly code: ErrorCode) {
    super(code); // Never include untrusted input or provider exception text.
  }
}

export function errorResult(cause: unknown, fallback: ErrorCode) {
  const code = cause instanceof IqError ? cause.code : fallback;
  return {
    isError: true as const,
    content: [{ type: "text" as const, text: JSON.stringify({ schemaVersion: "1.0", code }) }]
  };
}
