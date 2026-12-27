// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-dojo-pick: the Fighting Dojo's Hitmonlee and Hitmonchan balls are an exclusive
// pick in the field, like Oak's balls (frlg-starters-pick): each ball is each player's own script (kind 3), both choose at the same time, each
// in their own game; the ball's yes/no is the claim, the first to confirm a ball has it, the partner's YES on it is refused with
// the native "no" sound and they take the other one. After the pick both wait for each other at the "received" message, before
// the shared FLAG_GOT_HITMON_FROM_DOJO (the park); the first one there sees "Waiting for <partner>'s choice...".
// Two runs: (1) the same ball (Hitmonlee) on the same frame: one keeps it, the other is refused and takes Hitmonchan; (2) both at
// once on the two balls.
// Pass = both get control back within a bound with the done flag set, each has the Pokemon it picked and not the other one,
// someone parked and both went on together, the done flag and the picked ball's hide flag set in each game (both are each player's own).
// (3) one picks with no partner connected, the other joins afterwards and still picks; (4) the partner is on another map.
// Invented memory setup (it does not exist in the game): two new games, each with a level 100 lead and a Repel (no wild
// battle on the way), the dojo's var 1 (the master's trigger off) and the master beaten (the ball's script turns him to the
// balls), warped next to the balls. Only on a game with PLACE.dojo
// (FireRed). pickRuns is shared with frlg-fossil-pick (Mt. Moon's fossils).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, flag, setFlag, setVar, partyMon, givePokemon } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';
import { both, stepTo, free, clearFlag, yesno, st, confirming, refusal, awaitConfirm, sayNo } from './frlg-starters-pick.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'FireRed dojo: Hitmonlee / Hitmonchan picked like the starters, the first to confirm a ball has it, both wait for each other';

const BOUND = 2400; // frames a whole pick may take (both played, the park released): 40 s; beyond it the wait is endless
const marks = (d) => [d.A.logs.length, d.B.logs.length];
// Radical Red's dojo flags are CFRU's own (0x900 and up, in PLACE.extFlags): frlg-starters-pick's clearFlag reads SaveBlock1 only
export async function unset(e, f) {
  if (!(PLACE.extFlags && f >= 0x900)) return clearFlag(e, f);
  const at = PLACE.extFlags + ((f - 0x900) >> 3);
  await e.w8(at, (await e.r8(at)) & ~(1 << (f & 7)));
}

// `e` walks to tile [x, y, dir] and faces dir (the object there blocks: the press only turns)
export async function face(d, e, [x, y, dir]) {
  const p = await stepTo(e, x, y);
  if (p.x !== x || p.y !== y) throw new Error(`${e.name} does not reach (${x},${y}): ${posStr(p)}`);
  await d.step(24);
  await e.press(KEY[dir], 6, 10);
  await d.step(6);
}

// Both new games on the place's map, connected, A at its tile for object ia and B at its tile for object ib, facing them
export async function atThePlace(t, states, P, ia, ib, label, { bAway = false, late = false } = {}) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  if (!late) await d.connect();
  for (const e of [d.A, d.B]) {
    await givePokemon(e, { level: 100, exp: 1059860, hp: 999, stat: 999 });
    await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250);
    await setVar(e, P.scene, 1);
    await setFlag(e, P.beaten);
    for (const f of [P.done, ...P.hide, ...(P.own ?? [])]) await unset(e, f);
  }
  if (!bAway) await warpVia(d.B, P.group, P.map, P.b[ib][0], P.b[ib][1], { adv: (n) => d.step(n) });
  await warpVia(d.A, P.group, P.map, P.a[ia][0], P.a[ia][1], { adv: (n) => d.step(n) });
  await d.step(60);
  await face(d, d.A, P.a[ia]); if (!bAway) await face(d, d.B, P.b[ib]);
  const pa = await pos(d.A), pb = await pos(d.B);
  t.check(`${label} both at their objects, free`, (await free(d.A)) && (await free(d.B)), `A ${posStr(pa)} ${await st(d.A)}; B ${posStr(pb)} ${await st(d.B)}`);
  return d;
}

// Plays both games past the pick with A (B on a nickname's yes/no) until both are free with the done flag set; -1 past BOUND
async function finish(d, P) {
  for (let used = 0; used < BOUND; used += 18) {
    const done = [];
    for (const e of [d.A, d.B]) done.push((await free(e)) && (await flag(e, P.done)) === 1);
    if (done[0] && done[1]) return used;
    const keys = [];
    for (const [k, e] of [d.A, d.B].entries()) keys.push(done[k] ? 0 : (await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A);
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}

// What both games ended with: each its own pick (got(e, i)), the park, the shared flags equal
async function outcome(t, d, P, what, from, [ia, ib], label) {
  const used = await finish(d, P);
  const logs = (e, k) => e.logs.slice(from[k]).filter((l) => msgAny(['note.wait_partner', 'note.wait_accept'], ['field pick']).test(l)).join(' | ');
  t.check(`${label} both get control back within ${BOUND / 60} s with the choice closed (flag 0x${P.done.toString(16)} in both)`, used >= 0,
    `${used} frames; A ${posStr(await pos(d.A))} ${await st(d.A)}; B ${posStr(await pos(d.B))} ${await st(d.B)}`);
  await d.step(600); // a delivery to the partner arrives a few seconds after the pick: what each holds is read after it
  const ok = (await what.got(d.A, ia)) && !(await what.got(d.A, ib)) && (await what.got(d.B, ib)) && !(await what.got(d.B, ia));
  t.check(`${label} A has the ${P.names[ia]}, B the ${P.names[ib]}, and neither the other one`, ok, `A ${await what.show(d.A)}; B ${await what.show(d.B)}`);
  const went = d.A.hasLog(/field pick: both picked/, from[0]) && d.B.hasLog(/field pick: both picked/, from[1]);
  const parked = d.A.hasLog(/field pick: parked/, from[0]) || d.B.hasLog(/field pick: parked/, from[1]);
  t.check(`${label} the first one past the pick waits before the choice closes; both go on together (the park)`, went && parked,
    `A ${logs(d.A, 0)}; B ${logs(d.B, 1)}`);
  await d.step(120); // the flags travel every 20 frames
  // the choice is closed in each game by its own flags (done, and the object it picked is gone): none of them travels
  const closed = async (e, i) => (await Promise.all([P.done, P.hide[i]].map((f) => flag(e, f)))).join('');
  const fa = await closed(d.A, ia), fb = await closed(d.B, ib);
  t.check(`${label} each game has the choice closed and its own object gone`, fa === '11' && fb === '11', `A ${fa}; B ${fb}`);
}

// `e` picks object i and nobody else does anything: true when its yes/no opens and it gets to YES
export async function pickAlone(d, e, i) {
  await e.press(KEY.A, 4, 4);
  const n = await awaitConfirm(d, [[e, i]]);
  if (n < 0) return false;
  await d.step(30);
  await e.press(KEY.A, 4, 40);
  return true;
}

// A presses through `e`'s messages until it is free with the choice closed (B on a nickname's yes/no); false past BOUND
export async function playOut(d, e, P) {
  for (let used = 0; used < BOUND; used += 18) {
    if ((await free(e)) && (await flag(e, P.done)) === 1) return true;
    await e.keys((await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A);
    await d.step(4); await e.keys(0); await d.step(14);
  }
  return false;
}

// (4) the partner is in the room but on another map: the Together rule holds A's pick until they come, so neither goes without
async function awayRun(t, states, P, what) {
  const d = await atThePlace(t, states, P, 0, 1, '(4)', { bAway: true });
  try {
    await d.A.press(KEY.A, 4, 60);
    await d.step(120);
    t.check('(4) B on another map: A\'s pick does not open, the story waits for B',
      (await confirming(d.A)) === 'nil' && (await flag(d.A, P.done)) === 0, `${await confirming(d.A)} ${await st(d.A)}`);
    for (let k = 0; k < 4 && !(await free(d.A)); k++) await d.A.press(KEY.A, 4, 30);
    await warpVia(d.B, P.group, P.map, P.b[1][0], P.b[1][1], { adv: (n) => d.step(n) });
    await d.step(120);
    const from = marks(d);
    await face(d, d.A, P.a[0]); await face(d, d.B, P.b[1]);
    await both(d, KEY.A, 4);
    await awaitConfirm(d, [[d.A, 0], [d.B, 1]]);
    await d.step(30);
    await both(d, KEY.A, 40);
    await outcome(t, d, P, what, from, [0, 1], '(4)');
  } finally { await d.close(); }
}

// (3) A picks with no partner connected and the partner joins afterwards: they still pick their own, and neither picks twice
async function lateRun(t, states, P, what) {
  const d = await atThePlace(t, states, P, 0, 1, '(3)', { late: true });
  try {
    const alone = (await pickAlone(d, d.A, 0)) && (await playOut(d, d.A, P));
    t.check(`(3) A, not connected, picks the ${P.names[0]}`, alone && (await what.got(d.A, 0)), await what.show(d.A));
    await d.connect();
    await d.step(300); // the join's flags and any delivery
    const before = await Promise.all([P.done, P.hide[0], P.hide[1]].map((f) => flag(d.B, f)));
    t.check('(3) B joins afterwards with the choice still open and nothing given', before.join('') === '000' && !(await what.got(d.B, 0)) && !(await what.got(d.B, 1)),
      `B flags ${before.join('')} ${await what.show(d.B)}`);
    const picked = await pickAlone(d, d.B, 1);
    const used = picked && (await playOut(d, d.B, P));
    t.check(`(3) B picks the ${P.names[1]} and gets control back`, used, `${await confirming(d.B)} ${await st(d.B)} ${d.B.logs.filter((l) => /field pick/.test(l)).join(' | ')}`);
    await d.step(600);
    t.check(`(3) each has its own pick and not the other one`,
      (await what.got(d.A, 0)) && !(await what.got(d.A, 1)) && (await what.got(d.B, 1)) && !(await what.got(d.B, 0)),
      `A ${await what.show(d.A)}; B ${await what.show(d.B)}`);
    // pressing again where they stand gives nothing more: the choice stays closed in each game
    for (const e of [d.A, d.B]) {
      for (let k = 0; k < 6; k++) await e.press(KEY.A, 4, 30);
      for (let k = 0; k < 6; k++) await e.press(KEY.B, 4, 20);
    }
    await d.step(600);
    t.check('(3) asking again gives nothing more',
      !(await what.got(d.A, 1)) && !(await what.got(d.B, 0)) && (await flag(d.A, P.done)) === 1 && (await flag(d.B, P.done)) === 1,
      `A ${await what.show(d.A)}; B ${await what.show(d.B)}`);
  } finally { await d.close(); }
}

// The runs of frlg-dojo-pick / frlg-fossil-pick on place P; what = { got(e, i): this game has object i's gift, show(e): a failure's detail }
export async function pickRuns(t, states, P, what) {
  // ---- (1) the same object on the same frame: the one whose yes/no reserved it first keeps it, the other is refused and takes
  // the other object
  let d = await atThePlace(t, states, P, 0, 0, '(1)');
  try {
    const from = marks(d);
    await both(d, KEY.A, 4);
    const open = await awaitConfirm(d, [[d.A, 0], [d.B, 0]]);
    t.check(`(1) both open the yes/no of the ${P.names[0]}`, open >= 0, `${open} frames; A ${await confirming(d.A)} ${await st(d.A)}; B ${await confirming(d.B)} ${await st(d.B)}`);
    await d.step(30);
    await both(d, KEY.A, 40); // YES in both on the same frame
    const ca = await confirming(d.A), cb = await confirming(d.B), ra = await refusal(d.A), rb = await refusal(d.B);
    const aWon = ca === 'nil', loser = aWon ? d.B : d.A;
    t.check(`(1) same object on the same frame: one keeps the ${P.names[0]}, the other's YES is refused (its yes/no stays open)`,
      (ca === 'nil') !== (cb === 'nil') && (aWon ? cb === '0' && rb === 2 : ca === '0' && ra === 2),
      `A yes/no ${ca} refuse ${ra}; B yes/no ${cb} refuse ${rb}; the reservation: ${aWon ? 'host' : 'guest'}`);
    await sayNo(d, loser);
    await face(d, loser, (aWon ? P.b : P.a)[1]);
    await loser.press(KEY.A, 4, 4);
    const n = await awaitConfirm(d, [[loser, 1]]);
    t.check(`(1) the loser opens the ${P.names[1]}'s yes/no`, n >= 0, `${n} frames; ${await confirming(loser)} ${await st(loser)}`);
    await d.step(30);
    await loser.press(KEY.A, 4, 10);
    await outcome(t, d, P, what, from, aWon ? [0, 1] : [1, 0], '(1)');
  } finally { await d.close(); }

  // ---- (2) both at once on the two objects: both confirmed on the same frame, both granted
  d = await atThePlace(t, states, P, 0, 1, '(2)');
  try {
    const from = marks(d);
    await both(d, KEY.A, 4);
    const open = await awaitConfirm(d, [[d.A, 0], [d.B, 1]]);
    t.check('(2) both open the yes/no of their object', open >= 0, `${open} frames; A ${await confirming(d.A)}; B ${await confirming(d.B)}`);
    await d.step(30);
    await both(d, KEY.A, 40);
    const ca = await confirming(d.A), cb = await confirming(d.B);
    t.check('(2) both at once on two objects: both YES go through', ca === 'nil' && cb === 'nil', `A yes/no ${ca}; B yes/no ${cb}`);
    await outcome(t, d, P, what, from, [0, 1], '(2)');
  } finally { await d.close(); }
  await lateRun(t, states, P, what);
  await awayRun(t, states, P, what);
}

export default async function (t, states) {
  const P = PLACE.dojo;
  if (!P) { t.note('not on this game: no PLACE.dojo (Emerald has no Fighting Dojo pick)'); return; }
  t.note('invented setup: two new games with a level 100 lead and a Repel, the dojo\'s var 1, warped next to the balls');
  const species = async (e) => { const s = []; for (let i = 0; i < 6; i++) s.push((await partyMon(e, i)).species); return s; };
  await pickRuns(t, states, P, {
    got: async (e, i) => (await species(e)).includes(P.species[i]),
    show: async (e) => `party ${(await species(e)).join(',')}`,
  });
}
