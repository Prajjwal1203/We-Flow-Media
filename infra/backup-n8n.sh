#!/usr/bin/env bash
# Nightly n8n database backup: pg_dump, gzip, encrypt with age, upload to Cloudflare R2, keep 30 days ([SC-05]).
# Cron on the VPS:  30 1 * * *  /opt/weflow/infra/backup-n8n.sh >> /var/log/weflow-backup.log 2>&1
# Needs: docker, age, rclone with a remote named "r2", and in infra/.env: AGE_RECIPIENT, R2_BUCKET,
# HEALTH_REPORT_TOKEN and WEFLOW_DOMAIN. The age private key stays offline in the password manager.
set -euo pipefail
cd "$(dirname "$0")"
set -a; . ./.env; set +a
stamp=$(date -u +%Y%m%dT%H%M%SZ)
out="/tmp/n8n-$stamp.sql.gz.age"
trap 'rm -f "$out"' EXIT

docker compose exec -T n8n-postgres pg_dump -U n8n -d n8n --no-owner | gzip -9 | age -r "$AGE_RECIPIENT" > "$out"
rclone copyto "$out" "r2:$R2_BUCKET/n8n/n8n-$stamp.sql.gz.age"
rclone delete --min-age 30d "r2:$R2_BUCKET/n8n/"

curl -fsS -X POST "https://$WEFLOW_DOMAIN/api/health/backup" \
  -H "Authorization: Bearer $HEALTH_REPORT_TOKEN" -H 'Content-Type: application/json' \
  -d '{"kind":"n8n"}' > /dev/null
echo "$(date -u +%FT%TZ) n8n backup ok"
