// SPDX-License-Identifier: GPL-3.0-or-later

// trio-battle-fast-forward: fast-forward in a trio's pair battle (A and B fight, C is the reserve in the world). It runs faster only
// while all three ask for it, at the slowest wish: (1) the reserve has not asked: x1; all three: x4, and it stays so while the
// reserve just stands; (2) the reserve or a fighter stops: x1; (3) the reserve goes silent: x1, and back
// (its connection dropping takes it out of the count until it is back, and then it counts again); (4) the reserve leaves: the two fighters go on fast and
// win; (5) a fighter drops: the battle is called off for the other one, back at x1.
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { start, openCard, pressAll, pairState, STRONG } from './trio-trainer-battle-fighters.mjs';
import { waitTurn } from './pair-battle-switches.mjs';

export const title = 'fast-forward in a trio battle: only when all three ask; one stops, goes silent, leaves or drops';
export const unlocked = true;

const CHUNK = 6, WON = 1;
const SPEED = `local v = coop.client:x_view(); if not v or not v.ff then return "1" end
  return tostring(math.min(coop.client.x.o.ff, v.fm or 8))`;
const speed = async (e) => Number(await e.lua(SPEED));
const choose = (e, n) => e.lua(`coop.extras({hp=true, ff=${n}}); return "ok"`);

// As the portal runs the games: each one runs the extra frames its own status line allows
async function run(d, es, n) {
  for (let left = n; left > 0; left -= CHUNK) {
    const k = Math.min(CHUNK, left);
    await d.step(k);
    for (const e of es) { const v = await speed(e); if (v > 1) await d.solo(e, k * (v - 1)); }
  }
}

async function battle(t, states) {
  const d = await start(states, STRONG);
  const { A: a, B: b, C: c } = d;
  const open = await openCard(d);
  t.check('A is challenged: the card is open in the three games', open >= 0, `${open} frames`);
  await pressAll(d, [a, b, c]);
  const began = await d.until(async () => (await pairState(a)) === 'battle' && (await pairState(b)) === 'battle', { max: 1500 });
  t.check('A and B fight, C is the reserve', began >= 0 && (await pairState(c)) === 'nil', `${began} frames`);
  await waitTurn(d);
  return d;
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  let d = await battle(t, states);
  try {
    const { A: a, B: b, C: c } = d;
    const speeds = async () => `x${await speed(a)} x${await speed(b)}`;
    const expect = async (name, want, frames = 90) => { await d.step(frames); const got = await speeds(); t.check(name, got === want, got); };
    await choose(a, 4);
    await choose(b, 4);
    await expect('(1) both fighters ask, the reserve has not: x1', 'x1 x1');
    await choose(c, 8);
    await expect('(1) all three ask (the reserve x8): the fighters run x4', 'x4 x4');
    const seen = new Set();
    for (let i = 0; i < 20; i++) { await d.step(45); seen.add(await speeds()); }
    t.check('(1) and stay so for 900 frames with the reserve just standing there', seen.size === 1 && seen.has('x4 x4'), [...seen].join(' / '));
    t.note(`the reserve's own game: x${await speed(c)}`);
    await choose(c, 2);
    await expect('(2) the reserve asks for x2: all run x2', 'x2 x2');
    await choose(c, 1);
    await expect('(2) the reserve stops: x1', 'x1 x1');
    await choose(c, 4);
    await choose(b, 1);
    await expect('(2) a fighter stops: x1 in both', 'x1 x1');
    await choose(b, 4);
    await expect('(2) and back', 'x4 x4');

    d.net.trap(c, 'up', /./);
    d.net.trap(c, 'down', /./);
    await expect('(3) nothing from the reserve: x1 within 200 frames', 'x1 x1', 200);
    d.net.heal(c);
    await expect('(3) it is back: x4 again', 'x4 x4', 150);

    const seats = async () => Number(await a.lua('return tostring(#require("lib.peers").present(coop.client.peers, coop.client.seat, true))'));
    await c.lua('coop.client._may_reconnect = function() return false end; return "ok"');
    d.net.cut(c);
    await expect('(3) the reserve\'s connection drops: it counts no more, the two who asked go on at x4', 'x4 x4', 180);
    t.check('(3) A sees only its partner', (await seats()) === 1, `${await seats()} seats`);
    await c.lua('coop.client._may_reconnect = nil; return "ok"');
    const again = await d.until(async () => (await seats()) === 2, { max: 2400 });
    t.check('(3) it connects again', again >= 0, `${again} frames`);
    await expect('(3) and its wish still counts: x4 (it asked before the drop)', 'x4 x4', 300);
    await choose(c, 1);
    await expect('(3) it stops after coming back: x1', 'x1 x1');
    await choose(c, 4);
    await expect('(3) and asks again: x4', 'x4 x4');

    await c.lua('coop.leave(); return "ok"');
    await expect('(4) the reserve leaves the room: the two who asked go on at x4', 'x4 x4', 180);
    t.check('(4) the battle goes on', (await pairState(a)) === 'battle' && (await pairState(b)) === 'battle', `${await pairState(a)} ${await pairState(b)}`);
    let outcome = 0, fastest = 0, frames = 0;
    const over = async () => (await inOverworld(a)) && (await inOverworld(b));
    for (; frames < 3600 && !(await over()); frames += 36) {
      for (const e of [a, b]) await e.press(KEY.A, 4, 2);
      await run(d, [a, b], 30);
      outcome = (await a.r8(A.gBattleOutcome)) || outcome;
      fastest = Math.max(fastest, await speed(a));
    }
    t.check('(4) won and both back in the field, having run at x4', (await over()) && outcome === WON && fastest === 4, `outcome ${outcome}, x${fastest}, ${await d.diag()}`);
  } finally {
    await d.close();
  }

  d = await battle(t, states);
  try {
    const { A: a, B: b, C: c } = d;
    for (const e of [a, b, c]) await choose(e, 4);
    await d.step(90);
    t.check('(5) all three at x4', (await speed(a)) === 4, `x${await speed(a)}`);
    await b.lua('coop.client._may_reconnect = function() return false end; return "ok"');
    d.net.cut(b);
    let n = 0;
    for (; n < 1500 && (await pairState(a)) !== 'nil'; n += 6) {
      await d.step(6);
      await a.press(KEY.A, 4, 2);
    }
    t.check('(5) a fighter drops: the battle is called off for the other, back at x1', n < 1500 && (await speed(a)) === 1,
      `A ${await pairState(a)} after ${n} frames, x${await speed(a)}`);
  } finally {
    await d.close();
  }
}
