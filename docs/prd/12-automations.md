# 12 · The automations

Every automation is built the same way ([AM-00]). Steps marked **AI** call `/api/runtime/ai/<task>`; steps marked **A** call `/api/runtime/actions/<name>` ([RT-07]); everything else is plain n8n nodes.

## [AM-00] Anatomy of an automation

Files per automation:

```
src/automations/<key>/definition.ts   # defineAutomation(): settings schema, hooks, metrics, minutes saved
src/automations/<key>/actions.ts      # domain actions (defineAction) used only by this automation
src/automations/<key>/README.md       # client-facing description (shown on the Overview tab)
n8n/templates/<key>/<role>.json       # one exported n8n workflow per role
n8n/templates/<key>/test-payloads/*.json
tests/unit/automations/<key>.test.ts  # actions, settings, metrics
```

```ts
export default defineAutomation({
  key: 'lead_responder',
  name: 'Instant lead reply',
  version: 1,                                   // bump when templates or settings change
  category: 'revenue',                          // revenue | operations | founder
  requiredConnections: [['whatsapp', 'google_account']],  // inner array = any one of
  optionalConnections: ['hubspot', 'zoho_crm', 'slack_app'],
  aiTasks: ['lead.triage_and_draft'],
  roles: ['main', 'followups'],                 // n8n workflows
  hooks: { lead: LeadHookBody },                // public ingress body schemas ([RT-09])
  settings: LeadResponderSettings,              // zod, every field has a default
  metrics: ['leads_handled', 'messages_sent', 'emails_sent', 'meetings_booked'],
  minutesSaved: { leads_handled: 6 },
  planMin: 'automate',                          // lowest package that includes it
});
```

- `pnpm templates:sync` upserts `automation_templates` from every definition (settings JSON Schema from `z.toJSONSchema()`, defaults, roles, connections, AI tasks).
- Settings forms ([UI-05]) are generated from the JSON Schema by `src/components/console/settings-form.tsx`. Supported field types: text, textarea, number, boolean, select (enum), tags (string array), time (`HH:mm`), URL, email, and a `connection` picker. UI hints come from zod `.meta({ title, description, ui })`.
- Settings every automation has (merged in by `defineAutomation`): `send_window` ([RT-06]), `ai_max_usd_per_run` (0.50), `notify_on_failure` (true), `extra_instructions` (textarea, passed to AI tasks), `test_recipients` (allowlist used by "Run test").
- The `planMin` gate and the plan's `max_automations` are checked when an instance is created ([PK-02]).

## [AM-01] `lead_responder` (Instant lead reply)

**Promise to the client:** every lead gets a personal reply on WhatsApp and email within 60 seconds, day or night, is scored and summarised for sales, and is followed up until they answer.

**Triggers:** hook `lead` (website forms, Zapier or Make, the Console's "Add lead" and CSV import), hook `meta_leadgen` (Meta Lead Ads webhook, [CN-07]), and role `pull_indiamart` (every 10 minutes, if IndiaMART is connected).

**Connections:** WhatsApp or a company Google account with Gmail send (at least one). Optional: HubSpot or Zoho CRM, Slack, Google Calendar.

**Hook body** (`LeadHookBody`, zod): `name` (required), `phone` or `email` (at least one), `company`, `message`, `source` (default `website_form`), `whatsapp_consent` (boolean), `answers` (object of strings), `submission_id` (optional, used for idempotency), `website_url` (honeypot), `t` (page-load time).

**Settings** (defaults in brackets): `channels.whatsapp` [true], `channels.email` [true], `whatsapp_template` ["lead_welcome"], `template_language` ["en"], `fallback_line` ["Our team will get back to you shortly."], `email_sender` (connection picker), `require_approval_first_message` [false], `qualifying_questions` [["What are you looking for?","When do you need it?"]], `booking_enabled` [true], `hot_lead_alert` [true], `assign_round_robin` (members) [[]], `followups.enabled` [true], `followups.after_hours` [[24, 72]], `followups.email_texts` [two short default texts with `{first_name}`], `consent_assumed_for_forms` [false].

**Role `main`** (Webhook, respond immediately):

1. Webhook `lead` → **WF · Start run** (`external_ref` = `submission_id` or `sha256(lower(email)|phone|minute)`).
2. IF not enabled or duplicate → end.
3. **A** `leads.upsert` → `{lead_id, contact_id, is_new, previous[]}`. If not new and the last lead from this contact is under 24 h old → finish `skipped` ("duplicate lead").
4. **AI** `lead.triage_and_draft` ([PR-01]) with `channels` computed from the connections and the contact (WhatsApp needs a phone and opt-in: `whatsapp_consent` true or `consent_assumed_for_forms`). On error (402, 422, 503) → fallback branch: use `fallback_line`, no email, lead summary "AI unavailable".
5. **A** `leads.update` → score, segment, summary, status (`new`, or `spam` when `is_lead` is false), `next_followup_at` = now + first follow-up delay, `assigned_to` (round robin).
6. IF `is_lead` is false → finish (`leads_handled: 1`).
7. IF `require_approval_first_message` or `flags` not empty → **A** approvals (kind `message`, payload with both drafts, editable `whatsapp_line`, `email_subject`, `email_body`) → Wait → Switch (approved, rejected or expired).
8. IF WhatsApp → **A** `whatsapp.send_template` (`lead_welcome`; variables: first name or "there", company name, `whatsapp_line` or `fallback_line`, booking link or website).
9. IF email → **A** `email.send` (from `email_sender`; saves the Gmail `thread_id` on the lead).
10. **A** `crm.upsert_contact` (no-op without a CRM). IF hot and `hot_lead_alert` → **A** `slack.post` to `sales`: "🔥 Hot lead: Rahul (Acme) · score 82 · <summary> · <Console link>".
11. **A** `leads.update` → `first_response_at`, status `contacted`.
12. **WF · Finish run** → `{leads_handled: 1, messages_sent: n, emails_sent: m}`, summary "Replied to Rahul (Acme) in 38 s".

**Role `followups`** (Schedule, every 15 minutes):
1. Start run (`external_ref` = `followups:<yyyyMMddHHmm>`). IF `send_window.open` is false → finish `skipped`.
2. **A** `leads.due_followups` (limit 50): leads with `next_followup_at <= now`, status `new` or `contacted`, no inbound message since the last follow-up, contact not opted out.
3. Loop: for each lead, **A** `gmail.thread_has_reply` (if an email was sent) → if replied, **A** `leads.update` status `engaged` and skip. Else send step `followup_step + 1`: WhatsApp template `lead_followup_<n>` (if opted in) and/or the email text (`email.send` in the same thread). Then `leads.update` (`followup_step + 1`, next time or null; after the last step, status `unresponsive`).
4. Finish → `{messages_sent, emails_sent}`.

**Inbound replies:** the WhatsApp webhook ([CH-04]) marks the contact's open lead `engaged` and clears `next_followup_at`. The conversation then goes to `whatsapp_agent` if it is on, otherwise to a human (notification to `sales`).

**Domain actions:** `leads.upsert`, `leads.update`, `leads.due_followups`, `leads.pull_indiamart`, `leads.from_meta_leadgen` (fetches the lead by `leadgen_id`), `gmail.thread_has_reply`.

**Acceptance tests:**
- A form post with name, phone and message → template sent (simulated in demo mode), email sent, lead scored, Slack post if hot, all within 60 s at p95.
- The same form posted twice within a minute → one run, one lead.
- An SEO-agency pitch → no messages, lead status `spam`.
- No AI key → the fallback template is still sent and the run succeeds with a warning event.
- An opted-out contact → no messages (`409 recipient_opted_out` handled, run `skipped`).
- No reply → follow-up 1 at the next send window after 24 h. A WhatsApp reply → follow-ups stop.

## [AM-02] `outbound_research` (Outbound research engine)

**Promise:** upload a list of target companies and get researched, personal first emails for each, sent from your own mailbox at a safe pace, with follow-ups that stop when someone replies.

**Triggers:** the Console (create a list, upload a CSV with `company_name, domain, contact_name, contact_email, contact_title`, then Start). Roles: `research` (every 10 minutes), `send` (every 10 minutes), `followups` (daily 10:30).

**Connections:** a Google account with Gmail send and read (company or the sender's personal account). Optional: Apollo.

**List settings** (`prospect_lists.settings`): `sender` (connection), `sender_name`, `sender_title`, `offer_line`, `cta` (reply, call or link), `min_fit_score` [50], `daily_limit` [50], `ramp_week1` [15], `approve_all` [true; when false, only the first 20 need approval], `followup_days` [[3, 7]], `pages` [["/", "/about", "/pricing"]].

**Role `research`:**
1. Start run. **A** `prospects.next_batch` (10 prospects with status `new` in `running` lists → `researching`).
2. Loop: **A** `web.fetch_page` for each path in `pages` on the prospect's domain (3,000–6,000 characters each; skip failures) → **AI** `research.company` ([PR-04]) → **A** `prospects.save_research` (`fit_score`, research JSON, status `researched`, or `skipped` if disqualified or below `min_fit_score`).
3. For researched prospects: **AI** `outreach.draft` step 1 ([PR-05]) → **A** `prospects.save_draft` (status `drafted`).
4. **A** approvals (kind `outreach_batch`, one approval holding up to 10 drafts, each editable) unless the list no longer needs approval.
5. Finish → `{companies_researched, drafts_created}`.

**Role `send`** (only when `send_window.open`):
1. **A** `prospects.due_sends`: approved drafts, respecting the daily limit per sender (with the week-1 ramp), at most 5 per run.
2. Loop: **A** `email.send` (checks `suppression_list`; adds the opt-out line and postal address; saves `gmail_thread_id`) → **A** `prospects.mark` (`sent`, `sequence_step=1`, `next_send_at` = now + first follow-up delay). Wait a random 60–180 seconds between sends (Wait node with an expression).
3. Finish → `{emails_sent}`.

**Role `followups`:**
1. **A** `prospects.due_followups` (step 2 or 3 is due).
2. Loop: **A** `gmail.thread_has_reply` → replied: `prospects.mark` (`replied`) and **A** `slack.post` to `sales` ("Reply from Rahul at Acme"). Bounce detected (`gmail.search` for a delivery failure mentioning the address) → `bounced` + suppression. Otherwise **AI** `outreach.draft` (step 2 or 3, with the previous emails) → send in the same thread → mark.
3. Finish.

**Rules:** B2B only (work emails). Never scrape LinkedIn or personal sites: only the company's own website. "stop", "unsubscribe" or "remove me" replies add the address to `suppression_list` and mark `opted_out`. All emails come from the client's real mailbox; no bulk email services.

**Domain actions:** `prospects.next_batch`, `prospects.save_research`, `prospects.save_draft`, `prospects.due_sends`, `prospects.due_followups`, `prospects.mark`, `prospects.import_csv` (Console), `web.fetch_page`.

**Metrics:** `companies_researched` (12 min each), `drafts_created`, `emails_sent` (3 min each).

**Acceptance tests:** a 20-row CSV → research and drafts for fitting companies, disqualified ones skipped with a reason; approved drafts sent at most 5 per 10 minutes with the opt-out footer; a reply stops follow-ups and posts to Slack; a suppressed address is never emailed.

## [AM-03] `whatsapp_agent` (WhatsApp agent trained on the business)

**Promise:** customers get correct answers on WhatsApp in seconds, any time, from the client's own website, documents and FAQs. Leads are captured, and a person takes over smoothly when needed.

**Trigger:** inbound WhatsApp message in `bot` mode. The web webhook enqueues `wa.forward` with a pg-boss singleton key per conversation and a 4-second delay, so a burst of messages is answered once. The job posts `{conversation_id, last_message_id}` to the n8n hook `wa_inbound`.

**Connections:** WhatsApp. Optional: Slack, Google Calendar (booking link only).

**Settings:** `bot_name` ["Assistant"], `greeting` (first message to a new contact; fixed text, no AI) ["Hi! I'm the assistant at {company}. Ask me anything, or choose an option."], `menu_buttons` [["Our services","Book a call","Talk to a person"]], `handoff_topics` [["refund","complaint","cancellation"]], `collect_lead_fields` [["name","city","requirement"]], `can_book` [true], `max_bot_turns` [12], `after_hours_handoff` [true].

**Knowledge tab** (extra tab on this automation's page, admin+): add a website (crawled by `kb.crawl`: sitemap first, same domain, at most 50 pages, robots.txt respected, 1 request per second, weekly refresh), upload PDF or DOCX files, edit FAQs. Shows chunk counts and last crawl. A "Test the bot" chat box calls `wa.reply` with a fake conversation (no WhatsApp message sent).

**Role `main`** (Webhook `wa_inbound`, respond immediately):
1. Start run (`external_ref` = `wa:<last_message_id>`).
2. **A** `whatsapp.conversation_context` → `{mode, window_open, contact, lead, summary, messages (last 12), last_customer_text, bot_turns_today, is_first_contact}`. IF mode is not `bot` or the window is closed → finish `skipped`.
3. IF first contact → **A** `whatsapp.send_interactive` (greeting + menu buttons) → finish.
4. IF the last message is a menu button: "Talk to a person" → handoff branch. "Book a call" → send the booking link (`whatsapp.send_text`) → finish. Other buttons → continue as text.
5. IF `bot_turns_today >= max_bot_turns` → handoff branch (reason `going_in_circles`).
6. **A** `kb.search` (query: the last 1–2 customer messages; top 4 chunks + top 5 FAQs).
7. **AI** `wa.reply` ([PR-02]). On any error → handoff branch with the safe text.
8. Switch on `action`:
   - `reply` → **A** `whatsapp.send_interactive` (if buttons) or `whatsapp.send_text`. IF `lead_fields` not empty → **A** `leads.capture_fields` (creates or updates a `whatsapp` lead).
   - `handoff` → send the message → **A** `whatsapp.set_mode` (`human`, reason) → **A** `slack.post` to `sales` (`sales_ready`) or `alerts` (complaints) with a link to the Inbox.
   - `end` → nothing.
9. **A** `whatsapp.refresh_summary` (enqueues [PR-03] when due).
10. Finish → `{conversations: 1 if first bot reply today, auto_resolved: 1 if reply, handoffs: 1 if handoff, messages_sent}`.

**Domain actions:** `whatsapp.conversation_context`, `whatsapp.set_mode`, `whatsapp.refresh_summary`, `kb.search`, `leads.capture_fields`.

**Metrics:** `conversations`, `auto_resolved` (4 min each), `handoffs`, `messages_sent`.

**Acceptance tests:** 3 quick messages → one reply; FAQ answered with the exact price from the knowledge; unknown question → handoff and Slack post; "Talk to a person" button → human mode, bot silent afterwards; "Hand back to bot" in the Inbox → bot replies again; a reply asking for a card number is blocked by the post-check; window closed → no free text sent.

## [AM-04] `meeting_actions` (Meeting to action)

**Promise:** minutes after a call ends, you have a summary, decisions, action items in your task tool, a CRM note, and a follow-up email waiting in your Gmail drafts.

**Timing, stated honestly:** Google Meet saves the transcript to the organizer's Drive shortly after the meeting ends, and this automation checks every 10 minutes. So recaps arrive within minutes after the call, not during it. Live meeting bots (joining calls to record) are v2.

**Triggers:** role `drive_watch` (every 10 minutes: for each connected Google account with the transcripts folder enabled, **A** `drive.list_new_files` in the Meet folder since the cursor), hook `upload` (Console: paste text, upload a TXT, DOCX or PDF transcript, or audio when an OpenAI key exists), hook `transcript` (JSON from other recorders such as Fireflies, tl;dv or Zoom: `{title, occurred_at, attendees[], transcript}`).

**Connections:** a Google account with Drive read (for Meet), or uploads only. Optional: Notion, Linear or Google Sheets (tasks); HubSpot or Zoho CRM (notes); Gmail compose (drafts).

**Settings:** `process_internal` [false], `followup_mode` ["draft"; or "approval", "off"], `tasks_target` ["none"; or "notion", "linear", "sheet"], `tasks_target_id` (database, team or sheet), `min_transcript_chars` [1500], `crm_notes` [true], `notify` ["organizer_dm"; or "updates_channel"].

**Role `main`** (hooks `upload` and `transcript`; `drive_watch` calls it through Execute Workflow per new file):
1. Start run (`external_ref` = `meet:<drive file id>` or `upload:<sha256>`).
2. **A** `meetings.upsert` (gets text with `drive.get_text` or `files.extract_text`, or transcribes audio, then saves the transcript to Storage; status `processing`). Below `min_transcript_chars` → `skipped`.
3. IF every attendee is internal and `process_internal` is false → finish `skipped`.
4. Over 60,000 characters → Code node splits on speaker turns into 2–4 parts → loop **AI** `meeting.extract_part` → **AI** `meeting.extract` with `part_notes`. Else **AI** `meeting.extract` ([PR-06]).
5. **A** `meetings.save_extraction` (status `done`).
6. For each action item with `owner_side = us`: **A** `tasks.create` (target from settings; assignee by email; due date; link back to the meeting page).
7. IF `crm_notes` and an external company → **A** `crm.add_note` (`crm_note` + the stage hint as text; never change deal stages automatically).
8. Follow-up: `draft` → **A** `email.create_draft` in the organizer's Gmail. `approval` → approval (kind `email`) → **A** `email.send`. Never sent without one of the two.
9. **A** `slack.post` (organizer DM if mapped, else updates): "Recap ready for 'Acme demo': 4 action items, follow-up draft in your Gmail."
10. IF the plan has Brain → **A** `brain.add_item` (`kind='meeting'`, company visibility).
11. Finish → `{meetings_processed: 1, action_items_created: n, drafts_created: 0 or 1}` (20 minutes saved per meeting).

**Domain actions:** `meetings.upsert`, `meetings.save_extraction`, `files.transcribe` (OpenAI only), `brain.add_item`.

**Acceptance tests:** a sample Meet transcript Doc in the watched folder → recap, tasks and Gmail draft within one polling cycle; an internal-only meeting is skipped; a 90,000-character transcript uses parts; an upload without an OpenAI key hides audio; tasks are created only for `us` items.

## [AM-05] `invoice_chaser` (Invoice and payment chaser)

**Promise:** bills you receive are read and tracked automatically, and customers who owe you get polite, timely reminders with a payment link, until they pay.

**Payables (bills in), role `payables_watch`** (every 30 minutes):
1. **A** `gmail.search` (query from settings, default `has:attachment filename:pdf (invoice OR bill OR "tax invoice") newer_than:2d -in:sent`) → new message IDs.
2. Loop: **A** `gmail.get_attachment` → **A** `files.extract_text` → **AI** `invoice.extract` ([PR-07]) → **A** `invoices.upsert` (`direction='payable'`; `needs_review` if confidence < 0.8 or issues).
3. Needs review → **A** `slack.post` to `alerts` ("Check this bill: <link>").
4. Weekly (Mondays, role `payables_digest`): **A** `slack.post` of payables due this week and overdue. **WeFlow never pays anything.**

**Receivables (invoices out):** sources are Zoho Books (`zoho_books.sync_invoices`, daily), a Google Sheet register (`sheets.read_rows`; columns `invoice_number, customer, email, phone, amount, invoice_date, due_date, status`), and Console upload or manual entry (PDF → extract with `direction` forced to `receivable`).

**Role `reminders`** (hourly, only inside `send_window`; default window 10:00–19:00 Monday to Saturday for this automation):
1. **A** `invoices.due_reminders` (open, receivable, `reminders_paused` false, `next_reminder_at <= now`, contact not opted out) limit 30.
2. Loop: IF there's no payment link yet and Razorpay or Stripe is connected → **A** `payments.create_link` (amount due, invoice number in the description, `reference_id` = invoice ID). Then send by step (settings `steps`, default: −3 days email; due day WhatsApp `payment_reminder_due` + email; +3 WhatsApp `payment_reminder_overdue`; +7 email; +15 notify the owner to call and stop).
3. IF this is the first reminder ever to this customer and `approve_first_reminder_per_customer` [true] → approval (kind `payment_reminder`).
4. **A** `invoices.mark_reminded` (step + 1, next date).
5. Finish → `{reminders_sent}`.

**Payment received:** the Razorpay `payment_link.paid` (or Stripe `checkout.session.completed`) webhook comes in through hook `payment` → **A** `invoices.mark_paid` (amount, stops reminders) → **A** `slack.post` "💰 Acme paid ₹1,20,000 (INV-0042)" → metric `amount_collected_inr`.

**Customer replies** (WhatsApp in the window, or an email reply in the thread; role `replies`): **AI** `invoice.reply_classify` ([PR-16]) → pause reminders as the task says, notify finance, and send the suggested reply only when `auto_reply_payment_replies` is on.

**Compliance:** reminders are for the client's own invoices for goods or services delivered (a utility message). Don't use this automation for loans, third-party debt collection or recovery: WhatsApp's commerce policy prohibits those uses, and India's recovery rules are strict. Tone stays polite: no threats, no penalty talk unless the invoice terms state them.

**Domain actions:** `invoices.upsert`, `invoices.due_reminders`, `invoices.mark_reminded`, `invoices.mark_paid`, `payments.create_link`, `zoho_books.sync_invoices`.

**Metrics:** `invoices_extracted` (5 min each), `reminders_sent` (3 min each), `amount_collected_inr`.

**Acceptance tests:** a forwarded PDF bill is extracted (GSTIN, totals) and lands in Payables; an unreadable scan goes to Needs review; a receivable due in 3 days gets the email step; paying the Razorpay test link marks it paid and stops reminders; a "paid yesterday" reply pauses reminders and notifies finance.

## [AM-06] `hiring_screener` (Hiring screener)

**Promise:** every CV for an open role is read and scored against your must-haves within minutes, with evidence, so you only talk to the right people. You decide; it does the admin.

**Triggers:** role `inbox_watch` (every 15 minutes: `gmail.search` on the careers mailbox or label from settings, attachments PDF or DOCX), role `drive_watch` (a Drive folder per job), Console upload (bulk CVs for a job).

**Connections:** a Google account (Gmail or Drive), or uploads only. Optional: Google Calendar (interview slots), WhatsApp.

**Settings:** `careers_query` (Gmail search, default `to:careers@<domain> has:attachment newer_than:1d`), `job_routing` (match job by subject keywords or folder), `auto_invite_shortlisted` [false], `interview_booking_link` (or the profile booking link), `rejection_email_text` (default polite text, no AI), `daily_summary` [true].

**Role `main`** (per CV):
1. Start run (`external_ref` = `cv:<sha256 of file>`).
2. **A** `candidates.upsert` (dedupe by `cv_hash` per job; saves the file to Storage; pulls email and phone with regex into the candidate row and removes them from the text sent to AI).
3. **AI** `hiring.screen` ([PR-08]) → **A** `candidates.save_evaluation` (score, recommendation, evaluation, stage `screened`).
4. IF shortlist and `auto_invite_shortlisted` → approval (kind `shortlist`) → **A** `email.send` with the interview invite (booking link). The stage becomes `interview_scheduled` when a calendar event with the candidate's email appears (role `daily_summary` runs **A** `calendar.match_bookings` on the interviewers' calendars first).
5. Finish → `{cvs_screened: 1, shortlisted: 0 or 1}` (8 minutes saved per CV).

**Role `daily_summary`** (18:00): **A** `slack.post` to `updates` or a hiring channel: "Sales Manager: 12 new CVs today · 3 shortlist · 5 maybe · 4 reject → review".

**Rejections:** never automatic. The Console's Hiring page has "Send rejection" (single or bulk), which creates one approval and then sends the fixed `rejection_email_text`.

**Data protection:** candidate rows and CV files are deleted after `delete_after` (180 days) by `retention.cleanup`. Candidates can be deleted on request from the Console.

**Domain actions:** `candidates.upsert`, `candidates.save_evaluation`, `candidates.set_stage`, `calendar.match_bookings`.

**Acceptance tests:** 5 CVs (2 fitting, 2 not, 1 not a CV) → correct recommendations with evidence; the same CV twice → one candidate; a CV with a photo and personal details → the evaluation never mentions them; a bulk rejection needs approval.

## [AM-07] `founder_brief` (Founder's Monday brief)

**Promise:** every Monday at 9 am, one message tells you what changed last week across money, customers, sales, hiring and operations, and what needs your attention.

**Trigger:** role `weekly` (Schedule every 15 minutes, continue only if now matches `settings.digest.founder_weekly` day and time in the tenant's time zone and no brief exists for this period), plus "Send now" in the Console (hook `manual`).

**Connections:** none required (it always has WeFlow's own data). Optional: Razorpay, Stripe, Zoho Books, HubSpot, Zoho CRM, GA4, a KPI Google Sheet (`date, key, value` rows for numbers the founder types in).

**Settings:** `recipients` [owners], `channels` [["slack_dm","email"]], `focus_areas` [[]], `length` ["standard"], `kpi_sources` (toggles per connected source), `kpi_sheet_id`.

**Role `weekly`:**
1. Start run (`external_ref` = `brief:<period_start>`).
2. **A** `kpi.collect` (last week and the week before, from each enabled source; saves `kpi_snapshots`; returns pre-formatted values and changes, [PR-09]).
3. **A** `automation.weekly_stats` (runs, failures, hours saved per automation, leads by source and status).
4. IF Brain lite or full → **A** `brain.highlights` (top signals, overdue promises, wins, as one-line items with refs).
5. **AI** `brief.write` ([PR-09]) → **A** `briefs.save` (Markdown) → **A** `slack.post` (DM each recipient, Block Kit) → **A** `email.send_system` (Resend, to recipients).
6. Finish → `{briefs_sent: 1}` (45 minutes saved).

**Domain actions:** `kpi.collect`, `automation.weekly_stats`, `brain.highlights`, `briefs.save`, `email.send_system`.

**Acceptance tests:** with no connected sources it still sends a brief from WeFlow data; with Razorpay test data the money section shows the week's collections and the change; it never sends twice for the same week; the AI never invents a number not in the metrics (eval case).

## [AM-08] Company Brain

Not an n8n workflow. It's a platform feature turned on by the plan (`brain` = lite or full). Everything is in `09-brain-and-ask.md` ([BR-01] to [BR-13]). Onboarding checklist: connect Slack and choose channels, connect the company Google account (shared mailboxes, Drive folders), record the staff-notice consent ([SC-03]), invite people to connect their own Gmail and Calendar (optional, personal), run the first backfill (90 days), and check the first daily brief together.

## [AM-09] Custom automations (AI-First package, one per quarter)

1. Discovery call → write a one-page spec using the [AM-00] anatomy (trigger, steps, actions, AI tasks, approvals, settings, metrics, tests). Get the client's sign-off.
2. Build it as `template_key='custom'`: definition in `src/automations/custom/<tenant-slug>-<name>/`, workflows in `n8n/templates/custom/<tenant-slug>-<name>/`, deployed with the same deploy service ([RT-04]). The instance's `n8n.template_path` points to its folder.
3. Same rules as every automation: n8n holds no client credentials, side effects go through actions, AI through registered tasks (new tasks are added to [PR-*] with evals), and runs are logged.
4. If two or more clients need the same custom automation, promote it to a normal template.
