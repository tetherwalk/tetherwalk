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
  romselect.unroute()
  package.path = old
  package.loaded["data.l0probe"], package.loaded["data.l0only"] = nil, nil
  assert(ok, a)
  assert(a == "own", "routed to the record's folder")
  assert(b == "base", "falls back to lua/data/<name>.lua")
  for _, n in ipairs({ "data/zzzz/stub.lua", "data/zzzz/l0probe.lua", "data/l0probe.lua", "data/l0only.lua" }) do os.remove(dir .. "/" .. n) end
  os.execute((sep == "\\" and "rmdir /s /q " or "rm -rf ") .. q(dir))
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
  assert(#package.searchers == n)
end

return T
