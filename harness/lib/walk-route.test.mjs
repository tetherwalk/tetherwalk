// SPDX-License-Identifier: GPL-3.0-or-later

// Where the walkthrough's players heal, on synthetic maps (no ROM): node --test harness/lib/walk-route.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RULES } from './nav.mjs';
import { nurseSpots, visit, legs, loneLeader, healing, concede, aside } from './walk-route.mjs';
import { beside } from './walk-league-emerald.mjs';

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

test('a visit to a center ends once its nurse has healed, whatever the HP was', () => {
  const ctx = { world, at: { centers: [one, two], }, me: [{ battles: 0, healWanted: false, visited: null }] };
  const s = { map: 'two', lead: { hp: 20, maxHp: 20 } };
  assert.equal(visit(ctx, 0, s, 'two').id, 'nurse two');
  assert.equal(ctx.me[0].visited, null);
  ctx.me[0].nursed = true; // the runner: her script holds the player
  assert.equal(visit(ctx, 0, s, 'two'), null);
  assert.equal(ctx.me[0].visited, 'two');
});

test('a player with nothing left to do frees the counter for a partner who has to heal', () => {
  const ctx = { world, at, me: [{ healWanted: true }, {}] };
  const spot = { map: 'two', x: 2, y: 2 };
  assert.ok(aside(ctx, 1, spot).walk({ map: 'two', x: 1, y: 4 }) && !aside(ctx, 1, spot).walk({ map: 'two', x: 2, y: 3 }));
  assert.equal(aside(ctx, 1, { ...spot, x: 1 }), null);
  ctx.me[0].healWanted = false;
  assert.equal(aside(ctx, 1, spot), null);
});

test("Radical Red's legs train to the level cap before the first gym, and go on to the second badge", () => {
  const ids = legs(true).map((l) => l.id);
  assert.equal(ids[ids.indexOf('gym') - 1], 'levels');
  assert.equal(ids.at(-1), 'misty');
});

test('against a leader who fights each alone, the guest waits for the host\'s badge', () => {
  const room = center('gym', []);
  const ctx = { world, at: { gym: 'gym' }, me: [{ pos: { badge: false } }, {}] };
  ctx.world = { ...world, maps: new Map([['gym', room]]) };
  const leg = loneLeader(9), s = { map: 'gym', lead: { hp: 20, maxHp: 20 }, badge: false };
  for (const map of ['gym', 'town']) {
    const { walk } = leg.want(ctx, 1, { ...s, map }); // the boss stands at (2,0): wait within the together rule, not beside him
    assert.ok(walk({ map: 'gym', x: 2, y: 3 }));
    assert.ok(!walk({ map: 'gym', x: 2, y: 1 }) && !walk({ map: 'town', x: 2, y: 3 }));
  }
  ctx.me[0].pos.badge = true;
  assert.equal(leg.want(ctx, 1, s).id, 'leader');
});

test("behind the hack's story door, one player wanting the nurse takes both", () => {
  const me = () => ({ battles: 0, healWanted: false, nursed: false, visited: null });
  const ctx = { hack: true, world, at: { centers: [one, two] }, me: [me(), me()] };
  const full = { map: 'town', lead: { hp: 20, maxHp: 20, level: 8 } };
  assert.equal(healing(ctx, 0, full), null);
  healing(ctx, 1, { map: 'town', lead: { hp: 3, maxHp: 20, level: 8 } });
  assert.equal(healing(ctx, 0, full)?.id, 'heal');
  // healed once, not asked again by the other's wish
  ctx.me[0].nursed = true;
  assert.equal(healing(ctx, 0, full), null);
});

test("the hack's shut gym: the museum first, for both, then the leader", () => {
  const room = center('gym', []), museum = { ...center('museum', []), objects: [{ lid: 6, gfx: 1, x: 2, y: 0 }] };
  const ctx = { world: { ...world, maps: new Map([['gym', room], ['museum', museum]]) }, at: { gym: 'gym', museum }, me: [{ pos: { badge: false } }, {}] };
  const s = { map: 'town', lead: { hp: 20, maxHp: 20 }, badge: false, gymShut: true };
  for (const k of [0, 1]) assert.equal(loneLeader(9).want(ctx, k, s).id, 'museum');
  assert.equal(loneLeader(9).want(ctx, 0, { ...s, map: 'gym', gymShut: false }).id, 'leader');
});

test('a fight the walk cannot win: the museum first, then the leader, each as its own script leaves a win', () => {
  assert.equal(concede({ gymShut: true }, 1).what, "the museum's pair battle");
  assert.ok(concede({ gymShut: true }, 1).flags(2336).includes(2336));
  assert.ok(concede({ gymShut: false }, 1).flags(2336).includes(1));
  assert.equal(concede({}, 1), null);
});

test('a partner standing before a story spot does not call back a player on its way to the nurse', () => {
  const s = { map: '0.26', x: 21, y: 111, free: true, ow: true }, want = { id: 'nurse', spots: [] };
  const ctx = { me: [{ changed: 0 }, { jam: 61, changed: 0 }] };
  const other = { p: {}, map: '0.27', x: 11, y: 37, free: true, ow: true };
  assert.equal(beside(ctx, 0, s, other, want, 5000).id, 'map:0.27'); // with nothing else to do, one goes to it
  assert.equal(beside(ctx, 0, s, other, want, 5000, true), want);
  // a partner the game itself holds in a scene is gone to all the same
  assert.equal(beside(ctx, 0, s, { ...other, free: false }, want, 5000, true).id, 'map:0.27');
});
