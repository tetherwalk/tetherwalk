-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local romselect = require("lib.romselect")
local loader = require("lib.loader")
local T = {}

local FAKE = { id = "zzzz", gameCode = "ZZZZ", revision = 3, crc32 = 0xdeadbeef, sha1 = "0", title = "Fake", dir = "zzzz" }

local function env_of(crc, code, rev)
  local env = F.rom_env({ crc = crc, code = code })
  env.mem.write8(0x080000BC, rev)
  return env
end

function T.bpee_is_selected_and_accepted()
  local rec = romselect.find(F.rom_env())
  assert(rec and rec.id == "bpee" and rec.dir == nil)
  assert(loader.verify_rom(F.rom_env()))
end

function T.wrong_crc_code_or_revision_is_refused()
  assert(romselect.find(env_of(0x12345678, "AGB-BPEE", 0)) == nil)
  assert(romselect.find(env_of(0x1f1c08fb, "AGB-BPEJ", 0)) == nil)
  assert(romselect.find(env_of(0x1f1c08fb, "AGB-BPEE", 1)) == nil)
  local ok, err = loader.verify_rom(F.rom_env({ crc = 0x12345678 }))
  assert(not ok and err:find("CRC32") and err:find("BPEE"), err)
end

function T.fake_record_is_selected_and_routes_with_fallback()
  local sep = package.config:sub(1, 1)
  local tmp = os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp"
  local dir = tmp:gsub("\\", "/") .. "/l0_romselect_" .. os.time()
  local q = function(p) return '"' .. p:gsub("/", sep) .. '"' end
  os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. q(dir .. "/data/zzzz") .. (sep == "\\" and " >nul 2>&1" or " >/dev/null 2>&1"))
  local function put(rel, text) local f = assert(io.open(dir .. "/" .. rel, "w")); f:write(text); f:close() end
  put("data/zzzz/l0probe.lua", "return 'own'")
  put("data/zzzz/stub.lua", "return {}")
  put("data/l0probe.lua", "return 'base'")
  put("data/l0only.lua", "return 'base'")
  local old = package.path
  package.path = dir .. "/?.lua;" .. package.path
  local list = { FAKE }
  local env = env_of(FAKE.crc32, "AGB-ZZZZ", 3)
  assert(romselect.select_and_route(env, list) == FAKE)
  local ok, a, b = pcall(function() return require("data.l0probe"), require("data.l0only") end)
  romselect.route(nil) -- unrouted, and the fake record is no longer the current one
  package.path = old
  package.loaded["data.l0probe"], package.loaded["data.l0only"] = nil, nil
  assert(ok, a)
  assert(a == "own", "routed to the record's folder")
  assert(b == "base", "falls back to lua/data/<name>.lua")
  for _, n in ipairs({ "data/zzzz/stub.lua", "data/zzzz/l0probe.lua", "data/l0probe.lua", "data/l0only.lua" }) do os.remove(dir .. "/" .. n) end
  os.execute((sep == "\\" and "rmdir /s /q " or "rm -rf ") .. q(dir))
end

-- a modified copy of a supported game, named by the app after its check: taken as that game, with every check of the loader still on
function T.a_modified_copy_the_app_accepted_runs_as_its_base()
  local function with(base, fn)
    local old = rawget(_G, "COOP_ROM_BASE")
    rawset(_G, "COOP_ROM_BASE", base)
    local ok, err = pcall(fn)
    rawset(_G, "COOP_ROM_BASE", old)
    assert(ok, err)
  end
  local function image() return F.rom_env({ crc = 0x12345678 }) end
  local expected = require("data.expected")
  for _, no in ipairs({ false, "", "zz", "bpre", 7 }) do
    with(no, function() assert(romselect.find(image()) == nil, "refused with the base " .. tostring(no)) end)
  end
  with("bpee", function()
    local rec, modified = romselect.find(image())
    assert(rec and rec.id == "bpee" and modified == true)
    assert(loader.verify_rom(image()))
    rec, modified = romselect.find(F.rom_env())
    assert(rec.id == "bpee" and not modified, "the dump itself is not a modified copy")
    local other = image()
    other.mem.write8(0x080000BC, 1)
    assert(romselect.find(other) == nil, "another revision")
    assert(romselect.find(F.rom_env({ crc = 0x12345678, code = "AGB-BPEJ" })) == nil, "another game code")
    local touched = image()
    local site = expected.sites[1]
    touched.mem.write8(site[2], touched.mem.read8(site[2]) ~ 0xFF)
    local ok, err = loader.verify_rom(touched)
    assert(not ok and err:find("original bytes differ", 1, true), "a changed site still stops the loader")
  end)
end

-- a translation made in place rewrites texts the loader compares: the app's accepted copy runs; code and moved texts do not
function T.a_modified_copy_may_rewrite_a_compared_text_but_never_code()
  local expected = require("data.expected")
  local site
  for _, s in ipairs(expected.sites) do if s[1] == "gText_BoxFull" then site = s end end
  local function check(crc, bytes)
    local env = F.rom_env({ crc = crc })
    for i = -1, 6 do env.mem.write8(site[2] + i, bytes[i + 2]) end
    local old = rawget(_G, "COOP_ROM_BASE")
    rawset(_G, "COOP_ROM_BASE", "bpee")
    local ok, err = loader.verify_rom(env)
    rawset(_G, "COOP_ROM_BASE", old)
    return ok, err
  end
  local E = 0xFF
  --              -1    0     1     2     3     4     5     6
  local early = { 0x10, E,    0xBB, 0xBC, 0xBD, 0xBE, 0xBF, E } -- listed on the terminator before it
  local here  = { E,    0xBB, 0xBC, 0xBD, 0xBE, 0xBF, E,    0 } -- listed on its own first letter
  assert(check(0x12345678, early), "a rewritten text on an odd address")
  assert(check(0x12345678, here), "a rewritten text on an even address")
  assert(not check(expected.crc32, early), "the dump's own checksum gets no leniency")
  assert(not check(0x12345678, { 0x10, 0xBB, 0xBC, 0xBD, 0xBE, 0xBF, E, 0 }), "the address is inside another string")
  assert(not check(0x12345678, { 0x10, E, E, 0xBC, 0xBD, 0xBE, 0xBF, E }), "no text there")
  local env = F.rom_env({ crc = 0x12345678 })
  assert(not loader.text_in_place(env, expected.sites[1][1], expected.sites[1][2]), "a code site is never a text")
end

-- the bench-only unlock: a playable = false record is playable only while the global names exactly its id
function T.bench_unlock_opens_only_the_named_record()
  local locked = { id = "zzzz", playable = false }
  local old = rawget(_G, "COOP_BENCH_UNLOCK")
  rawset(_G, "COOP_BENCH_UNLOCK", nil)
  local before = romselect.playable(locked)
  rawset(_G, "COOP_BENCH_UNLOCK", "other")
  local other = romselect.playable(locked)
  rawset(_G, "COOP_BENCH_UNLOCK", "zzzz")
  local named = romselect.playable(locked)
  rawset(_G, "COOP_BENCH_UNLOCK", old)
  assert(before == false and other == false and named == true, "only the named id is unlocked")
  assert(romselect.playable({ id = "bpee" }) and not romselect.playable(nil))
  for _, r in ipairs(require("data.roms")) do
    if r.playable == false then assert(not romselect.supported():find(r.title, 1, true), r.id .. " is not listed as supported") end
  end
end

function T.no_dir_routes_nothing()
  local n = #package.searchers
  romselect.route({ id = "bpee" })
  local after = #package.searchers
  romselect.route(nil)
  assert(after == n)
end

return T
