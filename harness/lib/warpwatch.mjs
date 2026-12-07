// SPDX-License-Identifier: GPL-3.0-or-later

// COOP_SWEEP_WARPWATCH=1: a per-frame recorder of what moves a player between maps in
// a game's Lua client. It logs every change of the player's location (SaveBlock1), of the engine's pending warp (sWarpDestination),
// of gMain.callback2, of the script context's status and of FireRed's Quest Log state (gQuestLogState, when the game has one), every mailbox command the mod sends (with the Lua call stack that sent it)
// and every co-op message type sent or received, so a player who leaves a map unasked shows who moved him. Bench only: nothing here
// runs in the product.
//   warpWatchLua({ sb1, dest, ctx, status, cb2, ql, vars }) (vars: [[id, offset in SaveBlock1]], save vars whose changes are logged too) -> Lua source to run once in each game; warpWatchDump -> Lua returning the log
export const warpWatchLua = ({ sb1, dest, ctx, status, cb2, ql, vars = [] }) => `
if not ww then
  ww = { n = 0, lines = {}, last = {} }
  local c = coop.client
  local function add(s) if #ww.lines < 20000 then ww.lines[#ww.lines + 1] = string.format("w%d %s", ww.n, s) end end
  local function stack()
    local t, i = {}, 3
    while i < 9 do
      local inf = debug.getinfo(i, "Sln"); if not inf then break end
      t[#t + 1] = string.format("%s:%d", tostring(inf.name or "?"), inf.currentline or 0); i = i + 1
    end
    return table.concat(t, "<")
  end
  local box = c.box
  local bsend = box.send
  box.send = function(self, cc)
    add(string.format("box cmd %s go %s arg %s x %s y %s from %s", tostring(cc.cmd), cc.go and string.format("%08x", cc.go) or "-",
      tostring(cc.arg), tostring(cc.x), tostring(cc.y), stack()))
    return bsend(self, cc)
  end
  local quiet = { state = true, pos = true, hb = true, ping = true, pong = true, pk = true, ns = true, vl = true }
  local send0 = c.send
  c.send = function(self, msg)
    if type(msg) == "table" and not quiet[msg.t] then add("send " .. tostring(msg.t)) end
    return send0(self, msg)
  end
  local handle0 = c._handle
  c._handle = function(self, msg)
    if type(msg) == "table" and not quiet[msg.t] then add("recv " .. tostring(msg.t)) end
    return handle0(self, msg)
  end
  callbacks:add("frame", function()
    ww.n = ww.n + 1
    local m = c.env.mem
    local p = m.read32(${sb1})
    local cur = {
      loc = string.format("loc %d:%d (%d,%d)", m.read8(p + 4), m.read8(p + 5), m.read16(p), m.read16(p + 2)),
      dest = string.format("dest %d:%d w%d (%d,%d)", m.read8(${dest}), m.read8(${dest} + 1), m.read8(${dest} + 2), m.read16(${dest} + 4), m.read16(${dest} + 6)),
      dyn = string.format("dyn %d:%d w%d (%d,%d)", m.read8(p + 0x14), m.read8(p + 0x15), m.read8(p + 0x16), m.read16(p + 0x18), m.read16(p + 0x1A)),
      cb2 = string.format("cb2 %08x", m.read32(${cb2})),
      st = string.format("status %d", m.read8(${status})),
      cmd = string.format("mbox cmd %d", c.box:u8("CMD")),
      ql = ${ql ? `string.format("questlog %d", m.read8(${ql}))` : "\"questlog -\""},
    }
    local keys = { "loc", "dest", "dyn", "cb2", "st", "cmd", "ql" }
${vars.map(([id, off]) => `    cur.v${id} = string.format("var %04x = %d", ${id}, m.read16(p + ${off})); keys[#keys + 1] = "v${id}"\n`).join("")}    for _, k in ipairs(keys) do
      if cur[k] ~= ww.last[k] then add(cur[k] .. string.format(" pc %08x", m.read32(${ctx} + 8))); ww.last[k] = cur[k] end
    end
  end)
end
return "ok"`;
export const warpWatchDump = 'return ww and table.concat(ww.lines, "\\n") or "no watch"';
