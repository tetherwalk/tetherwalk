-- SPDX-License-Identifier: GPL-3.0-or-later

-- The story sweep (pure rules): the starters, the exclusive pick and the per-player step barrier.
-- Starters: 0 Treecko, 1 Torchic, 2 Mudkip. The game gives the rival starter (VAR_STARTER_MON + 1) % 3 (pret: the rival's
-- trainer ids are named after the player's starter), so each game writes the value that gives the rival the third one, and
-- flag SETTLED marks it (that value is no longer the player's own pick).
-- Birch's bag is a shared scene: both players open the choice at the same time, the
-- first to confirm a ball takes it (the host arbitrates the claims), the other picks from the two left.
local M = {}
M.SETTLED_FLAG = 0x20         -- FLAG_UNUSED_0x020: not synced (policy 0), so it is per player

--- The rival's starter when the players picked `a` and `b`. The same pick gives the rival the next one, as the original game would.
---@param a integer starter 0-2 (0 Treecko, 1 Torchic, 2 Mudkip)
---@param b integer starter 0-2
---@return integer
function M.rival_of(a, b)
  if a == b then return (a + 1) % 3 end
  return 3 - a - b
end

--- The ball neither player took (`a` ~= `b`). The rival takes the third ball in both games. A "line" R (0-2) is what the rival's scripts read instead of VAR_STARTER_MON: his ball is (R + 2) % 3, so to give him ball t the line is (t + 1) % 3. VAR_COOP_RIVAL keeps R + 1 (0 = no line: the vanilla one).
---@param a integer
---@param b integer
---@return integer
function M.third(a, b) return 3 - a - b end -- the ball neither player took (a ~= b)
--- The rival line for a rival ball `t` (see `M.ball_of_line`).
---@param t integer
---@return integer
function M.line_of(t) return (t + 1) % 3 end
--- The rival ball for a rival line `r` (see `M.line_of`).
---@param r integer
---@return integer
function M.ball_of_line(r) return (r + 2) % 3 end

--- The rival line this game uses. The partner's line wins (a game that already decided), then both balls, then this ball alone (the partner is not there yet).
---@param a integer own ball
---@param b integer? the partner's ball (nil = unknown)
---@param l integer? the partner's line (nil = none yet)
---@return integer line
function M.decide_line(a, b, l)
  if l ~= nil and l ~= a then return M.line_of(l) end
  if b ~= nil and b ~= a then return M.line_of(M.third(a, b)) end
  return M.line_of((a + 2) % 3)
end

--- The host-first gate: the ball root the guest stands at, held while the host has not given its starter.
---@param done integer the lab var
---@param gate_value integer the lab var's value of the choosing phase
---@param peer_sc table? the host's "sc" record
---@param pc integer the script pointer
---@param roots table set of ball root addresses
---@return integer? root the held root, nil when the gate does not hold
function M.gate_holds(done, gate_value, peer_sc, pc, roots)
  if done ~= gate_value or (peer_sc and peer_sc.p ~= nil) then return nil end
  for a in pairs(roots) do
    if pc >= a and pc < a + 2 then return a end
  end
  return nil
end

--- VAR_STARTER_MON value that gives the rival starter `c`.
---@param c integer rival starter
---@return integer
function M.var_for(c) return (c + 2) % 3 end
--- The rival starter for a VAR_STARTER_MON value.
---@param v integer
---@return integer
function M.rival_of_var(v) return (v + 1) % 3 end

--- The rival starter to adopt once a pick is known.
---@param me table { p = own pick (not settled), r = the rival's starter (settled) }
---@param peer table? the partner's record, same shape
---@return integer? rival nil when it cannot be decided yet
function M.settle(me, peer)
  if me.r or me.p == nil or not peer then return nil end
  if peer.r then return peer.r end
  if peer.p then return M.rival_of(peer.p, me.p) end
  return nil
end

-- ---- the exclusive pick: claims, the host's table ------------------------------------------------------------------
-- claims = { h = the host's claimed pick or nil, g = the guest's }. A claim is made when a player's A on a ball opens the
-- game's "Do you choose this one?" confirm, released when they back out with B, final once confirmed. First come, first
-- served: the host's table is the one truth (the host's own request, made in its own frame, wins a same-frame tie).

--- The host takes `who`'s request for pick `p`. A claim is made when a player's A on a ball opens the game's "Do you choose this one?" confirm, released when they back out with B and final once confirmed. First come, first served: the host's table is the one truth, and the host's own request, made in its own frame, wins a same-frame tie.
---@param claims table { h = the host's claimed pick or nil, g = the guest's }
---@param who string "h" or "g"
---@param p integer? the pick; nil releases the claim
---@return boolean granted true when granted (or released)
function M.claim(claims, who, p)
  local other = who == "h" and "g" or "h"
  if p == nil then claims[who] = nil; return true end
  if claims[other] == p then return false end
  claims[who] = p
  return true
end

-- The exclusive pick's screen (pret names, looked up per ROM): its main callback, the task that moves the cursor over the balls
-- (data[0] = the ball) and the task of the "Do you choose this one?" yes/no (the same task slot, data[0] kept).
M.PICK = { screen = "CB2_StarterChoose", choose = "Task_HandleStarterChooseInput", confirm = "Task_HandleConfirmStarterInput" }

--- The mailbox values for a player at the starter screen.
---@param mine integer? this player's claimed pick
---@param granted boolean the host granted it
---@param other integer|integer[]|nil the partner's claim or pick (a trio passes the list of the two others' balls)
---@param confirm table? { sel, yes } when the confirm is open (yes = its cursor is on YES)
---@param on integer? the ball the cursor is on while choosing, given only on a screen whose choosing task the stub cannot read; A on the partner's ball is then refused with refuse = 2
---@return integer taken mask of the balls the others hold (bit n = ball n; A on one is refused with the native failure sound)
---@return integer refuse for the confirm's YES: 0 = goes through, 1 = held (the claim is not granted yet), 2 = refused (the partner has it)
function M.pick_box(mine, granted, other, confirm, on)
  local held = {}
  if type(other) == "table" then for _, b in pairs(other) do held[b] = true end elseif other then held[other] = true end
  local taken = 0
  for b in pairs(held) do if b < 8 then taken = taken | (1 << b) end end
  local refuse = 0
  if confirm and confirm.yes then
    if held[confirm.sel] then refuse = 2
    elseif not (mine == confirm.sel and granted) then refuse = 1 end
  elseif on ~= nil and held[on] then
    refuse = 2
  end
  return taken, refuse
end

-- ---- the per-player step barrier ---------------------------------------------
-- A shared scene hands each player a screen only they can use (the starter choice with the first battle, the wall clock). Both
-- games run it at the same time; the first one back parks its script on a stand-in and waits for the partner's game to be back
-- from the same step. STEPS: the screen's main callbacks (pret names, looked up per ROM) and the wait text's key.
M.STEPS = {
  { cb2 = { "CB2_ChooseStarter", "CB2_StarterChoose" }, text = "story.wait_choice" },
  { cb2 = { "CB2_StartWallClock", "CB2_WallClock", "CB2_ViewWallClock" }, text = "story.wait_clock" },
  -- a battle the scene's script starts (a wild Pokemon of the scene, the tutorial): each player fights it in their own game
  -- (a pair battle, a trainer battle and a battle with the partner are the pair engine's, not a step; Coop:_step_kind)
  { cb2 = { "BattleMainCB2" }, text = "story.wait_battle", battle = true },
  -- the end of the story: the Hall of Fame's `special GameClear` records each game's own
  -- team, saves, rolls the credits and resets; it never comes back to the script. So this step is taken BEFORE the special
  -- (`special` = its pret name): the script waits in the command before it (the fade), the first game there parks, and both
  -- games run their own GameClear together; after the reset both are at the title, still in the room
  { special = "GameClear", text = "story.wait_clear" },
}
M.OP_SPECIAL = 0x25 -- the script command `special <halfword index into gSpecials>` (pret data/script_cmd_table.inc)
M.OP_FADE_DEFAULT_BGM = 0x35 -- `fadedefaultbgm`: the map's own music again (Overworld_ChangeMusicToDefault)
M.BATTLE_TRAINER = 0x8 -- BATTLE_TYPE_TRAINER in gBattleTypeFlags (pret constants/battle.h)

--- True when the partner's game is back from step `n` of scene `s`, or the partner is gone for good.
---@param s any scene key
---@param n integer step number
---@param peer table { [scene] = highest step the partner finished }
---@param lost integer? frames without the partner
---@param grace integer how long a scene waits
---@return boolean
function M.step_release(s, n, peer, lost, grace)
  if (peer[s] or 0) >= n then return true end
  return lost ~= nil and lost >= grace
end

--- A trio: true when every seat in `seats` (the present ones that play with this game) finished step `n` of scene `s`. A seat that is gone is no longer in `seats`: a drop releases the others. With nobody left, the same grace as a duo's lost partner.
---@param s any scene key
---@param n integer step number
---@param seats integer[] the present seats
---@param got table got[seat][s] = highest step that seat finished
---@param lost integer? frames without anyone
---@param grace integer how long a scene waits
---@return boolean
function M.step_release_seats(s, n, seats, got, lost, grace)
  if #seats == 0 then return lost ~= nil and lost >= grace end
  for _, f in ipairs(seats) do
    if ((got[f] or {})[s] or 0) < n then return false end
  end
  return true
end

-- ---- the starter for three ----------------------------------------------------
-- Seats 0 (the host) and 1 take two of Birch's/Oak's three balls, first come first served, the host's table the one truth, as a duo.
-- The rival keeps the duo rule (the third ball, whatever the room's size). Seat 2 takes that same left-over ball slot, but its player
-- sites give a FOURTH species chosen on a card, so the fourth Pokemon of the room is never a copy of the rival's. A duo never comes here.
-- claims = { [seat] = ball }. A table of two seats is a duo's and the rules above never apply to it.

--- A pick of fewer things than players (FireRed's two fossils, the dojo's two Pokémon): nothing is left over for the third. Seats 0
--- and 1 take one each, as two players do, in any order; seat 2 takes the one it wants of the two and holds it from nobody.
---@param n integer? how many things the pick has (nil = the three starters)
---@return boolean
function M.trio_short(n) return n ~= nil and n < 3 end

--- The host takes seat `who`'s request for ball `p`. A ball one seat holds is refused to the others, and the left-over seat (2) can hold nothing but the left-over ball.
---@param claims table { [seat] = ball }
---@param who integer seat 0-2
---@param p integer? the ball; nil releases the claim
---@param n integer? as in `M.trio_others`
---@return boolean granted true when granted (or released)
function M.trio_claim(claims, who, p, n)
  if p == nil then claims[who] = nil; return true end
  for _, b in ipairs(M.trio_others(claims, who, n)) do
    if b == p then return false end
  end
  if who == 2 and not M.trio_short(n) then
    local t = M.trio_leftover(claims)
    if t == nil or p ~= t then return false end
  end
  claims[who] = p
  return true
end

--- The ball seats 0 and 1 leave (the rival's, and seat 2's slot).
---@param claims table { [seat] = ball }
---@return integer? ball nil until both seats hold one
function M.trio_leftover(claims)
  local a, b = claims[0], claims[1]
  if a == nil or b == nil then return nil end
  return M.rival_of(a, b) -- the same ball twice (two games that chose apart): the rival's rule for it, so that seat 2 always has one
end

--- The balls the other seats hold, seen from `seat`, as `M.pick_box`'s `other` list.
---@param claims table { [seat] = ball }
---@param seat integer
---@param n integer? how many things the pick has (nil = three)
---@return integer[]
function M.trio_others(claims, seat, n)
  local out = {}
  if seat == 2 and M.trio_short(n) then return out end
  for s = 0, M.trio_short(n) and 1 or 2 do
    if s ~= seat and claims[s] ~= nil then out[#out + 1] = claims[s] end
  end
  return out
end

--- True while the seat's confirm must wait (`pick_box` refuse = 1): seat 2 until seats 0 and 1 hold their balls, seat 1 until seat 0 holds its own (host first).
---@param claims table { [seat] = ball }
---@param seat integer
---@param n integer? as in `M.trio_others`
---@return boolean
function M.trio_waits(claims, seat, n)
  if M.trio_short(n) then return false end
  if seat == 1 then return claims[0] == nil end
  if seat == 2 then return M.trio_leftover(claims) == nil end
  return false
end

--- The three games' pick box for one seat: `M.pick_box` over the two other seats' balls. A confirm that the order holds stays silent (refuse 1) even when the ball is free.
---@param claims table { [seat] = ball }
---@param seat integer
---@param granted boolean
---@param confirm table? see `M.pick_box`
---@param on integer? see `M.pick_box`
---@param n integer? as in `M.trio_others`
---@return integer taken
---@return integer refuse
function M.trio_pick_box(claims, seat, granted, confirm, on, n)
  local mine = claims[seat]
  local taken, refuse = M.pick_box(mine, granted, M.trio_others(claims, seat, n), confirm, on)
  if seat == 2 and not M.trio_short(n) then
    -- only the left-over ball can be seat 2's: every other one is shown as taken once it is known
    local t = M.trio_leftover(claims)
    if t ~= nil then
      taken = 7 & ~(1 << t)
      if confirm and confirm.yes then refuse = confirm.sel ~= t and 2 or (granted and 0 or 1) end
    end
  end
  if confirm and confirm.yes and refuse == 0 and M.trio_waits(claims, seat, n) then refuse = 1 end
  return taken, refuse
end

--- The rival's starter for three players: the rival takes the ball seats 0 and 1 took, in all three games. A seat that settled already wins.
---@param me table this game's starters, `M.settle`'s { p } or { r }
---@param scs table scs[seat] = another seat's "sc" record
---@param seat integer this game's seat
---@return integer? rival nil until seats 0 and 1 are known
function M.trio_settle(me, scs, seat)
  if me.r or me.p == nil then return nil end
  for _, sc in pairs(scs) do if sc and sc.r then return sc.r end end
  local p = { [seat] = me.p }
  for s, sc in pairs(scs) do if sc and sc.p and s ~= seat then p[s] = sc.p end end
  if p[0] == nil or p[1] == nil then return nil end
  return M.rival_of(p[0], p[1])
end

--- The rival line for three players. The rival takes `third(b0, b1)` in all three games; seat 2's own ball is that same one, so a line on seat 2's ball is the right one there (the duo's `decide_line` would drop it). With unknown balls the duo's rule applies on this ball alone.
---@param seat integer
---@param a integer this seat's own ball
---@param balls table balls[0] and balls[1] as known (nil = not yet)
---@param l integer? a line another game holds already
---@return integer line
function M.trio_line(seat, a, balls, l)
  if l ~= nil and (seat == 2 or l ~= a) then return M.line_of(l) end
  local b0, b1 = balls[0], balls[1]
  if seat == 0 then b0 = a elseif seat == 1 then b1 = a end
  if b0 ~= nil and b1 ~= nil then return M.line_of(M.rival_of(b0, b1)) end
  if seat == 2 then return M.line_of(a) end
  return M.line_of((a + 2) % 3)
end

--- The host-first gate for three: seat 1 goes to the balls once seat 0 has its starter, seat 2 once seats 0 and 1 have theirs.
---@param seat integer
---@param scs table scs[seat] = that seat's "sc" record
---@return boolean open true when this seat may pick now
function M.trio_gate_open(seat, scs)
  local function has(s) return scs[s] ~= nil and scs[s].p ~= nil end
  if seat == 1 then return has(0) end
  if seat == 2 then return has(0) and has(1) end
  return true
end

-- The fourth starters the card offers, by family (fixed per family). `name` is for the reader (the card shows the ROM's own name), `id` the species by the ROM's
-- numbering: pret's internal ids (Emerald: Hoenn's species are numbered after Johto's gap), or the national numbers (FireRed/LeafGreen
-- and every expansion build).
M.FOURTH_PICK = "fourth.pick" -- the third player's card header
M.FOURTH = {
  frlg = {
    { name = "pikachu", id = 25 }, { name = "eevee", id = 133 }, { name = "mankey", id = 56 },
  },
  -- Radical Red's lab gives the Johto trio by default, so the Kanto species repeat none of them; Eevee leads (the default row),
  -- Pikachu and Mankey follow
  rr41 = {
    { name = "eevee", id = 133 }, { name = "pikachu", id = 25 }, { name = "mankey", id = 56 },
  },
  emerald = {
    { name = "ralts", id = 392 }, { name = "plusle", id = 353 }, { name = "zigzagoon", id = 288 },
  },
  expansion = {
    { name = "ralts", id = 280 }, { name = "plusle", id = 311 }, { name = "zigzagoon", id = 263 },
  },
}

--- The fourth-starter list for a ROM record, or nil where the three-player starter has no fourth: a hack with a starter screen of its own gets none, only the lab hack that reuses FireRed's scripts does.
---@param cur table? the current ROM record (lib/romselect.lua `current`)
---@return table[]? list of { name, id }
function M.fourth_set(cur)
  if not cur then return nil end
  if cur.id == "rr41" then return M.FOURTH.rr41 end
  if cur.hack then return nil end
  local code = (cur.gameCode or ""):sub(1, 3)
  if code == "BPR" or code == "BPG" then return M.FOURTH.frlg end
  if code == "BPE" then return cur.engine == "expansion" and M.FOURTH.expansion or M.FOURTH.emerald end
  return nil
end

--- Which entries of the starter list hold a seat's own species (never the rival's), for the three list shapes the ROMs have: 6 (three player sites, then three rival sites), 9 (three per ball: pick, rival's site, name) and any other (all of them are the player's).
---@param n integer number of entries
---@param slots integer[] slots[i] = the starter slot of entry i
---@param ball integer the seat's ball
---@return integer[] indexes the entry indexes
function M.fourth_sites(n, slots, ball)
  local out = {}
  if n == 6 then
    for i = 1, 3 do if slots[i] == ball then out[#out + 1] = i end end
  elseif n == 9 then
    for i = 1, 9 do if slots[i] == ball and (i - 1) % 3 ~= 1 then out[#out + 1] = i end end
  else
    for i = 1, n do if slots[i] == ball then out[#out + 1] = i end end
  end
  return out
end

--- The species the starter sites of a ROM hold (the u16 operands of the ball scripts), as a set, for the gift share. A hack whose lab gives one of several species sets chosen at the start holds the species of every set in its sites, and each of them is a player's own pick, never delivered to the others. Only entries that hold a player's species count (the rival's sites of a 6 or 9 entry list are skipped); values outside 1..2047 are no species.
---@param addrs integer[] addresses of the starter entries
---@param rd16 fun(addr:integer):integer reads the u16 at an address
---@return table<integer,boolean> species
function M.site_species(addrs, rd16)
  local out, n = {}, #addrs
  for i = 1, n do
    local rival = (n == 6 and i > 3) or (n == 9 and (i - 1) % 3 == 1)
    if not rival then
      local sp = rd16(addrs[i])
      if sp >= 1 and sp <= 2047 then out[sp] = true end
    end
  end
  return out
end

return M
