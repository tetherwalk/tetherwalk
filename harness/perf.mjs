// SPDX-License-Identifier: GPL-3.0-or-later

// Frame cost of the emulator with and without our Lua client, alone and in a room with a partner (portal performance work).
//   node harness/perf.mjs [frames]      (hold the bench lock; needs .local/bin and .local/states)
// Time per emulator command "frames K" (K = CHUNK, default 6, like the bench), so it includes a little process I/O: the
// baseline row (no Lua) tells how much. Prints avg / p95 / max milliseconds per frame.
import { performance } from 'node:perf_hooks';
import { setTimeout as sleep } from 'node:timers/promises';
import { Emu, KEY, LUA_MAIN } from './lib/emu.mjs';
import { Duo } from './lib/duo.mjs';
import { ensureStates } from './lib/boot.mjs';

const N = Number(process.argv[2] ?? 1800);
const K = Number(process.env.COOP_CHUNK ?? 6);

function stats(name, ms) {
  const s = [...ms].sort((a, b) => a - b);
  const avg = s.reduce((x, y) => x + y, 0) / s.length;
  console.log(`${name.padEnd(34)} avg ${(avg / K).toFixed(3)}  p95 ${(s[Math.floor(s.length * 0.95)] / K).toFixed(3)}  max ${(s[s.length - 1] / K).toFixed(3)}  ms/frame (chunks of ${K})`);
}

async function timed(e, k) {
  const t = performance.now();
  await e.frames(k);
  return performance.now() - t;
}

async function solo(name, scripts, state) {
  const e = await Emu.start({ name: 'perf', scripts });
  try {
    await e.load(state);
    await e.frames(60);
    const ms = [];
    for (let i = 0; i < N; i += K) ms.push(await timed(e, K));
    stats(name, ms);
  } finally { await e.close(); }
}

const states = await ensureStates();
await solo('no Lua, standing in Littleroot', [], states.littleroot);
await solo('Lua client, no room', [LUA_MAIN], states.littleroot);

const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
try {
  await d.connect();
  await d.step(240);
  for (const [label, walk] of [['standing', false], ['both walking', true]]) {
    const ta = [], tb = [];
    for (let i = 0; i < N; i += K) {
      if (walk) { const k = (Math.floor(i / 40) % 2) ? KEY.RIGHT : KEY.LEFT; await Promise.all([d.A.keys(k), d.B.keys(k)]); }
      const [a, b] = await Promise.all([timed(d.A, K), timed(d.B, K)]);
      ta.push(a); tb.push(b);
      d.net.pump();
      await sleep(4);
    }
    stats(`pair ${label}: A (host)`, ta);
    stats(`pair ${label}: B (joiner)`, tb);
  }
} finally { await d.close(); }
