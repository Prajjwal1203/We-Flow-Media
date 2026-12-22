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
