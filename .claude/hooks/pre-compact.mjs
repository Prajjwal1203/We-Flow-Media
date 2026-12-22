// PreCompact hook: stdout becomes instructions for the compaction summary.
import { changedFiles, git, readInput } from './lib.mjs';

readInput();
const branch = git('rev-parse', '--abbrev-ref', 'HEAD') || 'unknown';
const changed = changedFiles();

process.stdout.write(`Summarise for continuing work on the WeFlow repo (branch ${branch}). Keep, in this order:
1. The task ID and title, each "Done when" item and whether it is met.
2. Every file created or changed, with its state. Uncommitted now: ${changed.slice(0, 25).join(', ') || 'none'}.
3. Decisions made in this session, with their D-numbers if written to docs/DECISIONS.md.
4. Failing checks with the exact error lines, and what was already tried.
5. The next three concrete steps.
6. Open questions for the project lead.
Drop: PRD text (reload with scripts/prd.sh), file contents (re-read files), long command output, and details of finished tasks.
`);
