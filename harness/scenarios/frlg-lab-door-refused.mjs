// SPDX-License-Identifier: GPL-3.0-or-later

// Oak's lab in FireRed/LeafGreen (and Radical Red): one player is at the balls and the other one walks to the door instead of choosing.
// Oak's trigger row stops them, the partner cannot come, and the player goes back one tile, as in the original: never left on
// the trigger, never out of the lab without a starter, nobody stuck. Then both choose.
//   (1) the host has chosen and is parked at the ball: the guest walks to the door by each of the three tiles of the row (refused at once)
//   (2) the guest is on the row before the host has parked: the answer comes late, when the host's script parks
//   (3) the guest is at a ball first (told to wait for the host, never parked) and the host walks to the door
import { KEY } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { atTheLab, toBall, openBall, yesno, confirming, free, stepTo, st, outcome, hostGives, LAB } from './frlg-starters-pick.mjs';

export const title = 'Oak\'s lab: the one who walks to the door while the partner is at the ball goes back one tile, and both choose';
const ROW = 8; // the trigger row
const parked = async (e) => (await e.lua('return tostring(coop.client:_field_parked())')) === 'true';
const asking = async (e) => (await e.lua('return tostring(coop.client.ls_out ~= nil)')) === 'true';

// `e` confirms the ball it has open, no nickname, until its script parks
async function park(d, e) {
  let n = 0;
  for (; n < 200 && !(await parked(e)); n++) {
    const k = (await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A;
    await e.keys(k); await d.step(4); await e.keys(0); await d.step(14);
  }
  return n;
}
// free for ten frames running (a script's start or end leaves the controls open for a frame)
async function calm(d, e) {
  for (let i = 0; i < 10; i++) { if (!(await free(e))) return false; await d.step(1); }
  return true;
}
// `w` walks down column x holding DOWN until something takes the controls on the row; the lowest row it saw
async function toDoor(d, w, x) {
  for (let i = 0; i < 20 && !(await calm(d, w)); i++) await d.step(10);
  await stepTo(w, x, ROW - 2);
  let low = 0, stopped = false;
  for (let i = 0; i < 300 && !stopped; i++) {
    await w.keys(KEY.DOWN); await d.step(1);
    const p = await pos(w);
    low = Math.max(low, p.y);
    stopped = p.y >= ROW && !(await free(w));
  }
  return { low, stopped };
}
// DOWN stays held, as a player who wants to leave would, until the player is off the row; then the controls come back with nothing pressed
async function settle(d, w, low, max = 1800) {
  let used = 0, p = await pos(w);
  for (; used < max && p.y >= ROW; used++) { await w.keys(KEY.DOWN); await d.step(1); p = await pos(w); low = Math.max(low, p.y); }
  await w.keys(0);
  for (; used < max && !(await calm(d, w)); used += 5) { await d.step(5); low = Math.max(low, (await pos(w)).y); }
  p = await pos(w);
  return { used, low, p, ok: used < max && (await free(w)) && low <= ROW && p.y < ROW && p.map === LAB.map && p.group === LAB.group };
}

export default async function (t, states) {
  if (!LAB) { t.note('not on this game: no PLACE.lab (Emerald has no lab door to wait at)'); return; }
  // ---- (1) refused at once, by each tile of the row
  let d = await atTheLab(t, states);
  try {
    const [p, w] = [d.A, d.B], from = [d.A.logs.length, d.B.logs.length];
    await toBall(d, p, 0); await openBall(d, p, 0); await p.press(KEY.A, 4, 10);
    const n = await park(d, p);
    t.check('(1) the host has chosen and waits at the ball, the guest is free', (await parked(p)) && (await free(w)), `${n} presses; ${await st(p)}`);
    for (const x of [6, 5, 7, 6]) {
      const go = await toDoor(d, w, x), r = await settle(d, w, go.low);
      t.check(`(1) the guest walks to the door by (${x},${ROW}): back at (${x},${ROW - 1}) and free, nothing pressed; the host still waits`,
        go.stopped && r.ok && r.p.x === x && r.p.y === ROW - 1 && (await parked(p)), `${r.used} frames; ${posStr(r.p)}; lowest row ${r.low}; ${await st(w)}`);
    }
    let low = 0, asks = 0, was = false;
    for (let i = 0; i < 900; i++) { // DOWN never let go: asked and sent back again and again, never past the row
      await w.keys(KEY.DOWN); await d.step(1);
      low = Math.max(low, (await pos(w)).y);
      const is = await asking(w); if (is && !was) asks++; was = is;
    }
    const e = await settle(d, w, low);
    t.check('(1) the guest holds DOWN for 15 seconds: never past the row, free above it after', e.ok && asks >= 2, `${asks} requests; lowest row ${e.low}; ${posStr(e.p)}`);
    await toBall(d, w, 1); await openBall(d, w, 1); await w.press(KEY.A, 4, 10);
    await outcome(t, d, from, [0, 1], '(1)');
  } finally { await d.close(); }

  // ---- (2) the answer comes late
  d = await atTheLab(t, states);
  try {
    const [p, w] = [d.A, d.B], from = [d.A.logs.length, d.B.logs.length];
    await toBall(d, p, 0); await openBall(d, p, 0); // the host's yes/no stays open
    const go = await toDoor(d, w, 6);
    await d.step(300);
    t.check('(2) the host is choosing: the guest on the trigger waits', go.stopped && (await asking(w)) && !(await free(w)) && (await pos(w)).y === ROW,
      `${posStr(await pos(w))} ${await st(w)}`);
    await p.press(KEY.A, 4, 10);
    await park(d, p);
    const r = await settle(d, w, go.low);
    t.check(`(2) the host parks: the guest is back at (6,${ROW - 1}) and free, nothing pressed`, r.ok && r.p.y === ROW - 1 && (await parked(p)),
      `${r.used} frames; ${posStr(r.p)}; lowest row ${r.low}; ${await st(w)}`);
    await toBall(d, w, 1); await openBall(d, w, 1); await w.press(KEY.A, 4, 10);
    await outcome(t, d, from, [0, 1], '(2)');
  } finally { await d.close(); }

  // ---- (3) the other way round: the guest cannot choose first, so it is never parked, and Oak calls the host back in both games
  d = await atTheLab(t, states);
  try {
    const [w, p] = [d.A, d.B], from = [d.A.logs.length, d.B.logs.length];
    await toBall(d, p, 0);
    await p.press(KEY.A, 4, 4); await d.step(120);
    for (let u = 0; u < 1800 && !(await free(p)); u += 24) { await p.press(KEY.A, 4, 0); await d.step(20); }
    t.check('(3) the guest at a ball before the host has chosen is told to wait and is free again', (await free(p)) && !(await parked(p)), await st(p));
    for (let k = 1; k <= 2; k++) {
      const go = await toDoor(d, w, k === 1 ? 6 : 5); // the scene leaves the guest at (6,7)
      let used = 0;
      for (; used < 1800 && !((await calm(d, w)) && (await calm(d, p))); used += 24) { await d.A.keys(KEY.A); await d.B.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(20); }
      const q = await pos(w);
      t.check(`(3) the host walks to the door, time ${k}: Oak calls back, both free, the host above the row`, go.stopped && used < 1800 && go.low <= ROW && q.y < ROW,
        `${used} frames; ${posStr(q)}; guest ${posStr(await pos(p))}`);
    }
    await toBall(d, w, 1); await openBall(d, w, 1); await w.press(KEY.A, 4, 10); await d.step(60); await hostGives(d);
    await toBall(d, p, 0); await openBall(d, p, 0); await p.press(KEY.A, 4, 10);
    await outcome(t, d, from, [1, 0], '(3)');
  } finally { await d.close(); }
}
