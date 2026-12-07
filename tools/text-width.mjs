// SPDX-License-Identifier: GPL-3.0-or-later

// Width check for the mod's own messages: every line of every string must fit the box it is printed in, measured with the
// dialog font's glyph widths READ FROM THE ROM (never pasted). Usage: COOP_ROM=<rom> node tools/text-width.mjs [lang]
// (no lang = every file of lua/data/text; a missing key falls back to English, as in the game).
// Limits (the game's message box text area (`text.boxPx` of tools/games/<id>.mjs: Emerald 216 px,
// FireRed 208 px), 2 lines per page (FB starts a new page); menu.* labels 200 px, 1 line. Keys the game does not print yet
// (`text.notYet`) are listed as skipped, with their phase.
// Placeholders: %s = 10 letters of the widest letter, %d = 2 digits of the widest digit (the longest a name or number can be).
import { readFileSync, readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { GAMES } from './games/index.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
export const MENU_PX = 200, BOX_LINES = 2, NAME_LEN = 10, NUM_LEN = 2;
// keys whose %s is not a name: the longest it can be, in letters (none now: intro.gender* fills it with the partner's name)
const SLOT = {};
// notices of the portal overlay: drawn by the portal in its own font, not in a game box
const OVERLAY = /^(note|signal|gift)\./;
// box.*: texts pushed to lib/gamebox.lua, which breaks them into lines and pages by the ROM's own glyph widths (its test proves the fit)
const GAMEBOX = /^box\./;

// The game config of this ROM (tools/games/<id>.mjs): by game code, the language letter aside (BPES is Emerald, BPEE's config)
export function gameOf(rom) {
  const code = rom.toString('latin1', 0xac, 0xb0);
  const g = Object.values(GAMES).find((x) => x.code.slice(0, 3) === code.slice(0, 3));
  if (!g?.text) throw new Error(`no text config for game code ${code} (tools/games/)`);
  return g;
}

// The dialog font's 256-byte width table: pointed to from the text code's pools (ROM offset 0x6000-0x8000), every width
// <= 16, and the game's FONT_NORMAL signature (`text.font`: width by character); the lowest such address. Emerald: space 3,
// '!' 4 (gFontNormalLatinGlyphWidths, verified by frame measurement on BPEE and BPES). FireRed:
// space 6, '!' 6; its NormalCopy1, Normal, Male and Female tables match and are byte-identical.
export function fontWidths(rom, game = gameOf(rom)) {
  const seen = new Set();
  for (let o = 0x6000; o < 0x8000; o += 4) {
    const v = rom.readUInt32LE(o);
    if (v >= 0x08000000 && v < 0x08000000 + rom.length - 256) seen.add(v - 0x08000000);
  }
  const sig = Object.entries(game.text.font);
  const ok = [...seen].filter((t) => t < 0x700000 && Math.max(...rom.subarray(t, t + 256)) <= 16 &&
    sig.every(([c, px]) => rom[t + Number(c)] === px)).sort((a, b) => a - b);
  if (!ok.length) throw new Error('dialog font width table not found in this ROM');
  return rom.subarray(ok[0], ok[0] + 256);
}

// hex of a game-charset string -> pages of lines of pixel widths (placeholders expanded)
export function lineWidths(hex, w, nameLen = NAME_LEN) {
  const b = Buffer.from(hex, 'hex');
  const widest = (from, n) => Math.max(...Array.from({ length: n }, (_, i) => w[from + i]));
  const letter = Math.max(widest(0xbb, 26), widest(0xd5, 26)), digit = widest(0xa1, 10);
  const pages = [[0]];
  for (let i = 0; i < b.length; i++) {
    const c = b[i], page = pages[pages.length - 1];
    if (c === 0xff) break;
    if (c === 0xfe) page.push(0);
    else if (c === 0xfb) pages.push([0]);
    else if (c === 0x5b && b[i + 1] === 0x5b) { page[page.length - 1] += w[0x5b]; i++; }
    else if (c === 0x5b && b[i + 1] === 0xe7) { page[page.length - 1] += nameLen * letter; i++; }
    else if (c === 0x5b && b[i + 1] === 0xd8) { page[page.length - 1] += NUM_LEN * digit; i++; }
    else page[page.length - 1] += w[c];
  }
  return pages;
}

// -> { errors, skipped }: skipped = the keys this game does not print yet, with their phase
export function check(rom, lang, game = gameOf(rom)) {
  const out = spawnSync('lua', [join(ROOT, 'tools', 'dump-text.lua'), lang], { cwd: ROOT, encoding: 'utf8', windowsHide: true });
  if (out.status !== 0) throw new Error(`dump-text.lua failed: ${out.stderr || out.error}`);
  const w = fontWidths(rom, game), errors = [], skipped = [], BOX_PX = game.text.boxPx;
  for (const row of out.stdout.split('\n').filter(Boolean)) {
    const [key, hex] = row.split('\t');
    if (OVERLAY.test(key) || GAMEBOX.test(key)) continue;
    if (game.text.notYet[key]) { skipped.push(`${key}: ${game.text.notYet[key]}`); continue; }
    const menu = key.startsWith('menu.');
    const pages = lineWidths(hex, w, SLOT[key]);
    for (const [p, lines] of pages.entries()) {
      if (lines.length > (menu ? 1 : BOX_LINES)) errors.push(`${key}: page ${p + 1} has ${lines.length} lines (max ${menu ? 1 : BOX_LINES})`);
      lines.forEach((px, l) => { if (px > (menu ? MENU_PX : BOX_PX)) errors.push(`${key}: page ${p + 1} line ${l + 1} is ${px}px (max ${menu ? MENU_PX : BOX_PX})`); });
    }
  }
  return { errors, skipped };
}

// every language file of lua/data/text (en first), by file name
export function languages() {
  return readdirSync(join(ROOT, 'lua', 'data', 'text')).filter((f) => f.endsWith('.lua')).map((f) => f.slice(0, -4))
    .sort((x, y) => (x === 'en' ? -1 : y === 'en' ? 1 : x.localeCompare(y)));
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const rom = readFileSync(process.env.COOP_ROM);
  const game = gameOf(rom);
  const langs = process.argv[2] ? [process.argv[2]] : languages();
  let bad = 0;
  for (const lang of langs) {
    const { errors, skipped } = check(rom, lang, game);
    for (const s of skipped) console.log(`SKIPPED on ${game.id} (not printed yet)`, s);
    for (const e of errors) console.log('FAIL', lang, e);
    console.log(errors.length ? `${errors.length} string(s) too wide (${lang})` : `text widths OK (${lang}, ${game.id}, box ${game.text.boxPx} px)`);
    bad += errors.length;
  }
  process.exit(bad ? 1 : 0);
}
