// SPDX-License-Identifier: GPL-3.0-or-later

// No ROM needed. Every language file in lua/data/text is covered by the Lua tests (lua/test/strings_test.lua LANGUAGES: same keys as
// English, same placeholders in the same order, every character in data/charset.lua, round trip) and by the width check
// (tools/text-width.mjs); this fails when a file is added to the directory and to neither.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { languages } from './text-width.mjs';

const luaTest = readFileSync(new URL('../lua/test/strings_test.lua', import.meta.url), 'utf8');

test('every language file is in the LANGUAGES list of lua/test/strings_test.lua', () => {
  const m = luaTest.match(/local LANGUAGES = \{([^}]*)\}/);
  assert.ok(m, 'LANGUAGES list not found');
  const listed = [...m[1].matchAll(/"(\w+)"/g)].map((x) => x[1]).sort();
  assert.deepEqual(languages().filter((l) => l !== 'en').sort(), listed);
});

test('every ROM record language that is not English has a file, or is waiting for one on purpose', () => {
  const roms = readFileSync(new URL('../lua/data/roms.lua', import.meta.url), 'utf8');
  const files = languages();
  for (const m of roms.matchAll(/lang = "(\w\w)"/g)) assert.ok(files.includes(m[1]), `ROM record with lang ${m[1]} but no lua/data/text/${m[1]}.lua`);
});
