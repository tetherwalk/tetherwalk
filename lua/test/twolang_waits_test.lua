-- SPDX-License-Identifier: GPL-3.0-or-later

-- The shared waits of two games in two languages (S:set_languages): the same scripts at other addresses, the same message in another
-- number of pages. Each reads its pages alone; the end of a message, a menu and a join wait for everybody.
local F = require("test.fake")
local screen = require("lib.screen")
local scriptpos = require("lib.scriptpos")
local Coop = require("lib.coop")
local A = screen.A
local T = {}

local REF = 0x08160000
-- Two languages of one game: the reference, and one whose scripts moved by two different amounts. REF + 0xF00 is in neither
local function english() return scriptpos.open({ id = "en", ref = "en", { REF, REF, 0xE00 } }) end
local function spanish() return scriptpos.open({ id = "es", ref = "en", { REF, REF + 0x1C2, 0x300 }, { REF + 0x300, REF + 0x4D6, 0xB00 } }) end
local UNKNOWN = REF + 0xF00

local TASK = A.gTasks + 3 * 0x28
local function printer(m, state) m.write8(A.printer0 + 0x1B, state and 1 or 0); m.write8(A.printer0 + 0x1C, state or 0) end

-- One player's game: `steps` is the script both run, `lang` this game's column in each step's pages
local function player(steps, lang, pos, press)
  local m = F.mem()
  m.write32(A.gMain + 4, A.CB2_Overworld)
  m.write8(A.ctx_status, 2)
  local s = screen.new(m)
  s.shared, s.mode = true, "either"
  s:set_languages(true, pos)
  return { m = m, s = s, steps = steps, lang = lang, pos = pos, press = press, at = 0, keys = {} }
end

-- The game shows what it waits for: a page of the step's message, then its end (a press) or a yes/no
local function show(p)
  local m, step = p.m, p.steps[p.at]
  local own = p.pos:from_ref(step.at) or step.at
  m.write8(TASK + 4, 0); m.write8(A.ctx + 1, 1); m.write8(A.ctx_status, 0)
  m.write32(A.ctx + 8, own)
  m.write8(A.ctx, step.from and 1 or 0)
  if step.from then m.write32(A.ctx + 0xC, p.pos:from_ref(step.from)) end
  m.write32(A.ctx + 0x64, 0x08400000 + p.lang * 0x5000 + p.at * 0x40) -- the message: another address in each language
  if p.page <= step[p.lang] then printer(m, 2); return end
  printer(m, nil)
  if step.kind == "yesno" then
    m.write32(TASK, A.Task_HandleYesNoInput); m.write8(TASK + 4, 1)
    m.write16(TASK + 8, 0); m.write16(TASK + 10, 0); m.write16(TASK + 12, 5)
    m.write8(A.ctx_status, 1)
  else
    m.write8(A.ctx + 1, 2); m.write32(A.ctx + 4, A.WaitForAorBPress)
  end
end

local function hear(s, m, frame, from, three)
  local seat = three and from - 1 or nil
  if m.t == "tb" then s:on_tb(m.k, m.r, frame, m.n, seat)
  elseif m.t == "td" then s:on_td(m.k, seat) end
end

-- Plays `steps` in N games. press[i](n) = frames game i takes over its n-th press. `cut` = { from, to }: the line is down, nothing
-- arrives and nobody is together. Nobody may leave a shared wait before every press for it, and nobody may stay for ever.
local function play(name, steps, langs, press, cut, late, mixed)
  local N, g, wire, pressed, seen = #langs, {}, {}, {}, {}
  for i = 1, N do
    local p = player(steps, langs[i], langs[i] == 1 and english() or spanish(), press[i])
    p.s.host, p.s.mixed = i == 1, mixed
    if mixed then -- two genders: the first player a boy, the others girls
      p.m.write32(A.gSaveBlock2Ptr, 0x02024000); p.m.write8(0x02024000 + 8, i == 1 and 0 or 1)
      p.s.peer_genders = i == 1 and { 1, 1 } or { 0 }
    end
    if N == 3 then
      p.s.seat, p.s.need = i - 1, {}
      for j = 0, 2 do if j ~= i - 1 then p.s.need[#p.s.need + 1] = j end end
    end
    p.n, p.page, p.starts = 0, 1, late and late[i] or 1
    g[i] = p
  end
  for n = 1, #steps do pressed[n] = {} end
  local frame, left = 0, N
  local function due(p) p.n = p.n + 1; return frame + p.press(p.n) end
  while left > 0 do
    frame = frame + 1
    assert(frame < 200000, name .. ": locked")
    local down = cut and frame >= cut[1] and frame <= cut[2]
    for j = #wire, 1, -1 do
      local w = wire[j]
      if w.at <= frame then
        table.remove(wire, j)
        if not down then hear(g[w.to].s, w.m, frame, w.from, N == 3) end
      end
    end
    for i = 1, N do
      local p = g[i]
      if frame == p.starts then p.at, p.due = 1, due(p); show(p) end
      if p.at >= 1 and not p.over then
        local ending, took = p.page > steps[p.at][p.lang], false
        p.s:filter(0)
        if frame >= p.due and (not ending or not p.waits) then
          if ending then pressed[p.at][i], p.waits = true, true end
          took = p.s:filter(1) == 1
          if not ending then assert(took == false or down, name .. ": a page held back"); took = true else took = not took end
          if ending and p.s.mine then took = false end
        end
        local out = p.s:scene_tick(frame, not down)
        local th = p.s:speed_msg()
        assert(th == nil, name .. ": text speed was sent")
        if p.s.last and ending then p.keys[p.at] = p.s.last.key end
        if out then
          assert(out.t == "tb" or out.t == "td", name .. ": sent " .. out.t)
          local k = type(out.k) == "table" and out.k[1] or out.k
          assert(k:match("^816%x+[%.:]"), name .. ": a key that is not the reference's place: " .. k)
          seen[k] = true
          for to = 1, N do if to ~= i and not down then table.insert(wire, 1, { m = out, to = to, from = i, at = frame + 8 }) end end
        end
        if p.s:take_inject() ~= 0 then
          assert(ending, name .. ": a page was turned by somebody else")
          took = true
        end
        if took then
          if ending and not cut then
            for j = 1, N do assert(pressed[p.at][j], string.format("%s: player %d left wait %d before %d pressed", name, i, p.at, j)) end
          end
          -- the box closes, the script goes on
          printer(p.m, nil); p.m.write8(TASK + 4, 0); p.m.write8(A.ctx + 1, 1); p.m.write8(A.ctx_status, 0)
          p.m.write32(A.ctx + 8, p.pos:from_ref(REF + 0x10)); p.s:scene_tick(frame, not down)
          if ending then p.at, p.page, p.waits = p.at + 1, 1, nil else p.page = p.page + 1 end
          if p.at > #steps then
            p.over, left = true, left - 1
            p.m.write8(A.ctx_status, 2); p.s:scene_tick(frame, not down)
            for j = 1, N do if j ~= i then g[j].s:on_te(frame, N == 3 and i - 1 or nil) end end
          else p.due = due(p); show(p) end
        end
      end
    end
  end
  return g, seen
end

-- pages of each message in the two languages; the third one comes back to the first one's place (a loop)
local STORY = {
  { at = REF + 0x100, 1, 3 }, { at = REF + 0x140, 4, 2, kind = "yesno" }, { at = REF + 0x100, 2, 2 },
  { at = REF + 0x400, 0, 1, from = REF + 0x200 }, { at = REF + 0x440, 2, 0, kind = "yesno", from = REF + 0x380 }, { at = REF + 0x500, 1, 5 },
}
local function every(n) return function() return n end end

local function same_keys(g, name)
  for i = 2, #g do
    for n = 1, #g[1].keys do assert(g[1].keys[n] and g[1].keys[n] == g[i].keys[n], name .. ": wait " .. n .. " has two names") end
  end
end

function T.a_message_of_other_pages_ends_for_both_at_once()
  for name, press in pairs({ alike = { every(20), every(20) }, slow_guest = { every(12), every(700) }, slow_host = { every(1500), every(9) } }) do
    same_keys(play(name, STORY, { 1, 2 }, press), name)
  end
end

function T.any_reading_speed_ends_every_message_together()
  local rnd = 11
  local function rand(n) rnd = (rnd * 1103515245 + 12345) & 0x7FFFFFFF; return (rnd >> 8) % n end
  for run = 1, 60 do
    local langs = run % 2 == 0 and { 1, 2 } or run % 3 == 0 and { 2, 1, 2 } or { 1, 2, 2 }
    local press = {}
    for i = 1, #langs do press[i] = function() return 5 + rand(rand(3) == 0 and 2500 or 80) end end
    same_keys(play("run " .. run, STORY, langs, press), "run " .. run)
  end
end

function T.three_players_in_two_languages()
  same_keys(play("one slow", STORY, { 1, 2, 1 }, { every(15), every(900), every(30) }), "one slow")
end

-- FireRed's mixed siblings: the name is the place and the count of the shared waits so far; pages, of another number, do not count
function T.mixed_siblings_count_no_pages()
  local g = play("mixed", STORY, { 1, 2 }, { every(20), every(90) }, nil, nil, true)
  assert(g[1].s.kmix and g[2].s.kmix, "keyed as mixed")
  same_keys(g, "mixed")
  -- three: two of one gender and one of the other, two languages among them
  g = play("mixed three", STORY, { 1, 2, 1 }, { every(20), every(90), every(45) }, nil, nil, true)
  assert(g[1].s.kmix and g[2].s.kmix and g[3].s.kmix)
  same_keys(g, "mixed three")
end

-- The scene starts here only after this game's own warp
function T.a_game_that_enters_the_scene_later_is_waited_for()
  same_keys(play("late", STORY, { 1, 2 }, { every(15), every(15) }, nil, { 1, 400 }), "late")
end

-- The line goes in the middle of a page, of an end or of a menu: nobody stays there, whatever was lost
function T.a_cut_anywhere_never_leaves_a_player_waiting()
  for from = 5, 420, 5 do
    for _, long in ipairs({ 3, 60, 100000 }) do
      play("cut at " .. from .. " for " .. long, STORY, { 1, 2 }, { every(18), every(31) }, { from, from + long })
    end
  end
end

-- the game waits at the end of a message at `at` (its own address), page = one of its pages instead
local function waits(s, m, at, page, from)
  m.write8(A.ctx_status, 0); m.write32(A.ctx + 8, at); printer(m, page and 2 or nil)
  m.write8(A.ctx, from and 1 or 0)
  if from then m.write32(A.ctx + 0xC, from) end
  m.write8(A.ctx + 1, page and 1 or 2); m.write32(A.ctx + 4, page and 0 or A.WaitForAorBPress)
  return s
end
local function one(pos)
  local p = player({}, 1, pos, nil)
  return p.s, p.m
end

function T.an_unknown_place_is_read_alone_and_never_told()
  local s, m = one(english())
  waits(s, m, UNKNOWN)
  s:scene_tick(1, true)
  assert(s.last.apart and not s:_both_wait(s.last))
  s:filter(0)
  assert(s:filter(1) == 0, "the press goes to the game")
  assert(s:scene_tick(2, true) == nil)
  waits(s, m, REF + 0x20)
  assert(s:scene_tick(3, true) == nil, "leaving it tells nothing")
  -- a known place called from an unknown one keeps its name
  waits(s, m, REF + 0x20, nil, UNKNOWN)
  s:scene_tick(4, true)
  assert(s.last.key:find("^8160020%.%?:box:0"), s.last.key)
  -- a ROM with no table: all of it is unknown
  local n, nm = one(nil)
  n.pos = nil
  waits(n, nm, REF + 0x20)
  n:scene_tick(1, true)
  assert(n.last.apart)
end

-- An own menu is answered alone in each game, by its own address; the join has one name in both
function T.an_own_menu_and_its_join_across_two_languages()
  local menu, join = REF + 0x320, REF + 0x360
  local a, ma = one(english())
  local b, mb = one(spanish())
  local en, es = english(), spanish()
  local keep = {}
  for _, pos in ipairs({ en, es }) do
    local k = pos:from_ref(menu)
    keep[k] = true
    screen.OWN[k] = { join = pos:from_ref(join), wait = pos:from_ref(join) }
  end
  local function run()
    for _, g in ipairs({ { a, ma, en }, { b, mb, es } }) do
      local s, m, pos = g[1], g[2], g[3]
      m.write8(A.ctx_status, 1); m.write32(A.ctx + 8, pos:from_ref(menu))
      m.write32(TASK, A.Task_HandleYesNoInput); m.write8(TASK + 4, 1); m.write16(TASK + 12, 5)
      s:scene_tick(1, true)
      assert(s.last.own and s.last.kind == "yesno")
      m.write8(TASK + 4, 0); m.write8(A.ctx_status, 0)
      assert(s:scene_tick(2, true) == nil, "the answer is nobody else's")
      waits(s, m, pos:from_ref(REF + 0x340)); assert(s:scene_tick(3, true) == nil)
      assert(s.last.private, "the way of its own")
      waits(s, m, pos:from_ref(join), true); assert(s:scene_tick(4, true) == nil)
      assert(s.last.apart and not s.last.join, "a page of the join's message")
      waits(s, m, pos:from_ref(join)); assert(s:scene_tick(5, true) == nil)
      assert(s.last.join and s:_both_wait(s.last))
    end
    assert(a.last.key == b.last.key, a.last.key .. " / " .. b.last.key)
  end
  local ok, err = xpcall(run, debug.traceback)
  for k in pairs(keep) do screen.OWN[k] = nil end
  assert(ok, err)
end

-- ---- the picks in the field (Oak's lab, the Dojo, the fossils) across two languages -----------------------------------------
-- A group's number in the step barrier is made from a script's address, which is another one in each language. Each game
-- below is a whole copy of the client routed to its own ROM's data, as the two processes are.
local function copies(fn)
  local function ours(k) return k:match("^lib%.") or k:match("^data%.") or k:match("^test%.") end
  local function take()
    local t = {}
    for k, v in pairs(package.loaded) do if ours(k) then t[k] = v end end
    for k in pairs(t) do package.loaded[k] = nil end
    return t
  end
  local before, cur, relay = take(), nil, nil
  local game = {}
  function game.enter(u)
    if cur == u then return end
    if cur then cur.rs.unroute(); cur.mods = take() end
    cur = u
    for k, v in pairs(u.mods or {}) do package.loaded[k] = v end
    if u.rs then u.rs.route(u.rec) end
  end
  function game.new(id, seat)
    if cur then cur.rs.unroute(); cur.mods = take() end
    local u = { id = id }
    cur = u
    for _, r in ipairs(require("data.roms")) do if r.id == id then u.rec = r end end
    package.loaded["data.roms"] = nil
    u.rs = require("lib.romselect")
    u.rs.route(u.rec); u.rs.current, u.rs.modified = u.rec, false
    u.syms = require("data.symbols")
    u.C, u.mailbox, u.pos = require("lib.coop.common"), require("lib.mailbox"), require("lib.scriptpos").current()
    local fake, client = require("test.fake"), require("lib.coop")
    u.F, relay = fake, relay or (game.seats == 3 and fake.trio_relay or fake.relay)()
    local env = fake.rom_env()
    fake.game_boot(env, 4, 3, 9 + seat, 10, 1, (seat - 1) % 2)
    env.mem.write8(u.syms.addr.sGlobalScriptContextStatus, 2)
    env.socket, env.tr_auto = relay.socket, true
    local c = client.new(env)
    c.rom_crc, c.build_key = string.format("%08x", u.rec.crc32), "build of " .. id
    u.sent = {} -- the "zu"s this game sent: their numbers
    local send = c.send
    c.send = function(self, m) if m.t == "zu" then u.sent[#u.sent + 1] = m.s end return send(self, m) end
    c:set_own_language(true)
    u.env, u.c = env, c
    return u
  end
  function game.room(ids)
    relay, game.seats = nil, #ids
    local all = {}
    local function frames(n)
      for _ = 1, n do
        for _, u in ipairs(all) do
          game.enter(u)
          if u.c.sock then relay.pump(u.c.sock) end
          u.c:on_frame(); u.F.stub_frame(u.env)
        end
      end
    end
    for i, id in ipairs(ids) do
      all[i] = game.new(id, i)
      if i == 1 then assert(all[1].c:host("127.0.0.1", nil, #ids == 3 and 3 or nil)) else assert(all[i].c:join(all[1].c.room, "127.0.0.1")) end
      frames(8)
    end
    frames(60)
    return all, frames
  end
  local ok, err = xpcall(fn, debug.traceback, game)
  if cur then cur.rs.unroute() end
  take()
  for k, v in pairs(before) do package.loaded[k] = v end
  assert(ok, err)
end

-- This game's script reaches the point where its group parks, and stands on the stand-in there
local function park(game, u, k)
  game.enter(u)
  local group, m, ctx = u.syms.picks[k], u.env.mem, u.syms.addr.sGlobalScriptContext
  local range = u.c:_park_ranges(k, group)[1]
  u.c:_pst(k).claims[u.c:_ckey()] = 1 -- (the fossils park only after this player's own yes)
  m.write8(ctx + 1, 2); m.write32(ctx + 8, range[1]); m.write8(u.syms.addr.sGlobalScriptContextStatus, 0)
end

local function settle(game, u, k)
  game.enter(u)
  local p, m = u.c:_pst(k).ppark, u.env.mem
  if p and not p.done then
    m.write32(u.syms.addr.sGlobalScriptContext + 8, p.stand + 1); m.write8(u.syms.addr.sGlobalScriptContextStatus, 1)
  end
end

local function parked(game, u, k)
  game.enter(u)
  local p = u.c:_pst(k).ppark
  assert(p, u.id .. ": group " .. k .. " never parked")
  return not p.done
end

-- every player reaches the point of group k in turn: nobody goes on before the last one, then everybody does
local function all_park(game, ids, k, two)
  local all, frames = game.room(ids)
  for _, u in ipairs(all) do
    game.enter(u)
    assert((u.c.two_languages == true) == two, u.id .. ": the mode")
  end
  for i, u in ipairs(all) do
    park(game, u, k); frames(1); settle(game, u, k); frames(60)
    for j = 1, i < #all and i or 0 do
      assert(parked(game, all[j], k), "group " .. k .. ": " .. all[j].id .. " went on before " .. ids[#ids] .. " was there")
    end
  end
  frames(120)
  for _, u in ipairs(all) do
    assert(not parked(game, u, k), "group " .. k .. ": " .. u.id .. " still waits with everybody there")
  end
  return all
end

function T.two_languages_pass_every_pick_in_the_field()
  copies(function(game)
    for k = 1, 3 do all_park(game, { "bpre", "bprs" }, k, true) end
  end)
end

function T.three_players_pass_every_pick_in_the_field()
  copies(function(game)
    for k = 1, 3 do all_park(game, { "bpre", "bprs", "bprf" }, k, true) end
  end)
end

-- A partner who closed the pick earlier is not parked: only its answer releases the one who parks later
function T.a_pick_closed_earlier_answers_in_two_languages()
  copies(function(game)
    for _, k in ipairs({ 2, 3 }) do
      local all, frames = game.room({ "bpre", "bprs" })
      local a, b = all[1], all[2]
      game.enter(b)
      b.c.save:write_flag(b.syms.picks[k].done_flag, 1)
      park(game, a, k); frames(1); settle(game, a, k); frames(700)
      assert(not parked(game, a, k), "group " .. k .. ": the one who parked later still waits")
    end
  end)
end

function T.one_language_keeps_the_number_of_a_pick()
  copies(function(game)
    local all = all_park(game, { "bpre", "bpre" }, 2, false)
    assert(all[1].sent[1] == all[1].C.PICK_SID[2], "one language: the number is the ROM's own, as before")
  end)
end

-- Every listed ROM with a position table gives each of its groups the number the reference has for it
function T.every_pick_has_one_number_in_every_language()
  copies(function(game)
    local n = 0
    for _, ref in ipairs({ { "bpre", "bpre1", "bprs", "bprf", "bprd", "bpri" }, { "bpge", "bpge1", "bpgs", "bpgf", "bpgd", "bpgi" } }) do
      local first = game.new(ref[1], 1)
      for _, id in ipairs(ref) do
        local u = game.new(id, 1)
        assert(#u.C.PICK_SID == 3 and u.pos, id)
        for k = 1, 3 do
          assert(u.pos:to_ref(u.C.PICK_SID[k]) == first.C.PICK_SID[k], id .. ": group " .. k)
          n = n + 1
        end
      end
    end
    assert(n == 36, n)
  end)
end

-- One language: the names are the ones of before, message and all, also after two languages were on
function T.one_language_keeps_the_names_of_before()
  local function key(turn)
    local s, m = one(english())
    s:set_languages(false)
    if turn then s:set_languages(true, english()); s:set_languages(false) end
    m.write32(A.ctx + 0x64, 0x08412345)
    waits(s, m, REF + 0x20, true, REF + 0x80)
    s:scene_tick(1, true)
    assert(not s.last.apart and not s:_both_wait(s.last))
    return s.last.key
  end
  assert(key() == "8160020.8160080.8412345:box:0", key())
  assert(key(true) == key())
end

-- What a new game's intro waits for is each player's alone, also its steps with no box
function T.the_intro_is_read_alone()
  local s, m = one(english())
  s.stage = 5
  m.write32(A.gMain + 4, (screen.I.speech or {}).cb2 or A.CB2_Overworld)
  for f, step in pairs(s.press) do
    m.write32(TASK, f); m.write8(TASK + 4, 1)
    if step.state then m.write8(A.gMain + step.state, step.value) end
    printer(m, nil)
    local w = s:_wait()
    assert(w == nil or w.apart)
  end
end

-- The real tables: every own menu and join of the family's languages is a place the reference knows, and the same one
function T.the_familys_own_menus_have_a_name_in_every_language()
  local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local n = 0
  for ref, ids in pairs({ bpre = { "bpre", "bpre1", "bprs", "bprf", "bprd", "bpri" }, bpge = { "bpge", "bpge1", "bpgs", "bpgf", "bpgd", "bpgi" } }) do
    for _, id in ipairs(ids) do
      local dir = here .. "/../data/" .. id .. "/"
      local f = io.open(dir .. "scriptranges.lua")
      if f then
        f:close()
        local pos, menus = scriptpos.open(dofile(dir .. "scriptranges.lua")), dofile(dir .. "menus.lua")
        local base = dofile(here .. "/../data/" .. pos.ref .. "/menus.lua")
        for at, e in pairs(menus) do
          local r = pos:to_ref(at)
          assert(r and base[r], string.format("%s: the own menu at %x is not one of %s", id, at, pos.ref))
          local wait = e.wait ~= 0 and pos:to_ref(e.wait) or 0
          assert(wait == base[r].wait, string.format("%s: the join of the menu at %x", id, at))
          n = n + 1
        end
      end
    end
  end
  assert(n > 100, "tables read: " .. n)
end

--- Lostelle's corner, on the real tables of English and Spanish FireRed: the yes/no about an entry's rules is each player's own, "yes"
--- reads one box more than "no", and both ways meet at "come again", which has one name in the two games
function T.lostelles_join_wait_has_one_name_in_two_languages()
  local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local function of(id) return scriptpos.open(dofile(here .. "/../data/" .. id .. "/scriptranges.lua")), dofile(here .. "/../data/" .. id .. "/menus.lua") end
  local en, menus = of("bpre")
  local es, spanish_menus = of("bprs")
  local menu = 0x081BC2AE -- the English key of that menu in lua/data/bpre/menus.lua
  local games = { { pos = en, at = menu, entry = menus[menu], explains = false },
    { pos = es, at = es:from_ref(menu), entry = spanish_menus[es:from_ref(menu)], explains = true } }
  local added = {}
  for _, g in ipairs(games) do
    assert(g.entry and g.entry.wait ~= 0, "the menu and its join are in that language's table")
    added[g.at] = screen.OWN[g.at] or false
    screen.OWN[g.at] = g.entry
  end
  local function run()
    local keys = {}
    for i, g in ipairs(games) do
      local s, m = one(g.pos)
      m.write8(A.ctx_status, 1); m.write32(A.ctx + 8, g.at)
      m.write32(TASK, A.Task_HandleYesNoInput); m.write8(TASK + 4, 1); m.write16(TASK + 12, 5)
      s:scene_tick(1, true)
      assert(s.last.own and not s:_both_wait(s.last))
      m.write8(TASK + 4, 0); m.write8(A.ctx_status, 0)
      s:scene_tick(2, true)
      if g.explains then
        waits(s, m, g.pos:from_ref(menu + 0x40)); s:scene_tick(3, true)
        assert(s.last.private, "the explanation is this player's alone")
      end
      waits(s, m, g.entry.wait); s:scene_tick(4, true)
      assert(s.last.join and s:_both_wait(s.last), "the join waits for both")
      keys[i] = s.last.key
    end
    assert(keys[1] == keys[2], keys[1] .. " / " .. keys[2])
  end
  local ok, err = xpcall(run, debug.traceback)
  for at, was in pairs(added) do screen.OWN[at] = was or nil end
  assert(ok, err)
end

-- A scene that starts across a map border: a duo's shared scene is together whatever the distance, and a screen made again (a
-- checkpoint put back) reads by the same rules
function T.the_flag_reaches_the_screen_and_a_screen_made_again()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  c.send = function() return true end
  c._partner_ok = function() return true end
  c:set_two_languages(true)
  assert(c.screen.langs and c.pair.two_languages)
  c.scene, c.real_gate = { state = "shared" }, 1
  c.screen.pos = english()
  waits(c.screen, env.mem, REF + 0x20)
  env.mem.write32(A.gMain + 4, A.CB2_Overworld)
  c:_scene_tick()
  assert(c.screen.together and c.screen:_both_wait(c.screen.last), "on two maps, one scene")
  c.screen = screen.new(env.mem)
  c:_scene_tick()
  assert(c.screen.langs, "the new screen too")
  c:set_two_languages(false)
  assert(not c.screen.langs and not c.pair.two_languages)
end

-- A checkpoint put back makes the screen again in the middle of the frame: what the partner sends before the next tick is kept
function T.a_screen_made_again_keeps_the_languages()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  c.send = function() return true end
  c:set_two_languages(true)
  c.screen.pos = english()
  local pos, old = c.screen.pos, c.screen
  c:_cp_forget()
  assert(c.screen ~= old, "made again")
  assert(c.screen.langs == true and c.screen.pos == pos, "with the languages of the one before")
end

return T
