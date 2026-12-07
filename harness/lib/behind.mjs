// SPDX-License-Identifier: GPL-3.0-or-later

export const behindLua = `
if not bhd then
  bhd = { frames = 0, behind = 0, same = 0, side = 0, other = 0, moving = 0, far = 0, farmax = 0, maps = 0, ends = 0, after_ok = 0, after_bad = 0,
          on = false, rx = nil, ry = nil, rdir = nil, since = 0, ox = nil, oy = nil, osince = 0, map = nil, first_other = "", sample = "" }
  local AHEAD = { [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } }
  callbacks:add("frame", function()
    local c = coop and coop.client
    if not c or not c.obj_id or not c.remote or not c.save then return end
    local p = c.save:position()
    local r = c.remote
    if not p or not r or r.group ~= p.group or r.map ~= p.map then bhd.rx = nil; return end
    local o = c.save:object(c.obj_id)
    if not o or not o.active then return end
    local key = p.group .. ":" .. p.map
    if key ~= bhd.map then bhd.map = key; if bhd.on then bhd.maps = bhd.maps + 1 end end
    if r.x ~= bhd.rx or r.y ~= bhd.ry then bhd.rx, bhd.ry, bhd.since = r.x, r.y, 0; bhd.rdir = r.dir else bhd.since = bhd.since + 1 end
    if o.x ~= bhd.ox or o.y ~= bhd.oy then bhd.ox, bhd.oy, bhd.osince = o.x, o.y, 0 else bhd.osince = bhd.osince + 1 end
    local scene = c.scene ~= nil or c.ls_out ~= nil or c.ls_in ~= nil
    local dist = math.abs(o.x - r.x) + math.abs(o.y - r.y)
    if scene then
      bhd.on, bhd.after = true, 0
      bhd.sc = (bhd.sc or 0) + 1
      bhd.frames = bhd.frames + 1
      if o.moving then bhd.moving = bhd.moving + 1 end
      -- a sprite 3+ tiles off and still for 30 frames in a row is a defect (a lagging network update is not)
      if dist > 2 and not o.moving then bhd.streak = (bhd.streak or 0) + 1; if bhd.streak == 30 then bhd.far = bhd.far + 1 end else bhd.streak = 0 end
      if dist > bhd.farmax then bhd.farmax = dist end
      if not o.moving and bhd.since >= 40 and bhd.osince >= 20 and bhd.sc >= 30 then
        local a = AHEAD[bhd.rdir]
        local s = string.format("real %d,%d dir %s sprite %d,%d", r.x, r.y, tostring(bhd.rdir), o.x, o.y)
        if a and o.x == r.x - a[1] and o.y == r.y - a[2] then bhd.behind = bhd.behind + 1; bhd.sample = s
        elseif o.x == r.x and o.y == r.y then bhd.same = bhd.same + 1
        elseif dist == 1 then bhd.side = bhd.side + 1
        else bhd.other = bhd.other + 1; if bhd.first_other == "" then bhd.first_other = s end end
      end
    else
      bhd.sc = 0
    end
    if not scene and bhd.on then
      -- the scene ended: 150 frames later the sprite is within one tile of the real tile and stands still
      bhd.after = (bhd.after or 0) + 1
      if bhd.after >= 150 then
        bhd.on, bhd.after = false, 0
        bhd.ends = bhd.ends + 1
        if dist <= 1 and not o.moving then bhd.after_ok = bhd.after_ok + 1 else bhd.after_bad = bhd.after_bad + 1 end
      end
    end
  end)
end
return "ok"`;

// { frames, behind, same, other, moving, far, farmax, maps, ends, after_ok, after_bad, first_other, sample }
export async function behindStats(e) {
  const s = await e.lua(`local b = bhd; local o = {}
    for _, k in ipairs({"frames","behind","same","side","other","moving","far","farmax","maps","ends","after_ok","after_bad"}) do o[#o+1] = b[k] end
    return table.concat(o, ",") .. "|" .. b.first_other .. "|" .. b.sample`);
  const [nums, first, sample] = s.split('|');
  const v = nums.split(',').map(Number);
  const keys = ['frames', 'behind', 'same', 'side', 'other', 'moving', 'far', 'farmax', 'maps', 'ends', 'after_ok', 'after_bad'];
  const out = Object.fromEntries(keys.map((k, i) => [k, v[i]]));
  return { ...out, first_other: first, sample };
}
export const behindStr = (b) => `${b.frames} scene frames: ${b.behind} at rest behind, ${b.side} beside, ${b.same} on the real tile, ${b.other} elsewhere${b.first_other ? ` (${b.first_other})` : ''}; `
  + `${b.far} stays 3+ tiles off while still, farthest ${b.farmax}; ${b.maps} map changes; ${b.ends} scene ends, ${b.after_ok} settled within a tile, ${b.after_bad} not`;
