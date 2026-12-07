// SPDX-License-Identifier: GPL-3.0-or-later

// Fails when a portal script holds a colour literal or a font-size override outside theme_tokens.gd / ui_theme.gd that
// tools/colour-allowlist.txt does not list (path|literal-or-*|reason). A colour literal is Color(<number>|<string>|-..), Color8(...), a
// named Color.X constant or Color.html/from_*; Color(<expression>, alpha) derives from a token and is fine. A font-size override
// is add_theme_font_size_override. Stale entries (listed but gone) fail too, so the list only shrinks.
// Usage: node tools/colour-guard.mjs [repo-root]
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative, dirname, sep, basename } from 'node:path';
import { fileURLToPath } from 'node:url';

const DIR = 'portal/project';
const HOME = new Set(['theme_tokens.gd', 'ui_theme.gd']); // where the palette and the type scale live
const LITERALS = [
  /\bColor\s*\(\s*[-.\d"']/g,
  /\bColor8\s*\(/g,
  /\bColor\.[A-Za-z_]+/g,
  /\badd_theme_font_size_override\b/g,
];

function walk(p, out) {
  if (statSync(p).isDirectory()) { for (const f of readdirSync(p)) if (!f.startsWith('.')) walk(join(p, f), out); }
  else if (/\.gd$/.test(p)) out.push(p);
  return out;
}

// The literals of one source file: [{line, text}], comments and strings-with-hash left alone (a # inside a quote is rare in .gd here).
export function scan(src) {
  const found = [];
  src.split('\n').forEach((raw, i) => {
    const code = raw.replace(/(^|[^"'])#.*$/, '$1');
    for (const re of LITERALS) {
      for (const m of code.matchAll(new RegExp(re.source, 'g'))) {
        // take the whole call for the listing: up to the closing paren on the line
        const rest = code.slice(m.index);
        const call = /^[A-Za-z0-9_.]+\s*\([^)]*\)/.exec(rest);
        found.push({ line: i + 1, text: (call ? call[0] : m[0]).replace(/\s+/g, ' ') });
      }
    }
  });
  return found;
}

export function guard(root) {
  const allow = new Map();
  for (const l of readFileSync(join(root, 'tools/colour-allowlist.txt'), 'utf8').split('\n')) {
    if (!l.trim() || l.startsWith('#')) continue;
    const [f, lit, ...why] = l.split('|');
    if (!f || !lit || !why.join('|').trim()) return [`allowlist line without a reason: ${l}`];
    allow.set(`${f}|${lit}`, false);
  }
  const errors = [];
  const files = walk(join(root, DIR), []);
  for (const file of files) {
    const name = basename(file);
    const rel = relative(root, file).split(sep).join('/');
    if (HOME.has(name) || /^check_.*\.gd$/.test(name) || rel.includes('/tests/')) continue; // the tests hold the expected values on purpose
    const found = scan(readFileSync(file, 'utf8'));
    const whole = `${rel}|*`;
    if (found.length && allow.has(whole)) { allow.set(whole, true); continue; }
    for (const f of found) {
      const k = `${rel}|${f.text}`;
      if (allow.has(k)) allow.set(k, true);
      else errors.push(`${rel}:${f.line}: ${f.text} (use a token: UITheme.palette()/color(), UITheme.picture(), a theme variation or UITheme.sized(); or allowlist it with a reason in tools/colour-allowlist.txt)`);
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
