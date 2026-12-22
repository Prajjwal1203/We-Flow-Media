# 04 · Auth, roles, audit

## [AU-01] Login

- Supabase Auth with two methods: **Google** (OAuth, basic scopes only) and **email one-time code** (magic link / OTP). No passwords.
- Configure Supabase Auth SMTP to use Resend. The built-in Supabase email sender is heavily rate-limited.
- WeFlow's own Google Cloud project holds the login OAuth client (consent screen "External", scopes `openid email profile`). This is separate from each client's data-access OAuth app ([CN-03]).
- Next.js uses `@supabase/ssr`: middleware refreshes the session cookie on every request. Follow the current Supabase "Server-Side Auth for Next.js" guide exactly. Look it up; don't write from memory.
- After login: one tenant → redirect to `/t/<slug>/overview`; several → `/t` picker; agency staff → `/admin`; none → "No workspace yet, ask your admin for an invite".
- Sessions: Supabase defaults. "Sign out everywhere" is in Settings > Security.

## [AU-02] Permission matrix

Legend: ✓ allowed, R read-only, – hidden. "Agency" means `agency_admin`, or `agency_engineer` where marked.

| Area / action | Owner | Admin | Operator | Viewer | Agency |
|---|---|---|---|---|---|
| Overview, automations, runs (read) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Turn an automation on/off, edit settings | ✓ | ✓ | – | – | ✓ |
| Deploy/upgrade an automation | – | – | – | – | ✓ |
| Approvals: approve/edit/reject | ✓ | ✓ | ✓ | R | ✓ (logged) |
| WhatsApp inbox: reply, take over, hand back | ✓ | ✓ | ✓ | R | ✓ (logged) |
| Leads, candidates, invoices, prospects: edit | ✓ | ✓ | ✓ | R | ✓ |
| Brain: Ask, briefs, pages, promises, risks | ✓ | ✓ | ✓ | ✓ | company data only |
| Brain: connect personal source (own Gmail) | ✓ | ✓ | ✓ | ✓ | – |
| Brain: connect company source, pause a source | ✓ | ✓ | – | – | ✓ |
| Connections and AI key: add, replace, remove | ✓ | ✓ | – | – | ✓ |
| AI budget: change cap | ✓ | ✓ if plan allows | – | – | ✓ |
| Team: invite or remove operators and viewers | ✓ | ✓ | – | – | ✓ |
| Team: invite, remove or change owners and admins | ✓ | – | – | – | ✓ (admin) |
| Billing page | ✓ | – | – | – | ✓ (admin) |
| Settings: company profile, notifications | ✓ | ✓ | – | – | ✓ |
| Settings: data export and delete requests | ✓ | – | – | – | ✓ (admin) |
| Audit log | ✓ | ✓ | – | – | ✓ |

Rules:
- A tenant must always have at least one owner. Block removing or demoting the last owner.
- Seat limit = plan `seats` + overrides. Pending invites count toward it.
- Agency staff actions in a tenant are always audited with `actor_type='agency'`.

## [AU-03] Invitations

1. An admin or owner enters email + role (Team page). Server action: `requireRole(tenant,'admin')`, then the owner/admin rule check, then the seat check. It creates `invitations` with `token_hash = sha256(token)`, expiring in 7 days, and sends an email via Resend: "<Inviter> invited you to <Tenant> on WeFlow".
2. Link: `/invite/<token>`. If not logged in, sign in (Google or email code) and return. The server verifies the token hash, that it's not expired or revoked, and that **the logged-in email equals the invited email** (case-insensitive). It then creates the membership, sets `accepted_at` and writes the audit log.
3. Resend and revoke from the Team page. A re-invite revokes older pending invites for the same email.
4. Agency creates a tenant's first owner the same way (from `/admin/tenants/<id>`).

## [AU-04] Agency staff and view-as

- `/admin` requires a row in `agency_staff`.
- **View-as**: agency staff open any tenant at `/t/<slug>` and see a red banner "Viewing as WeFlow staff". They can do everything an admin can, except reading personal Brain data (RLS blocks it) and billing for `agency_engineer`. Every write is audited.
- The project lead's account is seeded as `agency_admin` by `supabase/seed.sql` (email from env `SEED_AGENCY_ADMIN_EMAIL`).

## [AU-05] Server authorization helpers (`src/server/auth/*`)

```ts
// session.ts
getSessionUser(): Promise<{ id: string; email: string } | null>
// require-role.ts
type Role = 'owner' | 'admin' | 'operator' | 'viewer';
requireRole(tenantIdOrSlug: string, min: Role): Promise<{ user, tenant, role, isAgency }>
// throws AppError('forbidden', …, 403) or redirects to /login for pages
requireAgency(min?: 'agency_engineer' | 'agency_admin'): Promise<{ user, staffRole }>
```

- Pages: call `requireRole` in the layout of `/t/[slug]` (min viewer). Call it again in each server action with the action's minimum role.
- Never trust a `tenantId` from the client without `requireRole`. Resolve the tenant from the slug in the URL.
- Unit-test the role ranking and the last-owner rule.

## [AU-06] Audit log

- Write with `audit(ctx, action, target, metadata)`, where `ctx` carries tenant, actor and actor type.
- Action names use `area.verb`: `automation.enabled`, `automation.disabled`, `automation.settings_updated`, `automation.deployed`, `approval.approved`, `approval.rejected`, `approval.edited`, `connection.created`, `connection.replaced`, `connection.removed`, `ai.cap_changed`, `member.invited`, `member.removed`, `member.role_changed`, `wa.takeover`, `wa.reply_sent`, `brain.source_added`, `brain.source_paused`, `data.export_requested`, `tenant.view_as`.
- Never put secrets, message bodies or CV text in `metadata`. Use IDs and short labels.
- Owners and admins see the audit log at Settings > Audit (filters: actor, action, date).
