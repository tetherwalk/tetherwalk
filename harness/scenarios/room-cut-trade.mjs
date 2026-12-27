// SPDX-License-Identifier: GPL-3.0-or-later

// room-cut-trade: a trade in a room, B's network gone for ten seconds in the middle of it, with A's commit on its way to B. A
// finishes its side and B is left in doubt; B returns by itself, asks how it ended and completes. One exact trade.
// Meant to run with COOP_TLS=1 (the room over TLS, as an online one) at COOP_NET 0, 80/30 and 150/60; the other steps of a trade
// are in pair-trade-network-failure.
// Invented memory setup, as pair-trade.
import { tradeDuo, SHINY, ZIG, FILLER, readMon, sameMon, diffMon, hexOf, talk, drive, last, settled, journals, step } from './pair-trade.mjs';
import { cut, restore, back, transport, OUTAGE } from '../lib/roomcut.mjs';

export const title = 'room: a trade, ten seconds without B with the commit on its way, the return and one exact trade';
export const unlocked = true;

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    transport(t, d);
    const plans = () => new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]);
    const sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    const trap = d.net.trap(d.B, 'down', /"t":"tc"/);
    let dropped = false, healed = false;
    const mid = [null, null];
    const started = await talk(d);
    const used = started ? await drive(d, plans(), { each: async () => {
      if (trap.hit && !dropped) { await cut(d); dropped = true; }
      if (dropped && !healed && d.B.frame - d.cutAt >= OUTAGE) { d.net.up(d.B); healed = true; }
      const la = await last(d.A), lb = await last(d.B);
      if (!mid[0] && la.includes(' done')) mid[0] = la;
      if (!mid[1] && lb.includes(' doubt')) mid[1] = lb;
    } }) : -1;
    if (dropped && !healed) await restore(d);
    t.check('cut with the commit on its way: A completes and B is in doubt', dropped && used >= 0 && !!mid[0] && !!mid[1],
      `cut ${dropped}; ${used} frames; A ${mid[0] ?? await last(d.A)}, B ${mid[1] ?? await last(d.B)}`);
    const again = await back(d);
    t.check('return: B is back by itself and both stay together', again >= 0, `${again}; handshakes ${d.tls?.stats.handshakes ?? '-'}`);
    await d.until(async () => !!(await step(d.B)) || (await journals(d.B)) === 0, { max: 1800 });
    const redo = await drive(d, plans(), { max: 3000 });
    const open = await settled(d);
    const got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('B completes its side: each has the other\'s Pokemon byte for byte, journals closed, both free',
      redo >= 0 && (await last(d.B)).includes(' done') && sameMon(got[0], sent[1]) && sameMon(got[1], sent[0]) && open[0] === 0 && open[1] === 0,
      `${redo} frames; B ${await last(d.B)}; A ${hexOf(got[0])} ${diffMon(got[0], sent[1])}; B ${hexOf(got[1])} ${diffMon(got[1], sent[0])}; journals ${open}`);
  } finally { await d.close(); }
}
