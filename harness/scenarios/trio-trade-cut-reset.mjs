// SPDX-License-Identifier: GPL-3.0-or-later

// trio-trade-cut-reset: in a trio, A and B trade. The save that follows is led by B: B writes joint save 2 and its connection is cut
// before its "save now" reaches the other two, which stay on joint save 1, from before the trade. A's player then resets and picks
// CONTINUE, B comes back by itself, and B and C go back to their last save as the mod asks them to. B's save holds the trade and A's does not: the exchange is made again in A's game and the
// three save together, so each Pokémon is in one game only. (Two players load their common checkpoint instead:
// trade-cut-between-saves; in a room of three a guest that comes back to the other two loads none.)
// The cut is made exact by holding, from B's "sg" on, everything B sends.
// Invented memory setup (it does not exist in the game): as in trio-trade-first-save.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { warpVia } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { lua, joint, free } from './joint-save.mjs';
import { goBack } from './duel-reset.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { step, UI, drive, talk, last, journals, setParty, readMon, otherTrainer, PARTY_COUNT, SHINY, ZIG, FILLER } from './pair-trade.mjs';

export const title = 'trio: a cut between the saves after a trade and a reset of the other trader: no Pokémon twice, none lost';
export const unlocked = true;

const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const pids = async (e) => { const l = []; for (let i = 0; i < (await e.r8(PARTY_COUNT)); i++) l.push((await readMon(e, i)).pid); return l; };
const hex = (l) => l.map((p) => p.toString(16)).join('+');

// `closed`: instead of B's connection, it is A's app that goes: closed before the "save now" reaches it and opened again
// `writing`: that many frames after the "save now" instead, with A's save half written
export async function run(t, states, { closed = false, writing = 0 } = {}) {
  const T = PLACE.trade;
  if (!T) { t.note('no trade place on this game'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await d.C.load(states.littleroot);
    await checkpointsOn(d.C);
    // what Duo.start and the other trio scenarios set in the bench: no join cards, avatars may share a tile
    await d.C.lua('require("lib.partner").APART = false; require("lib.coop").FOURTH_CARD = false; return "ok"');
    let X = d.A;
    const { B: Y, C: Z } = d;
    await setParty(X, [SHINY, FILLER(1)]);
    await setParty(Y, [ZIG, FILLER(2)]);
    await otherTrainer(Y);
    await X.lua(`coop.host("127.0.0.1", ${d.ports.get(X)}, 3)`);
    if ((await d.until(async () => (await lua(X, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(X, 'coop.client.room');
    await Y.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(Y)})`);
    await d.step(60);
    await Z.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(Z)})`);
    await d.until(() => synced(d.all), { max: 1200 });
    await warpVia(X, T.group, T.map, ...T.a, { adv: (n) => d.step(n) });
    await warpVia(Y, T.group, T.map, ...T.b, { adv: (n) => d.step(n) });
    await warpVia(Z, T.group, T.map, T.a[0], T.a[1] - 1, { adv: (n) => d.step(n) });
    await d.step(90);
    const [x0, y0] = [await pids(X), await pids(Y)];

    // A on every text of our script, in the games of `who`: what their players do
    const said = new Map();
    let f = 0;
    const read = async (who) => {
      f += 1;
      for (const e of who) {
        if (f - (said.get(e) ?? -100) < 8) continue;
        const st = await step(e);
        if (st && [UI.SAY, UI.ASK, UI.SCENE].includes(st.ui)) { said.set(e, f); await e.keys(KEY.A); await d.step(4); await e.keys(0); }
      }
    };
    d.chunk = 1;
    let trap = null;
    const started = await talk(d);
    if (started) {
      await drive(d, new Map([[X, { menu: 0, party: [0], ask: [true] }], [Y, { ask: [true], party: [0] }]]), {
        max: 9000,
        each: async () => {
          if (!trap && d.all.every((e) => e.hasLog(/^joint save 1$/, 0))) trap = d.net.trap(Y, 'up', /"t":"sg"/);
          await read([Z]);
        },
        stop: async () => Y.hasLog(/^joint save 2$/, 0),
      });
    }
    if (writing) {
      d.net.heal(Y, 'up'); await d.step(writing);
      // Radical Red: the partner is still on a text when the link comes back, and the other two write only once it is closed. A on
      // the texts, a frame at a time, until both have a new number (elsewhere they already do)
      for (let i = 0; i < 900 && (await Promise.all([X, Z].map(joint))).some((n) => n === 1); i++) { await read(d.all); await d.step(1); }
    }
    const [x1, y1] = [await pids(X), await pids(Y)];
    const nums = await Promise.all(d.all.map(joint));
    // a game that is writing already has the new number in memory
    t.check(`cut: both hold the trade, B has written joint save 2 and the other two ${writing ? 'are writing theirs' : 'have not'} (precondition)`,
      trap?.hit === true && (writing ? nums.every((n) => n >= 2) : nums.join() === '1,2,1') && x1.includes(y0[0]) && y1.includes(x0[0]),
      `started ${started}, trap ${trap?.hit}; joint ${nums}; A ${hex(x1)}, B ${hex(y1)}`);

    d.chunk = 6;
    const from = d.all.map((e) => e.logs.length);
    if (closed) {
      d.net.cut(X); // its sockets die with it
      await X.close();
      const sav = X.sav;
      X = await Emu.start({ name: 'A', scripts: [LUA_MAIN], sav });
      d.ports.set(X, await d.net.portFor(X));
      d.A = X;
      from[0] = 0;
      await checkpointsOn(X, { keep: true });
      await X.lua('coop.client:set_rule("dialogue", "either"); require("lib.partner").APART = false; require("lib.coop").FOURTH_CARD = false; return "ok"');
      d.net.heal(Y, 'up');
      await d.step(120);
      await X.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(X)})`);
    } else {
      d.net.cut(Y);
      await d.step(120);
      await X.reset();
    }
    const on = await continueGame(d, X);
    const x2 = await pids(X);
    t.check('A picks CONTINUE: its save is from before the trade (precondition)', on >= 0 && hex(x2) === hex(x0), `${on} frames; A ${hex(x2)}`);

    // A's return asks the other two to go back to their own last save: they do (B's is the one with the trade)
    for (const e of [Y, Z]) await goBack(d, e);
    for (let i = 0; i < 12; i++) { // B closes FireRed's recap of the story, which holds the controls after CONTINUE
      for (const e of d.all) if (!(await free(e)) && !(await step(e))) { await e.keys(KEY.B); await d.step(4); await e.keys(0); }
      await d.step(30);
    }

    // Everybody reads what comes up; the end: together again, free, the same joint save in the three games, and it stays so
    let calm = 0;
    const end = await d.until(async () => {
      await read(d.all);
      const n = await Promise.all(d.all.map(joint));
      const ok = n[0] >= 2 && n.every((v) => v === n[0]) && (await synced(d.all)) && (await free(X)) && (await free(Y)) && (await free(Z));
      calm = ok ? calm + 1 : 0;
      return calm > 20;
    }, { max: Number(process.env.TRIO_TRADE_MAX ?? 3000) });
    const [x3, y3] = [await pids(X), await pids(Y)];
    const all = [...x3, ...y3], own = [...x0, ...y0];
    t.check('no Pokémon is in two games and none is lost', own.every((p) => all.filter((q) => q === p).length === 1) && all.length === own.length,
      `A ${hex(x3)}, B ${hex(y3)}; before the trade A ${hex(x0)}, B ${hex(y0)}`);
    t.check('the three are together and free on one joint save', end >= 0, `${end} frames; joint ${await Promise.all(d.all.map(joint))}; ${await last(X)}`);
    t.check('no trade is left open in either game', (await journals(X)) === (await journals(Y)) && /^0/.test(await journals(X)),
      `A ${await journals(X)}, B ${await journals(Y)}`);
    t.note(d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => /joint save|trade |checkpoint|disconn/.test(l)).join(' | ')}`).join('\n').slice(0, 1500));
  } finally { await d.close(); }
}

export default (t, states) => run(t, states);
