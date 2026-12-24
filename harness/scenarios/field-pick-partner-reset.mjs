// SPDX-License-Identifier: GPL-3.0-or-later

// field-pick-partner-reset: both save together next to a pick of the field (Oak's lab, Mt. Moon's fossils, the Fighting Dojo); A chooses
// and waits for B to choose, and B resets without choosing and picks CONTINUE. A is sent back to the joint save as well.
// Pass = the two together and free, each back at the save, the choice open and nobody with anything of it; then the yes/no
// of an object opens again. A waited inside its own script, where the way back to the save cannot open, for a choice B could not make until A
// was back: neither could go on. Single places: COOP_FPR=lab,fossils,dojo
import { KEY } from '../lib/emu.mjs';
import { flag, inOverworld, varGet } from '../lib/game.mjs';
import { PLACE, A as ADDR } from '../lib/addr.mjs';
import { checkpointsOn } from '../lib/duo.mjs';
import { LAB, atTheLab, toBall, openBall, yesno, confirming } from './frlg-starters-pick.mjs';
import { atThePlace, face } from './frlg-dojo-pick.mjs';
import { saveFromMenu, joint, lua } from './joint-save.mjs';
import { step, UI } from './pair-trade.mjs';
import { playOn } from './trio-save-cut-reset.mjs';

export const title = 'a player resets while the partner waits for their choice (the lab, the fossils, the dojo): both go back to the save';
export const unlocked = true;

const LIFE = 'coop.client.life';

async function run(t, d, name, { a, b, open, closed, lead = false }) {
  try {
    const { A, B } = d;
    for (const e of d.all) await checkpointsOn(e);
    const first = await saveFromMenu(d, A);
    const nums = await Promise.all(d.all.map(joint));
    t.check(`${name}: a joint save before the pick (precondition)`, first.frames >= 0 && nums.join() === '1,1', `${first.frames} frames; joint ${nums}`);
    const before = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    await a();
    const waits = () => lua(A, 'coop.client:_field_parked()');
    for (let k = 0; k < 150 && (await waits()) !== 'true'; k++) {
      await A.press((await yesno(A)) && (await confirming(A)) === 'nil' ? KEY.B : KEY.A, 4, 0);
      await d.step(16);
    }
    const parked = await waits();
    await B.reset();
    t.check(`${name}: A has chosen and waits for B, who resets (precondition)`, parked === 'true', `waits ${parked}`);
    // A plays on, as its player would, until our box says it goes back: the nickname's NO and, in the lab, the rival's walk and battle
    let played = 0;
    for (; played < 1200 && !((await lua(A, 'coop.client.must_reload')) === 'true' && [UI.SAY].includes((await step(A))?.ui)); played++) {
      const f = played, title = !(await inOverworld(B));
      await A.keys((await yesno(A)) && (await confirming(A)) === 'nil' ? KEY.B : f % 2 ? 0 : KEY.A);
      await B.keys(!title ? 0 : f % 6 === 0 ? KEY.START : f % 6 === 3 ? KEY.A : 0);
      await d.step(4); await A.keys(0); await B.keys(0); await d.step(12);
    }
    t.check(`${name}: A is told to go back to the save, in a box of its own`, played < 1200, `after ${played * 16} frames`);
    const { ok, times } = await playOn(d, B, async () => (await inOverworld(B)) && (await lua(B, LIFE)) !== before[1]);
    const after = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    t.check(`${name}: the two are together and free, each back at the save`, ok && after.every((l, i) => l !== before[i]),
      `returns A/B ${times.join('/')}; new game ${after.map((l, i) => l !== before[i]).join('/')}; A: ${A.logs.filter((l) => !/__EVAL__|^@@/.test(l)).slice(-3).join(' | ')}`);
    const left = await Promise.all(d.all.map(closed));
    t.check(`${name}: the choice is open in both and nobody has anything of it`, left.every((x) => !x), `closed ${left}`);
    const chooser = lead ? A : B;
    await b();
    const again = await open(chooser);
    t.check(`${name}: ${chooser.name} can choose again`, again, `yes/no ${await confirming(chooser)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!LAB || !PLACE.fossils || !PLACE.dojo) { t.note('not on this game: no pick in the field'); return; }
  const want = (w) => !process.env.COOP_FPR || process.env.COOP_FPR.split(',').includes(w);
  if (want('lab')) {
    const d = await atTheLab(t, states);
    await run(t, d, 'lab', {
      a: async () => { await toBall(d, d.A, 0); await openBall(d, d.A, 0); await d.A.press(KEY.A, 4, 10); },
      lead: true, // the host chooses first there, the guest's ball waits for it
      b: () => toBall(d, d.A, 1),
      open: async (e) => {
        for (let k = 0; k < 12 && (await confirming(e)) !== '1'; k++) { await e.press(KEY.A, 4, 0); await d.step(60); } // the ball's text first
        return (await confirming(e)) === '1';
      },
      closed: async (e) => (await e.r8(ADDR.gPlayerPartyCount)) > 0 || (await varGet(e, LAB.scene)) > 2,
    });
  }
  for (const [w, P] of [['fossils', PLACE.fossils], ['dojo', PLACE.dojo]]) {
    if (!want(w)) continue;
    const d = await atThePlace(t, states, P, 0, 1, `${w}:`);
    const ask = async (e, i) => {
      for (let k = 0; k < 4; k++) { await e.press(KEY.A, 4, 4); if ((await d.until(async () => (await confirming(e)) === String(i), { max: 300 })) >= 0) return true; }
      return false;
    };
    await run(t, d, w, {
      a: async () => { await ask(d.A, 0); await d.A.press(KEY.A, 4, 10); },
      b: () => face(d, d.B, P.b[1]),
      open: (e) => ask(e, 1),
      closed: async (e) => (await flag(e, P.done)) === 1 || (P.own ? (await flag(e, P.own[0])) === 1 : false),
    });
  }
}
