// SPDX-License-Identifier: GPL-3.0-or-later

// save-blocks-moving: the engine moves its save blocks at every map load and battle start (MoveSaveBlocks_ResetHeap), through the heap,
// for longer than a frame. A crosses maps many times and this counts, from a callback of the bench's own, the frames that end half way:
// (1) there are some (otherwise the rest proves nothing), and never more in a row than the client lets pass; (2) the client did not run
// in any of them; (3) this game's run never read as another one, in either game, so the partner was never refused.
import { Duo } from '../lib/duo.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { setStarted } from './randomizer-scaled-wild.mjs';

export const title = 'frames that end while the engine moves the save blocks are let pass: no false run, no refused partner';

const ROUNDS = Number(process.env.COOP_MOVES ?? 16);

const HEAP = 0x02000000;
const WATCH = `local c, mem, A = coop.client, coop.client.env.mem, require("data.symbols").addr
  local W = { edges = 0, row = 0, max = 0, ran = 0, frames = 0, bad = {}, dg = {}, ndg = 0 }
  _G.MOVING_WATCH = W
  -- the heap's own header is gone while the blocks go through it (read here by itself, so an older client can be measured too)
  local function moving() local w = mem.read32(require("lib.save").HEAP or ${HEAP}); return w ~= 0 and w >> 16 ~= 0xA3A3 end
  local last = c.frame
  callbacks:add("frame", function()
    W.frames = W.frames + 1
    if moving() then
      W.edges, W.row = W.edges + 1, W.row + 1
      if W.row > W.max then W.max = W.row end
      if c.frame ~= last then W.ran = W.ran + 1 end
    else W.row = 0 end
    last = c.frame
    if c.peer_bad then W.bad[tostring(c.peer_bad)] = true end
    local d = c.my_dg and ("%08x"):format(c.my_dg.value) or "none"
    if not W.dg[d] then W.dg[d] = true; W.ndg = W.ndg + 1 end
  end)
  return "ok"`;
const READ = `local W, b, g = MOVING_WATCH, {}, {}
  for k in pairs(W.bad) do b[#b + 1] = k end
  for k in pairs(W.dg) do g[#g + 1] = '"' .. k .. '"' end
  return ('{"edges":%d,"max":%d,"ran":%d,"frames":%d,"limit":%d,"bad":"%s","dg":[%s]}'):format(W.edges, W.max, W.ran, W.frames,
    require("lib.coop").MOVING_MAX or 0, table.concat(b, ","), table.concat(g, ","))`;

export default async function (t, states) {
  t.note('invented setup: A crosses maps by the bench\'s teleport (the game\'s own warp command), not on foot; FLAG_SYS_POKEMON_GET set by hand');
  const d = await Duo.start({ stateA: states.route101 ?? states.littleroot, stateB: states.route101 ?? states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await setStarted(e, 1); // a started game: it has a run to tell
    await d.step(120);
    for (const e of [d.A, d.B]) await e.lua(WATCH);
    const T = PLACE.trade, G = PLACE.grass;
    for (let i = 0; i < ROUNDS; i++) {
      await teleport(d, d.A, T.group, T.map, ...T.a);
      await d.step(7 + i);
      await teleport(d, d.A, G.group, G.map, G.x, G.y);
      await d.step(11 + i);
    }
    await d.step(60);
    const [a, b] = await Promise.all([d.A, d.B].map(async (e) => JSON.parse(await e.lua(READ))));
    const say = (r) => `${r.edges} edges in ${r.frames} frames, at most ${r.max} in a row (limit ${r.limit}), ran in ${r.ran}, runs ${r.dg}, refused "${r.bad}"`;
    t.check('(1) some frames end while the blocks are on the move, and fewer in a row than the limit', a.edges > 0 && a.max < a.limit, say(a));
    t.check('(2) the client ran in none of them', a.ran === 0 && b.ran === 0, `A ran in ${a.ran}, B in ${b.ran}`);
    t.check('(3) one run all along in each game, and no game refused the other', a.dg.length === 1 && b.dg.length === 1 && a.dg[0] !== 'none' && a.bad === '' && b.bad === '',
      `A: ${say(a)}; B: ${say(b)}`);
    t.check('(4) A walked every map and both are still together', (await d.A.lua('return tostring(coop.client.partner_present)')) === 'true'
      && (await pos(d.A)).map === G.map, posStr(await pos(d.A)));
  } finally {
    await d.close();
  }
}
