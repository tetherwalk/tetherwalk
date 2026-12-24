// SPDX-License-Identifier: GPL-3.0-or-later

// What the co-op client costs per emulated frame in a real pair (harness/lib/cpu.lua). Not a scenario: it prints numbers.
//   node harness/client-cpu.mjs                 total time, per function share and emu reads in four situations
//   COOP_CPU_MODES=total node harness/client-cpu.mjs     only the honest total (the other two modes add their own cost)
//   COOP_CPU_FRAMES=1800                        frames measured in each situation (default 1200)
import { join } from 'node:path';
import { Duo } from './lib/duo.mjs';
import { LUA_MAIN, ROOT, KEY } from './lib/emu.mjs';
import { givePokemon } from './lib/game.mjs';
import { ensureStates } from './lib/boot.mjs';
import { waitTurn, turnSelect, strong, chooseMove, GROWL, TACKLE } from './scenarios/pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './scenarios/wild-pair-battle.mjs';

const FRAMES = Number(process.env.COOP_CPU_FRAMES ?? 1200);
const MODES = (process.env.COOP_CPU_MODES ?? 'total,funcs,alloc,reads').split(',');
const TOP = Number(process.env.COOP_CPU_TOP ?? 14);

const states = await ensureStates();
const start = () => Duo.start({ stateA: states.littleroot, stateB: states.littleroot, scripts: [join(ROOT, 'harness', 'lib', 'cpu.lua'), LUA_MAIN] });
let d = await start();

// `drive(mode)` advances about FRAMES frames; both games are measured, A's numbers are printed and B's totals
async function measure(name, drive) {
  for (const mode of MODES) {
    for (const e of [d.A, d.B]) await e.lua(`CPU.start("${mode}"); return "ok"`);
    await drive(mode);
    for (const e of [d.A, d.B]) await e.lua('CPU.stop(); return "ok"');
    for (const e of mode === 'total' ? [d.A, d.B] : [d.A]) {
      const text = await e.lua(`return (CPU.report(${TOP}):gsub("\\n", "\\1"))`);
      console.log(`--- ${name} [${mode}] ${e.name}\n${text.split('\x01').join('\n')}`);
    }
  }
}

try {
  await d.connect();
  await d.step(300);
  await measure('overworld standing', () => d.step(FRAMES));
  await measure('overworld walking, partner on the map', async () => {
    for (let i = 0; i * 100 < FRAMES; i++) {
      await d.walk(d.A, i % 2 ? 'LEFT' : 'RIGHT', 3);
      await d.walk(d.B, i % 2 ? 'RIGHT' : 'LEFT', 3);
    }
  });
  await d.A.keys(KEY.START); await d.step(6); await d.A.keys(0); await d.step(60);
  await measure('start menu open on A', () => d.step(FRAMES));
  // a fresh pair for the battle: the walking above left both away from where the warp starts
  await d.close();
  d = await start();
  await d.connect();

  const mv = [[GROWL, 40], [TACKLE, 35]];
  for (const e of [d.A, d.B]) for (let slot = 0; slot < 3; slot++) await givePokemon(e, strong(277 + slot * 3, mv, { slot, count: 3 }));
  await bothToRoute101(d);
  if ((await encounter(d, d.A)) < 0 || !(await waitTurn(d, { max: 3 * 3600 }))) throw new Error('the battle does not start: ' + await d.diag());
  await measure('pair battle, choosing', () => d.step(FRAMES));
  await measure('pair battle, turns', async () => {
    const end = d.A.frame + FRAMES;
    while (d.A.frame < end) {
      // Growl from both: a turn that ends nothing
      if (!(await turnSelect(d))) { await d.step(30); continue; }
      await chooseMove(d, d.A, 0, 0);
      await chooseMove(d, d.B, 2, 0);
      await d.until(async () => !(await turnSelect(d)), { max: 1200 });
      await waitTurn(d, { max: 3600 });
    }
  });
} finally { await d.close(); }
