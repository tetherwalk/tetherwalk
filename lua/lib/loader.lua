-- SPDX-License-Identifier: GPL-3.0-or-later

-- Loader: checks that the ROM is a supported one (data/roms.lua), writes the Thumb code and the one-time table into the in-memory copy of the
-- ROM (cart0; the .gba on disk is not touched), hooks gMain.callback1 and, since writes the virtual cable
-- hooks (lua/data/expected.lua: hooks).
-- It refuses to touch anything if the ROM or the original bytes at each site do not match (lua/data/expected.lua).
local romselect = require("lib.romselect")
local expected = require("data.expected")
local stub = require("data.stub")
local onetime = require("data.onetime")
local syms = require("data.symbols")
local mailbox = require("lib.mailbox")
local linkmark = require("lib.linkmark")
local cfru = require("lib.cfru")
local romfix = require("lib.romfix")
local A = syms.addr

local M = {}
M.ROM_BASE = 0x08000000

-- env: {
--   mem = { read8, read16, read32, readRange, write8, write16, write32 },  -- bus (absolute addresses)
--   rom_write8 = function(offset, value),                                  -- writes to cart0 (in-memory copy)
--   checksum = function() -> 4-byte string (ROM CRC32, big endian),
--   game_code = function() -> "AGB-BPEE" }
local function hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end

-- Decoded once (keyed on the hex text): installed() runs several times per frame and decoding the whole stub each time was
-- most of the client's frame cost.
local image_of, image_cache
--- The Thumb stub as a binary string, decoded from data/stub.lua.
---@return string
function M.stub_image()
  if image_of ~= stub.hex then
    local img = (stub.hex:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
    assert(#img == stub.size, "stub.lua: size mismatch")
    image_of, image_cache = stub.hex, img
  end
  return image_cache
end

--- A script each player plays on their own by the legendaries rule, never as a shared story scene (kind 3 of the one-time table,
--- written by tools/gen-tables.mjs for a script that closes on a unique legendary's flag; left out of STORY_LIST): a legendary's
--- encounter: a shared scene would drag the partner into the battle and make the
--- "thrower" rule moot. The generated table is the only source: the stub's table, Lua's STORY and the runtime list all read this kind.
---@param e table one-time table entry { address, flag, kind }
---@return boolean
function M.own_script(e)
  return e[3] == 3
end
local own = {}
for _, e in ipairs(onetime) do if M.own_script(e) then own[e[1]] = true end end
--- True when script address p is a per-player script (never held, never synced).
---@param p integer
---@return boolean
function M.is_own(p) return own[p] == true end

--- A boat's scene that turns into a sailing (kind 4 of the one-time table: FireRed's pier tiles): a story script like any other
--- until the var of its boat says it only sails (lib/flagpolicy.lua ferries `open`), then each player's own (lib/coop/lockstep.lua).
--- The stub knows no such kind: its table carries it as a story script.
M.boat_scenes = {}
for _, e in ipairs(onetime) do if e[3] == 4 then M.boat_scenes[e[1]] = true end end

--- A per-player service (kind 0 of the one-time table, written by tools/gen-tables.mjs for a script whose only shared writes are
--- flavour flags and that heals or sells: the nurses, a shop): each player has their own, so it is never held (the gate), never
--- in lock-step and never a shared scene. The stub's table does not carry it, and the runtime list leaves it out. A switch that is
--- pressed as often as one likes (Pokemon Mansion's statues) is kind 0 too: whoever stands there presses it, alone; its flag is
--- one for both games (lib/flagsync.lua). And a ride (the cable car's attendants): it takes whoever asks, and writes nothing but
--- that player's own travel state.
---@param e table
---@return boolean
function M.is_service_entry(e) return e[3] == 0 end
local service = {}
local service_flag = {}
for _, e in ipairs(onetime) do
  if M.is_service_entry(e) then
    service[e[1]] = true
    if e[2] ~= 0 then service_flag[e[2]] = true end -- a ride has no flag
  end
end
---@param p integer script address
---@return boolean
function M.is_service(p) return service[p] == true end

--- True when flag `id` is one a kind 0 script writes: of a map's walls, only a switch's has any to do with them (lib/coop/doors.lua).
---@param id integer
---@return boolean
function M.is_switch_flag(id) return service_flag[id] == true end

-- A one-time gift Pokemon or egg is each player's own (syms.gift_once, its done flag): its script is never a shared scene, so the
-- stub gets it as kind 3 (held by the gate, not by the story lock-step), or the one who joins later would wait for the partner.
local gift_done = {}
for _, g in ipairs(syms.gift_once or {}) do gift_done[g[3]] = true end

--- Scripts that only move their map's pieces (lib/coop/puzzle.lua fills it): left out, so the stub never holds them.
M.puzzles = {}

--- One-time script table: 8 bytes per entry { u32 address, u16 flag, u8 type, u8 0 }, sorted by address.
---@return string bytes
function M.table_image()
  local parts, last = {}, -1
  for i, e in ipairs(onetime) do
    assert(e[1] > last, "onetime.lua is not sorted by address at entry " .. i)
    last = e[1]
    if not M.is_service_entry(e) and not M.puzzles[e[1]] then -- a service is no one-time script at all: the stub never holds it
      local kind = e[3] == 2 and gift_done[e[2]] and 3 or e[3] == 4 and 2 or e[3] -- kind 3 (a legendary, a gift): held by the gate like a story script, but never a shared scene for the story lock-step
      parts[#parts + 1] = string.pack("<I4I2BB", e[1], e[2], kind, 0)
    end
  end
  return table.concat(parts), #parts
end

-- "You can't go that way": a story trigger stopped because the
-- partner is not together steps the player back off its tile with the game's own script commands, as the native scripts do:
-- lockall; applymovement OBJ_EVENT_ID_PLAYER, <one step>; waitmovement 0; releaseall; end. One script per direction (game dir
-- 1 south .. 4 east = the step back), 16 bytes each, in the last 64 bytes of the one-time table's region.
M.BACK_BASE = expected.tableBase + expected.tableMax - 64
local BACK_STEP = { syms.const.WALK_UP, syms.const.WALK_DOWN, syms.const.WALK_RIGHT, syms.const.WALK_LEFT }
M.BACK = {}
--- The step-back scripts (one per direction) written at M.BACK_BASE.
---@return string
function M.back_image()
  local parts = {}
  for d = 1, 4 do
    local at = M.BACK_BASE + (d - 1) * 16
    M.BACK[d] = at
    parts[d] = string.pack("<BBI2I4BI2BBBBB", 0x69, 0x4F, 0xFF, at + 13, 0x51, 0, 0x6B, 0x02, BACK_STEP[d], 0xFE, 0xFF)
  end
  return table.concat(parts)
end
M.back_image()
-- The rival's own walk round a player on Bulbasaur's tile (lib/rivalline.lua, 8 bytes): the 16 bytes just below the step-back
-- scripts, which the one-time table never reaches (prepare). Not the stub region's top: a stub that grows reaches it.
M.WALK_SLOT = M.BACK_BASE - 16

-- A few sites are texts, listed only to know they are still there (the stub shows them). A translation made in place rewrites
-- them and is otherwise the same game, so on a modified copy the app accepted such a site may differ while a string still starts
-- there. A text on an odd address is listed one byte early, on the terminator before it. Code sites never pass this way.
-- portal/project/mod_check.gd applies the same rule.
local TEXT_MAX = 256
function M.text_in_place(env, name, addr)
  if not name:find("^[gs]Text_") then return false end
  local s = env.mem.readRange(addr - 1, TEXT_MAX + 2)
  local first = s:byte(2) == 0xFF and 3 or 2
  if s:byte(first - 1) ~= 0xFF then return false end
  local stop = s:find("\xFF", first, true)
  return stop ~= nil and stop > first and stop - first < TEXT_MAX
end

--- Checks that the loaded ROM is a supported one.
---@param env table environment: { mem = memory accessors, ... }
---@return boolean ok
---@return table|string rec the ROM record, or the reason it is refused
function M.verify_rom(env)
  local rec, modified = romselect.find(env)
  if not rec then
    return false, "the ROM is not a supported one (the CRC32, game code or revision do not match). Supported: " .. romselect.supported()
  end
  if not romselect.playable(rec) then
    return false, rec.title .. " is recognised but not playable yet. Supported: " .. romselect.supported()
  end
  -- the data modules were loaded for another ROM: an entry point did not call romselect.select_and_route first
  if expected.crc32 ~= rec.crc32 then return false, "the loaded data is for another ROM than " .. rec.title end
  for _, s in ipairs(expected.sites) do
    local name, addr, want = s[1], s[2], s[3]
    if hex(env.mem.readRange(addr, 4)) ~= want and not (modified and M.text_in_place(env, name, addr)) then
      return false, string.format("original bytes differ at %s (0x%08X): not patching", name, addr)
    end
  end
  return true, rec
end

-- Each byte of the region must be 0xFF (free) or already equal what will be written (reinstall).
local function region_ok(env, base, payload)
  local cur = env.mem.readRange(base, #payload)
  if #cur ~= #payload then return false end
  for i = 1, #payload do
    local b = cur:byte(i)
    if b ~= 0xFF and b ~= payload:byte(i) then return false end
  end
  return true
end

local function write_rom(env, base, payload)
  for i = 1, #payload do env.rom_write8(base - M.ROM_BASE + i - 1, payload:byte(i)) end
  return env.mem.readRange(base, #payload) == payload
end

M.region_ok, M.write_rom = region_ok, write_rom

-- The header: magic, version, cb1 entry, the game code the stub was built for (4 bytes, patches/build.sh), the hook entries.
local function stub_header(img)
  local magic, version, entry, game = string.unpack("<I4I4I4c4", img)
  if magic ~= mailbox.STUB_MAGIC or version ~= mailbox.STUB_VERSION then return nil end
  local function code(a) return a >= stub.base and a < stub.base + #img and a & 1 == 1 end
  if not code(entry) then return nil end
  local hooks = {}
  for i, name in ipairs(stub.hooks or mailbox.STUB_HOOKS) do
    local a = string.unpack("<I4", img, 16 + (i - 1) * 4 + 1)
    if not code(a) then return nil end
    hooks[name] = a
  end
  return entry, hooks, game
end

local function stub_entry(img)
  return (stub_header(img))
end

-- ---- hooks ----
-- 8-byte veneer: ldr r3, [pc, #0]; bx r3; .word target. Uses r3: only valid for functions of up to 3 arguments.
local function veneer_bytes(target) return string.pack("<I2I2I4", 0x4B00, 0x4718, target) end
--- 12-byte entry that keeps r3 for a function of 4 arguments (kind "entry3": the expansion's link buffers):
--- push {r3}; ldr r3, [pc, #4]; bx r3; nop; .word target. The stub's handler pops r3 back first (patches/games/expansion.c).
---@param target integer
---@return string
function M.entry3_bytes(target) return string.pack("<I2I2I2I2I4", 0xB408, 0x4B01, 0x4718, 0x46C0, target) end

--- BL instruction (2 half-words) from `site` to `dest`, less than 4 MB away.
---@param site integer address of the BL
---@param dest integer
---@return string
function M.bl_bytes(site, dest)
  local off = dest - (site + 4)
  assert(off % 2 == 0 and off >= -0x400000 and off < 0x400000, "BL out of range")
  return string.pack("<I2I2", 0xF000 | ((off >> 12) & 0x7FF), 0xF800 | ((off >> 1) & 0x7FF))
end

local function unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end

--- 6-byte veneer: ldr r3, [pc, #k]; ldr r3, [r3, #off]; bx r3. The word at pc + k holds the address of a run of 32
--- entries of the stub's header table, and off picks the hook's entry in it: the veneer reads the hook's address where the stub
--- itself keeps it, so it needs no word of its own. Uses r3 only, as the 8-byte one.
---@param at integer address of the veneer
---@param word_at integer address of the word holding the table address
---@param off integer byte offset of the hook in the header table
---@return string
function M.compact_veneer_bytes(at, word_at, off)
  local pc = (at + 4) & ~3
  local k = (word_at - pc) // 4
  assert(word_at % 4 == 0 and word_at >= pc and k <= 255 and off % 4 == 0 and off >= 0 and off <= 124, "compact veneer out of reach")
  return string.pack("<I2I2I2", 0x4B00 | k, 0x6800 | ((off // 4) << 6) | (3 << 3) | 3, 0x4718)
end

--- The veneer area's layout for nbl bl hooks and `helpers` bytes of link-mark helpers. The 8-byte veneers come first and the
--- helpers after them, as every ROM has them when they fit. When both do not fit (a hack with the wild pair on: 18 veneers
--- and 64 bytes of helpers in LinkTestScreen's 192), the veneers shrink to 6 bytes: they come first, then the words they read
--- (one per run of 32 entries of the stub's hook table, 4-aligned), then the helpers. A ROM whose area holds the 8-byte veneers
--- and its helpers gets the same bytes as before (vanilla: no change).
--- area: { base, size }, the routed ROM's (expected.lua veneer) when nil.
--- Returns { compact, step, words (the first word's address or nil), nwords, helpers (their first byte), room (bytes left) }.
---@param nbl integer number of bl hooks
---@param helpers integer bytes of link-mark helpers
---@param area? table { base, size }
---@return table
function M.veneer_layout(nbl, helpers, area)
  area = area or expected.veneer
  local base, size = area.base, area.size
  if nbl * 8 + helpers <= size then
    return { compact = false, step = 8, helpers = base + nbl * 8, room = size - nbl * 8 }
  end
  local nwords = (#(stub.hooks or mailbox.STUB_HOOKS) + 31) // 32
  local words = (base + nbl * 6 + 3) & ~3
  local at = words + 4 * nwords
  return { compact = true, step = 6, words = words, nwords = nwords, helpers = at, room = base + size - at }
end

--- The bytes the routed ROM's link-mark helpers take (a dry run of lib/linkmark.lua's plan). data: as linkmark.plan's.
---@param data? table link-mark data
---@return integer
function M.helper_bytes(data)
  local _, used = linkmark.plan(0, math.huge, function() return "" end, data)
  return used
end

--- List of writes { addr, bytes, orig (nil = veneer area) } to hook the functions of mailbox.STUB_HOOKS, then the link-mark fix of
--- a ROM that needs one (lib/linkmark.lua: its helpers go in the veneer area after the veneers). lmdata: the link-mark data, as
--- linkmark.plan's (nil = the routed ROM's; the tests pass their own). Then a CFRU build's own sites (lib/cfru.lua; cfdata as its plan's),
--- then the repairs of the hack's own bytes (lib/romfix.lua; rfdata as its plan's).
---@param hooks table
---@param lmdata? table
---@param cfdata? table
---@param rfdata? table
---@return table[] writes
function M.hook_plan(hooks, lmdata, cfdata, rfdata)
  local plan, nbl, sites = {}, 0, {}
  -- a bl site in the hack's code is out of bl range of the main veneers: its veneer goes in the second veneer area (lib/cfru.lua),
  -- after the one the exp getter's bank site uses (cfru.lua's first 8 bytes)
  local cfd = cfdata
  if cfd == nil then cfd = cfru.data() end
  local function far(site) return cfd and cfd.veneer_area and math.abs(site - expected.veneer.base) >= 0x400000 end
  local nfar = 0
  for _, h in ipairs(expected.hooks) do if h[2] == "bl" and not far(h[3]) then nbl = nbl + 1 end end
  local lay = M.veneer_layout(nbl, M.helper_bytes(lmdata))
  local index = {}
  for i, name in ipairs(stub.hooks or mailbox.STUB_HOOKS) do index[name] = i end
  local n = 0
  for _, h in ipairs(expected.hooks) do
    local name, kind, site, orig = h[1], h[2], h[3], unhex(h[4])
    local target = assert(hooks[name], "the stub has no hook " .. name)
    if kind == "bl" and far(site) then
      nfar = nfar + 1
      local v = cfd.veneer_area.at + 8 * nfar
      assert(8 * (nfar + 1) <= cfd.veneer_area.bytes, "no more room for second-area veneers")
      plan[#plan + 1] = { addr = v, bytes = veneer_bytes(target), orig = string.rep("\255", 8) }
      sites[#sites + 1] = { addr = site, bytes = M.bl_bytes(site, v), orig = orig }
    elseif kind == "bl" then
      local v = expected.veneer.base + n * lay.step
      n = n + 1
      assert(n * lay.step <= expected.veneer.size, "no more room for veneers")
      if lay.compact then
        local i = assert(index[name], "the stub's header has no entry for " .. name) - 1
        plan[#plan + 1] = { addr = v, bytes = M.compact_veneer_bytes(v, lay.words + 4 * (i // 32), 4 * (i % 32)) }
      else
        plan[#plan + 1] = { addr = v, bytes = veneer_bytes(target) }
      end
      sites[#sites + 1] = { addr = site, bytes = M.bl_bytes(site, v), orig = orig }
    elseif kind == "word" then -- a literal-pool word that holds a function pointer: it now holds the stub's
      sites[#sites + 1] = { addr = site, bytes = string.pack("<I4", target), orig = orig }
    elseif kind == "entry3" then
      assert(site % 4 == 0, "an entry3 site must be 4-aligned (its word is read pc-relative)")
      sites[#sites + 1] = { addr = site, bytes = M.entry3_bytes(target), orig = orig }
    else
      sites[#sites + 1] = { addr = site, bytes = veneer_bytes(target), orig = orig }
    end
  end
  if lay.compact then
    for g = 0, lay.nwords - 1 do
      plan[#plan + 1] = { addr = lay.words + 4 * g, bytes = string.pack("<I4", stub.base + 16 + 128 * g) }
    end
  end
  for _, p in ipairs(sites) do plan[#plan + 1] = p end
  for _, p in ipairs((linkmark.plan(lay.helpers, lay.room, M.bl_bytes, lmdata))) do
    plan[#plan + 1] = p
  end
  for _, p in ipairs(cfru.plan(hooks, M.bl_bytes, veneer_bytes, cfdata)) do plan[#plan + 1] = p end
  for _, p in ipairs(romfix.plan(rfdata)) do plan[#plan + 1] = p end
  return plan
end

-- Each site must have its original bytes or already ours (reinstall); the veneer area, its original head
-- or already a veneer.
local function hooks_ok(env, plan)
  local vhead, first = env.mem.readRange(expected.veneer.base, 4), nil
  for _, p in ipairs(plan) do if not p.orig then first = p; break end end
  if first and vhead ~= unhex(expected.veneer.head) and vhead ~= first.bytes:sub(1, 4) then
    return false, "the veneer area does not have the original bytes"
  end
  for _, p in ipairs(plan) do
    if p.orig then
      local cur = env.mem.readRange(p.addr, #p.bytes)
      if cur ~= p.orig and cur ~= p.bytes then
        return false, string.format("original bytes differ at hook 0x%08X: not patching", p.addr)
      end
    end
  end
  return true
end

local entry_of, entry_cache
--- The address of the stub's entry point (what gMain.callback1 holds while it is installed).
---@return integer?
function M.entry()
  local img = M.stub_image()
  if entry_of ~= img then entry_of, entry_cache = img, stub_entry(img) end
  return entry_cache
end

--- True when the stub is installed (gMain.callback1 is its entry).
---@param env table environment: { mem = memory accessors, ... }
---@return boolean
function M.installed(env)
  local e = M.entry()
  return e ~= nil and env.mem.read32(A.gMain) == e
end

-- Checks the ROM and works out everything that lives in the ROM copy (stub, one-time table, BACK scripts, hooks): the plan, or
-- nil and the reason.
local function prepare(env)
  if M.blocked then return nil, "the self-test of this modified game failed" end
  local ok, rec = M.verify_rom(env)
  if not ok then return nil, rec end
  -- before anything builds the table: whoever patches first in a process (a state or a checkpoint being loaded, too) must write
  -- the same one as every later install, or the region no longer matches
  require("lib.coop.puzzle").apply(env.mem) -- required here: it requires this module
  local img = M.stub_image()
  local entry, hooks, game = stub_header(img)
  if not entry then return nil, "the stub binary is not valid (header)" end
  -- every ROM has its own stub (lua/data/<dir>/stub.lua): never install one built for another ROM (a missing file falls back
  -- to the BPEE one in lua/data/)
  if game ~= rec.gameCode then
    return nil, string.format("the stub was built for %s, not for %s (patches/build.sh)", game, rec.gameCode)
  end
  local plan = M.hook_plan(hooks)
  local hok, herr = hooks_ok(env, plan)
  if not hok then return nil, herr end
  if stub.base ~= expected.stubBase or #img > expected.stubMax then return nil, "the stub does not fit in the reserved region" end
  local tbl, count = M.table_image()
  local back = M.back_image()
  if #tbl > M.WALK_SLOT - expected.tableBase then return nil, "the one-time table does not fit in the reserved region" end
  if not region_ok(env, stub.base, img) or not region_ok(env, expected.tableBase, tbl) or not region_ok(env, M.BACK_BASE, back) then
    return nil, "the free ROM region is not free (another patch?)"
  end
  return { img = img, entry = entry, plan = plan, tbl = tbl, count = count, back = back }
end

M.originals = {}

local function apply(env, p)
  if not write_rom(env, stub.base, p.img) or not write_rom(env, expected.tableBase, p.tbl) or not write_rom(env, M.BACK_BASE, p.back) then
    return false, "could not write to the in-memory copy of the ROM"
  end
  for _, h in ipairs(p.plan) do
    local was = env.mem.readRange(h.addr, #h.bytes)
    if was ~= h.bytes then M.originals[h.addr] = was end
    if not write_rom(env, h.addr, h.bytes) then return false, "could not write a hook to the in-memory copy of the ROM" end
  end
  return true
end

--- Puts the game's own bytes back at every site this process patched (the stub and the tables stay in the free space, unused).
---@param env table environment: { mem = memory accessors, ... }
function M.unpatch(env)
  M.uninstall(env)
  for addr, bytes in pairs(M.originals) do write_rom(env, addr, bytes) end
  M.originals = {}
end

--- Writes the ROM part of the patch only (nothing in RAM, anywhere in the game): true, or false and the reason. A checkpoint load
--- does it before loading a state: a state taken with the patch on runs our stub and hooks from its
--- first frame, and a fresh process has an unpatched ROM copy.
---@param env table environment: { mem = memory accessors, ... }
---@return boolean ok
---@return string? err
function M.patch_rom(env)
  local p, err = prepare(env)
  if not p then return false, err end
  return apply(env, p)
end

--- Returns true, or false and the reason (in English, to show to the player).
---@param env table environment: { mem = memory accessors, ... }
---@return boolean ok
---@return string? err
function M.install(env)
  local p, err = prepare(env)
  if not p then return false, err end
  local entry = p.entry
  local cb1, cb2 = env.mem.read32(A.gMain), env.mem.read32(A.gMain + 4)
  if cb1 ~= entry and (cb1 ~= (A.CB1_Overworld | 1) or cb2 ~= (A.CB2_Overworld | 1)) then
    return false, "get into the overworld (walking around the map, no menus or battle) and try again"
  end
  local ok, werr = apply(env, p)
  if not ok then return false, werr end
  local box = mailbox.new(env.mem)
  -- The first time the whole mailbox is cleared; on reinstall (after each map or battle) the part is kept,
  -- which carries the virtual cable state.
  box:clear(box:u32("MAGIC") == mailbox.MAGIC and mailbox.CLEAR_ON_REINSTALL or nil)
  box:set_u32("SAVED_CB1", A.CB1_Overworld | 1)
  box:set_u32("TABLE_ADDR", expected.tableBase)
  box:set_u32("TABLE_COUNT", p.count)
  box:set_u32("MAGIC", mailbox.MAGIC)
  env.mem.write32(A.gMain, entry)
  return true
end

--- A state taken under another build of the stub (almost every rebuild of patches/ moves the entry): its gMain.callback1
--- still holds that build's entry, inside the stub region but not this stub's. install refuses such a game ("get into the overworld")
--- and, run as it is, the game jumps into the middle of this stub's code.
---@param env table environment: { mem = memory accessors, ... }
---@return boolean
function M.stale_entry(env)
  local c1 = env.mem.read32(A.gMain)
  local v = c1 & ~1
  return v >= expected.stubBase and v < expected.stubBase + expected.stubMax and c1 ~= M.entry()
end

--- the step a checkpoint load of another build takes (lib/coop.lua _cp_do_load): such a game's callback1 goes back to the
--- game's own and the mailbox starts again, so install then hooks this stub's entry. true when it moved the game, false when the
--- game was not stale (nothing written).
---@param env table environment: { mem = memory accessors, ... }
---@return boolean moved
function M.migrate_state(env)
  if not M.stale_entry(env) then return false end
  env.mem.write32(A.gMain, A.CB1_Overworld | 1)
  mailbox.new(env.mem):set_u32("MAGIC", 0)
  return true
end

--- Restores gMain.callback1 to the original (only if it is still ours).
---@param env table environment: { mem = memory accessors, ... }
function M.uninstall(env)
  if M.installed(env) then env.mem.write32(A.gMain, A.CB1_Overworld | 1) end
end

return M
