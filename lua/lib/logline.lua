-- SPDX-License-Identifier: GPL-3.0-or-later

-- The lines the Lua client writes to the console, and how a long one survives the trip.
--
-- The portal's core cuts a console line at 4095 bytes (portal/src/mgba_core.cpp on_log). A line cut there is no longer JSON, and
-- the portal used to show every line it could not understand as a notice: the status line, once the OBS icons made it longer than
-- that, was drawn on the game screen. Now two rules hold:
--   * a line that could be longer than LINE_MAX is sent as numbered pieces ("coop-part <seq> <i>/<n> <slice>") that the portal
--     puts back together (portal.gd take_part); a line that fits goes out as before;
--   * what the player may read is a notice line: NOTICE_PREFIX .. text. The portal shows nothing else (notice_filter.gd).
local M = {}

M.NOTICE_PREFIX = "@@coop-notice "
M.PART_PREFIX = "@@coop-part "
M.LINE_MAX = 3500 -- a whole line up to here goes out as one line (the core's limit is 4095 bytes)
M.SLICE_MAX = 3000 -- the text of one piece; its header ("coop-part 12345 99/99 ") is under 40 bytes

-- A slice end that does not fall inside a UTF-8 sequence: the piece is text the portal decodes by itself.
local function cut_at(s, from, want)
  local to = math.min(#s, from + want - 1)
  if to >= #s then return #s end
  while to > from do
    local b = s:byte(to + 1)
    if b < 0x80 or b >= 0xC0 then break end -- the next byte starts a character: cutting after `to` is clean
    to = to - 1
  end
  return to
end

--- `s` in at most `max` bytes, without half a letter at the end (an accent is two bytes).
---@param s string UTF-8 text
---@param max integer
---@return string
function M.clip(s, max) return s:sub(1, cut_at(s, 1, max)) end

--- The lines to log for `text` (a whole line, protocol prefix included): { text } when it fits, else the numbered pieces.
--- seq identifies the line, so pieces of an older one that never completed are dropped by the portal.
---@param text string
---@param seq integer
---@return string[]
function M.lines(text, seq)
  if #text <= M.LINE_MAX then return { text } end
  local slices, from = {}, 1
  while from <= #text do
    local to = cut_at(text, from, M.SLICE_MAX)
    slices[#slices + 1] = text:sub(from, to)
    from = to + 1
  end
  local out = {}
  for i, s in ipairs(slices) do
    out[i] = string.format("%s%d %d/%d %s", M.PART_PREFIX, seq, i, #slices, s)
  end
  return out
end

--- Puts the pieces of M.lines back together (the portal does the same in GDScript; this is for the tests and the harness).
---@param lines string[]
---@return string? text
function M.join(lines)
  local seq, n, parts, got = nil, nil, {}, 0
  for _, l in ipairs(lines) do
    local q, i, k, s = l:match("^@@coop%-part (%d+) (%d+)/(%d+) (.*)$")
    if not q then return nil end
    q, i, k = tonumber(q), tonumber(i), tonumber(k)
    if seq and (q ~= seq or k ~= n) then return nil end
    seq, n = q, k
    if not parts[i] then got = got + 1 end
    parts[i] = s
  end
  if got ~= n then return nil end
  return table.concat(parts)
end

return M
