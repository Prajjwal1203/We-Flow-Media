# 05 · WeFlow Console (UI)

## [UI-01] Design system

- Style: the WeFlow "Midnight Precision" look from the marketing site. Dark by default, with a light theme toggle. It should feel premium and calm, and **not like a generic AI template**.
- Tokens (CSS variables in `globals.css`, Tailwind v4 `@theme`): background `#0B0D12`, surface `#12151C`, raised `#181C25`, border `#232836`, text `#E6E8EE`, muted `#8B93A7`, accent `#7C9CFF`, success `#3DD68C`, warning `#F5B94A`, danger `#F2555A`. Radius 10px. Font: Inter (or Geist) for text, JetBrains Mono for IDs and code.
- Components: shadcn/ui only (Button, Card, Badge, Table, Tabs, Dialog, Sheet, DropdownMenu, Command, Tooltip, Toast (sonner), Form, Input, Textarea, Select, Switch, Skeleton, Chart). Icons from lucide-react.
- Numbers: money as ₹1,25,000 (Indian grouping, `Intl.NumberFormat('en-IN')`). Durations: "1h 20m". Times: relative ("5 min ago") with the absolute time in a tooltip, in the tenant's time zone.
- Every list has an empty state that explains what will appear and how to make it appear, plus a loading skeleton and an error state with retry.
- Accessibility: focus rings visible, all actions keyboard-reachable, labels on inputs, contrast AA.

## [UI-02] Navigation and layout

- URL base: `/t/<slug>/…`. Left sidebar (collapsible; bottom sheet on mobile) with tenant switcher at top.
- Sidebar items (hidden if not in plan or not permitted):
  1. Overview
  2. Automations
  3. Approvals (badge: pending count)
  4. Inbox (only if `whatsapp_agent` instance exists; badge: unread)
  5. Leads (if `lead_responder` or `whatsapp_agent`)
  6. Domain pages, one per active automation: Outbound, Meetings, Invoices, Hiring
  7. Company Brain (if plan brain ≠ none, or shows an "Upgrade" teaser card for automate plan)
  8. Connections (admin+)
  9. Team (admin+)
  10. Billing (owner)
  11. Settings
- Top bar: search (⌘K command palette: jump to pages, automations, leads, Brain pages), **Ask button** (opens Ask panel, [UI-15]), notifications bell, user menu.
- The agency view-as banner shows on top when an agency user is viewing ([AU-04]).
- Data freshness: server components plus a `router.refresh()` every 30 s on Overview, Approvals and Inbox (no websockets in v1).

## [UI-03] Overview page

Purpose: in 10 seconds a founder sees that things are working and what needs them.

Layout, top to bottom:
1. **Greeting row**: "Good morning, Asha". Date. Plan badge.
2. **Needs your attention** (only if items exist): pending approvals (count + oldest age, button "Review"), failed runs in the last 24 h, connection problems, AI budget warnings. Each is a row with an action button.
3. **KPI cards** (this month, with change vs last month): Hours saved (sum of `minutes_saved` / 60), Leads handled, Conversations handled, Runs (with success rate), AI spend (₹ and $; bar against the cap).
4. **Automation health strip**: one tile per instance with name, on/off status dot, last run ("2 min ago"), 7-day success rate, and a mini sparkline of runs per day.
5. **Latest brief** (if Brain or founder_brief): first 5 lines + "Open".
6. **Recent activity** feed: the last 20 run summaries and approvals across automations.

Data: `metrics_daily` (month and previous month), `runs` (last 24 h), `approvals` (pending), `notifications` (unresolved), `ai_usage_monthly`, `tenant_ai_config.monthly_cap_usd`, `briefs` (latest visible).

## [UI-04] Automations list

- Grid of cards. Each card shows the template name and description, status pill (Active, Paused, Error, Draft), an on/off **Switch** (admin+; confirm dialog "Turn off Instant lead reply? New leads will not get automatic replies."), key metric for the month (e.g. "312 leads handled"), last run, and a link to details.
- Locked cards for templates not in the plan: "Available on Operate" with a contact button (opens WhatsApp to WeFlow).
- Turning on is blocked with a reason when required connections are missing ("Connect WhatsApp first" with a link).

## [UI-05] Automation detail `/t/<slug>/automations/<key>`

Tabs:
1. **Overview**: what it does (from the template README), daily chart of the main metrics (30 days), hours saved, success rate, recent failures with error messages in plain language.
2. **Runs**: table (time, trigger, status, summary, duration). Filters for status and date. Clicking a row opens a side Sheet with the run timeline (`run_events`), AI calls (task, model, cost), actions taken, and linked approval.
3. **Settings** (admin+): form auto-generated from the template's zod settings schema (shown via `settings_json_schema`). Save makes the server validate with zod, update `automation_instances.settings` and audit. Settings take effect on the next run (n8n reads them from `runs/start`).
4. **Activity**: audit entries for this automation.

Agency-only actions (in a "WeFlow" dropdown): Deploy / Upgrade to vX, Redeploy, Run test (fires the template's test payload with `is_test=true`), View in n8n (link to the editor via SSH tunnel URL).

## [UI-06] Approvals `/t/<slug>/approvals`

- Tabs: Pending, Decided (last 30 days).
- List item: kind icon, title, automation name, created time, expires in. Bulk select for `outreach_batch` items.
- Detail panel: summary; the draft rendered the way the recipient will see it (WhatsApp bubble, email preview); editable fields (only those in `editable_fields`) as inputs; buttons **Approve**, **Approve with edits**, **Reject** (optional reason). Keyboard: A approve, E edit, R reject, J/K move.
- On decide: server action → `requireRole(operator)` → if still `pending` and not expired, update + audit → enqueue `approval.resume` → toast "Approved. Sending now." If someone decided it already (from Slack), show "Already approved by Priya in Slack".

## [UI-07] Inbox (WhatsApp) `/t/<slug>/inbox`

- Two-pane: conversation list (search, filters: Bot, Needs human, Mine, Closed) and the thread.
- Thread: messages with sender labels (Customer, Bot, <operator name>, Automation), delivery ticks, template messages marked.
- Composer: enabled only in human mode and inside the 24-hour window. Outside the window, show "Window closed. Send an approved template" with a template picker (variables form).
- Buttons: **Take over** (mode → human; the bot stops), **Hand back to bot**, **Close**, **Assign to…**. All audited.
- Right rail: contact card (name, phone, tags, lead status, score), AI summary of the conversation (generated on open if stale, fast tier), quick links to the lead.

## [UI-08] Leads `/t/<slug>/leads`

- Table: name, source, status, score, segment, first response time, next follow-up, assigned to, created. Filters and CSV export (operator+).
- Lead drawer: timeline (form submission, messages, emails, status changes, meeting), AI summary and answers, actions: change status, assign, add note, "Pause follow-ups", open WhatsApp conversation.
- The pipeline view (Kanban by status) is optional in v1.1.

## [UI-09] Domain pages

- **Outbound** `/outbound`: lists (name, count, status breakdown), upload CSV, ICP editor; prospects table with research summary, fit score, draft preview; "Review drafts" opens the bulk approval flow.
- **Meetings** `/meetings`: meetings table (title, date, source, action items count, status); detail shows summary, decisions, action items (with where each was created: Notion or Linear link), follow-up email draft and status; upload transcript or audio button.
- **Invoices** `/invoices`: tabs Payables and Receivables; table with counterparty, number, dates, total, status, next reminder; "Needs review" queue for low-confidence extractions with the PDF preview next to the fields; pause reminders per invoice; receivables aging summary (0–30, 31–60, 61–90, 90+).
- **Hiring** `/hiring`: jobs list → job detail with candidate table (score, recommendation, stage), candidate drawer (evaluation per must-have with evidence, CV link), actions: Shortlist, Reject, Invite to interview (opens the slot picker; sends WhatsApp or email).

## [UI-10] Company Brain `/t/<slug>/brain`

Sub-navigation tabs:
1. **Ask**: full-page chat with thread history on the left (the user's own threads), suggested questions ("What happened with our top customers this week?", "Which promises are overdue?", "Summarise yesterday in #sales"). Answers show numbered citations; clicking a citation opens the source (Slack permalink, Gmail thread, Doc, CRM record) in a new tab and a preview popover.
2. **Briefs**: the daily company brief and the user's personal brief (if enabled), plus weekly founder briefs. A calendar to go back in time.
3. **Pages**: an Obsidian-style browser. A left list grouped by type (Customers, Projects, People, Deals, Vendors, Topics) with search; the page view renders `summary_md` with `[[links]]` as clickable chips; a "Linked pages" list; a "Recent activity" timeline from linked items; "Last updated 3 h ago". Owners and admins can **edit** a page (the edit is kept and marked "edited by human"; the AI merges new facts below a `## Updates` heading instead of overwriting human edits).
4. **Promises**: table: who, what, for whom, due, status, source link. Filters (mine, overdue, by customer). Actions: Mark done, Dismiss (wrong), Snooze.
5. **Risks**: signal cards sorted by severity with explanation and evidence links. Actions: Acknowledge, Resolve, Dismiss (feedback stored for tuning).
6. **Sources**: connected sources with status, item counts, last sync, visibility (Company or Only me). Add source (admin+ for company; anyone for their own Gmail or Calendar). Pause, resume, remove (remove deletes that source's items and chunks).

Plan gating: `lite` shows Ask, Briefs and Sources (Slack, Gmail, Drive, Calendar). `full` adds Pages, Promises, Risks and all connectors. Locked tabs show a one-line explanation and "Talk to WeFlow".

## [UI-11] Connections `/t/<slug>/connections` (admin+)

Sections:
1. **AI provider (required)**: cards for Anthropic and OpenAI. "Add key" opens a dialog: paste key → server tests it (lists models) → stores in Vault → shows "Connected · added by Asha · last checked 2 min ago". Never show the key again; show only the last 4 characters. Preferred provider radio. Model tier mapping is shown read-only with an "Advanced" expander (owner can override per tier from the provider's model list).
2. **AI budget**: monthly cap in USD (with ₹ estimate), alert threshold %, hard stop toggle, month-to-date spend bar and top 5 tasks by cost. Editable if `spend_caps_editable` or by agency.
3. **Apps**: cards for Google Workspace, Slack, WhatsApp, HubSpot, Zoho CRM, Zoho Books, Notion, Linear, Jira, Razorpay, Stripe, Apollo, IndiaMART, GA4. Each card shows status, which automations use it, a "Set up" guide (step-by-step from [CN-03] to [CN-07]) and connect or replace or remove. Removing warns which automations will stop.
4. **Personal connections**: "Your Google account" (for your own Gmail and Calendar in Brain and for sending email as you).

## [UI-12] Team `/t/<slug>/team` (admin+)

- Members table (name, email, role, joined, last active). Change role (dropdown with the rules of [AU-02]), remove.
- Pending invites (resend, revoke). Invite dialog (email, role). Seat usage "7 of 15 seats".
- Slack mapping: list of Slack users seen and their mapped Console user (auto by email). Manual map dropdown.

## [UI-13] Billing `/t/<slug>/billing` (owner)

- Plan card: plan name, monthly fee, included items (from entitlements), term start, next invoice date.
- Invoices table from `billing_invoices`: number, period, amount, GST, total, status, PDF, "Pay" (opens `pay_url`, e.g. a Razorpay payment link). Bank transfer details block from tenant settings (managed by agency).
- "Request a change" button (opens WhatsApp to WeFlow with the tenant name pre-filled).

## [UI-14] Settings `/t/<slug>/settings`

Tabs:
1. **Company profile** (admin+): fields of `tenants.profile` ([DM-02]). Help text: "Your automations use this to write like your team."
2. **Notifications** (admin+): Slack channel pickers for updates, alerts, approvals and sales (populated from the Slack API), daily brief time, weekly founder brief day and time, email fallback for critical alerts.
3. **Approvals** (admin+): default expiry; per-automation "require approval for…" toggles live in each automation's settings.
4. **Privacy and data** (owner): retention values, consent record for Brain monitoring (who confirmed staff were informed, and when; [SC-03]), export data (ZIP of CSVs, built by a worker job, emailed link), request deletion (creates an agency task).
5. **Security**: sign out everywhere; list of active sessions if available.
6. **Audit log** (admin+).

## [UI-15] Ask panel (global)

- Opens from the top bar on every page as a right-side Sheet (desktop) or full screen (mobile). The same backend as Brain > Ask.
- Context chip: when opened from a page (a lead, an automation, a Brain page), the panel pre-fills a context chip ("About: Lead · Rahul Mehta"), passed to the agent as `context_ref`.
- Streaming answer, citations, a "Copy" button and a "Was this useful? 👍 👎" (stored in `ask_messages.feedback` for tuning).
- With `ask_scope = automations` (Automate plan), tools are limited to automation data and the empty state says so.

## [UI-16] Formatting and states checklist (apply on every page)

- [ ] Loading skeleton, empty state with next step, error state with retry
- [ ] Times in tenant time zone, relative with tooltip
- [ ] ₹ Indian grouping; USD shown as "$1.24" only for AI cost
- [ ] Role-gated buttons hidden (not just disabled) when not permitted; server still checks
- [ ] Mobile layout at 375 px
- [ ] Page `<title>`: "<Page> · <Tenant> · WeFlow"
