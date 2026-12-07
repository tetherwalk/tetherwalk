// SPDX-License-Identifier: GPL-3.0-or-later

// leash-bicycle: the leash on a bicycle (the Mach Bike; FireRed's one bike). The leash takes the pressed direction off
// the game's read as on foot; what the bike still rolls after the key is gone (a Mach Bike slows down over its last tile) is forced
// movement, not blocked: the gap may end at N+1 or N+2, and the monotone rule lets the rider come back.
import { sym } from '../lib/addr.mjs';
import { Duo } from '../lib/duo.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, find, gather, leashOn, hold, once, gap, hits } from './leash-radius-stop.mjs';

export const title = 'L1: the leash on the Mach Bike: held at N, the last rolled tile not blocked, the way back allowed';

const N = 3;
const MACH_BIKE = 0x02; // PLAYER_AVATAR_FLAG_MACH_BIKE, the same bit in Emerald and FireRed (FireRed's only bike)

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const line = await find(d.A, 'line', N + 8);
    if (!t.check(`a straight corridor of ${N + 8} tiles on the home town`, line, posStr(await pos(d.A)))) return;
    const g = line.g;
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}`);
    await gather(d, [[d.A, at(line, g, 1)], [d.B, line]]);
    // A gets on the bike the game's own way: the avatar transition flag, which the next field step turns into the bike
    // (graphics, state and speed set by the game)
    const avatar = sym('gPlayerAvatar');
    await d.A.lua(`coop.client.env.mem.write8(${avatar + 1}, ${MACH_BIKE}) return "ok"`);
    await d.step(30);
    const flags = Number(await d.A.lua(`return tostring(coop.client.env.mem.read8(${avatar}))`));
    t.check('A rides the Mach Bike', (flags & MACH_BIKE) !== 0, `avatar flags 0x${flags.toString(16)}`);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, gap ${await gap(d.A, d.B)}`;
    await leashOn(d, N);
    const h0 = await hits(d.A);
    await hold(d, d.A, g, N + 4);
    const out = await gap(d.A, d.B);
    t.check(`riding out, A stops between N = ${N} and N+2 (the bike's last rolled tile is not blocked)`, out !== null && out >= N && out <= N + 2, await show());
    t.check('the leash took the pressed direction off the reads', (await hits(d.A)) > h0, `hits ${await hits(d.A)}`);
    const again = await hold(d, d.A, g, 2);
    t.check('a second press out does not stretch the leash further', (await gap(d.A, d.B)) <= out, `${await show()} (A ${posStr(again)})`);
    // the way back: allowed until A is within N again (a turn on the bike may take the first press)
    for (let i = 0; i < N + 2 && (await gap(d.A, d.B)) > N - 1; i++) await once(d, d.A, BACK[g]);
    t.check('A rides back within N (the step back is always allowed)', (await gap(d.A, d.B)) < N, await show());
  } finally { await d.close(); }
}
