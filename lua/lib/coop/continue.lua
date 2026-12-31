-- SPDX-License-Identifier: GPL-3.0-or-later

-- "Continue from my game" (the partner's menu, beside Reunite; only with separate stories): one player offers the story of their own saved
-- game, the other goes on from there. This is what it does to the game that receives (the talk is in lib/trade.lua, Trade:_continue_*): a
-- "before" copy, the story it lacks, and the items that story assumes or no longer lets the player collect. The team, the boxes, the
-- money, the Pokédex, the trainer and the rest of the bag are neither sent nor written: money could be made by repeating it, and "seen"
-- and "caught" are what this player did. What a player was given never counts as given without the item (lib/coop/continue_marks.lua).
-- Every write is held in `self.onward` until the joint save has it: with no save, exactly those writes are taken back.
local flagsync = require("lib.flagsync")
local reunite = require("lib.reunite")
local gifts = require("lib.gifts")
local pair = require("lib.pair")
local policy = require("lib.flagpolicy")
local marks = require("lib.coop.continue_marks")
local rules = require("lib.gamerules")
local syms = require("data.symbols")
local C = require("lib.coop.common")
local A, Coop = syms.addr, C.Coop

local function bytes(h, n) return type(h) == "string" and #h == 2 * n and not h:find("%X") and pair.unhex(h) or nil end
local MAX_VAR = 100 -- the highest value the games' own scripts give a shared story var (FireRed's Victory Road); more is no story

--- Whether this game offers and takes a story at all: the stories are separate (together there is nothing to bring) and it is known,
--- mark by mark, what its story gives. Radical Red's is read only in part (lib/coop/continue_marks.lua).
---@return boolean
function Coop:_continue_ok()
  return policy.individual and marks.continues() ~= nil and self:_partner_ok() and not self:_ql_replaying()
end

-- The ground floor of a Pokémon Center: only there does the game run its wireless room task
local function in_center(m)
  for i = 0, 15 do
    local t = A.gTasks + i * 0x28 -- func +0, isActive +4
    if m.read8(t + 4) ~= 0 and m.read32(t) == (A.Task_InitUnionRoom | 1) then return true end
  end
  return false
end

--- Whether this player can offer from where they stand. Away from a Pokémon Center the story may be half-way through something (a trip,
--- a locked door), and who receives it would never see the rest of that scene.
---@return boolean
function Coop:_continue_here() return in_center(self.env.mem) end

--- What goes to the partner: this game's story. Nothing of the team, the bag, the money, the Pokédex or the trainer.
---@return table? state { f, v }: hex blocks; nil when there is no whole game to read now
function Coop:_continue_state()
  if self:_ql_replaying() then return nil end -- the recap's replayed values are not this story
  self:_once_unhide()
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not (f and v) then return nil end
  return { f = flagsync.hex(marks.whole(f)), v = flagsync.hex(v) }
end

--- The "before" copy of this game, before anything of an offer opens here (a copy with our script open would load into it).
---@return table? change the store's { done, undo }
---@return string? why "busy" (not still, or an item is on its way), "place" (not in a Pokémon Center) or "copy" (it could not be written)
function Coop:_continue_keep()
  if #self.gift_q > 0 or next(self.mark_wait) ~= nil or self:_ql_replaying() then return nil, "busy" end
  -- the map is not read again: anywhere else the player could be left behind a door or a person the new story puts there
  if not in_center(self.env.mem) then return nil, "place" end
  if not self.cp then return nil, "copy" end
  if not self:_cp_still(true) then return nil, "busy" end
  local change = self:_cp_keep()
  if not change then return nil, "copy" end
  return change
end

--- What the partner's game brings to this one. Nothing is written yet, but the bag as it is now is held from here on.
---@param msg table { f, v } as the partner sent it
---@return integer[]? items the ids to put in the bag first, one of each
---@return string? why "invalid", "same" (nothing new), "apart" (each story has scenes the other lacks) or "early" (no Pokémon or Pokédex yet)
function Coop:_continue_plan(msg)
  self.onward = nil
  local s, t = self.save, marks.continues()
  local all = { flags = bytes(msg.f, flagsync.FLAG_BYTES), vars = bytes(msg.v, flagsync.VAR_BYTES) }
  if not (all.flags and all.vars and t and policy.individual) or self:_ql_replaying() then return nil, "invalid" end
  for i = 0, policy.VARS_COUNT - 1 do
    if policy.base_var(i) and marks.var(all.vars, i) > MAX_VAR then return nil, "invalid" end
  end
  all.flags = marks.whole(all.flags)
  self:_once_unhide()
  local now, bag = { flags = s:flags_raw(), vars = s:vars_raw() }, s:bag_raw()
  if not (now.flags and now.vars and bag) then return nil, "invalid" end
  local function has(id)
    local other = gifts.other_choice(id) -- either bike is "the bike"
    return s:item_count(id) > 0 or other ~= nil and s:item_count(other) > 0
  end
  local mine, theirs, given, more = marks.sort(t, now, all, has)
  local fch, vch = reunite.onward(mine, theirs)
  if not fch then return nil, "apart" end
  if #fch + #vch == 0 then return nil, "same" end
  -- a game with no Pokémon would take "the starter was given" and never get one, and one with no Pokédex the scene that gives it
  if self.env.mem.read8(A.gPlayerPartyCount) == 0 or marks.bit(now.flags, t.dex) == 0 then return nil, "early" end
  local items, spent = {}, {}
  for _, id in ipairs((reunite.gifts(mine.flags, theirs.flags))) do if not has(id) then items[#items + 1] = id end end
  table.move(more, 1, #more, #items + 1, items)
  table.move(given, 1, #given, #fch + 1, fch)
  for _, u in ipairs(t.spent) do
    if marks.bit(all.flags, u[2]) == 1 and marks.bit(now.flags, u[2]) == 0 then spent[u[1]] = true end
  end
  for _, c in ipairs(fch) do c[3] = marks.bit(now.flags, c[1]) end
  for _, c in ipairs(vch) do c[3] = marks.var(now.vars, c[1]) end
  local nat = marks.national(now.flags, all.flags, rules.FLAG_NATIONAL)
  self.onward = { life = self.life, n = self:_n(), bag = bag, fch = fch, vch = vch, spent = spent, nat = nat }
  return items
end

-- The bag without what that story has already handed over
local function hand_over(s, spent)
  local b, out = s:bag_raw(), {}
  for i = 1, #b, 4 do out[#out + 1] = spent[(string.unpack("<I2", b, i))] and "\0\0\0\0" or b:sub(i, i + 3) end
  return s:set_bag_raw(table.concat(out))
end

--- The items are in the bag: the story goes in, all in this frame.
---@return boolean ok
function Coop:_continue_write()
  local c, s, m = self.onward, self.save, self.env.mem
  if not c or c.life ~= self.life or not s:overworld() then return false end
  if next(c.spent) and not hand_over(s, c.spent) then return false end
  for _, f in ipairs(c.fch) do s:write_flag(f[1], f[2]) end
  for _, v in ipairs(c.vch) do s:write_var(v[1], v[2]) end
  if c.nat then
    local sb2 = m.read32(A.gSaveBlock2Ptr)
    c.dex = { magic = m.read8(sb2 + rules.SB2_DEX_MAGIC), mode = m.read8(sb2 + rules.SB2_DEX_MODE), var = s:var(rules.VAR_NATIONAL) }
    rules.national(m, s, true)
  end
  c.wrote = true
  self.env.log(string.format("continue: this game goes on from the partner's (%d flags, %d vars)", #c.fch, #c.vch))
  return true
end

--- No save has it: what was written is taken back, and only that. After a reset or a load there is nothing to take back: the game
--- read its own save again.
function Coop:_continue_undo()
  local c, s, m = self.onward, self.save, self.env.mem
  self.onward = nil
  if not c or c.life ~= self.life or not s:overworld() then return end
  s:set_bag_raw(c.bag)
  s:write_var(C.M.SAVE_VAR, c.n) -- the joint save that was not made had given its number
  if not c.wrote then return end
  for _, f in ipairs(c.fch) do s:write_flag(f[1], f[3]) end
  for _, v in ipairs(c.vch) do s:write_var(v[1], v[3]) end
  if c.dex then
    local sb2 = m.read32(A.gSaveBlock2Ptr)
    m.write8(sb2 + rules.SB2_DEX_MAGIC, c.dex.magic)
    m.write8(sb2 + rules.SB2_DEX_MODE, c.dex.mode)
    s:write_var(rules.VAR_NATIONAL, c.dex.var)
    s:write_flag(rules.FLAG_NATIONAL, 0)
  end
  self.env.log("continue: not saved, this game is as it was")
end

--- The save has it: nothing to take back any more.
function Coop:_continue_saved() self.onward = nil end
