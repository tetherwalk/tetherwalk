-- SPDX-License-Identifier: GPL-3.0-or-later

-- The cage match between the two games (rule cage_match; the count and who enters: lib/cage.lua).
--
-- Each game tells the other whether it owes one: "cg" { d = 1 owed or 0 }, sent when it changes and after a hello, only while the rule is
-- on, also while this game is in a battle or a menu. The host's game offers the match (lib/trade.lua, kind "cage") once both owe one, so a partner whose build knows nothing of the rule
-- never says so and is never asked. The rule is for two: with three players nothing is sent and nothing is offered.
--
-- The battle is the Final Duel's (a single link battle, "pb" { d = 1, cg = 1 }) with one Pokémon a side, a copy at level 50. Then "cg" also
-- carries s = the match's session and o = how it ended here (1 won, 2 lost, 3 draw, 0 cut). Only when both games tell the same
-- match and one won what the other lost is it counted and the loser's Pokémon dead; any other pair of answers kills nobody.
local cage = require("lib.cage")
local trade = require("lib.trade")
local mon = require("lib.mon")
local C = require("lib.coop.common")
local say, M, Coop, int = C.say, C.M, C.Coop, C.int
local WON, LOST = 1, 2

M.CAGE_EVERY = 30        -- frames between two looks for the moment to offer it
M.CAGE_STILL = 4         -- looks in a row with the player on the same tile
M.CAGE_NO_WAIT = 36000   -- frames before it is offered again after a no (10 minutes)
M.CAGE_SILENT = 40       -- looks with the partner in the room and not a "cg" from it (20 s): its build does not know the rule
M.CAGE_AGAIN = 3600      -- ... after an offer that came to nothing: busy, a cut, a draw (1 minute)

--- This game owes a cage match and has somebody to send.
---@return boolean
function Coop:_cage_due()
  local l = self.challenge.cage_last
  return not (l and l.o and not l.done) and cage.owed(self.save) > 0 and cage.entrant(self.save) ~= nil
end

--- What the offer needs from this game: who would fight and against whom; nil when it owes none.
---@return { nick: string, partner: string, pid: integer }?
function Coop:_cage_view()
  if not self.cage_on or self.trio or not self:_cage_due() then return nil end
  local _, raw = cage.entrant(self.save)
  return { nick = trade.nick(raw), partner = trade.text(self:_partner_name()), pid = (string.unpack("<I4", raw)) }
end

--- No offer from this game for `n` frames.
---@param n integer
function Coop:_cage_later(n) self.challenge.cage_from = self.frame + n end

--- With the rule on, every SYNC_EVERY frames: tells the partner what changed.
function Coop:_cage_send()
  if not self.ingame then return end
  local c, d = self.challenge, self:_cage_due() and 1 or 0
  local l = c.cage_last or {}
  local key = d .. "|" .. tostring(l.s) .. "|" .. tostring(l.o)
  if c.cage_sent == key then return end
  c.cage_sent = key
  self:send({ t = "cg", d = d, s = l.s, o = l.o })
end

--- The partner's "cg".
---@param msg table
function Coop:_cage_on_msg(msg)
  if self.trio then return end
  self.challenge.cage_peer = { d = msg.d == 1, s = int(msg.s), o = int(msg.o) }
end

--- The Pokémon this player agreed to send, if it is still the one that would enter.
---@param pid integer personality
---@return string? raw
function Coop:_cage_entry(pid)
  local _, raw = cage.entrant(self.save)
  return raw and (string.unpack("<I4", raw)) == pid and raw or nil
end

--- The match starts in this game. Tells the partner at once, so what it knows of this game is never older than the battle.
---@param r table the request (`_ask_pair`)
---@return string? copy the Pokémon that fights; nil when it is gone
function Coop:_cage_begin(r)
  local raw = self:_cage_entry(r.cage)
  if not raw then return nil end
  self.challenge.cage_last = { s = r.sid, id = mon.ident(raw), pid = r.cage, nick = trade.untext(trade.nick(raw)) }
  self:_cage_later(M.CAGE_AGAIN)
  self:_cage_send()
  return cage.copy(self.env.mem, raw)
end

--- The battle ended in this game, or was cut: the party is already the one from before it.
---@param r table the pair battle's result
function Coop:_cage_over(r)
  local l = self.challenge.cage_last
  if not l then return end
  l.o = r.aborted and 0 or r.outcome & 0x7F -- 0x80: the game's own "a link battle ran"
  self:_cage_later(M.CAGE_AGAIN)
  self:_cage_send()
end

--- With the rule on, a faint is a death (lib/challenge.lua) only when both games play cage matches. The partner's "cg" says that its
--- game does, and the save keeps it: a cut, a partner that left or a game loaded again change nothing. Only a partner that is here and
--- never says it (another build) takes it back.
function Coop:_cage_agree()
  local c = self.challenge
  if not (self.ingame and self.save:overworld()) then return end
  if c.cage_peer then
    c.cage_quiet = 0
    cage.agree(self.save, true)
  elseif self.remote and not self.peer_silent and not self.pair:busy() then
    c.cage_quiet = (c.cage_quiet or 0) + 1
    if c.cage_quiet >= M.CAGE_SILENT then cage.agree(self.save, false) end
  end
end

--- What both games say of the match that ended: counted, or as if it had not been fought.
function Coop:_cage_settle()
  local l, p = self.challenge.cage_last, self.challenge.cage_peer
  -- not self.ingame: the game this result is of was reset, and the one loaded meanwhile never fought it
  if not (l and l.o) or l.done or not p or not self.ingame or self.pair:busy() or not self.save:overworld() then return end
  if p.s == l.s and p.o == nil then return end -- still in its battle
  if p.s == l.s and (l.o == WON and p.o == LOST or l.o == LOST and p.o == WON) then
    if not cage.record(self.save, l.pid, l.o == LOST) then return end
    if l.o == LOST then self.challenge:kill(l.id) end
    self:notify(l.o == WON and say("note.cage_won", self:_partner_name()) or say("note.cage_lost", l.nick))
  else
    self:notify(say("note.cage_void"))
  end
  l.done = true
end

--- With the rule on, every frame: settles the last match, and the host's game offers the match when both players stand still and free on the same map.
function Coop:_cage_tick()
  if self.frame % M.CAGE_EVERY ~= 0 then return end
  -- also away from the field: a partner that hears nothing for CAGE_SILENT looks takes this for a build without the rule
  if self.partner_present and not self.pair:busy() and not self:_ql_replaying() then self:_cage_send() end
  self:_cage_agree()
  self:_cage_settle()
  if not self.is_host then return end
  local c, r, p = self.challenge, self.remote, self.save:position()
  local still = self.cage_still
  self.cage_still = nil
  if self.frame < (c.cage_from or 0) or not (c.cage_peer and c.cage_peer.d) or not (p and r) or r.group ~= p.group or r.map ~= p.map
    or self.duel_go or not self:_partner_ok() or not self:_gbox_free() or self:_peer_busy() or not self:_cage_due() then return end
  local n = still and still.x == p.x and still.y == p.y and still.n + 1 or 1
  self.cage_still = { x = p.x, y = p.y, n = n }
  if n < M.CAGE_STILL then return end
  self.cage_still = nil
  if self.trade:cage() then self:_cage_later(M.CAGE_AGAIN) end
end
