// SPDX-License-Identifier: GPL-3.0-or-later

// leash-map-change-no-warp: Fly, Teleport, Dig, an Escape Rope or a whiteout move a player
// to another map without a door. With the leash on, the partner is taken along to the arrival tile (warp only) and the one who went
// waits there held until it arrives. (1) "Fly": A is moved by a bench warp script (a CMD_SCENE warp, as lib/story-case.mjs's
// teleport; no warp tile under A) to the grass route, a map connected to the home town but far from the edge, so it is no walk
// across the connection. (2) Both change map at the same moment (a pair whiteout, both flying): one game leads, the other drops its
// own pull, and nobody stays held. (3) A whiteout: the game's own CB2_WhiteOut (as lib/coop_pick.lua runs it for a trio's reserve; a
// bench write) takes A to its heal location; a game whose data lacks the routine (Radical Red) skips this part.
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { leashOn, travel, freeNow, install } from './leash-radius-stop.mjs';
import { together, same, trail, N } from './leash-doors.mjs';

export const title = 'L2: Fly and a whiteout take the partner along (warp only); both at once does not deadlock';

// a warp script (opcode 0x39 warp g m 0xFF x y, waitstate, end) started as a scene in e's game: the bench's Fly
export async function benchWarp(e, g, m, x, y) {
  await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local b = string.pack("<BBBBI2I2BB", 0x39, ${g}, ${m}, 0xFF, ${x}, ${y}, 0x27, 0x02)
    for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
    coop.client.box:send({ cmd = mb.CMD.SCENE, go = base }) return "ok"`);
}

// the game's own whiteout in e (false when its data has no CB2_WhiteOut)
async function whiteOut(e) {
  return (await e.lua(`local cb = require("lib.names")("CB2_WhiteOut"); if not cb then return "no" end
    local A = require("data.symbols").addr; local tune = require("lib.tune"); local m = coop.client.env.mem
    m.write8(A.gMain + tune.GMAIN_STATE, 0); m.write32(A.gMain + 4, cb); return "yes"`)) === 'yes';
}

const state = (e) => e.lua(`local c = coop.client; local A = require("data.symbols").addr; local m = c.env.mem
  return "${e.name}: lock " .. m.read8(A.sLockFieldControls) .. " ctx " .. m.read8(A.sGlobalScriptContextStatus) .. " ow " .. tostring(c.save:overworld())
    .. " wait " .. tostring(c.wait and c.wait.locked) .. " fin " .. tostring(c.follow_in ~= nil) .. " f " .. tostring(c.follow ~= nil) .. " l " .. tostring(c.lead ~= nil)
    .. " pend " .. tostring(c.pending and c.pending.cmd) .. " hold " .. tostring(c.holding)`);
const settled = async (e) => (await e.lua(`local c = coop.client
  return tostring(c.wait == nil and c.follow_in == nil and c.follow == nil and c.lead == nil)`)) === 'true';

// e lands on a new map (not p0's): its position once the game is back in the overworld, or null
async function landed(d, e, p0, max = 900) {
  const f = await d.until(async () => { const p = await pos(e); return p && !same(p, p0) && (await inOverworld(e)); }, { max });
  return f < 0 ? null : pos(e);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await install(d.A, d.B);
    const home = await pos(d.A);
    if (!(await travel(d, d.B, home.x + 1, home.y))) await travel(d, d.B, home.x - 1, home.y);
    await leashOn(d, N);
    const G = PLACE.grass;

    // (1) "Fly" to the grass route
    let la = d.A.logs.length, lb = d.B.logs.length;
    await benchWarp(d.A, G.group, G.map, G.x, G.y);
    const land = await landed(d, d.A, home);
    const rel = land && await d.A.lua(`local dx, dy = coop.client.geo:rel({ group = ${home.group}, map = ${home.map}, x = ${home.x}, y = ${home.y} },
      { group = ${land.group}, map = ${land.map}, x = ${land.x}, y = ${land.y} }) return dx and (dx .. "," .. dy) or "not connected"`);
    t.note(`(1) A flew from ${posStr(home)} to ${posStr(land)}; across a connection: ${rel}`);
    let f = await together(d);
    let [pa, pb] = [await pos(d.A), await pos(d.B)];
    t.check('(1) Fly: A\'s game sends a warp-only pull ("map change")', d.A.hasLog(new RegExp(`leash: map change to ${G.group}:${G.map}\\b`), la), trail(d.A, la));
    t.check('(1) Fly: B\'s game takes B to A\'s arrival tile (warp, no walk), and A\'s wait ends', f >= 0 && same(pa, pb) && land && pb.x === land.x && pb.y === land.y
      && d.B.hasLog(/leash: following the partner to .*warp, no walk/, lb), `after ${f} frames: A ${posStr(pa)}, B ${posStr(pb)}; B: ${trail(d.B, lb)}`);
    t.check('(1) nothing left pending in either game', (await settled(d.A)) && (await settled(d.B)), `A: ${trail(d.A, la)}`);

    // (2) both change map at once: back to the home town, the same frame
    await d.step(60);
    const from = await pos(d.A);
    la = d.A.logs.length; lb = d.B.logs.length;
    const [hx, hy] = PLACE.door;
    await Promise.all([benchWarp(d.A, home.group, home.map, hx, hy), benchWarp(d.B, home.group, home.map, hx, hy)]);
    await landed(d, d.A, from); await landed(d, d.B, from);
    f = await together(d, { max: 1800 });
    [pa, pb] = [await pos(d.A), await pos(d.B)];
    const lead = d.A.hasLog(/both crossed at once, this game leads/, la) || d.B.hasLog(/both crossed at once, this game leads/, lb);
    t.note(`(2) A: ${trail(d.A, la)}; B: ${trail(d.B, lb)}`);
    t.check('(2) both at once: both end on the home town, free, nothing pending (one game led)', f >= 0 && same(pa, pb) && pa.map === home.map
      && (await freeNow(d.A)) && (await freeNow(d.B)) && (await settled(d.A)) && (await settled(d.B)), `after ${f} frames: A ${posStr(pa)}, B ${posStr(pb)}; tie-break logged ${lead}`);

    // (3) a whiteout
    await d.step(60);
    const route = await pos(d.A); // the home town, after (2)
    la = d.A.logs.length; lb = d.B.logs.length;
    if (!(await whiteOut(d.A))) t.note('(3) skipped: this game\'s data has no CB2_WhiteOut (part (1) covers the same map change)');
    else {
      const heal = await landed(d, d.A, route, 1500);
      // B is pulled to A's heal tile and goes free. A's own freedom is not checked: the bench forces the routine from the field (no
      // battle behind it) and FireRed's arrival script at home then never ends, the leash on or off
      f = await d.until(async () => { const q = await pos(d.B); return same(q, heal) && (await inOverworld(d.B)) && (await freeNow(d.B))
        && (await settled(d.A)) && (await settled(d.B)); }, { max: 1800 });
      [pa, pb] = [await pos(d.A), await pos(d.B)];
      t.check('(3) whiteout: A wakes up on another map and its game sends a warp-only pull', heal && d.A.hasLog(/leash: map change to/, la), `A ${posStr(heal)}; ${trail(d.A, la)}`);
      t.check('(3) whiteout: B is taken along to A\'s heal tile, free, and nothing is left pending', f >= 0 && same(pb, heal) && pb.x === heal.x && pb.y === heal.y
        && (await settled(d.A)) && (await settled(d.B)),
        `after ${f} frames: A ${posStr(pa)}, B ${posStr(pb)}; B: ${trail(d.B, lb)}; ${await state(d.A)}; ${await state(d.B)}`);
    }

  } finally { await d.close(); }
}
