-- SPDX-License-Identifier: GPL-3.0-or-later

-- The texts in the game's own box (lib/gamebox.lua) and the session that shows them (lib/trade.lua Trade:show_text), with a
-- simulated stub script (patches/coop.c, tr_step) as in trade_test.lua.
local gamebox = require("lib.gamebox")
local trade = require("lib.trade")
local mailbox = require("lib.mailbox")
local F = require("test.fake")
local syms = require("data.symbols")
local A = syms.addr
local TR, B, O = mailbox.TR, mailbox.ADDR, mailbox.OFF
local T = {}

local function w6() return 6 end -- every glyph 6 px: 34 glyphs fit 208 px

local function hex(s) return (s:gsub(".", function(c) return string.format("%02X ", c:byte()) end)) end

function T.encode_uses_the_game_charset_and_replaces_what_it_lacks()
  assert(gamebox.encode("Pokémon ¿sí?") == trade.text("Pokémon ¿sí?"))
  assert(gamebox.encode("Settings -> Game") == trade.text("Settings - Game"), hex(gamebox.encode("Settings -> Game")))
  assert(gamebox.encode("a (b) \"c\"") == trade.text("a - b 'c'"), hex(gamebox.encode("a (b) \"c\"")))
  assert(gamebox.encode("x; y & z") == trade.text("x, y and z"))
  assert(gamebox.encode("it\u{2019}s") == trade.text("it's"))
  assert(gamebox.encode("«Hola» „Ja“ Avis\u{202F}?") == trade.text("'Hola' 'Ja' Avis ?"))
end

function T.lines_break_at_spaces_within_the_box()
  local b = gamebox.encode(string.rep("abcde ", 12)) -- 12 words of 5 glyphs: 5 per line (5*30 + 4*6 = 174 px; 6 would be 210)
  local l = gamebox.lines(b, w6, 208)
  assert(#l == 3, #l)
  assert(l[1] == gamebox.encode("abcde abcde abcde abcde abcde"), hex(l[1]))
  assert(l[3] == gamebox.encode("abcde abcde"))
end

function T.lines_keep_a_new_line_and_cut_a_word_wider_than_the_box()
  local l = gamebox.lines(gamebox.encode("one\ntwo"), w6, 208)
  assert(#l == 2 and l[1] == gamebox.encode("one") and l[2] == gamebox.encode("two"))
  l = gamebox.lines(gamebox.encode(string.rep("x", 40)), w6, 208)
  assert(#l == 2 and #l[1] == 34 and #l[2] == 6, #l)
end

function T.steps_join_lines_in_pages_and_pages_in_steps()
  local l = { "aa", "bb", "cc" }
  local s = gamebox.steps(l, 2, 127)
  assert(#s == 1 and s[1] == "aa\254bb\251cc", hex(s[1]))
  -- pages that do not fit one step go to the next one
  local long = string.rep("a", 60)
  s = gamebox.steps({ long, long, long, long }, 2, 127)
  assert(#s == 2 and #s[1] == 121 and #s[2] == 121, #s)
  for _, st in ipairs(gamebox.steps({ string.rep("b", 200) }, 2, 127)) do assert(#st <= 127) end
end

function T.every_text_of_the_tables_fits_the_box_steps()
  for _, lang in ipairs({ "en", "es", "fr", "de", "it" }) do
    for k, v in pairs(require("data.text." .. lang)) do
      local g = gamebox.new(nil, w6)
      for _, st in ipairs(g:steps(v:gsub("%%s", "Abcdefghij"):gsub("%%d", "99"))) do
        assert(#st <= gamebox.BYTES, lang .. " " .. k)
      end
    end
  end
end

-- A queue driven by hand: free / started / running are what coop.lua would say
local function queue()
  local q = { g = gamebox.new(nil, w6), free = true, started = {}, fell = {}, frame = 0, ok = true }
  q.g.on = true
  function q.push(text, o)
    o = o or {}
    o.text, o.fallback = text, function(t) q.fell[#q.fell + 1] = t end
    q.g:push(o, q.frame)
    return o
  end
  function q.tick(n)
    for _ = 1, n or 1 do
      q.frame = q.frame + 1
      q.g:tick(q.frame, function() return q.free end,
        function(e) if not q.ok then return false end; q.started[#q.started + 1] = e; e.sess = e; return true end,
        function(e) return q.running ~= false end)
    end
  end
  return q
end

function T.a_notice_shows_when_the_player_is_free()
  local q = queue()
  local e = q.push("Hello")
  q.tick()
  assert(#q.started == 1 and q.started[1] == e and q.g.showing == e)
  e.over, e.r = true, "shown"
  q.tick()
  assert(q.g.showing == nil and q.g.shown == 1 and #q.fell == 0)
end

function T.a_notice_falls_back_when_the_box_cannot_be_had_soon()
  local q = queue()
  q.free = false
  q.push("Hello")
  q.tick(gamebox.WAIT)
  assert(#q.fell == 0)
  q.tick(2)
  assert(#q.fell == 1 and q.fell[1] == "Hello" and #q.g.q == 0)
end

function T.the_same_text_waits_once_and_the_queue_is_capped()
  local q = queue()
  q.free = false
  q.push("A"); q.push("A")
  assert(#q.g.q == 1)
  for i = 1, gamebox.QUEUE do q.push("n" .. i) end
  assert(#q.fell == 1 and q.fell[1] == "A", q.fell[1]) -- the oldest notice goes the old way
end

function T.turning_it_off_sends_what_waits_the_old_way()
  local q = queue()
  q.free = false
  q.push("A"); q.push("B"); q.push("Q?", { ask = "cp", valid = function() return true end })
  q.g:off()
  assert(#q.fell == 2 and #q.g.q == 0 and not q.g.on)
end

function T.a_question_waits_goes_first_and_is_answered()
  local q = queue()
  q.free = false
  local open, got = true, nil
  q.push("Note")
  local e = q.push("Load it?", { ask = "cp", valid = function() return open end, answer = function(yes) got = yes end })
  assert(q.g.q[1] == e)
  q.tick(gamebox.WAIT * 3)
  assert(#q.g.q == 1 and q.g.q[1] == e and #q.fell == 1) -- the notice fell back, the question still waits
  q.free = true
  q.tick()
  e.over, e.r = true, false
  q.tick()
  assert(got == false)
  -- a question no longer open is dropped
  local e2 = q.push("Again?", { ask = "cp", valid = function() return open end, answer = function(yes) got = yes end })
  q.free, open = false, false
  q.tick()
  assert(#q.g.q == 0 and e2.over == nil)
end

function T.a_script_that_never_opened_requeues_a_question_and_drops_a_notice_to_the_old_way()
  local q = queue()
  local e = q.push("Load it?", { ask = "cp", valid = function() return true end })
  q.tick(); e.over = true; q.tick()
  assert(q.g.q[1] == e and q.g.showing == nil)
  q.g.q = {}
  local n = q.push("Note")
  q.tick(); n.over = true; q.tick()
  assert(q.fell[1] == "Note")
  -- a session that went (a reset) without saying how: shown, not again
  local m = q.push("Gone")
  q.tick(); q.running = false; q.tick()
  assert(q.g.showing == nil and #q.g.q == 0 and q.fell[2] == nil)
end

-- The real session through a simulated stub script
local function stub_side(answers)
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local m = env.mem
  local function guard(f) return function(...) assert(not coroutine.isyieldable(), "mGBA call from a coroutine"); return f(...) end end
  env.mem = setmetatable({}, { __index = function(_, k) return guard(m[k]) end })
  local x = { m = m, steps = {}, answers = answers or {} }
  x.t = trade.new(env, function() end, { ok = function() return true end, online = function() return true end,
    free = function() return true end })
  function x.frame()
    x.t:tick()
    if x.t.want_open then
      x.t.want_open = false
      m.write8(B + O.TR_ACTIVE, 1)
      x.t:opened(true)
    end
    local ui = m.read8(B + O.TR_UI)
    if ui == 0 or m.read8(B + O.TR_ACTIVE) == 0 then return end
    m.write8(B + O.TR_UI, 0)
    x.steps[#x.steps + 1] = { ui = ui, text = m.readRange(B + O.TR_TEXT, 0x80):match("^[^\255]*") }
    if ui == TR.END then m.write8(B + O.TR_ACTIVE, 0); return end
    local ans = 0
    if ui == TR.ASK then
      ans = table.remove(x.answers, 1) or 127
      m.write16(A.gSpecialVar_Result, ans) -- what yesnobox does
    end
    m.write16(B + O.TR_ANS, ans)
    m.write8(B + O.TR_SEQ, (m.read8(B + O.TR_SEQ) + 1) & 0xFF)
  end
  return x
end

function T.box_session_says_each_step_and_ends()
  local x = stub_side()
  local o = { steps = { "\xBB\xBC", "\xBD" } }
  assert(x.t:show_text(o))
  assert(not x.t:trading()) -- not a session with the partner: no silence check
  for _ = 1, 20 do x.frame() end
  assert(o.over and o.r == "shown", tostring(o.r))
  assert(#x.steps == 3 and x.steps[1].ui == TR.SAY and x.steps[1].text == "\xBB\xBC" and x.steps[2].ui == TR.SAY
    and x.steps[3].ui == TR.END)
  assert(x.t.s == nil and x.t.last.role == "N")
end

function T.box_question_answers_and_restores_the_result_variable()
  for _, case in ipairs({ { 1, true }, { 0, false }, { 127, false } }) do
    local x = stub_side({ case[1] })
    x.m.write16(A.gSpecialVar_Result, 0x1234)
    local o = { steps = { "\xBB", "\xBC" }, ask = "cp" }
    assert(x.t:show_text(o))
    for _ = 1, 20 do x.frame() end
    assert(o.over and o.r == case[2], tostring(o.r))
    assert(x.steps[1].ui == TR.SAY and x.steps[2].ui == TR.ASK and x.steps[3].ui == TR.END)
    assert(x.m.read16(A.gSpecialVar_Result) == 0x1234)
  end
end

function T.box_session_waits_for_another_one()
  local x = stub_side()
  assert(x.t:show_text({ steps = { "\xBB" } }))
  assert(not x.t:show_text({ steps = { "\xBC" } }))
end

-- Through the client (lib/coop.lua): Coop:notify and coop.box reach the box only with the setting on and the patch in the game
local function client()
  local Coop = require("lib.coop")
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  env.tr_auto = true
  env.mem.write8(A.sGlobalScriptContextStatus, 2)
  local c = Coop.new(env)
  function c.frames(n) for _ = 1, n do c:on_frame(); F.stub_frame(env) end end
  return c, env
end

local function seen(env, text)
  for _, t in ipairs(env.notices) do if t == text then return true end end
  return false
end

function T.client_notice_goes_the_old_way_when_off_or_without_the_patch()
  local c, env = client()
  c:notify("Off")
  assert(seen(env, "Off") and #c.gbox.q == 0)
  c:textbox(true)
  c:to_box("No patch yet")
  assert(seen(env, "No patch yet") and #c.gbox.q == 0)
end

function T.client_notice_opens_in_the_box_and_leaves_the_game_free()
  local c, env = client()
  assert(c:install())
  c.frames(10)
  c:textbox(true)
  c:notify("In the box")
  assert(#c.gbox.q == 1 and not seen(env, "In the box"))
  c.frames(60)
  assert(c.gbox.shown == 1 and c.gbox.showing == nil and c.trade.s == nil and c.box:u8("TR_ACTIVE") == 0)
  assert(not seen(env, "In the box") and c.trade.last.role == "N")
  c:textbox(false)
  c:notify("Off again")
  assert(seen(env, "Off again"))
end

return T
