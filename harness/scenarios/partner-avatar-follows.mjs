// SPDX-License-Identifier: GPL-3.0-or-later

// partner-avatar-follows: the partner shows as a character at their position, follows you and disappears on a map change.
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { LOCAL, KEY } from '../lib/emu.mjs';
import { pos, posStr, partnerObj, po } from '../lib/game.mjs';
import { MAILBOX, PLACE, inHouse } from '../lib/addr.mjs';

export const title = 'visible partner (sprite, following, disappears on a map change)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const code = await d.connect();
    t.note(`room ${code} with two clients`);
    await d.step(120);
    let [pa, pb, oa, ob] = [await pos(d.A), await pos(d.B), await partnerObj(d.A), await partnerObj(d.B)];
    t.check('A sees the partner on the tile of B', oa && oa.active && oa.lid === 0xf1 && oa.x === pb.x && oa.y === pb.y, `B ${posStr(pb)}, object in A ${po(oa)} local_id 0x${oa?.lid.toString(16)}`);
    t.check('B sees the partner on the tile of A', ob && ob.active && ob.lid === 0xf1 && ob.x === pa.x && ob.y === pa.y, `A ${posStr(pa)}, object in B ${po(ob)}`);
    await d.A.shot(join(LOCAL, 'shots', 'partner-avatar-follows-A-partner.png'));

    // following: B walks 3 tiles to the right and A sees the object move to its tile
    const start = oa;
    pb = await d.walk(d.B, 'RIGHT', 3);
    await d.step(40);
    oa = await partnerObj(d.A);
    t.check('the object follows B as it walks (3 tiles to the right)', oa && oa.x === pb.x && oa.y === pb.y && oa.x - start.x === 3, `B ${posStr(pb)}, object in A ${po(oa)} (before ${po(start)})`);
    pa = await d.walk(d.A, 'LEFT', 2);
    await d.step(40);
    ob = await partnerObj(d.B);
    t.check('the same the other way round (A walks 2 to the left)', ob && ob.x === pa.x && ob.y === pa.y, `A ${posStr(pa)}, object in B ${po(ob)}`);
    await d.A.shot(join(LOCAL, 'shots', 'partner-avatar-follows-A-follows.png'));

    // .5: a 400 ms network stall (24 frames, nothing goes in or out of B) while A walks 2 tiles: A's game does not
    // slow down (it walks the 2 in the same frames and the patch runs on every one); only the partner arrives late.
    const HEARTBEAT = MAILBOX + 4;
    const a0 = await pos(d.A), h0 = await d.A.r32(HEARTBEAT), f0 = d.A.frame;
    d.net.blackhole(d.B);
    await d.A.keys(KEY.RIGHT);
    await d.step(24);
    d.net.heal(d.B);
    await d.step(10);
    await d.A.keys(0);
    await d.step(12);
    const a1 = await pos(d.A), h1 = await d.A.r32(HEARTBEAT), f1 = d.A.frame;
    await d.step(40);
    [pa, pb, oa, ob] = [await pos(d.A), await pos(d.B), await partnerObj(d.A), await partnerObj(d.B)];
    t.check('400 ms stall outside battle: A walks 2 tiles without slowing down (the patch, on every frame) and then each one sees the other in place',
      a1.x === a0.x + 2 && a1.y === a0.y && h1 - h0 === f1 - f0 && ob?.x === pa.x && ob?.y === pa.y && oa?.x === pb.x && oa?.y === pb.y,
      `A ${posStr(a0)} -> ${posStr(a1)}, heartbeat +${h1 - h0} in ${f1 - f0} frames; object in B ${po(ob)}, in A ${po(oa)}`);
    pa = await d.walk(d.A, 'LEFT', 2);

    // map change through a door: B goes into their house (the door is above PLACE.door; the house is PLACE.house: lib/addr.mjs inHouse)
    pb = await d.walk(d.B, 'LEFT', pb.x - PLACE.door[0]);
    pb = await d.walk(d.B, 'UP', 1);
    await d.until(async () => inHouse(await pos(d.B)), { max: 300 });
    await d.step(60);
    pb = await pos(d.B);
    oa = await partnerObj(d.A);
    t.check('when B leaves for another map the object disappears in A', inHouse(pb) && (!oa || !oa.active), `B ${posStr(pb)}, object in A ${po(oa)}`);
    // and comes back: B goes out to the street
    let guard = 0;
    while (inHouse(await pos(d.B)) && guard++ < 8) await d.walk(d.B, 'DOWN', 1);
    await d.step(90);
    pb = await pos(d.B);
    oa = await partnerObj(d.A);
    t.check('when B returns to the map of A the object reappears', pb.group === PLACE.home.group && oa && oa.active && oa.x === pb.x && oa.y === pb.y, `B ${posStr(pb)}, object in A ${po(oa)}`);
    t.note('"a one-tile corridor with the partner in front" is a gameplay judgment: the partner is a normal map object and blocks like an NPC (not automated)');
  } finally { await d.close(); }
}
