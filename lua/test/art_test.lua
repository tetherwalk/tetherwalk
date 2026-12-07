-- SPDX-License-Identifier: GPL-3.0-or-later

local art = require("lib.art")
local sprites = require("data.sprites")
local T = {}

-- The ROM (read only) and the reference sheets of tools/sprite-small.mjs, when this machine has them; the tests that need
-- them say so and pass without them (check.sh runs where the ROM may be missing).
-- COOP_ROM, else `rom=` in this machine's paths.conf (the file tools/local-paths.mjs reads), else a neutral folder in the home.
local function default_rom()
  local home = os.getenv("HOME") or os.getenv("USERPROFILE") or "."
  local f = io.open(os.getenv("COOP_PATHS") or (home .. "/.config/tetherwalk/paths.conf"), "r")
  if f then
    for line in f:lines() do
      local v = line:match("^%s*rom%s*=%s*(.-)%s*$")
      if v and v ~= "" then f:close(); return v end
    end
    f:close()
  end
  return home .. "/tetherwalk-roms/Pokemon - Emerald Version (USA, Europe).gba"
end
local ROM_PATH = os.getenv("COOP_ROM") or default_rom()
local here = (arg and arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local SMALL_ROOT = here .. "/../../.local/sprites-small"
local function slurp(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end
local rom = slurp(ROM_PATH)

-- art and the sprite data of the ROM under test: lua/data/<dir>/sprites.lua of its record in data/roms.lua (BPEE: the default
-- modules). The other ROM's art module is loaded beside the default one and the default is put back, so later tests are unchanged.
local function rom_art()
  if not rom then return art, sprites, nil end
  local code, rev = rom:sub(0xAD, 0xB0), rom:byte(0xBD)
  for _, r in ipairs(require("data.roms")) do
    if r.gameCode == code and r.revision == rev then
      if not r.dir then return art, sprites, nil end
      local data = dofile(here .. "/../data/" .. r.dir .. "/sprites.lua")
      local saved = { package.loaded["data.sprites"], package.loaded["lib.art"], package.loaded["data.expected"] }
      package.loaded["data.sprites"], package.loaded["lib.art"] = data, nil
      package.loaded["data.expected"] = dofile(here .. "/../data/" .. r.dir .. "/expected.lua") -- the free ROM starts after this ROM's stub and table
      local other = require("lib.art")
      package.loaded["data.sprites"], package.loaded["lib.art"], package.loaded["data.expected"] = saved[1], saved[2], saved[3]
      return other, data, r.dir
    end
  end
  return art, sprites
end

-- A bus over the ROM string with the writes on top (ROM addresses only).
local function rom_env()
  local w = {}
  local function r8(a) return w[a] or rom:byte(a - 0x08000000 + 1) end
  local mem = {}
  function mem.read8(a) return r8(a) end
  function mem.read32(a) return r8(a) | r8(a + 1) << 8 | r8(a + 2) << 16 | r8(a + 3) << 24 end
  function mem.readRange(a, n)
    local s = rom:sub(a - 0x08000000 + 1, a - 0x08000000 + n)
    if not next(w) then return s end
    local t = {}
    for i = 0, n - 1 do t[i + 1] = string.char(r8(a + i)) end
    return table.concat(t)
  end
  return { mem = mem, written = w, rom_write8 = function(off, v) w[0x08000000 + off] = v end }
end

function T.wiring_data()
  for _, g in pairs(sprites.partner_gfx) do assert(g[0] == 76 and g[1] == 77, "the spare graphics ids") end
  assert(sprites.small_rival_pic[71] == 91 and sprites.small_rival_pic[72] == 92, "the spare front pictures")
  assert(#sprites.sheets == 20)
end

function T.lz77()
  local data = {}
  for i = 1, 0x800 do data[i] = string.char((i * 37) % 256) end
  data = table.concat(data)
  local packed = art.lz77_literal(data)
  assert(#packed % 4 == 0 and packed:byte(1) == 0x10 and art.lz77(packed, 1) == data, "literal round trip")
  -- a back-reference: "ab" then copy 4 from 2 back -> "ababab"
  assert(art.lz77(string.pack("<I4", 0x10 | 6 << 8) .. "\x20ab\x10\x01", 1) == "ababab")
end

-- A 16x32 figure (rows 2-29 opaque, outline colour 1 at the border, 2 inside); cut row 20, head 10.
function T.small_sheet()
  local px = {}
  for y = 0, 31 do
    px[y] = {}
    for x = 0, 15 do
      px[y][x] = (y < 2 or y > 29 or x < 3 or x > 12) and 0 or ((y == 2 or y == 29 or x == 3 or x == 12) and 1 or 2)
    end
  end
  local bytes = {}
  for t = 0, 7 do
    local ty, tx = (t // 2) * 8, (t % 2) * 8
    for y = 0, 7 do for x = 0, 7, 2 do bytes[#bytes + 1] = string.char(px[ty + y][tx + x] | px[ty + y][tx + x + 1] << 4) end end
  end
  local out = art.small_sheet({ w = 16, h = 32, cut = { 20 }, head = 10, recolour = { [2] = 3 } }, table.concat(bytes))
  local function at(s, x, y) local b = s:byte((y // 8 * 2 + x // 8) * 32 + (y % 8) * 4 + (x % 8) // 2 + 1); return x % 2 == 0 and b & 15 or b >> 4 end
  for x = 0, 15 do assert(at(out, x, 2) == 0, "everything drops one row") end
  for y = 3, 11 do for x = 0, 15 do assert(at(out, x, y) == px[y - 1][x], "the head is pixel-identical") end end
  assert(at(out, 5, 20) == 3 and at(out, 3, 20) == 1, "the garment recoloured below the head, the outline kept")
  assert(at(out, 5, 29) == 1 and at(out, 5, 30) == 0, "the feet on the same ground row")
end

-- The Lua surgery against the approved sheets of tools/sprite-small.mjs (run it first), byte for byte.
function T.rom_sheets_identical()
  if not rom then print("  art: no ROM at " .. ROM_PATH .. ", skipping the byte-for-byte check"); return end
  local art, sprites, dir = rom_art()
  local SMALL_DIR = SMALL_ROOT .. (dir and ("-" .. dir) or "") .. "/"
  if #sprites.sheets == 0 then return end
  if dir and not slurp(SMALL_DIR .. sprites.sheets[1].name .. ".4bpp") then SMALL_DIR = SMALL_ROOT .. "/" end -- a game with Emerald's sheets (the Spanish one) has no folder of its own
  if not slurp(SMALL_DIR .. sprites.sheets[1].name .. ".4bpp") then
    print("  art: no " .. SMALL_DIR .. " (node tools/sprite-small.mjs [rom] [--game dir]), skipping the byte-for-byte check"); return
  end
  local built = art.build(rom_env().mem.readRange)
  for _, s in ipairs(sprites.sheets) do
    assert(built[s.name].raw == slurp(SMALL_DIR .. s.name .. ".4bpp"), s.name .. ": differs from tools/sprite-small.mjs")
    if s.lz then assert(built[s.name].blob == slurp(SMALL_DIR .. s.name .. ".4bpp.lz"), s.name .. ".lz differs") end
  end
end

-- Both roles on the real ROM: every original matches, it fits, and the pointers lead to the small or original sheets. Written
-- from the ROM's own sprites.lua (Emerald's 20 sheets, FireRed's 14), so every game is checked by the same lines.
function T.rom_apply()
  if not rom then print("  art: no ROM, skipping the wiring check"); return end
  local e = rom_env()
  local art, sprites = rom_art()
  if sprites.approved == false then -- the art is ready but not approved (data/<rom>/sprites.lua): apply writes nothing
    assert(art.apply(e, "guest") and art.apply(e, "host") and not next(e.written), "no ROM byte written while unapproved")
    print("  art: not approved on this ROM, skipping the wiring check"); return
  end
  if #sprites.sheets == 0 then -- no small art on this game (data/<rom>/sprites.lua): apply writes nothing
    assert(art.apply(e, "guest") and art.apply(e, "host") and not next(e.written), "no ROM byte written")
    print("  art: no small art on this ROM, skipping the wiring check"); return
  end
  local sheet_addr = {} -- the original sheets of this ROM, by name
  for _, sh in ipairs(sprites.sheets) do sheet_addr[sh.name] = sh.addr end
  local built = art.build(e.mem.readRange)
  local _, ptrs, used = art.plan(e.mem.readRange, built)
  assert(art.BASE + used <= art.LIMIT)
  for _, p in ipairs(ptrs) do assert(e.mem.read32(p.addr) == p.orig, string.format("original at %08X", p.addr)) end
  local function sheet_of(gfx, entry) -- gfx id -> the data of frame table entry `entry`
    local info = e.mem.read32(sprites.GFX_INFO_PTRS + gfx * 4)
    return e.mem.read32(e.mem.read32(info + 0x1C) + entry * 8)
  end
  local function back_of(pic) return e.mem.read32(e.mem.read32(sprites.BACK_TEMPLATES + pic * 0x18 + 0x0C)) end
  local small = function(name) return built[name].raw end
  local function is(addr, bytes) return e.mem.readRange(addr, #bytes) == bytes end
  local function own(c, kind) return c.who .. "-overworld-" .. kind end

  assert(art.apply(e, "guest"))
  for _, c in ipairs(sprites.chars) do
    for _, g in ipairs(c.gfx) do assert(is(sheet_of(g[1], 0), small(own(c, g[4][1]))), c.who .. " own graphics " .. g[1] .. ": the small sheet") end
    assert(sheet_of(c.spare[1], 0) == sheet_addr[own(c, "normal")], c.who .. ": the partner (Player 1) in the original sheets")
    assert(is(back_of(c.back.pic), small(c.who .. "-battle-back")) and back_of(c.spare_back.pic) == sheet_addr[c.who .. "-battle-back"],
      c.who .. ": own back picture small, the partner's original")
    if c.spare_front then assert(is(e.mem.read32(sprites.FRONT_PICS + c.spare_front.pic * 8), built[c.who .. "-front"].blob), "the small rival") end
  end

  assert(art.apply(e, "host"), "the other role over it (a promoted guest)")
  for _, c in ipairs(sprites.chars) do
    assert(sheet_of(c.gfx[1][1], 0) == sheet_addr[own(c, "normal")] and is(sheet_of(c.spare[1], 0), small(own(c, "normal"))), c.who .. ": Player 1 normal, partner small")
    assert(back_of(c.back.pic) == sheet_addr[c.who .. "-battle-back"] and is(back_of(c.spare_back.pic), small(c.who .. "-battle-back")))
    assert(e.mem.read32(sprites.BACK_PALS + c.spare_back.pic * 8) == c.back.pal, "the spare back picture keeps the character's palette")
  end
  assert(art.apply(e, "host"), "reinstall")

  e.rom_write8(sprites.GFX_INFO_PTRS + sprites.chars[1].spare[1] * 4 - 0x08000000, 0x12)
  local ok, err = art.apply(e, "host")
  assert(not ok and err:find("not the original"), "a pointer that is not ours or the original")
end

-- avatar flags -> variant; the info a spare id takes per role and variant, with a fallback to none
function T.avatar_variants()
  assert(art.variant_of(0) == nil and art.variant_of(0x01) == nil and art.variant_of(0x21) == nil)
  assert(art.variant_of(0x02) == "mach" and art.variant_of(0x04) == "acro" and art.variant_of(0x08) == "surf" and art.variant_of(0x10) == "under")
  assert(art.variant_of(0x0A) == "surf" and art.variant_of(0x18) == "under", "the first set bit wins: dive, surf, acro, mach")
  local was, wasv = art.applied, art.variants
  art.applied, art.variants = nil, { [5] = { normal = { orig = 1, small = 2 } } }
  assert(art.avatar_info("host", 5, nil) == nil, "without the art nothing is offered")
  art.applied = true
  assert(art.avatar_info("host", 5, nil) == 2 and art.avatar_info("guest", 5, nil) == 1, "host: the small info; guest: the original")
  assert(art.avatar_info("host", 5, "surf") == nil, "a variant the game has no sheet for")
  art.variants = { [5] = { normal = { orig = 1, small = 2 }, bike = { orig = 3, small = 4 }, surfing = { orig = 5, small = 6 } } }
  assert(art.avatar_info("host", 5, "mach") == 4 and art.avatar_info("guest", 5, "acro") == 3, "one bike sheet serves both bikes")
  assert(art.avatar_info("guest", 5, "surf") == 5, "the first kind found: surfing")
  assert(art.avatar_info("host", 9, nil) == nil, "an unknown spare id")
  art.applied, art.variants = was, wasv
end

function T.partner_version()
  local b = { [0x100] = 3 }
  local mem = { read8 = function(a) return b[a] end, write8 = function(a, v) b[a] = v end }
  local was = art.applied
  art.applied = nil
  art.partner_version(mem, 0x100, true)
  assert(b[0x100] == 3, "without the art nothing changes")
  art.applied = true
  art.partner_version(mem, 0x100, true)
  assert(b[0x100] == art.VERSION_RUBY)
  art.partner_version(mem, 0x100, false)
  assert(b[0x100] == art.VERSION_OWN)
  art.applied = was
end

return T
