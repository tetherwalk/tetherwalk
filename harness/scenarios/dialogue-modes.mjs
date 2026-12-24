// SPDX-License-Identifier: GPL-3.0-or-later

// dialogue-modes: skipping text fast keeps both games together, and the "wait for both" mode.
//   (1) "Either player skips" (the default). A mashes A (2 frames on, 2 off) through the Cutter's shared scene (Rustboro City,
//       12 boxes and an item fanfare) and B presses nothing: B's game keeps up in real time and both end the scene together,
//       HM01 once in each bag. Without the fix B falls behind box after box (its text prints at normal speed), the partner's
//       advances expire after 600 frames and B's game stops at a box after A's has ended: a hang.
//   (2) The same with A holding A (the game's text speed-up) and letting go only to press each box.
//   (3) "Wait for both" (the host, A, sets `dialogue` = "both"). In the Cutter's scene A presses each box at once and B 90 frames
//       later: A's box stays (A's game is "waiting", the portal's "..."), and both advance together when B presses.
//   (4) A yes/no in "either" mode (screen-sync-shared-scene's scene): menus wait for both answers whatever the dialogue mode. B answers NO and both
//       menus stay; A answers NO too and both games take NO.
//   (5) A yes/no in "both" mode with `answer_conflict` = "host": the guest (B) answers NO first and both menus stay; the host (A)
//       answers YES and both games take the host's answer, B is told. At its first box B keeps A waiting for over 10 seconds: each
//       player is told once, B that A waits for them and A whom the game waits for.
//   (6) `answer_conflict` = "agree" (the default): A answers YES and B answers NO. Neither applies, both are told "You must both
//       answer the same", both menus stay open with their question. They differ a second time (same notice again), then both
//       answer NO and both games take NO.
//   (7) "host" in the "either" dialogue mode: A answers YES, B answers NO, both games take the host's YES and B is told.
//   (8) A script only A's game runs (an NPC's yes/no, not a shared scene) while B stands next to A: A's answer goes straight to the
//       game, nobody waits for B.
//   (9) "Wait for both" and a script only A's game runs (an NPC chat or a sign, not a shared scene): A's boxes, button wait and
//       yes/no advance on A's own press, nobody waits for B. (Before the fix A hung at the first box.)
// Invented setup (it does not exist in the game): (4) to (9) use screen-sync-shared-scene's scene written into free RAM.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, bagCount } from '../lib/game.mjs';
import { bothAt, SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { writeScene, startScene, where } from './screen-sync-shared-scene.mjs';
import { sym, REC } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'dialogue modes: fast skipping keeps both games together; "wait for both" waits for both presses, menus wait for both answers, different ones are asked again (agree) or the host\'s counts (host)';
export const unlocked = true;

const G = SCENE_GIFT, HM01 = G?.item; // the story NPC's gift (shared-hm-tm-key-items's: the Cutter; a game's fisherman)
export const skip = () => (G ? undefined : 'this game has no story NPC gift (harness/lib/addr.mjs PLACE.gifts)');
const SMENU = sym('sMenu#3'); // sMenu: +2 is the cursor
const STATUS = A.sGlobalScriptContextStatus;
const idle = async (e) => (await e.r8(STATUS)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const waiting = async (e) => (await e.lua('return tostring(coop.client.screen.waiting)')) === 'true';
const tap = async (d, e, k, hold = 4, after = 0) => { await e.keys(KEY[k]); await d.step(hold); await e.keys(0); await d.step(after); };
// The frames released after A's taps on the Cutter's pages: rr41 prints a page at once, so the button wait is reached while the
// page's A is still held and a press right after it would read as held, not new (two frames released first, as lib/screen.lua's
// GAP); a game needs 30 there, which every game waits and which covers rr41's two
const REL = Math.max(30, REC.id === 'rr41' ? 2 : 0);
const deliveries = (e, from) => e.logs.slice(from).filter((l) => /delivery/.test(l));

// A talks to the Cutter (B in the same house); `drive` runs A's keys until A's scene ends. Returns the frames at which A's
// and B's games ended the scene, and HM01 in each bag.
async function cutter(t, states, label, drive, setup) {
  const d = await bothAt(states, G.group, G.map, G.a, G.b); // the giver stands in front of A
  try {
    if (setup) await setup(d);
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await tap(d, d.A, G.face, 4, 16);
    await tap(d, d.A, 'A', 4, 0);
    // the scene running in both (B's game first walks B to A's tile, then both start: drive only from there)
    const started = await d.until(async () => (await d.A.r8(STATUS)) !== 2 && (await d.B.r8(STATUS)) !== 2
      && d.B.hasLog(/story lock-step: 0x[0-9A-F]+ starts in both games/, fromB), { max: 300 });
    const f0 = d.A.frame;
    const r = await drive(d);
    let aEnd = r.aEnd >= 0 ? d.A.frame - f0 : -1, bEnd = -1;
    if (aEnd >= 0) {
      const f = await d.until(() => idle(d.B), { max: 1200 });
      bEnd = f < 0 ? -1 : f;
    }
    await d.step(120); // in case a delivery would come
    const n = [await bagCount(d.A, HM01), await bagCount(d.B, HM01)];
    t.check(`${label}: B's game runs the scene and ends it together with A's`, started >= 0 && aEnd >= 0 && bEnd >= 0 && bEnd <= 90,
      `B started after ${started} frames; A ended after ${aEnd} frames${r.info ? ` (${r.info})` : ''}; B ended ${bEnd < 0 ? 'NEVER (still at ' + ((await key(d.B)) || 'no box') + ')' : `${bEnd} frames after A`}`);
    t.check(`${label}: HM01 once in each bag, no delivery`, n[0] === 1 && n[1] === 1 && deliveries(d.A, fromA).length === 0 && deliveries(d.B, fromB).length === 0,
      `A ${n[0]} B ${n[1]}; ${[...deliveries(d.A, fromA), ...deliveries(d.B, fromB)].join(' / ') || 'no delivery'}`);
    return d;
  } catch (x) { await d.close(); throw x; }
}

// (1) mash: A on 2 frames, off 2, until A's scene ends (checked before each press: one more would talk to the Cutter again)
async function mash(d) {
  for (let f = 0; f < 4000; f += 4) {
    if (f > 60 && (await idle(d.A))) return { aEnd: f };
    await d.A.keys(KEY.A); await d.step(2); await d.A.keys(0); await d.step(2);
  }
  return { aEnd: -1 };
}
// (2) hold: A held while the text prints, let go for 2 frames and pressed again at each box
async function hold(d) {
  let boxes = 0;
  await d.A.keys(KEY.A);
  for (let f = 0; f < 4000; f += 2) {
    if (f > 60 && (await idle(d.A))) { await d.A.keys(0); return { aEnd: f, info: `${boxes} boxes` }; }
    if ((await key(d.A)) !== '') { await d.A.keys(0); await d.step(2); await d.A.keys(KEY.A); boxes++; f += 2; }
    await d.step(2);
  }
  await d.A.keys(0);
  return { aEnd: -1 };
}

// (3) both: A presses each box 10 frames after it is ready, B 90 frames after its own is. Counts the boxes where A's game waited
// for B ("waiting" on, the same box) and where both left the box within 20 frames of B's press.
async function slowB(d) {
  let boxes = 0, held = 0, together = 0, info = '';
  for (let i = 0; i < 40; i++) {
    const w = await d.until(async () => (await key(d.A)) !== '' || (await idle(d.A)), { max: 900 });
    if (await idle(d.A)) return { aEnd: 0, boxes, held, together, info: `${boxes} boxes${info ? `; ${info}` : ''}` };
    if (w < 0) return { aEnd: -1, info: 'A never reached a box' };
    const k = await key(d.A);
    await d.step(10);
    await tap(d, d.A, 'A', 4, 0);
    const b = await d.until(async () => (await key(d.B)) === k, { max: 900 });
    await d.step(90);
    const stayed = (await key(d.A)) === k && (await waiting(d.A)) && d.A.hasLog(/"waiting":true/);
    await tap(d, d.B, 'A', 4, 0);
    const left = await d.until(async () => (await key(d.A)) !== k && (await key(d.B)) !== k, { max: 60 + NET_SLACK });
    boxes++;
    if (b >= 0 && stayed) held++;
    if (left >= 0 && left <= 20 + NET_SLACK) together++; // B's press has to reach A first: the network's worst hold is added
    else info = `box ${boxes}: left after ${left} frames (A ${await key(d.A) || '-'} | B ${await key(d.B) || '-'})`;
  }
  return { aEnd: -1, info };
}

async function ramScene(states, both, conflict) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    if (both) await d.A.lua('coop.client:set_rule("dialogue", "both")');
    if (conflict) await d.A.lua(`coop.client:set_rule("answer_conflict", "${conflict}")`);
    await d.step(60);
    await writeScene(d.A); await writeScene(d.B);
    await Promise.all([startScene(d.A), startScene(d.B)]);
    return d;
  } catch (x) { await d.close(); throw x; }
}
// screen-sync-shared-scene's scene up to the yes/no (the boxes before it: one press in "either" mode, both in "both")
async function toYesNo(d, both) {
  let r = await bothAtWait(d, 'page');
  await tap(d, d.A, 'A', 4, both ? 30 : 0); if (both) await tap(d, d.B, 'A', 4, 0);
  if (r >= 0) r = await bothAtWait(d, 'button');
  await tap(d, d.A, 'A', 4, both ? 30 : 0); if (both) await tap(d, d.B, 'A', 4, 0);
  if (r >= 0) r = await bothAtWait(d, 'yesno');
  await d.step(10);
  return r;
}
const bothAtWait = (d, w) => d.until(async () => (await where(d.A)) === w && (await where(d.B)) === w, { max: 600 });

export default async function (t, states) {
  // ---- (1) and (2): "either player skips", fast
  let d = await cutter(t, states, '(1) A mashes A', mash);
  await d.close();
  d = await cutter(t, states, '(2) A holds A', hold);
  await d.close();

  // ---- (3) "wait for both"
  let r3;
  d = await cutter(t, states, '(3) wait for both, B slow', async (x) => { r3 = await slowB(x); return r3; }, async (x) => {
    await x.A.lua('coop.client:set_rule("dialogue", "both")');
    await x.step(60);
  });
  try {
    t.check('(3) the guest takes the host\'s mode', (await d.B.lua('return coop.client.screen.mode')) === 'both', await d.B.lua('return coop.client.screen.mode'));
    t.check('(3) at every box A\'s game waited for B (same box, "waiting", the status line says so) and both advanced together on B\'s press',
      r3.boxes >= (G.boxes ?? 8) && r3.held === r3.boxes && r3.together === r3.boxes, `${r3.boxes} boxes, A waited at ${r3.held}, together ${r3.together}${r3.info ? `; ${r3.info}` : ''}`);
  } finally { await d.close(); }

  // ---- (4) a yes/no in "either" mode: menus wait for both. B answers NO, then A answers NO and both games take NO
  d = await ramScene(states, false);
  try {
    let ok = (await toYesNo(d, false)) >= 0;
    await tap(d, d.B, 'DOWN', 4, 10); await tap(d, d.B, 'A', 4, 60);
    const stay = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno' && (await waiting(d.B));
    await tap(d, d.A, 'DOWN', 4, 10); await tap(d, d.A, 'A', 4, 0);
    const f = await d.until(async () => (await where(d.A)) !== 'yesno' && (await where(d.B)) !== 'yesno', { max: 120 });
    const res = [await d.A.r16(A.gSpecialVar_Result), await d.B.r16(A.gSpecialVar_Result)];
    ok = ok && (await bothAtWait(d, 'button')) >= 0;
    await tap(d, d.B, 'A', 4, 0);
    const end = await bothAtWait(d, 'end');
    t.check('(4) "either": a menu waits for both (B answered NO, both stayed); A answers NO too and both games take NO; the scene ends in both',
      ok && stay && f >= 0 && res[0] === 0 && res[1] === 0 && end >= 0, `menus stayed ${stay}; left after ${f} frames; result A ${res[0]} B ${res[1]}; end ${end}`);
  } finally { await d.close(); }

  // ---- (5) a yes/no in "both" mode with answer_conflict "host": the host's answer counts
  d = await ramScene(states, true, 'host');
  try {
    let ok = (await bothAtWait(d, 'page')) >= 0;
    const from = [d.A.logs.length, d.B.logs.length];
    await tap(d, d.A, 'A', 4, 30);
    const early = d.A.hasLog(msgRe('story.wait_partner'), from[0]) || d.B.hasLog(msgRe('note.waits_for_you'), from[1]);
    await d.step(640 + NET_SLACK);
    const told = [d.A.hasLog(msgRe('story.wait_partner'), from[0]), d.B.hasLog(msgRe('note.waits_for_you'), from[1])];
    t.check('(5) "both": a box one player leaves waiting for ten seconds is told to both (B: "is waiting for you", A: "Waiting for"), not sooner',
      ok && !early && told[0] && told[1], `sooner ${!!early}; A told ${!!told[0]}, B told ${!!told[1]}`);
    const pageHeld = (await where(d.A)) === 'page' && (await where(d.B)) === 'page';
    await tap(d, d.B, 'A', 4, 0);
    ok = ok && (await bothAtWait(d, 'button')) >= 0;
    await tap(d, d.B, 'A', 4, 30); await tap(d, d.A, 'A', 4, 0);
    ok = ok && (await bothAtWait(d, 'yesno')) >= 0;
    await d.step(10);
    const fromB = d.B.logs.length;
    await tap(d, d.B, 'DOWN', 4, 10); await tap(d, d.B, 'A', 4, 60); // the guest answers NO
    const menusStay = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno' && (await waiting(d.B));
    await tap(d, d.A, 'A', 4, 0); // the host answers YES
    const f = await d.until(async () => (await where(d.A)) !== 'yesno' && (await where(d.B)) !== 'yesno', { max: 60 });
    const res = [await d.A.r16(A.gSpecialVar_Result), await d.B.r16(A.gSpecialVar_Result)];
    ok = ok && (await bothAtWait(d, 'button')) >= 0;
    await tap(d, d.A, 'A', 4, 0); await tap(d, d.B, 'A', 4, 0);
    const end = await bothAtWait(d, 'end');
    t.check('(5) "both": a box waits for both presses (A pressed first, both stayed on the page until B pressed)', ok && pageHeld, `page held ${pageHeld}`);
    t.check('(5) "both": the guest answers NO first and both menus stay; the host answers YES and both games take YES; B is told',
      menusStay && f >= 0 && res[0] === 1 && res[1] === 1 && d.B.hasLog(msgRe('note.answer_host_wins'), fromB) && end >= 0,
      `menus stayed ${menusStay}; both left after ${f} frames; result A ${res[0]} B ${res[1]}; end ${end}`);
  } finally { await d.close(); }

  // ---- (6) "agree": different answers are asked again, until both match
  d = await ramScene(states, false);
  try {
    let ok = (await toYesNo(d, false)) >= 0;
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await tap(d, d.B, 'DOWN', 4, 10); await tap(d, d.B, 'A', 4, 0); // B: NO
    await tap(d, d.A, 'A', 4, 60); // A: YES
    const told1 = d.A.hasLog(msgRe('note.answer_differ'), fromA) && d.B.hasLog(msgRe('note.answer_differ'), fromB);
    const open1 = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno' && !(await waiting(d.A)) && !(await waiting(d.B));
    const cur1 = [await d.A.r8(SMENU + 2), await d.B.r8(SMENU + 2)]; // each cursor stays where its player left it: YES, NO
    const fromA2 = d.A.logs.length;
    await tap(d, d.B, 'A', 4, 0); // B: NO again
    await tap(d, d.A, 'A', 4, 60); // A: YES again
    const told2 = d.A.hasLog(msgRe('note.answer_differ'), fromA2);
    const open2 = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno';
    await tap(d, d.A, 'DOWN', 4, 10); await tap(d, d.A, 'A', 4, 0); // A: NO
    await tap(d, d.B, 'A', 4, 0); // B: NO
    const f = await d.until(async () => (await where(d.A)) !== 'yesno' && (await where(d.B)) !== 'yesno', { max: 120 });
    const res = [await d.A.r16(A.gSpecialVar_Result), await d.B.r16(A.gSpecialVar_Result)];
    ok = ok && (await bothAtWait(d, 'button')) >= 0;
    await tap(d, d.A, 'A', 4, 0);
    const end = await bothAtWait(d, 'end');
    t.check('(6) "agree": YES against NO applies in neither game, both are told and both menus stay open with the cursors where they were',
      ok && told1 && open1 && cur1[0] === 0 && cur1[1] === 1, `told ${told1}; open ${open1}; cursors A ${cur1[0]} B ${cur1[1]}`);
    t.check('(6) "agree": they differ a second time and are asked again; then both answer NO and both games take NO; the scene ends in both',
      told2 && open2 && f >= 0 && res[0] === 0 && res[1] === 0 && end >= 0, `told again ${told2}; open ${open2}; left after ${f} frames; result A ${res[0]} B ${res[1]}; end ${end}`);
  } finally { await d.close(); }

  // ---- (7) "host" in the "either" dialogue mode: the host's answer counts
  d = await ramScene(states, false, 'host');
  try {
    let ok = (await toYesNo(d, false)) >= 0;
    const fromB = d.B.logs.length;
    await tap(d, d.B, 'DOWN', 4, 10); await tap(d, d.B, 'A', 4, 60); // B: NO, A has not answered
    const stay = (await where(d.A)) === 'yesno' && (await where(d.B)) === 'yesno';
    await tap(d, d.A, 'A', 4, 0); // A: YES
    const f = await d.until(async () => (await where(d.A)) !== 'yesno' && (await where(d.B)) !== 'yesno', { max: 60 });
    const res = [await d.A.r16(A.gSpecialVar_Result), await d.B.r16(A.gSpecialVar_Result)];
    ok = ok && (await bothAtWait(d, 'button')) >= 0;
    await tap(d, d.A, 'A', 4, 0);
    const end = await bothAtWait(d, 'end');
    t.check('(7) "host": B answers NO and the menus stay; A answers YES and both games take YES; B is told; the scene ends in both',
      ok && stay && f >= 0 && res[0] === 1 && res[1] === 1 && d.B.hasLog(msgRe('note.answer_host_wins'), fromB) && end >= 0,
      `menus stayed ${stay}; left after ${f} frames; result A ${res[0]} B ${res[1]}; end ${end}`);
  } finally { await d.close(); }

  // ---- (8) a menu outside a shared scene: only A's game runs the script, A's answer is not held for B
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await writeScene(d.A);
    await startScene(d.A, false);
    let ok = (await d.until(async () => (await where(d.A)) === 'page', { max: 600 })) >= 0;
    await tap(d, d.A, 'A', 4, REL);
    ok = ok && (await d.until(async () => (await where(d.A)) === 'button', { max: 300 })) >= 0;
    await tap(d, d.A, 'A', 4, REL);
    ok = ok && (await d.until(async () => (await where(d.A)) === 'yesno', { max: 300 })) >= 0;
    await d.step(10);
    await tap(d, d.A, 'DOWN', 4, 10); await tap(d, d.A, 'A', 4, 30);
    const f = await d.until(async () => (await where(d.A)) !== 'yesno', { max: 60 });
    t.check('(8) not a shared scene: A answers NO and the game takes it at once, B (not in the script) is not waited for',
      ok && f >= 0 && (await d.A.r16(A.gSpecialVar_Result)) === 0 && !(await waiting(d.A)), `ok ${ok}; left after ${f} frames`);
  } finally { await d.close(); }

  // ---- (9) "both" mode, a script only A runs: A's own press is enough everywhere
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    await writeScene(d.A);
    await startScene(d.A, false);
    const at = (w) => d.until(async () => (await where(d.A)) === w, { max: 120 });
    const steps = [];
    steps.push(await at('page'));
    await tap(d, d.A, 'A', 4, REL); steps.push(await at('button'));
    await tap(d, d.A, 'A', 4, REL); steps.push(await at('yesno'));
    await d.step(10);
    await tap(d, d.A, 'DOWN', 4, 10); await tap(d, d.A, 'A', 4, 30);
    steps.push(await d.until(async () => (await where(d.A)) === 'button', { max: 120 }));
    await tap(d, d.A, 'A', 4, 30); steps.push(await at('end'));
    t.check('(9) "both": in a script only A runs, a single press advances the box, the button wait and the yes/no; nobody waits for B',
      steps.every((x) => x >= 0) && !(await waiting(d.A)), `frames to each step ${steps.join(', ')} (-1: stuck at ${await where(d.A)})`);
  } finally { await d.close(); }
}

