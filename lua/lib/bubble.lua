-- SPDX-License-Identifier: GPL-3.0-or-later

-- Partner bubbles: what the partner is busy with, as the other player sees it. The kind
-- goes to the partner as `bz` {k}; the receiver draws the game's own emote icon over the partner's ghost (patches/coop.c CMD_ICON)
-- and answers a press of A on the ghost with a line naming the kind. The stub draws two icons: "!" is a battle, a steady "?" a
-- script (talk), a blinking "?" a menu (busy). Pure rules, no memory and no socket: lib/coop.lua reads the
-- game and calls this.
local M = {}

-- "battle": a battle of their own (not ours); "talk": a script runs (a dialogue, a sign, the PC, a shop); "busy": the game is not
-- in the overworld in control and no script runs (a menu, a map load, a transition).
M.KINDS = { "battle", "talk", "busy" }

-- The icon sprites: 1 is the game's question mark, 2 its exclamation mark (the same sheet, the first frame; CMD_ICON arg).
M.ICON = { battle = 2, talk = 1, busy = 1 }

M.BLINK = 24 -- frames a busy icon is shown, then hidden
M.AWAY = 60 * 60 -- frames in one menu after which the reply says the partner is away

--- Whether the icon of that kind is hidden on this frame (only the menu's blinks).
---@param k string?
---@param frame integer
---@return boolean
function M.hidden(k, frame)
  return k == "busy" and frame // M.BLINK % 2 == 1
end

--- What a press of A answers: the kind, or "away" for a menu held a minute or more. "away" is worked out here, by the one who
--- asks, and never travels.
---@param k string? the partner's kind
---@param frames integer since it was first heard
---@return string?
function M.reply(k, frames)
  if k == "busy" and frames >= M.AWAY then return "away" end
  return k
end

--- The kind for one frame, or nil when there is nothing to show.
---   s.alone   no partner in the room
---   s.joint   what runs is shared with the partner: our own pair battle, trade, save, a request in flight
---   s.shared  a shared dialogue (both games run the same script, or a game's intro)
---   s.battle  the game is in a battle
---   s.free    the overworld, in control, no script (Coop:_free_for_pair)
---   s.script  a script context is running
---@param s table state flags
---@return string?
function M.kind(s)
  if s.alone or s.joint or s.shared then return nil end
  if s.battle then return "battle" end
  if s.free then return nil end
  return s.script and "talk" or "busy"
end

--- A kind from a peer's message: only a known one is kept.
---@param k any
---@return string?
function M.valid(k)
  for _, v in ipairs(M.KINDS) do if v == k then return k end end
  return nil
end

--- The string key of the reply to a press of A on a partner of that kind (data/text/<lang>.lua), or nil when they are free.
---@param k any
---@return string?
function M.reply_key(k)
  return (k == "away" or M.valid(k)) and "bubble." .. k or nil
end

return M
