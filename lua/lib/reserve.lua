-- SPDX-License-Identifier: GPL-3.0-or-later

-- The trio's reserve replaces a beaten fighter. Pure rules, no memory: the stub's
-- pool rule (patches/coop.c trio_pool, pool_has_no_mons) mirrored for Lua and its tests, and the check of a reserve's choice
-- before it goes into the mailbox (lib/coop_reserve.lua writes it there).
--
-- The battle party of a trio pick battle: battler 0 (link id 0, the first fighter) owns slots 0-1, battler 2 (the second) slots
-- 3-4, the reserve's two sit in 2 and 5 (lib/pair.lua M.arrange). While both fighters stand nobody sends the reserve's out.
-- The first fighter whose own two are down claims them (RESERVE_FOR = battler + 1): from then on that battler's pool is 2 and 5.
-- A double KO goes to battler 0, which the engine asks first (HasNoMonsToSwitch in battler order). Slots are 0-based here.
local M = {}

-- Controller commands (pret's CONTROLLER_*) the reserve answers, and the native replies' values
M.CHOOSEACTION, M.CHOOSEMOVE, M.OPENBAG, M.CHOOSEPOKEMON = 18, 20, 21, 22
M.KIND = { [18] = "action", [20] = "move", [21] = "item", [22] = "mon" }
M.ACTION_MOVE, M.ACTION_ITEM, M.ACTION_SWITCH = 0, 1, 2 -- B_ACTION_USE_MOVE, B_ACTION_USE_ITEM, B_ACTION_SWITCH
-- The items a reserve may use in a trio battle (pret's ids, the same in every game the stub's reserve_ctrl exists in): what the
-- engine's own in-battle bag lists for a Pokemon that is out: healing, status cures, the X items, Dire Hit and Guard Spec, and the
-- revives (which take a FAINTED lent Pokemon, where every other item takes one that stands). Not the Poke Balls (a trainer's
-- Pokemon cannot be caught).
M.REVIVES = { [24] = true, [25] = true } -- Revive, Max Revive
M.ITEM_LIST = { 13, 22, 21, 20, 19, 26, 27, 28, 29, 14, 15, 16, 17, 18, 23, 24, 25, 75, 76, 77, 78, 79, 74, 73 }
M.ITEMS = {}
for _, id in ipairs(M.ITEM_LIST) do M.ITEMS[id] = true end
M.SLOT_SHIFT = 12 -- an item's mailbox value: the item in the low 12 bits, the party slot above (patches/coop.c reserve_ctrl)
M.NO_MON = 6                          -- PARTY_SIZE: the party screen cancelled (CHOOSEPOKEMON's "back")
-- CHOOSEPOKEMON's case (buffer A[1], low nibble): the native screen only says "can't switch" (trapped, or an ability)
M.CANT_SWITCH = { [2] = true, [4] = true } -- PARTY_ACTION_CANT_SWITCH, PARTY_ACTION_ABILITY_PREVENTS
M.RESERVE_SLOTS = { 2, 5 }

--- The party slots battler `b` may send out. In a trio battle the trio's rule applies: each fighter owns two slots, the reserve's two (2 and 5) go to the fighter who claimed them.
---@param trio boolean true in a trio battle
---@param rf integer RESERVE_FOR: 0 = unclaimed, else the claiming battler + 1
---@param b integer battler id
---@return integer[] slots 0-based party slots
function M.pool(trio, rf, b)
  if not trio then return { 0, 1, 2, 3, 4, 5 } end
  if rf == b + 1 then return { 2, 5 } end
  return b == 0 and { 0, 1 } or { 3, 4 }
end

--- True when party slot `i` is in battler `b`'s pool.
---@param trio boolean
---@param rf integer RESERVE_FOR
---@param b integer battler id
---@param i integer party slot
---@return boolean
function M.in_pool(trio, rf, b, i)
  for _, s in ipairs(M.pool(trio, rf, b)) do if s == i then return true end end
  return false
end

--- The reserve claim after a turn's faints. Once claimed it stays: a second fighter beaten later claims nothing.
---@param alive fun(slot:integer):boolean true when the party slot can fight
---@param rf integer current RESERVE_FOR
---@param down table<integer,boolean> battlers whose fighter fainted this turn
---@return integer rf the new RESERVE_FOR
function M.claim(alive, rf, down)
  if rf ~= 0 then return rf end
  for _, b in ipairs({ 0, 2 }) do -- battler 0 first: the engine's order, and the double KO's rule
    if down[b] then
      local any = false
      for _, i in ipairs(M.pool(true, 0, b)) do any = any or alive(i) end
      if not any then return b + 1 end
    end
  end
  return 0
end

--- True when battler `b` can still send someone out (the stub's pool_count, without the field and the chosen ones).
---@param alive fun(slot:integer):boolean
---@param trio boolean
---@param rf integer RESERVE_FOR
---@param b integer battler id
---@return boolean
function M.has_any(alive, trio, rf, b)
  for _, i in ipairs(M.pool(trio, rf, b)) do if alive(i) then return true end end
  return false
end

--- Checks the reserve's choice against what the battle allows. An action with all four moves out of PP is still a move: the engine then uses Struggle and asks for no move.
---@param kind string the request: "action", "move", "item" or "mon"
---@param c table the choice
---@param ctx table { moves = { { id, pp } x4 } of the battler on the field, field = { [slot] = true } slots on the field, alive = fun(slot):boolean, pool = slots the battler may send out, foes = { [battler] = true } foes still standing, cant = the switch is refused (trapped), items = the stub can use items here }
---@return integer|nil value the mailbox value, or nil when refused
---@return table|string|nil follow_up the follow-up answer of an action (its move or Pokemon, kept for the next command), or the reason when `value` is nil
function M.check(kind, c, ctx)
  if type(c) ~= "table" then return nil, "no choice" end
  local function move()
    local k = math.tointeger(c.m)
    local mv = k and ctx.moves[k + 1]
    if not (mv and mv.id ~= 0 and mv.pp > 0) then return nil, "that move cannot be used" end
    local tg = math.tointeger(c.tg)
    if tg == nil then -- the native cursor's default: the first foe standing
      tg = ctx.foes[1] and 1 or ctx.foes[3] and 3 or 1
    end
    if tg < 0 or tg > 3 then return nil, "no such target" end
    return k | tg << 8
  end
  local function mon()
    local p = math.tointeger(c.p)
    local ok = false
    for _, s in ipairs(ctx.pool) do ok = ok or s == p end
    if not (ok and ctx.alive(p) and not ctx.field[p]) then return nil, "that Pokemon cannot come in" end
    return p
  end
  local function item()
    local i, p = math.tointeger(c.i), math.tointeger(c.p)
    if not (ctx.items and i and M.ITEMS[i]) then return nil, "that item cannot be used here" end
    local ok = false
    for _, s in ipairs(ctx.pool) do ok = ok or s == p end
    if not (ok and (ctx.alive(p) ~= (M.REVIVES[i] == true))) then return nil, "that Pokemon cannot take it" end
    return i | p << M.SLOT_SHIFT
  end
  if kind == "action" then
    if c.a == "item" then
      if c.i == nil then return ctx.items and M.ACTION_ITEM or nil, "no items here" end
      local v, why = item()
      if not v then return nil, why end
      return M.ACTION_ITEM, { kind = "item", v = v }
    elseif c.a == "move" then
      local usable = false
      for _, mv in ipairs(ctx.moves) do usable = usable or (mv.id ~= 0 and mv.pp > 0) end
      if not usable then return M.ACTION_MOVE end -- Struggle
      if c.m == nil then return M.ACTION_MOVE end -- the move comes with its own request
      local v, why = move()
      if not v then return nil, why end
      return M.ACTION_MOVE, { kind = "move", v = v }
    elseif c.a == "switch" then
      if ctx.cant then return nil, "it cannot switch now" end
      if c.p == nil then return M.ACTION_SWITCH end
      local v, why = mon()
      if not v then return nil, why end
      return M.ACTION_SWITCH, { kind = "mon", v = v }
    end
    return nil, "no such action"
  elseif kind == "move" then
    return move()
  elseif kind == "item" then
    return item()
  elseif kind == "mon" then
    return mon()
  end
  return nil, "no such request"
end

return M
