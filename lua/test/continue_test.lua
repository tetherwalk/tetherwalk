-- SPDX-License-Identifier: GPL-3.0-or-later

-- "Continue from my game": A offers the story of its game, B goes on from it. Two whole apps with their battery saves and checkpoint
-- files, over a relay. Whatever is cut, reset or closed and whenever, B's game and B's save are the old game or the whole new one, byte for
-- byte; the team, the boxes, the money, the Pokédex, the trainer and the rest of the bag are never written; A's game never changes; and
-- nothing counts as given to B without the thing (lib/coop/continue_marks.lua).
local F = require("test.fake")
local Coop = require("lib.coop")
local mailbox = require("lib.mailbox")
local syms = require("data.symbols")
local policy = require("lib.flagpolicy")
local reunite = require("lib.reunite")
local trade = require("lib.trade")
local Save = require("lib.save")
local strings = require("lib.strings")
local marks = require("lib.coop.continue_marks")
local rules = require("lib.gamerules")
local cage = require("lib.cage")
local A, K, TR, O, B = syms.addr, syms.const, mailbox.TR, mailbox.OFF, mailbox.ADDR
local T = {}

local SB1, SB2, BOXES = 0x02025000, 0x02024A00, 0x02030000
local PARTY = { A.gPlayerParty, 600 }
local COUNT = { A.gPlayerPartyCount, 1 }
local HM01, CUT, SCOPE, SCOPE_FLAG = K.ITEM_HM01 or 339, 0x89, 288, 0x11D
local BADGE = policy.named.FLAG_BADGE01_GET
local DEX = marks.EMERALD.dex
local KEYS = 0xA5C3 -- the save's key, so that money and bag are not plain in memory
local NONE = { poll = function() end }
local ASKS = TR.ASK

local TOGGLE, SCENE1, SCENE2
for id = 0, policy.FLAGS_COUNT - 1 do if policy.base(id) == 2 then TOGGLE = id break end end
SCENE1, SCENE2 = reunite.DONE[1], reunite.DONE[2]
local VAR = 0x50

local function memfs()
  local files = {}
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end }
end

-- ---- one game ----

-- what a save holds: both blocks, the team and the boxes
local function regions(m)
  return { { m.read32(A.gSaveBlock1Ptr), 0x2000 }, { m.read32(A.gSaveBlock2Ptr), 0x600 }, PARTY, COUNT, { BOXES, 0x400 } }
end
local function image(c)
  local out = {}
  for i, r in ipairs(regions(c.env.mem)) do out[i] = c.env.mem.readRange(r[1], r[2]) end
  return out
end
local function put(c, img)
  for i, r in ipairs(regions(c.env.mem)) do for k = 1, r[2] do c.env.mem.write8(r[1] + k - 1, img[i]:byte(k)) end end
end
local function same(a, b) return table.concat(a) == table.concat(b) end
-- where two images differ: "block+offset", the first few
local function where(a, b)
  local out = {}
  for i = 1, #a do for k = 1, #a[i] do
    if a[i]:byte(k) ~= b[i]:byte(k) and #out < 6 then out[#out + 1] = string.format("%d+%X", i, k - 1) end
  end end
  return table.concat(out, " ")
end

local function start(w, c)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 9 + c.seat, 10, 1, c.seat)
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  env.socket, env.tr_auto = w.relay.socket, false
  local coop = Coop.new(env)
  c.env, c.coop, c.reset, c.steps = env, coop, nil, {}
  coop._art = function() end
  env.fs = c.fs
  env.state_save = function(path)
    local snap = {}
    for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
    c.fs.files[path] = snap
    return not c.no_copy
  end
  env.state_load = function() return false end
  -- the task the game runs on the ground floor of a Pokémon Center, and nowhere else
  function c.center(on)
    env.mem.write32(A.gTasks + 3 * 0x28, A.Task_InitUnionRoom | 1)
    env.mem.write8(A.gTasks + 3 * 0x28 + 4, on and 1 or 0)
  end
  coop:checkpoints("cp/", { fs = c.fs })
  coop.pair.rules = { free_mode = w.own }
  if c.battery then put(c, c.battery) end
  c.saver = coop.save
  c.center(true)
end

local function controls(c, locked, ctx)
  c.env.mem.write8(A.sLockFieldControls, locked)
  c.env.mem.write8(A.sGlobalScriptContextStatus, ctx or 2)
end

-- the engine's AddBagItem as far as this test needs it: one more, in the slot that has it or in the first empty one
local function add_item(c, id)
  if c.full then return 0 end
  local b, out, done = c.saver:bag_raw(), {}, false
  local has = c.saver:item_count(id) > 0
  for i = 1, #b, 4 do
    local item, q = string.unpack("<I2I2", b, i)
    if not done and (item == id or not has and item == 0) then item, q, done = id, q + 1, true end
    out[#out + 1] = string.pack("<I2I2", item, q)
  end
  assert(c.saver:set_bag_raw(table.concat(out)))
  return 1
end

local function reset(c) -- to the title screen, and CONTINUE a moment later: the battery save again
  local m = c.env.mem
  m.write32(B + O.MAGIC, 0)
  m.write8(B + O.TR_ACTIVE, 0)
  controls(c, 0)
  m.write32(A.gMain, A.CB1_Overworld | 1)
  m.write32(A.gMain + 4, 0)
  c.reset = 20
end

-- the stub's side of our script, one step per frame
local function script(c)
  local m = c.env.mem
  if m.read8(B + O.TR_ACTIVE) == 0 then return end
  m.write8(A.sGlobalScriptContextStatus, 1)
  local ui = m.read8(B + O.TR_UI)
  if ui == 0 then return end
  m.write8(B + O.TR_UI, 0)
  local text = m.readRange(B + O.TR_TEXT, 0x80):match("^[^\255]*")
  c.steps[#c.steps + 1] = { ui = ui, text = text, arg = m.read8(B + O.TR_ARG), item = m.read16(B + O.TR_ITEM) }
  if ui == TR.END then m.write8(B + O.TR_ACTIVE, 0); controls(c, 0); return end
  if ui == TR.RESET then c.followed = true; return reset(c) end -- back to the last save, as the partner did
  local ans = 0
  if ui == TR.MENU then ans = m.read8(B + O.TR_ARG) - 2 -- the entry above Cancel
  elseif ui == ASKS then ans = c.no and 0 or 1
  elseif ui == TR.ADD_ITEM then ans = add_item(c, m.read16(B + O.TR_ITEM))
  elseif ui == TR.SAVE then
    ans = c.bad_flash and 0 or 1
    if ans == 1 then c.battery = image(c) end
  end
  m.write16(B + O.TR_ANS, ans)
  m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
end

-- ---- the world ----

local function frames(w, n)
  for _ = 1, n do
    w.relay.pump(w.a.coop.sock or NONE, w.b.coop.sock or NONE)
    for _, c in ipairs({ w.a, w.b }) do
      c.coop:on_frame()
      F.stub_frame(c.env)
      script(c)
      if c.reset then
        c.reset = c.reset - 1
        if c.reset == 10 then put(c, c.battery) end
        if c.reset == 0 then c.env.mem.write32(A.gMain + 4, A.CB2_Overworld | 1); c.reset = nil end
      end
    end
  end
end

local function until_(w, max, done)
  for _ = 1, max do if done() then return true end frames(w, 1) end
  return done()
end

local function fill(m, at, n, seed) for i = 0, n - 1 do m.write8(at + i, (i * 7 + seed * 31 + (i >> 5)) & 0xFF) end end

-- the first bytes of the Pokédex: "seen" and "caught"
local function set_dex(c, seen, owned)
  local m, sb2 = c.env.mem, c.env.mem.read32(A.gSaveBlock2Ptr)
  for i = 0, 51 do m.write8(sb2 + Save.SB2_DEX_SEEN + i, seen); m.write8(sb2 + K.SB2_DEX_OWNED + i, owned) end
end
local function dex(c)
  local m, sb2 = c.env.mem, c.env.mem.read32(A.gSaveBlock2Ptr)
  return m.readRange(sb2 + Save.SB2_DEX_SEEN, 52) .. m.readRange(sb2 + K.SB2_DEX_OWNED, 52)
end

-- opts: own (each their own story), a(c) / b(c) what each game has done
local function world(opts)
  policy.individual = opts.own ~= false
  local w = { own = opts.own ~= false, relay = F.relay({ keep = true }) }
  for seat, name in ipairs({ "a", "b" }) do
    local c = { seat = seat - 1, fs = memfs() }
    w[name] = c
    start(w, c)
    local m = c.env.mem
    SB2 = m.read32(A.gSaveBlock2Ptr)
    fill(m, SB2, 8, seat); m.write8(SB2 + 7, 0xFF) -- the trainer's name
    for i = 0, 3 do m.write8(SB2 + 0x0A + i, 0x10 * seat + i) end -- and id
    m.write32(SB2 + K.SB2_KEY, KEYS)
    m.write8(A.gPlayerPartyCount, 2)
    fill(m, PARTY[1], 200, seat); fill(m, BOXES, 0x400, seat + 4)
    F.set_var(c.env, Coop.SAVE_VAR, 3)
    c.saver:set_bag_raw(string.rep("\0", Save.BAG_BYTES))
    for i = 1, 5 + seat do add_item(c, 12 + i) end
    c.saver:set_money(1000 * seat)
    F.set_flag(c.env, SCENE1)
    F.set_flag(c.env, DEX)
    if opts[name] then opts[name](c) end
    c.battery = image(c)
  end
  assert(w.a.coop:host("127.0.0.1"))
  frames(w, 1)
  assert(w.b.coop:join(w.a.coop.room, "127.0.0.1"))
  assert(until_(w, 600, function() return w.a.coop:_synced() and w.b.coop:_synced() end), "together")
  frames(w, 120)
  w.a.old, w.b.old, w.a.battery, w.b.battery = image(w.a), image(w.b), image(w.a), image(w.b)
  w.a.steps, w.b.steps = {}, {}
  return w
end

-- A further on: a badge, HM01, the Devon Scope, a scene, a toggle and a var; richer too, and with more in the Pokédex
local function further(c)
  for _, id in ipairs({ BADGE, CUT, SCOPE_FLAG, SCENE2, TOGGLE }) do F.set_flag(c.env, id) end
  F.set_var(c.env, VAR, 5)
  c.saver:set_money(50000)
  set_dex(c, 0x0F, 0x05)
end

local function offer(w)
  controls(w.a, 1, 1)
  w.a.env.mem.write8(B + O.TR_ACTIVE, 1); w.a.env.mem.write8(B + O.TR_TALK, 1)
end
-- nothing between the two under way, and nobody on the way back to a save (the wait for a partner who left stays open: role "W")
local function idle(w)
  for _, c in ipairs({ w.a, w.b }) do
    local s = c.coop.trade.s
    if s and s.role ~= "W" or c.reset then return false end
  end
  return true
end
local function run(w)
  offer(w)
  frames(w, 3)
  assert(until_(w, 4000, function() return idle(w) end), "it ended")
  frames(w, 5)
end
local function said(c, key, ...)
  local text = strings.get(key)
  for _, s in ipairs(c.steps) do
    if s.text == trade.text(text) or select("#", ...) > 0 and s.text == trade.fmt(text, ...) then return true end
  end
  return false
end
local function name(c) return (c.env.mem.readRange(SB2, 7):match("^[^\255]*")) end
local function befores(c) return c.coop.cp and #(c.coop.cp.idx.before or {}) or 0 end
local function has_flag(c, id) return F.flag(c.env, id) == 1 end

-- The team, the boxes, the money, the Pokédex, the trainer and every slot of the bag the partner's story does not speak of
local function untouched(c, extra)
  local now, m = image(c), c.env.mem
  for i = 3, 5 do assert(now[i] == c.old[i], "block " .. i .. " is as it was") end
  assert(now[2]:sub(1, 0x0E) == c.old[2]:sub(1, 0x0E), "the trainer's name, gender and id")
  local bag, was = c.saver:bag_raw(), {}
  local money, marks_now = c.saver:money(), dex(c)
  local cur = image(c)
  put(c, c.old); local old_bag = c.saver:bag_raw()
  assert(money == c.saver:money() and marks_now == dex(c), "money and Pokédex")
  put(c, cur)
  for i = 1, #old_bag, 4 do local it, q = string.unpack("<I2I2", old_bag, i); was[it] = (was[it] or 0) + q end
  for i = 1, #bag, 4 do local it, q = string.unpack("<I2I2", bag, i); was[it] = (was[it] or 0) - q end
  for it, q in pairs(was) do if it ~= 0 then assert(q == -(extra and extra[it] or 0), "item " .. it .. ": " .. -q) end end
  return m
end

-- ---- what it brings ----

function T.the_partner_goes_on_from_the_story_and_keeps_what_is_theirs()
  local w = world({ a = further, b = function(c) set_dex(c, 0x90, 0x10) end })
  local a, b = w.a, w.b
  assert(b.coop.save:item_count(HM01) == 0 and befores(b) == 0)
  run(w)
  assert(a.coop.trade.last.result == "given" and b.coop.trade.last.result == "continued", tostring(b.coop.trade.last.result))
  for _, id in ipairs({ BADGE, CUT, SCOPE_FLAG, SCENE1, SCENE2, TOGGLE }) do assert(F.flag(b.env, id) == 1, "flag " .. id) end
  assert(F.var(b.env, VAR) == 5)
  untouched(b, { [HM01] = 1, [SCOPE] = 1 })
  assert(same(b.battery, image(b)), "and the save is this very game: " .. where(b.battery, image(b)))
  assert(F.var(a.env, Coop.SAVE_VAR) == 4 and F.var(b.env, Coop.SAVE_VAR) == 4, "one joint save")
  F.set_var(a.env, Coop.SAVE_VAR, 3)
  assert(same(image(a), a.old), "A's game is as it was: " .. where(image(a), a.old))
  assert(befores(b) == 1, "B's game from before is in the list")
  assert(said(b, "continue.offered", name(a)) and said(b, "continue.keeps") and said(b, "continue.done", name(a)) and said(a, "continue.given"))
  -- a second time there is nothing to bring, and nothing is given again
  F.set_var(a.env, Coop.SAVE_VAR, 4)
  a.steps, b.steps, b.old = {}, {}, image(b)
  run(w)
  assert(said(a, "fail.continue_same") and said(b, "fail.continue_same") and same(image(b), b.old) and befores(b) == 1)
end

function T.a_no_changes_nothing()
  local w = world({ a = further })
  w.b.no = true
  run(w)
  assert(same(image(w.b), w.b.old) and same(w.b.battery, w.b.old) and befores(w.b) == 0 and same(image(w.a), w.a.old))
  assert(said(w.a, "cancelled.continue") and said(w.b, "cancelled.continue"))
  w = world({ a = further })
  w.a.no = true -- A thinks better of it: B never hears of it
  run(w)
  assert(#w.b.steps == 0 and same(image(w.b), w.b.old))
end

-- Money that rose with a story could be made again and again between the same two; "seen" and "caught" are each player's own
function T.money_and_the_pokedex_are_neither_sent_nor_written()
  local w = world({ a = further, b = function(c) c.saver:set_money(5) end })
  local st = w.a.coop:_continue_state()
  assert(st.f and st.v and not (st.m or st.ds or st.dc), "only the story is sent")
  run(w)
  assert(w.b.coop.trade.last.result == "continued" and w.b.saver:money() == 5)
  untouched(w.b, { [HM01] = 1, [SCOPE] = 1 })
end

-- The cage match's record (rule cage_match, lib/cage.lua) is this player's own: the matches its save fought and the
-- personalities of the Pokemon it sent. The story brings badges, never that record: copied, it would name the partner's Pokemon.
function T.the_cage_record_stays_with_its_own_game()
  local mine, theirs = 0x11111111, 0x22222222
  local function record(c) return c.env.mem.readRange(c.saver:home() + cage.AT, cage.BYTES) end
  local w = world({
    a = function(c)
      further(c); F.set_flag(c.env, BADGE + 1); F.set_flag(c.env, BADGE + 2)
      cage.agree(c.saver, true); assert(cage.record(c.saver, theirs, true)); assert(cage.record(c.saver, theirs, false))
    end,
    b = function(c) cage.agree(c.saver, true); assert(cage.record(c.saver, mine, false)) end,
  })
  local a, b = w.a, w.b
  local was_a, was_b = record(a), record(b)
  assert(cage.owed(b.saver) == 0 and cage.owed(a.saver) == 1)
  run(w)
  assert(b.coop.trade.last.result == "continued", tostring(b.coop.trade.last.result))
  assert(record(b) == was_b and record(a) == was_a, "neither record is written")
  assert(cage.fought(b.saver) == 1 and cage.entered(b.saver, mine) == 1 and cage.agreed(b.saver))
  assert(cage.entered(b.saver, theirs) == 0 and not cage.lost(b.saver, theirs) and not cage.lost(b.saver, mine), "nobody to kill")
  -- the badges came with the story: the matches owed are the badges this save has less the ones it fought, as if it had played them
  assert(cage.owed(b.saver) == 2, "owed " .. cage.owed(b.saver))
end

-- ---- what players are given ----

-- The Contest Pass, Mr. Briney's Exp. Share...: whoever gives them still stands there, so they are not given yet
local LEFT = { 0x96, 0x10B, 0x110, 0x151, reunite.LEADER_TMS[1][2] }
function T.a_gift_the_receiver_can_still_get_does_not_count_as_given()
  local w = world({ a = function(c) further(c); for _, id in ipairs(LEFT) do F.set_flag(c.env, id) end end })
  run(w)
  assert(w.b.coop.trade.last.result == "continued")
  for _, id in ipairs(LEFT) do assert(not has_flag(w.b, id), string.format("flag %X says given, and nothing was", id)) end
  untouched(w.b, { [HM01] = 1, [SCOPE] = 1 })
end

function T.a_gift_the_story_takes_away_goes_in_with_its_item()
  local gone = { { 0x60, 331 }, { 0x104, 337 } }
  local w = world({ a = function(c) further(c); for _, g in ipairs(gone) do F.set_flag(c.env, g[1]) end end })
  run(w)
  for _, g in ipairs(gone) do assert(has_flag(w.b, g[1]) and w.b.saver:item_count(g[2]) == 1, "item " .. g[2]) end
  untouched(w.b, { [HM01] = 1, [SCOPE] = 1, [331] = 1, [337] = 1 })
end

-- With the rule that gives a Leader's TM late, both have it at once: the mark and the TM
function T.a_leaders_tm_goes_in_whole_with_the_late_rule()
  local tm = reunite.LEADER_TMS[1]
  local w = world({ a = function(c) further(c); F.set_flag(c.env, tm[2]) end })
  reunite.leader_tms = true
  local items = w.b.coop:_continue_plan(w.a.coop:_continue_state())
  local n, on = 0, false
  for _, id in ipairs(items or {}) do if id == tm[1] then n = n + 1 end end
  for _, f in ipairs(w.b.coop.onward.fch) do on = on or f[1] == tm[2] and f[2] == 1 end
  reunite.leader_tms = false
  assert(n == 1 and on)
end

-- What that story has already handed over is not needed any more, and nobody would take it now
function T.what_the_story_handed_over_leaves_the_bag()
  local spent = marks.EMERALD.spent[1]
  local function goods(c) add_item(c, spent[1]) end
  local w = world({ a = function(c) further(c); F.set_flag(c.env, spent[2]) end, b = goods })
  run(w)
  assert(w.b.saver:item_count(spent[1]) == 0)
  untouched(w.b, { [HM01] = 1, [SCOPE] = 1, [spent[1]] = -1 })
  w = world({ a = function(c) further(c); F.set_flag(c.env, spent[2]) end, b = goods })
  w.b.bad_flash = true
  run(w)
  assert(same(image(w.b), w.b.old), "not saved: it is back in its slot " .. where(image(w.b), w.b.old))
end

local function champion(c)
  further(c)
  F.set_flag(c.env, policy.named.FLAG_SYS_GAME_CLEAR)
  rules.national(c.env.mem, c.saver, true)
end
local function national(c)
  local m = c.env.mem
  return has_flag(c, rules.FLAG_NATIONAL) and c.saver:var(rules.VAR_NATIONAL) == rules.NATIONAL_VAR
    and m.read8(SB2 + rules.SB2_DEX_MAGIC) == rules.NATIONAL_MAGIC and m.read8(SB2 + rules.SB2_DEX_MODE) == 1
end
-- The scene that gives the National Pokédex is behind that story: it comes with it, whole
function T.the_national_pokedex_comes_with_the_story_past_its_scene()
  local w = world({ a = champion })
  assert(national(w.a) and not national(w.b))
  run(w)
  assert(national(w.b), "the National Pokédex")
  untouched(w.b, { [HM01] = 1, [SCOPE] = 1 })
  w = world({ a = champion })
  w.b.bad_flash = true
  run(w)
  assert(same(image(w.b), w.b.old), "not saved: as it was " .. where(image(w.b), w.b.old))
  w = world({ a = function(c) further(c); rules.national(c.env.mem, c.saver, true) end }) -- only a setting: it is not the story
  run(w)
  assert(w.b.coop.trade.last.result == "continued" and not has_flag(w.b, rules.FLAG_NATIONAL))
end

-- FireRed's and LeafGreen's marks, which this run (Emerald) has no game for: the sorting alone
function T.the_marks_of_firered()
  local function block(n, ids)
    local raw = string.rep("\0", n)
    for _, id in ipairs(ids) do raw = raw:sub(1, id // 8) .. string.char(raw:byte(id // 8 + 1) | 1 << id % 8) .. raw:sub(id // 8 + 2) end
    return raw
  end
  local function vars(t)
    local out = {}
    for i = 0, 255 do out[i + 1] = string.pack("<I2", t[i] or 0) end
    return table.concat(out)
  end
  local function sort(mine, theirs, bag, v)
    local a, b, given, items = marks.sort(marks.FRLG, { flags = block(300, mine), vars = vars({}) }, { flags = block(300, theirs), vars = vars(v or {}) },
      function(id) return (bag or {})[id] == true end)
    local g = {}
    for _, f in ipairs(given) do g[f[1]] = f[2] end
    table.sort(items)
    return a.flags, b.flags, g, table.concat(items, " ")
  end
  local GIOVANNI = reunite.LEADER_TMS_FRLG[8]
  local _, th, given, items = sort({}, { 0x250, 0x256, 0x23F, 0x2FB, GIOVANNI[2], 0x500 })
  assert(marks.bit(th, 0x250) == 0 and marks.bit(th, 0x256) == 0 and not given[0x250] and not given[0x256], "still to be collected")
  assert(marks.bit(th, 0x500) == 1, "the story is as it was")
  assert(given[0x23F] == 1 and given[0x2FB] == 1 and given[GIOVANNI[2]] == 1 and items == "94 314 316", items)
  _, _, given, items = sort({ 0x23F }, { 0x23F })
  assert(not next(given) and items == "", "given once")
  _, th = sort({}, { 0x241 })
  assert(marks.bit(th, 0x241) == 0, "the Bike Voucher is still to be given")
  _, th = sort({}, { 0x241, 0x271 })
  assert(marks.bit(th, 0x241) == 1, "and here it was already used")
  _, _, _, items = sort({}, {}, nil, { [0x58] = 2, [0x51] = 2 })
  assert(items == "361 366", "the Town Map and the Teachy TV: " .. items)
end

-- Emerald: B's flags once A's story is in, from the flags and vars of each game
local function goes_on(b_ids, a_ids, b_vars, a_vars)
  policy.individual = true
  local function block(ids, set)
    local raw = { string.rep("\0", 300):byte(1, -1) }
    for _, id in ipairs(ids) do raw[id // 8 + 1] = raw[id // 8 + 1] | 1 << id % 8 end
    for i = 1, #raw do raw[i] = string.char(raw[i]) end
    local vars = {}
    for i = 0, 255 do vars[i + 1] = string.pack("<I2", set[i] or 0) end
    return { flags = table.concat(raw), vars = table.concat(vars) }
  end
  local mine, theirs = block(b_ids, b_vars or {}), block(a_ids, a_vars or {})
  local a, b = marks.sort(marks.EMERALD, mine, theirs, function() return false end)
  local fch = reunite.onward(a, b)
  assert(fch and #fch > 0, "the story goes on")
  local after = {}
  for _, id in ipairs(b_ids) do after[id] = 1 end
  for _, c in ipairs(fch) do after[c[1]] = c[2] end
  return function(id) return after[id] or 0 end
end

function T.the_second_fossil_of_hoenn_is_neither_lost_nor_given_twice()
  local FOSSIL, TOWER = 0x36A, { [0xCB] = 2 }
  local start, later = { FOSSIL, SCENE1 }, { SCENE1, SCENE2 }
  local function with(ids) return { FOSSIL, table.unpack(ids) } end
  assert(goes_on(start, with(later), nil, TOWER)(FOSSIL) == 0, "A took it: B still finds it")
  assert(goes_on(start, later, nil, TOWER)(FOSSIL) == 0, "A left it there: B finds it")
  assert(goes_on(with({ SCENE1 }), later, TOWER, TOWER)(FOSSIL) == 1, "B took it: not there again")
  assert(goes_on({ SCENE1 }, with(later), TOWER, TOWER)(FOSSIL) == 0, "B has not: A's taking it hides nothing")
end

-- The houses of Littleroot are laid out by the player's gender as they arrive: each keeps their own
function T.the_houses_of_a_boy_and_a_girl_stay_their_own()
  local boy = { 0x2F7, 0x2FA, 0x310, 0x2DF, 0x331 }
  local girl = { 0x2F6, 0x2F9, 0x311, 0x2E0, 0x332 }
  for _, pairing in ipairs({ { boy, girl }, { girl, boy } }) do
    local a_ids = { SCENE1, BADGE, table.unpack(pairing[1]) }
    local b = goes_on({ SCENE1, table.unpack(pairing[2]) }, a_ids)
    for _, id in ipairs(pairing[2]) do assert(b(id) == 1, "B's own, gone: " .. id) end
    for _, id in ipairs(pairing[1]) do assert(b(id) == 0, "A's, brought: " .. id) end
  end
end

-- No game has a Leader beaten and the badge not there: it is neither sent nor believed
function T.a_leader_without_the_badge_does_not_count()
  local leader = K.TRAINER_FLAGS_START + K.GYM_LEADER_2
  local w = world({ a = function(c) further(c); F.set_flag(c.env, leader); F.set_flag(c.env, K.TRAINER_FLAGS_START + K.GYM_LEADER_1) end })
  local flags = w.a.coop:_continue_state().f:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)
  assert(marks.bit(flags, leader) == 0 and marks.bit(flags, K.TRAINER_FLAGS_START + K.GYM_LEADER_1) == 1, "sent")
  local whole = marks.whole
  marks.whole = function(raw) return raw end
  local st = w.a.coop:_continue_state()
  marks.whole = whole
  assert(w.b.coop:_continue_plan(st))
  for _, f in ipairs(w.b.coop.onward.fch) do assert(f[1] ~= leader, "believed") end
end

function T.an_item_the_receiver_has_is_not_given_twice()
  local w = world({ a = further, b = function(c) add_item(c, HM01) end }) -- the item without its flag
  run(w)
  assert(F.flag(w.b.env, CUT) == 1 and w.b.saver:item_count(HM01) == 1 and w.b.saver:item_count(SCOPE) == 1)
  untouched(w.b, { [SCOPE] = 1 })
end

-- ---- what it refuses ----

function T.nothing_of_the_receiver_is_undone()
  local function var_ahead(c) F.set_var(c.env, VAR + 1, 9) end
  local function scene_ahead(c) F.set_flag(c.env, reunite.DONE[3]) end
  for _, mine in ipairs({ var_ahead, scene_ahead }) do
    local w = world({ a = further, b = mine })
    run(w)
    assert(said(w.a, "fail.continue_apart") and said(w.b, "fail.continue_apart"))
    assert(same(image(w.b), w.b.old) and same(w.b.battery, w.b.old) and befores(w.b) == 0, "nothing changed")
  end
  -- B further on in all of it: nothing to bring, however rich A is
  local w = world({ b = further, a = function(c) c.saver:set_money(9000) end })
  run(w)
  assert(said(w.a, "fail.continue_same") and same(image(w.b), w.b.old) and same(w.b.battery, w.b.old))
end

function T.it_is_refused_when_it_cannot_be_safe()
  local function refused(key, before, opts)
    local w = world(opts or { a = further })
    before(w)
    w.b.old, w.b.battery = image(w.b), image(w.b)
    run(w)
    assert(said(w.a, key), key .. " is told to the one who offers")
    assert(same(image(w.b), w.b.old) and same(w.b.battery, w.b.old) and befores(w.b) == 0, key .. " changes nothing")
  end
  refused("fail.continue_busy", function(w) controls(w.b, 1, 1) end) -- in a scene or a menu
  refused("fail.version", function(w) w.a.coop._trade_build = function() return true end end)
  refused("fail.version", function(w) w.b.coop._trade_build = function() return true end end)
  refused("fail.continue_copy", function(w) w.b.no_copy = true end)
  refused("fail.continue_copy", function(w) w.b.coop.cp = nil end) -- checkpoints are off
  refused("fail.continue_early", function(w) w.b.env.mem.write8(A.gPlayerPartyCount, 0) end)
  -- a starter and no Pokédex yet: the scene that gives it would be behind the story
  refused("fail.continue_early", function(w) w.b.saver:write_flag(DEX, 0) end)
  -- anywhere but in a Pokémon Center the story could close the place the player stands in
  refused("fail.continue_place", function(w) w.b.center(false) end)
  refused("fail.continue_full", function(w) w.b.full = true end)
  refused("fail.continue_trio", function(w) w.a.coop.trade.peer.trio = function() return true end end)
  refused("fail.continue_trio", function(w) w.b.coop.trade.peer.trio = function() return true end end)
  refused("fail.continue_busy", function(w) w.b.coop.mark_wait[CUT] = true end) -- an item is on its way: its flag waits
end

-- The story is offered from a Pokémon Center as well: one taken mid-way through a trip would skip the trip's scenes for who receives it
function T.the_giver_offers_from_a_pokemon_center_too()
  local w = world({ a = further })
  w.a.center(false)
  run(w)
  assert(said(w.a, "fail.continue_place") and not said(w.a, "continue.offer"), "told before anything is asked")
  assert(not said(w.b, "continue.offered", name(w.a)) and befores(w.b) == 0, "the partner is not asked")
  assert(same(image(w.b), w.b.old) and same(w.b.battery, w.b.old))
end

-- A state that is not one is never written
function T.a_story_that_is_not_one_is_refused()
  for _, bad in ipairs({ { "f", "zz" }, { "v", 5 }, { "f", "00" }, { "v", string.rep("0G", 512) },
    { "v", string.rep("00", VAR * 2) .. "6500" .. string.rep("00", 512 - VAR * 2 - 2) } }) do
    local w = world({ a = further })
    local real = w.a.coop._continue_state
    w.a.coop._continue_state = function(self) local s = real(self); s[bad[1]] = bad[2]; return s end
    run(w)
    assert(w.b.coop.trade.last.result == "invalid" and same(image(w.b), w.b.old) and befores(w.b) == 0, bad[1])
  end
end

-- What this holds is not what the lockstep and the leash keep in `cont`: a change on its way there does not touch it
function T.it_keeps_its_change_under_a_name_of_its_own()
  local w = world({ a = further })
  assert(w.b.coop:_continue_plan(w.a.coop:_continue_state()))
  assert(w.b.coop.cont == nil and w.b.coop.onward)
end

-- ---- where it is not offered ----

-- Together the story is kept in step already; and a game whose gifts nobody has read one by one (Radical Red) takes no story
function T.it_is_offered_only_with_separate_stories_in_a_known_game()
  local w = world({ own = false, a = further })
  local st = w.a.coop:_continue_state()
  local function closed()
    for _, c in ipairs({ w.a, w.b }) do assert(not c.coop.trade.peer.continue.ok()) end
    local items, why = w.b.coop:_continue_plan(st)
    assert(items == nil and why == "invalid")
  end
  closed()
  w = world({ a = further })
  assert(w.a.coop.trade.peer.continue.ok() and w.b.coop.trade.peer.continue.ok())
  K.CFRU_EXT_FLAGS = true
  local ok, err = pcall(closed)
  K.CFRU_EXT_FLAGS = nil
  assert(ok, err)
end

-- ---- cuts ----

function T.a_failed_save_puts_the_game_back()
  local w = world({ a = further })
  w.b.bad_flash = true
  run(w)
  assert(said(w.b, "fail.continue_unsaved") and same(w.b.battery, w.b.old), "the save is the old one")
  assert(same(image(w.b), w.b.old), "and so is the game: " .. where(image(w.b), w.b.old))
  -- A's own save fails: B has the whole new game, A its own
  w = world({ a = further })
  w.a.bad_flash = true
  run(w)
  assert(w.b.coop.trade.last.result == "continued" and same(w.b.battery, image(w.b)) and same(w.a.battery, w.a.old))
end

-- Only A's save failed, and both come back later: B goes on from the new story, A from its own, and nobody takes anything back
function T.the_next_join_after_only_the_givers_save_failed()
  local w = world({ a = further })
  w.a.bad_flash = true
  run(w)
  local new = w.b.battery
  assert(same(w.a.battery, w.a.old) and not same(new, w.b.old))
  for _, c in ipairs({ w.a, w.b }) do c.coop:disconnect("lost", "test"); c.bad_flash = nil; start(w, c) end
  assert(w.a.coop:host("127.0.0.1"))
  frames(w, 1)
  assert(w.b.coop:join(w.a.coop.room, "127.0.0.1"))
  assert(until_(w, 600, function() return w.a.coop:_synced() and w.b.coop:_synced() end), "together again")
  frames(w, 600)
  for _, c in ipairs({ w.a, w.b }) do
    local n = F.var(c.env, Coop.SAVE_VAR)
    local want = c == w.b and new or w.a.old
    local now = image(c)
    put(c, want); F.set_var(c.env, Coop.SAVE_VAR, n); want = image(c); put(c, now)
    assert(same(now, want), "game " .. c.seat .. ": " .. where(now, want))
  end
end

-- What was written is taken back only in the very game it was written in: never over a save that was read since
function T.nothing_is_taken_back_over_a_game_read_again()
  for _, again in ipairs({ true, false }) do
    local w = world({ a = further })
    local b, p = w.b, w.b.coop.trade.peer.continue
    assert(p.plan(w.a.coop:_continue_state()))
    assert(p.write() and F.flag(b.env, BADGE) == 1)
    if again then b.coop.life = "another" end
    local now = image(b)
    p.undo()
    assert(same(image(b), again and now or b.old), where(image(b), again and now or b.old))
  end
end

function T.an_error_in_the_session_puts_the_game_back()
  local w = world({ a = further })
  w.b.coop.trade._lead_save = function() error("broken") end
  run(w)
  assert(w.b.coop.trade.last.result == "error" and same(image(w.b), w.b.old), where(image(w.b), w.b.old))
end

local CUTS = {
  link = function(w) for _, c in ipairs({ w.a, w.b }) do c.coop:disconnect("lost", "test"); c.coop.reconnect_at = nil end end,
  reset_b = function(w) reset(w.b) end,
  reset_a = function(w) reset(w.a) end,
  close_b = function(w) w.b.coop:disconnect("lost", "test"); start(w, w.b) end,
  close_a = function(w) w.a.coop:disconnect("lost", "test"); start(w, w.a) end,
}

-- B has played on since its last save: what is in memory is not what is on the battery
local function played_on()
  local w = world({ a = further })
  add_item(w.b, 77)
  w.b.saver:set_money(2222)
  w.b.old = image(w.b)
  return w
end

local function whole_run() -- the frames it takes, and the new game
  local w = played_on()
  offer(w)
  frames(w, 3)
  local n = 3
  while not idle(w) do frames(w, 1); n = n + 1 end
  frames(w, 5)
  assert(w.b.coop.trade.last.result == "continued")
  return n, image(w.b), w.b.battery
end

for kind, cut in pairs(CUTS) do
  T["cut_at_every_step_" .. kind] = function()
    local n, new, saved = whole_run()
    local ends = { old = 0, new = 0 }
    for at = 1, n + 2 do
      local w = played_on()
      local before = w.b.battery
      offer(w)
      frames(w, at)
      cut(w)
      local over = until_(w, 4000, function() return idle(w) end)
      local function st(c) local x = c.coop.trade.s; return x and x.role .. (x.y and (x.y.ui and "ui" .. x.y.ui or x.y.wait and "wait" or "open") or "?") .. tostring(x.kind) or "-" end
      assert(over, kind .. " at " .. at .. " never ended: " .. st(w.a) .. " " .. st(w.b) .. " active " .. w.a.env.mem.read8(B + O.TR_ACTIVE) .. w.b.env.mem.read8(B + O.TR_ACTIVE))
      frames(w, 60)
      local b, when = w.b, kind .. " at frame " .. at
      local is_new = same(b.battery, saved)
      assert(is_new or same(b.battery, before), when .. ": the save is neither game: " .. where(b.battery, before))
      local now = image(b)
      local want = is_new and new or (kind:sub(-2) == "_b" or b.followed) and before or b.old
      -- (a reset or a closed app goes back to the save, and so does B when it says yes to following A back to it)
      assert(same(now, want), when .. ": the game is a mix: " .. where(now, want))
      ends[is_new and "new" or "old"] = ends[is_new and "new" or "old"] + 1
      F.set_var(w.a.env, Coop.SAVE_VAR, 3)
      assert(same(image(w.a), w.a.old), when .. ": A's game changed: " .. where(image(w.a), w.a.old))
    end
    assert(ends.old > 0 and ends.new > 0, "both ends were seen")
  end
end

-- the labels of the menu with every entry fit in the mailbox, in every language
function T.the_longest_menu_fits()
  for _, lang in ipairs({ "en", "es", "fr", "de", "it" }) do
    local t, list = require("data.text." .. lang), {}
    for i, k in ipairs({ "trade", "give_mon", "give_item", "duel", "reunite", "continue", "cancel" }) do list[i] = t["menu." .. k] end
    assert(#trade.labels(list) <= mailbox.TR_TEXT_BYTES - 1, lang)
  end
end

for k, f in pairs(T) do
  T[k] = function()
    local ok, err = pcall(f)
    policy.individual = false
    assert(ok, err)
  end
end

return T
