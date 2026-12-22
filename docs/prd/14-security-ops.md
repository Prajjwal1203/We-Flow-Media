# 14 · Security, privacy, compliance and operations

## [SC-01] Security baseline

**App:**
- Every route handler and server action validates input with zod and checks auth and role first ([AU-05]). Server actions also get Next.js's built-in origin check; don't disable it.
- Security headers (in `next.config.ts` `headers()`): `Content-Security-Policy` (default-src 'self'; connect-src 'self' plus the Supabase URL and Sentry; frame-ancestors 'none'; img-src 'self' data: https:), `Strict-Transport-Security: max-age=31536000; includeSubDomains`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `Permissions-Policy: camera=(), microphone=(), geolocation=()`.
- Rate limits (in memory, one server; a small helper `rateLimit(key, limit, windowSec)`): login OTP requests 5 per 15 minutes per email and IP; public hooks 30 per minute per IP and instance ([RT-09]); demo chat ([PK-06]); Ask ([BR-10]); Console mutations 120 per minute per user.
- Webhook signatures: Slack ([CH-02]), WhatsApp ([CH-04]), Razorpay and Stripe ([CN-07]), all with `timingSafeEqual` on the raw body.
- Server-side fetches of URLs that users or AI supply (`web.fetch_page`, the KB crawler, demo bots) go through `safeFetch()`: http and https only, resolve DNS first and block private, loopback, link-local and metadata IP ranges (and redirects to them), 10-second timeout, 2 MB limit, at most 3 redirects, robots.txt respected.
- File uploads: 15 MB maximum, MIME allowlist (PDF, DOCX, TXT, CSV, PNG, JPG, common audio types), stored in the private bucket under the tenant's folder, served only through 5-minute signed URLs ([DM-09]).
- Never render user or AI HTML. Markdown is rendered with a sanitizing renderer (`react-markdown` without raw HTML).
- Dependencies: Dependabot (or Renovate) on the GitHub repo; `pnpm audit --prod` weekly in CI; patch critical issues within 7 days.

**Server (VPS):** Ubuntu 24.04 LTS (arm64 on Oracle Cloud); open ports 80 and 443 in both the Oracle VCN security list and the instance firewall (Oracle's Ubuntu images ship iptables rules that block them); a non-root deploy user; SSH keys only (password login and root login off); `ufw` allowing only 22, 80 and 443; `fail2ban`; `unattended-upgrades` for security patches; Docker log rotation (`max-size: 10m`, `max-file: 5`); n8n and Postgres bound to `127.0.0.1` or the Docker network only ([RT-02]); Caddy for HTTPS with automatic certificates.

**People:** The project lead's and agency staff accounts use Google login with 2-step verification turned on. The n8n owner account has MFA. GitHub, Supabase, Oracle Cloud, Cloudflare and Resend accounts all have 2FA.

## [SC-02] Secrets

| Secret | Lives in | Rotation |
|---|---|---|
| Client credentials and AI keys | Supabase Vault through `app_*_secret()` functions ([DM-08]) | Client-driven ("Replace" in Connections) |
| Supabase service-role key, n8n API key, `N8N_SYSTEM_TOKEN`, Resend, Sentry, WeFlow demo key | `.env` on the VPS (mode 600, owned by the deploy user), and a password manager | Yearly, or at once if exposed |
| `N8N_ENCRYPTION_KEY` | `infra/n8n.env` on the VPS + an offline copy in the password manager | Never (n8n's stored credentials depend on it) |
| Runtime tokens (n8n → WeFlow) | Hash only in `automation_instances.runtime_token_hash`; the token only inside n8n's credential | `rotateRuntimeToken` in Admin |
| OAuth state signing secret | `.env` (`OAUTH_STATE_SECRET`) | Yearly |

Rules: no secret in Git, in logs, in error messages, in `run_events`, in AI prompts or in n8n workflow JSON. A pre-commit hook (gitleaks or `detect-secrets`) and a PreToolUse hook for Claude Code ([CC-06]) block `.env*` files.

## [SC-03] Privacy, consent and India's DPDP law

Roles: each client is the **Data Fiduciary** for its customers', leads', candidates' and staff's data. WeFlow is their **Data Processor**. The Digital Personal Data Protection Act 2023 and its Rules (notified in November 2025, with most business obligations applying about 18 months later, around May 2027) set the direction; build for them now.

What the product does:
- **Contract:** every client signs a data processing agreement (template in `docs/runbooks/dpa-template.md`, written with a lawyer before the first client): purpose, security measures, sub-processors (Supabase, the VPS host, Resend, Sentry, and the client's own AI provider, Slack, Google and Meta accounts), breach notice to the client without delay (target: within 24 hours of discovery, so they can meet their own deadlines to the Data Protection Board, which expects a detailed report within 72 hours), deletion at the end of the contract.
- **Hosting in India:** Supabase Mumbai and an India VPS. AI calls go to the client's own provider account; the client chooses it and accepts its terms.
- **Notice and consent for leads:** the form snippet ([RT-09]) includes a consent line and a WhatsApp opt-in checkbox ("I agree to be contacted by <company> on WhatsApp, email and phone about my enquiry"). WhatsApp opt-in is stored on the contact. Opt-out words are honoured at once ([CH-04]).
- **Brain and staff:** before company sources are connected, an owner confirms in Settings → Privacy that staff were told which channels are indexed and why (who, when and the notice text are stored in `tenants.settings.privacy.brain_consent`). Slack DMs are never indexed. Personal sources stay personal ([BR-02]).
- **Minimization:** AI gets only the fields a task needs; sensitive numbers are masked ([AI-10]); candidate data is deleted after 180 days ([DM-10]); raw Brain text is replaced by summaries after 180 days ([BR-12]).
- **Rights requests:** admins can export or delete a contact, lead, candidate or conversation from the Console (delete cascades to messages and files; an audit row records it). A person in the client's team can export or delete their personal Brain data from their profile.
- **Logs:** audit logs and run records are kept 400 days ([DM-10]) because the DPDP Rules expect processing logs to be kept for at least one year.
- **Children:** the product is B2B; forms carry an "18 or older" line where the client's audience may include minors (client's choice).
- Before go-live with the first client, the project lead reviews this section with a lawyer. Record the outcome in `docs/DECISIONS.md`.

## [SC-04] Licences and platform rules we must follow

| Platform | Rule | How we comply |
|---|---|---|
| n8n (Sustainable Use License) | One self-hosted instance may run workflows for many clients, and WeFlow may charge for building and maintaining them, as long as clients never get access to n8n's editor or build or edit workflows themselves | n8n has no public URL; only agency staff use the editor over an SSH tunnel ([RT-02]); clients only trigger pre-built workflows and connect credentials through the Console. Re-check the licence FAQ on each major n8n upgrade |
| WhatsApp Business Platform (Meta) | Opt-in before business-initiated messages; approved templates outside the 24-hour window; general-purpose AI assistants banned since 15 January 2026 (business-specific bots allowed); human escalation; commerce policy limits (no debt collection or recovery services) | [CH-04], [PR-02] on-topic rules, handoff, opt-out words, [AM-05] compliance note |
| Slack API terms | Data access needs the workspace's authorization; no training of AI models on Slack data; respect deletions; apps outside the Marketplace get very low history rate limits | Client-owned internal app ([CH-01]); no training ever; deleted messages removed from search ([BR-03]); uninstall or removal deletes the tenant's Slack-derived Brain data (job) |
| Google API Services User Data Policy | Use Google user data only to provide the features the user sees; no ads; no training of generalized AI models; humans don't read it except with consent, for security, or as law requires | Client-owned internal OAuth app ([CN-03]); data used only for the client's own features; agency view-as of Brain items is audited |
| Anthropic and OpenAI usage policies | The client is the API customer under their own key; WeFlow's tasks must stay within the providers' usage policies | Tasks are ordinary business work; hiring screening is advisory with human decisions ([PR-08]) |
| Email (CAN-SPAM for US recipients, good practice elsewhere) | Truthful headers and subject, an opt-out, a postal address | [CH-06] footer, suppression list |

## [SC-05] Backups and restore

| What | How | Kept |
|---|---|---|
| Supabase database | Supabase Pro daily backups (none on Free, see the next row) | 7 days |
| Supabase database (extra copy) | Daily while on Supabase Free (no built-in backups), weekly once on Pro: `pg_dump` from the VPS (cron, `infra/backup-supabase.sh`) → compressed and encrypted with `age` → Cloudflare R2 | 8 weeks |
| Supabase Storage files | Weekly `rclone sync` (both sides speak S3) → R2 | Mirror |
| n8n database | Nightly `pg_dump` (`infra/backup-n8n.sh`) → `age` → R2 | 30 days |
| n8n workflow templates | Git (`n8n/templates`) | Forever |
| `N8N_ENCRYPTION_KEY`, `.env` | Password manager | Forever |

Restore drill (monthly, 30 minutes, written in `docs/runbooks/restore.md`): restore the latest n8n dump into a scratch Postgres and start n8n against it; restore the Supabase dump into the `dev` project; record the date in `/admin/health`. `/admin/health` shows the last successful backup times (the scripts call `/api/health/backup` with a token when they finish).

## [SC-06] Monitoring and alerts

- **Errors:** Sentry (free tier) in web and worker with `tenantId` tags and no personal data in breadcrumbs (`beforeSend` scrubs bodies).
- **Uptime:** a free external monitor (UptimeRobot or Better Stack) checks `https://app.<domain>/api/health` every 5 minutes. `/api/health` returns `200` with `{version, db, n8n, worker_heartbeat_age_s}` (`version` is the git sha baked in at build time as `GIT_SHA`) and `503` if any part is down (the worker writes a heartbeat every minute).
- **Capacity:** the `system.health` job (every 5 minutes) records CPU, memory and disk from `/proc` and `df`, plus pg-boss queue depths. Alerts to agency staff at disk > 80%, memory > 90% for 10 minutes, or a queue older than 15 minutes.
- **Per tenant:** run failures and connection problems become notifications ([CH-05]).
- **Logs:** `pino` JSON to stdout, collected by Docker (rotated). No log service in v1. Use `docker compose logs -f web | pino-pretty` when debugging.

## [SC-07] Deploy

- **Repo:** private GitHub repo. Branch `main` is always deployable. Work happens on short branches with pull requests.
- **CI** (GitHub Actions): on every pull request and push to `main`: `pnpm install --frozen-lockfile`, `pnpm typecheck`, `pnpm lint`, `pnpm test`, `pnpm build`, plus the PRD checks (`scripts/prd.sh --check`, `node scripts/sync-embeds.mjs --check`). Playwright runs on `main` nightly against a local stack.
- **Database migrations:** files in `supabase/migrations/` only, never edits in the Supabase dashboard. Test locally with `supabase db reset`. Apply to `dev` with `supabase db push` (linked to dev). Apply to **prod only by the project lead** with `pnpm db:push:prod` (asks for confirmation), never by an agent, because a production migration can't be undone. Migrations must be backward compatible with the running code (add columns first, remove later).
- **App deploy** (`infra/deploy.sh`, run from the project lead's machine or a manual GitHub Actions job): SSH to the VPS → `git fetch && git checkout <sha>` → `docker compose build web worker` → `docker compose up -d web worker` → wait for `/api/health` → if it fails, check out the previous sha and rebuild (rollback). n8n is upgraded separately and on purpose ([ST-02]).
- **Templates:** after a deploy that changes templates, run "Upgrade all to vN" in `/admin/templates`, checking one tenant first.

## [SC-08] Runbooks (in `docs/runbooks/`)

| Runbook | Covers |
|---|---|
| `deploy.md` | Normal deploy, rollback, n8n upgrade steps |
| `restore.md` | Restoring Supabase, Storage and n8n from backups |
| `rebuild-server.md` | A reclaimed or broken server: new Oracle A1 VM (or any Ubuntu arm64/x86 VPS), Docker, clone the repo, restore `infra/.env`, `infra/n8n.env` and `.env` from the password manager, restore the n8n dump, `docker compose up -d`, point DNS, check `/api/health` ([AR-05]) |
| `incident.md` | Severity levels; first steps (check `/admin/health`, Sentry, `docker compose ps`); pausing an automation or a tenant; telling affected clients; writing a short post-incident note |
| `breach.md` | Contain (rotate secrets, revoke tokens), assess what data and which tenants, notify each affected client without delay with facts and steps (they notify their users and the Board), record everything |
| `whatsapp-quality.md` | Quality rating drops or the number is limited: pause outbound templates, review recent messages and opt-outs, adjust wording, appeal in WhatsApp Manager |
| `client-onboarding.md` | The [PK-04] checklist with links, the setup guides ([CN-03], [CN-05], [CH-01]) and the first-week review |
| `client-offboarding.md` | [PK-04] offboarding steps |
| `key-rotation.md` | Rotating each secret in [SC-02] |
