// SPDX-License-Identifier: GPL-3.0-or-later

// The route finder on synthetic maps (no ROM): node --test harness/lib/nav.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RULES, findPath, neighbors, talkSpots, occupied } from './nav.mjs';

// . floor, # wall, , grass, v a ledge jumped downward, D a door, m a mat (arrow warp down), c a counter
const LEGEND = { '.': [0, 0], '#': [1, 0], ',': [0, 0x02], v: [1, 0x3B], D: [1, 0x69], m: [0, 0x65], c: [1, 0x80] };
function map(key, rows, extra = {}) {
  const h = rows.length, w = rows[0].length;
  const m = { key, name: key, w, h, col: new Uint8Array(w * h), elev: new Uint8Array(w * h).fill(3), beh: new Uint16Array(w * h), warps: [], connections: [], objects: [], ...extra };
  rows.forEach((r, y) => [...r].forEach((ch, x) => { [m.col[y * w + x], m.beh[y * w + x]] = LEGEND[ch]; }));
  return m;
}
const world = (...maps) => ({ rules: RULES.frlg, maps: new Map(maps.map((m) => [m.key, m])) });
const at = (mapKey, x, y) => ({ map: mapKey, x, y, z: 3 });
const to = (mapKey, x, y) => (s) => s.map === mapKey && s.x === x && s.y === y;
const dirs = (p) => p.map((s) => s.dir).join(' ');

test('walks around a wall and reports no path into one', () => {
  const w = world(map('a', ['...', '.#.', '...']));
  assert.equal(findPath(w, at('a', 0, 1), to('a', 2, 1)).length, 4);
  assert.equal(findPath(w, at('a', 0, 1), to('a', 1, 1)), null);
  assert.deepEqual(findPath(w, at('a', 0, 0), to('a', 0, 0)), []);
});

test('a blocked tile is walked around', () => {
  const w = world(map('a', ['...', '...']));
  const blocked = (_, x, y) => x === 1 && y === 0;
  assert.equal(dirs(findPath(w, at('a', 0, 0), to('a', 2, 0), { blocked })), 'DOWN RIGHT RIGHT UP');
});

test('a ledge is jumped downward and never climbed', () => {
  const w = world(map('a', ['.', 'v', '.']));
  assert.equal(findPath(w, at('a', 0, 0), to('a', 0, 2)).length, 1);
  assert.equal(findPath(w, at('a', 0, 2), to('a', 0, 0)), null);
});

test('a door is entered from below, its mat leaves below the door outside', () => {
  const out = map('out', ['#D#', '...'], { warps: [{ x: 1, y: 0, warpId: 0, dest: 'in' }] });
  const room = map('in', ['...', '.m.'], { warps: [{ x: 1, y: 1, warpId: 0, dest: 'out' }] });
  const w = world(out, room);
  const there = findPath(w, at('out', 0, 1), to('in', 1, 1));
  assert.equal(dirs(there), 'RIGHT UP');
  assert.deepEqual(there.at(-1).to, { map: 'in', x: 1, y: 1, z: 3 });
  assert.deepEqual(findPath(w, at('in', 1, 1), (s) => s.map === 'out').at(-1).to, { map: 'out', x: 1, y: 1, z: 3 });
});

test('the arrow 0x6E of Emerald leads down into the next map, and is a stair to the right in FireRed', () => {
  const out = map('out', ['.', '.'], { warps: [{ x: 0, y: 1, warpId: 0, dest: 'in' }] });
  out.beh[1] = 0x6E;
  const room = map('in', ['.'], { warps: [{ x: 0, y: 0, warpId: 0, dest: 'out' }] });
  const w = world(out, room);
  const intoRoom = (st) => st.map === 'in';
  assert.equal(dirs(findPath(w, at('out', 0, 0), intoRoom)), 'DOWN RIGHT');
  assert.equal(dirs(findPath({ ...w, rules: RULES.emerald }, at('out', 0, 0), intoRoom)), 'DOWN DOWN');
});

test('a connection crosses the border with its offset', () => {
  const south = map('s', ['....', '....'], { connections: [{ dir: 2, offset: 1, dest: 'n' }] });
  const north = map('n', ['..', '..'], { connections: [{ dir: 1, offset: 1, dest: 's' }] });
  const w = world(south, north);
  assert.equal(dirs(findPath(w, at('s', 2, 0), to('n', 1, 1))), 'UP');
  assert.equal(neighbors(w, at('s', 0, 0)).some((n) => n.to.map === 'n'), false); // x 0 falls outside the north map
});

test('talking across a counter stands two tiles away', () => {
  const m = map('a', ['...', 'ccc', '...']);
  assert.deepEqual(talkSpots(world(m), m, 1, 0).find((s) => s.dir === 'UP'), { x: 1, y: 2, dir: 'UP' });
});

test('a costly tile is walked around when the detour is cheaper', () => {
  const w = world(map('a', ['...', '...']));
  const cost = (s) => (s.x === 1 && s.y === 0 ? 10 : 0);
  assert.equal(dirs(findPath(w, at('a', 0, 0), to('a', 2, 0), { cost })), 'DOWN RIGHT RIGHT UP');
  assert.equal(dirs(findPath(w, at('a', 0, 0), to('a', 1, 0), { cost })), 'RIGHT');
});

test('objects take their tile and a trainer watches the way it faces, up to a wall', () => {
  const m = map('a', ['.....', '...#.'], { objects: [
    { lid: 1, x: 0, y: 0, moveType: 10, trainerType: 1, range: 4 },
    { lid: 2, x: 4, y: 1, moveType: 8, trainerType: 0, range: 0, flag: 5 },
    { lid: 3, x: 2, y: 1, moveType: 1, trainerType: 0, range: 0 },
  ] });
  const all = occupied(m);
  assert.deepEqual([...all.tiles].sort(), ['0,0', '2,1', '4,1']);
  assert.deepEqual([...all.sight].sort(), ['1,0', '2,0', '3,0', '4,0']);
  const some = occupied(m, { shown: (o) => !o.flag, live: [{ lid: 3, x: 3, y: 0 }] });
  assert.deepEqual([...some.tiles].sort(), ['0,0', '3,0']);
  assert.deepEqual([...some.sight].sort(), ['1,0', '2,0']);
});

test('a spin tile carries the player to the stop tile, turning where the next arrow says', () => {
  // arrow right at (1,0), arrow down at (3,0), stop at (3,2)
  const m = map('0.0', ['....', '....', '....']);
  m.beh[1] = 0x54; m.beh[3] = 0x57; m.beh[2 * 4 + 3] = 0x58;
  const right = neighbors(world(m), at('0.0', 0, 0)).find((n) => n.dir === 'RIGHT');
  assert.deepEqual([right.to.x, right.to.y], [3, 2]);
});

test('water is taken only with surf: asked for going on it, walked off it', () => {
  const m = map('0.0', ['....']);
  m.elev.set([3, 1, 1, 3]); m.beh[1] = 0x15; m.beh[2] = 0x15;
  assert.equal(findPath(world(m), at('0.0', 0, 0), to('0.0', 3, 0)), null);
  const path = findPath(world(m), at('0.0', 0, 0), to('0.0', 3, 0), { surf: true });
  assert.deepEqual(path.map((s) => !!s.surf), [true, false, false]);
});
