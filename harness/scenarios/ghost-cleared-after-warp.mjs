// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-cleared-after-warp: no ghost is left behind after a warp. On the home town
// with both ghosts drawn, A takes a warp (the bench's door teleport, warpVia) to the grass spot of the ROM (a route connected to
// the home town on the vanilla games, out of each other's view: the ghost there must go, not stay translated). Each game must
// then hold no ghost of the other within a few frames, and keep none for a second. B then takes the same warp, to the tile
// beside A: both ghosts come back, on the right tiles.
import { pos, posStr, warpVia } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { onPlace } from './leash-radius-stop.mjs';
import { frame, settled, view, where } from './ghost-across-map-connection.mjs';

export const title = 'OV2: no stale ghost after a warp; both back when the two meet again';

// the ghosts e's game holds (live objects with local id 0xF1 or 0xF2)
const ghosts = async (e) => (await view(e, [])).ghosts.length;

export default async function (t, states) {
  const G = PLACE.grass;
  if (!t.check('the ROM has a grass spot to warp to', G?.group !== undefined, JSON.stringify(G))) return;
  const d = await onPlace(states, { state: 'littleroot', wild: true });
  try {
    // both start on the same tile: each ghost is drawn beside its player, so only its presence is checked here
    const both = await d.until(async () => (await ghosts(d.A)) === 1 && (await ghosts(d.B)) === 1, { max: 300 });
    t.check('each game draws its ghost of the other before the warp', both >= 0, JSON.stringify(await frame(d)));
    await warpVia(d.A, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
    const pa = await where(d.A), pb = await where(d.B);
    const rel = await d.B.lua(`local dx, dy = coop.client.geo:rel(coop.client.save:position(), { group = ${pa.group}, map = ${pa.map}, x = ${pa.x}, y = ${pa.y} })
      return tostring(dx) .. "," .. tostring(dy)`);
    t.note(`A ${posStr(pa)}, B ${posStr(pb)}; B places A at offset ${rel}`);
    // warpVia returns 30 frames after A has control: by then the stale ghosts must be gone, and stay gone for a second
    let stale = 0;
    for (let i = 0; i < 60; i += 6) {
      await d.step(6);
      stale += (await ghosts(d.A)) + (await ghosts(d.B));
    }
    t.check('after A\'s warp neither game keeps a ghost of the other', stale === 0, `ghost objects seen over 60 frames: ${stale}`);
    await warpVia(d.B, G.group, G.map, G.x - 1, G.y, { adv: (n) => d.step(n) });
    const back = await settled(d);
    t.check('B warps beside A: both ghosts drawn again on the right tiles', back >= 0, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; ${JSON.stringify(await frame(d))}`);
  } finally { await d.close(); }
}
