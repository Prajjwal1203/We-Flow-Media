---
name: checkpoint
description: Save the working state to docs/PROGRESS.md (plus DECISIONS.md and CODEMAP.md when needed) so work survives /clear, compaction or a crash. Use at the end of every task, before /compact, before stopping, and once the context is about 60% full.
---
# Checkpoint

Write the state so a fresh session can carry on with nothing else. Be terse: facts, paths, IDs, no story.

1. Rewrite docs/PROGRESS.md in exactly this shape, under 60 lines:

```
# Progress
Updated: <YYYY-MM-DD HH:MM> IST · Branch: <branch> · Milestone: <M0-M6>

## Current task
T-033 Lead responder automation · in progress | done | blocked
Next step: <one concrete action, with the file path>

## Done in this task
- <step> (<short sha> or uncommitted)

## Files in play
- <path>: <state in a few words>

## Checks
typecheck ✓ · lint ✓ · unit ✓ (212) · e2e not run · eval n/a

## Questions for the project lead
- none

## Follow-ups
- <deferred item> (belongs to T-0xx)

## Recent tasks
- T-032 Approvals · done · PR #31
```

   Keep only the last 5 recent tasks; git history has the rest.
2. For each choice the PRD didn't settle, append one line to docs/DECISIONS.md:
   `D<next number> (<YYYY-MM-DD>, T-033): <decision>. Why: <reason>. [<PRD IDs>]`
   Never edit or delete an old line. To change one, add a new line that says "Replaces D12".
3. New folder or module with its own job: add or fix its line in docs/CODEMAP.md as `<path>: <what lives there> [<PRD ID>]`.
4. A PRD section that turned out wrong or incomplete goes under "Questions for the project lead". Don't silently build something different.
5. Reply with the "Current task" block only. Commit only where the task flow says so ([BP-00] step 5).
