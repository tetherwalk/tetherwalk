// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-quest-log-recap-join: FireRed's Quest Log recap after CONTINUE, with the partner joining. Both save together, B resets and picks CONTINUE.
// Run 1 presses NOTHING: the recap must play to its natural end (hundreds of frames), never cut by the join. Run 2 presses A once
// in the recap: the game's own skip ends it at once. Cause: the join's "pause" session (Trade:link) held the field and froze it.
import { KEY } from '../lib/emu.mjs';
import { A as SYM, inOverworld } from '../lib/game.mjs';
import { synced, lua, tap, saveFromMenu } from './joint-save.mjs';
import { talk, drive, step, UI } from './pair-trade.mjs';
import { flag, setFlag, givePokemon } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { FLAG_SYS_GAME_CLEAR, STRONG, WEAK, snap, duelRuns } from './final-duel-link-battle.mjs';
import { bounce } from './cheat-mode-activation.mjs';
import { Duo } from '../lib/duo.mjs';

export const title = 'FireRed Quest Log recap after CONTINUE: nothing pressed, it stays; the skip button cuts it short (the skip still plays the last scene)';
export const unlocked = true;
export const skip = () => (SYM.gQuestLogState ? undefined : 'this game has no Quest Log');

const NATURAL = 400; // the vanilla recap of this save plays ~520 frames then ~170 of the last scene; far above any skip

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[0], slot: 0 });
    await givePokemon(d.A, { ...STRONG, species: PLACE.duel.strongA[1], slot: 1 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[0], slot: 0 });
    await givePokemon(d.B, { ...WEAK, species: PLACE.duel.weakB[1], slot: 1 });
    await d.connect();
    await d.walk(d.B, 'RIGHT', 1);
    await d.until(() => synced(d), { max: 600 });
    await setFlag(d.A, FLAG_SYS_GAME_CLEAR);
    await d.until(async () => (await flag(d.B, FLAG_SYS_GAME_CLEAR)) === 1, { max: 300 });
    const battling = async () => !(await inOverworld(d.A)) || !(await inOverworld(d.B)) ||
      (await lua(d.A, 'coop.client.pair:busy()')) === 'true' || (await lua(d.B, 'coop.client.pair:busy()')) === 'true';
    let ok = await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    await tap(d, d.A, KEY.B); await drive(d, new Map());
    await setFlag(d.A, FLAG_SYS_GAME_CLEAR);
    await d.until(async () => (await flag(d.B, FLAG_SYS_GAME_CLEAR)) === 1, { max: 300 });
    const before = { A: await snap(d.A), B: await snap(d.B) };
    await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    await drive(d, new Map([[d.A, { menu: [3] }], [d.B, { ask: [true] }]]), { stop: battling });
    await duelRuns(t, d, { format: 2, a: 1, b: 2, label: '(1) duel' }, before);
    await talk(d, d.A, 'RIGHT');
    await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
    await drive(d, new Map([[d.A, { menu: [3] }], [d.B, { ask: [false] }]]), { stop: battling });
    await d.step(120);
    const saved = await saveFromMenu(d, process.env.QL_SAVER === 'B' ? d.B : d.A);
    t.note(`joint save ${saved.frames}`);
    // One reload of B: count the frames the recap (ql 2/3) lasts; optionally press `press` after `at` frames of it.
    const recap = async (label, press, at) => {
      await saveFromMenu(d, d.A);
      const orig = d.step.bind(d);
      let n = 0, seen = false, done = false;
      d.step = async (k = 1) => {
        for (let i = 0; i < k; i++) {
          await orig(1);
          const q = await d.B.r8(SYM.gQuestLogState);
          if (q >= 2) { seen = true; n++; if (press && n === at) await d.B.keys(press); else if (press && n === at + 4) await d.B.keys(0); }
          else if (seen) done = true;
        }
      };
      await bounce(d, d.B);
      for (let i = 0; i < 40 && !done; i++) await d.step(50);
      d.step = orig;
      t.note(`${label}: recap ${seen ? 'seen' : 'NOT seen'}, ${n} frames, ended ${done}`);
      return { seen, n, done };
    };
    const r1 = await recap('(1) nothing pressed', 0, 0);
    t.check('recap runs', r1.seen, 'the save carries a Quest Log to replay');
    t.check('nothing pressed: the recap plays to its natural end', r1.n >= NATURAL && r1.done, `${r1.n} frames`);
    const r2 = await recap('(2) A pressed', KEY.A, 120);
    t.check('the skip button cuts it short (the skip still plays the last scene)', r2.seen && r2.done && r2.n < r1.n - 200, `${r2.n} frames`);
  } finally { await d.close(); }
}
