-- SPDX-License-Identifier: GPL-3.0-or-later

-- (lib/sibtext.lua, lua/data/<id>/sibs.lua): the siblings' pages on a made-up ROM, and the generated data of every record
local fake = require("test.fake")
local sibtext = require("lib.sibtext")
local rom = require("lib.rom")
local T = {}

local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local DATA = here .. "/../data/"

local ORIG1, ORIG2 = 0x08300000, 0x08300100
local AT1, AT2 = 0x08200010, 0x08200050
local DATA1 = { id = "test", game = "frlg", block = 0xE000, slot = 0x200, beats = {
  { id = "balls", at = AT1, orig = ORIG1, pre = "0f00", len = 5 },
  { id = "dex", at = AT2, orig = ORIG2, pre = "0f00", len = 3 },
} }

local function put(m, a, bytes) for i = 1, #bytes do m.write8(a + i - 1, bytes:byte(i)) end end

local function image(opts)
  opts = opts or {}
  local m = fake.mem()
  local logs, writes = {}, 0
  local env = { mem = m, log = function(s) logs[#logs + 1] = s end,
    rom_write8 = function(off, v) writes = writes + 1; m.write8(0x08000000 + off, v) end }
  put(m, ORIG1, "\xBB\xBC\xBD\xFE\xBE\xFF")
  put(m, ORIG2, "\xC0\xC1\xC2\xFF")
  put(m, AT1 - 2, "\x0F\x00" .. string.pack("<I4", opts.moved and ORIG1 + 8 or ORIG1))
  put(m, AT2 - 2, (opts.op or "\x0F\x00") .. string.pack("<I4", ORIG2))
  return env, logs, function() return writes end
end

local function slot(i) return sibtext.slot_of(DATA1, i) end

function T.name_ok_takes_charset_bytes_only()
  assert(sibtext.name_ok("bbbcbd") == "\xBB\xBC\xBD")
  assert(sibtext.name_ok("bbbcbdff") == nil, "the end byte is not a name")
  assert(sibtext.name_ok("bbfb") == nil and sibtext.name_ok("bbfc01") == nil, "controls")
  assert(sibtext.name_ok("") == nil and sibtext.name_ok("b") == nil and sibtext.name_ok("zz") == nil and sibtext.name_ok(5) == nil)
  assert(sibtext.name_ok("bbbcbdbebfc0c1c2") == nil, "more than 7 bytes")
  assert(sibtext.name_ok("bbbcbdbebfc0c1") == "\xBB\xBC\xBD\xBE\xBF\xC0\xC1")
end

function T.apply_splices_the_page_after_the_original()
  local env = image()
  local s = sibtext.new(env, DATA1)
  assert(s:state(1) == "orig" and s:showing() == 0)
  assert(s:apply(1, "\xD5\xD6"))
  local want = "\xBB\xBC\xBD\xFE\xBE" .. "\xFB" .. "\xD5\xD6" .. "\xFF"
  assert(env.mem.readRange(slot(1), #want) == want, "the game's own text, a break, our page, the end")
  assert(env.mem.read32(AT1) == slot(1), "the pointer is the slot")
  assert(env.mem.read32(AT2) == ORIG2, "the other beat is untouched")
  assert(s:state(1) == "ours" and s:showing() == 1)
  assert(slot(1) == rom.TOP + 0xE000 and slot(2) == slot(1) + 0x200)
end

function T.restore_puts_the_pointer_back_byte_for_byte()
  local env = image()
  local before = env.mem.readRange(0x08200000, 0x100)
  local s = sibtext.new(env, DATA1)
  assert(s:apply(1, "\xD5") and s:apply(2, "\xD6"))
  assert(s:restore(1) and s:restore(2) and s:showing() == 0)
  assert(env.mem.readRange(0x08200000, 0x100) == before, "the scripts are as they were")
  assert(env.mem.readRange(ORIG1, 6) == "\xBB\xBC\xBD\xFE\xBE\xFF", "the original text is never written")
end

function T.apply_twice_writes_nothing_more()
  local env, _, writes = image()
  local s = sibtext.new(env, DATA1)
  assert(s:apply(1, "\xD5\xD6"))
  local n = writes()
  assert(s:apply(1, "\xD5\xD6") and writes() == n, "the same page again: no write")
  assert(s:apply(1, "\xD5") and env.mem.read32(AT1) == slot(1), "another page: the slot changes, the pointer stays")
  assert(env.mem.readRange(slot(1), 8) == "\xBB\xBC\xBD\xFE\xBE\xFB\xD5\xFF", "the shorter page ends the text")
end

function T.a_site_that_is_not_the_recorded_one_is_left_alone()
  local env, logs, writes = image({ moved = true, op = "\x67" })
  local s = sibtext.new(env, DATA1)
  assert(not s:apply(1, "\xD5") and not s:apply(2, "\xD5"), "another pointer, another opcode: refused")
  assert(writes() == 0, "nothing written")
  assert(not s:restore(1) and #logs == 2, "each is logged once")
  s:apply(1, "\xD5")
  assert(#logs == 2, "once")
end

function T.tick_flips_only_while_no_script_runs()
  local env = image()
  local s = sibtext.new(env, DATA1)
  local pages = { balls = "\xD5", dex = "\xD6" }
  assert(s:tick(pages, false) == nil and s:showing() == 0, "a script runs: nothing changes")
  assert(s:tick(pages, true) == 2 and s:showing() == 2)
  assert(s:tick(nil, false) == nil and s:showing() == 2, "a box already open keeps its text")
  assert(s:tick(nil, true) == 0 and s:showing() == 0, "alone: the game's own text")
  assert(s:tick({ dex = "\xD6" }, true) == 1 and s:state(1) == "orig" and s:state(2) == "ours", "per beat")
end

function T.the_league_beats_take_two_more_pages_for_the_hint()
  local town = require("lib.trade").text("TOWN")
  local hint = sibtext.league_hint(town)
  local breaks = select(2, hint:gsub("\251", ""))
  assert(breaks == 2 and hint:sub(1, 1) == "\251" and hint:find(town, 1, true), "two pages, the town in the second")
  assert(sibtext.LEAGUE.wallace and sibtext.LEAGUE.hof and not sibtext.LEAGUE.balls)
  local s = sibtext.new(image(), DATA1)
  assert(s:fits(1, hint) and not s:fits(1, string.rep("\xD5", 0x200)))
end

function T.a_page_that_does_not_fit_its_slot_is_refused()
  local env = image()
  local s = sibtext.new(env, DATA1)
  assert(not s:apply(1, string.rep("\xD5", 0x200)))
  assert(s:state(1) == "orig")
end

function T.the_text_after_the_recorded_length_must_end_there()
  local env = image()
  local d = { id = "t", game = "frlg", block = 0xE000, slot = 0x200, beats = { { id = "x", at = AT1, orig = ORIG1, pre = "0f00", len = 4 } } }
  local s = sibtext.new(env, d)
  assert(not s:apply(1, "\xD5"), "the original does not end at len: another text")
end

function T.load_refuses_another_games_file()
  local romselect = require("lib.romselect")
  local was = romselect.current
  romselect.current = { id = "bpre" }
  assert(sibtext.load() == nil, "data/sibs.lua is Emerald's")
  romselect.current = { id = "bpee" }
  assert(sibtext.load() and sibtext.load().id == "bpee")
  romselect.current = was
end

-- ---- the generated data of every record ----------------------------------------------------------------------------------------

local function records()
  local out = {}
  for _, r in ipairs(require("data.roms")) do out[#out + 1] = r end
  return out
end

local function sibs_of(r)
  local path = r.dir and (DATA .. r.dir .. "/sibs.lua") or (DATA .. "sibs.lua")
  local f = io.open(path, "r")
  if not f then return nil, path end
  f:close()
  return dofile(path)
end

local IDS = { emerald = { "truck", "birch", "wallace" }, frlg = { "balls", "dex", "hof" } }

function T.every_record_has_its_sibs_data()
  for _, r in ipairs(records()) do
    if r.playable ~= false and (r.dir or r.id == "bpee") then
      local d = sibs_of(r)
      assert(d, r.id .. ": its sibs.lua is missing (node tools/gen-sibs.mjs)")
      assert(d.id == r.id, r.id .. ": its file says " .. tostring(d.id))
      local game = r.gameCode:match("^BPE") and "emerald" or "frlg"
      assert(d.game == game, r.id .. ": game")
      assert(#d.beats == #IDS[game], r.id .. ": beats")
      for i, b in ipairs(d.beats) do
        assert(b.id == IDS[game][i], r.id .. ": the beats keep their order (their slot)")
        assert(b.at % 1 == 0 and b.at >= 0x08000000 and b.orig >= 0x08000000 and b.len > 0 and b.len + 24 <= d.slot - 96, r.id .. " " .. b.id)
        assert(b.pre == "0f00", r.id .. " " .. b.id .. ": a msgbox")
      end
    end
  end
end

function T.the_slots_are_the_same_in_every_record_and_inside_the_block()
  local block, slot
  for _, r in ipairs(records()) do
    local d = r.playable ~= false and (r.dir or r.id == "bpee") and sibs_of(r)
    if d then
      block, slot = block or d.block, slot or d.slot
      assert(d.block == block and d.slot == slot, r.id .. ": the same slots in every game")
      assert(block + #d.beats * slot <= 0x10000, r.id .. ": inside the 64 KiB block")
    end
  end
  assert(block and slot)
end

-- No other user of the top 64 KiB block (lib/tweaks.lua: the backups, MARK at +0x1F00; lib/art.lua stops before the block) reaches the
-- siblings' slots: the highest backup starts at 0xCC00 and holds up to 3488 bytes (the trainers' hand-written moves, Emerald's 436
-- Pokémon), the siblings' block starts at 0xE000
function T.the_siblings_block_does_not_overlap_the_tweaks_backups()
  local d = sibs_of({ id = "bpee" })
  local tweaks = require("lib.tweaks")
  local top, last = 0, nil
  for _, row in ipairs(tweaks.DATA) do if row[3] > top then top, last = row[3], row end end
  assert(last[1] == "rnd_trainer_moves" and top == 0xCC00, "the last backup: " .. last[1])
  assert(top + 2 * 4 * 436 <= d.block, "the trainers' moves end before the siblings' block")
  -- the block under it (the starter texts, or the shops on a game without them) ends before it
  for _, row in ipairs(tweaks.DATA) do
    if row[1] == "rnd_shops" then assert(row[3] + 2 * 233 <= 0xCA00, "the shops' backup") end
    if row[1] == "rnd_starter_texts" then
      local len = #row[5]({})
      assert(len > 0 and row[3] + len <= top, "the starter texts' backup")
    end
  end
  local TW = dofile(DATA .. "rr41/tweaks.lua")
  local rr = { TW.items and TW.items.backup, TW.catch and TW.catch.backup }
  for _, v in pairs(TW.rnd and TW.rnd.backup or {}) do rr[#rr + 1] = v end
  -- 0x2400: more than its largest entry (rnd_wild, 9066 bytes); each one's own size is in randomizer_tables_test
  for _, v in ipairs(rr) do assert(v + 0x2400 <= d.block, string.format("rr41 backup 0x%X", v)) end
  assert(0x1F00 + 0xFF < d.block, "MARK is below the block")
end

return T
