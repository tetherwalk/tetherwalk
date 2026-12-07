// SPDX-License-Identifier: GPL-3.0-or-later

// Needs COOP_ROM (any supported ROM); skipped without it, like the bench smoke test.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { check, fontWidths, lineWidths, gameOf, languages } from './text-width.mjs';

const rom = process.env.COOP_ROM && existsSync(process.env.COOP_ROM) ? readFileSync(process.env.COOP_ROM) : null;
const opts = { skip: !rom && 'COOP_ROM not set' };

test("the font table has this game's FONT_NORMAL widths (Emerald: space 3, letters 6; FireRed: 6, 6)", opts, () => {
  const w = fontWidths(rom);
  for (const [c, px] of Object.entries(gameOf(rom).text.font)) assert.equal(w[Number(c)], px);
});
test('lineWidths splits lines and pages', opts, () => {
  const w = fontWidths(rom);
  assert.deepEqual(lineWidths('00fe00fb00ff', w).map((p) => p.length), [2, 1]);
});
test('every string of every language fits its box (en es fr de it: lua/data/text/*.lua)', opts, () => {
  for (const lang of languages()) assert.deepEqual(check(rom, lang).errors, [], lang);
});
test('every language is measured, and the ones T1 added are there', () => {
  const l = languages();
  for (const code of ['en', 'es', 'fr', 'de', 'it']) assert.ok(l.includes(code), code);
});
test('every character the charset can print has a glyph in the dialog font of this ROM (width above 0)', opts, () => {
  const w = fontWidths(rom), cs = readFileSync(new URL('../lua/data/charset.lua', import.meta.url), 'utf8');
  let n = 0;
  for (const m of cs.matchAll(/\["(.)"\] = 0x([0-9A-Fa-f]+)/gu)) { n++; assert.ok(w[parseInt(m[2], 16)] > 0, `${m[1]} has no width`); }
  assert.ok(n >= 30, 'the charset was read');
});
test('a key the game does not print yet is listed, not measured', opts, () => {
  const g = gameOf(rom);
  const fake = { ...g, text: { ...g.text, notYet: { 'menu.cancel': 'test' } } };
  assert.deepEqual(check(rom, 'en', fake).skipped, ['menu.cancel: test']);
});
test('a too-wide string is reported', opts, () => {
  const w = fontWidths(rom);
  assert.ok(lineWidths('bb'.repeat(40) + 'ff', w)[0][0] > gameOf(rom).text.boxPx);
});
