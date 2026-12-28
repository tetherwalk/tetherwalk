-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two trade objects wired to each other, with a simulated stub script (patches/coop.c, tr_step).
local trade = require("lib.trade")
local pair = require("lib.pair")
local mailbox = require("lib.mailbox")
local json = require("lib.json")
local F = require("test.fake")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local TR, B, O = mailbox.TR, mailbox.ADDR, mailbox.OFF
local T = {}

local function mon(pid, otid, species, item, hp, egg)
  local subs = { G = string.pack("<I2I2I4I4", species, item or 0, 100, 0), A = string.rep("\0", 12),
    E = string.rep("\0", 12), M = string.rep("\0", 12) }
  local base = string.rep("\0", 8) .. "NICK" .. string.rep("\255", 7) .. string.char(2 | (egg and 4 or 0))
    .. "OTNAME\255" .. string.rep("\0", 5) .. string.rep("\0", 48) .. string.rep("\0", 6) .. string.pack("<I2", hp or 10)
    .. string.rep("\0", 12)
  assert(#base == 100)
  return pair.mon_pack(base, pid, otid, subs)
end

local function side(party, opts)
  opts = opts or {}
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local m = env.mem
  for i, p in ipairs(party) do for k = 1, 100 do m.write8(A.gPlayerParty + (i - 1) * 100 + k - 1, p:byte(k)) end end
  m.write8(A.gPlayerPartyCount, #party)
  -- like mGBA: its objects can only be used from the main context, never from a coroutine
  local function guard(f) return function(...) assert(not coroutine.isyieldable(), "mGBA call from a coroutine"); return f(...) end end
  env.mem = setmetatable({}, { __index = function(_, k) return guard(m[k]) end })
  local x = { env = env, m = m, out = {}, steps = {}, bag = {}, answers = opts.answers or {}, room = opts.room or 7,
    together = true, free = true, online = true, duel = opts.duel, rv = opts.reunite }
  x.t = trade.new(env, guard(function(msg) x.out[#x.out + 1] = json.decode(json.encode(msg)) end),
    { ok = function() return x.together end, online = function() return x.online end, free = function() return x.free end,
      synced = function() return x.together end, peer_n = function() return 0 end,
      duel = function() return x.duel end, duel_go = function(f, c) x.go, x.crown = f, c end, duel_allow = function(f, c) x.allow, x.crown = f, c end,
      reunite = function() return x.rv and x.rv.view end,
      reunite_state = function() return x.rv.f, x.rv.v end,
      reunite_apply = function(f, v) x.adopted = { f, v }; return true end,
      busy = function() return opts.busy, "Player 2" end,
      trades = function() return opts.trades or "both" end,
      other_build = function() return opts.other_build end, refused_build = function() x.told = (x.told or 0) + 1 end })
  return x
end

local function party(x)
  local out = {}
  for i = 0, x.m.read8(A.gPlayerPartyCount) - 1 do out[#out + 1] = x.m.readRange(A.gPlayerParty + i * 100, 100) end
  return out
end

local function set_party(x, list)
  for i = 0, 5 do
    local p = list[i + 1] or string.rep("\0", 100)
    for k = 1, 100 do x.m.write8(A.gPlayerParty + i * 100 + k - 1, p:byte(k)) end
  end
  x.m.write8(A.gPlayerPartyCount, #list)
end

-- What the stub would do with one step (the answer for UI steps comes from x.answers[kind], a list consumed in order)
local function stub(x)
  local m = x.m
  if x.t.want_open then
    x.t.want_open = false
    local ok = x.free
    if ok then m.write8(B + O.TR_ACTIVE, 1) end
    x.t:opened(ok)
  end
  local ui = m.read8(B + O.TR_UI)
  if ui == 0 or m.read8(B + O.TR_ACTIVE) == 0 then return end
  if x.hold or ui == x.hold_at then return end
  m.write8(B + O.TR_UI, 0)
  local text = m.readRange(B + O.TR_TEXT, 0x80)
  x.steps[#x.steps + 1] = { ui = ui, text = text:match("^[^\255]*"), arg = m.read8(B + O.TR_ARG) }
  if ui == TR.END then m.write8(B + O.TR_ACTIVE, 0); return end
  local ans = 0
  local q = x.answers[ui]
  if q and #q > 0 then ans = table.remove(q, 1) end
  local list = party(x)
  if ui == TR.CHECK then
    ans = x.room
  elseif ui == TR.STORE then
    list[#list + 1] = m.readRange(B + O.WILD_A, 100)
    set_party(x, list)
    m.write8(B + O.TR_ARG, TR.IN_PARTY); m.write8(B + O.TR_POS, #list - 1)
  elseif ui == TR.TAKE then
    table.remove(list, m.read8(B + O.TR_POS) + 1)
    set_party(x, list)
  elseif ui == TR.SCENE then
    list[m.read8(B + O.TR_ARG) + 1] = m.readRange(B + O.WILD_A, 100)
    set_party(x, list)
  elseif ui == TR.SAVE then
    x.saves = (x.saves or 0) + 1
    ans = 1
  elseif ui == TR.ADD_ITEM or ui == TR.REMOVE_ITEM then
    local it = m.read16(B + O.TR_ITEM)
    x.bag[it] = (x.bag[it] or 0) + (ui == TR.ADD_ITEM and 1 or -1)
    ans = 1
  end
  m.write16(B + O.TR_ANS, ans)
  m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
end

-- n frames; drop(msg, from) -> true loses a message on the way
local function run(a, b, n, drop)
  for _ = 1, n do
    for _, pr in ipairs({ { a, b }, { b, a } }) do
      local x, y = pr[1], pr[2]
      local msgs = x.out
      x.out = {}
      for _, msg in ipairs(msgs) do if not (drop and drop(msg, x)) then y.t:on_msg(msg) end end
    end
    for _, x in ipairs({ a, b }) do x.t:tick(); stub(x) end
  end
end

local function talk(x) x.m.write8(B + O.TR_ACTIVE, 1); x.m.write8(B + O.TR_TALK, 1) end
local function said(x, s)
  for _, st in ipairs(x.steps) do if (st.ui == TR.SAY or st.ui == TR.SHOW or st.ui == TR.ASK) and st.text == trade.text(s) then return true end end
  return false
end
local function ended(x) return x.steps[#x.steps] and x.steps[#x.steps].ui == TR.END and not x.t:busy() end

local SHINY = mon(0x12345678, 0x1234ABCD, 64, 0, 30) -- a Kadabra from someone else, any state: it must arrive byte for byte
local MINE = mon(0x0BADF00D, 0x00010002, 25, 0, 20)
local THEIRS2 = mon(0x22222222, 0x00030004, 129, 0, 12)

-- The bytes are those of gItems in the Spanish (item 13) and French (item 75) dumps: both letters were left out of the notice
function T.untext_keeps_every_letter_of_the_translated_item_names()
  assert(trade.untext("\xCA\xC9\xBD\xC3\x0E\xC8\xFF") == "POCIÓN")
  assert(trade.untext("\xBB\xCE\xCE\xBB\xCB\xCF\xBF\x00\x2E\xFF") == "ATTAQUE +")
  assert(require("lib.invite").title("HIPERPOCIÓN") == "Hiperpoción")
end

-- gItems[273] of the English, Spanish, German, French and Italian Emerald
function T.untext_reads_the_word_pokeblock_drawn_in_five_pieces()
  local title = require("lib.invite").title
  for code, e in pairs({ BPEE = { "\x55\x56\x57\x58\x59\x00\xBD\xBB\xCD\xBF\xFF\0\0", "Pokéblock Case" },
    BPES = { "\xCE\xCF\xBC\xC9\x00\x55\x56\x57\x58\x59\xCD\xFF\0", "Tubo Pokécubos" },
    BPED = { "\x55\x56\x57\x58\x59\xBC\xC9\xD2\xFF", "Pokériegelbox" },
    BPEF = { "\xBC\xC9\xC3\xCE\xBF\x00\x55\x56\x57\x58\x59\xCD\xFF", "Boite Pokéblocs" },
    BPEI = { "\xCA\xC9\xCC\xCE\xBB\x5E\x5F\x60\x61\x63\xFF", "Portapokémelle" } }) do
    local got = title(trade.untext(e[1], code))
    assert(got == e[2], code .. ": " .. got)
  end
end

function T.text_encodes_the_game_charset()
  assert(trade.text("Hi é!\n...") == "\xC2\xDD\x00\x1B\xAB\xFE\xB0")
  assert(trade.fmt("A %s b", "\xBB\xBC") == "\xBB\x00\xBB\xBC\x00\xD6")
end

function T.cant_give_rules()
  local p = MINE .. mon(5, 6, 1, K.ITEM_ORANGE_MAIL, 10) .. mon(7, 8, 1, 0, 0) .. mon(9, 10, 1, 0, 10, true)
  assert(trade.cant_give(p, 4, 2) == "mail")
  assert(trade.cant_give(p, 4, 1) == nil, "the mail holder can still battle")
  assert(trade.cant_give(MINE .. mon(7, 8, 1, 0, 0), 2, 1) == "last", "the other one fainted")
  assert(trade.cant_give(MINE .. mon(9, 10, 1, 0, 10, true), 2, 2) == nil, "an egg can be given")
  assert(trade.cant_give(MINE .. mon(9, 10, 1, 0, 10, true), 2, 1) == "last", "an egg does not battle")
end

function T.trade_keeps_both_pokemon_exactly()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  talk(a)
  run(a, b, 60)
  assert(ended(a) and ended(b), "both closed")
  assert(party(a)[1] == SHINY:sub(1, 85) .. "\255" .. SHINY:sub(87), "the received one, byte for byte (no mail)")
  assert(party(b)[1] == MINE:sub(1, 85) .. "\255" .. MINE:sub(87))
  assert(next(a.t.committed) == nil and next(b.t.doubts) == nil, "journals closed with tc/tk")
  assert(a.t.last.result == "done" and b.t.last.result == "done" and a.t.last.handover >= 1)
  -- The partner coordinates a joint save once its side is in; both save once, with the same number
  assert(a.saves == 1 and b.saves == 1 and a.t.last.saved and b.t.last.saved, "forced joint save after the trade")
  assert(said(a, "Your partner is saving.\nDON'T TURN OFF THE POWER.") and said(b, "SAVING...\nDON'T TURN OFF THE POWER."))
  local scene
  for _, st in ipairs(a.steps) do if st.ui == TR.SCENE then scene = st end end
  assert(scene and scene.arg == 0)
end

-- The partner's "tk" can arrive while the initiator is still in its scene (an evolution makes it longer): it closes the journal.
-- The partner's joint save then waits for the initiator to finish its scene.
function T.ack_during_the_initiators_scene()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  a.hold_at = TR.SCENE
  talk(a)
  run(a, b, 60)
  assert(next(b.t.doubts) == nil and a.t:busy() and a.m.read8(B + O.TR_UI) == TR.SCENE, "b applied while a is still in the scene")
  assert(next(a.t.committed) == nil, "the tk that came during the scene closed a's journal")
  assert(b.t:busy() and not b.saves, "b's joint save waits for a")
  a.hold_at = nil
  run(a, b, 20)
  assert(ended(a) and ended(b) and a.saves == 1 and b.saves == 1, "then both save")
end

-- FireRed's Quest Log replays the recorded field input on CONTINUE, a talk to the partner included. That talk opens
-- nothing (our script ends at once); once the playback is over, a talk opens the menu again. Emerald has no gQuestLogState.
function T.a_talk_the_quest_log_replays_opens_nothing()
  local was = A.gQuestLogState
  A.gQuestLogState = 0x0203ADFA -- FireRed's (lua/data/bpre/symbols.lua); the fake memory has it as plain RAM
  local ok, err = pcall(function()
    local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 4 } } })
    local b = side({ SHINY, THEIRS2 })
    for _, st in ipairs({ 2, 3 }) do -- QL_STATE_PLAYBACK, QL_STATE_PLAYBACK_LAST
      a.m.write8(A.gQuestLogState, st)
      a.steps = {}
      talk(a); run(a, b, 10)
      assert(ended(a) and #a.steps == 1 and a.t.last.result == "replay", "the replayed talk ends our script at once")
      assert(#b.out == 0 and not b.t:busy(), "and the partner hears nothing")
    end
    a.m.write8(A.gQuestLogState, 1) -- QL_STATE_RECORDING: the player's own talk
    a.steps = {}
    talk(a); run(a, b, 10)
    assert(a.steps[1] and a.steps[1].ui == TR.MENU, "a talk while the Quest Log records opens the menu")
  end)
  A.gQuestLogState = was
  assert(ok, err)
end

-- while the recap plays, nothing of ours may hold the field (the join's "pause" box froze the scene, so the recap
-- looked stuck or was cut by the next press): link and show_text refuse, and the coop retries once it is over.
function T.nothing_holds_the_field_during_the_quest_log_recap()
  local was = A.gQuestLogState
  A.gQuestLogState = 0x0203ADFA
  local ok, err = pcall(function()
    local a = side({ MINE, THEIRS2 })
    for _, st in ipairs({ 2, 3 }) do
      a.m.write8(A.gQuestLogState, st)
      assert(a.t:link("pause") == false and not a.t:busy(), "no pause session in the recap")
      assert(a.t:link("reload") == false and not a.t:busy(), "no reload session in the recap")
      assert(a.t:show_text({ text = "x" }) == false and not a.t:busy(), "no box in the recap")
    end
    a.m.write8(A.gQuestLogState, 0)
    assert(a.t:link("pause") == true and a.t:busy(), "the recap over, the pause session starts")
  end)
  A.gQuestLogState = was
  assert(ok, err)
end

function T.gifts_move_one_pokemon_or_item()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 1 } } })
  local b = side({ SHINY }, { answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(#party(a) == 1 and party(a)[1] == MINE)
  assert(#party(b) == 2 and party(b)[2] == THEIRS2:sub(1, 85) .. "\255" .. THEIRS2:sub(87))
  a = side({ MINE }, { answers = { [TR.MENU] = { 2 }, [TR.BAG] = { 13 } } })
  b = side({ SHINY }, { answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(a.bag[13] == -1 and b.bag[13] == 1, "one Potion moved")
end

function T.refusals_move_nothing()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 1 } } })
  local b = side({ SHINY }, { room = TR.ROOM_BAG })
  talk(a)
  run(a, b, 60)
  assert(#party(a) == 2 and #party(b) == 1 and said(a, "Your partner has no room\nfor it."))
  a = side({ MINE }, { answers = { [TR.MENU] = { 2 }, [TR.BAG] = { 13 } } })
  b = side({ SHINY }, { room = TR.ROOM_PARTY })
  talk(a)
  run(a, b, 60)
  assert(next(a.bag) == nil and next(b.bag) == nil, "full pocket")
  a = side({ MINE }, { answers = { [TR.MENU] = { 2 }, [TR.BAG] = { 265 } } })
  b = side({ SHINY }, { room = 0xF })
  talk(a)
  run(a, b, 60)
  assert(next(a.bag) == nil and next(b.bag) == nil, "important item")
  a = side({ MINE, mon(7, 8, 1, 0, 0) }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 0, 0xFF } } })
  b = side({ SHINY })
  talk(a)
  run(a, b, 60)
  assert(said(a, "That's your last POKéMON\nthat can battle!") and #party(a) == 2 and #b.out == 0 and ended(a))
  a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
  b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 0 } } })
  talk(a)
  run(a, b, 60)
  assert(party(a)[1] == MINE and party(b)[1] == SHINY and ended(a) and ended(b), "the partner said no")
end

-- the shared rule `trades` filters the menu, and a request for a kind that is off is refused
function T.trades_rule_filters_the_menu()
  local a = side({ MINE, THEIRS2 }, { trades = "items", answers = { [TR.MENU] = { 0 }, [TR.BAG] = { 13 } } })
  local b = side({ SHINY }, { trades = "items", answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(a.steps[1].ui == TR.MENU and a.steps[1].arg == 2, "Give item, Cancel")
  assert(a.bag[13] == -1 and b.bag[13] == 1 and ended(a) and ended(b), "the item went over")
  a = side({ MINE }, { trades = "off" })
  b = side({ SHINY }, { trades = "off" })
  talk(a)
  run(a, b, 30)
  assert(said(a, "Trades are turned off.") and #b.steps == 0 and ended(a))
  a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } }) -- an older host's menu
  b = side({ SHINY, THEIRS2 }, { trades = "items" })
  talk(a)
  run(a, b, 60)
  assert(said(a, "That kind of trade is\nturned off.") and party(a)[1] == MINE and party(b)[1] == SHINY and ended(a))
end

-- Two versions of the app keep no checkpoint in common, so a cut between the two saves could not be undone: no trade and no gift,
-- whichever of the two starts it and whichever of the two is the newer one, and the reason is said
function T.no_trade_or_gift_between_two_versions()
  local why = "Your partner has another\nversion. Update both apps."
  for m = 0, 2 do -- trade, a Pokémon, an item: the one who asks knows
    local a = side({ MINE, THEIRS2 }, { other_build = true, answers = { [TR.MENU] = { m }, [TR.PARTY_MENU] = { 0 }, [TR.BAG] = { 13 } } })
    local b = side({ SHINY, THEIRS2 }, { other_build = true, answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
    talk(a)
    run(a, b, 90)
    assert(said(a, why) and ended(a) and #b.steps == 0 and a.t.last.result == "version", "menu row " .. m)
    assert(#party(a) == 2 and #party(b) == 2 and party(a)[1] == MINE and next(a.bag) == nil)
  end
  -- an older app asks and only this one knows the rule
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  local b = side({ SHINY }, { other_build = true })
  talk(a)
  run(a, b, 90)
  assert(ended(a) and #b.steps == 0 and b.told == 1 and #party(a) == 2 and #party(b) == 1, "refused by the one who was asked")
  -- asked again and again: every request has its answer, and the player reads the reason once in a while
  local no = 0
  b.t.send = function(msg) if msg.t == "tn" and msg.why == "version" then no = no + 1 end end
  local ask = { t = "tq", k = "mon", m = pair.hex(MINE), n = "BB" }
  for i = 1, 50 do ask.s = 900 + i; b.t:on_msg(ask) end
  assert(no == 50 and b.told == 1, no .. " answers, " .. b.told .. " notices")
  b.t.frame = b.t.frame + trade.BUILD_NOTE_EVERY
  ask.s = 990; b.t:on_msg(ask)
  assert(b.told == 2, "a later one is told again")
  -- the version comes to be known while the request is out, and the older app has already said yes
  a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  b = side({ SHINY }, { answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, 90, function(msg) if msg.t == "ta" then a.t.peer.other_build = function() return true end end end)
  assert(said(a, why) and ended(a) and ended(b) and #party(a) == 2 and #party(b) == 1 and next(b.t.doubts) == nil)
end

-- What an exchange made before one of the two updated left open is still finished
function T.an_open_exchange_is_finished_after_one_updates()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  local b = side({ SHINY }, { answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, 3000, function(msg) return msg.t == "tc" end)
  assert(#party(a) == 1 and #party(b) == 1 and next(b.t.doubts) ~= nil, "given and not received yet")
  for _, x in ipairs({ a, b }) do x.t.peer.other_build = function() return true end end
  a.t:hello(); b.t:hello()
  run(a, b, 900)
  assert(#party(a) == 1 and #party(b) == 2 and next(b.t.doubts) == nil, "it arrives")
end

function T.busy_partner_and_crossing_requests()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
  talk(a); talk(b)
  run(a, b, 60)
  assert(said(a, "Your partner can't trade\nright now.") and said(b, "Your partner can't trade\nright now."))
  assert(ended(a) and ended(b) and party(a)[1] == MINE and party(b)[1] == SHINY)
end

-- Partner bubbles: a press of A on a partner who is busy answers with what they are doing and sends no request
function T.a_busy_partner_is_answered_with_what_it_does()
  for kind, text in pairs({ battle = "Player 2 is in a battle.", talk = "Player 2 is talking,\nshopping or at a PC.", busy = "Player 2 is in a menu.",
    away = "Player 2 is away\nfor a moment." }) do
    local a = side({ MINE, THEIRS2 }, { busy = kind, answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
    local b = side({ SHINY, THEIRS2 }, {})
    talk(a)
    run(a, b, 60)
    assert(said(a, text), kind .. ": " .. text)
    assert(ended(a) and #a.out == 0 and #b.steps == 0, kind .. ": no menu, no request, the partner hears nothing")
  end
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } }) -- free: the menu, as before
  talk(a)
  run(a, side({ SHINY, THEIRS2 }, {}), 30)
  assert(a.steps[1].ui == TR.MENU, "a free partner gets the usual menu")
end

-- neither game has a joint save yet: both save before the commit, then again after the trade
local function unsaved_pair()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  a.t.peer.unsaved = function() return true end
  return a, b
end
local function first_of(x, ui)
  for i, st in ipairs(x.steps) do if st.ui == ui then return i end end
end

function T.a_first_trade_saves_both_games_before_the_commit()
  local a, b = unsaved_pair()
  talk(a)
  local committed_at
  run(a, b, 120, function(msg) if msg.t == "tc" then committed_at = { a.saves, b.saves } end end)
  assert(ended(a) and ended(b), "both closed")
  assert(committed_at and committed_at[1] == 1 and committed_at[2] == 1, "both saved before the commit")
  assert(a.saves == 2 and b.saves == 2 and first_of(a, TR.SAVE) < first_of(a, TR.SCENE))
  assert(first_of(b, TR.SAVE) < first_of(b, TR.SCENE) and a.t.last.result == "done" and b.t.last.result == "done")
end

function T.no_save_before_the_commit_no_trade()
  local a, b = unsaved_pair()
  talk(a)
  run(a, b, 2000, function(msg) return msg.t == "sr" end) -- the partner's "ready" never arrives
  assert(ended(a) and ended(b), "both closed")
  assert(party(a)[1] == MINE and party(b)[1] == SHINY, "nothing moved")
  assert(next(a.t.committed) == nil and next(b.t.doubts) == nil)
end

function T.an_older_partner_is_not_asked_to_save_first()
  local a, b = unsaved_pair()
  talk(a)
  run(a, b, 120, function(msg) if msg.t == "ta" then msg.js = nil end end)
  assert(ended(a) and a.saves == 1 and b.saves == 1 and a.t.last.result == "done")
end

function T.a_partner_that_started_over_during_the_scene_gets_no_save_ask()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  b.hold_at = TR.SCENE
  talk(a)
  run(a, b, 60)
  b.t:lost() -- coop: the partner's game was loaded again
  b.hold_at = nil
  local asked
  run(a, b, 60, function(msg) if msg.t == "sv" then asked = true end end)
  assert(not asked and (b.saves or 0) == 0 and ended(b), "no joint save with a new life")
end

-- The commit ("tc") is lost: the partner gives up, keeps its doubt and asks; the answer redoes its side
function T.lost_commit_is_redone_on_reconcile()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  talk(a)
  local cut = true
  run(a, b, 2 * trade.REPLY_TIMEOUT + 60, function(msg) return cut and msg.t == "tc" end)
  assert(party(a)[1]:sub(1, 8) == SHINY:sub(1, 8), "the initiator committed")
  assert(party(b)[1] == SHINY and said(b, "Lost touch with your partner.\nIt will finish if it went through."))
  assert(next(b.t.doubts) and next(a.t.committed))
  cut = false
  run(a, b, trade.RECONCILE_EVERY + 60)
  assert(party(b)[1]:sub(1, 8) == MINE:sub(1, 8), "redone after tz -> tc")
  assert(next(b.t.doubts) == nil and next(a.t.committed) == nil)
end

-- The Pokémon to give is Ninjask or its Shedinja, which share the first 8 bytes: made again, or given again, the right one goes
function T.a_trade_made_again_takes_ninjask_or_its_shedinja()
  for _, first in ipairs({ 302, 303 }) do
    for at = 0, 1 do
      local list = { mon(0x0BADF00D, 0x00010002, first, 0, 20), mon(0x0BADF00D, 0x00010002, 605 - first, 0, 20), THEIRS2 }
      local a = side({ SHINY, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
      local b = side(list, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { at } } })
      talk(a)
      local cut = true
      run(a, b, 2 * trade.REPLY_TIMEOUT + 60, function(msg) return cut and msg.t == "tc" end)
      assert(next(b.t.doubts) and pair.same_mon(party(a)[1], list[at + 1]), "the initiator has the one picked")
      cut = false
      run(a, b, trade.RECONCILE_EVERY + 60)
      assert(pair.same_mon(party(b)[at + 1], SHINY) and party(b)[2 - at] == list[2 - at], first .. " first, " .. at .. ": the other one went")
    end
  end
end
function T.owning_ninjask_is_not_owning_its_shedinja()
  local ninjask, shedinja = mon(0x0BADF00D, 0x00010002, 302, 0, 20), mon(0x0BADF00D, 0x00010002, 303, 0, 20)
  local a = side({ ninjask, THEIRS2 }, {})
  assert(a.t:_owns(ninjask) and not a.t:_owns(shedinja))
end

-- I's game stands still (a phone put away) after "tp": P votes, gives up and asks "tz"; the vote and the question reach I
-- together. The "no" it answers is binding: the vote still queued never commits.
function T.the_vote_and_the_question_arrive_together()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 }, [TR.ASK] = { 1 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  talk(a)
  local queued, sent_tp = {}, false
  local function keep(msg, from)
    if msg.t == "tp" then sent_tp = true end
    if from == b and sent_tp then queued[#queued + 1] = msg; return true end
  end
  for _ = 1, 100 do run(a, b, 1, keep); if sent_tp then break end end
  run(a, b, 1, keep) -- "tp" delivered
  assert(sent_tp, "tp went")
  for _ = 1, 2 * trade.REPLY_TIMEOUT + 2 * trade.RECONCILE_EVERY do -- only P's game runs
    for _, msg in ipairs(b.out) do queued[#queued + 1] = msg end
    b.out = {}
    b.t:tick(); stub(b)
  end
  local types = {}
  for _, msg in ipairs(queued) do types[#types + 1] = msg.t end
  assert(table.concat(types, " "):find("tr.-tz"), "queued: " .. table.concat(types, " "))
  for _, msg in ipairs(queued) do a.t:on_msg(msg) end
  run(a, b, 1500)
  assert(party(a)[1] == MINE and party(b)[1] == SHINY, "nothing moved on either side")
  assert(next(a.t.committed) == nil and next(b.t.doubts) == nil, "nothing left open")
end

-- The vote ("tr") is lost: the initiator never commits, tells the partner, and nothing moves
function T.lost_vote_cancels_both()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 1 }, [TR.PARTY_MENU] = { 1 } } })
  local b = side({ SHINY }, { answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, trade.REPLY_TIMEOUT + 60, function(msg) return msg.t == "tr" end)
  assert(#party(a) == 2 and #party(b) == 1 and ended(a) and ended(b))
  assert(next(b.t.doubts) == nil and next(a.t.committed) == nil)
end

-- The partner disconnects while choosing: both cancel, nothing moves; B cancels the wait too
function T.disconnect_and_b_cancel()
  local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
  local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
  talk(a)
  for _ = 1, 30 do if #b.steps == 0 then run(a, b, 1) end end
  assert(b.t:busy() and b.steps[1].ui == TR.CHECK, "the partner is answering")
  a.t:lost(); b.t:lost()
  run(a, b, 60, function() return true end)
  assert(ended(a) and ended(b) and party(a)[1] == MINE and party(b)[1] == SHINY)
  assert(a.t.last.result == "lost" and b.t.last.result == "lost")
  a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
  b = side({ SHINY, THEIRS2 })
  b.hold = true -- the partner does not answer the yes/no: A presses B
  talk(a)
  run(a, b, 20)
  a.m.write8(B + O.TR_CANCEL, 1)
  run(a, b, 5)
  assert(ended(a) and a.t.last.result == "cancel")
  b.hold = false
  b.answers[TR.ASK] = { 1 }
  b.answers[TR.PARTY_MENU] = { 0 }
  run(a, b, 60)
  assert(ended(b) and party(b)[1] == SHINY and party(a)[1] == MINE)
end

-- Only one side notices the silence (one direction of the network is down): it says so, and the other one does not stay waiting
function T.one_sided_loss_tells_the_other()
  for _, who in ipairs({ "a", "b" }) do
    local a = side({ MINE, THEIRS2 }, { answers = { [TR.MENU] = { 0 }, [TR.PARTY_MENU] = { 0 } } })
    local b = side({ SHINY, THEIRS2 }, { answers = { [TR.ASK] = { 1 }, [TR.PARTY_MENU] = { 0 } } })
    if who == "a" then b.hold_at = TR.ASK else a.hold_at = TR.ASK end -- a waits for "ta"; b waits for "tp"
    talk(a)
    run(a, b, 30)
    local x = who == "a" and a or b
    assert(x.t:busy() and (who == "a" and b or a).t:busy(), who .. ": both in the session")
    x.t:lost()
    a.hold_at, b.hold_at = nil, nil -- the one still in the yes/no answers it, then hears the news
    run(a, b, 30)
    assert(ended(x) and not (who == "a" and b or a).t:busy(), who .. " lost it: the other one was told and closed")
    assert(party(a)[1] == MINE and party(b)[1] == SHINY)
  end
end

-- A game loaded from joint save n forgets the journals from save n on (that part never happened in it)
function T.loading_a_save_forgets_later_journals()
  local x = side({ MINE })
  x.t.committed[1], x.t.committed[2] = 2, 3
  x.t.doubts[5], x.t.doubts[6] = { n = 3, state = "orphan" }, { n = 1, state = "orphan" }
  x.t:prune(3)
  assert(x.t.committed[1] == 2 and not x.t.committed[2] and not x.t.doubts[5] and x.t.doubts[6])
end

-- ---- the Final Duel's invitation (menu entry 3 when on offer) ----
local function champ(played, wins, first_double)
  return { played = played, wins = wins or 0, crown = 0, first_double = first_double ~= false }
end

function T.duel_not_offered_off_littleroot_or_before_the_end()
  local a = side({ MINE }, { answers = { [TR.MENU] = { 3 } } })
  talk(a)
  run(a, side({ SHINY }), 20)
  assert(a.steps[1].ui == TR.MENU and a.steps[1].arg == 4 and ended(a) and not a.go, "the trade menu only, entry 3 is Cancel")
end

function T.duel_first_one_is_a_forced_double()
  local a = side({ MINE }, { duel = champ(0), answers = { [TR.MENU] = { 3 } } })
  local b = side({ SHINY }, { duel = champ(4, 2), answers = { [TR.ASK] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(a.steps[1].arg == 5, "Final Duel is on the menu")
  assert(a.go == 2 and b.allow == 2 and ended(a) and ended(b), "nobody chose: a double")
  for _, st in ipairs(a.steps) do assert(st.ui ~= TR.MENU or st.arg == 5, "no format menu for the first duel") end
  assert(a.t.last.kind == "duel" and a.t.last.result == "done" and b.t.last.result == "done")
end

function T.duel_first_one_chosen_when_the_rule_is_off()
  local a = side({ MINE }, { duel = champ(0, 0, false), answers = { [TR.MENU] = { 3, 0 } } })
  local b = side({ SHINY }, { duel = champ(0, 0, false), answers = { [TR.ASK] = { 1 }, [TR.MENU] = { 0 } } })
  talk(a)
  run(a, b, 60)
  assert(a.go == 1 and b.allow == 1, "both picked a single")
end

function T.duel_rematch_both_must_pick_the_same()
  local a = side({ MINE }, { duel = champ(3, 2), answers = { [TR.MENU] = { 3, 1 } } })
  local b = side({ SHINY }, { duel = champ(3, 1), answers = { [TR.ASK] = { 1 }, [TR.MENU] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(a.go == 2 and b.allow == 2, "both picked a double")
  -- the inviter first, the same count on both screens; with equal duels played and no crown in either save, no crown line
  local function counted(x)
    for _, st in ipairs(x.steps) do
      if st.text and st.text:find(trade.text(" 2 - 1 "), 1, true) then return st.text:match("^[^\251]*") end
    end
  end
  assert(counted(a) and counted(a) == counted(b), "both read the same count before the duel")
  a = side({ MINE }, { duel = champ(3, 2), answers = { [TR.MENU] = { 3, 0 } } })
  b = side({ SHINY }, { duel = champ(3, 1), answers = { [TR.ASK] = { 1 }, [TR.MENU] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(not a.go and not b.allow and ended(a) and ended(b), "different picks: no duel")
  assert(said(a, "You chose different battles.\nNo duel this time.") and said(b, "You chose different battles.\nNo duel this time."))
end

-- A rematch with the sender's count fields changed on the way (the inviter's "tq", the partner's "ta")
local function changed_count(t, change)
  local a = side({ MINE }, { duel = champ(3, 2), answers = { [TR.MENU] = { 3, 1 } } })
  local b = side({ SHINY }, { duel = champ(3, 1), answers = { [TR.ASK] = { 1 }, [TR.MENU] = { 1 } } })
  a.duel.crown, b.duel.crown = 1, 2 -- A holds it, and both saves say so
  talk(a)
  run(a, b, 60, function(msg) if msg.t == t then change(msg) end end)
  assert(a.go == 2 and b.allow == 2 and ended(a) and ended(b), "the duel starts all the same")
  local function counted(x)
    for _, st in ipairs(x.steps) do if st.text and st.text:find(trade.text(" - "), 1, true) then return true end end
    return false
  end
  return a, b, counted
end

function T.duel_with_an_app_that_sends_no_count()
  local function old(msg) msg.w, msg.c = nil, nil end
  local a, b, counted = changed_count("tq", old) -- the inviter is the older one: the partner shows the old question
  assert(not counted(b), "no count line for the partner")
  assert(b.crown == 2, "B keeps the crown its save had")
  a, b, counted = changed_count("ta", old) -- the partner is the older one: the inviter shows the old texts
  assert(not counted(a), "no count line for the inviter")
  assert(a.crown == 1, "A keeps the crown its save had")
end

function T.duel_counts_that_cannot_be_true_are_not_shown()
  for _, bad in ipairs({ { w = -1 }, { w = 1 << 40 }, { w = "2" }, { w = 1.5 }, { w = 9 }, { d = -3 }, { d = 1 << 30 } }) do
    for _, t in ipairs({ "tq", "ta" }) do
      local a, b, counted = changed_count(t, function(msg) for k, v in pairs(bad) do msg[k] = v end end)
      assert(not counted(t == "tq" and b or a), t .. " " .. next(bad) .. " " .. tostring(bad[next(bad)]))
    end
  end
end

function T.duel_declined_or_partner_not_able()
  local a = side({ MINE }, { duel = champ(1), answers = { [TR.MENU] = { 3 } } })
  local b = side({ SHINY }, { duel = champ(1), answers = { [TR.ASK] = { 0 } } })
  talk(a)
  run(a, b, 60)
  assert(not a.go and not b.allow and ended(a) and ended(b) and said(a, "The duel was cancelled."), "declined")
  a = side({ MINE }, { duel = champ(1), answers = { [TR.MENU] = { 3 } } })
  b = side({ SHINY })
  talk(a)
  run(a, b, 60)
  assert(not a.go and ended(a) and said(a, "Your partner can't duel\nright now.") and not b.t:busy(), "the partner is not in Littleroot")
  -- and it can be repeated: the same pair accepts the next time
  a = side({ MINE }, { duel = champ(1), answers = { [TR.MENU] = { 3, 1 } } })
  b = side({ SHINY }, { duel = champ(1), answers = { [TR.ASK] = { 1 }, [TR.MENU] = { 1 } } })
  talk(a)
  run(a, b, 60)
  assert(a.go == 2 and b.allow == 2)
end

-- ---- the reunite ----

local function story(me, ch)
  return { view = { me = me, p = { [1] = 34, [2] = 41 } }, f = string.rep(ch, 600), v = string.rep(ch, 1024) }
end

function T.reunite_only_offered_when_the_stories_differ()
  local a = side({ MINE }, { answers = { [TR.MENU] = { 3 } } })
  local b = side({ SHINY })
  talk(a); run(a, b, 30)
  assert(a.steps[1].ui == TR.MENU and a.steps[1].arg == 4 and ended(a) and a.t.last.result == "closed", "no Reunite entry")
  a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 4 } } })
  talk(a); run(a, b, 30)
  assert(a.steps[1].arg == 5 and a.t.last.result == "closed", "Reunite before Cancel")
end

function T.reunite_different_picks_change_nothing()
  local a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 3, 0 } } })
  local b = side({ SHINY }, { reunite = story(2, "b"), answers = { [TR.MENU] = { 1 } } })
  talk(a); run(a, b, 60)
  assert(ended(a) and ended(b) and not a.adopted and not b.adopted)
  assert(a.t.last.kind == "reunite" and a.t.last.result == "differ" and b.t.last.result == "differ")
  assert(said(a, "Player 1: 34%  Player 2: 41%\nWhich story will you continue?"))
  assert(said(a, "You chose: Player 1's story.\nWaiting for Player 2..."))
  assert(said(b, "Player 1 chose: Player 1's story.\nWaiting for you..."))
  assert(said(a, "You chose different stories.\nNothing changes.") and said(b, "You chose different stories.\nNothing changes."))
end

function T.reunite_same_pick_copies_the_chosen_story()
  local a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 3, 0 } } })
  local b = side({ SHINY }, { reunite = story(2, "b"), answers = { [TR.MENU] = { 0 } } })
  talk(a); run(a, b, 60)
  assert(ended(a) and ended(b) and not a.adopted and b.adopted[1] == a.rv.f and b.adopted[2] == a.rv.v, "B adopts A's story")
  assert(a.t.last.result == "given" and b.t.last.result == "adopted")
  assert(said(a, "Player 2 now continues\nyour story.") and said(b, "You now continue\nPlayer 1's story."))
  -- the partner's story, chosen by both: it travels with P's answer
  a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 3, 1 } } })
  b = side({ SHINY }, { reunite = story(2, "b"), answers = { [TR.MENU] = { 1 } } })
  talk(a); run(a, b, 60)
  assert(ended(a) and ended(b) and not b.adopted and a.adopted[1] == b.rv.f, "A adopts B's story")
  assert(a.t.last.result == "adopted" and b.t.last.result == "given")
end

function T.reunite_cancelled_or_partner_not_able()
  local a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 3, 0 } } })
  local b = side({ SHINY }, { reunite = story(2, "b"), answers = { [TR.MENU] = { 2 } } })
  talk(a); run(a, b, 60)
  assert(ended(a) and ended(b) and not a.adopted and not b.adopted and said(a, "The reunite was cancelled.\nNothing changes."))
  a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 3, 0 } } })
  b = side({ SHINY }) -- not in "individual" or no difference seen: busy
  talk(a); run(a, b, 60)
  assert(ended(a) and not b.t:busy() and said(a, "Your partner can't reunite\nright now."))
  -- a story that is not one: never applied
  a = side({ MINE }, { reunite = story(1, "a"), answers = { [TR.MENU] = { 3, 0 } } })
  b = side({ SHINY }, { reunite = story(2, "b"), answers = { [TR.MENU] = { 0 } } })
  a.rv.f = "zz"
  talk(a); run(a, b, 60)
  assert(ended(a) and ended(b) and not b.adopted and b.t.last.result == "invalid")
end

-- A checkpoint is loaded and its number does not say on which side of an exchange it was taken: what the player owns does, and the
-- Pokémon may be in the PC by then. A game that has the exchange must not ask for it again (the Pokémon would be there twice)
function T.a_checkpoint_with_the_pokemon_in_the_pc()
  local storage = require("lib.names")("gPokemonStoragePtr")
  local BASE = 0x02030000
  local got, given, other = mon(0x1111, 0x22, 5), mon(0x3333, 0x44, 6), mon(0x5555, 0x66, 7)
  for _, c in ipairs({ -- which Pokémon the PC holds, and whether the game has the exchange
    { gives = nil, pc = got, has = true }, { gives = nil, pc = nil, has = false }, { gives = nil, pc = given, has = false },
    { gives = true, pc = given, has = false }, { gives = true, pc = nil, has = true },
  }) do
    local a = side({ other })
    a.t.peer.trio = function() return true end
    a.m.write32(storage, BASE)
    if c.pc then for k = 1, 80 do a.m.write8(BASE + 4 + 419 * 80 + k - 1, c.pc:byte(k)) end end -- the last place of the last box
    a.t.made["sid"] = { d = { kind = "mon", gives = c.gives, mon = got, mine = given }, n = 1, at = 1, saved = 1, alone = true }
    a.t:went_back(1)
    local what = string.format("gives %s, in the PC %s", tostring(c.gives), c.pc and c.pc == got and "the one received" or c.pc and "the one given" or "none")
    assert((a.t.made["sid"] ~= nil) == c.has, what)
    assert((a.t.undone["sid"] == nil) == c.has, what)
  end
end

-- A Pokémon received and then given away: a checkpoint of before both does not have it either, and one of between them does
function T.a_checkpoint_before_a_pokemon_came_and_went()
  local first, passed, other = mon(0x1111, 0x22, 5), mon(0x3333, 0x44, 6), mon(0x5555, 0x66, 7)
  for _, c in ipairs({ { { first, other }, false, false }, { { passed, other }, true, false }, { { other }, true, true } }) do
    local a = side(c[1])
    a.t.peer.trio = function() return true end
    a.t.made["came"] = { d = { kind = "mon", mon = passed, mine = first }, n = 2, at = 1, saved = 3 }
    a.t.made["went"] = { d = { kind = "mon", gives = true, mine = passed }, n = 3, at = 2, saved = 4 }
    a.t:went_back(2)
    assert((a.t.made["came"] ~= nil) == c[2] and (a.t.made["went"] ~= nil) == c[3], #c[1] .. " " .. tostring(c[2]) .. " " .. tostring(c[3]))
  end
end

return T
