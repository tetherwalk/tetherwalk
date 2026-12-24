// SPDX-License-Identifier: GPL-3.0-or-later

// leash-door-back-more: the way back where leash-door-back (a house door) does not go. Both players are in the home house first.
// (1) A leaves by the exit mat while B has the start menu open: B held takes A back in. (2) The same on the stairs behind the door
// (FireRed's family and Radical Red: directional stairs).
// (3) The race: B closes its menu, so B's game sets out after A, around the frame A's hold completes (several offsets). Either A
// goes back or the wait goes on until B arrives: both end on one map, free.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { freeNow, travel, leashOn, STEP } from './leash-radius-stop.mjs';
import { atDoor, holdUntilMap, together, same, trail, N } from './leash-doors.mjs';

export const title = 'L2: B held takes the first one back through an exit mat and the stairs, and the race with a partner setting out';

const waiting = async (e) => (await e.lua('return tostring(coop.client.wait ~= nil)')) === 'true';
const tapKey = async (d, e, k, after = 40) => { await e.keys(KEY[k]); await d.step(6); await e.keys(0); await d.step(after); };
// the warps of e's map that leave it: { x, y, g, m, arrow }
async function warps(e) {
  const r = await e.lua(`local follow = require("lib.follow"); local c = coop.client; local mem = c.env.mem; local p = c.save:position()
    local h = follow.header(mem, p.group, p.map); local sb1 = c.save:sb1(); local w, hh = follow.map_size(mem, h); local out = {}
    for y = 0, hh - 1 do for x = 0, w - 1 do
      local d = follow.warp_at(mem, h, x, y, sb1)
      if d then out[#out + 1] = table.concat({ x, y, d.g, d.m, follow.arrow(mem, h, x, y) or 0, follow.behavior(mem, h, x, y) or 0 }, ",") end
    end end return table.concat(out, ";")`);
  return r.split(';').filter(Boolean).map((s) => { const [x, y, g, m, arrow, b] = s.split(',').map(Number); return { x, y, g, m, arrow, b }; });
}
// FireRed's directional stairs (metatile behaviours 0x6C-0x6F) fire only toward their own side
const STAIR = { 0x6C: 'RIGHT', 0x6D: 'LEFT', 0x6E: 'RIGHT', 0x6F: 'LEFT' };
const KEYS = ['', 'DOWN', 'UP', 'LEFT', 'RIGHT'];
// A on a tile beside the warp, having walked there (the way back ends on the last free tile it stood on); returns the key onto it
async function beside(d, e, w) {
  if (w.arrow) {
    for (const [dir, n] of [['UP', 2], ['LEFT', 1], ['RIGHT', 1]]) await d.walk(e, dir, n); // off the mat A arrived on
    await d.step(30);
    const p = await pos(e), [dx, dy] = STEP[w.arrow];
    if (p.x === w.x && p.y === w.y) return null;
    return (await travel(d, e, w.x - dx, w.y - dy, { max: 40 })) ? KEYS[w.arrow] : null;
  }
  for (const g of STAIR[w.b] ? [KEYS.indexOf(STAIR[w.b])] : [1, 2, 3, 4]) {
    const [dx, dy] = STEP[g];
    if (await travel(d, e, w.x - dx, w.y - dy, { max: 40 })) return KEYS[g];
  }
  // Emerald's house stairs: the tile under them has its own elevation, which the path finder refuses, and is walked onto by hand
  if (!(await travel(d, e, w.x, w.y + 2, { max: 40 }))) return null;
  const q = await d.walk(e, 'UP', 1);
  return q.x === w.x && q.y === w.y + 1 ? 'UP' : null;
}
// B next to A's warp, out of its way
async function near(d, a, w) {
  for (const [dx, dy] of [[-2, 0], [2, 0], [-2, -1], [2, -1], [0, -2], [-1, -2], [1, -2], [-3, 0], [3, 0], [-2, 1], [2, 1], [0, 2]]) {
    const q = await pos(a);
    if (w.x + dx === q.x && w.y + dy === q.y) continue;
    if (await travel(d, d.B, w.x + dx, w.y + dy, { max: 30 })) return true;
  }
  return false;
}
// both into the house through its door, the leash pulling B
async function inside(t, d) {
  await atDoor(d);
  if (!(await holdUntilMap(d, d.A, 'UP')) || (await together(d)) < 0) return t.check('both in the house', false, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
  await d.step(30);
  return true;
}

// pick: the warp of the house for this part
async function back(t, states, label, pick) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    if (!(await inside(t, d))) return;
    const list = await warps(d.A), w = pick(list, await pos(d.A));
    if (!w) { t.check(`(${label}) the house has this warp`, false, JSON.stringify(list)); return; }
    await leashOn(d, 0); // the way across the room is longer than the leash
    const key = await beside(d, d.A, w);
    const b = key && (await near(d, d.A, w));
    await leashOn(d, N);
    if (!t.check(`(${label}) A beside the warp (${w.x},${w.y}) behaviour 0x${w.b.toString(16)}, B near`, key && b, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`)) return;
    await tapKey(d, d.B, 'START');
    const front = await pos(d.A), stay = await pos(d.B), la = d.A.logs.length, lb = d.B.logs.length;
    t.check(`(${label}) A takes it while B has the start menu open`, await holdUntilMap(d, d.A, key), posStr(await pos(d.A)));
    await d.until(() => inOverworld(d.A), { max: 300 });
    await d.step(150);
    const far = await pos(d.A);
    t.check(`(${label}) A waits held on the far side`, await waiting(d.A), `${posStr(far)}; A: ${trail(d.A, la)}`);
    if (d.A.logsSince(la).some((l) => l.startsWith('story follow: crossing'))) {
      // a story crossing is not a leash wait: no way back is offered, the partner comes after once free
      t.note(`(${label}) the stairs lead to a story scene on this state: no way back there, B follows`);
      await tapKey(d, d.B, 'B');
      const f = await together(d, { max: 900 });
      await d.step(90);
      t.check(`(${label}) B closes the menu and follows: one map, both free`, f >= 0 && !(await waiting(d.A)) && (await freeNow(d.A)),
        `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; B: ${trail(d.B, lb)}`);
      return;
    }
    await d.A.keys(KEY.B); await d.step(70); await d.A.keys(0);
    await d.until(async () => same(await pos(d.A), front) && (await inOverworld(d.A)), { max: 600 });
    await d.step(90);
    const p = await pos(d.A);
    t.check(`(${label}) B held: A is back beside the warp, free`, same(p, front) && Math.abs(p.x - w.x) + Math.abs(p.y - w.y) <= 1
      && !(await waiting(d.A)) && (await freeNow(d.A)), `${posStr(front)} -> ${posStr(p)}; A: ${trail(d.A, la)}`);
    await tapKey(d, d.B, 'B', 200);
    const q = await pos(d.B);
    t.check(`(${label}) B closes the menu and is not taken anywhere`, same(q, stay) && q.x === stay.x && q.y === stay.y && (await freeNow(d.B)),
      `${posStr(stay)} -> ${posStr(q)}; B: ${trail(d.B, lb)}`);
  } finally { await d.close(); }
}

// B closes its menu `at` frames after A starts to hold B (negative: before)
async function race(t, states, at) {
  const label = `(3) B's menu closed ${at} frames into A's hold`;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await atDoor(d);
    await tapKey(d, d.B, 'START');
    const la = d.A.logs.length, lb = d.B.logs.length;
    if (!(await holdUntilMap(d, d.A, 'UP'))) { t.check(`${label}: A takes the door`, false, posStr(await pos(d.A))); return; }
    await d.until(() => inOverworld(d.A), { max: 300 });
    await d.step(150);
    const hold = async (from, to, keys) => { if (to > from) { await keys(); await d.step(to - from); } };
    if (at < 0) { await d.B.keys(KEY.B); await d.step(6); await d.B.keys(0); await d.step(-at - 6); }
    await d.A.keys(KEY.B);
    if (at >= 0) { await hold(0, at, async () => {}); await d.B.keys(KEY.B); await d.step(6); await d.B.keys(0); }
    await d.step(Math.max(0, 80 - (at >= 0 ? at + 6 : 0)));
    await d.A.keys(0);
    const f = await together(d, { max: 900 });
    await d.step(120);
    const [p, q] = [await pos(d.A), await pos(d.B)];
    const free = (await freeNow(d.A)) && (await freeNow(d.B)) && !(await waiting(d.A)) && !(await waiting(d.B));
    t.check(`${label}: both end on one map and free`, f >= 0 && same(p, q) && free,
      `A ${posStr(p)}, B ${posStr(q)}; A: ${trail(d.A, la)}; B: ${trail(d.B, lb)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await back(t, states, 1, (list) => list.find((w) => w.arrow));
  await back(t, states, 2, (list, p) => list.find((w) => !w.arrow && w.g === p.group && w.m !== p.map));
  for (const at of [-12, 0, 20, 30, 38, 44, 50]) await race(t, states, at);
}
