// SPDX-License-Identifier: GPL-3.0-or-later

// COOP_SWEEP_FLAGWATCH=<flag id>: a per-frame recorder of one story flag in a game's Lua
// client. It logs every change of the flag's bit (the frame, the script pointer, gMain.callback2, the script context's status, the
// partner writes held for a scene) and every co-op "flags" message that carries the flag, sent or received, so a FLAG_DIFF shows which game
// wrote what and when. Bench only: nothing here runs in the product.
//   flagWatchLua(id, { ctx, status, cb2 }) -> Lua source to run once in each game; flagWatchDump -> Lua returning the log
export const flagWatchLua = (id, { ctx, status, cb2 }) => `
if not fw then
  fw = { id = ${id}, last = nil, n = 0, lines = {} }
  local c = coop.client
  local function add(s) fw.lines[#fw.lines + 1] = string.format("f%d %s", fw.n, s) end
  local function carries(list)
    for _, x in ipairs(type(list) == "table" and list or {}) do if type(x) == "table" and x[1] == fw.id then return x[2] end end
    return nil
  end
  local send0 = c.send
  c.send = function(self, msg)
    if type(msg) == "table" and msg.t == "flags" then local v = carries(msg.f); if v ~= nil then add("send flags " .. fw.id .. "=" .. v) end end
    if type(msg) == "table" and msg.t == "state" then add("send state") end
    return send0(self, msg)
  end
  local handle0 = c._handle
  c._handle = function(self, msg)
    if type(msg) == "table" and msg.t == "flags" then
      local v = carries(msg.f)
      if v ~= nil then add("recv flags " .. fw.id .. "=" .. v .. " scene " .. tostring(self.scene and self.scene.state)) end
    end
    if type(msg) == "table" and msg.t == "state" then add("recv state") end
    return handle0(self, msg)
  end
  -- flag 512: each release decision on a held write that carries the flag (lib/flagsync.lua fresh): the carried value, this
  -- game's value when it was held, its value now, kept or dropped
  local fs = package.loaded["lib.flagsync"]
  if fs and fs.fresh then
    local fresh0 = fs.fresh
    fs.fresh = function(fch, vch, m, io, ...)
      local v = carries(fch)
      local f, vv = fresh0(fch, vch, m, io, ...)
      if v ~= nil then
        local mk = type(m) == "table" and type(m.f) == "table" and m.f[fw.id]
        local wrote = type(m) == "table" and type(m.wf) == "table" and m.wf[fw.id] and " written" or ""
        add(string.format("release %d=%s mark %s now %s%s %s", fw.id, tostring(v), tostring(mk), tostring(c.save:flag(fw.id)), wrote,
          carries(f) ~= nil and "kept" or "dropped"))
      end
      return f, vv
    end
  end
  callbacks:add("frame", function()
    fw.n = fw.n + 1
    local v = c.save:flag(fw.id)
    if v ~= fw.last then
      local m = c.env.mem
      add(string.format("bit %s -> %s pc %08x cb2 %08x status %d held %d", tostring(fw.last), tostring(v), m.read32(${ctx} + 8),
        m.read32(${cb2}), m.read8(${status}), #(c.flags_held or {})))
      fw.last = v
    end
  end)
end
return "ok"`;
export const flagWatchDump = 'return fw and table.concat(fw.lines, "\\n") or "no watch"';
