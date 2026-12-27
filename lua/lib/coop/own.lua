-- SPDX-License-Identifier: GPL-3.0-or-later

-- The client's own copy of the rules and a game's own state: the individual-story mode and the reunite, the randomizer ticks,
-- and the host's own-randomizer, trainer id, mode and hack configuration written into a guest's game.
local syms = require("data.symbols")
local flagsync = require("lib.flagsync")
local strings = require("lib.strings")
local rules = require("lib.rules")
local policy = require("lib.flagpolicy")
local reunite = require("lib.reunite")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop = C.say, C.M, C.Coop

-- ---- story mode "individual" and the reunite ---------------------------------------------------

--- The two stories differ (individual mode, the partner's digest known): a reunite is on offer and "together" waits for it
---@return boolean
function Coop:stories_differ()
  if self.trio then return not self:_ql_replaying() and self:_trio_stories_differ() end -- not during the recap
  if not (policy.individual and self.peer_rd) or self:_ql_replaying() then return false end
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  return f ~= nil and v ~= nil and reunite.digest(f, v) ~= self.peer_rd.h
end

--- What the reunite menu shows: { me = this player's number (host 1, guest 2), p = { [1], [2] } progress }, or nil when there is
--- nothing to reunite (any: also with equal stories, for the partner's side of a reunite already asked)
---@param any? boolean also with equal stories
---@return table?
function Coop:_reunite_view(any)
  if self.trio then return not self:_ql_replaying() and self:_trio_reunite_view(any) or nil end -- not during the recap
  if not (policy.individual and self.peer_rd and self:_partner_ok()) or self:_ql_replaying() then return nil end
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not (f and v) or (not any and reunite.digest(f, v) == self.peer_rd.h) then return nil end
  local me = self.is_host and 1 or 2
  return { me = me, p = { [me] = reunite.progress(f), [3 - me] = self.peer_rd.p } }
end

--- Both chose the partner's story: theirs (hex, as in "state") replaces this game's story, and the items it assumes are given
---@param fh string hex of the partner's flags
---@param vh string hex of the partner's vars
function Coop:_reunite_apply(fh, vh)
  local theirs = { flags = flagsync.unhex(fh), vars = flagsync.unhex(vh) }
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not (f and v and theirs.flags and theirs.vars and #theirs.flags == flagsync.FLAG_BYTES
      and #theirs.vars == flagsync.VAR_BYTES) then
    return false
  end
  local fch, vch = reunite.copy({ flags = f, vars = v }, theirs)
  for _, c in ipairs(fch) do self.save:write_flag(c[1], c[2]) end
  for _, c in ipairs(vch) do self.save:write_var(c[1], c[2]) end
  local items = self:_story_items(f, theirs.flags)
  self.env.log(string.format("reunite: this game continues the partner's story (%d flags, %d vars, %d items)", #fch, #vch, items))
  return true
end

-- ---- deliveries for both and unique legendaries -----------------------------------

--- The rules in force in this game (docs/settings.md, "Who decides"): the host's shared values once they have arrived (the
--- battle ones travel in each "ps" too), else this player's own. Personal keys are always this player's.
--- The same table on every call while nothing it depends on changes: read only (Coop:_tune adds candy_cap, a key of its own).
---@return table the rule table in force
function Coop:_rules()
  local own, host = rules.view(self.pair.rules), not self.is_host and self.host_rules or nil
  local alone, trio, c = self:_solo_run() and true or false, self.trio and true or false, self.rules_kept
  local other = self:_other_build()
  if c and c.own == own and c.alone == alone and c.trio == trio and c.other == other and rules.held(host, c.host) and rules.held(self.rnd_lock, c.lock) then
    return c.r
  end
  local r = self:_rules_now(host)
  self.rules_kept = { own = own, alone = alone, trio = trio, other = other, host = rules.hold(host), lock = rules.hold(self.rnd_lock), r = r }
  return r
end

-- A partner in the room runs another version of the app
function Coop:_other_build()
  if not self.in_room then return false end
  if not self.trio then return self.partner_present == true and self.peer_bbad ~= nil end
  for s = 0, self.peers and peers.SEATS - 1 or -1 do -- asked for with the rules, dozens of times a frame: no list is built
    local p = s ~= self.seat and self.peers[s]
    if p and p.bbad and p.present then return true end
  end
  return false
end

function Coop:_rules_now(host)
  local r = rules.over(self.pair.rules, host)
  -- the chosen starters are then in force for nobody until the game starts (a started game's come from its save, below); what
  -- was chosen still goes to the partner (Coop:_send_rules), whose game drops it the same way and says so
  self.picks_off = nil
  if self:_other_build() and rnd.picked(r) then
    self.picks_off = {}
    for _, k in ipairs(rnd.PICKS) do self.picks_off[k], r[k] = r[k], 0 end
  end
  if self.rnd_lock then for k, v in pairs(self.rnd_lock) do r[k] = v end end -- a started game's randomizer (_rnd_tick)
  if self:_solo_run() then r.free_mode = true end
  if self.trio and r.soul_link then -- Soul Link links two players' areas; a trio has three, so it is off in one
    r.soul_link = false
    if not self.soul_told then self.soul_told = true; self.env.log("rules: Soul Link is off in a trio room") end
  end -- the alone slot's story never waits for a partner that is not here
  return r
end

-- A game started from an alone slot ("Play alone": the portal turned the solo checkpoints on) with nobody in it. Its story is individual
-- whatever the stored "Story" setting says: the alone slot hides that setting (Settings.ALONE_HIDDEN), so it could never be turned on,
-- and the room "Play alone" sits in has no partner, which closed the gate and left the player stuck at the first story trigger.
function Coop:_solo_run() return self.cp_solo and not self:_partner_ok() end

M.RND_FIXED = "note.rnd_fixed" -- the string-table key; the text goes out through strings.get
--- Whether this game has started (its first Pokémon is chosen), which fixes the randomizer's settings.
---@return boolean
function Coop:_rnd_started()
  return self.screen.where == "game" and self.save:flag(K.FLAG_SYS_POKEMON_GET) == 1
end

--- The randomizer's settings (lib/randomizer.lua), checked every 8 frames in a game: once it has
--- started (the first Pokémon, FLAG_SYS_POKEMON_GET) the configuration its save keeps is the one in force (all off with none);
--- before that the configuration in force is written into the save, and the host (or a player alone) draws the room's seed the
--- first time an option is on without a seed of the players' own.
function Coop:_rnd_tick()
  local was = self.rnd_lock ~= nil
  self:_rnd_tick0()
  if rnd.OWN_SYNC then self:_own_rnd_tick() end
  self:_own_set_tick() -- before _own_tid_tick, so the host sends the state the slot chose
  if rnd.TID_SYNC or rnd.MODE_SYNC then self:_own_tid_tick() end
  if rnd.GATED then self:_one_active() end
  if (self.rnd_lock ~= nil) ~= was then self.rules_rev = self.rules_rev + 1 end -- the portal's profiles read settings_view().rnd_fixed
end

function Coop:_rnd_tick0()
  if self.screen.where ~= "game" or not self.save:sb1() then
    self.rnd_lock = nil
    return
  end
  if self:_rnd_started() then
    local lock = rnd.read(self.save)
    local key = rnd.encode(lock)
    if key ~= self.rnd_key then
      self.rnd_key = key
      if rnd.any(lock) then
        self:notify(say("note.rnd_locked", tostring(rnd.seed(lock))))
        self.env.log("randomizer: fixed for this game, " .. rnd.signature(lock))
      elseif rnd.picked(lock) then
        self.env.log("starters: fixed for this game, " .. rnd.signature(lock))
      end
    end
    self.rnd_lock = lock
    return
  end
  self.rnd_lock, self.rnd_key = nil, nil
  local r = self:_rules()
  if not self.picks_off then self.picks_off_told = nil
  elseif not self.picks_off_told then
    self.picks_off_told = true
    self:notify(say("note.starters_off"))
  end
  if (self.is_host or not self.in_room) and rnd.any(r) and r.rnd_seed == 0 and r.rnd_room == 0 then
    local kept = rnd.read(self.save).rnd_room -- a reconnect before the start keeps the room's seed it already drew
    self.rnd_drawn = self.rnd_drawn or (kept ~= 0 and kept) or math.random(1, rnd.SEED_MAX)
    self.pair.rules = self.pair.rules or {}
    self.pair.rules.rnd_room = self.rnd_drawn -- kept for the session: the portal may replace the table before the game
    rules.touch()
    r = self:_rules()
  end
  rnd.write(self.save, r)
end

-- one randomizer at a time on a hack with its own (rnd.GATED, Radical Red).
-- While the rules in force turn the mod's on (rnd_ours "on"), the hack's own flags are cleared in this game, whoever set them (the
-- game's menu, an old save, the host's "rt"): last in _rnd_tick, so nothing written before it in the tick survives. Logged once
-- per clearing.
function Coop:_one_active()
  if self.screen.where ~= "game" or not self.save:sb1() then return end
  local n = rnd.one_active(self.save, self:_rules())
  if n > 0 then self.env.log(("randomizer: ours is on, the game's own randomizer turned off here (%d flags)"):format(n)) end
end

--- a game with a randomizer of its own (lib/randomizer.lua own_*). Its
--- result follows the mode bits and the seed alone (not the trainer ID), so the host's travel to the guest ("ro") and the guest
--- writes them into its game, every tick while in the room: the host's world is in force in both. With a mode on the host fixes
--- the seed first when its game has not drawn one (the game draws it lazily, at its first wild encounter), so the guest never
--- draws its own; with every mode off nothing follows the seed and the game's own draw is left alone (its RNG stream unchanged).
--- the same message carries the game's own level-cap choice and EXP option bits (c, o), so both games give EXP alike.
function Coop:_own_rnd_tick()
  if not self.in_room then self.own_rnd = nil end
  if self.screen.where ~= "game" or not self:_partner_ok() then self.own_rnd_sent = nil return end
  local st = rnd.own_read(self.save)
  if not st then return end
  if self.is_host then
    if st.m ~= 0 and st.s == 0 then
      st.s = rnd.own_draw()
      rnd.own_write(self.save, st)
      self.env.log(("randomizer: the game's own seed fixed for the room: %d"):format(st.s))
    end
    local key = ("%d:%d:%d:%d"):format(st.m, st.s, st.c or 0, st.o or 0)
    if key ~= self.own_rnd_sent then
      self.own_rnd_sent = key
      self:send({ t = "ro", m = st.m, s = st.s, c = st.c, o = st.o }) -- c, o the level-cap and EXP option bits
    end
  elseif self.own_rnd and rnd.own_write(self.save, self.own_rnd) then
    self.env.log(("randomizer: the host's own randomizer in force here (modes 0x%x, seed %d, level caps %d, EXP options 0x%x)"):format(
      self.own_rnd.m, self.own_rnd.s, self.own_rnd.c or -1, self.own_rnd.o or 0))
  end
end

--- the game slot's choice of the hack's own difficulty mode and randomizer (rules
--- hack_mode, hack_rnd; data/hackcfg.lua) is written into the host's game, or a player's alone, every tick until its starter
--- (FLAG_SYS_POKEMON_GET), so the hack's own new-game answer is overwritten whenever it comes; once the game has started nothing is
--- written and the hack's own menus are free. The guest takes the host's mode and switches through "rt" as before (_own_tid_tick).
--- With the defaults ("ask", -1) and on every game with no record in data/hackcfg.lua nothing is read or written.
function Coop:_own_set_tick()
  if self.screen.where ~= "game" or (self.in_room and not self.is_host) then return end
  local h = rules.hack()
  if not h then return end
  local r = self:_rules()
  if r.hack_mode == "ask" and r.hack_rnd < 0 then return end
  if not self.save:sb1() or self:_rnd_started() then return end
  if r.hack_mode ~= "ask" then
    if self.own_set_id ~= r.hack_mode then self.own_set_id, self.own_set_st = r.hack_mode, rnd.cfg_mode(h, r.hack_mode) end
    if not self.own_set_st then
      if self.own_set_said ~= r.hack_mode then
        self.own_set_said = r.hack_mode
        self.env.log(("hack: the mode %s is not one of %s's, nothing written"):format(r.hack_mode, h.name))
      end
    elseif rnd.cfg_write(self.save, self.own_set_st) then
      self.env.log(("hack: the slot's difficulty mode %s written (%s)"):format(r.hack_mode, h.name))
    end
  end
  if r.hack_rnd >= 0 and not (rnd.GATED and r.rnd_ours == "on") then -- ours on: one randomizer at a time (_one_active clears them)
    if not rnd.cfg_rnd_ok(h, r.hack_rnd) then
      if self.own_set_said ~= r.hack_rnd then
        self.own_set_said = r.hack_rnd
        self.env.log(("hack: the randomizer switches 0x%x are not a set %s's question can leave, nothing written"):format(r.hack_rnd, h.name))
      end
      return
    end
    local now = rnd.tid_read(self.save)
    if now and rnd.tid_write(self.save, { m = r.hack_rnd, id = now.id }) then
      self.env.log(("hack: the slot's own randomizer switches 0x%x written (%s)"):format(r.hack_rnd, h.name))
    end
  end
end

--- a game whose own randomizer follows the trainer ID (lib/randomizer.lua
--- tid_*). With the game's own randomizer on, both players get the same trainer ID and the same
--- options. In a room the host sends its flags and ID ("rt") when they change; the guest writes the host's flags and, with one of
--- them on, the host's ID into its game every tick until its game has started (its first Pokémon, FLAG_SYS_POKEMON_GET): its
--- Pokémon carry its ID from then on, so a started game keeps its own and a difference is logged once. The guest keeps what it
--- took after leaving the room (its game was built on it).
function Coop:_own_tid_tick()
  if not self.in_room then
    self.own_tid, self.own_tid_said = nil, nil; self.own_mode, self.own_mode_said = nil, nil
    self.own_cfg, self.own_cfg_said = nil, nil
    self.own_follow, self.own_follow_said = nil, nil
  end
  if self.screen.where ~= "game" or not self:_partner_ok() then self.own_tid_sent = nil return end
  local st = rnd.tid_read(self.save)
  if not st then return end
  if self.is_host then
    local md = rnd.mode_read(self.save) -- nil on a game with no mode of its own
    local cs = rnd.cfg_read(self.save, rules.hack()) -- the whole hack configuration, nil on a game with no record
    local hf, hv
    if cs then hf, hv = rnd.cfg_pack(cs) end
    local fv = rnd.follow_read(self.save, rules.hack()) -- the answers the guest follows (data/hackcfg.lua follow)
    local key = st.m .. ":" .. st.id .. (md and (":" .. md.m .. ":" .. table.concat(md.v, ",")) or "")
      .. (hf and (":" .. hf .. ":" .. table.concat(hv, ",")) or "")
      .. (fv and (":f" .. table.concat(fv, ",")) or "")
    if key ~= self.own_tid_sent then
      self.own_tid_sent = key
      self:send({ t = "rt", m = st.m, id = st.id, dm = md and md.m or nil, dv = md and md.v or nil, hf = hf, hv = hv, fv = fv })
    end
    return
  end
  self:_own_mode_apply()
  self:_own_follow_apply()
  local h = self.own_tid
  if not h then return end
  local want = { m = h.m, id = h.m ~= 0 and h.id or st.id }
  if rnd.GATED and h.m ~= 0 and self:_rules().rnd_ours == "on" then -- ours is on, the host's own flags are refused
    if self.own_tid_refused ~= h.m then
      self.own_tid_refused = h.m
      self.env.log(("randomizer: ours is on, the host's own randomizer (flags 0x%x) refused here"):format(h.m))
    end
    want = { m = 0, id = st.id }
  end
  if want.m == st.m and want.id == st.id then return end
  if self:_rnd_started() then
    local key = want.m .. ":" .. want.id
    if key ~= self.own_tid_said then
      self.own_tid_said = key
      self.env.log(("randomizer: this game has started with its own randomizer (flags 0x%x, trainer ID %08x), the host's is flags 0x%x, ID %08x: kept")
        :format(st.m, st.id, h.m, h.id))
      self:notify(say("note.own_world")) -- the guest learns why the worlds differ
    end
    return
  end
  if rnd.tid_write(self.save, want) then
    self.env.log(("randomizer: the host's own randomizer in force here (flags 0x%x, trainer ID %08x)"):format(want.m, want.id))
  end
end

-- the guest's side of the host's difficulty mode (Radical Red's mode flags
-- difficulty flag and var). The same rule as the randomizer's: until the guest's game has started (its first Pokémon) the host's mode is
-- written every tick; a started game keeps its own, says so once, and the master's mode decides pair battles.
function Coop:_own_mode_apply()
  if self.own_cfg then return self:_own_cfg_apply() end
  local h = self.own_mode
  if not h then return end
  local st = rnd.mode_read(self.save)
  if not st or rnd.mode_equal(st, h) then return end
  if self:_rnd_started() then
    local key = h.m .. ":" .. table.concat(h.v, ",")
    if key ~= self.own_mode_said then
      self.own_mode_said = key
      self.env.log(("randomizer: this game has started in its own difficulty mode (flags 0x%x), the host's is flags 0x%x: kept"):format(st.m, h.m))
      self:notify(say("note.own_mode"))
    end
    return
  end
  if rnd.mode_write(self.save, h) then
    self.env.log(("randomizer: the host's difficulty mode in force here (flags 0x%x, vars %s)"):format(h.m, table.concat(h.v, ",")))
  end
end

-- the answers the host's game holds that the guest follows ("rt" fv; data/hackcfg.lua follow: Radical Red's start region, which decides
-- the three starters the lab offers): the same rule as _own_mode_apply's, written every tick until this guest's starter; a started game
-- keeps its own and says so once in the log (it already took its starter from its own table)
function Coop:_own_follow_apply()
  local h, want = rules.hack(), self.own_follow
  if not want then return end
  local now = rnd.follow_read(self.save, h)
  if not now then return end
  local w = {} -- a 0 is a question the host has not answered yet: this game's answer stands until it does
  for i = 1, #want do w[i] = want[i] ~= 0 and want[i] or now[i] end
  want = w
  if rnd.follow_equal(now, want) then return end
  if self:_rnd_started() then
    local key = table.concat(now, ",") .. ">" .. table.concat(want, ",")
    if key ~= self.own_follow_said then
      self.own_follow_said = key
      self.env.log(("randomizer: this game has started with its own start answers (vars %s), the host's are %s: kept"):format(table.concat(now, ","), table.concat(want, ",")))
    end
    return
  end
  if rnd.follow_write(self.save, h, want) then
    self.env.log(("randomizer: the host's start answers in force here (vars %s)"):format(table.concat(want, ",")))
  end
end

-- the host's whole hack configuration ("rt" hf/hv), the same rule as _own_mode_apply's
-- above: written every tick until this guest's starter; a started game keeps its own and says so once (note.own_mode). Its log lines
-- start with "randomizer: ", never "hack: " (that is the host's and a player alone's _own_set_tick).
function Coop:_own_cfg_apply()
  local h = self.own_cfg
  local st = rnd.cfg_read(self.save, rules.hack())
  if not st or rnd.cfg_equal(st, h) then return end
  local bits, vals = rnd.cfg_pack(h)
  if self:_rnd_started() then
    local key = bits .. ":" .. table.concat(vals, ",")
    if key ~= self.own_cfg_said then
      self.own_cfg_said = key
      local mine = rnd.cfg_pack(st)
      self.env.log(("randomizer: this game has started in its own difficulty mode (hack configuration flags 0x%x), the host's is flags 0x%x, vars %s: kept")
        :format(mine, bits, table.concat(vals, ",")))
      self:notify(say("note.own_mode"))
    end
    return
  end
  if rnd.cfg_write(self.save, h) then
    self.env.log(("randomizer: the host's difficulty mode in force here (its whole hack configuration: flags 0x%x, vars %s)"):format(bits, table.concat(vals, ",")))
  end
end

--- A randomizer setting that differs from the started game's: refused, as the portal shows it (main.gd, coop.refused)
---@param k string setting key
---@param v any requested value
---@return string? the refusal text, or nil when the setting may change
function Coop:_rnd_refuse(k, v)
  if not rnd.is_key(k) or not self:_rnd_started() then return nil end
  local lock = rnd.read(self.save)
  if lock[k] == v then return nil end
  self:_refuse({ k = k, v = lock[k], why = strings.get(M.RND_FIXED), code = "rnd_fixed" })
  self.env.log("randomizer: " .. k .. " = " .. tostring(v) .. " refused, the game has started")
  if not self:_portal() then self:notify(say("note.rnd_fixed")) end -- the portal words it from the status line's refused.code
  return strings.get(M.RND_FIXED)
end
