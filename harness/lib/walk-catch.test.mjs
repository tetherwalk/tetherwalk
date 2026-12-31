// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { drill, recruit, season } from './walk-catch.mjs';
import { CAPPED } from './walk-field.mjs';

test('a training on a cave floor walks there from the center, and takes its spot once on it', () => {
  const step = drill('VictoryRoad_1F', 'ViridianCity_PokemonCenter_1F', 88, { here: true });
  const ctx = { at: { by: () => ({ key: '1.39' }) }, me: [{}, {}] }, at = (map, x, y) => ({ map, x, y, party: [{ hp: 10, level: 80 }], lead: { hp: 10, maxHp: 10, level: 80 } });
  assert.equal(step.want(ctx, 0, at('5.4', 7, 4)).id, 'map 1.39');
  assert.deepEqual(step.want(ctx, 0, at('1.39', 11, 18)).grind, { map: '1.39', x: 11, y: 18, r: 3 });
});

test('a drill ends when no level has been gained for long: the cap of the game', () => {
  const step = drill('Route7', 'CeladonCity_PokemonCenter_1F', 60, { count: 2 }), ctx = { tick: 0, me: [{}] }, s = { party: [{ level: 47 }, { level: 47 }] };
  assert.equal(step.until(s, 0, ctx), false);
  ctx.tick = CAPPED + 1;
  assert.equal(step.until(s, 0, ctx), true);
});

test('with the last ball gone the search for a Pokemon ends, once back from the nurse', () => {
  const step = recruit('Route13', 'FuchsiaCity_PokemonCenter_1F', [771], undefined, { who: 0 })[1];
  const until = (me) => step.until({ party: [{ species: 3 }] }, 0, { me: [me, {}] });
  assert.equal(until({ noBalls: false }), false);
  assert.equal(until({ noBalls: true }), true);
  assert.equal(until({ noBalls: true, low: true }), false);
});

test('a second hunt on a map already hunted on is taken in turns too', () => {
  const center = 'LavenderTown_PokemonCenter_1F', hunt = (species) => recruit('PokemonTower_6F', center, [species], null, { here: true });
  const ctx = { at: { by: () => ({ key: '8.0' }) }, me: [{}, {}] }, home = { map: '8.0', x: 7, y: 4, party: [{ species: 442 }] };
  const [first, , last] = hunt(442);
  assert.equal(first.until(home, 1, ctx), false);
  last.until(home, 0, ctx);
  assert.equal(first.until(home, 1, ctx), true);
  assert.equal(hunt(937)[0].until(home, 1, ctx), false);
});

test('the training for effort points ends when all six have them, or when none are gained for long', () => {
  const step = season('VictoryRoad_1F', 'ViridianCity_PokemonCenter_1F', 450), ctx = { tick: 0, me: [{}] }, s = (...n) => ({ party: n.map((effort) => ({ effort, hp: 1 })) });
  assert.equal(step.until(s(510, 0), 0, ctx), false);
  assert.equal(step.until(s(510, 450), 0, ctx), true);
  assert.equal(step.until(s(510, 449), 0, ctx), false);
  ctx.tick = CAPPED + 1;
  assert.equal(step.until(s(510, 449), 0, ctx), true);
});
