// SPDX-License-Identifier: GPL-3.0-or-later

// screen-sync-shared-scene: a shared scene keeps both games on the same box. Both players stand together in
// Littleroot Town and the same scene runs in both games: one box with a page break, a wait for a button, a yes/no, a last box.
// Only one player presses each time, and the other game follows: A turns the page, B closes the wait, B closes the last box.
// The yes/no waits for both answers: A answers NO and nothing happens until
// B answers NO too. Both end the scene with the same answer and the controls free.
// Then, outside a shared scene, A reads a real sign (Littleroot Town, (7,8)) and B's game is not touched. (The Cutter, used
// here before, is a one-time scene: since shared scenes it starts in both games, shared-story-scenes.)
// Invented setup (it does not exist in the game): the scene is a script written into free RAM and started in both games at
// the same frame, as a one-time story scene would start in both once both reach it. Its bytes are standard script opcodes.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { A, inOverworld, pos, posStr } from '../lib/game.mjs';
import { sym, fn, PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'screen sync: a shared scene advances in both games; outside it nothing is forced';

// the scene's RAM: the stub's free EWRAM block, or the record's own free block (PLACE.sceneRam: a game's sound writes over 0x0203F000,
//)
const R = PLACE.sceneRam ?? 0;
const S = R || 0x0203f000, T1 = R ? R + 0x100 : 0x0203f100, T2 = R ? R + 0x140 : 0x0203f140, T3 = R ? R + 0x180 : 0x0203f180;
const PRINTER = sym('sTextPrinters'), YESNO_TASK = fn('Task_HandleYesNoInput'), WAIT_BUTTON = fn('WaitForAorBPress');
export const SCENE_AT = S, TEXT_AT = T1;
const CTX = A.sGlobalScriptContext, STATUS = A.sGlobalScriptContextStatus;

const tap = async (d, e, key, hold = 4, after = 16) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
// game text: capitals, space, | = \p (new page)
const text = (s) => [...[...s].map((c) => (c === ' ' ? 0 : c === '|' ? 0xfb : 0xbb + c.charCodeAt(0) - 65)), 0xff];
const p32 = (v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >>> 24) & 255];
const SCRIPT = [0x69, 0x67, ...p32(T1), 0x66, 0x6d, 0x67, ...p32(T2), 0x66, 0x6e, 20, 8, 0x67, ...p32(T3), 0x66, 0x6d, 0x68, 0x6b, 0x02];

export async function writeScene(e) {
  const put = async (a, bytes) => { for (let i = 0; i < bytes.length; i++) await e.w8(a + i, bytes[i]); };
  await put(T1, text('HELLO|SECOND')); await put(T2, text('YES OR NO')); await put(T3, text('BYE')); await put(S, SCRIPT);
}
export async function startScene(e, shared = true) {
  await e.w8(CTX, 0); await e.w8(CTX + 1, 1); await e.w32(CTX + 8, S); await e.w8(A.sLockFieldControls, 1); await e.w8(STATUS, 0);
  if (shared) await e.lua('coop.client.scene = { p = 0, sid = 0, state = "shared" }'); // as a started-together scene (a menu in it waits for both answers)
}
// where the scene is: 'page' (the \p of box 1), 'button' (waitbuttonpress), 'yesno' (taking input), 'end', or 'running'
export async function where(e) {
  const status = await e.r8(STATUS);
  if (status === 2) return 'end';
  const b = await e.rr(CTX, 12);
  if (b[1] === 2 && b.readUInt32LE(4) === WAIT_BUTTON) return 'button';
  if ((await e.r8(PRINTER + 0x1b)) === 1 && (await e.r8(PRINTER + 0x1c)) === 2) return 'page';
  if (status === 1) {
    const t = await e.rr(A.gTasks, 16 * 0x28);
    for (let i = 0; i < 16; i++) if (t[i * 0x28 + 4] && t.readUInt32LE(i * 0x28) === YESNO_TASK && t.readInt16LE(i * 0x28 + 12) >= 5) return 'yesno';
  }
  return 'running';
}
// both games reach the wait `w` and stay there for a second with no one pressing (the box does not close by itself)
async function both(d, w) {
  const f = await d.until(async () => (await where(d.A)) === w && (await where(d.B)) === w, { max: 600 });
  if (f < 0 || w === 'end') return f;
  await d.step(60);
  return (await where(d.A)) === w && (await where(d.B)) === w ? f : -1;
}
const injFrame = (e) => e.lua('return tostring(coop.client.screen.inj_frame)');

export default async function (t, states) {
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await writeScene(d.A); await writeScene(d.B);
    await Promise.all([startScene(d.A), startScene(d.B)]);
    t.check('the scene starts in both games and both wait at the page break of box 1 (and stay there)', (await both(d, 'page')) >= 0,
      `A ${await where(d.A)}, B ${await where(d.B)}`);
    await tap(d, d.A, 'A', 4, 0);
    const p1 = await d.until(async () => (await where(d.B)) !== 'page', { max: 120 });
    t.check('A turns the page in A\'s game and B\'s box turns the page too, with no button pressed in B', p1 >= 0, `B ${await where(d.B)} after ${p1} frames`);
    t.check('both reach the wait for a button and stay there', (await both(d, 'button')) >= 0, `A ${await where(d.A)}, B ${await where(d.B)}`);
    await tap(d, d.B, 'A', 4, 0);
    const p2 = await d.until(async () => (await where(d.A)) !== 'button', { max: 120 });
    t.check('B closes the wait in B\'s game and A\'s game goes on too, with no button pressed in A', p2 >= 0, `A ${await where(d.A)} after ${p2} frames`);
    t.check('both reach the yes/no and stay there', (await both(d, 'yesno')) >= 0, `A ${await where(d.A)}, B ${await where(d.B)}`);
    await d.A.w16(A.gSpecialVar_Result, 0x55); await d.B.w16(A.gSpecialVar_Result, 0x55);
    await tap(d, d.A, 'DOWN', 4, 10); await tap(d, d.A, 'A', 4, 60);
    const waits = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno';
    await tap(d, d.B, 'DOWN', 4, 10); await tap(d, d.B, 'A', 4, 0);
    const p3 = await d.until(async () => (await where(d.A)) !== 'yesno' && (await where(d.B)) !== 'yesno', { max: 120 });
    const ra = await d.A.r16(A.gSpecialVar_Result), rb = await d.B.r16(A.gSpecialVar_Result);
    t.check('A answers NO and both menus wait; B answers NO too and both games take NO', waits && p3 >= 0 && ra === 0 && rb === 0, `waited ${waits}; result A ${ra}, B ${rb}; after ${p3} frames`);
    t.check('both reach the last box and stay there', (await both(d, 'button')) >= 0, `A ${await where(d.A)}, B ${await where(d.B)}`);
    await tap(d, d.B, 'A', 4, 0);
    const end = await both(d, 'end');
    await d.step(30);
    const lock = [await d.A.r8(A.sLockFieldControls), await d.B.r8(A.sLockFieldControls)];
    t.check('B closes the last box and the scene ends in both: same answer, the controls free in both', end >= 0 && lock[0] === 0 && lock[1] === 0
      && (await d.A.r16(A.gSpecialVar_Result)) === 0 && (await d.B.r16(A.gSpecialVar_Result)) === 0, `end after ${end} frames, locks ${lock}`);
  } finally { await d.close(); }

  // ---- outside a shared scene: A reads a sign (Littleroot Town, (7,8)), B stands 3 tiles away and plays alone
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    // under the sign: walked (Emerald), or a test warp to the reading tile when the game gives one (PLACE.sign.at: a game,
    // whose walk from the home state does not land reliably)
    if (PLACE.sign.at) await teleport(d, d.A, ...PLACE.sign.at);
    else for (const [dir, n] of PLACE.sign.walk) await d.walk(d.A, dir, n);
    await d.step(30);
    const b0 = await pos(d.B), i0 = await injFrame(d.B);
    let bScript = false;
    await tap(d, d.A, PLACE.sign.face);
    let started = false, ended = false;
    for (let i = 0; i < 200 && !ended; i++) {
      const busy = !(await inOverworld(d.A)) || (await d.A.r8(STATUS)) !== 2 || (await d.A.r8(A.sLockFieldControls)) !== 0;
      if (busy) started = true; else if (started) ended = true;
      if ((await d.B.r8(STATUS)) !== 2) bScript = true;
      if (!ended) await tap(d, d.A, 'A', 4, 14);
    }
    const b1 = await pos(d.B), i1 = await injFrame(d.B);
    t.check('A reads the sign through its whole script', started && ended, `started ${started}, ended ${ended}, A at ${posStr(await pos(d.A))}`);
    t.check('B\'s game is not touched: no script, no press added, B where it was', !bScript && i0 === i1 && b1.x === b0.x && b1.y === b0.y,
      `B script seen ${bScript}, press frame ${i0} -> ${i1}, B ${posStr(b0)} -> ${posStr(b1)}`);
    const moved = await d.walk(d.B, 'DOWN', 1);
    t.check('B still walks on its own', moved.y > b0.y, `B ${posStr(b0)} -> ${posStr(moved)}`);
  } finally { await d.close(); }
}
