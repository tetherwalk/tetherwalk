// SPDX-License-Identifier: GPL-3.0-or-later

// leash-doors: with the leash on, a player who takes an ordinary door takes the partner along. (1)
// Together: A walks into the home town's house door with B beside it; A's game sends a leash crossing, B's game walks B to the door
// and through the same warp, A waits held inside until B arrives, and neither game asks for the "door" autosave (an ordinary door,
// not a story one). (2) Free mode: the same pull is accepted; B leaves by the house's exit mat and A is taken out too.
// The helpers that leash-doors-partner-busy to leash-doors-off share live here too.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, setRule, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { travel, leashOn, freeNow, install, STEP } from './leash-radius-stop.mjs';

export const title = 'L2: an ordinary door with the leash on takes the partner along (together and in free mode), no door autosave';

export const N = 4;
const DOOR = { x: PLACE.door[0], y: PLACE.door[1] };
// tiles near the door front for the partner (within N of the door and of the house's mat across the warp): the first one it can
// walk to on the active ROM
const BESIDE = [[-2, 1], [2, 1], [-1, 2], [1, 2], [0, 2], [-2, 2], [2, 2], [-3, 1], [3, 1], [0, 3]];

// the leash's and the follow's own log lines (not the status line)
export const TRAIL = (l) => /^(leash|story follow|go to my partner):/.test(l);
export const trail = (e, from) => e.logsSince(from).filter(TRAIL).join(' | ');

export const same = (p, q) => p && q && p.group === q.group && p.map === q.map;

// records every autosave reason the game asks for (Coop:_cp_due) into coop.client.cp_seen
export async function spyCheckpoints(...emus) {
  for (const e of emus) {
    await e.lua(`local c = coop.client; c.cp_seen = {}
      if not c.cp_spied then local f = c._cp_due; c._cp_due = function(self, why, ...) self.cp_seen[#self.cp_seen + 1] = tostring(why); return f(self, why, ...) end; c.cp_spied = true end
      return "ok"`);
  }
}
export const cpSeen = async (e) => (await e.lua('return table.concat(coop.client.cp_seen or {}, " ")')).trim();

// both on the same map and free (the warp over, the wait ended): the frame count, or -1
export async function together(d, { max = 1200 } = {}) {
  return d.until(async () => {
    const [p, q] = [await pos(d.A), await pos(d.B)];
    return same(p, q) && (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await freeNow(d.A)) && (await freeNow(d.B));
  }, { max });
}

// A and B outside the home house, A on the door front and B beside it; the room made, the leash at n. Returns B's tile or throws
export async function atDoor(d, n = N) {
  await install(d.A, d.B);
  let b = null;
  for (const [dx, dy] of BESIDE) {
    if (await travel(d, d.B, DOOR.x + dx, DOOR.y + dy, { max: 60 })) { b = { x: DOOR.x + dx, y: DOOR.y + dy }; break; }
  }
  if (!b) throw new Error(`B finds no tile beside the door (${DOOR.x},${DOOR.y}): at ${posStr(await pos(d.B))}`);
  if (!(await travel(d, d.A, DOOR.x, DOOR.y))) throw new Error(`A cannot reach the door front: at ${posStr(await pos(d.A))}`);
  await leashOn(d, n);
  return b;
}

// e holds a key until its map changes (max frames): true when it did
export async function holdUntilMap(d, e, key, { max = 240 } = {}) {
  const p0 = await pos(e);
  await e.lua('return coop.leash_bench.quiet()');
  await e.keys(KEY[key]);
  const f = await d.until(async () => { const p = await pos(e); return p && !same(p, p0); }, { max });
  await e.keys(0);
  return f >= 0;
}

// the house's exit: the arrow mat with a warp on e's map ({ x, y, key }) or null
export async function exitMat(e) {
  const r = await e.lua(`local follow = require("lib.follow"); local c = coop.client; local mem = c.env.mem; local p = c.save:position()
    local h = follow.header(mem, p.group, p.map); local sb1 = c.save:sb1(); local w, hh = follow.map_size(mem, h)
    for y = 0, hh - 1 do for x = 0, w - 1 do
      local a = follow.arrow(mem, h, x, y)
      if a and follow.warp_at(mem, h, x, y, sb1) then return x .. "," .. y .. "," .. a end
    end end return "-"`);
  if (r === '-') return null;
  const [x, y, a] = r.split(',').map(Number);
  return { x, y, key: ['', 'DOWN', 'UP', 'LEFT', 'RIGHT'][a] };
}

// e stands on the exit mat or on the tile behind it (the bench's path finder does not walk onto a warp mat; holding the mat's key
// from behind steps onto it and out): true when it got there
export async function toMat(d, e, mat) {
  const p = await pos(e);
  if (p.x === mat.x && p.y === mat.y) return true;
  const g = ['', 'DOWN', 'UP', 'LEFT', 'RIGHT'].indexOf(mat.key);
  return travel(d, e, mat.x - STEP[g][0], mat.y - STEP[g][1]);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const b = await atDoor(d);
    t.note(`door front (${DOOR.x},${DOOR.y}), B at (${b.x},${b.y}), N = ${N}`);
    await spyCheckpoints(d.A, d.B);
    const la = d.A.logs.length, lb = d.B.logs.length;
    const out = await pos(d.A);
    t.check('(1) A walks through the door (UP on the door front)', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    const inside = await pos(d.A);
    const f = await together(d);
    const [pa, pb] = [await pos(d.A), await pos(d.B)];
    const story = d.A.hasLog(/story follow: crossing/, la);
    if (story) t.note('the door is a story warp on this ROM: the story follow took it');
    t.check('(1) A\'s game sent a leash crossing (not a story one)', story || d.A.hasLog(/leash: crossing to/, la), d.A.logsSince(la).filter(TRAIL).join(' | '));
    t.check('(1) B\'s game took B along through the same door', f >= 0 && same(pa, pb) && same(pa, inside) && !same(pb, out),
      `after ${f} frames: A ${posStr(pa)}, B ${posStr(pb)}; B: ${d.B.logsSince(lb).filter(TRAIL).join(' | ')}`);
    if (!story) {
      t.check('(1) A arrived first and waited held for B, then went free', d.A.hasLog(/leash: arrived first/, la) && d.A.hasLog(/leash: the partner arrived/, la),
        d.A.logsSince(la).filter(TRAIL).join(' | '));
      const cps = [await cpSeen(d.A), await cpSeen(d.B)];
      t.check('(1) no "door" autosave on either side (an ordinary door)', !cps.some((s) => /\bdoor\b/.test(s)), `A [${cps[0]}] B [${cps[1]}]`);
      t.check('(1) no story continuation left over', (await d.A.lua('return tostring(coop.client.cont)')) === 'nil' && (await d.B.lua('return tostring(coop.client.cont)')) === 'nil');
    }

    // (2) free mode: B leaves by the exit mat, A is taken out
    await setRule(d, 'free_mode', true);
    await d.step(30);
    const mat = await exitMat(d.B);
    if (!t.check('(2) the house has an exit mat', mat, posStr(pb))) return;
    if (!(await toMat(d, d.B, mat))) { t.check(`(2) B reaches the exit mat (${mat.x},${mat.y})`, false, posStr(await pos(d.B))); return; }
    const la2 = d.A.logs.length, lb2 = d.B.logs.length;
    const room = await pos(d.B);
    t.check(`(2) B leaves by the mat (${mat.key})`, await holdUntilMap(d, d.B, mat.key), posStr(await pos(d.B)));
    const f2 = await together(d);
    const [qa, qb] = [await pos(d.A), await pos(d.B)];
    t.check('(2) free mode: the free rule is on in both games', (await d.A.lua('return tostring(coop.client.free)')) === 'true' && (await d.B.lua('return tostring(coop.client.free)')) === 'true');
    t.check('(2) free mode: B\'s crossing took A out too', f2 >= 0 && same(qa, qb) && !same(qa, room) && d.B.hasLog(/leash: crossing to/, lb2),
      `after ${f2} frames: A ${posStr(qa)}, B ${posStr(qb)}; A: ${d.A.logsSince(la2).filter(TRAIL).join(' | ')}`);
    const cps2 = [await cpSeen(d.A), await cpSeen(d.B)];
    t.check('(2) still no "door" autosave', !cps2.some((s) => /\bdoor\b/.test(s)), `A [${cps2[0]}] B [${cps2[1]}]`);
  } finally { await d.close(); }
}
