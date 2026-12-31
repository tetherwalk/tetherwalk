-- SPDX-License-Identifier: GPL-3.0-or-later

-- "Continue from my game" (lib/coop/continue.lua) and Reunite (M.adopt): what to do with each flag that says "this player was given
-- something". The rule: such a mark never enters a game without its thing. Three kinds, read off the giver's script in each game:
--   left   the giver stands there in any later story: the mark stays out, and the player collects it as always. In-game trades and move
--          tutors too: what they give goes to one Pokémon, which nobody receives here.
--   give   the story takes the giver away, or the item was a scene's: the mark goes in and the item with it.
--   the HMs and key items a story assumes are lib/reunite.lua's (M.gifts), and every other flag is story and travels as it is.
-- Flag and var numbers of the games' own scripts (pret flags.h / vars.h, reference only). A game with no table is not offered the entry.
local policy = require("lib.flagpolicy")
local reunite = require("lib.reunite")
local K = require("data.symbols").const
local M = {}

M.FLAG, M.ITEM = 1, 2

-- give: { flag, item, n = how many (a thing one can have many of: given even with some in the bag), ends = the flag that says it was
--   handed over, unless = an item that still buys it: with that in the bag the player gets it from the giver,
--   hide = { flags } the giver does not read the mark and gives it to whoever finds them there: these hide them (M.gone); with no `hide`
--   the giver reads the mark or is a trainer who gives it on losing, var = the var that says the scene which gives it is over,
--   clear = { flags } what the giver's script shows again on giving it }
-- one_of: a choice; who has made theirs keeps it. scenes: { var, value, item, n, hide, clear }, a gift whose only mark is a scene's var.
-- far: { var }, a thing handed over that nobody asks for again: like a give's `var` and a scene's, the join merge keeps the furthest.
-- fossils: { item, species, mark, state var, which var, which = this one }, a Pokemon each player has revived once (M.had).
-- over: { [item] = { var, value } }, a key item that is of no use from there on (M.had).
-- spent: { item, flag }, handed over in that story: it leaves the bag. left_vars: { index }, vars that go with a mark that is left.
-- moved: { flag, var, value }, a hide flag set from the start that the story clears when the var gets there, and taking the thing sets
--   again: whose var is there keeps their own; a giver who is there passes it clear, so the receiver finds the thing.
-- bag: those of `left` whose giver hands over a thing of the bag nobody else is given: with a full pocket the giver keeps it (M.live).
-- things: { [mark] = item }, those of `left` whose item is delivered to the partner too (a key item, an HM): the mark goes in with it.
-- live: as `give`, for M.live alone.
M.EMERALD = {
  dex = 0x861,
  bag = {
    0x5C, 0x79, 0x84, 0x85, 0x8C, 0xC0, 0xC8, 0xC9, 0xCA, 0xCB, 0xCC, 0xD5, 0xDF, 0xE7, 0xE8, 0xEA, 0xEB, 0xF6, 0xF8, 0xF9, 0xFA, 0xFB, 0xFC,
    0xFE, 0x105, 0x106, 0x108, 0x109, 0x110, 0x113, 0x114, 0x115, 0x116, 0x117, 0x118, 0x11A, 0x11B, 0x121, 0x126, 0x129, 0x12B, 0x1D2,
    0x3B8, 0x3B9, 0x3BA, 0x3BB, 0x3BC, 0x3BD, 0x3BE, 0x3BF,
  },
  things = { [0x151] = 372 }, -- the Powder Jar
  live = { { 0x90, 3, n = 1 } }, -- the Great Ball of Petalburg Woods
  left = {
    0x79, 0x83, 0x84, 0x85, 0x8C, 0x96, 0xC0, 0xC8, 0xC9, 0xCA, 0xCB, 0xCC, 0xD5, 0xDF, 0xE1, 0xE2, 0xE7, 0xE8, 0xEA, 0xEB, 0xEC, 0xED, 0xEE,
    0xF5, 0xF6, 0xF8, 0xF9, 0xFA, 0xFB, 0xFC, 0xFE, 0x105, 0x106, 0x108, 0x109, 0x10B, 0x110, 0x113, 0x114, 0x115, 0x116, 0x117, 0x118,
    0x11A, 0x11B, 0x121, 0x126, 0x129, 0x12B, 0x151, 0x5C, 0x1D1, 0x1D2, 0x3B8, 0x3B9, 0x3BA, 0x3BB, 0x3BC, 0x3BD, 0x3BE, 0x3BF,
    0x99, 0x9A, 0x9B, 0x9C, -- in-game trades
    0x1B1, 0x1B2, 0x1B3, 0x1B4, 0x1B5, 0x1B6, 0x1B7, 0x1B8, 0x1B9, 0x1BA, -- move tutors
    0x13A, 0x13B, 0x13C, 0x1AE, 0x1AF, 0x1B0, 0x1DB, 0x8B3, 0x8D5, 0x8D6, 0x8E0, -- the event tickets and where they lead
    0x1E4, 0x1E5, 0x1E6, 0x1E7, 0x1E8, 0x1E9, 0x1EA, 0x1EB, 0x1EC, 0x1ED, 0x1EE, 0x1EF, 0x1F0, 0x1F1, 0x1F2, 0x1F3, -- Mystery Gift
    0x86, 0x10E, -- the egg at that player's Day Care, and their Contest painting
    0x2DF, 0x2E0, 0x2F6, 0x2F7, 0x2F9, 0x2FA, 0x310, 0x311, 0x331, 0x332, -- Littleroot's two houses, laid out by the player's gender
    0x21, 0x22, -- the story's side of this player's game (lib/story_side.lua)
  },
  moved = { { 0x36A, 0xCB, 2 } },
  left_vars = { 0xB7, 0xBE, 0xC5 }, -- the scarves, the Soot Sack and the glass being made, the fossil being revived
  give = {
    { 0x60, 331, hide = { 0x3C0 }, clear = { 0x3B4 } }, { 0xD1, 312 }, { 0xBD, 335, hide = { 0x341 } },
    { 0x100, 9, n = 1, hide = { 0x3B3 }, clear = { 0x3B5 } }, { 0x104, 337 }, { 0x10D, 334, hide = { 0x3C5 } }, { 0xE6, 324 },
    { 0xE5, 315, unless = 280 }, { 0x14F, 286, hide = { 0x3C3, 0x3C4 }, var = 0xCB }, { 0x150, 287, hide = { 0x3C3, 0x3C4 }, var = 0xCB },
  },
  fossils = { { 286, 388, 0x10B, 0xC4, 0xC5, 1 }, { 287, 390, 0x10B, 0xC4, 0xC5, 2 } },
  one_of = { 0x14F, 0x150 },
  scenes = { { 0x5A, 5, 3, n = 1 } }, -- the Great Ball for the Devon Goods
  spent = { { 269, 0x95 }, { 274, 0xBD } },
}
M.FRLG = {
  dex = 0x829,
  bag = { 0x230, 0x236, 0x245, 0x247, 0x250, 0x256, 0x25B, 0x294, 0x295, 0x296, 0x29C, 0x2D7, 0x2D9, 0x2E2, 0x2FA, 0x2FD },
  things = { [0x241] = 352, [0x25E] = 354, [0x2A6] = 369, [0x2BB] = 372 }, -- the Bike Voucher, the Old Amber, the Tea, the Powder Jar
  left = {
    0x230, 0x236, 0x2D7, 0x245, 0x247, 0x250, 0x256, 0x25B, 0x25E, 0x26E, 0x26F, 0x270, 0x294, 0x295, 0x296, 0x29C, 0x2A6, 0x2BB, 0x2D9,
    0x2E2, 0x2EC, 0x2ED, 0x2EE, 0x2FA, 0x2FD,
    0x248, 0x24A, 0x24B, 0x24D, 0x251, 0x257, 0x274, 0x275, 0x276, -- in-game trades
    0x2C0, 0x2C1, 0x2C2, 0x2C3, 0x2C4, 0x2C5, 0x2C6, 0x2C7, 0x2C8, 0x2C9, 0x2CA, 0x2CB, 0x2CC, 0x2CD, 0x2CE, 0x2DE, 0x2DF, 0x2E0, 0x2E1, -- move tutors
    0x2A7, 0x2A8, 0x2A9, 0x2F0, 0x2F1, 0x84A, 0x84B, -- the event tickets and where they lead
    0x3D8, 0x3D9, 0x3DA, 0x3DB, 0x3DC, 0x3DD, 0x3DE, 0x3DF, 0x3E0, 0x3E1, 0x3E2, 0x3E3, 0x3E4, 0x3E5, 0x3E6, 0x3E7, -- Mystery Gift
    0x266, -- the egg at that player's Day Care
  },
  left_until = { [0x241] = 0x271 }, -- the Bike Voucher, until it was handed over for the Bicycle
  left_vars = { 0x69 }, -- the fossil being revived
  give = {
    { 0x23F, 316, hide = { 0x3B }, var = 0x7D }, { 0x298, 314 }, { 0x29B, 363, var = 0x52 }, { 0x2A5, 356, hide = { 0x36 } }, { 0x2FB, 94, n = 1 },
    { 0x2FC, 19, n = 1 }, { 0x845, 367, ends = 0x846, var = 0x76 }, { 0x846, 368, var = 0x76 }, { 0x2DD, 373, ends = 0x846, hide = { 0x8A } },
    { 0x2DC, 374, ends = 0x844 },
  },
  scenes = { { 0x58, 2, 361 }, { 0x51, 2, 366 }, { 0x6B, 1, 110, n = 1 }, { 0x79, 2, 147, n = 1, hide = { 0x7A }, clear = { 0x75 } } }, -- Town Map, Teachy TV, Nugget, a Berry
  far = { 0x62 }, -- the Saffron gates, once one guard had the Tea
  fossils = { { 357, 138, 0x2ED, 0x6A, 0x69, 1 }, { 358, 140, 0x2EC, 0x6A, 0x69, 2 }, { 354, 142, 0x2EE, 0x6A, 0x69, 3 } },
  over = { [369] = { 0x62, 1 } }, -- the Tea
  spent = { { 352, 0x271 }, { 353, 0x23A }, { 367, 0x846 }, { 373, 0x846 }, { 374, 0x844 } },
}

-- A closed build's table, generated from its image (lua/data/<dir>/giftmarks.lua): only the marks proved there, every other one is copied.
-- No fossil or spent mark is read, nothing writes its National Pokedex, and "Continue my game" is not offered (M.continues).
local CLOSED_BAG = { -- read off the image with a private generator; three more marks give one of several key items and stay as they were
  0x203, 0x230, 0x236, 0x245, 0x250, 0x25B, 0x2C1, 0x2C3, 0x2D7, 0x2D9, 0x2E2, 0x94B, 0x962, 0x966, 0x967, 0x968, 0x96B, 0x98B, 0x996, 0x997,
  0x999, 0x1005, 0x1006, 0x1010, 0x102D, 0x1067,
}
local CLOSED_THINGS = { [0x241] = 352, [0x935] = 343, [0x938] = 261 } -- the Bike Voucher, HM05, the Itemfinder
local CLOSED_SCENES = { { 0x79, 2, 593, hide = { 0x7A }, clear = { 0x75 } }, { 0x59, 1, 224 } }
local CLOSED = (function()
  local ok, d = pcall(require, "data.giftmarks")
  if not ok or type(d) ~= "table" then return nil end
  return { bag = CLOSED_BAG, things = CLOSED_THINGS, dex = d.dex, left = d.left, left_until = d.left_until, give = d.give, over = d.over, far = d.far, national = false,
    continues = false, scenes = CLOSED_SCENES, left_vars = {}, fossils = {}, spent = {} }
end)()

--- The table of this game, or nil: none of its marks has been read, so all of them are copied.
---@return table?
function M.of()
  if K.CFRU_EXT_FLAGS then return CLOSED end
  if policy.named.FLAG_GOT_HM01 then return M.FRLG end
  return (K.ITEM_HM01 == nil or K.ITEM_HM01 == 339) and M.EMERALD or nil
end

--- The table "Continue my game" may take a story by, or nil: only where every mark of a story's past was read, not a closed build's.
---@return table?
function M.continues()
  local t = M.of()
  return t and t.continues ~= false and t or nil
end

-- The Leaders' TMs as marks: a closed build's Leaders are its own and none was read
local function leaders(t) return t == M.FRLG and reunite.LEADER_TMS_FRLG or t == M.EMERALD and reunite.LEADER_TMS or {} end

local function bit(raw, id) return (raw:byte(id // 8 + 1) or 0) >> (id % 8) & 1 end
local function var(raw, i) return raw:byte(i * 2 + 1) | raw:byte(i * 2 + 2) << 8 end
M.bit, M.var = bit, var

-- A key item of no use from a var's value on (`over`): its mark goes in without it
local function spent_by(t, item, value)
  local o = t.over and t.over[item]
  return o ~= nil and value(o[1]) >= o[2]
end

-- The block with those flags as `from` has them
local function as_in(raw, from, ids)
  local b = { raw:byte(1, -1) }
  for id in pairs(ids) do
    local i, m = id // 8 + 1, 1 << id % 8
    if b[i] then b[i] = b[i] & ~m | from:byte(i) & m end
  end
  for i = 1, #b do b[i] = string.char(b[i]) end
  return table.concat(b)
end

--- The block with those flags clear.
---@param raw string
---@param ids table<integer, boolean>
---@return string
function M.without(raw, ids) return as_in(raw, ("\0"):rep(#raw), ids) end

--- And with them set, whatever the mode (flagsync.with leaves the block alone in "individual").
function M.with(raw, ids) return as_in(raw, ("\xFF"):rep(#raw), ids) end

--- The Leaders beaten according to the flags, whose badge is not there: no game has that, so it is not passed on nor believed.
---@param raw string
---@return string
function M.whole(raw)
  local out, first, badge = {}, K.TRAINER_FLAGS_START, K.BADGE1_FLAG
  for n = 1, first and badge and 8 or 0 do
    local leader = K["GYM_LEADER_" .. n]
    if leader and bit(raw, first + leader) == 1 and bit(raw, badge + n - 1) == 0 then out[first + leader] = true end
  end
  return next(out) and M.without(raw, out) or raw
end

--- The two stories without the marks of what players were given, to compare them and to write, and what the receiver is to be given.
---@param t table M.EMERALD or M.FRLG
---@param mine table { flags, vars } raw blocks of the receiver
---@param theirs table { flags, vars } raw blocks of the story on offer
---@param has fun(item: integer): boolean is it in the receiver's bag
---@return table mine
---@return table theirs
---@return table[] marks { flag, 1 } to write, each with its item in `items`, or handed over in that story
---@return integer[] items
function M.sort(t, mine, theirs, has)
  local out, marks, items, chosen = {}, {}, {}, false
  local function give(item, n)
    if n or not has(item) then for _ = 1, n or 1 do items[#items + 1] = item end end
  end
  for _, id in ipairs(t.left) do out[id] = true end
  for id, till in pairs(t.left_until or {}) do if bit(theirs.flags, till) == 0 then out[id] = true end end
  for _, id in ipairs(t.one_of or {}) do chosen = chosen or bit(mine.flags, id) == 1 end
  local choice = {}
  for _, id in ipairs(t.one_of or {}) do choice[id] = true end
  local function mark(id, item, g)
    out[id] = true
    if bit(theirs.flags, id) == 0 or bit(mine.flags, id) == 1 or choice[id] and chosen or g.unless and has(g.unless) then return end
    marks[#marks + 1] = { id, 1 }
    if not (g.ends and bit(theirs.flags, g.ends) == 1 or spent_by(t, item, function(i) return var(theirs.vars, i) end)) then
      give(item, g.n)
    end
  end
  for _, g in ipairs(t.give) do mark(g[M.FLAG], g[M.ITEM], g) end
  for _, g in ipairs(leaders(t)) do -- with the rule leader_tm_late both get theirs at once
    if not out[g[2]] then if reunite.leader_tms then mark(g[2], g[1], {}) else out[g[2]] = true end end
  end
  for _, s in ipairs(t.scenes) do
    if var(theirs.vars, s[1]) >= s[2] and var(mine.vars, s[1]) < s[2] then give(s[3], s.n) end
  end
  local gone = {}
  for _, h in ipairs(t.moved or {}) do
    if var(mine.vars, h[2]) >= h[3] then out[h[1]] = true elseif var(theirs.vars, h[2]) >= h[3] then gone[h[1]] = true end
  end
  local function vars(raw)
    for _, i in ipairs(t.left_vars) do raw = raw:sub(1, i * 2) .. "\0\0" .. raw:sub(i * 2 + 3) end
    return raw
  end
  return { flags = M.without(mine.flags, out), vars = vars(mine.vars) },
    { flags = M.without(M.without(theirs.flags, out), gone), vars = vars(theirs.vars) }, marks, items
end

--- The scene that gives the National Pokédex is behind that story and its mark is no story flag: it is given as the rule gives it.
---@param mine string raw flag block of the receiver
---@param theirs string raw flag block of the story it goes on from
---@param national any its flag, or nil in a game whose data lack it
---@return boolean
function M.national(mine, theirs, national)
  local clear = policy.named.FLAG_SYS_GAME_CLEAR
  return national and clear and bit(theirs, national) == 1 and bit(theirs, clear) == 1 and bit(mine, national) == 0 or false
end

-- ---- Reunite ---------------------------------------------------------------------------------------------------------------

-- The marks that are each player's own and no part of a story: the giver is still there for the other one, and so are the Leaders. An older
-- version (`old`) compares every one-time flag, so with one in the room only the toggles, which nobody compares, stay each player's own.
-- `flags`: the story that says whether a "left until" was handed over; with none it counts as the player's own.
local function own(t, flags, old)
  local out = {}
  for _, id in ipairs(t.left) do out[id] = true end
  for _, g in ipairs(leaders(t)) do out[g[2]] = true end
  for id, till in pairs(t.left_until or {}) do out[id] = not flags or bit(flags, till) == 0 or nil end
  for _, g in ipairs(t.give) do out[g[M.FLAG]] = nil end
  if old then for id in pairs(out) do if policy.base(id) == 1 then out[id] = nil end end end
  return out
end

local function choice(t, flags)
  local ids, made = {}, false
  for _, id in ipairs(t.one_of or {}) do ids[id], made = true, made or bit(flags, id) == 1 end
  return ids, made
end

--- A story as two games compare it (reunite.digest): without what is each player's own, and with "one of the two was chosen" whichever.
---@param flags string
---@param vars string
---@return string flags
---@return string vars
function M.plain(flags, vars)
  local t = M.of()
  if not t then return flags, vars end
  local ids, made = choice(t, flags)
  flags = M.without(flags, own(t, flags))
  if not made then ids = {} end
  for id, till in pairs(t.left_until or {}) do ids[id] = bit(flags, till) == 1 or nil end -- handed over: whoever had it, it is behind both
  flags = as_in(flags, ("\255"):rep(#flags), ids)
  for _, i in ipairs(t.left_vars) do vars = vars:sub(1, i * 2) .. "\0\0" .. vars:sub(i * 2 + 3) end
  return flags, vars
end
reunite.plain = M.plain

--- A Reunite: the story this game is to hold, which is theirs but for what is each player's own, and the items it lacks besides those of
--- reunite.gifts. The mark of such an item is clear in what is returned: it goes in with it.
---@param mine table { flags, vars } raw blocks of the game that adopts
---@param theirs table { flags, vars } raw blocks of the story it adopts
---@param old? boolean one of them runs another version (Coop:_reunite_old)
---@return table theirs { flags, vars } for reunite.copy
---@return table[] gives { item, mark?, n? = how many (none: one, unless it is in the bag) }
function M.adopt(mine, theirs, old)
  local t, gives = M.of(), {}
  if not t then return theirs, gives end
  local keep, vars = own(t, theirs.flags, old), theirs.vars
  local function has(st, id) return bit(st.flags, id) == 1 end
  for _, g in ipairs(leaders(t)) do -- with the rule leader_tm_late reunite.gifts brings it, with its mark
    if reunite.leader_tms and has(theirs, g[2]) and not has(mine, g[2]) then keep[g[2]] = nil end
  end
  local ids, made = choice(t, mine.flags)
  if made and not old and select(2, choice(t, theirs.flags)) then for id in pairs(ids) do keep[id] = true end end
  for _, g in ipairs(t.give) do
    local id = g[M.FLAG]
    if has(theirs, id) and not has(mine, id) and not keep[id] and not (g.ends and has(theirs, g.ends))
        and not spent_by(t, g[M.ITEM], function(i) return var(theirs.vars, i) end) and reunite.leader_flag(g[M.ITEM]) ~= id then
      keep[id] = true
      gives[#gives + 1] = { item = g[M.ITEM], mark = id, n = g.n }
    end
  end
  -- a story that goes back to before something was handed over: this game handed its own over, and it is wanted again
  local function again(item, id, ends)
    if ends and has(theirs, id) and not has(theirs, ends) and has(mine, id) and has(mine, ends) then gives[#gives + 1] = { item = item } end
  end
  for _, g in ipairs(t.give) do again(g[M.ITEM], g[M.FLAG], g.ends) end
  for _, g in ipairs(reunite.story_list()) do again(g[1], g[2], g[3]) end
  for _, s in ipairs(t.scenes) do
    if var(theirs.vars, s[1]) >= s[2] and var(mine.vars, s[1]) < s[2] then gives[#gives + 1] = { item = s[3], n = s.n } end
  end
  local gone = {}
  for _, h in ipairs(t.moved or {}) do
    if var(theirs.vars, h[2]) >= h[3] then (var(mine.vars, h[2]) >= h[3] and keep or gone)[h[1]] = true end
  end
  for _, i in ipairs(old and {} or t.left_vars) do vars = vars:sub(1, i * 2) .. mine.vars:sub(i * 2 + 1, i * 2 + 2) .. vars:sub(i * 2 + 3) end
  return { flags = as_in(M.without(theirs.flags, gone), mine.flags, keep), vars = vars }, gives
end

-- ---- the join merge ----------------------------------------------------------------------------------------------------------
-- Two (or three) games that go on in "together" take the union of their one-time flags (lib/flagsync.lua). What each player collects for
-- themselves is taken out of it first (M.apart), and what the union still brings of the things a giver who is gone gave goes in with its
-- item (M.met). Every game does the same with the same stories, so they still weigh them alike.

--- The stories as the merge is to weigh them: in each of the others', what is each player's own reads as it does here.
---@param mine table { flags, vars, weighs? } raw blocks of this game
---@param theirs table[] the others', with their marks as they are
---@param old? boolean one of them runs another version (Coop:_reunite_old)
---@return table mine
---@return table[] theirs
function M.apart(mine, theirs, old)
  local t = M.of()
  if not t then return mine, theirs end
  local ids, out = own(t, nil, old), {}
  if not old then for id in pairs((choice(t, mine.flags))) do ids[id] = true end end
  for n, s in ipairs(theirs) do
    if type(s.flags) ~= "string" or #s.flags ~= #mine.flags or type(s.vars) ~= "string" or #s.vars ~= #mine.vars then return mine, theirs end
    local vars = s.vars
    for _, i in ipairs(old and {} or t.left_vars) do vars = vars:sub(1, i * 2) .. mine.vars:sub(i * 2 + 1, i * 2 + 2) .. vars:sub(i * 2 + 3) end
    out[n] = { seat = s.seat, flags = as_in(s.flags, mine.flags, ids), vars = vars }
  end
  return { seat = mine.seat, flags = mine.flags, vars = mine.vars, weighs = as_in(mine.weighs or mine.flags, mine.flags, ids) }, out
end

--- After the merge: what of the marks left out goes in after all, and the items this game lacks besides those of reunite.gifts. The mark of
--- such an item is taken out of `fch`: it goes in with it.
---@param mine table { flags, vars } raw blocks of this game
---@param u string the others' raw flags, one over the other
---@param fch table[] the merge's flag changes, changed here
---@param vch table[] and its var changes
---@param old? boolean one of them runs another version
---@param all? table[] the others' stories { vars }
---@return table[] gives { item, mark?, n? }, as M.adopt
function M.met(mine, u, fch, vch, old, all)
  local t, gives = M.of(), {}
  if not t then return gives end
  local at, now = {}, {}
  for _, c in ipairs(fch) do at[c[1]] = c end
  for _, c in ipairs(vch) do now[c[1]] = c[2] end
  local function here(id) return bit(mine.flags, id) == 1 end
  local function any(id) return bit(u, id) == 1 end
  local function put(id, v)
    if at[id] then at[id][2] = v
    elseif bit(mine.flags, id) ~= v and policy.flag(id) ~= 0 then
      at[id] = { id, v }
      fch[#fch + 1] = at[id]
    end
  end
  for id, till in pairs(t.left_until or {}) do if any(id) and (any(till) or here(till)) then put(id, 1) end end
  for _, g in ipairs(leaders(t)) do -- with the rule leader_tm_late reunite.gifts brings it, with its mark
    if reunite.leader_tms and any(g[2]) then put(g[2], 1) end
  end
  -- the merge takes the vars of the one who is ahead, who may not have played a scene another did: it would give its thing again to who
  -- has it. The furthest stands in every game. An older version compares the vars and does not do so: with one, as before
  local function furthest(i, least)
    local was = var(mine.vars, i)
    local v = now[i] or was
    local top = math.max(v, was)
    for _, s in ipairs(all or {}) do top = math.max(top, var(s.vars, i)) end
    if old or top <= v or top < (least or 0) or not policy.var(i) then return end
    now[i] = top
    for j = #vch, 1, -1 do if vch[j][1] == i then table.remove(vch, j) end end
    if top ~= was then vch[#vch + 1] = { i, top } end
    return true
  end
  for _, g in ipairs(t.give) do
    if here(g[M.FLAG]) or any(g[M.FLAG]) then
      if g.var then furthest(g.var) end
      for _, id in ipairs(g.clear or {}) do put(id, 0) end
    end
  end
  for _, s in ipairs(t.scenes) do
    if furthest(s[1], s[2]) then for _, id in ipairs(s.clear or {}) do put(id, 0) end end
  end
  for _, i in ipairs(t.far or {}) do furthest(i) end
  local chosen = select(2, choice(t, mine.flags))
  for _, id in ipairs(chosen and {} or t.one_of or {}) do
    if any(id) then put(id, 1); break end -- the first of the two, if the others chose one each
  end
  local wait = {}
  for _, g in ipairs(t.give) do
    local id, ends = g[M.FLAG], g.ends
    local mine_is_other = chosen and choice(t, mine.flags)[id] -- an older version compares both: its mark alone, as before
    if at[id] and at[id][2] == 1 and not here(id) and not (ends and (any(ends) or here(ends))) and not mine_is_other
        and not spent_by(t, g[M.ITEM], function(i) return now[i] or var(mine.vars, i) end) and reunite.leader_flag(g[M.ITEM]) ~= id then
      wait[id] = true
      gives[#gives + 1] = { item = g[M.ITEM], mark = id, n = g.n }
      for _, h in ipairs(g.hide or {}) do put(h, bit(mine.flags, h)) end -- until it is in, a giver who is here stays (M.gone)
    end
  end
  for _, s in ipairs(t.scenes) do
    if (now[s[1]] or 0) >= s[2] and var(mine.vars, s[1]) < s[2] then gives[#gives + 1] = { item = s[3], n = s.n } end
  end
  for _, h in ipairs(t.moved or {}) do
    if (now[h[2]] or var(mine.vars, h[2])) >= h[3] then put(h[1], var(mine.vars, h[2]) >= h[3] and bit(mine.flags, h[1]) or 0) end
  end
  -- not shown by one merge and hidden after it (M.gone): each would count as a change of the story
  for _, g in ipairs(t.give) do
    local id = g[M.FLAG]
    if here(id) or at[id] and at[id][2] == 1 and not wait[id] then for _, h in ipairs(g.hide or {}) do put(h, 1) end end
  end
  for _, s in ipairs(t.scenes) do
    if (now[s[1]] or var(mine.vars, s[1])) >= s[2] then for _, h in ipairs(s.hide or {}) do put(h, 1) end end
  end
  for j = #fch, 1, -1 do
    local c = fch[j]
    if wait[c[1]] or c[2] == bit(mine.flags, c[1]) then table.remove(fch, j) end
  end
  return gives
end

-- ---- a live write --------------------------------------------------------------------------------------------------------------

--- What a mark the partner has just set is to this game, where it is clear: this player's bag had no room when the scene gave to both, or
--- they were not there. As in a game played alone, the giver who is still here keeps the thing; one who goes away has it go in with the mark.
---@param id integer flag
---@param v fun(idx: integer): integer? this game's vars
---@return boolean own the mark stays out: this player collects theirs from the giver
---@return table? thing { item, n?, ends? } the mark goes in with it
function M.live(id, v)
  local t = M.of()
  if not t or policy.base(id) ~= 1 then return false end
  local item = t.things and t.things[id]
  if M.keeps(id) and not item then return true end
  local g = item and { id, item, ends = (t.left_until or {})[id] }
  for _, one in ipairs(t.one_of or {}) do if one == id then return false end end -- each player chose their own
  for _, list in ipairs({ t.give, t.live or {} }) do
    for _, e in ipairs(list) do if e[M.FLAG] == id then g = e end end
  end
  if not g or spent_by(t, g[M.ITEM], function(i) return v(i) or 0 end) then return false end
  return false, { item = g[M.ITEM], n = g.n, ends = g.ends }
end

--- Whether the giver behind a mark keeps each player's own thing for them: one who has the mark clear may play the scene alone.
---@param id integer flag
---@return boolean
function M.keeps(id)
  local t = M.of()
  if not t or policy.base(id) ~= 1 then return false end
  for _, b in ipairs(t.bag or {}) do if b == id then return true end end
  return t.things ~= nil and t.things[id] ~= nil
end

--- The gifts whose only mark is a scene's var, among the var changes the partner has just written.
---@param vch table[] { index, value }
---@param v fun(idx: integer): integer?
---@return table[] { item, n?, var, value } the scene is over there and not here
function M.scenes_over(vch, v)
  local t, out = M.of(), {}
  for _, s in ipairs(t and t.scenes or {}) do
    for _, c in ipairs(vch) do
      if c[1] == s[1] and math.type(c[2]) == "integer" and c[2] >= s[2] and (v(s[1]) or 0) < s[2] then
        out[#out + 1] = { item = s[3], n = s.n, var = s[1], value = s[2] }
        break
      end
    end
  end
  return out
end

--- The givers who still stand here though this game has what they give, as the flags that hide them: a merge leaves each game's or takes the
--- others', and a scene played later shows some of them again. None of them reads the mark.
---@param flag fun(id: integer): integer?
---@param v fun(idx: integer): integer?
---@return integer[]
function M.gone(flag, v)
  local t, out, seen = M.of(), {}, {}
  if not t then return out end
  local function hide(ids)
    for _, id in ipairs(ids or {}) do if not seen[id] and flag(id) == 0 then seen[id], out[#out + 1] = true, id end end
  end
  for _, g in ipairs(t.give) do if g.hide and flag(g[M.FLAG]) == 1 then hide(g.hide) end end
  for _, s in ipairs(t.scenes) do if s.hide and (v(s[1]) or 0) >= s[2] then hide(s.hide) end end
  return out
end

--- Whether a partner's live delivery is of something this player already had for good: the Pokemon of a fossil they revived themselves, that
--- fossil again, or a key item they handed over. The mark alone does not say it: it travels too, and may come first.
---@param item integer? the item delivered
---@param species integer? or the Pokemon
---@param flag fun(id: integer): integer?
---@param v fun(idx: integer): integer?
---@param owned fun(species: integer): boolean is it in this player's Pokedex as caught
---@return boolean
function M.had(item, species, flag, v, owned)
  local t = M.of()
  if not t then return false end
  local o = item and t.over and t.over[item]
  if o and (v(o[1]) or 0) >= o[2] then return true end
  for _, f in ipairs(t.fossils) do
    if item == f[1] and (v(f[4]) or 0) > 0 and v(f[5]) == f[6] then return true end -- it is being revived
    if (item == f[1] or species == f[2]) and flag(f[3]) == 1 and owned(f[2]) then return true end
  end
  return false
end

return M
