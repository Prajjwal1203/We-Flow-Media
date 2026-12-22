// Small helpers shared by the WeFlow Claude Code hooks. No dependencies.
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

export const root = process.env.CLAUDE_PROJECT_DIR || process.cwd();

export function readInput() {
  try {
    return JSON.parse(readFileSync(0, 'utf8') || '{}');
  } catch {
    return {};
  }
}

export function git(...args) {
  try {
    return execFileSync('git', args, {
      cwd: root,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 5000,
    }).trim();
  } catch {
    return '';
  }
}

export function changedFiles() {
  const tracked = git('diff', '--name-only', 'HEAD');
  const untracked = git('ls-files', '--others', '--exclude-standard');
  return [...new Set([...tracked.split('\n'), ...untracked.split('\n')].filter(Boolean))];
}
