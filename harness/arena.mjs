// SPDX-License-Identifier: GPL-3.0-or-later

// The bench arena: seeded AI-vs-AI trainer battles on a vanilla Gen 3 engine
// (Emerald bpee, FireRed bpre), singles or doubles, with a win-rate report. Difficulty levels are measured by playing an enemy AI against a
// fixed player policy with it (the ai-levels-per-engine scenario reuses it). Bench only: one windowless emulator, no client, no network; nothing here
// is ever loaded in play.
//
//   import { arena } from '../arena.mjs';
//   const r = await arena({ state: states.littleroot, mode: 'singles', n: 40, seed: 7, enemy: { flags: 0x107 }, player: { flags: 'original' } });
//   r = { engine, mode, n, wins, losses, draws, timeouts, crashes, turns: { mean, max }, frames, results: [...], sig, ci }
//
// How a battle is played (the notes have the reasons):
// - From an overworld state, Lua starts a trainer battle the way the battle-start task ends it (gTrainerBattleOpponent_A,
//   gBattleTypeFlags, gMain.callback2 = CB2_InitBattle). The trainer is drawn by the seeded generator `pick` (default: any trainer
//   of the ROM's table with a fitting party), the game's RNG is seeded from the same stream: a seed replays the same battles.
// - Parties: the player side gets a copy of the enemy's party the frame it is built (mirror match, the default), or the party of
//   another trainer (`player.trainer`), built once by the same path and kept. Badge 8 is set (traded mons obey), the trainer's
//   items are zeroed (the player side has none) and every species' EXP yield is 0 (no level-up or move-learn prompts).
// - The enemy side is the game's own opponent controller; its AI flags are written into the trainer's ROM record
//   (`enemy.flags`: a number, or 'original' = the record's own).
// - The player side is the same native AI with its own flags: when the player controller waits in a choice (action, move,
//   replacement) Lua hands that one command to the opponent controller (gBattlerControllerFuncs[b] = OpponentBufferRunCommand),
//   with the player's flags in the ROM record for that frame only, and gives the battler back to the player controller after.
//   Emerald's switch AI is side-aware: the player gets native action, move and replacement choice. FireRed's switch and
//   replacement AI read the enemy party whatever the side, so on FireRed both sides use the fixed policy `switching: 'off'`:
//   always fight, replace with the first able mon in party order (the default there; Emerald defaults to 'native').
// - The engine is driven by A presses between choices; a battle ends at gBattleOutcome != 0, or is a timeout after `maxFrames`.
// Every address comes from sym() / A / K (harness/lib/addr.mjs): none is written here.
import { readFileSync, existsSync } from 'node:fs';
import { Emu, ROM, PATCH } from './lib/emu.mjs';
import { gameImage } from './lib/patch.mjs';
import { sym, fn, A, K, REC, dataFile, flagId } from './lib/addr.mjs';
import { tuneSeatLua, TUNE_SYMBOLS } from './lib/tune-lua.mjs';

// ---- wall-clock limits (the 2026-12 stability audit: ai-levels-per-engine and difficulty-ladder on Radical Red ran for hours and were killed by hand, so nobody knew
// whether the game or the scenario was stuck). The frame limit `maxFrames` does not bound real time on a loaded machine, so two clocks
// do, both off when unset:
//   ARENA_RUN_SECS     the whole process (one scenario run): no battle starts after RUN_START + this, whatever the arm; an arm cut short
//                      has n < N, which the scenarios already report as a failed check, and the run says so once
//   ARENA_BATTLE_SECS  one battle: a battle that has not ended by then is a 'timeout' with the note `wallclock`, and the notes carry the
//                      frames it got through (a game that stopped drawing frames never answers, see battle(): `hang`)
const RUN_START = Date.now();
const envSecs = (k) => { const v = Number(process.env[k]); return v > 0 ? v : 0; };
const RUN_SECS = envSecs('ARENA_RUN_SECS'), BATTLE_SECS = envSecs('ARENA_BATTLE_SECS');
let runLimitSaid = false;
export const runDeadline = () => (RUN_SECS ? RUN_START + RUN_SECS * 1000 : 0);

// ---- the engine of the active ROM
export const ENGINE = REC.engine ?? (REC.gameCode.startsWith('BPE') ? 'emerald' : 'frlg');
const TWEAKS = existsSync(dataFile('tweaks.lua')) && dataFile('tweaks.lua').includes(`/${REC.dir}/`) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
const countOf = (key, dflt) => Number(new RegExp(`counts = \\{[^}]*\\b${key} = (\\d+)`).exec(TWEAKS)?.[1] ?? dflt);
// Emerald's own table sizes (lib/tweaks.lua uses the same defaults); another game's come from its generated tweaks.lua
export const TRAINER_COUNT = countOf('trainers', 855);
const SPECIES_COUNT = Number(/\bspecies = (\d+)/.exec(TWEAKS)?.[1] ?? 412);
// a CFRU game (lib/tweaks.lua: X.refuse in its generated tweaks.lua): its own battle engine on FireRed's
export const CFRU = /\brefuse = true\b/.test(TWEAKS);
// pret's SaveBlock2: playerName at 0 (7 bytes and EOS), playerTrainerId at +0xA (both games)
const SB2_ID = 0xA;
// A CFRU game whose GetAIFlags ignores the trainer table in trainer battles (Radical Red): its generated tweaks.lua lists the
// branch that takes the fixed flags as an `add` site under the rule key ai_table; the arena applies it in the ROM copy for the whole run
// (as lib/tweaks.lua does while an AI level is not original), so the flags the arena writes are the ones in force
export const AI_TABLE_SITES = [...TWEAKS.matchAll(/\{ (0x[0-9A-Fa-f]+), (0x[0-9A-Fa-f]+), "ai_table", \{ on = (0x[0-9A-Fa-f]+) \} \}/g)]
  .map((m) => ({ at: Number(m[1]), orig: Number(m[2]), on: Number(m[3]) }));

// pret's struct layouts shared by Emerald and FireRed (include/data.h struct Trainer, include/pokemon.h, include/main.h)
const TR = { bytes: 40, items: 0x10, double: 0x18, ai: 0x1C, size: 0x20, party: 0x24 };
const MON = { bytes: 100, hp: 0x56, maxHp: 0x58 };
const BMON = { bytes: K.BM_BYTES ?? 0x58, hp: K.BM_HP ?? 0x28 };
const SPECIES_INFO = { bytes: K.INFO_BYTES ?? 0x1C, expYield: 9 };
const MOVE = { bytes: 12, target: 6 };
const MAIN = { cb2: 4, saved: 8, state: 0x438, bits: 0x439, inBattle: 2 }; // gMain.inBattle: bit 1 of the byte after state (pret main.h, both games)
// include/battle_controllers.h (the same order on both games) and include/constants/battle.h
const CMD = { CHOOSEACTION: 18, CHOOSEMOVE: 20, CHOOSEPOKEMON: 22, TWORETURNVALUES: 33, CHOSENMONRETURNVALUE: 34 };
// HandleTurnActionSelectionState's battler states: WAIT_ACTION_CHOSEN is two before CONFIRMED_STANDBY on both games (Emerald has
// STATE_TURN_START_RECORD first, so its numbers are one higher than FireRed's)
const STATE = { standby: K.STATE_WAIT_ACTION_CONFIRMED_STANDBY, confirmed: K.STATE_WAIT_ACTION_CONFIRMED };
STATE.chosen = STATE.standby - 2;
// gSaveBlock2's options word (+0x14): optionsTextSpeed:3 (2 = fast), ..., optionsBattleStyle bit 9 (1 = SET), optionsBattleSceneOff bit 10
const OPTIONS = { at: 0x14, keep: ~0x7 & 0xFFFF, set: 2 | (1 << 9) | (1 << 10) };
export const OUTCOME = { 1: 'won', 2: 'lost', 3: 'drew' };
// the top byte of any ROM symbol is the cartridge's (GBA hardware); the ROM copy is written through emu.memory.cart0 by offset
const CART = (sym('gTrainers') >>> 24) << 24;

// The addresses the Lua side needs, by pret name (no literal)
function addresses() {
  const main = sym('gMain');
  return {
    cart: CART,
    cb2: main + MAIN.cb2, saved: main + MAIN.saved, mstate: main + MAIN.state, mbits: main + MAIN.bits,
    InitBattle: fn('CB2_InitBattle'), ReturnToField: fn('CB2_ReturnToField'),
    trainers: sym('gTrainers'), opponentA: sym('gTrainerBattleOpponent_A'), typeFlags: sym('gBattleTypeFlags'),
    sb1: sym('gSaveBlock1Ptr'), sb2: sym('gSaveBlock2Ptr'), rng: sym('gRngValue'),
    enemyParty: sym('gEnemyParty'), playerParty: sym('gPlayerParty'), playerCount: sym('gPlayerPartyCount'),
    speciesInfo: A.gSpeciesInfo ?? sym('gSpeciesInfo'), moves: sym('gBattleMoves'),
    outcome: sym('gBattleOutcome'), mainFunc: sym('gBattleMainFunc'), turnSel: sym('HandleTurnActionSelectionState'),
    exec: sym('gBattleControllerExecFlags'), funcs: sym('gBattlerControllerFuncs'), comm: sym('gBattleCommunication'),
    bufA: sym('gBattleBufferA'), bufB: sym('gBattleBufferB'), absent: sym('gAbsentBattlerFlags'),
    partyIdx: sym('gBattlerPartyIndexes'), mons: sym('gBattleMons'),
    playerRun: sym('PlayerBufferRunCommand'), opponentRun: sym('OpponentBufferRunCommand'), dummy: sym('BattleControllerDummy'),
    tasks: sym('gTasks'), aiFix: frlgTargetSite() ?? 0,
    aiTable: AI_TABLE_SITES[0]?.at ?? 0, aiTableOrig: AI_TABLE_SITES[0]?.orig ?? 0, aiTableOn: AI_TABLE_SITES[0]?.on ?? 0,
    // what the per-seat knobs' legality check reads, where the game's symbols have it (the bench's tune seats need all four)
    ...Object.fromEntries(Object.entries(TUNE_SYMBOLS).filter(([, name]) => A[name] !== undefined).map(([k, name]) => [k, A[name]])),
  };
}

// FireRed's BattleAI_SetupAIData draws a doubles target as `Random() & BIT_FLANK`: always a player battler, whoever chooses, so a
// player battler's AI would weigh its moves against itself or its partner. For a player battler's move choice only, two halfwords
// of that draw become "adds r2,r0,#1 ... strb r2,[r4]" (an enemy battler, 1 or 3; the absent-flank flip after it is kept) and are
// put back right after. The site is found by its code in the ROM image (the one place with this sequence), never by an offset:
//   movs r3,#2 / ands r0,r3 / strb r0,[r4] / ldr r0,=gAbsentBattlerFlags / ldrb r1,[r0] / ldrb r2,[r4]
let fixSite;
export function frlgTargetSite() {
  if (fixSite !== undefined) return fixSite;
  fixSite = null;
  if (ENGINE !== 'frlg' || !existsSync(ROM)) return fixSite;
  const img = PATCH ? gameImage(ROM, PATCH) : readFileSync(ROM);
  const hits = [];
  for (let o = 0; o + 12 <= img.length; o += 2) {
    if (img.readUInt16LE(o) === 0x2302 && img.readUInt16LE(o + 2) === 0x4018 && img.readUInt16LE(o + 4) === 0x7020
      && (img.readUInt16LE(o + 6) & 0xFF00) === 0x4800 && img.readUInt16LE(o + 8) === 0x7801 && img.readUInt16LE(o + 10) === 0x7822) hits.push(o);
  }
  if (hits.length === 1) fixSite = CART + hits[0];
  return fixSite;
}

const luaTable = (o) => `{ ${Object.entries(o).map(([k, v]) => `${k} = ${v}`).join(', ')} }`;

// The Lua side: one frame callback, installed once per emulator; ARENA.start() arms a battle, ARENA.status() reports it.
function arenaLua(cfg) {
  return `
if not ARENA then
ARENA = {}
local M = ARENA
local AD = ${luaTable(addresses())}
local C = ${luaTable({ ...CMD, standby: STATE.standby, confirmed: STATE.confirmed, chosen: STATE.chosen, btTrainer: K.BT_TRAINER, btDouble: K.BT_DOUBLE,
    badge8: K.FLAG_BADGE08_GET, inBattle: MAIN.inBattle, sb1Flags: K.SB1_FLAGS, optAt: OPTIONS.at, optKeep: OPTIONS.keep, optSet: OPTIONS.set,
    trBytes: TR.bytes, trItems: TR.items, trDouble: TR.double, trAi: TR.ai, trSize: TR.size, monBytes: MON.bytes, monHp: MON.hp, monMaxHp: MON.maxHp,
    bmBytes: BMON.bytes, bmHp: BMON.hp, infoBytes: SPECIES_INFO.bytes, infoExp: SPECIES_INFO.expYield, species: SPECIES_COUNT,
    moveBytes: MOVE.bytes, moveTarget: MOVE.target, frlg: ENGINE === 'frlg' ? 1 : 0, clear: CFRU ? flagId('FLAG_SYS_GAME_CLEAR') : 0, sb2Id: SB2_ID })}
local r8, r16, r32 = function(a) return emu:read8(a) end, function(a) return emu:read16(a) end, function(a) return emu:read32(a) end
local w8, w16, w32 = function(a, v) emu:write8(a, v) end, function(a, v) emu:write16(a, v) end, function(a, v) emu:write32(a, v) end
local cart = emu.memory.cart0
local function rom8(a, v) cart:write8(a - AD.cart, v) end
local function rom16(a, v) cart:write16(a - AD.cart, v) end
local function rom32(a, v) cart:write32(a - AD.cart, v) end
M.orig = {}

-- no EXP yield: one EXP per knock-out at most, never a level-up prompt
for i = 0, C.species - 1 do rom8(AD.speciesInfo + i * C.infoBytes + C.infoExp, 0) end

-- the trainer table decides the AI flags on a CFRU game whose GetAIFlags ignores it (AI_TABLE_SITES in arena.mjs): checked, then applied
if AD.aiTable ~= 0 and cart:read16(AD.aiTable - AD.cart) == AD.aiTableOrig then rom16(AD.aiTable, AD.aiTableOn); M.aiTable = true end

-- FireRed's doubles target draw (frlgTargetSite in arena.mjs), patched for a player battler's move choice only
M.fix = AD.aiFix ~= 0 and AD.aiFix or nil
local function fixTarget(on)
  if not M.fix then return end
  rom16(M.fix + 4, on and 0x1C42 or 0x7020); rom16(M.fix + 10, on and 0x7022 or 0x7822)
end

local function trainer(t) return AD.trainers + t * C.trBytes end
local function setFlags(v) rom32(trainer(M.S.trainer) + C.trAi, v) end
-- a side's own game state (p: emem / pmem = { { a = address, m = mask, v = value }, ... }): the AI flags of the side that is
-- about to choose go with a hack mode's flags and variable. Absent: nothing is written.
local function mem(list)
  if list then for _, w in ipairs(list) do w8(w.a, (r8(w.a) & ~w.m) | (w.v & w.m)) end end
end
local function useEnemy() setFlags(M.S.eflags); mem(M.S.emem) end
local function usePlayer() setFlags(M.S.pflags); mem(M.S.pmem) end
local function bufA(b) return AD.bufA + b * 0x200 end
local function bufB(b) return AD.bufB + b * 0x200 end
local function ctrl(b) return AD.funcs + b * 4 end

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

-- the first able party member of a side that is not on the field (nor the partner's pick of the same round): the fixed policy
local function firstAble(b)
  local S = M.S
  local party = (b % 2 == 0) and AD.playerParty or AD.enemyParty
  local skip = {}
  skip[r16(AD.partyIdx + b * 2)] = true
  if S.double then
    local p = b ~ 2
    skip[r16(AD.partyIdx + p * 2)] = true
    if S.pick[p] and S.f - S.pick[p].f < 900 then skip[S.pick[p].i] = true end
  end
  for i = 0, 5 do
    local m = party + i * C.monBytes
    if not skip[i] and r16(m + C.monHp) > 0 and r16(m + C.monMaxHp) > 0 then return i end
  end
  return nil
end
local function validPick(b, i)
  if i > 5 then return false end
  local party = (b % 2 == 0) and AD.playerParty or AD.enemyParty
  local m = party + i * C.monBytes
  if r16(m + C.monHp) == 0 or r16(m + C.monMaxHp) == 0 then return false end
  if i == r16(AD.partyIdx + b * 2) then return false end
  if M.S.double and i == r16(AD.partyIdx + (b ~ 2) * 2) then return false end
  return true
end

-- a battle: p = { trainer, eflags, pflags (-1 = the record's own), double, seed, maxf, pnative, enative, party (hex or "") }
function M.start(p)
  local tr = trainer(p.trainer)
  if M.orig[p.trainer] == nil then M.orig[p.trainer] = r32(tr + C.trAi) end
  local own = M.orig[p.trainer]
  M.S = { phase = "init", f = 0, turns = 0, trainer = p.trainer, double = p.double == 1, maxf = p.maxf, seed = p.seed,
          eflags = p.eflags < 0 and own or p.eflags, pflags = p.pflags < 0 and own or p.pflags,
          pnative = p.pnative == 1, enative = p.enative == 1, party = p.party, pn = p.pn, emem = p.emem, pmem = p.pmem, sw = {}, swf = {}, pick = {}, notes = {}, tasks = {} }
  for i = 0, 3 do rom16(tr + C.trItems + i * 2, 0) end
  rom32(tr + C.trDouble, p.double)
  useEnemy()
  local sb1, sb2 = r32(AD.sb1), r32(AD.sb2)
  local fa = sb1 + C.sb1Flags + (C.badge8 >> 3)
  w8(fa, r8(fa) | (1 << (C.badge8 & 7)))
  -- CFRU: its own obedience follows its level cap, which counts badges and story flags and is 100 once the game is
  -- clear (FLAG_SYS_GAME_CLEAR); badge 8 alone leaves Radical Red's player side refusing orders
  if C.clear ~= 0 then fa = sb1 + C.sb1Flags + (C.clear >> 3); w8(fa, r8(fa) | (1 << (C.clear & 7))) end
  w16(sb2 + C.optAt, (r16(sb2 + C.optAt) & C.optKeep) | C.optSet)
  w16(AD.opponentA, p.trainer)
  w32(AD.typeFlags, C.btTrainer | (p.double == 1 and C.btDouble or 0))
  w32(AD.rng, p.seed)
  w32(AD.saved, AD.ReturnToField)
  w8(AD.mstate, 0)
  w8(AD.mbits, r8(AD.mbits) & ~C.inBattle)
  w8(AD.comm, 0)
  -- a stale outcome would end the battle in its first frame (a saved state may hold 1; the engine clears it only later)
  w8(AD.outcome, 0)
  w32(AD.cb2, AD.InitBattle)
  emu:clearKeys(0x3FF)
  return "ok"
end

function M.status()
  local S = M.S
  if not S then return "idle" end
  if S.phase ~= "done" then return "run " .. S.f end
  local n = {}
  for k, v in pairs(S.notes) do n[#n + 1] = k .. "=" .. v end
  table.sort(n)
  return "done " .. S.res .. " " .. S.turns .. " " .. S.f .. " " .. table.concat(n, ",")
end
local function note(k) M.S.notes[k] = (M.S.notes[k] or 0) + 1 end

-- the enemy battlers have all chosen this turn (their choices read the ROM's AI flags in the frame they are made)
local function enemiesDone()
  if (r32(AD.mainFunc) & ~1) ~= AD.turnSel then return true end
  local absent = r8(AD.absent)
  for e = 1, M.S.double and 3 or 1, 2 do
    if absent & (1 << e) == 0 then
      local s = r8(AD.comm + e)
      if s ~= C.standby and s ~= C.confirmed then return false end
    end
  end
  return true
end

local function answer(b, bytes)
  for i, v in ipairs(bytes) do w8(bufB(b) + i - 1, v) end
  w32(ctrl(b), AD.playerRun | 1)
  w32(AD.exec, r32(AD.exec) & ~(1 << b))
end

-- a player battler: returns true while it is in a choice
local function player(b)
  local S = M.S
  local bit = 1 << b
  local exec = r32(AD.exec)
  local sw = S.sw[b]
  if sw then
    if exec & bit ~= 0 then
      -- a frame that ended inside the player's handler (HandleChooseMoveAfterDma3 on a long frame): it set its next handler over the
      -- swap, and the choice would wait for input forever; swapped again once that handler has held for 10 frames (seen on Radical Red)
      if (r32(ctrl(b)) & ~1) ~= AD.opponentRun then
        S.swf[b] = (S.swf[b] or 0) + 1
        if S.swf[b] >= 10 then w32(ctrl(b), AD.opponentRun | 1); S.swf[b] = 0; note("reswap") end
      else S.swf[b] = 0 end
      return true
    end
    -- the opponent controller answered: the battler goes back to the player controller, the enemy's flags back in the ROM
    w32(ctrl(b), AD.playerRun | 1)
    useEnemy()
    fixTarget(false)
    S.sw[b] = nil
    local B = bufB(b)
    -- the player seat's blunder: a caller's per-seat knobs (ARENA.pdecide, harness/lib/tune-lua.mjs) may rewrite this answer
    if sw == C.CHOOSEMOVE and r8(B) == C.TWORETURNVALUES and M.pdecide then M.pdecide(b) end
    if sw == C.CHOOSEMOVE and r8(B) == C.TWORETURNVALUES then
      -- the opponent handler aims a both-foes move at the player's left battler: aim it at the enemy side
      local mv = r16(bufA(b) + 4 + r8(B + 2) * 2)
      local tgt = r8(AD.moves + mv * C.moveBytes + C.moveTarget)
      if S.double and tgt & 8 ~= 0 and r8(B + 3) % 2 == 0 then
        local e = (r8(AD.absent) & 2 ~= 0) and 3 or 1
        w8(B + 3, e); note("spread")
      end
    elseif sw == C.CHOOSEPOKEMON and r8(B) == C.CHOSENMONRETURNVALUE then
      local i = r8(B + 1)
      if not validPick(b, i) then
        local f = firstAble(b)
        if f then w8(B + 1, f); note("pickfix") end
      end
      S.pick[b] = { i = r8(B + 1), f = S.f }
    end
    return false
  end
  if exec & bit == 0 then return false end
  local cmd = r8(bufA(b))
  if cmd ~= C.CHOOSEACTION and cmd ~= C.CHOOSEMOVE and cmd ~= C.CHOOSEPOKEMON then return false end
  if (r32(ctrl(b)) & ~1) == AD.playerRun then return true end
  -- a player battler the caller's own hook drives (ARENA.own[b] = true, harness extreme-search-head-to-head's head to head): parked on
  -- BattleControllerDummy, the hook answers the command itself; its fallback hands the battler back to the player controller
  if M.own and M.own[b] and (r32(ctrl(b)) & ~1) == (AD.dummy & ~1) then return true end
  if cmd == C.CHOOSEPOKEMON then
    -- the player's handler made a TaskDummy (priority 0xFF) for the party menu: gone, as the menu would have done
    for id = 0, 15 do
      local t = AD.tasks + id * 0x28
      if r8(t + 4) ~= 0 and not S.tasks[id] and r8(t + 7) == 0xFF then destroyTask(id); note("dummy") end
    end
    if not S.pnative then
      -- every other live task goes too: the menu's ShowPartyMenu runs ResetTasks, and a
      -- battle that skips it keeps tasks the engine never expects to outlive that point. The trap: the player-side
      -- HIDEPARTYSTATUSSUMMARY of the switch-in that follows retargets gBattlerStatusSummaryTaskId[b], a stale id from the intro
      -- (healthBoxesData's partyStatusSummaryShown is never cleared), so a live task in that slot (a cry's
      -- Task_DuckBGMForPokemonCry) becomes Task_HidePartyStatusSummary with zeroed data and destroys gSprites[0], the player's
      -- healthbox; a ball particle later takes that slot, StartHealthboxSlideIn overwrites its callback, numBallParticles never
      -- returns to 0 and a shiny switch-in waits on it for ever (extreme-plus-play-path's hang on Radical Red). In the real game the menu's reset
      -- empties every slot first, so the stale HIDE lands on a free task and nothing runs
      for id = 0, 15 do
        if r8(AD.tasks + id * 0x28 + 4) ~= 0 then destroyTask(id); note("reset") end
      end
      local f = firstAble(b) or 6
      S.pick[b] = { i = f, f = S.f }
      answer(b, { C.CHOSENMONRETURNVALUE, f, 0, 0, 0 })
      return false
    end
  elseif cmd == C.CHOOSEACTION and not S.pnative then
    answer(b, { C.TWORETURNVALUES, 0, 0 }) -- B_ACTION_USE_MOVE
    return false
  end
  if cmd ~= C.CHOOSEPOKEMON and not enemiesDone() then return true end
  usePlayer()
  if cmd == C.CHOOSEMOVE and S.double then fixTarget(true) end
  w32(ctrl(b), AD.opponentRun | 1)
  S.sw[b] = cmd
  return true
end

-- the fixed policy on the enemy side ('off'): its controller answered in the frame it was asked, the engine reads the answer
-- next frame; Lua rewrites it in between
-- own: the same policy on the player battlers a caller's hook drives (ARENA.own), when the player side's switching is off
local function enemyPolicy(own)
  local S = M.S
  local exec = r32(AD.exec)
  local inTurn = (r32(AD.mainFunc) & ~1) == AD.turnSel
  for e = own and 0 or 1, S.double and 3 or 1, 2 do
    if exec & (1 << e) == 0 and (not own or M.own[e]) then
      local cmd, B = r8(bufA(e)), bufB(e)
      if inTurn and cmd == C.CHOOSEACTION and r8(B) == C.TWORETURNVALUES and r8(AD.comm + e) == C.chosen then
        local act = r8(B + 1)
        if act == 1 or act == 2 then w8(B + 1, 0); note(own and "pfight" or "efight") end
      elseif cmd == C.CHOOSEPOKEMON and r8(B) == C.CHOSENMONRETURNVALUE and r16(AD.mons + e * C.bmBytes + C.bmHp) == 0 then
        local f = firstAble(e)
        if f and r8(B + 1) ~= f then w8(B + 1, f); S.pick[e] = { i = f, f = S.f } end
      end
    end
  end
end

callbacks:add("frame", function()
  local S = M.S
  if not S or S.phase == "done" then return end
  S.f = S.f + 1
  -- out of time: "stall" if turns still begin (a battle neither side can end, e.g. moves that do no damage), "timeout" if stuck
  if S.f > S.maxf then S.phase, S.res = "done", (S.turnF and S.f - S.turnF < 3600) and "stall" or "timeout"; useEnemy(); fixTarget(false); emu:clearKeys(1); return end
  if S.phase == "init" then
    if (r32(AD.cb2) & ~1) ~= (AD.InitBattle & ~1) and r8(AD.mbits) & C.inBattle ~= 0 and r8(AD.comm) ~= 0 then
      -- CB2_InitBattleInternal is over (the enemy party built, gMain.inBattle set, the player's party read by AdjustFriendship) and
      -- CB2_HandleStartBattle ran its first state (gBattleCommunication[MULTIUSE_STATE] 0 -> 1), which reads no party: the player's party is
      -- the mirror (or the one given). The long first call straddles frame ends: a copy made while AdjustFriendship has a player mon
      -- decrypted in place is encrypted again over it, a bad egg (seen on Emerald, trainer 245).
      local n = r8(trainer(S.trainer) + C.trSize)
      if S.party ~= "" then
        for i = 0, #S.party // 2 - 1 do w8(AD.playerParty + i, tonumber(S.party:sub(i * 2 + 1, i * 2 + 2), 16)) end
        n = S.pn or #S.party // 2 // C.monBytes
      else
        for i = 0, 6 * C.monBytes - 4, 4 do w32(AD.playerParty + i, r32(AD.enemyParty + i)) end
      end
      w8(AD.playerCount, math.min(n, 6))
      -- CFRU: the obedience check runs CFRU's badge check for a Pokemon of another trainer, and badge 8 does not pass it,
      -- so the player side's mons become the player's own (OT id and name). The 48 secure bytes are pret's encryption (key personality
      -- ^ OT id) where the checksum says so, and are then re-keyed by the XOR of the two ids; Radical Red keeps them plain (checksum 0)
      if C.clear ~= 0 then
        local sb2 = r32(AD.sb2)
        local pid = r16(sb2 + C.sb2Id) | (r16(sb2 + C.sb2Id + 2) << 16)
        for i = 0, math.min(n, 6) - 1 do
          local m = AD.playerParty + i * C.monBytes
          local key = r32(m) ~ r32(m + 4)
          local sum = 0
          for w = 0, 11 do local v = r32(m + 0x20 + w * 4) ~ key; sum = sum + (v & 0xFFFF) + (v >> 16) end
          local x = r32(m + 4) ~ pid
          if x ~= 0 and key ~= 0 and (sum & 0xFFFF) == r16(m + 0x1C) then
            for w = 0, 11 do local a = m + 0x20 + w * 4; w32(a, (r32(a) ~ x) & 0xFFFFFFFF) end
          end
          w32(m + 4, pid)
          for k = 0, 6 do w8(m + 0x14 + k, r8(sb2 + k)) end
        end
      end
      S.phase = "battle"
    end
    return
  end
  local out = r8(AD.outcome)
  if out ~= 0 then S.phase, S.res = "done", tostring(out); useEnemy(); fixTarget(false); emu:clearKeys(1); return end
  local mf = r32(AD.mainFunc) & ~1
  if mf == AD.turnSel and S.lastmf ~= mf then S.turns = S.turns + 1; S.turnF = S.f end
  S.lastmf = mf
  local busy = player(0)
  if S.double and player(2) then busy = true end
  if not S.enative then enemyPolicy() end
  if not S.pnative and M.own then enemyPolicy(true) end
  -- a caller's own enemy-side policy (arena opts.lua sets ARENA.hook): runs each battle frame after the built-in ones
  if M.hook then M.hook(S, AD, C) end
  if busy or S.f % 6 ~= 0 then emu:clearKeys(1) else emu:addKeys(1) end
  -- the active tasks at this frame's end: a task the player's ChoosePokemon handler makes is the one not here a frame before
  for id = 0, 15 do S.tasks[id] = r8(AD.tasks + id * 0x28 + 4) ~= 0 end
end)
end
return "ok"`;
}

// a small seeded generator (mulberry32): the same seed, the same draws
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

// Wilson score interval (95 %) of k successes in n
export function wilson(k, n, z = 1.96) {
  if (!n) return [0, 1];
  const p = k / n, d = 1 + z * z / n, c = p + z * z / (2 * n), m = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n));
  return [Math.max(0, (c - m) / d), Math.min(1, (c + m) / d)];
}

// The ROM's trainer table: id, party size, own AI flags, double flag (read once per emulator)
export async function trainerTable(e) {
  const raw = await e.rr(sym('gTrainers'), TRAINER_COUNT * TR.bytes);
  const out = [];
  for (let t = 1; t < TRAINER_COUNT; t++) {
    const o = t * TR.bytes, party = raw.readUInt32LE(o + TR.party);
    out.push({ id: t, size: raw[o + TR.size], ai: raw.readUInt32LE(o + TR.ai), double: raw.readUInt32LE(o + TR.double),
      party: (party >>> 24) === (CART >>> 24) || (party >>> 24) === (CART >>> 24) + 1 });
  }
  return out;
}

// The default generator: a trainer whose party fits the mode (doubles need two), at most `maxParty` mons
export function defaultPick({ mode, maxParty = 6, minParty }) {
  const lo = minParty ?? (mode === 'doubles' ? 2 : 1);
  return (table, r) => {
    const ok = table.filter((t) => t.party && t.size >= lo && t.size <= maxParty);
    return ok[Math.floor(r() * ok.length)].id;
  };
}

export async function startEmu(name, quiet, lua) {
  const e = await Emu.start({ name });
  const ok = await e.lua(arenaLua());
  if (ok !== 'ok') throw new Error(`arena Lua did not install: ${ok}`);
  for (const code of [lua].flat().filter(Boolean)) { const r = await e.lua(code); if (r !== 'ok') throw new Error(`arena opts.lua: ${r}`); }
  if (!quiet && ENGINE === 'frlg' && (await e.lua('return tostring(ARENA.fix ~= nil)')) !== 'true') console.log('  [arena] FireRed doubles target fix not found: player-side doubles targets are the vanilla draw');
  return e;
}

// One battle on a running emulator. Returns { res: 'won'|'lost'|'drew'|'timeout'|'crash', turns, frames, notes }
export async function battle(e, { state, trainer, enemyFlags, playerFlags, double, seed, maxFrames, pnative, enative, party = '', prep, emem, pmem, pn }) {
  await e.load(state);
  if (prep) await prep(e);
  const p = { trainer, eflags: enemyFlags === 'original' ? -1 : enemyFlags, pflags: playerFlags === 'original' ? -1 : playerFlags,
    double: double ? 1 : 0, seed: seed >>> 0, maxf: maxFrames, pnative: pnative ? 1 : 0, enative: enative ? 1 : 0, party: `"${party}"` };
  // per-side game state: the enemy's is in force from the start, the player's only while its controller chooses
  if (emem?.length) p.emem = writesLua(emem);
  if (pmem?.length) p.pmem = writesLua(pmem);
  if (pn !== undefined) p.pn = pn;
  const ok = await e.lua(`return ARENA.start(${luaTable(p)})`);
  if (ok !== 'ok') throw new Error(`ARENA.start: ${ok}`);
  const t0 = Date.now();
  for (;;) {
    // a host that stops answering is the other way a scenario can hang for hours (nothing in emu.mjs times a reply out): with the
    // battle limit on, 1200 frames that take longer than the whole limit kill the emulator and count as a crash with the note `hang`
    if (BATTLE_SECS) {
      const run = e.frames(1200).catch(() => {});
      let timer;
      const hung = await Promise.race([run.then(() => false), new Promise((r) => { timer = setTimeout(() => r(true), BATTLE_SECS * 1000); })]);
      clearTimeout(timer);
      if (hung) { e.proc.kill('SIGKILL'); await e.exited; return { res: 'crash', turns: 0, frames: 0, notes: `hang=${BATTLE_SECS}s` }; }
    } else await e.frames(1200);
    if (e.crashed) return { res: 'crash', turns: 0, frames: 0, notes: '' };
    const s = await e.lua('return ARENA.status()');
    if (s.startsWith('done ')) {
      const [, res, turns, frames, notes = ''] = s.split(' ');
      return { res: OUTCOME[res] ?? res, turns: Number(turns), frames: Number(frames), notes };
    }
    // the wall-clock limit: the game kept answering (this loop got here), so it is slow or stuck inside the battle, not frozen
    if (BATTLE_SECS && Date.now() - t0 > BATTLE_SECS * 1000) {
      const f = Number(s.split(' ')[1]) || 0;
      return { res: 'timeout', turns: 0, frames: f, notes: `wallclock=${Math.round((Date.now() - t0) / 1000)}s` };
    }
  }
}

// Memory writes of a side's state: [{ a: address, m: mask, v: value }]; the byte becomes (byte & ~m) | (v & m)
const writesLua = (list) => `{ ${list.map((w) => `{ a = ${w.a}, m = ${w.m ?? 255}, v = ${w.v} }`).join(', ')} }`;
export async function applyWrites(e, list) {
  for (const w of list ?? []) { const m = w.m ?? 255; await e.w8(w.a, ((await e.r8(w.a)) & ~m & 255) | (w.v & m)); }
}

// The party a trainer's record builds (the bytes of gEnemyParty once CB2_InitBattleInternal ran), for `player.trainer`
async function partyOf(e, state, trainer, double) {
  await e.load(state);
  await e.lua(`return ARENA.start(${luaTable({ trainer, eflags: -1, pflags: -1, double: double ? 1 : 0, seed: 1, maxf: 2, pnative: 1, enative: 1, party: '""' })})`);
  await e.frames(3);
  return (await e.rr(sym('gEnemyParty'), 6 * MON.bytes)).toString('hex');
}

// The party the game builds for `trainer` with `writes` in force and the game's RNG at `seed`: the same pass as
// partyOf, but with the battle's own seed, so under the same state it is the party the mirror copy would hold. Returns the 6 party
// slots as hex and the number of mons in it (a slot with max HP). Radical Red's modes are read by the party builder: the player's party
// of a mode comes from here.
export async function partyBuilt(e, state, trainer, double, seed, writes, prep) {
  await e.load(state);
  if (prep) await prep(e);
  await applyWrites(e, writes);
  await e.lua(`return ARENA.start(${luaTable({ trainer, eflags: -1, pflags: -1, double: double ? 1 : 0, seed: seed >>> 0, maxf: 3000, pnative: 1, enative: 1, party: '""' })})`);
  // until the arena's own init is over (the party is built; Radical Red's builder takes several frames)
  for (let f = 0; f < 120 && (await e.lua('return ARENA.S.phase')) === 'init'; f += 2) await e.frames(2);
  const raw = await e.rr(sym('gEnemyParty'), 6 * MON.bytes);
  let n = 0;
  while (n < 6 && raw.readUInt16LE(n * MON.bytes + MON.maxHp) > 0) n++;
  return { hex: raw.toString('hex'), n, raw };
}

// The arena. opts:
//   state      overworld state to start every battle from (states.littleroot)
//   engine     optional check: 'emerald' | 'frlg' must be the active ROM's
//   mode       'singles' | 'doubles'
//   n, seed    battles and the seed of the whole run
//   enemy      { flags: number | 'original' | (own) => number, switching: 'native' | 'off' } (a function: the flags from the trainer's
//              own, as an AI level does per trainer)
//   player     { flags: number | 'original' | (own) => number, switching, trainer: id (a fixed party; default: mirror of the enemy's) }
//   prep       optional async (emu) => void run after each battle's state load, before the battle starts (a game variable)
//   enemy.prep, player.prep   optional memory writes [{ a, m, v }]: a side's own game state, e.g. a hack mode's flags
//              and variable. The enemy's is in force from the start of the battle; the player's is written only while the player's
//              controller chooses (with its AI flags) and the enemy's is written back after. Read by both sides' AI, so the two sides
//              can play under two different modes; with none, nothing is written.
//   player.partyPrep   optional memory writes: before each battle the drawn trainer's party is built once with
//              them in force, with the battle's own seed, and kept as the player's party (instead of the enemy's mirror copy). The enemy's
//              party is then built by the game under `prep` and enemy.prep. At the same state the two are the same bytes.
//   pick       (table, rng) => trainer id, the seeded generator of the enemy trainer (default: defaultPick({ mode, maxParty }))
//   maxParty   the default generator's largest party (short battles: 3)
//   maxFrames  a battle not over by then is a timeout (default 60000 frames, about 17 min of game time)
//   deadline   optional Date.now() value: no battle starts after it (the result's n is the battles played)
//   tap        optional (emu) => void, called with the last emulator before it closes: reads its LOG lines
//   battleSeed optional (i, drawn) => the game seed of battle i instead of the drawn one (the draw is still made, so the stream is
//              unchanged): replays one battle of another loop
//   enemy.tune, player.tune   optional { s, h }: the seat's blunder rate and flag mix, run by a Lua hook
//              (harness/lib/tune-lua.mjs) chained after the caller's own; the seat's flags are the base the mix starts from. The search
//              mix (q) is not here: the caller installs the hook (extreme-plus-hook.mjs searchSeatLua) on the enemy seat only.
//   lua        optional Lua function body (or an array of them) run once per emulator after the arena's own (returns "ok"); it may set
//              ARENA.hook = function(S, AD, C) ... end, called every battle frame after the built-in policies: S is the battle
//              (S.trainer, S.double, S.eflags, S.pflags, S.f, S.turns), AD the addresses, C the constants (an enemy-side policy in Lua)
//   name       the emulator's folder name; log: (line) => void per battle
export async function arena(opts) {
  const { state, mode = 'singles', n = 40, seed = 1, enemy = {}, player = {}, maxParty = 6, maxFrames = 60000, name = 'arena', log, deadline, lua, prep } = opts;
  if (opts.engine && opts.engine !== ENGINE) throw new Error(`arena: asked for ${opts.engine}, the ROM is ${ENGINE}`);
  if (!existsSync(state)) throw new Error(`arena: no state ${state}`);
  const double = mode === 'doubles';
  const sw = (s) => (s.switching ?? (ENGINE === 'emerald' ? 'native' : 'off')) === 'native';
  const pnative = sw(player), enative = sw(enemy);
  if (pnative && ENGINE !== 'emerald') throw new Error('arena: native player switching needs a side-aware switch AI (Emerald)');
  const pick = opts.pick ?? defaultPick({ mode, maxParty });
  const r = rng(seed);
  // a seat with a blunder rate or a flag mix of its own: its knobs run as a Lua hook chained after the caller's
  const tuneOn = (t) => t && ((t.s ?? 0) > 0 || ((t.h ?? 0) > 0 && (t.h ?? 0) < 1));
  const luas = [lua, tuneOn(enemy.tune) || tuneOn(player.tune) ? tuneSeatLua({ enemy: tuneOn(enemy.tune) ? enemy.tune : null, player: tuneOn(player.tune) ? player.tune : null }) : null].flat().filter(Boolean);
  const stop = [deadline, runDeadline()].filter(Boolean).sort((a, b) => a - b)[0]; // the earlier of the caller's and the run's
  let e = await startEmu(name, false, luas);
  const table = await trainerTable(e);
  const parties = new Map();
  const flagsOf = (f, trainer) => (typeof f === 'function' ? f(table.find((x) => x.id === trainer).ai) >>> 0 : f ?? 'original');
  const out = { engine: ENGINE, rom: REC.id, mode, n, seed, enemy: { flags: typeof enemy.flags === 'function' ? 'level' : enemy.flags ?? 'original', switching: enative ? 'native' : 'off', ...(enemy.tune ? { tune: enemy.tune } : {}) },
    player: { flags: typeof player.flags === 'function' ? 'level' : player.flags ?? 'original', switching: pnative ? 'native' : 'off', trainer: player.trainer ?? 'mirror', ...(player.tune ? { tune: player.tune } : {}) },
    wins: 0, losses: 0, draws: 0, timeouts: 0, stalls: 0, crashes: 0, others: 0, turns: { mean: 0, max: 0 }, frames: 0, results: [] };
  const say = log ?? (process.env.ARENA_LOG ? (l) => console.log(`    [arena ${name}] ${l}`) : null); // ARENA_LOG=1: a line per battle, so a long run shows where it is
  const t0 = Date.now();
  try {
    for (let i = 0; i < n; i++) {
      if (stop && Date.now() > stop) {
        if (!runLimitSaid && stop === runDeadline()) { runLimitSaid = true; console.log(`    [arena] ARENA_RUN_SECS=${RUN_SECS} reached: ${name} stops after ${i} of ${n} battles, the arms after it play none`); }
        break;
      }
      const trainer = pick(table, r), drawn = Math.floor(r() * 4294967296), bseed = opts.battleSeed ? opts.battleSeed(i, drawn) >>> 0 : drawn;
      let party = '', pn;
      if (player.trainer !== undefined) {
        if (!parties.has(player.trainer)) parties.set(player.trainer, await partyOf(e, state, player.trainer, double));
        party = parties.get(player.trainer);
      } else if (player.partyPrep) {
        const built = await partyBuilt(e, state, trainer, double, bseed, player.partyPrep, prep);
        party = built.hex;
        pn = built.n;
      }
      const b = await battle(e, { state, trainer, enemyFlags: flagsOf(enemy.flags, trainer), playerFlags: flagsOf(player.flags, trainer), double, seed: bseed,
        maxFrames, pnative, enative, party, prep, emem: enemy.prep, pmem: player.prep, pn });
      out.results.push({ i, trainer, ...b });
      if (b.res === 'won') out.wins++;
      else if (b.res === 'lost') out.losses++;
      else if (b.res === 'drew') out.draws++;
      else if (b.res === 'timeout') out.timeouts++;
      else if (b.res === 'stall') out.stalls++;
      else if (b.res === 'crash') out.crashes++;
      else out.others++; // another gBattleOutcome (ran, teleported...): not a trainer battle's end
      out.frames += b.frames;
      if (say) say(`#${i} trainer ${trainer}: ${b.res} in ${b.turns} turns, ${b.frames} frames${b.notes ? ` (${b.notes})` : ''}`);
      if (b.res === 'crash') { await e.close(); e = await startEmu(name, true, luas); }
    }
  } finally {
    if (opts.tap) await opts.tap(e);
    await e.close();
  }
  out.n = out.results.length;
  const done = out.results.filter((x) => x.res !== 'crash' && x.res !== 'timeout' && x.res !== 'stall');
  out.turns.mean = done.length ? done.reduce((s, x) => s + x.turns, 0) / done.length : 0;
  out.turns.max = Math.max(0, ...done.map((x) => x.turns));
  out.decided = out.wins + out.losses;
  out.ci = wilson(out.wins, out.decided); // the player side's win rate among decided battles
  out.rate = out.decided ? out.wins / out.decided : 0;
  out.seconds = (Date.now() - t0) / 1000;
  // the run's signature: same seed, same battles, same results
  out.sig = out.results.map((x) => `${x.trainer}:${x.res}:${x.turns}`).join(',');
  return out;
}

// one line of a report table
export function row(r) {
  const pct = (x) => `${(100 * x).toFixed(1)} %`;
  return `${r.rom} ${r.mode}: N=${r.n} won ${r.wins} lost ${r.losses} drew ${r.draws} stall ${r.stalls} timeout ${r.timeouts} crash ${r.crashes}${r.others ? ` other ${r.others}` : ''}; ` +
    `player rate ${pct(r.rate)} [${pct(r.ci[0])}, ${pct(r.ci[1])}]; turns mean ${r.turns.mean.toFixed(1)} max ${r.turns.max}; ${r.seconds.toFixed(0)} s`;
}
