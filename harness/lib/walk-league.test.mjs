// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { ahead, called, comesOut, escorted, fetches, goneBack, halfway, ready, roadShut } from './walk-league.mjs';

const at = { by: (name) => ({ key: name }) };
const step = fetches('Town', 'Deck', { until: () => false, want: () => ({ id: 'the scene' }) });
const wants = (ctx, k) => step.want(ctx, k, { map: ctx.me[k].pos.map }).id;

test('who is aboard walks all the way out for a partner thrown back to town, and they board together', () => {
  const ctx = { at, me: [{ pos: { map: 'Corridor' } }, { pos: { map: 'Corridor' } }] };
  assert.equal(wants(ctx, 0), 'the scene');
  ctx.me[1].pos.map = 'Town'; // lost a battle alone
  assert.equal(wants(ctx, 0), 'map Town');
  assert.equal(wants(ctx, 1), 'the scene');
  ctx.me[0].pos.map = 'Deck'; // on the way out it does not turn back
  assert.equal(wants(ctx, 0), 'map Town');
  ctx.me[0].pos.map = 'Town';
  assert.equal(wants(ctx, 0), 'the scene');
  ctx.me[0].pos.map = 'Deck'; // boarding one door ahead of the partner is no reason to go back
  assert.equal(wants(ctx, 0), 'the scene');
});

test('whoever woke up in the center goes out to the street while the partner is still aboard, and heals once both are ashore', () => {
  const last = comesOut('Town', { until: () => true, want: () => ({ id: 'the nurse' }) });
  const ctx = { at, me: [{ pos: { map: 'SSAnne_1F_Corridor' } }, { pos: { map: 'Center' } }] };
  assert.equal(last.until(ctx.me[1].pos, 1, ctx), false);
  assert.equal(last.want(ctx, 1, ctx.me[1].pos).id, 'map Town');
  assert.equal(last.want(ctx, 0, ctx.me[0].pos).id, 'the nurse');
  ctx.me[0].pos.map = 'Town';
  assert.equal(last.until(ctx.me[1].pos, 1, ctx), true);
  assert.equal(last.want(ctx, 1, ctx.me[1].pos).id, 'the nurse');
});

test('nobody goes into the League before the last battle of the partner is settled', () => {
  const ctx = { at, me: [{ step: 10, pos: { map: 'Center' } }, { step: 18, fought: 'Champion', pos: { map: 'Center' } }] };
  assert.equal(ready.until(ctx.me[0].pos, 0, ctx), false); // beaten and just awake at the counter: its steps are still the room's
  Object.assign(ctx.me[1], { step: 0, fought: null });
  assert.equal(ready.until(ctx.me[0].pos, 0, ctx), false);
  ctx.me[1].step = 10;
  assert.equal(ready.until(ctx.me[0].pos, 0, ctx), true);
});

test('who waits at the counter goes for a partner held on the way back, not for one still fighting in the League', () => {
  const ctx = { at, tick: 0, me: [{ step: 10, pos: { map: 'Center', x: 1, y: 1 } }, { step: 21, titled: true, pos: { map: 'PokemonLeague_ChampionsRoom', x: 6, y: 9 } }] };
  const later = () => { ready.want(ctx, 0, ctx.me[0].pos); ctx.tick += 400; return ready.want(ctx, 0, ctx.me[0].pos); };
  assert.equal(later(), null);
  ctx.me[1].pos = { map: 'VictoryRoad_2F', x: 40, y: 10 };
  assert.equal(later().id, 'at the partner\'s side');
});

test('the boulders are pushed again once their pusher is back on the route that puts them back', () => {
  const list = [{ heal: true }, { pushes: true }, { pushes: true }, {}], ctx = { at, me: [{ step: 1 }, { step: 1 }] };
  const walk = (k, ...maps) => maps.map((map) => roadShut(ctx, k, { map }, list)).at(-1);
  assert.equal(walk(1, 'Route22_NorthEntrance', 'Route23'), false); // on the way in for the first time: nothing done yet
  ctx.me[1].step = 2;
  assert.equal(walk(1, 'VictoryRoad_1F'), false);
  assert.equal(walk(1, 'ViridianCity', 'Route22_NorthEntrance', 'Route23'), true); // beaten, and on the way back
  assert.equal(walk(1, 'VictoryRoad_1F', 'Route23'), true); // out for the partner
  assert.equal(walk(1, 'Route23'), false); // told once: what is pushed with somebody still on the road stands
  assert.equal(walk(1, 'VictoryRoad_2F', 'Route23'), false); // out at the cave's far end
  assert.equal(walk(0, 'ViridianCity', 'Route22_NorthEntrance', 'Route23'), true); // the first one beaten shuts them for both
});

test('the second player goes back out of the cave for a partner beaten alone, all the way', () => {
  const ctx = { at, me: [{ pos: { map: 'VictoryRoad_1F' } }, {}] };
  assert.equal(goneBack(ctx, { map: 'VictoryRoad_2F' }), false);
  ctx.me[0].pos.map = 'ViridianCity';
  assert.equal(goneBack(ctx, { map: 'Route23' }), false); // not yet in: the partner catches up by itself
  assert.equal(goneBack(ctx, { map: 'VictoryRoad_2F' }), true);
  assert.equal(goneBack(ctx, { map: 'Route23' }), true); // out of the cave, it does not turn round before they have met
  Object.assign(ctx.me[0].pos, { x: 7, y: 4 });
  assert.equal(goneBack(ctx, { map: 'ViridianCity', x: 7, y: 9 }), true);
  assert.equal(goneBack(ctx, { map: 'ViridianCity', x: 7, y: 7 }), false); // met: the second leads the way again
  assert.equal(goneBack(ctx, { map: 'ViridianCity', x: 7, y: 9 }), false);
  ctx.me[0].pos.map = 'Route23';
  assert.equal(goneBack(ctx, { map: 'Route23' }), false);
});

test('the second player waits by the mouth of the cave for the first, and fetches them only once they stand held', () => {
  const road = { key: 'Route23', warps: [{ x: 5, y: 28, dest: 'VictoryRoad_1F' }] };
  const ctx = { at, tick: 0, world: { maps: new Map([['Route23', road]]) }, me: [{ pos: { map: 'Gate', x: 7, y: 10 } }, {}] };
  assert.equal(ahead(ctx, { map: 'ViridianCity', x: 1, y: 1 }), null); // on the way up it never turns back: they would pass each other at a door
  assert.equal(ahead(ctx, { map: 'VictoryRoad_1F', x: 1, y: 1 }), null); // inside already: `goneBack` looks after it
  const wait = ahead(ctx, { map: 'Route23', x: 8, y: 150 });
  assert.equal(wait.walk({ map: 'Route23', x: 5, y: 31 }), true);
  assert.equal(wait.walk({ map: 'VictoryRoad_1F', x: 5, y: 28 }), false);
  ctx.tick = 299;
  ctx.me[0].pos = { map: 'Gate', x: 7, y: 9 }; // still coming
  ahead(ctx, { map: 'Route23', x: 5, y: 31 });
  ctx.tick = 599;
  const fetch = ahead(ctx, { map: 'Route23', x: 5, y: 31 });
  assert.equal(fetch.walk({ map: 'Gate', x: 7, y: 8 }), true);
  assert.ok(ahead(ctx, { map: 'Elsewhere', x: 1, y: 1 })); // all the way to them
  const step = escorted({ until: () => false, want: () => null });
  assert.equal(step.want({ ...ctx, me: [ctx.me[0], { ...ctx.me[1], pos: { map: 'Elsewhere', x: 1, y: 1 } }] }, 0, { map: 'Gate', x: 7, y: 9, live: [] }), null);
  assert.equal(ahead(ctx, { map: 'Gate', x: 7, y: 8 }), null); // met: up together
  ctx.me[0].pos = { map: 'Route23', x: 8, y: 150 };
  assert.equal(ahead(ctx, { map: 'Route23', x: 5, y: 31 }), null);
});

test('a boulder left half way in this game alone is walked away from until it is out of sight', () => {
  const floor = { key: '1.39', objects: [{ lid: 5, gfx: 97, x: 7, y: 18 }] };
  const ctx = { at: { by: () => floor }, me: [{ path: [{ to: { map: '1.39', x: 8, y: 19 } }] }, { pos: { map: '1.40', x: 1, y: 1 } }] };
  const s = (x, y) => ({ map: '1.39', x: 9, y: 19, live: x === undefined ? [] : [{ lid: 5, map: '1.39', x, y }] });
  assert.equal(halfway(ctx, 0, s(7, 18)), null); // at its first place: the way goes round it
  ctx.me[1].pos.map = '1.39';
  assert.equal(halfway(ctx, 0, s(8, 19)), null); // the partner is still pushing it
  ctx.me[1].pos.map = '1.40';
  assert.equal(halfway(ctx, 0, s(8, 19)).lid, 5);
  ctx.me[0].path = null;
  assert.equal(halfway(ctx, 0, s(8, 19)).lid, 5); // on the way off the screen
  assert.equal(halfway(ctx, 0, s()), null);
});

test('the first player leaves the tile the second has to push from', () => {
  const ctx = { at, me: [{}, { noPush: true, pos: { map: 'VictoryRoad_1F', x: 10, y: 19 } }] }, step = escorted({ until: () => false, want: () => null });
  const want = step.want(ctx, 0, { map: 'VictoryRoad_1F', x: 11, y: 20, live: [] });
  assert.equal(want.walk({ map: 'VictoryRoad_1F', x: 10, y: 20 }), false);
  assert.equal(want.walk({ map: 'VictoryRoad_1F', x: 6, y: 19 }), true);
  ctx.me[1].noPush = false;
  ctx.me[1].path = null;
  ctx.at = { by: (name) => ({ key: name, objects: [] }) };
  assert.equal(step.want(ctx, 0, { map: 'VictoryRoad_1F', x: 11, y: 20, live: [] }), null);
});

test('inside Victory Road the second player ends its pushes first: they are what opens the way to a partner held at its exit', () => {
  const ctx = { tick: 1000, at: { by: (name) => ({ key: name }) }, list: [{ pushes: true }, {}],
    me: [{ pos: { map: 'VictoryRoad_2F', x: 47, y: 12 }, parted: 9, partedAt: 995 }, { step: 0, pos: { map: 'VictoryRoad_3F', x: 19, y: 14 } }] };
  const go = () => called(ctx, 1, ctx.me[1].pos)?.id ?? null, side = 'at the partner\'s side';
  assert.equal(go(), null);
  ctx.me[1].step = 1; // the pushes over
  assert.equal(go(), side);
  Object.assign(ctx.me[1], { step: 0, goes: null }); ctx.me[0].pos.map = 'Route22'; // held outside: it is fetched as ever
  assert.equal(go(), side);
});

test('a partner told for long that the story only goes on together is fetched, and kept company while the scene starts', () => {
  const ctx = { tick: 1000, me: [{ pos: { map: 'Forest', x: 5, y: 5 }, parted: 3, partedAt: 995 }, { pos: { map: 'Gym', x: 1, y: 1 } }] };
  const go = (k) => called(ctx, k, ctx.me[k].pos)?.id ?? null, side = 'at the partner\'s side';
  assert.equal(go(1), null); // told a few times only
  ctx.me[0].parted = 8;
  assert.equal(go(1), side);
  assert.equal(go(0), null);
  ctx.tick += 900; // on the way, though the other is quiet meanwhile
  assert.equal(go(1), side);
  ctx.me[1].pos = { map: 'Forest', x: 6, y: 5 };
  assert.equal(go(1), side);
  ctx.tick += 60;
  assert.equal(go(1), null);
  Object.assign(ctx.me[0], { parted: 9, partedAt: ctx.tick }); Object.assign(ctx.me[1], { parted: 9, partedAt: ctx.tick, pos: { map: 'Gym', x: 1, y: 1 } });
  assert.equal(go(0), null); // both held: only the second goes
  assert.equal(go(1), side);
  Object.assign(ctx.me[1], { pathId: side, noPath: 8 }); // no way is known to it: its own steps go on, and it is tried again later
  assert.equal(go(1), null);
  ctx.tick += 299; ctx.me[0].partedAt = ctx.tick;
  assert.equal(go(1), null);
  ctx.tick += 1;
  assert.equal(go(1), side);
});
