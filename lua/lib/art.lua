-- SPDX-License-Identifier: GPL-3.0-or-later

local loader = require("lib.loader")
local sprites = require("data.sprites")
local expected = require("data.expected")
local rom = require("lib.rom")

local M = {}
M.SKIN_SIZE = 0x200 -- the end of this room is lib/skin.lua's (the players' skin tones)
M.BASE, M.LIMIT = expected.tableBase + expected.tableMax, rom.ART_END - M.SKIN_SIZE -- after the stub and the one-time table (all 0xFF in the original ROM), up to the game's art end (lib/rom.lua); lib/tweaks.lua uses the top block
M.VERSION_RUBY = 2
M.VERSION_OWN = sprites.own_version or 3 -- this game's own gLinkPlayers version (Emerald 3; data/<rom>/sprites.lua)

-- ---- the surgery (a port of tools/sprite-small.mjs; frames are px[y][x], 0-based) --------------------------------------

local function chars(t) -- byte values -> string, in chunks (string.char takes a limited number of arguments)
  local parts = {}
  for i = 1, #t, 4096 do parts[#parts + 1] = string.char(table.unpack(t, i, math.min(i + 4095, #t))) end
  return table.concat(parts)
end

--- LZ77 (the BIOS's type 0x10) at s's 1-based index off -> the decompressed string
---@param s string compressed data
---@param off integer 1-based index of the header
---@return string
function M.lz77(s, off)
  assert(s:byte(off) == 0x10, "not LZ77")
  local n, out, o, i = string.unpack("<I4", s, off) >> 8, {}, 0, off + 4
  while o < n do
    local flags = s:byte(i)
    i = i + 1
    for b = 7, 0, -1 do
      if o >= n then break end
      if flags & (1 << b) ~= 0 then
        local b1, b2 = s:byte(i, i + 1)
        i = i + 2
        local disp = ((b1 & 15) << 8 | b2) + 1
        for _ = 1, (b1 >> 4) + 3 do
          if o >= n then break end
          o = o + 1
          out[o] = out[o - disp]
        end
      else
        o = o + 1
        out[o] = s:byte(i)
        i = i + 1
      end
    end
  end
  return chars(out)
end

--- LZ77 with literals only: valid for the game's decompressor, just not smaller (as the tool's lz77Literal).
--- Note: no back-references; add a real compressor if free ROM ever runs short.
---@param data string
---@return string
function M.lz77_literal(data)
  local out = { string.pack("<I4", 0x10 | #data << 8) }
  for i = 1, #data, 8 do out[#out + 1] = "\0" .. data:sub(i, i + 7) end
  local s = table.concat(out)
  return s .. string.rep("\0", -#s % 4)
end

local function frame(data, f, w, h)
  local px, tw, base = {}, w // 8, f * (w * h // 2)
  for y = 0, h - 1 do px[y] = {} end
  for t = 0, tw * (h // 8) - 1 do
    local ty, tx = (t // tw) * 8, (t % tw) * 8
    for y = 0, 7 do
      local row = px[ty + y]
      for x = 0, 7, 2 do
        local b = data:byte(base + t * 32 + y * 4 + x // 2 + 1)
        row[tx + x], row[tx + x + 1] = b & 15, b >> 4
      end
    end
  end
  return px
end

local function tiles(px, w, h, out)
  local tw = w // 8
  for t = 0, tw * (h // 8) - 1 do
    local ty, tx = (t // tw) * 8, (t % tw) * 8
    for y = 0, 7 do
      local row = px[ty + y]
      for x = 0, 7, 2 do out[#out + 1] = row[tx + x] | row[tx + x + 1] << 4 end
    end
  end
end

local N4 = { { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } }
local function clear(px, w, h, x, y) return y >= 0 and y < h and x >= 0 and x < w and px[y][x] == 0 end -- outside: not clear
local function edge(px, w, h, x, y)
  if px[y][x] == 0 then return false end
  for _, d in ipairs(N4) do if clear(px, w, h, x + d[1], y + d[2]) then return true end end
  return false
end

-- The sheet's outline colours: on the figure's border at least 30% of the time, the most bordering first.
local function outlines(frames, w, h)
  local all, border = {}, {}
  for c = 0, 15 do all[c], border[c] = 0, 0 end
  for _, px in ipairs(frames) do
    for y = 0, h - 1 do
      for x = 0, w - 1 do
        local c = px[y][x]
        if c ~= 0 then
          all[c] = all[c] + 1
          if edge(px, w, h, x, y) then border[c] = border[c] + 1 end
        end
      end
    end
  end
  local out = {}
  for c = 1, 15 do if all[c] > 0 and border[c] >= 0.3 * all[c] then out[#out + 1] = c end end
  table.sort(out, function(a, b) return border[a] > border[b] or (border[a] == border[b] and a < b) end)
  return out
end

-- The map of frame f (0-based) in that frame's own rows.
local function map_of(s, f)
  local pose
  for _, p in ipairs(s.poses or {}) do
    for _, pf in ipairs(p.frames) do if pf == f then pose = p end end
    if pose then break end
  end
  local d = pose and 0 or (s.shift and s.shift[f + 1] or 0)
  local src = pose or s
  local cut = {}
  for i, r in ipairs(src.cut) do cut[i] = r + d end
  return cut, src.head + d
end

-- Removes the cut rows and drops everything above them; repairs the seams with the outline colour that closed them;
-- recolours the garment below the head.
local function small(px, w, h, cut, head, s, outline)
  local isCut, k = {}, 0
  for _, r in ipairs(cut) do if not isCut[r] then isCut[r], k = true, k + 1 end end
  local src, n = {}, 0
  for _ = 1, k do src[n], n = -1, n + 1 end
  for y = 0, h - 1 do if not isCut[y] then src[n], n = y, n + 1 end end
  assert(n == h, "a cut row is outside the frame")
  local out = {}
  for y = 0, h - 1 do
    local row = {}
    for x = 0, w - 1 do row[x] = src[y] < 0 and 0 or px[src[y]][x] end
    out[y] = row
  end
  local fix = {}
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      if out[y][x] ~= 0 and edge(out, w, h, x, y) and not edge(px, w, h, x, src[y]) then
        local closed
        if clear(out, w, h, x, y + 1) then closed = px[src[y] + 1][x] else closed = px[src[y] - 1][x] end
        local ok = false
        for _, c in ipairs(outline) do if c == closed then ok = true end end
        fix[#fix + 1] = { x, y, ok and closed or outline[1] }
      end
    end
  end
  for _, f in ipairs(fix) do out[f[2]][f[1]] = f[3] end
  local c0, c1 = s.cols and s.cols[1] or 0, s.cols and s.cols[2] or math.huge
  for y = 0, h - 1 do
    if src[y] > head then
      local row = out[y]
      for x = 0, w - 1 do
        local r = x >= c0 and x <= c1 and s.recolour[row[x]]
        if r then row[x] = r end
      end
    end
  end
  return out
end

--- One sheet of lua/data/sprites.lua from its original 4bpp bytes -> the small sheet's 4bpp bytes.
---@param s table sheet record of data/sprites.lua
---@param data string 4bpp bytes
---@return string
function M.small_sheet(s, data)
  local w, h = s.w, s.h
  local n = #data // (w * h // 2)
  local frames = {}
  for f = 0, n - 1 do frames[f + 1] = frame(data, f, w, h) end
  local outline, out = outlines(frames, w, h), {}
  for f = 0, n - 1 do
    local cut, head = map_of(s, f)
    tiles(small(frames[f + 1], w, h, cut, head, s, outline), w, h, out)
  end
  return chars(out)
end

--- Every small sheet: name -> { raw = 4bpp, blob = what goes into ROM (LZ77 for a front picture) }.
--- read(addr, n) -> string (the ROM, read only).
---@param read fun(addr:integer,n:integer):string
---@return table<string,table> sheets
function M.build(read)
  local out = {}
  for _, s in ipairs(sprites.sheets) do
    local data
    if s.lz then
      local n = string.unpack("<I4", read(s.addr, 4)) >> 8
      data = M.lz77(read(s.addr, 4 + n + n // 8 + 8), 1)
    else
      data = read(s.addr, s.size)
    end
    local raw = M.small_sheet(s, data)
    out[s.name] = { raw = raw, blob = s.lz and M.lz77_literal(raw) or raw }
  end
  return out
end

-- ---- the wiring --------------------------------------------------------------------------------------------------------

--- The art's place in free ROM (the same in both roles) and the pointers rewritten.
--- read(addr, n) -> string; built: M.build's. Returns blobs { addr, bytes } and pointers { addr, orig, host, guest }
--- (host/guest: the value in that role, nil = left as it is), or raises an error.
---@param read fun(addr:integer,n:integer):string
---@param built table result of M.build
---@return table[] blobs
---@return table[] ptrs
function M.plan(read, built)
  local at, blobs, ptrs = M.BASE, {}, {}
  local function put(bytes)
    local a = at
    blobs[#blobs + 1] = { addr = a, bytes = bytes }
    at = (at + #bytes + 3) & ~3
    return a
  end
  local function ptr(addr, orig, host, guest) ptrs[#ptrs + 1] = { addr = addr, orig = orig, host = host, guest = guest } end
  -- a table's slot for entry i: a number is a vanilla-layout table (the pret symbol's address, its own stride), a
  -- { base, stride, offset } is a struct field (1.9.2's gTrainerBacksprites / gTrainerSprites: data/<rom>/sprites.lua)
  local function slot(spec, stride, off, i)
    if type(spec) == "table" then return spec[1] + i * spec[2] + spec[3] end
    return spec + i * stride + off
  end
  local where = {}
  for _, s in ipairs(sprites.sheets) do where[s.name] = { new = put(built[s.name].blob), old = s.addr, size = s.size } end
  -- a copy of an original frame table (8-byte entries: data, size) with its frames aimed at the small sheets
  local function frames(images, n, names)
    local t = {}
    for i = 0, n - 1 do
      local e = read(images + i * 8, 8)
      local p, q = string.unpack("<I4", e), nil
      for _, name in ipairs(names) do
        local w = where[name]
        if p >= w.old and p < w.old + w.size then q = w.new + p - w.old end
      end
      if not q then error(string.format("frame %d of the table at %08X is not in %s", i, images, table.concat(names, ", "))) end
      t[#t + 1] = string.pack("<I4", q) .. e:sub(5)
    end
    -- a relative table (1.9.2: one entry, its frames follow each other in memory) walks on from the first sheet into the
    -- next ones: the small sheets must lie in the same order, one right after the other
    if n == 1 and #names > 1 then
      for i = 2, #names do
        assert(where[names[i]].new == where[names[i - 1]].new + where[names[i - 1]].size,
          "the small sheets of a relative frame table are not contiguous: " .. names[i])
      end
    end
    return put(table.concat(t))
  end
  local variants = {} -- spare graphics id -> kind -> { orig = the original info, small = the small one } (avatar_info)
  for _, c in ipairs(sprites.chars) do
    local normal
    local kinds_of = {}
    variants[c.spare[1]] = kinds_of
    for _, g in ipairs(c.gfx) do
      local id, info, n, kinds = g[1], g[2], g[3], {}
      for i, k in ipairs(g[4]) do kinds[i] = c.who .. "-overworld-" .. k end
      local raw = read(info, 0x24)
      local tbl = frames(string.unpack("<I4", raw, 0x1D), n, kinds)
      local new = put(raw:sub(1, 0x1C) .. string.pack("<I4", tbl) .. raw:sub(0x21))
      ptr(sprites.GFX_INFO_PTRS + id * 4, info, nil, new)
      kinds_of[g[4][1]] = { orig = info, small = new }
      if g[4][1] == "normal" then normal = { new = new, old = info } end
    end
    ptr(sprites.GFX_INFO_PTRS + c.spare[1] * 4, c.spare[2], normal.new, normal.old)
    local b, sb = c.back, c.spare_back
    local tbl = frames(b.images, b.n or 4, { c.who .. "-battle-back" })
    ptr(slot(sprites.BACK_TEMPLATES, 0x18, 0x0C, b.pic), b.images, nil, tbl) -- SpriteTemplate.images
    ptr(slot(sprites.BACK_TEMPLATES, 0x18, 0x0C, sb.pic), sb.images, tbl, b.images)
    ptr(slot(sprites.BACK_ANIMS, 4, 0, sb.pic), sb.anims, b.anims, b.anims)
    ptr(slot(sprites.BACK_PALS, 8, 0, sb.pic), sb.pal, b.pal, b.pal)
    if c.spare_front then -- a game whose rival is the player's character too (Emerald); none on FireRed
      local f, sf, front = where[c.who .. "-front"].new, c.spare_front, c.front
      ptr(slot(sprites.FRONT_PICS, 8, 0, sf.pic), sf.data, f, f)
      ptr(slot(sprites.FRONT_PALS, 8, 0, sf.pic), sf.pal, front.pal, front.pal)
      if sprites.FRONT_ANIMS then -- 1.9.2 keeps no front animation table for trainers
        ptr(slot(sprites.FRONT_ANIMS, 4, 0, sf.pic), sf.anims, front.anims, front.anims)
      end
    end
  end
  if at > M.LIMIT then error("the art does not fit in free ROM") end
  return blobs, ptrs, at - M.BASE, variants
end

local built -- the sheets, made once (the original sheets are never written)

--- Writes the art for this role ("host" | "guest"). Returns true, or false and the reason.
---@param env table emulator environment
---@param role "host"|"guest"
---@return boolean ok
---@return string? reason
function M.apply(env, role)
  if sprites.approved == false then return true end -- this game's small partner art is not enabled yet (data/<rom>/sprites.lua)
  if #sprites.sheets == 0 then return true end -- no small art on this game yet (data/<rom>/sprites.lua): nothing to write
  local read = env.mem.readRange
  local ok, blobs, ptrs, _, variants = pcall(function()
    built = built or M.build(read)
    return M.plan(read, built)
  end)
  if not ok then return false, tostring(blobs) end
  for _, p in ipairs(ptrs) do
    local cur = env.mem.read32(p.addr)
    local skin = cur >= M.LIMIT and cur < M.LIMIT + M.SKIN_SIZE -- lib/skin.lua's palettes: it puts them back after this
    if cur ~= p.orig and cur ~= p.host and cur ~= p.guest and not skin then
      return false, string.format("art pointer %08X is not the original", p.addr)
    end
  end
  for _, b in ipairs(blobs) do
    if not loader.region_ok(env, b.addr, b.bytes) then return false, "the art's ROM region is not free" end
  end
  for _, b in ipairs(blobs) do
    if read(b.addr, #b.bytes) ~= b.bytes and not loader.write_rom(env, b.addr, b.bytes) then
      return false, "could not write the art to the in-memory ROM"
    end
  end
  for _, p in ipairs(ptrs) do
    local v = p[role] or p.orig
    if env.mem.read32(p.addr) ~= v and not loader.write_rom(env, p.addr, string.pack("<I4", v)) then
      return false, "could not write the art to the in-memory ROM"
    end
  end
  M.applied, M.variants = true, variants
  return true
end

-- ---- the partner's avatar state -------------------------------------------------------------------
-- gPlayerAvatar.flags bits 1..4 -> the variant the partner's ghost shows. The graphics kinds are named per game (the sheet
-- names of data/<rom>/sprites.lua: Emerald keeps a Mach and an Acro bike sheet, FireRed's hacks one bike sheet), so each variant
-- lists the kinds it may use, first found first; a variant with none (no dive sheet outside Emerald) stays the normal one.
M.AVATAR_MASK = 0x1E
M.AVATAR_KINDS = {
  mach = { "machbike", "bike" }, acro = { "acrobike", "bike" }, surf = { "surfing", "surfrun", "surf" }, under = { "underwater" },
}
local AVATAR_BITS = { { 0x10, "under" }, { 0x08, "surf" }, { 0x04, "acro" }, { 0x02, "mach" } } -- the first set bit wins

--- The variant name of an avatar flags byte (nil = on foot, normal), or nil.
---@param flags integer avatar flags byte
---@return string?
function M.variant_of(flags)
  flags = flags & M.AVATAR_MASK
  for _, b in ipairs(AVATAR_BITS) do if flags & b[1] ~= 0 then return b[2] end end
  return nil
end

--- The graphics info the spare id `spare` takes in this role for `variant` (nil = normal): the small sheets' info in the host's game
--- (the partner there is Player 2), the original in the guest's. nil when the art is not in place or has no such kind.
---@param role "host"|"guest"
---@param spare integer spare graphics id
---@param variant string?
---@return table?
function M.avatar_info(role, spare, variant)
  local kinds = M.applied and M.variants and M.variants[spare]
  if not kinds then return nil end
  local want = variant and M.AVATAR_KINDS[variant] or { "normal" }
  for _, k in ipairs(want) do
    local i = kinds[k]
    if i then return role == "host" and i.small or i.orig end
  end
  return nil
end

--- In a pair battle: the partner's link entry (gLinkPlayers[partner].version) says Ruby, so both games draw the partner
--- with the spare back picture (on = true), and Emerald again afterwards (on = false). Only with the art in place.
---@param mem table memory reader
---@param entry integer address of the partner's link entry
---@param on boolean
function M.partner_version(mem, entry, on)
  if not M.applied then return end
  local from, to = M.VERSION_OWN, M.VERSION_RUBY
  if not on then from, to = to, from end
  if mem.read8(entry) == from then mem.write8(entry, to) end
end

return M
