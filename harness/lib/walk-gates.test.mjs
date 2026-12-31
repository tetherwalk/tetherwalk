// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { refuge, tilesOf } from './walk-gates.mjs';

// a corridor of one tile with a pocket at its left end's side, far from every gate
const room = (rows) => ({ w: rows[0].length, h: rows.length, col: rows.flatMap((r) => [...r].map((c) => (c === '#' ? 1 : 0))) });
const m = room(['#'.repeat(40), `${'#'.repeat(24)}.....${'#'.repeat(11)}`, `${'#'.repeat(25)}.${'#'.repeat(14)}`, '#'.repeat(40)]);
const still = [0, 0, 0, 0, 0, 0, 0, 0];

test('the tiles of a way start with the one it leaves from', () => {
  assert.deepEqual(tilesOf({ x: 27, y: 1 }, ['LEFT', 'LEFT', 'DOWN']), ['27,1', '26,1', '25,1', '25,2']);
});

test('who gives way goes to the nearest tile off the partner\'s way, never through the partner', () => {
  const way = tilesOf({ x: 27, y: 1 }, ['LEFT', 'LEFT', 'LEFT']);
  assert.deepEqual(refuge(m, { x: 26, y: 1 }, still, way), ['LEFT', 'DOWN']);
  assert.deepEqual(refuge(m, { x: 25, y: 2 }, still, way), []);
  assert.equal(refuge(m, { x: 26, y: 1 }, still, way, new Set(['25,2'])), null);
});
