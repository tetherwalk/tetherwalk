// SPDX-License-Identifier: GPL-3.0-or-later

// pair-trade-network-failure (.2): the network fails in the middle of a trade, at each step of the handover. Nothing is lost or
// duplicated and nobody stays blocked:
//   (1) B's connection drops while they read the yes/no (before anything is promised): cancelled in both, B rejoins;
//   (2) B's acceptance ("ta") never arrives (B's uplink silent): A gives up after 10 s of silence and tells B; nothing moves;
//   (3) B's ready ("tr") never arrives: A gives up at its timeout without committing and tells B; nothing moves;
//   (4) A commits, but its commit ("tc") is held on the way to B: A finishes its side, B gives up in doubt and, when the
//       network comes back, the late commit completes B's side (the native scene in B's game): one exact trade;
//   (5) the same, but B's connection drops with the commit inside: on rejoining, B asks how it ended and completes its side.
// a dropped connection comes back by itself (both games wait meanwhile), and each completed trade ends with a
// joint save; the outcomes of (4) and (5) are therefore read as they happen.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { PLACE } from '../lib/addr.mjs';
import { SHINY, ZIG, FILLER, readMon, sameMon, diffMon, hexOf, tradeDuo, talk, drive, last, settled, parties, step, UI, journals } from './pair-trade.mjs';

export const title = 'the network fails mid-trade at each step: nothing lost or duplicated, nobody blocked, late commits completed';
export const unlocked = true;

const PLAN = () => new Map([['A', { menu: 0, party: [0], ask: [true] }], ['B', { ask: [true], party: [0] }]]);
const plans = (d, o = {}) => { const p = PLAN(); return new Map([[d.A, { ...p.get('A'), ...o.A }], [d.B, { ...p.get('B'), ...o.B }]]); };
const lua = (e, x) => e.lua(`return tostring(${x})`);
const clock = (e, f) => e.lua(`coop.client.env.time = ${f}; return "ok"`);
// B's late side starts on its own (a session of its own): until it shows up, or there is nothing left to do
const pending = (d) => d.until(async () => !!(await step(d.B)) || (await journals(d.B)) === 0, { max: 1800 });
// Both see each other again, and B's avatar is back in A's game (A talks to it)
const together = (d) => d.until(async () => (await lua(d.A, 'coop.client:_partner_ok()')) === 'true' &&
  (await lua(d.B, 'coop.client:_partner_ok()')) === 'true' && (await lua(d.A, 'coop.client.obj_id')) !== 'nil', { max: 1200 });
async function start(d) { if (!(await talk(d))) throw new Error(`A's trade does not start: A ${await last(d.A)}, B ${await last(d.B)}`); }
// B's client goes back to the room (its seat) by itself; the bench joins by hand only if it has not
async function rejoin(d, code) {
  const auto = await together(d);
  if (auto >= 0) return auto;
  await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
  return together(d);
}

export default async function (t, states) {
  // (tradeWhy removed)
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    t.note(`invented setup: both side by side in ${PLACE.trade.where}, two Pokémon each built by the bench, B with their own trainer`);
    const code = await lua(d.A, 'coop.client.room');
    const nothing = async (what, p0, used, extra = true) => {
      const la = await last(d.A), lb = await last(d.B);
      const back = await together(d);
      t.check(`${what}: nothing moves, neither completes, both end free and together again`, used >= 0 && back >= 0 && extra &&
        !la.includes(' done') && !lb.includes(' done') && (await parties(d)).equals(p0), `${used} frames; A ${la}; B ${lb}; together ${back}`);
    };

    // (1) the connection drops while B reads the yes/no
    let p0 = await parties(d), cut = false;
    await start(d);
    const pl = plans(d, { B: { hold: true } });
    let used = await drive(d, pl, { each: async () => {
      if (!cut && (await step(d.B))?.ui === UI.ASK) { d.net.cut(d.B); cut = true; pl.get(d.B).hold = false; }
    } });
    const back1 = await rejoin(d, code);
    await nothing('(1) B drops at the yes/no, then rejoins', p0, used, cut && back1 >= 0);

    // (2) B's acceptance is held (B's uplink goes silent from it on)
    p0 = await parties(d);
    let trap = d.net.trap(d.B, 'up', /"t":"ta"/);
    await start(d);
    used = await drive(d, plans(d));
    d.net.heal(d.B, 'up');
    await nothing('(2) B\'s acceptance is lost', p0, used, trap.hit);

    // (3) B's "ready" is held
    p0 = await parties(d);
    trap = d.net.trap(d.B, 'up', /"t":"tr"/);
    await start(d);
    used = await drive(d, plans(d));
    d.net.heal(d.B, 'up');
    await nothing('(3) B\'s ready is lost', p0, used, trap.hit);

    // (4) A's commit is held on the way to B, and arrives when the network comes back
    let sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    // B's clock stands still while the server is held: 10 s of a loaded machine would be a silent server, and B would go back by itself
    await clock(d.B, '(function() local n = os.time(); return function() return n end end)()');
    trap = d.net.trap(d.B, 'down', /"t":"tc"/);
    await start(d);
    used = await drive(d, plans(d));
    await clock(d.B, 'nil');
    let mid = [await last(d.A), await last(d.B)];
    d.net.heal(d.B, 'down');
    let back = await together(d);
    await pending(d);
    let redo = await drive(d, plans(d), { max: 3000 });
    let open = await settled(d);
    let got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('(4) commit held: A completes and B ends in doubt, both free; when it arrives B completes its side',
      trap.hit && used >= 0 && mid[0].includes(' done') && mid[1].includes(' doubt') && back >= 0 && redo >= 0 && (await last(d.B)).includes(' done'),
      `${used} frames; then A ${mid[0]}, B ${mid[1]}; together ${back}; B afterwards ${await last(d.B)} (${redo} frames)`);
    t.check('(4) one exact trade: each has the other\'s Pokémon byte for byte, journals closed',
      sameMon(got[0], sent[1]) && sameMon(got[1], sent[0]) && open[0] === 0 && open[1] === 0,
      `A ${hexOf(got[0])} ${diffMon(got[0], sent[1])}; B ${hexOf(got[1])} ${diffMon(got[1], sent[0])}; journals ${open}`);

    // (5) B's connection drops with A's commit on the way; B rejoins and asks how it ended
    sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    trap = d.net.trap(d.B, 'down', /"t":"tc"/);
    cut = false;
    await start(d);
    // B is back by itself (and may complete its side) inside this drive: each outcome is noted when it happens
    mid = [null, null];
    used = await drive(d, plans(d), { each: async () => {
      if (trap.hit && !cut) { d.net.cut(d.B); cut = true; }
      const la = await last(d.A), lb = await last(d.B);
      if (!mid[0] && la.includes(' done')) mid[0] = la;
      if (!mid[1] && lb.includes(' doubt')) mid[1] = lb;
    } });
    mid = mid.map((m) => m ?? 'none');
    back = await rejoin(d, code);
    await pending(d);
    redo = await drive(d, plans(d), { max: 3000 });
    open = await settled(d);
    got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('(5) commit lost with the connection: A completes, B ends in doubt; on rejoining B completes its side',
      cut && used >= 0 && mid[0].includes(' done') && mid[1].includes(' doubt') && back >= 0 && redo >= 0 && (await last(d.B)).includes(' done'),
      `${used} frames; then A ${mid[0]}, B ${mid[1]}; rejoined ${back}; B afterwards ${await last(d.B)} (${redo} frames)`);
    t.check('(5) one exact trade: each has the other\'s Pokémon byte for byte, journals closed',
      sameMon(got[0], sent[1]) && sameMon(got[1], sent[0]) && open[0] === 0 && open[1] === 0,
      `A ${hexOf(got[0])} ${diffMon(got[0], sent[1])}; B ${hexOf(got[1])} ${diffMon(got[1], sent[0])}; journals ${open}`);
  } finally { await d.close(); }
}
