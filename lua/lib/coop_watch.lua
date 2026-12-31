-- SPDX-License-Identifier: GPL-3.0-or-later

-- Watching the partner's battle (lib/watch.lua holds the rules).
--   The fighter: a game in a solo battle (the `bz` kind "battle", held 10 frames: never a pair battle, a trade or a shared scene) reads its
--     two lead Pokémon, the battle text and the outcome every few frames and broadcasts `bs` on change; with `own_watchable` off it says
--     only `bs {k = "no"}`. The summary reads nothing from the viewer: only the screen (below) tells the fighter it is watched.
--   The viewer: `bs` is kept per seat (sanitized). A press of A on a partner whose `bz` is "battle" offers Watch (lib/trade.lua) when that seat
--     sent `bs`; Watch sets self.watching (a seat) and the status line's `watch` feeds the portal's panel; `coop.watch_stop()` closes it.
--   The screen (two players only; docs/settings.md `own_screen`, off): while the panel is open on a live battle the viewer asks `wv
--     {on = true}` every ASK frames; the fighter's game answers `wo {k = "on"|"no"}` and, while a request is younger than WAIT frames and its
--     battle lasts, the status line's `screen` tells its app to publish the picture on the relay's viewer channel. Scripts never carry
--     the picture. `coop.screen_stop()` (the fighter's Stop) holds until that battle ends, asked or not. One picture at a time: a game
--     that shows its screen does not ask for the other's, and when both ask at once the guest shows its own. A request belongs to the
--     partner who made it: it goes when they leave. An older game answers nothing and the panel stays as it is.
local watch = require("lib.watch")
local peers = require("lib.peers")
local strings = require("lib.strings")
local trade = require("lib.trade")
local tune = require("lib.tune")
local clip = require("lib.logline").clip
local A = require("data.symbols").addr
local K = require("data.symbols").const

-- frames at normal speed (never the clock, which can be set back): the viewer's repeat of `wv`, and how long the fighter goes on without one
local ASK, WAIT = 120, 360

return function(Coop, D)
  local _ = D

  -- one frame of this game in frames at normal speed: a fast-forwarded game runs through more of them in the same time
  local function step(c)
    local x = c.x
    return x and x.ff and 1 / (x.fm or x.o.ff) or 1
  end

  --- The seat a press of A reached: the partner of a pair, the ghost's seat in a trio (the same rule as Coop:_peer_busy).
  ---@return integer
  function Coop:_watch_seat()
    local seat = self.is_host and 1 or peers.HOST_SEAT
    if self.trio and self.peers and self.seat then seat = self:_trio_counterpart() end
    return seat
  end

  --- Marks the watch view as changed (the status key moves).
  function Coop:_watch_bump() self.watch_rev = (self.watch_rev or 0) + 1 end

  -- Two languages: a name travels only when this player chose it (lib/obs.lua O:chosen_name), and the foe's never is one; the
  -- receiver writes the species' name of its own game where none comes
  function Coop:_bs_own_names(leads)
    if leads[2] then leads[2].n = nil end
    local mine = leads[1]
    if not mine then return end
    local joined = self.pair:joined()
    local raw = watch.party_mon(self.env.mem, A, K, joined and joined[1] or 0)
    local same = raw and clip(trade.untext(raw:sub(9, 18)), watch.MAX_NAME) == mine.n
    if not (same and self:_x_names():chosen_name(raw)) then mine.n = nil end
  end

  --- Takes the other language's words out of a kept `bs` and writes this game's: no battle lines, and the species' name for the foe
  --- and for a battler that came without one.
  ---@param snap table from `watch.sanitize`
  ---@param all? boolean replace every name: it was told before this game knew of the other language
  function Coop:_bs_foreign(snap, all)
    snap.tx = {}
    for _, row in ipairs(snap.m) do
      if all or row.b == 1 or row.n == "" then row.n = clip(self:_x_names():species_text(row.s), watch.MAX_NAME) end
    end
  end

  --- The fighter's side, once a frame (cheap: it returns at once outside a poll frame): sends `bs` when the battle snapshot changes.
  function Coop:_bs_tick()
    self:_screen_tick()
    if self.frame % watch.POLL ~= 0 then return end
    local sent = self.bs_sent
    if self.bz_sent ~= "battle" then
      if sent and sent.k == "no" then self:send({ t = "bs", k = "off" }) end
      self.bs_sent, self.bs_log, self.bs_o0, self.bs_outcome, self.bs_at = nil, nil, nil, nil, nil
      return
    end
    if not (A.gBattleMons and A.gDisplayedStringBattle and A.gBattleOutcome) then return end -- a game without the symbols has no feed
    if self:_rules().own_watchable == false then
      if not (sent and sent.k == "no") then
        self.bs_sent = { k = "no" }
        self:send({ t = "bs", k = "no" })
      end
      return
    end
    local mem = self.env.mem
    self.bs_log = self.bs_log or {}
    watch.push(self.bs_log, watch.shown(mem, A))
    local o = mem.read8(A.gBattleOutcome)
    if o == 0 then self.bs_o0 = true -- only an outcome set after the engine cleared it counts: the last battle's is not this one's
    elseif self.bs_o0 then self.bs_outcome = o end
    local leads = watch.leads(mem, A, K, self.pair:joined())
    if self.two_languages then self:_bs_own_names(leads) end
    local msg = watch.message(leads, self.bs_log, self.bs_outcome, self.two_languages)
    if watch.same(msg, sent) or (self.bs_at and self.frame - self.bs_at < watch.MIN_GAP) then return end
    self.bs_sent, self.bs_at = msg, self.frame
    self:send(msg)
  end

  --- A partner's `bs` (battle snapshot): kept per seat once sanitized.
  ---@param msg table
  ---@param from? integer the sender's seat (a trio)
  function Coop:_on_bs(msg, from)
    local seat = from or (self.is_host and 1 or peers.HOST_SEAT)
    local snap = watch.sanitize(msg)
    if not snap then return end
    if self.two_languages then self:_bs_foreign(snap) end
    self.bs_peer = self.bs_peer or {}
    self.bs_peer[seat] = snap
    if self.watching == seat then self:_watch_bump() end
  end

  --- What a press of A on the busy partner may offer (lib/trade.lua): "yes" Watch, "no" they refuse, nil nothing (no `bs` came: an older build).
  ---@return string?
  function Coop:_watch_offer()
    local snap = self.bs_peer and self.bs_peer[self:_watch_seat()]
    if not snap then return nil end
    return snap.k == "no" and "no" or snap.k == "on" and "yes" or nil
  end

  --- Opens the watch panel on the seat that was pressed (the "Watch" answer).
  function Coop:_watch_open()
    self.watching = self:_watch_seat()
    self:_watch_bump()
  end

  --- coop.watch_stop(): the portal's panel was closed.
  function Coop:watch_stop()
    if self.watching then self.watching = nil; self:_watch_bump() end
  end

  --- The status line's `watch` (docs/protocol.md), nil when no panel is open.
  ---@return table?
  function Coop:watch_view()
    local seat = self.watching
    if seat and not (self.in_room and self.partner_present) then self.watching = nil; seat = nil end -- they left: the panel goes
    if not seat then return nil end
    local live = self.bz_peer and self.bz_peer[seat] == "battle"
    -- a trio: the watched seat's number (the exchange's ally, and _partner_name with it, may change meanwhile)
    local who = self.trio and string.format(strings.get("note.player"), seat + 1) or self:_partner_name()
    return watch.view(who, self.bs_peer and self.bs_peer[seat], live == true)
  end

  --- Whether this game's battle is on: the engine's own bit, because `bz` goes on saying "battle" for ten frames more.
  ---@return boolean
  function Coop:_screen_battle()
    return self.bz_sent == "battle" and (self.env.mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT) ~= 0
  end

  --- The partner went, or another one came (coop/messages.lua): what was asked and answered was between these two. A Stop holds.
  function Coop:_screen_drop()
    self.sv_viewer, self.sv_told, self.sv_asked, self.sv_answer = nil, nil, nil, nil
    self:watch_stop()
  end

  -- Who sharing the screen was switched on for. The relay names whoever holds the other seat (`pid`, made from the seat's secret): the same
  -- one after a reconnection with that secret, another one for anybody else and in every other room. "?" is a partner nobody can tell apart.
  local NOBODY_KNOWN = "?"

  --- The player switched it on or off (Coop:set_rule): on holds for the partner who is here. With nobody there it holds for the one
  --- who was (known by their secret) and for nobody new: a newcomer finds it off, and the player is asked to switch it on again.
  function Coop:_screen_chosen()
    local who = self.peer_id
    if self.partner_present then who = who or NOBODY_KNOWN end
    self.sv_for = not self.trio and who or nil
    self.rules_rev = self.rules_rev + 1
  end

  --- coop.client:screen_for(id): whom it was on for when the portal last played ("" = nobody: it was switched on with no partner there).
  ---@param id string
  function Coop:screen_for(id)
    self.sv_for = id ~= "" and id or nil
    self.rules_rev = self.rules_rev + 1
    if self.in_room and self.partner_present then self:_screen_meets(self.peer_id) end
  end

  --- Somebody is in the other seat: this game's screen is not shown to anybody but whom it was switched on for.
  ---@param id any the relay's `pid`
  function Coop:_screen_meets(id)
    self.peer_id = type(id) == "string" and id:match("^%x+$") or nil
    if self.trio or self:_rules().own_screen ~= true then return end
    if self.peer_id == nil or self.sv_for ~= self.peer_id then
      self.sv_for = nil
      self.extras:set_rule("own_screen", false)
      self:_refuse({ k = "own_screen", v = false, code = "new_partner" }) -- the portal switches its own off and says why
    end
  end

  --- Whether the partner may be shown this screen now.
  ---@return boolean
  function Coop:_screen_allowed()
    local r = self:_rules()
    return r.own_screen == true and r.own_watchable ~= false and not self.sv_stopped
  end

  --- The viewer's side: asks while the panel is open on the partner's live battle, and says when it no longer is. Not while its own
  --- screen is being shown: the panel keeps the summary.
  function Coop:_screen_ask()
    local seat = self.watching
    local want = seat and not self.sv_viewer and not self.trio and self.in_room and self.partner_present and self.bz_peer and self.bz_peer[seat] == "battle"
    if not want then
      if self.sv_asked and self.in_room and self.partner_present then self:send({ t = "wv", on = false }) end
      self.sv_asked, self.sv_answer = nil, nil
      return
    end
    if self.sv_answer == "no" then return end -- until the panel or the battle is another one
    if self.sv_asked then self.sv_asked = self.sv_asked + step(self) end -- frames since the last one
    if self.sv_asked and self.sv_asked < ASK then return end
    self.sv_asked = 0
    self:send({ t = "wv", on = true })
  end

  --- The fighter's side: a request lapses, a permission taken back ends it, and Stop is forgotten once the battle is over.
  function Coop:_screen_serve()
    local fights = self:_screen_battle()
    if self.sv_stopped and not fights and self.bz_sent ~= "battle"
      and (self.env.mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT) == 0 then self.sv_stopped = nil end
    if not fights or self.trio or not (self.in_room and self.partner_present) then
      self.sv_viewer, self.sv_told = nil, nil
    elseif self.sv_viewer then
      self.sv_viewer = self.sv_viewer + step(self) -- frames since the last request
      if self.sv_viewer >= WAIT then
        self.sv_viewer, self.sv_told = nil, nil
      elseif not self:_screen_allowed() then
        self.sv_viewer, self.sv_told = nil, "no"
        self:send({ t = "wo", k = "no" })
      end
    end
  end

  --- Once a frame: both sides, and the status key when the status line's `screen` changed.
  function Coop:_screen_tick()
    self:_screen_ask()
    self:_screen_serve()
    local v = self:screen_view()
    local sig = v and (v.role .. v.seat .. (v.vk or "") .. (v.to or "")) or ""
    if sig ~= (self.sv_sig or "") then
      self.sv_sig = sig
      self:_watch_bump()
    end
  end

  --- A partner's `wv`: asks (on = true) or no longer asks to see this screen. A game out of a solo battle of its own says nothing
  --- (the viewer asks again); however often it is asked, each answer is told once.
  ---@param msg table
  function Coop:_on_wv(msg)
    if self.trio then return end
    if msg.on == false then self.sv_viewer, self.sv_told = nil, nil return end
    if msg.on ~= true then return end
    if not self:_screen_allowed() then
      self.sv_viewer = nil
      if self.sv_told ~= "no" then self.sv_told = "no"; self:send({ t = "wo", k = "no" }) end
      return
    end
    if not self:_screen_battle() then return end
    if self.is_host and self.sv_asked and self.sv_answer ~= "no" then return end -- both asked: the guest shows its screen
    self.sv_viewer = 0
    if self.sv_told ~= "on" then self.sv_told = "on"; self:send({ t = "wo", k = "on" }) end
  end

  --- The fighter's `wo`: whether the picture comes.
  ---@param msg table
  function Coop:_on_wo(msg)
    if not self.sv_asked or (msg.k ~= "on" and msg.k ~= "no") then return end
    self.sv_answer = msg.k
  end

  --- The status line's `screen` (two players): {role = "pub"|"view", seat = whose picture, vk = this seat's viewer secret, who =
  --- the watcher's name (pub), to = the relay's `pid` of whom it is published for (pub)}, nil when no picture is to travel.
  ---@return table?
  function Coop:screen_view()
    if self.trio or not (self.in_room and self.partner_present) then return nil end
    if self.sv_viewer and self:_screen_battle() then
      return { role = "pub", seat = self.is_host and 0 or 1, vk = self.view_key, who = self:_partner_name(), to = self.peer_id }
    end
    local seat = self.watching
    if seat and self.sv_answer == "on" and self.bz_peer and self.bz_peer[seat] == "battle" then
      return { role = "view", seat = seat, vk = self.view_key }
    end
    return nil
  end

  --- coop.screen_stop(): the fighter's Stop. It works at once and holds until this battle ends, also when the watcher took the
  --- request back just before: the notice outlives the picture, so a press may come while nothing is asked.
  function Coop:screen_stop()
    if not (self.sv_viewer or self:_screen_battle()) then return end
    self.sv_stopped = true
    if self.sv_viewer then
      self.sv_viewer, self.sv_told = nil, "no"
      self:send({ t = "wo", k = "no" })
    end
    self:_screen_tick()
  end

  --- The status key: it moves with the view.
  ---@return integer
  function Coop:watch_key()
    return (self.watch_rev or 0) * 4 + (self.watching and 1 or 0) + (self.watching and self.in_room and self.partner_present and 2 or 0)
  end
end
