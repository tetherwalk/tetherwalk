-- SPDX-License-Identifier: GPL-3.0-or-later

-- Deliveries for both players. The Thumb code's gift_* hooks record what a script gave or
-- took away (additem, removeitem, givemon, giveegg); here we decide what the partner also receives and with which mailbox command it is
-- given in their game. Pure logic: the caller reads the mailbox and sends the messages.
local syms = require("data.symbols")
local mailbox = require("lib.mailbox")
local strings = require("lib.strings")
local K = syms.const
local G = mailbox.GIFT

local M = {}

local function set(list) local s = {} for _, v in ipairs(list) do s[v] = true end return s end
-- Per game (symbols.lua gifts, from tools/games/<id>.mjs). The TMs the 8 Gym Leaders give (the other TMs, like ground items and
-- ordinary gifts, belong to whoever receives them)
local LEADER_TM = set(syms.gifts.leader_tm)
-- The gift Pokémon each player chooses for themselves, so they are not replicated (Emerald: Birch's Johto starters after the
-- National Pokédex, VAR_DEX_UPGRADE_JOHTO_STARTER_STATE is per player; FireRed: Oak's starters and the Dojo's Hitmonlee/chan)
local OWN_CHOICE_MON = set(syms.gifts.own_choice)
-- The bikes: Emerald's two are swapped by Rydel (each keeps their own); FireRed's one bike is a key item like any other
local BIKES = syms.gifts.bikes
local IS_BIKE = #BIKES == 2 and set(BIKES) or {}

-- Key items each player picks for themselves (FireRed's Mt. Moon fossils): the partner has their own
local OWN_ITEM = set(syms.gifts.own_items or {})

-- The one-time gift Pokemon and eggs (symbols.lua gift_once): { map group, map number, done flag, hide flag, show flag },
-- 0 = none. Each player's own flags: the partner who is sent the gift gets theirs set, one who was away fetches it later
local ONCE = syms.gift_once or {}
local function int(v, lo, hi) return math.type(v) == "integer" and v >= lo and v <= hi and v or nil end

--- Whether a delivery (`gf`) is the TM of a Gym Leader.
---@param msg table
---@return boolean
function M.leader_tm(msg) return msg.k == G.ADD and LEADER_TM[msg.i] == true end

--- The other item of a choice between two (Emerald's bikes: the giver's flag says "one of them"), or nil.
---@param id integer?
---@return integer?
function M.other_choice(id)
  if not IS_BIKE[id] then return nil end
  return id == BIKES[1] and BIKES[2] or BIKES[1]
end

--- The index of the one-time gift given on this map, or nil.
---@param group integer
---@param num integer
---@return integer?
function M.once_at(group, num)
  for i, r in ipairs(ONCE) do if r[1] == group and r[2] == num then return i end end
  return nil
end

--- The flags of the one-time gift a message carries (`o`): done, and the hide flag or nil. nil for any other message.
---@param msg table
---@return integer? done
---@return integer? hide
function M.once_flags(msg)
  local r = (msg.k == G.MON or msg.k == G.EGG) and ONCE[int(msg.o, 1, #ONCE) or 0]
  if not r then return nil end
  return r[3], r[4] ~= 0 and r[4] or nil
end

--- The hide flags to clear: the game shows that object again once `show` is set and it was not taken (the Hall of Fame does
--- it in the game of whoever played it; a partner who joined later only adopted the flag).
---@param flag fun(id:integer):integer?
---@return integer[]
function M.unhide(flag)
  local out = {}
  for _, r in ipairs(ONCE) do
    if r[5] ~= 0 and flag(r[5]) == 1 and flag(r[3]) == 0 and flag(r[4]) == 1 then out[#out + 1] = r[4] end
  end
  return out
end

local function is_hm(id) return id >= K.ITEM_HM01 and id <= K.ITEM_HM08 end
local function is_bike(id) return IS_BIKE[id] == true end

--- e = { kind, id, item, n, pocket } (Box:gift_take). Returns the message for the partner, or nil if it belongs only to whoever received it.
--- HMs and key items: both players (u = only if they do not have it). Leader TMs: both. Removing a key item (handing in the Devon Goods,
--- a fossil...): also for the partner, except the bikes (each keeps their own). Gift Pokémon and eggs: both
--- players, each their own. own: the species the starter scripts give while rnd_starters is on (lib/randomizer.lua starter_gifts), each
--- player's own pick like the original starters in OWN_CHOICE_MON (the table is static, so a randomized starter must not be shared).
--- once: the one-time gift of the map it was given on (M.once_at), sent as `o`. sold: a Pokemon the player buys as often as they
--- pay (lib/guide.lua sold_again): the buyer's alone, as the items bought are.
---@param e table gift event
---@param own table<integer,boolean>?
---@param once integer?
---@param sold boolean?
---@param won boolean? the giver's script goes on after a trainer battle both players won (Coop.won_script)
---@return table? msg
function M.share(e, own, once, sold, won)
  if (e.kind == G.ADD or e.kind == G.REMOVE) and OWN_ITEM[e.id] then return nil end
  local function own_pick(id) return OWN_CHOICE_MON[id] or (own ~= nil and own[id] == true) end
  if e.kind == G.ADD then
    if e.pocket == K.POCKET_KEY_ITEMS or is_hm(e.id) then return { t = "gf", k = G.ADD, i = e.id, n = e.n, u = true } end
    if LEADER_TM[e.id] then return { t = "gf", k = G.ADD, i = e.id, n = e.n } end
    if won then return { t = "gf", k = G.ADD, i = e.id, n = e.n, w = true } end
  elseif e.kind == G.REMOVE then
    if e.pocket == K.POCKET_KEY_ITEMS and not is_bike(e.id) then return { t = "gf", k = G.REMOVE, i = e.id, n = e.n } end
  elseif e.kind == G.MON then
    if not own_pick(e.id) and (once or not sold) then return { t = "gf", k = G.MON, i = e.id, n = e.n, h = e.item, o = once } end
  elseif e.kind == G.CUSTOM then
    -- a hack's own give command (a custom give command): the partner's copy carries every field the hack chose
    if not own_pick(e.id) then
      local p = e.pay
      local ev, iv, mv = { p:byte(3, 8) }, { p:byte(9, 14) }, {}
      for k = 0, 3 do mv[k + 1] = string.unpack("<I2", p, 15 + k * 2) end
      return { t = "gf", k = G.MON, i = e.id, n = e.n, h = e.item, o = once,
        c = { b = e.ball, nt = e.nature, ab = p:byte(1), sh = p:byte(2), ev = ev, iv = iv, mv = mv } }
    end
  elseif e.kind == G.EGG then
    return { t = "gf", k = G.EGG, i = e.id, n = 0, o = once }
  end
  return nil
end

--- The bytes the stub reads for a custom gift (patches/coop.c gift_receive): ball, nature, ability, shiny, six EVs, six IVs, the four
--- moves as u16, or nil if the table is not valid. Every byte is a plain 0-255 value (ScriptGiveCustomMon's own sentinels included).
---@param c table
---@return string? bytes
function M.custom_payload(c)
  if type(c) ~= "table" then return nil end
  local out = { int(c.b, 0, 255), int(c.nt, 0, 255), int(c.ab, 0, 255), int(c.sh, 0, 1) }
  if not (out[1] and out[2] and out[3] and out[4]) then return nil end
  for _, key in ipairs({ "ev", "iv" }) do
    if type(c[key]) ~= "table" then return nil end
    for k = 1, 6 do
      local v = int(c[key][k], 0, 255)
      if not v then return nil end
      out[#out + 1] = v
    end
  end
  if type(c.mv) ~= "table" then return nil end
  local s = string.char(table.unpack(out))
  for k = 1, 4 do
    local v = int(c.mv[k], 0, 0xFFFF)
    if not v then return nil end
    s = s .. string.pack("<I2", v)
  end
  return s
end

--- The mailbox command (CMD_GIFT) that gives, in this game, what the partner received, or nil if the message is not valid.
---@param msg table
---@return table? command
function M.command(msg)
  local k, i, n = int(msg.k, G.ADD, G.EGG), int(msg.i, 1, 0x7FFF), int(msg.n, 0, 255)
  if not (k and i and n) then return nil end
  local c = { cmd = mailbox.CMD.GIFT, arg = k, x = i, y = 0, obj = n, gfx = 0 }
  if k == G.ADD and msg.u == true then
    c.gfx = 1
    c.y = M.other_choice(i) or 0 -- with one bike they no longer get the other
  elseif k == G.MON then
    c.y = int(msg.h, 0, 0x7FFF) or 0
    if msg.c ~= nil then
      local pay = M.custom_payload(msg.c)
      if not pay then return nil end
      c.gfx, c.pay = 2, pay
    end
  end
  return c
end

local function say(key, ...) return string.format(strings.get(key), ...) end

-- What a gift is called in a notice: the name read from the game's own table (names.item(id) / names.species(id) return nil when
-- this ROM's data carry no table), else a neutral phrase of the string table, with no number
local function item_what(id, names)
  local n = names and names.item and names.item(id)
  if n then return n end
  return strings.get(is_hm(id) and "gift.what_hm" or LEADER_TM[id] and "gift.what_tm" or "gift.what_key")
end

--- Notice for an HM or key item the story this game continues assumes (lib/reunite.lua); result = CMD_RESULT
---@param i integer item id
---@param result integer CMD_RESULT
---@param names table?
---@return string
function M.story_text(i, result, names)
  return say(result == 0 and "note.story_item" or "note.story_item_full", item_what(i, names))
end

--- Notice for the player who receives it; result = CMD_RESULT of the command.
---@param msg table
---@param result integer
---@param names table?
---@return string
function M.describe(msg, result, names)
  local what
  if msg.k == G.MON then
    what = names and names.species and names.species(msg.i) or strings.get("gift.what_mon")
  elseif msg.k == G.EGG then
    what = strings.get("gift.what_egg")
  else
    what = item_what(msg.i, names)
  end
  if msg.k == G.REMOVE then
    return result == 0 and say("note.gift_remove", what) or nil
  elseif msg.k == G.ADD then
    if result == 2 then return nil end -- already had it: nothing to report
    return say(result == 0 and "note.gift_add" or "note.gift_add_full", what)
  end
  return say(result == 0 and "note.gift_party" or result == 1 and "note.gift_pc" or "note.gift_none", what)
end

--- Objects on the current map that must be removed because the partner just set their flag. A flag in an
--- object's template is its "hidden" flag: set, the game never shows the object. So when a shared flag arrives set, every live object
--- of this map whose template carries it goes (the gift Pokemon's ball, a legendary, an NPC whose talk script ended in removeobject
--- and set its own flag, a cut tree if the flag were shared); nobody meets it twice. An object a local script is using right now
--- (`busy` = { [localId] = true }) stays: the script ends it its own way, and the flag is set here too for the next map load.
--- templates = { { local_id, gfx, flag } } (gMapHeader); objects = { { local_id, active, map, group } } (gObjectEvents);
--- set = { [flag] = true } with the flags the partner set. Returns the localIds.
---@param templates table[]
---@param objects table[]
---@param set table<integer,boolean>
---@param here table
---@param busy table<integer,boolean>?
---@return integer[] localIds
function M.taken_objects(templates, objects, set, here, busy)
  local out = {}
  for _, t in ipairs(templates) do
    if t.flag ~= 0 and set[t.flag] and not (busy and busy[t.local_id]) then
      for _, o in ipairs(objects) do
        if o.active and o.local_id == t.local_id and o.map == here.map and o.group == here.group then
          out[#out + 1] = t.local_id
          break
        end
      end
    end
  end
  return out
end

return M
