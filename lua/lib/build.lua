-- SPDX-License-Identifier: GPL-3.0-or-later

-- The build's fingerprint: what a joint checkpoint records and what "hi" carries, so a
-- later build can tell whether a checkpoint was taken by it, can be migrated, or must be refused, and two partners can tell they
-- run the same mod on the same ROM.
--   fp = { s = the stub's sha1 (16 hex), l = the Lua bundle's hash (16 hex), m = the mailbox layout's hash (8 hex),
--          v = the battery save layout (M.SAVE_LAYOUT), b = the portal's export build number (absent outside an export) }
-- Two builds are the same mod when s, l, m and v match (b is for people: two exports of one commit are the same mod).
-- A checkpoint of another build may be migrated (lib/coop.lua _cp_do_load) when only s or l differ: the mailbox and the save's own
-- vars are where this build expects them. Docs: docs/protocol.md "Builds, ROMs and checkpoints of another build".
local loader = require("lib.loader")
local mailbox = require("lib.mailbox")

local M = {}

-- The layout of the mod's data in the battery save (the vars VAR_COOP_*, the solo home's areas). Bump it when one moves; the marker
-- below tells a later build which layout a .sav was written with (no marker: layout 1).
M.SAVE_LAYOUT = 1
-- The marker in the solo home (Save:home()): +MARK_OFF u16 MARK_MAGIC, +2 u8 the layout, +3 u8 0. Bytes +0x01..+0x1F of the home
-- held deliveries in older builds (lib/solo.lua): an old save may carry anything there, so only the magic makes the byte a layout.
M.MARK_OFF, M.MARK_MAGIC = 0x10, 0x5356 -- "VS"

-- ---- SHA-1 (FIPS 180-4) over a string, 40 hex digits -------------------------------------------------------------------------------
local function rol(x, n) return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF end

--- SHA-1 of a string as 40 hex digits.
---@param msg string
---@return string
function M.sha1(msg)
  local h0, h1, h2, h3, h4 = 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0
  local len = #msg
  msg = msg .. "\128" .. string.rep("\0", (55 - len) % 64) .. string.pack(">I8", len * 8)
  local w = {}
  for chunk = 1, #msg, 64 do
    for i = 0, 15 do w[i] = string.unpack(">I4", msg, chunk + i * 4) end
    for i = 16, 79 do w[i] = rol(w[i - 3] ~ w[i - 8] ~ w[i - 14] ~ w[i - 16], 1) end
    local a, b, c, d, e = h0, h1, h2, h3, h4
    for i = 0, 79 do
      local f, k
      if i < 20 then f, k = (b & c) | ((~b) & d), 0x5A827999
      elseif i < 40 then f, k = b ~ c ~ d, 0x6ED9EBA1
      elseif i < 60 then f, k = (b & c) | (b & d) | (c & d), 0x8F1BBCDC
      else f, k = b ~ c ~ d, 0xCA62C1D6 end
      local t = (rol(a, 5) + (f & 0xFFFFFFFF) + e + k + w[i]) & 0xFFFFFFFF
      a, b, c, d, e = t, a, rol(b, 30), c, d
    end
    h0, h1, h2 = (h0 + a) & 0xFFFFFFFF, (h1 + b) & 0xFFFFFFFF, (h2 + c) & 0xFFFFFFFF
    h3, h4 = (h3 + d) & 0xFFFFFFFF, (h4 + e) & 0xFFFFFFFF
  end
  return string.format("%08x%08x%08x%08x%08x", h0, h1, h2, h3, h4)
end

-- FNV-1a over 8-byte words (64 bit, wrapping): the Lua bundle is a megabyte, a byte loop or SHA-1 in Lua would cost a visible hitch
local function fnv(h, s)
  local n = #s
  s = s .. string.rep("\0", (8 - n % 8) % 8)
  local unpack, whole = string.unpack, #s - #s % 64
  for i = 1, whole, 64 do -- eight words a call: the calls, not the arithmetic, are the cost
    local a, b, c, d, e, f, g, k = unpack("<i8i8i8i8i8i8i8i8", s, i)
    h = (((h ~ a) * 0x100000001B3) ~ b) * 0x100000001B3
    h = (((h ~ c) * 0x100000001B3) ~ d) * 0x100000001B3
    h = (((h ~ e) * 0x100000001B3) ~ f) * 0x100000001B3
    h = (((h ~ g) * 0x100000001B3) ~ k) * 0x100000001B3
  end
  for i = whole + 1, #s, 8 do h = (h ~ unpack("<i8", s, i)) * 0x100000001B3 end
  return (h ~ n) * 0x100000001B3
end

-- ---- the Lua bundle ----------------------------------------------------------------------------------------------------------------
-- The folder lua/ (this file is lua/lib/build.lua): mGBA puts the script's folder on package.path only inside require, so the
-- bundle is found from this file's own path. Nil when the chunk has no file (a test that loads it from a string).
local function root_of(src)
  if type(src) ~= "string" or src:sub(1, 1) ~= "@" then return nil end
  local dir = src:sub(2):gsub("\\", "/"):match("^(.*/)lib/[^/]+%.lua$")
  return dir or (src:match("^@lib/") and "")
end
M.ROOT = root_of(debug and debug.getinfo and debug.getinfo(1, "S").source)

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

--- The files the entry point reaches through require("..."), read once: lib.x is lib/x.lua; data.x is this ROM's data/<dir>/x.lua
--- when lib/romselect.lua routed one, else data/x.lua. A require built at run time ("data.text." .. lang) is not followed: the
--- texts never decide whether a checkpoint loads. Returns the hash and the number of files.
---@param root? string the lua folder, M.ROOT by default
---@param dir? string the ROM's data folder name
---@return string hash (16 hex digits)
---@return integer files
function M.bundle_hash(root, dir)
  root = root or M.ROOT
  if not root then return "0000000000000000", 0 end
  local h, seen, queue, n = 0xCBF29CE484222325, {}, { "coop_main" }, 0
  local function text_of(mod)
    local x = mod:match("^data%.([%w_]+)$")
    local own = x and dir and read(root .. "data/" .. dir .. "/" .. x .. ".lua")
    return own or read(root .. mod:gsub("%.", "/") .. ".lua")
  end
  while #queue > 0 do
    local mod = table.remove(queue, 1)
    if not seen[mod] then
      seen[mod] = true
      local text = text_of(mod)
      if text then
        n = n + 1
        h = fnv(fnv(h, mod), text)
        local found = {}
        local at = text:find("require", 1, true) -- a plain search first: the pattern over a megabyte costs as much as the hash
        while at do
          found[#found + 1] = text:match("^require%s*%(?%s*[\"']([%w_%.]+)[\"']", at)
          at = text:find("require", at + 7, true)
        end
        table.sort(found)
        for _, m in ipairs(found) do if not seen[m] then queue[#queue + 1] = m end end
      end
    end
  end
  return string.format("%016x", h), n
end

--- The mailbox layout: its size, its magic and every field's offset (patches/mailbox.h through lib/mailbox.lua); with_addr adds where
--- it is (per ROM, tools/games/<id>.mjs)
---@param with_addr? boolean include the mailbox address
---@return string 8 hex digits
function M.mailbox_hash(with_addr)
  local names = {}
  for k in pairs(mailbox.OFF) do if not mailbox.COMPAT[k] then names[#names + 1] = k end end
  table.sort(names)
  local parts = { string.format("%x|%x", mailbox.SIZE, mailbox.MAGIC) }
  if with_addr then parts[1] = parts[1] .. string.format("|%x", mailbox.ADDR or 0) end
  for _, k in ipairs(names) do parts[#parts + 1] = k .. "=" .. mailbox.OFF[k] end
  return M.sha1(table.concat(parts, ";")):sub(1, 8)
end

-- What the portal tells (coop.build_info): { build = the export's number, rom = the ROM's sha1 } (either may be absent)
M.info = {}
--- Stores the build number and the ROM sha1 the portal reports.
---@param t table|nil `{ build, rom }`
function M.set_info(t)
  t = type(t) == "table" and t or {}
  local b = math.tointeger(t.build)
  local r = type(t.rom) == "string" and t.rom:lower():match("^%x+$") and #t.rom == 40 and t.rom:lower() or nil
  M.info = { build = b and b > 0 and b or nil, rom = r }
  M.cached = nil
end

--- This build's fingerprint (computed once; the bundle is read on the first call)
---@return table `{ s, l, m, v, b }`
function M.fp()
  if not M.cached then
    local rs = package.loaded["lib.romselect"]
    local dir = rs and rs.current and rs.current.dir or nil
    M.cached = { s = M.sha1(loader.stub_image()):sub(1, 16), l = (M.bundle_hash(M.ROOT, dir)), m = M.mailbox_hash(true),
      v = M.SAVE_LAYOUT, b = M.info.build }
  end
  return M.cached
end

--- A fingerprint from the network or an index: the fields above with their types, nil when it is not one
---@param fp any
---@return table|nil
function M.clean(fp)
  if type(fp) ~= "table" then return nil end
  local function hx(v, n) return type(v) == "string" and #v <= n and v:match("^%x+$") and v or nil end
  local s, l, m, v = hx(fp.s, 40), hx(fp.l, 16), hx(fp.m, 40), math.tointeger(fp.v)
  if not (s and l and m and v) then return nil end
  local b = math.tointeger(fp.b)
  return { s = s, l = l, m = m, v = v, b = b and b > 0 and b or nil }
end

--- One line for "hi": the same mod or not (b left out: the build number is for people)
---@param fp? table fingerprint, this build's by default
---@return string
function M.key(fp)
  fp = fp or M.fp()
  return string.format("%s.%s.%s.%d", fp.s, fp.l, fp.m, fp.v)
end

--- True when two fingerprints are the same mod (the build number is ignored).
---@param a table|nil
---@param b table|nil
---@return boolean
function M.same(a, b)
  return a ~= nil and b ~= nil and a.s == b.s and a.l == b.l and a.m == b.m and a.v == b.v
end

-- How a checkpoint of fingerprint fp loads in this build:
--   "same"    taken by this build: loaded as it is
--   "migrate" another stub or Lua over the same mailbox and save layout: loaded, moved to this stub, and checked before it is kept
--             (lib/coop.lua _cp_do_load). No fingerprint (a checkpoint of an older build) counts as this while the mailbox's
--             layout and the save layout are still the ones of those builds (M.LEGACY_LAYOUT, M.SAVE_LAYOUT 1)
--   "refuse"  the mailbox or the save layout moved: the old game's own data would be read at the wrong places
M.LEGACY_LAYOUT = "df4c57e0" -- M.mailbox_hash() of the older builds (STUB_VERSION 26, SIZE 0x788); lua/test/build_test.lua
--- Decides how a checkpoint of the given fingerprint loads in this build.
---@param fp table|nil fingerprint, nil for a checkpoint of an older build
---@return string "same", "migrate" or "refuse"
function M.classify(fp)
  local me = M.fp()
  if fp == nil then
    return (M.SAVE_LAYOUT == 1 and M.mailbox_hash() == M.LEGACY_LAYOUT) and "migrate" or "refuse"
  end
  if fp.m ~= me.m or fp.v ~= me.v then return "refuse" end
  if fp.s == me.s and fp.l == me.l then return "same" end
  return "migrate"
end

--- The battery save's layout marker: written once a game is in (it goes into the .sav on the game's next save). Returns the layout
--- the save said before (0 = no marker: written by an older build, whose layout is 1).
---@param save table save-data reader
---@return integer|nil previous layout, nil when no game is loaded
function M.mark_save(save)
  local home = save:home()
  if not home then return nil end
  local m = save.mem
  local had = m.read16(home + M.MARK_OFF) == M.MARK_MAGIC and m.read8(home + M.MARK_OFF + 2) or 0
  if had ~= M.SAVE_LAYOUT then
    m.write16(home + M.MARK_OFF, M.MARK_MAGIC)
    m.write8(home + M.MARK_OFF + 2, M.SAVE_LAYOUT)
    m.write8(home + M.MARK_OFF + 3, 0)
  end
  return had
end

return M
