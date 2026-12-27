// SPDX-License-Identifier: GPL-3.0-or-later

// trio-seat-quits-pick: a room of three, one of them leaves for good (LEAVE) with a choice of its own, and someone else takes the
// seat. What the one who left was looking at, or had taken, was still held by the seat: the newcomer inherited it and the two who
// stayed were refused it. FireRed / LeafGreen, the Fighting Dojo (a pick of two things):
// (1) B's yes/no on Hitmonlee is open when it leaves;
// (2) B had said YES to Hitmonlee when it left.
// In both, a new B joins; A takes Hitmonlee (what the seat that left held), the new B and C Hitmonchan, and the three get control
// back.
// (3) the same as (1) in a room of two;
// (4) Oak's balls: A has Charmander and B leaves with Bulbasaur's yes/no open; with a new B in the seat the ball is nobody's.
// Invented memory setup: trio-field-pick's and frlg-dojo-pick's.
import { flag, setVar, varGet, setFlag, partyMon, givePokemon, warpVia } from '../lib/game.mjs';
import { A, PLACE, K } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { start, card, claims } from './trio-scenes-starter.mjs';
import { setup, picks } from './trio-field-pick.mjs';
import { unset, face, atThePlace } from './frlg-dojo-pick.mjs';
import { confirming, refusal, yesno } from './frlg-starters-pick.mjs';
import { synced } from './joint-save.mjs';

export const title = 'what a player who left for good was looking at, or had taken, is free for those who play on';

export function skip() {
  if (!PLACE.dojo) return 'the Fighting Dojo (FireRed)';
  return undefined;
}

const free = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;

// `e`'s yes/no on object i opens (the object in front of it)
async function open(d, e, i) {
  for (let k = 0; k < 4; k++) { // the first press can go to a notice on the screen
    await e.press(KEY.A, 4, 4);
    if ((await d.until(async () => (await confirming(e)) === String(i), { max: 300 })) >= 0) return true;
  }
  return false;
}
// YES; true when the yes/no goes away (granted)
async function yes(d, e) {
  await d.step(30);
  for (let k = 0; k < 4 && (await confirming(e)) !== 'nil'; k++) await e.press(KEY.A, 4, 40);
  return (await confirming(e)) === 'nil';
}
// A to every box (B on a nickname's yes/no) until each of `who` is free with done(e)
async function play(d, who, done, max = 200) {
  for (let n = 0; n < max; n++) {
    const ok = await Promise.all(who.map(async (e) => (await free(e)) && (await done(e))));
    if (ok.every(Boolean)) return n;
    for (const [i, e] of who.entries()) await e.keys(ok[i] ? 0 : (await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A);
    await d.step(4);
    for (const e of who) await e.keys(0);
    await d.step(14);
  }
  return -1;
}
// Someone else takes B's seat: a new game in B's emulator, the same setup as the first B's, next to object i
async function newcomer(d, st, P, i) {
  const { B: b } = d;
  const code = await d.A.lua('return coop.client.room');
  await b.load(st);
  await d.step(30);
  await b.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(b)})`);
  if ((await d.until(() => synced(d), { max: 1200 })) < 0) throw new Error('the newcomer is not together with the others');
  await givePokemon(b, { level: 100, exp: 1059860, hp: 999, stat: 999 });
  await setVar(b, K.VAR_REPEL_STEP_COUNT - 0x4000, 250);
  await setVar(b, P.scene, 1);
  await setFlag(b, P.beaten);
  for (const f of [P.done, ...P.hide, ...(P.own ?? [])]) await unset(b, f);
  await warpVia(b, P.group, P.map, P.b[i][0], P.b[i][1], { adv: (n) => d.step(n) });
  await d.step(60);
  await face(d, b, P.b[i]);
}

async function dojo(t, states, confirmed, label) {
  const { dojo: [P, what] } = picks();
  const d = await start(states.littleroot);
  try {
    await setup(t, d, P, [P.a[0], P.b[0], P.a[1]]);
    const { A: a, B: b, C: c } = d;
    let ok = await open(d, b, 0);
    if (confirmed) ok = ok && (await yes(d, b));
    t.check(`${label} B ${confirmed ? 'takes' : 'looks at'} the ${P.names[0]}`, ok, `${await confirming(b)}`);
    await d.step(120);
    await b.lua('coop.leave(); return "ok"');
    await d.step(240);
    await newcomer(d, states.littleroot, P, 0);
    await d.step(300);
    const got = (await open(d, a, 0)) && (await yes(d, a));
    t.check(`${label} B left and a new one stands by: A takes the ${P.names[0]}`, got, `yes/no ${await confirming(a)} refuse ${await refusal(a)}`);
    if (!got) return;
    await face(d, b, P.b[1]); // the newcomer takes the other one (it may have been turned by the joint save it took back)
    const second = (await open(d, b, 1)) && (await yes(d, b));
    const third = (await open(d, c, 1)) && (await yes(d, c)); // there is no third object: the third takes either
    const used = await play(d, d.all, async (e) => (await flag(e, P.done)) === 1);
    await d.step(600);
    const has = await Promise.all(d.all.map(async (e) => [await what.got(e, 0), await what.got(e, 1)].map(Number).join('')));
    t.check(`${label} the new B takes the ${P.names[1]} and C too; all three get control back, each with what it took`,
      second && third && used >= 0 && has.join() === '10,01,01', `B ${second}, C ${third}, ${used} presses, ${has}; ${a.logs.filter((l) => /field pick/.test(l)).slice(-2).join(' | ')}`);
  } finally { await d.close(); }
}

// Oak's balls, the starter itself: A has Charmander, B's yes/no on Bulbasaur is open when it leaves, a new B joins. Bulbasaur is
// nobody's: the other two games must say so (their taken balls decide what the third may take and the rival's ball)
async function lab(t, states, label) {
  const { LAB, clearFlag, toBall, openBall } = await import('./frlg-starters-pick.mjs');
  const d = await start(states.littleroot);
  const taken = async (e) => Number(await e.lua('return coop.client.box:u8("STARTER_TAKEN")'));
  try {
    const { A: a, B: b, C: c } = d;
    await card(t, d, 1, 'setup');
    for (const e of d.all) { await setVar(e, LAB.scene, 1); await clearFlag(e, LAB.oak); }
    for (const e of [b, c, a]) await warpVia(e, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
    const scene = await play(d, d.all, async (e) => (await varGet(e, LAB.scene)) === 2);
    await toBall(d, a, 2); await toBall(d, b, 0, 'above');
    await openBall(d, a, 2);
    await a.press(KEY.A, 4, 10);
    for (let i = 0; i < 60 && (await b.lua('return tostring(coop.client.peers[0].sc and coop.client.peers[0].sc.p)')) === 'nil'; i++) { await a.keys((await yesno(a)) ? KEY.B : KEY.A); await d.step(4); await a.keys(0); await d.step(20); }
    await openBall(d, b, 0);
    await d.step(120);
    const before = await taken(c);
    t.check(`${label} A has Charmander, B looks at Bulbasaur: C's game counts both`, scene >= 0 && before === 5, `taken ${before}`);
    await b.lua('coop.leave(); return "ok"');
    await d.step(240);
    const code = await a.lua('return coop.client.room');
    await b.load(states.littleroot);
    await d.step(30);
    await b.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(b)})`);
    if ((await d.until(() => synced(d), { max: 1200 })) < 0) throw new Error('the newcomer is not together with the others');
    await d.step(300);
    const held = await Promise.all([a, c].map((e) => e.lua('return tostring(coop.client.claims[1])')));
    t.check(`${label} B left and a new one stands by: Bulbasaur is nobody's in A's and C's games, Charmander stays A's`,
      (await taken(c)) === 4 && (await taken(a)) === 0 && held.join() === 'nil,nil', `taken A ${await taken(a)} C ${await taken(c)}, seat 1 holds ${held}`);
  } finally { await d.close(); }
}

async function duo(t, states, label) {
  const { dojo: [P] } = picks();
  const d = await atThePlace(t, states, P, 0, 0, label);
  try {
    const { A: a, B: b } = d;
    t.check(`${label} B looks at the ${P.names[0]}`, await open(d, b, 0), `${await confirming(b)}`);
    await d.step(120);
    await b.lua('coop.leave(); return "ok"');
    await d.step(240);
    await newcomer(d, states.littleroot, P, 0);
    await d.step(300);
    // the host takes back the joint save the two had, which leaves it facing the other way: turn to the ball again
    await a.press(KEY.DOWN, 16, 16); await face(d, a, P.a[0]);
    const got = (await open(d, a, 0)) && (await yes(d, a));
    t.check(`${label} B left and a new one stands by: A takes the ${P.names[0]}`, got, `yes/no ${await confirming(a)} refuse ${await refusal(a)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const only = process.env.COOP_CASE;
  if (!only || only === '1') await dojo(t, states, false, '(1)');
  if (!only || only === '2') await dojo(t, states, true, '(2)');
  if (!only || only === '3') await duo(t, states, '(3)');
  if (!only || only === '4') await lab(t, states, '(4)');
}
