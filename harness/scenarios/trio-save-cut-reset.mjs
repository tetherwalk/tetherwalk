// SPDX-License-Identifier: GPL-3.0-or-later

// trio-save-cut-reset: a trio's second joint save is led by A. B's link is cut before the "save now" (`sg`) reaches it, and C's line
// stalls: the `sg` and the news that B left reach C at once. A and C hold joint save 2, B joint save 1. B's player resets, picks CONTINUE
// and comes back, and every game the mod asks to go back does (reset and CONTINUE).
// That has to end: at most two returns for each game, the three together, and the next save joint.
// The three could go back one after another for ever, each because of the one before.
import { Emu, LUA_MAIN, KEY } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { inOverworld } from '../lib/game.mjs';
import { step, UI } from './pair-trade.mjs';

export const title = 'trio: a link cut in a joint save, another that stalls, and a reset: the games go back to their save once, not for ever';
export const unlocked = true;

const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const asked = async (e) => (await lua(e, 'coop.client.must_reload')) === 'true';

export const gate = (e, on) => e.lua(`coop.client:gate_reconnects(${on}); return "ok"`);

// Three games in one room, together: the duo's with d.C, d.all and d.code
export async function trioRoom(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await d.C.load(states.route102);
    await checkpointsOn(d.C);
    // what Duo.start and the other trio scenarios set in the bench: no join cards, avatars may share a tile
    await d.C.lua('require("lib.partner").APART = false; require("lib.coop").FOURTH_CARD = false; return "ok"');
    const { A, B, C } = d;
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    await d.until(() => synced(d.all), { max: 1200 });
    return d;
  } catch (e) { await d.close(); throw e; }
}

// The three players at once, each on its own: A on what comes up, START and A at the title, B on what holds the controls. Until the
// three are together and free, or a game went back five times. `gone` is the seat whose line is cut: opened again once `ready`.
export async function playOn(d, gone, ready) {
  const back = new Map(d.all.map((e) => [e, 0])), was = new Map(d.all.map((e) => [e, false]));
  let calm = 0, away = true;
  for (let f = 0; f < 700 && calm < 20 && Math.max(...back.values()) < 5; f++) {
    const keys = await Promise.all(d.all.map(async (e) => {
      const now = await asked(e);
      if (now && !was.get(e)) back.set(e, back.get(e) + 1);
      was.set(e, now);
      if (!(await inOverworld(e))) return f % 6 === 0 ? KEY.START : f % 6 === 3 ? KEY.A : 0;
      const st = await step(e);
      // a step that waits for the field (0) starts when the player closes the menu they have open
      if (st) return f % 2 !== 0 ? 0 : [UI.SAY, UI.ASK].includes(st.ui) ? KEY.A : st.ui === 0 ? KEY.B : 0;
      return (await free(e)) ? 0 : f % 2 === 0 ? KEY.B : 0;
    }));
    for (const [i, e] of d.all.entries()) await e.keys(keys[i]);
    await d.step(4);
    for (const e of d.all) await e.keys(0);
    await d.step(16);
    if (away && (await ready())) { away = false; await gate(gone, false); }
    calm = !away && (await synced(d.all)) && (await Promise.all(d.all.map(free))).every(Boolean) ? calm + 1 : 0;
  }
  return { ok: calm >= 20, times: [...back.values()] };
}

export default async function (t, states) {
  const d = await trioRoom(states);
  try {
    const { A, B, C } = d;
    const first = await saveFromMenu(d, A);
    const before = await Promise.all(d.all.map(joint));
    t.check('joint save 1 in the three games (precondition)', first.frames >= 0 && before.join() === '1,1,1', `${first.frames} frames; joint ${before}`);

    const traps = [B, C].map((e) => d.net.trap(e, 'down', /"t":"sg"/));
    const plain = d.step.bind(d);
    let at = 0;
    d.step = async (n) => {
      for (let k = 0; k < n; k++) {
        await plain(1);
        if (traps.every((x) => x.hit)) at++;
        if (at === 10) { await gate(B, true); d.net.cut(B); } else if (at === 30) d.net.heal(C, 'down');
      }
    };
    await saveFromMenu(d, A, { max: 150 });
    for (let k = 0; k < 40 && at < 200; k++) await d.step(20);
    d.step = plain;
    const cut = await Promise.all(d.all.map(joint));
    t.check('cut: A and C wrote joint save 2, B did not (precondition)', traps.every((x) => x.hit) && cut.join() === '2,1,2', `traps ${traps.map((x) => x.hit)}; joint ${cut}`);
    const life = await lua(B, 'coop.client.life');
    await B.reset();

    const from = d.all.map((e) => e.logs.length);
    const { ok, times } = await playOn(d, B, async () => (await inOverworld(B)) && (await lua(B, 'coop.client.life')) !== life);
    t.check('each game goes back at most twice and the three are together again', ok && times.every((n) => n <= 2),
      `returns A/B/C ${times.join('/')}; joint ${await Promise.all(d.all.map(joint))}`);
    const next = await saveFromMenu(d, A);
    const nums = await Promise.all(d.all.map(joint));
    t.check('the next save is one joint save of the three', next.frames >= 0 && nums[0] > 2 && nums.every((n) => n === nums[0]), `${next.frames} frames; joint ${nums}`);
    t.note(d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => /joint save|trade S|lost/.test(l) && !l.startsWith('@@')).join(' | ')}`).join('\n').slice(0, 1200));
  } finally { await d.close(); }
}
