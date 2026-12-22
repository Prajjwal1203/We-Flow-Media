# 13 · Packages, billing, admin and demo

## [PK-01] Plans and entitlements

Plans are rows in `plans` (seeded in the migration). Prices are drafts ([OV-04]). The `entitlements` JSON:

| Key | Type | `automate` | `operate` | `ai_first` | `demo` | Meaning |
|---|---|---|---|---|---|---|
| `max_automations` | int | 2 | 4 | 8 | 8 | Active instances (not counting `custom`) |
| `seats` | int | 5 | 15 | 50 | 10 | Members + pending invites |
| `brain` | none, lite, full | none | lite | full | full | [BR-01] |
| `ask_scope` | automations, company | automations | company | company | company | Ask tools ([BR-10]) |
| `slack_approvals` | bool | false | true | true | true | Approve and edit from Slack ([CH-02]) |
| `spend_caps_editable` | bool | false | true | true | true | Clients can change their AI cap (agency always can) |
| `custom_automations_per_quarter` | int | 0 | 0 | 1 | 0 | [AM-09] |
| `history_days` | int | 30 | 90 | 365 | 30 | How far back runs, charts and Ask over automation data go |
| `priority_support` | bool | false | false | true | false | Shown on Billing; support SLA in the contract |

Per-client deals use `tenants.entitlement_overrides` (same keys; a key there replaces the plan's value). Agency admins edit overrides in `/admin/tenants/<id>`, audited.

Automations per plan (`planMin` in each definition): `lead_responder`, `whatsapp_agent`, `meeting_actions`, `founder_brief` → automate; `invoice_chaser`, `hiring_screener`, `outbound_research` → automate too (the 2-automation limit does the gating). Brain features need `brain` ≠ `none`.

## [PK-02] Enforcing entitlements

`src/server/entitlements.ts`:

```ts
getEntitlements(tenantId): Promise<Entitlements>        // plan ⊕ overrides, cached 60 s
assertEntitlement(tenantId, check: EntitlementCheck)     // throws AppError('not_in_plan', 403, {upgradeTo})
```

| Where | Check |
|---|---|
| Create or enable an automation instance | Count of enabled non-custom instances < `max_automations`; template `planMin` ≤ plan |
| Invite a member | Members + pending invites < `seats` |
| Brain pages: Sources, Pages, Promises, Risks | `brain` level ([UI-10] gating) |
| Brain jobs (`brain.*`) | Skip tenants whose `brain` is `none`; lite skips pages, promises and signals |
| Ask tools | `ask_scope` ([BR-10]) |
| Slack approval buttons | `slack_approvals` (without it, the Slack message links to the Console) |
| AI budget form | `spend_caps_editable` or agency |
| Runs, charts, Ask history queries | `created_at >= now() - history_days` |
| AI tasks with `planFeature` | `brain` tasks need `brain` ≠ `none` |

Downgrades: never delete data. Extra automations are paused (the client picks which stay on), Brain sources pause, and seats above the limit become read-only (`viewer`) until removed.

The Console shows locked features with "Available on Operate" and a "Talk to WeFlow" button (opens WhatsApp to WeFlow's number).

## [PK-03] Billing v1 (manual, GST invoices)

No payment-gateway subscriptions and no invoice generator in v1. The project lead issues the legal GST invoice in an accounting tool (for example Zoho Invoice's free plan, or the accountant's software), which handles GST formats, numbering and e-invoicing rules. The Console only records and shows invoices. B2B clients pay by bank transfer (NEFT, RTGS or IMPS), UPI, or a payment link.

- Agency admin adds a `billing_invoices` row in `/admin/tenants/<id>/billing`: number (as issued), kind (`setup`, `monthly`, `custom`), period, amount, GST, issue and due dates, the PDF (uploaded to Storage at `<tenant_id>/billing/<number>.pdf`; `pdf_url` holds the path) and an optional `pay_url`.
- "Send" emails the owners and the billing email from `tenants.profile.billing.billing_email` a 7-day signed link to the PDF (Resend) and sets `status='sent'`.
- Overdue (nightly): `sent` invoices past `due_at` become `overdue`; an email reminder goes to the owners at +1 and +7 days. At +15 days agency admins are notified to decide on pausing the tenant (never automatic).
- "Mark paid" (agency admin) with the date and a reference in `notes`.
- Owners see the Billing page ([UI-13]): plan, monthly fee, setup fee, invoices (download, pay link, status) and the line "AI usage is billed by your AI provider directly", with month-to-date AI spend.
- `tenants.profile.billing` = `{legal_name, gstin, state, address, billing_email}` (filled during onboarding; shown read-only to owners).
- Automatic subscriptions (Razorpay Subscriptions or e-mandates) are a later decision. Add only when the project lead asks.

## [PK-04] Tenant lifecycle

| Status | Meaning | Effects |
|---|---|---|
| `onboarding` | Created, being set up | Automations can be deployed and tested; outbound messages only to `test_recipients` and the demo allowlist |
| `active` | Live | Everything runs |
| `paused` | Non-payment or client request | Every automation acts as disabled ([RT-11]); Brain jobs stop; Console stays readable with a banner; Ask stays on |
| `churned` | Ended | Workflows deleted from n8n, Brain jobs stop, Console read-only for 30 days, then data deletion |

**Create tenant** (`/admin/tenants/new`, agency admin): name, slug, website, plan, time zone, owner email(s) → creates `tenants`, `tenant_ai_config`, invites the owner ([AU-03]), and the onboarding checklist.

**Onboarding checklist** (shown on Overview until done, tracked in `tenants.settings.onboarding`): company profile filled ([UI-14]), AI key added and tested, Slack connected and channels chosen, Google Workspace connected (if needed), WhatsApp connected and templates approved (if needed), automations deployed and tested with test recipients, Brain consent recorded and sources connected (Operate and up), first results call booked.

**Offboarding** (job `tenant.offboard`, agency admin confirms by typing the slug):
1. Export a ZIP (CSV per table, Brain pages as Markdown) and email the owners a 7-day link.
2. Deactivate and delete the tenant's n8n workflows and credentials ([RT-04] `removeInstance`).
3. Delete Vault secrets, Storage files and finally the tenant row (cascade). Keep `billing_invoices` copies outside the tenant (exported to the agency's records first: invoices are legal records kept for 8 years under Indian GST rules).
4. Audit row `tenant.deleted` in an agency-level audit entry (tenant_id null).

## [PK-05] Admin area `/admin` (agency staff only)

| Page | Purpose |
|---|---|
| `/admin/tenants` | List with plan, status, MRR, automations on, failures in 24 h, AI spend this month, last client login. Create tenant. Open (view-as, [AU-04]) |
| `/admin/tenants/<id>` | Plan and overrides, status changes, billing invoices, onboarding checklist, instances with Deploy, Upgrade, Pause, Run test, Rotate token |
| `/admin/templates` | Templates and versions in code vs. DB; which tenants run which version; "Upgrade all to vN" (one job per instance) |
| `/admin/demo-bots` | Create and manage prospect demo bots ([PK-06]) |
| `/admin/health` | Critical notifications across tenants, failed jobs (pg-boss), n8n reachable, last backup time, disk and memory of the VPS (from a `system.health` job reading `/proc`), queue depths |
| `/admin/models` | Tier map and prices ([AI-03]), per-tenant overrides, "Test all tiers" |

`agency_engineer` can use everything except billing, plan changes, overrides and tenant deletion.

## [PK-06] Demo mode and prospect demo bots

**Demo tenant** (`pnpm seed:demo`, `is_demo=true`, plan `demo`): "Chai & Co Foods" (a fictional D2C brand), with 90 days of realistic data: leads, conversations, runs and metrics, invoices, candidates, a Brain with pages, promises and risks, and briefs. Every automation is deployed. Side-effect actions are simulated except for the allowlist ([RT-11]). AI uses WeFlow's key with `DEMO_MONTHLY_CAP_USD`. The project lead uses it on discovery calls: submit a lead form on a phone and show the WhatsApp reply live (the project lead's or the prospect's number in the allowlist for that call).

**Prospect demo bots** (`/admin/demo-bots`): a personal WhatsApp-style web chat trained on the prospect's own website, made before a sales call.
1. Agency enters the prospect name and website → job `demo.build`: crawl up to 6 pages (same crawler as [AM-03], same robots rules) into a `kb_sources` row of the demo tenant → **AI** `demo.site_profile` ([PR-15]) → save `demo_bots` with `code` (10 random base62 characters), `profile`, `expires_at` (+14 days).
2. Public page `/demo/<code>`: no login, a phone-frame chat UI in the prospect's name, a banner "Demo by WeFlow Media, built from <website>", and a "Talk to WeFlow" button.
3. Chat: `POST /api/demo/<code>/chat` → `wa.reply` with the demo bot's profile (instead of the tenant profile) and `kb_search` limited to that bot's source. Limits: 60 messages per bot in total, 20 per visitor IP per hour, 600 characters per message. Over the limit → "This demo has reached its limit. Talk to WeFlow to see more."
4. Expired or unknown code → 404 page with WeFlow's contact button.
5. Each chat message is appended to `demo_bots.transcript` (`{at, role, text}`, last 200 kept) and counted in `message_count`, so the project lead can see what the prospect asked before the call.
