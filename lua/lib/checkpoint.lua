-- SPDX-License-Identifier: GPL-3.0-or-later

-- Joint checkpoints: emulator save states both games take at the same moment with the same id,
-- kept on each device under one folder per ROM. This file is the storage only: the index (index.json) and the names of the state
-- files. The protocol that decides when both take or load one lives in lib/coop.lua (Coop:_cp_*).
--
-- index.json = { v = 1, pairs = { [pair] = { seq, auto = { newest first, at most AUTO_KEEP }, slots = { ["1"] = e, ... } } },
--   solo = { e }, alone = os.time() of the last native save made with no partner (newer than every checkpoint until a pair makes one) }   with e = { id, t (os.time()), zone, n (the joint save the game had), pre (true: "Autosave of <date>", the
--   game as it was before a load), from (a load: the KEY of the label it came from: "slot:3", "auto:<t>", "own", "some"; an old index holds the English words, read back by lib/coop.lua M.label_text), fp (the build that took it: lib/build.lua; absent in a
--   checkpoint of an older build), x (true: refused by this build, never offered or loaded again) }
-- A state file is <root><id>.ss. Several entries may name the same id (a loaded slot goes on as the newest autosave).
local json = require("lib.json")
local build = require("lib.build")

local M = {}
M.AUTO_KEEP = 3
M.SLOTS = 3
M.MAX_PAIRS = 8 -- pairs announced to a partner (the most recent ones)

--- a checkpoint id: <pair>-<seq> or solo-<seq>. Ids come from the partner and become file names: nothing else gets through.
---@param id any
---@return boolean
function M.valid_id(id)
  return type(id) == "string" and #id <= 24 and (id:match("^%x%x%x%x%x%x%x%x%-%d+$") or id:match("^solo%-%d+$")) ~= nil
end
--- True for a pair id: eight hex digits.
---@param p any
---@return boolean
function M.valid_pair(p) return type(p) == "string" and p:match("^%x%x%x%x%x%x%x%x$") ~= nil end
--- Returns the pair part of a checkpoint id, or nil.
---@param id any
---@return string|nil
function M.pair_of(id) return M.valid_id(id) and id:match("^(%x+)%-") or nil end

--- fs: { read(path) -> string|nil, write(path, data) -> bool, remove(path), rename(from, to) -> bool, exists(path) -> bool }
---@return table
function M.real_fs()
  local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
  end
  return {
    read = read,
    write = function(path, data)
      local f = io.open(path, "wb")
      if not f then return false end
      local ok = f:write(data) ~= nil
      -- The data leaves the library's buffer before the close, then the portal's fsync; the caller renames only after a true here
      ok = (f:flush() ~= nil) and ok
      ok = f:close() and ok
      -- the portal's native fsync (portal/src/sync_file.c), when this core has it: false = the data may not be on the disk
      if ok and type(coop_sync_file) == "function" then ok = coop_sync_file(path) == true end
      return ok
    end,
    remove = function(path) os.remove(path) end,
    -- os.rename does not replace a file on Windows: the old one goes first (a reader falls back to the .tmp in between)
    rename = function(from, to) os.remove(to); return os.rename(from, to) ~= nil end,
    exists = function(path) local f = io.open(path, "rb"); if f then f:close() end; return f ~= nil end,
  }
end

local Store = {}
Store.__index = Store

--- root: the folder, ending in "/" (the portal makes it: Lua cannot make folders without starting a process)
---@param root string
---@param fs? table file-system functions, the real one by default
---@return table store
function M.open(root, fs)
  local self = setmetatable({ root = root, fs = fs or M.real_fs() }, Store)
  self:reload()
  return self
end

local function entry(e)
  if type(e) ~= "table" or not M.valid_id(e.id) then return nil end
  return { id = e.id, t = math.tointeger(e.t) or 0, zone = type(e.zone) == "string" and e.zone or "",
    n = math.tointeger(e.n) or 0, pre = e.pre == true or nil, from = type(e.from) == "string" and e.from or nil,
    fp = build.clean(e.fp), x = e.x == true or nil }
end

-- The pair's counters (the in-game Menu's statistics page): steps and seconds together, pair
-- battles won, Pokémon caught and fainted by this player and by the partner. Whole numbers, never negative.
M.STATS = { "steps", "secs", "won", "caught", "faints", "pcaught", "pfaints" }
--- Returns a fresh table of the pair counters, all zero.
---@return table<string, integer>
function M.new_stats()
  local s = {}
  for _, k in ipairs(M.STATS) do s[k] = 0 end
  return s
end
local function clean_stats(t)
  local s = M.new_stats()
  for _, k in ipairs(M.STATS) do
    local v = type(t) == "table" and math.tointeger(t[k])
    if v and v > 0 then s[k] = v end
  end
  return s
end

local function clean(idx)
  idx = type(idx) == "table" and idx or {}
  local out = { v = 1, pairs = {}, solo = {} }
  for p, d in pairs(type(idx.pairs) == "table" and idx.pairs or {}) do
    if M.valid_pair(p) and type(d) == "table" then
      local pd = { seq = math.tointeger(d.seq) or 0, auto = {}, slots = {}, stats = d.stats ~= nil and clean_stats(d.stats) or nil }
      for _, e in ipairs(type(d.auto) == "table" and d.auto or {}) do
        local c = entry(e)
        if c and #pd.auto < M.AUTO_KEEP then pd.auto[#pd.auto + 1] = c end
      end
      for k = 1, M.SLOTS do
        pd.slots[tostring(k)] = entry(type(d.slots) == "table" and d.slots[tostring(k)])
      end
      out.pairs[p] = pd
    end
  end
  local s = type(idx.solo) == "table" and entry(idx.solo[1])
  if s then out.solo[1] = s end
  local a = math.tointeger(idx.alone)
  if a and a > 0 then out.alone = a end
  return out
end

--- Reads the index from disk, falling back to its .tmp file.
function Store:reload()
  local fs, path = self.fs, self.root .. "index.json"
  local text = fs.read(path) or fs.read(path .. ".tmp") -- a crash between the two steps of a write leaves the .tmp
  local ok, idx = pcall(json.decode, text or "{}")
  self.idx = clean(ok and idx or nil)
end

--- Path of a checkpoint's state file.
---@param id string
---@return string
function Store:path(id) return self.root .. id .. ".ss" end
--- Path of a checkpoint's temporary state file.
---@param id string
---@return string
function Store:tmp(id) return self.root .. id .. ".ss.tmp" end

--- The index, written next to its place and renamed over the old one
---@return boolean
function Store:flush()
  local path = self.root .. "index.json"
  if not self.fs.write(path .. ".tmp", json.encode(self.idx)) then return false end
  return self.fs.rename(path .. ".tmp", path)
end

--- A state written to its .tmp becomes the checkpoint's file
---@param id string
---@return boolean
function Store:promote(id) return self.fs.rename(self:tmp(id), self:path(id)) end
--- True when the checkpoint's state file exists.
---@param id string
---@return boolean
function Store:has(id) return self.fs.exists(self:path(id)) end

--- Returns the index record of a pair, made on first use.
---@param p string pair id
---@return table
function Store:pair(p)
  local d = self.idx.pairs[p]
  if not d then
    d = { seq = 0, auto = {}, slots = {} }
    self.idx.pairs[p] = d
  end
  return d
end

--- The pair's counters (made on first use; the caller flushes when they changed)
---@param p string pair id
---@return table<string, integer>
function Store:stats(p)
  local d = self:pair(p)
  d.stats = d.stats or M.new_stats()
  return d.stats
end

--- A new id of pair p: after any this device or the partner used (seen: the highest number the partner announced)
---@param p string pair id
---@param seen? integer
---@return string
function Store:next_id(p, seen)
  local d = self:pair(p)
  d.seq = math.max(d.seq, seen or 0) + 1
  return string.format("%s-%d", p, d.seq)
end

--- A new solo checkpoint id.
---@return string
function Store:next_solo()
  local e = self.idx.solo[1]
  return "solo-" .. ((e and tonumber(e.id:match("%d+$")) or 0) + 1)
end

--- Every id the index names (auto, slots, solo)
---@return table<string, boolean>
function Store:referenced()
  local used = {}
  for _, d in pairs(self.idx.pairs) do
    for _, e in ipairs(d.auto) do used[e.id] = true end
    for _, e in pairs(d.slots) do used[e.id] = true end
  end
  for _, e in ipairs(self.idx.solo) do used[e.id] = true end
  return used
end

--- Removes the state files of the ids that dropped out of the index (gone: the ids that may have)
---@param gone string[]
function Store:gc(gone)
  local used = self:referenced()
  for _, id in ipairs(gone) do
    if not used[id] then
      self.fs.remove(self:path(id))
      self.fs.remove(self:tmp(id))
    end
  end
end

-- An entry's number keeps the pair's counter ahead of it (ids the partner made count too)
local function bump(d, e) d.seq = math.max(d.seq, tonumber(e.id:match("%d+$")) or 0) end

--- A new autosave of pair p: first in the history (an older entry of the same id leaves it), the oldest beyond AUTO_KEEP goes
---@param p string pair id
---@param e table an entry `{ id, t, zone, n, pre, from, fp }`
---@return boolean true when the index was written
function Store:add_auto(p, e)
  local d, gone = self:pair(p), {}
  e = entry(e)
  for i = #d.auto, 1, -1 do if d.auto[i].id == e.id then table.remove(d.auto, i) end end
  table.insert(d.auto, 1, e)
  bump(d, e)
  while #d.auto > M.AUTO_KEEP do gone[#gone + 1] = table.remove(d.auto).id end
  local ok = self:flush()
  self:gc(gone)
  return ok
end

--- Stores an entry in a manual slot of the pair.
---@param p string pair id
---@param k integer slot number (1 to SLOTS)
---@param e table an entry `{ id, t, zone, n, pre, from, fp }`
---@return boolean true when the index was written
function Store:set_slot(p, k, e)
  local d = self:pair(p)
  local old = d.slots[tostring(k)]
  e = entry(e)
  d.slots[tostring(k)] = e
  bump(d, e)
  local ok = self:flush()
  if old then self:gc({ old.id }) end
  return ok
end

--- Stores the solo autosave entry.
---@param e table an entry `{ id, t, zone, n, pre, from, fp }`
---@return boolean true when the index was written
function Store:set_solo(e)
  local old = self.idx.solo[1]
  self.idx.solo = { entry(e) }
  local ok = self:flush()
  if old then self:gc({ old.id }) end
  return ok
end

--- The entry that names id in pair p (the history first, then the slots: k), or nil
---@param p string pair id
---@param id string
---@return table|nil entry
---@return integer? slot number when the entry is a slot
function Store:find(p, id)
  local d = self.idx.pairs[p]
  if not d then return nil end
  for _, e in ipairs(d.auto) do if e.id == id then return e end end
  for k = 1, M.SLOTS do local e = d.slots[tostring(k)]; if e and e.id == id then return e, k end end
  return nil
end

--- The ids of pair p whose state file is here: the history (newest first), then the slots. A refused one (x) is left out: it is
--- never announced, shared or offered again (the auto-load loop).
---@param p string pair id
---@return string[]
function Store:ids(p)
  local d, out, seen = self.idx.pairs[p], {}, {}
  if not d then return out end
  local function add(e)
    if e and not seen[e.id] and not e.x and self:has(e.id) then seen[e.id] = true; out[#out + 1] = e.id end
  end
  for _, e in ipairs(d.auto) do add(e) end
  for k = 1, M.SLOTS do add(d.slots[tostring(k)]) end
  return out
end

--- Checkpoint id refused by this build: every entry naming it is marked, and kept (the file stays, a later build may load
--- it). p nil: the solo autosave. older(e): an entry of pair p before id (a lower number) is marked too when it says so (lib/coop.lua:
--- the older checkpoints of another build; the pair goes on from the battery save, never further back). Returns whether one was.
---@param p string|nil pair id
---@param id string
---@param older? boolean
---@return boolean
function Store:refuse(p, id, older)
  local d, hit = p and self.idx.pairs[p], false
  local seq = tonumber(id:match("%d+$")) or 0
  local function mark(e)
    if not e or e.x then return end
    if e.id == id or (older and e.id ~= id and M.pair_of(e.id) == p and (tonumber(e.id:match("%d+$")) or 0) < seq and older(e)) then
      e.x, hit = true, true
    end
  end
  if d then
    for _, e in ipairs(d.auto) do mark(e) end
    for k = 1, M.SLOTS do mark(d.slots[tostring(k)]) end
  end
  mark(self.idx.solo[1])
  if hit then self:flush() end
  return hit
end

--- The time of pair p's newest entry (0 = none)
---@param p string pair id
---@return integer
function Store:newest_t(p)
  local d, t = self.idx.pairs[p], 0
  if not d then return 0 end
  for _, e in ipairs(d.auto) do t = math.max(t, e.t) end
  for _, e in pairs(d.slots) do t = math.max(t, e.t) end
  return t
end

--- What a partner is told: { [pair] = { ids } } for the most recent MAX_PAIRS pairs that have files here
---@return table<string, string[]>
function Store:announce()
  local list = {}
  for p in pairs(self.idx.pairs) do list[#list + 1] = p end
  table.sort(list, function(a, b)
    local ta, tb = self:newest_t(a), self:newest_t(b)
    if ta ~= tb then return ta > tb end
    return a < b
  end)
  local out, n = {}, 0
  for _, p in ipairs(list) do
    local ids = self:ids(p)
    if #ids > 0 and n < M.MAX_PAIRS then out[p], n = ids, n + 1 end
  end
  return out
end

--- The pair both devices know with the newest entry here, and the first id of this device's list (history first: a loaded slot
--- goes on as the newest autosave although its id is older) that the partner has too. theirs: a partner's announce(). nil when
--- they share none.
---@param theirs table the partner's announce()
---@return string|nil pair id
---@return string|nil checkpoint id
function Store:common(theirs)
  local best, best_t, best_id
  for p, ids in pairs(type(theirs) == "table" and theirs or {}) do
    if M.valid_pair(p) and type(ids) == "table" then
      local set = {}
      for _, id in ipairs(ids) do set[id] = true end
      for _, id in ipairs(self:ids(p)) do
        if set[id] then
          local t = self:newest_t(p)
          if not best or t > best_t or (t == best_t and p < best) then best, best_t, best_id = p, t, id end
          break
        end
      end
    end
  end
  return best, best_id
end

--- The ids of pair p both have (theirs: the partner's announce())
---@param p string pair id
---@param theirs table the partner's announce()
---@return table<string, boolean>
function Store:shared(p, theirs)
  local set, out = {}, {}
  local list = type(theirs) == "table" and type(theirs[p]) == "table" and theirs[p] or {}
  for _, id in ipairs(list) do set[id] = true end
  for _, id in ipairs(self:ids(p)) do if set[id] then out[id] = true end end
  return out
end

--- The pair with the newest entry here (nil = none)
---@return string|nil
function Store:recent()
  local best, bt
  for p in pairs(self.idx.pairs) do
    local t = self:newest_t(p)
    if t > 0 and (not best or t > bt or (t == bt and p < best)) then best, bt = p, t end
  end
  return best
end

--- Whether this device played alone after its newest checkpoint with pair p (nil: with any pair): its solo autosave is newer
---@param p? string pair id
---@return boolean
function Store:alone_since(p)
  local s = self.idx.solo[1]
  p = p or self:recent()
  local newest = p and self:newest_t(p) or 0
  return (s ~= nil and s.t > newest) or (self.idx.alone ~= nil and self.idx.alone >= newest)
end

--- The game's own save was made alone (START > SAVE with no partner): that game is newer than every checkpoint made so far.
---@param t? integer time of the save (default: now)
---@return boolean true when the index was written
function Store:mark_alone(t)
  self.idx.alone = math.tointeger(t or os.time())
  return self:flush()
end

--- The portal's view of pair p: { auto = { e... }, slots = { e or false, x3 }, solo = e or false }, each e { id, t, zone, pre,
--- from, both (the partner has it too; absent when unknown) }
---@param p string|nil pair id
---@param both? table<string, boolean> ids the partner has too
---@return table
function Store:view(p, both)
  local d = p and self.idx.pairs[p]
  local function mark(e)
    if not e or e.x or not self:has(e.id) then return false end
    local c = { id = e.id, t = e.t, zone = e.zone, pre = e.pre, from = e.from }
    if both then c.both = both[e.id] == true end
    return c
  end
  local v = { auto = {}, slots = {}, solo = mark(self.idx.solo[1]) }
  for _, e in ipairs(d and d.auto or {}) do v.auto[#v.auto + 1] = mark(e) or nil end
  for k = 1, M.SLOTS do v.slots[k] = mark(d and d.slots[tostring(k)]) end
  return v
end

return M
