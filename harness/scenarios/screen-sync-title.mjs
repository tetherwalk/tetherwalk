// SPDX-License-Identifier: GPL-3.0-or-later

// screen-sync-title: both leave the title together. Each game has its own save (made here from the
// Littleroot state with the native start menu, no room). Both reset to the intro with the clients in the room, as the portal
// does. Only A's buttons are pressed: START on the title, A on the title, A on CONTINUE. B's game follows each step by itself
// (START through the intro and the title, then CONTINUE on its main menu) and both end in the overworld, each in its own save.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { A, cb2, inOverworld, pos, posStr } from '../lib/game.mjs';
import { sym, K, titleCb2, titleTask, menuCb2, menuInput, PLACE } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'screen sync: both leave the title together (A picks CONTINUE, B follows)';

const CB2_TITLE = titleCb2, TASK_TITLE_READY = titleTask; // per ROM, from lua/data/<id>/intro.lua
// the main menu: the stock one's callback and input task, or the hack's own menu where it has one
const CB2_MAIN_MENU = K.OWN_MENU_CB2 ?? menuCb2, TASK_MAIN_MENU_INPUT = K.OWN_MENU_INPUT ?? menuInput;
const symOr = (n) => { try { return sym(n); } catch { return null; } };
const START_ACTIONS = symOr('sCurrentStartMenuActions'), START_COUNT = symOr('sNumStartMenuActions'), START_CURSOR = symOr('sStartMenuCursorPos'), MENU_ACTION_SAVE = PLACE.menuSave;

const tap = async (d, e, key, hold = 4, after = 16) => { await e.keys(key); await d.step(hold); await e.keys(0); await d.step(after); };
async function hasTask(e, func) {
  const b = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) if (b[i * 0x28 + 4] && b.readUInt32LE(i * 0x28) === func) return true;
  return false;
}

// The native save from the start menu, with no room (START, SAVE, the questions with A)
async function saveAlone(d, e) {
  await tap(d, e, KEY.START, 4, 30);
  if (START_CURSOR) {
    const n = await e.r8(START_COUNT);
    const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_SAVE);
    for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
  } else { await d.step(40); await tap(d, e, KEY.START, 8, 60); } // A game's own start menu: START inside it saves
  for (let i = 0; i < 12; i++) await tap(d, e, KEY.A, 4, 60);
  for (let i = 0; i < 6; i++) await tap(d, e, KEY.B, 4, 30);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.walk(d.B, 'RIGHT', 2); // B saves somewhere else: CONTINUE must load B's own save
    await saveAlone(d, d.A); await saveAlone(d, d.B);
    const sa = await pos(d.A), sb = await pos(d.B);
    t.note(`saved alone: A ${posStr(sa)}, B ${posStr(sb)}`);
    await d.A.reset(); await d.B.reset();
    await d.connect();
    const fromB = d.B.logs.length;
    // A waits for its title (B is driven by nothing but A's choices)
    const atTitle = await d.until(async () => (await cb2(d.A)) === CB2_TITLE, { max: 6000 });
    t.check('A reaches the title after the reset (both in the room)', atTitle >= 0, `cb2 A ${(await cb2(d.A)).toString(16)}, B ${(await cb2(d.B)).toString(16)}`);
    await d.step(60);
    await tap(d, d.A, KEY.START, 4, 30);
    await d.until(() => hasTask(d.A, TASK_TITLE_READY), { max: 300 });
    await tap(d, d.A, KEY.A, 4, 0);
    const menu = await d.until(async () => (await hasTask(d.A, TASK_MAIN_MENU_INPUT)) && (await cb2(d.B)) === CB2_MAIN_MENU, { max: 600 });
    t.check('A leaves the title for the main menu and B\'s game follows to its main menu with no button pressed in B', menu >= 0,
      `${menu} frames; cb2 A ${(await cb2(d.A)).toString(16)}, B ${(await cb2(d.B)).toString(16)}`);
    await d.step(30);
    await tap(d, d.A, KEY.A, 4, 0); // CONTINUE (item 0 with a save)
    let fa = -1, fb = -1;
    for (let f = 0; f <= 1200 && (fa < 0 || fb < 0); f += 6) {
      if (fa < 0 && await inOverworld(d.A)) fa = f;
      if (fb < 0 && await inOverworld(d.B)) fb = f;
      await d.step(6);
    }
    // FireRed is in the overworld before the loaded position is (its continue script walks the player): wait for each save's tile
    await d.until(async () => { const a = await pos(d.A), b = await pos(d.B); return a.x === sa.x && a.y === sa.y && b.x === sb.x && b.y === sb.y; }, { max: 900 });
    await d.step(60);
    const pa = await pos(d.A), pb = await pos(d.B);
    t.check('A picks CONTINUE and B\'s game picks CONTINUE too: both reach the overworld together', fa >= 0 && fb >= 0 && Math.abs(fa - fb) <= 120,
      `A in the overworld after ${fa} frames, B after ${fb}`);
    t.check('each game loaded its own save', pa && pb && pa.x === sa.x && pa.y === sa.y && pb.x === sb.x && pb.y === sb.y,
      `A ${posStr(pa)} (saved ${posStr(sa)}), B ${posStr(pb)} (saved ${posStr(sb)})`);
    t.check('B says it follows its partner', d.B.hasLog(msgRe('note.cont_same'), fromB),
      d.B.logs.slice(fromB).find((l) => msgRe('note.cont_same').test(l)) ?? 'no notice');
  } finally { await d.close(); }
}
