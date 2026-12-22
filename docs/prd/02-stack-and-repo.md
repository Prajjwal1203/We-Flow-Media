# 02 · Tech stack, repo layout, conventions

## [ST-01] Stack

| Layer | Choice | Why |
|---|---|---|
| Language | TypeScript (strict), Node.js 24 LTS | One language everywhere; Claude Code is strongest here |
| Package manager | pnpm | Fast, strict |
| Web framework | Next.js 16 (App Router, Server Components, Server Actions, Route Handlers), `output: "standalone"` for Docker | Console, APIs and webhooks in one app |
| UI | Tailwind CSS v4, shadcn/ui, lucide-react, Recharts (via shadcn charts), TanStack Table, react-hook-form + zod | Fast, consistent, accessible |
| Validation | zod v4 (`z.toJSONSchema()` for tool and output schemas) | One schema for forms, APIs and AI outputs |
| Database | Supabase Postgres 15+ with `vector` (pgvector), Vault; Supabase Auth; Supabase Storage | Managed, India region, RLS |
| DB access | `@supabase/supabase-js` + `@supabase/ssr`, generated types (`supabase gen types typescript`) | No ORM layer to fight RLS |
| Jobs | `pg-boss` on the Supabase Postgres (session pooler connection) | Queue + cron with no Redis |
| Workflows | n8n 3.x self-hosted (Docker image pinned to a minor version), Postgres 16 for n8n | Visual, repeatable flows, waits, retries |
| AI SDKs | `@anthropic-ai/sdk` (official), `openai` (official) behind our adapter interface | New model rules land in official SDKs first |
| Embeddings | `@huggingface/transformers` running `Xenova/multilingual-e5-small` (384-d) in the worker. Fallback: `Xenova/all-MiniLM-L6-v2` (384-d, English) | Zero API cost, works with any client key |
| Slack | `@slack/web-api` + our own signature verification in route handlers | Simple in Next.js; Bolt's receiver isn't needed |
| Google | `@googleapis/gmail`, `@googleapis/calendar`, `@googleapis/drive`, `@googleapis/sheets`, `google-auth-library` | Smaller than full `googleapis` |
| Other connectors | `@hubspot/api-client`, `@notionhq/client`, `@linear/sdk`, `razorpay`, `stripe`, plain `fetch` for WhatsApp Cloud API, Zoho, Apollo, IndiaMART | Official where light |
| Files and text | `unpdf` (PDF text), `mammoth` (DOCX), `@mozilla/readability` + `linkedom` (HTML), `robots-parser` | Text extraction |
| Phones, dates, money | `libphonenumber-js` (default region IN), `date-fns` + `@date-fns/tz` | E.164, IST |
| Email | `resend` (WeFlow's system email); `nodemailer` `MailComposer` only, to build MIME for the Gmail API | Invites and alerts; client emails sent as the client |
| Logging and errors | `pino`, `@sentry/nextjs` (web + worker) | Cheap observability |
| Tests | `vitest`, `@playwright/test`, `msw` | Unit, e2e, HTTP mocks |
| Infra | Docker Compose, Caddy 2, GitHub (private repo), deploy by SSH script | No platform fees |

## [ST-02] Version policy

- At scaffold time, install the **latest stable** release of every dependency and commit the lockfile. Record the major versions in `docs/DECISIONS.md`.
- Pin the n8n image to a minor version (for example `docker.n8n.io/n8nio/n8n:3.7`). Upgrade on purpose, after reading n8n's release notes and running the template test suite ([RT-03]).
- Patch Next.js security releases within a week of release.
- **Never write library code from memory when unsure.** Check the installed version's docs (Context7 MCP, the package README, or official docs) through the `docs-researcher` agent.

## [ST-03] Repo layout

```
weflow/
  CLAUDE.md                     # short project instructions (under 150 lines)
  .claude/                      # agents, skills, rules, hooks, settings
  .mcp.json                     # MCP servers for Claude Code
  docs/
    prd/                        # this PRD, one file per area, sections with IDs
    PROGRESS.md                 # current task + handoff note (always short)
    DECISIONS.md                # one line per decision
    CODEMAP.md                  # one line per folder/module: what lives there
    runbooks/                   # deploy, restore, onboarding
  infra/
    docker-compose.yml          # prod: caddy, web, worker, n8n, n8n-postgres
    docker-compose.dev.yml      # local n8n + n8n-postgres
    Caddyfile
    deploy.sh  backup-n8n.sh  backup-supabase.sh  n8n.env.example
  supabase/
    config.toml  migrations/  seed.sql
  n8n/
    templates/<automation_key>/<role>.json   # exported workflow templates
    system/error-reporter.json
  scripts/
    prd.sh                      # print PRD sections by ID; --task, --grep, --index, --check
    outline.sh                  # list a code file's parts with line numbers
    sync-embeds.mjs             # keep files embedded in the PRD identical to the real files
    db-push-prod.sh             # The project lead only: apply migrations to production
    sync-templates.ts           # upsert automation_templates from code
    seed-demo.ts                # demo tenant with realistic data
  src/
    app/
      (auth)/login/  auth/callback/  invite/[token]/
      (console)/t/[slug]/{overview,automations,approvals,inbox,leads,hiring,
                          outbound,invoices,meetings,brain,connections,team,
                          billing,settings}/
      admin/{tenants,templates,demo-bots,health,models}/
      demo/[code]/
      api/
        runtime/{runs,ai,actions,approvals,config,system}/   # internal only
        hooks/[publicId]/[hook]/
        whatsapp/[tenantId]/
        slack/[tenantId]/{events,interactivity,commands}/
        oauth/google/{start,callback}/
        ask/  demo/[code]/chat/  health/
    server/                     # server-only code ("server-only" import)
      db/{clients.ts,types.ts,repos/*}
      auth/{session.ts,require-role.ts,agency.ts}
      secrets/vault.ts
      audit.ts  entitlements.ts  notifications/
      n8n/{client.ts,deploy.ts,templates.ts}
      runtime/{auth.ts,runs.ts,approvals.ts,actions/registry.ts}
      ai/{gateway.ts,agent.ts,models.ts,budget.ts,cache.ts,
          providers/{anthropic.ts,openai.ts,types.ts},tasks/*.ts}
      connectors/{google,slack,whatsapp,hubspot,zoho,notion,linear,
                  razorpay,stripe,apollo,indiamart,web}/
      brain/{ingest/*,chunk.ts,embed.ts,search.ts,understand.ts,
             pages.ts,promises.ts,signals.ts,digest.ts,visibility.ts}
      ask/{tools.ts,run.ts}
      jobs/{boss.ts,definitions.ts,schedules.ts}
    automations/<automation_key>/{definition.ts,actions.ts,README.md}
    components/{ui/*,console/*}
    lib/{format.ts,phone.ts,ids.ts,errors.ts}
    worker/index.ts
  tests/{unit,e2e,evals}/
```

## [ST-04] Coding conventions

- All server code imports `"server-only"`. Never import `src/server/**` from client components.
- Route handlers and server actions validate input with zod first. Return typed errors as `{ error: { code, message } }` with the correct HTTP status.
- Use `requireRole()` before every Console mutation ([AU-05]). Write an audit row for every mutation ([AU-06]).
- Service-role DB access only through `src/server/db/repos/*` functions, which take `tenantId` first. No raw service-role queries in routes.
- Money: integers in paise for billing, `numeric` in the DB for invoices. Format with `formatINR()`.
- Time: `timestamptz` in the DB, display with the tenant's time zone through `formatInTz()`.
- IDs: `uuid` primary keys. Public IDs for URLs (`public_id`) are 16-char base62 random strings.
- Errors: throw `AppError(code, message, status)`. Never leak provider errors or secrets to clients.
- Logs: `pino` with `tenantId`, `runId` and `requestId` fields. Never log secrets, tokens, full message bodies or CV text.
- Tests: every server module with logic gets unit tests. Every user flow in the build plan gets one Playwright test.
- Small files: one route or one module per file, ideally under 300 lines.

## [ST-05] Environment variables

`web` and `worker` (from `.env`; never committed):

```
NODE_ENV=production
GIT_SHA=                              # baked in at build time by infra/deploy.sh; /api/health shows it
APP_URL=https://app.<domain>
NEXT_PUBLIC_SUPABASE_URL=
NEXT_PUBLIC_SUPABASE_ANON_KEY=        # or publishable key, per current Supabase docs
SUPABASE_SERVICE_ROLE_KEY=            # or secret key
DATABASE_URL=                         # Supabase session pooler URL, for pg-boss only
N8N_INTERNAL_URL=http://n8n:5678                # local dev: http://localhost:5678
N8N_RUNTIME_BASE=http://web:3000/api/runtime    # what n8n calls; local dev: http://host.docker.internal:3000/api/runtime
N8N_API_KEY=                          # n8n API key with workflow + credential scopes
N8N_SYSTEM_TOKEN=                     # random 32+ chars; n8n error-reporter → /api/runtime/system/*
RUNTIME_ALLOWED_HOSTS=web,localhost   # Host header check for /api/runtime/*; local dev adds host.docker.internal
RESEND_API_KEY=
EMAIL_FROM="WeFlow <no-reply@<domain>>"
SENTRY_DSN=
WEFLOW_DEMO_ANTHROPIC_KEY=            # WeFlow's own key, ONLY for demo tenant and demo bots
DEMO_MONTHLY_CAP_USD=20
HF_HOME=/models                       # transformers.js model cache (volume)
USD_INR_DEFAULT=88                    # display conversion for ₹ estimates; change here and restart
OAUTH_STATE_SECRET=                   # random 32+ chars; signs OAuth state ([CN-03])
HEALTH_REPORT_TOKEN=                  # backup scripts report success to /api/health/backup
SEED_AGENCY_ADMIN_EMAIL=              # The project lead's login email; seeded as agency_admin ([AU-04])
WA_DEFAULT_GRAPH_VERSION=v24.0        # check Meta's current version at build time ([CH-04])
# local/dev only, never on the VPS:
EVAL_ANTHROPIC_KEY=                   # The project lead's own key for `pnpm eval` ([AI-12])
EVAL_OPENAI_KEY=
```

Compose variables (`infra/.env` on the VPS, read by `docker compose`; never committed):

```
WEFLOW_DOMAIN=app.<domain>            # the Console host Caddy serves
ACME_EMAIL=                           # for Let's Encrypt notices
N8N_IMAGE_TAG=                        # pinned n8n 3.x minor, for example 3.7 ([ST-02])
N8N_DB_PASSWORD=                      # random 32+ chars; used by n8n-postgres and passed to n8n
```

n8n (`infra/n8n.env`; the database password comes from `N8N_DB_PASSWORD` through compose):

```
DB_TYPE=postgresdb
DB_POSTGRESDB_HOST=n8n-postgres
DB_POSTGRESDB_DATABASE=n8n
DB_POSTGRESDB_USER=n8n
N8N_ENCRYPTION_KEY=                   # random 32+ chars, back it up offline
GENERIC_TIMEZONE=Asia/Kolkata
TZ=Asia/Kolkata
N8N_HOST=localhost
N8N_PROTOCOL=http
WEBHOOK_URL=http://n8n:5678/          # internal; resume URLs are called by the worker
EXECUTIONS_DATA_PRUNE=true
EXECUTIONS_DATA_MAX_AGE=336           # hours (14 days)
N8N_DIAGNOSTICS_ENABLED=false
N8N_PERSONALIZATION_ENABLED=false
N8N_SSRF_PROTECTION_ENABLED=true
N8N_SSRF_ALLOWED_HOSTNAMES=web        # allow calls to our runtime API only
N8N_PUBLIC_API_DISABLED=false
```

Check each n8n variable against the docs for the pinned n8n version during task [T-012].

## [ST-06] Commands

| Command | Does |
|---|---|
| `pnpm dev` | Next.js dev server |
| `pnpm worker:dev` | Worker with watch mode |
| `pnpm typecheck` | `tsc --noEmit` |
| `pnpm lint` | ESLint |
| `pnpm test` | Vitest unit tests |
| `pnpm test:e2e` | Playwright |
| `pnpm eval <taskId>` | Run AI task fixtures against a real key (costs cents; ask first) |
| `pnpm db:types` | `supabase gen types typescript --local > src/server/db/types.ts` |
| `pnpm db:reset` | `supabase db reset` (local only) |
| `pnpm templates:sync` | Upsert `automation_templates` from `src/automations/*/definition.ts` |
| `pnpm seed:demo` | Create or refresh the demo tenant |
| `pnpm db:push:prod` | Apply migrations to production. **The project lead only**, in their own terminal; agents are denied ([SC-07]) |
| `scripts/prd.sh <ID…>` | Print PRD sections (`--task T-0xx`, `--grep`, `--list`, `--index`, `--check`) |
| `scripts/outline.sh <file>` | A file's functions, types, tables or headings with line numbers |

## [ST-07] Libraries: allowed and not allowed

- Allowed without asking: anything in [ST-01] and small utilities (under 50 KB, actively maintained).
- Ask the project lead first (write the question in `docs/PROGRESS.md`): any paid service, any new infrastructure, any ORM, any AI framework (LangChain, LlamaIndex, Vercel AI SDK, Mastra), any state library beyond React state and URL params.
- Not allowed: storing secrets in env for client data, client-side Supabase writes, `any` types in exported functions, disabling RLS.
