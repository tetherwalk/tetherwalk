// SPDX-License-Identifier: GPL-3.0-or-later

// extreme-plus-hook: Extreme+'s decision hook (lua/lib/aiplus_hook.lua over
// lua/lib/aiplus_search.lua and the damage oracle) takes the AI battler's choice in seeded singles trainer battles on vanilla
// Emerald and FireRed, and nothing else changes.
// (1) Switch on: the hook answers; every answered choice is the one the engine executed, read back when the turn selection ends
//     (gChosenActionByBattler, gBattleStruct->chosenMovePositions, gChosenMoveByBattler; the party slot that came in; the item).
//     Forced plumbing cases: a switch and an item use (a Full Restore put into the AI's battle history), each read back too.
// (2) Forced faults: the search throws, never gets ready (timeout) or answers a move the game refuses: each falls back to the
//     game's own AI with the command still pending, and the battle reaches its end (no softlock).
// (D) Doubles: the two AI battlers as one team (aiplus_hook's M.team over
//     search.choose_pair) in x0's arena doubles mode, through its opts.lua hook; the forced error and timeout fall back for both.
// (3) Switch off: the same battle without the hook: the battler's controller is never parked, and the stub files are byte for
//     byte main's (the hook adds no stub code).
// The cost: frames from the CHOOSEACTION to our answer, and the search's milliseconds of host time.
// Bench setup (x0's arena pattern, written here because harness/arena.mjs is x0's lane): the trainer battle is started by memory
// from the overworld state, the player's party is the trainer's own (a mirror), EXP yields and trainer items are zero, both
// sides' AI flags are written into the trainer's ROM record (in-memory ROM copy). The player seat is either a fixed policy (the
// first selectable move; the first able mon) or the game's own AI (the battler handed to OpponentBufferRunCommand for each
// choice; FireRed's switch AI reads the enemy party, so there the player replaces with the first able mon).
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { join } from 'node:path';
import { Emu, ROOT } from '../lib/emu.mjs';
import { sym, fn, A, K, REC, dataFile } from '../lib/addr.mjs';
import { arena } from '../arena.mjs';

export const title = 'Extreme+ (bench only): the decision hook\'s choices are the ones executed, its faults fall back to the native AI, and with it off nothing changes';
export const unlocked = true;
export function skip() {
  if (!K.ORACLE) return `no damage oracle on ${REC.id} (vanilla Emerald and FireRed rev 0 only)`;
  return undefined;
}

export const ENGINE = REC.gameCode.startsWith('BPE') ? 'emerald' : 'frlg';
// Native Extreme on vanilla (study "dificultad" 1.4): CHECK_BAD_MOVE | TRY_TO_FAINT | CHECK_VIABILITY + HP_AWARE, both games
export const EXTREME = 0x107;
const TRAINER_COUNT = ENGINE === 'emerald' ? 855 : 743;
const SPECIES_COUNT = ENGINE === 'emerald' ? 412 : 412;
// pret struct layouts shared by both games (include/data.h struct Trainer, include/pokemon.h, include/main.h)
const TR = { bytes: 40, items: 0x10, double: 0x18, ai: 0x1C, size: 0x20, party: 0x24 };
const MAIN = { cb2: 4, saved: 8, state: 0x438, bits: 0x439, inBattle: 2 };
const OPTIONS = { at: 0x14, keep: ~0x7 & 0xFFFF, set: 2 | (1 << 9) | (1 << 10) };
const CART = (sym('gTrainers') >>> 24) << 24;

// (X-RR2) a CFRU game's move table is its repointed one (K.CFRU_MOVES); FireRed's gBattleMoves is stale there
export function addresses() {
  const main = sym('gMain');
  return {
    cart: CART, cb2: main + MAIN.cb2, saved: main + MAIN.saved, mstate: main + MAIN.state, mbits: main + MAIN.bits,
    InitBattle: fn('CB2_InitBattle'), ReturnToField: fn('CB2_ReturnToField'),
    trainers: sym('gTrainers'), opponentA: sym('gTrainerBattleOpponent_A'), typeFlags: sym('gBattleTypeFlags'),
    sb1: sym('gSaveBlock1Ptr'), sb2: sym('gSaveBlock2Ptr'), rng: sym('gRngValue'),
    enemyParty: sym('gEnemyParty'), playerParty: sym('gPlayerParty'), playerCount: sym('gPlayerPartyCount'),
    species: A.gSpeciesInfo ?? sym('gSpeciesInfo'), moves: K.CFRU_MOVES ?? sym('gBattleMoves'), typeEff: sym('gTypeEffectiveness'),
    outcome: sym('gBattleOutcome'), mainFunc: sym('gBattleMainFunc'), turnSel: sym('HandleTurnActionSelectionState'),
    exec: sym('gBattleControllerExecFlags'), funcs: sym('gBattlerControllerFuncs'), comm: sym('gBattleCommunication'),
    bufA: sym('gBattleBufferA'), bufB: sym('gBattleBufferB'), partyIdx: sym('gBattlerPartyIndexes'), mons: sym('gBattleMons'),
    playerRun: sym('PlayerBufferRunCommand'), opponentRun: sym('OpponentBufferRunCommand'), dummy: sym('BattleControllerDummy'),
    tasks: sym('gTasks'), bstruct: sym('gBattleStruct'), resources: sym('gBattleResources'), disable: sym('gDisableStructs'),
    statuses3: sym('gStatuses3'), lastMoves: sym('gLastMoves'), chosenAction: sym('gChosenActionByBattler'),
    chosenMove: sym('gChosenMoveByBattler'), sides: sym('gSideStatuses'),
  };
}
export const CONST = {
  CHOOSEACTION: 18, CHOOSEMOVE: 20, CHOOSEPOKEMON: 22, TWORETURNVALUES: 33, CHOSENMONRETURNVALUE: 34,
  btTrainer: K.BT_TRAINER, badge8: K.FLAG_BADGE08_GET, inBattle: MAIN.inBattle, sb1Flags: K.SB1_FLAGS,
  optAt: OPTIONS.at, optKeep: OPTIONS.keep, optSet: OPTIONS.set, trBytes: TR.bytes, trItems: TR.items, trDouble: TR.double,
  trAi: TR.ai, trSize: TR.size, monBytes: 100, monHp: 0x56, monMaxHp: 0x58, bmBytes: 0x58, bmHp: 0x28, bmMoves: 0x0C, bmPP: 0x24,
  bmMaxHp: 0x2C, infoBytes: K.INFO_BYTES ?? 0x1C, infoExp: 9, species: SPECIES_COUNT, bsMovePos: 0x80, bsChosenItem: 0xC0,
  histItems: ENGINE === 'emerald' ? 0x48 : 0x24, frlg: ENGINE === 'frlg' ? 1 : 0,
};
export const luaTable = (o) => `{ ${Object.entries(o).map(([k, v]) => `${k} = ${typeof v === 'string' ? JSON.stringify(v) : v}`).join(', ')} }`;
export const luaPath = (p) => JSON.stringify(p.replace(/\\/g, '/'));

export function tuneLua() {
  const t = (process.env.COOP_X4_TUNE ?? '').split(';').map((x) => x.trim()).filter(Boolean);
  return t.map((x) => {
    const m = /^([A-Z_][A-Z0-9_]*(?:\.[A-Z_][A-Z0-9_]*)?)=(-?[0-9.]+|true|false)$/.exec(x);
    if (!m) throw new Error(`COOP_X4_TUNE: bad entry ${x}`);
    return `require("lib.aiplus_search").${m[1]} = ${m[2]}`;
  }).join('\n');
}

// COOP_T1_Q: the search mix of the singles hook (extreme-plus-singles-strength at q = 1 is the regression reading of the mix's code path); unset: no mix
export const T1_Q = process.env.COOP_T1_Q === undefined ? 'nil' : String(Number(process.env.COOP_T1_Q));
// COOP_T4_PROFILE: the search profile of the singles hook (lib/aiplus_search.lua M.profile); unset: base, today's search
export const T4_PROFILE = process.env.COOP_T4_PROFILE || '';
export function x2Lua() {
  return `
if not X2 then
X2 = {}
local M = X2
local AD = ${luaTable(addresses())}
local C = ${luaTable(CONST)}
package.path = ${luaPath(join(ROOT, 'lua'))} .. "/?.lua;" .. package.path
package.loaded["data.symbols"] = dofile(${luaPath(dataFile('symbols.lua'))})
package.loaded["data.stub"] = dofile(${luaPath(dataFile('stub.lua'))})
local stub = package.loaded["data.stub"]
local aiplus = require("lib.aiplus")
require("lib.aiplus_search") -- the hook's policy, loaded first so a syntax error shows here (and the affected map lists it)
${tuneLua()}
local hook = require("lib.aiplus_hook")
local tune = require("lib.tune")
local monlib = require("lib.mon")
local layout = monlib.layout(package.loaded["data.symbols"].const)
local r8, r16, r32 = function(a) return emu:read8(a) end, function(a) return emu:read16(a) end, function(a) return emu:read32(a) end
local w8, w16, w32 = function(a, v) emu:write8(a, v) end, function(a, v) emu:write16(a, v) end, function(a, v) emu:write32(a, v) end
local cart = emu.memory.cart0
local function rom8(a, v) cart:write8(a - AD.cart, v) end
local function rom16(a, v) cart:write16(a - AD.cart, v) end
local function rom32(a, v) cart:write32(a - AD.cart, v) end
-- the stub's code only (the damage oracle's entry lives in it): no hook site, no table; the ROM file is never touched
for i = 0, stub.size - 1 do rom8(stub.base + i, tonumber(stub.hex:sub(i * 2 + 1, i * 2 + 2), 16)) end
M.stub_ok = true
for i = 0, stub.size - 1 do if r8(stub.base + i) ~= tonumber(stub.hex:sub(i * 2 + 1, i * 2 + 2), 16) then M.stub_ok = false break end end
for i = 0, C.species - 1 do rom8(AD.species + i * C.infoBytes + C.infoExp, 0) end
M.orig = {}

local function trainer(t) return AD.trainers + t * C.trBytes end
local function bufA(b) return AD.bufA + b * 0x200 end
local function bufB(b) return AD.bufB + b * 0x200 end
local function ctrl(b) return AD.funcs + b * 4 end
local function note(k) M.S.notes[k] = (M.S.notes[k] or 0) + 1 end

-- pret's DestroyTask (the player's ChoosePokemon handler leaves a TaskDummy its party menu would have destroyed)
local function destroyTask(id)
  local t = AD.tasks + id * 0x28
  if id >= 16 or r8(t + 4) == 0 then return end
  w8(t + 4, 0)
  local prev, nxt = r8(t + 5), r8(t + 6)
  if prev == 0xFE then
    if nxt ~= 0xFF then w8(AD.tasks + nxt * 0x28 + 5, 0xFE) end
  elseif nxt == 0xFF then w8(AD.tasks + prev * 0x28 + 6, 0xFF)
  else w8(AD.tasks + prev * 0x28 + 6, nxt); w8(AD.tasks + nxt * 0x28 + 5, prev) end
end

local function firstAble(b)
  local party = (b % 2 == 0) and AD.playerParty or AD.enemyParty
  local cur = r16(AD.partyIdx + b * 2)
  for i = 0, 5 do
    local m = party + i * C.monBytes
    if i ~= cur and r16(m + C.monHp) > 0 and r16(m + C.monMaxHp) > 0 then return i end
  end
  return 6
end

local function answer(b, bytes, run)
  for i, v in ipairs(bytes) do w8(bufB(b) + i - 1, v) end
  w32(ctrl(b), run | 1)
  w32(AD.exec, r32(AD.exec) & ~(1 << b))
end

-- the player seat: "fixed" (the first selectable move, the first able mon) or "native" (the game's own AI on battler 0)
local function player(b)
  local S = M.S
  local bit = 1 << b
  local exec = r32(AD.exec)
  if S.sw then
    if exec & bit ~= 0 then return true end
    w32(ctrl(b), AD.playerRun | 1)
    if S.sw == C.CHOOSEPOKEMON and r8(bufB(b)) == C.CHOSENMONRETURNVALUE then
      local i = r8(bufB(b) + 1)
      local m = AD.playerParty + i * C.monBytes
      if i > 5 or i == r16(AD.partyIdx + b * 2) or r16(m + C.monHp) == 0 then w8(bufB(b) + 1, firstAble(b)); note("pickfix") end
    end
    S.sw = nil
    return false
  end
  if exec & bit == 0 then return false end
  local cmd = r8(bufA(b))
  if cmd ~= C.CHOOSEACTION and cmd ~= C.CHOOSEMOVE and cmd ~= C.CHOOSEPOKEMON then return false end
  if (r32(ctrl(b)) & ~1) == AD.playerRun then return true end
  if cmd == C.CHOOSEPOKEMON then
    for id = 0, 15 do
      local t = AD.tasks + id * 0x28
      if r8(t + 4) ~= 0 and not S.tasks[id] and r8(t + 7) == 0xFF then destroyTask(id); note("dummy") end
    end
    if S.player ~= "native" or C.frlg == 1 then answer(b, { C.CHOSENMONRETURNVALUE, firstAble(b), 0, 0, 0 }, AD.playerRun); return false end
  elseif S.player ~= "native" then
    if cmd == C.CHOOSEACTION then answer(b, { C.TWORETURNVALUES, 0, 0 }, AD.playerRun); return false end
    local m = AD.mons + b * C.bmBytes
    local slot = 0
    for s = 0, 3 do if r16(m + C.bmMoves + s * 2) ~= 0 and r8(m + C.bmPP + s) > 0 then slot = s; break end end
    answer(b, { C.TWORETURNVALUES, 10, slot, 1 }, AD.playerRun)
    return false
  end
  w32(ctrl(b), AD.opponentRun | 1)
  S.sw = cmd
  return true
end

function M.start(p)
  local tr = trainer(p.trainer)
  if M.orig[p.trainer] == nil then M.orig[p.trainer] = r32(tr + C.trAi) end
  M.S = { phase = "init", f = 0, turns = 0, trainer = p.trainer, maxf = p.maxf, player = p.player, mode = p.mode, force = p.force,
          notes = {}, tasks = {}, rb = { ok = 0, bad = 0, why = {} }, parkedOff = 0, items = p.items, err = nil }
  for i = 0, 3 do rom16(tr + C.trItems + i * 2, 0) end
  rom32(tr + C.trDouble, 0)
  rom32(tr + C.trAi, p.flags)
  local sb1, sb2 = r32(AD.sb1), r32(AD.sb2)
  local fa = sb1 + C.sb1Flags + (C.badge8 >> 3)
  w8(fa, r8(fa) | (1 << (C.badge8 & 7)))
  w16(sb2 + C.optAt, (r16(sb2 + C.optAt) & C.optKeep) | C.optSet)
  w16(AD.opponentA, p.trainer)
  w32(AD.typeFlags, C.btTrainer)
  w32(AD.rng, p.seed)
  w32(AD.saved, AD.ReturnToField)
  w8(AD.mstate, 0)
  w8(AD.mbits, r8(AD.mbits) & ~C.inBattle)
  w8(AD.comm, 0)
  w32(AD.cb2, AD.InitBattle)
  emu:clearKeys(0x3FF)
  M.H = nil
  if p.mode == "x2" then
    M.H = hook.new({ mem = aiplus.emu_mem(), addr = AD, engine = C.frlg == 1 and "frlg" or "emerald", force = p.force ~= "" and p.force or nil,
      timeout = p.timeout, mon_layout = layout, info_bytes = C.infoBytes,
      q = ${T1_Q}, profile = ${T4_PROFILE ? JSON.stringify(T4_PROFILE) : 'nil'}, draw = function(n, b, salt) return tune.u01(p.trainer, n, b, salt, p.seed) end })
  end
  return "ok"
end

-- what the engine did with the hook's answer, read when the selection ends
local function readback(H)
  local S, d = M.S, H.chosen
  if not d then return end
  local act = r8(AD.chosenAction + 1)
  local bs = r32(AD.bstruct)
  local ok, why = true, nil
  if d.kind == "move" then
    local pos, mv = r8(bs + C.bsMovePos + 1), r16(AD.chosenMove + 2)
    local want = r16(AD.mons + C.bmBytes + C.bmMoves + d.slot * 2)
    ok = act == 0 and pos == d.slot and mv == want
    why = string.format("move slot %d: action %d pos %d move %d want %d", d.slot, act, pos, mv, want)
    note("move")
  elseif d.kind == "switch" then
    ok = act == 2
    -- read back by the first party index the battler takes after the answer: the switched-in mon can faint in the same turn,
    -- and by the next turn the index is its replacement's
    S.swWant, S.swFrom, S.swSeen = d.idx, r16(AD.partyIdx + 2), nil
    why = "switch: action " .. act
    note("switch")
  elseif d.kind == "item" then
    ok = act == 1 and r16(bs + C.bsChosenItem) == d.id
    S.itemWant = d.id
    why = string.format("item %d: action %d chosen %d", d.id, act, r16(bs + C.bsChosenItem))
    note("item")
  end
  if ok then S.rb.ok = S.rb.ok + 1 else S.rb.bad = S.rb.bad + 1; S.rb.why[#S.rb.why + 1] = why end
  H.chosen = nil
end

callbacks:add("frame", function()
  local S = M.S
  if not S or S.phase == "done" then return end
  S.f = S.f + 1
  local H = M.H
  local function finish(res)
    S.phase, S.res = "done", res
    if H then H:release() end
    emu:clearKeys(1)
  end
  if S.f > S.maxf then return finish("timeout") end
  if S.phase == "init" then
    -- the arena's gate (harness/arena.mjs): CB2_InitBattleInternal is over AND CB2_HandleStartBattle ran its first state
    -- (gBattleCommunication[MULTIUSE_STATE] 0 -> 1). One frame earlier the long first call has a player mon decrypted in place by
    -- AdjustFriendship, the copy lands under it and it is encrypted again over the copy: a Bad Egg (FireRed seed 4315, battle 191)
    if (r32(AD.cb2) & ~1) ~= (AD.InitBattle & ~1) and r8(AD.mbits) & C.inBattle ~= 0 and r8(AD.comm) ~= 0 then
      local n = r8(trainer(S.trainer) + C.trSize)
      for i = 0, 6 * C.monBytes - 4, 4 do w32(AD.playerParty + i, r32(AD.enemyParty + i)) end
      w8(AD.playerCount, math.min(n, 6))
      S.phase = "battle"
    end
    return
  end
  if S.items and not S.itemsSet then
    local res = r32(AD.resources)
    local hist = res ~= 0 and r32(res + 0x18) or 0
    if hist ~= 0 and (r32(AD.mainFunc) & ~1) == AD.turnSel then w16(hist + C.histItems, S.items); S.itemsSet = true end
  end
  local out = r8(AD.outcome)
  if out ~= 0 then return finish(tostring(out)) end
  local mf = r32(AD.mainFunc) & ~1
  if mf == AD.turnSel and S.lastmf ~= mf then
    S.turns, S.turnF = S.turns + 1, S.f
    if S.swWant then
      local seen = S.swSeen or r16(AD.partyIdx + 2)
      if seen == S.swWant then S.rb.ok = S.rb.ok + 1 else S.rb.bad = S.rb.bad + 1; S.rb.why[#S.rb.why + 1] = "switched to " .. seen .. " not " .. S.swWant end
      S.swWant, S.swSeen = nil, nil
    end
    if S.itemWant then
      -- the item goes before any move: the HP was full at some frame of that turn
      if S.itemWant == 19 and not S.healed then
        S.rb.bad = S.rb.bad + 1; S.rb.why[#S.rb.why + 1] = "Full Restore did not heal"
      else S.rb.ok = S.rb.ok + 1 end
      S.itemWant, S.healed = nil, nil
    end
  end
  if H and S.lastmf == AD.turnSel and mf ~= AD.turnSel then readback(H) end
  if S.swWant and not S.swSeen and mf ~= AD.turnSel and r16(AD.partyIdx + 2) ~= S.swFrom then S.swSeen = r16(AD.partyIdx + 2) end
  if S.itemWant and mf ~= AD.turnSel then
    local m = AD.mons + C.bmBytes
    if r16(m + C.bmHp) == r16(m + C.bmMaxHp) then S.healed = true end
  end
  S.lastmf = mf
  local busy = player(0)
  if H then
    local ok, err = pcall(H.frame, H)
    if not ok then S.err = tostring(err); H:release(); M.H = nil end
    if H.lastpick ~= #H.log then
      for i = (H.lastpick or 0) + 1, #H.log do
        local e = H.log[i]
        if e.kind == "pick" and e.replacing then S.pickWant = e.idx end
      end
      H.lastpick = #H.log
    end
  elseif mf == AD.turnSel and (r32(ctrl(1)) & ~1) == AD.dummy then
    -- the window the hook parks in (the game itself sets BattleControllerDummy only as a battle ends)
    S.parkedOff = S.parkedOff + 1
  end
  if S.pickWant and r16(AD.partyIdx + 2) == S.pickWant and r16(AD.mons + C.bmBytes + C.bmHp) > 0 then
    S.rb.ok = S.rb.ok + 1; note("pick"); S.pickWant = nil
  end
  if busy or S.f % 6 ~= 0 then emu:clearKeys(1) else emu:addKeys(1) end
  for id = 0, 15 do S.tasks[id] = r8(AD.tasks + id * 0x28 + 4) ~= 0 end
end)

function M.status()
  local S = M.S
  if not S then return "idle" end
  if S.phase ~= "done" then return "run " .. S.f end
  local n = {}
  for k, v in pairs(S.notes) do n[#n + 1] = k .. "=" .. v end
  table.sort(n)
  local H = S.mode == "x2" and M.H or nil
  local st = H and H.stats or { answered = 0, fallback = 0, lent = 0, waits = {}, ms = {} }
  local wmax, msmax, mssum = 0, 0, 0
  for _, w in ipairs(st.waits) do if w > wmax then wmax = w end end
  for _, x in ipairs(st.ms) do if x > msmax then msmax = x end; mssum = mssum + x end
  local fb = {}
  if H then
    local count, order = {}, {}
    for _, e in ipairs(H.log) do
      if e.kind == "fallback" then
        local w = (e.why or "?"):gsub("^(error: ).*: ", "%1"):gsub("[ ,;|=]", "_")
        if not count[w] then order[#order + 1] = w end
        count[w] = (count[w] or 0) + 1
      end
    end
    for _, w in ipairs(order) do fb[#fb + 1] = w .. "x" .. count[w] end
  end
  return table.concat({ "done", S.res, S.turns, S.f, st.answered, st.fallback, st.lent, S.rb.ok, S.rb.bad, wmax,
    string.format("%.2f", msmax), #st.ms, string.format("%.2f", mssum), S.parkedOff, M.stub_ok and 1 or 0,
    table.concat(n, ","), table.concat(fb, ","), (table.concat(S.rb.why, ";"):gsub(" ", "_")), (tostring(S.err or ""):gsub(" ", "_")), S.f - (S.turnF or 0) }, " ")
end
end
return "ok"`;
}

export const OUTCOME = { 1: 'won', 2: 'lost', 3: 'drew' };

// the doubles team as x0's arena opts.lua body: the stub's code into the ROM copy, a team per battle, its counts into
// the arena's battle notes (x3ans answers, x3fb fallbacks, x3fb_<kind> by kind, x3plan / x3wait the most frames to the joint plan /
// to an answer; in doubles every answer is a move)
// the search seat of the retune: `q` (0..1) is the share of decisions the hook takes (the rest are the native AI's, drawn by
// lib/tune.lua's hash), `profile` the search profile it carries; `single` runs the singles hook (battler 1) instead of the doubles
// team, so the same code serves both arena modes. q undefined: every decision, as before.
// why: the fallbacks' whole reasons into the notes (x3fd_<reason>); diag: the effects of the status moves the singles search left to
// the native AI (x3ue_<effect>: "unmodelled" ones, x3un_<effect>: those of a battler with no damaging move), counted per battle. Neither
// changes a decision or a frame (no work unit is counted)
const DIAG_LUA = `
do
  local search = require("lib.aiplus_search")
  local rank = search.rank_moves
  X3D.diag = {}
  search.rank_moves = function(S)
    local out, um = rank(S)
    local hit = false
    for _, m in ipairs(out) do if not m.status then hit = true end end
    for s = 0, 3 do
      local c = S.us.moves and S.us.moves[s]
      if c and c.move ~= 0 and c.legal ~= false and not c.calc and not search.FIXED[c.effect or 0] then
        local u2, t2 = search.effect(S, c)
        if not u2 and t2 == "unmodelled" then
          local k = (hit and "x" or "n") .. (c.effect or 0)
          X3D.diag[k] = (X3D.diag[k] or 0) + 1
        end
      end
    end
    return out, um
  end
end
`;
export function x3DoublesLua({ force = '', timeout = 0, q, profile, single = false, why = false, diag = false } = {}) {
  return `
local AD = ${luaTable(addresses())}
local C = ${luaTable(CONST)}
package.path = ${luaPath(join(ROOT, 'lua'))} .. "/?.lua;" .. package.path
package.loaded["data.symbols"] = dofile(${luaPath(dataFile('symbols.lua'))})
-- the active ROM's stub for require("data.stub") too (the oracle's entry): the default path is Emerald's, and on FireRed the
-- oracle would point gMain.callback1 into the wrong code and turn selection would never come (extreme-plus-hook bpre doubles rows)
package.loaded["data.stub"] = dofile(${luaPath(dataFile('stub.lua'))})
local stub = package.loaded["data.stub"]
local aiplus = require("lib.aiplus")
local hook = require("lib.aiplus_hook")
local tune = require("lib.tune")
${tuneLua()}
local monlib = require("lib.mon")
local layout = monlib.layout(package.loaded["data.symbols"].const)
local cart = emu.memory.cart0
for i = 0, stub.size - 1 do cart:write8(stub.base + i - AD.cart, tonumber(stub.hex:sub(i * 2 + 1, i * 2 + 2), 16)) end
X3D = { force = ${JSON.stringify(force)}, timeout = ${timeout}, q = ${q === undefined ? 'nil' : Number(q)}, profile = ${profile ? JSON.stringify(profile) : 'nil'}, single = ${single ? 'true' : 'false'}, why = ${why ? 'true' : 'false'} }
${diag ? DIAG_LUA : ''}
local prev = ARENA.hook
ARENA.hook = function(S, ...)
  if prev then prev(S, ...) end
  if X3D.S ~= S then
    X3D.S = S
    if X3D.diag then X3D.diag = {} end
    local o = { mem = aiplus.emu_mem(), addr = AD, engine = C.frlg == 1 and "frlg" or "emerald", mon_layout = layout,
      info_bytes = C.infoBytes, force = X3D.force ~= "" and X3D.force or nil, timeout = X3D.timeout > 0 and X3D.timeout or nil,
      q = X3D.q, profile = X3D.profile, draw = function(n, b, salt) return tune.u01(S.trainer, n, b, salt, S.seed) end }
    if X3D.single then
      o.battler = 1
      X3D.team = hook.new(o)
      X3D.team.hooks = { [1] = X3D.team }
    else
      X3D.team = hook.team(o)
    end
  end
  local T = X3D.team
  local ok, err = pcall(T.frame, T)
  if not ok then S.notes.x3err = 1; X3D.err = tostring(err) end
  local ans, fb, wait, rok, rbad = 0, 0, 0, 0, 0
  for k in pairs(S.notes) do if k:sub(1, 5) == "x3fb_" or k:sub(1, 5) == "x3fd_" then S.notes[k] = nil end end
  for _, h in pairs(T.hooks) do
    ans, fb = ans + h.stats.answered, fb + h.stats.fallback
    rok, rbad = rok + (h.stats.rep_ok or 0), rbad + (h.stats.rep_bad or 0)
    for _, w in ipairs(h.stats.waits) do if w > wait then wait = w end end
    for k, v in pairs(h.stats.why) do S.notes["x3fb_" .. k] = (S.notes["x3fb_" .. k] or 0) + v end
    -- the whole reasons (x3fd_)
    if X3D.why then for k, v in pairs(h.stats.whyd or {}) do S.notes["x3fd_" .. k] = (S.notes["x3fd_" .. k] or 0) + v end end
  end
  if X3D.diag then for k, v in pairs(X3D.diag) do S.notes["x3ue_" .. k] = v end end
  if X3D.single then
    -- the singles hook's frames to plan too (each decision's, from its CHOOSEACTION's park to the whole search)
    local plan = 0
    for _, f in ipairs(T.stats.plan_frames) do if f > plan then plan = f end end
    S.notes.x3ans, S.notes.x3fb, S.notes.x3wait, S.notes.x3plan = ans, fb, wait, plan
    return
  end
  local plan = 0
  for _, f in ipairs(T.stats.plan_frames) do if f > plan then plan = f end end
  S.notes.x3ans, S.notes.x3fb, S.notes.x3wait, S.notes.x3plan = ans, fb, wait, plan
  -- the team's replacements, read back: the mon that came in is the one answered
  if rok + rbad > 0 then S.notes.x4rep, S.notes.x4repbad = rok, rbad end
  -- the joint plan's host time: the most and the sum over the battle's plans (ms, two decimals)
  local msmax, mssum = 0, 0
  for _, v in ipairs(T.stats.ms) do mssum = mssum + v; if v > msmax then msmax = v end end
  if #T.stats.ms > 0 then S.notes.x4msmax, S.notes.x4mssum, S.notes.x4plans = string.format("%.2f", msmax), string.format("%.2f", mssum), #T.stats.ms end
end
return "ok"`;
}

// the arena's battle notes as numbers
export const notesOf = (s) => Object.fromEntries((s || '').split(',').filter(Boolean).map((x) => { const [k, v] = x.split('='); return [k, Number(v)]; }));

export async function startEmu(name) {
  const e = await Emu.start({ name });
  const ok = await e.lua(x2Lua());
  if (ok !== 'ok') throw new Error(`X2 Lua did not install: ${ok}`);
  return e;
}

// One battle. mode 'x2' (the hook on battler 1) | 'native'; player 'fixed' | 'native'; force '' | 'error' | 'timeout' | 'illegal'
// | 'switch' | 'item'. Returns { res (the player's outcome), turns, frames, answered, fallback, lent, rbOk, rbBad, waitMax, msMax,
// searches, msSum, parkedOff, stubOk, notes, fallbacks, rbWhy, err, sinceTurn (frames since the last turn began: a battle that
// timed out still moving has a small one, a softlock a large one) }
export async function battle(e, { state, trainer, seed, mode = 'x2', player = 'fixed', force = '', flags = EXTREME, maxFrames = 60000, timeout, items = 0 }) {
  await e.load(state);
  const p = { trainer, seed: seed >>> 0, maxf: maxFrames, mode, player, force, flags };
  // the hook's own timeout (aiplus_hook M.TIMEOUT 30 singles, M.TIMEOUT_DOUBLES 40) unless a caller passes one on purpose
  if (timeout !== undefined) p.timeout = timeout;
  if (items) p.items = items;
  const ok = await e.lua(`return X2.start(${luaTable(p)})`);
  if (ok !== 'ok') throw new Error(`X2.start: ${ok}`);
  for (;;) {
    await e.frames(1200);
    if (e.crashed) return { res: 'crash' };
    const s = await e.lua('return X2.status()');
    if (s.startsWith('done ')) {
      const f = s.split(' ');
      return { res: OUTCOME[f[1]] ?? f[1], turns: +f[2], frames: +f[3], answered: +f[4], fallback: +f[5], lent: +f[6], rbOk: +f[7], rbBad: +f[8],
        waitMax: +f[9], msMax: +f[10], searches: +f[11], msSum: +f[12], parkedOff: +f[13], stubOk: f[14] === '1', notes: f[15] ?? '',
        fallbacks: f[16] ?? '', rbWhy: f[17] ?? '', err: f[18] ?? '', sinceTurn: +(f[19] ?? 0) };
    }
  }
}

// The ROM's trainers with a party, read once: { id, size }
export async function trainers(e) {
  const raw = await e.rr(sym('gTrainers'), TRAINER_COUNT * TR.bytes);
  const out = [];
  for (let t = 1; t < TRAINER_COUNT; t++) {
    const o = t * TR.bytes, party = raw.readUInt32LE(o + TR.party), size = raw[o + TR.size];
    if (size >= 1 && size <= 6 && (party >>> 24) === (CART >>> 24)) out.push({ id: t, size });
  }
  return out;
}

// a small seeded generator (mulberry32)
export function rng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6D2B79F5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const line = (b) => `${b.res} in ${b.turns} turns (${b.frames} frames); answered ${b.answered}, fallback ${b.fallback}, lent ${b.lent}; read back ${b.rbOk} ok ${b.rbBad} bad; wait max ${b.waitMax} frames; search max ${b.msMax} ms over ${b.searches}${b.notes ? `; ${b.notes}` : ''}${b.fallbacks ? `; fallbacks ${b.fallbacks}` : ''}${b.rbWhy ? `; ${b.rbWhy}` : ''}${b.err ? `; ERR ${b.err}` : ''}`;

export default async function (t, states) {
  const e = await startEmu('extreme-plus-hook');
  try {
    t.check('the stub\'s code is in the ROM copy (the oracle\'s entry)', await e.lua('return tostring(X2.stub_ok)') === 'true');
    const table = await trainers(e);
    const r = rng(314);
    // multi-mon trainers: switches and replacements happen
    const multi = table.filter((x) => x.size >= 3);
    const pick = () => multi[Math.floor(r() * multi.length)].id;
    const done = (b) => b.res === 'won' || b.res === 'lost' || b.res === 'drew';

    // (1) switch on. 120000 frames, as the Bad Egg case below: on bpee pick 4 (trainer 798, seed 1915702893) is a PP-stall
    // mirror (Rest cycles, Double Team to +6, every PP run out, then Struggle) that the native AI alone ends at 130 turns and 59135
    // frames, 98.6 % of the old 60000 cap; with the hook it ends at 155 turns, 72744 frames. Not a hook loop: every answer read back
    //
    let answered = 0, rbOk = 0, rbBad = 0, waitMax = 0, msMax = 0, ms = 0, searches = 0, moves = 0, picks = 0, ended = 0, runs = 0;
    for (let i = 0; i < 6; i++) {
      const trainer = pick(), seed = Math.floor(r() * 2 ** 32);
      const b = await battle(e, { state: states.littleroot, trainer, seed, mode: 'x2', player: i % 2 ? 'native' : 'fixed', maxFrames: 120000 });
      t.note(`on, trainer ${trainer} (${i % 2 ? 'native' : 'fixed'} player): ${line(b)}`);
      runs++; if (done(b)) ended++;
      answered += b.answered; rbOk += b.rbOk; rbBad += b.rbBad; waitMax = Math.max(waitMax, b.waitMax); msMax = Math.max(msMax, b.msMax);
      ms += b.msSum; searches += b.searches;
      moves += Number(/move=(\d+)/.exec(b.notes)?.[1] ?? 0); picks += Number(/pick=(\d+)/.exec(b.notes)?.[1] ?? 0);
      if (b.err) t.check(`on, trainer ${trainer}: no error in the hook`, false, b.err);
    }
    t.check('switch on: every battle ends', ended === runs, `${ended}/${runs}`);
    t.check('switch on: the hook answered moves and replacements', answered > 0 && moves > 0 && picks > 0, `answered ${answered}, moves ${moves}, replacements ${picks}`);
    t.check('switch on: every answer is the choice the engine executed (read back)', rbBad === 0 && rbOk >= answered, `${rbOk} ok, ${rbBad} bad`);
    t.note(`cost: an answer waited at most ${waitMax} frames after the CHOOSEACTION; the search took ${(ms / Math.max(1, searches)).toFixed(2)} ms on average, ${msMax.toFixed(2)} ms at most (host time, ${searches} searches)`);

    // the plumbing of a switch and of an item use, forced once per battle
    for (const force of ['switch', 'item']) {
      const trainer = pick(), seed = Math.floor(r() * 2 ** 32);
      const b = await battle(e, { state: states.littleroot, trainer, seed, mode: 'x2', force, items: force === 'item' ? 19 : 0 });
      t.note(`forced ${force}, trainer ${trainer}: ${line(b)}`);
      const n = Number(new RegExp(`${force}=(\\d+)`).exec(b.notes)?.[1] ?? 0);
      t.check(`forced ${force}: executed as answered (read back) and the battle ends`, n >= 1 && b.rbBad === 0 && done(b), line(b));
    }

    // (2) forced faults
    for (const force of ['error', 'timeout', 'illegal']) {
      const trainer = pick(), seed = Math.floor(r() * 2 ** 32);
      const b = await battle(e, { state: states.littleroot, trainer, seed, mode: 'x2', force });
      t.note(`forced ${force}, trainer ${trainer}: ${line(b)}`);
      const fbs = b.fallbacks.split(',').filter(Boolean);
      // the move choices all fall back; a replacement is still ours under 'timeout' and 'illegal' (it needs no oracle)
      t.check(`forced ${force}: every fallback is the forced fault, nothing executed differs from what was answered, the battle ends`,
        done(b) && fbs.length > 0 && fbs.every((x) => x.startsWith(force)) && b.rbBad === 0 && !/move=/.test(b.notes), line(b));
    }

    // (D) doubles: the team answers both AI battlers; forced faults fall back for both, no softlock
    {
      const dseed = 3140;
      for (const force of ['', 'error', 'timeout']) {
        const r = await arena({ state: states.littleroot, mode: 'doubles', n: 2, seed: dseed, maxParty: 4, enemy: { flags: EXTREME },
          player: { flags: EXTREME }, lua: x3DoublesLua({ force }), name: `extreme-plus-hook-d${force || 'on'}` });
        const ns = r.results.map((x) => notesOf(x.notes));
        const ended = r.results.filter((x) => done(x)).length;
        const sum = (k) => ns.reduce((s, x) => s + (x[k] || 0), 0);
        t.note(`doubles ${force || 'on'}: ${r.results.map((x) => `trainer ${x.trainer} ${x.res} in ${x.turns} turns (${x.notes})`).join('; ')}`);
        if (!force) {
          // and every replacement the team chose after a knock-out is the mon that came in (read back by the hook)
          t.check('doubles on: both battles end, the team answered moves for its two battlers, no hook error, its replacements read back',
            ended === r.n && sum('x3ans') > 0 && sum('x3err') === 0 && sum('x4repbad') === 0,
            `${ended}/${r.n} ended, ${sum('x3ans')} moves, plan at most ${Math.max(...ns.map((x) => x.x3plan || 0))} frames, replacements ${sum('x4rep')} ok ${sum('x4repbad')} bad`);
        } else {
          t.check(`doubles forced ${force}: every move choice falls back to the native AI, both battles end`,
            ended === r.n && sum('x3ans') === 0 && sum(`x3fb_${force}`) > 0 && sum('x3fb') === sum(`x3fb_${force}`) && sum('x3err') === 0,
            `${ended}/${r.n} ended, ${sum('x3fb')} fallbacks (${sum(`x3fb_${force}`)} ${force}), ${sum('x3ans')} moves`);
        }
      }
    }

    // (3) switch off: the same first battle without the hook
    {
      const r0 = rng(314);
      const trainer = multi[Math.floor(r0() * multi.length)].id, seed = Math.floor(r0() * 2 ** 32);
      const b = await battle(e, { state: states.littleroot, trainer, seed, mode: 'native', player: 'fixed' });
      t.note(`off, trainer ${trainer}: ${line(b)}`);
      t.check('switch off: the battle ends, the AI battler\'s controller is never parked', done(b) && b.parkedOff === 0, line(b));
      // main as this branch left it (the merge base): another lane's later stub change is not this hook's
      const base = execFileSync('git', ['merge-base', 'HEAD', 'main'], { cwd: ROOT, encoding: 'utf8' }).trim();
      const same = ['lua/data/stub.lua', 'lua/data/bpre/stub.lua', 'patches/oracle.c', 'patches/coop.c'].every((f) => {
        const mainText = execFileSync('git', ['show', `${base}:${f}`], { cwd: ROOT, encoding: 'utf8', maxBuffer: 1 << 26 });
        return mainText === readFileSync(join(ROOT, f), 'utf8');
      });
      t.check('switch off: the stub files are byte for byte main\'s (the hook is Lua only)', same);
    }
    // (4) the mirror party is copied at the arena's gate: FireRed seed 4315, battle 191 (extreme-plus-singles-strength's generator: trainer 350, game seed
    // 3593232634) made a Bad Egg when the copy came one frame early and the host crashed ("Jumped to invalid address"); with the gate both
    // seats play it to an end. Run in its own emulator: a host crash must not take the rows above with it.
    if (ENGINE === 'frlg') {
      for (const player of ['native', 'fixed']) {
        const e2 = await startEmu(`extreme-plus-hook-egg-${player}`);
        try {
          const b = await battle(e2, { state: states.littleroot, trainer: 350, seed: 3593232634, mode: 'native', player, flags: EXTREME, maxFrames: 120000 });
          t.note(`Bad Egg case (trainer 350, game seed 3593232634, ${player} player): ${b.res}${b.turns !== undefined ? ` in ${b.turns} turns` : ''}${e2.crashed ? ', host crashed' : ''}`);
          t.check(`the party copy waits for the battle's first state: FireRed trainer 350 (seed 4315, battle 191) plays to an end (${player} player)`,
            !e2.crashed && done(b), `${b.res}`);
        } finally { await e2.close().catch(() => {}); }
      }
    }
  } finally {
    await e.close();
  }
}
