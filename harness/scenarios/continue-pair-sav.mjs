// SPDX-License-Identifier: GPL-3.0-or-later

// continue-pair-sav: CONTINUE from the real .sav of a PAIR game, at several points of the story.
// For each point (the credits chain's per-badge savestates, harness/lib/continue-bench.mjs): the pair loads the point's two savestates,
// plays together and saves from the START menu (a joint save): the game writes its own .sav files (.local*/continue/). Then both emulators
// are closed and two FRESH ones start from those .sav files alone (no savestate): each shows its title and picks CONTINUE (the Quest Log
// recap of FireRed/LeafGreen plays out), then the pair is made again (host and join, as the portal does). Pass: both .sav files hold a
// game; each game is exactly what it was saved as (position, badge, money, party, trainer, shared story, joint save number); the partner
// link works (hello exchanged, same joint save in both, no "saves differ" note); the shared story is equal in both; A walks a tile and
// B's copy of A follows; a second joint save works. The savestates start the story point; every file CONTINUE loads is a .sav.
// Invented memory setup: none (the savestates are the credits chain's, played by the bench's own scripts).
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs continue-pair-sav [--jobs n]  (also COOP_NET=80/30 COOP_NET_SEED=1)
import { join } from 'node:path';
import { mkdirSync, rmSync } from 'node:fs';
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { LOCAL } from '../lib/emu.mjs';
import { pos, partnerObj, po, inOverworld } from '../lib/game.mjs';
import { lua, synced, saveFromMenu, joint } from './joint-save.mjs';
import { pointsOf, nightlyStates, badgeFlagAt, fingerprint, fingerStr, fingerDiff, sameFinger, diffList, sharedStory, continueAndSettle } from '../lib/continue-bench.mjs';
import { REC } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'CONTINUE from the real .sav of a pair game at several story points: both games as saved, partner link, joint save and story intact';
export const unlocked = true;
export const skip = () => (pointsOf().length ? (pointsOf().some((p) => nightlyStates(p)) ? undefined : `no credits-chain savestates for ${REC.id} (play the credits chain, or set COOP_NIGHTLY_DIR)`) : `no story points for ${REC.id}`);

export default async function (t) {
  const dir = join(LOCAL, ...(process.env.COOP_JOB ? [`job${process.env.COOP_JOB}`] : []), 'continue');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  for (const pt of pointsOf()) {
    const ss = nightlyStates(pt);
    if (!ss) { t.note(`${pt}: no credits-chain savestates for ${REC.id}: skipped`); continue; }
    const badge = badgeFlagAt(pt);
    const savA = join(dir, `${pt}.A.sav`), savB = join(dir, `${pt}.B.sav`);
    // ---- (1) play together at the story point and save: the game writes its own .sav
    let before = {}, bef2 = {};
    let d = await Duo.start({ stateA: ss.A, stateB: ss.B, savA, savB });
    try {
      // the chain's savestates carry the stub they were saved with: one from an older stub crashes the game on load (the title comes up)
      if (!(await inOverworld(d.A)) || !(await inOverworld(d.B))) { t.check(`${pt} (0) the chain's savestates load into the overworld with the current stub`, false, `not in the overworld after the load: older than the stub? play the chain again (credits-chain.mjs ${REC.id} --stretch ${pt} --dir D, COOP_NIGHTLY_DIR=D)`); continue; }
      await Promise.all([d.A.lua('coop.client:install()'), d.B.lua('coop.client:install()')]);
      await d.step(30);
      await d.connect();
      const ok = await d.until(() => synced(d), { max: 900 });
      const r = await saveFromMenu(d, d.A);
      await d.step(180);
      before = { A: await fingerprint(d.A, badge), B: await fingerprint(d.B, badge), pa: await pos(d.A) };
      t.check(`${pt} (1) the pair at the story point saves together: a joint save, both .sav files hold a game`,
        ok >= 0 && r.frames >= 0 && before.A.joint >= 1 && before.A.joint === before.B.joint && savedOnDisk(savA) && savedOnDisk(savB),
        `synced ${ok}; save ${r.frames} frames; joint ${before.A.joint}/${before.B.joint}; .sav ${savedOnDisk(savA)}/${savedOnDisk(savB)}; A ${fingerStr(before.A)}`);
    } finally { await d.close(); }

    // ---- (2) fresh emulators, only the .sav files: CONTINUE on both, then the pair is made again
    d = await Duo.start({ savA, savB });
    try {
      const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
      const after = { A: await fingerprint(d.A, badge), B: await fingerprint(d.B, badge) };
      t.check(`${pt} (2) both games pick CONTINUE from the .sav alone and are exactly as saved (position, badge, money, party, trainer, story, joint save)`,
        back[0] >= 0 && back[1] >= 0 && !sameFinger(before.A, after.A).length && !sameFinger(before.B, after.B).length,
        `back ${back}; A: ${fingerDiff(before.A, after.A)}; B: ${fingerDiff(before.B, after.B)}`);
      const la = d.A.logs.length, lb = d.B.logs.length;
      await d.connect();
      const ok = await d.until(() => synced(d), { max: 1800 });
      await d.step(300);
      const j = [await joint(d.A), await joint(d.B)];
      const note = [...d.A.logs.slice(la), ...d.B.logs.slice(lb)].filter((l) => msgAny(['save.back'], ['differ', 'must_reload'], 'i').test(l));
      const sa = await sharedStory(d.A), sb = await sharedStory(d.B);
      t.check(`${pt} (3) the partner link works after CONTINUE: hello exchanged, the same joint save in both, no "saves differ" note, the same shared story`,
        ok >= 0 && j[0] === before.A.joint && j[1] === before.A.joint && note.length === 0 && (await lua(d.A, 'coop.client.must_reload')) === 'false' && diffList(sa, sb) === 'none',
        `synced ${ok}; joint ${j} (saved ${before.A.joint}); story diff ${diffList(sa, sb)}; ${note.join(' | ') || 'no note'}`);
      // the mod keeps working: A walks, B's copy of A follows; flags still reach the other game; a second joint save
      let moved = false, a1 = await pos(d.A);
      for (const dir of ['LEFT', 'RIGHT', 'DOWN', 'UP']) { const q = await d.walk(d.A, dir, 1); if (q.x !== a1.x || q.y !== a1.y || q.map !== a1.map) { a1 = q; moved = true; break; } }
      await d.step(180);
      const ghost = await partnerObj(d.B);
      t.check(`${pt} (4) A walks a tile and B's copy of A follows`, moved && ghost && ghost.x === a1.x && ghost.y === a1.y,
        `A ${a1.x},${a1.y} moved ${moved}; B's copy ${po(ghost)}`);
      const r = await saveFromMenu(d, d.B);
      await d.step(120);
      t.check(`${pt} (5) a second joint save from B's menu works after CONTINUE`, r.frames >= 0 && (await joint(d.A)) === j[0] + 1 && (await joint(d.B)) === j[0] + 1,
        `${r.frames} frames; joint ${await joint(d.A)}/${await joint(d.B)} (was ${j[0]})`);
    } finally { await d.close(); }
  }
}
