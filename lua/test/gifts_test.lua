-- SPDX-License-Identifier: GPL-3.0-or-later

local gifts = require("lib.gifts")
local mailbox = require("lib.mailbox")
local K = require("data.symbols").const
local G = mailbox.GIFT
local T = {}

local function e(kind, id, pocket, n, item) return { kind = kind, id = id, pocket = pocket or 1, n = n or 1, item = item or 0 } end

function T.share_classifies()
  local hm = gifts.share(e(G.ADD, K.ITEM_HM01, 3))
  assert(hm and hm.t == "gf" and hm.k == G.ADD and hm.i == K.ITEM_HM01 and hm.u == true, "HM: both, if the other lacks it")
  local key = gifts.share(e(G.ADD, 265, K.POCKET_KEY_ITEMS))
  assert(key and key.u == true, "key item: both")
  local tm = gifts.share(e(G.ADD, K.ITEM_TM39, 3))
  assert(tm and not tm.u, "Gym Leader TM: both (TMs get used up: always one more)")
  assert(gifts.share(e(G.ADD, K.ITEM_TM03 - 2, 3)) == nil, "another TM (TM01): only whoever receives it")
  assert(gifts.share(e(G.ADD, 13, 1)) == nil, "Potion (ground item or ordinary gift): only whoever receives it")
  assert(gifts.share(e(G.REMOVE, 265, K.POCKET_KEY_ITEMS)).k == G.REMOVE, "handing in a key item: the partner too")
  assert(gifts.share(e(G.REMOVE, K.ITEM_MACH_BIKE, K.POCKET_KEY_ITEMS)) == nil, "swapping the bike: each their own")
  assert(gifts.share(e(G.REMOVE, 13, 1)) == nil)
  local mon = gifts.share(e(G.MON, 374, 0, 5, 0))
  assert(mon and mon.k == G.MON and mon.i == 374 and mon.n == 5 and mon.h == 0, "Beldum: both")
  assert(gifts.share(e(G.MON, K.SPECIES_CYNDAQUIL, 0, 5)) == nil, "Johto starter: each their own")
  assert(gifts.share(e(G.EGG, 360, 0, 0)).k == G.EGG, "Wynaut egg: both")
end

-- Radical Red gives its own TMs in four of the eight gyms (Lt. Surge, Koga, Sabrina, and Clair, who leads the eighth):
-- each leader's TM, Sabrina's Hardcore one too, is for both
function T.radical_red_leader_tms_are_for_both()
  local syms, loaded = package.loaded["data.symbols"], package.loaded["lib.gifts"]
  package.loaded["data.symbols"], package.loaded["lib.gifts"] = require("data.rr41.symbols"), nil
  local rr = require("lib.gifts")
  package.loaded["data.symbols"], package.loaded["lib.gifts"] = syms, loaded
  for _, tm in ipairs({ 327, 291, 417, 307, 324, 441, 429, 326, 444 }) do
    local m = rr.share(e(G.ADD, tm, 3))
    assert(m and rr.leader_tm(m), "item " .. tm .. " is not delivered to the partner")
  end
end

function T.command_builds_gift_order()
  local c = gifts.command({ t = "gf", k = G.ADD, i = K.ITEM_HM01, n = 1, u = true })
  assert(c.cmd == mailbox.CMD.GIFT and c.arg == G.ADD and c.x == K.ITEM_HM01 and c.obj == 1 and c.gfx == 1 and c.y == 0)
  local bike = gifts.command({ t = "gf", k = G.ADD, i = K.ITEM_ACRO_BIKE, n = 1, u = true })
  assert(bike.y == K.ITEM_MACH_BIKE, "with the other bike it does not receive this one")
  local mon = gifts.command({ t = "gf", k = G.MON, i = 351, n = 25, h = 0x6A })
  assert(mon.arg == G.MON and mon.x == 351 and mon.obj == 25 and mon.y == 0x6A and mon.gfx == 0)
  assert(gifts.command({ t = "gf", k = 9, i = 1, n = 1 }) == nil)
  assert(gifts.command({ t = "gf", k = G.ADD, i = "x", n = 1 }) == nil)
  assert(gifts.command({ t = "gf", k = G.ADD, i = 1 }) == nil)
end

-- A custom gift (a custom give command) travels with every field the hack chose
local function custom_entry()
  return { kind = G.CUSTOM, id = 698, item = 110, n = 14, pocket = 15, ball = 15, nature = 5,
    pay = string.char(2, 1, 252, 0, 4, 0, 252, 0, 31, 30, 29, 28, 27, 26) .. string.pack("<I2I2I2I2", 573, 86, 246, 0) }
end

function T.custom_gift_carries_every_field()
  local m = gifts.share(custom_entry())
  assert(m and m.t == "gf" and m.k == G.MON and m.i == 698 and m.n == 14 and m.h == 110, "the same message as a plain gift plus c")
  assert(m.c.b == 15 and m.c.nt == 5 and m.c.ab == 2 and m.c.sh == 1, "Ball, nature, ability slot, shiny")
  assert(table.concat(m.c.ev, ",") == "252,0,4,0,252,0" and table.concat(m.c.iv, ",") == "31,30,29,28,27,26", "EVs and IVs")
  assert(table.concat(m.c.mv, ",") == "573,86,246,0", "moves")
  local c = gifts.command(m)
  assert(c.arg == G.MON and c.x == 698 and c.obj == 14 and c.y == 110 and c.gfx == 2, "gfx 2: the stub gives it through the hack's own command")
  assert(c.pay == string.char(15, 5, 2, 1, 252, 0, 4, 0, 252, 0, 31, 30, 29, 28, 27, 26) .. string.pack("<I2I2I2I2", 573, 86, 246, 0),
    "the stub's order: Ball, nature, ability, shiny, EVs, IVs, moves")
  local plain = gifts.command({ t = "gf", k = G.MON, i = 351, n = 25, h = 0 })
  assert(plain.gfx == 0 and plain.pay == nil, "a plain gift is unchanged")
  local bad = gifts.share(custom_entry())
  bad.c.ev[3] = 300
  assert(gifts.command(bad) == nil, "a byte over 255 is refused")
  bad = gifts.share(custom_entry())
  bad.c.mv = { 1, 2 }
  assert(gifts.command(bad) == nil, "four moves or none")
  local own = custom_entry()
  own.id = K.SPECIES_CYNDAQUIL
  assert(gifts.share(own) == nil, "a Pokemon each player chooses is still not shared")
end

function T.describe_says_what_arrived()
  local S = require("lib.strings").get
  assert(gifts.describe({ k = G.ADD, i = K.ITEM_HM01, n = 1 }, 0) == string.format(S("note.gift_add"), S("gift.what_hm")), "no name table: a neutral phrase")
  local names = { item = function(id) return id == K.ITEM_HM01 and "Cut" or nil end, species = function(id) return id == 374 and "Beldum" or nil end }
  assert(gifts.describe({ k = G.ADD, i = K.ITEM_HM01, n = 1 }, 0, names) == string.format(S("note.gift_add"), "Cut"), "the name read from the game")
  assert(gifts.describe({ k = G.MON, i = 374, n = 5 }, 0, names) == string.format(S("note.gift_party"), "Beldum"))
  assert(gifts.describe({ k = G.MON, i = 375, n = 5 }, 0, names) == string.format(S("note.gift_party"), S("gift.what_mon")), "unknown species: neutral, no number")
  assert(not gifts.describe({ k = G.EGG, i = 374, n = 0 }, 0, names):find("374"), "no number in a notice")
  assert(gifts.describe({ k = G.ADD, i = K.ITEM_HM01, n = 1 }, 2) == nil, "already had it: no notice")
  assert(gifts.describe({ k = G.MON, i = 374, n = 5 }, 1) == string.format(S("note.gift_pc"), S("gift.what_mon")))
  assert(gifts.describe({ k = G.REMOVE, i = 265, n = 1 }, 1) == nil)
end

function T.taken_objects_any_object_whose_flag_arrived()
  local here = { map = 17, group = 0 }
  local templates = { { local_id = 6, gfx = K.OBJ_EVENT_GFX_ITEM_BALL, flag = 0x91 }, { local_id = 2, gfx = 7, flag = 0x3E9 },
    { local_id = 1, gfx = 9, flag = 0x3A7 }, { local_id = 3, gfx = 9, flag = 0 } }
  local objects = { { local_id = 6, active = true, map = 17, group = 0 }, { local_id = 2, active = true, map = 17, group = 0 },
    { local_id = 1, active = true, map = 17, group = 0 }, { local_id = 3, active = true, map = 17, group = 0 } }
  local set = { [0x91] = true, [0x3E9] = true, [0x3A7] = true, [0] = true }
  local out = gifts.taken_objects(templates, objects, set, here)
  assert(#out == 3 and out[1] == 6 and out[2] == 2 and out[3] == 1, "a ball, an NPC and a legendary whose flag arrived; not an object with no flag")
  out = gifts.taken_objects(templates, objects, set, here, { [2] = true })
  assert(#out == 2 and out[1] == 6 and out[2] == 1, "the object a local script uses stays")
  assert(#gifts.taken_objects(templates, objects, { [0x55] = true }, here) == 0, "a flag no template carries: nothing")
  objects[1].active = false
  assert(#gifts.taken_objects(templates, objects, { [0x91] = true }, here) == 0, "already gone: nothing")
  objects[1].active, objects[1].map = true, 18
  assert(#gifts.taken_objects(templates, objects, { [0x91] = true }, here) == 0, "another map: nothing")
end

-- with rnd_starters on, the species the starter scripts give are each player's own pick, like the original starters (the static
-- table lists the originals only); another gift and an egg are unchanged
function T.randomized_starter_is_each_players_own()
  local pick = 25 -- not in the static table of this game
  assert(gifts.share(e(G.MON, pick, 0, 5)), "without the randomizer's starters, the species is an ordinary gift: both")
  assert(gifts.share(e(G.MON, pick, 0, 5), {}) , "an empty set changes nothing")
  assert(gifts.share(e(G.MON, pick, 0, 5), { [pick] = true }) == nil, "a randomized starter: each their own")
  assert(gifts.share(e(G.MON, 374, 0, 5), { [pick] = true }), "another gift Pokemon is still shared")
  assert(gifts.share(e(G.MON, K.SPECIES_CYNDAQUIL, 0, 5), { [pick] = true }) == nil, "the static table still holds")
  assert(gifts.share(e(G.EGG, pick, 0, 0), { [pick] = true }).k == G.EGG, "an egg of that species is shared")
  local c = custom_entry()
  c.id = pick
  assert(gifts.share(c) and gifts.share(c, { [pick] = true }) == nil, "a custom gift of the starter's species too")
end

function T.one_time_gift_carries_its_index_and_flags()
  local r = require("data.symbols").gift_once[1]
  local i = gifts.once_at(r[1], r[2])
  assert(i == 1 and gifts.once_at(0, 0) == nil, "found by its map")
  local m = gifts.share(e(G.MON, 374, 0, 5), nil, i)
  assert(m.o == 1, "the message carries it")
  local done, hide = gifts.once_flags(m)
  assert(done == r[3] and hide == (r[4] ~= 0 and r[4] or nil), "done and hide flags")
  assert(gifts.once_flags(gifts.share(e(G.MON, 374, 0, 5))) == nil, "an ordinary gift has none")
  assert(gifts.once_flags({ k = G.MON, o = 99 }) == nil and gifts.once_flags({ k = G.ADD, o = 1 }) == nil, "bad messages")
end

function T.unhide_shows_the_object_to_the_one_who_has_not_taken_it()
  local r = require("data.symbols").gift_once[1]
  local on = { [r[4]] = 1, [r[5]] = 1 }
  local function flag(id) return on[id] or 0 end
  assert(gifts.unhide(flag)[1] == r[4], "shown again: not taken, hidden, the show flag set")
  on[r[3]] = 1
  assert(#gifts.unhide(flag) == 0, "taken: stays hidden")
  on[r[3]], on[r[5]] = 0, 0
  assert(#gifts.unhide(flag) == 0, "without the show flag: as the game left it")
end

return T
