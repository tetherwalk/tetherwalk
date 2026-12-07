// SPDX-License-Identifier: GPL-3.0-or-later

// Probe: does the `battle_style` rule change what the game holds? "set" puts the game's own Battle Style option on Set in the
// player's save (SaveBlock2 options, bit 1) and "option" leaves the player's own choice alone. Measured through the Lua client's memory,
// no address here (the offset is lib/gamerules.lua's, the pointer the data's symbols).
// Usage: COOP_ROM=.. COOP_PATCH=.. COOP_LOCAL=.. node harness/probes/battle-style-probe.mjs     Prints PASS/FAIL lines, exit 1 on a FAIL.
import { Duo } from '../lib/duo.mjs';
import { ensureStates } from '../lib/boot.mjs';
import { REC } from '../lib/addr.mjs';

const states = await ensureStates();
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
let bad = 0;
const check = (name, ok, detail) => { if (!ok) bad++; console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}  -> ${detail}`); };
const bit = (e) => e.lua(`local m = coop.client.env.mem; local sb2 = m.read32(require("data.symbols").addr.gSaveBlock2Ptr); return tostring((m.read8(sb2 + require("lib.gamerules").SB2_OPTIONS) >> 1) & 1)`);
try {
  await d.connect(); await d.step(60);
  // the player's own choice: Shift (bit 0) in both games
  for (const e of [d.A, d.B]) await e.lua(`local m = coop.client.env.mem; local sb2 = m.read32(require("data.symbols").addr.gSaveBlock2Ptr); local o = require("lib.gamerules").SB2_OPTIONS; m.write8(sb2 + o, m.read8(sb2 + o) & ~2)`);
  await d.step(120);
  const b0 = [await bit(d.A), await bit(d.B)];
  check(`${REC.id}: default "option": the players' own Shift is left alone in both games`, b0[0] === '0' && b0[1] === '0', `A ${b0[0]} B ${b0[1]}`);
  await d.A.lua('coop.client:set_rule("battle_style", "set")');
  await d.B.lua('coop.client:set_rule("battle_style", "set")');
  await d.step(240);
  const b1 = [await bit(d.A), await bit(d.B)];
  check('"set" for both: the game\'s Battle Style option is on Set in both games', b1[0] === '1' && b1[1] === '1', `A ${b1[0]} B ${b1[1]}`);
} finally { await d.close(); }
process.exit(bad ? 1 : 0);
