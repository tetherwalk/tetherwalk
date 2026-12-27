-- SPDX-License-Identifier: GPL-3.0-or-later

-- patches/mailbox.h (what the Thumb code compiles) and lib/mailbox.lua (what Lua uses) must say the same thing.
local mailbox = require("lib.mailbox")
local T = {}

local function header()
  local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local f = assert(io.open(here .. "/../../patches/mailbox.h", "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local function defs()
  local d, h = {}, header()
  for name, val in h:gmatch("#define%s+([%w_]+)%s+(0x%x+)u?") do d[name] = tonumber(val) end
  for name, val in h:gmatch("#define%s+([%w_]+)%s+(%d+)u?%f[%s]") do d[name] = d[name] or tonumber(val) end
  return d
end

function T.offsets_match()
  local d, n = defs(), 0
  for name, off in pairs(mailbox.OFF) do
    assert(d["MB_OFF_" .. name] == off, "MB_OFF_" .. name .. " does not match")
    n = n + 1
  end
  for name in pairs(d) do
    local short = name:match("^MB_OFF_(.+)$")
    if short then assert(mailbox.OFF[short], name .. " is missing from mailbox.lua") end
  end
  assert(n == 139) -- RESERVE_FOR, RC_B, RC_KIND, RC_V, RC_RES, GQ1, GQ2, PB_NOSHOW
end

function T.constants_match()
  local d = defs()
  assert(d.MB_ADDR == mailbox.ADDR and d.MB_MAGIC == mailbox.MAGIC and d.MB_SIZE == mailbox.SIZE)
  assert(d.PARTNER_LOCAL_ID == mailbox.PARTNER_LOCAL_ID and d.GHOST2_LOCAL_ID == mailbox.GHOST2_LOCAL_ID)
  assert(d.STUB_MAGIC == mailbox.STUB_MAGIC and d.STUB_VERSION == mailbox.STUB_VERSION)
  for name, v in pairs(mailbox.CMD) do assert(d["CMD_" .. name] == v, "CMD_" .. name) end
  for name, v in pairs(mailbox.LM) do assert(d["LM_" .. name] == v, "LM_" .. name) end
  assert(d.MB_CLEAR_ON_REINSTALL == mailbox.CLEAR_ON_REINSTALL and d.VL_RING == mailbox.VL_RING)
  assert(d.VL_CMD_BYTES == mailbox.VL_CMD_BYTES and d.STUB_HOOK_COUNT == #mailbox.STUB_HOOKS)
  assert(d.GIFT_RING == mailbox.GIFT_RING and d.GIFT_BYTES == mailbox.GIFT_BYTES and d.GIFT_CUSTOM_SLOTS == mailbox.GIFT_CUSTOM_SLOTS)
  for name, v in pairs(mailbox.GIFT) do assert(d["GIFT_" .. name] == v, "GIFT_" .. name) end
  for name, v in pairs(mailbox.TR) do assert(d["TR_" .. name] == v, "TR_" .. name) end
  assert(d.TR_TEXT_BYTES == mailbox.TR_TEXT_BYTES)
  for name, v in pairs(mailbox.NPC) do assert(d["NPC_" .. name] == v, "NPC_" .. name) end
  assert(d.NPC_RING == mailbox.NPC_RING and d.NPC_BYTES == mailbox.NPC_BYTES)
  assert(d.NPC_BUSY_MAX == mailbox.NPC_BUSY_MAX and d.NPC_BUSY_BYTES == mailbox.NPC_BUSY_BYTES)
  assert(d.STORY_MAX == mailbox.STORY_MAX and d.FOLLOW_BYTES == mailbox.FOLLOW_BYTES)
end

function T.fields_do_not_overlap()
  local used = {}
  local widths = { MAGIC = 4, HEARTBEAT = 4, SAVED_CB1 = 4, TABLE_ADDR = 4, TABLE_COUNT = 4, CMD_X = 2, CMD_Y = 2,
                   BLOCKED_COUNT = 4, BLOCKED_ARG = 4, CMD_DONE = 4, PB_OPP_A = 2, PB_OPP_B = 2,
                   VL_SENT = 4, VL_RECV = 4, VL_OUT = mailbox.VL_RING * mailbox.VL_CMD_BYTES,
                   VL_IN = mailbox.VL_RING * mailbox.VL_CMD_BYTES, PB_SHOW_A = 2, PB_SHOW_B = 2, PB_TEXT_A = 4,
                   PB_TEXT_B = 4, LM_SCRIPT = 8, WG_INFO = 4, WILD_A = 100, WILD_B = 100,
                   STR1 = 10, STR2 = 11, STR3 = 10, BATTLE_END = 0, GIFT = mailbox.GIFT_RING * mailbox.GIFT_BYTES,
                   TR_ANS = 2, TR_ITEM = 2, TR_TEXT = mailbox.TR_TEXT_BYTES,
                   SCENE_PTR = 4, SCENE_SEQ = 4, SCENE_GO = 4, STORY_LIST = mailbox.STORY_MAX * 4, UI_SCRIPT = 8,
                   FOLLOW = mailbox.FOLLOW_BYTES, NPC_APPLIED = 2, NPC_DROPPED = 2, NPC_HELD = 2,
                   NPC_RING = mailbox.NPC_RING * mailbox.NPC_BYTES, NPC_BUSY = mailbox.NPC_BUSY_MAX * mailbox.NPC_BUSY_BYTES }
  for name, off in pairs(mailbox.OFF) do
    for i = 0, mailbox.COMPAT[name] and -1 or (widths[name] or 1) - 1 do
      assert(not used[off + i], name .. " overlaps another field")
      used[off + i] = name
      assert(off + i < mailbox.SIZE)
    end
  end
  -- the COMPAT fields (one byte each) sit in free bytes, or in the spare half of the last busy entry
  local spare = mailbox.OFF.NPC_BUSY + (mailbox.NPC_BUSY_MAX - 1) * mailbox.NPC_BUSY_BYTES + 2
  for name in pairs(mailbox.COMPAT) do
    local off = assert(mailbox.OFF[name], name)
    assert(off < mailbox.SIZE)
    local in_spare = off >= spare and off < spare + 2
    assert(in_spare or not used[off], name .. " sits on another field")
    assert(not (in_spare and used[off] and used[off] ~= "NPC_BUSY") or false)
  end
end

-- The order of the hook entries in the Emerald binary's header (GAME_HOOKS in patches/games/emerald.c) is that of STUB_HOOKS.
function T.stub_hook_order_matches()
  local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local f = assert(io.open(here .. "/../../patches/games/emerald.c", "rb"))
  local src = f:read("a")
  f:close()
  local list = assert(src:match("#define GAME_HOOKS%(X%)(.-)\n#define"), "GAME_HOOKS not found")
  local i = 0
  for name in list:gmatch("X%(([%w_]+)%)") do
    i = i + 1
    assert(mailbox.STUB_HOOKS[i] == name, "hook " .. i .. ": " .. name)
  end
  assert(i == #mailbox.STUB_HOOKS)
end

-- The commands on which the master waits for the slave (SYNC_LO/SYNC_HI in patches/coop_battle_sync.h) are exactly those the
-- player's controller answers (pret include/constants/battle_controllers.h, CONTROLLER_*).
function T.sync_commands()
  local here = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
  local src = ""
  for _, name in ipairs({ "coop.c", "coop_battle_sync.h" }) do
    local f = assert(io.open(here .. "/../../patches/" .. name, "rb"))
    src = src .. f:read("a")
    f:close()
  end
  local lo = tonumber(assert(src:match("#define SYNC_LO%s+(0x%x+)")))
  local nop = tonumber(assert(src:match("#define CTRL_NOP%s+(%d+)"))) -- SYNC_HI also holds CTRL_NOP (never sent)
  local hi = tonumber(assert(src:match("#define SYNC_HI%s+%((0x%x+)u | 1u << %(CTRL_NOP %- 32%)%)"))) | 1 << (nop - 32)
  local want = { [0] = "GETMONDATA", [1] = "GETRAWMONDATA", [18] = "CHOOSEACTION", [19] = "YESNOBOX", [20] = "CHOOSEMOVE",
    [21] = "OPENBAG", [22] = "CHOOSEPOKEMON", [25] = "EXPUPDATE", [33] = "TWORETURNVALUES", [34] = "CHOSENMONRETURNVALUE",
    [35] = "ONERETURNVALUE", [36] = "ONERETURNVALUE_DUPLICATE", [nop] = "TERMINATOR_NOP" }
  for c = 0, 63 do
    local bit = c < 32 and (lo >> c) & 1 or (hi >> (c - 32)) & 1
    assert((bit == 1) == (want[c] ~= nil), "command " .. c)
  end
end

function T.clear_keeps_phase3_on_reinstall()
  local F = require("test.fake")
  local box = mailbox.new(F.mem())
  box:set_u8("VL_ACTIVE", 1)
  box:set_u8("CMD", 3)
  box:clear(mailbox.CLEAR_ON_REINSTALL)
  assert(box:u8("CMD") == 0 and box:u8("VL_ACTIVE") == 1)
  box:clear()
  assert(box:u8("VL_ACTIVE") == 0)
end

-- A GIFT_CUSTOM delivery spans GIFT_CUSTOM_SLOTS entries and wraps around the ring; the ones before and after it stay single
function T.gift_ring_custom()
  local F = require("test.fake")
  local box = mailbox.new(F.mem())
  local function put(i, bytes)
    local a = mailbox.ADDR + mailbox.OFF.GIFT + (i % mailbox.GIFT_RING) * mailbox.GIFT_BYTES
    for k = 1, #bytes do box.mem.write8(a + k - 1, bytes:byte(k)) end
  end
  local pay = string.char(2, 1, 252, 0, 4, 0, 252, 0, 31, 30, 29, 28, 27, 26) .. string.pack("<I2I2I2I2", 573, 86, 246, 0)
  box:set_u8("GIFT_HEAD", 6); box:set_u8("GIFT_TAIL", 6)
  put(6, string.pack("<I2I2BBBB", 13, 0, 1, 2, 1, 0)) -- an item before it
  put(7, string.pack("<I2I2BBBB", 698, 110, mailbox.GIFT.CUSTOM, 14, 15, 5)) -- the custom one: entries 7, 0, 1, 2
  put(8, pay:sub(1, 8)); put(9, pay:sub(9, 16)); put(10, pay:sub(17, 24))
  put(11, string.pack("<I2I2BBBB", 374, 0, 3, 5, 0, 0)) -- a plain Pokemon after it
  box:set_u8("GIFT_HEAD", 12)
  local out = box:gift_take()
  assert(#out == 3 and box:u8("GIFT_TAIL") == 12)
  assert(out[1].kind == 1 and out[1].id == 13 and out[1].pay == nil)
  assert(out[2].kind == mailbox.GIFT.CUSTOM and out[2].id == 698 and out[2].item == 110 and out[2].n == 14 and out[2].ball == 15 and out[2].nature == 5)
  assert(out[2].pay == pay, "the 22 payload bytes")
  assert(out[3].kind == 3 and out[3].id == 374 and out[3].ball == nil)
end

function T.vlink_rings()
  local F = require("test.fake")
  local box = mailbox.new(F.mem())
  box:vl_reset()
  assert(box:vl_in_space() == mailbox.VL_RING and #box:vl_take_out() == 0)
  -- the game queues two outgoing commands (the Thumb code does this; here by hand), wrapping around the u8 index
  box:set_u8("VL_OUT_HEAD", 255); box:set_u8("VL_OUT_TAIL", 255)
  local c1, c2 = string.rep("\1\0", 8), "\x22\x22" .. string.rep("\0", 14)
  local function put_out(i, c)
    local a = mailbox.ADDR + mailbox.OFF.VL_OUT + (i % mailbox.VL_RING) * 16
    for k = 1, 16 do box.mem.write8(a + k - 1, c:byte(k)) end
  end
  put_out(255, c1); put_out(0, c2)
  box:set_u8("VL_OUT_HEAD", 0)
  local out = box:vl_take_out()
  assert(#out == 1 and out[1] == c1 and box:u8("VL_OUT_TAIL") == 0)
  box:set_u8("VL_OUT_HEAD", 1)
  out = box:vl_take_out()
  assert(#out == 1 and out[1] == c2 and box:u8("VL_OUT_TAIL") == 1)
  for _ = 1, mailbox.VL_RING do box:vl_put_in(c2) end
  assert(box:vl_in_space() == 0 and box:u8("VL_IN_HEAD") == mailbox.VL_RING)
  assert(box.mem.readRange(mailbox.ADDR + mailbox.OFF.VL_IN + 16, 16) == c2)
end

-- Every ROM's mailbox (its own base, the shared layout up to MB_SIZE) ends inside its home, and the NPC ring and busy list are inside
-- MB_SIZE. The home is EWRAM on every ROM but CFRU hacks with a full EWRAM: FireRed's base 0x0203F780 is the tight one:
-- 0x0203F780 + 0x788 = 0x0203FF08, 0xF8 bytes to spare. such a hack's EWRAM has no 0x788 free bytes, so its mailbox is in IWRAM
-- (0x03005560, the free part of vanilla gRfu): it must end before the last 4 KiB, where the stacks
-- grow down from 0x03007F00.
local function home_ok(base)
  if base >= 0x02000000 and base + mailbox.SIZE <= 0x02040000 then return "ewram" end
  if base >= 0x03000000 and base + mailbox.SIZE <= 0x03007000 then return "iwram" end
end

function T.mailbox_fits_its_home_on_every_rom()
  local n, iwram = 0, {}
  local dirs = { "bpgi.", "bpgd.", "bpgf.", "bpgs.", "", "bpes.", "bpre.", "bpge.", "bpre1.", "bprs.", "bprf.", "bprd.", "bpri.", "bpge1." }
  for _, dir in ipairs(dirs) do
    local p = assert(package.searchpath("data." .. dir .. "symbols", package.path))
    local base = dofile(p).const.MAILBOX
    local home = base and home_ok(base)
    assert(home, string.format("%s: mailbox 0x%08X + 0x%X ends past its home", p, base or 0, mailbox.SIZE))
    if home == "iwram" then iwram[#iwram + 1] = dir end
    n = n + 1
  end
  assert(n == #dirs)
  assert(#iwram == 0, "no offered game keeps its mailbox in IWRAM")
  local O = mailbox.OFF
  assert(O.NPC_RING + mailbox.NPC_RING * mailbox.NPC_BYTES <= O.NPC_BUSY)
  assert(O.NPC_BUSY + mailbox.NPC_BUSY_MAX * mailbox.NPC_BUSY_BYTES <= mailbox.SIZE)
end

return T
