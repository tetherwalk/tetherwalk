// SPDX-License-Identifier: GPL-3.0-or-later

// toxic-debris-soft-lock: the Toxic Debris soft-lock of Radical Red 4.1, with Extreme+ off. Bench only.
// ai-levels-per-engine's known softlock (trainer 193, Hiker Oliver, Glimmet: both mirror sides carry Toxic Debris and fill both sides with Toxic Spikes)
// is replayed in the arena (seed 313, the battle that draws trainer 193, both seats the NATIVE AI at the trainer's own flags, no Extreme+ and
// no Lua hook of ours choosing anything), under two drivers:
//   bare    nothing of ours runs: the battle must hit its frame budget stuck on CFRU's command 0xB0 (the game's own bug, X-RR6)
//   fixed   a bare Coop object calls Coop:_unstall_tick once a frame, as Coop:on_frame does in the game (lib/cfru_unstall.lua): the battle ends
// The state is set up by the game itself (no memory is written to provoke the bug): the seeded battle reaches the third trigger by turn 3.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<Radical Red 4.1 .ups> COOP_LOCAL=.local-rr41 node harness/run.mjs toxic-debris-soft-lock
import { join } from 'node:path';
import { ROOT } from '../lib/emu.mjs';
import { REC, K, dataFile } from '../lib/addr.mjs';
import { arena, rng as arenaRng, defaultPick, trainerTable } from '../arena.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';

export const title = 'Radical Red: Toxic Debris soft-lock (trainer 193, native AI, no Extreme+) stalls bare and goes on with lib/cfru_unstall';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `the soft-lock is CFRU's Toxic Debris command (Radical Red 4.1); the active ROM is ${REC.id}`;
  if (!K.CFRU_HAZARD_OP) return `no CFRU_HAZARD_OP in lua/data/${REC.dir}`;
  return undefined;
}

const SEED = 313, TRAINER = 193, MAX_PARTY = 3, BARE_FRAMES = Number(process.env.TOXIC_DEBRIS_SOFT_LOCK_BARE_FRAMES ?? 20000);
const luaPath = (p) => JSON.stringify(p.replace(/\\/g, '/'));

// a bare Coop (no connection) whose only job is the unstall tick, as extreme-plus-play-path.mjs playLua builds its Extreme+ one
export const fixLua = () => `
package.path = ${luaPath(join(ROOT, 'lua'))} .. "/?.lua;" .. package.path
package.loaded["data.symbols"] = dofile(${luaPath(dataFile('symbols.lua'))})
package.loaded["data.stub"] = dofile(${luaPath(dataFile('stub.lua'))})
local aiplus = require("lib.aiplus")
local CoopMod = require("lib.coop")
local Coop
for i = 1, 60 do
  local name, v = debug.getupvalue(CoopMod.new, i)
  if not name then break end
  if name == "Coop" then Coop = v; break end
end
assert(Coop and Coop._unstall_tick, "the Coop class has the unstall tick")
FX = {}
ARENA.hook = function(S)
  if FX.S ~= S then
    FX.S = S
    FX.coop = setmetatable({ env = { mem = aiplus.emu_mem(), log = function() end } }, Coop)
  end
  FX.coop:_unstall_tick()
  S.notes.unstalled = FX.coop.unstall and FX.coop.unstall.fixed or 0
end
return "ok"`;

async function replay(states, name, lua, maxFrames) {
  const { Emu } = await import('../lib/emu.mjs');
  const e0 = await Emu.start({ name: 'toxic-debris-soft-lock-table' });
  let table;
  try { table = await trainerTable(e0); } finally { await e0.close(); }
  const r = arenaRng(SEED), pick = defaultPick({ mode: 'singles', maxParty: MAX_PARTY });
  let g, idx = -1;
  for (let i = 0; i < 2000; i++) { g = { trainer: pick(table, r), seed: Math.floor(r() * 4294967296) }; if (g.trainer === TRAINER) { idx = i; break; } }
  if (idx < 0) throw new Error(`seed ${SEED} never draws trainer ${TRAINER}`);
  const res = await arena({ state: states.littleroot, mode: 'singles', n: 1, seed: 1, pick: () => g.trainer, battleSeed: () => g.seed,
    enemy: { flags: LEVELS.original }, player: { flags: LEVELS.original }, maxParty: MAX_PARTY, maxFrames, name: `toxic-debris-soft-lock-${name}`, lua });
  const o = res.results[0] ?? {};
  return { idx, res: o.res, turns: o.turns, unstalled: Number(/unstalled=(\d+)/.exec(o.notes ?? '')?.[1] ?? 0) };
}

export default async function (t, states) {
  const bare = await replay(states, 'bare', undefined, BARE_FRAMES);
  t.note(`bare: battle ${bare.idx} of seed ${SEED}, trainer ${TRAINER}: ${bare.res} in ${bare.turns} turns`);
  t.check('bare: the native-AI battle never ends (the game\'s own soft-lock)', bare.res === 'timeout', `${bare.res}`);
  const fixed = await replay(states, 'fixed', fixLua(), 60000);
  t.note(`fixed: ${fixed.res} in ${fixed.turns} turns, unstalled ${fixed.unstalled} time(s)`);
  t.check('fixed: the same battle ends', ['won', 'lost', 'drew'].includes(fixed.res), `${fixed.res}`);
  t.check('fixed: the unstall acted', fixed.unstalled >= 1, `${fixed.unstalled}`);
}
