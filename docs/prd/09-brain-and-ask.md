# 09 · Company Brain and Ask

## [BR-01] What the Brain is

The Company Brain connects a client's communication tools so founders and the team can see and ask about everything happening in the company. It lives in the Console (Brain section, [UI-10]) and in Slack (Ask, digests, alerts).

Pipeline (all in the worker, per tenant):

```
sources ──sync──▶ brain_items ──chunk+embed──▶ brain_chunks ──▶ search (Ask)
                       │
                       └──nightly understand (AI, batched)──▶ entities · facts · promises · escalations
                                                                   │
                                              pages (AI) ◀─────────┘──▶ signals (rules) ──▶ digests (AI)
```

| Plan | Brain level | Sources | Features |
|---|---|---|---|
| Automate | `none` | none | Ask over automation data only |
| Operate | `lite` | Slack, Gmail, Google Drive, Google Calendar | Ask over everything, daily company brief, personal brief |
| AI-First | `full` | Lite + Notion, Linear, Jira, HubSpot, Zoho CRM, meeting transcripts | Lite + pages, promises, risks, timeline |

Lite tenants still run `brain.extract` (it gives item summaries for digests) but skip pages, promises and signals.

## [BR-02] Visibility rules

Every source, item, chunk, entity, promise, signal and brief has `visibility` = `company` or `personal` (plus `owner_user_id` for personal).

| Source | Default visibility | Who can connect it |
|---|---|---|
| Slack public channels | company | admin+ |
| Slack private channels | company, only if the bot is invited and an admin confirms | admin+ |
| Slack DMs and group DMs | never ingested in v1 | none |
| A person's own Gmail and Calendar | personal | that person |
| Shared mailboxes (sales@, support@) | company | admin+ |
| Google Drive folders | company (a person's own Drive: personal) | admin+ (own Drive: that person) |
| Notion, Linear, Jira, HubSpot, Zoho CRM | company | admin+ |
| Meeting transcripts (from `meeting_actions`) | company | automatic |

Rules (enforced in SQL `can_see_row()` and in `src/server/brain/visibility.ts`, tested in `tests/unit/rls.test.ts`):
1. A personal row is visible only to its owner, while they are a member. Tenant owners and agency staff cannot see other people's personal rows.
2. Things derived from items inherit the **most private** visibility of their inputs. Personal items never update company pages, promises or signals. They update only the owner's personal entities (same name, `visibility='personal'`, owner set, created on first need).
3. Company digests use only company rows. A personal digest uses company rows plus the reader's own personal rows.
4. **Ask in a shared Slack channel uses company rows only**, even if the asker has personal sources, because everyone in the channel reads the answer. Ask in the Console or in a DM with the bot also uses the asker's own personal rows.
5. Agency staff can open company Brain data only through view-as, which is audited ([AU-04]).
6. Before the first company source is connected, an owner confirms that staff have been told their work channels are indexed. The consent is recorded ([SC-03]).

## [BR-03] Sources and sync

`brain_sources` rows: `kind`, `name`, `connection_id`, `config` (channel ID, folder ID, mailbox, `backfill_days` default 90), `visibility`, `owner_user_id`, `sync_cursor` (JSON), `status`, `last_synced_at`, `last_error`.

Job `brain.sync` (every 15 minutes per active source, plus on events), idempotent, upserts by `(source_id, external_id)`:

| Source | New data | Backfill | Item shape |
|---|---|---|---|
| Slack | Events API `message` events into `slack.event`, then a debounced sync per channel | `conversations.history` and `conversations.replies` for `backfill_days` (needs the client-owned internal app for normal rate limits, [CN-04]) | A thread = one item (`kind='thread'`, `external_id='<channel>:<thread_ts>'`). Messages outside threads are grouped into windows: same channel, gaps under 30 minutes, at most 20 messages (`kind='message'`, `external_id='<channel>:<first_ts>'`) |
| Gmail | `users.history.list` from the stored `historyId` | `users.messages.list` with `newer_than:<days>d`, excluding `category:promotions` and `category:social` | One item per thread (`email_thread`). Re-synced when a new message arrives (new `content_hash`) |
| Google Drive | `changes.list` from the stored page token | Files in the selected folders modified in the backfill window | One item per Doc, Sheet (first 200 rows as text), PDF or DOCX. Text up to 20,000 characters |
| Google Calendar | `events.list` with `syncToken` | Events in the backfill window and the next 30 days | One item per event (title, time, attendees, description). Recurring instances are not expanded |
| Notion | Search API sorted by `last_edited_time` | Pages edited in the window | One item per page |
| Linear / Jira | Issues updated since the cursor | Issues updated in the window | One item per issue with its comments |
| HubSpot / Zoho CRM | Deals, notes and companies modified since the cursor | Same, in the window | One item per deal or note (`kind='deal'` or `'note'`) |
| Meeting transcripts | `meeting_actions` writes the item after extraction | n/a | One item per meeting (`kind='meeting'`) |

Normalization (`src/server/brain/ingest/*`, one module per source, each with fixtures in tests):
- `content`: clean text. Slack user IDs become names (`users.info`, cached), emojis become `:name:`, quoted email replies and signatures are removed (a simple rule set in `ingest/email-clean.ts`), HTML becomes text. Maximum 20,000 characters (cut with a marker).
- `content_hash = sha256(content)`. If the hash is unchanged, nothing downstream runs again.
- Skip automated senders and bots (Slack `bot_id`, `subtype` in the skip list, emails with `List-Unsubscribe` or a `noreply` sender).
- Deletions: a deleted Slack message or Drive file sets `deleted_at`, deletes its chunks and removes it from search immediately.
- Sync errors: 3 consecutive failures set `brain_sources.status='error'`, create a notification and stop the source until it is fixed.

## [BR-04] Chunking and embeddings

- Chunk text into 800–1,200 characters with 150 characters of overlap, splitting on message or paragraph boundaries first. Each chunk starts with a header line: `<source label> · <date> · <title or channel>`.
- `brain.embed` job: up to 64 chunks per batch, embedded with `@huggingface/transformers` `pipeline('feature-extraction', 'Xenova/multilingual-e5-small', { dtype: 'q8' })`, `pooling: 'mean'`, `normalize: true`. Chunks use the prefix `"passage: "` and queries use `"query: "`. Store as `extensions.vector(384)`.
- The model downloads once into the `HF_HOME` volume (`/models`). The worker loads it lazily and keeps it in memory (about 120 MB).
- Throughput check in task [T-035]: if it is under 10 chunks per second on the VPS, lower the batch size and run embedding only between 22:00 and 08:00 IST for backfills.
- `kb_chunks` (WhatsApp agent knowledge) uses the same model and chunker.
- All chunks use one model, named by the constant `EMBEDDING_MODEL` in `src/server/brain/embed.ts`. Changing it means re-embedding everything with a one-off job `brain.reembed`.

## [BR-05] Nightly understanding

Job `brain.understand`, nightly at 01:00 IST per tenant with Brain `lite` or `full`.

1. Select items with `understood_at is null or updated_at > understood_at`, not deleted, oldest first, at most `settings.brain.max_items_per_night` (default 3,000).
2. **Prefilter without AI**: skip items under 40 characters of text, only emojis or reactions, calendar events without a description, and messages from automation senders. Mark them `understood_at=now()` with `metadata.skipped='prefilter'`.
3. For each remaining item, find up to 30 candidate entities: trigram match on names and aliases against words in the item, plus the 10 most active entities, all limited to entities the item's visibility allows.
4. Run `brain.extract` ([PR-10]) through a batch (Anthropic) or synchronously (OpenAI).
5. Apply each result in one transaction:
   - `metadata.summary`, `metadata.sentiment`, `metadata.escalation` on the item.
   - Entities: match by `ref`, else by exact slug or alias, else create a new entity only if the same name appears in at least 2 items within 30 days or it is a customer or deal in a connected CRM. Otherwise keep the name in `metadata.pending_entities` (checked again on the next mention).
   - `brain_item_entities` rows. Facts go to `entity.facts.pending[]` (each with date and item ref) and set `needs_refresh=true`.
   - Promises: insert into `brain_promises` unless an open promise with the same owner and a description trigram similarity of 0.6 or more exists. Copy the item's visibility.
   - Promise closures: find open promises for the same entities with similarity ≥ 0.5 and set `status='done'`, `closed_by_item_id`, `closed_at`.
   - Escalation true → upsert a signal of type `escalation` ([BR-08]).
   - `understood_at = now()`.
6. Then enqueue `brain.pages` and, after it, `brain.signals`.

## [BR-06] Pages (entity knowledge pages)

- `brain.pages` takes entities with `needs_refresh=true` (at most 300 per night, most active first) and runs `brain.page_update` ([PR-11]) with the current `summary_md`, `facts.pending` and the names of linked entities.
- Save `summary_md`, set `page_updated_at`, move pending facts into `facts.history` (keep the last 200), set `needs_refresh=false`.
- Parse `[[Name]]` links from the page. Upsert `brain_entity_links` for names that resolve to entities of compatible visibility. Unresolved names stay as plain text.
- Human edits ([UI-10]): saving an edited page sets `facts.human_edited=true` and records the editor in the audit log. Later AI updates only append under `## Updates` ([PR-11]). "Reset to automatic" (admin+) clears the flag.
- Merge entities (admin+): choose a primary and a duplicate. The duplicate's aliases, item links, promises, signals and links move to the primary, the duplicate is deleted and the page is refreshed.
- Slugs are unique per tenant and visibility: `acme-corp`, `acme-corp-2`.

## [BR-07] Promises

- Statuses: `open` → `overdue` (nightly, when `due_date < today`) → `done` (a closure was detected, or a user marked it) or `dismissed` (a user said it is wrong; feedback kept for prompt tuning).
- The owner gets a Slack DM (if mapped in `slack_user_map`) at 10:00 their time on the due date, and again when it becomes overdue. Snooze moves `due_date` (+1, +3 or +7 days).
- Promises without a due date are listed as "No date", never marked overdue, and auto-dismissed after 30 days of no activity.
- Only `owner_side='us'` promises become reminders. Promises the other side made appear in pages and digests ("Acme said they'd send the PO by Friday").

## [BR-08] Signals (risks)

Job `brain.signals` (nightly after pages). Deterministic rules in SQL or code, with no AI calls. One open signal per `dedupe_key`; a new detection updates the existing signal.

| Type | Rule (defaults, editable per tenant in `settings.brain.signals`) | Severity |
|---|---|---|
| `customer_silent` | A customer entity with ≥ 3 items in the previous 30 days and no inbound item for 14 days | medium; high if it also has an open deal |
| `deal_stalled` | A deal entity (or CRM deal) with no activity for 10 days, or the CRM stage unchanged for 21 days | medium |
| `negative_sentiment` | ≥ 2 negative items about one customer within 7 days | medium; high with an escalation |
| `overdue_promise` | An `us` promise overdue by more than 2 days | low; high if the counterparty is a customer |
| `unanswered_email` | A company-mailbox thread whose last message is inbound and older than 2 working days (business hours from the profile) | medium |
| `escalation` | From `brain.extract` | high |

`dedupe_key` = `<type>:<entity_id or item_id>`. A signal auto-resolves when its rule stops matching for 2 nights in a row. User actions: Acknowledge, Resolve, Dismiss (with an optional reason, kept for tuning). New high-severity signals also post to the Slack alerts channel.

## [BR-09] Digests

| Brief | When | Where | Who sees it |
|---|---|---|---|
| Company daily (`company_daily`) | `settings.digest.company_daily_time` (default 08:30 tenant time), Monday to Saturday | Slack updates channel + Console Briefs | All members |
| Personal daily (`personal_daily`) | 08:30 in the user's time zone, if `settings.digest.personal_daily` and the user turned it on in their profile | Slack DM (if mapped) + Console | The user only |
| Founder weekly (`founder_weekly`) | The `founder_brief` automation ([AM-07]) | Slack + email + Console | Owners and admins |

Job `brain.digest`:
1. Gather the period's items (the last 24 h, or since the last brief on Mondays) with their `metadata.summary`, grouped by entity. Keep the top 80 by a score: escalations, then items linked to customers or deals, then the number of participants, then recency.
2. Add promises due or overdue, open signals by severity, and automation stats.
3. Run `brain.digest` ([PR-14]). Render Markdown and Slack Block Kit (refs become links to the source or the Brain page). Save to `briefs`. Post to Slack.
4. If there are fewer than 5 items and no promises or signals, post a one-line "Quiet day" instead of calling the AI.

## [BR-10] Ask

Entry points:
- Console: `POST /api/ask` (Server-Sent Events). Body `{ thread_id?: uuid, question: string (max 2,000), context_ref?: {kind, id, label} }`.
- Slack: app mention in a channel or a DM to the bot ([CH-02]).

Steps (`src/server/ask/run.ts`):
1. Auth: Console session, or Slack user → `slack_user_map` → membership. Unmapped Slack users get a "link your account" reply, unless `settings.slack.ask_open_to_unmapped` is true (then company rows only).
2. Rate limit: 30 questions per user per hour, 300 per tenant per day (configurable). Over the limit → a friendly message, no AI call.
3. Load or create `ask_threads` (Console: by `thread_id`; Slack: by channel + `thread_ts`). Load the summary and the last 6 messages ([AI-11]).
4. Choose tools by plan: `ask_scope='automations'` → `automation_stats`, `list_runs`, `lead_stats`, `find_leads`, `get_brief` (founder weekly only). `ask_scope='company'` → all tools below.
5. Visibility context: `{ userId, includePersonal }`, where `includePersonal` is false for shared Slack channels ([BR-02] rule 4).
6. `runAgent()` ([AI-09]) with `ask.answer` ([PR-12]). The Console streams events `status` (tool in use), `delta` (answer text), `sources`, `done` (`message_id`, cost) and `error`.
7. Save the user and assistant messages (`citations`, `tools_used`, `cost_usd`). After 10 messages, enqueue `ask.summarize` ([PR-13]).

Tools (`src/server/ask/tools.ts`). Every input schema is strict JSON Schema: all fields required, optional values nullable. Every result is compact text, and every source gets a ref `S<n>` that is unique within the turn and maps to `{item_id, url, title, kind, occurred_at}`.

| Tool | Input | Returns |
|---|---|---|
| `search_company` | `query`, `since` (date or null), `until` (date or null), `source_kinds` (array or null), `limit` (1–10) | Embeds the query, calls `brain_search()` with visibility, groups chunks by item, returns up to `limit` hits: `[S1] Slack #sales · 12 Dec · Asha: "…snippet (≤600 chars)…"` |
| `get_item` | `ref` (an `S#` from this turn, or an item ID) | The item's text (≤ 4,000 chars) with title, date, participants and link |
| `get_entity_page` | `name` | Fuzzy match among visible entities. One match: the page Markdown (≤ 6,000 chars), linked page names, the last 5 timeline items as `S#` refs. Several matches: a list to choose from |
| `list_promises` | `status` (open, overdue, done, all), `owner` ("me", a name, or null), `entity_name` (or null), `due_before` (or null), `limit` | Promise lines with owner, due date, status and an `S#` ref to the source |
| `list_risks` | `status` (open, all), `min_severity` (low, medium, high), `entity_name` (or null), `limit` | Signal lines with severity, explanation and evidence refs |
| `automation_stats` | `automation_key` (or null for all), `from`, `to` | Runs, succeeded, failed, minutes saved and the standard metrics per automation |
| `list_runs` | `automation_key` (or null), `status` (failed, succeeded, all), `limit` | Recent runs: time, status, summary, error code |
| `lead_stats` | `from`, `to`, `group_by` (source, status, segment, day) | Counts table, first-response median |
| `find_leads` | `query` (or null), `status` (or null), `segment` (or null), `from` (or null), `to` (or null), `limit` | Lead lines (name, company, status, score, created). No phone numbers or emails |
| `get_brief` | `kind` (company_daily, personal_daily, founder_weekly), `date` (or null for the latest) | The brief's Markdown, if the user may see it |

Tool rules: each tool runs with the server's service role but filters by `tenantId` and visibility explicitly (`brain_search()` takes `p_user`), and has a unit test proving another user's personal rows never appear. Results are truncated to 2,500 tokens (about 10,000 characters) with `[more results not shown]`. All tool output is wrapped in `<untrusted_input source="tool:<name>">` before it reaches the model.

## [BR-11] Privacy in code (summary for reviewers)

- All Brain reads go through `src/server/brain/visibility.ts` helpers or the SQL functions. No ad-hoc queries on `brain_*` tables outside `src/server/brain/` and `src/server/ask/`.
- `security-reviewer` checks every change in these folders against [BR-02].
- Deleting a member: their personal sources, items, chunks, entities, promises, signals, briefs and Ask threads are deleted in a job (`member.offboard`).
- Export (owner): company Brain data only. A person can export their own personal data from their profile.

## [BR-12] Retention

- Raw item text is kept for `settings.retention.brain_raw_days` (default 180). After that, the nightly `retention.cleanup` replaces `content` with `metadata.summary`, deletes the item's chunks, and keeps entities, facts, promises and signals.
- Removing a source deletes its items and chunks right away (a job) and refreshes affected pages the next night.
- Ask threads are kept 180 days.

## [BR-13] Cost guide (client's own AI key)

Rough monthly AI cost per client at default settings (USD, Anthropic, December 2026 prices):

| Work | Volume | Cost |
|---|---|---|
| `brain.extract` (Haiku 5.5, batch) | 10,000 items | about $2–4 |
| `brain.page_update` (Haiku 5.5, batch) | 1,500 page refreshes | about $1–2 |
| Daily digests (Sonnet 5.5) | 30 company + 150 personal | about $3–6 |
| Ask (Sonnet 5.5, with caching) | 300 questions | about $10–20 |
| Embeddings | everything | $0 (local) |

Show this table to clients in the onboarding call. The Console's AI budget card ([UI-11]) shows real spend.
