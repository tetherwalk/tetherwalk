// SPDX-License-Identifier: GPL-3.0-or-later

// save-now-during-recap: is "Save now" (and the rolling autosave) open while the game replays the Quest Log recap?
// FireRed/LeafGreen play "Previously on your quest" on CONTINUE (gQuestLogState 2 = playback, 3 = last scene) and move the player themselves; the
// recap writes recorded flags and vars into SaveBlock1. Coop:_cp_still() (the gate of Save now, of the autosave and of the joint checkpoints) is
// asked while the recap runs. The gate is read in the code at the same time: it never asks _ql_replaying().
// How the recap is produced: a REAL recap needs a recorded event (frlg-quest-log-recap-join builds one with a duel; the chain's scripted points record none), so this
// probe sets gQuestLogState to 2 in a free overworld seat of a game played alone (the portal's "Play alone": solo checkpoints on, stub in) and
// asks the two questions the recap raises: does the gate say free (_cp_still) while _ql_replaying() is true, and does Save now then write a
// checkpoint. Invented memory setup: gQuestLogState (the recap's own state byte) only. Check (1) is the finding: it FAILS while the gate is open
// during the recap (a defect, recorded with this probe; not fixed here: lua/lib/coop.lua is under two open PRs).
// Emerald has no recap: there only the control runs (the gate is open and _ql_replaying() is false, so the new term costs nothing).
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs save-now-during-recap  (also COOP_NET=80/30 COOP_NET_SEED=1)
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, inOverworld } from '../lib/game.mjs';
import { lua } from './joint-save.mjs';

export const title = 'Save now while the Quest Log recap plays (FireRed family): the save gate must be closed, a checkpoint must not be taken';
export const unlocked = true;

const newest = (e) => lua(e, 'coop.client.cp.idx.solo[1] and coop.client.cp.idx.solo[1].id or ""');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A } = d;
  try {
    await checkpointsOn(A, { solo: true });
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)})`);
    await d.step(180);
    const free0 = (await lua(A, 'coop.client:_cp_still()')) === 'true' && (await inOverworld(A));
    t.check('(0) control: free in the overworld outside the recap, the gate is open', free0, `_cp_still ${await lua(A, 'coop.client:_cp_still()')}`);
    const n0 = await newest(A);
    if (!SYM.gQuestLogState) { t.check('(2) no Quest Log here: _ql_replaying() is false', (await lua(A, 'coop.client:_ql_replaying()')) === 'false', 'no recap on this game'); return; }
    for (const q of [2, 3]) {
      await A.w8(SYM.gQuestLogState, q);
      await d.step(2);
      const rep = await lua(A, 'coop.client:_ql_replaying()');
      const still = await lua(A, 'coop.client:_cp_still()');
      const before = await newest(A);
      const r = await lua(A, 'coop.cp_save_solo()');
      await d.step(30);
      const after = await newest(A);
      const wrote = after !== before;
      await A.w8(SYM.gQuestLogState, 0);
      await d.step(60);
      t.check(`(1) gQuestLogState ${q}: the seat is not free for a save while the recap replays`,
        rep === 'true' && still !== 'true' && !wrote,
        `_ql_replaying ${rep}; _cp_still ${still}; Save now answered ${r}; checkpoint written during the recap ${wrote}`);
    }
    t.note(`solo checkpoints before the probe: ${n0 || 'none'}`);
  } finally { await d.close(); }
}
