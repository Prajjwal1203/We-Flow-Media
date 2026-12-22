// PostToolUse hook: format the edited file with the repo's Prettier. Never blocks.
// Skips docs (PRD line ranges in INDEX.md must not shift), n8n exports and SQL.
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { isAbsolute, join, relative, resolve } from 'node:path';
import { readInput, root } from './lib.mjs';

const input = readInput();
const file = input.tool_input?.file_path;
if (!file) process.exit(0);

const abs = isAbsolute(file) ? file : resolve(root, file);
const rel = relative(root, abs).split('\\').join('/');
if (rel.startsWith('..') || /^(docs|n8n|supabase)\//.test(rel)) process.exit(0);
if (!/\.(ts|tsx|js|mjs|cjs|json|css|ya?ml)$/.test(rel)) process.exit(0);

const win = process.platform === 'win32';
const bin = join(root, 'node_modules', '.bin', win ? 'prettier.cmd' : 'prettier');
if (!existsSync(bin) || !existsSync(abs)) process.exit(0);

spawnSync(bin, ['--write', '--log-level', 'warn', abs], { cwd: root, timeout: 20000, stdio: 'ignore', shell: win });
process.exit(0);
