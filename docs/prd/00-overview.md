# 00 · Product overview

WeFlow Platform PRD, v1.0 (2026-12-21). Owner: WeFlow Media.
Every section has an ID like `[OV-01]`. Load one section with `scripts/prd.sh OV-01`; list them all with `scripts/prd.sh --list`.

## [OV-01] Product in one page

WeFlow Media is an AI automation agency. It sells startups and small and mid-sized businesses **done-for-you automations plus a client dashboard**, on a monthly retainer (₹50k–1.5L/month plus a setup fee).

The software we build is **WeFlow Platform**. It has five parts:

1. **WeFlow Console**: a multi-client web dashboard. Each client logs in to see their automations running, approve AI actions, manage users and roles, connect apps and their own AI API key, see their plan and invoices, and use the Company Brain.
2. **Automation runtime**: self-hosted **n8n** runs the fixed, repeatable workflow steps. It calls the **WeFlow Runtime API** for anything that needs judgment (AI), a human (approvals), or a client's credentials (actions).
3. **AI gateway**: one place in our code that calls Claude or OpenAI with the **client's own API key** (BYOK). It picks the cheapest model tier that does the job, checks the client's monthly AI budget, validates the structured output, and logs cost.
4. **Company Brain**: connects the client's communication channels (Slack, Gmail, Drive, Calendar, meeting transcripts, CRM, project tools, WhatsApp). It writes linked pages for each customer, project and person (like an Obsidian vault, but multi-user). It tracks promises and risks, sends daily briefs, and answers questions in the Console and in Slack.
5. **Channels**: a per-client **Slack app** (updates, alerts, approvals with buttons, Ask), the client's **WhatsApp Business** number (customer conversations), and email.

The 8 showcase automations (full specs in [AM-01] to [AM-08]):

| Key | Name | Value |
|---|---|---|
| `lead_responder` | Instant lead reply | Revenue: replies to every lead in under 60 seconds, qualifies, books calls |
| `outbound_research` | Outbound research engine | Revenue: researched, personal first lines at scale |
| `whatsapp_agent` | WhatsApp agent trained on the business | Revenue + support: answers, captures leads, hands over to humans |
| `meeting_actions` | Meeting to action | Replaces admin: recap, tasks, CRM note, follow-up draft |
| `invoice_chaser` | Invoice and payment chaser | Replaces admin: reads bills, chases receivables |
| `hiring_screener` | Hiring screener | Replaces admin: scores CVs, schedules interviews |
| `founder_brief` | Founder's Monday brief | Founder time: one message with what changed |
| Company Brain | Platform feature, not an n8n workflow | Founder time: the whole picture of the company |

## [OV-02] Goals and non-goals

### Goals for v1
- **G1 Sell fast.** After milestone M3 ([BP-01]) the project lead can demo and sell the Automate package with 3 working automations (lead_responder, whatsapp_agent, meeting_actions), the Console and Slack.
- **G2 Cost-first.** Platform running cost stays under about ₹5,000/month for the first 10 clients. AI is paid by clients on their own keys. Repeatable steps never call an LLM.
- **G3 Safe by default.** Strict tenant isolation, client secrets encrypted, every outbound money or customer message action can require human approval, and there is a kill switch per automation.
- **G4 Buildable by one part-time founder with Claude Code.** One repo, one language (TypeScript), one database, boring tech, small well-specified tasks.
- **G5 Visible value.** Every automation reports "hours saved" and business outcomes, so renewals are easy.

### Non-goals for v1
- No self-serve signup. Agency staff create tenants (clients).
- No visual workflow builder for clients. Clients never see or edit n8n (n8n licence, [SC-04]).
- No usage-based AI billing by WeFlow. Clients pay AI providers directly.
- No mobile app. The Console is responsive, and Slack and WhatsApp are the mobile surfaces.
- No Kubernetes, microservices, separate vector database, or LangChain-style frameworks.
- Not in v1: Tally live sync, LinkedIn automation, Google Ads API, live in-meeting bots, card or UPI auto-debit subscriptions. These are listed as later options where relevant.

## [OV-03] Users and roles

| Who | Where | Role key | Can do |
|---|---|---|---|
| WeFlow admin (the project lead) | `/admin` | `agency_admin` | Everything across all tenants: create tenants, deploy automations, view-as (read-only, audited), billing records, model prices |
| WeFlow engineer | `/admin` | `agency_engineer` | Same as admin except billing records and deleting tenants |
| Client owner (founder) | `/t/<slug>` | `owner` | Everything in their tenant, including billing, AI key, deleting data, and transferring ownership |
| Client admin | `/t/<slug>` | `admin` | Manage users (except owners), connections, automation settings, budgets |
| Client operator | `/t/<slug>` | `operator` | Approve or reject drafts, reply in the WhatsApp inbox, manage leads, candidates and invoices, use Ask |
| Client viewer | `/t/<slug>` | `viewer` | Read everything allowed in their tenant, use Ask |
| Lead, candidate or customer of the client | WhatsApp, email | none | Receives messages. Never logs in. |

The full permission matrix is in [AU-02].

## [OV-04] Packages

Prices are drafts to test on the first sales calls. GST (18%) is added on invoices.

| Package key | Name | Monthly | Setup (one-time) | What's included |
|---|---|---|---|---|
| `automate` | Automate | ₹50,000 | ₹75,000–1,00,000 | Up to 2 automations; Console (overview, automations, approvals, users); Slack updates + Ask over automation data; monthly tuning; 5 seats |
| `operate` | Operate | ₹75,000 | ₹1,50,000 | Up to 4 automations; Slack approvals; alerts; AI spend caps; **Brain Lite** (Slack, Gmail, Drive, Calendar; Ask + daily brief); monthly results call; 15 seats |
| `ai_first` | AI-First | ₹1,00,000–1,50,000 | ₹2,50,000–3,00,000 | Up to 8 automations + 1 custom per quarter; **full Company Brain** (all connectors, pages, promises, risks, timeline); priority support; quarterly AI roadmap; 50 seats |

Minimum term: 3 months. Entitlement keys and enforcement are in [PK-01] and [PK-02].

## [OV-05] Glossary

- **Tenant**: one client company. Every tenant-owned row has `tenant_id`.
- **Automation template**: our reusable automation (code + n8n workflow JSON + AI tasks), for example `lead_responder` v3.
- **Automation instance**: a template deployed for one tenant, with settings, an on/off switch, and its own n8n workflow copies.
- **Run**: one execution of an instance, logged by the runtime API, not taken from n8n's own execution log.
- **AI task**: a named, versioned prompt with input and output schemas, for example `lead.triage_and_draft`. It's called through the AI gateway.
- **Tier**: `fast` (cheap), `smart` (writing and judgment), `max` (rare, hardest). Each maps to a model per provider.
- **Action**: a typed operation on a client system (send WhatsApp, send email, book a calendar slot, upsert CRM contact). It's executed by our code with the client's credentials, and requested by n8n through the runtime API.
- **Approval**: a pending human decision on a draft. n8n waits on it, and it's decided in the Console or Slack.
- **Brain item**: one normalized piece of company communication (a message, email, document, event, ticket).
- **Brain page**: an auto-written markdown page for a customer, project, person, deal, vendor or topic, linked to others with `[[Name]]` links.
- **Promise**: a commitment found in communication ("I'll send the proposal Friday").
- **Signal**: a risk found by the Brain (customer silent, deal stalled, overdue promise).
- **BYOK**: bring your own key. The client's Anthropic or OpenAI API key, stored encrypted.

## [OV-06] Key decisions

The full log with reasons is in `docs/DECISIONS.md`. Don't re-open these without the project lead.
1. Monorepo, TypeScript, Next.js app + worker. No microservices.
2. One server in India running Docker Compose (Caddy, web, worker, n8n, n8n-postgres): an Oracle Cloud Always Free Arm VM for the MVP ([AR-05]). Supabase (Mumbai, free plan until paying clients) for the app database, auth and storage.
3. Shared database, `tenant_id` on every row, Row Level Security (RLS) for reads, and server-side role checks plus service-role writes ([DM-08]).
4. n8n is internal only. It never holds client app credentials. It calls the WeFlow Runtime API for AI, actions and approvals.
5. AI through our own gateway with official SDKs (`@anthropic-ai/sdk`, `openai`). We don't use Vercel AI SDK, LangChain or Managed Agents in v1.
6. Default models: Anthropic `fast=claude-haiku-5-5`, `smart=claude-sonnet-5-5`, `max=claude-opus-5-5`. OpenAI `fast=gpt-6-luna`, `smart=gpt-6.2-sol`, `max=gpt-6.3-astra`. These are config values ([AI-03]).
7. Embeddings run locally in the worker (`multilingual-e5-small`, 384 dimensions). No embedding API cost.
8. Client-owned integration apps: a Google OAuth client in the client's Workspace, a Slack app in the client's workspace, and a WhatsApp Business account on the client's Meta account.
9. Billing v1 is manual GST invoices recorded in the Console, with no auto-debit.
10. The Company Brain is a Console section plus Slack, with two visibility levels: `company` and `personal`.

## [OV-07] How to read and use this PRD

- `docs/prd/INDEX.md` lists every section ID with its title, file and lines. Load sections with `scripts/prd.sh <ID ...>`, or a task with its whole context pack with `scripts/prd.sh --task T-0xx` ([CC-08]).
- Each build task in `15-build-plan.md` lists its **context pack**: the section IDs and code files to read. Don't read whole PRD files.
- If a requirement is unclear, check `docs/DECISIONS.md`. If it's still unclear, choose the simplest option that meets the acceptance criteria, write the choice in `docs/DECISIONS.md`, and keep going.
- Library APIs change. When unsure of a function name or signature, look it up (the `docs-researcher` agent, Context7, or official docs). Never guess an API.
