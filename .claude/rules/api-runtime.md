---
paths:
  - "src/app/api/**"
  - "src/server/runtime/**"
---
# API and Runtime rules

Spec: RT-05 (runtime auth), RT-06 (runs), RT-07 (actions), RT-08 (approvals), RT-09 (public hooks), RT-10 (errors). Load only the ones you touch.

- `/api/runtime/*` is internal: n8n only. Check the Host header against `RUNTIME_ALLOWED_HOSTS`, then the per-instance bearer token (hashed compare) before anything else. Caddy also returns 404 for it from outside.
- Validate every body with zod first. Errors are `{ error: { code, message } }` with the status and codes from [RT-10]. Never return provider errors, stack traces or secrets.
- Everything is tenant-scoped from the token or session: never trust a `tenant_id` in a request body.
- Side-effect actions go through the pipeline in [RT-07] (enabled check, opt-out and suppression, demo mode, handler, run event, idempotency). Never call a connector from a route directly.
- Public hooks (`/api/hooks`, `/api/whatsapp`, `/api/slack`) verify signatures or secrets before parsing, answer fast, and queue the work as a job.
- Log with pino using `tenantId`, `runId` and `requestId`. Never log tokens, message bodies or CV text.
- Each route has a unit test for auth failure, validation failure and the happy path.
