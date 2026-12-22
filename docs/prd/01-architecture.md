# 01 · Architecture

## [AR-01] System diagram

```
                       Internet (HTTPS, Caddy auto-TLS)
   ┌──────────────┬──────────────┬──────────────┬───────────────┬──────────────┐
   │ Console users│ Slack (client│ Meta WhatsApp│ Lead forms /  │ Google OAuth │
   │ (browsers)   │ workspace)   │ Cloud API    │ partner hooks │ redirects    │
   └──────┬───────┴──────┬───────┴──────┬───────┴───────┬───────┴──────┬───────┘
          ▼              ▼              ▼               ▼              ▼
 ┌─────────────────────────── VPS (Docker Compose, India) ───────────────────────┐
 │  caddy :443 ──► web (Next.js 16, Node 24)                                     │
 │                  ├─ Console UI  /t/<slug>/…   Admin UI /admin/…               │
 │                  ├─ Public:  /api/hooks/* /api/whatsapp/* /api/slack/*         │
 │                  │           /api/oauth/*  /api/ask  /demo/*                   │
 │                  └─ Internal: /api/runtime/*  (blocked at Caddy; docker net)   │
 │                                                                               │
 │  worker (same codebase, pg-boss jobs): Slack events, approvals resume,        │
 │         Brain sync/embed/understand/digest, KB crawl, health, retention       │
 │                                                                               │
 │  n8n (3.x, internal only, editor via SSH tunnel) ──HTTP──► web:/api/runtime/* │
 │  n8n-postgres (n8n's own DB)                                                  │
 └──────────────┬──────────────────────────────────────────────┬───────────────┘
                ▼                                              ▼
   Supabase (Mumbai): Postgres + RLS + pgvector + Vault,   Client-owned APIs:
   Auth (Google, email OTP), Storage (private bucket),     Anthropic/OpenAI (BYOK),
   pg-boss schema                                          Google, Slack, WhatsApp,
                                                           HubSpot/Zoho, Notion, Linear…
```

## [AR-02] Components and responsibilities

| Component | Responsibility | Never does |
|---|---|---|
| `web` (Next.js) | Console and Admin UI; auth; public webhooks (verify signature, persist, enqueue); Runtime API for n8n; AI gateway; actions on client systems; Ask streaming | Long jobs over about 30 s (it enqueues them instead) |
| `worker` | pg-boss jobs: Slack event handling, approval resume calls, Brain pipelines, KB crawl, digests, health checks, retention | Serve HTTP |
| `n8n` | Triggers (schedule, webhook), branching, waits, retries, loops for client automations | Hold client credentials or call LLMs directly. Its only credential is the per-instance runtime token |
| Supabase | Data, RLS, Vault secrets, auth, file storage, job queue tables | Business logic in edge functions (not used in v1) |
| Caddy | TLS, routing, security headers, returning 404 for `/api/runtime/*` from outside | Hold secrets, rate-limit (the app does that, [SC-01]) |

Rule: **n8n orchestrates, WeFlow code acts.** Every side effect on a client system goes through an action in our code ([RT-07]). That gives one place for credentials, logging, the kill switch, demo-mode simulation and approvals.

## [AR-03] Key request flows

### Flow A: a lead arrives (lead_responder)
1. A website form posts to `POST /api/hooks/<instancePublicId>/lead`. web validates, rate-limits and forwards to the n8n webhook over the docker network. It returns `202`.
2. n8n calls `POST /api/runtime/runs/start` and gets `{run_id, enabled, settings}`. It stops if `enabled=false`.
3. n8n calls `actions/leads.upsert` (dedupe by phone or email), then `ai/lead.triage_and_draft` (smart tier, client key), then `actions/whatsapp.send_template` and `actions/email.send`, then `actions/crm.upsert_contact` and `actions/slack.post`.
4. n8n calls `runs/<id>/finish` with metrics `{leads_handled:1, messages_sent:2, minutes_saved:5}`.
5. The Console overview updates from the `runs` and `metrics_daily` tables.

### Flow B: approval (human in the loop)
1. n8n calls `POST /api/runtime/approvals` with the draft and `resume_url = {{$execution.resumeUrl}}`, then reaches a **Wait** node (resume on webhook call, with a time limit).
2. web stores the approval, then posts a Slack message with Approve, Edit and Skip buttons and shows it in Console > Approvals.
3. A user decides in Slack or the Console. web records the decision, writes the audit log and enqueues `approval.resume`.
4. The worker POSTs `{approval_id, decision, payload}` to `resume_url`, retrying up to 5 times. n8n continues.

### Flow C: Ask (Console or Slack)
1. The Console streams `POST /api/ask`. Slack sends `app_mention` or a DM to `/api/slack/<tenantId>/events`, which is verified, acknowledged with 200 in under 3 s, and enqueued as `slack.event`.
2. The Ask agent loop ([AI-09], [BR-10]) runs read-only tools scoped to the asking user's visibility, then answers with citations.

### Flow D: WhatsApp message in
1. Meta posts to `/api/whatsapp/<tenantId>`. web verifies `X-Hub-Signature-256`, stores the message, updates the conversation and its 24-hour window, and returns 200.
2. If the conversation is in `bot` mode and `whatsapp_agent` is enabled, web forwards it to the n8n webhook. n8n handles menus and FAQ buttons first, then `ai/wa.reply`, then sends the reply or hands over to a human.
3. In `human` mode, web notifies the assigned operator (Slack, Console Inbox). There's no AI.

## [AR-04] Tenancy model

- One Supabase project and one schema (`public`) for all tenants. Every tenant-owned table has `tenant_id uuid not null`.
- **Reads** from the Console use the logged-in user's Supabase session, and RLS allows only tenants they belong to ([DM-08]).
- **Writes** from the Console go through server actions: `requireRole(tenantId, minRole)`, then the service-role client with an explicit `tenant_id`, then an audit log row.
- The runtime API, webhooks and worker use the service-role client and **must always filter by `tenant_id`**. Use the repository helpers in `src/server/db/repos/*`, which take `tenantId` as their first argument.
- Brain rows also carry `visibility` (`company` or `personal`) and `owner_user_id`. Personal rows are visible only to their owner, even to tenant owners ([BR-11]).
- n8n: one workflow copy per tenant instance, named `[<tenant-slug>] <Template> (<role>) v<version>` and tagged with the tenant slug.

## [AR-05] Hosting and monthly cost (start)

The MVP runs for almost nothing: one free Oracle Cloud server, the free plans of Supabase, Cloudflare, Resend and Sentry, and a domain. Paid plans come only when paying clients need them.

| Item | MVP choice (until the first paying clients) | Cost |
|---|---|---|
| Server | Oracle Cloud **Always Free** Ampere A1 VM (Arm): 2 OCPU, 12 GB RAM, up to 200 GB block storage, 10 TB outbound a month. Home region **India South (Hyderabad) or India West (Mumbai)**, because free A1 runs only in the home region and the home region can't be changed later. Ubuntu 24.04 (arm64). Runs all of Docker Compose: Caddy, web, worker, n8n, n8n-postgres | $0 |
| Database, auth, storage | Supabase Free, Mumbai (ap-south-1): 500 MB database, 1 GB storage, no automatic backups, pauses after a week with no activity (the worker heartbeat keeps it active) | $0 |
| DNS, CDN, backups | Cloudflare Free: DNS (proxied), R2 free tier (10 GB) for the encrypted backups | $0 |
| Domain | `.in` or `.com`, for example `app.<domain>`. Before buying one, `<server-ip>.sslip.io` works with Caddy for testing | About ₹800–1,200/year |
| Email, errors, uptime | Resend free, Sentry free, UptimeRobot free | $0 |
| AI and WhatsApp | The client's own key and Meta account | $0 to WeFlow |
| **Total** | | **About ₹100/month** (the domain) |

Free-tier risks and what we do about them:
- Oracle may **reclaim an idle Always Free VM** (over 7 days: 95th-percentile CPU, network and memory all under 20%). Oracle also cut the free A1 allowance in June 2026 without notice. So: nightly backups to R2 ([SC-05]), the whole server rebuilds from this repo in under an hour (`docs/runbooks/rebuild-server.md`), and the uptime monitor alerts within 5 minutes. Upgrading the account to Pay As You Go (card on file, still $0 inside the free limits) usually makes A1 capacity easier to get.
- "Out of host capacity" when creating the A1 VM is common: retry at another time or in another availability domain.
- Everything is Arm64: n8n, Postgres, Caddy and Node images all ship arm64 builds. Check any new native dependency for arm64 before adding it.
- Supabase Free has no backups, so the Supabase dump in [SC-05] runs **daily** while on Free.

When to pay (after the first paying client, about ₹3,500–4,000/month in total): Supabase Pro ($25/month: daily backups, no pausing, more space), and either keep Oracle (Pay As You Go, A1 beyond the free hours costs little) or move to a paid VPS in India (for example Hostinger KVM 2 or DigitalOcean Bangalore, 8 GB). The compose stack moves unchanged.

## [AR-06] Environments

| Env | Where | Data | Notes |
|---|---|---|---|
| `local` | Laptop: `pnpm dev` + `supabase start` (local Supabase in Docker) + `docker compose -f infra/docker-compose.dev.yml up n8n` | Seed data | Claude Code works here. The Supabase MCP connects to the **dev** project, never prod |
| `dev` | Supabase project `weflow-dev` (free) + local n8n | Fake tenants | For integration tests with real Slack and WhatsApp test numbers |
| `prod` | VPS + Supabase `weflow-prod` (Pro) | Real clients | Deploy with `infra/deploy.sh` ([SC-07]) |

## [AR-07] Non-functional requirements

- **Latency:** lead first response p95 under 60 s from form submit. WhatsApp bot reply p95 under 8 s. Console pages under 1.5 s server time. Ask first token under 4 s.
- **Reliability:** webhooks never lose data. Persist first, then process. Approvals resume with retries. Every run ends in a terminal status; a watchdog marks runs stuck `running` for over 2 h as `failed`.
- **Scale target v1:** 30 tenants, 50k runs/month, 200k Brain items/month in total.
- **Time zone:** store `timestamptz` in UTC. Display in the tenant's time zone (default `Asia/Kolkata`). Format money as ₹ with Indian grouping (₹1,25,000).
- **Accessibility:** WCAG AA contrast and keyboard navigation for the Console.
- **Browser support:** current Chrome, Safari, Edge and Firefox. Mobile Safari and Chrome are usable down to 375 px width.
