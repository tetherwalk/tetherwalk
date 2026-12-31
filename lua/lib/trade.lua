-- SPDX-License-Identifier: GPL-3.0-or-later

-- Trades and gifts between the two players (docs/protocol.md).
--
-- The stub runs a dumb UI script (patches/coop.c, tr_step): Lua writes one step at a time into the mailbox (TR_UI) and reads
-- the answer when TR_SEQ moves. Each trade is a coroutine session that yields those steps, network waits and "open the script".
--
-- Handover in two phases. The one who talked to the avatar (I) asks ("tq"); the partner (P) accepts ("ta"); I confirms ("tp");
-- P checks and votes ready ("tr"); I commits: notes it, sends "tc" and only then gives its side. P applies its side when "tc"
-- arrives and acknowledges ("tk"). Nothing moves before the commit; a disconnect or timeout before it cancels on both sides.
-- If P loses "tc" (a doubt), it asks again ("tz") whenever the partner is there; I answers "tc" (committed) or "tn" (not).
--
-- A joint save is a session too. The coordinator asks ("sv", with the save number n); the
-- partner freezes in our script and says ready ("sr"); the coordinator says go ("sg") and both save natively; "sx" cancels. After
-- a trade or gift P coordinates it in the same session, so nothing traded is left out of one save. The pause while the partner
-- is away (W) and the return to the last joint save (L) are sessions of their own, started by coop.lua.
local mailbox = require("lib.mailbox")
local pair = require("lib.pair")
local mon_lib = require("lib.mon")
local flagsync = require("lib.flagsync") -- sizes of the story blocks (Emerald 300 flag bytes, FireRed 288)
local duel = require("lib.duel")
local bubble = require("lib.bubble") -- what a busy partner answers to a press of A (partner bubbles)
local json = require("lib.json")
local qlog = require("lib.qlog") -- is this game replaying the Quest Log (shared with coop.lua)
local T = require("lib.strings").get -- every message we print: data/text/<lang>.lua, English when a key is missing
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local TR = mailbox.TR
local N = require("lib.names")
local STORAGE = N("gPokemonStoragePtr") -- the PC: currentBox (4 bytes with its padding), then the boxes
local DAYCARE_BYTES = 0x8C -- one place of the day care: struct DaycareMon (the Pokémon, its mail, its steps)
local PRINTER, TEXT = N("sTextPrinters"), N("gStringVar4") -- the field message box's printer and the message it prints
local PRINTER_ACTIVE = 0x1B    -- struct TextPrinter.active; its +0 is currentChar
local STRING_VAR_BYTES = 1000  -- sizeof(gStringVar4)

local M = {}
M.REPLY_TIMEOUT = 600    -- frames waiting for a protocol reply (not for a human choice: those cancel with B)
M.OPEN_TIMEOUT = 600     -- frames waiting for the partner's game to be free to open our script
M.RECONCILE_EVERY = 300  -- frames between two "tz" for a trade in doubt
M.BUILD_NOTE_EVERY = 1800 -- frames between two notices that an exchange was refused for the versions
M.UNDONE_FIRST = 60      -- frames from a game's load to its first question about an exchange the load undid
M.MADE_KEPT = 16         -- exchanges kept after the save that has them, for a partner whose game lost one
M.MAIL = mon_lib.LEVEL + 2   -- struct Pokemon.mail (+85, the byte after the level; +61 on a rebuilt game), position in the string: MAIL_NONE = 0xFF
-- struct Item (gItems) by the data's layout (K.ITEM_*), pret's by default: 44 bytes, the name (14 bytes) first, 377 items
M.ITEM_NAME = K.ITEM_BYTES or 44  -- sizeof(struct Item)
M.ITEM_NAME_AT, M.ITEM_NAME_LEN = K.ITEM_NAME_AT or 0, K.ITEM_NAME_LEN or 14
M.MAX_ITEM = (K.ITEMS_COUNT or 377) - 1 -- the last item (pret: ITEM_OLD_SEA_MAP)
M.CONTEXT_SHUTDOWN = 2   -- sGlobalScriptContextStatus with no script (pret script.c)
M.QL_PLAYBACK = qlog.PLAYBACK
M.TYPES = { tq = true, ta = true, tn = true, tp = true, tr = true, tc = true, tk = true, tz = true,
  sv = true, sr = true, sg = true, sx = true }
local SAVE_MSG = { sv = true, sr = true, sg = true, sx = true }
local LINK = { W = true, L = true, N = true } -- sessions about the link, not with the partner: no "tn", no silence check (N: a text
-- of the mod in the game's box, lib/gamebox.lua)
local KIND = { trade = true, mon = true, item = true, duel = true, reunite = true, cage = true, continue = true }
-- what the shared rule `trades` lets the menu offer and a request ask for
M.ALLOWED = { both = { trade = true, mon = true, item = true }, items = { item = true }, pokemon = { trade = true, mon = true }, off = {} }
local function formats() return { T("menu.single"), T("menu.double"), T("menu.cancel") } end
-- the reunite's choice: 1 = Player 1's (the host's) story, 2 = Player 2's. A trio
-- reunites pair by pair: 1 = the lower seat's story, 2 = the higher's, and v.n holds the two players' numbers (seat + 1)
local function stories(v)
  local n = v and v.n
  if not n then return { T("menu.story1"), T("menu.story2"), T("menu.cancel") } end
  return { string.format(T("menu.story_n"), n[1]), string.format(T("menu.story_n"), n[2]), T("menu.cancel") }
end
local function num(v, k) return v.n and v.n[k] or k end -- the player number of pair position k

-- ---- text in the game's charset --------------------------------------------------------------------------------

local CHARS = {} -- ASCII byte -> game byte; ACCENTS: UTF-8 character -> game byte (data/charset.lua, verified on the ROMs)
for i = 0, 9 do CHARS[48 + i] = 0xA1 + i end
for i = 0, 25 do CHARS[65 + i], CHARS[97 + i] = 0xBB + i, 0xD5 + i end
for c, v in pairs({ [" "] = 0x00, ["!"] = 0xAB, ["?"] = 0xAC, ["."] = 0xAD, ["-"] = 0xAE, ["'"] = 0xB4, [","] = 0xB8,
  ["/"] = 0xBA, [":"] = 0xF0, ["%"] = 0x5B, ["+"] = 0x2E, ["\n"] = 0xFE }) do CHARS[c:byte()] = v end
local ACCENTS = require("data.charset")

--- "..." is the game's one-character ellipsis; a character the tables do not hold becomes a space
---@param s string ASCII/UTF-8 text
---@return string game-charset bytes
function M.text(s)
  return (s:gsub("%.%.%.", "\u{2026}"):gsub(utf8.charpattern, function(c)
    return string.char(#c == 1 and CHARS[c:byte()] or ACCENTS[c] or 0)
  end))
end

-- The other way (a name read from the ROM): up to the 0xFF end; accents as such, the ellipsis as "..."; a placeholder (0xFC/0xFD
-- and its byte) and anything else the tables do not hold are left out
local BACK = {}
for c, v in pairs(ACCENTS) do BACK[v] = c end
BACK[0xB0] = "..."
for c, v in pairs(CHARS) do if c >= 32 and c < 127 then BACK[v] = string.char(c) end end
-- "Pokéblock" is one drawing in five pieces, the same bytes for a different word in each language's font (read off the glyphs of
-- the five Emerald dumps and of the Spanish and Italian FireRed); left out, the case was called " Case". By the game code's fourth letter
local BLOCK = { E = "POKéBLOCK", S = "POKéCUBO", D = "POKéRIEGEL", F = "POKéBLOC", I = "POKéMELLE" }
local BLOCK_BYTES, BLOCK_BYTES_IT = "\x55\x56\x57\x58\x59", "\x5E\x5F\x60\x61\x63"

--- Converts a string in the game charset (terminated by 0xFF) to ASCII.
---@param s string
---@param code string? the game code whose font it is read with ("BPES"); the running game's without it
---@return string
function M.untext(s, code)
  if s:find(BLOCK_BYTES, 1, true) or s:find(BLOCK_BYTES_IT, 1, true) then
    code = code or (require("lib.romselect").current or {}).gameCode or ""
    local word = M.text(BLOCK[code:sub(4, 4)] or BLOCK.E)
    s = s:gsub(BLOCK_BYTES, word):gsub("%" .. BLOCK_BYTES_IT, word) -- its first byte is "^", an anchor in a pattern
  end
  local out, i = {}, 1
  while i <= #s do
    local b = s:byte(i)
    if b == 0xFF then break end
    if b == 0xFC or b == 0xFD then i = i + 1 else out[#out + 1] = BACK[b] end
    i = i + 1
  end
  return table.concat(out)
end

--- fmt with %s for strings already in the game's charset (names, nicknames)
---@param fmt string
---@param ... string game-charset strings, one per %s
---@return string
function M.fmt(fmt, ...)
  local args, out, n = { ... }, {}, 0
  for piece in (fmt .. "%s"):gmatch("(.-)%%s") do
    n = n + 1
    out[#out + 1] = M.text(piece)
    out[#out + 1] = args[n]
  end
  return table.concat(out)
end

local function cut(s) return s:match("^[^\255]*") end
--- The nickname bytes of a Pokemon struct, up to the 0xFF terminator.
---@param mon string
---@return string
function M.nick(mon) return cut(mon:sub(9, 18)) end

-- ---- Pokémon rules -------------------------------------------------------------------------------------------------

--- Why this party slot (1-6) cannot be given away, or nil: mail (it would need the mail exchange), or the last one able to
--- battle (the native link trade's rule: the others must keep one).
---@param party string party bytes
---@param count integer
---@param i integer slot 1-6
---@return string? reason
function M.cant_give(party, count, i)
  local mon = party:sub((i - 1) * pair.MON_BYTES + 1, i * pair.MON_BYTES)
  -- Emerald's struct keeps "has a species" as a flag bit (+19, bit 1); a rebuilt game's flat struct has none: the species decides
  if i > count or (mon_lib.FLAT and not mon_lib.has(mon)) or (not mon_lib.FLAT and mon:byte(20) & 2 == 0) then return "empty" end
  local item = mon_lib.item(mon)
  if item >= K.ITEM_ORANGE_MAIL and item <= K.ITEM_RETRO_MAIL then return "mail" end
  for _, j in ipairs(pair.eligible(party, count)) do if j ~= i then return nil end end
  return "last"
end

local function mon_hex(h) return type(h) == "string" and #h == pair.MON_BYTES * 2 and not h:find("[^%x]") end
local function name_hex(h) return type(h) == "string" and #h <= 16 and #h % 2 == 0 and not h:find("[^%x]") end
local function int(v) return math.type(v) == "integer" and v or nil end

-- ---- the trade object ------------------------------------------------------------------------------------------------

local Trade = {}
Trade.__index = Trade

-- peer = { ok = together with a partner, online = partner in the room and answering, free = this player is free,
--   n = this game's joint save number, next_n = the number for a new joint save, set_n(n) = write it into the game,
--   saved(n) = joint save n is done (tell the server) }
local yield = coroutine.yield

-- mGBA only lets its objects (memory, socket) be used from the main context, not from a coroutine: there a call is
-- handed to the main context (Trade:_resume runs it and resumes with its results).
local function main(f, ...)
  if coroutine.isyieldable() then return yield({ call = f, args = table.pack(...) }) end
  return f(...)
end

--- Creates the trade/gift session manager.
---@param env table environment (mem, log, ...)
---@param send fun(msg: table) sends a protocol message to the partner
---@param peer table callbacks of the client (n, next_n, set_n, saved, talk, duel, ...)
---@return table
function M.new(env, send, peer)
  peer.n = peer.n or function() return 0 end
  peer.next_n = peer.next_n or function() return peer.n() + 1 end
  peer.set_n = peer.set_n or function() end
  peer.saved = peer.saved or function() end
  peer.talk = peer.talk or function() end
  peer.duel = peer.duel or function() return nil end
  peer.trades = peer.trades or function() return "both" end
  peer.duel_go = peer.duel_go or function() end
  peer.duel_allow = peer.duel_allow or function() end
  peer.reunite = peer.reunite or function() return nil end
  peer.continue = peer.continue or { ok = function() return false end, undo = function() end }
  peer.other_build = peer.other_build or function() return false end
  peer.refused_build = peer.refused_build or function() end
  local mem = setmetatable({}, { __index = function(_, k) local f = env.mem[k]; return function(...) return main(f, ...) end end })
  return setmetatable({ env = env, mem = mem, box = mailbox.new(env.mem), send = function(msg) return main(send, msg) end,
    peer = peer, frame = 0, s = nil, committed = {}, doubts = {}, made = {}, undone = {}, want_open = false, scene = nil, last = nil }, Trade)
end

--- True while a session of any kind is running.
---@return boolean
function Trade:busy() return self.s ~= nil end

--- A session with the partner (not the pause or the return to the last save)
---@return boolean
function Trade:trading() return self.s ~= nil and not LINK[self.s.role] end

local function ui(kind, o) o = o or {}; o.ui = kind; return yield(o) end
local function wait(types, o) o = o or {}; o.wait = types; return yield(o) end

function Trade:_party()
  return self.mem.readRange(A.gPlayerParty, K.PARTY_SIZE * pair.MON_BYTES), self.mem.read8(A.gPlayerPartyCount)
end

function Trade:_my_name() return cut(self.mem.readRange(self.mem.read32(A.gSaveBlock2Ptr), 7)) end

function Trade:_item_name(item) return cut(self.mem.readRange(A.gItems + item * M.ITEM_NAME + M.ITEM_NAME_AT, M.ITEM_NAME_LEN)) end

function Trade:_write(addr, s) for i = 1, #s do self.mem.write8(addr + i - 1, s:byte(i)) end end

-- Our menu, the native party screen with our rules: the slot (0-5) and its 100 bytes, or nil
function Trade:_pick()
  while true do
    local a = ui(TR.PARTY_MENU)
    if not a or a >= K.PARTY_SIZE then return nil end
    local party, count = self:_party()
    local why = M.cant_give(party, count, a + 1)
    if not why then return a, party:sub(a * pair.MON_BYTES + 1, (a + 1) * pair.MON_BYTES) end
    if why == "empty" then return nil end
    ui(TR.SAY, { text = M.fmt(T(why == "mail" and "pick.mail" or "pick.last")) })
  end
end

-- The partner's Pokémon into WILD_A (where the stub takes it from), without their mail
function Trade:_load(mon)
  self:_write(mailbox.ADDR + mailbox.OFF.WILD_A, mon:sub(1, M.MAIL - 1) .. "\255" .. mon:sub(M.MAIL + 1))
end

-- The native in-game trade scene: this party slot for their Pokémon (evolution by trade included)
function Trade:_scene(slot, theirs, name)
  self:_load(theirs)
  self.mem.write8(A.gPlayerParty + slot * pair.MON_BYTES + M.MAIL - 1, 0xFF)
  self.scene = { name = name, nick = M.nick(theirs) }
  ui(TR.SCENE, { arg = slot })
  self.scene = nil
end

--- The scene buffers the in-game trader's names (BufferTradeSceneStrings) just before switching to CB2_InGameTrade: ours
--- instead. Call every frame, also outside the overworld.
function Trade:scene_strings()
  local sc = self.scene
  if sc and self.mem.read32(A.gMain + 4) == A.CB2_InGameTrade | 1 then
    self:_write(A.gStringVar1, sc.name .. "\255")
    self:_write(A.gStringVar3, sc.nick .. "\255")
    self.scene = false
  end
end

-- the refusal texts: fail.<why>, or cancelled.<kind> (data/text/en.lua)
local FAIL = { busy = true, off = true, full = true, doubt = true, noroom = true, duel_busy = true, duel_differ = true,
  cage_busy = true, reunite_busy = true, reunite_differ = true, reunite_doubt = true, version = true,
  continue_busy = true, continue_trio = true, continue_copy = true, continue_same = true, continue_apart = true, continue_early = true,
  continue_place = true, continue_full = true, continue_unsaved = true, continue_doubt = true }
local CANCELLED = { duel = true, reunite = true, cage = true, continue = true }

function Trade:_fail(why)
  local s = self.s
  s.result = why or "cancel"
  local own = CANCELLED[s.kind] and FAIL[s.kind .. "_" .. tostring(why)] and "fail." .. s.kind .. "_" .. why
  ui(TR.SAY, { text = M.fmt(T(own or FAIL[why] and "fail." .. why or "cancelled." .. (CANCELLED[s.kind] and s.kind or "trade"))) })
  ui(TR.END)
end

-- Talked to the partner's avatar: our menu, then the request
function Trade:_initiator(s)
  if not self.peer.ok() then return self:_fail("busy") end
  -- partner bubbles: a partner who is busy with something of their own answers at once, saying what (lib/bubble.lua)
  local kind, who
  if self.peer.busy then kind, who = main(self.peer.busy) end
  local key = bubble.reply_key(kind)
  if key then
    s.result = "busy"
    ui(TR.SAY, { text = M.fmt(T(key), M.text(who or "")) })
    -- a solo battle may be watched (lib/watch.lua): the partner's summary arrived and they allow it; or they refuse
    local w = kind == "battle" and self.peer.watch and main(self.peer.watch) or nil
    if w == "no" then
      ui(TR.SAY, { text = M.fmt(T("bubble.watch_no"), M.text(who or "")) })
    elseif w == "yes" then
      local a = ui(TR.MENU, { text = M.labels({ T("menu.watch"), T("menu.cancel") }), arg = 2 })
      if a == 0 then
        s.result = "watch"
        main(self.peer.watch_open)
      end
    end
    return ui(TR.END)
  end
  local dl = main(self.peer.duel) -- the Final Duel can be offered from here (nil if not)
  local rv = main(self.peer.reunite) -- and the reunite, in "individual" with stories that differ
  -- through main(): the rules merge may call require (rules.here_id for the portal's hack keys), which mGBA refuses here
  local allowed, menu, kinds = M.ALLOWED[main(self.peer.trades)] or M.ALLOWED.both, {}, {}
  for i, k in ipairs({ "trade", "mon", "item" }) do
    if allowed[k] then menu[#menu + 1], kinds[#kinds + 1] = T(({ "menu.trade", "menu.give_mon", "menu.give_item" })[i]), k end
  end
  local cv = main(self.peer.continue.ok) -- and "Continue from my game"
  if #kinds == 0 and not dl and not rv and not cv then
    s.result = "off"
    ui(TR.SAY, { text = M.fmt(T("trade.off")) })
    return ui(TR.END)
  end
  if dl then menu[#menu + 1], kinds[#kinds + 1] = T("menu.duel"), "duel" end
  if rv then menu[#menu + 1], kinds[#kinds + 1] = T("menu.reunite"), "reunite" end
  if cv then menu[#menu + 1], kinds[#kinds + 1] = T("menu.continue"), "continue" end
  menu[#menu + 1] = T("menu.cancel")
  local a = ui(TR.MENU, { text = M.labels(menu), arg = #menu })
  local kind = a and kinds[a + 1]
  if not kind then s.result = "closed"; return ui(TR.END) end
  if kind == "duel" then return self:_duel_initiator(s, dl) end
  if kind == "reunite" then return self:_reunite_initiator(s, rv) end
  if kind == "continue" then return self:_continue_initiator(s) end
  -- two versions of the app keep no checkpoint in common: an app that closes between the two saves of an exchange would leave one
  -- Pokémon in both games, or in none, with nothing that could take the two back together
  if main(self.peer.other_build) then return self:_fail("version") end
  local slot, mon, item
  if kind == "item" then
    item = ui(TR.BAG)
    if not item or item == 0 then s.result = "closed"; return ui(TR.END) end
  else
    slot, mon = self:_pick()
    if not slot then s.result = "closed"; return ui(TR.END) end
  end
  if self:_settling() then return self:_fail("busy") end
  s.kind, s.t0 = kind, self.frame
  self.send({ t = "tq", s = s.sid, k = kind, m = mon and pair.hex(mon), i = item, n = pair.hex(self:_my_name()) })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting")) })
  local r, why = wait({ ta = true, tn = true }, { cancel = true })
  if r and r.t == "ta" and not (name_hex(r.n) and (kind ~= "trade" or mon_hex(r.m))) then
    self.send({ t = "tn", s = s.sid, why = "invalid" })
    r, why = nil, "invalid"
  end
  if r and r.t == "ta" and main(self.peer.other_build) then r, why = nil, "version" end -- its version was not known yet when this asked
  if not r or r.t == "tn" then
    -- whatever ended it here (B, a loss only this side noticed), the partner must not stay waiting
    if not r and why ~= "invalid" then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  local name, theirs = cut(pair.unhex(r.n)), r.m and pair.unhex(r.m)
  if kind == "trade" and ui(TR.ASK, { text = M.fmt(T("trade.ask"), M.nick(mon), M.nick(theirs)) }) ~= 1 then
    self.send({ t = "tn", s = s.sid, why = "no" })
    return self:_fail("no")
  end
  -- A game with no joint save yet cannot be sent back to one: a reset after the commit would leave a Pokémon doubled or
  -- lost. As in the Cable Club, both save before the trade is final (an older partner's "ta" has no js: nothing to ask).
  local presave = r.js == true and self.peer.unsaved ~= nil and main(self.peer.unsaved)
  if presave and not self:_lead_save(s) then
    self.send({ t = "tn", s = s.sid })
    return self:_fail("unsaved")
  end
  s.tp = self.frame
  self.send({ t = "tp", s = s.sid })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting_name"), name) })
  -- after that save the partner still has its own "saved" box to read
  r, why = wait({ tr = true, tn = true }, { timeout = (presave and 3 or 1) * M.REPLY_TIMEOUT })
  if not r or r.t == "tn" then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  -- commit: from here this side gives, whatever happens to the network
  self.committed[s.sid] = main(self.peer.next_n) - 1 -- tagged with the last joint save number given out before it
  self.send({ t = "tc", s = s.sid })
  s.tc = self.frame
  self:_note_made(s.sid, { kind = kind, mon = theirs, item = item, name = name, slot = slot, mine = mon, gives = kind ~= "trade" })
  if kind == "trade" then
    self:_scene(slot, theirs, name)
  elseif kind == "mon" then
    ui(TR.TAKE, { arg = TR.IN_PARTY, pos = slot })
    ui(TR.SAY, { text = M.fmt(T("trade.went"), M.nick(mon), name) })
  else
    ui(TR.REMOVE_ITEM, { item = item })
    ui(TR.SAY, { text = M.fmt(T("trade.received_item"), name, self:_item_name(item)) })
  end
  s.result = "done"
  -- Once its side is in, P saves both games ("sx" if its side has to wait)
  local r2 = wait({ sv = true, sx = true }, { timeout = 2 * M.REPLY_TIMEOUT })
  if r2 and r2.t == "sv" then self:_follow_save(s, int(r2.n) or 0) end
  ui(TR.END)
end

-- ---- the Final Duel's invitation ----
-- I offers ("tq" k = "duel", d = its duels played); P accepts or not and, unless the format is forced (the first duel is a
-- double), picks single or double without seeing I's pick ("ta" d, f); I picks too and, if both picked the same, says go
-- ("tp" f) and asks coop.lua to start the battle (peer.duel_go); P lets that one battle in (peer.duel_allow). Different
-- picks are a "no" ("tn" differ). Nothing is committed: the battle changes nothing.

--- Joins menu labels as game-charset strings, each ended with 0xFF.
---@param list string[]
---@return string
function M.labels(list)
  local out = {}
  for i, l in ipairs(list) do out[i] = M.text(l) .. "\255" end
  return table.concat(out)
end

local PAGE = "\251" -- the game's "wait for A, then a clean box"

-- The count both players read before a duel, the inviter first ("JAVI 3 - 2 ANA" and, under it, whose the crown is), the
-- same bytes on both screens. nil when the other side's app sends no count. holder: from this player's side (lib/duel.lua)
local function score(first, first_wins, second, second_wins, holder_name)
  local out = first .. M.text(string.format(" %d - %d ", first_wins, second_wins)) .. second
  if holder_name then out = out .. M.text("\n") .. M.fmt(T("duel.crown"), holder_name) end
  return out
end

-- The player's pick over their own record (or, once the two counts were read, over the question alone): 1 single, 2 double, nil = cancelled
local function pick_format(dl, over)
  ui(TR.SHOW, { text = M.text(over and T("duel.which") or string.format(T("duel.record"), dl.wins, dl.played)) })
  local a = ui(TR.MENU, { text = M.labels(formats()), arg = 3 })
  return (a == 0 or a == 1) and a + 1 or nil
end

function Trade:_duel_initiator(s, dl)
  s.kind, s.t0 = "duel", self.frame
  self.send({ t = "tq", s = s.sid, k = "duel", d = dl.played, w = dl.wins, c = dl.crown, n = pair.hex(self:_my_name()) })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting")) })
  local r, why = wait({ ta = true, tn = true }, { cancel = true })
  if r and r.t == "ta" and not (name_hex(r.n) and int(r.d) and int(r.f)) then
    self.send({ t = "tn", s = s.sid, why = "invalid" })
    r, why = nil, "invalid"
  end
  if not r or r.t == "tn" then
    if not r and why ~= "invalid" then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  local f = duel.forced(dl.first_double, dl.played, int(r.d))
  local holder, over = dl.crown, nil
  local their_wins, their_crown = duel.counts(int(r.d), r.w, r.c)
  if their_wins then
    local me, them = cut(self:_my_name()), cut(pair.unhex(r.n))
    holder = duel.holder(dl.played, dl.crown, int(r.d), their_crown)
    over = score(me, dl.wins, them, their_wins, holder == duel.ME and me or holder == duel.THEM and them or nil)
    ui(TR.SAY, { text = over })
  end
  if not f then
    local mine = pick_format(dl, over)
    if not mine then
      self.send({ t = "tn", s = s.sid, why = "no" })
      return self:_fail("no")
    end
    f = duel.agree(mine, int(r.f))
    if not f then
      self.send({ t = "tn", s = s.sid, why = "differ" })
      return self:_fail("differ")
    end
  end
  self.send({ t = "tp", s = s.sid, f = f })
  s.result, s.format = "done", f
  main(self.peer.duel_go, f, holder)
  ui(TR.END)
end

-- P's side: the native yes/no and, for a rematch, its own pick
function Trade:_duel_partner(s, q)
  s.kind, s.t0 = "duel", self.frame
  if not yield({ open = true }) then
    s.result = "busy"
    return self.send({ t = "tn", s = s.sid, why = "busy" })
  end
  local dl = main(self.peer.duel)
  if not dl then
    s.result = "busy"
    self.send({ t = "tn", s = s.sid, why = "busy" })
    return ui(TR.END)
  end
  local forced = duel.forced(dl.first_double, dl.played, q.played)
  local ask = forced and M.fmt(T("duel.invite_double"), q.name)
    or M.fmt(T("duel.invite"), q.name)
  local holder, over = dl.crown, nil
  if q.wins then
    local me = cut(self:_my_name())
    holder = duel.holder(dl.played, dl.crown, q.played, q.crown)
    over = score(q.name, q.wins, me, dl.wins, holder == duel.ME and me or holder == duel.THEM and q.name or nil)
    ask = over .. PAGE .. ask
  end
  local f = 0
  local yes = ui(TR.ASK, { text = ask }) == 1
  if yes and not forced then
    f = pick_format(dl, over)
    yes = f ~= nil
  end
  if not yes then
    self.send({ t = "tn", s = s.sid, why = "no" })
    s.result = "no"
    return ui(TR.END)
  end
  self.send({ t = "ta", s = s.sid, d = dl.played, w = dl.wins, c = dl.crown, f = f, n = pair.hex(self:_my_name()) })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting_name"), q.name) })
  local r, why = wait({ tp = true, tn = true }, { cancel = true })
  if not r or r.t == "tn" then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  local go = int(r.f)
  if go ~= (forced or f) then -- not what was agreed: never a battle nobody chose
    self.send({ t = "tn", s = s.sid, why = "invalid" })
    return self:_fail("invalid")
  end
  s.result, s.format = "done", go
  main(self.peer.duel_allow, go, holder)
  ui(TR.END)
end

-- ---- the cage match ----
-- Rule cage_match (lib/coop/cage.lua): the host's game offers it by itself while both owe one. Its player is asked first, then the
-- partner ("tq" k = "cage"); a yes of both ("ta", "tp") starts the battle. Only a partner that said it owes one is ever asked.

--- Offers the cage match to this player and, on a yes, to the partner.
---@return boolean started
function Trade:cage()
  if self.s or self:replaying() or not self.peer.ok() then return false end
  self:_start("I", nil, Trade._cage_initiator)
  return true
end

-- The question over the rule itself: what is lost, then who against whom. True on a yes
local function ask_cage(key, name, v)
  return ui(TR.ASK, { text = M.text(T("cage.rule")) .. PAGE .. M.fmt(T(key), name, v.nick) }) == 1
end

function Trade:_cage_initiator(s)
  s.kind, s.t0 = "cage", self.frame
  if not yield({ open = true }) then s.result = "busy" return end
  local v = main(self.peer.cage)
  if not v then s.result = "busy" return ui(TR.END) end
  if not ask_cage("cage.offer", v.partner, v) then
    s.result = "no"
    main(self.peer.cage_no)
    return ui(TR.END)
  end
  self.send({ t = "tq", s = s.sid, k = "cage", n = pair.hex(self:_my_name()) })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting")) })
  local r, why = wait({ ta = true, tn = true }, { cancel = true })
  if not r or r.t == "tn" then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    if r and r.why == "no" or why == "cancel" then main(self.peer.cage_no) end
    return self:_fail(r and r.why or why)
  end
  self.send({ t = "tp", s = s.sid })
  s.result = "done"
  main(self.peer.cage_go, v.pid)
  ui(TR.END)
end

-- P's side: the native yes/no
function Trade:_cage_partner(s, q)
  s.kind, s.t0 = "cage", self.frame
  local v = yield({ open = true })
  local opened = v
  v = v and main(self.peer.cage)
  if not v then
    s.result = "busy"
    self.send({ t = "tn", s = s.sid, why = "busy" })
    if opened then ui(TR.END) end
    return
  end
  if not ask_cage("cage.invite", q.name, v) then
    self.send({ t = "tn", s = s.sid, why = "no" })
    s.result = "no"
    return ui(TR.END)
  end
  self.send({ t = "ta", s = s.sid })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting_name"), q.name) })
  local r, why = wait({ tp = true, tn = true }, { cancel = true })
  if not r or r.t == "tn" then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  s.result = "done"
  main(self.peer.cage_allow, v.pid)
  ui(TR.END)
end

-- ---- the reunite ----
-- In story mode "individual" with stories that differ. I picks a story and asks ("tq" k = "reunite", c); P sees I's pick and picks
-- too ("ta" c). Different picks: nothing happens on either side. The same pick: the game whose story was chosen (the source)
-- sends its story ("ta" or "tp" with f, v: flags and vars in hex, as in "state"), the other game adopts it and says done ("tr").
-- Nothing is committed on the source's side: only the adopter's game changes.

local function story_hex(f, v)
  return type(f) == "string" and #f == flagsync.FLAG_BYTES * 2 and not f:find("%X") and type(v) == "string" and #v == flagsync.VAR_BYTES * 2 and not v:find("%X")
end

-- Both progresses over the menu, and the pick: 1 or 2 (whose story), nil = cancelled
local function pick_story(v)
  local head = v.n and string.format(T("reunite.pick_n"), v.n[1], v.p[1], v.n[2], v.p[2])
    or string.format(T("reunite.pick"), v.p[1], v.p[2])
  ui(TR.SHOW, { text = M.text(head) })
  local a = ui(TR.MENU, { text = M.labels(stories(v)), arg = 3 })
  return (a == 0 or a == 1) and a + 1 or nil
end

-- Adopt the partner's story (f, v from their message): true when applied
function Trade:_adopt(s, f, v, other)
  if not (story_hex(f, v) and main(self.peer.reunite_apply, f, v)) then return false end
  self.send({ t = "tr", s = s.sid })
  s.result = "adopted"
  ui(TR.SAY, { text = M.text(string.format(T("reunite.adopted"), other)) })
  ui(TR.END)
  return true
end

-- Our story goes to the partner: wait until they say it is in
function Trade:_give_story(s, other)
  ui(TR.SHOW, { text = M.text(string.format(T("reunite.waiting"), other)) })
  local r, why = wait({ tr = true, tn = true }, { timeout = M.REPLY_TIMEOUT })
  if not r or r.t == "tn" then return self:_fail(r and r.why or (why == "timeout" and "doubt" or why)) end
  s.result = "given"
  ui(TR.SAY, { text = M.text(string.format(T("reunite.given"), other)) })
  ui(TR.END)
end

function Trade:_reunite_initiator(s, v)
  s.kind, s.t0 = "reunite", self.frame
  local other = num(v, 3 - v.me)
  local c = pick_story(v)
  if not c then s.result = "closed"; return ui(TR.END) end
  self.send({ t = "tq", s = s.sid, k = "reunite", c = c, n = pair.hex(self:_my_name()) })
  ui(TR.SHOW, { text = M.text(string.format(T("reunite.chose"), stories(v)[c], other)) })
  local r, why = wait({ ta = true, tn = true }, { cancel = true })
  if r and r.t == "ta" and not (int(r.c) == 1 or int(r.c) == 2) then
    self.send({ t = "tn", s = s.sid, why = "invalid" })
    r, why = nil, "invalid"
  end
  if not r or r.t == "tn" then
    if not r and why ~= "invalid" then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  if int(r.c) ~= c then return self:_fail("differ") end -- P saw both picks and stopped too
  if c ~= v.me then -- the partner's story: it came with their answer
    if self:_adopt(s, r.f, r.v, other) then return end
    self.send({ t = "tn", s = s.sid, why = "invalid" })
    return self:_fail("invalid")
  end
  local f, vv = main(self.peer.reunite_state)
  self.send({ t = "tp", s = s.sid, f = f, v = vv })
  self:_give_story(s, other)
end

function Trade:_reunite_partner(s, q)
  s.kind, s.t0 = "reunite", self.frame
  if not yield({ open = true }) then
    s.result = "busy"
    return self.send({ t = "tn", s = s.sid, why = "busy" })
  end
  local v = main(self.peer.reunite, true)
  if not v then
    s.result = "busy"
    self.send({ t = "tn", s = s.sid, why = "busy" })
    return ui(TR.END)
  end
  local other = num(v, 3 - v.me)
  ui(TR.SAY, { text = M.text(string.format(T("reunite.partner_chose"), other, stories(v)[q.c])) })
  local c = pick_story(v)
  if not c then
    self.send({ t = "tn", s = s.sid, why = "no" })
    return self:_fail("no")
  end
  if c ~= q.c then
    self.send({ t = "ta", s = s.sid, c = c })
    return self:_fail("differ")
  end
  if c == v.me then -- our story: it goes with the answer
    local f, vv = main(self.peer.reunite_state)
    self.send({ t = "ta", s = s.sid, c = c, f = f, v = vv })
    return self:_give_story(s, other)
  end
  self.send({ t = "ta", s = s.sid, c = c })
  ui(TR.SHOW, { text = M.text(string.format(T("reunite.waiting"), other)) })
  local r, why = wait({ tp = true, tn = true }, { timeout = M.REPLY_TIMEOUT })
  if not r or r.t == "tn" then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  if self:_adopt(s, r.f, r.v, other) then return end
  self.send({ t = "tn", s = s.sid, why = "invalid" })
  self:_fail("invalid")
end

-- ---- "Continue from my game" ----
-- I offers the story of its own game ("tq" k = "continue"); P is asked, with a "before" copy of its game already kept (Trade:_on_request).
-- P's yes ("ta") brings I's story ("tp" f, v), and only P's game changes: the items that story assumes, then the story in one frame,
-- then a joint save that P leads, so P never has to guess how its own save ended. Until that save has it,
-- `self.cont` = { undo } holds the change: any other end of the session takes it back (Trade:_continue_end, and Trade:tick for a crash).

function Trade:_continue_initiator(s)
  local c = self.peer.continue
  s.kind, s.t0 = "continue", self.frame
  if self:_three() then return self:_fail("trio") end
  if main(self.peer.other_build) then return self:_fail("version") end
  if self:_settling() then return self:_fail("busy") end
  if not main(c.here) then return self:_fail("place") end
  ui(TR.SAY, { text = M.fmt(T("continue.offer_what")) })
  if ui(TR.ASK, { text = M.fmt(T("continue.offer")) }) ~= 1 then s.result = "closed"; return ui(TR.END) end
  self.send({ t = "tq", s = s.sid, k = "continue", n = pair.hex(self:_my_name()) })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting")) })
  local r, why = wait({ ta = true, tn = true }, { cancel = true })
  if r and r.t == "ta" and main(self.peer.other_build) then r, why = nil, "version" end -- its version was not known yet when this asked
  local st = r and r.t == "ta" and main(c.state) or nil
  if r and r.t == "ta" and not st then r, why = nil, "busy" end
  if not st then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  self.send({ t = "tp", s = s.sid, f = st.f, v = st.v })
  ui(TR.SHOW, { text = M.fmt(T("continue.giving")) })
  r, why = wait({ sv = true, tn = true }, { timeout = 2 * M.REPLY_TIMEOUT })
  if not r or r.t == "tn" then return self:_fail(r and r.why or (why == "timeout" and "doubt" or why)) end
  self:_follow_save(s, int(r.n) or 0)
  if not s.saved then return self:_fail("doubt") end -- this game never changes; whether theirs saved is told on their screen
  s.result = "given"
  ui(TR.SAY, { text = M.fmt(T("continue.given")) })
  ui(TR.END)
end

-- The end of P's side with nothing kept: every write is taken back, and with it the copy, which is this very game
function Trade:_continue_end(s, copy, why, tell)
  main(self.peer.continue.undo)
  self.cont = nil
  main(copy.undo)
  if tell then self.send({ t = "tn", s = s.sid, why = why }) end
  return self:_fail(why)
end

function Trade:_continue_partner(s, q)
  local c, copy = self.peer.continue, q.copy
  s.kind, s.t0 = "continue", self.frame
  if not yield({ open = true }) then
    s.result = "busy"
    main(copy.undo)
    return self.send({ t = "tn", s = s.sid, why = "busy" })
  end
  ui(TR.SAY, { text = M.fmt(T("continue.offered"), q.name) })
  ui(TR.SAY, { text = M.fmt(T("continue.keeps")) })
  if ui(TR.ASK, { text = M.fmt(T("continue.ask")) }) ~= 1 then return self:_continue_end(s, copy, "no", true) end
  self.send({ t = "ta", s = s.sid })
  ui(TR.SHOW, { text = M.fmt(T("continue.taking")) })
  local r, why = wait({ tp = true, tn = true }, { timeout = M.REPLY_TIMEOUT })
  if not r or r.t == "tn" then return self:_continue_end(s, copy, r and r.why or why, not r) end
  local items
  items, why = main(c.plan, r)
  if not items then return self:_continue_end(s, copy, why, true) end
  self.cont = true
  for _, item in ipairs(items) do
    if ui(TR.ADD_ITEM, { item = item }) ~= 1 then return self:_continue_end(s, copy, "full", true) end
  end
  if s.lost or not main(c.write) then return self:_continue_end(s, copy, s.lost and "lost" or "invalid", true) end
  if not self:_lead_save(s) then return self:_continue_end(s, copy, "unsaved", false) end
  main(c.saved)
  main(copy.done)
  s.result = "continued"
  ui(TR.SAY, { text = M.fmt(T("continue.done"), q.name) })
  ui(TR.END)
end

-- The partner asked ("tq", already checked): our script in this game, the native yes/no and, for a trade, the party
function Trade:_partner(s, q)
  s.kind, s.t0 = q.kind, self.frame
  if not yield({ open = true }) then
    s.result = "busy"
    return self.send({ t = "tn", s = s.sid, why = "busy" })
  end
  local name = q.name
  local room = ui(TR.CHECK, { item = q.item or 0 })
  local fits = room and (q.kind == "trade" or (q.kind == "mon" and room & (TR.ROOM_PARTY | TR.ROOM_PC) ~= 0)
    or (q.kind == "item" and room & TR.ROOM_BAG ~= 0 and room & TR.IMPORTANT == 0))
  if not fits then
    self.send({ t = "tn", s = s.sid, why = "full" })
    s.result = "full"
    ui(TR.SAY, { text = M.fmt(T("trade.no_room_gift"), name) })
    return ui(TR.END)
  end
  local ask = q.kind == "trade" and M.fmt(T("trade.wants_trade"), name, M.nick(q.mon))
    or q.kind == "mon" and M.fmt(T("trade.wants_give"), name, M.nick(q.mon))
    or M.fmt(T("trade.wants_give"), name, self:_item_name(q.item))
  local yes, slot, mine = ui(TR.ASK, { text = ask }) == 1, nil, nil
  if yes and q.kind == "trade" then
    slot, mine = self:_pick()
    yes = slot ~= nil
  end
  if not yes then
    self.send({ t = "tn", s = s.sid, why = "no" })
    s.result = "no"
    return ui(TR.END)
  end
  self.send({ t = "ta", s = s.sid, m = mine and pair.hex(mine), n = pair.hex(self:_my_name()), js = true })
  ui(TR.SHOW, { text = M.fmt(T("trade.waiting_name"), name) })
  local r, why = wait({ tp = true, tn = true, sv = true }, { cancel = true })
  if r and r.t == "sv" then -- no joint save yet: theirs leads one before the trade is final
    if not self:_follow_save(s, int(r.n) or 0) then
      self.send({ t = "tn", s = s.sid })
      return self:_fail("unsaved")
    end
    ui(TR.SHOW, { text = M.fmt(T("trade.waiting_name"), name) })
    r, why = wait({ tp = true, tn = true }, { cancel = true })
  end
  if not r or r.t == "tn" then
    if not r then self.send({ t = "tn", s = s.sid, why = why }) end
    return self:_fail(r and r.why or why)
  end
  local d = { kind = q.kind, mon = q.mon, item = q.item, name = name, slot = slot, mine = mine, state = "wait",
    n = main(self.peer.next_n) - 1 }
  self.doubts[s.sid], self.dirty = d, true
  s.tp = self.frame
  self.send({ t = "tr", s = s.sid })
  -- longer than the initiator's wait for "tr": when it gives up, its "tn" normally arrives first and nothing is left in doubt
  r, why = wait({ tc = true, tn = true }, { timeout = 2 * M.REPLY_TIMEOUT })
  if r and r.t == "tc" then
    s.tc = self.frame
    if not self:_apply(s.sid, d) then return self.send({ t = "sx", s = s.sid, why = "noroom" }) end
    s.result = "done"
    self:_lead_save(s)
    return ui(TR.END)
  end
  if r then self.doubts[s.sid], self.dirty = nil, true else d.state = "orphan" end
  self:_fail(r and r.why or "doubt")
end

-- P's side of a committed trade. redo: later, in another session (the party may have changed since). true when applied.
function Trade:_apply(sid, d, redo)
  d.state = "applying"
  if d.gives then return self:_give_again(sid, d) end
  local slot = d.slot
  if d.kind == "trade" and redo then
    slot = nil
    local party, count = self:_party()
    for i = 0, count - 1 do
      if pair.same_mon(party:sub(i * pair.MON_BYTES + 1, (i + 1) * pair.MON_BYTES), d.mine) then slot = i; break end
    end
  end
  if d.kind == "trade" and slot then
    self:_scene(slot, d.mon, d.name)
  elseif d.kind ~= "item" then
    -- Note: a redone trade whose Pokémon left the party is received as a gift (theirs is also in their game)
    self:_load(d.mon)
    local r = ui(TR.STORE)
    if r == nil or r > 1 then d.state = "hold"; self:_fail("noroom"); return false end
    ui(TR.SAY, { text = r == 0 and M.fmt(T("trade.got_mon"), M.nick(d.mon)) or M.fmt(T("trade.got_pc"), M.nick(d.mon)) })
  else
    if ui(TR.ADD_ITEM, { item = d.item }) ~= 1 then d.state = "hold"; self:_fail("noroom"); return false end
    ui(TR.SAY, { text = M.fmt(T("trade.got_item"), self:_item_name(d.item)) })
  end
  self.doubts[sid], self.dirty = nil, true
  self:_note_made(sid, d)
  self.send({ t = "tk", s = sid })
  return true
end

-- The giver's side of a gift it lost (Trade:prune): the partner has it, so it leaves this game again. What is no longer in the
-- party or the bag stays where it is.
function Trade:_give_again(sid, d)
  if d.kind == "mon" then
    local party, count = self:_party()
    for i = 0, count - 1 do
      if count > 1 and pair.same_mon(party:sub(i * pair.MON_BYTES + 1, (i + 1) * pair.MON_BYTES), d.mine) then
        ui(TR.TAKE, { arg = TR.IN_PARTY, pos = i })
        ui(TR.SAY, { text = M.fmt(T("trade.went"), M.nick(d.mine), d.name) })
        break
      end
    end
  else
    ui(TR.REMOVE_ITEM, { item = d.item })
    ui(TR.SAY, { text = M.fmt(T("trade.received_item"), d.name, self:_item_name(d.item)) })
  end
  self.doubts[sid], self.dirty = nil, true
  self:_note_made(sid, d)
  return true
end

-- A commit that arrived after P gave up: applied now, in a session of its own
function Trade:_redo(s, d)
  s.kind, s.t0 = d.kind, self.frame
  if not yield({ open = true }) then d.state = "redo"; s.result = "busy"; return end
  if not self:_apply(s.sid, d, true) then return end
  s.result = "done"
  self:_lead_save(s)
  ui(TR.END)
end

-- ---- joint save, pause and return to the last joint save ---------------------------------------------

-- Saves this game as joint save n (the native save, from our script) and tells the server. Our script is open.
function Trade:_save_here(s, n)
  main(self.peer.set_n, n)
  s.saved = ui(TR.SAVE) == 1
  if s.saved then
    self.cont = nil -- the save has it: whatever happens from here on, nothing is taken back
    main(self.peer.saved, n)
  end
  ui(TR.SAY, { text = s.saved and M.fmt(T("save.saved"), self:_my_name())
    or M.fmt(T("save.error")) })
  return s.saved
end

-- The partner coordinates: ready, then save on their "sg"
function Trade:_follow_save(s, n)
  ui(TR.SHOW, { text = M.fmt(T("save.partner")) })
  self.send({ t = "sr", s = s.sid })
  local r, why = wait({ sg = true, sx = true }, { timeout = M.REPLY_TIMEOUT })
  if not r or r.t == "sx" then
    if not r then
      self.send({ t = "sx", s = s.sid, why = why })
      if why ~= "gone" then self.owed = n end -- the "sg" may be what got lost: the partner has saved then (Trade:tick)
    end
    s.saved = false
    return false
  end
  return self:_save_here(s, n)
end

-- This game coordinates: the partner freezes in our script ("sr"), then both save
function Trade:_lead_save(s)
  if s.lost then -- the partner left, or started over, since the last wait: a new life of theirs must not join this save
    s.saved = false
    return false
  end
  local n = main(self.peer.next_n)
  ui(TR.SHOW, { text = M.fmt(T("save.saving")) })
  self.send({ t = "sv", s = s.sid, n = n })
  local r, why = wait({ sr = true, sx = true }, { timeout = M.OPEN_TIMEOUT + M.REPLY_TIMEOUT })
  if not r or r.t == "sx" then
    if not r then self.send({ t = "sx", s = s.sid, why = why }) end
    s.saved = false
    return false
  end
  self.send({ t = "sg", s = s.sid })
  return self:_save_here(s, n)
end

-- The partner saved a joint save this game missed (the link went): both save again, under the next number
function Trade:_owed_save(s)
  s.kind, s.t0 = "save", self.frame
  if not yield({ open = true }) then s.result = "busy"; return end
  self:_lead_save(s)
  s.result = s.saved and "saved" or "unsaved"
  ui(TR.END)
end

-- The partner saves (their start menu, or after a trade whose session already ended here): our script, then save with them
function Trade:_saver(s, n)
  s.kind, s.t0 = "save", self.frame
  if not yield({ open = true }) then s.result = "busy"; return self.send({ t = "sx", s = s.sid, why = "busy" }) end
  self:_follow_save(s, n)
  s.result = s.saved and "saved" or "unsaved"
  ui(TR.END)
end

local function back_to_save(s)
  ui(TR.SAY, { text = M.fmt(T("save.back")) })
  s.result = "reload"
  ui(TR.RESET) -- DoSoftReset: the title screen; the player picks CONTINUE
end

M.AWAY_LOOK = 30 -- frames between two looks at whether the partner is back in the room, for the text of the pause box

-- The partner is away: this game waits in our script until coop.lua says "go" (or "reload")
function Trade:_away(s)
  s.kind, s.t0 = "pause", self.frame
  if not yield({ open = true }) then s.result = "busy"; return end
  local said
  while true do
    -- connected, but its game is not in (at the title after a reset, on its way back to a joint save): it is only waited for
    local text = T(self.peer.online() and "trade.away_here" or "trade.away")
    if text ~= said then
      said = text
      ui(TR.SHOW, { text = M.fmt(text), hurry = { go = true, reload = true } }) -- back already: no need to finish the text
    end
    local r, why = wait({ go = true, reload = true }, { until_ = self.frame + M.AWAY_LOOK })
    if r and r.t == "reload" then return back_to_save(s) end
    if r then break end
    if why == "gone" then s.result = "gone"; return end
    s.lost = false -- the partner is away: that is what this session waits for
  end
  s.result = "resumed"
  ui(TR.END)
end

-- Back to the last joint save
function Trade:_reload(s)
  s.kind, s.t0 = "reload", self.frame
  if not yield({ open = true }) then s.result = "busy"; return end
  back_to_save(s)
end

--- coop.lua: "pause" or "reload" (false while another session runs)
---@param what "pause"|"reload"
---@return boolean started
function Trade:link(what)
  if self.s or self:replaying() then return false end -- during the Quest Log recap nothing of ours holds the field: it would freeze the scene
  if what == "reload" then self:_start("L", nil, Trade._reload) else self:_start("W", nil, Trade._away) end
  return true
end

--- TXT1 (lib/gamebox.lua): a text of the mod in the game's own message box, through our script like any other step. o = { steps =
--- the texts (the game's bytes, one step each), ask = the last one is a yes/no question }. When the session ends o.over is set and
--- o.r says how: nil = the script never opened, "shown", "gone" (the script went before the end: a reset), true / false (the answer:
--- NO and B are false). gSpecialVar_Result, which the yes/no box writes, gets its value from before back: no variable changes.
---@param o table
---@return boolean started
function Trade:show_text(o)
  if self.s or self:replaying() then return false end
  self:_start("N", nil, Trade._box, o)
  o.sess = self.s
  return true
end

function Trade:_box(s, o)
  s.kind, s.t0 = "box", self.frame
  local res = A.gSpecialVar_Result
  if not yield({ open = true }) then s.result, o.over = "busy", true; return end
  local keep = res and self.mem.read16(res)
  local r = "shown"
  for i, t in ipairs(o.steps) do
    if o.ask and i == #o.steps then
      local a = ui(TR.ASK, { text = t })
      if a == nil then r = "gone" else r = a == 1 end
    elseif ui(TR.SAY, { text = t }) == nil then
      r = "gone"
    end
    if r == "gone" then break end
  end
  if keep then self.mem.write16(res, keep) end
  s.result, o.r = tostring(r), r
  if r ~= "gone" then ui(TR.END) end
  o.over = true
end

--- A choice card of this game alone (the third player's fourth starter): o = { head = the prompt, labels = the choices }.
--- The game's own multichoice over the prompt; o.r = the choice (0-based) or nil (B), o.over once it closed. False while busy.
---@param o table
---@return boolean started
function Trade:pick_card(o)
  if self.s or self:replaying() then return false end
  self:_start("N", nil, Trade._card, o)
  o.sess = self.s
  return true
end

function Trade:_card(s, o)
  s.kind, s.t0 = "card", self.frame
  if not yield({ open = true }) then s.result, o.over = "busy", true; return end
  ui(TR.SHOW, { text = M.text(o.head) })
  local a = ui(TR.MENU, { text = M.labels(o.labels), arg = #o.labels })
  o.r = a ~= nil and a >= 0 and a < #o.labels and a or nil
  s.result = o.r and "picked" or "closed"
  ui(TR.END)
  o.over = true
end

--- coop.lua: one word for the running session ("go", "reload"), once per session
---@param t string
function Trade:poke(t)
  local s = self.s
  if s and not s.poked then s.poked = t; s.inbox[#s.inbox + 1] = { t = t } end
end

-- The journal of exchanges is a room of three's: with two, an exchange and its save close with committed and doubts alone, nothing is
-- journaled and no file is read or written
function Trade:_three() return self.peer.trio ~= nil and self.peer.trio() end

-- A journal that a room of three left with something in it is still kept by the same game when it plays with one partner, or alone:
-- the exchanges finished, saved and undone there change it, and the next room of three asks by it. Only that room asks
function Trade:_keeping() return self:_three() or self.path ~= nil end

-- An exchange was made in this game: kept until it is in a save, and after it, for a partner whose game lost it
function Trade:_note_made(sid, d)
  if not self:_keeping() then return end
  self.undone[sid], self.dirty = nil, true -- made here after all
  if self.made[sid] then return end
  self.made_n = (self.made_n or 0) + 1
  -- n: this game's joint save. top: the last number given out. After a checkpoint the battery still has a save of the game that was
  -- left, with a number past n: the exchange is not in it, only in one past top
  self.made[sid] = { d = d, n = main(self.peer.n), top = main(self.peer.next_n) - 1, at = self.made_n }
  for old, e in pairs(self.made) do
    if e.at <= self.made_n - M.MADE_KEPT and e.saved then self.made[old] = nil end
  end
end

--- This game was saved with number n: every exchange made in it is in that save
---@param n integer joint save number
---@param alone? boolean the game's own save, made with no partner: it keeps the number of the last joint save
function Trade:saved(n, alone)
  for _, e in pairs(self.made) do
    if not e.saved then e.saved, e.alone, self.dirty = n, alone, true end
  end
  for _, d in self:_each() do if d.was then d.was, d.was_alone, self.dirty = nil, nil, true end end
  if alone then return end
  for sid, tag in pairs(self.committed) do if type(tag) == "number" and tag >= n then self.committed[sid] = n - 1 end end
  for _, d in pairs(self.doubts) do if d.n and d.n >= n then d.n, self.dirty = n - 1, true end end
end

-- Every journaled exchange: its table, its data and its number. d.was: a checkpoint undid it, but the game's own save, number d.was,
-- still has it until the next save replaces it: closing the game now goes back to a moment where it was made
function Trade:_each()
  local all, i = {}, 0
  for sid, e in pairs(self.made) do all[#all + 1] = { self.made, e.d, sid } end
  for sid, u in pairs(self.undone) do all[#all + 1] = { self.undone, u.d, sid } end
  for sid, d in pairs(self.doubts) do all[#all + 1] = { self.doubts, d, sid } end
  return function()
    i = i + 1
    if all[i] then return all[i][1], all[i][2], all[i][3] end
  end
end

-- ---- the journal on disk ----
-- Closing the app is a cut and a reset at once: the exchanges made, undone and in doubt are also in a file, beside the joint
-- checkpoints of this save file. Every change of the tables below marks it dirty; Trade:tick writes it in that same frame.
M.JOURNAL_FILE = "trades.json"
local RAW = { "mon", "mine", "name" } -- game bytes: hex in the file

local function packed(sid, d, e)
  local o = { s = sid, kind = d.kind, item = d.item, slot = d.slot, gives = d.gives, n = e.n, top = e.top, at = e.at, saved = e.saved, alone = e.alone,
    was = d.was, was_alone = d.was_alone }
  for _, k in ipairs(RAW) do o[k] = d[k] and pair.hex(d[k]) end
  return o
end

local function unpacked(o)
  local sid = type(o) == "table" and int(o.s)
  if not (sid and KIND[o.kind] and name_hex(o.name)) then return nil end
  local d = { kind = o.kind, item = int(o.item), slot = int(o.slot), gives = o.gives == true or nil,
    was = int(o.was), was_alone = o.was_alone == true or nil }
  if o.kind == "item" then
    if not d.item then return nil end
  elseif not (mon_hex(o.mon) or o.gives == true and mon_hex(o.mine)) then return nil end
  for _, k in ipairs(RAW) do d[k] = type(o[k]) == "string" and pair.unhex(o[k]) or nil end
  return sid, d
end

function Trade:_store()
  self.dirty = nil
  if not self.fs then return end
  local made, open = {}, {}
  for sid, e in pairs(self.made) do made[#made + 1] = packed(sid, e.d, e) end
  for sid, u in pairs(self.undone) do open[#open + 1] = packed(sid, u.d, u) end
  for sid, d in pairs(self.doubts) do open[#open + 1] = packed(sid, d, { at = (self.made_n or 0) + 1 }) end
  local path = self.path
  if #made + #open == 0 then self.fs.remove(path); self.fs.remove(path .. ".tmp"); return end
  if not (self.fs.write(path .. ".tmp", json.encode({ v = 1, made = made, open = open })) and self.fs.rename(path .. ".tmp", path)) then
    self.env.log("trades: the journal could not be written to disk")
  end
end

--- Reads back what an earlier run of the app journaled. What was undone or in doubt then is asked to every partner: their seats
--- may be others now.
---@param root string the folder of this save file's joint checkpoints, ending in "/"
---@param fs table as lib/checkpoint.lua's
function Trade:open(root, fs)
  self.folder = { root = root, fs = fs }
  local path = root .. M.JOURNAL_FILE
  if self:_three() or fs.read(path) or fs.read(path .. ".tmp") then self:_read(root, fs) end
end

--- The game joined a room: the journal opens in one of three, and closes in one of two if there is nothing in it (Trade:_keeping)
function Trade:room()
  if self:_three() then
    if self.folder then self:_read(self.folder.root, self.folder.fs) end
  elseif self.path then
    if self.dirty then self:_store() end
    if next(self.made) or next(self.undone) or next(self.doubts) then return end
    self.made, self.undone, self.path, self.fs, self.went = {}, {}, nil, nil, nil
  end
end

function Trade:_read(root, fs)
  local path = root .. M.JOURNAL_FILE
  if self.path == path then return end
  self.path, self.fs = path, fs
  local data
  for _, ext in ipairs({ "", ".tmp" }) do
    local ok, t = pcall(json.decode, fs.read(path .. ext) or "")
    if ok and type(t) == "table" and type(t.made) == "table" and type(t.open) == "table" then data = t; break end
  end
  if not data then return end
  for _, o in ipairs(data.made) do
    local sid, d = unpacked(o)
    if sid and int(o.n) and int(o.at) and not self.made[sid] then
      self.made[sid] = { d = d, n = o.n, top = int(o.top), at = o.at, saved = int(o.saved), alone = o.alone == true or nil }
      self.made_n = math.max(self.made_n or 0, o.at)
    end
  end
  for _, o in ipairs(data.open) do
    local sid, d = unpacked(o)
    if sid and int(o.at) and not self.made[sid] then
      self:_ask_later(sid, d, o.at)
      local u = self.undone[sid]
      u.n, u.saved, u.alone = int(o.n), int(o.saved), o.alone == true or nil
    end
  end
  if self.peer.ingame and self.peer.ingame() then self:prune(self.peer.n()) end
end

-- How many of these exchanges, made one after another, had been made when a checkpoint was taken: what the player owns there tells,
-- all of them together. One by one they do not: a Pokémon given away is not there before it was received either. When two moments
-- look the same (one that went and came back), the earlier: a partner in the same checkpoint has nothing to ask for
function Trade:_reached(line)
  table.sort(line, function(a, b) return a.at < b.at end)
  local has, best, least = {}, 0, nil
  local function look(want, mon, own)
    if not mon then return end
    local id = mon_lib.ident(mon)
    if want[id] == nil then want[id] = own end
    if has[id] == nil then has[id] = self:_owns(mon) end
  end
  for k = 0, #line do
    local want, off = {}, 0
    for i = k, 1, -1 do local d = line[i].d; look(want, not d.gives and d.mon, true); look(want, d.mine, false) end
    for i = k + 1, #line do local d = line[i].d; look(want, d.mine, true); look(want, not d.gives and d.mon, false) end
    for id, own in pairs(want) do if has[id] ~= own then off = off + 1 end end
    if not least or off < least then best, least = k, off end
  end
  return best, least
end

-- What a game does not have of the exchanges made (d.was: undone, but in the game's own save), by sid. Joint save number n tells,
-- but for those of a checkpoint made after that save and in none yet
function Trade:_lacking(n, checkpoint)
  local out, made, was = {}, {}, {}
  for _, d, sid in self:_each() do
    local e = self.made[sid]
    local saved, alone = e and (e.saved or (e.top or e.n) + 1) or d.was, d.was_alone
    if e then alone = e.alone end
    if saved and (n < saved or checkpoint and alone and n <= saved) then
      out[sid] = true
      local line = e and made or was
      line[#line + 1] = { sid = sid, d = d, at = e and e.at or self.undone[sid] and self.undone[sid].at or 0 }
    end
  end
  if checkpoint then
    local k, off = self:_reached(made)
    local wk, woff = self:_reached(was)
    if k > 0 and wk > 0 then if woff < off then k = 0 else wk = 0 end end -- one game or the other
    for i = 1, k do out[made[i].sid] = nil end
    for i = 1, wk do out[was[i].sid] = nil end
  end
  return out
end

-- Is this Pokémon (mon_lib.ident) in the PC?
function Trade:_in_pc(mon)
  local m = self.mem
  if mon_lib.packed_pc(K) then return mon_lib.in_packed_pc(m, K, mon) end
  local base = STORAGE and m.read32(STORAGE) or 0
  if base < 0x02000000 or base >= 0x02040000 then return false end
  local pid, ot = string.unpack("<I4I4", mon)
  local id = mon_lib.ident(mon)
  for i = 0, (K.PC_BOXES or 14) * (K.PC_BOX_MONS or 30) - 1 do
    local a = base + 4 + i * mon_lib.BOX_BYTES -- after currentBox
    if m.read32(a) == pid and m.read32(a + 4) == ot and mon_lib.ident_at(m, a) == id then return true end
  end
  return false
end

-- Is this Pokémon in the day care? Two places, and one more on Route 5 in FireRed and LeafGreen
function Trade:_in_daycare(mon)
  local m, base = self.mem, self.mem.read32(A.gSaveBlock1Ptr)
  if base < 0x02000000 or base >= 0x02040000 then return false end
  local id = mon_lib.ident(mon)
  for _, at in ipairs({ K.SB1_DAYCARE, K.SB1_DAYCARE + DAYCARE_BYTES, K.SB1_DAYCARE_5 }) do
    if mon_lib.ident_at(m, base + at) == id then return true end
  end
  return false
end

-- Is this Pokémon in the party, the PC or the day care of this game?
function Trade:_owns(mon)
  local party, count = self:_party()
  for i = 0, count - 1 do
    if pair.same_mon(party:sub(i * pair.MON_BYTES + 1, (i + 1) * pair.MON_BYTES), mon) then return true end
  end
  return self:_in_pc(mon) or self:_in_daycare(mon)
end

function Trade:_undo(n, checkpoint)
  local lacks = self:_lacking(n, checkpoint)
  for from, d, sid in self:_each() do -- back on a save that has it: made there, not to be made again
    if d.was and not lacks[sid] then
      local at = from[sid].at or (self.made_n or 0) + 1
      from[sid], self.dirty = nil, true
      self.made[sid] = { d = d, n = d.was - 1, at = at, saved = d.was, alone = d.was_alone }
      d.was, d.was_alone, d.state, d.n = nil, nil, nil, nil
    elseif d.was and not checkpoint then d.was, d.was_alone, self.dirty = nil, nil, true end
  end
  for sid, e in pairs(self.made) do
    if lacks[sid] then
      self.made[sid], self.dirty = nil, true
      if checkpoint and e.saved then e.d.was, e.d.was_alone = e.saved, e.alone end
      self:_ask_later(sid, e.d, e.at)
      local u = self.undone[sid]
      u.n, u.saved, u.alone = e.n, e.saved, e.alone
    end
  end
end

function Trade:_ask_later(sid, d, at)
  self.undone[sid], self.dirty = { d = d, at = at, ask = self.frame + M.UNDONE_FIRST }, true
end

--- The games of the room load a checkpoint, taken at joint save n. A partner that was away does not: it is asked as after a reset
--- (one that loaded it too answers that its game has no such exchange)
---@param n integer joint save number
function Trade:went_back(n)
  if not self:_keeping() then return end
  self:_undo(n, true)
  self.went = true -- the new life that follows (Trade:prune) is this checkpoint's, not a save's
end

--- This game was loaded from joint save n: what was journaled from save n on never happened here. An exchange this game lost may
--- be in a save the partner made (a link cut between the two saves): asked once together, and made again here if it is (Trade:tick)
---@param n integer joint save number
function Trade:prune(n)
  if not self:_keeping() then
    self.owed = nil
    for sid, tag in pairs(self.committed) do if type(tag) ~= "number" or tag >= n then self.committed[sid] = nil end end
    for sid, d in pairs(self.doubts) do if (d.n or 0) >= n then self.doubts[sid] = nil end end
    return
  end
  local s = self.s
  if self.want_open and s and s.y and s.y.open then -- waiting to open since before the reset: not this game's
    self.want_open = false
    self:_resume(false)
  end
  if not self.went then self:_undo(n, false) end
  self.went = nil
  self.owed, self.unkept = nil, nil -- the game that missed that save is gone
  for sid, tag in pairs(self.committed) do if type(tag) ~= "number" or tag >= n then self.committed[sid] = nil end end
  local again = self:_three() and n or 0 -- with one partner what is being made again stays in doubt, as with no journal
  for sid, d in pairs(self.doubts) do -- not applied yet, or being made again (no n): the partner may have its side in a save
    if (d.n or again) >= n then
      self.doubts[sid], self.dirty = nil, true
      self:_ask_later(sid, d, (self.made_n or 0) + 1)
    end
  end
end

-- ---- sessions -----------------------------------------------------------------------------------------------------

function Trade:_start(role, sid, fn, arg)
  local s = { role = role, sid = sid or math.random(1, 0x7FFFFFFF), inbox = {}, lost = false }
  s.co = coroutine.create(function() fn(self, s, arg) end)
  self.s = s
  self:_resume()
end

function Trade:_resume(...)
  local s = self.s
  local y = s.y
  if y and y.cancel then
    self.box:set_u8("TR_CAN_B", 0)
    self.box:set_u8("TR_CANCEL", 0)
  end
  s.y = nil
  local ok, nxt = coroutine.resume(s.co, ...)
  while ok and type(nxt) == "table" and nxt.call do
    ok, nxt = coroutine.resume(s.co, nxt.call(table.unpack(nxt.args, 1, nxt.args.n)))
  end
  if not ok then
    self.env.log("trade: " .. tostring(nxt))
    s.result = "error"
    if s.role == "I" or s.role == "P" then self.send({ t = "tn", s = s.sid, why = "error" }) end
    if self.box:u8("TR_ACTIVE") == 1 then self.box:set_u8("TR_UI", TR.END) end
    nxt = nil
  end
  if coroutine.status(s.co) == "dead" then
    self.s = nil
    self.last = { role = s.role, kind = s.kind, result = s.result, frames = s.t0 and self.frame - s.t0,
      handover = s.tp and s.tc and s.tc - s.tp, saved = s.saved }
    self.env.log(string.format("trade %s %s: %s", s.role, tostring(s.kind), tostring(s.result)))
    return
  end
  s.y = nxt
  if nxt.open then
    nxt.until_ = self.frame + M.OPEN_TIMEOUT
    self.want_open = true
  elseif nxt.timeout then
    nxt.until_ = self.frame + nxt.timeout
  end
end

--- FireRed's Quest Log ("Previously on your quest...", on CONTINUE) replays the field input it recorded, a talk to the partner
--- included: that talk is the scene's, not the player's (who cannot talk during it), so it opens nothing. nil on Emerald.
---@return boolean
function Trade:replaying()
  return qlog.replaying(A, self.mem)
end

-- A talk the Quest Log replayed: our script ends at once
function Trade:_replayed(s)
  s.result = "replay"
  ui(TR.END)
end

M.UNDONE_ASKS = 6 -- asks with no answer before a new exchange is allowed again

-- An exchange a reset undid here is still being asked about: a new one now could give the Pokémon that one gave
function Trade:_settling()
  if not self:_three() or not self.peer.synced() then return false end
  for _, u in pairs(self.undone) do if (u.asks or 0) <= M.UNDONE_ASKS then return true end end
  return false
end

--- One frame. Also outside the overworld (the party, bag and trade screens).
function Trade:tick()
  self.frame = self.frame + 1
  local box = self.box
  local talk = box:u8("TR_TALK") -- 1 = the first ghost was talked to, 2 = the trio's second ghost
  if talk ~= 0 then
    box:set_u8("TR_TALK", 0)
    self.peer.talk(talk) -- a trio: the exchange is with that ghost's seat
    local s = self.s
    if not s and self:replaying() then
      self:_start("I", nil, Trade._replayed)
    elseif s and s.y and s.y.open then -- both at once: the partner's request takes the script our player just opened
      self.want_open = false
      self:_resume(true)
    elseif not s then
      self:_start("I", nil, Trade._initiator)
    end
  end
  local s = self.s
  if s and s.y then self:_drive(s, s.y) end
  if self.cont and not self.s then -- its session ended by an error: no save has what it wrote
    self.cont = nil
    self.peer.continue.undo()
  end
  if not self.s then
    for sid, d in pairs(self.doubts) do
      if d.state == "redo" then self:_start("R", sid, Trade._redo, d); break end
    end
  end
  if self.frame % M.RECONCILE_EVERY == 0 and self.peer.online() then self:_ask_doubts() end
  if self:_three() then self:_undone_tick() end
  if self.dirty then self:_store() end
  local kept = self.unkept and self.made[self.unkept]
  if self.unkept and (not kept or kept.saved) then
    if kept and self.peer.online() then self.send({ t = "tc", s = self.unkept, u = true }) end -- told at once
    self.unkept = nil
  elseif self.unkept and not self.s and self.frame % 60 == 0 and self.frame >= (self.unkept_at or 0) and self.peer.synced() and not self.peer.busy()
    and (not self.peer.quiet or self.peer.quiet()) and self.peer.free() then
    self.unkept_at = self.frame + M.RECONCILE_EVERY -- the next try, if this one fails
    self:_start("R", nil, Trade._owed_save)
  end
  -- A joint save this game was asked for and never told to make: made once together, if the partner's number says they made it
  -- (a room of three: each seat asks at a pace of its own, or two games that missed the same save asked at once, for ever)
  local owed = self.owed
  if owed then
    if self.peer.n() >= owed then
      self.owed = nil
    elseif not self.s and self.frame % (M.RECONCILE_EVERY + 60 * (self.peer.turn and self.peer.turn() or 0)) == 0
      and self.peer.synced() and self.peer.peer_n() >= owed
      and not self.peer.busy() and (not self.peer.quiet or self.peer.quiet()) and self.peer.free() then
      self:_start("R", nil, Trade._owed_save)
    end
  end
end

-- The exchanges a reset undid here: the partner of each is asked, while it is together with this game, whether its own save has it
function Trade:_undone_tick()
  if next(self.undone) == nil or self.s or next(self.doubts) ~= nil or not self.peer.synced() then return end
  local first
  for sid, u in pairs(self.undone) do
    if u.yes and (not first or u.at < self.undone[first].at) then first = sid end
  end
  if first then -- the oldest first: a later exchange may give what this one brings
    local d = self.undone[first].d
    local made_at = self.undone[first].n
    self.undone[first], self.dirty = nil, true
    -- an older game than the one it was made in (a checkpoint here, the battery save there): what it gave is not here, or not yet.
    -- Made again it would leave a Pokémon twice; the players are told that their saves differ (note.cp_differ).
    -- In the same joint save it is made again even if what it gave is not here (caught since that save): the partner has that one,
    -- and what the partner gave is in no other game
    if made_at and self.peer.n() < made_at then
      self.env.log("trade " .. first .. ": not made again, this game is from before it")
      return
    end
    d.state, d.n = "redo", nil
    self.doubts[first] = d
    return
  end
  for sid, u in pairs(self.undone) do
    if self.frame >= u.ask then
      u.ask, u.asks = self.frame + M.RECONCILE_EVERY, (u.asks or 0) + 1
      local seats = self.peer.seats and self.peer.seats()
      if not seats then self.send({ t = "tz", s = sid, u = true }) end
      for _, seat in ipairs(seats or {}) do -- every partner: the exchange does not say with whom it was (Trade:open)
        if not (u.no and u.no[seat]) then self.send({ t = "tz", s = sid, u = true, to = seat }) end
      end
    end
  end
end

-- Our script is not running any more: ended, or the game was reset (a stale talk flag)
function Trade:_gone()
  local m = self.mem
  return self.box:u8("TR_ACTIVE") == 0 or (m.read32(A.gMain + 4) == A.CB2_Overworld | 1
    and m.read8(A.sGlobalScriptContextStatus) == M.CONTEXT_SHUTDOWN)
end

-- Ends the field message being printed where it is: the printer's next character becomes the terminator. A slow text speed takes
-- seconds over a box whose news is already old, and our script holds the controls meanwhile.
function Trade:_cut_text()
  local m = self.mem
  local at = m.read32(PRINTER)
  if m.read8(PRINTER + PRINTER_ACTIVE) == 1 and at >= TEXT and at < TEXT + STRING_VAR_BYTES then
    m.write8(at, 0xFF)
  end
end

local function has_any(inbox, types)
  for _, m in ipairs(inbox) do if types[m.t] then return true end end
  return false
end

function Trade:_drive(s, y)
  local box = self.box
  if y.ui then
    if not y.sent then
      if self:_gone() then return self:_resume(nil) end
      if box:u8("TR_UI") ~= 0 then return end
      local text = (y.text or ""):sub(1, mailbox.TR_TEXT_BYTES - 1) .. "\255"
      self:_write(mailbox.ADDR + mailbox.OFF.TR_TEXT, text)
      box:set_u8("TR_ARG", y.arg or 0)
      box:set_u16("TR_ITEM", y.item or 0)
      box:set_u8("TR_POS", y.pos or 0)
      y.seq, y.sent = box:u8("TR_SEQ"), true
      box:set_u8("TR_UI", y.ui)
      if y.ui == TR.END then return self:_resume(true) end
    elseif box:u8("TR_SEQ") ~= y.seq then
      return self:_resume(box:u16("TR_ANS"), box:u8("TR_ARG"), box:u8("TR_POS"))
    elseif self:_gone() then
      return self:_resume(nil)
    elseif y.hurry and has_any(s.inbox, y.hurry) then
      self:_cut_text()
    end
  elseif y.wait then
    for i, m in ipairs(s.inbox) do
      if y.wait[m.t] then table.remove(s.inbox, i); return self:_resume(m) end
    end
    if s.lost then return self:_resume(nil, "lost") end
    if y.cancel then
      if box:u8("TR_CAN_B") == 0 then box:set_u8("TR_CAN_B", 1) end
      if box:u8("TR_CANCEL") == 1 then return self:_resume(nil, "cancel") end
    end
    if y.until_ and self.frame >= y.until_ then return self:_resume(nil, "timeout") end
    if self:_gone() then return self:_resume(nil, "gone") end
  elseif y.open and self.want_open and self.frame >= y.until_ then -- not while the command is out: opened() answers
    self.want_open = false
    return self:_resume(false)
  end
end

--- The answer to CMD_TRADE_OPEN (coop.lua). Opened with nobody waiting for it: closed at once.
---@param ok boolean
function Trade:opened(ok)
  local s = self.s
  if s and s.y and s.y.open then return self:_resume(ok) end
  if ok then self.box:set_u8("TR_UI", TR.END) end
end

--- The partner left, or does not answer: the session in progress cancels at its next wait
function Trade:lost()
  if self.s then self.s.lost = true end
end

function Trade:_ask_doubts()
  for sid, d in pairs(self.doubts) do
    if d.state == "orphan" then self.send({ t = "tz", s = sid }) end
  end
end

--- Together again (coop:_hello): finish what was left in doubt on either side
function Trade:hello()
  for sid in pairs(self.committed) do self.send({ t = "tc", s = sid }) end
  for _, d in pairs(self.doubts) do
    if d.state == "hold" then d.state = "redo" end
  end
  self:_ask_doubts()
end

-- A request: answered "busy" unless this player is free and nothing is pending
function Trade:_on_request(msg, sid)
  local k = KIND[msg.k] and msg.k
  local item = int(msg.i)
  local ok = k and name_hex(msg.n) and (k == "cage" or (k == "duel" and int(msg.d)) or (k == "reunite" and (msg.c == 1 or msg.c == 2)) or k == "continue"
    or ((k == "trade" or k == "mon") and mon_hex(msg.m)) or (k == "item" and item and item > 0 and item <= M.MAX_ITEM))
  if not ok then return self.send({ t = "tn", s = sid, why = "invalid" }) end
  if k == "duel" then
    if self.s or not self.peer.free() or not self.peer.duel() then return self.send({ t = "tn", s = sid, why = "busy" }) end
    local wins, crown = duel.counts(int(msg.d), msg.w, msg.c)
    return self:_start("P", sid, Trade._duel_partner, { played = int(msg.d), wins = wins, crown = crown,
        name = cut(pair.unhex(msg.n)) })
  end
  if k == "cage" then
    if self.s or not self.peer.free() or not (self.peer.cage and self.peer.cage()) then
      return self.send({ t = "tn", s = sid, why = "busy" })
    end
    return self:_start("P", sid, Trade._cage_partner, { name = cut(pair.unhex(msg.n)) })
  end
  if k == "reunite" then
    if self.s or not self.peer.free() or not self.peer.reunite(true) then return self.send({ t = "tn", s = sid, why = "busy" }) end
    return self:_start("P", sid, Trade._reunite_partner, { c = msg.c })
  end
  if self.peer.other_build() then -- an older app does not know the reason and only says that it was cancelled: told here too
    if self.frame >= (self.build_told or 0) then -- the requests come as fast as the other side likes, the notice does not
      self.build_told = self.frame + M.BUILD_NOTE_EVERY
      self.peer.refused_build()
    end
    return self.send({ t = "tn", s = sid, why = "version" })
  end
  local doubt = false
  for _, d in pairs(self.doubts) do if d.state ~= "hold" then doubt = true end end
  if k == "continue" and self:_three() then return self.send({ t = "tn", s = sid, why = "trio" }) end
  if self.s or doubt or self:_settling() or not self.peer.free() then return self.send({ t = "tn", s = sid, why = "busy" }) end
  if k == "continue" then
    if not self.peer.continue.ok() then return self.send({ t = "tn", s = sid, why = "busy" }) end
    local copy, why = self.peer.continue.keep()
    if not copy then return self.send({ t = "tn", s = sid, why = why }) end
    return self:_start("P", sid, Trade._continue_partner, { copy = copy, name = cut(pair.unhex(msg.n)) })
  end
  if not (M.ALLOWED[self.peer.trades()] or M.ALLOWED.both)[k] then return self.send({ t = "tn", s = sid, why = "off" }) end
  self:_start("P", sid, Trade._partner, { kind = k, mon = k ~= "item" and pair.unhex(msg.m) or nil,
    item = k == "item" and item or nil, name = cut(pair.unhex(msg.n)) })
end

--- Handles a trade message from the partner.
---@param msg table
function Trade:on_msg(msg)
  local t, sid = msg.t, int(msg.s)
  if not sid then return end
  local s = self.s
  if t == "tq" then return self:_on_request(msg, sid) end
  if t == "tk" then self.committed[sid] = nil; return end -- no session waits for it: it may come during the scene
  if t == "tz" and msg.u == true then -- a reset undid the exchange there: does a save of this game have it?
    local e = self.made[sid]
    if not e then return self.send({ t = "tn", s = sid, why = "gone" }) end
    if e.saved then return self.send({ t = "tc", s = sid, u = true }) end
    self.unkept = sid -- made here and in no save (the link went before it): saved together now, or it would be in this game alone
    return
  end
  if self.undone[sid] and (t == "tc" or t == "tn") and self:_three() then
    local u = self.undone[sid]
    if t == "tc" then
      if msg.u == true then u.yes = true end
    elseif not u.yes then
      u.no = u.no or {}
      u.no[int(msg.from) or 0] = true
      if self.peer.seats then
        local _, all = self.peer.seats()
        for _, seat in ipairs(all or {}) do if not u.no[seat] then return end end
      end
      self.undone[sid], self.dirty = nil, true -- nobody has it: it never happened
    end
    return
  end
  if t == "tz" then -- P asks how a trade it lost track of ended
    local gave = self.committed[sid] or self.made[sid] -- the journal remembers it after the app was closed
    if not gave and s and s.sid == sid then
      -- the "no" answered here is binding: a vote still queued (this game stood still, both came together) never commits
      for i = #s.inbox, 1, -1 do if s.inbox[i].t == "tr" then table.remove(s.inbox, i) end end
      s.inbox[#s.inbox + 1] = { t = "tn", s = sid, why = "gone" }
    end
    return self.send({ t = gave and "tc" or "tn", s = sid, why = "gone" })
  end
  if s and s.sid == sid and (s.role ~= "R" or SAVE_MSG[t]) then
    s.inbox[#s.inbox + 1] = msg
    return
  end
  if t == "sv" then -- the partner saves (their start menu, or after a trade whose session already ended here)
    local doubt = false
    for _, d in pairs(self.doubts) do if d.state ~= "hold" then doubt = true end end
    if s or doubt or not self.peer.free() then
      self.env.log(string.format("save asked by the partner: busy (session %s, doubt %s)", s and s.role or "-", tostring(doubt)))
      return self.send({ t = "sx", s = sid, why = "busy" })
    end
    return self:_start("S", sid, Trade._saver, int(msg.n) or 0)
  end
  if SAVE_MSG[t] then return end -- about a save that is over here
  local d = self.doubts[sid]
  if t == "tc" then
    if not d then self.send({ t = "tk", s = sid })
    elseif d.state == "orphan" or d.state == "hold" then d.state = "redo" end
  elseif t == "tn" then
    if d and d.state == "orphan" then self.doubts[sid], self.dirty = nil, true end
  elseif t == "tr" and not self.committed[sid] then
    self.send({ t = "tn", s = sid, why = "gone" }) -- that session is over here: it never commits
  end
end

return M
