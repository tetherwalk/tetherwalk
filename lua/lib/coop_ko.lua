-- SPDX-License-Identifier: GPL-3.0-or-later

-- A player whose Pokémon have all fainted never battles, alone or as a pair.
-- The original never leaves a player in the field with nothing standing: a lost battle and the field's poison both end in
-- the whiteout (CB2_WhiteOut). A pair battle can: the partner wins with its own Pokémon, or both run, and the link battle
-- hands each game its party back as the battle left it, the fainted ones at 0 HP. Without this rule that player walked on, a wild
-- battle started with a fainted Pokémon and a pair battle with a half that had nothing ("?" ball, "Lv0" box).
-- The rule here:
--   * in the field, free, with a party in which no Pokémon can fight, this game runs the native whiteout: the heal place,
--     the party healed, the game's own message. The money is given back: the pair did not lose (a lost pair battle has its
--     own path: the battle's native end runs the same whiteout, then lib/pair.lua "heal" re-heals the party it writes back
--     and applies the money_loss rule). A game whose data lacks the routine heals the party where it
--     stands (CMD_HEAL_PARTY) and says so;
--   * a pair request reaching such a game is refused ("no_mons", Coop:_on_pair_request) and the asker battles alone, told why;
--     such a game asks for none (Coop:_on_wild_battle, Coop:_on_trainer_battle);
--   * mid pair battle the stub (patches/coop.c, pool_count) gives a fainted battler no replacement when its player has none of
--     their own left standing, and with the last-Pokémon-in-turns rule off by default (lib/rules.lua last_mon_turns) that player
--     only watches: the partner chooses for its own Pokémon every turn. While the partner is using this player's last one, this
--     player sends out one of the partner's instead (pool_mine).
-- A Pokémon marked fallen (permadeath, lib/challenge.lua) that still has HP (Soul Link's linked one, kept as the last)
-- fights alone as the game has it, so no whiteout; it never joins a pair battle. With 0 HP it is one more fainted one.
-- State (self.ko): nil, or { state = "white" | "whiting" | "heal" | "healing", wf = the routine's first frame, money0, bld }.
local pair = require("lib.pair")
local mailbox = require("lib.mailbox")
local mon = require("lib.mon")
local tune = require("lib.tune")
local loader = require("lib.loader")
local N = require("lib.names")
local A = require("data.symbols").addr
local K = require("data.symbols").const
local REG_BLDCNT, REG_BLDY = 0x04000050, 0x04000054 -- hardware: the whiteout's fade to black (as lib/coop_pick.lua's)

return function(Coop, D)
  local say = D.say

  Coop.KO_SETTLE = 8 -- frames the party must stay with nothing standing (a heal, a revive or a party write just ran) before the whiteout

  --- Whether the party has Pokémon and none of them can fight (no egg, some HP).
  ---@return boolean
  function Coop:_ko_none()
    local m = self.env.mem
    local n = math.min(m.read8(A.gPlayerPartyCount), K.PARTY_SIZE)
    if n == 0 then return false end -- no party yet (the story's start): not this rule
    local party = pair.party_bytes(m)
    local any = false
    for i = 1, n do
      local p = party:sub((i - 1) * pair.MON_BYTES + 1, i * pair.MON_BYTES)
      if mon.has(p) then
        if not mon.egg(p) and mon.hp(p) > 0 then return false end
        any = any or not mon.egg(p)
      end
    end
    return any
  end

  --- Whether this player has Pokémon and none for a pair battle: fainted, or marked fallen (lib/pair.lua eligible).
  ---@return boolean
  function Coop:_none_to_pair()
    local m = self.env.mem
    local n = math.min(m.read8(A.gPlayerPartyCount), K.PARTY_SIZE)
    return n > 0 and #pair.eligible(pair.party_bytes(m), n) == 0
  end

  --- Every frame (Coop:on_frame): watches for a party with nothing standing and runs the whiteout or the heal.
  function Coop:_ko_tick()
    local k, m = self.ko, self.env.mem
    -- a reset: the mailbox is gone, so what was under way belongs to the life before. The loaded game is in the world before the
    -- patch is in again (Coop:_new_life), and its money is its save's own.
    if k and self.box:u32("MAGIC") ~= mailbox.MAGIC then
      self.ko = nil
      return
    end
    if not k then
      if not self.ingame or not self.save:overworld() or not loader.installed(self.env) then self.ko_since = nil return end
      local still = not self.pair:busy() and not self.pb_request and not self.pending and not self.lend and not self.bp
        and not self.pb_fallback and not self.pb_release and not self.pb_continue and not self.trade:busy() and self.box:idle()
        and m.read8(A.sLockFieldControls) == 0 and m.read8(A.sGlobalScriptContextStatus) ~= 0
      if not (still and self:_ko_none()) then self.ko_since = nil return end
      self.ko_since = self.ko_since or self.frame
      if self.frame - self.ko_since < Coop.KO_SETTLE then return end
      self.ko_since = nil
      k = { money0 = self.save:money() }
      self.ko = k
      local cb = N("CB2_WhiteOut")
      if not cb then
        k.state = "heal" -- Coop:_ko_cmd sends the heal
        self.env.log("no Pokémon can fight: healed where it stands (this game's data has no whiteout routine)")
        return
      end
      k.bld = m.read16(REG_BLDCNT)
      m.write16(REG_BLDCNT, 0xFF) -- every layer darkened while the routine counts
      m.write16(REG_BLDY, 0)
      m.write8(A.gMain + tune.GMAIN_STATE, 0)
      m.write32(A.gMain + 4, cb)
      self.holding = false -- CB2_WhiteOut lets the controls go itself (UnlockPlayerFieldControls)
      k.state, k.wf = "whiting", self.frame
      self.env.log("no Pokémon can fight: the whiteout to the last heal place")
    elseif k.state == "whiting" then
      local n = self.frame - k.wf
      if n <= Coop.WHITEOUT_FRAMES then m.write16(REG_BLDY, math.min(16, n * 16 // 60)) end
      if n > Coop.WHITEOUT_FRAMES and self.save:overworld() then
        m.write16(REG_BLDY, 0)
        m.write16(REG_BLDCNT, k.bld or 0)
        self.save:set_money(k.money0) -- the pair did not lose: nothing to pay
        self.ko = nil
        self:event("whiteout", { ko = true })
      end
    end
  end

  --- The heal of a game without the whiteout routine (Coop:_run_stub, which owns the mailbox). nil when there is none now.
  ---@return table? cmd the mailbox command to run
  function Coop:_ko_cmd()
    local k = self.ko
    if not (k and k.state == "heal") then return nil end
    k.state = "healing"
    return { cmd = mailbox.CMD.HEAL_PARTY, arg = 1, ko = true } -- arg 1: the native heal sound
  end

  --- That command ran (Coop:_run_stub's completion).
  function Coop:_ko_cmd_done()
    if self.ko and self.ko.state == "healing" then
      self.ko = nil
      self:notify(say("note.ko_healed"))
      self:event("whiteout", { ko = true, here = true })
    end
  end
end
