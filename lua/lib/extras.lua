-- SPDX-License-Identifier: GPL-3.0-or-later

-- Convenience (never flags the save) and the actions of cheat mode.
-- Everything here is this player's own game. The stub does the engine work (CMD_HEAL_PARTY, CMD_PC, CMD_GIFT, the flee bit of
-- the rules byte); this module decides what to ask for and when. Commands wait in a queue and go out one per frame, when
-- the player is free, through the same mailbox as everything else (lib/coop.lua marks them extra = true).
local cheats = require("lib.cheats")
local strings = require("lib.strings")
local mailbox = require("lib.mailbox")
local rules = require("lib.rules")
local policy = require("lib.flagpolicy")
local syms = require("data.symbols")
local K, CMD, G = syms.const, mailbox.CMD, mailbox.GIFT

local M = {}
M.FPS = 60
M.STOCK = 99          -- Rare Candies and Balls are kept at this many
M.RETRY = 600         -- frames before trying a top-up again (the bag was full)
M.REPEL = 250         -- steps of Repel the var is kept at
M.REPEL_LOW = 100
M.MAX_ITEM = (K.ITEMS_COUNT or 377) - 1 -- ITEMS_COUNT - 1 (the data's, pret's by default)
M.BALLS = { K.ITEM_POKE_BALL, K.ITEM_GREAT_BALL, K.ITEM_ULTRA_BALL }
-- the steps a Repel sets -> the item (pret ITEM_REPEL 86, ITEM_SUPER_REPEL 83, ITEM_MAX_REPEL 84); renewed at this many
M.REPEL_KINDS = { [100] = K.ITEM_REPEL or 86, [200] = K.ITEM_SUPER_REPEL or 83, [250] = K.ITEM_MAX_REPEL or 84 } -- another engine's ids from its data
M.RENEW_AT = 3
local REPEL_VAR = K.VAR_REPEL_STEP_COUNT - policy.VARS_START
local CHEAT_RULE = { cheat_flee = "flee", cheat_candies = "candies", cheat_balls = "balls" }

local Extras = {}
Extras.__index = Extras

--- save = lib/save.lua; tbl = function() -> the live rules table (coop.pair.rules)
---@param save table lib/save.lua object
---@param tbl fun():table live rules table
---@return table extras
function M.new(save, tbl)
  return setmetatable({ save = save, tbl = tbl, q = {}, heal_at = nil, retry = 0, repel = false, repel_kind = nil, cap_on = false },
    Extras)
end

--- The player's own rules; the cheat ones count only if the save is flagged
---@return table rules read only
function Extras:effective()
  local own = rules.view(self.tbl())
  if cheats.on(self.save) then return own end
  if self.plain_of ~= own then
    local r = rules.merge(own)
    for k in pairs(CHEAT_RULE) do r[k] = false end
    self.plain_of, self.plain = own, r
  end
  return self.plain
end

--- Changes one setting of this player. A cheat setting needs cheat mode (and is logged); the rest never touch the save.
---@param k string
---@param v any
---@return boolean ok
---@return string? reason
function Extras:set_rule(k, v)
  if not rules.valid(k, v) then return false, "unknown setting or not one of its values" end
  local kind = CHEAT_RULE[k]
  if kind and v then
    if not cheats.on(self.save) then return false, "cheat mode is off" end
    cheats.record(self.save, kind)
  end
  self.tbl()[k] = type(v) == "number" and math.tointeger(v) or v
  rules.touch()
  return true
end

function Extras:_queued(what, item)
  for _, c in ipairs(self.q) do
    if c.what == what and (item == nil or c.item == item) then return true end
  end
  return false
end

function Extras:_queue(c)
  c.extra = true
  self.q[#self.q + 1] = c
end

--- Heal the party anywhere. false, reason[, seconds left]
---@param frame integer
---@return boolean ok
---@return string? reason
function Extras:heal(frame)
  local r = self:effective()
  if not r.conv_heal then return false, "off" end
  if self.heal_at and frame < self.heal_at then return false, "cooldown", math.ceil((self.heal_at - frame) / M.FPS) end
  if self:_queued("heal") then return false, "already requested" end
  self.heal_at = frame + r.conv_heal_cooldown * M.FPS
  self:_queue({ cmd = CMD.HEAL_PARTY, arg = 1, what = "heal" })
  return true
end

--- The PC from anywhere: items = false: the Pokémon storage; true: the item storage.
---@param items boolean true: item storage
---@return boolean ok
---@return string? reason
function Extras:pc(items)
  if not self:effective().conv_pc then return false, "off" end
  if self:_queued("pc") then return false, "already requested" end
  self:_queue({ cmd = CMD.PC, arg = items and 1 or 0, what = "pc" })
  return true
end

-- ---- cheat actions (the save must be flagged) ------------------------------------------------------------------

local function need(self)
  if not cheats.on(self.save) then return false, "cheat mode is off" end
  return true
end

--- Any item, any quantity (the bag's own limits apply: AddBagItem refuses what does not fit)
---@param id integer
---@param n integer
---@return boolean ok
---@return string? reason
function Extras:give_item(id, n)
  local ok, why = need(self)
  if not ok then return false, why end
  if math.type(id) ~= "integer" or id < 1 or id > M.MAX_ITEM or math.type(n) ~= "integer" or n < 1 or n > 999 then
    return false, "invalid item or quantity"
  end
  while n > 0 do -- a command carries at most 255
    local c = math.min(n, 255)
    self:_queue({ cmd = CMD.GIFT, arg = G.ADD, x = id, y = 0, obj = c, gfx = 0, what = "give", item = id })
    n = n - c
  end
  cheats.record(self.save, "items")
  return true
end

--- Money: sets it (or adds to it) up to 999,999
---@param amount integer
---@param add boolean?
---@return boolean ok
---@return string? reason
function Extras:money(amount, add)
  local ok, why = need(self)
  if not ok then return false, why end
  local cur = self.save:money()
  if not cur or math.type(amount) ~= "integer" then return false, "no game loaded or invalid amount" end
  self.save:set_money(add and cur + amount or amount)
  cheats.record(self.save, "money")
  return true
end

--- Badge i (1-8) given or taken away
---@param i integer 1-8
---@param on boolean
---@return boolean ok
---@return string? reason
function Extras:badge(i, on)
  local ok, why = need(self)
  if not ok then return false, why end
  if math.type(i) ~= "integer" or i < 1 or i > 8 then return false, "badge 1-8" end
  self.save:write_flag(K.FLAG_BADGE08_GET - 8 + i, on and 1 or 0)
  cheats.record(self.save, "badges")
  return true
end

-- ---- per frame ----------------------------------------------------------------------------------------------

--- Direct writes, in the overworld: the infinite Repel keeps the counter up. a Repel about to run out (RENEW_AT steps left)
--- is renewed with one more of the kind last used, taken from the bag (the counter is set once the bag gave it).
function Extras:tick()
  local r = self:effective()
  local on = r.conv_repel
  local v = self.save:var(REPEL_VAR)
  if not v then return end
  if M.REPEL_KINDS[v] then self.repel_kind = v end
  local kind = self.repel_kind and M.REPEL_KINDS[self.repel_kind]
  if r.own_repel_renew and not on and kind and v > 0 and v <= M.RENEW_AT and not self.renewing
      and (self.save:item_count(kind) or 0) > 0 then
    self.renewing = true -- until the command is done (it leaves the queue before that)
    self:_queue({ cmd = CMD.GIFT, arg = G.REMOVE, x = kind, y = 0, obj = 1, gfx = 0, what = "renew", item = kind, steps = self.repel_kind })
  end
  if on and v < M.REPEL_LOW then
    self.save:write_var(REPEL_VAR, M.REPEL)
    self.repel = true
  elseif not on and self.repel then
    self.save:write_var(REPEL_VAR, 0)
    self.repel = false
  end
end

function Extras:_stock(id, what)
  local have = self.save:item_count(id)
  local n = have and cheats.topup(have, M.STOCK) or 0
  if n > 0 and not self:_queued("stock", id) then
    self:_queue({ cmd = CMD.GIFT, arg = G.ADD, x = id, y = 0, obj = n, gfx = 0, what = "stock", item = id, kind = what })
  end
end

--- A command in flight was dropped unanswered (the map reloaded or a save was loaded): what waited for it may ask again
function Extras:dropped()
  self.renewing, self.unholding = nil, nil
end

--- The game they were asked in is gone (a reset, a save was loaded): the commands still waiting are not for the loaded one
function Extras:forget_orders()
  self.q, self.renewing, self.unholding = {}, nil, nil
  self.heal_at = nil -- nor was the heal whose cooldown is running
end

--- The next command, with the player free (overworld, no script): the stock top-ups first decide whether they are due
---@param free boolean
---@param frame integer
---@return table? command
function Extras:plan(free, frame)
  if not free then return nil end
  if frame >= self.retry and frame % 30 == 0 then
    local r = self:effective()
    if r.cheat_candies then self:_stock(K.ITEM_RARE_CANDY, "candies")
    elseif r.conv_candies and self.cap_on then self:_stock(K.ITEM_RARE_CANDY, "conv") end -- (cap_on: set by Coop:_tune)
    if r.cheat_balls then for _, id in ipairs(M.BALLS) do self:_stock(id, "balls") end end
  end
  return table.remove(self.q, 1)
end

--- The command c finished with this CMD_RESULT. Returns a notice for the player, or nil.
---@param c table command
---@param result integer CMD_RESULT
---@param frame integer
---@return string? notice
function Extras:done(c, result, frame)
  if c.what == "stock" then
    if result ~= 0 then self.retry = frame + M.RETRY elseif c.kind ~= "conv" then cheats.record(self.save, c.kind) end
  elseif c.what == "renew" then
    self.renewing = nil
    if result == 0 then
      self.save:write_var(REPEL_VAR, c.steps)
      return strings.get("note.repel")
    end
  elseif c.what == "give" then
    if result ~= 0 then return strings.get("note.bag_full") end
  elseif c.done then -- the order says itself what its result means (lib/challenge.lua)
    return c.done(result)
  elseif c.what == "heal" then
    if result == 0 then return strings.get("note.heal_done") end
  elseif c.what == "pc" then
    if result ~= 0 then return strings.get("note.pc_fail") end
  end
  return nil
end

return M
