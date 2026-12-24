// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-story-door: leash-story-door's twin on FireRed and LeafGreen. The Viridian City Mart's door is a story door while
// PLACE.parcel's var is 0 (entering starts the clerk's parcel scene). The leash at N = 4, B beside the door. (1) "auto": A's
// crossing is the story follow's (no leash crossing sent), B's game follows through the same warp and both get the parcel
// scene's map. (2) "ask": A is held at the door until B accepts, then the same story crossing.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, warpVia } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { travel, leashOn, install } from './leash-radius-stop.mjs';
import { N, spyCheckpoints, cpSeen, trail } from './leash-doors.mjs';

export const title = 'L2 FireRed: a story door with the leash on stays a story door (auto and ask)';
export function skip() {
  if (!PLACE.parcel || !/^(bpr|bpg)/.test(REC.id)) return 'the Viridian Mart parcel door is FireRed / LeafGreen\'s';
  return undefined;
}

const BESIDE = [[-2, 1], [2, 1], [-1, 2], [1, 2], [0, 2], [-2, 2], [2, 2], [0, 3]];

// the door tile of the town that warps into the parcel's map
async function door(e) {
  const P = PLACE.parcel;
  const r = await e.lua(`local follow = require("lib.follow") local c = coop.client local mem = c.env.mem local p = c.save:position()
    local h = follow.header(mem, p.group, p.map) local sb1 = c.save:sb1() local w, hh = follow.map_size(mem, h)
    for y = 0, hh - 1 do for x = 0, w - 1 do local d = follow.warp_at(mem, h, x, y, sb1)
      if d and d.g == ${P.group} and d.m == ${P.map} then return x .. "," .. y end end end return "-"`);
  if (r === '-') throw new Error(`no door to the mart here: ${posStr(await pos(e))}`);
  return r.split(',').map(Number);
}

const inMart = async (e) => { const p = await pos(e); return p?.group === PLACE.parcel.group && p.map === PLACE.parcel.map; };

async function storyDoor(t, states, mode) {
  const d = await Duo.start({ stateA: states.viridian, stateB: states.viridian });
  try {
    await d.connect();
    await d.step(60);
    const [x, y] = await door(d.A);
    await install(d.A, d.B);
    let beside = false;
    for (const [dx, dy] of BESIDE) if ((beside = await travel(d, d.B, x + dx, y + dy, { max: 80 }))) break;
    if (!beside || !(await travel(d, d.A, x, y + 1))) throw new Error(`not at the door (${x},${y}): A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    await leashOn(d, N);
    if (mode === 'ask') {
      await d.A.lua('coop.client:set_rule("story_follow", "ask")');
      await d.step(30);
    }
    await spyCheckpoints(d.A, d.B);
    await d.step(30);
    const la = d.A.logs.length, lb = d.B.logs.length, tag = `(${mode})`;
    t.note(`${tag} door (${x},${y}): A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    if (mode === 'ask') {
      await d.A.keys(KEY.UP); await d.step(60); await d.A.keys(0); await d.step(20);
      t.check(`${tag} A is held at the story door until B accepts`, !(await inMart(d.A)), posStr(await pos(d.A)));
      await d.B.lua('coop.client:invite_answer(true)');
      await d.step(20);
    }
    await d.A.keys(KEY.UP);
    const inA = await d.until(() => inMart(d.A), { max: 300 });
    await d.A.keys(0);
    const inB = await d.until(() => inMart(d.B), { max: 600 });
    await d.step(60);
    t.check(`${tag} A's crossing is the story follow's, not a leash one`, inA >= 0 && d.A.hasLog(/story follow: crossing to/, la) && !d.A.hasLog(/leash: (crossing|map change)/, la), trail(d.A, la));
    t.check(`${tag} B's game follows through the same warp (the story follow)`, inB >= 0 && d.B.hasLog(/story follow: following the partner to/, lb),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; B: ${trail(d.B, lb)}`);
    const cp = await cpSeen(d.A);
    t.check(`${tag} the "door" autosave is asked, as without the leash`, /\bdoor\b/.test(cp), `A [${cp}]`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await storyDoor(t, states, 'auto');
  await storyDoor(t, states, 'ask');
}
