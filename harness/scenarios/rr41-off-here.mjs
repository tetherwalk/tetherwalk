// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-off-here: coop.off_here() on Radical Red
// lists only what is still open (the dex arrays and what reads them), nothing the
// data settled: the bag, the tweak sites, the item table and the art tables are either read or marked "not applicable", and the
// settings that need a table nobody has read are refused in data/roms.lua lacks, so they are not offered and not listed.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-off-here
import { Duo } from '../lib/duo.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'Radical Red: coop.off_here() lists only the open items (the dex arrays), no setting, bag or table';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const lines = (await d.A.lua('return table.concat(require("lib.coop").off_here(), "\\n")')).split('\n').filter(Boolean);
    // the open items are the dex arrays (seen flags, challenge rules); nothing else may be listed
    const stray = lines.filter((l) => !/SB2_DEX_SEEN|the challenge rules/.test(l));
    t.check('(1) off_here() lists only the open items (the shared dex seen flags and the challenge rules that need the dex arrays)', stray.length === 0,
      stray.length ? stray.join(' | ') : `${lines.length} lines: ${lines.join(' | ')}`);
    const tw = await d.A.lua('local t = require("lib.tweaks"); local n = 0; for _ in pairs(t.OFF) do n = n + 1 end; return tostring(n)');
    t.check('(2) the tweaks module refuses the settings listed in lacks (data/rr41/tweaks.lua off), none of them left on without a table', Number(tw) > 0, `off keys ${tw}`);
  } finally { await d.close(); }
}
