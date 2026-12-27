-- SPDX-License-Identifier: GPL-3.0-or-later

local strings = require("lib.strings")
local romselect = require("lib.romselect")
local trade = require("lib.trade")
local en = require("data.text.en")
local charset = require("data.charset")
local T = {}

local root = (arg and arg[0] or "lua/test/run.lua"):gsub("\\", "/"):match("^(.*)/test/[^/]*$") or "lua"

local function read(path)
  local f = assert(io.open(root .. "/" .. path, "rb"), path)
  local s = f:read("a")
  f:close()
  return s
end

local function with_lang(lang, tbl, f)
  local saved, saved_mod = romselect.current, package.loaded["data.text." .. lang]
  romselect.current = { lang = lang }
  package.loaded["data.text." .. lang] = tbl
  local ok, err = pcall(f)
  romselect.current, package.loaded["data.text." .. lang] = saved, saved_mod
  assert(ok, err)
end

-- the placeholders of a string, in order: "%s%d%%" ...
local function holes(s)
  local out = {}
  for h in s:gmatch("%%([sd%%])") do out[#out + 1] = h end
  table.sort(out)
  return table.concat(out)
end

-- every character of s is ASCII the charset maps or one data/charset.lua holds; returns the first that is not
local function unencodable(s)
  for c in s:gmatch(utf8.charpattern) do
    if #c > 1 then
      if not charset[c] then return c end
    elseif not trade.text(c):byte() or (trade.text(c) == "\0" and c ~= " ") then return c end
  end
end

function T.english_is_the_default_and_the_fallback()
  romselect.current = nil
  assert(strings.lang() == "en" and strings.get("trade.waiting") == "Waiting for your partner...")
  -- a ROM whose language has no file: English, not an error
  with_lang("zz", nil, function() assert(strings.get("trade.waiting") == en["trade.waiting"]) end)
  -- a file holding one key: that key is translated, the rest is English
  with_lang("xx", { ["menu.cancel"] = "Annuler" }, function()
    assert(strings.lang() == "xx")
    assert(strings.get("menu.cancel") == "Annuler")
    assert(strings.get("trade.waiting") == en["trade.waiting"], "a missing key falls back to English")
  end)
  -- a key nobody defined shows as its own name
  assert(strings.get("no.such.key") == "no.such.key")
end

function T.record_language_is_read_from_the_rom_record()
  local roms = require("data.roms")
  for _, r in ipairs(roms) do assert(type(r.lang) == "string" and r.lang:match("^%l%l$"), r.id .. " needs a lang") end
end

-- Every key the sources use exists, and every key in the table is used (dead keys rot).
function T.keys_match_the_sources()
  local src = read("lib/trade.lua") .. read("lib/sibtext.lua") .. require("test.coop_src").text(function(name) return read("lib/" .. name .. ".lua") end) .. read("lib/coop_trio.lua") .. read("lib/screen.lua") .. read("lib/story.lua") .. read("lib/challenge.lua")
    .. read("lib/gifts.lua") .. read("lib/extras.lua") .. read("lib/pair.lua") .. read("lib/coop_ko.lua") .. read("data/intro.lua") .. read("data/bpre/intro.lua") -- the intro's per-ROM wait texts
  local used = {}
  for k in src:gmatch('T%("([%w_.]+)"') do used[k] = true end
  for k in src:gmatch('strings%.get%("([%w_.]+)"') do used[k] = true end
  for k in src:gmatch('"([%w_]+%.[%w_]+)"') do if en[k] then used[k] = true end end
  -- keys built at run time: fail.<why>, cancelled.<kind>, the menu rows, signal.<n>, note.nc_<why> and the siblings line
  -- (intro.gender[_narrow][_host][_girl]); the prefix a source holds before the run-time part is not a key
  for k in pairs(used) do if k:match("[._]$") then used[k] = nil end end
  for k in pairs(en) do
    if k:match("^fail%.") or k:match("^cancelled%.") or k:match("^signal%.%d$") or k:match("^note%.nc_") or k:match("^intro%.gender") or k:match("^sib%.") or k:match("^bubble%.") then used[k] = true end
  end
  for k in pairs(used) do assert(en[k], "the sources use a key the English table lacks: " .. k) end
  for k in pairs(en) do assert(used[k], "key not used anywhere: " .. k) end
end

function T.every_language_file_is_consistent_with_english()
  local langs = { en = true }
  for _, r in ipairs(require("data.roms")) do langs[r.lang] = true end
  for lang in pairs(langs) do
    local ok, t = pcall(require, "data.text." .. lang)
    if ok then
      for k, s in pairs(t) do
        assert(en[k], lang .. ": key not in English (typo?): " .. k)
        assert(type(s) == "string")
        assert(holes(s) == holes(en[k]), lang .. ": placeholders differ from English in " .. k)
        local bad = unencodable(s)
        assert(not bad, lang .. ": character not in data/charset.lua in " .. k .. ": " .. tostring(bad))
      end
    end
  end
end

local LANGUAGES = { "es", "fr", "de", "it" }

-- the file is read like the game reads it, but a broken file is an error here (strings.lua falls back to English instead, so a
-- syntax error in a translation would otherwise pass every test as English)
local function load_language(lang)
  local path = assert(package.searchpath("data.text." .. lang, package.path), "no file for language " .. lang)
  local chunk, err = loadfile(path)
  assert(chunk, lang .. ": " .. tostring(err))
  local t = chunk()
  assert(type(t) == "table", lang .. ": the file must return a table")
  return t
end

function T.every_language_file_has_exactly_the_keys_of_english()
  for _, lang in ipairs(LANGUAGES) do
    local t = load_language(lang)
    local missing, extra = {}, {}
    for k in pairs(en) do if t[k] == nil then missing[#missing + 1] = k end end
    for k in pairs(t) do if en[k] == nil then extra[#extra + 1] = k end end
    table.sort(missing); table.sort(extra)
    assert(#missing == 0, lang .. ": missing keys: " .. table.concat(missing, ", "))
    assert(#extra == 0, lang .. ": keys not in English: " .. table.concat(extra, ", "))
    for k, s in pairs(t) do
      assert(type(s) == "string" and s ~= "", lang .. ": " .. k .. " must be a non-empty string")
      assert(holes(s) == holes(en[k]), lang .. ": placeholders differ from English in " .. k)
      -- the %s / %d run in the same order as in English (string.format has no positional arguments)
      local order, en_order = {}, {}
      for h in s:gsub("%%%%", ""):gmatch("%%([sd])") do order[#order + 1] = h end
      for h in en[k]:gsub("%%%%", ""):gmatch("%%([sd])") do en_order[#en_order + 1] = h end
      assert(table.concat(order) == table.concat(en_order), lang .. ": placeholder order differs in " .. k)
      local bad = unencodable(s)
      assert(not bad, lang .. ": character not in data/charset.lua in " .. k .. ": " .. tostring(bad))
    end
  end
end

-- every character of every language encodes to a game byte and decodes back (the round trip of charset_round_trips, on the real
-- strings): a character the charset lacks would print as a space
function T.every_language_round_trips_through_the_charset()
  for _, lang in ipairs({ "en", table.unpack(LANGUAGES) }) do
    local t = lang == "en" and en or load_language(lang)
    for k, s in pairs(t) do
      local bytes = trade.text(s)
      assert(not bytes:find("\255"), lang .. ": " .. k .. " holds the end-of-text byte")
      local back = trade.untext(bytes .. "\255")
      local want = s:gsub("…", "..."):gsub("\n", "") -- untext drops the line breaks
      assert(back == want, lang .. ": " .. k .. " does not round-trip: " .. back)
      -- no character other than a plain space became the space byte
      local plain, i = 0, 0
      for c in s:gmatch(utf8.charpattern) do
        i = i + 1
        local b = trade.text(c)
        assert(c == " " or c == "\n" or b ~= "\0", lang .. ": " .. k .. " would print a space for " .. c)
        plain = plain + 1
      end
      assert(plain > 0)
    end
  end
end

-- The players are siblings and co-protagonists: the intro line never calls one of them little; the beats' pages exist for a duo (one
-- %s) and a trio (two), in every language.
function T.siblings_wording()
  for k, v in pairs(en) do
    if k:match("^intro%.gender") then assert(not v:lower():find("little"), k .. " says little") end
  end
  for _, lang in ipairs({ "en", "es", "fr", "de", "it" }) do
    local t = require("data.text." .. lang)
    for _, beat in ipairs({ "truck", "birch", "wallace", "balls", "dex", "hof" }) do
      local one, two = t["sib." .. beat], t["sib." .. beat .. "_trio"]
      assert(one and two, lang .. " lacks sib." .. beat)
      local _, n1 = one:gsub("%%s", "")
      local _, n2 = two:gsub("%%s", "")
      assert(n1 == 1 and n2 == 2, lang .. " sib." .. beat .. " has the wrong number of names")
    end
  end
end

-- The long notices fit the notice box.
function T.join_notices_fit_the_box()
  for _, lang in ipairs({ "en", table.unpack(LANGUAGES) }) do
    local t = lang == "en" and en or load_language(lang)
    for _, k in ipairs({ "note.own_world", "note.own_mode", "note.peer_cfg", "note.peer_nosave", "note.wait_through_back", "note.cp_kept" }) do
      local n = utf8.len(t[k])
      assert(n <= 150, lang .. " " .. k .. ": " .. n .. " characters")
    end
  end
end

-- A talk to a character the partner is talking to: who is busy, and when one can talk (two sentences, one name)
function T.a_busy_character_notice_is_complete()
  for _, lang in ipairs({ "en", table.unpack(LANGUAGES) }) do
    local s = (lang == "en" and en or load_language(lang))["npc.busy"]
    assert(holes(s) == "s" and s:match("^%%s .+%.\n.+%.$") and utf8.len(s) <= 150, lang .. " npc.busy: " .. s)
  end
end

function T.charset_round_trips()
  local seen = {}
  for c, b in pairs(charset) do
    assert(b >= 0 and b <= 0xFE, c)
    assert(not seen[b], "two characters with the byte " .. b)
    seen[b] = c
  end
  for c, b in pairs(charset) do
    local bytes = trade.text(c)
    assert(bytes == string.char(b), "text(" .. c .. ")")
    assert(trade.untext(bytes .. "\255") == (c == "…" and "..." or c), "untext of " .. c)
  end
  -- ASCII too, and a whole sentence
  local s = "Pokémon: ¿Qué? ¡Sí! Fußgänger über cœur là-bas ÑÁÉÜ, 0123456789 100%"
  local back = trade.untext(trade.text(s) .. "\255")
  assert(back == s, back)
  -- no accent byte is also an ASCII byte
  for _, b in pairs({ 0x00, 0xA1, 0xBB, 0xD5, 0xAB, 0xAC, 0xAD, 0xAE, 0xB4, 0xB8, 0xBA, 0xF0, 0x5B }) do
    assert(not seen[b] or b == 0xB0, string.format("accent collides with %02X", b))
  end
end

function T.english_fits_the_charset()
  for k, s in pairs(en) do
    local bad = unencodable(s)
    assert(not bad, k .. ": character not encodable: " .. tostring(bad))
  end
end

return T
