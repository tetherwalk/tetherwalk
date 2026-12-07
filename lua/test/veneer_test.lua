-- SPDX-License-Identifier: GPL-3.0-or-later

-- The veneer area's layout (lib/loader.lua veneer_layout, hook_plan). A hack with the wild pair has 18 bl hooks and
-- 64 bytes of link-mark helpers for 192 bytes, so its veneers are 6 bytes and read their target from the stub's header table;
-- every other ROM keeps the 8-byte veneers byte for byte.
local T = {}

local here = arg and arg[0] and arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "lua/test"
local function data(dir, name)
  local path = here .. "/../data/" .. (dir and (dir .. "/") or "") .. name .. ".lua"
  local f = io.open(path, "rb")
  if not f then return nil end
  f:close()
  return dofile(path)
end

-- lib.loader loaded over another record's expected.lua and stub.lua; the previous modules come back after fn
local function with_record(dir, fn)
  local keys = { "data.expected", "data.stub", "lib.loader" }
  local saved = {}
  for i, k in ipairs(keys) do saved[i] = package.loaded[k] end
  package.loaded["data.expected"], package.loaded["data.stub"], package.loaded["lib.loader"] = data(dir, "expected"), data(dir, "stub"), nil
  local ok, err = pcall(fn, require("lib.loader"), package.loaded["data.expected"], package.loaded["data.stub"])
  for i, k in ipairs(keys) do package.loaded[k] = saved[i] end
  assert(ok, err)
end

local function unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end

-- the hook entries of a stub image's header, as the loader reads them (16-byte head, then one word per hook)
local function header_hooks(loader, stub)
  local img, hooks = loader.stub_image(), {}
  for i, name in ipairs(stub.hooks or require("lib.mailbox").STUB_HOOKS) do hooks[name] = string.unpack("<I4", img, 16 + (i - 1) * 4 + 1) end
  return hooks, img
end

local function nbl_of(ex)
  local n = 0
  for _, h in ipairs(ex.hooks) do if h[2] == "bl" then n = n + 1 end end
  return n
end

local function bl_dest(bytes, site)
  local hi, lo = string.unpack("<I2I2", bytes)
  assert(hi & 0xF800 == 0xF000 and lo & 0xF800 == 0xF800, "a bl")
  local off = ((hi & 0x7FF) << 12) | ((lo & 0x7FF) << 1)
  if off & 0x400000 ~= 0 then off = off - 0x800000 end
  return site + 4 + off
end

function T.compact_veneer_encoding()
  local loader = require("lib.loader")
  -- at 0x08165B18: pc = 0x08165B1C, the word at 0x08165B84 is 26 words on; the hook's entry is the 5th of its run (#16)
  assert(loader.compact_veneer_bytes(0x08165B18, 0x08165B84, 16) == string.pack("<I2I2I2", 0x4B1A, 0x691B, 0x4718))
  -- a veneer at a 2-but-not-4-aligned address reads from the next aligned pc
  assert(loader.compact_veneer_bytes(0x08165B1E, 0x08165B84, 0) == string.pack("<I2I2I2", 0x4B19, 0x681B, 0x4718))
  assert(not pcall(loader.compact_veneer_bytes, 0x08165B18, 0x08165B82, 0), "the word must be 4-aligned")
  assert(not pcall(loader.compact_veneer_bytes, 0x08165B18, 0x08165B10, 0), "the word must lie ahead")
  assert(not pcall(loader.compact_veneer_bytes, 0x08165B18, 0x08165B84, 128), "an entry past the run of 32")
end

-- every other record: the 8-byte veneers, at base + 8i, each over the hook's own target, the helpers (none) after them
function T.others_keep_8_byte_veneers()
  local seen = 0
  local dirs = { false }
  for _, r in ipairs(require("data.roms")) do
    if r.dir and not dirs[r.dir] then dirs[r.dir] = true; dirs[#dirs + 1] = r.dir end
  end
  for _, dir in ipairs(dirs) do
    local ex, st = data(dir or nil, "expected"), data(dir or nil, "stub")
    -- a CFRU build (rr41) has bl sites in the hack's code, 4 MB or more from the main veneers: those get second-area veneers (lib/cfru.lua), not this layout
    local far = false
    if ex then for _, h in ipairs(ex.hooks) do if h[2] == "bl" and math.abs(h[3] - ex.veneer.base) >= 0x400000 then far = true end end end
    if ex and st and not far then
      with_record(dir or nil, function(loader, e, stub)
        local d = data(dir or nil, "linkmark")
        local lay = loader.veneer_layout(nbl_of(e), d and loader.helper_bytes(d) or 0)
        assert(not lay.compact, (dir or "bpee") .. " keeps the 8-byte veneers")
        local hooks = header_hooks(loader, stub)
        local plan = loader.hook_plan(hooks, d or false)
        local n = 0
        for _, h in ipairs(e.hooks) do
          if h[2] == "bl" then
            local v = e.veneer.base + n * 8
            n = n + 1
            local found = false
            for _, p in ipairs(plan) do
              if p.addr == v and not p.orig then
                assert(p.bytes == string.pack("<I2I2I4", 0x4B00, 0x4718, hooks[h[1]]), "ldr r3, [pc, #0]; bx r3; .word target")
                found = true
              end
              if p.addr == h[3] and p.orig then assert(bl_dest(p.bytes, p.addr) == v and p.orig == unhex(h[4])) end
            end
            assert(found, "a veneer per bl hook")
          end
        end
      end)
      seen = seen + 1
    end
  end
  assert(seen >= 17, "every record with a stub was checked (" .. seen .. ")")
end

return T
