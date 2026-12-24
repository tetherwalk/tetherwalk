// SPDX-License-Identifier: GPL-3.0-or-later

// reset-drops-request: what a lost game had asked for dies with it. (accepted) A talks to the story giver, B goes to A and is ready,
// and A resets before the go. (asked) A talks while B is busy, resets, picks CONTINUE and only then is B free. (invitation,
// Emerald) A stands on Littleroot Town's trigger, B is invited, and A resets. No scene starts, B is not left holding, and the
// loaded game stays where it was saved.
// Invented memory setup (it does not exist in the game): B "busy" is its controls lock written by the bench, the trigger is armed
// by writing its variable, and A's save is made before joining so that no joint save sends B back to the title screen.
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, warpVia, setVar, faceNpc } from '../lib/game.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { FAMILY } from '../lib/addr.mjs';
import { SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { cases, savedPair, softReset, reload, playOn, press, paused } from './reset-partner-waits.mjs';

export const title = 'a reset drops the story request and the invitation of the lost game';
export const unlocked = true;

const GIFT = SCENE_GIFT;
const STARTS = /starts in both games/;
const has = async (e, x) => (await e.lua(`return tostring(coop.client.${x} ~= nil)`)) === 'true';
const same = (p, q) => p.group === q.group && p.map === q.map && p.x === q.x && p.y === q.y;

// A saved in the home town, then both at the giver with A facing it
async function atGiver(states, keep) {
  const d = keep(await savedPair(states));
  const saved = await pos(d.A);
  await warpVia(d.A, GIFT.group, GIFT.map, GIFT.a[0], GIFT.a[1], { adv: (n) => d.step(n) });
  await warpVia(d.B, GIFT.group, GIFT.map, GIFT.b[0], GIFT.b[1], { adv: (n) => d.step(n) });
  await d.step(60);
  if (!(await faceNpc(d, d.A))) throw new Error(`no giver beside A at ${posStr(await pos(d.A))}`);
  return { d, saved };
}
// the loaded game runs nothing of the lost one: it stays where it was saved and both go on
async function after(t, d, saved, what, from) {
  await d.step(900);
  t.check(`${what}: no scene starts and the loaded game stays where it was saved`,
    !d.A.hasLog(STARTS, from[0]) && !d.B.hasLog(STARTS, from[1]) && same(await pos(d.A), saved),
    `A ${posStr(await pos(d.A))}, saved ${posStr(saved)}; ${d.A.logs.slice(from[0]).filter((l) => /story/.test(l)).slice(-4).join(' / ')}`);
  t.check(`${what}: B holds no request of the lost game`, !(await has(d.B, 'ls_in')));
  await playOn(t, d, what);
}

export default async function (t, states) {
  await cases(t, [['accepted', async (keep) => {
    const { d, saved } = await atGiver(states, keep);
    d.chunk = 1; // the reset must fall before A's "go"
    const ready = async () => (await d.B.lua('local i = coop.client.ls_in; return tostring(i ~= nil and i.state == "ready")')) === 'true';
    let ok = false;
    for (let f = 0; f < 900 && !ok; f++) {
      await d.A.keys(f % 30 < 4 ? KEY.A : 0);
      await d.step(1);
      ok = await ready();
    }
    await d.A.keys(0);
    const from = [d.A.logs.length, d.B.logs.length];
    t.check('accepted: B is ready for A\'s scene, which has not started (precondition)', ok && !d.A.hasLog(STARTS) && !d.B.hasLog(STARTS));
    await d.A.reset();
    d.chunk = 6;
    await d.step(240);
    const over = await d.until(async () => !(await has(d.B, 'ls_in')) && (await paused(d.B)), { max: 600 }); // in the pause box until A is back
    t.check('accepted: A reset: B stops waiting for the go', over >= 0, `after ${over}`);
    t.check('accepted: A picks CONTINUE', await reload(d, d.A));
    await after(t, d, saved, 'accepted', from);
    return d;
  }], ['asked', async (keep) => {
    const { d, saved } = await atGiver(states, keep);
    await d.B.w8(A.sLockFieldControls, 1);
    let ok = false;
    for (let i = 0; i < 60 && !ok; i++) { await press(d, d.A, 'A', 30); ok = await has(d.A, 'ls_out'); }
    await d.step(60);
    const from = [d.A.logs.length, d.B.logs.length];
    t.check('asked: A\'s request waits for a busy B (precondition)', ok && (await has(d.B, 'ls_in')) && !d.A.hasLog(STARTS));
    await softReset(d, d.A);
    t.check('asked: A picks CONTINUE', await reload(d, d.A));
    await d.B.w8(A.sLockFieldControls, 0);
    await after(t, d, saved, 'asked', from);
    return d;
  }], ...(FAMILY !== 'emerald' ? [] : [['invitation', async (keep) => {
    const d = keep(await savedPair(states));
    const saved = await pos(d.A);
    for (const e of [d.A, d.B]) await setVar(e, VAR_LITTLEROOT_TOWN_STATE, 1);
    for (const [dir, n] of [['DOWN', 1], ['RIGHT', 7], ['UP', 8]]) await d.walk(d.A, dir, n);
    await d.step(60);
    await d.walk(d.A, 'UP', 1);
    const invited = await d.until(() => has(d.B, 'invite_in'), { max: 300 });
    const from = [d.A.logs.length, d.B.logs.length];
    t.check('invitation: B is invited to A\'s story moment (precondition)', invited >= 0, `A ${posStr(await pos(d.A))}`);
    await softReset(d, d.A);
    t.check('invitation: A picks CONTINUE', await reload(d, d.A));
    // the withdrawal goes out when the loaded game starts its life
    const gone = await d.until(async () => !(await has(d.B, 'invite_in')), { max: 600 });
    t.check('invitation: B\'s invitation of the lost game is withdrawn', gone >= 0, `after ${gone}`);
    await after(t, d, saved, 'invitation', from);
    return d;
  }]])]);
}
