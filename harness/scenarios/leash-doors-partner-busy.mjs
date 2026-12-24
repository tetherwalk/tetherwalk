// SPDX-License-Identifier: GPL-3.0-or-later

// leash-doors-partner-busy: the partner is busy when a player takes a door. (1) B has the start menu open: A goes
// through the house door, arrives first and waits there held (the exit mat does not take A back out) until B closes the menu; then
// B's game walks B through the same door. (2) A partner left behind a door counts at its anchor: B's game ignores the pull (a bench
// stand-in for a game that cannot follow), A leaves the house and waits held outside, and B, inside, cannot go more than N tiles
// from the tile A was last seen on (the exit mat). B walks back to the mat and out: A's wait ends.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { msgFmt, playerName } from '../lib/msg.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { hold, hits, leashOn, freeNow } from './leash-radius-stop.mjs';
import { atDoor, holdUntilMap, together, exitMat, same, trail, toMat } from './leash-doors.mjs';

export const title = 'L2: a busy partner (menu) keeps the first one waiting held; a partner behind a door counts at its anchor';

const waitLocked = async (e) => (await e.lua('local w = coop.client.wait return tostring(w ~= nil and w.locked == true and w.lh == true)')) === 'true';
const anchor = async (e) => {
  const r = await e.lua('local a = coop.client.leash_anchor[0] return a and (a.group .. "," .. a.map .. "," .. a.x .. "," .. a.y) or "-"');
  if (r === '-') return null;
  const [group, map, x, y] = r.split(',').map(Number);
  return { group, map, x, y };
};

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await atDoor(d);
    // (1) B opens the start menu, A takes the door
    await d.B.keys(KEY.START);
    await d.step(6);
    await d.B.keys(0);
    await d.step(40);
    t.check('(1) B has the start menu open (not free)', !(await freeNow(d.B)), posStr(await pos(d.B)));
    const out = await pos(d.B);
    const la = d.A.logs.length, lb = d.B.logs.length;
    t.check('(1) A walks through the door', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    const house = await pos(d.A);
    await d.until(() => inOverworld(d.A), { max: 300 });
    await d.step(150);
    t.check('(1) A arrived first and waits held (the leash wait, the controls locked)', await waitLocked(d.A), trail(d.A, la));
    const mat = await exitMat(d.A);
    const pa0 = await pos(d.A);
    await d.A.keys(mat ? KEY[mat.key] : KEY.DOWN);
    await d.step(60);
    await d.A.keys(0);
    await d.step(10);
    const pa1 = await pos(d.A);
    t.check('(1) held: A pressing the exit mat\'s key stays inside', same(pa1, house) && pa1.x === pa0.x && pa1.y === pa0.y, `A ${posStr(pa0)} -> ${posStr(pa1)}`);
    t.check('(1) B, in the menu, has not moved yet', same(await pos(d.B), out) && !(await freeNow(d.B)), posStr(await pos(d.B)));
    // the wait says itself again (10 s after the first time), for as long as it lasts
    const why = msgFmt('note.wait_through', playerName(2));
    const said = () => d.A.logsSince(la).filter((l) => l.includes(why)).length;
    const once = said();
    await d.step(600);
    t.check('(1) the one waiting is told why, and told again after 10 s', once === 1 && said() === 2 && d.B.logsSince(lb).every((l) => !l.includes(why)),
      `${once} -> ${said()} notices; ${why}`);
    await d.B.keys(KEY.B);
    await d.step(6);
    await d.B.keys(0);
    const f = await together(d);
    const [pa, pb] = [await pos(d.A), await pos(d.B)];
    t.check('(1) once the menu closed, B\'s game took B through the door and A\'s wait ended', f >= 0 && same(pa, pb) && same(pb, house) && d.A.hasLog(/leash: the partner arrived/, la),
      `after ${f} frames: A ${posStr(pa)}, B ${posStr(pb)}; A: ${trail(d.A, la)}; B: ${trail(d.B, lb)}`);
    const ended = said();
    await d.step(1300);
    t.check('(1) nothing more is said once the wait is over', said() === ended, `${ended} -> ${said()} notices`);

    // (2) the anchor: N = 2, B's game ignores the pull, A goes out
    await leashOn(d, 2);
    if (!(await toMat(d, d.A, mat))) { t.check('(2) A reaches the exit mat', false, posStr(await pos(d.A))); return; }
    await d.step(30);
    const last = await pos(d.A);
    await d.B.lua('coop.client._on_follow = function() end return "ok"');
    const la2 = d.A.logs.length, lb2 = d.B.logs.length;
    t.check('(2) A leaves the house by the mat', await holdUntilMap(d, d.A, mat.key), posStr(await pos(d.A)));
    await d.step(200);
    t.check('(2) A waits held outside for B (left behind)', await waitLocked(d.A), trail(d.A, la2));
    const a = await anchor(d.B);
    t.check('(2) B\'s game anchored A where it was last seen (the mat)', a && same(a, last) && a.x === last.x && a.y === last.y,
      `anchor ${posStr(a)}, A last at ${posStr(last)}; B: ${trail(d.B, lb2)}`);
    const h0 = await hits(d.B);
    let worst = 0;
    for (const g of [2, 3, 4]) { // up, left, right: away from the mat
      const p = await hold(d, d.B, g, 5);
      worst = Math.max(worst, Math.abs(p.x - a.x), Math.abs(p.y - a.y));
    }
    t.check('(2) B stays within N = 2 of the anchor, and the leash refused steps', worst <= 2 && (await hits(d.B)) > h0, `farthest ${worst}, hits ${h0} -> ${await hits(d.B)}`);
    t.check('(2) a refused step tells B why (the leash notice, naming the partner)', d.B.logsSince(lb2).some((l) => l.includes(msgFmt('note.leash_held', 2, playerName(1)))),
      d.B.logsSince(lb2).filter((l) => !l.startsWith('@@')).slice(-6).join(' | '));
    t.check('(2) B can walk back to the mat', await toMat(d, d.B, mat), posStr(await pos(d.B)));
    t.check('(2) B leaves by the mat', await holdUntilMap(d, d.B, mat.key), posStr(await pos(d.B)));
    const f2 = await together(d);
    t.check('(2) A\'s wait ended once B came out, and B measures A again', f2 >= 0 && d.A.hasLog(/leash: the partner arrived/, la2) && d.B.hasLog(/leash: 0 measured again/, lb2),
      `after ${f2} frames: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; A: ${trail(d.A, la2)}; B: ${trail(d.B, lb2)}`);
  } finally { await d.close(); }
}
