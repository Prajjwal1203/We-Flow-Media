---
paths:
  - "docs/**"
---
# PRD and docs rules

- PRD headings are `## [ID] Title`. Never renumber or reuse an ID. New sections go at the end of their chapter with the next free number.
- After any edit in docs/prd/, run `scripts/prd.sh --index` so INDEX.md line ranges stay right.
- Change the PRD only when the project lead agrees or a task says so, and say which IDs changed in the pull request.
- docs/PROGRESS.md stays under 60 lines (use the `checkpoint` skill). docs/DECISIONS.md is append-only. docs/CODEMAP.md has one line per folder or module.
