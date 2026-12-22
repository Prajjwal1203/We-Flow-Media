# WeFlow: start here

This is the starter pack for building the WeFlow Console with Claude Code: the full PRD, the database schema, the Claude Code setup (agents, skills, rules, hooks, MCP) and the server files. Copy it into a new private GitHub repo and follow the steps below.

## What's inside

| Path | What it is |
|---|---|
| `docs/prd/` | The PRD in 17 chapters with 218 numbered sections (`[RT-06]`, `[T-033]` ...). Start with `00-overview.md`. `INDEX.md` lists every section with its lines |
| `docs/prd/15-build-plan.md` | 59 build tasks in 7 milestones, each with its context pack and "Done when" |
| `docs/prd/16-claude-code-setup.md` | The Claude Code setup: models, the 8 agents' full prompts, skills, hooks, MCP, context system, what to type |
| `supabase/migrations/` | The tested schema: 50 tables, access rules (RLS), search and Vault functions |
| `CLAUDE.md`, `.claude/`, `.mcp.json` | Claude Code instructions, agents, skills, area rules, hooks, permissions, MCP servers |
| `docs/PROGRESS.md`, `DECISIONS.md`, `CODEMAP.md` | Handoff note, decision log (D1-D25), code map |
| `scripts/` | `prd.sh` (load PRD sections by ID), `outline.sh` (file outline), `sync-embeds.mjs`, `db-push-prod.sh` (project lead only) |
| `infra/` | Docker Compose for the VPS and for local n8n, Caddyfile, deploy with rollback, backups |
| `slack/app-manifest.yaml` | The Slack app each client creates in their own workspace |

## Start

1. Do the one-time setup in [CC-01]: `scripts/prd.sh CC-01` prints it (about an hour).
2. In the repo, run `claude` and type `Do task T-001`.
3. One task per session: when a task is merged, `/clear` and type the next one. `docs/PROGRESS.md` always says where you are.

## Reading the PRD

- `scripts/prd.sh --list` shows every section. `scripts/prd.sh OV-01 OV-04` prints sections. `scripts/prd.sh --task T-033` prints a task and everything it needs.
- Order for a human read: 00 overview, 01 architecture, 12 automations, 09 Brain, 13 packages, 15 build plan, 16 Claude Code setup.

## The plan in one table

| Milestone | Weeks | Outcome |
|---|---|---|
| M0 Foundations | 1-2 | Repo, database, login, Console shell, admin, worker, CI |
| M1 Runtime and AI | 3-5 | n8n runtime, actions, approvals, AI gateway with client keys |
| M2 Channels | 6-8 | Google, Slack, WhatsApp, first automation live |
| M3 Sellable | 9-11 | WhatsApp agent, meeting actions, Ask, demo bots, production. Start selling |
| M4 Admin automations | 12-14 | Invoice chaser, hiring screener, founder brief, outbound research, billing records |
| M5 Brain Lite | 15-17 | Slack, Gmail, Drive, Calendar into the Brain; daily briefs |
| M6 Brain Full | 18-20 | Pages, promises, risks, more connectors, security pass |

Running cost for the MVP: about ₹100 a month (just the domain). It uses Oracle Cloud's free server and the free plans of Supabase, Cloudflare, Resend and Sentry ([AR-05]). After the first paying client, about ₹3,500-4,000 a month with Supabase Pro. Clients pay for their own AI and WhatsApp usage.

## Rules that never bend

Tenant data never crosses tenants. Client keys and tokens live only in Supabase Vault. n8n never holds client credentials. Production migrations are applied only by the project lead (`pnpm db:push:prod`).
