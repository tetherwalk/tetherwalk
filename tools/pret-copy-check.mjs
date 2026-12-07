#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { readFileSync, readdirSync, existsSync, statSync } from 'node:fs';
import { join, relative, dirname, resolve } from 'node:path';
import { homedir } from 'node:os';
import { fileURLToPath } from 'node:url';

export const MAX_LINES = 5;    // today: 0 after the allow-list (12 raw trivial lines, all allow-listed); small margin for a stray trivial line
export const MAX_BLOCKS = 0;   // any block of 5+ identical lines fails, unless allow-listed lines break it

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');

// Strips comments (state carried across lines for /* */) and collapses whitespace. Returns the normalised code of each line.
export function normalise(text) {
  const out = [];
  let inBlock = false;
  for (const raw of text.split(/\r?\n/)) {
    let s = '', i = 0, q = null;
    while (i < raw.length) {
      const c = raw[i], d = raw[i + 1];
      if (inBlock) { if (c === '*' && d === '/') { inBlock = false; i += 2; s += ' '; } else i++; continue; }
      if (q) { s += c; if (c === '\\') { s += d ?? ''; i += 2; continue; } if (c === q) q = null; i++; continue; }
      if (c === '"' || c === "'") { q = c; s += c; i++; continue; }
      if (c === '/' && d === '*') { inBlock = true; i += 2; continue; }
      if (c === '/' && d === '/') break;
      s += c; i++;
    }
    out.push(s.replace(/\s+/g, ' ').trim());
  }
  return out;
}

export function parseAllow(text) {
  const entries = [];
  text.split(/\r?\n/).forEach((l, n) => {
    if (!l.trim() || l.trimStart().startsWith('#')) return;
    const k = l.lastIndexOf(' | ');
    const reason = k < 0 ? '' : l.slice(k + 3).trim();
    if (!reason) throw new Error(`allow-list line ${n + 1}: every entry needs a reason ("<line> | <reason>")`);
    const pat = l.slice(0, k).trim();
    entries.push(pat.startsWith('re:') ? { re: new RegExp(pat.slice(3)), reason } : { text: pat.replace(/\s+/g, ' '), reason });
  });
  return (line) => entries.some((e) => (e.re ? e.re.test(line) : e.text === line));
}

function walk(dir, exts, out = []) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (e.name === '.git') continue;
    const p = join(dir, e.name);
    if (e.isDirectory()) walk(p, exts, out);
    else if (exts.some((x) => e.name.endsWith(x))) out.push(p);
  }
  return out;
}

// code lines of a file: [{ n: line number, s: normalised text }] with blank/comment-only lines dropped
const codeLines = (text) => normalise(text).map((s, i) => ({ n: i + 1, s })).filter((l) => l.s);

// opts: { patchesDir, sources: {name: dir}, allowed, minLen, block, allowMissing }
export function check(opts) {
  const { patchesDir, sources, allowed = () => false, minLen = 30, block = 5, allowMissing = false } = opts;
  const log = [];
  const present = Object.entries(sources).filter(([name, dir]) => {
    if (dir && existsSync(dir)) return true;
    log.push(`SKIP ${name}: source tree not found (${dir || 'no path'})`);
    return false;
  });
  if (!present.length && !allowMissing) return { error: 'no source tree found; refusing to pass silently (use --allow-missing)', log };
  const patchFiles = existsSync(patchesDir) ? walk(patchesDir, ['.c']).sort() : [];
  const P = patchFiles.map((f) => ({ file: relative(patchesDir, f).split('\\').join('/'), lines: codeLines(readFileSync(f, 'utf8')) }));
  const wanted = new Map(); // long, non-allowed normalised line -> true
  for (const p of P) for (const l of p.lines) if (l.s.length >= minLen && !allowed(l.s)) wanted.set(l.s, true);
  const res = { log, sources: {}, files: {}, total: { lines: 0, blocks: 0 }, blocks: [], skipped: Object.keys(sources).filter((n) => !present.some(([m]) => m === n)) };
  for (const p of P) res.files[p.file] = { lines: 0, blocks: 0 };
  const matchedLines = new Set(); // "file\0index" of patch lines matching any source (counted once, whatever the number of sources)
  for (const [name, dir] of present) {
    const srcFiles = walk(dir, ['.c', '.h', '.inc']).sort();
    const sres = { files: srcFiles.length, lines: 0, blocks: 0 };
    res.sources[name] = sres;
    const hit = new Set(); // patch lines matching this source
    for (const sf of srcFiles) {
      const S = codeLines(readFileSync(sf, 'utf8'));
      const idx = new Map();
      for (let j = 0; j < S.length; j++) if (wanted.has(S[j].s)) { let a = idx.get(S[j].s); if (!a) idx.set(S[j].s, a = []); a.push(j); }
      if (!idx.size) continue;
      const srel = relative(dir, sf).split('\\').join('/');
      for (const p of P) {
        const L = p.lines;
        for (let i = 0; i < L.length; i++) {
          const js = idx.get(L[i].s);
          if (!js) continue;
          hit.add(`${p.file}\0${i}`);
          for (const j of js) {
            if (i > 0 && j > 0 && L[i - 1].s === S[j - 1].s) continue; // not the start of the run
            let k = 0, long = 0;
            while (i + k < L.length && j + k < S.length && L[i + k].s === S[j + k].s) { if (L[i + k].s.length >= minLen && !allowed(L[i + k].s)) long++; k++; }
            if (k >= block && long >= 3) {
              res.blocks.push({ source: name, patch: `${p.file}:${L[i].n}-${L[i + k - 1].n}`, src: `${srel}:${S[j].n}-${S[j + k - 1].n}`, lines: k });
              sres.blocks++; res.files[p.file].blocks++; res.total.blocks++;
            }
          }
        }
      }
    }
    sres.lines = hit.size;
    for (const h of hit) matchedLines.add(h);
  }
  for (const h of matchedLines) res.files[h.split('\0')[0]].lines++;
  res.matched = [...matchedLines].map((h) => { const [f, i] = h.split('\0'); const l = P.find((p) => p.file === f).lines[+i]; return `${f}:${l.n}: ${l.s}`; }).sort();
  res.total.lines = matchedLines.size;
  res.patchLines = P.reduce((n, p) => n + p.lines.filter((l) => l.s.length >= minLen).length, 0);
  return res;
}

function main(argv) {
  const o = { patches: join(ROOT, 'patches'), allow: join(ROOT, 'tools', 'pret-copy-allow.txt'), maxLines: MAX_LINES, maxBlocks: MAX_BLOCKS, minLen: 30, block: 5, allowMissing: false, quiet: false, list: false, src: {} };
  const pret = process.env.PRET_DIR || join(homedir(), '.cache', 'pret');
  o.src = { emerald: join(pret, 'master'), firered: join(pret, 'pokefirered'), expansion: process.env.EXPANSION_DIR || join(homedir(), '.cache', 'coop-expansion', 'v1.9.2') };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i], v = () => argv[++i];
    if (a === '--patches') o.patches = v(); else if (a === '--allow') o.allow = v();
    else if (a === '--max-lines') o.maxLines = +v(); else if (a === '--max-blocks') o.maxBlocks = +v();
    else if (a === '--min-len') o.minLen = +v(); else if (a === '--block') o.block = +v();
    else if (a === '--allow-missing') o.allowMissing = true; else if (a === '--quiet') o.quiet = true; else if (a === '--list') o.list = true;
    else if (a === '--source') { const [n, d] = v().split('='); o.src[n] = d; }
    else { console.error(`unknown argument ${a}`); return 2; }
  }
  let allowed;
  try { allowed = existsSync(o.allow) ? parseAllow(readFileSync(o.allow, 'utf8')) : () => false; } catch (e) { console.error(`pret-copy-check: ${e.message}`); return 2; }
  const r = check({ patchesDir: o.patches, sources: o.src, allowed, minLen: o.minLen, block: o.block, allowMissing: o.allowMissing });
  for (const l of r.log) console.log(l);
  if (r.error) { console.error(`pret-copy-check: ${r.error}`); return 2; }
  if (!o.quiet) {
    console.log(`patches: ${Object.keys(r.files).length} files, ${r.patchLines} lines of ${o.minLen}+ characters`);
    for (const [f, c] of Object.entries(r.files)) console.log(`  ${f}: ${c.lines} matching lines, ${c.blocks} blocks`);
    for (const [n, s] of Object.entries(r.sources)) console.log(`source ${n}: ${s.files} files, ${s.lines} matching lines, ${s.blocks} blocks`);
    if (o.list) for (const m of r.matched) console.log(`LINE patches/${m}`);
    for (const b of r.blocks) console.log(`BLOCK (${b.lines} lines) ${b.source}: patches/${b.patch}  <->  ${b.src}`);
  }
  console.log(`total: ${r.total.lines} matching lines (max ${o.maxLines}), ${r.total.blocks} blocks (max ${o.maxBlocks})${r.skipped.length ? `, skipped: ${r.skipped.join(', ')}` : ''}`);
  if (r.total.lines > o.maxLines || r.total.blocks > o.maxBlocks) { console.error('FAIL: copied code above the threshold (see tools/pret-copy-check.mjs header)'); return 1; }
  return 0;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
