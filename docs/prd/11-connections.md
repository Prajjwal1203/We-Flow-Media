# 11 · Connections (client apps and keys)

## [CN-01] Connector framework

Every external account a client connects is one `connections` row ([DM-02]) plus one Vault secret. Code in `src/server/connectors/<provider>/`:

```ts
// src/server/connectors/types.ts
export interface ConnectorDef<S, C> {
  provider: Provider;                 // matches the SQL check list
  label: string;                      // "Google Workspace"
  secret: z.ZodType<S>;               // what goes to Vault
  config: z.ZodType<C>;               // what goes to connections.config (never secret)
  personalAllowed: boolean;           // can a member connect their own (Gmail)?
  connect: 'paste' | 'oauth';         // UI flow
  test(s: S, c: C): Promise<{ ok: true; config?: Partial<C> } | { ok: false; error: string }>;
}

// src/server/connectors/get.ts
getConnection(tenantId, provider, { ownerUserId?, accountRef? })
  → { id, config, secret }   // throws AppError('connection_missing', 424) or ('connection_error', 424)
```

- `getConnection` reads the secret with `app_read_secret()` and caches it in memory for 5 minutes, keyed by `connection.id + updated_at`.
- Saving: validate with zod → run `test()` → `app_create_secret()` (or `app_update_secret()`) → upsert the row with `status='connected'` → audit `connection.created` or `connection.updated` (no secret values in the audit row).
- Removing: delete the Vault secret and the row, pause automations that require the provider ([RT-11]) and tell the admin which ones stopped.
- A provider error that means "bad credentials" (401, `invalid_grant`, `invalid_auth`) sets `status='error'` and `last_error`, and raises a `connection` notification ([CH-05]).

## [CN-02] Secret and config shapes

| Provider | Vault secret JSON | `connections.config` (not secret) |
|---|---|---|
| `anthropic`, `openai` | `{api_key}` | `{key_last4, models[]}` |
| `google_oauth_app` | `{client_id, client_secret}` | `{workspace_domain}` |
| `google_account` | `{refresh_token}` | `{email, scopes[], purpose: "company" or "personal"}` (`owner_user_id` set for personal) |
| `slack_app` | `{bot_token, signing_secret}` | `{team_id, team_name, bot_user_id, app_id}` |
| `whatsapp` | `{access_token, app_secret, verify_token}` | `{waba_id, phone_number_id, display_phone, graph_version, quality_rating}` |
| `hubspot` | `{access_token}` | `{portal_id}` |
| `zoho_crm`, `zoho_books` | `{client_id, client_secret, refresh_token}` | `{accounts_domain: "accounts.zoho.in", api_domain, organization_id (Books)}` |
| `notion` | `{token}` | `{workspace_name}` |
| `linear` | `{api_key}` | `{team_ids[]}` |
| `jira` | `{email, api_token}` | `{site: "acme.atlassian.net", project_keys[]}` |
| `razorpay` | `{key_id, key_secret, webhook_secret}` | `{}` |
| `stripe` | `{secret_key, webhook_secret}` (a restricted key) | `{}` |
| `apollo` | `{api_key}` | `{}` |
| `indiamart` | `{crm_key}` | `{}` |
| `meta_lead_ads` | `{page_access_token, app_secret, verify_token}` | `{page_id, form_ids[]}` |
| `ga4` | none (uses the company `google_account` with the Analytics scope) | `{property_id}` |

Webhooks from Razorpay, Stripe and Meta Lead Ads arrive at `/api/hooks/{publicId}/{hook}` of the automation that uses them ([RT-09]), with the provider's signature check in the hook's handler.

## [CN-03] Google Workspace (client-owned OAuth client)

Why client-owned: an OAuth client with an **Internal** consent screen inside the client's own Google Workspace can use Gmail and Drive scopes for its users without Google's app verification and security assessment. It needs Google Workspace (not personal gmail.com accounts). Clients without Workspace can't use the Google features in v1.

**Admin setup guide** (shown in the Console, done once by the client's Google admin, with the project lead on the onboarding call):
1. console.cloud.google.com → create a project "WeFlow".
2. APIs & Services → enable Gmail API, Google Calendar API, Google Drive API, Google Sheets API (and Google Analytics Data API if they want GA4 in the weekly brief).
3. OAuth consent screen (Google Auth Platform) → User type **Internal** → app name "WeFlow", support email.
4. Credentials → Create OAuth client ID → Web application → Authorized redirect URI `https://app.<domain>/api/oauth/google/callback`.
5. Paste the Client ID and Client Secret into Console > Connections > Google Workspace.

Check the console steps against Google's current UI in task [T-026]; Google renames menus often.

**OAuth flow** (`/api/oauth/google/start` and `/callback`, using `google-auth-library` `OAuth2Client` with the tenant's client ID and secret):
- `start?purpose=company|personal&features=gmail,calendar,drive,sheets,ga4` (Console session required; `company` needs admin+). Build the scope list from the features (table below), plus `openid email profile`. Redirect with `access_type=offline`, `prompt=consent`, `include_granted_scopes=true`, and `state` = a signed, 10-minute token holding `{tenantId, userId, purpose, nonce}` (HMAC with a server secret; the nonce is also set in an httpOnly cookie and compared on callback). Use PKCE (`code_challenge_method=S256`).
- `callback`: verify state and cookie, exchange the code, read the email from the ID token, check the email's domain equals `google_oauth_app.config.workspace_domain`, save `{refresh_token}` in Vault and upsert `google_account` (`account_ref` = email, `owner_user_id` = the user for personal). Redirect to Connections with a success toast.
- No refresh token returned (the user had already granted access) → show "Remove WeFlow from your Google account permissions and connect again", with a link to myaccount.google.com/permissions.
- Token use: `OAuth2Client.setCredentials({refresh_token})`; the library refreshes access tokens. `invalid_grant` → connection `error` + notification.

| Feature | Scopes |
|---|---|
| Gmail read (Brain, invoices, reply detection) | `https://www.googleapis.com/auth/gmail.readonly` |
| Gmail send and drafts | `https://www.googleapis.com/auth/gmail.send`, `https://www.googleapis.com/auth/gmail.compose` |
| Calendar (booking, Brain) | `https://www.googleapis.com/auth/calendar.events`, `https://www.googleapis.com/auth/calendar.freebusy` |
| Drive (Brain, transcripts, CV folders) | `https://www.googleapis.com/auth/drive.readonly` |
| Sheets (CRM lite, registers) | `https://www.googleapis.com/auth/spreadsheets` |
| GA4 (weekly brief) | `https://www.googleapis.com/auth/analytics.readonly` |

Meet transcripts (for `meeting_actions`): Google Meet saves transcripts as Google Docs in the organizer's Drive (a "Meet Recordings" folder, with a subfolder per meeting since mid-2026). It needs a Workspace edition with transcripts (Business Standard or higher) and transcripts turned on in the meeting. The automation watches the organizer's Drive with the `drive.list_new_files` action ([AM-04]). Check the folder naming in task [T-037].

## [CN-04] Slack

Setup, manifest, scopes and the connect flow are in [CH-01]. The Console guide shows the 5 steps from [CH-01] with screenshots taken during the first client onboarding. Health check: `auth.test`.

## [CN-05] WhatsApp Business (client's own Meta account)

**Setup guide** (done with the client on the onboarding call; takes 30–60 minutes plus Meta's review time):
1. The client needs a Meta Business portfolio (business.facebook.com), ideally verified, and a phone number that is **not** in use on the WhatsApp app (or is migrated off it).
2. developers.facebook.com → Create app → type Business → add the **WhatsApp** product → link the business portfolio → add and verify the phone number (OTP) and set the display name.
3. Business settings → System users → add an admin system user → assign the app and the WhatsApp account with full control → generate a **permanent token** with `whatsapp_business_messaging` and `whatsapp_business_management`.
4. App settings → Basic → copy the **App Secret**.
5. In the Console: paste the token, App Secret, WABA ID and Phone number ID. The Console generates a **verify token** and shows the webhook URL `https://app.<domain>/api/whatsapp/<tenantId>`.
6. App → WhatsApp → Configuration → Webhook: paste the URL and verify token → subscribe to the `messages` field.
7. Add a payment method in WhatsApp Manager (the client pays Meta per message).
8. Submit the starter templates (below) in WhatsApp Manager. Approval usually takes minutes to a day.

The server test: `GET /<graph_version>/<phone_number_id>?fields=display_phone_number,verified_name,quality_rating` and `GET /<graph_version>/<waba_id>/message_templates?limit=1`.

Starter templates (the client may edit the wording; variables in `{{n}}`):

| Name | Category | Body |
|---|---|---|
| `lead_welcome` | marketing or utility (Meta decides) | Hi {{1}}, thanks for contacting {{2}}. {{3}} Reply here to continue, or pick a time to talk: {{4}} |
| `lead_followup_1` | marketing | Hi {{1}}, just checking whether you'd like help with your enquiry to {{2}}. Reply here and we'll take it from there. |
| `lead_followup_2` | marketing | Hi {{1}}, we don't want to bother you. If your plans change, message us here any time. – {{2}} |
| `payment_reminder_due` | utility | Hi {{1}}, a reminder that invoice {{2}} for {{3}} is due on {{4}}. Pay here: {{5}}. Already paid? Just reply and we'll update our records. |
| `payment_reminder_overdue` | utility | Hi {{1}}, invoice {{2}} for {{3}} was due on {{4}}. Pay here: {{5}}. If something is holding this up, reply and we'll help. |
| `interview_invite` | utility | Hi {{1}}, thanks for applying for {{2}} at {{3}}. We'd like to talk. Please pick a time: {{4}} |
| `meeting_recap_ready` | utility | Hi {{1}}, thanks for today's call. We've emailed the summary and next steps to {{2}}. |

## [CN-06] CRM and work tools

| Provider | How the client connects | Used by | Notes |
|---|---|---|---|
| HubSpot | A private app access token (Settings → Integrations → Private apps) with CRM contacts, companies, deals and notes read/write scopes. Check HubSpot's current app model in task [T-038] | `crm.*` actions, Brain full | `@hubspot/api-client` |
| Zoho CRM | Zoho API Console → Self Client → generate a grant code with scopes `ZohoCRM.modules.ALL,ZohoCRM.settings.READ`, paste the client ID, secret and code; the server exchanges it for a refresh token at the client's accounts domain (`accounts.zoho.in` for India) | `crm.*` actions, Brain full | Plain `fetch`; store `api_domain` from the token response |
| Zoho Books | Same Self Client flow with `ZohoBooks.invoices.READ,ZohoBooks.contacts.READ,ZohoBooks.settings.READ` and the organization ID | `invoice_chaser`, `founder_brief` | Plain `fetch` |
| Notion | Internal integration token (notion.so/my-integrations); the client shares the pages or databases with the integration | `tasks.create`, Brain full | `@notionhq/client` |
| Linear | Personal API key from Linear settings | `tasks.create`, Brain full | `@linear/sdk` |
| Jira | Atlassian account email + API token, site URL | `tasks.create`, Brain full | Plain `fetch` (REST v3, basic auth) |

`crm.*` actions use whichever CRM is connected (HubSpot first if both). If none is connected, they return `{skipped: true}` and the automation continues ("CRM lite" is a Google Sheet through `sheets.append_row`).

## [CN-07] Payments, analytics and lead sources

| Provider | Connect | Used by | Notes |
|---|---|---|---|
| Razorpay | Key ID + key secret (Dashboard → API keys), webhook secret (Dashboard → Webhooks, URL from the automation page, event `payment_link.paid`) | `invoice_chaser` (payment links, paid status), `founder_brief` (collections) | `razorpay` SDK. Verify `X-Razorpay-Signature` = HMAC-SHA256(raw body, webhook secret) |
| Stripe | Restricted key (read payments, write payment links) + webhook signing secret | Same, for clients billing abroad | `stripe` SDK, `constructEvent` for signatures |
| Google Analytics 4 | Property ID; uses the company Google account with the Analytics scope | `founder_brief` (sessions, conversions) | Analytics Data API `runReport` through `fetch` with the OAuth token |
| IndiaMART | CRM key from IndiaMART Lead Manager (CRM integration / Pull API) | `lead_responder` (source `indiamart`) | A schedule in n8n calls `leads.pull_indiamart` every 10 minutes for the last window; check IndiaMART's call limits in task [T-034] |
| Meta Lead Ads | Advanced setup by the agency engineer: the client's Meta app gets the `leadgen` webhook on their Page; Page access token with lead retrieval permission | `lead_responder` (source `meta_lead_ads`) | Webhook gives `leadgen_id`; fetch the lead with `GET /<version>/<leadgen_id>` |
| Apollo | API key | `outbound_research` (optional enrichment) | Uses Apollo credits on the client's plan; off by default |

## [CN-08] Health checks

Job `connections.check` (daily 06:00 IST, and on demand from the "Test" button):

| Provider | Test |
|---|---|
| `anthropic`, `openai` | List models ([AI-04]) |
| `google_account` | Refresh the access token, then `gmail.users.getProfile` or `calendarList.list` (whichever scope it has) |
| `slack_app` | `auth.test` |
| `whatsapp` | `GET` the phone number with `quality_rating`; anything but `GREEN` → warning notification |
| `hubspot`, `zoho_*`, `notion`, `linear`, `jira` | The cheapest "who am I" or organization call |
| `razorpay`, `stripe` | Fetch one payment or the balance |
| `apollo`, `indiamart` | Skipped (rate-limited or credit-metered); a failed real call marks them `error` |

On failure: `status='error'`, `last_checked_at`, `last_error` (provider message without secrets), a `connection` notification. On success after an error: `status='connected'` and the notification is resolved. Automations that depend on a connection in `error` fail fast with `424 connection_error` ([RT-10]).
