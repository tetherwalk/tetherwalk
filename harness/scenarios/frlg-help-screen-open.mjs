// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-help-screen-open: L or R in FireRed and LeafGreen opens the game's help screen, which stops every other callback while memory
// still says "free on the map". B opens it while A walks beside them; A then opens its menu (a command of B's is left unanswered): B is told what co-op waits for
// (never that it stopped responding) and counts as busy for a battle A asks for. The first time on a save only A leaves the welcome page and
// then B closes the help; the second time B alone does. Then the patch of B really stops, with no help open: B is told that.
import { KEY } from '../lib/emu.mjs';
import { A as SYM, givePokemon, pos, posStr } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { Duo } from '../lib/duo.mjs';
import { msgRe } from '../lib/msg.mjs';
import { luaErrors } from '../lib/invariants.mjs';

export const title = 'help screen open (L or R): co-op says what it waits for, the player counts as busy, and closing it goes on';
export const unlocked = true;
export const skip = () => (SYM.gQuestLogState && /^bp[rg]/.test(REC.id) ? undefined : 'this game has no help screen on L and R');

const beat = async (e) => Number(await e.lua('return coop.client.box:u32("HEARTBEAT")'));
const free = async (e) => (await e.lua('return coop.client:_free_for_pair()')) === 'true';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    for (const e of [d.A, d.B]) await givePokemon(e, { level: 10 });
    await d.connect();
    await d.step(60);
    t.check('both walk about: both are free', (await free(d.A)) && (await free(d.B)), '');
    const lb = d.B.logs.length;
    // A is walking beside B when the help opens. Steps already queued in the game need no command, so walking alone may leave
    // nothing unanswered: A then opens its start menu, and B's game is asked to draw the busy icon over A's ghost
    let lap = 0;
    const pace = async (frames) => {
      for (let f = 0; f < frames; f += 16, lap++) { await d.A.keys(lap % 4 < 2 ? KEY.LEFT : KEY.RIGHT); await d.step(16); }
    };
    const press = async (key, after = 40) => { await d.B.keys(KEY[key]); await d.step(4); await d.B.keys(0); await d.step(after); };
    const stopped = async () => { const a = await beat(d.B); await d.step(30); return (await beat(d.B)) === a; };
    const close = async () => { let n = 0; for (; n < 12 && !(await free(d.B)); n++) await press('B'); return n; };
    const count = (key) => d.B.logsSince(lb).filter((l) => msgRe(key).test(l)).length;
    const steps = new Set();
    await pace(64);
    await d.B.keys(KEY.R); await d.step(6); await d.B.keys(0);
    for (let i = 0; i < 2; i++) { await pace(16); steps.add(posStr(await pos(d.A))); }
    const h1 = await beat(d.B); await pace(32); const h2 = await beat(d.B);
    if (process.env.COOP_SHOTS) await d.B.shot(`${process.env.COOP_SHOTS}/help-screen-B.png`).catch(() => {});
    t.check('the help screen stops the code of the game', h1 === h2, `heartbeat ${h1} -> ${h2}`);
    const fb = await free(d.B), fa = await free(d.A);
    t.check('B counts as busy, A does not', !fb && fa, `free: B ${fb}, A ${fa}`);
    await d.A.keys(0); await d.step(12);
    await d.A.keys(KEY.START); await d.step(4); await d.A.keys(0); await d.step(30);
    t.check('A was walking as it opened, and a command of B\'s is left unanswered', steps.size > 1 && (await d.B.lua('return tostring(coop.client.pending ~= nil)')) === 'true',
      `A at ${[...steps].join(' ')}`);
    await d.A.keys(KEY.B); await d.step(4); await d.A.keys(0); await d.step(20);
    await pace(360);
    await d.A.keys(0); await d.step(30);
    const said = d.B.logsSince(lb);
    t.check('B is told, once, what co-op waits for', count('note.help_open') === 1, said.slice(-3).join(' | '));
    t.check('B is not told that co-op stopped responding', count('note.patch_stalled') === 0, said.slice(-3).join(' | '));
    // the first time on a save the game shows a welcome page that only A leaves (pret: HelpSystemSubroutine_WelcomeWaitButton)
    for (let i = 0; i < 4; i++) await press('B');
    t.check('the welcome page of the first time stays open with B alone', (await stopped()) && !(await free(d.B)), '');
    await press('A');
    const n = await close();
    const h3 = await beat(d.B); await d.step(30); const h4 = await beat(d.B);
    t.check('A and then B close it: the game goes on and B is free again', h4 > h3 && (await free(d.B)), `${n} presses of B, heartbeat ${h3} -> ${h4}`);
    await press('R', 60);
    t.check('a second time it opens again and B counts as busy', (await stopped()) && !(await free(d.B)), '');
    const n2 = await close();
    const h7 = await beat(d.B); await d.step(30); const h8 = await beat(d.B);
    t.check('this time B alone closes it', h8 > h7 && (await free(d.B)), `${n2} presses of B, heartbeat ${h7} -> ${h8}`);
    t.check('the notice was said once for both openings, and never "stopped responding"', count('note.help_open') === 1 && count('note.patch_stalled') === 0, '');
    // a game whose patch really stops answering is not a help screen: the entry of the stub in B's copy of the ROM returns at once
    const lr = d.B.logs.length;
    const entry = (hex) => d.B.lua(`local env, at = coop.client.env, require("lib.loader").entry() & ~1
local was, off = env.mem.read8(at) | env.mem.read8(at + 1) << 8, at - require("lib.tweaks").ROM
env.rom_write8(off, ${hex} & 0xFF); env.rom_write8(off + 1, ${hex} >> 8)
return was`);
    const was = Number(await entry('0x4770')); // bx lr
    await d.step(760); // longer than a native save takes, which is no stop (HEARTBEAT_STALLED)
    const cry = d.B.logsSince(lr);
    t.check('a patch that stops with no help screen open is told as such, once', cry.filter((l) => msgRe('note.patch_stalled').test(l)).length === 1, cry.slice(-3).join(' | '));
    t.check('and no help screen is named', !cry.some((l) => msgRe('note.help_open').test(l)), '');
    await entry(`0x${was.toString(16)}`);
    const h5 = await beat(d.B); await d.step(30); const h6 = await beat(d.B);
    t.check('the patch answers again', h6 > h5, `heartbeat ${h5} -> ${h6}`);
    const errs = [...luaErrors(d.A), ...luaErrors(d.B)];
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}
