-- SPDX-License-Identifier: GPL-3.0-or-later

-- Watching the partner's battle: the feed's rules (lib/watch.lua) and the viewer's view of it.
local watch = require("lib.watch")
local trade = require("lib.trade")
local peers = require("lib.peers")
local strings = require("lib.strings")
local rules = require("lib.rules")

local T = {}

-- a fake memory with one 88-byte BattlePokemon per battler at 0x1000 and a text buffer at 0x2000
local function fake(mons, text)
  local bytes = {}
  local function put(at, s) for i = 1, #s do bytes[at + i - 1] = s:byte(i) end end
  for b, m in pairs(mons) do
    local base = 0x1000 + b * 0x58
    put(base, string.pack("<I2", m.sp))
    put(base + 0x28, string.pack("<I2", m.h))
    put(base + 0x2A, string.char(m.l))
    put(base + 0x2C, string.pack("<I2", m.x))
    put(base + 0x30, trade.text(m.n) .. "\255")
    put(base + 0x4C, string.pack("<I4", m.st or 0))
  end
  put(0x2000, text or "\255")
  local mem = {}
  local function rd(at, n) local v = 0; for i = n - 1, 0, -1 do v = v << 8 | (bytes[at + i] or 0) end return v end
  function mem.read8(a) return rd(a, 1) end
  function mem.read16(a) return rd(a, 2) end
  function mem.read32(a) return rd(a, 4) end
  function mem.readRange(a, n) local t = {}; for i = 0, n - 1 do t[#t + 1] = string.char(bytes[a + i] or 0) end return table.concat(t) end
  return mem
end
local SYMS = { gBattleMons = 0x1000, gDisplayedStringBattle = 0x2000 }

function T.leads_read_only_the_field()
  local mem = fake({ [0] = { sp = 277, h = 12, l = 5, x = 20, n = "Mudkip" }, [1] = { sp = 263, h = 7, l = 3, x = 15, n = "Zigzagoon", st = 0x40 } })
  local l = watch.leads(mem, SYMS, {})
  assert(l[1].n == "Mudkip" and l[1].l == 5 and l[1].h == 12 and l[1].x == 20 and l[1].st == nil, "ours")
  assert(l[2].n == "Zigzagoon" and l[2].st == "par", "the foe's, paralysed")
  assert(watch.leads(fake({}), SYMS, {})[1] == nil, "an empty slot is nothing")
  -- the second and third battlers (a double's) are never read: only 0 and 1
  assert(#watch.message(l, {}).m == 2)
end

function T.text_lines()
  local mem = fake({}, trade.text("Wild ZIGZAGOON appeared!") .. "\254" .. trade.text("Go!") .. "\255")
  assert(watch.shown(mem, SYMS) == "Wild ZIGZAGOON appeared! Go!", watch.shown(mem, SYMS))
  local log = {}
  assert(watch.push(log, "a") and not watch.push(log, "a") and not watch.push(log, ""), "a repeat and an empty line are not news")
  for _, s in ipairs({ "b", "c", "d", "e", "f" }) do watch.push(log, s) end
  assert(#log == watch.LINES and log[1] == "c" and log[#log] == "f", "the last four")
end

function T.message_and_same()
  local a = watch.message({ { n = "A", sp = 1, l = 2, h = 3, x = 4 } }, { "x" }, nil)
  local b = watch.message({ { n = "A", sp = 1, l = 2, h = 3, x = 4 } }, { "x" }, nil)
  assert(watch.same(a, b) and not watch.same(a, nil))
  b.m[1].h = 2
  assert(not watch.same(a, b), "HP changed")
  assert(watch.message({}, {}, 1).o == "won" and watch.message({}, {}, 7).o == "caught" and watch.message({}, {}, 99).o == nil)
end

function T.sanitize_bounds_a_hostile_message()
  assert(watch.sanitize(nil) == nil and watch.sanitize({ k = "x" }) == nil and watch.sanitize("bs") == nil)
  assert(watch.sanitize({ k = "no" }).k == "no" and watch.sanitize({ k = "off" }).k == "off")
  local huge = {}
  for i = 1, 40 do huge[i] = { b = i % 2, n = ("N"):rep(300), s = 99999, l = 1e9, h = 5000, x = 10, t = "zzz" } end
  local s = watch.sanitize({ k = "on", m = huge, tx = { ("t"):rep(900), "", 5, "b", "c", "d", "e", "f" }, o = "bogus" })
  assert(#s.m == 2 and #s.m[1].n <= watch.MAX_NAME and s.m[1].s <= 2047 and s.m[1].l == 100 and s.m[1].h == 10 and s.m[1].t == nil, "values are bounded")
  assert(#s.tx <= watch.LINES and #s.tx[1] <= watch.MAX_LINE and s.o == nil, "lines and outcome are bounded")
  assert(#watch.sanitize({ k = "on", m = { { b = 7, x = 5 }, { b = 1 } } }).m == 0, "a row with no battler or no max HP is dropped")
end

function T.the_panel_view()
  local snap = watch.sanitize({ k = "on", m = { { b = 0, n = "A", s = 1, l = 5, h = 3, x = 9 } }, tx = { "hi" } })
  assert(watch.view("Bea", snap, true).state == "on" and watch.view("Bea", snap, true).m[1].n == "A")
  local ended = watch.view("Bea", snap, false)
  assert(ended.state == "ended" and ended.tx[1] == "hi", "the battle over: the last picture stays")
  snap.o = "won"
  assert(watch.view("Bea", snap, true).state == "ended" and watch.view("Bea", snap, true).o == "won", "the outcome ends it")
  assert(watch.view("Bea", watch.sanitize({ k = "no" }), true).state == "refused")
  assert(watch.view("Bea", nil, true).state == "waiting" and watch.view("Bea", nil, false).state == "ended", "nothing arrived (a lost message)")
end

function T.wired()
  assert(peers.CLASSES.bs == "broadcast", "bs has a class")
  assert(rules.defaults.own_watchable == true and not rules.is_shared("own_watchable"), "a personal setting, on by default")
  for _, k in ipairs({ "menu.watch", "bubble.watch_no" }) do assert(strings.get(k) ~= k, k) end
  assert(strings.get("bubble.watch_no"):find("%%s"))
end

return T
