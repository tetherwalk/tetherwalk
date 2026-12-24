// SPDX-License-Identifier: GPL-3.0-or-later

// trio-trade-old-battery: the three save; B's network goes away and A and C save once more without it. B comes back and the room goes back
// to the save the three have. A and B trade, the network goes away before the save that follows, and the three turn their games off: the
// battery of A is the later save, made BEFORE the trade, with a higher number than the game it traded in. Each Pokémon ends in one game.
// Invented memory setup (it does not exist in the game): as in trio-trade-first-save.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { warpVia, inOverworld, cb2 } from '../lib/game.mjs';
import { PLACE, titleCb2 } from '../lib/addr.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { step, UI, drive, talk, setParty, readMon, otherTrainer, PARTY_COUNT, SHINY, ZIG, FILLER } from './pair-trade.mjs';

export const title = 'trio: a trade cut before its save, and the three back in their batteries, one of a later save without it: no Pokémon twice, none lost';
export const unlocked = true;

const OTHER = FILLER(7);
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const pids = async (e) => { const l = []; for (let i = 0; i < (await e.r8(PARTY_COUNT)); i++) l.push((await readMon(e, i)).pid); return l; };
const hex = (l) => l.map((p) => p.toString(16)).join('+');

export default async function (t, states) {
  for (const r of ['BCA', 'BA']) if (!process.env.COOP_TOB || process.env.COOP_TOB === r) await run(t, states, r);
}

// resets: who turns the game off after the cut, in this order
async function run(t, states, resets) {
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
        if ((await cb2(e)) === titleCb2) { await continueGame(d, e); continue; } // sent back to its save: its player picks CONTINUE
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

    d.net.down(B); // B misses the second save
    await d.step(60);
    await saveFromMenu({ all: [A, C], step: (k) => d.step(k), until: (fn, o) => d.until(fn, o) }, A);
    await d.until(async () => { await read([A, C]); return (await joint(A)) > n0 && (await joint(C)) > n0; }, { max: 1800 });
    const later = await Promise.all(d.all.map(joint));
    d.net.up(B);
    // their saves differ: the host loads the save the three have, as the notice tells them to
    let loaded = 'nil';
    for (let i = 0; i < 60 && loaded !== 'true'; i++) {
      await read(d.all);
      await d.step(20);
      if ((await lua(A, 'coop.client:_cp_calm() == true')) === 'true' && (await lua(A, 'not coop.client._seats_quiet or coop.client:_seats_quiet() == true')) === 'true') loaded = await lua(A, `coop.cp_load("${id}")`);
    }
    const cp = loaded === 'true' ? await together(6000, async () => (await joint(A)) === n0 && (await joint(C)) === n0 && (await inOverworld(A)) && (await inOverworld(C))) : -1;
    const state = async (e) => `${e.name} ${await e.lua(`local c = coop.client; local o = { "n " .. tostring(c:_n()), "synced " .. tostring(c.synced), "reload " .. tostring(c.must_reload), "from " .. tostring(c.cp_from),
      "script " .. (c.trade.s and tostring(c.trade.s.kind) or "-"), "calm " .. tostring(c:_cp_calm()), "can " .. tostring(c:_cp_can_load()) }
      for i = 0, 2 do local h = c.peers and c.peers[i] and c.peers[i].hi if h then o[#o + 1] = i .. ":" .. tostring(h.n) .. "/" .. tostring(h.ck) .. (h.x and "x" or "") end end
      return table.concat(o, ", ")`)}`;
    if (cp < 0) { for (const e of d.all) t.note(`${await state(e)}, free ${await free(e)}, overworld ${await inOverworld(e)}, ui ${(await step(e))?.ui}; ${e.logs.filter((l) => !/^(@@|__EVAL)/.test(l)).slice(-8).join(' | ').slice(0, 900)}`); }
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
    t.check(`${resets}: A and C save without B, the room goes back to the save of the three, and a trade is cut before its save (precondition)`,
      filed >= 0 && cp >= 0 && cut && (await swapped()) && later[0] > n0 && later[2] > n0 && later[1] === n0 && nums.every((n) => n === n0),
      `first save ${n0}; after the second ${later}; load ${loaded}, ${cp} frames; started ${started}; joint ${nums}`);

    const from = d.all.map((e) => e.logs.length);
    await d.step(30);
    const back = [];
    for (const k of resets) {
      const e = d[k];
      await e.reset();
      await d.step(60);
      back.push(`${k} ${await continueGame(d, e)} at ${await joint(e)}`);
    }
    d.net.up(B);
    t.note(`turned off and on again: ${back.join(', ')}`);
    d.chunk = 6;
    const same = async () => { const n = await Promise.all(d.all.map(joint)); return n.every((v) => v === n[0]); };
    const one = await together(15000); // up to three games started again, one after another
    const mid = [];
    for (const e of d.all) mid.push(await state(e));
    const next = await saveFromMenu(d, A);
    await together(900, same);
    const [x3, y3, z3] = await Promise.all(d.all.map(pids));
    const all = [...x3, ...y3, ...z3], own = [...x0, ...y0, ...z0];
    const end = await Promise.all(d.all.map(joint));
    t.check(`${resets}: together and saved, no Pokémon is in two games and none is lost`,
      one >= 0 && next.frames >= 0 && (await same()) && own.every((p) => all.filter((q) => q === p).length === 1) && all.length === own.length,
      `${one} and ${next.frames} frames; joint ${end}; A ${hex(x3)}, B ${hex(y3)}, C ${hex(z3)}; before the trade A ${hex(x0)}, B ${hex(y0)}, C ${hex(z0)}`);
    t.note(`before that save: ${mid.join(' | ')}`);
    t.note(d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => /save|together|trade |gift|checkpoint|disconn|differ/.test(l) && !l.startsWith('@@')).join(' | ')}`).join('\n').slice(0, 1800));
  } finally { await d.close(); }
}
