-- SPDX-License-Identifier: GPL-3.0-or-later

-- lib/logline.lua: a long console line survives the core's 4095-byte cut, a notice has its own prefix
local L = require("lib.logline")
local T = {}

local CORE_LIMIT = 4095

function T.a_short_line_goes_out_whole()
  local out = L.lines("@@coop-status {\"v\":1}", 1)
  assert(#out == 1 and out[1] == "@@coop-status {\"v\":1}")
  local edge = "@@coop-status " .. string.rep("x", L.LINE_MAX - 14)
  assert(#L.lines(edge, 1) == 1, "a line at the limit is not cut")
end

function T.a_long_line_is_pieces_that_fit_the_core()
  local text = "@@coop-status " .. string.rep("0000f0fff0f6", 2000) -- 24 kB, the shape of the OBS icon rows
  local out = L.lines(text, 12)
  assert(#out >= 8, #out)
  for i, l in ipairs(out) do
    assert(#l <= CORE_LIMIT, "piece " .. i .. " is " .. #l .. " bytes")
    assert(l:find("^@@coop%-part 12 " .. i .. "/" .. #out .. " "), l:sub(1, 30))
  end
  assert(L.join(out) == text, "the pieces put the line back together")
end

function T.every_size_around_the_limits_is_exact()
  for _, n in ipairs({ 3499, 3500, 3501, 3999, 4095, 4096, 5999, 6000, 6001, 8999, 9000, 9001, 20000 }) do
    local text = "@@coop-status " .. string.rep("a", n)
    local out = L.lines(text, n)
    for _, l in ipairs(out) do assert(#l <= CORE_LIMIT, n .. ": " .. #l) end
    assert(L.join(out) == text, "size " .. n)
  end
end

function T.pieces_never_split_a_utf8_character()
  local text = "@@coop-status " .. string.rep("\u{e9}", 5000) .. string.rep("\u{1F600}", 1500) -- 2- and 4-byte characters
  local out = L.lines(text, 3)
  for _, l in ipairs(out) do
    local slice = l:match("^@@coop%-part %d+ %d+/%d+ (.*)$")
    assert(utf8.len(slice), "a piece must be valid UTF-8: " .. l:sub(1, 40))
    assert(#l <= CORE_LIMIT)
  end
  assert(L.join(out) == text)
end

function T.a_piece_keeps_the_spaces_at_its_ends()
  local text = "@@coop-status " .. string.rep("a b ", 4000) -- slices end and begin on spaces
  local out = L.lines(text, 5)
  assert(L.join(out) == text)
end

function T.join_refuses_what_is_not_a_complete_line()
  local out = L.lines("@@coop-status " .. string.rep("x", 9000), 4)
  assert(#out == 4 or #out == 3, #out)
  assert(L.join({ out[1], out[2] }) == nil, "a piece is missing")
  assert(L.join({ out[1], "@@coop-part 5 2/" .. #out .. " x" }) == nil, "another line's piece")
  assert(L.join({ "hello" }) == nil)
end

function T.a_clipped_text_never_ends_in_half_a_letter()
  assert(L.clip("abc", 10) == "abc" and L.clip("abcdef", 3) == "abc")
  for max = 1, 12 do
    local out = L.clip("a\u{00F1}\u{00E9}o\u{00FC}\u{00DF}x\u{00C9}", max)
    assert(utf8.len(out) and #out <= max, max)
  end
end

function T.the_notice_prefix_is_a_distinct_whole_word()
  assert(L.NOTICE_PREFIX == "@@coop-notice ")
  assert(L.PART_PREFIX == "@@coop-part ")
  -- no other prefix the client writes starts with either of them, so the portal cannot mistake one for another
  for _, other in ipairs({ "@@coop-status ", "@@coop-event ", "@@coop-perf ", "@@coop-debug " }) do
    assert(not other:find(L.NOTICE_PREFIX, 1, true) and not L.NOTICE_PREFIX:find(other, 1, true))
  end
end

return T
