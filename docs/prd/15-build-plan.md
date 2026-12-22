# 15 · Build plan

## [BP-00] How to run one task

One task = one fresh Claude Code session = one branch = one pull request.

1. `git checkout main && git pull && git checkout -b t-033-lead-responder`
2. `claude`, then `/clear` if the session isn't new.
3. Type: **`Do task T-033`**. Claude runs `scripts/prd.sh --task T-033`, which prints the task and every section in its context pack, opens only the files it names, and proposes a short plan. Approve or correct the plan.
4. Claude builds, delegating to the subagents the task names ([CC-03]), and runs the checks (`pnpm typecheck`, `pnpm lint`, `pnpm test`, plus the task's own checks).
5. Claude runs `/checkpoint` (updates `docs/PROGRESS.md`, and `docs/DECISIONS.md` and `docs/CODEMAP.md` if needed) and commits as `T-033: <title>`.
6. Open the pull request. Optionally run `/code-review` and, for auth, data, Brain, connector or AI-safety changes, ask the `security-reviewer` agent.
7. Merge, then start the next task with `/clear`.

If a session gets long, run `/compact keep task T-033 status, files changed, decisions, next steps`. If a session dies, start a new one and type `Resume`: the SessionStart hook loads `docs/PROGRESS.md` ([CC-06]).

## [BP-01] Milestones

Estimates assume about 15 hours a week with Claude Code doing most of the coding. Slips are normal; the order matters more than the dates.

| Milestone | Weeks (from 22 Dec 2026) | Outcome | Tasks |
|---|---|---|---|
| M0 Foundations | 1–2 | Repo, database, login, Console shell, admin, worker, CI | T-001 to T-011 |
| M1 Runtime and AI | 3–5 | n8n runtime, actions, approvals, AI gateway with client keys, automation pages | T-012 to T-025 |
| M2 Channels + first automation | 6–8 | Google, Slack, WhatsApp, notifications, `lead_responder` live | T-026 to T-034 |
| **M3 Sellable Automate** | 9–11 | `whatsapp_agent`, `meeting_actions`, Ask over automations, demo tenant and demo bots, production go-live. **Start selling.** | T-035 to T-041 |
| M4 Admin automations | 12–14 | `invoice_chaser`, `hiring_screener`, `founder_brief`, `outbound_research`, billing records | T-042 to T-047 |
| M5 Brain Lite | 15–17 | Slack, Gmail, Drive, Calendar into the Brain; Ask over company knowledge; daily briefs (Operate package) | T-048 to T-053 |
| M6 Brain Full + hardening | 18–20 | Pages, promises, risks, more connectors, OpenAI agent loop, security pass (AI-First package) | T-054 to T-059 |

## [BP-02] Task format and definition of done

Each task section has: milestone, the subagents to use, dependencies, the **context pack** (PRD section IDs to load with `scripts/prd.sh`, plus code files), the steps, and **Done when** (acceptance checks).

Definition of done for every task:
- `pnpm typecheck`, `pnpm lint` and `pnpm test` pass. New logic has unit tests; new user flows have a Playwright test where the task says so.
- Every "Done when" item is checked and noted in the pull request description.
- No secrets in code or logs. Tenant isolation holds (queries filtered by `tenantId`; RLS untouched or extended with tests).
- `docs/PROGRESS.md` updated by `/checkpoint`. Choices not covered by the PRD are one line each in `docs/DECISIONS.md`. New folders are listed in `docs/CODEMAP.md`.
- Anything left undone is written in PROGRESS.md under "Follow-ups", never silently dropped.

## [T-001] Scaffold the repo

M0 · Agents: main session (Opus), `docs-researcher` · Depends on: none
Context: OV-06, ST-01, ST-02, ST-03, ST-04, ST-06, ST-07, CC-01 · Files: CLAUDE.md, `.claude/`, `docs/`
1. Create the Next.js 16 app (App Router, TypeScript strict, `src/` dir, `output: "standalone"`) with pnpm, Node 24. Add Tailwind v4, shadcn/ui (init + button, input, card, dialog, sheet, table, tabs, badge, switch, dropdown-menu, toast/sonner, form, select, textarea, tooltip, skeleton), lucide-react, zod v4, react-hook-form, TanStack Table, date-fns + @date-fns/tz, pino, vitest, @playwright/test, msw, ESLint + Prettier.
2. Create the folder layout of [ST-03] with placeholder `index.ts` files where needed. Add the ESLint rule that blocks importing `@anthropic-ai/sdk` and `openai` outside `src/server/ai/providers/` and `src/server/**` from client components.
3. Add `package.json` scripts from [ST-06] (stubs for later ones). Add `.env.example` from [ST-05].
4. Keep the existing `CLAUDE.md`, `.claude/`, `.mcp.json`, `docs/`, `infra/`, `scripts/` and `slack/` from the starter pack. Add `.prettierrc` and make sure `node_modules/.bin/prettier` and `tsc` exist (the hooks use them, [CC-06]).
Done when: `pnpm dev` shows a placeholder page; `pnpm typecheck && pnpm lint && pnpm test` pass; the import rule fails on a test file that breaks it; `scripts/prd.sh --check` and `node scripts/sync-embeds.mjs --check` pass; major versions recorded in `docs/DECISIONS.md`.

## [T-002] Database: migration, types, seed

M0 · Agents: `db-engineer` · Depends on: T-001
Context: DM-01, DM-02, DM-08, DM-09 · Files: `supabase/migrations/20261221000001_init.sql`, `supabase/seed.sql`
1. The project lead starts this session with `WEFLOW_ALLOW_MIGRATION_EDIT=1 claude`, because the init migration has never been applied anywhere and may be fixed in place (the protect hook allows it only with this flag, [CC-06]). Never use the flag after the first `supabase db push`. Then `supabase init` (keep the existing migrations folder), `supabase start`, `supabase db reset`. Fix only real errors in the migration (it was tested on Postgres 16 + pgvector; Supabase's versions may differ). If pgvector ≥ 0.8, add a migration setting `hnsw.iterative_scan = relaxed_order` inside the two search functions.
2. `pnpm db:types` → `src/server/db/types.ts`. Create `src/server/db/clients.ts` (server client with cookies via `@supabase/ssr`; service-role client, server-only).
3. `supabase/seed.sql`: nothing tenant-specific. A script `scripts/seed-agency-admin.ts` makes `SEED_AGENCY_ADMIN_EMAIL` an `agency_admin` after first login.
Done when: `supabase db reset` runs clean; types generate; a smoke test inserts a tenant with the service client and reads it back.

## [T-003] Access-rule tests

M0 · Agents: `test-engineer`, `db-engineer` · Depends on: T-002
Context: DM-08, BR-02, AU-02 · Files: `tests/unit/rls.test.ts`
1. Test helper: create users in local Supabase Auth and get sessions for owner, viewer and outsider of tenant A, owner of tenant B, and an agency admin.
2. Cover the 5 rules of [DM-08] and the personal-visibility rules of [BR-02] on `brain_items`, `brain_chunks`, `brain_search()`, `connections`, `ask_threads`.
3. Prove authenticated users can't call `app_read_secret()` or write any table directly.
Done when: all access tests pass and run in CI against `supabase start`.

## [T-004] Login, sessions, role checks

M0 · Agents: main session, `security-reviewer` (review) · Depends on: T-002
Context: AU-01, AU-04, AU-05, AU-06, SC-01 · Files: `src/server/auth/*`, `src/app/(auth)/*`
1. Login page: Google and email OTP via Supabase Auth (Resend SMTP configured in the Supabase dashboard; document it in `docs/runbooks/deploy.md`). `auth/callback` route.
2. `getSessionUser`, `requireRole`, `requireAgency` exactly as [AU-05]. Middleware refreshes sessions.
3. Tenant picker after login (`/` → the user's tenants, or `/admin` for agency staff).
Done when: a Playwright test logs in with an OTP from local Inbucket/Mailpit; role checks have unit tests for every role; the security review has no blocking findings.

## [T-005] Invitations and Team page

M0 · Agents: main session, `ui-builder` · Depends on: T-004
Context: AU-02, AU-03, UI-12, PK-02 · Files: `src/app/(console)/t/[slug]/team/*`, `src/app/invite/[token]/*`
1. Invite flow per [AU-03] (token hash, 7 days, email must match, seat limit).
2. Team page: members, roles, pending invites, resend, revoke, change role, remove (last-owner rule).
Done when: invite → accept → member appears (Playwright); seat limit and last-owner rule unit-tested; audit rows written.

## [T-006] Console shell and design system

M0 · Agents: `ui-builder` · Depends on: T-004
Context: UI-01, UI-02, UI-16 · Files: `src/components/console/*`, `src/app/(console)/t/[slug]/layout.tsx`
1. Tokens from [UI-01] as CSS variables and Tailwind theme; dark only.
2. Sidebar and top bar from [UI-02] with plan-based locked items; tenant switcher; user menu; mobile layout.
3. Shared components: page header, empty state, error state, skeletons, stat card, status pill, money and date formatters (`src/lib/format.ts`).
Done when: every nav item opens a placeholder page with the right empty state; Playwright screenshot test of the shell at desktop and mobile widths.

## [T-007] Audit log and notifications core

M0 · Agents: main session · Depends on: T-004
Context: AU-06, CH-05 · Files: `src/server/audit.ts`, `src/server/notifications/*`
1. `audit()` helper and the audit log page tab.
2. `notify()` with dedupe ([CH-05]); the bell with unread count and a list; resolve by dedupe key. Dispatch to Slack and email comes in T-029.
Done when: unit tests for dedupe and resolve; the bell shows new notifications without a reload (poll every 30 s).

## [T-008] Admin: tenants, view-as, onboarding checklist

M0 · Agents: main session, `ui-builder` · Depends on: T-005
Context: PK-04, PK-05, AU-04, PK-01, PK-02 · Files: `src/app/admin/*`, `src/server/entitlements.ts`
1. `/admin/tenants` list and create ([PK-04]); `/admin/tenants/<id>` with plan, overrides and status.
2. View-as with the banner ([AU-04]), audited.
3. `getEntitlements` and `assertEntitlement` ([PK-02]) with unit tests.
4. Onboarding checklist component on Overview.
Done when: agency admin creates a tenant and invites the owner end to end; view-as is audited; entitlement unit tests pass.

## [T-009] Settings pages

M0 · Agents: `ui-builder` · Depends on: T-006
Context: UI-14, DM-02, SC-03 · Files: `src/app/(console)/t/[slug]/settings/*`
1. Company profile form validated by zod `TenantProfile` (including `billing` and `postal_address`).
2. Notifications tab (Slack pickers disabled until Slack is connected), Approvals tab, Privacy tab (Brain consent record, export and delete request), Security tab, Audit tab.
Done when: profile saves and reloads; consent record stores who, when and the notice text; all saves audited.

## [T-010] Worker, jobs, health

M0 · Agents: main session · Depends on: T-002
Context: RT-13, SC-06, ST-05 · Files: `src/worker/index.ts`, `src/server/jobs/*`, `src/app/api/health/*`
1. pg-boss on `DATABASE_URL`; a job registry (`defineJob(name, schema, handler, {schedule?, concurrency?, retry})`); schedules from [RT-13].
2. Worker heartbeat and `system.health` job; `/api/health` per [SC-06].
Done when: a sample job runs and retries; `/api/health` returns 503 when the worker is stopped.

## [T-011] CI, Sentry, infra files, VPS

M0 · Agents: main session, `docs-researcher` · Depends on: T-010
Context: SC-01, SC-05, SC-06, SC-07, AR-05, RT-02 · Files: `infra/*`, `.github/workflows/*`
1. GitHub Actions CI per [SC-07], including `scripts/prd.sh --check` and `node scripts/sync-embeds.mjs --check`. Sentry in web and worker with scrubbing.
2. Finish `infra/docker-compose.yml`, `Caddyfile`, `deploy.sh`, backup scripts (from the starter pack). Dockerfiles for web (standalone) and worker.
3. Write `docs/runbooks/deploy.md` (create the Oracle Cloud Always Free A1 VM in the Hyderabad or Mumbai home region, open ports 80 and 443 in the VCN and the instance firewall, hardening per [SC-01]) and `docs/runbooks/rebuild-server.md` (a fresh VM to a running stack from this repo and the latest backups in under an hour, [AR-05]). Dockerfiles must build for arm64. The project lead creates the Oracle account and VM, buys the domain (or uses `<ip>.sslip.io` at first) and runs the steps.
Done when: CI is green on a PR; `docker compose up` works on the VPS with Caddy serving HTTPS on `app.<domain>`; `/api/runtime/*` returns 404 from the internet.

## [T-012] Local n8n and n8n API client

M1 · Agents: `n8n-builder`, `docs-researcher` · Depends on: T-011
Context: RT-02, ST-05, SC-04 · Files: `infra/docker-compose.dev.yml`, `infra/n8n.env.example`, `src/server/n8n/client.ts`
1. Run n8n (pinned 3.x minor) with Postgres locally. Check every n8n env variable in [ST-05] against the docs for that version; fix the list.
2. Typed client for the endpoints in [RT-04] (workflows CRUD, activate, deactivate, credentials create, patch, schema).
3. Build the system error reporter described in [RT-02] in the local n8n with the n8n-mcp tools (don't hand-write its JSON), export it to `n8n/system/error-reporter.json`, and import it on a clean n8n to prove the export works.
Done when: a test script creates, activates, deactivates and deletes a workflow and a credential on the local n8n; env list corrected in [ST-05].

## [T-013] Connections framework and Vault

M1 · Agents: main session, `security-reviewer` · Depends on: T-008
Context: CN-01, CN-02, CN-08, UI-11, SC-02 · Files: `src/server/connectors/*`, `src/server/secrets/vault.ts`
1. `ConnectorDef`, registry, `getConnection` with the 5-minute cache, save, replace and remove flows.
2. Connections page skeleton with cards per provider and status; personal connections section.
3. `connections.check` job with per-provider tests (stubs for providers built later).
Done when: saving a fake provider stores the secret in Vault (never in the table); removing deletes it; unit tests cover cache invalidation.

## [T-014] Runtime API: auth, runs, errors, watchdog

M1 · Agents: main session · Depends on: T-012
Context: RT-01, RT-05, RT-06, RT-10, RT-12 · Files: `src/app/api/runtime/*`, `src/server/runtime/*`
1. Token auth by hash with the 60-second cache and the Host check.
2. `runs/start` (with `send_window`), `events`, `finish` (metrics, minutes saved, failure notifications), `system/n8n-error`, `runs.watchdog`.
Done when: unit tests for duplicate `external_ref`, kill switch, send window calculation, metrics roll-up, watchdog.

## [T-015] Actions framework

M1 · Agents: main session · Depends on: T-014, T-013
Context: RT-07, RT-10, RT-11, SC-01 · Files: `src/server/runtime/actions/*`, `src/lib/safe-fetch.ts`
1. `defineAction` and the registry; side-effect pipeline (kill switch, opt-out and suppression, demo mode, handler, run event, idempotency key).
2. Generic actions that need no external app: `slack.post` (stub until T-027), `files.extract_text`, `web.fetch_page` with `safeFetch()`.
Done when: unit tests for each pipeline step, demo-mode simulation, idempotency replay, and `safeFetch` blocking private IPs and redirects to them.

## [T-016] Templates as code, sync, deploy

M1 · Agents: `n8n-builder`, main session · Depends on: T-014
Context: RT-03, RT-04, AM-00 · Files: `src/automations/*/definition.ts`, `scripts/sync-templates.ts`, `src/server/n8n/deploy.ts`, `tests/unit/templates.test.ts`
1. `defineAutomation` ([AM-00]) and `pnpm templates:sync`.
2. A tiny `hello_world` template (webhook → start run → event → finish) for testing.
3. Deploy service: credential, placeholders, create or update, activate, verify; pause, remove, rotate token. Job `automation.deploy`.
4. Template lint test ([RT-03] rules).
Done when: deploying `hello_world` for a test tenant creates a working workflow; posting to its webhook creates a succeeded run; redeploy updates in place; remove cleans up n8n.

## [T-017] Public ingress hooks

M1 · Agents: main session · Depends on: T-016
Context: RT-09, SC-01, SC-03 · Files: `src/app/api/hooks/[publicId]/[hook]/route.ts`
1. Lookup, rate limit, size limit, hook schema, honeypot and timing check, forward to n8n, `ingress.retry`.
2. The embeddable form snippet with the consent line and WhatsApp opt-in checkbox ([SC-03]).
Done when: unit tests for spam rules and limits; with n8n stopped, the payload is retried later and the caller still gets 202.

## [T-018] Approvals

M1 · Agents: main session, `ui-builder` · Depends on: T-016
Context: RT-08, UI-06, AU-02 · Files: `src/app/api/runtime/approvals/*`, `src/server/runtime/approvals.ts`, `src/app/(console)/t/[slug]/approvals/*`
1. Create endpoint, decide (atomic), `approval.resume` with retries, `approvals.expire`.
2. Approvals page with previews, edit fields, keyboard shortcuts.
Done when: a test workflow with a Wait node resumes with edited data after approval in the Console; double-decide is prevented; expiry resumes with `expired`.

## [T-019] Automations list, detail, settings form

M1 · Agents: `ui-builder` · Depends on: T-016
Context: UI-04, UI-05, AM-00, PK-02 · Files: `src/app/(console)/t/[slug]/automations/*`, `src/components/console/settings-form.tsx`
1. Cards with switch (enable or disable with n8n activate or deactivate), locked cards, missing-connection blocks.
2. Detail tabs: Overview, Runs (with the run Sheet), Settings (generated form), Activity; agency-only actions.
Done when: the `hello_world` automation can be toggled, configured and inspected; the settings form renders every supported field type (unit test with a sample schema).

## [T-020] Overview page and metrics

M1 · Agents: `ui-builder` · Depends on: T-019
Context: UI-03, RT-12, DM-03 · Files: `src/app/(console)/t/[slug]/overview/*`
Done when: the Overview shows hours saved with the ₹ estimate, per-automation key metrics and recent activity from seeded runs, respecting `history_days`.

## [T-021] AI gateway core

M1 · Agents: `ai-engineer` · Depends on: T-013
Context: AI-01, AI-02, AI-03, AI-05, AI-06, AI-07, AI-08, AI-10, PR-00 · Files: `src/server/ai/*`
1. Anthropic provider adapter following the request rules in [AI-03] (use the claude-api skill; never guess SDK calls).
2. Task registry, `toProviderSchema()`, `render.ts` (untrusted, masking), `checks.ts`, `runTask()` steps 1–13, cost, `ai_calls`, budget checks and alerts, response cache.
3. `/api/runtime/ai/[taskId]` route. One real task to prove it: `wa.conversation_summary` ([PR-03]).
Done when: unit tests (fake provider) for every `runTask` step, schema conversion on all registered tasks, masking patterns, cost formulas, and budget blocking; one real call through `pnpm eval wa.conversation_summary` passes and shows cache reads on the second call.

## [T-022] AI keys and budget card

M1 · Agents: `ai-engineer`, `ui-builder` · Depends on: T-021
Context: AI-04, AI-05, UI-11 · Files: `src/server/connectors/anthropic`, `src/server/connectors/openai`, Connections page
Done when: adding a valid key shows "Connected" with the last 4 characters; an invalid key is rejected without saving; the budget card shows month-to-date spend and saves caps per plan rules.

## [T-023] Evals harness

M1 · Agents: `ai-engineer`, `test-engineer` · Depends on: T-021
Context: AI-12 · Files: `tests/evals/*`, `scripts/eval.ts`
Done when: `pnpm eval <taskId>` runs the cases with assertions and an LLM judge, prints pass rate, cost and p95 latency, and writes `last-run.json`; CI never runs evals.

## [T-024] OpenAI adapter

M1 · Agents: `ai-engineer`, `docs-researcher` · Depends on: T-021
Context: AI-03, AI-06 · Files: `src/server/ai/providers/openai.ts`
Done when: `pnpm eval wa.conversation_summary --provider openai` passes; cost uses cached-token fields; refusals and incomplete responses map to the right errors.

## [T-025] Admin models page and model check

M1 · Agents: `docs-researcher`, `ui-builder` · Depends on: T-024
Context: AI-03, PK-05 · Files: `src/server/ai/models.ts`, `src/app/admin/models/*`
1. Check every model name and price in [AI-03] against Anthropic's and OpenAI's pricing and model pages; update `MODEL_PRICES` and `verifiedAt`; record changes in DECISIONS.md.
2. `/admin/models` with "Test all tiers".
Done when: every tier passes the test call with the demo key; prices match the official pages on the check date.

## [T-026] Google Workspace connection and Gmail

M2 · Agents: main session, `docs-researcher`, `security-reviewer` · Depends on: T-013
Context: CN-03, CH-06, SC-04 · Files: `src/server/connectors/google/*`, `src/app/api/oauth/google/*`
1. Check the admin setup steps in [CN-03] against Google's current console; fix the guide text.
2. OAuth app connection, start and callback with signed state and PKCE, account connections (company and personal), token refresh.
3. Actions `email.send`, `email.create_draft`, `gmail.search`, `gmail.get_attachment`, `gmail.thread_has_reply` (MailComposer for MIME).
Done when: with a test Workspace, connecting works end to end; an email is sent and a reply in the same thread is detected; a wrong-domain account is refused.

## [T-027] Slack app connection and posting

M2 · Agents: main session, `docs-researcher` · Depends on: T-013
Context: CH-01, CN-04, SC-04 · Files: `slack/app-manifest.yaml`, `src/server/connectors/slack/*`
1. Check the manifest against Slack's current manifest reference; fix it.
2. Connect flow (paste token and signing secret, `auth.test`), channel picker and auto-join, user mapping job.
3. `slack.post` action and Block Kit helpers.
Done when: a test workspace app created from the manifest connects; posts land in the chosen channels; users are mapped by email.

## [T-028] Slack events, approvals, command

M2 · Agents: main session, `security-reviewer` · Depends on: T-027, T-018
Context: CH-02, CH-03, AU-02 · Files: `src/app/api/slack/[tenantId]/*`
Done when: signature verification has unit tests (good, bad, old timestamp); approve, edit (modal) and skip work from Slack and update the Console; `/weflow status` and `/weflow approvals` reply within 3 seconds.

## [T-029] Notification dispatch

M2 · Agents: main session · Depends on: T-027
Context: CH-05, CH-06 · Files: `src/server/notifications/*`
Done when: each kind routes per the matrix; critical emails go through Resend; dedupe prevents repeats; agency staff see criticals in `/admin/health`.

## [T-030] WhatsApp connection, webhook, sending

M2 · Agents: main session, `docs-researcher`, `security-reviewer` · Depends on: T-013, T-015
Context: CH-04, CN-05, SC-04 · Files: `src/server/connectors/whatsapp/*`, `src/app/api/whatsapp/[tenantId]/*`
1. Check the current Graph API version and the webhook and message formats in Meta's docs; set `WA_DEFAULT_GRAPH_VERSION`.
2. Connection (paste, test), webhook verify and signature, inbound storage, statuses, opt-out words, template sync.
3. Actions `whatsapp.send_text`, `send_template`, `send_interactive`, `set_mode`, `conversation_context`.
Done when: with Meta's test number, inbound messages appear in the database, a template and a text in the window are delivered, a text outside the window returns `window_closed`, "STOP" opts out.

## [T-031] WhatsApp Inbox

M2 · Agents: `ui-builder` · Depends on: T-030
Context: UI-07, CH-04 · Files: `src/app/(console)/t/[slug]/inbox/*`
Done when: an operator can take over, reply in the window, send a template outside it, hand back to the bot, assign and close; all audited; new messages appear within 5 seconds (polling).

## [T-032] Leads data, actions and page

M2 · Agents: main session, `ui-builder` · Depends on: T-015
Context: AM-01 (domain actions), DM-05, UI-08 · Files: `src/automations/lead_responder/actions.ts`, `src/app/(console)/t/[slug]/leads/*`
Done when: `leads.upsert` normalizes phones (E.164, default IN) and emails and dedupes contacts (unit tests); the Leads table, filters, drawer and CSV export work.

## [T-033] `lead_responder` main workflow

M2 · Agents: `n8n-builder`, `ai-engineer`, `test-engineer` · Depends on: T-016, T-021, T-026, T-030, T-032
Context: AM-00, AM-01, PR-01, RT-06, RT-07, RT-08, RT-10 · Files: `src/automations/lead_responder/*`, `n8n/templates/lead_responder/main.json`, `src/server/ai/tasks/lead-triage-and-draft.ts`
1. Task `lead.triage_and_draft` with its evals (8+ cases) passing.
2. Definition, settings, hook schema; the `main` workflow per [AM-01]; test payloads.
Done when: the [AM-01] acceptance tests for the main role pass on a dev tenant; p95 under 60 seconds over 20 test leads.

## [T-034] `lead_responder` follow-ups and lead sources

M2 · Agents: `n8n-builder`, `docs-researcher` · Depends on: T-033
Context: AM-01, CN-07, RT-06 · Files: `n8n/templates/lead_responder/followups.json`, `pull_indiamart.json`
1. Follow-ups role with the send window and reply detection.
2. IndiaMART pull (check their current API limits) and Meta Lead Ads hook.
Done when: follow-up acceptance tests pass; an IndiaMART test lead (or a recorded fixture) becomes a lead once.

## [T-035] Knowledge base and embeddings

M3 · Agents: main session, `ai-engineer` · Depends on: T-015
Context: AM-03 (Knowledge tab), BR-04, SC-01 · Files: `src/server/brain/embed.ts`, `src/server/brain/chunk.ts`, `kb` jobs
1. Embedding service in the worker; chunker; `kb.crawl` (sitemap, robots, limits); file upload sources; FAQs.
2. Measure embedding throughput on the VPS; apply the fallback in [BR-04] if it is under 10 chunks per second.
Done when: crawling a real small site produces chunks; `kb_search()` returns sensible results for 10 test questions; throughput recorded in DECISIONS.md.

## [T-036] `whatsapp_agent`

M3 · Agents: `n8n-builder`, `ai-engineer`, `ui-builder` · Depends on: T-030, T-035
Context: AM-03, PR-02, PR-03, CH-04 · Files: `src/automations/whatsapp_agent/*`, `n8n/templates/whatsapp_agent/main.json`
Done when: `wa.reply` evals pass (11+ cases); the [AM-03] acceptance tests pass with the test number; the Knowledge tab and "Test the bot" work.

## [T-037] `meeting_actions`

M3 · Agents: `n8n-builder`, `ai-engineer` · Depends on: T-026, T-038
Context: AM-04, PR-06, CN-03 · Files: `src/automations/meeting_actions/*`, `n8n/templates/meeting_actions/*`
1. Check where Meet saves transcripts now (folder name and structure) in Google's docs; adjust `drive_watch`.
2. Tasks, workflows, uploads (audio only with an OpenAI key).
Done when: the [AM-04] acceptance tests pass, including the long-transcript path.

## [T-038] Task tools and CRM connectors

M3 · Agents: main session, `docs-researcher` · Depends on: T-013
Context: CN-06, RT-07 · Files: `src/server/connectors/{notion,linear,jira,hubspot,zoho}/*`
1. Check HubSpot's current app and token model, and Zoho's Self Client flow and India data center, in their docs.
2. Connections and the actions `tasks.create`, `crm.upsert_contact`, `crm.add_note`, `sheets.append_row`, `sheets.read_rows`.
Done when: each connector passes its health check against a free or trial account; actions have unit tests with recorded fixtures (msw).

## [T-039] Ask over automation data

M3 · Agents: `ai-engineer`, `ui-builder` · Depends on: T-021, T-028
Context: AI-09, AI-11, BR-10, PR-12, PR-13, UI-15 · Files: `src/server/ask/*`, `src/server/ai/agent.ts`, `src/app/api/ask/*`
1. `runAgent()` per [AI-09]; tools `automation_stats`, `list_runs`, `lead_stats`, `find_leads`, `get_brief`.
2. Console Ask panel with streaming and citations; Slack Ask (mention and DM); thread summaries.
Done when: 10 eval questions over the demo tenant's data answer correctly with sources; tool limits and the cost ceiling are unit-tested; a viewer can't see another tenant's data.

## [T-040] Demo tenant and prospect demo bots

M3 · Agents: main session, `ai-engineer`, `ui-builder` · Depends on: T-036, T-039
Context: PK-06, RT-11, PR-15 · Files: `scripts/seed-demo.ts`, `src/app/demo/[code]/*`, `src/app/admin/demo-bots/*`
Done when: `pnpm seed:demo` builds 90 days of believable data; a demo bot for a real website answers 10 typical questions correctly and respects its limits; expired codes show the 404 page.

## [T-041] Production go-live

M3 · Agents: main session, `security-reviewer` · Depends on: T-011 to T-040
Context: SC-01 to SC-08, PK-04 · Files: `infra/*`, `docs/runbooks/*`
1. Supabase Pro on `weflow-prod`; prod `.env`; the project lead runs `pnpm db:push:prod`; deploy; backups and the uptime monitor running; first restore drill.
2. Security review of the whole app; fix blocking findings. DPA template reviewed by a lawyer (the project lead).
Done when: the go-live checklist in `docs/runbooks/deploy.md` is all ticked; the demo tenant runs on prod; the project lead can run a full sales demo from a phone.

## [T-042] `invoice_chaser`: payables

M4 · Agents: `n8n-builder`, `ai-engineer` · Depends on: T-026
Context: AM-05, PR-07, UI-09 · Files: `src/automations/invoice_chaser/*`, `n8n/templates/invoice_chaser/payables_*.json`
Done when: `invoice.extract` evals pass on 10 real-looking Indian invoices (text and scanned); the payables acceptance tests pass; the Needs review queue works.

## [T-043] `invoice_chaser`: receivables, payments, replies

M4 · Agents: `n8n-builder`, `ai-engineer`, main session · Depends on: T-042, T-030
Context: AM-05, PR-16, CN-07, CH-04 · Files: `src/server/connectors/{razorpay,stripe,zoho}/*`, receivables workflows
Done when: the receivables acceptance tests pass with Razorpay test mode; `invoice.reply_classify` evals pass.

## [T-044] `hiring_screener`

M4 · Agents: `n8n-builder`, `ai-engineer`, `ui-builder` · Depends on: T-026
Context: AM-06, PR-08, UI-09, SC-03 · Files: `src/automations/hiring_screener/*`, Hiring pages
Done when: `hiring.screen` evals pass, including the fairness cases; the [AM-06] acceptance tests pass; retention deletes expired candidates and files.

## [T-045] `founder_brief`

M4 · Agents: `n8n-builder`, `ai-engineer` · Depends on: T-043
Context: AM-07, PR-09, CN-07 · Files: `src/automations/founder_brief/*`
Done when: the [AM-07] acceptance tests pass; the eval proves no invented numbers.

## [T-046] `outbound_research`

M4 · Agents: `n8n-builder`, `ai-engineer`, `ui-builder` · Depends on: T-026
Context: AM-02, PR-04, PR-05, CH-06, SC-04 · Files: `src/automations/outbound_research/*`, Outbound pages
Done when: the [AM-02] acceptance tests pass; research and outreach evals pass; suppression is never bypassed (unit test).

## [T-047] Billing records

M4 · Agents: `ui-builder` · Depends on: T-008
Context: PK-03, UI-13 · Files: `src/app/admin/tenants/[id]/billing/*`, `src/app/(console)/t/[slug]/billing/*`
Done when: agency adds an invoice with a PDF, sends it, marks it paid; owners see it; overdue reminders run.

## [T-048] Brain sources and sync

M5 · Agents: main session, `docs-researcher` · Depends on: T-026, T-027
Context: BR-01, BR-02, BR-03, SC-04 · Files: `src/server/brain/ingest/*`
Done when: Slack (events + backfill), Gmail, Drive and Calendar sync into `brain_items` with correct visibility; deletions propagate; fixtures cover each normalizer.

## [T-049] Brain chunks, embeddings and search

M5 · Agents: main session · Depends on: T-048, T-035
Context: BR-04, DM-06 · Files: `src/server/brain/{chunk,embed,search}.ts`
Done when: new items are searchable within 20 minutes; hybrid search beats vector-only on a 20-question fixture set; visibility tests pass.

## [T-050] Nightly understanding

M5 · Agents: `ai-engineer` · Depends on: T-049
Context: BR-05, PR-10, AI-07 · Files: `src/server/brain/understand.ts`
Done when: `brain.extract` evals pass; batches submit, poll and apply; prefilter skips noise; costs are logged with `batch=true`.

## [T-051] Ask over company knowledge

M5 · Agents: `ai-engineer`, `security-reviewer` · Depends on: T-050, T-039
Context: BR-10, BR-02, PR-12, AI-09 · Files: `src/server/ask/tools.ts`
Done when: all tools work with visibility (channel Ask never shows personal data: unit test); 15 eval questions over the demo Brain pass.

## [T-052] Daily digests

M5 · Agents: `ai-engineer` · Depends on: T-050
Context: BR-09, PR-14 · Files: `src/server/brain/digest.ts`
Done when: company and personal briefs post on time to Slack and the Console; quiet days skip the AI; personal items never appear in company briefs.

## [T-053] Brain UI: Ask, Briefs, Sources

M5 · Agents: `ui-builder` · Depends on: T-051, T-052
Context: UI-10, BR-02 · Files: `src/app/(console)/t/[slug]/brain/*`
Done when: lite gating works; sources can be added, paused and removed per role; Playwright test for asking a question and opening a citation.

## [T-054] Entities and pages

M6 · Agents: `ai-engineer`, main session · Depends on: T-050
Context: BR-05, BR-06, PR-11 · Files: `src/server/brain/pages.ts`
Done when: entities are created per the rules; pages refresh nightly; human edits are preserved; merge works.

## [T-055] Promises and signals

M6 · Agents: main session · Depends on: T-054
Context: BR-07, BR-08 · Files: `src/server/brain/{promises,signals}.ts`
Done when: each signal rule has a unit test with fixtures; promise reminders DM the owner; auto-resolve after 2 clean nights.

## [T-056] Full-Brain connectors

M6 · Agents: main session · Depends on: T-038, T-048
Context: BR-03, CN-06 · Files: `src/server/brain/ingest/{notion,linear,jira,hubspot,zoho}.ts`
Done when: each source syncs with fixtures and a live trial account.

## [T-057] Brain UI: Pages, Promises, Risks

M6 · Agents: `ui-builder` · Depends on: T-054, T-055
Context: UI-10 · Files: Brain pages
Done when: the Obsidian-style page browser with `[[links]]`, edit and linked pages works; promise and risk actions update the data and are audited.

## [T-058] OpenAI agent loop for Ask

M6 · Agents: `ai-engineer`, `docs-researcher` · Depends on: T-051
Context: AI-03, AI-09 · Files: `src/server/ai/agent.ts`
Done when: the Ask evals pass with an OpenAI key at a similar pass rate.

## [T-059] Hardening pass

M6 · Agents: `security-reviewer`, `test-engineer`, main session · Depends on: all
Context: SC-01, SC-02, SC-03, BR-11, DM-08 · Files: whole repo
Done when: full security review with no high findings; a load test (k6 or autocannon) of 50 leads per minute and 20 WhatsApp messages per minute passes the [AR-07] targets on the VPS; runbooks complete.
