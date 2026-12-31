// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of the portal's string tables: the checker itself (negative controls: it must catch each kind of mistake) and
// the shipped tables (which fail until every language is complete). Run by `node --test portal/*.test.mjs` (check.sh).
import { test } from 'node:test';
import { readFileSync, readdirSync } from 'node:fs';
import assert from 'node:assert/strict';
import { scan, readTable, problems, placeholders, CODES } from './lang.mjs';

const KEYS = ['Back', 'Port %d is busy', "%s's party", 'OBS'];
const GOOD = { Back: 'Volver', 'Port %d is busy': 'El puerto %d está ocupado', "%s's party": 'Equipo de %s', OBS: 'OBS' };
const SAME = { all: ['OBS'] };
const kinds = (t, keys = KEYS) => problems('es', t, keys, SAME).map((p) => p.kind);

test('checker: a complete table has no problems', () => {
  assert.deepEqual(kinds(GOOD), []);
});

test('checker: catches a missing translation', () => {
  const { Back, ...t } = GOOD;
  assert.deepEqual(kinds(t), ['missing']);
});

test('checker: catches an extra key', () => {
  assert.deepEqual(kinds({ ...GOOD, Gone: 'Ido' }), ['extra']);
});

test('checker: catches a placeholder that changed, was dropped or was added', () => {
  assert.deepEqual(kinds({ ...GOOD, 'Port %d is busy': 'El puerto %s está ocupado' }), ['placeholder']);
  assert.deepEqual(kinds({ ...GOOD, 'Port %d is busy': 'El puerto está ocupado' }), ['placeholder']);
  assert.deepEqual(kinds({ ...GOOD, Back: 'Volver %s' }), ['placeholder']);
});

test('checker: catches a text left in English, but not an allow-listed one', () => {
  assert.deepEqual(kinds({ ...GOOD, Back: 'Back' }), ['english']);
  assert.deepEqual(kinds({ ...GOOD, OBS: 'OBS' }), []);
  assert.deepEqual(problems('es', { ...GOOD, OBS: 'Obs' }, KEYS, SAME).map((p) => p.kind), ['stale-allow']);
});

test('checker: catches an empty translation, a lost space and a lost line break', () => {
  assert.deepEqual(kinds({ ...GOOD, Back: '  ' }), ['empty', 'space']);
  assert.deepEqual(kinds({ Back: 'Volver', 'A ': 'A', B: 'x' }, ['Back', 'A ']).sort(), ['extra', 'space']);
  assert.deepEqual(kinds({ 'a\nb': 'ab' }, ['a\nb']), ['newline']);
});

test('checker: a missing table is a problem', () => {
  assert.deepEqual(problems('fr', null, KEYS).map((p) => p.kind), ['table']);
});

test('placeholders are compared in order', () => {
  assert.equal(placeholders('%s of %d'), '%s %d');
  assert.notEqual(placeholders('%s %d'), placeholders('%d %s'));
});

test('the key scan finds the portal texts (Lang.t literals and the catalogs)', () => {
  const keys = scan().map((k) => k.key);
  assert.ok(keys.length > 800, String(keys.length));
  for (const k of ['Back', 'Deaths', 'Language', 'Automatic']) assert.ok(keys.includes(k), k);
  assert.equal(new Set(keys).size, keys.length);
});

test('lang/en.json is the current key list (run node portal/lang.mjs extract after adding a text)', () => {
  const en = readTable('en');
  assert.ok(en);
  assert.deepEqual(Object.keys(en), scan().map((k) => k.key));
  for (const [k, v] of Object.entries(en)) assert.equal(v, k);
});

for (const code of CODES) {
  test(`shipped table ${code}: every key present, no extra, placeholders kept, nothing left in English`, () => {
    const keys = scan().map((k) => k.key);
    const ps = problems(code, readTable(code), keys);
    assert.deepEqual(ps.slice(0, 10), []);
  });
}

// Font coverage: a character the pixel font lacks is reported (negative control), and every shipped table is fully drawable
import { fontProblems, glyphShapeProblems, fontGlyphs, readingFontProblems, languageNames, ttfLine, ttfChars } from './lang.mjs';
test('a character without a pixel glyph is reported', () => {
  const ps = fontProblems('xx', { a: 'café 中' });
  assert.deepEqual(ps.map((p) => p.key), ['中']);
});
test('every shipped table is drawable with the pixel font', () => {
  for (const code of CODES) assert.deepEqual(fontProblems(code, readTable(code)), [], code);
});
test('the pixel face draws every accent and mark a title in the app languages may carry (brand study B0)', () => {
  const missing = [...'ÀÂÄÈÉÊËÌÍÎÏÒÓÔÖÙÚÛÜÇÑßŒàâäèéêëìíîïòóôöùúûüçñœ¿¡’–—…€°«»ĄĆĘŁŃŚŹŻąćęłńśźżĞİŞğışÃÕãõЁёЙйЖжЩщЭэЮюЯя№'].filter((ch) => !(ch in fontGlyphs()));
  assert.deepEqual(missing, []);
});
test('the leash setting is called Tether in every language', () => {
  for (const code of ['en', ...CODES]) {
    const t = readTable(code);
    assert.equal(t.Tether, 'Tether', code);
    assert.ok(!('Leash' in t) && !('Leash shape' in t), code + ' still has the old key');
    assert.match(t['Tether shape'], /Tether/, code);
  }
});
test('a letter the reading face lacks is reported', () => {
  assert.deepEqual(readingFontProblems({ a: 'Жşİ 中' }).map((p) => p.key), ['中', '中']);
});
test('every table and every language name is drawable with the reading face and, the names, with the pixel font', () => {
  const names = languageNames();
  assert.deepEqual(Object.keys(names), ['en', ...CODES]);
  assert.deepEqual(readingFontProblems(names), []);
  assert.deepEqual(fontProblems('names', names), []);
  for (const code of ['en', ...CODES]) assert.deepEqual(readingFontProblems(readTable(code)), [], code);
});
test('pixel font glyph rows are rectangular', () => {
  assert.deepEqual(glyphShapeProblems(), []);
});

// English source style (NIGHT textos2): American spelling and plain words. The English text is the key, so it is fixed in the .gd.
test('English source strings use American spelling and no jargon', () => {
  const bad = Object.keys(readTable('en') ?? {}).filter((k) => /colour|centre|favour|recognis|popularis|fibre|behaviour|honour|\bdupes?\b|later phase/i.test(k));
  assert.deepEqual(bad, []);
});

// Godot gives a line the tallest of the font and its fallbacks: a taller fallback stretches every line in every language
test('the Cyrillic fallback does not make the lines of the app taller', () => {
  for (const w of ['Regular', 'Bold']) assert.deepEqual(ttfLine(`NotoSansCyrillic-${w}.ttf`), ttfLine(`AtkinsonHyperlegibleNext-${w}.ttf`), w);
});

test('the Korean fallback stays inside the line of both faces, so no line gets taller', () => {
  for (const w of ['Regular', 'Bold']) {
    const [up, down] = ttfLine(`NotoSansHangul-${w}.otf`);
    const [a, d] = ttfLine(`AtkinsonHyperlegibleNext-${w}.ttf`);
    assert.ok(up <= a && down >= d, `${w}: ${up}/${down} against ${a}/${d}`);
    assert.ok(up <= 875 && down >= -250, `${w}: ${up}/${down} against the pixel face's 875/-250`);
  }
});
test('the Korean fallback has the everyday syllables and the jamo, in both weights', () => {
  for (const w of ['Regular', 'Bold']) {
    const have = ttfChars(`NotoSansHangul-${w}.otf`);
    assert.ok([...have].filter((c) => c >= '가' && c <= '힣').length >= 2350, w);
    for (const c of '한국어ㄱㅣ') assert.ok(have.has(c), `${w} ${c}`);
  }
});

import fs from 'node:fs';
const DET = new Set(['this', 'that', 'the', 'a', 'an', 'your', 'my', 'its', 'it']);
const lead = (s) => {
  const w = s.toLowerCase().replace(/%[sd]/g, ' ').split(/[^a-z\u00c0-\u017f']+/).filter(Boolean);
  while (w.length && DET.has(w[0])) w.shift();
  return w;
};
export function noticePairs() {
  const src = fs.readFileSync(new URL('./project/notices.gd', import.meta.url), 'utf8');
  const parts = src.slice(src.indexOf('static func spec(')).split(/\n\t\t"(D\d+|N\d+)":/);
  const out = [];
  for (let i = 1; i < parts.length; i += 2) {
    const t = /\n\t\t\tt = Lang\.t\("((?:[^"\\]|\\.)*)"\)/.exec(parts[i + 1]);
    const b = /\n\t\t\tb = [^\n]*?Lang\.t\("((?:[^"\\]|\\.)*)"\)/.exec(parts[i + 1]);
    if (t && b) out.push({ id: parts[i], title: t[1], body: b[1] });
  }
  return out;
}
export const repeats = (title, body) => {
  const a = lead(title)[0];
  const b = lead(body)[0];
  return a !== undefined && a === b && a.length > 3;
};
test('notice checker: catches a body that starts with its title\'s words', () => {
  assert.equal(repeats('That hack is not supported yet', 'This hack or version is not supported yet.'), true);
  assert.equal(repeats('Close the game first', 'A saved game cannot be deleted.'), false);
});
test('no notice body repeats its title (D1-D50, English)', () => {
  const pairs = noticePairs();
  assert.ok(pairs.length >= 35, String(pairs.length));
  assert.deepEqual(pairs.filter((p) => repeats(p.title, p.body)).map((p) => p.id), []);
});

// Not everyone taps: a pad or a keyboard presses the same buttons. Only the texts about touch itself may say "tap".
const TOUCH_ONLY = new Set(['Double tap on the game picture', 'Double tap on the game picture opens the menu',
  'Touch: double-tap the game picture, or tap the small Menu handle at the top. The Android back button or gesture opens it too.']);
const saysTap = (s) => /\btap(s|ped|ping)?\b/i.test(s) && !TOUCH_ONLY.has(s);
test('tap checker: refuses "tap" in a new text and keeps the touch ones', () => {
  assert.equal(saysTap('Tap Continue.'), true);
  assert.equal(saysTap('It stays until tapped.'), true);
  assert.equal(saysTap('Double tap on the game picture'), false);
  assert.equal(saysTap('The tape is on the table.'), false);
});
test('no text says "tap" unless it is about touch', () => {
  assert.deepEqual(scan().map((k) => k.key).filter(saysTap), []);
});

// Every Copy button says "Copied": the clipboard is written in one place (ui.gd copies), plus the chat app's invitation.
test('the clipboard is written only by the Copy helper', () => {
  const root = new URL('./project/', import.meta.url);
  const gd = ['', 'screens/', 'settings/', 'local/'].flatMap((d) => readdirSync(new URL(d, root)).filter((f) => f.endsWith('.gd')).map((f) => d + f));
  const writers = gd.filter((f) => readFileSync(new URL(f, root), 'utf8').includes('clipboard_set('));
  assert.deepEqual(writers.sort(), ['ui.gd', 'voice_fallback.gd']);
});
