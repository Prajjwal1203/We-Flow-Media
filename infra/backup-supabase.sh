#!/usr/bin/env bash
# Daily (on Supabase Free) or weekly (on Pro) extra copy of production Supabase: database dump and Storage files to Cloudflare R2 ([SC-05]).
# Cron on the VPS (daily while on Supabase Free; weekly "0 2 * * 0" on Pro):  0 2 * * *  /opt/weflow/infra/backup-supabase.sh >> /var/log/weflow-backup.log 2>&1
# Needs: docker, age, rclone with remotes "r2" and "supabase" (Supabase Storage S3 keys), and in infra/.env:
# SUPABASE_PROD_DB_URL (session pooler URL), AGE_RECIPIENT, R2_BUCKET, HEALTH_REPORT_TOKEN, WEFLOW_DOMAIN.
# PG_DUMP_IMAGE must be at least the Supabase server's Postgres major version (Settings > Infrastructure).
set -euo pipefail
cd "$(dirname "$0")"
set -a; . ./.env; set +a
image=${PG_DUMP_IMAGE:-postgres:17}
stamp=$(date -u +%Y%m%dT%H%M%SZ)
out="/tmp/supabase-$stamp.dump.age"
trap 'rm -f "$out"' EXIT

docker run --rm "$image" pg_dump "$SUPABASE_PROD_DB_URL" -Fc --no-owner --no-privileges | age -r "$AGE_RECIPIENT" > "$out"
rclone copyto "$out" "r2:$R2_BUCKET/supabase/db-$stamp.dump.age"
rclone delete --min-age 56d "r2:$R2_BUCKET/supabase/"
rclone sync "supabase:tenant-files" "r2:$R2_BUCKET/storage/tenant-files"

curl -fsS -X POST "https://$WEFLOW_DOMAIN/api/health/backup" \
  -H "Authorization: Bearer $HEALTH_REPORT_TOKEN" -H 'Content-Type: application/json' \
  -d '{"kind":"supabase"}' > /dev/null
echo "$(date -u +%FT%TZ) supabase backup ok"
