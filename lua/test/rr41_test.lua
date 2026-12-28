-- SPDX-License-Identifier: GPL-3.0-or-later

-- Radical Red 4.1's stub, bounds and CFRU writes from lua/data/rr41/ (generated data, no ROM).
local T = {}
local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local dir = here .. "/../data/rr41/"
local function load(name) return dofile(dir .. name .. ".lua") end
local rom = require("lib.rom")
local cfru = require("lib.cfru")
local loader = require("lib.loader")

local function veneer(target) return string.pack("<I2I2I4", 0x4B00, 0x4718, target) end

function T.rr41_bounds_follow_its_layout()
  local e = load("expected")
  local b = rom.bounds(e)
  assert(b.END == 0x0A000000 and b.TOP == 0x09FF0000, "a 32 MiB image: the top block is its last 64 KiB")
  assert(b.ART_END == 0x08C4E000 and e.tableBase + e.tableMax <= b.ART_END, "the art stops where the layout says")
  assert(e.stubBase + e.stubMax <= e.tableBase)
  assert(load("stub").size <= e.stubMax, "the stub fits its space")
  assert(load("stub").base == e.stubBase)
end

function T.rr41_mailbox_is_firereds_ewram_home()
  local base = load("symbols").const.MAILBOX
  assert(base == 0x0203F780, "FireRed's EWRAM home, not listed in the symbol overrides")
end

function T.rr41_cfru_plan_is_the_veneer_then_the_site()
  local d = load("cfru")
  local plan = cfru.plan({ exp_getter_bank = 0x08C30101 }, loader.bl_bytes, veneer, d)
  assert(#plan == 2)
  assert(plan[1].addr == 0x09380000 and plan[1].orig == string.rep("\255", 8), "the second veneer area")
  assert(plan[2].addr == 0x09094C00 and #plan[2].orig == 6 and #plan[2].bytes == 6, "the exp-getter bank site")
end

function T.rr41_hooks_follow_the_cfru_fork()
  local e = load("expected")
  local by = {}
  for _, h in ipairs(e.hooks) do by[h[1]] = h end
  assert(by.pair_trainer_battle[2] == "word" and by.pair_trainer_battle[3] == 0x090B1308)
  assert(by.ball_anim[2] == "word" and by.ball_anim[3] == 0x0907DA40)
  -- the Opponent's Intro_WaitForShinyAnimAndHealthbox is Radical Red's own entry hook; the stub's opp_intro_wait forwards to it
  assert(by.opp_intro_wait[2] == "entry" and by.opp_intro_wait[3] == 0x08035C30 and by.opp_intro_wait[4]:sub(1, 8) == "00480047")
  local f = load("cfru").hooks
  assert(f.Intro_WaitForShinyAnimAndHealthbox == 0x09044513)
  local names = {}
  for _, n in ipairs(load("stub").hooks) do names[n] = true end
  assert(names.opp_intro_wait and names.exp_getter_bank and names.link_opp_exec_completed)
end

-- Playable in the mod and the portal (the whole bench green at 0 ms and 80/30)
function T.rr41_playable_in_the_mod_and_the_portal()
  local f = assert(io.open(here .. "/../data/roms.lua", "r"))
  local src = f:read("a")
  f:close()
  local row = assert(src:match('{ id = "rr41"[^\n]*'))
  assert(row:find("playable = true", 1, true), "roms.lua: rr41 playable")
  f = assert(io.open(here .. "/../../portal/project/rom_hacks.gd", "r"))
  local gd = f:read("a")
  f:close()
  local rec = gd:match('"id": "rr41".-}') -- the record spans lines: up to its closing brace
  assert(rec and rec:find('"playable": true', 1, true), "rom_hacks.gd: the portal offers rr41")
end

-- CFRU's mid-battle trainer slide ("Get ready to lose." before the last
-- Pokemon) reaches the slave's link opponent controller, whose FireRed handler only completes; the slide-back after it then
-- waits forever in FreeTrainerSpriteAfterSlide, B's screen freezes and the pair battle is cancelled as stuck. Every CFRU
-- record draws that slide (a CFRU trap): it needs CFRU_LINK_SLIDE and the stub's link_opp_slide hook.
function T.rr41_link_opponent_draws_cfrus_trainer_slide()
  local sy, e, st = load("symbols"), load("expected"), load("stub")
  assert(sy.const.CFRU_OPP_B, "a CFRU record")
  assert(sy.const.CFRU_LINK_SLIDE == 1, "symbols.lua: CFRU_LINK_SLIDE (tools/games/rr41.mjs extraConsts)")
  local row
  for _, h in ipairs(e.hooks) do if h[1] == "link_opp_slide" then row = h end end
  assert(row and row[2] == "entry", "expected.lua: link_opp_slide hooks LinkOpponentHandleTrainerSlide's entry")
  local hooked = false
  for _, name in ipairs(st.hooks) do if name == "link_opp_slide" then hooked = true end end
  assert(hooked, "stub.lua: the stub carries link_opp_slide")
end

-- Metronome can draw Revival Blessing (move 780), whose own battle script in Radical Red runs off its end into 0x0102023E and kills the
-- core. The install re-aims effect 168's `gCurrentMove == 780` branch at FireRed's
-- "attackstring, ppreduce, ... But it failed!" script. These check the data and the plan; the image itself is read back by a private generator.
function T.rr41_revival_blessing_script_is_repaired_at_install()
  local romfix = require("lib.romfix")
  local d = load("romfix")
  assert(#d == 1 and d[1].name == "revival_blessing_script")
  local plan = romfix.plan(d)
  assert(#plan == 1)
  local p = plan[1]
  assert(p.addr == 0x09006004, "the pointer of the move 780 branch in effect 168's chain")
  assert(p.orig == "\xAE\x60\x00\x09", "the hack's own target, 0x090060AE, is what the loader expects to find")
  assert(string.unpack("<I4", p.bytes) == 0x081D7DF0, "FireRed's BattleScript_ButItFailedAtkStringPpReduce")
  assert(#romfix.plan(false) == 0 and #romfix.plan({}) == 0, "no data, no writes")
  -- the loader puts it after the hooks, with the original bytes its hooks_ok check demands
  local hooks = {}
  for i, h in ipairs(require("data.expected").hooks) do hooks[h[1]] = 0x08ED3001 + 2 * i end
  local full, base = loader.hook_plan(hooks, nil, nil, d), loader.hook_plan(hooks, nil, nil, false)
  assert(#full == #base + 1 and full[#full].addr == 0x09006004 and full[#full].orig == p.orig, "one more write, last in the plan")
end

-- The bedroom's questions hide SAVE and the step on its stairs shows it again: both each player's own. Shared, the partner's step was
-- this player's too, theirs never ran and the START menu had no SAVE for the whole game
function T.rr41_the_start_menus_save_is_each_players_own()
  local k, f = load("symbols").const, load("flags")
  local STEP = 0x511B -- the var of the trigger tile on the bedroom stairs
  assert(k.RR_FLAG_NO_SAVE == 0x91D and k.RR_NO_SAVE_GROUP == 4 and k.RR_NO_SAVE_MAP == 1, "the flag and the bedroom")
  local bits = type(f.flags) == "table" and table.concat(f.flags) or f.flags
  assert(bits:sub(k.RR_FLAG_NO_SAVE + 1, k.RR_FLAG_NO_SAVE + 1) == "0", "the flag that hides SAVE never travels")
  local vars = type(f.vars) == "table" and table.concat(f.vars) or f.vars
  assert(vars:sub(STEP - 0x4000 + 1, STEP - 0x4000 + 1) == "0", "nor does the step's var")
  local own = false
  for _, id in ipairs(f.own_vars) do own = own or id == STEP end
  assert(own, "the step is a scene of each player's own")
end

-- Up to 0.1.0-alpha.4 that step was shared story: with one of those versions in the room the fingerprint and the copy still hold it,
-- or two equal stories would be told apart for ever (lib/reunite.lua). The number is what that version gives an empty story
function T.rr41_an_older_version_still_finds_two_equal_stories_equal()
  local names = { "data.flags", "data.symbols", "data.onetime", "lib.flagpolicy", "lib.reunite" }
  local kept = {}
  for _, n in ipairs(names) do kept[n] = package.loaded[n]; package.loaded[n] = nil end
  for _, n in ipairs({ "flags", "symbols", "onetime" }) do package.loaded["data." .. n] = load(n) end
  local ok, err = pcall(function()
    local R, P = require("lib.reunite"), require("lib.flagpolicy")
    local flags, vars = ("\0"):rep((P.FLAGS_COUNT + 7) // 8), ("\0"):rep(P.VARS_COUNT * 2)
    assert(R.digest(flags, vars, true) == 1080403045, "an empty story reads " .. R.digest(flags, vars, true) .. " for the older version")
    local at = 0x511B - P.VARS_START
    local stepped = vars:sub(1, at * 2) .. "\1\0" .. vars:sub(at * 2 + 3)
    assert(R.digest(flags, stepped, true) ~= 1080403045, "the older version sees the step")
    assert(R.digest(flags, stepped) == R.digest(flags, vars), "between two on this version it is no part of the story")
    local function count(old) local _, v = R.copy({ flags = flags, vars = vars }, { flags = flags, vars = stepped }, old); return #v end
    assert(count(true) == 1 and count(false) == 0, "it is copied only where it is compared")
  end)
  for _, n in ipairs(names) do package.loaded[n] = kept[n] end
  assert(ok, err)
end

return T
