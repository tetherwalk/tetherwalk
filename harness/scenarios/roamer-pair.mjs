// SPDX-License-Identifier: GPL-3.0-or-later

// roamer-pair: the roaming legendary is each player's own. A game that only adopts the story past its release (never ran the
// script) still gets one, by the game's own special, and what happens to one player's roamer leaves the other's alone.
import { Duo } from '../lib/duo.mjs';
import { setFlag, setVar, posStr, pos } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'roamer: each player has their own, also when the story was adopted from the partner';
export const unlocked = true;

const FRLG = /^(bpr|bpg|rr)/.test(REC.id);
// struct Roamer in SaveBlock1 (hp +0x0A, level +0x0C) and the shared flag its release sets
const [AT, FLAG] = FRLG ? [0x30D0, 0x844] : [0x31DC, 0xFF];

const LATIAS = 407, LATIOS = 408; // the game's own species numbers

const roamer = async (e) => (await e.lua(`local c = coop.client local r, a = c.env.mem.read8, c.save:sb1() + ${AT}
return string.format("%d,%d,%d", r(a + 12), r(a + 8) | r(a + 9) << 8, r(a + 10) | r(a + 11) << 8)`)).split(',').map(Number);
const hurt = (e) => e.lua(`local c = coop.client local a = c.save:sb1() + ${AT} c.env.mem.write8(a + 10, 7) c.env.mem.write8(a + 11, 0) return "ok"`);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(180);
    const before = [await roamer(d.A), await roamer(d.B)];
    t.check('before the release neither has a roamer', before[0][0] === 0 && before[1][0] === 0, JSON.stringify(before));
    if (!FRLG) { // each save's own answer to the TV question (0xD5: 1 = Latios); B's own scene is still to come (0x82, 0x8C at 3)
      await setVar(d.A, 0xD5, 1);
      for (const v of [0x82, 0x8C]) await setVar(d.B, v, 3);
    }
    await setFlag(d.A, FLAG); // the host's story releases it; B only receives the flag
    await d.step(600);
    if (!FRLG) {
      const early = await roamer(d.B);
      t.check('whoever has their own TV scene ahead waits for it', early[0] === 0, early.join());
      for (const v of [0x82, 0x8C]) await setVar(d.B, v, 2); // a save that never reached its own scene
      await d.step(600);
    }
    const [a, b] = [await roamer(d.A), await roamer(d.B)];
    t.check('both games created their own', a[0] > 0 && b[0] > 0 && a[2] > 0 && b[2] > 0, `level,species,hp A ${a} B ${b}`);
    if (!FRLG) t.check("each one's is the answer of their own save", a[1] === LATIOS && b[1] === LATIAS, `species A ${a[1]} B ${b[1]}`);
    t.check('both are free afterwards', (await d.A.lua('return tostring(coop.client:_free_for_pair())')) === 'true'
      && (await d.B.lua('return tostring(coop.client:_free_for_pair())')) === 'true', `${posStr(await pos(d.A))} ${posStr(await pos(d.B))}`);
    await hurt(d.A);
    await d.step(300);
    const [a2, b2] = [await roamer(d.A), await roamer(d.B)];
    t.check('one roamer hurt leaves the other alone, and neither is created again', a2[2] === 7 && b2.join() === b.join(), `A ${a2} B ${b2}`);
  } finally { await d.close(); }
}
