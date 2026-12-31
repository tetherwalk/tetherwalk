-- SPDX-License-Identifier: GPL-3.0-or-later

-- Emerald's story side (lib/story_side.lua): the character stays the player's own, the story's side is the host's.
local side = require("lib.story_side")
local data = require("data.storyside")
local policy = require("lib.flagpolicy")
local marks = require("lib.coop.continue_marks")
local romselect = require("lib.romselect")
local T = {}

local SB1, SB2, ROM = 0x02025000, 0x02024A00, 0x08000000

local function memory()
  local b = {}
  local m = {}
  function m.read8(a) return b[a] or 0 end
  function m.write8(a, v) b[a] = v & 0xFF end
  function m.read16(a) return m.read8(a) | m.read8(a + 1) << 8 end
  function m.write16(a, v) m.write8(a, v); m.write8(a + 1, v >> 8) end
  function m.read32(a) return m.read16(a) | m.read16(a + 2) << 16 end
  function m.write32(a, v) m.write16(a, v); m.write16(a + 2, v >> 16) end
  function m.readRange(a, n)
    local t = {}
    for i = 1, n do t[i] = string.char(b[a + i - 1] or 0) end
    return table.concat(t)
  end
  return m
end

-- A game with its flags, vars and save blocks; the places of data/storyside.lua hold their loads
local function game(own)
  local mem = memory()
  mem.write8(SB2 + side.SB2_GENDER, own)
  local flags, intro = {}, { 0 }
  local save = {
    flag = function(_, id) return flags[id] or 0 end,
    write_flag = function(_, id, v) flags[id] = v end,
    var = function(_, i) assert(i == side.VAR_INTRO); return intro[1] end,
    sb1 = function() return SB1 end,
    sb2 = function() return SB2 end,
  }
  local env = { mem = mem, rom_write8 = function(off, v) mem.write8(ROM + off, v) end }
  return { env = env, mem = mem, save = save, flags = flags, intro = intro }
end

local function with_places(fn)
  return function()
    local rec, locate = romselect.current, side.locate
    romselect.current = { gameCode = "BPEE" }
    side.locate = function(_, d)
      local out = {}
      for i, s in ipairs(d.sites) do out[i] = s.at end
      return out
    end
    local ok, err = pcall(fn)
    romselect.current, side.locate, side.rec, side.places, side.data = rec, locate, nil, nil, nil
    assert(ok, err)
  end
end

local function tick(g, host, walking) side.tick(g.env, g.save, walking ~= false, host) end
local function story(g) return g.mem.read8(SB2 + side.SB2_STORY) end
local function record(g) return g.flags[side.FLAG_SET] == 1 and g.flags[side.FLAG_GIRL] or nil end

T.a_new_game_together_takes_the_hosts_side_and_keeps_the_character = with_places(function()
  for own = 0, 1 do
    local g = game(own)
    for _, s in ipairs(data.sites) do g.mem.write16(s.at, s.hw) end
    tick(g, nil) -- the host's word has not arrived yet
    assert(story(g) == own and record(g) == own)
    tick(g, 1 - own)
    assert(story(g) == 1 - own and record(g) == 1 - own, "the host's side")
    assert(g.mem.read8(SB2 + side.SB2_GENDER) == own, "the character is never touched")
    tick(g, nil) -- the host gone while still in the truck: the record stays
    assert(story(g) == 1 - own)
    for _, s in ipairs(data.sites) do
      local hw = g.mem.read16(s.at)
      assert(hw == side.patched(s.hw) and hw & 0x3F == s.hw & 0x3F and (hw >> 6 & 31) == side.SB2_STORY and hw >> 11 == 15, s.name)
    end
  end
end)

T.after_the_truck_nothing_changes_the_side_alone_or_with_another_partner = with_places(function()
  local g = game(1)
  tick(g, 0)
  g.intro[1] = 2 -- out of the truck
  g.mem.write8(SB2 + side.SB2_STORY, 1) -- as a reload of an older byte would leave it
  tick(g, nil)
  assert(story(g) == 0, "alone later: the same home")
  tick(g, 1)
  assert(story(g) == 0 and record(g) == 0, "a partner on the other side changes nothing")
end)

T.a_save_without_the_record_reads_its_own_gender = with_places(function()
  for own = 0, 1 do
    local g = game(own)
    g.intro[1] = 6 -- started before this, or by an older version (which changed the guest's gender itself)
    tick(g, 1 - own)
    assert(story(g) == own and record(g) == nil)
    g.mem.write8(SB2 + side.SB2_GENDER, 1 - own) -- "same" converts such a game: the story follows, as before
    tick(g, nil)
    assert(story(g) == 1 - own)
  end
end)

T.the_rooms_that_draw_the_player_read_the_character = with_places(function()
  local g = game(1)
  tick(g, 0)
  g.intro[1] = 6
  local key = next(data.own_maps)
  g.mem.write8(SB1 + 4, key // 256); g.mem.write8(SB1 + 5, key % 256)
  tick(g, nil)
  assert(story(g) == 1)
  g.mem.write8(SB1 + 5, 0); g.mem.write8(SB1 + 4, 0)
  tick(g, nil)
  assert(story(g) == 0)
end)

T.emerald_keeps_both_characters_once_its_places_are_found = with_places(function()
  local screen = require("lib.screen")
  side.rec, side.places = nil, nil
  assert(not screen.mixed_ok(), "not before the game was looked at")
  tick(game(0), nil)
  assert(screen.mixed_ok())
  romselect.current = { gameCode = "BPES" } -- another ROM: looked at anew
  assert(not screen.mixed_ok())
end)

T.not_walking_records_nothing = with_places(function()
  local g = game(1)
  tick(g, 0, false)
  assert(record(g) == nil and story(g) == 1)
end)

function T.the_record_is_each_players_own()
  for _, id in ipairs({ side.FLAG_SET, side.FLAG_GIRL }) do
    assert(policy.base(id) == 0, "not synced")
    local left = false
    for _, v in ipairs(marks.EMERALD.left) do left = left or v == id end
    assert(left, "\"continue from my game\" keeps the receiver's")
  end
end

-- A ROM built around the places: located by shape when the address is another one; a missing place means none
function T.the_places_are_found_by_their_shape_at_other_addresses()
  local mem = memory()
  local function put(at, s) for i = 1, #s do mem.write8(at + i - 1, s:byte(i)) end end
  local function code(hw) return string.pack("<I2I2I2I2I2", 0x2001, 0x4901, hw, 0x2800, 0xD001) end
  local x = 0x811C9DC5
  for _, h in ipairs({ 0x2001, 0x4900, 0x7A00, 0x2800, 0xD001 }) do
    x = ((x ~ (h & 0xFF)) * 0x01000193) & 0xFFFFFFFF
    x = ((x ~ (h >> 8)) * 0x01000193) & 0xFFFFFFFF
  end
  local d = { code = 0x400, sites = { { at = ROM + 0x104, hw = 0x7A00, before = 4, after = 6, hash = x, nth = 2, count = 2 } } }
  put(ROM + 0x200, code(0x7A00)); put(ROM + 0x300, code(0x7A00))
  assert(side.locate(mem, d)[1] == ROM + 0x304)
  put(ROM + 0x300, code(side.patched(0x7A00)))
  assert(side.locate(mem, d)[1] == ROM + 0x304, "patched already (a state loaded again)")
  put(ROM + 0x300, code(0x7A01))
  assert(side.locate(mem, d) == nil)
end

return T
