-- SPDX-License-Identifier: GPL-3.0-or-later

local fake = require("test.fake")
local rivalline = require("lib.rivalline")
local T = {}

local OWN, COOP = 0x4031, 0x40C2
local K = { VAR_STARTER_MON = OWN, VAR_COOP_RIVAL = COOP }
local BASE = 0x08100000
local G = { roots = { [BASE + 0x800] = 0, [BASE + 0x900] = 1, [BASE + 0xA00] = 2 }, rival_window = 0x400, rival_sites = 3,
  confirm = { { BASE + 0x840, BASE + 0x880 } }, park = { { BASE + 0x8F0, BASE + 0x8F8 }, { BASE + 0x8E0, BASE + 0x8E8 } } }

local function put(m, a, bytes) for i = 1, #bytes do m.write8(a + i - 1, bytes:byte(i)) end end
local function site(var, n, op, to) return string.pack("<BI2I2BBI4", 0x21, var, n, op or 6, 1, to or 0x08123456) end

local function rom(opts)
  opts = opts or {}
  local m = fake.mem()
  local logs = {}
  -- the real core rotates a 16-bit read at an odd address: the code must read the bytes
  local plain16 = m.read16
  m.read16 = function(a) if a % 2 == 1 then return (plain16(a - 1) >> 8 | plain16(a - 1) << 24 | m.read8(a + 1) << 16) & 0xFFFFFFFF end return plain16(a) end
  local env = { mem = m, log = function(s) logs[#logs + 1] = s end,
    rom_write8 = function(off, v) m.write8(BASE + off, v) end }
  env.rom_write8 = function(off, v) m.write8(0x08000000 + off, v) end
  for i = 0, 0xFFF do m.write8(BASE + i, 0xFF) end
  put(m, BASE + 0x500, site(OWN, 0))
  put(m, BASE + 0x600, site(OWN, 1, 7))
  put(m, BASE + 0x700, site(opts.coop and COOP or OWN, opts.coop and 3 or 2))
  if opts.decoy then put(m, BASE + 0x720, site(0x4032, 1)) put(m, BASE + 0x740, site(OWN, 5)) end
  if opts.extra then put(m, BASE + 0x760, site(OWN, 0)) end
  put(m, BASE + 0x10, site(OWN, 1)) -- below the window: not counted
  return env, logs
end

function T.scan_finds_the_sites_and_not_decoys()
  local env = rom({ decoy = true })
  local r = rivalline.new(env, G, K)
  local s = r:scan()
  assert(#s == 3, #s)
  assert(s[1].addr == BASE + 0x500 and s[1].n == 0 and s[3].n == 2)
  assert(r:patched() == 0)
end

function T.apply_restore_round_trip()
  local env = rom()
  local before = env.mem.readRange(BASE, 0x1000)
  local r = rivalline.new(env, G, K)
  assert(r:apply() and r:patched() == 3)
  assert((env.mem.read8(BASE + 0x501) | env.mem.read8(BASE + 0x502) << 8) == COOP and env.mem.read8(BASE + 0x503) == 1, "n + 1")
  assert(env.mem.read8(BASE + 0x703) == 3)
  assert(r:restore() and r:patched() == 0)
  assert(env.mem.readRange(BASE, 0x1000) == before, "byte for byte")
end

function T.scan_matches_sites_already_redirected()
  local env = rom({ coop = true })
  local r = rivalline.new(env, G, K)
  assert(#r:scan() == 3 and r:patched() == 1, "a reload keeps cart0 patched: its own bytes count")
  assert(r:apply() and r:patched() == 3)
end

function T.wrong_count_is_refused_and_logged_once()
  local env, logs = rom({ extra = true })
  local r = rivalline.new(env, G, K)
  assert(not r:apply() and r:patched() == 0)
  assert(not r:apply())
  assert(#logs == 1 and logs[1] == "rival line: 4 sites, expected 3: left as it is", logs[1])
end

function T.tick_changes_on_a_change_only()
  local env = rom()
  local r = rivalline.new(env, G, K)
  r:tick(nil); assert(r:patched() == 0)
  r:tick(0); assert(r:patched() == 0)
  r:tick(3); assert(r:patched() == 3)
  env.mem.write8(BASE + 0x501, 0x99) -- tick does not rewrite while the wish is unchanged
  r:tick(3); assert(env.mem.read8(BASE + 0x501) == 0x99)
  env.mem.write8(BASE + 0x501, COOP & 0xFF)
  r:tick(0); assert(r:patched() == 0 and (env.mem.read8(BASE + 0x501) | env.mem.read8(BASE + 0x502) << 8) == OWN)
  local r2 = rivalline.new(env, G, K) -- a Lua reload on a patched ROM copy
  r2:tick(2); assert(r2:patched() == 3)
  local r3 = rivalline.new(env, G, K)
  r3:tick(0); assert(r3:patched() == 0, "a reload on a patched copy and no line: put back")
end

function T.root_parsers_and_chose_starter()
  local env = rom()
  local m = env.mem
  local root = BASE + 0x800
  put(m, root, "\x6A\x5A" .. string.pack("<BI2I2", 0x16, 0x4001, 2) .. string.pack("<BI2I2", 0x16, 0x4002, 1)
    .. string.pack("<BI2I2", 0x16, 0x4003, 4) .. string.pack("<BI2I2", 0x16, 0x4004, 7)
    .. string.pack("<BI2I2BBI4", 0x21, 0x4055, 3, 6, 1, 0x08169E04) .. "\x0F\x00" .. string.pack("<I4", 0x0818EA19) .. "\x09\x04")
  local r = rivalline.new(env, G, K)
  local v = r:root_setvars(root)
  assert(#v == 4 and v[1][1] == 0x4001 and v[1][2] == 2 and v[4][1] == 0x4004 and v[4][2] == 7)
  assert(r:root_callstd(root) == root + 2 + 20 + 11 + 6, "the callstd of the loadword, not the root's start")
  put(m, BASE + 0x840, "\x0F\x00" .. string.pack("<I4", 0x0818E272) .. "\x09\x05" .. site(0x800D, 1, 6, BASE + 0x8C0))
  assert(r:chose_starter() == BASE + 0x8C0, "the first goto_if of the first confirm")
  local g = r:give_range()
  assert(g[1] == BASE + 0x8C0 and g[2] == BASE + 0x8E0, "up to the lowest RivalWalksTo")
  put(m, root, string.rep("\x00", 40))
  assert(r:root_setvars(root) == nil and r:root_callstd(root) == nil)
end

-- Radical Red's root: its own species vars and a bufferspeciesname sit between the four TEMP vars
function T.root_setvars_with_the_hack_own_commands()
  local env = rom()
  local root = BASE + 0x800
  put(env.mem, root, "\x6A\x5A" .. string.pack("<BI2I2", 0x16, 0x4001, 2) .. string.pack("<BI2I2", 0x16, 0x4002, 1)
    .. string.pack("<BI2I2", 0x16, 0x5124, 1) .. "\x7D\x01\x01\x00" .. string.pack("<BI2I2", 0x16, 0x5125, 1)
    .. string.pack("<BI2I2", 0x16, 0x4003, 4) .. string.pack("<BI2I2", 0x16, 0x4004, 7) .. "\x02")
  local v = rivalline.new(env, G, K):root_setvars(root)
  assert(v and v[1][2] == 2 and v[3][1] == 0x4003 and v[3][2] == 4 and v[4][2] == 7, "TEMP_1..4 found by their var ids")
  put(env.mem, root, "\x6A\x5A" .. string.pack("<BI2I2", 0x16, 0x4001, 2) .. string.pack("<BI2I2", 0x16, 0x5124, 1) .. "\x02")
  assert(rivalline.new(env, G, K):root_setvars(root) == nil, "a root without the four is refused")
end

-- the rival's walk round a player on Bulbasaur's tile: the Squirtle walk script (park[3]) and its list in the made-up image
local WALK = BASE + 0x7C0
local LIST, SLOT = BASE + 0x7F0, BASE + 0xFF0
local G3 = { roots = G.roots, rival_window = G.rival_window, rival_sites = 3, confirm = G.confirm,
  park = { { BASE + 0x8F0, BASE + 0x8F8 }, { BASE + 0x8E0, BASE + 0x8E8 }, { WALK, WALK + 16 } } }
local GAME_LIST = "\x10\x13\x13\x13\x13\x2e\xfe"
local function walk_rom(ptr)
  local env, logs = rom()
  put(env.mem, WALK, "\x4F\x08\x00" .. string.pack("<I4", ptr or LIST) .. "\x51\x00\x00\x05" .. string.pack("<I4", 0x08169D78) .. "\x02")
  put(env.mem, LIST, GAME_LIST)
  return env, logs
end
local function ptr_of(env) return string.unpack("<I4", env.mem.readRange(WALK + 3, 4)) end

function T.walk_only_for_line_3_with_bulbasaur()
  local env = walk_rom()
  local before = env.mem.readRange(BASE, 0x1000)
  local r = rivalline.new(env, G3, K, SLOT)
  r:tick(3, 2); assert(r:patched() == 3 and ptr_of(env) == LIST, "the partner has Bulbasaur: the game's walk")
  r:tick(3, 1); assert(ptr_of(env) == LIST)
  r:tick(1, 0); assert(ptr_of(env) == LIST, "Bulbasaur with another line: the game's walk")
  r:tick(3, 0)
  assert(ptr_of(env) == SLOT and env.mem.readRange(SLOT, 8) == rivalline.WALK_AROUND and r:walking_around())
  assert(env.mem.readRange(LIST, 7) == GAME_LIST, "the game's list is never touched")
  r:tick(3, 0); assert(ptr_of(env) == SLOT)
  r:tick(0, 0)
  assert(r:patched() == 0 and not r:walking_around())
  assert(env.mem.readRange(BASE, 0x1000) == before, "byte for byte: pointer back, slot free again")
end

function T.walk_list_ends_where_the_game_s_ends()
  -- the game's list: down 1, right 4, face up. The own one: down 2, right 4, up 1 (the same final tile and facing)
  local a = rivalline.WALK_AROUND
  local dx, dy = 0, 0
  for i = 1, #a do
    local c = a:byte(i)
    if c == 0x10 then dy = dy + 1 elseif c == 0x11 then dy = dy - 1 elseif c == 0x13 then dx = dx + 1 end
  end
  assert(dx == 4 and dy == 1 and a:byte(#a) == 0xFE and a:byte(#a - 1) == 0x11, "ends 4 right, 1 down, facing up")
  assert(#a == 8)
end

function T.walk_reload_on_a_redirected_copy()
  local env = walk_rom()
  rivalline.new(env, G3, K, SLOT):tick(3, 0)
  local r2 = rivalline.new(env, G3, K, SLOT)
  r2:tick(3, 0); assert(ptr_of(env) == SLOT, "kept")
  local r3 = rivalline.new(env, G3, K, SLOT)
  r3:tick(0, 0); assert(ptr_of(env) == LIST and env.mem.readRange(SLOT, 8) == string.rep("\xFF", 8), "a reload with no line puts it back")
end

function T.walk_refused_when_the_script_or_the_slot_is_not_as_expected()
  local env, logs = walk_rom(0x08123456) -- another pointer
  local r = rivalline.new(env, G3, K, SLOT)
  r:tick(3, 0); r:tick(3, 0)
  assert(r:patched() == 3 and ptr_of(env) == 0x08123456 and #logs == 1, "left as it is, logged once")
  local env2, logs2 = walk_rom()
  put(env2.mem, SLOT, "\x00")
  local r2 = rivalline.new(env2, G3, K, SLOT)
  r2:tick(3, 0); r2:tick(3, 0)
  assert(ptr_of(env2) == LIST and #logs2 == 1, "the slot is taken: the game's walk")
  local env3 = walk_rom()
  local r3 = rivalline.new(env3, G3, K, nil)
  r3:tick(3, 0); assert(ptr_of(env3) == LIST, "no slot")
  local env4 = walk_rom()
  put(env4.mem, WALK, "\x4E")
  local r4 = rivalline.new(env4, G3, K, SLOT)
  r4:tick(3, 0); assert(ptr_of(env4) == LIST)
end

return T
