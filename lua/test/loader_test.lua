-- SPDX-License-Identifier: GPL-3.0-or-later

local F = require("test.fake")
local loader = require("lib.loader")
local mailbox = require("lib.mailbox")
local expected = require("data.expected")
local stub = require("data.stub")
local syms = require("data.symbols")
local A = syms.addr
local T = {}

local function booted(opts)
  local env = F.rom_env(opts)
  F.game_boot(env, 0, 9, 10, 10)
  return env
end

local function untouched(env)
  -- nothing written to the stub region, the table or the mailbox, and the callback is still the original
  assert(env.mem.bytes[stub.base] == nil and env.mem.bytes[expected.tableBase] == nil, "something was written to the ROM")
  assert(env.mem.read32(mailbox.ADDR) == 0)
  assert(env.mem.read32(A.gMain) == (A.CB1_Overworld | 1))
end

-- The "entry3" hook (12 bytes, r3 kept on the stack for a function of 4 arguments) of the expansion's link buffers
function T.entry3_hook_keeps_r3()
  assert(loader.entry3_bytes(0x08ED3101) == string.pack("<I2I2I2I2I4", 0xB408, 0x4B01, 0x4718, 0x46C0, 0x08ED3101),
    "push {r3}; ldr r3, [pc, #4]; bx r3; nop; .word target")
  local hooks = {}
  for i, h in ipairs(expected.hooks) do hooks[h[1]] = 0x08ED3001 + 2 * i end
  hooks.x3_probe = 0x08ED3201
  local row = { "x3_probe", "entry3", 0x08001000, "f0b545464e46de4657461204" }
  table.insert(expected.hooks, row)
  local ok, plan = pcall(loader.hook_plan, hooks)
  table.remove(expected.hooks)
  assert(ok, plan)
  local last = plan[#plan]
  assert(last.addr == 0x08001000 and last.bytes == loader.entry3_bytes(0x08ED3201) and #last.orig == 12, "12 bytes over 12 original ones")
  row[3] = 0x08001002
  table.insert(expected.hooks, row)
  ok = pcall(loader.hook_plan, hooks)
  table.remove(expected.hooks)
  assert(not ok, "a site that is not 4-aligned is refused")
end

function T.install_ok_and_idempotent()
  local env = booted()
  assert(loader.install(env))
  assert(loader.installed(env))
  local img = loader.stub_image()
  assert(env.mem.readRange(stub.base, #img) == img)
  local tbl, n = loader.table_image()
  assert(env.mem.readRange(expected.tableBase, #tbl) == tbl and n > 700)
  local box = mailbox.new(env.mem)
  assert(box:u32("MAGIC") == mailbox.MAGIC and box:u32("TABLE_ADDR") == expected.tableBase and box:u32("TABLE_COUNT") == n)
  assert(box:u32("SAVED_CB1") == (A.CB1_Overworld | 1))
  assert(env.mem.read32(A.gMain) == loader.entry())
  assert(loader.install(env), "reinstalling over what is already installed must not fail")
  loader.uninstall(env)
  assert(env.mem.read32(A.gMain) == (A.CB1_Overworld | 1) and not loader.installed(env))
end

-- A game saved under an older build of the stub (the entry once moved 0x28 bytes, rr41
-- 0x08C2662D -> 0x08C26655) is told apart from this stub's entry and from the game's callback, and moved so install hooks this stub
function T.stale_entry_of_another_stub_migrates()
  local env = booted()
  assert(not loader.stale_entry(env) and not loader.migrate_state(env), "the game's own callback1 is not stale")
  assert(loader.install(env))
  assert(not loader.stale_entry(env) and not loader.migrate_state(env), "this stub's own entry is not stale")
  env.mem.write32(A.gMain, loader.entry() - 0x28)
  assert(not loader.installed(env) and loader.stale_entry(env), "an older entry inside the stub region is stale")
  local ok, err = loader.install(env)
  assert(not ok and tostring(err):find("overworld"), "install alone refuses that game: " .. tostring(err))
  assert(loader.migrate_state(env), "the stale game is moved")
  assert(env.mem.read32(A.gMain) == (A.CB1_Overworld | 1) and mailbox.new(env.mem):u32("MAGIC") == 0, "cb1 the game's, mailbox restarted")
  assert(loader.install(env) and loader.installed(env), "then install hooks this stub")
  for _, v in ipairs({ expected.stubBase - 1, expected.stubBase + expected.stubMax + 1 }) do
    env.mem.write32(A.gMain, v)
    assert(not loader.stale_entry(env) and not loader.migrate_state(env) and env.mem.read32(A.gMain) == v,
      string.format("a callback outside the stub region (0x%08X) is not the stub's and is left alone", v))
  end
end

function T.refuses_wrong_rom_identity()
  local env = booted({ crc = 0x12345678 })
  local ok, err = loader.install(env)
  assert(not ok and err:find("CRC32"))
  untouched(env)
  env = booted({ code = "AGB-BPEJ" })
  ok = loader.install(env)
  assert(not ok)
  untouched(env)
  env = booted()
  env.mem.write8(0x080000BC, 1)
  assert(not loader.install(env))
  untouched(env)
end

function T.refuses_when_original_bytes_differ()
  for _, s in ipairs(expected.sites) do
    local env = booted()
    env.mem.write8(s[2] + 1, env.mem.read8(s[2] + 1) ~ 0xFF)
    local ok, err = loader.install(env)
    assert(not ok and err:find(s[1], 1, true), "should have refused " .. s[1])
    untouched(env)
  end
end

function T.refuses_when_free_space_is_not_free()
  local env = booted()
  env.mem.write8(stub.base + 100, 0x12)
  assert(not loader.install(env))
  untouched(env)
  env = booted()
  env.mem.write8(expected.tableBase + 8, 0x12)
  assert(not loader.install(env))
  assert(env.mem.bytes[stub.base] == nil)
end

function T.refuses_outside_overworld()
  local env = booted()
  env.mem.write32(A.gMain + 4, 0x08000001) -- another callback2 (menu, battle...)
  local ok, err = loader.install(env)
  assert(not ok and err:find("overworld"))
  assert(env.mem.bytes[stub.base] == nil)
end

function T.table_image_layout()
  local tbl, n = loader.table_image()
  assert(#tbl == n * 8)
  local addr, flag, kind, pad = string.unpack("<I4I2BB", tbl)
  local first = require("data.onetime")[1]
  assert(addr == first[1] and flag == first[2] and kind == first[3] and pad == 0)
  assert(#tbl <= expected.tableMax)
end

-- BL encoding checked against real ROM calls (HandleLinkConnection -> LinkMain1 and -> LinkMain2).
function T.bl_encoding_matches_rom()
  assert(loader.bl_bytes(0x0800B41C, 0x0800B638) == "\x00\xf0\x0c\xf9")
  assert(loader.bl_bytes(0x0800B426, 0x080099E0) == "\xfe\xf7\xdb\xfa")
end

function T.install_writes_hooks()
  local env = booted()
  assert(loader.install(env))
  local hooks = {}
  local img = loader.stub_image()
  for i, name in ipairs(mailbox.STUB_HOOKS) do hooks[name] = string.unpack("<I4", img, 16 + (i - 1) * 4 + 1) end
  local nbl = 0
  for _, h in ipairs(expected.hooks) do
    local name, kind, site = h[1], h[2], h[3]
    if kind == "bl" then
      local v = expected.veneer.base + nbl * 8
      nbl = nbl + 1
      assert(env.mem.readRange(site, 4) == loader.bl_bytes(site, v), name .. ": BL does not point to the veneer")
      assert(env.mem.readRange(v, 8) == string.pack("<I2I2I4", 0x4B00, 0x4718, hooks[name]), name .. ": veneer")
    elseif kind == "word" then
      assert(env.mem.readRange(site, 4) == string.pack("<I4", hooks[name]), name .. ": word")
    else
      assert(env.mem.readRange(site, 8) == string.pack("<I2I2I4", 0x4B00, 0x4718, hooks[name]), name .. ": entry")
    end
  end
  assert(loader.install(env), "reinstalling over the hooks already written must not fail")
end

function T.refuses_when_hook_bytes_differ()
  for _, h in ipairs(expected.hooks) do
    local env = booted()
    env.mem.write8(h[3] + 1, env.mem.read8(h[3] + 1) ~ 0xFF)
    local ok, err = loader.install(env)
    assert(not ok and err:find("hook"), "should have refused " .. h[1])
    untouched(env)
  end
  local env = booted()
  env.mem.write8(expected.veneer.base, 0x12)
  assert(not loader.install(env))
  untouched(env)
end

-- Runs f(F, loader, expected) with every data and lib module loaded afresh for the ROM record `id`, as lua/coop_main.lua does
-- (romselect routes data.X to lua/data/<dir>/), then puts the BPEE modules back. stub: a module served as data.stub instead of
-- the ROM's own (a missing lua/data/<dir>/stub.lua falls back to the BPEE one the same way).
local function as_rom(id, stub_module, f)
  local mine = function(k) return k:match("^data%.") or k:match("^lib%.") or k == "test.fake" end
  local saved = {}
  for k, v in pairs(package.loaded) do if mine(k) then saved[k] = v end end
  for k in pairs(saved) do package.loaded[k] = nil end
  local rs = require("lib.romselect")
  local rec
  for _, r in ipairs(require("data.roms")) do if r.id == id then rec = r end end
  rs.route(assert(rec, "no record " .. id))
  if stub_module then package.loaded["data.stub"] = stub_module end
  local ok, err = pcall(f, require("test.fake"), require("lib.loader"), require("data.expected"))
  rs.unroute()
  for k in pairs(package.loaded) do if mine(k) then package.loaded[k] = nil end end
  for k, v in pairs(saved) do package.loaded[k] = v end
  assert(ok, err)
end

-- BPES is accepted and gets its own stub, every hook written; the BPEE stub is never installed on it.
function T.bpes_installs_its_own_stub_and_refuses_the_bpee_one()
  local bpee_stub = stub
  as_rom("bpes", nil, function(F, ld, exp)
    assert(exp.gameCode == "BPES")
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 10, 10)
    assert(ld.install(env))
    local img = ld.stub_image()
    assert(img:sub(13, 16) == "BPES", "the BPES stub records its game code")
    local nbl = 0
    for _, h in ipairs(exp.hooks) do
      local site = h[3]
      if h[2] == "bl" then
        nbl = nbl + 1
        assert(env.mem.readRange(site, 4) == ld.bl_bytes(site, exp.veneer.base + (nbl - 1) * 8), h[1])
      elseif h[2] == "word" then
        assert(#env.mem.readRange(site, 4) == 4 and string.unpack("<I4", env.mem.readRange(site, 4)) & 1 == 1, h[1])
      else
        assert(env.mem.readRange(site, 4) == " KG", h[1])
      end
    end
    assert(#exp.hooks == 58 and nbl == 17)
  end)
  as_rom("bpes", bpee_stub, function(F, ld, exp)
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 10, 10)
    local ok, err = ld.install(env)
    assert(not ok and err:find("built for BPEE, not for BPES", 1, true), err)
    assert(env.mem.bytes[exp.stubBase] == nil, "nothing written to the stub region")
    for _, h in ipairs(exp.hooks) do
      local cur = env.mem.readRange(h[3], #h[4] // 2):gsub(".", function(c) return string.format("%02x", c:byte()) end)
      assert(cur == h[4], "hook site untouched: " .. h[1])
    end
  end)
  -- and the other way round: BPEE refuses a stub built for BPES
  local bpes_stub = dofile((package.searchpath("data.bpes.stub", package.path)))
  as_rom("bpee", bpes_stub, function(F, ld)
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 10, 10)
    local ok, err = ld.install(env)
    assert(not ok and err:find("built for BPES, not for BPEE", 1, true), err)
  end)
end

function T.reinstall_keeps_vlink_state()
  local env = booted()
  assert(loader.install(env))
  local box = mailbox.new(env.mem)
  box:set_u8("VL_ACTIVE", 1)
  box:set_u8("CMD", 2)
  env.mem.write32(A.gMain, A.CB1_Overworld | 1) -- the game returned its callback (map change)
  assert(loader.install(env))
  assert(box:u8("VL_ACTIVE") == 1 and box:u8("CMD") == 0)
end

-- The ROM bounds come from the active game (lib/rom.lua). Every 16 MiB record keeps exactly the literals the modules used
-- before (end of ROM 0x09000000, top block 0x08FF0000, so art's LIMIT and tweaks' BACKUP are unchanged); a 32 MiB image
-- moves both to the end of its own image, and art's area (after the stub and the table) is not empty on any record.
function T.rom_bounds_per_game()
  local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
  local saved = { package.loaded["data.expected"], package.loaded["lib.rom"], package.loaded["lib.art"] }
  local seen = 0
  local dirs = { { dir = nil, size = 0x1000000 } }
  for _, r in ipairs(require("data.roms")) do
    if r.dir and not dirs[r.dir] then dirs[r.dir] = true; dirs[#dirs + 1] = { dir = r.dir, size = r.id == "rr41" and 0x2000000 or 0x1000000 } end
  end
  for _, d in ipairs(dirs) do
    local path = here .. "/../data/" .. (d.dir and (d.dir .. "/") or "") .. "expected.lua"
    local f = io.open(path, "rb")
    if f then
      f:close()
      local e = dofile(path)
      package.loaded["data.expected"], package.loaded["lib.rom"], package.loaded["lib.art"] = e, nil, nil
      local rom = require("lib.rom")
      local top, stop = string.format("0x%08X", rom.TOP), string.format("0x%08X", rom.END)
      if d.size == 0x1000000 then
        assert(e.romSize == nil, (d.dir or "bpee") .. ": a 16 MiB ROM writes no romSize")
        assert(top == "0x08FF0000" and stop == "0x09000000", (d.dir or "bpee") .. ": bounds changed: " .. top .. " " .. stop)
      else
        assert(e.romSize == d.size and top == "0x09FF0000" and stop == "0x0A000000", d.dir .. ": " .. top .. " " .. stop)
      end
      assert(rom.has(rom.START) and rom.has(rom.END - 1) and not rom.has(rom.END) and not rom.has(rom.START - 1))
      local art = require("lib.art")
      assert(art.LIMIT + art.SKIN_SIZE == rom.ART_END and rom.ART_END <= rom.TOP and art.BASE < art.LIMIT, (d.dir or "bpee") .. ": art area empty")
      seen = seen + 1
    end
  end
  package.loaded["data.expected"], package.loaded["lib.rom"], package.loaded["lib.art"] = saved[1], saved[2], saved[3]
  assert(seen >= 18, "every record with data was checked (" .. seen .. ")")
end

-- The link-mark fix (lib/linkmark.lua). A ROM without linkmark.lua (BPEE here) gets no write; a hack's 11 sites become the
-- function's "adds r0, #28; b" and 10 bl to 7 helpers in the veneer area, each over its original "movs; lsls" pair.
function T.linkmark_none_without_data()
  local lm = require("lib.linkmark")
  local plan, used = lm.plan(0x08000000, 0x40, loader.bl_bytes, false)
  assert(#plan == 0 and used == 0, "no data, no writes")
  local hooks = {}
  for i, h in ipairs(expected.hooks) do hooks[h[1]] = 0x08ED3001 + 2 * i end
  local n = 0
  for _, p in ipairs(loader.hook_plan(hooks)) do if p.bytes:byte(1) ~= 0x00 or p.orig then n = n + 1 end end
  assert(n > 0 and lm.data() == nil, "BPEE has no linkmark data")
end

return T
