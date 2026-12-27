// SPDX-License-Identifier: GPL-3.0-or-later

// trio-field-pick-reset: the picks of two things in the field with three players (trio-field-pick) after a joint save, and one player
// resets in the middle: A has taken its own and waits for the others, B has its yes/no open and C, who has not chosen yet,
// resets and picks CONTINUE. The three go back to the joint save, from before the pick.
// Pass = the three together and free, nobody with either thing and the choice open in the three games; then each takes the one it asks
// for, once, as in a first pick. Single picks: COOP_TFR=fossils or dojo
import { flag, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { start } from './trio-scenes-starter.mjs';
import { confirming, yesno } from './frlg-starters-pick.mjs';
import { saveFromMenu, joint, lua } from './joint-save.mjs';
import { step, UI } from './pair-trade.mjs';
import { playOn } from './trio-save-cut-reset.mjs';
import { face } from './frlg-dojo-pick.mjs';
import { setup, round, picks } from './trio-field-pick.mjs';
import { checkpointsOn } from '../lib/duo.mjs';

export const title = 'trio: a player resets in a pick of two things (fossils, the dojo): the three go back to before it and each takes one';
export const unlocked = true;

const LIFE = 'coop.client.life';

async function run(t, st, P, what, opts) {
  const name = P.names.join(' / ');
  const d = await start(st);
  try {
    const { A, B, C } = d;
    for (const e of d.all) await checkpointsOn(e);
    await setup(t, d, P, opts.at);
    const first = await saveFromMenu(d, A);
    const nums = await Promise.all(d.all.map(joint));
    t.check(`${name}: a joint save of the three before the pick (precondition)`, first.frames >= 0 && nums.join() === '1,1,1', `${first.frames} frames; joint ${nums}`);
    const has = async (e) => [await what.got(e, 0), await what.got(e, 1)].map(Number).join('');
    const before = await Promise.all(d.all.map((e) => lua(e, LIFE)));

    // A to the end of its pick, B up to its yes/no
    const open = async (e, i) => {
      let n = -1;
      for (let k = 0; k < 4 && n < 0; k++) { await e.press(KEY.A, 4, 4); n = await d.until(async () => (await confirming(e)) === String(opts.take[i]), { max: 300 }); }
      return n >= 0;
    };
    const a = await open(A, 0), waits = () => lua(A, 'coop.client:_field_parked()');
    for (let k = 0; k < 120 && (await waits()) !== 'true'; k++) {
      await A.press((await yesno(A)) && (await confirming(A)) === 'nil' ? KEY.B : KEY.A, 4, 0);
      await d.step(16);
    }
    const parked = await waits(), b = await open(B, 1);
    await C.reset();
    t.check(`${name}: A has chosen and waits for the others, B has its yes/no open and C resets (precondition)`, a && b && parked === 'true', `A yes/no ${a}, waits ${parked}; B yes/no ${b}`);

    // A and B play on, as their players would (NO to the nickname and to B's open question), until our box says each goes back
    let n = 0;
    const told = async (e) => (await lua(e, 'coop.client.must_reload')) === 'true' && (await step(e))?.ui === UI.SAY;
    const seen = [false, false];
    for (; n < 600 && !seen.every(Boolean); n++) {
      for (const [i, e] of [A, B].entries()) {
        seen[i] ||= await told(e);
        await e.keys(seen[i] ? 0 : (await yesno(e)) ? KEY.B : n % 2 ? 0 : i ? KEY.B : KEY.A);
      }
      await C.keys(await inOverworld(C) ? 0 : n % 6 === 0 ? KEY.START : n % 6 === 3 ? KEY.A : 0);
      await d.step(4);
      for (const e of d.all) await e.keys(0);
      await d.step(12);
    }
    t.check(`${name}: A and B are told to go back to the save, in a box of its own`, seen.every(Boolean), `A/B ${seen.join('/')} after ${n * 16} frames`);
    const { ok, times } = await playOn(d, C, async () => (await inOverworld(C)) && (await lua(C, LIFE)) !== before[2]);
    const after = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    const now = await Promise.all(d.all.map(has)), done = await Promise.all(d.all.map((e) => flag(e, P.done)));
    t.check(`${name}: the three are together and free, each back at the save`, ok && after.every((l, i) => l !== before[i]),
      `returns A/B/C ${times.join('/')}; new game ${after.map((l, i) => l !== before[i]).join('/')}`);
    t.check(`${name}: nobody has either thing and the choice is open in the three`, now.join() === '00,00,00' && done.every((x) => x === 0), `has ${now}; closed ${done}`);
    for (const i of [0, 1, 2]) await face(d, d.all[i], opts.at[i]);
    await round(t, d, P, what, { ...opts, label: 'again: ' });
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!PLACE.fossils || !PLACE.dojo) { t.note('not on this game: no pick of two things in the field'); return; }
  const { fossils: [F, f], dojo: [D, j] } = picks(), want = process.env.COOP_TFR;
  if (!want || want === 'fossils') await run(t, states.littleroot, F, f, { take: [0, 1, 0], at: [F.a[0], F.b[1], F.b[0]] });
  if (!want || want === 'dojo') await run(t, states.littleroot, D, j, { take: [0, 1, 1], at: [D.a[0], D.b[1], D.a[1]] });
}
