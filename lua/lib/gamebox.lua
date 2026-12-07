-- SPDX-License-Identifier: GPL-3.0-or-later

-- The mod's and the portal's texts in the game's own message box, a setting of the
-- player's device (off = the notices stay where they always were: the portal's panel, mGBA's console buffer).
--
-- Nothing here draws or invents a box: a text goes through the stub's UI script (lib/trade.lua, patches/coop.c tr_step), which is
-- the game's own `message; waitmessage; waitbuttonpress` and `yesnobox` run by the engine's script context on the field message box,
-- `lockall` before and `releaseall` after. This module only queues the texts, turns them into the game's charset, cuts them into
-- lines that fit the box (the ROM's own glyph widths) and pages, and decides what waits and what falls back.
--
-- A notice waits M.WAIT frames for the player to be free (lib/coop.lua Coop:_gbox_free: in the overworld, no script, menu, shared
-- scene or command of ours); after that it is shown the old way (the fallback), never lost and never shown late. A question (yes/no)
-- waits as long as it is still open (its `valid` says so): the menu keeps the other way to answer it.
local mailbox = require("lib.mailbox")
local trade = require("lib.trade")
local N = require("lib.names")

local M = {}
M.WAIT = 180       -- frames a notice waits for the player to be free before it falls back (3 s)
M.QUEUE = 6        -- notices waiting at most; an older one falls back when a seventh comes
M.BOX_PX = 208     -- the text area of the message box: FireRed's 26 tiles (Emerald's 27 are 216 px); one width that fits both
M.LINES = 2        -- lines per page of the message box
M.BYTES = mailbox.TR_TEXT_BYTES - 1 -- one step of the UI script (TR_TEXT, the end byte after it)
M.GUESS_PX = 8     -- a glyph's width where the ROM's table has no address: wider than any letter of the two fonts
M.WIDTHS = N("gFontNormalLatinGlyphWidths") -- a byte per character code: how far the pen moves (false: no address on this game)

local SPACE, NL, PAGE = 0x00, 0xFE, 0xFB
-- characters the game's charset lacks (data/charset.lua lists only what was read from the ROMs): the nearest it has
local SUBST = { ["->"] = "-", ["\""] = "'", ["("] = "- ", [")"] = "", [";"] = ",", ["&"] = "and", ["\u{2019}"] = "'", ["\u{2018}"] = "'",
  ["\u{201C}"] = "'", ["\u{201D}"] = "'", ["\u{201E}"] = "'", ["\u{2013}"] = "-", ["\u{2014}"] = "-", ["\u{AB}"] = "'", ["\u{BB}"] = "'",
  ["\u{A0}"] = " ", ["\u{202F}"] = " " } -- the portal's Spanish, French, Italian and German quotes and spaces too

--- The game's bytes of a UTF-8 text (lib/trade.lua M.text: the verified charset), after the substitutions above
---@param s string UTF-8 text
---@return string bytes
function M.encode(s)
  s = s:gsub("%s*%->%s*", " - ")
  for from, to in pairs(SUBST) do
    if from ~= "->" then s = s:gsub(from:gsub("%p", "%%%0"), to) end
  end
  s = s:gsub("%- %- ", "- "):gsub("  +", " ")
  return trade.text(s)
end

--- width(byte) -> pixels. Lines of at most px pixels, broken at spaces (a word wider than a line is cut), a "\n" of the text kept as
--- a break. -> pages: { { line, line }, ... }, each line a string of the game's bytes.
---@param bytes string
---@param width fun(byte:integer):integer
---@param px integer
---@return string[][] pages
function M.lines(bytes, width, px)
  local lines, cur, cur_px = {}, {}, 0
  local function flush() lines[#lines + 1] = table.concat(cur); cur, cur_px = {}, 0 end
  for para in (bytes .. string.char(NL)):gmatch("([^\254]*)\254") do
    for word in para:gmatch("[^%z]+") do
      local wpx = 0
      for i = 1, #word do wpx = wpx + width(word:byte(i)) end
      local sp = #cur > 0 and width(SPACE) or 0
      if #cur > 0 and cur_px + sp + wpx > px then flush(); sp = 0 end
      if wpx > px then -- a word wider than the box: cut it where it reaches the edge
        for i = 1, #word do
          local c = word:byte(i)
          if cur_px + sp + width(c) > px and #cur > 0 then flush(); sp = 0 end
          cur[#cur + 1] = (sp > 0 and string.char(SPACE) or "") .. string.char(c)
          cur_px, sp = cur_px + sp + width(c), 0
        end
      else
        cur[#cur + 1] = (sp > 0 and string.char(SPACE) or "") .. word
        cur_px = cur_px + sp + wpx
      end
    end
    if #cur > 0 then flush() end
  end
  return lines
end

--- The steps of a text: each a string of at most M.BYTES game bytes holding whole pages (lines joined by a new line, pages by the
--- game's own "wait for A, then a clean box"); the printer pages them natively. A page longer than a step is cut into steps.
---@param lines string[][]
---@param per_page integer
---@param max integer
---@return string[]
function M.steps(lines, per_page, max)
  local pages = {}
  for i = 1, #lines, per_page do pages[#pages + 1] = table.concat(lines, string.char(NL), i, math.min(i + per_page - 1, #lines)) end
  local out, cur = {}, nil
  for _, p in ipairs(pages) do
    if cur and #cur + 1 + #p <= max then
      cur = cur .. string.char(PAGE) .. p
    else
      if cur then out[#out + 1] = cur end
      cur = p:sub(1, max)
    end
  end
  if cur then out[#out + 1] = cur end
  return out
end

local G = {}
G.__index = G

--- mem: the game's memory (read8 for the glyph widths); widths: an optional width(byte) for the tests
---@param mem table memory reader
---@param widths (fun(byte:integer):integer)?
---@return table
function M.new(mem, widths)
  return setmetatable({ mem = mem, width = widths, q = {}, on = false, showing = nil, shown = 0, fell = 0 }, G)
end

-- The ROM's glyph widths, read once (256 bytes)
function G:_width()
  if self.width then return self.width end
  local t = {}
  for b = 0, 255 do t[b] = M.WIDTHS and self.mem.read8(M.WIDTHS + b) or M.GUESS_PX end
  self.width = function(b) return t[b] or M.GUESS_PX end
  return self.width
end

--- A text cut into the steps of the UI script
---@param text string
---@return string[]
function G:steps(text)
  return M.steps(M.lines(M.encode(text), self:_width(), M.BOX_PX), M.LINES, M.BYTES)
end

--- Queue a text. o = { text, ask = an id for a question (nil: a notice), valid = function() -> still open (a question),
--- answer = function(yes) (a question: true = YES, false = NO or B), fallback = function(text) (a notice that cannot be shown) }
---@param o table
---@param frame integer
function G:push(o, frame)
  for _, e in ipairs(self.q) do
    if e.text == o.text and e.ask == o.ask then return end -- the same text already waits
  end
  if self.showing and self.showing.text == o.text and self.showing.ask == o.ask then return end
  o.at = frame
  if o.ask then -- a question before the notices: it is what the player has to answer
    local i = 1
    while self.q[i] and self.q[i].ask do i = i + 1 end
    table.insert(self.q, i, o)
  else
    self.q[#self.q + 1] = o
  end
  local n = 0
  for i = #self.q, 1, -1 do
    if not self.q[i].ask then
      n = n + 1
      if n > M.QUEUE then self:_fall(table.remove(self.q, i)) end
    end
  end
end

function G:_fall(e)
  self.fell = self.fell + 1
  if e.fallback then e.fallback(e.text) end
end

--- The setting turned off: what waits goes the old way at once
function G:off()
  self.on = false
  for _, e in ipairs(self.q) do if not e.ask then self:_fall(e) end end
  self.q = {}
end

--- One frame. free(): the player can be given a box now. start(e): hand e.steps (and e.ask) to the UI script (lib/trade.lua
--- Trade:show_text), false when it cannot take them now; it sets e.over and e.r when it ends. running(e): its session still exists (a
--- reset or an error ends it without e.over).
---@param frame integer
---@param free fun():boolean
---@param start fun(e:table):boolean
---@param running boolean?
function G:tick(frame, free, start, running)
  local e = self.showing
  if e then
    if e.over then self:_done(e, e.r) elseif not running(e) then self:_done(e, "gone") end
    return
  end
  local i = 1
  while self.q[i] do -- the notices that waited too long, and the questions that are no longer open
    e = self.q[i]
    if e.ask and e.valid and not e.valid() then table.remove(self.q, i)
    elseif not e.ask and frame - e.at > M.WAIT then self:_fall(table.remove(self.q, i))
    else i = i + 1 end
  end
  e = self.q[1]
  if not e or not free() then return end
  e.steps = e.steps or self:steps(e.text)
  e.over, e.r = nil, nil
  if start(e) then
    table.remove(self.q, 1)
    self.showing = e
  end
end

-- r: nil = the script never opened (a question waits again, a notice falls back), "shown", "gone", true / false (the answer)
function G:_done(e, r)
  self.showing = nil
  if r == nil then
    if e.ask then table.insert(self.q, 1, e) else self:_fall(e) end
    return
  end
  self.shown = self.shown + 1
  if e.ask and e.answer and (r == true or r == false) then e.answer(r) end
end

return M
