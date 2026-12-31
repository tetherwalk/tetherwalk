-- SPDX-License-Identifier: GPL-3.0-or-later

-- Screen sync (lib/screen.lua): the title follow and the shared boxes, on a fake memory.
local F = require("test.fake")
local screen = require("lib.screen")
local S = require("lib.strings").get
local I = screen.I
-- the BPEE intro data's screens and speech steps (lua/data/intro.lua) by the names these tests use
local A = setmetatable({
  CB2_Title = 0x080AAB2D, CB2_GoToMainMenu = 0x080AAEB9, CB2_EndIntro = 0x0816CC55, CB2_MainMenu = I.menu.cb2,
  Task_HandleMainMenuInput = I.menu.input, Task_HandleMainMenuAPressed = I.menu.pressed,
  Task_ChooseGender = I.gender.choose, Task_WaitToShowGenderMenu = I.gender.reshow, Task_WhatsYourName = 0x08031015,
  Task_NameYesNo = I.names[1].yesno, Task_AfterNameYes = I.names[1].yes, Task_WaitPressBeforeNameChoice = I.press[1].task,
}, { __index = screen.A })
local T = {}

local function task(mem, slot, func, d)
  local t = A.gTasks + slot * 0x28
  mem.write32(t, func); mem.write8(t + 4, 1)
  for i, v in ipairs(d or {}) do mem.write16(t + 8 + (i - 1) * 2, v) end
  return t
end

function T.menu_items()
  assert(screen.action_of(1, 0) == "continue" and screen.action_of(1, 1) == "new" and screen.action_of(1, 2) == nil)
  assert(screen.action_of(0, 0) == "new" and screen.action_of(0, 1) == nil)
  assert(screen.item_of(1, "continue") == 0 and screen.item_of(1, "new") == 1)
  assert(screen.item_of(0, "new") == 0 and screen.item_of(0, "continue") == nil)
end

function T.leaving_the_title_and_picking_continue_are_sent()
  local mem = F.mem()
  local s = screen.new(mem)
  mem.write32(A.gMain + 4, A.CB2_Title)
  assert(s:title_tick(100, true) == nil)
  mem.write32(A.gMain + 4, A.CB2_GoToMainMenu)
  local out = s:title_tick(101, true)
  assert(out and out.t == "tm" and out.a == "menu")
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  local t = task(mem, 0, A.Task_HandleMainMenuInput, { 1, 0 })
  assert(s:title_tick(102, true) == nil)
  mem.write32(t, A.Task_HandleMainMenuAPressed)
  out = s:title_tick(103, true)
  assert(out and out.a == "continue")
  -- without a partner nothing is sent
  local s2 = screen.new(mem)
  mem.write32(t, A.Task_HandleMainMenuInput); s2:title_tick(1, false)
  mem.write32(t, A.Task_HandleMainMenuAPressed)
  assert(s2:title_tick(2, false) == nil)
end

function T.the_partner_follows_to_the_same_choice()
  local mem = F.mem()
  local s = screen.new(mem)
  mem.write32(A.gMain + 4, A.CB2_Title)
  s:on_tm("continue")
  s:title_tick(50, true)
  assert(s:take_inject() == 8, "START on the title")
  assert(s:take_inject() == 0, "once")
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  local t = task(mem, 0, A.Task_HandleMainMenuInput, { 1, 1 }) -- the cursor on NEW GAME
  s:title_tick(55, true)
  assert(s:take_inject() == 0, "waits RETRY frames after a press")
  local _, note = s:title_tick(70, true)
  assert(s:take_inject() == 1 and mem.read16(t + 10) == 0, "A on CONTINUE")
  assert(note and note:find("CONTINUE"))
  local _, again = s:title_tick(90, true) -- the game did not take it: pressed again, told once
  assert(s:take_inject() == 1 and again == nil)
  -- its own A press is not sent back
  mem.write32(t, A.Task_HandleMainMenuAPressed)
  assert(s:title_tick(71, true) == nil)
  -- no save here: CONTINUE cannot be followed
  local s2 = screen.new(mem)
  mem.write32(t, A.Task_HandleMainMenuInput); mem.write16(t + 8, 0)
  s2:on_tm("continue")
  local _, n2 = s2:title_tick(200, true)
  assert(s2:take_inject() == 0 and n2 and n2:find("no save") and s2.want == nil)
  -- already in the game: nothing is pressed
  local s3 = screen.new(mem)
  mem.write32(A.gMain + 4, A.CB2_Overworld)
  s3:on_tm("new"); s3:title_tick(300, true)
  assert(s3:take_inject() == 0 and s3.want == nil)
end

-- the guest picks first: the host takes that pick and hands it back; the guest follows it, and is not told the partner chose it
function T.the_guests_own_pick_is_not_told_as_the_partners()
  local mem = F.mem()
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  local t = task(mem, 0, A.Task_HandleMainMenuInput, { 1, 0 }) -- the cursor on CONTINUE
  local s = screen.new(mem)
  s:title_tick(100, true)
  s:_menu_gate(1) -- the guest's A: taken off the read and asked of the host
  local out = s:title_tick(101, true)
  assert(out and out.a == "ask" and out.pick == "continue", out and out.a)
  s:on_tm("continue") -- the host's answer
  local _, note = s:title_tick(120, true)
  assert(s:take_inject() == 1 and mem.read16(t + 10) == 0, "A on CONTINUE")
  assert(note == nil, note)
  -- the host's own pick, another than the one asked: told
  s:on_tm("title")
  s:_menu_gate(0); s:_menu_gate(1)
  s:title_tick(150, true)
  s:on_tm("new")
  local _, other = s:title_tick(170, true)
  assert(other == S("note.new_same"), tostring(other))
end

-- a partner with no save on its device ("Delete game" there) picks NEW GAME: a game that has a
-- save is not dragged into it, its player is told once and picks; a game with none follows as before; the pick says it has no save
function T.a_new_game_of_a_partner_with_no_save_does_not_drag_a_saved_game()
  local mem = F.mem()
  mem.write32(A.gMain + 4, A.CB2_Title)
  local s = screen.new(mem)
  s.saved = true
  s:on_tm("new", nil, true)
  local _, note = s:title_tick(50, true)
  assert(s.want == nil and s:take_inject() == 0, "not followed")
  assert(note and note == S("note.peer_nosave"), tostring(note))
  s:on_tm("new", nil, true)
  local _, again = s:title_tick(60, true)
  assert(again == nil and s.want == nil, "told once")
  s:on_tm("ask", "new", true) -- the same as a guest's ask (the host does not take it)
  assert(s.want == nil and s.reply == nil)
  -- with a save but the partner said nothing (an older build): followed as before
  local s2 = screen.new(mem)
  s2.saved = true
  s2:on_tm("new")
  assert(s2.want == "new")
  -- no save here either: followed (both start over)
  local s3 = screen.new(mem)
  s3.saved = false
  s3:on_tm("new", nil, true)
  assert(s3.want == "new")
  -- a new round at the title: told again
  s:on_tm("title"); s:on_tm("new", nil, true)
  local _, third = s:title_tick(70, true)
  assert(third ~= nil)
  -- this game with no save: its NEW GAME pick says so
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  local g = screen.new(mem)
  g.saved = false
  g:title_tick(100, true)
  local t = task(mem, 0, A.Task_HandleMainMenuInput, { 0, 0 })
  g:title_tick(101, true)
  mem.write32(t, A.Task_HandleMainMenuAPressed)
  local out = g:title_tick(102, true)
  assert(out and out.a == "new" and out.ns == true, out and out.a)
  local h = screen.new(mem) -- a game with a save: no flag
  h.saved = true
  mem.write32(t, A.Task_HandleMainMenuInput); mem.write16(t + 8, 1); mem.write16(t + 10, 1)
  h:title_tick(200, true)
  mem.write32(t, A.Task_HandleMainMenuAPressed)
  local o2 = h:title_tick(201, true)
  assert(o2 and o2.a == "new" and o2.ns == nil, o2 and o2.a)
end

-- a game in the overworld running the script at `ptr` (status 0 running, 1 waiting)
local function scene(ptr, status)
  local mem = F.mem()
  mem.write32(A.gMain + 4, A.CB2_Overworld)
  mem.write8(A.ctx_status, status or 0)
  mem.write32(A.ctx + 8, ptr)
  return mem, screen.new(mem)
end
local function printer(mem, state) mem.write8(A.printer0 + 0x1B, state and 1 or 0); mem.write8(A.printer0 + 0x1C, state or 0) end

-- own_text_auto: the same box again (the same NPC talked to a second time) waits its full time again, not pressed at once
function T.the_same_box_again_waits_its_time_again()
  local env = F.rom_env()
  local m = env.mem
  local s = screen.new(m)
  s.auto = 300
  m.write32(A.gMain + 4, A.CB2_Overworld)
  local function talk(from)
    m.write8(A.ctx_status, 0); m.write32(A.ctx + 8, 0x08200000); printer(m, 1)
    local pressed
    for f = from, from + 400 do
      s:scene_tick(f, false)
      if s:take_inject() ~= 0 then pressed = f - from; break end
    end
    printer(m, nil); m.write8(A.ctx_status, 2)
    s:scene_tick(from + 401, false)
    return pressed
  end
  assert(talk(10) == 300, "the first time")
  local again = talk(2000)
  assert(again == 300, "the second time: " .. tostring(again))
end

-- One player saw a box alone, then both reach the same one: the two keys agree and one's press advances the other's
function T.a_box_one_game_saw_before_still_syncs()
  local g = {}
  for i = 1, 2 do
    local env = F.rom_env()
    g[i] = { m = env.mem, s = screen.new(env.mem) }
    g[i].m.write32(A.gMain + 4, A.CB2_Overworld)
  end
  local function box(x, frame) x.m.write8(A.ctx_status, 0); x.m.write32(A.ctx + 8, 0x08200000); printer(x.m, 1); return x.s:scene_tick(frame, true) end
  local function over(x, frame) printer(x.m, nil); x.m.write8(A.ctx_status, 2); return x.s:scene_tick(frame, true) end
  assert(box(g[1], 10) == nil and over(g[1], 20) == nil) -- alone
  g[1].s.shared, g[2].s.shared = true, true
  box(g[1], 100); box(g[2], 100)
  local out = over(g[1], 110)
  assert(out and out.t == "ta")
  g[2].s:on_ta(out.k, nil, 111)
  box(g[2], 112)
  assert(g[2].s:take_inject() ~= 0, "the partner's press reaches the same box: " .. out.k .. " / " .. g[2].s.last.key)
end

-- One player saw a box alone, as the last thing of a script, then both reach the same one in a shared scene that waits for
-- both: the two keys are the same, or each game would wait for ever for a press the other sends under another key
function T.a_last_box_one_game_saw_alone_still_waits_for_both()
  local g = {}
  for i = 1, 2 do
    local env = F.rom_env()
    g[i] = { m = env.mem, s = screen.new(env.mem) }
    g[i].m.write32(A.gMain + 4, A.CB2_Overworld)
    g[i].s.mode = "both"
  end
  local function box(x, frame) x.m.write8(A.ctx_status, 0); x.m.write32(A.ctx + 8, 0x08200000); printer(x.m, 1); return x.s:scene_tick(frame, true) end
  box(g[1], 10)
  printer(g[1].m, nil); g[1].m.write8(A.ctx_status, 2); g[1].s:scene_tick(20, true)
  g[1].s.shared, g[2].s.shared = true, true
  box(g[1], 100); box(g[2], 100)
  assert(g[1].s.last.key == g[2].s.last.key, g[1].s.last.key .. " / " .. g[2].s.last.key)
  g[1].s:filter(0); g[2].s:filter(0); g[1].s:filter(1); g[2].s:filter(1)
  local a, b = box(g[1], 101), box(g[2], 101)
  assert(a and a.t == "tb" and b and b.t == "tb")
  g[1].s:on_tb(b.k, b.r, 102, b.n); g[2].s:on_tb(a.k, a.r, 102, a.n)
  box(g[1], 103); box(g[2], 103)
  assert(g[1].s:take_inject() ~= 0 and g[2].s:take_inject() ~= 0, "both games advance")
end

function T.a_box_advanced_in_one_game_advances_in_the_other()
  local ma, a = scene(0x08123456)
  local mb, b = scene(0x08123456)
  a.shared, b.shared = true, true
  printer(ma, 2); printer(mb, 0) -- A waits at the \p, B still prints
  assert(a:scene_tick(1, true) == nil and b:scene_tick(1, true) == nil)
  printer(ma, 0) -- A's player pressed A
  local out = a:scene_tick(2, true)
  assert(out and out.t == "ta" and out.k:find(":box:0$") and out.r == nil, out and out.k)
  b:on_ta(out.k, out.r, 2)
  b:scene_tick(2, true)
  assert(b:take_inject() == 1, "B still prints and A is past that box: A is held (the game's speed-up), B catches up")
  printer(mb, 2)
  b:scene_tick(3, true)
  assert(b:take_inject() == 0, "the box is ready one frame after the hold: A is released first (GAP)")
  b:scene_tick(4, true)
  assert(b:take_inject() == 1, "B reaches the same box: A is pressed")
  printer(mb, 0)
  assert(b:scene_tick(5, true) == nil, "the injected advance is not sent back")
  b:scene_tick(6, true)
  assert(b:take_inject() == 0, "nothing left to catch up: B prints at its own pace")
  b:on_ta(out.k, nil, 6)
  assert(next(b.adv) == nil, "an advance for a box B already passed is old news")
  -- the next \p of the same message is another box (sub 1)
  printer(ma, 2); a:scene_tick(5, true); printer(ma, 0)
  local o2 = a:scene_tick(6, true)
  assert(o2.k:find(":box:1$") and o2.k ~= out.k)
  -- then waitbuttonpress
  ma.write8(A.ctx + 1, 2); ma.write32(A.ctx + 4, A.WaitForAorBPress); ma.write32(A.ctx + 8, 0x08123457)
  a:scene_tick(7, true)
  ma.write8(A.ctx + 1, 1)
  local o3 = a:scene_tick(8, true)
  assert(o3 and o3.k:find("^8123457.*:box:0$"))
end

function T.only_the_same_point_and_together()
  local ma, a = scene(0x08123456)
  local mb, b = scene(0x08999999) -- B is in another script
  a.shared, b.shared = true, true
  printer(ma, 2); a:scene_tick(1, true); printer(ma, 0)
  local out = a:scene_tick(2, true)
  b:on_ta(out.k, nil, 2)
  printer(mb, 2); b:scene_tick(3, true)
  assert(b:take_inject() == 0, "another script: B's box is B's")
  -- the same point but not together: nothing sent, nothing pressed
  local mc, c = scene(0x08123456)
  c.shared = true
  printer(mc, 2); c:scene_tick(1, false); printer(mc, 0)
  assert(c:scene_tick(2, false) == nil)
  local md, d = scene(0x08123456)
  d.shared = true
  d:on_ta(out.k, nil, 2); printer(md, 2); d:scene_tick(3, false)
  assert(d:take_inject() == 0)
  -- an advance that came while this game ran no script is dropped after KEEP frames (in a script it lasts until the script ends)
  local me, e = scene(0x08123456, 2)
  e.shared = true
  e:on_ta(out.k, nil, 2); e:scene_tick(2 + screen.KEEP + 1, true)
  me.write8(A.ctx_status, 0); printer(me, 2); e:scene_tick(2 + screen.KEEP + 2, true)
  assert(e:take_inject() == 0)
  local mf, f = scene(0x08123456)
  f.shared = true
  f:on_ta(out.k, nil, 2); printer(mf, 2); f:scene_tick(2 + screen.KEEP + 1, true)
  assert(f:take_inject() == 1, "in a script the advance waits as long as it takes")
end

-- Outside a shared scene both players may talk to the same NPC, at once or one after the other: each reads and answers for
-- themselves. Nothing is sent, and an older partner's message neither turns the page, nor answers the menu, nor speeds the text up.
function T.an_npc_both_talk_to_is_read_and_answered_by_each_one()
  for _, mode in ipairs({ "either", "both" }) do
    local ma, a = scene(0x08200000, 1)
    local mb, b = scene(0x08200000, 1)
    a.mode, b.mode = mode, mode
    printer(ma, 2); printer(mb, 2)
    a:scene_tick(1, true); b:scene_tick(1, true)
    local kbox = a.last.key
    printer(ma, 0)
    assert(a:scene_tick(2, true) == nil, mode .. ": A's page is not told")
    b:on_ta(kbox, nil, 2) -- an older version tells it
    b:scene_tick(3, true)
    assert(b:take_inject() == 0, mode .. ": B still reads the page")
    printer(mb, 0)
    b:scene_tick(4, true)
    b:on_ta("8200009:box:0", nil, 4)
    b:scene_tick(5, true)
    assert(b:take_inject() == 0, mode .. ": B's text keeps its own speed")
    local ta = task(ma, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
    task(mb, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
    a:scene_tick(6, true); b:scene_tick(6, true)
    local kmenu = a.last.key
    assert(kmenu:find(":yesno:") and b.last.key == kmenu)
    ma.write8(ta + 4, 0); ma.write8(A.ctx_status, 0); ma.write16(A.gSpecialVar_Result, 0) -- A says NO
    assert(a:scene_tick(7, true) == nil, mode .. ": A's answer is not told")
    b:on_ta(kmenu, 0, 7)
    b:scene_tick(8, true)
    assert(b:take_inject() == 0, mode .. ": B's menu waits for B's own answer")
  end
end

-- The last box of a shared scene: the script ends on the same frame the box closes, and the partner still hears it
function T.the_last_box_of_a_shared_scene_is_told()
  local ma, a = scene(0x08123456)
  a.shared = true
  printer(ma, 2); a:scene_tick(1, true)
  printer(ma, nil); ma.write8(A.ctx_status, 2); a.shared = false
  local out = a:scene_tick(2, true)
  assert(out and out.t == "ta" and out.k:find(":box:0$"))
end

-- Two games at the same yes/no of a shared scene, ready for input (host = A). Menus wait for both answers in either dialogue mode.
local function yesno_pair(conflict, mode)
  local ma, a = scene(0x08200000, 1)
  local mb, b = scene(0x08200000, 1)
  a.host, a.mode, b.mode = true, mode or "either", mode or "either"
  a.shared, b.shared = true, true
  a.conflict, b.conflict = conflict or "agree", conflict or "agree"
  task(ma, 3, A.Task_HandleYesNoInput, { 0, 0, 5 }); task(mb, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
  a:scene_tick(1, true); b:scene_tick(1, true)
  return ma, a, mb, b
end
-- the player of g (memory m) moves the cursor to item `cur` (0 YES, 1 NO) and presses A; returns the tb it sends
local function answer(m, g, cur, frame)
  m.write8(A.sMenu + 2, cur)
  g:filter(0); assert(g:filter(1) == 1, "the press is kept from the game")
  local out, note = g:scene_tick(frame, true)
  return out, note
end

function T.menus_wait_for_both_in_either_mode_and_equal_answers_apply()
  local ma, a, mb, b = yesno_pair("agree", "either")
  local oa = answer(ma, a, 1, 2) -- A: NO
  assert(oa and oa.t == "tb" and oa.r == 0 and oa.n == 0 and a.waiting and a:take_inject() == 0, "no ta: the menu waits for the partner")
  b:on_tb(oa.k, oa.r, 2, oa.n)
  b:scene_tick(3, true)
  assert(b:take_inject() == 0, "B has not answered: B's menu stays")
  local ob = answer(mb, b, 1, 4) -- B: NO too
  assert(ob.r == 0 and b:take_inject() == 1 and mb.read8(A.sMenu + 2) == 1, "B has both answers: NO applies")
  a:on_tb(ob.k, ob.r, 4, ob.n)
  local _, note = a:scene_tick(5, true)
  assert(a:take_inject() == 1 and ma.read8(A.sMenu + 2) == 1 and note == nil, "the same in A, no notice")
  -- a menu that ended is not announced with a ta
  ma.write8(A.ctx_status, 2); mb.write8(A.ctx_status, 2)
  assert(a:scene_tick(6, true) == nil and b:scene_tick(6, true) == nil)
end

function T.different_answers_in_agree_mode_are_asked_again_until_they_match()
  local ma, a, mb, b = yesno_pair("agree")
  local oa = answer(ma, a, 0, 2) -- A: YES
  local ob = answer(mb, b, 1, 2) -- B: NO
  b:on_tb(oa.k, oa.r, 3, oa.n); a:on_tb(ob.k, ob.r, 3, ob.n)
  local _, na = a:scene_tick(3, true)
  local _, nb = b:scene_tick(3, true)
  assert(na == S("note.answer_differ") and nb == na, "both are told")
  assert(a:take_inject() == 0 and b:take_inject() == 0 and not a.mine and not b.mine and not a.waiting, "nothing applies, both answer again")
  assert(ma.read8(A.sMenu + 2) == 0 and mb.read8(A.sMenu + 2) == 1, "the cursors stay where each player left them")
  -- round 2: B answers first and the messages cross; the old answers do not count
  local ob2 = answer(mb, b, 0, 4) -- B: YES
  assert(ob2.n == 1)
  a:on_tb(ob2.k, ob2.r, 5, ob2.n)
  local oa2, na2 = answer(ma, a, 1, 5) -- A: NO again (still different; B's answer was already there)
  assert(oa2.n == 1)
  b:on_tb(oa2.k, oa2.r, 6, oa2.n)
  local _, nb2 = b:scene_tick(6, true)
  assert(na2 and nb2 and a:take_inject() == 0 and b:take_inject() == 0, "still different: asked again")
  -- round 3: both YES
  local oa3 = answer(ma, a, 0, 7); local ob3 = answer(mb, b, 0, 7)
  assert(oa3.n == 2 and ob3.n == 2)
  a:on_tb(ob3.k, ob3.r, 8, ob3.n); b:on_tb(oa3.k, oa3.r, 8, oa3.n)
  local _, n3 = a:scene_tick(8, true); b:scene_tick(8, true)
  assert(n3 == nil and a:take_inject() == 1 and b:take_inject() == 1 and ma.read8(A.sMenu + 2) == 0 and mb.read8(A.sMenu + 2) == 0, "YES applies in both")
end

function T.a_late_first_answer_does_not_hide_the_mismatch()
  -- B saw the mismatch and answered again (n = 1) before A looked at B's first answer (n = 0): both arrive together
  local ma, a, mb, b = yesno_pair("agree")
  local oa = answer(ma, a, 0, 2)
  local ob = answer(mb, b, 1, 2)
  b:on_tb(oa.k, oa.r, 3, oa.n); b:scene_tick(3, true)
  local ob2 = answer(mb, b, 0, 4)
  a:on_tb(ob.k, ob.r, 5, ob.n); a:on_tb(ob2.k, ob2.r, 5, ob2.n)
  local _, note = a:scene_tick(5, true)
  assert(note and a:take_inject() == 0 and a.round[oa.k] == 1, "A sees the mismatch of round 0 and starts round 1")
  local oa2 = answer(ma, a, 0, 6)
  assert(oa2.n == 1 and a:take_inject() == 1, "B's YES of round 1 was already there: YES and YES apply")
end

function T.a_cancelled_multiple_choice_is_an_answer()
  local ma, a = scene(0x08200000, 1)
  local mb, b = scene(0x08200000, 1)
  a.host, a.conflict, b.conflict, a.shared, b.shared = true, "agree", "agree", true, true
  task(ma, 3, A.Task_HandleMultichoiceInput, { 0, 0, 0, 0, 0 }); task(mb, 3, A.Task_HandleMultichoiceInput, { 0, 0, 0, 0, 0 })
  a:scene_tick(1, true); b:scene_tick(1, true)
  ma.write8(A.sMenu + 2, 2); a:filter(0); assert(a:filter(1) == 1) -- A picks item 2
  mb.write8(A.sMenu + 2, 0); b:filter(0); assert(b:filter(2) == 2) -- B cancels with B
  local oa, ob = a:scene_tick(2, true), b:scene_tick(2, true)
  assert(oa.r == 2 and ob.r == 127)
  a:on_tb(ob.k, ob.r, 3, ob.n)
  local _, note = a:scene_tick(3, true)
  assert(note and a:take_inject() == 0, "item 2 against a cancel differ")
  -- both cancel: B is pressed in both games
  a:filter(0); assert(a:filter(2) == 2)
  local oa2 = a:scene_tick(4, true)
  b:filter(0); b:on_tb(oa.k, oa.r, 4, 0); local _ = b:scene_tick(4, true) -- B saw the mismatch
  b:filter(0); assert(b:filter(2) == 2)
  local ob2 = b:scene_tick(5, true)
  a:on_tb(ob2.k, ob2.r, 5, ob2.n); a:scene_tick(5, true)
  assert(oa2.r == 127 and ob2.r == 127 and a:take_inject() == 2, "both cancelled: B in the game")
end

-- rr41 Puzzle Battle: the script shows the same multiple choice again after a screen of its own (the party menu), at the same
-- script position. The second visit has a key of its own: the first one's is passed, and a partner answer under it was dropped
function T.a_shared_menu_the_script_comes_back_to_waits_for_both_again()
  local ma, a = scene(0x08200000, 1)
  local mb, b = scene(0x08200000, 1)
  a.host, a.conflict, b.conflict, a.shared, b.shared = true, "agree", "agree", true, true
  task(ma, 3, A.Task_HandleMultichoiceInput, { 0, 0, 0, 0, 0 }); task(mb, 3, A.Task_HandleMultichoiceInput, { 0, 0, 0, 0, 0 })
  a:scene_tick(1, true); b:scene_tick(1, true)
  local oa, ob = answer(ma, a, 0, 2), answer(mb, b, 0, 2)
  a:on_tb(ob.k, ob.r, 3, ob.n); b:on_tb(oa.k, oa.r, 3, oa.n)
  a:scene_tick(3, true); b:scene_tick(3, true)
  assert(a:take_inject() == 1 and b:take_inject() == 1, "the first visit: item 0 applies in both")
  -- the party menu: no wait while the screen is not the field; the script stays where it is
  for _, m in ipairs({ ma, mb }) do m.write32(A.gMain + 4, 0x0811EBA1) end
  a:scene_tick(4, true); b:scene_tick(4, true)
  for _, m in ipairs({ ma, mb }) do m.write32(A.gMain + 4, A.CB2_Overworld) end
  a:scene_tick(5, true); b:scene_tick(5, true)
  assert(a.last.key ~= oa.k and a.last.key == b.last.key, "the second visit has a key of its own, the same in both games")
  local oa2, ob2 = answer(ma, a, 1, 6), answer(mb, b, 1, 6)
  assert(oa2.k == ob2.k and oa2.k ~= oa.k)
  a:on_tb(ob2.k, ob2.r, 7, ob2.n); b:on_tb(oa2.k, oa2.r, 7, oa2.n)
  a:scene_tick(7, true); b:scene_tick(7, true)
  assert(a:take_inject() == 1 and b:take_inject() == 1 and not a.waiting and not b.waiting, "the second visit: item 1 applies in both")
  -- a late message of the first visit is old news
  b:on_tb(oa.k, 0, 8, 0)
  assert(b.pp[oa.k] == nil)
end

-- A script list menu (FireRed's special ListMenu; Radical Red's start region question): its task keeps the list's own task in
-- data[14], whose data is pret's struct ListMenu. 8 items, ids 0 to 7, 6 shown
local LIST_TASK, ITEMS = 0x080CBB29, 0x02002000
local function list_menu(m)
  screen.A.Task_ListMenuHandleInput = LIST_TASK
  task(m, 3, LIST_TASK, { 6, 8, 1, 1, 6, 11, 1, 0, 0, 0, 0, 0, 5, 1, 4, 3 })
  local l = task(m, 4, 0x08106ECD) + 8
  m.write32(l, ITEMS); m.write16(l + 0x0C, 8); m.write16(l + 0x0E, 6); m.write16(l + 0x18, 0); m.write16(l + 0x1A, 0)
  for i = 0, 7 do m.write32(ITEMS + 8 * i + 4, i) end
  return l
end
local function list_pair(conflict, knows)
  local ma, a = scene(0x08200000, 1)
  local mb, b = scene(0x08200000, 1)
  a.host, a.shared, b.shared, a.conflict, b.conflict = true, true, true, conflict, conflict
  a:on_ts("game", true, nil, knows); b:on_ts("game", true, nil, knows)
  local la, lb = list_menu(ma), list_menu(mb)
  a:scene_tick(1, true); b:scene_tick(1, true)
  return a, la, b, lb, ma, mb
end
-- the player moves the list to scroll/row and presses `key` (1 A, 2 B); returns the tb it sends
local function pick(g, m, l, scroll, row, key, frame)
  m.write16(l + 0x18, scroll); m.write16(l + 0x1A, row)
  g:filter(0); assert(g:filter(key) == key, "the press is kept from the game")
  return (g:scene_tick(frame, true))
end

function T.a_list_menu_of_a_shared_scene_waits_for_both()
  local a, la, b, lb, ma, mb = list_pair("agree", true)
  local oa = pick(a, ma, la, 0, 0, 1, 2)
  assert(oa and oa.t == "tb" and oa.r == 0 and a:take_inject() == 0 and a.waiting, "A waits for B")
  local ob = pick(b, mb, lb, 0, 1, 1, 3)
  assert(ob.r == 1)
  a:on_tb(ob.k, ob.r, 4, ob.n); b:on_tb(oa.k, oa.r, 4, oa.n)
  local _, na = a:scene_tick(4, true)
  local _, nb = b:scene_tick(4, true)
  assert(na == S("note.answer_differ") and nb == na and a:take_inject() == 0 and b:take_inject() == 0, "different items: neither applies")
  oa, ob = pick(a, ma, la, 0, 0, 2, 20), pick(b, mb, lb, 0, 0, 2, 20)
  assert(oa.r == 127 and ob.r == 127, "B cancels the list")
  a:on_tb(ob.k, ob.r, 21, ob.n); b:on_tb(oa.k, oa.r, 21, oa.n)
  a:scene_tick(21, true); b:scene_tick(21, true)
  assert(a:take_inject() == 2 and b:take_inject() == 2, "both cancel: B in both games")
end

function T.the_hosts_list_answer_is_put_under_the_guests_cursor()
  local a, la, b, lb, ma, mb = list_pair("host", true)
  local oa, ob = pick(a, ma, la, 2, 5, 1, 2), pick(b, mb, lb, 0, 0, 1, 2)
  assert(oa.r == 7 and ob.r == 0)
  a:on_tb(ob.k, ob.r, 3, ob.n); b:on_tb(oa.k, oa.r, 3, oa.n)
  a:scene_tick(3, true); b:scene_tick(3, true)
  assert(a:take_inject() == 1 and b:take_inject() == 1)
  assert(mb.read16(lb + 0x18) == 2 and mb.read16(lb + 0x1A) == 5, "item 7, below the rows shown: scrolled to it")
end

-- An older client goes past a list without a word: waiting for its answer there would stop both games
function T.a_list_menu_is_the_players_own_with_a_partner_that_does_not_wait_at_it()
  local a, la, _, _, ma = list_pair("agree", nil)
  ma.write16(la + 0x1A, 0)
  a:filter(0); assert(a:filter(1) == 0 and a:scene_tick(2, true) == nil)
end

function T.a_menu_outside_a_shared_scene_does_not_wait()
  local ma, a = scene(0x08200000, 1)
  task(ma, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
  a.mode, a.conflict = "either", "agree"
  a:scene_tick(1, true)
  ma.write8(A.sMenu + 2, 1)
  assert(a:filter(1) == 0, "an NPC's menu: the player's press goes to the game")
  ma.write8(A.ctx_status, 0); ma.write16(A.gSpecialVar_Result, 0)
  assert(a:scene_tick(2, true) == nil, "and the answer is this player's alone")
end

-- An own menu (screen.OWN, lua/data/menus.lua: the lab's "give a nickname?"): inside a shared scene each player answers alone;
-- the press goes to the game, no answer is sent and the partner's is never applied
function T.an_own_menu_of_a_shared_scene_is_answered_alone()
  local key = next(screen.OWN)
  assert(key, "lua/data/menus.lua lists the lab's nickname menu")
  local ma, a, mb, b = yesno_pair("agree", "either")
  for _, m in ipairs({ ma, mb }) do m.write8(A.ctx, 1); m.write32(A.ctx + 0xC, key) end -- a msgbox: the menu's return on top
  a:scene_tick(2, true); b:scene_tick(2, true)
  assert(a.last.own and b.last.own, "the wait is the own menu")
  ma.write8(A.sMenu + 2, 0)
  a:filter(0)
  assert(a:filter(1) == 0, "A's YES goes to the game")
  ma.write8(A.ctx_status, 0); ma.write16(A.gSpecialVar_Result, 1)
  assert(a:scene_tick(3, true) == nil, "no ta: the answer is A's alone")
  b:on_ta(b.last.key, 1, 3) -- (as if a ta came for the same menu)
  b:scene_tick(4, true)
  assert(b:take_inject() == 0, "B's menu stays for B's own answer")
  mb.write8(A.sMenu + 2, 1)
  b:filter(0)
  assert(b:filter(1) == 0 and not b.waiting, "B's NO goes to the game, nobody waits")
end

local OWN_M, OWN_J, JOIN_PTR = 0x08300010, 0x08300050, 0x08300058
local function own_pair(mode)
  screen.OWN[OWN_M] = { join = OWN_J, wait = JOIN_PTR }
  local ma, a = scene(OWN_M, 1)
  local mb, b = scene(OWN_M, 1)
  a.host, a.mode, b.mode, a.shared, b.shared, a.who, b.who = true, mode or "either", mode or "either", true, true, "Player 2", "Player 1"
  task(ma, 3, A.Task_HandleMultichoiceInput, { 0, 0, 0, 0, 0 }); task(mb, 3, A.Task_HandleMultichoiceInput, { 0, 0, 0, 0, 0 })
  a:scene_tick(1, true); b:scene_tick(1, true)
  return ma, a, mb, b
end
local function close_menu(m, ptr, r) m.write8(A.gTasks + 3 * 0x28 + 4, 0); m.write8(A.ctx_status, 0); m.write16(A.gSpecialVar_Result, r); m.write32(A.ctx + 8, ptr) end

function T.an_own_multichoice_is_answered_alone_and_its_ways_are_private_until_the_join()
  local ma, a, mb, b = own_pair("both")
  assert(a.last.own and a.last.kind == "multi", "the multiple choice is own")
  ma.write8(A.sMenu + 2, 2); a:filter(0)
  assert(a:filter(1) == 0, "A's choice goes to the game")
  close_menu(ma, 0x08300020, 2)
  assert(a:scene_tick(2, true) == nil, "no ta")
  assert(a.own_until and a.own_until.wait == JOIN_PTR, "A's own way until the join's wait")
  -- a box on A's own way, in "both" dialogue mode: private (A's press goes to the game, nothing is sent)
  ma.write8(A.ctx_status, 1); printer(ma, 2)
  a:scene_tick(3, true)
  assert(a.last.private and not a:_both_wait(a.last))
  a:filter(0)
  assert(a:filter(1) == 0, "the private box takes A's own press")
  printer(ma, 0); ma.write32(A.ctx + 8, 0x08300030)
  assert(a:scene_tick(4, true) == nil, "no ta for a private box")
  -- the join's wait (a box) in A's game: waits for both, A is told once it pressed
  ma.write32(A.ctx + 8, JOIN_PTR); printer(ma, 2)
  a:scene_tick(5, true)
  assert(a.last.join, "the join's wait")
  a:filter(0); assert(a:filter(1) == 1, "A's press is kept")
  local oa, note = a:scene_tick(6, true)
  assert(oa and oa.t == "tb" and a.waiting and a:take_inject() == 0)
  assert(note == "Waiting for Player 2...", "the first one at the join is told")
  local _, again = a:scene_tick(7, true)
  assert(again == nil, "told once")
  -- B answered something else (its own), took a shorter way and reaches the join: B presses, both go on
  close_menu(mb, JOIN_PTR, 0)
  b:scene_tick(8, true)
  b:on_tb(oa.k, oa.r, 8, oa.n)
  mb.write8(A.ctx_status, 1); printer(mb, 2)
  b:scene_tick(9, true)
  assert(b.last.join and b.last.key == oa.k, "the same key in both games")
  b:filter(0); assert(b:filter(1) == 1)
  local ob, nb = b:scene_tick(10, true)
  assert(ob and ob.t == "tb" and nb == nil and b:take_inject() == 1, "B has both presses: B's box goes on, no wait text")
  a:on_tb(ob.k, ob.r, 10, ob.n)
  a:scene_tick(11, true)
  assert(a:take_inject() == 1, "and A's")
  printer(ma, 0); ma.write32(A.ctx + 8, 0x08300070); a:scene_tick(12, true)
  assert(a.own_until == nil, "past the join: shared again")
  screen.OWN[OWN_M] = nil
end

-- The partner's shared scene ended while this player waits for both in it (their ways parted earlier and the
-- partner's never came to this wait): its end ("te") lets this player's press go through instead of waiting for ever
function T.a_wait_for_both_goes_on_alone_once_the_partners_scene_ended()
  local ma, a, mb, b = own_pair("either")
  close_menu(ma, 0x08300020, 2); a:scene_tick(2, true)
  ma.write32(A.ctx + 8, JOIN_PTR); ma.write8(A.ctx_status, 1); printer(ma, 2)
  a:scene_tick(3, true)
  a:filter(0); assert(a:filter(1) == 1)
  local _, note = a:scene_tick(4, true)
  assert(a.waiting and note == "Waiting for Player 2...", "A waits at the join")
  -- B's way ended the scene before the join
  close_menu(mb, 0x08300090, 0); mb.write8(A.ctx_status, 2)
  b:scene_tick(5, true)
  assert(b.ended == true, "B's shared scene ended: B sends te")
  b:scene_tick(6, true)
  assert(b.ended == false, "once")
  a:on_te(6)
  a:scene_tick(7, true)
  assert(a:take_inject() == 1, "A's press goes through")
  -- a new scene in A's game forgets that end
  a:on_te(8); ma.write8(A.ctx_status, 2); a:scene_tick(9, true); ma.write8(A.ctx_status, 1); a:scene_tick(10, true)
  assert(a.peer_end == nil, "an end of the scene before is no reason not to wait in the next one")
  screen.OWN[OWN_M] = nil
end

function T.an_own_menu_that_is_the_join_of_the_one_before_hands_over()
  local ma, a = own_pair("either")
  local second = 0x08300100
  screen.OWN[JOIN_PTR] = { join = 0x08300110, wait = second }
  close_menu(ma, 0x08300020, 0); a:scene_tick(2, true)
  assert(a.own_until.wait == JOIN_PTR)
  ma.write32(A.ctx + 8, JOIN_PTR); ma.write8(A.ctx_status, 1); ma.write8(A.gTasks + 3 * 0x28 + 4, 1)
  a:scene_tick(3, true)
  assert(a.last.own and not a.last.join, "the join is an own menu itself")
  close_menu(ma, 0x08300108, 1); a:scene_tick(4, true)
  assert(a.own_until.wait == second, "its own join takes over")
  -- an own menu met on the private way keeps the first one's join
  screen.OWN[0x08300108] = { join = 0, wait = 0 }
  ma.write32(A.ctx + 8, 0x08300108); ma.write8(A.ctx_status, 1); ma.write8(A.gTasks + 3 * 0x28 + 4, 1)
  a:scene_tick(5, true); close_menu(ma, 0x08300109, 0); a:scene_tick(6, true)
  assert(a.own_until.wait == second)
  -- the script ends: nothing is kept
  ma.write8(A.ctx_status, 2); a:scene_tick(7, true)
  assert(a.own_until == nil)
  screen.OWN[OWN_M], screen.OWN[JOIN_PTR], screen.OWN[0x08300108] = nil, nil, nil
end

function T.in_host_mode_the_hosts_answer_counts_in_either_dialogue_mode()
  local ma, a, mb, b = yesno_pair("host", "either")
  local ob = answer(mb, b, 1, 2) -- the guest: NO
  assert(b.waiting and b:take_inject() == 0)
  a:on_tb(ob.k, ob.r, 2, ob.n); a:scene_tick(2, true)
  assert(a:take_inject() == 0, "the host has not answered")
  local oa, note = answer(ma, a, 0, 3) -- the host: YES
  assert(oa.r == 1 and a:take_inject() == 1 and note == S("note.answer_host_counts"))
  b:on_tb(oa.k, oa.r, 3, oa.n)
  local _, nb = b:scene_tick(4, true)
  assert(b:take_inject() == 1 and mb.read8(A.sMenu + 2) == 0 and nb == S("note.answer_host_wins"), "the guest's game takes YES")
end

function T.the_scene_ending_forgets_the_partners_advances()
  local mb, b = scene(0x08123456)
  b:scene_tick(1, true)
  b:on_ta("x:box:0", nil, 1)
  mb.write8(A.ctx_status, 2)
  b:scene_tick(2, true)
  assert(next(b.adv) == nil)
end

-- "both" dialogue mode: a press is kept from the game until the partner pressed too; then each game presses the box
function T.wait_for_both_holds_the_box_until_both_pressed()
  local ma, a = scene(0x08123456)
  local mb, b = scene(0x08123456)
  a.mode, b.mode, a.host = "both", "both", true
  a.shared, b.shared = true, true
  printer(ma, 2); printer(mb, 2)
  a:scene_tick(1, true); b:scene_tick(1, true)
  assert(a:filter(1) == 1, "A's press is taken off the game's read")
  assert(a:filter(1) == 1 and a.mine and a.mine.key:find(":box:0$"), "held: still taken off, one press")
  local out = a:scene_tick(2, true)
  assert(out and out.t == "tb" and out.k == a.mine.key and a.waiting, "sent to the partner, A waits")
  a:filter(0)
  assert(a:take_inject() == 0, "nothing pressed in A yet")
  b:on_tb(out.k, out.r, 2)
  b:scene_tick(3, true)
  assert(b:take_inject() == 0 and not b.waiting, "B's player has not pressed: B's box stays")
  assert(b:filter(2) == 2, "B's B counts as a press too")
  local ob = b:scene_tick(4, true)
  assert(ob and ob.t == "tb" and b:take_inject() == 1, "B pressed: B sends it and presses its own box")
  a:on_tb(ob.k, ob.r, 4)
  a:scene_tick(5, true)
  assert(a:take_inject() == 1 and not a.waiting, "A has both presses: A's box advances")
  printer(ma, 0); printer(mb, 0)
  assert(a:scene_tick(6, true) == nil and b:scene_tick(6, true) == nil, "no either-mode ta in this mode")
  -- not together: nothing is taken off the read
  local mc, c = scene(0x08123456)
  c.mode, c.shared = "both", true; printer(mc, 2); c:scene_tick(1, false)
  assert(c:filter(1) == 0)
end

-- "both" mode outside a shared scene (an NPC's chat or a sign only this game runs): nobody to wait for
function T.wait_for_both_does_not_hold_a_script_only_this_game_runs()
  local ma, a = scene(0x08123456)
  a.mode, a.host = "both", true
  printer(ma, 2)
  a:scene_tick(1, true)
  assert(a:filter(1) == 0 and not a.mine, "the press goes to the game")
  printer(ma, 0)
  assert(a:scene_tick(2, true) == nil and a.waiting == false, "advanced alone, and only here")
  -- a button wait and a menu too
  local mb, b = scene(0x08123457, 1)
  b.mode = "both"
  task(mb, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
  b:scene_tick(1, true)
  assert(b:filter(1) == 0 and not b.mine)
end

function T.wait_for_both_menus_take_the_hosts_answer()
  local ma, a = scene(0x08200000, 1)
  local mb, b = scene(0x08200000, 1)
  a.mode, b.mode, a.host = "both", "both", true
  a.shared, b.shared = true, true
  a.conflict, b.conflict = "host", "host"
  task(ma, 3, A.Task_HandleYesNoInput, { 0, 0, 5 }); task(mb, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
  a:scene_tick(1, true); b:scene_tick(1, true)
  mb.write8(A.sMenu + 2, 1); b:filter(1) -- the guest answers NO
  local ob = b:scene_tick(2, true)
  assert(ob.r == 0 and b.waiting and b:take_inject() == 0)
  a:on_tb(ob.k, ob.r, 2); a:scene_tick(2, true)
  assert(a:take_inject() == 0, "the host has not answered: its menu stays")
  ma.write8(A.sMenu + 2, 0); a:filter(1) -- the host answers YES
  local oa, note = a:scene_tick(3, true)
  assert(oa.r == 1 and a:take_inject() == 1 and ma.read8(A.sMenu + 2) == 0 and note == S("note.answer_host_counts"))
  b:on_tb(oa.k, oa.r, 3)
  local _, nb = b:scene_tick(4, true)
  assert(b:take_inject() == 1 and mb.read8(A.sMenu + 2) == 0 and nb == S("note.answer_host_wins"), "the guest's game takes YES")
end


-- ---- (1b) the intro: every screen before the game, Birch's speech, the boy/girl choice --------------------------------

function T.every_screen_before_the_game_moved_forward_is_sent_and_followed()
  local mem = F.mem()
  local s = screen.new(mem)
  mem.write32(A.gMain + 4, 0x0816CC01) -- the intro movie
  assert(s:title_tick(10, true) == nil and s.where == "pre")
  mem.write32(A.gMain + 4, A.CB2_Title) -- skipped by this player: the title comes in
  local out = s:title_tick(11, true)
  assert(out and out.t == "tm" and out.a == "title", "the first A in the intro reaches the partner")
  task(mem, 1, 0x080AAD65) -- the title waits for A/START (its logo skipped or done)
  out = s:title_tick(12, true)
  assert(out and out.a == "ready")
  -- the partner, still in its intro, follows with START until its game is on the title
  local mb = F.mem()
  local b = screen.new(mb)
  mb.write32(A.gMain + 4, 0x0816CEAD) -- the copyright screen
  b:title_tick(1, true)
  b:on_tm("title")
  b:title_tick(20, true)
  assert(b:take_inject() == 8, "START")
  mb.write32(A.gMain + 4, A.CB2_EndIntro)
  assert(b:title_tick(22, true) == nil and b:take_inject() == 0, "its own move is not sent back, nothing pressed between")
  mb.write32(A.gMain + 4, A.CB2_Title)
  b:title_tick(40, true)
  assert(b.want == nil and b:take_inject() == 0, "there: the follow ends")
  -- no partner: nothing sent, nothing followed
  local s2 = screen.new(mem)
  mem.write32(A.gMain + 4, 0x0816CC01); s2:title_tick(1, false)
  mem.write32(A.gMain + 4, A.CB2_Title)
  assert(s2:title_tick(2, false) == nil)
end

-- a game in Birch's speech at the step `func`, its box waiting (printer state 1) or printing (state 0)
local function speech(func, state)
  local mem = F.mem()
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  task(mem, 0, func)
  printer(mem, state)
  local s = screen.new(mem)
  s:title_tick(1, true)
  assert(s.stage == 5 and s.where == "speech")
  s.shared = true
  return s, mem
end

function T.a_speech_box_advanced_in_one_game_advances_in_the_other()
  local a, ma = speech(0x080309CD, 1)
  local b = speech(0x080309CD, 1)
  assert(a:scene_tick(10, true) == nil and b:scene_tick(10, true) == nil)
  printer(ma, 0) -- A advanced: the next page prints
  local out = a:scene_tick(11, true)
  assert(out and out.t == "ta" and out.k:find("^i80309cd:box:"), tostring(out and out.k))
  b:on_ta(out.k, nil, 11)
  b:scene_tick(12, true)
  assert(b:take_inject() == 1, "B's box advances too")
end

function T.text_held_fast_in_one_game_prints_fast_in_the_other()
  local a, ma = speech(0x080309CD, 0)
  a:filter(1) -- the player holds A while the box prints, from before it: the game does not speed it up
  a:scene_tick(9, true)
  assert(a:speed_msg() == nil, "held, but the text prints at normal speed: nothing to mirror")
  ma.write8(A.printer0 + 0x14, 0x11) -- a new press while printing: the game's sped-up state
  a:scene_tick(10, true)
  local th = a:speed_msg()
  assert(th and th.t == "th" and th.h == true and a:speed_msg() == nil, "sent once")
  a:filter(0); a:scene_tick(11, true)
  th = a:speed_msg()
  assert(th and th.h == false, "let go")
  local b = speech(0x080309CD, 0)
  b:on_th(true)
  b:scene_tick(20, true)
  assert(b:take_inject() == 1, "A held here too (the first after a released frame)")
  assert(b.mem.read8(A.printer0 + 0x14) & 0x10 ~= 0, "and the sped-up state set: fast even if its player held A already")
  b:filter(1)
  assert(b:speed_msg() == nil, "a state set by us is not sent back")
  b:scene_tick(21, true)
  assert(b:take_inject() == 1, "held: every frame, no gap")
  b:on_th(false)
  b:scene_tick(22, true)
  assert(b:take_inject() == 0)
  b:on_th(true)
  b:scene_tick(23, true)
  assert(b:take_inject() == 1 and b.holding, "held again")
  printer(b.mem, 1) -- its box waits: the held A is let go (a new press is what advances a box)
  b:scene_tick(24, true)
  assert(b:take_inject() == 0 and not b.holding)
  -- not together: nothing is mirrored and nothing sent
  local c = speech(0x080309CD, 0)
  c:filter(1); c:scene_tick(30, false)
  assert(c:speed_msg() == nil)
end

function T.wait_for_both_holds_a_speech_box()
  local a = speech(0x080309CD, 1)
  a.mode = "both"
  a:scene_tick(10, true)
  assert(a:filter(1) == 1, "the player's A is kept")
  local out = a:scene_tick(11, true)
  assert(out and out.t == "tb" and a:take_inject() == 0 and a.waiting)
  a:on_tb(out.k, nil, 12, 0)
  a:scene_tick(13, true)
  assert(a:take_inject() == 1, "both pressed: it advances")
end

local function gender_game(host)
  local s, mem = speech(A.Task_ChooseGender, nil)
  mem.write32(A.gSaveBlock2Ptr, 0x02024000)
  s.host = host
  s:scene_tick(5, true)
  s:gender_tick(5, true, "Player 1")
  return s, mem
end

function T.the_first_gender_confirmed_is_the_partners_only_choice()
  local s, mem = gender_game(false)
  s:on_ig(1)
  local out, note = s:gender_tick(30, true, "Player 1")
  assert(out == nil and note == nil, "told in the game, not by the portal")
  local trade = require("lib.trade")
  local want = "\xFC\x0F" .. trade.text(string.format(S("intro.gender_girl"), "Player 1")) .. "\xFF"
  assert(mem.readRange(A.gStringVar4, #want) == want, "the speech's box says it")
  assert(mem.read32(A.printer0) == A.gStringVar4 and mem.read8(A.printer0 + 0x1B) == 1, "printed from its start")
  assert(mem.read32(A.gTasks) == A.Task_WaitToShowGenderMenu, "the menu comes again once it has printed")
  mem.write32(A.gTasks, A.Task_ChooseGender) -- the game showed the menu again
  s:gender_tick(31, true, "Player 1")
  assert(mem.read32(A.gTasks) == A.Task_ChooseGender, "told once")
  assert(s:take_inject() == 128, "DOWN: the menu's own move")
  local _, again = s:gender_tick(35, true, "Player 1")
  assert(again == nil and s:take_inject() == 0, "RETRY frames between moves")
  assert(s:filter(64 | 1) == 64 | 1, "the player's UP and A are taken off while the cursor is on the boy")
  mem.write8(A.sMenu + 2, 1)
  assert(s:filter(1) == 0 and s:filter(128 | 1) == 128, "on the girl: A confirms it, DOWN/UP still off")
  mem.write8(0x02024000 + 8, 1)
  mem.write32(A.gTasks, A.Task_WhatsYourName)
  out = s:gender_tick(50, true, "Player 1")
  assert(out and out.t == "ig" and out.g == 1 and s.gender_mine == 1)
  assert(s:filter(1) == 0, "past the menu: nothing taken off")
end

-- The partner confirms while this player is at the menu: the menu is taken down to tell it and shown again. That is no choice of
-- this player (it was taken for the one the save block held: a host's boy, which then turned the guest's girl into a boy)
function T.the_menu_shown_again_to_tell_the_partners_gender_confirms_nothing()
  for _, host in ipairs({ true, false }) do
    local s, mem = gender_game(host)
    mem.write8(0x02024000 + 8, 0)
    s:gender_tick(29, true, "Player 2") -- at the menu, nobody has chosen
    s:on_ig(1)
    s:gender_tick(30, true, "Player 2")
    assert(mem.read32(A.gTasks) == A.Task_WaitToShowGenderMenu, "told, the menu comes again")
    local out = s:gender_tick(31, true, "Player 2")
    assert(out == nil and s.gender_mine == nil, "nothing confirmed: sent " .. tostring(out and out.g))
    mem.write32(A.gTasks, A.Task_ChooseGender)
    assert(s:gender_tick(32, true, "Player 2") == nil and s:take_inject() == 128, "the cursor goes to the partner's choice")
  end
end

-- Siblings = "mixed" (FireRed, LeafGreen): nothing is forced, the box is left alone, the siblings line is a notice
function T.mixed_siblings_force_nothing_and_say_the_line_once_both_genders_are_known()
  local trade = require("lib.trade")
  assert(screen.sibling_gender(1, true) == nil and screen.sibling_gender(1, false) == 1 and screen.sibling_gender(0) == 0)
  for _, c in ipairs({ { 0, 0, "bb" }, { 0, 1, "bg" }, { 1, 0, "gb" }, { 1, 1, "gg" } }) do -- guest: its own gender, the host's
    assert(screen.sibling_key("intro.gender_narrow", false, c[1], c[2]) == "intro.gender_narrow_mix_" .. c[3])
    assert(screen.sibling_key("intro.gender_narrow", false, c[1], c[2]) == "intro.gender_narrow_mix_" .. c[3])
    assert(require("data.text.en")["intro.gender_narrow_mix_" .. c[3]] and require("data.text.en")["intro.gender_narrow_mix_" .. c[3]])
  end
  assert(screen.sibling_key("intro.gender_narrow", true, 0, 1) == "intro.gender_narrow_host_girl" and screen.sibling_key("intro.gender_narrow", true, 1, 0) == "intro.gender_narrow_host")
  local s, mem = gender_game(false)
  s.mixed = true
  s:on_ig(1) -- the host chose the girl
  local out, note = s:gender_tick(30, true, "Player 1")
  assert(out == nil and note == nil, "the question is left as it is")
  assert(mem.read32(A.gTasks) == A.Task_ChooseGender and mem.readRange(A.gStringVar4, 2) ~= "\xFC\x0F", "no text of ours in the box")
  assert(s:take_inject() == 0, "the cursor is not moved")
  assert(s:filter(64 | 128 | 1) == 0, "nothing of the player's is taken off the read (the same-gender mode takes UP, DOWN and A)")
  mem.write8(0x02024000 + 8, 0) -- the guest picks the boy
  mem.write32(A.gTasks, A.Task_WhatsYourName)
  out, note = s:gender_tick(50, true, "Player 1")
  assert(out and out.t == "ig" and out.g == 0 and s.gender_mine == 0, "its own choice goes to the partner")
  assert(note == string.format(S("intro.gender_narrow_mix_bg"), "Player 1"):gsub("\n", " "), note)
  assert(mem.read8(0x02024000 + 8) == 0, "its choice stays, even against the host's")
  local _, again = s:gender_tick(51, true, "Player 1")
  assert(again == nil, "said once")
  -- the host: told about the guest's choice, in the host's own wording
  local h, mh = gender_game(true)
  h.mixed = true
  mh.write8(0x02024000 + 8, 1)
  mh.write32(A.gTasks, A.Task_WhatsYourName)
  out, note = h:gender_tick(10, true, "Player 2")
  assert(out and out.g == 1 and note == nil, "the guest has not chosen yet")
  h:on_ig(0)
  out, note = h:gender_tick(11, true, "Player 2")
  assert(note == string.format(S("intro.gender_host"), "Player 2"):gsub("\n", " "), note)
end

-- One game in a field script of a shared scene, its own gender `mine` in the save block, the partners' `theirs`
local function field(mixed, mine, theirs, depth_from)
  local mem = F.mem()
  mem.write32(A.gSaveBlock2Ptr, 0x02024000); mem.write8(0x02024000 + 8, mine)
  mem.write32(A.gMain + 4, A.CB2_Overworld)
  mem.write8(A.ctx_status, 0); mem.write8(A.ctx, 1); mem.write8(A.ctx + 1, 1)
  mem.write32(A.ctx + 8, 0x08160020); mem.write32(A.ctx + 0xC, depth_from or 0x08160080); mem.write32(A.ctx + 0x64, 0x08412345)
  printer(mem, 2)
  local s = screen.new(mem)
  s.shared, s.mode, s.mixed, s.peer_genders = true, "either", mixed, theirs
  return s, mem
end
local function key_of(s) s:scene_tick(1, true); return s.last.key end

function T.two_players_of_one_gender_have_the_keys_of_the_same_rule()
  for _, g in ipairs({ 0, 1 }) do
    local same = key_of((field(false, g, { g })))
    assert(key_of((field(true, g, { g }))) == same, same)
    assert(key_of((field(true, g, {}))) == same, "nobody's gender known yet: as same")
    assert(key_of((field(true, g, { g, g }))) == same, "three of one gender")
  end
end

-- Different genders: the two games run other branches (another call stack and message) and still name the wait alike
function T.two_genders_pair_on_both_sides()
  local a, b = field(true, 0, { 1 }, 0x08160080), field(true, 1, { 0 }, 0x08160090)
  local ka = key_of(a)
  assert(ka == key_of(b) and ka == "8160020:box:0", ka)
  -- three players: one differs from the other two, and every one of them keys as mixed
  for _, c in ipairs({ { 0, { 0, 1 } }, { 0, { 1, 0 } }, { 1, { 0, 0 } } }) do
    assert(key_of((field(true, c[1], c[2]))) == "8160020:box:0")
  end
end

-- Learned as a script starts: a gender that arrives under a wait renames nothing, the next script has it
function T.a_gender_learned_under_a_script_waits_for_the_next_one()
  local s, mem = field(true, 0, {})
  local first = key_of(s)
  s.peer_genders = { 1 }
  s:scene_tick(2, true)
  assert(s.last.key == first, "no key changes under a wait")
  mem.write8(A.ctx_status, 2); printer(mem, nil); s:scene_tick(3, true)
  mem.write8(A.ctx_status, 0); printer(mem, 2); s:scene_tick(4, true)
  assert(s.last.key:match("^8160020:box"), s.last.key)
end

-- A partner of an older version ("ts" without sg) keys every wait as mixed under the rule "mixed": so does this game with them
function T.a_partner_of_an_older_version_is_keyed_its_way()
  local romselect = require("lib.romselect")
  local saved = romselect.current
  romselect.current = { gameCode = "BPRE" }
  local s = field(true, 0, { 0 })
  s:on_ts("game", true, nil, true)
  assert(key_of(s) == "8160020:box:0")
  s = field(true, 0, { 0 })
  s:on_ts("game", true, nil, true, true)
  assert(key_of(s):match("^8160020%.8160080"), "a partner of this version")
  romselect.current = { gameCode = "BPEE" } -- Emerald: older versions never keyed it so
  s = field(true, 0, { 0 })
  s:on_ts("game", true, nil, true)
  assert(key_of(s):match("^8160020%.8160080"))
  romselect.current = saved
end

function T.mixed_siblings_need_a_fire_red_or_leaf_green_record()
  local romselect = require("lib.romselect")
  local saved = romselect.current
  for _, c in ipairs({ { "BPRE", nil, true }, { "BPGE", nil, true }, { "BPRS", nil, true }, { "BPEE", nil, false }, { "BPEE", "expansion", false },
    { "BPES", nil, false } }) do
    romselect.current = { gameCode = c[1], engine = c[2] }
    assert(screen.mixed_ok() == c[3], c[1] .. tostring(c[2]))
  end
  romselect.current = nil
  assert(not screen.mixed_ok())
  romselect.current = saved
end

function T.the_first_to_confirm_sends_it_and_a_race_takes_the_hosts()
  local s, mem = gender_game(true)
  mem.write8(0x02024000 + 8, 0)
  mem.write32(A.gTasks, A.Task_WhatsYourName)
  local out = s:gender_tick(10, true, "Player 2")
  assert(out and out.t == "ig" and out.g == 0, "the host chose the boy")
  s:on_ig(1) -- the guest confirmed the girl at the same moment
  out = s:gender_tick(11, true, "Player 2")
  assert(out == nil and mem.read8(0x02024000 + 8) == 0, "the host keeps its choice")
  local g, mg = gender_game(false)
  mg.write8(0x02024000 + 8, 1)
  mg.write32(A.gTasks, A.Task_WhatsYourName)
  assert(g:gender_tick(10, true, "Player 1").g == 1)
  g:on_ig(0)
  local o2, note = g:gender_tick(11, true, "Player 1")
  assert(o2 and o2.g == 0 and mg.read8(0x02024000 + 8) == 0 and note:find("host's choice counts"), "the guest takes the host's")
end

function T.the_first_named_waits_in_the_speech_box_for_the_other()
  local s, mem = speech(A.Task_NameYesNo, nil)
  s.host = true
  s.peer = "speech"
  s:gender_tick(5, true, "Player 2")
  mem.write32(A.gTasks, A.Task_AfterNameYes) -- YES
  s:gender_tick(6, true, "Player 2")
  s:title_tick(6, true)
  assert(s.named and s.where == "named")
  local trade = require("lib.trade")
  local msg = trade.text("Ah, okay!") .. "\xFF"
  for i = 1, #msg do mem.write8(A.gStringVar4 + i - 1, msg:byte(i)) end
  mem.write32(A.printer0, A.gStringVar4); printer(mem, 0) -- Birch's next message starts
  s:gender_tick(10, true, "Player 2")
  local page = trade.text("Waiting for Player 2 to choose\ntheir name...") .. "\xFB"
  assert(mem.readRange(A.gStringVar4, #page + #msg) == page .. msg, "our page goes first")
  mem.write32(A.printer0, A.gStringVar4 + #page); printer(mem, 2) -- it waits at the end of our page
  s:scene_tick(20, true)
  assert(s.last == nil, "not a box of the speech's")
  assert(s:filter(1) == 1, "the player's A is taken off")
  s:gender_tick(30, true, "Player 2")
  assert(s:take_inject() == 0, "the partner still names theirs")
  s.peer = "named"
  s:gender_tick(40, true, "Player 2")
  assert(s:take_inject() == 1, "pressed once the partner is named")
  mem.write32(A.printer0, A.gStringVar4 + #page + 1); printer(mem, 0)
  s:gender_tick(41, true, "Player 2")
  assert(s.hold == nil and s:filter(1) == 0, "Birch's message: the player's own keys again")
  -- the second to name: no page
  local t, mt = speech(A.Task_NameYesNo, nil)
  t.peer = "named"
  t:gender_tick(5, true, "Player 1"); mt.write32(A.gTasks, A.Task_AfterNameYes); t:gender_tick(6, true, "Player 1")
  for i = 1, #msg do mt.write8(A.gStringVar4 + i - 1, msg:byte(i)) end
  mt.write32(A.printer0, A.gStringVar4); printer(mt, 0)
  t:gender_tick(7, true, "Player 1")
  assert(mt.readRange(A.gStringVar4, #msg) == msg and t.hold == nil)
end

function T.the_naming_screen_gets_no_press()
  local s, mem = speech(A.Task_WaitPressBeforeNameChoice, nil)
  s:scene_tick(5, true)
  s:on_ta("i8031145:box:0", nil, 5) -- the partner is further on
  mem.write32(A.gMain + 4, 0x080E4F59) -- the naming screen (its keyboard prints with the same printer)
  printer(mem, 0)
  s:title_tick(6, true)
  assert(s.stage == 5)
  s:scene_tick(10, true); s:scene_tick(20, true)
  assert(s:take_inject() == 0, "letters are the player's own")
end

-- ---- FireRed's intro (lua/data/bpre/intro.lua): the same code, FireRed's data ----------------------------------------

local FR = require("data.bpre.intro")
local function put(mem, addr, s) for i = 1, #s do mem.write8(addr + i - 1, s:byte(i)) end end

function T.firered_title_scenes_and_a_main_menu_never_shown()
  local mem = F.mem()
  local s = screen.new(mem, FR)
  local run = next(FR.stages[3].cb2) -- CB2_TitleScreenRun: one callback2 for every scene of the title
  mem.write32(A.gMain + 4, run)
  local t = task(mem, 2, FR.stages[3].task, { 1 }) -- Task_TitleScreenMain, scene FLASH
  assert(s:title_tick(10, true) == nil and s.stage == 2)
  mem.write16(t + 8, 3) -- RUN: waits for A/START
  local out = s:title_tick(11, true)
  assert(out and out.a == "ready" and s.stage == 3)
  mem.write16(t + 8, 5) -- CRY: the title left for the main menu
  out = s:title_tick(12, true)
  assert(out and out.a == "menu" and s.stage == 4)
  mem.write8(t + 4, 0)
  mem.write32(A.gMain + 4, FR.menu.cb2) -- no save: the main menu goes to a new game without being shown
  assert(s:title_tick(13, true) == nil and s.stage == 4)
  mem.write32(A.gMain + 4, FR.speech.cb2); task(mem, 0, FR.speech.first)
  out = s:title_tick(14, true)
  assert(out and out.a == "new" and s.stage == 5 and s.where == "speech", "NEW GAME all the same")
  -- the partner at the RUN title follows with START
  local mb = F.mem()
  local b = screen.new(mb, FR)
  mb.write32(A.gMain + 4, run); task(mb, 2, FR.stages[3].task, { 3 })
  b:title_tick(1, true); b:on_tm("menu"); b:title_tick(20, true)
  assert(b:take_inject() == 8, "START")
end

local function fr_speech(func)
  local mem = F.mem()
  mem.write32(A.gMain + 4, FR.speech.cb2)
  task(mem, 0, func)
  local s = screen.new(mem, FR)
  s:title_tick(1, true)
  assert(s.stage == 5)
  s.shared = true
  return s, mem
end

function T.firered_guide_pages_advance_in_both_and_their_b_is_kept()
  local guide = FR.press[1].task
  local a, ma = fr_speech(guide)
  local b = fr_speech(guide)
  a:scene_tick(10, true); b:scene_tick(10, true)
  assert(a.last and a.last.ready and a.last.key == string.format("i%x:box:0", guide), a.last and a.last.key)
  assert(a:filter(2) == 2 and a:filter(1) == 0, "B (a page back) is kept, A is the player's")
  ma.write32(A.gTasks, 0x0812F181) -- A pressed: Task_ControlsGuide_ChangePage
  local out = a:scene_tick(11, true)
  assert(out and out.t == "ta" and out.k == string.format("i%x:box:0", guide))
  b:on_ta(out.k, nil, 11)
  b:scene_tick(12, true)
  assert(b:take_inject() == 1, "B's page turns too")
  ma.write32(A.gTasks, guide); ma.write8(A.gPaletteFade + 7, 0x80) -- the next page fades in
  a:scene_tick(13, true)
  assert(a.last == nil, "not ready while it fades")
  ma.write8(A.gPaletteFade + 7, 0)
  a:scene_tick(14, true)
  assert(a.last and a.last.key == string.format("i%x:box:1", guide), "the next page is another wait")
end

function T.firered_each_name_waits_for_the_partners_same_name()
  local s, mem = fr_speech(FR.names[1].yesno)
  s.host, s.peer = true, "speech"
  s:gender_tick(5, true, "Player 2")
  mem.write32(A.gTasks, FR.names[1].yes) -- YES to the player's own name
  s:gender_tick(6, true, "Player 2"); s:title_tick(6, true)
  assert(s.named == 1 and s.where == "named")
  local trade = require("lib.trade")
  local msg = trade.text("This is my grandson.") .. "\xFF"
  put(mem, A.gStringVar4, msg)
  mem.write32(A.printer0, A.gStringVar4 + 1); printer(mem, 0) -- Oak's next message, one character already printed
  s:gender_tick(10, true, "Player 2")
  local page = trade.text("Waiting for Player 2 to choose\ntheir name...") .. "\xFB"
  assert(mem.readRange(A.gStringVar4, 2 + #page + #msg) == "\xFC\x0F" .. page .. msg, "our page first, the box cleared")
  assert(mem.read32(A.printer0) == A.gStringVar4, "printed again from its start")
  mem.write32(A.printer0, A.gStringVar4 + 2 + #page); printer(mem, 2)
  s:gender_tick(20, true, "Player 2")
  assert(s:take_inject() == 0 and s:filter(1) == 1, "the partner still names theirs")
  s.peer = "named"
  s:gender_tick(30, true, "Player 2")
  assert(s:take_inject() == 1, "pressed once the partner said YES to its name")
  mem.write32(A.printer0, A.gStringVar4 + 3 + #page); printer(mem, 0)
  s:gender_tick(31, true, "Player 2")
  assert(s.hold == nil)
  -- the rival's name: its YES prints Oak's next message on the same frame
  mem.write32(A.gTasks, FR.names[2].yesno); s:gender_tick(40, true, "Player 2")
  mem.write32(A.gTasks, FR.names[2].yes)
  local msg2 = trade.text("That's right! I remember now!") .. "\xFB\xFF"
  put(mem, A.gStringVar4, msg2)
  mem.write32(A.printer0, A.gStringVar4 + 3); printer(mem, 0)
  s:gender_tick(41, true, "Player 2"); s:title_tick(41, true)
  assert(s.named == 2 and s.where == "named2")
  local page2 = trade.text("Waiting for Player 2 to choose\ntheir rival's name...") .. "\xFB"
  assert(mem.readRange(A.gStringVar4, 2 + #page2 + #msg2) == "\xFC\x0F" .. page2 .. msg2)
  mem.write32(A.printer0, A.gStringVar4 + 2 + #page2); printer(mem, 2)
  s:gender_tick(50, true, "Player 2")
  assert(s:take_inject() == 0, "the partner named itself, not its rival yet")
  s.peer = "named2"
  s:gender_tick(60, true, "Player 2")
  assert(s:take_inject() == 1)
  assert(screen.where_ok("named2") and screen.in_speech("named2") and not screen.where_ok("named9") and not screen.in_speech("pre"))
end

function T.firered_gender_is_told_in_the_box_and_the_step_kept()
  local s, mem = fr_speech(FR.gender.ask)
  mem.write32(A.gSaveBlock2Ptr, 0x02024000)
  s:gender_tick(2, true, "Player 1")
  mem.write32(A.gTasks, 0x0812FE89) -- Task_OakSpeech_ShowGenderOptions: the question prints, the menu comes after it
  s:on_ig(1)
  s:gender_tick(3, true, "Player 1")
  local want = "\xFC\x0F" .. require("lib.trade").text(string.format(S("intro.gender_narrow_girl"), "Player 1")) .. "\xFF"
  assert(mem.readRange(A.gStringVar4, #want) == want, "intro.gender_narrow: FireRed's box is 208 px")
  assert(mem.read32(A.gTasks) == 0x0812FE89, "the step is kept: its menu waits for the printer by itself")
  mem.write32(A.gTasks, FR.gender.choose)
  s:gender_tick(4, true, "Player 1")
  assert(s:take_inject() == 128, "DOWN: the menu's own move")
end

-- After FireRed's naming screen its input task stays in slot 0 and the speech comes back in another slot (the bench found it)
function T.firered_speech_found_in_another_slot_after_the_naming_screen()
  local mem = F.mem()
  mem.write32(A.gMain + 4, FR.speech.cb2)
  task(mem, 0, 0x0809F26D) -- the naming screen's Task_HandleInput, still active
  task(mem, 1, FR.names[1].yesno)
  local s = screen.new(mem, FR)
  s:title_tick(1, true)
  assert(s.stage == 5 and s:speech_step() == FR.names[1].yesno, "the speech's step from slot 1")
  mem.write8(A.gTasks + 0x28 + 4, 0)
  assert(s:speech_step() == nil)
end

-- ---- a trio's rounds (one answer per seat in `need`) -------------------------------------------------------------

-- Three games at the same yes/no of a shared scene, seats 0, 1, 2 (the one at seat 0 is the host)
local function yesno_trio()
  local m, g = {}, {}
  for i = 1, 3 do
    m[i], g[i] = scene(0x08200000, 1)
    local s = g[i]
    s.host, s.mode, s.shared, s.conflict, s.seat = i == 1, "either", true, "agree", i - 1
    s.need = {}
    for j = 0, 2 do if j ~= i - 1 then s.need[#s.need + 1] = j end end
    task(m[i], 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
    s:scene_tick(1, true)
  end
  return m, g
end
-- the press of seat i's game reaches the other two, from its seat
local function deliver(g, i, o, frame)
  for j = 1, 3 do if j ~= i then g[j]:on_tb(o.k, o.r, frame, o.n, i - 1) end end
end

-- A broken or hostile game naming wait after wait in one long scene piles up 64 and no more; the latest ones are the ones kept
function T.a_scene_keeps_no_more_than_64_of_the_partners_waits()
  local _, g = scene(0x08200000, 1)
  g:scene_tick(1, true)
  for i = 1, 300 do
    g:on_ta("x" .. i, nil, i)
    g:on_tb("y" .. i, 0, i, 0)
  end
  local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end
  assert(count(g.adv) == 64 and count(g.pp) == 64, "kept " .. count(g.adv) .. " and " .. count(g.pp))
  assert(g.adv.x300 and g.pp.y300 and g.adv.x237 and not g.adv.x236, "the oldest go")
  g:on_tb("y300", 1, 301, 1) -- a wait already kept takes no room
  assert(count(g.pp) == 64 and g.pp.y237)
end

function T.trio_menus_wait_for_every_seat()
  local m, g = yesno_trio()
  local o1 = answer(m[1], g[1], 1, 2) -- seat 0: NO
  deliver(g, 1, o1, 2)
  local o2 = answer(m[2], g[2], 1, 3) -- seat 1: NO
  deliver(g, 2, o2, 3)
  g[1]:scene_tick(4, true)
  assert(g[1]:take_inject() == 0 and g[2]:take_inject() == 0, "seat 2 has not answered: no menu goes on")
  local o3 = answer(m[3], g[3], 1, 5) -- seat 2: NO
  assert(g[3]:take_inject() == 1, "seat 2 has all three answers: NO applies there")
  deliver(g, 3, o3, 5)
  g[1]:scene_tick(6, true); g[2]:scene_tick(6, true)
  assert(g[1]:take_inject() == 1 and g[2]:take_inject() == 1, "and in seats 0 and 1")
end

function T.trio_a_different_answer_asks_all_three_again()
  local m, g = yesno_trio()
  local o = { answer(m[1], g[1], 0, 2), answer(m[2], g[2], 0, 2), answer(m[3], g[3], 1, 2) } -- YES, YES, NO
  for i = 1, 3 do deliver(g, i, o[i], 3) end
  for i = 1, 3 do
    local _, note = g[i]:scene_tick(3, true)
    assert(note == S("note.answer_differ") and g[i]:take_inject() == 0 and g[i].round[o[1].k] == 1, "seat " .. (i - 1) .. " asks again")
  end
end

function T.trio_a_press_without_its_seat_counts_for_nobody()
  local m, g = yesno_trio()
  local o = answer(m[1], g[1], 1, 2)
  g[2]:on_tb(o.k, o.r, 2, o.n) -- no seat: dropped, never an entry the round cannot read
  assert(g[2].pp[o.k] == nil, "nothing kept")
  local o2 = answer(m[2], g[2], 1, 3)
  assert(o2 and g[2]:take_inject() == 0, "seat 1 still waits for seats 0 and 2")
end

function T.trio_a_seat_whose_scene_ended_is_not_waited_for()
  local m, g = yesno_trio()
  local o1 = answer(m[1], g[1], 1, 2)
  deliver(g, 1, o1, 2)
  g[2]:on_te(2, 2) -- seat 2's scene ended
  answer(m[2], g[2], 1, 3)
  assert(g[2]:take_inject() == 1, "seats 0 and 1 agree: NO applies without seat 2")
  g[1]:scene_tick(3, true)
  assert(g[1]:take_inject() == 0, "seat 0 still waits for seats 1 and 2")
  g[1]:on_tb(o1.k, 0, 3, o1.n, 1); g[1]:on_te(3, 2)
  g[1]:scene_tick(4, true)
  assert(g[1]:take_inject() == 1, "seat 1's answer and seat 2's end: it goes on too")
end

-- A message of game `from` (1-based) reaches game `to`; three = with its seat
local function hear(s, m, frame, from, three)
  local seat = three and from - 1 or nil
  if m.t == "tb" then s:on_tb(m.k, m.r, frame, m.n, seat)
  elseif m.t == "te" then s:on_te(frame, seat)
  elseif m.t == "td" then s:on_td(m.k, m.e, frame, seat) end
end

-- A menu this file does not recognise (no row for its task), so each game takes its own answer and its own way: two or three players
-- who go through its answers in any order, "Wait for both" on, always reach the end. Boxes that the ways share, crossed visits and a
-- press given while the partner was away for a moment are all in it.
local function any_order(N, first, last)
  local Q, END = 0x08210000, 0x08290000
  for seed = first, last do
    local rnd = seed * 7919
    local function rand(n) rnd = (rnd * 1103515245 + 12345) & 0x7FFFFFFF; return (rnd >> 8) % n end
    local g, wire = {}, {}
    for i = 1, N do
      local m, s = scene(Q)
      s.mode, s.shared, s.host = "both", true, i == 1
      if N == 3 then
        s.seat, s.need = i - 1, {}
        for j = 0, 2 do if j ~= i - 1 then s.need[#s.need + 1] = j end end
      end
      printer(m, 2)
      g[i] = { m = m, s = s, at = Q, press = 1 + rand(40), visits = 0 }
    end
    local function send(i, m, frame)
      for to = 1, N do if to ~= i then table.insert(wire, 1, { m = m, to = to, from = i, at = frame + 8 }) end end
    end
    local away = seed % 2 == 0 and { 100 + rand(200), 300 + rand(300) } or nil -- a door, a battle's end: not together for a moment
    local frame, left = 0, N
    while left > 0 do
      frame = frame + 1
      assert(frame < 20000, string.format("seed %d: locked at %x, %x and %x", seed, g[1].at, g[2].at, g[3] and g[3].at or 0))
      for j = #wire, 1, -1 do
        local w = wire[j]
        if w.at <= frame then
          table.remove(wire, j)
          hear(g[w.to].s, w.m, frame, w.from, N == 3)
        end
      end
      local together = not (away and frame > away[1] and frame < away[2])
      for i = 1, N do
        local p = g[i]
        if not p.over then
          p.s:filter(0)
          local taken = 0
          if frame >= p.press then taken = p.s:filter(1) end
          local own = frame >= p.press and taken == 0
          local out = p.s:scene_tick(frame, together)
          if out then send(i, out, frame) end
          if p.s:take_inject() ~= 0 or own then
            p.press = frame + 5 + rand(60)
            if p.at == Q then -- the unlisted menu, answered at once: an answer's box, or the way out
              p.visits = p.visits + 1
              p.at = (p.visits > 4 or rand(4) == 0) and END or Q + 0x100 * (1 + rand(3))
            elseif p.at == END then p.over, left = true, left - 1
            else p.at = Q end
            printer(p.m, 0); p.s:scene_tick(frame, together)
            p.m.write32(A.ctx + 8, p.at)
            if p.over then
              p.m.write8(A.ctx_status, 2); p.s:scene_tick(frame, together)
              if p.s.ended then send(i, { t = "te" }, frame) end
            else printer(p.m, 2) end
          end
        end
      end
    end
  end
end
function T.an_unlisted_menu_with_any_order_of_answers_never_locks_two_players() any_order(2, 2000, 2400) end -- 2164: the ways cross
function T.an_unlisted_menu_with_any_order_of_answers_never_locks_three_players() any_order(3, 2000, 2400) end

-- A slow reader is waited for however long, also after boxes both have pressed: the last press known of them is then an old one,
-- and that proves nothing. N games go through the same five boxes and yes/no questions; `press[i][n]` = the frames player i reads at
-- the wait n; `apart` = { first, last frame } in which game 1 does not count itself together (a door, a battle's end). Nobody
-- leaves a wait before everybody has pressed there, except game 1 while it is apart.
local function same_way(name, N, press, apart)
  local g, wire, pressed = {}, {}, {}
  local function open(p)
    local t = A.gTasks + 3 * 0x28
    p.m.write32(A.ctx + 8, 0x08200000 + 0x100 * p.at)
    if p.at % 2 == 0 then -- a yes/no
      p.m.write8(A.ctx_status, 1); task(p.m, 3, A.Task_HandleYesNoInput, { 0, 0, 5 })
    else
      p.m.write8(t + 4, 0); p.m.write8(A.ctx_status, 0); printer(p.m, 2)
    end
  end
  for i = 1, N do
    local m, s = scene(0x08200000)
    s.mode, s.shared, s.host = "both", true, i == 1
    if N == 3 then
      s.seat, s.need = i - 1, {}
      for j = 0, 2 do if j ~= i - 1 then s.need[#s.need + 1] = j end end
    end
    g[i] = { m = m, s = s, at = 1, press = press[i][1] }
    open(g[i])
  end
  for n = 1, 6 do pressed[n] = 0 end
  local frame = 0
  while g[1].at < 6 or g[2].at < 6 or N == 3 and g[3].at < 6 do
    frame = frame + 1
    assert(frame < 60000, name .. ": locked")
    for j = #wire, 1, -1 do
      local w = wire[j]
      if w.at <= frame then table.remove(wire, j); hear(g[w.to].s, w.m, frame, w.from, N == 3) end
    end
    for i = 1, N do
      local p = g[i]
      local together = not (i == 1 and apart and frame >= apart[1] and frame <= apart[2])
      if p.at < 6 then
        p.s:filter(0)
        if frame == p.press then
          pressed[p.at] = pressed[p.at] + 1
          p.alone = p.s:filter(1) == 0 -- nobody to wait for at this moment: the game takes the press itself
        end
        local out = p.s:scene_tick(frame, together)
        if out then for to = 1, N do if to ~= i then table.insert(wire, 1, { m = out, to = to, from = i, at = frame + 8 }) end end end
        if p.s:take_inject() ~= 0 or p.alone then
          assert(pressed[p.at] == N or not together or p.alone,
            string.format("%s: player %d left wait %d at frame %d with %d of %d presses", name, i, p.at, frame, pressed[p.at], N))
          p.alone = nil
          printer(p.m, 0); p.m.write8(A.gTasks + 3 * 0x28 + 4, 0); p.s:scene_tick(frame, together)
          p.at = p.at + 1
          p.press = frame + (press[i][p.at] or 1)
          open(p)
        end
      end
    end
  end
end
function T.a_slow_reader_is_waited_for_after_boxes_both_have_pressed()
  local quick, slow = { 20, 60, 20, 20, 20 }, { 21, 1500, 5000, 20, 900 }
  same_way("a pair", 2, { quick, slow })
  same_way("a pair, game 1 apart as the first box closes", 2, { quick, slow }, { 21, 26 })
end
function T.trio_a_slow_reader_is_waited_for_after_boxes_all_have_pressed()
  local quick, slow = { 20, 60, 20, 20, 20 }, { 21, 1500, 5000, 20, 900 }
  same_way("two slow", 3, { quick, slow, slow })
  same_way("one slow", 3, { quick, quick, slow })
  same_way("game 1 apart as the first box closes", 3, { quick, slow, slow }, { 21, 26 })
end
function T.readers_of_any_speed_leave_every_wait_together()
  local rnd = 7
  local function rand(n) rnd = (rnd * 1103515245 + 12345) & 0x7FFFFFFF; return (rnd >> 8) % n end
  for run = 1, 60 do
    local press = {}
    for i = 1, 3 do
      press[i] = {}
      for n = 1, 5 do press[i][n] = 5 + rand(rand(3) == 0 and 2500 or 80) end
    end
    same_way("run " .. run, 2 + run % 2, press)
  end
end

-- Three games whose ways part (one bag is full, one app is older): seat 2 waits for all at another box. No press will ever come to
-- either wait, so each goes on alone, as two players do.
function T.trio_ways_that_part_do_not_wait_for_ever()
  local m, g = yesno_trio()
  for i = 1, 3 do
    m[i].write8(A.gTasks + 3 * 0x28 + 4, 0)
    if i == 3 then m[3].write32(A.ctx + 8, 0x08300000) end
    printer(m[i], 2)
    g[i].mode = "both"
    g[i]:scene_tick(2, true)
  end
  local o = {}
  for i = 1, 3 do
    g[i]:filter(0); assert(g[i]:filter(1) == 1, "the press is kept from the game")
    o[i] = g[i]:scene_tick(3, true)
    assert(o[i] and o[i].t == "tb")
  end
  assert(o[1].k == o[2].k and o[3].k ~= o[1].k, "seat 2 is somewhere else")
  for i = 1, 3 do deliver(g, i, o[i], 4) end
  for i = 1, 3 do g[i]:scene_tick(5, true); assert(g[i]:take_inject() == 0, "a moment to be sure") end
  for i = 1, 3 do g[i]:scene_tick(4 + screen.PARTED, true); assert(g[i]:take_inject() == 1, "seat " .. (i - 1) .. " goes on alone") end
end

-- A seat that has not pressed yet is reading: it is waited for, however long
function T.trio_a_seat_that_reads_slowly_is_still_waited_for()
  local m, g = yesno_trio()
  local o1, o2 = answer(m[1], g[1], 1, 2), answer(m[2], g[2], 1, 2)
  deliver(g, 1, o1, 3); deliver(g, 2, o2, 3)
  g[1]:scene_tick(5000, true)
  assert(g[1]:take_inject() == 0, "seat 2 has pressed nowhere")
end

-- A press from a shared text that is over must not time the next one
function T.a_forgotten_shared_text_does_not_count_towards_the_next_wait()
  local s = screen.new(F.mem())
  local w = { key = "k" }
  s.pp = { k = { [0] = {} } }
  assert(s:_held(w, 100) == nil)
  s:forget()
  s.pp = { k = { [0] = {} } } -- the same text again, long after, the partner first
  assert(s:_held(w, 100 + screen.HELD + 500) == nil, "told at once, from the earlier text")
  assert(s:_held(w, 100 + 2 * screen.HELD + 500), "told after its own ten seconds")
end

-- A reset in the middle of the intro: the speech told again has the keys of a game that never ran it, so the partner's still apply
function T.a_reset_in_the_intro_starts_the_wait_keys_again()
  local function first_key(s, mem, from)
    printer(mem, 1); s:scene_tick(from, true)
    printer(mem, 0)
    local out = s:scene_tick(from + 1, true)
    return assert(out and out.k, "no key")
  end
  local s, mem = speech(0x080309CD, 1)
  local fresh = first_key(s, mem, 10)
  mem.write32(A.gMain + 4, A.CB2_Title)
  s:title_tick(100, true)
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  s:title_tick(200, true)
  s.shared = true
  local again = first_key(s, mem, 210)
  assert(again == fresh, "key after the reset: " .. again .. ", fresh: " .. fresh)
end

-- A reset at the boy/girl menu: the next intro's first step is not a choice this player confirmed
function T.a_reset_at_the_gender_menu_confirms_nothing()
  local s, mem = gender_game(false)
  mem.write32(A.gMain + 4, A.CB2_Title)
  s:title_tick(100, true)
  mem.write32(A.gMain + 4, A.CB2_MainMenu)
  mem.write32(A.gTasks, A.Task_WhatsYourName)
  s:title_tick(200, true)
  local out = s:gender_tick(200, true, "Player 1")
  assert(out == nil and s.gender_mine == nil, "sent " .. tostring(out and out.t))
end

-- A trio's two partners are kept apart by seat
function T.two_guests_confirming_at_once_settle_on_the_lower_seats_gender()
  local out = {}
  for seat = 1, 2 do
    local s, mem = gender_game(false)
    s.seat = seat
    mem.write8(0x02024000 + 8, seat - 1)
    mem.write32(A.gTasks, A.Task_WhatsYourName)
    assert(s:gender_tick(10, true, "Player 1").g == seat - 1)
    s:on_ig(2 - seat, 3 - seat) -- the other guest confirmed the other one at the same moment
    out[seat] = s:gender_tick(11, true, "Player 1") or false
    assert(mem.read8(0x02024000 + 8) == 0, "seat " .. seat .. " ends with seat 1's choice")
  end
  assert(out[1] == false, "seat 1 keeps its own: nothing sent again")
  assert(out[2] and out[2].g == 0)
end

function T.a_partners_new_intro_frees_only_its_own_gender()
  local s = gender_game(true)
  s:on_ig(0, 2)
  s:on_ig(1, 1)
  s:on_ts("pre", false, 1)
  s:on_ts("speech", false, 1)
  assert(s.gender_peer == 0, "seat 2's choice stands")
  s:on_ts("pre", false, 2)
  s:on_ts("speech", false, 2)
  assert(s.gender_peer == nil, "nobody's left")
end

function T.the_first_named_waits_while_any_of_two_partners_still_names()
  local s, mem = speech(A.Task_NameYesNo, nil)
  s:on_ts("speech", false, 2)
  s:on_ts("named", false, 1) -- the last one heard is named; seat 2 is not
  s:gender_tick(5, true, "Player 2")
  mem.write32(A.gTasks, A.Task_AfterNameYes)
  s:gender_tick(6, true, "Player 2")
  local trade = require("lib.trade")
  local msg = trade.text("Ah, okay!") .. "\xFF"
  for i = 1, #msg do mem.write8(A.gStringVar4 + i - 1, msg:byte(i)) end
  mem.write32(A.printer0, A.gStringVar4); printer(mem, 0)
  s:gender_tick(10, true, "Player 2")
  assert(s.hold, "the waiting page is put up")
  s:on_ts("game", false, 2)
  local need = s:speech_need({ 1, 2 })
  assert(#need == 1 and need[1] == 1, "no box waits for a partner whose game is past the intro")
end

function T.one_partner_letting_go_does_not_release_the_others_held_keys()
  local s = gender_game(true)
  s:on_th(true, 1)
  s:on_th(false, 2)
  assert(s.peer_held == true)
  s:on_th(false, 1)
  assert(s.peer_held == false)
end

-- A seat that left while this game was out of the room says nothing more: nobody waits for its name
function T.a_room_joined_again_forgets_where_each_seat_was()
  local s = gender_game(true)
  s:on_ts("speech", false, 1)
  s:on_ig(1, 1)
  s:on_th(true, 1)
  s:room_joined(true)
  s:on_ts("game", false, 2)
  assert(not s:partner_in_speech() and not s.peer_held)
  assert(s.gender_peer == 1 and s.gender_from == 1, "a gender confirmed in a trio is not said again: kept")
  s:on_ts("speech", false, 1)
  s:room_joined(false)
  s:on_ts("game", true)
  assert(not s:partner_in_speech() and s.gender_from == nil, "nothing by seat in a duo")
end

-- A reset with a shared yes/no still open: A and B are the player's again on the title and on the main menu
function T.a_reset_on_a_shared_question_leaves_the_title_keys_alone()
  local mem, s = yesno_pair()
  assert(s:filter(1) == 1, "the open question keeps A from the game")
  mem.write32(A.gMain + 4, A.CB2_Title)
  s:title_tick(500, true)
  s:filter(0)
  assert(s:filter(1) == 0, "A does nothing on the title screen")
end

-- FireRed without a save, reset during the new game's intro: the game starts by itself again, and the partner is told again
function T.a_new_game_that_started_by_itself_after_a_reset_is_told_again()
  local mem = F.mem()
  local s = screen.new(mem, FR)
  local run = next(FR.stages[3].cb2)
  local function round(f)
    mem.write32(A.gMain + 4, run)
    local t = task(mem, 2, FR.stages[3].task, { 3 })
    s:title_tick(f, true)
    mem.write8(t + 4, 0)
    mem.write32(A.gMain + 4, FR.menu.cb2)
    mem.write32(A.gMain + 4, run); task(mem, 2, FR.stages[3].task, { 5 }); s:title_tick(f + 1, true)
    mem.write8(t + 4, 0); mem.write32(A.gMain + 4, FR.menu.cb2); s:title_tick(f + 2, true)
    mem.write32(A.gMain + 4, FR.speech.cb2); task(mem, 0, FR.speech.first)
    local out = s:title_tick(f + 3, true)
    mem.write8(A.gTasks + 4, 0)
    return out
  end
  local out = round(10)
  assert(out and out.a == "new", "told")
  out = round(100)
  assert(out and out.a == "new", "told again after the reset")
end

return T
