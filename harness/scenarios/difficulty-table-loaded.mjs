// SPDX-License-Identifier: GPL-3.0-or-later
// difficulty-table-loaded: the calibrated difficulty of the game's own tune.lua is really in use in a running game, and Extreme+ can
// start. The mod's plain Lua tests cannot tell: only inside mGBA is the mod's folder missing from package.path in play.
import { Duo } from '../lib/duo.mjs';
import { REC, dataFile } from '../lib/addr.mjs';

export const title = "The game plays with its own calibrated difficulty table, and Extreme+ finds its code";
export const unlocked = true;

export function skip() {
  const f = dataFile('tune.lua').replace(/\\/g, '/'); // a hack without one falls back to Emerald's, which must never answer for it
  return !REC.dir || f.includes(`/${REC.dir}/`) ? null : `${REC.id} has no difficulty table of its own`;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await d.step(60);
    for (const [name, e] of [['A', d.A], ['B', d.B]]) {
      const [knobs, tuned, hook] = (await e.lua('local c = coop.client; return type(c.knobs) .. " " .. tostring(require("lib.tweaks").tuned()) .. " " .. type(package.loaded["lib.aiplus_hook"])')).split(' ');
      t.check(`${name}: the client holds the game's own difficulty table`, knobs === 'table', knobs);
      t.check(`${name}: the trainers' flags are left to that table`, tuned === 'true', tuned);
      t.check(`${name}: Extreme+'s code was read with the mod`, hook === 'table', hook);
    }
  } finally { await d.close(); }
}
