// SPDX-License-Identifier: GPL-3.0-or-later

// leash-two-doors-trio: three on the home town, A and B each in front of a different house door, C between them. A and B press into
// their doors in the same moment, each taking the other two along. The lower seat leads: B follows A, and C must end with them, once
// with C free and once with C in the start menu (both crossings wait for it).
import { KEY } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { trioStart, travel, leashOn, freeNow, install } from './leash-radius-stop.mjs';
import { exitMat, toMat, holdUntilMap, same, trail } from './leash-doors.mjs';

export const title = 'L2: a trio: two players through two doors in the same moment, and the third goes with the one who leads';

const REACH = 12; // the rule's maximum: both doors and the player between them

// the tiles in front of the other doors of e's map, nearest first (x, y of the warp; the front is the tile below)
async function doors(e) {
  const r = await e.lua(`local follow = require("lib.follow"); local c = coop.client; local mem = c.env.mem; local p = c.save:position()
    local h = follow.header(mem, p.group, p.map); local sb1 = c.save:sb1(); local w, hh = follow.map_size(mem, h); local out = {}
    for y = 0, hh - 1 do for x = 0, w - 1 do
      local d = follow.warp_at(mem, h, x, y, sb1)
      if d then out[#out + 1] = x .. "," .. y .. "," .. d.g .. "," .. d.m end
    end end return table.concat(out, " ")`);
  return r.split(' ').filter(Boolean).map((s) => { const [x, y, g, m] = s.split(',').map(Number); return { x, y, g, m }; });
}

async function settled(d, max = 1500) {
  let still = 0;
  return d.until(async () => {
    const ps = await Promise.all(d.all.map(pos));
    let ok = ps.every((p) => same(p, ps[0]));
    for (const e of d.all) ok = ok && await freeNow(e);
    still = ok ? still + 1 : 0;
    return still >= 60; // nobody is taken somewhere else afterwards
  }, { max });
}

export default async function (t, states) {
  const d = await trioStart(states.littleroot);
  try {
    await d.connectRoom();
    await install(...d.all);
    const [x, y] = PLACE.door;
    const all = await doors(d.A);
    const own = all.find((w) => w.x === x && w.y === y - 1);
    // the town's houses share a map group; Radical Red also has a warp to elsewhere in the town, which nobody enters on foot
    const other = all.filter((w) => own && w.m !== own.m && w.g === own.g).sort((a, b) => Math.abs(a.x - x) + Math.abs(a.y - y) - Math.abs(b.x - x) - Math.abs(b.y - y));
    if (!t.check('the town has a second door', own && other.length > 0, JSON.stringify(all))) return;
    let second = null;
    for (const busy of [false, true]) {
      const tag = busy ? '(2) C in the menu' : '(1) C free';
      if (!(await travel(d, d.A, x, y))) throw new Error(`A cannot reach its door: at ${posStr(await pos(d.A))}`);
      for (const w of second ? [second] : other) if (await travel(d, d.B, w.x, w.y + 1)) { second = w; break; }
      if (!second) throw new Error(`B reaches no other door: at ${posStr(await pos(d.B))}`);
      const mid = Math.round((x + second.x) / 2);
      let there = false;
      for (const [dx, dy] of [[0, 2], [0, 1], [1, 2], [-1, 2], [0, 3], [1, 3], [-1, 3], [2, 2], [-2, 2]]) {
        if (await travel(d, d.C, mid + dx, y + dy, { max: 60 })) { there = true; break; }
      }
      if (!there) throw new Error(`C finds no tile between the doors: at ${posStr(await pos(d.C))}`);
      await leashOn(d, REACH);
      if (busy) {
        await d.C.keys(KEY.START); await d.step(4); await d.C.keys(0); await d.step(30);
        t.check(`${tag}: the menu is open`, !(await freeNow(d.C)));
      }
      const l = d.all.map((e) => e.logs.length);
      const from = await pos(d.A);
      for (const e of [d.A, d.B]) await e.lua('return coop.leash_bench.quiet()');
      await d.A.keys(KEY.UP); await d.B.keys(KEY.UP);
      const f = await d.until(async () => !same(await pos(d.A), from) && !same(await pos(d.B), from), { max: 240 });
      await d.A.keys(0); await d.B.keys(0);
      const [pa, pb] = [await pos(d.A), await pos(d.B)];
      t.check(`${tag}: A and B went through two different doors at once`, f >= 0 && !same(pa, pb), `A ${posStr(pa)}, B ${posStr(pb)}`);
      if (busy) {
        await d.step(120);
        await d.C.keys(KEY.B); await d.step(4); await d.C.keys(0);
      }
      const g = await settled(d);
      const ps = await Promise.all(d.all.map(pos));
      t.check(`${tag}: the three end in A's house`, g >= 0 && ps.every((p) => same(p, pa)),
        `after ${g} frames: ${ps.map(posStr).join(', ')}; A: ${trail(d.A, l[0])}; B: ${trail(d.B, l[1])}; C: ${trail(d.C, l[2])}`);
      t.check(`${tag}: C was not taken to B's door on the way`,
        !d.C.logsSince(l[2]).some((s) => new RegExp(`following the partner to ${pb.group}:${pb.map} `).test(s)), trail(d.C, l[2]));
      if (busy || g < 0) return;
      const mat = await exitMat(d.A);
      if (!mat || !(await toMat(d, d.A, mat)) || !(await holdUntilMap(d, d.A, mat.key)) || (await settled(d)) < 0) throw new Error('the three do not come back out');
    }
  } finally { await d.close(); }
}
