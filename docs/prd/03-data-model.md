# 03 · Data model

The schema's source of truth is `supabase/migrations/20261221000001_init.sql`. It was tested on Postgres 16 with pgvector and Supabase stand-ins: 50 tables, RLS checks pass. This file explains purpose and rules. Read the SQL for exact columns.

## [DM-01] Principles

- Every tenant-owned table has `tenant_id uuid not null references tenants(id) on delete cascade`. Deleting a tenant deletes all of its data.
- Primary keys are `uuid` (`gen_random_uuid()`), except append-only logs (`bigint identity`).
- Every row has `created_at`. Mutable rows have `updated_at`, maintained by a trigger.
- Status columns are `text` with `check (… in (…))`. Change them only by migration.
- Emails are stored lowercase. Phones are stored as E.164 (`+919876543210`), normalized with `libphonenumber-js`, default region IN.
- JSON (`jsonb`) only for flexible blobs (settings, AI outputs, raw payloads). Anything you filter or join on gets a real column.
- Secrets never go in tables. `connections.secret_id` points to Supabase Vault ([SC-02]).
- After any migration: run `pnpm db:types`, commit the generated types, and update this file if meaning changed.
- Never edit an applied migration. Add a new one: `supabase migration new <name>`.

## [DM-02] Core tables

| Table | Purpose | Notes |
|---|---|---|
| `plans` | The 4 package definitions + `entitlements` JSON | Seeded in the migration. Read [PK-01] |
| `tenants` | One client company | `slug` is used in URLs `/t/<slug>`. `profile` JSON is the company profile used by AI prompts ([PR-00]). `settings` holds notification routing and business hours ([UI-14]). `entitlement_overrides` is for per-client deals |
| `profiles` | Display info for auth users | Created by trigger on `auth.users` insert |
| `memberships` | user ↔ tenant with role | Roles: owner, admin, operator, viewer |
| `agency_staff` | WeFlow staff | `agency_admin`, `agency_engineer`. Staff can read all tenants' company data, never personal data |
| `invitations` | Pending invites | Only `token_hash` (sha256) is stored; the raw token lives only in the email link |
| `audit_log` | Every mutation and sensitive read | [AU-06] |
| `connections` | One connected app/key per row | `provider` list in SQL. `config` holds non-secret settings; `secret_id` points to Vault; `owner_user_id` set for personal connections (a user's Gmail) |
| `tenant_ai_config` | Provider preference, model overrides, monthly AI cap | Row is created with the tenant |

`tenants.profile` JSON shape (validated by zod `TenantProfile`):

```json
{
  "description": "What the company sells, to whom, where (2-4 sentences)",
  "offerings": ["…"],
  "ideal_customer": "…",
  "tone": "warm, concise, professional",
  "languages": ["en", "hi"],
  "business_hours": {"tz": "Asia/Kolkata", "days": ["mon","tue","wed","thu","fri","sat"], "start": "10:00", "end": "19:00"},
  "booking_link": "https://calendar.app.google/…",
  "do_not_say": ["discount promises", "delivery dates"],
  "signature": "Team Acme",
  "website": "https://acme.in",
  "postal_address": "Acme Pvt Ltd, 2nd Floor, 14 MG Road, Bengaluru 560001"
}
```

`tenants.settings` JSON shape (zod `TenantSettings`):

```json
{
  "slack": {"channels": {"updates": "C…", "alerts": "C…", "approvals": "C…", "sales": "C…"}, "ask_open_to_unmapped": false},
  "digest": {"company_daily_time": "08:30", "personal_daily": true, "founder_weekly": {"day": "mon", "time": "09:00"}},
  "approvals": {"default_expiry_minutes": 1440},
  "email": {"footer": "Acme Pvt Ltd · acme.in"},
  "demo": {"allowlist": ["+9198…", "papa@…"]},
  "retention": {"brain_raw_days": 180, "run_events_days": 30},
  "brain": {"max_items_per_night": 3000,
            "signals": {"customer_silent_days": 14, "deal_stalled_days": 10, "unanswered_email_hours": 48}},
  "hourly_cost_inr": 500
}
```

## [DM-03] Automation tables

| Table | Purpose |
|---|---|
| `automation_templates` | Synced from `src/automations/*/definition.ts` by `pnpm templates:sync`. Holds version, required connections, AI tasks, settings JSON Schema, n8n roles. A `custom` row is seeded |
| `automation_instances` | A template deployed for a tenant. `enabled` is the kill switch. `public_id` is used in ingress URLs. The `n8n` JSON stores the credential ID, workflow IDs and webhook paths. `runtime_token_hash` authenticates n8n calls. Only one instance per template per tenant, except `custom` |
| `runs` | One row per execution. `(instance_id, external_ref)` is unique, which makes re-delivered webhooks idempotent |
| `run_events` | Step log for a run (kept 30 days) |
| `metrics_daily` | Counters per tenant, instance, day and key. Updated by `increment_metrics()` when a run finishes |
| `approvals` | Human decisions. Holds the draft `payload`, the `editable_fields`, the decision, the n8n `resume_url` and the Slack message reference |
| `notifications` | Alerts and info shown in the Console and sent to Slack. `dedupe_key` prevents repeats while unresolved |

Standard metric keys (use these exact names): `runs`, `leads_handled`, `messages_sent`, `emails_sent`, `meetings_booked`, `conversations`, `auto_resolved`, `handoffs`, `drafts_created`, `companies_researched`, `meetings_processed`, `action_items_created`, `invoices_extracted`, `reminders_sent`, `amount_collected_inr`, `cvs_screened`, `shortlisted`, `interviews_scheduled`, `briefs_sent`, `minutes_saved`.

## [DM-04] AI tables

| Table | Purpose |
|---|---|
| `ai_calls` | One row per provider call, including tokens, cost, status and latency. An insert trigger rolls it up into `ai_usage_monthly` |
| `ai_usage_monthly` | Month-to-date spend per tenant (UTC month). Checked before every call ([AI-05]) |
| `ai_cache` | Cached task outputs with expiry ([AI-07]) |
| `ai_batches` | Submitted provider batches (nightly Brain work) |

## [DM-05] Domain tables

| Table | Used by | Notes |
|---|---|---|
| `contacts` | leads, WhatsApp, CRM sync | Unique per tenant by phone and by email. `opted_out_at` blocks all outbound messages |
| `leads` | `lead_responder`, `whatsapp_agent` | Status pipeline, score, follow-up schedule |
| `wa_conversations`, `wa_messages`, `wa_templates` | `whatsapp_agent`, Inbox | `last_inbound_at` drives the 24-hour window. `mode` is bot, human or closed |
| `kb_sources`, `kb_faqs`, `kb_chunks` | `whatsapp_agent`, demo bots | Customer-facing knowledge only. Never mix in Brain data |
| `meetings` | `meeting_actions` | The transcript is stored as a file in Storage; `extraction` holds the AI output |
| `invoices` | `invoice_chaser` | Payables (bills in) and receivables (invoices out). Reminder schedule columns |
| `jobs`, `candidates` | `hiring_screener` | `delete_after` defaults to 180 days (DPDP minimization) |
| `prospect_lists`, `prospects`, `suppression_list` | `outbound_research` | The suppression list is checked before every send |
| `kpi_snapshots` | `founder_brief` | Daily KPI values pulled from sources |
| `briefs` | `founder_brief`, Brain digests | Weekly founder brief, daily company brief, daily personal brief |

## [DM-06] Company Brain tables

| Table | Purpose |
|---|---|
| `brain_sources` | What is connected (a Slack channel, a user's Gmail, a Drive folder…), its visibility, and its sync cursor |
| `brain_items` | Normalized communication units. Unique per source and external ID. `embedded_at` and `understood_at` mark pipeline progress |
| `brain_chunks` | Text chunks with a 384-dimension embedding and a full-text vector. They copy the item's visibility for fast filtered search |
| `brain_entities` | Pages: customer, project, person, deal, vendor, topic. `summary_md` is the page body with `[[links]]` |
| `brain_item_entities` | Which items mention which entities |
| `brain_entity_links` | Page-to-page links (the "graph") |
| `brain_promises` | Commitments found in communication |
| `brain_signals` | Risks. `dedupe_key` keeps one open signal per issue |

Search uses `brain_search()` and `kb_search()`: hybrid vector + full-text ranking with reciprocal rank fusion, filtered by tenant and visibility inside SQL.

## [DM-07] Ask, Slack, billing, demo

| Table | Purpose |
|---|---|
| `ask_threads`, `ask_messages` | Ask conversations. Private to the user who asked |
| `slack_user_map` | Slack user ID → Console user, matched by email |
| `billing_invoices` | WeFlow's invoices to the client (manual v1). Visible to owners only |
| `demo_bots` | Public demo chat pages per prospect ([PK-06]) |

## [DM-08] Access rules (RLS and server)

1. RLS is enabled on every table. Policies exist **only for SELECT** by `authenticated`:
   - Member-readable tables: `is_tenant_member(tenant_id)`
   - Admin-readable (`connections`, `tenant_ai_config`, `audit_log`, `ai_calls`, `invitations`, `slack_user_map`): `has_tenant_role(tenant_id,'admin')`
   - Brain tables and `briefs`: `can_see_row(tenant_id, visibility, owner_user_id)`. Personal rows are visible to their owner only, never to other members or agency staff.
   - `ask_*`: own rows only. `billing_invoices`: owners.
   - Service-only (no policy): `ai_cache`, `ai_batches`, `demo_bots`.
2. No INSERT, UPDATE or DELETE policies. All writes go through server code with the service role, after `requireRole()` ([AU-05]).
3. The security-definer functions (`increment_metrics`, `app_*_secret`, `brain_search`, `kb_search`) are executable only by `service_role`.
4. Server code using the service role **must** pass the user's ID to Brain search and filter `visibility='company' OR owner_user_id = <user>` in every Brain query. Helper: `src/server/brain/visibility.ts`.
5. Test: `tests/unit/rls.test.ts` runs the RLS checks with local Supabase (viewer vs owner vs other tenant vs agency vs personal rows).

## [DM-09] File storage

- One private bucket, `tenant-files`. Path convention: `<tenant_id>/<area>/<yyyy>/<mm>/<uuid>-<safe-filename>`, where area is `cv`, `invoice`, `transcript`, `kb` or `upload`.
- No storage policies. Uploads go through server actions or routes (size limit 15 MB, MIME allowlist: pdf, docx, txt, md, csv, png, jpg, webp, mp3, m4a, wav, webm). Downloads use signed URLs valid for 5 minutes, after `requireRole`.

## [DM-10] Retention (worker job `retention.cleanup`, nightly 02:30 IST)

| Data | Keep |
|---|---|
| `run_events` | 30 days (`settings.retention.run_events_days`) |
| `runs` | 400 days (the Console shows only the plan's `history_days`). Logs of processing are kept at least one year under the DPDP Rules ([SC-03]) |
| `audit_log` | 400 days |
| `ai_calls` | 13 months |
| `ai_cache` | Until `expires_at` |
| `brain_items.content` | `settings.retention.brain_raw_days` (default 180). After that, replace `content` with `metadata.summary`, delete the chunks, keep pages, promises and signals ([BR-12]) |
| `candidates` | Until `delete_after` (default 180 days), then delete the row and its CV file |
| `wa_messages` | 365 days |
| Tenant deleted | Everything (cascade), plus storage folder, Vault secrets and n8n workflows and credentials (the offboarding job, [PK-04]) |
