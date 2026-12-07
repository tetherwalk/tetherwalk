// SPDX-License-Identifier: GPL-3.0-or-later

// boss-level-cap: the "boss" level cap follows the game's own table. With the rule level_cap = "boss" the mod's cap (the stub's CAP byte,
// recomputed every few frames from the badges the save holds) must be the entry of the record's table (lua/data/<id>/tweaks.lua `boss`;
// A game's is its own GetLevelCap Easy table, pinned in the hack tool levelCaps and read from the image by
// a private generator; a game without one keeps Emerald's 15, 19, ...) for: (1) no badge, (2) the first badge, (3) all eight (clamped
// to 100). Both players, so both boxes. The table is read here from the generated file, independently of lib/coop.lua.
// Invented memory setup: the badge flags are written into both saves.
import { Duo } from '../lib/duo.mjs';
import { existsSync, readFileSync } from 'node:fs';
import { REC } from '../lib/addr.mjs';
import { rule } from './wild-exp-money-settings.mjs';

export const unlocked = true;

const EMERALD = [15, 19, 24, 29, 31, 33, 42, 46, 58];
const file = new URL(`../../lua/data/${REC.id}/tweaks.lua`, import.meta.url); // the Emerald family has no data folder of its own
const own = existsSync(file) ? /boss = \{ \[0\] = ([\d, ]+) \}/.exec(readFileSync(file, 'utf8'))?.[1] : undefined;
const TABLE = own ? own.split(',').map(Number) : EMERALD;
const clamp = (n) => Math.max(1, Math.min(100, n));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await rule(d, 'level_cap', 'boss');
    await rule(d, 'level_cap_margin', 0);
    const caps = async () => [Number(await d.A.lua('return tostring(coop.client.box:u8("CAP"))')), Number(await d.B.lua('return tostring(coop.client.box:u8("CAP"))'))];
    const badges = async (n) => {
      for (const e of [d.A, d.B]) {
        await e.lua(`local K = require("data.symbols").const; for i = 1, 8 do coop.client.save:write_flag(K.FLAG_BADGE08_GET - 8 + i, i <= ${n} and 1 or 0) end return "ok"`);
      }
      await d.step(40); // two rounds of the client's tune (every 8 frames), with slack
      return caps();
    };
    const src = own ? `${REC.id}'s own table` : "Emerald's table";
    let c = await badges(0);
    t.check(`(1) no badge: the cap is ${src} entry 0 (${clamp(TABLE[0])})`, c.every((x) => x === clamp(TABLE[0])), `CAP in the box A ${c[0]}, B ${c[1]}`);
    c = await badges(1);
    t.check(`(2) the first badge: the cap is entry 1 (${clamp(TABLE[1])})`, c.every((x) => x === clamp(TABLE[1])), `CAP in the box A ${c[0]}, B ${c[1]}`);
    c = await badges(8);
    t.check(`(3) all eight badges: the cap is entry 8 (${clamp(TABLE[8])}, at most 100)`, c.every((x) => x === clamp(TABLE[8])), `CAP in the box A ${c[0]}, B ${c[1]}`);
  } finally { await d.close(); }
}
