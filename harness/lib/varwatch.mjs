// SPDX-License-Identifier: GPL-3.0-or-later

// A per-frame recorder of one save var in a game's Lua client (bench only, nothing here runs in the product): every change of the var is
// logged with the script pointer of the running script context and the frame, so a write nobody owns shows who made it.
//   varWatchLua({ id, sb1, vars, ctx }) -> Lua source to run once in each game (sb1: gSaveBlock1Ptr, vars: SaveBlock1's var array offset,
//   ctx: sGlobalScriptContext); varWatchDump -> Lua returning the log lines
export const varWatchLua = ({ id, sb1, vars, ctx }) => `
if not vw then
  vw = { n = 0, lines = {}, last = nil }
  callbacks:add("frame", function()
    vw.n = vw.n + 1
    local m = coop.client.env.mem
    local v = m.read16(m.read32(${sb1}) + ${vars} + (${id} - 0x4000) * 2)
    if v ~= vw.last then
      if #vw.lines < 2000 then vw.lines[#vw.lines + 1] = string.format("f%d var 0x%04x %s -> %d pc %08x", vw.n, ${id}, tostring(vw.last), v, m.read32(${ctx} + 8)) end
      vw.last = v
    end
  end)
end
return "ok"`;
export const varWatchDump = 'return vw and table.concat(vw.lines, "\\n") or "no watch"';
