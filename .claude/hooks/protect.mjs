// PreToolUse hook for file tools. Exit code 2 blocks the call and shows stderr to Claude.
// 1. Secrets files: .env and its variants (except *.example), infra/n8n.env, keys.
// 2. Migrations already on main: never edit them, add a new migration instead.
//    Exception for T-002 only, before anything was pushed: start Claude with WEFLOW_ALLOW_MIGRATION_EDIT=1.
import { existsSync } from 'node:fs';
import { basename, isAbsolute, relative, resolve } from 'node:path';
import { git, readInput, root } from './lib.mjs';

const input = readInput();
const params = input.tool_input || {};
const file = params.file_path || params.notebook_path || params.path;
if (!file) process.exit(0);

const abs = isAbsolute(file) ? file : resolve(root, file);
const rel = relative(root, abs).split('\\').join('/');
const name = basename(abs);

const isExample = name.endsWith('.example');
const isSecretFile =
  (!isExample && /^\.env(\..+)?$/.test(name)) ||
  rel === 'infra/n8n.env' ||
  /\.(pem|p12|key)$/.test(name) ||
  /^id_(rsa|ed25519)/.test(name);

if (isSecretFile) {
  process.stderr.write(
    `Blocked: ${rel} holds secrets. Agents never read or write secret files. ` +
      'Variable names live in .env.example; ask the project lead to set values.\n',
  );
  process.exit(2);
}

const editing = ['Edit', 'Write', 'MultiEdit', 'NotebookEdit'].includes(input.tool_name);
const allowEdit = process.env.WEFLOW_ALLOW_MIGRATION_EDIT === '1';
if (editing && !allowEdit && rel.startsWith('supabase/migrations/') && existsSync(abs)) {
  const onMain = ['origin/main', 'main'].some((ref) => git('cat-file', '-t', `${ref}:${rel}`) === 'blob');
  if (onMain) {
    process.stderr.write(
      `Blocked: ${rel} is already on main and may be applied to dev or prod. ` +
        'Never edit an applied migration. Add a new file in supabase/migrations/ instead.\n',
    );
    process.exit(2);
  }
}
process.exit(0);
