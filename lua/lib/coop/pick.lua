-- SPDX-License-Identifier: GPL-3.0-or-later

-- The per-player step barrier and the exclusive picks: a shared scene can hand each player a screen of their own (the starter
-- choice), and a pick (starter, field ball, fossil) goes to one player only. Also the trio's pick, the fourth starter and the
-- siblings' pages.
local syms = require("data.symbols")
local N = require("lib.names")
local flagsync = require("lib.flagsync")
local mailbox = require("lib.mailbox")
local loader = require("lib.loader")
local gamebox = require("lib.gamebox")
local strings = require("lib.strings")
local policy = require("lib.flagpolicy")
local story = require("lib.story")
local qlog = require("lib.qlog")
local screen = require("lib.screen")
local sibtext = require("lib.sibtext")
local invite = require("lib.invite")
local duel = require("lib.duel")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local again = require("lib.again")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local FACING, M, Coop, int, STARTER_VAR, FIELD_PICKS, PICK_SID, PICK_N, species_name, CTX = C.FACING, C.M, C.Coop, C.int, C.STARTER_VAR, C.FIELD_PICKS, C.PICK_SID, C.PICK_N, C.species_name, C.CTX

local HELD_KEYS, KEY_A = 0x2C, 1 -- struct Main's heldKeys (after L=A) and the A button

-- ---- the per-player step barrier and the exclusive pick ------------
-- A shared scene can hand each player a screen of their own (story.STEPS: the starter choice, which goes on into the first
-- battle; the wall clock). Both games run it at the same time, each its own copy. When a step's screen opens, the scene's
-- script is pointed at a stand-in in UI_SCRIPT (waitstate; goto itself) that resumes at the command the screen would have
-- gone back to: the first game back parks there, says so ("zu" { s, n }) and shows the wait text; it goes on when it holds the
-- partner's "zu" for the same step (or the partner is gone past SCENE_GRACE; never at the ending's door: Coop:_step_holds). The stand-in's goto points at itself, so the
-- return to the field's own ScriptContext_Enable only parks it again; the release points the goto on and enables it.
M.STAND_GOTO = 2 -- offset of the stand-in's goto target (waitstate 1 byte, goto opcode 1 byte)
local STATUS = A.sGlobalScriptContextStatus
-- the pret names story.STEPS and story.PICK use, resolved for this ROM (functions carry their Thumb bit, as stored)
local STORY_NAMES = {
  CB2_ChooseStarter = N("CB2_ChooseStarter"), CB2_StarterChoose = N("CB2_StarterChoose"),
  CB2_StartWallClock = N("CB2_StartWallClock"), CB2_WallClock = N("CB2_WallClock"), CB2_ViewWallClock = N("CB2_ViewWallClock"),
  Task_HandleStarterChooseInput = N("Task_HandleStarterChooseInput"),
  Task_HandleConfirmStarterInput = N("Task_HandleConfirmStarterInput"),
  sMenu = N("sMenu#3"),
  BattleMainCB2 = A.BattleMainCB2 and (A.BattleMainCB2 | 1) or nil,
  GameClear = N("GameClear"), gSpecials = N("gSpecials"),
}
local STEP_OF = {} -- main callback -> its story.STEPS entry
local STEP_BEFORE = {} -- a special's function (as gSpecials stores it) -> the story.STEPS entry taken before it runs
for _, st in ipairs(story.STEPS) do
  for _, name in ipairs(st.cb2 or {}) do
    if STORY_NAMES[name] then STEP_OF[STORY_NAMES[name]] = st end
  end
  if st.special and STORY_NAMES[st.special] then STEP_BEFORE[STORY_NAMES[st.special]] = st end
end
local PICK = {}
for k, name in pairs(story.PICK) do PICK[k] = STORY_NAMES[name] end
-- A hack's own starter screen: its main callback, its task's states and the
-- cursor in the screen's own state (sel = { pointer's address, offset }); `move` is the choosing state's cursor animation, `given`
-- the one after the give (the pick is final), and its confirm gives on A at once (no yes/no: yes = in the confirm state).
if K.PICK_SCREEN then
  PICK = { screen = K.PICK_SCREEN, choose = K.PICK_CHOOSE, move = K.PICK_MOVE, confirm = K.PICK_CONFIRM, given = K.PICK_GIVEN,
    sel = { K.PICK_SEL_PTR, K.PICK_SEL_AT } }
end
local TASK_SIZE, TASK_COUNT = 0x28, 16 -- struct Task: func +0, isActive +4, data[0] +8

--- The step the screen on top is, or nil. A battle is a step only when it is this game's own: not the pair engine's (a pair battle
--- asked, in progress or a trainer battle, whose two games the engine keeps together), so a wild Pokemon the scene's script starts
--- is fought by each player in their own game and the scene goes on when both are back.
---@return table? step the story.STEPS entry
function Coop:_step_kind()
  local m = self.env.mem
  local kind = STEP_OF[m.read32(A.gMain + 4)]
  if kind and kind.battle then
    if self.pair:busy() or self.pb_request then return nil end
    if m.read32(A.gBattleTypeFlags) & story.BATTLE_TRAINER ~= 0 then return nil end
  end
  return kind
end

-- A step taken before a special (story.STEPS `special`, the Hall of Fame's GameClear), or nil: the script is waiting in the
-- command before it (Lua sees the script only between frames, so a wait holds it there: the Hall of Fame's fade) and its next
-- command is `special` with that special's index. Parked there, the special runs in both games only once both are in.
function Coop:_step_before()
  local m = self.env.mem
  if not STORY_NAMES.gSpecials or m.read8(STATUS) == 2 then return nil end
  local pc = m.read32(CTX + 8)
  -- (K.STEP_BEFORE_CALL): its ending waits in a fade, then calls a subroutine of plain commands and runs the
  -- special on the return in the same frame, so the script is never seen before the special itself: the step is taken before the
  -- call (both games run the subroutine after the release)
  if K.STEP_BEFORE_CALL and m.read8(pc) == 0x04 and m.read8(pc + 5) == story.OP_SPECIAL then pc = pc + 5 end
  if m.read8(pc) ~= story.OP_SPECIAL then return nil end
  local idx = m.read8(pc + 1) | (m.read8(pc + 2) << 8) -- the halfword is not aligned: two bytes
  return STEP_BEFORE[m.read32(STORY_NAMES.gSpecials + 4 * idx)]
end

-- This game is parked before the special the script never comes back from (the Hall of Fame's GameClear), with the state from before
-- the scene still kept: nobody goes on alone, however long a partner is away. The partner either went on already (it answers this
-- game's "zu" once it is back) or went back to before the scene (its "zb" takes this game back too), and only the partner knows which:
-- going on, or back, after a while left one game finished and the other not.
function Coop:_step_holds()
  local st = self.scene and self.scene.step
  return st ~= nil and st.special ~= nil and self.snap ~= nil
end

-- The per-player step n of scene sid is done by everyone it waits for: the partner (a duo), or every seat present that plays with
-- this game (a trio: a seat that left stops being waited for, so a drop releases the others)
function Coop:_step_released(sid, n)
  if self:_step_holds() then -- the ending's door: with everyone or not at all
    if not self.trio then return story.step_release(sid, n, self.step_peer) end
    local all = {} -- every seat that plays with this game, one whose network is down too (not one that left the room for good)
    for f, p in pairs(self.peers) do if f ~= self.seat and p.seen and not peers.refused(p) then all[#all + 1] = f end end
    return #all > 0 and story.step_release_seats(sid, n, all, self.step_seat)
  end
  local lost = self.step_lost and self.frame - self.step_lost
  local gone = self.scene and self.scene.sid == sid and self.scene.gone or {} -- whose copy of this scene is gone (_partner_game_left)
  if self.trio then
    local here = {}
    for _, s in ipairs(self:_trio_present()) do if not gone[s] then here[#here + 1] = s end end
    if #here == 0 and next(gone) then return true end
    return story.step_release_seats(sid, n, here, self.step_seat, lost, M.SCENE_GRACE)
  end
  if gone.p then return true end
  return story.step_release(sid, n, self.step_peer, lost, M.SCENE_GRACE)
end

--- Everyone is in before the special the script never comes back from: the ending's own save is a joint one. It takes the highest
--- joint save number any of them proposed at the door (the "zu"s' `e`), so it is the same in every game, whenever each one goes on, and
--- a rejoin after the credits keeps the finished games instead of the save before them.
---@param sid integer scene number
function Coop:_ending_starts(sid)
  local together = self:_partner_ok() or self.snap ~= nil
  self.snap = nil
  if not together then return end -- let through by the grace (no state was kept): this game finishes alone, and its save says so
  self.end_n = self.step_end[sid] or self:_next_n()
  self:_set_n(self.end_n)
  self.env.mem.write16(A.gSaveAttemptStatus, 0) -- an earlier save's 1 is not this one's
end

--- Parks the script at the stand-in: `waitstate; goto the stand-in itself`, reached after the native wait the script is in.
---@return integer stand the stand-in's address
---@return integer back the command the script goes back to
function Coop:_stand_in()
  local m, stand = self.env.mem, mailbox.ADDR + mailbox.OFF.UI_SCRIPT
  local back = m.read32(CTX + 8)
  local b = string.pack("<BBI4", 0x27, 0x05, stand)
  for k = 1, #b do m.write8(stand + k - 1, b:byte(k)) end
  m.write32(CTX + 8, stand)
  return stand, back
end

--- Lets the parked script go on at the command it was at.
---@param st table { stand, back }
function Coop:_stand_out(st)
  local m = self.env.mem
  -- the goto target is not 4-aligned (stand + 2): a write32 there is aligned down by the bus and would overwrite the opcodes
  for k = 0, 3 do m.write8(st.stand + M.STAND_GOTO + k, (st.back >> (8 * k)) & 0xFF) end
  m.write8(STATUS, 0) -- ScriptContext_Enable: the scene goes on
end

-- ---- the ending of a game that won alone -----------------------------------------------------------------------------------
-- The partner's whole team fell in the last battle and this game's Hall of Fame plays with no partner (Coop:_put_back_tick). Its
-- special saves the game, and that save under the old joint number would take the partner back to the joint save before the title as
-- soon as this player goes on from it: alone, behind rooms whose scenes wait for two. So the save is a joint one: the script parks
-- before the special, the partner is told of the title and asked to save like for any other joint save ("sv", "sr", "sg"), and both
-- games carry the same number. A partner who cannot save now is asked again; after M.LONE_WAIT, or one who has gone, this game
-- finishes on its own (Coop:_lone_number), and the way out of the row is for the partner then (Coop:_put_back_tick).
M.LONE_WAIT = 3600 -- frames a partner who is here, but cannot save, is waited for (one minute)
M.LONE_AGAIN = 120 -- frames between two asks

--- Whether this game's own ending is parked and still to be saved with the partner.
---@return boolean
function Coop:_lone_parked() return self.lone_end ~= nil and self.lone_end.at ~= nil end

--- The ending of this game saves with no partner: under the next number, one the partner's game does not have. Under the old one, the
--- game that comes out of this save would pass for the older joint save, and the partner would go back to that. The number is not told
--- in "hi" until this game is loaded again (Coop:_told_n): only then is it known that the save was made. The highest number made
--- ("m") does tell it, and that is how the partner knows the save for an ending's (Coop:_ending_left).
function Coop:_lone_number()
  local told = self:_n()
  if told == 0 or not self.seen then return end -- no joint save yet, or nobody to go back for it
  local n, top = self:_next_n(), self:_top_n() or 0
  self.end_n, self.end_told = n, { n = n, told = told, had = math.max(told, top) }
  self:_set_n(n)
  self.env.mem.write16(A.gSaveAttemptStatus, 0) -- an earlier save's 1 is not this one's
end

--- The parked ending goes on: with the joint save number n, or nil alone.
---@param n integer?
function Coop:_lone_go(n)
  local e = self.lone_end
  self.lone_end = nil
  if self.at_map then self.at_map.ended = true end
  if n then
    self.end_n, self.end_alone = n, true
    self:_set_n(n)
    self.env.mem.write16(A.gSaveAttemptStatus, 0) -- an earlier save's 1 is not this one's
  else
    self:_lone_number()
  end
  self:_stand_out(e)
  self.env.log("the ending won alone goes on" .. (n and ", saved together as " .. n or " with no joint save"))
end

--- The partner's game is told of the title before it saves: this game's flag is set by the special itself, too late for that save.
--- Only told, never noted as this game's own: the write that follows tells it again.
function Coop:_lone_title()
  local clear = policy.named.FLAG_SYS_GAME_CLEAR
  if clear and policy.flag(clear) ~= 0 then self:send({ t = "flags", f = { { clear, 1 } }, v = {} }, true) end
end

--- Every frame with no shared scene: parks the ending won alone before its special, and says when it may go on by itself. The save's
--- own exchange is Coop:_save_tick's.
function Coop:_lone_tick()
  local e, m, here = self.lone_end, self.env.mem, self.at_map
  if not e then
    if not (here and here.alone) or here.ended or not self.save:overworld() then return end
    local pos = self.save:position()
    if not pos or not self:_won_alone(pos) or not self:_step_before() then return end
    -- nobody to save with, or two who never saved together: no joint save takes anybody back, and the partner's save stays theirs
    if not self:_partner_ok() or self:_next_n() <= 1 then
      here.ended = true
      return self:_lone_number() -- (a partner whose line is down may be back before this game is)
    end
    e = {}
    e.stand, e.back = self:_stand_in()
    self.lone_end = e
    self.env.log(string.format("the ending won alone waits for the partner's save (back to 0x%08X)", e.back))
    return
  end
  local at = m.read32(CTX + 8)
  if not self.save:overworld() or at ~= e.stand and at ~= e.stand + 1 then -- the script was replaced: nothing is parked
    self.lone_end = nil
    return
  end
  if m.read8(STATUS) ~= 1 or at ~= e.stand + 1 then return end
  if not e.at then
    e.at, e.ask = self.frame, self.frame
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if f and v then self:_story_scan(f, v) end -- what this script wrote goes into the partner's save too
    self:_lone_title()
    self:notify(string.format(strings.get("story.wait_clear"), self:_partner_name()))
  end
  if self:_partner_ok() then e.lost = nil else e.lost = e.lost or self.frame end
  if self.native_save then return end -- asked: its answer or its own time limit decides
  -- must_reload: the partner's game was loaded again meanwhile, so no joint save is made until this one is loaded too
  if self.must_reload or e.lost and self.frame - e.lost >= M.SCENE_GRACE or self.frame - e.at >= M.LONE_WAIT then self:_lone_go(nil) end
end

--- Every frame in a shared scene: parks this game at the stand-in when a per-player step opens and releases it once both are done.
function Coop:_step_tick()
  local s, m = self.scene, self.env.mem
  if not (s and s.state == "shared") then return self:_lone_tick() end
  local st = s.step
  if not st then
    local kind = self:_step_kind() or (self.save:overworld() and self:_step_before())
    if not kind then return end
    local stand, back = self:_stand_in()
    s.steps = (s.steps or 0) + 1
    s.step = { n = s.steps, text = kind.text, back = back, stand = stand, special = kind.special }
    self.step_lost = nil -- the grace of an earlier wait
    self.env.log(string.format("story step %d of scene %d: %s (back to 0x%08X)", s.steps, s.sid,
      kind.special and ("both in before " .. kind.special) or "each player's own screen", back))
    return
  end
  local at = m.read32(CTX + 8)
  if self.save:overworld() and not st.sent and at ~= st.stand and at ~= st.stand + 1 then
    -- the script was replaced (a whiteout in the battle): the partner must not wait for a step that will never be parked
    s.step = nil
    if not st.special then -- (the ending's door: only a game that is there lets the others in)
      self:_step_done(s.sid, st.n)
      if self:_partner_ok() then self:send({ t = "zu", s = s.sid, n = st.n }) end
    end
    self.env.log(string.format("story step %d of scene %d: left without parking (the script was replaced)", st.n, s.sid))
    return
  end
  if not self.save:overworld() or m.read8(STATUS) ~= 1 or at ~= st.stand + 1 then return end
  if st.special and not st.sent then self:_step_number(s.sid, self:_next_n()) end
  st.sent = true -- parked
  if not st.told and self:_partner_ok() then
    st.told = true
    self:send({ t = "zu", s = s.sid, n = st.n, e = self.step_end[s.sid] })
  end
  if self:_partner_ok() then self.step_lost = nil else self.step_lost = self.step_lost or self.frame end
  if self:_step_released(s.sid, st.n) then
    self:_stand_out(st)
    s.step = nil
    self:_step_done(s.sid, st.n)
    -- the special never comes back to the script (the ending saves, rolls the credits and resets): from here on the scene is each game's
    -- own, and a partner lost in the credits takes nobody out of them
    if st.special then self:_ending_starts(s.sid) end
    self.env.log(string.format("story step %d of scene %d: both done, the scene goes on", st.n, s.sid))
  elseif not st.again then
    st.again = again.new(self.frame, again.FIRST, again.EVERY)
    self:notify(string.format(strings.get(st.text), self:_partner_name()))
  elseif again.due(st.again, self.frame) and self:_partner_ok() then
    self:send({ t = "zu", s = s.sid, n = st.n, e = self.step_end[s.sid] }) -- said again: the partner answers it if it has already gone on
    self:notify(string.format(strings.get(st.text), self:_partner_name())) -- the screen stands still: why, again
  end
end

--- This game went past step n of shared scene s: a "zu" for it that arrives now is answered (the partner missed ours)
---@param s integer scene number
---@param n integer step
function Coop:_step_done(s, n)
  self.step_done = self.step_done or {}
  self.step_done[s] = n
end

--- The joint save number of the ending in shared scene s: the highest one proposed by any game at its door
---@param s integer scene number
---@param n integer?
function Coop:_step_number(s, n)
  if n then self.step_end[s] = math.max(self.step_end[s] or 0, n) end
end

--- A new scene takes number s: the numbers are each asker's own count, so an earlier scene's steps may be under it
---@param s integer scene number
function Coop:_step_fresh(s)
  self.step_peer[s], self.step_end[s] = nil, nil
  if self.step_done then self.step_done[s] = nil end
  for _, got in pairs(self.step_seat) do got[s] = nil end
end

--- A pick group's state (`k` = its place in syms.picks; nil = 1): the host's claim table ({ h, g }; the guest's copy of it), the
--- guest's request number (claim_n) and the last one the host handled (claim_seen), the yes/no or screen in progress (pick) and the
--- park (ppark). Group 1 (Emerald's starter screen, FireRed's lab) keeps them on the client itself (the tests read w.a.claims);
--- every other group (the Fighting Dojo, Mt. Moon's fossils) keeps them in a table of its own.
---@param k? integer
---@return table
function Coop:_pst(k)
  if (k or 1) == 1 then return self end
  self.pgs = self.pgs or {}
  local s = self.pgs[k]
  if not s then
    s = { claims = {} }
    self.pgs[k] = s
  end
  return s
end

--- The partner's claim message ("sk"): to the host a guest's request { c = pick or -1, n }, to the guest the host's table
--- { h, g, n }; k names the pick group (none = 1). n numbers the guest's requests and the host echoes the last one it handled: a
--- table that answers an older request (sent before the host saw a release, still on the wire) grants nothing, or a guest that
--- released its ball and asked for it again would take it on the old grant while the host gives it to itself.
---@param msg table
function Coop:_on_claim(msg)
  local k = int(msg.k) or 1
  if k < 1 or k > 16 then return end -- no game has as many groups: a bad number must not grow the table
  local st = self:_pst(k)
  -- A host app opened again lost its own claim on a field pick (a starter is also in "sc"): the guest's copy gives it back, and
  -- the next field frame lets it go if this game never made that pick
  local o, me = int(msg.h), self:_ckey()
  if self.is_host and k > 1 and o and o >= 0 and st.claims[me] == nil then st.claims[me], self.claims_check = o, true end
  if self.trio then return self:_trio_on_claim(msg, k, st) end
  if self.is_host then
    local c = int(msg.c)
    if c == nil then return end
    st.claim_seen = int(msg.n)
    story.claim(st.claims, "g", c >= 0 and c or nil)
    self:_claims_send(k)
  else
    local h, g, n = int(msg.h), int(msg.g), int(msg.n)
    if n ~= nil and n ~= (st.claim_n or 0) then g = nil end -- the answer to an older request
    st.claims = { h = h and h >= 0 and h or nil, g = g and g >= 0 and g or nil }
  end
end

function Coop:_claims_send(k)
  local st = self:_pst(k)
  if self.trio then -- the host's table per seat (a = the balls, -1 none; m = each seat's last request handled)
    local c, n = st.claims, st.claim_seen_s or {}
    return self:send({ t = "sk", k = (k or 1) ~= 1 and k or nil, a = { c[0] or -1, c[1] or -1, c[2] or -1 }, m = { 0, n[1] or 0, n[2] or 0 } })
  end
  self:send({ t = "sk", k = (k or 1) ~= 1 and k or nil, h = st.claims.h or -1, g = st.claims.g or -1, n = st.claim_seen })
end

--- Part of the hello: the claims again. One made or let go while the connection was down reached nobody.
function Coop:_claims_hello()
  local me = self:_ckey()
  for k = 1, math.max(1, #FIELD_PICKS) do
    local st = self:_pst(k)
    self:_claim_restore(k)
    local host = nil -- guest: the host's claim as held here, for a host app opened again (Coop:_on_claim)
    if not self.is_host and k > 1 then host = st.claims[self.trio and peers.HOST_SEAT or "h"] end
    if self.is_host then
      if next(st.claims) then self:_claims_send(k) end
    elseif (st.claims[me] ~= nil or (st.claim_n or 0) > 0 or host ~= nil) and (self.hello_to or peers.HOST_SEAT) == peers.HOST_SEAT then
      st.claim_n = (st.claim_n or 0) + 1
      self:send({ t = "sk", k = k ~= 1 and k or nil, c = st.claims[me] or -1, n = st.claim_n, h = host,
        d = self.trio and st.took ~= nil and st.took == st.claims[me] or nil })
    end
  end
end

-- The pick of group `k` closed with a ball still wanted: it was given. `took` is that fact, whatever the host's table says later.
function Coop:_took(k)
  local st = self:_pst(k)
  st.took, st.took_at, st.took_tries = st.pick and st.pick.want, nil, 0
  if st.took and (k or 1) > 1 then self:_pick_keep(k, st.took) end
end

-- Which object of a field pick (groups 2 up; the starter is in the party) this game took, kept in the save: the claims live in
-- the apps' memory, and with both closed nothing else said whose it was. In the save home: u16 magic at +PICK_OFF, then a byte
-- per group = the object + 1 (0 none).
M.PICK_OFF, M.PICK_MAGIC, M.PICK_KEPT = 0x6C, 0x4B50, 4 -- groups 2..5

function Coop:_pick_home(k)
  if k < 2 or k > M.PICK_KEPT + 1 then return nil end
  local home = K.SB1_UNUSED and self.save:sb1() and self.save:home()
  if home then return home + M.PICK_OFF, home + M.PICK_OFF + 2 + (k - 2) end
end

function Coop:_pick_keep(k, obj)
  local m, magic, at = self.env.mem, self:_pick_home(k)
  if not magic then return end
  if m.read16(magic) ~= M.PICK_MAGIC then
    for i = 0, M.PICK_KEPT - 1 do m.write8(magic + 2 + i, 0) end
    m.write16(magic, M.PICK_MAGIC)
  end
  m.write8(at, obj + 1)
end

-- This game made the pick of group `k` (the starter in the party, the group's flag or var set)
function Coop:_pick_made(k)
  local g = FIELD_PICKS[k]
  if k == 1 then return self.env.mem.read8(A.gPlayerPartyCount) > 0 end
  if g.done_var then return self.save:var(g.done_var - policy.VARS_START) == g.done_value end
  if g.done_flag then return self.save:flag(g.done_flag) == 1 end
  return true
end

-- A pick the loaded game made and this app does not remember (opened again): its claim is this player's once more. Only in a
-- room, where this player's place in the claim table is known. True when it came back.
---@return boolean?
function Coop:_claim_restore(k)
  if not (self.in_room and self.ingame) then return end
  local m, magic, at = self.env.mem, self:_pick_home(k)
  if not magic or m.read16(magic) ~= M.PICK_MAGIC or not self:_pick_made(k) then return end
  local obj = m.read8(at) - 1
  local st, who = self:_pst(k), self:_ckey()
  if obj < 0 or st.claims[who] == obj then return end
  st.claims[who], st.took, st.took_at, st.took_tries = obj, obj, nil, 0
  return true
end

--- Three players, a guest: a ball this game was given and the host's table lacks is told as a fact ("sk" with d). Two seats that chose
--- with the connection down may have the same one: refused as a request, the third player's ball would never be known.
function Coop:_took_tick()
  if not self.trio or self.is_host or not self:_lockstep() then return end
  for k = 1, math.max(1, #FIELD_PICKS) do
    local st = self:_pst(k)
    if st.took ~= nil and st.claims[self.seat] ~= st.took and st.took_tries < M.TOOK_TRIES
        and (st.took_at == nil or self.frame - st.took_at >= M.CLAIM_AGAIN) and (k > 1 or self.env.mem.read8(A.gPlayerPartyCount) > 0) then
      st.took_at, st.took_tries, st.claim_n = self.frame, st.took_tries + 1, (st.claim_n or 0) + 1
      self:send({ t = "sk", k = k ~= 1 and k or nil, c = st.took, n = st.claim_n, d = true })
    end
  end
end

--- A seat of three that left the room for good keeps nothing in the picks: the ball it was looking at, or had taken, is free for
--- those who play on and for whoever takes the seat. Each game drops it on the relay's news; a room of two needs nothing, its
--- newcomer lets go of the claim itself.
---@param s integer the seat
function Coop:_claims_drop(s)
  for k = 1, math.max(1, #FIELD_PICKS) do
    local st = self:_pst(k)
    st.claims[s] = nil
    if st.claim_seen_s then st.claim_seen_s[s] = nil end
  end
end

--- This game leaves the room: the claims held here were that room's. A pick the save made is claimed again with the next room's
--- hello (`_claim_restore`), a choice open now with the next frame.
function Coop:_claims_forget()
  for k = 1, math.max(1, #FIELD_PICKS) do
    local st = self:_pst(k)
    st.claims, st.claim_seen, st.claim_seen_s = {}, nil, nil
  end
end

--- The host of a room of two left and this game is the host now: its claim is the table's "h" from here on. The one held
--- there was the old host's, who gets it back as a guest from its own save (`_claim_restore`), if it made that pick.
function Coop:_claims_promoted()
  if self.trio then return end -- seats never change
  for k = 1, math.max(1, #FIELD_PICKS) do
    local st = self:_pst(k)
    st.claims, st.claim_seen = { h = st.claims.g }, nil
  end
end

--- The partner left the room on purpose: a choice open here is this player's alone, and the host's table holds nothing for the guest
--- that left. The next one may be a game that never asked for a ball and says nothing about it; the same one back claims again what its
--- save made (`_claim_restore`, "sc" for the starter).
function Coop:_claims_quit()
  local function drop(st)
    st.known = nil
    if self.is_host then st.claims.g, st.claim_seen = nil, nil end
  end
  drop(self) -- group 1
  for _, st in pairs(self.pgs or {}) do drop(st) end
end

M.TOOK_TRIES = 20 -- times a ball already given is told to a host whose table lacks it (an older version of the mod never takes it)
M.CLAIM_AGAIN = 30 -- frames between two requests of a guest's claim the host has not granted yet

--- Every frame (also outside the overworld): the exclusive pick (story.PICK, the starter screen). A on a ball opens the
--- game's confirm: that is this player's claim; B back to the balls releases it; YES makes it final. The partner's claim (or
--- its starter) is the taken ball: A on it is refused by the stub with the native SE_FAILURE (STARTER_TAKEN), and so is YES
--- on a ball the partner holds (PICK_REFUSE 2); YES waits silently (PICK_REFUSE 1) while this player's claim is not granted.
function Coop:_pick_tick()
  local m, box = self.env.mem, self.box
  local pk = self.pick
  local taken, refuse = 0, 0
  -- A press the stub refused makes only a sound: told once per press. The box still holds what the stub read this frame.
  local down = m.read16(A.gMain + HELD_KEYS) & KEY_A ~= 0
  local pressed = down and not self.pick_a
  self.pick_a = down
  local refused = pressed and box:u8("PICK_REFUSE") == 2
  local on_ball, group -- the ball asked for, for the name in the notice
  if PICK.screen and m.read32(A.gMain + 4) == PICK.screen then
    pk = pk or {}
    self.pick = pk
    local t = pk.slot and A.gTasks + pk.slot * TASK_SIZE
    if not (t and m.read8(t + 4) ~= 0) then -- find the balls' task
      pk.slot, t = nil, nil
      for i = 0, TASK_COUNT - 1 do
        local a = A.gTasks + i * TASK_SIZE
        if m.read8(a + 4) ~= 0 and m.read32(a) == PICK.choose then
          pk.slot, t = i, a
          break
        end
      end
    end
    if t then
      local f = m.read32(t)
      local sel = PICK.sel and m.read16(m.read32(PICK.sel[1]) + PICK.sel[2]) or m.read16(t + 8)
      local want, confirm, on = nil, nil, nil
      on_ball = sel
      -- A on a ball shown taken leaves the screen on the balls
      if pressed and not PICK.sel and f == PICK.choose and (box:u8("STARTER_TAKEN") >> sel) & 1 == 1 then refused = true end
      if PICK.sel and (f == PICK.choose or f == PICK.move) then
        on = sel -- a hack's screen: the stub cannot read its cursor, so the partner's ball is refused through PICK_REFUSE
      elseif PICK.sel then -- the confirm gives on A at once; past it the pick is final
        want = sel
        if f == PICK.confirm then confirm = { sel = sel, yes = true } end
      elseif f ~= PICK.choose then -- A was pressed on ball sel: on the way to (or in) the confirm, the same task
        want = sel
        confirm = { sel = sel, yes = f == PICK.confirm and m.read8(STORY_NAMES.sMenu + 2) == 0 }
      end
      self:_claim(pk, want)
      taken, refuse = self:_pick_box(nil, want, confirm, on)
    end
  elseif FIELD_PICKS[1] then
    self:_sc_early()
    if refused then on_ball, _, group = self:_field_confirm() end
    taken, refuse = self:_field_pick()
  elseif pk then
    self:_took(1)
    self.pick, self.known = nil, nil -- the screen is over: a claim made is the pick now (kept)
  end
  self:_took_tick()
  -- over the game at once (the game's own box waits for a free player, and this one is in a menu)
  if refused then self.env.notify(string.format(strings.get("note.pick_taken"), self:_ball_holder(group, on_ball))) end
  if box:u8("STARTER_TAKEN") ~= taken then box:set_u8("STARTER_TAKEN", taken) end
  if box:u8("PICK_REFUSE") ~= refuse then box:set_u8("PICK_REFUSE", refuse) end
end

--- Who has ball `sel` of group `k`, for the notice: with three it is not always the nearest player.
---@param k integer?
---@param sel integer?
function Coop:_ball_holder(k, sel)
  if self.trio and sel then
    for s, ball in pairs(self:_trio_balls(k)) do
      if s ~= self.seat and ball == sel then return string.format(strings.get("note.player"), s + 1) end
    end
  end
  return self:_partner_name()
end

--- This player's claim in group `k` (nil = 1; nil claim = none) changes to `want`, or is asked again.
---@param pk table this player's pick record { want, at } of the group
---@param want integer? the ball wanted, nil to release
---@param k? integer
function Coop:_claim(pk, want, k)
  local who = self:_ckey()
  local st = self:_pst(k)
  if not self:_lockstep() then -- alone, or free mode: the claim is this game's own
    st.claims[who] = want
    pk.want = want
    return
  end
  if self.is_host then
    if want ~= pk.want or st.claims[who] ~= want then
      pk.want = want
      local before = st.claims[who]
      if self.trio then story.trio_claim(st.claims, who, want, PICK_N[k or 1]) else story.claim(st.claims, "h", want) end
      if st.claims[who] ~= before then self:_claims_send(k) end
    end
  elseif want ~= pk.want or (want ~= nil and st.claims[who] ~= want and self.frame - (pk.at or 0) >= M.CLAIM_AGAIN) then
    if want ~= pk.want then -- a new request (asking again keeps its number): the grant held so far is no longer this claim's
      st.claim_n = (st.claim_n or 0) + 1
      st.claims[who] = nil
    end
    pk.want, pk.at = want, self.frame
    self:send({ t = "sk", k = (k or 1) ~= 1 and k or nil, c = want or -1, n = st.claim_n })
  end
end

--- A game just loaded or begun lets go of the picks it has not made: a claim of the game it replaced would keep that
--- choice from the partner. One it has made (the starter in the party, the group's flag or var set) stays.
function Coop:_claims_recheck()
  for k = 1, math.max(1, #FIELD_PICKS) do
    local st, made = self:_pst(k), self:_pick_made(k)
    local mine = st.claims[self:_ckey()]
    if not made then st.took = nil end
    if self:_claim_restore(k) and self:_lockstep() then -- told now; a connection that is down tells it with the next hello
      if self.is_host then self:_claims_send(k)
      else
        st.claim_n = (st.claim_n or 0) + 1
        self:send({ t = "sk", k = k, c = st.claims[self:_ckey()], n = st.claim_n, d = true })
      end
    end
    -- a guest says it even when it remembers none: an app opened again forgot the claim the host still holds
    if not made and (mine ~= nil or not self.is_host) then
      if not self.is_host and not self:_lockstep() then st.claim_n = (st.claim_n or 0) + 1 end -- told with the next hello
      self:_claim({ want = mine or -1 }, nil, k)
    end
  end
end

--- This player's granted claim in group `k` (nil = 1) and the partner's claim, or for group 1 its starter (nil = none).
---@param k? integer
---@return integer? mine
---@return integer? other
function Coop:_claimed(k)
  local st = self:_pst(k)
  if self.trio then return st.claims[self.seat], self:_trio_balls(k) end
  local me, other = self.is_host and "h" or "g", self.is_host and "g" or "h"
  local o = self:_partner_ok() and st.claims[other] or nil
  if o == nil and (k or 1) == 1 and self:_partner_ok() and self.peer_sc then o = self.peer_sc.p or self.peer_sc.k end
  return st.claims[me], o
end

-- ---- the pick for three -----------------------------------------------------------
-- The same claims, one entry per seat: claims = { [seat] = ball }. A guest asks the host (sk { c, n }: peers.TO_HOST), the host
-- decides with story.trio_claim and tells both guests its whole table (sk { a = the three balls, m = each guest's last request
-- handled }). Host first: seat 1's YES waits for seat 0's ball, seat 2's for both, and seat 2 can hold only the ball they left.

-- This game's key in a claim table
function Coop:_ckey()
  if self.trio then return self.seat end
  return self.is_host and "h" or "g"
end

function Coop:_trio_on_claim(msg, k, st)
  if self.is_host then
    local f, c = int(msg.from), int(msg.c)
    if c == nil or not peers.valid_seat(f) or f == self.seat then return end
    st.claim_seen_s = st.claim_seen_s or {}
    st.claim_seen_s[f] = int(msg.n)
    local held = self:_trio_balls(k)
    held[f] = st.claims[f]
    if (k or 1) == 1 and held[self.seat] == nil then local me = self:_starters(); held[self.seat] = me.p or me.k end
    if msg.d == true and c >= 0 then st.claims[f] = c -- it has it already, taken while its connection was down: a fact, not a request
    elseif story.trio_claim(held, f, c >= 0 and c or nil, PICK_N[k or 1]) then st.claims[f] = held[f] end
    return self:_claims_send(k)
  end
  local a, m = msg.a, msg.m
  if type(a) ~= "table" or int(msg.from) ~= peers.HOST_SEAT then return end
  local t = {}
  for s = 0, peers.SEATS - 1 do
    local b = int(a[s + 1])
    t[s] = b and b >= 0 and b <= 7 and b or nil
  end
  local n = type(m) == "table" and int(m[self.seat + 1])
  if n ~= nil and n ~= (st.claim_n or 0) then t[self.seat] = nil end -- the answer to an older request
  st.claims = t
end

--- The other seats' "sc" records ({ [seat] = sc }), the present ones only.
---@return table<integer, table>
function Coop:_trio_scs()
  local out = {}
  if not self.peers then return out end
  for _, s in ipairs(self:_trio_present()) do out[s] = self.peers[s].sc end
  return out
end

-- Every seat's ball in group k as this game knows it: the claim table, and for group 1 the starter a seat already has ("sc"),
-- which a reload or a late join keeps when the claims are gone. This game's own entry is its own claim.
function Coop:_trio_balls(k)
  local st, out = self:_pst(k), {}
  if not self:_partner_ok() then out[self.seat] = st.claims[self.seat]; return out end
  for s = 0, peers.SEATS - 1 do out[s] = st.claims[s] end
  if (k or 1) == 1 then -- a starter in the party is newer than any claim of that seat
    for s, sc in pairs(self:_trio_scs()) do out[s] = sc.p or sc.k or out[s] end
  end
  return out
end

--- The ball seats 0 and 1 left (seat 2's slot, the rival's ball), or nil while one of them has none.
---@return integer?
function Coop:_trio_leftover() return story.trio_leftover(self:_trio_balls()) end

--- STARTER_TAKEN and PICK_REFUSE for group `k` with this player's ball `want` (nil = none) and the confirm (nil = closed).
---@param k? integer
---@param want integer?
---@param confirm table? { sel, yes } of the open confirm
---@param on any
function Coop:_pick_box(k, want, confirm, on)
  local mine, other = self:_claimed(k)
  local granted = mine ~= nil and mine == want
  -- A connection lost in the middle of the choice comes back in seconds: what the others held when it went is still theirs, or this
  -- player takes a ball twice (and with three no ball is "the one left over" for the third). Kept until this choice is over.
  local st = self:_pst(k)
  if want ~= nil or on ~= nil or st.pick then
    if self:_lockstep() then st.known = other
    elseif not self.free and st.known ~= nil then
      local held = type(st.known) == "table" and story.trio_others(st.known, self.seat, PICK_N[k or 1]) or st.known
      return story.pick_box(mine, granted, held, confirm, on)
    end
  end
  if self.trio then
    if not (self:_lockstep() and self:_partner_ok()) then return story.pick_box(mine, granted, nil, confirm, on) end
    return story.trio_pick_box(other, self.seat, granted, confirm, on, PICK_N[k or 1])
  end
  return story.pick_box(mine, granted, other, confirm, on)
end

-- ---- the fourth starter ----------------------------------------------------
-- Seat 2 takes the ball seats 0 and 1 left, but its own game gives a fourth species there: the player picks it on a card (the game's
-- own multichoice, the species' names from the ROM in force) the first time they are free with no starter, and from the moment the
-- left-over ball is known its starter sites (Emerald's sStarterMon entry, FireRed's ball script, the hacks' sites: story.fourth_sites)
-- hold that species in this game's ROM copy, written again every tick until the party has its starter, then given back. The rival
-- keeps the duo's rule (the left-over ball's own species: his sites are never touched). B on the card asks again later; a give with
-- no answer yet gives the list's first. Never in a duo, never on seats 0 and 1.
M.FOURTH_AGAIN = 1800 -- frames before a card closed with B is shown again
-- false: no card and no write (a bench game that is not about the starter: a debug state with no Pokemon on a later map, which no
-- real save reaches, would otherwise get the card at once)
M.FOURTH_CARD = true

-- The three species of the card: the randomizer's own draw while rnd_starters is on, else the family's (story.FOURTH), or nil
function Coop:_fourth_list()
  if self.fourth_set == nil then self.fourth_set = story.fourth_set(require("lib.romselect").current) or false end
  if not self.fourth_set then return nil end
  local P = self.tweaks:_rnd_plan(self:_rules())
  local ids = {}
  for i, e in ipairs(self.fourth_set) do ids[i] = P.rnd_fourth and P.rnd_fourth[i] or e.id end
  if rnd.picked(self:_rules()) and P.rnd_starters then -- never one of the three in force: the own one they displaced
    local force, listed, own, spare = {}, {}, {}, {}
    for _, s in ipairs(P.rnd_starters) do force[s] = true end
    for _, id in ipairs(ids) do listed[id] = true end
    for i, s in ipairs(self.tweaks:_orig("rnd_starters")) do own[rnd.STARTER_SLOT[i]] = s end
    for _, s in ipairs(own) do if not (force[s] or listed[s]) then spare[#spare + 1] = s end end
    for i, id in ipairs(ids) do if force[id] then ids[i] = table.remove(spare, 1) or id end end
  end
  return ids
end

local function rd16(m, a) return m.read8(a) | m.read8(a + 1) << 8 end

-- This game's sites of ball t hold species sp (the originals kept once, for the release)
function Coop:_fourth_hold(f, t, sp)
  if f.ball ~= nil and f.ball ~= t then self:_fourth_release(f) end
  f.addrs = f.addrs or rnd.starter_addrs()
  local m, w = self.env.mem, self.env.rom_write8
  local ok = #f.addrs > 0
  for _, i in ipairs(story.fourth_sites(#f.addrs, rnd.STARTER_SLOT, t + 1)) do
    local a = f.addrs[i]
    local cur = rd16(m, a)
    if cur ~= sp then
      f.orig = f.orig or {}
      if f.orig[a] == nil then f.orig[a] = cur end
      w(a - loader.ROM_BASE, sp & 0xFF); w(a + 1 - loader.ROM_BASE, sp >> 8)
      ok = ok and rd16(m, a) == sp
    end
  end
  if f.species ~= sp or f.ball ~= t then
    self.env.log(string.format("fourth starter: ball %d gives species %d here%s", t, sp, ok and "" or " (not written)"))
  end
  f.ball, f.species = t, sp
end

-- The sites back to what they held before the fourth
function Coop:_fourth_release(f)
  local w = self.env.rom_write8
  for a, v in pairs(f.orig or {}) do w(a - loader.ROM_BASE, v & 0xFF); w(a + 1 - loader.ROM_BASE, v >> 8) end
  if f.orig and next(f.orig) then self.env.log("fourth starter: the starter sites hold their own species again") end
  f.orig, f.ball = nil, nil
end

--- Every frame: the fourth starter's card and the write.
function Coop:_fourth_tick()
  if not (M.FOURTH_CARD and self.trio and self.seat == 2 and self.ingame and self.save:sb1() and loader.installed(self.env)) then return end
  local f = self.fourth
  if not (f and (f.life == self.life or f.orig)) then
    -- each loaded game decides once: a save already past its starter when first seen here (FLAG_SYS_POKEMON_GET set) never
    -- shows the card, whatever its party (a game under way, a bench state)
    f = { life = self.life, past = K.FLAG_SYS_POKEMON_GET == nil or self.save:flag(K.FLAG_SYS_POKEMON_GET) == 1 }
    self.fourth = f
  end
  local m = self.env.mem
  -- this game's own party says when its starter came: FLAG_SYS_POKEMON_GET is shared (the flag sync brings it from the first
  -- partner who got one, while this player still chooses)
  if f.past or m.read8(A.gPlayerPartyCount) > 0 then
    if f.orig then self:_fourth_release(f) end
    return
  end
  local ids = self:_fourth_list()
  if not ids then return end
  if f.card then
    if f.card.over then
      if f.card.r then
        f.pick = f.card.r + 1
        self.env.log(string.format("fourth starter: species %d picked on the card", ids[f.pick]))
      end
      f.card, f.at = nil, self.frame
    end
  elseif f.pick == nil and (f.at == nil or self.frame - f.at >= M.FOURTH_AGAIN) and self:_gbox_free() and not self.gbox.showing then
    local names = {}
    for i, id in ipairs(ids) do names[i] = species_name(m, id) end
    local o = { head = strings.get(story.FOURTH_PICK), labels = names }
    if self.trade:pick_card(o) then f.card = o end
  end
  local t = self:_lockstep() and self:_trio_leftover()
  if t then self:_fourth_hold(f, t, ids[f.pick or 1]) end
end

-- ---- the exclusive picks in the field (FIELD_PICKS: FireRed's Oak's lab; the Fighting Dojo and Mt.
-- Moon's fossils) ------------------------------------------------------------------------------------
-- Each ball is its own field script, each player's own (kind 3 of the one-time table: no shared scene, no lock-step), so both
-- players choose at the same time, each in their own game. The ball's yes/no ("So, you want the <starter>?") is the claim, as
-- Emerald's confirm screen is: the same claims (`sk`, the host decides, one table per group), the same story.pick_box and the
-- same PICK_REFUSE in the stub (patches/games/frlg.c starter_refuse: YES on the partner's ball is refused with the native "no"
-- sound, YES on a ball not granted yet waits). YES makes the claim the pick; NO (or B) lets the ball go.
local SCRIPT_YESNO = N("Task_HandleYesNoInput")
local function in_range(p, rs)
  for _, r in ipairs(rs) do
    if p >= r[1] and p < r[2] then return r end
  end
  return nil
end

-- The ball this player is asked about (its index), whether the cursor is on YES and the ball's group, or nil outside a ball's
-- yes/no. The index is the confirm range's own (idx) or, for a group that keeps it in a var (Oak's balls), that var.
function Coop:_field_confirm()
  local m = self.env.mem
  if not SCRIPT_YESNO or not self.save:overworld() or m.read8(STATUS) ~= 1 then return nil end
  local open = false
  for i = 0, TASK_COUNT - 1 do
    local a = A.gTasks + i * TASK_SIZE
    if m.read8(a + 4) ~= 0 and m.read32(a) == SCRIPT_YESNO then open = true break end
  end
  if not open then return nil end
  -- the yes/no runs in the msgbox's std script: the ball's confirm is the script pointer or a return address
  local ptrs = { m.read32(CTX + 8) }
  for i = 0, math.min(m.read8(CTX), 20) - 1 do ptrs[#ptrs + 1] = m.read32(CTX + 0xC + i * 4) end
  for k, g in ipairs(FIELD_PICKS) do
    for _, p in ipairs(ptrs) do
      local r = in_range(p, g.confirm)
      if r then
        local v = r.idx or (g.sel_var and self.save:var(g.sel_var - policy.VARS_START))
          or (g.sel_facing and g.sel_facing[m.read16(FACING)]) -- the ball is the way the player faces
        if not v or v >= PICK_N[k] then return nil end
        return v, m.read8(STORY_NAMES.sMenu + 2) == 0, k
      end
    end
  end
  return nil
end

--- Every frame (FIELD_PICKS): the claim from the ball's yes/no.
---@return integer taken STARTER_TAKEN
---@return integer refuse PICK_REFUSE
function Coop:_field_pick()
  local sel, yes, k = self:_field_confirm()
  local taken, refuse
  if sel then
    local st = self:_pst(k)
    local pk = st.pick or {}
    st.pick, pk.sel = pk, sel
    self:_claim(pk, sel, k)
    taken, refuse = self:_pick_box(k, sel, { sel = sel, yes = yes })
  end
  local me = self:_ckey()
  for j = 1, #FIELD_PICKS do
    local st = self:_pst(j)
    if st.pick and j ~= k then
      -- the yes/no closed: YES (VAR_RESULT 1, only reachable while the claim was granted) keeps the claim, the pick now
      if self.env.mem.read16(A.gSpecialVar_Result) ~= 1 then self:_claim(st.pick, nil, j) end
      self.env.log(string.format("field pick: ball %d %s%s", st.pick.sel or -1, st.claims[me] and "taken" or "let go",
        j == 1 and "" or " (group " .. j .. ")"))
      self:_took(j)
      st.pick, st.known = nil, nil
    end
  end
  if taken then return taken, refuse end
  if self.trio then return (self:_pick_box(nil, nil, nil)), 0 end
  local _, other = self:_claimed()
  return other and 1 << other or 0, 0
end

--- A group's number in the step barrier as the partners know it. It is made from a script's address, so between two languages
--- it is that script's position in the family's reference (lib/coop/langs.lua): the same number in every game.
---@param k integer the group
---@return integer
function Coop:_pick_sid(k)
  return self:_lang_ref(PICK_SID[k]) or PICK_SID[k]
end

--- The partner parked on a pick ("zu") that this game closed earlier, without them (they were not connected, or joined later):
--- the "already picked" flag is each player's own, so only an answer releases them. `c` marks it: an answer is never answered.
---@param sid integer the group's id in the barrier
function Coop:_field_answer(sid)
  if not self.save:sb1() then return end
  for k, g in ipairs(FIELD_PICKS) do
    local pp = self:_pst(k).ppark
    if self:_pick_sid(k) == sid and g.done_flag and (not pp or pp.done) and self.save:flag(g.done_flag) == 1 then
      self:send({ t = "zu", s = sid, n = 1, c = 1 })
    end
  end
end

-- A partner parked at a pick says so ("zu") and says it again every again.EVERY frames: heard longer ago than this, not waiting
M.PARK_HEARD = again.EVERY + 120

--- A partner's "zu" that is no answer: at a field pick this game has still to make, they are parked and wait for this player.
---@param sid integer the group's id in the barrier, or a shared scene's number (ignored)
---@param from integer? sending seat
function Coop:_park_heard(sid, from)
  for k, g in ipairs(FIELD_PICKS) do
    if self:_pick_sid(k) == sid and not self:_pst(k).ppark
      and not (g.done_flag and self.save:sb1() and self.save:flag(g.done_flag) == 1) then
      self.park_heard = self.park_heard or {}
      self.park_heard[self.trio and from or 0] = self.frame
    end
  end
end

--- True while the partner drawn on ghost `slot` is parked at a pick waiting for this player: they cannot step aside, and the tile
--- they stand on may be the only way to what is left to choose.
---@param slot integer 1 or 2
---@return boolean
function Coop:_waits_for_me(slot)
  local heard = self.park_heard
  if not heard then return false end
  local seat = 0
  if self.trio and self.seat then seat = peers.ghost_seat(self.seat, slot) end
  local at = heard[seat]
  return at ~= nil and self.frame - at <= M.PARK_HEARD
end

--- After the pick, both games wait for each other at the same point, before the script writes what closes the choice for both:
--- the lab's rival walking to his ball (a native waitmovement) before the shared var (done_var), the dojo's "received" message
--- before the shared flag, the fossil's short delay before the other one is taken (done_flag). The first one there parks
--- on the stand-in of the per-player step barrier (_step_tick: waitstate; goto itself), says so ("zu" for the group) and shows
--- story.wait_choice; it goes on with the partner's "zu", once the shared var or flag shows the partner already went on, or
--- when the partner is gone past SCENE_GRACE. Alone or in free mode nothing parks. A park range marked after_yes (the root
--- itself, whose lock is a native wait before the yes/no) holds only once this player kept a claim in the group.
function Coop:_field_park_tick()
  self:_rival_tick()
  self:_field_gate()
  for k, g in ipairs(FIELD_PICKS) do self:_field_park(k, g) end
end

-- ---- the shared starter -------------------------------------------------------------
-- The rival takes the third ball in both games: Player 1 picks first (the guest waits at the ball's lock), both give, both wait
-- after the give, then the line is decided from the two picks and the 30 compares of the rival's scripts follow it.

-- Every frame: the ROM copy's redirect follows VAR_COOP_RIVAL (on while a line is held; a reload of a save or a new game restores)
function Coop:_rival_tick()
  if not self.rival or not self.save:sb1() then return end
  self.rival:tick(self.save:var(K.VAR_COOP_RIVAL - policy.VARS_START), self.save:var(STARTER_VAR))
end

-- ---- the siblings' pages (lib/sibtext.lua) -----------------------------------------------------
--- This player's name as the game keeps it, in hex (1-7 bytes of its charset), or nil before it is chosen: "hi" carries it (protocol.md).
---@return string?
function Coop:_my_nm()
  local m = self.env.mem
  local p = m.read32(A.gSaveBlock2Ptr)
  if p >> 24 ~= 2 then return nil end -- not a pointer into the EWRAM yet
  local n = m.readRange(p, 7):match("^[^\255]*")
  local hex = n:gsub(".", function(c) return string.format("%02x", c:byte()) end)
  return sibtext.name_ok(hex) and hex or nil
end

-- The names of the siblings this game plays with now (bytes of the game's charset, in seat order), or nil: alone, a partner whose name
-- is not known yet, or this player's own not chosen. A duo gives one name, a trio two (one while a seat is away).
function Coop:_sib_names()
  if not (self.ingame and self:_my_nm()) then return nil end
  local out = {}
  if self.trio and self.peers then
    for _, s in ipairs(self:_trio_present()) do
      local b = self.peers[s].hi and sibtext.name_ok(self.peers[s].hi.nm)
      if not b then return nil end
      out[#out + 1] = b
    end
  elseif self:_partner_ok() then
    local b = self.peer_hi and sibtext.name_ok(self.peer_hi.nm)
    if not b then return nil end
    out[1] = b
  end
  return #out > 0 and out or nil
end

--- The home town's name from the ROM's map names (bytes of the game's charset), or nil.
function Coop:_home_town()
  local m = self.env.mem
  local header = duel.home_header(m, invite.group_list(m.read32, duel.HOME.group))
  return header and duel.town(m, { header = header, entries = invite.REGION_ENTRIES, names = invite.MAP_NAMES,
    first = invite.NAMES_FIRST, count = invite.NAMES_N })
end

-- The League's text with the hint is on screen (the script's text pointer is our slot): the hint is said, and the game's own
-- save in the Hall of Fame keeps the mark, so it is not said again back home.
function Coop:_league_hint_seen()
  if not (self.sib_hints and next(self.sib_hints)) or duel.hinted(self.save) then return end
  local m = self.env.mem
  if m.read8(A.sGlobalScriptContextStatus) == 2 then return end
  local at = m.read32(CTX + 0x64)
  for i in pairs(self.sib_hints) do
    if at == sibtext.slot_of(self.sib.data, i) then duel.set_hinted(self.save) end
  end
end

--- Every 8 frames: the pages of the beats follow who is here (sibtext flips them only while no script runs). Nobody comes, goes or
--- reads a page faster than that, and on every frame it was a quarter of what a pair battle costs.
function Coop:_sib_tick()
  local sib = self.sib
  if not sib or self.sib_key and self.frame % 8 ~= 0 then return end
  local names = self:_sib_names()
  local pages
  if names then
    -- the Final Duel's hint follows the rule alone (the host's, alike in both games): the pages must be as many in both
    local hint = self:_rules().final_duel and true or false
    local key = table.concat(names, "|") .. "/" .. #names .. (hint and "/duel" or "")
    if self.sib_key ~= key then
      self.sib_key, self.sib_pages, self.sib_hints = key, {}, {}
      local town = hint and self:_home_town()
      for i, b in ipairs(sib.data.beats) do
        local page = sibtext.page(b.id, names)
        if page and town and sibtext.LEAGUE[b.id] then
          local with = page .. sibtext.league_hint(town)
          if sib:fits(i, with) then page, self.sib_hints[i] = with, true end
        end
        self.sib_pages[b.id] = page
      end
    end
    pages = self.sib_pages
    self:_league_hint_seen()
  end
  sib:tick(pages, self.env.mem.read8(A.sGlobalScriptContextStatus) == 2)
end

-- Whether the host-first gate holds the guest at a ball's root now: the root it stands on, or nil
function Coop:_gate_root()
  local g = FIELD_PICKS[1]
  if not self.rival or self.is_host or not g or not g.done_var then return nil end
  local m = self.env.mem
  if m.read8(CTX + 1) ~= 2 or not self:_lockstep() or not self.save:overworld() then return nil end
  local sc = self.peer_sc
  if self.trio then sc = story.trio_gate_open(self.seat, self:_trio_scs()) and { p = 0 } or nil end -- seat 2 waits for 0 and 1
  return story.gate_holds(self.save:var(g.done_var - policy.VARS_START), g.gate_value, sc, m.read32(CTX + 8), g.roots)
end

-- The guest at a ball's lock while the host has not given its starter: the root's own message becomes "waiting for the host"
-- (data[0] = our text, the script pointer = the root's callstd), then the root's release; end. Said again on the next talk.
function Coop:_field_gate()
  local root = self:_gate_root()
  if not root then return end
  local m = self.env.mem
  local cs = self.rival:root_callstd(root)
  if not cs then
    if not self.gate_nocs then
      self.gate_nocs = true
      self.env.log("field pick: no message to turn into the wait at the ball 0x" .. string.format("%08X", root) .. ": the claim refusal stays")
    end
    return
  end
  local text = self.gbox:steps(string.format(strings.get("story.wait_choice"), self:_partner_name()))[1] or ""
  local tb = mailbox.ADDR + mailbox.OFF.TR_TEXT
  text = text:sub(1, gamebox.BYTES) .. "\255"
  for i = 1, #text do m.write8(tb + i - 1, text:byte(i)) end
  m.write32(CTX + 0x64, tb)
  m.write32(CTX + 8, cs)
  self.env.log(string.format("field pick: waiting for the host (ball %d)", FIELD_PICKS[1].roots[root]))
end

-- The line of the rival, decided once when both have the Pokemon (the park's release) or at once where nobody waits: VAR_COOP_RIVAL,
-- the vars the ball's script would have set for his ball, and the redirect of the compares. Only when a partner was in the room.
function Coop:_rival_decide()
  local rv, g = self.rival, FIELD_PICKS[1]
  if not rv or not self.seen then return false end
  local cv = K.VAR_COOP_RIVAL - policy.VARS_START
  if (self.save:var(cv) or 0) ~= 0 then return false end
  local a = self.save:var(STARTER_VAR)
  if not a or a > 2 then return false end
  local b, R
  if self.trio then -- the rival takes the ball seats 0 and 1 left, in all three games
    local l
    for _, sc in pairs(self:_trio_scs()) do l = l or sc.l end
    R = story.trio_line(self.seat, a, self:_trio_balls(), l)
  else
    _, b = self:_claimed()
    R = story.decide_line(a, b, self.peer_sc and self.peer_sc.l)
  end
  local root
  for addr, i in pairs(g.roots) do if i == R then root = addr end end
  local sv = root and rv:root_setvars(root)
  self.save:write_var(cv, R + 1)
  self.save:write_var(g.sel_var - policy.VARS_START, sv and sv[1][2] or R)
  if sv then
    self.save:write_var(sv[3][1] - policy.VARS_START, sv[3][2])
    self.save:write_var(sv[4][1] - policy.VARS_START, sv[4][2])
  end
  rv:tick(R + 1, a)
  self.env.log(string.format("rival line: own ball %d, partner's %s -> the rival takes ball %d (line %d, %d sites)", a, tostring(b),
    story.ball_of_line(R), R, rv:patched()))
  return true
end

-- The park ranges of a group: Oak's lab with the shared starter parks after the give (ChoseStarter up to the rival's walk), only
-- once the party holds the Pokemon; every other group at its own ranges.
function Coop:_park_ranges(k, g)
  if not (self.rival and k == 1) then return g.park end
  if self.rival_range == nil then self.rival_range = self.rival:give_range() or false end
  if not self.rival_range then return g.park end -- no ChoseStarter found: today's park
  if self.env.mem.read8(A.gPlayerPartyCount) == 0 then return {} end
  return { self.rival_range }
end

--- True while this game's script is parked in the field until the partner has made their own choice (`_field_park`)
---@return boolean
function Coop:_field_parked()
  local m = self.env.mem
  if m.read8(STATUS) ~= 1 then return false end
  local pp = self.ppark
  for _, st in pairs(self.pgs or {}) do
    if st.ppark and not st.ppark.done then pp = st.ppark end
  end
  return pp ~= nil and not pp.done and m.read32(CTX + 8) == pp.stand + 1
end

function Coop:_field_park(k, g)
  local m = self.env.mem
  local st = self:_pst(k)
  local sid = self:_pick_sid(k)
  local pp = st.ppark
  local tag = k == 1 and "" or " (group " .. k .. ")"
  if pp and not pp.done and m.read8(STATUS) == 2 then st.ppark, pp = nil, nil end -- its script is gone (a reset, a whiteout)
  if pp and pp.done then
    if m.read8(STATUS) == 2 then st.ppark = nil end -- the script ended: a later pick (another save) may park again
    return
  end
  if not pp then
    if self.rival and k == 1 and self.save:overworld() and m.read8(CTX + 1) == 2 and not (self:_lockstep() and self:_partner_ok())
        and in_range(m.read32(CTX + 8), self:_park_ranges(k, g)) then
      self:_rival_decide() -- nobody to wait for: the line is decided at the same point
    end
    if not (self:_lockstep() and self:_partner_ok()) or not self.save:overworld() then return end
    if m.read8(CTX + 1) ~= 2 then return end
    local r = in_range(m.read32(CTX + 8), self:_park_ranges(k, g))
    if not r then return end
    if r.after_yes and (st.pick or st.claims[self:_ckey()] == nil) then return end
    local stand = mailbox.ADDR + mailbox.OFF.UI_SCRIPT
    local back = m.read32(CTX + 8)
    local b = string.pack("<BBI4", 0x27, 0x05, stand) -- waitstate; goto the stand-in itself
    for i = 1, #b do m.write8(stand + i - 1, b:byte(i)) end
    m.write32(CTX + 8, stand)
    st.ppark = { back = back, stand = stand }
    self.step_lost, self.park_heard = nil, nil -- this player has chosen: nobody waits for them any more
    self.env.log(string.format("field pick: parked before the choice closes (back to 0x%08X)%s", back, tag))
    return
  end
  local at = m.read32(CTX + 8)
  if m.read8(STATUS) ~= 1 or at ~= pp.stand + 1 then return end
  if not pp.sent then
    pp.sent = true
    if self:_partner_ok() then self:send({ t = "zu", s = sid, n = 1 }) end
  end
  if self:_partner_ok() then self.step_lost = nil else self.step_lost = self.step_lost or self.frame end
  local went_on
  if g.done_var then went_on = self.save:var(g.done_var - policy.VARS_START) == g.done_value
  elseif g.done_flag then went_on = self.save:flag(g.done_flag) == 1 end -- (neither: only the partner's "zu" or the grace)
  -- must_reload: a partner went back to the joint save, so this pick is undone here too. The way back needs a free player, and the
  -- partners choose nothing until this game is back: waiting on would hold everybody for ever.
  if went_on or self.must_reload or self:_step_released(sid, 1) then
    if k == 1 then self:_rival_decide() end
    for i = 0, 3 do m.write8(pp.stand + M.STAND_GOTO + i, (pp.back >> (8 * i)) & 0xFF) end
    m.write8(STATUS, 0) -- ScriptContext_Enable: the scene goes on (the rival takes his ball, Miguel his fossil)
    pp.done = true
    self.env.log((self.must_reload and "field pick: a partner went back to the save, the scene goes on" or "field pick: both picked, the scene goes on") .. tag)
  elseif not pp.again or again.due(pp.again, self.frame) and self:_partner_ok() then
    -- said again: a partner who picked earlier answers it (_field_answer), and one message may come before their save is loaded
    if pp.again and self:_partner_ok() then self:send({ t = "zu", s = sid, n = 1 }) end
    pp.again = pp.again or again.new(self.frame, again.FIRST, again.EVERY)
    self:notify(string.format(strings.get("story.wait_choice"), self:_partner_name()))
  end
end

--- Whether this game is replaying its Quest Log (FireRed/LeafGreen CONTINUE recap; never true on Emerald). The recap writes
--- recorded flags and vars into SaveBlock1 that are not story progress: nothing derived from them may leave this game meanwhile.
---@return boolean
function Coop:_ql_replaying()
  return qlog.replaying(A, self.env.mem)
end

--- True while this game's copy of a shared scene runs or is about to: the follower's copy starts a few frames after the lead's
--- (the partner's "go", the actors' placement, the start command), and the lead's first writes (a "seen it" flag its script sets
--- at once) reach the follower inside that gap, before its own script has made the same check: the two games then stand at two
--- different yes/no boxes (Route 104 Mr. Briney and the rival: `Std_MsgboxYesNo+9`).
---@return boolean
function Coop:_scene_holds()
  if self.scene and self.scene.state == "shared" then return true end
  if self.ls_in and self.ls_in.state == "go" then return true end
  return self.ls_pend ~= nil and self.frame - self.ls_pend < 120
end

--- The partner's story write: held while a shared scene runs here, applied at once otherwise.
---@param msg table the "f" message
function Coop:_flags_in(msg)
  if self:_scene_holds() then
    -- what this game wrote since its last scan is newer than this one and goes out first: found by a scan after this one is held, it
    -- would be sent, and this one put over it here at the scene's end (lib/flagsync.lua unwritten)
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if f and v and self.ingame and self.sync.fb and not self.story_apart then
      self:_story_scan(f, v)
      msg.f, msg.v = self.sync:unwritten(msg.f, msg.v)
    end
    self.flags_held[#self.flags_held + 1] = { msg = msg, mark = flagsync.mark(msg.f, msg.v, self:_io()) }
  else
    self:_story_take(msg.f, msg.v)
  end
end

--- The writes that arrived after a reset or during the recap, applied once the loaded game is in (its saved values are back by
--- then), unless their player is sent back too: what it wrote in the game it leaves never happened.
function Coop:_ql_release()
  if not self.ql_held[1] or self:_ql_replaying() or (self.life and not self.ingame) or self.rb_told then return end
  local held = self.ql_held
  self.ql_held = {}
  for _, e in ipairs(held) do
    if self.trio and self:_trio_old_story(e.from) then self.ql_held[#self.ql_held + 1] = e
    elseif not self:_peer_goes_back(e.from) then self:_flags_in(e.msg) end
  end
end

--- Every frame in the overworld: a scene that ran here is over once the script context is idle.
---@param pos table the player's position
function Coop:_scene_watch(pos)
  if self.claims_check and self.ingame and self.save:sb1() then
    self.claims_check = nil
    self:_claims_recheck()
  end
  self:_ql_release()
  local s = self.scene
  if s and s.state == "shared" and self.env.mem.read8(A.sGlobalScriptContextStatus) == 2 then
    -- a step this player never parked in (the scene ended under it) still counts as done for the partner
    if s.step then
      self:_step_done(s.sid, s.step.n)
      if not s.step.told and self:_partner_ok() then self:send({ t = "zu", s = s.sid, n = s.step.n }) end
    end
    self.scene = nil
  end
  if self.flags_held[1] then -- the partner's writes held during the scene
    local io = self:_io()
    flagsync.watch(self.flags_held, io) -- this game's own writes since each was held, seen on every frame
    if not self:_scene_holds() then
      local held = self.flags_held
      self.flags_held = {}
      for _, h in ipairs(held) do
        local f, v = flagsync.fresh(h.msg.f, h.msg.v, h.mark)
        self:_story_take(f, v)
      end
    end
  end
  local seq = self.box:u32("SCENE_SEQ")
  if seq == self.scene_seq then return end
  local first = self.scene_seq == nil
  self.scene_seq = seq
  if not first then self:_invite_clear("start") end -- a story scene started here: the partner came
end
