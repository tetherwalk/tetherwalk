-- SPDX-License-Identifier: GPL-3.0-or-later

-- Watching the partner's battle (lib/watch.lua holds the rules).
--   The fighter: a game in a solo battle (the `bz` kind "battle", held 10 frames: never a pair battle, a trade or a shared scene) reads its
--     two lead Pokémon, the battle text and the outcome every few frames and broadcasts `bs` on change; with `own_watchable` off it says
--     only `bs {k = "no"}`. Nothing reads the viewer's side of the battle: the fighter's game is not told who watches.
--   The viewer: `bs` is kept per seat (sanitized). A press of A on a partner whose `bz` is "battle" offers Watch (lib/trade.lua) when that seat
--     sent `bs`; Watch sets self.watching (a seat) and the status line's `watch` feeds the portal's panel; `coop.watch_stop()` closes it.
local watch = require("lib.watch")
local peers = require("lib.peers")
local strings = require("lib.strings")
local A = require("data.symbols").addr
local K = require("data.symbols").const

return function(Coop, D)
  local _ = D

  --- The seat a press of A reached: the partner of a pair, the ghost's seat in a trio (the same rule as Coop:_peer_busy).
  ---@return integer
  function Coop:_watch_seat()
    local seat = self.is_host and 1 or peers.HOST_SEAT
    if self.trio and self.peers and self.seat then seat = self:_trio_counterpart() end
    return seat
  end

  --- Marks the watch view as changed (the status key moves).
  function Coop:_watch_bump() self.watch_rev = (self.watch_rev or 0) + 1 end

  --- The fighter's side, once a frame (cheap: it returns at once outside a poll frame): sends `bs` when the battle snapshot changes.
  function Coop:_bs_tick()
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
    local msg = watch.message(watch.leads(mem, A, K, self.pair:joined()), self.bs_log, self.bs_outcome)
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

  --- The status key: it moves with the view.
  ---@return integer
  function Coop:watch_key()
    return (self.watch_rev or 0) * 4 + (self.watching and 1 or 0) + (self.watching and self.in_room and self.partner_present and 2 or 0)
  end
end
