// SPDX-License-Identifier: GPL-3.0-or-later

// leash-door-back: the first through a door with the leash on can go back. B has the start menu open, A takes the house door and
// waits held on the far side; a tap of B does nothing, B held takes A back to the tile in front of the door and both are free on the
// same side (B's game drops the crossing it was still holding). Then A takes the door again with B free: the pair goes in together.
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { msgFmt, playerName } from '../lib/msg.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { freeNow } from './leash-radius-stop.mjs';
import { atDoor, holdUntilMap, together, same, trail } from './leash-doors.mjs';

export const title = 'L2: with the leash on, B held takes the first one through a door back while the partner is busy';

const waiting = async (e) => (await e.lua('return tostring(coop.client.wait ~= nil)')) === 'true';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await atDoor(d);
    await d.B.keys(KEY.START);
    await d.step(6);
    await d.B.keys(0);
    await d.step(40);
    t.check('B has the start menu open (not free)', !(await freeNow(d.B)), posStr(await pos(d.B)));
    const front = await pos(d.A), out = await pos(d.B);
    const la = d.A.logs.length, lb = d.B.logs.length;
    t.check('A walks through the door', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    await d.until(() => inOverworld(d.A), { max: 300 });
    await d.step(150);
    const why = msgFmt('note.wait_through_back', playerName(2));
    t.check('A waits held and is told about B', (await waiting(d.A)) && d.A.logsSince(la).some((l) => l.includes(why)), trail(d.A, la));
    const house = await pos(d.A);
    await d.A.keys(KEY.B);
    await d.step(10);
    await d.A.keys(0);
    await d.step(30);
    t.check('a tap of B does nothing', (await waiting(d.A)) && same(await pos(d.A), house), posStr(await pos(d.A)));
    await d.A.keys(KEY.B);
    await d.step(70);
    await d.A.keys(0);
    await d.until(async () => same(await pos(d.A), front) && (await inOverworld(d.A)), { max: 600 });
    await d.step(60);
    const back = await pos(d.A);
    t.check('B held: A is back in front of the door, free', same(back, front) && back.x === front.x && back.y === front.y
      && !(await waiting(d.A)) && (await freeNow(d.A)), `${posStr(front)} -> ${posStr(back)}; A: ${trail(d.A, la)}`);
    await d.B.keys(KEY.B);
    await d.step(6);
    await d.B.keys(0);
    await d.step(240);
    const pb = await pos(d.B);
    t.check('B closes the menu and is not taken anywhere', same(pb, out) && pb.x === out.x && pb.y === out.y && (await freeNow(d.B)),
      `${posStr(out)} -> ${posStr(pb)}; B: ${trail(d.B, lb)}`);
    t.check('A walks through the door again', await holdUntilMap(d, d.A, 'UP'), posStr(await pos(d.A)));
    const f = await together(d);
    const [pa, pc] = [await pos(d.A), await pos(d.B)];
    t.check('with B free the pair goes in together', f >= 0 && same(pa, pc) && same(pa, house), `after ${f} frames: A ${posStr(pa)}, B ${posStr(pc)}`);
  } finally {
    await d.close();
  }
}
