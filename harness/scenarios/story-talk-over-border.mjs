// SPDX-License-Identifier: GPL-3.0-or-later

// story-talk-over-border: a story character stands on the last row of its town and the player talks to it from the first tile of the
// next map. The game allows it (the character's object stays when the player walks out), but its script is in no list of the map the
// two players are on: the partner refused it and the asker read "can't go on right now". Now the scene runs in both games.
// Invented setup (memory): the rival of Oldale Town shown without his battle on Route 103, and both players taken there by a warp.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, warpVia, clearFlag, runScript } from '../lib/game.mjs';
import { FAMILY } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'a story character talked to from the other side of a map border: the scene runs in both games';
export const skip = () => (FAMILY === 'frlg' ? 'the rival on Oldale Town\'s edge is Emerald\'s' : undefined);

const OLDALE = [0, 10], ROUTE101 = [0, 16], RIVAL = 4;
const running = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
const free = async (e) => !(await running(e)) && (await e.r8(A.sLockFieldControls)) === 0;
// Object `lid` of map (g, m) stands on this field, whatever map the player is on
const stands = async (e, [g, m], lid) => {
  const o = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16 * 0x24; i += 0x24) if ((o[i] & 1) && o[i + 8] === lid && o[i + 9] === m && o[i + 10] === g) return true;
  return false;
};
// The flag that hides object `lid` of a map (its template in the ROM)
const hideFlag = async (e, [g, m], lid) => Number(await e.lua(`local mem, f = coop.client.env.mem, require("lib.follow")
  local ev = mem.read32(f.header(mem, ${g}, ${m}) + 4)
  local base = mem.read32(ev + 4)
  for i = 0, mem.read8(ev) - 1 do if mem.read8(base + i * 24) == ${lid} then return tostring(mem.read16(base + i * 24 + 20)) end end
  return "0"`));

export default async function (t, states) {
  t.note('invented setup: the rival of Oldale Town shown without his battle on Route 103; both players warped');
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A: a, B: b } = d;
    const f = await hideFlag(a, OLDALE, RIVAL);
    for (const e of [a, b]) await clearFlag(e, f);
    await warpVia(a, ...OLDALE, 10, 17);
    await warpVia(b, ...ROUTE101, 11, 3);
    await d.connect(); await d.step(120);
    // short presses, one tile each: a key held for three tiles ran on to a fourth, out of the rival's reach
    const until = async (key, there) => {
      for (let i = 0; i < 10 && !there(await pos(a)); i++) { await a.keys(KEY[key]); await d.step(6); await a.keys(0); await d.step(18); }
    };
    await until('DOWN', (w) => w.map === ROUTE101[1]);
    await until('RIGHT', (w) => w.x >= 11);
    await d.step(30);
    const p = await pos(a), q = await pos(b);
    t.check('A is on Route 101, under the rival, who is still there; B on the same map', p.map === ROUTE101[1] && p.x === 11 && p.y === 0
      && q.map === ROUTE101[1] && (await stands(a, OLDALE, RIVAL)), `A ${posStr(p)}; B ${posStr(q)}; hidden by flag ${f}`);
    const from = a.logs.length;
    await a.press(KEY.UP, 4, 12);
    await a.press(KEY.A, 4, 4);
    const ran = { a: false, b: false };
    await d.until(async () => { ran.a ||= await running(a); ran.b ||= await running(b); return ran.a && ran.b; }, { max: 900, step: 2 });
    const refused = a.hasLog(msgRe('note.cant_go_on'), from);
    t.check('A talks to him over the border: the scene starts in both games', ran.a && ran.b && !refused,
      `A ${ran.a}, B ${ran.b}; told "can't go on" ${refused}; ${a.logs.slice(from).filter((l) => /lock-step/.test(l)).slice(-3).join(' | ')}`);
    await runScript(d, a, { also: b, max: 120 });
    const over = await d.until(async () => (await free(a)) && (await free(b)), { max: 1200 });
    t.check('it ends and nobody is held', over >= 0, `A ${posStr(await pos(a))} free ${await free(a)}; B ${posStr(await pos(b))} free ${await free(b)}`);
  } finally { await d.close(); }
}
