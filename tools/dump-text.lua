-- SPDX-License-Identifier: GPL-3.0-or-later

-- Prints the mod's in-game messages of one language as "key<TAB>hex", the hex being the bytes trade.text() gives (the game's
-- charset). Run from the repository root:  lua tools/dump-text.lua <lang>      (read by tools/text-width.mjs)
-- A key the language file lacks prints its English text, exactly as the game would.
local here = (arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$")) or "."
package.path = here .. "/../lua/?.lua;" .. package.path
local lang = arg[1] or "en"
local romselect = require("lib.romselect")
romselect.current = { lang = lang }
if lang ~= "en" then
  local path = assert(package.searchpath("data.text." .. lang, package.path), "no file for language " .. lang)
  assert(loadfile(path)) -- a broken file must fail here: strings.lua would fall back to English
end
local strings = require("lib.strings")
local trade = require("lib.trade")
local en = require("data.text.en")
local keys = {}
for k in pairs(en) do keys[#keys + 1] = k end
table.sort(keys)
for _, k in ipairs(keys) do
  io.write(k, "\t", (trade.text(strings.get(k)):gsub(".", function(c) return string.format("%02x", c:byte()) end)), "\n")
end
