// SPDX-License-Identifier: GPL-3.0-or-later

// partner-one-way-out: both players on one tile with a single way out, on floor of elevation 0. Each game draws the partner aside
// on that way out; the game takes elevation 0 as the same as every other, so the sprite stayed solid for good and neither player
// could move. Both now walk out by holding the way out, and the sprite stays solid (a talk finds it) while nothing is held.
// Invented setup: both players are teleported onto the tile (warpVia). Emerald: the nook of Mossdeep Gym's moving floor, and a
// tile there whose only way out is a warp panel. FireRed and Radical Red: a nook beside the platform of Cerulean Gym.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, warpVia } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'one way out at elevation 0: both players walk past the partner\'s sprite, which stays solid with nothing held';

const EMERALD = [
  { name: 'Mossdeep Gym\'s nook', group: 14, map: 0, x: 7, y: 30, key: 'DOWN', exit: [7, 31] },
  { name: 'a warp panel as the only way out', group: 14, map: 0, x: 11, y: 4, key: 'UP', exit: [11, 3] },
];
const FIRERED = [{ name: 'Cerulean Gym\'s nook', group: 7, map: 5, x: 7, y: 1, key: 'RIGHT', exit: [8, 1] }];
const PLACES = REC.id.startsWith('bpe') ? EMERALD : FIRERED;

const PLAYER = 0xFF, PARTNER = 0xF1;
// the live object with this local id: its tile and its current elevation (the low nibble, what collisions compare)
async function object(e, lid) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if ((o[0] & 1) && o[8] === lid) return { x: o.readInt16LE(0x10) - 7, y: o.readInt16LE(0x12) - 7, elev: o[0x0B] & 0xF };
  }
  return null;
}
const str = (o) => (o ? `(${o.x},${o.y}) elev ${o.elev}` : 'no object');

async function at(t, states, p) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, apart: true });
  try {
    await d.connect();
    for (const e of [d.B, d.A]) await warpVia(e, p.group, p.map, p.x, p.y, { adv: (n) => d.step(n) });
    await d.step(150);
    const ready = async (e) => {
      const me = await object(e, PLAYER), ghost = await object(e, PARTNER);
      return { me, ghost, ok: me?.x === p.x && me?.y === p.y && me?.elev === 0 && ghost?.x === p.exit[0] && ghost?.y === p.exit[1] };
    };
    for (const [name, e] of [['A', d.A], ['B', d.B]]) {
      const r = await ready(e);
      t.check(`${p.name}: ${name} stands at elevation 0 with the partner drawn on the way out, solid`, r.ok && r.ghost.elev !== 15,
        `me ${str(r.me)}, partner ${str(r.ghost)}`);
    }
    // a talk: a tap turns towards the sprite, A talks to it
    await d.A.press(KEY[p.key], 2, 2); await d.step(30);
    let talked = false;
    for (let i = 0; i < 4 && !talked; i++) {
      await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(30);
      talked = (await d.A.r8(A.sLockFieldControls)) !== 0;
    }
    t.check(`${p.name}: A on the sprite still talks to the partner`, talked, `${posStr(await pos(d.A))}`);
    for (let i = 0; i < 20 && ((await d.A.r8(A.sLockFieldControls)) !== 0 || (await d.B.r8(A.sLockFieldControls)) !== 0); i++) {
      await d.A.keys(KEY.B); await d.B.keys(KEY.B); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(30);
    }
    await d.step(60);
    const again = await ready(d.A);
    t.check(`${p.name}: after the talk nothing changed and the player is back at elevation 0`, again.ok,
      `me ${str(again.me)}, partner ${str(again.ghost)}`);
    // both leave together, as two people holding the way out; whoever is still there presses again (the one who went first is a
    // real person on the next tile until they walk on)
    const there = async (e) => { const q = await pos(e); return !!q && q.x === p.x && q.y === p.y && q.group === p.group && q.map === p.map; };
    for (let i = 0; i < 3; i++) {
      for (const e of [d.A, d.B]) await e.keys((await there(e)) ? KEY[p.key] : 0);
      await d.step(40);
      await d.A.keys(0); await d.B.keys(0);
      await d.step(150);
    }
    for (const [name, e] of [['A', d.A], ['B', d.B]]) {
      const q = await pos(e);
      t.check(`${p.name}: ${name} walked out holding ${p.key}`, !(await there(e)), posStr(q));
    }
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const p of PLACES) await at(t, states, p);
}
