// SPDX-License-Identifier: GPL-3.0-or-later

// Short test for check.sh (a few seconds with the states already created): the emulator starts without a window, the patch is
// installed, two clients see each other in a room and a flag crosses from one to the other.
import { Duo } from '../lib/duo.mjs';
import { pos, flag, setFlag, partnerObj } from '../lib/game.mjs';
import { flagId } from '../lib/addr.mjs';

const BADGE1 = flagId('FLAG_BADGE01_GET');

export const title = 'smoke test: boot, patch, two-client room and one flag';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(90);
    t.check('patch active in A and in B', /patch active/.test(await d.A.lua('return coop.status()')) && /patch active/.test(await d.B.lua('return coop.status()')));
    const o = await partnerObj(d.A), pb = await pos(d.B);
    t.check('A sees the partner on the tile of B', o && o.active && o.x === pb.x && o.y === pb.y);
    await setFlag(d.A, BADGE1);
    await d.until(async () => (await flag(d.B, BADGE1)) === 1, { max: 180 });
    t.check('a flag set in A reaches B', (await flag(d.B, BADGE1)) === 1);
  } finally { await d.close(); }
}
