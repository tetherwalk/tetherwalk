#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Checks the game words the portal's translations use against the ROMs' own text.
//
//   node tools/portal-words.mjs [id ...]      ids of lua/data/roms.lua (default: the language ROMs bpee bpes bpef bped bpei bpre bprs bprf bprd bpri)
//
// For each term of TERMS and each language:
//   found          the portal's text for that language holds the ROM's own word (item and move tables), or the ROM's text holds the portal's word (text terms)
//   different      the ROM has the term under another name: the ROM's word is printed, the portal should use it
//   not in the ROM the portal's word is not in the game's text (nearest ROM words are printed); a term that does not exist in Gen 3 is "not in Gen 3"
// Item names come from the item table (gItems of the ROM's generated data, 14-byte names at id * 44); move names from the move name table (found by
// shape: 355 entries of 13 bytes, the first one "-"); other words by a search of every text string of the ROM (the Gen 3 character set).
// The dumps are found by SHA-1 (tools/story-lib.mjs findRom) and only read. The output holds the ROM's words and is printed, never committed.
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { readRoms, findRom, dataPath, root } from './story-lib.mjs';

// ---------------------------------------------------------------- the Gen 3 character set (western games)
const CHARS = (() => {
  const t = new Array(256).fill(null);
  t[0x00] = ' ';
  // the accented letters, in the order of the game's table (0x1F is i-acute; 0x18 is unused); I-acute is 0x5A
  const order = [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
    0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B];
  const letters = 'ÀÁÂÇÈÉÊËÌÎÏÒÓÔŒÙÚÛÑßàáçèéêëìíîïòóôœùúûñºª';
  order.forEach((c, i) => { t[c] = letters[i]; });
  t[0x5A] = 'Í';
  t[0x2D] = '&'; t[0x2E] = '+';
  for (let i = 0; i < 10; i++) t[0xA1 + i] = String(i);
  t[0xAB] = '!'; t[0xAC] = '?'; t[0xAD] = '.'; t[0xAE] = '-'; t[0xB0] = '…'; t[0xB1] = '"'; t[0xB2] = '"'; t[0xB3] = "'"; t[0xB4] = "'";
  t[0xB5] = '♂'; t[0xB6] = '♀'; t[0xB7] = '¥'; t[0xB8] = ','; t[0xB9] = '×'; t[0xBA] = '/';
  for (let i = 0; i < 26; i++) { t[0xBB + i] = String.fromCharCode(65 + i); t[0xD5 + i] = String.fromCharCode(97 + i); }
  t[0xF0] = ':'; t[0xF1] = 'Ä'; t[0xF2] = 'Ö'; t[0xF3] = 'Ü'; t[0xF4] = 'ä'; t[0xF5] = 'ö'; t[0xF6] = 'ü'; t[0x34] = 'Lv'; t[0x35] = '='; t[0x36] = ';';
  return t;
})();

// A string at `at` ending in 0xFF within `max` bytes: its text, or null when it holds a byte that is not a character
export function decode(buf, at, max = 40) {
  let s = '';
  for (let i = 0; i < max; i++) {
    const b = buf[at + i];
    if (b === undefined) return null;
    if (b === 0xFF) return s;
    if (b === 0xFE || b === 0xFA || b === 0xFB) { s += ' '; continue; } // new line, scroll, paragraph
    if (CHARS[b] === null) return null;
    s += CHARS[b];
  }
  return null;
}

// Fixed-size names: `count` entries of `size` bytes from `at`; a bad entry is null
export function nameTable(buf, at, size, count) {
  const out = [];
  for (let i = 0; i < count; i++) out.push(decode(buf, at + i * size, size));
  return out;
}

// The move name table: 355 entries of 13 bytes, entry 0 a run of dashes, the first 30 entries real names; the place with the most readable entries
export function findMoveNames(buf, count = 355) {
  let best = null, bestOk = 0;
  for (let o = 0x100000; o + count * 13 < buf.length; o += 4) {
    if (buf[o] !== 0xAE) continue; // entry 0 starts with a dash
    let good = 0;
    for (let i = 1; i <= 30; i++) { const s = decode(buf, o + i * 13, 13); if (s !== null && s.length >= 2) good++; else break; }
    if (good < 30) continue;
    const t = nameTable(buf, o, 13, count);
    const ok = t.filter((n) => n !== null).length;
    if (ok > bestOk) { best = t; bestOk = ok; }
  }
  return best;
}

// Every text string of the ROM (4 characters or more): the base of the text search
export function romStrings(buf) {
  const out = new Set();
  let i = 0x100000;
  while (i < buf.length) {
    let j = i, ok = true;
    while (j < buf.length && buf[j] !== 0xFF) { if (buf[j] > 0xF0 || (CHARS[buf[j]] === null && buf[j] !== 0xFE && buf[j] !== 0xFA && buf[j] !== 0xFB)) { ok = false; break; } j++; }
    if (ok && j - i >= 4) { const s = decode(buf, i, j - i + 1); if (s) out.add(s); }
    i = j + 1;
  }
  return out;
}

// the same without removing the spaces, to cut a text into words
const foldWords = (s) => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
export const fold = (s) => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^a-z0-9]+/g, '');

// Edit distance, for "the nearest ROM words"
export function distance(a, b) {
  const d = Array.from({ length: a.length + 1 }, (_, i) => [i, ...new Array(b.length).fill(0)]);
  for (let j = 1; j <= b.length; j++) d[0][j] = j;
  for (let i = 1; i <= a.length; i++) for (let j = 1; j <= b.length; j++) d[i][j] = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
  return d[a.length][b.length];
}

// ---------------------------------------------------------------- the terms
// kind item / move: `id` is the Gen 3 id, `key` the English portal string that mentions the term (its translation must hold the ROM's word).
// kind text: `probe[lang]` are the words the portal uses now, searched in the ROM's text; `gen3: false` for a thing the games do not have.
const SPREAD = 'Cut, Surf and the rest can be replaced by a new move like any other, without the Move Deleter.';
const HM = 'Cut, Surf, Strength, Rock Smash, Waterfall and Dive work with the HM in the bag; badges still needed. Fly and Flash still need a Pokémon that knows them.';
const OHKO = 'Fissure, Guillotine, Horn Drill and Sheer Cold always fail, for both sides.';
export const TERMS = [
  { en: 'Repel', kind: 'item', id: 86, key: 'Renew Repel from the bag' },
  { en: 'Repel (title)', kind: 'item', id: 86, key: 'Infinite Repel' },
  { en: 'Soul Dew', kind: 'item', id: 191, key: 'No Leftovers, Soul Dew or Everstone' },
  { en: 'Leftovers', kind: 'item', id: 200, key: 'No Leftovers, Soul Dew or Everstone' },
  { en: 'Everstone', kind: 'item', id: 195, key: 'No Leftovers, Soul Dew or Everstone' },
  { en: 'Old Rod', kind: 'item', id: 262, key: 'Old Rod' },
  { en: 'Good Rod', kind: 'item', id: 263, key: 'Good Rod' },
  { en: 'Super Rod', kind: 'item', id: 264, key: 'Super Rod' },
  { en: 'HM (prefix)', kind: 'item', id: 339, key: 'HMs from the bag', strip: true },
  ...[['Cut', 15, SPREAD], ['Surf', 57, SPREAD], ['Surf (spread note)', 57, "Off: your spread moves skip your partner's Pokémon. Surf never hits it in this generation."],
    ['Strength', 70, HM], ['Rock Smash', 249, HM], ['Waterfall', 127, HM], ['Dive', 291, HM],
    ['Fissure', 90, OHKO], ['Guillotine', 12, OHKO], ['Horn Drill', 32, OHKO], ['Sheer Cold', 329, OHKO]]
    .map(([en, id, key]) => ({ en, kind: 'move', id, key })),
  { en: 'Shiny Charm', kind: 'text', gen3: false, key: '1/1365 (6th generation with the Shiny Charm)' },
  // the Move Deleter is never named in the games' text (the man says what he does); the portal uses the community name
  { en: 'Move Deleter', kind: 'text', key: SPREAD,
    probe: { en: ['Move Deleter'], es: ['Borramovimientos', 'Borrador de Movimientos'], fr: ['Effaceur de Capacités'], de: ['Attacken-Vergesser'], it: ['Cancellamosse'] } },
  { en: 'Elite Four', kind: 'text', key: 'No X items in the Elite Four', probe: { en: ['Elite Four'], es: ['Alto Mando'], fr: ['Conseil 4'], de: ['Top Vier'], it: ['Superquattro'] } },
];

// What a language's ROM calls the term, or why it cannot say
export function romWord(term, tables) {
  if (term.kind === 'item') return tables.items?.[term.id] ?? null;
  if (term.kind === 'move') return tables.moves?.[term.id] ?? null;
  return null;
}

// found / different / not in the ROM / not in Gen 3, for one term in one language.
//   portalText: the portal's translation of term.key; probes: the words a text term is searched by; strings: the ROM's text (Set of strings)
export function classify(term, tables, portalText, probes, strings) {
  if (term.gen3 === false) return { state: 'not in Gen 3' };
  if (term.kind !== 'text') {
    let rom = romWord(term, tables);
    if (rom && term.strip) rom = rom.replace(/\s*\d+$/, '');
    if (!rom) return { state: 'not in the ROM', rom: null };
    return fold(portalText ?? '').includes(fold(rom)) ? { state: 'found', rom } : { state: 'different', rom };
  }
  const folded = [...strings].map(fold);
  for (const p of probes ?? []) if (folded.some((s) => s.includes(fold(p)))) return { state: 'found', rom: p };
  const words = new Set([...strings].flatMap((s) => foldWords(s).split(' ')).filter((w) => w.length >= 4));
  const want = fold((probes ?? [])[0] ?? '');
  const near = [...words].map((w) => [distance(want, w), w]).sort((a, b) => a[0] - b[0]).slice(0, 3).map((x) => x[1]);
  return { state: 'not in the ROM', rom: null, near };
}

// ---------------------------------------------------------------- the ROMs
const LANG_OF = { e: 'en', s: 'es', f: 'fr', d: 'de', i: 'it' };
export const langOfId = (id) => LANG_OF[id.replace(/\d+$/, '').slice(-1)] ?? 'en';

export function tablesOf(id) {
  const rec = readRoms().find((r) => r.id === id);
  if (!rec) throw new Error(`unknown ROM id "${id}"`);
  const rom = findRom(rec);
  if (!rom) return null;
  const buf = readFileSync(rom);
  const sym = readFileSync(existsSync(dataPath(rec, 'symbols')) ? dataPath(rec, 'symbols') : join(root, 'lua/data/symbols.lua'), 'utf8');
  const gItems = Number(/gItems = (0x[0-9A-Fa-f]+)/.exec(sym)?.[1]) - 0x08000000;
  return { rec, buf, items: nameTable(buf, gItems, 44, 377).map((n) => n), moves: findMoveNames(buf) };
}

export function report(id, portal) {
  const t = tablesOf(id);
  if (!t) return [`${id}: no dump found`];
  const lang = langOfId(id);
  const strings = romStrings(t.buf);
  const out = [];
  for (const term of TERMS) {
    const r = classify(term, t, portal[lang]?.[term.key], term.probe?.[lang], strings);
    out.push(`${id} ${lang} ${term.en}: ${r.state}${r.rom ? ` (ROM: ${r.rom})` : ''}${r.near ? ` (nearest ROM words: ${r.near.join(', ')})` : ''}`);
  }
  return out;
}

function main() {
  const ids = process.argv.slice(2);
  const use = ids.length ? ids : ['bpee', 'bpes', 'bpef', 'bped', 'bpei'];
  const portal = {};
  const dir = join(root, 'portal/project/lang');
  for (const l of ['en', 'es', 'fr', 'de', 'it']) portal[l] = JSON.parse(readFileSync(join(dir, `${l}.json`), 'utf8'));
  for (const id of use) for (const line of report(id, portal)) console.log(line);
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
void dirname; void fileURLToPath;
