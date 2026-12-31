// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { together, leagueLegs } from './walk-league-emerald.mjs';

const LOBBY = '16.10';

test('who is on the way to the nurse or the clerk does not turn back for a partner across the room', () => {
  const ctx = { me: [{ pos: { map: LOBBY, x: 9, y: 2, free: true } }, { pos: { map: LOBBY, x: 4, y: 4, free: true } }] };
  const nurse = { id: `nurse:${LOBBY}`, spots: [{ map: LOBBY, x: 3, y: 4, dir: 'UP' }] };
  assert.equal(together(ctx, 1, { map: LOBBY, x: 4, y: 4 }, nurse), nurse);
  assert.equal(together(ctx, 1, { map: LOBBY, x: 15, y: 4 }, { id: 'clerk' }).id, 'clerk');
  // nor who comes back from the training out of attacks, nor who still trains when the partner no longer does
  const back = { id: 'nurse', spots: nurse.spots };
  assert.equal(together(ctx, 1, { map: LOBBY, x: 3, y: 4 }, back, true), back);
  // nor who is on the way to the shop, with the partner already standing by the Center's door
  const shop = { walk: () => false, id: 'map:10.7', errand: true };
  assert.equal(together(ctx, 1, { map: LOBBY, x: 15, y: 4 }, shop), shop);
  // anything else still keeps the guest near
  assert.equal(together(ctx, 1, { map: LOBBY, x: 3, y: 4 }, { id: 'the door' }).id, 'by:9,2');
});

test('who waits by the guards of the League only stands there', () => {
  const objects = [{ lid: 2, x: 16, y: 2 }, { lid: 3, x: 8, y: 1 }];
  const h = new Proxy({
    world: { maps: { get: () => ({ objects, warps: [] }) } },
    around: (map, x, y) => [{ map, x, y: y + 1, dir: 'UP' }],
    center: (id, map) => ({ id, want: () => ({ id: `nurse:${map}` }) }),
  }, { get: (o, key) => o[key] ?? (() => ({ id: key })) });
  const drake = leagueLegs(h).find((leg) => leg.id === 'drake');
  const s = { map: LOBBY, x: 9, y: 2, flag: () => false };
  const ctx = { me: [{ nursed: LOBBY, shopped: true }, { nursed: null, shopped: false }] };
  assert.deepEqual(drake.want(ctx, 0, s), { id: 'aside:league', spots: [{ map: LOBBY, x: 8, y: 2 }] });
  assert.equal(drake.want(ctx, 1, s).id, `nurse:${LOBBY}`);
});
