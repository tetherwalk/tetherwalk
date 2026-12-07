// SPDX-License-Identifier: GPL-3.0-or-later

import { REC, sym, K, FAMILY_BASE } from '../lib/addr.mjs';
import { arena, rng as arenaRng, defaultPick, trainerTable } from '../arena.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';

export const title = 'Hangs replayed and traced: FireRed trainer 350, Radical Red trainer 53 and trainer 610 of difficulty-ladder; ours or the game\'s';
export const unlocked = true;
export function skip() {
  if (!['bpre', 'rr41'].includes(FAMILY_BASE)) return `the hangs were seen on FireRed rev 0 (bpre) and Radical Red 4.1 (rr41); the active ROM is ${REC.id}`;
  if (FAMILY_BASE === 'bpre' && !K.ORACLE) return 'extreme-plus-hook needs the damage oracle';
  return undefined;
}

const symOr = (n) => { try { return sym(n); } catch { return undefined; } };
// the trace: the battle's current move (when the record names it), attacker, target, species and HP of battlers 0 and 1, script pointer
function traceLua() {
  const mv = symOr('gCurrentMove'), att = sym('gBattlerAttacker'), tgt = sym('gBattlerTarget'), instr = sym('gBattlescriptCurrInstr'), mons = sym('gBattleMons');
  const exec = sym('gBattleControllerExecFlags'), funcs = sym('gBattlerControllerFuncs'), main = symOr('gBattleMainFunc');
  return `
TRACE = { last = "", n = 0 }
callbacks:add("frame", function()
  local mv = ${mv === undefined ? '-1' : `emu:read16(${mv})`}
  local at, tg = emu:read8(${att}), emu:read8(${tgt})
  local ins = emu:read32(${instr})
  local s0, s1 = emu:read16(${mons}), emu:read16(${mons} + 0x58)
  local h0, h1 = emu:read16(${mons} + 0x28), emu:read16(${mons} + 0x58 + 0x28)
  local a0, a1 = emu:read8(${mons} + 0x20), emu:read8(${mons} + 0x58 + 0x20)
  local ex, c0, c1, mf = emu:read32(${exec}), emu:read32(${funcs}), emu:read32(${funcs} + 4), ${main === undefined ? '-1' : `emu:read32(${main})`}
  local k = string.format("move %d att %d tgt %d mons %d/%d abil %d/%d hp %d/%d instr %08X exec %X ctrl %08X/%08X main %08X", mv, at, tg, s0, s1, a0, a1, h0, h1, ins, ex, c0, c1, mf)
  -- (ins >> 25) == 4: the pointer is in the GBA cartridge window (hardware, every ROM), so its opcode byte can be read
  if k ~= TRACE.last then
    TRACE.last = k; TRACE.n = TRACE.n + 1
    console:log(string.format("TRACE f%d %s b0 %02X", emu:currentFrame(), k, (ins >> 25) == 4 and emu:read8(ins) or 0xFF))
  end
end)
return "ok"`;
}
const tail = (logs) => logs.filter((l) => l.includes('TRACE') || l.includes('Jumped')).slice(-Number(process.env.HANG_REPLAY_TRACE_TAIL ?? 40));

// one battle of an arena loop again: the trainer and game seed battle `index` of seed `seed` drew under the default generator
async function replay(t, states, { v, seed, index, maxParty = 3, want, enemy, player, prep, maxFrames = 60000 }) {
  let table;
  const { Emu } = await import('../lib/emu.mjs');
  const e0 = await Emu.start({ name: `hang-replay-trace-${v}-table` });
  try { table = await trainerTable(e0); } finally { await e0.close(); }
  const r = arenaRng(seed), pick = defaultPick({ mode: 'singles', maxParty });
  let g;
  for (let i = 0; i <= index; i++) g = { trainer: pick(table, r), seed: Math.floor(r() * 4294967296) };
  if (want !== undefined) t.check(`${v}: seed ${seed}, battle ${index} is trainer ${want}`, g.trainer === want, `trainer ${g.trainer}, game seed ${g.seed}`);
  let logs = [];
  const res = await arena({ state: states.littleroot, mode: 'singles', n: 1, seed: 1, pick: () => g.trainer, battleSeed: () => g.seed, enemy, player, prep, maxFrames,
    maxParty, name: `hang-replay-trace-${v}`, lua: traceLua(), tap: (e) => { logs = e.logs.slice(); } });
  return { res: res.results[0]?.res, turns: res.results[0]?.turns, notes: res.results[0]?.notes, trace: tail(logs) };
}

// the first battle of seed `seed` (default generator) that draws `trainer`
async function indexOf(seed, trainer, maxParty = 3, limit = 2000) {
  const { Emu } = await import('../lib/emu.mjs');
  const e0 = await Emu.start({ name: 'hang-replay-trace-index' });
  let table;
  try { table = await trainerTable(e0); } finally { await e0.close(); }
  const r = arenaRng(seed), pick = defaultPick({ mode: 'singles', maxParty });
  for (let i = 0; i < limit; i++) { const tr = pick(table, r); r(); if (tr === trainer) return i; }
  return -1;
}

async function firered(t, states, out) {
  const { startEmu: x2Emu, battle: x2Battle, trainers, rng, EXTREME } = await import('./extreme-plus-hook.mjs');
  const SEED = 4315, INDEX = 191;
  const e0 = await x2Emu('hang-replay-trace-table');
  let table;
  try { table = await trainers(e0); } finally { await e0.close(); }
  const r = rng(SEED);
  const games = [];
  for (let i = 0; i <= INDEX; i++) games.push({ i, trainer: table[Math.floor(r() * table.length)].id, seed: Math.floor(r() * 2 ** 32) });
  const g = games[INDEX];
  t.check(`extreme-plus-singles-strength's seed ${SEED}, battle ${INDEX} is trainer 350`, g.trainer === 350, `trainer ${g.trainer}, game seed ${g.seed}`);
  for (const v of ['x2-native', 'x2-fixed']) {
    const e = await x2Emu(`hang-replay-trace-${v}`);
    try {
      const ok = await e.lua(traceLua());
      if (ok !== 'ok') throw new Error(`trace: ${ok}`);
      const b = await x2Battle(e, { state: states.littleroot, trainer: g.trainer, seed: g.seed, mode: 'native', player: v === 'x2-native' ? 'native' : 'fixed', flags: EXTREME, maxFrames: 120000 });
      out[v] = { res: b.res, turns: b.turns, trace: tail(e.logs), crashed: !!e.crashed };
    } finally { await e.close().catch(() => {}); }
  }
  for (const v of ['arena', 'arena-own']) {
    const flags = v === 'arena' ? EXTREME : 'original';
    let logs = [];
    const res = await arena({ state: states.littleroot, mode: 'singles', n: 1, seed: 1, pick: () => g.trainer, enemy: { flags }, player: { flags }, maxFrames: 120000,
      maxParty: 6, name: `hang-replay-trace-${v}`, lua: traceLua(), battleSeed: () => g.seed, tap: (e) => { logs = e.logs.slice(); } });
    out[v] = { res: res.results[0]?.res, turns: res.results[0]?.turns, notes: res.results[0]?.notes, trace: tail(logs) };
  }
}

async function radicalRed(t, states, out) {
  out['rr41-53-easy'] = await replay(t, states, { v: 'rr41-53-easy', seed: 319, index: 52, want: 53, enemy: { flags: LEVELS.easy }, player: { flags: LEVELS.original } });
  out['rr41-53-original'] = await replay(t, states, { v: 'rr41-53-original', seed: 319, index: 52, want: 53, enemy: { flags: LEVELS.original }, player: { flags: LEVELS.original } });
  const i193 = await indexOf(313, 193);
  t.check('ai-levels-per-engine\'s seed 313 draws trainer 193', i193 >= 0, `battle ${i193}`);
  if (i193 >= 0) out['rr41-193-original'] = await replay(t, states, { v: 'rr41-193-original', seed: 313, index: i193, want: 193, enemy: { flags: LEVELS.original }, player: { flags: LEVELS.original } });
}

export default async function (t, states) {
  const out = {};
  if (FAMILY_BASE === 'bpre') await firered(t, states, out);
  else await radicalRed(t, states, out);
  for (const [v, o] of Object.entries(out)) {
    t.note(`${v}: ${o.res}${o.turns !== undefined ? ` in ${o.turns} turns` : ''}${o.notes ? ` (${o.notes})` : ''}${o.crashed ? ', host crashed' : ''}`);
    if (o.trace?.length) console.log(`    trace (${v}), last lines:\n      ${o.trace.join('\n      ')}`);
  }
}
