#!/usr/bin/env bash
# outline.sh - list the parts of a file with line numbers, so you Read only the part you need.
#   scripts/outline.sh src/server/ai/gateway.ts           functions, classes, types, consts, default export
#   scripts/outline.sh supabase/migrations/<file>.sql     tables, functions, policies, indexes, views
#   scripts/outline.sh docs/runbooks/restore.md           headings
# Then Read the file with offset = the line number and a small limit (or sed -n 'A,Bp').
set -eu
[ $# -ge 1 ] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
for f in "$@"; do
  if [ ! -f "$f" ]; then echo "outline.sh: $f not found" >&2; continue; fi
  echo "== $f ($(wc -l < "$f" | tr -d ' ') lines)"
  case "$f" in
    *.ts | *.tsx | *.js | *.mjs | *.cjs)
      grep -nE -e '^(export[[:space:]]+(default[[:space:]]+)?)?((async[[:space:]]+)?function|class|interface|type|enum|const|let)[[:space:]]+[A-Za-z_$]' \
        -e '^export[[:space:]]+default[[:space:]]' -e '^export[[:space:]]+\{' "$f" | cut -c1-150 || true ;;
    *.sql)
      grep -niE '^[[:space:]]*(create|alter)[[:space:]]+(or[[:space:]]+replace[[:space:]]+)?(unique[[:space:]]+)?(table|function|policy|index|view|materialized view|trigger|type|extension|schema)' "$f" | cut -c1-150 || true ;;
    *.md)
      grep -nE '^#{1,4} ' "$f" || true ;;
    *.json)
      grep -nE '^  "[^"]+":' "$f" | cut -c1-150 || true ;;
    *.yml | *.yaml)
      grep -nE '^[A-Za-z_][A-Za-z0-9_-]*:' "$f" || true ;;
    *)
      grep -nE '^[^[:space:]#]' "$f" | head -60 | cut -c1-150 || true ;;
  esac
done
