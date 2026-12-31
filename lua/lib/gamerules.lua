-- SPDX-License-Identifier: GPL-3.0-or-later

-- Settings: the rules Lua keeps with plain writes into this game's own save and
-- party, from Coop:_tune with the rules in force: the National Pokédex, the Set battle style, the second bike,
-- held items back after a battle, and the party levels the scaled levels follow (lib/tweaks.lua). Every write is
-- in the overworld, outside a pair battle. With every rule at its default nothing is written, but for the repairs of a
-- story that a room or an earlier version left where the game never leaves it (_celio, _left_out, _fifth_gym, _save_entry).
local mailbox = require("lib.mailbox")
local pair = require("lib.pair")
local mon_lib = require("lib.mon")
local policy = require("lib.flagpolicy")
local rnd = require("lib.randomizer")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local GAME_CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
local has_x, X = pcall(require, "data.tweaks")

local M = {}
M.STORY = has_x and X.dexStory or nil -- (lib/tweaks.lua _story)
-- pret labels, reference only (EnableNationalPokedex / IsNationalPokedexEnabled)
M.FLAG_NATIONAL = K.NAT_FLAG                -- FLAG_SYS_NATIONAL_DEX
M.VAR_NATIONAL = K.NAT_VAR and K.NAT_VAR - policy.VARS_START -- VAR_NATIONAL_DEX (false: not read on a rebuilt game)
M.NATIONAL_MAGIC, M.NATIONAL_VAR = K.NAT_MAGIC, K.NAT_VALUE -- per game (Emerald 0xDA / 0x302, FireRed 0xB9 / 0x6258)
local BIKES = syms.gifts.bikes
M.SB2_DEX_MODE, M.SB2_DEX_MAGIC = 0x19, K.SB2_DEX_MAGIC -- SaveBlock2.pokedex (+0x18): mode (1 = National), nationalMagic
                                            -- (per game: Emerald +0x1A, FireRed +0x1B)
M.SB2_OPTIONS = 0x15                        -- the high byte of the options halfword: bit 1 optionsBattleStyle (1 = Set),
                                            -- bit 2 optionsBattleSceneOff
M.SB2_TEXT = 0x14                           -- the low byte: bits 0-2 optionsTextSpeed (0 slow, 1 mid, 2 fast)
M.TEXT_SPEED = { slow = 0, mid = 1, fast = 2 }
M.BIKE_EVERY = 60                           -- frames between two looks at the bikes
-- Radical Red hides SAVE in the START menu with a flag, from its new-game questions to the step on the bedroom stairs, which clears it
-- (data: tools/games/rr41.mjs; group and map: the bedroom). Another game names none of them
M.NO_SAVE = K.RR_FLAG_NO_SAVE and { flag = K.RR_FLAG_NO_SAVE, group = K.RR_NO_SAVE_GROUP, map = K.RR_NO_SAVE_MAP }
-- Kanto trainers whose own "defeated" script writes the story and whom an earlier version of the pair tables beat along with
-- their partner, so it never ran: room 5 of the Cinnabar gym (its script opens the fifth door) and the second admin of the Five
-- Island warehouse (his script sends the Rockets away). pret's trainer and flag ids, the same in FireRed, LeafGreen and Radical
-- Red; no unmodded game has one of these beaten and his flag unset. unless: a flag after which nothing is shut any more.
M.LEFT_OUT = { { trainer = 179, flag = 0x269, unless = 0x826 }, { trainer = 544, flag = 0x2D5 } }
M.LEFT_OUT_WAIT = 120 -- frames with no script anywhere before a mark with no flag is one of those: the flag may still be on its way
-- Emerald's fifth Leader fights only while his gym's counter is exactly 6. Wally's lesson leaves it at 2 and each of the first four Leaders'
-- scripts adds 1 (addvar), so two players who beat the same Leader apart add twice for one badge. No other game names these
M.GYM5 = K.GYM5_VAR and { var = K.GYM5_VAR - policy.VARS_START, beaten = K.GYM5_BEATEN, no_guide = K.GYM5_HIDE_GUIDE, mart = K.GYM5_MART,
  lesson = 2, ready = 6, done = 7, back = 8 }
M.GYM5_WAIT, M.GYM5_WAIT_MAX = 120, 3600 -- frames the counter stays wrong before it is put right; doubled by every repair, up to the second
local MON = pair.MON_BYTES

local function ewram(p) return p >= 0x02000000 and p < 0x02040000 end

--- Gives or takes the National Pokédex: the four places the game's own EnableNationalPokedex writes.
---@param m table memory
---@param s table save
---@param on boolean
function M.national(m, s, on)
  local sb2 = m.read32(A.gSaveBlock2Ptr)
  m.write8(sb2 + M.SB2_DEX_MAGIC, on and M.NATIONAL_MAGIC or 0)
  s:write_var(M.VAR_NATIONAL, on and M.NATIONAL_VAR or 0)
  s:write_flag(M.FLAG_NATIONAL, on and 1 or 0)
  m.write8(sb2 + M.SB2_DEX_MODE, on and 1 or 0)
end

local G = {}
G.__index = G

--- extras: lib/extras.lua (its queue gives the bike through the stub's GIFT command)
---@param mem table memory reader
---@param save table
---@param extras table
---@return table
function M.new(mem, save, extras)
  return setmetatable({ mem = mem, save = save, extras = extras, ref = nil, held = nil, battled = false, unbeaten = {},
    gym5 = { wait = M.GYM5_WAIT } }, G)
end

--- The levels of this game's party (eggs left out): { average, highest }, or nil with no Pokémon
---@param mem table memory reader
---@return table? levels { average, highest }
function M.party_ref(mem)
  local n, sum, top, k = mem.read8(A.gPlayerPartyCount), 0, 0, 0
  if n > 6 then return nil end
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * MON
    if not mon_lib.egg_at(mem, a) then
      local l = mem.read8(a + mon_lib.LEVEL)
      sum, top, k = sum + l, math.max(top, l), k + 1
    end
  end
  if k == 0 then return nil end
  return { average = sum // k, highest = top }
end

-- on, the National Pokédex is enabled as the game's own EnableNationalPokedex does; off, it is taken back only before the
-- Hall of Fame (the game gives it after), so a save that earned it keeps it.
function G:_national(on)
  local m, s = self.mem, self.save
  if not (M.FLAG_NATIONAL and M.VAR_NATIONAL and M.NATIONAL_MAGIC and M.NATIONAL_VAR) then return end
  local sb2 = m.read32(A.gSaveBlock2Ptr)
  if not M.SB2_DEX_MAGIC or not ewram(sb2) or not s:sb1() then return end -- a game whose dex arrays are not placed (Radical Red until its dex arrays are placed): nothing to switch
  local enabled = m.read8(sb2 + M.SB2_DEX_MAGIC) == M.NATIONAL_MAGIC and s:var(M.VAR_NATIONAL) == M.NATIONAL_VAR
    and s:flag(M.FLAG_NATIONAL) == 1
  if on and not enabled then M.national(m, s, true)
  elseif not on and enabled and s:flag(GAME_CLEAR) ~= 1 then M.national(m, s, false) end
end

-- Whether the map scripts must read "no National Pokedex" (lib/tweaks.lua _story): until the Hall of Fame, and past it while Bill's
-- trip to the islands is not over (its variable below 3). The untouched game cannot say yes there: Oak asks for a visit to One
-- Island, and nobody leaves the islands before the trip ends. With the Ruby delivered (Celio at 5) the quest is under way: the game's own answer.
function G:first_run()
  local d, s = M.STORY, self.save
  if s:flag(GAME_CLEAR) ~= 1 then return true end
  if not d or not s:sb1() then return false end
  return s:var(d.trip - policy.VARS_START) < 3 and s:var(d.celio - policy.VARS_START) < 5
end

-- A save of an earlier version that talked to Celio during Bill's first trip, with the meteorite already delivered: the
-- National Pokedex opened his Ruby quest there, Bill no longer leaves and the player may be unable to get off the islands.
-- His variable goes back to "delivered" (2). In the untouched game he reads 4 only after the trip, when the trip's variable
-- is past 2 (on the islands).
function G:_celio()
  local d, s = M.STORY, self.save
  if not d or not s:sb1() then return end
  local celio = d.celio - policy.VARS_START
  if s:var(celio) ~= 4 or s:var(d.trip - policy.VARS_START) ~= 2 then return end
  for _, f in ipairs(d.delivered) do
    if s:flag(f) == 1 then return s:write_var(celio, 2) end
  end
end

local function left_out_game()
  local cur = require("lib.romselect").current
  if not cur then return false end
  if cur.id == "rr41" then return true end
  local code = (cur.gameCode or ""):sub(1, 3)
  return not cur.hack and (code == "BPR" or code == "BPG")
end

-- A save of such a version: the trainer counts as not beaten again, so talking to him battles and his own script runs. Where the
-- flag arrives after all (the partner's game was still in that script), he counts as beaten again. Never while a script runs, here
-- or in a partner's game (self.reading, set by Coop:_tune): his mark is shared as the battle ends and his flag only when that player has
-- read to the end, so between the two every game looks shut in, and a mark cleared here is cleared in the winner's game too.
function G:_left_out(frame)
  local s = self.save
  if not left_out_game() or not s:sb1() then return end
  if self.reading or self.mem.read8(A.sGlobalScriptContextStatus) ~= 2 then self.quiet = nil return end
  self.quiet = self.quiet or frame
  if frame - self.quiet < M.LEFT_OUT_WAIT then return end
  for _, t in ipairs(M.LEFT_OUT) do
    local beaten = K.TRAINER_FLAGS_START + t.trainer
    if s:flag(t.flag) == 1 then
      if self.unbeaten[t.trainer] then s:write_flag(beaten, 1) end
      self.unbeaten[t.trainer] = nil
    elseif s:flag(beaten) == 1 and not (t.unless and s:flag(t.unless) == 1) then
      s:write_flag(beaten, 0)
      self.unbeaten[t.trainer] = true
    end
  end
end

-- What the counter must say follows from the badges, which are shared as flags and cannot be counted twice: 2 + those of the first four
-- Leaders, and 7 (8 on the way out of the gym) once the fifth is beaten. Below 2 Wally's lesson is still to come: not touched. Both games
-- come to the same number each on its own, so it does not matter who added last, and an older partner's number is put right here too.
-- He is beaten by his flag or his badge and not by his trainer mark: the script writes the three with the 7 in one frame, and a mark
-- alone would leave the story shut (his battle does not look at it). Never while a script runs, here or in a partner's game: a
-- Leader's badge and what he adds may be on their way. Two games that hold different badges ask for different numbers: each repair
-- doubles the wait, so they do not write over each other for ever.
function G:_fifth_gym(frame)
  local g, s = M.GYM5, self.save
  if not g or not s:sb1() then return end
  local have, now = s:var(g.var), self.gym5
  if have < g.lesson or self.mem.read8(A.sGlobalScriptContextStatus) ~= 2 or self.reading and not policy.individual then now.since = nil return end
  local want, wrong = g.lesson, false
  for i = 0, 3 do want = want + s:flag(K.BADGE1_FLAG + i) end
  if s:flag(g.beaten) == 1 or s:flag(K.BADGE1_FLAG + 4) == 1 then
    want = have == g.back and have or g.done
    wrong = have ~= want
  else -- at 6 the fourth badge's script has also brought the guide to the door and filled the shop
    wrong = have ~= want or want == g.ready and (s:flag(g.no_guide) == 1 or s:flag(g.mart) == 0)
  end
  if not wrong then now.since = nil return end
  if not now.since or now.have ~= have or now.want ~= want then now.since, now.have, now.want = frame, have, want end
  if frame - now.since < now.wait then return end
  now.since, now.wait = nil, math.min(now.wait * 2, M.GYM5_WAIT_MAX)
  if have ~= want then s:write_var(g.var, want) end
  if want == g.ready then
    s:write_flag(g.no_guide, 0)
    s:write_flag(g.mart, 1)
  elseif want < g.ready then s:write_flag(g.no_guide, 1) end -- what the shop already sells stays
end

-- "set" keeps the option on Set (the Options menu shows it); back to "option", the player's menu decides again
function G:_style(set)
  local sb2 = self.mem.read32(A.gSaveBlock2Ptr)
  if not set or not ewram(sb2) then return end
  local b = self.mem.read8(sb2 + M.SB2_OPTIONS)
  if b & 2 == 0 then self.mem.write8(sb2 + M.SB2_OPTIONS, b | 2) end
end

function G:_options(r)
  local m = self.mem
  local sb2 = m.read32(A.gSaveBlock2Ptr)
  if not ewram(sb2) then return end
  local sp = M.TEXT_SPEED[r.own_text_speed]
  local b = m.read8(sb2 + M.SB2_TEXT)
  if sp and b & 7 ~= sp then m.write8(sb2 + M.SB2_TEXT, (b & ~7) | sp) end
  b = m.read8(sb2 + M.SB2_OPTIONS)
  if r.own_battle_anim == "off" and b & 4 == 0 then m.write8(sb2 + M.SB2_OPTIONS, b | 4) end
end

-- a player with one bike gets the other (taking it back when the rule is turned off would take a bike they may have
-- chosen; they keep it)
function G:_bikes(on, frame)
  if not on or #BIKES ~= 2 or frame % M.BIKE_EVERY >= 8 or self.extras:_queued("bike") then return end
  local mach, acro = self.save:item_count(BIKES[1]), self.save:item_count(BIKES[2])
  if not (mach and acro) or (mach > 0) == (acro > 0) then return end
  self.extras:_queue({ cmd = mailbox.CMD.GIFT, arg = mailbox.GIFT.ADD, x = mach > 0 and BIKES[2] or BIKES[1],
    y = 0, obj = 1, gfx = 1, what = "bike" })
end

-- The step is on the only way out of the bedroom, so in the game itself the flag is never set anywhere else. In a room it can be: the
-- partner's story crossing, the leash or "Go to my partner" takes this player down by script, past the step; and a room of an earlier
-- version counted the partner's step as this player's. Without this the game could never be saved from its menu. The place decides,
-- not the step's var: that one says nothing of a player who never stepped there. In the bedroom nothing is written, whatever the var
function G:_save_entry()
  local h = M.NO_SAVE
  if not h or self.save:flag(h.flag) ~= 1 then return end
  local pos = self.save:position()
  if pos and not (pos.group == h.group and pos.map == h.map) then self.save:write_flag(h.flag, 0) end
end

-- the held items as they were before the last battle come back on the Pokémon (by mon.ident) that ended it with none.
-- Only a battle counts: an item taken in the party menu stays taken.
local held_of = mon_lib.item
function G:_held(on, free)
  local m = self.mem
  if m.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) then self.battled = true; return end
  if not on then self.held, self.battled = nil, false; return end
  if not free then return end
  local n = m.read8(A.gPlayerPartyCount)
  if n > 6 then return end
  local now = {}
  for i = 0, n - 1 do
    local a = A.gPlayerParty + i * MON
    local mon = m.readRange(a, MON)
    local pid, otid = string.unpack("<I4I4", mon)
    local want = self.battled and self.held and self.held[mon_lib.ident(mon)]
    if want and want ~= 0 and held_of(mon) == 0 then
      local s = mon_lib.pack(mon, pid, otid, mon_lib.with_item(mon_lib.subs(mon), want))
      for k = 0, MON - 4, 4 do m.write32(a + k, (string.unpack("<I4", s, k + 1))) end
      mon = s
    end
    now[mon_lib.ident(mon)] = held_of(mon)
  end
  self.held, self.battled = now, false
end

--- A game was loaded (or started): what was seen of the party belongs to the game before it (an item given back now could be
--- one the loaded save has in the bag)
function G:reset()
  self.held, self.battled, self.ref, self.unbeaten, self.quiet = nil, false, nil, {}, nil
  self.gym5 = { wait = M.GYM5_WAIT }
end

--- A battle is seen from outside _tune too: the stub's hook is not in gMain during one, so tick (inside _tune) never runs then.
function G:watch()
  if self.mem.read32(A.gMain + 4) == (A.BattleMainCB2 | 1) then self.battled = true end
end

--- Every few frames. r: the rules in force; free: in the overworld and not in a pair battle. Sets self.ref.
---@param r table rules in force
---@param free boolean
---@param frame integer
function G:tick(r, free, frame)
  self:_held(r.held_restore, free)
  if not free then self.quiet, self.gym5.since = nil, nil return end -- a battle: whoever won it reads next
  if r.level_scale ~= "off" or r.wild_scaled ~= "off" then self.ref = M.party_ref(self.mem) end
  self:_national(r.national_dex or rnd.outside(r)) -- the randomizer turns it on by itself
  self:_celio()
  self:_left_out(frame)
  self:_fifth_gym(frame)
  self:_style(r.battle_style == "set")
  self:_options(r)
  self:_bikes(r.both_bikes, frame)
  self:_save_entry()
end

return M
