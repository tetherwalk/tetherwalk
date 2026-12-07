-- SPDX-License-Identifier: GPL-3.0-or-later

-- The mod's own in-game messages: one English table (data/text/en.lua) and, per language, a file that holds only the keys it
-- translates (data/text/<lang>.lua). The language is the `lang` field of the active ROM's record (data/roms.lua, set by
-- lib/romselect.lua); a ROM without one, a language without a file and a key a file does not hold all fall back to English,
-- never to an error.
local romselect = require("lib.romselect")
local M = {}

-- mGBA refuses to load a file from a coroutine ("Function called from invalid context") and most of our messages are printed
-- from one (lib/trade.lua), so the tables are read here, when the module loads (main context, after the entry point routed the
-- ROM), never lazily inside get().
local loaded = {}
local function tbl(lang)
  if loaded[lang] == nil then
    local ok, t = pcall(require, "data.text." .. lang)
    loaded[lang] = ok and type(t) == "table" and t or false
  end
  return loaded[lang] or nil
end

--- The language code of the active ROM ("en" when none is selected).
---@return string
function M.lang()
  local rec = romselect.current
  return rec and rec.lang or "en"
end

--- The message for a key in the active language, falling back to English and then to the key itself: a key nobody defined is a bug in the code, not in a translation, so it prints as its own name and is seen (the unit test lists every key the sources use).
---@param key string
---@return string
function M.get(key)
  local lang = M.lang()
  local t = lang ~= "en" and tbl(lang)
  return (t and t[key]) or tbl("en")[key] or key
end

tbl("en")
tbl(M.lang())

return M
