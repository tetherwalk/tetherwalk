// SPDX-License-Identifier: GPL-3.0-or-later

// reset-drops-crossing: the leash and a reset without saving. (door) With the leash on, B has its start menu open while A walks
// into the house: B's crossing waits and A, inside, waits for B. B resets: A stops waiting, and B's CONTINUE stays where it was
// saved. (elsewhere) B saved in the home town and both are on another map with the leash on: B's reset and CONTINUE move nobody.
// Invented memory setup (it does not exist in the game): B's save is made before joining, so no joint save sends A back to the
// title screen; the second case reaches its map by a bench warp.
import { pos, posStr, warpVia } from '../lib/game.mjs';
import { Duo } from '../lib/duo.mjs';
import { saveAlone } from '../lib/continue-bench.mjs';
import { atDoor, holdUntilMap } from './leash-doors.mjs';
import { leashOn } from './leash-radius-stop.mjs';
import { SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { cases, softReset, reload, playOn, press, free, paused } from './reset-partner-waits.mjs';

export const title = 'a reset drops the crossing and the leash of the lost game: nobody waits for it, nobody is pulled';
export const unlocked = true;

const same = (p, q) => p.group === q.group && p.map === q.map && p.x === q.x && p.y === q.y;
const sameMap = (p, q) => p.group === q.group && p.map === q.map;
const has = async (e, x) => (await e.lua(`return tostring(coop.client.${x} ~= nil)`)) === 'true';

// a joined pair with B's save made first
async function pair(states, keep) {
  const d = keep(await Duo.start({ stateA: states.littleroot, stateB: states.littleroot }));
  if ((await saveAlone(d, d.B)) < 0) throw new Error('B cannot save before joining');
  const saved = await pos(d.B);
  await d.connect(); await d.step(60);
  return { d, saved };
}

export default async function (t, states) {
  await cases(t, [['door', async (keep) => {
    const { d, saved } = await pair(states, keep);
    await atDoor(d);
    const from = d.A.logs.length;
    await press(d, d.B, 'START', 40);
    if (!(await holdUntilMap(d, d.A, 'UP'))) throw new Error(`A does not get into the house: ${posStr(await pos(d.A))}`);
    const waiting = await d.until(async () => d.A.hasLog(/arrived first, waiting for the partner/, from) && (await has(d.B, 'follow_in')), { max: 600 });
    await d.step(60);
    t.check('door: A waits in the house and B\'s crossing is pending behind its menu (precondition)', waiting >= 0 && !(await free(d.A)),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    await softReset(d, d.B);
    const went = await d.until(() => paused(d.A), { max: 600 }); // let go of the door, then in the pause box until B is back
    t.check('door: B reset: A stops waiting', went >= 0, `after ${went}`);
    t.check('door: B picks CONTINUE', await reload(d, d.B));
    await d.step(900);
    t.check('door: the loaded game does not follow A into the house', same(await pos(d.B), saved), `B ${posStr(await pos(d.B))}, saved ${posStr(saved)}`);
    await playOn(t, d, 'door');
    return d;
  }], ['elsewhere', async (keep) => {
    const { d, saved } = await pair(states, keep);
    const G = SCENE_GIFT;
    await warpVia(d.A, G.group, G.map, G.a[0], G.a[1], { adv: (n) => d.step(n) });
    await warpVia(d.B, G.group, G.map, G.b[0], G.b[1], { adv: (n) => d.step(n) });
    await d.step(60);
    await leashOn(d, 4);
    const away = await pos(d.A);
    t.check('elsewhere: both on a map other than B\'s save (precondition)', !sameMap(away, saved) && sameMap(await pos(d.B), away), `A ${posStr(away)}, saved ${posStr(saved)}`);
    await softReset(d, d.B);
    t.check('elsewhere: B picks CONTINUE', await reload(d, d.B));
    await d.step(900);
    t.check('elsewhere: neither game is moved to the other\'s map', same(await pos(d.B), saved) && sameMap(await pos(d.A), away),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, saved ${posStr(saved)}`);
    await playOn(t, d, 'elsewhere');
    return d;
  }]]);
}
