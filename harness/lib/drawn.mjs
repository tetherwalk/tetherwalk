// SPDX-License-Identifier: GPL-3.0-or-later

// Where the partner's sprite is drawn, against the player's tile, the partner's real tile and the map:
// a per-frame recorder for each game's Lua client and the verdict on it.
// Every frame on which both players are on one map it reads: this player's tile ("me"), the partner's real tile ("real", what the
// partner's own game reported), the tile of the partner's sprite ("drawn", the object with local id 0xF1), the map's width and height
// (gMapHeader.mapLayout) and whether the drawn tile is walkable (collision bits of the live grid). A sprite counts as at rest when
// its tile has not changed for REST frames. Cases (each collapsed to one line per map/me/real/drawn/kind, with its first frame):
//   SAME      the sprite rests on this player's tile (not counted while a command is pending: the sprite cannot move then); NOFREE when no tile beside the player is free (the only excuse), else AVOIDABLE
//   OFFMAP    the sprite rests outside the map's own bounds (0 <= x < width, 0 <= y < height) while the partner's real tile is inside them
//             and neither player has moved for REST frames (one tile of lag after a real step is not a case)
//   NOWALK    the sprite rests on a tile that is not walkable, other than the partner's own real tile (with the same REST frames still)
//   JUMP      the drawn tile changed while the real tile, this player's tile and the scene state had not changed for REST frames and the
//             previous tile was still free and no command had been pending for the last 10 frames (a pending command holds the sprite)
// OFFMAP_ANY counts every frame outside the bounds, at rest or not (information only: a walking sprite may cross an edge).
export const REST = 20;
export const drawnLua = `
if not drw then
  drw = { frames = 0, same = 0, nofree = 0, avoidable = 0, offmap = 0, nowalk = 0, jump = 0, offmap_any = 0, apart = 0, lines = {}, order = {},
          maps = {}, last_map = nil, ox = nil, oy = nil, osince = 0, mx = nil, my = nil, msince = 0, rx = nil, ry = nil, rsince = 0,
          sc = nil, scsince = 0, stable_dx = nil, stable_dy = nil, flag = {} }
  local syms = require("data.symbols")
  local follow = require("lib.follow")
  local save = require("lib.save")
  local mailbox = require("lib.mailbox")
  local function size(mem) return follow.map_size(mem, syms.addr.gMapHeader) end
  local function inside(w, h, x, y) return x >= 0 and y >= 0 and x < w and y < h end
  drw.ring = {}
  local function add(kind, c, key, text)
    local k = kind .. "|" .. key
    local l = drw.lines[k]
    if l then l.n = l.n + 1 else
      -- the last changes before the first frame of a case (frame; me; real; drawn; scene; pending), to tell why the sprite stands there
      local h = ""
      if kind ~= "SAME_NOFREE" then h = " <" .. table.concat(drw.ring, "; ") .. ">" end
      drw.lines[k] = { n = 1, text = string.format("%s frame %d %s%s", kind, c.frame or 0, text, h) }
      drw.order[#drw.order + 1] = k
    end
  end
  callbacks:add("frame", function()
    local c = coop and coop.client
    if not c or not c.obj_id or not c.remote or not c.save or not c.env then return end
    local mem = c.env.mem
    local p = c.save:position()
    local r = c.remote
    if not p or not c.partner_present or r.group ~= p.group or r.map ~= p.map then drw.ox = nil; drw.stable_dx = nil; return end
    local o = c.save:object(c.obj_id)
    if not o or not o.active then drw.ox = nil; drw.stable_dx = nil; return end
    local w, h = size(mem)
    if not w or w <= 0 or h <= 0 or w > 0x400 or h > 0x400 then return end
    local mapkey = string.format("%d.%d", p.group, p.map)
    local scene = (c.scene ~= nil or c.ls_out ~= nil or c.ls_in ~= nil) and 1 or 0
    if mapkey ~= drw.last_map then drw.last_map = mapkey; drw.osince = 0; drw.msince = 0; drw.rsince = 0 end
    if o.x ~= drw.ox or o.y ~= drw.oy then drw.fromx, drw.fromy = drw.ox, drw.oy; drw.ox, drw.oy, drw.osince = o.x, o.y, 0 else drw.osince = drw.osince + 1 end
    if p.x ~= drw.mx or p.y ~= drw.my then drw.mx, drw.my, drw.msince = p.x, p.y, 0 else drw.msince = drw.msince + 1 end
    if r.x ~= drw.rx or r.y ~= drw.ry then drw.rx, drw.ry, drw.rsince = r.x, r.y, 0 else drw.rsince = drw.rsince + 1 end
    if scene ~= drw.sc then drw.sc, drw.scsince = scene, 0 else drw.scsince = drw.scsince + 1 end
    drw.frames = drw.frames + 1
    do
      local sig = string.format("%d,%d %d,%d %d,%d %d %s", p.x, p.y, r.x, r.y, o.x, o.y, scene, tostring(c.pending ~= nil))
      if sig ~= drw.sig then
        drw.sig = sig
        drw.ring[#drw.ring + 1] = string.format("f%d %s", c.frame or 0, sig)
        if #drw.ring > 8 then table.remove(drw.ring, 1) end
      end
    end
    drw.maps[mapkey] = (drw.maps[mapkey] or 0) + 1
    local ins = inside(w, h, o.x, o.y)
    if not ins then drw.offmap_any = drw.offmap_any + 1 end
    local key = string.format("%s %dx%d me %d,%d real %d,%d drawn %d,%d", mapkey, w, h, p.x, p.y, r.x, r.y, o.x, o.y)
    local walk = follow.walkable(mem, o.x, o.y)
    local rest = drw.osince >= ${REST}
    -- one command at a time goes to the game (the mailbox has one slot): while another is pending (an exit warp, a scene start) the sprite
    -- is not moved by design, so a sprite that has not moved yet is not a case in that frame
    local busy = c.pending ~= nil
    if busy then drw.idle = 0 else drw.idle = (drw.idle or 0) + 1 end
    local function occupied(x, y)
      for i = 0, save.OBJ_COUNT - 1 do
        local q = i ~= c.obj_id and c.save:object(i)
        if q and q.active and not mailbox.is_ghost(q.local_id) and q.x == x and q.y == y then return true end
      end
      return false
    end
    if o.x ~= r.x or o.y ~= r.y then drw.apart = drw.apart + 1 end
    -- a change of the drawn tile with everything else still: the previous tile is remembered in stable_d*
    -- (only the first step off that tile: the later ones are the same walk, and it may end more than REST frames after the partner's own)
    -- (the previous tile having been taken since, by a person or a wall, is a reason to move, not a jump)
    if drw.osince == 0 and drw.stable_dx and drw.fromx == drw.stable_dx and drw.fromy == drw.stable_dy and drw.rsince >= ${REST} and drw.msince >= ${REST} and drw.scsince >= ${REST}
       and not drw.stable_blocked and drw.idle >= 10 then
      drw.jump = drw.jump + 1
      add("JUMP", c, key, string.format("%s (was %d,%d)", key, drw.stable_dx, drw.stable_dy))
    end
    if drw.osince >= ${REST} then drw.stable_dx, drw.stable_dy = o.x, o.y; drw.stable_blocked = false end
    if drw.stable_dx and (not follow.walkable(mem, drw.stable_dx, drw.stable_dy) or occupied(drw.stable_dx, drw.stable_dy)) then drw.stable_blocked = true end
    if not rest then return end
    local same = o.x == p.x and o.y == p.y
    -- (the stack must have lasted too: a player who walks onto the sprite's tile gets REST frames for it to step aside)
    if same and not busy and inside(w, h, p.x, p.y) and drw.msince >= ${REST} and drw.rsince >= ${REST} then
      -- is any tile beside the player free (in the map, walkable, no other object)?
      local free = false
      local objs = {}
      for i = 0, save.OBJ_COUNT - 1 do
        local q = i ~= c.obj_id and i ~= c.save:player_object_id() and c.save:object(i)
        if q and q.active and not mailbox.is_ghost(q.local_id) then objs[q.x .. "," .. q.y] = true end
      end
      for _, d in ipairs({ { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } }) do
        local fx, fy = p.x + d[1], p.y + d[2]
        if inside(w, h, fx, fy) and follow.walkable(mem, fx, fy) and not objs[fx .. "," .. fy] then free = true end
      end
      drw.same = drw.same + 1
      if free then drw.avoidable = drw.avoidable + 1 else drw.nofree = drw.nofree + 1 end
      add(free and "SAME_AVOIDABLE" or "SAME_NOFREE", c, key, key .. string.format(" scene %d walk %s", scene, tostring(walk)))
    end
    -- (a partner scripted off the map is drawn where it is: only a sprite that left a real tile inside the map counts)
    if not ins and inside(w, h, r.x, r.y) and drw.msince >= ${REST} and drw.rsince >= ${REST} then
      drw.offmap = drw.offmap + 1
      add("OFFMAP", c, key, key .. string.format(" scene %d", scene))
    end
    if not walk and (o.x ~= r.x or o.y ~= r.y) and drw.msince >= ${REST} and drw.rsince >= ${REST} then
      drw.nowalk = drw.nowalk + 1
      add("NOWALK", c, key, key .. string.format(" scene %d", scene))
    end
  end)
end
return "ok"`;

// { frames, same, nofree, avoidable, offmap, nowalk, jump, offmap_any, apart, lines: [text...], maps: "map=n,..." }
export async function drawnStats(e) {
  const s = await e.lua(`local b = drw; local o = {}
    for _, k in ipairs({"frames","same","nofree","avoidable","offmap","nowalk","jump","offmap_any","apart"}) do o[#o+1] = b[k] end
    local ls = {}
    for _, k in ipairs(b.order) do local l = b.lines[k]; ls[#ls+1] = l.text .. " x" .. l.n end
    local ms = {}
    for k, n in pairs(b.maps) do ms[#ms+1] = k .. "=" .. n end
    table.sort(ms)
    return table.concat(o, ",") .. "|" .. table.concat(ms, ",") .. "|" .. table.concat(ls, " ~~ ")`);
  const [nums, maps, lines] = s.split('|');
  const v = nums.split(',').map(Number);
  const keys = ['frames', 'same', 'nofree', 'avoidable', 'offmap', 'nowalk', 'jump', 'offmap_any', 'apart'];
  const out = Object.fromEntries(keys.map((k, i) => [k, v[i]]));
  return { ...out, maps, lines: lines ? lines.split(' ~~ ') : [] };
}

// A bad frame count (the case lines hold what and where)
export const drawnBad = (s) => s.avoidable + s.offmap + s.nowalk + s.jump;
export const drawnStr = (s) => `${s.frames} frames on one map: ${s.same} on the player's tile (${s.avoidable} avoidable, ${s.nofree} with no free neighbour), ${s.offmap} off the map, `
  + `${s.nowalk} on a tile that is not walkable, ${s.jump} jumps${s.lines.length ? ` [${s.lines.slice(0, 4).join(' ; ')}]` : ''}`;

// The checks every scenario uses on one game's stats: nothing drawn on the player's tile while a tile beside is free, nothing off the map,
// nothing on a tile that is not walkable, no jumps. The places with no free neighbour are listed in the detail, never failed.
export function drawnCheck(t, tag, e, s, { minFrames = 100 } = {}) {
  const bad = drawnBad(s);
  const nofree = s.lines.filter((l) => l.startsWith('SAME_NOFREE'));
  t.check(`${tag}: ${e}'s game never draws the partner on its tile, off the map or on a wall (and not jumping)`, s.frames >= minFrames && bad === 0,
    drawnStr(s));
  if (nofree.length) t.note(`${tag}: ${e}'s game has no free tile beside the player at: ${nofree.join(' ; ')}`);
}
