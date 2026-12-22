---
paths:
  - "supabase/**"
  - "src/server/db/**"
  - "tests/unit/rls*"
---
# Database rules

Spec: DM-01 (principles), DM-08 (access rules), DM-10 (retention), plus the DM-0x section for the tables you touch. Load with `scripts/prd.sh`. The init migration is about 1,150 lines: grep for the table or function, then read only that range.

- Never edit a migration that is already on main. Add `supabase/migrations/YYYYMMDDHHMMSS_<what>.sql`. A hook blocks edits to merged migrations.
- Every tenant table: `tenant_id uuid not null`, an index starting with `tenant_id`, RLS enabled, and one SELECT policy using `is_tenant_member(tenant_id)`, `has_tenant_role(tenant_id, '<role>')` or, for Brain rows, `can_see_row(tenant_id, visibility, owner_user_id)`.
- No INSERT, UPDATE or DELETE policies for `authenticated`. Writes run server-side with the service role inside `src/server/db/repos/*`, after `requireRole()`.
- Every repo function takes `tenantId` first and filters by it, even where RLS would cover it.
- Secrets only through `app_create_secret` / `app_read_secret` / `app_update_secret` / `app_delete_secret`. Never a key or token column.
- SECURITY DEFINER functions: `set search_path = ''`, schema-qualified names, execute revoked from public, anon and authenticated, granted to service_role.
- Backward compatible only: add, backfill, switch the code, and remove in a later migration.
- After a change: `pnpm db:reset`, `pnpm db:types`, update the repos, extend `tests/unit/rls.test.ts`.
- Never `pnpm db:push:prod` (the project lead only), never `supabase db reset --linked`, never edit prod in the Supabase dashboard.
