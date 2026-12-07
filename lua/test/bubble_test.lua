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

return T
