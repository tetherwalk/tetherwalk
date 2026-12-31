-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two languages of one game: who each partner is (the field "lg" of the messages that carry an identity) and when the mode is on
-- (Coop:set_two_languages, lib/coop/extras.lua). All of it is off unless the player chose it (Coop:set_own_language): without that
-- nothing more goes on the wire and a partner playing another file is refused as ever.
--
-- With one partner the mode is on only while both games can, they play different files and not one language in two files.
--
-- In a room of three it is decided seat by seat (Coop:_lang_trio), so that a third that cannot play in it is the one refused and
-- the two already playing go on. Its games say "lg.on" while the mode is on, with their ROM's checksum under a mark, which a game
-- that is not in it (an app before this one among them) reads as another ROM and refuses.
local build = require("lib.build")
local romselect = require("lib.romselect")
local scriptpos = require("lib.scriptpos")
local C = require("lib.coop.common")
local peers = require("lib.peers")
local M, Coop = C.M, C.Coop

M.LANG_VERSION = 1
local MARK = "2:" -- before "rc" from a game with the mode on in a room of three

-- This ROM's record and its table of script positions, when it can play in two languages: a listed game (no hack, not a modified
-- copy) that has the table
local function own()
  local rec = romselect.current
  if not (rec and rec.id and not romselect.modified and build.family(rec)) then return nil end
  local pos = scriptpos.current(rec)
  if pos then return rec, pos end
end

--- What goes in "lg": nil when the option is off or this game cannot.
---@return table?
function Coop:_lang_ident()
  if not self.own_language then return nil end
  local rec, pos = own()
  local key = rec and build.compat_key(rec)
  if not key then return nil end
  return { v = M.LANG_VERSION, i = rec.id, r = pos.ref, k = key }
end

-- The partner's record when what it said can be played with this game, else nil. Everything it says is checked against the record
-- it names, the image it runs (rc) and the file its app picked (r) among them.
local function theirs(said, rec, pos)
  local lg = said.lg
  if type(lg) ~= "table" or lg.v ~= M.LANG_VERSION or type(lg.i) ~= "string" or lg.r ~= pos.ref or lg.k ~= build.compat_key(rec) then
    return nil
  end
  local rc = said.rc
  if lg.on == true then rc = type(rc) == "string" and rc:sub(1, #MARK) == MARK and rc:sub(#MARK + 1) or nil end
  for _, t in ipairs(require("data.roms")) do
    if t.id == lg.i then
      local fits = build.family(t) == build.family(rec) and rc == string.format("%08x", t.crc32)
        and (said.r == nil or said.r == t.sha1)
      return fits and t or nil
    end
  end
end

-- What every partner that has told who it is said (in a room of three, per seat)
function Coop:_lang_said()
  local out = {}
  if not self.trio then out[1] = self.peer_said
  elseif self.peers then
    for s, p in pairs(self.peers) do
      if s ~= self.seat and p.said then out[#out + 1] = p.said end
    end
  end
  return out
end

-- With one partner: whether what it said (none: not on) lets the mode be on
function Coop:_lang_wanted(said)
  if not (self.own_language and said) then return false end
  local rec, pos = own()
  local t = rec and theirs(said, rec, pos)
  return t ~= nil and t.id ~= rec.id and (t.lang or "en") ~= (rec.lang or "en")
end

-- With two partners. Who plays in it: the seats whose identity qualifies, with no two files of one language between them and this
-- game. It goes on when every seat here has told who it is, all qualify and one plays another file, or when a partner says it is
-- on and every one that says so qualifies (once every seat here has spoken), or when those that were in it are all back (this
-- game's connection dropped). Once on, it stays while one of them plays another file, and while one that was in it has not told who
-- it is again (its connection dropped, or it is just back) with somebody else still in the room.
--
-- Sets per seat: two ("same" or "other" file, for the seats in it) and wait (the mode waits for the third before it can tell:
-- refused meanwhile, with no notice). self.lg_seats keeps who was in it; self.lg_hold: it waits for one of them.
---@return boolean on
function Coop:_lang_trio()
  local rec, pos
  if self.own_language then rec, pos = own() end
  local kept, now, member = self.lg_seats or {}, {}, {}
  local files = {}
  if rec then files[rec.lang or "en"] = rec.id end
  local present, silent, stray, claimed, odd, two, held = false, false, false, false, false, false, false
  for pass = 1, 2 do -- those that were in it first: a newcomer never displaces one
    for s = 0, peers.SEATS - 1 do
      local p = s ~= self.seat and self.peers[s]
      if p and p.present and (kept[s] == true) == (pass == 1) then
        present = true
        local said = p.said
        if not said then silent = true
        else
          local t = rec and theirs(said, rec, pos)
          local fits = t ~= nil and (files[t.lang or "en"] or t.id) == t.id
          if type(said.lg) == "table" and said.lg.on == true then
            claimed = true
            if not fits then odd = true elseif said.lg.w == true then held = true end
          end
          if fits then
            files[t.lang or "en"] = t.id
            member[s] = t.id == rec.id and "same" or "other"
            two = two or t.id ~= rec.id
          else
            stray = true
          end
        end
      end
    end
  end
  local away, back = false, next(kept) ~= nil -- one that was in it has not told who it is; all of them are in it again
  for s = 0, peers.SEATS - 1 do
    local p = s ~= self.seat and self.peers[s]
    if p and kept[s] then
      back = back and member[s] ~= nil
      if not (p.present and p.said) then away, now[s] = true, true end
    end
  end
  local on
  if not rec then on = false
  elseif self.lg_on then on = two or (present and (away or held))
  elseif claimed then on = not (odd or silent)
  else on = two and (back or not (silent or stray)) end
  local waiting = false
  for s = 0, peers.SEATS - 1 do
    local p = s ~= self.seat and self.peers[s]
    if p then
      -- a partner of this very file stays accepted until its identity without the mark is here
      p.two = on and member[s] or (p.two == "same" and member[s] == "same" and "same") or nil
      p.wait = not on and silent and not odd and member[s] ~= nil and (claimed or member[s] == "other") or nil
      waiting = waiting or p.wait == true
      if on and member[s] then now[s] = true end
    end
  end
  -- off while one of them has not told who it is yet: they are remembered for when it does
  self.lg_seats = on and now or (rec and away and next(kept) and kept) or nil
  self.lg_wait = waiting or nil
  local hold = on and away or nil
  if hold ~= self.lg_hold then self.lg_hold, self.hi_key = hold, nil end
  return on == true
end

--- The room is left for good or changed for another: nothing of who was in it is kept
function Coop:_lang_forget()
  self.lg_seats, self.lg_hold, self.lg_wait = nil, nil, nil
  if self.lg_on then
    self.lg_on = nil
    self:set_two_languages(false)
  end
end

--- Whether the two games run different ROMs (the file the app picked, or the image the emulator runs).
---@param said table the identity a partner told: r, rc
---@return boolean
function Coop:_rom_differs(said)
  local mine_r, their_r = build.info.rom, type(said.r) == "string" and said.r or nil
  return (mine_r and their_r and mine_r ~= their_r)
    or (type(said.rc) == "string" and said.rc ~= "-" and self:_rom_crc() ~= "-" and said.rc ~= self.rom_crc) or false
end

--- The mode, decided again from what every partner present told. Called whenever that set or the option changes; `seat`: the one
--- whose identity the caller weighs itself.
---@param seat? integer
function Coop:_lang_apply(seat)
  if not (self.own_language or self.lg_on or self.lg_wait) then return end
  local said = self:_lang_said()
  local trio = self.trio and self.peers ~= nil
  local on
  if trio then on = self:_lang_trio() else on = self:_lang_wanted(said[1]) end
  local changed = on ~= (self.lg_on == true)
  self.lg_on = on or nil
  if changed then self:set_two_languages(on) end
  if trio then
    if changed then self.hi_key = nil end -- the hello goes again, with the mark or without it
    for s, p in pairs(self.peers) do
      if s ~= self.seat and s ~= seat and p.said then
        local was = p.bad
        self:_trio_weigh(s)
        -- a seat that was refused and no longer is gets this game's hello again
        if was == "rom" and p.bad ~= "rom" and p.bad ~= "cfg" then self:_trio_hello(s) end
      end
    end
    self:_trio_aggregate()
  elseif changed and self.peer_said and not self.lg_weighing then
    self:_peer_weigh()
  end
end

--- "Each player in their own language" (experimental, off by default). Set by the app, before or in a room.
---@param on boolean
function Coop:set_own_language(on)
  on = on == true
  if on == (self.own_language == true) then return end
  self.own_language = on or nil
  self.hi_key = nil -- the hello goes again, with or without "lg"
  self:_lang_apply()
end

-- ---- the scenes between two languages ----------------------------------------------------------------------------------------
-- "zq", "zb", "state" and "iv" name a script. Between two languages the reference's position travels, under other names ("rp", "rk",
-- "rzb"), so that no game ever reads another language's address as its own. All three are nil with one language.

--- This game's script position in the reference's names; nil when the reference does not know it.
---@param at integer
---@return integer?
function Coop:_lang_ref(at)
  local pos = self.two_languages and self.screen.pos
  if pos then return pos:to_ref(at) end
end

--- A position the partner named -> this game's own; nil when unknown (and with one language: the name means nothing then).
---@param ref any
---@return integer?
function Coop:_lang_own(ref)
  local pos = self.two_languages and self.screen.pos
  if pos then return pos:from_ref(ref) end
end

--- The name of a kept state (`Coop:_snap_take`), as the wire says it: "<the script's position>:<the request's number>".
---@param p integer
---@param n integer
---@return string?
function Coop:_lang_key(p, n)
  local ref = self:_lang_ref(p)
  return ref and ref .. ":" .. n or nil
end
