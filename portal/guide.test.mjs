// SPDX-License-Identifier: GPL-3.0-or-later

// The player guide only sends people to places the app has. Run by `node --test portal/*.test.mjs` (check.sh).
//  1. every "Settings > page > option" path in docs/guide.md starts at a real page and goes on with texts of the app's own table;
//  2. a button this release hides (portal/project/beta_scope.gd) is never named as something to press;
//  3. the table of a join that failed has the titles of the app (portal.gd far_fail).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { CODES } from './lang.mjs';

const read = (p) => readFileSync(join(import.meta.dirname, '..', p), 'utf8');
// OBS has a Settings menu too: the guide tells the two apart by these pages
const OBS_PAGES = ['Video'];

/** The names Settings shows: its pages (PAGE_* of both files) and the categories of its rail (CAT_PAGES). */
function pageNames() {
  const src = read('portal/project/settings_screen.gd') + read('portal/project/settings.gd');
  const pages = [...src.matchAll(/^const PAGE_\w+ := "([^"]+)"/gm)].map((m) => m[1]);
  const rail = src.match(/^const CAT_PAGES := \{\n([\s\S]*?)^\}/m)[1];
  return new Set([...pages, ...[...rail.matchAll(/^\t"([^"]+)":/gm)].map((m) => m[1])]);
}

/** Every text of the app, as the guide writes it: no final colon or dots, no section letter ("A. Story"). */
const plain = (s) => s.trim().replace(/^[A-K]\. /, '').replace(/[.:]+$/, '').toLowerCase();
const texts = () => new Set(Object.keys(JSON.parse(read('portal/project/lang/es.json'))).map(plain));

/** The "Settings > ..." paths of a text with a step the app does not have, as "path: step". */
function wrongPaths(text, pages, known) {
  const out = [];
  for (const [path] of text.matchAll(/\bSettings > [^*(),.;:"\n]+/g)) {
    const steps = path.trim().split(' > ').slice(1);
    if (OBS_PAGES.includes(steps[0])) continue;
    const page = [...pages].some((p) => steps[0] === p || (steps.length === 1 && steps[0].startsWith(`${p} `))); // "Settings > About is a text..."
    if (!page) out.push(`${path.trim()}: ${steps[0]}`);
    // the pattern stops at a comma, and an option's name may hold one ("Clips of the last moments, without sound")
    const named = (s) => pages.has(s) || known.has(plain(s)) || [...known].some((k) => k.startsWith(`${plain(s)},`));
    for (const s of steps.slice(1)) if (!named(s)) out.push(`${path.trim()}: ${s}`);
  }
  return out;
}

test('the check itself catches a page and an option that are not in the app', () => {
  const pages = new Set(['About']);
  const known = new Set(['check for updates']);
  assert.deepEqual(wrongPaths('Open **Settings > Together** now.', pages, known), ['Settings > Together: Together']);
  assert.deepEqual(wrongPaths('Open **Settings > About > Nothing**.', pages, known), ['Settings > About > Nothing: Nothing']);
  assert.deepEqual(wrongPaths('**Settings > About > Check for updates** and Settings > About is a text.', pages, known), []);
});

test('every Settings path in the guide exists in the app', () => {
  const guide = read('docs/guide.md');
  assert.ok((guide.match(/Settings > /g) ?? []).length > 10, 'the guide names hardly any path: the pattern no longer matches');
  assert.ok(pageNames().has('About') && pageNames().has('Controls'), 'the pages are no longer read from the sources');
  assert.deepEqual(wrongPaths(guide, pageNames(), texts()), []);
});

test('the table of a join that failed has the titles the app shows, all of them', () => {
  const body = read('portal/project/portal.gd').match(/^static func far_fail\([\s\S]*?\n\n\n/m)[0];
  const titles = [...body.matchAll(/"title": Lang\.t\("([^"]+)"\)/g)].map((m) => m[1].replace(/ %s$/, ''));
  assert.ok(titles.length >= 6, 'the titles are no longer read from far_fail');
  const table = read('docs/guide.md').match(/^\| The app says \|[^\n]*\n\|[-|]+\n((?:\|.*\n)+)/m)[1];
  const rows = [...table.matchAll(/^\| \*\*([^*]+)\*\*/gm)].map((m) => m[1]);
  assert.deepEqual(rows.toSorted(), titles.toSorted());
  assert.equal(table.trim().split('\n').length, rows.length, 'a row without a title in bold');
});

test('the guide does not send anyone to a button this release hides', () => {
  if (!/^const REPORT_BUNDLE_OFFERED := false/m.test(read('portal/project/beta_scope.gd'))) return;
  assert.doesNotMatch(read('docs/guide.md'), /\*\*(Send the report|Restore a report|Undo the last restore)/);
});

/** The texts of one language that send the player to a Settings page under another name than the page has in that language. */
function wrongNames(dict, pages) {
  const out = [];
  for (const [en, text] of Object.entries(dict)) {
    for (const p of pages) {
      const m = en.match(new RegExp(`\\bSettings > ${p}(?: > ([^.,:;()"\\n]+))?`));
      if (!m || (m[1] && !dict[m[1]])) continue;
      const want = ['Settings', p, m[1]].filter(Boolean).map((s) => (dict[s] ?? s).replace(/[.:]+$/, '')).join(' > ');
      if (!text.includes(want)) out.push(`${want}: ${text}`);
    }
  }
  return out;
}

test('every language calls the pages of Settings by the name they have on screen', () => {
  assert.deepEqual(wrongNames({ Settings: 'Ajustes', About: 'Acerca de', 'See Settings > About.': 'Mira Ajustes > Sobre.' }, ['About']), ['Ajustes > Acerca de: Mira Ajustes > Sobre.']);
  for (const lang of CODES) {
    const dict = JSON.parse(read(`portal/project/lang/${lang}.json`));
    assert.deepEqual(wrongNames(dict, pageNames()), [], lang);
  }
});
