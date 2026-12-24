// SPDX-License-Identifier: GPL-3.0-or-later

// trio-undone-trade-gift: in a trio, the three save twice and load the checkpoint of the first save. A and B trade, and B's network goes
// away before the save that follows the trade. A player (first A, then B) resets and picks CONTINUE: its battery is the later save, so
// it loads the checkpoint again and has back the Pokémon it had given, while the partner still holds it too. As soon as the two are
// together that player gives the Pokémon to the partner. The gift may wait or go through, but each Pokémon ends in one game only.
// Invented memory setup (it does not exist in the game): as in trio-trade-first-save.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { warpVia, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { step, UI, drive, talk, last, setParty, readMon, otherTrainer, PARTY_COUNT, SHINY, ZIG, FILLER } from './pair-trade.mjs';

export const title = 'trio: a trade cut before its save, a reset, and the Pokémon taken back given away at once: none twice, none lost';
export const unlocked = true;

const OTHER = FILLER(7);
const LIFE = 'coop.client.life';
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const pids = async (e) => { const l = []; for (let i = 0; i < (await e.r8(PARTY_COUNT)); i++) l.push((await readMon(e, i)).pid); return l; };
const hex = (l) => l.map((p) => p.toString(16)).join('+');

export default async function (t, states) {
  await run(t, states, 'A');
  await run(t, states, 'B');
}

async function run(t, states, back) {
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
    const { A, B, C } = d;
    await setParty(A, [SHINY, FILLER(1)]);
    await setParty(B, [ZIG, FILLER(2)]);
    await setParty(C, [OTHER, FILLER(3)]);
    await otherTrainer(B);
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    await d.until(() => synced(d.all), { max: 1200 });
    await warpVia(A, T.group, T.map, ...T.a, { adv: (n) => d.step(n) });
    await warpVia(B, T.group, T.map, ...T.b, { adv: (n) => d.step(n) });
    await warpVia(C, T.group, T.map, T.a[0], T.a[1] - 1, { adv: (n) => d.step(n) });
    await d.step(90);
    const [x0, y0, z0] = await Promise.all(d.all.map(pids));

    const said = new Map();
    let f = 0;
    const read = async (who) => { // A on every text of our script, in the games of `who`: what their players do
      f += 1;
      for (const e of who) {
        if (f - (said.get(e) ?? -100) < 8) continue;
        const st = await step(e);
        if (st && [UI.SAY, UI.ASK, UI.SCENE].includes(st.ui)) { said.set(e, f); await e.keys(KEY.A); await d.step(4); await e.keys(0); }
      }
    };
    const together = async (max, more = async () => true) => {
      let calm = 0;
      return d.until(async () => {
        await read(d.all);
        let ok = (await synced(d.all)) && (await more());
        for (const e of d.all) ok = ok && (await free(e));
        calm = ok ? calm + 1 : 0;
        return calm > 20;
      }, { max });
    };

    await saveFromMenu(d, A);
    const n0 = await joint(A);
    const ID = `(function() local c = coop.client for id in pairs(c.cp_both or {}) do local e = c.cp:find(c.cp_pair, id)
      if e and e.n == ${n0} then return id end end return nil end)()`;
    const filed = await d.until(async () => (await lua(A, ID)) !== 'nil', { max: 1200 });
    const id = await lua(A, ID);

    await saveFromMenu(d, A); // a later save, so the player who resets comes back to it and loads that checkpoint again
    await together(1200);
    const n1 = await joint(A);
    const lives = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    await d.until(async () => (await lua(A, 'coop.client:_cp_calm() == true')) === 'true', { max: 600 });
    const loaded = filed >= 0 && await lua(A, `coop.cp_load("${id}")`);
    const cp = await together(1500, async () => {
      for (const [i, e] of d.all.entries()) if (!(await inOverworld(e)) || (await lua(e, LIFE)) === lives[i]) return false;
      return true;
    });
    d.chunk = 1;
    const two = { A, B, step: (k) => d.step(k) };
    const swapped = async () => (await pids(A)).includes(y0[0]) && (await pids(B)).includes(x0[0]);
    let cut = false;
    const started = cp >= 0 && await talk(two, A, 'RIGHT');
    if (started) {
      await drive(two, new Map([[A, { menu: 0, party: [0], ask: [true] }], [B, { ask: [true], party: [0] }]]), {
        max: 9000,
        each: async () => { if (!cut && (await swapped())) { cut = true; d.net.down(B); } await read([C]); },
        stop: async () => cut,
      });
    }
    const nums = await Promise.all(d.all.map(joint));
    t.check(`${back}: the three load their checkpoint, A and B trade and B's network goes away before the save (precondition)`,
      loaded === 'true' && cut && (await swapped()) && n1 > n0 && nums.every((n) => n === n0), `saves ${n0} and ${n1}; cp_load ${loaded}, ${cp} frames; started ${started}; joint ${nums}`);

    const from = d.all.map((e) => e.logs.length);
    const [who, other] = back === 'A' ? [A, B] : [B, A];
    await d.step(30);
    await who.reset();
    await d.step(60);
    d.net.up(B);
    const on = await continueGame(d, who);
    const mine = (back === 'A' ? x0 : y0)[0];
    const xm = await pids(who);
    t.check(`${who.name} picks CONTINUE: it has its own Pokémon back (precondition)`, on >= 0 && xm.includes(mine), `${on} frames; ${hex(xm)}`);

    // the player talks to the partner time after time until it is there, and gives the Pokémon it has just got back
    let gave = false;
    const pair = { A: who, B: other, step: (k) => d.step(k) };
    for (let i = 0; i < 40 && !gave; i++) {
      await read([other, C]);
      const slot = (await pids(who)).indexOf(mine);
      if (slot < 0) break;
      if (!(await free(who))) { await read([who]); await d.step(10); continue; }
      if (!(await talk(pair, who, back === 'A' ? 'RIGHT' : 'LEFT'))) continue;
      const st = await step(who);
      if (st?.ui !== UI.MENU) { await d.step(10); continue; }
      await drive(pair, new Map([[who, { menu: 1, party: [slot] }], [other, { ask: [true] }]]), { max: 2400, each: () => read([C]) });
      gave = !(await pids(who)).includes(mine) && (await last(who)).includes('mon');
    }
    t.note(`${who.name} gives it: ${gave}; ${await last(who)}`);
    d.chunk = 6;
    const same = async () => { const n = await Promise.all(d.all.map(joint)); return n.every((v) => v === n[0]); };
    const one = await together(3000, same);
    const next = await saveFromMenu(d, A);
    await together(900, same);
    const [x3, y3, z3] = await Promise.all(d.all.map(pids));
    const all = [...x3, ...y3, ...z3], own = [...x0, ...y0, ...z0];
    const end = await Promise.all(d.all.map(joint));
    t.check(`${back}: together and saved, no Pokémon is in two games and none is lost`,
      one >= 0 && next.frames >= 0 && (await same()) && own.every((p) => all.filter((q) => q === p).length === 1) && all.length === own.length,
      `${one} and ${next.frames} frames; joint ${end}; A ${hex(x3)}, B ${hex(y3)}, C ${hex(z3)}; before the trade A ${hex(x0)}, B ${hex(y0)}, C ${hex(z0)}`);
    t.note(d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => /joint save|trade |gift|checkpoint|disconn|differ/.test(l) && !l.startsWith('@@')).join(' | ')}`).join('\n').slice(0, 1800));
  } finally { await d.close(); }
}
