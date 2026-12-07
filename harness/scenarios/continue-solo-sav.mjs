// SPDX-License-Identifier: GPL-3.0-or-later

// continue-solo-sav: CONTINUE from the real .sav of a SOLO game at several points of the story.
// A game that reached the story point is played alone (the point's savestate of one player, no room), saved natively from the START
// menu (START > SAVE with no partner: the game's own save, the portal's "Play alone") and its emulator is closed. A FRESH emulator holding
// only that .sav shows its title and picks CONTINUE. Pass: the .sav holds a game; the game is exactly as saved (position, badge, money,
// party, trainer, shared story, joint save number); alone it still works (the client is installed, no room, the player walks and a second
// native save works); then a partner (the second emulator, from the same point) joins and the continued game keeps all it had (money,
// party, badge, position of the loaded game) and both are synced with the same shared story.
// Invented memory setup: none (the savestates are the credits chain's).
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs continue-solo-sav [--jobs n]  (also COOP_NET=80/30 COOP_NET_SEED=1)
import { join } from 'node:path';
import { mkdirSync, rmSync } from 'node:fs';
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { LOCAL } from '../lib/emu.mjs';
import { pos, inOverworld } from '../lib/game.mjs';
import { lua, synced, joint } from './joint-save.mjs';
import { pointsOf, nightlyStates, badgeFlagAt, fingerprint, fingerStr, fingerDiff, sameFinger, diffList, sharedStory, continueAndSettle, saveAlone } from '../lib/continue-bench.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'CONTINUE from the real .sav of a solo game at several story points: the game as saved, works alone, a partner joins it without changing it';
export const unlocked = true;
export const skip = () => (pointsOf().length ? (pointsOf().some((p) => nightlyStates(p)) ? undefined : `no credits-chain savestates for ${REC.id} (play the credits chain, or set COOP_NIGHTLY_DIR)`) : `no story points for ${REC.id}`);

export default async function (t) {
  const dir = join(LOCAL, ...(process.env.COOP_JOB ? [`job${process.env.COOP_JOB}`] : []), 'continue-solo');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  for (const pt of pointsOf()) {
    const ss = nightlyStates(pt);
    if (!ss) { t.note(`${pt}: no credits-chain savestates for ${REC.id}: skipped`); continue; }
    const badge = badgeFlagAt(pt);
    const sav = join(dir, `${pt}.solo.sav`);
    // ---- (1) the player alone at the story point saves natively
    let before = {};
    let d = await Duo.start({ stateA: ss.A, savA: sav, savB: join(dir, `${pt}.idle-B.sav`) });
    try {
      if (!(await inOverworld(d.A))) { t.check(`${pt} (0) the chain's savestate loads into the overworld with the current stub`, false, `not in the overworld after the load: older than the stub? play the chain again (credits-chain.mjs ${REC.id} --stretch ${pt} --dir D, COOP_NIGHTLY_DIR=D)`); continue; }
      await d.step(60);
      const alone = (await lua(d.A, 'coop.client.in_room')) !== 'true';
      const r = { frames: await saveAlone(d, d.A) };
      await d.step(180);
      before = await fingerprint(d.A, badge);
      t.check(`${pt} (1) alone at the story point the game saves natively: the .sav holds a game`, alone && r.frames >= 0 && savedOnDisk(sav),
        `alone ${alone}; save ${r.frames} frames; .sav ${savedOnDisk(sav)}; ${fingerStr(before)}`);
    } finally { await d.close(); }

    // ---- (2) a fresh emulator, only the .sav: CONTINUE; it works alone; a partner joins
    d = await Duo.start({ savA: sav, stateB: ss.B });
    try {
      const back = await continueAndSettle(d, d.A);
      const after = await fingerprint(d.A, badge);
      t.check(`${pt} (2) CONTINUE from the .sav alone: the game is exactly as saved (position, badge, money, party, trainer, story, joint save)`,
        back >= 0 && !sameFinger(before, after).length, `back ${back}; ${fingerDiff(before, after)}`);
      // alone: no room and no stub (the stub installs only when a room is hosted or joined); the player walks; a second native save works
      const inst = await lua(d.A, 'require("lib.loader").installed(coop.client.env)');
      const a0 = await pos(d.A);
      let moved = false, a1 = a0;
      for (const dir2 of ['LEFT', 'RIGHT', 'DOWN', 'UP']) { a1 = await d.walk(d.A, dir2, 1); if (a1.x !== a0.x || a1.y !== a0.y || a1.map !== a0.map) { moved = true; break; } }
      const r = { frames: await saveAlone(d, d.A) };
      await d.step(120);
      t.check(`${pt} (3) alone after CONTINUE: the plain game (no room, no stub), the player walks and saves again`,
        inst !== 'true' && (await lua(d.A, 'coop.client.in_room')) !== 'true' && moved && r.frames >= 0,
        `stub installed ${inst} (alone the game stays plain); walked ${moved}; second save ${r.frames} frames; joint ${await joint(d.A)} (saved ${before.joint})`);
      const saved2 = await fingerprint(d.A, badge);
      // the partner joins the continued game
      await Promise.all([d.B.lua('coop.client:install()')]);
      await d.step(30);
      await d.connect();
      const ok = await d.until(() => synced(d), { max: 1800 });
      await d.step(300);
      const kept = await fingerprint(d.A, badge);
      const sb = await sharedStory(d.B);
      t.check(`${pt} (4) a partner joins the continued game: link up, synced, the game keeps its money, party, badge and place, the shared story is equal`,
        ok >= 0 && kept.money === saved2.money && kept.party === saved2.party && kept.badge === saved2.badge && kept.pos === saved2.pos && diffList(kept.story, sb) === 'none',
        `synced ${ok}; A kept: ${fingerDiff(saved2, kept)}; story A vs B ${diffList(kept.story, sb)}`);
    } finally { await d.close(); }
  }
}
