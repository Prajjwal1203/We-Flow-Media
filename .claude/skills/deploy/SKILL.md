---
name: deploy
description: Ship a commit of main to the production VPS with preflight checks, migration hand-off and automatic rollback. Only the project lead starts this, by typing /deploy.
disable-model-invocation: true
argument-hint: "[git sha, default origin/main]"
---
# Deploy to production

The project lead typed /deploy. That approves this one deploy. Claude never applies production database migrations.

1. Preflight, locally:
   - `git fetch origin`. The sha is `$ARGUMENTS`, or `origin/main` if empty. It must be on main, and CI must be green for it (ask the project lead if you can't see CI).
   - `pnpm install --frozen-lockfile && pnpm typecheck && pnpm lint && pnpm test && pnpm build`.
2. Run `infra/deploy.sh --check <sha>`. It changes nothing: it prints the sha now running and the migration files added since then. If it lists any:
   - Show the project lead one line per migration, and confirm each is backward compatible with the code now running ([SC-07]).
   - Stop and ask the project lead to run `pnpm db:push:prod` in their own terminal. Continue only after the project lead says it's done.
3. Run `infra/deploy.sh <sha>`, adding `--migrations-applied` if step 2 listed migrations (the script refuses to deploy pending migrations without it). Claude Code asks the project lead to approve the command. The script builds web and worker on the VPS, restarts them, waits for /api/health and rolls back by itself if health fails.
4. Verify: `infra/deploy.sh --check <sha>` now shows the new sha running; /api/health shows the new `version` and every part ok; the admin Health page is green; no new Sentry errors in 10 minutes (ask the project lead if you can't see Sentry). If templates changed, remind the project lead to run "Upgrade all to vN" in /admin/templates, one tenant first.
5. Report in 5 lines at most: sha, migrations, health, rollback if any, follow-ups. Add the deploy under "Recent tasks" in docs/PROGRESS.md.

If any step fails, stop and report. Don't work around a failing check, and don't retry a rolled-back deploy until the cause is fixed in a pull request.
