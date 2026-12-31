-- SPDX-License-Identifier: GPL-3.0-or-later

-- Story flag/var sync: change detection (diff against a snapshot) and the merge on join.
-- Pure logic: works with the raw SaveBlock1 strings (300 bytes of flags, 512 of vars; the policy's count x 2) and returns
-- lists of changes; the caller is the one that reads/writes memory.
local policy = require("lib.flagpolicy")
local K = require("data.symbols").const

local M = {}
M.FLAG_BYTES = policy.FLAGS_COUNT // 8 -- Emerald 300, FireRed 288
M.VAR_BYTES = policy.VARS_COUNT * 2 -- 512 (256 vars); 516 on a hack with a larger var table

-- Radical Red's flag that hides SAVE in the START menu is each player's own, but a partner on an earlier version still shares it: when
-- this player's step on the bedroom stairs takes that partner down with it, only this clear gives them their SAVE back. A partner on
-- this version ignores it (apply) and has its own repair (lib/gamerules.lua). The set is never told
M.TELL_CLEAR = require("data.symbols").const.RR_FLAG_NO_SAVE

local function bit(raw, id) return (raw:byte(id // 8 + 1) >> (id % 8)) & 1 end
local function var(raw, idx) return raw:byte(idx * 2 + 1) | (raw:byte(idx * 2 + 2) << 8) end

--- Hex-encodes a byte string.
---@param raw string
---@return string
function M.hex(raw)
  return (raw:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

--- Decodes M.hex output; nil when h is not valid hex.
---@param h any
---@return string?
function M.unhex(h)
  if type(h) ~= "string" or #h % 2 ~= 0 or h:find("%X") then return nil end
  return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
end

-- The badge each Gym Leader's mark goes with, by flag. The game marks the Leader as the battle ends and the script gives the badge a moment
-- later: a mark whose badge is not there yet is never told, sent or taken. In a game that never gives it (a reset, a lost connection)
-- it would close the Leader for good.
local BADGE_OF = {}
for n = 1, 8 do
  local id = K["GYM_LEADER_" .. n]
  if id then BADGE_OF[K.TRAINER_FLAGS_START + id] = K.BADGE1_FLAG + n - 1 end
end

-- A raw flag block without the Leaders' marks it holds with no badge
local function whole(raw)
  for id, badge in pairs(BADGE_OF) do
    if bit(raw, id) == 1 and bit(raw, badge) == 0 then
      local b = id // 8 + 1
      raw = raw:sub(1, b - 1) .. string.char(raw:byte(b) & ~(1 << id % 8)) .. raw:sub(b + 1)
    end
  end
  return raw
end

local Sync = {}
Sync.__index = Sync

--- Creates a change detector with no snapshot. `told`: the last value of each var that came from the partner.
---@return table
function M.new()
  return setmetatable({ fb = nil, vv = nil, told = {}, live = {}, recent = {}, out = {}, now = 0 }, Sync)
end

--- Compares memory with the last snapshot. Returns (flags, vars): lists of {id, value} / {idx, value}
--- with the shared things that changed. The first call only sets the snapshot.
---@param raw_flags string
---@param raw_vars string
---@return table[] flags
---@return table[] vars
function Sync:scan(raw_flags, raw_vars)
  if not self.fb then
    self.fb, self.vv = {}, {}
    raw_flags = whole(raw_flags)
    for b = 1, M.FLAG_BYTES do self.fb[b] = raw_flags:byte(b) end
    for i = 0, policy.VARS_COUNT - 1 do self.vv[i] = var(raw_vars, i) end
    return {}, {}
  end
  local fch, vch = {}, {}
  for b = 1, M.FLAG_BYTES do
    local cur, old = raw_flags:byte(b), self.fb[b]
    if cur ~= old then
      for k = 0, 7 do
        local id = (b - 1) * 8 + k
        local c, o = (cur >> k) & 1, (old >> k) & 1
        if c > o and BADGE_OF[id] and bit(raw_flags, BADGE_OF[id]) == 0 then cur = cur & ~(1 << k) -- looked at again on every scan
        elseif c ~= o and (policy.flag(id) ~= 0 or policy.puzzle_flags[id] or id == M.TELL_CLEAR and c == 0 and not policy.individual) then fch[#fch + 1] = { id, c } end
      end
      self.fb[b] = cur
    end
  end
  for i = 0, policy.VARS_COUNT - 1 do
    local cur = var(raw_vars, i)
    if cur ~= self.vv[i] then
      -- a puzzle's go whatever the story setting: the partner keeps them aside (lib/coop/puzzle.lua)
      if policy.var(i) or policy.puzzle_vars[i] then vch[#vch + 1] = { i, cur } end
      self.vv[i] = cur
    end
  end
  return fch, vch
end

--- A raw flag block with some shared one-time flags set too.
---@param raw string
---@param ids table<integer, any> by flag id
---@return string
function M.with(raw, ids)
  for id in pairs(ids) do
    if policy.live_flag(id) == 1 and bit(raw, id) == 0 then
      local b = id // 8 + 1
      raw = raw:sub(1, b - 1) .. string.char(raw:byte(b) | (1 << (id % 8))) .. raw:sub(b + 1)
    end
  end
  return raw
end

local function is_int(v) return math.type(v) == "integer" end

--- Applies changes received from the partner through io.write_flag(id, v) / io.write_var(idx, v) and records them in
--- the snapshot so they are not sent back as our own changes. Ignores anything not shared or not valid.
---@param fch table[]
---@param vch table[]
---@param io table read/write accessors
---@return integer applied
function Sync:apply(fch, vch, io)
  local n = 0
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    local id, v = type(c) == "table" and c[1], type(c) == "table" and c[2]
    if is_int(id) and (v == 0 or v == 1) and policy.live_flag(id) ~= 0 then
      io.write_flag(id, v)
      if self.fb then
        local b, k = id // 8 + 1, id % 8
        self.fb[b] = (self.fb[b] & ~(1 << k)) | (v << k)
      end
      n = n + 1
    end
  end
  for _, c in ipairs(type(vch) == "table" and vch or {}) do
    local idx, v = type(c) == "table" and c[1], type(c) == "table" and c[2]
    if is_int(idx) and is_int(v) and v >= 0 and v <= 0xFFFF and policy.live_var(idx) then
      if not (io.read_var and io.read_var(idx) == v) then self.told[idx] = v end -- what this game had already is no news
      io.write_var(idx, v)
      if self.vv then self.vv[idx] = v end
      n = n + 1
    end
  end
  return n
end

-- The join merge weighs the partner's snapshot, and that one may be older than what either player has written since it was made: it
-- was on its way (a slow connection), or waited here for the end of a battle. Merged as it is, it would give this game back a value the
-- partner has already replaced with the live write, and both scans would call their own value settled. So from the hello until a
-- partner's snapshot is merged, the live writes, sent or taken, are noted, and the snapshot is weighed as it would read with them in.
-- `k`: the partner's seat in a trio, nil in a pair.
-- A snapshot told in mid session (a change of rules, a game loaded again) is only known here when it arrives, so the writes of the
-- last M.RECENT frames are kept all the time and put in as well: one the snapshot already holds changes nothing. That is longer than a
-- line may stand still before it is called dead (Coop:_quiet_tick). `now` = the client's frame, set by it.
M.RECENT = 1800
M.OUT_MAX = 64 -- writes on their way kept apart; past that the two oldest become one, so a dead line adds nothing without end

-- Puts the valid writes of a message in l = { f = { [id] = value }, v = { [idx] = value } }
local function put(l, fch, vch)
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    if type(c) == "table" and is_int(c[1]) and (c[2] == 0 or c[2] == 1) and policy.live_flag(c[1]) ~= 0 then l.f[c[1]] = c[2] end
  end
  for _, c in ipairs(type(vch) == "table" and vch or {}) do
    if type(c) == "table" and is_int(c[1]) and is_int(c[2]) and c[2] >= 0 and c[2] <= 0xFFFF and policy.live_var(c[1]) then l.v[c[1]] = c[2] end
  end
end

--- Starts noting the live writes for k's next snapshot; goes on with what is noted when it already does.
---@param k integer?
---@param same boolean? the line to k did not change (its snapshot is here unasked, or a silence is over): the last writes count too
function Sync:open(k, same)
  k = k or "p"
  if self.live[k] then return end
  local l = { f = {}, v = {} }
  self.live[k] = l
  for _, o in ipairs(self.out) do put(l, o.f, o.v) end
  for _, r in ipairs(same and self.recent or {}) do
    if self.now - r.at <= M.RECENT and not (r.old and r.old[k]) and (r.only == nil or r.only == k) then
      for id, x in pairs(r.f) do l.f[id] = x end
      for i, x in pairs(r.v) do l.v[i] = x end
    end
  end
end

-- A League the game puts back to its start (a whiteout) is the one story write that goes back, so a snapshot cannot tell of it: the merge
-- takes the story further on, the League the partner is still in, and whoever lost finds its first room with no scene to let them in.
-- So this game remembers that the write is its own and not told, until it goes out as the live write it is (Coop:_league_tell).

--- This game put the League back to its start, or moved it on from there.
---@param back boolean
---@param told boolean? everybody was in the room to be told
function Sync:league(back, told) self.fell = back and { at = told and self.now or nil } or nil end

--- The line fell, this game's or a partner's: a reset told so shortly before may have gone with it.
function Sync:cut()
  local r = self.fell
  if r and r.at then self.fell = self.now - r.at <= M.RECENT and {} or nil end
end

--- Forgets what was noted for k's next snapshot: that snapshot is of another connection, or of another game than the one noted.
---@param k integer?
function Sync:close(k) self.live[k or "p"] = nil end

--- Forgets every live write noted: they are of a story that is undone, or that no longer goes with the partner's.
function Sync:forget() self.live, self.recent, self.out = {}, {}, {} end

--- k is on a new line: what went by on the old one is no newer than any snapshot it tells from now on (it came with its story, and the
--- two were weighed). What is still on its way goes down the new one, and may be newer than more than one snapshot.
---@param k integer?
function Sync:met(k)
  k = k or "p"
  self:close(k)
  self:cut()
  for _, r in ipairs(self.recent) do r.old = r.old or {}; r.old[k] = true end
  if #self.out == 0 then return end
  local e = { at = self.now, f = {}, v = {}, only = k }
  for _, o in ipairs(self.out) do put(e, o.f, o.v) end
  self.recent[#self.recent + 1] = e
end

--- k's game was left for another on the same line: what was written with it went with it. What is still on its way goes to the new one.
---@param k integer?
function Sync:left(k)
  local noting = self.live[k or "p"] ~= nil
  self:met(k)
  if noting then self:open(k) end
end

-- Whoever comes back is let in by the relay a moment before this game is told, and what this game sends in between reaches the one who
-- came back (and a third game after it knows of it): it is newer than that player's snapshot. Only the sender could not tell it from a
-- write that was lost with the old line. The relay tells it: its answer to the ping that goes right behind each write (Coop:_story_scan)
-- and, with three, the write's own copy (`echo`) come in the relay's order. A write with neither yet when the news of a player arrives
-- was sent on after it, however long ago it was written, and open() notes it.

--- A write of this game's sent to the others, until back() or passed() says the relay passed it on.
---@param n integer? the write's number, when its copy comes back
---@param p integer the number of the ping behind it on this connection
---@param fch table[]
---@param vch table[]
function Sync:sent(n, p, fch, vch)
  local o = self.out
  o[#o + 1] = { n = n, p = p, at = self.now, f = fch, v = vch }
  if #o > M.OUT_MAX then -- the two oldest as one, gone when the later one is; the last value of a flag or var stands
    local l, two = { f = {}, v = {} }, { n = o[2].n, p = o[2].p, at = o[2].at, f = {}, v = {} }
    put(l, o[1].f, o[1].v); put(l, o[2].f, o[2].v)
    for id, x in pairs(l.f) do two.f[#two.f + 1] = { id, x } end
    for i, x in pairs(l.v) do two.v[#two.v + 1] = { i, x } end
    table.remove(o, 1)
    o[1] = two
  end
end

--- The relay passed on this game's write `n`, and so all those before it.
---@param n any
function Sync:back(n)
  if not is_int(n) then return end
  while self.out[1] and self.out[1].n and self.out[1].n <= n do table.remove(self.out, 1) end
end

--- The relay answered this connection's ping `p`: it had passed on every write sent before it.
---@param p integer
function Sync:passed(p)
  while self.out[1] and self.out[1].p <= p do table.remove(self.out, 1) end
end

--- A partner's write as it comes in, without what a write of this game's still on its way changes to something else. The relay passes on
--- one write after another, in the same order to everybody, and the partner's came first: this game's is the later one, and it is what
--- the partner (and a third game) ends with. Taken here, the two games would keep each other's value until the next join.
--- An older partner takes this game's all the same; when it is the partner's that comes last, it keeps the other's as it always did.
--- A write counts for M.RECENT frames: with a relay that never answers a ping it would hide the partner's for good.
---@param fch any
---@param vch any
---@return any flags
---@return any vars
function Sync:unwritten(fch, vch)
  if #self.out == 0 then return fch, vch end
  local mine = { f = {}, v = {} }
  for _, o in ipairs(self.out) do if self.now - o.at <= M.RECENT then put(mine, o.f, o.v) end end
  local function rest(list, own)
    local l = {}
    for _, c in ipairs(type(list) == "table" and list or {}) do
      local x = type(c) == "table" and c[1] ~= nil and own[c[1]] or nil
      if x == nil or x == c[2] then l[#l + 1] = c end
    end
    return l
  end
  return rest(fch, mine.f), rest(vch, mine.v)
end

--- Notes live writes, sent or taken, in their order (the last one of a flag or var stands).
---@param fch table[]
---@param vch table[]
function Sync:note(fch, vch)
  for _, l in pairs(self.live) do put(l, fch, vch) end
  local r = self.recent
  while r[1] and self.now - r[1].at > M.RECENT do table.remove(r, 1) end
  local last = r[#r]
  if not last or last.at ~= self.now or last.old or last.only then last = { at = self.now, f = {}, v = {} }; r[#r + 1] = last end
  put(last, fch, vch)
end

--- A merge took these from another story: a write noted before is no longer the last word on them, and a snapshot told after the same
--- merge in another game must not read as if it were.
---@param fch table[]
---@param vch table[]
function Sync:merged(fch, vch)
  for _, r in ipairs(self.recent) do
    for _, c in ipairs(fch) do r.f[c[1]] = nil end
    for _, c in ipairs(vch) do r.v[c[1]] = nil end
  end
end

--- k's snapshot with the live writes noted since put in, about to be merged: nothing more is noted for it.
---@param k integer?
---@param raw_flags string
---@param raw_vars string
---@return string flags
---@return string vars
function Sync:settle(k, raw_flags, raw_vars)
  local l = self.live[k or "p"]
  self:close(k)
  if not l or #raw_flags ~= M.FLAG_BYTES or #raw_vars ~= M.VAR_BYTES then return raw_flags, raw_vars end
  local f, v = { raw_flags:byte(1, -1) }, { raw_vars:byte(1, -1) }
  for id, x in pairs(l.f) do
    local b, n = id // 8 + 1, id % 8
    f[b] = (f[b] & ~(1 << n)) | (x << n)
  end
  for i, x in pairs(l.v) do v[i * 2 + 1], v[i * 2 + 2] = x & 0xFF, x >> 8 end
  return string.char(table.unpack(f)), string.char(table.unpack(v))
end

--- A partner's write held for this game's copy of a shared scene (lib/coop.lua "flags") goes stale once this game writes the same
--- flag or var before the scene ends: both copies run the same script, so this game's later write is the newer one
--- (for example a scene NPC flag cleared at a scene's start and set at its end must not be reset by the partner's held clear).
--- mark() records this game's value of every flag and var a message carries when it is held. watch() runs on every frame while
--- writes are held and notes each carried flag or var whose value moved since: one this game wrote. fresh() keeps only the entries
--- this game has not written since they were held.
--- Any move seen on a frame counts, including a write followed by a write back; comparing only the value at the release would miss it.
--- io.read_flag(id) / io.read_var(idx) read this game's memory.
---@param fch table[]
---@param vch table[]
---@param io table
---@return table mark
function M.mark(fch, vch, io)
  local m = { f = {}, v = {}, sf = {}, sv = {}, wf = {}, wv = {} }
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    -- the ids come from the wire: one outside this game's flags or vars is never applied, so it is not read either
    if type(c) == "table" and is_int(c[1]) and c[1] >= 0 and c[1] < policy.FLAGS_COUNT then m.f[c[1]] = io.read_flag(c[1]); m.sf[c[1]] = m.f[c[1]] end
  end
  for _, c in ipairs(type(vch) == "table" and vch or {}) do
    if type(c) == "table" and is_int(c[1]) and c[1] >= 0 and c[1] < policy.VARS_COUNT then m.v[c[1]] = io.read_var(c[1]); m.sv[c[1]] = m.v[c[1]] end
  end
  return m
end

--- held: a list of { mark = mark() }. A read that gives nothing (no save block in memory) is not a move.
---@param held table[]
---@param io table
function M.watch(held, io)
  for _, h in ipairs(held) do
    local m = h.mark
    for id, last in pairs(m.sf) do
      local now = io.read_flag(id)
      if now ~= nil and now ~= last then m.sf[id], m.wf[id] = now, true end
    end
    for idx, last in pairs(m.sv) do
      local now = io.read_var(idx)
      if now ~= nil and now ~= last then m.sv[idx], m.wv[idx] = now, true end
    end
  end
end

--- Call watch() first: the entries of fch / vch this game has not written since the mark.
---@param fch table[]
---@param vch table[]
---@param m table mark
---@return table[] flags
---@return table[] vars
function M.fresh(fch, vch, m)
  local f, v = {}, {}
  for _, c in ipairs(type(fch) == "table" and fch or {}) do
    if type(c) == "table" and is_int(c[1]) and not m.wf[c[1]] then f[#f + 1] = c end
  end
  for _, c in ipairs(type(vch) == "table" and vch or {}) do
    if type(c) == "table" and is_int(c[1]) and not m.wv[c[1]] then v[#v + 1] = c end
  end
  return f, v
end

--- Full state for the exchange on join.
---@param raw_flags string
---@param raw_vars string
---@return table
function M.snapshot_message(raw_flags, raw_vars)
  return { t = "state", flags = M.hex(whole(raw_flags)), vars = M.hex(raw_vars) }
end

--- Whether two stories, as told, differ in anything shared.
---@param a table { flags, vars } raw strings
---@param b table
---@return boolean
function M.differ(a, b)
  local af, bf = whole(a.flags), whole(b.flags)
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.live_flag(id) ~= 0 and bit(af, id) ~= bit(bf, id) then return true end
  end
  for i = 0, policy.VARS_COUNT - 1 do
    if policy.live_var(i) and var(a.vars, i) ~= var(b.vars, i) then return true end
  end
  return false
end

-- Which game's story is further on: the one holding more of the shared one-time flags (policy 1) the other lacks (ground
-- and hidden items are not shared at all). A tie goes to the shared vars that are further on (one point per var, either way),
-- and a full tie to the host. Both games reach the same answer from the same two states.

--- Note: a count, not a story graph; if both went on alone with different parts of the story, the one behind loses its
--- toggles and vars for those parts (its flags stay, union). A per-var "furthest" table would be the upgrade.
--- `weighs`: the flags a game is weighed by when they are not the ones it holds: with those that wait for their item (lib/coop/starters.lua).
---@param mine table
---@param theirs table
---@param i_am_host boolean
---@param line boolean? a tie of flags goes to the first shared var that differs, the higher value: three stories cannot beat each other
--- in a circle that way (M.AGAIN)
---@return integer
function M.theirs_ahead(mine, theirs, i_am_host, line)
  local d, tf, mf = 0, theirs.weighs or theirs.flags, mine.weighs or mine.flags
  for id = 0, policy.FLAGS_COUNT - 1 do
    if policy.live_flag(id) == 1 then d = d + bit(tf, id) - bit(mf, id) end
  end
  if d == 0 then
    for i = 0, policy.VARS_COUNT - 1 do
      if policy.live_var(i) then
        local tv, mv = var(theirs.vars, i), var(mine.vars, i)
        if line and tv ~= mv then return tv > mv end
        d = d + (tv > mv and 1 or tv < mv and -1 or 0)
      end
    end
  end
  if d == 0 then return not i_am_host end
  return d > 0
end

-- Three games, each with a story further on than the next one's by its vars: every merge gives a game another story, which it tells
-- again, and that could go round without end. So a story told again this many times is weighed with `line`: from there on a merge
-- only ever takes a game up one same order of stories, and they end with the highest.
M.AGAIN = 2

-- This game weighed as its partners weigh it: by what they were told (snapshot_message). A mark with no badge in a partner's story is
-- from an older version, which counts it, so there it counts
local function told(mine)
  return { seat = mine.seat, flags = mine.flags, vars = mine.vars, weighs = whole(mine.weighs or mine.flags) }
end

--- Merge on join. mine and theirs are { flags = <300 bytes>, vars = <512 bytes> } (raw strings).
--- Flags with policy 1: union. Flags with policy 2 and shared vars: the game further on in the story wins (theirs_ahead), so
--- a guest who went on alone in "individual" mode is not sent back to the host's point while keeping the flags of what it did.
--- Returns (flags, vars) with what has to be written locally, or nil and a reason if theirs is not valid.
---@param mine table { flags, vars, weighs? } raw strings
---@param theirs table
---@param i_am_host boolean
---@return string? flags
---@return string? vars
function M.reconcile(mine, theirs, i_am_host)
  if type(theirs.flags) ~= "string" or #theirs.flags ~= M.FLAG_BYTES
      or type(theirs.vars) ~= "string" or #theirs.vars ~= M.VAR_BYTES then
    return nil, "invalid state"
  end
  local take = M.theirs_ahead(told(mine), theirs, i_am_host)
  local fch, vch = {}, {}
  local theirs_flags = whole(theirs.flags) -- an older partner sends a loose mark
  for id = 0, policy.FLAGS_COUNT - 1 do
    local p = policy.live_flag(id)
    if p ~= 0 then
      local mb, tb = bit(mine.flags, id), bit(theirs_flags, id)
      if mb ~= tb then
        if p == 1 then
          if tb == 1 then fch[#fch + 1] = { id, 1 } end
        elseif take then
          fch[#fch + 1] = { id, tb }
        end
      end
    end
  end
  if take then
    for i = 0, policy.VARS_COUNT - 1 do
      if policy.live_var(i) then
        local tv = var(theirs.vars, i)
        if tv ~= var(mine.vars, i) then vch[#vch + 1] = { i, tv } end
      end
    end
  end
  return fch, vch
end

--- The join merge of a trio, in one pass over the states that arrived (lib/coop.lua Coop:_trio_apply_states). mine and each
--- of theirs[i] = { seat, flags, vars } (raw strings). Class-1 flags: the union over all of them. Class-2 flags and shared vars: the story
--- furthest on (theirs_ahead, folded over the seats lowest first, a tie to the lower seat) wins, so every game that weighs the same
--- states takes the same story. Returns (flags, vars) to write here, or nil and a reason when one of theirs is not valid.
---@param mine table
---@param theirs table[] { seat, flags, vars } per partner
---@param line boolean? see theirs_ahead
---@return string? flags
---@return string? vars
function M.reconcile_many(mine, theirs, line)
  mine = told(mine)
  local all = { mine }
  for _, t in ipairs(theirs) do
    if type(t.flags) ~= "string" or #t.flags ~= M.FLAG_BYTES or type(t.vars) ~= "string" or #t.vars ~= M.VAR_BYTES then
      return nil, "invalid state"
    end
    all[#all + 1] = t
  end
  table.sort(all, function(a, b) return a.seat < b.seat end)
  local best = all[1]
  for i = 2, #all do
    if M.theirs_ahead(best, all[i], best.seat < all[i].seat, line) then best = all[i] end
  end
  local fch, vch, whole_flags = {}, {}, {}
  for i, t in ipairs(all) do whole_flags[i] = whole(t.flags) end
  for id = 0, policy.FLAGS_COUNT - 1 do
    local p = policy.live_flag(id)
    if p ~= 0 then
      local mb = bit(mine.flags, id)
      local want = mb
      if p == 1 then
        for _, wf in ipairs(whole_flags) do if bit(wf, id) == 1 then want = 1 end end
      elseif best ~= mine then
        want = bit(best.flags, id)
      end
      if want ~= mb then fch[#fch + 1] = { id, want } end
    end
  end
  if best ~= mine then
    for i = 0, policy.VARS_COUNT - 1 do
      if policy.live_var(i) then
        local tv = var(best.vars, i)
        if tv ~= var(mine.vars, i) then vch[#vch + 1] = { i, tv } end
      end
    end
  end
  return fch, vch
end

return M
