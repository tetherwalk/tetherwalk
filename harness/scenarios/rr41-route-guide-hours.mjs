// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-route-guide-hours: the route guide lists the wild Pokemon of the hour the game has. Radical Red looks Route 1 up in a table of
// the hour (one by day, one at night) before FireRed's own. The hour is forced with the game's own VAR 0x5132 (1: 8 h, 2: 1 h). At each
// hour: the hour byte the guide reads follows it, the guide's grass list holds exactly the species of that hour's table, and every wild
// Pokemon met in the grass is in the list.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-route-guide-hours
import { readFileSync, existsSync } from 'node:fs';
import { REC, dataFile } from '../lib/addr.mjs';
import { grassSpot, landTables } from './wild-tables-settings.mjs';

export const title = 'Radical Red: the route guide lists the wild Pokemon of the hour the game has';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const TWEAKS = existsSync(dataFile('tweaks.lua')) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
const CLOCK = Number(/wild_clock = \{ at = (0x[0-9A-Fa-f]+)/.exec(TWEAKS)?.[1]);
const FORCE_HOUR = 0x1132; // VAR 0x5132 as a var index (id - 0x4000)
const N = 16;

export default async function (t, states) {
  const g = await grassSpot(states);
  try {
    // one list per header table, in the data's order: FireRed's, the evening and night one, the morning and day one
    const tables = (await landTables(g.e)).map((tb) => [...new Set(tb.map((r) => r.species))].sort((a, b) => a - b));
    await g.e.lua('coop.extras({ rg = true }) return "ok"');
    const listed = async () => JSON.parse(await g.e.lua(`local v = coop.client:x_view() v = v and v.rg
      local out = {}
      if v and v.g == 3 and v.m == 19 then
        for _, w in ipairs(v.en) do if w.m == "land" then for _, r in ipairs(w.s) do out[#out + 1] = r.s end end end
      end
      return "[" .. table.concat(out, ",") .. "]"`)).sort((a, b) => a - b);

    const start = await g.e.lua(`return tostring(coop.client.env.mem.read8(${CLOCK}))`);
    for (const [name, force, hour, table] of [['by day', 1, 8, 2], ['at night', 2, 1, 1]]) {
      await g.e.load(g.state);
      await g.e.lua(`coop.client.save:write_var(${FORCE_HOUR}, ${force}) return "ok"`);
      await g.d.step(180); // the game reads its clock once a second; the guide is read a few times a second
      await g.e.save(g.state);
      const at = await g.e.r8(CLOCK), list = await listed();
      const met = [];
      for (let i = 0; i < N; i++) met.push((await g.sample(i)).species);
      t.check(`${name}: the guide lists the grass species of that hour's table, and every species met is listed`,
        at === hour && list.join(',') === (tables[table] ?? []).join(',') && list.join(',') !== (tables[0] ?? []).join(',') && met.every((s) => list.includes(s)),
        `hour ${at} (the cartridge's was ${start}); guide ${list.join(' ')}; table ${(tables[table] ?? []).join(' ')}; met ${[...new Set(met)].join(' ')}`);
    }
  } finally { await g.close(); }
}
