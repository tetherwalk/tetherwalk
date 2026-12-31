-- SPDX-License-Identifier: GPL-3.0-or-later

-- Two games in two languages (Coop.two_languages): no game text goes over the room, only numbers, and each game reads its own names.
-- Between two games in one language the `bs` and `px` messages are byte for byte the ones of before the flag existed.
local F = require("test.fake")
local Coop = require("lib.coop")
local json = require("lib.json")
local obs = require("lib.obs")
local invite = require("lib.invite")
local trade = require("lib.trade")
local pair = require("lib.pair")
local hud = require("lib.hud")
local watch = require("lib.watch")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local function text(s, n)
  local out = {}
  for i = 1, #s do
    local c = s:byte(i)
    out[#out + 1] = c >= 97 and c <= 122 and 0xD5 + c - 97 or c >= 65 and c <= 90 and 0xBB + c - 65 or 0x00
  end
  out[#out + 1] = 0xFF
  while #out < n do out[#out + 1] = 0xFF end
  return string.char(table.unpack(out))
end

local function put(mem, at, s) for i = 1, #s do mem.write8(at + i - 1, s:byte(i)) end end

-- A game whose own names all end in `l`, so a name that crossed from the other game is told apart
-- `o` varies the party Pokemon: its nickname, its trainer, the language it was named in, its HP; `foe` adds a second battler
local function game(l, o)
  o = o or {}
  local nick, hp = o.nick or "Sparky", o.hp or 20
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local m = env.mem
  put(m, obs.SPECIES_NAMES + 25 * 11, text("Mouse" .. l, 11))
  put(m, obs.TRAINERS + K.GYM_LEADER_1 * obs.TRAINER_SIZE + obs.TRAINER_NAME, text("Boss" .. l, obs.TRAINER_NAME_LEN))
  local at = 0x08900000
  local function pointed(word, pointer) put(m, at, text(word, 24)); m.write32(pointer, at); at = at + 32 end
  pointed("Town" .. l, invite.REGION_ENTRIES + hud.GYM_SECTIONS[K.BADGE_SET][1] * 8 + 4)
  pointed("Cave" .. l, invite.REGION_ENTRIES + 16 * 8 + 4) -- where the party was met
  pointed("Hardy" .. l, obs.NATURE_NAMES + (0x12345678 % obs.NATURES) * 4)
  put(m, obs.TYPE_NAMES + 13 * obs.TYPE_ROW, text("Zap" .. l, obs.TYPE_ROW))
  m.write8(obs.INFO + 25 * obs.INFO_BYTES + obs.INFO_TYPE, 13)
  m.write8(obs.INFO + 25 * obs.INFO_BYTES + obs.INFO_TYPE + 1, 13)
  put(m, A.gItems + 13 * trade.ITEM_NAME + trade.ITEM_NAME_AT, text("Potion" .. l, trade.ITEM_NAME_LEN))
  -- one party Pokemon, nicknamed, holding item 13
  local otid = o.otid or 0x00010002
  local base = string.pack("<I4I4", 0x12345678, otid) .. text(nick, 10) .. string.char(o.lang or 2) .. string.rep("\0", 100 - 19)
  local subs = { G = string.pack("<I2I2I4BBI2", 25, 13, 0, 0, 0, 0), M = string.pack("<BBI2I4I4", 0, 16, 5, 0, 0),
    A = string.rep("\0", 12), E = string.rep("\0", 12) }
  put(m, A.gPlayerParty, pair.mon_pack(base, 0x12345678, otid, subs))
  m.write8(A.gPlayerParty + 19, 2)
  m.write8(A.gPlayerParty + 84, 9); m.write16(A.gPlayerParty + 86, hp); m.write16(A.gPlayerParty + 88, 30)
  m.write8(A.gPlayerPartyCount, 1)
  F.set_flag(env, K.FLAG_SYS_POKEMON_GET)
  put(m, m.read32(A.gSaveBlock2Ptr) + pair.SB2_TRAINER_ID, string.pack("<I4", 0x00010002)) -- the player's own trainer ID
  -- a battle on screen: one battler and a line of text
  put(m, A.gBattleMons, string.pack("<I2", 25))
  m.write16(A.gBattleMons + (K.BM_HP or 0x28), 20); m.write8(A.gBattleMons + (K.BM_LEVEL or 0x2A), 9)
  m.write16(A.gBattleMons + (K.BM_MAXHP or 0x2C), 30)
  put(m, A.gBattleMons + (K.BM_NICK or 0x30), text(nick, 11))
  if o.foe then -- a wild one: the engine puts the ROM's species name there
    local b = A.gBattleMons + (K.BM_BYTES or 0x58)
    put(m, b, string.pack("<I2", 25)); m.write16(b + (K.BM_HP or 0x28), 20); m.write8(b + (K.BM_LEVEL or 0x2A), 9)
    m.write16(b + (K.BM_MAXHP or 0x2C), 30); put(m, b + (K.BM_NICK or 0x30), text("Mouse" .. l, 11))
  end
  put(m, A.gDisplayedStringBattle, text("Wild thing of " .. l, 40))
  return env
end

-- A client that keeps what it would send
local function client(l, two, o)
  local c = Coop.new(game(l, o))
  c.two_languages = two
  local sent = {}
  c.send = function(_, msg) sent[#sent + 1] = json.encode(msg); return true end
  return c, sent
end

-- What a game sends while it fights and the partner asks for everything
local function says(l, two, o, honor)
  local c, sent = client(l, two, o)
  c.honor = honor
  c.bz_sent, c.frame = "battle", watch.POLL * 10
  c:_bs_tick()
  c:_x_obs()
  c:_x_send({ h = true, g = true, s = true, o = true })
  assert(#sent == 2, "bs and px, got " .. #sent)
  return sent[1], sent[2]
end

-- the running game's record: its game code says which language it names Pokemon in
local function with_record(fn)
  return function()
    local rs = require("lib.romselect")
    local keep = rs.current
    rs.current = { gameCode = "BPEE" }
    local ok, err = pcall(fn)
    rs.current = keep
    if not ok then error(err, 0) end
  end
end

local function hears(c, bs, px)
  c:_on_bs(json.decode(bs))
  c:_x_on_px(json.decode(px))
  return c.bs_peer[next(c.bs_peer)], c.x.peer
end

-- As written by the version before two languages: a change here breaks the promise to a pair in one language
local BS = '{"k":"on","m":[{"b":0,"h":20,"l":9,"n":"Sparky","s":25,"x":30}],"t":"bs","tx":["Wild thing of A"]}'
local PX = '{"c":0,"f":0,"g":5,"h":[20,30],"m":"Badge 1: Bossa in Towna","o":{"a":0,"am":{"0":"","16":"Cavea"},"b":0,"d":[],"im":{"13":"Potiona"},'
  .. '"nm":{"25":"Mousea"},"nn":{"21":"Hardya"},"p":[{"g":2,"h":20,"it":13,"l":9,"m":30,"n":"Sparky","nt":21,"pv":305419896,"s":25,"st":0,"ty":[13]}],'
  .. '"t":0,"tn":{"13":"Zapa"},"z":[[16,25,5,0]]},"t":"px"}'

function T.one_language_sends_the_same_bytes_as_before()
  for _, two in ipairs({ "unset", false }) do
    local bs, px = says("A", two ~= "unset" and two or nil)
    assert(bs == BS, bs)
    assert(px == PX, px)
  end
end

function T.one_language_shows_the_partners_own_words()
  local bs, px = says("B")
  local snap, peer = hears(client("A"), bs, px)
  assert(snap.tx[1] == "Wild thing of B", tostring(snap.tx[1]))
  assert(peer.m == "Badge 1: Bossb in Townb", tostring(peer.m))
  assert(peer.o.nm["25"] == "Mouseb" and peer.o.im["13"] == "Potionb", "the partner's names as they came")
end

function T.two_languages_send_no_game_text()
  local bs, px = says("B", true)
  for _, wire in ipairs({ bs, px }) do
    for _, word in ipairs({ "Wild", "thing", "Mouse", "Boss", "Town", "Cave", "Hardy", "Zap", "Potion" }) do
      assert(not wire:lower():find(word:lower(), 1, true), word .. " crossed: " .. wire)
    end
  end
  local b, p = json.decode(bs), json.decode(px)
  assert(b.tx == nil and b.m[1].s == 25 and b.m[1].h == 20 and b.m[1].n == "Sparky", "numbers and the nickname stay: " .. bs)
  assert(p.m == nil and p.mn == 1 and p.g == 5, "the next milestone as a number: " .. px)
  assert(p.o.nm == nil and p.o.am == nil and p.o.tn == nil and p.o.nn == nil and p.o.im == nil, "no name table: " .. px)
  assert(p.o.p[1].s == 25 and p.o.p[1].it == 13 and p.o.p[1].ty[1] == 13)
end

function T.two_languages_read_their_own_names()
  local bs, px = says("B", true)
  local snap, peer = hears(client("A", true), bs, px)
  assert(#snap.tx == 0 and snap.m[1].n == "Sparky")
  assert(peer.m == "Badge 1: Bossa in Towna", tostring(peer.m))
  local o = peer.o
  assert(o.nm["25"] == "Mousea" and o.im["13"] == "Potiona" and o.tn["13"] == "Zapa", "own species, item and type")
  assert(o.nn[tostring(o.p[1].nt)] == "Hardya" and o.am["16"] == "Cavea", "own nature and area")
end

-- the partner's words are not taken either, whatever it sends
function T.two_languages_ignore_words_that_come()
  local c = client("A", true)
  c:_x_on_px({ t = "px", m = "Badge 1: Somebody", o = { p = { { s = 25 } }, z = {}, d = {}, nm = { ["25"] = "Theirs", ["7"] = "Theirs" } } })
  assert(c.x.peer.m == nil, tostring(c.x.peer.m))
  assert(c.x.peer.o.nm["25"] == "Mousea" and c.x.peer.o.nm["7"] == nil)
  for _, step in ipairs({ -1, 11, 1.5, "1" }) do c:_x_on_px({ t = "px", mn = step }) end
  assert(c.x.peer.m == nil, "a number out of range says nothing")
end

-- a name that may be the ROM's own words never leaves; the receiver writes the species' name of its own game
function T.two_languages_send_only_a_name_the_player_chose()
  for _, case in ipairs({ { nick = "MouseB" }, { otid = 0x00099999 }, { lang = 7 } }) do
    case.hp, case.foe = 0, true -- fainted: it is in the graveyard too
    local bs, px = says("B", true, case)
    local b, p = json.decode(bs), json.decode(px)
    assert(#b.m == 2 and b.m[1].n == nil and b.m[2].n == nil, bs)
    assert(p.o.p[1].n == nil and p.o.d[1][4] == "", px)
    for _, wire in ipairs({ bs, px }) do assert(not wire:find("MouseB", 1, true) and not wire:find("Sparky", 1, true), wire) end
    local snap, peer = hears(client("A", true), bs, px)
    assert(snap.m[1].n == "MouseA" and snap.m[2].n == "MouseA", "own species name, as the game writes it: " .. json.encode(snap))
    assert(peer.o.p[1].n == "MouseA" and peer.o.d[1][4] == "MouseA", json.encode(peer.o))
  end
end

function T.two_languages_keep_a_chosen_name_but_never_the_foe_s()
  local bs, px = says("B", true, { hp = 0, foe = true })
  local b, p = json.decode(bs), json.decode(px)
  assert(b.m[1].n == "Sparky" and b.m[2].n == nil, bs)
  assert(p.o.p[1].n == "Sparky" and p.o.d[1][4] == "Sparky", px)
  local snap, peer = hears(client("A", true), bs, px)
  assert(snap.m[1].n == "Sparky" and snap.m[2].n == "MouseA" and peer.o.d[1][4] == "Sparky")
end

function T.no_record_means_no_name()
  local rs = require("lib.romselect")
  rs.current = nil
  local bs = says("B", true)
  assert(json.decode(bs).m[1].n == nil, bs)
end

function T.two_languages_leave_the_honor_list_out()
  local _, px = says("B", true, nil, { "Never use a fallen one" })
  assert(json.decode(px).o.honor == nil and not px:find("fallen one", 1, true), px)
  local c = client("A", true)
  c:_x_on_px({ t = "px", o = { p = {}, honor = { "Theirs" } } })
  assert(c.x.peer.o.honor == nil)
  local _, own = says("B", false, nil, { "Never use a fallen one" })
  assert(json.decode(own).o.honor[1] == "Never use a fallen one", "one language: it travels as before")
end

-- the partner may not have set its flag yet, or be an older or hostile one
function T.a_flagged_receiver_takes_no_lines_and_no_foe_name()
  local bs, px = says("B", false, { foe = true })
  local snap, peer = hears(client("A", true), bs, px)
  assert(#snap.tx == 0 and snap.m[2].n == "MouseA", json.encode(snap))
  assert(peer.m == nil and peer.o.nm["25"] == "Mousea", tostring(peer.m))
end

function T.what_came_in_words_goes_when_the_flag_is_set()
  local bs, px = says("B", false, { nick = "MouseB", hp = 0, foe = true }, { "Theirs" })
  local c = client("A")
  c.send = function() return true end
  hears(c, bs, px)
  c.x.seats[2] = { m = "Words", words = true }
  local rev, watch_rev = c.x.rev, c.watch_rev or 0
  c:set_two_languages(true)
  local snap, peer = c.bs_peer[next(c.bs_peer)], c.x.peer
  assert(#snap.tx == 0 and snap.m[1].n == "MouseA" and snap.m[2].n == "MouseA", json.encode(snap))
  assert(peer.m == nil and peer.o.honor == nil and c.x.seats[2].m == nil)
  assert(peer.o.p[1].n == "MouseA" and peer.o.d[1][4] == "MouseA" and peer.o.nm["25"] == "Mousea", json.encode(peer.o))
  assert(c.x.rev > rev and c.watch_rev > watch_rev, "the views are drawn again")
end

-- the same when the flag was written without the setter: the next message clears what was kept
function T.a_later_message_clears_the_words_kept_from_before()
  local _, px = says("B")
  local c = client("A")
  c:_x_on_px(json.decode(px))
  c.two_languages = true
  c:_x_on_px({ t = "px", g = 5 })
  assert(c.x.peer.m == nil and c.x.peer.o.nm["25"] == "Mousea" and c.x.peer.o.p[1].n == "MouseA", json.encode(c.x.peer))
end

-- this game tells again, without its words, what it had already told with them
function T.setting_the_flag_sends_again()
  local c, sent = client("B", nil, { foe = true })
  c.bz_sent, c.frame = "battle", watch.POLL * 10
  c:_bs_tick(); c:_x_obs(); c:_x_send({ g = true, o = true })
  c:set_two_languages(true)
  c.frame = c.frame + watch.MIN_GAP * watch.POLL
  c:_bs_tick(); c:_x_send({ g = true, o = true })
  assert(#sent == 4 and json.decode(sent[3]).tx == nil and json.decode(sent[4]).mn == 1, table.concat(sent, " "))
end

function T.every_milestone_has_a_number()
  local names = { leader_name = function(_, n) return "L" .. n end, area_name = function() return "" end }
  assert(hud.milestone(0, names) == "Choose a starter" and hud.milestone(3, names) == "Badge 3: L3")
  assert(hud.milestone(9, names) == "The Elite Four" and hud.milestone(10, names) == "The story is done")
  assert(hud.milestone(11, names) == nil and hud.milestone(-1) == nil and hud.milestone(nil) == nil)
end

-- every case runs as a game whose record is known
for name, fn in pairs(T) do
  if name ~= "no_record_means_no_name" then T[name] = with_record(fn) end
end

-- ---- the texts of a caught wild Pokemon sent to the PC ("ct") ----
local mailbox = require("lib.mailbox")
local STORAGE, PC = require("lib.names")("gPokemonStoragePtr"), 0x02029808
local function to_hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local function a_mon(l, nick, species)
  local subs = { G = string.pack("<I2I2I4BBI2", species or 25, 0, 0, 0, 0, 0), A = string.rep("\0", 12), E = string.rep("\0", 12), M = string.rep("\0", 12) }
  return pair.mon_pack(string.pack("<I4I4", 77, 9) .. text(nick or "Mouse" .. l, 10) .. string.rep("\0", 82), 77, 9, subs)
end
-- A game in a pair wild battle: its boxes are called `word` and their number, but box 3, which the player named; `caught` in slot 0
local function catching(l, word, two, caught)
  local env, sent = game(l), {}
  local m = env.mem
  m.write32(STORAGE, PC)
  for i = 1, K.PC_BOXES or 14 do
    put(m, PC + 4 + (K.PC_BOXES or 14) * (K.PC_BOX_MONS or 30) * 80 + (i - 1) * 9, trade.text(i == 3 and "MINE7" or word .. i) .. "\255")
  end
  put(m, A.gEnemyParty, caught)
  local p = pair.new(env, function(msg) sent[#sent + 1] = msg end, {})
  p.state, p.two_languages = "battle", two
  p.o = { wild = true, id = 1, sid = 3, wa = to_hex(caught), wb = to_hex(caught) }
  return p, m, sent
end
local function strings_in(p, m, to, nick, full)
  put(m, mailbox.ADDR + mailbox.OFF.STR1, (trade.text(to) .. string.rep("\255", 10)):sub(1, 10))
  put(m, mailbox.ADDR + mailbox.OFF.STR2, (nick .. string.rep("\255", 11)):sub(1, 11))
  put(m, mailbox.ADDR + mailbox.OFF.STR3, (trade.text(full) .. string.rep("\255", 10)):sub(1, 10))
  p.box:set_u8("CATCH_STR_C", 3); p.box:set_u8("CATCH_READY", 1)
  p:watch_strings()
end
local function field(m, k, n) return (m.readRange(mailbox.ADDR + mailbox.OFF[k], n):match("^[^\255]*")) end

function T.a_catch_sent_to_the_pc_tells_numbers_and_each_game_its_own_words()
  local strings = require("lib.strings")
  local a, ma, sent = catching("A", "CAJA ", true, a_mon("A"))
  strings_in(a, ma, "CAJA 12", text("MouseA", 10):match("^[^\255]*"), "CAJA 1")
  local ct = sent[1]
  assert(ct.t == "ct" and ct.b == 12 and ct.f == 1 and ct.n == 25 and not (ct.str1 or ct.str2 or ct.str3), json.encode(ct))
  for _, two in ipairs({ true, false }) do -- also in a game whose flag is not on yet: the master's battle waits for it
    local b, mb = catching("B", "BOX", two, a_mon("B"))
    b:on_ct(json.decode(json.encode(ct)))
    assert(b.box:u8("CATCH_STR_IN") == 1 and b.box:u8("CATCH_STR_C") == 3)
    assert(field(mb, "STR1", 10) == trade.text(string.format(strings.get("pc.box"), 12)))
    assert(field(mb, "STR3", 10) == trade.text(string.format(strings.get("pc.box"), 1)))
    assert(field(mb, "STR2", 11) == text("MouseB", 10):match("^[^\255]*"))
  end
end

function T.a_catch_sent_to_the_pc_keeps_the_players_own_words()
  local a, ma, sent = catching("A", "CAJA ", true, a_mon("A", "Rex"))
  a.o.wa, a.o.wb = to_hex(a_mon("A")), to_hex(a_mon("B")) -- as it came: nobody had named it
  strings_in(a, ma, "MINE7", text("Rex", 10):match("^[^\255]*"), "BOX9") -- box 9 is called CAJA 9 here: BOX9 is no name of this game's
  local ct = sent[1]
  assert(ct.str1 and ct.str2 and ct.str3 and not (ct.b or ct.f or ct.n), json.encode(ct))
  local b, mb = catching("B", "BOX", true, a_mon("B"))
  b:on_ct(ct)
  assert(field(mb, "STR1", 10) == trade.text("MINE7") and field(mb, "STR2", 11) == text("Rex", 10):match("^[^\255]*"))
end

function T.a_wild_one_made_by_the_other_game_keeps_no_name_of_its_language()
  local a, ma, sent = catching("A", "CAJA ", true, a_mon("B")) -- the master's game named it in its own language
  strings_in(a, ma, "CAJA 2", text("MouseB", 10):match("^[^\255]*"), "CAJA 1")
  assert(sent[1].n == 25 and not sent[1].str2, json.encode(sent[1]))
end

function T.a_nickname_that_is_the_name_of_another_wild_one_stays()
  local a, ma, sent = catching("A", "CAJA ", true, a_mon("A"))
  a.o.wa, a.o.wb = to_hex(a_mon("A")), to_hex(a_mon("A", "Other", 26)) -- a double battle: the other one's name, typed for this one
  strings_in(a, ma, "CAJA 2", text("Other", 10):match("^[^\255]*"), "CAJA 1")
  assert(sent[1].str2 and not sent[1].n, json.encode(sent[1]))
end

function T.in_one_language_the_texts_of_a_catch_go_as_before()
  local a, ma, sent = catching("A", "BOX", nil, a_mon("A"))
  strings_in(a, ma, "BOX2", text("MouseA", 10):match("^[^\255]*"), "BOX1")
  assert(json.encode(sent[1]) == '{"c":3,"s":3,"str1":"bcc9d2a3ffffffffffff","str2":"' .. to_hex(text("MouseA", 11)) .. '","str3":"bcc9d2a2ffffffffffff","t":"ct"}', json.encode(sent[1]))
  -- numbers that cannot be are no text: nothing is written
  local b = catching("B", "BOX", true, a_mon("B"))
  for _, bad in ipairs({ { b = 0 }, { b = 15 }, { b = "2" }, { f = 1.5 } }) do
    local msg = { t = "ct", s = 3, c = 3, b = 2, f = 1, n = 25 }
    for k, v in pairs(bad) do msg[k] = v end
    b:on_ct(msg)
    assert(b.box:u8("CATCH_STR_IN") == 0)
  end
end

-- "Sent to BOX": what this game writes for a box nobody renamed fits the game's own room for it, in every language
function T.the_word_for_a_pc_box_fits()
  local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  for _, l in ipairs({ "en", "es", "fr", "de", "it" }) do
    local w = string.format(dofile(here .. "/../data/text/" .. l .. ".lua")["pc.box"], 14)
    assert(#trade.text(w) <= 8 and trade.untext(trade.text(w)) == w, l .. ": " .. w)
  end
end

return T
