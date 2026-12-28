-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local romselect = require("lib.romselect")
local T = {}

-- The two FireRed-family ROMs share all code: the same tests run on each one's generated data (adds LeafGreen)
local GAMES = { bpre = { code = "BPRE", crc = 0xdd88761c }, bpge = { code = "BPGE", crc = 0xd69c96cc },
  bpre1 = { code = "BPRE", crc = 0x84ee4776, rev = 1 },
  bprs = { code = "BPRS", crc = 0x9f08064e, rev = 0 },
  bprf = { code = "BPRF", crc = 0x5dc668f6, rev = 0 },
  bprd = { code = "BPRD", crc = 0x1a81eedf, rev = 0 },
  bpri = { code = "BPRI", crc = 0x73a72167, rev = 0 },
  bpge1 = { code = "BPGE", crc = 0xdaffecec, rev = 1 },
  bpgs = { code = "BPGS", crc = 0x2ca11d59, rev = 0 },
  bpgf = { code = "BPGF", crc = 0xba3285e3, rev = 0 },
  bpgd = { code = "BPGD", crc = 0xd12f1fdd, rev = 0 },
  bpgi = { code = "BPGI", crc = 0x16974506, rev = 0 } }
local function data(name, id) return dofile((assert(package.searchpath("data." .. (id or "bpre") .. "." .. name, package.path)))) end

-- A fake FireRed: the original bytes at every site and hook FireRed's expected.lua lists, the player in the overworld
local function fr_env(id)
  id = id or "bpre"
  local e, sy = data("expected", id), data("symbols", id)
  local mem = F.mem()
  local function put(addr, h) for i = 1, #h // 2 do mem.write8(addr + i - 1, tonumber(h:sub(i * 2 - 1, i * 2), 16)) end end
  for _, s in ipairs(e.sites) do put(s[2], s[3]) end
  for _, h in ipairs(e.hooks) do put(h[3], h[4]) end
  put(e.veneer.base, e.veneer.head)
  mem.write8(0x080000BC, GAMES[id].rev or 0)
  mem.write32(sy.addr.gMain, sy.addr.CB1_Overworld | 1)
  mem.write32(sy.addr.gMain + 4, sy.addr.CB2_Overworld | 1)
  return {
    mem = mem,
    rom_write8 = function(off, v) mem.write8(0x08000000 + off, v) end,
    checksum = function() return string.pack(">I4", GAMES[id].crc) end,
    game_code = function() return "AGB-" .. GAMES[id].code end,
    again = "again", notices = {}, logs = {},
  }
end

local function recognised_routed_and_supported(id)
  local rec = romselect.find(fr_env(id))
  assert(rec and rec.id == id and rec.gameCode == GAMES[id].code and rec.dir == id and rec.playable == nil)
  local cur, n = romselect.current, #package.searchers
  romselect.route(rec)
  local routed = #package.searchers == n + 1
  romselect.route(cur)
  assert(routed, "FireRed routes to lua/data/bpre/")
  assert(romselect.supported():find(GAMES[id].code, 1, true), "the client lists it")
end

function T.fr_rev0_is_recognised_routed_and_supported() recognised_routed_and_supported("bpre") end
function T.lg_rev0_is_recognised_routed_and_supported() recognised_routed_and_supported("bpge") end
function T.fr_rev1_is_recognised_routed_and_supported() recognised_routed_and_supported("bpre1") end
function T.bpri_is_recognised_routed_and_supported() recognised_routed_and_supported("bpri") end
function T.bpgi_is_recognised_routed_and_supported() recognised_routed_and_supported("bpgi") end
function T.bpgd_is_recognised_routed_and_supported() recognised_routed_and_supported("bpgd") end
function T.bpgf_is_recognised_routed_and_supported() recognised_routed_and_supported("bpgf") end
function T.bpgs_is_recognised_routed_and_supported() recognised_routed_and_supported("bpgs") end
function T.bpge1_is_recognised_routed_and_supported() recognised_routed_and_supported("bpge1") end
function T.bprd_is_recognised_routed_and_supported() recognised_routed_and_supported("bprd") end
function T.bprf_is_recognised_routed_and_supported() recognised_routed_and_supported("bprf") end
function T.bprs_is_recognised_routed_and_supported() recognised_routed_and_supported("bprs") end

-- The real path: the entry script loads on FireRed's data, every lib/ module reads it, and the loader installs the FireRed stub:
-- a word hook's pool word holds the stub's hook, a bl hook's site branches to a veneer, the mailbox is at FireRed's address.
local function entry_script_loads_and_installs(id)
  local env = fr_env(id)
  local saved_loaded, saved_globals = {}, { console = console, emu = emu, callbacks = callbacks, socket = socket, coop = coop }
  for k, v in pairs(package.loaded) do
    if k:find("^lib%.") or k:find("^data%.") then saved_loaded[k] = v; package.loaded[k] = nil end
  end
  console = {
    createBuffer = function() return { print = function() end } end,
    log = function() end, error = function() end,
  }
  emu = {
    read8 = function(_, a) return env.mem.read8(a) end, read16 = function(_, a) return env.mem.read16(a) end,
    read32 = function(_, a) return env.mem.read32(a) end, readRange = function(_, a, n) return env.mem.readRange(a, n) end,
    write8 = function(_, a, v) env.mem.write8(a, v) end, write16 = function(_, a, v) env.mem.write16(a, v) end,
    write32 = function(_, a, v) env.mem.write32(a, v) end,
    checksum = function() return env.checksum() end, getGameCode = function() return env.game_code() end,
    memory = { cart0 = { write8 = function(_, off, v) env.rom_write8(off, v) end } },
  }
  callbacks = { add = function() end }
  socket = { ERRORS = { AGAIN = "again" }, tcp = function() error("not used without a server") end }
  local ok, err = pcall(function()
    dofile((arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or ".") .. "/../coop_main.lua")
    assert(require("data.expected").gameCode == GAMES[id].code, "the ROM is routed")
    for _, m in ipairs({ "lib.coop", "lib.pair", "lib.gifts", "lib.screen", "lib.tweaks", "lib.art", "lib.follow", "lib.invite" }) do
      require(m)
    end
    local loader, mailbox, stub = require("lib.loader"), require("lib.mailbox"), require("data.stub")
    assert(mailbox.ADDR == 0x0203F780 and require("lib.flagsync").FLAG_BYTES == 288)
    assert(require("lib.screen").INTRO == true, "FireRed's intro is synced from its intro.lua (F5b)")
    local done, why = loader.install(env)
    assert(done, why)
    assert(loader.installed(env))
    local img, hooks = loader.stub_image(), {}
    for i, name in ipairs(stub.hooks) do hooks[name] = string.unpack("<I4", img, 16 + (i - 1) * 4 + 1) end
    local words = 0
    for _, h in ipairs(require("data.expected").hooks) do
      if h[2] == "word" then
        words = words + 1
        assert(env.mem.read32(h[3]) == hooks[h[1]], "word hook " .. h[1] .. " holds the stub's entry")
      elseif h[2] == "bl" then
        local orig = h[4]:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)
        assert(env.mem.readRange(h[3], 4) ~= orig and env.mem.read16(h[3]) & 0xF800 == 0xF000, "bl hook " .. h[1])
      end
    end
    assert(words == 10)
    assert(env.mem.read32(mailbox.ADDR) == mailbox.MAGIC)
    -- The rival's walk list (16 bytes) is free ROM no other part of the patch writes: not the stub image (LeafGreen's stub
    -- reached the top of its region), not the one-time table, not the step-back scripts
    local e, slot = require("data.expected"), require("lib.coop").rival_line(env).slot
    local function apart(lo, n) return slot + 16 <= lo or slot >= lo + n end
    assert(apart(e.stubBase, #img), string.format("the walk slot 0x%X is inside the stub image (0x%X + %d)", slot, e.stubBase, #img))
    assert(apart(e.tableBase, #loader.table_image()) and apart(loader.BACK_BASE, 64), "the walk slot is clear of the table and BACK")
    assert(slot >= e.stubBase and slot + 16 <= e.tableBase + e.tableMax, "the walk slot is in the reserved free region")
  end)
  local fr_romselect = package.loaded["lib.romselect"]
  if fr_romselect then fr_romselect.unroute() end
  for k in pairs(package.loaded) do if k:find("^lib%.") or k:find("^data%.") then package.loaded[k] = nil end end
  for k, v in pairs(saved_loaded) do package.loaded[k] = v end
  console, emu, callbacks, socket, coop = saved_globals.console, saved_globals.emu, saved_globals.callbacks, saved_globals.socket,
    saved_globals.coop
  assert(ok, err)
end

-- A symbol asked for in tools/games/bpre.mjs reaches every Kanto game: the stub compiles an optional part only where its symbols
-- are, so a game left out of a regeneration loses a fix with nothing said (the eight translations missed close_again's).
function T.every_kanto_game_has_the_same_addresses()
  local ref = data("symbols", "bpre").addr
  for id in pairs(GAMES) do
    local own = data("symbols", id).addr
    for name in pairs(ref) do assert(own[name], id .. " lacks " .. name) end
    for name in pairs(own) do assert(ref[name], id .. " has an address of its own: " .. name) end
  end
end

-- What the cable needs to carry a whole block in a frame (patches/coop_pair_battle.h cable_more): a folder without it keeps the
-- engine's one command a frame, with no other sign than a slow start
function T.every_kanto_cable_carries_whole_blocks()
  local names = { "LinkMain2", "LinkCB_BlockSendBegin", "LinkCB_BlockSend", "gLinkCallback", "gLinkStatus", "sLinkOpen", "gBlockReceivedStatus" }
  for _, id in ipairs({ "bpre", "bpre1", "bpge", "bpge1", "bprs", "bprf", "bprd", "bpri", "bpgs", "bpgf", "bpgd", "bpgi", "rr41" }) do
    local addr = dofile("lua/data/" .. id .. "/symbols.lua").addr
    for _, n in ipairs(names) do assert(addr[n], id .. ": " .. n) end
  end
end

function T.fr_entry_script_loads_and_installs() entry_script_loads_and_installs("bpre") end
function T.lg_entry_script_loads_and_installs() entry_script_loads_and_installs("bpge") end
function T.fr_rev1_entry_script_loads_and_installs() entry_script_loads_and_installs("bpre1") end
function T.bpri_entry_script_loads_and_installs() entry_script_loads_and_installs("bpri") end
function T.bpgi_entry_script_loads_and_installs() entry_script_loads_and_installs("bpgi") end
function T.bpgd_entry_script_loads_and_installs() entry_script_loads_and_installs("bpgd") end
function T.bpgf_entry_script_loads_and_installs() entry_script_loads_and_installs("bpgf") end
function T.bpgs_entry_script_loads_and_installs() entry_script_loads_and_installs("bpgs") end
function T.bpge1_entry_script_loads_and_installs() entry_script_loads_and_installs("bpge1") end
function T.bprd_entry_script_loads_and_installs() entry_script_loads_and_installs("bprd") end
function T.bprf_entry_script_loads_and_installs() entry_script_loads_and_installs("bprf") end
function T.bprs_entry_script_loads_and_installs() entry_script_loads_and_installs("bprs") end

-- names.lua: false = not on this game yet (returned), nil = missing from the data (an error)
function T.fr_names_false_is_returned_nil_is_an_error()
  local names = data("names")
  assert(names.CB2_ChooseStarter == false and names.CB2_Overworld)
  local saved = package.loaded["data.names"]
  package.loaded["data.names"], package.loaded["lib.names"] = names, nil
  local ok, N = pcall(require, "lib.names")
  package.loaded["data.names"], package.loaded["lib.names"] = saved, nil
  assert(ok)
  assert(N("CB2_ChooseStarter") == false and N("CB2_Overworld") == names.CB2_Overworld)
  assert(not pcall(N, "NoSuchName"))
  require("lib.names")
end

local noted_no_pinned = false
local function data_is_well_formed(id)
  local data = function(name) return data(name, id) end
  local e = data("expected")
  assert(e.gameCode == GAMES[id].code and e.revision == (GAMES[id].rev or 0) and e.crc32 == GAMES[id].crc)
  assert(#e.sites > 0 and e.stubBase >= 0x08EB0B20 and e.stubBase + e.stubMax <= e.tableBase)
  -- the stub carries its hook list (header order); expected.lua has a row per written place (a 'word' hook may have several)
  local s = data("stub")
  assert(s.base == e.stubBase and s.size <= e.stubMax and #s.hooks == 63)
  local rows = {}
  for _, h in ipairs(e.hooks) do rows[h[1]] = (rows[h[1]] or 0) + 1 end
  for _, name in ipairs(s.hooks) do assert(rows[name], "no expected.lua row for hook " .. name) end
  assert(#e.hooks == 68 and rows.ctrl_link_opp == 5 and rows.end_link == 2 and rows.intro_mons == 1)
  local f = data("flags")
  assert(#f.flags == f.flags_count and #f.vars == f.vars_count)
  local last = -1
  for _, o in ipairs(data("onetime")) do assert(o[1] > last, "onetime sorted by address"); last = o[1] end
  -- pinned.lua is read by the bench tools only: the public tree does not carry it, and this part of the test is skipped there
  if package.searchpath("data." .. id .. ".pinned", package.path) then
    local p = data("pinned")
    local n = 0
    for k, v in pairs(p) do
      assert(math.type(k) == "integer" and math.type(v) == "integer" and v >= 0x02000000 and v < 0x0A000000)
      n = n + 1
    end
    assert(n > 300, "the pinned table relocates the bench's addresses")
  elseif not noted_no_pinned then
    noted_no_pinned = true
    io.stderr:write("data_games: lua/data/<id>/pinned.lua is not in this tree (bench-only data), skipping the pinned-table check\n")
  end
  local sy = data("symbols")
  assert(sy.addr.gMain and sy.const.MAILBOX == 0x0203F780 and data("pairs"))
end

function T.bpre_data_is_well_formed() data_is_well_formed("bpre") end
function T.bpge_data_is_well_formed() data_is_well_formed("bpge") end
function T.bpre1_data_is_well_formed() data_is_well_formed("bpre1") end
function T.bpri_data_is_well_formed() data_is_well_formed("bpri") end
function T.bpgi_data_is_well_formed() data_is_well_formed("bpgi") end
function T.bpgd_data_is_well_formed() data_is_well_formed("bpgd") end
function T.bpgf_data_is_well_formed() data_is_well_formed("bpgf") end
function T.bpgs_data_is_well_formed() data_is_well_formed("bpgs") end
function T.bpge1_data_is_well_formed() data_is_well_formed("bpge1") end
function T.bprd_data_is_well_formed() data_is_well_formed("bprd") end
function T.bprf_data_is_well_formed() data_is_well_formed("bprf") end
function T.bprs_data_is_well_formed() data_is_well_formed("bprs") end

-- Every shipped ROM's stub keeps STUB_MARGIN bytes free in its region. The loader refuses a stub that does not fit, which turns the
-- whole mod off on that ROM; this test goes red first, while there is still room to move the region (tools/games/<id>.mjs layout or
-- port-syms). 512 bytes: the damage oracle's growth and headroom for one more large feature; LeafGreen
-- English was at 4 bytes when it was found. A red here: give that ROM's stub more room before shrinking anything.
local STUB_MARGIN = 512
function T.every_stub_keeps_a_margin_in_its_region()
  local ids, short = { "", "bpes", "bpef", "bped", "bpei", "rr41" }, {}
  for id in pairs(GAMES) do ids[#ids + 1] = id end
  for _, id in ipairs(ids) do
    local function load(name)
      return dofile((assert(package.searchpath("data." .. (id == "" and "" or id .. ".") .. name, package.path))))
    end
    local e, s = load("expected"), load("stub")
    if e.stubMax - s.size < STUB_MARGIN then
      short[#short + 1] = string.format("%s: %d of %d bytes, %d left", id == "" and "bpee" or id, s.size, e.stubMax, e.stubMax - s.size)
    end
  end
  assert(#short == 0, "stub region margin under " .. STUB_MARGIN .. " bytes: " .. table.concat(short, "; "))
end

return T
