// SPDX-License-Identifier: GPL-3.0-or-later

// leash-radius-stop: with leash_tiles = N a player holding a direction away from the partner stops at exactly N tiles
// (Chebyshev, as together.near) and the leash counts the refused reads; the partner, who pressed nothing, is never held.
// The helpers the leash's scenarios share (leash-radius-stop to leash-off) live here: a place found on the live map of the active ROM (a straight
// corridor, a connected map edge, a ledge), a walk there one step at a time, and the true gap between two players.
import { KEY, Emu, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { pos, posStr, holdFrames, setRule, setVar, givePokemon, warpVia } from '../lib/game.mjs';
import { K, PLACE } from '../lib/addr.mjs';

export const title = 'L1: the leash holds a player at exactly N tiles from the partner';

export const DIR = ['', 'DOWN', 'UP', 'LEFT', 'RIGHT']; // the game's directions (lib/follow.lua STEP): 1 south, 2 north, 3 west, 4 east
export const STEP = [null, [0, 1], [0, -1], [-1, 0], [1, 0]];
export const BACK = [0, 2, 1, 4, 3];
export const at = (p, g, k) => ({ x: p.x + STEP[g][0] * k, y: p.y + STEP[g][1] * k });

// The bench's map reader, installed once per emulator as coop.leash_bench (the leash itself never uses it; quiet is its only write):
//  floor(x, y): a plain tile a walk may use (collision clear, normal or sand behavior, tall grass too with `wild`, the player's elevation, no warp, trigger, sign or person)
//  find(kind, len, wild, skip): "line" a straight run of len floor tiles from a reachable one; "edge" a map edge with a connection, three floor
//    rows inside and three beyond (the neighbour's rows the live grid holds); "ledge" a reachable tile in front of a ledge with a
//    floor tile behind it and a free landing. Answers "x,y,dir" (the start and the game dir away from it) or "-"; never a start in
//    skip ("x,y x,y").
//  toward(x, y, wild, avoid): the first game dir of the shortest floor walk there ("0" when there, "-" when none), around the
//    tiles in avoid (the other players, "x,y x,y")
//  path(x, y, wild): that walk's tiles ("x,y x,y", the target last) without avoiding anybody, or "-"
//  aside(path, wild, avoid): a game dir onto a floor tile next to the player that is on neither the path nor in avoid, or "-"
//  quiet(): the loaded people stand still and no trainer among them sees the player (run by find and before every press)
//  (people are marked where the map's templates put them as well as where the loaded ones stand: the game loads only the people
//  near the camera)
const INSTALL = `if not coop.leash_bench then
  local f, c = require("lib.follow"), coop.client
  local A = require("data.symbols").addr
  local LEDGE = { 0x3B, 0x3A, 0x39, 0x38 }
  local B = {}
  local function m() return c.env.mem end
  local function u16(a) local mm = m(); return mm.read8(a) | (mm.read8(a + 1) << 8) end
  local function u32(a) return u16(a) | (u16(a + 2) << 16) end
  local function rom(a) local bank = a >> 24; return bank == 8 or bank == 9 end -- a pointer into the cartridge
  local function cell(x, y)
    local b = f.BACKUP_LAYOUT
    local w, h, grid = u32(b), u32(b + 4), u32(b + 8)
    local bx, by = x + f.MAP_OFFSET, y + f.MAP_OFFSET
    if bx < 0 or by < 0 or bx >= w or by >= h then return nil end
    return u16(grid + (by * w + bx) * 2)
  end
  local function marks()
    local out, ev = {}, u32(A.gMapHeader + 4) -- struct MapEvents: counts +0..+3, objects +4, warps +8, coords +12, signs +16
    if not rom(ev) then return out end
    local mm = m()
    for _, t in ipairs({ { 1, 8, 8 }, { 2, 12, 16 }, { 3, 16, 12 } }) do
      local base = u32(ev + t[2])
      if rom(base) then for i = 0, mm.read8(ev + t[1]) - 1 do local a = base + i * t[3]; out[u16(a) .. "," .. u16(a + 2)] = true end end
    end
    -- struct ObjectEventTemplate (24 bytes): x +4, y +6; a wanderer that walks onto the way is waited for (travel)
    local ob = u32(ev + 4)
    if rom(ob) then for i = 0, mm.read8(ev) - 1 do local a = ob + i * 24; out[u16(a + 4) .. "," .. u16(a + 6)] = true end end
    for _, o in ipairs(c:_objects()) do out[o.x .. "," .. o.y] = true end
    return out
  end
  function B.floor(x, y, mk, e0)
    local v = cell(x, y)
    local te = v and (v >> 12)
    -- the game's elevation test (IsElevationMismatchAt): 0 and 15 on either side never mismatch
    if not v or v & 0x0C00 ~= 0 or (e0 and e0 ~= 0 and te ~= 0 and te ~= 15 and te ~= e0) then return false end
    if mk and mk[x .. "," .. y] then return false end
    local bh = f.behavior(m(), A.gMapHeader, x, y)
    -- MB_NORMAL, MB_SAND (both games; some hacks' snow is sand), FireRed's MB_ROCK_STAIRS (Emerald's 0x2A is underwater), MB_TALL_GRASS
    return bh == 0x00 or bh == 0x21 or bh == 0x2A or (B.wild and bh == 0x02)
  end
  -- the player's elevation after a step from (px, py) onto (x, y) (ObjectEventUpdateElevation: a 15 on either tile keeps it)
  local function elev_after(e, px, py, x, y)
    local a, b = cell(px, py), cell(x, y)
    if not a or not b or (a >> 12) == 15 or (b >> 12) == 15 then return e end
    return b >> 12
  end
  local function inside(x, y) return f.in_map(m(), A.gMapHeader, x, y) end
  local function bfs(p, mk, e0)
    p.e = e0
    local dist, order, q, i = { [p.x .. "," .. p.y] = 0 }, { p }, { p }, 1
    while q[i] do
      local t = q[i]; i = i + 1
      for g = 1, 4 do
        local nx, ny = t.x + f.STEP[g][1], t.y + f.STEP[g][2]
        local k = nx .. "," .. ny
        if not dist[k] and inside(nx, ny) and B.floor(nx, ny, mk, t.e) then
          dist[k] = dist[t.x .. "," .. t.y] + 1
          local n = { x = nx, y = ny, from = t, g = g, e = elev_after(t.e, t.x, t.y, nx, ny) }
          q[#q + 1] = n; order[#order + 1] = n
        end
      end
    end
    return order, dist
  end
  local function start()
    local p = c.save:position(); return p, marks(), p.elev
  end
  local set
  function B.find(kind, len, wild, skip)
    B.quiet()
    B.wild = wild
    local p, mk, e0 = start()
    local no = set(skip)
    local order = bfs(p, mk, e0)
    if kind == "edge" then
      local here = c.geo:map(p.group, p.map)
      local reach = {}
      for _, t in ipairs(order) do reach[t.x .. "," .. t.y] = t end
      for _, cn in ipairs(here and here.conns or {}) do
        local nb = c.geo:map(cn.group, cn.map)
        local g = cn.dir
        if nb and g >= 1 and g <= 4 then
          local s = f.STEP[g]
          local along = (g <= 2) and { 1, 0 } or { 0, 1 }
          local span = (g <= 2) and here.w or here.h
          for i = 0, span - 1 do
            local ex = (g == 4) and here.w - 1 or (g == 3) and 0 or i
            local ey = (g == 1) and here.h - 1 or (g == 2) and 0 or i
            local j = (g <= 2) and ex - cn.off or ey - cn.off -- the tile's place along the neighbour's edge
            local r = reach[(ex - s[1] * 2) .. "," .. (ey - s[2] * 2)]
            local ok, e = j >= 1 and j < ((g <= 2) and nb.w or nb.h) - 1 and r ~= nil, r and r.e
            for k = -1, 3 do -- inside up to the edge (k <= 0) as a walk; beyond it the live grid's rows, collision only
              local x, y = ex + s[1] * k, ey + s[2] * k
              if ok then ok = B.floor(x, y, k <= 0 and mk or nil, k <= 0 and e or nil) end
              if ok and k <= 0 then e = elev_after(e, x - s[1], y - s[2], x, y) end
            end
            if ok and not no[ex .. "," .. ey] then return ex .. "," .. ey .. "," .. g end
          end
        end
      end
      return "-"
    end
    for _, t in ipairs(order) do
      for g = 1, no[t.x .. "," .. t.y] and 0 or 4 do
        local s = f.STEP[g]
        if kind == "line" then
          local ok, e = true, t.e
          for k = 1, len - 1 do
            local x, y = t.x + s[1] * k, t.y + s[2] * k
            if not (inside(x, y) and B.floor(x, y, mk, e)) then ok = false; break end
            e = elev_after(e, x - s[1], y - s[2], x, y)
          end
          if ok then return t.x .. "," .. t.y .. "," .. g end
        elseif kind == "ledge" then
          local lx, ly = t.x + s[1], t.y + s[2]
          local v = cell(lx, ly)
          if v and f.behavior(m(), A.gMapHeader, lx, ly) == LEDGE[g] and inside(t.x + s[1] * 2, t.y + s[2] * 2)
            and B.floor(t.x + s[1] * 2, t.y + s[2] * 2, mk) and B.floor(t.x - s[1], t.y - s[2], mk, t.e) then
            return t.x .. "," .. t.y .. "," .. g
          end
        end
      end
    end
    return "-"
  end
  function set(str) local o = {} for k in string.gmatch(str or "", "[^ ]+") do o[k] = true end return o end
  local function walk(x, y, wild, avoid)
    B.wild = wild
    local p, mk, e0 = start()
    if p.x == x and p.y == y then return p, nil end
    mk[x .. "," .. y] = nil
    for k in pairs(set(avoid)) do mk[k] = true end
    for _, t in ipairs((bfs(p, mk, e0))) do if t.x == x and t.y == y then return p, t end end
    return p, false
  end
  function B.toward(x, y, wild, avoid)
    local _, t = walk(x, y, wild, avoid)
    if t == nil then return "0" end
    if not t then return "-" end
    while t.from and t.from.from do t = t.from end
    return tostring(t.g)
  end
  function B.path(x, y, wild)
    local _, t = walk(x, y, wild)
    if not t then return "-" end
    local o = {}
    while t.from do table.insert(o, 1, t.x .. "," .. t.y); t = t.from end
    return table.concat(o, " ")
  end
  function B.aside(path, wild, avoid)
    B.wild = wild
    local p, mk, e0 = start()
    local on, off = set(path), set(avoid)
    for g = 1, 4 do
      local x, y = p.x + f.STEP[g][1], p.y + f.STEP[g][2]
      local k = x .. "," .. y
      if not on[k] and not off[k] and inside(x, y) and B.floor(x, y, mk, e0) then return tostring(g) end
    end
    return "-"
  end
  -- the loaded people stand still and no trainer among them sees the player (bench writes, re-done before each step: the people
  -- that come into view are loaded from their templates again). struct ObjectEvent: frozen is bit 0 of +1 (the game's own
  -- FreezeObjectEvent bit: UpdateObjectEventCurrentMovement runs no movement type while it is set), trainerType +7. The
  -- partners' drawings (mailbox ghosts) are left alone.
  local ghost = require("lib.mailbox").is_ghost
  function B.quiet()
    for i = 0, 15 do
      local o = c.save:object(i)
      if o.active and i ~= c.save:player_object_id() and not ghost(o.local_id) then
        local a = c.save:object_addr(i)
        m().write8(a + 1, m().read8(a + 1) | 1)
        m().write8(a + 7, 0)
      end
    end
    return "ok"
  end
  coop.leash_bench = B
end return "ok"`;

export async function install(...emus) { for (const e of emus) await e.lua(INSTALL); }

// a place on e's live map ({ x, y, g } or null), see INSTALL
export async function find(e, kind, len = 0, { wild = false, skip = [] } = {}) {
  await install(e);
  const r = await e.lua(`return coop.leash_bench.find("${kind}", ${len}, ${wild}, "${skip.join(' ')}")`);
  if (r === '-') return null;
  const [x, y, g] = r.split(',').map(Number);
  return { x, y, g };
}

const sameMap = (p, q) => p.group === q.group && p.map === q.map;
const tiles = async (emus, p) => (await Promise.all(emus.map(pos))).filter((q) => sameMap(p, q)).map((q) => `${q.x},${q.y}`);

// one step of game dir g by e (every emulator of d advancing)
async function stepOnce(d, e, g) {
  await e.lua('return coop.leash_bench.quiet()');
  await e.keys(KEY[DIR[g]]);
  await d.step(holdFrames(1));
  await e.keys(0);
  await d.step(10);
}

// e walks to (x, y) of its map one step at a time (every emulator of d advancing), around the other players of d (a partner's
// drawing blocks a step); one of them standing on the only way steps aside first. True on arrival
export async function travel(d, e, x, y, { max = 120, wild = false } = {}) {
  await install(...d.all);
  const others = d.all.filter((o) => o !== e);
  let waits = 0;
  for (let i = 0; i < max; i++) {
    const here = await pos(e);
    const g = await e.lua(`return coop.leash_bench.toward(${x}, ${y}, ${wild}, "${(await tiles(others, here)).join(' ')}")`);
    if (g === '0') return true;
    if (g !== '-') { await stepOnce(d, e, Number(g)); continue; }
    // no way around the others: the one on the way (if any) steps off it
    const path = await e.lua(`return coop.leash_bench.path(${x}, ${y}, ${wild})`);
    if (path === '-') { // a wandering person on the only way: wait for it to move on (half a second, at most 20 times)
      if (++waits > 20) return false;
      await d.step(30);
      continue;
    }
    const on = new Set(path.split(' '));
    let moved = false;
    for (const o of others) {
      const q = await pos(o);
      if (!sameMap(here, q) || !on.has(`${q.x},${q.y}`)) continue;
      const busy = await tiles(d.all.filter((z) => z !== o), q);
      const a = await o.lua(`return coop.leash_bench.aside("${path}", ${wild}, "${busy.join(' ')}")`);
      if (a === '-') return false;
      await stepOnce(d, o, Number(a));
      moved = true;
    }
    if (!moved) return false;
  }
  return false;
}

// e holds game dir g for `tiles` tiles' worth of frames, then lets go and both settle; returns e's position
export async function hold(d, e, g, tiles) {
  await install(e);
  await e.lua('return coop.leash_bench.quiet()');
  await e.keys(KEY[DIR[g]]);
  await d.step(holdFrames(tiles) + 8);
  await e.keys(0);
  await d.step(40);
  return pos(e);
}

// The true gap between two players (Chebyshev, across a map connection as the game lays the maps), from their saves; null when
// the maps are not side by side
export async function gap(a, b) {
  const p = await pos(a), q = await pos(b);
  const r = await a.lua(`local dx, dy = coop.client.geo:rel({ group = ${p.group}, map = ${p.map}, x = ${p.x}, y = ${p.y} },
    { group = ${q.group}, map = ${q.map}, x = ${q.x}, y = ${q.y} }) return dx and tostring(math.max(math.abs(dx), math.abs(dy))) or "-"`);
  return r === '-' ? null : Number(r);
}

export const hits = async (e) => Number(await e.lua('return tostring(coop.client.leash_hits)'));

// both players stop wild battles for the walk (the game's own repel steps; a bench write)
export async function repel(...emus) { for (const e of emus) await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250); }

// every emulator of d sees the leash at n (setRule waits for B; a trio's C too)
export async function leashOn(d, n) {
  await setRule(d, 'leash_tiles', n);
  if (d.C && (await d.until(async () => (await d.C.lua('return tostring(coop.client:_rules().leash_tiles)')) === String(n), { max: 300 })) < 0) {
    throw new Error(`leash_tiles = ${n} does not reach C`);
  }
  await d.step(30);
}

// each player at its tile, in the order given ([emu, {x, y}] pairs; the game's people block a step, the partner's drawing too, so
// every player needs a tile of its own); throws when one cannot get there
export async function gather(d, places, { wild = false } = {}) {
  // a player stepping aside for another may leave its own tile: up to three rounds until everybody stands on theirs
  for (let round = 0; round < 3; round++) {
    let done = true;
    for (const [e, s] of places) { const p = await pos(e); if (p.x !== s.x || p.y !== s.y) done = false; }
    if (done) break;
    for (const [e, s] of places) await reach(d, e, s, wild);
  }
  await d.step(40);
}

async function reach(d, e, s, wild) {
  if (await travel(d, e, s.x, s.y, { wild })) return;
  const why = await e.lua(`local c = coop.client; local o = {} for _, x in ipairs(c:_objects()) do o[#o + 1] = x.local_id .. "@" .. x.x .. "," .. x.y end
    local A = require("data.symbols").addr; local m = c.env.mem
    return "people " .. table.concat(o, " ") .. "; next " .. coop.leash_bench.toward(${s.x}, ${s.y}, ${wild}) .. "; lock " .. m.read8(A.sLockFieldControls) .. " status " .. m.read8(A.sGlobalScriptContextStatus) .. " leash " .. c.leash_off .. " story " .. c.keys_off`);
  throw new Error(`${e.name} cannot walk to (${s.x},${s.y}): at ${posStr(await pos(e))}; ${why}`);
}

// e tries one step of game dir g: holds it until the step starts (the save's position moves at a step's start) or `max` frames,
// lets go and settles; returns { moved, p }
export async function once(d, e, g, { max = 40 } = {}) {
  await install(e);
  await e.lua('return coop.leash_bench.quiet()');
  const p0 = await pos(e);
  await e.keys(KEY[DIR[g]]);
  let moved = false;
  for (let f = 0; f < max && !moved; f += 2) {
    await d.step(2);
    const q = await pos(e);
    moved = q.x !== p0.x || q.y !== p0.y || q.map !== p0.map || q.group !== p0.group;
  }
  await e.keys(0);
  await d.step(40);
  return { moved, p: await pos(e) };
}

// A player ready for tall grass: a strong lead (the game's repel keeps away every wild Pokémon below its level) and repel steps
export async function wildReady(...emus) {
  for (const e of emus) await givePokemon(e, { level: 100, hp: 300, stat: 200 });
  await repel(...emus);
}

// Where a scenario of the leash can stand on the active ROM: the first of the saved states (the home town first, then the busy
// maps and the trainer spot; plain floor first, then tall grass) and the test warps to the ROM's grass spot whose live map has
// the `kind` of place (see find), where the probe can really walk onto the tile behind the spot and then onto the spot (people the
// map's data puts elsewhere may stand on the way: such a spot is skipped). One probing emulator, closed again. Returns
// { state, warp, wild, spot } or null.
export async function pick(states, kind, len = 0) {
  const names = ['littleroot', ...Object.keys(states).filter((k) => !['littleroot', 'route102', 'report'].includes(k)), 'route102'].filter((k) => states[k]);
  const cands = [...names.map((state) => ({ state, wild: false })), ...names.map((state) => ({ state, wild: true }))];
  if (PLACE?.grass?.group !== undefined) cands.push({ state: 'littleroot', warp: PLACE.grass, wild: true });
  const e = await Emu.start({ name: 'probe', scripts: [LUA_MAIN] });
  try {
    for (const c of cands) {
      await e.load(states[c.state]);
      await e.frames(30);
      if (c.warp) await warpVia(e, c.warp.group, c.warp.map, c.warp.x, c.warp.y);
      if (c.wild) await wildReady(e);
      const solo = { all: [e], step: (n) => e.frames(n) };
      const skip = [];
      for (let k = 0; k < 4; k++) {
        const spot = await find(e, kind, len, { wild: c.wild, skip });
        if (!spot) break;
        const back = at(spot, BACK[spot.g], 1);
        if ((await travel(solo, e, back.x, back.y, { wild: c.wild })) && (await travel(solo, e, spot.x, spot.y, { wild: c.wild }))) return { ...c, spot };
        skip.push(`${spot.x},${spot.y}`);
      }
    }
  } finally { await e.close(); }
  return null;
}

// Three hosts in one trio room (as trio-trainer-battle-fighters builds them: the Duo plus C, the room made with n = 3), all three free after the join.
// The third seat's starter card is off: a bench state with no starter, not about the starter.
export async function trioStart(st) {
  const d = await Duo.start({ stateA: st, stateB: st });
  try {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await d.C.load(st);
    await checkpointsOn(d.C);
    await d.C.lua('coop.client:set_rule("dialogue", "either")');
    await d.C.lua('require("lib.partner").APART = false; return "ok"');
    for (const e of d.all) await e.lua('require("lib.coop").FOURTH_CARD = false; return "ok"');
    await d.step(30);
  } catch (x) { await d.close(); throw x; }
  d.connectRoom = async () => {
    const { A, B, C } = d;
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await A.lua('return tostring(coop.client.room)')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await A.lua('return tostring(coop.client.room)');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    const synced = async () => { for (const e of d.all) if ((await e.lua('return tostring(coop.client:_synced())')) !== 'true') return false; return true; };
    if ((await d.until(synced, { max: 1200 })) < 0) throw new Error('the three are not together');
    const idle = await d.until(async () => { for (const e of d.all) if (!(await freeNow(e))) return false; return true; }, { max: 600 });
    if (idle < 0) throw new Error('the three games do not come free after the join');
    await d.step(30);
    return code;
  };
  return d;
}

// the field is free: no script running and the controls not locked (the leash only acts then)
export const freeNow = async (e) => (await e.lua(`local A = require("data.symbols").addr; local m = coop.client.env.mem
  return tostring(m.read8(A.sLockFieldControls) == 0 and m.read8(A.sGlobalScriptContextStatus) == 2)`)) === 'true';

// A pair (or a trio) on the picked place: the states loaded, the warp (if any) taken by each one before the room exists (a door
// crossed together would be a story follow), the wild walk prepared, the room made
export async function onPlace(states, where, { trio = false } = {}) {
  const st = states[where.state];
  let d;
  if (trio) d = await trioStart(st);
  else {
    d = await Duo.start({ stateA: st, stateB: st });
    d.connectRoom = () => d.connect();
  }
  try {
    if (where.warp) for (const e of d.all) await warpVia(e, where.warp.group, where.warp.map, where.warp.x, where.warp.y);
    if (where.wild) await wildReady(...d.all);
    await d.connectRoom();
  } catch (x) { await d.close(); throw x; }
  return d;
}

const N = 3;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const line = await find(d.A, 'line', N + 5);
    if (!t.check(`a straight corridor of ${N + 5} tiles on the home town`, line, posStr(await pos(d.A)))) return;
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[line.g]}`);
    await gather(d, [[d.A, at(line, line.g, 1)], [d.B, line]]);
    await leashOn(d, N);
    const hb = await hits(d.B);
    const p = await hold(d, d.A, line.g, N + 4);
    const g = await gap(d.A, d.B);
    t.check(`A holding ${DIR[line.g]} for ${N + 4} tiles stops at exactly N = ${N} from B`, g === N, `A ${posStr(p)}, B ${posStr(await pos(d.B))}, gap ${g}`);
    t.check('the leash took the pressed direction off the reads (leash_hits)', (await hits(d.A)) > 0, `hits ${await hits(d.A)}`);
    t.check('B, who pressed nothing, was never held', (await hits(d.B)) === hb, `hits ${await hits(d.B)}`);
    const q = await hold(d, d.A, line.g, 2);
    t.check('a second press the same way does not move A', q.x === p.x && q.y === p.y, `A ${posStr(q)}`);
    const mask = Number(await d.A.lua('return tostring(coop.client.leash_off)'));
    t.check('at rest, the mask names that direction only', mask === KEY[DIR[line.g]], `mask ${mask}`);
  } finally { await d.close(); }
}
