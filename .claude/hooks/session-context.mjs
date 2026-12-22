// SessionStart hook: hand Claude the short handoff note and git state, nothing more.
// Plain stdout from a SessionStart hook is added to Claude's context.
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { changedFiles, git, readInput, root } from './lib.mjs';

const { source = 'startup' } = readInput();
const out = [];
const branch = git('rev-parse', '--abbrev-ref', 'HEAD') || 'unknown';
out.push(`WeFlow session (${source}). Branch: ${branch}.`);

const changed = changedFiles();
if (changed.length) {
  const shown = changed.slice(0, 12).join(', ');
  out.push(`Uncommitted: ${changed.length} file(s): ${shown}${changed.length > 12 ? ', ...' : ''}`);
}

const progress = join(root, 'docs', 'PROGRESS.md');
if (existsSync(progress)) {
  const text = readFileSync(progress, 'utf8').split('\n').slice(0, 80).join('\n').slice(0, 6000);
  out.push('', '--- docs/PROGRESS.md ---', text.trim(), '--- end ---');
}

out.push(
  '',
  'Context rules: load PRD sections with scripts/prd.sh <ID>, never whole PRD files.',
  'Send wide searches and long reads to a subagent. Run /checkpoint before /compact and at the end of every task.',
);
if (source === 'compact') {
  out.push('Context was just compacted: reload the current task\'s PRD sections with scripts/prd.sh and re-read files before editing them.');
}
process.stdout.write(out.join('\n') + '\n');
