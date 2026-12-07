// SPDX-License-Identifier: GPL-3.0-or-later

// Probe: does the client allow the fast-forward alone (x.ff true) in the overworld and in the start menu, and how many frames per
// wall second does the bench emulator itself reach (an upper bound of the portal's, which also draws and mixes audio)?
//   COOP_ROM=... [COOP_PATCH=... COOP_BENCH_UNLOCK=id COOP_LOCAL=...] node harness/speed-probe.mjs
import { Emu, LUA_MAIN, LOCAL, KEY } from './lib/emu.mjs';
import { join } from 'node:path';
import { existsSync } from 'node:fs';
const state = join(LOCAL, 'states', 'littleroot.ss0');
if (!existsSync(state)) throw new Error(`no ${state}: run the bench first`);
const e = await Emu.start({ name: 'speed', scripts: [LUA_MAIN] });
try {
  await e.load(state);
  await e.frames(120);
  const ff = async () => (await e.lua('return tostring(coop.client:ff_ok())')).trim();
  const rate = async (n) => { const t0 = Date.now(); await e.frames(n); return Math.round(n / ((Date.now() - t0) / 1000)); };
  const out = {};
  for (const n of [2, 3, 4]) {
    await e.lua(`coop.extras({hp=false,pr=false,st=false,ff=${n}})`);
    await e.frames(60);
    out[`overworld x${n}`] = { ff_ok: await ff(), x_ff: (await e.lua('return tostring(coop.client.x.ff)')).trim(), frames_per_wall_s: await rate(600) };
  }
  await e.keys(KEY.START); await e.frames(4); await e.keys(0); await e.frames(40); // the start menu
  for (const n of [2, 4]) {
    await e.lua(`coop.extras({hp=false,pr=false,st=false,ff=${n}})`);
    await e.frames(60);
    out[`start menu x${n}`] = { ff_ok: await ff(), x_ff: (await e.lua('return tostring(coop.client.x.ff)')).trim(), frames_per_wall_s: await rate(600) };
  }
  console.log(JSON.stringify(out, null, 1));
} finally { await e.close(); }
