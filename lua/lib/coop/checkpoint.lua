-- SPDX-License-Identifier: GPL-3.0-or-later

-- Joint checkpoints: autosaves and save slots of both games. Both games take an emulator save state at the same moment under
-- the same id and keep it on their own device; a load is agreed over the wire. Also the checks that decide whether two builds,
-- ROMs and configurations can play together (the identity carried in the hello).
local syms = require("data.symbols")
local flagsync = require("lib.flagsync")
local together = require("lib.together")
local loader = require("lib.loader")
local romselect = require("lib.romselect")
local screen = require("lib.screen")
local checkpoint = require("lib.checkpoint")
local build = require("lib.build")
local expected = require("data.expected")
local runrec = require("lib.runrec")
local peers = require("lib.peers")
local logline = require("lib.logline")
local A, K = syms.addr, syms.const
local strings = require("lib.strings")
local C = require("lib.coop.common")
local say, M, Coop, int, random_pair = C.say, C.M, C.Coop, C.int, C.random_pair

-- ---- joint checkpoints: autosaves and save slots of both games --------------------------
-- Both games take an emulator save state at the same moment under the same id and keep it on their own device
-- (lib/checkpoint.lua). The host drives it: it asks ("kq"), the guest takes its state and answers ("ky"), the host takes its
-- own and confirms ("kg"); both then file it. A load is the same in reverse: the host asks ("kn"), the guest loads and answers
-- ("kd"), the host loads. On a rejoin (the guest's "kl" with what it has) the host loads the newest checkpoint both have when
-- either game is not the one the other last saw. Off until the portal calls Coop:checkpoints.

M.CP_TIMER = 18000     -- 5 minutes from one autosave to the next
M.CP_SOLO_WAIT = 600   -- "Save now" alone waits up to 10 s for a free frame (a door, a step onto a trigger, a box) before it says no
M.CP_AWAY_FIRST = 3600 -- the partner gone: the first rolling copy a minute later, then every CP_TIMER
M.CP_PLAYED = 3600     -- less play than this after a load: the game it put is not worth a copy
M.CP_RETRY = 60        -- a due autosave is tried again every second until both games are calm
M.CP_BUSY_RETRY = 120  -- the partner still in a battle, or on the last text of a trade: a load of ours is asked again every 2 s
M.CP_REPLY = 600       -- frames a take or a load waits for the partner's answer
M.CP_EXPECT = 600      -- after a load: frames the partner's new game is expected (not a return to the last joint save)
M.CP_GIFT_QUIET = 600  -- no delivery sent this many frames before a checkpoint: it has been applied in the partner's game

-- Where a load comes from is kept as a KEY, never as the words of the language it was loaded in (the index's `from`, the "kn" message's
-- `fk`, the labels the load carries): "slot:3", "auto:<os.time()>", "own" (the solo autosave), "some" (unknown). label_text turns it into
-- the words of the dump's language at the moment it is shown. A label that is not a key is an old index's, or an older partner's: the
-- English words it was stored with ("slot 3", "the autosave of 07 Nov 12:00", "your own autosave", "a save") are read back as the same
-- thing, and any other text is shown as it is.
local function label_of(e, k)
  if k then return "slot:" .. k end
  return e and e.t and ("auto:" .. math.tointeger(e.t)) or "some"
end
--- Whether `l` is one of the label keys ("slot:3", "auto:<time>", "own", "some") rather than words.
---@param l any
---@return boolean
function M.label_is_key(l)
  return type(l) == "string" and (l:match("^slot:%d+$") or l:match("^auto:%d+$") or l == "own" or l == "mine" or l == "some")
end
-- the date is numbers in the language's own order (cp.date is an os.date format, so not formatted by say): no month names
local function auto_text(t) return say("note.cp_auto_label", os.date(strings.get("cp.date"), t)) end
--- The words, in the dump's language, for a load label: a key is translated, an old English label is read back, other text is kept.
---@param l any a label key, an older label or free text
---@return string
function M.label_text(l)
  if type(l) ~= "string" then return say("note.cp_some_label") end
  local k, t = l:match("^slot:(%d+)$") or l:match("^slot (%d+)$"), l:match("^auto:(%d+)$")
  if k then return say("note.cp_slot_label", tonumber(k)) end
  if t then return auto_text(tonumber(t)) end
  if l == "own" or l == "your own autosave" then return say("note.cp_own_label") end
  if l == "mine" then return say("note.cp_mine_label") end -- a "Save now" or a copy from before a load
  if l == "some" or l == "a save" then return say("note.cp_some_label") end
  return l
end
local label_text = M.label_text

-- A state written to path; a failed write leaves no file behind, and this device's player is told once until a write works again
-- (a full disk: without it the autosaves stop in silence)
local function env_save(self, path)
  if self.env.state_save(path) == true then self.cp_unwritten = nil; return true end
  self.cp.fs.remove(path)
  if not self.cp_unwritten then
    self.cp_unwritten = true
    self.env.log("checkpoint: the state could not be written")
    self:notify(say("note.cp_unwritten"))
  end
  return false
end

--- The portal turns checkpoints on: `root` is this ROM's folder (ending in "/", made by the portal).
--- `opts.solo` is "Play alone" (a rolling autosave of its own), `opts.saved` says whether this slot's game has a save on this device
--- and `opts.fs` is another file system (the tests).
---@param root string
--- `opts.pair` is the game's pair id (8 hex) that the portal made when the game was created: the host starts from it instead of inventing
--- one at its first joint checkpoint, so a guest that joined before any checkpoint is still the same game. A pair the checkpoints already
--- hold (cp:common) always wins over it.
---@param opts? { solo?: boolean, saved?: boolean, pair?: string, fs?: table }
function Coop:checkpoints(root, opts)
  opts = type(opts) == "table" and opts or {}
  self.cp = checkpoint.open(root, opts.fs, opts.pair)
  self:_pp_open(opts)
  self:_ob_open(root, self.cp.fs) -- deliveries an earlier run left unanswered
  self.trade:open(root, self.cp.fs) -- and its journal of exchanges
  if self.cp.damaged then
    self.env.log("checkpoint: the list of saves could not be read; recovered from a copy or the files")
    self:notify(say("note.cp_index_damaged"))
  end
  self.cp:keep_away() -- an earlier run's rolling copy holds what that run played: not this game's to replace
  self.cp_solo = opts.solo == true
  if not self.cp_solo and checkpoint.valid_pair(opts.pair) and not self.cp:recent() then -- saves that exist keep their own pair
    self.cp_pair = opts.pair end
  self.cp_had = self.cp:recent() ~= nil -- a pair with joint saves: cp_pair waits for the partner's hello, the rolling copy does not
  -- whether this slot's game has a save on this device (the portal's slot; nil = not said). A game without one tells the partner
  -- with its NEW GAME pick, and a game with one does not follow such a pick (lib/screen.lua on_tm)
  if opts.saved ~= nil then self.screen.saved = opts.saved == true end
  self.quiet_room = self.cp_solo -- a game played alone does not announce its room (see "joined")
  -- "Play alone" needs the stub (Save now asks _cp_still, which wants the patch in) whether or not its relay answered.
  -- The stub otherwise comes only with host()/join(), so a game whose relay could not be reached would never have it and every Save now
  -- would wait its 10 s and be refused. want_stub makes the tick install it, as for a room, as soon as the game is in the overworld.
  if self.cp_solo then self.want_stub = true end
  self.cp_last = self.frame
  self.cp_rev = self.cp_rev + 1
end

--- This player's game is still: in the overworld with the patch, free, no script, menu, command or battle of ours under way.
---@param done_ok? boolean a stub command that has run and only waits to be collected (box:idle()) does not count: the copy before a
---  load is not lost to the partner's ghost being spawned that very frame
---@return boolean
function Coop:_cp_still(done_ok)
  local m, box = self.env.mem, self.box
  return self.ingame and loader.installed(self.env) and self.save:overworld() and not self:_paused()
    and m.read8(A.sGlobalScriptContextStatus) == 2 and m.read8(A.sLockFieldControls) == 0 and box:idle()
    and box:u8("SV_STATE") == 0 and box:u8("PB_REQ") == 0 and box:u8("WB_REQ") == 0
    and not self.pair:busy() and not self.pb_request and not self.pb_fallback and not self.trade.s
    and next(self.trade.doubts) == nil and not self.native_save and (done_ok or not self.pending) and not self.back
    and not self:_ql_replaying() -- the CONTINUE recap moves the player and fills SaveBlock1 with its own flags and vars (never true on Emerald)
end

-- Still, together and at the same point, with nothing of the story or a delivery between the two games
function Coop:_cp_calm()
  return self:_cp_still() and self.synced == true and not self.peer_silent and not self.cp_expect and not self.peer_bad
    and not (self.scene or self.ls_out or self.ls_in or self.follow or self.lead or self.wait or self.follow_in)
    and #self.gift_q == 0 and self.frame - (self.gf_at or -M.CP_GIFT_QUIET) >= M.CP_GIFT_QUIET
    -- one the relay has not taken yet (no room for it): a load would drop it with the giving already in the save
    and #self.ob.items == 0
end

--- Whether a load may replace this game now (no pair battle, trade or joint save with the partner under way).
---@return boolean ok
---@return string? why the reason when it may not
function Coop:_cp_can_load()
  if self.pair:busy() or self.pb_request or self.trade:trading() or self.native_save then
    return false, "your game is busy (a battle, trade or save with your partner)"
  end
  return true
end

-- Are the games of the room at the same joint save? When they are not and an older checkpoint puts them together (note.cp_differ asks
-- for it), no automatic one is taken: it would keep the mix, and be the newest of all
function Coop:_cp_alike()
  if next(self.cp_both or {}) == nil then return true end
  local n = self:_n()
  if not self.trio then return self.peer_hi == nil or int(self.peer_hi.n) == n end
  for _, s in ipairs(self:_trio_present()) do
    local hi = self.peers[s].hi
    if hi and int(hi.n) ~= n then return false end
  end
  return true
end

function Coop:_cp_zone()
  local pos = self.save:position()
  return pos and self.geo:zone(pos, self.geo:anchor(pos, self.save:sb1())) or ""
end

--- Host: ask for a joint autosave at the next calm moment; `why` names the trigger (the first one asked stays).
---@param why string
function Coop:_cp_due(why)
  if self.cp and self.is_host and not self.cp_due then self.cp_due = why end
end

--- The emulator's CRC32 of the ROM image as lowercase hex ("-" when it cannot be read), computed once.
---@return string
function Coop:_rom_crc()
  if not self.rom_crc then
    local ok, c = pcall(self.env.checksum)
    self.rom_crc = ok and type(c) == "string" and (c:gsub(".", function(ch) return string.format("%02x", ch:byte()) end)) or "-"
  end
  return self.rom_crc
end

--- Adds this player's build and ROM to `msg`: b = the build's key (lib/build.lua), bn = the export's number, r = the ROM's sha1
--- (the portal's; absent in the bench), rc = the ROM's CRC32 (the emulator's), and lg with two languages chosen (lib/coop/langs.lua).
---@param msg table
---@return table msg the same table
function Coop:_with_ident(msg)
  msg.b, msg.bn, msg.r, msg.rc = self.build_key or build.key(), build.info.build, build.info.rom, self:_rom_crc()
  local lg = self:_lang_ident()
  msg.lg = lg
  if lg and self.trio and self.lg_on then lg.on, lg.w, msg.rc = true, self.lg_hold, "2:" .. msg.rc end -- lib/coop/langs.lua
  return msg
end

--- Weighs the partner's build, ROM and run (the identity in its hello) against this game's and records the result in peer_bad.
--- The result is nil (the same), "rom" (another game or dump: nothing of theirs is taken), "cfg" (another run) or "build"
--- (another version of the mod, or one before builds carried an identity: the pair plays on, with no checkpoint across builds).
--- Both players see the notice once per partner and per change.
---@param msg table the partner's message carrying b, bn, r, rc and lg (and dg and dl on "hi")
---@return boolean ok false only for another ROM
function Coop:_peer_ident(msg)
  if msg.t == "hi" then -- only "hi" tells the run; kl, kp and kn keep the last one
    local v = int(msg.dg)
    self.peer_dg = v and v >= 0 and v <= 0xFFFFFFFF and { value = v, late = msg.dl == true } or nil
  end
  self.peer_said = { b = msg.b, r = msg.r, rc = msg.rc, lg = msg.lg }
  self.lg_weighing = true -- two languages is decided first; the weighing below is the one that counts
  self:_lang_apply()
  self.lg_weighing = nil
  local bn = math.tointeger(msg.bn)
  if bn ~= self.peer_bn then self.peer_bn = bn; self.cp_rev = self.cp_rev + 1 end -- the portal's status line carries it (saves_view.pb)
  local bad = self:_peer_weigh()
  -- the first "hi" after a refusal ended: the partner takes messages again, so this game says hello once more (what it sent
  -- while the partner still refused, its rules among them, was dropped there)
  if self.cfg_rehello and msg.t == "hi" and bad ~= "rom" and bad ~= "cfg" then self.cfg_rehello = nil; self:_hello() end
  return bad ~= "rom"
end

--- What the partner is to this game, from the identity it told last (peer_said).
---@return string? bad
function Coop:_peer_weigh()
  local said, mine = self.peer_said, self.build_key or build.key()
  local other = self:_rom_differs(said)
  -- the partner of two languages: its ROM differs and so does its build's key, which was compared as lg.k instead
  local two = other and self.lg_on == true
  if two then self.peer_b = mine else self.peer_b = said.b end
  self.peer_bbad = self.peer_b ~= mine and "build" or nil
  local bad
  if other and not two then bad = "rom" elseif self:_cfg_differs() then bad = "cfg" else bad = self.peer_bbad end
  -- the option switched off or another file, mid-session: what was under way with the partner ends
  if bad == "rom" and self.peer_bad ~= "rom" then self:_pair_lost("the partner cannot play on") end
  self:_set_peer_bad(bad, tostring(type(said.r) == "string" and said.r or said.rc))
  return bad
end

--- Whether the two games are in different runs: two games that both started, as different runs (their RUN1 digests,
--- lib/runrec.lua, differ), do not pair. A digest written late (a run that started before this build saw it: a pair that updated
--- mid-run) never refuses, and neither does a game before its starter (it takes the host's configuration, ru and rt), nor a partner
--- whose build sends no digest.
---@return boolean
function Coop:_cfg_differs()
  local a, b = self.my_dg, self.peer_dg
  return a ~= nil and b ~= nil and not a.late and not b.late and a.value ~= b.value
end

--- This game's run changed (Coop:_run_tick): the partner's last "hi" is weighed again, and ours goes out again with the digest.
function Coop:_peer_recheck()
  if self.trio then return self:_trio_recheck() end -- per seat
  if self.peer_bad == "rom" or not self.in_room or self.peer_dg == nil then return end
  self:_set_peer_bad(self:_cfg_differs() and "cfg" or self.peer_bbad)
end

--- Records what the partner's build or ROM is to this one ("rom", "cfg", "build" or nil) and tells the player when it changes.
---@param bad string?
---@param theirs? string the partner's ROM identity, for the log
function Coop:_set_peer_bad(bad, theirs)
  if bad == self.peer_bad then return end
  local was = self.peer_bad
  self.peer_bad = bad
  self.cp_rev = self.cp_rev + 1
  self.rules_rev = self.rules_rev + 1 -- the status line's settings.peer_cfg
  if bad == "rom" or bad == "cfg" then self.remote, self.peer_hi, self.peer_sc, self.seen = nil, nil, nil, nil end -- what came before it
  if (was == "cfg" or was == "rom") and bad ~= "rom" and not self.trio and self:_partner_ok() then -- the same run again: together as at a join (a trio: per seat, Coop:_trio_ident)
    self:_hello()
    self.cfg_rehello = true -- and again at the partner's next "hi" (Coop:_peer_ident)
  end
  if bad == "cfg" then
    self.env.log(string.format("partner: another run (theirs %08x, this game's %08x)", self.peer_dg and self.peer_dg.value or 0,
      self.my_dg and self.my_dg.value or 0))
    self:notify(say("note.peer_cfg"))
  elseif bad then
    self.env.log(string.format("partner: another %s (theirs %s, build %s)", bad == "rom" and "ROM" or "build",
      tostring(bad == "rom" and theirs or self.peer_b), tostring(self.peer_bn)))
    -- a modified game: the same name is not enough, both need the same file
    local rom_note = romselect.modified and "note.peer_rom_file" or "note.peer_rom"
    self:notify(say(bad == "rom" and rom_note or "note.peer_build"))
  elseif was == "cfg" then
    self.env.log("partner: the same run again")
  end
end

-- The entry that names checkpoint id here (its pair's, or a one-sided one), or nil
function Coop:_cp_entry(id)
  local cp, p = self.cp, checkpoint.pair_of(id)
  if p then return (cp:find(p, id)) end
  return (cp:find_solo(id))
end

--- Checkpoint `id` is of another build and does not load into this one: it is never offered or loaded again here
--- (lib/checkpoint.lua Store:refuse), and the player is told the game stays as it was (unless `quiet`).
---@param id string
---@param quiet? boolean
function Coop:_cp_refuse(id, quiet)
  local me = build.fp()
  self.cp:refuse(checkpoint.pair_of(id), id, function(e) return not build.same(e.fp, me) end)
  if self.cp_both then self.cp_both[id] = nil end
  self.cp_rev = self.cp_rev + 1
  self.env.log("checkpoint: " .. id .. " is of another build and does not load, refused")
  if not quiet then self:notify(say("note.cp_old_refused")) end
end

-- After a load: the game is one this build can run. The patch is in, the player stands in the overworld with no script or command
-- under way; migrated (another stub before), nothing runs the old stub's code: not the CPU, not a return address on the stack.
function Coop:_cp_sound(migrated)
  local env, m, box = self.env, self.env.mem, self.box
  if not loader.installed(env) then return false, "the patch did not go in" end
  if not self.save:overworld() then return false, "not in the overworld" end
  if m.read8(A.sGlobalScriptContextStatus) ~= 2 or m.read8(A.sLockFieldControls) ~= 0 then return false, "a script is running" end
  if not box:idle() then return false, "a command of the mod is under way" end
  if migrated and env.reg then
    local lo, hi = expected.stubBase, expected.stubBase + expected.stubMax
    local function old(v) v = v and (v & ~1); return v ~= nil and v >= lo and v < hi end
    if old(env.reg("pc")) or old(env.reg("lr")) then return false, "the CPU is in the old stub" end
    -- the user stack, from sp to the top of its 32 KiB work RAM (the IRQ stack's 256 bytes left out): live frames only
    local sp = env.reg("sp")
    local cpsr = env.reg("cpsr")
    if sp and cpsr and (cpsr & 0x1F) == 0x1F then
      local top = (sp | 0x7FFF) - 0xFF
      for a = sp & ~3, top - 4, 4 do
        if old(m.read32(a)) then return false, string.format("a return into the old stub at sp+%d", a - sp) end
      end
    end
  end
  return true
end

--- The guest's hello: the checkpoints it has, the game it runs and the host's game it last saw.
function Coop:_cp_hello()
  if not self.cp or self.is_host then return end
  -- a new link with the host: a load asked over the last one may never be answered (its app restarted), so it can be asked again
  if self.cp_mine then self.cp_mine, self.cp_rev = nil, self.cp_rev + 1 end
  self.cp_pre = nil
  self:_wb_reset()
  local p, q, v = self:_pp_tell()
  self:send(self:_with_ident({ t = "kl", p = p, q = q, v = v, l = self.ingame and self.life or nil, s = self.cp_peer_life,
    a = self.cp:alone_since() or nil, w = self.cp_prefer, n = self.ingame and self:_n() or nil }))
  self.cp_prefer = nil -- a choice made before entering is used once
end

-- Joint save `n` was left on purpose for an older one. The mark may be higher than the number in the battery save (a joint save that
-- took its number and then failed, Store:top), and a joint save made since clears it: up to the mark, all are of the game left
function Coop:_cp_was_left(p, n)
  local back = self.cp:pair(p).back
  return back ~= nil and n <= back
end

-- Joint save `n` is past the one checkpoint `id` was taken at, and was not left on purpose for an older save
function Coop:_cp_newer(p, id, n)
  local e = self.cp:find(p, id)
  return e and e.n and n and n > e.n and not self:_cp_was_left(p, n) or false
end

--- Host, a load held for CONTINUE: this game went in with a joint save newer than that checkpoint (a crash before it was filed, or
--- saves made while only one of the two had updated the app). The partner's game decides once it is in: the same number, both are
--- kept and filed; another one, the checkpoint loads. Either number reads 0 for a moment in the game that follows the other's
--- CONTINUE (its save variable is not read yet), so the higher of the two says whether to wait. True while the load has to wait,
--- or is over.
---@param h table self.cp_hold
---@return boolean
function Coop:_cp_hold_keeps(h)
  local p, hi, mine = checkpoint.pair_of(h.id), self.peer_hi, self.ingame and self:_n() or nil
  if hi and hi ~= h.hi and hi.g == true then h.gn = int(hi.n) end
  if self.screen.peer_auto and h.gn == nil then return false end -- no save there: a game that began by itself has no number to wait for
  if not p or not self:_cp_newer(p, h.id, math.max(mine or 0, h.gn or 0)) then return false end
  if mine and h.gn == mine then
    self.env.log(string.format("checkpoint: both games are at joint save %d, past %s: kept, filed again", mine, h.id))
    self.cp_hold = nil
    self:_cp_due("rejoin")
    return true
  end
  if not (mine and h.gn) then return true end
  h.differ_at = h.differ_at or self.frame
  return self.frame - h.differ_at < 120
end

--- Host: the guest said hello. Pick the pair, then load the newest checkpoint both have when either game changed (a restarted
--- app, a game loaded again) unless one of them played alone since; with none, the first one is taken soon.
---@param msg table the guest's "kl" message
function Coop:_cp_on_hello(msg)
  local cp = self.cp
  local theirs = type(msg.p) == "table" and msg.p or {}
  local p, id = cp:common(theirs)
  -- another build: nothing is offered or loaded across builds. The pair they share is still theirs, so the Saves screen lists its
  -- copies meanwhile; another ROM or another run has no pair in common
  if self.peer_bad then
    theirs = {}
    if self.peer_bad ~= "build" then p = nil end
  end
  p = p or self.cp_pair or random_pair()
  self.cp_pair = p
  self.cp_both = cp:shared(p, theirs)
  self.cp_pre = nil
  local ids, seq = {}, 0
  for i in pairs(self.cp_both) do ids[#ids + 1] = i end
  table.sort(ids)
  for _, i in ipairs(type(theirs[p]) == "table" and theirs[p] or {}) do
    if checkpoint.valid_id(i) then seq = math.max(seq, tonumber(i:match("%d+$"))) end
  end
  self.cp_peer_seq = seq
  local l = type(msg.l) == "string" and msg.l or nil
  local mine = self.ingame and self.life or nil
  -- a load held for later (cp_hold) is still owed after a cut, though no game changed
  local changed = self.cp_hold ~= nil or not (l and mine and l == self.cp_peer_life and msg.s == mine)
  local want = self.cp_prefer and self.cp_both[self.cp_prefer] and self.cp_prefer or nil
  -- a load still unanswered was asked over the last link: its "kn" or the guest's "kd" may be what got lost. It is asked again instead
  -- of starting another: a guest that had loaded it goes back to it, a few seconds of play at most. Not as the player's own pick
  -- ("m"): that guest would count it twice in its run record. A guest without that save (somebody else, another build) is not asked
  local out = self.cp_load_out
  if out and (self.peer_bad or not self.cp_both[out.id]) then
    local gone = out.id
    self.cp_load_out, self.cp_expect, out = nil, nil, nil
    self:event("load_failed", { why = "no_answer", id = gone }, "note.cp_no_answer")
  end
  if self.peer_bad then id, want = nil, nil end
  if out then id, want = out.id, nil end
  self.cp_prefer = nil
  local load = not out and (want or (id and changed and msg.a ~= true and not cp:alone_since(p) and not self.cp_fresh and id)) or nil
  -- both games before the game (the title, the main menu): wait for their choice. NEW GAME starts a fresh game (cp_fresh, in
  -- _cp_tick); CONTINUE loads the checkpoint once this game is in, a new game nobody picked (no .sav) at once.
  self.cp_hold = nil
  -- a crash between the game's own save and the pair's checkpoint of it leaves both games at a
  -- joint save newer than the checkpoint. Both games in, at the same newer number: they are kept as they are and a checkpoint of them
  -- is filed (a rejoin never goes back behind a save both games hold). Any other mix goes back to the checkpoint.
  if load and load == id and load ~= want and mine then
    local e = cp:find(p, load)
    local hn, gn = self:_n(), int(msg.n)
    if e and e.n and hn and gn and hn > e.n then
      if gn == hn and self:_cp_was_left(p, hn) then
        self.env.log(string.format("checkpoint: joint save %d was left for an older save: back to %s (%d)", hn, load, e.n))
      elseif gn == hn then
        self.env.log(string.format("checkpoint: both games are at joint save %d, past %s (%d): kept, filed again", hn, load, e.n))
        load = nil
        self:_cp_due("rejoin")
      else
        self.env.log(string.format("checkpoint: the games disagree (joint save %d and %s), back to %s (%d)", hn, tostring(gn), load, e.n))
      end
    end
  end
  -- One in, the other still before its game: the one in may hold a joint save newer than the checkpoint, and so may the other's .sav.
  -- Held the same way until the other's number is known (Coop:_cp_hold_keeps).
  local newer = load and load ~= want and (mine == nil) ~= (l == nil) and self:_cp_newer(p, load, mine and self:_n() or int(msg.n))
  if load and load ~= want and (not l and not mine or newer) then
    self.cp_hold, load = { id = load, label = label_of(cp:find(p, load)), hi = self.peer_hi, gn = l and int(msg.n) or nil }, nil
    local sc = self.screen
    if sc and newer then -- the one in has nothing to pick, and what the other picked in an earlier round says nothing now
      sc.chose, sc.peer_chose, sc.peer_auto = mine and "continue" or nil, l and "continue" or nil, nil
    elseif sc then sc.chose, sc.peer_chose = nil, nil end -- both at the title: no pick yet
  end
  -- this game is still on the screens of a trade or a battle with the partner who just came back: held the same way and
  -- loaded once it is free, not reported as a load that failed
  if load and load ~= want and not self:_cp_can_load() then
    self.cp_hold, load = { id = load, label = label_of(cp:find(p, load)) }, nil
  end
  self:send(self:_with_ident({ t = "kp", p = p, ids = ids, load = (load or out) and true or nil, nw = self.pp_new == p or nil,
    bf = self:_wb_list() }))
  self.cp_rev = self.cp_rev + 1
  if out then
    self:_cp_send_load(out.id, out.label)
    if self.cp_load_out then self.cp_load_out.man, self.cp_load_out.again = out.man, out.again end
  elseif load then
    local e, k = cp:find(p, load)
    self.env.log("checkpoint: both games load " .. load)
    local ok, why = self:_cp_begin_load(load, label_of(e, k), msg.late ~= true, load == want)
    if not ok and why ~= "refused" then self:dbg("load failed: " .. tostring(why)); self:event("load_failed", { why = "failed", id = load }, "note.cp_load_fail") end
  elseif not id and not self.peer_bad then
    self:_cp_due("start")
  end
  local w = type(msg.w) == "string" and msg.w or nil
  if not load and w and self.cp_both[w] then self:_cp_ask(w) end -- the guest picked a save before entering
end

--- The label of checkpoint `id` of pair p, for a load that is held.
---@param p string
---@param id string
---@return string
function Coop:_cp_label(p, id) return label_of(self.cp:find(p, id)) end

--- Host: a guest's request to load `id` waits for this player's answer (the Saves screen).
---@param id string
function Coop:_cp_ask(id)
  local e, k = self.cp:find(self.cp_pair, id)
  local from = self.trio and self.cp_kw_from or nil -- a trio: the seat that asks, told the answer and named in the question
  self.cp_req = { id = id, label = label_of(e, k), from = from }
  self.cp_rev = self.cp_rev + 1
  -- the portal opens its own dialog from the status line's saves.req
  local r = self.cp_req
  local who = from and say("note.player", from + 1) or self:_partner_name()
  if self.gbox.on then -- the game's yes/no box asks it (YES loads; NO and B are "not now": the menu keeps the request)
    self.gbox:push({ text = say("box.cp_asks", who, label_text(r.label)), ask = "cp", valid = function() return self.cp_req == r end,
      answer = function(yes) if yes and self.cp_req == r then self:cp_answer(true) end end }, self.frame)
  elseif not self:_portal() then self:notify(say("note.cp_asks", who, label_text(r.label))) end
end

-- Host: a checkpoint of both games. o = { slot = 1..3 (a manual save; else an autosave), pre = the game before a load,
-- load = { id, label } (the load that follows) }
function Coop:_cp_take(o)
  if self.cp_fresh then -- a NEW GAME's first checkpoint: a pair of its own, the old one's saves stay as they are
    self.cp_fresh, self.cp_pair, self.cp_both, self.cp_peer_seq = nil, random_pair(), {}, 0
    self:_pp_fresh(self.cp_pair)
    self:send(self:_with_ident({ t = "kp", p = self.cp_pair, ids = {}, bf = self:_wb_list() }))
  end
  local s = math.random(1, 0x7FFFFFFF)
  local id = self.cp:next_id(self.cp_pair, self.cp_peer_seq)
  self.cp_out = { s = s, id = id, slot = o.slot, pre = o.pre, load = o.load, till = self.frame + M.CP_REPLY }
  if self.trio then self.cp_out.g = peers.gather(s, self:_trio_present()) end -- every present guest answers
  self:send({ t = "kq", s = s, id = id, k = o.slot, pre = o.pre or nil, to = o.load and o.load.id or nil })
end

-- Both games filed checkpoint o (each with its own place and joint save number; a guest's waiting state brings its own).
-- False: a slot whose index could not be written, so there is no such save.
function Coop:_cp_commit(o)
  local p = checkpoint.pair_of(o.id)
  local e = { id = o.id, t = o.t or self.cp:now(), zone = o.zone or self:_cp_zone(), n = o.n or self:_n(), pre = o.pre, fp = o.fp or build.fp() }
  local ok
  if o.slot then
    ok = self.cp:set_slot(p, o.slot, e)
    if ok then self:notify(say("note.cp_slot", o.slot)) end
  else
    ok = self.cp:add_auto(p, e, o.keep or (o.load and o.load.id))
    self.cp_last, self.cp_due = self.frame, nil
  end
  -- an autosave whose index was not written stays in the history of this run; a slot the player asked for is said each time
  if ok then self.cp_unindexed = nil
  elseif o.slot or not self.cp_unindexed then
    self.cp_unindexed = true
    self.env.log("checkpoint: the list of saves could not be written")
    self:notify(say("note.cp_unwritten"))
  end
  self.cp_rev = self.cp_rev + 1
  if o.slot and not ok then return false end
  -- the game before a load is filed: that load needs no copy of its own (the host's carries the load's id, the guest's as `keep`)
  if o.pre then self.cp_pre = { id = o.keep or (o.load and o.load.id), till = self.frame + M.CP_REPLY } end
  if self.cp_both then self.cp_both[o.id] = true end
  self.env.log(string.format("checkpoint %s (%s)", o.id, o.slot and ("slot " .. o.slot) or o.pre and "before a load" or "autosave"))
  return true
end

-- Guest: the host's word on a state this game took (ok: it filed it too). w: its waiting entry.
function Coop:_cp_settle(w, ok)
  local cp = self.cp
  if ok and cp:promote(w.id) then
    self:_cp_commit(w)
  else
    cp.fs.remove(cp:tmp(w.id))
    if ok then self:notify(say("note.cp_unwritten")) end
  end
  cp:flush()
end

--- Guest: asks the host about every state still waiting for its "kg" (a message lost with the link, or this app restarted).
function Coop:_cp_ask_waiting()
  for _, w in ipairs(self.cp.idx.wait or {}) do
    if not (self.cp_in and self.cp_in.id == w.id) and self:_pp_trusted(checkpoint.pair_of(w.id) or "") then self:send({ t = "ku", id = w.id, k = w.slot }) end
  end
end

--- Host: a load of both games (the guest first). Unless `auto`, the game as it is goes into the history first (when both are calm).
--- `manual` is a load the player picked (counted in the run record).
---@param id string
---@param label string a label key (see M.label_text)
---@param auto? boolean
---@param manual? boolean
---@return boolean ok
---@return string? why the reason when it did not start ("refused": the notice is already given)
function Coop:_cp_begin_load(id, label, auto, manual)
  -- asked again for the load already on its way (a restart: CONTINUE's load and the partner's next hello both ask): not a failure
  local going = self.cp_load_out or self.cp_load_now or (self.cp_out and self.cp_out.load)
  if going and going.id == id then return true end
  -- an automatic load (a rejoin, a retry) does not wait behind a save still in flight, which may never be answered: the load
  -- replaces what it was saving
  local o = self.cp_out
  if auto and o and not o.load then
    self.cp_out = nil
    self.cp.fs.remove(self.cp:tmp(o.id))
    self:send({ t = "kg", s = o.s, id = o.id, ok = false })
    if o.slot then self:event("not_possible", { op = "save", why = "busy" }, "note.cp_no_save") end
  end
  if self.cp_out or self.cp_load_out or self.cp_load_now or self.pp.turn then return false, "a save or a load is already under way" end
  if not self.cp:has(id) then return false, "that save is not on this device" end
  if self.peer_bad then return false, "your partner runs another version" end
  local ok, why = self:_cp_can_load()
  if not ok then return false, why end
  -- this game tries it first, and the partner is told when it does not load (no load starts): a file of another build, or a
  -- damaged one, must not leave the two games at different moments
  local e = self:_cp_entry(id)
  if (e and e.x) or build.classify(e and e.fp) ~= "same" or self.env.state_snapshot then
    local pok, pwhy = self:_cp_do_load(id, label, true)
    if not pok then
      if pwhy ~= "refused" and pwhy ~= "broken" then
        self:_cp_due("unreadable") -- a newer save soon: the next rejoin does not stop at this one
        return false, pwhy
      end
      self:send({ t = "kx", id = id })
      if pwhy == "broken" then self:event("load_failed", { why = "failed", id = id }, "note.cp_load_fail")
      else self:notify(say("note.cp_old_refused")) end
      self.cp_hold = nil
      self:_cp_due("refused") -- a checkpoint of this build soon: the next rejoin loads that one
      return false, "refused"
    end
  end
  local fresh = self.cp_fresh -- a NEW GAME with no checkpoint of its own yet: it is not kept (it would open a pair of its own)
  self.cp_fresh, self.cp_hold = nil, nil
  if self.trio then self:_trio_cp_asked() end
  -- three games at different joint saves are not copied before the load: the copy would hold the mix they are getting out of
  if not auto and not fresh and self:_cp_calm() and (not self.trio or self:_cp_alike()) then
    self:_cp_take({ pre = true, load = { id = id, label = label, man = manual } })
  else
    self:_cp_send_load(id, label, manual)
    if self.cp_load_out then self.cp_load_out.again = auto and not manual end -- nobody picked it: a busy partner is asked again (kd)
  end
  return true
end

--- "retry": a pair battle the pair lost takes both games back to the newest joint save they both have. The host loads it, as on a
--- rejoin, once its game is still after the battle (the whiteout already ran: the load replaces it). With no joint save the whiteout
--- stands.
---@param r table the rules in force (r.wipe is the mode)
function Coop:_wipe_tick(r)
  local res = self.pair.results
  if #res > self.wipe_n then
    self.wipe_n = #res
    if res[#res].lost and r.wipe == "retry" and self.is_host and self:_partner_ok() then self.wipe_due = true end
  end
  if not self.wipe_due or not self:_cp_still() then return end
  self.wipe_due = nil
  local id = self.cp and self.cp_pair and self.cp:newest_of(self.cp_pair, self.cp_both) or nil
  if not id then return self:event("lost_no_save", { fail = false }, "note.cp_lost_nosave") end
  local e, k = self.cp:find(self.cp_pair, id)
  self.env.log("challenge: the pair lost, both games load " .. id)
  local ok, why = self:_cp_begin_load(id, label_of(e, k), true)
  if not ok and why ~= "refused" then self:dbg("go back failed: " .. tostring(why)); self:event("lost_no_save", { fail = true }, "note.cp_lost_fail") end
end

-- manual: a load the player picked (the Saves screen), counted in the run record (lib/runrec.lua); an auto-reconnect load is not. The
-- "kn" message carries it as m = true so the guest's game counts the same load.
function Coop:_cp_send_load(id, label, manual)
  -- A room of three with nobody left in it (the links went while the state before the load was taken): no answer can come, and the
  -- wait would hide from this game that a partner went back to its save meanwhile (Coop:_trio_on_hi)
  if self.trio and #self:_trio_present() == 0 then
    self.cp_load_out, self.cp_expect = nil, nil
    return self:event("load_failed", { why = "no_answer", id = id }, "note.cp_no_answer")
  end
  self.cp_load_out = { id = id, label = label, man = manual, till = self.frame + M.CP_REPLY }
  if self.trio then self.cp_load_out.g, self.cp_load_out.said = peers.gather(id, self:_trio_present()), {} end --
  self.cp_expect = { till = self.frame + M.CP_REPLY + M.CP_EXPECT }
  self:_cp_say_load(id, label, manual)
end

-- The "kn" itself: to every guest, or (a trio) to seat `to` alone
function Coop:_cp_say_load(id, label, manual, to)
  self:send(self:_with_ident({ t = "kn", id = id, from = label_text(label), fk = M.label_is_key(label) and label or nil, m = manual and true or nil, to = to }))
end

--- What a load also leaves behind, beyond _cp_forget (a rollback of one scene keeps these): the picks and waits in
--- progress, a lost battle's pending go-back, an open starter card.
function Coop:_cp_forget_load()
  self.step_peer, self.step_seat, self.step_end, self.step_done, self.step_lost = {}, {}, {}, nil, nil
  self.pick, self.ppark, self.park_heard = nil, nil, nil
  for _, st in pairs(self.pgs or {}) do st.pick, st.ppark = nil, nil end
  self.extras:forget_orders() -- a heal, repel or item asked for in that game
  if self.cp_solo_want then self.cp_solo_want, self.cp_rev = nil, self.cp_rev + 1 end -- a "Save now" asked in that game
  self.wipe_due = nil -- the player's load replaced the lost battle: no second load over it
  if self.fourth then self.fourth.card = nil end -- its trade session is gone: the card is shown again
end

--- What this game was doing that the loaded one never did: everything in flight is dropped.
function Coop:_cp_forget()
  local box = self.box
  self.pending, self.rb_msg, self.obj_id, self.last_gate, self.last_hb = nil, nil, nil, nil, nil
  self.extras:dropped()
  self.blocked_seen, self.scene_seq = box:u32("BLOCKED_COUNT"), box:u32("SCENE_SEQ")
  self.pb_request, self.pb_retry_at, self.pb_fallback, self.pb_release, self.duel_go = nil, nil, false, false, nil
  self.pb_continue, self.ask_held = false, false
  self.bp, self.bp_mine = nil, nil
  self.second, self.won_wait, self.champion_won = nil, nil, nil -- a wild Pokemon and trainers of the game left behind
  self.pair.owed = {} -- and evolutions of levels undone: sent now, one would share the mailbox with the go-back's message
  self.scene, self.ls_out, self.ls_in, self.ls_again, self.ls_solo, self.cancel_ls, self.holding = nil, nil, nil, nil, nil, false, false
  self.follow, self.lead, self.wait, self.follow_in, self.back, self.cont, self.rb_off = nil, nil, nil, nil, nil, nil, nil
  self.sb_gave = nil
  self.flags_held, self.ql_held = {}, {} -- the partner's story writes not applied yet: they belong to the game left behind
  self.invite_out, self.invite_in, self.invite_next, self.at_map, self.calm, self.loaded_at = nil, nil, nil, nil, nil, nil
  self.crossed, self.leash_seen, self.leash_anchor, self.leash_near, self.leash_at = nil, {}, {}, {}, nil -- the leash measures the loaded positions afresh
  self.trade.s, self.trade.want_open, self.trade.scene = nil, false, nil
  local sc = self.screen
  self.screen = screen.new(self.env.mem)
  self.screen.peer, self.screen.mode, self.screen.host, self.screen.conflict = sc.peer, sc.mode, sc.host, sc.conflict
  self.screen.at, self.screen.peer_lm = sc.at, sc.peer_lm
  self.screen.saved = sc.saved
  self.screen.langs, self.screen.pos = sc.langs, sc.pos -- two languages: not set again, which would forget what came meanwhile
  self.ts_sent, self.sync, self.state_due, self.last_sent, self.pending_state = nil, flagsync.new(), true, nil, nil
  self.cp_was_scene = false
  if self.keys_added ~= 0 and self.env.keys then self.env.keys.clear(self.keys_added) end
  self.keys_added = 0
end

-- This game as it is, kept as a one-sided "before" entry right before a load replaces it (keep: the id being loaded). Returns the
-- store's change (done, undo), or nil when it could not be written: the load goes on.
function Coop:_cp_keep(keep, away)
  local cp = self.cp
  local id = cp:next_solo()
  if env_save(self, cp:tmp(id)) and cp:promote(id) then
    local change = cp:add_before({ id = id, t = os.time(), zone = self:_cp_zone(), n = self:_n(), fp = build.fp(),
      away = away }, keep)
    if change then return change end
  end
  cp.fs.remove(cp:tmp(id))
  self:dbg("the game before the load could not be kept")
end

-- Every frame of the pair game: with the partner gone or not here yet, what is played here is what their load replaces, and the
-- game may not be still at that moment. One rolling copy in "before", which replaces only itself. The same while a question about the
-- partner is open: no save of the two is made until it is answered.
function Coop:_cp_away_tick()
  local open = self:_pp_open_question()
  if self.partner_present and not open or not (self.cp_pair or self.cp_had or open) then self.cp_away_at = nil; return end
  local f = self.frame
  if not self.cp_away_at then self.cp_away_at = f + M.CP_AWAY_FIRST end
  if f < self.cp_away_at then return end
  local loaded = self.cp_loaded_at
  if (loaded and f - loaded < M.CP_PLAYED) or not self:_cp_still(true) then
    self.cp_away_at = f + M.CP_RETRY
    return
  end
  local change = self:_cp_keep(nil, true)
  if change then
    change.done()
    self.cp_rev = self.cp_rev + 1
    self.cp_away_at = f + M.CP_TIMER
  else
    self.cp_away_at = f + M.CP_RETRY
  end
end

--- Loads checkpoint `id` into this game: the ROM copy patched first (a state runs our stub from its first frame), then the state,
--- then the patch's own start. The loaded checkpoint goes on as the newest autosave.
--- A checkpoint of another build: the mailbox or save layout moved, it is refused unloaded; another stub or Lua only, it is
--- migrated (the old stub's cb1 back to the game's, the mailbox started again) and kept only when the game it gives is sound
--- (Coop:_cp_sound); else the game as it was comes back. Refused, it is never offered again.
--- `probe` is the host's check before both games load (the game as it was always comes back); `manual` counts in the run record.
---@param id string
---@param label string
---@param probe? boolean
---@param manual? boolean
---@param only? boolean a trio: this game alone loads, the other two did before
---@param lives? table a trio's guest: each seat's game when the load was asked
---@return boolean ok
---@return string? why "refused" (of another build and refused here, the notice given), "broken" (of this build, refused, the notice given); anything else: nothing changed
function Coop:_cp_do_load(id, label, probe, manual, only, lives)
  local env, cp = self.env, self.cp
  local e = self:_cp_entry(id)
  local how = (e and e.x) and "refuse" or build.classify(e and e.fp)
  local function fail(why, notice)
    if not probe then self.cp_expect = nil end
    if notice == "note.cp_load_fail" then self:event("load_failed", { why = "failed", id = id }, notice)
    elseif notice then self:notify(say(notice)) end
    return false, why
  end
  if how == "refuse" then
    if not (e and e.x) then self.env.log("checkpoint: " .. id .. " has another mailbox or save layout") end
    self:_cp_refuse(id, true)
    return fail("refused", not probe and "note.cp_old_refused")
  end
  -- the joint save this game leaves; at the title, the last one made here: the battery save nobody continued may hold it
  local was = self.ingame and self:_n() or cp:top(checkpoint.pair_of(id) or "")
  local run_before = not probe and runrec.before_load(self.save) or nil -- the run record of the game as it is (lib/runrec.lua)
  local undo = env.state_snapshot and env.state_snapshot() or nil
  if not undo and (probe or how ~= "same") then
    self:dbg("could not keep this game to come back to")
    return fail("this game could not be kept", not probe and "note.cp_load_fail")
  end
  local copy, filed = nil, self.cp_pre
  if not probe then
    self.cp_pre = nil
    local played = not (self.cp_loaded_at and self.frame - self.cp_loaded_at < M.CP_PLAYED)
    if played and not (filed and filed.id == id and self.frame <= filed.till) and self:_cp_still(true) then
      copy = self:_cp_keep(id)
    end
  end
  local ok, err = loader.patch_rom(env)
  local loaded = false
  if ok then
    if env.state_load(cp:path(id)) == true then loaded = true else ok, err = false, "the save file could not be read" end
  end
  if ok and how == "migrate" then -- the state's cb1 is the old stub's entry, which this ROM copy no longer has
    loader.migrate_state(env) -- cb1 back to the game's when it is another stub's entry (the bench's state load does the same)
    self.box:set_u32("MAGIC", 0) -- install starts the whole mailbox again: nothing of the old stub's runs on
  end
  if ok then ok, err = loader.install(env) end
  if ok and how ~= "same" then ok, err = self:_cp_sound(how == "migrate") end
  if probe or not ok then
    local back = true
    if undo then
      back = env.state_restore(undo)
      if not back then self:dbg("could not bring this game back") end
    end
    if probe and ok then return true end
    if copy then -- the game is as it was: so is the list; a game that could not be brought back keeps its copy
      if back and (undo or not loaded) then copy.undo() else copy.done() end
    end
  end
  if not ok then
    self:dbg("could not load the save " .. id .. " (" .. how .. "): " .. tostring(err))
    if loaded then -- the state was read and gives no sound game: never again
      self:_cp_refuse(id, true)
      if how == "same" then return fail("broken", not probe and "note.cp_load_fail") end
      return fail("refused", not probe and "note.cp_old_refused")
    end
    return fail(err, not probe and "note.cp_load_fail")
  end
  if how == "migrate" then self.env.log("checkpoint: " .. id .. " of another build migrated to this one") end
  self.install_err, self.was_installed, self.want_stub = nil, true, true
  self:_cp_forget()
  self:_cp_forget_load()
  self.ingame = true -- loaded from the title too: Coop:_n reads this game's number, not the one from before the load
  self.trade:went_back(self:_n())
  self:_new_life()
  self.cp_from = id
  self:_run_after_load(run_before, manual)
  self.seen, self.peer_hi = nil, nil
  if self.peers then self:_trio_forget_peers(only) end -- every game of the trio is a new one
  local x = self.cp_expect or {}
  x.till, x.armed, x.loaded = self.frame + M.CP_EXPECT, true, true
  -- What a partner's game told of its puzzle pieces stays when its loaded game was already heard (it loads first: a guest), and
  -- goes when it was the game left behind (Coop:_on_hi). `only`: the others had loaded before this one
  if not only then
    for s in pairs(self.pieces or {}) do
      local newer = lives and self.peers[s] and self.peers[s].cp_life ~= lives[s]
      if not (x.peer or x.got and x.got[s] or newer) then self:_pieces_drop(s) end
    end
  end
  self.cp_expect = self.in_room and self.partner_present and x or nil
  self:_art()
  local p = checkpoint.pair_of(id)
  if p and was > self:_n() then cp:set_back(p, was) end
  if p then -- the state file is still the one its build took: the entry keeps that build's fingerprint
    -- after every other pair's saves: this is the game the next rejoin goes on with
    cp:add_auto(p, { id = id, t = cp:after(p), zone = e and e.zone or "", n = self:_n(), from = label, fp = e and e.fp })
  end
  self.cp_last, self.cp_due = self.frame, nil
  self.cp_loaded_at, self.cp_away_at = self.frame, nil
  -- a rolling copy still listed holds a game this load replaced (the game was not still for a newer one)
  local rolled = cp:keep_away()
  self.cp_rev = self.cp_rev + 1
  self:notify(say("note.cp_loaded", label_text(label)))
  if rolled and not copy and not manual then self:notify(say("note.cp_kept")) end
  if copy then
    copy.done()
    if not manual then self:notify(say("note.cp_kept")) end
  end
  return true
end

--- Handles a joint-checkpoint message from the partner (the "k*" family: hello, pair, save and load requests and answers).
---@param t string the message type
---@param msg table
function Coop:_cp_on_msg(t, msg)
  local cp = self.cp
  if not cp then return end
  local id = checkpoint.valid_id(msg.id) and msg.id or nil
  if t == "kl" then
    if self.is_host then self:_pp_hello(msg, 1, false, function(m) self:_cp_on_hello(m) end) end
  elseif t == "kv" or t == "kk" then
    self:_pp_on_msg(t, msg, self.trio and int(msg.from) or nil)
  elseif t == "kr" then
    self:_wb_on_msg(msg, self.trio and int(msg.from) or 1)
  elseif t == "kp" then
    if self.is_host or not checkpoint.valid_pair(msg.p) then return end
    if msg.nw == true then self.pp_new = msg.p end
    self.cp_pair, self.cp_both, self.pp.prev = msg.p, {}, nil
    self:_wb_told(msg.bf)
    for _, i in ipairs(type(msg.ids) == "table" and msg.ids or {}) do
      if checkpoint.valid_id(i) then self.cp_both[i] = true end
    end
    self.cp_rev = self.cp_rev + 1
    self:_cp_ask_waiting()
  elseif t == "kq" then -- guest: take a state now, filed once the host has its own
    local s, k = int(msg.s), int(msg.k)
    if k and (k < 1 or k > checkpoint.SLOTS) then k = nil end
    self.cp_in = nil -- the host has one take at a time: an older one still waiting is asked about, not in the way
    local ok = s and id and checkpoint.pair_of(id) == self.cp_pair and self:_cp_calm() and env_save(self, cp:tmp(id))
    if ok then
      self.cp_in = { s = s, id = id, till = self.frame + M.CP_REPLY }
      cp:take_wait(id)
      cp:add_wait({ id = id, slot = k, pre = msg.pre == true or nil, keep = checkpoint.valid_id(msg.to) and msg.to or nil,
        t = cp:now(), zone = self:_cp_zone(), n = self:_n(), fp = build.fp() })
    end
    self:send({ t = "ky", s = s, ok = ok and true or false })
  elseif t == "ky" then -- host: the guest has its state (or cannot now)
    local o = self.cp_out
    if not o or int(msg.s) ~= o.s then return end
    self.cp_out = nil
    local ok = msg.ok == true and self:_cp_still() and env_save(self, cp:tmp(o.id)) and cp:promote(o.id)
    local filed = ok and self:_cp_commit(o) -- before "kg": the guest files only what this game filed
    if filed then self:_wb_note(o.id) end
    if msg.ok == true then self:send({ t = "kg", s = o.s, id = o.id, ok = filed and true or false }) end
    if not ok then
      cp.fs.remove(cp:tmp(o.id))
      if o.slot and not self.cp_unwritten then
        -- the partner had its own: then it is this game that moved on while waiting (a menu, the help screen), so the partner is not blamed
        if msg.ok == true then self:event("not_possible", { op = "save", why = "busy" }, "note.cp_no_save")
        else self:event("peer_busy", { slot = o.slot }, "note.cp_peer_busy") end
      end
    end
    if o.load and o.load.back then self:_wb_filed(o, filed)
    elseif o.load then self:_cp_send_load(o.load.id, o.load.label, o.load.man) end -- the load goes on with or without the save before it
  elseif t == "kg" then -- guest: the host filed it too (or not)
    local i, wid = self.cp_in, nil
    if i and int(msg.s) == i.s then self.cp_in, wid = nil, i.id
    elseif not self.is_host then wid = id end -- the answer to a "ku"
    local w = wid and cp:take_wait(wid)
    if w then self:_cp_settle(w, msg.ok == true) end
  elseif t == "ku" then -- host: did this game file that one?
    if not (self.is_host and id) or (self.cp_out and self.cp_out.id == id) then return end
    local p, k = checkpoint.pair_of(id), int(msg.k)
    local d = p and cp.idx.pairs[p]
    local e
    if d and k then e = d.slots[tostring(k)] elseif p then e = cp:find(p, id) end
    local ok = e ~= nil and e.id == id and cp:has(id)
    if ok and self.cp_both and p == self.cp_pair then self.cp_both[id] = true; self.cp_rev = self.cp_rev + 1 end
    self:send({ t = "kg", id = id, ok = ok })
  elseif t == "kn" then -- guest: the host loads id in both games, this one first
    local ok, why = id ~= nil and cp:has(id), "that save is not on this device"
    local e = ok and self:_cp_entry(id)
    if ok and self.peer_bad then ok, why = false, "build" -- no checkpoint across builds
    elseif ok and e and e.x then ok, why = false, "refused"; self:notify(say("note.cp_old_refused")) end
    if ok then ok, why = self:_cp_can_load(); if not ok then why = "busy" end end
    if ok then
      local from = M.label_is_key(msg.fk) and msg.fk or type(msg.from) == "string" and logline.clip(msg.from, 60) or "some"
      self.cp_load_now, self.cp_mine = { id = id, label = from, ack = true, man = msg.m == true, only = self.trio and int(msg.to) == self.seat }, nil
      -- a trio: the other guest may load first, and its new game be heard before this load (Coop:_cp_do_load)
      for s, p in pairs(self.peers or {}) do
        self.cp_load_now.lives = self.cp_load_now.lives or {}
        self.cp_load_now.lives[s] = p.cp_life
      end
      self.cp_rev = self.cp_rev + 1
    else
      if why == "busy" then self:_ff_asked() end
      self:send({ t = "kd", id = msg.id, ok = false, why = why })
    end
  elseif t == "kd" then -- host: the guest loaded it (or could not)
    local lo = self.cp_load_out
    if not lo or msg.id ~= lo.id then return end
    self.cp_load_out = nil
    if msg.ok ~= true then self:_wb_loaded(msg.why or "the partner's load failed") end
    if msg.ok == true then
      self.cp_load_now = { id = lo.id, label = lo.label, man = lo.man }
      -- the guest forgot its own load request on "kn": one still on the Saves screen here was asked of the game this load replaces
      if self.cp_req then self.cp_req, self.cp_rev = nil, self.cp_rev + 1 end
      if self.cp_expect then self.cp_expect.armed = true end
    elseif msg.why == "refused" or msg.why == "broken" then -- of another build there: refused here too, the same notice
      self.cp_expect = nil
      self:_cp_refuse(lo.id, true)
      if msg.why == "broken" then self:event("load_failed", { why = "peer_failed", id = lo.id }, "note.cp_peer_load_fail")
      else self:notify(say("note.cp_old_refused")) end
      self:_cp_due("refused")
    elseif msg.why == "busy" and lo.again and not self.cp_hold then -- held until the partner is free, as when this game is the busy one:
      -- given up, both would play on from different moments (a trade cut between its two saves left one Pokemon in both games)
      self.cp_expect = nil
      self.cp_hold = { id = lo.id, label = lo.label, at = self.frame + M.CP_BUSY_RETRY }
    else
      self.cp_expect = nil
      self:dbg("the partner's game could not load it: " .. tostring(msg.why))
      self:event("load_failed", { why = "peer_failed", id = lo.id }, "note.cp_peer_load_fail")
    end
  elseif t == "kx" then -- guest: the host's game refused id (of another build): refused here too, nothing loads
    if self.is_host or not id then return end
    if self.cp_mine and self.cp_mine.id == id then self.cp_mine = nil end
    self:_cp_refuse(id)
  elseif t == "kw" then -- host: the guest asks for a save in a slot, or a load
    if not self.is_host then return end
    local k = int(msg.k)
    if msg.op == "save" and k and k >= 1 and k <= checkpoint.SLOTS then
      local ok, why = self:cp_save(k)
      if not ok then self:send({ t = "kz", op = "save", why = why }) end
    elseif msg.op == "load" and id and self.cp_both[id] and not self.cp_req then
      self:_cp_ask(id)
    else
      self:send({ t = "kz", op = msg.op == "load" and "load" or "save", id = id, why = "not possible now" })
    end
  elseif t == "kz" then -- guest: the host said no (or could not)
    if msg.op == "load" then self.cp_mine = nil end
    self.cp_rev = self.cp_rev + 1
    self:dbg((msg.op == "load" and "not loaded: " or "not saved: ") .. tostring(msg.why))
    local op = msg.op == "load" and "load" or "save"
    self:event("not_possible", { op = op, why = "busy" }, op == "load" and "note.cp_no_load" or "note.cp_no_save")
  end
end

--- Every frame (before the link's): a load agreed on the last messages, the timeouts, the host's autosave triggers, the solo autosave.
function Coop:_cp_tick()
  local cp = self.cp
  if not cp then return end
  if self.cp_solo_want then self:_cp_solo_want_tick() end
  local now = self.cp_load_now
  if now then
    self.cp_load_now = nil
    local ok, why = self:_cp_do_load(now.id, now.label, nil, now.man, now.only, now.lives)
    if ok and now.mark then cp:mark_alone() end -- the player's choice of this game: a rejoin does not load the pair's over it
    if now.ack then
      self:send({ t = "kd", id = now.id, ok = ok, why = not ok and ((why == "refused" or why == "broken") and why or "the load failed") or nil })
    end
    if now.only then self.cp_expect = nil end -- the other two loaded it before: no new games of theirs to wait for
    if ok and self.is_host and self.trio then self:_trio_cp_here(now.id) end
    if self.is_host then self:_wb_loaded(not ok and "the load failed" or nil) end
  end
  if self.trio and not self.cp_load_now then self.cp_load_now = self:_trio_cp_left() end
  local x, f = self.cp_expect, self.frame
  if x and (f > x.till or (x.peer and x.loaded and self.synced)) then self.cp_expect = nil end
  if self.cp_out and f > self.cp_out.till then
    local o = self.cp_out
    self.cp_out = nil
    if o.load and o.load.back then self:_wb_filed(o, false)
    elseif o.load then self:_cp_send_load(o.load.id, o.load.label, o.load.man)
    elseif o.slot then self:event("peer_busy", { slot = o.slot }, "note.cp_peer_busy") end -- the player's own save: said
  end
  if self.cp_in and f > self.cp_in.till then self.cp_in = nil; self:_cp_ask_waiting() end
  if self.cp_load_out and f > self.cp_load_out.till and self.cp_load_out.g and self.cp_load_out.yes then
    self:_trio_cp_loaded(self.cp_load_out) -- one of the two loaded it and the other says nothing: as when that one's link is cut
  elseif self.cp_load_out and f > self.cp_load_out.till then
    local lo = self.cp_load_out
    if lo.g then self:_trio_cp_unsaid(lo) end
    local lid, label, again, told = lo.id, lo.label, lo.again, lo.told
    self.cp_load_out, self.cp_expect = nil, nil
    self:_wb_loaded("no answer")
    -- nobody picked it: still owed, asked again (given up, a trade cut between its two saves left one Pokemon in both games)
    if again then self.cp_hold = { id = lid, label = label, at = f + M.CP_BUSY_RETRY, told = true } end
    if not told then self:event("load_failed", { why = "no_answer", id = lid }, "note.cp_no_answer") end
  end
  if self.is_host then self:_pp_tick() end
  self:_pp_asks_tick()
  self:_wb_tick()
  if self.pp.turn then self.cp_last = f -- on the way to an older pair (lib/coop/pairback.lua): no autosave, and no other load
  elseif self.is_host and self.cp_pair and self:_partner_ok() and self:_pp_proved() then
    local h, sc = self.cp_hold, self.screen
    -- a NEW GAME left by a reset for CONTINUE, before it was ever saved: the old game is back, and its pair with it
    if self.cp_fresh and not self.cp_fresh_saved and sc.chose == "continue" and not screen.in_speech(sc.where)
      and not sc:partner_in_speech() then
      self.cp_fresh = nil
    end
    -- NEW GAME picked: a game in a new game's speech, or one that picked NEW GAME (a hack whose new game opens in the
    -- overworld). Not a game that started it by itself (no save, so no menu): that one gets the pair's checkpoint back.
    local picked = not sc.auto_new and (sc.chose == "new" or screen.in_speech(sc.where))
      or not sc.peer_auto and (sc.peer_chose == "new" or sc:partner_in_speech())
    if h and picked then
      self.cp_hold, self.cp_fresh, self.cp_fresh_saved = nil, true, nil -- NEW GAME: nothing loads, and the old saves are kept as they are
      self:_cp_due("start")
      self.env.log("checkpoint: a new game, the saves of " .. self.cp_pair .. " stay")
    elseif h and self:_cp_hold_keeps(h) then -- a newer joint save of both games is kept, or the partner's number is not known yet
    -- CONTINUE, or a game that started by itself: the newest checkpoint both have, once this game can take it
    elseif h and (self.ingame or sc.auto_new or sc.peer_auto) and f >= (h.at or 0) and self:_cp_can_load() then
      if not h.at then self.env.log("checkpoint: both games load " .. h.id) end
      local ok, why = self:_cp_begin_load(h.id, h.label, true)
      if self.cp_load_out then self.cp_load_out.told = h.told end
      if not ok and why ~= "refused" then self:dbg("load failed: " .. tostring(why)); self:event("load_failed", { why = "failed", id = h.id }, "note.cp_load_fail") end
    end
    local sh = self.scene ~= nil and self.scene.state == "shared"
    if self.cp_was_scene and not sh then self:_cp_due("scene") end
    self.cp_was_scene = sh
    if f - self.cp_last >= M.CP_TIMER then self:_cp_due("timer") end
    -- never while a load waits: the two games are still of two different moments
    if self.cp_due and not self.cp_hold and not self.cp_out and not self.cp_load_out and f >= self.cp_try_at then
      self.cp_try_at = f + M.CP_RETRY
      if self:_cp_calm() and self:_cp_alike() then self:_cp_take({}) end
    end
  elseif self.cp_solo and not self.partner_present and f - self.cp_last >= M.CP_TIMER and f >= self.cp_try_at then
    self.cp_try_at = f + M.CP_RETRY
    if self:_cp_still() then self:_cp_take_solo() end
  end
  if not self.cp_solo then self:_cp_away_tick() end
end

-- A save of "Play alone", taken now (the caller checked the game is still): the rolling autosave (one file, always the newest), or
-- with `hand` the "Save now" one, which only the next "Save now" replaces
function Coop:_cp_take_solo(hand)
  local cp = self.cp
  local id = cp:next_solo()
  if env_save(self, cp:tmp(id)) and cp:promote(id) then
    local set = hand and cp.set_hand or cp.set_solo
    if not set(cp, { id = id, t = os.time(), zone = self:_cp_zone(), n = self:_n(), fp = build.fp() }) then
      if not self.cp_unindexed then self.cp_unindexed = true; self:notify(say("note.cp_unwritten")) end
      return false
    end
    self.cp_unindexed = nil
    self.cp_last = self.frame
    self.cp_rev = self.cp_rev + 1
    self.env.log("checkpoint " .. id .. (hand and " (alone, by hand)" or " (alone)"))
    return true
  end
  return false
end

--- "Save now" on the Saves screen of "Play alone": an entry of its own, which the rolling autosave never replaces. A raw emulator state in the device's
--- checkpoint folder, like every checkpoint: the .sav is never written (that is the game's own START > SAVE).
--- A game that is not free at the instant of the press (a door's fade, a step onto a trigger, a command of ours, a text) is not
--- refused: the save waits for the next free frame (Coop:_cp_solo_want_tick) and the player is told only when none came within
--- M.CP_SOLO_WAIT. True = saved or waiting; the Saves screen reads the wait as busy.
---@return boolean ok
---@return string? why
function Coop:cp_save_solo()
  if not self.cp or not self.cp_solo or self.partner_present then return false, "no such slot" end
  if self.cp_solo_want then return true end -- one press is already waiting
  if self:_cp_still() then
    if self:_cp_take_solo(true) then return true end
    return false, "the checkpoint could not be written"
  end
  self.cp_solo_want = { till = self.frame + M.CP_SOLO_WAIT }
  self.cp_rev = self.cp_rev + 1
  self:dbg("save now: waiting for a free moment")
  return true
end

-- Every frame while a "Save now" waits: taken on the first free frame; given up (and the player told once) when the wait runs out
-- or the game stops being one played alone
function Coop:_cp_solo_want_tick()
  local w = self.cp_solo_want
  local why
  if not self.cp_solo or self.partner_present then
    why = "a partner joined: saves are made together now"
  elseif self:_cp_still() then
    self.cp_solo_want = nil
    self.cp_rev = self.cp_rev + 1
    if not self:_cp_take_solo(true) then self:cp_refused("save", "the checkpoint could not be written") end
    return
  elseif self.frame > w.till then
    why = "your game was not free for 10 s (a menu, a text, a battle or a scene)"
  else
    return
  end
  self.cp_solo_want = nil
  self.cp_rev = self.cp_rev + 1
  self:cp_refused("save", why)
end

-- Why the two games cannot save or load together now, nil when they can: "alone" (no partner in the room), "silent" (its game
-- stopped answering), "other" (another version of the app) or "unproved" (not yet shown to be the players of these saves)
function Coop:_cp_apart()
  if not (self.in_room and self.partner_present) then return "alone" end
  if self.peer_silent then return "silent" end
  if not self:_pp_proved() then return self.peer_bad and "other" or "unproved" end
end

local APART = { alone = "play with your partner", silent = "your partner's game is not answering",
  other = "your partner runs another version", unproved = "your partner is not confirmed yet" }

--- The words of _cp_apart for the refusals.
function Coop:_cp_apart_why()
  local apart = self:_cp_apart()
  return apart and APART[apart]
end

-- ---- what the portal calls -----------------------------------------------------------------------------------------------

--- Save both games in slot `k` (the host does it; a guest's goes to the host).
---@param k integer slot 1..3
---@return boolean ok true when saved or asked of the host
---@return string? why the reason when it was refused
function Coop:cp_save(k)
  k = int(k)
  if not self.cp or not k or k < 1 or k > checkpoint.SLOTS then return false, "no such slot" end
  local apart = self:_cp_apart_why()
  if apart then return false, "slots save both games: " .. apart end
  if self.peer_bad then return false, "your partner runs another version" end
  if not self.is_host then
    self:send({ t = "kw", op = "save", k = k })
    return true
  end
  if self.cp_out or self.cp_load_out or self.cp_load_now or self.pp.turn then return false, "a save or a load is already under way" end
  if not self:_cp_calm() then return false, "both of you must be walking around, with no menu, text or battle" end
  self:_cp_take({ slot = k })
  return true
end

--- Load checkpoint `id`: with the partner both games load it (a guest's is a request to the host); alone only this device's own entries.
---@param id string
---@return boolean ok
---@return string? why the reason when it was refused
function Coop:cp_load(id)
  local cp = self.cp
  if not cp or not checkpoint.valid_id(id) or not cp:has(id) then return false, "that save is not on this device" end
  if not self:_partner_ok() then
    if not id:match("^solo%-") then return false, "your saves together: " .. self:_cp_apart_why() end
    local ok, why = self:_cp_can_load()
    if not ok then return false, why end
    -- in a game together, a copy or a hand save picked alone is the game the player chose (_cp_tick marks it)
    local _, kind = cp:find_solo(id)
    self.cp_load_now = { id = id, label = kind == "solo" and "own" or "mine", man = true, mark = not self.cp_solo and (kind == "before" or kind == "hand") }
    return true
  end
  if self.peer_bad then return false, "your partner runs another version" end
  if not self:_pp_proved() then return false, self:_cp_apart_why() end
  if not self.cp_both[id] then return false, "your partner does not have that save" end
  local e, k = cp:find(self.cp_pair, id)
  if self.is_host then return self:_cp_begin_load(id, label_of(e, k), nil, true) end
  if self.cp_mine then return false, "your last request is still waiting" end
  self.cp_mine = { id = id, label = label_of(e, k) }
  self.cp_rev = self.cp_rev + 1
  self:send({ t = "kw", op = "load", id = id })
  return true
end

--- Host: the answer to the guest's load request.
---@param accept boolean
---@return boolean ok
function Coop:cp_answer(accept)
  local r = self.cp_req
  if not r then return false end
  self.cp_req = nil
  self.cp_rev = self.cp_rev + 1
  local ok, why = false, "Player 1 said no"
  if accept then ok, why = self:_cp_begin_load(r.id, r.label, nil, true) end
  if not ok and why ~= "refused" then self:send({ t = "kz", op = "load", id = r.id, why = why, to = r.from }) end -- refused: "kx" told it
  return ok
end

--- A save picked before the game starts (the Local screen): loaded with the partner once they are in the room.
---@param id string?
function Coop:cp_prefer_id(id)
  self.cp_prefer = checkpoint.valid_id(id) and id or nil
end

--- The Saves screen: the history and the slots of this pair (or of the last one, alone), this device's own entries, and what waits.
---@return table? view nil while checkpoints are off
function Coop:saves_view()
  local cp = self.cp
  if not cp then return nil end
  local together = self:_partner_ok() and self:_pp_proved()
  local v = cp:view(self.cp_pair or cp:recent(), together and self.cp_both or nil)
  v.host, v.together = self.is_host, together
  local apart = self:_cp_apart()
  v.apart = apart ~= "alone" and apart or nil -- a partner is in the room and nothing can be saved: the Saves screen says why
  v.can_solo = (self.cp_solo and not self.partner_present) or nil -- "Play alone": the Saves screen offers Save now
  v.other = together and self.peer_bad == "build" or nil -- the partner has another version of the app: the list shows, nothing loads or saves
  v.pb = self.peer_bn -- the partner's build number, for the report bundle's partner.build; nil until its hi arrives
  v.req = self.cp_req and { id = self.cp_req.id, label = self.cp_req.label } or nil -- the KEY, as every entry's `from`: the portal says it in its own language
  local who = self:_pp_who() -- "Is this <name>?" (coop/pairproof.lua): the player answers with coop.cp_who(yes, who.q)
  v.who = who and { p = who.p, q = who.q, name = who.name, seat = self.trio and who.f or nil, risk = who.risk, back = who.back } or nil
  self:_wb_view(v, together)
  v.p = together and self.cp_pair or nil -- before the first save together no id says it
  v.nw = together and self.pp_new == self.cp_pair or nil -- a pair made because the partner is not the one this game's saves are with
  v.mine = self.cp_mine and self.cp_mine.id or nil
  v.busy = (self.cp_out or self.cp_load_out or self.cp_load_now or self.cp_solo_want or self.pp.turn) and true or nil
  v.run = self.x.run -- the badge of the game as it is (lib/runrec.lua): the Saves screen shows it on its run card
  return v
end
