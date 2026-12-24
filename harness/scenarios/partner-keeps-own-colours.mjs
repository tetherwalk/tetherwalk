// SPDX-License-Identifier: GPL-3.0-or-later

// partner-keeps-own-colours: a partner who joins with the other character does not change the colours of this game's own player.
// The two players are siblings of one character: the guest takes the host's a few frames after joining. Emerald's Brendan and May have a
// palette each and one place for it, and the engine loads an object's palette when it appears: B joins as the girl and A's palette is
// compared at every frame, while B is seen for the first time. FireRed's two characters share their colours: there it can only pass.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { sym } from '../lib/addr.mjs';

export const title = 'a partner who joins with the other character leaves our own colours alone';

const OBJ_PALETTES = 0x05000200; // the hardware's sprite palettes; the player's is the first
const colours = async (e) => (await e.rr(OBJ_PALETTES, 32)).toString('hex');
// the partner as A knows it: the gender it sent, and the graphics id it is drawn with
const partner = (e) => e.lua('local c = coop.client; return tostring(c.remote and c.remote.gender) .. "/" .. tostring(c.obj_id and c.save:object(c.obj_id).gfx)');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    d.chunk = 1; // the other character lasts a few frames
    const own = await colours(d.A);
    await d.B.w8((await d.B.r32(sym('gSaveBlock2Ptr'))) + 8, 1);
    await d.step(5);
    await d.connect();
    let changed = 0, girl = 0, drawn = 0, last = '';
    const log = [], looks = new Set();
    for (let i = 0; i < 400; i++) {
      await d.step(1);
      const p = await partner(d.A), same = (await colours(d.A)) === own, [g, gfx] = p.split('/');
      if (!same) changed++;
      if (g === '1') girl++;
      if (gfx !== 'nil') { drawn++; looks.add(gfx); }
      if (`${p} ${same}` !== last) { last = `${p} ${same}`; log.push(`${i}: ${last}`); }
    }
    t.note(`frame: gender sent/graphics drawn, own colours: ${log.join(' | ')}`);
    t.check('(precondition) B joined as the girl and is drawn', girl > 0 && drawn > 300, `${girl} frames a girl, ${drawn} drawn`);
    t.check('our own character keeps its colours at every frame', changed === 0, `${changed} frames changed`);
    t.check('the partner is drawn as one character from the first frame', looks.size === 1, [...looks].join(', '));
  } finally { await d.close(); }
}
