# 06 · Automation runtime (n8n + Runtime API)

## [RT-01] Principles

1. **n8n orchestrates, WeFlow code acts.** n8n workflows contain triggers, branching, waits, loops and retries. Anything that needs a client credential, an LLM, a human or our database is an HTTP call to the WeFlow Runtime API.
2. **No AI where the step is repeatable.** Routing, formatting, dates, maths, template messages and lookups are n8n nodes or code. Only the steps marked "AI" in [AM-*] call `/ai/<task>`.
3. **Every run is logged by us.** A workflow always starts with `runs/start` and ends with `runs/<id>/finish`. Errors are reported by the n8n error workflow.
4. **Idempotent by default.** Each trigger passes an `external_ref`, so re-deliveries don't double-send.
5. **Clients never touch n8n** (n8n licence). n8n has no public URL.

## [RT-02] n8n deployment and configuration

- Docker service `n8n` (image pinned to a 3.x minor version) with its own `n8n-postgres` (Postgres 16) in `infra/docker-compose.yml`. Env in [ST-05].
- No public port. The editor is reached by agency staff through an SSH tunnel: `ssh -L 5678:localhost:5678 <vps>`, then open `http://localhost:5678`. Compose binds `127.0.0.1:5678:5678`.
- Owner account with MFA enabled. Create an **API key** (Settings → n8n API) with workflow and credential scopes, and store it as `N8N_API_KEY` for `web` and `worker`.
- SSRF protection is on, with only the `web` hostname allowed for internal calls ([ST-05]).
- Executions are pruned after 14 days. Our own `runs` table is the history clients see.
- **System workflow** `n8n/system/error-reporter.json`: an Error Trigger node, then HTTP POST to `__RUNTIME_BASE__/system/n8n-error` (placeholders replaced when the deploy service installs it) with header `Authorization: Bearer <N8N_SYSTEM_TOKEN>` and body `{workflow_id, workflow_name, execution_id, error_message, last_node}`. Every deployed workflow sets `settings.errorWorkflow` to this workflow's ID.
- Before relying on any n8n endpoint, check it against the running instance's own API reference (the n8n API playground) for the pinned version. Endpoints used below are from the n8n docs of December 2026.

## [RT-03] Templates as code

Folder per automation: `n8n/templates/<automation_key>/<role>.json` (for example `lead_responder/main.json`, `lead_responder/followups.json`), exported from a dev n8n.

Template rules (checked by `tests/unit/templates.test.ts`):
- Uses only these node types unless the template README justifies another: Webhook, Schedule Trigger, HTTP Request, IF, Switch, Code (JavaScript), Wait, Loop Over Items (Split in Batches), Merge, Set (Edit Fields), No Operation, Execute Workflow, Respond to Webhook.
- All calls to WeFlow use HTTP Request with URL `__RUNTIME_BASE__/…` and credential placeholder `{"httpHeaderAuth": {"id": "__RUNTIME_CRED_ID__", "name": "__RUNTIME_CRED_NAME__"}}`.
- Webhook nodes use `path: "__WEBHOOK_PATH_<NAME>__"` and `webhookId: "__WEBHOOK_ID_<NAME>__"`. The deploy service makes them unique per tenant.
- No hardcoded tenant data, phone numbers, emails, keys or model names.
- The first node after the trigger is "WF · Start run". The last node on every success path is "WF · Finish run". Node names starting with `WF ·` are reserved for contract steps.
- `settings`: `{"executionOrder":"v1","saveDataErrorExecution":"all","saveDataSuccessExecution":"none","saveManualExecutions":true,"errorWorkflow":"__ERROR_WORKFLOW_ID__","timezone":"__TENANT_TZ__"}`.
- Each template folder has `test-payloads/*.json` used by "Run test" and by CI to post to a dev instance.
- Build templates in a dev n8n with the `n8n-builder` agent using the n8n-mcp server ([CC-04]). Validate, export, strip `id`, `active`, `versionId`, `meta`, `pinData`, `tags`, and commit.

## [RT-04] Deploy service (`src/server/n8n/deploy.ts`)

`deployInstance(instanceId, { version? })`, run as a worker job `automation.deploy` and triggered by agency staff:

1. Load the instance, tenant and template definition. Check the required connections are `connected` (else fail with a list).
2. **Runtime credential.** Generate a 32-byte random token. Store `sha256(token)` in `automation_instances.runtime_token_hash`. Create or patch an n8n credential through the API: `POST /api/v1/credentials` with `{name:"WF Runtime · <tenant-slug> · <key>", type:"httpHeaderAuth", data:{name:"Authorization", value:"Bearer <token>"}}`. Check the field names with `GET /api/v1/credentials/schema/httpHeaderAuth` the first time. To rotate, use `PATCH /api/v1/credentials/{id}`.
3. For each role JSON:
   - Deep-replace placeholders: `__RUNTIME_BASE__` → the `N8N_RUNTIME_BASE` env value (`http://web:3000/api/runtime` on the VPS, `http://host.docker.internal:3000/api/runtime` for the local dev n8n), `__RUNTIME_CRED_ID__`/`__RUNTIME_CRED_NAME__`, `__ERROR_WORKFLOW_ID__`, `__TENANT_TZ__`.
   - Webhook placeholders: path = `<public_id>-<role>-<name>` lowercased; `webhookId` = new UUID. Save the map in `automation_instances.n8n.workflows.<role>.webhooks`.
   - Name: `[<tenant-slug>] <Template name> (<role>) v<version>`.
   - Create: `POST /api/v1/workflows` with only `{name, nodes, connections, settings}` (read-only fields are rejected). Update: `PUT /api/v1/workflows/{id}` with the same shape. A PUT on a published workflow republishes it.
   - Publish: `POST /api/v1/workflows/{id}/activate`. Confirm with `GET /api/v1/workflows/{id}` that `activeVersionId` is not null.
4. Save IDs, set `status='active'` (or keep `paused` if `enabled=false`), write audit `automation.deployed`, post a Console notification.
5. On any failure: `status='error'`, `last_error`, and leave the old workflows running.

Also: `pauseInstance` (deactivate workflows with `POST /api/v1/workflows/{id}/deactivate` and set `enabled=false`), `removeInstance` (deactivate, delete workflows and credential, delete the instance), `rotateRuntimeToken`.

## [RT-05] Runtime API authentication

- Base path `/api/runtime/*`. Reached only over the docker network: Caddy returns 404 for this path from the internet, and the route checks the `Host` header is in `RUNTIME_ALLOWED_HOSTS`.
- Header `Authorization: Bearer <token>`. Look up the instance by `sha256(token)` (cache 60 s in memory), which gives `tenant_id` and `instance_id`. Reject `401` if unknown.
- Every handler receives `ctx = { tenantId, instanceId, templateKey, tenant, settings, isDemo }`.
- `/api/runtime/system/*` uses `N8N_SYSTEM_TOKEN` instead.
- All bodies are zod-validated. Max body 1 MB. Responses are JSON.

## [RT-06] Run lifecycle endpoints

`POST /api/runtime/runs/start`

```json
// request
{ "trigger": "webhook", "external_ref": "form:8f2c…", "n8n_execution_id": "{{$execution.id}}", "is_test": false }
// 200 → continue
{ "run_id": "uuid", "enabled": true, "settings": { … }, "tenant": { "name": "Acme", "timezone": "Asia/Kolkata", "profile": { … } }, "demo": false,
  "send_window": { "open": true, "next_open_at": "2026-12-22T09:00:00+05:30" } }
// 200 → stop quietly (kill switch or plan lapsed)
{ "enabled": false, "reason": "automation_disabled" }
// 409 → duplicate external_ref
{ "duplicate": true, "run_id": "uuid-of-first-run" }
```

n8n pattern: right after start, an IF node `{{$json.enabled === true && !$json.duplicate}}` goes either to the flow or to a No Operation end.

`send_window` comes from the instance setting `send_window` (default `{"start":"09:00","end":"21:00","days":["mon","tue","wed","thu","fri","sat"]}`) in the tenant's time zone. It applies to business-initiated messages (follow-ups, reminders, outbound). Instant replies to someone who just contacted the client ignore it. Flows that must respect it use a Wait node "At specified time" set to `next_open_at` when `open` is false.

`POST /api/runtime/runs/{runId}/events` → `204`

```json
{ "level": "info", "step": "send_whatsapp", "message": "Template lead_welcome sent", "data": { "to": "+91…" } }
```

`POST /api/runtime/runs/{runId}/finish` → `204`

```json
{ "status": "succeeded", "summary": "New lead Rahul (score 82) replied on WhatsApp in 41s",
  "metrics": { "leads_handled": 1, "messages_sent": 2, "minutes_saved": 5 },
  "error": null }
```

On finish: set `finished_at` and `duration_ms`, call `increment_metrics()` (with `runs: 1` added automatically), update `automation_instances.last_run_at`, and for `failed` create or update a notification (dedupe key `run_failed:<instance>`; 3+ failures in 1 h → severity critical and a Slack alert).

`POST /api/runtime/system/n8n-error` (system token): find the run by `n8n_execution_id`. If found, mark it `failed` with the error. Otherwise create a failed run row with `trigger='event'`. Then notify.

Watchdog job `runs.watchdog` (every 15 min): runs `running` for over 2 h, or `waiting_approval` past their approval expiry + 1 h, are marked `failed` with `error.code='stale'`.

## [RT-07] Actions API

`POST /api/runtime/actions/{actionName}` with body `{ "run_id": "uuid", "params": { … } }` → `200 { "ok": true, "result": { … } }` or an error ([RT-10]).

Each action is registered in `src/server/runtime/actions/registry.ts`:

```ts
defineAction({
  name: 'whatsapp.send_template',
  input: z.object({ to: z.string(), template: z.string(), language: z.string().default('en'),
                    variables: z.array(z.string()).default([]) }),
  requires: ['whatsapp'],          // connection providers
  sideEffect: true,                // checks kill switch, suppression, demo mode
  handler: async (ctx, input) => { … return { message_id } },
});
```

For side-effect actions the framework does, in order: check `instance.enabled` (else `409 automation_disabled`); check the suppression list and `contacts.opted_out_at` for message actions (else `409 recipient_opted_out`); apply **demo mode** ([RT-11]); call the handler; log a `run_events` row; return.

v1 action catalogue:

| Action | Params (summary) | Notes |
|---|---|---|
| `leads.upsert` | contact {name, email, phone, company}, source, answers, raw | Normalizes phone and email, dedupes contact, creates the lead. Returns `{lead_id, contact_id, is_new}` |
| `leads.update` | lead_id, patch {status, score, segment, summary, next_followup_at, meeting_at} | |
| `leads.due_followups` | limit | Leads with `next_followup_at <= now()`, status in (new, contacted), not opted out |
| `whatsapp.send_template` | to, template, language, variables[] | Business-initiated message. The template must exist in `wa_templates` with status APPROVED |
| `whatsapp.send_text` | to, text | Only inside the 24 h window, else `409 window_closed` |
| `whatsapp.send_interactive` | to, body, buttons[≤3] or list{sections} | Inside window |
| `whatsapp.conversation_context` | conversation_id, limit | Last N messages + contact + lead, for AI input |
| `whatsapp.set_mode` | conversation_id, mode, reason | Handoff to human |
| `email.send` | to[], cc[], subject, body_text, body_html?, reply_to_thread_id?, from_user_id? | Gmail API as the connected sender. Adds a footer if the tenant has one |
| `email.create_draft` | same | Creates a Gmail draft (safer default for meeting follow-ups) |
| `calendar.free_slots` | duration_min, days_ahead, count, calendar_user_id? | Uses the tenant's business hours and freebusy |
| `calendar.book` | start, duration_min, attendee {name, email}, title, description, with_meet | Creates the event, returns link |
| `crm.upsert_contact` | contact fields, lead fields | HubSpot or Zoho CRM, whichever is connected; else no-op `{skipped:true}` |
| `crm.add_note` | contact_ref, note | |
| `sheets.append_row` / `sheets.read_rows` | spreadsheet_id, sheet, values / range | "CRM lite" and registers |
| `slack.post` | channel_key (updates, alerts, approvals, sales) or channel_id, text, blocks? | |
| `tasks.create` | target (notion, linear, sheet), title, description, assignee_email?, due_date? | |
| `drive.list_new_files` | folder_id? or query, since | Meet transcripts, CV folders |
| `drive.get_text` | file_id | Google Docs → text; PDF/DOCX → extracted text |
| `gmail.search` | query, since, max | Returns message IDs, headers, attachment refs |
| `gmail.get_attachment` | message_id, attachment_id | Saves to Storage, returns `file_path` |
| `files.extract_text` | file_path | PDF, DOCX, TXT |
| `web.fetch_page` | url, max_chars | Readable text. SSRF-safe (blocks private IPs and redirects to them) and respects robots.txt |
| `kb.search` | query, k, source_ids? | For the WhatsApp agent |
| Domain actions | see each automation in [AM-*] | e.g. `invoices.upsert`, `invoices.due_reminders`, `candidates.upsert`, `prospects.next_batch`, `meetings.upsert`, `kpi.collect` |

## [RT-08] Approvals (human in the loop)

1. n8n: HTTP `POST /api/runtime/approvals`:

```json
{ "run_id": "uuid", "kind": "email", "title": "Follow-up to Rahul (Acme)",
  "summary": "Recap + next steps from today's call",
  "payload": { "to": ["rahul@acme.in"], "subject": "…", "body_text": "…" },
  "editable_fields": ["subject", "body_text"],
  "resume_url": "{{$execution.resumeUrl}}",
  "expires_in_minutes": 1440 }
```

→ `200 {"approval_id": "uuid"}`. The run's status becomes `waiting_approval`.

2. n8n: a **Wait** node set to "On webhook call", HTTP method POST, with a time limit equal to `expires_in_minutes`. After the Wait, a Switch on `{{$json.body.decision}}`: `approved` → use `{{$json.body.payload}}` (it contains edits); `rejected` or `expired` → finish with status `skipped`.
3. web: notify through the Console and Slack (if the plan has `slack_approvals`), with Approve, Edit and Skip buttons ([CH-02]).
4. Decision (Console or Slack): atomic update `… where id=$1 and status='pending'` (returns 0 rows if already decided). Then audit, then enqueue job `approval.resume`.
5. Worker `approval.resume`: POST to `resume_url` with `{"approval_id","decision","payload"}`. Retry with backoff (5 attempts over about 10 minutes). On final failure: `resume_status='failed'` and a critical notification.
6. Expiry job (every 5 min): pending approvals past `expires_at` → `expired` and resume with `decision='expired'` (n8n's own timeout is the backup).

Per-automation settings decide which steps need approval (for example `require_approval_first_message: false`). With the setting off, n8n skips steps 1–5.

## [RT-09] Public ingress for triggers

`POST /api/hooks/{publicId}/{hook}`:
1. Find the instance by `public_id`. `404` if unknown; `202 {"accepted":false}` if disabled (don't reveal state).
2. Rate-limit per IP + instance (default 30/min, in memory; it's a single server).
3. Body ≤ 256 KB. Hook-specific zod schema from the template definition (for example `lead` requires name + phone or email).
4. Spam guard for forms: a honeypot field `website_url` must be empty; reject submissions under 2 s after page load (field `t`).
5. Forward to `http://n8n:5678/webhook/<path>` (path from the instance's webhook map) with header `X-WF-Instance: <id>`. Return `202 {"accepted":true}` immediately (the n8n webhook responds immediately).
6. Persist failures: if n8n is unreachable, store the payload in a pg-boss job `ingress.retry` (retry for 24 h) and still return 202.

Embeddable form snippet (shown in automation settings):

```html
<form action="https://app.<domain>/api/hooks/<publicId>/lead" method="POST">
  <input name="name" required> <input name="phone" required> <input name="email" type="email">
  <textarea name="message"></textarea>
  <input name="website_url" style="display:none" tabindex="-1" autocomplete="off">
  <input type="hidden" name="t" value="<page-load-timestamp>">
  <button>Send</button>
</form>
```

JSON is also accepted (`Content-Type: application/json`) for sites that post with JavaScript, and for Zapier/Make.

## [RT-10] Errors, retries, idempotency

Error body for all runtime endpoints: `{"error": {"code": "…", "message": "…", "retryable": true|false}}`.

| HTTP | code | Meaning | n8n should |
|---|---|---|---|
| 400 | `invalid_input` | zod failed | Stop, finish run `failed` |
| 401 | `unauthorized` | bad token | Stop |
| 402 | `budget_exceeded` | AI cap reached | Branch to the "no AI" fallback if defined (for example send a generic template), else finish `skipped` |
| 403 | `not_in_plan` | The task or feature isn't in the client's package | Finish `skipped` |
| 409 | `automation_disabled`, `recipient_opted_out`, `window_closed`, `duplicate` | Expected state | Branch, finish `skipped` |
| 422 | `invalid_output` | AI output failed the schema twice | Finish `failed` (shows in Console) |
| 422 | `ai_refused` | The model declined the request | Hand over to a human if the flow has a handoff step, else finish `skipped` |
| 424 | `connection_missing`, `connection_error` | Credential problem | Finish `failed`; web raises a connection notification |
| 429 | `rate_limited` | Provider throttled | Retry (HTTP node: retry on fail, 3 tries, 5 s wait) |
| 503 | `provider_unavailable`, `ai_key_missing` | Temporary or setup issue | Retry 3x, then finish `failed` |

- In n8n, set HTTP Request nodes to `Retry On Fail` (3 tries, 5000 ms) and `On Error: Continue (using error output)` for calls that have a fallback.
- Idempotency: `runs/start` with the same `external_ref` returns 409 duplicate. Side-effect actions accept an optional `idempotency_key`, and the server stores the result for 24 h in `run_events.data` (`step = 'idem:<key>'`) and returns it again.

## [RT-11] Kill switch and demo mode

- **Kill switch**: `automation_instances.enabled=false` makes `runs/start` return `enabled:false`, and every side-effect action returns `409 automation_disabled` (defense in depth). Turning it off also deactivates the n8n workflows (so schedules stop). Turning it on re-activates them.
- **Tenant paused** (`tenants.status='paused'`): same effect for all instances.
- **Demo mode** (`tenants.is_demo=true`): side-effect actions are **simulated**. They return realistic fake results and log `"simulated": true`, except when the recipient is in `settings.demo.allowlist` (the project lead's phone and email, or a prospect's phone typed in during a sales call). AI calls use `WEFLOW_DEMO_ANTHROPIC_KEY` with the cap `DEMO_MONTHLY_CAP_USD`.

## [RT-12] Hours saved and metrics

- Each template's `definition.ts` declares `minutesSaved` per unit (for example `{ leads_handled: 5, cvs_screened: 8 }`), editable per tenant in settings (some clients have slower or faster teams).
- The finish handler computes `minutes_saved` if n8n didn't send it: Σ(metric × minutes per unit).
- The Overview card shows hours saved this month and an "≈ ₹ value" using `tenants.settings.hourly_cost_inr` (default ₹500/h), labelled "estimate".

## [RT-13] Worker jobs (pg-boss)

| Job | Trigger | Does |
|---|---|---|
| `automation.deploy` | agency action | [RT-04] |
| `approval.resume` | decision | [RT-08] |
| `approvals.expire` | cron */5 | [RT-08] step 6 |
| `runs.watchdog` | cron */15 | [RT-06] |
| `ingress.retry` | failed forward | [RT-09] |
| `slack.event` | Slack events | [CH-02] |
| `notify.dispatch` | new notification | Slack and email delivery ([CH-05]) |
| `wa.forward` | inbound WA message | Forward to n8n when bot mode ([CH-04]) |
| `kb.crawl` | source added / weekly | Crawl website into `kb_chunks` |
| `brain.sync` | cron */15 per source + events | [BR-03] |
| `brain.embed` | after sync | [BR-03] |
| `brain.understand` | nightly 01:00 IST per tenant | [BR-05] |
| `brain.pages` | after understand | [BR-06] |
| `brain.signals` | nightly after pages | [BR-08] |
| `brain.digest` | daily at the tenant's time | [BR-09] |
| `ai.batch.poll` | cron */10 | Collect batch results |
| `connections.check` | daily 06:00 IST | Test tokens and keys ([CN-08]) |
| `retention.cleanup` | nightly 02:30 IST | [DM-10] |
| `export.tenant` | owner request | ZIP export |

Rules: every job handler is idempotent and takes `{tenantId, …}`; concurrency per queue defaults to 2; failed jobs retry 3 times with exponential backoff, then create a notification for agency staff (`/admin/health`).
