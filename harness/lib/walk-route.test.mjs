// SPDX-License-Identifier: GPL-3.0-or-later

// Where the walkthrough's players heal, on synthetic maps (no ROM): node --test harness/lib/walk-route.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RULES } from './nav.mjs';
import { nurseSpots } from './walk-route.mjs';

// a room of floor with a counter in front of the nurse at (2,0)
function center(key, others) {
  const w = 5, h = 4, m = { key, w, h, col: new Uint8Array(w * h), elev: new Uint8Array(w * h).fill(3), beh: new Uint16Array(w * h), warps: [], connections: [] };
  m.beh[1 * w + 2] = RULES.frlg.counter;
  m.objects = [...others, { lid: 9, gfx: 70, x: 2, y: 0 }];
  return m;
}
const one = center('one', [{ lid: 1, gfx: 5, x: 4, y: 3 }]);
const two = center('two', [{ lid: 1, gfx: 110, x: 0, y: 0 }]); // a Pokemon as high as the nurse, first in the map's list
const world = { rules: RULES.frlg }, at = { centers: [one, two] };

test('the nurse is told from whoever stands as high as she does', () => {
  assert.deepEqual(nurseSpots(world, at, 'road').map((t) => [t.map, t.x, t.y, t.dir]), [['one', 2, 2, 'UP'], ['two', 2, 2, 'UP']]);
});

test('inside a center only its own nurse counts', () => {
  assert.deepEqual(nurseSpots(world, at, 'two').map((t) => t.map), ['two']);
});
