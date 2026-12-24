// SPDX-License-Identifier: GPL-3.0-or-later

// Probe: a saved state (the checkpoint files are raw emulator states) damaged on the disk must never take the emulator down: it is refused,
// or it loads and the game may misbehave, but the process lives. Damages: bytes flipped in the first 1 KB (the header, CPU, DMA and timer
// registers, where the danger is) or anywhere, a cut file, one of zeros. After each the good state must load again.
// Usage: COOP_ROM=.. COOP_LOCAL=.. node harness/probes/damaged-state-probe.mjs [rounds] [seed]     Prints PASS/FAIL lines, exit 1 on a FAIL.
import { Duo } from '../lib/duo.mjs';
import { ensureStates } from '../lib/boot.mjs';
import { REC } from '../lib/addr.mjs';

const rounds = Number(process.argv[2] ?? 300);
const seed = Number(process.argv[3] ?? 1);
const states = await ensureStates();
let d = null;
const dead = [];
let loaded = 0, refused = 0, lost = 0;
const start = async () => {
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.step(30);
  await d.A.lua('GOOD = emu:saveStateBuffer(0); return tostring(#GOOD)');
};
const limit = (p, ms) => Promise.race([p, new Promise((_, no) => setTimeout(() => no(new Error(`no answer in ${ms} ms`)), ms).unref())]);
await start();
for (let i = 0; i < rounds; i++) {
  const s = seed * 100000 + i;
  try {
    const got = await limit(d.A.lua(`math.randomseed(${s})
      local kind, s = ${i % 4}, GOOD
      if kind == 2 and ${i} % 8 == 2 then s = s:sub(1, math.random(0, #s - 1))
      elseif kind == 2 then s = string.rep("\\0", #s)
      else
        local top = kind == 3 and #s or 1024
        for _ = 1, math.random(1, 12) do
          local at = math.random(1, top)
          s = s:sub(1, at - 1) .. string.char(math.random(0, 255)) .. s:sub(at + 1)
        end
      end
      return tostring(emu:loadStateBuffer(s, 0))`), 20000);
    if (got === 'true') loaded++; else refused++;
    await limit(d.step(4), 20000);
    if ((await limit(d.A.lua('return tostring(emu:loadStateBuffer(GOOD, 0))'), 20000)) !== 'true') lost++;
    await limit(d.step(2), 20000);
  } catch (e) {
    dead.push(`${s} (kind ${i % 4}): ${String(e.message ?? e).slice(0, 120)}`);
    await d.close().catch(() => {});
    if (dead.length >= 8) break;
    await start();
  }
}
await d.close().catch(() => {});
console.log(`  ${dead.length ? 'FAIL' : 'PASS'}  ${REC.id}: ${rounds} damaged states, the emulator lives  -> loaded ${loaded}, refused ${refused}, ended or hung ${dead.length}`);
for (const x of dead) console.log(`        ${x}`);
console.log(`  ${lost ? 'FAIL' : 'PASS'}  the good state loads again after each  -> ${lost} did not`);
process.exit(dead.length || lost ? 1 : 0);
