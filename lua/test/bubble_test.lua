-- SPDX-License-Identifier: GPL-3.0-or-later

-- Partner bubbles: the rule that says what a game is busy with (lib/bubble.lua) and the reply a press of A on a busy partner gets.
local bubble = require("lib.bubble")
local strings = require("lib.strings")

local T = {}

function T.kind()
  assert(bubble.kind({ free = true }) == nil, "free: nothing")
  assert(bubble.kind({ free = false, script = true }) == "talk", "a script runs: talking")
  assert(bubble.kind({ free = false }) == "busy", "a menu or a map load: busy")
  assert(bubble.kind({ free = false, battle = true, script = true }) == "battle", "a battle wins over a script")
  assert(bubble.kind({ free = false, battle = true, joint = true }) == nil, "our own pair battle is not a bubble")
  assert(bubble.kind({ free = false, script = true, shared = true }) == nil, "the same shared dialogue: no bubble")
  assert(bubble.kind({ free = false, alone = true }) == nil, "nobody to tell")
end

function T.icons_and_replies()
  assert(bubble.ICON.battle ~= bubble.ICON.talk, "a battle has its own icon")
  assert(bubble.ICON.talk == bubble.ICON.busy)
  assert(bubble.valid("talk") == "talk" and bubble.valid("x") == nil and bubble.valid(nil) == nil)
  assert(bubble.reply_key(nil) == nil and bubble.reply_key("junk") == nil)
  for _, k in ipairs(bubble.KINDS) do
    local key = bubble.reply_key(k)
    assert(key and strings.get(key) ~= key, "a string for " .. k)
    assert(strings.get(key):find("%%s"), "it names the player: " .. k)
  end
end

-- talk and busy share the question mark, the only other icon the stub draws: busy blinks it
function T.talk_and_busy_look_different()
  local seen = {}
  for _, k in ipairs({ "talk", "busy" }) do
    local hidden = 0
    for f = 0, 2 * bubble.BLINK - 1 do if bubble.hidden(k, f) then hidden = hidden + 1 end end
    seen[k] = hidden
  end
  assert(seen.talk == 0, "a talk shows a steady icon")
  assert(seen.busy == bubble.BLINK, "a menu blinks it, half of the time")
  assert(not bubble.hidden("battle", bubble.BLINK))
end

function T.a_long_menu_reads_away()
  assert(bubble.reply("busy", 0) == "busy" and bubble.reply("busy", bubble.AWAY - 1) == "busy")
  assert(bubble.reply("busy", bubble.AWAY) == "away")
  assert(bubble.reply("talk", bubble.AWAY * 2) == "talk", "a talk or a battle is never read as away")
  assert(bubble.reply("battle", bubble.AWAY * 2) == "battle" and bubble.reply(nil, 9) == nil)
  assert(bubble.reply_key("away") == "bubble.away" and strings.get("bubble.away"):find("%%s"))
  assert(bubble.valid("away") == nil, "away is never on the wire: an older client keeps reading busy")
end

function T.the_talk_line_is_true_in_a_shop()
  assert(strings.get("bubble.talk"):find("shop") and strings.get("bubble.talk"):find("PC"))
end

-- the icon sprite itself blinks: the invisible bit of our own sprite, never another one's
function T.the_busy_icon_blinks_in_the_game()
  require("lib.coop")
  local C = require("lib.coop.common")
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local mem = F.mem()
  local at = A.gSprites + 7 * 0x44
  mem.write8(at + 0x3E, 1)
  local c = setmetatable({ env = { mem = mem }, frame = 0, icons = { { sp = 7, obj = 3, arg = 1 } },
    bz_peer = { [1] = "busy" }, is_host = false }, { __index = C.Coop })
  local peers = require("lib.peers")
  c.bz_peer = { [peers.HOST_SEAT] = "busy" }
  mem.write16(at + 0x3C, C.M.ICON_MARK); mem.write16(at + 0x2E, 3); mem.write16(at + 0x30, 1)
  c.frame = bubble.BLINK; c:_icon_blink()
  assert(mem.read8(at + 0x3E) == 5, "hidden on the odd half")
  c.frame = 2 * bubble.BLINK; c:_icon_blink()
  assert(mem.read8(at + 0x3E) == 1, "shown on the even half")
  c.frame = bubble.BLINK; c:_icon_blink(); c.bz_peer[peers.HOST_SEAT] = "talk"; c:_icon_blink()
  assert(mem.read8(at + 0x3E) == 1, "a talk that follows a menu is steady")
  mem.write16(at + 0x3C, 0); c.bz_peer[peers.HOST_SEAT] = "busy"; c:_icon_blink()
  assert(mem.read8(at + 0x3E) == 1, "a slot the game reused is left alone")
end

-- `bz` says "f" only when the game is really free: no battle, no script (a waiting one included: a shop), no talk of its own.
-- A shared scene or a joint activity shows no kind and is not free either.
function T.the_sender_says_free_only_when_it_is()
  require("lib.coop")
  local C = require("lib.coop.common")
  local F = require("test.fake")
  local A = require("data.symbols").addr
  local mem = F.mem()
  local sent = {}
  local free = true
  local c = setmetatable({ env = { mem = mem }, frame = 0, in_room = true, partner_present = true, ingame = true,
    pair = { busy = function() return false end }, trade = { busy = function() return false end }, screen = {},
    npcs = {}, send = function(_, m) sent[#sent + 1] = m end, _free_for_pair = function() return free end }, { __index = C.Coop })
  local function ticks(n) for _ = 1, n or 20 do c:_bz_tick() end return sent[#sent] end
  mem.write8(A.sGlobalScriptContextStatus, 2)
  local m = ticks()
  assert(m.k == nil and m.f == true, "free")
  mem.write8(A.sGlobalScriptContextStatus, 1); free = false -- a script that waits: a shop, a PC
  m = ticks()
  assert(m.k == "talk" and m.f == nil, "a shop is a talk, not a menu")
  c.scene = { state = "shared" }
  m = ticks()
  assert(m.k == nil and m.f == nil, "a shared scene: no bubble, not free")
  c.scene = nil; mem.write8(A.sGlobalScriptContextStatus, 2)
  m = ticks()
  assert(m.k == "busy" and m.f == true, "a menu is no talk")
  c.npcs.talk = { lid = 1 }
  assert(ticks().f == nil, "a talk still open")
end

function T.the_receiver_keeps_since_when_the_partner_is_free()
  require("lib.coop")
  local C = require("lib.coop.common")
  local c = setmetatable({ frame = 10, is_host = true, send = function() end }, { __index = C.Coop })
  c:_heard_bz(2, { t = "bz", f = true }); c.frame = 50; c:_heard_bz(2, { t = "bz", k = "busy", f = true })
  assert(c:_free_since(2) == 10, "since the first word of it")
  c:_heard_bz(2, { t = "bz", k = "talk" })
  assert(c:_free_since(2) == nil)
  c:_heard_bz(2, { t = "bz" })
  assert(c:_free_since(2) == nil, "an older client says nothing about it: the hold times out as before")
end

return T
