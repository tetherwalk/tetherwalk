// SPDX-License-Identifier: GPL-3.0-or-later

// The seed game of the streamer check (portal/streamer-real-rom.test.mjs): one emulator starts from the bench's Route 102 state (a
// character that already has its starter, so a party and the first achievements exist), saves natively from the start menu and the .sav is
// kept as <COOP_LOCAL>/bl9/solo.sav. Standalone, like harness/scenarios/play-alone-seed-game.mjs (which it copies) but outside the bench's scenario list.
// Usage: COOP_ROM=... COOP_LOCAL=... [COOP_PATCH=...] node portal/streamer-seed-game.mjs
import { join } from 'node:path';
import { mkdirSync, statSync } from 'node:fs';
import { savPartyCount } from './streamer-seed-sav.mjs';
import { Duo } from '../harness/lib/duo.mjs';
import { KEY, LOCAL, ownJob, publish } from '../harness/lib/emu.mjs';
import { A } from '../harness/lib/game.mjs';
import { ensureStates } from '../harness/lib/boot.mjs';
import { setParty, ZIG } from '../harness/scenarios/pair-trade.mjs';
import { tap, free, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from '../harness/scenarios/joint-save.mjs';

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

const states = await ensureStates();
const out = join(LOCAL, 'bl9');
mkdirSync(out, { recursive: true });
const release = ownJob('seed');
const d = await Duo.start({ stateA: states.route102 });
let sav;
let saved = false;
try {
  await d.step(120);
  await setParty(d.A, [ZIG]); // the bench's own Zigzagoon (level 15): the state has no starter yet; the party is in RAM when the game saves
  await d.step(30);
  saved = await saveAlone(d, d.A);
  sav = d.A.sav;
} finally { await d.close(); }
if (!saved) { console.error('the native save did not work'); process.exit(1); }
// a save without its starter would be cached and fail every later run: refuse it (the test rebuilds a cached one that fails this too)
if (savPartyCount(sav, process.env.COOP_ROM) < 1) { console.error('the native save holds an empty party (the game was not calm when the party was set)'); process.exit(1); }
publish(sav, join(out, 'solo.sav'));
release();
console.log(`seed ${join(out, 'solo.sav')} ${statSync(join(out, 'solo.sav')).size} bytes`);
process.exit(0);
