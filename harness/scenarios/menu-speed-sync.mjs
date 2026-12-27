// SPDX-License-Identifier: GPL-3.0-or-later

// menu-speed-sync: fast-forward while the players can see each other (both on the home town). The bench does not run either
// game any faster: it checks the limit each client reports to the portal (`x.fm` in the status line).
// (1) A chooses x4 and B x1: A is held to x1, B (who chose the lowest) reports no limit;
// (2) B chooses x4 too: the limit is gone; B goes back to x1: it is in force again;
// (3) A warps to the grass spot, out of B's view: after the calm neither game holds A back;
// (4) B warps beside A: the limit is back;
// (5) A at x8 beside B at x4 is held to x4; (6) B at x8 too: no limit; (7) B at x4 and A out of view: each at its own.
export const unlocked = true;
import { PLACE } from '../lib/addr.mjs';
import { warpVia } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { onPlace } from './leash-radius-stop.mjs';

export const title = 'fast-forward: both run at the lower choice while they can see each other';

const speed = (e, n) => e.lua(`coop.extras({ff=${n}}); return "ok"`);
const limit = (e) => e.lua('local x = coop.client:x_view(); return tostring(x and x.fm)');

export default async function (t, states) {
  const G = PLACE.grass;
  if (!t.check('the ROM has a grass spot to warp to', G?.group !== undefined, JSON.stringify(G))) return;
  const d = await onPlace(states, { state: 'littleroot' });
  try {
    const both = async (a, b) => d.until(async () => (await limit(d.A)) === a && (await limit(d.B)) === b, { max: 300 });
    const seen = async () => `A held to ${await limit(d.A)}, B held to ${await limit(d.B)}`;

    await speed(d.A, 4);
    await speed(d.B, 1);
    const held = await both('1', 'nil');
    t.check('(1) A at x4 beside B at x1: A is held to x1, B has no limit', held >= 0, await seen());

    await speed(d.B, 4);
    const free = await both('nil', 'nil');
    t.check('(2a) B chooses x4 too: the limit is gone', free >= 0, await seen());
    await speed(d.B, 1);
    const again = await both('1', 'nil');
    t.check('(2b) B goes back to x1: A is held again', again >= 0, await seen());

    await warpVia(d.A, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
    const apart = await both('nil', 'nil');
    t.check('(3) A leaves the map: the limit is lifted', apart >= 0, await seen());

    await warpVia(d.B, G.group, G.map, G.x - 1, G.y, { adv: (n) => d.step(n) });
    const back = await both('1', 'nil');
    t.check('(4) B warps beside A: the limit is back', back >= 0, await seen());

    await speed(d.A, 8);
    await speed(d.B, 4);
    const top = await both('4', 'nil');
    t.check('(5) A at x8 beside B at x4: A is held to x4', top >= 0, await seen());
    await speed(d.B, 8);
    const eight = await both('nil', 'nil');
    t.check('(6) B chooses x8 too: no limit', eight >= 0, await seen());
    await speed(d.B, 4);
    // both stand on the grass spot by now: A leaves for the trainer's map, with no door at hand
    const T = PLACE.trainer;
    await teleport(d, d.A, T.group, T.map, T.x, T.y + 1);
    const own = await both('nil', 'nil');
    t.check('(7) A at x8 out of view of B at x4: each at its own', own >= 0, await seen());
  } finally { await d.close(); }
}
