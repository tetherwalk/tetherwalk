// SPDX-License-Identifier: GPL-3.0-or-later
// The app's table of where each original ROM keeps its species names (portal/project/species_offsets.gd) against lua/data.
// Run: node --test tools/species-names.test.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import { build, out } from './gen-species-names.mjs';

test('the app table is what the Lua data says', () => {
  assert.equal(fs.readFileSync(out, 'utf8'), build(), 'run node tools/gen-species-names.mjs');
});

test('it covers every supported dump', () => {
  const lib = fs.readFileSync(new URL('../portal/project/rom_library.gd', import.meta.url), 'utf8');
  const ids = [...lib.matchAll(/"code": "(\w{4})", "revision": (\d)/g)].map(([, c, r]) => c.toLowerCase() + (r === '0' ? '' : r));
  assert.ok(ids.length >= 17, String(ids.length));
  for (const id of ids) assert.match(build(), new RegExp(`"${id}": \\[0x[0-9A-F]+, 0x[0-9A-F]+\\]`), id);
});
