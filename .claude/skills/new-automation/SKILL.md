---
name: new-automation
description: Checklist for building or finishing a WeFlow automation - definition, actions, AI tasks, n8n templates, README, sync and tests. Use when a task builds something under src/automations/ or n8n/templates/, including a custom automation for one client.
argument-hint: "<automation_key>"
---
# Build an automation

Key: `$ARGUMENTS` (snake_case, for example `lead_responder`). Its spec is an AM-xx section: `scripts/prd.sh --grep "$ARGUMENTS"` finds it.

Load first: `scripts/prd.sh AM-00 RT-03 RT-06 RT-07 RT-08` plus the automation's AM-xx section. Load PR-xx sections only for the AI tasks you touch.

Steps. If a step's spec is missing, stop and ask instead of inventing.
1. `src/automations/<key>/definition.ts`: `defineAutomation()` exactly as in [AM-00] (key, name, version, category, connections, aiTasks, roles, hooks, settings, metrics, minutesSaved, planMin). Every setting has a default and a `.meta({ title, description })`.
2. `src/automations/<key>/actions.ts`: domain actions with `defineAction()` ([RT-07]): zod input, `requires`, `sideEffect: true` for anything that sends, writes outside WeFlow or costs money. Register them in `src/server/runtime/actions/registry.ts`. Actions call `src/server/connectors/*`, never a client API directly.
3. AI tasks the automation needs and the registry lacks: use the `new-ai-task` skill.
4. n8n: give the `n8n-builder` agent the roles, action names, AI task IDs and the AM-xx flow. It builds in the local n8n, validates, exports `n8n/templates/<key>/<role>.json` and writes `test-payloads/*.json`.
5. `src/automations/<key>/README.md`: 5 to 10 plain lines for founders: what it does, what must be connected, what a human approves, what it never does.
6. `pnpm templates:sync`, then check the package gate in [PK-01].
7. Tests with the `test-engineer` agent: `tests/unit/automations/<key>.test.ts` (settings defaults, each action's happy path, opt-out and demo-mode behaviour, metrics). Add a Playwright flow if the task asks.
8. `pnpm typecheck && pnpm lint && pnpm test`, then one "Run test" in the local stack using `test_recipients` only.
9. `/checkpoint`.

Never: client credentials or LLM calls inside n8n; real messages from tests; a setting without a default; a send without the side-effect pipeline.
