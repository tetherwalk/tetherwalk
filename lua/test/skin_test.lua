-- SPDX-License-Identifier: GPL-3.0-or-later

-- lib/skin.lua: the players' skin tones. In a real game: harness/scenarios/partner-skin-tone.mjs.
local skin = require("lib.skin")
local art = require("lib.art")
local rules = require("lib.rules")
local partner = require("lib.partner")
local sprites = require("data.sprites")
local T = {}

local function env_of(bytes)
  local w = {}
  local function r8(a) return w[a] or bytes(a) end
  local mem = { read8 = r8 }
  function mem.read16(a) return r8(a) | r8(a + 1) << 8 end
  function mem.read32(a) return mem.read16(a) | mem.read16(a + 2) << 16 end
  function mem.readRange(a, n)
    local t = {}
    for i = 0, n - 1 do t[i + 1] = string.char(r8(a + i)) end
    return table.concat(t)
  end
  return { mem = mem, written = w, rom_write8 = function(off, v) w[0x08000000 + off] = v end }
end

function T.only_the_skin_changes()
  local pal = string.pack("<" .. ("I2"):rep(16), 0x530E, 0x5B5F, 0x4B1F, 0x3A5B, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)
  assert(skin.toned(pal, nil, { 1, 2, 3 }) == pal, "no tone, no change")
  for name, tone in pairs(skin.TONES) do
    local out = skin.toned(pal, tone, { 1, 2, 3 })
    assert(#out == #pal and out:sub(1, 2) == pal:sub(1, 2) and out:sub(9) == pal:sub(9), name .. ": only the three skin colours")
    assert(out:sub(3, 8) ~= pal:sub(3, 8), name .. ": another colour")
  end
end

function T.tones_and_the_setting_agree()
  assert(rules.merge({}).own_skin == "game" and skin.tone("game") == nil and skin.tone(nil) == nil, "the game's own unless chosen")
  assert(not rules.is_shared("own_skin"), "each player's own")
  for name, tone in pairs(skin.TONES) do
    assert(rules.merge({ own_skin = name }).own_skin == name, name .. " can be chosen")
    assert(skin.tone(name) == tone and skin.tone(tone.k) == tone, name .. " travels as its number")
  end
  assert(rules.merge({ own_skin = "green" }).own_skin == "game")
  for _, v in ipairs({ 0, 5, -1, 99 }) do assert(skin.tone(v) == nil, "an unknown number is the game's own") end
end

function T.only_the_clothes_change_and_keep_their_shading()
  local pal = string.pack("<" .. ("I2"):rep(16), 0x530E, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 << 5, 21 << 5, 29 | 29 << 5 | 29 << 10, 7 << 5, 14, 15)
  assert(skin.dyed(pal, nil, { 10, 11 }) == pal, "no colour, no change")
  local red = { string.unpack("<" .. ("I2"):rep(16), skin.dyed(pal, skin.CLOTHES.red, { 10, 11, 12 })) }
  local was = { string.unpack("<" .. ("I2"):rep(16), pal) }
  for i = 1, 16 do
    if i == 11 or i == 12 then assert(red[i] & 31 == was[i] >> 5 and red[i] >> 5 & 31 < 4, "green turns red at the same strength")
    else assert(red[i] == was[i], "place " .. i - 1 .. " stays (a white stays white)") end
  end
end

function T.looks_and_the_settings()
  assert(rules.merge({}).own_clothes == "game" and skin.look("game", "game") == nil, "the game's own unless chosen")
  assert(not rules.is_shared("own_clothes"), "each player's own")
  for name, hue in pairs(skin.CLOTHES) do
    assert(rules.merge({ own_clothes = name }).own_clothes == name, name .. " can be chosen")
    assert(skin.hue(name) == hue and skin.hue(hue.k) == hue, name .. " travels as its number")
  end
  assert(skin.look("dark", "game") == skin.TONES.dark, "a tone alone is the tone")
  local both = skin.look("dark", "blue")
  assert(both == skin.look(4, 2) and both.tone == skin.TONES.dark and both ~= skin.look("game", "blue") and both.k ~= skin.TONES.dark.k)
end

-- A room for three has two places besides mine on the map: the special characters' and, filled by the game, their reflection's.
function T.a_room_for_three()
  require("lib.coop")
  local Coop = require("lib.coop.common").Coop
  local asked, first, look
  local fake = { apply = function(self, ...) asked = { ... } self.third = asked[6] end, taken = function() return false end,
    look = function(_, _, theirs) return look(theirs) end, worn = function(_, ...) return skin.look(...) end }
  local me = setmetatable({ trio = true, frame = 1, seat = 0, peers = {}, skin = fake, geo = { map = function() end },
    save = { objects_with = function() return { first } end }, _hide_reflection = function() end, _skin_places = function() end }, { __index = Coop })
  local function peer(clothes) return { present = true, remote = { group = 0, map = 1, x = 2, y = 2, clothes = clothes } } end
  local red, blue, green = skin.look(nil, "red"), skin.look(nil, "blue"), skin.look(nil, "green")
  me._rules = function() return { own_clothes = "red" } end
  me._trio_present = function() return { 1, 2 } end
  me._trio_counterpart = function() return 2 end
  look = function(theirs) return theirs and theirs.k or 0 end
  local function tick() me:_skin_tick({ gender = 0, group = 0, map = 1 }) end
  me.peers = { [1] = peer(2), [2] = peer(2) }
  tick()
  assert(asked[2] == red and asked[3] == blue and asked[5] == blue and asked[6] == nil, "two the same: one place")
  me.peers = { [1] = peer(2), [2] = peer(3) }
  look = function(theirs) return theirs == green and skin.THIRD + green.k or theirs.k end
  tick()
  assert(asked[5] == blue and asked[6] == green, "three different: the second partner's in the other place")
  assert(me.peers[2].remote.look == nil, "until the game has filled it, the second partner wears mine")
  first, me.ghost_look = 3, blue.k
  tick()
  assert(me.peers[2].remote.look == skin.THIRD + green.k)
  me.peers[1].remote.map = 9 -- the first one on another map: the second takes the special place
  tick()
  assert(asked[5] == green and asked[6] == nil)
end

function T.only_the_hair_changes_and_keeps_its_shades()
  local pal = string.pack("<" .. ("I2"):rep(16), 0x530E, 1, 2, 3, 14 | 10 << 5 | 9 << 10, 5, 6, 19 | 12 << 5 | 9 << 10, 8 | 5 << 5 | 6 << 10, 9, 10, 11, 12, 13, 14, 15)
  assert(skin.haired(pal, nil, { 4, 7, 8 }) == pal and skin.haired(pal, skin.HAIRS.blond, nil) == pal, "no colour, or a character with no hair places")
  local was = { string.unpack("<" .. ("I2"):rep(16), pal) }
  local out = { string.unpack("<" .. ("I2"):rep(16), skin.haired(pal, skin.HAIRS.blond, { 4, 7, 8 })) }
  for i = 1, 16 do
    if i ~= 5 and i ~= 8 and i ~= 9 then assert(out[i] == was[i], "place " .. i - 1 .. " stays") end
  end
  assert(out[8] == (31 | 26 << 5 | 11 << 10), "the lightest hair colour takes it whole")
  assert(out[5] & 31 < 31 and out[9] & 31 < out[5] & 31, "the darker ones stay darker")
end

function T.hair_and_the_setting()
  assert(rules.merge({}).own_hair == "game" and skin.hair("game") == nil and not rules.is_shared("own_hair"))
  for name, hair in pairs(skin.HAIRS) do
    assert(rules.merge({ own_hair = name }).own_hair == name, name .. " can be chosen")
    assert(skin.hair(name) == hair and skin.hair(hair.k) == hair, name .. " travels as its number")
  end
  local all = skin.look("dark", "pink", "blue")
  assert(all == skin.look(4, 7, 4) and all.tone == skin.TONES.dark and all.hue == skin.CLOTHES.pink and all.hair == skin.HAIRS.blue)
  assert(skin.look(nil, nil, "blue").tone == nil and skin.look(nil, nil, "blue") ~= skin.look(nil, "blue"))
end

-- A newer partner's numbers this version does not have: the game's own colours for that part, the rest as sent.
function T.unknown_numbers_from_a_partner()
  assert(skin.look(9, 99, 99) == nil and skin.look(nil, 9, 6) == nil and skin.look(nil, -1, 0) == nil)
  assert(skin.look(4, 99, 99) == skin.TONES.dark and skin.look(99, 8, 99) == skin.look(nil, "teal"))
end

-- Every look has its own number, below the step a room for three counts its second place in.
function T.look_numbers_do_not_meet()
  local seen, n = {}, 0
  for t = 0, 4 do
    for c = 0, 8 do
      for h = 0, 5 do
        local look = skin.look(t, c, h)
        if look then
          assert(look.k < skin.SPAN and not seen[look.k], "number " .. look.k)
          seen[look.k], n = true, n + 1
        end
      end
    end
  end
  assert(n == 5 * 9 * 6 - 1 and skin.SPAN * (skin.SPAN + 1) <= skin.THIRD)
end

function T.hair_is_worn_only_where_the_character_has_it()
  local s = skin.new({})
  s.info = { chars = { [0] = {}, [1] = { hair = { 4 } } } }
  assert(s:worn(nil, nil, "blond", 0) == nil and s:worn("dark", "red", "blond", 0) == skin.look("dark", "red"))
  assert(s:worn(nil, nil, "blond", 1) == skin.look(nil, nil, "blond") and s:worn(nil, nil, 2, 1) == skin.look(nil, nil, 2))
  s.info = false -- a game that is not the known one
  assert(s:worn(nil, "red", "blond", 1) == skin.look(nil, "red"))
end

-- A room for three with each keeping their own character: a partner drawn as the one with hair keeps theirs on the screen of one
-- whose hair stays, even when both chose the same.
function T.three_players_and_one_without_hair()
  require("lib.coop")
  local Coop = require("lib.coop.common").Coop
  local asked
  local s = skin.new({})
  s.info = { chars = { [0] = {}, [1] = { hair = { 4 } } } }
  local fake = { apply = function(self, ...) asked = { ... } self.third = asked[6] end, taken = function() return false end,
    look = function(_, _, theirs) return theirs and theirs.k or 0 end, worn = function(_, ...) return s:worn(...) end }
  local me = setmetatable({ trio = true, frame = 1, seat = 0, peers = {}, skin = fake, screen = { mixed = true }, geo = { map = function() end },
    save = { objects_with = function() return {} end }, _hide_reflection = function() end, _skin_places = function() end }, { __index = Coop })
  local function peer(gender) return { present = true, remote = { group = 0, map = 1, x = 2, y = 2, gender = gender, hair = 2 } } end
  me._rules = function() return { own_hair = "blond" } end
  me._trio_present = function() return { 1, 2 } end
  me._trio_counterpart = function() return 2 end
  me.peers = { [1] = peer(1), [2] = peer(0) }
  me:_skin_tick({ gender = 0, group = 0, map = 1 })
  assert(asked[2] == nil, "my hair stays")
  assert(asked[5] == skin.look(nil, nil, "blond") and asked[6] == nil, "theirs does not, in a place of its own")
end

-- `s` is 0 or 1. A partner who says anything else is drawn as the first character, and their hair colour does not stop the frame.
function T.a_partner_character_that_does_not_exist()
  require("lib.coop")
  local Coop = require("lib.coop.common").Coop
  local asked
  local s = skin.new({})
  s.info = { chars = { [0] = {}, [1] = { hair = { 4 } } } }
  local fake = { apply = function(_, ...) asked = { ... } end, taken = function() return false end,
    look = function() return 0 end, worn = function(_, ...) return s:worn(...) end }
  local function peer(gender) return { present = true, remote = { group = 0, map = 1, x = 2, y = 2, gender = gender, hair = 2 } } end
  for _, gender in ipairs({ 2, -1, 7, 1 << 40 }) do
    local two = setmetatable({ frame = 8, skin = fake, screen = { mixed = true }, partner_present = true, remote = peer(gender).remote,
      _rules = function() return {} end }, { __index = Coop })
    asked = nil
    two:_skin_tick({ gender = 0, group = 0, map = 1 })
    assert(asked and asked[3] == nil, "two players, s = " .. gender)
    local three = setmetatable({ trio = true, frame = 8, seat = 0, skin = fake, screen = { mixed = true }, geo = { map = function() end },
      save = { objects_with = function() return {} end }, _hide_reflection = function() end, _skin_places = function() end,
      peers = { [1] = peer(gender), [2] = peer(1) }, _trio_present = function() return { 1, 2 } end,
      _trio_counterpart = function() return 1 end, _rules = function() return {} end }, { __index = Coop })
    asked = nil
    three:_skin_tick({ gender = 0, group = 0, map = 1 })
    assert(asked and asked[3] == nil, "three players, s = " .. gender)
  end
end

-- A reflection's palette is the map's with a wash over it: a hair colour keeps that wash.
function T.hair_reflected_keeps_the_reflections_tint()
  local function pal(r, g, b)
    local v = r | g << 5 | b << 10
    return string.pack("<" .. ("I2"):rep(16), 0, v, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
  end
  local function at(p) local v = string.unpack("<I2", p, 3) return v & 31, v >> 5 & 31, v >> 10 & 31 end
  local plain, washed = pal(20, 13, 10), pal(24, 17, 18)
  local hair = skin.HAIRS.black
  local r, g, b = at(skin.haired(plain, hair, { 1 }))
  assert(r == hair[1] and g == hair[2] and b == hair[3], "on the map: the colour itself")
  r, g, b = at(skin.haired(washed, hair, { 1 }, plain))
  assert(r == hair[1] + 4 and g == hair[2] + 4 and b == hair[3] + 8, "in the water: washed as the game washes it")
  r, g, b = at(skin.haired(pal(31, 31, 31), skin.HAIRS.blond, { 1 }, plain))
  assert(r == 31 and g == 31 and b <= 31, "never past a channel's end")
end

function T.place_does_not_meet_the_other_art()
  assert(skin.BASE == art.LIMIT and skin.BASE + skin.SIZE == require("lib.rom").ART_END)
end

-- A game whose characters are not the ones known: nothing is written, whatever is chosen.
function T.other_characters_are_left_alone()
  local env = env_of(function() return 0xFF end)
  local s = skin.new(env)
  assert(s:apply(0, skin.TONES.dark, skin.TONES.light, true) == false and next(env.written) == nil)
  assert(s:look(false) == nil, "and the partner is drawn as always")
end

function T.partner_drawn_again_when_the_tone_changes()
  local me = { group = 0, map = 9, x = 5, y = 5, dir = 1 }
  local r = { group = 0, map = 9, x = 6, y = 5, dir = 1, gender = 0 }
  local obj = { id = 3, x = 6, y = 5, dir = 1 }
  assert(partner.plan(me, r, obj, "host") == nil)
  r.look = 4
  assert(partner.plan(me, r, obj, "host").cmd == require("lib.mailbox").CMD.REMOVE, "removed, to come back with its palette")
  obj.look = 4
  assert(partner.plan(me, r, obj, "host") == nil)
end

-- Emerald, "mixed": the partner of the other character is drawn as themselves only with a palette place of their own, and the
-- rival of my character moves to my place meanwhile.
function T.two_characters_two_palettes()
  require("lib.coop")
  local Coop = require("lib.coop.common").Coop
  assert(skin.as(nil, 1) == skin.as(nil, 1) and skin.as(nil, 1) ~= skin.as(nil, 0) and skin.as(nil, 1).k == skin.CHAR)
  assert(skin.as(skin.look("dark"), 1).tone == skin.TONES.dark and skin.as(skin.look(nil, "red"), 0).hue == skin.CLOTHES.red)
  local two = true
  local me = setmetatable({ screen = { mixed = true }, _two_palettes = function() return two end }, { __index = Coop })
  local her = { gender = 1 }
  assert(me:_as_siblings({ gender = 0 }, her).gender == 0, "no place for her colours: drawn as mine, mine never repainted")
  her.look = skin.CHAR
  assert(me:_as_siblings({ gender = 0 }, her) == her)
  her.look, two = nil, false
  assert(me:_as_siblings({ gender = 0 }, her) == her, "a game whose characters share nothing")

  local infos, written = {}, {}
  local base = sprites.GFX_INFO_PTRS
  for id = 100, 109 do infos[id] = 0x08500000 + id * 0x24 end
  local env = env_of(function(a)
    if a >= base + 400 and a < base + 440 then
      local n = (a - base) // 4
      return (infos[n] >> ((a - base) % 4 * 8)) & 0xFF
    end
    return a >= 0x08500000 and a < 0x08600000 and skin.PLACE_SPECIAL or 0
  end)
  local function place(id) return env.mem.read8(infos[id] + 0x0C) end
  local c = setmetatable({ env = env, save = { object = function() end } }, { __index = Coop })
  local free = c:_rival_places(1, true)
  assert(place(105) == 0 and place(109) == 0 and place(100) == skin.PLACE_SPECIAL, "my character's rival uses my place")
  assert(free[100] and free[105], "neither needs a place of its own")
  free = c:_rival_places(1, false)
  assert(place(105) == skin.PLACE_SPECIAL and place(109) == skin.PLACE_SPECIAL and not free[105] and not free[100])
end

-- On the real ROM when this machine has it (COOP_ROM; English Emerald, the default data).
function T.on_the_rom()
  local f = os.getenv("COOP_ROM") and io.open(os.getenv("COOP_ROM"), "rb")
  if not f then return end
  local rom = f:read("a")
  f:close()
  if rom:sub(0xAD, 0xB0) ~= "BPEE" then return end
  local env = env_of(function(a) return rom:byte(a - 0x08000000 + 1) or 0xFF end)
  local mem = env.mem
  local s = skin.new(env)
  assert(s:apply(0, nil, nil, true) == false and next(env.written) == nil, "nobody chose: not one byte")
  local tags = skin.find_table(mem)
  local mine, hers = mem.read32(tags[0x1100]), mem.read32(tags[0x1110])
  assert(s:apply(0, skin.TONES.dark, nil, true) == true, "the map palette of my character changed")
  assert(skin.mine(mem.read32(tags[0x1100])) and s:look(false) == 0 and s:look(true) == nil)
  assert(s:apply(0, skin.TONES.dark, nil, true) == false, "nothing left to do")
  assert(s:apply(0, skin.TONES.dark, skin.TONES.dark, true) == false and s:look(false) == nil, "the same tone: one palette for both")
  assert(s:apply(0, skin.TONES.dark, skin.TONES.light, true) == false and s:look(false) == 1)
  local info = mem.read32(sprites.GFX_INFO_PTRS)
  local copy = s:dress(info)
  assert(mem.read16(copy + 2) == skin.TAG and mem.read8(copy + 0x0C) & 0xF == skin.PLACE_SPECIAL and mem.read32(copy + 0x1C) == mem.read32(info + 0x1C))
  -- both looks, a colour each: the longest write, inside its place; the second ghost has its own copy
  s:apply(0, skin.look("dark", "blue"), skin.look("light", "green"), true)
  local second = s:dress(info, 2)
  assert(second ~= copy and mem.read16(second + 2) == skin.TAG)
  local function colours(tag)
    local at = mem.read32(tags[tag])
    return mem.readRange(at, 32)
  end
  assert(colours(0x1100) ~= colours(skin.TAG), "two colours")
  local theirs = skin.dyed(skin.toned(mem.readRange(mine, 32), skin.TONES.light, { 1, 2, 3 }), skin.CLOTHES.green, skin.GARMENT[8062785])
  assert(colours(skin.TAG) == theirs)
  s:apply(0, skin.look(nil, "red"), nil, true, false)
  assert(colours(skin.TAG) == mem.readRange(mine, 32), "partners with nothing chosen keep the game's own, not mine")
  -- three different looks: the second partner's character palette sits where the game loads the first one's reflection from
  local blue = skin.look(nil, "blue")
  s:apply(0, skin.look(nil, "red"), nil, true, blue, skin.look(nil, "green"))
  assert(colours(skin.TAG_REFLECTION) == skin.dyed(mem.readRange(mine, 32), skin.CLOTHES.green, skin.GARMENT[8062785]))
  assert(s:look(false, blue) == blue.k + skin.SPAN * (skin.CLOTHES.green.k * 8 + 1) and s:look(false, skin.look(nil, "green")) == skin.THIRD + skin.CLOTHES.green.k * 8)
  -- hair: May has places of her own, Brendan none; mine on the map and my back picture, the partner's on theirs
  local may = skin.HAIR[16208516]
  s:apply(1, skin.look(nil, nil, "blond"), skin.look(nil, nil, "blue"), true)
  local may_pal = mem.readRange(hers, 32)
  assert(colours(0x1110) == skin.haired(may_pal, skin.HAIRS.blond, may) and colours(0x1110) ~= may_pal, "May's hair, on the map")
  assert(colours(skin.TAG) == skin.haired(may_pal, skin.HAIRS.blue, may), "the partner's, drawn as May")
  s:apply(0, skin.look(nil, nil, "blond"), nil, true)
  assert(colours(0x1100) == mem.readRange(mine, 32), "Brendan's hair is the outline's: it stays")
  -- the other character in the place of their own (Emerald, "mixed"): their colours there, mine untouched
  s:apply(0, nil, nil, true)
  local was = mem.read32(tags[0x1100])
  local her = skin.as(nil, 1)
  s:apply(0, nil, her, true)
  assert(colours(skin.TAG) == mem.readRange(hers, 32) and colours(skin.TAG) ~= mem.readRange(mine, 32), "May's colours")
  assert(mem.read32(tags[0x1100]) == was and s:look(false, her) == skin.CHAR and s:look(true, her) == nil)
  s:apply(0, nil, skin.as(skin.TONES.dark, 1), true)
  assert(colours(skin.TAG) ~= mem.readRange(hers, 32), "with their tone")
  s:apply(1, nil, skin.as(nil, 0), true)
  assert(colours(skin.TAG) == mem.readRange(mine, 32), "Brendan's, on her screen")
  -- the script starts again over the same memory
  local again = skin.new(env)
  assert(again:apply(0, nil, nil, true) == false or again.own == nil)
  assert(mem.read32(tags[0x1100]) == mine and not skin.mine(mem.read32(tags[skin.TAG])), "the game's own palettes are back")
  for a = sprites.BACK_PALS, sprites.BACK_PALS + 0x3F0, 8 do assert(not skin.mine(mem.read32(a)), "and the pictures'") end
end

return T
