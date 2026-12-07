-- SPDX-License-Identifier: GPL-3.0-or-later

-- The party icons on CFRU builds (Radical Red 4.1). CFRU moved the icon
-- tables (a pointer per species to its icon, a palette index per species) out of FireRed's place and kept only the palette table there;
-- lib/obs.lua reads them by name, so the generated data (tools/games/<id>.mjs pins) decide what the portal's OBS page can draw.
-- Without an image: the data and the reader are checked on a fake ROM laid out from the data's own addresses. With COOP_ICON_IMAGE_<ID>
-- (the patched image, written by tools/icons-cfru.test.mjs from COOP_ROM + COOP_PATCH) the reader runs over the real bytes; skipped else.
local F = require("test.fake")
local T = {}

local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local FR_TABLE, FR_INDICES = 0x083D37A0, 0x083D3E80 -- where FireRed keeps them; the CFRU games left stale copies there (wiped icons behind them)

-- runs fn(obs, K, names) with lib.obs built from one game's data, then puts the loaded game back
local function with_game(id, fn)
  local dir = here .. "/../data/" .. id .. "/"
  local keep = {}
  for k, v in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then keep[k] = v end end
  for k in pairs(keep) do package.loaded[k] = nil end
  local syms = dofile(dir .. "symbols.lua")
  local names = dofile(dir .. "names.lua")
  package.loaded["data.symbols"] = syms
  package.loaded["data.names"] = names
  package.loaded["data.tweaks"] = dofile(dir .. "tweaks.lua")
  package.loaded["data.expected"] = dofile(dir .. "expected.lua")
  local ok, err = pcall(function() return fn(require("lib.obs"), syms.const, names) end)
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(keep) do package.loaded[k] = v end
  if not ok then error(err, 0) end
end

local GAMES = { rr41 = "RR41" }

local function data_resolve(id)
  with_game(id, function(obs, K, names)
    for _, n in ipairs({ "gMonIconTable", "gMonIconPaletteIndices", "gMonIconPaletteTable" }) do
      assert(math.type(names[n]) == "integer", id .. ": " .. n .. " is resolved")
    end
    assert(obs.ICON_TABLE ~= FR_TABLE and obs.ICON_PAL_INDEX ~= FR_INDICES, id .. ": not FireRed's stale copies")
    assert(obs.ICON_TABLE > obs.ICON_PAL_INDEX, id .. ": the table follows the indices in CFRU's space")
    assert(obs.ICON_SPECIES == K.SPECIES_COUNT - 1, id .. ": an icon for every species row, not FireRed's 411 (" .. obs.ICON_SPECIES .. ")")
    assert(obs.ICON_SPECIES > 411)
  end)
end

-- the CFRU layout on a fake ROM: the table, the indices and the three-row palette table at the data's addresses; a species above FireRed's 411
local function fake_layout(id)
  with_game(id, function(obs, K)
    local env = F.mem()
    local m = env
    local sp = obs.ICON_SPECIES -- the last species: the boundary the old reader cut at 411
    local gfx, pal = 0x09F00000, 0x09F00400
    m.write32(obs.ICON_TABLE + sp * 4, gfx)
    for i = 0, obs.ICON_FRAME - 1 do m.write8(gfx + i, 0x11) end
    m.write8(obs.ICON_PAL_INDEX + sp, 2)
    m.write32(obs.ICON_PALETTES + 2 * 8, pal)
    for i = 0, obs.ICON_PAL - 1 do m.write8(pal + i, 0) end
    m.write16(pal + 2, 0x7C1F)
    local o = require("lib.obs").new(m, require("lib.save").new(m))
    local h = o:icon(sp)
    assert(h and #h == 2 * (obs.ICON_FRAME + obs.ICON_PAL), id .. ": the last species' icon arrives (frame and palette)")
    assert(h:sub(1, 4) == "1111" and h:sub(2 * obs.ICON_FRAME + 1, 2 * obs.ICON_FRAME + 8) == "00001f7c", id .. ": the bytes as laid out")
    assert(o:icon(sp + 1) == nil, id .. ": none past the table")
    assert(o:icon(sp - 1) == nil, id .. ": a species without a pointer has none")
  end)
end

function T.rr41_icon_tables_are_cfrus_not_firereds() data_resolve("rr41") end
function T.rr41_icons_past_firereds_411_come_from_the_data() fake_layout("rr41") end

-- ---- the real image (skipped without it) -------------------------------------------------------------------------------------

local function slurp(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- memory over the image: only what the reader asks (ROM reads from 0x08000000)
local function image_mem(img)
  local m = {}
  function m.read8(a) return img:byte(a - 0x08000000 + 1) or 0xFF end
  function m.read32(a) return string.unpack("<I4", img, a - 0x08000000 + 1) end
  function m.readRange(a, n) return img:sub(a - 0x08000000 + 1, a - 0x08000000 + n) end
  return m
end

local function real_image(id)
  local path = os.getenv("COOP_ICON_IMAGE_" .. GAMES[id])
  local img = path and path ~= "" and slurp(path)
  if not img then return end
  with_game(id, function(obs, K)
    local m = image_mem(img)
    local o = require("lib.obs").new(m, nil)
    local got, tail_ok, empty = 0, 0, 0
    for sp = 1, obs.ICON_SPECIES do
      local h = o:icon(sp)
      if h then
        got = got + 1
        assert(#h == 2 * (obs.ICON_FRAME + obs.ICON_PAL), id .. ": species " .. sp .. " has a whole icon")
        -- CFRU stores the species' own palette (32 bytes) right after its 1,024-byte icon: the palette row the index names is the same
        local gfx = m.read32(obs.ICON_TABLE + sp * 4)
        if m.readRange(gfx + 1024, obs.ICON_PAL) == m.readRange(m.read32(obs.ICON_PALETTES + m.read8(obs.ICON_PAL_INDEX + sp) * 8), obs.ICON_PAL) then
          tail_ok = tail_ok + 1
        end
        if not h:sub(1, 2 * obs.ICON_FRAME):find("[^0]") then empty = empty + 1 end
      end
    end
    assert(got == obs.ICON_SPECIES, id .. ": every species row has an icon (" .. got .. " of " .. obs.ICON_SPECIES .. ")")
    assert(tail_ok >= got - 8, id .. ": the palette row the index names is the icon's own palette (" .. tail_ok .. " of " .. got .. ")")
    assert(empty <= 2, id .. ": the frames carry pixels (" .. empty .. " blank)")
    assert(o:icon(obs.ICON_SPECIES + 1) == nil and o:icon(0) == nil)
    -- a known species: Bulbasaur (1) and the last row each draw something, and the first frame's bytes are the ROM's, byte for byte
    for _, sp in ipairs({ 1, 25, obs.ICON_SPECIES }) do
      local gfx = m.read32(obs.ICON_TABLE + sp * 4)
      assert(o:icon(sp):sub(1, 2 * obs.ICON_FRAME) == (m.readRange(gfx, obs.ICON_FRAME):gsub(".", function(c) return string.format("%02x", c:byte()) end)),
        id .. ": species " .. sp .. "'s frame is the ROM's")
    end
  end)
end

function T.rr41_icons_read_the_real_image() real_image("rr41") end

return T
