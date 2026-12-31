-- SPDX-License-Identifier: GPL-3.0-or-later

-- Pair battles and duels: the request and answer between the two games, the pair's state machine around a battle (start,
-- pump, loss of the partner), the busy checks, and the one-view and bubble ticks that depend on them.
local syms = require("data.symbols")
local flagsync = require("lib.flagsync")
local policy = require("lib.flagpolicy")
local together = require("lib.together")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local loader = require("lib.loader")
local pair = require("lib.pair")
local title = require("lib.title")
local gifts = require("lib.gifts")
local story = require("lib.story")
local duel = require("lib.duel")
local duelshow = require("lib.duelshow")
local reunite = require("lib.reunite")
local marks = require("lib.coop.continue_marks")
local peers = require("lib.peers")
local own_view = require("lib.own_view")
local bubble = require("lib.bubble")
local tune = require("lib.tune")
local trade = require("lib.trade")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local FREE_GRACE = require("lib.npcs").FREE_GRACE
local say, M, Coop, int = C.say, C.M, C.Coop, C.int
local SCRIPT_NONE = 2 -- sGlobalScriptContextStatus with no script running (CONTEXT_SHUTDOWN)
-- A trainer the partner's pair battle beat is not battled again before the partner's story write says it is beaten (Coop:_won_hold)
local WON_WAIT = 600 -- frames without that write, from the battle's end or from the last word that the partner's script still runs
local WON_ASK = 180  -- frames a script that asks for that battle waits for the write; then it ends, and the player can walk away
local INTR_CHECK = 0x1C -- gMain.intrCheck: bit 0 is clear only while the game waits for the next frame with its work done

-- ---- pair battle -----------------------------------------------------------------------------------

--- Manually requests a pair battle against trainers `a` and `b` (pret ids). It starts in both games when the partner accepts
--- ("pb_ok" message). Both end as a wild battle (role 0).
---@param a integer
---@param b integer
---@return boolean ok
---@return string? why the reason when it was refused
function Coop:pair_battle(a, b)
  if not self:_partner_ok() then return false, "no partner in the room" end
  if self.pair:busy() or self.pb_request then return false, "a pair battle is already in progress" end
  if not self.save:overworld() or not loader.installed(self.env) then return false, "outside the overworld or without the patch" end
  return self:_ask_pair({ a = a, b = b, lone = false, keep_b = true, role = 0, tries = 0 })
end

--- The Final Duel: the game's own 2-player link battle, player against partner, each with their whole party. Nothing is kept:
--- party, bag and money go back as they were.
---@param format integer 1 single, 2 double
---@return boolean ok
---@return string? why the reason when it was refused
function Coop:duel(format)
  if format ~= 1 and format ~= 2 then return false, "format must be 1 (single) or 2 (double)" end
  if not self:_partner_ok() then return false, "no partner in the room" end
  if self.pair:busy() or self.pb_request then return false, "a battle is already in progress" end
  if not (self:_free_for_pair(true) and self:_settled_for_battle(format)) then return false, "outside the overworld, busy or without the patch" end
  return self:_ask_pair({ a = 0, b = 0, lone = false, keep_b = false, role = 0, tries = 0, duel = format })
end

M.HINT_EVERY = 60 -- frames between two looks for the hint after the League

--- The hint that the hardest rival is somebody close, once per save: the first time a champion is free to move in the home town
--- with the partner there and no duel played. Shown there and not before the Hall of Fame: that step is inside the game's own
--- ending script, and a box of ours would sit on the fade both games wait in. Three boxes, each closed with A.
function Coop:_duel_hint()
  local o = self.hint
  if o and o.over then
    self.hint = nil
    if o.r == "shown" then duel.set_hinted(self.save) end -- cut short or not opened: said again
    return
  end
  if o or self.frame % M.HINT_EVERY ~= 0 or not duel.keeps_crown() or duel.hinted(self.save)
    or not (self:_partner_ok() and self:_gbox_free()) then return end
  local offer = self:_duel_offer()
  if not offer or offer.played > 0 then return end
  local steps = {}
  for _, text in ipairs({ say("duel.hint1"), say("duel.hint2"), say("duel.hint_here") }) do
    for _, step in ipairs(self.gbox:steps(text)) do steps[#steps + 1] = step end
  end
  o = { steps = steps } -- the game's box whatever the "texts in the game's box" setting says: it is part of the story
  if self.trade:show_text(o) then self.hint = o end
end

--- The Final Duel from here: nil, or this player's record and the first-duel rule (the host's rules count in both games).
---@return { played: integer, wins: integer, first_double: boolean? }?
function Coop:_duel_offer()
  local p = self.save:position()
  local r = self:_rules()
  local played, wins = duel.read(self.save)
  if not (p and duel.eligible({ on = r.final_duel, champion = self.save:flag(duel.FLAG_GAME_CLEAR) == 1,
    group = p.group, map = p.map, played = played })) then return nil end
  return { played = played, wins = wins, crown = duel.crown(self.save), first_double = r.final_duel_first_double }
end

--- The partner agreed on this duel (the invitation, or the bench): its "pb" with that format is let in once.
---@param f integer the duel format, 1 or 2
---@param cage? integer a cage match (lib/coop/cage.lua), not a Final Duel: the personality of the Pokémon this player agreed to send
function Coop:duel_allow(f, cage)
  self.duel_ok = { f = f, cage = cage, till = self.frame + M.DUEL_GO_TIMEOUT }
end

--- Sends the pair-battle request `r` and keeps it as pb_request until the partner answers.
---@param r table { a, b, lone, keep_b, role, tries, ... }
---@return boolean sent
function Coop:_ask_pair(r)
  if not self.pb_request then self.last_peer = self.frame end -- the wait for a reply counts from the first request
  self.pb_request = r
  r.sid = r.sid or math.random(1, 0x7FFFFFFF) -- the battle session: the same across retries of this request
  self:_ask_hold_tick() -- from this very frame
  return self:send({ t = "pb", a = r.a, b = r.b, lone = r.lone, keep_b = r.keep_b, init = r.role == 1, sp = r.split or nil,
    tid = pair.trainer_id(self.env.mem), s = r.sid, w = r.wild or nil, wa = r.wa, wb = r.wb, d = r.duel, bp = r.pick or nil, cg = r.cage and 1 or nil })
end

--- Every frame: who asked while free to move (the Final Duel; a trainer's or a wild encounter's own script already holds its
--- player, and the pick's card its own) stands still from the request to its answer. A script started in that time would run its own
--- battle under the pair battle's start, and the two games would never connect. No battle: the controls are given back.
function Coop:_ask_hold_tick()
  local r = self.pb_request
  local want = r ~= nil and r.role ~= 1 and not r.pick
  if not (want or self.ask_held) or not self.save:overworld() then return end
  if not want then return self:_ask_let_go() end
  local m = self.env.mem
  if m.read8(A.sLockFieldControls) == 0 and m.read8(A.sGlobalScriptContextStatus) == SCRIPT_NONE then
    m.write8(A.sLockFieldControls, 1)
    self.ask_held = true
  end
end

--- Gives back the controls _ask_hold_tick took, unless something else holds them by now.
function Coop:_ask_let_go()
  if not self.ask_held then return end
  self.ask_held = false
  local m = self.env.mem
  if not self.holding and m.read8(A.sGlobalScriptContextStatus) == SCRIPT_NONE then m.write8(A.sLockFieldControls, 0) end
end

--- Session of the pair battle in progress or requested (nil if there is none).
---@return integer?
function Coop:_pair_sid()
  if self.pair:busy() then return self.pair.o.sid end
  return self.pb_request and self.pb_request.sid
end

--- Starts the pair battle `r` = { a, b, lone, keep_b, split, role } (role 1 = this player talked to the trainer).
---@param r table
---@param peer_tid integer the partner's trainer id
---@param from? integer the partner's seat (a trio)
function Coop:_pair_begin(r, peer_tid, from)
  local me = pair.trainer_id(self.env.mem)
  local id = self.is_host and 0 or 1
  if self.trio and from ~= nil then id = self.seat < from and 0 or 1 end -- a trio: the lower seat of the two is link id 0
  if r.id ~= nil then id = r.id end -- the first of the pick's queue is id 0
  local tids = id == 0 and { [0] = me, [1] = peer_tid } or { [0] = peer_tid, [1] = me }
  self.last_peer = self.frame
  self:_ask_let_go() -- the battle takes them itself in this same frame (Pair:_hold), and gives them back if it is cancelled
  -- a pick with a reserve carries its Pokémon (lend; lent once its `rm` came, rs its seat, lk the lend key)
  local bp = r.pick and self.bp
  local lend = bp and bp.go and bp.q[3] ~= nil or nil
  local entry = r.cage and self:_cage_begin(r) or nil
  self.pair:begin({ id = id, role = r.role, a = r.a, b = r.b, lone = r.lone, keep_b = r.keep_b, split = r.split, tids = tids,
    sid = r.sid, duel = r.duel, pick = r.pick, lend = lend, lent = lend and bp.lent, lk = lend and bp.lk, rs = lend and bp.q[3],
    rn = lend and bp.rn, -- the reserve's name (its `rm`), for the battle's texts once it comes in
    wild = r.wild, wa = r.wa, wb = r.wb, own_wa = r.own_wa, cage = entry, orig = r.orig })
  if r.duel then self:_duel_show(from) end
  if r.cage and not entry then self:_pair_lost("the Pokémon of the cage match is gone", true) end
  if r.pick then self:_bpk_began(r.role) end
end

--- The duel opens with the partner's portrait (lib/duelshow.lua). from: the partner's seat (a trio).
---@param from? integer
function Coop:_duel_show(from)
  self.duel_rival = from -- the trio's crown (Coop:_crown_cmd)
  local r = self.remote
  if self.trio and from ~= nil and self.peers and self.peers[from] then r = self.peers[from].remote end
  self:_duel_unshow()
  self.duel_shown = duelshow.apply(self.env, r and r.gender)
end

--- Puts the Champion's own portrait back once no duel is under way, however it ended.
function Coop:_duel_unshow()
  if self.duel_shown then duelshow.restore(self.env, self.duel_shown); self.duel_shown = nil end
end

--- There is a partner to battle with: in the room and responding.
---@return boolean
function Coop:_partner_ok() return self.in_room and self.partner_present and not self.peer_silent end

--- This game is free for a pair battle: in the overworld, in control and with no script running (not talking to anyone nor with a
--- battle pending). `opening` is for our trade script, which is what the trade in progress is waiting for. `held`: the controls
--- this client holds itself (story lock-step) do not count.
---@param opening? boolean
---@param held? boolean
---@return boolean
function Coop:_free_for_pair(opening, held)
  local m = self.env.mem
  return self.save:overworld() and not self:_paused() and loader.installed(self.env) and not self.pair:busy() and not self.pb_request
    and (opening or not self.trade:busy()) and not self.trade:replaying()
    and not self.pb_fallback and self.box:u8("PB_REQ") == 0 and self.box:u8("WB_REQ") == 0
    and (m.read8(A.sLockFieldControls) == 0 or (held and self.holding)) and m.read8(A.sGlobalScriptContextStatus) ~= 0
end

--- A battle that begins now keeps no half-done change of the party: it holds the party's bytes from before it, and an order of the extras
--- still with the stub (no_held_items) may have put in the bag an item whose Pokémon still has it. A duel, which puts bag and
--- party back, waits for any command; another battle only for those.
---@param duel_f? integer the duel's format
---@return boolean
function Coop:_settled_for_battle(duel_f)
  return not (self.pending and (duel_f or self.pending.extra))
end

--- _free_for_pair without the "no script, no locked controls" half: the mailbox can run a command that needs no free player
--- (CMD_REMOVE_OBJ) in the overworld while a script of this game is running (starter-ball-sync).
---@return boolean
function Coop:_free_for_remove()
  return self.save:overworld() and loader.installed(self.env) and not self.pair:busy() and not self.pb_request
    and not self.trade:replaying() and not self.pb_fallback and self.box:u8("PB_REQ") == 0 and self.box:u8("WB_REQ") == 0
end

--- Every frame: does this seat need its own view (lib/own_view.lua)? Player 1 (the host, seat 0) is the window's picture; any other
--- seat does while it is busy, in a battle, on another map than player 1's or has a portal panel open (coop.panel). Held 10
--- frames; a change goes to the others as `ov` {r} and to the status as `ov`.
function Coop:_ov_tick()
  local mem = self.env.mem
  local sb1 = self.save:sb1()
  local p1 = self.trio and self.seat == peers.HOST_SEAT or not self.trio and self.is_host
  local one = self.trio and self.peers and self.peers[peers.HOST_SEAT] and self.peers[peers.HOST_SEAT].remote or self.remote
  local s = { p1 = p1, alone = not (self.in_room and self.partner_present and self.ingame), panel = self.ov_panel }
  if not s.p1 and not s.alone then
    s.battle = (mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT) ~= 0
    s.free = self:_free_for_pair()
    if sb1 and one then
      s.apart = mem.read8(sb1 + save.SB1_LOCATION) ~= one.group or mem.read8(sb1 + save.SB1_LOCATION + 1) ~= one.map
    end
  end
  self.ov = self.ov or own_view.new()
  local r, changed = self.ov:step(own_view.frame_reason(s))
  if changed then self.ov_rev = (self.ov_rev or 0) + 1 end
  if s.alone then self.ov_sent = "off" return end -- nobody to tell; a partner who comes gets it from the hello
  local key = r or "off"
  if key ~= self.ov_sent then
    self.ov_sent = key
    self:send({ t = "ov", r = r })
  end
end

--- Every frame: partner bubbles (lib/bubble.lua) show what this game is busy with (a battle of its own, a script, a menu), held 10
--- frames and sent to the others as `bz` {k, f} on change (nil = free, or busy together with the partner). Every seat sends it, the
--- host too (unlike `ov`, which is about the window's picture).
function Coop:_bz_tick()
  local mem = self.env.mem
  local alone = not (self.in_room and self.partner_present and self.ingame)
  local s = { alone = alone }
  if not alone then
    s.joint = self.pair:busy() or self.pb_request ~= nil or self.trade:busy() or self.native_save ~= nil
    s.shared = self.scene ~= nil and self.scene.state == "shared" or self.screen.sync == true
    s.battle = (mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT) ~= 0
    s.free = self:_free_for_pair()
    -- 2: no script. A script that waits (1: a shop, a PC) is still one (_npc_tick reads the byte the same way)
    s.script = mem.read8(A.sGlobalScriptContextStatus) ~= 2
  end
  -- `f`: free for sure, so the others may drop a hold on an NPC whose "ne" never came; a joint or shared state says nothing
  local f = not alone and not s.battle and not s.script and not (self.npcs and self.npcs.talk) or nil
  self.bz = self.bz or own_view.new()
  local k = self.bz:step(bubble.kind(s))
  if alone then self.bz_sent = "off" return end -- nobody to tell; a partner who comes gets it from the hello
  local key = (k or "off") .. (f and "+f" or "")
  if key ~= self.bz_sent then
    self.bz_sent = key
    self:send({ t = "bz", k = k, f = f })
  end
end

--- What the partner of the exchange in hand is busy with (lib/bubble.lua kind) and their name, or nil when free: the reply to a
--- press of A on their ghost (lib/trade.lua). A trio's counterpart is the seat of the ghost that was talked to.
---@return string? kind
---@return string? name
function Coop:_peer_busy()
  local seat = self.is_host and 1 or peers.HOST_SEAT
  if self.trio and self.peers and self.seat then seat = self:_trio_counterpart() end
  local k = seat and self.bz_peer and self.bz_peer[seat] or nil
  if k then k = bubble.reply(k, self.frame - (self.bz_since and self.bz_since[seat] or self.frame)) end
  return k, k and self:_partner_name() or nil
end

--- Whether no other game shows as busy (a battle, a menu): a joint save asks every one of them, not only the one talked to.
function Coop:_seats_quiet()
  for seat, k in pairs(self.bz_peer or {}) do
    local here = not self.trio or self.peers and self.peers[seat] and self.peers[seat].present
    if here and bubble.reply(k, self.frame - (self.bz_since and self.bz_since[seat] or self.frame)) then return false end
  end
  return true
end

--- The status field `ov` (docs/protocol.md): { me = reason, seats = { ["0"] = reason } } or nil when nobody needs a view.
---@return { me: string?, seats: table<string, string>? }?
function Coop:ov_view()
  local me = self.ov and self.ov.cur
  local seats
  for seat, r in pairs(self.ov_peer or {}) do
    local here = self.trio and self.peers and self.peers[seat] and self.peers[seat].present or not self.trio and self.partner_present
    if r and here then seats = seats or {}; seats[tostring(seat)] = r end
  end
  if not me and not seats then return nil end
  return { me = me, seats = seats }
end

--- The portal says a panel of this seat's is open or closed (the Menu, game settings, saves...): coop.panel(on).
---@param on boolean
function Coop:set_panel(on)
  on = on == true
  if self.ov_panel ~= on then self.ov_panel, self.ov_rev = on, (self.ov_rev or 0) + 1 end
end

--- The portal says this seat's game is on screen (true, the default) or not (false: its ghosts are removed and none is spawned
--- while it stays off). The shell calls coop.shown(on) when the seat's inset or a split view appears or goes (lib/partner.lua target).
---@param on boolean
function Coop:set_shown(on)
  self.ghosts_shown = on ~= false
end

--- The portal says the session is in One view (true) or not (false: split screen, a phone seat). Never told (two PCs, one window):
--- not in One view. The leash's "box" shape needs it (_leash_mode); otherwise the box falls back to the radius.
---@param on boolean
function Coop:set_one_view(on)
  self.one_view = on == true
end

local function mon_hex(h) return type(h) == "string" and #h == M.WILD_HEX and not h:find("[^%x]") end

--- The game is half way through its frame's work (a frame that took longer than one): what it is deciding is not in memory yet.
---@return boolean
function Coop:_mid_frame() return self.env.mem.read16(A.gMain + INTR_CHECK) & 1 ~= 0 end

--- The partner's pair-battle request ("pb"): accepts it ("pb_ok") and begins, or refuses it ("pb_no") with a reason.
---@param msg table the "pb" message
---@param from? integer the sender's seat (a trio)
function Coop:_on_pair_request(msg, from)
  local a, b, tid, sid = int(msg.a), int(msg.b), int(msg.tid), int(msg.s)
  local wild = msg.w == true
  local duel_f = int(msg.d)
  local agreed = self.duel_ok
  local why, own = nil, self.pb_request
  local bypass = false
  -- crossing: both found a wild Pokémon at once and each asks the other for the battle. Only one 2v2, the host's:
  -- the host rejects the guest's ("crossed", which does not count as a refusal) and the guest drops theirs and accepts. The
  -- guest stays blocked by their encounter (role 1) and, if it is cancelled before starting, battles their own wild Pokémon.
  -- The same holds for a trainer both games reached at once: a story scene runs in both (story lock-step), so each game's script
  -- asks for the same pair battle (same first opponent) and the host's counts.
  local cross = own and own.role == 1 and not own.duel and not duel_f and not self.pair:busy()
    and (wild and own.wild or not wild and not own.wild and own.a == a)
  -- trainer numbers are 16 bits and a trainer id 32: they are written to memory as they come
  if not (a and b and tid and sid) or a < 0 or a > 0xFFFF or b < 0 or b > 0xFFFF or tid < 0 or tid > 0xFFFFFFFF
    or (wild and not (mon_hex(msg.wa) and mon_hex(msg.wb)))
    or (duel_f and (wild or not agreed or agreed.f ~= duel_f or self.frame > agreed.till
      or (agreed.cage ~= nil) ~= (msg.cg == 1) or agreed.cage and not self:_cage_entry(agreed.cage))) then why = "invalid request"
  elseif cross and self.trio and self.ally ~= from then cross, why = false, "busy" -- asked another seat: not a crossing
  elseif cross and (self.trio and self.seat < from or not self.trio and self.is_host) then why = "crossed"
  elseif msg.bp == true and self.trio then -- the second of the pick accepts whatever its game does but a battle in progress
    local bp = self.bp
    if not (bp and bp.go and self.seat == bp.q[2] and from == bp.q[1]) then why = "busy"
    elseif self.pair:busy() or not self.save:overworld() or not loader.installed(self.env) then why = "busy"
    elseif self:_none_to_pair() then why = "no_mons" -- an open card holds back its whiteout: never an empty team
    else bypass = true end
  -- creating a wild Pokemon takes longer than a frame, and until it is done this game still looks free: accepted there, its own
  -- battle went on alone and the partner's waited for it until "Communication error". Refused, the partner asks again in 1/3 s
  elseif not cross and (not self:_free_for_pair() or not self:_settled_for_battle(duel_f) or self:_mid_frame() or self:_onto_trigger()) then why = "busy"
  elseif not duel_f and not wild and title.in_hall(title.LEAGUES[K.SB1_FLAGS], self:_map_now()) then why = "busy" -- their title is won
  elseif not duel_f and self:_none_to_pair() then why = "no_mons" end -- no Pokémon that can fight never battles (lib/coop_ko.lua)
  if why == "busy" then self:_ff_asked() end
  if why then self:send({ t = "pb_no", why = why, s = sid }); return end
  if cross then self.pb_request, self.pb_retry_at = nil, nil end
  if duel_f then self.duel_ok = nil end
  self:send({ t = "pb_ok", tid = pair.trainer_id(self.env.mem), s = sid })
  if bypass then
    self.ally = from
    self:_pair_begin({ a = a, b = b, lone = msg.lone == true, keep_b = msg.keep_b ~= false, split = msg.sp == true or nil,
      role = self.seat == self.bp.ch and 1 or 0, sid = sid, id = 1, pick = true }, tid, from)
    return
  end
  self:_pair_begin({ a = a, b = b, lone = msg.lone == true, keep_b = msg.keep_b ~= false, split = msg.sp == true or nil,
    role = cross and 1 or 0, sid = sid, duel = duel_f, cage = duel_f and agreed.cage or nil,
    wild = wild or nil, wa = wild and msg.wa or nil, wb = wild and msg.wb or nil, own_wa = cross and own.wa or nil }, tid, from)
  if cross then self.env.log((wild and "wild encounter" or "trainer battle") .. " at the same time as the partner: a single 2v2, theirs") end

end

--- A wild encounter with the partner nearby (the pair_wild_battle hook set WB_REQ and the two wild Pokémon in WILD_A/WILD_B):
--- together, a 2v2 pair battle; if not, the original 1v1.
function Coop:_on_wild_battle()
  local box, m = self.box, self.env.mem
  box:set_u8("WB_REQ", 0)
  local pct = self:_rules().wild_pairs -- the share of encounters met together that become a 2v2
  local together
  if self.trio then -- a trio: the partner is the nearest free seat on this screen; none, or it is not who the request goes to: 1v1
    local s = self:_trio_wild_partner()
    if s ~= nil then self:_trio_set_ally(s) end
    together = s ~= nil and self.ally == s
  else
    together = self:_partner_ok() and self.real_gate == 0
  end
  if together and self:_none_to_pair() then -- this player has nothing that can fight: no pair battle asked for (lib/coop_ko.lua)
    together = false
  end
  if together and (pct >= 100 or math.random(1, 100) <= pct) then
    local function mon(off) return pair.hex(m.readRange(mailbox.ADDR + mailbox.OFF[off], pair.MON_BYTES)) end
    self.env.log("wild encounter: pair battle")
    self:_ask_pair({ a = 0, b = 0, lone = false, keep_b = false, role = 1, tries = 0, wild = true,
      wa = mon("WILD_A"), wb = mon("WILD_B") })
  else
    self.env.log("wild encounter: the original (apart)")
    self.pb_fallback = "wild"
  end
end

--- The rule "second_catch": the partner caught one of two wild Pokemon and the other was still standing. This player meets it alone, in
--- the game's own 1v1 with the HP and status it was left with, as soon as this game is free and the player stands still (as
--- Pair:_pump_evolve): a menu or a script only delays it, however long. It is over when this player leaves the map, or has nothing that can fight.
function Coop:_second_wild()
  local s, pos = self.second, self.save:position() -- nil in a menu
  if pos and not s.map then s.group, s.map = pos.group, pos.map end
  if self.frame < s.from then return end
  if pos and (pos.group ~= s.group or pos.map ~= s.map) or self:_none_to_pair() then self.second = nil return end
  local m = self.env.mem
  if not self:_free_for_pair() or m.read8(A.gPlayerAvatar + 2) ~= 0 or m.read8(A.gPlayerAvatar + 3) ~= 0 then return end
  self.second = nil
  for i = 0, 6 * pair.MON_BYTES - 4, 4 do m.write32(A.gEnemyParty + i, 0) end -- the pair battle's: a wild battle has one
  self.pair:_write_mon("WILD_A", s.mon)
  self.env.log("wild encounter: the one the partner left, alone")
  self.pb_fallback = "wild"
end

--- A pair battle seat `who` began (nil: a pair's partner) was won: until its game says that these trainers are beaten they are not
--- battled again here. A Leader's mark comes with the badge (lib/flagsync.lua), as late as that player reads the speech before it.
---@param list integer[] trainer ids; 0 = none
---@param who integer?
function Coop:_won_hold(list, who)
  local ids = {}
  for _, id in ipairs(list) do -- with a story for each player no word comes; a practice battle is asked for again at once
    if id ~= 0 and not pair.practice(id) and policy.flag(K.TRAINER_FLAGS_START + id) ~= 0 then
      ids[id] = true
      for _, o in ipairs(self:_champion_rows(id)) do ids[o] = true end -- this player's own script may ask for another row of them
    end
  end
  local old = self.won_wait
  if old and old.who ~= who and self:_won_read() then -- a trio: a battle with one while the other still reads (the wait stays the first one's)
    for id in pairs(ids) do old.ids[id] = true end
    return
  end
  if next(ids) then self.won_wait = { at = self.frame, till = self.frame + WON_WAIT, ids = ids, who = who } end
end

--- This player's map, also in a battle or a menu (Save:position says nothing there).
---@return table? { group, map }
function Coop:_map_now()
  local sb1, m = self.save:sb1(), self.env.mem
  return sb1 and { group = m.read8(sb1 + save.SB1_LOCATION), map = m.read8(sb1 + save.SB1_LOCATION + 1) } or nil
end

--- FireRed's Champion has a row for each player's starter, so two games can ask for the same battle by different ids. The other rows
--- of a battle won in the League; none for its members nor for Emerald's Champion, who have one, nor in a story of one's own.
---@param id integer
---@return integer[]
function Coop:_champion_rows(id)
  local l, at = title.LEAGUES[K.SB1_FLAGS], self:_map_now()
  if not l or not at or not title.in_league(l, at) or policy.flag(K.TRAINER_FLAGS_START + id) == 0 then return {} end
  return pair.other_rows(id)
end

--- The Champion was beaten together: once the mark of the row that was fought is here (the game's own, or the partner's word) every
--- row is marked, as one Champion. The room's script then lets this player through to the Hall, whatever starter it goes by, and the
--- partner's too, with an older client there. The game clears every row with the League. Whoever left it by then marks nothing.
function Coop:_champion_tick()
  local c, l, at = self.champion_won, title.LEAGUES[K.SB1_FLAGS], self:_map_now()
  if not at then return end
  if not title.in_league(l, at) then self.champion_won = nil return end
  if self.save:flag(K.TRAINER_FLAGS_START + c.id) ~= 1 then return end
  for _, id in ipairs(c.rows) do
    if self.save:flag(K.TRAINER_FLAGS_START + id) ~= 1 then self.save:write_flag(K.TRAINER_FLAGS_START + id, 1) end
  end
  self.champion_won = nil
  self.env.log(string.format("the Champion beaten together (%d): beaten for every starter", c.id))
end

--- A battle of the pair's was won: remembered if it was the Champion's.
---@param id integer the trainer
function Coop:_champion_beaten(id)
  local rows = self:_champion_rows(id)
  self.champion_won = #rows > 0 and { id = id, rows = rows } or nil
end

--- Every other player is in the Hall of Fame already, with a Champion of their own beaten: this one's is fought alone.
---@return boolean
function Coop:_all_in_hall()
  local others, l = self:_others(), title.LEAGUES[K.SB1_FLAGS]
  for _, e in ipairs(others) do if not title.in_hall(l, e[2]) then return false end end
  return #others > 0
end

--- The player whose words are waited for is in the room (a trio's other partner does not count).
---@return boolean
function Coop:_won_here()
  local s = self.trio and self.won_wait.who
  return self:_partner_ok() and (not s or self.peers ~= nil and self.peers[s] ~= nil and self.peers[s].present == true)
end

--- The script that began the won battle still runs in the game of that player, as far as this one knows: its `bz` has not said "free"
--- since. A client that never says it (an older one) counts as gone on.
---@param who? integer the seat asked about (a trio); any when nil
---@return boolean
function Coop:_won_read(who)
  local w = self.won_wait
  if not w or w.over or not self:_won_here() or who ~= nil and who ~= w.who then return false end
  local seat = w.who or (self.is_host and 1 or peers.HOST_SEAT)
  if not (self.bz_says and self.bz_says[seat]) then return false end
  local free = self:_free_since(seat)
  return not (free and self.frame - math.max(free, w.at) >= FREE_GRACE)
end

--- Every frame: the wait goes on for as long as the partner's script does. After it (or with the partner gone) WON_WAIT is the limit,
--- and once the mark is here with no script running the trainer is an ordinary one again (the Elite Four are battled anew after a
--- loss): a script that begins from then on sees the mark by itself.
function Coop:_won_tick()
  local w = self.won_wait
  if self.box:u8("PB_REQ") ~= 1 then w.asked = nil end
  if self:_won_read() then w.till = math.max(w.till, self.frame + WON_WAIT)
  elseif self:_won_here() then w.over = true end -- a script it starts later is another one
  if self.frame < w.till or self.env.mem.read8(A.sGlobalScriptContextStatus) ~= SCRIPT_NONE then return end
  for id in pairs(w.ids) do if self.save:flag(K.TRAINER_FLAGS_START + id) == 1 then w.ids[id] = nil end end
  if not next(w.ids) then self.won_wait = nil end
end

--- A trainer asks for a battle: is it one of those the partner's pair battle just beat? "wait" while the partner's word is on its way,
--- "beaten" once it came, nil for any other (or when it does not come: a battle fought twice is better than one lost). A partner whose
--- connection drops is waited for too, up to the limit.
---@param id integer
---@return string?
function Coop:_won_word(id)
  local w = self.won_wait
  if not w or not w.ids[id] then return nil end
  if self.save:flag(K.TRAINER_FLAGS_START + id) == 1 then return "beaten" end
  return self.frame < w.till and "wait" or nil
end

--- A script asked for a trainer battle with a partner in the room (the pair_trainer_battle hook set PB_REQ): pair battle or the
--- original? Decided with the pairings table (lua/data/pairs.lua).
function Coop:_on_trainer_battle()
  local m, box = self.env.mem, self.box
  -- FireRed has no second opponent (symbols.lua lists gTrainerBattleOpponent_B as absent): b = 0, a single trainer
  local opp_b = A.gTrainerBattleOpponent_B
  local req = { a = m.read16(A.gTrainerBattleOpponent_A), b = opp_b and m.read16(opp_b) or 0,
    flags = m.read32(A.gBattleTypeFlags), mode = m.read16(A.sTrainerBattleMode) }
  local d, why, release = pair.decide(req, function(id) return self.save:flag(K.TRAINER_FLAGS_START + id) == 1 end)
  if d and pair.in_scene(req.mode) then d.orig = req end
  local word = d and self:_won_word(req.a) -- only where a pair battle would follow: a script that goes on, or a rematch, does
  -- the Champion beaten together by a player who was still a room below: cut here, the door to the Hall would never open for them, or
  -- (FireRed) the scene would begin again
  local on = word and title.champion_door(title.LEAGUES[K.SB1_FLAGS], self.save:position())
  if word == "wait" and not on then
    local w = self.won_wait
    w.asked = w.asked or self.frame
    if self.frame - w.asked < WON_ASK then return end -- PB_REQ stays: asked again on the next frame
    self:_npc_refused(self.trio and w.who or nil) -- the partner is still with this trainer
  end
  box:set_u8("PB_REQ", 0)
  if on then why, release = "the Champion just beaten together", "continue"
  elseif word then why, release = word == "wait" and "the partner is still with them" or "just beaten together", true end
  if release == "continue" then
    self.env.log(string.format("trainer battle %d: none, the script goes on (%s)", req.a, why))
    self.pb_continue = true
  elseif release then
    -- the rival already defeated together: in the partner's game the rival is still on the map until it reloads
    self.env.log(string.format("trainer battle %d: none (%s)", req.a, why))
    self.pb_release = true
  elseif d and self:_all_in_hall() then
    self.env.log(string.format("trainer battle %d: the original (the partner is in the Hall of Fame)", req.a))
    self.pb_fallback = true
  elseif d and self.ls_solo then -- a scene played alone: the partner's game holds its own script and would refuse for ten seconds
    self.env.log(string.format("trainer battle %d: the original (the partner waits for this player's choice)", req.a))
    self.pb_fallback = true
  elseif d and self:_partner_ok() and (not self.free or self.real_gate == 0) and not self:_none_to_pair() then
    -- (free mode, far away: the original, alone; with nothing that can fight, no pair battle is asked for, lib/coop_ko.lua)
    if self:_bpk_ready() and not self:_trio_pinned() then -- three together: the card decides who fights (also in split play)
      self:_bpk_open(d)
      return
    end
    -- a trio: the pair battle is with a seat that can play now (split play: the other one together; 3 each)
    if self.trio and not self:_trio_pinned() then self.ally = self:_trio_party_nearest() or self.ally end
    d.role, d.tries = 1, 0
    self.env.log(string.format("trainer battle %d: pair battle with %d%s", d.a, d.b,
      d.split and " (the rival's party split with the small rival)" or d.lone and " (alone)" or ""))
    self:_ask_pair(d)
  else
    self.env.log(string.format("trainer battle %d: the original (%s)", req.a, why or "no partner"))
    self.pb_fallback = true
  end
end

--- A trainer battle skipped (pair.decide "continue"): the script waits after `dotrainerbattle` (BattleSetup_StartTrainerBattle
--- stopped it, the pair hook did not start the battle). It goes on as after a won battle: the encounter music back to the map's
--- (a stand-in in UI_SCRIPT, `fadedefaultbgm; goto <next command>`, the native return's map music) and ScriptContext_Enable.
--- With a step stand-in in use (it never is during a trainer battle) the music stays and only the script goes on.
function Coop:_battle_skip()
  local m = self.env.mem
  local ctx = A.sGlobalScriptContext
  local back = m.read32(ctx + 8)
  if not (self.scene and self.scene.step) then
    local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
    local b = string.pack("<BBI4", story.OP_FADE_DEFAULT_BGM, 0x05, back)
    for k = 1, #b do m.write8(stand + k - 1, b:byte(k)) end
    m.write32(ctx + 8, stand)
  end
  m.write8(A.sGlobalScriptContextStatus, 0)
end

--- The pair battle in progress (or requested) cannot continue: the partner left, is not responding or cancelled it. Nobody is left
--- blocked: Pair:abort undoes the battle in this game and, if this player requested it from a trainer, their script ends without a
--- battle (the trainer is still undefeated and can be talked to again). `tell`: notify the partner ("pc"), if it is still possible.
--- `silent`: no news from them, so they count as gone until something arrives again.
---@param why string
---@param tell? boolean
---@param silent? boolean
---@param note? string the key of the notice that says why (default: only that it was cancelled)
function Coop:_pair_lost(why, tell, silent, note)
  -- no news from them: until something arrives again, as if they were not there (no pair battles or one-time
  -- trainers; otherwise the trainer that sees you on returning to the overworld would request it again and wait another 10 s)
  if silent then self.peer_silent, self.remote = true, nil end
  self.trade:lost()
  local sid = self:_pair_sid()
  local any, wild = false, self.pair:busy() and self.pair.o.wild == true -- a wild Pokémon: whoever found it battles it alone
  if self.pair:abort(why) then any = true end
  if not self:_scene_kept() then self.pair:then_alone() end
  if self.bp and (self.pb_request == nil or self.pb_request.pick) then
    self:_bpk_clear(why, true)
    any = any or self.bp == nil -- a battle that goes on without them keeps its pick: nothing was cancelled
  end
  local r = self.pb_request
  if r then
    self.pb_request, self.pb_retry_at = nil, nil
    if r.role == 1 then
      if r.wild then self.pb_fallback = "wild" -- the wild Pokémon stays, 1v1
      elseif r.orig and not self:_scene_kept() then self.pb_fallback = true
      else self.pb_release = true end
    end
    wild = r.wild == true
    any = true
  end
  if not any then return end
  if not wild then self:_scene_cut() end
  self:dbg("pair battle cancelled: " .. tostring(why))
  self:notify(say(note or "note.pair_cancelled"))
  if tell and self.sock then self:send({ t = "pc", why = why, s = sid }) end
end

--- Every frame: advances the pair battle and handles its end (duel record, prize, notices).
---@return table? r the duel's result when a duel just ended
function Coop:_pump_pair()
  -- The game was started again under a pair battle (a reset): the mailbox is gone, and nothing of that battle may be written
  -- into the save loaded next. Seen here, before the patch is back; the partner is told to cancel theirs.
  if (self.pair:busy() or self.pb_request) and self.box:u32("MAGIC") ~= mailbox.MAGIC then
    self:send({ t = "pc", why = "the game was started again", s = self:_pair_sid() })
    -- a trio's reserve waits for this master's `rb`: nothing of the battle comes back. b = 0: no load drops it
    local o = self.pair.o
    if self.trio and self.pair:busy() and o.pick and o.lend and o.id == 0 and o.lk and o.rs ~= nil and not o.lb_sent then
      o.lb_sent = true
      self:send({ t = "gf", k = "rb", s = o.lk, to = o.rs, x = true, b = 0 })
    end
    self.pair:forget()
    self.pb_request, self.pb_retry_at = nil, nil
    -- the pick closes for the three: a partner whose battle goes on to its end cancels nothing, so nobody else would say it
    if self.bp and self.bp.began then self:_bpk_clear("the game was started again") end
  end
  -- what waited to be written into the game that is gone is dropped too, also with no battle and no request under way
  if self.box:u32("MAGIC") ~= mailbox.MAGIC then
    self.pb_fallback, self.pb_release, self.pb_continue, self.duel_go, self.second = false, false, false, nil, nil
    self.champion_won = nil
    self.snap, self.rbf = nil, nil -- the state kept for a shared scene is the lost game's: loading it would undo the reset
    self.rb_msg, self.rb_off = nil, nil -- and so is the message of a going back, still to be shown
    self.pair.owed = {}
  end
  if self.won_wait then self:_won_tick() end
  if self.champion_won then self:_champion_tick() end
  local free = loader.installed(self.env) and self.box:idle() and not self.pending
  -- an evolution a script's next battle went before: played once the player is free, not before a game a lost battle is about to load
  if self.pair:owes() and not (self.bp or self.bp_mine or self.lend or self.pb_continue or self.pb_release or self.wipe_due)
    and self:_free_for_pair() then
    self.pair:resume()
  end
  local r = self.pair:pump(self.save:overworld(), free)
  self:_duel_hint()
  if self.duel_shown and not (self.pair:busy() and self.pair.o.duel) then self:_duel_unshow() end
  if self.pair:room_stuck() then self:_pair_lost("the game's wireless task did not end (10 s)", true) end
  if self.trio then self:_lend_pump(r) end -- the master sends the reserve its part (or the cancel)
  if r and self.pair.o and self.pair.o.cage then self:_cage_over(r) end
  if r and r.duel and not r.aborted then
    self.last_pair = r
    if self.pair.o.cage then return r end -- nothing of the Final Duel's: no record, no crown
    local p0, w0 = duel.read(self.save)
    local played, wins = duel.record(p0, w0, r.outcome)
    duel.write(self.save, played, wins)
    duel.set_crown(self.save, duel.crown_after(duel.crown(self.save), r.outcome))
    self:notify(say(r.outcome == 1 and "note.duel_won" or r.outcome == 2 and "note.duel_lost" or "note.duel_draw", wins, played))
    return r
  end
  if r and r.aborted then
    self.last_pair = r
    -- cut once the battle was under way: what it spent of the Challenge rules is undone (before that nothing was spent,
    -- and the finder's 1v1 that follows counts)
    if r.at == "starting" or r.at == "battle" then self.challenge:void() end
    if self.trio and self.bp and self.bp.began then self:_bpk_clear("aborted", true) end
    self.env.log("pair battle cancelled (" .. tostring(r.at) .. "): " .. tostring(r.aborted))
    if not (self.pair.o and self.pair.o.wild) then self:_scene_cut() end -- cut without a word of the partner's (Pair:goes_on, too long)
  elseif r then
    self:_scene_goes_on() -- it had ended by itself before the cut arrived
    self.last_pair = r
    self.champion_won = nil -- of a battle before this one
    local who -- a trio: whose script began it
    if self.trio then who = self.bp and self.bp.began and self.bp.ch or self.ally end
    -- of the battle before this one; a trio: not while the seat that began it still reads (this one was with the other)
    if not self.trio or who == (self.won_wait or {}).who or not self:_won_read() then self.won_wait = nil end
    if self.trio then self:_bpk_finished(r) end
    if r.wild and r.outcome == pair.OUTCOME.CAUGHT then
      self.challenge:caught(not (self.pair.o and r.catch_who and r.catch_who ~= 0 and r.catch_who ~= self.pair.o.id + 1))
      if r.rest then self.second = { mon = r.rest, from = self.frame + 30 } end -- 30: the challenge rules see the world first
    end
    if r.outcome == pair.OUTCOME.WON then
      self:_x_won()
      local po = self.pair.o
      if po and not r.wild then self:_champion_beaten(po.a or 0) end
      -- Only the game of the player who talked knows that its trainers are beaten: its own battle may still be cut, and its script gives
      -- the badge. This game marks nothing; until that word comes the same trainers are not battled again,
      -- but for a practice battle: this player asks for one of their own.
      if po and po.role == 0 and not r.wild then
        self:_won_hold({ po.a or 0, po.keep_b and not po.lone and po.b or 0 }, who)
      end
      local foe = (not r.wild and po and po.a) or nil
      self:_run_leader(foe)
      self:_x_note("pair_win", { opponent = foe })
    end
    self:dbg(string.format("pair battle finished (result %d; prize %s; link commands %d sent, %d received)",
      r.outcome, tostring(r.share), r.sent, r.recv))
    if r.outcome == pair.OUTCOME.WON then self:notify(say("note.pair_won"))
    elseif r.outcome == pair.OUTCOME.LOST then self:notify(say("note.pair_lost")) end
  end
end

--- The flag and variable callbacks the story sync writes through.
---@return table
function Coop:_io()
  return {
    write_flag = function(id, v)
      if self.save:flag(id) ~= v then self:_door_note(id) end
      self.save:write_flag(id, v)
    end,
    write_var = function(idx, v)
      if self.save:var(idx) ~= v then self:_door_note() end
      self.save:write_var(idx, v)
    end,
    read_flag = function(id) return self.save:flag(id) end,
    read_var = function(idx) return self.save:var(idx) end,
  }
end

-- Everybody this game plays with is in the room
local function all_here(self) return self.partner_present and (not self.trio or #self:_trio_present() == peers.SEATS - 1) end

--- Reads this game's story against the last scan and sends the partner what this player wrote since.
---@param f string raw flags
---@param v string raw vars
function Coop:_story_scan(f, v)
  local fch, vch = self.sync:scan(f, v)
  self:_league_fell(vch, all_here(self))
  if self.partner_present and (#fch > 0 or #vch > 0) then self:_story_tell(fch, vch) end
end

-- Writes of this game's story as they go to the partner
function Coop:_story_tell(fch, vch)
  if self.trio then self.flags_n = (self.flags_n or 0) + 1 end -- it comes back too: Sync:sent
  local n = self.trio and self.flags_n or nil
  self.sync:sent(n, (self.pings or 0) + 1, fch, vch)
  self.sync:note(fch, vch)
  self:send({ t = "flags", f = fch, v = vch, w = n, echo = n and true }, true)
  self:send({ t = "ping" }) -- in the same packet: its answer says that the relay passed the write on
end

--- Notes a League this game's own write put back to its start (lib/flagsync.lua, Sync:league).
---@param vch table[] the var changes of a scan
---@param told boolean? they go out to everybody
function Coop:_league_fell(vch, told)
  local l = title.LEAGUES[K.SB1_FLAGS]
  for _, c in ipairs(l and vch or {}) do
    if c[1] == l.var then self.sync:league(title.at_start(l, self:_flag_reader(), self:_var_reader()), told) end
  end
end

--- Tells the League's reset nobody was there to be told, as the live write it would have been: before this game's story, so that it is
--- also newer than the partner's. A League begun again since is weighed like any story.
function Coop:_league_tell()
  local l, r = title.LEAGUES[K.SB1_FLAGS], self.sync.fell
  if not (l and r) or r.at or policy.individual or not title.at_start(l, self:_flag_reader(), self:_var_reader()) then return end
  local fch = {}
  for i, id in ipairs(l.flags) do fch[i] = { id, 0 } end
  self.sync:league(true, all_here(self))
  self:_story_tell(fch, { { l.var, 0 } })
  self.env.log("the League was put back to its start with the line down: told now")
end

--- Takes in a live story write of the partner's.
---@param fch table[]
---@param vch table[]
function Coop:_story_take(fch, vch)
  self:_story_write(fch, vch, true)
  self.sync:note(fch, vch) -- as the partner wrote it: an owed mark too
end

--- Applies the partner's pending story state ("state") to this game once a game is loaded, and delivers the HMs and key items
--- it assumes.
function Coop:_apply_state()
  if self.trio then return self:_trio_apply_states() end -- every seat's state in one pass
  local msg = self.pending_state
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not f or not v then return end -- there is no loaded game yet
  self.pending_state = nil
  if self:_peer_goes_back() then return end -- the story of a game it throws away; it sends the loaded one's when it is back
  local theirs = { flags = flagsync.unhex(msg.flags), vars = flagsync.unhex(msg.vars) }
  local as_told = { flags = theirs.flags, vars = theirs.vars }
  if not theirs.flags or not theirs.vars then return end
  if not self.story_apart then self:_story_scan(f, v) end -- written since the last scan: newer than what is merged here
  theirs.flags, theirs.vars = self.sync:settle(nil, theirs.flags, theirs.vars)
  local n = self:_story_join(f, v, { theirs }, function(mine, l) return flagsync.reconcile(mine, l[1], self.is_host) end)
  if not n then return end
  if n > 0 then self:dbg(string.format("story synced (%d changes)", n)); self:notify(say("note.story_synced")) end
  self:_story_compare({ as_told })
end

--- The join merge of a pair and of a trio: the stories are weighed without what each player collects for themselves, and no mark of an item
--- goes in before the item (lib/coop/continue_marks.lua, "The join merge").
---@param f string this game's raw flags
---@param v string and its raw vars
---@param theirs table[] { seat?, flags, vars } raw blocks of each partner
---@param merge fun(mine: table, theirs: table[]): table[]?, table[]? lib/flagsync.lua's
---@return integer? n how many things changed; nil when a story could not be read
---@return integer? wrote how many of them are writes of the story
function Coop:_story_join(f, v, theirs, merge)
  local mine, old = { seat = self.seat, flags = f, vars = v, weighs = self:_with_owed(f) }, self:_reunite_old()
  local fch, vch = merge(marks.apart(mine, theirs, old))
  if not fch then self:notify(say("note.state_bad")); return nil end
  local u = theirs[1].flags
  for i = 2, #theirs do
    local o = theirs[i].flags
    u = u:gsub("()(.)", function(j, c) return string.char(c:byte() | o:byte(j)) end)
  end
  local gives = marks.met(mine, u, fch, vch, old, theirs)
  self.sync:merged(fch, vch)
  for _, g in ipairs(gives) do self:_story_owes(g) end
  -- the union would give this game "received" flags of HMs and key items it never got (the partner got them while apart, as in a
  -- reunite): the items too, or the story would be stuck (default)
  local items = #fch + #vch > 0 and self:_story_items(f, u, fch) or 0
  local wrote = self:_story_write(fch, vch)
  self:_givers_gone()
  return #gives + items + wrote, wrote
end

--- After a merge: a partner whose story, as it told it, is not the one this game ended with may not know this one: a merge is not told
--- live, the story it was told may be older than this game's merge with a third player's, and a write may have gone by on the way. So
--- this game tells its own. Two games that agree stay silent. With two players one answer is enough; with three, flagsync.AGAIN sees
--- to it that they come to agree. An older build may never: the count, TELL_AGAIN times after a story told for a reason of its own
--- (coop.lua, "state"), ends it whatever the others do.
---@param told table[] { flags, vars } raw strings, as they came
---@param changed boolean? three players: the merge changed this game, and what it told before is no longer its story
function Coop:_story_compare(told, changed)
  if self.must_reload or self.state_due or (self.told_again or M.TELL_AGAIN) >= M.TELL_AGAIN then return end
  local f, v = self.save:flags_raw(), self.save:vars_raw()
  if not f or not v then return end
  local mine = { flags = self:_with_owed(f), vars = v }
  for _, t in ipairs(told) do
    local m, l = marks.apart(mine, { t }, self:_reunite_old()) -- what each player collects for themselves is no difference
    if changed or flagsync.differ(m, l[1]) then self.state_due, self.tell_again = true, true; return end
  end
end

--- The items a story this game now continues assumes and it lacks (lib/reunite.lua), through the delivery queue. Their marks are taken
--- out of `fch` and go in with them (lib/coop/starters.lua, "What the story owes").
---@param mine_flags any this game's raw flags
---@param theirs_flags any the partner's raw flags
---@param fch table[] the merge's flag changes, not applied yet
---@return integer n how many items it lacks
function Coop:_story_items(mine_flags, theirs_flags, fch)
  local list, marks = reunite.gifts(mine_flags, theirs_flags)
  local at, set, out = {}, {}, {}
  for j, c in ipairs(fch) do if c[2] == 1 then at[c[1]], set[c[1]] = j, true end end
  for j, i in ipairs(list) do
    local mark = marks[j]
    if not (mark and at[mark]) then self:_story_gift(i) -- a flag that says more than "received" goes in by itself
    elseif self:_owed(mark, set, true) then out[at[mark]] = true end
  end
  for j = #fch, 1, -1 do if out[j] then table.remove(fch, j) end end
  return #list
end
