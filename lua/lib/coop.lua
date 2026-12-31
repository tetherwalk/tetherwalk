-- SPDX-License-Identifier: GPL-3.0-or-later

-- The coop client: one Coop object per running game. It owns the connection to the partner, the shared state of the pair and the
-- per-frame loop, and is built by Coop.new(env) so tests can run it outside mGBA with a fake environment. The class is split by
-- concern into the modules under lib/coop/ (each adds its methods to the same class); this file holds the constructor, the notice
-- helpers and on_frame, and loads the rest.
--
-- env = {
--   socket   = function() -> mGBA socket-like object (connect/send/receive/add/close),
--   again    = the error receive returns when there is no more data (socket.ERRORS.AGAIN),
--   mem, rom_write8, checksum, game_code = see lib/loader.lua,
--   time     = function() -> seconds (os.time when absent; the tests set it),
--   notify   = function(text)  -- notice on top of the game (mGBA console buffer)
--   log      = function(text) }
local syms = require("data.symbols")
local rules = require("lib.rules")
local framing = require("lib.framing")
local flagsync = require("lib.flagsync")
local puzzle = require("lib.coop.puzzle")
local partner = require("lib.partner")
local mailbox = require("lib.mailbox")
local save = require("lib.save")
local loader = require("lib.loader")
local pair = require("lib.pair")
local trade = require("lib.trade")
local gamebox = require("lib.gamebox")
local policy = require("lib.flagpolicy")
local cheats = require("lib.cheats")
local extras = require("lib.extras")
local options = require("lib.options")
local art = require("lib.art")
local duel = require("lib.duel")
local screen = require("lib.screen")
local solo = require("lib.solo")
local reunite = require("lib.reunite")
local invite = require("lib.invite")
local follow = require("lib.follow")
local npcs = require("lib.npcs")
local sibtext = require("lib.sibtext")
local tweaks = require("lib.tweaks")
local skin = require("lib.skin")
local gamerules = require("lib.gamerules")
local challenge = require("lib.challenge")
local cage = require("lib.cage")
local guide = require("lib.guide")
local rnd = require("lib.randomizer")
local peers = require("lib.peers")
local A, K = syms.addr, syms.const
local C = require("lib.coop.common")
local say, M, Coop, int, pos_changed = C.say, C.M, C.Coop, C.int, C.pos_changed
local W = require("lib.coop.wire")
local CP_TYPES, IDENT, CP_THROUGH = W.CP_TYPES, W.IDENT, W.CP_THROUGH

--- Creates the coop client of one running game.
---@param env table the environment described in the header (socket, mem, rom_write8, checksum, game_code, notify, log, ...)
---@return table the Coop instance
function M.new(env)
  local self = setmetatable({
    env = env, save = save.new(env.mem), box = mailbox.new(env.mem), sync = flagsync.new(),
    frame = 0, framer = framing.new(),
    in_room = false, partner_present = false, is_host = false, room = nil,
    remote = nil, last_sent = nil, last_pos_frame = -100, obj_id = nil, obj_id3 = nil, obj_id4 = nil, pending = nil,
    last_gate = nil, blocked_seen = 0, last_notice = -1000, pending_state = nil,
    last_hb = nil, last_hb_frame = 0, hb_still = 0, hb_warned = false, want_stub = false, install_err = nil,
    spawn_failures = 0, pb_request = nil, pb_retry_at = nil, ask_held = false, pb_fallback = false, pb_release = false, pb_continue = false, flags_held = {}, ql_held = {}, last_peer = 0,
    gift_q = {}, item_got = {}, got_at = {}, mark_wait = {}, story_late = {}, fx_q = {}, host_rules = nil, sent_ru = nil, outq = "",
    ob = { items = {}, count = 0, on = false }, -- deliveries not yet answered `ga` (coop/outbox.lua)
    peer_sc = nil, sent_sc = nil,
    -- the exclusive pick (story.claim): the host's claim table ({ h, g }; the guest's copy of it), this game's pick screen
    -- ({ slot, want, at }), the partner's per-player steps done per shared scene (sid -> n) and when the partner was lost in one
    claims = {}, pick = nil, step_peer = {}, step_seat = {}, step_end = {}, step_lost = nil,
    -- this game's life (a new one on every fresh load), the partner's life last seen
    -- (nil = not paired), whether this life has been together yet (clean), the partner's last "hi", the return to the last
    -- joint save, the deliveries already received (gift_last), the room to go back to
    life = nil, seen = nil, clean = false, must_reload = false, peer_hi = nil, ingame = false, hi_key = nil,
    fresh_hi = false, peer_n = 0, last_n = 0, was_synced = false, gift_last = 0, native_save = nil,
    target = nil, link = nil, joining = nil, reconnect_at = nil,
    retries = 0, -- tries to come back since the last answer "joined" (Coop:_retry_delay)
    told = {}, -- the troubles already said (Coop:first_time)
    dice = env.seed or (os.time() ~ math.floor(os.clock() * 1e6) ~ (tonumber(tostring({}):match("(%x+)$"), 16) or 0)) & 0x7FFFFFFF,
    -- the real "partner nearby" gate (the one in the mailbox is open in free mode), free
    -- mode (this game's decision, the partner's, what was sent), a cheat flag that came from the partner
    real_gate = nil, free = false, ck_in = nil,
    -- the portal's settings table (lib/options.lua) and the plan already applied
    options = nil, options_applied = nil, options_money = nil,
    -- who decides the shared settings (docs/settings.md): the host's requests waiting for an answer (reqs), the ones this
    -- guest sent (mine), the last answer, the shared values last shown to the portal, and a counter the status key follows
    reqs = {}, mine = {}, req_n = 0, answer = nil, shown = nil, rules_rev = 0,
    -- screen sync: the title follow and the shared boxes; the keys this client added to the game
    screen = screen.new(env.mem), keys_added = 0,
    -- story lock-step: the shared scene running here ({ p, sid, state = "shared", role, steps,
    -- step }: the per-player steps it ran and the one under way), the last SCENE_SEQ seen; this game's request ({ s, p, g, m,
    -- ask, state }) and the partner's ({ s, p, g, m, lt, f, ask, go, state }), our counter, a start to make again, the B
    -- button's cancel, whether this client holds the controls, the story list's key and next reading, where a story start
    -- continues the last one (no new Go)
    scene = nil, scene_seq = nil, ls_out = nil, ls_in = nil, ls_n = 0, ls_again = nil, cancel_ls = false, holding = false,
    list_key = nil, list_at = 0, list = {}, list_out = nil, cont = nil,
    -- a stopped story trigger: the step back off its tile still to be made ({ dir, x, y })
    back = nil,
    -- story mode "individual": this game's story digest last sent ("rd"), the partner's ({ h, p }),
    -- and the last setting change refused ({ n, k, v, why }, shown by the portal)
    rd_sent = nil, peer_rd = nil, refused = nil,
    -- the story invitation: the one this player sent ({ s, p, at }), the partner's ({ s, go }), our
    -- counter; the partner indicator's mode (set by the portal), the map geometry read from the ROM, and the view the portal draws
    -- (invite and hint) with a counter the status line follows
    invite_out = nil, invite_in = nil, invite_next = nil, invite_n = 0, hint_mode = "invite", view = {}, view_text = nil, view_key = nil, view_rev = 0,
    -- story follow: this game's crossing through a story warp ({ g, m } it leads to, as follow and
    -- as lead), the partner's crossing waiting to be followed here, the wait on the far side for the partner ({ g, m, locked }),
    -- the keys taken off the game's read at a held story warp (and whether the player pressed them), where the controls were
    -- last free, the map this game is on
    follow = nil, lead = nil, follow_in = nil, wait = nil, keys_off = 0, keys_hit = false, moment = nil, calm = nil,
    -- the leash: the keys it takes off the next read, the reads where it took a pressed one, the last mask it logged
    leash_off = 0, leash_hits = 0, leash_said = 0,
    -- a refused press to tell, its last notice, who it was; per other player (seat, 0 in a duo) the last position the leash
    -- measured and the anchor that stands in for one on another map; who counted this frame; since when it is stretched, the
    -- status flag and its rev; the frame this game took a warp tile itself
    leash_tug = false, leash_note_at = -1000, leash_who = nil, leash_seen = {}, leash_anchor = {}, leash_near = {},
    leash_far_at = nil, leash_far = false, leash_rev = 0, crossed = nil,
    at_map = nil, stepped_at = -1000,
    -- joint checkpoints: the store (nil = off) and "Play alone"; the pair, the ids both have, the
    -- partner's highest number; an autosave due (why) and its next try, the last one; a take this host asked for (out) or this
    -- guest answered (in); a load asked for, one to run on the next frame, the partner's new game expected after it; the
    -- guest's load request waiting for the host (req) and the one this guest sent (mine); a save picked before entering; the
    -- partner's last life (kept over a leave); a counter the status line follows; the last delivery sent
    cp = nil, cp_solo = false, cp_pair = nil, cp_both = {}, cp_peer_seq = 0, cp_due = nil, cp_try_at = 0, cp_last = 0,
    cp_out = nil, cp_in = nil, cp_load_out = nil, cp_load_now = nil, cp_expect = nil, cp_req = nil, cp_mine = nil, cp_solo_want = nil,
    cp_prefer = nil, cp_peer_life = nil, cp_rev = 0, cp_was_scene = false, gf_at = nil,
    -- what the partner's build and ROM are to this one (nil = the same, "build", "rom", "cfg"), the partner's export
    -- number, the life whose save got the layout marker
    peer_bad = nil, peer_bn = nil, marked = nil,
    -- this game's run digest once it started ({ value, hack, late }, Coop:_run_tick) and the partner's from its "hi" (dg, dl);
    -- how many "ru" this guest took from its host (the status line's settings.host_cfg.n)
    my_dg = nil, peer_dg = nil, ru_n = 0,
    onward = nil, -- "Continue from my game": what was written here and no save has yet (lib/coop/continue.lua)
    build_key = nil, -- this client's build key when not lib/build.lua's (the tests: two builds in one Lua)
    wipe_n = 0, wipe_due = nil, -- (Coop:_wipe_tick)
    x = M.x_new(), -- the extras (Coop:set_extras): wants, the partner's data, counters, signals, fast-forward
    -- NPC sync (lib/npcs.lua): its state, when our last mailbox command finished (a script it starts is
    -- not a talk), the last busy notice shown
    npcs = npcs.new(), cmd_done_at = -100, npc_notice = -1000,
    -- (lib/coop_trio.lua): a trio room (relay v3), this game's seat, one record per other seat (lib/peers.lua), the
    -- seat each session id belongs to, the ally (the seat of the pairwise exchange under way), the joint save this game
    -- coordinates and the seat that coordinates each one it follows, the one seat a hello goes to, the host's guests' checkpoint
    -- hellos, the seat of each settings request and of a checkpoint request
    trio = false, seat = nil, peers = nil, peers_room = nil, sid_seat = {}, sid_n = 0, ally = nil, sv_lead = nil, sv_from = {},
    svf_n = 0, hello_to = nil, cp_guests = {}, cp_kw_from = nil,
  }, Coop)
  self.geo = invite.new(env.mem)
  self.geo_rel = function(a, b) return self.geo:rel(a, b) end -- the partner's ghost across a map connection
  self.tweaks = tweaks.new(env)
  self.skin = skin.new(env)
  self.extras = extras.new(self.save, function()
    self.pair.rules = self.pair.rules or {}
    return self.pair.rules
  end)
  self.gamerules = gamerules.new(env.mem, self.save, self.extras)
  self.challenge = challenge.new(env.mem, self.save)
  self.challenge.cage_agreed = function() return not self.trio and not cage.OFF and cage.agreed(self.save) end
  self.challenge.cage_lost = function(pid) return cage.lost(self.save, pid) end
  self.challenge.orders = self.extras -- no_held_items puts items in the bag through the extras' queue
  self.pair = pair.new(env, function(msg) self:send(msg) end, self.save)
  self.pair.partner_name = function() return self:_partner_name() end
  self.pair.party_back = function() self.challenge:faints(self:_rules()) end
  self.trade = trade.new(env, function(msg) self:send(msg) end, {
    -- nor while a checkpoint loads: what the partner answers until its new game greets is dropped, and both would wait for ever
    ok = function() return self:_partner_ok() and self.real_gate == 0 and not self.cp_hold and not self.cp_expect end,
    online = function() return self:_partner_ok() end,
    synced = function() return self:_synced() and not self.cp_expect end,
    peer_n = function() return self.peer_n end,
    quiet = function() return self:_seats_quiet() end,
    free = function() return self:_free_for_pair() end,
    n = function() return self:_n() end,
    next_n = function() return self:_next_n() end,
    turn = function() return self.trio and self.seat or 0 end,
    trio = function() return self.trio end,
    set_n = function(n) self:_set_n(n) end,
    unsaved = function() return self:_n() == 0 or (self.peer_n or 0) == 0 end,
    saved = function(n) self:_saved(n) end,
    duel = function() return self:_duel_offer() end,
    talk = function(slot) self:_trio_talked(slot) end,
    seats = function() return self:_trio_seats() end,
    ingame = function() return self.life ~= nil end,
    busy = function() return self:_peer_busy() end, -- partner bubbles: what the one talked to is busy with, and their name
    watch = function() return self:_watch_offer() end, -- their solo battle may be watched: "yes", "no" (they refuse) or nil
    watch_open = function() self:_watch_open() end,
    trades = function() return self:_rules().trades end,
    other_build = function() return self:_trade_build() end,
    refused_build = function() self:notify(say("note.peer_build")) end,
    duel_go = function(f, c) duel.set_crown(self.save, c); self.duel_go = { f = f, till = self.frame + M.DUEL_GO_TIMEOUT } end,
    duel_allow = function(f, c) duel.set_crown(self.save, c); self:duel_allow(f) end,
    cage = function() return self:_cage_view() end,
    cage_no = function() self:_cage_later(M.CAGE_NO_WAIT) end,
    cage_go = function(pid) self.duel_go = { f = duel.SINGLE, till = self.frame + M.DUEL_GO_TIMEOUT, cage = pid } end,
    cage_allow = function(pid) self:duel_allow(duel.SINGLE, pid) end,
    reunite = function(any) return self:_reunite_view(any) end,
    reunite_state = function()
      if self:_ql_replaying() then return end -- the recap's replayed values are not this story
      self:_once_unhide()
      local f, v = self.save:flags_raw(), self.save:vars_raw()
      if f and v then return flagsync.hex(self:_with_owed(f, true)), flagsync.hex(v) end -- what this game still waits for is its story too
    end,
    reunite_apply = function(f, v) return self:_reunite_apply(f, v) end,
    continue = { -- "Continue from my game" (lib/coop/continue.lua)
      ok = function() return self:_continue_ok() end,
      here = function() return self:_continue_here() end,
      state = function() return self:_continue_state() end,
      keep = function() return self:_continue_keep() end,
      plan = function(msg) return self:_continue_plan(msg) end,
      write = function() return self:_continue_write() end,
      undo = function() self:_continue_undo() end,
      saved = function() self:_continue_saved() end,
    },
  })
  self.sib = sibtext.new(env, sibtext.load()) -- the siblings' pages at the story beats (nil on a game without the data)
  self.rival = M.rival_line(env) -- the shared starter's redirect of the rival's compares (nil on a game without the rule)
  self.gbox = gamebox.new(env.mem) -- the texts in the game's own box (off until the player turns it on)
  for _, why in ipairs(M.off_here()) do env.log("off on this game (its data have no address yet): " .. why) end
  return self
end

--- The features this ROM's data leave without an address (a name false in data/<rom>/ section 1): each
--- module turns its own off; this is the one line per feature the log shows at the start. Empty on every vanilla game. An
--- option the ROM's record lacks (data/roms.lua: the portal does not offer it) is not listed: its reason stays in the data.
---@return string[] one line per feature this ROM's data cannot provide
function M.off_here()
  local out, lacks = {}, {}
  for _, id in ipairs((require("lib.romselect").current or {}).lacks or {}) do lacks[id] = true end
  if not solo.BASE then out[#out + 1] = "the solo state, the challenge marks and the randomizer settings in the save (SB1_UNUSED)" end
  if not screen.HAS_PRINTER then out[#out + 1] = "the sped-up text mirror and the shared boxes' speed (sTextPrinters)" end
  if not save.SB2_DEX_SEEN then out[#out + 1] = "the shared Pokédex seen flags (SB2_DEX_SEEN)" end
  if challenge.OFF then out[#out + 1] = "the challenge rules (" .. challenge.OFF .. ")" end
  if not rnd.EFFECTS and not rnd.OWN then out[#out + 1] = "the randomizer's changes to the ROM (this game's data carry no tweaks rnd for its packed Pokemon layout)" end
  for _, k in ipairs(rnd.KEYS) do if rnd.ABSENT[k] and not lacks[k] then out[#out + 1] = "the randomizer's " .. k .. ": " .. rnd.ABSENT[k] end end
  for _, k in ipairs(tweaks.KEYS) do if tweaks.OFF[k] and not lacks[k] then out[#out + 1] = "the setting " .. k .. ": " .. tweaks.OFF[k] end end
  return out
end

--- What the player sees. Always a string-table text (say(key, ...)); the detail behind it (reasons, codes, counters) goes to
--- self.env.log, which the portal keeps out of the player's sight.
---@param text string a string-table text for the player
function Coop:notify(text)
  if self.gbox and self.gbox.on then return self:to_box(text) end
  self.env.notify(text)
end

--- the setting "texts in the game's box", personal to the device (the
--- portal's Settings send it; bare mGBA: coop.textbox(true) in the scripting console). Off: what waits goes the old way at once.
---@param on boolean true to show notices in the game's text box
function Coop:textbox(on)
  if on then self.gbox.on = true else self.gbox:off() end
  self:dbg("texts in the game's box: " .. (on and "on" or "off"))
end

--- A notice in the game's box, shown when the player is free (Coop:_gbox_free); the old way (env.notify: mGBA's console, the portal's
--- panel) when the setting is off, the player is not in the overworld with the patch, or the box cannot be had soon (gamebox.WAIT)
---@param text string
function Coop:to_box(text)
  local fall = function(t) self.env.notify(t) end
  if not self.gbox.on or not (self.ingame and loader.installed(self.env) and self.save:overworld()) then return fall(text) end
  self.gbox:push({ text = text, fallback = fall }, self.frame)
end

--- The player is free for a box: still (Coop:_cp_still: overworld, no script, lock, menu, command, battle, trade or save of ours),
--- and no shared scene, walk or story hold between the two games
---@return boolean
function Coop:_gbox_free()
  return self:_cp_still() and not (self.scene or self.ls_out or self.ls_in or self.follow or self.lead or self.wait or self.follow_in
    or self.holding or self.trade.want_open or self.pick)
end

function Coop:_gbox_tick()
  local g = self.gbox
  if not g.showing and #g.q == 0 then return end
  g:tick(self.frame, function() return self:_gbox_free() end, function(e)
    if not self.trade:show_text(e) then return false end
    self:dbg("in the game's box" .. (e.ask and " (a question, " .. e.ask .. ")" or "") .. ": " .. e.text)
    return true
  end, function(e) return e.sess ~= nil and self.trade.s == e.sess end)
end

--- Debug detail: the client's log only
---@param text string
function Coop:dbg(text) self.env.log(text) end

--- a happening the portal shows as a dialog (portal.gd EVENT_CODES, notices.gd from_event): env.event({ code = ..., payload })
--- logs "@@coop-event {json}". Only a portal sets env.event (coop_main.lua); without one (bare mGBA, the bench, the tests) the player
--- still reads the string-table notice `key`. A nil key is a happening that has no notice of its own.
---@param code string event code the portal knows
---@param payload? table extra fields sent with the event
---@param key? string string-table key of the fallback notice
---@param ... any format arguments of the notice
function Coop:event(code, payload, key, ...)
  local ev = self.env.event
  if ev then
    payload = payload or {}
    payload.code = code
    ev(payload)
  elseif key then
    self:notify(say(key, ...))
  end
end

--- True when a portal is attached: it has other ways to tell the player (the events above, the status line's refused and saves.req)
---@return boolean
function Coop:_portal() return self.env.event ~= nil end

--- The partner's picks for a pair battle, named from the game's own species table (a ROM without one: no names).
---@param sp integer[] species ids of the partner's picks
---@return string notice text
function Coop:_picks_note(sp)
  local ids = {}
  for i = 1, math.min(#sp, 3) do ids[i] = tostring(sp[i]) end
  self:dbg("partner picks (species ids): " .. table.concat(ids, ", "))
  local names = {}
  for i = 1, math.min(#sp, 3) do
    local n = guide.species_name(self.env.mem, sp[i])
    if not n then return say("note.partner_picked") end
    names[#names + 1] = n
  end
  return say("note.partner_picks", table.concat(names, ", "))
end

--- Species and item names for the notices, read live from the game's own tables (lib/guide.lua; nil where a ROM has none)
---@return table item(id) and species(id) name lookups
function Coop:_names()
  local mem = self.env.mem
  return { item = function(id) return guide.item_name(mem, id) end, species = function(id) return guide.species_name(mem, id) end }
end

--- A refused save or load from the portal: the reason is logged, the notice says only what happened.
---@param op string "save" or "load"
---@param why string refusal reason
function Coop:cp_refused(op, why)
  if why == "refused" then return end -- of another build: the notice was given (Coop:_cp_refuse)
  self:dbg((op == "save" and "not saved: " or "not loaded: ") .. tostring(why))
  -- nothing there to save or load (an unknown slot or save) or not now (the portal words each)
  local nothing = why == "no such slot" or why == "that save is not on this device"
  self:event("not_possible", { op = op, why = nothing and "no_save" or "busy" }, op == "save" and "note.cp_no_save" or "note.cp_no_load")
end

--- Whether this frame ends while the engine is moving the save blocks (Save:moving): nothing of the game is read or written in it. The
--- move takes about two frames; past MOVING_MAX in a row it is something else (a game that uses its heap another way) and the client goes on.
---@return boolean
function Coop:_blocks_moving()
  return (self.moving_n or 0) < M.MOVING_MAX and self.save:moving()
end

--- Call once per frame (callbacks:add("frame", ...)).
---@return boolean? ran false when the frame was let pass (the save blocks were on the move)
function Coop:on_frame()
  self:_sound_tick() -- first of all: also while the save moves or the mod is off
  self:_slot_tick()
  if self:_blocks_moving() then self.moving_n = (self.moving_n or 0) + 1; return false end
  if self.moving_n and not self.save:moving() then self.moving_n = nil end
  rules.enter()
  self:_frame()
  rules.leave()
end

function Coop:_frame()
  self.frame = self.frame + 1
  self.sync.now = self.frame
  self.keys_off, self.leash_off = 0, 0 -- worked out again below, in the overworld
  if self.keys_added ~= 0 and self.env.keys then
    self.env.keys.clear(self.keys_added)
    self.keys_added = 0
  end
  local test = self.test
  if test and test.failed then return end -- a modified game that failed the self-test: it plays alone, untouched
  self:_leftover_script_tick() -- before anything below asks whether a script runs
  local l = self.link or self.joining
  if not self.sock and l and self.reconnect_at and self.frame >= self.reconnect_at and self:_may_reconnect() then
    self.retries = self.retries + 1
    self.reconnect_at = self.frame + self:_retry_delay() -- should this one not even connect
    self.reach_at = nil -- one verdict, one attempt
    if self:connect(l.addr, l.port) then
      if l.meet then self:send(l.meet)
      elseif l.create then self:send({ t = "create", n = l.n, v = M.PROTO, ga = true })
      else self:send({ t = "join", room = l.room, seat = l.seat, was = l.was, k = l.k, v = M.PROTO, ga = true }) end
    end
  end
  if self.sock and #self.outq > 0 then self:_flush() end
  if self.sock and self.frame % M.PING_EVERY == 0 then self:send({ t = "ping" }) end
  if self.sock then self:_quiet_tick() end
  self:_ob_tick()
  self:_pk_tick()
  if self.in_room and self.partner_present and self.frame % M.KEEPALIVE_EVERY == 0 then self:send(self.pair:keepalive()) end
  if (self.pair:busy() or self.pb_request or self.trade:trading()) and self.frame - self.last_peer > M.PEER_SILENCE + (self.x.pb_grace or 0) then
    self:_pair_lost("your partner is not responding (10 s with no news from them)", true, true, "note.pair_cancelled_silent")
  end
  self:_rc_tick() -- the reserve replaces a beaten fighter (lib/coop_reserve.lua); its claim goes before the cable's command
  self:_ask_hold_tick()
  self:_pump_pair() -- also in battle: it is the cable
  -- also in battle and in a menu: the partner may load its save or come back meanwhile, and waits for this game's word
  if self.frame % M.CAGE_EVERY == 0 and self.partner_present then
    self.cage_on = self:_rules().cage_match and not self.trio and not cage.OFF
  end
  if self.cage_on then self:_cage_tick() end
  self:_lend_tick() -- the reserve's part of a trio battle (lib/coop_pick.lua), also in its whiteout
  self:_ko_tick() -- no Pokémon that can fight in the field: the whiteout (lib/coop_ko.lua)
  self:_aiplus_tick() -- Extreme+: the AI battlers of a pair battle, once a frame
  self:_aiplus_solo_tick() -- Extreme+: the AI battler of a solo single trainer battle, once a frame
  self:_tune_knobs_tick() -- the per-level AI knobs (the vanilla games, not the hacks), once a frame
  self:_unstall_tick() -- Radical Red: CFRU's Toxic Debris command on its third trigger, in every battle
  self.trade:scene_strings()
  self.trade:tick() -- also in the party, bag and trade screens
  self:_x_trade_note()
  self:_away_tick()
  self:_gbox_tick()
  self:_ov_tick()
  self:_bz_tick()
  self:_bs_tick()
  self:_cp_tick()
  self:_x_tick()
  if self.frame % 8 == 0 then self:_rnd_tick() end -- before _tune: a started game's randomizer is in force from its first frame
  if self.frame % 8 == 0 and self.ingame then self:_challenge_tick(); self:_run_tick() end
  if self.frame % 8 == 0 and loader.installed(self.env) then self:_tune() end -- the settings change seldom
  if self.frame % 8 == 0 and self.ingame then self:_cap_tick() end -- in battle, where the field stub does not run
  if self.frame % 8 == 0 then self.gamerules:watch() end -- a battle: _tune does not run in it (held_restore)
  self:_link_frame()
  if self:_snap_tick() then return end -- the state from before a shared scene was loaded: a new frame first
  if self.ck_in then -- the partner enabled cheat mode: this save is flagged too, once both games are at the same point
    local h = self.peer_hi
    if self.trio then -- the hi of whoever runs that life, not the nearest player's
      for _, p in pairs(self.peers) do if p.hi and p.hi.l == self.ck_in then h = p.hi end end
    end
    if h and h.l ~= self.ck_in then
      self.ck_in = nil -- their game was loaded again since
    elseif h and self:_synced() and self.save:sb1() then
      self.ck_in = nil
      if not cheats.on(self.save) and cheats.record(self.save, "partner") then
        self:notify(say("note.cheat_partner"))
      end
    end
  end
  self:_lock_batch_tick() -- a profile's locked rules asked in an earlier frame leave as one request
  self:_step_tick() -- also outside the overworld: the per-player steps of a shared scene and the exclusive pick
  self:_pick_tick()
  self:_fourth_tick() -- the third player's fourth starter (a trio's seat 2 only)
  self:_field_park_tick()
  self:_sib_tick()
  -- Emerald: who is played and whose home the story takes are two things (lib/story_side.lua); in a room and alone
  local host = self.peers and self.peers[require("lib.peers").HOST_SEAT]
  local told = not self.is_host and self.partner_present and (host and host.remote or not host and self.remote) or nil
  require("lib.story_side").tick(self.env, self.save, self.save:overworld(), told and told.side)
  local partner = self:_partner_ok()
  self.screen.host = self.is_host -- the main menu's pick (lib/screen.lua _menu_gate) needs it before the overworld sets it
  local tm, note = self.screen:title_tick(self.frame, partner)
  if tm then self:send(tm) end
  if note then self:notify(note) end
  if partner and self.screen.where ~= self.ts_sent then
    self.ts_sent = self.screen.where
    self:send({ t = "ts", s = self.ts_sent, lm = true, sg = true }) -- lm: this client waits at list menus; sg: _keys_mixed (screen.lua)
  end
  if self.screen.stage == 5 then -- a new game's intro: its boxes, its text speed and the boy/girl choice in lock-step
    self:_scene_tick(true)
    local ig, gnote = self.screen:gender_tick(self.frame, partner, self:_partner_name())
    if ig then self:send(ig) end
    if gnote then self:notify(gnote) end
    return
  end
  if not self.save:overworld() then
    -- A battle, a whiteout or a map load: the engine sets the field lock again itself on the way back (CB2_WhiteOut, the
    -- field return callbacks and their tasks), so a hold of ours from before is forgotten here, without a write. Released
    -- later, it would write 0 under the engine's own lock: FireRed's whiteout (FieldCB_RushInjuredPokemonToCenter) then
    -- waits for a press on a seat that reads free (the trio's beaten fighter). A hold still wanted is written again by
    -- _hold_controls on the first overworld frame.
    self.holding = false
    self:_ls_gone() -- a partner who leaves while this game is here takes their requests along
    -- REJOIN-IN-BATTLE: the position is only read in the overworld, so a game in a battle that was asked for its position again
    -- (a rejoin, the partner's hello: last_sent cleared) sent nothing and the partner's map showed no avatar until the battle
    -- ended. The last overworld position is the spot the battle was fought from.
    if self.last_sent == nil and self.last_ow_pos and self.in_room and self.partner_present then self:_send_pos(self.last_ow_pos) end
    return
  end
  local pos = self.save:position()
  if not pos then return end
  if test then
    local why = test:frame(loader.installed(self.env))
    if why then return self:_selftest_fail(why) end
  end
  -- the avatar's state (bike, surf, dive) travels on `pos` as `v` (the partner's ghost shows it); nil on foot
  pos.v = self.env.mem.read8(A.gPlayerAvatar) & art.AVATAR_MASK
  if pos.v == 0 then pos.v = nil end
  local tone = skin.tone(self:_rules().own_skin)
  pos.k = tone and tone.k -- this player's skin tone (lib/skin.lua); nil: the game's own
  local hue = skin.hue(self:_rules().own_clothes)
  pos.c = hue and hue.k -- and clothes colour
  local hair = skin.hair(self:_rules().own_hair)
  pos.h = hair and hair.k -- and hair colour
  -- a CFRU following Pokemon travels on `pos` as `f` (its graphics id); the partner's game draws it behind the ghost
  -- (in a trio too, each other game behind this seat's ghost)
  pos.f = require("lib.npcs").follower_gfx(self.env.mem) or nil
  -- a step that starts this frame travels at once as `ma` (lib/partner.lua step_watch), the ghost replays it
  self.step_w = self.step_w or {}
  -- (`partner` is a local here); a step across a map connection is carried onto the new map (Geo:rel)
  pos.ma = require("lib.partner").step_watch(self.step_w, self.save:object(self.save:player_object_id()), pos, self.geo_rel)
  self.last_ow_pos = { group = pos.group, map = pos.map, x = pos.x, y = pos.y, dir = pos.dir, elev = pos.elev, gender = pos.gender, v = pos.v, f = pos.f, k = pos.k, c = pos.c, h = pos.h }
  self:_frame_tick(pos)
  self:_scene_tick()
  -- the game of this life is gone (a reset) and the loaded one has no patch, or plays its recap: its map is no crossing yet
  if self.ingame or not self.life then
    self:_invite_tick(pos)
    self:_follow_tick(pos)
  end
  self:_view_tick(pos)
  local ql = self:_ql_replaying() -- no story state leaves this game during the Quest Log recap
  local undoing = self.rbf and not self.rbf.loaded -- going back to before a shared scene: the story told is the one after it
  -- restarted: the game this client was in is gone (a reset) until the patch is in again, and the save loaded meanwhile
  -- is not a write to send; its story is told once it is taken in (Coop:_new_life)
  local restarted = self.life and not self.ingame
  if self.state_due and self.in_room and self.partner_present and not ql and not undoing and not restarted then
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if f and v then
      -- What was written with no partner in the room (a dropped connection) is told by the snapshot alone, and weighed there with
      -- the partner's own. What was written with one goes first as the live write it is: a snapshot cannot tell of a cleared flag.
      if self.story_apart then
        local _, vch = self.sync:scan(f, v)
        self:_league_fell(vch)
        self.story_apart = nil
      else self:_story_scan(f, v) end
      self:_league_tell() -- the one thing written alone that no snapshot tells
      local msg = flagsync.snapshot_message(self:_with_owed(f), v)
      msg.pz = 1 -- this build sends its puzzle pieces as they change in "individual" too (lib/coop/puzzle.lua)
      msg.zb, self.state_zb = self.state_zb, nil -- the answer to the partner's "zb"
      self.told_again = self.tell_again and self.told_again + 1 or 0
      msg.r = self.told_again
      -- three players: a guest's own story, with the life it is of. It can arrive before the hello that says so (lib/coop/own.lua)
      msg.sp = self.trio and not self.is_host and solo.mode(self.save) == 2 and self.life or nil
      -- the story mode in force goes before the story it says how to merge (a host that just loaded its game may hold it apart)
      if self.is_host and not (self.sent_ru and self:_rules().free_mode == self.sent_ru.free_mode) then self:_send_rules() end
      msg.rzb, self.state_rzb = self.state_rzb, nil -- the same between two languages
      self:send(msg)
      self.state_due, self.tell_again = false, nil
    end
  end

  -- where the map holds puzzle pieces, this game's writes go out before the position they are for: a partner that comes here
  -- takes them (lib/coop/puzzle.lua)
  if self.in_room and self.partner_present and puzzle.on(pos.group .. "." .. pos.map) and pos_changed(self.last_sent, pos)
      and not ql and not restarted then
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if f and v then self:_story_scan(f, v) end
  end

  if self.in_room and self.partner_present and (pos.ma or pos_changed(self.last_sent, pos)
      and self.frame - self.last_pos_frame >= M.POS_EVERY) then
    self:_send_pos(pos)
  end

  self:_rules_tick() -- before merging state: "ru" arrives before "state" and decides whether legendaries are merged
  -- not before a loaded game is taken in, nor while the partner may be going back to before a shared scene as this game did
  -- nor, while "together" is held back, before the hello that says whose story it is (it follows within a frame)
  if not self:_rb_waits() and self.pending_state and not ql and self.ingame and not self:_story_unsaid() then
    local hosts = self:_story_of_host()
    self:_apply_state()
    if hosts and self:_story_of_host() ~= hosts then self:_story_met() end
  end
  self.extras:tick()
  self:_options_tick()

  if self.in_room and self.frame % M.SYNC_EVERY == 0 then
    local f, v = self.save:flags_raw(), self.save:vars_raw()
    if f and v and not ql and not restarted then -- the baseline of the scan stays the saved values the recap restores
      self:_story_scan(f, v)
      if policy.individual and self.partner_present then -- "individual": the partner learns whether the stories differ
        -- (told again when the partner's version is known: each side only compares the form both use)
        local older = self:_reunite_old()
        local h = reunite.digest(f, v, older)
        if h ~= self.rd_sent or older ~= self.rd_old then
          self.rd_sent, self.rd_old = h, older
          self:send({ t = "rd", h = h, p = reunite.progress(f), o = older or nil })
        end
      end
    end
    self:_dex_tick()
    self.cage_on = false
    if self.partner_present then
      local r = self:_rules()
      local cl = self.challenge:message(r, self.life)
      if cl then self:send(cl) end
      self.cage_on = r.cage_match and not self.trio and not cage.OFF -- the cage match is for two
      if self.cage_on and not ql then self:_cage_send() end
    end
  end

  if loader.installed(self.env) then
    if self.frame % 60 == 0 and not self.cp_expect and (not self.seen or self.synced) and self:_free_for_pair() then self:_givers_gone() end
    self:_gifts_out()
    self:_run_stub(pos)
    self:_npc_tick(pos)
  elseif self.want_stub and (self.was_installed or self.frame % 60 == 0) then
    -- After a map change or a battle the game returns callback1 to its own: if it was installed once (valid ROM) it is
    -- retried every frame, so as not to leave the gate open for ~1 s (the entrance trainer would see you). If it never
    -- could be installed, only every second (do not repeat the full verification every frame).
    -- a delivery already written to the mailbox was executed: the code runs the command in callback1 of the next frame, before
    -- the game changes map and removes callback1
    local p = self.pending
    if p and not p.extra and (p.cmd == mailbox.CMD.GIFT or p.cmd == mailbox.CMD.REMOVE_OBJ) then
      local g = table.remove(self.gift_q, 1)
      self:_applied(g)
      if g and g.msg then
        local res = self.box:idle() and self.box:u8("CMD_RESULT") or nil
        self:_item_in(g.msg, res or 0) -- it ran: a mark with no item is made up for, an item with no mark is given twice
        if res then self:_once_got(g.msg, res) end
      end
    end
    if p and p.cmd == mailbox.CMD.TRADE_OPEN then self.trade:opened(self.box:u8("TR_ACTIVE") == 1) end
    if p and p.extra then
      -- same for a convenience command: its bookkeeping (the renewed repel's steps, the cheat mark) must not be lost with it
      if self.box:idle() then
        local text = self.extras:done(p, self.box:u8("CMD_RESULT"), self.frame)
        if text then self:notify(text) end
      else
        self.extras:dropped()
      end
    end
    self.obj_id, self.pending, self.last_gate, self.last_hb = nil, nil, nil, nil
    self:_try_install()
  end
end

require("lib.coop.net")
require("lib.coop.outbox")
require("lib.coop.messages")
require("lib.coop.pair_battle")
require("lib.coop.cage")
require("lib.coop.own")
require("lib.coop.continue")
require("lib.coop.rules")
require("lib.coop.starters")
require("lib.coop.save")
require("lib.coop.checkpoint")
require("lib.coop.pairproof")
require("lib.coop.pairback")
require("lib.coop.extras")
require("lib.coop.langs")
require("lib.coop.frame")
require("lib.coop.doors")
require("lib.coop.ghost")
require("lib.coop.lockstep")
require("lib.coop.pick")
require("lib.coop.leash")
require("lib.coop.ui")
require("lib.coop.ticks")
-- the trio paths (lib/coop_trio.lua)
require("lib.coop_trio")(Coop, { int = int, say = say, CP_TYPES = CP_TYPES, CP_THROUGH = CP_THROUGH,
  IDENT = IDENT, RB_ANSWER = M.RB_ANSWER })
-- the trainer pick of a trio (lib/coop_pick.lua)
require("lib.coop_pick")(Coop, { int = int, say = say })
-- a player with no Pokémon that can fight (lib/coop_ko.lua)
require("lib.coop_ko")(Coop, { say = say })
-- Watching the partner's battle (lib/watch.lua)
require("lib.coop_watch")(Coop, {})
-- the reserve replaces a beaten fighter (lib/coop_reserve.lua)
require("lib.coop_reserve")(Coop, { int = int })

return M
