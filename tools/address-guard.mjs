// SPDX-License-Identifier: GPL-3.0-or-later

import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative, dirname, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const LITERAL = /0x0[238][0-9a-f]{6}\b/gi;

function walk(p, out) {
  if (statSync(p).isDirectory()) { for (const f of readdirSync(p)) walk(join(p, f), out); }
  else if (/\.(lua|mjs|js)$/.test(p)) out.push(p);
  return out;
}

export function guard(root) {
  const allow = new Map();
  for (const l of readFileSync(join(root, 'tools/address-allowlist.txt'), 'utf8').split('\n')) {
    if (!l.trim() || l.startsWith('#')) continue;
    const [f, lit, ...why] = l.split('|');
    if (!f || !lit || !why.join('|').trim()) return [`allowlist line without a reason: ${l}`];
    allow.set(`${f}|${lit.toLowerCase()}`, false);
  }
  const errors = [];
  const files = [...walk(join(root, 'lua/lib'), []), join(root, 'lua/coop_main.lua'), ...walk(join(root, 'harness'), [])];
  for (const file of files) {
    const rel = relative(root, file).split(sep).join('/');
    for (const m of new Set((readFileSync(file, 'utf8').match(LITERAL) || []).map((s) => s.toLowerCase()))) {
      const k = `${rel}|${m}`;
      if (allow.has(k)) allow.set(k, true);
      else errors.push(`${rel}: new hard-coded address ${m} (put it in the per-ROM data through port-syms, or allowlist it with a reason in tools/address-allowlist.txt)`);
    }
  }
  for (const [k, used] of allow) if (!used) errors.push(`allowlist entry no longer in the code (delete it): ${k}`);
  return errors;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const errors = guard(process.argv[2] || join(dirname(fileURLToPath(import.meta.url)), '..'));
  for (const e of errors) console.log('FAIL', e);
  process.exit(errors.length ? 1 : 0);
}
