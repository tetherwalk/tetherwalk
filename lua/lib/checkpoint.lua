-- SPDX-License-Identifier: GPL-3.0-or-later

-- Joint checkpoints: emulator save states both games take at the same moment with the same id,
-- kept on each device under one folder per ROM. This file is the storage only: the index (index.json) and the names of the state
-- files. The protocol that decides when both take or load one lives in lib/coop.lua (Coop:_cp_*).
--
-- index.json = { v = 1, pairs = { [pair] = { seq, auto = { newest first, at most AUTO_KEEP }, slots = { ["1"] = e, ... },
--   back (the joint save of the battery save while an older checkpoint is played: Store:set_back), top (Store:top),
--   keys (the pair's secrets, newest first: Store:keys), nkeys (given and not answered yet), kt (when the last came) } },
--   solo = { e }, hand = { e }, before = { newest first, at most BEFORE_KEEP }, alone = os.time() of the last native save made with no partner (newer than every checkpoint until a pair makes one) }   with e = { id, t (os.time()), zone, n (the joint save the game had), pre (true: "Autosave of <date>", the
--   game as it was before a load), from (a load: the KEY of the label it came from: "slot:3", "auto:<t>", "own", "some"; an old index holds the English words, read back by lib/coop.lua M.label_text), past (a load: the highest number a slot had then: Store:newest_of), fp (the build that took it: lib/build.lua; absent in a
--   checkpoint of an older build), x (true: refused by this build, never offered or loaded again) }
-- solo is the rolling autosave of "Play alone", hand its "Save now" (only the next one replaces it), before this device's game as it
-- was right before a load replaced it (no partner's copy). The three share the ids solo-<n>. An index without hand or before reads as
-- empty, and a build that does not know them ignores them.
-- A guest also keeps wait = { e... }: states it took whose "kg" (the host filed it too) has not arrived, their files still .ss.tmp.
-- A write goes to index.json.tmp, the old index becomes index.json.bak and the .tmp takes its place: a cut at any step leaves a
-- whole copy, and an unreadable one is moved aside to index.json.bad, never written over.
-- A state file is <root><id>.ss. Several entries may name the same id (a loaded slot goes on as the newest autosave).
local json = require("lib.json")
local build = require("lib.build")

local M = {}
M.AUTO_KEEP = 3
M.SLOTS = 3
M.BEFORE_KEEP = 3 -- copies of this device's game from before a load
M.MAX_PAIRS = 8 -- pairs announced to a partner (the most recent ones)
M.MAX_WAIT = 4  -- states a guest keeps while the host's word on them is missing
M.KEYS = 3      -- secrets a pair keeps: a partner away while a new one was given still shows the one before
M.BARE_KEYS = 8 -- pairs with a secret and no save that are kept (the newest ones)
M.PROBE = 20000 -- the highest checkpoint number looked for when the index is rebuilt from the files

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
--- True for a pair's secret: 32 bytes as lowercase hex.
---@param k any
---@return boolean
function M.valid_key(k) return type(k) == "string" and #k == 64 and k:match("^[0-9a-f]+$") ~= nil end
-- The valid secrets of a list, KEYS at most (nil: none), with `first` in front
local function key_list(list, first)
  local out = { first }
  for _, k in ipairs(type(list) == "table" and list or {}) do
    if M.valid_key(k) and k ~= first and #out < M.KEYS then out[#out + 1] = k end
  end
  return out[1] and out or nil
end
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
---@param pair? string the pair id the portal knows: looked for when a lost index is rebuilt
---@return table store
function M.open(root, fs, pair)
  local self = setmetatable({ root = root, fs = fs or M.real_fs(), pair_hint = M.valid_pair(pair) and pair or nil }, Store)
  self:reload()
  return self
end

local function entry(e)
  if type(e) ~= "table" or not M.valid_id(e.id) then return nil end
  return { id = e.id, t = math.tointeger(e.t) or 0, zone = type(e.zone) == "string" and e.zone or "",
    n = math.tointeger(e.n) or 0, pre = e.pre == true or nil, from = type(e.from) == "string" and e.from or nil, past = math.tointeger(e.past),
    fp = build.clean(e.fp), x = e.x == true or nil,
    away = e.away == true or nil, apart = (e.away or e.apart) == true or nil }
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
  local out = { v = 1, pairs = {}, solo = {}, hand = {}, before = {} }
  for p, d in pairs(type(idx.pairs) == "table" and idx.pairs or {}) do
    if M.valid_pair(p) and type(d) == "table" then
      local pd = { seq = math.tointeger(d.seq) or 0, auto = {}, slots = {}, stats = d.stats ~= nil and clean_stats(d.stats) or nil,
        back = math.tointeger(d.back), top = math.tointeger(d.top), kt = math.tointeger(d.kt),
        keys = key_list(d.keys), nkeys = key_list(d.nkeys) }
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
  local h = type(idx.hand) == "table" and entry(idx.hand[1])
  if h then out.hand[1] = h end
  for _, e in ipairs(type(idx.before) == "table" and idx.before or {}) do
    local c = entry(e)
    -- the rolling copy (`away`) has a place of its own, the first
    if c and c.away and not (out.before[1] and out.before[1].away) then table.insert(out.before, 1, c)
    elseif c and #out.before - (out.before[1] and out.before[1].away and 1 or 0) < M.BEFORE_KEEP then
      c.away = nil
      out.before[#out.before + 1] = c
    end
  end
  local a = math.tointeger(idx.alone)
  if a and a > 0 then out.alone = a end
  for _, w in ipairs(type(idx.wait) == "table" and idx.wait or {}) do
    local c = entry(w)
    if c then
      local k = math.tointeger(w.slot)
      c.slot = k and k >= 1 and k <= M.SLOTS and k or nil
      c.keep = M.valid_id(w.keep) and w.keep or nil
      out.wait = out.wait or {}
      if #out.wait < M.MAX_WAIT then out.wait[#out.wait + 1] = c end
    end
  end
  return out
end

local function parse(text)
  if not text then return nil end
  local ok, idx = pcall(json.decode, text)
  if ok and type(idx) == "table" then return idx end -- a cut file does not decode
end

--- Reads the index from disk. A missing or unreadable one is taken from the .tmp (newer: a cut before the last rename) or the
--- .bak (the write before), which is put back in its place; with neither it is rebuilt from the state files. An unreadable index
--- is moved aside first. self.damaged says it happened; self.locked (it could not be moved) stops every write.
function Store:reload()
  local fs, path = self.fs, self.root .. "index.json"
  self.damaged, self.locked = nil, nil
  local text = fs.read(path)
  local idx = parse(text)
  if idx then self.idx = clean(idx); return end
  local texts = { text or "" }
  if fs.exists(path) then
    self.damaged = true
    local n, aside = 1, path .. ".bad"
    while fs.exists(aside) do n = n + 1; aside = path .. ".bad" .. n end
    self.locked = not fs.rename(path, aside) or nil
  end
  for _, ext in ipairs({ ".tmp", ".bak" }) do
    local t = fs.read(path .. ext)
    idx = parse(t)
    if idx then
      -- back to its place by a rename, which needs no room: the next write never goes over the only copy
      if not self.locked then self.locked = not fs.rename(path .. ext, path) or nil end
      self.idx = clean(idx)
      return
    end
    texts[#texts + 1] = t or ""
  end
  if fs.exists(path .. ".bak") then self.damaged = true end
  self.idx = clean(nil)
  if self.damaged then self:rebuild(table.concat(texts, " ")) end
end

--- The index made again from the state files: the pairs named in what is left of the old text, and the portal's. The newest
--- numbers become the history, the next ones fill the slots. Their build is unknown: each loads only if it gives a sound game.
---@param text string what could be read of the damaged copies
function Store:rebuild(text)
  local me = build.fp()
  local fp = { s = "0", l = "0", m = me.m, v = me.v }
  local pairs_, now = {}, os.time()
  if self.pair_hint then pairs_[self.pair_hint] = true end
  for p in text:gmatch('%f[%x](%x%x%x%x%x%x%x%x)%f[^%x]') do pairs_[p] = true end
  for p in pairs(pairs_) do
    local d, k = { seq = 0, auto = {}, slots = {} }, 0
    for n = M.PROBE, 1, -1 do
      local id = p .. "-" .. n
      if self:has(id) then
        d.seq = math.max(d.seq, n)
        local e = { id = id, t = now - k, zone = "", n = 0, fp = fp }
        k = k + 1
        if k <= M.AUTO_KEEP then d.auto[k] = e
        elseif k <= M.AUTO_KEEP + M.SLOTS then d.slots[tostring(k - M.AUTO_KEEP)] = e end
      end
    end
    if k > 0 then self.idx.pairs[p] = d end
  end
  -- the one-sided files do not say their kind: the highest is taken for the autosave, the next ones stay listed as copies
  for n = M.PROBE, 1, -1 do
    if self:has("solo-" .. n) then
      local e = { id = "solo-" .. n, t = now, zone = "", n = 0, fp = fp }
      if not self.idx.solo[1] then self.idx.solo[1] = e
      else self.idx.before[#self.idx.before + 1] = e end
      if #self.idx.before == M.BEFORE_KEEP then break end
    end
  end
  self:flush()
end

--- Path of a checkpoint's state file.
---@param id string
---@return string
function Store:path(id) return self.root .. id .. ".ss" end
--- Path of a checkpoint's temporary state file.
---@param id string
---@return string
function Store:tmp(id) return self.root .. id .. ".ss.tmp" end

--- The index, written next to its place and renamed over the old one, which stays as the .bak
---@return boolean
function Store:flush()
  local fs, path = self.fs, self.root .. "index.json"
  if self.locked then return false end
  local tmp = path .. ".tmp"
  if not fs.write(tmp, json.encode(self.idx)) then fs.remove(tmp); return false end
  if fs.exists(path) and not fs.rename(path, path .. ".bak") then fs.remove(tmp); return false end
  if fs.rename(tmp, path) then return true end
  if fs.rename(path .. ".bak", path) then fs.remove(tmp) end
  return false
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

-- every one-sided entry: the autosave, the hand save, the copies from before a load
local function one_sided(idx)
  local out = {}
  for _, list in ipairs({ idx.solo, idx.hand, idx.before }) do
    for _, e in ipairs(list) do out[#out + 1] = e end
  end
  return out
end

--- A new solo checkpoint id: a number no entry uses.
---@return string
function Store:next_solo()
  local top = 0
  for _, e in ipairs(one_sided(self.idx)) do top = math.max(top, tonumber(e.id:match("^solo%-(%d+)$")) or 0) end
  return "solo-" .. (top + 1)
end

--- The one-sided entry that names id, and its kind ("solo", "hand" or "before"), or nil
---@param id string
---@return table|nil entry
---@return string? kind
function Store:find_solo(id)
  for _, kind in ipairs({ "solo", "hand", "before" }) do
    for _, e in ipairs(self.idx[kind]) do if e.id == id then return e, kind end end
  end
  return nil
end

--- Every id the index names (auto, slots, solo, hand, before)
---@return table<string, boolean>
function Store:referenced()
  local used = {}
  for _, d in pairs(self.idx.pairs) do
    for _, e in ipairs(d.auto) do used[e.id] = true end
    for _, e in pairs(d.slots) do used[e.id] = true end
  end
  for _, e in ipairs(one_sided(self.idx)) do used[e.id] = true end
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

local function number(id) return tonumber(id:match("%d+$")) or 0 end
-- An entry's number keeps the pair's counter ahead of it (ids the partner made count too)
local function bump(d, e) d.seq = math.max(d.seq, number(e.id)) end

--- A new autosave of pair p: first in the history (an older entry of the same id leaves it), the oldest beyond AUTO_KEEP goes
--- (never `keep`, the checkpoint a load is about to read: the "before a load" autosave would otherwise delete the save picked)
---@param p string pair id
---@param e table an entry `{ id, t, zone, n, pre, from, fp }`
---@param keep? string
---@return boolean true when the index was written
function Store:add_auto(p, e, keep)
  local d, gone = self:pair(p), {}
  e = entry(e)
  if e.from then
    e.past = 0
    for _, s in pairs(d.slots) do e.past = math.max(e.past, number(s.id)) end
  end
  for i = #d.auto, 1, -1 do if d.auto[i].id == e.id then table.remove(d.auto, i) end end
  table.insert(d.auto, 1, e)
  bump(d, e)
  while #d.auto > M.AUTO_KEEP do
    local i = #d.auto
    if d.auto[i].id == keep then i = i - 1 end
    gone[#gone + 1] = table.remove(d.auto, i).id
  end
  local ok = self:flush()
  if ok then self:gc(gone) end -- the index on the disk still names them otherwise
  return ok
end

--- An older checkpoint was loaded and the battery save still holds joint save `n`, the game that was left: with the same number after a
--- restart it is not newer than what was loaded. nil: a joint save was made since, the battery save is the game played again.
---@param p string pair id
---@param n? integer
function Store:set_back(p, n)
  local d = self:pair(p)
  if n and d.back and d.back > n then n = d.back end
  if d.back ~= n then d.back = n; self:flush() end
end

--- The highest joint save number this device knows of with the pair: a joint save it made (also one the partner never got to make),
--- or a checkpoint still filed. The next joint save goes past it: two different saves never share a number (Coop:_next_n).
---@param p string pair id
---@return integer 0 with none
function Store:top(p)
  local d = self.idx.pairs[p]
  if not d then return 0 end
  local n = d.top or 0
  for _, e in ipairs(d.auto) do n = math.max(n, e.n or 0) end
  for _, e in pairs(d.slots) do n = math.max(n, e.n or 0) end
  return n
end

--- This device is about to write joint save `n` of the pair (before the game writes it: a cut right after must not lose the number)
---@param p string pair id
---@param n integer
function Store:set_top(p, n)
  local d = self:pair(p)
  if n > (d.top or 0) then d.top = n; self:flush() end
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
  if ok then
    if old then self:gc({ old.id }) end
  else -- not written: the slot is what the disk says it is
    d.slots[tostring(k)] = old
    self:gc({ e.id })
  end
  return ok
end

-- One entry under idx[kind], replacing what was there: the index first, then the old file goes; not written, all as it was
local function set_one(self, kind, e)
  local old = self.idx[kind][1]
  self.idx[kind] = { entry(e) }
  local ok = self:flush()
  if ok then
    if old then self:gc({ old.id }) end
  else -- not written: the entry is what the disk says it is
    self.idx[kind] = { old }
    self:gc({ e.id })
  end
  return ok
end

--- Stores the solo autosave entry.
---@param e table an entry `{ id, t, zone, n, pre, from, fp }`
---@return boolean true when the index was written
function Store:set_solo(e) return set_one(self, "solo", e) end

--- Stores the "Save now" entry of Play alone.
---@param e table an entry
---@return boolean true when the index was written
function Store:set_hand(e) return set_one(self, "hand", e) end

-- The oldest copies beyond BEFORE_KEEP leave the list, never `keep`; the rolling one is not counted
local function trim_before(list, keep, gone)
  while #list - (list[1] and list[1].away and 1 or 0) > M.BEFORE_KEEP do
    local i = #list
    if list[i].id == keep then i = i - 1 end
    gone[#gone + 1] = table.remove(list, i).id
  end
end

--- The rolling copy, if any, becomes a copy like the others: the game it was taken from is no longer the one being played.
---@return boolean was there was one
function Store:keep_away()
  local first = self.idx.before[1]
  if not (first and first.away) then return false end
  local gone = {}
  first.away = nil
  trim_before(self.idx.before, nil, gone)
  if self:flush() then self:gc(gone) end
  return true
end

--- A copy of this device's game taken before a load: first in the list, the oldest beyond BEFORE_KEEP leaves it (never `keep`, the
--- id the load is about to read). The files that left stay until done(); undo() puts the list back and removes the new file.
---@param e table an entry
---@param keep? string
---@return table|nil change `{ done = fun(), undo = fun() }`, nil when the index could not be written (nothing changed)
function Store:add_before(e, keep)
  local old, list, gone = self.idx.before, { entry(e) }, {}
  for _, x in ipairs(old) do
    if not x.away then list[#list + 1] = x
    elseif x.id == keep then -- the rolling copy is the save being loaded: it stays, as a copy like the others
      local c = entry(x)
      c.away = nil
      list[#list + 1] = c
    else gone[#gone + 1] = x.id end
  end
  trim_before(list, keep, gone)
  self.idx.before = list
  if not self:flush() then
    self.idx.before = old
    self:gc({ e.id })
    return nil
  end
  return {
    done = function() self:gc(gone) end,
    undo = function()
      self.idx.before = old
      if self:flush() then self:gc({ e.id }) end
    end,
  }
end

--- A guest's state taken and not yet confirmed by the host (e: id, t, zone, n, pre, fp, slot, keep), written at once so that a
--- restart keeps it. The oldest beyond MAX_WAIT goes, with its file.
---@param e table
function Store:add_wait(e)
  local list = self.idx.wait or {}
  self.idx.wait = list
  list[#list + 1] = e
  while #list > M.MAX_WAIT do self.fs.remove(self:tmp(table.remove(list, 1).id)) end
  self:flush()
end

--- Takes the waiting state of checkpoint id out of the list (nil: none). The caller files it or removes its file.
---@param id string
---@return table|nil
function Store:take_wait(id)
  for i, e in ipairs(self.idx.wait or {}) do
    if e.id == id then
      table.remove(self.idx.wait, i)
      if #self.idx.wait == 0 then self.idx.wait = nil end
      return e
    end
  end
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
  for _, e in ipairs(one_sided(self.idx)) do mark(e) end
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

--- Whether this device holds something of pair p that somebody else must not replace: a save, or a secret both games have.
---@param p string pair id
---@return boolean
function Store:holds(p)
  local d = self.idx.pairs[p]
  return d ~= nil and (d.keys ~= nil or #d.auto > 0 or next(d.slots) ~= nil)
end

--- The secrets of pair p, newest first, and the ones given to a partner whose answer has not come (it may have them). Never to be
--- sent, logged or put in a report: only lib/coop/pairproof.lua reads them.
---@param p string pair id
---@return string[] keys
---@return string[] waiting
function Store:keys(p)
  local d = self.idx.pairs[p]
  return d and d.keys or {}, d and d.nkeys or {}
end

--- Host: a new secret for pair p, waiting until the partner says it has it too. False when it could not be written (none is given).
---@param p string pair id
---@param k string
---@return boolean
function Store:offer_key(p, k)
  local d = self:pair(p)
  local old = d.nkeys
  d.nkeys, d.kt = key_list(old, k), os.time()
  self:_trim_bare(p)
  if self:flush() then return true end
  d.nkeys = old
  return false
end

--- Pair p's secret `k`, in both games now. False when it could not be written (it is not kept: the partner is not told it was).
---@param p string pair id
---@param k string
---@return boolean
function Store:add_key(p, k)
  local d = self:pair(p)
  local was, waiting, left = d.keys, d.nkeys, {}
  for _, o in ipairs(waiting or {}) do if o ~= k then left[#left + 1] = o end end
  d.keys, d.nkeys, d.kt = key_list(was, k), key_list(left), os.time()
  self:_trim_bare(p)
  if self:flush() then return true end
  d.keys, d.nkeys = was, waiting
  return false
end

-- Pairs with a secret and nothing else (met once, no save together): the oldest beyond BARE_KEYS go, never `keep`
function Store:_trim_bare(keep)
  local bare = {}
  for p, d in pairs(self.idx.pairs) do
    if p ~= keep and (d.keys or d.nkeys) and #d.auto == 0 and not next(d.slots) and not (d.stats or d.top or d.back) then bare[#bare + 1] = p end
  end
  table.sort(bare, function(a, b)
    local ta, tb = self.idx.pairs[a].kt or 0, self.idx.pairs[b].kt or 0
    if ta ~= tb then return ta > tb end
    return a < b
  end)
  for i = M.BARE_KEYS, #bare do self.idx.pairs[bare[i]] = nil end
end

--- What a partner is told: { [pair] = { ids } } for the most recent MAX_PAIRS pairs that have files here, then the ones this
--- device only has a secret of (no ids). `also`: pairs told in any case (the one this game is of).
---@param also? table<string, boolean>
---@return table<string, string[]>
function Store:announce(also)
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
    if (#ids > 0 or self.idx.pairs[p].keys) and n < M.MAX_PAIRS then out[p], n = ids, n + 1 end
  end
  for p in pairs(also or {}) do out[p] = out[p] or self:ids(p) end
  return out
end

--- The newest checkpoint of pair p among those in `set`: the first of the history, unless a slot was saved after it, told by its number,
--- never by the device's clock, which can be set back. A loaded one goes on as the newest autosave although its number is older: only a
--- slot past those there were at the load (`past`; an index without it has the times) comes after that.
---@param p string pair id
---@param set table<string, any> the ids that count
---@return string|nil
function Store:newest_of(p, set)
  local best, at
  for _, id in ipairs(self:ids(p)) do
    if set[id] then
      local e, k = self:find(p, id)
      local seq = number(id)
      if not best or k and (at.t and e.t > at.t or not at.t and seq > at.seq) then
        local loaded = not k and e.from
        best, at = id, { seq = loaded and e.past or seq, t = loaded and not e.past and e.t or nil }
      end
    end
  end
  return best
end

--- The pair both devices know with the newest entry here, and the newest id of this device's list (Store:newest_of) that the partner
--- has too. theirs: a partner's announce(). nil when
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
      local id = self:newest_of(p, set)
      if id then
        local t = self:newest_t(p)
        if not best or t > best_t or (t == best_t and p < best) then best, best_t, best_id = p, t, id end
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

--- Whether this device played alone after its newest checkpoint with pair p (nil: with any pair): its solo autosave or "Save now"
--- is newer (a copy taken before a load is not play alone)
---@param p? string pair id
---@return boolean
function Store:alone_since(p)
  local s, h = self.idx.solo[1], self.idx.hand[1]
  p = p or self:recent()
  local newest = p and self:newest_t(p) or 0
  return (s ~= nil and s.t > newest) or (h ~= nil and h.t > newest) or (self.idx.alone ~= nil and self.idx.alone >= newest)
end

--- The time of a checkpoint taken now: after the last save made alone, also within its same second and with a clock that went back
--- (the times are whole seconds, and alone_since reads the order of the two from them).
---@return integer
function Store:now()
  return math.max(os.time(), (self.idx.alone or 0) + 1)
end

--- The time of a checkpoint of pair p that comes after those of every other pair (one taken this very second, too).
---@param p string
---@return integer
function Store:after(p)
  local t = self:now()
  for o in pairs(self.idx.pairs) do if o ~= p then t = math.max(t, self:newest_t(o) + 1) end end
  return t
end

--- The game's own save was made alone (START > SAVE with no partner): that game is newer than every checkpoint made so far.
---@param t? integer time of the save (default: now, never before a checkpoint already made)
---@return boolean true when the index was written
function Store:mark_alone(t)
  local p = self:recent()
  self.idx.alone = math.tointeger(t) or math.max(os.time(), p and self:newest_t(p) or 0)
  return self:flush()
end

--- The portal's view of pair p: { auto = { e... }, slots = { e or false, x3 }, solo = e or false, hand = e or false,
--- before = { e... } }, each e { id, t, zone, pre, from, apart (played with the partner gone, no load took it), both (the partner
--- has it too; absent when unknown) }
---@param p string|nil pair id
---@param both? table<string, boolean> ids the partner has too
---@return table
function Store:view(p, both)
  local d = p and self.idx.pairs[p]
  local function mark(e)
    if not e or e.x or not self:has(e.id) then return false end
    local c = { id = e.id, t = e.t, zone = e.zone, pre = e.pre, from = e.from, apart = e.apart }
    if both then c.both = both[e.id] == true end
    return c
  end
  local v = { auto = {}, slots = {}, solo = mark(self.idx.solo[1]), hand = mark(self.idx.hand[1]), before = {} }
  for _, e in ipairs(self.idx.before) do v.before[#v.before + 1] = mark(e) or nil end
  for _, e in ipairs(d and d.auto or {}) do v.auto[#v.auto + 1] = mark(e) or nil end
  for k = 1, M.SLOTS do v.slots[k] = mark(d and d.slots[tostring(k)]) end
  return v
end

return M
