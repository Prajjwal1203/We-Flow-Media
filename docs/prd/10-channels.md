# 10 · Channels: Slack, WhatsApp, notifications, email

## [CH-01] Slack app (one per client, owned by the client)

Each client creates **their own Slack app** in their workspace from our manifest. Why: an internal (single-workspace) app keeps Slack's normal API rate limits, while apps distributed outside the Slack Marketplace are limited to about 1 request per minute on `conversations.history` and `conversations.replies`. It also keeps the client in control of their data (Slack's API terms require the workspace's authorization and forbid using Slack data to train AI models: we never do).

**Manifest** (`slack/app-manifest.yaml`; the Console fills in `<tenantId>` and the domain and shows a "Copy manifest" button):

```yaml
display_information:
  name: WeFlow
  description: Automation updates, approvals and answers about your company
  background_color: "#0B0D12"
features:
  app_home:
    home_tab_enabled: false
    messages_tab_enabled: true
    messages_tab_read_only_enabled: false
  bot_user:
    display_name: WeFlow
    always_online: true
  slash_commands:
    - command: /weflow
      url: https://app.<domain>/api/slack/<tenantId>/commands
      description: Ask a question, see approvals or automation status
      usage_hint: "ask <question> | approvals | status | help"
      should_escape: false
oauth_config:
  scopes:
    bot:
      - app_mentions:read
      - channels:history
      - channels:join
      - channels:read
      - chat:write
      - commands
      - groups:history
      - groups:read
      - im:history
      - im:read
      - im:write
      - team:read
      - users:read
      - users:read.email
settings:
  event_subscriptions:
    request_url: https://app.<domain>/api/slack/<tenantId>/events
    bot_events:
      - app_mention
      - member_joined_channel
      - message.channels
      - message.groups
      - message.im
  interactivity:
    is_enabled: true
    request_url: https://app.<domain>/api/slack/<tenantId>/interactivity
  org_deploy_enabled: false
  socket_mode_enabled: false
  token_rotation_enabled: false
```

Check the manifest against Slack's current manifest reference in task [T-027]; Slack validates it on create.

**Connect flow** (Console > Connections > Slack, admin+; guide text in [CN-04]):
1. Copy the manifest → api.slack.com/apps → "Create New App" → "From a manifest" → pick the workspace → create → "Install to Workspace".
2. Paste the **Bot User OAuth Token** (`xoxb-…`) and the **Signing Secret** into the Console.
3. Server: `auth.test` (gets `team_id`, `bot_user_id`) and `team.info`. Save the secrets JSON `{bot_token, signing_secret}` in Vault, `account_ref=team_id`, `config={team_name, bot_user_id, app_id}`.
4. Choose channels for `updates`, `alerts`, `approvals`, `sales` (from `conversations.list`, public and private). For public channels the bot joins with `conversations.join`. For private ones the Console shows "Type /invite @WeFlow in the channel".
5. Map users: `users.list` → match emails to members → `slack_user_map`. Re-run daily and on `member_joined_channel`.

Library: `@slack/web-api` (`WebClient`) only. No Bolt.

## [CH-02] Slack events, Ask and approvals

**Request verification** (`src/server/connectors/slack/verify.ts`) on every Slack request:
- Read the **raw body** (route handler `await req.text()`, before parsing).
- Reject if `X-Slack-Request-Timestamp` is more than 5 minutes from now.
- `expected = "v0=" + hex(HMAC_SHA256(signing_secret, "v0:" + timestamp + ":" + rawBody))`; compare with `X-Slack-Signature` using `crypto.timingSafeEqual`.
- The signing secret comes from the tenant's Slack connection (cached 5 minutes).

**Events** `POST /api/slack/{tenantId}/events`:
- `type: "url_verification"` → reply `{challenge}`.
- `event_callback` → verify, store nothing heavy, enqueue `slack.event` with the payload, return `200` within 3 seconds. Ignore retries (`X-Slack-Retry-Num` present) when the `event_id` was already queued (keep `event_id`s for 1 hour in pg-boss's singleton key).
- The `slack.event` job:
  - `app_mention` or `message.im` from a human (no `bot_id`, no `subtype`) → Ask ([BR-10]). Post a placeholder in the thread ("Looking into it…"), then `chat.update` it with the answer (Block Kit: answer section, a sources context block with up to 5 links, and 👍/👎 buttons with `action_id` `ask_feedback_up`/`ask_feedback_down`).
  - `message.channels` / `message.groups` in a channel that is a Brain source → enqueue a debounced `brain.sync` for that channel (singleton per channel, 2 minutes).
  - `member_joined_channel` → refresh user mapping.

**Approvals in Slack** (plans with `slack_approvals`):
- On a new approval: `chat.postMessage` to the approvals channel with Block Kit: header (title), section (summary), a preview of the payload (email: To, Subject, first 600 characters; WhatsApp: the message), and buttons `Approve` (`approval_approve`), `Edit` (`approval_edit`), `Skip` (`approval_skip`), each with `value=<approval_id>`. Save `slack_channel` and `slack_ts` on the approval.
- `POST /api/slack/{tenantId}/interactivity` (form-encoded `payload` field), verified:
  - `block_actions` approve or skip → check the Slack user maps to a member with `operator` role or higher ([AU-02]) → decide ([RT-08] step 4) → `chat.update` the message to "Approved by Asha at 4:32 pm" (no buttons) → respond `200` immediately.
  - `approval_edit` → `views.open` with the `trigger_id`: a modal (`callback_id=approval_edit:<id>`) with one input per editable field, pre-filled.
  - `view_submission` for `approval_edit:<id>` → validate lengths → decide `approved` with the edited payload → update the message.
  - `ask_feedback_*` → set `ask_messages.feedback`.
  - An approval already decided in the Console → update the Slack message to show the existing decision, and tell the clicking user with an ephemeral message.
- Unmapped Slack users clicking buttons get an ephemeral "Link your WeFlow account first" message.

## [CH-03] `/weflow` command and channel routing

`POST /api/slack/{tenantId}/commands` (verified, reply within 3 seconds):
- `/weflow ask <question>` → reply ephemeral "On it…", then post the answer in the channel as the bot, mentioning the asker (same visibility rule as channel Ask: company rows only).
- `/weflow approvals` → ephemeral list of up to 5 pending approvals with buttons.
- `/weflow status` → ephemeral: each automation, its state and last run, failures in the last 24 hours.
- `/weflow help` or anything else → ephemeral help text.

Channel keys (`tenants.settings.slack.channels`): `updates` (digests, weekly brief, wins), `alerts` (failures, budget, connection problems, high-severity risks), `approvals`, `sales` (new hot leads). If a key isn't set, fall back to `updates`; if nothing is set, Slack posting is skipped and the Console still shows everything.

## [CH-04] WhatsApp (Cloud API, the client's own business account)

Each client uses **their own** WhatsApp Business Account (WABA) and Meta app, and pays Meta directly for messages. Setup guide in [CN-05].

Connection: `config = {waba_id, phone_number_id, display_phone, graph_version}` and Vault secrets `{access_token, app_secret, verify_token}`. The access token is a permanent System User token with `whatsapp_business_messaging` and `whatsapp_business_management`. `graph_version` is pinned (for example `v24.0`); check Meta's changelog for the current version in task [T-030].

**Webhook** `/api/whatsapp/{tenantId}`:
- `GET`: if `hub.mode=subscribe` and `hub.verify_token` matches → return `hub.challenge` as plain text, else `403`.
- `POST`: verify `X-Hub-Signature-256` = `sha256=` + hex(HMAC_SHA256(app_secret, rawBody)) with `timingSafeEqual`. Then:
  - `value.messages[]`: upsert `contacts` (phone in E.164 from `from`) and `wa_conversations` (one per phone), insert `wa_messages` (direction `in`, `kind` from `type`, `body` from `text.body` / `button.text` / `interactive.*.title`), set `last_inbound_at=now()` (opens or renews the 24-hour window), `unread_count+1`, and mark the contact `whatsapp_opt_in=true` (they messaged first).
  - Opt-out words (`STOP`, `UNSUBSCRIBE`, `stop karo`, `band karo`, case-insensitive, whole message) → set `contacts.opted_out_at`, reply once "You won't get more messages from us here. Send START to subscribe again.", and stop all automations for that contact. `START` clears `opted_out_at`.
  - `value.statuses[]`: update `wa_messages.status` by `wa_message_id` (`sent`, `delivered`, `read`, `failed` with the error title in `error`).
  - Media (`image`, `document`, `audio`, `video`): store `payload` with the media ID. The bot doesn't read media in v1: it hands off with "Thanks, a person will check this." Automations that need files (`invoice_chaser`, `hiring_screener`) download them with `GET /{media-id}`, then the returned URL with the same token, into Storage.
  - Return `200` quickly. If the conversation is in `bot` mode and `whatsapp_agent` is enabled, enqueue `wa.forward` (n8n webhook). In `human` mode: notify the assigned person (Console Inbox badge, Slack DM if mapped), or the `sales` channel if nobody is assigned.

**Sending** (`whatsapp.*` actions, [RT-07]): `POST https://graph.facebook.com/<graph_version>/<phone_number_id>/messages` with a Bearer token.

```json
// text (only inside the 24 h window)
{ "messaging_product": "whatsapp", "to": "919812345678", "type": "text", "text": { "body": "…" } }
// template (any time, needs an APPROVED template and opt-in)
{ "messaging_product": "whatsapp", "to": "919812345678", "type": "template",
  "template": { "name": "lead_welcome", "language": { "code": "en" },
    "components": [ { "type": "body", "parameters": [ { "type": "text", "text": "Rahul" } ] } ] } }
// reply buttons (inside the window; up to 3 buttons, titles up to 20 characters)
{ "messaging_product": "whatsapp", "to": "…", "type": "interactive",
  "interactive": { "type": "button", "body": { "text": "…" },
    "action": { "buttons": [ { "type": "reply", "reply": { "id": "book", "title": "Book a call" } } ] } } }
```

Rules enforced in the action layer:
- Free text and interactive messages only when `now() - last_inbound_at < 24h`, else `409 window_closed` ([RT-10]).
- Templates only with `wa_templates.status='APPROVED'`, and only to contacts with `whatsapp_opt_in=true` and no `opted_out_at`.
- Template variables: no newlines, no tabs, no more than 4 spaces in a row (Meta rejects them); trim and collapse whitespace before sending.
- `wa_templates` is synced daily and on demand from `GET /<waba_id>/message_templates` (name, language, category, status, body text, variable count).
- Meta's policy (since 15 January 2026) bans general-purpose AI assistants on WhatsApp. Our bot answers only about the client's own business, from its own knowledge, with a human handoff. The bot prompt ([PR-02]) keeps it on topic; off-topic requests get a polite "I can help with questions about <company>".

**Inbox** ([UI-07]): human replies from the Console call `whatsapp.send_text` (inside the window) or offer approved templates (outside it). "Return to bot" sets `mode='bot'`. "Close" sets `mode='closed'` (the next inbound message reopens it in `bot` mode).

Starter templates the client submits in WhatsApp Manager during onboarding (text in [CN-05]): `lead_welcome` (utility or marketing, Meta decides), `lead_followup_1`, `lead_followup_2`, `payment_reminder_due`, `payment_reminder_overdue`, `interview_invite`, `meeting_recap_ready`.

## [CH-05] Notifications

`notifications` rows are created by server code through `notify({tenantId, kind, severity, title, body, link, dedupeKey})` in `src/server/notifications/index.ts`:
- If an unresolved notification with the same `dedupe_key` exists from the last 24 hours, update it (count in the body) instead of inserting.
- Then enqueue `notify.dispatch`.

| Kind | Examples | Console | Slack channel | Email |
|---|---|---|---|---|
| `approval` | New approval | Bell + Approvals badge | `approvals` | No |
| `failure` | Run failed, 3+ failures in an hour (critical) | Bell | `alerts` | Owners, critical only |
| `connection` | Token expired, key invalid, WhatsApp quality drop | Bell + banner on Connections | `alerts` | Owners and admins, critical only |
| `budget` | AI spend at 80% or 100% | Bell | `alerts` | Owners at 100% |
| `digest` | Brief ready | Briefs page | `updates` | No |
| `info` | Hot lead, promise due, new high risk | Bell | `sales` (leads) or `alerts` (risks) | No |

Agency staff get every `critical` notification for every tenant in `/admin/health` and by email to `SEED_AGENCY_ADMIN_EMAIL`.

`notify.dispatch` posts to Slack (`chat.postMessage`), sends email through Resend when the matrix says so, and sets `slack_sent_at`/`email_sent_at`. Resolving the cause (a successful run, a reconnected app) sets `resolved_at` through the same `dedupe_key`.

## [CH-06] Email

**System email (WeFlow's own sender) through Resend** (`resend` SDK, `EMAIL_FROM`): invitations, critical alerts, data-export links, the founder brief copy. Supabase Auth's email OTP also uses Resend through custom SMTP ([AU-01]). Templates are plain HTML functions in `src/server/notifications/email/templates.ts` (inline styles, a text version, the WeFlow footer).

**Client email (sent as the client's people) through the Gmail API**:
- Build MIME with `nodemailer`'s `MailComposer` (no SMTP transport), base64url-encode it, and call `users.messages.send` as the connected Google account. For replies, pass `threadId` and set `In-Reply-To` and `References` from the original message.
- `email.create_draft` uses `users.drafts.create` (meeting recaps default to drafts).
- Footer: the tenant's email footer (settings), plus for outbound prospecting (`outbound_research`) an opt-out line ("Not relevant? Reply 'stop' and I won't email again.") and the company's postal address from `tenants.profile.postal_address`.
- Limits: default 50 outbound prospecting emails per mailbox per day, ramping up from 15 in week 1 (setting); transactional replies aren't limited by us (Gmail's own daily limits apply). A bounce or a "stop" reply adds the address to `suppression_list`.
- Reply detection: the `outbound_research` follow-up workflow checks each prospect's `gmail_thread_id` for a newer inbound message before sending the next step.
