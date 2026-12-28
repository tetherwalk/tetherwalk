// SPDX-License-Identifier: GPL-3.0-or-later

// story-flag-while-moving: the engine moves its save blocks at every map load (see save-blocks-moving). What the client wrote into them
// half way was lost with their old place, and the change detector then took the missing flag for the player's own clear and told the
// partner: a story flag could vanish from both games, for good. B sets or clears one shared flag of its own in every frame (its client
// looks at every frame here, not at its usual pace, so that some message meets the move), while A crosses maps.
// (1) some frames of A end half way (otherwise the rest proves nothing); (2) B's flags are what B wrote; (3) A's are the same.
import { Duo } from '../lib/duo.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { setStarted } from './randomizer-scaled-wild.mjs';

export const title = 'a story flag that arrives while the engine moves the save blocks is lost in neither game';

const ROUNDS = Number(process.env.COOP_MOVES ?? 16);
const FIRST = 0x500, COUNT = 400; // trainers' flags: shared, and nothing on these maps writes them

// The probe writes a flag nobody shares at each of those frame ends and looks at it later: only a frame that ends before the blocks are
// back in place loses what is written then, and the message has to meet one of these.
const WATCH = `local c = coop.client
  local mem, save, W = c.env.mem, c.save, { edges = 0, lost = 0 }
  _G.MOVE_EDGES = W
  local P, probe = require("lib.flagpolicy"), nil
  for id = 0x100, 0x4FF do if P.flag(id) == 0 then probe = id; break end end
  local want
  callbacks:add("frame", function()
    local w = mem.read32(require("lib.save").HEAP)
    if w ~= 0 and w >> 16 ~= 0xA3A3 then
      W.edges = W.edges + 1
      want = 1 - save:flag(probe)
      save:write_flag(probe, want)
    elseif want then
      if save:flag(probe) ~= want then W.lost = W.lost + 1 end
      want = nil
    end
  end)
  return tostring(probe)`;
// A Leader's mark is left out: with no badge it is never told (lib/flagsync.lua), so written alone it stays in its own game on purpose
// (story-flag-across-a-drop checks that). FLAG_WRITER.leaders holds { mark, badge } per Leader.
export const WRITER = `local c, P = coop.client, require("lib.flagpolicy")
  local W = { ids = {}, want = {}, leaders = {}, i = 0, on = true, writes = 0 }
  _G.FLAG_WRITER = W
  local K, leader = require("data.symbols").const, {}
  for n = 1, 8 do
    local id = K["GYM_LEADER_" .. n] and K.TRAINER_FLAGS_START + K["GYM_LEADER_" .. n]
    if id then leader[id] = true; W.leaders[#W.leaders + 1] = { id, K.BADGE1_FLAG + n - 1 } end
  end
  for id = ${FIRST}, ${FIRST + COUNT - 1} do if P.flag(id) == 1 and not leader[id] then W.ids[#W.ids + 1] = id; W.want[id] = c.save:flag(id) end end
  require("lib.coop").SYNC_EVERY = 1
  callbacks:add("frame", function()
    if not W.on or not c.save:overworld() then return end
    W.i = W.i % #W.ids + 1
    local id = W.ids[W.i]
    W.want[id] = 1 - W.want[id]
    c.save:write_flag(id, W.want[id])
    W.writes = W.writes + 1
  end)
  return tostring(#W.ids)`;
const WANT = 'local o = {}; for _, id in ipairs(FLAG_WRITER.ids) do o[#o + 1] = FLAG_WRITER.want[id] end; return table.concat(o)';
export const HAVE = (ids) => `local o = {}; for _, id in ipairs({${ids}}) do o[#o + 1] = coop.client.save:flag(id) end; return table.concat(o)`;

export default async function (t, states) {
  t.note('invented setup: A crosses maps by the bench\'s teleport (the game\'s own warp command); B\'s trainer flags are written by hand, one a frame');
  const d = await Duo.start({ stateA: states.route101 ?? states.littleroot, stateB: states.route101 ?? states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await setStarted(e, 1);
    await d.step(120);
    d.chunk = 1; // the bench delivers between chunks, always at the same point of a warp: a real network delivers at any frame
    await d.A.lua(WATCH);
    const n = Number(await d.B.lua(WRITER));
    const T = PLACE.trade, G = PLACE.grass;
    for (let i = 0; i < ROUNDS; i++) {
      await teleport(d, d.A, T.group, T.map, ...T.a);
      await d.step(7 + i);
      await teleport(d, d.A, G.group, G.map, G.x, G.y);
      await d.step(11 + i);
    }
    const writes = Number(await d.B.lua('FLAG_WRITER.on = false; return tostring(FLAG_WRITER.writes)'));
    await d.step(180);
    const [edges, lost] = (await d.A.lua('return MOVE_EDGES.edges .. " " .. MOVE_EDGES.lost')).split(' ').map(Number);
    const ids = await d.B.lua('return table.concat(FLAG_WRITER.ids, ",")');
    const [want, a, b] = [await d.B.lua(WANT), await d.A.lua(HAVE(ids)), await d.B.lua(HAVE(ids))];
    const list = ids.split(',');
    const off = (have) => list.filter((_, i) => have[i] !== want[i]).map((id) => Number(id).toString(16));
    t.check('(1) some frames of A end while its blocks are on the move', edges > 0 && writes > n / 2, `${edges} edges, a write is lost in ${lost} of them; ${writes} writes over ${n} flags`);
    t.check('(2) B keeps every flag it wrote', want.length === list.length && off(b).length === 0, `${off(b).length} differ: ${off(b).slice(0, 8)}`);
    t.check('(3) A has them all too', off(a).length === 0, `${off(a).length} differ: ${off(a).slice(0, 8)}`);
  } finally {
    await d.close();
  }
}
