-- SPDX-License-Identifier: GPL-3.0-or-later

-- The OBS view's data (lib/obs.lua): the snapshot of a game, the checks on a partner's, and the trip over the
-- room only when someone asked for it.
local F = require("test.fake")
local Coop = require("lib.coop")
local obs = require("lib.obs")
local pair = require("lib.pair")
local save = require("lib.save")
local syms = require("data.symbols")
local A, K = syms.addr, syms.const
local T = {}

local function text(s, n)
  local out = {}
  for i = 1, #s do
    local c = s:byte(i)
    out[#out + 1] = c >= 97 and 0xD5 + c - 97 or c >= 65 and 0xBB + c - 65 or c >= 48 and 0xA1 + c - 48 or 0x00
  end
  out[#out + 1] = 0xFF
  while #out < n do out[#out + 1] = 0xFF end
  return string.char(table.unpack(out))
end

local function put(mem, at, s) for i = 1, #s do mem.write8(at + i - 1, s:byte(i)) end end

-- A Pokémon of 100 bytes (party) at `at`; box = true writes 80 bytes and the fallen mark
local function mon(mem, at, o)
  local pid, otid = o.pid or 0x12345678, o.otid or 0x00010002
  local base = string.pack("<I4I4", pid, otid) .. text(o.nick or "", 10) .. string.rep("\0", 100 - 18)
  local subs = { G = string.pack("<I2I2I4BBI2", o.species, o.item or 0, 0, 0, 0, 0), M = string.pack("<BBI2I4I4", 0, o.area or 16, o.met or 5, 0, 0),
    A = string.rep("\0", 12), E = string.rep("\0", 12) }
  local packed = pair.mon_pack(base, pid, otid, subs)
  put(mem, at, packed:sub(1, o.box and 80 or 100))
  mem.write8(at + 19, o.egg and 6 or 2)
  mem.write16(at + 30, o.fallen and obs.FALLEN or 0)
  if not o.box then
    mem.write8(at + 84, o.level or 10); mem.write16(at + 86, o.hp or 20); mem.write16(at + 88, o.max or 30)
  end
end

local function names(mem)
  put(mem, obs.SPECIES_NAMES + 12 * 11, text("BUTTERFREE", 11))
  put(mem, obs.SPECIES_NAMES + 25 * 11, text("PIKACHU", 11))
end

local function boot()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  names(env.mem)
  return env
end

function T.snapshot_reads_the_party_the_boxes_and_the_graveyard()
  local env = boot()
  local m = env.mem
  m.write8(A.gPlayerPartyCount, 2)
  mon(m, A.gPlayerParty, { species = 12, nick = "Wing", level = 14, hp = 5, max = 40, area = 17, met = 3 })
  mon(m, A.gPlayerParty + 100, { species = 25, level = 9, hp = 0, max = 22, area = 18, met = 4, pid = 0x00020001, otid = 0x00010002 })
  m.write32(obs.STORAGE_PTR, 0x02010000)
  mon(m, 0x02010000 + 4 + 3 * 80, { species = 12, box = true, fallen = true, nick = "Ash", area = 19, met = 6 })
  mon(m, 0x02010000 + 4 + 4 * 80, { species = 25, box = true, area = 17, met = 7 }) -- a second one met on area 17: not a new link
  F.set_flag(env, K.BADGE1_FLAG)
  F.set_flag(env, K.BADGE1_FLAG + 2)
  local o = obs.new(m, save.new(m))
  local s = o:snapshot()
  assert(#s.p == 2 and s.p[1].s == 12 and s.p[1].l == 14 and s.p[1].h == 5 and s.p[1].m == 40 and s.p[1].n == "Wing", "party")
  assert(s.p[2].h == 0 and s.p[2].n == nil, "no nickname: nothing sent")
  assert(s.b == 5, "badges 1 and 3")
  assert(s.nm["12"] == "Butterfree" and s.nm["25"] == "Pikachu", "species names come from the ROM, in title case")
  -- links: one per area (17, 18, 19), the first found wins (the party before the boxes)
  assert(#s.z == 3, "three areas, got " .. #s.z)
  assert(s.z[1][1] == 17 and s.z[1][2] == 12 and s.z[1][4] == 0)
  assert(s.z[2][1] == 18 and s.z[2][4] == 1, "the party Pokémon at 0 HP is a death")
  assert(s.z[3][1] == 19 and s.z[3][4] == 1, "a marked one in the box too")
  -- graveyard: the party one at 0 HP and the marked one in the box
  assert(#s.d == 2 and s.d[1][1] == 25 and s.d[2][1] == 12 and s.d[2][4] == "Ash", "graveyard")
end

-- The species row's gender ratio, as the ROM keeps it (the byte the data's INFO_GENDER names)
local function ratio(mem, species, r) mem.write8(obs.INFO + species * obs.INFO_BYTES + obs.INFO_GENDER, r) end

function T.snapshot_carries_personality_gender_and_held_item_in_the_party_and_the_graveyard()
  local env = boot()
  local m = env.mem
  ratio(m, 25, 127); ratio(m, 81, 255); ratio(m, 128, 0); ratio(m, 241, 254)
  m.write8(A.gPlayerPartyCount, 6)
  -- pid low byte below the ratio is female, at or above it male; the three fixed cases ignore the personality
  mon(m, A.gPlayerParty, { species = 25, pid = 0x00000010, item = 13 })
  mon(m, A.gPlayerParty + 100, { species = 25, pid = 0xABCD00F0 })
  mon(m, A.gPlayerParty + 200, { species = 81, pid = 0x11111111, item = 0x7F })
  mon(m, A.gPlayerParty + 300, { species = 128, pid = 0x22222222 })
  mon(m, A.gPlayerParty + 400, { species = 241, pid = 0x33333333 })
  mon(m, A.gPlayerParty + 500, { species = 25, pid = 0xFFFFFFFF, egg = true })
  m.write32(obs.STORAGE_PTR, 0x02010000)
  mon(m, 0x02010000 + 4, { species = 25, box = true, fallen = true, nick = "Ash", pid = 0x00000005, item = 20, area = 19 })
  mon(m, 0x02010000 + 4 + 80, { species = 81, box = true, fallen = true, pid = 0x44444444, area = 20 })
  local s = obs.new(m, save.new(m)):snapshot()
  local p = s.p
  assert(p[1].pv == 0x10 and p[1].g == obs.FEMALE and p[1].it == 13, "low byte 16 < 127: female, with its item")
  assert(p[2].pv == 0xABCD00F0 and p[2].g == obs.MALE and p[2].it == nil, "low byte 240 >= 127: male; no item sends nothing")
  assert(p[3].g == obs.GENDERLESS and p[3].it == 0x7F, "ratio 255: genderless")
  assert(p[4].g == obs.MALE and p[5].g == obs.FEMALE, "ratio 0 is always male, 254 always female")
  assert(p[6].pv == 0xFFFFFFFF and p[6].e == 1, "a full 32-bit personality survives")
  local d = {}
  for _, e in ipairs(s.d) do d[e[1]] = e end
  assert(d[25][5] == 5 and d[25][6] == obs.FEMALE and d[25][7] == 20, "graveyard: pid, gender and item after the old four fields")
  assert(d[81][5] == 0x44444444 and d[81][6] == obs.GENDERLESS and d[81][7] == 0, "graveyard: no item is 0")
  assert(d[25][4] == "Ash" and #d[25] == 7, "the old four fields are where they were")
  -- the same data through JSON (the status line) and the partner's checks comes out equal
  local back = obs.valid(require("lib.json").decode(require("lib.json").encode(s)))
  assert(back.p[1].pv == 0x10 and back.p[1].g == 1 and back.p[1].it == 13 and back.d[1][5] == s.d[1][5] and back.d[1][7] == s.d[1][7], "round trip")
end

-- Feed API v1.1: types, nature and the held item's name, from the ROM's own tables
function T.snapshot_carries_types_nature_and_item_name_from_the_rom_tables()
  local env = boot()
  local m = env.mem
  local function info(sp, t1, t2) m.write8(obs.INFO + sp * obs.INFO_BYTES + obs.INFO_TYPE, t1); m.write8(obs.INFO + sp * obs.INFO_BYTES + obs.INFO_TYPE + 1, t2) end
  info(25, 13, 13)   -- Pikachu: Electric twice, one type
  info(12, 6, 2)     -- Butterfree: Bug, Flying
  info(81, 9, 99)    -- two ids no type name stands for
  put(m, obs.TYPE_NAMES + 13 * obs.TYPE_ROW, text("ELECTR", 7))
  put(m, obs.TYPE_NAMES + 6 * obs.TYPE_ROW, text("BUG", 7))
  put(m, obs.TYPE_NAMES + 2 * obs.TYPE_ROW, text("FLYING", 7))
  local at = 0x08700000
  m.write32(obs.NATURE_NAMES + 4 * 4, at)
  put(m, at, text("Bold", 12))
  local trade = require("lib.trade")
  put(m, A.gItems + 13 * trade.ITEM_NAME + trade.ITEM_NAME_AT, text("ORAN BERRY", trade.ITEM_NAME_LEN))
  m.write8(A.gPlayerPartyCount, 3)
  mon(m, A.gPlayerParty, { species = 25, pid = 29, item = 13 })       -- 29 % 25 = 4: Bold
  mon(m, A.gPlayerParty + 100, { species = 12, pid = 25 })            -- nature 0, no item
  mon(m, A.gPlayerParty + 200, { species = 81, pid = 4, egg = true })
  local s = obs.new(m, save.new(m)):snapshot()
  local p = s.p
  assert(#p[1].ty == 1 and p[1].ty[1] == 13 and s.tn["13"] == "Electr", "one type when both are the same, named from the ROM")
  assert(p[2].ty[1] == 6 and p[2].ty[2] == 2 and s.tn["6"] == "Bug" and s.tn["2"] == "Flying", "two types in the species row's order")
  assert(p[3].ty == nil, "no type name stands for those ids: nothing sent")
  assert(p[1].nt == 4 and s.nn["4"] == "Bold", "nature = personality % 25, named from the pointer table")
  assert(p[2].nt == 0 and p[3].nt == nil, "an egg has no nature shown")
  assert(p[1].it == 13 and s.im["13"] == "Oran Berry" and p[2].it == nil, "the item's name is the ROM's, in title case")
  -- the partner's checks keep them and drop what is out of range
  local json = require("lib.json")
  local back = obs.valid(json.decode(json.encode(s)))
  assert(back.p[1].ty[1] == 13 and back.p[1].nt == 4 and back.nn["4"] == "Bold" and back.im["13"] == "Oran Berry" and back.tn["13"] == "Electr", "round trip")
  local bad = json.decode(json.encode(s))
  bad.p[1].nt, bad.p[1].ty = 25, { 18 }
  local b = obs.valid(bad)
  assert(b.p[1].nt == nil and b.p[1].ty == nil, "out-of-range nature and type are dropped")
end

function T.gender_is_left_out_when_the_rom_data_has_no_ratio()
  local env = boot()
  local m = env.mem
  m.write8(A.gPlayerPartyCount, 1)
  mon(m, A.gPlayerParty, { species = 25, pid = 0x10, hp = 0 })
  local keep = obs.INFO_GENDER
  obs.INFO_GENDER = nil
  local s = obs.new(m, save.new(m)):snapshot()
  obs.INFO_GENDER = keep
  assert(s.p[1].g == nil and s.p[1].pv == 0x10, "no ratio: no gender, the rest stays")
  assert(s.d[1][6] == obs.GENDER_UNKNOWN, "the graveyard says unknown, not male")
end

function T.snapshot_has_no_game_without_a_save_and_reads_no_eggs()
  local env = F.rom_env()
  assert(obs.new(env.mem, save.new(env.mem)):snapshot() == nil, "no game loaded")
  local e2 = boot()
  e2.mem.write8(A.gPlayerPartyCount, 1)
  mon(e2.mem, A.gPlayerParty, { species = 12, egg = true })
  local s = obs.new(e2.mem, save.new(e2.mem)):snapshot()
  assert(#s.p == 1 and s.p[1].e == 1 and #s.z == 0, "an egg shows as an egg and links nothing")
end

function T.a_partners_snapshot_is_checked_field_by_field()
  local ok = obs.valid({ p = { { s = 12, l = 14, h = 5, m = 40, n = "Wing\1\2" } }, b = 7, t = 90, a = 16, z = { { 17, 12, 3, 0 } },
    d = { { 25, 4, 18, "X" } }, nm = { ["12"] = "Butterfree" }, am = { ["17"] = "Route 102" } })
  assert(ok.p[1].n == "Wing" and ok.b == 7 and ok.z[1][2] == 12 and ok.nm["12"] == "Butterfree" and ok.am["17"] == "Route 102")
  assert(obs.valid("x") == nil and obs.valid(nil) == nil)
  local bad = obs.valid({ p = { { s = 99999 }, "x", { s = 12, l = 1000, h = -4 } }, b = 9999, z = { { 999, 12 }, { 17 }, "x" },
    d = { { 0 } }, nm = { x = "no", ["5000"] = "too big", ["3"] = 7 } })
  assert(#bad.p == 1 and bad.p[1].l == 0 and bad.p[1].h == 0 and bad.b == 0, "out-of-range numbers become 0")
  assert(#bad.z == 0 and #bad.d == 0 and next(bad.nm) == nil, "bad entries are dropped")
  local many = { p = {}, z = {}, d = {} }
  for i = 1, 200 do many.p[i] = { s = 1 }; many.z[i] = { 1, 1 }; many.d[i] = { 1 } end
  local v = obs.valid(many)
  assert(#v.p == 6 and #v.z == obs.MAX_LINKS and #v.d == obs.MAX_DEAD, "lists are capped")
end

function T.a_partners_personality_gender_and_item_are_each_checked_and_dropped_alone()
  local function one(f) return obs.valid({ p = { f } }).p[1] end
  local good = one({ s = 12, pv = 0xFFFFFFFF, g = 2, it = 1 })
  assert(good.pv == 0xFFFFFFFF and good.g == 2 and good.it == 1, "good fields pass")
  assert(one({ s = 12, pv = 0, g = 0, it = obs.MAX_ITEM }).it == obs.MAX_ITEM, "the last item and personality 0 pass")
  for _, bad in ipairs({ -1, 0x100000000, 1.5, "7", true, {} }) do
    local e = one({ s = 12, l = 5, pv = bad })
    assert(e and e.pv == nil and e.l == 5, "bad pv dropped alone: " .. tostring(bad))
  end
  for _, bad in ipairs({ -1, 3, 1.5, "1", false }) do
    local e = one({ s = 12, l = 5, g = bad })
    assert(e and e.g == nil and e.l == 5, "bad gender dropped alone: " .. tostring(bad))
  end
  for _, bad in ipairs({ -1, 0, obs.MAX_ITEM + 1, 1.5, "13", {} }) do
    local e = one({ s = 12, l = 5, it = bad })
    assert(e and e.it == nil and e.l == 5, "bad item dropped alone: " .. tostring(bad))
  end
  -- the graveyard keeps its four old fields and falls back per new field: pid 0, gender unknown, item 0
  local d = obs.valid({ d = { { 25, 4, 18, "X", 77, 1, 20 }, { 25, 4, 18, "Y", -5, 9, "x" }, { 25, 4, 18, "Z" } } }).d
  assert(d[1][5] == 77 and d[1][6] == 1 and d[1][7] == 20, "good graveyard fields pass")
  assert(d[2][4] == "Y" and d[2][5] == 0 and d[2][6] == obs.GENDER_UNKNOWN and d[2][7] == 0, "bad graveyard fields fall back one by one")
  assert(d[3][4] == "Z" and d[3][5] == 0 and d[3][6] == obs.GENDER_UNKNOWN and d[3][7] == 0, "an old partner without them still reads")
end

-- Two clients in a room; a asks for the OBS view, b does not
local function room()
  local relay = F.relay()
  local seen = {}
  local handle = relay.handle
  relay.handle = function(s, msg) seen[msg.t] = (seen[msg.t] or 0) + 1; return handle(s, msg) end
  local envA, envB = F.rom_env(), F.rom_env()
  F.game_boot(envA, 0, 9, 10, 10, 1, 0)
  F.game_boot(envB, 0, 9, 12, 10, 2, 1)
  names(envA.mem); names(envB.mem)
  envA.mem.write8(A.sGlobalScriptContextStatus, 2)
  envB.mem.write8(A.sGlobalScriptContextStatus, 2)
  envA.socket, envB.socket = relay.socket, relay.socket
  local a, b = Coop.new(envA), Coop.new(envB)
  local w = { relay = relay, a = a, b = b, envA = envA, envB = envB, seen = seen }
  function w.frames(n)
    for _ = 1, n do
      relay.pump(a.sock or { poll = function() end }, b.sock or { poll = function() end })
      a:on_frame(); F.stub_frame(envA)
      b:on_frame(); F.stub_frame(envB)
    end
  end
  assert(a:host("127.0.0.1"))
  w.frames(1)
  assert(b:join(a.room, "127.0.0.1"))
  w.frames(5)
  assert(a.partner_present and b.partner_present)
  return w
end

function T.nothing_is_read_or_sent_until_the_portal_asks()
  local w = room()
  w.envB.mem.write8(A.gPlayerPartyCount, 1)
  mon(w.envB.mem, A.gPlayerParty, { species = 25, level = 7 })
  w.frames(200)
  assert(w.a:x_view() == nil and w.b:x_view() == nil and not w.seen.xw and not w.seen.px, "defaults: silent")
end

function T.the_partners_game_travels_only_to_the_player_whose_view_is_on()
  local w = room()
  w.envA.mem.write8(A.gPlayerPartyCount, 1)
  mon(w.envA.mem, A.gPlayerParty, { species = 12, level = 20 })
  w.envB.mem.write8(A.gPlayerPartyCount, 1)
  mon(w.envB.mem, A.gPlayerParty, { species = 25, level = 7, nick = "Spark" })
  w.a:set_extras({ ob = true })
  w.frames(90)
  local v = w.a:x_view()
  assert(v and v.ob and v.ob.me and v.ob.me.p[1].s == 12, "own game in the status line")
  assert(v.ob.peer and v.ob.peer.p[1].s == 25 and v.ob.peer.p[1].n == "Spark" and v.ob.peer.nm["25"] == "Pikachu", "the partner's game arrived")
  assert(w.b:x_view() == nil, "the partner (OBS off) sees nothing of it")
  -- a change goes through
  w.envB.mem.write16(A.gPlayerParty + 86, 3)
  w.frames(90)
  assert(w.a:x_view().ob.peer.p[1].h == 3, "HP changed")
  -- switch it off: nothing is kept, the partner stops sending
  w.a:set_extras({})
  w.frames(60)
  assert(w.a:x_view() == nil and w.a.x.me_ob == nil, "off again")
  local n = w.seen.px
  w.envB.mem.write16(A.gPlayerParty + 86, 9)
  w.frames(90)
  assert(w.seen.px == n, "no more px once nobody wants the data")
end

function T.the_other_player_streams_too()
  local w = room()
  w.envA.mem.write8(A.gPlayerPartyCount, 1)
  mon(w.envA.mem, A.gPlayerParty, { species = 12, level = 20 })
  w.b:set_extras({ ob = true })
  w.frames(90)
  local v = w.b:x_view()
  assert(v.ob.peer and v.ob.peer.p[1].s == 12, "the host's game arrives at the guest")
end

-- A species icon in the fake ROM: frame bytes 0x11 (colour 1 everywhere), palette 1 of 6 with colour 1 = 0x7C1F
local function icon(mem, sp, gfx)
  mem.write32(obs.ICON_TABLE + sp * 4, gfx)
  for i = 0, obs.ICON_FRAME - 1 do mem.write8(gfx + i, 0x11) end
  mem.write8(obs.ICON_PAL_INDEX + sp, 1)
  mem.write32(obs.ICON_PALETTES + 8, 0x08F41000)
  for i = 0, obs.ICON_PAL - 1 do mem.write8(0x08F41000 + i, 0) end
  mem.write16(0x08F41002, 0x7C1F)
end

function T.icons_come_from_the_rom_once_each_a_few_at_a_time_and_only_to_the_portal()
  local env = boot()
  local m = env.mem
  for i, sp in ipairs({ 12, 25, 41, 258 }) do icon(m, sp, 0x08F40000 + i * 0x400) end
  local o = obs.new(m, save.new(m))
  local h = o:icon(12)
  assert(h and #h == 2 * (obs.ICON_FRAME + obs.ICON_PAL), "frame and palette as hex")
  assert(h:sub(1, 4) == "1111" and h:sub(2 * obs.ICON_FRAME + 1, 2 * obs.ICON_FRAME + 8) == "00001f7c", "the bytes as read")
  assert(o:icon(0) == nil and o:icon(obs.ICON_SPECIES + 1) == nil and o:icon(7) == nil, "no icon outside the table or without a pointer")
  local snap = { p = { { s = 12 }, { s = 25 }, { s = 12 }, { s = 99, e = 1 } }, z = { { 16, 41, 3, 0 } }, d = { { 258, 4, 16, "" } } }
  local a = o:icons(snap)
  local n = 0
  for _ in pairs(a) do n = n + 1 end
  assert(n == obs.ICON_BATCH and a["12"] and a["25"] and a["41"], "the first batch: party first, then the links")
  local b = o:icons(snap)
  assert(b and b["258"] and not b["12"], "the next batch has only the new one")
  assert(o:icons(snap) == nil, "nothing new: nothing sent")
  -- in a room: the icons reach the portal's status line, never the partner
  local w = room()
  icon(w.envA.mem, 12, 0x08F40000)
  w.envA.mem.write8(A.gPlayerPartyCount, 1)
  mon(w.envA.mem, A.gPlayerParty, { species = 12, level = 20 })
  w.b:set_extras({ ob = true })
  w.a:set_extras({ ob = true })
  local got
  for _ = 1, 4 do
    w.frames(30)
    local v = w.a:x_view()
    if v and v.ob and v.ob.ic and v.ob.ic["12"] then got = true end
  end
  assert(got, "the icon went to the portal")
  local vb = w.b:x_view()
  assert(vb.ob.peer and vb.ob.peer.p[1].s == 12 and vb.ob.peer.ic == nil, "the partner gets the snapshot without icons")
end

-- The lives pass through checked, and only as a pair
function T.lives_checked_in_the_partner_snapshot()
  local v = obs.valid({ lives = 4, lives_max = 20 })
  assert(v.lives == 4 and v.lives_max == 20)
  for _, bad in ipairs({ { lives = 4 }, { lives = 21, lives_max = 20 }, { lives = -1, lives_max = 5 }, { lives = "x", lives_max = 5 },
      { lives = 0, lives_max = 0 } }) do
    local w = obs.valid(bad)
    assert(w.lives == nil and w.lives_max == nil)
  end
end

-- The "modified" flag and the honor checklist of the partner's snapshot
function T.modified_and_honor_checked_in_the_partner_snapshot()
  local v = obs.valid({ modified = 1, honor = { "Never use a fallen Pokemon", 5, "", "Second line" } })
  assert(v.modified == 1 and #v.honor == 2 and v.honor[2] == "Second line", "numbers and empty lines are dropped")
  local w = obs.valid({ modified = 2, honor = "text" })
  assert(w.modified == nil and w.honor == nil)
  local many = {}
  for i = 1, 30 do many[i] = ("x"):rep(300) end
  local m = obs.valid({ honor = many })
  assert(#m.honor == 12 and #m.honor[1] == 140)
  local cut = obs.valid({ honor = { ("a"):rep(139) .. "ñ" } }).honor[1]
  assert(utf8.len(cut) == 139, "a line is not cut inside a letter")
  assert(obs.valid_honor({}) == nil)
end

-- The pixel assets (O:assets) read from the ROM's own tables, one piece per call, glyphs first
function T.unlz_unpacks_a_bios_lz77_stream_and_refuses_a_bad_one()
  -- 4 literals then a back-reference of 4 bytes at distance 4: "abcdabcd"
  local s = "\x10\x08\x00\x00" .. "\x08" .. "abcd" .. "\x10\x03"
  assert(obs.unlz(s, 8) == "abcdabcd")
  assert(obs.unlz(s, 9) == nil, "a wrong length")
  assert(obs.unlz("\x11" .. s:sub(2), 8) == nil, "not type 0x10")
  assert(obs.unlz(s:sub(1, 7), 8) == nil, "runs out")
end

function T.assets_come_in_pieces_glyphs_first_and_only_from_the_rom()
  local env = boot()
  local m = env.mem
  local o = obs.new(m, save.new(m))
  for code = 0, 0xFF do m.write8(obs.FONT_WIDTHS + code, 0) end
  local A_CODE = 0xBB
  m.write8(obs.FONT_WIDTHS + A_CODE, 6)
  for i = 0, 63 do m.write8(obs.FONT_GLYPHS + A_CODE * 64 + i, i) end
  local first = o:assets()
  assert(first and first.f and #first.f >= 1, "the glyphs go first")
  local found, n, piece = nil, 0, first
  while piece do
    n = n + 1
    assert(n < 50, "it ends")
    for _, g in ipairs(piece.f or {}) do if g[1] == "A" then found = g end end
    piece = o:assets()
  end
  assert(found and found[2] == 6 and #found[3] == 128, "A: width 6 and 64 bytes of hex")
  assert(found[3]:sub(1, 8) == "00010203")
  assert(o:assets() == nil, "everything was sent once")
end

return T
