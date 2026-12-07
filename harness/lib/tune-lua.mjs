// SPDX-License-Identifier: GPL-3.0-or-later

import { join } from 'node:path';
import { ROOT } from './emu.mjs';
import { A, dataFile } from './addr.mjs';

export const TUNE_SYMBOLS = { disable: 'gDisableStructs', bstruct: 'gBattleStruct', lastMoves: 'gLastMoves', statuses3: 'gStatuses3', typeChart: 'gTypeEffectiveness' };

const luaPath = (p) => JSON.stringify(p.replace(/\\/g, '/'));
const knob = (v) => (v ? `{ s = ${Number(v.s ?? 0)}, h = ${Number(v.h ?? 0)}${v.policy ? `, policy = ${JSON.stringify(String(v.policy))}` : ''} }` : 'nil');

export function tuneSeatLua({ enemy = null, player = null, probe = true } = {}) {
  const miss = Object.values(TUNE_SYMBOLS).filter((n) => A[n] === undefined);
  if (miss.length) throw new Error(`tune seats need ${miss.join(', ')}: not in this ROM's symbols (English Emerald and FireRed only)`);
  return `
package.path = ${luaPath(join(ROOT, 'lua'))} .. "/?.lua;" .. package.path
package.loaded["data.symbols"] = dofile(${luaPath(dataFile('symbols.lua'))})
local tune = require("lib.tune")
local mem = { read8 = function(a) return emu:read8(a) end, read16 = function(a) return emu:read16(a) end,
  read32 = function(a) return emu:read32(a) end, write8 = function(a, v) emu:write8(a, v) end }
local SPEC = { e = ${knob(enemy)}, p = ${knob(player)} }
local STATS = { "dec", "forced", "changed", "land", "miss", "none", "gone", "mixed", "own" }
TUNESEAT = { f = nil }
local prev = ARENA.hook
ARENA.hook = function(S, AD, C)
  if prev then prev(S, AD, C) end
  if TUNESEAT.S ~= S then
    TUNESEAT.S, TUNESEAT.t = S, {}
    ARENA.pdecide = nil
    local cart = emu.memory.cart0
    for seat, sp in pairs(SPEC) do
      local enemy = seat == "e"
      local flags
      if enemy then
        flags = { get = function() return S.eflags end, set = function(w)
          S.eflags = w
          -- the ROM record holds the enemy's flags except while the player's seat chooses (the arena puts them back after)
          if next(S.sw) == nil then cart:write32(AD.trainers + S.trainer * C.trBytes + C.trAi - AD.cart, w) end
        end }
      else
        flags = { get = function() return S.pflags end, set = function(w) S.pflags = w end }
      end
      TUNESEAT.t[seat] = tune.new({ mem = mem, AD = AD, standby = C.standby, seed = S.seed, probe = ${probe ? 'true' : 'false'}, manual = not enemy,
        battlers = enemy and { 1, 3 } or { 0, 2 }, flags = flags,
        values = function() local v = {}; for _, b in ipairs(enemy and { 1, 3 } or { 0, 2 }) do v[b] = sp end; return v end,
        trainer = function() return S.trainer end, double = function() return S.double end })
    end
    if SPEC.p then ARENA.pdecide = function(b) TUNESEAT.t.p:decide(b) end end
  end
  for seat, t in pairs(TUNESEAT.t) do
    t:frame()
    for _, k in ipairs(STATS) do
      if t.stats[k] > 0 then S.notes["t" .. seat .. k] = t.stats[k] end
    end
  end
end
return "ok"`;
}
