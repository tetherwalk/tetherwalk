// SPDX-License-Identifier: GPL-3.0-or-later

// modified-selftest-passes: on a modified copy the app may offer (COOP_BENCH_ROM_AS=<record id>), the client's self-test
// (lua/lib/selftest.lua) passes while two players are in the same room.
import { Duo } from '../lib/duo.mjs';
import { BENCH_ROM_AS } from '../lib/emu.mjs';

export const title = 'modified copy: the self-test passes on both sides';
export const skip = () => (BENCH_ROM_AS ? undefined : 'needs a modified copy (COOP_ROM and COOP_BENCH_ROM_AS)');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(420);
    for (const [name, e] of [['A', d.A], ['B', d.B]]) {
      const got = await e.lua('local x = coop.client.test; return tostring(x and x.passed) .. " " .. tostring(x and x.failed)');
      t.check(`${name}: passed, nothing wrong`, got === 'true nil', got);
    }
  } finally {
    await d.close();
  }
}
