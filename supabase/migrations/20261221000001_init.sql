-- WeFlow Platform · initial schema (v1)
-- Docs: docs/prd/03-data-model.md  ([DM-01] … [DM-10])
-- Rules: every tenant-owned table has tenant_id + RLS. Console READS use RLS.
-- Console WRITES, runtime API, webhooks and worker use the service role via
-- src/server/db/repos/* (always filtering by tenant_id). No insert/update/delete
-- policies exist for anon/authenticated on purpose.

create extension if not exists vector with schema extensions;
create extension if not exists pg_trgm with schema extensions;

-- ───────────────────────── helpers ─────────────────────────
create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at = now();
  return new;
end $$;

create or replace function public.role_rank(p_role text)
returns integer language sql immutable set search_path = '' as $$
  select case p_role when 'owner' then 4 when 'admin' then 3
                     when 'operator' then 2 when 'viewer' then 1 else 0 end;
$$;

-- ───────────────────────── [DM-02] core ─────────────────────────
create table public.plans (
  key text primary key check (key in ('automate','operate','ai_first','demo')),
  name text not null,
  monthly_fee_inr integer not null,
  setup_fee_inr_min integer not null default 0,
  setup_fee_inr_max integer not null default 0,
  entitlements jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.tenants (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$'),
  name text not null,
  website text,
  timezone text not null default 'Asia/Kolkata',
  plan text not null default 'automate' references public.plans(key),
  status text not null default 'onboarding'
    check (status in ('onboarding','active','paused','churned')),
  is_demo boolean not null default false,
  profile jsonb not null default '{}'::jsonb,   -- company profile for AI prompts [PR-00]
  settings jsonb not null default '{}'::jsonb,  -- notification routing, business hours… [UI-14]
  entitlement_overrides jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null default '',
  full_name text,
  avatar_url text,
  created_at timestamptz not null default now()
);

create table public.memberships (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','admin','operator','viewer')),
  created_at timestamptz not null default now(),
  primary key (tenant_id, user_id)
);
create index memberships_user_idx on public.memberships(user_id);

create table public.agency_staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('agency_admin','agency_engineer')),
  created_at timestamptz not null default now()
);

create table public.invitations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  email text not null check (email = lower(email)),
  role text not null check (role in ('owner','admin','operator','viewer')),
  token_hash text not null unique,
  invited_by uuid references auth.users(id) on delete set null,
  expires_at timestamptz not null,
  accepted_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);
create index invitations_tenant_idx on public.invitations(tenant_id);

create table public.audit_log (
  id bigint generated always as identity primary key,
  tenant_id uuid references public.tenants(id) on delete cascade,
  actor_user_id uuid,
  actor_type text not null check (actor_type in ('user','agency','system','slack','n8n')),
  action text not null,               -- e.g. 'approval.approved', 'connection.created'
  target_type text,
  target_id text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index audit_log_tenant_idx on public.audit_log(tenant_id, created_at desc);

create table public.connections (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  provider text not null check (provider in (
    'anthropic','openai',
    'google_oauth_app','google_account',
    'slack_app','whatsapp',
    'hubspot','zoho_crm','zoho_books','notion','linear','jira',
    'razorpay','stripe','apollo','indiamart','meta_lead_ads','ga4')),
  label text not null,
  status text not null default 'pending'
    check (status in ('pending','connected','error','revoked')),
  account_ref text,                          -- Slack team id, WA phone_number_id, Google email…
  config jsonb not null default '{}'::jsonb, -- NON-secret config only [CN-02]
  secret_id uuid,                            -- vault.secrets id (JSON blob of secrets)
  owner_user_id uuid references auth.users(id) on delete set null, -- personal connections
  last_checked_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index connections_unique
  on public.connections(tenant_id, provider, coalesce(account_ref, ''));

create table public.tenant_ai_config (
  tenant_id uuid primary key references public.tenants(id) on delete cascade,
  preferred_provider text not null default 'anthropic'
    check (preferred_provider in ('anthropic','openai')),
  model_overrides jsonb not null default '{}'::jsonb,   -- {"anthropic":{"fast":"…"}}
  monthly_cap_usd numeric(10,2) not null default 50,
  alert_threshold_pct integer not null default 80 check (alert_threshold_pct between 10 and 100),
  hard_stop boolean not null default true,
  updated_at timestamptz not null default now()
);

-- ───────────────────────── [DM-03] automations ─────────────────────────
create table public.automation_templates (
  key text primary key check (key ~ '^[a-z][a-z0-9_]{2,40}$'),
  name text not null,
  description text not null default '',
  category text not null default 'general',
  version integer not null default 1,
  required_connections text[] not null default '{}',
  ai_tasks text[] not null default '{}',
  settings_json_schema jsonb not null default '{}'::jsonb,
  default_settings jsonb not null default '{}'::jsonb,
  n8n_roles text[] not null default '{}',   -- e.g. {main,followups}
  is_active boolean not null default true,
  updated_at timestamptz not null default now()
);

create table public.automation_instances (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  template_key text not null references public.automation_templates(key),
  template_version integer not null,
  name text not null,
  public_id text not null unique,            -- 16-char base62, used in ingress URLs
  status text not null default 'draft'
    check (status in ('draft','deploying','active','paused','error','disabled')),
  enabled boolean not null default false,    -- kill switch [RT-11]
  settings jsonb not null default '{}'::jsonb,
  n8n jsonb not null default '{}'::jsonb,    -- {"credential_id":"…","workflows":{"main":{"id":"…","webhooks":{"lead":"<path>"}}}}
  runtime_token_hash text,                   -- sha256 of the bearer token n8n uses
  last_run_at timestamptz,
  last_error_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index automation_instances_one_per_template
  on public.automation_instances(tenant_id, template_key) where template_key <> 'custom';
create index automation_instances_tenant_idx on public.automation_instances(tenant_id);

create table public.runs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  instance_id uuid not null references public.automation_instances(id) on delete cascade,
  trigger text not null check (trigger in ('webhook','schedule','manual','event','retry','test')),
  external_ref text,                         -- idempotency key (lead id, message id…)
  status text not null default 'running'
    check (status in ('running','waiting_approval','succeeded','failed','skipped','cancelled')),
  n8n_execution_id text,
  summary text,
  metrics jsonb not null default '{}'::jsonb,
  error jsonb,
  is_test boolean not null default false,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  duration_ms integer
);
create unique index runs_idempotency on public.runs(instance_id, external_ref) where external_ref is not null;
create index runs_tenant_started_idx on public.runs(tenant_id, started_at desc);
create index runs_instance_started_idx on public.runs(instance_id, started_at desc);
create index runs_open_idx on public.runs(status, started_at) where status in ('running','waiting_approval');

create table public.run_events (
  id bigint generated always as identity primary key,
  run_id uuid not null references public.runs(id) on delete cascade,
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  level text not null default 'info' check (level in ('info','warn','error')),
  step text not null,
  message text not null,
  data jsonb,
  created_at timestamptz not null default now()
);
create index run_events_run_idx on public.run_events(run_id, id);
create index run_events_created_idx on public.run_events(created_at);

create table public.metrics_daily (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  instance_id uuid not null references public.automation_instances(id) on delete cascade,
  day date not null,
  key text not null,                         -- e.g. leads_handled, minutes_saved
  value numeric not null default 0,
  primary key (tenant_id, instance_id, day, key)
);

create table public.approvals (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  instance_id uuid references public.automation_instances(id) on delete set null,
  run_id uuid references public.runs(id) on delete set null,
  kind text not null check (kind in ('message','email','payment_reminder','shortlist',
                                     'outreach_batch','task_creation','crm_update','custom')),
  title text not null,
  summary text,
  payload jsonb not null,
  editable_fields text[] not null default '{}',
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','expired','cancelled')),
  decision_payload jsonb,
  decided_by uuid references auth.users(id) on delete set null,
  decided_via text check (decided_via in ('console','slack','auto','expiry')),
  decided_at timestamptz,
  expires_at timestamptz not null,
  resume_url text,
  resume_status text not null default 'pending'
    check (resume_status in ('pending','sent','failed','not_needed')),
  resume_attempts integer not null default 0,
  slack_channel text,
  slack_ts text,
  created_at timestamptz not null default now()
);
create index approvals_tenant_status_idx on public.approvals(tenant_id, status, created_at desc);
create index approvals_expiry_idx on public.approvals(expires_at) where status = 'pending';

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  kind text not null check (kind in ('failure','budget','approval','digest','info','connection')),
  severity text not null default 'info' check (severity in ('info','warning','critical')),
  title text not null,
  body text,
  link text,
  dedupe_key text,
  slack_sent_at timestamptz,
  email_sent_at timestamptz,
  resolved_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index notifications_open_dedupe
  on public.notifications(tenant_id, dedupe_key) where dedupe_key is not null and resolved_at is null;
create index notifications_tenant_idx on public.notifications(tenant_id, created_at desc);

-- ───────────────────────── [DM-04] AI ─────────────────────────
create table public.ai_calls (
  id bigint generated always as identity primary key,
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  instance_id uuid,
  run_id uuid,
  task_id text not null,
  prompt_version text,
  provider text not null check (provider in ('anthropic','openai')),
  model text not null,
  tier text not null check (tier in ('fast','smart','max')),
  input_tokens integer not null default 0,
  output_tokens integer not null default 0,
  cache_read_tokens integer not null default 0,
  cache_write_tokens integer not null default 0,
  cost_usd numeric(12,6) not null default 0,
  latency_ms integer,
  status text not null check (status in ('ok','error','refused','budget_blocked','invalid_output','cached')),
  error_code text,
  batch boolean not null default false,
  created_at timestamptz not null default now()
);
create index ai_calls_tenant_created_idx on public.ai_calls(tenant_id, created_at desc);

create table public.ai_usage_monthly (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  month date not null,                       -- first day of the UTC month
  cost_usd numeric(12,4) not null default 0,
  calls integer not null default 0,
  primary key (tenant_id, month)
);

create or replace function public.ai_calls_rollup()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.ai_usage_monthly(tenant_id, month, cost_usd, calls)
  values (new.tenant_id, date_trunc('month', new.created_at at time zone 'UTC')::date, new.cost_usd, 1)
  on conflict (tenant_id, month) do update
    set cost_usd = public.ai_usage_monthly.cost_usd + excluded.cost_usd,
        calls    = public.ai_usage_monthly.calls + 1;
  return new;
end $$;
create trigger ai_calls_rollup after insert on public.ai_calls
  for each row execute function public.ai_calls_rollup();

create table public.ai_cache (
  key text primary key,                      -- sha256(tenant|task|promptVersion|model|input)
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  task_id text not null,
  value jsonb not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);
create index ai_cache_expires_idx on public.ai_cache(expires_at);

create table public.ai_batches (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  provider text not null check (provider in ('anthropic','openai')),
  provider_batch_id text not null,
  task_id text not null,
  status text not null default 'submitted'
    check (status in ('submitted','ended','failed','expired','processed')),
  item_refs jsonb not null default '{}'::jsonb,  -- custom_id -> {item_ids:[…]}
  submitted_at timestamptz not null default now(),
  ended_at timestamptz
);

-- ───────────────────────── [DM-05] domain ─────────────────────────
create table public.contacts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  name text,
  email text check (email is null or email = lower(email)),
  phone_e164 text check (phone_e164 is null or phone_e164 ~ '^\+[1-9][0-9]{6,14}$'),
  company text,
  source text,
  tags text[] not null default '{}',
  whatsapp_opt_in boolean not null default false,
  opted_out_at timestamptz,
  external_ids jsonb not null default '{}'::jsonb,   -- {"hubspot":"…","zoho_crm":"…"}
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index contacts_tenant_phone on public.contacts(tenant_id, phone_e164) where phone_e164 is not null;
create unique index contacts_tenant_email on public.contacts(tenant_id, email) where email is not null;

create table public.leads (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  contact_id uuid not null references public.contacts(id) on delete cascade,
  instance_id uuid references public.automation_instances(id) on delete set null,
  source text not null check (source in ('website_form','meta_lead_ads','indiamart','whatsapp','manual','csv','api')),
  status text not null default 'new'
    check (status in ('new','contacted','engaged','qualified','meeting_booked','won','lost','unresponsive','spam')),
  score integer check (score between 0 and 100),
  segment text,
  summary text,
  answers jsonb not null default '{}'::jsonb,
  raw jsonb not null default '{}'::jsonb,
  first_response_at timestamptz,
  last_inbound_at timestamptz,
  next_followup_at timestamptz,
  followup_step integer not null default 0,
  meeting_at timestamptz,
  assigned_to uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index leads_tenant_created_idx on public.leads(tenant_id, created_at desc);
create index leads_followup_idx on public.leads(next_followup_at) where next_followup_at is not null;

create table public.wa_conversations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  contact_id uuid references public.contacts(id) on delete set null,
  phone_e164 text not null,
  mode text not null default 'bot' check (mode in ('bot','human','closed')),
  assigned_to uuid references auth.users(id) on delete set null,
  last_inbound_at timestamptz,                -- 24h customer-service window starts here
  last_outbound_at timestamptz,
  unread_count integer not null default 0,
  summary text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index wa_conversations_tenant_phone on public.wa_conversations(tenant_id, phone_e164);

create table public.wa_messages (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  conversation_id uuid not null references public.wa_conversations(id) on delete cascade,
  direction text not null check (direction in ('in','out')),
  wa_message_id text,
  kind text not null check (kind in ('text','template','interactive','button_reply','list_reply',
                                     'image','document','audio','video','location','other')),
  body text,
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'received'
    check (status in ('received','queued','sent','delivered','read','failed')),
  sent_by text check (sent_by in ('bot','human','system','automation')),
  sent_by_user uuid references auth.users(id) on delete set null,
  error text,
  created_at timestamptz not null default now()
);
create unique index wa_messages_wamid on public.wa_messages(tenant_id, wa_message_id) where wa_message_id is not null;
create index wa_messages_conv_idx on public.wa_messages(conversation_id, created_at);

create table public.wa_templates (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  name text not null,
  language text not null,
  category text,
  status text,
  components jsonb not null default '[]'::jsonb,
  synced_at timestamptz not null default now(),
  primary key (tenant_id, name, language)
);

create table public.kb_sources (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  kind text not null check (kind in ('website','file','faq')),
  name text not null,
  url text,
  file_path text,
  status text not null default 'pending' check (status in ('pending','crawling','ready','error')),
  page_count integer not null default 0,
  last_crawled_at timestamptz,
  last_error text,
  created_at timestamptz not null default now()
);

create table public.kb_faqs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  question text not null,
  answer text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.kb_chunks (
  id bigint generated always as identity primary key,
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  source_id uuid references public.kb_sources(id) on delete cascade,
  faq_id uuid references public.kb_faqs(id) on delete cascade,
  url text,
  title text,
  content text not null,
  embedding extensions.vector(384),
  fts tsvector generated always as (to_tsvector('simple', coalesce(title, '') || ' ' || content)) stored,
  created_at timestamptz not null default now()
);
create index kb_chunks_tenant_idx on public.kb_chunks(tenant_id, source_id);
create index kb_chunks_fts_idx on public.kb_chunks using gin (fts);
create index kb_chunks_embedding_idx on public.kb_chunks using hnsw (embedding extensions.vector_cosine_ops);

create table public.meetings (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  instance_id uuid references public.automation_instances(id) on delete set null,
  source text not null check (source in ('google_meet','upload_audio','upload_text','paste','webhook')),
  external_id text,
  title text,
  occurred_at timestamptz,
  organizer_email text,
  attendees text[] not null default '{}',
  transcript_path text,                      -- storage path in tenant-files bucket
  transcript_chars integer,
  extraction jsonb,
  status text not null default 'pending' check (status in ('pending','processing','done','failed','skipped')),
  created_at timestamptz not null default now()
);
create unique index meetings_external on public.meetings(tenant_id, source, external_id) where external_id is not null;

create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  direction text not null check (direction in ('payable','receivable')),
  source text not null check (source in ('email','zoho_books','sheet','upload','manual')),
  external_id text,
  counterparty_name text,
  counterparty_gstin text,
  contact_email text,
  contact_phone_e164 text,
  invoice_number text,
  invoice_date date,
  due_date date,
  currency text not null default 'INR',
  subtotal numeric(14,2),
  tax_total numeric(14,2),
  total numeric(14,2),
  amount_paid numeric(14,2) not null default 0,
  status text not null default 'open'
    check (status in ('needs_review','open','partially_paid','paid','overdue','void','disputed')),
  extraction jsonb,
  confidence numeric(4,3),
  file_path text,
  reminder_step integer not null default 0,
  next_reminder_at timestamptz,
  last_reminder_at timestamptz,
  reminders_paused boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index invoices_unique on public.invoices(tenant_id, direction, coalesce(counterparty_name, ''), invoice_number)
  where invoice_number is not null;
create index invoices_reminder_idx on public.invoices(next_reminder_at)
  where next_reminder_at is not null and status in ('open','partially_paid','overdue');

create table public.jobs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  title text not null,
  description text not null,
  must_haves text[] not null default '{}',
  nice_to_haves text[] not null default '{}',
  location text,
  status text not null default 'open' check (status in ('open','paused','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.candidates (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  job_id uuid not null references public.jobs(id) on delete cascade,
  name text,
  email text,
  phone_e164 text,
  source text not null default 'upload' check (source in ('email','drive','upload','manual','api')),
  cv_path text,
  cv_hash text,
  score integer check (score between 0 and 100),
  recommendation text check (recommendation in ('shortlist','maybe','reject')),
  evaluation jsonb,
  stage text not null default 'new'
    check (stage in ('new','screened','shortlisted','interview_scheduled','rejected','hired','withdrawn')),
  interview_at timestamptz,
  decided_by uuid references auth.users(id) on delete set null,
  delete_after date not null default (current_date + 180),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index candidates_dedupe on public.candidates(job_id, cv_hash) where cv_hash is not null;
create index candidates_job_idx on public.candidates(job_id, score desc);

create table public.prospect_lists (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  name text not null,
  icp jsonb not null default '{}'::jsonb,
  source text not null check (source in ('csv','sheet','manual','apollo')),
  status text not null default 'draft' check (status in ('draft','running','paused','done')),
  settings jsonb not null default '{}'::jsonb,   -- sender, offer line, CTA, limits [AM-02]
  created_at timestamptz not null default now()
);

create table public.prospects (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  list_id uuid not null references public.prospect_lists(id) on delete cascade,
  company_name text,
  domain text,
  contact_name text,
  contact_email text check (contact_email is null or contact_email = lower(contact_email)),
  contact_title text,
  linkedin_url text,
  research jsonb,
  researched_at timestamptz,
  fit_score integer check (fit_score between 0 and 100),
  draft jsonb,
  status text not null default 'new'
    check (status in ('new','researching','researched','drafted','approved','sent',
                      'replied','bounced','opted_out','skipped','error')),
  sequence_step integer not null default 0,
  next_send_at timestamptz,
  gmail_thread_id text,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index prospects_unique on public.prospects(list_id, contact_email) where contact_email is not null;
create index prospects_send_idx on public.prospects(next_send_at) where next_send_at is not null;

create table public.suppression_list (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  value text not null,                       -- lowercased email or E.164 phone
  reason text not null default 'opt_out',
  created_at timestamptz not null default now(),
  primary key (tenant_id, value)
);

create table public.kpi_snapshots (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  day date not null,
  key text not null,                         -- e.g. revenue_inr, payments_count, sessions
  value numeric not null,
  source text not null,
  primary key (tenant_id, day, key)
);

create table public.briefs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  kind text not null check (kind in ('founder_weekly','company_daily','personal_daily')),
  user_id uuid references auth.users(id) on delete cascade,
  visibility text not null default 'company' check (visibility in ('company','personal')),
  period_start date not null,
  period_end date not null,
  content_md text not null,
  data jsonb not null default '{}'::jsonb,
  slack_channel text,
  slack_ts text,
  created_at timestamptz not null default now(),
  check (visibility = 'company' or user_id is not null)
);
create unique index briefs_unique on public.briefs(tenant_id, kind,
  coalesce(user_id, '00000000-0000-0000-0000-000000000000'::uuid), period_start);

-- ───────────────────────── [DM-06] Company Brain ─────────────────────────
create table public.brain_sources (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  connection_id uuid references public.connections(id) on delete set null,
  kind text not null check (kind in ('slack_channel','gmail','gdrive_folder','gcal','meet_transcripts',
                                     'hubspot','zoho_crm','notion','linear','jira','whatsapp','manual')),
  name text not null,
  config jsonb not null default '{}'::jsonb,
  visibility text not null check (visibility in ('company','personal')),
  owner_user_id uuid references auth.users(id) on delete cascade,
  status text not null default 'active' check (status in ('active','paused','error')),
  sync_cursor jsonb not null default '{}'::jsonb,
  last_synced_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (visibility = 'company' or owner_user_id is not null)
);

create table public.brain_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  source_id uuid not null references public.brain_sources(id) on delete cascade,
  external_id text not null,
  kind text not null check (kind in ('message','thread','email','email_thread','doc','event',
                                     'meeting','ticket','deal','note','record')),
  title text,
  author_name text,
  author_email text,
  participants text[] not null default '{}',
  occurred_at timestamptz not null,
  url text,
  content text not null,                     -- cleaned text, max 20k chars
  content_hash text not null,
  visibility text not null check (visibility in ('company','personal')),
  owner_user_id uuid references auth.users(id) on delete cascade,
  embedded_at timestamptz,
  understood_at timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (visibility = 'company' or owner_user_id is not null)
);
create unique index brain_items_source_ext on public.brain_items(source_id, external_id);
create index brain_items_tenant_time on public.brain_items(tenant_id, occurred_at desc);
create index brain_items_to_embed on public.brain_items(tenant_id) where embedded_at is null and deleted_at is null;
create index brain_items_to_understand on public.brain_items(tenant_id) where understood_at is null and deleted_at is null;

create table public.brain_chunks (
  id bigint generated always as identity primary key,
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  item_id uuid not null references public.brain_items(id) on delete cascade,
  chunk_index integer not null,
  content text not null,
  embedding extensions.vector(384),
  fts tsvector generated always as (to_tsvector('simple', content)) stored,
  visibility text not null check (visibility in ('company','personal')),
  owner_user_id uuid,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  unique (item_id, chunk_index)
);
create index brain_chunks_tenant_idx on public.brain_chunks(tenant_id, occurred_at desc);
create index brain_chunks_fts_idx on public.brain_chunks using gin (fts);
create index brain_chunks_embedding_idx on public.brain_chunks using hnsw (embedding extensions.vector_cosine_ops);

create table public.brain_entities (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  type text not null check (type in ('customer','project','person','deal','vendor','topic')),
  name text not null,
  slug text not null,
  aliases text[] not null default '{}',
  summary_md text not null default '',       -- the "page" (Obsidian-style markdown) [BR-06]
  facts jsonb not null default '{}'::jsonb,
  visibility text not null default 'company' check (visibility in ('company','personal')),
  owner_user_id uuid references auth.users(id) on delete cascade,
  last_activity_at timestamptz,
  page_updated_at timestamptz,
  needs_refresh boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (visibility = 'company' or owner_user_id is not null)
);
create unique index brain_entities_slug on public.brain_entities(tenant_id, type, slug);
create index brain_entities_name_trgm on public.brain_entities using gin (name extensions.gin_trgm_ops);

create table public.brain_item_entities (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  item_id uuid not null references public.brain_items(id) on delete cascade,
  entity_id uuid not null references public.brain_entities(id) on delete cascade,
  relation text not null default 'mentions' check (relation in ('mentions','about','from','to')),
  created_at timestamptz not null default now(),
  primary key (item_id, entity_id)
);
create index brain_item_entities_entity_idx on public.brain_item_entities(entity_id);

create table public.brain_entity_links (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  from_entity_id uuid not null references public.brain_entities(id) on delete cascade,
  to_entity_id uuid not null references public.brain_entities(id) on delete cascade,
  relation text not null default 'related',
  created_at timestamptz not null default now(),
  primary key (from_entity_id, to_entity_id, relation)
);

create table public.brain_promises (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  item_id uuid references public.brain_items(id) on delete set null,
  owner_name text,
  owner_email text,
  owner_entity_id uuid references public.brain_entities(id) on delete set null,
  counterparty_entity_id uuid references public.brain_entities(id) on delete set null,
  description text not null,
  due_date date,
  status text not null default 'open' check (status in ('open','done','overdue','dismissed')),
  confidence numeric(3,2) not null default 0.70,
  evidence_quote text,
  visibility text not null check (visibility in ('company','personal')),
  owner_user_id uuid,
  detected_at timestamptz not null default now(),
  closed_at timestamptz,
  closed_by_item_id uuid
);
create index brain_promises_open_idx on public.brain_promises(tenant_id, status, due_date);

create table public.brain_signals (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  type text not null check (type in ('customer_silent','deal_stalled','negative_sentiment',
                                     'overdue_promise','unanswered_email','escalation','other')),
  entity_id uuid references public.brain_entities(id) on delete cascade,
  severity text not null default 'medium' check (severity in ('low','medium','high')),
  title text not null,
  explanation text,
  item_ids uuid[] not null default '{}',
  status text not null default 'open' check (status in ('open','acknowledged','resolved','dismissed')),
  dedupe_key text not null,
  visibility text not null check (visibility in ('company','personal')),
  owner_user_id uuid,
  detected_at timestamptz not null default now(),
  resolved_at timestamptz
);
create unique index brain_signals_open_dedupe on public.brain_signals(tenant_id, dedupe_key)
  where status in ('open','acknowledged');

-- ───────────────────────── [DM-07] Ask, Slack map, billing, demo ─────────────────────────
create table public.ask_threads (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  channel text not null check (channel in ('console','slack')),
  slack_channel text,
  slack_thread_ts text,
  title text,
  summary text,                              -- rolling summary [AI-11]
  message_count integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index ask_threads_user_idx on public.ask_threads(tenant_id, user_id, updated_at desc);

create table public.ask_messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.ask_threads(id) on delete cascade,
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('user','assistant')),
  content text not null,
  citations jsonb not null default '[]'::jsonb,
  tools_used text[] not null default '{}',
  cost_usd numeric(10,6) not null default 0,
  feedback smallint check (feedback in (-1, 1)),  -- 👍 = 1, 👎 = -1 [UI-15]
  created_at timestamptz not null default now()
);
create index ask_messages_thread_idx on public.ask_messages(thread_id, created_at);

create table public.slack_user_map (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  slack_user_id text not null,
  user_id uuid references auth.users(id) on delete cascade,
  email text,
  updated_at timestamptz not null default now(),
  primary key (tenant_id, slack_user_id)
);

create table public.billing_invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  number text not null unique,
  kind text not null check (kind in ('setup','monthly','custom')),
  period_start date,
  period_end date,
  amount_inr numeric(12,2) not null,
  gst_inr numeric(12,2) not null default 0,
  total_inr numeric(12,2) generated always as (amount_inr + gst_inr) stored,
  status text not null default 'draft' check (status in ('draft','sent','paid','overdue','void')),
  pdf_url text,
  pay_url text,
  issued_at date,
  due_at date,
  paid_at date,
  notes text,
  created_at timestamptz not null default now()
);
create index billing_invoices_tenant_idx on public.billing_invoices(tenant_id, issued_at desc);

create table public.demo_bots (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  tenant_id uuid not null references public.tenants(id) on delete cascade,   -- the demo tenant
  prospect_name text not null,
  website text not null,
  kb_source_id uuid references public.kb_sources(id) on delete set null,
  profile jsonb not null default '{}'::jsonb,
  expires_at timestamptz not null,
  message_count integer not null default 0,
  transcript jsonb not null default '[]'::jsonb,   -- [{at, role, text}], last 200 [PK-06]
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

-- ───────────────────────── updated_at triggers ─────────────────────────
do $$
declare t text;
begin
  foreach t in array array['tenants','connections','tenant_ai_config','automation_templates',
    'automation_instances','contacts','leads','wa_conversations','kb_faqs','invoices','jobs',
    'candidates','prospects','brain_sources','brain_items','brain_entities','ask_threads','slack_user_map']
  loop
    execute format('create trigger %I before update on public.%I for each row execute function public.set_updated_at()',
                   t || '_updated_at', t);
  end loop;
end $$;

-- ───────────────────────── [DM-08] access helpers ─────────────────────────
create or replace function public.is_agency_staff()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.agency_staff s where s.user_id = (select auth.uid()));
$$;

create or replace function public.is_tenant_member(p_tenant uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.memberships m
                 where m.tenant_id = p_tenant and m.user_id = (select auth.uid()))
         or public.is_agency_staff();
$$;

create or replace function public.has_tenant_role(p_tenant uuid, p_min_role text)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_agency_staff() or exists (
    select 1 from public.memberships m
    where m.tenant_id = p_tenant and m.user_id = (select auth.uid())
      and public.role_rank(m.role) >= public.role_rank(p_min_role));
$$;

-- company rows: any member (or agency staff); personal rows: only their owner
create or replace function public.can_see_row(p_tenant uuid, p_visibility text, p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_visibility = 'personal'
              then p_owner = (select auth.uid()) and exists (
                     select 1 from public.memberships m
                     where m.tenant_id = p_tenant and m.user_id = (select auth.uid()))
              else public.is_tenant_member(p_tenant) end;
$$;

-- ───────────────────────── RLS ─────────────────────────
-- 1) member-readable tenant tables
do $$
declare t text;
begin
  foreach t in array array['automation_instances','runs','run_events','metrics_daily','approvals',
    'notifications','ai_usage_monthly','contacts','leads','wa_conversations','wa_messages','wa_templates',
    'kb_sources','kb_faqs','kb_chunks','meetings','invoices','jobs','candidates','prospect_lists',
    'prospects','suppression_list','kpi_snapshots','brain_item_entities','brain_entity_links']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_tenant_member(tenant_id))',
                   t || '_member_select', t);
  end loop;
end $$;

-- 2) admin-readable tenant tables
do $$
declare t text;
begin
  foreach t in array array['connections','tenant_ai_config','audit_log','ai_calls','invitations','slack_user_map']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.has_tenant_role(tenant_id, %L))',
                   t || '_admin_select', t, 'admin');
  end loop;
end $$;

-- 3) visibility-aware Brain tables
do $$
declare t text;
begin
  foreach t in array array['brain_sources','brain_items','brain_chunks','brain_entities',
                           'brain_promises','brain_signals']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.can_see_row(tenant_id, visibility, owner_user_id))',
                   t || '_visible_select', t);
  end loop;
end $$;

alter table public.briefs enable row level security;
create policy briefs_visible_select on public.briefs for select to authenticated
  using (public.can_see_row(tenant_id, visibility, user_id));

-- 4) special cases
alter table public.tenants enable row level security;
create policy tenants_member_select on public.tenants for select to authenticated
  using (public.is_tenant_member(id));

alter table public.memberships enable row level security;
create policy memberships_member_select on public.memberships for select to authenticated
  using (public.is_tenant_member(tenant_id));

alter table public.profiles enable row level security;
create policy profiles_select on public.profiles for select to authenticated
  using (id = (select auth.uid())
         or public.is_agency_staff()
         or exists (select 1 from public.memberships m1
                    join public.memberships m2 on m1.tenant_id = m2.tenant_id
                    where m1.user_id = (select auth.uid()) and m2.user_id = profiles.id));

alter table public.agency_staff enable row level security;
create policy agency_staff_self_select on public.agency_staff for select to authenticated
  using (user_id = (select auth.uid()));

alter table public.plans enable row level security;
create policy plans_select on public.plans for select to authenticated using (true);

alter table public.automation_templates enable row level security;
create policy automation_templates_select on public.automation_templates for select to authenticated using (true);

alter table public.ask_threads enable row level security;
create policy ask_threads_own_select on public.ask_threads for select to authenticated
  using (user_id = (select auth.uid()) and public.is_tenant_member(tenant_id));

alter table public.ask_messages enable row level security;
create policy ask_messages_own_select on public.ask_messages for select to authenticated
  using (user_id = (select auth.uid()) and public.is_tenant_member(tenant_id));

alter table public.billing_invoices enable row level security;
create policy billing_invoices_owner_select on public.billing_invoices for select to authenticated
  using (public.has_tenant_role(tenant_id, 'owner'));

-- service-only tables: RLS on, no policies
alter table public.ai_cache enable row level security;
alter table public.ai_batches enable row level security;
alter table public.demo_bots enable row level security;

-- ───────────────────────── service-role functions ─────────────────────────
create or replace function public.increment_metrics(p_tenant uuid, p_instance uuid, p_day date, p_metrics jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare k text; v text;
begin
  for k, v in select key, value from jsonb_each_text(p_metrics) loop
    insert into public.metrics_daily(tenant_id, instance_id, day, key, value)
    values (p_tenant, p_instance, p_day, k, v::numeric)
    on conflict (tenant_id, instance_id, day, key)
      do update set value = public.metrics_daily.value + excluded.value;
  end loop;
end $$;

-- Vault wrappers [SC-02]. Secrets are JSON strings; names are 'conn:<connection_id>'.
create or replace function public.app_create_secret(p_secret text, p_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  select vault.create_secret(p_secret, p_name, 'weflow connection secret') into v_id;
  return v_id;
end $$;

create or replace function public.app_update_secret(p_id uuid, p_secret text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform vault.update_secret(p_id, p_secret);
end $$;

create or replace function public.app_read_secret(p_id uuid)
returns text language sql stable security definer set search_path = '' as $$
  select decrypted_secret from vault.decrypted_secrets where id = p_id;
$$;

create or replace function public.app_delete_secret(p_id uuid)
returns void language sql security definer set search_path = '' as $$
  delete from vault.secrets where id = p_id;
$$;

-- Hybrid search (vector + full text, reciprocal rank fusion) [BR-04]
-- Tenant filters are applied after the HNSW scan. If Supabase's pgvector is >= 0.8
-- (select extversion from pg_extension where extname = 'vector'), add
--   set hnsw.iterative_scan = 'relaxed_order'
-- to both search functions in a later migration so filtered queries keep enough rows.
create or replace function public.brain_search(
  p_tenant uuid, p_user uuid, p_query text, p_embedding extensions.vector(384),
  p_limit integer default 12, p_since timestamptz default null)
returns table (chunk_id bigint, item_id uuid, content text, occurred_at timestamptz, score double precision)
language sql stable security definer set search_path = ''
as $$
  with vec as (
    select s.id, row_number() over (order by s.dist) as rnk
    from (select c.id, c.embedding operator(extensions.<=>) p_embedding as dist
          from public.brain_chunks c
          where c.tenant_id = p_tenant
            and (c.visibility = 'company' or c.owner_user_id = p_user)
            and (p_since is null or c.occurred_at >= p_since)
            and c.embedding is not null
          order by dist
          limit 50) s
  ),
  fts as (
    select s.id, row_number() over (order by s.r desc) as rnk
    from (select c.id, ts_rank_cd(c.fts, q) as r
          from public.brain_chunks c, websearch_to_tsquery('simple', p_query) q
          where c.tenant_id = p_tenant
            and (c.visibility = 'company' or c.owner_user_id = p_user)
            and (p_since is null or c.occurred_at >= p_since)
            and c.fts @@ q
          order by r desc
          limit 50) s
  ),
  fused as (
    select u.id, sum(1.0 / (60 + u.rnk))::double precision as score
    from (select id, rnk from vec union all select id, rnk from fts) u
    group by u.id
  )
  select c.id, c.item_id, c.content, c.occurred_at, f.score
  from fused f join public.brain_chunks c on c.id = f.id
  order by f.score desc
  limit p_limit;
$$;

create or replace function public.kb_search(
  p_tenant uuid, p_source_ids uuid[], p_query text, p_embedding extensions.vector(384),
  p_limit integer default 6)
returns table (chunk_id bigint, url text, title text, content text, score double precision)
language sql stable security definer set search_path = ''
as $$
  with base as (
    select c.* from public.kb_chunks c
    where c.tenant_id = p_tenant
      and (p_source_ids is null or c.source_id = any(p_source_ids) or c.faq_id is not null)
  ),
  vec as (
    select s.id, row_number() over (order by s.dist) as rnk
    from (select b.id, b.embedding operator(extensions.<=>) p_embedding as dist
          from base b where b.embedding is not null order by dist limit 30) s
  ),
  fts as (
    select s.id, row_number() over (order by s.r desc) as rnk
    from (select b.id, ts_rank_cd(b.fts, q) as r
          from base b, websearch_to_tsquery('simple', p_query) q
          where b.fts @@ q order by r desc limit 30) s
  ),
  fused as (
    select u.id, sum(1.0 / (60 + u.rnk))::double precision as score
    from (select id, rnk from vec union all select id, rnk from fts) u
    group by u.id
  )
  select c.id, c.url, c.title, c.content, f.score
  from fused f join public.kb_chunks c on c.id = f.id
  order by f.score desc
  limit p_limit;
$$;

-- lock down every security-definer function to the service role
do $$
declare f text;
begin
  foreach f in array array[
    'public.increment_metrics(uuid, uuid, date, jsonb)',
    'public.app_create_secret(text, text)',
    'public.app_update_secret(uuid, text)',
    'public.app_read_secret(uuid)',
    'public.app_delete_secret(uuid)',
    'public.brain_search(uuid, uuid, text, extensions.vector, integer, timestamptz)',
    'public.kb_search(uuid, uuid[], text, extensions.vector, integer)',
    'public.ai_calls_rollup()']
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;

-- ───────────────────────── new user → profile ─────────────────────────
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, email, full_name, avatar_url)
  values (new.id, coalesce(lower(new.email), ''),
          new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'avatar_url')
  on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ───────────────────────── [DM-09] storage ─────────────────────────
-- Private bucket. No storage policies: files are uploaded and downloaded only via
-- server code (service role) after requireRole(), using short-lived signed URLs.
insert into storage.buckets (id, name, public) values ('tenant-files', 'tenant-files', false)
on conflict (id) do nothing;

-- ───────────────────────── reference data ─────────────────────────
insert into public.plans (key, name, monthly_fee_inr, setup_fee_inr_min, setup_fee_inr_max, entitlements) values
('automate', 'Automate', 50000, 75000, 100000,
 '{"max_automations":2,"seats":5,"brain":"none","ask_scope":"automations","slack_approvals":false,"spend_caps_editable":false,"custom_automations_per_quarter":0,"history_days":30,"priority_support":false}'),
('operate', 'Operate', 75000, 150000, 150000,
 '{"max_automations":4,"seats":15,"brain":"lite","ask_scope":"company","slack_approvals":true,"spend_caps_editable":true,"custom_automations_per_quarter":0,"history_days":90,"priority_support":false}'),
('ai_first', 'AI-First', 100000, 250000, 300000,
 '{"max_automations":8,"seats":50,"brain":"full","ask_scope":"company","slack_approvals":true,"spend_caps_editable":true,"custom_automations_per_quarter":1,"history_days":365,"priority_support":true}'),
('demo', 'Demo', 0, 0, 0,
 '{"max_automations":8,"seats":10,"brain":"full","ask_scope":"company","slack_approvals":true,"spend_caps_editable":true,"custom_automations_per_quarter":0,"history_days":30,"priority_support":false}')
on conflict (key) do nothing;

insert into public.automation_templates (key, name, description, category, version)
values ('custom', 'Custom automation', 'Built for one client by WeFlow', 'custom', 1)
on conflict (key) do nothing;
