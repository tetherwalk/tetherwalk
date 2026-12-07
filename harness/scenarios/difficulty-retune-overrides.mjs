// SPDX-License-Identifier: GPL-3.0-or-later

import { arena } from '../arena.mjs';
import { REC, FAMILY_BASE, ORACLE, HACK } from '../lib/addr.mjs';

export const title = 'Difficulty retune overrides land: the answer rewrite of lib/tune.lua and the hold-and-answer of a parked controller, bpee and bpre';
export const ROMS = ['bpee', 'bpre'];
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  // NOTE: a hack has no tune table (lua/lib/tune.lua load() finds no lua/data/<dir>/tune.lua: rr41 has none) and its symbols withhold the
  // tune seats' gDisableStructs, gLastMoves, gTypeEffectiveness; rr41 parses as the FireRed family (harness/lib/addr.mjs, the record
  // pattern's trap), so FAMILY_BASE alone let it in
  if (HACK || !ROMS.includes(FAMILY_BASE)) return `the retune ships on ${ROMS.join(' and ')}; the active ROM is ${REC.id}`;
  return undefined;
}

const RERUN = 10;
export const GATE = 0.99;
// The hold of a parked controller is a probe of the mechanism, not what ships (the shipped path is the rewrite above, and Extreme+'s own
// park-and-answer). It lands at 98-99 % (an earlier reading was 99 of 101 in doubles; this port 142 of 144 in doubles on bpee and 267 of 272 in singles on bpre),
// the few misses being a PP drop on a slot other than the forced one (not isolated further); the rewrite lands at 100 %. Its floor is 97 %, and the figure is reported either way.
export const HOLD_GATE = 0.97;

// the arena's battle notes of one result, as numbers
const notesOf = (s) => Object.fromEntries((s || '').split(',').filter(Boolean).map((x) => { const [k, v] = x.split('='); return [k, Number(v)]; }));
// a prefix's notes summed over the battles of a run
export function sumNotes(r, prefix) {
  const t = {};
  for (const x of r.results) for (const [k, v] of Object.entries(notesOf(x.notes))) if (k.startsWith(prefix)) t[k] = (t[k] ?? 0) + v;
  return t;
}
// land / (land + miss); null when nothing was resolved
export const landing = (land = 0, miss = 0) => (land + miss > 0 ? land / (land + miss) : null);
const sigOf = (r, k = r.results.length) => r.results.slice(0, k).map((x) => `${x.trainer}:${x.res}:${x.turns}`).join(',');
const pct = (x) => (x === null ? 'n/a' : `${(100 * x).toFixed(2)} %`);

// The hold, ported: notes h<dec|park|forced|lent|land|miss|none|gone>
export const holdLua = (seed, K = 10) => `
local P = { seed = ${seed}, K = ${K} }
local function dummy(AD)
  if HOLDDUMMY then return HOLDDUMMY end
  for a = AD.cart + 0x200, AD.cart + 0x200000, 2 do if emu:read16(a) == 0x4770 then HOLDDUMMY = a; return a end end
end
local r8, r16, r32 = function(a) return emu:read8(a) end, function(a) return emu:read16(a) end, function(a) return emu:read32(a) end
local function u01(t, turn, b, salt)
  local h = (t * 2654435761 + turn * 40503 + b * 97 + salt * 7919 + P.seed) & 0xFFFFFFFF
  h = ((h ~ (h >> 15)) * 2246822519) & 0xFFFFFFFF
  h = ((h ~ (h >> 13)) * 3266489917) & 0xFFFFFFFF
  h = h ~ (h >> 16)
  return h / 4294967296
end
ARENA.hook = function(S, AD, C)
  S.hl = S.hl or {}; S.hd = S.hd or {}; S.hp = S.hp or {}
  local function note(k) S.notes[k] = (S.notes[k] or 0) + 1 end
  local inTurn = (r32(AD.mainFunc) & ~1) == AD.turnSel
  local exec = r32(AD.exec)
  for e = 1, S.double and 3 or 1, 2 do
    local m = AD.mons + e * C.bmBytes
    local pend = S.hl[e]
    if pend and inTurn and S.turns > pend.turn then
      S.hl[e] = nil
      if r16(AD.partyIdx + e * 2) ~= pend.idx or r16(m) ~= pend.species then note("hgone")
      else
        local hit, other = false, false
        for s = 0, 3 do
          if r8(m + 0x24 + s) < pend.pp[s] then if s == pend.slot then hit = true else other = true end end
        end
        if hit and not other then note("hland") elseif other then note("hmiss") else note("hnone") end
      end
    end
    local ctrl = AD.funcs + e * 4
    local B, bit = AD.bufB + e * 0x200, exec & (1 << e) ~= 0
    local cmd = r8(AD.bufA + e * 0x200)
    local pk = S.hp[e]
    if pk then
      if not inTurn or (bit and cmd ~= C.CHOOSEMOVE) then emu:write32(ctrl, AD.opponentRun | 1); S.hp[e] = nil; note("hlent")
      elseif bit and cmd == C.CHOOSEMOVE then
        pk.since = pk.since or S.f
        if S.f - pk.since >= P.K then
          local legal, pp = {}, {}
          for s = 0, 3 do pp[s] = r8(m + 0x24 + s); if r16(m + 0x0C + s * 2) ~= 0 and pp[s] > 0 then legal[#legal + 1] = s end end
          local slot = #legal > 0 and legal[1 + math.floor(u01(S.trainer, S.turns, e, 1) * #legal)] or 0
          local tgt = S.double and ((r8(AD.absent) & 1 ~= 0) and 2 or 0) or 0
          local bytes = { C.TWORETURNVALUES, 10, slot, tgt, 0, 0, 0, 0 }
          for i, v in ipairs(bytes) do emu:write8(B + i - 1, v) end
          emu:write32(ctrl, AD.opponentRun | 1)
          emu:write32(AD.exec, r32(AD.exec) & ~(1 << e))
          S.hp[e] = nil
          note("hdec"); note("hforced")
          S.hl[e] = { turn = S.turns, slot = slot, pp = pp, idx = r16(AD.partyIdx + e * 2), species = r16(m) }
        end
      end
    elseif inTurn and not bit and cmd == C.CHOOSEACTION and r8(B) == C.TWORETURNVALUES and r8(AD.comm + e) == C.chosen
       and r8(B + 1) == 0 and S.hd[e] ~= S.turns then
      S.hd[e] = S.turns
      emu:write32(ctrl, dummy(AD) | 1); S.hp[e] = {}; note("hpark")
    end
  end
end
return "ok"`;

export default async function (t, states) {
  const N = Number(process.env.DIFFICULTY_RETUNE_OVERRIDES_N ?? 20), DN = Number(process.env.DIFFICULTY_RETUNE_OVERRIDES_DN ?? 6), seed = Number(process.env.DIFFICULTY_RETUNE_OVERRIDES_SEED ?? 3270);
  const run = (name, mode, n, opts) => arena({ state: states.littleroot, mode, n, seed, maxFrames: 60000, name: `difficulty-retune-overrides-${name}`, ...opts });
  const sound = (name, r, n) => t.check(`${REC.id} ${name}: ${n} battles, no crash`, r.results.length === n && r.crashes === 0,
    `${r.results.length} battles, ${r.wins}-${r.losses}-${r.draws}, ${r.timeouts} timeout, ${r.stalls} stall, ${r.crashes} crash`);
  const landed = (name, r, prefix, forcedKey, gate = GATE) => {
    const n = sumNotes(r, prefix), p = landing(n[`${prefix}land`], n[`${prefix}miss`]);
    t.note(`${REC.id} ${name}: ${JSON.stringify(n)}`);
    t.check(`${REC.id} ${name}: landing >= ${gate * 100} %`, (n[forcedKey] ?? 0) > 0 && p !== null && p >= gate,
      `${n[`${prefix}land`] ?? 0} landed of ${(n[`${prefix}land`] ?? 0) + (n[`${prefix}miss`] ?? 0)} resolved = ${pct(p)}; unresolved: ${n[`${prefix}gone`] ?? 0} gone, ${n[`${prefix}none`] ?? 0} no move made; ${n[forcedKey] ?? 0} forced`);
  };

  // the rewrite (path b), the production tuner on the enemy seat
  const rand = await run('rand', 'singles', N, { enemy: { tune: { s: 1 } } });
  sound('rewrite s = 1 (random legal), singles', rand, N);
  landed('rewrite s = 1 singles', rand, 'te', 'teforced');
  const weak = await run('weak', 'singles', N, { enemy: { tune: { s: 2 } } });
  sound('rewrite s = 2 (weakest legal), singles', weak, N);
  landed('rewrite s = 2 singles', weak, 'te', 'teforced');
  const dbl = await run('dbl', 'doubles', DN, { enemy: { tune: { s: 2 } } });
  sound('rewrite s = 2 (weakest legal), doubles', dbl, DN);
  landed('rewrite s = 2 doubles', dbl, 'te', 'teforced');
  const rerun = await run('rerun', 'singles', Math.min(RERUN, N), { enemy: { tune: { s: 1 } } });
  t.check(`${REC.id} rewrite rerun: the first ${rerun.results.length} battles are identical`, sigOf(rerun) === sigOf(rand, rerun.results.length), `${rerun.results.length} battles`);

  // the flag mix (path a)
  const mix = await run('mix', 'singles', Math.min(RERUN, N), { enemy: { tune: { h: 0.5 } } });
  const mn = sumNotes(mix, 'te');
  sound('flag mix h = 0.5, singles', mix, Math.min(RERUN, N));
  t.check(`${REC.id} flag mix: the draw takes both flag words`, (mn.temixed ?? 0) > 0 && (mn.teown ?? 0) > 0, `${mn.temixed ?? 0} mixed, ${mn.teown ?? 0} own`);

  // the hold (path c), no English symbols
  const hold = await run('hold', 'singles', N, { lua: holdLua(seed) });
  sound('hold and answer, singles', hold, N);
  landed('hold and answer singles', hold, 'h', 'hforced', HOLD_GATE);
  const dhold = await run('dhold', 'doubles', DN, { lua: holdLua(seed) });
  sound('hold and answer, doubles', dhold, DN);
  landed('hold and answer doubles', dhold, 'h', 'hforced', HOLD_GATE);
  const hrerun = await run('hrerun', 'singles', Math.min(RERUN, N), { lua: holdLua(seed) });
  t.check(`${REC.id} hold rerun: the first ${hrerun.results.length} battles are identical`, sigOf(hrerun) === sigOf(hold, hrerun.results.length), `${hrerun.results.length} battles`);
}
