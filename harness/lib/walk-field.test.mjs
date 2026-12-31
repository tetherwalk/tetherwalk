// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { boss, pushKey, talking, talkTo, mended, stepLeg, train, candied, CAPPED } from './walk-field.mjs';

// a floor of 5x3 with its one person at 2,0
const floor = { w: 5, h: 3, col: new Array(15).fill(0), elev: new Array(15).fill(3), beh: new Array(15).fill(0), objects: [{ lid: 2, x: 2, y: 0 }] };
const ctx = { at: { by: () => ({ key: '1.53' }) }, world: { maps: new Map([['1.53', floor]]), rules: { counter: () => false } } };

test('from another floor the way is to the person, not to any tile of theirs', () => {
  const away = talkTo(ctx, { map: '1.51', live: [] }, 'SilphCo_7F', 2);
  assert.equal(away.walk, undefined);
  assert.ok(away.spots.length && away.spots.every((t) => t.map === '1.53' && Math.abs(t.x - 2) + Math.abs(t.y) === 1));
  assert.equal(away.far, '1.53');
});
test('on the floor itself it is to where the person stands now', () => {
  const here = talkTo(ctx, { map: '1.53', live: [{ map: '1.53', lid: 2, x: 3, y: 1 }] }, 'SilphCo_7F', 2);
  assert.equal(here.id, 'talk 1.53:2 3,1');
  assert.equal(here.far, undefined);
});
test('the host talks to a boss once the partner is near, out of its bag and with nothing to heal', () => {
  const s = { map: '1.53', x: 2, y: 2, live: [] }, me = [{ step: 4, pos: s }, { step: 4, pos: { map: '1.53', x: 3, y: 2 }, macro: {} }];
  const c = { ...ctx, tick: 100, me }, step = boss('SilphCo_7F', 2, () => false), id = () => step.want(c, 0, s).id;
  assert.equal(id(), 'near 1.53:2'); // in its bag
  me[1].macro = null;
  assert.equal(id(), 'near 1.53:2'); // out of it, and maybe about to take another out
  assert.equal(talking(me[0]), false);
  me[1].fit = 96;
  assert.equal(id(), 'boss 1.53:2');
  assert.equal(talking(me[0]), true);
  c.tick = 400; // on its way: the partner no longer looks at its party meanwhile
  assert.equal(id(), 'boss 1.53:2');
  me[0].step = 5;
  assert.equal(talking(me[0]), false);
});

test('a boulder goes up a slope, and from one height to another only by it', () => {
  // a corridor of one tile, from the bottom: the player, the boulder on height 3, a slope, height 4
  const m = { w: 1, h: 6, elev: [4, 4, 4, 0, 3, 3] }, inside = () => false;
  assert.equal(pushKey(m, [0, 5], [0, 4], [0, 1], inside), 'UP');
  assert.equal(pushKey({ ...m, elev: [4, 4, 4, 4, 3, 3] }, [0, 5], [0, 4], [0, 1], inside), null);
  // the last tile may be a hole, at any height
  assert.equal(pushKey({ ...m, elev: [4, 4, 4, 4, 3, 3] }, [0, 5], [0, 4], [0, 3], inside), 'UP');
});

test('a step of `mended` stands still until its player has been looked after, and the next one starts unlooked', () => {
  const leg = stepLeg('t', '', [mended(0.85), mended(0.85)]), me = { mended: false }, ctx = { me: [me] }, s = { free: true, map: '1.78', x: 5, y: 8 };
  assert.equal(leg.want(ctx, 0, s), null);
  assert.equal(me.step, 0);
  assert.equal(leg.list[me.step].mend, 0.85);
  me.mended = true;
  leg.want(ctx, 0, s);
  assert.equal(me.step, 1);
});
test('a training ends at the level cap of the game too, and at once if the cap was already seen', () => {
  const step = train('Route7', 'CeladonCity_PokemonCenter_1F', 36), me = { losses: 4 }, c = { tick: 0, me: [me] };
  const over = (tick, level) => { c.tick = tick; return step.until({ lead: { level } }, 0, c); };
  assert.equal(over(0, 45), false);
  assert.equal(over(CAPPED - 1, 47), false); // a level gained counts anew
  assert.equal(over(CAPPED + 1, 47), false);
  assert.equal(over(2 * CAPPED + 1, 47), true);
  me.losses = 5; // the next loss asks for more, which the game will not give
  assert.equal(over(2 * CAPPED + 2, 47), true);
  me.losses = 0;
  assert.equal(over(2 * CAPPED + 3, 48), true);
});

test('candies: a fainted one is taken to the nurse first, and each lost battle asks for three levels more', () => {
  const nurse = { gfx: 1, x: 7, y: 2 }, center = { key: '10.12', objects: [nurse] };
  const step = candied(3, 50, 'Center'), me = { losses: 0 }, ctx = { me: [me], at: { by: () => center, centers: [center] } };
  const s = (...party) => ({ free: true, map: '1.45', party: party.map(([level, hp]) => ({ level, hp })) });
  me.fed = step; // nothing more to give to the two that stand
  assert.equal(step.until(s([48, 0], [50, 9], [50, 9]), 0, ctx), false);
  assert.equal(step.want(ctx, 0, s([48, 0], [50, 9], [50, 9])).id, 'map 10.12');
  me.healed = true; me.fed = null;
  assert.equal(step.until(s([48, 9], [50, 9], [50, 9]), 0, ctx), false);
  assert.equal(me.healed, false); // the leg's own visit to the nurse is still to be made
  assert.equal(step.want(ctx, 0, s([48, 9], [50, 9], [50, 9])), null);
  assert.equal(step.until(s([50, 9], [50, 9], [50, 0]), 0, ctx), true);
  me.losses = 2;
  assert.equal(step.until(s([55, 9], [56, 9], [56, 9]), 0, ctx), false);
  assert.equal(step.until(s([56, 9], [56, 9], [56, 9]), 0, ctx), true);
});
