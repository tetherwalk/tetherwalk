// SPDX-License-Identifier: GPL-3.0-or-later

// trio-field-pick: three players at a pick of TWO things in the field (FireRed / LeafGreen): Mt. Moon's Dome and Helix fossils, and
// the Fighting Dojo's Hitmonlee and Hitmonchan. There is nothing "left over" for a third player there: the first two take
// one each (as in a duo) and the third takes the one they want of the two.
// Pass = the three get control back with the choice closed; A has the first one, B the second, C the one it asked for, nobody has two.
// (3) the fossils again with C south of the two, who wait on the only tiles below the fossils: C walks there by keys, through A.
// Invented memory setup, as frlg-fossil-pick's: new games with a level 100 lead and a Repel, warped next to the objects.
import { flag, setVar, setFlag, bagCount, partyMon, givePokemon, pos, posStr, warpVia } from '../lib/game.mjs';
import { A as ADDR, PLACE, K } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { start, card } from './trio-scenes-starter.mjs';
import { unset, face } from './frlg-dojo-pick.mjs';
import { yesno, confirming, refusal } from './frlg-starters-pick.mjs';

export const title = 'trio: a pick of two things (fossils, the dojo): the first two take one each and the third player is not left without';

const BOUND = 2400;

const apart = async (e) => (await e.lua('return tostring(coop.client:_partner_ok())')) === 'false';

/** take: the object each seat asks for (0 or 1), at: the tile of each, order: who asks first; cut: the seat whose connection dies
 * with its own yes/no open, and that answers YES all the same (the others' yes/no waits until the room is whole again). */
export async function run(t, st, P, what, opts) {
  const d = await start(st);
  try {
    await setup(t, d, P, opts.at);
    await round(t, d, P, what, opts);
  } finally { await d.close(); }
}

/** The three next to the objects, the choice still open in each game. */
export async function setup(t, d, P, at) {
  await card(t, d, 1, 'setup'); // the third player's card of a new game, out of the way
  for (const e of d.all) {
    await givePokemon(e, { level: 100, exp: 1059860, hp: 999, stat: 999 });
    await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250);
    await setVar(e, P.scene, 1);
    await setFlag(e, P.beaten);
    for (const f of [P.done, ...P.hide, ...(P.own ?? [])]) await unset(e, f);
  }
  for (const i of [1, 2, 0]) await warpVia(d.all[i], P.group, P.map, at[i][0], at[i][1], { adv: (n) => d.step(n) });
  await d.step(60);
  for (const i of [0, 1, 2]) await face(d, d.all[i], at[i]);
}

const parked = (e, from) => e.logs.slice(from).some((l) => /field pick: parked/.test(l));

// `e` walks by held keys to tile [x, y] and turns to dir, the three games running (the others are waiting); false where it stops short
async function walk(d, e, [x, y, dir]) {
  for (let i = 0; i < 12; i++) {
    const p = await pos(e);
    if (p.x === x && p.y === y) break;
    await e.keys(KEY[p.y < y ? 'DOWN' : p.y > y ? 'UP' : p.x < x ? 'RIGHT' : 'LEFT']); await d.step(17); await e.keys(0); await d.step(3);
  }
  const p = await pos(e);
  if (p.x !== x || p.y !== y) return false;
  await d.step(24);
  await e.press(KEY[dir], 6, 10);
  return true;
}

/** One pick by each of the three, as run's options say. walkTo: seat C walks there (walkTo = its tile and facing) only once
 * the two before it are waiting. */
export async function round(t, d, P, what, { take, order = [0, 1, 2], cut = -1, label = '', walkTo }) {
  const name = `${label}${P.names.join(' / ')}`;
  const from = d.all.map((e) => e.logs.length);
  const said = [];
  // one after the other: each talks to its object and says YES until the yes/no is gone
  for (const i of order) {
    const e = d.all[i];
    if (walkTo && i === 2) {
      // the two read their "obtained" messages through to the wait
      let both = false;
      for (let k = 0; k < 30 && !both; k++) {
        both = parked(d.A, from[0]) && parked(d.B, from[1]);
        for (const [j, x] of [d.A, d.B].entries()) if (!parked(x, from[j])) await x.press(KEY.A, 4, 4);
        await d.step(30);
      }
      await d.step(1500); // past the repeats of the waiting ones' word: they are still waiting
      const there = await walk(d, e, walkTo);
      t.check(`${name}: ${e.name} walks up to its object past the two that wait`, both && there, `both parked ${both}; ${e.name} at ${posStr(await pos(e))}, wants (${walkTo[0]},${walkTo[1]})`);
      if (!there) break;
    }
    let open = -1;
    for (let k = 0; k < (cut < 0 ? 1 : 6) && open < 0; k++) {
      await e.press(KEY.A, 4, 4);
      open = await d.until(async () => (await confirming(e)) === String(take[i]), { max: cut < 0 ? 600 : 300 });
    }
    if (i === cut) {
      d.net.cut(e);
      const n = await d.until(() => apart(e), { max: 120 });
      t.check(`${name}: ${e.name}'s connection dies with its yes/no open`, open >= 0 && n >= 0, `seen in ${n} frames`);
    }
    await d.step(30);
    let yes = false;
    for (let k = 0; k < 6 && !yes && open >= 0; k++) { await e.press(KEY.A, 4, 40); yes = (await confirming(e)) === 'nil'; }
    said.push(`${e.name} yes/no ${open >= 0} YES ${yes} refuse ${await refusal(e)}`);
    if (!yes) break;
  }
  t.check(`${name}: the three can take the one they ask for (${take.map((k) => P.names[k]).join(', ')})`, said.length === 3 && said.every((x) => /YES true/.test(x)), said.join('; '));
  // everybody plays on until free with the choice closed
  let used = -1;
  for (let n = 0; n < BOUND; n += 18) {
    const ok = [];
    for (const e of d.all) ok.push((await flag(e, P.done)) === 1 && (await what.idle(e)));
    if (ok.every(Boolean)) { used = n; break; }
    for (const [i, e] of d.all.entries()) await e.keys(ok[i] ? 0 : (await yesno(e)) ? KEY.B : KEY.A);
    await d.step(4);
    for (const e of d.all) await e.keys(0);
    await d.step(14);
  }
  const log = (e, i) => e.logs.slice(from[i]).filter((l) => /field pick/.test(l)).join(' | ');
  t.check(`${name}: the three get control back with the choice closed`, used >= 0,
    `${used} frames; ${(await Promise.all(d.all.map(async (e, i) => `${e.name} ${posStr(await pos(e))} done ${await flag(e, P.done)} idle ${await what.idle(e)}: ${log(e, i)}`))).join(' // ')}`);
  await d.step(600); // a delivery to the partner arrives a few seconds later
  const has = await Promise.all(d.all.map(async (e) => [await what.got(e, 0), await what.got(e, 1)].map(Number).join('')));
  t.check(`${name}: each has the one it asked for, and nobody has two`,
    has.join() === take.map((k) => (k === 1 ? '01' : '10')).join(), `A ${has[0]}, B ${has[1]}, C ${has[2]}`);
}

/** The two picks of the game: what "free" and "has it" mean at each. */
export function picks() {
  const idle = async (e) => (await e.r8(ADDR.sGlobalScriptContextStatus)) === 2 && (await e.r8(ADDR.sLockFieldControls)) === 0;
  const F = PLACE.fossils, D = PLACE.dojo;
  const species = async (e) => { const s = []; for (let i = 0; i < 6; i++) s.push((await partyMon(e, i)).species); return s; };
  return {
    fossils: [F, { idle, got: async (e, i) => (await bagCount(e, F.items[i])) === 1 && (await flag(e, F.own[i])) === 1 }],
    dojo: [D, { idle, got: async (e, i) => (await species(e)).includes(D.species[i]) }],
  };
}

export default async function (t, states) {
  if (!PLACE.fossils || !PLACE.dojo) { t.note('not on this game: no pick of two things in the field'); return; }
  // C has the tile nobody uses on the side of its object: A picks the first object from its own side, B the second from the other
  const { fossils: [F, f], dojo: [D, j] } = picks();
  await run(t, states.littleroot, F, f, { take: [0, 1, 0], at: [F.a[0], F.b[1], F.b[0]] });
  await run(t, states.littleroot, D, j, { take: [0, 1, 1], at: [D.a[0], D.b[1], D.a[1]] });
  // two tiles below the first object, under the tile A waits on
  const south = [F.a[0][0], F.a[0][1] + 2, 'UP'];
  await run(t, states.littleroot, F, f, { take: [0, 1, 0], at: [F.a[0], F.a[1], south], walkTo: F.a[0], label: 'from the south: ' });
}
