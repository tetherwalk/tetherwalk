// SPDX-License-Identifier: GPL-3.0-or-later

// trade-link-lost-between-saves: the connection of one player drops between the two battery saves of a trade, with both games alive. B
// coordinates and saves first; its "sg" (save now) to A is lost with the link, so B's battery holds the trade and A's does not. Once the
// two are together again by themselves, both save once more, together: no battery may be left with the other's Pokemon twice.
// The other half of the case is trade-cut-between-saves (the app itself dies).
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { tradeDuo, SHINY, ZIG, FILLER, readMon, talk, drive, last, settled } from './pair-trade.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'the link drops between the two battery saves of a trade: both save again, once, when they are back together';
export const unlocked = true;

const firsts = async (d) => [(await readMon(d.A, 0)).pid, (await readMon(d.B, 0)).pid];
const hex = (l) => l.map((p) => p.toString(16)).join('/');

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    await d.until(() => synced(d), { max: 600 });
    const own = await firsts(d);
    const first = await saveFromMenu(d, d.A);
    d.chunk = 1;
    const trap = d.net.trap(d.A, 'down', /"t":"sg"/);
    const from = [d.A.logs.length, d.B.logs.length];
    let missed = null; // the joint numbers once B has saved and A, whose link is gone, has not
    const started = await talk(d);
    const used = started ? await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]), {
      max: 9000,
      each: async () => {
        if (missed || !trap.hit || !d.B.hasLog(/^joint save 2$/, from[1])) return;
        missed = [await joint(d.A), await joint(d.B)];
        d.net.cut(d.A);
      },
    }) : -1;
    t.check('B has saved the trade and A, whose link dropped, has not (precondition)',
      first.frames >= 0 && missed !== null && missed[0] === 1 && missed[1] === 2, `joint saves then ${missed}; ${used} frames`);
    d.chunk = 6;
    const idle = async (e) => (await lua(e, 'coop.client.trade.s')) === 'nil';
    const done = async () => (await synced(d)) && (await idle(d.A)) && (await idle(d.B)) && (await joint(d.A)) > 1 && (await joint(d.A)) === (await joint(d.B));
    let again = -1;
    for (let f = 0; f < 3600 && again < 0; f += 24) { // the last text of a trade waits for A
      if (await done()) { again = f; break; }
      for (const e of d.all) await e.keys((await idle(e)) ? 0 : KEY.A); // on the map A would talk to the partner and trade again
      await d.step(6);
      for (const e of d.all) await e.keys(0);
      await d.step(18);
    }
    const nums = [await joint(d.A), await joint(d.B)];
    t.check('back together by themselves, both make the save that was missed', again >= 0,
      `${again} frames; joint saves ${nums}; A ${await last(d.A)}, B ${await last(d.B)}`);
    await d.step(1200);
    const saves = [d.A, d.B].map((e, i) => e.logs.slice(from[i]).filter((l) => /^joint save \d+$/.test(l)).length);
    const later = [await joint(d.A), await joint(d.B)];
    t.check('once only: no more saves by themselves afterwards', later[0] === nums[0] && later[1] === nums[1] && saves[0] === 1 && saves[1] === 2,
      `joint saves ${later}; saves made since the trade began ${saves}`);
    const got = await firsts(d), open = await settled(d);
    t.check('each game holds the other\'s Pokemon, once', got[0] === own[1] && got[1] === own[0] && open[0] === 0 && open[1] === 0,
      `slot 1 ${hex(got)}, before ${hex(own)}; journals ${open}`);
  } finally { await d.close(); }
}
