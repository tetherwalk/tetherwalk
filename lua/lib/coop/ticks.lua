-- SPDX-License-Identifier: GPL-3.0-or-later

-- Per-frame ticks of the optional systems: the screen sync, the AI knob ("aiplus"), the tuning knobs and the unstall helper.
local together = require("lib.together")
local rules = require("lib.rules")
local screen = require("lib.screen")
local solo = require("lib.solo")
local tweaks = require("lib.tweaks")
local aiplus_play = require("lib.aiplus_play")
local cfru_unstall = require("lib.cfru_unstall")
local sound_guard = require("lib.sound_guard")
local tune = require("lib.tune")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, Coop = C.say, C.Coop

--- Screen sync in the overworld: a shared box advances in both games, outside our own trade, save or pair battle scripts.
--- speech: a new game's intro instead (Birch's speech, shared while the partner is in theirs too).
---@param speech? boolean true for a new game's intro
function Coop:_scene_tick(speech)
  local ok = self:_partner_ok()
  -- In a shared scene of a duo the distance rule does not apply: both games run the script, and a warp inside it puts one game
  -- on the new map before the other (a trio counts its seats by it: coop_trio.lua). A session of ours that still waits for the
  -- game to be free to open its script (the pause after a dropped partner) shows nothing and holds nothing.
  local scene = not self.trio and self.scene ~= nil and self.scene.state == "shared"
  local s = self.trade.s
  local together = ok and not self.split and (speech or (self.real_gate == 0 or scene) and not (s and not (s.y and s.y.open))
    and (not self.pair:busy() or self.pair:settled()) and not self.native_save)
  local r = self:_rules() -- the rules in force (the host's in a room), defaults filled in: both games must read the same mode
  local sc = self.screen
  sc.mode, sc.host = r.dialogue == "both" and "both" or "either", self.is_host
  sc.conflict = r.answer_conflict == "host" and "host" or "agree" -- what two different menu answers do
  sc.mixed = r.siblings == "mixed" and screen.mixed_ok() -- each keeps the gender they chose
  local theirs = {} -- the partners' genders, from their positions (screen.lua _keys_mixed)
  if self.trio then
    for _, s in ipairs(self:_trio_present()) do
      local pr = self.peers[s]
      if s ~= self.seat and pr and pr.remote then theirs[#theirs + 1] = pr.remote.gender end
    end
  elseif self.remote then theirs[1] = self.remote.gender end
  sc.peer_genders = theirs
  sc.who = self:_partner_name() -- for the join's wait text (story.wait_partner)
  -- the "both" rounds wait for every seat here (none in a duo, also after a trio room)
  if self.trio then sc.need, sc.seat = self:_trio_present(), self.seat else sc.need, sc.seat = nil, nil end
  if sc.need then -- a seat that is back may have missed this game's part of the scene
    local seen = {}
    for _, s in ipairs(sc.need) do
      seen[s] = true
      local msg = not (self.sc_seen and self.sc_seen[s]) and sc:seat_back()
      if msg then
        msg.to = s
        self:send(msg)
      end
    end
    self.sc_seen = seen
  end
  if speech then
    sc.shared = sc:partner_in_speech()
    if sc.need then sc.need = sc:speech_need(sc.need) end
  else
    sc.shared = self.scene ~= nil and self.scene.state == "shared" -- the script that runs is a shared scene
  end
  sc:set_languages(self.two_languages == true) -- also on the new object a restored checkpoint makes
  local shared, last = sc.ran_shared, sc.last
  local out, note = sc:scene_tick(self.frame, together)
  if out then self:send(out) end
  if sc.ended and self:_partner_ok() then self:send({ t = "te" }) end -- our shared scene ended (screen.lua on_te)
  -- A shared box left behind while the partner was away: its press never reaches them, so sharing is over for the rest of this
  -- script. They hear it once they are back ("te"), else each game would wait at a different box for the other's press.
  if shared and not ok and last and not (last.own or last.private or last.apart) and sc.passed[last.key] then self.split, self.split_te = true, true end
  if self.split_te and ok then self:send({ t = "te" }); self.split_te = nil end
  if self.split and not sc.was_running then self.split = nil end
  if note then self:notify(note) end
  local th = sc:speed_msg()
  if th and self:_partner_ok() then self:send(th) end
end

--- Extreme+ in a pair battle: once a frame, right after the pair's own
--- pump, so the AI battlers' choices are taken in the frame the engine asks. Only the pair's master runs the battle engine, so only it
--- plays this; whether the battle wants it is decided once from the rules that battle runs on (Pair.active_rules). A failure turns it off
--- for that battle and never reaches the game.
function Coop:_aiplus_tick()
  local p, pr = self.aiplus, self.pair
  local live = pr.state == "battle" and not pr.aborting and pr.o ~= nil
  if not p then
    if not live then return end
    p = aiplus_play.new({ mem = self.env.mem, log = self.env.log })
    self.aiplus = p
  end
  local on = false
  if live then
    if self.aiplus_o ~= pr.o then -- Pair:begin makes a new `o` for every battle
      self.aiplus_o = pr.o
      self.aiplus_want = aiplus_play.wanted(pr.active_rules, pr.o, aiplus_play.capable())
    end
    on = self.aiplus_want == true
  end
  p:frame(on)
  if p.report then
    p.report = nil
    self:send({ t = "ax" })
    self:_aiplus_heard()
  end
  if not live and not p:active() then self.aiplus, self.aiplus_o, self.aiplus_want = nil, nil, nil end
end

--- Extreme+ failed in a pair battle that is over: each game says so once (the partner's hears it as `ax`). The fault is ours, so the
--- run keeps its badge; only a game whose badge is Extreme+ (lib/achieve.lua plus_badge) has one to speak of.
function Coop:_aiplus_heard()
  self:notify(say(require("lib.achieve").plus_badge() and "note.aiplus_counts" or "note.aiplus_off"))
end

local SOLO = {} -- the knob tick's per-battle key for a solo battle (a pair battle's is its `o`)

--- Extreme+ in a solo single trainer battle: the same search, profile and fallbacks as the pair's team, on the AI battler
--- (battler 1) of a plain single battle that this game fights alone (no pair battle running). Runs once a frame, right after the
--- pair tick. Only a game with the oracle does anything; any other returns at once without reading.
--- The gate (aiplus_play.wanted_solo: the rules say Extreme+, the battle type flags are TRAINER, plus the IS_MASTER bit the game
--- sets) is decided once per battle, on the first frame the game says a battle is running. A failure turns the search off for that
--- battle and never reaches the game. While aiplus_play.SOLO is off (Extreme+ ships in pair battles only) the gate says no, so a
--- solo single battle is left to the knob tick, which plays it as Extreme.
function Coop:_aiplus_solo_tick()
  if self.solo_capable == nil then self.solo_capable = aiplus_play.capable() end
  if not self.solo_capable then return end
  local pr, mem = self.pair, self.env.mem
  local inb = mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT ~= 0
  local p = self.aiplus_solo
  if not inb or (pr.state == "battle" and pr.o ~= nil) then -- no battle, or the pair's own (its tick plays that one)
    if p then
      p:frame(false)
      if not p:active() then self.aiplus_solo = nil end
    end
    self.aiplus_solo_seen, self.aiplus_solo_want = nil, nil
    return
  end
  if not self.aiplus_solo_seen then
    self.aiplus_solo_seen = true
    self.aiplus_solo_want = aiplus_play.wanted_solo(self:_rules(), mem.read32(A.gBattleTypeFlags), K, true)
  end
  if not p then
    if not self.aiplus_solo_want then return end
    p = aiplus_play.new({ mem = mem, log = self.env.log, what = "single", team = self.solo_factory or aiplus_play.solo_team })
    self.aiplus_solo = p
  end
  p:frame(self.aiplus_solo_want == true)
end

--- The per-level AI knobs (lib/tune.lua) of Emerald, FireRed and LeafGreen, run once a frame right after the Extreme+ tick. A game
--- with no lua/data/**/tune.lua builds nothing and this returns at once. Idle outside a battle (one memory read a frame), outside
--- trainer battles and with all values 0; it also stays idle for battlers Extreme+ already plays and on the slave of a pair.
--- A fault turns it off for the rest of the battle and never reaches the game. The Extreme step (the search mixed in at rate q)
--- runs the same hook as Extreme+ through a second aiplus_play, in pair battles on the master only (the hook plays pair battles only).
function Coop:_tune_knobs_tick()
  local k = self.knobs
  if k == nil then
    local tbl = tune.load(require("lib.romselect").current)
    if not tbl then self.knobs = false; return end
    k = tune.runner({ mem = self.env.mem, sym = syms, tbl = tbl, ext_flags = tweaks.EXT_FLAGS, trainers = tweaks.TRAINER_COUNT,
      rom_write32 = function(a, v) for i = 0, 3 do self.env.rom_write8(a - tweaks.ROM + i, (v >> (8 * i)) & 0xFF) end end })
    self.knobs = k
  end
  if not k then return end
  if not k:in_battle() then
    if k.live then k:frame(nil) end
    -- the driver (single or pair, the trainer's q) and the answer to "does the hook run here" belong to the battle that ended
    if self.knobs_play then self.knobs_play:frame(false) end
    self.knobs_play, self.knobs_o = nil, nil
    return
  end
  local pr = self.pair
  local pair_battle = pr.state == "battle" and pr.o ~= nil
  local r = pair_battle and pr.active_rules or self:_rules()
  local ctx
  -- the runner plays on the game that runs the battle, against trainers: elsewhere no context, so nothing is worked out every frame
  local idle = pair_battle and (pr.o.id ~= 0 or pr.o.wild or pr.o.duel)
  if not idle and type(r) == "table" and (r.trainer_ai or "original") == "original" then
    local level = pair_battle and rules.pair_level(r) or r.ai_level
    local owned = pair_battle and aiplus_play.wanted(r, pr.o, aiplus_play.capable()) or (not pair_battle and self.aiplus_solo_want == true)
    -- Custom's categories take their own level (tweaks.level_of), read by the runner at the battle's first frame
    ctx = { level = level, owned = owned,
      level_of = function(id) return tweaks.level_of(r, level, id) end }
    local o = pair_battle and pr.o
    if o and o.a then
      -- Trainer A and B (a lone trainer is both) and the opponent each one fights as (patches: Emerald A = battler 1, FireRed
      -- and LeafGreen A = battler 3). gTrainerBattleOpponent_A does not name both, and in Emerald names neither
      local a = K.BT_TWO_OPPONENTS and 1 or 3
      ctx.lead, ctx.foes = o.a, { [a] = o.a, [4 - a] = o.lone and o.a or o.b }
    end
  end
  local ok, err = pcall(k.frame, k, ctx)
  if not ok then
    self.env.log("tune: off for this battle: " .. tostring(err))
    pcall(k.release, k)
    k.live = true -- stays released until the battle ends (frame() would build it again only after a release)
  end
  -- the Extreme step's search (q of the table's row; 1 = the full base search), no Extreme+: a pair battle on the master (the doubles row) or,
  -- a plain single trainer battle fought alone (the singles row). The runner worked out at the battle's first frame whether this
  -- trainer's level (Custom: its category's) wants it (k.v.hook); this decides where the hook can run.
  local want, solo = false, not pair_battle
  local v = k.v
  if ctx and not ctx.owned and aiplus_play.capable() and tune.wants_search(v) then
    local key = pair_battle and pr.o or SOLO
    if self.knobs_o ~= key then
      self.knobs_o = key
      self.knobs_ok = pair_battle or aiplus_play.solo_single(self.env.mem.read32(A.gBattleTypeFlags), K)
    end
    want = self.knobs_ok == true
  end
  if want and not self.knobs_play then
    self.knobs_play = aiplus_play.new({ mem = self.env.mem, log = self.env.log, what = solo and "single" or "pair", team = function(mem)
      -- the run seed is gRngValue's when this game's symbols print it, else 0 (what lib/tune.lua's own runner does): the draws are then
      -- a hash of the trainer, the turn, the battler and the salt alone, the same on any console for the same battle
      local AD = tune.addresses(syms)
      local trainer, seed = mem.read16(AD.opponentA), tune.run_seed(mem, AD)
      local draw = function(n, b, salt) return tune.u01(trainer, n, b, salt, seed) end
      if solo then return aiplus_play.solo_team(mem, { q = v.q, draw = draw, profile = "base" }) end
      return require("lib.aiplus_hook").team({ mem = mem, engine = K.BT_TWO_OPPONENTS ~= nil and "emerald" or "frlg",
        mon_layout = require("lib.mon").layout(K), info_bytes = K.INFO_BYTES, q = v.q, draw = draw })
    end })
  end
  if self.knobs_play then
    self.knobs_play:frame(want)
    if not want and not self.knobs_play:active() then self.knobs_play = nil end
  end
end

--- Guard against the freeze of Radical Red's sound engine (lib/sound_guard.lua), on every frame of a running game.
function Coop:_sound_tick()
  if self.sound_guard == nil then self.sound_guard = sound_guard.new(self.env.mem, K, self.env) or false end
  if self.sound_guard then self.sound_guard:frame() end
end

--- Guard against the Toxic Debris soft-lock of Radical Red (lib/cfru_unstall.lua) in any battle, Extreme+ or not. Only built in a
--- game whose data carry the command's opcode; it reads one pointer a frame while a battle runs.
function Coop:_unstall_tick()
  if self.unstall == nil then
    local ad = cfru_unstall.addresses(A, K)
    self.unstall = ad and cfru_unstall.new(self.env.mem, ad) or false
  end
  local u = self.unstall
  if not u then return end
  if self.env.mem.read8(A.gMain + tune.GMAIN_INBATTLE) & tune.INBATTLE_BIT ~= 0 then u:frame() else u:reset() end
end
