// SPDX-License-Identifier: GPL-3.0-or-later

// play-alone-seed-game: the seed game of the portal's "Play alone" check (portal/play-alone-real-rom.test.mjs). One emulator starts from the
// Littleroot state, saves natively from the start menu (the original save of a game that never saw a partner) and the
// .sav is kept as .local*/bl4/solo.sav; the portal check then plays that slot alone, saves, reopens and goes on.
import { join } from 'node:path';
import { mkdirSync, statSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL, ownJob, publish } from '../lib/emu.mjs';
import { A } from '../lib/game.mjs';
import { tap, free, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from './joint-save.mjs';

export const title = 'Seed a solo save for the portal check (native START > SAVE, alone)';
export const unlocked = true;
export const skip = () => (START_CURSOR ? undefined : 'this game has no standard start menu');

const idle = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2;

async function saveAlone(d, e) {
  await e.w16(A.gSaveAttemptStatus, 0);
  await tap(d, e, KEY.START, 4, 30);
  const n = await e.r8(START_COUNT);
  const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_SAVE);
  if (want < 0) return false;
  for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
  await tap(d, e, KEY.A, 4, 60);
  for (let i = 0; i < 20; i++) {
    if ((await e.r16(A.gSaveAttemptStatus)) === 1 && (await free(e)) && (await idle(e))) return true;
    await tap(d, e, KEY.A, 4, 60);
  }
  return false;
}

export default async function (t, states) {
  const out = join(LOCAL, 'bl4');
  mkdirSync(out, { recursive: true });
  const release = ownJob('seed');
  try {
    const d = await Duo.start({ stateA: states.littleroot });
    let sav;
    try {
      await d.step(120);
      t.check('the native save works alone', await saveAlone(d, d.A), '');
      sav = d.A.sav;
    } finally { await d.close(); }
    publish(sav, join(out, 'solo.sav'));
  } finally { release(); }
  t.check('the seed .sav was kept', statSync(join(out, 'solo.sav')).size >= 131072);
}
