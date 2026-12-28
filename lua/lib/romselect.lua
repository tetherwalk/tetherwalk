-- SPDX-License-Identifier: GPL-3.0-or-later

-- ROM selection: finds the record of data/roms.lua that matches the loaded ROM (CRC32 + game code + byte 0xBC) and routes
-- require("data.X") to lua/data/<dir>/X.lua when that file exists. Must run BEFORE anything requires a data module (modules are
-- cached by require); entry points call select_and_route() first.
local M = {}

local searcher

--- Finds the record that matches the loaded ROM (CRC32, game code and the revision byte at 0x080000BC).
---@param env table { checksum() -> 4 bytes big endian, game_code() -> "AGB-XXXX", mem = { read8 } }
---@param list table[]? ROM records (defaults to data.roms)
---@return table? record nil when the ROM is unknown
---@return boolean? modified true when the image is not the dump itself but a modified copy the app accepted (`COOP_ROM_BASE`)
function M.find(env, list)
  list = list or require("data.roms")
  local crc = env.checksum()
  if type(crc) ~= "string" or #crc ~= 4 then return nil end
  crc = string.unpack(">I4", crc)
  local code, rev = tostring(env.game_code()), env.mem.read8(0x080000BC)
  for _, r in ipairs(list) do
    if r.crc32 == crc and code:find(r.gameCode, 1, true) and r.revision == rev then return r end
  end
  -- A modified copy of a supported game: the app compared the image with that game (portal/project/mod_check.gd) and, only when
  -- everything co-op touches is untouched, names the record in the global COOP_ROM_BASE before the entry point loads. The game code
  -- and the revision still have to match, and the loader still checks every patched site (a text rewritten in place aside) and that its free space is free.
  local base = rawget(_G, "COOP_ROM_BASE")
  if type(base) ~= "string" then return nil end
  for _, r in ipairs(list) do
    if r.id == base and code:find(r.gameCode, 1, true) and r.revision == rev then return r, true end
  end
end

--- True when a record is playable. A record with `playable = false` is playable only for the bench: the global `COOP_BENCH_UNLOCK` holds a record id, set by a script the bench host loads before the entry point (harness/lib/emu.mjs). A player's mGBA never loads that script, so the record stays refused there; `M.supported` lists only the records playable for players.
---@param rec table? ROM record
---@return boolean
function M.playable(rec)
  if not rec then return false end
  if rec.playable ~= false then return true end
  local u = rawget(_G, "COOP_BENCH_UNLOCK")
  return type(u) == "string" and u == rec.id
end

-- A record is routed only once it has its own stub (lua/data/<dir>/stub.lua). One without is recognised but not routed: the data
-- stays Emerald's and the loader refuses it ("the loaded data is for another ROM"). A record with playable = false is not
-- routed either; the loader refuses it by name before anything is written.
local function has_stub(rec)
  -- Asked through require, not package.searchpath: in mGBA the script folder is not on package.path while the entry point loads
  -- (only require finds it), so a path search said "no stub" for every ROM with a dir and the data stayed Emerald's.
  return rec.dir ~= nil and (pcall(require, "data." .. rec.dir .. ".stub"))
end

--- A comma-separated list of the playable ROMs, "Title (game code)".
---@param list? table[] ROM records (defaults to data/roms.lua)
---@return string
function M.supported(list)
  local names = {}
  for _, r in ipairs(list or require("data.roms")) do
    if (not r.dir or has_stub(r)) and r.playable ~= false then names[#names + 1] = r.title .. " (" .. r.gameCode .. ")" end
  end
  return table.concat(names, ", ")
end

--- Removes the module searcher that routes `data.*` requires to the active ROM's data directory.
function M.unroute()
  for i, s in ipairs(package.searchers) do
    if s == searcher then table.remove(package.searchers, i) break end
  end
  searcher = nil
end

--- Routes `require("data.X")` to the record's data directory by adding a searcher ahead of the normal file one. A record without a dir, without its own stub (lua/data/<dir>/stub.lua) or not playable is not routed: the data stays the default one and the loader refuses it. Sets `M.current` to the record (lib/strings.lua reads its `lang`).
---@param rec table? ROM record
function M.route(rec)
  M.unroute()
  M.current = rec
  if not rec or not rec.dir or not has_stub(rec) or not M.playable(rec) then return end
  searcher = function(name)
    local x = name:match("^data%.([%w_]+)$")
    local path = x and package.searchpath("data." .. rec.dir .. "." .. x, package.path)
    if not path then return nil end
    local f, err = loadfile(path)
    return f or ("\n\t" .. tostring(err)), path
  end
  table.insert(package.searchers, 2, searcher)
end

--- The entry points' one call: finds the record and routes the data to it.
---@param env table see `M.find`
---@param list table[]? ROM records (defaults to data.roms)
---@return table? record nil for an unknown ROM (nothing is routed; the loader refuses it)
function M.select_and_route(env, list)
  local rec, modified = M.find(env, list)
  M.route(rec)
  M.modified = modified == true
  return rec
end

return M
