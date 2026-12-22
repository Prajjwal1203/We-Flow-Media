---
paths:
  - "src/server/ai/**"
  - "src/server/ask/**"
  - "tests/evals/**"
---
# AI layer rules

Spec: AI-02 (gateway), AI-03 (provider rules), AI-05 (budgets), AI-08 (task registry), AI-10 (safety), AI-12 (evals), PR-00 (shared prompt rules).

- Every LLM call goes through `runTask()` or the Ask agent loop. Provider SDKs are imported only in `src/server/ai/providers/`.
- The client's own key from Vault, never WeFlow's (except the demo tenant and demo bots). Check the budget before the call and record cost after it in `ai_calls`.
- Anthropic requests: no temperature, top_p, top_k or prefill; omit `thinking`; always set `output_config.effort`; read content blocks by type; handle `stop_reason: "refusal"` as `ai_refused`.
- Structured output through `toProviderSchema()`, then zod-validate the result. Schema rules in [AI-08].
- Prompt-cache order: tools, system, company profile block, messages. Nothing per-request in the cached part.
- Untrusted text only inside `untrusted()`. Mask personal IDs before the call ([AI-10]).
- A prompt or schema change bumps the task `version` and needs the eval gate. Ask the project lead before running `pnpm eval` (real money).
- Unit tests use `providers/fake.ts`. Never a real key in tests or CI.
