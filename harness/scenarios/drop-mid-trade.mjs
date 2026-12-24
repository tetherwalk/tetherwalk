// SPDX-License-Identifier: GPL-3.0-or-later

// drop-mid-trade: a connection drops mid-trade, at the forced joint save (pair-trade-network-failure covers every step of the handover). B's
// connection drops right as B asks for the joint save ("sv"): the trade is already complete in both games, neither saves,
// both wait for each other and go on when B's client is back by itself; nothing is lost or duplicated, and the next joint
// save (from A's start menu) puts the trade into both saves.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { tradeDuo, SHINY, ZIG, FILLER, readMon, sameMon, diffMon, hexOf, talk, drive, last, settled } from './pair-trade.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';

export const title = 'a connection drops mid-trade at the joint save: the trade stays whole, nobody saves, the next joint save has it';
export const unlocked = true;

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    t.note("invented setup: both side by side in the Cutter's house, two Pokémon each built by the bench, B with their own trainer");
    await d.until(() => synced(d), { max: 600 });
    // a first joint save beforehand: without one the trade itself saves before it is final (trade-reset-without-joint-save)
    const first = await saveFromMenu(d, d.A);
    const sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    const trap = d.net.trap(d.B, 'up', /"t":"sv"/);
    let cut = false;
    const started = await talk(d);
    const used = started ? await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]),
      { max: 9000, each: async () => { if (trap.hit && !cut) { d.net.cut(d.B); cut = true; } } }) : -1;
    const back = await d.until(async () => (await synced(d)) && (await lua(d.A, 'coop.client.trade.s')) === 'nil' &&
      (await lua(d.B, 'coop.client.trade.s')) === 'nil', { max: 1800 });
    const open = await settled(d);
    const got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('B drops as it asks for the joint save: both end free and together again (B came back by itself), neither saved',
      first.frames >= 0 && cut && used >= 0 && back >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1,
      `cut ${cut}; ${used} frames, together ${back}; joint save A ${await joint(d.A)}, B ${await joint(d.B)}; A ${await last(d.A)}, B ${await last(d.B)}`);
    t.check('the trade is still exact in both games: each has the other\'s Pokémon byte for byte, journals closed',
      sameMon(got[0], sent[1]) && sameMon(got[1], sent[0]) && open[0] === 0 && open[1] === 0,
      `A ${hexOf(got[0])} ${diffMon(got[0], sent[1])}; B ${hexOf(got[1])} ${diffMon(got[1], sent[0])}; journals ${open}`);
    const r = await saveFromMenu(d, d.A);
    t.check('the next joint save (A\'s start menu) saves both games with the trade in (joint save 2)',
      r.frames >= 0 && (await joint(d.A)) === 2 && (await joint(d.B)) === 2 && sameMon(await readMon(d.A, 0), sent[1]),
      `${r.frames} frames; joint save A ${await joint(d.A)}, B ${await joint(d.B)}`);
  } finally { await d.close(); }
}
