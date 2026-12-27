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
    look = function(_, _, theirs) return look(theirs) end }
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
  local mine = mem.read32(tags[0x1100])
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
  assert(s:look(false, blue) == blue.k + 64 * (skin.CLOTHES.green.k * 8 + 1) and s:look(false, skin.look(nil, "green")) == skin.THIRD + skin.CLOTHES.green.k * 8)
  -- the script starts again over the same memory
  local again = skin.new(env)
  assert(again:apply(0, nil, nil, true) == false or again.own == nil)
  assert(mem.read32(tags[0x1100]) == mine and not skin.mine(mem.read32(tags[skin.TAG])), "the game's own palettes are back")
  for a = sprites.BACK_PALS, sprites.BACK_PALS + 0x3F0, 8 do assert(not skin.mine(mem.read32(a)), "and the pictures'") end
end

return T
