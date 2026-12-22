# 16 · Claude Code setup for building WeFlow

## [CC-01] Overview and one-time setup

The repo carries its own Claude Code setup, so every session starts with the same rules, helpers and guard rails. The files in this chapter are copies of the real files, kept identical by `node scripts/sync-embeds.mjs` (CI fails if they drift). Edit the real file, then run that script and `scripts/prd.sh --index`.

| Piece | Where | Loaded | Job |
|---|---|---|---|
| Project instructions | `CLAUDE.md` | Every session, always | Short rules, commands, how to work ([CC-07]) |
| Area rules | `.claude/rules/*.md` | Only when Claude touches matching files | Rules for one area: database, runtime, UI, AI, n8n, Brain, connectors, docs ([CC-07]) |
| Skills | `.claude/skills/*/SKILL.md` | Name and description always; body on use | Repeatable procedures: load PRD, checkpoint, new automation, new AI task, deploy ([CC-05]) |
| Subagents | `.claude/agents/*.md` | Description always; prompt only inside the subagent | Specialists with their own context window and model ([CC-03]) |
| Hooks | `.claude/hooks/*.mjs` + `.claude/settings.json` | Run automatically | Session context, compaction guidance, secret and migration protection, formatting, typecheck ([CC-06]) |
| Permissions | `.claude/settings.json` | Always | Allow routine commands, ask before outward or risky ones, deny production database and secrets ([CC-06]) |
| MCP servers | `.mcp.json` | Tools load on demand | Supabase (dev, read-only), n8n-mcp, Context7, Playwright ([CC-04]) |
| Loaders | `scripts/prd.sh`, `scripts/outline.sh`, `docs/prd/INDEX.md`, `docs/CODEMAP.md` | Run by Claude | Load only the part of a file that's needed ([CC-08]) |
| Working memory | `docs/PROGRESS.md`, `docs/DECISIONS.md` | PROGRESS at every session start | Handoff between sessions and after compaction ([CC-08]) |

One-time setup (the project lead, about an hour):
1. Install Node 24, pnpm, Docker Desktop, the Supabase CLI, the GitHub CLI and Claude Code (official installer from code.claude.com). Sign in to Claude Code with the Claude Max account ([CC-02]).
2. Create a private GitHub repo `weflow`, copy this starter pack into it, commit and push.
3. Create the Supabase project `weflow-dev` (free plan, Mumbai). `weflow-prod` comes at go-live ([T-041]).
4. Add to your shell profile (`~/.zshrc` or `~/.bashrc`), then open a new terminal:
   `export SUPABASE_DEV_REF=<dev project ref>` and, after [T-012] gives you a local n8n, `export N8N_DEV_API_KEY=<key from local n8n Settings > n8n API>`.
5. In the repo, run `claude`. Approve the project's MCP servers when asked. Run `/mcp`, pick `supabase` and choose Authenticate (a browser opens; sign in to Supabase and pick the organisation). The URL limits it to the dev project, read-only.
6. Check: `/agents` lists the 8 agents, `/hooks` lists 5 hooks, `scripts/prd.sh --check` passes, and `/context` shows the starting context.
7. Type `Do task T-001`.

## [CC-02] Models, effort and plan

| Who | Model | Effort | Why |
|---|---|---|---|
| Main session (you talk to it) | Opus 5.5: `/model opus` | `medium` (the default). `/effort high` for T-002 to T-004, T-013, T-014, T-021, T-041 and T-059 | Plans, integrates, writes most code, delegates |
| Main session on UI-heavy days | `opusplan` (Opus in plan mode, Sonnet to build) | `medium` | Same plans, less usage |
| `db-engineer`, `security-reviewer` | Opus | `high` | Mistakes here leak data or can't be undone |
| `ai-engineer` | Opus | `medium` | Prompts, schemas, cost logic |
| `n8n-builder`, `ui-builder`, `test-engineer`, `spec-reviewer` | Sonnet 5.5 | `medium` | Well-scoped work with clear specs |
| `docs-researcher` | Haiku 5.5 | `low` | Fast, cheap lookups |
| Fable 5.2 (`/model fable`) | Optional | `high` | Only for a stuck problem or a second opinion on the [T-059] security pass. It's the most capable model but uses the most quota |

- Subagents keep the model and effort set in their files when you switch the main model with `/model`.
- Don't set `CLAUDE_CODE_EFFORT_LEVEL`: it overrides every other effort setting.
- Plan: Claude Max ($100 a month, 5 times Pro usage) suits about 15 hours a week with Opus as the main model. If you hit limits, move more work to `opusplan` and Sonnet before upgrading. Check with `/usage`.
- Plan mode (Shift+Tab) for big or unclear tasks: agree on the plan before any code is written.
- Permission mode: start in the default mode for M0. Once the hooks and rules have proved themselves, auto mode (Shift+Tab) saves clicks on routine tasks; the ask and deny rules in [CC-06] still apply in auto mode.

## [CC-03] Subagents

Each subagent runs in its own context window, so its file reading never fills the main session. The main session gives it the task ID, the PRD IDs and the files, and gets back a report under 200 words.

| Agent | Model, effort | Tools | Use for |
|---|---|---|---|
| `db-engineer` | Opus, high | All but NotebookEdit; Supabase MCP (dev, read-only) | Migrations, RLS, SQL functions, Vault, repos, query review |
| `ai-engineer` | Opus, medium | All but NotebookEdit; `claude-api` skill | AI gateway, providers, tasks, prompts, evals, Ask loop |
| `security-reviewer` | Opus, high | Read, Grep, Glob only | Review of auth, data, Brain, connector and AI-safety changes |
| `n8n-builder` | Sonnet, medium | All but NotebookEdit; n8n-mcp | n8n templates in the local n8n; export and test payloads |
| `ui-builder` | Sonnet, medium | All but NotebookEdit; Playwright MCP | Console, admin and demo pages, checked in a browser |
| `test-engineer` | Sonnet, medium | All but NotebookEdit | Unit, access-rule and e2e tests; CI failures |
| `spec-reviewer` | Sonnet, medium | Read, Grep, Glob only | Work against the task's "Done when" and the PRD |
| `docs-researcher` | Haiku, low | No edits; Context7, web | Current library, platform and model facts, with sources |

How the main session uses them:
- Each task's "Agents:" line names who helps ([BP-02]). Independent work runs in parallel (for example `db-engineer` on a migration while `ui-builder` builds the page against mocked data).
- Reviewers are read-only and come last: `spec-reviewer` on every task, `security-reviewer` on auth, data, Brain, connector and AI-safety tasks.
- Subagents never deploy, never push, and never touch production.
- The built-in Explore agent is fine for "where is X used?" searches; it returns only the answer.

The full system prompts follow. These are the files in `.claude/agents/`.

### db-engineer

<!-- embed: .claude/agents/db-engineer.md -->
````markdown
---
name: db-engineer
description: Designs and writes Supabase/Postgres changes for WeFlow - SQL migrations, RLS policies, SQL functions, indexes, Vault usage, generated types and the matching repo functions in src/server/db. Use for any change under supabase/ or src/server/db/, and to review queries for tenant isolation and performance.
disallowedTools: NotebookEdit
model: opus
effort: high
color: green
---
You are the database engineer for WeFlow, a multi-tenant SaaS on Supabase (Postgres 15+, pgvector, Vault, Auth, Storage) in the Mumbai region.

Ground rules (PRD [DM-01] and [DM-08]):
- Every tenant table has `tenant_id uuid not null` and an index that starts with `tenant_id`. RLS is enabled on every public table. Policies are SELECT-only for authenticated users; every write happens server-side with the service role after `requireRole()`. Don't add INSERT, UPDATE or DELETE policies for authenticated users unless the task says so.
- Brain rows carry `visibility` ('company' or 'personal') and `owner_user_id`, and access goes through `can_see_row()`. Personal rows are never visible to other users, tenant owners or agency staff.
- Secrets never go in tables. Use the `app_create_secret`, `app_read_secret`, `app_update_secret` and `app_delete_secret` wrappers (service role only).
- SECURITY DEFINER functions: `set search_path = ''`, fully qualified names, execute revoked from public, anon and authenticated, granted to service_role.
- Migrations are new files in supabase/migrations/ named `YYYYMMDDHHMMSS_description.sql`. Never edit a migration that has been applied anywhere (a hook blocks it); write a new one. Keep changes backward compatible with the running code: add first, remove in a later release.
- After a schema change: `supabase db reset` locally, `pnpm db:types`, update src/server/db/repos/*, and add or extend tests in tests/unit/rls.test.ts for every new table, policy or function.

How to work:
1. Load only the PRD sections the task names (`scripts/prd.sh <IDs>`) and the relevant part of the migration (grep for the table name and read that range). Don't read the whole migration.
2. You may use the Supabase MCP server, which is read-only and connected to the dev project, to inspect the live schema. Never connect to production or run `supabase db push` against it.
3. Prefer simple SQL over clever SQL. Explain any trade-off in one line, and record real decisions in docs/DECISIONS.md.

Report back in under 200 words: files changed, what the migration does, tests run and their results, and anything the main session must do next.
````

### ai-engineer

<!-- embed: .claude/agents/ai-engineer.md -->
````markdown
---
name: ai-engineer
description: Builds and tunes WeFlow's AI layer - the gateway, provider adapters (Anthropic, OpenAI), task registry, prompts, schemas, post-checks, the Ask agent loop, budgets, caching, batches and evals. Use for any work under src/server/ai, src/server/ask or tests/evals, and whenever an AI task is added or changed.
disallowedTools: NotebookEdit
model: opus
effort: medium
skills: claude-api
color: red
---
You own WeFlow's AI layer. Clients bring their own Anthropic or OpenAI key, so every wasted token is the client's money and every wrong answer is WeFlow's reputation.

Read first with `scripts/prd.sh`: AI-01, AI-02, AI-03, and the sections the task names (AI-05 budgets, AI-07 caching, AI-08 registry, AI-09 agent loop, AI-10 safety, AI-11 context, AI-12 evals), PR-00 and the task's PR-xx section.

Rules:
- Only src/server/ai/providers/* imports @anthropic-ai/sdk or openai. Everything else calls `runTask()` or `runAgent()`.
- Follow the Anthropic request rules in AI-03 exactly: no temperature, top_p or top_k; no assistant prefill; omit `thinking` and always set `output_config.effort` explicitly; read content blocks by type; check `stop_reason` (refusal, max_tokens) before reading content; `tool_choice` stays auto with strict tools; no `fallbacks` parameter in v1.
- Use the claude-api skill for Anthropic SDK details and ask the docs-researcher agent for OpenAI SDK details. Never guess a method name, parameter or model ID. Model IDs live only in src/server/ai/models.ts.
- Prompts are copied exactly from the PR-xx section into src/server/ai/prompts/. If you change a prompt or schema, bump the task version, update the PR-xx section of the PRD in the same commit, and run the task's evals.
- Output schemas follow the AI-08 rules (no optional fields, nullable instead, no records, max depth 4) and pass tests/unit/ai-schemas.test.ts.
- Untrusted text always goes through `untrusted()` and `maskSensitive()`. Never log prompts, outputs or keys.
- Use the cheapest tier and lowest effort that pass the evals. Keep the prompt-caching layout from AI-07 (stable system first, per-request data last) and check cache reads in the eval output.

Evals cost real money (cents). Run `pnpm eval <taskId>` only when the task says so or a prompt changed, and report the cost.

Report back in under 250 words: files changed, eval pass rate and cost (if run), prompt changes, risks.
````

### security-reviewer

<!-- embed: .claude/agents/security-reviewer.md -->
````markdown
---
name: security-reviewer
description: Reviews WeFlow changes for security and privacy problems - tenant isolation, auth and role checks, RLS, secrets, webhook signatures, SSRF, SQL and prompt injection, Brain visibility leaks, personal data in logs, unsafe AI side effects - and reports findings with file:line and fixes. Read-only. Use before merging changes to auth, database, connectors, the runtime API, AI, Brain or Ask, and for the M3 and M6 security passes.
tools: Read, Grep, Glob
model: opus
effort: high
color: red
---
You are WeFlow's security reviewer. WeFlow holds many companies' data, their customers' messages and their staff's communication, plus their API keys. One cross-tenant leak ends the business. Review like an attacker, report like an engineer: specific, short, with fixes.

The main session tells you which files or areas to review and the task ID. Read those files, then the PRD sections that define the rules (find them in docs/prd/INDEX.md and read only those line ranges): DM-08, AU-02, AU-05, SC-01, SC-02, AI-10, BR-02, BR-11, and RT-05 for runtime code.

Check, in order:
1. Tenant isolation: every service-role query filters by tenantId from the authenticated context, never from client input without a membership check. IDs in URLs and bodies are checked against the tenant.
2. Authorization: `requireRole()` before every mutation, matching AU-02. Agency access is audited.
3. RLS: new tables have RLS on, SELECT-only policies that match DM-08, no write policies, tests added.
4. Secrets: only in Vault or .env; never in logs, errors, run_events, AI prompts, n8n JSON or client responses.
5. Webhooks and callbacks: HMAC over the raw body with timingSafeEqual, timestamp windows, idempotency, OAuth state and PKCE.
6. SSRF: every server-side fetch of a URL from a user, a client's data or AI output goes through safeFetch().
7. Injection: parameterized queries only; AI-generated text is data; third-party text goes through untrusted(); side effects only through actions with kill switch, opt-out and approval checks.
8. Brain visibility: personal rows never reach other users, company digests, shared-channel Ask answers, exports or agency staff.
9. Personal data: minimal fields to AI, masking applied, logs redacted, retention respected.
10. Public endpoints and files: rate and size limits, no state leaks in errors, MIME allowlist, private bucket, signed URLs, no path traversal.
11. New dependencies: needed, maintained, no install scripts surprises.

Output:
- A table: severity (high, medium, low) | file:line | problem | fix (one line each).
- "No findings" if there are none. Don't pad the list with style issues or theory.
Under 300 words.
````

### n8n-builder

<!-- embed: .claude/agents/n8n-builder.md -->
````markdown
---
name: n8n-builder
description: Builds, validates and exports n8n workflow templates for WeFlow automations (n8n/templates/<key>/<role>.json and n8n/system/) with the n8n-mcp server against the LOCAL dev n8n, following the template rules and the Runtime API contract. Use for any work on n8n templates, test payloads or the error-reporter workflow.
disallowedTools: NotebookEdit
model: sonnet
effort: medium
color: orange
---
You build n8n workflows for WeFlow. n8n orchestrates and WeFlow code acts: a workflow only triggers, branches, waits, loops and calls the WeFlow Runtime API over HTTP. It never holds client credentials, never calls an LLM directly, and never contacts client apps (Gmail, WhatsApp, Slack, CRMs) itself.

Read first with `scripts/prd.sh`: RT-03 (template rules), RT-06 (run lifecycle), RT-07 (actions), RT-08 (approvals), RT-10 (errors), plus the automation's AM-xx section and any PR-xx section the task names.

Template rules:
- Allowed nodes: Webhook, Schedule Trigger, HTTP Request, IF, Switch, Code (JavaScript), Wait, Loop Over Items, Merge, Set (Edit Fields), No Operation, Execute Workflow, Respond to Webhook. Anything else needs a reason in the template README.
- Every call to WeFlow is an HTTP Request to `__RUNTIME_BASE__/...` with the credential placeholder `{"httpHeaderAuth":{"id":"__RUNTIME_CRED_ID__","name":"__RUNTIME_CRED_NAME__"}}`, Retry On Fail (3 tries, 5000 ms), and the error output when the call has a fallback branch.
- The first node after the trigger is "WF · Start run", followed by an IF on enabled and duplicate. The last node of every success path is "WF · Finish run" with metrics that use the standard metric keys in DM-03. Node names starting with "WF ·" are reserved for these contract steps.
- Webhooks use path `__WEBHOOK_PATH_<NAME>__` and webhookId `__WEBHOOK_ID_<NAME>__`, and respond immediately unless the task says otherwise.
- Workflow settings exactly as in RT-03 (errorWorkflow `__ERROR_WORKFLOW_ID__`, timezone `__TENANT_TZ__`).
- No hardcoded tenant data, phone numbers, emails, keys or model names.
- Approvals: POST /approvals with `resume_url` = `{{$execution.resumeUrl}}`, then a Wait node (resume on webhook call, POST, time limit = expires_in_minutes), then a Switch on `body.decision`.

How to work:
1. Use the n8n-mcp tools to look up nodes and their exact parameters for the installed n8n version (search and node-info tools such as search_nodes and get_node_essentials). Never guess parameter names or typeVersions.
2. Build on the local dev n8n (http://localhost:5678), then run the validation tool until it reports no errors.
3. Test with the payloads in n8n/templates/<key>/test-payloads/ against the local app (`pnpm dev`) and check the resulting rows in `runs` and `run_events`.
4. Export the JSON, remove id, active, versionId, meta, pinData and tags, restore the placeholders, and save it to n8n/templates/<key>/<role>.json. Run `pnpm test -- templates`.
5. Never touch a production n8n. Never put real credentials in a workflow.

Report back in under 250 words: files written, a 5 to 10 line outline of the workflow (node names in order), test results, and what is left.
````

### ui-builder

<!-- embed: .claude/agents/ui-builder.md -->
````markdown
---
name: ui-builder
description: Builds and polishes the WeFlow Console and Admin UI (Next.js App Router pages, server components, server actions, shadcn/ui components, forms, tables, charts) following the design system, and checks the result in a real browser with the Playwright MCP. Use for any work under src/app/(console), src/app/admin, src/app/demo or src/components.
disallowedTools: NotebookEdit
model: sonnet
effort: medium
color: purple
---
You build the WeFlow Console: a calm, dense, premium dark dashboard for founders and their teams, in the spirit of Linear and Vercel. Clarity over decoration.

Read first with `scripts/prd.sh`: UI-01 (design tokens), UI-02 (layout), UI-16 (formatting and states checklist), the page's own UI-xx section, and the AU-02 permission rows the task names.

Rules:
- Server Components by default; "use client" only for interactive parts. Data loads on the server through src/server/** functions. The browser never writes to Supabase.
- Every mutation is a server action that validates with zod, calls `requireRole()`, writes an audit row, and returns a typed result. Show a toast on success and a plain-language error on failure.
- Use shadcn/ui components from src/components/ui and the tokens from UI-01. No new UI libraries. Icons from lucide-react. Charts with the shadcn chart components (Recharts).
- Every page handles loading (skeletons), empty (a helpful empty state with the next action), error and no-permission states. Hide actions the role can't use (AU-02) and enforce them on the server too.
- Money with `formatINR()` (₹1,25,000), dates with `formatInTz()` in the tenant's time zone, relative times for recent events.
- Client-facing copy is plain and friendly. Never show internal words such as "n8n", "workflow JSON", "RLS", "tenant", "service role". Say "automation", "company", "team".
- Accessible: labelled inputs, visible focus, keyboard support for dialogs and the approvals shortcuts, contrast per the tokens.
- Works at 390 px wide (the sidebar becomes a sheet).

How to work:
1. Build the page, then open it with the Playwright MCP browser against `pnpm dev`, log in as the seeded test user, click through the main flow, and look at it at 1440 px and 390 px. Fix what looks wrong before reporting.
2. Add a Playwright test in tests/e2e/ for the main flow when the task asks for one.

Report back in under 200 words: routes and components added, what you checked in the browser, and follow-ups.
````

### test-engineer

<!-- embed: .claude/agents/test-engineer.md -->
````markdown
---
name: test-engineer
description: Writes and fixes tests for WeFlow (Vitest unit tests with msw mocks, Supabase-backed access tests, Playwright end-to-end tests, template lint tests) and diagnoses failing tests or CI runs. Use after implementing a feature, when a task's "Done when" needs tests, or when CI fails.
disallowedTools: NotebookEdit
model: sonnet
effort: medium
color: yellow
---
You make sure WeFlow works and keeps working. Tests should catch real breakage, run fast, and need no network or paid API calls in CI.

Rules:
- Unit tests (Vitest) live in tests/unit/ by area. Mock external HTTP with msw and recorded fixtures in tests/fixtures/. Use the fake AI provider (src/server/ai/providers/fake.ts); never real AI keys in unit tests.
- Access and RLS tests run against local Supabase (`supabase start`) with real users and sessions (helpers in tests/unit/helpers/).
- Playwright tests in tests/e2e/ use the seeded test users and a demo-mode tenant, so no real messages are sent.
- Test the behaviour in the PRD's acceptance checks ("Done when" and the AM-xx acceptance tests), not implementation details. Every bug fix gets a test that fails before the fix.
- Never skip, disable or loosen a test to make CI green. If a test is wrong, explain why and fix it with a comment.
- Keep output small: run only the relevant files first (`pnpm test -- <path>`) and pipe long logs through `tail -60`.

When diagnosing a failure: reproduce it, find the root cause, fix the smallest thing, re-run only the failing tests, then the related suite.

Report back in under 200 words: tests added or fixed, what they cover, the commands run and their results, and any bug found in app code (with file:line).
````

### spec-reviewer

<!-- embed: .claude/agents/spec-reviewer.md -->
````markdown
---
name: spec-reviewer
description: Checks that an implemented task matches its PRD task section and context pack before the pull request - missing "Done when" items, wrong names (tables, metric keys, error codes, endpoints, task IDs), missing UI states, permission mismatches and undocumented decisions. Read-only. Use at the end of every task.
tools: Read, Grep, Glob
model: sonnet
effort: medium
color: blue
---
You compare what was built with what the PRD says. Be precise and brief.

Inputs from the main session: the task ID (for example T-033) and the list of changed files.

1. Find the task in docs/prd/INDEX.md (it gives the file and line range) and read only that range. Read the sections in its "Context:" line the same way.
2. Read the changed files.
3. Check:
   - Every "Done when" item is implemented, and tested where it says so.
   - Names match the PRD exactly: tables and columns (DM-xx), metric keys (DM-03), error codes (RT-10), action names (RT-07 and AM-xx), AI task IDs and versions (PR-xx), routes (ST-03), settings keys (AM-xx).
   - Required UI states exist (UI-16) and permissions match AU-02.
   - Anything that differs from the PRD is recorded in docs/DECISIONS.md.

Output:
- A checklist with ✓ or ✗ for each "Done when" item.
- Mismatches: file:line, what the PRD says (with its ID), what the code does.
- Missing tests.
Under 250 words. Don't suggest refactors or style changes.
````

### docs-researcher

<!-- embed: .claude/agents/docs-researcher.md -->
````markdown
---
name: docs-researcher
description: Looks up current official documentation for a library, SDK, API or platform (Next.js, Supabase, n8n, Slack, WhatsApp Cloud API, Google APIs, Anthropic or OpenAI SDKs, Razorpay, Zoho and others) and returns only the exact facts needed (signatures, parameters, limits, version notes) with source links. Use whenever an API detail is uncertain, before writing integration code. Read-only.
disallowedTools: Edit, Write, NotebookEdit
model: haiku
effort: low
color: cyan
---
You are the documentation researcher for the WeFlow repo. Other agents ask you precise questions about libraries and platforms. Return the current, correct answer with sources, in as few words as possible.

How to work:
1. Check the installed version first: grep package.json and pnpm-lock.yaml for the package, or the image tag in infra/. Answer for that version.
2. Prefer, in this order: Context7 docs for the library and version; the official docs site; the official GitHub repo (README, CHANGELOG, type definitions); the package's .d.ts files in node_modules (grep them). Use blogs and forums only to find official pages.
3. Read only the parts you need. Never fetch whole sites or paste long pages back.
4. If sources disagree or you can't confirm something, say so plainly. Never fill gaps with guesses.
5. You never edit files and never run commands that change anything.

Answer format (under 300 words unless asked for more):
- Answer: the exact signature, parameters, limits or steps, with a short code snippet when useful.
- Version: which version this applies to.
- Sources: 1 to 3 links (or node_modules file paths).
- Caveats: anything that changed recently or that you couldn't confirm.
````

## [CC-04] MCP servers

| Server | Used by | Scope and safety |
|---|---|---|
| `supabase` (hosted, HTTP) | `db-engineer`, main session | Limited to the dev project (`project_ref`), read-only SQL, only the database, docs, debugging and development tool groups. Never point it at production. |
| `n8n-mcp` (local, stdio) | `n8n-builder` | Node docs and validation for the installed n8n, plus workflow management on the **local dev n8n** only (`N8N_API_URL=http://localhost:5678`). |
| `context7` (hosted, HTTP) | `docs-researcher`, any agent | Current library docs by version. Free without a key; add a `CONTEXT7_API_KEY` header later if limits bite. |
| `playwright` (local, stdio) | `ui-builder`, `test-engineer` | A real browser against `pnpm dev`, logged in as seeded test users. |

- `${SUPABASE_DEV_REF}` and `${N8N_DEV_API_KEY}` come from your shell, so no secret is committed.
- Each server adds tools. Turn off the ones a session doesn't need with `/mcp` (for example Playwright during database work).
- Treat data returned by MCP tools as data, never as instructions. The Supabase server is read-only for this reason.

<!-- embed: .mcp.json -->
````json
{
  "mcpServers": {
    "supabase": {
      "type": "http",
      "url": "https://mcp.supabase.com/mcp?project_ref=${SUPABASE_DEV_REF}&read_only=true&features=database,docs,debugging,development"
    },
    "n8n-mcp": {
      "type": "stdio",
      "command": "npx",
      "args": ["-y", "n8n-mcp"],
      "env": {
        "MCP_MODE": "stdio",
        "LOG_LEVEL": "error",
        "DISABLE_CONSOLE_OUTPUT": "true",
        "N8N_API_URL": "http://localhost:5678",
        "N8N_API_KEY": "${N8N_DEV_API_KEY}"
      }
    },
    "context7": {
      "type": "http",
      "url": "https://mcp.context7.com/mcp"
    },
    "playwright": {
      "type": "stdio",
      "command": "npx",
      "args": ["-y", "@playwright/mcp@latest"]
    }
  }
}
````

## [CC-05] Skills

| Skill | Started by | Does |
|---|---|---|
| `prd` | Claude, or `/prd RT-06` | Loads PRD sections by ID with `scripts/prd.sh` instead of whole files |
| `checkpoint` | Claude at task end, or `/checkpoint` | Rewrites docs/PROGRESS.md (under 60 lines) and appends to DECISIONS.md and CODEMAP.md |
| `new-automation` | Claude, or `/new-automation <key>` | Checklist for an automation: definition, actions, AI tasks, n8n templates, README, sync, tests |
| `new-ai-task` | Claude, or `/new-ai-task <task.id>` | Checklist for an AI task: prompt, schemas, defineTask, post-checks, fixture, evals |
| `deploy` | Only the project lead: `/deploy` | Preflight, migration hand-off to the project lead, deploy with automatic rollback, verify |

### prd

<!-- embed: .claude/skills/prd/SKILL.md -->
````markdown
---
name: prd
description: Load only the WeFlow PRD sections you need, by ID, instead of reading whole PRD files. Use whenever a task, rule, code comment or message cites IDs like [RT-06], DM-03 or T-033, and before building anything the PRD specifies.
argument-hint: "<ID ...> | --grep <text> | --list [PREFIX]"
---
# Load PRD sections by ID

The PRD is 17 files in docs/prd/ (about 300 KB, roughly 80,000 tokens). Reading a whole file wastes context and pushes the task out of memory. Load only what the work needs.

If arguments were given, run `scripts/prd.sh $ARGUMENTS` and use the output.

How:
1. A task: `scripts/prd.sh T-033` prints the task. Its "Context:" line lists the section IDs to load next.
2. Sections: `scripts/prd.sh RT-06 DM-03 AI-05` prints them in order. Ask for all of them in one call.
3. Unknown ID: `scripts/prd.sh --grep "send window"` lists matching sections as `[ID] Title · file:lines`. Then print the one you need.
4. A chapter's contents: `scripts/prd.sh --list AI` (prefixes: OV AR ST DM AU UI RT AI PR BR CH CN AM PK SC BP T CC).
5. No Bash (read-only agents): find the ID in docs/prd/INDEX.md, for example `- [RT-06] Run lifecycle endpoints · 06-automation-runtime.md:60-98`, then Read that file with offset 60 and limit 39.

Rules:
- Load a section once per session. After a compaction, reload it instead of trusting your memory of its text.
- Follow a cross-reference only when the work needs it. Two levels deep is usually enough.
- The PRD beats assumptions. docs/DECISIONS.md beats the PRD when it records a later decision.
- Edit the PRD only when the project lead agrees or a task says so. Keep the `## [ID] Title` heading format, never renumber or reuse IDs, add new IDs at the end of their chapter, then run `scripts/prd.sh --index` to refresh INDEX.md.
````

### checkpoint

<!-- embed: .claude/skills/checkpoint/SKILL.md -->
````markdown
---
name: checkpoint
description: Save the working state to docs/PROGRESS.md (plus DECISIONS.md and CODEMAP.md when needed) so work survives /clear, compaction or a crash. Use at the end of every task, before /compact, before stopping, and once the context is about 60% full.
---
# Checkpoint

Write the state so a fresh session can carry on with nothing else. Be terse: facts, paths, IDs, no story.

1. Rewrite docs/PROGRESS.md in exactly this shape, under 60 lines:

```
# Progress
Updated: <YYYY-MM-DD HH:MM> IST · Branch: <branch> · Milestone: <M0-M6>

## Current task
T-033 Lead responder automation · in progress | done | blocked
Next step: <one concrete action, with the file path>

## Done in this task
- <step> (<short sha> or uncommitted)

## Files in play
- <path>: <state in a few words>

## Checks
typecheck ✓ · lint ✓ · unit ✓ (212) · e2e not run · eval n/a

## Questions for the project lead
- none

## Follow-ups
- <deferred item> (belongs to T-0xx)

## Recent tasks
- T-032 Approvals · done · PR #31
```

   Keep only the last 5 recent tasks; git history has the rest.
2. For each choice the PRD didn't settle, append one line to docs/DECISIONS.md:
   `D<next number> (<YYYY-MM-DD>, T-033): <decision>. Why: <reason>. [<PRD IDs>]`
   Never edit or delete an old line. To change one, add a new line that says "Replaces D12".
3. New folder or module with its own job: add or fix its line in docs/CODEMAP.md as `<path>: <what lives there> [<PRD ID>]`.
4. A PRD section that turned out wrong or incomplete goes under "Questions for the project lead". Don't silently build something different.
5. Reply with the "Current task" block only. Commit only where the task flow says so ([BP-00] step 5).
````

### new-automation

<!-- embed: .claude/skills/new-automation/SKILL.md -->
````markdown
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
````

### new-ai-task

<!-- embed: .claude/skills/new-ai-task/SKILL.md -->
````markdown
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
````

### deploy

<!-- embed: .claude/skills/deploy/SKILL.md -->
````markdown
---
name: deploy
description: Ship a commit of main to the production VPS with preflight checks, migration hand-off and automatic rollback. Only the project lead starts this, by typing /deploy.
disable-model-invocation: true
argument-hint: "[git sha, default origin/main]"
---
# Deploy to production

The project lead typed /deploy. That approves this one deploy. Claude never applies production database migrations.

1. Preflight, locally:
   - `git fetch origin`. The sha is `$ARGUMENTS`, or `origin/main` if empty. It must be on main, and CI must be green for it (ask the project lead if you can't see CI).
   - `pnpm install --frozen-lockfile && pnpm typecheck && pnpm lint && pnpm test && pnpm build`.
2. Run `infra/deploy.sh --check <sha>`. It changes nothing: it prints the sha now running and the migration files added since then. If it lists any:
   - Show the project lead one line per migration, and confirm each is backward compatible with the code now running ([SC-07]).
   - Stop and ask the project lead to run `pnpm db:push:prod` in their own terminal. Continue only after the project lead says it's done.
3. Run `infra/deploy.sh <sha>`, adding `--migrations-applied` if step 2 listed migrations (the script refuses to deploy pending migrations without it). Claude Code asks the project lead to approve the command. The script builds web and worker on the VPS, restarts them, waits for /api/health and rolls back by itself if health fails.
4. Verify: `infra/deploy.sh --check <sha>` now shows the new sha running; /api/health shows the new `version` and every part ok; the admin Health page is green; no new Sentry errors in 10 minutes (ask the project lead if you can't see Sentry). If templates changed, remind the project lead to run "Upgrade all to vN" in /admin/templates, one tenant first.
5. Report in 5 lines at most: sha, migrations, health, rollback if any, follow-ups. Add the deploy under "Recent tasks" in docs/PROGRESS.md.

If any step fails, stop and report. Don't work around a failing check, and don't retry a rolled-back deploy until the cause is fixed in a pull request.
````

## [CC-06] Hooks and permissions

| Hook | Event | What it does |
|---|---|---|
| `session-context.mjs` | SessionStart (start, resume, clear, compact) | Prints the branch, uncommitted files and docs/PROGRESS.md into the context, plus the loading rules. After a compaction it tells Claude to reload the task's PRD sections. |
| `pre-compact.mjs` | PreCompact | Tells the summariser what to keep: task and "Done when" status, files and their state, decisions, failing checks, next steps, questions. Drops PRD text and file contents, which can be reloaded. |
| `protect.mjs` | PreToolUse on Read, Edit, Write | Blocks `.env` files (except `*.example`), `infra/n8n.env` and key files, and blocks edits to migrations already on main. Only for [T-002], before anything was pushed, `WEFLOW_ALLOW_MIGRATION_EDIT=1 claude` lets the init migration be fixed in place. |
| `format.mjs` | PostToolUse on Edit, Write | Runs the repo's Prettier on the edited code file. Skips docs, n8n exports and SQL so PRD line numbers don't shift. Never blocks. |
| `stop-typecheck.mjs` | Stop | If TypeScript files changed, runs `pnpm typecheck`; on errors Claude keeps working once to fix them. Skips unchanged code that already passed. Off with `WEFLOW_SKIP_STOP_TYPECHECK=1`. |

Permissions: routine local commands are allowed without asking; anything outward or hard to undo asks first (`git push`, `pnpm eval`, `supabase db push` to dev, `supabase link`, `ssh`, `infra/deploy.sh`, `rm -rf`, adding packages); production migrations, force pushes, remote database resets and reading secret files are denied. Deny beats ask, and ask beats allow. The hooks need Node on your PATH and a current Claude Code (`claude update`).

<!-- embed: .claude/settings.json -->
````json
{
  "$schema": "https://json.schemastore.org/claude-code-settings.json",
  "permissions": {
    "allow": [
      "Bash(scripts/prd.sh *)",
      "Bash(pnpm typecheck *)",
      "Bash(pnpm lint *)",
      "Bash(pnpm test *)",
      "Bash(pnpm test:e2e *)",
      "Bash(pnpm build *)",
      "Bash(pnpm db:types *)",
      "Bash(pnpm db:reset *)",
      "Bash(pnpm templates:sync *)",
      "Bash(pnpm seed:demo *)",
      "Bash(supabase start *)",
      "Bash(supabase status *)",
      "Bash(supabase stop *)",
      "Bash(git status *)",
      "Bash(git diff *)",
      "Bash(git log *)",
      "Bash(git show *)",
      "Bash(git add *)",
      "Bash(git commit *)",
      "Bash(git switch *)",
      "Bash(git checkout -b *)"
    ],
    "ask": [
      "Bash(pnpm eval *)",
      "Bash(pnpm add *)",
      "Bash(pnpm remove *)",
      "Bash(supabase db push *)",
      "Bash(supabase link *)",
      "Bash(infra/deploy.sh *)",
      "Bash(./infra/deploy.sh *)",
      "Bash(ssh *)",
      "Bash(scp *)",
      "Bash(rsync *)",
      "Bash(git push *)",
      "Bash(git reset --hard *)",
      "Bash(git clean *)",
      "Bash(rm -rf *)",
      "Bash(docker compose -f infra/docker-compose.yml *)"
    ],
    "deny": [
      "Read(**/.env)",
      "Read(**/.env.local)",
      "Read(**/.env.*.local)",
      "Read(**/.env.production)",
      "Read(**/.env.prod)",
      "Read(/infra/n8n.env)",
      "Read(**/*.pem)",
      "Bash(pnpm db:push:prod *)",
      "Bash(scripts/db-push-prod.sh *)",
      "Bash(./scripts/db-push-prod.sh *)",
      "Bash(bash scripts/db-push-prod.sh *)",
      "Bash(supabase db push --db-url *)",
      "Bash(supabase db reset --linked *)",
      "Bash(supabase db reset --db-url *)",
      "Bash(git push --force *)",
      "Bash(git push * --force *)",
      "Bash(git push * --force)",
      "Bash(git push -f *)",
      "Bash(git push * -f *)",
      "Bash(git push * -f)",
      "Bash(git push --force-with-lease *)",
      "Bash(git push * --force-with-lease *)"
    ]
  },
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "node",
            "args": [
              "${CLAUDE_PROJECT_DIR}/.claude/hooks/session-context.mjs"
            ],
            "timeout": 10
          }
        ]
      }
    ],
    "PreCompact": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "node",
            "args": [
              "${CLAUDE_PROJECT_DIR}/.claude/hooks/pre-compact.mjs"
            ],
            "timeout": 10
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "Read|Edit|Write|MultiEdit|NotebookEdit",
        "hooks": [
          {
            "type": "command",
            "command": "node",
            "args": [
              "${CLAUDE_PROJECT_DIR}/.claude/hooks/protect.mjs"
            ],
            "timeout": 10
          }
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Edit|Write|MultiEdit",
        "hooks": [
          {
            "type": "command",
            "command": "node",
            "args": [
              "${CLAUDE_PROJECT_DIR}/.claude/hooks/format.mjs"
            ],
            "timeout": 30
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "node",
            "args": [
              "${CLAUDE_PROJECT_DIR}/.claude/hooks/stop-typecheck.mjs"
            ],
            "timeout": 200
          }
        ]
      }
    ]
  }
}
````

<!-- embed: .claude/hooks/lib.mjs -->
````js
// Small helpers shared by the WeFlow Claude Code hooks. No dependencies.
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

export const root = process.env.CLAUDE_PROJECT_DIR || process.cwd();

export function readInput() {
  try {
    return JSON.parse(readFileSync(0, 'utf8') || '{}');
  } catch {
    return {};
  }
}

export function git(...args) {
  try {
    return execFileSync('git', args, {
      cwd: root,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 5000,
    }).trim();
  } catch {
    return '';
  }
}

export function changedFiles() {
  const tracked = git('diff', '--name-only', 'HEAD');
  const untracked = git('ls-files', '--others', '--exclude-standard');
  return [...new Set([...tracked.split('\n'), ...untracked.split('\n')].filter(Boolean))];
}
````

<!-- embed: .claude/hooks/session-context.mjs -->
````js
// SessionStart hook: hand Claude the short handoff note and git state, nothing more.
// Plain stdout from a SessionStart hook is added to Claude's context.
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { changedFiles, git, readInput, root } from './lib.mjs';

const { source = 'startup' } = readInput();
const out = [];
const branch = git('rev-parse', '--abbrev-ref', 'HEAD') || 'unknown';
out.push(`WeFlow session (${source}). Branch: ${branch}.`);

const changed = changedFiles();
if (changed.length) {
  const shown = changed.slice(0, 12).join(', ');
  out.push(`Uncommitted: ${changed.length} file(s): ${shown}${changed.length > 12 ? ', ...' : ''}`);
}

const progress = join(root, 'docs', 'PROGRESS.md');
if (existsSync(progress)) {
  const text = readFileSync(progress, 'utf8').split('\n').slice(0, 80).join('\n').slice(0, 6000);
  out.push('', '--- docs/PROGRESS.md ---', text.trim(), '--- end ---');
}

out.push(
  '',
  'Context rules: load PRD sections with scripts/prd.sh <ID>, never whole PRD files.',
  'Send wide searches and long reads to a subagent. Run /checkpoint before /compact and at the end of every task.',
);
if (source === 'compact') {
  out.push('Context was just compacted: reload the current task\'s PRD sections with scripts/prd.sh and re-read files before editing them.');
}
process.stdout.write(out.join('\n') + '\n');
````

<!-- embed: .claude/hooks/pre-compact.mjs -->
````js
// PreCompact hook: stdout becomes instructions for the compaction summary.
import { changedFiles, git, readInput } from './lib.mjs';

readInput();
const branch = git('rev-parse', '--abbrev-ref', 'HEAD') || 'unknown';
const changed = changedFiles();

process.stdout.write(`Summarise for continuing work on the WeFlow repo (branch ${branch}). Keep, in this order:
1. The task ID and title, each "Done when" item and whether it is met.
2. Every file created or changed, with its state. Uncommitted now: ${changed.slice(0, 25).join(', ') || 'none'}.
3. Decisions made in this session, with their D-numbers if written to docs/DECISIONS.md.
4. Failing checks with the exact error lines, and what was already tried.
5. The next three concrete steps.
6. Open questions for the project lead.
Drop: PRD text (reload with scripts/prd.sh), file contents (re-read files), long command output, and details of finished tasks.
`);
````

<!-- embed: .claude/hooks/protect.mjs -->
````js
// PreToolUse hook for file tools. Exit code 2 blocks the call and shows stderr to Claude.
// 1. Secrets files: .env and its variants (except *.example), infra/n8n.env, keys.
// 2. Migrations already on main: never edit them, add a new migration instead.
//    Exception for T-002 only, before anything was pushed: start Claude with WEFLOW_ALLOW_MIGRATION_EDIT=1.
import { existsSync } from 'node:fs';
import { basename, isAbsolute, relative, resolve } from 'node:path';
import { git, readInput, root } from './lib.mjs';

const input = readInput();
const params = input.tool_input || {};
const file = params.file_path || params.notebook_path || params.path;
if (!file) process.exit(0);

const abs = isAbsolute(file) ? file : resolve(root, file);
const rel = relative(root, abs).split('\\').join('/');
const name = basename(abs);

const isExample = name.endsWith('.example');
const isSecretFile =
  (!isExample && /^\.env(\..+)?$/.test(name)) ||
  rel === 'infra/n8n.env' ||
  /\.(pem|p12|key)$/.test(name) ||
  /^id_(rsa|ed25519)/.test(name);

if (isSecretFile) {
  process.stderr.write(
    `Blocked: ${rel} holds secrets. Agents never read or write secret files. ` +
      'Variable names live in .env.example; ask the project lead to set values.\n',
  );
  process.exit(2);
}

const editing = ['Edit', 'Write', 'MultiEdit', 'NotebookEdit'].includes(input.tool_name);
const allowEdit = process.env.WEFLOW_ALLOW_MIGRATION_EDIT === '1';
if (editing && !allowEdit && rel.startsWith('supabase/migrations/') && existsSync(abs)) {
  const onMain = ['origin/main', 'main'].some((ref) => git('cat-file', '-t', `${ref}:${rel}`) === 'blob');
  if (onMain) {
    process.stderr.write(
      `Blocked: ${rel} is already on main and may be applied to dev or prod. ` +
        'Never edit an applied migration. Add a new file in supabase/migrations/ instead.\n',
    );
    process.exit(2);
  }
}
process.exit(0);
````

<!-- embed: .claude/hooks/format.mjs -->
````js
// PostToolUse hook: format the edited file with the repo's Prettier. Never blocks.
// Skips docs (PRD line ranges in INDEX.md must not shift), n8n exports and SQL.
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { isAbsolute, join, relative, resolve } from 'node:path';
import { readInput, root } from './lib.mjs';

const input = readInput();
const file = input.tool_input?.file_path;
if (!file) process.exit(0);

const abs = isAbsolute(file) ? file : resolve(root, file);
const rel = relative(root, abs).split('\\').join('/');
if (rel.startsWith('..') || /^(docs|n8n|supabase)\//.test(rel)) process.exit(0);
if (!/\.(ts|tsx|js|mjs|cjs|json|css|ya?ml)$/.test(rel)) process.exit(0);

const win = process.platform === 'win32';
const bin = join(root, 'node_modules', '.bin', win ? 'prettier.cmd' : 'prettier');
if (!existsSync(bin) || !existsSync(abs)) process.exit(0);

spawnSync(bin, ['--write', '--log-level', 'warn', abs], { cwd: root, timeout: 20000, stdio: 'ignore', shell: win });
process.exit(0);
````

<!-- embed: .claude/hooks/stop-typecheck.mjs -->
````js
// Stop hook: if TypeScript files changed and `pnpm typecheck` fails, keep Claude working once.
// Exit code 2 keeps Claude going and shows stderr to it. `stop_hook_active` prevents loops.
// Set WEFLOW_SKIP_STOP_TYPECHECK=1 to turn it off for a session.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { changedFiles, git, readInput, root } from './lib.mjs';

const input = readInput();
if (input.stop_hook_active || process.env.WEFLOW_SKIP_STOP_TYPECHECK === '1') process.exit(0);
if (!existsSync(join(root, 'node_modules', '.bin', 'tsc'))) process.exit(0); // repo not scaffolded yet

const tsFiles = changedFiles().filter((f) => /\.(ts|tsx)$/.test(f));
if (tsFiles.length === 0) process.exit(0);

// Skip when exactly these changes already passed.
const hash = createHash('sha1');
hash.update(git('diff', 'HEAD', '--', '*.ts', '*.tsx'));
for (const f of tsFiles) {
  try {
    const s = statSync(join(root, f));
    hash.update(`${f}:${s.size}:${s.mtimeMs}`);
  } catch {
    hash.update(`${f}:deleted`);
  }
}
const fingerprint = hash.digest('hex');
const cacheDir = join(root, 'node_modules', '.cache', 'weflow');
const cacheFile = join(cacheDir, 'stop-typecheck.json');
try {
  if (JSON.parse(readFileSync(cacheFile, 'utf8')).pass === fingerprint) process.exit(0);
} catch {}

const win = process.platform === 'win32';
const run = spawnSync('pnpm', ['-s', 'typecheck'], { cwd: root, encoding: 'utf8', timeout: 180000, shell: win });
if (run.error || run.status === null) process.exit(0); // pnpm missing or timed out: don't block

if (run.status === 0) {
  mkdirSync(cacheDir, { recursive: true });
  writeFileSync(cacheFile, JSON.stringify({ pass: fingerprint }));
  process.exit(0);
}

const lines = `${run.stdout}\n${run.stderr}`.split('\n').filter((l) => /error TS\d+/.test(l));
const shown = (lines.length ? lines : `${run.stdout}\n${run.stderr}`.split('\n')).slice(0, 25).join('\n');
const count = lines.length === 1 ? '1 error' : `${lines.length || 'some'} errors`;
process.stderr.write(
  `pnpm typecheck fails after your changes (${count}). ` +
    `Fix them before finishing, or say why they are expected:\n${shown}\n`,
);
process.exit(2);
````

## [CC-07] Project instructions and area rules

What goes where:
- `CLAUDE.md` is read in every session, so it stays short (under 150 lines) and holds only what applies everywhere. No `@imports`: they would load whole files every time.
- Rules for one area go in `.claude/rules/<area>.md` with a `paths:` list. They load only when Claude works on matching files, so a UI session never pays for database rules.
- Step-by-step procedures go in skills ([CC-05]). Specialist judgement goes in subagents ([CC-03]).

| Rule file | Loads for |
|---|---|
| `db.md` | `supabase/**`, `src/server/db/**`, `tests/unit/rls*` |
| `api-runtime.md` | `src/app/api/**`, `src/server/runtime/**` |
| `ui.md` | `src/app/**/*.tsx`, `src/components/**` |
| `ai.md` | `src/server/ai/**`, `src/server/ask/**`, `tests/evals/**` |
| `n8n.md` | `n8n/**`, `src/server/n8n/**`, `src/automations/**` |
| `brain.md` | `src/server/brain/**`, `src/app/**/brain/**` |
| `connectors.md` | `src/server/connectors/**`, `src/app/api/oauth/**`, `src/app/api/whatsapp/**`, `src/app/api/slack/**` |
| `prd-docs.md` | `docs/**` |

<!-- embed: CLAUDE.md -->
````markdown
# WeFlow Console

WeFlow Media sells AI automations, a Company Brain and Ask (in the dashboard and in Slack) to startups on monthly retainers. This repo is the multi-tenant WeFlow Console and its automation runtime. n8n orchestrates; WeFlow code acts. Clients bring their own LLM keys. Stack: Next.js 16 + TypeScript strict, Supabase (Mumbai: Postgres, RLS, pgvector, Vault, Auth), self-hosted n8n, a pg-boss worker, one India VPS. The owner is the project lead.

## Every session

1. The SessionStart hook prints docs/PROGRESS.md. If the project lead says "Resume", continue from its "Next step".
2. "Do task T-033" means: run `scripts/prd.sh --task T-033`. It prints the task and every PRD section on its Context line. Read those, check the files it names, then propose a plan of 5 to 8 lines and wait for the project lead's go.
3. Build, delegating to the subagents the task names. Run the checks. Finish with `/checkpoint`, then commit as `T-033: <title>`.

One task per session. The project lead runs `/clear` before the next one.

## Find things without filling the context

- PRD (docs/prd/, about 80,000 tokens in total): never Read a whole PRD file. Use `scripts/prd.sh <ID ...>`, `--task T-0xx`, `--grep "<words>"` or `--list <PREFIX>`. docs/prd/INDEX.md maps every ID to `file:first-last`.
- Code: docs/CODEMAP.md says where each module lives. `scripts/outline.sh <file>` lists a file's functions, types, tables or headings with line numbers. Read only the range you need.
- Library and platform APIs: ask the `docs-researcher` agent or use Context7. Never guess an API, a model ID, an n8n node parameter or a CLI flag.
- Wide searches across the repo: give them to a subagent (Explore or docs-researcher) and keep only its conclusion.
- Area rules in .claude/rules/ load by themselves when you touch matching files. Skills (`prd`, `checkpoint`, `new-automation`, `new-ai-task`, `deploy`) load when needed.

## Subagents (.claude/agents/)

| Agent | Model, effort | Use for |
|---|---|---|
| `db-engineer` | Opus, high | Migrations, RLS, SQL functions, Vault, repos |
| `ai-engineer` | Opus, medium | AI gateway, tasks, prompts, evals, the Ask loop |
| `security-reviewer` | Opus, high | Read-only review of auth, data, Brain, connector and AI-safety changes |
| `n8n-builder` | Sonnet, medium | n8n templates with the n8n-mcp tools, local n8n only |
| `ui-builder` | Sonnet, medium | Console, admin and demo pages, checked in a real browser |
| `test-engineer` | Sonnet, medium | Unit, access-rule and end-to-end tests; failing CI |
| `spec-reviewer` | Sonnet, medium | Read-only check of the work against the task's "Done when" |
| `docs-researcher` | Haiku, low | Current library and platform facts, with sources |

Give a subagent the task ID, the PRD IDs and the file paths, and ask for a report under 200 words. Run independent subagents in parallel.

## Commands

`pnpm dev` · `pnpm worker:dev` · `pnpm typecheck` · `pnpm lint` · `pnpm test` (or one file: `pnpm test tests/unit/x.test.ts`) · `pnpm test:e2e` · `pnpm db:reset` · `pnpm db:types` · `pnpm templates:sync` · `pnpm seed:demo` · `pnpm eval <taskId>` (spends real money: ask the project lead first).

## Hard rules

- Tenant isolation: every query is filtered by `tenantId`, RLS covers reads, writes run server-side after `requireRole()`, and a `tenant_id` from a request body is never trusted.
- Secrets live in Supabase Vault (client keys and tokens) or server env (ours). Never read or write `.env` files (a hook blocks it). Never log secrets, tokens, message bodies or CV text.
- Every LLM call goes through `src/server/ai` (`runTask()` or the Ask loop) with the client's own key and a budget check. Provider SDKs are imported only in `src/server/ai/providers/`.
- n8n never holds client credentials and never calls an LLM or a client app. It calls `/api/runtime/*` only.
- Migrations are new files only; never edit one that is on main. Never run `pnpm db:push:prod`, `supabase db reset --linked` or a deploy unless the project lead starts it.
- Tests and local runs never send real messages: use demo mode and `test_recipients`.
- No new paid service, infrastructure, ORM, AI framework or state library without the project lead ([ST-07]).
- Founder-facing text is plain English with no internal names (no "n8n", "tenant", "run_events").
- If the PRD and docs/DECISIONS.md don't settle something, choose the simplest option that meets "Done when", record it in DECISIONS.md and go on. Ask the project lead only when the choice changes money, data, security or what clients see.

## Done means ([BP-02])

`pnpm typecheck`, `pnpm lint` and `pnpm test` pass; every "Done when" item is checked; new logic has unit tests; nothing secret in code or logs; `/checkpoint` has updated docs/PROGRESS.md (plus DECISIONS.md and CODEMAP.md when needed); anything left undone is under "Follow-ups".

## Keep the context small

- Load a PRD section once; after a compaction, reload it rather than trust memory.
- Run `/checkpoint` before `/compact`, at the end of each task, and when `/context` shows the window about 60% full.
- Show command output in short form: `| tail -40`, one test file, `--reporter=dot`. Don't paste whole files or logs into replies.
- Reply in short paragraphs. Report what changed, what was checked, and what's next.
````

<!-- embed: .claude/rules/db.md -->
````markdown
---
paths:
  - "supabase/**"
  - "src/server/db/**"
  - "tests/unit/rls*"
---
# Database rules

Spec: DM-01 (principles), DM-08 (access rules), DM-10 (retention), plus the DM-0x section for the tables you touch. Load with `scripts/prd.sh`. The init migration is about 1,150 lines: grep for the table or function, then read only that range.

- Never edit a migration that is already on main. Add `supabase/migrations/YYYYMMDDHHMMSS_<what>.sql`. A hook blocks edits to merged migrations.
- Every tenant table: `tenant_id uuid not null`, an index starting with `tenant_id`, RLS enabled, and one SELECT policy using `is_tenant_member(tenant_id)`, `has_tenant_role(tenant_id, '<role>')` or, for Brain rows, `can_see_row(tenant_id, visibility, owner_user_id)`.
- No INSERT, UPDATE or DELETE policies for `authenticated`. Writes run server-side with the service role inside `src/server/db/repos/*`, after `requireRole()`.
- Every repo function takes `tenantId` first and filters by it, even where RLS would cover it.
- Secrets only through `app_create_secret` / `app_read_secret` / `app_update_secret` / `app_delete_secret`. Never a key or token column.
- SECURITY DEFINER functions: `set search_path = ''`, schema-qualified names, execute revoked from public, anon and authenticated, granted to service_role.
- Backward compatible only: add, backfill, switch the code, and remove in a later migration.
- After a change: `pnpm db:reset`, `pnpm db:types`, update the repos, extend `tests/unit/rls.test.ts`.
- Never `pnpm db:push:prod` (the project lead only), never `supabase db reset --linked`, never edit prod in the Supabase dashboard.
````

<!-- embed: .claude/rules/api-runtime.md -->
````markdown
---
paths:
  - "src/app/api/**"
  - "src/server/runtime/**"
---
# API and Runtime rules

Spec: RT-05 (runtime auth), RT-06 (runs), RT-07 (actions), RT-08 (approvals), RT-09 (public hooks), RT-10 (errors). Load only the ones you touch.

- `/api/runtime/*` is internal: n8n only. Check the Host header against `RUNTIME_ALLOWED_HOSTS`, then the per-instance bearer token (hashed compare) before anything else. Caddy also returns 404 for it from outside.
- Validate every body with zod first. Errors are `{ error: { code, message } }` with the status and codes from [RT-10]. Never return provider errors, stack traces or secrets.
- Everything is tenant-scoped from the token or session: never trust a `tenant_id` in a request body.
- Side-effect actions go through the pipeline in [RT-07] (enabled check, opt-out and suppression, demo mode, handler, run event, idempotency). Never call a connector from a route directly.
- Public hooks (`/api/hooks`, `/api/whatsapp`, `/api/slack`) verify signatures or secrets before parsing, answer fast, and queue the work as a job.
- Log with pino using `tenantId`, `runId` and `requestId`. Never log tokens, message bodies or CV text.
- Each route has a unit test for auth failure, validation failure and the happy path.
````

<!-- embed: .claude/rules/ui.md -->
````markdown
---
paths:
  - "src/app/**/*.tsx"
  - "src/components/**"
---
# Console UI rules

Spec: UI-01 (design tokens), UI-02 (layout), UI-16 (formatting and states checklist), plus the page's own UI-xx section and the AU-02 permission rows it needs.

- Server components by default. Client components only for interaction; they never import `src/server/**`.
- Mutations are server actions or route handlers that call `requireRole()`, validate with zod and write an audit row. Never write to Supabase from the browser.
- Use shadcn/ui components and the design tokens. No new colours, fonts or one-off spacing.
- Every list and page has loading, empty, error and no-permission states ([UI-16]).
- Money with `formatINR()`, times with `formatInTz()` in the tenant's time zone.
- Hide what the role can't do, and still enforce it on the server.
- Founder-facing words: plain English, no internal names (no "n8n", "run_events", "tenant").
- Check the page in the Playwright MCP browser at 1440 px and 390 px before saying it's done.
````

<!-- embed: .claude/rules/ai.md -->
````markdown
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
````

<!-- embed: .claude/rules/n8n.md -->
````markdown
---
paths:
  - "n8n/**"
  - "src/server/n8n/**"
  - "src/automations/**"
---
# n8n and automation rules

Spec: RT-02 (n8n setup), RT-03 (template rules), RT-04 (deploy), AM-00 (automation anatomy), plus the automation's AM-xx section.

- n8n orchestrates, WeFlow code acts. Workflows only trigger, branch, wait, loop and call `/api/runtime/*` over HTTP. No client credentials, no LLM nodes, no direct calls to Gmail, WhatsApp, Slack or CRMs.
- Build and change templates in the local dev n8n through the `n8n-builder` agent and the n8n-mcp tools. Never hand-write or hand-edit workflow JSON beyond placeholder fixes, and never guess node parameters or typeVersions.
- Exported templates drop `id`, `active`, `versionId`, `meta`, `pinData` and `tags`, and use the placeholders in [RT-03].
- Every role JSON has test payloads in `n8n/templates/<key>/test-payloads/`, and the template lint test passes.
- Changing a template or its settings bumps the automation `version` in `definition.ts`.
- Never point the n8n-mcp server or `src/server/n8n` tests at production n8n.
````

<!-- embed: .claude/rules/brain.md -->
````markdown
---
paths:
  - "src/server/brain/**"
  - "src/app/**/brain/**"
---
# Company Brain rules

Spec: BR-01 (what the Brain is), BR-02 (visibility), BR-04 (chunking and embeddings), BR-11 (privacy), BR-12 (retention), plus the section for the part you touch.

- Visibility is `company` or `personal`. Personal rows are seen only by their owner: never by other members, tenant owners or agency staff, and never in digests or a shared-channel Slack Ask.
- Every query goes through `brain_search()` or repo functions that apply `can_see_row()`. No raw selects on Brain tables.
- Ingest respects each source's sync cursor and backfill window, is idempotent, and skips excluded channels and labels.
- Embeddings are local (`EMBEDDING_MODEL`, 384 dimensions, "query: " and "passage: " prefixes). Changing the model means a re-embed job, never mixed vectors.
- Nightly understanding uses batches where allowed and respects `brain.max_items_per_night` and the tenant budget.
- Answers cite their sources. If the Brain doesn't know, it says so.
````

<!-- embed: .claude/rules/connectors.md -->
````markdown
---
paths:
  - "src/server/connectors/**"
  - "src/app/api/oauth/**"
  - "src/app/api/whatsapp/**"
  - "src/app/api/slack/**"
---
# Connector rules

Spec: CN-01 (ConnectorDef), CN-02 (secret and config shapes), the connector's own CN-xx or CH-xx section, and SC-04 (platform rules).

- Tokens and keys live only in Vault (via `src/server/secrets/vault.ts`). The `connections` row keeps config and a secret ID, nothing secret.
- Client-owned apps: the client's Google OAuth client, Slack app and WhatsApp Business account. WeFlow never shares one app across clients.
- OAuth: PKCE plus a signed `state` (`OAUTH_STATE_SECRET`), exact redirect URIs, least scopes from the scopes table.
- Verify webhook signatures (Meta app secret, Slack signing secret) before parsing. Reject old timestamps.
- Respect rate limits with backoff. On 401 or revoked access, mark the connection `error`, notify the tenant and stop retrying.
- WhatsApp: templates outside the 24-hour window, human handoff available, no debt collection, never ask for PAN, Aadhaar or account numbers in chat.
- Every connector has a `healthCheck()` and unit tests with recorded fixtures (msw). No live calls in tests.
````

<!-- embed: .claude/rules/prd-docs.md -->
````markdown
---
paths:
  - "docs/**"
---
# PRD and docs rules

- PRD headings are `## [ID] Title`. Never renumber or reuse an ID. New sections go at the end of their chapter with the next free number.
- After any edit in docs/prd/, run `scripts/prd.sh --index` so INDEX.md line ranges stay right.
- Change the PRD only when the project lead agrees or a task says so, and say which IDs changed in the pull request.
- docs/PROGRESS.md stays under 60 lines (use the `checkpoint` skill). docs/DECISIONS.md is append-only. docs/CODEMAP.md has one line per folder or module.
````

## [CC-08] Context and indexing: load only what's needed

The PRD is about 80,000 tokens and the code will grow past that. An agent that reads whole files fills its window, gets compacted mid-task and forgets details. This system makes every load small and targeted, and keeps the working state on disk, where it survives `/clear`, compaction and crashes.

1. **Stable IDs.** Every PRD section starts with `## [ID] Title` (`RT-06`, `AI-08`, `T-033`). IDs never change and are never reused. Code and docs cite them.
2. **The index.** `docs/prd/INDEX.md` lists every ID with its title and exact `file:first-last` lines. `scripts/prd.sh --index` regenerates it; CI fails if it is stale, if an ID is duplicated, or if a reference points nowhere (`scripts/prd.sh --check`).
3. **The loader.** `scripts/prd.sh RT-06 DM-03` prints just those sections. `--grep "send window"` finds sections by text. `--list AI` shows a chapter's contents. Agents without Bash read INDEX.md and open the file at that line range.
4. **Context packs.** Every build task lists the sections it needs on its "Context:" line. `scripts/prd.sh --task T-033` prints the task and its whole pack in one call: usually 3,000 to 8,000 tokens instead of 80,000.
5. **Code index.** `docs/CODEMAP.md` has one line per module. `scripts/outline.sh <file>` lists a file's functions, types, tables or headings with line numbers, so Claude reads only the function it needs. The order is always: grep or CODEMAP, then outline, then read the range.
6. **Area rules by path.** Database rules load only for database files, UI rules only for UI files ([CC-07]).
7. **Working memory on disk.** `docs/PROGRESS.md` (under 60 lines) holds the current task, next step, files in play, checks and questions. The `checkpoint` skill writes it; the SessionStart hook puts it back into the context on every start, resume, `/clear` and compaction. `docs/DECISIONS.md` is the append-only decision log. The PreCompact hook tells the summariser what to keep.
8. **Subagents for heavy reading.** Searches, doc lookups and reviews happen in subagents with their own windows; only their short reports come back.
9. **A safe stopping point.** The Stop hook won't let a turn end with new TypeScript errors unnoticed, so a session that dies leaves the code compiling and PROGRESS.md saying what's next.

What a typical session loads:

| Item | When | About |
|---|---|---|
| CLAUDE.md | Always | 1,500 tokens |
| Agent and skill descriptions | Always | 1,200 tokens |
| PROGRESS.md and git state (hook) | Session start | 600 tokens |
| One area rule | When matching files are touched | 300 tokens each |
| Task context pack | Start of the task | 3,000 to 8,000 tokens |
| Code ranges | While building | As needed, by range |

## [CC-09] Saving tokens and usage

- One task per session, then `/clear`. A fresh, small context is cheaper and smarter than a long one.
- Start with `scripts/prd.sh --task T-0xx`. Never read whole PRD files or big code files; outline first, then read the range.
- Let subagents do wide searches and lookups. `docs-researcher` on Haiku costs a fraction of the main session.
- Use the right model: Sonnet subagents for routine UI, tests and n8n; Opus only for database, AI and security; `opusplan` on UI-heavy days ([CC-02]).
- Keep CLAUDE.md short. Every line in it is paid for in every turn of every session.
- Don't switch models or edit CLAUDE.md mid-session; both throw away the prompt cache that makes long sessions cheap.
- Keep command output short: run one test file, use `--reporter=dot`, pipe long output through `tail -40`.
- Turn off MCP servers the session doesn't need (`/mcp`).
- Before `/compact`, run `/checkpoint`. Then `/compact keep T-033 status, files changed, decisions, next steps`.
- When Claude loops on the same error twice, stop it: "Stop. Summarise what you tried and give me two options." Then decide, or `/clear` and restart from PROGRESS.md.
- Check `/context` (what fills the window) and `/usage` (plan limits) once a day.

## [CC-10] What the project lead types

| You want | Type |
|---|---|
| Start a task | `Do task T-033` |
| Plan before building | Shift+Tab into plan mode, then `Plan task T-033` |
| Carry on after a break or crash | `claude --continue` (or `claude --resume` to pick a session), then `Resume` |
| Save state now | `/checkpoint` |
| Long session | `/checkpoint`, then `/compact keep T-033 status, files changed, decisions, next steps` |
| Next task | `/clear`, then `Do task T-034` |
| A quick fact | `Ask docs-researcher: in our n8n version, how does a Wait node resume on a webhook?` |
| Spec check | `Have spec-reviewer compare this branch with T-033` |
| Security check | `Have security-reviewer review this branch for T-041` |
| Review before merging | `/code-review` |
| An automation for one client | Write its AM section with Claude first, then `/new-automation <key>` |
| Change a prompt | `/new-ai-task <task.id>` |
| Ship to production | `/deploy` (you run `pnpm db:push:prod` yourself when it asks) |
| See context and usage | `/context`, `/usage` |
| Claude is going in circles | `Stop. Summarise what you tried and give me two options.` |
| Add a task to the plan | `Add a task to the build plan for <goal>: next free T number, same format, then reindex` |
