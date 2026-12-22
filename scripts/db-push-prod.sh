#!/usr/bin/env bash
# db-push-prod.sh - apply pending migrations to PRODUCTION. The project lead runs this by hand; agents are denied.
# Needs SUPABASE_PROD_DB_URL in your shell (session pooler URL with the database password).
# A production migration can't be undone: read every pending file first.
set -eu
cd "$(dirname "$0")/.."
: "${SUPABASE_PROD_DB_URL:?Set SUPABASE_PROD_DB_URL in your shell first}"
if [ ! -t 0 ]; then echo "Run this yourself in a terminal; it asks for confirmation." >&2; exit 1; fi

echo "Pending migrations on PRODUCTION (dry run):"
supabase db push --db-url "$SUPABASE_PROD_DB_URL" --dry-run
printf '\nType "push to prod" to apply them: '
read -r answer
[ "$answer" = "push to prod" ] || { echo "Cancelled."; exit 1; }
supabase db push --db-url "$SUPABASE_PROD_DB_URL"
echo "Done. Now deploy the code that needs these migrations (/deploy)."
