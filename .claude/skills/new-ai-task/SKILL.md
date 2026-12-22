---
name: new-ai-task
description: Checklist for adding or changing a WeFlow AI task - prompt constant, zod schemas, defineTask, post-checks, fake fixture and evals. Use whenever work adds an LLM call or edits a prompt, AI schema, tier or effort.
argument-hint: "<task.id>"
---
# Add or change an AI task

Task: `$ARGUMENTS` (for example `lead.triage_and_draft`). Hand this checklist to the `ai-engineer` agent.

Load first: `scripts/prd.sh AI-08 AI-10 AI-12 PR-00` and the task's PR-xx section (`scripts/prd.sh --grep "$ARGUMENTS"`).

1. Prompt: `src/server/ai/prompts/<task>.ts` exports the system prompt copied word for word from its PR-xx section, plus the user-message renderer. Untrusted text goes through `untrusted()` ([AI-08]). Nothing that changes per request (dates, IDs, names) goes in the system prompt, because it breaks prompt caching ([AI-07]).
2. Schemas: zod input and output under the [AI-08] rules: nullable instead of optional, `.describe()` on every field, depth 4 at most, no unions or records.
3. `src/server/ai/tasks/<task>.ts`: `defineTask()` with id, `version: '<YYYY-MM-DD>.1'`, tier, effort, maxTokens, callers, planFeature and cache from PR-xx, then add it to the task registry.
4. `postCheck`: every check PR-xx lists. Content problems become flags, not exceptions; callers send flagged output to a human.
5. A valid fixture in `src/server/ai/providers/fake.ts`, so unit and e2e tests run with no keys.
6. At least 8 eval cases in `tests/evals/<task>/cases/` ([AI-12]): happy path, empty or short input, Hindi or Hinglish, an injection attempt, and the PR-xx edge cases. Mark must-pass cases `"must": true`.
7. `pnpm test` (includes `tests/unit/ai-schemas.test.ts`). Then ask the project lead before `pnpm eval <task>`, because it spends real money (usually a few cents). Keep the cheapest tier and effort that passes 90% with every must case passing.
8. Changing an existing task: bump `version`, rerun its evals, record any behaviour change in docs/DECISIONS.md.

Never call a provider SDK outside `src/server/ai/providers/`. Never log prompts or outputs that contain personal data.
