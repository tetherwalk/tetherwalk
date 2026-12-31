// SPDX-License-Identifier: GPL-3.0-or-later

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { solveBoulders } from './walk-boulders.mjs';
import { RULES } from './nav.mjs';

// '#' wall, 'o' boulder, '@' player, 'G' goal
function room(rows) {
  const w = rows[0].length, h = rows.length, m = { key: 'r', w, h, col: new Uint8Array(w * h), elev: new Uint8Array(w * h).fill(3), beh: new Uint16Array(w * h), warps: [], connections: [], objects: [] };
  const rocks = [];
  let from, goal;
  rows.forEach((r, y) => [...r].forEach((c, x) => {
    if (c === '#') m.col[y * w + x] = 1;
    if (c === 'o') rocks.push({ x, y });
    if (c === '@') from = { map: 'r', x, y, z: 3 };
    if (c === 'G') goal = (t) => t.x === x && t.y === y;
  }));
  return { world: { maps: new Map([['r', m]]), rules: RULES.emerald }, rocks, from, goal };
}

test('a boulder in a corridor is pushed out of the way', () => {
  const r = room(['#####', '@.o.G', '##.##', '#####']);
  const p = solveBoulders(r.world, r.from, r.rocks, r.goal);
  assert.equal(p, null, 'pushed along the corridor it still stands before the goal');
});

test('a boulder is pushed into a niche and the way is free', () => {
  const r = room(['##.##', '#.o.G', '##@##']);
  const p = solveBoulders(r.world, r.from, r.rocks, r.goal);
  assert.ok(p);
  assert.equal(p.filter((m) => m.push).length, 1);
  assert.equal(p[0].dir, 'UP');
});

test('no boulder goes where a rock to smash still stands; smashed first, it may', () => {
  const r = room(['##.##', '#.o.G', '##@##']);
  assert.equal(solveBoulders(r.world, r.from, r.rocks, r.goal, { clearable: new Set(['2,0']) }), null, 'the only push is into the rock');
  const open = room(['#..##', '#.o.G', '#.@##']);
  const p = solveBoulders(open.world, open.from, open.rocks, open.goal, { clearable: new Set(['2,0']) });
  assert.ok(p, 'round to the rock, over it, and the boulder is pushed down');
});

// Seafloor Cavern: the two players stood on both sides of one boulder and pushed it at each other for ever
test('a boulder is not pushed onto the partner: the way round pushes from their side', () => {
  const r = room(['###G###', '###.###', '#@.o..#', '#.....#', '#######']);
  const rocks = [{ x: 3, y: 2 }], held = (x, y) => x === 4 && y === 2;
  assert.deepEqual(solveBoulders(r.world, { ...r.from, x: 2 }, rocks, r.goal)?.[0], { dir: 'RIGHT', push: true });
  const p = solveBoulders(r.world, { ...r.from, x: 2 }, rocks, r.goal, { held });
  assert.ok(p, 'there is a way round');
  assert.ok(!p[0].push, 'it starts by walking away');
});
