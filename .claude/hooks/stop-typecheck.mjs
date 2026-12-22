// Stop hook: if TypeScript files changed and `pnpm typecheck` fails, keep Claude working once.
// Exit code 2 keeps Claude going and shows stderr to it. `stop_hook_active` prevents loops.
// Set WEFLOW_SKIP_STOP_TYPECHECK=1 to turn it off for a session.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { changedFiles, git, readInput, root } from './lib.mjs';

const input = readInput();
if (input.stop_hook_active || process.env.WEFLOW_SKIP_STOP_TYPECHECK === '1') process.exit(0);
if (!existsSync(join(root, 'node_modules', '.bin', 'tsc'))) process.exit(0); // repo not scaffolded yet

const tsFiles = changedFiles().filter((f) => /\.(ts|tsx)$/.test(f));
if (tsFiles.length === 0) process.exit(0);

// Skip when exactly these changes already passed.
const hash = createHash('sha1');
hash.update(git('diff', 'HEAD', '--', '*.ts', '*.tsx'));
for (const f of tsFiles) {
  try {
    const s = statSync(join(root, f));
    hash.update(`${f}:${s.size}:${s.mtimeMs}`);
  } catch {
    hash.update(`${f}:deleted`);
  }
}
const fingerprint = hash.digest('hex');
const cacheDir = join(root, 'node_modules', '.cache', 'weflow');
const cacheFile = join(cacheDir, 'stop-typecheck.json');
try {
  if (JSON.parse(readFileSync(cacheFile, 'utf8')).pass === fingerprint) process.exit(0);
} catch {}

const win = process.platform === 'win32';
const run = spawnSync('pnpm', ['-s', 'typecheck'], { cwd: root, encoding: 'utf8', timeout: 180000, shell: win });
if (run.error || run.status === null) process.exit(0); // pnpm missing or timed out: don't block

if (run.status === 0) {
  mkdirSync(cacheDir, { recursive: true });
  writeFileSync(cacheFile, JSON.stringify({ pass: fingerprint }));
  process.exit(0);
}

const lines = `${run.stdout}\n${run.stderr}`.split('\n').filter((l) => /error TS\d+/.test(l));
const shown = (lines.length ? lines : `${run.stdout}\n${run.stderr}`.split('\n')).slice(0, 25).join('\n');
const count = lines.length === 1 ? '1 error' : `${lines.length || 'some'} errors`;
process.stderr.write(
  `pnpm typecheck fails after your changes (${count}). ` +
    `Fix them before finishing, or say why they are expected:\n${shown}\n`,
);
process.exit(2);
