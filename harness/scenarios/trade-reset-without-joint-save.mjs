// SPDX-License-Identifier: GPL-3.0-or-later

// trade-reset-without-joint-save: a pair that has never made a joint save (both saved alone before pairing) trades, and one
// game is reset while the trade scene plays, before anything is saved: once the initiator's, once the partner's. Afterwards
// both Pokémon must still exist exactly once.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { tradeDuo, SHINY, ZIG, FILLER, PARTY_COUNT, UI, readMon, talk, drive, step } from './pair-trade.mjs';
import { synced, joint, tap, free } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { saveAlone } from '../lib/continue-bench.mjs';
import { KEY } from '../lib/emu.mjs';
import { cb2 } from '../lib/game.mjs';
import { titleCb2 } from '../lib/addr.mjs';

export const title = 'a reset in the middle of the pair\'s first trade, before any joint save: nothing duplicated or lost';
export const unlocked = true;

const holds = async (e) => {
  const out = [];
  for (let i = 0; i < (await e.r8(PARTY_COUNT)); i++) out.push((await readMon(e, i)).pid);
  return out;
};

export default async function (t, states) {
  for (const who of ['A', 'B']) {
    const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)], async (x) => {
      await saveAlone(x, x.A);
      await saveAlone(x, x.B);
    });
    try {
      await d.until(() => synced(d), { max: 600 });
      const dies = d[who], other = d[who === 'A' ? 'B' : 'A'];
      const n0 = [await joint(d.A), await joint(d.B)];
      const [sent, got0] = [(await holds(d.A))[0], (await holds(d.B))[0]];
      let at = -1;
      const started = await talk(d);
      if (started) await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]),
        { max: 9000, stop: async () => ((await step(dies))?.ui === UI.SCENE ? ((at = dies.frame), true) : false) });
      const n1 = [await joint(d.A), await joint(d.B)];
      await dies.reset();
      const back = await continueGame(d, dies);
      // the other game: its boxes read through, and CONTINUE again if it is sent back to its save
      let calm = 0, sentBack = false;
      for (let f = 0; f < 600 && calm < 30; f++) {
        if ((await cb2(other)) === titleCb2) { sentBack = true; await continueGame(d, other); }
        const s = await step(other) ?? await step(dies);
        if (s) { calm = 0; await tap(d, (await step(other)) ? other : dies, KEY.A, 4, 16); }
        else { calm = (await free(d.A)) && (await free(d.B)) ? calm + 1 : 0; await d.step(20); }
      }
      const got = [await holds(d.A), await holds(d.B)];
      const times = (pid) => got.flat().filter((p) => p === pid).length;
      t.check(`${who} is reset during the trade scene: each traded Pokémon exists exactly once`,
        at >= 0 && back >= 0 && times(sent) === 1 && times(got0) === 1,
        `scene ${at >= 0}, back ${back}, the other sent back ${sentBack}; joint save before ${n0}, at the scene ${n1}, after ${[await joint(d.A), await joint(d.B)]}; ` +
        `A holds ${got[0].map((p) => p.toString(16))}, B holds ${got[1].map((p) => p.toString(16))}`);
    } finally { await d.close(); }
  }
}
