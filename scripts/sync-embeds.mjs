#!/usr/bin/env node
// Keeps files that are embedded in the PRD identical to the real files.
// An embed in a docs/prd/*.md file looks like this (a fence of four or more backticks):
//   <!-- embed: .claude/agents/db-engineer.md -->
//   ````markdown
//   ...file content...
//   ````
// node scripts/sync-embeds.mjs          rewrite every embed from its file, then run scripts/prd.sh --index
// node scripts/sync-embeds.mjs --check  exit 1 if any embed differs from its file (CI)
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, extname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const prdDir = join(root, 'docs', 'prd');
const check = process.argv.includes('--check');
const LANG = { '.md': 'markdown', '.mjs': 'js', '.js': 'js', '.ts': 'ts', '.json': 'json', '.sh': 'bash', '.yaml': 'yaml', '.yml': 'yaml' };
const EMBED = /<!-- embed: (\S+) -->\n(`{4,})[a-z]*\n[\s\S]*?\n\2\n/g;

const stale = [];
const missing = [];
for (const name of readdirSync(prdDir).filter((f) => /^\d\d-.*\.md$/.test(f)).sort()) {
  const path = join(prdDir, name);
  const text = readFileSync(path, 'utf8');
  const next = text.replace(EMBED, (whole, rel, fence) => {
    const file = join(root, rel);
    if (!existsSync(file)) {
      missing.push(`${name}: ${rel}`);
      return whole;
    }
    const body = readFileSync(file, 'utf8').replace(/\n+$/, '');
    if (body.split('\n').some((line) => line.startsWith(fence))) throw new Error(`${rel} contains a ${fence} line; use a longer fence`);
    const fresh = `<!-- embed: ${rel} -->\n${fence}${LANG[extname(rel)] ?? ''}\n${body}\n${fence}\n`;
    if (fresh !== whole) stale.push(`${name}: ${rel}`);
    return fresh;
  });
  if (!check && next !== text) writeFileSync(path, next);
}

if (missing.length) console.error(`Embedded files not found:\n${missing.join('\n')}`);
if (check) {
  if (stale.length) console.error(`PRD copies out of date (run node scripts/sync-embeds.mjs):\n${stale.join('\n')}`);
  else console.log('PRD embeds match their files.');
  process.exit(stale.length || missing.length ? 1 : 0);
}
console.log(`Updated ${stale.length} embed(s).${stale.length ? ' Now run scripts/prd.sh --index.' : ''}`);
process.exit(missing.length ? 1 : 0);
