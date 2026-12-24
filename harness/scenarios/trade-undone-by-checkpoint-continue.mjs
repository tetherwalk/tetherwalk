// SPDX-License-Identifier: GPL-3.0-or-later

// trade-undone-by-checkpoint-continue: the pair trades and both battery saves hold the trade (joint save 2). The point of joint save 1,
// from before the trade, is loaded, and both apps die before any new save: CONTINUE goes back to the battery saves, which still have
// the trade. Nothing must make it a second time (one Pokemon in two places), as the journal of exchanges once did: it now works only
// in a room of three. Run twice: the link is cut once the
// partner has loaded, so that only its game loads the point; and both games load it.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { checkpointsOn } from '../lib/duo.mjs';
import { step, UI, tradeDuo, SHINY, ZIG, FILLER, readMon, talk, drive, settled, inPc, PARTY_COUNT } from './pair-trade.mjs';
import { synced, joint, lua, tap, free, saveFromMenu } from './joint-save.mjs';
import { kill9 } from './connection-storm.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';

export const title = 'a trade undone by a checkpoint is not made again when CONTINUE goes back to the battery save that has it';
export const unlocked = true;

const AUTOSAVE = /^checkpoint \S+ \(autosave\)$/;
const hex = (p) => p.toString(16);
// every place of one game's party and PC that holds this Pokemon
const places = async (e, pid) => {
  const at = [];
  const n = await e.r8(PARTY_COUNT);
  for (let i = 0; i < n; i++) if ((await readMon(e, i)).pid === pid) at.push(`${e.name} slot ${i + 1}`);
  if (await inPc(e, pid)) at.push(`${e.name} PC`);
  return at;
};
const where = async (d, pid) => [...(await places(d.A, pid)), ...(await places(d.B, pid))];
const journal = (e) => e.lua(`local t = coop.client.trade; local n = { made = 0, undone = 0, doubts = 0 }
  for k in pairs(n) do for _ in pairs(t[k]) do n[k] = n[k] + 1 end end
  return "made " .. n.made .. " undone " .. n.undone .. " doubts " .. n.doubts`);
const nums = async (d) => `${await joint(d.A)}/${await joint(d.B)}`;
// reads the texts the two games show, for `frames`
const read = async (d, frames) => {
  for (let f = 0; f < frames; f += 20) {
    for (const x of [d.A, d.B]) if ((await step(x))?.ui === UI.SAY) await tap(d, x, KEY.A);
    await d.step(20);
  }
};

async function run(t, states, both) {
  const name = both ? 'both games load it' : 'only B loads it';
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    await d.until(() => synced(d), { max: 600 });
    const own = [(await readMon(d.A, 0)).pid, (await readMon(d.B, 0)).pid];
    const once = async () => [await where(d, own[0]), await where(d, own[1])];
    const said = (l) => l.map((p, i) => `${hex(own[i])}: ${p.join(', ') || 'nowhere'}`).join('; ');

    const from = [d.A.logs.length, d.B.logs.length];
    const saved = await saveFromMenu(d, d.A);
    const filed = await d.until(() => d.A.hasLog(AUTOSAVE, from[0]) && d.B.hasLog(AUTOSAVE, from[1]), { max: 1800 });
    const id = await d.A.lua(`local c = coop.client; for _, i in ipairs(c.cp:ids(c.cp_pair)) do local e = c.cp:find(c.cp_pair, i); if e.n == 1 then return i end end; return "none"`);
    t.check(`${name}: joint save 1 before the trade, with its point (precondition)`,
      saved.frames >= 0 && filed >= 0 && id !== 'none' && (await nums(d)) === '1/1', `joint ${await nums(d)}, point ${id}`);

    if (await talk(d)) await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]), { max: 9000 });
    const closed = async () => (await d.A.lua('return tostring(coop.client.trade:trading())')) === 'false' &&
      (await d.B.lua('return tostring(coop.client.trade:trading())')) === 'false';
    await d.until(async () => (await nums(d)) === '2/2' && (await closed()) && (await synced(d)), { max: 3600 });
    const open = await settled(d);
    await d.step(600); // the point of joint save 2 is filed
    const traded = [(await readMon(d.A, 0)).pid, (await readMon(d.B, 0)).pid];
    t.check(`${name}: traded, joint save 2 in both (precondition)`,
      (await nums(d)) === '2/2' && traded[0] === own[1] && traded[1] === own[0], `joint ${await nums(d)}, journals open ${open}`);

    const room = await lua(d.A, 'coop.client.room');
    const trap = both ? null : d.net.trap(d.A, 'down', /"t":"kd"/); // B's "loaded": A never loads
    const asked = await d.A.lua(`return tostring(coop.cp_load("${id}"))`);
    const want = both ? '1/1' : '2/1';
    for (let f = 0; f < 3600 && (await nums(d)) !== want; f += 40) await read(d, 40);
    await read(d, 600);
    const loaded = await nums(d);
    t.check(`${name}: the point from before the trade is loaded before any new save (precondition)`,
      asked === 'true' && loaded === want && (both || trap.hit), `cp_load ${asked}; joint ${loaded}${trap ? `, trap ${trap.hit}` : ''}`);
    t.note(`journals before the apps die: A ${await journal(d.A)}; B ${await journal(d.B)}`);

    // both apps die and are opened again on their own .sav, with their files; they join the room, A's player picks CONTINUE and B's
    // game goes in with it (the mod's own "your partner chose CONTINUE")
    const old = [d.A, d.B];
    for (const e of old) d.net.cut(e);
    for (const e of old) { await kill9(e); d.ports.delete(e); }
    for (const [k, o] of [['A', old[0]], ['B', old[1]]]) {
      const e = await Emu.start({ name: k, scripts: [LUA_MAIN], sav: o.sav });
      d[k] = e;
      d.ports.set(e, await d.net.portFor(e));
      await checkpointsOn(e, { keep: true });
    }
    await d.step(120);
    for (const e of [d.A, d.B]) {
      await e.lua(`coop.join("${room}", "127.0.0.1", ${d.ports.get(e)})`);
      await d.step(120);
    }
    const back = await continueAndSettle(d, d.A);
    await read(d, 1800); // the journal's question and its answer
    const inGame = [await free(d.A), await free(d.B)];
    const got = await once();
    const stuck = async (e) => `${await lua(e, 'coop.client.trade:trading()')}/${await lua(e, 'coop.client.must_reload')}`;
    t.check(`${name}: after CONTINUE each traded Pokemon is in exactly one place`,
      back >= 0 && inGame[0] && inGame[1] && got[0].length === 1 && got[1].length === 1,
      `CONTINUE ${back}, in game ${inGame}; joint ${await nums(d)}; ${said(got)}; journals A ${await journal(d.A)}, B ${await journal(d.B)}`);
    const n = await joint(d.A);
    t.check(`${name}: both on the same joint save, together and free`,
      n === (await joint(d.B)) && (await synced(d)) && (await closed()),
      `joint ${await nums(d)}; synced ${await synced(d)}; trading/must_reload A ${await stuck(d.A)}, B ${await stuck(d.B)}`);
    const r = await saveFromMenu(d, d.A);
    await read(d, 600);
    const after = await once();
    t.check(`${name}: a new joint save works, and each Pokemon is still in one place`,
      r.frames >= 0 && (await joint(d.A)) > n && (await joint(d.A)) === (await joint(d.B)) && after[0].length === 1 && after[1].length === 1,
      `${r.frames} frames; joint ${await nums(d)}; ${said(after)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await run(t, states, false);
  await run(t, states, true);
}
