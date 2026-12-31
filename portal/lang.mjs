// SPDX-License-Identifier: GPL-3.0-or-later

// The portal's string table tooling.
//   node portal/lang.mjs extract   rewrites project/lang/en.json: every English key, in source order, found in the GDScript
//   node portal/lang.mjs check     checks the table of every language against it (exit 1 on any problem); check.mjs ui runs it
// A key is the English text itself. It reaches the table in two ways: a literal passed to Lang.t("...") in any project/*.gd, and
// the texts of the data catalogs (labels, descriptions, value names ...), which are displayed through Lang.t(e.label) and so never
// appear as a literal argument. DATA_FILES and CONSTS say where those live. the UI checks (tests/ui/) close the loop at run time: every key
// a screen actually asks for must be in en.json (a dynamic text this scan missed fails there).
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { literals } from './gdlex.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url))), 'project');
export const LANG_DIR = join(PROJECT, 'lang');
export const CODES = ['es', 'fr', 'de', 'it', 'ru', 'pt', 'pl', 'tr', 'id', 'ko']; // every language but English, as lang.gd's CODES

// Files that are not shipped UI: checks, benches, tools
const SKIP = /^(check_|bench_|dump_|reach_probe|relay)/;
// Files whose catalogs hold texts shown through a variable
const DATA_FILES = ['settings.gd', 'obs_prefs.gd', 'extras_prefs.gd', 'sound_prefs.gd', 'overlay_prefs.gd', 'stream_prefs.gd', 'touch_prefs.gd', 'partner_prefs.gd', 'gamepad.gd', 'profiles.gd', 'video_prefs.gd', 'audio_prefs.gd', 'ui_prefs.gd', 'voice_prefs.gd'];
// Dictionary keys whose value is a text
const TEXT_KEYS = ['label', 'desc', 'name', 'heading', 'unit', 'zero', 'title', 'credit'];
// Constants whose every string (dictionary keys excepted) is a text shown through Lang.t(variable)
const CONSTS = {
  'obs_prefs.gd': ['LABELS'],
  'route_guide_data.gd': ['LABELS'],
  'extras_prefs.gd': ['SIGNALS'],
  'gamepad.gd': ['BUTTON_NAMES', 'AXIS_NAMES'],
  'settings_screen.gd': ['PAGE_TOUCH', 'PAGE_CONTROLLER', 'PAGE_PARTNER', 'PAGE_OVERLAYS', 'PAGE_EXTRAS', 'PAGE_SOUND', 'PAGE_OBS', 'PAGE_ABOUT', 'MIXED_LANGUAGE_NOTE', 'MACHINE_NOTE'],
  'settings.gd': ['PAGE_COMMON', 'PAGE_CONVENIENCE', 'PAGE_CHEATS', 'CHEAT_PHRASE', 'CHEAT_WARNING', 'WHY'],
  'profiles.gd': ['NAMES_NOTE', 'PREF_PAGES'],
  'overlay_editor.gd': ['TEXTS'],
  'saves_screen.gd': ['MONTHS'],
  'tutorial.gd': ['DISCLAIMER_USE', 'DISCLAIMER_AFFILIATION'],
  'voice_prefs.gd': ['PRIVACY', 'MIC_CARD'],
  'sound_prefs.gd': ['PHONE_WORDS'],
};
// Texts built at run time from something that is not a literal (kept here so the scan knows them)
const EXTRA = ['Landscape', 'Portrait', 'Rules', 'My game', 'General', 'Controls', 'Picture and sound', 'On screen', 'Accessibility', 'Streaming', 'Network', 'Help and about', 'Basic', 'Advanced'];

// The controllers split out of the big screens live in these subfolders; their path (relative to project/) is the file name
const SUBDIRS = ['screens', 'settings', 'local'];

function files() {
  const top = readdirSync(PROJECT).filter((f) => f.endsWith('.gd') && f !== 'lang.gd' && !SKIP.test(f)).sort();
  const sub = SUBDIRS.flatMap((d) => (existsSync(join(PROJECT, d)) ? readdirSync(join(PROJECT, d)).filter((f) => f.endsWith('.gd') && !SKIP.test(f)).sort().map((f) => `${d}/${f}`) : []));
  return top.concat(sub);
}

// Index of the bracket that closes the one at `open`, skipping strings and comments
function closer(src, open) {
  const pair = { '[': ']', '{': '}', '(': ')' }[src[open]];
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    const c = src[i];
    if (c === '"') { i++; while (i < src.length && src[i] !== '"') i += src[i] === '\\' ? 2 : 1; continue; }
    if (c === "'") { i++; while (i < src.length && src[i] !== "'") i += src[i] === '\\' ? 2 : 1; continue; }
    if (c === '#') { while (i < src.length && src[i] !== '\n') i++; continue; }
    if (c === src[open]) depth++;
    else if (c === pair && --depth === 0) return i;
  }
  return src.length;
}

function isKey(src, lit) { // a dictionary key: followed by ':'
  return /^\s*:/.test(src.slice(lit.end, lit.end + 8));
}

export function scan() {
  const keys = [];
  const seen = new Set();
  const add = (v, where) => {
    if (v.trim() === '' || !/[A-Za-z]/.test(v) || seen.has(v)) return;
    seen.add(v);
    keys.push({ key: v, where });
  };
  for (const f of files()) {
    const src = readFileSync(join(PROJECT, f), 'utf8');
    const lits = literals(src, f);
    const ln = (pos) => src.slice(0, pos).split('\n').length;
    // 1. Lang.t("literal"), also through load("res://lang.gd").t("literal") where a static function cannot hold the constant
    for (const l of lits) {
      if (/(?:Lang|lang\.gd"\))\.t\(\s*$/.test(src.slice(Math.max(0, l.start - 20), l.start))) add(l.value, `${f}:${ln(l.start)}`);
    }
    // 2. constants
    for (const name of CONSTS[f] ?? []) {
      const m = new RegExp(`^const ${name}\\b[^=\\n]*=\\s*`, 'm').exec(src);
      if (!m) { console.error(`lang: ${f} has no const ${name}`); process.exitCode = 1; continue; }
      const from = m.index + m[0].length;
      const to = '[{'.includes(src[from]) ? closer(src, from) : src.indexOf('\n', from);
      for (const l of lits) if (l.start >= from && l.end <= to + 1 && !isKey(src, l)) add(l.value, `${f}:${ln(l.start)}`);
    }
    // 3. catalog texts
    if (DATA_FILES.includes(f)) {
      for (const l of lits) {
        const pre = src.slice(src.lastIndexOf('\n', l.start - 1) + 1, l.start);
        const byKey = new RegExp(`"(?:${TEXT_KEYS.join('|')})":\\s*$`).test(pre) || (new RegExp(`"(?:${TEXT_KEYS.join('|')})":\\s*$`).test(src.slice(Math.max(0, l.start - 40), l.start)));
        const second = /\[\s*(?:"[^"]*"|-?[\d.]+|true|false)\s*,\s*$/.test(pre) && /^\s*\]/.test(src.slice(l.end, l.end + 4));
        if (byKey || second) add(l.value, `${f}:${ln(l.start)}`);
      }
      // the honor lists of the named challenges: arrays of texts
      for (const m of src.matchAll(/"honor":\s*\[/g)) {
        const open = m.index + m[0].length - 1;
        const to = closer(src, open);
        for (const l of lits) if (l.start > open && l.end <= to) add(l.value, `${f}:${ln(l.start)}`);
      }
    }
  }
  for (const e of EXTRA) add(e, 'lang.mjs');
  return keys;
}

export function readTable(code) {
  const p = join(LANG_DIR, `${code}.json`);
  return existsSync(p) ? JSON.parse(readFileSync(p, 'utf8')) : null;
}

const PLACE = /%[-+ 0#]*\d*(?:\.\d+)?[sdfxXc%]/g;
export const placeholders = (s) => (s.match(PLACE) ?? []).join(' ');

// Words that are the same in every language (names, units), and per language (cognates). Loaded from lang/same.json
export function allowSame() {
  const p = join(LANG_DIR, 'same.json');
  return existsSync(p) ? JSON.parse(readFileSync(p, 'utf8')) : { all: [] };
}

// Problems of one language table against the English keys: [{kind, key, detail}]
export function problems(code, table, keys, same = allowSame()) {
  const out = [];
  if (!table) return [{ kind: 'table', key: '', detail: `lang/${code}.json is missing` }];
  const have = new Set(Object.keys(table));
  const want = new Set(keys);
  for (const k of keys) if (!have.has(k)) out.push({ kind: 'missing', key: k, detail: 'no translation' });
  for (const k of have) if (!want.has(k)) out.push({ kind: 'extra', key: k, detail: 'not in en.json' });
  const ok = new Set([...(same.all ?? []), ...(same[code] ?? [])]);
  for (const k of keys) {
    const v = table[k];
    if (typeof v !== 'string') continue;
    if (v.trim() === '') out.push({ kind: 'empty', key: k, detail: 'blank translation' });
    if (placeholders(v) !== placeholders(k)) out.push({ kind: 'placeholder', key: k, detail: `[${placeholders(k)}] vs [${placeholders(v)}]` });
    if (v === k && !ok.has(k)) out.push({ kind: 'english', key: k, detail: 'left in English' });
    if (v !== k && ok.has(k)) out.push({ kind: 'stale-allow', key: k, detail: 'on the identical-words list but translated' });
    if (/^\s/.test(k) !== /^\s/.test(v) || /\s$/.test(k) !== /\s$/.test(v)) out.push({ kind: 'space', key: k, detail: 'leading or trailing space differs' });
    if (/\n/.test(k) !== /\n/.test(v)) out.push({ kind: 'newline', key: k, detail: 'line breaks differ' });
  }
  return out;
}

// The pixel font's glyph table: { char: rows }. Every row of a glyph must have the same width (a ragged glyph draws garbled).
export function fontGlyphs() {
  const src = readFileSync(join(PROJECT, 'pixel_font.gd'), 'utf8');
  const body = src.slice(src.indexOf('const GLYPHS := {'));
  const out = {};
  for (const m of body.slice(0, body.indexOf('\n}\n')).matchAll(/^\t"((?:\\.|[^"\\])+)": "([^"]+)"/gm)) out[m[1].replace(/\\(.)/g, '$1')] = m[2];
  return out;
}

// Characters a translation uses that neither the pixel font nor the Korean fallback behind it (ui_theme.gd) can draw (the engine's
// default font would draw them, in another style), and glyphs with ragged rows: [{kind, key, detail}]
export function fontProblems(code, table) {
  const glyphs = fontGlyphs();
  const hangul = ttfChars('NotoSansHangul-Regular.otf');
  const out = [];
  const seen = new Map();
  for (const v of Object.values(table ?? {})) for (const ch of v) if (ch !== '\n' && !(ch in glyphs) && !hangul.has(ch)) seen.set(ch, (seen.get(ch) ?? 0) + 1);
  for (const [ch, n] of seen) out.push({ kind: 'font', key: ch, detail: `U+${ch.codePointAt(0).toString(16).toUpperCase().padStart(4, '0')} used ${n}x has no pixel glyph` });
  return out;
}

// The reading face: each weight of Atkinson and its Cyrillic and Korean fallbacks (ui_theme.gd). The characters a font file has, from
// its cmap (the format 4 Unicode subtable, which all of them carry).
export function ttfChars(name) {
  const d = readFileSync(join(PROJECT, 'fonts', name));
  let cmap = 0;
  for (let i = 0; i < d.readUInt16BE(4); i++) if (d.toString('latin1', 12 + 16 * i, 16 + 16 * i) === 'cmap') cmap = d.readUInt32BE(20 + 16 * i);
  const out = new Set();
  for (let i = 0; i < d.readUInt16BE(cmap + 2); i++) {
    const at = cmap + d.readUInt32BE(cmap + 8 + 8 * i);
    if (d.readUInt16BE(cmap + 4 + 8 * i) !== 3 || d.readUInt16BE(at) !== 4) continue;
    const n = d.readUInt16BE(at + 6); // bytes per array
    for (let s = 0; s < n; s += 2) {
      const end = d.readUInt16BE(at + 14 + s), start = d.readUInt16BE(at + 16 + n + s);
      const delta = d.readUInt16BE(at + 16 + 2 * n + s), ro = at + 16 + 3 * n + s, off = d.readUInt16BE(ro);
      for (let c = start; c <= end && c < 0xffff; c++) {
        const g = off ? d.readUInt16BE(ro + off + 2 * (c - start)) : (c + delta) & 0xffff;
        if (g) out.add(String.fromCodePoint(c));
      }
    }
  }
  return out;
}

// How far a .ttf's line reaches above and below the baseline (hhea ascent and descent, at 1000 units per em)
export function ttfLine(name) {
  const d = readFileSync(join(PROJECT, 'fonts', name));
  for (let i = 0; i < d.readUInt16BE(4); i++) if (d.toString('latin1', 12 + 16 * i, 16 + 16 * i) === 'hhea') {
    const at = d.readUInt32BE(20 + 16 * i);
    return [d.readInt16BE(at + 4), d.readInt16BE(at + 6)];
  }
  return null;
}

// Characters a table (or a language's own name) uses that neither Atkinson nor its fallbacks have, in either weight
export function readingFontProblems(table) {
  const out = [];
  const used = new Set(Object.values(table ?? {}).join('').replace(/\n/g, ''));
  for (const weight of ['Regular', 'Bold']) {
    const have = new Set([...ttfChars(`AtkinsonHyperlegibleNext-${weight}.ttf`), ...ttfChars(`NotoSansCyrillic-${weight}.ttf`), ...ttfChars(`NotoSansHangul-${weight}.otf`)]);
    for (const ch of used) if (!have.has(ch)) out.push({ kind: 'reading-font', key: ch, detail: `U+${ch.codePointAt(0).toString(16).toUpperCase().padStart(4, '0')} is not in the ${weight} reading face` });
  }
  return out;
}

// The picker's own names of the languages (lang.gd NAMES): drawn whatever language is on
export function languageNames() {
  const m = /const NAMES := \{([^}]*)\}/.exec(readFileSync(join(PROJECT, 'lang.gd'), 'utf8'));
  return Object.fromEntries([...m[1].matchAll(/"(\w+)": "([^"]*)"/g)].map((x) => [x[1], x[2]]));
}

export function glyphShapeProblems() {
  const out = [];
  for (const [ch, rows] of Object.entries(fontGlyphs())) {
    const r = rows.split('/');
    if (new Set(r.map((x) => x.length)).size !== 1) out.push({ kind: 'glyph', key: ch, detail: 'rows differ in width' });
    if (r.length !== 7 && r.length !== 9) out.push({ kind: 'glyph', key: ch, detail: `${r.length} rows (7 or 9 expected)` });
  }
  return out;
}

function main() {
  const cmd = process.argv[2];
  const keys = scan();
  if (cmd === 'extract') {
    const obj = {};
    for (const { key } of keys) obj[key] = key;
    writeFileSync(join(LANG_DIR, 'en.json'), JSON.stringify(obj, null, 1) + '\n');
    console.log(`lang: ${keys.length} keys written to project/lang/en.json`);
    return;
  }
  if (cmd === 'where') { for (const k of keys) console.log(`${k.where}\t${JSON.stringify(k.key)}`); return; }
  if (cmd === 'check') {
    const en = readTable('en');
    let bad = 0;
    const names = keys.map((k) => k.key);
    if (!en) { console.log('FAIL  lang/en.json is missing: run node portal/lang.mjs extract'); process.exit(1); }
    const enKeys = Object.keys(en);
    const stale = names.filter((k) => !(k in en)).concat(enKeys.filter((k) => !names.includes(k)));
    if (stale.length) { bad++; console.log(`FAIL  en.json is out of date (${stale.length}): ${stale.slice(0, 5).map((s) => JSON.stringify(s)).join(', ')} ...  (node portal/lang.mjs extract)`); }
    for (const code of CODES) {
      const ps = problems(code, readTable(code), names).concat(fontProblems(code, readTable(code)));
      if (ps.length) bad++;
      console.log(`${ps.length ? 'FAIL' : 'PASS'}  ${code}: ${names.length} keys${ps.length ? `, ${ps.length} problems` : ''}`);
      for (const p of ps.slice(0, 40)) console.log(`   ${p.kind}: ${JSON.stringify(p.key).slice(0, 90)} ${p.detail}`);
    }
    const rf = CODES.flatMap((code) => readingFontProblems(readTable(code))).concat(readingFontProblems(languageNames()), fontProblems('names', languageNames()));
    if (rf.length) bad++;
    console.log(`${rf.length ? 'FAIL' : 'PASS'}  every letter has a glyph in the reading face${rf.length ? `, ${rf.length} problems` : ''}`);
    for (const p of rf.slice(0, 40)) console.log(`   ${p.kind}: ${JSON.stringify(p.key)} ${p.detail}`);
    const gs = glyphShapeProblems();
    if (gs.length) bad++;
    console.log(`${gs.length ? 'FAIL' : 'PASS'}  pixel font glyph shapes${gs.length ? `, ${gs.length} problems` : ''}`);
    for (const p of gs) console.log(`   glyph: ${JSON.stringify(p.key)} ${p.detail}`);
    process.exit(bad ? 1 : 0);
  }
  console.error('usage: node portal/lang.mjs extract|check|where');
  process.exit(2);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
