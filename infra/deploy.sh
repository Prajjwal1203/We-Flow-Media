#!/usr/bin/env bash
# deploy.sh - deploy a commit of main to the VPS with a health check and automatic rollback ([SC-07]).
#   infra/deploy.sh --check [sha]                  show the sha running now and migrations added since; changes nothing
#   infra/deploy.sh <sha> [--migrations-applied]   deploy; refuses new migrations until the project lead has applied them
# Runs on the project lead's machine. Needs infra/deploy.conf (copy deploy.conf.example): WEFLOW_SSH, WEFLOW_DIR, WEFLOW_DOMAIN.
# Images are tagged by sha, so a rollback restarts the previous images without rebuilding.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f infra/deploy.conf ] || { echo "Missing infra/deploy.conf (copy infra/deploy.conf.example)" >&2; exit 1; }
. infra/deploy.conf
: "${WEFLOW_SSH:?set WEFLOW_SSH in infra/deploy.conf}" "${WEFLOW_DIR:?set WEFLOW_DIR}" "${WEFLOW_DOMAIN:?set WEFLOW_DOMAIN}"

check=0; applied=0; target=""
for arg in "$@"; do
  case "$arg" in
    --check) check=1 ;;
    --migrations-applied) applied=1 ;;
    -*) echo "Unknown option $arg" >&2; exit 2 ;;
    *) target=$arg ;;
  esac
done

git fetch --quiet origin
sha=$(git rev-parse --verify "${target:-origin/main}^{commit}")
git merge-base --is-ancestor "$sha" origin/main || { echo "$sha is not on origin/main" >&2; exit 1; }
running=$(ssh "$WEFLOW_SSH" "cat '$WEFLOW_DIR/.deployed-sha' 2>/dev/null || true")

if [ -n "$running" ]; then
  migrations=$(git diff --name-only --diff-filter=A "$running" "$sha" -- supabase/migrations/)
else
  migrations=$(git ls-tree -r --name-only "$sha" -- supabase/migrations/)
fi

echo "Running now: ${running:-nothing deployed yet}"
echo "Target:      $sha"
if [ -n "$migrations" ]; then echo "New migrations:"; printf '  %s\n' $migrations; else echo "New migrations: none"; fi
[ $check -eq 1 ] && exit 0

if [ -n "$migrations" ] && [ $applied -eq 0 ]; then
  echo "Apply these first: the project lead runs pnpm db:push:prod, then rerun with --migrations-applied." >&2
  exit 3
fi
[ "$sha" = "$running" ] && { echo "Already running $sha."; exit 0; }

ssh "$WEFLOW_SSH" bash -s -- "$WEFLOW_DIR" "$sha" "${running:-}" <<'REMOTE'
set -euo pipefail
dir=$1; sha=$2; prev=$3
cd "$dir"
git fetch --quiet origin
git checkout --quiet --detach "$sha"
cd infra
export GIT_SHA=$sha
docker compose build web worker
docker compose up -d web worker

healthy() {
  docker compose exec -T web node -e "fetch('http://localhost:3000/api/health').then(async r=>{const j=await r.json();process.exit(r.ok&&j.version===process.env.GIT_SHA?0:1)}).catch(()=>process.exit(1))"
}
for i in $(seq 1 36); do
  if healthy; then
    echo "$sha" > "$dir/.deployed-sha"
    docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^weflow-(web|worker):' \
      | grep -v -e ":$sha\$" -e ":${prev:-none}\$" | xargs -r docker rmi >/dev/null 2>&1 || true
    echo "Deployed $sha"
    exit 0
  fi
  sleep 5
done

echo "Health check failed for $sha." >&2
if [ -n "$prev" ]; then
  echo "Rolling back to $prev." >&2
  cd "$dir" && git checkout --quiet --detach "$prev" && cd infra
  GIT_SHA=$prev docker compose up -d web worker
fi
exit 1
REMOTE
